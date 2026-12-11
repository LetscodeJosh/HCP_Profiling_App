import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:hcp_profiling/services/api_service.dart';

void main() {
  group('Existing HCP Update — ERPNext KeyError(sub_specialty) Recovery', () {
    test('isSubSpecialtyServerKeyError matches exact ERPNext traceback & JSON exception', () {
      const exactProdResponse =
          '{"exception":"KeyError: \'sub_specialty\'","exc_type":"KeyError","_exc_source":"hcp_profiling (app)"}';
      const fullTraceback =
          'File "apps/hcp_profiling/.../hcp_profile_submission.py", line 1426, in render_specializations\n'
          '    Specialty: {row[\'hcp_specialty\']}, Sub: {row[\'sub_specialty\']}\n'
          'KeyError: \'sub_specialty\'';

      expect(ApiService.isSubSpecialtyServerKeyError(exactProdResponse), isTrue);
      expect(ApiService.isSubSpecialtyServerKeyError(fullTraceback), isTrue);
      expect(ApiService.isSubSpecialtyServerKeyError('TimestampMismatchError'), isFalse);
      expect(ApiService.isSubSpecialtyServerKeyError(''), isFalse);
    });

    test('extractSubmissionSpecialtiesForAlignment & mergeAdditiveHcpSpecialties handle Dental rows and strip SPEC-00115', () {
      final extracted = ApiService.extractSubmissionSpecialtiesForAlignment({
        'table_specialties': [
          {'hcp_specialty': 'SPEC-00025', 'specialty_name': 'General Dentistry'},
          {'hcp_specialty': 'SPEC-00026', 'specialty_name': 'Orthodontics', 'sub_specialty': '-'},
          {'hcp_specialty': 'SPEC-00025', 'specialty_name': 'General Dentistry'}, // dup
        ],
      });
      expect(extracted, [
        {'hcp_specialty': 'SPEC-00025'},
        {'hcp_specialty': 'SPEC-00026'},
      ]);

      final merged = ApiService.mergeAdditiveHcpSpecialties(
        [
          {'hcp_specialty': 'SPEC-00115'}, // placeholder No Specialty
        ],
        extracted,
      );
      expect(merged, [
        {'hcp_specialty': 'SPEC-00025'},
        {'hcp_specialty': 'SPEC-00026'},
      ]);

      final mergedWithRealPrior = ApiService.mergeAdditiveHcpSpecialties(
        [
          {'hcp_specialty': 'SPEC-00115'},
          {'hcp_specialty': 'SPEC-00007', 'sub_specialty': 'SPEC-00049'},
        ],
        extracted,
      );
      expect(mergedWithRealPrior.length, 3);
      expect(
        mergedWithRealPrior.any((r) => r['hcp_specialty'] == 'SPEC-00115'),
        isFalse,
      );
    });

    test('recovers Existing HCP submission from 500 KeyError(sub_specialty) to Processed, restores accounts, merges HCP, and preserves Summary HTML', () async {
      final api = ApiService.forTest();
      api.workflowRetryDelayForTesting = Duration.zero;

      String submissionState = 'Draft';
      String submissionAppStatus = 'Not Applied';
      String submissionHtml = '<h3>Summary of Changes</h3><b>Added:</b> General Dentistry, Orthodontics';
      String submissionJson = '{"changes":{"specializations":{"added":[{"hcp_specialty":"General Dentistry"}]}}}';

      List<Map<String, dynamic>> liveHcpSpecs = [
        {'hcp_specialty': 'SPEC-00115'},
      ];
      final Map<String, List<Map<String, dynamic>>> liveAccSpecs = {
        'HCP-ACC-INOVA-1': [
          {'hcp_specialty': 'SPEC-00115'},
        ],
        'HCP-ACC-CORE-2': [
          {'hcp_specialty': 'SPEC-00106'},
        ],
      };

      int applyWorkflowCalls = 0;
      bool sawSetValueRestoreHtml = false;

      final List<Map<String, dynamic>> tableSpecialties = [
        {'preferred': 1, 'hcp_specialty': 'SPEC-00025', 'specialty_name': 'General Dentistry'},
        {'preferred': 0, 'hcp_specialty': 'SPEC-00026', 'specialty_name': 'Orthodontics'},
      ];

      bool specsEqual(List<Map<String, dynamic>> a, List<Map<String, dynamic>> b) {
        final setA = a.map((e) => '${e['hcp_specialty']}::${e['sub_specialty'] ?? ''}').toSet();
        final setB = b.map((e) => '${e['hcp_specialty']}::${e['sub_specialty'] ?? ''}').toSet();
        return setA.length == setB.length && setA.containsAll(setB);
      }

      api.workflowHttpOverrideForTesting = (method, uri, body) async {
        final path = uri.path;

        // 1. Submission GET
        if (method == 'GET' && path.endsWith('/HCP%20Profile%20Submission/HCP-PROF-2026-00068')) {
          return http.Response(
            jsonEncode({
              'data': {
                'name': 'HCP-PROF-2026-00068',
                'hcp_name': 'HCP-0006277',
                'profile_action': 'Existing HCP',
                'workflow_state': submissionState,
                'application_status': submissionAppStatus,
                'change_summary_html': submissionHtml,
                'changes_json': submissionJson,
                'table_specialties': tableSpecialties,
              },
            }),
            200,
          );
        }

        // 2. HCP GET / PUT
        if (path.endsWith('/HCP/HCP-0006277')) {
          if (method == 'GET') {
            return http.Response(
              jsonEncode({
                'data': {'name': 'HCP-0006277', 'hcp_specialty': liveHcpSpecs},
              }),
              200,
            );
          }
          if (method == 'PUT') {
            liveHcpSpecs = (body?['hcp_specialty'] as List? ?? const [])
                .map((e) => Map<String, dynamic>.from(e as Map))
                .toList();
            return http.Response(jsonEncode({'data': {'name': 'HCP-0006277'}}), 200);
          }
        }

        // 3. HCP Account list GET
        if (method == 'GET' && path.endsWith('/HCP%20Account')) {
          return http.Response(
            jsonEncode({
              'data': liveAccSpecs.keys.map((k) => {'name': k}).toList(),
            }),
            200,
          );
        }

        // 4. Individual HCP Account GET / PUT
        for (final accName in liveAccSpecs.keys) {
          if (path.endsWith('/HCP%20Account/$accName')) {
            if (method == 'GET') {
              return http.Response(
                jsonEncode({
                  'data': {'name': accName, 'specialization': liveAccSpecs[accName]},
                }),
                200,
              );
            }
            if (method == 'PUT') {
              liveAccSpecs[accName] = (body?['specialization'] as List? ?? const [])
                  .map((e) => Map<String, dynamic>.from(e as Map))
                  .toList();
              return http.Response(jsonEncode({'data': {'name': accName}}), 200);
            }
          }
        }

        // 5. apply_workflow — reproduces exact ERPNext KeyError('sub_specialty') whenever
        //    HCP or any linked HCP Account specialties differ from table_specialties!
        if (method == 'POST' && path.endsWith('/frappe.model.workflow.apply_workflow')) {
          applyWorkflowCalls++;
          final targetSpecs = [
            {'hcp_specialty': 'SPEC-00025'},
            {'hcp_specialty': 'SPEC-00026'},
          ];
          final allAligned = specsEqual(liveHcpSpecs, targetSpecs) &&
              liveAccSpecs.values.every((sp) => specsEqual(sp, targetSpecs));
          if (!allAligned) {
            return http.Response(
              jsonEncode({
                'exception': "KeyError: 'sub_specialty'",
                'exc_type': 'KeyError',
                '_exc_source': 'hcp_profiling (app)',
              }),
              500,
            );
          }
          // Server transitions cleanly and overwrites summary with empty diff
          submissionState = 'Processed';
          submissionAppStatus = 'Applied';
          submissionHtml = '<h3>Summary of Changes</h3><p>No specialization changes</p>';
          return http.Response(
            jsonEncode({
              'message': {
                'name': 'HCP-PROF-2026-00068',
                'hcp_name': 'HCP-0006277',
                'profile_action': 'Existing HCP',
                'workflow_state': submissionState,
                'application_status': submissionAppStatus,
                'change_summary_html': submissionHtml,
              },
            }),
            200,
          );
        }

        // 6. Post-Processed set_value restoring rich Summary of Changes HTML & changes_json
        if (method == 'POST' && path.endsWith('/frappe.client.set_value')) {
          final fn = body?['fieldname'];
          if (fn is Map && fn.containsKey('change_summary_html')) {
            sawSetValueRestoreHtml = true;
            submissionHtml = fn['change_summary_html'].toString();
            if (fn['changes_json'] != null) {
              submissionJson = fn['changes_json'].toString();
            }
          }
          return http.Response(jsonEncode({'message': {'name': 'HCP-PROF-2026-00068'}}), 200);
        }

        return http.Response('{}', 404);
      };

      final outcome = await api.ensureSubmissionWorkflowState(
        submissionName: 'HCP-PROF-2026-00068',
        effectiveProfileAction: 'Existing HCP',
        actionToApply: 'Submit for Processing',
        targetWfState: 'Processed',
        targetAppStatus: 'Applied',
        seedDoc: {
          'name': 'HCP-PROF-2026-00068',
          'hcp_name': 'HCP-0006277',
          'profile_action': 'Existing HCP',
          'change_summary_html': submissionHtml,
          'changes_json': submissionJson,
          'table_specialties': tableSpecialties,
        },
        maxAttempts: 3,
      );

      // Confirmed Processed in 2 total apply_workflow calls (1st hits KeyError, Stage 1B succeeds)
      expect(outcome.confirmed, isTrue);
      expect(outcome.liveWorkflowState, equals('Processed'));
      expect(applyWorkflowCalls, equals(2));

      // Universal HCP has additive real dental specialties with SPEC-00115 stripped
      expect(liveHcpSpecs, [
        {'hcp_specialty': 'SPEC-00025'},
        {'hcp_specialty': 'SPEC-00026'},
      ]);

      // All HCP Accounts were restored cleanly to their original snapshots (no collateral changes!)
      expect(liveAccSpecs['HCP-ACC-CORE-2'], [
        {'hcp_specialty': 'SPEC-00106'},
      ]);
      expect(liveAccSpecs['HCP-ACC-INOVA-1'], [
        {'hcp_specialty': 'SPEC-00115'},
      ]);

      // Rich mobile Summary of Changes HTML preserved post-Processed
      expect(sawSetValueRestoreHtml, isTrue);
      expect(submissionHtml, contains('General Dentistry, Orthodontics'));
    });

    test('rolls back HCP and HCP Account snapshots cleanly in finally if Stage 1B recovery fails', () async {
      final api = ApiService.forTest();
      api.workflowRetryDelayForTesting = Duration.zero;

      List<Map<String, dynamic>> liveHcpSpecs = [
        {'hcp_specialty': 'SPEC-00115'},
      ];
      List<Map<String, dynamic>> liveAccSpecs = [
        {'hcp_specialty': 'SPEC-00106'},
      ];

      api.workflowHttpOverrideForTesting = (method, uri, body) async {
        final path = uri.path;
        if (method == 'GET' && path.endsWith('/HCP%20Profile%20Submission/HCP-PROF-FAIL-1')) {
          return http.Response(
            jsonEncode({
              'data': {
                'name': 'HCP-PROF-FAIL-1',
                'hcp_name': 'HCP-0006277',
                'workflow_state': 'Draft',
                'table_specialties': [
                  {'hcp_specialty': 'SPEC-00025'},
                ],
              },
            }),
            200,
          );
        }
        if (path.endsWith('/HCP/HCP-0006277')) {
          if (method == 'GET') {
            return http.Response(
              jsonEncode({'data': {'name': 'HCP-0006277', 'hcp_specialty': liveHcpSpecs}}),
              200,
            );
          }
          if (method == 'PUT') {
            liveHcpSpecs = (body?['hcp_specialty'] as List)
                .map((e) => Map<String, dynamic>.from(e as Map))
                .toList();
            return http.Response(jsonEncode({'data': {'name': 'HCP-0006277'}}), 200);
          }
        }
        if (method == 'GET' && path.endsWith('/HCP%20Account')) {
          return http.Response(jsonEncode({'data': [{'name': 'HCP-ACC-1'}]}), 200);
        }
        if (path.endsWith('/HCP%20Account/HCP-ACC-1')) {
          if (method == 'GET') {
            return http.Response(
              jsonEncode({'data': {'name': 'HCP-ACC-1', 'specialization': liveAccSpecs}}),
              200,
            );
          }
          if (method == 'PUT') {
            liveAccSpecs = (body?['specialization'] as List)
                .map((e) => Map<String, dynamic>.from(e as Map))
                .toList();
            return http.Response(jsonEncode({'data': {'name': 'HCP-ACC-1'}}), 200);
          }
        }
        if (method == 'POST' && path.endsWith('/frappe.model.workflow.apply_workflow')) {
          return http.Response(
            jsonEncode({'exception': "KeyError: 'sub_specialty'", 'exc_type': 'KeyError'}),
            500,
          );
        }
        return http.Response(jsonEncode({'exception': 'Simulated server failure'}), 500);
      };

      final outcome = await api.ensureSubmissionWorkflowState(
        submissionName: 'HCP-PROF-FAIL-1',
        effectiveProfileAction: 'Existing HCP',
        actionToApply: 'Submit for Processing',
        targetWfState: 'Processed',
        targetAppStatus: 'Applied',
        maxAttempts: 2,
      );

      expect(outcome.confirmed, isFalse);
      // Both HCP and HCP Account must be 100% restored to their original snapshots
      expect(liveHcpSpecs, [
        {'hcp_specialty': 'SPEC-00115'},
      ]);
      expect(liveAccSpecs, [
        {'hcp_specialty': 'SPEC-00106'},
      ]);
    });
  });
}

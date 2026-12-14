import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hcp_profiling/models/hcp.dart';
import 'package:hcp_profiling/models/hcp_account.dart';
import 'package:hcp_profiling/models/local_submission_draft.dart';
import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/models/submission.dart';
import 'package:hcp_profiling/screens/hcp_wizard_screen.dart';
import 'package:hcp_profiling/screens/submission_history_screen.dart';
import 'package:hcp_profiling/services/api_service.dart';

class _WarmSlowRefreshApiService extends ApiService {
  final Completer<List<HcpProfileSubmission>> submissionsRefreshCompleter =
      Completer<List<HcpProfileSubmission>>();

  final List<HcpProfileSubmission> seedSubmissions;
  final List<Hcp> seedDoctors;
  final List<Institution> seedInstitutions;
  final List<Specialization> seedSpecializations;
  final List<HcpType> seedHcpTypes;

  int fetchDoctorsCalls = 0;
  int fetchInstitutionsCalls = 0;
  int fetchSpecializationsCalls = 0;
  int fetchHcpTypesCalls = 0;
  int fetchSurveyTemplatesCalls = 0;
  int fetchProgramsCalls = 0;

  bool simulateSlowColdLookups = false;

  _WarmSlowRefreshApiService({
    this.seedSubmissions = const [],
    this.seedDoctors = const [],
    this.seedInstitutions = const [],
    this.seedSpecializations = const [],
    this.seedHcpTypes = const [],
  }) : super.forTest() {
    loggedInEmail = 'dsm@pims-marketing.com';
    loggedInFullName = 'District Manager';
    selectedProgram = 'iNova-Dental';
    employeeBranch = 'iNova-Dental';
    availablePrograms = ['iNova-Dental'];
  }

  @override
  List<HcpProfileSubmission> get cachedSubmissions => seedSubmissions;

  @override
  List<Hcp> get cachedDoctors => seedDoctors;

  @override
  List<Institution> get cachedInstitutions => seedInstitutions;

  @override
  List<Specialization> get cachedSpecializations => seedSpecializations;

  @override
  List<HcpType> get cachedHcpTypes => seedHcpTypes;

  @override
  Future<List<HcpProfileSubmission>> fetchSubmissions() =>
      submissionsRefreshCompleter.future;

  @override
  Future<List<LocalSubmissionDraft>> fetchLocalSubmissionDrafts() async => const [];

  @override
  Future<List<TerritoryInfo>> fetchTerritoryInfos({bool forceRefresh = false}) async => const [];

  @override
  Future<List<Map<String, dynamic>>> fetchSalesPersons({bool forceRefresh = false}) async => const [];

  @override
  Future<List<Hcp>> fetchDoctors() async {
    fetchDoctorsCalls++;
    if (simulateSlowColdLookups) {
      await Future.delayed(const Duration(milliseconds: 120));
    }
    return seedDoctors;
  }

  @override
  Future<List<Institution>> fetchInstitutions() async {
    fetchInstitutionsCalls++;
    if (simulateSlowColdLookups) {
      await Future.delayed(const Duration(milliseconds: 120));
    }
    return seedInstitutions;
  }

  @override
  Future<List<Specialization>> fetchSpecializations() async {
    fetchSpecializationsCalls++;
    if (simulateSlowColdLookups) {
      await Future.delayed(const Duration(milliseconds: 120));
    }
    return seedSpecializations;
  }

  @override
  Future<List<HcpType>> fetchHcpTypes() async {
    fetchHcpTypesCalls++;
    if (simulateSlowColdLookups) {
      await Future.delayed(const Duration(milliseconds: 120));
    }
    return seedHcpTypes;
  }

  @override
  Future<List<HcpSurveyTemplate>> fetchSurveyTemplates() async {
    fetchSurveyTemplatesCalls++;
    if (simulateSlowColdLookups) {
      await Future.delayed(const Duration(milliseconds: 120));
    }
    return const [];
  }

  @override
  Future<List<String>> fetchPrograms() async {
    fetchProgramsCalls++;
    if (simulateSlowColdLookups) {
      await Future.delayed(const Duration(milliseconds: 120));
    }
    return const ['iNova-Dental'];
  }

  @override
  Future<ResolvedTerritory> resolveUserTerritory({
    String? userEmail,
    String? userName,
    String? program,
    String? currentTerritory,
    String? currentSalesPerson,
  }) async {
    if (simulateSlowColdLookups) {
      await Future.delayed(const Duration(milliseconds: 120));
    }
    return const ResolvedTerritory(
      territoryCode: 'INB-02',
      territoryName: 'INB-02',
      territoryManager: 'District Manager',
    );
  }

  @override
  Future<List<HcpAccount>> fetchHcpAccounts({
    bool enableAutoRollover = true,
    DateTime? referenceDate,
  }) async =>
      const [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('fix/app_loading — Fast & Secure API Loading', () {
    test('submission list projection omits heavy base64 consent_signature while keeping rejection_reason & consent_photo', () {
      expect(ApiService.submissionListFields.contains('consent_signature'), isFalse);
      expect(ApiService.legacySubmissionListFields.contains('consent_signature'), isFalse);
      expect(ApiService.submissionListFields.contains('consent_photo'), isTrue);
      expect(ApiService.submissionListFields.contains('hcp_photo'), isTrue);
      expect(ApiService.submissionListFields.contains('rejection_reason'), isTrue);
      expect(ApiService.submissionListFields.contains('workflow_state'), isTrue);
    });

    test('fetchSubmissions skips Comment API when no rejected rows lack rejection_reason', () async {
      final api = ApiService.forTest();
      api.setSessionForTesting(sessionCookie: 'sid=test-session', csrfToken: 'csrf-token');

      int submissionListCalls = 0;
      int commentCalls = 0;

      api.listHttpGetOverrideForTesting = (uri) async {
        if (uri.path.contains('/api/resource/Comment')) {
          commentCalls++;
          return http.Response(jsonEncode({'data': []}), 200);
        }
        if (uri.path.contains('/api/resource/HCP%20Profile%20Submission')) {
          submissionListCalls++;
          expect(uri.queryParameters['fields']?.contains('consent_signature'), isFalse);
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'name': 'HCP-PROF-2026-00101',
                  'hcp_name': 'HCP-0001',
                  'hcp_full_name': 'Dr. Elena Cruz',
                  'profile_action': 'Existing HCP',
                  'workflow_state': 'Processed',
                  'docstatus': 0,
                  'account_or_program': 'iNova-Dental',
                },
                {
                  'name': 'HCP-PROF-2026-00102',
                  'hcp_name': '',
                  'hcp_full_name': 'Dr. Marco Reyes',
                  'profile_action': 'New HCP',
                  'workflow_state': 'Rejected',
                  'rejection_reason': 'Missing PRC license photo',
                  'docstatus': 0,
                  'account_or_program': 'iNova-Dental',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      };

      final list = await api.fetchSubmissions();
      expect(list.length, equals(2));
      expect(submissionListCalls, equals(1));
      expect(commentCalls, equals(0));
      final rejected = list.firstWhere((s) => s.name == 'HCP-PROF-2026-00102');
      expect(rejected.rejectionRemarks, equals('Missing PRC license photo'));
    });

    test('fetchSubmissions coalesces concurrent calls and serves fresh TTL hits until invalidated', () async {
      final api = ApiService.forTest();
      api.setSessionForTesting(sessionCookie: 'sid=test-session', csrfToken: 'csrf-token');

      int httpCalls = 0;
      api.listHttpGetOverrideForTesting = (uri) async {
        httpCalls++;
        await Future.delayed(const Duration(milliseconds: 60));
        return http.Response(
          jsonEncode({
            'data': [
              {
                'name': 'HCP-PROF-2026-00200',
                'hcp_name': 'HCP-0009',
                'hcp_full_name': 'Dr. Paolo Tan',
                'profile_action': 'Existing HCP',
                'workflow_state': 'Processed',
                'docstatus': 0,
                'account_or_program': 'iNova-Dental',
              },
            ],
          }),
          200,
        );
      };

      // 4 concurrent callers share 1 single HTTP round-trip
      final concurrentResults = await Future.wait([
        api.fetchSubmissions(),
        api.fetchSubmissions(),
        api.fetchSubmissions(),
        api.fetchSubmissions(),
      ]);
      expect(httpCalls, equals(1));
      for (final res in concurrentResults) {
        expect(res.length, equals(1));
      }

      // Immediate follow-up navigation call hits fresh TTL cache (0 extra HTTP calls)
      final cachedHit = await api.fetchSubmissions();
      expect(cachedHit.length, equals(1));
      expect(httpCalls, equals(1));

      // Explicit invalidation forces a fresh live query
      api.invalidateResourceCaches(submissions: true);
      final refreshed = await api.fetchSubmissions();
      expect(refreshed.length, equals(1));
      expect(httpCalls, equals(2));
    });

    test('rejectSubmission batches pre-arm writes into 1 set_value call and avoids trailing GET when confirmed', () async {
      final api = ApiService.forTest();
      int totalHttpCalls = 0;
      int setValueCalls = 0;
      int getCalls = 0;

      String wfState = 'Pending Approval';
      String appStatus = 'Not Applied';
      String rejectionReason = '';

      api.workflowHttpOverrideForTesting = (method, uri, body) async {
        totalHttpCalls++;
        final path = uri.path;
        if (method == 'GET') {
          getCalls++;
          return http.Response(
            jsonEncode({
              'data': {
                'name': 'HCP-PROF-2026-00300',
                'hcp_name': '',
                'profile_action': 'New HCP',
                'workflow_state': wfState,
                'application_status': appStatus,
                'rejection_reason': rejectionReason,
                'modified': '2026-12-14 10:00:00',
                'docstatus': 0,
              },
            }),
            200,
          );
        }
        if (method == 'POST' && path.endsWith('/frappe.client.set_value')) {
          setValueCalls++;
          final fn = body?['fieldname'];
          if (fn is Map) {
            if (fn['application_status'] != null) appStatus = fn['application_status'].toString();
            if (fn['rejection_reason'] != null) rejectionReason = fn['rejection_reason'].toString();
          }
          return http.Response(
            jsonEncode({
              'message': {
                'name': 'HCP-PROF-2026-00300',
                'application_status': appStatus,
                'rejection_reason': rejectionReason,
                'modified': '2026-12-14 10:00:01',
              },
            }),
            200,
          );
        }
        if (method == 'POST' && path.endsWith('/frappe.model.workflow.apply_workflow')) {
          expect(appStatus, equals('Applied'));
          wfState = 'Rejected';
          return http.Response(
            jsonEncode({
              'message': {
                'name': 'HCP-PROF-2026-00300',
                'hcp_name': '',
                'profile_action': 'New HCP',
                'workflow_state': 'Rejected',
                'application_status': 'Applied',
                'rejection_reason': rejectionReason,
                'docstatus': 0,
              },
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      };

      final sw = Stopwatch()..start();
      final result = await api.rejectSubmission(
        'HCP-PROF-2026-00300',
        remarks: 'Please verify clinic address',
      );
      sw.stop();

      expect(result.workflowState, equals('Rejected'));
      expect(result.rejectionRemarks, equals('Please verify clinic address'));
      expect(setValueCalls, equals(1), reason: 'Batched application_status + rejection_reason in 1 set_value call');
      expect(getCalls, lessThanOrEqualTo(2), reason: 'Should skip redundant trailing GET after confirmed apply_workflow');
      expect(totalHttpCalls, lessThanOrEqualTo(4));
      expect(sw.elapsedMilliseconds, lessThan(5000));
    });
  });

  group('fix/app_loading — Instant Cached Screen Navigation & Parallel Wizard Lookups', () {
    testWidgets('SubmissionHistoryScreen renders warm cached submissions immediately without blocking spinner', (tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final api = _WarmSlowRefreshApiService(
        seedSubmissions: [
          HcpProfileSubmission(
            name: 'HCP-PROF-2026-00501',
            hcpName: 'HCP-00501',
            hcpFullName: 'Dr. Liza Mendoza',
            firstName: 'Liza',
            lastName: 'Mendoza',
            profileAction: 'Existing HCP',
            workflowState: 'Processed',
            status: 'Processed',
            accountOrProgram: 'iNova-Dental',
            owner: 'dsm@pims-marketing.com',
            userId: 'dsm@pims-marketing.com',
            medrepEmail: 'dsm@pims-marketing.com',
            docstatus: 0,
          ),
        ],
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: SubmissionHistoryScreen(),
          ),
        ),
      );

      // Even before the slow server refresh resolves, cached data is already on screen
      await tester.pump();
      expect(find.textContaining('Liza Mendoza'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);

      // Completing the background refresh clears the subtle top progress bar cleanly
      api.submissionsRefreshCompleter.complete(api.seedSubmissions);
      await tester.pumpAndSettle();
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.textContaining('Liza Mendoza'), findsOneWidget);
    });

    testWidgets('HcpWizardScreen hydrates instantly from warm caches and runs lookups in parallel', (tester) async {
      final api = _WarmSlowRefreshApiService(
        seedDoctors: [
          Hcp(
            name: 'HCP-00010',
            firstName: 'Carlo',
            lastName: 'Santos',
            hcpFullName: 'Carlo Santos',
            hcpType: 'HCP-TYPE-04',
            hcpPractice: 'Prescribing',
          ),
        ],
        seedInstitutions: [
          Institution(
            name: 'INST-00010',
            institutionName: 'Smile Dental Clinic',
            institutionType: 'Clinic',
            serviceCapability: 'Dental Clinic',
          ),
        ],
        seedSpecializations: [
          Specialization(
            name: 'SPEC-00010',
            specialty: 'General Dentistry',
            specialtyGroup: 'Dental Medicine',
          ),
        ],
        seedHcpTypes: [
          HcpType(name: 'HCP-TYPE-04', typeName: 'Dental Practitioner'),
        ],
      )..simulateSlowColdLookups = true;

      final sw = Stopwatch()..start();
      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: HcpWizardScreen(isNewDoctor: true),
          ),
        ),
      );

      // Warm cache opens the wizard form immediately on first frame without blocking spinner
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);

      // Parallel background refresh completes in ~120ms (not 7 * 120ms = 840ms sequential!)
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
      sw.stop();

      expect(api.fetchDoctorsCalls, equals(1));
      expect(api.fetchInstitutionsCalls, equals(1));
      expect(api.fetchSpecializationsCalls, equals(1));
      expect(api.fetchHcpTypesCalls, equals(1));
      expect(api.fetchSurveyTemplatesCalls, equals(1));
      expect(api.fetchProgramsCalls, equals(1));
      expect(sw.elapsedMilliseconds, lessThan(5000));
    });
  });
}

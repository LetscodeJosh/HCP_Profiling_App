import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hcp_profiling/models/submission.dart';
import 'package:hcp_profiling/services/api_service.dart';
import 'package:hcp_profiling/services/db_helper.dart';

class _InPlaceRecoveryApiService extends ApiService {
  int createCalls = 0;
  final List<({String name, String action, String? profileAction})> workflowCalls = [];

  _InPlaceRecoveryApiService() : super.forTest() {
    setOfflineStoreForTesting(InMemoryOfflineSyncStore());
    setSubmissionDraftStoreForTesting(InMemorySubmissionDraftStore());
  }

  @override
  Future<HcpProfileSubmission> createSubmission(HcpProfileSubmission submission) async {
    createCalls++;
    // Simulate ERPNext returning Draft after an aborted initial transition
    return submission.copyWith(
      name: 'HCP-PROF-2026-00777',
      profileAction: 'Existing HCP',
      workflowState: 'Draft',
      status: 'Draft',
      applicationStatus: 'Not Applied',
    );
  }

  @override
  Future<HcpProfileSubmission> applyWorkflowAction(
    HcpProfileSubmission submission,
    String action, {
    String remarks = '',
  }) async {
    workflowCalls.add((
      name: submission.name ?? '',
      action: action,
      profileAction: submission.profileAction,
    ));
    return submission.copyWith(
      workflowState: 'Processed',
      status: 'Processed',
      applicationStatus: 'Applied',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Existing HCP Processed Workflow Plan & Schema Cleanliness', () {
    test('resolveSubmissionWorkflowPlan forces Processed (never Draft) for all Existing HCP variants', () {
      // Explicit Existing HCP even if Draft was passed
      final p1 = ApiService.resolveSubmissionWorkflowPlan(
        profileAction: 'Existing HCP',
        hcpName: 'HCP-0001234',
        requestedWorkflowState: 'Draft',
      );
      expect(p1.effectiveProfileAction, 'Existing HCP');
      expect(p1.actionToApply, 'Submit for Processing');
      expect(p1.targetWorkflowState, 'Processed');
      expect(p1.targetApplicationStatus, 'Applied');
      expect(p1.targetDocstatus, 0);

      // Existing doctor identified by hcpName when profileAction omitted
      final p2 = ApiService.resolveSubmissionWorkflowPlan(
        profileAction: '',
        hcpName: 'HCP-0009999',
        requestedWorkflowState: null,
      );
      expect(p2.effectiveProfileAction, 'Existing HCP');
      expect(p2.actionToApply, 'Submit for Processing');
      expect(p2.targetWorkflowState, 'Processed');
      expect(p2.targetApplicationStatus, 'Applied');

      // New HCP remains strictly Pending Approval (managerial approval untouched)
      final p3 = ApiService.resolveSubmissionWorkflowPlan(
        profileAction: 'New HCP',
        hcpName: '',
        requestedWorkflowState: 'Pending Approval',
      );
      expect(p3.effectiveProfileAction, 'New HCP');
      expect(p3.actionToApply, 'Submit for Approval');
      expect(p3.targetWorkflowState, 'Pending Approval');
      expect(p3.targetApplicationStatus, 'Not Applied');
      expect(p3.targetDocstatus, 0);
    });

    test('buildSubmissionWorkflowStateFields strictly omits non-existent status field', () {
      final fields = ApiService.buildSubmissionWorkflowStateFields(
        targetWorkflowState: 'Processed',
        targetApplicationStatus: 'Applied',
        effectiveProfileAction: 'Existing HCP',
        consentPhoto: '/files/consent_ok.jpg',
      );

      expect(fields['workflow_state'], 'Processed');
      expect(fields['application_status'], 'Applied');
      expect(fields['profile_action'], 'Existing HCP');
      expect(fields['consent_photo'], '/files/consent_ok.jpg');
      expect(fields.containsKey('status'), isFalse);
      expect(fields.containsKey('docstatus'), isFalse);
    });
  });

  group('ensureSubmissionWorkflowState deterministic Processed recovery', () {
    test('recovers cleanly from HTTP 409 TimestampMismatchError via fresh GET + apply_workflow retry', () async {
      final api = ApiService.forTest();
      addTearDown(api.dispose);
      api.workflowRetryDelayForTesting = Duration.zero;

      String serverState = 'Draft';
      String serverModified = '2026-12-10 17:20:00.000001';
      int wfAttempts = 0;

      api.workflowHttpOverrideForTesting = (method, uri, body) async {
        final path = uri.path;
        if (method == 'GET' && path.contains('HCP-PROF-2026-ARNO')) {
          return http.Response(
            jsonEncode({
              'data': {
                'name': 'HCP-PROF-2026-ARNO',
                'modified': serverModified,
                'workflow_state': serverState,
                'application_status': serverState == 'Processed' ? 'Applied' : 'Not Applied',
                'profile_action': 'Existing HCP',
              },
            }),
            200,
          );
        }
        if (method == 'POST' && path.endsWith('apply_workflow')) {
          wfAttempts++;
          expect((body?['doc'] as Map?)?.containsKey('status'), isFalse);
          if (wfAttempts == 1) {
            // Simulate survey_response PUT having bumped modified timestamp
            serverModified = '2026-12-10 17:20:01.555555';
            return http.Response('{"exc_type":"TimestampMismatchError"}', 409);
          }
          expect((body?['doc'] as Map?)?['modified'], '2026-12-10 17:20:01.555555');
          expect(body?['action'], 'Submit for Processing');
          serverState = 'Processed';
          return http.Response(
            jsonEncode({
              'message': {
                'name': 'HCP-PROF-2026-ARNO',
                'modified': serverModified,
                'workflow_state': 'Processed',
                'application_status': 'Applied',
                'profile_action': 'Existing HCP',
              },
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      };

      final outcome = await api.ensureSubmissionWorkflowState(
        submissionName: 'HCP-PROF-2026-ARNO',
        effectiveProfileAction: 'Existing HCP',
        actionToApply: 'Submit for Processing',
        targetWfState: 'Processed',
        targetAppStatus: 'Applied',
      );

      expect(outcome.confirmed, isTrue);
      expect(outcome.liveWorkflowState, 'Processed');
      expect(wfAttempts, 2);
    });

    test('falls back to schema-clean set_value without status key when apply_workflow times out', () async {
      final api = ApiService.forTest();
      addTearDown(api.dispose);
      api.workflowRetryDelayForTesting = Duration.zero;

      String serverState = 'Draft';
      int wfAttempts = 0;
      Map<String, dynamic>? capturedSetValueFields;

      api.workflowHttpOverrideForTesting = (method, uri, body) async {
        final path = uri.path;
        if (method == 'GET') {
          return http.Response(
            jsonEncode({
              'data': {
                'name': 'HCP-PROF-2026-TIMEOUT',
                'workflow_state': serverState,
                'application_status': serverState == 'Processed' ? 'Applied' : 'Not Applied',
                'profile_action': 'Existing HCP',
              },
            }),
            200,
          );
        }
        if (method == 'POST' && path.endsWith('apply_workflow')) {
          wfAttempts++;
          throw TimeoutException('Simulated ERPNext apply_workflow timeout');
        }
        if (method == 'POST' && path.endsWith('frappe.client.set_value')) {
          final fn = body?['fieldname'];
          if (fn is Map) {
            capturedSetValueFields = Map<String, dynamic>.from(fn);
            serverState = (fn['workflow_state'] ?? serverState).toString();
          }
          return http.Response('{"message": {"workflow_state": "Processed"}}', 200);
        }
        return http.Response('{}', 500);
      };

      final outcome = await api.ensureSubmissionWorkflowState(
        submissionName: 'HCP-PROF-2026-TIMEOUT',
        effectiveProfileAction: 'Existing HCP',
        actionToApply: 'Submit for Processing',
        targetWfState: 'Processed',
        targetAppStatus: 'Applied',
        maxAttempts: 2,
      );

      expect(wfAttempts, 2);
      expect(capturedSetValueFields, isNotNull);
      expect(capturedSetValueFields!.containsKey('status'), isFalse);
      expect(capturedSetValueFields!['workflow_state'], 'Processed');
      expect(capturedSetValueFields!['application_status'], 'Applied');
      expect(outcome.confirmed, isTrue);
      expect(outcome.liveWorkflowState, 'Processed');
    });

    test('never masks an unconfirmed Draft server state as Processed when every endpoint fails', () async {
      final api = ApiService.forTest();
      addTearDown(api.dispose);
      api.workflowRetryDelayForTesting = Duration.zero;

      api.workflowHttpOverrideForTesting = (method, uri, body) async {
        if (method == 'GET') {
          return http.Response(
            jsonEncode({
              'data': {
                'name': 'HCP-PROF-2026-STUCK',
                'workflow_state': 'Draft',
                'application_status': 'Not Applied',
                'profile_action': 'Existing HCP',
              },
            }),
            200,
          );
        }
        return http.Response('{"exc_type":"WorkflowPermissionError"}', 403);
      };

      final outcome = await api.ensureSubmissionWorkflowState(
        submissionName: 'HCP-PROF-2026-STUCK',
        effectiveProfileAction: 'Existing HCP',
        actionToApply: 'Submit for Processing',
        targetWfState: 'Processed',
        targetAppStatus: 'Applied',
        maxAttempts: 2,
      );

      expect(outcome.confirmed, isFalse);
      expect(outcome.liveWorkflowState, 'Draft');
    });

    test('submitProfileOfflineAware enforces in-place Processed recovery without duplicate insert', () async {
      final api = _InPlaceRecoveryApiService();
      addTearDown(api.dispose);
      api.setOfflineModeForTesting(false);
      api.loggedInEmail = 'dental.medrep@pmii-marketing.com';

      final existingSub = HcpProfileSubmission(
        hcpName: 'HCP-0005555',
        hcpFullName: 'Arno Erven Sulit Medina',
        firstName: 'Arno Erven',
        middleName: 'Sulit',
        lastName: 'Medina',
        profileAction: 'Existing HCP',
        workflowState: 'Processed',
        consentPrivacyUnderstood: true,
        accountOrProgram: 'iNova-Dental',
      );

      final result = await api.submitProfileOfflineAware(
        submission: existingSub,
        isExistingDoctor: true,
        isResubmission: false,
      );

      expect(result.queuedOffline, isFalse);
      expect(api.createCalls, 1); // Strictly single insert — zero duplicates
      expect(api.workflowCalls, hasLength(1));
      expect(api.workflowCalls.first.name, 'HCP-PROF-2026-00777');
      expect(api.workflowCalls.first.action, 'Submit for Processing');
      expect(api.workflowCalls.first.profileAction, 'Existing HCP');
      expect(result.submission.workflowState, 'Processed');
      expect(result.submission.applicationStatus, 'Applied');
    });
  });
}

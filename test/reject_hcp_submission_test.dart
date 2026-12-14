import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:hcp_profiling/models/submission.dart';
import 'package:hcp_profiling/services/api_service.dart';

class _ResubmitOrderApiService extends ApiService {
  final List<String> callOrder = [];
  HcpProfileSubmission? lastUpdatedSubmission;

  _ResubmitOrderApiService() : super.forTest();

  @override
  Future<HcpProfileSubmission> applyWorkflowAction(
    HcpProfileSubmission submission,
    String action, {
    String remarks = '',
  }) async {
    callOrder.add('applyWorkflowAction:$action');
    return submission.copyWith(
      workflowState: 'Pending Approval',
      status: 'Pending Approval',
      docstatus: 0,
    );
  }

  @override
  Future<HcpProfileSubmission> updateSubmission(
    String submissionName,
    HcpProfileSubmission submission,
  ) async {
    callOrder.add('updateSubmission:${submission.workflowState}');
    lastUpdatedSubmission = submission;
    return submission;
  }
}

void main() {
  group('DSM Reject HCP Profile Submission & MedRep Resubmit Loop (fix/reject_hcpsubmission)', () {
    test('pre-arms application_status and rejection_reason BEFORE apply_workflow(Reject) so New HCP transitions cleanly to Rejected without HTTP 417 or post-reject 404', () async {
      final api = ApiService.forTest();

      String wfState = 'Pending Approval';
      String appStatus = 'Not Applied';
      String rejectionReason = '';
      String profileAction = 'New HCP';
      int postRejectWrites = 0;
      bool sawFakeStatusField = false;
      bool sawDocstatusInSetValue = false;

      api.workflowHttpOverrideForTesting = (method, uri, body) async {
        final path = uri.path;

        if (method == 'GET' && path.endsWith('/HCP%20Profile%20Submission/HCP-PROF-2026-00088')) {
          return http.Response(
            jsonEncode({
              'data': {
                'name': 'HCP-PROF-2026-00088',
                'hcp_name': '',
                'hcp_full_name': 'Mauriz Na Taytayan',
                'profile_action': profileAction,
                'workflow_state': wfState,
                'application_status': appStatus,
                'rejection_reason': rejectionReason,
                'docstatus': 0,
              },
            }),
            200,
          );
        }

        if (method == 'POST' && path.endsWith('/frappe.client.set_value')) {
          // Reproduce exact ERPNext server bug: ANY write while already in Rejected state
          // on a New HCP throws 404 DoesNotExistError ("HCP None not found")!
          if (wfState == 'Rejected') {
            postRejectWrites++;
            return http.Response(
              jsonEncode({'exc_type': 'DoesNotExistError', 'exception': 'HCP None not found'}),
              404,
            );
          }
          final fn = body?['fieldname'];
          if (fn is Map) {
            if (fn.containsKey('status')) sawFakeStatusField = true;
            if (fn.containsKey('docstatus')) sawDocstatusInSetValue = true;
            if (fn['application_status'] != null) appStatus = fn['application_status'].toString();
            if (fn['rejection_reason'] != null) rejectionReason = fn['rejection_reason'].toString();
            if (fn['workflow_state'] != null) wfState = fn['workflow_state'].toString();
          } else if (fn is String) {
            final val = (body?['value'] ?? '').toString();
            if (fn == 'status') sawFakeStatusField = true;
            if (fn == 'docstatus') sawDocstatusInSetValue = true;
            if (fn == 'application_status') appStatus = val;
            if (fn == 'rejection_reason') rejectionReason = val;
            if (fn == 'profile_action') profileAction = val;
            if (fn == 'workflow_state') wfState = val;
          }
          return http.Response(jsonEncode({'message': {'name': 'HCP-PROF-2026-00088'}}), 200);
        }

        if (method == 'POST' && path.endsWith('/frappe.model.workflow.apply_workflow')) {
          expect(body?['action'], equals('Reject'));
          // Reproduce exact ERPNext 417 bug when application_status is NOT pre-armed as 'Applied'
          if (appStatus != 'Applied') {
            return http.Response(
              jsonEncode({
                'exc_type': 'ValidationError',
                'exception': 'frappe.exceptions.ValidationError: An error occurred while applying the approved profile changes.',
              }),
              417,
            );
          }
          // Verify doc is passed as JSON string without fake 'status' key
          expect(body?['doc'], isA<String>());
          final parsedDoc = jsonDecode(body!['doc'] as String) as Map<String, dynamic>;
          expect(parsedDoc.containsKey('status'), isFalse);

          wfState = 'Rejected';
          return http.Response(
            jsonEncode({
              'message': {
                'name': 'HCP-PROF-2026-00088',
                'hcp_name': '',
                'hcp_full_name': 'Mauriz Na Taytayan',
                'profile_action': profileAction,
                'workflow_state': wfState,
                'application_status': appStatus,
                'rejection_reason': rejectionReason,
                'docstatus': 0,
              },
            }),
            200,
          );
        }

        return http.Response('{}', 404);
      };

      final result = await api.rejectSubmission(
        'HCP-PROF-2026-00088',
        remarks: 'Please complete clinic address and PRC number',
      );

      expect(result.workflowState, equals('Rejected'));
      expect(result.isRejected, isTrue);
      expect(result.docstatus, equals(0));
      expect(result.rejectionRemarks, equals('Please complete clinic address and PRC number'));
      expect(wfState, equals('Rejected'));
      expect(rejectionReason, equals('Please complete clinic address and PRC number'));
      expect(postRejectWrites, equals(0));
      expect(sawFakeStatusField, isFalse);
      expect(sawDocstatusInSetValue, isFalse);
    });

    test('falls back to schema-clean set_value when DSM apply_workflow returns 417 WorkflowPermissionError', () async {
      final api = ApiService.forTest();

      String wfState = 'Pending Approval';
      String appStatus = 'Not Applied';
      String rejectionReason = '';
      bool sawFakeStatus = false;

      api.workflowHttpOverrideForTesting = (method, uri, body) async {
        final path = uri.path;
        if (method == 'GET' && path.endsWith('/HCP%20Profile%20Submission/HCP-PROF-2026-00089')) {
          return http.Response(
            jsonEncode({
              'data': {
                'name': 'HCP-PROF-2026-00089',
                'hcp_name': '',
                'profile_action': 'New HCP',
                'workflow_state': wfState,
                'application_status': appStatus,
                'rejection_reason': rejectionReason,
                'docstatus': 0,
              },
            }),
            200,
          );
        }
        if (method == 'POST' && path.endsWith('/frappe.model.workflow.apply_workflow')) {
          return http.Response(
            jsonEncode({'exception': 'frappe.model.workflow.WorkflowPermissionError: Not allowed'}),
            417,
          );
        }
        if (method == 'POST' && path.endsWith('/frappe.client.set_value')) {
          final fn = body?['fieldname'];
          if (fn is Map) {
            if (fn.containsKey('status') || fn.containsKey('docstatus')) {
              sawFakeStatus = true;
              return http.Response(jsonEncode({'exception': 'Invalid column'}), 417);
            }
            if (fn['workflow_state'] != null) wfState = fn['workflow_state'].toString();
            if (fn['application_status'] != null) appStatus = fn['application_status'].toString();
            if (fn['rejection_reason'] != null) rejectionReason = fn['rejection_reason'].toString();
          } else if (fn is String) {
            final val = (body?['value'] ?? '').toString();
            if (fn == 'application_status') appStatus = val;
            if (fn == 'rejection_reason') rejectionReason = val;
            if (fn == 'workflow_state') wfState = val;
          }
          return http.Response(jsonEncode({'message': {'name': 'HCP-PROF-2026-00089'}}), 200);
        }
        return http.Response('{}', 404);
      };

      final result = await api.rejectSubmission(
        'HCP-PROF-2026-00089',
        remarks: 'Incomplete doctor contact details',
      );

      expect(result.workflowState, equals('Rejected'));
      expect(result.rejectionRemarks, equals('Incomplete doctor contact details'));
      expect(wfState, equals('Rejected'));
      expect(sawFakeStatus, isFalse);
    });

    test('throws when ERPNext refuses all rejection paths rather than faking Rejected state', () async {
      final api = ApiService.forTest();
      api.workflowHttpOverrideForTesting = (method, uri, body) async {
        if (method == 'GET') {
          return http.Response(
            jsonEncode({
              'data': {
                'name': 'HCP-PROF-2026-00090',
                'hcp_name': '',
                'profile_action': 'New HCP',
                'workflow_state': 'Pending Approval',
                'docstatus': 0,
              },
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'exception': 'Simulated 417 rejection error'}), 417);
      };

      await expectLater(
        api.rejectSubmission('HCP-PROF-2026-00090', remarks: 'Test remark'),
        throwsException,
      );
    });

    test('MedRep resubmission of Rejected New HCP transitions Rejected -> Pending Approval FIRST, then saves edits and clears rejectionRemarks', () async {
      final api = _ResubmitOrderApiService();
      final rejectedSub = HcpProfileSubmission(
        name: 'HCP-PROF-2026-00088',
        hcpName: '',
        hcpFullName: 'Mauriz Santos Taytayan',
        firstName: 'Mauriz',
        middleName: 'Santos',
        lastName: 'Taytayan',
        profileAction: 'New HCP',
        workflowState: 'Rejected',
        status: 'Rejected',
        rejectionRemarks: 'Please complete middle name',
        docstatus: 0,
      );

      final outcome = await api.submitProfileOfflineAware(
        submission: rejectedSub,
        isExistingDoctor: false,
        isResubmission: true,
        existingSubmissionName: 'HCP-PROF-2026-00088',
        resubAction: 'Submit for Approval',
      );

      expect(outcome.queuedOffline, isFalse);
      expect(outcome.submission.workflowState, equals('Pending Approval'));
      expect(outcome.submission.rejectionRemarks, equals(''));
      expect(api.callOrder, equals([
        'applyWorkflowAction:Submit for Approval',
        'updateSubmission:Pending Approval',
      ]));
      expect(api.lastUpdatedSubmission?.middleName, equals('Santos'));
      expect(api.lastUpdatedSubmission?.rejectionRemarks, equals(''));
    });
  });
}

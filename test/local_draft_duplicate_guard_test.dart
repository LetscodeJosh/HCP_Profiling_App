import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hcp_profiling/models/hcp.dart';
import 'package:hcp_profiling/models/local_submission_draft.dart';
import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/models/submission.dart';
import 'package:hcp_profiling/screens/hcp_wizard_screen.dart';
import 'package:hcp_profiling/screens/submission_history_screen.dart';
import 'package:hcp_profiling/services/api_service.dart';
import 'package:hcp_profiling/services/db_helper.dart';

class _DuplicateGuardTestApiService extends ApiService {
  List<HcpProfileSubmission> mockServerSubmissions;
  int submitCallCount = 0;

  _DuplicateGuardTestApiService({
    List<HcpProfileSubmission>? mockServerSubmissions,
  })  : mockServerSubmissions = mockServerSubmissions ?? [],
        super.forTest();

  @override
  Future<List<HcpProfileSubmission>> fetchSubmissions() async =>
      List<HcpProfileSubmission>.from(mockServerSubmissions);

  @override
  Future<List<Hcp>> fetchDoctors({bool forceRefresh = false}) async => [
        Hcp(
          name: 'HCP-0006236',
          firstName: 'Caesar',
          middleName: 'O',
          lastName: 'Gutierrez',
          prcNumber: '43719',
          hcpType: 'HCP-TYPE-04',
          hcpPractice: 'Prescribing',
        ),
      ];

  @override
  Future<List<Institution>> fetchInstitutions() async => [
        Institution(
          name: 'INST-0001429',
          institutionName: 'CAINTA RIZAL - CAESAR GUTIERREZ',
          institutionType: 'Clinic',
          serviceCapability: 'Dental Clinic',
          workflowState: 'Approved',
        ),
      ];

  @override
  Future<List<Specialization>> fetchSpecializations() async => [
        Specialization(
          name: 'SPEC-00025',
          specialty: 'General Dentistry',
          specialtyGroup: 'Dental Medicine',
          isGroup: false,
        ),
      ];

  @override
  Future<List<HcpType>> fetchHcpTypes() async => [
        HcpType(name: 'HCP-TYPE-04', typeName: 'Dentist'),
      ];

  @override
  Future<List<HcpSurveyTemplate>> fetchSurveyTemplates() async => const [];

  @override
  Future<List<String>> fetchPrograms() async => const ['iNova-Dental'];

  @override
  Future<List<TerritoryInfo>> fetchTerritoryInfos({bool forceRefresh = false}) async => const [];

  @override
  Future<List<Map<String, dynamic>>> fetchSalesPersons({bool forceRefresh = false}) async => const [];

  @override
  bool canCurrentUserAccessSubmission(HcpProfileSubmission submission) => true;

  @override
  Future<ResolvedTerritory> resolveUserTerritory({
    String? userEmail,
    String? userName,
    String? program,
    String? currentTerritory,
    String? currentSalesPerson,
  }) async =>
      const ResolvedTerritory(
        territoryCode: 'INB-02',
        territoryName: 'Rizal Dental',
        territoryManager: 'Alvin Ong (inb-02)',
      );

  @override
  Future<({HcpProfileSubmission submission, bool queuedOffline})> submitProfileOfflineAware({
    required HcpProfileSubmission submission,
    required bool isExistingDoctor,
    required bool isResubmission,
    String? existingSubmissionName,
    String? resubAction,
    Hcp? existingDoctorUpdate,
    Uint8List? consentPhotoBytes,
    Uint8List? doctorPhotoBytes,
  }) async {
    submitCallCount++;
    return (submission: submission, queuedOffline: false);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ApiService.matchSubmittedDuplicateForDraft (Duplicate Draft Prevention)', () {
    test('blocks intact Existing HCP draft when already Processed in ERPNext', () {
      final match = ApiService.matchSubmittedDuplicateForDraft(
        existingSubmissions: [
          HcpProfileSubmission(
            name: 'HCP-PROF-2026-00057',
            hcpName: 'HCP-0006236',
            hcpFullName: 'Caesar O Gutierrez',
            firstName: 'Caesar',
            middleName: 'O',
            lastName: 'Gutierrez',
            prcNumber: '43719',
            hcpType: 'HCP-TYPE-04',
            hcpPractice: 'Prescribing',
            accountOrProgram: 'iNova-Dental',
            owner: 'aong@pims-marketing.com',
            workflowState: 'Processed',
            status: 'Processed',
            submissionDate: '2026-12-11 09:43:34',
          ),
        ],
        draftHcpId: 'HCP-0006236',
        draftFirstName: 'Caesar',
        draftMiddleName: 'O',
        draftLastName: 'Gutierrez',
        draftPrcNumber: '43719',
        draftProgram: 'iNova-Dental',
        draftHcpType: 'HCP-TYPE-04',
        draftHcpPractice: 'Prescribing',
        draftOwner: 'aong@pims-marketing.com',
        isNewDoctor: false,
      );

      expect(match, isNotNull);
      expect(match!.submissionId, 'HCP-PROF-2026-00057');
      expect(match.statusLabel, 'Processed');
    });

    test('blocks New HCP draft when already Pending Approval or Approved in ERPNext', () {
      final pendingMatch = ApiService.matchSubmittedDuplicateForDraft(
        existingSubmissions: [
          HcpProfileSubmission(
            name: 'HCP-PROF-2026-00088',
            hcpName: '',
            hcpFullName: 'Elena Cruz',
            firstName: 'Elena',
            lastName: 'Cruz',
            prcNumber: '98765',
            accountOrProgram: 'iNova-Dental',
            workflowState: 'Pending Approval',
          ),
        ],
        draftFirstName: 'Elena',
        draftLastName: 'Cruz',
        draftPrcNumber: '98765',
        draftProgram: 'iNova-Dental',
        isNewDoctor: true,
      );
      expect(pendingMatch, isNotNull);
      expect(pendingMatch!.statusLabel, 'Pending Approval');

      final approvedMatch = ApiService.matchSubmittedDuplicateForDraft(
        existingSubmissions: [
          HcpProfileSubmission(
            name: 'HCP-PROF-2026-00089',
            hcpName: 'HCP-0007001',
            hcpFullName: 'Elena Cruz',
            firstName: 'Elena',
            lastName: 'Cruz',
            prcNumber: '98765',
            accountOrProgram: 'iNova-Dental',
            workflowState: 'Approved',
            docstatus: 1,
          ),
        ],
        draftFirstName: 'Elena',
        draftLastName: 'Cruz',
        draftProgram: 'iNova-Dental',
        isNewDoctor: true,
      );
      expect(approvedMatch, isNotNull);
      expect(approvedMatch!.statusLabel, 'Approved');
    });

    test('blocks draft when already queued offline (Pending Sync) or Applied on server', () {
      final pendingSyncMatch = ApiService.matchSubmittedDuplicateForDraft(
        existingSubmissions: [
          HcpProfileSubmission(
            name: 'OFFLINE-SUB-1',
            hcpName: 'HCP-0006236',
            firstName: 'Caesar',
            lastName: 'Gutierrez',
            accountOrProgram: 'iNova-Dental',
            isPendingSync: true,
            localQueueId: 'OFFLINE-SUB-1',
          ),
        ],
        draftHcpId: 'HCP-0006236',
        draftFirstName: 'Caesar',
        draftLastName: 'Gutierrez',
        draftProgram: 'iNova-Dental',
        isNewDoctor: false,
      );
      expect(pendingSyncMatch, isNotNull);
      expect(pendingSyncMatch!.statusLabel, 'Pending Sync');

      final appliedMatch = ApiService.matchSubmittedDuplicateForDraft(
        existingSubmissions: [
          HcpProfileSubmission(
            name: 'HCP-PROF-2026-00057',
            hcpName: 'HCP-0006236',
            firstName: 'Caesar',
            lastName: 'Gutierrez',
            accountOrProgram: 'iNova-Dental',
            workflowState: 'Draft',
            applicationStatus: 'Applied',
          ),
        ],
        draftHcpId: 'HCP-0006236',
        draftFirstName: 'Caesar',
        draftLastName: 'Gutierrez',
        draftProgram: 'iNova-Dental',
        isNewDoctor: false,
      );
      expect(appliedMatch, isNotNull);
      expect(appliedMatch!.statusLabel, 'Processed (Applied)');
    });

    test('does NOT falsely block Rejected submissions, different programs, or unsent drafts', () {
      final result = ApiService.matchSubmittedDuplicateForDraft(
        existingSubmissions: [
          HcpProfileSubmission(
            name: 'HCP-PROF-REJECTED',
            hcpName: 'HCP-0006236',
            firstName: 'Caesar',
            lastName: 'Gutierrez',
            accountOrProgram: 'iNova-Dental',
            workflowState: 'Rejected',
            docstatus: 2,
          ),
          HcpProfileSubmission(
            name: 'HCP-PROF-OTHER-PROG',
            hcpName: 'HCP-0006236',
            firstName: 'Caesar',
            lastName: 'Gutierrez',
            accountOrProgram: 'Bayer',
            workflowState: 'Processed',
          ),
          HcpProfileSubmission(
            name: 'HCP-PROF-PLAIN-DRAFT',
            hcpName: 'HCP-0006236',
            firstName: 'Caesar',
            lastName: 'Gutierrez',
            accountOrProgram: 'iNova-Dental',
            workflowState: 'Draft',
            applicationStatus: 'Not Applied',
          ),
          HcpProfileSubmission(
            name: 'LOCAL-DRAFT-SELF',
            hcpName: 'HCP-0006236',
            firstName: 'Caesar',
            lastName: 'Gutierrez',
            accountOrProgram: 'iNova-Dental',
            workflowState: 'Draft',
            isLocalDraft: true,
            localDraftId: 'LOCAL-DRAFT-SELF',
          ),
        ],
        draftHcpId: 'HCP-0006236',
        draftFirstName: 'Caesar',
        draftLastName: 'Gutierrez',
        draftProgram: 'iNova-Dental',
        isNewDoctor: false,
      );

      expect(result, isNull);
    });
  });

  group('HcpWizardScreen Duplicate Draft Pop-up & Hard Resubmission Lock', () {
    testWidgets('shows Already Submitted pop-up on open, blocks resubmission, and lets rep remove duplicate local draft', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1024, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _DuplicateGuardTestApiService(
        mockServerSubmissions: [
          HcpProfileSubmission(
            name: 'HCP-PROF-2026-00057',
            hcpName: 'HCP-0006236',
            hcpFullName: 'Caesar O Gutierrez',
            firstName: 'Caesar',
            middleName: 'O',
            lastName: 'Gutierrez',
            prcNumber: '43719',
            hcpType: 'HCP-TYPE-04',
            hcpPractice: 'Prescribing',
            accountOrProgram: 'iNova-Dental',
            owner: 'aong@pims-marketing.com',
            workflowState: 'Processed',
            status: 'Processed',
            submissionDate: '2026-12-11 09:43:34',
          ),
        ],
      );
      final draftStore = InMemorySubmissionDraftStore();
      api.setSubmissionDraftStoreForTesting(draftStore);
      api.setOfflineStoreForTesting(InMemoryOfflineSyncStore());
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'aong@pims-marketing.com',
        designation: 'Medical Representative',
        branch: 'iNova-Dental',
      );

      final recoveredDraft = LocalSubmissionDraft(
        draftId: 'LOCAL-DRAFT-DUP-1',
        ownerUser: 'aong@pims-marketing.com',
        program: 'iNova-Dental',
        lastStep: 3, // Review tab
        isNewDoctor: false,
        submission: HcpProfileSubmission(
          name: 'LOCAL-DRAFT-DUP-1',
          hcpName: 'HCP-0006236',
          hcpFullName: 'Caesar O Gutierrez',
          firstName: 'Caesar',
          middleName: 'O',
          lastName: 'Gutierrez',
          prcNumber: '43719',
          hcpType: 'HCP-TYPE-04',
          hcpPractice: 'Prescribing',
          consentPrivacyUnderstood: true,
          consentSignature: 'data:image/png;base64,iVBORw0KGgo=',
          specialties: [
            SubmissionSpecialty(hcpSpecialty: 'SPEC-00025', specialtyName: 'General Dentistry', preferred: true),
          ],
          workplaces: [
            SubmissionWorkplace(
              hcpWorkplace: 'INST-0001429',
              workplaceName: 'CAINTA RIZAL - CAESAR GUTIERREZ',
              preferred: true,
            ),
          ],
          accountOrProgram: 'iNova-Dental',
          workflowState: 'Draft',
          isLocalDraft: true,
          localDraftId: 'LOCAL-DRAFT-DUP-1',
        ),
        createdAt: '2026-12-11 09:00:00',
        updatedAt: '2026-12-11 09:30:00',
      );
      await draftStore.upsertDraft(recoveredDraft);

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: MaterialApp(
            home: HcpWizardScreen(localDraft: recoveredDraft),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 1. Automatic Warning Pop-up appears immediately on opening already-submitted draft
      expect(find.byKey(const Key('duplicate_draft_submission_dialog')), findsOneWidget);
      expect(find.text('Already Submitted in ERPNext'), findsOneWidget);
      expect(find.text('HCP-PROF-2026-00057'), findsOneWidget);
      expect(find.text('Processed'), findsOneWidget);

      // Dismiss pop-up -> persistent warning banner & blocked submit button remain visible
      await tester.tap(find.byKey(const Key('duplicate_draft_close_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('wizard_duplicate_draft_banner')), findsOneWidget);
      expect(find.byKey(const Key('wizard_review_submit_processing_button')), findsOneWidget);
      expect(find.text('Already Submitted'), findsOneWidget);

      // 2. Attempting to submit MUST NOT submit and MUST re-open the warning pop-up
      await tester.tap(find.byKey(const Key('wizard_review_submit_processing_button')));
      await tester.pumpAndSettle();

      expect(api.submitCallCount, 0);
      expect(find.byKey(const Key('duplicate_draft_submission_dialog')), findsOneWidget);

      // 3. Removing the redundant local draft cleans it from the store
      await tester.tap(find.byKey(const Key('duplicate_draft_remove_button')));
      await tester.pumpAndSettle();

      expect(await draftStore.getDraftById('LOCAL-DRAFT-DUP-1'), isNull);
      expect(api.submitCallCount, 0);

      await tester.pumpWidget(const SizedBox.shrink());
      api.dispose();
    });
  });

  group('SubmissionHistoryScreen Already-Submitted Draft Indicator', () {
    testWidgets('flags intact local draft with Already Submitted badge when matching submitted ERPNext record exists', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _DuplicateGuardTestApiService(
        mockServerSubmissions: [
          HcpProfileSubmission(
            name: 'HCP-PROF-2026-00057',
            hcpName: 'HCP-0006236',
            hcpFullName: 'Caesar O Gutierrez',
            firstName: 'Caesar',
            middleName: 'O',
            lastName: 'Gutierrez',
            prcNumber: '43719',
            hcpType: 'HCP-TYPE-04',
            hcpPractice: 'Prescribing',
            accountOrProgram: 'iNova-Dental',
            owner: 'aong@pims-marketing.com',
            workflowState: 'Processed',
            status: 'Processed',
          ),
        ],
      );
      final draftStore = InMemorySubmissionDraftStore();
      api.setSubmissionDraftStoreForTesting(draftStore);
      api.setOfflineStoreForTesting(InMemoryOfflineSyncStore());
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'aong@pims-marketing.com',
        designation: 'Medical Representative',
        branch: 'iNova-Dental',
      );

      await draftStore.upsertDraft(
        LocalSubmissionDraft(
          draftId: 'LOCAL-DRAFT-ALREADY-SENT',
          ownerUser: 'aong@pims-marketing.com',
          program: 'iNova-Dental',
          lastStep: 3,
          isNewDoctor: false,
          submission: HcpProfileSubmission(
            name: 'LOCAL-DRAFT-ALREADY-SENT',
            hcpName: 'HCP-0006236',
            hcpFullName: 'Caesar O Gutierrez',
            firstName: 'Caesar',
            middleName: 'O',
            lastName: 'Gutierrez',
            prcNumber: '43719',
            accountOrProgram: 'iNova-Dental',
            workflowState: 'Draft',
            isLocalDraft: true,
            localDraftId: 'LOCAL-DRAFT-ALREADY-SENT',
          ),
          createdAt: '2026-12-11 09:00:00',
          updatedAt: '2026-12-11 09:10:00',
        ),
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: SubmissionHistoryScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.byKey(const Key('submission_draft_already_submitted_badge_LOCAL-DRAFT-ALREADY-SENT')),
        findsOneWidget,
      );
      expect(find.text('Already Submitted'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      api.dispose();
    });
  });
}

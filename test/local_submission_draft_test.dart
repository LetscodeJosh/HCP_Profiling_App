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
import 'package:hcp_profiling/services/geotag_service.dart';

class _CapturedSubmit {
  final HcpProfileSubmission submission;
  final bool isExistingDoctor;
  final bool isResubmission;

  _CapturedSubmit({
    required this.submission,
    required this.isExistingDoctor,
    required this.isResubmission,
  });
}

class _LocalDraftTestApiService extends ApiService {
  final List<_CapturedSubmit> submittedCalls = [];
  List<HcpProfileSubmission> mockServerSubmissions;
  List<Hcp> mockDoctors;
  List<HcpSurveyTemplate> mockSurveys;

  _LocalDraftTestApiService({
    List<HcpProfileSubmission>? mockServerSubmissions,
    List<Hcp>? mockDoctors,
    List<HcpSurveyTemplate>? mockSurveys,
  })  : mockServerSubmissions = mockServerSubmissions ?? [],
        mockDoctors = mockDoctors ?? [],
        mockSurveys = mockSurveys ??
            [
              HcpSurveyTemplate(
                name: 'SURV-001',
                templateName: 'Core Survey',
                accountOrProgram: 'Abbott Diabetes Care',
                isActive: true,
                questions: [
                  HcpSurveyQuestion(
                    question: 'Primary Therapy Focus',
                    questionType: 'Data',
                  ),
                ],
              ),
            ];

  @override
  Future<List<Hcp>> fetchDoctors({bool forceRefresh = false}) async => mockDoctors;

  @override
  Future<List<Institution>> fetchInstitutions() async => [
        Institution(
          name: 'INST-001',
          institutionName: 'Makati Medical Center',
          cityMunicipality: 'CITY-001',
          provinceName: 'PROV-001',
          regionName: 'REG-001',
        ),
      ];

  @override
  Future<List<Specialization>> fetchSpecializations() async => [
        Specialization(
          name: 'SPEC-001',
          specialty: 'Internal Medicine',
          specialtyGroup: 'Internal Medicine',
          isGroup: true,
        ),
      ];

  @override
  Future<List<HcpType>> fetchHcpTypes() async => [
        HcpType(name: 'HCP-TYPE-01', typeName: 'Consultant'),
      ];

  @override
  Future<List<HcpSurveyTemplate>> fetchSurveyTemplates() async => mockSurveys;

  @override
  Future<List<String>> fetchPrograms() async => const ['Abbott Diabetes Care'];

  @override
  Future<List<TerritoryInfo>> fetchTerritoryInfos({bool forceRefresh = false}) async => const [];

  @override
  Future<List<Map<String, dynamic>>> fetchSalesPersons({bool forceRefresh = false}) async => const [];

  @override
  bool canCurrentUserAccessSubmission(HcpProfileSubmission submission) => true;

  @override
  Future<List<HcpProfileSubmission>> fetchSubmissions() async => mockServerSubmissions;

  @override
  Future<ResolvedTerritory> resolveUserTerritory({
    String? userEmail,
    String? userName,
    String? program,
    String? currentTerritory,
    String? currentSalesPerson,
  }) async =>
      const ResolvedTerritory(
        territoryCode: 'AD0101',
        territoryName: 'Manila Territory',
        territoryManager: 'Test Rep',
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
    submittedCalls.add(
      _CapturedSubmit(
        submission: submission,
        isExistingDoctor: isExistingDoctor,
        isResubmission: isResubmission,
      ),
    );
    return (
      submission: submission.copyWith(name: 'SUB-SERVER-001'),
      queuedOffline: false,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LocalSubmissionDraft — SQLite/Store Persistence & ERPNext Isolation', () {
    test('saves strictly locally in Draft state, isolates from offline_queue, updates in-place, and deletes cleanly', () async {
      final api = _LocalDraftTestApiService();
      final offlineStore = InMemoryOfflineSyncStore();
      final draftStore = InMemorySubmissionDraftStore();
      api.setOfflineStoreForTesting(offlineStore);
      api.setSubmissionDraftStoreForTesting(draftStore);
      api.setOfflineModeForTesting(true);
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'rep.one@profinsights.biz',
        designation: 'Medical Representative',
        branch: 'Abbott Diabetes Care',
      );

      final photoBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4]);
      final firstSave = await api.saveLocalSubmissionDraft(
        submission: HcpProfileSubmission(
          hcpName: '',
          firstName: 'Juan',
          lastName: 'Dela Cruz',
          consentPrivacyUnderstood: true,
        ),
        lastStep: 0,
        isNewDoctor: true,
        program: 'Abbott Diabetes Care',
        signaturePoints: LocalSubmissionDraft.encodeSignatureOffsets(
          const [Offset(10, 10), Offset(40, 30), Offset.infinite],
        ),
        consentPhotoBytes: photoBytes,
      );

      expect(firstSave.draftId, startsWith('LOCAL-DRAFT-'));
      expect(firstSave.submission.workflowState, 'Draft');
      expect(firstSave.submission.status, 'Draft');
      expect(firstSave.submission.applicationStatus, 'Not Applied');
      expect(firstSave.submission.docstatus, 0);
      expect(firstSave.submission.isSavedLocalDraft, isTrue);
      // MUST NEVER enter offline_queue or be sent to ERPNext
      expect(offlineStore.rawItems, isEmpty);
      expect(draftStore.rawDrafts.length, 1);
      expect(draftStore.rawMedia.length, 1);

      // Update same local draft in-place at Step 2
      final updated = await api.saveLocalSubmissionDraft(
        existingDraftId: firstSave.draftId,
        submission: firstSave.submission.copyWith(prcNumber: '0098765'),
        lastStep: 1,
        isNewDoctor: true,
        program: 'Abbott Diabetes Care',
      );
      expect(updated.draftId, firstSave.draftId);
      expect(updated.lastStep, 1);
      expect(updated.submission.prcNumber, '0098765');
      expect(updated.consentPhotoPath, firstSave.consentPhotoPath);
      expect(draftStore.rawDrafts.length, 1);

      // Verify media bytes can be hydrated back
      final media = await api.readLocalDraftMedia(updated);
      expect(media.consentPhotoBytes, photoBytes);

      // Verify owner isolation (different user sees 0 of rep.one's drafts)
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'rep.two@profinsights.biz',
        designation: 'Medical Representative',
        branch: 'Abbott Diabetes Care',
      );
      expect(await api.fetchLocalSubmissionDrafts(), isEmpty);

      // Switch back and delete -> zero leftover draft or media bytes
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'rep.one@profinsights.biz',
        designation: 'Medical Representative',
        branch: 'Abbott Diabetes Care',
      );
      expect((await api.fetchLocalSubmissionDrafts()).length, 1);
      await api.deleteLocalSubmissionDraft(firstSave.draftId);
      expect(draftStore.rawDrafts, isEmpty);
      expect(draftStore.rawMedia, isEmpty);

      api.dispose();
    });
  });

  group('HcpWizardScreen — Always-Accessible Save Button & Full Local Draft Lifecycle', () {
    testWidgets(
      'Save button is accessible on Step 1, Step 2, Step 3, and Review, saves locally without submitting, and auto-clears upon Submit',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        GeotagService.lastKnownOverrideForTesting = ({required bool isOffline}) async => null;
        GeotagService.captureOverrideForTesting = ({required bool isOffline}) async => null;
        addTearDown(() {
          GeotagService.lastKnownOverrideForTesting = null;
          GeotagService.captureOverrideForTesting = null;
        });

        tester.view.physicalSize = const Size(1200, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final api = _LocalDraftTestApiService();
        final offlineStore = InMemoryOfflineSyncStore();
        final draftStore = InMemorySubmissionDraftStore();
        api.setOfflineStoreForTesting(offlineStore);
        api.setSubmissionDraftStoreForTesting(draftStore);
        api.setOfflineModeForTesting(true);
        api.applyPositionForTesting(
          roleProfile: 'Employee + Sales User',
          roleNames: ['Sales User'],
          email: 'medrep@profinsights.biz',
          designation: 'Medical Representative',
          branch: 'Abbott Diabetes Care',
        );
        api.setProgram('Abbott Diabetes Care');

        await tester.pumpWidget(
          ChangeNotifierProvider<ApiService>.value(
            value: api,
            child: const MaterialApp(
              home: HcpWizardScreen(isNewDoctor: true),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. STEP 1: Save button is immediately accessible in BOTH AppBar and bottom bar (even with partial form!)
        expect(find.byKey(const Key('wizard_appbar_save_draft_button')), findsOneWidget);
        expect(find.byKey(const Key('wizard_bottom_save_draft_button')), findsOneWidget);

        // Save directly on Step 1 via bottom Save button
        await tester.tap(find.byKey(const Key('wizard_bottom_save_draft_button')));
        await tester.pumpAndSettle();

        expect(draftStore.rawDrafts.length, 1);
        expect(api.submittedCalls, isEmpty);
        expect(offlineStore.rawItems, isEmpty);
        expect(find.byKey(const Key('wizard_local_draft_banner')), findsOneWidget);
        final savedDraftId = draftStore.rawDrafts.keys.first;
        expect(draftStore.rawDrafts[savedDraftId]!.lastStep, 0);

        // 2. STEP 2: Save button remains accessible in AppBar & bottom bar; saving updates the SAME draft
        await tester.tap(find.text('Step 2'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('wizard_appbar_save_draft_button')), findsOneWidget);
        expect(find.byKey(const Key('wizard_bottom_save_draft_button')), findsOneWidget);

        await tester.tap(find.byKey(const Key('wizard_appbar_save_draft_button')));
        await tester.pumpAndSettle();
        expect(draftStore.rawDrafts.length, 1);
        expect(draftStore.rawDrafts[savedDraftId]!.lastStep, 1);

        // 3. STEP 3: Save button remains accessible in AppBar & bottom bar
        await tester.tap(find.text('Step 3'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('wizard_appbar_save_draft_button')), findsOneWidget);
        expect(find.byKey(const Key('wizard_bottom_save_draft_button')), findsOneWidget);

        await tester.tap(find.byKey(const Key('wizard_bottom_save_draft_button')));
        await tester.pumpAndSettle();
        expect(draftStore.rawDrafts[savedDraftId]!.lastStep, 2);

        // 4. REVIEW TAB: Save button remains accessible in AppBar & spaced cleanly beside Submit for Approval
        await tester.tap(find.text('Review'));
        await tester.pumpAndSettle();
        final bottomSave = find.byKey(const Key('wizard_bottom_save_draft_button'));
        final submitApproval = find.byKey(const Key('wizard_review_submit_approval_button'));
        expect(find.byKey(const Key('wizard_appbar_save_draft_button')), findsOneWidget);
        expect(bottomSave, findsOneWidget);
        expect(submitApproval, findsOneWidget);
        expect(
          tester.getRect(submitApproval).left - tester.getRect(bottomSave).right,
          greaterThanOrEqualTo(12.0),
        );

        await tester.tap(bottomSave);
        await tester.pumpAndSettle();
        expect(draftStore.rawDrafts.length, 1);
        expect(draftStore.rawDrafts[savedDraftId]!.lastStep, 3);
        expect(api.submittedCalls, isEmpty);

        api.dispose();
      },
    );

    testWidgets(
      'Reopening a complete local Draft restores all fields and deletes the local Draft automatically once submitted',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        GeotagService.lastKnownOverrideForTesting = ({required bool isOffline}) async => null;
        GeotagService.captureOverrideForTesting = ({required bool isOffline}) async => null;
        addTearDown(() {
          GeotagService.lastKnownOverrideForTesting = null;
          GeotagService.captureOverrideForTesting = null;
        });

        tester.view.physicalSize = const Size(1200, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final api = _LocalDraftTestApiService();
        final draftStore = InMemorySubmissionDraftStore();
        api.setSubmissionDraftStoreForTesting(draftStore);
        api.setOfflineModeForTesting(true);
        api.applyPositionForTesting(
          roleProfile: 'Employee + Sales User',
          roleNames: ['Sales User'],
          email: 'medrep@profinsights.biz',
          designation: 'Medical Representative',
          branch: 'Abbott Diabetes Care',
        );
        api.setProgram('Abbott Diabetes Care');

        final savedDraft = await api.saveLocalSubmissionDraft(
          submission: HcpProfileSubmission(
            hcpName: '',
            firstName: 'Elena',
            lastName: 'Reyes',
            prcNumber: '0055123',
            hcpType: 'HCP-TYPE-01',
            hcpPractice: 'Dispensing',
            consentPrivacyUnderstood: true,
            consentSignature: 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
            specialties: [
              SubmissionSpecialty(preferred: true, hcpSpecialty: 'SPEC-001', specialtyName: 'Internal Medicine'),
            ],
            workplaces: [
              SubmissionWorkplace(
                preferred: true,
                hcpWorkplace: 'INST-001',
                workplaceName: 'Makati Medical Center',
                cityMunicipality: 'CITY-001',
                provinceName: 'PROV-001',
                regionName: 'REG-001',
              ),
            ],
            answers: [
              SubmissionAnswer(surveyQuestion: 'Primary Therapy Focus', questionText: 'Primary Therapy Focus', answer: 'Diabetes'),
            ],
          ),
          lastStep: 3,
          isNewDoctor: true,
          program: 'Abbott Diabetes Care',
        );
        expect(draftStore.rawDrafts.length, 1);

        await tester.pumpWidget(
          ChangeNotifierProvider<ApiService>.value(
            value: api,
            child: MaterialApp(
              home: HcpWizardScreen(localDraft: savedDraft),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Resumes on Review tab with locally saved details hydrated
        expect(find.byKey(const Key('wizard_local_draft_banner')), findsOneWidget);
        expect(find.textContaining('Elena Reyes'), findsWidgets);

        // Submit for Approval -> calls standard submission AND auto-deletes the local draft
        await tester.tap(find.byKey(const Key('wizard_review_submit_approval_button')));
        await tester.pumpAndSettle();

        expect(api.submittedCalls.length, 1);
        expect(api.submittedCalls.first.submission.firstName, 'Elena');
        expect(api.submittedCalls.first.submission.lastName, 'Reyes');
        expect(api.submittedCalls.first.submission.prcNumber, '0055123');
        expect(api.submittedCalls.first.submission.workflowState, 'Pending Approval');
        expect(draftStore.rawDrafts, isEmpty);

        api.dispose();
      },
    );

    testWidgets(
      'SubmissionHistoryScreen displays local Drafts with Draft (Local) badge and resumes directly into HcpWizardScreen',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        GeotagService.lastKnownOverrideForTesting = ({required bool isOffline}) async => null;
        GeotagService.captureOverrideForTesting = ({required bool isOffline}) async => null;
        addTearDown(() {
          GeotagService.lastKnownOverrideForTesting = null;
          GeotagService.captureOverrideForTesting = null;
        });

        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final api = _LocalDraftTestApiService();
        final draftStore = InMemorySubmissionDraftStore();
        api.setSubmissionDraftStoreForTesting(draftStore);
        api.setOfflineModeForTesting(true);
        api.applyPositionForTesting(
          roleProfile: 'Employee + Sales User',
          roleNames: ['Sales User'],
          email: 'medrep@profinsights.biz',
          designation: 'Medical Representative',
          branch: 'Abbott Diabetes Care',
        );
        api.setProgram('Abbott Diabetes Care');

        final savedDraft = await api.saveLocalSubmissionDraft(
          submission: HcpProfileSubmission(
            hcpName: '',
            firstName: 'Carlos',
            lastName: 'Mendoza',
            consentPrivacyUnderstood: true,
          ),
          lastStep: 1,
          isNewDoctor: true,
          program: 'Abbott Diabetes Care',
        );

        await tester.pumpWidget(
          ChangeNotifierProvider<ApiService>.value(
            value: api,
            child: const MaterialApp(
              home: SubmissionHistoryScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Carlos Mendoza'), findsOneWidget);
        expect(find.text('Draft (Local)'), findsOneWidget);
        final editBtn = find.byKey(Key('submission_row_resume_draft_${savedDraft.draftId}'));
        expect(editBtn, findsOneWidget);

        // Tapping Edit resumes the local draft directly in HcpWizardScreen at Step 2
        await tester.tap(editBtn);
        await tester.pumpAndSettle();

        expect(find.text('Draft HCP Profile Submission'), findsOneWidget);
        expect(find.byKey(const Key('wizard_appbar_save_draft_button')), findsOneWidget);
        expect(find.byKey(const Key('wizard_bottom_save_draft_button')), findsOneWidget);
        expect(find.text('Carlos'), findsOneWidget);
        expect(find.text('Mendoza'), findsOneWidget);

        api.dispose();
      },
    );
  });
}

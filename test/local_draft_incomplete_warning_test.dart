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
import 'package:hcp_profiling/services/api_service.dart';
import 'package:hcp_profiling/services/db_helper.dart';

class _WarningNotifTestApiService extends ApiService {
  int submitCallCount = 0;

  _WarningNotifTestApiService() : super.forTest();

  @override
  Future<List<HcpProfileSubmission>> fetchSubmissions() async => const [];

  @override
  Future<List<Hcp>> fetchDoctors({bool forceRefresh = false}) async => const [];

  @override
  Future<List<Institution>> fetchInstitutions() async => [
        Institution(
          name: 'INST-D01',
          institutionName: 'Smile Craft Dental Clinic',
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
        HcpType(name: 'HCP-TYPE-01', typeName: 'Consultant'),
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
        territoryCode: 'INOVA-01',
        territoryName: 'NCR Dental',
        territoryManager: 'Dental Rep',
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

  group('Incomplete Draft Warning Notification (feature/local_draft_recovery_warningnotification)', () {
    testWidgets(
      'displays clean warning notification with exact blank required fields, jumps to step on chip tap, updates live, and blocks incomplete submit',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(1024, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final api = _WarningNotifTestApiService();
        final draftStore = InMemorySubmissionDraftStore();
        api.setSubmissionDraftStoreForTesting(draftStore);
        api.setOfflineStoreForTesting(InMemoryOfflineSyncStore());
        api.applyPositionForTesting(
          roleProfile: 'Employee + Sales User',
          roleNames: ['Sales User'],
          email: 'rep.dental@pmii-marketing.com',
          designation: 'Medical Representative',
          branch: 'iNova-Dental',
        );

        final incompleteDraft = LocalSubmissionDraft(
          draftId: 'LOCAL-DRAFT-INCOMPLETE-1',
          ownerUser: 'rep.dental@pmii-marketing.com',
          program: 'iNova-Dental',
          lastStep: 0, // Step 1
          isNewDoctor: true,
          submission: HcpProfileSubmission(
            name: 'LOCAL-DRAFT-INCOMPLETE-1',
            hcpName: '',
            firstName: 'Maria',
            lastName: '', // Blank required field
            hcpType: 'HCP-TYPE-01',
            hcpPractice: 'Dispensing',
            consentPrivacyUnderstood: false, // Unchecked required field
            specialties: [
              SubmissionSpecialty(hcpSpecialty: 'SPEC-00025', specialtyName: 'General Dentistry', preferred: true),
            ],
            workplaces: const [], // Missing required workplace
            accountOrProgram: 'iNova-Dental',
            workflowState: 'Draft',
            isLocalDraft: true,
            localDraftId: 'LOCAL-DRAFT-INCOMPLETE-1',
          ),
          createdAt: '2026-12-11 08:00:00',
          updatedAt: '2026-12-11 08:10:00',
        );
        await draftStore.upsertDraft(incompleteDraft);

        await tester.pumpWidget(
          ChangeNotifierProvider<ApiService>.value(
            value: api,
            child: MaterialApp(
              home: HcpWizardScreen(localDraft: incompleteDraft),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // 1. Clean inline notification banner + floating toast appear with exact warning text
        expect(find.byKey(const Key('wizard_incomplete_draft_notification')), findsOneWidget);
        expect(
          find.text('This form is incomplete and you will not be able to submit. Complete it first.'),
          findsWidgets,
        );
        expect(find.byKey(const Key('incomplete_draft_floating_notification')), findsOneWidget);

        // 2. Every unfulfilled/blank required field has a clear tappable chip
        expect(find.byKey(const Key('draft_missing_field_chip_Privacy Consent')), findsOneWidget);
        expect(find.byKey(const Key('draft_missing_field_chip_Signature / Photo')), findsOneWidget);
        expect(find.byKey(const Key('draft_missing_field_chip_Last Name')), findsOneWidget);
        expect(find.byKey(const Key('draft_missing_field_chip_Workplace')), findsOneWidget);

        // 3. Tapping the Last Name chip jumps directly to Step 2 and typing clears the chip live
        await tester.tap(find.byKey(const Key('draft_missing_field_chip_Last Name')));
        await tester.pumpAndSettle();
        expect(find.textContaining('Last Name', findRichText: true), findsWidgets);

        final lastNameField = find.byWidgetPredicate(
          (w) =>
              w is TextField &&
              w.decoration?.label is Text &&
              ((w.decoration!.label as Text).textSpan?.toPlainText().contains('Last Name') ?? false),
        );
        expect(lastNameField, findsOneWidget);
        await tester.enterText(lastNameField, 'Santos');
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('draft_missing_field_chip_Last Name')), findsNothing);

        // 4. Navigating to Review tab shows Review warning card & blocks Submit while surfacing notification
        await tester.tap(find.text('Review'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('wizard_review_missing_requirements_banner')), findsOneWidget);
        expect(
          find.text('This form is incomplete and you will not be able to submit. Complete it first.'),
          findsWidgets,
        );

        await tester.tap(find.byKey(const Key('wizard_review_submit_approval_button')));
        await tester.pumpAndSettle();

        expect(api.submitCallCount, 0);
        expect(find.byKey(const Key('incomplete_draft_floating_notification')), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        api.dispose();
      },
    );

    testWidgets(
      'does NOT show incomplete warning notification when all required draft fields are fulfilled',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(1024, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final api = _WarningNotifTestApiService();
        final draftStore = InMemorySubmissionDraftStore();
        api.setSubmissionDraftStoreForTesting(draftStore);
        api.setOfflineStoreForTesting(InMemoryOfflineSyncStore());
        api.applyPositionForTesting(
          roleProfile: 'Employee + Sales User',
          roleNames: ['Sales User'],
          email: 'rep.dental@pmii-marketing.com',
          designation: 'Medical Representative',
          branch: 'iNova-Dental',
        );

        final completeDraft = LocalSubmissionDraft(
          draftId: 'LOCAL-DRAFT-COMPLETE-1',
          ownerUser: 'rep.dental@pmii-marketing.com',
          program: 'iNova-Dental',
          lastStep: 1,
          isNewDoctor: true,
          submission: HcpProfileSubmission(
            name: 'LOCAL-DRAFT-COMPLETE-1',
            hcpName: '',
            firstName: 'Maria',
            lastName: 'Santos',
            hcpFullName: 'Maria Santos',
            hcpType: 'HCP-TYPE-01',
            hcpPractice: 'Dispensing',
            consentPrivacyUnderstood: true,
            consentSignature: 'data:image/png;base64,iVBORw0KGgo=',
            specialties: [
              SubmissionSpecialty(hcpSpecialty: 'SPEC-00025', specialtyName: 'General Dentistry', preferred: true),
            ],
            workplaces: [
              SubmissionWorkplace(
                hcpWorkplace: 'INST-D01',
                workplaceName: 'Smile Craft Dental Clinic',
                preferred: true,
              ),
            ],
            accountOrProgram: 'iNova-Dental',
            workflowState: 'Draft',
            isLocalDraft: true,
            localDraftId: 'LOCAL-DRAFT-COMPLETE-1',
          ),
          createdAt: '2026-12-11 08:00:00',
          updatedAt: '2026-12-11 08:10:00',
        );
        await draftStore.upsertDraft(completeDraft);

        await tester.pumpWidget(
          ChangeNotifierProvider<ApiService>.value(
            value: api,
            child: MaterialApp(
              home: HcpWizardScreen(localDraft: completeDraft),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.byKey(const Key('wizard_incomplete_draft_notification')), findsNothing);
        expect(find.byKey(const Key('incomplete_draft_floating_notification')), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        api.dispose();
      },
    );
  });
}

import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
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

class _DraftRecoveryApiService extends ApiService {
  final bool failFetchSubmissions;
  List<HcpProfileSubmission> mockServerSubmissions;

  _DraftRecoveryApiService({
    this.failFetchSubmissions = false,
    List<HcpProfileSubmission>? mockServerSubmissions,
  })  : mockServerSubmissions = mockServerSubmissions ?? [],
        super.forTest();

  @override
  Future<List<HcpProfileSubmission>> fetchSubmissions() async {
    if (failFetchSubmissions) {
      throw Exception('Simulated offline/network failure');
    }
    return mockServerSubmissions;
  }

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
          name: 'SPEC-00115',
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
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('iOS TestFlight Sandbox UUID Media Path Recovery (DbHelper.resolveMediaFile)', () {
    test('recovers relocated offline_media file when stored absolute container UUID path no longer exists', () async {
      final tempRoot = await Directory.systemTemp.createTemp('pims_ios_uuid_recovery_');
      addTearDown(() async {
        if (await tempRoot.exists()) {
          await tempRoot.delete(recursive: true);
        }
      });

      final newSupportDir = Directory(p.join(tempRoot.path, 'NEW-IOS-UUID-2222', 'Library', 'Application Support'));
      final mediaDir = Directory(p.join(newSupportDir.path, 'offline_media'));
      await mediaDir.create(recursive: true);

      final expectedBytes = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4, 5]);
      final relocatedFile = File(p.join(mediaDir.path, 'LOCAL-DRAFT-12345_draft_consent.jpg'));
      await relocatedFile.writeAsBytes(expectedBytes, flush: true);

      // Simulate old iOS container path saved prior to TestFlight update
      const staleOldIosPath =
          '/var/mobile/Containers/Data/Application/OLD-IOS-UUID-1111/Library/Application Support/offline_media/LOCAL-DRAFT-12345_draft_consent.jpg';

      final resolved = await DbHelper.resolveMediaFile(
        staleOldIosPath,
        supportDirOverride: newSupportDir,
      );
      expect(resolved, isNotNull);
      expect(resolved!.path, relocatedFile.path);
      expect(await resolved.readAsBytes(), equals(expectedBytes));
    });
  });

  group('Offline Draft Owner Matching & Multi-User Isolation', () {
    test('matchesLocalDraftOwner recovers username/email offline mismatch while isolating other users', () {
      expect(
        ApiService.matchesLocalDraftOwner(
          'juan.delacruz@pmii-marketing.com',
          currentOwner: 'JUAN.DELACRUZ@pmii-marketing.com',
        ),
        isTrue,
      );
      expect(
        ApiService.matchesLocalDraftOwner(
          'juan.delacruz@pmii-marketing.com',
          currentOwner: 'juan.delacruz',
        ),
        isTrue,
      );
      expect(
        ApiService.matchesLocalDraftOwner(
          'juan.delacruz',
          currentOwner: 'juan.delacruz@pmii-marketing.com',
        ),
        isTrue,
      );
      expect(
        ApiService.matchesLocalDraftOwner(
          'medrep',
          currentOwner: 'juan.delacruz@pmii-marketing.com',
        ),
        isTrue,
      );
      // Strict multi-user isolation: different accounts NEVER see each other's drafts
      expect(
        ApiService.matchesLocalDraftOwner(
          'alice@pmii-marketing.com',
          currentOwner: 'bob@pmii-marketing.com',
        ),
        isFalse,
      );
      expect(
        ApiService.matchesLocalDraftOwner(
          'alice@pmii-marketing.com',
          currentOwner: 'bob',
        ),
        isFalse,
      );
    });

    test('fetchLocalSubmissionDrafts recovers username-vs-email drafts and excludes other accounts', () async {
      final api = _DraftRecoveryApiService();
      addTearDown(api.dispose);
      final draftStore = InMemorySubmissionDraftStore();
      api.setSubmissionDraftStoreForTesting(draftStore);
      api.setOfflineStoreForTesting(InMemoryOfflineSyncStore());

      await draftStore.upsertDraft(
        LocalSubmissionDraft(
          draftId: 'LOCAL-DRAFT-1',
          ownerUser: 'jdelacruz@pmii-marketing.com',
          program: 'iNova-Dental',
          lastStep: 1,
          isNewDoctor: true,
          submission: HcpProfileSubmission(
            name: 'LOCAL-DRAFT-1',
            hcpName: '',
            firstName: 'Maria',
            lastName: 'Santos',
            accountOrProgram: 'iNova-Dental',
          ),
          createdAt: '2026-12-10 08:00:00',
          updatedAt: '2026-12-10 08:05:00',
        ),
      );
      await draftStore.upsertDraft(
        LocalSubmissionDraft(
          draftId: 'LOCAL-DRAFT-OTHER',
          ownerUser: 'other.rep@pmii-marketing.com',
          program: 'iNova-Dental',
          lastStep: 1,
          isNewDoctor: true,
          submission: HcpProfileSubmission(
            name: 'LOCAL-DRAFT-OTHER',
            hcpName: '',
            firstName: 'Other',
            lastName: 'Doctor',
            accountOrProgram: 'iNova-Dental',
          ),
          createdAt: '2026-12-10 08:00:00',
          updatedAt: '2026-12-10 08:05:00',
        ),
      );

      // Logged in offline using short username (without @domain)
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'jdelacruz',
        designation: 'Medical Representative',
        branch: 'iNova-Dental',
      );

      final loaded = await api.fetchLocalSubmissionDrafts();
      expect(loaded.map((d) => d.draftId).toList(), ['LOCAL-DRAFT-1']);
    });
  });

  group('SubmissionHistoryScreen Offline Local Draft Visibility Recovery', () {
    testWidgets('shows owner local drafts even when saved under stale fallback programs or fetchSubmissions fails offline', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _DraftRecoveryApiService(
        failFetchSubmissions: true,
        mockServerSubmissions: [
          HcpProfileSubmission(
            name: 'SUB-OTHER-PROG',
            hcpName: 'HCP-999',
            hcpFullName: 'Other Program Server Doc',
            accountOrProgram: 'Abbott Diabetes Care',
            workflowState: 'Processed',
          ),
        ],
      );
      final draftStore = InMemorySubmissionDraftStore();
      api.setSubmissionDraftStoreForTesting(draftStore);
      api.setOfflineStoreForTesting(InMemoryOfflineSyncStore());
      api.setOfflineModeForTesting(true);
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'rep.dental@pmii-marketing.com',
        designation: 'Medical Representative',
        branch: 'iNova-Dental',
      );

      // Draft 1: saved under stale 'Abbott Diabetes Care' fallback (when _selectedProgram was blank)
      await draftStore.upsertDraft(
        LocalSubmissionDraft(
          draftId: 'LOCAL-DRAFT-STALE-ADC',
          ownerUser: 'rep.dental@pmii-marketing.com',
          program: 'Abbott Diabetes Care',
          lastStep: 2,
          isNewDoctor: true,
          submission: HcpProfileSubmission(
            name: 'LOCAL-DRAFT-STALE-ADC',
            hcpName: '',
            hcpFullName: 'Elena Cruz',
            firstName: 'Elena',
            lastName: 'Cruz',
            accountOrProgram: 'Abbott Diabetes Care',
            workflowState: 'Draft',
            isLocalDraft: true,
            localDraftId: 'LOCAL-DRAFT-STALE-ADC',
          ),
          createdAt: '2026-12-10 09:00:00',
          updatedAt: '2026-12-10 09:10:00',
        ),
      );

      // Draft 2: saved under stale 'COREnergy' from an older build
      await draftStore.upsertDraft(
        LocalSubmissionDraft(
          draftId: 'LOCAL-DRAFT-STALE-COR',
          ownerUser: 'rep.dental@pmii-marketing.com',
          program: 'COREnergy',
          lastStep: 1,
          isNewDoctor: false,
          submission: HcpProfileSubmission(
            name: 'LOCAL-DRAFT-STALE-COR',
            hcpName: 'HCP-D001',
            hcpFullName: 'Ramon Reyes',
            firstName: 'Ramon',
            lastName: 'Reyes',
            accountOrProgram: 'COREnergy',
            workflowState: 'Draft',
            isLocalDraft: true,
            localDraftId: 'LOCAL-DRAFT-STALE-COR',
          ),
          createdAt: '2026-12-10 09:00:00',
          updatedAt: '2026-12-10 09:05:00',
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

      expect(find.textContaining('Elena Cruz'), findsOneWidget);
      expect(find.textContaining('Ramon Reyes'), findsOneWidget);
      expect(find.textContaining('Other Program Server Doc'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      api.dispose();
    });
  });

  group('HcpWizardScreen Reopened Local Draft Healing & Review Missing-Fields Banner', () {
    testWidgets('heals stale draft program to Employee.branch, heals missing hcpName deadlock, wraps bottom bar in SafeArea, and explains missing fields on Review', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1024, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _DraftRecoveryApiService();
      final draftStore = InMemorySubmissionDraftStore();
      api.setSubmissionDraftStoreForTesting(draftStore);
      api.setOfflineStoreForTesting(InMemoryOfflineSyncStore());
      api.setOfflineModeForTesting(true);
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'rep.dental@pmii-marketing.com',
        designation: 'Medical Representative',
        branch: 'iNova-Dental',
      );

      // Reopen a local draft on Review step with:
      // - isNewDoctor: false BUT empty hcpName (previously deadlocked hasDoc == false)
      // - stale program 'Abbott Diabetes Care' (must heal to Employee.branch 'iNova-Dental')
      // - missing Workplace (must surface explicit banner explaining why Submit for Approval is disabled)
      final incompleteDraft = LocalSubmissionDraft(
        draftId: 'LOCAL-DRAFT-HEAL-1',
        ownerUser: 'rep.dental@pmii-marketing.com',
        program: 'Abbott Diabetes Care',
        lastStep: 3, // Review tab
        isNewDoctor: false,
        submission: HcpProfileSubmission(
          name: 'LOCAL-DRAFT-HEAL-1',
          hcpName: '',
          firstName: 'Carla',
          lastName: 'Mendoza',
          hcpFullName: 'Carla Mendoza',
          hcpType: 'HCP-TYPE-01',
          hcpPractice: 'Dispensing',
          consentPrivacyUnderstood: true,
          consentSignature: 'data:image/png;base64,iVBORw0KGgo=',
          specialties: [
            SubmissionSpecialty(hcpSpecialty: 'SPEC-00115', preferred: true),
          ],
          workplaces: const [], // Missing workplace
          accountOrProgram: 'Abbott Diabetes Care',
          workflowState: 'Draft',
          isLocalDraft: true,
          localDraftId: 'LOCAL-DRAFT-HEAL-1',
        ),
        createdAt: '2026-12-10 10:00:00',
        updatedAt: '2026-12-10 10:05:00',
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

      // Review tab displays Submit for Approval (healed from hasDoc deadlock) inside SafeArea
      expect(find.byKey(const Key('wizard_review_submit_approval_button')), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byKey(const Key('wizard_review_submit_approval_button')),
          matching: find.byType(SafeArea),
        ),
        findsWidgets,
      );

      // Missing requirements banner clearly explains why Submit is disabled
      expect(find.byKey(const Key('wizard_review_missing_requirements_banner')), findsOneWidget);
      expect(find.textContaining('Add at least one Workplace / Institution'), findsOneWidget);
      // Program healed to Employee.branch 'iNova-Dental'
      expect(find.text('iNova-Dental'), findsOneWidget);

      // Saving draft again persists healed 'iNova-Dental' (never 'Abbott Diabetes Care')
      await tester.tap(find.byKey(const Key('wizard_bottom_save_draft_button')));
      await tester.pumpAndSettle();

      final savedDraft = await draftStore.getDraftById('LOCAL-DRAFT-HEAL-1');
      expect(savedDraft, isNotNull);
      expect(savedDraft!.program, 'iNova-Dental');
      expect(savedDraft.submission.accountOrProgram, 'iNova-Dental');

      await tester.pumpWidget(const SizedBox.shrink());
      api.dispose();
    });
  });
}

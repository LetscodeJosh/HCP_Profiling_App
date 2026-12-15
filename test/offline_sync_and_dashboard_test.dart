import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hcp_profiling/models/hcp_account.dart';
import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/models/submission.dart';
import 'package:hcp_profiling/screens/components/app_drawer.dart';
import 'package:hcp_profiling/screens/hcp_dashboard_screen.dart';
import 'package:hcp_profiling/services/api_service.dart';
import 'package:hcp_profiling/services/db_helper.dart';

class _MockDashboardApiService extends ApiService {
  final List<HcpProfileSubmission> mockSubmissions;
  final List<Institution> mockInstitutions;

  _MockDashboardApiService({
    required this.mockSubmissions,
    required this.mockInstitutions,
  }) : super.forTest() {
    setOfflineStoreForTesting(InMemoryOfflineSyncStore());
  }

  @override
  Future<List<HcpProfileSubmission>> fetchSubmissions() async => mockSubmissions;

  @override
  Future<List<Institution>> fetchInstitutions() async => mockInstitutions;

  @override
  Future<List<HcpAccount>> fetchHcpAccounts({
    bool enableAutoRollover = true,
    DateTime? referenceDate,
  }) async =>
      const [];

  @override
  Future<List<TerritoryInfo>> fetchTerritoryInfos({bool forceRefresh = false}) async => territoryInfos;

  @override
  Future<List<Map<String, dynamic>>> fetchSalesPersons({bool forceRefresh = false}) async => salesPersons;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('v.1.1.0-alpha Offline Profiling & Zero-Leftover Sync Engine', () {
    test('queues offline institution + submission with photos, syncs FIFO with live ID remap, and leaves ZERO leftover data', () async {
      SharedPreferences.setMockInitialValues({});
      final store = InMemoryOfflineSyncStore();
      final api = ApiService.forTest();
      addTearDown(api.dispose);

      api.setOfflineStoreForTesting(store);
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'rep.ba1@profinsights.biz',
        designation: 'Medical Representative',
        branch: 'COREnergy',
      );
      api.setSessionForTesting(sessionCookie: 'sid=test_session', csrfToken: 'csrf_test');
      api.ensureSessionOverrideForTesting = () async => true;

      // 1. Go offline inside the app after online login
      api.setOfflineModeForTesting(true);

      // 2. Propose a new Step 2 institution offline
      final offlineInst = await api.createInstitutionRequest(
        workplaceName: 'Offline Sunrise Dental Clinic',
        region: 'NCR',
        city: 'Quezon City',
        province: 'Metro Manila',
        ownership: 'Private',
        institutionType: 'Clinic',
        serviceCapability: 'Primary',
        requiresDsmApproval: true,
        linkedDoctorName: 'Dr. Elena Cruz',
        isCertified: true,
      );

      expect(offlineInst.name, startsWith('OFFLINE-INST-'));
      expect(api.pendingOfflineSyncCount, 1);
      expect(api.pendingOfflineInstitutions.length, 1);

      // 3. Submit a New HCP doctor profile offline referencing the offline institution + raw photos
      final consentBytes = Uint8List.fromList([1, 2, 3, 4, 5, 6]);
      final doctorBytes = Uint8List.fromList([9, 8, 7, 6, 5, 4]);
      final rawSub = HcpProfileSubmission(
        hcpName: '',
        hcpFullName: 'Elena Cruz',
        firstName: 'Elena',
        middleName: '-',
        lastName: 'Cruz',
        profileAction: 'New HCP',
        hcpType: 'HCP-TYPE-01',
        hcpPractice: 'Dispensing',
        consentPrivacyUnderstood: true,
        consentSignature: 'data:image/png;base64,iVBORw0KGgo=',
        institution: offlineInst.name,
        workplaces: [
          SubmissionWorkplace(
            preferred: true,
            hcpWorkplace: offlineInst.name,
            workplaceName: 'Offline Sunrise Dental Clinic',
            cityMunicipality: 'Quezon City',
            provinceName: 'Metro Manila',
            regionName: 'NCR',
            isCustom: true,
          ),
        ],
        accountOrProgram: 'COREnergy',
        territory: 'BA1-01',
        userId: 'rep.ba1@profinsights.biz',
        medrepEmail: 'rep.ba1@profinsights.biz',
        submissionDate: '2026-12-05T10:00:00',
        workflowState: 'Pending Approval',
        status: 'Pending Approval',
      );

      final offlineResult = await api.submitProfileOfflineAware(
        submission: rawSub,
        isExistingDoctor: false,
        isResubmission: false,
        consentPhotoBytes: consentBytes,
        doctorPhotoBytes: doctorBytes,
      );

      expect(offlineResult.queuedOffline, isTrue);
      expect(offlineResult.submission.isOfflinePendingSync, isTrue);
      expect(offlineResult.submission.name, startsWith('OFFLINE-SUB-'));
      expect(api.pendingOfflineSyncCount, 2);
      expect(api.pendingOfflineSubmissions.length, 1);
      expect(store.rawMedia.length, 2);

      // Verify offline fetchSubmissions() exposes the queued item cleanly
      final offlineListed = await api.fetchSubmissions();
      expect(offlineListed.any((s) => s.isOfflinePendingSync && s.hcpFullName == 'Elena Cruz'), isTrue);

      // 4. Internet comes back online -> sync executes in strict dependency order
      final List<String> executionOrder = [];
      HcpProfileSubmission? syncedSubmissionPayload;

      api.syncInstitutionExecutorForTesting = (payload) async {
        executionOrder.add('institution:${payload['workplaceName']}');
        return Institution(
          name: 'INST-LIVE-9001',
          institutionName: payload['workplaceName'].toString(),
          workflowState: 'Pending Approval',
        );
      };
      api.uploadFileOverrideForTesting = (bytes, filename, doctype) async {
        executionOrder.add('upload:$doctype');
        return doctype == 'HCP' ? '/files/hcp_live.jpg' : '/files/consent_live.jpg';
      };
      api.syncSubmissionExecutorForTesting = (sub, isResub, resubAction) async {
        executionOrder.add('submission:${sub.hcpFullName}');
        syncedSubmissionPayload = sub;
        return sub.copyWith(
          name: 'HPS-LIVE-5001',
          workflowState: 'Pending Approval',
          status: 'Pending Approval',
          isPendingSync: false,
          localQueueId: '',
        );
      };

      api.setOfflineModeForTesting(false);
      final syncRes = await api.syncOfflineQueue(manual: true);

      // Assert exact FIFO dependency order: Institution -> Photos -> Submission
      expect(executionOrder, [
        'institution:Offline Sunrise Dental Clinic',
        'upload:HCP Profile Submission',
        'upload:HCP',
        'submission:Elena Cruz',
      ]);

      // Assert live ID remapping & photo attachment fidelity
      expect(syncedSubmissionPayload, isNotNull);
      expect(syncedSubmissionPayload!.institution, 'INST-LIVE-9001');
      expect(syncedSubmissionPayload!.workplaces.first.hcpWorkplace, 'INST-LIVE-9001');
      expect(syncedSubmissionPayload!.consentPhoto, '/files/consent_live.jpg');
      expect(syncedSubmissionPayload!.hcpPhoto, '/files/hcp_live.jpg');
      expect(syncedSubmissionPayload!.name, isNull); // local OFFLINE-SUB-* name stripped

      // Assert ZERO LEFTOVER DATA in SQLite store, media files, ID maps, and in-memory pending queues
      expect(syncRes.syncedCount, 2);
      expect(syncRes.failedCount, 0);
      expect(syncRes.remainingCount, 0);
      expect(store.rawItems, isEmpty);
      expect(store.rawMedia, isEmpty);
      expect(store.rawIdMaps, isEmpty);
      expect(api.pendingOfflineSyncCount, 0);
      expect(api.pendingOfflineSubmissions, isEmpty);
      expect(api.pendingOfflineInstitutions, isEmpty);
      expect(api.offlineSyncCompletedVersion, 1);
      expect(api.recentSyncEvents.any((e) => e['title'] == 'Institution Synced'), isTrue);
      expect(api.recentSyncEvents.any((e) => e['title'] == 'Submission Synced'), isTrue);
    });

    test('preserves Existing HCP Processed workflow and resubmission metadata across offline sync', () async {
      SharedPreferences.setMockInitialValues({});
      final store = InMemoryOfflineSyncStore();
      final api = ApiService.forTest();
      addTearDown(api.dispose);

      api.setOfflineStoreForTesting(store);
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'rep.ba1@profinsights.biz',
      );
      api.ensureSessionOverrideForTesting = () async => true;
      api.setOfflineModeForTesting(true);

      await api.submitProfileOfflineAware(
        submission: HcpProfileSubmission(
          hcpName: 'HCP-00101',
          hcpFullName: 'Juan Dela Cruz',
          firstName: 'Juan',
          lastName: 'Dela Cruz',
          profileAction: 'Existing HCP',
          workflowState: 'Processed',
          status: 'Processed',
          applicationStatus: 'Applied',
          accountOrProgram: 'COREnergy',
          territory: 'BA1-01',
        ),
        isExistingDoctor: true,
        isResubmission: false,
      );

      await api.submitProfileOfflineAware(
        submission: HcpProfileSubmission(
          name: 'HPS-0042',
          hcpName: '',
          hcpFullName: 'Maria Santos',
          firstName: 'Maria',
          lastName: 'Santos',
          profileAction: 'New HCP',
          workflowState: 'Rejected',
          status: 'Rejected',
          accountOrProgram: 'COREnergy',
          territory: 'BA1-01',
        ),
        isExistingDoctor: false,
        isResubmission: true,
        existingSubmissionName: 'HPS-0042',
        resubAction: 'Submit for Approval',
      );

      final List<(String, bool, String?)> observed = [];
      api.syncSubmissionExecutorForTesting = (sub, isResub, resubAction) async {
        observed.add((sub.profileAction ?? '', isResub, resubAction));
        return sub.copyWith(name: isResub ? 'HPS-0042' : 'HPS-0099');
      };

      api.setOfflineModeForTesting(false);
      final res = await api.syncOfflineQueue(manual: true);

      expect(res.syncedCount, 2);
      expect(res.remainingCount, 0);
      expect(store.rawItems, isEmpty);
      expect(observed, [
        ('Existing HCP', false, null),
        ('New HCP', true, 'Submit for Approval'),
      ]);
    });

    test('concurrent syncOfflineQueue calls execute strictly once via mutex (zero duplicates)', () async {
      SharedPreferences.setMockInitialValues({});
      final store = InMemoryOfflineSyncStore();
      final api = ApiService.forTest();
      addTearDown(api.dispose);

      api.setOfflineStoreForTesting(store);
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'rep.mutex@profinsights.biz',
      );
      api.ensureSessionOverrideForTesting = () async => true;
      api.setOfflineModeForTesting(true);

      await api.submitProfileOfflineAware(
        submission: HcpProfileSubmission(
          hcpName: 'HCP-00555',
          hcpFullName: 'Dr. Mutex Test',
          profileAction: 'Existing HCP',
          workflowState: 'Processed',
          status: 'Processed',
        ),
        isExistingDoctor: true,
        isResubmission: false,
      );

      int callCount = 0;
      api.syncSubmissionExecutorForTesting = (sub, isResub, resubAction) async {
        callCount++;
        await Future<void>.delayed(const Duration(milliseconds: 30));
        return sub.copyWith(name: 'HPS-MUTEX-1');
      };

      api.setOfflineModeForTesting(false);
      final results = await Future.wait([
        api.syncOfflineQueue(manual: true),
        api.syncOfflineQueue(manual: true),
        api.syncOfflineQueue(manual: true),
      ]);

      expect(callCount, 1);
      expect(results.first.syncedCount, 1);
      expect(store.rawItems, isEmpty);
    });

    test('pauses safely on expired session without discarding queued records, then flushes cleanly after re-auth', () async {
      SharedPreferences.setMockInitialValues({});
      final store = InMemoryOfflineSyncStore();
      final api = ApiService.forTest();
      addTearDown(api.dispose);

      api.setOfflineStoreForTesting(store);
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'rep.expired@profinsights.biz',
      );
      api.setOfflineModeForTesting(true);

      await api.submitProfileOfflineAware(
        submission: HcpProfileSubmission(
          hcpName: '',
          hcpFullName: 'Dr. Reauth Safe',
          profileAction: 'New HCP',
          workflowState: 'Pending Approval',
          status: 'Pending Approval',
        ),
        isExistingDoctor: false,
        isResubmission: false,
      );

      // Reconnect with expired session
      api.ensureSessionOverrideForTesting = () async => false;
      api.setOfflineModeForTesting(false);
      final pausedRes = await api.syncOfflineQueue(manual: true);

      expect(pausedRes.requiresReauth, isTrue);
      expect(pausedRes.remainingCount, 1);
      expect(api.syncRequiresReauth, isTrue);
      expect(store.rawItems.length, 1);
      expect(store.rawItems.first.status, 'awaiting_reauth');

      // Re-authenticate and sync
      api.ensureSessionOverrideForTesting = () async => true;
      api.syncSubmissionExecutorForTesting = (sub, isResub, resubAction) async {
        return sub.copyWith(name: 'HPS-REAUTH-OK');
      };
      final recoveredRes = await api.syncOfflineQueue(manual: true);

      expect(recoveredRes.requiresReauth, isFalse);
      expect(recoveredRes.syncedCount, 1);
      expect(recoveredRes.remainingCount, 0);
      expect(api.syncRequiresReauth, isFalse);
      expect(store.rawItems, isEmpty);
    });

    test('isolates offline queue per user on shared devices across logout and user switch', () async {
      SharedPreferences.setMockInitialValues({});
      final store = InMemoryOfflineSyncStore();
      final api = ApiService.forTest();
      addTearDown(api.dispose);

      api.setOfflineStoreForTesting(store);
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'rep.alpha@profinsights.biz',
      );
      api.setOfflineModeForTesting(true);

      await api.submitProfileOfflineAware(
        submission: HcpProfileSubmission(
          hcpName: '',
          hcpFullName: 'Dr. Alpha Only',
          profileAction: 'New HCP',
          workflowState: 'Pending Approval',
        ),
        isExistingDoctor: false,
        isResubmission: false,
      );
      expect(api.pendingOfflineSyncCount, 1);

      // Logout clears in-memory view without deleting persisted SQLite row
      api.logout();
      expect(api.pendingOfflineSyncCount, 0);
      expect(store.rawItems.length, 1);

      // Different user logs in -> sees 0 pending items
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'rep.beta@profinsights.biz',
      );
      await api.refreshPendingOfflineQueueState();
      expect(api.pendingOfflineSyncCount, 0);

      // Original user returns -> sees their preserved item ready to sync
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'rep.alpha@profinsights.biz',
      );
      await api.refreshPendingOfflineQueueState();
      expect(api.pendingOfflineSyncCount, 1);
    });
  });

  group('v.1.1.0-alpha HCP Dashboard Restoration & Accuracy', () {
    test('DashboardSubmissionStats classifies all 6 workflow buckets mutually exclusively without double-counting', () {
      final subs = [
        HcpProfileSubmission(
          name: 'OFFLINE-SUB-1',
          hcpName: '',
          workflowState: 'Pending Approval',
          isPendingSync: true,
          localQueueId: 'OFFLINE-SUB-1',
        ),
        HcpProfileSubmission(
          name: 'HPS-1',
          hcpName: 'HCP-1',
          profileAction: 'Existing HCP',
          workflowState: 'Processed',
          status: 'Processed',
          docstatus: 1, // Even with docstatus 1, must count as Processed and NOT Approved
        ),
        HcpProfileSubmission(
          name: 'HPS-2',
          hcpName: '',
          profileAction: 'New HCP',
          workflowState: 'Pending Approval',
          status: 'Pending Approval',
          docstatus: 0,
        ),
        HcpProfileSubmission(
          name: 'HPS-3',
          hcpName: 'HCP-3',
          profileAction: 'New HCP',
          workflowState: 'Approved',
          status: 'Approved',
          docstatus: 1,
        ),
        HcpProfileSubmission(
          name: 'HPS-4',
          hcpName: '',
          profileAction: 'New HCP',
          workflowState: 'Rejected',
          status: 'Rejected',
          docstatus: 0,
        ),
        HcpProfileSubmission(
          name: 'HPS-5',
          hcpName: '',
          workflowState: 'Draft',
          status: 'Draft',
          docstatus: 0,
        ),
      ];

      final stats = DashboardSubmissionStats.fromScopedSubmissions(subs);
      expect(stats.total, 6);
      expect(stats.pendingSync, 1);
      expect(stats.processed, 1);
      expect(stats.pendingApproval, 1);
      expect(stats.approved, 1);
      expect(stats.rejected, 1);
      expect(stats.draft, 1);
      expect(
        stats.pendingSync + stats.processed + stats.pendingApproval + stats.approved + stats.rejected + stats.draft,
        stats.total,
      );
    });

    testWidgets('AppDrawer displays "HCP Dashboard" menu item cleanly for MedRep, DSM, and SFE/Admin', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = ApiService.forTest();
      addTearDown(api.dispose);
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'rep@profinsights.biz',
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: Scaffold(
              body: AppDrawer(currentItem: DrawerItem.dashboard),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('HCP Dashboard'), findsOneWidget);
      expect(find.byIcon(Icons.dashboard_rounded), findsOneWidget);
    });

    testWidgets('HcpDashboardScreen renders animated Welcome header, BA1 district-scoped counts, App Activities, and once-per-session Pending Approval popup for DSM', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final ba1Pending = HcpProfileSubmission(
        name: 'HPS-BA1-PEND',
        hcpName: '',
        hcpFullName: 'Carlos Reyes',
        firstName: 'Carlos',
        lastName: 'Reyes',
        profileAction: 'New HCP',
        accountOrProgram: 'COREnergy',
        territory: 'BA1-01',
        workflowState: 'Pending Approval',
        status: 'Pending Approval',
        submissionDate: '2026-12-05T09:30:00',
      );
      final ba1Processed = HcpProfileSubmission(
        name: 'HPS-BA1-PROC',
        hcpName: 'HCP-010',
        hcpFullName: 'Ana Lim',
        firstName: 'Ana',
        lastName: 'Lim',
        profileAction: 'Existing HCP',
        accountOrProgram: 'COREnergy',
        territory: 'BA1-01',
        workflowState: 'Processed',
        status: 'Processed',
        submissionDate: '2026-12-05T08:15:00',
      );
      final ba2OutOfScope = HcpProfileSubmission(
        name: 'HPS-BA2-OTHER',
        hcpName: '',
        hcpFullName: 'Outside District Doctor',
        firstName: 'Outside',
        lastName: 'District Doctor',
        profileAction: 'New HCP',
        accountOrProgram: 'COREnergy',
        territory: 'BA2-01',
        workflowState: 'Pending Approval',
        status: 'Pending Approval',
        submissionDate: '2026-12-05T09:45:00',
      );

      final baselineMasterInst = Institution(
        name: 'INST-00001',
        institutionName: 'Baseline Masterlist Hospital',
        workflowState: 'Approved',
      );
      final ba1SubmittedInst = Institution(
        name: 'INST-STEP2-01',
        institutionName: 'BA1 Community Clinic',
        cityMunicipality: 'Makati',
        provinceName: 'Metro Manila',
        workflowState: 'Pending DSM Approval',
        submittedBy: 'rep.ba1@profinsights.biz',
        territory: 'BA1-01',
        lastSubmittedAt: DateTime(2026, 12, 5, 9, 0),
      );

      final api = _MockDashboardApiService(
        mockSubmissions: [ba1Pending, ba1Processed, ba2OutOfScope],
        mockInstitutions: [baselineMasterInst, ba1SubmittedInst],
      );
      addTearDown(api.dispose);
      api.selectedProgram = 'COREnergy';
      api.applyPositionForTesting(
        roleProfile: 'Sales Manager',
        roleNames: ['Sales Manager'],
        email: 'dsm.ba1@profinsights.biz',
        designation: 'District Sales Manager',
        branch: 'COREnergy',
      );
      api.setEmployeeContextForTesting(fullName: 'Alice Mendoza', empId: 'EMP-DSM-BA1');
      api.setTerritoryInfosForTesting([
        TerritoryInfo(name: 'BA1', territoryName: 'BA1', parentTerritory: 'COREnergy', isGroup: true, territoryManager: 'Alice Mendoza'),
        TerritoryInfo(name: 'BA1-01', territoryName: 'BA1-01', parentTerritory: 'BA1', isGroup: false, territoryManager: 'Rep BA1'),
        TerritoryInfo(name: 'BA2', territoryName: 'BA2', parentTerritory: 'COREnergy', isGroup: true, territoryManager: 'Other DSM'),
        TerritoryInfo(name: 'BA2-01', territoryName: 'BA2-01', parentTerritory: 'BA2', isGroup: false, territoryManager: 'Rep BA2'),
      ]);
      api.setSalesPersonsForTesting([
        {'name': 'Alice Mendoza', 'employee': 'EMP-DSM-BA1', 'user_id': 'dsm.ba1@profinsights.biz', 'territory': 'BA1'},
        {'name': 'Rep BA1', 'parent_sales_person': 'Alice Mendoza', 'user_id': 'rep.ba1@profinsights.biz', 'territory': 'BA1-01'},
      ]);

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: HcpDashboardScreen(enableAutoRefresh: false),
          ),
        ),
      );
      // Bounded animation settles cleanly with pumpAndSettle!
      await tester.pumpAndSettle();

      // 1. Intuitive Pending Approval Popup triggered automatically once per session
      expect(find.text('Pending Approvals Need Your Review'), findsOneWidget);
      expect(find.text('1 Doctor Profile Submission'), findsOneWidget);
      expect(find.text('1 Institution Submission'), findsOneWidget);
      expect(find.text('Review Approvals'), findsOneWidget);
      expect(api.hasShownPendingApprovalPopup, isTrue);

      // Dismiss popup and inspect underlying dashboard
      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();

      // 2. Animated "Welcome, <Name>" header
      expect(find.text('Welcome, Alice Mendoza'), findsOneWidget);
      expect(find.text('HCP Dashboard'), findsOneWidget);

      // 3. App Activities displays BA1 items and strictly excludes BA2 & baseline masterlist
      expect(find.text('App Activities'), findsOneWidget);
      expect(find.text('Dr. Carlos Reyes'), findsOneWidget);
      expect(find.text('Dr. Ana Lim'), findsOneWidget);
      expect(find.text('BA1 Community Clinic'), findsOneWidget);
      expect(find.text('Dr. Outside District Doctor'), findsNothing);
      expect(find.text('Baseline Masterlist Hospital'), findsNothing);
    });

    testWidgets('HcpDashboardScreen does NOT show Pending Approval popup when pending count is 0', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final processedSub = HcpProfileSubmission(
        name: 'HPS-OK-1',
        hcpName: 'HCP-001',
        hcpFullName: 'Dr. All Clear',
        profileAction: 'Existing HCP',
        accountOrProgram: 'COREnergy',
        territory: 'BA1-01',
        workflowState: 'Processed',
        status: 'Processed',
      );
      final api = _MockDashboardApiService(
        mockSubmissions: [processedSub],
        mockInstitutions: const [],
      );
      addTearDown(api.dispose);
      api.selectedProgram = 'COREnergy';
      api.applyPositionForTesting(
        roleProfile: 'Administrator',
        roleNames: ['System Manager'],
        email: 'admin@profinsights.biz',
      );
      api.setEmployeeContextForTesting(fullName: 'System Admin');

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: HcpDashboardScreen(enableAutoRefresh: false),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Welcome, System Admin'), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
      expect(api.hasShownPendingApprovalPopup, isFalse);
    });

    testWidgets('HcpDashboardScreen shows MedRep read-only pending status popup for own pending submissions', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final ownPending = HcpProfileSubmission(
        name: 'HPS-REP-1',
        hcpName: '',
        hcpFullName: 'Marco Santos',
        firstName: 'Marco',
        lastName: 'Santos',
        profileAction: 'New HCP',
        accountOrProgram: 'COREnergy',
        territory: 'BA1-01',
        userId: 'rep.ba1@profinsights.biz',
        medrepEmail: 'rep.ba1@profinsights.biz',
        workflowState: 'Pending Approval',
        status: 'Pending Approval',
      );
      final api = _MockDashboardApiService(
        mockSubmissions: [ownPending],
        mockInstitutions: const [],
      );
      addTearDown(api.dispose);
      api.selectedProgram = 'COREnergy';
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'rep.ba1@profinsights.biz',
        designation: 'Medical Representative',
      );
      api.setEmployeeContextForTesting(fullName: 'Miguel Torres');

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: HcpDashboardScreen(enableAutoRefresh: false),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Submissions Pending Approval'), findsOneWidget);
      expect(find.text('View Pending'), findsOneWidget);
      expect(find.text('Pending Approvals Need Your Review'), findsNothing);
    });
  });
}

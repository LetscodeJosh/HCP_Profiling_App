import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hcp_profiling/models/hcp.dart';
import 'package:hcp_profiling/models/hcp_account.dart';
import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/models/submission.dart';
import 'package:hcp_profiling/screens/submission_history_screen.dart';
import 'package:hcp_profiling/services/api_service.dart';
import 'package:hcp_profiling/services/db_helper.dart';

class _PerRecordSyncTestApi extends ApiService {
  final List<HcpProfileSubmission> serverSubmissions = [];
  final List<String> syncedDoctorNames = [];
  final List<String> syncedInstitutionNames = [];
  bool failNextSubmission = false;

  _PerRecordSyncTestApi() : super.forTest();

  @override
  Future<List<HcpProfileSubmission>> fetchSubmissions({bool forceRefresh = false}) async {
    await refreshPendingOfflineQueueState();
    return [...pendingOfflineSubmissions, ...serverSubmissions];
  }

  @override
  Future<List<Hcp>> fetchDoctors({bool forceRefresh = false}) async => const [];

  @override
  Future<List<Institution>> fetchInstitutions({bool forceRefresh = false}) async => const [];

  @override
  Future<List<HcpAccount>> fetchHcpAccounts({bool enableAutoRollover = true, DateTime? referenceDate}) async => const [];

  @override
  Future<List<Specialization>> fetchSpecializations({bool forceRefresh = false}) async => const [];

  @override
  Future<List<TerritoryInfo>> fetchTerritoryInfos({bool forceRefresh = false}) async => const [];

  @override
  Future<List<Map<String, dynamic>>> fetchSalesPersons({bool forceRefresh = false}) async => const [];

  @override
  bool canCurrentUserAccessSubmission(HcpProfileSubmission submission) => true;

  @override
  Future<bool> checkOnlineStatus() async {
    setOfflineModeForTesting(false);
    return true;
  }
}

OfflineQueueItem _buildQueuedSubmission({
  required String localId,
  required String owner,
  required String firstName,
  required String lastName,
  String? offlineInstitutionId,
  String? offlineInstitutionName,
  String status = 'pending',
  String? lastError,
}) {
  final fullName = '$firstName $lastName';
  return OfflineQueueItem(
    localId: localId,
    ownerUser: owner,
    actionType: OfflineActionType.createSubmission,
    priority: OfflineActionType.priorityFor(OfflineActionType.createSubmission),
    status: status,
    lastError: lastError,
    createdAt: '2026-12-16T09:00:00.000',
    updatedAt: '2026-12-16T09:00:00.000',
    payload: {
      'is_existing_doctor': false,
      'is_resubmission': false,
      'submission': {
        'name': localId,
        'hcp_full_name': fullName,
        'first_name': firstName,
        'last_name': lastName,
        'hcp_name': '',
        'profile_action': 'New HCP',
        'workflow_state': 'Pending Approval',
        'application_status': 'Not Applied',
        'account_or_program': 'iNova-Dental',
        'territory': 'INB-01',
        'submission_date': '2026-12-16 09:00:00',
        'consent_privacy_understood': 1,
        if (offlineInstitutionId != null) 'institution': offlineInstitutionId,
        if (offlineInstitutionId != null)
          'table_workplaces': [
            {
              'hcp_workplace': offlineInstitutionId,
              'workplace_name': offlineInstitutionName ?? offlineInstitutionId,
              'preferred': 1,
            },
          ],
      },
    },
  );
}

OfflineQueueItem _buildQueuedInstitution({
  required String localId,
  required String owner,
  required String workplaceName,
}) {
  return OfflineQueueItem(
    localId: localId,
    ownerUser: owner,
    actionType: OfflineActionType.createInstitution,
    priority: OfflineActionType.priorityFor(OfflineActionType.createInstitution),
    createdAt: '2026-12-16T09:00:00.000',
    updatedAt: '2026-12-16T09:00:00.000',
    payload: {
      'workplaceName': workplaceName,
      'region': 'NCR',
      'province': 'Metro Manila-Makati',
      'city': 'Makati City',
      'ownership': 'Private',
      'institutionType': 'Clinic',
      'serviceCapability': 'Dental Clinic',
      'isCertified': true,
    },
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('feature/per_record_individual_offline_sync', () {
    test('syncSingleOfflineItem pushes ONLY the selected record and leaves other queued records untouched', () async {
      final api = _PerRecordSyncTestApi();
      final store = InMemoryOfflineSyncStore();
      api.setOfflineStoreForTesting(store);
      api.setSubmissionDraftStoreForTesting(InMemorySubmissionDraftStore());
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'medrep@pims-marketing.com',
        designation: 'Medical Representative',
        branch: 'iNova-Dental',
      );
      api.setSessionForTesting(sessionCookie: 'sid=live', csrfToken: 'csrf_live');
      api.ensureSessionOverrideForTesting = () async => true;
      api.setOfflineModeForTesting(false);

      await store.enqueue(_buildQueuedSubmission(
        localId: 'OFFLINE-SUB-1',
        owner: 'medrep@pims-marketing.com',
        firstName: 'Ana',
        lastName: 'Reyes',
      ));
      await store.enqueue(_buildQueuedSubmission(
        localId: 'OFFLINE-SUB-2',
        owner: 'medrep@pims-marketing.com',
        firstName: 'Ben',
        lastName: 'Santos',
      ));
      await store.enqueue(_buildQueuedSubmission(
        localId: 'OFFLINE-SUB-3',
        owner: 'medrep@pims-marketing.com',
        firstName: 'Cara',
        lastName: 'Cruz',
      ));

      api.syncSubmissionExecutorForTesting = (sub, isResub, resubAction) async {
        api.syncedDoctorNames.add(sub.hcpFullName ?? '');
        return sub.copyWith(name: 'HCP-PROF-2026-LIVE-${api.syncedDoctorNames.length}');
      };

      final res = await api.syncSingleOfflineItem('OFFLINE-SUB-2');

      expect(res.syncedCount, 1);
      expect(res.failedCount, 0);
      expect(res.remainingCount, 2);
      expect(api.syncedDoctorNames, ['Ben Santos']);
      expect(api.syncingOfflineItemId, isNull);
      expect(api.isSyncingOfflineQueue, isFalse);

      final remaining = await store.getPendingItems(ownerUser: 'medrep@pims-marketing.com');
      expect(remaining.map((e) => e.localId).toList(), ['OFFLINE-SUB-1', 'OFFLINE-SUB-3']);

      api.dispose();
    });

    test('syncSingleOfflineItem syncs ONLY the referenced prerequisite offline institution and remaps its ID', () async {
      final api = _PerRecordSyncTestApi();
      final store = InMemoryOfflineSyncStore();
      api.setOfflineStoreForTesting(store);
      api.setSubmissionDraftStoreForTesting(InMemorySubmissionDraftStore());
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'medrep@pims-marketing.com',
        designation: 'Medical Representative',
        branch: 'iNova-Dental',
      );
      api.setSessionForTesting(sessionCookie: 'sid=live', csrfToken: 'csrf_live');
      api.ensureSessionOverrideForTesting = () async => true;
      api.setOfflineModeForTesting(false);

      await store.enqueue(_buildQueuedInstitution(
        localId: 'OFFLINE-INST-A',
        owner: 'medrep@pims-marketing.com',
        workplaceName: 'Alpha Smile Dental Clinic',
      ));
      await store.enqueue(_buildQueuedInstitution(
        localId: 'OFFLINE-INST-B',
        owner: 'medrep@pims-marketing.com',
        workplaceName: 'Beta Bright Dental Clinic',
      ));
      await store.enqueue(_buildQueuedSubmission(
        localId: 'OFFLINE-SUB-A',
        owner: 'medrep@pims-marketing.com',
        firstName: 'Doctor',
        lastName: 'Alpha',
        offlineInstitutionId: 'OFFLINE-INST-A',
        offlineInstitutionName: 'Alpha Smile Dental Clinic',
      ));
      await store.enqueue(_buildQueuedSubmission(
        localId: 'OFFLINE-SUB-B',
        owner: 'medrep@pims-marketing.com',
        firstName: 'Doctor',
        lastName: 'Beta',
        offlineInstitutionId: 'OFFLINE-INST-B',
        offlineInstitutionName: 'Beta Bright Dental Clinic',
      ));

      String? remappedWorkplaceId;
      api.syncInstitutionExecutorForTesting = (payload) async {
        final name = (payload['workplaceName'] ?? '').toString();
        api.syncedInstitutionNames.add(name);
        return Institution(
          name: 'INST-LIVE-9001',
          institutionName: name,
          institutionType: 'Clinic',
          serviceCapability: 'Dental Clinic',
        );
      };
      api.syncSubmissionExecutorForTesting = (sub, isResub, resubAction) async {
        api.syncedDoctorNames.add(sub.hcpFullName ?? '');
        remappedWorkplaceId = sub.workplaces.isNotEmpty ? sub.workplaces.first.hcpWorkplace : sub.institution;
        return sub.copyWith(name: 'HCP-PROF-2026-9001');
      };

      final res = await api.syncSingleOfflineItem('OFFLINE-SUB-A');

      // Prerequisite institution OFFLINE-INST-A + target submission OFFLINE-SUB-A synced; B untouched
      expect(res.syncedCount, 2);
      expect(res.failedCount, 0);
      expect(res.remainingCount, 2);
      expect(api.syncedInstitutionNames, ['Alpha Smile Dental Clinic']);
      expect(api.syncedDoctorNames, ['Doctor Alpha']);
      expect(remappedWorkplaceId, 'INST-LIVE-9001');

      final remaining = await store.getPendingItems(ownerUser: 'medrep@pims-marketing.com');
      expect(remaining.map((e) => e.localId).toSet(), {'OFFLINE-INST-B', 'OFFLINE-SUB-B'});

      api.dispose();
    });

    test('syncSingleOfflineItem isolates a failing record so other queued records can still sync individually', () async {
      final api = _PerRecordSyncTestApi();
      final store = InMemoryOfflineSyncStore();
      api.setOfflineStoreForTesting(store);
      api.setSubmissionDraftStoreForTesting(InMemorySubmissionDraftStore());
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'medrep@pims-marketing.com',
        designation: 'Medical Representative',
        branch: 'iNova-Dental',
      );
      api.setSessionForTesting(sessionCookie: 'sid=live', csrfToken: 'csrf_live');
      api.ensureSessionOverrideForTesting = () async => true;
      api.setOfflineModeForTesting(false);

      await store.enqueue(_buildQueuedSubmission(
        localId: 'OFFLINE-SUB-FAIL',
        owner: 'medrep@pims-marketing.com',
        firstName: 'Broken',
        lastName: 'Record',
      ));
      await store.enqueue(_buildQueuedSubmission(
        localId: 'OFFLINE-SUB-GOOD',
        owner: 'medrep@pims-marketing.com',
        firstName: 'Clean',
        lastName: 'Record',
      ));

      api.failNextSubmission = true;
      api.syncSubmissionExecutorForTesting = (sub, isResub, resubAction) async {
        if (api.failNextSubmission) {
          api.failNextSubmission = false;
          throw Exception('Simulated validation error');
        }
        api.syncedDoctorNames.add(sub.hcpFullName ?? '');
        return sub.copyWith(name: 'HCP-PROF-2026-CLEAN');
      };

      final failRes = await api.syncSingleOfflineItem('OFFLINE-SUB-FAIL');
      expect(failRes.syncedCount, 0);
      expect(failRes.failedCount, 1);
      expect(failRes.remainingCount, 2);
      expect(failRes.errors, isNotEmpty);

      // Now sync ONLY the clean record individually — succeeds cleanly while the failed item remains queued
      final goodRes = await api.syncSingleOfflineItem('OFFLINE-SUB-GOOD');
      expect(goodRes.syncedCount, 1);
      expect(goodRes.failedCount, 0);
      expect(goodRes.remainingCount, 1);
      expect(api.syncedDoctorNames, ['Clean Record']);

      final remaining = await store.getPendingItems(ownerUser: 'medrep@pims-marketing.com');
      expect(remaining.length, 1);
      expect(remaining.first.localId, 'OFFLINE-SUB-FAIL');
      expect(remaining.first.status, 'failed');

      api.dispose();
    });

    testWidgets('Desktop table shows per-row Sync button and pushes ONLY the tapped submission', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _PerRecordSyncTestApi();
      final store = InMemoryOfflineSyncStore();
      api.setOfflineStoreForTesting(store);
      api.setSubmissionDraftStoreForTesting(InMemorySubmissionDraftStore());
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'medrep@pims-marketing.com',
        designation: 'Medical Representative',
        branch: 'iNova-Dental',
      );
      api.setProgram('iNova-Dental');
      api.setSessionForTesting(sessionCookie: 'sid=live', csrfToken: 'csrf_live');
      api.ensureSessionOverrideForTesting = () async => true;
      api.setOfflineModeForTesting(false);

      await store.enqueue(_buildQueuedSubmission(
        localId: 'OFFLINE-SUB-ROW-1',
        owner: 'medrep@pims-marketing.com',
        firstName: 'First',
        lastName: 'Queued',
      ));
      await store.enqueue(_buildQueuedSubmission(
        localId: 'OFFLINE-SUB-ROW-2',
        owner: 'medrep@pims-marketing.com',
        firstName: 'Second',
        lastName: 'Queued',
      ));
      await api.refreshPendingOfflineQueueState();

      api.syncSubmissionExecutorForTesting = (sub, isResub, resubAction) async {
        api.syncedDoctorNames.add(sub.hcpFullName ?? '');
        final synced = sub.copyWith(
          name: 'HCP-PROF-2026-ROW-2',
          workflowState: 'Pending Approval',
          status: 'Pending Approval',
          isPendingSync: false,
          localQueueId: null,
        );
        api.serverSubmissions.add(synced);
        return synced;
      };

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(0.75)),
              child: child!,
            ),
            home: const SubmissionHistoryScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final row1Btn = find.byKey(const Key('submission_row_sync_offline_OFFLINE-SUB-ROW-1'));
      final row2Btn = find.byKey(const Key('submission_row_sync_offline_OFFLINE-SUB-ROW-2'));
      expect(row1Btn, findsOneWidget);
      expect(row2Btn, findsOneWidget);

      // Tap Sync ONLY on row 2
      await tester.tap(row2Btn);
      await tester.pumpAndSettle();

      expect(api.syncedDoctorNames, ['Second Queued']);
      expect(find.byKey(const Key('submission_row_sync_offline_OFFLINE-SUB-ROW-2')), findsNothing);
      expect(find.byKey(const Key('submission_row_sync_offline_OFFLINE-SUB-ROW-1')), findsOneWidget);
      expect(find.textContaining('Synced "Second Queued"'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      api.dispose();
    });

    testWidgets('Mobile card shows per-row Sync/Retry button and detail modal Sync pushes individual record', (tester) async {
      tester.view.physicalSize = const Size(640, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _PerRecordSyncTestApi();
      final store = InMemoryOfflineSyncStore();
      api.setOfflineStoreForTesting(store);
      api.setSubmissionDraftStoreForTesting(InMemorySubmissionDraftStore());
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'medrep@pims-marketing.com',
        designation: 'Medical Representative',
        branch: 'iNova-Dental',
      );
      api.setProgram('iNova-Dental');
      api.setSessionForTesting(sessionCookie: 'sid=live', csrfToken: 'csrf_live');
      api.ensureSessionOverrideForTesting = () async => true;
      api.setOfflineModeForTesting(false);

      await store.enqueue(_buildQueuedSubmission(
        localId: 'OFFLINE-SUB-MOB-1',
        owner: 'medrep@pims-marketing.com',
        firstName: 'Maria',
        lastName: 'Clara',
        status: 'failed',
        lastError: 'Temporary timeout',
      ));
      await store.enqueue(_buildQueuedSubmission(
        localId: 'OFFLINE-SUB-MOB-2',
        owner: 'medrep@pims-marketing.com',
        firstName: 'Jose',
        lastName: 'Rizal',
      ));
      await api.refreshPendingOfflineQueueState();

      api.syncSubmissionExecutorForTesting = (sub, isResub, resubAction) async {
        api.syncedDoctorNames.add(sub.hcpFullName ?? '');
        final synced = sub.copyWith(
          name: 'HCP-PROF-2026-MOB-1',
          workflowState: 'Pending Approval',
          status: 'Pending Approval',
          isPendingSync: false,
          localQueueId: null,
        );
        api.serverSubmissions.add(synced);
        return synced;
      };

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(0.75)),
              child: child!,
            ),
            home: const SubmissionHistoryScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Mobile card displays inline Retry button for failed item and Sync button for pending item
      expect(find.byKey(const Key('submission_card_sync_offline_OFFLINE-SUB-MOB-1')), findsOneWidget);
      expect(find.byKey(const Key('submission_card_sync_offline_OFFLINE-SUB-MOB-2')), findsOneWidget);
      expect(find.text('Temporary timeout'), findsOneWidget);

      // Open detail modal for Maria Clara and tap the modal's individual Sync button
      await tester.tap(find.text('Maria Clara'));
      await tester.pumpAndSettle();

      final modalSyncBtn = find.byKey(const Key('submission_detail_sync_offline_OFFLINE-SUB-MOB-1'));
      expect(modalSyncBtn, findsOneWidget);
      await tester.tap(modalSyncBtn);
      await tester.pumpAndSettle();

      expect(api.syncedDoctorNames, ['Maria Clara']);
      expect(find.byKey(const Key('submission_card_sync_offline_OFFLINE-SUB-MOB-1')), findsNothing);
      expect(find.byKey(const Key('submission_card_sync_offline_OFFLINE-SUB-MOB-2')), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      api.dispose();
    });
  });
}

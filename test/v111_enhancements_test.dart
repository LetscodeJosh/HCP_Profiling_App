import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hcp_profiling/app_config.dart';
import 'package:hcp_profiling/models/hcp_account.dart';
import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/models/submission.dart';
import 'package:hcp_profiling/screens/hcp_dashboard_screen.dart';
import 'package:hcp_profiling/services/api_service.dart';
import 'package:hcp_profiling/services/app_logger.dart';
import 'package:hcp_profiling/services/data_sanitizer.dart';
import 'package:hcp_profiling/services/db_helper.dart';
import 'package:hcp_profiling/services/geotag_service.dart';
import 'package:hcp_profiling/services/offline_auth_crypto.dart';

class _MockV111DashboardApiService extends ApiService {
  _MockV111DashboardApiService() : super.forTest() {
    setOfflineStoreForTesting(InMemoryOfflineSyncStore());
    setAuthVaultStoreForTesting(InMemoryOfflineAuthVaultStore());
  }

  @override
  Future<List<HcpProfileSubmission>> fetchSubmissions() async => const [];

  @override
  Future<List<Institution>> fetchInstitutions() async => const [];

  @override
  Future<List<HcpAccount>> fetchHcpAccounts({
    bool enableAutoRollover = true,
    DateTime? referenceDate,
  }) async =>
      const [];

  @override
  Future<List<TerritoryInfo>> fetchTerritoryInfos({bool forceRefresh = false}) async =>
      territoryInfos;

  @override
  Future<List<Map<String, dynamic>>> fetchSalesPersons({bool forceRefresh = false}) async =>
      salesPersons;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('T1 — Existing HCP Offline Sync Status (Draft -> Processed)', () {
    test('DataSanitizer preserves application_status casing without breaking status sanitization', () {
      final sanitized = DataSanitizer.sanitizePayload({
        'profile_action': 'Existing HCP',
        'workflow_state': 'Processed',
        'application_status': 'Applied',
        'status': 'Pending Approval',
        'hcp_full_name': 'juan dela cruz',
      });

      expect(sanitized['profile_action'], 'Existing HCP');
      expect(sanitized['workflow_state'], 'Processed');
      expect(sanitized['application_status'], 'Applied');
      // Preserves existing DataSanitizer contract verified in data_sanitizer_test.dart
      expect(sanitized['status'], 'PENDING APPROVAL');
      expect(sanitized['hcp_full_name'], 'Juan Dela Cruz');
    });

    test('Existing HCP queued offline enforces Processed / Applied upon reconnect sync', () async {
      SharedPreferences.setMockInitialValues({});
      final syncStore = InMemoryOfflineSyncStore();
      final api = ApiService.forTest();
      addTearDown(api.dispose);

      api.setOfflineStoreForTesting(syncStore);
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'rep.ba1@profinsights.biz',
        designation: 'Medical Representative',
        branch: 'COREnergy',
      );
      api.setSessionForTesting(sessionCookie: 'sid=live_sid_t1', csrfToken: 'csrf_t1');
      api.ensureSessionOverrideForTesting = () async => true;
      api.setOfflineModeForTesting(true);

      // Simulate an offline Existing HCP submission whose raw state drifted to Draft / APPLIED
      final existingSub = HcpProfileSubmission(
        hcpName: 'HCP-00105',
        hcpFullName: 'Maria Clara Santos',
        firstName: 'Maria',
        middleName: 'Clara',
        lastName: 'Santos',
        profileAction: 'Existing HCP',
        hcpType: 'HCP-TYPE-01',
        hcpPractice: 'Dispensing',
        consentPrivacyUnderstood: true,
        accountOrProgram: 'COREnergy',
        territory: 'BA1-01',
        userId: 'rep.ba1@profinsights.biz',
        medrepEmail: 'rep.ba1@profinsights.biz',
        submissionDate: '2026-12-06T09:00:00',
        workflowState: 'Draft',
        status: 'Draft',
        applicationStatus: 'APPLIED',
      );

      final queued = await api.submitProfileOfflineAware(
        submission: existingSub,
        isExistingDoctor: true,
        isResubmission: false,
      );
      expect(queued.queuedOffline, isTrue);
      expect(api.pendingOfflineSyncCount, 1);

      HcpProfileSubmission? dispatchedToServer;
      api.syncSubmissionExecutorForTesting = (sub, isResub, resubAction) async {
        dispatchedToServer = sub;
        return sub.copyWith(
          name: 'HPS-LIVE-8801',
          workflowState: 'Processed',
          status: 'Processed',
          applicationStatus: 'Applied',
          isPendingSync: false,
          localQueueId: '',
        );
      };

      api.setOfflineModeForTesting(false);
      final result = await api.syncOfflineQueue(manual: true);

      expect(result.isClean, isTrue);
      expect(result.syncedCount, 1);
      expect(result.remainingCount, 0);
      expect(dispatchedToServer, isNotNull);
      expect(dispatchedToServer!.profileAction, 'Existing HCP');
      expect(dispatchedToServer!.workflowState, 'Processed');
      expect(dispatchedToServer!.status, 'Processed');
      expect(dispatchedToServer!.applicationStatus, 'Applied');
      expect(api.pendingOfflineSyncCount, 0);
    });
  });

  group('T2 — Silent Step 1 Geotagging (ERPNext DocType Only, Hidden in Mobile App)', () {
    tearDown(() {
      GeotagService.captureOverrideForTesting = null;
      GeotagService.lastKnownOverrideForTesting = null;
      GeotagService.reverseGeocodeOverrideForTesting = null;
    });

    test('HcpProfileSubmission hydrates SubmissionGeotag from changes_json string and preserves on copyWith', () {
      final rawChanges = jsonEncode({
        'geotag': {
          'latitude': 14.554729,
          'longitude': 121.024445,
          'accuracy_meters': 12.5,
          'street': 'Ayala Avenue',
          'barangay': 'Bel-Air',
          'city': 'Makati City',
          'province': 'Metro Manila',
          'captured_at': '2026-12-06T10:15:00Z',
          'source': 'gps_online',
        },
      });

      final sub = HcpProfileSubmission.fromJson({
        'name': 'HPS-GEO-001',
        'hcp_full_name': 'Dr. Jose Rizal',
        'profile_action': 'Existing HCP',
        'workflow_state': 'Processed',
        'changes_json': rawChanges,
      });

      expect(sub.hasGeotag, isTrue);
      expect(sub.geotag!.latitude, closeTo(14.554729, 0.000001));
      expect(sub.geotag!.longitude, closeTo(121.024445, 0.000001));
      expect(sub.geotag!.displayLocation, 'Ayala Avenue, Bel-Air, Makati City, Metro Manila');

      final copied = sub.copyWith(workflowState: 'Approved');
      expect(copied.hasGeotag, isTrue);
      expect(copied.geotag!.formattedCoordinates, '14.554729, 121.024445');
    });

    test('Offline GPS pin is automatically reverse-geocoded & enriched upon reconnect sync', () async {
      SharedPreferences.setMockInitialValues({});
      final syncStore = InMemoryOfflineSyncStore();
      final api = ApiService.forTest();
      addTearDown(api.dispose);

      GeotagService.reverseGeocodeOverrideForTesting = (lat, lng) async => {
            'address': 'Espana Blvd, Sampaloc, Manila, Metro Manila',
            'street': 'Espana Blvd',
            'barangay': 'Sampaloc',
            'city': 'Manila',
            'province': 'Metro Manila',
          };

      api.setOfflineStoreForTesting(syncStore);
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'rep.geo@profinsights.biz',
        designation: 'Medical Representative',
        branch: 'COREnergy',
      );
      api.setSessionForTesting(sessionCookie: 'sid=live_geo', csrfToken: 'csrf_geo');
      api.ensureSessionOverrideForTesting = () async => true;
      api.setOfflineModeForTesting(true);

      const offlineTag = SubmissionGeotag(
        latitude: 14.609100,
        longitude: 120.989500,
        accuracyMeters: 18.0,
        capturedAt: '2026-12-06T10:30:00Z',
        source: 'gps_offline',
      );
      expect(offlineTag.isOfflineUnresolved, isTrue);
      expect(offlineTag.displayLocation, contains('Offline GPS Pin'));

      final offlineSub = HcpProfileSubmission(
        hcpName: 'HCP-00201',
        hcpFullName: 'Dr. Antonio Luna',
        firstName: 'Antonio',
        lastName: 'Luna',
        profileAction: 'Existing HCP',
        consentPrivacyUnderstood: true,
        accountOrProgram: 'COREnergy',
        territory: 'BA1-01',
        userId: 'rep.geo@profinsights.biz',
        medrepEmail: 'rep.geo@profinsights.biz',
        geotag: offlineTag,
        changesJson: jsonEncode({'geotag': offlineTag.toJson()}),
        changeSummaryHtml: '<h3>Summary of Changes</h3>${offlineTag.toErpNextHtmlBlock()}',
      );

      await api.submitProfileOfflineAware(
        submission: offlineSub,
        isExistingDoctor: true,
        isResubmission: false,
      );

      HcpProfileSubmission? syncedSub;
      String? auditSubmissionName;
      SubmissionGeotag? auditGeotag;
      api.syncSubmissionExecutorForTesting = (sub, isResub, resubAction) async {
        syncedSub = sub;
        return sub.copyWith(name: 'HPS-GEO-LIVE', workflowState: 'Processed', isPendingSync: false);
      };
      api.postGeotagAuditOverrideForTesting = (subName, tag) async {
        auditSubmissionName = subName;
        auditGeotag = tag;
        return true;
      };

      api.setOfflineModeForTesting(false);
      final res = await api.syncOfflineQueue(manual: true);

      expect(res.isClean, isTrue);
      expect(syncedSub, isNotNull);
      expect(syncedSub!.hasGeotag, isTrue);
      expect(syncedSub!.geotag!.source, 'gps_online');
      expect(syncedSub!.geotag!.city, 'Manila');
      expect(syncedSub!.geotag!.displayLocation, 'Espana Blvd, Sampaloc, Manila, Metro Manila');
      final decodedChanges = jsonDecode(syncedSub!.changesJson!) as Map<String, dynamic>;
      expect(decodedChanges['geotag']['city'], 'Manila');
      // Verify ERPNext server-proof Comment audit fired with enriched geotag on the synced doc
      expect(auditSubmissionName, 'HPS-GEO-LIVE');
      expect(auditGeotag, isNotNull);
      expect(auditGeotag!.source, 'gps_online');
      expect(auditGeotag!.displayLocation, 'Espana Blvd, Sampaloc, Manila, Metro Manila');
      // Verify ERPNext DocType change_summary_html preserves existing summary AND upgrades to verified map card
      expect(syncedSub!.changeSummaryHtml, contains('<h3>Summary of Changes</h3>'));
      expect(syncedSub!.changeSummaryHtml, contains('GPS Verified'));
      expect(syncedSub!.changeSummaryHtml, isNot(contains('GPS Offline Pin')));
      expect(syncedSub!.changeSummaryHtml, contains('Espana Blvd, Sampaloc, Manila, Metro Manila'));
      expect(syncedSub!.changeSummaryHtml, contains('https://www.openstreetmap.org/export/embed.html?'));
      expect(syncedSub!.changeSummaryHtml, contains('marker=14.609100%2C120.989500'));
    });

    test('toErpNextAuditComment survives Frappe Quill HTML wrapping and filters out of mobile comments', () {
      const tag = SubmissionGeotag(
        latitude: 14.554729,
        longitude: 121.024445,
        accuracyMeters: 14.6,
        street: 'Ayala | Ave <script>',
        barangay: 'Bel-Air',
        city: 'Makati City',
        province: 'Metro Manila',
        capturedAt: '2026-12-06T23:27:03',
        source: 'gps_online',
      );
      final audit = tag.toErpNextAuditComment();
      expect(audit, startsWith('[HCP_GEOTAG_VERIFIED] | Location: '));
      expect(audit, contains('Coordinates: 14.554729, 121.024445'));
      expect(audit, contains('Accuracy: ±15m'));
      expect(audit, isNot(contains('<script>')));
      expect(SubmissionGeotag.isGeotagAuditComment(audit), isTrue);
      expect(SubmissionGeotag.isGeotagAuditComment('Incomplete doctor details'), isFalse);

      final wrappedByFrappe = '<div class="ql-editor read-mode"><p>$audit</p></div>';
      final parsed = SubmissionGeotag.fromAuditComment(wrappedByFrappe);
      expect(parsed, isNotNull);
      expect(parsed!.latitude, closeTo(14.554729, 0.000001));
      expect(parsed.longitude, closeTo(121.024445, 0.000001));
      expect(parsed.accuracyMeters, 15.0);
      expect(parsed.source, 'gps_online');
      expect(parsed.displayLocation, contains('Makati City'));
    });

    test('toErpNextHtmlBlock escapes untrusted reverse-geocode HTML, embeds pin map links, and never alters New Doctor detection', () {
      const tag = SubmissionGeotag(
        latitude: 14.554729,
        longitude: 121.024445,
        accuracyMeters: 9.4,
        street: 'St. Luke\'s <script>alert(1)</script> & Clinic',
        barangay: 'Bel-Air',
        city: 'Makati City',
        province: 'Metro Manila',
        capturedAt: '2026-12-06T10:15:00Z',
        source: 'gps_online',
      );

      final html = tag.toErpNextHtmlBlock();
      expect(html, contains(SubmissionGeotag.erpNextHtmlStartMarker));
      expect(html, contains(SubmissionGeotag.erpNextHtmlEndMarker));
      expect(html, contains('Profiling Location Verification (Geotag)'));
      expect(html, contains('GPS Verified'));
      expect(html, contains('14.554729, 121.024445'));
      expect(html, contains('https://www.openstreetmap.org/export/embed.html?'));
      expect(html, contains('https://www.openstreetmap.org/?mlat=14.554729&amp;mlon=121.024445'));
      expect(html, contains('https://www.google.com/maps/search/?api=1&amp;query=14.554729%2C121.024445'));
      // XSS escaping check
      expect(html, isNot(contains('<script>')));
      expect(html, contains('&lt;script&gt;'));
      expect(html, contains('&amp; Clinic'));
      // Must NEVER trigger HcpProfileSubmission.isNewDoctorSubmission on Existing HCPs
      expect(html, isNot(contains('New Doctor Information')));
    });

    test('Mobile app screens completely hide geotagging and interactive map from MedRep & DSM', () {
      final historySource = File('lib/screens/submission_history_screen.dart').readAsStringSync();
      final wizardSource = File('lib/screens/hcp_wizard_screen.dart').readAsStringSync();

      // Zero map or geotag UI rendered in SubmissionHistoryScreen
      expect(historySource.contains('GeotagPinMapCard'), isFalse);
      expect(historySource.contains('FlutterMap'), isFalse);
      expect(historySource.contains('Profiling Location (Geotag)'), isFalse);
      expect(historySource.contains('GPS Coordinates (Lat, Lng)'), isFalse);
      expect(historySource.contains('No profiling geotag recorded'), isFalse);
      // Tab 5 Changes JSON preview strips geotag before displaying on mobile
      expect(historySource.contains("..remove('geotag')"), isTrue);

      // Zero map UI in profiling wizard while silent capture remains active
      expect(wizardSource.contains('GeotagPinMapCard'), isFalse);
      expect(wizardSource.contains('FlutterMap'), isFalse);
      expect(wizardSource.contains('_triggerSilentGeotagCapture()'), isTrue);
      expect(wizardSource.contains('effectiveGeotag.toErpNextHtmlBlock()'), isTrue);
      expect(File('lib/widgets/geotag_pin_map.dart').existsSync(), isFalse);
    });
  });

  group('T3 — UI Polish (Centered HCP Dashboard Header & Step 2 Buttons)', () {
    testWidgets('HcpDashboardScreen centers "HCP Dashboard" and omits top-left "HCP Nexus"', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = _MockV111DashboardApiService();
      addTearDown(api.dispose);

      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'rep.ui@profinsights.biz',
        designation: 'Medical Representative',
        branch: 'COREnergy',
      );
      api.setEmployeeContextForTesting(fullName: 'Juan Dela Cruz');
      api.setSessionForTesting(sessionCookie: 'sid=ui_test', csrfToken: 'csrf_ui');

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: HcpDashboardScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final appBar = tester.widget<AppBar>(find.byType(AppBar));
      expect(appBar.centerTitle, isTrue);
      expect(find.text('HCP Dashboard'), findsOneWidget);
      expect(find.text('HCP Nexus'), findsNothing);
    });

    test('Step 2 wizard buttons have zero redundant "+ " prefixes', () {
      final wizardSource = File('lib/screens/hcp_wizard_screen.dart').readAsStringSync();
      expect(wizardSource.contains("'+ Add Specialization'"), isFalse);
      expect(wizardSource.contains("'+ Add Institution'"), isFalse);
      expect(wizardSource.contains("'+ Propose New Institution'"), isFalse);
      expect(wizardSource.contains("'+ Add Contact/Email'"), isFalse);
      expect(wizardSource.contains("'Add Specialization'"), isTrue);
      expect(wizardSource.contains("'Add Institution'"), isTrue);
      expect(wizardSource.contains("'Propose New Institution'"), isTrue);
      expect(wizardSource.contains("'Add Contact/Email'"), isTrue);
    });
  });

  group('T4 — Secure SQLite Offline Login Credential Vault & RBAC', () {
    setUp(() {
      OfflineAuthCrypto.iterationsOverrideForTesting = 500;
    });

    tearDown(() {
      OfflineAuthCrypto.iterationsOverrideForTesting = null;
      AppLogger.clear();
    });

    test('OfflineAuthCrypto derives unique salted PBKDF2-HMAC-SHA256 digests and verifies accurately', () async {
      expect(DbHelper.databaseNameForTesting, 'pims_hcpnexus_offline.db');
      final h1 = await OfflineAuthCrypto.hashPassword('P@ssw0rd!2026');
      final h2 = await OfflineAuthCrypto.hashPassword('P@ssw0rd!2026');

      expect(h1.saltBase64, isNot(equals(h2.saltBase64)));
      expect(h1.hashBase64, isNot(equals(h2.hashBase64)));
      expect(h1.hashBase64, isNot(contains('P@ssw0rd!2026')));

      final ok = await OfflineAuthCrypto.verifyPassword(
        password: 'P@ssw0rd!2026',
        expectedHashBase64: h1.hashBase64,
        saltBase64: h1.saltBase64,
        iterations: h1.iterations,
      );
      final bad = await OfflineAuthCrypto.verifyPassword(
        password: 'WrongPassword!',
        expectedHashBase64: h1.hashBase64,
        saltBase64: h1.saltBase64,
        iterations: h1.iterations,
      );
      expect(ok, isTrue);
      expect(bad, isFalse);
    });

    test('Enrolls on first online login, authenticates offline with zero plaintext storage, enforces 5-try lockout, and upgrades on reconnect', () async {
      SharedPreferences.setMockInitialValues({});
      final syncStore = InMemoryOfflineSyncStore();
      final vaultStore = InMemoryOfflineAuthVaultStore();
      final api = ApiService.forTest();
      addTearDown(api.dispose);

      api.setOfflineStoreForTesting(syncStore);
      api.setAuthVaultStoreForTesting(vaultStore);

      // 1. Unknown user cannot log in offline before first online login
      api.setOfflineModeForTesting(true);
      final firstTimeOffline = await api.login('newrep@profinsights.biz', 'Secret123!');
      expect(firstTimeOffline, isFalse);
      expect(api.loginErrorMessage, contains('First-time sign-in requires an internet connection'));

      // 2. Simulate first verified online login enrollment for a MedRep with routing trees
      api.setOfflineModeForTesting(false);
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'medrep.offline@profinsights.biz',
        designation: 'Medical Representative',
        branch: 'COREnergy',
      );
      api.setEmployeeContextForTesting(fullName: 'Ana Reyes', empId: 'EMP-0042');
      api.setTerritoryInfosForTesting([
        TerritoryInfo(
          name: 'BA1-01',
          territoryName: 'BA1-01',
          territoryManager: 'Ana Reyes',
          parentTerritory: 'BA1',
          program: 'COREnergy',
          customUserId: 'medrep.offline@profinsights.biz',
        ),
      ]);
      api.setSalesPersonsForTesting([
        {'name': 'Ana Reyes', 'employee': 'EMP-0042', 'parent_sales_person': 'DSM BA1'},
      ]);
      api.setSessionForTesting(sessionCookie: 'sid=online_init', csrfToken: 'csrf_init');

      await api.enrollUserInOfflineVault(
        username: 'medrep.offline@profinsights.biz',
        password: 'FieldRep#2026',
      );

      // Verify ZERO plaintext password in vault storage
      expect(vaultStore.rawRecords.length, 1);
      final stored = vaultStore.rawRecords.values.first;
      expect(stored.passwordHash, isNot(contains('FieldRep#2026')));
      expect(stored.salt, isNotEmpty);
      expect(stored.kdfAlg, 'PBKDF2-HMAC-SHA256');
      expect(stored.toDbMap().toString(), isNot(contains('FieldRep#2026')));

      // 3. Log out and turn off internet
      api.logout();
      expect(api.isAuthenticated, isFalse);
      api.setOfflineModeForTesting(true);

      // 4. Wrong password fails and tracks lockout after 5 consecutive failures
      for (int i = 1; i <= 5; i++) {
        final failed = await api.login('medrep.offline@profinsights.biz', 'BadPass$i');
        expect(failed, isFalse);
      }
      expect(api.loginErrorMessage, contains('temporarily locked'));

      // Correct password is still blocked during active lockout
      final blockedDuringLockout = await api.login('medrep.offline@profinsights.biz', 'FieldRep#2026');
      expect(blockedDuringLockout, isFalse);
      expect(api.loginErrorMessage, contains('temporarily locked'));

      // Simulate cooldown expiry by clearing lock state in test store
      await vaultStore.updateVaultAuthState(
        email: 'medrep.offline@profinsights.biz',
        serverUrl: api.baseUrl.trim().toLowerCase(),
        failedAttempts: 0,
        clearLockedUntil: true,
      );

      // 5. Log in offline with verified credentials
      final offlineOk = await api.login('medrep.offline@profinsights.biz', 'FieldRep#2026');
      expect(offlineOk, isTrue);
      expect(api.isAuthenticated, isTrue);
      expect(api.isOfflineSession, isTrue);
      expect(api.hasLiveServerSession, isFalse);
      expect(api.loggedInEmail, 'medrep.offline@profinsights.biz');
      expect(api.loggedInFullName, 'Ana Reyes');
      expect(api.employeeId, 'EMP-0042');
      expect(api.isMedRep, isTrue);
      expect(api.territoryInfos.length, 1);
      expect(api.salesPersons.length, 1);
      expect(api.hasVolatileReauthCredentialsForTesting, isTrue);

      // 6. Queue an offline submission while authenticated offline
      await api.submitProfileOfflineAware(
        submission: HcpProfileSubmission(
          hcpName: 'HCP-00999',
          hcpFullName: 'Dr. Offline Enrolled',
          firstName: 'Offline',
          lastName: 'Enrolled',
          profileAction: 'Existing HCP',
          consentPrivacyUnderstood: true,
          accountOrProgram: 'COREnergy',
          territory: 'BA1-01',
          userId: 'medrep.offline@profinsights.biz',
          medrepEmail: 'medrep.offline@profinsights.biz',
        ),
        isExistingDoctor: true,
        isResubmission: false,
      );

      // 7. Reconnect -> volatile RAM credentials upgrade cleanly to live sid and are wiped immediately
      String? upgradedUsername;
      api.volatileSessionUpgradeOverrideForTesting = (usr, pwd) async {
        upgradedUsername = usr;
        return pwd == 'FieldRep#2026' ? 'sid=upgraded_live_session' : null;
      };
      api.syncSubmissionExecutorForTesting = (sub, isResub, resubAction) async {
        return sub.copyWith(name: 'HPS-RECONNECT-01', workflowState: 'Processed', isPendingSync: false);
      };

      api.setOfflineModeForTesting(false);
      final syncResult = await api.syncOfflineQueue(manual: true);

      expect(syncResult.isClean, isTrue);
      expect(upgradedUsername, 'medrep.offline@profinsights.biz');
      expect(api.hasLiveServerSession, isTrue);
      expect(api.isOfflineSession, isFalse);
      expect(api.hasVolatileReauthCredentialsForTesting, isFalse);
    });

    test('Strict Vault RBAC blocks MedRep and DSM while permitting Senior Manager, SFE, and Admin redacted access only', () async {
      SharedPreferences.setMockInitialValues({});
      final vaultStore = InMemoryOfflineAuthVaultStore();
      final api = ApiService.forTest();
      addTearDown(api.dispose);
      api.setAuthVaultStoreForTesting(vaultStore);

      // Enroll a MedRep into the vault first
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'medrep.rbac@profinsights.biz',
        designation: 'Medical Representative',
      );
      api.setSessionForTesting(sessionCookie: 'sid=rep');
      await api.enrollUserInOfflineVault(
        username: 'medrep.rbac@profinsights.biz',
        password: 'RepPassword!1',
      );

      // 1. Ordinary MedRep MUST NOT view or revoke vault records
      expect(api.canAccessOfflineAuthVault, isFalse);
      await expectLater(api.listAuthorizedOfflineVaultAccounts(), throwsStateError);
      await expectLater(api.revokeOfflineVaultAccount('medrep.rbac@profinsights.biz'), throwsStateError);

      // 2. DSM (District Sales Manager) MUST ALSO BE BLOCKED from viewing or revoking vault records
      api.logout();
      api.applyPositionForTesting(
        roleProfile: 'Sales Manager',
        roleNames: ['Sales Manager'],
        email: 'dsm.ba1@profinsights.biz',
        designation: 'District Sales Manager',
      );
      api.setSessionForTesting(sessionCookie: 'sid=dsm');
      expect(api.isManager, isTrue);
      expect(api.isDsmUser, isTrue);
      expect(api.canAccessOfflineAuthVault, isFalse);
      await expectLater(api.listAuthorizedOfflineVaultAccounts(), throwsStateError);
      await expectLater(api.revokeOfflineVaultAccount('medrep.rbac@profinsights.biz'), throwsStateError);

      // 3. Senior Manager (non-DSM, e.g., Regional Sales Manager / Program Manager) CAN view redacted summaries
      api.logout();
      api.applyPositionForTesting(
        roleProfile: 'Sales Manager',
        roleNames: ['Sales Manager'],
        email: 'rsm.north@profinsights.biz',
        designation: 'Regional Sales Manager',
      );
      api.setSessionForTesting(sessionCookie: 'sid=rsm');
      expect(api.isDsmUser, isFalse);
      expect(api.canAccessOfflineAuthVault, isTrue);
      final summaries = await api.listAuthorizedOfflineVaultAccounts();
      expect(summaries.length, 1);
      expect(summaries.first.email, 'medrep.rbac@profinsights.biz');
      expect(summaries.first.designation, 'Medical Representative');

      // 4. Admin can revoke enrolled offline vault records
      api.logout();
      api.applyPositionForTesting(
        roleProfile: 'Administrator',
        roleNames: ['System Manager'],
        email: 'jptan@profinsights.biz',
        designation: 'System Administrator',
      );
      api.setSessionForTesting(sessionCookie: 'sid=admin');
      expect(api.canAccessOfflineAuthVault, isTrue);
      await api.revokeOfflineVaultAccount('medrep.rbac@profinsights.biz');
      expect(await api.listAuthorizedOfflineVaultAccounts(), isEmpty);
    });

    test('AppLogger redacts offline auth vault hash, salt, cookie, and sensitive error strings', () {
      AppLogger.clear();
      AppLogger.w(
        'VaultAudit',
        'Vault debug password_hash=ABCDEF123456 salt=XYZ987 cookie=sid=secret_cookie',
        'Exception: pbkdf2=leak123 password=MyRawPassword',
      );
      final exported = AppLogger.exportLogsAsText();
      expect(exported, isNot(contains('ABCDEF123456')));
      expect(exported, isNot(contains('XYZ987')));
      expect(exported, isNot(contains('secret_cookie')));
      expect(exported, isNot(contains('leak123')));
      expect(exported, isNot(contains('MyRawPassword')));
      expect(exported, contains('[REDACTED]'));
    });

    test('AppConfig.resolveEnvironment maps dev, staging, prod overrides and fallback cleanly', () {
      expect(AppConfig.resolveEnvironment('dev'), Environment.development);
      expect(AppConfig.resolveEnvironment('development'), Environment.development);
      expect(AppConfig.resolveEnvironment('staging'), Environment.staging);
      expect(AppConfig.resolveEnvironment('stg'), Environment.staging);
      expect(AppConfig.resolveEnvironment('prod'), Environment.production);
      expect(AppConfig.resolveEnvironment('production'), Environment.production);
      expect(
        AppConfig.resolveEnvironment('', fallback: Environment.staging),
        Environment.staging,
      );
      expect(AppConfig.devServerUrl, 'https://dev.pmii-marketing.com');
      expect(AppConfig.stagingServerUrl, 'https://staging.pmii-marketing.com');
      expect(AppConfig.prodServerUrl, 'https://hris.pmii-marketing.com');
    });
  });
}

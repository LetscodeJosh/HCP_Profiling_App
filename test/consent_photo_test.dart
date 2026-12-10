import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hcp_profiling/models/hcp.dart';
import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/models/submission.dart';
import 'package:hcp_profiling/screens/hcp_wizard_screen.dart';
import 'package:hcp_profiling/screens/submission_history_screen.dart';
import 'package:hcp_profiling/services/api_service.dart';
import 'package:hcp_profiling/services/db_helper.dart';
import 'package:hcp_profiling/services/geotag_service.dart';

/// Valid 1x1 transparent PNG so Flutter's image codec decodes it cleanly in widget tests.
final Uint8List _validPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);
final String _validPngDataUri = 'data:image/png;base64,${base64Encode(_validPngBytes)}';

class _CapturedSubmissionCall {
  final HcpProfileSubmission submission;
  final Uint8List? consentPhotoBytes;
  final Uint8List? doctorPhotoBytes;

  _CapturedSubmissionCall({
    required this.submission,
    required this.consentPhotoBytes,
    required this.doctorPhotoBytes,
  });
}

class _ConsentPhotoTestApiService extends ApiService {
  final List<_CapturedSubmissionCall> submitCalls = [];
  List<HcpProfileSubmission> mockSubmissions;

  _ConsentPhotoTestApiService({List<HcpProfileSubmission>? mockSubmissions})
      : mockSubmissions = mockSubmissions ?? [],
        super.forTest();

  @override
  Future<List<Hcp>> fetchDoctors({bool forceRefresh = false}) async => const [];

  @override
  Future<List<Institution>> fetchInstitutions() async => [
        Institution(
          name: 'INST-DENT-001',
          institutionName: 'Smile Care Dental Clinic',
          cityMunicipality: 'CITY-001',
          provinceName: 'PROV-001',
          regionName: 'REG-001',
          institutionType: 'Clinic',
          serviceCapability: 'Dental Clinic',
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
  Future<ResolvedTerritory> resolveUserTerritory({
    String? userEmail,
    String? userName,
    String? program,
    String? currentTerritory,
    String? currentSalesPerson,
  }) async =>
      const ResolvedTerritory(
        territoryCode: 'DENT-01',
        territoryName: 'Metro Manila Dental',
        territoryManager: 'Test Rep',
      );

  @override
  bool canCurrentUserAccessSubmission(HcpProfileSubmission submission) => true;

  @override
  Future<List<HcpProfileSubmission>> fetchSubmissions() async => mockSubmissions;

  @override
  Future<HcpProfileSubmission> fetchSubmissionDetail(String name) async {
    return mockSubmissions.firstWhere(
      (s) => s.name == name,
      orElse: () => HcpProfileSubmission(name: name, hcpName: 'HCP-001'),
    );
  }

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
    submitCalls.add(
      _CapturedSubmissionCall(
        submission: submission,
        consentPhotoBytes: consentPhotoBytes,
        doctorPhotoBytes: doctorPhotoBytes,
      ),
    );
    return (
      submission: submission.copyWith(
        name: 'HCP-PROF-2026-TEST',
        consentPhoto: consentPhotoBytes != null && consentPhotoBytes.isNotEmpty
            ? '/files/consent_uploaded_test.jpg'
            : submission.consentPhoto,
      ),
      queuedOffline: false,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    GeotagService.lastKnownOverrideForTesting = ({required bool isOffline}) async => null;
    GeotagService.captureOverrideForTesting = ({required bool isOffline}) async => null;
  });

  tearDown(() {
    GeotagService.lastKnownOverrideForTesting = null;
    GeotagService.captureOverrideForTesting = null;
  });

  group('Frappe v15 upload_file payload & URL normalization', () {
    test('buildUploadFileFields omits doctype & fieldname when docname is absent (prevents HTTP 417)', () {
      final fields = ApiService.buildUploadFileFields(
        doctype: 'HCP Profile Submission',
        docname: null,
        fieldname: 'consent_photo',
        isPrivate: false,
      );

      expect(fields, {'is_private': '0'});
      expect(fields.containsKey('doctype'), isFalse);
      expect(fields.containsKey('docname'), isFalse);
      expect(fields.containsKey('fieldname'), isFalse);
      expect(fields.containsKey('attached_to_field'), isFalse);
    });

    test('buildUploadFileFields includes doctype, docname, and fieldname when both doctype & docname exist', () {
      final fields = ApiService.buildUploadFileFields(
        doctype: 'HCP Profile Submission',
        docname: 'HCP-PROF-2026-00010',
        fieldname: 'consent_photo',
        isPrivate: false,
      );

      expect(fields, {
        'is_private': '0',
        'doctype': 'HCP Profile Submission',
        'docname': 'HCP-PROF-2026-00010',
        'fieldname': 'consent_photo',
      });
      expect(fields.containsKey('attached_to_field'), isFalse);
    });

    test('formatFileUrl normalizes relative, private, bare, spaced, data, and local-file paths', () {
      final api = ApiService.forTest();
      addTearDown(api.dispose);
      final base = api.baseUrl;

      expect(
        api.formatFileUrl('/files/consent_123.jpg'),
        '$base/files/consent_123.jpg',
      );
      expect(
        api.formatFileUrl('/private/files/consent photo.jpg'),
        '$base/private/files/consent%20photo.jpg',
      );
      expect(
        api.formatFileUrl('files/consent_123.jpg'),
        '$base/files/consent_123.jpg',
      );
      expect(
        api.formatFileUrl('consent_bare.jpg'),
        '$base/files/consent_bare.jpg',
      );
      expect(
        api.formatFileUrl('https://cdn.example.com/my consent.jpg'),
        'https://cdn.example.com/my%20consent.jpg',
      );
      expect(api.formatFileUrl(_validPngDataUri), _validPngDataUri);
      expect(api.formatFileUrl('local-file:///tmp/c.jpg'), 'local-file:///tmp/c.jpg');
    });

    test('mediaAuthHeaders includes session Cookie and image Accept without JSON Content-Type', () {
      final api = ApiService.forTest();
      addTearDown(api.dispose);
      api.setSessionForTesting(sessionCookie: 'sid=test-session-123', csrfToken: 'csrf-abc');

      final headers = api.mediaAuthHeaders;
      expect(headers['Cookie'], 'sid=test-session-123');
      expect(headers['Accept'], 'image/*, */*');
      expect(headers.containsKey('Content-Type'), isFalse);
    });
  });

  group('Offline queue & online upload failure protection', () {
    test('offline submission exposes local-file:// consentPhoto for viewing and uploads real URL on sync', () async {
      final api = ApiService.forTest();
      addTearDown(api.dispose);
      final memOffline = InMemoryOfflineSyncStore();
      api.setOfflineStoreForTesting(memOffline);
      api.setSessionForTesting(sessionCookie: 'sid=test-sync-session', csrfToken: 'csrf-sync');
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'dental.medrep@pmii-marketing.com',
        designation: 'Medical Representative',
        branch: 'iNova-Dental',
      );
      api.setOfflineModeForTesting(true);

      final submission = HcpProfileSubmission(
        hcpName: '',
        firstName: 'Elena',
        lastName: 'Cruz',
        profileAction: 'New HCP',
        consentPrivacyUnderstood: true,
        accountOrProgram: 'iNova-Dental',
      );

      final offlineResult = await api.submitProfileOfflineAware(
        submission: submission,
        isExistingDoctor: false,
        isResubmission: false,
        consentPhotoBytes: _validPngBytes,
      );

      expect(offlineResult.queuedOffline, isTrue);
      expect(api.pendingOfflineSubmissions, hasLength(1));
      final queuedDisplay = api.pendingOfflineSubmissions.first;
      expect(queuedDisplay.consentPhoto, isNotNull);
      expect(queuedDisplay.consentPhoto!.startsWith('local-file://'), isTrue);

      // Verify bytes can be read directly for in-app preview before sync
      final previewBytes = await api.readLocalMediaFile(queuedDisplay.consentPhoto!);
      expect(previewBytes, _validPngBytes);

      // Reconnect and sync: local-file:// must be replaced with uploaded /files/... URL
      api.setOfflineModeForTesting(false);
      api.ensureSessionOverrideForTesting = () async => true;
      int uploadCalls = 0;
      api.uploadFileOverrideForTesting = (bytes, filename, doctype) async {
        uploadCalls++;
        expect(bytes, _validPngBytes);
        return '/files/consent_synced_001.jpg';
      };

      HcpProfileSubmission? syncedPayload;
      api.syncSubmissionExecutorForTesting = (sub, isResub, action) async {
        syncedPayload = sub;
        return sub.copyWith(name: 'HCP-PROF-2026-SYNCED');
      };

      final syncRes = await api.syncOfflineQueue(manual: true);
      expect(syncRes.syncedCount, 1);
      expect(uploadCalls, 1);
      expect(syncedPayload, isNotNull);
      expect(syncedPayload!.consentPhoto, '/files/consent_synced_001.jpg');
      expect(syncedPayload!.consentPhoto!.startsWith('local-file://'), isFalse);
    });

    test('online submitProfileOfflineAware aborts instead of silently dropping consentPhoto when upload fails', () async {
      final api = ApiService.forTest();
      addTearDown(api.dispose);
      api.loggedInEmail = 'dental.medrep@pmii-marketing.com';
      api.setOfflineModeForTesting(false);
      api.uploadFileOverrideForTesting = (bytes, filename, doctype) async => null;

      final submission = HcpProfileSubmission(
        hcpName: '',
        firstName: 'Elena',
        lastName: 'Cruz',
        profileAction: 'New HCP',
        consentPrivacyUnderstood: true,
      );

      await expectLater(
        () => api.submitProfileOfflineAware(
          submission: submission,
          isExistingDoctor: false,
          isResubmission: false,
          consentPhotoBytes: _validPngBytes,
        ),
        throwsA(
          predicate<Object>(
            (e) => e.toString().contains('Failed to upload consent photo'),
          ),
        ),
      );
    });
  });

  group('Local Draft -> Resume -> View & Submit preserves consent_photo', () {
    testWidgets('reopening local draft on Review hydrates consent photo, shows preview, and submits bytes', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _ConsentPhotoTestApiService();
      addTearDown(api.dispose);
      final memDraftStore = InMemorySubmissionDraftStore();
      api.setSubmissionDraftStoreForTesting(memDraftStore);
      api.setOfflineStoreForTesting(InMemoryOfflineSyncStore());
      api.setOfflineModeForTesting(true);
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'dental.medrep@pmii-marketing.com',
        designation: 'Medical Representative',
        branch: 'iNova-Dental',
      );
      api.setProgram('iNova-Dental');

      // Save a local draft containing ONLY consentPhotoBytes (no signature) at Step 4 (Review, index 3)
      final savedDraft = await api.saveLocalSubmissionDraft(
        submission: HcpProfileSubmission(
          hcpName: '',
          firstName: 'Maria',
          lastName: 'Santos',
          profileAction: 'New HCP',
          hcpType: 'HCP-TYPE-01',
          hcpPractice: 'Dispensing',
          consentPrivacyUnderstood: true,
          accountOrProgram: 'iNova-Dental',
          specialties: [
            SubmissionSpecialty(
              preferred: true,
              hcpSpecialty: 'SPEC-00115',
              specialtyName: 'General Dentistry',
            ),
          ],
          workplaces: [
            SubmissionWorkplace(
              preferred: true,
              hcpWorkplace: 'INST-DENT-001',
              workplaceName: 'Smile Care Dental Clinic',
              cityMunicipality: 'CITY-001',
              provinceName: 'PROV-001',
              regionName: 'REG-001',
            ),
          ],
          contacts: [
            SubmissionContact(
              preferred: true,
              contactNumber: '09171234567',
            ),
          ],
        ),
        lastStep: 3,
        isNewDoctor: true,
        program: 'iNova-Dental',
        consentPhotoBytes: _validPngBytes,
      );

      expect(savedDraft.consentPhotoPath, isNotNull);

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: MaterialApp(
            home: HcpWizardScreen(localDraft: savedDraft),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Review tab should immediately display the Consent Photo attachment & preview cue
      expect(find.text('Consent Photo'), findsOneWidget);
      expect(find.text('Attached (Tap preview below to inspect)'), findsOneWidget);
      expect(find.text('Tap to view full photo'), findsOneWidget);

      // Tap preview on Review tab -> full preview dialog opens directly
      await tester.ensureVisible(find.text('Tap to view full photo'));
      await tester.tap(find.text('Tap to view full photo'));
      await tester.pumpAndSettle();
      expect(find.text('Consent Photo Preview'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      // Submit directly from Review tab and assert consentPhotoBytes were forwarded intact
      final submitBtn = find.byKey(const Key('wizard_review_submit_approval_button'));
      expect(submitBtn, findsOneWidget);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      expect(api.submitCalls, hasLength(1));
      expect(api.submitCalls.first.consentPhotoBytes, isNotNull);
      expect(api.submitCalls.first.consentPhotoBytes, _validPngBytes);
    });
  });

  group('Direct in-app viewing in SubmissionHistoryScreen', () {
    testWidgets('displays consent_photo thumbnail and opens zoomable full-screen preview on tap', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final submissionWithPhoto = HcpProfileSubmission(
        name: 'HCP-PROF-2026-00099',
        hcpName: 'HCP-00099',
        hcpFullName: 'Dr. Carlo Mendoza',
        firstName: 'Carlo',
        lastName: 'Mendoza',
        profileAction: 'New HCP',
        workflowState: 'Pending Approval',
        status: 'Pending Approval',
        consentPrivacyUnderstood: true,
        consentPhoto: _validPngDataUri,
        accountOrProgram: 'iNova-Dental',
        submissionDate: '2026-12-10 15:00:00',
      );

      final api = _ConsentPhotoTestApiService(mockSubmissions: [submissionWithPhoto]);
      addTearDown(api.dispose);
      api.setOfflineStoreForTesting(InMemoryOfflineSyncStore());
      api.setSubmissionDraftStoreForTesting(InMemorySubmissionDraftStore());
      api.setOfflineModeForTesting(true);
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'dental.medrep@pmii-marketing.com',
        designation: 'Medical Representative',
        branch: 'iNova-Dental',
      );
      api.setProgram('iNova-Dental');

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: SubmissionHistoryScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open the submission card detail sheet
      expect(find.textContaining('Carlo Mendoza'), findsWidgets);
      await tester.tap(find.textContaining('Carlo Mendoza').first);
      await tester.pumpAndSettle();

      // Step 1 view should show Group Consent Photo with View Full & Tap to view
      await tester.ensureVisible(find.text('Group Consent Photo'));
      expect(find.text('Group Consent Photo'), findsOneWidget);
      expect(find.text('View Full'), findsOneWidget);
      expect(find.text('Tap to view'), findsOneWidget);

      // Tap View Full -> full-screen zoomable preview dialog opens with InteractiveViewer
      await tester.tap(find.text('View Full'));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.text('Close'), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
    });
  });
}

import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hcp_profiling/app_config.dart';
import 'package:hcp_profiling/constants/dental_privacy_consent.dart';
import 'package:hcp_profiling/models/hcp.dart';
import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/models/submission.dart';
import 'package:hcp_profiling/screens/components/smooth_signature_pad.dart';
import 'package:hcp_profiling/screens/hcp_wizard_screen.dart';
import 'package:hcp_profiling/screens/submission_history_screen.dart';
import 'package:hcp_profiling/services/api_service.dart';
import 'package:hcp_profiling/services/geotag_service.dart';

class _CapturedSubmissionCall {
  final HcpProfileSubmission submission;
  final bool isExistingDoctor;
  final bool isResubmission;
  final String? existingSubmissionName;
  final String? resubAction;
  final Hcp? existingDoctorUpdate;
  final bool saveAsDraft;

  _CapturedSubmissionCall({
    required this.submission,
    required this.isExistingDoctor,
    required this.isResubmission,
    this.existingSubmissionName,
    this.resubAction,
    this.existingDoctorUpdate,
    required this.saveAsDraft,
  });
}

class _DraftTestApiService extends ApiService {
  final List<_CapturedSubmissionCall> capturedCalls = [];
  List<HcpProfileSubmission> mockSubmissions;
  List<Hcp> mockDoctors;
  List<Institution> mockInstitutions;
  List<Specialization> mockSpecializations;
  List<HcpType> mockTypes;

  _DraftTestApiService({
    List<HcpProfileSubmission>? mockSubmissions,
    List<Hcp>? mockDoctors,
    List<Institution>? mockInstitutions,
    List<Specialization>? mockSpecializations,
    List<HcpType>? mockTypes,
  })  : mockSubmissions = mockSubmissions ?? [],
        mockDoctors = mockDoctors ?? [],
        mockInstitutions = mockInstitutions ??
            [
              Institution(
                name: 'INST-DENT-001',
                institutionName: 'SmileCare Dental Clinic',
                institutionType: 'Dental Clinic',
                cityMunicipality: 'CITY-001',
                provinceName: 'PROV-001',
                regionName: 'REG-001',
              ),
            ],
        mockSpecializations = mockSpecializations ??
            [
              Specialization(
                name: 'SPEC-00115',
                specialty: 'Dental Medicine',
                specialtyGroup: 'Dental Medicine',
                isGroup: true,
              ),
            ],
        mockTypes = mockTypes ??
            [
              HcpType(name: 'HCP-TYPE-01', typeName: 'Dentist'),
            ];

  @override
  Future<List<Hcp>> fetchDoctors({bool forceRefresh = false}) async => mockDoctors;

  @override
  Future<List<Institution>> fetchInstitutions() async => mockInstitutions;

  @override
  Future<List<Specialization>> fetchSpecializations() async => mockSpecializations;

  @override
  Future<List<HcpType>> fetchHcpTypes() async => mockTypes;

  @override
  Future<List<String>> fetchHcpPracticeOptions({String? doctype}) async =>
      const ['Dispensing', 'Prescribing', 'Both', 'Pending', 'Not Applicable'];

  @override
  Future<List<HcpSurveyTemplate>> fetchSurveyTemplates() async => const [];

  @override
  Future<List<String>> fetchPrograms() async => const ['INova Dental'];

  @override
  Future<List<TerritoryInfo>> fetchTerritoryInfos({bool forceRefresh = false}) async => const [];

  @override
  Future<List<Map<String, dynamic>>> fetchSalesPersons({bool forceRefresh = false}) async => const [];

  @override
  bool canCurrentUserAccessSubmission(HcpProfileSubmission submission) => true;

  @override
  Future<List<HcpProfileSubmission>> fetchSubmissions() async => mockSubmissions;

  @override
  Future<HcpProfileSubmission> fetchSubmissionDetail(String name) async {
    return mockSubmissions.firstWhere(
      (s) => s.name == name,
      orElse: () => mockSubmissions.first,
    );
  }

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
        territoryName: 'Dental Territory 01',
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
    bool saveAsDraft = false,
  }) async {
    capturedCalls.add(
      _CapturedSubmissionCall(
        submission: submission,
        isExistingDoctor: isExistingDoctor,
        isResubmission: isResubmission,
        existingSubmissionName: existingSubmissionName,
        resubAction: resubAction,
        existingDoctorUpdate: existingDoctorUpdate,
        saveAsDraft: saveAsDraft,
      ),
    );
    final saved = submission.copyWith(
      name: existingSubmissionName ?? submission.name ?? 'SUB-DRAFT-NEW',
      workflowState: saveAsDraft ? 'Draft' : submission.workflowState,
      status: saveAsDraft ? 'Draft' : submission.status,
      applicationStatus: saveAsDraft ? 'Not Applied' : submission.applicationStatus,
    );
    return (
      submission: saved,
      queuedOffline: false,
    );
  }
}

HcpProfileSubmission _sampleDraftSubmission({
  String name = 'SUB-DRAFT-001',
  String profileAction = 'New HCP',
  String hcpName = '',
  String workflowState = 'Draft',
  String submissionDate = '2026-12-01 09:00:00',
}) {
  return HcpProfileSubmission(
    name: name,
    hcpName: hcpName,
    hcpFullName: 'Maria Clara Santos',
    firstName: 'Maria',
    middleName: 'Clara',
    lastName: 'Santos',
    prcNumber: '0045678',
    profileAction: profileAction,
    hcpType: 'HCP-TYPE-01',
    hcpPractice: 'Pending',
    consentPrivacyUnderstood: true,
    optInPerson: true,
    optEmail: true,
    optTelephone: false,
    optSms: false,
    optNoThanks: false,
    consentSignature: 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
    specialties: [
      SubmissionSpecialty(
        preferred: true,
        hcpSpecialty: 'SPEC-00115',
        specialtyName: 'Dental Medicine',
      ),
    ],
    workplaces: [
      SubmissionWorkplace(
        preferred: true,
        hcpWorkplace: 'INST-DENT-001',
        workplaceName: 'SmileCare Dental Clinic',
        cityMunicipality: 'CITY-001',
        provinceName: 'PROV-001',
        regionName: 'REG-001',
      ),
    ],
    contacts: [
      SubmissionContact(
        preferred: true,
        contactNumber: '09171234567',
        emailAddress: 'maria.santos@dental.ph',
      ),
    ],
    accountOrProgram: 'INova Dental',
    territory: 'DENT-01',
    salesPerson: 'Dental Rep',
    userId: 'dental.rep@profinsights.biz',
    medrepEmail: 'dental.rep@profinsights.biz',
    submissionDate: submissionDate,
    workflowState: workflowState,
    status: workflowState,
    applicationStatus: workflowState == 'Processed' ? 'Applied' : 'Not Applied',
    docstatus: workflowState == 'Approved' ? 1 : 0,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SmoothSignaturePad — Usability, Smoothing & Gesture Retention', () {
    test('splitSignatureStrokes and undoLastSignatureStroke isolate and undo strokes cleanly', () {
      const points = <Offset>[
        Offset(10, 10),
        Offset(20, 15),
        Offset(30, 18),
        Offset.infinite,
        Offset(50, 20),
        Offset(60, 30),
        Offset.infinite,
      ];

      final strokes = splitSignatureStrokes(points);
      expect(strokes.length, 2);
      expect(strokes[0].length, 3);
      expect(strokes[1].length, 2);

      final notifier = ValueNotifier<List<Offset>>(List<Offset>.from(points));
      undoLastSignatureStroke(notifier);
      final strokesAfter1 = splitSignatureStrokes(notifier.value);
      expect(strokesAfter1.length, 1);
      expect(strokesAfter1.first, [
        const Offset(10, 10),
        const Offset(20, 15),
        const Offset(30, 18),
      ]);

      undoLastSignatureStroke(notifier);
      expect(notifier.value, isEmpty);
      undoLastSignatureStroke(notifier);
      expect(notifier.value, isEmpty);
      notifier.dispose();
    });

    test('buildSmoothBezierPath and renderSmoothSignatureToPngDataUri produce valid smooth PNGs', () async {
      expect(await renderSmoothSignatureToPngDataUri(const []), isEmpty);

      final singleDotUri = await renderSmoothSignatureToPngDataUri(const [Offset(40, 40)]);
      expect(singleDotUri, startsWith('data:image/png;base64,'));

      final smoothPath = buildSmoothBezierPath(const [
        Offset(10, 50),
        Offset(35, 25),
        Offset(70, 65),
        Offset(110, 30),
      ]);
      expect(smoothPath.getBounds().isEmpty, isFalse);

      const curvePoints = <Offset>[
        Offset(10, 50),
        Offset(35, 25),
        Offset(70, 65),
        Offset(110, 30),
        Offset.infinite,
        Offset(130, 45),
        Offset(170, 55),
        Offset.infinite,
      ];
      final dataUri = await renderSmoothSignatureToPngDataUri(curvePoints);
      expect(dataUri, startsWith('data:image/png;base64,'));
      final rawBytes = base64Decode(dataUri.substring('data:image/png;base64,'.length));
      // PNG magic bytes: 89 50 4E 47
      expect(rawBytes.length, greaterThan(100));
      expect(rawBytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
    });

    testWidgets(
      'SmoothSignaturePad inside SingleChildScrollView captures vertical strokes continuously without scroll theft',
      (tester) async {
        final pointsNotifier = ValueNotifier<List<Offset>>([]);
        final scrollController = ScrollController();
        final signingEvents = <bool>[];
        bool isSigning = false;

        addTearDown(() {
          pointsNotifier.dispose();
          scrollController.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) {
                  return SingleChildScrollView(
                    controller: scrollController,
                    physics: isSigning
                        ? const NeverScrollableScrollPhysics()
                        : const AlwaysScrollableScrollPhysics(),
                    child: Column(
                      children: [
                        const SizedBox(height: 120),
                        SizedBox(
                          width: 340,
                          height: 180,
                          child: SmoothSignaturePad(
                            key: const Key('test_smooth_pad'),
                            pointsNotifier: pointsNotifier,
                            onSigningChanged: (active) {
                              signingEvents.add(active);
                              setState(() => isSigning = active);
                            },
                          ),
                        ),
                        const SizedBox(height: 900),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        );

        final padFinder = find.byKey(const Key('test_smooth_pad'));
        final topLeft = tester.getTopLeft(padFinder);

        // Perform a tall vertical + diagonal signature drag that previously triggered parent scrolling
        final gesture = await tester.startGesture(topLeft + const Offset(40, 20));
        await tester.pump();
        for (int i = 1; i <= 10; i++) {
          await gesture.moveTo(topLeft + Offset(40 + i * 18.0, 20 + i * 12.0));
          await tester.pump();
        }
        await gesture.up();
        await tester.pump();

        expect(scrollController.offset, 0.0);
        expect(signingEvents.first, isTrue);
        expect(signingEvents.last, isFalse);
        final strokes = splitSignatureStrokes(pointsNotifier.value);
        expect(strokes.length, 1);
        expect(strokes.first.length, greaterThanOrEqualTo(6));
      },
    );
  });

  group('HCP Profile Submission — Save as Draft & Direct Full-Form Editing', () {
    testWidgets(
      'Review tab shows Save button spaced beside Submit for Approval and saves New HCP cleanly as Draft',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final previousVariant = AppConfig.variant;
        AppConfig.variant = AppVariant.dental;
        GeotagService.lastKnownOverrideForTesting = ({required bool isOffline}) async => null;
        GeotagService.captureOverrideForTesting = ({required bool isOffline}) async => null;
        addTearDown(() {
          AppConfig.variant = previousVariant;
          GeotagService.lastKnownOverrideForTesting = null;
          GeotagService.captureOverrideForTesting = null;
        });

        tester.view.physicalSize = const Size(1200, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final api = _DraftTestApiService();
        api.setOfflineModeForTesting(true);
        api.applyPositionForTesting(
          roleProfile: 'Employee + Sales User',
          roleNames: ['Sales User'],
          email: 'dental.rep@profinsights.biz',
          designation: 'Medical Representative',
          branch: 'INova Dental',
        );

        final draftToCreate = _sampleDraftSubmission(
          name: 'SUB-DRAFT-001',
          profileAction: 'New HCP',
          hcpName: '',
          submissionDate: '2026-12-01 09:00:00',
        );

        await tester.pumpWidget(
          ChangeNotifierProvider<ApiService>.value(
            value: api,
            child: MaterialApp(
              home: HcpWizardScreen(
                existingSubmission: draftToCreate,
                isDraftEdit: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Draft Edit opens at Step 1 with Draft Mode banner, all 5 opt_* checkboxes visible, and saved signature preview
        expect(find.textContaining('Draft Mode (SUB-DRAFT-001)'), findsOneWidget);
        expect(find.textContaining('Saved signature on file'), findsOneWidget);
        Key promoKey(String channel) =>
            Key('dental_promo_${channel.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_')}');
        final keyInPerson = promoKey(DentalPrivacyConsentContent.channelInPerson);
        final keyEmail = promoKey(DentalPrivacyConsentContent.channelEmail);
        final keyTelephone = promoKey(DentalPrivacyConsentContent.channelTelephone);
        final keySms = promoKey(DentalPrivacyConsentContent.channelSms);
        const keyOptOut = Key('dental_promo_opt_out');
        expect(find.byKey(keyInPerson), findsOneWidget);
        expect(find.byKey(keyEmail), findsOneWidget);
        expect(find.byKey(keyTelephone), findsOneWidget);
        expect(find.byKey(keySms), findsOneWidget);
        expect(find.byKey(keyOptOut), findsOneWidget);

        // Toggle opt_telephone checkbox on Step 1
        final telBox = find.byKey(keyTelephone);
        await tester.ensureVisible(telBox);
        await tester.tap(telBox);
        await tester.pumpAndSettle();

        // Jump directly to Step 2 via step tab (unlocked in Draft Mode)
        await tester.tap(find.text('Step 2'));
        await tester.pumpAndSettle();
        expect(find.text('Maria'), findsOneWidget);
        expect(find.text('Santos'), findsOneWidget);

        // Jump directly to Review tab (unlocked in Draft Mode)
        await tester.tap(find.text('Review'));
        await tester.pumpAndSettle();

        final saveBtn = find.byKey(const Key('wizard_review_save_draft_button'));
        final submitApprovalBtn = find.byKey(const Key('wizard_review_submit_approval_button'));
        expect(saveBtn, findsOneWidget);
        expect(submitApprovalBtn, findsOneWidget);

        // Verify generous horizontal spacing between Save and Submit buttons (cannot accidentally tap wrong button)
        final saveRect = tester.getRect(saveBtn);
        final submitRect = tester.getRect(submitApprovalBtn);
        expect(submitRect.left - saveRect.right, greaterThanOrEqualTo(12.0));

        // Tap Save -> must save as Draft in-place with updated timestamp & updated opt_telephone checkbox
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        expect(api.capturedCalls.length, 1);
        final call = api.capturedCalls.first;
        expect(call.saveAsDraft, isTrue);
        expect(call.isResubmission, isFalse);
        expect(call.existingSubmissionName, 'SUB-DRAFT-001');
        expect(call.existingDoctorUpdate, isNull);
        expect(call.submission.workflowState, 'Draft');
        expect(call.submission.status, 'Draft');
        expect(call.submission.applicationStatus, 'Not Applied');
        expect(call.submission.docstatus, 0);
        expect(call.submission.optInPerson, isTrue);
        expect(call.submission.optEmail, isTrue);
        expect(call.submission.optTelephone, isTrue);
        expect(call.submission.optNoThanks, isFalse);
        // Timestamp accurately updated to current date/time (different from 2026-12-01 09:00:00)
        expect(call.submission.submissionDate, isNot('2026-12-01 09:00:00'));
        expect(
          RegExp(r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$').hasMatch(call.submission.submissionDate ?? ''),
          isTrue,
        );
        api.dispose();
      },
    );

    testWidgets(
      'Existing HCP Review tab preserves Submit for Processing beside Save button with zero disruption',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final previousVariant = AppConfig.variant;
        AppConfig.variant = AppVariant.dental;
        GeotagService.lastKnownOverrideForTesting = ({required bool isOffline}) async => null;
        GeotagService.captureOverrideForTesting = ({required bool isOffline}) async => null;
        addTearDown(() {
          AppConfig.variant = previousVariant;
          GeotagService.lastKnownOverrideForTesting = null;
          GeotagService.captureOverrideForTesting = null;
        });

        tester.view.physicalSize = const Size(1200, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final existingDoc = Hcp(
          name: 'HCP-DENT-100',
          firstName: 'Maria',
          middleName: 'Clara',
          lastName: 'Santos',
          prcNumber: '0045678',
          hcpType: 'HCP-TYPE-01',
          hcpPractice: 'Pending',
        );
        final api = _DraftTestApiService(mockDoctors: [existingDoc]);
        api.setOfflineModeForTesting(true);
        api.applyPositionForTesting(
          roleProfile: 'Employee + Sales User',
          roleNames: ['Sales User'],
          email: 'dental.rep@profinsights.biz',
          designation: 'Medical Representative',
          branch: 'INova Dental',
        );

        final existingDraft = _sampleDraftSubmission(
          name: 'SUB-DRAFT-EXIST',
          profileAction: 'Existing HCP',
          hcpName: 'HCP-DENT-100',
        );

        await tester.pumpWidget(
          ChangeNotifierProvider<ApiService>.value(
            value: api,
            child: MaterialApp(
              home: HcpWizardScreen(
                existingSubmission: existingDraft,
                isDraftEdit: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Review'));
        await tester.pumpAndSettle();

        final saveBtn = find.byKey(const Key('wizard_review_save_draft_button'));
        final submitProcBtn = find.byKey(const Key('wizard_review_submit_processing_button'));
        expect(saveBtn, findsOneWidget);
        expect(submitProcBtn, findsOneWidget);

        // Tap Submit for Processing -> existing approval/processing workflow remains 100% intact
        await tester.tap(submitProcBtn);
        await tester.pumpAndSettle();

        expect(api.capturedCalls.length, 1);
        final call = api.capturedCalls.first;
        expect(call.saveAsDraft, isFalse);
        expect(call.isExistingDoctor, isTrue);
        expect(call.isResubmission, isTrue);
        expect(call.resubAction, 'Submit for Processing');
        expect(call.existingSubmissionName, 'SUB-DRAFT-EXIST');
        expect(call.existingDoctorUpdate, isNotNull);
        expect(call.submission.workflowState, 'Processed');
        expect(call.submission.applicationStatus, 'Applied');
        api.dispose();
      },
    );

    testWidgets(
      'SubmissionHistoryScreen displays Edit Draft on Draft rows and Detail Sheet and launches full Draft editor',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final previousVariant = AppConfig.variant;
        AppConfig.variant = AppVariant.dental;
        GeotagService.lastKnownOverrideForTesting = ({required bool isOffline}) async => null;
        GeotagService.captureOverrideForTesting = ({required bool isOffline}) async => null;
        addTearDown(() {
          AppConfig.variant = previousVariant;
          GeotagService.lastKnownOverrideForTesting = null;
          GeotagService.captureOverrideForTesting = null;
        });

        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final draftSub = _sampleDraftSubmission(
          name: 'SUB-DRAFT-001',
          workflowState: 'Draft',
        );
        final processedSub = _sampleDraftSubmission(
          name: 'SUB-PROC-002',
          workflowState: 'Processed',
        );

        final api = _DraftTestApiService(
          mockSubmissions: [draftSub, processedSub],
        );
        api.setOfflineModeForTesting(true);
        api.applyPositionForTesting(
          roleProfile: 'Employee + Sales User',
          roleNames: ['Sales User'],
          email: 'dental.rep@profinsights.biz',
          designation: 'Medical Representative',
          branch: 'INova Dental',
        );
        api.setProgram('INova Dental');

        await tester.pumpWidget(
          ChangeNotifierProvider<ApiService>.value(
            value: api,
            child: const MaterialApp(
              home: SubmissionHistoryScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Draft row shows Edit button; Processed row does NOT
        final rowEditBtn = find.byKey(const Key('submission_row_edit_draft_SUB-DRAFT-001'));
        expect(rowEditBtn, findsOneWidget);
        expect(find.byKey(const Key('submission_row_edit_draft_SUB-PROC-002')), findsNothing);

        // Open Draft Detail Sheet by tapping row ID text
        await tester.tap(find.text('SUB-DRAFT-001'));
        await tester.pumpAndSettle();

        // Detail Sheet shows teal editable Draft banner (not locked banner) + Edit Draft button
        expect(
          find.text('Draft Submission — Tap "Edit Draft" below to edit Step 1 through Review anytime.'),
          findsOneWidget,
        );
        final detailEditBtn = find.byKey(const Key('submission_detail_edit_draft_button'));
        expect(detailEditBtn, findsOneWidget);

        // Tapping Edit Draft launches HcpWizardScreen in isDraftEdit mode with Step 1..Review unlocked
        await tester.tap(detailEditBtn);
        await tester.pumpAndSettle();

        expect(find.text('Edit Draft (SUB-DRAFT-001)'), findsOneWidget);
        expect(find.textContaining('Draft Mode (SUB-DRAFT-001)'), findsOneWidget);
        expect(find.byKey(const Key('wizard_smooth_signature_pad')), findsOneWidget);
        api.dispose();
      },
    );

    test('HcpProfileSubmission.fromJson falls back submissionDate to modified/creation when missing', () {
      final parsed = HcpProfileSubmission.fromJson({
        'name': 'SUB-DRAFT-TS',
        'hcp_name': '',
        'first_name': 'Ana',
        'last_name': 'Reyes',
        'workflow_state': 'Draft',
        'modified': '2026-12-09 14:25:33.123456',
      });
      expect(parsed.submissionDate, '2026-12-09 14:25:33.123456');
      expect(parsed.workflowState, 'Draft');
    });
  });
}

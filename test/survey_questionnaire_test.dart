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
import 'package:hcp_profiling/services/api_service.dart';
import 'package:hcp_profiling/services/data_sanitizer.dart';
import 'package:hcp_profiling/services/db_helper.dart';
import 'package:hcp_profiling/services/geotag_service.dart';

/// Exact ERPNext DEV payload snapshot for `HCP Survey Template` (`SVY-TMP-00001`).
Map<String, dynamic> _liveOralCareTemplateJson() => {
      'name': 'SVY-TMP-00001',
      'docstatus': 1,
      'template_name': 'PIMS Oral Care Survey 01',
      'is_active': 1,
      'account_or_program': 'Abbott Diabetes Care',
      'description': 'Oral care clinical profiling questionnaire',
      'doctype': 'HCP Survey Template',
      'questions': [
        {
          'name': 'HCP-SVY-QST-00001',
          'idx': 1,
          'survey_question': 'In a week, how many patients do you see with cavities and gum problems?',
          'answer_type': 'Single choice',
          'required': 1,
          'choices': '["Choice A", "Choice B", "Choice C"]',
          'sequence': 1,
          'doctype': 'HCP Survey Question',
        },
        {
          'name': 'HCP-SVY-QST-00002',
          'idx': 2,
          'survey_question': 'How many of these patients are recommended a mouthwash?',
          'answer_type': 'Text or number/s',
          'required': 1,
          'sequence': 2,
          'doctype': 'HCP Survey Question',
        },
        {
          'name': 'HCP-SVY-QST-00003',
          'idx': 3,
          'survey_question': 'Do you have any social media pages? Select all that apply:',
          'answer_type': 'Multiple choice',
          'required': 0,
          'choices': '[\r\n  "a. Facebook",\r\n  "b. Youtube",\r\n  "c. Instagram",\r\n  "d. Tiktok",\r\n  "e. Others"\r\n]',
          'sequence': 3,
          'doctype': 'HCP Survey Question',
        },
      ],
    };

class _SurveyWizardTestApiService extends ApiService {
  final List<HcpProfileSubmission> capturedSubmissions = [];
  List<HcpSurveyTemplate> mockTemplates;

  _SurveyWizardTestApiService({required this.mockTemplates});

  @override
  Future<List<Hcp>> fetchDoctors({bool forceRefresh = false}) async => [];

  @override
  Future<List<Institution>> fetchInstitutions() async => [
        Institution(
          name: 'INST-001',
          institutionName: 'Makati Medical Center',
          cityMunicipality: 'CITY-001',
          provinceName: 'PROV-001',
          regionName: 'REG-001',
          workflowState: 'Approved',
        ),
      ];

  @override
  Future<List<Specialization>> fetchSpecializations() async => [
        Specialization(
          name: 'SPEC-00115',
          specialty: 'Dental Medicine',
          specialtyGroup: 'Dental Medicine',
          isGroup: true,
        ),
      ];

  @override
  Future<List<HcpType>> fetchHcpTypes() async => [
        HcpType(name: 'HCP-TYPE-01', typeName: 'Consultant'),
      ];

  @override
  Future<List<HcpSurveyTemplate>> fetchSurveyTemplates() async => mockTemplates;

  @override
  Future<List<String>> fetchPrograms() async => ['Abbott Diabetes Care', 'CORPORATE INNOVATION GROUP'];

  @override
  Future<ResolvedTerritory> resolveUserTerritory({
    String? userEmail,
    String? userName,
    String? program,
    String? currentTerritory,
    String? currentSalesPerson,
  }) async {
    return const ResolvedTerritory(
      territoryCode: 'AD0101',
      territoryName: 'Manila Territory',
      territoryManager: 'Test Rep (AD0101)',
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
    capturedSubmissions.add(submission);
    return (
      submission: submission.copyWith(name: 'HCP-PROF-2026-00099'),
      queuedOffline: false,
    );
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    GeotagService.lastKnownOverrideForTesting = ({required bool isOffline}) async => null;
    GeotagService.captureOverrideForTesting = ({required bool isOffline}) async => null;
  });

  tearDown(() {
    GeotagService.lastKnownOverrideForTesting = null;
    GeotagService.captureOverrideForTesting = null;
  });

  group('ERPNext HCP Survey DocTypes & Relationships (Unit Tests)', () {
    test('HcpSurveyTemplate & HcpSurveyQuestion parse live ERPNext JSON schema 1:1', () {
      final tmpl = HcpSurveyTemplate.fromJson(_liveOralCareTemplateJson());

      expect(tmpl.name, 'SVY-TMP-00001');
      expect(tmpl.templateName, 'PIMS Oral Care Survey 01');
      expect(tmpl.isActive, isTrue);
      expect(tmpl.docstatus, 1);
      expect(tmpl.accountOrProgram, 'Abbott Diabetes Care');
      expect(tmpl.questions.length, 3);

      final q1 = tmpl.questions[0];
      expect(q1.name, 'HCP-SVY-QST-00001');
      expect(q1.questionId, 'HCP-SVY-QST-00001');
      expect(q1.surveyQuestion, contains('cavities and gum problems'));
      expect(q1.isSingleChoice, isTrue);
      expect(q1.required, isTrue);
      expect(q1.choices, ['Choice A', 'Choice B', 'Choice C']);

      final q2 = tmpl.questions[1];
      expect(q2.name, 'HCP-SVY-QST-00002');
      expect(q2.isTextOrNumber, isTrue);
      expect(q2.required, isTrue);
      expect(q2.choices, isEmpty);

      final q3 = tmpl.questions[2];
      expect(q3.name, 'HCP-SVY-QST-00003');
      expect(q3.isMultipleChoice, isTrue);
      expect(q3.required, isFalse);
      expect(q3.choices, ['a. Facebook', 'b. Youtube', 'c. Instagram', 'd. Tiktok', 'e. Others']);

      // Round-trip through cache JSON preserves all fields
      final roundTripped = HcpSurveyTemplate.fromJson(tmpl.toJson());
      expect(roundTripped.questions.map((q) => q.name).toList(), [
        'HCP-SVY-QST-00001',
        'HCP-SVY-QST-00002',
        'HCP-SVY-QST-00003',
      ]);
      expect(roundTripped.questions[2].choices, q3.choices);
    });

    test('HcpSurveyTemplate sorts questions by explicit sequence (1-based) falling back to idx', () {
      final tmpl = HcpSurveyTemplate.fromJson({
        'name': 'SVY-TMP-SEQ',
        'template_name': 'Ordered Survey',
        'is_active': 1,
        'questions': [
          {
            'name': 'HCP-SVY-QST-B',
            'idx': 1,
            'sequence': 2,
            'survey_question': 'Second Question',
            'answer_type': 'Text or number/s',
          },
          {
            'name': 'HCP-SVY-QST-A',
            'idx': 2,
            'sequence': 1,
            'survey_question': 'First Question',
            'answer_type': 'Text or number/s',
          },
        ],
      });

      expect(tmpl.questions.map((q) => q.name).toList(), ['HCP-SVY-QST-A', 'HCP-SVY-QST-B']);
    });

    test('HcpSurveyResponse & HcpSurveyAnswer match exact ERPNext fields and omit empty hcp for New HCP', () {
      final respNewHcp = HcpSurveyResponse(
        surveyTemplate: 'SVY-TMP-00001',
        hcp: '',
        hcpProfileSubmission: 'HCP-PROF-2026-00010',
        responseDate: '2026-12-09 15:00:00',
        accountOrProgram: 'Abbott Diabetes Care',
        surveyAnswers: [
          HcpSurveyAnswer(surveyQuestion: 'HCP-SVY-QST-00001', answer: 'Choice B'),
          HcpSurveyAnswer(
            surveyQuestion: 'HCP-SVY-QST-00003',
            answer: SubmissionAnswer.encodeMultipleChoice(['a. Facebook', 'c. Instagram']),
          ),
        ],
      );

      final json = respNewHcp.toJson();
      expect(json['doctype'], 'HCP Survey Response');
      expect(json.containsKey('hcp'), isFalse);
      expect(json['hcp_profile_submission'], 'HCP-PROF-2026-00010');
      expect(json['response_date'], '2026-12-09 15:00:00');
      expect(json['account_or_program'], 'Abbott Diabetes Care');
      expect(json['survey_template'], 'SVY-TMP-00001');
      expect(json['survey_answers'], [
        {
          'doctype': 'HCP Survey Answer',
          'survey_question': 'HCP-SVY-QST-00001',
          'answer': 'Choice B',
        },
        {
          'doctype': 'HCP Survey Answer',
          'survey_question': 'HCP-SVY-QST-00003',
          'answer': '["a. Facebook","c. Instagram"]',
        },
      ]);

      final parsed = HcpSurveyResponse.fromJson({...json, 'name': 'SVY-RSP-2026-00001'});
      expect(parsed.name, 'SVY-RSP-2026-00001');
      expect(parsed.hcpProfileSubmission, 'HCP-PROF-2026-00010');
      expect(parsed.surveyAnswers.length, 2);
      expect(parsed.surveyAnswers.first.surveyQuestion, 'HCP-SVY-QST-00001');
    });

    test('DataSanitizer preserves Survey IDs, Question text, and JSON multi-choice answers verbatim', () {
      final sub = HcpProfileSubmission(
        hcpName: 'HCP-0000002',
        firstName: 'Maria',
        lastName: 'Santos',
        surveyTemplate: 'SVY-TMP-00001',
        surveyTemplateTitle: 'PIMS Oral Care Survey 01',
        surveyResponse: 'SVY-RSP-2026-00001',
        answers: [
          SubmissionAnswer(
            surveyQuestion: 'HCP-SVY-QST-00001',
            questionText: 'In a week, how many patients do you see with cavities and gum problems?',
            answer: 'Choice A',
          ),
          SubmissionAnswer(
            surveyQuestion: 'HCP-SVY-QST-00003',
            questionText: 'Do you have any social media pages? Select all that apply:',
            answer: '["a. Facebook","c. Instagram"]',
          ),
          SubmissionAnswer(
            surveyQuestion: 'HCP-SVY-QST-00004',
            questionText: 'Optional Blank Question',
            answer: '[]',
          ),
        ],
      );

      final sanitized = DataSanitizer.sanitizePayload(sub.toJson());
      expect(sanitized['survey_template'], 'SVY-TMP-00001');
      expect(sanitized['survey_template_title'], 'PIMS Oral Care Survey 01');
      expect(sanitized['survey_response'], 'SVY-RSP-2026-00001');

      final answers = sanitized['answers'] as List;
      // Empty optional answer ("[]") is omitted so ERPNext REQD never throws
      expect(answers.length, 2);
      expect(answers[0]['survey_question'], 'HCP-SVY-QST-00001');
      expect(answers[0]['question_text'], 'In a week, how many patients do you see with cavities and gum problems?');
      expect(answers[1]['survey_question'], 'HCP-SVY-QST-00003');
      expect(answers[1]['answer'], '["a. Facebook","c. Instagram"]');
      expect(jsonDecode(answers[1]['answer'] as String), ['a. Facebook', 'c. Instagram']);
    });

    test('ApiService.createOrUpdateSurveyResponse builds exact bi-directional payload', () async {
      final api = ApiService();
      HcpSurveyResponse? captured;
      api.createOrUpdateSurveyResponseOverrideForTesting = (resp) async {
        captured = resp;
        return HcpSurveyResponse(
          name: 'SVY-RSP-2026-00042',
          surveyTemplate: resp.surveyTemplate,
          hcp: resp.hcp,
          hcpProfileSubmission: resp.hcpProfileSubmission,
          responseDate: resp.responseDate,
          accountOrProgram: resp.accountOrProgram,
          surveyAnswers: resp.surveyAnswers,
        );
      };

      final submission = HcpProfileSubmission(
        hcpName: 'HCP-0000002',
        accountOrProgram: 'Abbott Diabetes Care',
        surveyTemplate: 'SVY-TMP-00001',
        surveyTemplateTitle: 'PIMS Oral Care Survey 01',
        submissionDate: '2026-12-09T14:30:00.000',
        answers: [
          SubmissionAnswer(
            surveyQuestion: 'HCP-SVY-QST-00001',
            questionText: 'Q1',
            answer: 'Choice B',
          ),
          SubmissionAnswer(
            surveyQuestion: 'HCP-SVY-QST-00003',
            questionText: 'Q3',
            answer: '["a. Facebook","d. Tiktok"]',
          ),
        ],
      );

      final result = await api.createOrUpdateSurveyResponse(
        submission: submission,
        submissionName: 'HCP-PROF-2026-00055',
      );

      expect(result?.name, 'SVY-RSP-2026-00042');
      expect(captured, isNotNull);
      expect(captured!.hcp, 'HCP-0000002');
      expect(captured!.hcpProfileSubmission, 'HCP-PROF-2026-00055');
      expect(captured!.responseDate, '2026-12-09 14:30:00');
      expect(captured!.surveyTemplate, 'SVY-TMP-00001');
      expect(captured!.surveyAnswers.length, 2);
      expect(captured!.surveyAnswers[0].surveyQuestion, 'HCP-SVY-QST-00001');
      expect(captured!.surveyAnswers[1].answer, '["a. Facebook","d. Tiktok"]');
      api.dispose();
    });
  });

  group('Step 3 Survey Questionnaire Wizard UI & Local Draft Integration', () {
    testWidgets('renders all 3 ERPNext question types, validates required fields, saves/resumes draft, and submits canonical IDs', (tester) async {
      tester.view.physicalSize = const Size(1200, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final draftStore = InMemorySubmissionDraftStore();
      final template = HcpSurveyTemplate.fromJson(_liveOralCareTemplateJson());
      final api = _SurveyWizardTestApiService(mockTemplates: [template]);
      api.setSubmissionDraftStoreForTesting(draftStore);
      api.setProgram('Abbott Diabetes Care');

      // Seed a local draft already positioned at Step 3 with completed Step 1 & Step 2
      final seedSub = HcpProfileSubmission(
        hcpName: '',
        firstName: 'Elena',
        lastName: 'Reyes',
        consentPrivacyUnderstood: true,
        consentSignature: 'data:image/png;base64,iVBORw0KGgo=',
        hcpType: 'HCP-TYPE-01',
        hcpPractice: 'Dispensing',
        accountOrProgram: 'Abbott Diabetes Care',
        specialties: [
          SubmissionSpecialty(preferred: true, hcpSpecialty: 'SPEC-00115', specialtyName: 'Dental Medicine'),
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
        contacts: [
          SubmissionContact(preferred: true, contactNumber: '09171234567', emailAddress: 'elena@example.com'),
        ],
        profileAction: 'New HCP',
        workflowState: 'Draft',
      );

      final seededDraft = await api.saveLocalSubmissionDraft(
        submission: seedSub,
        lastStep: 2, // Start directly on Step 3
        isNewDoctor: true,
        program: 'Abbott Diabetes Care',
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: MaterialApp(
            home: HcpWizardScreen(localDraft: seededDraft),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify ERPNext Survey Template header & all 3 question cards rendered
      expect(find.text('PIMS Oral Care Survey 01'), findsOneWidget);
      expect(find.text('SVY-TMP-00001'), findsOneWidget);
      expect(find.byKey(const Key('survey_question_card_HCP-SVY-QST-00001')), findsOneWidget);
      expect(find.byKey(const Key('survey_question_card_HCP-SVY-QST-00002')), findsOneWidget);
      expect(find.byKey(const Key('survey_question_card_HCP-SVY-QST-00003')), findsOneWidget);

      // 1. Answer Single choice (Choice B)
      await tester.tap(find.byKey(const Key('survey_q_HCP-SVY-QST-00001_opt_1')));
      await tester.pumpAndSettle();

      // 2. Answer Text or number/s ("25")
      await tester.enterText(find.byKey(const ValueKey('SVY-TMP-00001_HCP-SVY-QST-00002')), '25');
      await tester.pumpAndSettle();

      // 3. Answer Multiple choice (a. Facebook & c. Instagram)
      await tester.tap(find.byKey(const Key('survey_q_HCP-SVY-QST-00003_chk_0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('survey_q_HCP-SVY-QST-00003_chk_2')));
      await tester.pumpAndSettle();

      // Save as Local Draft directly from Step 3 and verify exact ERPNext Question IDs & JSON array persisted
      await tester.tap(find.byKey(const Key('wizard_appbar_save_draft_button')));
      await tester.pumpAndSettle();

      final savedDrafts = await api.fetchLocalSubmissionDrafts();
      expect(savedDrafts.length, 1);
      final savedAnswers = savedDrafts.first.submission.answers;
      expect(savedDrafts.first.submission.surveyTemplate, 'SVY-TMP-00001');
      expect(savedAnswers.length, 3);
      expect(savedAnswers[0].surveyQuestion, 'HCP-SVY-QST-00001');
      expect(savedAnswers[0].answer, 'Choice B');
      expect(savedAnswers[1].surveyQuestion, 'HCP-SVY-QST-00002');
      expect(savedAnswers[1].answer, '25');
      expect(savedAnswers[2].surveyQuestion, 'HCP-SVY-QST-00003');
      expect(savedAnswers[2].answer, '["a. Facebook","c. Instagram"]');

      // Advance to Review tab and verify human-readable display (no raw JSON brackets)
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Survey & Detailing Assessment'), findsOneWidget);
      expect(find.textContaining('3 of 3 question(s) answered'), findsOneWidget);

      // Submit for Approval and verify payload sent to ApiService carries canonical ERPNext IDs
      await tester.tap(find.byKey(const Key('wizard_review_submit_approval_button')));
      await tester.pumpAndSettle();

      expect(api.capturedSubmissions.length, 1);
      final submitted = api.capturedSubmissions.first;
      expect(submitted.surveyTemplate, 'SVY-TMP-00001');
      expect(submitted.surveyTemplateTitle, 'PIMS Oral Care Survey 01');
      expect(submitted.answers.length, 3);
      expect(submitted.answers[0].surveyQuestion, 'HCP-SVY-QST-00001');
      expect(submitted.answers[2].answer, '["a. Facebook","c. Instagram"]');

      api.dispose();
    });

    testWidgets('blocks submission when required Step 3 survey question is unanswered and jumps to Step 3', (tester) async {
      tester.view.physicalSize = const Size(1200, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final draftStore = InMemorySubmissionDraftStore();
      final template = HcpSurveyTemplate.fromJson(_liveOralCareTemplateJson());
      final api = _SurveyWizardTestApiService(mockTemplates: [template]);
      api.setSubmissionDraftStoreForTesting(draftStore);
      api.setProgram('Abbott Diabetes Care');

      final seedSub = HcpProfileSubmission(
        hcpName: '',
        firstName: 'Carlos',
        lastName: 'Dizon',
        consentPrivacyUnderstood: true,
        consentSignature: 'data:image/png;base64,iVBORw0KGgo=',
        hcpType: 'HCP-TYPE-01',
        hcpPractice: 'Dispensing',
        accountOrProgram: 'Abbott Diabetes Care',
        specialties: [
          SubmissionSpecialty(preferred: true, hcpSpecialty: 'SPEC-00115', specialtyName: 'Dental Medicine'),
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
        profileAction: 'New HCP',
        workflowState: 'Draft',
      );

      final seededDraft = await api.saveLocalSubmissionDraft(
        submission: seedSub,
        lastStep: 3, // Start on Review with required Step 3 questions unanswered
        isNewDoctor: true,
        program: 'Abbott Diabetes Care',
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: MaterialApp(
            home: HcpWizardScreen(localDraft: seededDraft),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('wizard_review_submit_approval_button')));
      await tester.pumpAndSettle();

      // Submission must be blocked and wizard redirected to Step 3 with validation errors shown
      expect(api.capturedSubmissions, isEmpty);
      expect(find.text('This question is required.'), findsNWidgets(2));
      expect(find.textContaining('2 required survey question(s)'), findsOneWidget);

      api.dispose();
    });
  });
}

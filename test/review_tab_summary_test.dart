import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/models/submission.dart';
import 'package:hcp_profiling/screens/submission_history_screen.dart';
import 'package:hcp_profiling/services/api_service.dart';
import 'package:hcp_profiling/services/db_helper.dart';
import 'package:hcp_profiling/services/geotag_service.dart';

class _ReviewTabTestApiService extends ApiService {
  final List<HcpProfileSubmission> mockSubmissions;

  _ReviewTabTestApiService(this.mockSubmissions);

  @override
  Future<List<HcpProfileSubmission>> fetchSubmissions() async => mockSubmissions;

  @override
  Future<HcpProfileSubmission> fetchSubmissionDetail(String name) async {
    return mockSubmissions.firstWhere((s) => s.name == name, orElse: () => mockSubmissions.first);
  }

  @override
  Future<List<Institution>> fetchInstitutions() async => [
        Institution(
          name: 'INST-001',
          institutionName: 'Smile Dental Clinic',
          cityMunicipality: 'Makati City',
          provinceName: 'Metro Manila',
          regionName: 'NCR',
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
  Future<List<String>> fetchPrograms() async => const ['INV', 'Abbott Diabetes Care'];

  @override
  Future<List<TerritoryInfo>> fetchTerritoryInfos({bool forceRefresh = false}) async => const [];

  @override
  Future<List<Map<String, dynamic>>> fetchSalesPersons({bool forceRefresh = false}) async => const [];

  @override
  bool canCurrentUserAccessSubmission(HcpProfileSubmission submission) => true;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    GeotagService.lastKnownOverrideForTesting = ({required bool isOffline}) async => null;
    GeotagService.captureOverrideForTesting = ({required bool isOffline}) async => null;
    LocationResolver.registerHcpTypes([
      HcpType(name: 'HCP-TYPE-01', typeName: 'Consultant'),
    ]);
  });

  tearDown(() {
    GeotagService.lastKnownOverrideForTesting = null;
    GeotagService.captureOverrideForTesting = null;
  });

  group('SubmissionHistoryScreen Review Tab — Human-Readable Summary of Changes', () {
    testWidgets('renders human-readable Summary of Changes, Survey, and Audit Summary without raw Changes JSON', (tester) async {
      tester.view.physicalSize = const Size(1440, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final changesPayload = jsonEncode({
        'submission': 'HCP-PROF-2026-00012',
        'hcp': 'HCP-0000002',
        'changes': {
          'basic_information': [
            {
              'field': 'first_name',
              'label': 'First Name',
              'operation': 'modified',
              'old': null,
              'new': 'Josephina',
            },
            {
              'field': 'hcp_type',
              'label': 'HCP Type',
              'operation': 'modified',
              'old': null,
              'new': 'HCP-TYPE-01',
            },
          ],
          'specializations': {
            'added': [
              {'hcp_specialty': 'SPEC-00115', 'specialty_name': 'Dental Medicine'},
            ],
            'removed': [],
            'modified': [],
            'preferred': {
              'old': 'Internal Medicine',
              'new': {'hcp_specialty': 'SPEC-00115', 'specialty_name': 'Dental Medicine'},
            },
          },
          'workplaces': {
            'added': [
              {'hcp_workplace': 'INST-001', 'workplace_name': 'Smile Dental Clinic', 'province_title': 'Metro Manila'},
            ],
            'removed': [],
            'modified': [],
            'preferred': null,
          },
          'contact_information': {
            'added': [
              {'contact_number': '09171234567', 'email_address': 'doc@clinic.ph'},
            ],
            'removed': [],
            'modified': [],
            'preferred': null,
          },
        },
      });

      final submission = HcpProfileSubmission(
        name: 'HCP-PROF-2026-00012',
        hcpName: 'HCP-0000002',
        hcpFullName: 'Josephina Tan',
        firstName: 'Josephina',
        lastName: 'Tan',
        hcpType: 'HCP-TYPE-01',
        hcpPractice: 'Both',
        consentPrivacyUnderstood: true,
        accountOrProgram: 'INV',
        salesPerson: 'Maria Rep',
        profileAction: 'Existing HCP',
        workflowState: 'Processed',
        status: 'Processed',
        applicationStatus: 'Applied',
        submissionDate: '2026-12-09 15:30:00',
        specialties: [
          SubmissionSpecialty(preferred: true, hcpSpecialty: 'SPEC-00115', specialtyName: 'Dental Medicine'),
        ],
        workplaces: [
          SubmissionWorkplace(
            preferred: true,
            hcpWorkplace: 'INST-001',
            workplaceName: 'Smile Dental Clinic',
            cityMunicipality: 'Makati City',
            provinceName: 'Metro Manila',
          ),
        ],
        contacts: [
          SubmissionContact(preferred: true, contactNumber: '09171234567', emailAddress: 'doc@clinic.ph'),
        ],
        surveyTemplate: 'SVY-TMP-00003',
        surveyTemplateTitle: 'INova Dental Profiling Survey',
        answers: [
          SubmissionAnswer(
            surveyQuestion: 'HCP-SVY-QST-00008',
            questionText: 'Clinic schedule',
            answer: '["Monday – Friday (AM / PM)","Saturday (AM / PM)"]',
          ),
        ],
        changesJson: changesPayload,
      );

      final api = _ReviewTabTestApiService([submission]);
      api.setSubmissionDraftStoreForTesting(InMemorySubmissionDraftStore());
      api.setOfflineModeForTesting(true);
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'rep@profinsights.biz',
        designation: 'Medical Representative',
        branch: 'INV',
      );
      api.setProgram('INV');

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: SubmissionHistoryScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap submission card to open Detail Modal
      await tester.tap(find.textContaining('Josephina Tan').first);
      await tester.pumpAndSettle();

      // Switch to Review tab (case 4)
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();

      // Verify human-readable sections & resolved labels
      expect(find.text('Summary of Changes'), findsOneWidget);
      expect(find.text('Basic Information'), findsOneWidget);
      expect(find.text('From: [Empty]  →  To: Josephina'), findsOneWidget);
      expect(find.text('From: [Empty]  →  To: Consultant'), findsOneWidget);
      expect(find.text('Specializations'), findsWidgets);
      expect(find.text('Preferred Specialty'), findsOneWidget);
      expect(find.text('Workplaces'), findsWidgets);
      expect(find.textContaining('Smile Dental Clinic'), findsWidgets);
      expect(find.text('Contact Information'), findsOneWidget);
      expect(find.text('Survey & Detailing Assessment'), findsOneWidget);
      expect(find.text('INova Dental Profiling Survey'), findsOneWidget);
      expect(find.text('Submission & Audit Summary'), findsOneWidget);

      // Verify raw Changes JSON block is completely gone
      expect(find.text('Changes JSON'), findsNothing);
      expect(find.textContaining('"basic_information"'), findsNothing);
      expect(find.textContaining('"operation"'), findsNothing);

      api.dispose();
    });

    testWidgets('shows No Changes Recorded and Submission & Audit Summary with zero raw JSON when changes_json is empty', (tester) async {
      tester.view.physicalSize = const Size(1440, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final submission = HcpProfileSubmission(
        name: 'HCP-PROF-2026-00013',
        hcpName: 'HCP-0000003',
        hcpFullName: 'Pedro Cruz',
        firstName: 'Pedro',
        lastName: 'Cruz',
        consentPrivacyUnderstood: true,
        accountOrProgram: 'INV',
        profileAction: 'Existing HCP',
        workflowState: 'Processed',
        status: 'Processed',
        applicationStatus: 'Applied',
        changesJson: '{}',
      );

      final api = _ReviewTabTestApiService([submission]);
      api.setSubmissionDraftStoreForTesting(InMemorySubmissionDraftStore());
      api.setOfflineModeForTesting(true);
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: ['Sales User'],
        email: 'rep@profinsights.biz',
        designation: 'Medical Representative',
        branch: 'INV',
      );
      api.setProgram('INV');

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: SubmissionHistoryScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.textContaining('Pedro Cruz').first);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();

      expect(find.text('Summary of Changes'), findsOneWidget);
      expect(find.text('No Changes Recorded'), findsOneWidget);
      expect(find.text('Submission & Audit Summary'), findsOneWidget);
      expect(find.text('Changes JSON'), findsNothing);
      expect(find.text('{}'), findsNothing);

      api.dispose();
    });
  });
}

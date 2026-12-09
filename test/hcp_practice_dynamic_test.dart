import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:hcp_profiling/app_config.dart';
import 'package:hcp_profiling/models/hcp.dart';
import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/models/submission.dart';
import 'package:hcp_profiling/screens/hcp_wizard_screen.dart';
import 'package:hcp_profiling/services/api_service.dart';
import 'package:hcp_profiling/services/hcp_practice_resolver.dart';

class _MockDynamicPracticeApiService extends ApiService {
  final List<String> livePracticeOptions;
  final List<Hcp> mockDoctors;
  final List<HcpType> mockTypes;

  _MockDynamicPracticeApiService({
    required this.livePracticeOptions,
    this.mockDoctors = const [],
    this.mockTypes = const [],
  });

  @override
  Future<List<Hcp>> fetchDoctors() async => mockDoctors;

  @override
  Future<List<Institution>> fetchInstitutions() async => const [];

  @override
  Future<List<Specialization>> fetchSpecializations() async => [
        Specialization(
          name: 'SPEC-00025',
          specialty: 'General Dentistry',
          specialtyGroup: 'Dental Medicine',
          isGroup: true,
        ),
      ];

  @override
  Future<List<HcpType>> fetchHcpTypes() async => mockTypes;

  @override
  Future<List<String>> fetchHcpPracticeOptions({String? doctype}) async =>
      List<String>.from(livePracticeOptions);

  @override
  Future<List<HcpSurveyTemplate>> fetchSurveyTemplates() async => const [];

  @override
  Future<List<String>> fetchPrograms() async => const ['INova Dental'];

  @override
  Future<ResolvedTerritory> resolveUserTerritory({
    String? currentSalesPerson,
    String? currentTerritory,
    String? program,
    String? userEmail,
    String? userName,
  }) async {
    return const ResolvedTerritory(
      territoryCode: 'DENT-01',
      territoryName: 'Dental Territory',
      territoryManager: 'Manager',
    );
  }
}

void main() {
  group('HcpPracticeResolver dynamic ERPNext metadata tests', () {
    test('parseSelectOptions extracts newline-delimited ERPNext options preserving order and casing', () {
      const erpOptions = '\nDispensing\nPrescribing\nBoth\nPending\nNot Applicable\n';
      expect(
        HcpPracticeResolver.parseSelectOptions(erpOptions),
        ['Dispensing', 'Prescribing', 'Both', 'Pending', 'Not Applicable'],
      );
    });

    test('extractPracticeOptionsFromGetDoctype parses live Form Builder / Customize Form metadata', () {
      final response = {
        'docs': [
          {
            'name': 'HCP Profile Submission',
            'fields': [
              {'fieldname': 'first_name', 'fieldtype': 'Data'},
              {
                'fieldname': 'hcp_practice',
                'fieldtype': 'Select',
                'options': '\nDispensing\nPrescribing\nBoth\nPending\nNot Applicable\nClinic Only',
              },
            ],
          },
        ],
      };
      expect(
        HcpPracticeResolver.extractPracticeOptionsFromGetDoctype(
          response,
          doctype: 'HCP Profile Submission',
        ),
        ['Dispensing', 'Prescribing', 'Both', 'Pending', 'Not Applicable', 'Clinic Only'],
      );
    });

    test('extractPracticeOptionsFromDocTypeResource parses /api/resource/DocType fallback', () {
      final response = {
        'data': {
          'name': 'HCP',
          'fields': [
            {
              'fieldname': 'hcp_practice',
              'fieldtype': 'Select',
              'options': 'Dispensing\nPrescribing\nBoth\nPending\nNot Applicable',
            },
          ],
        },
      };
      expect(
        HcpPracticeResolver.extractPracticeOptionsFromDocTypeResource(response),
        ['Dispensing', 'Prescribing', 'Both', 'Pending', 'Not Applicable'],
      );
    });

    test('resolveValidPractice accepts Pending, Not Applicable, and any new ERPNext option without overwriting', () {
      const liveOptions = [
        'Dispensing',
        'Prescribing',
        'Both',
        'Pending',
        'Not Applicable',
      ];
      expect(
        HcpPracticeResolver.resolveValidPractice('Not Applicable', allowedOptions: liveOptions),
        'Not Applicable',
      );
      expect(
        HcpPracticeResolver.resolveValidPractice('not applicable', allowedOptions: liveOptions),
        'Not Applicable',
      );
      expect(
        HcpPracticeResolver.resolveValidPractice('Pending', allowedOptions: liveOptions),
        'Pending',
      );
      expect(
        HcpPracticeResolver.resolveValidPractice('Hospital Practice', allowedOptions: liveOptions),
        'Hospital Practice',
      );
      expect(
        HcpPracticeResolver.resolveValidPractice('', allowedOptions: liveOptions),
        'Dispensing',
      );
    });

    test('Hcp.fromJson preserves Not Applicable and Pending exact Select strings', () {
      final docNa = Hcp.fromJson({
        'name': 'HCP-D1',
        'first_name': 'Ana',
        'last_name': 'Dentist',
        'hcp_type': 'HCP-TYPE-01',
        'hcp_practice': 'Not Applicable',
      });
      expect(docNa.hcpPractice, 'Not Applicable');

      final docPending = Hcp.fromJson({
        'name': 'HCP-D2',
        'first_name': 'Ben',
        'last_name': 'Dentist',
        'hcp_type': 'HCP-TYPE-01',
        'hcp_practice': 'Pending',
      });
      expect(docPending.hcpPractice, 'Pending');
    });

    test('ensureOptionPresent prevents DropdownButton assertions on unexpected ERPNext values', () {
      final items = HcpPracticeResolver.ensureOptionPresent(
        const ['Dispensing', 'Prescribing', 'Both'],
        'Not Applicable',
      );
      expect(items, ['Dispensing', 'Prescribing', 'Both', 'Not Applicable']);
      expect(
        HcpPracticeResolver.matchDropdownValue(items, 'not applicable'),
        'Not Applicable',
      );
    });
  });

  group('HcpWizardScreen dynamic HCP Practice dropdown widget test', () {
    testWidgets('Step 2 renders dynamic ERPNext options (including Not Applicable & Pending) without crashing', (tester) async {
      final previousVariant = AppConfig.variant;
      addTearDown(() => AppConfig.variant = previousVariant);
      AppConfig.variant = AppVariant.dental;

      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final dentist = Hcp(
        name: 'HCP-DENT-100',
        firstName: 'Clara',
        lastName: 'Santos',
        hcpFullName: 'Clara Santos',
        hcpType: 'HCP-TYPE-01',
        hcpPractice: 'Not Applicable',
      );

      final existingSub = HcpProfileSubmission(
        name: 'SUB-DENT-100',
        hcpName: 'HCP-DENT-100',
        firstName: 'Clara',
        lastName: 'Santos',
        profileAction: 'Existing HCP',
        hcpType: 'HCP-TYPE-01',
        hcpPractice: 'Not Applicable',
      );

      final api = _MockDynamicPracticeApiService(
        livePracticeOptions: const [
          'Dispensing',
          'Prescribing',
          'Both',
          'Pending',
          'Not Applicable',
        ],
        mockDoctors: [dentist],
        mockTypes: [HcpType(name: 'HCP-TYPE-01', typeName: 'Consultant')],
      );
      api.applyPositionForTesting(
        email: 'medrep@test.local',
        roleProfile: 'MedRep',
        roleNames: const ['MedRep'],
      );
      api.selectedProgram = 'INova Dental';

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>(
          create: (_) => api,
          child: MaterialApp(
            home: HcpWizardScreen(
              isResubmission: true,
              existingSubmission: existingSub,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      // Step 2 Practice dropdown renders 'Not Applicable' without crashing
      final practiceDropdown = find.byKey(const Key('wizard_step2_hcp_practice'));
      expect(practiceDropdown, findsOneWidget);
      expect(find.text('Not Applicable'), findsOneWidget);

      // Open dropdown and verify live ERPNext options 'Pending' and 'Not Applicable' are present
      await tester.ensureVisible(practiceDropdown);
      await tester.tap(practiceDropdown);
      await tester.pumpAndSettle();
      expect(find.text('Pending'), findsWidgets);
      expect(find.text('Not Applicable'), findsWidgets);

      // Switch to 'Pending'
      await tester.tap(find.text('Pending').last);
      await tester.pumpAndSettle();
      expect(find.text('Pending'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}

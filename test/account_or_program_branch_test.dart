import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hcp_profiling/models/hcp.dart';
import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/models/submission.dart';
import 'package:hcp_profiling/screens/hcp_wizard_screen.dart';
import 'package:hcp_profiling/services/api_service.dart';
import 'package:hcp_profiling/services/db_helper.dart';
import 'package:hcp_profiling/services/offline_auth_crypto.dart';

class _ProgramTestApiService extends ApiService {
  _ProgramTestApiService({
    required this.stubPrograms,
    required this.stubTemplates,
  });

  final List<String> stubPrograms;
  final List<HcpSurveyTemplate> stubTemplates;

  @override
  Future<List<Hcp>> fetchDoctors() async => [];

  @override
  Future<List<Institution>> fetchInstitutions({bool forceRefresh = false}) async => [];

  @override
  Future<List<Specialization>> fetchSpecializations() async => [];

  @override
  Future<List<HcpType>> fetchHcpTypes() async => [HcpType(name: 'MD', typeName: 'MD')];

  @override
  Future<List<String>> fetchPrograms() async => List<String>.from(stubPrograms);

  @override
  Future<List<HcpSurveyTemplate>> fetchSurveyTemplates() async => stubTemplates;

  @override
  Future<ResolvedTerritory> resolveUserTerritory({
    String? program,
    String? userEmail,
    String? userName,
    String? currentTerritory,
    String? currentSalesPerson,
  }) async {
    return const ResolvedTerritory(
      territoryCode: 'INV-NCR-01',
      territoryManager: 'Test DSM',
      territoryName: 'INV-NCR-01',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Account/Program Employee.branch Mapping & Removal of COREnergy Fallback', () {
    test('Fresh ApiService does NOT default selectedProgram to COREnergy', () {
      final api = ApiService();
      expect(api.selectedProgram, isEmpty);
      expect(api.selectedProgram, isNot('COREnergy'));
      api.dispose();
    });

    test('Employee.branch = "iNova-Dental" takes direct precedence over department and missing seed entries', () {
      final api = ApiService();
      // Simulate pre-existing program list that does NOT yet contain iNova-Dental
      api.availablePrograms = ['Abbott Diabetes Care', 'COREnergy', 'RiteMed'];
      api.loggedInEmail = 'rep.inova@pmii-marketing.com';
      api.employeeDepartment = 'Sales';
      api.employeeBranch = 'iNova-Dental';

      api.autoDetectProgramForTesting();

      expect(api.selectedProgram, 'iNova-Dental');
      expect(api.availablePrograms, contains('iNova-Dental'));
      api.dispose();
    });

    test('Employee.branch = "COREnergy" still resolves to COREnergy for legitimate COREnergy employees', () {
      final api = ApiService();
      api.loggedInEmail = 'rep.core@pmii-marketing.com';
      api.employeeBranch = 'COREnergy';

      api.autoDetectProgramForTesting();

      expect(api.selectedProgram, 'COREnergy');
      api.dispose();
    });

    test('Unknown user with empty Employee.branch does NOT silently fall back to COREnergy', () {
      final api = ApiService();
      api.loggedInEmail = 'new.medrep@pmii-marketing.com';
      api.employeeDepartment = 'Operations';
      api.employeeBranch = '';

      api.autoDetectProgramForTesting();

      expect(api.selectedProgram, isEmpty);
      expect(api.selectedProgram, isNot('COREnergy'));
      api.dispose();
    });

    test('Offline vault login after app update overrides stale COREnergy with Employee.branch (iNova-Dental)', () async {
      final vault = InMemoryOfflineAuthVaultStore();
      final api = ApiService();
      api.setAuthVaultStoreForTesting(vault);
      api.setOfflineModeForTesting(true);

      final derived = await OfflineAuthCrypto.hashPassword('Secret123!');
      final nowIso = DateTime.now().toIso8601String();

      // Simulate record written by older app version where selectedProgram was stuck on COREnergy
      // while employeeBranch actually held iNova-Dental.
      await vault.upsertVaultRecord(
        OfflineAuthVaultRecord(
          email: 'inova.rep@pmii-marketing.com',
          serverUrl: api.baseUrl.trim().toLowerCase(),
          passwordHash: derived.hashBase64,
          salt: derived.saltBase64,
          kdfAlg: OfflineAuthCrypto.algorithmName,
          kdfIterations: derived.iterations,
          fullName: 'iNova MedRep',
          userPosition: 'medRep',
          roleProfile: 'Employee + Sales User',
          roleNames: const ['sales user', 'employee'],
          isRoleAuthorized: true,
          hasSfeRole: false,
          designation: 'PHSR',
          employeeId: 'EMP-00999',
          employeeDepartment: 'Field Force',
          employeeBranch: 'iNova-Dental',
          selectedProgram: 'COREnergy',
          availablePrograms: const ['Abbott Diabetes Care', 'COREnergy'],
          territoryInfos: const [],
          salesPersons: const [],
          failedAttempts: 0,
          lastOnlineAuthAt: nowIso,
          updatedAt: nowIso,
        ),
      );

      final ok = await api.login('inova.rep@pmii-marketing.com', 'Secret123!');
      expect(ok, isTrue);
      expect(api.employeeBranch, 'iNova-Dental');
      expect(api.selectedProgram, 'iNova-Dental');
      expect(api.availablePrograms, contains('iNova-Dental'));

      // Logout clears selectedProgram & employeeBranch cleanly
      api.logout();
      expect(api.selectedProgram, isEmpty);
      expect(api.employeeBranch, isNull);
      api.dispose();
    });

    test('LocationResolver preserves iNova-Dental verbatim and matches INV/iNova-Dental as same program', () {
      expect(LocationResolver.resolveProgramBranch('iNova-Dental'), 'iNova-Dental');
      expect(LocationResolver.canonicalizeProgram('iNova-Dental'), 'inova');
      expect(LocationResolver.canonicalizeProgram('INV'), 'inova');
      expect(LocationResolver.isSameProgram('iNova-Dental', 'INV'), isTrue);
      expect(LocationResolver.isSameProgram('iNova-Dental', 'iNova-Dental'), isTrue);
      expect(LocationResolver.isSameProgram('iNova-Dental', 'COREnergy'), isFalse);
    });

    testWidgets('HcpWizardScreen displays Employee.branch (iNova-Dental) and activates INova survey template', (tester) async {
      tester.view.physicalSize = const Size(1024, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final inovaTemplate = HcpSurveyTemplate(
        name: 'SVY-TMP-00005',
        templateName: 'INova Dental Profiling Survey',
        isActive: true,
        accountOrProgram: 'INV',
        docstatus: 1,
        questions: [
          HcpSurveyQuestion(
            name: 'HCP-SVY-QST-00097',
            surveyQuestion: 'How many patients do you typically see in a week?',
            answerType: 'Single choice',
            required: true,
            choices: const ['Less than 20', '20-40'],
            sequence: 1,
          ),
        ],
      );

      final api = _ProgramTestApiService(
        stubPrograms: const ['Abbott Diabetes Care', 'COREnergy'],
        stubTemplates: [inovaTemplate],
      );
      api.setSubmissionDraftStoreForTesting(InMemorySubmissionDraftStore());
      api.applyPositionForTesting(
        roleProfile: 'Employee + Sales User',
        roleNames: const ['sales user'],
        email: 'inova.rep@pmii-marketing.com',
        branch: 'iNova-Dental',
      );
      api.autoDetectProgramForTesting();
      expect(api.selectedProgram, 'iNova-Dental');

      final seedSub = HcpProfileSubmission(
        hcpName: '',
        profileAction: 'New HCP',
        firstName: 'Juan',
        lastName: 'Dentista',
        hcpType: 'MD',
        hcpPractice: 'Dispensing',
        accountOrProgram: '',
      );
      final seededDraft = await api.saveLocalSubmissionDraft(
        submission: seedSub,
        lastStep: 2, // Open directly on Step 3 (Survey Questionnaire)
        isNewDoctor: true,
        program: '',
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

      // Step 3 Account/Program dropdown must show Employee.branch ("iNova-Dental")
      // and auto-activate the matching INova survey template (never falling back to COREnergy)
      expect(api.selectedProgram, 'iNova-Dental');
      expect(find.text('iNova-Dental'), findsOneWidget);
      expect(find.text('INova Dental Profiling Survey'), findsOneWidget);
      expect(find.byKey(const Key('survey_question_card_HCP-SVY-QST-00097')), findsOneWidget);
      expect(find.text('Less than 20'), findsOneWidget);
      expect(
        find.textContaining('How many patients do you typically see in a week?', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('COREnergy'), findsNothing);

      api.dispose();
    });
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hcp_profiling/models/hcp.dart';
import 'package:hcp_profiling/models/hcp_account.dart';
import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/models/submission.dart';
import 'package:hcp_profiling/screens/doctor_account_screen.dart';
import 'package:hcp_profiling/screens/hcp_wizard_screen.dart';
import 'package:hcp_profiling/services/api_service.dart';
import 'package:hcp_profiling/services/db_helper.dart';

class _MockPrcWizardApiService extends ApiService {
  final List<HcpAccount> mockAccounts;
  final List<Hcp> mockDoctors;

  _MockPrcWizardApiService({
    this.mockAccounts = const [],
    this.mockDoctors = const [],
  }) : super.forTest() {
    setOfflineStoreForTesting(InMemoryOfflineSyncStore());
    setOfflineModeForTesting(true);
    applyPositionForTesting(
      roleProfile: 'Employee + Sales User',
      roleNames: ['Sales User'],
      email: 'medrep.dev@profinsights.biz',
      designation: 'Medical Representative',
      branch: 'Abbott Diabetes Care',
    );
  }

  @override
  Future<List<Hcp>> fetchDoctors({bool forceRefresh = false}) async => mockDoctors;

  @override
  Future<List<HcpAccount>> fetchHcpAccounts({
    bool enableAutoRollover = true,
    DateTime? referenceDate,
  }) async =>
      mockAccounts;

  @override
  Future<List<Institution>> fetchInstitutions({bool forceRefresh = false}) async => const [];

  @override
  Future<List<Specialization>> fetchSpecializations() async => const [];

  @override
  Future<List<HcpType>> fetchHcpTypes() async => [
        HcpType(name: 'HCP-TYPE-01', typeName: 'Consultant'),
      ];

  @override
  Future<List<HcpSurveyTemplate>> fetchSurveyTemplates() async => const [];

  @override
  Future<List<String>> fetchPrograms() async => const ['Abbott Diabetes Care'];

  @override
  Future<ResolvedTerritory> resolveUserTerritory({
    String? userEmail,
    String? userName,
    String? program,
    String? currentTerritory,
    String? currentSalesPerson,
  }) async =>
      const ResolvedTerritory(
        territoryCode: 'ADC-NCR-01',
        territoryName: 'NCR North',
        territoryManager: 'Manager Dev',
      );

  @override
  Future<List<PsgcLocation>> fetchPsgcLocations() async => const [];

  @override
  Future<List<TerritoryInfo>> fetchTerritoryInfos({bool forceRefresh = false}) async => const [];

  @override
  Future<List<Map<String, dynamic>>> fetchSalesPersons({bool forceRefresh = false}) async => const [];

  @override
  Future<List<Map<String, dynamic>>> fetchSubmissionComments(String submissionName) async => const [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PRC Number model serialization and carryover', () {
    test('Hcp parses, copies, and serializes prc_number defensively', () {
      final doctor = Hcp.fromJson({
        'name': 'HCP-00123',
        'first_name': 'Maria',
        'last_name': 'Santos',
        'prc_number': '  0123456  ',
        'hcp_type': 'HCP-TYPE-01',
        'hcp_practice': 'Dispensing',
      });

      expect(doctor.prcNumber, '0123456');
      expect(doctor.toJson()['prc_number'], '0123456');

      final updated = doctor.copyWith(prcNumber: 'prc-0998877');
      expect(updated.prcNumber, 'prc-0998877');
      expect(updated.toJson()['prc_number'], 'PRC-0998877');

      final withoutPrc = Hcp.fromJson({
        'name': 'HCP-00124',
        'first_name': 'Juan',
        'last_name': 'Dela Cruz',
        'prc_number': '   ',
        'hcp_type': 'HCP-TYPE-01',
        'hcp_practice': 'Prescribing',
      });
      expect(withoutPrc.prcNumber, isNull);
      expect(withoutPrc.toJson().containsKey('prc_number'), isFalse);
    });

    test('HcpProfileSubmission parses, copies, and serializes prc_number defensively', () {
      final sub = HcpProfileSubmission.fromJson({
        'name': 'SUB-00099',
        'hcp_name': 'HCP-00123',
        'first_name': 'Maria',
        'last_name': 'Santos',
        'prc_number': '0123456',
        'profile_action': 'Existing HCP',
      });

      expect(sub.prcNumber, '0123456');
      expect(sub.toJson()['prc_number'], '0123456');

      final updated = sub.copyWith(prcNumber: '0765432');
      expect(updated.prcNumber, '0765432');
      expect(updated.toJson()['prc_number'], '0765432');

      final emptyPrcSub = HcpProfileSubmission(
        hcpName: 'HCP-00124',
        firstName: 'Juan',
        lastName: 'Reyes',
        prcNumber: '   ',
      );
      expect(emptyPrcSub.toJson().containsKey('prc_number'), isFalse);
    });

    test('HcpAccount parses, copies, serializes, and carries over prc_number across monthly cycles', () {
      final acc = HcpAccount.fromJson({
        'name': 'HCP-ACC-00050',
        'account_or_program': 'Abbott Diabetes Care',
        'hcp': 'HCP-00123',
        'hcp_name': 'Maria Santos',
        'prc_number': '0123456',
      });

      expect(acc.prcNumber, '0123456');
      expect(acc.toJson()['prc_number'], '0123456');

      final rolledOver = acc.copyForNewMonth(targetMonth: DateTime(2027, 1, 1));
      expect(rolledOver.prcNumber, '0123456');
      expect(rolledOver.toJson()['prc_number'], '0123456');

      final edited = acc.copyWith(prcNumber: '0987654');
      expect(edited.prcNumber, '0987654');
      expect(edited.toJson()['prc_number'], '0987654');

      final noPrcAcc = HcpAccount(
        accountName: 'Abbott Diabetes Care',
        hcp: 'HCP-00125',
      );
      expect(noPrcAcc.prcNumber, isNull);
      expect(noPrcAcc.toJson().containsKey('prc_number'), isFalse);
    });
  });

  group('HcpWizardScreen Step 2 PRC Number input', () {
    testWidgets('prepopulates and accepts PRC Number on mobile viewport without overflow', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _MockPrcWizardApiService();
      final existingSub = HcpProfileSubmission(
        name: 'SUB-TEST-PRC-1',
        hcpName: 'HCP-00123',
        firstName: 'Maria',
        middleName: 'Clara',
        lastName: 'Santos',
        prcNumber: '0123456',
        profileAction: 'Existing HCP',
        hcpType: 'HCP-TYPE-01',
        hcpPractice: 'Dispensing',
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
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

      final prcFieldFinder = find.byKey(const Key('wizard_step2_prc_number'));
      expect(prcFieldFinder, findsOneWidget);
      expect(find.text('0123456'), findsOneWidget);
      expect(find.text('Middle Name'), findsOneWidget);
      expect(find.text('Middle Name *'), findsNothing);

      await tester.enterText(prcFieldFinder, '0777888');
      await tester.pump();
      expect(find.text('0777888'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      api.dispose();
    });

    testWidgets('renders PRC Number input cleanly on desktop viewport without overflow', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _MockPrcWizardApiService();
      final existingSub = HcpProfileSubmission(
        name: 'SUB-TEST-PRC-2',
        hcpName: '',
        firstName: 'Jose',
        lastName: 'Rizal',
        prcNumber: '0045678',
        profileAction: 'New HCP',
        hcpType: 'HCP-TYPE-01',
        hcpPractice: 'Prescribing',
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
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

      final prcFieldFinder = find.byKey(const Key('wizard_step2_prc_number'));
      expect(prcFieldFinder, findsOneWidget);
      expect(find.text('0045678'), findsOneWidget);
      expect(find.text('Middle Name'), findsOneWidget);
      expect(find.text('Middle Name *'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      api.dispose();
    });
  });

  group('DoctorAccountScreen PRC Number display vs HCP ID fallback', () {
    testWidgets('shows PRC Number instead of HCP Account ID when available, and falls back to ID when absent', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _MockPrcWizardApiService(
        mockDoctors: [
          Hcp(
            name: 'HCP-00101',
            firstName: 'Maria',
            lastName: 'Santos',
            prcNumber: '0123456',
            hcpType: 'HCP-TYPE-01',
            hcpPractice: 'Dispensing',
          ),
          Hcp(
            name: 'HCP-00102',
            firstName: 'Juan',
            lastName: 'Reyes',
            hcpType: 'HCP-TYPE-01',
            hcpPractice: 'Prescribing',
          ),
        ],
        mockAccounts: [
          HcpAccount(
            name: 'HCP-ACC-00101',
            accountName: 'Abbott Diabetes Care',
            userId: 'medrep.dev@profinsights.biz',
            hcp: 'HCP-00101',
            hcpName: 'Maria Santos',
            prcNumber: '0123456',
            isActive: true,
          ),
          HcpAccount(
            name: 'HCP-ACC-00102',
            accountName: 'Abbott Diabetes Care',
            userId: 'medrep.dev@profinsights.biz',
            hcp: 'HCP-00102',
            hcpName: 'Juan Reyes',
            isActive: true,
          ),
        ],
      );
      api.applyPositionForTesting(
        roleProfile: 'System Manager',
        roleNames: ['System Manager'],
        email: 'admin@profinsights.biz',
        designation: 'System Manager',
        branch: 'All',
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: DoctorAccountScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      // Doctor with PRC displays PRC Number instead of HCP-ACC ID
      expect(find.text('PRC: 0123456'), findsOneWidget);
      expect(find.text('HCP-ACC-00101'), findsNothing);

      // Doctor without PRC falls back gracefully to HCP Account ID
      expect(find.text('HCP-ACC-00102'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      api.dispose();
    });
  });
}

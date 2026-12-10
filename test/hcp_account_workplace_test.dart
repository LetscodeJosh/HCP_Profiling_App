import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hcp_profiling/models/hcp.dart';
import 'package:hcp_profiling/models/hcp_account.dart';
import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/models/submission.dart';
import 'package:hcp_profiling/screens/doctor_account_screen.dart';
import 'package:hcp_profiling/services/api_service.dart';

class _HcpAccountWorkplaceTestApi extends ApiService {
  final List<HcpAccount> mockAccounts;
  final List<Hcp> mockDoctors;
  final List<Institution> mockInstitutions;
  final List<HcpProfileSubmission> mockSubmissions;

  _HcpAccountWorkplaceTestApi({
    required this.mockAccounts,
    this.mockDoctors = const [],
    this.mockInstitutions = const [],
    this.mockSubmissions = const [],
  });

  @override
  bool get isAdmin => true;

  @override
  bool get isSfe => false;

  @override
  String get selectedProgram => 'iNova-Dental';

  @override
  List<HcpProfileSubmission> get cachedSubmissions => mockSubmissions;

  @override
  List<Institution> get cachedInstitutions => mockInstitutions;

  @override
  Future<List<HcpAccount>> fetchHcpAccounts({
    bool enableAutoRollover = true,
    DateTime? referenceDate,
  }) async =>
      mockAccounts;

  @override
  Future<HcpAccount> fetchHcpAccountDetail(String name) async =>
      mockAccounts.firstWhere((a) => a.name == name, orElse: () => mockAccounts.first);

  @override
  Future<List<Hcp>> fetchDoctors() async => mockDoctors;

  @override
  Future<List<HcpType>> fetchHcpTypes() async => [
        HcpType(name: 'HCP-TYPE-01', typeName: 'Specialist'),
      ];

  @override
  Future<List<Institution>> fetchInstitutions() async => mockInstitutions;

  @override
  Future<List<TerritoryInfo>> fetchTerritoryInfos({bool forceRefresh = false}) async => const [];

  @override
  Future<List<Map<String, dynamic>>> fetchSalesPersons({bool forceRefresh = false}) async => const [];

  @override
  Future<List<HcpProfileSubmission>> fetchSubmissions() async => mockSubmissions;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('HCP Account Workplace Display (No Manila Doctors Hospital Fallback)', () {
    test('Hcp.fromJson reads ERPNext institution_name custom field cleanly', () {
      final hcp = Hcp.fromJson({
        'name': 'HCP-0009999',
        'first_name': 'Maria',
        'last_name': 'Santos',
        'hcp_type': 'HCP-TYPE-01',
        'hcp_practice': 'Dispensing',
        'institution_name': 'Bright Smile Dental Studio',
      });

      expect(hcp.institution, 'Bright Smile Dental Studio');
    });

    test('HcpAccount.fromJson reads institution_name when workplace_id is null', () {
      final acc = HcpAccount.fromJson({
        'name': 'HCP-ACC-09901',
        'account_or_program': 'iNova-Dental',
        'hcp': 'HCP-0009999',
        'hcp_name': 'Maria Santos',
        'workplace_id': null,
        'workplace': null,
        'institution_name': 'Bright Smile Dental Studio',
      });

      expect(acc.workplaceId, 'Bright Smile Dental Studio');
      expect(acc.workplaces, isNotEmpty);
      expect(acc.workplaces.first.hcpWorkplace, 'Bright Smile Dental Studio');
    });

    test('ApiService.resolveWorkplacesFromSubmissions prioritizes matching program and Processed/Approved submission', () {
      final account = HcpAccount(
        name: 'HCP-ACC-09902',
        accountName: 'iNova-Dental',
        hcp: 'HCP-0008888',
        hcpName: 'Dr. Carlo Reyes',
      );

      final draftWrongProgram = HcpProfileSubmission(
        name: 'HCP-PROF-2026-00100',
        hcpName: 'HCP-0008888',
        hcpFullName: 'Dr. Carlo Reyes',
        accountOrProgram: 'COREnergy',
        workflowState: 'Draft',
        workplaces: [
          SubmissionWorkplace(
            hcpWorkplace: 'INST-77771',
            workplaceName: 'Wrong Program Clinic',
            preferred: true,
          ),
        ],
      );

      final processedMatchingProgram = HcpProfileSubmission(
        name: 'HCP-PROF-2026-00101',
        hcpName: 'HCP-0008888',
        hcpFullName: 'Dr. Carlo Reyes',
        accountOrProgram: 'iNova-Dental',
        workflowState: 'Processed',
        workplaces: [
          SubmissionWorkplace(
            hcpWorkplace: 'INST-77772',
            workplaceName: 'Secondary Clinic',
            preferred: false,
          ),
          SubmissionWorkplace(
            hcpWorkplace: 'INST-77773',
            workplaceName: 'Apex Dental Center Cebu',
            cityMunicipality: 'Cebu City',
            provinceName: 'Cebu',
            preferred: true,
          ),
        ],
      );

      final resolved = ApiService.resolveWorkplacesFromSubmissions(
        account: account,
        submissions: [draftWrongProgram, processedMatchingProgram],
      );

      expect(resolved, hasLength(1));
      expect(resolved.first.hcpWorkplace, 'Apex Dental Center Cebu');
      expect(resolved.first.address, 'Apex Dental Center Cebu');
      expect(resolved.first.preferred, isTrue);
    });

    testWidgets('DoctorAccountScreen Institution column displays actual submission workplace and NEVER falls back to Manila Doctors Hospital', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Account 1: Frappe list API returned null workplace_id and no child table,
      // while the doctor's HCP Profile Submission holds the actual clinic workplace.
      final accountFromSubmission = HcpAccount(
        name: 'HCP-ACC-20001',
        accountName: 'iNova-Dental',
        hcp: 'HCP-0010001',
        hcpName: 'Elena Cruz',
        workplaceId: null,
        workplaces: const [],
      );

      // Account 2: Account has a raw INST-* code not in Dental-filtered institutions,
      // whose human name is present on the submission.
      final accountWithUnresolvedInstId = HcpAccount(
        name: 'HCP-ACC-20002',
        accountName: 'iNova-Dental',
        hcp: 'HCP-0010002',
        hcpName: 'Paolo Mendoza',
        workplaceId: 'INST-99402',
        workplaces: [
          HcpAccountWorkplace(
            hcpWorkplace: 'INST-99402',
            address: 'INST-99402',
            isPrimary: true,
            preferred: true,
          ),
        ],
      );

      // Account 3: Genuinely has no workplace anywhere -> must show 'Not specified', NEVER 'Manila Doctors Hospital'.
      final accountWithoutWorkplace = HcpAccount(
        name: 'HCP-ACC-20003',
        accountName: 'iNova-Dental',
        hcp: 'HCP-0010003',
        hcpName: 'Nora Villanueva',
        workplaceId: null,
        workplaces: const [],
      );

      final submissions = [
        HcpProfileSubmission(
          name: 'HCP-PROF-2026-00501',
          hcpName: 'HCP-0010001',
          hcpFullName: 'Elena Cruz',
          accountOrProgram: 'iNova-Dental',
          workflowState: 'Processed',
          workplaces: [
            SubmissionWorkplace(
              hcpWorkplace: 'INST-99401',
              workplaceName: 'Smile Craft Dental Clinic',
              cityMunicipality: 'Makati',
              provinceName: 'Metro Manila-Makati',
              preferred: true,
            ),
          ],
        ),
        HcpProfileSubmission(
          name: 'HCP-PROF-2026-00502',
          hcpName: 'HCP-0010002',
          hcpFullName: 'Paolo Mendoza',
          accountOrProgram: 'iNova-Dental',
          workflowState: 'Approved',
          workplaces: [
            SubmissionWorkplace(
              hcpWorkplace: 'INST-99402',
              workplaceName: 'Davao Premier Dental Hub',
              cityMunicipality: 'Davao City',
              provinceName: 'Davao del Sur',
              preferred: true,
            ),
          ],
        ),
      ];

      final api = _HcpAccountWorkplaceTestApi(
        mockAccounts: [
          accountFromSubmission,
          accountWithUnresolvedInstId,
          accountWithoutWorkplace,
        ],
        mockInstitutions: [
          Institution(
            name: 'INST-99401',
            institutionName: 'Smile Craft Dental Clinic',
            institutionType: 'Dental Clinic',
          ),
        ],
        mockDoctors: [
          Hcp(
            name: 'HCP-0010001',
            firstName: 'Elena',
            lastName: 'Cruz',
            hcpType: 'HCP-TYPE-01',
            hcpPractice: 'Dispensing',
          ),
          Hcp(
            name: 'HCP-0010002',
            firstName: 'Paolo',
            lastName: 'Mendoza',
            hcpType: 'HCP-TYPE-01',
            hcpPractice: 'Both',
          ),
          Hcp(
            name: 'HCP-0010003',
            firstName: 'Nora',
            lastName: 'Villanueva',
            hcpType: 'HCP-TYPE-01',
            hcpPractice: 'Prescribing',
          ),
        ],
        mockSubmissions: submissions,
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>.value(
          value: api,
          child: const MaterialApp(
            home: DoctorAccountScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Must show actual submission workplaces in Institution column
      expect(find.text('Smile Craft Dental Clinic'), findsOneWidget);
      expect(find.text('Davao Premier Dental Hub'), findsOneWidget);

      // Account with genuinely no workplace shows clean empty indicator
      expect(find.text('Not specified'), findsOneWidget);

      // NEVER shows fake hardcoded fallback "Manila Doctors Hospital"
      expect(find.text('Manila Doctors Hospital'), findsNothing);

      // Open detail sheet for account with no workplace -> must NOT show Manila Doctors Hospital / Ermita
      await tester.tap(find.text('Nora Villanueva'));
      await tester.pumpAndSettle();
      expect(find.text('Manila Doctors Hospital'), findsNothing);
      expect(find.text('Ermita, Metro Manila'), findsNothing);
      expect(find.text('No workplace recorded'), findsOneWidget);

      api.dispose();
    });
  });
}

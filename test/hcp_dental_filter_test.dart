import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:hcp_profiling/app_config.dart';
import 'package:hcp_profiling/models/hcp.dart';
import 'package:hcp_profiling/models/hcp_account.dart';
import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/models/submission.dart';
import 'package:hcp_profiling/screens/doctor_masterlist_screen.dart';
import 'package:hcp_profiling/services/api_service.dart';
import 'package:hcp_profiling/services/hcp_dental_filter.dart';

class _MockHcpFilterApiService extends ApiService {
  final List<Hcp> allDoctors;
  final List<Specialization> specs;
  final List<HcpType> types;
  final List<HcpAccount> mockAccounts;
  final List<HcpProfileSubmission> mockSubmissions;
  final List<Map<String, dynamic>> specialtyQueries = [];

  _MockHcpFilterApiService({
    required this.allDoctors,
    required this.specs,
    this.types = const [],
    this.mockAccounts = const [],
    this.mockSubmissions = const [],
  });

  @override
  Future<List<Hcp>> fetchDoctors() async => allDoctors;

  @override
  Future<List<Institution>> fetchInstitutions() async => const [];

  @override
  Future<List<Specialization>> fetchSpecializations() async => specs;

  @override
  Future<List<PsgcLocation>> fetchPsgcLocations() async => const [];

  @override
  Future<List<HcpType>> fetchHcpTypes() async => types;

  @override
  Future<List<HcpAccount>> fetchHcpAccounts({
    bool enableAutoRollover = false,
    DateTime? referenceDate,
  }) async =>
      mockAccounts;

  @override
  Future<List<HcpProfileSubmission>> fetchSubmissions() async => mockSubmissions;

  @override
  Future<List<String>> fetchSpecializationIdsForGroup({
    String specialtyGroup = HcpDentalFilter.dentalMedicineGroup,
  }) async {
    return HcpDentalFilter.extractSpecIdsForGroup(specs, specialtyGroup);
  }

  @override
  Future<List<Hcp>> fetchDoctorsBySpecialtyIds(
    List<String> specialtyIds, {
    bool includeUnprofiledDental = false,
  }) async {
    specialtyQueries.add({
      'specialtyIds': List<String>.from(specialtyIds),
      'includeUnprofiledDental': includeUnprofiledDental,
    });
    return HcpDentalFilter.filterLocalDoctors(
      allDoctors,
      targetSpecIds: specialtyIds,
      includeUnprofiledDental: includeUnprofiledDental,
    );
  }
}

void main() {
  final sampleSpecs = [
    Specialization(
      name: 'SPEC-00001',
      specialty: 'Cardiology',
      specialtyGroup: 'Medicine',
      isGroup: true,
    ),
    Specialization(
      name: 'SPEC-D1',
      specialty: 'General Dentistry',
      specialtyGroup: 'Dental Medicine',
      isGroup: true,
    ),
    Specialization(
      name: 'SPEC-D2',
      specialty: 'Orthodontics',
      specialtyGroup: 'dental medicine',
      isGroup: true,
    ),
    Specialization(
      name: 'SPEC-D3',
      specialty: 'Cosmetic Orthodontics',
      specialtyGroup: 'Dental Medicine',
      parentSpecialization: 'SPEC-D2',
      isGroup: false,
    ),
    Specialization(
      name: 'SPEC-00115',
      specialty: 'No Specialty',
      specialtyGroup: '',
      isGroup: false,
    ),
  ];

  final sampleDoctors = [
    Hcp(
      name: 'HCP-0001',
      firstName: 'Cardio',
      lastName: 'Doctor',
      hcpFullName: 'Cardio Doctor',
      hcpType: 'HCP-TYPE-01',
      hcpPractice: 'Prescribing',
      specialties: [HcpSpecialty(hcpSpecialty: 'SPEC-00001')],
    ),
    Hcp(
      name: 'HCP-0002',
      firstName: 'Maria',
      lastName: 'Dentist',
      hcpFullName: 'Maria Dentist',
      hcpType: 'HCP-TYPE-01',
      hcpPractice: 'Prescribing',
      specialties: [HcpSpecialty(hcpSpecialty: 'SPEC-D1')],
    ),
    Hcp(
      name: 'HCP-0003',
      firstName: 'Jose',
      lastName: 'Ortho',
      hcpFullName: 'Jose Ortho',
      hcpType: 'HCP-TYPE-01',
      hcpPractice: 'Prescribing',
      specialties: [HcpSpecialty(hcpSpecialty: 'SPEC-D2')],
    ),
    Hcp(
      name: 'HCP-0004',
      firstName: 'Imported',
      lastName: 'UnprofiledDentist',
      hcpFullName: 'Imported UnprofiledDentist',
      hcpType: 'HCP-TYPE-01',
      hcpPractice: 'Prescribing',
      specialties: [HcpSpecialty(hcpSpecialty: 'SPEC-00115')],
      workplaces: [
        HcpWorkplace(workplace: 'INST-001', provinceName: '2000000000'),
      ],
    ),
    Hcp(
      name: 'HCP-0005',
      firstName: 'Regular',
      lastName: 'NoSpecPhysician',
      hcpFullName: 'Regular NoSpecPhysician',
      hcpType: 'HCP-TYPE-01',
      hcpPractice: 'Prescribing',
      specialties: [HcpSpecialty(hcpSpecialty: 'SPEC-00115')],
      workplaces: [
        HcpWorkplace(workplace: 'INST-002', provinceName: '1339000000'),
      ],
    ),
  ];

  group('HcpDentalFilter unit tests', () {
    test('extractDentalMedicineSpecIds resolves IDs dynamically without hardcoding', () {
      final ids = HcpDentalFilter.extractDentalMedicineSpecIds(sampleSpecs);
      expect(ids, ['SPEC-D1', 'SPEC-D2', 'SPEC-D3']);
    });

    test('extractAvailableSpecialtyGroups ensures Dental Medicine is always selectable', () {
      final onlyMedicine = [sampleSpecs.first];
      final groups = HcpDentalFilter.extractAvailableSpecialtyGroups(
        onlyMedicine,
        ensureDentalMedicine: true,
      );
      expect(groups, ['Dental Medicine', 'Medicine']);
    });

    test('buildSpecialtyChildFilters produces valid Frappe child-table filter and handles empty', () {
      expect(HcpDentalFilter.buildSpecialtyChildFilters(const []), isNull);
      expect(
        HcpDentalFilter.buildSpecialtyChildFilters(['SPEC-D1', 'SPEC-D2', 'spec-d1']),
        [
          [
            'HCP Specialties',
            'hcp_specialty',
            'in',
            ['SPEC-D1', 'SPEC-D2'],
          ],
        ],
      );
    });

    test('chunkIds splits large ID lists safely and deduplicates', () {
      final ids = List.generate(120, (i) => 'SPEC-${i.toString().padLeft(4, '0')}');
      final chunks = HcpDentalFilter.chunkIds([...ids, 'SPEC-0000', '  '], chunkSize: 50);
      expect(chunks.length, 3);
      expect(chunks[0].length, 50);
      expect(chunks[1].length, 50);
      expect(chunks[2].length, 20);
    });

    test('deduplicateDoctorJsonRows removes child-table JOIN duplicates by name', () {
      final rows = [
        {'name': 'HCP-0002', 'first_name': 'Maria'},
        {'name': 'hcp-0002', 'first_name': 'Maria Duplicate'},
        {'name': 'HCP-0003', 'first_name': 'Jose'},
      ];
      final deduped = HcpDentalFilter.deduplicateDoctorJsonRows(rows);
      expect(deduped.length, 2);
      expect(deduped.map((r) => r['name']).toList(), ['HCP-0002', 'HCP-0003']);
    });

    test('filterLocalDoctors separates Dental Medicine + unprofiled Dental from non-dental No Specialty', () {
      final dentalOnly = HcpDentalFilter.filterLocalDoctors(
        sampleDoctors,
        targetSpecIds: ['SPEC-D1', 'SPEC-D2', 'SPEC-D3'],
        includeUnprofiledDental: false,
      );
      expect(dentalOnly.map((d) => d.name).toList(), ['HCP-0002', 'HCP-0003']);

      final dentalWithImports = HcpDentalFilter.filterLocalDoctors(
        sampleDoctors,
        targetSpecIds: ['SPEC-D1', 'SPEC-D2', 'SPEC-D3'],
        includeUnprofiledDental: true,
      );
      // Includes HCP-0004 (SPEC-00115 + NO REGION 2000000000) and excludes HCP-0005 (regular region)
      expect(
        dentalWithImports.map((d) => d.name).toList(),
        ['HCP-0002', 'HCP-0003', 'HCP-0004'],
      );
    });

    test('shouldApplyProgramFilter preserves General HCP untouched and allows Dental MedReps to see unprofiled dentists', () {
      // General HCP MedRep -> still scoped to assigned program
      expect(
        HcpDentalFilter.shouldApplyProgramFilter(
          isDentalApp: false,
          isAdminOrSfe: false,
          selectedAdminProgram: 'All',
          userProgram: 'COREnergy',
        ),
        isTrue,
      );
      // Dental HCP MedRep -> NOT hidden by missing HCP Account
      expect(
        HcpDentalFilter.shouldApplyProgramFilter(
          isDentalApp: true,
          isAdminOrSfe: false,
          selectedAdminProgram: 'All',
          userProgram: 'INova Dental',
        ),
        isFalse,
      );
      // Dental HCP Admin selecting specific program -> respects explicit selection
      expect(
        HcpDentalFilter.shouldApplyProgramFilter(
          isDentalApp: true,
          isAdminOrSfe: true,
          selectedAdminProgram: 'INova Dental',
          userProgram: 'INova Dental',
        ),
        isTrue,
      );
    });
  });

  group('DoctorMasterlistScreen Specialty & Dental Medicine filter widget tests', () {
    testWidgets('General HCP App filters Masterlist by Dental Medicine Specialty Group and specific Specialty', (tester) async {
      final previousVariant = AppConfig.variant;
      addTearDown(() => AppConfig.variant = previousVariant);
      AppConfig.variant = AppVariant.general;

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final api = _MockHcpFilterApiService(
        allDoctors: sampleDoctors,
        specs: sampleSpecs,
        types: [HcpType(name: 'HCP-TYPE-01', typeName: 'Consultant')],
      );
      api.applyPositionForTesting(
        email: 'admin@test.local',
        roleProfile: 'System Manager',
        roleNames: const ['System Manager'],
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<ApiService>(
          create: (_) => api,
          child: const MaterialApp(home: DoctorMasterlistScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Initially all 5 doctors are shown
      expect(find.textContaining('Cardio Doctor'), findsOneWidget);
      expect(find.textContaining('Maria Dentist'), findsOneWidget);

      // Select 'Dental Medicine' from Specialty Group dropdown
      await tester.tap(find.byKey(const Key('hcp_specialty_group_filter_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dental Medicine').last);
      await tester.pumpAndSettle();

      expect(api.specialtyQueries.length, 1);
      expect(api.specialtyQueries.last['specialtyIds'], ['SPEC-D1', 'SPEC-D2', 'SPEC-D3']);
      expect(api.specialtyQueries.last['includeUnprofiledDental'], isTrue);

      expect(find.textContaining('Cardio Doctor'), findsNothing);
      expect(find.textContaining('Maria Dentist'), findsOneWidget);
      expect(find.textContaining('Jose Ortho'), findsOneWidget);
      expect(find.textContaining('Imported UnprofiledDentist'), findsOneWidget);
      expect(find.textContaining('Regular NoSpecPhysician'), findsNothing);

      // Drill down to parent isGroup=true specialty 'Orthodontics' (verifying line 140 fix!)
      await tester.tap(find.byKey(const Key('hcp_specialty_filter_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Orthodontics').last);
      await tester.pumpAndSettle();

      expect(api.specialtyQueries.length, 2);
      expect(api.specialtyQueries.last['specialtyIds'], ['SPEC-D2']);
      expect(api.specialtyQueries.last['includeUnprofiledDental'], isFalse);

      expect(find.textContaining('Jose Ortho'), findsOneWidget);
      expect(find.textContaining('Maria Dentist'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('Dental HCP App MedRep sees Dental Masterlist including unprofiled dentists with zero HCP Accounts', (tester) async {
      final previousVariant = AppConfig.variant;
      addTearDown(() => AppConfig.variant = previousVariant);
      AppConfig.variant = AppVariant.dental;

      tester.view.physicalSize = const Size(600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final dentalDoctors = [sampleDoctors[1], sampleDoctors[2], sampleDoctors[3]];
      final api = _MockHcpFilterApiService(
        allDoctors: dentalDoctors,
        specs: sampleSpecs,
        types: [HcpType(name: 'HCP-TYPE-01', typeName: 'Consultant')],
        mockAccounts: const [], // Zero existing HCP Accounts!
        mockSubmissions: const [],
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
          child: const MaterialApp(home: DoctorMasterlistScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Shows Dental Medicine scope indicator and hides General Specialty Group dropdown
      expect(find.text('Dental Medicine'), findsOneWidget);
      expect(find.byKey(const Key('hcp_specialty_group_filter_dropdown')), findsNothing);
      expect(find.byKey(const Key('hcp_specialty_filter_dropdown')), findsOneWidget);

      // MedRep sees all 3 Dental HCPs including newly imported unprofiled dentist!
      expect(find.textContaining('Maria Dentist'), findsOneWidget);
      expect(find.textContaining('Jose Ortho'), findsOneWidget);
      expect(find.textContaining('Imported UnprofiledDentist'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}

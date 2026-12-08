import 'package:flutter_test/flutter_test.dart';
import 'package:hcp_profiling/app_config.dart';
import 'package:hcp_profiling/models/hcp.dart';
import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/services/dental_data_filter.dart';

void main() {
  group('DentalDataFilter — General HCP zero-impact guarantee', () {
    test('leaves Specializations, Institutions, and HCPs 100% untouched when AppVariant.general is active', () {
      final previous = AppConfig.variant;
      AppConfig.variant = AppVariant.general;
      addTearDown(() => AppConfig.variant = previous);

      final specs = [
        Specialization(name: 'SPEC-00001', specialty: 'Cardiology', specialtyGroup: 'Medicine', isGroup: true),
        Specialization(name: 'SPEC-00025', specialty: 'General Dentistry', specialtyGroup: 'Dental Medicine', isGroup: true),
        Specialization(name: 'SPEC-00115', specialty: 'No Specialty', specialtyGroup: 'Dental Medicine'),
      ];
      final insts = [
        Institution(name: 'INST-00001', institutionName: 'St. Luke Medical Center', institutionType: 'Hospital'),
        Institution(name: 'INST-05001', institutionName: 'Bright Smile Dental Clinic', institutionType: 'Dental Clinic'),
      ];
      final doctors = [
        Hcp(
          name: 'HCP-00001',
          firstName: 'Cardio',
          lastName: 'Doctor',
          hcpType: 'HCP-TYPE-01',
          hcpPractice: 'Prescribing',
          regionName: '1300000000',
          institution: 'INST-00001',
          specialties: [HcpSpecialty(hcpSpecialty: 'SPEC-00001')],
        ),
        Hcp(
          name: 'HCP-06136',
          firstName: 'Dental',
          lastName: 'Doctor',
          hcpType: 'HCP-TYPE-01',
          hcpPractice: 'Dispensing',
          regionName: '2000000000',
          specialties: [HcpSpecialty(hcpSpecialty: 'SPEC-00115')],
        ),
      ];

      expect(DentalDataFilter.filterSpecializations(specs).length, 3);
      expect(DentalDataFilter.filterInstitutions(insts).length, 2);
      expect(DentalDataFilter.filterDoctors(doctors).length, 2);
    });
  });

  group('DentalDataFilter — Specialization filtering (Dental Medicine + SPEC-00115)', () {
    test('retains SPEC-00115, Dental Medicine specialties, and their sub-specialties; excludes non-dental', () {
      final specs = [
        Specialization(name: 'SPEC-00001', specialty: 'Cardiology', specialtyGroup: 'Medicine', isGroup: true),
        Specialization(name: 'SPEC-00016', specialty: 'Pediatrics', specialtyGroup: 'Medicine', isGroup: true),
        Specialization(name: 'SPEC-00025', specialty: 'General Dentistry', specialtyGroup: 'Dental Medicine', isGroup: true),
        Specialization(name: 'SPEC-00026', specialty: 'Orthodontics', specialtyGroup: 'Dental Medicine', isGroup: true),
        Specialization(
          name: 'SPEC-00120',
          specialty: 'Cosmetic Braces',
          specialtyGroup: 'Other',
          parentSpecialization: 'SPEC-00026',
        ),
        Specialization(name: 'SPEC-00115', specialty: 'No Specialty', specialtyGroup: 'Unassigned'),
      ];

      final filtered = DentalDataFilter.filterSpecializations(specs, forceDentalMode: true);
      final ids = filtered.map((s) => s.name).toSet();

      expect(ids, containsAll(['SPEC-00025', 'SPEC-00026', 'SPEC-00120', 'SPEC-00115']));
      expect(ids, isNot(contains('SPEC-00001')));
      expect(ids, isNot(contains('SPEC-00016')));

      final serverValues = DentalDataFilter.buildServerDentalSpecialtyFilterValues(specs);
      expect(serverValues, contains('SPEC-00115'));
      expect(serverValues, contains('No Specialty'));
      expect(serverValues, contains('SPEC-00025'));
      expect(serverValues, contains('SPEC-00026'));
      expect(serverValues, isNot(contains('SPEC-00001')));
    });

    test('offline dental specialization fallback includes SPEC-00115 and Dental Medicine parents', () {
      final fallback = DentalDataFilter.fallbackDentalSpecializations();
      expect(fallback.any((s) => s.name == 'SPEC-00115'), isTrue);
      expect(fallback.any((s) => s.specialty == 'General Dentistry'), isTrue);
      expect(fallback.every((s) => DentalDataFilter.isDentalSpecialization(s)), isTrue);
    });
  });

  group('DentalDataFilter — Institution filtering (Institution Type: Dental Clinic)', () {
    test('retains strictly Dental Clinic institutions (institutionType or serviceCapability) and excludes non-dental', () {
      final insts = [
        Institution(name: 'INST-00001', institutionName: 'Manila Doctors Hospital', institutionType: 'Hospital', serviceCapability: 'Tertiary'),
        Institution(name: 'INST-00002', institutionName: 'Healthway Clinic', institutionType: 'Clinic', serviceCapability: 'General Clinic'),
        Institution(name: 'INST-05001', institutionName: 'Rivas Abanto Dental Clinic', institutionType: 'Dental Clinic'),
        Institution(name: 'INST-05002', institutionName: 'Smile Care Dental', institutionType: 'Clinic', serviceCapability: 'Dental Clinic'),
        Institution(name: 'INST-05003', institutionName: 'City Dental Case', institutionType: 'dental clinic'),
      ];

      final filtered = DentalDataFilter.filterInstitutions(insts, forceDentalMode: true);
      final ids = filtered.map((i) => i.name).toList();

      expect(ids, ['INST-05001', 'INST-05002', 'INST-05003']);
      expect(ids, isNot(contains('INST-00001')));
      expect(ids, isNot(contains('INST-00002')));
    });
  });

  group('DentalDataFilter — HCP filtering (SPEC-00115, NO REGION, Dental Medicine, Dental Clinic)', () {
    test('retains imported Dental HCPs (SPEC-00115 / No Specialty + NO REGION), profiled Dentists, and Dental Clinic HCPs; excludes general doctors and deduplicates', () {
      final dentalSpecs = DentalDataFilter.fallbackDentalSpecializations();
      final specTokens = DentalDataFilter.buildDentalSpecialtyTokens(dentalSpecs);
      final dentalInsts = [
        Institution(name: 'INST-05001', institutionName: 'Rivas Abanto Clinic', institutionType: 'Dental Clinic'),
      ];
      final instTokens = DentalDataFilter.buildDentalInstitutionTokens(dentalInsts);

      final doctors = [
        // 1. Imported Dental HCP matching SPEC-00115 + NO REGION
        Hcp(
          name: 'HCP-0006136',
          firstName: 'Ana',
          lastName: 'Rivas',
          hcpType: 'HCP-TYPE-01',
          hcpPractice: 'Dispensing',
          specialties: [HcpSpecialty(hcpSpecialty: 'SPEC-00115', subSpecialty: 'SPEC-00115')],
          workplaces: [HcpWorkplace(workplace: 'INST-05001', provinceName: 'NO REGION')],
        ),
        // Duplicate parent row returned by multi-row child join -> must be deduplicated
        Hcp(
          name: 'HCP-0006136',
          firstName: 'Ana',
          lastName: 'Rivas',
          hcpType: 'HCP-TYPE-01',
          hcpPractice: 'Dispensing',
          specialties: [HcpSpecialty(hcpSpecialty: 'SPEC-00115')],
        ),
        // 2. Imported Dental HCP matched strictly by NO REGION code (2000000000)
        Hcp(
          name: 'HCP-0006200',
          firstName: 'Ben',
          lastName: 'Cruz',
          hcpType: 'HCP-TYPE-01',
          hcpPractice: 'Dispensing',
          regionName: '2000000000',
        ),
        // 3. Profiled Dental HCP updated from SPEC-00115 to General Dentistry in NCR (must stay visible!)
        Hcp(
          name: 'HCP-0006300',
          firstName: 'Clara',
          lastName: 'Dizon',
          hcpType: 'HCP-TYPE-01',
          hcpPractice: 'Prescribing',
          regionName: '1300000000',
          specialties: [HcpSpecialty(hcpSpecialty: 'General Dentistry')],
        ),
        // 4. Server-matched Dental HCP (parent list row without hydrated child arrays)
        Hcp(
          name: 'HCP-0006400',
          firstName: 'Dan',
          lastName: 'Lim',
          hcpType: 'HCP-TYPE-01',
          hcpPractice: 'Both',
        ),
        // 5. General Medicine Cardiologist (MUST BE EXCLUDED)
        Hcp(
          name: 'HCP-0000010',
          firstName: 'Elena',
          lastName: 'Santos',
          hcpType: 'HCP-TYPE-01',
          hcpPractice: 'Prescribing',
          regionName: '1300000000',
          institution: 'INST-00001',
          specialties: [HcpSpecialty(hcpSpecialty: 'Cardiology')],
          workplaces: [HcpWorkplace(workplace: 'INST-00001', provinceName: '1380600000', address: 'St. Luke Medical Center')],
        ),
      ];

      final filtered = DentalDataFilter.filterDoctors(
        doctors,
        forceDentalMode: true,
        serverMatchedHcpIdsUpper: {'HCP-0006400'},
        dentalSpecialtyTokens: specTokens,
        dentalInstitutionTokens: instTokens,
      );

      final ids = filtered.map((d) => d.name).toList();
      expect(ids, ['HCP-0006136', 'HCP-0006200', 'HCP-0006300', 'HCP-0006400']);
      expect(ids, isNot(contains('HCP-0000010')));
    });
  });
}

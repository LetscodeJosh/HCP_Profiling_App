import 'package:flutter_test/flutter_test.dart';
import 'package:hcp_profiling/app_config.dart';
import 'package:hcp_profiling/models/lookup_models.dart';
import 'package:hcp_profiling/services/specialization_filter.dart';

void main() {
  final sampleSpecs = [
    Specialization(
      name: 'SPEC-00001',
      specialty: 'Cardiology',
      specialtyGroup: 'Medicine',
      isGroup: true,
    ),
    Specialization(
      name: 'SPEC-00016',
      specialty: 'Pediatrics',
      specialtyGroup: 'Medicine',
      isGroup: true,
    ),
    Specialization(
      name: 'SPEC-00025',
      specialty: 'General Dentistry',
      specialtyGroup: 'Dental Medicine',
      isGroup: true,
    ),
    Specialization(
      name: 'SPEC-00026',
      specialty: 'Orthodontics',
      specialtyGroup: 'Dental Medicine',
      isGroup: true,
    ),
    Specialization(
      name: 'SPEC-00027',
      specialty: 'Periodontics',
      specialtyGroup: 'dental medicine',
      isGroup: true,
    ),
    Specialization(
      name: 'SPEC-00120',
      specialty: 'Cosmetic Orthodontics',
      specialtyGroup: 'Dental Medicine',
      parentSpecialization: 'SPEC-00026',
      isGroup: false,
    ),
    Specialization(
      name: 'SPEC-00034',
      specialty: 'General Practitioner',
      specialtyGroup: 'Primary Care',
      isGroup: true,
    ),
  ];

  group('SpecializationFilter unit tests', () {
    test('isDentalMedicine strictly matches Specialty Group == Dental Medicine (case-insensitive)', () {
      expect(SpecializationFilter.isDentalMedicine(sampleSpecs[0]), isFalse);
      expect(SpecializationFilter.isDentalMedicine(sampleSpecs[1]), isFalse);
      expect(SpecializationFilter.isDentalMedicine(sampleSpecs[2]), isTrue);
      expect(SpecializationFilter.isDentalMedicine(sampleSpecs[3]), isTrue);
      expect(SpecializationFilter.isDentalMedicine(sampleSpecs[4]), isTrue);
      expect(SpecializationFilter.isDentalMedicine(sampleSpecs[5]), isTrue);
      expect(SpecializationFilter.isDentalMedicine(sampleSpecs[6]), isFalse);
    });

    test('filterByGroup filters cleanly by exact specialtyGroup and preserves All', () {
      final dentalOnly = SpecializationFilter.filterByGroup(
        sampleSpecs,
        specialtyGroup: 'Dental Medicine',
      );
      expect(
        dentalOnly.map((s) => s.name).toList(),
        ['SPEC-00025', 'SPEC-00026', 'SPEC-00027', 'SPEC-00120'],
      );

      final medicineOnly = SpecializationFilter.filterByGroup(
        sampleSpecs,
        specialtyGroup: 'Medicine',
      );
      expect(medicineOnly.map((s) => s.name).toList(), ['SPEC-00001', 'SPEC-00016']);

      final all = SpecializationFilter.filterByGroup(
        sampleSpecs,
        specialtyGroup: 'All',
      );
      expect(all.length, sampleSpecs.length);
    });

    test('applyVariantScope leaves General HCP untouched and filters strictly to Dental Medicine in Dental mode', () {
      final previous = AppConfig.variant;
      addTearDown(() => AppConfig.variant = previous);

      AppConfig.variant = AppVariant.general;
      expect(SpecializationFilter.applyVariantScope(sampleSpecs).length, sampleSpecs.length);

      AppConfig.variant = AppVariant.dental;
      final dentalScoped = SpecializationFilter.applyVariantScope(sampleSpecs);
      expect(
        dentalScoped.map((s) => s.name).toList(),
        ['SPEC-00025', 'SPEC-00026', 'SPEC-00027', 'SPEC-00120'],
      );
    });

    test('LocationResolver main/sub specialty resolution works seamlessly on Dental Medicine filtered list', () {
      final dentalScoped = SpecializationFilter.applyVariantScope(
        sampleSpecs,
        forceDentalMode: true,
      );
      final mains = LocationResolver.filterMainSpecialties(dentalScoped);
      expect(
        mains.map((s) => s.name).toList(),
        ['SPEC-00025', 'SPEC-00026', 'SPEC-00027'],
      );

      final orthoParent = mains.firstWhere((s) => s.name == 'SPEC-00026');
      final subs = LocationResolver.filterSubSpecialties(dentalScoped, orthoParent);
      expect(subs.map((s) => s.name).toList(), ['SPEC-00120']);
    });
  });
}

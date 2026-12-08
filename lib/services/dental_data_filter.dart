import '../app_config.dart';
import '../models/hcp.dart';
import '../models/lookup_models.dart';

/// Dental-only scoping engine for the **HCP Nexus Dental App** (`AppVariant.dental`).
///
/// Strictly inert when [AppConfig.isDentalApp] is `false` (General HCP App),
/// guaranteeing zero impact on General HCP UAT & Production workflows.
///
/// When Dental mode is active, scopes three core masterlists strictly to
/// Dental-related data:
/// 1. **Specializations**: `SPEC-00115` (`No Specialty` imported Dental placeholder)
///    plus all `Dental Medicine` specializations (and their sub-specialties).
/// 2. **Institutions**: strictly `Institution Type == Dental Clinic` (also honoring
///    `serviceCapability == Dental Clinic` for newly proposed mobile clinics).
/// 3. **HCPs (Doctors)**: doctors connected via `HCP Specialties` (`SPEC-00115` /
///    `No Specialty` or any Dental Medicine specialization), imported Dental HCPs
///    tagged with `NO REGION` (`2000000000`), or doctors affiliated with a
///    `Dental Clinic` institution.
class DentalDataFilter {
  static const String importedDentalSpecialtyId = 'SPEC-00115';
  static const String importedDentalSpecialtyLabel = 'No Specialty';
  static const String importedDentalRegionCode = '2000000000';
  static const String importedDentalRegionLabel = 'NO REGION';
  static const String dentalClinicType = 'Dental Clinic';

  static const List<String> _dentalSpecialtyKeywords = [
    'dental',
    'dentist',
    'orthodont',
    'endodont',
    'periodont',
    'prosthodont',
    'oral and maxillofacial',
    'oral surgery',
    'pedodont',
  ];

  /// Returns `true` if [raw] represents the imported Dental placeholder region
  /// (`2000000000` / `NO REGION`).
  static bool isNoRegionValue(String? raw) {
    if (raw == null) return false;
    final norm = raw.trim().toUpperCase();
    return norm == importedDentalRegionCode || norm == importedDentalRegionLabel;
  }

  /// Returns `true` if [spec] is a Dental specialization or `SPEC-00115`.
  static bool isDentalSpecialization(
    Specialization spec, {
    Set<String>? knownDentalIdsUpper,
  }) {
    final idUpper = spec.name.trim().toUpperCase();
    final nameLower = spec.specialty.trim().toLowerCase();
    final groupLower = spec.specialtyGroup.trim().toLowerCase();
    final parentUpper = spec.parentSpecialization?.trim().toUpperCase();

    if (idUpper == importedDentalSpecialtyId) return true;
    if (nameLower == importedDentalSpecialtyLabel.toLowerCase()) return true;
    if (groupLower.contains('dental')) return true;
    if (_dentalSpecialtyKeywords.any((kw) => nameLower.contains(kw))) {
      return true;
    }
    if (parentUpper != null &&
        parentUpper.isNotEmpty &&
        knownDentalIdsUpper != null &&
        knownDentalIdsUpper.contains(parentUpper)) {
      return true;
    }
    return false;
  }

  /// Filters [all] specializations to Dental-related entries when Dental mode
  /// is active; returns [all] untouched in General HCP mode.
  static List<Specialization> filterSpecializations(
    List<Specialization> all, {
    bool? forceDentalMode,
  }) {
    final bool dentalActive = forceDentalMode ?? AppConfig.isDentalApp;
    if (!dentalActive) return all;

    // Pass 1: identify direct dental parent/standalone IDs
    final Set<String> directDentalIds = {};
    for (final spec in all) {
      if (isDentalSpecialization(spec)) {
        final id = spec.name.trim().toUpperCase();
        if (id.isNotEmpty) directDentalIds.add(id);
      }
    }

    // Pass 2: include direct matches plus any children whose parent is a Dental specialization
    return all
        .where((spec) => isDentalSpecialization(spec, knownDentalIdsUpper: directDentalIds))
        .toList();
  }

  /// Builds the exact list of `hcp_specialty` values to send in Frappe child-table
  /// `in` filters (`HCP Specialties.hcp_specialty`) so both imported `SPEC-00115`
  /// dentists and already-profiled `Dental Medicine` dentists are always returned.
  static List<String> buildServerDentalSpecialtyFilterValues(
    List<Specialization> specializations,
  ) {
    final Set<String> values = {
      importedDentalSpecialtyId,
      importedDentalSpecialtyLabel,
    };
    final dentalSpecs = filterSpecializations(specializations, forceDentalMode: true);
    for (final spec in dentalSpecs) {
      final id = spec.name.trim();
      final label = spec.specialty.trim();
      if (id.isNotEmpty) values.add(id);
      if (label.isNotEmpty) values.add(label);
    }
    return values.toList();
  }

  /// Builds case-normalized lookup tokens for in-memory specialty matching.
  static Set<String> buildDentalSpecialtyTokens(
    List<Specialization> specializations,
  ) {
    final Set<String> tokens = {
      importedDentalSpecialtyId.toLowerCase(),
      importedDentalSpecialtyLabel.toLowerCase(),
    };
    final dentalSpecs = filterSpecializations(specializations, forceDentalMode: true);
    for (final spec in dentalSpecs) {
      final id = spec.name.trim().toLowerCase();
      final label = spec.specialty.trim().toLowerCase();
      if (id.isNotEmpty) tokens.add(id);
      if (label.isNotEmpty) tokens.add(label);
    }
    return tokens;
  }

  /// Returns `true` if a raw specialty ID/label belongs to Dental (`SPEC-00115`,
  /// `No Specialty`, a known dental token, or a Dental Medicine keyword).
  static bool isDentalSpecialtyValue(
    String? raw, {
    Set<String>? dentalSpecialtyTokens,
  }) {
    if (raw == null) return false;
    final norm = raw.trim().toLowerCase();
    if (norm.isEmpty || norm == '-') return false;
    if (norm == importedDentalSpecialtyId.toLowerCase() ||
        norm == importedDentalSpecialtyLabel.toLowerCase()) {
      return true;
    }
    if (dentalSpecialtyTokens != null && dentalSpecialtyTokens.contains(norm)) {
      return true;
    }
    return _dentalSpecialtyKeywords.any((kw) => norm.contains(kw));
  }

  /// Offline fallback specializations for Dental mode when neither live server
  /// nor disk cache contains Dental specializations (mirrors Production ERPNext).
  static List<Specialization> fallbackDentalSpecializations() {
    return [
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
        specialtyGroup: 'Dental Medicine',
        isGroup: true,
      ),
      Specialization(
        name: 'SPEC-00028',
        specialty: 'Endodontics',
        specialtyGroup: 'Dental Medicine',
        isGroup: true,
      ),
      Specialization(
        name: 'SPEC-00029',
        specialty: 'Prosthodontics',
        specialtyGroup: 'Dental Medicine',
        isGroup: true,
      ),
      Specialization(
        name: 'SPEC-00030',
        specialty: 'Pediatric Dentistry',
        specialtyGroup: 'Dental Medicine',
        isGroup: true,
      ),
      Specialization(
        name: 'SPEC-00031',
        specialty: 'Oral and Maxillofacial Surgery',
        specialtyGroup: 'Dental Medicine',
        isGroup: true,
      ),
      Specialization(
        name: 'SPEC-00032',
        specialty: 'Dental Public Health',
        specialtyGroup: 'Dental Medicine',
        isGroup: true,
      ),
      Specialization(
        name: 'SPEC-00033',
        specialty: 'Dental Medicine',
        specialtyGroup: 'Dental Medicine',
        isGroup: true,
      ),
      Specialization(
        name: importedDentalSpecialtyId,
        specialty: importedDentalSpecialtyLabel,
        specialtyGroup: 'Dental Medicine',
        isGroup: false,
      ),
    ];
  }

  /// Returns `true` strictly when [inst] is a `Dental Clinic` institution.
  static bool isDentalInstitution(Institution inst) {
    final typeNorm = (inst.institutionType ?? '').trim().toLowerCase();
    final capNorm = (inst.serviceCapability ?? '').trim().toLowerCase();
    final target = dentalClinicType.toLowerCase();
    return typeNorm == target || capNorm == target;
  }

  /// Filters [all] institutions strictly to `Dental Clinic` entries when Dental
  /// mode is active; returns [all] untouched in General HCP mode.
  static List<Institution> filterInstitutions(
    List<Institution> all, {
    bool? forceDentalMode,
  }) {
    final bool dentalActive = forceDentalMode ?? AppConfig.isDentalApp;
    if (!dentalActive) return all;
    return all.where(isDentalInstitution).toList();
  }

  /// Collects case-normalized IDs and names for Dental Clinic institutions so
  /// HCP records affiliated with them can be matched offline/in-memory.
  static Set<String> buildDentalInstitutionTokens(List<Institution> institutions) {
    final Set<String> tokens = {};
    for (final inst in institutions) {
      if (!isDentalInstitution(inst)) continue;
      final id = inst.name.trim().toLowerCase();
      final label = inst.institutionName.trim().toLowerCase();
      if (id.isNotEmpty) tokens.add(id);
      if (label.isNotEmpty) tokens.add(label);
    }
    return tokens;
  }

  /// Returns `true` when [doctor] belongs to the Dental HCP dataset:
  /// - Matched via server child-table join (`HCP Specialties` using `SPEC-00115`
  ///   or Dental Medicine, or `HCP Workplaces` using `NO REGION` / `2000000000`), OR
  /// - Has an in-memory `HcpSpecialty` using `SPEC-00115` / `No Specialty` / Dental, OR
  /// - Tagged with `NO REGION` / `2000000000` (top-level or workplace province), OR
  /// - Affiliated with a `Dental Clinic` institution or dental-named workplace.
  static bool isDentalDoctor(
    Hcp doctor, {
    Set<String>? serverMatchedHcpIdsUpper,
    Set<String>? dentalSpecialtyTokens,
    Set<String>? dentalInstitutionTokens,
  }) {
    final docIdUpper = (doctor.name ?? '').trim().toUpperCase();
    if (docIdUpper.isNotEmpty &&
        serverMatchedHcpIdsUpper != null &&
        serverMatchedHcpIdsUpper.contains(docIdUpper)) {
      return true;
    }

    // 1. Check in-memory HCP Specialties (SPEC-00115 / No Specialty / Dental Medicine)
    for (final spec in doctor.specialties) {
      if (isDentalSpecialtyValue(
            spec.hcpSpecialty,
            dentalSpecialtyTokens: dentalSpecialtyTokens,
          ) ||
          isDentalSpecialtyValue(
            spec.subSpecialty,
            dentalSpecialtyTokens: dentalSpecialtyTokens,
          )) {
        return true;
      }
    }

    // 2. Check imported Dental placeholder region (NO REGION / 2000000000)
    if (isNoRegionValue(doctor.regionName) || isNoRegionValue(doctor.provinceName)) {
      return true;
    }
    for (final wp in doctor.workplaces) {
      if (isNoRegionValue(wp.provinceName)) {
        return true;
      }
    }

    // 3. Check Dental Clinic workplace / institution affiliation
    bool matchesDentalWorkplace(String? raw) {
      if (raw == null) return false;
      final norm = raw.trim().toLowerCase();
      if (norm.isEmpty) return false;
      if (dentalInstitutionTokens != null && dentalInstitutionTokens.contains(norm)) {
        return true;
      }
      return norm.contains('dental');
    }

    if (matchesDentalWorkplace(doctor.institution)) return true;
    for (final wp in doctor.workplaces) {
      if (matchesDentalWorkplace(wp.workplace) || matchesDentalWorkplace(wp.address)) {
        return true;
      }
    }

    return false;
  }

  /// Filters and deduplicates [all] doctors to Dental HCPs when Dental mode is
  /// active; returns [all] untouched in General HCP mode.
  static List<Hcp> filterDoctors(
    List<Hcp> all, {
    bool? forceDentalMode,
    Set<String>? serverMatchedHcpIdsUpper,
    Set<String>? dentalSpecialtyTokens,
    Set<String>? dentalInstitutionTokens,
  }) {
    final bool dentalActive = forceDentalMode ?? AppConfig.isDentalApp;
    if (!dentalActive) return all;

    final Set<String> seenIds = {};
    final List<Hcp> result = [];
    for (final doc in all) {
      if (!isDentalDoctor(
        doc,
        serverMatchedHcpIdsUpper: serverMatchedHcpIdsUpper,
        dentalSpecialtyTokens: dentalSpecialtyTokens,
        dentalInstitutionTokens: dentalInstitutionTokens,
      )) {
        continue;
      }
      final idUpper = (doc.name ?? '').trim().toUpperCase();
      if (idUpper.isNotEmpty) {
        if (seenIds.contains(idUpper)) continue;
        seenIds.add(idUpper);
      }
      result.add(doc);
    }
    return result;
  }
}

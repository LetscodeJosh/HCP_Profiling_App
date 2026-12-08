import '../app_config.dart';
import '../models/lookup_models.dart';

/// Institution Type filtering utilities.
///
/// Supports:
/// - Exact filtering by ERPNext `institution_type` (e.g., `Dental Clinic`).
/// - Automatic variant scoping for **HCP Nexus Dental App** (`AppVariant.dental`),
///   strictly limiting institutions to `Institution Type == Dental Clinic` while
///   leaving the General HCP App (`AppVariant.general`) 100% untouched.
class InstitutionFilter {
  static const String dentalClinicType = 'Dental Clinic';

  /// Returns `true` strictly when [inst.institutionType] equals `Dental Clinic`
  /// (case-insensitive, whitespace-trimmed).
  static bool isDentalClinic(Institution inst) {
    return (inst.institutionType ?? '').trim().toLowerCase() ==
        dentalClinicType.toLowerCase();
  }

  /// Filters [institutions] strictly by exact [institutionType] match
  /// (case-insensitive). Returns [institutions] unchanged when [institutionType]
  /// is empty or `'All'`.
  static List<Institution> filterByType(
    List<Institution> institutions, {
    required String institutionType,
  }) {
    final target = institutionType.trim().toLowerCase();
    if (target.isEmpty || target == 'all') return institutions;
    return institutions
        .where((i) => (i.institutionType ?? '').trim().toLowerCase() == target)
        .toList();
  }

  /// Applies automatic `Institution Type == Dental Clinic` scoping when running
  /// the Dental App variant (`AppConfig.isDentalApp == true`). In General HCP
  /// mode, returns [institutions] untouched.
  static List<Institution> applyVariantScope(
    List<Institution> institutions, {
    bool? forceDentalMode,
  }) {
    final bool dentalActive = forceDentalMode ?? AppConfig.isDentalApp;
    if (!dentalActive) return institutions;
    return filterByType(institutions, institutionType: dentalClinicType);
  }
}

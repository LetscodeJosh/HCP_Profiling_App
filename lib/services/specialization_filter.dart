import '../app_config.dart';
import '../models/lookup_models.dart';

/// Specialization filtering utilities by `Specialty Group` (`specialty_group`).
///
/// Supports:
/// - Exact filtering by ERPNext `specialty_group` (e.g., `Dental Medicine`).
/// - Automatic variant scoping for **HCP Nexus Dental App** (`AppVariant.dental`),
///   strictly limiting specializations to `Specialty Group == Dental Medicine`
///   while leaving the General HCP App (`AppVariant.general`) 100% untouched.
class SpecializationFilter {
  static const String dentalMedicineGroup = 'Dental Medicine';

  /// Returns `true` strictly when [spec.specialtyGroup] equals `Dental Medicine`
  /// (case-insensitive, whitespace-trimmed).
  static bool isDentalMedicine(Specialization spec) {
    return spec.specialtyGroup.trim().toLowerCase() ==
        dentalMedicineGroup.toLowerCase();
  }

  /// Filters [specializations] strictly by exact [specialtyGroup] match
  /// (case-insensitive). Returns [specializations] unchanged when
  /// [specialtyGroup] is empty or `'All'`.
  static List<Specialization> filterByGroup(
    List<Specialization> specializations, {
    required String specialtyGroup,
  }) {
    final target = specialtyGroup.trim().toLowerCase();
    if (target.isEmpty || target == 'all') return specializations;
    return specializations
        .where((s) => s.specialtyGroup.trim().toLowerCase() == target)
        .toList();
  }

  /// Applies automatic `Specialty Group == Dental Medicine` scoping when running
  /// the Dental App variant (`AppConfig.isDentalApp == true`). In General HCP
  /// mode, returns [specializations] untouched.
  static List<Specialization> applyVariantScope(
    List<Specialization> specializations, {
    bool? forceDentalMode,
  }) {
    final bool dentalActive = forceDentalMode ?? AppConfig.isDentalApp;
    if (!dentalActive) return specializations;
    return filterByGroup(specializations, specialtyGroup: dentalMedicineGroup);
  }
}

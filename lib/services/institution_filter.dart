import '../app_config.dart';
import '../models/lookup_models.dart';

/// Institution Type & Service Capability filtering utilities.
///
/// Supports:
/// - Exact filtering by ERPNext `institution_type` and `service_capability`.
/// - Automatic variant scoping for **HCP Nexus Dental App** (`AppVariant.dental`),
///   strictly limiting institutions to:
///   `Institution Type == Clinic` AND `Service Capability == Dental Clinic`
///   while leaving the General HCP App (`AppVariant.general`) 100% untouched.
class InstitutionFilter {
  static const String dentalInstitutionType = 'Clinic';
  static const String dentalServiceCapability = 'Dental Clinic';

  /// Legacy alias retained for backward compatibility; represents the Dental
  /// Service Capability label (`Dental Clinic`).
  static const String dentalClinicType = dentalServiceCapability;

  /// Canonical ERPNext REST / `frappe.client.get_list` / `frappe.client.get_count`
  /// filters for strictly Dental-scoped institutions.
  static const List<List<String>> dentalServerFilters = [
    ['institution_type', '=', dentalInstitutionType],
    ['service_capability', '=', dentalServiceCapability],
  ];

  /// Canonical ERPNext Desk ReportView (`frappe.desk.reportview.get`) filters
  /// for strictly Dental-scoped institutions.
  static const List<List<String>> dentalReportViewFilters = [
    ['Institution', 'institution_type', '=', dentalInstitutionType],
    ['Institution', 'service_capability', '=', dentalServiceCapability],
  ];

  /// Canonical ERPNext Desk Link Search (`frappe.desk.search.search_link`)
  /// filters for strictly Dental-scoped institutions.
  static const Map<String, String> dentalLinkFilters = {
    'institution_type': dentalInstitutionType,
    'service_capability': dentalServiceCapability,
  };

  /// Returns `true` strictly when [inst.institutionType] equals `Clinic`
  /// AND [inst.serviceCapability] equals `Dental Clinic`
  /// (case-insensitive, whitespace-trimmed).
  static bool isDentalClinic(Institution inst) {
    return (inst.institutionType ?? '').trim().toLowerCase() ==
            dentalInstitutionType.toLowerCase() &&
        (inst.serviceCapability ?? '').trim().toLowerCase() ==
            dentalServiceCapability.toLowerCase();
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

  /// Filters [institutions] strictly by exact [serviceCapability] match
  /// (case-insensitive). Returns [institutions] unchanged when [serviceCapability]
  /// is empty or `'All'`.
  static List<Institution> filterByCapability(
    List<Institution> institutions, {
    required String serviceCapability,
  }) {
    final target = serviceCapability.trim().toLowerCase();
    if (target.isEmpty || target == 'all') return institutions;
    return institutions
        .where((i) => (i.serviceCapability ?? '').trim().toLowerCase() == target)
        .toList();
  }

  /// Filters [institutions] strictly by both [institutionType] and
  /// [serviceCapability] (case-insensitive, whitespace-trimmed). Either filter
  /// is ignored when empty or `'All'`.
  static List<Institution> filterByTypeAndCapability(
    List<Institution> institutions, {
    String institutionType = 'All',
    String serviceCapability = 'All',
  }) {
    final typeTarget = institutionType.trim().toLowerCase();
    final capTarget = serviceCapability.trim().toLowerCase();
    final bool checkType = typeTarget.isNotEmpty && typeTarget != 'all';
    final bool checkCap = capTarget.isNotEmpty && capTarget != 'all';
    if (!checkType && !checkCap) return institutions;
    return institutions.where((i) {
      if (checkType &&
          (i.institutionType ?? '').trim().toLowerCase() != typeTarget) {
        return false;
      }
      if (checkCap &&
          (i.serviceCapability ?? '').trim().toLowerCase() != capTarget) {
        return false;
      }
      return true;
    }).toList();
  }

  /// Deduplicates [institutions] by canonical lowercase `name` (preserving order)
  /// so counts and lists never double-count case-variant IDs.
  static List<Institution> deduplicateById(List<Institution> institutions) {
    final seen = <String>{};
    final result = <Institution>[];
    for (final inst in institutions) {
      final key = inst.name.trim().toLowerCase();
      if (key.isEmpty || seen.add(key)) {
        result.add(inst);
      }
    }
    return result;
  }

  /// Applies automatic `Institution Type == Clinic` AND
  /// `Service Capability == Dental Clinic` scoping when running the Dental App
  /// variant (`AppConfig.isDentalApp == true`). In General HCP mode, returns
  /// [institutions] untouched.
  static List<Institution> applyVariantScope(
    List<Institution> institutions, {
    bool? forceDentalMode,
  }) {
    final bool dentalActive = forceDentalMode ?? AppConfig.isDentalApp;
    if (!dentalActive) return institutions;
    return deduplicateById(institutions.where(isDentalClinic).toList());
  }
}

import 'dart:collection';
import '../models/hcp.dart';
import '../models/lookup_models.dart';

/// Server-assisted and offline-resilient HCP filtering utilities for
/// Specialty Group (`Dental Medicine`) and specific `Specialization` links.
///
/// ERPNext stores HCP specialties in the child table `HCP Specialties`
/// (`hcp_specialty` -> Link to `Specialization`), while `specialty_group`
/// (`Dental Medicine`) lives on `Specialization`. This utility builds Frappe
/// REST child-table filters dynamically from live `Specialization` IDs so no
/// environment-specific `SPEC-*` IDs are ever hardcoded.
class HcpDentalFilter {
  static const String dentalMedicineGroup = 'Dental Medicine';
  static const String noSpecialtyId = 'SPEC-00115';
  static const List<String> noRegionValues = ['2000000000', 'NO REGION'];
  static const int maxIdsPerQueryChunk = 50;

  /// Extracts all unique, sorted `Specialization.name` IDs whose
  /// `specialtyGroup` matches [specialtyGroup] (case-insensitive).
  static List<String> extractSpecIdsForGroup(
    Iterable<Specialization> specializations,
    String specialtyGroup,
  ) {
    final target = specialtyGroup.trim().toLowerCase();
    if (target.isEmpty || target == 'all') return const [];
    final Set<String> seen = {};
    final List<String> result = [];
    for (final spec in specializations) {
      if (spec.specialtyGroup.trim().toLowerCase() == target) {
        final id = spec.name.trim();
        if (id.isNotEmpty && seen.add(id.toLowerCase())) {
          result.add(id);
        }
      }
    }
    result.sort();
    return result;
  }

  /// Dynamically extracts all `Specialization.name` IDs belonging to
  /// `Specialty Group == Dental Medicine`.
  static List<String> extractDentalMedicineSpecIds(
    Iterable<Specialization> specializations,
  ) {
    return extractSpecIdsForGroup(specializations, dentalMedicineGroup);
  }

  /// Collects sorted distinct `Specialty Group` names from [specializations].
  /// When [ensureDentalMedicine] is `true`, guarantees `'Dental Medicine'`
  /// appears as an option even on dev servers with zero dental records yet.
  static List<String> extractAvailableSpecialtyGroups(
    Iterable<Specialization> specializations, {
    bool ensureDentalMedicine = true,
  }) {
    final Map<String, String> byLower = {};
    for (final spec in specializations) {
      final grp = spec.specialtyGroup.trim();
      if (grp.isNotEmpty) {
        byLower.putIfAbsent(grp.toLowerCase(), () => grp);
      }
    }
    if (ensureDentalMedicine) {
      byLower.putIfAbsent(
        dentalMedicineGroup.toLowerCase(),
        () => dentalMedicineGroup,
      );
    }
    final list = byLower.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  /// Splits deduplicated non-empty IDs into safe query chunks so Frappe GET
  /// URLs never exceed URI length limits.
  static List<List<String>> chunkIds(
    Iterable<String> ids, {
    int chunkSize = maxIdsPerQueryChunk,
  }) {
    final safeChunk = chunkSize < 1 ? 1 : chunkSize;
    final Set<String> seen = {};
    final List<String> cleaned = [];
    for (final raw in ids) {
      final trimmed = raw.trim();
      if (trimmed.isNotEmpty && seen.add(trimmed.toLowerCase())) {
        cleaned.add(trimmed);
      }
    }
    if (cleaned.isEmpty) return const [];
    final List<List<String>> chunks = [];
    for (int i = 0; i < cleaned.length; i += safeChunk) {
      final end = (i + safeChunk).clamp(0, cleaned.length);
      chunks.add(cleaned.sublist(i, end));
    }
    return chunks;
  }

  /// Builds the Frappe REST child-table filter for `HCP Specialties`:
  /// `[["HCP Specialties", "hcp_specialty", "in", [...]]]`.
  /// Returns `null` when [specIds] has no non-empty IDs.
  static List<List<dynamic>>? buildSpecialtyChildFilters(
    Iterable<String> specIds,
  ) {
    final chunks = chunkIds(specIds, chunkSize: 10000);
    if (chunks.isEmpty) return null;
    return [
      ['HCP Specialties', 'hcp_specialty', 'in', chunks.first],
    ];
  }

  /// Dual child-table filter matching newly imported unprofiled Dental HCPs
  /// (`SPEC-00115` No Specialty + `NO REGION` / `2000000000` workplace province).
  static List<List<dynamic>> buildUnprofiledDentalCombinedFilters() {
    return [
      ['HCP Specialties', 'hcp_specialty', '=', noSpecialtyId],
      ['HCP Workplaces', 'province_name', 'in', noRegionValues],
    ];
  }

  /// Single child-table filter matching `HCP Specialties.hcp_specialty == SPEC-00115`.
  static List<List<dynamic>> buildNoSpecialtyFilters() {
    return [
      ['HCP Specialties', 'hcp_specialty', '=', noSpecialtyId],
    ];
  }

  /// Single child-table filter matching `HCP Workplaces.province_name in ["2000000000", "NO REGION"]`.
  static List<List<dynamic>> buildNoRegionWorkplaceFilters() {
    return [
      ['HCP Workplaces', 'province_name', 'in', noRegionValues],
    ];
  }

  /// Deduplicates raw ERPNext `HCP` JSON rows by `name` (case-insensitive),
  /// preventing duplicate cards when child-table SQL JOINs return a parent HCP
  /// once per matching specialty row.
  static List<Map<String, dynamic>> deduplicateDoctorJsonRows(
    Iterable<dynamic> rows,
  ) {
    final LinkedHashMap<String, Map<String, dynamic>> unique = LinkedHashMap();
    int unnamedCounter = 0;
    for (final raw in rows) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final name = (map['name'] ?? '').toString().trim().toLowerCase();
      final key = name.isNotEmpty ? name : '__unnamed_${unnamedCounter++}';
      unique.putIfAbsent(key, () => map);
    }
    return unique.values.toList();
  }

  static bool _isNoRegionValue(String? value) {
    if (value == null) return false;
    final norm = value.trim().toUpperCase();
    return norm == '2000000000' || norm == 'NO REGION';
  }

  /// Offline / local fallback predicate matching an [Hcp] against
  /// [targetSpecIds] (and optionally newly imported `SPEC-00115` + `NO REGION`
  /// unprofiled Dental HCPs).
  static bool matchesLocalDoctor(
    Hcp doctor, {
    required Set<String> targetSpecIdsLower,
    bool includeUnprofiledDental = false,
  }) {
    if (targetSpecIdsLower.isNotEmpty) {
      for (final s in doctor.specialties) {
        final mainLower = s.hcpSpecialty.trim().toLowerCase();
        final subLower = (s.subSpecialty ?? '').trim().toLowerCase();
        if (targetSpecIdsLower.contains(mainLower) ||
            (subLower.isNotEmpty && targetSpecIdsLower.contains(subLower))) {
          return true;
        }
      }
    }

    if (includeUnprofiledDental) {
      final hasNoSpec = doctor.specialties.any(
        (s) => s.hcpSpecialty.trim().toUpperCase() == noSpecialtyId,
      );
      if (hasNoSpec) {
        final hasNoRegion = _isNoRegionValue(doctor.provinceName) ||
            _isNoRegionValue(doctor.regionName) ||
            doctor.workplaces.any((w) => _isNoRegionValue(w.provinceName));
        if (hasNoRegion) return true;
      }
    }

    return false;
  }

  /// Filters a local/cached [doctors] list against [targetSpecIds].
  static List<Hcp> filterLocalDoctors(
    List<Hcp> doctors, {
    required Iterable<String> targetSpecIds,
    bool includeUnprofiledDental = false,
  }) {
    final targetLower = targetSpecIds
        .map((id) => id.trim().toLowerCase())
        .where((id) => id.isNotEmpty)
        .toSet();
    if (targetLower.isEmpty && !includeUnprofiledDental) {
      return const [];
    }
    return doctors
        .where(
          (doc) => matchesLocalDoctor(
            doc,
            targetSpecIdsLower: targetLower,
            includeUnprofiledDental: includeUnprofiledDental,
          ),
        )
        .toList();
  }

  /// Determines whether `DoctorMasterlistScreen` should restrict doctors to
  /// those already having an `HCP Account` or committed submission in a
  /// specific program.
  ///
  /// - In **General HCP** (`isDentalApp == false`), preserves the exact
  ///   original program-scoping behavior untouched.
  /// - In **Dental HCP** (`isDentalApp == true`), doctors are already
  ///   server-scoped to Dental HCPs, so MedReps/Managers see all Dental HCPs
  ///   (including newly imported dentists without an `HCP Account` yet), while
  ///   Admin/SFE can still narrow by selecting a specific program.
  static bool shouldApplyProgramFilter({
    required bool isDentalApp,
    required bool isAdminOrSfe,
    required String selectedAdminProgram,
    required String userProgram,
  }) {
    if (isDentalApp) {
      final prog = selectedAdminProgram.trim();
      return isAdminOrSfe && prog.isNotEmpty && prog.toLowerCase() != 'all';
    }
    final prog = userProgram.trim();
    return prog.isNotEmpty && prog.toLowerCase() != 'all';
  }
}

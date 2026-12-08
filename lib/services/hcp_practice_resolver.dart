/// Dynamic ERPNext `HCP Practice` (`hcp_practice`) option parsing, normalization,
/// and defensive dropdown resolution.
///
/// ERPNext defines `hcp_practice` as a `Select` field on `HCP` and
/// `HCP Profile Submission` (including Customize Form / Property Setter options
/// such as `Dispensing`, `Prescribing`, `Both`, `Pending`, `Not Applicable`).
/// Parsing options live from ERPNext guarantees zero hardcoded rejections when
/// new practice options are added in Form Builder / Customize Form.
class HcpPracticeResolver {
  /// Resilient fallback used strictly when offline before any live metadata
  /// cache has been primed from ERPNext.
  static const List<String> defaultFallbackOptions = [
    'Dispensing',
    'Prescribing',
    'Both',
    'Pending',
    'Not Applicable',
  ];

  /// Parses an ERPNext `Select` field `options` payload (newline-delimited
  /// string or list), stripping blank entries and deduplicating case-insensitively
  /// while preserving ERPNext's exact order and canonical capitalization.
  static List<String> parseSelectOptions(dynamic rawOptions) {
    final Iterable<dynamic> rawEntries;
    if (rawOptions is String) {
      rawEntries = rawOptions.split(RegExp(r'\r?\n'));
    } else if (rawOptions is List) {
      rawEntries = rawOptions;
    } else {
      return const [];
    }

    final Set<String> seenLower = {};
    final List<String> parsed = [];
    for (final entry in rawEntries) {
      final trimmed = (entry ?? '').toString().trim();
      if (trimmed.isEmpty) continue;
      if (seenLower.add(trimmed.toLowerCase())) {
        parsed.add(trimmed);
      }
    }
    return parsed;
  }

  /// Extracts `hcp_practice` options from a `frappe.desk.form.load.getdoctype`
  /// JSON response (`docs` list with merged Property Setter / Customize Form metadata).
  static List<String> extractPracticeOptionsFromGetDoctype(
    Map<String, dynamic> body, {
    required String doctype,
  }) {
    final docs = body['docs'];
    if (docs is! List) return const [];

    Map<String, dynamic>? targetDoc;
    for (final item in docs) {
      if (item is Map &&
          (item['name'] ?? '').toString().trim().toLowerCase() ==
              doctype.trim().toLowerCase()) {
        targetDoc = Map<String, dynamic>.from(item);
        break;
      }
    }

    if (targetDoc != null) {
      final fromTarget = _extractFromFieldsList(targetDoc['fields']);
      if (fromTarget.isNotEmpty) return fromTarget;
    }

    // Defensive scan across any returned DocType meta block if name differed
    for (final item in docs) {
      if (item is Map) {
        final fromAny = _extractFromFieldsList(item['fields']);
        if (fromAny.isNotEmpty) return fromAny;
      }
    }
    return const [];
  }

  /// Extracts `hcp_practice` options from `/api/resource/DocType/<doctype>`.
  static List<String> extractPracticeOptionsFromDocTypeResource(
    Map<String, dynamic> body,
  ) {
    final data = body['data'];
    if (data is Map) {
      return _extractFromFieldsList(data['fields']);
    }
    return const [];
  }

  static List<String> _extractFromFieldsList(dynamic fields) {
    if (fields is! List) return const [];
    for (final field in fields) {
      if (field is Map &&
          (field['fieldname'] ?? '').toString().trim() == 'hcp_practice') {
        return parseSelectOptions(field['options']);
      }
    }
    return const [];
  }

  /// Merges multiple option lists in order with case-insensitive deduplication.
  static List<String> mergeOptions(Iterable<List<String>> sources) {
    final Set<String> seenLower = {};
    final List<String> merged = [];
    for (final list in sources) {
      for (final raw in list) {
        final trimmed = raw.trim();
        if (trimmed.isEmpty) continue;
        if (seenLower.add(trimmed.toLowerCase())) {
          merged.add(trimmed);
        }
      }
    }
    return merged;
  }

  /// Resolves [raw] into a valid ERPNext `hcp_practice` string without rejecting
  /// dynamic ERPNext options (e.g. `Pending`, `Not Applicable`, or future additions).
  ///
  /// - If [raw] matches an option in [allowedOptions] case-insensitively, returns
  ///   the exact canonical capitalization from ERPNext.
  /// - If [raw] is non-empty and not in [allowedOptions] (e.g. offline/new option),
  ///   preserves [raw] trimmed rather than overwriting it with a hardcoded default.
  /// - Only falls back when [raw] is null or blank.
  static String resolveValidPractice(
    String? raw, {
    List<String> allowedOptions = const [],
    String fallback = 'Dispensing',
  }) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isNotEmpty) {
      final lower = trimmed.toLowerCase();
      for (final opt in allowedOptions) {
        if (opt.trim().toLowerCase() == lower) {
          return opt.trim();
        }
      }
      return trimmed;
    }
    if (allowedOptions.isNotEmpty) {
      return allowedOptions.first.trim();
    }
    return fallback;
  }

  /// Returns a deduplicated list guaranteed to include [currentValue] (when
  /// non-empty) so `DropdownButtonFormField` never throws a missing-item
  /// assertion when viewing/editing existing ERPNext doctors.
  static List<String> ensureOptionPresent(
    List<String> options,
    String? currentValue,
  ) {
    final base = options.isNotEmpty
        ? mergeOptions([options])
        : List<String>.from(defaultFallbackOptions);
    final curr = (currentValue ?? '').trim();
    if (curr.isEmpty) return base;
    final exists = base.any((o) => o.toLowerCase() == curr.toLowerCase());
    if (exists) return base;
    return [...base, curr];
  }

  /// Matches [currentValue] to its exact canonical element inside [options]
  /// (case-insensitive), preventing Flutter `DropdownButton` case-mismatch assertions.
  static String? matchDropdownValue(List<String> options, String? currentValue) {
    final curr = (currentValue ?? '').trim();
    if (curr.isEmpty) return null;
    for (final opt in options) {
      if (opt == curr) return opt;
    }
    final lower = curr.toLowerCase();
    for (final opt in options) {
      if (opt.toLowerCase() == lower) return opt;
    }
    return null;
  }
}

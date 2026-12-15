import '../services/app_logger.dart';
import 'dart:convert';
import 'dart:io' show File;
import 'package:flutter/services.dart' show rootBundle;

class InstitutionClassification {
  static const List<String> ownershipOptions = ['Government', 'Private'];
  static const List<String> typeOptions = ['Hospital', 'Clinic'];
  static const List<String> institutionTypeOptions = typeOptions;

  static const List<String> hospitalCapabilities = [
    'Primary',
    'Secondary',
    'Tertiary',
  ];

  static const List<String> clinicCapabilities = [
    'Baranggay Health Center',
    'Municipal Health Center',
    'Lying-In Clinic',
    'Dental Clinic',
    'General Clinic',
  ];

  static List<String> getCapabilitiesForType(String? type) {
    if (type == null) return [];
    final lower = type.trim().toLowerCase();
    if (lower == 'hospital') {
      return hospitalCapabilities;
    } else if (lower == 'clinic') {
      return clinicCapabilities;
    }
    return [];
  }
}

enum InstitutionApprovalStatus { approved, unapproved, rejected }

class InstitutionApprovalDisplay {
  final InstitutionApprovalStatus status;
  final String message;

  const InstitutionApprovalDisplay({
    required this.status,
    required this.message,
  });

  bool get isApproved => status == InstitutionApprovalStatus.approved;
  bool get isRejected => status == InstitutionApprovalStatus.rejected;
  bool get isUnapproved => status == InstitutionApprovalStatus.unapproved;
}

class InstitutionAuditLogEntry {
  final DateTime timestamp;
  final String user;
  final String role;
  final String action;
  final String? details;
  final Map<String, dynamic>? snapshot;

  InstitutionAuditLogEntry({
    required this.timestamp,
    required this.user,
    required this.role,
    required this.action,
    this.details,
    this.snapshot,
  });

  Map<String, dynamic> toJson() => {
    'timestamp': timestamp.toIso8601String(),
    'user': user,
    'role': role,
    'action': action,
    if (details != null) 'details': details,
    if (snapshot != null) 'snapshot': snapshot,
  };

  factory InstitutionAuditLogEntry.fromJson(Map<String, dynamic> json) {
    return InstitutionAuditLogEntry(
      timestamp: DateTime.tryParse(json['timestamp']?.toString() ?? '') ?? DateTime.now(),
      user: json['user']?.toString() ?? 'System',
      role: json['role']?.toString() ?? 'User',
      action: json['action']?.toString() ?? '',
      details: json['details']?.toString(),
      snapshot: json['snapshot'] != null ? Map<String, dynamic>.from(json['snapshot']) : null,
    );
  }
}

class Institution {
  final String name; // e.g. INST-00001
  final String institutionName;
  final String? regionName;
  final String? provinceName;
  final String? cityMunicipality;
  final String? barangayName;
  final String? streetAddress;
  final String? rawProvinceName;
  final String? rawCityMunicipality;
  final String? rawRegionName;
  final String? workflowState;
  final String? rejectionReason;
  final bool isCustom;
  final String? owner;
  final String? creation;
  final String? modified;
  final int? docstatus;
  final bool isResubmission;
  final String? ownership; // Government, Private
  final String? institutionType; // Hospital, Clinic
  final String? serviceCapability; // Primary, Secondary, Tertiary, Baranggay Health Center, etc.
  final int resubmissionCount; // Max 2 resubmissions allowed
  final DateTime? lastSubmittedAt; // Submission timestamp
  final DateTime? activeEditingLock; // Concurrency anti-collision active 60s edit lock
  final String? editingUser; // User currently editing the institution
  final bool requiresDsmApproval; // True if submitted along with a New HCP
  final String? linkedDoctorName; // Link to doctor if proposed during doctor profiling
  final bool isCertified; // Certified accurate and active for coverage by MedRep
  final String? certificationNote; // Formal certification note recorded for ERPNext XLSX export
  final List<InstitutionAuditLogEntry> auditTrail; // Read-only history of submissions & reviews
  final String? submittedBy; // Human-readable submitter name or email
  final String? submittedByEmail; // Canonical submitter email
  final String? program; // Program / Account under which the proposal was submitted
  final String? territory; // Territory / District code of submitter
  final bool wasUserSubmitted; // Persists true across approval even after is_proposal flips to 0

  Institution({
    required this.name,
    required this.institutionName,
    this.regionName,
    this.provinceName,
    this.cityMunicipality,
    this.barangayName,
    this.streetAddress,
    this.rawProvinceName,
    this.rawCityMunicipality,
    this.rawRegionName,
    this.workflowState,
    this.rejectionReason,
    this.isCustom = false,
    this.owner,
    this.creation,
    this.modified,
    this.docstatus,
    this.isResubmission = false,
    this.ownership,
    this.institutionType,
    this.serviceCapability,
    this.resubmissionCount = 0,
    this.lastSubmittedAt,
    this.activeEditingLock,
    this.editingUser,
    this.requiresDsmApproval = false,
    this.linkedDoctorName,
    this.isCertified = false,
    this.certificationNote,
    this.auditTrail = const [],
    this.submittedBy,
    this.submittedByEmail,
    this.program,
    this.territory,
    this.wasUserSubmitted = false,
  });

  String? get region => regionName;

  /// Exact status of the institution matching ERPNext Institution DocType workflow_state:
  /// - 'Approved' (Green)
  /// - 'Pending Approval' / 'For SFE Approval' (Amber/Orange)
  /// - 'Draft' (Red - matches ERPNext initial masterlist import / draft state)
  /// - 'Rejected' (Red)
  String get status {
    if (isRejected) return 'Rejected';
    final state = (workflowState ?? '').trim();
    if (state.isNotEmpty) {
      final lower = state.toLowerCase();
      if (lower == 'approved') return 'Approved';
      if (lower == 'pending dsm approval') return 'Pending DSM Approval';
      if (lower == 'pending approval' || lower == 'pending sfe approval' || lower == 'for sfe approval') {
        return 'For SFE Approval';
      }
      if (lower == 'draft') return 'Draft';
      if (lower.contains('reject')) return 'Rejected';
      return state;
    }
    if (docstatus == 1) return 'Approved';
    if (docstatus == 2) return 'Cancelled';
    return 'Draft';
  }

  bool get isDraft {
    if (isRejected) return false;
    final state = (workflowState ?? '').trim().toLowerCase();
    return state == 'draft' || (state.isEmpty && docstatus == 0);
  }

  bool get isRejected {
    final state = (workflowState ?? '').trim().toLowerCase();
    if (state == 'rejected' || state.contains('reject')) return true;
    if (state == 'pending approval' ||
        state == 'pending sfe approval' ||
        state == 'for sfe approval' ||
        state == 'pending dsm approval' ||
        state == 'approved' ||
        state == 'remapped') {
      return false;
    }
    if (rejectionReason != null && rejectionReason!.trim().isNotEmpty && docstatus != 1) return true;
    return false;
  }

  bool get isRemapped {
    final state = (workflowState ?? '').trim().toLowerCase();
    return state == 'remapped';
  }

  bool get isPendingApproval {
    if (isRejected) return false;
    final state = (workflowState ?? '').trim().toLowerCase();
    return state == 'pending approval' ||
        state == 'pending sfe approval' ||
        state == 'for sfe approval' ||
        state == 'pending review' ||
        state == 'proposal' ||
        state == 'pending dsm approval';
  }

  bool get isApproved {
    if (isRejected) return false;
    final state = (workflowState ?? '').trim().toLowerCase();
    return state == 'approved' || (docstatus == 1 && !isRejected);
  }

  /// True strictly for user-submitted / proposed institutions (NOT the ~1,328 baseline
  /// ERPNext masterlist imports owned by Administrator / Guest with no proposal history).
  bool get isUserSubmittedProposal {
    if (wasUserSubmitted || isCustom || isCertified || isResubmission || requiresDsmApproval) {
      return true;
    }
    if (linkedDoctorName != null && linkedDoctorName!.trim().isNotEmpty) {
      return true;
    }
    if (auditTrail.isNotEmpty) {
      return true;
    }
    const systemOwners = {'', 'administrator', 'guest', 'system', 'medrep', 'user'};
    // Admin emails that bulk-import baseline masterlist institutions (legitimate Step 2 proposals
    // submitted by Admins still pass above via wasUserSubmitted/isCustom/isCertified/auditTrail/submittedBy)
    const systemAdminImportEmails = {
      'lesantos@pims-marketing.com',
      'jptan@profinsights.biz',
      'crpineda@pims-marketing.com',
      'bsbenitez@profinsights.biz',
      'dahuinda@profinsights.biz',
      'ammiole@profinsights.biz',
    };
    final ownerNorm = (owner ?? '').trim().toLowerCase();
    final subEmailNorm = (submittedByEmail ?? '').trim().toLowerCase();
    final subByNorm = (submittedBy ?? '').trim().toLowerCase();
    if (!systemOwners.contains(ownerNorm) &&
        !systemAdminImportEmails.contains(ownerNorm) &&
        ownerNorm.contains('@')) {
      return true;
    }
    if (!systemOwners.contains(subEmailNorm) && subEmailNorm.contains('@')) return true;
    if (!systemOwners.contains(subByNorm) && subByNorm.isNotEmpty) return true;
    return false;
  }

  /// Whether this institution can be used by the MedRep for doctor profiling & coverage.
  /// Newly added institutions awaiting SFE approval (Pending Approval) and existing Draft masterlist facilities CAN be used.
  /// Only explicitly rejected facilities are prohibited until modified and resubmitted.
  bool get isApprovedForProfiling {
    if (isRejected) return false;
    return true;
  }

  /// Concurrency lock: True if submitted or actively being edited within the last 60 seconds
  bool get isCooldownActive {
    final lockTime = activeEditingLock ?? lastSubmittedAt;
    if (lockTime == null) return false;
    final diff = DateTime.now().difference(lockTime).inSeconds;
    return diff >= 0 && diff < 60;
  }

  /// Remaining seconds on the 1-minute concurrency lock
  int get cooldownRemainingSeconds {
    final lockTime = activeEditingLock ?? lastSubmittedAt;
    if (lockTime == null) return 0;
    final diff = DateTime.now().difference(lockTime).inSeconds;
    if (diff < 0) return 60;
    if (diff >= 60) return 0;
    return 60 - diff;
  }

  /// MedRep can only resubmit maximum 2 times after rejection
  bool get canResubmit => isRejected && resubmissionCount < 2;

  /// If rejected and resubmission hits 2, prompt to call SFE Specialist
  bool get requiresSfeSpecialistCall => isRejected && resubmissionCount >= 2;

  /// Prominent label for rejected institution across DocTypes
  String get rejectionDisplayLabel => (rejectionReason != null && rejectionReason!.trim().isNotEmpty)
      ? '[REJECTED INSTITUTION: ${rejectionReason!.trim()}]'
      : '[REJECTED INSTITUTION]';

  /// Dynamic note per ERPNext HCP Account standard:
  /// - Rejected: "[REJECTED INSTITUTION: <Reason>]" or "[REJECTED INSTITUTION]"
  /// - Pending / Draft / Unapproved: "this institution is not yet approved"
  /// - Certified Pending: "this institution is not yet approved (Certified accurate and active for coverage)"
  /// - Approved: "" (hidden — no banner shown once already approved)
  String get approvalStatusNote {
    if (isRejected) return rejectionDisplayLabel;
    if (isApproved) return '';
    if (isCertified || (certificationNote != null && certificationNote!.trim().isNotEmpty)) {
      return 'this institution is not yet approved (Certified accurate and active for coverage)';
    }
    return 'this institution is not yet approved';
  }

  Institution copyWith({
    String? name,
    String? institutionName,
    String? regionName,
    String? provinceName,
    String? cityMunicipality,
    String? barangayName,
    String? streetAddress,
    String? rawProvinceName,
    String? rawCityMunicipality,
    String? rawRegionName,
    String? workflowState,
    String? rejectionReason,
    bool? isCustom,
    String? owner,
    String? creation,
    String? modified,
    int? docstatus,
    bool? isResubmission,
    String? ownership,
    String? institutionType,
    String? serviceCapability,
    int? resubmissionCount,
    DateTime? lastSubmittedAt,
    DateTime? activeEditingLock,
    String? editingUser,
    bool? requiresDsmApproval,
    String? linkedDoctorName,
    bool? isCertified,
    String? certificationNote,
    List<InstitutionAuditLogEntry>? auditTrail,
    String? submittedBy,
    String? submittedByEmail,
    String? program,
    String? territory,
    bool? wasUserSubmitted,
  }) {
    return Institution(
      name: name ?? this.name,
      institutionName: institutionName ?? this.institutionName,
      regionName: regionName ?? this.regionName,
      provinceName: provinceName ?? this.provinceName,
      cityMunicipality: cityMunicipality ?? this.cityMunicipality,
      barangayName: barangayName ?? this.barangayName,
      streetAddress: streetAddress ?? this.streetAddress,
      rawProvinceName: rawProvinceName ?? this.rawProvinceName,
      rawCityMunicipality: rawCityMunicipality ?? this.rawCityMunicipality,
      rawRegionName: rawRegionName ?? this.rawRegionName,
      workflowState: workflowState ?? this.workflowState,
      rejectionReason: rejectionReason ?? this.rejectionReason,
      isCustom: isCustom ?? this.isCustom,
      owner: owner ?? this.owner,
      creation: creation ?? this.creation,
      modified: modified ?? this.modified,
      docstatus: docstatus ?? this.docstatus,
      isResubmission: isResubmission ?? this.isResubmission,
      ownership: ownership ?? this.ownership,
      institutionType: institutionType ?? this.institutionType,
      serviceCapability: serviceCapability ?? this.serviceCapability,
      resubmissionCount: resubmissionCount ?? this.resubmissionCount,
      lastSubmittedAt: lastSubmittedAt ?? this.lastSubmittedAt,
      activeEditingLock: activeEditingLock ?? this.activeEditingLock,
      editingUser: editingUser ?? this.editingUser,
      requiresDsmApproval: requiresDsmApproval ?? this.requiresDsmApproval,
      linkedDoctorName: linkedDoctorName ?? this.linkedDoctorName,
      isCertified: isCertified ?? this.isCertified,
      certificationNote: certificationNote ?? this.certificationNote,
      auditTrail: auditTrail ?? this.auditTrail,
      submittedBy: submittedBy ?? this.submittedBy,
      submittedByEmail: submittedByEmail ?? this.submittedByEmail,
      program: program ?? this.program,
      territory: territory ?? this.territory,
      wasUserSubmitted: wasUserSubmitted ?? this.wasUserSubmitted,
    );
  }

  factory Institution.fromJson(Map<String, dynamic> json) {
    final rawCity = (json['city_municipality'] ?? json['city'] ?? json['city_title'])?.toString();
    final rawProv = (json['province_name'] ?? json['province'] ?? json['province_title'])?.toString();
    final rawReg = (json['region_name'] ?? json['region'] ?? json['region_title'])?.toString();
    final docId = (json['name'] ?? '').toString().trim();
    final candidateNames = [
      json['institution_name']?.toString().trim() ?? '',
      json['label']?.toString().trim() ?? '',
      json['title']?.toString().trim() ?? '',
      json['institution']?.toString().trim() ?? '',
    ];
    final firstHumanName = candidateNames.firstWhere(
      (c) => c.isNotEmpty && !LocationResolver.isInstitutionCodeLike(c),
      orElse: () => '',
    );
    final rawInstName = firstHumanName.isNotEmpty
        ? firstHumanName
        : (candidateNames.firstWhere((c) => c.isNotEmpty, orElse: () => docId));
    
    DateTime? parsedLastSubmitted;
    if (json['last_submitted_at'] != null) {
      parsedLastSubmitted = DateTime.tryParse(json['last_submitted_at'].toString());
    } else if (json['modified'] != null) {
      parsedLastSubmitted = DateTime.tryParse(json['modified'].toString());
    }

    DateTime? parsedEditingLock;
    if (json['active_editing_lock'] != null) {
      parsedEditingLock = DateTime.tryParse(json['active_editing_lock'].toString());
    }

    List<InstitutionAuditLogEntry> parsedAuditTrail = [];
    if (json['audit_trail'] is List) {
      parsedAuditTrail = (json['audit_trail'] as List)
          .map((e) => InstitutionAuditLogEntry.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }

    final bool isPropFlag = json['is_proposal'] == 1 ||
        json['is_proposal'] == true ||
        json['is_proposal'] == '1' ||
        json['is_medrep_submission'] == 1 ||
        json['is_medrep_submission'] == true ||
        json['is_medrep_submission'] == '1';
    final int? parsedDocstatus = json['docstatus'] is int
        ? json['docstatus']
        : int.tryParse(json['docstatus']?.toString() ?? '');
    final String? rawWf = json['workflow_state']?.toString();
    final String? resolvedWf =
        ((rawWf == null || rawWf.trim().isEmpty || rawWf.trim() == 'Draft') &&
                isPropFlag &&
                parsedDocstatus != 1 &&
                parsedDocstatus != 2)
            ? 'Pending Approval'
            : rawWf;

    final String rawSubmittedBy = (json['submitted_by'] ?? '').toString().trim();
    final String rawSubmittedByEmail = (json['submitted_by_email'] ?? '').toString().trim();
    final String rawOwner = (json['owner'] ?? '').toString().trim();
    final String? resolvedOwner = (rawSubmittedByEmail.isNotEmpty &&
            (rawOwner.isEmpty ||
                rawOwner.toLowerCase() == 'administrator' ||
                rawOwner.toLowerCase() == 'guest'))
        ? rawSubmittedByEmail
        : (rawSubmittedBy.isNotEmpty &&
                (rawOwner.isEmpty ||
                    rawOwner.toLowerCase() == 'administrator' ||
                    rawOwner.toLowerCase() == 'guest'))
            ? rawSubmittedBy
            : (rawOwner.isNotEmpty ? rawOwner : null);
    final String? rawProgram = (json['program'] ?? json['account_or_program'] ?? json['custom_account_or_program'])?.toString().trim();
    final String? rawTerritory = (json['territory'] ?? json['custom_territory'])?.toString().trim();
    final bool wasSubmittedFlag = json['was_user_submitted'] == 1 ||
        json['was_user_submitted'] == true ||
        json['was_user_submitted'] == '1' ||
        isPropFlag;

    return Institution(
      name: docId,
      institutionName: LocationResolver.resolveInstitutionName(rawInstName),
      regionName: rawReg != null ? LocationResolver.resolveRegionName(rawReg) : null,
      provinceName: rawProv != null ? LocationResolver.resolveProvinceName(rawProv) : null,
      cityMunicipality: rawCity != null ? LocationResolver.resolveCityName(rawCity) : null,
      barangayName: json['barangay_name'],
      streetAddress: json['street_address'],
      rawProvinceName: rawProv,
      rawCityMunicipality: rawCity,
      rawRegionName: rawReg,
      workflowState: resolvedWf,
      rejectionReason: (json['rejection_reason'] ?? json['rejection_remarks'])?.toString(),
      isCustom: json['is_custom'] == true || json['is_custom'] == 1 || isPropFlag,
      owner: resolvedOwner,
      creation: json['creation']?.toString(),
      modified: json['modified']?.toString(),
      docstatus: parsedDocstatus,
      isResubmission: json['is_resubmission'] == 1 || json['is_resubmission'] == true || json['is_resubmission'] == '1',
      ownership: (json['ownership'] ?? json['custom_ownership'])?.toString(),
      institutionType: (json['institution_type'] ?? json['custom_institution_type'])?.toString(),
      serviceCapability: (json['service_capability'] ?? json['custom_service_capability'])?.toString(),
      resubmissionCount: json['resubmission_count'] is int ? json['resubmission_count'] : int.tryParse(json['resubmission_count']?.toString() ?? '') ?? 0,
      lastSubmittedAt: parsedLastSubmitted,
      activeEditingLock: parsedEditingLock,
      editingUser: json['editing_user']?.toString(),
      requiresDsmApproval: json['requires_dsm_approval'] == 1 || json['requires_dsm_approval'] == true || json['requires_dsm_approval'] == '1',
      linkedDoctorName: json['linked_doctor_name']?.toString(),
      isCertified: json['is_certified'] == 1 || json['is_certified'] == true || json['is_certified'] == '1' || (json['certification_note'] != null && json['certification_note'].toString().trim().isNotEmpty),
      certificationNote: (json['certification_note'] ?? json['remarks'] ?? json['custom_remarks'] ?? json['certification_remarks'])?.toString(),
      auditTrail: parsedAuditTrail,
      submittedBy: rawSubmittedBy.isNotEmpty ? rawSubmittedBy : null,
      submittedByEmail: rawSubmittedByEmail.isNotEmpty ? rawSubmittedByEmail : null,
      program: (rawProgram != null && rawProgram.isNotEmpty) ? rawProgram : null,
      territory: (rawTerritory != null && rawTerritory.isNotEmpty) ? rawTerritory : null,
      wasUserSubmitted: wasSubmittedFlag,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'institution_name': institutionName,
      if (rawRegionName != null || regionName != null) 'region_name': rawRegionName ?? regionName,
      if (rawProvinceName != null || provinceName != null) 'province_name': rawProvinceName ?? provinceName,
      if (rawCityMunicipality != null || cityMunicipality != null) 'city_municipality': rawCityMunicipality ?? cityMunicipality,
      if (barangayName != null) 'barangay_name': barangayName,
      if (streetAddress != null) 'street_address': streetAddress,
      if (workflowState != null) 'workflow_state': workflowState,
      if (rejectionReason != null) 'rejection_reason': rejectionReason,
      if (isCustom) 'is_custom': 1,
      if (owner != null) 'owner': owner,
      if (creation != null) 'creation': creation,
      if (modified != null) 'modified': modified,
      if (docstatus != null) 'docstatus': docstatus,
      if (isResubmission) 'is_resubmission': 1,
      if (ownership != null) 'ownership': ownership,
      if (institutionType != null) 'institution_type': institutionType,
      if (serviceCapability != null) 'service_capability': serviceCapability,
      'resubmission_count': resubmissionCount,
      if (lastSubmittedAt != null) 'last_submitted_at': lastSubmittedAt!.toIso8601String(),
      if (activeEditingLock != null) 'active_editing_lock': activeEditingLock!.toIso8601String(),
      if (editingUser != null) 'editing_user': editingUser,
      'requires_dsm_approval': requiresDsmApproval ? 1 : 0,
      if (linkedDoctorName != null) 'linked_doctor_name': linkedDoctorName,
      if (isCertified) 'is_certified': 1,
      if (certificationNote != null) 'certification_note': certificationNote,
      if (auditTrail.isNotEmpty) 'audit_trail': auditTrail.map((e) => e.toJson()).toList(),
      if (submittedBy != null) 'submitted_by': submittedBy,
      if (submittedByEmail != null) 'submitted_by_email': submittedByEmail,
      if (program != null) 'program': program,
      if (territory != null) 'territory': territory,
      if (wasUserSubmitted) 'was_user_submitted': 1,
    };
  }
}

class Specialization {
  final String name; // e.g. SPEC-00001
  final String specialty;
  final String specialtyGroup;
  final String? parentSpecialization;
  final bool isGroup;

  Specialization({
    required this.name,
    required this.specialty,
    required this.specialtyGroup,
    this.parentSpecialization,
    this.isGroup = false,
  });

  factory Specialization.fromJson(Map<String, dynamic> json) {
    final rawParent = json['parent_specialization']?.toString().trim();
    return Specialization(
      name: (json['name'] ?? '').toString().trim(),
      specialty: (json['specialty'] ?? '').toString().trim(),
      specialtyGroup: (json['specialty_group'] ?? '').toString().trim(),
      parentSpecialization: (rawParent != null && rawParent.isNotEmpty) ? rawParent : null,
      isGroup: json['is_group'] == 1 || json['is_group'] == true || json['is_group'] == '1',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'specialty': specialty,
      'specialty_group': specialtyGroup,
      if (parentSpecialization != null) 'parent_specialization': parentSpecialization,
      'is_group': isGroup ? 1 : 0,
    };
  }
}

class InstitutionSearchResult {
  final Institution institution;
  final bool isExactOrHighConfidenceDuplicate;
  final double matchScore;
  final String formattedLocation;

  InstitutionSearchResult({
    required this.institution,
    required this.isExactOrHighConfidenceDuplicate,
    required this.matchScore,
    required this.formattedLocation,
  });
}

class _ScoredInstitutionItem {
  final Institution institution;
  final double score;
  const _ScoredInstitutionItem(this.institution, this.score);
}

class PsgcLocation {
  final String name; // ID
  final String locationLabel;
  final String locationType; // Region, Province, City, Barangay
  final String? parentPsgcLocation;
  final String? psgcCode;
  final bool isGroup;

  PsgcLocation({
    required this.name,
    required this.locationLabel,
    required this.locationType,
    this.parentPsgcLocation,
    this.psgcCode,
    this.isGroup = false,
  });

  factory PsgcLocation.fromJson(Map<String, dynamic> json) {
    return PsgcLocation(
      name: json['name'] ?? '',
      locationLabel: json['location_label'] ?? '',
      locationType: json['location_type'] ?? '',
      parentPsgcLocation: json['parent_psgc_location'],
      psgcCode: json['psgc_code'],
      isGroup: json['is_group'] == 1 || json['is_group'] == true,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'location_label': locationLabel,
      'location_type': locationType,
      if (parentPsgcLocation != null) 'parent_psgc_location': parentPsgcLocation,
      if (psgcCode != null) 'psgc_code': psgcCode,
      'is_group': isGroup ? 1 : 0,
    };
  }
}

class HcpSurveyTemplate {
  final String name; // ID, e.g. SVY-TMP-00001
  final String templateName;
  final bool isActive;
  final String? accountOrProgram;
  final String? description;
  final int docstatus; // 0: Draft, 1: Submitted, 2: Cancelled
  final List<HcpSurveyQuestion> questions;

  HcpSurveyTemplate({
    required this.name,
    required this.templateName,
    this.isActive = true,
    this.accountOrProgram,
    this.description,
    this.docstatus = 0,
    this.questions = const [],
  });

  factory HcpSurveyTemplate.fromJson(Map<String, dynamic> json) {
    final dynamic rawActive = json['is_active'];
    final bool active = rawActive == null
        ? true
        : (rawActive == 1 ||
            rawActive == true ||
            rawActive.toString().toLowerCase() == 'true' ||
            rawActive.toString() == '1');
    final rawName = (json['name'] ?? '').toString().trim();
    final rawTitle =
        (json['template_name'] ?? json['title'] ?? rawName).toString().trim();
    final rawProgram =
        (json['account_or_program'] ?? json['program'] ?? json['account'])
            ?.toString()
            .trim();
    final int parsedDocstatus = json['docstatus'] is int
        ? json['docstatus'] as int
        : (int.tryParse('${json['docstatus'] ?? 0}') ?? 0);
    final dynamic rawQs =
        json['questions'] ?? json['survey_questions'] ?? json['table_questions'];

    final List<HcpSurveyQuestion> parsedQuestions = (rawQs is List)
        ? rawQs
            .whereType<Map>()
            .map((e) => HcpSurveyQuestion.fromJson(
                Map<String, dynamic>.from(e)))
            .where((q) => q.surveyQuestion.trim().isNotEmpty)
            .toList()
        : <HcpSurveyQuestion>[];

    // Sort by ERPNext sequence (1-based ascending) when configured, preserving idx order otherwise
    final bool hasExplicitSequence = parsedQuestions.any((q) => q.sequence > 0);
    if (hasExplicitSequence) {
      parsedQuestions.sort((a, b) {
        final aKey = a.sequence > 0 ? a.sequence : (1000000 + a.idx);
        final bKey = b.sequence > 0 ? b.sequence : (1000000 + b.idx);
        final cmp = aKey.compareTo(bKey);
        return cmp != 0 ? cmp : a.idx.compareTo(b.idx);
      });
    } else if (parsedQuestions.any((q) => q.idx > 0)) {
      parsedQuestions.sort((a, b) => a.idx.compareTo(b.idx));
    }

    return HcpSurveyTemplate(
      name: rawName,
      templateName: rawTitle.isNotEmpty ? rawTitle : rawName,
      isActive: active,
      accountOrProgram:
          (rawProgram != null && rawProgram.isNotEmpty) ? rawProgram : null,
      description: json['description']?.toString(),
      docstatus: parsedDocstatus,
      questions: parsedQuestions,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'template_name': templateName,
      'is_active': isActive ? 1 : 0,
      'docstatus': docstatus,
      if (accountOrProgram != null) 'account_or_program': accountOrProgram,
      if (description != null) 'description': description,
      'questions': questions.map((e) => e.toJson()).toList(),
    };
  }
}

/// Child table row of `HCP Survey Template` (`HCP Survey Question`, `istable=1`).
///
/// ERPNext fields:
/// - `name`: Question ID (e.g. `HCP-SVY-QST-00001`) referenced by `HCP Profile Submission Answer` & `HCP Survey Answer`
/// - `survey_question`: Human-readable question prompt
/// - `answer_type`: `Text or number/s` | `Single choice` | `Multiple choice`
/// - `required`: 0/1 Check
/// - `choices`: JSON array string (e.g. `["Choice A", "Choice B"]`)
/// - `sequence`: 1-based display order (falls back to `idx`)
class HcpSurveyQuestion {
  final String name; // ERPNext child row ID, e.g. HCP-SVY-QST-00001
  final String surveyQuestion; // Human-readable question text
  final String answerType; // Text or number/s, Single choice, Multiple choice
  final bool required;
  final List<String> choices;
  final int sequence;
  final int idx;

  HcpSurveyQuestion({
    this.name = '',
    String? surveyQuestion,
    String? question,
    String? answerType,
    String? questionType,
    this.required = false,
    List<String>? choices,
    String? options,
    this.sequence = 0,
    this.idx = 0,
  })  : surveyQuestion = (surveyQuestion ?? question ?? '').trim(),
        answerType = (answerType ?? questionType ?? 'Text or number/s').trim(),
        choices = choices ?? parseChoices(options);

  /// Backward-compatible alias for [surveyQuestion].
  String get question => surveyQuestion;

  /// Backward-compatible alias for [answerType].
  String get questionType => answerType;

  /// Canonical question identifier stored in `survey_question` on both
  /// `HCP Profile Submission Answer` and `HCP Survey Answer`.
  String get questionId => name.trim().isNotEmpty ? name.trim() : surveyQuestion;

  /// Legacy newline-formatted options string (for compatibility).
  String? get options => choices.isNotEmpty ? choices.join('\n') : null;

  bool get isSingleChoice {
    final norm = answerType.trim().toLowerCase();
    return norm == 'single choice' ||
        norm == 'single-choice' ||
        norm == 'select' ||
        norm == 'radio';
  }

  bool get isMultipleChoice {
    final norm = answerType.trim().toLowerCase();
    return norm == 'multiple choice' ||
        norm == 'multiple-choice' ||
        norm == 'multi-select' ||
        norm == 'multiselect' ||
        norm == 'multicheck' ||
        norm == 'multi check';
  }

  bool get isTextOrNumber => !isSingleChoice && !isMultipleChoice;

  /// Defensively parses ERPNext `choices` (JSON array string, List, or newline-delimited string).
  static List<String> parseChoices(dynamic raw) {
    if (raw == null) return const [];
    if (raw is List) {
      return raw
          .map((e) => e?.toString().trim() ?? '')
          .where((s) => s.isNotEmpty)
          .toList();
    }
    final str = raw.toString().trim();
    if (str.isEmpty) return const [];
    if (str.startsWith('[')) {
      try {
        final decoded = jsonDecode(str);
        if (decoded is List) {
          return decoded
              .map((e) => e?.toString().trim() ?? '')
              .where((s) => s.isNotEmpty)
              .toList();
        }
      } catch (_) {}
    }
    return str
        .split(RegExp(r'[\r\n]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  factory HcpSurveyQuestion.fromJson(Map<String, dynamic> json) {
    final rawId = (json['name'] ?? '').toString().trim();
    final rawText =
        (json['survey_question'] ?? json['question'] ?? json['question_text'] ?? json['title'] ?? '')
            .toString()
            .trim();
    final rawType =
        (json['answer_type'] ?? json['question_type'] ?? json['fieldtype'] ?? 'Text or number/s')
            .toString()
            .trim();
    final dynamic rawReq = json['required'] ?? json['reqd'] ?? json['is_required'];
    final bool isReq = rawReq == 1 ||
        rawReq == true ||
        rawReq?.toString().trim().toLowerCase() == 'true' ||
        rawReq?.toString().trim() == '1';
    final parsedChoices = parseChoices(json['choices'] ?? json['options']);
    final int parsedSeq = json['sequence'] is int
        ? json['sequence'] as int
        : (int.tryParse('${json['sequence'] ?? 0}') ?? 0);
    final int parsedIdx = json['idx'] is int
        ? json['idx'] as int
        : (int.tryParse('${json['idx'] ?? 0}') ?? 0);

    return HcpSurveyQuestion(
      name: rawId,
      surveyQuestion: rawText,
      answerType: rawType.isNotEmpty ? rawType : 'Text or number/s',
      required: isReq,
      choices: parsedChoices,
      sequence: parsedSeq,
      idx: parsedIdx,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (name.isNotEmpty) 'name': name,
      'survey_question': surveyQuestion,
      'answer_type': answerType,
      'required': required ? 1 : 0,
      if (choices.isNotEmpty) 'choices': jsonEncode(choices),
      'sequence': sequence,
      if (idx > 0) 'idx': idx,
    };
  }
}

class HcpType {
  final String name; // e.g. HCP-TYPE-01 — this is the Link value ERPNext validates
  final String typeName; // e.g. "Physician" — human-readable display label
  final String? description;

  HcpType({
    required this.name,
    required this.typeName,
    this.description,
  });

  factory HcpType.fromJson(Map<String, dynamic> json) {
    final rawName = (json['name'] ?? '').toString();
    final rawType = (json['hcp_type'] ?? json['type_name'] ?? json['hcp_type_name'] ?? json['title'])?.toString();
    String resolvedTypeName = rawType ?? '';
    if (resolvedTypeName.isEmpty || resolvedTypeName == rawName) {
      if (rawName == 'HCP-TYPE-01') {
        resolvedTypeName = 'Consultant';
      } else if (rawName == 'HCP-TYPE-02') {
        resolvedTypeName = 'Resident';
      } else if (rawName == 'HCP-TYPE-03') {
        resolvedTypeName = 'Fellow';
      } else {
        resolvedTypeName = rawName;
      }
    }
    return HcpType(
      name: rawName,
      typeName: resolvedTypeName,
      description: json['description'],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'type_name': typeName,
      if (description != null) 'description': description,
    };
  }
}

/// ERPNext `HCP Survey Response` (`istable=0`, `is_submittable=0`, `SVY-RSP-.YYYY.-.`).
///
/// Linked bi-directionally with `HCP Profile Submission`:
/// - `HCP Survey Response.hcp_profile_submission` -> `HCP Profile Submission`
/// - `HCP Profile Submission.survey_response` -> `HCP Survey Response`
/// - `HCP Survey Response.survey_template` -> `HCP Survey Template`
/// - `HCP Survey Response.survey_answers` -> Child Table `HCP Survey Answer`
class HcpSurveyResponse {
  final String? name;
  final String surveyTemplate; // Link -> HCP Survey Template
  final String hcp; // Link -> HCP (optional for New HCP before approval)
  final String? hcpProfileSubmission; // Link -> HCP Profile Submission
  final String? responseDate; // Datetime (response_date)
  final String? accountOrProgram; // Link -> Branch
  final String? respondent; // Optional metadata
  final List<HcpSurveyAnswer> surveyAnswers;

  HcpSurveyResponse({
    this.name,
    required this.surveyTemplate,
    this.hcp = '',
    this.hcpProfileSubmission,
    String? responseDate,
    String? surveyDate,
    this.accountOrProgram,
    this.respondent,
    List<HcpSurveyAnswer>? surveyAnswers,
    List<HcpSurveyAnswer>? answers,
  })  : responseDate = responseDate ?? surveyDate,
        surveyAnswers = surveyAnswers ?? answers ?? const [];

  /// Backward-compatible alias for [responseDate].
  String? get surveyDate => responseDate;

  /// Backward-compatible alias for [surveyAnswers].
  List<HcpSurveyAnswer> get answers => surveyAnswers;

  factory HcpSurveyResponse.fromJson(Map<String, dynamic> json) {
    final rawAnswers = json['survey_answers'] ?? json['answers'];
    return HcpSurveyResponse(
      name: json['name']?.toString(),
      surveyTemplate: (json['survey_template'] ?? '').toString().trim(),
      hcp: (json['hcp'] ?? '').toString().trim(),
      hcpProfileSubmission: json['hcp_profile_submission']?.toString().trim(),
      responseDate: (json['response_date'] ?? json['survey_date'])?.toString().trim(),
      accountOrProgram: json['account_or_program']?.toString().trim(),
      respondent: json['respondent']?.toString(),
      surveyAnswers: (rawAnswers is List)
          ? rawAnswers
              .whereType<Map>()
              .map((e) => HcpSurveyAnswer.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : const [],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'doctype': 'HCP Survey Response',
      if (name != null && name!.trim().isNotEmpty) 'name': name!.trim(),
      'survey_template': surveyTemplate.trim(),
      if (hcp.trim().isNotEmpty) 'hcp': hcp.trim(),
      if (hcpProfileSubmission != null && hcpProfileSubmission!.trim().isNotEmpty)
        'hcp_profile_submission': hcpProfileSubmission!.trim(),
      if (responseDate != null && responseDate!.trim().isNotEmpty)
        'response_date': responseDate!.trim(),
      if (accountOrProgram != null && accountOrProgram!.trim().isNotEmpty)
        'account_or_program': accountOrProgram!.trim(),
      'survey_answers': surveyAnswers
          .where((a) => a.surveyQuestion.trim().isNotEmpty && a.answer.trim().isNotEmpty)
          .map((e) => e.toJson())
          .toList(),
    };
  }
}

/// Child table row of `HCP Survey Response` (`HCP Survey Answer`, `istable=1`).
///
/// ERPNext fields:
/// - `survey_question` (Data, REQD): Question ID (`HCP-SVY-QST-00001`)
/// - `answer` (Data, REQD): Answer value (JSON array string for Multiple choice)
class HcpSurveyAnswer {
  final String surveyQuestion; // Question ID -> HCP Survey Question.name
  final String answer; // Answer text or JSON array string

  HcpSurveyAnswer({
    String? surveyQuestion,
    String? question,
    required this.answer,
  }) : surveyQuestion = (surveyQuestion ?? question ?? '').trim();

  /// Backward-compatible alias for [surveyQuestion].
  String get question => surveyQuestion;

  factory HcpSurveyAnswer.fromJson(Map<String, dynamic> json) {
    return HcpSurveyAnswer(
      surveyQuestion: (json['survey_question'] ?? json['question'] ?? '').toString().trim(),
      answer: (json['answer'] ?? '').toString().trim(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'doctype': 'HCP Survey Answer',
      'survey_question': surveyQuestion,
      'answer': answer,
    };
  }
}

class TerritoryInfo {
  final String name; // e.g. "BA2-05", "AD0110"
  final String territoryName; // e.g. "BA2-05", "AD0110 - Manila North"
  final String territoryManager; // e.g. "Ivy Marie Mateo (BA2-05)"
  final String? parentTerritory;
  final bool isGroup;
  final String? program;
  final String? customUserId;
  final String? customAccountOrProgram;

  TerritoryInfo({
    required this.name,
    required this.territoryName,
    required this.territoryManager,
    this.parentTerritory,
    this.isGroup = false,
    this.program,
    this.customUserId,
    this.customAccountOrProgram,
  });

  factory TerritoryInfo.fromJson(Map<String, dynamic> json) {
    final tName = (json['territory_name'] ?? json['name'] ?? '').toString().trim();
    final manager = (json['territory_manager'] ?? json['sales_person'] ?? json['manager'] ?? json['custom_territory_manager'] ?? '').toString().trim();
    final isGrp = json['is_group'] == 1 || json['is_group'] == true || json['is_group'] == '1';
    final uid = json['custom_user_id']?.toString().trim();
    final prog = (json['custom_account_or_program'] ?? json['program'] ?? json['account_or_program'])?.toString().trim();
    return TerritoryInfo(
      name: json['name'] ?? '',
      territoryName: tName.isNotEmpty ? tName : (json['name'] ?? ''),
      territoryManager: manager,
      parentTerritory: json['parent_territory']?.toString(),
      isGroup: isGrp,
      program: prog,
      customUserId: (uid != null && uid.isNotEmpty) ? uid : null,
      customAccountOrProgram: (prog != null && prog.isNotEmpty) ? prog : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'territory_name': territoryName,
      'territory_manager': territoryManager,
      if (parentTerritory != null) 'parent_territory': parentTerritory,
      'is_group': isGroup ? 1 : 0,
      if (program != null) 'program': program,
      if (customUserId != null) 'custom_user_id': customUserId,
      if (customAccountOrProgram != null) 'custom_account_or_program': customAccountOrProgram,
    };
  }
}

class ResolvedTerritory {
  final String territoryCode;
  final String territoryName;
  final String territoryManager;

  const ResolvedTerritory({
    required this.territoryCode,
    required this.territoryName,
    required this.territoryManager,
  });

  @override
  String toString() => '$territoryCode ($territoryManager)';
}


class GeographicUnit {
  final String name;
  final String code;

  const GeographicUnit(this.name, this.code);
}

/// Fully-resolved workplace location containing guaranteed non-empty fields
/// for Workplace, Region, Province, and City.
class ResolvedWorkplaceLocation {
  final String regionId;
  final String regionName;
  final String provinceId;
  final String provinceName;
  final String cityId;
  final String cityName;
  final String workplaceId;
  final String workplaceName;

  const ResolvedWorkplaceLocation({
    required this.regionId,
    required this.regionName,
    required this.provinceId,
    required this.provinceName,
    required this.cityId,
    required this.cityName,
    required this.workplaceId,
    required this.workplaceName,
  });

  @override
  String toString() => '$workplaceName ($cityName, $provinceName, $regionName)';
}

/// Centralized resolver that translates ERPNext IDs (SPEC-XXXX, INST-XXXX) and
/// PSGC numeric location codes (e.g. 0301400000 -> Bulacan) to human-readable names.
class LocationResolver {
  // In-memory dynamic registries populated from API fetches
  static final Map<String, String> _dynamicSpecialties = {};
  static final Map<String, String> _dynamicInstitutions = {};
  static final Map<String, String> _dynamicPsgcLocations = {};
  static final Map<String, String> _dynamicHcpTypes = {};

  // Structured PSGC Collections and Parent-Child Mappings (synced 1:1 with ERPNext PSGC Location tree)
  static final List<PsgcLocation> _psgcLocations = [];
  static final Map<String, PsgcLocation> _psgcById = {};
  static final Map<String, PsgcLocation> _psgcByLabelLower = {};
  static final Map<String, PsgcLocation> _psgcRegionByLabelLower = {};
  static final Map<String, PsgcLocation> _psgcProvinceByLabelLower = {};
  static final Map<String, PsgcLocation> _psgcCityByLabelLower = {};
  static final Map<String, PsgcLocation> _psgcBarangayByLabelLower = {};
  static final List<PsgcLocation> _psgcRegions = [];
  static final List<PsgcLocation> _psgcProvinces = [];
  static final List<PsgcLocation> _psgcCities = [];
  static final List<PsgcLocation> _psgcBarangays = [];
  static final Map<String, List<PsgcLocation>> _psgcProvincesByRegion = {};
  static final Map<String, List<PsgcLocation>> _psgcCitiesByProvince = {};
  static final Map<String, List<PsgcLocation>> _psgcBarangaysByCity = {};
  static final Map<String, PsgcLocation> _provinceToRegionMap = {};
  static final Map<String, PsgcLocation> _cityToProvinceMap = {};
  static final Map<String, PsgcLocation> _barangayToCityMap = {};
  static bool _isPsgcInitialized = false;

  static const Map<String, String> _staticHcpTypes = {
    'HCP-TYPE-01': 'Consultant',
    'HCP-TYPE-02': 'Resident',
    'HCP-TYPE-03': 'Fellow',
  };

  // Standard Specializations Fallback Map (complete from assets/specializations.json)
  static const Map<String, String> _staticSpecialties = {
    'SPEC-00001': 'Pathology',
    'SPEC-00002': 'Palliative Medicine',
    'SPEC-00003': 'Family Medicine',
    'SPEC-00004': 'Internal Medicine',
    'SPEC-00005': 'Anesthesiology',
    'SPEC-00006': 'Radiology',
    'SPEC-00007': 'Dermatology',
    'SPEC-00008': 'Rehabilitation Medicine',
    'SPEC-00009': 'Obstetrics and Gynecology',
    'SPEC-00010': 'Ophthalmology',
    'SPEC-00011': 'Preventive Medicine',
    'SPEC-00012': 'General Surgery',
    'SPEC-00013': 'Pediatrics',
    'SPEC-00014': 'Otolaryngology ENT',
    'SPEC-00015': 'Neurology',
    'SPEC-00016': 'Psychiatry',
    'SPEC-00017': 'Medical Genetics',
    'SPEC-00018': 'Urology',
    'SPEC-00019': 'Emergency Medicine',
    'SPEC-00020': 'Physical Medicine and Rehabilitation',
    'SPEC-00021': 'Nuclear Medicine',
    'SPEC-00022': 'Cardiology',
    'SPEC-00023': 'Plastic Surgery',
    'SPEC-00024': 'Endocrinology',
    'SPEC-00025': 'Infectious Disease',
    'SPEC-00026': 'Pulmonology',
    'SPEC-00027': 'Gastroenterology',
    'SPEC-00028': 'Nephrology',
    'SPEC-00029': 'Rheumatology',
    'SPEC-00030': 'Hematology',
    'SPEC-00031': 'Medical Oncology',
    'SPEC-00032': 'Critical Care Medicine',
    'SPEC-00033': 'Allergy and Immunology',
    'SPEC-00034': 'Geriatrics',
    'SPEC-00035': 'Pediatric Cardiology',
    'SPEC-00036': 'Pediatric Endocrinology',
    'SPEC-00037': 'Pediatric Pulmonology',
    'SPEC-00038': 'Pediatric Infectious Disease',
    'SPEC-00039': 'Pediatric Nephrology',
    'SPEC-00040': 'Pediatric Gastroenterology',
    'SPEC-00041': 'Neonatology',
    'SPEC-00042': 'Developmental Pediatrics',
    'SPEC-00043': 'Pediatric Hematology-Oncology',
    'SPEC-00045': 'Maternal-Fetal Medicine',
    'SPEC-00046': 'Gynecologic Oncology',
    'SPEC-00047': 'Reproductive Endocrinology and Infertility',
    'SPEC-00048': 'Female Pelvic Medicine and Reconstructive Surgery',
    'SPEC-00049': 'Cardiothoracic Surgery',
    'SPEC-00050': 'Neurosurgery',
    'SPEC-00051': 'Orthopedic Surgery',
    'SPEC-00052': 'Plastic and Reconstructive Surgery',
    'SPEC-00053': 'Vascular Surgery',
    'SPEC-00054': 'Pediatric Surgery',
    'SPEC-00055': 'Colorectal Surgery',
    'SPEC-00056': 'Surgical Oncology',
    'SPEC-00057': 'Trauma and Critical Care Surgery',
    'SPEC-00058': 'Sports Medicine',
    'SPEC-00059': 'Lifestyle Medicine',
    'SPEC-00060': 'Geriatric Medicine',
    'SPEC-00061': 'Critical Care',
    'SPEC-00062': 'Toxicology',
    'SPEC-00063': 'Emergency Ultrasound',
    'SPEC-00064': 'Pain Medicine',
    'SPEC-00065': 'Critical Care Medicine',
    'SPEC-00066': 'Pediatric Anesthesiology',
    'SPEC-00067': 'Dermatopathology',
    'SPEC-00068': 'Cosmetic Dermatology',
    'SPEC-00069': 'Stroke Medicine',
    'SPEC-00070': 'Epilepsy',
    'SPEC-00071': 'Movement Disorders',
    'SPEC-00072': 'Neurocritical Care',
    'SPEC-00073': 'Child and Adolescent Psychiatry',
    'SPEC-00074': 'Addiction Psychiatry',
    'SPEC-00075': 'Geriatric Psychiatry',
    'SPEC-00076': 'Interventional Radiology',
    'SPEC-00077': 'Neuroradiology',
    'SPEC-00078': 'Hematopathology',
    'SPEC-00079': 'Forensic Pathology',
    'SPEC-00080': 'Retina',
    'SPEC-00081': 'Cornea',
    'SPEC-00082': 'Pediatric Ophthalmology',
    'SPEC-00083': 'Head and Neck Surgery',
    'SPEC-00084': 'Rhinology',
    'SPEC-00085': 'Otology',
    'SPEC-00086': 'Pain Rehabilitation',
    'SPEC-00087': 'Stroke Rehabilitation',
    'SPEC-00088': 'Occupational Medicine',
    'SPEC-00089': 'Public Health',
    'SPEC-00090': 'Clinical Genetics',
    'SPEC-00091': 'Hospice Care',
    'SPEC-00092': 'PET Imaging',
    'SPEC-00093': 'Theranostics',
    'SPEC-00094': 'Sports Rehabilitation',
    'SPEC-00095': 'Pain Management',
    'SPEC-00096': 'Pediatric Urology',
    'SPEC-00097': 'Urologic Oncology',
    'SPEC-00098': 'Cosmetic Surgery',
    'SPEC-00099': 'Hand Surgery',
    'SPEC-00100': 'Burn Surgery',
    'SPEC-00101': 'General Practice',
  };

  // Standard Institutions Fallback Map (complete from assets/institutions.json)
  static const Map<String, String> _staticInstitutions = {
    'INST-00001': 'Manila Doctors Hospital',
    'INST-00002': 'Chinese General Hospital & Medical Center',
    'INST-00003': 'Medical Center Manila',
    'INST-00004': 'Our Lady of Lourdes Hospital',
    'INST-00005': 'University of Santo Tomas Hospital',
    'INST-00006': 'UP-Philippine General Hospital',
    'INST-00007': 'Metropolitan Medical Center',
    'INST-00008': 'Zagu Foods Corporation',
    'INST-00009': 'test laguna',
    'INST-00010': 'test quezon',
    'INST-00011': 'test batangas',
    'INST-00012': '(A Rural Bank), Inc., Bank Of Makati',
    'INST-00013': '(Phil) Inc, Taihei Alltech Construction',
    'INST-00014': '578 Resources Inc.',
    'INST-00015': '88 Corporate Center Condo Corp',
    'INST-00016': '8990 Housing Development Corporation',
    'INST-00017': 'A C Enterprises Inc',
    'INST-00018': '& Marketing Cooperative, Cavite Farmer\'S Feedmilling',
    'INST-00019': '2L Batangas Corporation',
    'INST-00020': '678 First Cavite Molino Boulev',
    'INST-00021': '818 East Asia Group Corp',
    'INST-00022': '88 Spa & Resorts Inc.',
    'INST-00023': 'A To Z Packaging Solution Inc.',
    'INST-00024': 'A.M. Rieta Corporation',
    'INST-00025': 'Abagatan Hotels Inc.',
    'INST-00026': '(Las Pinas District Hospital2), Doh-Ncr',
    'INST-00027': '& Development, Inc., Sta. Lucia Realty',
    'INST-00028': '21St Drive Land Corporation',
    'INST-00029': '286 Edsa Corp',
    'INST-00030': '2Blue Realty Corp.',
    'INST-00031': '456 Realty Corporation',
    'INST-00032': 'A-Jaycee Chemicals Trading Corporation',
    'INST-00033': 'Abc Philippines',
    'INST-00034': '1 Cooperative Insurance System Of The Philippines Life And General Insurance',
    'INST-00035': '101 Xavierville Condominium Corp.',
    'INST-00036': '11 Ftc Enterprises, Inc.',
    'INST-00037': '21Century Corporation',
    'INST-00038': '861 Dragonfish Restaurant',
    'INST-00039': 'A Brown Chemical Corporation',
    'INST-00040': 'A.M. Gatbonton Ventures Corporation',
    'INST-00041': 'Abenson Ventures, Inc.,',
    'INST-00042': '168 Residences Condominium Corporation',
    'INST-00043': '4Th Watch Maranatha Christian',
    'INST-00044': '8 Adriatico Condominium Corporation',
    'INST-00045': '899 Leasing Management Inc.',
    'INST-00046': 'A-Flow Properties I Corp.,',
    'INST-00047': 'Aau Real Estate & Devt Corp',
    'INST-00048': '21 Dev. Corporation',
    'INST-00049': '2K3 Industries Incorporated',
    'INST-00050': 'Academy Of Saint John, Inc., General Trias Cavite-',
    'INST-00051': 'Accuplas Int\'L. Corp.',
    'INST-00052': 'Accutech Steel & Service Ctr',
    'INST-00053': 'Ace Ayala Yakal Development Corp.',
    'INST-00054': 'Ace Landstream Inc.',
    'INST-00055': 'Ace Medical Center Sariaya Inc.',
    'INST-00056': 'Ace-Med, Inc',
    'INST-00057': 'Aci Inc.',
    'INST-00058': 'Aci, Inc. -Ali Mall 24-F',
    'INST-00059': 'Acropolis Greens Homeowners Association, Inc.',
    'INST-00060': 'Acs Manufacturing Corporation',
    'INST-00061': 'Actimed, Inc.',
    'INST-00062': 'Active Food Innovators Corp.',
    'INST-00063': 'Acuatico Beach Resort',
    'INST-00064': 'Ad-Drugstel Pharmaceutical Lab',
    'INST-00065': 'Adampak & Print (Phils.) Inc.',
    'INST-00066': 'Adamson Ozanam Educational Institutions, Inc.',
    'INST-00067': 'Admiral Realty Company, Inc.',
    'INST-00068': 'Advanced Medical Systems Inc',
    'INST-00069': 'Advanced Molding Co Inc.',
    'INST-00070': 'Advantek, Llc',
    'INST-00071': 'Adventist Int\'L Inst Advnc St',
    'INST-00072': 'Afp Finance Center Multi-Purpose Cooperative',
    'INST-00073': 'Afp Savings & Loan Asso Inc',
    'INST-00074': 'Agc Bakeries Inc.',
    'INST-00075': 'Agoncillo - Ice Plant',
    'INST-00076': 'Agri Pacific Corporation',
    'INST-00077': 'Agri Specialist, Inc.',
    'INST-00078': 'Agro Azienda Inc.',
    'INST-00079': 'Ahnex Builders And Ready Mix Corporation',
    'INST-00080': 'Aic Center Inc',
    'INST-00081': 'Aic Realty Corporation',
    'INST-00082': 'Aim High Tolling Solutions Inc.,',
    'INST-00083': 'Air Link International Aviation College, Inc.',
    'INST-00084': 'Air Material Wing Sav & Loan',
    'INST-00085': 'Air Water Philippines, Inc.',
    'INST-00086': 'Airline Pilots Asso Of The Phi',
    'INST-00087': 'Airspeed International Corp.',
    'INST-00088': 'Ajax Trading Corp.',
    'INST-00089': 'Aji-No Chinmi-Co., Inc.',
    'INST-00090': 'Al Frontera De Taal, Lakestore Activity Pt., Inc.',
    'INST-00091': 'Alabang Commercial Corporation (Atc Corp Center)',
    'INST-00092': 'Alabang Golf And Country Club',
    'INST-00093': 'Alabang Medical Center, Inc.',
    'INST-00094': 'Alabenso Marketing Co.',
    'INST-00095': 'Alaska Land, Inc.',
    'INST-00096': 'Alc Realty Development Corp',
    'INST-00097': 'Alcos Global Corporation',
    'INST-00098': 'Ale Builders Construction And Development Corporation',
    'INST-00099': 'Alfamart Trading Phil. Inc.',
    'INST-00100': 'Alfredo C Ramos (Natl Bkstore)',
    'INST-00101': 'All Homes Corporation',
    'INST-00102': 'All Year Home Products, Inc.',
    'INST-00103': 'Allgemeine Bau Chemie Phil Inc',
    'INST-00104': 'Alliance Packaging Lti Corp.',
    'INST-00105': 'Allied Botanical Corp #2',
    'INST-00106': 'Allied Care Experts (Ace) Inc.',
    'INST-00107': 'Allied Pacific Packaging Solutions Corporation',
    'INST-00108': 'Allied Wires & Cables Corp',
    'INST-00109': 'Alltech Contractors Inc',
    'INST-00110': 'Allysum Realty Corp',
    'INST-00111': 'Almazora Motors Corp',
    'INST-00112': 'Alngoc Corp.',
  };

  // Standard Philippine Provinces Map
  static const List<GeographicUnit> standardProvinces = [
    GeographicUnit('Ilocos Norte', '0102800000'),
    GeographicUnit('Ilocos Sur', '0102900000'),
    GeographicUnit('La Union', '0103300000'),
    GeographicUnit('Pangasinan', '0105500000'),
    GeographicUnit('Batanes', '0200900000'),
    GeographicUnit('Cagayan', '0201500000'),
    GeographicUnit('Isabela', '0203100000'),
    GeographicUnit('Nueva Vizcaya', '0205000000'),
    GeographicUnit('Quirino', '0205700000'),
    GeographicUnit('Bataan', '0300800000'),
    GeographicUnit('Bulacan', '0301400000'),
    GeographicUnit('Nueva Ecija', '0304900000'),
    GeographicUnit('Pampanga', '0305400000'),
    GeographicUnit('Tarlac', '0306900000'),
    GeographicUnit('Zambales', '0307100000'),
    GeographicUnit('Aurora', '0307700000'),
    GeographicUnit('Batangas', '0401000000'),
    GeographicUnit('Cavite', '0402100000'),
    GeographicUnit('Laguna', '0403400000'),
    GeographicUnit('Quezon', '0405600000'),
    GeographicUnit('Rizal', '0405800000'),
    GeographicUnit('Marinduque', '1704000000'),
    GeographicUnit('Occidental Mindoro', '1705100000'),
    GeographicUnit('Oriental Mindoro', '1705200000'),
    GeographicUnit('Palawan', '1705300000'),
    GeographicUnit('Romblon', '1705900000'),
    GeographicUnit('Albay', '0500500000'),
    GeographicUnit('Camarines Norte', '0501600000'),
    GeographicUnit('Camarines Sur', '0501700000'),
    GeographicUnit('Catanduanes', '0502000000'),
    GeographicUnit('Masbate', '0504100000'),
    GeographicUnit('Sorsogon', '0506200000'),
    GeographicUnit('Aklan', '0600400000'),
    GeographicUnit('Antique', '0600600000'),
    GeographicUnit('Capiz', '0601900000'),
    GeographicUnit('Guimaras', '0607900000'),
    GeographicUnit('Iloilo', '0603000000'),
    GeographicUnit('Bohol', '0701200000'),
    GeographicUnit('Cebu', '0702200000'),
    GeographicUnit('Negros Occidental', '1804500000'),
    GeographicUnit('Negros Oriental', '1804600000'),
    GeographicUnit('Siquijor', '1806100000'),
    GeographicUnit('Eastern Samar', '0802600000'),
    GeographicUnit('Leyte', '0803700000'),
    GeographicUnit('Northern Samar', '0804800000'),
    GeographicUnit('Samar', '0806000000'),
    GeographicUnit('Southern Leyte', '0806400000'),
    GeographicUnit('Biliran', '0807800000'),
    GeographicUnit('Zamboanga del Norte', '0907200000'),
    GeographicUnit('Zamboanga del Sur', '0907300000'),
    GeographicUnit('Zamboanga Sibugay', '0908300000'),
    GeographicUnit('Bukidnon', '1001300000'),
    GeographicUnit('Camiguin', '1001800000'),
    GeographicUnit('Lanao del Norte', '1003500000'),
    GeographicUnit('Misamis Occidental', '1004200000'),
    GeographicUnit('Misamis Oriental', '1004300000'),
    GeographicUnit('Davao de Oro', '1108200000'),
    GeographicUnit('Davao del Norte', '1102300000'),
    GeographicUnit('Davao del Sur', '1102400000'),
    GeographicUnit('Davao Occidental', '1108600000'),
    GeographicUnit('Davao Oriental', '1102500000'),
    GeographicUnit('Cotabato', '1204700000'),
    GeographicUnit('South Cotabato', '1206300000'),
    GeographicUnit('Sultan Kudarat', '1206500000'),
    GeographicUnit('Sarangani', '1208000000'),
    GeographicUnit('Agusan del Norte', '1600200000'),
    GeographicUnit('Agusan del Sur', '1600300000'),
    GeographicUnit('Dinagat Islands', '1608500000'),
    GeographicUnit('Surigao del Norte', '1606700000'),
    GeographicUnit('Surigao del Sur', '1606800000'),
    GeographicUnit('Basilan', '1900700000'),
    GeographicUnit('Lanao del Sur', '1903600000'),
    GeographicUnit('Maguindanao', '1903800000'),
    GeographicUnit('Maguindanao del Norte', '1908700000'),
    GeographicUnit('Maguindanao del Sur', '1908800000'),
    GeographicUnit('Sulu', '1906600000'),
    GeographicUnit('Tawi-Tawi', '1907000000'),
    GeographicUnit('Abra', '1400100000'),
    GeographicUnit('Apayao', '1408100000'),
    GeographicUnit('Benguet', '1401100000'),
    GeographicUnit('Ifugao', '1402700000'),
    GeographicUnit('Kalinga', '1403200000'),
    GeographicUnit('Mountain Province', '1404400000'),
    GeographicUnit('Metro Manila-Caloocan', '1380100000'),
    GeographicUnit('Metro Manila-Las Piñas', '1380200000'),
    GeographicUnit('Metro Manila-Makati', '1380300000'),
    GeographicUnit('Metro Manila-Malabon', '1380400000'),
    GeographicUnit('Metro Manila-Mandaluyong', '1380500000'),
    GeographicUnit('Metro Manila-Manila', '1380600000'),
    GeographicUnit('Metro Manila-Marikina', '1380700000'),
    GeographicUnit('Metro Manila-Muntinlupa', '1380800000'),
    GeographicUnit('Metro Manila-Navotas', '1380900000'),
    GeographicUnit('Metro Manila-Parañaque', '1381000000'),
    GeographicUnit('Metro Manila-Pasay', '1381100000'),
    GeographicUnit('Metro Manila-Pasig', '1381200000'),
    GeographicUnit('Metro Manila-Quezon City', '1381300000'),
    GeographicUnit('Metro Manila-San Juan', '1381400000'),
    GeographicUnit('Metro Manila-Taguig', '1381500000'),
    GeographicUnit('Metro Manila-Valenzuela', '1381600000'),
    GeographicUnit('Metro Manila-Pateros', '1381701000'),
    GeographicUnit('NO PROVINCE', '2000700000'),
  ];

  static const List<GeographicUnit> standardRegions = [
    GeographicUnit('Region I (Ilocos Region)', '0100000000'),
    GeographicUnit('Region II (Cagayan Valley)', '0200000000'),
    GeographicUnit('Region III (Central Luzon)', '0300000000'),
    GeographicUnit('Region IV-A (CALABARZON)', '0400000000'),
    GeographicUnit('Region V (Bicol Region)', '0500000000'),
    GeographicUnit('Region VI (Western Visayas)', '0600000000'),
    GeographicUnit('Region VII (Central Visayas)', '0700000000'),
    GeographicUnit('Region VIII (Eastern Visayas)', '0800000000'),
    GeographicUnit('Region IX (Zamboanga Peninsula)', '0900000000'),
    GeographicUnit('Region X (Northern Mindanao)', '1000000000'),
    GeographicUnit('Region XI (Davao Region)', '1100000000'),
    GeographicUnit('Region XII (SOCCSKSARGEN)', '1200000000'),
    GeographicUnit('NCR', '1300000000'),
    GeographicUnit('CAR', '1400000000'),
    GeographicUnit('Region XIII (Caraga)', '1600000000'),
    GeographicUnit('MIMAROPA Region', '1700000000'),
    GeographicUnit('Negros Island Region (NIR)', '1800000000'),
    GeographicUnit('BARMM', '1900000000'),
    GeographicUnit('NO REGION', '2000000000'),
  ];

  static const List<GeographicUnit> standardCities = [
    // NCR / Metro Manila
    GeographicUnit('City of Manila', '1380600000'),
    GeographicUnit('Ermita, Manila', '1380608000'),
    GeographicUnit('Binondo, Manila', '1380602000'),
    GeographicUnit('Quiapo, Manila', '1380603000'),
    GeographicUnit('San Nicolas, Manila', '1380604000'),
    GeographicUnit('Santa Cruz, Manila', '1380605000'),
    GeographicUnit('Sampaloc, Manila', '1380606000'),
    GeographicUnit('San Miguel, Manila', '1380607000'),
    GeographicUnit('Intramuros, Manila', '1380609000'),
    GeographicUnit('Malate, Manila', '1380610000'),
    GeographicUnit('Paco, Manila', '1380611000'),
    GeographicUnit('Pandacan, Manila', '1380612000'),
    GeographicUnit('Port Area, Manila', '1380613000'),
    GeographicUnit('Santa Ana, Manila', '1380614000'),
    GeographicUnit('Tondo, Manila', '1380601000'),
    GeographicUnit('Caloocan City', '1380100000'),
    GeographicUnit('Las Piñas City', '1380200000'),
    GeographicUnit('Makati City', '1380300000'),
    GeographicUnit('Malabon City', '1380400000'),
    GeographicUnit('Mandaluyong City', '1380500000'),
    GeographicUnit('Marikina City', '1380700000'),
    GeographicUnit('Muntinlupa City', '1380800000'),
    GeographicUnit('Navotas City', '1380900000'),
    GeographicUnit('Parañaque City', '1381000000'),
    GeographicUnit('Pasay City', '1381100000'),
    GeographicUnit('Pasig City', '1381200000'),
    GeographicUnit('Quezon City', '1381300000'),
    GeographicUnit('San Juan City', '1381400000'),
    GeographicUnit('Taguig City', '1381500000'),
    GeographicUnit('Valenzuela City', '1381600000'),
    GeographicUnit('Pateros', '1381701000'),
    // Cavite
    GeographicUnit('General Trias', '0402123000'),
    GeographicUnit('Bacoor', '0402102000'),
    GeographicUnit('Cavite City', '0402105000'),
    GeographicUnit('Dasmariñas', '0402106000'),
    GeographicUnit('Imus', '0402111000'),
    GeographicUnit('Tagaytay', '0402119000'),
    GeographicUnit('Tanza', '0402120000'),
    GeographicUnit('Kawit', '0402114000'),
    GeographicUnit('Silang', '0402118000'),
    GeographicUnit('Rosario', '0402117000'),
    GeographicUnit('Carmona', '0402113000'),
    GeographicUnit('Alfonso', '0402101000'),
    GeographicUnit('Amadeo', '0402103000'),
    GeographicUnit('General Emilio Aguinaldo', '0402107000'),
    GeographicUnit('General Mariano Alvarez', '0402108000'),
    GeographicUnit('Indang', '0402109000'),
    GeographicUnit('Magallanes', '0402112000'),
    GeographicUnit('Maragondon', '0402113000'),
    GeographicUnit('Mendez', '0402115000'),
    GeographicUnit('Naic', '0402116000'),
    GeographicUnit('Noveleta', '0402110000'),
    GeographicUnit('Ternate', '0402121000'),
    GeographicUnit('Trece Martires', '0402122000'),
    // Laguna
    GeographicUnit('Biñan', '0403403000'),
    GeographicUnit('Cabuyao', '0403404000'),
    GeographicUnit('Calamba', '0403405000'),
    GeographicUnit('San Pablo City', '0403424000'),
    GeographicUnit('San Pedro', '0403425000'),
    GeographicUnit('Santa Rosa', '0403427000'),
    GeographicUnit('Santa Cruz', '0403426000'),
    GeographicUnit('Los Baños', '0403418000'),
    GeographicUnit('Alaminos', '0403401000'),
    GeographicUnit('Bay', '0403402000'),
    GeographicUnit('Calauan', '0403406000'),
    GeographicUnit('Cavinti', '0403407000'),
    GeographicUnit('Famy', '0403408000'),
    GeographicUnit('Kalayaan', '0403409000'),
    GeographicUnit('Liliw', '0403410000'),
    GeographicUnit('Luisiana', '0403411000'),
    GeographicUnit('Lumban', '0403412000'),
    GeographicUnit('Mabitac', '0403413000'),
    GeographicUnit('Magdalena', '0403414000'),
    GeographicUnit('Majayjay', '0403415000'),
    GeographicUnit('Nagcarlan', '0403416000'),
    GeographicUnit('Paete', '0403417000'),
    GeographicUnit('Pagsanjan', '0403419000'),
    GeographicUnit('Pakil', '0403420000'),
    GeographicUnit('Pangil', '0403421000'),
    GeographicUnit('Pila', '0403422000'),
    GeographicUnit('Rizal', '0403423000'),
    GeographicUnit('Siniloan', '0403428000'),
    GeographicUnit('Victoria', '0403429000'),
    GeographicUnit('Santa Maria', '0403430000'),
    // Batangas
    GeographicUnit('Batangas City', '0401005000'),
    GeographicUnit('Lipa City', '0401019000'),
    GeographicUnit('Tanauan City', '0401030000'),
    GeographicUnit('Santo Tomas', '0401027000'),
    GeographicUnit('Agoncillo', '0401001000'),
    GeographicUnit('Alitagtag', '0401002000'),
    GeographicUnit('Balayan', '0401003000'),
    GeographicUnit('Balete', '0401004000'),
    GeographicUnit('Bauan', '0401006000'),
    GeographicUnit('Calaca', '0401007000'),
    GeographicUnit('Calatagan', '0401008000'),
    GeographicUnit('Cuenca', '0401009000'),
    GeographicUnit('Ibaan', '0401010000'),
    GeographicUnit('Laurel', '0401011000'),
    GeographicUnit('Lemery', '0401012000'),
    GeographicUnit('Lian', '0401013000'),
    GeographicUnit('Lobo', '0401014000'),
    GeographicUnit('Mabini', '0401015000'),
    GeographicUnit('Malvar', '0401016000'),
    GeographicUnit('Mataasnakahoy', '0401017000'),
    GeographicUnit('Nasugbu', '0401018000'),
    GeographicUnit('Padre Garcia', '0401020000'),
    GeographicUnit('Rosario', '0401021000'),
    GeographicUnit('San Jose', '0401022000'),
    GeographicUnit('San Juan', '0401023000'),
    GeographicUnit('San Luis', '0401024000'),
    GeographicUnit('San Nicolas', '0401025000'),
    GeographicUnit('San Pascual', '0401026000'),
    GeographicUnit('Santa Teresita', '0401028000'),
    GeographicUnit('Taal', '0401029000'),
    GeographicUnit('Taysan', '0401031000'),
    GeographicUnit('Tingloy', '0401032000'),
    GeographicUnit('Tuy', '0401033000'),
    // Quezon
    GeographicUnit('Lucena City', '0405624000'),
    GeographicUnit('Tayabas City', '0405641000'),
    GeographicUnit('Sariaya', '0405637000'),
    GeographicUnit('Candelaria', '0405611000'),
    GeographicUnit('Tiaong', '0405642000'),
    GeographicUnit('Pagbilao', '0405629000'),
    GeographicUnit('Lucban', '0405623000'),
    GeographicUnit('Mauban', '0405626000'),
    // Rizal
    GeographicUnit('Antipolo City', '0405802000'),
    GeographicUnit('Angono', '0405801000'),
    GeographicUnit('Baras', '0405803000'),
    GeographicUnit('Binangonan', '0405804000'),
    GeographicUnit('Cainta', '0405805000'),
    GeographicUnit('Cardona', '0405806000'),
    GeographicUnit('Jala-jala', '0405807000'),
    GeographicUnit('Rodriguez (Montalban)', '0405808000'),
    GeographicUnit('Morong', '0405809000'),
    GeographicUnit('Pililla', '0405810000'),
    GeographicUnit('San Mateo', '0405811000'),
    GeographicUnit('Tanay', '0405812000'),
    GeographicUnit('Taytay', '0405813000'),
    GeographicUnit('Teresa', '0405814000'),
    // Bulacan
    GeographicUnit('Malolos City', '0301401000'),
    GeographicUnit('Meycauayan City', '0301402000'),
    GeographicUnit('San Jose del Monte City', '0301403000'),
    GeographicUnit('Marilao', '0301404000'),
    GeographicUnit('Santa Maria', '0301405000'),
    GeographicUnit('Baliuag', '0301406000'),
    GeographicUnit('Bocaue', '0301407000'),
    GeographicUnit('Guiguinto', '0301408000'),
    GeographicUnit('Plaridel', '0301409000'),
    GeographicUnit('Balagtas', '0301410000'),
    GeographicUnit('Bulakan', '0301411000'),
    GeographicUnit('Bustos', '0301412000'),
    GeographicUnit('Calumpit', '0301413000'),
    GeographicUnit('Hagonoy', '0301414000'),
    GeographicUnit('Norzagaray', '0301415000'),
    GeographicUnit('Pandi', '0301416000'),
    GeographicUnit('Paombong', '0301417000'),
    GeographicUnit('Pulilan', '0301418000'),
    GeographicUnit('San Ildefonso', '0301419000'),
    GeographicUnit('San Miguel', '0301420000'),
    GeographicUnit('San Rafael', '0301421000'),
    // Pampanga
    GeographicUnit('Angeles City', '0305401000'),
    GeographicUnit('City of San Fernando', '0305402000'),
    GeographicUnit('Mabalacat City', '0305403000'),
    GeographicUnit('Guagua', '0305404000'),
    GeographicUnit('Lubao', '0305405000'),
    GeographicUnit('Mexico', '0305406000'),
    // Major Visayas & Mindanao Cities
    GeographicUnit('Cebu City', '0702217000'),
    GeographicUnit('Mandaue City', '0702230000'),
    GeographicUnit('Lapu-Lapu City', '0702226000'),
    GeographicUnit('Davao City', '1102404000'),
    GeographicUnit('Iloilo City', '0603010000'),
    GeographicUnit('Bacolod City', '1830200000'),
    GeographicUnit('Cagayan de Oro City', '1004305000'),
    GeographicUnit('Zamboanga City', '0907332000'),
    GeographicUnit('General Santos City', '1206303000'),
    GeographicUnit('Baguio City', '1401102000'),
    GeographicUnit('Laoag City', '0102812000'),
    GeographicUnit('Vigan City', '0102921000'),
    GeographicUnit('NO CITY', '2090101000'),
  ];

  // Dynamic registration methods
  static void registerSpecializations(Iterable<Specialization> list) {
    for (var s in list) {
      if (s.name.isNotEmpty && s.specialty.isNotEmpty) {
        _dynamicSpecialties[s.name] = s.specialty;
        _dynamicSpecialties[s.name.toLowerCase()] = s.specialty;
      }
    }
  }

  static void clearDynamicInstitutions() {
    _dynamicInstitutions.clear();
  }

  /// Replaces a temporary offline institution ID (`OFFLINE-INST-...`) with the live ERPNext ID.
  static void replaceDynamicInstitutionId(String oldId, Institution replacement) {
    if (oldId.isNotEmpty) {
      _dynamicInstitutions.remove(oldId);
      _dynamicInstitutions.remove(oldId.toLowerCase());
      _dynamicInstitutions.remove(oldId.toUpperCase());
    }
    if (replacement.name.isNotEmpty && replacement.institutionName.isNotEmpty) {
      _dynamicInstitutions[replacement.name] = replacement.institutionName;
      _dynamicInstitutions[replacement.name.toLowerCase()] = replacement.institutionName;
      _dynamicInstitutions[replacement.name.toUpperCase()] = replacement.institutionName;
    }
  }

  static void registerInstitutions(Iterable<Institution> list) {
    if (list.length > 50) {
      _dynamicInstitutions.clear();
    }
    for (var i in list) {
      if (i.name.isNotEmpty &&
          i.institutionName.isNotEmpty &&
          !isInstitutionCodeLike(i.institutionName)) {
        _dynamicInstitutions[i.name] = i.institutionName;
        _dynamicInstitutions[i.name.toLowerCase()] = i.institutionName;
        _dynamicInstitutions[i.name.toUpperCase()] = i.institutionName;
      }
    }
  }

  /// Additively registers institution ID -> human name mappings without clearing
  /// existing entries (safe for resolving non-filtered IDs in Dental mode).
  static void registerInstitutionNamesAdditive(Iterable<Institution> list) {
    for (final i in list) {
      if (i.name.isNotEmpty &&
          i.institutionName.isNotEmpty &&
          !isInstitutionCodeLike(i.institutionName)) {
        _dynamicInstitutions[i.name] = i.institutionName;
        _dynamicInstitutions[i.name.toLowerCase()] = i.institutionName;
        _dynamicInstitutions[i.name.toUpperCase()] = i.institutionName;
      }
    }
  }

  static void registerPsgcLocations(Iterable<PsgcLocation> list) {
    final incoming = list.toList();
    if (incoming.isEmpty) return;

    // Ensure NO BARANGAY (2090101002) is always registered whenever NO CITY (2090101000) is present
    final bool hasNoCity = incoming.any((p) => p.name.trim() == '2090101000');
    final bool hasNoBarangay = incoming.any((p) => p.name.trim() == '2090101002');
    if (hasNoCity && !hasNoBarangay && !_psgcById.containsKey('2090101002')) {
      incoming.add(PsgcLocation(
        name: '2090101002',
        locationLabel: 'NO BARANGAY',
        locationType: 'Barangay',
        parentPsgcLocation: '2090101000',
        psgcCode: '2090101002',
        isGroup: false,
      ));
    }

    for (var rawLoc in incoming) {
      final cleanName = rawLoc.name.trim();
      final label = rawLoc.locationLabel.trim();
      if (cleanName.isEmpty || label.isEmpty) continue;

      final p = PsgcLocation(
        name: cleanName,
        locationLabel: label,
        locationType: rawLoc.locationType.trim(),
        parentPsgcLocation: rawLoc.parentPsgcLocation?.trim(),
        psgcCode: rawLoc.psgcCode?.trim(),
        isGroup: rawLoc.isGroup,
      );

      final existing = _psgcById[p.name];
      final oldParent = existing?.parentPsgcLocation;

      _dynamicPsgcLocations[p.name] = label;
      _dynamicPsgcLocations[p.name.toLowerCase()] = label;
      if (p.psgcCode != null && p.psgcCode!.isNotEmpty) {
        _dynamicPsgcLocations[p.psgcCode!] = label;
        _dynamicPsgcLocations[p.psgcCode!.toLowerCase()] = label;
      }

      _psgcById[p.name] = p;
      _psgcByLabelLower[label.toLowerCase()] = p;
      if (p.psgcCode != null && p.psgcCode!.isNotEmpty) {
        _psgcById[p.psgcCode!] = p;
      }

      final locIdx = _psgcLocations.indexWhere((loc) => loc.name == p.name);
      if (locIdx >= 0) {
        _psgcLocations[locIdx] = p;
      } else {
        _psgcLocations.add(p);
      }

      final type = p.locationType.toLowerCase();
      if (type == 'region') {
        _psgcRegionByLabelLower[label.toLowerCase()] = p;
        final idx = _psgcRegions.indexWhere((r) => r.name == p.name);
        if (idx >= 0) {
          _psgcRegions[idx] = p;
        } else {
          _psgcRegions.add(p);
        }
      } else if (type == 'province') {
        _psgcProvinceByLabelLower[label.toLowerCase()] = p;
        final idx = _psgcProvinces.indexWhere((pr) => pr.name == p.name);
        if (idx >= 0) {
          _psgcProvinces[idx] = p;
        } else {
          _psgcProvinces.add(p);
        }
        if (oldParent != null && oldParent.isNotEmpty && oldParent != p.parentPsgcLocation) {
          _psgcProvincesByRegion[oldParent]?.removeWhere((pr) => pr.name == p.name);
        }
        if (p.parentPsgcLocation != null && p.parentPsgcLocation!.isNotEmpty) {
          final bucket = _psgcProvincesByRegion.putIfAbsent(p.parentPsgcLocation!, () => []);
          final bIdx = bucket.indexWhere((pr) => pr.name == p.name);
          if (bIdx >= 0) {
            bucket[bIdx] = p;
          } else {
            bucket.add(p);
          }
        }
      } else if (type == 'city') {
        _psgcCityByLabelLower[label.toLowerCase()] = p;
        final idx = _psgcCities.indexWhere((c) => c.name == p.name);
        if (idx >= 0) {
          _psgcCities[idx] = p;
        } else {
          _psgcCities.add(p);
        }
        if (oldParent != null && oldParent.isNotEmpty && oldParent != p.parentPsgcLocation) {
          _psgcCitiesByProvince[oldParent]?.removeWhere((c) => c.name == p.name);
        }
        if (p.parentPsgcLocation != null && p.parentPsgcLocation!.isNotEmpty) {
          final bucket = _psgcCitiesByProvince.putIfAbsent(p.parentPsgcLocation!, () => []);
          final bIdx = bucket.indexWhere((c) => c.name == p.name);
          if (bIdx >= 0) {
            bucket[bIdx] = p;
          } else {
            bucket.add(p);
          }
        }
      } else if (type == 'barangay') {
        _psgcBarangayByLabelLower[label.toLowerCase()] = p;
        final idx = _psgcBarangays.indexWhere((b) => b.name == p.name);
        if (idx >= 0) {
          _psgcBarangays[idx] = p;
        } else {
          _psgcBarangays.add(p);
        }
        if (oldParent != null && oldParent.isNotEmpty && oldParent != p.parentPsgcLocation) {
          _psgcBarangaysByCity[oldParent]?.removeWhere((b) => b.name == p.name);
        }
        if (p.parentPsgcLocation != null && p.parentPsgcLocation!.isNotEmpty) {
          final bucket = _psgcBarangaysByCity.putIfAbsent(p.parentPsgcLocation!, () => []);
          final bIdx = bucket.indexWhere((b) => b.name == p.name);
          if (bIdx >= 0) {
            bucket[bIdx] = p;
          } else {
            bucket.add(p);
          }
        }
      }
    }

    // Link parent mappings for strict cascading
    for (var prov in _psgcProvinces) {
      if (prov.parentPsgcLocation != null && _psgcById.containsKey(prov.parentPsgcLocation!)) {
        final reg = _psgcById[prov.parentPsgcLocation!]!;
        _provinceToRegionMap[prov.name] = reg;
        _provinceToRegionMap[prov.locationLabel.trim().toLowerCase()] = reg;
      }
    }

    for (var city in _psgcCities) {
      if (city.parentPsgcLocation != null && _psgcById.containsKey(city.parentPsgcLocation!)) {
        final prov = _psgcById[city.parentPsgcLocation!]!;
        _cityToProvinceMap[city.name] = prov;
        _cityToProvinceMap[city.locationLabel.trim().toLowerCase()] = prov;
      }
    }

    for (var brgy in _psgcBarangays) {
      if (brgy.parentPsgcLocation != null && _psgcById.containsKey(brgy.parentPsgcLocation!)) {
        final city = _psgcById[brgy.parentPsgcLocation!]!;
        _barangayToCityMap[brgy.name] = city;
        _barangayToCityMap[brgy.locationLabel.trim().toLowerCase()] = city;
      }
    }

    _isPsgcInitialized = true;
  }

  /// Synchronous fallback to ensure bundled PSGC dataset is loaded from disk if available
  static void _ensurePsgcSynchronousFallback() {
    if (_isPsgcInitialized && _psgcLocations.isNotEmpty) return;
    try {
      final f = File('assets/data/psgc_locations.json');
      if (f.existsSync()) {
        final content = f.readAsStringSync();
        final List<dynamic> parsed = jsonDecode(content);
        final list = parsed.map((j) => PsgcLocation.fromJson(j)).toList();
        registerPsgcLocations(list);
      }
    } catch (_) {
      // Ignored if file access is restricted (e.g. web/sandboxed mobile)
    }
  }

  /// Asynchronously loads and indexes all 1,772 official Philippine PSGC locations
  /// (18 Regions, 99 Provinces, 1,655 Cities/Municipalities) from assets/data/psgc_locations.json.
  static Future<void> initializePsgc({String? jsonString}) async {
    if (_isPsgcInitialized && _psgcLocations.isNotEmpty) return;
    try {
      String content = '';
      if (jsonString != null && jsonString.isNotEmpty) {
        content = jsonString;
      } else {
        try {
          content = await rootBundle.loadString('assets/data/psgc_locations.json');
        } catch (_) {
          final f = File('assets/data/psgc_locations.json');
          if (f.existsSync()) {
            content = f.readAsStringSync();
          }
        }
      }

      if (content.isNotEmpty) {
        final List<dynamic> parsed = jsonDecode(content);
        final list = parsed.map((j) => PsgcLocation.fromJson(j)).toList();
        registerPsgcLocations(list);
      }
    } catch (e) {
      AppLogger.w('LocationResolver', 'Warning: initializePsgc encountered: $e');
    }
  }

  /// Returns all official Regions from PSGC (19 regions matching ERPNext PSGC Location tree, including NO REGION)
  static List<String> getRegions() {
    _ensurePsgcSynchronousFallback();
    if (_psgcRegions.isNotEmpty) {
      return _psgcRegions.map((r) => r.locationLabel.trim()).toList();
    }
    return standardRegions.map((r) => r.name).toList();
  }

  /// Returns strictly the Provinces belonging to the specified Region (1:1 with ERPNext PSGC Location tree).
  /// Never injects a synthetic standalone "Metro Manila" option under NCR.
  /// If [regionNameOrCode] is null or empty, returns all Provinces in the Philippines.
  static List<String> getProvincesForRegion(String? regionNameOrCode) {
    _ensurePsgcSynchronousFallback();
    final regInput = regionNameOrCode?.trim() ?? '';
    if (regInput.isEmpty) {
      if (_psgcProvinces.isNotEmpty) {
        final list = <String>[];
        for (var p in _psgcProvinces) {
          final lbl = p.locationLabel.trim();
          if (lbl.isNotEmpty && !list.contains(lbl)) {
            list.add(lbl);
          }
        }
        return list;
      }
      return standardProvinces.map((p) => p.name).toList();
    }

    final regId = resolveRegionId(regInput);
    if (_psgcProvincesByRegion.containsKey(regId)) {
      return _psgcProvincesByRegion[regId]!.map((p) => p.locationLabel.trim()).toList();
    }

    // Fallback using 2-digit PSGC prefix (only when regId is a numeric PSGC code)
    if (RegExp(r'^\d{2,}').hasMatch(regId)) {
      final prefix = regId.substring(0, 2);
      if (_psgcProvinces.isNotEmpty) {
        final list = _psgcProvinces
            .where((p) => p.name.startsWith(prefix) || (p.psgcCode != null && p.psgcCode!.startsWith(prefix)))
            .map((p) => p.locationLabel.trim())
            .toList();
        if (list.isNotEmpty) return list;
      }
      final standard = standardProvinces.where((p) => p.code.startsWith(prefix)).map((p) => p.name).toList();
      if (standard.isNotEmpty) return standard;
    }

    return [];
  }

  /// Returns strictly the Cities / Municipalities belonging to the specified Province.
  /// Strict cascading: NO other provinces' cities are EVER appended!
  static List<String> getCitiesForProvince(String? provinceNameOrCode) {
    _ensurePsgcSynchronousFallback();
    final provInput = provinceNameOrCode?.trim() ?? '';
    if (provInput.isEmpty) {
      if (_psgcCities.isNotEmpty) {
        return _psgcCities.map((c) => c.locationLabel.trim()).toSet().toList();
      }
      return standardCities.map((c) => c.name).toSet().toList();
    }

    // Backward-compatible legacy alias if a historical record stores standalone "Metro Manila"
    if (provInput.toLowerCase() == 'metro manila' || provInput.toLowerCase().contains('national capital')) {
      if (_psgcCities.isNotEmpty) {
        final ncrCities = _psgcCities
            .where((c) => c.name.startsWith('13') || (c.parentPsgcLocation != null && c.parentPsgcLocation!.startsWith('13')))
            .map((c) => c.locationLabel.trim())
            .toSet()
            .toList();
        if (ncrCities.isNotEmpty) return ncrCities;
      }
      return standardCities.where((c) => c.code.startsWith('13')).map((c) => c.name).toSet().toList();
    }

    // Lookup province strictly from Province-scoped indexes first (prevents collision with same-named City, e.g. Siquijor)
    PsgcLocation? provLoc = _psgcProvinceByLabelLower[provInput.toLowerCase()];
    if (provLoc == null && _psgcById.containsKey(provInput) && _psgcById[provInput]!.locationType.toLowerCase() == 'province') {
      provLoc = _psgcById[provInput];
    }
    final provId = provLoc?.name ?? resolveProvinceId(provInput);
    if (provLoc == null && _psgcById.containsKey(provId) && _psgcById[provId]!.locationType.toLowerCase() == 'province') {
      provLoc = _psgcById[provId];
    }

    final targetProvId = provLoc?.name ?? provId;
    if (_psgcCitiesByProvince.containsKey(targetProvId)) {
      final cities = _psgcCitiesByProvince[targetProvId]!.map((c) => c.locationLabel.trim()).toSet().toList();
      if (cities.isNotEmpty) return cities;
    }

    // Fallback: match by 5-digit PSGC province prefix (only for numeric codes)
    if (RegExp(r'^\d{5,}').hasMatch(targetProvId)) {
      final prefix = targetProvId.substring(0, 5);
      if (_psgcCities.isNotEmpty) {
        final cities = _psgcCities
            .where((c) => c.name.startsWith(prefix) || (c.parentPsgcLocation != null && c.parentPsgcLocation!.startsWith(prefix)))
            .map((c) => c.locationLabel.trim())
            .toSet()
            .toList();
        if (cities.isNotEmpty) return cities;
      }
      return standardCities.where((c) => c.code.startsWith(prefix)).map((c) => c.name).toSet().toList();
    }

    return [];
  }

  /// Returns strictly the Barangays registered under the specified City / Municipality.
  /// Works offline immediately for `NO CITY` (`2090101000` -> `['NO BARANGAY']`) and for any city
  /// whose Barangays have been fetched from ERPNext `PSGC Location`.
  static List<String> getBarangaysForCity(String? cityNameOrCode, {String? provinceFilter}) {
    _ensurePsgcSynchronousFallback();
    final cityInput = cityNameOrCode?.trim() ?? '';
    if (cityInput.isEmpty) return [];

    final cityId = resolveCityId(cityInput, null, provinceFilter);
    if (cityId.isNotEmpty && _psgcBarangaysByCity.containsKey(cityId)) {
      return _psgcBarangaysByCity[cityId]!.map((b) => b.locationLabel.trim()).toSet().toList();
    }
    if (cityId == '2090101000' || cityInput.toLowerCase() == 'no city') {
      return const ['NO BARANGAY'];
    }
    return [];
  }

  /// Automatically derive parent Province name from a City name or PSGC code
  static String? resolveProvinceFromCity(String? cityNameOrCode) {
    if (cityNameOrCode == null || cityNameOrCode.trim().isEmpty) return null;
    _ensurePsgcSynchronousFallback();
    final trimmed = cityNameOrCode.trim();

    if (_cityToProvinceMap.containsKey(trimmed.toLowerCase())) {
      return _cityToProvinceMap[trimmed.toLowerCase()]!.locationLabel;
    }
    final cityId = resolveCityId(trimmed);
    if (_cityToProvinceMap.containsKey(cityId)) {
      return _cityToProvinceMap[cityId]!.locationLabel;
    }

    // If city is an NCR city (e.g. Las Piñas City, Makati City)
    if (cityId.startsWith('13') || trimmed.toLowerCase().contains('las piñ') || trimmed.toLowerCase().contains('las pin')) {
      for (var p in _psgcProvinces) {
        if (p.name.startsWith('13802') || p.locationLabel.toLowerCase().contains('las piñ') || p.locationLabel.toLowerCase().contains('las pin')) {
          return p.locationLabel;
        }
      }
      return 'Metro Manila-Las Piñas';
    }

    // Fallback: find province matching city prefix (first 4 digits)
    if (cityId.length >= 4) {
      final provPrefix = cityId.substring(0, 4);
      for (var p in _psgcProvinces) {
        if (p.name.startsWith(provPrefix)) {
          return p.locationLabel;
        }
      }
      for (var p in standardProvinces) {
        if (p.code.startsWith(provPrefix)) {
          return p.name;
        }
      }
    }

    return null;
  }

  static void registerHcpTypes(Iterable<HcpType> list) {
    for (var t in list) {
      if (t.name.isNotEmpty && t.typeName.isNotEmpty) {
        _dynamicHcpTypes[t.name] = t.typeName;
        _dynamicHcpTypes[t.name.toLowerCase()] = t.typeName;
      }
    }
  }

  /// Resolve an HCP Type ID (e.g. HCP-TYPE-01) or raw name to its human-readable title (e.g. "Consultant")
  static String resolveHcpTypeName(String? raw, [List<HcpType>? dynamicTypes]) {
    if (raw == null || raw.trim().isEmpty || raw.trim() == '-') return '';
    final trimmed = raw.trim();

    if (dynamicTypes != null && dynamicTypes.isNotEmpty) {
      final found = dynamicTypes.firstWhere(
        (t) => t.name == trimmed || t.name.toLowerCase() == trimmed.toLowerCase() || t.typeName.toLowerCase() == trimmed.toLowerCase(),
        orElse: () => HcpType(name: '', typeName: ''),
      );
      if (found.typeName.isNotEmpty) return found.typeName;
    }

    if (_dynamicHcpTypes.containsKey(trimmed)) return _dynamicHcpTypes[trimmed]!;
    if (_dynamicHcpTypes.containsKey(trimmed.toLowerCase())) return _dynamicHcpTypes[trimmed.toLowerCase()]!;

    if (_staticHcpTypes.containsKey(trimmed)) return _staticHcpTypes[trimmed]!;
    if (_staticHcpTypes.containsKey(trimmed.toUpperCase())) return _staticHcpTypes[trimmed.toUpperCase()]!;

    final lower = trimmed.toLowerCase();
    if (lower == 'consultant' || lower.contains('consultant')) return 'Consultant';
    if (lower == 'resident' || lower.contains('resident')) return 'Resident';
    if (lower == 'fellow' || lower.contains('fellow')) return 'Fellow';

    return trimmed;
  }

  /// Resolve an HCP Type human name (e.g. "Consultant") to its ERPNext Link ID (e.g. "HCP-TYPE-01")
  static String resolveHcpTypeId(String? raw, [List<HcpType>? dynamicTypes]) {
    if (raw == null || raw.trim().isEmpty || raw.trim() == '-') return 'HCP-TYPE-01';
    final trimmed = raw.trim();

    if (trimmed.toUpperCase().startsWith('HCP-TYPE-')) return trimmed.toUpperCase();

    if (dynamicTypes != null && dynamicTypes.isNotEmpty) {
      final found = dynamicTypes.firstWhere(
        (t) => t.typeName.toLowerCase() == trimmed.toLowerCase() || t.name.toLowerCase() == trimmed.toLowerCase(),
        orElse: () => HcpType(name: '', typeName: ''),
      );
      if (found.name.isNotEmpty) return found.name;
    }

    for (var entry in _dynamicHcpTypes.entries) {
      if (entry.value.toLowerCase() == trimmed.toLowerCase()) {
        return entry.key;
      }
    }

    for (var entry in _staticHcpTypes.entries) {
      if (entry.value.toLowerCase() == trimmed.toLowerCase()) {
        return entry.key;
      }
    }

    final lower = trimmed.toLowerCase();
    if (lower == 'consultant' || lower.contains('consultant')) return 'HCP-TYPE-01';
    if (lower == 'resident' || lower.contains('resident')) return 'HCP-TYPE-02';
    if (lower == 'fellow' || lower.contains('fellow')) return 'HCP-TYPE-03';

    return trimmed;
  }

  /// Resolve a Specialty ID (e.g. SPEC-00003) or name to its human-readable title
  static String resolveSpecialtyName(String? raw, [List<Specialization>? dynamicSpecs]) {
    if (raw == null || raw.trim().isEmpty || raw.trim() == '-') return '';
    final trimmed = raw.trim();

    // 1. Check passed dynamic list
    if (dynamicSpecs != null && dynamicSpecs.isNotEmpty) {
      final found = dynamicSpecs.firstWhere(
        (s) => s.name == trimmed || s.name.toLowerCase() == trimmed.toLowerCase() || s.specialty.toLowerCase() == trimmed.toLowerCase(),
        orElse: () => Specialization(name: '', specialty: '', specialtyGroup: ''),
      );
      if (found.specialty.isNotEmpty) return found.specialty;
    }

    // 2. Check dynamic in-memory registry
    if (_dynamicSpecialties.containsKey(trimmed)) {
      return _dynamicSpecialties[trimmed]!;
    }
    if (_dynamicSpecialties.containsKey(trimmed.toLowerCase())) {
      return _dynamicSpecialties[trimmed.toLowerCase()]!;
    }

    // 3. Check static map
    if (_staticSpecialties.containsKey(trimmed)) {
      return _staticSpecialties[trimmed]!;
    }
    final upperKey = trimmed.toUpperCase();
    if (_staticSpecialties.containsKey(upperKey)) {
      return _staticSpecialties[upperKey]!;
    }

    // Check by integer index (e.g. SPEC-3 -> SPEC-00003)
    if (upperKey.startsWith('SPEC-')) {
      final numPart = upperKey.replaceFirst('SPEC-', '');
      final parsed = int.tryParse(numPart);
      if (parsed != null) {
        final formattedKey = 'SPEC-${parsed.toString().padLeft(5, '0')}';
        if (_staticSpecialties.containsKey(formattedKey)) {
          return _staticSpecialties[formattedKey]!;
        }
      }
    }

    // If it is already human-readable and doesn't look like an unmapped SPEC- code, return it
    if (!trimmed.startsWith('SPEC-')) {
      return trimmed;
    }
    return trimmed;
  }

  /// True when [raw] is empty or looks like a raw ERPNext Institution primary key
  /// (e.g. `INST-0003124`, `INST-08189`) rather than a human-readable facility name.
  static bool isInstitutionCodeLike(String? raw) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return true;
    return RegExp(r'^INST[-_\s]?\d+$', caseSensitive: false).hasMatch(trimmed);
  }

  /// Extracts the human-readable institution name from a Frappe `search_link` result row.
  /// In Frappe v15, `label` holds the human-readable title (`institution_name`) while
  /// `description` often repeats the raw docname (`INST-08189`), so `label` is prioritized
  /// and raw `INST-*` codes are ignored whenever a real title is available.
  static String extractSearchLinkInstitutionName(
    Map<dynamic, dynamic> item, {
    String fallbackId = '',
  }) {
    final id = (item['value'] ?? fallbackId).toString().trim();
    final label = (item['label'] ?? '').toString().trim();
    final title = (item['title'] ?? '').toString().trim();
    final instName = (item['institution_name'] ?? '').toString().trim();
    final desc = (item['description'] ?? '').toString().trim();

    for (final cand in [instName, label, title]) {
      if (cand.isNotEmpty && !isInstitutionCodeLike(cand) && cand.toLowerCase() != id.toLowerCase()) {
        return cand;
      }
    }
    if (desc.isNotEmpty) {
      for (final seg in desc.split(',')) {
        final s = seg.trim();
        if (s.isNotEmpty && !isInstitutionCodeLike(s) && s.toLowerCase() != id.toLowerCase()) {
          return s;
        }
      }
    }
    if (id.isNotEmpty) {
      final resolved = resolveInstitutionName(id);
      if (resolved.isNotEmpty && !isInstitutionCodeLike(resolved)) {
        return resolved;
      }
    }
    return label.isNotEmpty ? label : (desc.isNotEmpty ? desc : id);
  }

  /// Returns a guaranteed human-readable display label for an [Institution] in dropdowns
  /// and search pickers so raw `INST-XXXXXXX` primary keys never leak into the UI when a
  /// real facility name or address exists.
  static String resolveInstitutionDisplayName(
    Institution inst, [
    List<Institution>? pool,
  ]) {
    final direct = inst.institutionName.trim();
    if (direct.isNotEmpty && !isInstitutionCodeLike(direct)) {
      return direct;
    }
    if (inst.name.trim().isNotEmpty) {
      final resolved = resolveInstitutionName(inst.name, pool);
      if (resolved.isNotEmpty && !isInstitutionCodeLike(resolved)) {
        return resolved;
      }
    }
    final street = (inst.streetAddress ?? '').trim();
    if (street.isNotEmpty && !isInstitutionCodeLike(street)) {
      return street;
    }
    final loc = formatLocation(
      cityMunicipality: inst.cityMunicipality,
      provinceName: inst.provinceName,
      regionName: inst.regionName,
    );
    if (loc.isNotEmpty) {
      return 'Unnamed Facility ($loc)';
    }
    return direct.isNotEmpty ? direct : inst.name;
  }

  /// Resolve an Institution ID (e.g. INST-00006) or name to its human-readable title
  static String resolveInstitutionName(String? raw, [List<Institution>? dynamicInsts]) {
    if (raw == null || raw.trim().isEmpty || raw.trim() == '-') return '';
    final trimmed = raw.trim();

    // 1. Check passed dynamic list (prefer non-code-like human names)
    if (dynamicInsts != null && dynamicInsts.isNotEmpty) {
      final found = dynamicInsts.firstWhere(
        (i) =>
            !isInstitutionCodeLike(i.institutionName) &&
            (i.name == trimmed ||
                i.name.toLowerCase() == trimmed.toLowerCase() ||
                i.institutionName.toLowerCase() == trimmed.toLowerCase()),
        orElse: () => Institution(name: '', institutionName: ''),
      );
      if (found.institutionName.isNotEmpty) return found.institutionName;
    }

    // 2. Check dynamic in-memory registry
    if (_dynamicInstitutions.containsKey(trimmed) && !isInstitutionCodeLike(_dynamicInstitutions[trimmed])) {
      return _dynamicInstitutions[trimmed]!;
    }
    if (_dynamicInstitutions.containsKey(trimmed.toLowerCase()) &&
        !isInstitutionCodeLike(_dynamicInstitutions[trimmed.toLowerCase()])) {
      return _dynamicInstitutions[trimmed.toLowerCase()]!;
    }
    final upperKey = trimmed.toUpperCase();
    if (_dynamicInstitutions.containsKey(upperKey) && !isInstitutionCodeLike(_dynamicInstitutions[upperKey])) {
      return _dynamicInstitutions[upperKey]!;
    }

    // 3. Check static map
    if (_staticInstitutions.containsKey(trimmed)) {
      return _staticInstitutions[trimmed]!;
    }
    if (_staticInstitutions.containsKey(upperKey)) {
      return _staticInstitutions[upperKey]!;
    }

    // Check by integer index (e.g. INST-6 -> INST-00006 or INST-08007)
    if (upperKey.startsWith('INST-')) {
      final numPart = upperKey.replaceFirst('INST-', '');
      final parsed = int.tryParse(numPart);
      if (parsed != null) {
        final formattedKey = 'INST-${parsed.toString().padLeft(5, '0')}';
        if (_dynamicInstitutions.containsKey(formattedKey)) {
          return _dynamicInstitutions[formattedKey]!;
        }
        if (_staticInstitutions.containsKey(formattedKey)) {
          return _staticInstitutions[formattedKey]!;
        }
      }
    }

    // If already human readable, return it
    if (!upperKey.startsWith('INST-')) {
      return trimmed;
    }
    return trimmed;
  }

  /// Resolve a PSGC code (e.g. 0301400000, 0402100000) to its human-readable Province Name
  static String resolveProvinceName(String? raw, [List<PsgcLocation>? dynamicLocations]) {
    if (raw == null || raw.trim().isEmpty || raw.trim() == '-') return '';
    final trimmed = raw.trim();

    // 1. Check dynamic locations
    if (dynamicLocations != null && dynamicLocations.isNotEmpty) {
      final match = dynamicLocations.firstWhere(
        (loc) => loc.name == trimmed || loc.psgcCode == trimmed || loc.name.toLowerCase() == trimmed.toLowerCase(),
        orElse: () => PsgcLocation(name: '', locationLabel: '', locationType: ''),
      );
      if (match.locationLabel.isNotEmpty && !RegExp(r'^\d+$').hasMatch(match.locationLabel)) {
        return match.locationLabel;
      }
    }

    // 2. Check in-memory registered PSGC locations
    if (_dynamicPsgcLocations.containsKey(trimmed) && !RegExp(r'^\d+$').hasMatch(_dynamicPsgcLocations[trimmed]!)) {
      return _dynamicPsgcLocations[trimmed]!;
    }
    if (_dynamicPsgcLocations.containsKey(trimmed.toLowerCase()) && !RegExp(r'^\d+$').hasMatch(_dynamicPsgcLocations[trimmed.toLowerCase()]!)) {
      return _dynamicPsgcLocations[trimmed.toLowerCase()]!;
    }

    // Extract digits for numeric matching (e.g. "0301400000" or "PRV-0301400000" or "1380600000")
    final digitsOnly = trimmed.replaceAll(RegExp(r'\D'), '');

    // NCR / Metro Manila check (starts with 13)
    if (digitsOnly.startsWith('13')) {
      return 'Metro Manila';
    }

    // 3. Check standard provinces list
    for (var p in standardProvinces) {
      if (p.code == trimmed || p.name.toLowerCase() == trimmed.toLowerCase()) {
        return p.name;
      }
      if (digitsOnly.isNotEmpty && (p.code == digitsOnly || digitsOnly.startsWith(p.code))) {
        return p.name;
      }
      // Check prefix (first 4 or 5 digits of PSGC code e.g. 04021 -> Cavite, 04010 -> Batangas, 04034 -> Laguna)
      if (digitsOnly.length >= 4 && p.code.length >= 4 && p.code.substring(0, 4) == digitsOnly.substring(0, 4)) {
        return p.name;
      }
    }

    // If not digits only and not a code, return clean trimmed string
    final isAllDigits = RegExp(r'^\d+$').hasMatch(trimmed);
    if (!isAllDigits && !trimmed.startsWith('PRV-') && !trimmed.startsWith('REG-') && !trimmed.startsWith('CTY-')) {
      return trimmed;
    }

    return trimmed;
  }

  /// Resolve a City/Municipality PSGC code or name
  static String resolveCityName(String? raw, [List<PsgcLocation>? dynamicLocations]) {
    if (raw == null || raw.trim().isEmpty || raw.trim() == '-') return '';
    final trimmed = raw.trim();

    // 1. Check dynamic locations
    if (dynamicLocations != null && dynamicLocations.isNotEmpty) {
      final match = dynamicLocations.firstWhere(
        (loc) => loc.name == trimmed || loc.psgcCode == trimmed || loc.name.toLowerCase() == trimmed.toLowerCase(),
        orElse: () => PsgcLocation(name: '', locationLabel: '', locationType: ''),
      );
      if (match.locationLabel.isNotEmpty && !RegExp(r'^\d+$').hasMatch(match.locationLabel)) {
        return match.locationLabel;
      }
    }

    // 2. Check in-memory registered PSGC locations
    if (_dynamicPsgcLocations.containsKey(trimmed) && !RegExp(r'^\d+$').hasMatch(_dynamicPsgcLocations[trimmed]!)) {
      return _dynamicPsgcLocations[trimmed]!;
    }
    if (_dynamicPsgcLocations.containsKey(trimmed.toLowerCase()) && !RegExp(r'^\d+$').hasMatch(_dynamicPsgcLocations[trimmed.toLowerCase()]!)) {
      return _dynamicPsgcLocations[trimmed.toLowerCase()]!;
    }

    final digitsOnly = trimmed.replaceAll(RegExp(r'\D'), '');

    // 3. Check standardCities list exact code or name
    for (var c in standardCities) {
      if (c.code == trimmed || c.name.toLowerCase() == trimmed.toLowerCase()) {
        return c.name;
      }
      if (digitsOnly.isNotEmpty && (c.code == digitsOnly || digitsOnly.startsWith(c.code) || c.code.startsWith(digitsOnly))) {
        return c.name;
      }
    }

    // 4. Intelligently map known PSGC city/district patterns
    if (digitsOnly.startsWith('13806')) return 'City of Manila';
    if (digitsOnly.startsWith('13801')) return 'Caloocan City';
    if (digitsOnly.startsWith('13802')) return 'Las Piñas City';
    if (digitsOnly.startsWith('13803') || digitsOnly.startsWith('137602')) return 'Makati City';
    if (digitsOnly.startsWith('13804')) return 'Malabon City';
    if (digitsOnly.startsWith('13805')) return 'Mandaluyong City';
    if (digitsOnly.startsWith('13807')) return 'Marikina City';
    if (digitsOnly.startsWith('13808')) return 'Muntinlupa City';
    if (digitsOnly.startsWith('13809')) return 'Navotas City';
    if (digitsOnly.startsWith('13810')) return 'Parañaque City';
    if (digitsOnly.startsWith('13811')) return 'Pasay City';
    if (digitsOnly.startsWith('13812') || digitsOnly.startsWith('137603')) return 'Pasig City';
    if (digitsOnly.startsWith('13813') || digitsOnly.startsWith('1374')) return 'Quezon City';
    if (digitsOnly.startsWith('13814')) return 'San Juan City';
    if (digitsOnly.startsWith('13815')) return 'Taguig City';
    if (digitsOnly.startsWith('13816')) return 'Valenzuela City';
    if (digitsOnly.startsWith('13817')) return 'Pateros';

    // Cavite cities & towns
    if (digitsOnly.startsWith('0402123')) return 'General Trias';
    if (digitsOnly.startsWith('0402102')) return 'Bacoor';
    if (digitsOnly.startsWith('0402105')) return 'Cavite City';
    if (digitsOnly.startsWith('0402106')) return 'Dasmariñas';
    if (digitsOnly.startsWith('0402111')) return 'Imus';
    if (digitsOnly.startsWith('0402119')) return 'Tagaytay';
    if (digitsOnly.startsWith('0402120')) return 'Tanza';
    if (digitsOnly.startsWith('0402114')) return 'Kawit';
    if (digitsOnly.startsWith('0402118')) return 'Silang';
    if (digitsOnly.startsWith('0402117')) return 'Rosario';
    if (digitsOnly.startsWith('0402113')) return 'Carmona';
    if (digitsOnly.startsWith('0402122')) return 'Trece Martires';

    // Batangas cities & towns
    if (digitsOnly.startsWith('0401005')) return 'Batangas City';
    if (digitsOnly.startsWith('0401019')) return 'Lipa City';
    if (digitsOnly.startsWith('0401030')) return 'Tanauan City';
    if (digitsOnly.startsWith('0401027')) return 'Santo Tomas';

    // Laguna cities & towns
    if (digitsOnly.startsWith('0403403')) return 'Biñan';
    if (digitsOnly.startsWith('0403404')) return 'Cabuyao';
    if (digitsOnly.startsWith('0403405')) return 'Calamba';
    if (digitsOnly.startsWith('0403424')) return 'San Pablo City';
    if (digitsOnly.startsWith('0403425')) return 'San Pedro';
    if (digitsOnly.startsWith('0403427')) return 'Santa Rosa';
    if (digitsOnly.startsWith('0403426')) return 'Santa Cruz';
    if (digitsOnly.startsWith('0403418')) return 'Los Baños';

    // Quezon & Rizal
    if (digitsOnly.startsWith('0405624')) return 'Lucena City';
    if (digitsOnly.startsWith('0405641')) return 'Tayabas City';
    if (digitsOnly.startsWith('0405637')) return 'Sariaya';
    if (digitsOnly.startsWith('0405611')) return 'Candelaria';
    if (digitsOnly.startsWith('0405802')) return 'Antipolo City';
    if (digitsOnly.startsWith('0405801')) return 'Angono';
    if (digitsOnly.startsWith('0405804')) return 'Cainta';
    if (digitsOnly.startsWith('0405811') || digitsOnly.startsWith('0405812')) return 'San Mateo';
    if (digitsOnly.startsWith('0405813')) return 'Taytay';

    // Bulacan & Pampanga
    if (digitsOnly.startsWith('0301401')) return 'Malolos City';
    if (digitsOnly.startsWith('0301402')) return 'Meycauayan City';
    if (digitsOnly.startsWith('0301403')) return 'San Jose del Monte City';
    if (digitsOnly.startsWith('0301404')) return 'Marilao';
    if (digitsOnly.startsWith('0301405')) return 'Santa Maria';
    if (digitsOnly.startsWith('0301406')) return 'Baliuag';
    if (digitsOnly.startsWith('0304901')) return 'Cabanatuan City';
    if (digitsOnly.startsWith('0305401')) return 'Angeles City';
    if (digitsOnly.startsWith('0305402')) return 'City of San Fernando';
    if (digitsOnly.startsWith('0305403')) return 'Mabalacat City';
    if (digitsOnly.startsWith('0306901')) return 'Tarlac City';
    if (digitsOnly.startsWith('0307101')) return 'Olongapo City';

    // Major Visayas / Mindanao
    if (digitsOnly.startsWith('0702217')) return 'Cebu City';
    if (digitsOnly.startsWith('1102404')) return 'Davao City';
    if (digitsOnly.startsWith('0603010')) return 'Iloilo City';
    if (digitsOnly.startsWith('0604501')) return 'Bacolod City';
    if (digitsOnly.startsWith('1004305')) return 'Cagayan de Oro City';
    if (digitsOnly.startsWith('1206303')) return 'General Santos City';
    if (digitsOnly.startsWith('1401102')) return 'Baguio City';

    final isAllDigits = RegExp(r'^\d+$').hasMatch(trimmed);
    if (!isAllDigits && !trimmed.startsWith('CTY-') && !trimmed.startsWith('MUN-')) {
      return trimmed;
    }

    return trimmed;
  }

  /// Format a complete, clean human-readable location address string
  static String formatLocation({
    String? streetAddress,
    String? cityMunicipality,
    String? provinceName,
    String? regionName,
  }) {
    final cleanStreet = (streetAddress != null && streetAddress.trim().isNotEmpty && streetAddress.trim() != '-')
        ? streetAddress.trim()
        : null;
    final cleanCity = resolveCityName(cityMunicipality);
    final cleanProv = resolveProvinceName(provinceName);
    final cleanReg = resolveRegionName(regionName);

    final Set<String> parts = {};
    if (cleanStreet != null && !RegExp(r'^\d+$').hasMatch(cleanStreet)) {
      parts.add(cleanStreet);
    }
    if (cleanCity.isNotEmpty && cleanCity != '-' && !RegExp(r'^\d+$').hasMatch(cleanCity)) {
      parts.add(cleanCity);
    }
    if (cleanProv.isNotEmpty &&
        cleanProv != '-' &&
        !RegExp(r'^\d+$').hasMatch(cleanProv) &&
        !parts.contains(cleanProv) &&
        !cleanCity.toLowerCase().contains(cleanProv.toLowerCase())) {
      parts.add(cleanProv);
    }
    if (cleanReg.isNotEmpty &&
        cleanReg != '-' &&
        !RegExp(r'^\d+$').hasMatch(cleanReg) &&
        !parts.contains(cleanReg) &&
        !cleanProv.toLowerCase().contains(cleanReg.toLowerCase()) &&
        !cleanCity.toLowerCase().contains(cleanReg.toLowerCase())) {
      parts.add(cleanReg);
    }
    return parts.join(', ');
  }

  /// Resolve a Region PSGC code or name
  static String resolveRegionName(String? raw, [List<PsgcLocation>? dynamicLocations]) {
    if (raw == null || raw.trim().isEmpty || raw.trim() == '-') return '';
    final trimmed = raw.trim();

    if (dynamicLocations != null && dynamicLocations.isNotEmpty) {
      final match = dynamicLocations.firstWhere(
        (loc) => loc.name == trimmed || loc.psgcCode == trimmed || loc.name.toLowerCase() == trimmed.toLowerCase(),
        orElse: () => PsgcLocation(name: '', locationLabel: '', locationType: ''),
      );
      if (match.locationLabel.isNotEmpty && !RegExp(r'^\d+$').hasMatch(match.locationLabel)) {
        return match.locationLabel;
      }
    }

    if (_dynamicPsgcLocations.containsKey(trimmed) && !RegExp(r'^\d+$').hasMatch(_dynamicPsgcLocations[trimmed]!)) {
      return _dynamicPsgcLocations[trimmed]!;
    }
    if (_dynamicPsgcLocations.containsKey(trimmed.toLowerCase()) && !RegExp(r'^\d+$').hasMatch(_dynamicPsgcLocations[trimmed.toLowerCase()]!)) {
      return _dynamicPsgcLocations[trimmed.toLowerCase()]!;
    }

    for (var r in standardRegions) {
      if (r.code == trimmed || r.name.toLowerCase() == trimmed.toLowerCase()) {
        return r.name;
      }
      if (trimmed.length >= 2 && r.code.length >= 2 && r.code.substring(0, 2) == trimmed.substring(0, 2)) {
        return r.name;
      }
    }

    final isAllDigits = RegExp(r'^\d+$').hasMatch(trimmed);
    if (!isAllDigits && !trimmed.startsWith('REG-')) {
      return trimmed;
    }

    return trimmed;
  }

  /// Resolve a Specialty title (e.g. "Family Medicine") to its ERPNext Link ID (e.g. "SPEC-00003")
  static String resolveSpecialtyId(String? raw, [List<Specialization>? dynamicSpecs]) {
    if (raw == null || raw.trim().isEmpty || raw.trim() == '-') return '';
    final trimmed = raw.trim();

    // 1. Check dynamicSpecs
    if (dynamicSpecs != null && dynamicSpecs.isNotEmpty) {
      final found = dynamicSpecs.firstWhere(
        (s) => s.specialty.toLowerCase() == trimmed.toLowerCase() || s.name.toLowerCase() == trimmed.toLowerCase(),
        orElse: () => Specialization(name: '', specialty: '', specialtyGroup: ''),
      );
      if (found.name.isNotEmpty) return found.name;
    }

    // 2. Check dynamic in-memory registry
    for (var entry in _dynamicSpecialties.entries) {
      if (entry.value.toLowerCase() == trimmed.toLowerCase()) {
        return entry.key.toUpperCase();
      }
    }

    // 3. Check static map
    for (var entry in _staticSpecialties.entries) {
      if (entry.value.toLowerCase() == trimmed.toLowerCase()) {
        return entry.key;
      }
    }

    // If it already starts with SPEC-, return it
    if (trimmed.toUpperCase().startsWith('SPEC-')) {
      return trimmed.toUpperCase();
    }

    return trimmed;
  }

  /// Filter ERPNext Specialization records down to top-level Main Specialties ONLY.
  /// Excludes child sub-specialties (any row with a real parent_specialization),
  /// excludes ERPNext tree root placeholders ("All Specializations"), and deduplicates
  /// by normalized specialty title (preferring isGroup == true when duplicates exist).
  static List<Specialization> filterMainSpecialties(List<Specialization> all) {
    final Map<String, Specialization> byTitle = {};
    final List<String> order = [];
    for (final s in all) {
      final titleNorm = s.specialty.trim().toLowerCase();
      final nameNorm = s.name.trim().toLowerCase();
      if (titleNorm.isEmpty || titleNorm == 'all specializations' || nameNorm == 'all specializations') {
        continue;
      }
      final parentNorm = (s.parentSpecialization ?? '').trim().toLowerCase();
      final hasRealParent = parentNorm.isNotEmpty &&
          parentNorm != 'all specializations' &&
          parentNorm != nameNorm;
      if (hasRealParent) {
        continue;
      }
      if (!byTitle.containsKey(titleNorm)) {
        byTitle[titleNorm] = s;
        order.add(titleNorm);
      } else if (s.isGroup && !byTitle[titleNorm]!.isGroup) {
        byTitle[titleNorm] = s;
      }
    }
    return order.map((k) => byTitle[k]!).toList();
  }

  /// Filter ERPNext Specialization records down to direct child Sub-Specialties of [mainSpec].
  /// Strictly matches parent_specialization against [mainSpec.name] or [mainSpec.specialty],
  /// excludes [mainSpec] itself, deduplicates by normalized specialty title, and NEVER
  /// falls back to unrelated sub-specialties from other specialties.
  static List<Specialization> filterSubSpecialties(List<Specialization> all, Specialization? mainSpec) {
    if (mainSpec == null) return [];
    final mainNameNorm = mainSpec.name.trim().toLowerCase();
    final mainTitleNorm = mainSpec.specialty.trim().toLowerCase();
    if (mainNameNorm.isEmpty && mainTitleNorm.isEmpty) return [];

    final Set<String> seenTitles = {};
    final List<Specialization> result = [];
    for (final s in all) {
      final sNameNorm = s.name.trim().toLowerCase();
      final sTitleNorm = s.specialty.trim().toLowerCase();
      if (sTitleNorm.isEmpty) continue;
      // Never return the selected main specialty itself
      if (mainNameNorm.isNotEmpty && sNameNorm == mainNameNorm) continue;

      final parentNorm = (s.parentSpecialization ?? '').trim().toLowerCase();
      if (parentNorm.isEmpty) continue;

      final matchesParent = (mainNameNorm.isNotEmpty && parentNorm == mainNameNorm) ||
          (mainTitleNorm.isNotEmpty && parentNorm == mainTitleNorm);
      if (!matchesParent) continue;

      if (seenTitles.add(sTitleNorm)) {
        result.add(s);
      }
    }
    return result;
  }

  /// Match a stored specialization value (either SPEC-XXXXX ID or display title) cleanly.
  static Specialization? findSpecializationByIdOrTitle(List<Specialization> all, String? value) {
    final norm = (value ?? '').trim().toLowerCase();
    if (norm.isEmpty) return null;
    for (final s in all) {
      if (s.name.trim().toLowerCase() == norm) return s;
    }
    for (final s in all) {
      if (s.specialty.trim().toLowerCase() == norm) return s;
    }
    return null;
  }

  /// Resolve an Institution title (e.g. "UP-Philippine General Hospital") to its ERPNext Link ID (e.g. "INST-00006")
  static String resolveInstitutionId(String? raw, [List<Institution>? dynamicInsts]) {
    if (raw == null || raw.trim().isEmpty || raw.trim() == '-') return '';
    final trimmed = raw.trim();

    // 1. Check dynamicInsts
    if (dynamicInsts != null && dynamicInsts.isNotEmpty) {
      final found = dynamicInsts.firstWhere(
        (i) => i.institutionName.toLowerCase() == trimmed.toLowerCase() || i.name.toLowerCase() == trimmed.toLowerCase(),
        orElse: () => Institution(name: '', institutionName: ''),
      );
      if (found.name.isNotEmpty) {
        if (found.isRejected) return '';
        return found.name;
      }
      // If a stale offline ID (e.g. INST-00001) was passed, map it via static label -> live ID
      if (trimmed.toUpperCase().startsWith('INST-')) {
        final staticHumanName = _staticInstitutions[trimmed.toUpperCase()];
        if (staticHumanName != null && staticHumanName.isNotEmpty) {
          final byHuman = dynamicInsts.firstWhere(
            (i) => i.institutionName.toLowerCase() == staticHumanName.toLowerCase(),
            orElse: () => Institution(name: '', institutionName: ''),
          );
          if (byHuman.name.isNotEmpty) {
            if (byHuman.isRejected) return '';
            return byHuman.name;
          }
        }
      }
    }

    // 2. Check dynamic in-memory registry
    for (var entry in _dynamicInstitutions.entries) {
      if (entry.value.toLowerCase() == trimmed.toLowerCase()) {
        return entry.key.toUpperCase();
      }
    }

    // 3. Check static map
    for (var entry in _staticInstitutions.entries) {
      if (entry.value.toLowerCase() == trimmed.toLowerCase()) {
        return entry.key;
      }
    }

    // If it starts with INST-, return it
    if (trimmed.toUpperCase().startsWith('INST-')) {
      return trimmed.toUpperCase();
    }

    return trimmed;
  }

  /// Check if a given institution (by ID or display name) was rejected by SFE.
  static bool isRejectedInstitution(String? raw, [List<Institution>? dynamicInsts]) {
    if (raw == null || raw.trim().isEmpty || raw.trim() == '-') return false;
    final trimmed = raw.trim().toLowerCase();
    if (raw.toUpperCase().contains('REJECTED')) return true;
    if (dynamicInsts != null && dynamicInsts.isNotEmpty) {
      final found = dynamicInsts.firstWhere(
        (i) => i.name.toLowerCase() == trimmed || i.institutionName.toLowerCase() == trimmed,
        orElse: () => Institution(name: '', institutionName: ''),
      );
      if (found.name.isNotEmpty) {
        if (found.isRemapped) return false;
        return found.isRejected;
      }
    }
    return false;
  }

  /// Get rejection reason for a rejected institution if available.
  static String? getRejectedInstitutionReason(String? raw, [List<Institution>? dynamicInsts]) {
    if (raw == null || raw.trim().isEmpty || raw.trim() == '-') return null;
    final trimmed = raw.trim().toLowerCase();
    if (dynamicInsts != null && dynamicInsts.isNotEmpty) {
      final found = dynamicInsts.firstWhere(
        (i) => i.name.toLowerCase() == trimmed || i.institutionName.toLowerCase() == trimmed,
        orElse: () => Institution(name: '', institutionName: ''),
      );
      if (found.name.isNotEmpty && found.isRejected && !found.isRemapped) {
        return found.rejectionReason?.trim();
      }
    }
    final regExp = RegExp(r'\[REJECTED INSTITUTION:\s*([^\]]+)\]', caseSensitive: false);
    final match = regExp.firstMatch(raw);
    if (match != null) {
      return match.group(1)?.trim();
    }
    return null;
  }

  /// Check if a given institution (by ID or display name) is verified and approved by SFE.
  static bool isApprovedInstitution(String? raw, [List<Institution>? dynamicInsts]) {
    if (raw == null || raw.trim().isEmpty || raw.trim() == '-') return false;
    final trimmed = raw.trim();

    if (dynamicInsts != null && dynamicInsts.isNotEmpty) {
      final found = _findMatchingInstitution(trimmed, dynamicInsts);
      if (found != null) {
        if (found.isRejected) return false;
        if (found.isApproved) return true;
        // Only treat as unapproved when the record actually carries workflow/docstatus metadata;
        // status-less fallback rows (e.g. search_link / bundled baseline asset) fall through to baseline check.
        final hasStatusMeta = (found.workflowState != null && found.workflowState!.trim().isNotEmpty) ||
            found.docstatus != null;
        if (hasStatusMeta) {
          return false;
        }
      }
    }

    final match = RegExp(r'^INST-(\d+)$', caseSensitive: false).firstMatch(trimmed);
    if (match != null) {
      final num = int.tryParse(match.group(1)!) ?? 0;
      if (num > 0 && num <= 7000) return true;
    }

    if (_staticInstitutions.containsKey(trimmed.toUpperCase())) {
      return true;
    }
    for (var entry in _staticInstitutions.entries) {
      if (entry.value.toLowerCase() == trimmed.toLowerCase()) {
        return true;
      }
    }

    return false;
  }

  static Institution? _findMatchingInstitution(String raw, List<Institution> dynamicInsts) {
    final trimmedLower = raw.trim().toLowerCase();
    if (trimmedLower.isEmpty) return null;
    for (final i in dynamicInsts) {
      if (i.name.trim().toLowerCase() == trimmedLower ||
          i.institutionName.trim().toLowerCase() == trimmedLower) {
        return i;
      }
    }
    final resolvedId = resolveInstitutionId(raw, dynamicInsts).trim().toLowerCase();
    if (resolvedId.isNotEmpty && resolvedId != trimmedLower) {
      for (final i in dynamicInsts) {
        if (i.name.trim().toLowerCase() == resolvedId) {
          return i;
        }
      }
    }
    return null;
  }

  /// Structured live institution approval display state for Doctor Detail views (`HCP` & `HCP Account`).
  /// Always derives state structurally (never via `.contains('approved')`) so approved facilities show
  /// green `"this institution is approved"` and pending/draft/rejected facilities show red status text.
  static InstitutionApprovalDisplay resolveInstitutionApprovalDisplay(
    String? raw,
    List<Institution>? dynamicInsts, {
    String? fallbackNote,
    String? fallbackRejectionReason,
  }) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isNotEmpty && trimmed != '-' && dynamicInsts != null && dynamicInsts.isNotEmpty) {
      final matched = _findMatchingInstitution(trimmed, dynamicInsts);
      if (matched != null) {
        if (matched.isRejected) {
          return InstitutionApprovalDisplay(
            status: InstitutionApprovalStatus.rejected,
            message: matched.rejectionDisplayLabel,
          );
        }
        if (matched.isApproved) {
          return const InstitutionApprovalDisplay(
            status: InstitutionApprovalStatus.approved,
            message: '',
          );
        }
        final hasStatusMeta = (matched.workflowState != null && matched.workflowState!.trim().isNotEmpty) ||
            matched.docstatus != null;
        if (hasStatusMeta) {
          return const InstitutionApprovalDisplay(
            status: InstitutionApprovalStatus.unapproved,
            message: 'this institution is not yet approved',
          );
        }
      }
    }

    if (trimmed.isNotEmpty && trimmed != '-') {
      if (isRejectedInstitution(trimmed, dynamicInsts)) {
        final reason = (fallbackRejectionReason ?? '').trim();
        return InstitutionApprovalDisplay(
          status: InstitutionApprovalStatus.rejected,
          message: reason.isNotEmpty ? '[REJECTED INSTITUTION: $reason]' : '[REJECTED INSTITUTION]',
        );
      }
      if (isApprovedInstitution(trimmed, dynamicInsts)) {
        return const InstitutionApprovalDisplay(
          status: InstitutionApprovalStatus.approved,
          message: '',
        );
      }
    }

    final cleanReason = (fallbackRejectionReason ?? '').trim();
    final cleanNote = (fallbackNote ?? '').trim();
    if (cleanReason.isNotEmpty || cleanNote.toUpperCase().contains('REJECTED')) {
      return InstitutionApprovalDisplay(
        status: InstitutionApprovalStatus.rejected,
        message: cleanNote.toUpperCase().contains('REJECTED')
            ? cleanNote
            : '[REJECTED INSTITUTION: $cleanReason]',
      );
    }

    final noteLower = cleanNote.toLowerCase();
    if (noteLower.contains('approved') && !noteLower.contains('not yet approved') && !noteLower.contains('unapproved')) {
      return const InstitutionApprovalDisplay(
        status: InstitutionApprovalStatus.approved,
        message: '',
      );
    }

    return const InstitutionApprovalDisplay(
      status: InstitutionApprovalStatus.unapproved,
      message: 'this institution is not yet approved',
    );
  }

  /// Exact note required for HCP Account:
  /// - "[REJECTED INSTITUTION: <Reason>]" (Red)
  /// - "this institution is not yet approved" (Orange — Draft / Pending only)
  /// - "" (Hidden when already approved)
  static String getInstitutionApprovalStatusNote(String? raw, [List<Institution>? dynamicInsts]) {
    if (isRejectedInstitution(raw, dynamicInsts)) {
      if (dynamicInsts != null && dynamicInsts.isNotEmpty && raw != null) {
        final trimmed = raw.trim().toLowerCase();
        final found = dynamicInsts.firstWhere(
          (i) => i.name.toLowerCase() == trimmed || i.institutionName.toLowerCase() == trimmed,
          orElse: () => Institution(name: '', institutionName: ''),
        );
        if (found.rejectionReason != null && found.rejectionReason!.trim().isNotEmpty) {
          return '[REJECTED INSTITUTION: ${found.rejectionReason!.trim()}]';
        }
      }
      return '[REJECTED INSTITUTION]';
    }
    final isApproved = isApprovedInstitution(raw, dynamicInsts);
    if (isApproved) {
      return '';
    }

    if (dynamicInsts != null && dynamicInsts.isNotEmpty && raw != null) {
      final trimmed = raw.trim().toLowerCase();
      final found = dynamicInsts.firstWhere(
        (i) => i.name.toLowerCase() == trimmed || i.institutionName.toLowerCase() == trimmed,
        orElse: () => Institution(name: '', institutionName: ''),
      );
      if (found.name.isNotEmpty &&
          (found.isCertified || (found.certificationNote != null && found.certificationNote!.trim().isNotEmpty))) {
        return 'this institution is not yet approved (Certified accurate and active for coverage)';
      }
    }

    return 'this institution is not yet approved';
  }

  /// Known Philippine healthcare institution acronyms and common abbreviations
  static const Map<String, List<String>> _philippineMedicalAcronyms = {
    'ust': ['university of santo tomas', 'ust hospital', 'usth'],
    'usth': ['university of santo tomas hospital', 'ust'],
    'slmc': ['st luke', 'st lukes', 'saint luke', 'saint lukes'],
    'pgh': ['philippine general hospital', 'up pgh'],
    'mmc': ['makati medical center', 'metropolitan medical center'],
    'csmc': ['cardinal santos medical center', 'cardinal santos'],
    'tmc': ['the medical city', 'medical city'],
    'ahmc': ['asian hospital and medical center', 'asian hospital'],
    'nkti': ['national kidney and transplant institute', 'national kidney'],
    'lcp': ['lung center of the philippines', 'lung center'],
    'phc': ['philippine heart center'],
    'eamc': ['east avenue medical center', 'east avenue'],
    'vmmc': ['veterans memorial medical center', 'veterans memorial'],
    'mdh': ['manila doctors hospital', 'manila doctors'],
    'cgh': ['chinese general hospital', 'chinese general'],
    'cghmc': ['chinese general hospital and medical center'],
    'feu': ['far eastern university', 'feu nrmf'],
    'feunrmf': ['far eastern university nicanor reyes', 'feu nrmf'],
    'uerm': ['university of the east ramon magsaysay', 'uerm memorial'],
    'uermmmc': ['university of the east ramon magsaysay memorial medical center'],
    'doh': ['department of health'],
    'rhu': ['rural health unit'],
    'bhs': ['barangay health station'],
    'ncmh': ['national center for mental health'],
    'poc': ['philippine orthopedic center'],
    'qmmc': ['quirino memorial medical center'],
    'armmc': ['amang rodriguez memorial medical center'],
    'rmc': ['rizal medical center'],
    'dlsu': ['de la salle university medical center'],
    'dlsumc': ['de la salle university medical center'],
    'uphs': ['university of perpetual help'],
    'uphmc': ['university of perpetual help dalta medical center'],
    'cmc': ['capitol medical center'],
    'cdh': ['cebu doctors hospital', 'cebu doctors university hospital'],
    'cduh': ['cebu doctors university hospital'],
    'spmc': ['southern philippines medical center'],
    'bgh': ['baguio general hospital and medical center'],
    'bghmc': ['baguio general hospital and medical center'],
    'mcm': ['medical center manila'],
  };

  /// Computes all dynamic acronym variations for an institution name:
  /// 1. Literal initials of all tokens (e.g. "uosth" for "University of Santo Tomas Hospital")
  /// 2. Initials excluding connectors ("of", "and", "the", etc.) -> "usth"
  /// 3. Core initials excluding connectors AND facility terms ("hospital", "medical", etc.) -> "ust"
  /// 4. Acronyms enclosed in parentheses -> "ust"
  /// 5. Standalone uppercase/abbreviation tokens
  static Set<String> computeInstitutionAcronyms(String rawInstName) {
    final Set<String> acronyms = {};

    // 1. Parentheses acronyms e.g. "University of Santo Tomas (UST) Hospital"
    final parenMatches = RegExp(r'\(([^)]+)\)').allMatches(rawInstName);
    for (var m in parenMatches) {
      final inside = m.group(1)?.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '').trim() ?? '';
      if (inside.length >= 2 && inside.length <= 8) {
        acronyms.add(inside);
      }
    }

    final norm = rawInstName
        .replaceAll("'", "")
        .replaceAll("’", "")
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (norm.isEmpty) return acronyms;

    final tokens = norm.split(' ').where((t) => t.isNotEmpty).toList();
    if (tokens.isEmpty) return acronyms;

    for (var t in tokens) {
      if (t.length >= 2 && t.length <= 5 && RegExp(r'^[a-z]+$').hasMatch(t)) {
        acronyms.add(t);
      }
    }

    final literal = tokens.map((t) => t[0]).join('');
    if (literal.length >= 2) acronyms.add(literal);

    const connectors = {
      'of', 'and', 'the', 'de', 'del', 'la', 'ng', 'sa', 'in', 'at', 'for', 'to', 'by', 'on', 'with', 'a', 'an'
    };

    final nonConnectorTokens = tokens.where((t) => !connectors.contains(t)).toList();
    if (nonConnectorTokens.isNotEmpty) {
      final nonConnInitials = nonConnectorTokens.map((t) => t[0]).join('');
      if (nonConnInitials.length >= 2) acronyms.add(nonConnInitials);
    }

    const facilityStopWords = {
      'hospital', 'medical', 'center', 'centre', 'clinic', 'clinics',
      'foundation', 'infirmary', 'sanitarium', 'institute', 'inc', 'corp',
      'corporation', 'co', 'ltd', 'memorial', 'general', 'community',
      'district', 'city', 'provincial', 'regional', 'phils', 'philippines',
      'care', 'health', 'diagnostic', 'lying',
    };

    final coreFacilityTokens = nonConnectorTokens.where((t) => !facilityStopWords.contains(t)).toList();
    if (coreFacilityTokens.isNotEmpty) {
      final coreInitials = coreFacilityTokens.map((t) => t[0]).join('');
      if (coreInitials.length >= 2) acronyms.add(coreInitials);
    }

    return acronyms;
  }

  /// Evaluates similarity between search query and institution candidate.
  /// Returns a record: (score, isHighConfidence). Score >= 65.0 is considered a match.
  static (double, bool) _scoreInstitutionCandidate({
    required String cleanQ,
    required List<String> qTokens,
    required List<String> coreWords,
    required bool isAcronymCandidate,
    required String rawInstName,
    required String normInstName,
    required List<String> instTokens,
    required Set<String> instAcronyms,
  }) {
    final bool isKnownAcronym = _philippineMedicalAcronyms.containsKey(cleanQ) &&
        _philippineMedicalAcronyms[cleanQ]!.any((target) => normInstName.contains(target));

    final bool isDynamicAcronym = isAcronymCandidate &&
        (instAcronyms.contains(cleanQ) || (cleanQ.length >= 3 && instAcronyms.any((a) => a.startsWith(cleanQ))));

    final bool hasWordBoundary = normInstName.startsWith(cleanQ) ||
        normInstName.contains(' $cleanQ') ||
        instTokens.any((t) => t == cleanQ || t.startsWith(cleanQ));

    final bool hasDirectPhrase = (cleanQ.length >= 4 && normInstName.contains(cleanQ)) || normInstName.startsWith(cleanQ);

    final bool hasCoreMatch = coreWords.isNotEmpty &&
        coreWords.any((cw) => instTokens.any((it) =>
            it == cw ||
            (cw.endsWith('s') && it == cw.substring(0, cw.length - 1)) ||
            (it.endsWith('s') && cw == it.substring(0, it.length - 1)) ||
            (it.length >= 4 && cw.length >= 4 && (it.startsWith(cw) || cw.startsWith(it))) ||
            (cw.length >= 5 && it.length >= 5 && isSoundAlikeMatch(cw, it)) ||
            (_fuzzySynonyms[cw]?.contains(it) ?? false)));

    // Fast reject: eliminates unrelated entries (including short substring collisions like "industry" on "ust")
    if (!isKnownAcronym && !isDynamicAcronym && !hasWordBoundary && !hasDirectPhrase && !hasCoreMatch) {
      return (0.0, false);
    }

    double score = 0.0;
    bool isHighConfidence = false;

    // 1. Exact match
    if (normInstName == cleanQ) {
      score = 100.0;
      isHighConfidence = true;
    }
    // 2. Known medical acronym (e.g. "ust" -> "University of Santo Tomas Hospital", "slmc" -> "St Luke's")
    else if (isKnownAcronym) {
      score = 96.0;
      isHighConfidence = true;
    }
    // 3. Dynamic exact acronym match (e.g. "ust" from "University of Santo Tomas Hospital")
    else if (isAcronymCandidate && instAcronyms.contains(cleanQ)) {
      score = 94.0;
      isHighConfidence = true;
    }
    // 4. Starts with query (prefix phrase match)
    else if (normInstName.startsWith(cleanQ)) {
      score = 92.0;
      if (cleanQ.length >= 4) isHighConfidence = true;
    }
    // 5. Whole word phrase match
    else if (normInstName.contains(' $cleanQ ') || normInstName.endsWith(' $cleanQ')) {
      score = 88.0;
      if (cleanQ.length >= 5) isHighConfidence = true;
    }
    // 6. Word prefix match (e.g. "metrop" matches "metropolitan")
    else if (instTokens.any((t) => t.startsWith(cleanQ))) {
      score = 85.0;
      if (cleanQ.length >= 6) isHighConfidence = true;
    }
    // 7. Dynamic acronym prefix match
    else if (isAcronymCandidate && instAcronyms.any((a) => a.startsWith(cleanQ))) {
      score = 82.0;
    }
    // 8. Substring match for longer queries only (>= 5 chars)
    else if (cleanQ.length >= 5 && normInstName.contains(cleanQ)) {
      score = 80.0;
      if (cleanQ.length >= 8) isHighConfidence = true;
    }

    // 9. Distinctive core word multi-token evaluation (Gemini 4 Argon Correlation Guard)
    if (coreWords.isNotEmpty) {
      int matchedCore = 0;
      for (final cw in coreWords) {
        final cwStem = (cw.endsWith('s') && cw.length > 3) ? cw.substring(0, cw.length - 1) : cw;
        if (instTokens.any((it) {
          final itStem = (it.endsWith('s') && it.length > 3) ? it.substring(0, it.length - 1) : it;
          return it == cw ||
              itStem == cw ||
              it == cwStem ||
              itStem == cwStem ||
              (it.length >= 4 && cw.length >= 4 && (it.startsWith(cw) || cw.startsWith(it))) ||
              (cw.length >= 5 && it.length >= 5 && isSoundAlikeMatch(cw, it)) ||
              (_fuzzySynonyms[cw]?.contains(it) ?? false);
        })) {
          matchedCore++;
        }
      }

      if (coreWords.length == 1) {
        if (matchedCore == 1 && score < 75.0) {
          score = 75.0;
        }
      } else if (coreWords.length == 2) {
        // Multi-token query (2 distinctive words): STRICTLY REQUIRE BOTH to match!
        // Prevents "East Avenue" from matching "Metro East", or "Metropolitan" from matching "Metro East".
        if (matchedCore == 2) {
          if (score < 88.0) score = 88.0;
          if (hasDirectPhrase || qTokens.length <= 3) {
            isHighConfidence = true;
          }
        } else if (matchedCore < 2 && !hasDirectPhrase) {
          // Lacks 2-word phrase correlation: strictly exclude candidate!
          return (0.0, false);
        }
      } else if (coreWords.length >= 3) {
        // Whole context query (3+ distinctive words): require at least 70% distinctive match
        final ratio = matchedCore / coreWords.length;
        if (ratio >= 0.70) {
          final tokenScore = 72.0 + (ratio * 20.0);
          if (tokenScore > score) score = tokenScore;
          if (ratio >= 0.90) isHighConfidence = true;
        } else if (!hasDirectPhrase) {
          // Insufficient whole-context match: strictly exclude candidate!
          return (0.0, false);
        }
      }
    }

    return score >= 65.0 ? (score, isHighConfidence) : (0.0, false);
  }

  /// Replaces common Latin diacritics (e.g. `ñ` -> `n`, `á` -> `a`) so Philippine
  /// place names like `Parañaque` and `Las Piñas` normalize reliably against PSGC names.
  static String stripDiacritics(String raw) {
    const replacements = <String, String>{
      'ñ': 'n', 'Ñ': 'N',
      'á': 'a', 'à': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'Á': 'A', 'À': 'A', 'Â': 'A', 'Ä': 'A', 'Ã': 'A',
      'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', 'É': 'E', 'È': 'E', 'Ê': 'E', 'Ë': 'E',
      'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i', 'Í': 'I', 'Ì': 'I', 'Î': 'I', 'Ï': 'I',
      'ó': 'o', 'ò': 'o', 'ô': 'o', 'ö': 'o', 'õ': 'o', 'Ó': 'O', 'Ò': 'O', 'Ô': 'O', 'Ö': 'O', 'Õ': 'O',
      'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u', 'Ú': 'U', 'Ù': 'U', 'Û': 'U', 'Ü': 'U',
    };
    final sb = StringBuffer();
    for (int i = 0; i < raw.length; i++) {
      final ch = raw[i];
      sb.write(replacements[ch] ?? ch);
    }
    return sb.toString();
  }

  /// Canonical case-, diacritic-, and punctuation-insensitive key for comparing Institution names
  /// across ERPNext and mobile inputs (catches lowercase/mixed-case and spacing variants).
  static String normalizeInstitutionKey(String raw) {
    return stripDiacritics(raw)
        .replaceAll("'", "")
        .replaceAll("’", "")
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// Generic facility descriptor words stripped when computing core identity for
  /// duplicate detection & server search token extraction.
  static const Set<String> genericInstitutionTokens = {
    'dental', 'dentist', 'dentistry', 'clinic', 'clinics', 'orthodontic', 'orthodontics',
    'oral', 'cosmetic', 'implant', 'implants', 'hospital', 'medical', 'center', 'centre',
    'care', 'health', 'healthcare', 'wellness', 'studio', 'hub', 'practice', 'office',
    'group', 'associates', 'specialist', 'specialists', 'specialty', 'diagnostic', 'lab',
    'laboratory', 'lying', 'in', 'inc', 'incorporated', 'corp', 'corporation', 'co', 'ltd',
    'phils', 'philippines', 'foundation', 'memorial', 'general', 'community', 'district',
    'provincial', 'private', 'government', 'public', 'home', 'branch', 'main', 'unit',
    'department', 'dr', 'doctor', 'dmd', 'dds', 'md', 'of', 'and', 'the', 'at', 'by', 'for',
    'de', 'del', 'la', 'ng', 'sa', 'st', 'sta', 'san', 'saint', 'city', 'municipality',
    'province', 'region', 'barangay', 'brgy', 'baranggay',
  };

  /// Returns the distinctive core identity tokens of an institution name (excluding generic
  /// suffixes like `dental`, `clinic`, `hospital`, `center`, `dr`, etc.).
  static List<String> extractDistinctiveInstitutionTokens(String raw) {
    final norm = normalizeInstitutionKey(raw);
    if (norm.isEmpty) return const [];
    return norm
        .split(' ')
        .where((t) => t.length >= 2 && !genericInstitutionTokens.contains(t))
        .toList();
  }

  /// Canonical core-name key with generic suffixes stripped so variants like
  /// `"Maravilla Dental"` and `"Maravilla Dental Clinic"` map to the same core key (`"maravilla"`).
  static String normalizeInstitutionCoreKey(String raw) {
    final tokens = extractDistinctiveInstitutionTokens(raw);
    if (tokens.isEmpty) return '';
    return tokens.join(' ');
  }

  /// Finds an exact OR canonical core-name duplicate in [pool] regardless of capitalization,
  /// punctuation, suffix omission (`"Maravilla Dental"` vs `"Maravilla Dental Clinic"`),
  /// or `institution_type`. Excludes rejected institutions so MedReps can re-propose rejected
  /// names if needed, while blocking Approved, Pending Approval, and Draft records when
  /// [includePending] is true.
  static Institution? findExactDuplicateInstitution(
    String rawName,
    Iterable<Institution> pool, {
    bool includePending = true,
    String? city,
    String? province,
  }) {
    final targetKey = normalizeInstitutionKey(rawName);
    if (targetKey.isEmpty) return null;
    final targetCoreKey = normalizeInstitutionCoreKey(rawName);
    final targetNonLocTokens = InstitutionNameValidator.extractNonLocationCoreTokens(rawName);
    final normCity = normalizeInstitutionKey(city ?? '');
    final normProv = normalizeInstitutionKey(province ?? '');

    bool locationsCompatible(Institution inst) {
      if (normCity.isEmpty && normProv.isEmpty) return true;
      final instCity = normalizeInstitutionKey(inst.cityMunicipality ?? '');
      final instProv = normalizeInstitutionKey(inst.provinceName ?? '');
      if (instCity.isEmpty && instProv.isEmpty) return true;
      if (normCity.isNotEmpty && instCity.isNotEmpty) {
        return instCity == normCity || instCity.contains(normCity) || normCity.contains(instCity);
      }
      if (normProv.isNotEmpty && instProv.isNotEmpty) {
        return instProv == normProv || instProv.contains(normProv) || normProv.contains(instProv);
      }
      return true;
    }

    Institution? exactPendingMatch;
    Institution? coreApprovedMatch;
    Institution? corePendingMatch;

    for (final inst in pool) {
      if (inst.isRejected) continue;
      if (!includePending && !inst.isApproved) continue;
      final nameKey = normalizeInstitutionKey(inst.institutionName);
      final idKey = normalizeInstitutionKey(inst.name);

      // 1. Exact normalized equality (highest priority)
      if ((nameKey.isNotEmpty && nameKey == targetKey) ||
          (idKey.isNotEmpty && idKey == targetKey)) {
        if (inst.isApproved) return inst;
        exactPendingMatch ??= inst;
        continue;
      }

      // 2. Canonical core-name equality (e.g. "Maravilla Dental" == "Maravilla Dental Clinic")
      if (targetCoreKey.length >= 3 && nameKey.isNotEmpty && !isInstitutionCodeLike(inst.institutionName)) {
        final instCoreKey = normalizeInstitutionCoreKey(inst.institutionName);
        final bool sameCore = instCoreKey.isNotEmpty && instCoreKey == targetCoreKey;

        // Also catch location-prefixed duplicates like "BINANGONAN RIZAL - MARAVILLA DENTAL"
        // vs "Maravilla Dental Clinic" when all non-location distinctive tokens match.
        bool sameNonLocationCore = false;
        if (!sameCore && targetNonLocTokens.isNotEmpty) {
          final instNonLocTokens = InstitutionNameValidator.extractNonLocationCoreTokens(inst.institutionName);
          if (instNonLocTokens.isNotEmpty &&
              instNonLocTokens.length == targetNonLocTokens.length &&
              instNonLocTokens.toSet().containsAll(targetNonLocTokens) &&
              targetNonLocTokens.join(' ').length >= 4) {
            sameNonLocationCore = true;
          }
        }

        if ((sameCore || sameNonLocationCore) && locationsCompatible(inst)) {
          if (inst.isApproved) {
            coreApprovedMatch ??= inst;
          } else {
            corePendingMatch ??= inst;
          }
        }
      }
    }
    return exactPendingMatch ?? coreApprovedMatch ?? corePendingMatch;
  }

  /// Smart predictive directory search with duplicate detection and PSGC location embedding.
  /// Detects if an institution is already present in the directory (exact match, core-name match,
  /// token overlap, or acronym) with Gemini 4 Argon Progressive Phrase Shrinking.
  static List<InstitutionSearchResult> searchDirectoryWithDuplicateDetection(
    String rawQuery,
    Iterable<Institution> allInstitutions, {
    int limit = 50,
  }) {
    final cleanQ = normalizeInstitutionKey(rawQuery);
    if (cleanQ.length < 2) return [];

    final qTokens = cleanQ.split(' ').where((t) => t.isNotEmpty && t.length > 1).toList();
    if (qTokens.isEmpty) return [];

    const stopWords = {
      'dental', 'dentist', 'dentistry', 'orthodontic', 'orthodontics', 'oral', 'dmd', 'dds',
      'hospital', 'medical', 'center', 'centre', 'clinic', 'clinics', 'inc',
      'corporation', 'corp', 'phils', 'philippines', 'dr', 'san', 'sta', 'saint',
      'of', 'and', 'the', 'care', 'health', 'foundation', 'memorial', 'general',
      'community', 'district', 'city', 'provincial', 'lying', 'in', 'diagnostic',
      'baranggay', 'barangay', 'department', 'unit', 'co', 'ltd', 'private', 'government',
    };

    final coreWords = qTokens.where((t) => !stopWords.contains(t) && t.length >= 3).toList();
    final qCoreKey = normalizeInstitutionCoreKey(rawQuery);
    final isAcronymCandidate = cleanQ.length >= 2 && cleanQ.length <= 5 && RegExp(r'^[a-z]+$').hasMatch(cleanQ);

    final List<InstitutionSearchResult> results = [];
    final Set<String> seenIds = {};

    for (var inst in allInstitutions) {
      if (inst.institutionName.isEmpty && inst.name.isEmpty) continue;
      final instId = inst.name;
      if (seenIds.contains(instId)) continue;

      final instName = resolveInstitutionDisplayName(inst);
      final normInstName = normalizeInstitutionKey(instName);

      final instTokens = normInstName.split(' ').where((t) => t.isNotEmpty).toList();
      final instAcronyms = computeInstitutionAcronyms(instName);

      var (score, isHighConfidence) = _scoreInstitutionCandidate(
        cleanQ: cleanQ,
        qTokens: qTokens,
        coreWords: coreWords,
        isAcronymCandidate: isAcronymCandidate,
        rawInstName: instName,
        normInstName: normInstName,
        instTokens: instTokens,
        instAcronyms: instAcronyms,
      );

      // Boost core-name suffix variants (e.g. "Maravilla Dental" <-> "Maravilla Dental Clinic")
      // and location-prefixed variants (e.g. "BINANGONAN RIZAL - MARAVILLA DENTAL" <-> "Maravilla Dental Clinic")
      if (qCoreKey.length >= 3 && !isInstitutionCodeLike(instName)) {
        final instCoreKey = normalizeInstitutionCoreKey(instName);
        bool isCoreMatch = instCoreKey.isNotEmpty && instCoreKey == qCoreKey;
        if (!isCoreMatch) {
          final qNonLoc = InstitutionNameValidator.extractNonLocationCoreTokens(rawQuery);
          if (qNonLoc.isNotEmpty && qNonLoc.join(' ').length >= 4) {
            final instNonLoc = InstitutionNameValidator.extractNonLocationCoreTokens(instName);
            if (instNonLoc.isNotEmpty &&
                instNonLoc.length == qNonLoc.length &&
                instNonLoc.toSet().containsAll(qNonLoc)) {
              isCoreMatch = true;
            }
          }
        }
        if (isCoreMatch) {
          if (score < 95.0) score = 95.0;
          isHighConfidence = true;
        }
      }

      if (score >= 65.0) {
        seenIds.add(instId);
        final locStr = formatLocation(
          streetAddress: inst.streetAddress,
          cityMunicipality: inst.cityMunicipality,
          provinceName: inst.provinceName,
          regionName: inst.regionName,
        );

        results.add(InstitutionSearchResult(
          institution: inst,
          isExactOrHighConfidenceDuplicate: isHighConfidence,
          matchScore: score,
          formattedLocation: locStr,
        ));
      }
    }

    // Also search baseline static institutions if not already matched
    for (var entry in _staticInstitutions.entries) {
      if (seenIds.contains(entry.key)) continue;

      final instName = entry.value;
      final normInstName = instName
          .replaceAll("'", "")
          .replaceAll("’", "")
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();

      final instTokens = normInstName.split(' ').where((t) => t.isNotEmpty).toList();
      final instAcronyms = computeInstitutionAcronyms(instName);

      final (score, isHighConfidence) = _scoreInstitutionCandidate(
        cleanQ: cleanQ,
        qTokens: qTokens,
        coreWords: coreWords,
        isAcronymCandidate: isAcronymCandidate,
        rawInstName: instName,
        normInstName: normInstName,
        instTokens: instTokens,
        instAcronyms: instAcronyms,
      );

      if (score >= 65.0) {
        seenIds.add(entry.key);
        results.add(InstitutionSearchResult(
          institution: Institution(
            name: entry.key,
            institutionName: entry.value,
            workflowState: 'Approved',
          ),
          isExactOrHighConfidenceDuplicate: isHighConfidence,
          matchScore: score,
          formattedLocation: '',
        ));
      }
    }

    results.sort((a, b) {
      final cmp = b.matchScore.compareTo(a.matchScore);
      if (cmp != 0) return cmp;
      return a.institution.institutionName.toLowerCase().compareTo(b.institution.institutionName.toLowerCase());
    });

    // GEMINI 4 ARGON PROGRESSIVE PHRASE SHRINKING:
    // As the user types more context across the field, progressively prune weaker partial matches
    // so the dropdown seamlessly shrinks down to only near-related and same phrase facilities.
    if (results.isNotEmpty && qTokens.length >= 2) {
      final top = results.first.matchScore;
      if (top >= 88.0) {
        // High confidence match exists in directory (exact facility, prefix, or known acronym):
        if (qTokens.length >= 3 || coreWords.length >= 2) {
          // Whole context entered: shrink tightly to exact facility and immediate near-related branches
          results.removeWhere((r) => r.matchScore < top * 0.85);
        } else {
          // 2 tokens: shrink moderately
          results.removeWhere((r) => r.matchScore < top * 0.70);
        }
      } else {
        // No high-confidence match in directory (user is proposing a distinct new facility):
        // If 2 or more distinctive words were typed and no facility matches the full phrase,
        // prune lower partial noise so the dropdown shrinks to empty, unlocking new proposal!
        if (coreWords.length >= 2) {
          results.removeWhere((r) => !r.isExactOrHighConfidenceDuplicate && r.matchScore < 88.0);
        }
      }
    }

    return results.take(limit).toList();
  }

  static const Map<String, List<String>> _fuzzySynonyms = {
    'st': ['saint', 'ste', 'st.', 'santo', 'sta', 'sto', 'san'],
    'saint': ['st', 'ste', 'santo', 'sta', 'sto', 'san'],
    'santo': ['sto', 'st', 'saint', 'thomas', 'tomas'],
    'santa': ['sta', 'st', 'saint'],
    'sto': ['santo', 'saint', 'st'],
    'sta': ['santa', 'saint', 'st'],
    'san': ['saint', 'st', 'santo'],
    'dr': ['doctor', 'doctors', 'doc', 'docs', 'dr.'],
    'doctor': ['dr', 'doc', 'docs', 'doctors'],
    'doctors': ['dr', 'doc', 'docs', 'doctor'],
    'doc': ['doctor', 'doctors', 'dr', 'docs'],
    'docs': ['doctor', 'doctors', 'dr', 'doc'],
    'med': ['medical', 'medicine'],
    'medical': ['med', 'medicine'],
    'medicine': ['med', 'medical'],
    'ctr': ['center', 'centre'],
    'center': ['ctr', 'centre', 'centers'],
    'lourdes': ['lordes', 'lourds', 'lady'],
    'lordes': ['lourdes', 'lourds', 'lady'],
    'cardinal': ['kardinal', 'cardynal', 'csmc'],
    'kardinal': ['cardinal', 'cardynal', 'csmc'],
    'tomas': ['thomas', 'ust'],
    'thomas': ['tomas', 'ust'],
    'chinese': ['chines', 'chynese', 'china', 'cgh'],
    'chines': ['chinese', 'chynese', 'cgh'],
    'lukes': ['luke', 'lucas', 'slmc'],
    'luke': ['lukes', 'lucas', 'slmc'],
    'asian': ['asiya', 'alabang'],
    'perpetual': ['perpetuel', 'succor'],
    'succor': ['succour', 'socorro', 'perpetual'],
    'providence': ['probidens'],
    'probidens': ['providence'],
    'makati': ['makaty', 'mmc'],
    'makaty': ['makati', 'mmc'],
    'metropolitan': ['metropolytan', 'metro', 'mmc'],
    'filipino': ['philippine', 'phil', 'pgh'],
    'philipine': ['philippine', 'phil', 'pgh'],
    'chiles': ['child', 'children', 'chile', 'chyles'],
    'chile': ['chiles', 'child'],
    'clinica': ['clinic', 'clnc'],
    'clnc': ['clinic', 'clinica'],
    'cgh': ['chinese', 'general', 'hospital'],
    'hosp': ['hospital'],
    'hospital': ['hosp', 'hospitals'],
    'hospitals': ['hosp', 'hospital'],
    'gen': ['general'],
    'general': ['gen'],
    'cln': ['clinic'],
    'clinic': ['cln', 'clnc', 'clinics', 'clinica'],
    'clinics': ['cln', 'clinic'],
    'mem': ['memorial'],
    'memorial': ['mem'],
    'natl': ['national'],
    'national': ['natl'],
    'univ': ['university'],
    'university': ['univ'],
    'fdn': ['foundation', 'fndn'],
    'foundation': ['fdn', 'fndn'],
    'inst': ['institute'],
    'institute': ['inst', 'institutes'],
    'delos': ['de', 'los'],
    'bgc': ['bonifacio', 'global', 'taguig'],
    'global': ['bgc', 'bonifacio'],
    'qc': ['quezon'],
    'quezon': ['qc'],
    'ncr': ['metro', 'manila'],
    'manila': ['ncr', 'metro'],
    'pgh': ['philippine', 'general', 'hospital'],
    'slmc': ['st', 'lukes', 'medical', 'center'],
    'mmc': ['makati', 'medical', 'center'],
    'mdh': ['manila', 'doctors', 'hospital'],
    'ust': ['university', 'santo', 'tomas'],
    'tmc': ['the', 'medical', 'city'],
    'csmc': ['cardinal', 'santos', 'medical', 'center'],
    'nkti': ['national', 'kidney', 'transplant', 'institute'],
    'vmmc': ['veterans', 'memorial', 'medical', 'center'],
    'pcmc': ['philippine', 'childrens', 'medical', 'center'],
    'eamc': ['east', 'avenue', 'medical', 'center'],
    'dls': ['de', 'la', 'salle'],
    'dlsumc': ['de', 'la', 'salle', 'university', 'medical', 'center'],
    'phc': ['philippine', 'heart', 'center'],
    'lcp': ['lung', 'center', 'philippines'],
    'poc': ['philippine', 'orthopedic', 'center'],
    'philippine': ['philippines', 'phil', 'pgh', 'phc', 'pcmc', 'poc', 'filipino'],
    'philippines': ['philippine', 'phil', 'pgh', 'phc', 'pcmc', 'lcp', 'poc', 'filipino'],
    'phil': ['philippine', 'philippines', 'pgh', 'phc', 'pcmc', 'filipino'],
    'children': ['childrens', 'pediatric', 'pedia'],
    'childrens': ['children', 'pediatric', 'pedia'],
    'heart': ['cardio', 'cardiac', 'phc'],
    'lung': ['pulmo', 'pulmonary', 'lcp'],
    'kidney': ['renal', 'nephro', 'nkti'],
    'orthopedic': ['ortho', 'poc'],
  };

  /// Generates a 4-character phonetic Soundex code for sound-alike comparison.
  /// Normalizes English & Filipino phonetic variations (e.g. PH/F, C/K/S, Z/S, V/B).
  static String soundex(String s) {
    if (s.isEmpty) return '';
    final lower = s.toLowerCase().replaceAll("'", "").replaceAll("’", "").trim();
    final normalized = lower
        .replaceAll('ph', 'f')
        .replaceAll('ck', 'k')
        .replaceAll('qu', 'k')
        .replaceAll('ch', 'k')
        .replaceAll('th', 't')
        .replaceAll('dg', 'j')
        .replaceAll('gh', 'g')
        .replaceAll(RegExp(r'[^a-z]'), '');
    if (normalized.isEmpty) return '';

    // Normalize initial phonetic character (Hard C -> K, Soft C -> S, V -> B, Z -> S)
    String initial = normalized[0];
    if (initial == 'c') {
      if (normalized.length > 1 && (normalized[1] == 'e' || normalized[1] == 'i' || normalized[1] == 'y')) {
        initial = 's';
      } else {
        initial = 'k';
      }
    } else if (initial == 'v') {
      initial = 'b';
    } else if (initial == 'z') {
      initial = 's';
    }

    final firstLetter = initial.toUpperCase();
    final buffer = StringBuffer(firstLetter);

    String lastCode = _soundexCode(initial);
    for (int i = 1; i < normalized.length && buffer.length < 4; i++) {
      final code = _soundexCode(normalized[i]);
      if (code != '0' && code != lastCode) {
        buffer.write(code);
      }
      lastCode = code;
    }
    while (buffer.length < 4) {
      buffer.write('0');
    }
    return buffer.toString();
  }

  static String _soundexCode(String char) {
    switch (char) {
      case 'b':
      case 'f':
      case 'p':
      case 'v':
        return '1';
      case 'c':
      case 'g':
      case 'j':
      case 'k':
      case 'q':
      case 's':
      case 'x':
      case 'z':
        return '2';
      case 'd':
      case 't':
        return '3';
      case 'l':
        return '4';
      case 'm':
      case 'n':
        return '5';
      case 'r':
        return '6';
      default:
        return '0';
    }
  }

  /// Fast Damerau-Levenshtein edit distance for typo tolerance and sound-alike spelling.
  static int levenshteinDistance(String s1, String s2) {
    if (s1 == s2) return 0;
    if (s1.isEmpty) return s2.length;
    if (s2.isEmpty) return s1.length;

    List<int> v0 = List<int>.generate(s2.length + 1, (i) => i);
    List<int> v1 = List<int>.filled(s2.length + 1, 0);

    for (int i = 0; i < s1.length; i++) {
      v1[0] = i + 1;
      for (int j = 0; j < s2.length; j++) {
        final cost = (s1[i] == s2[j]) ? 0 : 1;
        v1[j + 1] = [
          v1[j] + 1,
          v0[j + 1] + 1,
          v0[j] + cost,
        ].reduce((min, val) => val < min ? val : min);
      }
      for (int j = 0; j <= s2.length; j++) {
        v0[j] = v1[j];
      }
    }
    return v1[s2.length];
  }

  /// Checks whether two tokens sound alike or have high phonetic/spelling similarity.
  static bool isSoundAlikeMatch(String t1, String t2) {
    if (t1 == t2) return true;
    if (t1.isEmpty || t2.isEmpty) return false;

    // Direct Soundex comparison
    final s1 = soundex(t1);
    final s2 = soundex(t2);
    if (s1.isNotEmpty && s1 == s2) return true;

    // Levenshtein edit distance for small typos and phonetic spelling
    final maxLen = t1.length > t2.length ? t1.length : t2.length;
    final minLen = t1.length < t2.length ? t1.length : t2.length;
    if (minLen >= 3 && (maxLen - minLen <= 2)) {
      final c1 = t1[0].toLowerCase();
      final c2 = t2[0].toLowerCase();
      final initialMatch = c1 == c2 ||
          ((c1 == 'c' || c1 == 'k' || c1 == 's') && (c2 == 'c' || c2 == 'k' || c2 == 's')) ||
          ((c1 == 'v' || c1 == 'b') && (c2 == 'v' || c2 == 'b')) ||
          ((c1 == 'z' || c1 == 's') && (c2 == 'z' || c2 == 's'));
      if (initialMatch) {
        final dist = levenshteinDistance(t1, t2);
        if (dist <= 1) return true;
        if (minLen >= 5 && dist <= 2) return true;
      }
    }
    return false;
  }

  /// Advanced multi-clue fuzzy search for institution dropdowns and selection pickers.
  /// 
  /// Guarantees that any potential clue of any word of that particular institution
  /// is matched and included in the dropdown list (not filterized or excluded prematurely),
  /// while ranking results by multi-clue relevance score with heavy prefix prioritization,
  /// sound-alike phonetic matching, and same-phrase permutation matching.
  static List<Institution> fuzzySearchInstitutions(
    String rawQuery,
    Iterable<Institution> allInstitutions, {
    int? limit,
  }) {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) {
      final list = allInstitutions.toList();
      return limit != null && limit > 0 ? list.take(limit).toList() : list;
    }

    final cleanQ = trimmed
        .replaceAll("'", "")
        .replaceAll("’", "")
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final qTokens = cleanQ.split(' ').where((t) => t.isNotEmpty).toList();
    if (qTokens.isEmpty) {
      final list = allInstitutions.toList();
      return limit != null && limit > 0 ? list.take(limit).toList() : list;
    }

    // Generic medical and organizational stopwords:
    const genericInstWords = {
      'hospital', 'medical', 'center', 'centre', 'clinic', 'clinics', 'inc', 'corp', 'corporation',
      'the', 'of', 'and', 'in', 'city', 'health', 'foundation', 'memorial', 'general',
      'provincial', 'district', 'community', 'lying', 'diagnostic', 'baranggay', 'barangay',
      'san', 'sta', 'saint', 'dr', 'department', 'unit', 'co', 'ltd', 'phils', 'philippines'
    };
    final distinctiveQTokens = qTokens.where((t) => !genericInstWords.contains(t) && t.length >= 3).toList();

    final List<_ScoredInstitutionItem> scoredList = [];

    for (final inst in allInstitutions) {
      final instName = resolveInstitutionDisplayName(inst);
      final instNameClean = instName
          .replaceAll("'", "")
          .replaceAll("’", "")
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();

      final locStr = [
        inst.streetAddress ?? '',
        inst.barangayName ?? '',
        inst.cityMunicipality ?? inst.rawCityMunicipality ?? '',
        inst.provinceName ?? inst.rawProvinceName ?? '',
        inst.regionName ?? inst.rawRegionName ?? '',
      ].join(' ');

      final locClean = locStr
          .replaceAll("'", "")
          .replaceAll("’", "")
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();

      final combinedClean = '${inst.name.toLowerCase()} $instNameClean $locClean';
      final nameTokens = instNameClean.split(' ').where((t) => t.isNotEmpty).toList();
      final locTokens = locClean.split(' ').where((t) => t.isNotEmpty).toSet();
      final acronym = nameTokens.where((t) => t.isNotEmpty).map((t) => t[0]).join();

      double score = 0.0;
      int tokensMatched = 0;
      int nameTokensMatched = 0;

      // 1. Exact phrase matches, Prefix matching, and Sound-Alike (Highest Tier)
      if (instNameClean == cleanQ) {
        score += 4500.0;
      } else if (instNameClean.startsWith(cleanQ)) {
        score += 3500.0;
      } else if (nameTokens.isNotEmpty && (nameTokens[0] == cleanQ || nameTokens[0].startsWith(cleanQ))) {
        score += 2600.0;
      } else if (nameTokens.any((nt) => nt == cleanQ)) {
        score += 2000.0;
      } else if (nameTokens.any((nt) => isSoundAlikeMatch(cleanQ, nt))) {
        score += 2400.0;
      } else if (nameTokens.any((nt) => nt.startsWith(cleanQ))) {
        score += 1600.0;
      } else if (cleanQ.length >= 5 && instNameClean.contains(cleanQ)) {
        score += 1800.0;
      } else if (cleanQ.length >= 4 && (soundex(cleanQ).isNotEmpty && soundex(cleanQ) == soundex(instNameClean) || isSoundAlikeMatch(cleanQ, instNameClean))) {
        score += 3200.0;
      } else if (combinedClean.contains(cleanQ)) {
        score += 800.0;
      }

      // 2. Acronym matching
      if (cleanQ.length >= 2 && cleanQ.length <= 6 && RegExp(r'^[a-z]+$').hasMatch(cleanQ)) {
        if (cleanQ == acronym) {
          score += 3200.0;
        } else if (acronym.startsWith(cleanQ)) {
          score += 1800.0;
        }
      }

      // 3. Multi-token clue evaluation
      for (final qt in qTokens) {
        bool tokenFound = false;
        bool isNameMatch = false;
        final syns = _fuzzySynonyms[qt];
        final expanded = [qt, ...?syns];
        if (qt.endsWith('s') && qt.length > 3) {
          expanded.add(qt.substring(0, qt.length - 1));
        }
        if (qt.endsWith('es') && qt.length > 4) {
          expanded.add(qt.substring(0, qt.length - 2));
        }

        // A. Match against institution name tokens
        for (final nt in nameTokens) {
          final ntStem = (nt.endsWith('s') && nt.length > 3) ? nt.substring(0, nt.length - 1) : nt;
          if (expanded.any((exp) => exp == nt || exp == ntStem)) {
            score += 300.0;
            tokenFound = true;
            isNameMatch = true;
            break;
          } else if (expanded.any((exp) => isSoundAlikeMatch(exp, nt))) {
            score += 280.0;
            tokenFound = true;
            isNameMatch = true;
            break;
          } else if (expanded.any((exp) => (exp.length >= 2 && nt.startsWith(exp)) || (nt.length >= 2 && exp.startsWith(nt)))) {
            score += 200.0;
            tokenFound = true;
            isNameMatch = true;
            break;
          } else if (expanded.any((exp) => (exp.length >= 3 && nt.contains(exp)) || (nt.length >= 3 && exp.contains(nt)))) {
            score += 120.0;
            tokenFound = true;
            isNameMatch = true;
            break;
          }
        }

        // B. Compound names (e.g. "delos" matching "de" + "los")
        if (!tokenFound && qt == 'delos' && nameTokens.contains('de') && nameTokens.contains('los')) {
          score += 250.0;
          tokenFound = true;
          isNameMatch = true;
        }

        // C. Match against location tokens
        if (!tokenFound) {
          for (final exp in expanded) {
            if (locTokens.contains(exp)) {
              score += 100.0;
              tokenFound = true;
              break;
            } else if (locTokens.any((lt) => isSoundAlikeMatch(exp, lt))) {
              score += 90.0;
              tokenFound = true;
              break;
            } else if (locTokens.any((lt) => (exp.length >= 2 && lt.startsWith(exp)) || (lt.length >= 2 && exp.startsWith(lt)))) {
              score += 80.0;
              tokenFound = true;
              break;
            } else if (exp.length >= 3 && locClean.contains(exp)) {
              score += 60.0;
              tokenFound = true;
              break;
            }
          }
        }

        // D. Match against Institution ID
        if (!tokenFound && (qt.startsWith('inst') || RegExp(r'^\d+$').hasMatch(qt))) {
          if (inst.name.toLowerCase().contains(qt)) {
            score += 150.0;
            tokenFound = true;
          }
        }

        if (tokenFound) {
          tokensMatched++;
          if (isNameMatch) {
            nameTokensMatched++;
          }
        }
      }

      // 4. Same Phrase & Multi-token synergy bonus
      if (qTokens.length > 1) {
        if (nameTokensMatched == qTokens.length) {
          score += 3500.0;
          if (nameTokens.length == qTokens.length) {
            score += 600.0;
          }
        } else if (tokensMatched == qTokens.length) {
          score += 800.0;
        } else if (tokensMatched > 0) {
          score += (tokensMatched / qTokens.length) * 250.0;
        }
      }

      // 5. GEMINI 4 ARGON PROGRESSIVE PHRASE SHRINKING FILTER
      // When typing medium to whole context (2+ tokens), strictly prune facilities that
      // lack phrase correlation (e.g. only matched generic words like 'medical' or 'center').
      int matchedDistinctiveCount = 0;
      for (final dt in distinctiveQTokens) {
        if (nameTokens.any((nt) =>
                nt == dt ||
                (nt.length >= 3 && dt.length >= 3 && (nt.startsWith(dt) || dt.startsWith(nt))) ||
                isSoundAlikeMatch(dt, nt) ||
                (_fuzzySynonyms[dt]?.contains(nt) ?? false)) ||
            locTokens.any((lt) =>
                lt == dt ||
                (lt.length >= 3 && dt.length >= 3 && (lt.startsWith(dt) || dt.startsWith(lt))) ||
                isSoundAlikeMatch(dt, lt))) {
          matchedDistinctiveCount++;
        }
      }

      final bool isDirectPhrase = instNameClean.contains(cleanQ) || cleanQ.contains(instNameClean);

      // A. Distinctive keyword requirement: if distinctive words exist in query, candidate must match them
      if (distinctiveQTokens.isNotEmpty && matchedDistinctiveCount == 0 && !isDirectPhrase) {
        continue; // Exclude: lacks distinctive phrase correlation!
      }

      // B. Multi-token whole context shrinking:
      // When user types 2 distinctive tokens (e.g. "Cardinal Santos" or "Metro East"),
      // strictly require matching BOTH distinctive words so unrelated facilities are eliminated!
      if (distinctiveQTokens.length == 2 && matchedDistinctiveCount < 2 && !isDirectPhrase) {
        continue; // Exclude: lacks co-related whole phrase similarity!
      }

      // When user types 3+ distinctive tokens, require at least 70% distinctive match
      if (distinctiveQTokens.length >= 3 && !isDirectPhrase) {
        final requiredMatches = (distinctiveQTokens.length * 0.70).ceil();
        if (matchedDistinctiveCount < requiredMatches) {
          continue; // Exclude: lacks whole context similarity!
        }
      }

      if (score >= 60.0 || (qTokens.length == 1 && (score > 0.0 || tokensMatched > 0))) {
        scoredList.add(_ScoredInstitutionItem(inst, score));
      }
    }

    // Fallback typo tolerance only for single-token queries
    if (scoredList.isEmpty && cleanQ.length >= 3 && qTokens.length == 1) {
      for (final inst in allInstitutions) {
        final instName = inst.institutionName.isNotEmpty ? inst.institutionName : inst.name;
        final instLower = instName.toLowerCase();
        if (isSoundAlikeMatch(cleanQ, instLower)) {
          scoredList.add(_ScoredInstitutionItem(inst, 100.0));
        } else if (_hasSubsequenceMatch(cleanQ, instLower)) {
          scoredList.add(_ScoredInstitutionItem(inst, 15.0));
        }
      }
    }

    // Sort descending by relevance score
    scoredList.sort((a, b) {
      final cmp = b.score.compareTo(a.score);
      if (cmp != 0) return cmp;
      return a.institution.institutionName.toLowerCase().compareTo(b.institution.institutionName.toLowerCase());
    });

    // PROGRESSIVE SHRINKING TO MINIMAL CO-RELATED RESULTS (Gemini 4 Argon):
    // As user types more of the phrase / whole context, prune lower-confidence noise so the
    // dropdown seamlessly shrinks from maximum candidates down to only the targeted facility and its branches!
    if (scoredList.isNotEmpty && qTokens.length >= 2) {
      final topScore = scoredList.first.score;
      if (topScore >= 500.0) {
        if (qTokens.length >= 3 || distinctiveQTokens.length >= 2) {
          // Whole context entered: shrink tightly to exact/co-related branch matches
          scoredList.removeWhere((item) => item.score < topScore * 0.75);
        } else {
          // Partial phrase: shrink moderately
          scoredList.removeWhere((item) => item.score < topScore * 0.60);
        }
      } else if (distinctiveQTokens.length >= 2) {
        // Query has multiple distinctive words with no strong match in directory:
        // Prune weak partial noise so list cleanly shrinks to empty
        scoredList.removeWhere((item) => item.score < 500.0);
      }
    }

    final results = scoredList.map((e) => e.institution);
    return limit != null && limit > 0 ? results.take(limit).toList() : results.toList();
  }

  static bool _hasSubsequenceMatch(String query, String target) {
    if (query.isEmpty || target.isEmpty) return false;
    int qIdx = 0;
    for (int tIdx = 0; tIdx < target.length && qIdx < query.length; tIdx++) {
      if (target[tIdx] == query[qIdx]) {
        qIdx++;
      }
    }
    return qIdx == query.length;
  }


  /// Resolve a Province name (e.g. "Cavite", "Metro Manila-Makati", "NO PROVINCE") to its ERPNext Link ID / PSGC Code
  static String resolveProvinceId(String? raw, [List<PsgcLocation>? dynamicLocations]) {
    if (raw == null || raw.trim().isEmpty || raw.trim() == '-') return '';
    _ensurePsgcSynchronousFallback();
    final trimmed = raw.trim();
    final lower = trimmed.toLowerCase();

    // 1. Check dynamic locations from ERPNext (preferring Province type)
    if (dynamicLocations != null && dynamicLocations.isNotEmpty) {
      final provMatch = dynamicLocations.firstWhere(
        (loc) =>
            loc.locationType.toLowerCase() == 'province' &&
            (loc.locationLabel.trim().toLowerCase() == lower ||
                loc.name.toLowerCase() == lower ||
                (loc.psgcCode != null && loc.psgcCode == trimmed)),
        orElse: () => PsgcLocation(name: '', locationLabel: '', locationType: ''),
      );
      if (provMatch.name.isNotEmpty) return provMatch.name;
    }

    // 2. Check strictly Province-typed PSGC index first (prevents City collision like Siquijor)
    if (_psgcById.containsKey(trimmed) && _psgcById[trimmed]!.locationType.toLowerCase() == 'province') {
      return _psgcById[trimmed]!.name;
    }
    if (_psgcProvinceByLabelLower.containsKey(lower)) {
      return _psgcProvinceByLabelLower[lower]!.name;
    }
    if (lower == 'no province') return '2000700000';

    // 3. Known ERPNext Province aliases (includes legacy standalone "Metro Manila" compatibility)
    if (lower == 'metro manila' || lower == 'ncr' || lower == 'national capital region' || lower == 'metro manila-manila' || lower == 'manila') {
      return '1380600000';
    }
    if (lower == 'metro manila-makati' || lower == 'makati') {
      return '1380300000';
    }
    if (lower == 'metro manila-pasig' || lower == 'pasig') {
      return '1381200000';
    }
    if (lower == 'metro manila-quezon city' || lower == 'quezon city' || lower == 'qc') {
      return '1381300000';
    }
    if (lower == 'metro manila-taguig' || lower == 'taguig') {
      return '1381500000';
    }
    if (lower == 'metro manila-mandaluyong' || lower == 'mandaluyong') {
      return '1380500000';
    }
    if (lower == 'metro manila-marikina' || lower == 'marikina') {
      return '1380700000';
    }
    if (lower == 'metro manila-pasay' || lower == 'pasay') {
      return '1381100000';
    }
    if (lower == 'metro manila-paranaque' || lower == 'metro manila-parañaque' || lower == 'paranaque' || lower == 'parañaque') {
      return '1381000000';
    }
    if (lower == 'metro manila-las pinas' || lower == 'metro manila-las piñas' || lower == 'las pinas' || lower == 'las piñas') {
      return '1380200000';
    }
    if (lower == 'metro manila-muntinlupa' || lower == 'muntinlupa') {
      return '1380800000';
    }
    if (lower == 'metro manila-caloocan' || lower == 'caloocan') {
      return '1380100000';
    }
    if (lower == 'metro manila-malabon' || lower == 'malabon') {
      return '1380400000';
    }
    if (lower == 'metro manila-navotas' || lower == 'navotas') {
      return '1380900000';
    }
    if (lower == 'metro manila-valenzuela' || lower == 'valenzuela') {
      return '1381600000';
    }
    if (lower == 'metro manila-san juan' || lower == 'san juan') {
      return '1381400000';
    }
    if (lower == 'metro manila-pateros' || lower == 'pateros') {
      return '1381701000';
    }

    // 4. Check standard provinces list
    for (var p in standardProvinces) {
      final pNameLower = p.name.toLowerCase();
      if (pNameLower == lower || p.code == trimmed || pNameLower.contains(lower) || lower.contains(pNameLower)) {
        return p.code;
      }
    }

    // If it's already a numeric PSGC code
    if (RegExp(r'^\d+$').hasMatch(trimmed)) {
      return trimmed;
    }

    return trimmed;
  }

  /// Resolve a City/Municipality name (e.g. "Ermita", "Calamba City", "NO CITY") to its ERPNext Link ID / PSGC Code
  static String resolveCityId(String? raw, [List<PsgcLocation>? dynamicLocations, String? provinceFilter]) {
    if (raw == null || raw.trim().isEmpty || raw.trim() == '-') return '';
    _ensurePsgcSynchronousFallback();
    final trimmed = raw.trim();
    final lower = trimmed.toLowerCase();

    // 0. If provinceFilter is given, check strictly within that province's cities first
    if (provinceFilter != null && provinceFilter.trim().isNotEmpty) {
      final provId = resolveProvinceId(provinceFilter, dynamicLocations);
      final scoped = _psgcCitiesByProvince[provId];
      if (scoped != null && scoped.isNotEmpty) {
        for (final c in scoped) {
          if (c.locationLabel.trim().toLowerCase() == lower ||
              c.name.toLowerCase() == lower ||
              (c.psgcCode != null && c.psgcCode == trimmed)) {
            return c.name;
          }
        }
      }
    }

    // 1. Check dynamic locations from ERPNext (preferring City type)
    if (dynamicLocations != null && dynamicLocations.isNotEmpty) {
      final cityMatch = dynamicLocations.firstWhere(
        (loc) =>
            loc.locationType.toLowerCase() == 'city' &&
            (loc.locationLabel.trim().toLowerCase() == lower ||
                loc.name.toLowerCase() == lower ||
                (loc.psgcCode != null && loc.psgcCode == trimmed)),
        orElse: () => PsgcLocation(name: '', locationLabel: '', locationType: ''),
      );
      if (cityMatch.name.isNotEmpty) return cityMatch.name;
    }

    // 2. Check strictly City-typed PSGC index first
    if (_psgcById.containsKey(trimmed) && _psgcById[trimmed]!.locationType.toLowerCase() == 'city') {
      return _psgcById[trimmed]!.name;
    }
    if (_psgcCityByLabelLower.containsKey(lower)) {
      return _psgcCityByLabelLower[lower]!.name;
    }
    if (lower == 'no city') return '2090101000';

    // 3. Known ERPNext City / District aliases
    if (lower == 'ermita') {
      return '1380608000';
    }
    if (lower == 'malate') {
      return '1380610000';
    }
    if (lower == 'intramuros') {
      return '1380609000';
    }
    if (lower == 'tondo') {
      return '1380601000';
    }
    if (lower == 'binondo') {
      return '1380602000';
    }
    if (lower == 'quiapo') {
      return '1380603000';
    }
    if (lower == 'san nicolas') {
      return '1380604000';
    }
    if (lower == 'santa cruz' || lower == 'sta cruz') {
      return '1380605000';
    }
    if (lower == 'sampaloc') {
      return '1380606000';
    }
    if (lower == 'san miguel') {
      return '1380607000';
    }
    if (lower == 'paco') {
      return '1380611000';
    }
    if (lower == 'pandacan') {
      return '1380612000';
    }
    if (lower == 'port area') {
      return '1380613000';
    }
    if (lower == 'santa ana' || lower == 'sta ana') {
      return '1380614000';
    }
    if (lower == 'city of manila' || lower == 'manila city' || lower == 'manila') {
      return '1380600000';
    }
    if (lower == 'makati' || lower == 'makati city') {
      return '1380300000';
    }
    if (lower == 'quezon city' || lower == 'qc') {
      return '1381300000';
    }
    if (lower == 'pasig' || lower == 'pasig city') {
      return '1381200000';
    }
    if (lower == 'taguig' || lower == 'taguig city' || lower == 'bgc' || lower == 'bonifacio global city') {
      return '1381500000';
    }
    if (lower == 'mandaluyong' || lower == 'mandaluyong city') {
      return '1380500000';
    }
    if (lower == 'marikina' || lower == 'marikina city') {
      return '1380700000';
    }
    if (lower == 'pasay' || lower == 'pasay city') {
      return '1381100000';
    }
    if (lower == 'paranaque' || lower == 'parañaque' || lower == 'paranaque city') {
      return '1381000000';
    }
    if (lower == 'las pinas' || lower == 'las piñas' || lower == 'las pinas city') {
      return '1380200000';
    }
    if (lower == 'muntinlupa' || lower == 'muntinlupa city') {
      return '1380800000';
    }
    if (lower == 'caloocan' || lower == 'caloocan city') {
      return '1380100000';
    }
    if (lower == 'malabon' || lower == 'malabon city') {
      return '1380400000';
    }
    if (lower == 'navotas' || lower == 'navotas city') {
      return '1380900000';
    }
    if (lower == 'valenzuela' || lower == 'valenzuela city') {
      return '1381600000';
    }
    if (lower == 'san juan' || lower == 'san juan city') {
      return '1381400000';
    }
    if (lower == 'pateros') {
      return '1381701000';
    }

    // 4. Standard cities list
    for (var c in standardCities) {
      final cNameLower = c.name.toLowerCase();
      if (cNameLower == lower || c.code == trimmed || cNameLower.startsWith(lower) || lower.startsWith(cNameLower)) {
        return c.code;
      }
    }

    // If it's already a numeric PSGC code
    if (RegExp(r'^\d+$').hasMatch(trimmed)) {
      return trimmed;
    }

    return trimmed;
  }

  /// Resolve a Barangay name or PSGC ID to its ERPNext Link ID / PSGC Code
  static String resolveBarangayId(
    String? raw, {
    String? cityFilter,
    String? provinceFilter,
    List<PsgcLocation>? dynamicLocations,
  }) {
    if (raw == null || raw.trim().isEmpty || raw.trim() == '-') return '';
    _ensurePsgcSynchronousFallback();
    final trimmed = raw.trim();
    final lower = trimmed.toLowerCase();

    if (RegExp(r'^\d{9,10}[A-Za-z]?$').hasMatch(trimmed)) return trimmed;
    if (lower == 'no barangay') return '2090101002';

    // 1. Scoped lookup inside selected City's barangays first
    if (cityFilter != null && cityFilter.trim().isNotEmpty) {
      final cityId = resolveCityId(cityFilter, dynamicLocations, provinceFilter);
      final scoped = _psgcBarangaysByCity[cityId];
      if (scoped != null && scoped.isNotEmpty) {
        for (final b in scoped) {
          if (b.locationLabel.trim().toLowerCase() == lower ||
              b.name.toLowerCase() == lower ||
              (b.psgcCode != null && b.psgcCode == trimmed)) {
            return b.name;
          }
        }
      }
    }

    // 2. Dynamic locations passed in
    if (dynamicLocations != null && dynamicLocations.isNotEmpty) {
      final match = dynamicLocations.firstWhere(
        (loc) =>
            loc.locationType.toLowerCase() == 'barangay' &&
            (loc.locationLabel.trim().toLowerCase() == lower ||
                loc.name.toLowerCase() == lower ||
                (loc.psgcCode != null && loc.psgcCode == trimmed)),
        orElse: () => PsgcLocation(name: '', locationLabel: '', locationType: ''),
      );
      if (match.name.isNotEmpty) return match.name;
    }

    // 3. Registered Barangay index
    if (_psgcBarangayByLabelLower.containsKey(lower)) {
      return _psgcBarangayByLabelLower[lower]!.name;
    }
    return trimmed;
  }

  /// Resolve a Barangay PSGC ID to its human-readable Barangay name
  static String resolveBarangayName(String? raw, [List<PsgcLocation>? dynamicLocations]) {
    if (raw == null || raw.trim().isEmpty || raw.trim() == '-') return '';
    _ensurePsgcSynchronousFallback();
    final trimmed = raw.trim();
    if (trimmed == '2090101002') return 'NO BARANGAY';

    if (dynamicLocations != null && dynamicLocations.isNotEmpty) {
      final match = dynamicLocations.firstWhere(
        (loc) => loc.name == trimmed || loc.psgcCode == trimmed || loc.name.toLowerCase() == trimmed.toLowerCase(),
        orElse: () => PsgcLocation(name: '', locationLabel: '', locationType: ''),
      );
      if (match.locationLabel.isNotEmpty && !RegExp(r'^\d+$').hasMatch(match.locationLabel)) {
        return match.locationLabel.trim();
      }
    }

    if (_psgcById.containsKey(trimmed) && _psgcById[trimmed]!.locationLabel.isNotEmpty) {
      return _psgcById[trimmed]!.locationLabel.trim();
    }
    if (_dynamicPsgcLocations.containsKey(trimmed) && !RegExp(r'^\d+$').hasMatch(_dynamicPsgcLocations[trimmed]!)) {
      return _dynamicPsgcLocations[trimmed]!;
    }
    return trimmed;
  }

  /// Resolve a Region name to its ERPNext Link ID / PSGC Code
  static String resolveRegionId(String? raw, [List<PsgcLocation>? dynamicLocations]) {
    if (raw == null || raw.trim().isEmpty || raw.trim() == '-') return '';
    _ensurePsgcSynchronousFallback();
    final trimmed = raw.trim();
    if (RegExp(r'^\d{10}$').hasMatch(trimmed)) return trimmed;
    final lower = trimmed.toLowerCase();

    // 1. Dynamic locations passed in (preferring Region type)
    if (dynamicLocations != null && dynamicLocations.isNotEmpty) {
      final match = dynamicLocations.firstWhere(
        (loc) =>
            loc.locationType.toLowerCase() == 'region' &&
            (loc.locationLabel.trim().toLowerCase() == lower || loc.name.toLowerCase() == lower),
        orElse: () => PsgcLocation(name: '', locationLabel: '', locationType: ''),
      );
      if (match.name.isNotEmpty) return match.name;
    }

    // 2. Registered live/bundled PSGC Regions (exact match first)
    if (_psgcRegionByLabelLower.containsKey(lower)) {
      return _psgcRegionByLabelLower[lower]!.name;
    }
    if (_psgcById.containsKey(trimmed) && _psgcById[trimmed]!.locationType.toLowerCase() == 'region') {
      return _psgcById[trimmed]!.name;
    }

    // 3. Explicit normalized aliases for Region IV-A (CALABARZON), NIR, NCR, NO REGION, MIMAROPA, BARMM, CAR
    if (lower.contains('calabarzon') || lower.contains('region iv-a') || lower.contains('region iv - calabarzon') || lower == 'region 4a') {
      return '0400000000';
    }
    if (lower == 'nir' || lower.contains('negros island') || lower.contains('(nir)')) {
      return '1800000000';
    }
    if (lower == 'no region' || lower == 'no-region') {
      return '2000000000';
    }
    if (lower == 'ncr' || lower.contains('national capital')) {
      return '1300000000';
    }
    if (lower.contains('mimaropa') || lower.contains('region iv-b') || lower == 'region 4b') {
      return '1700000000';
    }
    if (lower == 'car' || lower.contains('cordillera')) {
      return '1400000000';
    }
    if (lower == 'barmm' || lower.contains('bangsamoro')) {
      return '1900000000';
    }

    // 4. Bidirectional substring match against registered PSGC Regions
    if (lower.length > 2) {
      for (final r in _psgcRegions) {
        final rLower = r.locationLabel.trim().toLowerCase();
        if (rLower == lower || rLower.contains(lower) || lower.contains(rLower)) {
          return r.name;
        }
      }
    }

    // 5. Standard fallback Regions list (exact + bidirectional match)
    for (var r in standardRegions) {
      final rLower = r.name.toLowerCase();
      if (rLower == lower || r.code == trimmed) {
        return r.code;
      }
      if (lower.length > 2 && (rLower.contains(lower) || lower.contains(rLower))) {
        return r.code;
      }
    }

    return trimmed;
  }

  /// Automatically derive Region name from a Province name or PSGC code
  static String resolveRegionFromProvince(String? provinceNameOrCode) {
    if (provinceNameOrCode == null || provinceNameOrCode.trim().isEmpty) return '';
    _ensurePsgcSynchronousFallback();
    final trimmed = provinceNameOrCode.trim();

    // Check direct parent mapping
    if (_provinceToRegionMap.containsKey(trimmed.toLowerCase())) {
      return _provinceToRegionMap[trimmed.toLowerCase()]!.locationLabel;
    }
    final provId = resolveProvinceId(trimmed);
    if (_provinceToRegionMap.containsKey(provId)) {
      return _provinceToRegionMap[provId]!.locationLabel;
    }

    // Special case for Metro Manila
    if (trimmed.toLowerCase().contains('metro manila') || provId.startsWith('13')) {
      final ncr = _psgcRegions.where((r) => r.name == '1300000000').firstOrNull;
      if (ncr != null) return ncr.locationLabel;
      return 'NCR';
    }

    if (provId.length >= 2) {
      final regPrefix = provId.substring(0, 2);
      for (var r in _psgcRegions) {
        if (r.name.startsWith(regPrefix)) {
          return r.locationLabel;
        }
      }
      for (var r in standardRegions) {
        if (r.code.startsWith(regPrefix)) {
          return r.name;
        }
      }
    }
    return '';
  }

  /// Comprehensively resolves all workplace location fields (Workplace, Region, Province, City)
  /// ensuring that NONE of them are EVER empty during HCP Profiling submissions.
  /// 
  /// Automatically resolves missing provinces/cities from PSGC geographic hierarchy,
  /// institution address keywords, or regional defaults.
  static ResolvedWorkplaceLocation resolveCompleteWorkplaceLocation({
    String? workplaceNameOrId,
    String? institutionIdOrName,
    String? institutionName,
    String? rawRegion,
    String? regionIdOrName,
    String? rawProvince,
    String? provinceIdOrName,
    String? rawCity,
    String? cityIdOrName,
    String? streetAddress,
    Iterable<Institution>? institutions,
    List<PsgcLocation>? dynamicLocations,
  }) {
    Institution? instMatch;
    final wpInput = (workplaceNameOrId ?? institutionIdOrName ?? institutionName ?? '').trim();
    final wpNameHint = (institutionName ?? '').trim();
    if (wpInput.isNotEmpty || wpNameHint.isNotEmpty) {
      final pool = institutions ?? _dynamicInstitutions.entries.map((e) => Institution(name: e.key, institutionName: e.value));
      if (wpInput.isNotEmpty) {
        instMatch = pool.where((i) =>
            i.name.toLowerCase() == wpInput.toLowerCase() ||
            i.institutionName.toLowerCase() == wpInput.toLowerCase()
        ).firstOrNull;
      }
      if (instMatch == null && wpNameHint.isNotEmpty) {
        instMatch = pool.where((i) =>
            i.institutionName.toLowerCase() == wpNameHint.toLowerCase() ||
            i.name.toLowerCase() == wpNameHint.toLowerCase()
        ).firstOrNull;
      }
      if (instMatch == null && wpInput.toUpperCase().startsWith('INST-')) {
        final staticHuman = _staticInstitutions[wpInput.toUpperCase()];
        if (staticHuman != null && staticHuman.isNotEmpty) {
          instMatch = pool.where((i) =>
              i.institutionName.toLowerCase() == staticHuman.toLowerCase()
          ).firstOrNull;
        }
      }
    }

    final effWpName = (institutionName != null && institutionName.trim().isNotEmpty)
        ? institutionName.trim()
        : ((instMatch != null && instMatch.institutionName.isNotEmpty)
            ? instMatch.institutionName
            : resolveInstitutionName(wpInput, institutions?.toList()));
    final effWpId = (instMatch != null && instMatch.name.isNotEmpty)
        ? instMatch.name
        : resolveInstitutionId(wpNameHint.isNotEmpty ? wpNameHint : wpInput, institutions?.toList());
    final finalWpName = effWpName.isNotEmpty ? effWpName : (wpInput.isNotEmpty ? wpInput : 'Workplace');
    final finalWpId = effWpId.isNotEmpty
        ? effWpId
        : (wpInput.isNotEmpty
            ? wpInput
            : ((institutions != null && institutions.isNotEmpty) ? institutions.first.name : 'INST-00001'));

    final givenCity = (cityIdOrName != null && cityIdOrName.trim().isNotEmpty && cityIdOrName.trim() != '-')
        ? cityIdOrName.trim()
        : ((rawCity != null && rawCity.trim().isNotEmpty && rawCity.trim() != '-') ? rawCity.trim() : '');
    final instCity = (instMatch?.rawCityMunicipality ?? instMatch?.cityMunicipality ?? '').trim();
    String candCity = givenCity.isNotEmpty ? givenCity : (instCity.isNotEmpty && instCity != '-' ? instCity : '');

    final givenProv = (provinceIdOrName != null && provinceIdOrName.trim().isNotEmpty && provinceIdOrName.trim() != '-')
        ? provinceIdOrName.trim()
        : ((rawProvince != null && rawProvince.trim().isNotEmpty && rawProvince.trim() != '-') ? rawProvince.trim() : '');
    final instProv = (instMatch?.rawProvinceName ?? instMatch?.provinceName ?? '').trim();
    String candProv = givenProv.isNotEmpty ? givenProv : (instProv.isNotEmpty && instProv != '-' ? instProv : '');

    final givenReg = (regionIdOrName != null && regionIdOrName.trim().isNotEmpty && regionIdOrName.trim() != '-')
        ? regionIdOrName.trim()
        : ((rawRegion != null && rawRegion.trim().isNotEmpty && rawRegion.trim() != '-') ? rawRegion.trim() : '');
    final instReg = (instMatch?.rawRegionName ?? instMatch?.regionName ?? '').trim();
    String candReg = givenReg.isNotEmpty ? givenReg : (instReg.isNotEmpty && instReg != '-' ? instReg : '');

    final combinedLocText = '$finalWpName ${instMatch?.streetAddress ?? ''} ${streetAddress ?? ''}'.toLowerCase();

    // 1. Infer City if empty
    if (candCity.isEmpty) {
      if (combinedLocText.contains('taguig') || combinedLocText.contains('bgc') || combinedLocText.contains('bonifacio') || combinedLocText.contains('global city')) {
        candCity = 'Taguig';
      } else if (combinedLocText.contains('makati') || combinedLocText.contains('ayala') || combinedLocText.contains('legaspi') || combinedLocText.contains('salcedo')) {
        candCity = 'Makati';
      } else if (combinedLocText.contains('quezon city') || combinedLocText.contains('qc') || combinedLocText.contains('east ave') || combinedLocText.contains('quezon ave') || combinedLocText.contains('diliman') || combinedLocText.contains('cubao')) {
        candCity = 'Quezon City';
      } else if (combinedLocText.contains('pasig') || combinedLocText.contains('ortigas')) {
        candCity = 'Pasig';
      } else if (combinedLocText.contains('alabang') || combinedLocText.contains('muntinlupa') || combinedLocText.contains('filinvest')) {
        candCity = 'Muntinlupa';
      } else if (combinedLocText.contains('san juan') || combinedLocText.contains('greenhills')) {
        candCity = 'San Juan';
      } else if (combinedLocText.contains('mandaluyong') || combinedLocText.contains('shaw') || combinedLocText.contains('wack wack')) {
        candCity = 'Mandaluyong';
      } else if (combinedLocText.contains('manila') || combinedLocText.contains('ermita') || combinedLocText.contains('taft') || combinedLocText.contains('santa cruz') || combinedLocText.contains('sta cruz') || combinedLocText.contains('sampaloc') || combinedLocText.contains('binondo')) {
        candCity = 'Manila';
      } else if (combinedLocText.contains('marikina')) {
        candCity = 'Marikina';
      } else if (combinedLocText.contains('pasay') || combinedLocText.contains('roxas')) {
        candCity = 'Pasay';
      } else if (combinedLocText.contains('paranaque') || combinedLocText.contains('parañaque') || combinedLocText.contains('sucat') || combinedLocText.contains('bf homes')) {
        candCity = 'Parañaque';
      } else if (combinedLocText.contains('las pinas') || combinedLocText.contains('las piñas')) {
        candCity = 'Las Piñas';
      } else if (combinedLocText.contains('caloocan') || combinedLocText.contains('monumento')) {
        candCity = 'Caloocan';
      } else if (combinedLocText.contains('valenzuela')) {
        candCity = 'Valenzuela';
      } else if (combinedLocText.contains('malabon')) {
        candCity = 'Malabon';
      } else if (combinedLocText.contains('navotas')) {
        candCity = 'Navotas';
      } else if (combinedLocText.contains('pateros')) {
        candCity = 'Pateros';
      } else if (combinedLocText.contains('cebu')) {
        candCity = 'Cebu City';
      } else if (combinedLocText.contains('davao')) {
        candCity = 'Davao City';
      } else if (combinedLocText.contains('iloilo')) {
        candCity = 'Iloilo City';
      } else if (combinedLocText.contains('bacolod')) {
        candCity = 'Bacolod City';
      } else if (combinedLocText.contains('baguio')) {
        candCity = 'Baguio City';
      } else if (combinedLocText.contains('angeles')) {
        candCity = 'Angeles City';
      } else if (combinedLocText.contains('san fernando')) {
        candCity = 'City of San Fernando';
      } else if (combinedLocText.contains('cagayan de oro') || combinedLocText.contains('cdo')) {
        candCity = 'Cagayan de Oro City';
      } else if (combinedLocText.contains('general santos') || combinedLocText.contains('gensan')) {
        candCity = 'General Santos City';
      } else if (combinedLocText.contains('batangas')) {
        candCity = 'Batangas City';
      } else if (combinedLocText.contains('lipa')) {
        candCity = 'Lipa City';
      } else if (combinedLocText.contains('lucena')) {
        candCity = 'Lucena City';
      } else if (combinedLocText.contains('calamba')) {
        candCity = 'Calamba City';
      } else if (combinedLocText.contains('santa rosa') || combinedLocText.contains('sta rosa')) {
        candCity = 'City of Santa Rosa';
      } else if (combinedLocText.contains('binan') || combinedLocText.contains('biñan')) {
        candCity = 'City of Biñan';
      } else if (combinedLocText.contains('san pedro')) {
        candCity = 'City of San Pedro';
      } else if (combinedLocText.contains('cabuyao')) {
        candCity = 'City of Cabuyao';
      } else if (combinedLocText.contains('bacoor')) {
        candCity = 'City of Bacoor';
      } else if (combinedLocText.contains('imus')) {
        candCity = 'City of Imus';
      } else if (combinedLocText.contains('dasmarinas') || combinedLocText.contains('dasmariñas')) {
        candCity = 'City of Dasmariñas';
      } else if (combinedLocText.contains('general trias') || combinedLocText.contains('gen trias')) {
        candCity = 'City of General Trias';
      } else if (combinedLocText.contains('malolos')) {
        candCity = 'City of Malolos';
      } else if (combinedLocText.contains('meycauayan')) {
        candCity = 'City of Meycauayan';
      } else if (combinedLocText.contains('san jose del monte') || combinedLocText.contains('sjdm')) {
        candCity = 'City of San Jose del Monte';
      }
    }

    // 2. Infer Province if empty
    if (candProv.isEmpty) {
      final cityLower = candCity.toLowerCase();
      const ncrCities = [
        'manila', 'quezon city', 'taguig', 'makati', 'pasig', 'muntinlupa',
        'san juan', 'mandaluyong', 'marikina', 'pasay', 'parañaque', 'paranaque',
        'las piñas', 'las pinas', 'caloocan', 'valenzuela', 'malabon', 'navotas', 'pateros'
      ];
      if (ncrCities.any((c) => cityLower.contains(c))) {
        candProv = 'Metro Manila';
      } else if (cityLower.contains('cebu')) {
        candProv = 'Cebu';
      } else if (cityLower.contains('davao')) {
        candProv = 'Davao del Sur';
      } else if (cityLower.contains('iloilo')) {
        candProv = 'Iloilo';
      } else if (cityLower.contains('bacolod')) {
        candProv = 'Negros Occidental';
      } else if (cityLower.contains('baguio')) {
        candProv = 'Benguet';
      } else if (cityLower.contains('angeles') || cityLower.contains('san fernando') || combinedLocText.contains('pampanga')) {
        candProv = 'Pampanga';
      } else if (cityLower.contains('malolos') || cityLower.contains('meycauayan') || cityLower.contains('marilao') || combinedLocText.contains('bulacan')) {
        candProv = 'Bulacan';
      } else if (cityLower.contains('bacoor') || cityLower.contains('imus') || cityLower.contains('dasmarinas') || cityLower.contains('dasmariñas') || combinedLocText.contains('cavite')) {
        candProv = 'Cavite';
      } else if (cityLower.contains('calamba') || cityLower.contains('santa rosa') || cityLower.contains('binan') || cityLower.contains('biñan') || combinedLocText.contains('laguna')) {
        candProv = 'Laguna';
      } else if (cityLower.contains('batangas') || cityLower.contains('lipa')) {
        candProv = 'Batangas';
      } else if (cityLower.contains('lucena') || combinedLocText.contains('quezon')) {
        candProv = 'Quezon';
      } else if (combinedLocText.contains('rizal') || cityLower.contains('antipolo')) {
        candProv = 'Rizal';
      } else {
        for (final p in standardProvinces) {
          if (combinedLocText.contains(p.name.toLowerCase())) {
            candProv = p.name;
            break;
          }
        }
      }

      if (candProv.isEmpty && candReg.isNotEmpty) {
        final regDigits = candReg.replaceAll(RegExp(r'\D'), '');
        if (regDigits.startsWith('13') || candReg.toLowerCase().contains('ncr') || candReg.toLowerCase().contains('capital')) {
          candProv = 'Metro Manila';
        } else if (regDigits.startsWith('01')) {
          candProv = 'Ilocos Norte';
        } else if (regDigits.startsWith('02')) {
          candProv = 'Isabela';
        } else if (regDigits.startsWith('03')) {
          candProv = 'Bulacan';
        } else if (regDigits.startsWith('04')) {
          candProv = 'Cavite';
        } else if (regDigits.startsWith('05')) {
          candProv = 'Albay';
        } else if (regDigits.startsWith('06')) {
          candProv = 'Iloilo';
        } else if (regDigits.startsWith('07')) {
          candProv = 'Cebu';
        } else if (regDigits.startsWith('08')) {
          candProv = 'Leyte';
        } else if (regDigits.startsWith('09')) {
          candProv = 'Zamboanga del Sur';
        } else if (regDigits.startsWith('10')) {
          candProv = 'Misamis Oriental';
        } else if (regDigits.startsWith('11')) {
          candProv = 'Davao del Sur';
        } else if (regDigits.startsWith('12')) {
          candProv = 'South Cotabato';
        } else if (regDigits.startsWith('14')) {
          candProv = 'Benguet';
        } else if (regDigits.startsWith('15')) {
          candProv = 'Maguindanao del Norte';
        } else if (regDigits.startsWith('16')) {
          candProv = 'Agusan del Norte';
        } else if (regDigits.startsWith('17')) {
          candProv = 'Palawan';
        }
      }

      if (candProv.isEmpty) {
        candProv = 'Metro Manila';
      }
    }

    // 3. Infer Region if empty
    if (candReg.isEmpty) {
      final regFromProv = resolveRegionFromProvince(candProv);
      if (regFromProv.isNotEmpty) {
        candReg = regFromProv;
      } else {
        candReg = 'National Capital Region (NCR)';
      }
    }

    // 4. Infer City if still empty
    if (candCity.isEmpty) {
      if (candProv.toLowerCase().contains('metro manila') || candReg.toLowerCase().contains('ncr')) {
        candCity = 'Manila';
      } else if (candProv.toLowerCase().contains('cebu')) {
        candCity = 'Cebu City';
      } else if (candProv.toLowerCase().contains('davao')) {
        candCity = 'Davao City';
      } else if (candProv.toLowerCase().contains('iloilo')) {
        candCity = 'Iloilo City';
      } else if (candProv.toLowerCase().contains('cavite')) {
        candCity = 'City of Dasmariñas';
      } else if (candProv.toLowerCase().contains('laguna')) {
        candCity = 'Calamba City';
      } else if (candProv.toLowerCase().contains('bulacan')) {
        candCity = 'City of Malolos';
      } else if (candProv.toLowerCase().contains('pampanga')) {
        candCity = 'City of San Fernando';
      } else {
        candCity = 'Manila';
      }
    }

    // 5. Final resolution to official PSGC Link IDs and human-readable names
    final resolvedCityName = resolveCityName(candCity, dynamicLocations);
    final resolvedCityId = resolveCityId(candCity, dynamicLocations);
    final finalCityName = resolvedCityName.isNotEmpty ? resolvedCityName : candCity;
    var finalCityId = resolvedCityId.isNotEmpty ? resolvedCityId : candCity;
    if (finalCityId == '133900000' || finalCityId.startsWith('1339')) {
      finalCityId = '1380608000'; // Ermita, Manila in ERPNext
    }

    final resolvedProvName = resolveProvinceName(candProv, dynamicLocations);
    final resolvedProvId = resolveProvinceId(candProv, dynamicLocations);
    final finalProvName = resolvedProvName.isNotEmpty ? resolvedProvName : candProv;
    var finalProvId = resolvedProvId.isNotEmpty ? resolvedProvId : candProv;
    if (finalProvId == '1376000000' || finalProvId.startsWith('1376')) {
      finalProvId = '1380600000'; // Metro Manila in ERPNext
    }

    final resolvedRegName = resolveRegionName(candReg, dynamicLocations);
    final resolvedRegId = resolveRegionId(candReg, dynamicLocations);
    final finalRegName = resolvedRegName.isNotEmpty ? resolvedRegName : candReg;
    var finalRegId = resolvedRegId.isNotEmpty ? resolvedRegId : candReg;
    if (finalRegId.isEmpty || finalRegId == '-') {
      finalRegId = '1300000000';
    }

    return ResolvedWorkplaceLocation(
      regionId: finalRegId.isNotEmpty ? finalRegId : '1300000000',
      regionName: finalRegName.isNotEmpty ? finalRegName : 'National Capital Region (NCR)',
      provinceId: finalProvId.isNotEmpty ? finalProvId : '1380600000',
      provinceName: finalProvName.isNotEmpty ? finalProvName : 'Metro Manila',
      cityId: finalCityId.isNotEmpty ? finalCityId : '1380608000',
      cityName: finalCityName.isNotEmpty ? finalCityName : 'Manila',
      workplaceId: finalWpId,
      workplaceName: finalWpName,
    );
  }

  /// Resolve program / branch name to official ERPNext Branch name
  static String resolveProgramBranch(String? raw) {
    if (raw == null || raw.trim().isEmpty) return 'Abbott Diabetes Care';
    final trimmed = raw.trim();
    final lower = trimmed.toLowerCase();
    if (lower == 'adc' || lower.contains('abbott diabetes') || lower == 'abbott') {
      return 'Abbott Diabetes Care';
    }
    if (lower.contains('corenergy')) {
      return 'COREnergy';
    }
    if (lower.contains('bayer')) {
      if (lower.contains('team 3')) return 'Bayer Consumer Health - Team 3';
      if (lower.contains('team 2')) return 'Bayer Consumer Health - Team 2';
      if (lower.contains('team 1')) return 'Bayer Consumer Health - Team 1';
      if (lower.contains('free clinician') || lower.contains('fcp')) return 'Bayer Free Clinician Program';
      if (lower.contains('pharma')) return 'Bayer Pharma';
      return 'Bayer Consumer Health - Team 1';
    }
    if (lower.contains('ritemed') || lower == 'rtmd') {
      if (lower.contains('dental')) return 'RITEMED DENTAL';
      return 'RTMD';
    }
    if (lower.contains('vivaro')) {
      return 'VIVARO';
    }
    if (lower.contains('exeltis')) {
      return 'Exeltis (Philippines)';
    }
    if (lower.contains('taisho')) {
      if (lower.contains('pedia')) return 'Taisho Hospital Team - Pedia';
      if (lower.contains('primary') || lower.contains('adult')) return 'Taisho Hospital Team - Primary Care (Adult)';
      if (lower.contains('mdrp')) return 'Taisho PH-MDRP';
      if (lower.contains('merchandising') || lower.contains('tmp')) return 'Taisho Trade Merchandising Program';
      return 'Taisho Hospital Team - Primary Care (Adult)';
    }
    if (lower.contains('fonterra') || lower.contains('fon ')) {
      if (lower.contains('anlene')) return 'FONTERRA ANLENE';
      if (lower.contains('anmum') || lower.contains('hcap')) return 'FONTERRA ANMUM';
      return 'FONTERRA ANMUM';
    }
    if (lower.contains('biomerieux')) {
      return 'BIOMERIEUX';
    }
    if (lower.contains('pascual')) {
      return 'Pascual Dental Program';
    }
    if (lower.contains('gsk')) {
      return 'GSK HCP Profiling';
    }
    return trimmed;
  }

  /// Canonicalize a program name to its core key to handle synonyms across ERPNext
  static String canonicalizeProgram(String? raw) {
    if (raw == null) return '';
    final p = raw.trim().toLowerCase();
    if (p.isEmpty) return '';
    if (p == 'rtmd' || p.contains('ritemed') || p.startsWith('rtmd')) {
      return 'ritemed';
    }
    if (p == 'bch' || p.contains('bayer') || p.startsWith('bch')) {
      return 'bayer';
    }
    if (p == 'adc' || p.contains('abbott') || p.contains('adc-detailing') || p.startsWith('adc')) {
      return 'abbott';
    }
    if (p.contains('corenergy') || p.contains('cor energy')) {
      return 'corenergy';
    }
    if (p == 'inv' || p.contains('inova')) {
      return 'inova';
    }
    if (p.contains('vivaro') || p == 'vhsi') {
      return 'vivaro';
    }
    if (p.contains('exeltis')) {
      return 'exeltis';
    }
    if (p.contains('taisho') || p.contains('tppi')) {
      return 'taisho';
    }
    if (p.contains('fonterra') || p.contains('anmum') || p.contains('anlene') || p.contains('hcap')) {
      return 'fonterra';
    }
    if (p.contains('biomerieux')) {
      return 'biomerieux';
    }
    if (p.contains('nes')) {
      return 'nes';
    }
    if (p.contains('nurturemed')) {
      return 'nurturemed';
    }
    if (p.contains('pch')) {
      return 'pch';
    }
    if (p.contains('pharmabest')) {
      return 'pharmabest';
    }
    if (p.contains('pascual')) {
      return 'pascual';
    }
    if (p.contains('gsk')) {
      return 'gsk';
    }
    if (p.contains('tstacco')) {
      return 'tstacco';
    }
    if (p.contains('tstacc1')) {
      return 'tstacc1';
    }
    return p;
  }

  /// Checks if two program representations refer to the same program.
  /// Strictly rejects null/empty or non-matching programs.
  static bool isSameProgram(String? progA, String? progB) {
    if (progA == null || progB == null) return false;
    final a = progA.trim().toLowerCase();
    final b = progB.trim().toLowerCase();
    if (a.isEmpty || b.isEmpty) return false;
    if (a == 'all' || b == 'all') return true;
    if (a == b) return true;

    final canonA = canonicalizeProgram(a);
    final canonB = canonicalizeProgram(b);
    if (canonA.isNotEmpty && canonB.isNotEmpty && canonA == canonB) {
      return true;
    }

    return a.contains(b) || b.contains(a);
  }

  /// Normalize an ERPNext Company name or acronym to the official full Company * name.
  static String normalizeCompanyFullName(String? rawCompany) {
    if (rawCompany == null) return '';
    final trimmed = rawCompany.trim();
    if (trimmed.isEmpty || trimmed.toLowerCase() == 'none' || trimmed.toLowerCase() == 'null') {
      return '';
    }
    final upper = trimmed.toUpperCase();
    if (upper == 'PIMS' || upper.contains('PROFESSIONAL INSIGHTS MARKETING SERVICES')) {
      return 'Professional Insights Marketing Services';
    }
    if (upper == 'PMII' || upper.contains('PROFESSIONAL MARKETING INSIGHTS')) {
      return 'Professional Marketing Insights Inc.';
    }
    if (upper == 'PMI' || upper.contains('PHARMLINE MEDFORCE')) {
      return 'Pharmline Medforce Inc.';
    }
    return trimmed;
  }

  /// Check whether an Employee branch string is an administrative/corporate unit rather than a field program branch.
  static bool _isAdminOrCorporateBranch(String? rawBranch) {
    if (rawBranch == null) return true;
    final u = rawBranch.trim().toUpperCase();
    if (u.isEmpty || u == 'NONE' || u == 'NULL' || u == 'ALL') return true;
    const adminBranches = {
      'PIMS-ADMIN',
      'PMII-ADMIN',
      'PMI-ADMIN',
      'HUMAN RESOURCE',
      'FINANCE',
      'COMPLIANCE',
      'GENERAL SERVICES',
      'WAREHOUSE',
      'LEARNING & DEVELOPMENT',
      'CORPORATE INNOVATION GROUP',
      'INTERN',
    };
    if (adminBranches.contains(u)) return true;
    if (u.startsWith('SFE -') || u.endsWith('-ADMIN')) return true;
    return false;
  }

  /// Resolve a program or branch string to its official ERPNext Employee (Company *, Branch) pair
  /// approved by the Compliance Department in accordance with the Data Privacy Act of 2012.
  /// Target format: "<Company *> <Branch Acronym>"
  /// Examples:
  ///   - RiteMed -> "Professional Insights Marketing Services RTMD"
  ///   - Taisho Pedia -> "Professional Marketing Insights Inc. TPPI - Pedia"
  static Map<String, String> _resolveProgramToCompanyAndBranch(String? rawProgramOrBranch) {
    final trimmed = (rawProgramOrBranch ?? '').trim();
    final lower = trimmed.toLowerCase();

    if (lower.contains('ritemed') || lower == 'rtmd' || lower.startsWith('rtmd')) {
      final branch = lower.contains('dental') ? 'RITEMED DENTAL' : 'RTMD';
      return {
        'company': 'Professional Insights Marketing Services',
        'branch': branch,
      };
    }
    if (lower.contains('taisho') || lower.contains('tppi')) {
      String branch = 'TPPI - PCT';
      if (lower.contains('pedia')) {
        branch = 'TPPI - Pedia';
      } else if (lower.contains('mdr')) {
        branch = 'TPPI - MDR';
      } else if (lower.contains('merchandising') || lower.contains('tmp')) {
        branch = 'TPPI - TMP';
      } else if (lower.contains('pct') || lower.contains('primary') || lower.contains('adult')) {
        branch = 'TPPI - PCT';
      }
      return {
        'company': 'Professional Marketing Insights Inc.',
        'branch': branch,
      };
    }
    if (lower.contains('abbott') || lower == 'adc' || lower.startsWith('adc')) {
      String branch = 'ADC-Detailing';
      if (lower.contains('group start')) {
        branch = 'ADC-Group Start';
      } else if (lower.contains('nutrition')) {
        branch = 'Abbott Nutrition Detailing Program';
      } else if (lower.contains('ensure coordinator')) {
        branch = 'Abbott Ensure Coordinator';
      } else if (lower.contains('ensure in-clinic')) {
        branch = 'Abbott Ensure In-clinic';
      }
      return {
        'company': 'Professional Marketing Insights Inc.',
        'branch': branch,
      };
    }
    if (lower.contains('bayer') || lower == 'bch' || lower.startsWith('bch')) {
      String branch = 'BCH';
      if (lower.contains('free clinician') || lower.contains('fcp')) {
        branch = 'Bayer Free Clinician Program';
      } else if (lower.contains('pharma')) {
        branch = 'Bayer Pharma';
      }
      return {
        'company': 'Professional Marketing Insights Inc.',
        'branch': branch,
      };
    }
    if (lower.contains('fonterra') || lower.contains('anmum') || lower.contains('anlene') || lower.contains('hcap') || lower.startsWith('fon ')) {
      String branch = 'FONTERRA ANMUM';
      if (lower.contains('anlene')) {
        branch = lower.contains('activation') ? 'FON Anlene Activation' : 'FONTERRA ANLENE';
      }
      return {
        'company': 'Pharmline Medforce Inc.',
        'branch': branch,
      };
    }
    if (lower.contains('gsk')) {
      final branch = lower.contains('cme') ? 'GSK CME' : 'GSK HCP';
      return {
        'company': 'Pharmline Medforce Inc.',
        'branch': branch,
      };
    }
    if (lower.contains('corenergy') || lower.contains('cor energy')) {
      return {
        'company': 'Pharmline Medforce Inc.',
        'branch': 'COREnergy',
      };
    }
    if (lower.contains('vivaro') || lower == 'vhsi') {
      return {
        'company': 'Professional Marketing Insights Inc.',
        'branch': 'VIVARO',
      };
    }
    if (lower.contains('biomerieux')) {
      return {
        'company': 'Professional Marketing Insights Inc.',
        'branch': 'BIOMERIEUX',
      };
    }
    if (lower.contains('pascual')) {
      return {
        'company': 'Professional Marketing Insights Inc.',
        'branch': 'Pascual Dental Program',
      };
    }
    if (lower.contains('exeltis')) {
      return {
        'company': 'Professional Marketing Insights Inc.',
        'branch': 'Exeltis (Philippines)',
      };
    }
    if (lower.contains('galderma')) {
      return {
        'company': 'Professional Marketing Insights Inc.',
        'branch': 'GALDERMA',
      };
    }
    if (lower.contains('sanofi') || lower == 'san-ope') {
      String branch = 'San-Ope';
      if (lower.contains('gem')) {
        branch = 'SANOFI GEM';
      } else if (lower.contains('fc') || lower.contains('free clinician')) {
        branch = 'SANOFI FC';
      }
      return {
        'company': 'Professional Insights Marketing Services',
        'branch': branch,
      };
    }
    if (lower.contains('kenvue')) {
      return {
        'company': 'Professional Insights Marketing Services',
        'branch': 'KENVUE',
      };
    }
    if (lower.contains('aepd') || lower.contains('epd abbott')) {
      return {
        'company': 'Pharmline Medforce Inc.',
        'branch': 'AEPD',
      };
    }
    if (lower.contains('pbeat')) {
      return {
        'company': 'Professional Marketing Insights Inc.',
        'branch': 'PBEAT',
      };
    }
    if (lower.contains('asap')) {
      return {
        'company': 'Professional Marketing Insights Inc.',
        'branch': 'ASAP',
      };
    }
    if (lower.contains('i-care') || lower.contains('in-clinic activation')) {
      return {
        'company': 'Professional Marketing Insights Inc.',
        'branch': 'i-CARE',
      };
    }
    if (lower.contains('i-grow') || lower.contains('igrow') || lower.contains('pediasure')) {
      return {
        'company': 'Professional Marketing Insights Inc.',
        'branch': 'I-Grow',
      };
    }
    if (lower.contains('gena')) {
      return {
        'company': 'Professional Marketing Insights Inc.',
        'branch': 'GENA',
      };
    }
    if (lower.contains('pedia complement') || lower.contains('pediatric complement')) {
      return {
        'company': 'Professional Marketing Insights Inc.',
        'branch': 'Pedia Complement',
      };
    }
    if (lower == 'nes' || lower.startsWith('nes ')) {
      return {
        'company': 'Professional Insights Marketing Services',
        'branch': 'NES',
      };
    }
    if (lower.contains('nurturemed')) {
      return {
        'company': 'Professional Marketing Insights Inc.',
        'branch': 'Nurturemed',
      };
    }
    if (lower.contains('pharmabest')) {
      return {
        'company': 'Professional Insights Marketing Services',
        'branch': 'Pharmabest',
      };
    }

    if (trimmed.isNotEmpty && trimmed.toLowerCase() != 'all') {
      final cleaned = trimmed.replaceFirst(RegExp(r'^(PMII|PIMS|PMI)\s+', caseSensitive: false), '').trim();
      return {
        'company': 'Professional Marketing Insights Inc.',
        'branch': cleaned,
      };
    }

    return {
      'company': 'Professional Insights Marketing Services',
      'branch': '',
    };
  }

  /// Resolve DPA of 2012 Compliant Consent Entity Name based on the logged-in Employee's
  /// mandatory "Company *" field and "Branch" field (or active program selection).
  /// Format: "<Company *> <Branch>" (e.g., "Professional Insights Marketing Services RTMD",
  /// "Professional Marketing Insights Inc. TPPI - Pedia").
  static Map<String, String> resolveConsentCompanyDetails({
    String? activeProgram,
    String? employeeCompany,
    String? employeeBranch,
    String? employeeDepartment,
  }) {
    const privacyUrl = 'http://pims-marketing.com/privacy';
    final cleanProg = (activeProgram != null && activeProgram.trim().toLowerCase() != 'all')
        ? activeProgram.trim()
        : '';
    final empComp = normalizeCompanyFullName(employeeCompany);
    final empBr = (employeeBranch ?? '').trim();
    final empDept = (employeeDepartment ?? '').trim();
    final hasProgramBranchOnEmp = !_isAdminOrCorporateBranch(empBr);

    final bool empMatchesActiveProgram = cleanProg.isEmpty ||
        (hasProgramBranchOnEmp && isSameProgram(cleanProg, empBr)) ||
        (empDept.isNotEmpty && isSameProgram(cleanProg, empDept));

    String resolvedCompany = '';
    String resolvedBranch = '';

    if (empMatchesActiveProgram && (empComp.isNotEmpty || hasProgramBranchOnEmp)) {
      final lookupSource = hasProgramBranchOnEmp
          ? empBr
          : (cleanProg.isNotEmpty ? cleanProg : empDept);
      final mapped = _resolveProgramToCompanyAndBranch(lookupSource);

      resolvedCompany = empComp.isNotEmpty ? empComp : (mapped['company'] ?? 'Professional Insights Marketing Services');

      if (hasProgramBranchOnEmp) {
        final mappedFromBr = _resolveProgramToCompanyAndBranch(empBr);
        resolvedBranch = (mappedFromBr['branch'] != null && mappedFromBr['branch']!.isNotEmpty)
            ? mappedFromBr['branch']!
            : empBr;
      } else {
        resolvedBranch = mapped['branch'] ?? '';
      }
    } else if (cleanProg.isNotEmpty) {
      final mapped = _resolveProgramToCompanyAndBranch(cleanProg);
      resolvedCompany = mapped['company'] ?? 'Professional Marketing Insights Inc.';
      resolvedBranch = mapped['branch'] ?? cleanProg;
    } else if (empComp.isNotEmpty) {
      resolvedCompany = empComp;
      resolvedBranch = hasProgramBranchOnEmp ? empBr : '';
    } else {
      resolvedCompany = 'Professional Insights Marketing Services';
      resolvedBranch = '';
    }

    final combinedLabel = resolvedBranch.isNotEmpty
        ? '$resolvedCompany $resolvedBranch'.trim()
        : resolvedCompany.trim();

    return {
      'company': resolvedCompany,
      'branch': resolvedBranch,
      'fullName': combinedLabel,
      'shortName': combinedLabel,
      'privacyUrl': privacyUrl,
    };
  }
}

/// Structured validation result for newly proposed Institution / Dental Clinic names.
class InstitutionNameValidationResult {
  final bool isValid;
  final String? errorCode;
  final String? errorMessage;
  final String? suggestedFix;

  const InstitutionNameValidationResult({
    required this.isValid,
    this.errorCode,
    this.errorMessage,
    this.suggestedFix,
  });

  const InstitutionNameValidationResult.valid()
      : isValid = true,
        errorCode = null,
        errorMessage = null,
        suggestedFix = null;

  const InstitutionNameValidationResult.invalid({
    required String this.errorCode,
    required String this.errorMessage,
    this.suggestedFix,
  }) : isValid = false;
}

/// Centralized institution naming, auto-spacing, Title-Case formatting, ALL-CAPS blocking,
/// location-only blocking, and Dental Clinic suffix enforcement used by both
/// `ProposeInstitutionDialog` and `ApiService.createInstitutionRequest`.
class InstitutionNameValidator {
  static const Set<String> _knownAcronyms = {
    'BGC', 'SM', 'UST', 'PGH', 'DMD', 'DDS', 'MD', 'ENT', 'OB', 'GYN',
    'SLMC', 'MMC', 'MDH', 'TMC', 'CSMC', 'NKTI', 'VMMC', 'PCMC', 'EAMC',
    'DLSU', 'DLSUMC', 'PHC', 'LCP', 'POC', 'NCR', 'CDO', 'UP', 'FEU',
    'UE', 'CEU', 'MCU', 'LPU', 'NU', 'PLM', 'PUP', 'ADMU', 'USTH',
    'CAR', 'NIR', 'BARMM', 'URT', 'PMI', 'PIMS', 'PMII', 'PH',
    'II', 'III', 'IV', 'VI', 'VII', 'VIII', 'IX', 'X',
  };

  static const Set<String> _titleCaseConnectors = {
    'of', 'and', 'the', 'in', 'at', 'by', 'for', 'to', 'on',
    'de', 'del', 'dela', 'los', 'las', 'la', 'ng', 'sa',
  };

  /// Legitimate words ending in `dental` or `clinic` that must NOT be auto-split.
  static const Set<String> _doNotSplitCompoundWords = {
    'incidental', 'occidental', 'accidental', 'transcendental', 'coincidental',
    'predental', 'interdental', 'subdental', 'nondental', 'postdental',
    'extradental', 'intradental', 'periodontal', 'endodontal', 'orthodontal',
    'polyclinic', 'subclinic', 'preclinic', 'multiclinic', 'miniclinic',
    'superclinic', 'teleclinic', 'bioclinic',
  };

  /// Common Filipino surnames / given names that also appear inside multi-word PSGC
  /// location names (e.g. `Santa Cruz`, `General Santos`, `San Juan`) and therefore must
  /// NEVER be stripped as standalone location words unless matched as the full multi-word phrase.
  static const Set<String> _surnameSafeWords = {
    'cruz', 'santos', 'reyes', 'garcia', 'mendoza', 'torres', 'flores', 'ramos',
    'bautista', 'aquino', 'castro', 'villanueva', 'perez', 'delgado', 'morales',
    'rivera', 'gomez', 'fernandez', 'gonzales', 'lopez', 'martinez', 'rodriguez',
    'hernandez', 'rosa', 'maria', 'jose', 'pedro', 'pablo', 'juan', 'miguel',
    'antonio', 'vicente', 'rafael', 'isidro', 'fernando', 'carlos', 'nicolas',
    'marcos', 'felipe', 'gabriel', 'mateo', 'andres', 'luis', 'manuel',
    'francisco', 'leon', 'aurora', 'victoria', 'esperanza', 'mercedes', 'rosario',
    'gloria', 'carmen', 'elena', 'teresa', 'isabel', 'clara', 'ana', 'rita',
    'luz', 'paz', 'fe', 'sol', 'luna', 'silva', 'vega', 'maravilla', 'josh',
    'pascual', 'roque', 'diego', 'lorenzo', 'clemente', 'emilio', 'enrique',
    'ramon', 'ricardo', 'roberto', 'eduardo', 'alberto', 'arturo', 'alfredo',
    'benito', 'bonifacio', 'caesar', 'cesar', 'daniel', 'david', 'domingo',
    'esteban', 'felix', 'gregorio', 'ignacio', 'jaime', 'jesus', 'joaquin',
    'jorge', 'julian', 'lorenza', 'lucas', 'marcelo', 'mariano', 'martin',
    'nestor', 'oscar', 'patricio', 'paulo', 'raul', 'renato', 'rodolfo',
    'rodrigo', 'rolando', 'ruben', 'salvador', 'samuel', 'santiago', 'sergio',
    'simon', 'teodoro', 'tomas', 'valentin', 'victor', 'virgilio',
  };

  static const Set<String> _placeholderWords = {
    'na', 'n/a', 'none', 'null', 'nil', 'tbd', 'test', 'testing', 'sample',
    'asdf', 'qwerty', 'xxx', 'unknown', 'pending', 'temp', 'temporary', 'draft',
  };

  static const Set<String> _geographicDescriptors = {
    'city', 'municipality', 'province', 'region', 'barangay', 'brgy', 'baranggay',
    'poblacion', 'district', 'subdivision', 'village', 'phase', 'zone', 'street',
    'st', 'ave', 'avenue', 'rd', 'road', 'blvd', 'boulevard', 'highway', 'hwy',
    'philippines', 'ph', 'phils', 'pilipinas', 'luzon', 'visayas', 'mindanao',
    'metro', 'capital', 'national', 'island', 'islands', 'north', 'south', 'east',
    'west', 'northern', 'southern', 'eastern', 'western', 'central', 'del', 'norte',
    'sur', 'oriental', 'occidental', 'of', 'the', 'in', 'at', 'near',
  };

  /// Curated PH cities, municipalities, provinces, regions, and common abbreviations
  /// (diacritic-free lowercase) so location-only detection works identically offline & online.
  static const Set<String> _curatedLocationPhrases = {
    // Regions & aliases
    'ncr', 'national capital region', 'metro manila', 'calabarzon', 'mimaropa',
    'bicol', 'bicol region', 'ilocos', 'ilocos region', 'cagayan valley',
    'central luzon', 'western visayas', 'central visayas', 'eastern visayas',
    'zamboanga peninsula', 'northern mindanao', 'davao region', 'soccsksargen',
    'caraga', 'cordillera', 'cordillera administrative region', 'car', 'nir',
    'negros island', 'negros island region', 'barmm', 'armm', 'bangsamoro',
    'region i', 'region ii', 'region iii', 'region iv', 'region iv a', 'region iv b',
    'region v', 'region vi', 'region vii', 'region viii', 'region ix', 'region x',
    'region xi', 'region xii', 'region xiii', 'region 1', 'region 2', 'region 3',
    'region 4', 'region 4a', 'region 4b', 'region 5', 'region 6', 'region 7',
    'region 8', 'region 9', 'region 10', 'region 11', 'region 12', 'region 13',
    // NCR cities & major hubs
    'manila', 'city of manila', 'quezon city', 'qc', 'makati', 'makati city',
    'taguig', 'taguig city', 'bgc', 'bonifacio global city', 'pasig', 'pasig city',
    'pasay', 'pasay city', 'paranaque', 'paranaque city', 'las pinas', 'las pinas city',
    'mandaluyong', 'mandaluyong city', 'marikina', 'marikina city', 'caloocan',
    'caloocan city', 'malabon', 'malabon city', 'navotas', 'navotas city',
    'valenzuela', 'valenzuela city', 'muntinlupa', 'muntinlupa city', 'alabang',
    'san juan', 'san juan city', 'pateros', 'ortigas', 'cubao', 'diliman',
    'ermita', 'malate', 'tondo', 'binondo', 'quiapo', 'sampaloc', 'intramuros',
    'sucat', 'bicutan', 'bf homes', 'novaliches', 'fairview', 'commonwealth',
    // Rizal, Cavite, Laguna, Batangas, Bulacan, Pampanga & major provinces/cities
    'rizal', 'antipolo', 'cainta', 'taytay', 'binangonan', 'angono', 'morong',
    'tanay', 'baras', 'pililla', 'jalajala', 'cardona', 'montalban', 'rodriguez',
    'san mateo', 'teresa',
    'cavite', 'bacoor', 'imus', 'dasmarinas', 'general trias', 'gen trias',
    'cavite city', 'tagaytay', 'tanza', 'kawit', 'silang', 'carmona', 'trece martires',
    'naic', 'noveleta', 'amadeo', 'alfonso', 'indang', 'maragondon', 'mendez',
    'laguna', 'calamba', 'santa rosa', 'sta rosa', 'binan', 'san pedro', 'cabuyao',
    'san pablo', 'los banos', 'santa cruz', 'sta cruz', 'pagsanjan', 'siniloan',
    'batangas', 'lipa', 'tanauan', 'santo tomas', 'sto tomas', 'nasugbu', 'balayan',
    'lemery', 'bauan', 'taal', 'calaca', 'malvar', 'ibaan',
    'bulacan', 'malolos', 'meycauayan', 'san jose del monte', 'sjdm', 'marilao',
    'bocaue', 'balagtas', 'guiguinto', 'plaridel', 'baliuag', 'baliwag', 'pulilan',
    'hagonoy', 'calumpit', 'obando', 'santa maria', 'sta maria', 'norzagaray', 'pandi',
    'pampanga', 'angeles', 'san fernando', 'mabalacat', 'guagua', 'lubao', 'apalit',
    'arayat', 'mexico', 'porac', 'floridablanca', 'magalang', 'candaba', 'macabebe',
    'tarlac', 'nueva ecija', 'cabanatuan', 'zambales', 'olongapo', 'subic', 'bataan',
    'balanga', 'pangasinan', 'dagupan', 'urdaneta', 'alaminos', 'lingayen',
    'la union', 'ilocos norte', 'laoag', 'ilocos sur', 'vigan', 'benguet', 'baguio',
    'cagayan', 'tuguegarao', 'isabela', 'cauayan', 'ilagan', 'nueva vizcaya',
    'quezon', 'lucena', 'tayabas', 'sariaya', 'candelaria', 'gumaca',
    'camarines sur', 'camarines norte', 'naga', 'iriga', 'albay', 'legazpi', 'tabaco',
    'sorsogon', 'catanduanes', 'masbate', 'mindoro', 'oriental mindoro',
    'occidental mindoro', 'calapan', 'marinduque', 'romblon', 'palawan', 'puerto princesa',
    'cebu', 'cebu city', 'mandaue', 'lapu lapu', 'talisay', 'danao', 'toledo', 'carcar',
    'bohol', 'tagbilaran', 'negros occidental', 'bacolod', 'silay', 'bago', 'kabankalan',
    'negros oriental', 'dumaguete', 'siquijor', 'iloilo', 'iloilo city', 'aklan', 'kalibo',
    'boracay', 'capiz', 'roxas', 'antique', 'guimaras', 'leyte', 'tacloban', 'ormoc',
    'samar', 'catbalogan', 'calbayog', 'biliran',
    'davao', 'davao city', 'davao del sur', 'davao del norte', 'tagum', 'panabo', 'digos',
    'mati', 'cagayan de oro', 'misamis oriental', 'misamis occidental', 'ozamiz', 'iligan',
    'lanao del norte', 'lanao del sur', 'marawi', 'bukidnon', 'malaybalay', 'valencia',
    'zamboanga', 'zamboanga city', 'pagadian', 'dipolog', 'general santos', 'gensan',
    'south cotabato', 'koronadal', 'cotabato', 'kidapawan', 'sultan kudarat', 'sarangani',
    'butuan', 'agusan del norte', 'agusan del sur', 'surigao', 'surigao city',
    'maguindanao', 'sulu', 'tawi tawi', 'basilan',
  };

  static Set<String>? _cachedLocationPhrases;
  static int _cachedPsgcCount = -1;

  static Set<String> _getKnownLocationPhrases({
    String? selectedRegion,
    String? selectedProvince,
    String? selectedCity,
    String? selectedBarangay,
  }) {
    final psgcLen = LocationResolver.getRegions().length;
    if (_cachedLocationPhrases == null || _cachedPsgcCount != psgcLen) {
      final phrases = <String>{..._curatedLocationPhrases};
      void addNormalizedLocation(String rawLoc) {
        final norm = LocationResolver.normalizeInstitutionKey(rawLoc);
        if (norm.length < 2) return;
        phrases.add(norm);
        // Strip leading "city of " / "municipality of " so "City of Parañaque" also registers "paranaque"
        final strippedPrefix = norm
            .replaceFirst(RegExp(r'^(city|municipality|province|region|barangay|brgy)\s+of\s+'), '')
            .replaceFirst(RegExp(r'\s+(city|municipality|province|region)$'), '')
            .trim();
        if (strippedPrefix.length >= 2) {
          // Only add single-word stripped form if it's NOT a common Filipino surname
          if (strippedPrefix.contains(' ') || !_surnameSafeWords.contains(strippedPrefix)) {
            phrases.add(strippedPrefix);
          }
        }
      }

      for (final r in LocationResolver.getRegions()) {
        addNormalizedLocation(r);
      }
      for (final p in LocationResolver.getProvincesForRegion(null)) {
        addNormalizedLocation(p);
      }
      for (final c in LocationResolver.getCitiesForProvince(null)) {
        addNormalizedLocation(c);
      }
      _cachedLocationPhrases = phrases;
      _cachedPsgcCount = psgcLen;
    }

    final extraLocs = [selectedRegion, selectedProvince, selectedCity, selectedBarangay]
        .where((s) => s != null && s.trim().isNotEmpty)
        .cast<String>()
        .toList();
    if (extraLocs.isEmpty) return _cachedLocationPhrases!;

    final merged = <String>{..._cachedLocationPhrases!};
    for (final raw in extraLocs) {
      final norm = LocationResolver.normalizeInstitutionKey(raw);
      if (norm.length >= 2) {
        merged.add(norm);
        final stripped = norm
            .replaceFirst(RegExp(r'^(city|municipality|province|region|barangay|brgy)\s+of\s+'), '')
            .replaceFirst(RegExp(r'\s+(city|municipality|province|region)$'), '')
            .trim();
        if (stripped.length >= 2 && (stripped.contains(' ') || !_surnameSafeWords.contains(stripped))) {
          merged.add(stripped);
        }
      }
    }
    return merged;
  }

  /// Automatically inserts missing spaces around punctuation (`Dr.Juan` -> `Dr. Juan`),
  /// camelCase boundaries (`JoshDentalClinic` -> `Josh Dental Clinic`), and smashed
  /// `dentalclinic` / `<name>dental` / `<name>clinic` words, while collapsing repeated spaces.
  static String applyAutoSpacing(String raw, {bool preserveTrailingSpace = true}) {
    if (raw.isEmpty) return '';
    final bool hasTrailingSpace = preserveTrailingSpace && RegExp(r'\s$').hasMatch(raw);

    String s = raw;
    // 1. Space after abbreviations/punctuation like "Dr.Juan", "St.Luke", "Clinic,Manila"
    s = s.replaceAllMapped(
      RegExp(r'([A-Za-zÀ-ÿ]{2,}\.)([A-Za-zÀ-ÿ])'),
      (m) => '${m.group(1)} ${m.group(2)}',
    );
    s = s.replaceAllMapped(
      RegExp(r'([,;:])([A-Za-zÀ-ÿ0-9])'),
      (m) => '${m.group(1)} ${m.group(2)}',
    );

    // 2. Split camelCase boundaries (e.g. "JoshDentalClinic" -> "Josh Dental Clinic")
    // while keeping names like "McDonald" intact.
    s = s.replaceAllMapped(
      RegExp(r'([a-zà-ÿ])([A-ZÀ-Ý])'),
      (m) {
        final idx = m.start;
        if (idx >= 1 &&
            s[idx].toLowerCase() == 'c' &&
            s[idx - 1].toLowerCase() == 'm') {
          return m.group(0)!;
        }
        return '${m.group(1)} ${m.group(2)}';
      },
    );

    // 3. Split smashed "dentalclinic", "<name>dental", and "<name>clinic" tokens
    s = s.replaceAllMapped(RegExp(r'[A-Za-zÀ-ÿ]{6,}'), (m) {
      final token = m.group(0)!;
      final lower = token.toLowerCase();
      if (_doNotSplitCompoundWords.contains(lower)) return token;

      // e.g. "dentalclinic" or "joshdentalclinic"
      final dcIdx = lower.indexOf('dentalclinic');
      if (dcIdx >= 0) {
        final prefix = token.substring(0, dcIdx);
        final dentalPart = token.substring(dcIdx, dcIdx + 6);
        final clinicPart = token.substring(dcIdx + 6, dcIdx + 12);
        final suffix = token.substring(dcIdx + 12);
        final parts = <String>[
          if (prefix.isNotEmpty) prefix,
          dentalPart,
          clinicPart,
          if (suffix.isNotEmpty) suffix,
        ];
        return parts.join(' ');
      }

      // e.g. "joshdental" -> "josh dental"
      if (lower.endsWith('dental') && lower.length >= 8) {
        final prefix = token.substring(0, token.length - 6);
        final dentalPart = token.substring(token.length - 6);
        return '$prefix $dentalPart';
      }

      // e.g. "maravillaclinic" -> "maravilla clinic"
      if (lower.endsWith('clinic') && lower.length >= 8) {
        final prefix = token.substring(0, token.length - 6);
        final clinicPart = token.substring(token.length - 6);
        return '$prefix $clinicPart';
      }

      return token;
    });

    // 4. Collapse consecutive spaces and strip leading spaces
    s = s.replaceAll(RegExp(r'[ \t]{2,}'), ' ').replaceFirst(RegExp(r'^[ \t]+'), '');
    if (!hasTrailingSpace) {
      s = s.trimRight();
    } else if (s.isNotEmpty && !s.endsWith(' ')) {
      s = '$s ';
    }
    return s;
  }

  /// True when [raw] is written in ALL CAPS (e.g. `JOSH DENTAL CLINIC`, `MARAVILLA DENTAL`)
  /// rather than clean Title Case. Short whitelisted acronyms inside a Title-Case name
  /// (e.g. `Smile Dental Clinic - BGC`, `JRM Dental Clinic`) are allowed.
  static bool isAllCapsName(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return false;

    final lettersOnly = trimmed.replaceAll(RegExp(r'[^A-Za-zÀ-ÿ]'), '');
    if (lettersOnly.length < 4) return false;

    // 1. Entire name is all uppercase (e.g. "JOSH DENTAL CLINIC", "SMILE")
    if (lettersOnly == lettersOnly.toUpperCase() && lettersOnly != lettersOnly.toLowerCase()) {
      // Allow a single standalone known acronym only if < 5 chars; never allow full ALL-CAPS clinic names
      if (!_knownAcronyms.contains(trimmed.toUpperCase())) {
        return true;
      }
    }

    // 2. Inspect individual alphabetic words
    final words = trimmed
        .split(RegExp(r'[\s\-_/.,&()]+'))
        .where((w) => RegExp(r'[A-Za-zÀ-ÿ]').hasMatch(w))
        .toList();

    int allCapsNonAcronymWords = 0;
    for (final w in words) {
      final alpha = w.replaceAll(RegExp(r'[^A-Za-zÀ-ÿ]'), '');
      if (alpha.length < 3) continue;
      final isUpper = alpha == alpha.toUpperCase() && alpha != alpha.toLowerCase();
      if (!isUpper) continue;
      if (_knownAcronyms.contains(alpha.toUpperCase())) continue;

      // Any single 5+ letter shouting word (e.g. "MARAVILLA Dental Clinic") is rejected
      if (alpha.length >= 5) return true;
      allCapsNonAcronymWords++;
    }

    // Two or more 3-4 letter ALL-CAPS words (e.g. "JOSH CARE Dental Clinic") are rejected
    return allCapsNonAcronymWords >= 2;
  }

  /// Converts any messy, unspaced, or ALL-CAPS institution name into clean Title Case
  /// (e.g. `JOSH DENTAL CLINIC` -> `Josh Dental Clinic`, `dr.juan dentalclinic` -> `Dr. Juan Dental Clinic`).
  static String toCleanTitleCase(String raw) {
    final spaced = applyAutoSpacing(raw, preserveTrailingSpace: false).trim();
    if (spaced.isEmpty) return '';

    final words = spaced.split(' ');
    final formatted = <String>[];

    for (int i = 0; i < words.length; i++) {
      final word = words[i];
      if (word.isEmpty) continue;

      // Preserve punctuation-only separators (e.g. "-", "&", "/")
      if (!RegExp(r'[A-Za-zÀ-ÿ0-9]').hasMatch(word)) {
        formatted.add(word);
        continue;
      }

      final prevWasSeparator = i == 0 ||
          (formatted.isNotEmpty && RegExp(r'^[-–—/:(]$').hasMatch(formatted.last));

      // Format hyphenated / slashed sub-segments independently
      final converted = word.replaceAllMapped(RegExp(r"[A-Za-zÀ-ÿ0-9']+"), (m) {
        final seg = m.group(0)!;
        final upper = seg.toUpperCase();
        final lower = seg.toLowerCase();

        // Keep explicit known acronyms uppercase (e.g., BGC, DMD, UST, II, III)
        if (_knownAcronyms.contains(upper)) {
          return upper;
        }
        // Keep short connectors lowercase when not at start of title or after separator
        if (!prevWasSeparator && m.start == 0 && _titleCaseConnectors.contains(lower)) {
          return lower;
        }
        // Handle possessives like "Luke's" -> keep "'s" lowercase
        if (lower.isEmpty) return lower;
        return lower[0].toUpperCase() + lower.substring(1);
      });
      formatted.add(converted);
    }

    return formatted.join(' ');
  }

  /// Removes matched PH geographic location phrases/tokens and generic facility tokens
  /// from [raw], returning ONLY the distinctive clinic/doctor identity tokens.
  ///
  /// Example:
  /// - `"Parañaque"` -> `[]`
  /// - `"Parañaque Dental Clinic"` -> `[]`
  /// - `"BINANGONAN RIZAL - MARAVILLA DENTAL"` -> `['maravilla']`
  /// - `"Dr. Cruz Dental Clinic"` -> `['cruz']`
  static List<String> extractNonLocationCoreTokens(
    String raw, {
    String? selectedRegion,
    String? selectedProvince,
    String? selectedCity,
    String? selectedBarangay,
  }) {
    final norm = LocationResolver.normalizeInstitutionKey(raw);
    if (norm.isEmpty) return const [];

    final locationPhrases = _getKnownLocationPhrases(
      selectedRegion: selectedRegion,
      selectedProvince: selectedProvince,
      selectedCity: selectedCity,
      selectedBarangay: selectedBarangay,
    );

    final tokens = norm.split(' ').where((t) => t.isNotEmpty).toList();
    final List<String> remaining = [];

    int i = 0;
    while (i < tokens.length) {
      // Greedily match multi-word location phrases (4, 3, then 2 tokens) first
      int matchedSpan = 0;
      for (int span = 4; span >= 2; span--) {
        if (i + span <= tokens.length) {
          final phrase = tokens.sublist(i, i + span).join(' ');
          if (locationPhrases.contains(phrase)) {
            matchedSpan = span;
            break;
          }
        }
      }
      if (matchedSpan > 0) {
        i += matchedSpan;
        continue;
      }

      final tok = tokens[i];
      i++;

      if (tok.length < 2) continue;
      if (_geographicDescriptors.contains(tok)) continue;
      if (LocationResolver.genericInstitutionTokens.contains(tok)) continue;
      if (!_surnameSafeWords.contains(tok) && locationPhrases.contains(tok)) continue;

      remaining.add(tok);
    }

    return remaining;
  }

  /// True when [raw] consists strictly of geographic location names / descriptors
  /// (e.g. `"Parañaque"`, `"Parañaque City"`, `"Binangonan, Rizal"`, `"Metro Manila"`, `"NCR"`),
  /// with ZERO facility words or distinctive clinic/doctor identifiers.
  static bool isLocationOnlyPhrase(
    String raw, {
    String? selectedRegion,
    String? selectedProvince,
    String? selectedCity,
    String? selectedBarangay,
  }) {
    final norm = LocationResolver.normalizeInstitutionKey(raw);
    if (norm.isEmpty) return false;

    final locationPhrases = _getKnownLocationPhrases(
      selectedRegion: selectedRegion,
      selectedProvince: selectedProvince,
      selectedCity: selectedCity,
      selectedBarangay: selectedBarangay,
    );

    // Direct exact match against known location phrase
    if (locationPhrases.contains(norm)) return true;

    final tokens = norm.split(' ').where((t) => t.isNotEmpty).toList();
    if (tokens.isEmpty) return false;

    bool sawLocation = false;
    int i = 0;
    while (i < tokens.length) {
      int matchedSpan = 0;
      for (int span = 4; span >= 2; span--) {
        if (i + span <= tokens.length) {
          final phrase = tokens.sublist(i, i + span).join(' ');
          if (locationPhrases.contains(phrase)) {
            matchedSpan = span;
            break;
          }
        }
      }
      if (matchedSpan > 0) {
        sawLocation = true;
        i += matchedSpan;
        continue;
      }

      final tok = tokens[i];
      i++;

      if (_geographicDescriptors.contains(tok)) continue;
      if (!_surnameSafeWords.contains(tok) && locationPhrases.contains(tok)) {
        sawLocation = true;
        continue;
      }
      // Encountered a non-location word (e.g. "Maravilla", "Dental", "Hospital")
      return false;
    }

    return sawLocation;
  }

  /// Builds a clean suggested name that ends with `"Dental Clinic"` for quick 1-tap fixing.
  static String suggestDentalClinicName(String raw) {
    final clean = toCleanTitleCase(raw).trim();
    if (clean.isEmpty) return '';

    final lower = clean.toLowerCase();
    if (RegExp(r'\bdental\s+clinic\b').hasMatch(lower)) {
      return clean;
    }
    if (RegExp(r'\bdental$').hasMatch(lower)) {
      return '$clean Clinic';
    }
    if (RegExp(r'\bclinic$').hasMatch(lower)) {
      final replaced = clean.replaceFirst(RegExp(r'\bclinic$', caseSensitive: false), 'Dental Clinic');
      return replaced.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
    }
    return '$clean Dental Clinic';
  }

  /// Validates a proposed institution name against all data-hygiene & naming rules:
  /// 1. Minimum length & non-placeholder text
  /// 2. No ALL-CAPS names (e.g., `JOSH DENTAL CLINIC` is rejected with a Title-Case suggestion)
  /// 3. No location-only names (e.g., `Parañaque`, `Binangonan, Rizal`, `Parañaque Dental Clinic`)
  /// 4. No generic-only names (e.g., `Dental Clinic`, `Private Clinic`)
  /// 5. When [requireDentalClinic] is true, requires `"Dental Clinic"` in the facility name.
  static InstitutionNameValidationResult validate(
    String raw, {
    required bool requireDentalClinic,
    String? selectedRegion,
    String? selectedProvince,
    String? selectedCity,
    String? selectedBarangay,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return const InstitutionNameValidationResult.invalid(
        errorCode: 'empty',
        errorMessage: 'Workplace / Institution name is required.',
      );
    }
    if (trimmed.length < 3) {
      return const InstitutionNameValidationResult.invalid(
        errorCode: 'too_short',
        errorMessage: 'Please enter the complete clinic or facility name (at least 3 characters).',
      );
    }

    final norm = LocationResolver.normalizeInstitutionKey(trimmed);
    if (norm.isEmpty || _placeholderWords.contains(norm) || RegExp(r'^\d+$').hasMatch(norm)) {
      return const InstitutionNameValidationResult.invalid(
        errorCode: 'generic_only',
        errorMessage: 'Please enter a valid, real facility name (placeholders or numbers only are not allowed).',
      );
    }

    // 1. Reject ALL CAPS (e.g., "JOSH DENTAL CLINIC")
    if (isAllCapsName(trimmed)) {
      final fixedBase = toCleanTitleCase(trimmed);
      final fixed = requireDentalClinic ? suggestDentalClinicName(fixedBase) : fixedBase;
      return InstitutionNameValidationResult.invalid(
        errorCode: 'all_caps',
        errorMessage:
            'ALL CAPS names (e.g. "$trimmed") are not accepted. Please use clean Title Case like "$fixed".',
        suggestedFix: fixed,
      );
    }

    // 2. Reject pure location names (e.g. "Parañaque", "Parañaque City", "Binangonan, Rizal", "NCR")
    if (isLocationOnlyPhrase(
      trimmed,
      selectedRegion: selectedRegion,
      selectedProvince: selectedProvince,
      selectedCity: selectedCity,
      selectedBarangay: selectedBarangay,
    )) {
      return InstitutionNameValidationResult.invalid(
        errorCode: 'location_only',
        errorMessage:
            'Location-only names like "$trimmed" are not allowed. Enter the exact clinic or doctor name (e.g. "Smile Dental Clinic - $trimmed").',
      );
    }

    // 3. Check distinctive non-location core tokens
    final nonLocationCore = extractNonLocationCoreTokens(
      trimmed,
      selectedRegion: selectedRegion,
      selectedProvince: selectedProvince,
      selectedCity: selectedCity,
      selectedBarangay: selectedBarangay,
    );

    if (requireDentalClinic) {
      final hasDentalClinic = RegExp(r'\bdental\s+clinic\b').hasMatch(norm);

      // Block location + "Dental Clinic" with no clinic/doctor identifier (e.g. "Parañaque Dental Clinic")
      if (nonLocationCore.isEmpty) {
        final hasLocationToken = _containsAnyLocationToken(
          norm,
          selectedRegion: selectedRegion,
          selectedProvince: selectedProvince,
          selectedCity: selectedCity,
          selectedBarangay: selectedBarangay,
        );
        if (hasLocationToken) {
          return InstitutionNameValidationResult.invalid(
            errorCode: 'location_only',
            errorMessage:
                'Please include the specific clinic or doctor\'s name — a location alone (e.g. "$trimmed") is not enough for SFE verification.',
          );
        }
        return const InstitutionNameValidationResult.invalid(
          errorCode: 'generic_only',
          errorMessage:
              'Please enter the complete clinic or doctor\'s name (e.g. "Maravilla Dental Clinic"), not just generic words.',
        );
      }

      // 4. Require "Dental Clinic" in the name for Dental facilities
      if (!hasDentalClinic) {
        final suggested = suggestDentalClinicName(trimmed);
        return InstitutionNameValidationResult.invalid(
          errorCode: 'missing_dental_clinic',
          errorMessage:
              'Dental facilities must include "Dental Clinic" in the name (e.g. "$suggested").',
          suggestedFix: suggested,
        );
      }
    } else {
      // General mode: block generic-only names (e.g. "Clinic", "Hospital", "Private Clinic")
      final distinctive = LocationResolver.extractDistinctiveInstitutionTokens(trimmed);
      if (distinctive.isEmpty) {
        return const InstitutionNameValidationResult.invalid(
          errorCode: 'generic_only',
          errorMessage:
              'Please enter the complete institution name (generic words alone are not allowed).',
        );
      }
    }

    return const InstitutionNameValidationResult.valid();
  }

  static bool _containsAnyLocationToken(
    String norm, {
    String? selectedRegion,
    String? selectedProvince,
    String? selectedCity,
    String? selectedBarangay,
  }) {
    final locationPhrases = _getKnownLocationPhrases(
      selectedRegion: selectedRegion,
      selectedProvince: selectedProvince,
      selectedCity: selectedCity,
      selectedBarangay: selectedBarangay,
    );
    final tokens = norm.split(' ').where((t) => t.isNotEmpty).toList();
    for (int i = 0; i < tokens.length; i++) {
      for (int span = 3; span >= 1; span--) {
        if (i + span <= tokens.length) {
          final phrase = tokens.sublist(i, i + span).join(' ');
          if (span == 1 && _surnameSafeWords.contains(phrase)) continue;
          if (locationPhrases.contains(phrase)) return true;
        }
      }
    }
    return false;
  }
}

import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/hcp.dart';
import '../models/local_submission_draft.dart';
import '../models/submission.dart';
import '../models/lookup_models.dart';
import '../models/hcp_account.dart';
import '../app_config.dart';
import 'biometric_service.dart';
import 'notification_service.dart';
import 'app_logger.dart';
import 'db_helper.dart';
import 'geotag_service.dart';
import 'hcp_dental_filter.dart';
import 'hcp_practice_resolver.dart';
import 'institution_filter.dart';
import 'offline_auth_crypto.dart';
import 'specialization_filter.dart';
import 'territory_web_server.dart';

enum UserPosition {
  admin,
  manager,
  medRep,
  sfe,
}

/// Domain exception thrown when a MedRep attempts to propose an Institution that
/// already exists in ERPNext (regardless of capitalization, punctuation, institution_type,
/// or Pending Approval / Draft / Approved workflow state).
class DuplicateInstitutionException implements Exception {
  final Institution existingInstitution;
  final String message;

  DuplicateInstitutionException(this.existingInstitution)
      : message =
            'Institution "${existingInstitution.institutionName.isNotEmpty ? existingInstitution.institutionName : existingInstitution.name}" '
            '(${existingInstitution.name}${existingInstitution.status.isNotEmpty ? ', ${existingInstitution.status}' : ''}) '
            'already exists in the Institution masterlist. Please select it from the suggestions instead of submitting a duplicate.';

  @override
  String toString() => message;
}

/// Metadata for an existing ERPNext (or pending-sync) HCP Profile Submission that
/// already matches an intact local draft, preventing duplicate resubmission.
class DuplicateDraftSubmissionMatch {
  final HcpProfileSubmission existingSubmission;
  final String matchedBy;
  final String statusLabel;

  const DuplicateDraftSubmissionMatch({
    required this.existingSubmission,
    required this.matchedBy,
    required this.statusLabel,
  });

  String get submissionId => (existingSubmission.name ?? '').trim();

  String get doctorDisplayName {
    final full = (existingSubmission.hcpFullName ?? '').trim();
    if (full.isNotEmpty) return full;
    final fn = (existingSubmission.firstName ?? '').trim();
    final ln = (existingSubmission.lastName ?? '').trim();
    final joined = [if (fn.isNotEmpty) fn, if (ln.isNotEmpty) ln].join(' ').trim();
    if (joined.isNotEmpty) return joined;
    return existingSubmission.hcpName.trim();
  }

  String get submittedDate => (existingSubmission.submissionDate ?? '').trim();

  String get program => (existingSubmission.accountOrProgram ?? '').trim();
}

class ApiService extends ChangeNotifier {
  ApiService() {
    initServerConfig();
    checkOnlineStatus();
    _startAutoSyncTimer();
  }

  @visibleForTesting
  ApiService.forTest();

  // System Administrator Accounts (Identical functionality, purposes, counts, and permissions)
  static const Set<String> administratorEmails = {
    'lesantos@pims-marketing.com',
    'jptan@profinsights.biz',
    'crpineda@pims-marketing.com',
    'bsbenitez@profinsights.biz',
    'dahuinda@profinsights.biz',
    'ammiole@profinsights.biz',
    'administrator',
  };

  // User Position & Role Permissions
  UserPosition _userPosition = UserPosition.medRep;
  UserPosition get userPosition => _userPosition;

  // User Role Profile (Primary decider for workflow actions & permissions)
  String _userRoleProfile = '';
  String get userRoleProfile => _userRoleProfile;
  bool _isRoleAuthorized = true;
  bool get isRoleAuthorized => _isRoleAuthorized;
  String? loginErrorMessage;

  // Employee Metadata & Designation (Display indicator for who is logged in)
  String _userDesignation = '';
  String get userDesignation => _userDesignation;
  String? employeeId;
  String? employeeReportsTo;
  String? employeeCompany;
  String? employeeDepartment;
  String? employeeBranch;

  bool _sfeModeOverride = false;
  bool _hasSfeRole = false;
  bool get sfeModeOverride => _sfeModeOverride;
  void toggleSfeMode() {
    if (_userPosition != UserPosition.admin && _userPosition != UserPosition.sfe) {
      return;
    }
    _sfeModeOverride = !_sfeModeOverride;
    notifyListeners();
  }

  bool get isAdmin => _userPosition == UserPosition.admin && !_sfeModeOverride;
  bool get isManager => _userPosition == UserPosition.manager && !_sfeModeOverride;
  bool get isMedRep => _userPosition == UserPosition.medRep && !_sfeModeOverride;
  bool get isSfe => _userPosition == UserPosition.sfe || _hasSfeRole || (_userPosition == UserPosition.admin && _sfeModeOverride);
  bool get hasSfeRole => _hasSfeRole;
  bool get canManageAllDoctypes => isAdmin || isSfe;
  bool get canCreateOrEditDoctor => isAdmin || isSfe;
  bool get canCreateOrEditDoctorAccount => isAdmin || isSfe;

  /// Identifies District Sales Managers / District Managers who act as field supervisors.
  bool get isDsmUser {
    final des = _userDesignation.toLowerCase().trim();
    final rp = _userRoleProfile.toLowerCase().trim();
    return des.contains('district sales manager') ||
        des.contains('district manager') ||
        des == 'dsm' ||
        des == 'dm' ||
        rp == 'dsm' ||
        rp.contains('district sales manager') ||
        rp.contains('district manager');
  }

  /// Strict RBAC gate for the SQLite Offline Login Credential Vault.
  /// Ordinary field users (MedRep and DSM) are strictly denied access to vault metadata/revocation.
  /// Only privileged Managers (non-DSM), SFE Specialists, and System Administrators are authorized.
  bool get canAccessOfflineAuthVault =>
      isAuthenticated && (isAdmin || isSfe || (isManager && !isDsmUser));

  String get userPositionTitle {
    if (isSfe) return 'SFE';
    switch (_userPosition) {
      case UserPosition.admin:
        return 'Admin';
      case UserPosition.manager:
        return 'Manager';
      case UserPosition.medRep:
        return 'MedRep';
      case UserPosition.sfe:
        return 'SFE';
    }
  }

  /// Returns clean short / acronym title for the designation (e.g. Sales Rep, PHSR, PHSS, DSM, GM, etc.)
  String get userDesignationTitle {
    final des = _userDesignation.trim();
    final lower = des.toLowerCase();
    if (lower.contains('sales force effectiveness manager')) return 'SFE Mgr';
    if (isSfe) return 'SFE';
    if (des.isEmpty) {
      return userPositionTitle;
    }

    // Exact PMII / PIMS ERPNext Designations
    if (lower.contains('sales force effectiveness') || lower == 'sfe') return 'SFE';
    if (lower == 'sales representative') return 'Sales Rep';
    if (lower.contains('professional health specialist representative') || lower == 'phsr') return 'PHSR';
    if (lower.contains('professional health specialist supervisor') || lower == 'phss') return 'PHSS';
    if (lower.contains('virtual medical representative')) return 'V-MedRep';
    if (lower.contains('medical representative') || lower == 'medrep' || lower == 'mr') return 'MedRep';
    if (lower.contains('senior district manager')) return 'Sr. DM';
    if (lower.contains('district sales manager') || lower == 'dsm') return 'DSM';
    if (lower.contains('district manager') || lower == 'dm') return 'DM';
    if (lower.contains('regional sales manager') || lower == 'rsm') return 'RSM';
    if (lower.contains('area sales manager') || lower == 'asm') return 'ASM';
    if (lower.contains('general manager') || lower == 'gm') return 'GM';
    if (lower.contains('territory sales manager') || lower == 'tsm') return 'TSM';
    if (lower.contains('sales force effectiveness manager')) return 'SFE Mgr';
    if (lower.contains('trade pharmacy representative')) return 'TPR';
    if (lower.contains('trade merchandising representative')) return 'TMR';
    if (lower.contains('hospital account specialist')) return 'HAS';
    if (lower.contains('hospital account manager')) return 'HAM';
    if (lower.contains('field representative')) return 'Field Rep';
    if (lower.contains('product specialist') || lower == 'ps') return 'PS';
    if (lower.contains('program manager')) return 'Program Mgr';
    if (lower.contains('program head')) return 'Program Head';
    if (lower.contains('technical support') || lower == 'tech support') return 'Tech Support';
    if (lower.contains('it manager')) return 'IT Mgr';
    if (lower.contains('sales supervisor')) return 'Supervisor';
    if (lower.contains('team leader')) return 'TL';
    if (lower.contains('administrator') || lower == 'admin') return 'Admin';
    if (lower.contains('system manager') || lower.contains('system administrator')) return 'Sys Admin';

    // If string length is short enough (<= 15 chars), use it directly
    if (des.length <= 15) return des;

    // Otherwise generate acronym from capital letters or words
    final words = des.split(RegExp(r'\s+'));
    if (words.length > 1) {
      return words.map((w) => w.isNotEmpty ? w[0].toUpperCase() : '').join();
    }
    return des;
  }

  /// Converts raw exceptions / Frappe HTTP tracebacks into a single, accurate plain-English
  /// message matching the exact underlying error, appended with a clean `(Exception Error: <code>)` tag.
  static String formatUserFriendlyError(Object error, {String? actionLabel}) {
    if (error is DuplicateInstitutionException) {
      return error.message;
    }
    final raw = error.toString().replaceFirst(RegExp(r'^Exception:\s*'), '').trim();
    final lower = raw.toLowerCase();

    // Preserve clear, intentional in-app domain/validation/concurrency messages
    final hasRawTransportNoise = raw.contains('{') ||
        lower.contains('traceback') ||
        lower.contains('socketexception') ||
        lower.contains('clientexception') ||
        lower.contains('timeoutexception') ||
        RegExp(r'\b(http|rpc)\s+\d{3}\b', caseSensitive: false).hasMatch(raw);
    if (!hasRawTransportNoise &&
        (lower.startsWith('cannot submit') ||
            lower.startsWith('cannot update') ||
            lower.startsWith('cannot approve') ||
            lower.startsWith('cannot apply') ||
            lower.startsWith('please ') ||
            lower.startsWith('offline ') ||
            lower.startsWith('a workflow transaction') ||
            lower.startsWith('aborting approval') ||
            lower.startsWith('concurrency lock') ||
            lower.startsWith('maximum resubmissions') ||
            (lower.startsWith('doctor ') && lower.contains('locked')))) {
      return raw;
    }

    // Extract clean 3-digit HTTP status code if present (prioritize explicit HTTP/RPC/status markers)
    String? statusCode;
    final explicitHttpMatch = RegExp(
      r'(?:http|rpc|status|response|submission|institution|account|doctor|server)\s*(?:returned|code)?\s*[:=]?\s*(400|401|403|404|408|409|413|417|422|429|500|502|503|504)\b',
      caseSensitive: false,
    ).firstMatch(raw);
    if (explicitHttpMatch != null) {
      statusCode = explicitHttpMatch.group(1);
    } else {
      final anyCodeMatch = RegExp(
        r'\b(400|401|403|404|408|409|413|417|422|429|500|502|503|504)\b',
      ).firstMatch(raw);
      statusCode = anyCodeMatch?.group(1);
    }
    final codeSuffix = statusCode != null ? ' (Exception Error: $statusCode)' : '';

    // Parse embedded Frappe v15 JSON payload when available to isolate exact exc_type and message
    String excType = '';
    String excHeadline = '';
    String serverMessage = '';
    final jsonStart = raw.indexOf('{');
    if (jsonStart >= 0) {
      try {
        final decoded = jsonDecode(raw.substring(jsonStart));
        if (decoded is Map) {
          excType = (decoded['exc_type'] ?? '').toString().trim();
          final excRaw = (decoded['exception'] ?? '').toString().trim();
          if (excRaw.isNotEmpty) {
            excHeadline = excRaw.split('\n').first.trim();
          }
          final smRaw = decoded['_server_messages'];
          if (smRaw is String && smRaw.isNotEmpty) {
            final smList = jsonDecode(smRaw);
            if (smList is List && smList.isNotEmpty) {
              final firstEntry = smList.first is String ? jsonDecode(smList.first) : smList.first;
              if (firstEntry is Map && firstEntry['message'] != null) {
                serverMessage = firstEntry['message']
                    .toString()
                    .replaceAll(RegExp(r'<[^>]*>'), ' ')
                    .replaceAll(RegExp(r'\s+'), ' ')
                    .trim();
              }
            }
          } else if (decoded['message'] is String && decoded['message'].toString().trim().isNotEmpty) {
            serverMessage = decoded['message']
                .toString()
                .replaceAll(RegExp(r'<[^>]*>'), ' ')
                .replaceAll(RegExp(r'\s+'), ' ')
                .trim();
          }
        }
      } catch (_) {}
    }

    // Scoped detail text (avoids matching words in tracebacks or URL paths)
    final detailSource = [serverMessage, excHeadline]
        .where((s) => s.isNotEmpty)
        .join(' ')
        .trim();
    final detailLower = (detailSource.isNotEmpty ? detailSource : raw).toLowerCase();
    final excTypeLower = excType.toLowerCase();

    // 1. Network & timeout errors
    if (lower.contains('socketexception') ||
        lower.contains('failed host lookup') ||
        lower.contains('network is unreachable') ||
        lower.contains('connection refused') ||
        lower.contains('connection reset') ||
        lower.contains('clientexception')) {
      return 'Unable to reach the server. Please check your internet connection and try again.$codeSuffix';
    }
    if (lower.contains('timeoutexception') || lower.contains('timed out') || statusCode == '408') {
      return 'The server request timed out. Please try again. (Exception Error: ${statusCode ?? '408'})';
    }

    // 2. CSRF token errors (distinct from general 400 and auth errors)
    if (excTypeLower == 'csrftokenerror' || detailLower.contains('csrftokenerror')) {
      return 'Your security token expired. Please try again. (Exception Error: ${statusCode ?? '400'})';
    }

    // 3. Workflow transition permission errors (distinct from general role 403 and session expiry)
    if (excTypeLower == 'workflowpermissionerror' || detailLower.contains('workflowpermissionerror')) {
      return 'This workflow transition is not allowed for the current document state and your assigned role. (Exception Error: ${statusCode ?? '403'})';
    }

    // 4. True session expiration (401 / AuthenticationError / Guest fallback)
    if (statusCode == '401' ||
        excTypeLower == 'authenticationerror' ||
        detailLower.contains('authenticationerror') ||
        detailLower.contains('session expired') ||
        detailLower.contains('logged in as guest') ||
        detailLower.contains('user guest')) {
      return 'Your login session has expired. Please sign in again. (Exception Error: ${statusCode ?? '401'})';
    }

    // 5. Role / DocType permission denial (403 / PermissionError — never mislabeled as session expiry)
    if (statusCode == '403' ||
        excTypeLower == 'permissionerror' ||
        detailLower.contains('permissionerror') ||
        detailLower.contains('not permitted') ||
        detailLower.contains('no permission for') ||
        detailLower.contains('insufficient permission')) {
      final docMatch = RegExp(
        r'(?:no permission for|insufficient permission for|not permitted to \w+)\s+([A-Za-z0-9 _-]+)',
        caseSensitive: false,
      ).firstMatch(detailSource.isNotEmpty ? detailSource : raw);
      final targetDoc = docMatch?.group(1)?.trim().replaceAll(RegExp(r'[.:]+$'), '');
      if (targetDoc != null && targetDoc.isNotEmpty && targetDoc.length <= 45) {
        return 'Your account does not have permission for $targetDoc. Please contact your system administrator. (Exception Error: ${statusCode ?? '403'})';
      }
      return 'Your account does not have permission to perform this action. Please contact your system administrator. (Exception Error: ${statusCode ?? '403'})';
    }

    // 6. Concurrent modification conflict (TimestampMismatchError / 409)
    if (excTypeLower == 'timestampmismatcherror' ||
        detailLower.contains('timestampmismatcherror') ||
        detailLower.contains('document has been modified')) {
      return 'This record was updated by another user. Please refresh the page and try again. (Exception Error: ${statusCode ?? '409'})';
    }

    // 7. Duplicate entry errors
    if (excTypeLower == 'duplicateentryerror' ||
        excTypeLower == 'uniquevalidationerror' ||
        detailLower.contains('duplicateentryerror') ||
        detailLower.contains('already exists') ||
        detailLower.contains('duplicate entry')) {
      return 'This record already exists on the server. Please refresh the list to check existing entries. (Exception Error: ${statusCode ?? '409'})';
    }

    // 8. Not found (404 / DoesNotExistError)
    if (statusCode == '404' || excTypeLower == 'doesnotexisterror' || detailLower.contains('doesnotexisterror')) {
      return 'The selected record could not be found on the server. Please refresh and try again. (Exception Error: ${statusCode ?? '404'})';
    }

    // 9. Payload too large (413) & rate limit (429)
    if (statusCode == '413') {
      return 'The attached image is too large to upload. Please choose a smaller photo and try again. (Exception Error: 413)';
    }
    if (statusCode == '429') {
      return 'Too many requests were sent in a short period. Please wait a moment and try again. (Exception Error: 429)';
    }

    // 10. Frappe validation / link / mandatory errors (417 / 422 / ValidationError)
    if (statusCode == '417' ||
        statusCode == '422' ||
        excTypeLower == 'linkvalidationerror' ||
        excTypeLower == 'validationerror' ||
        excTypeLower == 'mandatoryerror' ||
        excTypeLower == 'characterlengthexceedederror' ||
        detailLower.contains('linkvalidationerror') ||
        detailLower.contains('mandatoryerror') ||
        detailLower.contains('validationerror')) {
      final errCode = statusCode ?? '417';
      if (detailLower.contains('workplace') || detailLower.contains('institution')) {
        return 'The selected workplace could not be verified on the server. Please re-select the institution and try again. (Exception Error: $errCode)';
      }
      if (detailLower.contains('specialty') || detailLower.contains('sub_specialty') || detailLower.contains('sub specialty')) {
        return 'The selected specialization could not be verified on the server. Please re-select it and try again. (Exception Error: $errCode)';
      }
      if (detailLower.contains('email')) {
        return 'Please enter a valid email address before submitting. (Exception Error: $errCode)';
      }
      if (excTypeLower == 'mandatoryerror' || detailLower.contains('mandatory') || detailLower.contains('missing')) {
        return 'Some required details are missing. Please review the form and try again. (Exception Error: $errCode)';
      }
      if (excTypeLower == 'characterlengthexceedederror' || detailLower.contains('exceeded') || detailLower.contains('too long')) {
        return 'One of the entered fields exceeds the maximum allowed length. Please shorten it and try again. (Exception Error: $errCode)';
      }
      return 'The server rejected this entry because one of the submitted details is invalid. Please review the form and try again. (Exception Error: $errCode)';
    }

    // 11. Bad request (400 non-CSRF)
    if (statusCode == '400') {
      return 'The server could not process this request because the submitted data is invalid. Please review the form and try again. (Exception Error: 400)';
    }

    // 12. Conflict fallback (409)
    if (statusCode == '409') {
      return 'A conflict occurred while saving this record. Please refresh and try again. (Exception Error: 409)';
    }

    // 13. Server errors (500 vs 502/503/504)
    if (statusCode == '500') {
      return 'The server encountered an internal error while processing your request. Please try again shortly. (Exception Error: 500)';
    }
    if (statusCode == '502' || statusCode == '503' || statusCode == '504') {
      return 'The server is temporarily unavailable. Please wait a moment and try again.$codeSuffix';
    }

    final prefix = (actionLabel != null && actionLabel.trim().isNotEmpty)
        ? 'Unable to $actionLabel right now. Please try again.'
        : 'Unable to complete your request right now. Please try again.';
    return '$prefix$codeSuffix';
  }

  /// Computes 1-2 letter uppercase initials from full name (first word + last word),
  /// e.g. "Joshua Tan" -> "JT", "Dexter Huinda" -> "DH", "Allen Paul Miole" -> "AM".
  static String computeInitials(String? fullName, {String? email}) {
    final cleanName = (fullName ?? '').trim();
    if (cleanName.isNotEmpty) {
      final parts = cleanName
          .split(RegExp(r'\s+'))
          .map((p) => p.replaceAll(RegExp(r'[^A-Za-z0-9]'), ''))
          .where((p) => p.isNotEmpty)
          .toList();
      if (parts.length >= 2) {
        return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
      }
      if (parts.length == 1) {
        final w = parts.first;
        return (w.length >= 2 ? w.substring(0, 2) : w).toUpperCase();
      }
    }
    final cleanEmail = (email ?? '').trim();
    if (cleanEmail.isNotEmpty) {
      final local = cleanEmail.split('@').first;
      final parts = local
          .split(RegExp(r'[._\-]+'))
          .map((p) => p.replaceAll(RegExp(r'[^A-Za-z0-9]'), ''))
          .where((p) => p.isNotEmpty)
          .toList();
      if (parts.length >= 2) {
        return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
      }
      if (parts.length == 1) {
        final w = parts.first;
        return (w.length >= 2 ? w.substring(0, 2) : w).toUpperCase();
      }
    }
    return 'U';
  }

  String get userInitials => computeInitials(loggedInFullName, email: loggedInEmail);

  String selectedProgram = '';
  List<String> availablePrograms = [
    'Abbott Diabetes Care',
    'Bayer Consumer Health - Team 1',
    'Bayer Consumer Health - Team 2',
    'Bayer Consumer Health - Team 3',
    'Bayer',
    'Biomerieux',
    'COREnergy',
    'Exeltis (Philippines)',
    'FLEUR',
    'Fonterra',
    'FONTERRA ANMUM',
    'FONTERRA ANLENE',
    'iGROW - Pediasure',
    'iNova-Dental',
    'NES',
    'Nurturemed',
    'PBEAT',
    'PCH 1',
    'PFIZER',
    'Pharmabest',
    'RiteMed',
    'Taisho Hospital Team - Pedia',
    'Taisho Hospital Team - Primary Care (Adult)',
    'Taisho PH-MDRP',
    'Taisho Trade Merchandising Program',
    'TSTACCO',
    'TSTACC1',
    'Vivaro',
  ];

  void _ensureProgramInAvailableList(String program) {
    final trimmed = program.trim();
    if (trimmed.isEmpty || trimmed.toLowerCase() == 'all') return;
    if (!availablePrograms.contains(trimmed)) {
      availablePrograms = {...availablePrograms, trimmed}.toList()..sort();
    }
  }

  // Offline Mode & Zero-Leftover Sync Engine variables
  bool _isOffline = false;
  bool get isOffline => _isOffline;

  OfflineSyncStore _offlineStore = DbHelper.instance;
  OfflineAuthVaultStore _authVaultStore = DbHelper.instance;
  SubmissionDraftStore _draftStore = DbHelper.instance;
  List<LocalSubmissionDraft> _localDrafts = [];
  List<LocalSubmissionDraft> get localSubmissionDrafts =>
      List.unmodifiable(_localDrafts);
  int get localDraftCount => _localDrafts.length;
  bool _isOfflineAuthenticated = false;
  List<String> _lastKnownRoleNames = const [];
  String? _volatileReauthUsername;
  String? _volatileReauthPassword;

  static const int _maxOfflineFailedAttempts = 5;
  static const Duration _offlineLockoutDuration = Duration(seconds: 60);

  int _pendingOfflineSyncCount = 0;
  int get pendingOfflineSyncCount => _pendingOfflineSyncCount;
  bool _isSyncingOfflineQueue = false;
  bool get isSyncingOfflineQueue => _isSyncingOfflineQueue;
  bool _syncRequiresReauth = false;
  bool get syncRequiresReauth => _syncRequiresReauth;
  String? _lastSyncError;
  String? get lastSyncError => _lastSyncError;
  DateTime? _lastSuccessfulSyncAt;
  DateTime? get lastSuccessfulSyncAt => _lastSuccessfulSyncAt;
  int _offlineSyncCompletedVersion = 0;
  int get offlineSyncCompletedVersion => _offlineSyncCompletedVersion;

  List<HcpProfileSubmission> _pendingOfflineSubmissions = [];
  List<HcpProfileSubmission> get pendingOfflineSubmissions =>
      List.unmodifiable(_pendingOfflineSubmissions);

  List<Institution> _pendingOfflineInstitutions = [];
  List<Institution> get pendingOfflineInstitutions =>
      List.unmodifiable(_pendingOfflineInstitutions);

  final List<Map<String, dynamic>> _recentSyncEvents = [];
  List<Map<String, dynamic>> get recentSyncEvents =>
      List.unmodifiable(_recentSyncEvents);

  Future<OfflineSyncResult>? _activeSyncFuture;

  @visibleForTesting
  void setOfflineStoreForTesting(OfflineSyncStore store) {
    _offlineStore = store;
  }

  @visibleForTesting
  void setAuthVaultStoreForTesting(OfflineAuthVaultStore store) {
    _authVaultStore = store;
  }

  @visibleForTesting
  void setSubmissionDraftStoreForTesting(SubmissionDraftStore store) {
    _draftStore = store;
  }

  /// Persists an HCP Profile Submission strictly locally on this device in `Draft` state.
  /// NEVER sends any HTTP request or enqueues into `offline_queue` until the user submits
  /// the form for Approval or Processing.
  Future<LocalSubmissionDraft> saveLocalSubmissionDraft({
    String? existingDraftId,
    required HcpProfileSubmission submission,
    required int lastStep,
    required bool isNewDoctor,
    required String program,
    List<List<double>?> signaturePoints = const [],
    Uint8List? consentPhotoBytes,
    Uint8List? doctorPhotoBytes,
    bool clearConsentPhoto = false,
    bool clearDoctorPhoto = false,
  }) async {
    final now = DateTime.now();
    final nowTs = LocalSubmissionDraft.formatTimestamp(now);
    final owner = _effectiveOfflineOwner.isNotEmpty ? _effectiveOfflineOwner : 'medrep';
    final draftId = (existingDraftId != null && existingDraftId.trim().isNotEmpty)
        ? existingDraftId.trim()
        : 'LOCAL-DRAFT-${now.millisecondsSinceEpoch}';

    final existing = existingDraftId != null ? await _draftStore.getDraftById(draftId) : null;

    String? consentPath = clearConsentPhoto ? null : existing?.consentPhotoPath;
    if (clearConsentPhoto && existing?.consentPhotoPath != null) {
      await _draftStore.deleteMediaFile(existing!.consentPhotoPath);
    }
    if (consentPhotoBytes != null && consentPhotoBytes.isNotEmpty) {
      consentPath = await _draftStore.saveMediaBytes(draftId, 'draft_consent', consentPhotoBytes);
    }

    String? doctorPath = clearDoctorPhoto ? null : existing?.hcpPhotoPath;
    if (clearDoctorPhoto && existing?.hcpPhotoPath != null) {
      await _draftStore.deleteMediaFile(existing!.hcpPhotoPath);
    }
    if (doctorPhotoBytes != null && doctorPhotoBytes.isNotEmpty) {
      doctorPath = await _draftStore.saveMediaBytes(draftId, 'draft_hcp', doctorPhotoBytes);
    }

    final normalizedSub = submission.copyWith(
      name: draftId,
      accountOrProgram: program.isNotEmpty ? program : submission.accountOrProgram,
      medrepEmail: submission.medrepEmail ?? loggedInEmail ?? owner,
      userId: submission.userId ?? loggedInEmail ?? owner,
      owner: owner,
      submissionDate: nowTs,
      status: 'Draft',
      workflowState: 'Draft',
      applicationStatus: 'Not Applied',
      docstatus: 0,
      profileAction: isNewDoctor ? 'New HCP' : 'Existing HCP',
      isPendingSync: false,
      isLocalDraft: true,
      localDraftId: draftId,
    );

    final draft = LocalSubmissionDraft(
      draftId: draftId,
      ownerUser: owner,
      program: program.trim(),
      lastStep: lastStep.clamp(0, 3),
      isNewDoctor: isNewDoctor,
      submission: normalizedSub,
      signaturePoints: signaturePoints,
      consentPhotoPath: consentPath,
      hcpPhotoPath: doctorPath,
      createdAt: existing?.createdAt ?? nowTs,
      updatedAt: nowTs,
    );

    await _draftStore.upsertDraft(draft);
    _localDrafts.removeWhere((d) => d.draftId == draftId);
    _localDrafts.insert(0, draft);
    notifyListeners();
    AppLogger.i('ApiService', 'Saved local submission draft "$draftId" at step ${draft.lastStep + 1} (local-only, unsent).');
    return draft;
  }

  /// Returns true when a stored local draft's `owner_user` belongs to the signed-in user.
  ///
  /// Handles offline username-vs-email login mismatches (e.g. `jdelacruz` <-> `jdelacruz@pmii-marketing.com`)
  /// and legacy anonymous `'medrep'` placeholder saves while strictly isolating different users.
  @visibleForTesting
  static bool matchesLocalDraftOwner(
    String draftOwner, {
    required String currentOwner,
  }) {
    final stored = draftOwner.trim().toLowerCase();
    final active = currentOwner.trim().toLowerCase();
    if (active.isEmpty) return true;
    if (stored.isEmpty || stored == 'medrep') return true;
    if (stored == active) return true;
    final storedHasAt = stored.contains('@');
    final activeHasAt = active.contains('@');
    if (storedHasAt != activeHasAt) {
      final storedLocal = storedHasAt ? stored.split('@').first : stored;
      final activeLocal = activeHasAt ? active.split('@').first : active;
      if (storedLocal.isNotEmpty && storedLocal == activeLocal) {
        return true;
      }
    }
    return false;
  }

  /// Loads all locally saved unsent submission drafts for the active user.
  Future<List<LocalSubmissionDraft>> fetchLocalSubmissionDrafts() async {
    final owner = _effectiveOfflineOwner;
    try {
      final allDrafts = await _draftStore.getDrafts(ownerUser: null);
      final drafts = owner.isEmpty
          ? allDrafts
          : allDrafts
              .where((d) => matchesLocalDraftOwner(d.ownerUser, currentOwner: owner))
              .toList();
      _localDrafts = drafts;
      return List<LocalSubmissionDraft>.from(drafts);
    } catch (e) {
      AppLogger.w('ApiService', 'fetchLocalSubmissionDrafts error: $e');
      return List<LocalSubmissionDraft>.from(_localDrafts);
    }
  }

  Future<LocalSubmissionDraft?> getLocalSubmissionDraftById(String draftId) async {
    final cached = _localDrafts.where((d) => d.draftId == draftId).firstOrNull;
    if (cached != null) return cached;
    return _draftStore.getDraftById(draftId);
  }

  Future<({Uint8List? consentPhotoBytes, Uint8List? doctorPhotoBytes})> readLocalDraftMedia(
    LocalSubmissionDraft draft,
  ) async {
    Uint8List? consentBytes;
    Uint8List? doctorBytes;
    if (draft.consentPhotoPath != null && draft.consentPhotoPath!.isNotEmpty) {
      consentBytes = await _draftStore.readMediaBytes(draft.consentPhotoPath!);
    }
    if (draft.hcpPhotoPath != null && draft.hcpPhotoPath!.isNotEmpty) {
      doctorBytes = await _draftStore.readMediaBytes(draft.hcpPhotoPath!);
    }
    return (consentPhotoBytes: consentBytes, doctorPhotoBytes: doctorBytes);
  }

  /// Deletes a local draft (called when the user discards it or after successful submission).
  Future<void> deleteLocalSubmissionDraft(String draftId) async {
    if (draftId.trim().isEmpty) return;
    try {
      await _draftStore.deleteDraft(draftId, deleteAttachedFiles: true);
    } catch (e) {
      AppLogger.w('ApiService', 'deleteLocalSubmissionDraft error: $e');
    }
    _localDrafts.removeWhere((d) => d.draftId == draftId);
    notifyListeners();
  }

  static String _normDraftToken(String? raw) {
    final trimmed = (raw ?? '').trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    if (trimmed.isEmpty || trimmed == '-' || trimmed == 'n/a' || trimmed == 'none') {
      return '';
    }
    return trimmed.replaceFirst(RegExp(r'^dr\.?\s+'), '').trim();
  }

  static String _normDraftPrc(String? raw) {
    final cleaned = (raw ?? '').trim().toLowerCase().replaceAll(RegExp(r'[\s\-]+'), '');
    if (cleaned.isEmpty || cleaned == 'n/a' || cleaned == 'none') return '';
    return cleaned;
  }

  static ({String first, String last}) _extractDraftFirstLast({
    String? firstName,
    String? lastName,
    String? fullName,
  }) {
    final fn = _normDraftToken(firstName);
    final ln = _normDraftToken(lastName);
    if (fn.isNotEmpty && ln.isNotEmpty) {
      return (first: fn, last: ln);
    }
    final full = _normDraftToken(fullName);
    if (full.isEmpty || full.startsWith('untitled draft')) {
      return (first: fn, last: ln);
    }
    final parts = full.split(' ').where((p) => p.isNotEmpty).toList();
    if (parts.length >= 2) {
      return (first: fn.isNotEmpty ? fn : parts.first, last: ln.isNotEmpty ? ln : parts.last);
    }
    return (first: fn, last: ln);
  }

  static bool _areMiddleNamesCompatible(String? rawA, String? rawB) {
    final a = _normDraftToken(rawA).replaceAll('.', '');
    final b = _normDraftToken(rawB).replaceAll('.', '');
    if (a.isEmpty || b.isEmpty) return true;
    return a == b || a.startsWith(b) || b.startsWith(a);
  }

  static String? _submittedStatusLabelForDuplicateCheck(HcpProfileSubmission item) {
    if (item.isSavedLocalDraft) return null;
    final wf = (item.workflowState ?? item.status ?? '').toLowerCase().trim();
    if (wf == 'rejected' || wf.contains('reject') || item.docstatus == 2) {
      return null;
    }
    if (item.isOfflinePendingSync) {
      return 'Pending Sync';
    }
    if (wf == 'processed' || wf.contains('proc')) {
      return 'Processed';
    }
    if ((wf == 'approved' && !wf.contains('pend')) || item.docstatus == 1) {
      return 'Approved';
    }
    if (wf.contains('pend')) {
      return 'Pending Approval';
    }
    if ((item.applicationStatus ?? '').trim().toLowerCase() == 'applied') {
      return 'Processed (Applied)';
    }
    return null;
  }

  /// Pure deterministic matcher checking whether an intact local draft's data has
  /// already been submitted to ERPNext (or queued for offline sync), preventing
  /// accidental duplicate resubmissions. Rejected records and unrelated programs
  /// are excluded so legitimate re-profiling is never falsely blocked.
  static DuplicateDraftSubmissionMatch? matchSubmittedDuplicateForDraft({
    required List<HcpProfileSubmission> existingSubmissions,
    String? draftHcpId,
    String? draftFirstName,
    String? draftMiddleName,
    String? draftLastName,
    String? draftFullName,
    String? draftPrcNumber,
    String? draftProgram,
    String? draftHcpType,
    String? draftHcpPractice,
    String? draftOwner,
    bool isNewDoctor = false,
  }) {
    final normDraftId = (draftHcpId ?? '').trim().toLowerCase();
    final normDraftPrc = _normDraftPrc(draftPrcNumber);
    final draftNames = _extractDraftFirstLast(
      firstName: draftFirstName,
      lastName: draftLastName,
      fullName: draftFullName,
    );
    final normDraftFull = _normDraftToken(draftFullName);
    final normDraftProg = (draftProgram ?? '').trim();
    final normDraftType = (draftHcpType ?? '').trim().toLowerCase();
    final normDraftPractice = (draftHcpPractice ?? '').trim().toLowerCase();
    final normDraftOwner = (draftOwner ?? '').trim().toLowerCase();

    if (normDraftId.isEmpty &&
        normDraftPrc.isEmpty &&
        (draftNames.first.isEmpty || draftNames.last.isEmpty) &&
        normDraftFull.isEmpty) {
      return null;
    }

    for (final existing in existingSubmissions) {
      final statusLabel = _submittedStatusLabelForDuplicateCheck(existing);
      if (statusLabel == null) continue;

      final existingProg = (existing.accountOrProgram ?? '').trim();
      if (normDraftProg.isNotEmpty &&
          existingProg.isNotEmpty &&
          !LocationResolver.isSameProgram(normDraftProg, existingProg)) {
        continue;
      }

      final existingId = existing.hcpName.trim().toLowerCase();
      final existingPrc = _normDraftPrc(existing.prcNumber);
      final existingNames = _extractDraftFirstLast(
        firstName: existing.firstName,
        lastName: existing.lastName,
        fullName: existing.hcpFullName,
      );
      final existingFull = _normDraftToken(existing.hcpFullName);

      final bool idMatch = normDraftId.isNotEmpty && existingId.isNotEmpty && normDraftId == existingId;
      final bool prcMatch = normDraftPrc.isNotEmpty && existingPrc.isNotEmpty && normDraftPrc == existingPrc;
      final bool firstLastMatch = draftNames.first.isNotEmpty &&
          draftNames.last.isNotEmpty &&
          existingNames.first.isNotEmpty &&
          existingNames.last.isNotEmpty &&
          draftNames.first == existingNames.first &&
          draftNames.last == existingNames.last &&
          _areMiddleNamesCompatible(draftMiddleName, existing.middleName);
      final bool fullNameMatch = !firstLastMatch &&
          normDraftFull.isNotEmpty &&
          !normDraftFull.startsWith('untitled draft') &&
          existingFull.isNotEmpty &&
          normDraftFull == existingFull;
      final bool nameMatch = firstLastMatch || fullNameMatch;

      if (!idMatch && !prcMatch && !nameMatch) {
        continue;
      }

      if (isNewDoctor) {
        final matchedBy = prcMatch
            ? 'PRC Number & Program'
            : (idMatch ? 'Doctor ID & Program' : 'Doctor Name & Program');
        return DuplicateDraftSubmissionMatch(
          existingSubmission: existing,
          matchedBy: matchedBy,
          statusLabel: statusLabel,
        );
      }

      final existingOwners = <String>[
        (existing.owner ?? '').trim(),
        (existing.userId ?? '').trim(),
        (existing.medrepEmail ?? '').trim(),
      ].where((o) => o.isNotEmpty).toList();
      final bool ownerMatch = normDraftOwner.isNotEmpty &&
          existingOwners.any((o) => matchesLocalDraftOwner(o, currentOwner: normDraftOwner));

      final existingType = (existing.hcpType ?? '').trim().toLowerCase();
      final existingPractice = (existing.hcpPractice ?? '').trim().toLowerCase();
      final bool typeCompatible =
          normDraftType.isEmpty || existingType.isEmpty || normDraftType == existingType;
      final bool practiceCompatible =
          normDraftPractice.isEmpty || existingPractice.isEmpty || normDraftPractice == existingPractice;
      final bool prcCompatible =
          normDraftPrc.isEmpty || existingPrc.isEmpty || normDraftPrc == existingPrc;
      final bool sameCoreData = typeCompatible && practiceCompatible && prcCompatible;

      if (sameCoreData || ownerMatch) {
        final matchedBy = idMatch
            ? 'Doctor ID & Profile Data'
            : (prcMatch ? 'PRC Number & Profile Data' : 'Doctor Name & Profile Data');
        return DuplicateDraftSubmissionMatch(
          existingSubmission: existing,
          matchedBy: matchedBy,
          statusLabel: statusLabel,
        );
      }
    }

    return null;
  }

  /// Checks live ERPNext submissions, local submission caches, and the pending offline
  /// sync queue to determine if a local draft has already been submitted in ERPNext.
  Future<DuplicateDraftSubmissionMatch?> findDuplicateSubmittedRecordForDraft({
    String? draftHcpId,
    String? draftFirstName,
    String? draftMiddleName,
    String? draftLastName,
    String? draftFullName,
    String? draftPrcNumber,
    String? draftProgram,
    String? draftHcpType,
    String? draftHcpPractice,
    String? draftOwner,
    bool isNewDoctor = false,
    bool refreshFromServer = true,
  }) async {
    if (isAuthenticated) {
      await refreshPendingOfflineQueueState().catchError((_) {});
    }

    List<HcpProfileSubmission> candidates = [];
    if (refreshFromServer) {
      candidates = await fetchSubmissions().catchError((_) => _cachedSubmissions);
    } else if (_cachedSubmissions.isNotEmpty) {
      candidates = List<HcpProfileSubmission>.from(_cachedSubmissions);
    } else if (isAuthenticated) {
      final cache = await _readFromCache('submissions_cache.json');
      if (cache != null) {
        try {
          final List<dynamic> dataList = jsonDecode(cache);
          candidates = dataList
              .whereType<Map>()
              .map((json) => HcpProfileSubmission.fromJson(Map<String, dynamic>.from(json)))
              .toList();
        } catch (_) {}
      }
    }

    final seenNames = <String>{};
    final combined = <HcpProfileSubmission>[];
    for (final s in [..._pendingOfflineSubmissions, ...candidates]) {
      final key = (s.name ?? '').trim();
      if (key.isEmpty || seenNames.add(key)) {
        combined.add(s);
      }
    }

    final effectiveOwner = (draftOwner != null && draftOwner.trim().isNotEmpty)
        ? draftOwner.trim()
        : _effectiveOfflineOwner;

    return matchSubmittedDuplicateForDraft(
      existingSubmissions: combined,
      draftHcpId: draftHcpId,
      draftFirstName: draftFirstName,
      draftMiddleName: draftMiddleName,
      draftLastName: draftLastName,
      draftFullName: draftFullName,
      draftPrcNumber: draftPrcNumber,
      draftProgram: draftProgram,
      draftHcpType: draftHcpType,
      draftHcpPractice: draftHcpPractice,
      draftOwner: effectiveOwner,
      isNewDoctor: isNewDoctor,
    );
  }

  @visibleForTesting
  bool get hasVolatileReauthCredentialsForTesting =>
      _volatileReauthUsername != null || _volatileReauthPassword != null;

  @visibleForTesting
  Future<String?> Function(String username, String password)?
      volatileSessionUpgradeOverrideForTesting;

  void _clearVolatileReauthCredentials() {
    _volatileReauthUsername = null;
    _volatileReauthPassword = null;
  }

  /// Manager/Admin-only redacted listing of accounts enrolled in this device's SQLite offline auth vault.
  /// Throws [StateError] if called by MedRep, DSM, or unauthenticated sessions.
  Future<List<OfflineVaultAccountSummary>> listAuthorizedOfflineVaultAccounts() async {
    if (!canAccessOfflineAuthVault) {
      throw StateError(
        'Access Denied: Only authorized Managers and Administrators can view offline vault metadata.',
      );
    }
    return _authVaultStore.listRedactedSummaries(
      serverUrl: _baseUrl.trim().toLowerCase(),
    );
  }

  /// Manager/Admin-only revocation of an enrolled offline credential record on this device.
  /// Throws [StateError] if called by MedRep, DSM, or unauthenticated sessions.
  Future<void> revokeOfflineVaultAccount(String email) async {
    if (!canAccessOfflineAuthVault) {
      throw StateError(
        'Access Denied: Only authorized Managers and Administrators can revoke offline vault credentials.',
      );
    }
    final normalized = email.trim().toLowerCase();
    if (normalized.isEmpty) return;
    await _authVaultStore.removeVaultRecord(
      email: normalized,
      serverUrl: _baseUrl.trim().toLowerCase(),
    );
  }

  /// Securely enrolls or refreshes the currently authenticated user in the local SQLite offline vault
  /// using a salted PBKDF2-HMAC-SHA256 verifier (never storing plaintext passwords at rest).
  Future<void> enrollUserInOfflineVault({
    required String username,
    required String password,
  }) async {
    final normalizedEmail = username.trim().toLowerCase();
    if (normalizedEmail.isEmpty || password.isEmpty || !_isRoleAuthorized) {
      return;
    }
    try {
      final derived = await OfflineAuthCrypto.hashPassword(password);
      final nowIso = DateTime.now().toIso8601String();
      final record = OfflineAuthVaultRecord(
        email: normalizedEmail,
        serverUrl: _baseUrl.trim().toLowerCase(),
        passwordHash: derived.hashBase64,
        salt: derived.saltBase64,
        kdfAlg: OfflineAuthCrypto.algorithmName,
        kdfIterations: derived.iterations,
        fullName: loggedInFullName,
        userPosition: _userPosition.name,
        roleProfile: _userRoleProfile,
        roleNames: List<String>.from(_lastKnownRoleNames),
        isRoleAuthorized: _isRoleAuthorized,
        hasSfeRole: _hasSfeRole,
        designation: _userDesignation,
        employeeId: employeeId,
        employeeReportsTo: employeeReportsTo,
        employeeCompany: employeeCompany,
        employeeDepartment: employeeDepartment,
        employeeBranch: employeeBranch,
        selectedProgram: selectedProgram,
        availablePrograms: List<String>.from(availablePrograms),
        territoryInfos: _territoryInfos.map((t) => t.toJson()).toList(),
        salesPersons: _salesPersons.map((m) => Map<String, dynamic>.from(m)).toList(),
        failedAttempts: 0,
        lockedUntil: null,
        lastOnlineAuthAt: nowIso,
        updatedAt: nowIso,
      );
      await _authVaultStore.upsertVaultRecord(record);
      AppLogger.i('ApiService', 'Enrolled verified user in SQLite offline auth vault.');
    } catch (e) {
      AppLogger.w('ApiService', 'Non-blocking offline vault enrollment notice: $e');
    }
  }

  /// Updates the non-credential routing snapshot (territories, sales persons, programs)
  /// on an already-enrolled offline vault record after live caches finish loading.
  Future<void> _refreshOfflineVaultRoutingSnapshot() async {
    final email = (loggedInEmail ?? '').trim().toLowerCase();
    if (email.isEmpty || !_isRoleAuthorized || !hasLiveServerSession) return;
    try {
      final existing = await _authVaultStore.getVaultRecord(
        email: email,
        serverUrl: _baseUrl.trim().toLowerCase(),
      );
      if (existing == null) return;
      final updated = existing.copyWith(
        fullName: loggedInFullName ?? existing.fullName,
        employeeId: employeeId ?? existing.employeeId,
        employeeReportsTo: employeeReportsTo ?? existing.employeeReportsTo,
        employeeCompany: employeeCompany ?? existing.employeeCompany,
        employeeDepartment: employeeDepartment ?? existing.employeeDepartment,
        employeeBranch: employeeBranch ?? existing.employeeBranch,
        selectedProgram: selectedProgram,
        availablePrograms: availablePrograms.isNotEmpty
            ? List<String>.from(availablePrograms)
            : existing.availablePrograms,
        territoryInfos: _territoryInfos.isNotEmpty
            ? _territoryInfos.map((t) => t.toJson()).toList()
            : existing.territoryInfos,
        salesPersons: _salesPersons.isNotEmpty
            ? _salesPersons.map((m) => Map<String, dynamic>.from(m)).toList()
            : existing.salesPersons,
        updatedAt: DateTime.now().toIso8601String(),
      );
      await _authVaultStore.upsertVaultRecord(updated);
    } catch (e) {
      AppLogger.d('ApiService', 'Non-blocking offline vault routing snapshot notice: $e');
    }
  }

  @visibleForTesting
  void setOfflineModeForTesting(bool offline) {
    _isOffline = offline;
    notifyListeners();
  }

  @visibleForTesting
  void setSessionForTesting({String? sessionCookie, String? csrfToken}) {
    _sessionCookie = sessionCookie;
    _csrfToken = csrfToken;
  }

  /// Optional test seams for exercising the real `syncOfflineQueue()` state machine deterministically.
  @visibleForTesting
  Future<bool> Function()? ensureSessionOverrideForTesting;
  @visibleForTesting
  Future<Institution> Function(Map<String, dynamic> payload)? syncInstitutionExecutorForTesting;
  @visibleForTesting
  Future<HcpProfileSubmission> Function(HcpProfileSubmission submission, bool isResubmission, String? resubAction)?
      syncSubmissionExecutorForTesting;
  @visibleForTesting
  Future<String?> Function(Uint8List bytes, String filename, String? doctype)? uploadFileOverrideForTesting;
  @visibleForTesting
  Future<bool> Function(String submissionName, SubmissionGeotag geotag)? postGeotagAuditOverrideForTesting;
  @visibleForTesting
  Future<List<HcpSurveyTemplate>> Function()? fetchSurveyTemplatesOverrideForTesting;
  @visibleForTesting
  Future<HcpSurveyResponse?> Function(HcpSurveyResponse response)? createOrUpdateSurveyResponseOverrideForTesting;
  @visibleForTesting
  Future<HcpSurveyResponse?> Function(String responseName)? fetchSurveyResponseOverrideForTesting;
  @visibleForTesting
  Future<http.Response> Function(String method, Uri uri, Map<String, dynamic>? body)? workflowHttpOverrideForTesting;
  @visibleForTesting
  Future<http.Response> Function(Uri uri)? listHttpGetOverrideForTesting;
  @visibleForTesting
  Duration workflowRetryDelayForTesting = const Duration(milliseconds: 350);

  /// Slim field projection for `HCP Profile Submission` list views:
  /// excludes massive base64 `consent_signature` PNG strings (loaded on-demand via
  /// `fetchSubmissionDetail()`) while requesting `rejection_reason` directly so
  /// extra Comment/getdoc fetches are skipped whenever unnecessary.
  @visibleForTesting
  static const String submissionListFields =
      '["name","owner","creation","modified","docstatus","workflow_state","profile_action","application_status","hcp_name","hcp_full_name","first_name","middle_name","last_name","birth_date","prc_number","hcp_type","hcp_practice","account_or_program","territory","sales_person","user_id","submission_date","hcp_photo","consent_photo","consent_privacy_understood","opt_in_person","opt_email","opt_telephone","opt_sms","opt_no_thanks","rejection_reason"]';

  @visibleForTesting
  static const String legacySubmissionListFields =
      '["name","owner","creation","modified","docstatus","workflow_state","profile_action","application_status","hcp_name","hcp_full_name","first_name","middle_name","last_name","hcp_type","hcp_practice","account_or_program","territory","sales_person","user_id","submission_date","hcp_photo","consent_photo","consent_privacy_understood"]';

  // Single-flight request coalescing & short-TTL freshness cache for fast (<5s) secure navigation
  static const Duration _submissionsCacheTtl = Duration(seconds: 20);
  static const Duration _doctorsCacheTtl = Duration(seconds: 45);
  static const Duration _institutionsCacheTtl = Duration(seconds: 45);
  static const Duration _hcpAccountsCacheTtl = Duration(seconds: 30);
  static const Duration _specializationsCacheTtl = Duration(minutes: 10);
  static const Duration _hcpTypesCacheTtl = Duration(minutes: 10);
  static const Duration _psgcLocationsCacheTtl = Duration(minutes: 15);
  static const Duration _surveyTemplatesCacheTtl = Duration(minutes: 5);
  static const Duration _programsCacheTtl = Duration(minutes: 10);

  final Map<String, DateTime> _cacheFetchedAt = {};
  final Map<String, Future<dynamic>> _inFlightFetches = {};

  bool _skipNextCreateExistingPostMerge = false;
  HcpProfileSubmission? _prefetchedWorkflowDetail;
  HcpProfileSubmission? _lastApprovedSubmissionResult;

  List<HcpSurveyTemplate> _cachedSurveyTemplates = [];
  List<HcpSurveyTemplate> get cachedSurveyTemplates => List.unmodifiable(_cachedSurveyTemplates);

  List<Specialization> _cachedSpecializations = [];
  List<Specialization> get cachedSpecializations => _cachedSpecializations;

  List<HcpType> _cachedHcpTypes = [];
  List<HcpType> get cachedHcpTypes => _cachedHcpTypes;

  List<PsgcLocation> _cachedPsgcLocations = [];
  List<PsgcLocation> get cachedPsgcLocations => _cachedPsgcLocations;

  String get _variantCacheTag => AppConfig.isDentalApp ? 'dental' : 'general';

  bool _isCacheFresh(String key, Duration ttl) {
    final ts = _cacheFetchedAt[key];
    if (ts == null) return false;
    return DateTime.now().difference(ts) < ttl;
  }

  void _markCacheFresh(String key) {
    _cacheFetchedAt[key] = DateTime.now();
  }

  Future<T> _coalescedFetch<T>(String key, Future<T> Function() loader) {
    final existing = _inFlightFetches[key];
    if (existing != null) {
      return existing as Future<T>;
    }
    final future = loader().whenComplete(() {
      _inFlightFetches.remove(key);
    });
    _inFlightFetches[key] = future;
    return future;
  }

  Future<http.Response> _httpGetList(
    Uri uri, {
    Duration timeout = const Duration(seconds: 12),
  }) {
    if (listHttpGetOverrideForTesting != null) {
      return listHttpGetOverrideForTesting!(uri);
    }
    return http.get(uri, headers: _headers).timeout(timeout);
  }

  /// Invalidates in-memory freshness timestamps so the next fetch queries ERPNext live.
  /// Called automatically on login/logout, mutations, and explicit user refresh actions.
  void invalidateResourceCaches({
    bool submissions = false,
    bool doctors = false,
    bool institutions = false,
    bool accounts = false,
    bool lookups = false,
    bool all = false,
  }) {
    if (all) {
      _cacheFetchedAt.clear();
      _inFlightFetches.clear();
      return;
    }
    if (submissions) _cacheFetchedAt.remove('submissions');
    if (doctors) {
      _cacheFetchedAt.remove('doctors_dental');
      _cacheFetchedAt.remove('doctors_general');
    }
    if (institutions) {
      _cacheFetchedAt.remove('institutions_dental');
      _cacheFetchedAt.remove('institutions_general');
    }
    if (accounts) _cacheFetchedAt.remove('hcp_accounts');
    if (lookups) {
      _cacheFetchedAt.remove('specializations_dental');
      _cacheFetchedAt.remove('specializations_general');
      _cacheFetchedAt.remove('hcp_types');
      _cacheFetchedAt.remove('psgc_locations');
      _cacheFetchedAt.remove('survey_templates');
      _cacheFetchedAt.remove('programs');
    }
  }

  /// Detects connectivity drops (Wi-Fi off, airplane mode, blackholed hospital sockets, DNS failure).
  static bool isConnectivityError(Object error) {
    if (error is SocketException ||
        error is TimeoutException ||
        error is HandshakeException ||
        error is http.ClientException) {
      return true;
    }
    final lower = error.toString().toLowerCase();
    return lower.contains('socketexception') ||
        lower.contains('timeoutexception') ||
        lower.contains('clientexception') ||
        lower.contains('failed host lookup') ||
        lower.contains('network is unreachable') ||
        lower.contains('connection refused') ||
        lower.contains('connection reset') ||
        lower.contains('connection closed') ||
        lower.contains('software caused connection abort') ||
        lower.contains('no route to host');
  }

  void _recordSyncEvent({
    required String title,
    required String subtitle,
    required String type, // 'queued' | 'synced' | 'error'
  }) {
    _recentSyncEvents.insert(0, {
      'title': title,
      'subtitle': subtitle,
      'type': type,
      'timestamp': DateTime.now().toIso8601String(),
    });
    if (_recentSyncEvents.length > 30) {
      _recentSyncEvents.removeRange(30, _recentSyncEvents.length);
    }
  }

  String get _effectiveOfflineOwner => (loggedInEmail ?? '').trim().toLowerCase();

  /// Reload pending offline counts & optimistic submission/institution projections from SQLite.
  Future<void> refreshPendingOfflineQueueState() async {
    final owner = _effectiveOfflineOwner;
    if (owner.isEmpty) {
      _pendingOfflineSyncCount = 0;
      _pendingOfflineSubmissions = [];
      _pendingOfflineInstitutions = [];
      return;
    }
    try {
      final items = await _offlineStore.getPendingItems(ownerUser: owner);
      _pendingOfflineSyncCount = items.length;
      final List<HcpProfileSubmission> queuedSubs = [];
      final List<Institution> queuedInsts = [];
      for (final item in items) {
        if (item.actionType == OfflineActionType.createSubmission ||
            item.actionType == OfflineActionType.resubmitSubmission) {
          final subMap = item.payload['submission'] is Map
              ? Map<String, dynamic>.from(item.payload['submission'] as Map)
              : Map<String, dynamic>.from(item.payload);
          subMap['name'] = subMap['name'] ?? item.localId;
          subMap['is_pending_sync'] = true;
          subMap['local_queue_id'] = item.localId;
          if (item.consentPhotoPath != null &&
              item.consentPhotoPath!.isNotEmpty &&
              (subMap['consent_photo'] == null || subMap['consent_photo'].toString().trim().isEmpty)) {
            subMap['consent_photo'] = 'local-file://${item.consentPhotoPath!}';
          }
          if (item.hcpPhotoPath != null &&
              item.hcpPhotoPath!.isNotEmpty &&
              (subMap['hcp_photo'] == null || subMap['hcp_photo'].toString().trim().isEmpty)) {
            subMap['hcp_photo'] = 'local-file://${item.hcpPhotoPath!}';
          }
          if (item.lastError != null && item.lastError!.isNotEmpty) {
            subMap['sync_error'] = item.lastError;
          }
          queuedSubs.add(HcpProfileSubmission.fromJson(subMap));
        } else if (item.actionType == OfflineActionType.createInstitution) {
          final instMap = item.payload['preview_institution'] is Map
              ? Map<String, dynamic>.from(item.payload['preview_institution'] as Map)
              : <String, dynamic>{
                  'name': item.localId,
                  'institution_name': item.payload['workplaceName'] ?? item.localId,
                  'region_name': item.payload['region'],
                  'province_name': item.payload['province'],
                  'city_municipality': item.payload['city'],
                  'workflow_state': 'Pending Approval',
                  'docstatus': 0,
                  'is_custom': 1,
                  'was_user_submitted': 1,
                  'owner': owner,
                  'submitted_by': item.payload['submittedBy'],
                  'submitted_by_email': owner,
                  'program': item.payload['program'],
                  'territory': item.payload['territory'],
                };
          queuedInsts.add(Institution.fromJson(instMap));
        }
      }
      _pendingOfflineSubmissions = queuedSubs;
      _pendingOfflineInstitutions = queuedInsts;
      _syncRequiresReauth = items.any((i) => i.status == 'awaiting_reauth');
      notifyListeners();
    } catch (e) {
      AppLogger.w('ApiService', 'Error refreshing offline queue state: $e');
    }
  }

  /// Warms all profiling lookup caches right after online login so turning off internet
  /// mid-session never blocks Steps 1–4 of doctor profiling.
  Future<void> primeOfflineCaches() async {
    if (_isOffline || !hasLiveServerSession) return;
    try {
      await Future.wait([
        fetchInstitutions().catchError((_) => <Institution>[]),
        fetchDoctors().catchError((_) => <Hcp>[]),
        fetchSpecializations().catchError((_) => <Specialization>[]),
        fetchHcpTypes().catchError((_) => <HcpType>[]),
        fetchHcpPracticeOptions().catchError((_) => HcpPracticeResolver.defaultFallbackOptions),
        fetchPsgcLocations().catchError((_) => <PsgcLocation>[]),
        fetchSurveyTemplates().catchError((_) => <HcpSurveyTemplate>[]),
        fetchPrograms().catchError((_) => <String>[]),
        fetchHcpAccounts().catchError((_) => <HcpAccount>[]),
        fetchSubmissions().catchError((_) => <HcpProfileSubmission>[]),
        fetchTerritoryInfos().catchError((_) => <TerritoryInfo>[]),
        fetchSalesPersons().catchError((_) => <Map<String, dynamic>>[]),
      ]);
      await _refreshOfflineVaultRoutingSnapshot();
      AppLogger.i('ApiService', 'Offline profiling caches primed cleanly after login.');
    } catch (e) {
      AppLogger.d('ApiService', 'Non-blocking primeOfflineCaches notice: $e');
    }
  }

  Timer? _autoSyncTimer;
  bool _isDisposed = false;

  @override
  void notifyListeners() {
    if (!_isDisposed) {
      super.notifyListeners();
    }
  }

  void _startAutoSyncTimer() {
    _autoSyncTimer?.cancel();
    _autoSyncTimer = Timer.periodic(const Duration(seconds: 5), (timer) async {
      try {
        final wasOffline = _isOffline;
        final online = await checkOnlineStatus();
        // Upgrade offline-vault session to a live ERPNext sid automatically upon reconnect
        if (online && isOfflineSession && !_syncRequiresReauth) {
          unawaited(_upgradeOfflineSessionOnReconnect());
        }
        // Flush pending offline queue immediately on offline->online transition or while items remain
        if (online &&
            isAuthenticated &&
            !_syncRequiresReauth &&
            (_pendingOfflineSyncCount > 0 || wasOffline)) {
          unawaited(syncOfflineQueue());
        }
        // Every 15 seconds, silently synchronize Institution Directory & SFE Web App approvals
        if (online && hasLiveServerSession && timer.tick % 3 == 0) {
          unawaited(fetchInstitutions().catchError((_) => <Institution>[]));
        }
      } catch (e) {
        AppLogger.d('ApiService', 'Auto-sync timer error: $e');
      }
    });
  }

  /// Automatically exchanges an offline-authenticated session for a live ERPNext `sid`
  /// when connectivity resumes, wiping volatile in-memory credentials immediately after.
  Future<void> _upgradeOfflineSessionOnReconnect() async {
    if (_isOffline || !isOfflineSession) return;
    try {
      final upgraded = await _ensureActiveSessionForSync();
      if (upgraded && hasLiveServerSession) {
        unawaited(primeOfflineCaches());
        if (_pendingOfflineSyncCount > 0) {
          unawaited(syncOfflineQueue());
        }
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Reconnect session upgrade deferred: $e');
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _autoSyncTimer?.cancel();
    _clearVolatileReauthCredentials();
    super.dispose();
  }

  Future<bool> checkOnlineStatus() async {
    try {
      final url = Uri.parse('$baseUrl/api/method/ping');
      final response = await http.get(url).timeout(const Duration(seconds: 3));
      final online = response.statusCode == 200;
      final changed = _isOffline != !online;
      _isOffline = !online;
      if (changed) {
        notifyListeners();
      }
      return online;
    } catch (_) {
      final changed = !_isOffline;
      _isOffline = true;
      if (changed) {
        notifyListeners();
      }
      return false;
    }
  }

  static const String _keyLastCachedUser = 'hcp_last_cached_user_email';

  // File cache helpers (stored in protected Application Support directory)
  Future<File> _getCacheFile(String filename) async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/$filename');
  }

  Future<File> _getLegacyCacheFile(String filename) async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$filename');
  }

  Future<void> _writeToCache(String filename, String content) async {
    try {
      final file = await _getCacheFile(filename);
      if (!await file.parent.exists()) {
        await file.parent.create(recursive: true);
      }
      await file.writeAsString(content);
      final legacyFile = await _getLegacyCacheFile(filename);
      if (legacyFile.path != file.path && await legacyFile.exists()) {
        await legacyFile.delete();
      }
    } catch (e) {
      AppLogger.w('ApiService', 'Error writing to cache $filename: $e');
    }
  }

  Future<String?> _readFromCache(String filename) async {
    try {
      final file = await _getCacheFile(filename);
      if (await file.exists()) {
        return await file.readAsString();
      }
      final legacyFile = await _getLegacyCacheFile(filename);
      if (legacyFile.path != file.path && await legacyFile.exists()) {
        final content = await legacyFile.readAsString();
        await file.writeAsString(content);
        await legacyFile.delete();
        return content;
      }
    } catch (e) {
      AppLogger.w('ApiService', 'Error reading from cache $filename: $e');
    }
    return null;
  }

  Future<void> _ensureUserCacheIsolation(String userEmail) async {
    final normalized = userEmail.trim().toLowerCase();
    if (normalized.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastUser = (prefs.getString(_keyLastCachedUser) ?? '').trim().toLowerCase();
      if (lastUser.isNotEmpty && lastUser != normalized) {
        const userScopedCaches = [
          'employee_profile_cache.json',
          'hcp_accounts_cache.json',
          'submissions_cache.json',
          'territory_infos_cache.json',
          'sales_persons_cache.json',
          'frappe_HCP_Account_list.json',
          'frappe_HCP_Profile_Submission_list.json',
          'frappe_Territory_list.json',
        ];
        for (final filename in userScopedCaches) {
          try {
            final f1 = await _getCacheFile(filename);
            if (await f1.exists()) await f1.delete();
            final f2 = await _getLegacyCacheFile(filename);
            if (await f2.exists()) await f2.delete();
          } catch (_) {}
        }
        _cachedHcpAccounts = [];
        _cachedSubmissions = [];
        _territoryInfos = [];
        _salesPersons = [];
        _territoryInfosLoadedFromServer = false;
        _salesPersonsLoadedFromServer = false;
        AppLogger.i('ApiService', 'Purged user-scoped cache files due to user switch.');
      }
      await prefs.setString(_keyLastCachedUser, normalized);
    } catch (e) {
      AppLogger.w('ApiService', 'Failed to enforce user cache isolation: $e');
    }
  }

  void setProgram(String program) {
    final trimmed = program.trim();
    if (trimmed.isNotEmpty) {
      _ensureProgramInAvailableList(trimmed);
    }
    if (selectedProgram != trimmed) {
      selectedProgram = trimmed;
      notifyListeners();
    }
  }

  Future<void> fetchAvailablePrograms() async {
    try {
      final accounts = await hcpAccounts.list(fields: ['account_or_program', 'account_name', 'name']);
      final names = accounts
          .map((a) => a.accountName.isNotEmpty ? a.accountName : (a.name ?? ''))
          .where((name) => name.isNotEmpty)
          .toSet()
          .toList();
      if (names.isNotEmpty) {
        final set = {...availablePrograms, ...names};
        final list = set.toList()..sort();
        availablePrograms = list;
        notifyListeners();
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Error fetching available programs: $e');
    }
  }

  static String get devServerUrl => AppConfig.serverUrl;
  static const String _keyServerUrl = 'hcp_saved_server_url';
  static const String _keyLastBaseUrl = 'hcp_last_active_base_url';

  String _baseUrl = AppConfig.serverUrl;
  String get baseUrl => _baseUrl;

  Future<void> _purgeAllEnvironmentCaches() async {
    const envScopedCaches = [
      'institutions_cache.json',
      'dental_institutions_cache.json',
      'dental_clinic_institutions_cache_v2.json',
      'doctors_cache.json',
      'hcp_accounts_cache.json',
      'submissions_cache.json',
      'specializations_cache.json',
      'psgc_cache.json',
      'employee_profile_cache.json',
      'territory_infos_cache.json',
      'sales_persons_cache.json',
      'frappe_HCP_list.json',
      'frappe_HCP_Account_list.json',
      'frappe_HCP_Profile_Submission_list.json',
      'frappe_Institution_list.json',
      'frappe_Specialization_list.json',
      'frappe_Territory_list.json',
    ];
    for (final filename in envScopedCaches) {
      try {
        final f1 = await _getCacheFile(filename);
        if (await f1.exists()) await f1.delete();
        final f2 = await _getLegacyCacheFile(filename);
        if (await f2.exists()) await f2.delete();
      } catch (_) {}
    }
    _institutionsLoadedFromServer = false;
    _cachedInstitutions = [];
    _institutionsRevision++;
    _cachedDoctors = [];
    _cachedHcpAccounts = [];
    _cachedSubmissions = [];
    _territoryInfos = [];
    _salesPersons = [];
    _territoryInfosLoadedFromServer = false;
    _salesPersonsLoadedFromServer = false;
    _pendingOfflineSyncCount = 0;
    _pendingOfflineSubmissions = [];
    _pendingOfflineInstitutions = [];
    _localDrafts = [];
    _syncRequiresReauth = false;
    _hasShownPendingApprovalPopup = false;
    _lastSyncError = null;
    _recentSyncEvents.clear();
    LocationResolver.clearDynamicInstitutions();
  }

  Future<void> initServerConfig() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_keyServerUrl);
      _baseUrl = AppConfig.serverUrl;
      final lastBaseUrl = (prefs.getString(_keyLastBaseUrl) ?? '').trim();
      if (lastBaseUrl != _baseUrl) {
        await _purgeAllEnvironmentCaches();
        await prefs.setString(_keyLastBaseUrl, _baseUrl);
        AppLogger.i('ApiService', 'Purged stale cross-environment disk caches for $_baseUrl');
      }
    } catch (_) {}
  }

  Future<void> setBaseUrl(String url) async {
    if (_baseUrl != url) {
      _baseUrl = url;
      _sessionCookie = null;
      _csrfToken = null;
      _isOfflineAuthenticated = false;
      _clearVolatileReauthCredentials();
      await _purgeAllEnvironmentCaches();
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_keyServerUrl, url);
        await prefs.setString(_keyLastBaseUrl, url);
      } catch (_) {}
      notifyListeners();
    }
  }

  String? _sessionCookie;
  String? loggedInEmail;
  String? loggedInFullName;

  // Saga Concurrency & In-Flight Mutex Locks (Prevents Lost Updates & Concurrent Conflicts)
  final Set<String> _inFlightSubmissions = {};
  final Set<String> _inFlightHcpIds = {};

  bool isSubmissionInFlight(String name) => _inFlightSubmissions.contains(name);
  bool isHcpInFlight(String hcpId) => _inFlightHcpIds.contains(hcpId);

  late final FrappeRepository<Hcp> hcps = FrappeRepository<Hcp>(
    api: this,
    docType: 'HCP',
    fromJson: (json) => Hcp.fromJson(json),
    toJson: (item) => item.toJson(),
  );

  late final FrappeRepository<HcpAccount> hcpAccounts = FrappeRepository<HcpAccount>(
    api: this,
    docType: 'HCP Account',
    fromJson: (json) => HcpAccount.fromJson(json),
    toJson: (item) => item.toJson(),
  );

  late final FrappeRepository<HcpAccountDoctors> hcpAccountDoctors = FrappeRepository<HcpAccountDoctors>(
    api: this,
    docType: 'HCP Account Doctors',
    fromJson: (json) => HcpAccountDoctors.fromJson(json),
    toJson: (item) => item.toJson(),
  );

  late final FrappeRepository<HcpProfileSubmission> submissions = FrappeRepository<HcpProfileSubmission>(
    api: this,
    docType: 'HCP Profile Submission',
    fromJson: (json) => HcpProfileSubmission.fromJson(json),
    toJson: (item) => item.toJson(),
  );

  late final FrappeRepository<HcpSurveyTemplate> surveyTemplates = FrappeRepository<HcpSurveyTemplate>(
    api: this,
    docType: 'HCP Survey Template',
    fromJson: (json) => HcpSurveyTemplate.fromJson(json),
    toJson: (item) => item.toJson(),
  );

  late final FrappeRepository<HcpSurveyResponse> surveyResponses = FrappeRepository<HcpSurveyResponse>(
    api: this,
    docType: 'HCP Survey Response',
    fromJson: (json) => HcpSurveyResponse.fromJson(json),
    toJson: (item) => item.toJson(),
  );

  late final FrappeRepository<HcpType> hcpTypes = FrappeRepository<HcpType>(
    api: this,
    docType: 'HCP Type',
    fromJson: (json) => HcpType.fromJson(json),
    toJson: (item) => item.toJson(),
  );

  late final FrappeRepository<Institution> institutions = FrappeRepository<Institution>(
    api: this,
    docType: 'Institution',
    fromJson: (json) => Institution.fromJson(json),
    toJson: (item) => item.toJson(),
  );

  late final FrappeRepository<Specialization> specializations = FrappeRepository<Specialization>(
    api: this,
    docType: 'Specialization',
    fromJson: (json) => Specialization.fromJson(json),
    toJson: (item) => item.toJson(),
  );

  late final FrappeRepository<PsgcLocation> psgcLocations = FrappeRepository<PsgcLocation>(
    api: this,
    docType: 'PSGC Location',
    fromJson: (json) => PsgcLocation.fromJson(json),
    toJson: (item) => item.toJson(),
  );

  bool get hasLiveServerSession => _sessionCookie != null && _sessionCookie!.isNotEmpty;
  bool get isOfflineSession => _isOfflineAuthenticated && !hasLiveServerSession;
  bool get isAuthenticated => hasLiveServerSession || _isOfflineAuthenticated;

  String? _csrfToken;

  // Header helpers that inject session cookies and Frappe CSRF token
  Map<String, String> get _headers {
    final headers = {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'X-PIMS-Client-Platform': 'Flutter-Mobile',
      'X-PIMS-Timestamp': DateTime.now().millisecondsSinceEpoch.toString(),
    };
    if (_sessionCookie != null) {
      headers['Cookie'] = _sessionCookie!;
    }
    if (_csrfToken != null && _csrfToken!.isNotEmpty) {
      headers['X-Frappe-CSRF-Token'] = _csrfToken!;
    }
    return headers;
  }

  /// Ensure a valid Frappe CSRF Token is available for mutating API calls
  Future<String?> ensureCsrfToken() async {
    if (_csrfToken != null && _csrfToken!.isNotEmpty) {
      return _csrfToken;
    }
    if (_isOffline || _sessionCookie == null) {
      return null;
    }
    try {
      for (final path in const ['/app', '/']) {
        final appUrl = Uri.parse('$baseUrl$path');
        final appRes = await http.get(appUrl, headers: {
          'Cookie': _sessionCookie!,
          'Accept': 'text/html,application/xhtml+xml',
        }).timeout(const Duration(seconds: 15));
        if (appRes.statusCode == 200) {
          final html = appRes.body;
          final csrfMatch = RegExp(r'frappe\.csrf_token\s*=\s*["\x27]([^"\x27]+)["\x27]').firstMatch(html);
          if (csrfMatch != null && (csrfMatch.group(1) ?? '').isNotEmpty) {
            _csrfToken = csrfMatch.group(1);
            return _csrfToken;
          }
        }
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Error extracting CSRF token: $e');
    }
    return _csrfToken;
  }

  Map<String, String> get authHeaders => _headers;

  /// Headers tailored for binary image/file GET requests (sends session Cookie without JSON Content-Type/Accept).
  Map<String, String> get mediaAuthHeaders {
    final headers = <String, String>{
      'Accept': 'image/*, */*',
    };
    if (_sessionCookie != null && _sessionCookie!.isNotEmpty) {
      headers['Cookie'] = _sessionCookie!;
    }
    return headers;
  }

  /// Reads raw media bytes saved locally by the offline queue or local draft store.
  Future<Uint8List?> readLocalMediaFile(String path) async {
    final cleanPath = path.startsWith('local-file://')
        ? path.substring('local-file://'.length).trim()
        : path.trim();
    if (cleanPath.isEmpty) return null;
    final fromOffline = await _offlineStore.readMediaBytes(cleanPath);
    if (fromOffline != null && fromOffline.isNotEmpty) return fromOffline;
    return _draftStore.readMediaBytes(cleanPath);
  }

  String formatFileUrl(String? path) {
    if (path == null) return '';
    final trimmed = path.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('data:') || trimmed.startsWith('local-file://')) {
      return trimmed;
    }
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return Uri.encodeFull(trimmed);
    }
    final normalizedPath = trimmed.startsWith('/')
        ? trimmed
        : (trimmed.startsWith('files/') || trimmed.startsWith('private/files/'))
            ? '/$trimmed'
            : '/files/$trimmed';
    return Uri.encodeFull('$baseUrl$normalizedPath');
  }

  /// Offline authentication against the local SQLite PBKDF2-HMAC-SHA256 credential vault.
  /// First-time sign-in requires internet so ERPNext `User` DocType verifies & enrolls the account.
  Future<bool> _loginViaOfflineVault(String username, String password) async {
    final inputUser = username.trim().toLowerCase();
    if (inputUser.isEmpty || password.isEmpty) {
      loginErrorMessage = 'Username and password are required for offline authentication.';
      return false;
    }

    final normalizedServer = _baseUrl.trim().toLowerCase();
    final record = await _authVaultStore.getVaultRecord(
      email: inputUser,
      serverUrl: normalizedServer,
    );

    if (record != null) {
      // 1. Enforce brute-force lockout window (5 failed attempts -> 60s cooldown)
      if (record.lockedUntil != null && record.lockedUntil!.isNotEmpty) {
        final lockedUntilDt = DateTime.tryParse(record.lockedUntil!);
        if (lockedUntilDt != null && DateTime.now().isBefore(lockedUntilDt)) {
          final remaining = lockedUntilDt.difference(DateTime.now()).inSeconds.clamp(1, 60);
          loginErrorMessage =
              'Account temporarily locked due to consecutive failed offline login attempts. Please wait ${remaining}s before trying again.';
          return false;
        }
      }

      // 2. Enforce authorized role gate stored from live ERPNext verification
      if (!record.isRoleAuthorized) {
        loginErrorMessage =
            'Access Restricted: Your account is not authorized to access this application.';
        return false;
      }

      // 3. Constant-time PBKDF2-HMAC-SHA256 verification (zero plaintext password stored)
      final verified = await OfflineAuthCrypto.verifyPassword(
        password: password,
        expectedHashBase64: record.passwordHash,
        saltBase64: record.salt,
        iterations: record.kdfIterations,
      );

      if (!verified) {
        final nextAttempts = record.failedAttempts + 1;
        if (nextAttempts >= _maxOfflineFailedAttempts) {
          final lockUntil = DateTime.now().add(_offlineLockoutDuration).toIso8601String();
          await _authVaultStore.updateVaultAuthState(
            email: inputUser,
            serverUrl: normalizedServer,
            failedAttempts: nextAttempts,
            lockedUntil: lockUntil,
          );
          loginErrorMessage =
              'Account temporarily locked due to consecutive failed offline login attempts. Please wait 60s before trying again.';
        } else {
          await _authVaultStore.updateVaultAuthState(
            email: inputUser,
            serverUrl: normalizedServer,
            failedAttempts: nextAttempts,
          );
          loginErrorMessage = 'Offline authentication failed: Incorrect password for this device.';
        }
        return false;
      }

      // 4. Verified! Reset failure counters & restore full user + role + routing context
      final nowIso = DateTime.now().toIso8601String();
      await _authVaultStore.updateVaultAuthState(
        email: inputUser,
        serverUrl: normalizedServer,
        failedAttempts: 0,
        clearLockedUntil: true,
        lastOfflineAuthAt: nowIso,
      );

      loggedInEmail = record.email;
      loggedInFullName = record.fullName;
      employeeId = record.employeeId;
      employeeReportsTo = record.employeeReportsTo;
      employeeCompany = record.employeeCompany;
      employeeDepartment = record.employeeDepartment;
      employeeBranch = record.employeeBranch;
      _userRoleProfile = record.roleProfile;
      _userDesignation = record.designation;
      _hasSfeRole = record.hasSfeRole;
      _lastKnownRoleNames = List<String>.unmodifiable(record.roleNames);

      if (record.availablePrograms.isNotEmpty) {
        final mergedPrograms = {...availablePrograms, ...record.availablePrograms}.toList()..sort();
        availablePrograms = mergedPrograms;
      }
      selectedProgram = '';
      _autoDetectProgram();
      // Only fall back to persisted selectedProgram if Employee.branch / department did not resolve one
      if (selectedProgram.isEmpty && record.selectedProgram.trim().isNotEmpty) {
        final savedProg = record.selectedProgram.trim();
        _ensureProgramInAvailableList(savedProg);
        selectedProgram = savedProg;
      }
      if (record.territoryInfos.isNotEmpty) {
        _territoryInfos = record.territoryInfos.map(TerritoryInfo.fromJson).toList();
      }
      if (record.salesPersons.isNotEmpty) {
        _salesPersons = record.salesPersons.map((m) => Map<String, dynamic>.from(m)).toList();
      }

      _applyPositionFromRoleProfile(
        roleProfile: record.roleProfile,
        roleNames: record.roleNames,
        email: record.email,
        designation: record.designation,
      );

      if (!_isRoleAuthorized) {
        logout();
        loginErrorMessage =
            'Access Restricted: Your account is not authorized to access this application.';
        return false;
      }

      await _ensureUserCacheIsolation(loggedInEmail!);
      NotificationService.saveLastActiveUser(loggedInEmail!);
      NotificationService.checkAndNotifyPendingRejections(
        _cachedInstitutions,
        userEmail: loggedInEmail,
      );

      _sessionCookie = null;
      _csrfToken = null;
      _isOfflineAuthenticated = true;
      // Hold credentials strictly in volatile RAM until reconnect upgrades to a live ERPNext sid
      _volatileReauthUsername = record.email;
      _volatileReauthPassword = password;

      loginErrorMessage = null;
      _syncRequiresReauth = false;
      _hasShownPendingApprovalPopup = false;
      await refreshPendingOfflineQueueState();
      notifyListeners();
      AppLogger.i('ApiService', 'Authenticated user offline via SQLite PBKDF2 vault.');
      return true;
    }

    // Legacy compatibility bridge for users enrolled via Biometrics prior to v.1.1.1-alpha
    try {
      final savedCreds = await BiometricService.getSavedCredentials();
      if (savedCreds != null) {
        final savedUser = (savedCreds['username'] ?? '').trim().toLowerCase();
        final savedPass = savedCreds['password'] ?? '';
        if (savedUser == inputUser && savedPass == password) {
          loggedInEmail = savedCreds['username']!.trim();
          if (savedCreds['full_name'] != null && savedCreds['full_name']!.isNotEmpty) {
            loggedInFullName = savedCreds['full_name']!;
          }
          try {
            final cachedEmp = await _readFromCache('employee_profile_cache.json');
            if (cachedEmp != null) {
              final empMap = jsonDecode(cachedEmp);
              if (empMap is Map<String, dynamic> && _employeeMapMatchesEmail(empMap, loggedInEmail ?? '')) {
                employeeId ??= empMap['name']?.toString();
                employeeReportsTo ??= empMap['reports_to']?.toString();
                employeeCompany ??= empMap['company']?.toString();
                employeeDepartment ??= empMap['department']?.toString();
                employeeBranch ??= empMap['branch']?.toString();
                final cachedUserId = (empMap['user_id'] ?? empMap['company_email'] ?? '').toString().trim();
                if (cachedUserId.contains('@') && !(loggedInEmail ?? '').contains('@')) {
                  loggedInEmail = cachedUserId;
                }
                final cachedDesig = empMap['designation']?.toString() ?? '';
                if (_userDesignation.isEmpty && cachedDesig.isNotEmpty) {
                  _userDesignation = cachedDesig;
                }
              }
            }
          } catch (_) {}
          selectedProgram = '';
          _autoDetectProgram();
          final savedPos = savedCreds['position'] ?? '';
          _applyPositionFromRoleProfile(
            roleProfile: savedPos,
            roleNames: [savedPos],
            email: loggedInEmail ?? '',
            designation: _userDesignation,
          );
          if (!_isRoleAuthorized) {
            logout();
            loginErrorMessage =
                'Access Restricted: Your account is not authorized to access this application.';
            return false;
          }
          await _ensureUserCacheIsolation(loggedInEmail!);
          NotificationService.saveLastActiveUser(loggedInEmail!);
          NotificationService.checkAndNotifyPendingRejections(
            _cachedInstitutions,
            userEmail: loggedInEmail,
          );
          _sessionCookie = null;
          _csrfToken = null;
          _isOfflineAuthenticated = true;
          _volatileReauthUsername = loggedInEmail;
          _volatileReauthPassword = password;
          loginErrorMessage = null;
          _syncRequiresReauth = false;
          _hasShownPendingApprovalPopup = false;
          await enrollUserInOfflineVault(username: loggedInEmail!, password: password);
          await refreshPendingOfflineQueueState();
          notifyListeners();
          return true;
        }
      }
    } catch (_) {}

    loginErrorMessage =
        'First-time sign-in requires an internet connection. Please connect to the internet once to securely verify and store your account on this device.';
    return false;
  }

  /// Authenticate against ERPNext v15 (or verified local SQLite vault when offline)
  Future<bool> login(String username, String password) async {
    if (_isOffline) {
      return _loginViaOfflineVault(username, password);
    }
    loginErrorMessage = null;
    final url = Uri.parse('$baseUrl/api/method/login');
    try {
      final response = await http.post(
          url,
          headers: {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          body: jsonEncode({
            'usr': username,
            'pwd': password,
          }),
      ).timeout(const Duration(seconds: 15));

      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        if (body['message'] == 'Logged In') {
          // Store username as the logged-in email
          loggedInEmail = username.trim();
          if (body['full_name'] != null && body['full_name'].toString().isNotEmpty) {
            loggedInFullName = body['full_name'].toString();
          } else if (body['user_fullname'] != null && body['user_fullname'].toString().isNotEmpty) {
            loggedInFullName = body['user_fullname'].toString();
          }

          _applyPositionFromRoleProfile(
            roleProfile: _userRoleProfile,
            roleNames: [],
            email: loggedInEmail ?? '',
            designation: _userDesignation,
          );

          // Parse cookie header to persist session (e.g. sid=xxxxxx)
          final rawCookie = response.headers['set-cookie'];
          if (rawCookie != null) {
            _sessionCookie = rawCookie.split(';').firstWhere(
                  (c) => c.trim().startsWith('sid='),
                  orElse: () => '',
                );
          }

          // Clear prior session program/employee fields & freshness caches before resolving fresh Employee.branch
          invalidateResourceCaches(all: true);
          selectedProgram = '';
          employeeId = null;
          employeeReportsTo = null;
          employeeCompany = null;
          employeeDepartment = null;
          employeeBranch = null;

          await fetchPrograms();
          await fetchAvailablePrograms();
          await fetchLoggedInUserInfo();

          if (!_isRoleAuthorized) {
            final unauthProfile = _userRoleProfile.isNotEmpty ? _userRoleProfile : 'Unassigned';
            final unauthDesig = _userDesignation.isNotEmpty ? 'Designation: "$_userDesignation"' : 'Unassigned Designation';
            logout();
            loginErrorMessage = 'Access Restricted: Your account ($unauthDesig, Role Profile: "$unauthProfile") is not authorized to access this application. Only System Manager, Sales Manager, Sales User, and Sales Force Effectiveness roles are permitted.';
            return false;
          }

          // Enforce user cache isolation ONLY after role authorization succeeds
          await _ensureUserCacheIsolation(loggedInEmail!);
          NotificationService.saveLastActiveUser(loggedInEmail!);
          NotificationService.checkAndNotifyPendingRejections(_cachedInstitutions, userEmail: loggedInEmail);

          _isOfflineAuthenticated = false;
          _clearVolatileReauthCredentials();

          // Enroll / refresh verified account securely in SQLite PBKDF2 offline auth vault
          await enrollUserInOfflineVault(
            username: loggedInEmail ?? username,
            password: password,
          );

          loginErrorMessage = null;
          _syncRequiresReauth = false;
          _hasShownPendingApprovalPopup = false;
          await refreshPendingOfflineQueueState();
          // Prime all profiling caches in background so full offline profiling works immediately
          unawaited(primeOfflineCaches());
          // Automatically flush any queued offline submissions/institutions saved by this user
          if (_pendingOfflineSyncCount > 0) {
            unawaited(syncOfflineQueue());
          }
          return true;
        }
      } else {
        try {
          final errBody = jsonDecode(response.body);
          if (errBody['message'] != null && errBody['message'].toString().isNotEmpty) {
            loginErrorMessage = errBody['message'].toString();
          } else if (errBody['exception'] != null) {
            final exc = errBody['exception'].toString();
            if (exc.contains('locked')) {
              loginErrorMessage = 'Account temporarily locked due to consecutive login attempts. Please wait 60 seconds before trying again.';
            } else {
              loginErrorMessage = exc.split(':').last.trim();
            }
          } else {
            loginErrorMessage = 'Authentication failed (Status ${response.statusCode}). Please verify your credentials.';
          }
        } catch (_) {
          loginErrorMessage = 'Authentication failed. Please verify your credentials.';
        }
        return false;
      }
      return false;
    } catch (e) {
      if (isConnectivityError(e)) {
        AppLogger.i('ApiService', 'Network unreachable during login; attempting SQLite offline auth vault.');
        _isOffline = true;
        notifyListeners();
        return _loginViaOfflineVault(username, password);
      }
      AppLogger.d('ApiService', 'Login error: $e');
      loginErrorMessage = 'Unable to reach the server. Please check your internet connection.';
      return false;
    }
  }

  bool _employeeMapMatchesEmail(Map<String, dynamic> emp, String userEmail) {
    final target = userEmail.trim().toLowerCase();
    if (target.isEmpty) return true;
    final userId = (emp['user_id'] ?? '').toString().trim().toLowerCase();
    final companyEmail = (emp['company_email'] ?? '').toString().trim().toLowerCase();
    final personalEmail = (emp['personal_email'] ?? '').toString().trim().toLowerCase();
    if (userId.isEmpty && companyEmail.isEmpty && personalEmail.isEmpty) {
      return false;
    }
    return userId == target || companyEmail == target || personalEmail == target;
  }

  /// Fetch Employee record and Designation from ERPNext Employee doctype (including `branch`)
  Future<Map<String, dynamic>?> fetchEmployeeDesignation(String userEmail) async {
    final cleanEmail = userEmail.trim();
    if (_isOffline) {
      final cached = await _readFromCache('employee_profile_cache.json');
      if (cached != null) {
        try {
          final emp = jsonDecode(cached) as Map<String, dynamic>;
          if (_employeeMapMatchesEmail(emp, cleanEmail)) {
            return emp;
          }
        } catch (_) {}
      }
      return null;
    }

    const fullFieldsJson =
        '["name","employee_name","first_name","middle_name","last_name","designation","user_id","company_email","personal_email","company","department","branch","reports_to"]';
    const coreFieldsJson =
        '["name","employee_name","designation","user_id","company_email","company","department","branch","reports_to"]';

    // 1. Query Employee by user_id
    try {
      final filtersJson = jsonEncode([
        ['user_id', '=', cleanEmail]
      ]);
      final empUrl = Uri.parse(
        '$baseUrl/api/resource/Employee?filters=${Uri.encodeQueryComponent(filtersJson)}&fields=${Uri.encodeQueryComponent(fullFieldsJson)}&limit=1',
      );
      final empResp = await http.get(empUrl, headers: _headers).timeout(const Duration(seconds: 15));
      if (empResp.statusCode == 200) {
        final body = jsonDecode(empResp.body);
        final List<dynamic> data = body['data'] ?? [];
        if (data.isNotEmpty) {
          final emp = Map<String, dynamic>.from(data.first as Map);
          await _writeToCache('employee_profile_cache.json', jsonEncode(emp));
          return emp;
        }
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Employee query by user_id error: $e');
    }

    // 2. Query Employee by company_email
    try {
      final filtersJson = jsonEncode([
        ['company_email', '=', cleanEmail]
      ]);
      final empUrl = Uri.parse(
        '$baseUrl/api/resource/Employee?filters=${Uri.encodeQueryComponent(filtersJson)}&fields=${Uri.encodeQueryComponent(fullFieldsJson)}&limit=1',
      );
      final empResp = await http.get(empUrl, headers: _headers).timeout(const Duration(seconds: 15));
      if (empResp.statusCode == 200) {
        final body = jsonDecode(empResp.body);
        final List<dynamic> data = body['data'] ?? [];
        if (data.isNotEmpty) {
          final emp = Map<String, dynamic>.from(data.first as Map);
          await _writeToCache('employee_profile_cache.json', jsonEncode(emp));
          return emp;
        }
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Employee query by company_email error: $e');
    }

    // 3. Query Employee by personal_email
    try {
      final filtersJson = jsonEncode([
        ['personal_email', '=', cleanEmail]
      ]);
      final empUrl = Uri.parse(
        '$baseUrl/api/resource/Employee?filters=${Uri.encodeQueryComponent(filtersJson)}&fields=${Uri.encodeQueryComponent(fullFieldsJson)}&limit=1',
      );
      final empResp = await http.get(empUrl, headers: _headers).timeout(const Duration(seconds: 15));
      if (empResp.statusCode == 200) {
        final body = jsonDecode(empResp.body);
        final List<dynamic> data = body['data'] ?? [];
        if (data.isNotEmpty) {
          final emp = Map<String, dynamic>.from(data.first as Map);
          await _writeToCache('employee_profile_cache.json', jsonEncode(emp));
          return emp;
        }
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Employee query by personal_email error: $e');
    }

    // 4. Whitelisted client RPC get_list fallback (core permlevel-0 fields including branch)
    try {
      final filtersJson = jsonEncode([
        ['user_id', '=', cleanEmail]
      ]);
      final clientUrl = Uri.parse(
        '$baseUrl/api/method/frappe.client.get_list?doctype=Employee&filters=${Uri.encodeQueryComponent(filtersJson)}&fields=${Uri.encodeQueryComponent(coreFieldsJson)}&limit_page_length=1',
      );
      final clientResp = await http.get(clientUrl, headers: _headers).timeout(const Duration(seconds: 15));
      if (clientResp.statusCode == 200) {
        final body = jsonDecode(clientResp.body);
        final List<dynamic> data = body['message'] ?? body['data'] ?? [];
        if (data.isNotEmpty) {
          final emp = Map<String, dynamic>.from(data.first as Map);
          await _writeToCache('employee_profile_cache.json', jsonEncode(emp));
          return emp;
        }
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Employee client get_list query error: $e');
    }

    // 4b. Whitelisted frappe.client.get_value fallback (resolves Employee.branch cleanly under strict role perms)
    try {
      final filtersObj = jsonEncode({'user_id': cleanEmail});
      final valUrl = Uri.parse(
        '$baseUrl/api/method/frappe.client.get_value?doctype=Employee&filters=${Uri.encodeQueryComponent(filtersObj)}&fieldname=${Uri.encodeQueryComponent(coreFieldsJson)}',
      );
      final valResp = await http.get(valUrl, headers: _headers).timeout(const Duration(seconds: 15));
      if (valResp.statusCode == 200) {
        final body = jsonDecode(valResp.body);
        final msg = body['message'];
        if (msg is Map && msg.isNotEmpty) {
          final emp = Map<String, dynamic>.from(msg);
          await _writeToCache('employee_profile_cache.json', jsonEncode(emp));
          return emp;
        }
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Employee client get_value query error: $e');
    }

    // 4c. User-Permission scoped Employee fallback (handles case-variant user_id when server restricts to self)
    try {
      final scopedUrl = Uri.parse(
        '$baseUrl/api/resource/Employee?fields=${Uri.encodeQueryComponent(coreFieldsJson)}&limit=5',
      );
      final scopedResp = await http.get(scopedUrl, headers: _headers).timeout(const Duration(seconds: 15));
      if (scopedResp.statusCode == 200) {
        final body = jsonDecode(scopedResp.body);
        final List<dynamic> data = body['data'] ?? [];
        for (final raw in data) {
          if (raw is Map) {
            final emp = Map<String, dynamic>.from(raw);
            if (_employeeMapMatchesEmail(emp, cleanEmail)) {
              await _writeToCache('employee_profile_cache.json', jsonEncode(emp));
              return emp;
            }
          }
        }
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Employee scoped fallback query error: $e');
    }

    // 5. Cache fallback (strictly verified to match the current user email)
    final cached = await _readFromCache('employee_profile_cache.json');
    if (cached != null) {
      try {
        final emp = jsonDecode(cached) as Map<String, dynamic>;
        if (_employeeMapMatchesEmail(emp, cleanEmail)) {
          return emp;
        }
      } catch (_) {}
    }

    return null;
  }

  Future<void> fetchLoggedInUserInfo() async {
    if (_isOffline || _sessionCookie == null) {
      if (employeeCompany == null || employeeBranch == null) {
        final cachedEmp = await _readFromCache('employee_profile_cache.json');
        if (cachedEmp != null) {
          try {
            final empMap = jsonDecode(cachedEmp) as Map<String, dynamic>;
            if (_employeeMapMatchesEmail(empMap, loggedInEmail ?? '')) {
              employeeId ??= empMap['name']?.toString();
              employeeReportsTo ??= empMap['reports_to']?.toString();
              employeeCompany ??= empMap['company']?.toString();
              employeeDepartment ??= empMap['department']?.toString();
              employeeBranch ??= empMap['branch']?.toString();
            }
          } catch (_) {}
        }
      }
      _applyPositionFromRoleProfile(
        roleProfile: _userRoleProfile,
        roleNames: [],
        email: loggedInEmail ?? '',
        designation: _userDesignation,
      );
      _autoDetectProgram();
      return;
    }
    try {
      final url = Uri.parse('$baseUrl/api/method/frappe.auth.get_logged_user');
      final response = await http.get(url, headers: _headers);
      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        final userEmail = body['message'];
        if (userEmail != null && userEmail is String) {
          loggedInEmail = userEmail;

          // 1. Fetch User document to extract role_profile_name and roles
          final userDocUrl = Uri.parse('$baseUrl/api/resource/User/${Uri.encodeComponent(userEmail)}');
          final userDocRes = await http.get(userDocUrl, headers: _headers);
          
          // Also fetch Has Role records directly as fallback
          final hasRoleUrl = Uri.parse('$baseUrl/api/resource/Has%20Role?filters=[["parent","=","$userEmail"]]&fields=["role"]&limit=100');
          final hasRoleRes = await http.get(hasRoleUrl, headers: _headers);

          String roleProfile = '';
          List<String> roleNames = [];
          if (userDocRes.statusCode == 200) {
            final userDocBody = jsonDecode(userDocRes.body);
            final data = userDocBody['data'];
            if (data != null) {
              if (data['role_profile_name'] != null && data['role_profile_name'].toString().trim().isNotEmpty) {
                roleProfile = data['role_profile_name'].toString().trim();
              }
              if (data['full_name'] != null && data['full_name'].toString().isNotEmpty) {
                loggedInFullName = data['full_name'];
              }
              if (data['roles'] is List) {
                roleNames.addAll((data['roles'] as List).map((r) => r is Map ? (r['role']?.toString().toLowerCase() ?? '') : r.toString().toLowerCase()));
              }
            }
          }

          // 1b. Fetch active/checked roles directly from frappe.boot on /app (most accurate in ERPNext)
          try {
            final appUrl = Uri.parse('$baseUrl/app');
            final appRes = await http.get(appUrl, headers: _headers);
            if (appRes.statusCode == 200) {
              final html = appRes.body;
              final csrfMatch = RegExp(r'frappe\.csrf_token\s*=\s*["\x27]([^"\x27]+)["\x27]').firstMatch(html);
              if (csrfMatch != null) {
                _csrfToken = csrfMatch.group(1);
              }
              final idx = html.indexOf('frappe.boot =');
              if (idx != -1) {
                final endIdx = html.indexOf('};\n', idx);
                if (endIdx != -1) {
                  final jsonStr = html.substring(idx + 'frappe.boot ='.length, endIdx + 1).trim();
                  final bootData = jsonDecode(jsonStr);
                  if ((_csrfToken == null || _csrfToken!.isEmpty) && bootData['csrf_token'] != null) {
                    _csrfToken = bootData['csrf_token'].toString();
                  }
                  final bootUser = bootData['user'];
                  if (bootUser != null) {
                    if (bootUser['roles'] is List) {
                      for (var r in bootUser['roles']) {
                        final rLower = r.toString().toLowerCase().trim();
                        if (rLower.isNotEmpty && !roleNames.contains(rLower)) {
                          roleNames.add(rLower);
                        }
                      }
                    }
                    if ((loggedInFullName == null || loggedInFullName!.isEmpty)) {
                      final fn = (bootUser['first_name'] ?? '').toString().trim();
                      final ln = (bootUser['last_name'] ?? '').toString().trim();
                      final full = '$fn $ln'.trim();
                      if (full.isNotEmpty) {
                        loggedInFullName = full;
                      }
                    }
                  }
                }
              }
            }
          } catch (e) {
            AppLogger.d('ApiService', 'Non-blocking /app boot role extraction: $e');
          }

          // Fallback: Query frappe.client.get_value for role_profile_name if not returned in REST resource
          if (roleProfile.isEmpty) {
            try {
              final getValUrl = Uri.parse('$baseUrl/api/method/frappe.client.get_value?doctype=User&filters={"name":"$userEmail"}&fieldname=["role_profile_name","full_name"]');
              final getValRes = await http.get(getValUrl, headers: _headers);
              if (getValRes.statusCode == 200) {
                final valBody = jsonDecode(getValRes.body);
                final msg = valBody['message'];
                if (msg is Map && msg['role_profile_name'] != null && msg['role_profile_name'].toString().trim().isNotEmpty) {
                  roleProfile = msg['role_profile_name'].toString().trim();
                }
              }
            } catch (_) {}
          }

          // Fallback role profile derivation if hidden on User doc
          if (roleProfile.isEmpty) {
            final lowerUser = userEmail.toLowerCase().trim();
            if (administratorEmails.contains(lowerUser) || roleNames.contains('system manager') || roleNames.contains('administrator')) {
              roleProfile = 'Administrator';
            } else if (roleNames.contains('sales force effectiveness') || roleNames.contains('sfe')) {
              roleProfile = 'Sales Force Effectiveness';
            } else if (roleNames.contains('sales manager') || roleNames.contains('superior') || roleNames.contains('field force manager')) {
              roleProfile = 'Sales Manager';
            } else if (roleNames.contains('sales user')) {
              roleProfile = 'Employee + Sales User';
            }
          }

          if (hasRoleRes.statusCode == 200) {
            final hasRoleBody = jsonDecode(hasRoleRes.body);
            final List<dynamic> hrData = hasRoleBody['data'] ?? [];
            for (var hr in hrData) {
              final rName = hr is Map ? (hr['role']?.toString().toLowerCase() ?? '') : hr.toString().toLowerCase();
              if (rName.isNotEmpty && !roleNames.contains(rName)) {
                roleNames.add(rName);
              }
            }
          }

          // 2. Fetch Employee Designation (used as the UI indicator for who logged in)
          final empData = await fetchEmployeeDesignation(userEmail);
          String designation = '';
          if (empData != null) {
            employeeId = empData['name']?.toString();
            employeeReportsTo = empData['reports_to']?.toString();
            employeeCompany = empData['company']?.toString();
            employeeDepartment = empData['department']?.toString();
            employeeBranch = empData['branch']?.toString();
            if (empData['employee_name'] != null && empData['employee_name'].toString().trim().isNotEmpty) {
              loggedInFullName = empData['employee_name'].toString().trim();
            }
            if (empData['designation'] != null) {
              designation = empData['designation'].toString().trim();
            }
          }

          // 3. Apply position strictly based on role_profile_name and workflow allowed roles
          _applyPositionFromRoleProfile(
            roleProfile: roleProfile,
            roleNames: roleNames,
            email: userEmail,
            designation: designation,
          );

          // Auto-detect selectedProgram from employee department/branch
          _autoDetectProgram();

          // Pre-warm live Territory and Sales Person trees (non-fatal if offline)
          await Future.wait([
            fetchTerritoryInfos(forceRefresh: true).catchError((_) => <TerritoryInfo>[]),
            fetchSalesPersons(forceRefresh: true).catchError((_) => <Map<String, dynamic>>[]),
          ]);

          notifyListeners();
        }
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Error fetching logged in user info: $e');
      _applyPositionFromRoleProfile(
        roleProfile: _userRoleProfile,
        roleNames: [],
        email: loggedInEmail ?? '',
        designation: _userDesignation,
      );
    }
  }

  /// Auto-detect the user's Account/Program directly from ERPNext `Employee.branch`
  /// (falling back to department/heuristics only when `Employee.branch` is blank — never hardcoded to COREnergy).
  void _autoDetectProgram() {
    final rawBranch = (employeeBranch ?? '').trim();
    final branchLower = rawBranch.toLowerCase();
    final dept = (employeeDepartment ?? '').toLowerCase().trim();
    final lowerEmail = (loggedInEmail ?? '').toLowerCase().trim();

    // 1. Authoritative Source of Truth: ERPNext Employee.branch (Link -> Branch, e.g. "iNova-Dental")
    if (rawBranch.isNotEmpty) {
      _ensureProgramInAvailableList(rawBranch);
      selectedProgram = rawBranch;
      return;
    }

    // 2. Fallback when Employee.branch is empty: match Employee.department against availablePrograms
    if (dept.isNotEmpty) {
      for (final prog in availablePrograms) {
        final pLower = prog.toLowerCase().trim();
        if (dept == pLower || dept.contains(pLower) || pLower.contains(dept)) {
          selectedProgram = prog;
          return;
        }
      }
    }

    // 3. Keyword, team, and email heuristics fallback (only when Employee.branch is missing)
    final combined = '$dept $branchLower $lowerEmail';
    if (combined.contains('inova') || branchLower == 'inv' || dept == 'inv') {
      _ensureProgramInAvailableList('iNova-Dental');
      selectedProgram = 'iNova-Dental';
    } else if (combined.contains('abbott') || combined.contains('adc') || lowerEmail.contains('mengorio') || lowerEmail == 'admendoza@profinsights.biz') {
      selectedProgram = 'Abbott Diabetes Care';
    } else if (combined.contains('bayer') || combined.contains('bch') || lowerEmail.contains('sanjuan') || lowerEmail == 'aodimaano@profinsights.biz') {
      if (combined.contains('team 3')) {
        selectedProgram = 'Bayer Consumer Health - Team 3';
      } else if (combined.contains('team 2')) {
        selectedProgram = 'Bayer Consumer Health - Team 2';
      } else {
        selectedProgram = 'Bayer Consumer Health - Team 1';
      }
    } else if (combined.contains('ritemed') || combined.contains('rtmd') || lowerEmail.contains('alvino') || lowerEmail.contains('smolejon')) {
      selectedProgram = 'RiteMed';
    } else if (combined.contains('vivaro') || lowerEmail.contains('cruzkaren') || lowerEmail.contains('skabigting')) {
      selectedProgram = 'Vivaro';
    } else if (combined.contains('exeltis') || lowerEmail.contains('exeltis')) {
      selectedProgram = 'Exeltis (Philippines)';
    } else if (combined.contains('taisho') || combined.contains('tppi')) {
      if (combined.contains('pedia')) {
        selectedProgram = 'Taisho Hospital Team - Pedia';
      } else if (combined.contains('mdrp')) {
        selectedProgram = 'Taisho PH-MDRP';
      } else if (combined.contains('merchandising') || combined.contains('tmp')) {
        selectedProgram = 'Taisho Trade Merchandising Program';
      } else {
        selectedProgram = 'Taisho Hospital Team - Primary Care (Adult)';
      }
    } else if (combined.contains('fonterra') || combined.contains('anmum') || combined.contains('anlene')) {
      selectedProgram = 'Fonterra';
    } else if (combined.contains('biomerieux')) {
      selectedProgram = 'Biomerieux';
    } else if (combined.contains('corenergy') || combined.contains('cor energy')) {
      selectedProgram = 'COREnergy';
    } else if (combined.contains('nes')) {
      selectedProgram = 'NES';
    } else if (combined.contains('nurturemed')) {
      selectedProgram = 'Nurturemed';
    } else if (combined.contains('pch')) {
      selectedProgram = 'PCH 1';
    } else if (combined.contains('pharmabest')) {
      selectedProgram = 'Pharmabest';
    } else if (combined.contains('tstacco')) {
      selectedProgram = 'TSTACCO';
    } else if (combined.contains('tstacc1')) {
      selectedProgram = 'TSTACC1';
    }
  }

  @visibleForTesting
  void autoDetectProgramForTesting() {
    _autoDetectProgram();
  }

  /// Determine user permissions based on role_profile_name and ERPNext roles,
  /// while preserving designation strictly as the UI display indicator on top-right.
  void _applyPositionFromRoleProfile({
    required String roleProfile,
    required List<String> roleNames,
    required String email,
    required String designation,
  }) {
    if (roleProfile.isNotEmpty) {
      _userRoleProfile = roleProfile.trim();
    }
    if (designation.isNotEmpty) {
      _userDesignation = designation.trim();
    }

    final lowerRoleProfile = _userRoleProfile.toLowerCase();
    final lowerEmail = email.toLowerCase().trim();
    final lowerDesignation = _userDesignation.toLowerCase().trim();
    final lowerDepartment = (employeeDepartment ?? '').toLowerCase().trim();
    final lowerBranch = (employeeBranch ?? '').toLowerCase().trim();
    final normalizedRoles = roleNames.map((r) => r.toLowerCase().trim()).toList();
    if (normalizedRoles.isNotEmpty) {
      _lastKnownRoleNames = List<String>.unmodifiable(normalizedRoles);
    }

    final bool detectedSfe =
        normalizedRoles.any((r) => r == 'sales force effectiveness' || r == 'sfe' || r.contains('sales force effectiveness')) ||
        lowerRoleProfile.contains('sales force effectiveness') ||
        lowerRoleProfile.contains('sfe') ||
        lowerDesignation.contains('sales force effectiveness') ||
        lowerDesignation.contains('sfe') ||
        lowerDepartment.contains('sales force effectiveness') ||
        lowerDepartment.contains('sfe') ||
        lowerBranch.startsWith('sfe');
    _hasSfeRole = detectedSfe;

    // 1. System Manager / Administrator (Admin position - Allowed Role 1)
    if (administratorEmails.contains(lowerEmail) ||
        lowerEmail.contains('cig-it') ||
        normalizedRoles.any((r) => r == 'system manager' || r == 'administrator' || r.contains('it staff')) ||
        lowerRoleProfile == 'system manager' ||
        lowerRoleProfile == 'administrator' ||
        lowerRoleProfile.contains('admin') ||
        lowerRoleProfile.contains('system master') ||
        lowerRoleProfile.contains('it manager') ||
        lowerRoleProfile.contains('it staff') ||
        lowerRoleProfile.contains('technical support')) {
      _userPosition = UserPosition.admin;
      _isRoleAuthorized = true;
      if (_userRoleProfile.isEmpty) _userRoleProfile = detectedSfe ? 'Sales Force Effectiveness' : 'Administrator';
      if (_userDesignation.isEmpty) _userDesignation = detectedSfe ? 'SFE Specialist' : 'Administrator';
    } 
    // 2. Sales Force Effectiveness (SFE Specialist position)
    else if (detectedSfe) {
      _userPosition = UserPosition.sfe;
      _isRoleAuthorized = true;
      if (_userRoleProfile.isEmpty) _userRoleProfile = 'Sales Force Effectiveness';
      if (_userDesignation.isEmpty) _userDesignation = 'SFE Specialist';
    } 
    // 3. Sales & Marketing Manager / Sales Manager / Superior (Manager position - Allowed Role 2)
    else if (normalizedRoles.any((r) => r == 'sales manager' || r == 'superior' || r == 'field force manager' || r == 'next level manager' || r.contains('sales manager')) ||
             lowerRoleProfile.contains('sales manager') ||
             lowerRoleProfile.contains('sales & marketing manager') ||
             lowerRoleProfile.contains('marketing manager') ||
             lowerRoleProfile.contains('sales and marketing manager') ||
             lowerRoleProfile.contains('phss') ||
             lowerRoleProfile.contains('superior') ||
             lowerRoleProfile.contains('manager') ||
             lowerRoleProfile.contains('supervisor') ||
             lowerRoleProfile.contains('dsm') ||
             lowerRoleProfile.contains('rsm') ||
             lowerRoleProfile.contains('asm') ||
             lowerRoleProfile.contains('gm') ||
             lowerRoleProfile.contains('tsm') ||
             lowerRoleProfile.contains('director') ||
             lowerDesignation.contains('supervisor') ||
             lowerDesignation.contains('manager') ||
             lowerDesignation.contains('dsm') ||
             lowerDesignation.contains('rsm') ||
             lowerDesignation.contains('asm') ||
             lowerDesignation.contains('phss') ||
             lowerDesignation.contains('program head') ||
             lowerDesignation.contains('team leader') ||
             lowerEmail == 'admendoza@profinsights.biz') {
      _userPosition = UserPosition.manager;
      _isRoleAuthorized = true;
      if (_userRoleProfile.isEmpty) _userRoleProfile = 'Sales Manager';
      if (_userDesignation.isEmpty) _userDesignation = 'District Sales Manager';
    }
    // 4. Sales User / Field Sales Representative (MedRep position - Allowed Role 4)
    else if (normalizedRoles.any((r) => r == 'sales user' || r.contains('sales user') || r.contains('medical representative')) ||
             lowerRoleProfile.contains('sales user') ||
             lowerRoleProfile.contains('employee + sales user') ||
             lowerRoleProfile.contains('sales representative') ||
             lowerRoleProfile.contains('representative') ||
             lowerRoleProfile.contains('medical representative') ||
             lowerRoleProfile.contains('medrep') ||
             lowerRoleProfile.contains('field') ||
             lowerRoleProfile.contains('phsr') ||
             lowerRoleProfile.contains('sales') ||
             lowerDesignation.contains('representative') ||
             lowerDesignation.contains('phsr') ||
             lowerDesignation.contains('sales rep') ||
             lowerDesignation.contains('medical representative') ||
             lowerDesignation.contains('medrep')) {
      _userPosition = UserPosition.medRep;
      _isRoleAuthorized = true;
      if (_userRoleProfile.isEmpty) _userRoleProfile = 'Employee + Sales User';
      if (_userDesignation.isEmpty) _userDesignation = 'Sales Representative';
    } 
    // 5. Any other role is NOT authorized to access the HCP Profiling App
    else {
      _isRoleAuthorized = false;
      _userPosition = UserPosition.medRep;
    }

    notifyListeners();
  }

  @visibleForTesting
  void applyPositionForTesting({
    required String roleProfile,
    required List<String> roleNames,
    required String email,
    String designation = '',
    String? branch,
    String? department,
  }) {
    loggedInEmail = email;
    if (branch != null) employeeBranch = branch;
    if (department != null) employeeDepartment = department;
    _applyPositionFromRoleProfile(
      roleProfile: roleProfile,
      roleNames: roleNames,
      email: email,
      designation: designation,
    );
  }

  @visibleForTesting
  void setCachedInstitutionsForTesting(List<Institution> institutions) {
    _cachedInstitutions = institutions;
    notifyListeners();
  }

  @visibleForTesting
  void setTerritoryInfosForTesting(List<TerritoryInfo> territories, {bool loadedFromServer = true}) {
    _territoryInfos = List<TerritoryInfo>.from(territories);
    _territoryInfosLoadedFromServer = loadedFromServer;
    notifyListeners();
  }

  @visibleForTesting
  void setSalesPersonsForTesting(List<Map<String, dynamic>> salesPersons, {bool loadedFromServer = true}) {
    _salesPersons = salesPersons.map((e) => Map<String, dynamic>.from(e)).toList();
    _salesPersonsLoadedFromServer = loadedFromServer;
    notifyListeners();
  }

  @visibleForTesting
  void setEmployeeContextForTesting({String? fullName, String? empId}) {
    if (fullName != null) loggedInFullName = fullName;
    if (empId != null) employeeId = empId;
    notifyListeners();
  }

  bool _hasShownPendingApprovalPopup = false;
  bool get hasShownPendingApprovalPopup => _hasShownPendingApprovalPopup;
  void markPendingApprovalPopupShown() {
    _hasShownPendingApprovalPopup = true;
  }

  @visibleForTesting
  void resetPendingApprovalPopupForTesting() {
    _hasShownPendingApprovalPopup = false;
  }

  /// Log out and revoke server-side & local sessions
  void logout() {
    final activeCookie = _sessionCookie;
    final wasOffline = _isOffline;
    _sessionCookie = null;
    _csrfToken = null;
    _isOfflineAuthenticated = false;
    _lastKnownRoleNames = const [];
    _clearVolatileReauthCredentials();
    loggedInEmail = null;
    loggedInFullName = null;
    _userRoleProfile = '';
    _userDesignation = '';
    employeeId = null;
    employeeReportsTo = null;
    employeeCompany = null;
    employeeDepartment = null;
    employeeBranch = null;
    selectedProgram = '';
    _userPosition = UserPosition.medRep;
    _sfeModeOverride = false;
    _hasSfeRole = false;
    _cachedDoctors = [];
    _cachedHcpAccounts = [];
    _cachedSubmissions = [];
    _cachedInstitutions = [];
    _cachedSpecializations = [];
    _cachedHcpTypes = [];
    _cachedPsgcLocations = [];
    _cachedSurveyTemplates = [];
    invalidateResourceCaches(all: true);
    _institutionsLoadedFromServer = false;
    _territoryInfos = [];
    _salesPersons = [];
    _territoryInfosLoadedFromServer = false;
    _salesPersonsLoadedFromServer = false;
    _pendingOfflineSyncCount = 0;
    _pendingOfflineSubmissions = [];
    _pendingOfflineInstitutions = [];
    _localDrafts = [];
    _syncRequiresReauth = false;
    _hasShownPendingApprovalPopup = false;
    _lastSyncError = null;
    _recentSyncEvents.clear();
    LocationResolver.clearDynamicInstitutions();
    AppLogger.clear();
    unawaited(TerritoryWebServer.stop());
    if (!wasOffline && activeCookie != null && activeCookie.isNotEmpty) {
      unawaited(
        http
            .post(
              Uri.parse('$baseUrl/api/method/logout'),
              headers: {
                'Cookie': activeCookie,
                'Accept': 'application/json',
              },
            )
            .timeout(const Duration(seconds: 5))
            .catchError((_) => http.Response('', 200)),
      );
    }
    notifyListeners();
  }

  List<Institution> _cachedInstitutions = [];
  List<Institution> get cachedInstitutions => _cachedInstitutions;

  List<Hcp> _cachedDoctors = [];
  List<Hcp> get cachedDoctors => _cachedDoctors;

  List<HcpAccount> _cachedHcpAccounts = [];
  List<HcpAccount> get cachedHcpAccounts => _cachedHcpAccounts;

  List<HcpProfileSubmission> _cachedSubmissions = [];
  List<HcpProfileSubmission> get cachedSubmissions => _cachedSubmissions;

  /// Retrieve list of Company Institutions with region, province, city, and street address fields
  /// Posts a structured PIMS_META Comment on an Institution so ERPNext Desk and the
  /// Territory Reconfiguration Web Portal immediately reflect every mobile submission,
  /// approval, DSM endorsement, rejection, normalization, and remap.
  Future<bool> _postInstitutionMetaComment({
    required String institutionId,
    required String humanText,
    required Map<String, dynamic> meta,
  }) async {
    if (institutionId.trim().isEmpty || _isOffline) return false;
    final cleanId = institutionId.trim();
    final content = '$humanText<!--PIMS_META:${jsonEncode(meta)}-->';
    try {
      await ensureCsrfToken();
      final commentUrl = Uri.parse('$baseUrl/api/resource/Comment');
      final res = await http
          .post(
            commentUrl,
            headers: _headers,
            body: jsonEncode({
              'doctype': 'Comment',
              'comment_type': 'Comment',
              'reference_doctype': 'Institution',
              'reference_name': cleanId,
              'content': content,
            }),
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200 || res.statusCode == 201) return true;

      final insertUrl = Uri.parse('$baseUrl/api/method/frappe.client.insert');
      final rpcRes = await http
          .post(
            insertUrl,
            headers: _headers,
            body: jsonEncode({
              'doc': {
                'doctype': 'Comment',
                'comment_type': 'Comment',
                'reference_doctype': 'Institution',
                'reference_name': cleanId,
                'content': content,
              },
            }),
          )
          .timeout(const Duration(seconds: 10));
      return rpcRes.statusCode == 200 || rpcRes.statusCode == 201;
    } catch (e) {
      AppLogger.d('ApiService', '_postInstitutionMetaComment error ($cleanId): $e');
      return false;
    }
  }

  bool _institutionsLoadedFromServer = false;
  bool get institutionsLoadedFromServer => _institutionsLoadedFromServer;

  int _institutionsRevision = 0;
  int get institutionsRevision => _institutionsRevision;

  String get _institutionCacheFile => AppConfig.isDentalApp
      ? 'dental_clinic_institutions_cache_v2.json'
      : 'institutions_cache.json';

  /// Optional HTTP transport override strictly for deterministic unit tests of
  /// [fetchInstitutions]. When null, live `package:http` is used.
  @visibleForTesting
  Future<http.Response> Function(
    String method,
    Uri uri,
    Map<String, String> headers,
    Object? body,
  )? institutionsHttpOverrideForTesting;

  Future<http.Response> _sendInstitutionsHttp(
    String method,
    Uri uri, {
    Object? body,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final override = institutionsHttpOverrideForTesting;
    if (override != null) {
      return override(method, uri, Map<String, String>.from(_headers), body).timeout(timeout);
    }
    if (method.toUpperCase() == 'POST') {
      return http.post(uri, headers: _headers, body: body).timeout(timeout);
    }
    return http.get(uri, headers: _headers).timeout(timeout);
  }

  /// Queries ERPNext's authoritative `frappe.client.get_count` for `Institution`
  /// using the active variant's exact server filters so multi-page pagination
  /// never truncates under custom server page caps. Returns `null` gracefully if
  /// the role/server does not permit `get_count`.
  Future<int?> _fetchExpectedInstitutionCount({required bool isDental}) async {
    try {
      final filtersJson = jsonEncode(
        isDental ? InstitutionFilter.dentalServerFilters : const [],
      );
      final uri = Uri.parse(
        '$baseUrl/api/method/frappe.client.get_count?doctype=Institution&filters=${Uri.encodeQueryComponent(filtersJson)}',
      );
      final res = await _sendInstitutionsHttp('GET', uri, timeout: const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        final raw = decoded is Map ? decoded['message'] : null;
        if (raw is int && raw >= 0) return raw;
        if (raw is num && raw >= 0) return raw.toInt();
        final parsed = int.tryParse(raw?.toString() ?? '');
        if (parsed != null && parsed >= 0) return parsed;
      }
    } catch (_) {}
    return null;
  }

  Future<List<Institution>> fetchInstitutions() async {
    final bool isDental = AppConfig.isDentalApp;
    final String cacheKey = 'institutions_$_variantCacheTag';
    if (!_isOffline &&
        institutionsHttpOverrideForTesting == null &&
        _institutionsLoadedFromServer &&
        _cachedInstitutions.isNotEmpty &&
        _isCacheFresh(cacheKey, _institutionsCacheTtl)) {
      return _cachedInstitutions;
    }
    if (!_isOffline && institutionsHttpOverrideForTesting == null) {
      return _coalescedFetch<List<Institution>>(
        cacheKey,
        () => _fetchInstitutionsInternal(isDental: isDental, cacheKey: cacheKey),
      );
    }
    return _fetchInstitutionsInternal(isDental: isDental, cacheKey: cacheKey);
  }

  Future<List<Institution>> _fetchInstitutionsInternal({
    required bool isDental,
    required String cacheKey,
  }) async {
    final String instCacheFile = _institutionCacheFile;
    if (_isOffline) {
      final cache = await _readFromCache(instCacheFile) ??
          (isDental ? await _readFromCache('dental_institutions_cache.json') : null) ??
          (isDental ? await _readFromCache('institutions_cache.json') : null);
      if (cache != null) {
        try {
          final List<dynamic> dataList = jsonDecode(cache);
          final rawList = dataList.map((json) => Institution.fromJson(json)).toList();
          LocationResolver.registerInstitutions(rawList);
          final list = InstitutionFilter.applyVariantScope(rawList);
          _cachedInstitutions = list;
          _institutionsRevision++;
          return list;
        } catch (_) {}
      }
      // Fallback to local asset
      try {
        final String localData = (await rootBundle.loadString('assets/institutions.json')).replaceFirst('\uFEFF', '');
        final List<dynamic> dataList = jsonDecode(localData);
        final rawList = dataList.map((json) => Institution.fromJson(json)).toList();
        _institutionsLoadedFromServer = false;
        LocationResolver.registerInstitutions(rawList);
        final list = InstitutionFilter.applyVariantScope(rawList);
        _cachedInstitutions = list;
        _institutionsRevision++;
        return list;
      } catch (err) {
        AppLogger.d('ApiService', 'Failed to load local fallback institutions: $err');
        return [];
      }
    }
    const int pageSize = 500;
    const int maxPaginationSafetyLimit = 100000;
    final String dentalFilterEncoded = Uri.encodeQueryComponent(
      jsonEncode(InstitutionFilter.dentalServerFilters),
    );
    const String fullTypedFields =
        '["name","institution_name","institution_type","service_capability","ownership","region_name","province_name","city_municipality","barangay_name","street_address","workflow_state","owner","creation","modified","docstatus","rejection_reason","is_resubmission","requires_dsm_approval","linked_doctor_name"]';
    const String compactTypedFields =
        '["name","institution_name","institution_type","service_capability","ownership","region_name","province_name","city_municipality","workflow_state","owner","creation","modified","docstatus"]';

    final List<Uri Function(int offset)> queryTiers = [
      if (isDental) ...[
        (offset) => Uri.parse(
              '$baseUrl/api/resource/Institution?fields=["*"]&filters=$dentalFilterEncoded&order_by=name%20desc&limit_start=$offset&limit_page_length=$pageSize',
            ),
        (offset) => Uri.parse(
              '$baseUrl/api/resource/Institution?fields=$fullTypedFields&filters=$dentalFilterEncoded&order_by=name%20desc&limit_start=$offset&limit_page_length=$pageSize',
            ),
        (offset) => Uri.parse(
              '$baseUrl/api/resource/Institution?fields=$compactTypedFields&filters=$dentalFilterEncoded&order_by=name%20desc&limit_start=$offset&limit_page_length=$pageSize',
            ),
        (offset) => Uri.parse(
              '$baseUrl/api/method/frappe.client.get_list?doctype=Institution&fields=["*"]&filters=$dentalFilterEncoded&order_by=name%20desc&limit_start=$offset&limit_page_length=$pageSize',
            ),
        (offset) => Uri.parse(
              '$baseUrl/api/method/frappe.client.get_list?doctype=Institution&fields=$fullTypedFields&filters=$dentalFilterEncoded&order_by=name%20desc&limit_start=$offset&limit_page_length=$pageSize',
            ),
        (offset) => Uri.parse(
              '$baseUrl/api/method/frappe.client.get_list?doctype=Institution&fields=$compactTypedFields&filters=$dentalFilterEncoded&order_by=name%20desc&limit_start=$offset&limit_page_length=$pageSize',
            ),
      ],
      (offset) => Uri.parse(
            '$baseUrl/api/resource/Institution?fields=["*"]&order_by=name%20desc&limit_start=$offset&limit_page_length=$pageSize',
          ),
      (offset) => Uri.parse(
            '$baseUrl/api/resource/Institution?fields=$compactTypedFields&order_by=name%20desc&limit_start=$offset&limit_page_length=$pageSize',
          ),
      (offset) => Uri.parse(
            '$baseUrl/api/resource/Institution?fields=["name","institution_name","region_name","province_name","city_municipality","workflow_state","owner","creation","modified","docstatus"]&order_by=name%20desc&limit_start=$offset&limit_page_length=$pageSize',
          ),
      (offset) => Uri.parse(
            '$baseUrl/api/resource/Institution?fields=["name","institution_name","region_name","province_name","city_municipality","workflow_state","docstatus","owner"]&order_by=name%20desc&limit_start=$offset&limit_page_length=$pageSize',
          ),
      (offset) => Uri.parse(
            '$baseUrl/api/resource/Institution?fields=["name","institution_name"]&order_by=name%20desc&limit_start=$offset&limit_page_length=$pageSize',
          ),
      (offset) => Uri.parse(
            '$baseUrl/api/method/frappe.client.get_list?doctype=Institution&fields=["*"]&order_by=name%20desc&limit_start=$offset&limit_page_length=$pageSize',
          ),
      (offset) => Uri.parse(
            '$baseUrl/api/method/frappe.client.get_list?doctype=Institution&fields=$compactTypedFields&order_by=name%20desc&limit_start=$offset&limit_page_length=$pageSize',
          ),
      (offset) => Uri.parse(
            '$baseUrl/api/method/frappe.client.get_list?doctype=Institution&fields=["name","institution_name","region_name","province_name","city_municipality","workflow_state","docstatus","owner","creation","modified"]&order_by=name%20desc&limit_start=$offset&limit_page_length=$pageSize',
          ),
      (offset) => Uri.parse(
            '$baseUrl/api/method/frappe.client.get_list?doctype=Institution&fields=["name","institution_name","region_name","province_name","city_municipality","workflow_state","docstatus"]&order_by=name%20desc&limit_start=$offset&limit_page_length=$pageSize',
          ),
      (offset) => Uri.parse(
            '$baseUrl/api/method/frappe.client.get_list?doctype=Institution&fields=["name","institution_name"]&order_by=name%20desc&limit_start=$offset&limit_page_length=$pageSize',
          ),
    ];

    try {
      final int? expectedServerCount = await _fetchExpectedInstitutionCount(isDental: isDental);
      final Map<String, Map<String, dynamic>> uniqueByName = {};
      bool fetchedAny = false;
      bool dentalServerConfirmedEmpty = false;
      int? lastStatusCode;
      final int dentalServerTierCount = isDental ? 6 : 0;

      for (int tierIdx = 0; tierIdx < queryTiers.length; tierIdx++) {
        final buildUrl = queryTiers[tierIdx];
        final bool isDentalServerFilterTier = isDental && tierIdx < dentalServerTierCount;
        final Map<String, Map<String, dynamic>> tierUniqueByName = {};
        int offset = 0;
        bool tierSucceeded = false;
        bool tierGot200 = false;
        bool tierIncomplete = false;

        while (true) {
          http.Response? response;
          for (int attempt = 0; attempt < 2; attempt++) {
            try {
              response = await _sendInstitutionsHttp('GET', buildUrl(offset));
              if (response.statusCode == 200) break;
              if (attempt == 0 &&
                  (response.statusCode == 401 || (response.statusCode == 403 && offset > 0)) &&
                  institutionsHttpOverrideForTesting == null) {
                await _attemptVolatileSessionUpgrade();
                await ensureCsrfToken();
              } else if (response.statusCode < 500) {
                break;
              }
            } catch (_) {
              if (attempt == 1) response = null;
            }
          }
          if (response == null) {
            if (offset > 0) tierIncomplete = true;
            break;
          }
          lastStatusCode = response.statusCode;
          if (response.statusCode != 200) {
            if (offset > 0) tierIncomplete = true;
            break;
          }
          tierGot200 = true;

          final body = jsonDecode(response.body);
          final List<dynamic> rawList = (body is Map && body['data'] is List)
              ? body['data'] as List<dynamic>
              : (body is Map && body['message'] is List
                  ? body['message'] as List<dynamic>
                  : const []);

          int addedInPage = 0;
          for (final item in rawList) {
            if (item is Map) {
              final map = Map<String, dynamic>.from(item);
              final rawName = (map['name'] ?? '').toString().trim();
              final dedupKey = rawName.isNotEmpty
                  ? rawName.toLowerCase()
                  : '__row_${tierUniqueByName.length}';
              if (!tierUniqueByName.containsKey(dedupKey)) {
                tierUniqueByName[dedupKey] = map;
                addedInPage++;
              }
            }
          }

          if (addedInPage > 0) {
            tierSucceeded = true;
          }

          if (rawList.isEmpty || addedInPage == 0) {
            break;
          }
          offset += rawList.length;
          if (offset >= maxPaginationSafetyLimit) {
            break;
          }
          final bool expectMoreFromCount =
              expectedServerCount != null &&
              (isDentalServerFilterTier || !isDental) &&
              tierUniqueByName.length < expectedServerCount;
          if (expectMoreFromCount) {
            continue;
          }
          // Stop cleanly when server returned fewer rows than requested,
          // unless the server applies a common small page cap (20/50/100/200/250).
          if (rawList.length < pageSize &&
              rawList.length != 20 &&
              rawList.length != 50 &&
              rawList.length != 100 &&
              rawList.length != 200 &&
              rawList.length != 250) {
            break;
          }
        }

        if (tierIncomplete) {
          // Never accept a partially paginated tier (truncated count); try next tier.
          continue;
        }
        if (tierSucceeded && tierUniqueByName.isNotEmpty) {
          uniqueByName.addAll(tierUniqueByName);
          fetchedAny = true;
          break;
        }
        if (isDentalServerFilterTier && tierGot200) {
          fetchedAny = true;
          dentalServerConfirmedEmpty = true;
          break;
        }
      }

      // Desk ReportView fallback (for Sales User / MedRep roles blocked from direct resource list endpoints)
      if (!fetchedAny) {
        if (institutionsHttpOverrideForTesting == null) {
          await ensureCsrfToken();
        }
        final Map<String, Map<String, dynamic>> rvUniqueByName = {};
        int offset = 0;
        bool rvGot200 = false;
        bool rvIncomplete = false;
        while (true) {
          try {
            final rvPayload = jsonEncode({
              'doctype': 'Institution',
              'fields': [
                '`tabInstitution`.`name`',
                '`tabInstitution`.`institution_name`',
                '`tabInstitution`.`institution_type`',
                '`tabInstitution`.`service_capability`',
                '`tabInstitution`.`ownership`',
                '`tabInstitution`.`region_name`',
                '`tabInstitution`.`province_name`',
                '`tabInstitution`.`city_municipality`',
                '`tabInstitution`.`workflow_state`',
                '`tabInstitution`.`docstatus`',
                '`tabInstitution`.`owner`',
                '`tabInstitution`.`creation`',
                '`tabInstitution`.`modified`',
              ],
              if (isDental)
                'filters': InstitutionFilter.dentalReportViewFilters,
              'order_by': '`tabInstitution`.`name` desc',
              'start': offset,
              'page_length': pageSize,
            });
            var rvRes = await _sendInstitutionsHttp(
              'POST',
              Uri.parse('$baseUrl/api/method/frappe.desk.reportview.get'),
              body: rvPayload,
            );
            if (rvRes.statusCode == 400 && rvRes.body.contains('CSRFTokenError') && institutionsHttpOverrideForTesting == null) {
              _csrfToken = null;
              await ensureCsrfToken();
              rvRes = await _sendInstitutionsHttp(
                'POST',
                Uri.parse('$baseUrl/api/method/frappe.desk.reportview.get'),
                body: rvPayload,
              );
            }
            lastStatusCode = rvRes.statusCode;
            if (rvRes.statusCode != 200) {
              if (offset > 0) rvIncomplete = true;
              break;
            }
            rvGot200 = true;
            final rvBody = jsonDecode(rvRes.body);
            final msg = rvBody is Map ? rvBody['message'] : null;
            if (msg is Map && msg['keys'] is List && msg['values'] is List) {
              final keys = (msg['keys'] as List).map((k) => k.toString()).toList();
              final values = msg['values'] as List;
              if (values.isEmpty) {
                break;
              }
              int addedInPage = 0;
              for (final row in values) {
                if (row is List) {
                  final map = <String, dynamic>{};
                  for (var idx = 0; idx < keys.length && idx < row.length; idx++) {
                    map[keys[idx]] = row[idx];
                  }
                  final rawName = (map['name'] ?? '').toString().trim();
                  final dedupKey = rawName.isNotEmpty
                      ? rawName.toLowerCase()
                      : '__row_${rvUniqueByName.length}';
                  if (!rvUniqueByName.containsKey(dedupKey)) {
                    rvUniqueByName[dedupKey] = map;
                    addedInPage++;
                  }
                }
              }
              if (addedInPage == 0) {
                break;
              }
              offset += values.length;
              if (offset >= maxPaginationSafetyLimit) break;
              final bool expectMoreFromCount =
                  expectedServerCount != null && rvUniqueByName.length < expectedServerCount;
              if (expectMoreFromCount) {
                continue;
              }
              if (values.length < pageSize &&
                  values.length != 20 &&
                  values.length != 50 &&
                  values.length != 100 &&
                  values.length != 200 &&
                  values.length != 250) {
                break;
              }
            } else {
              break;
            }
          } catch (_) {
            if (offset > 0) rvIncomplete = true;
            break;
          }
        }
        if (!rvIncomplete && rvUniqueByName.isNotEmpty) {
          uniqueByName.addAll(rvUniqueByName);
          fetchedAny = true;
        } else if (!rvIncomplete && isDental && rvGot200) {
          fetchedAny = true;
          dentalServerConfirmedEmpty = true;
        }
      }

      // Desk Link Search fallback (uses Frappe Link Select permission if list endpoints return 403)
      if (!fetchedAny) {
        try {
          if (institutionsHttpOverrideForTesting == null) {
            await ensureCsrfToken();
          }
          final slPayload = jsonEncode({
            'doctype': 'Institution',
            'txt': '',
            'page_length': 5000,
            if (isDental) 'filters': InstitutionFilter.dentalLinkFilters,
          });
          var slRes = await _sendInstitutionsHttp(
            'POST',
            Uri.parse('$baseUrl/api/method/frappe.desk.search.search_link'),
            body: slPayload,
          );
          if (slRes.statusCode == 400 && slRes.body.contains('CSRFTokenError') && institutionsHttpOverrideForTesting == null) {
            _csrfToken = null;
            await ensureCsrfToken();
            slRes = await _sendInstitutionsHttp(
              'POST',
              Uri.parse('$baseUrl/api/method/frappe.desk.search.search_link'),
              body: slPayload,
            );
          }
          if (slRes.statusCode != 200) {
            final slFilterQuery = isDental
                ? '&filters=${Uri.encodeQueryComponent(jsonEncode(InstitutionFilter.dentalLinkFilters))}'
                : '';
            slRes = await _sendInstitutionsHttp(
              'GET',
              Uri.parse('$baseUrl/api/method/frappe.desk.search.search_link?doctype=Institution&txt=&page_length=5000$slFilterQuery'),
            );
          }
          lastStatusCode = slRes.statusCode;
          if (slRes.statusCode == 200) {
            final slBody = jsonDecode(slRes.body);
            final rawResults = (slBody is Map)
                ? (slBody['results'] ?? slBody['message'])
                : null;
            if (rawResults is List) {
              if (rawResults.isEmpty && isDental) {
                fetchedAny = true;
                dentalServerConfirmedEmpty = true;
              } else if (rawResults.isNotEmpty) {
                fetchedAny = true;
                for (final item in rawResults) {
                  if (item is Map) {
                    final id = (item['value'] ?? '').toString().trim();
                    if (id.isEmpty) continue;
                    final parsedName = LocationResolver.extractSearchLinkInstitutionName(
                      item,
                      fallbackId: id,
                    );
                    final existingCached = _cachedInstitutions
                        .where((c) => c.name.toLowerCase() == id.toLowerCase())
                        .firstOrNull;
                    final effectiveName = !LocationResolver.isInstitutionCodeLike(parsedName)
                        ? parsedName
                        : (existingCached != null &&
                                !LocationResolver.isInstitutionCodeLike(existingCached.institutionName)
                            ? existingCached.institutionName
                            : parsedName);
                    uniqueByName[id.toLowerCase()] = {
                      'name': id,
                      'institution_name': effectiveName.isNotEmpty ? effectiveName : id,
                      if (isDental)
                        'institution_type': InstitutionFilter.dentalInstitutionType
                      else if (existingCached?.institutionType != null)
                        'institution_type': existingCached!.institutionType,
                      if (isDental)
                        'service_capability': InstitutionFilter.dentalServiceCapability
                      else if (existingCached?.serviceCapability != null)
                        'service_capability': existingCached!.serviceCapability,
                      if (existingCached?.ownership != null) 'ownership': existingCached!.ownership,
                      if (existingCached?.workflowState != null) 'workflow_state': existingCached!.workflowState,
                      if (existingCached?.docstatus != null) 'docstatus': existingCached!.docstatus,
                      if (existingCached?.rejectionReason != null) 'rejection_reason': existingCached!.rejectionReason,
                      if (existingCached?.owner != null) 'owner': existingCached!.owner,
                      if (existingCached?.wasUserSubmitted == true) 'was_user_submitted': 1,
                      if (existingCached?.isCustom == true) 'is_custom': 1,
                      if (existingCached?.submittedBy != null) 'submitted_by': existingCached!.submittedBy,
                      if (existingCached?.submittedByEmail != null) 'submitted_by_email': existingCached!.submittedByEmail,
                      if (existingCached?.program != null) 'program': existingCached!.program,
                      if (existingCached?.territory != null) 'territory': existingCached!.territory,
                      if (existingCached?.isCertified == true) 'is_certified': 1,
                      if (existingCached?.requiresDsmApproval == true) 'requires_dsm_approval': 1,
                      if (existingCached?.linkedDoctorName != null) 'linked_doctor_name': existingCached!.linkedDoctorName,
                    };
                  }
                }
              }
            }
          }
        } catch (_) {}
      }

      if (fetchedAny && (uniqueByName.isNotEmpty || dentalServerConfirmedEmpty)) {
        _institutionsLoadedFromServer = true;
        final List<Map<String, dynamic>> dataList = uniqueByName.values.toList();

        // Hydrate PIMS_META & Audit Trail from Frappe Comment doctype (ensures 100% sync with SFE Web Portal)
        try {
          List<dynamic> comments = [];
          final commentUrl = Uri.parse(
            '$baseUrl/api/resource/Comment?fields=["name","reference_name","content","comment_by","owner","creation"]&filters=[["reference_doctype","=","Institution"]]&order_by=creation%20desc&limit_page_length=2500',
          );
          final commentRes = await _sendInstitutionsHttp('GET', commentUrl, timeout: const Duration(seconds: 6));
          if (commentRes.statusCode == 200) {
            final cBody = jsonDecode(commentRes.body);
            if (cBody is Map && cBody['data'] is List) {
              comments = cBody['data'] as List<dynamic>;
            }
          } else {
            final rpcCommentUrl = Uri.parse(
              '$baseUrl/api/method/frappe.client.get_list?doctype=Comment&fields=["name","reference_name","content","comment_by","owner","creation"]&filters=[["reference_doctype","=","Institution"]]&order_by=creation%20desc&limit_page_length=2500',
            );
            final rpcCommentRes = await _sendInstitutionsHttp('GET', rpcCommentUrl, timeout: const Duration(seconds: 6));
            if (rpcCommentRes.statusCode == 200) {
              final rpcBody = jsonDecode(rpcCommentRes.body);
              if (rpcBody is Map) {
                final dynamic msg = rpcBody['message'] ?? rpcBody['data'];
                if (msg is List) comments = msg;
              }
            }
          }

          if (comments.isNotEmpty) {
            final Map<String, List<Map<String, dynamic>>> commentsByInst = {};
            for (final c in comments) {
              if (c is Map) {
                final ref = (c['reference_name'] ?? '').toString();
                if (ref.isNotEmpty) {
                  commentsByInst.putIfAbsent(ref, () => []).add(Map<String, dynamic>.from(c));
                }
              }
            }
            const liveAuthoritativeFields = {
              'institution_name',
              'institution_type',
              'service_capability',
              'ownership',
            };
            final metaReg = RegExp(r'<!--PIMS_META:(\{.*?\})-->', dotAll: true);
            for (final instMap in dataList) {
              final instId = (instMap['name'] ?? '').toString();
              final instComments = commentsByInst[instId];
              if (instComments != null && instComments.isNotEmpty) {
                // Sort chronologically ascending so that the newest review/rejection takes final precedence
                instComments.sort((a, b) => (a['creation'] ?? '').toString().compareTo((b['creation'] ?? '').toString()));
                final List<Map<String, dynamic>> trail = [];
                for (final c in instComments) {
                  final rawContent = (c['content'] ?? '').toString();
                  final match = metaReg.firstMatch(rawContent);
                  if (match != null) {
                    try {
                      final metaObj = jsonDecode(match.group(1)!) as Map<String, dynamic>;
                      metaObj.forEach((mk, mv) {
                        if (mv != null &&
                            (mv.toString().isNotEmpty ||
                                {'is_proposal', 'is_medrep_submission', 'docstatus', 'is_certified'}.contains(mk)) &&
                            !{'action', 'user', 'role', 'timestamp', 'details'}.contains(mk)) {
                          // Never overwrite authoritative live ERPNext classification fields with historical comment snapshots
                          if (liveAuthoritativeFields.contains(mk) &&
                              (instMap[mk] ?? '').toString().trim().isNotEmpty) {
                            return;
                          }
                          instMap[mk] = mv;
                        }
                      });
                      // Preserve historical user-submitted marker even after SFE approval sets is_proposal: 0
                      if (metaObj['is_proposal'] == 1 ||
                          metaObj['is_proposal'] == true ||
                          metaObj['is_proposal'] == '1' ||
                          metaObj['is_medrep_submission'] == 1 ||
                          metaObj['is_medrep_submission'] == true ||
                          metaObj['is_medrep_submission'] == '1' ||
                          metaObj['was_user_submitted'] == 1 ||
                          metaObj['was_user_submitted'] == true) {
                        instMap['was_user_submitted'] = 1;
                      }
                      final metaWf = metaObj['workflow_state']?.toString() ?? '';
                      if (metaWf.isNotEmpty) {
                        instMap['workflow_state'] = metaWf;
                        if ({'Approved', 'Pending Approval', 'Pending DSM Approval', 'Draft'}.contains(metaWf)) {
                          instMap['rejection_reason'] = '';
                        }
                      }
                      if (metaObj['rejection_reason'] != null && metaObj['rejection_reason'].toString().isNotEmpty) {
                        instMap['rejection_reason'] = metaObj['rejection_reason'];
                      }
                      trail.add({
                        'timestamp': (metaObj['timestamp'] ?? c['creation'] ?? '').toString(),
                        'user': (metaObj['user'] ?? c['comment_by'] ?? c['owner'] ?? 'SFE Specialist').toString(),
                        'role': (metaObj['role'] ?? 'SFE Specialist').toString(),
                        'action': (metaObj['action'] ?? 'Updated').toString(),
                        'details': (metaObj['details'] ?? rawContent.replaceAll(metaReg, '').replaceAll(RegExp(r'<[^>]*>'), '').trim()).toString(),
                      });
                    } catch (_) {}
                  } else {
                    final cleanTxt = rawContent.replaceAll(RegExp(r'<[^>]*>'), '').trim();
                    if (cleanTxt.isNotEmpty) {
                      if (cleanTxt.toLowerCase().contains('certified by medrep')) {
                        instMap['is_certified'] = 1;
                        instMap['certification_note'] = cleanTxt;
                      }
                      if (cleanTxt.toLowerCase().contains('reject')) {
                        instMap['workflow_state'] = 'Rejected';
                        if (instMap['rejection_reason'] == null || instMap['rejection_reason'].toString().isEmpty) {
                          instMap['rejection_reason'] = cleanTxt;
                        }
                      }
                      trail.add({
                        'timestamp': (c['creation'] ?? '').toString(),
                        'user': (c['comment_by'] ?? c['owner'] ?? 'User').toString(),
                        'role': 'User',
                        'action': 'Comment',
                        'details': cleanTxt,
                      });
                    }
                  }
                }
                if (trail.isNotEmpty) {
                  instMap['audit_trail'] = trail;
                }
              }
            }
          }
        } catch (_) {}

        final rawList = dataList.map((json) => Institution.fromJson(json)).toList();
        LocationResolver.registerInstitutions(rawList);
        final list = InstitutionFilter.applyVariantScope(rawList);
        await _writeToCache(
          instCacheFile,
          jsonEncode(isDental ? list.map((e) => e.toJson()).toList() : dataList),
        );
        // Keep any unsynced offline-proposed institutions visible at top until sync completes
        if (_pendingOfflineInstitutions.isNotEmpty) {
          final existingNames = list.map((e) => e.name.toLowerCase()).toSet();
          final pendingToInsert = InstitutionFilter.applyVariantScope(_pendingOfflineInstitutions);
          for (final offInst in pendingToInsert.reversed) {
            if (!existingNames.contains(offInst.name.toLowerCase())) {
              list.insert(0, offInst);
            }
          }
        }
        _cachedInstitutions = list;
        _institutionsRevision++;
        _markCacheFresh(cacheKey);
        _reconcileInstitutionStateAcrossCaches(list);
        NotificationService.checkAndNotifyPendingRejections(list, userEmail: loggedInEmail);
        notifyListeners();
        return list;
      } else {
        throw Exception('Server returned ${lastStatusCode ?? 'error'}');
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Fetch institutions API error, loading local cached fallback: $e');
      if (!_isOffline && _institutionsLoadedFromServer && _cachedInstitutions.isNotEmpty) {
        return InstitutionFilter.applyVariantScope(_cachedInstitutions);
      }
      _institutionsLoadedFromServer = false;
      final cache = await _readFromCache(instCacheFile) ??
          (isDental ? await _readFromCache('dental_institutions_cache.json') : null) ??
          (isDental ? await _readFromCache('institutions_cache.json') : null);
      if (cache != null) {
        try {
          final List<dynamic> dataList = jsonDecode(cache);
          final rawList = dataList.map((json) => Institution.fromJson(json)).toList();
          LocationResolver.registerInstitutions(rawList);
          final list = InstitutionFilter.applyVariantScope(rawList);
          if (list.isNotEmpty || isDental) {
            _cachedInstitutions = list;
            _institutionsRevision++;
            NotificationService.checkAndNotifyPendingRejections(list, userEmail: loggedInEmail);
            return list;
          }
        } catch (_) {}
      }
      if (!_isOffline && _cachedInstitutions.isNotEmpty) {
        return InstitutionFilter.applyVariantScope(_cachedInstitutions);
      }
      try {
        final String localData = (await rootBundle.loadString('assets/institutions.json')).replaceFirst('\uFEFF', '');
        final List<dynamic> dataList = jsonDecode(localData);
        final rawList = dataList.map((json) => Institution.fromJson(json)).toList();
        LocationResolver.registerInstitutions(rawList);
        final list = InstitutionFilter.applyVariantScope(rawList);
        _cachedInstitutions = list;
        _institutionsRevision++;
        NotificationService.checkAndNotifyPendingRejections(list, userEmail: loggedInEmail);
        return list;
      } catch (err) {
        AppLogger.d('ApiService', 'Failed to load local fallback institutions: $err');
        rethrow;
      }
    }
  }


  /// Reconciles SFE Web App institution approvals, normalizations, and rejections across local mobile caches
  void _reconcileInstitutionStateAcrossCaches(List<Institution> institutions) {
    if (institutions.isEmpty) return;
    final Map<String, Institution> byIdOrName = {};
    for (final inst in institutions) {
      if (inst.name.isNotEmpty) byIdOrName[inst.name.toLowerCase()] = inst;
      if (inst.institutionName.isNotEmpty) byIdOrName[inst.institutionName.toLowerCase()] = inst;
    }

    for (int i = 0; i < _cachedHcpAccounts.length; i++) {
      final acc = _cachedHcpAccounts[i];
      String wpKey = (acc.workplaceId ?? '').trim().toLowerCase();
      if (wpKey.isEmpty && acc.workplaces.isNotEmpty) {
        final prefWp = acc.workplaces.firstWhere(
          (w) => w.preferred || w.isPrimary,
          orElse: () => acc.workplaces.first,
        );
        wpKey = prefWp.hcpWorkplace.trim().toLowerCase();
      }
      final matched = wpKey.isNotEmpty ? byIdOrName[wpKey] : null;
      if (matched != null) {
        if (matched.isApproved && !matched.isRejected) {
          _cachedHcpAccounts[i] = acc.copyWith(
            workplaceId: matched.institutionName.isNotEmpty ? matched.institutionName : acc.workplaceId,
            workplaceApprovalNote: '',
            rejectedInstitutionTag: null,
            rejectionReason: null,
          );
        } else if (matched.isRejected) {
          final tag = matched.rejectionDisplayLabel;
          _cachedHcpAccounts[i] = acc.copyWith(
            workplaceApprovalNote: tag,
            rejectedInstitutionTag: tag,
            rejectionReason: matched.rejectionReason,
          );
        } else {
          _cachedHcpAccounts[i] = acc.copyWith(
            workplaceApprovalNote: matched.approvalStatusNote,
            rejectedInstitutionTag: null,
            rejectionReason: null,
          );
        }
      }
    }

    for (int i = 0; i < _cachedDoctors.length; i++) {
      final doc = _cachedDoctors[i];
      String wpKey = (doc.institution ?? '').trim().toLowerCase();
      if (wpKey.isEmpty && doc.workplaces.isNotEmpty) {
        final prefWp = doc.workplaces.firstWhere(
          (w) => w.isPrimary,
          orElse: () => doc.workplaces.first,
        );
        wpKey = prefWp.workplace.trim().toLowerCase();
      }
      final matched = wpKey.isNotEmpty ? byIdOrName[wpKey] : null;
      if (matched != null) {
        if (matched.isApproved && !matched.isRejected) {
          _cachedDoctors[i] = doc.copyWith(
            institution: matched.institutionName.isNotEmpty ? matched.institutionName : doc.institution,
            workplaceApprovalNote: '',
            rejectedInstitutionTag: null,
            rejectionReason: null,
          );
        } else if (matched.isRejected) {
          final tag = matched.rejectionDisplayLabel;
          _cachedDoctors[i] = doc.copyWith(
            workplaceApprovalNote: tag,
            rejectedInstitutionTag: tag,
            rejectionReason: matched.rejectionReason,
          );
        } else {
          _cachedDoctors[i] = doc.copyWith(
            workplaceApprovalNote: matched.approvalStatusNote,
            rejectedInstitutionTag: null,
            rejectionReason: null,
          );
        }
      }
    }

    // Bi-directional sync: Back-propagate rejections from linked HCP Accounts & Submissions if comments had sync delay
    for (final acc in _cachedHcpAccounts) {
      final isAccRejected = (acc.rejectedInstitutionTag != null && acc.rejectedInstitutionTag!.trim().isNotEmpty) ||
          (acc.rejectionReason != null && acc.rejectionReason!.trim().isNotEmpty) ||
          (acc.workplaceApprovalNote != null && acc.workplaceApprovalNote!.toUpperCase().contains('REJECTED'));
      if (isAccRejected) {
        final wpKey = (acc.workplaceId ?? '').trim().toLowerCase();
        final reason = acc.rejectionReason ?? acc.rejectedInstitutionTag ?? 'Rejected by SFE';
        for (int i = 0; i < institutions.length; i++) {
          final inst = institutions[i];
          if ((inst.name.toLowerCase() == wpKey || inst.institutionName.toLowerCase() == wpKey) && !inst.isApproved) {
            institutions[i] = inst.copyWith(
              workflowState: 'Rejected',
              rejectionReason: (inst.rejectionReason != null && inst.rejectionReason!.isNotEmpty) ? inst.rejectionReason : reason,
            );
          }
        }
      }
    }

    for (final sub in _cachedSubmissions) {
      final isSubRejected = (sub.rejectionRemarks != null && sub.rejectionRemarks!.trim().isNotEmpty) ||
          (sub.workflowState != null && sub.workflowState!.toLowerCase().contains('reject'));
      if (isSubRejected) {
        final reason = sub.rejectionRemarks ?? 'Rejected by SFE';
        for (final wp in sub.workplaces) {
          final wpKey = (wp.hcpWorkplace ?? wp.workplaceName ?? '').trim().toLowerCase();
          if (wpKey.isEmpty) continue;
          for (int i = 0; i < institutions.length; i++) {
            final inst = institutions[i];
            if ((inst.name.toLowerCase() == wpKey || inst.institutionName.toLowerCase() == wpKey) && !inst.isApproved) {
              institutions[i] = inst.copyWith(
                workflowState: 'Rejected',
                rejectionReason: (inst.rejectionReason != null && inst.rejectionReason!.isNotEmpty) ? inst.rejectionReason : reason,
              );
            }
          }
        }
      }
    }
  }

  /// List of actual active masterlist institutions for doctor profiling.
  /// Strictly excludes rejected institutions and unapproved pending proposals.
  List<Institution> get actualInstitutions {
    return _cachedInstitutions.where((i) => i.isApprovedForProfiling).toList();
  }

  /// List of institutions submitted strictly by the currently logged-in user
  List<Institution> get mySubmittedInstitutions {
    final email = (loggedInEmail ?? '').trim().toLowerCase();
    if (email.isEmpty) return const [];
    return _cachedInstitutions
        .where((i) => NotificationService.isInstitutionOwnedByUser(i, email))
        .toList();
  }

  String _defaultFallbackInstitutionId() {
    for (final inst in _cachedInstitutions) {
      if (inst.isApprovedForProfiling && inst.name.isNotEmpty) {
        return inst.name;
      }
    }
    if (_cachedInstitutions.isNotEmpty && _cachedInstitutions.first.name.isNotEmpty) {
      return _cachedInstitutions.first.name;
    }
    return 'INST-00001';
  }

  /// Queries live ERPNext by exact or fuzzy institution name so stale offline IDs (e.g. INST-00001)
  /// always resolve to valid Staging/Production Institution Link docnames.
  Future<String?> _lookupLiveInstitutionId(String query, {bool forceServer = false}) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty || _isOffline) return null;

    // 1. Check already loaded live institutions ONLY when verified loaded from server (never static 200 asset list)
    if (!forceServer && _institutionsLoadedFromServer && _cachedInstitutions.length > 200) {
      for (final inst in _cachedInstitutions) {
        if (!inst.isRejected &&
            (inst.institutionName.toLowerCase() == cleanQuery.toLowerCase() ||
                inst.name.toLowerCase() == cleanQuery.toLowerCase())) {
          return inst.name;
        }
      }
    }

    // 2. Direct RPC get_list query by institution_name
    try {
      final rpcUrl = Uri.parse(
        '$baseUrl/api/method/frappe.client.get_list?doctype=Institution&fields=["name","institution_name"]&filters=${Uri.encodeComponent(jsonEncode([['institution_name', 'like', '%$cleanQuery%']]))}&limit_page_length=10',
      );
      final res = await http.get(rpcUrl, headers: _headers).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        final list = (body['message'] is List) ? body['message'] as List : (body['data'] is List ? body['data'] as List : const []);
        for (final item in list) {
          if (item is Map) {
            final nm = (item['name'] ?? '').toString().trim();
            final title = (item['institution_name'] ?? '').toString().trim();
            if (nm.isNotEmpty && title.toLowerCase() == cleanQuery.toLowerCase()) {
              return nm;
            }
          }
        }
        if (list.isNotEmpty && list.first is Map && (list.first['name'] ?? '').toString().trim().isNotEmpty) {
          return (list.first['name'] ?? '').toString().trim();
        }
      }
    } catch (_) {}

    // 3. Link search fallback (works even on restricted Sales User permissions; GET + CSRF-safe POST)
    try {
      var slRes = await http
          .get(
            Uri.parse('$baseUrl/api/method/frappe.desk.search.search_link?doctype=Institution&txt=${Uri.encodeComponent(cleanQuery)}&page_length=10'),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 10));
      if (slRes.statusCode != 200) {
        await ensureCsrfToken();
        final slPayload = jsonEncode({
          'doctype': 'Institution',
          'txt': cleanQuery,
          'page_length': 10,
        });
        slRes = await http
            .post(
              Uri.parse('$baseUrl/api/method/frappe.desk.search.search_link'),
              headers: _headers,
              body: slPayload,
            )
            .timeout(const Duration(seconds: 10));
        if (slRes.statusCode == 400 && slRes.body.contains('CSRFTokenError')) {
          _csrfToken = null;
          await ensureCsrfToken();
          slRes = await http
              .post(
                Uri.parse('$baseUrl/api/method/frappe.desk.search.search_link'),
                headers: _headers,
                body: slPayload,
              )
              .timeout(const Duration(seconds: 10));
        }
      }
      if (slRes.statusCode == 200) {
        final slBody = jsonDecode(slRes.body);
        final rawResults = (slBody is Map) ? (slBody['results'] ?? slBody['message']) : null;
        if (rawResults is List) {
          for (final item in rawResults) {
            if (item is Map) {
              final id = (item['value'] ?? '').toString().trim();
              final humanLabel = LocationResolver.extractSearchLinkInstitutionName(
                item,
                fallbackId: id,
              ).toLowerCase();
              final desc = (item['description'] ?? '').toString().toLowerCase();
              if (id.isNotEmpty &&
                  (humanLabel.contains(cleanQuery.toLowerCase()) ||
                      desc.contains(cleanQuery.toLowerCase()))) {
                return id;
              }
            }
          }
          if (rawResults.isNotEmpty && rawResults.first is Map) {
            final id = (rawResults.first['value'] ?? '').toString().trim();
            if (id.isNotEmpty) return id;
          }
        }
      }
    } catch (_) {}

    return null;
  }

  int get myPendingInstitutionCount => mySubmittedInstitutions.where((i) => i.isPendingApproval).length;
  int get myRejectedInstitutionCount => mySubmittedInstitutions.where((i) => i.isRejected).length;
  int get myApprovedInstitutionCount => mySubmittedInstitutions.where((i) => i.isApproved).length;
  int get pendingInstitutionApprovalsCount => actualInstitutions.where((i) => i.isPendingApproval).length;

  /// Searches ALL Institution records across ERPNext (unfiltered by `institution_type` or
  /// Dental variant scope) so `ProposeInstitutionDialog` detects existing Hospitals, Clinics,
  /// Dental Clinics, Approved, Pending Approval, and Draft records regardless of capitalization
  /// or suffix omissions (`"Maravilla Dental"` vs `"Maravilla Dental Clinic"`).
  /// Never mutates Dental-filtered `_cachedInstitutions`.
  Future<List<Institution>> searchAllInstitutionsForDuplicateCheck(String query) async {
    final cleanQ = query.trim();
    if (cleanQ.length < 2) return const [];
    if (_isOffline) return _cachedInstitutions;

    // Prioritize distinctive non-location tokens (e.g., "Maravilla", "Cruz") instead of generic
    // words ("dental", "clinic") so ERPNext's 100-row cap never hides real duplicates.
    final nonLocTokens = InstitutionNameValidator.extractNonLocationCoreTokens(cleanQ)
        .where((t) => t.length >= 3)
        .toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    final distinctiveTokens = LocationResolver.extractDistinctiveInstitutionTokens(cleanQ)
        .where((t) => t.length >= 3)
        .toList()
      ..sort((a, b) => b.length.compareTo(a.length));

    final prioritizedTokens = <String>[
      ...nonLocTokens,
      for (final t in distinctiveTokens)
        if (!nonLocTokens.contains(t)) t,
    ];
    if (prioritizedTokens.isEmpty) {
      final fallbackTokens = LocationResolver.normalizeInstitutionKey(cleanQ)
          .split(' ')
          .where((t) => t.length >= 3)
          .toList()
        ..sort((a, b) => b.length.compareTo(a.length));
      prioritizedTokens.addAll(fallbackTokens);
    }

    final searchTerms = <String>{
      cleanQ,
      ...prioritizedTokens.take(2),
    };

    final Map<String, Institution> resultsById = {};
    void collectMaps(Iterable<dynamic> rows) {
      for (final item in rows) {
        if (item is Map) {
          final inst = Institution.fromJson(Map<String, dynamic>.from(item));
          if (inst.name.isNotEmpty || inst.institutionName.isNotEmpty) {
            final key = inst.name.isNotEmpty ? inst.name : inst.institutionName;
            resultsById.putIfAbsent(key, () => inst);
          }
        }
      }
    }

    const fieldsJson =
        '["name","institution_name","institution_type","service_capability","ownership","region_name","province_name","city_municipality","barangay_name","street_address","workflow_state","docstatus"]';

    Future<void> queryTerm(String term) async {
      final likePattern = '%$term%';
      final encodedFilters = Uri.encodeQueryComponent(
        jsonEncode([
          ['institution_name', 'like', likePattern],
        ]),
      );
      bool gotServerResponse = false;

      // Tier 1: Direct REST resource list (unfiltered across all institution_types & workflow states)
      try {
        final url = Uri.parse(
          '$baseUrl/api/resource/Institution?fields=${Uri.encodeQueryComponent(fieldsJson)}&filters=$encodedFilters&limit_page_length=100',
        );
        final resp = await http.get(url, headers: _headers).timeout(const Duration(seconds: 15));
        if (resp.statusCode == 200) {
          final body = jsonDecode(resp.body);
          if (body is Map && body['data'] is List) {
            collectMaps(body['data'] as List);
            gotServerResponse = true;
          }
        }
      } catch (e) {
        AppLogger.d('ApiService', 'Duplicate check REST tier notice: $e');
      }

      // Tier 2: Whitelisted frappe.client.get_list
      if (!gotServerResponse) {
        try {
          final rpcUrl = Uri.parse(
            '$baseUrl/api/method/frappe.client.get_list?doctype=Institution&fields=${Uri.encodeQueryComponent(fieldsJson)}&filters=$encodedFilters&limit_page_length=100',
          );
          final resp = await http.get(rpcUrl, headers: _headers).timeout(const Duration(seconds: 15));
          if (resp.statusCode == 200) {
            final body = jsonDecode(resp.body);
            final list = body is Map
                ? (body['message'] is List ? body['message'] as List : (body['data'] is List ? body['data'] as List : null))
                : null;
            if (list != null) {
              collectMaps(list);
              gotServerResponse = true;
            }
          }
        } catch (e) {
          AppLogger.d('ApiService', 'Duplicate check client.get_list tier notice: $e');
        }
      }

      // Tier 3: frappe.desk.reportview.get (MedRep / Sales User safe)
      if (!gotServerResponse) {
        try {
          final rvResp = await http
              .post(
                Uri.parse('$baseUrl/api/method/frappe.desk.reportview.get'),
                headers: _headers,
                body: jsonEncode({
                  'doctype': 'Institution',
                  'fields': [
                    '`tabInstitution`.`name`',
                    '`tabInstitution`.`institution_name`',
                    '`tabInstitution`.`institution_type`',
                    '`tabInstitution`.`service_capability`',
                    '`tabInstitution`.`ownership`',
                    '`tabInstitution`.`region_name`',
                    '`tabInstitution`.`province_name`',
                    '`tabInstitution`.`city_municipality`',
                    '`tabInstitution`.`barangay_name`',
                    '`tabInstitution`.`street_address`',
                    '`tabInstitution`.`workflow_state`',
                    '`tabInstitution`.`docstatus`',
                  ],
                  'filters': [
                    ['Institution', 'institution_name', 'like', likePattern],
                  ],
                  'page_length': 100,
                }),
              )
              .timeout(const Duration(seconds: 15));
          if (rvResp.statusCode == 200) {
            final body = jsonDecode(rvResp.body);
            final msg = body is Map ? body['message'] : null;
            if (msg is Map && msg['keys'] is List && msg['values'] is List) {
              final keys = (msg['keys'] as List).map((k) => k.toString()).toList();
              final values = msg['values'] as List;
              final rows = <Map<String, dynamic>>[];
              for (final row in values) {
                if (row is List) {
                  final map = <String, dynamic>{};
                  for (var idx = 0; idx < keys.length && idx < row.length; idx++) {
                    map[keys[idx]] = row[idx];
                  }
                  rows.add(map);
                }
              }
              collectMaps(rows);
              gotServerResponse = true;
            }
          }
        } catch (e) {
          AppLogger.d('ApiService', 'Duplicate check reportview tier notice: $e');
        }
      }

      // Tier 4: frappe.desk.search.search_link fallback
      if (!gotServerResponse) {
        try {
          final slResp = await http
              .post(
                Uri.parse('$baseUrl/api/method/frappe.desk.search.search_link'),
                headers: _headers,
                body: jsonEncode({
                  'doctype': 'Institution',
                  'txt': term,
                  'page_length': 50,
                }),
              )
              .timeout(const Duration(seconds: 15));
          if (slResp.statusCode == 200) {
            final body = jsonDecode(slResp.body);
            final list = body is Map
                ? (body['message'] is List ? body['message'] as List : (body['results'] is List ? body['results'] as List : null))
                : null;
            if (list != null) {
              for (final item in list) {
                if (item is Map) {
                  final id = (item['value'] ?? '').toString().trim();
                  final label = LocationResolver.extractSearchLinkInstitutionName(
                    item,
                    fallbackId: id,
                  );
                  if (id.isNotEmpty) {
                    resultsById.putIfAbsent(
                      id,
                      () => Institution(
                        name: id,
                        institutionName: label.isNotEmpty ? label : id,
                        workflowState: 'Approved',
                      ),
                    );
                  }
                }
              }
            }
          }
        } catch (e) {
          AppLogger.d('ApiService', 'Duplicate check search_link tier notice: $e');
        }
      }
    }

    await Future.wait(searchTerms.map(queryTerm));

    if (resultsById.isNotEmpty) {
      LocationResolver.registerInstitutionNamesAdditive(resultsById.values);
    }
    return resultsById.values.toList();
  }

  /// Authoritative pre-submission duplicate check across local cache AND live ERPNext
  /// (all `institution_type` values, all non-rejected workflow states, case/punctuation/suffix-insensitive).
  Future<Institution?> findServerDuplicateInstitution(
    String workplaceName, {
    String? city,
    String? province,
  }) async {
    final cleanWp = workplaceName.trim();
    if (cleanWp.isEmpty) return null;

    final localDup = LocationResolver.findExactDuplicateInstitution(
      cleanWp,
      _cachedInstitutions,
      includePending: true,
      city: city,
      province: province,
    );
    if (localDup != null) return localDup;

    if (_isOffline) return null;

    final serverCandidates = await searchAllInstitutionsForDuplicateCheck(cleanWp);
    return LocationResolver.findExactDuplicateInstitution(
      cleanWp,
      serverCandidates,
      includePending: true,
      city: city,
      province: province,
    );
  }

  /// Submit a newly added Institution request with Workplace, Region, Province, City
  Future<Institution> createInstitutionRequest({
    required String workplaceName,
    String? region,
    required String city,
    required String province,
    String? barangay,
    String? ownership,
    String? institutionType,
    String? serviceCapability,
    bool requiresDsmApproval = false,
    String? linkedDoctorName,
    String? streetAddress,
    bool isCertified = false,
    String? certificationNote,
    bool reuseExistingOnDuplicate = false,
  }) async {
    final cleanWp = InstitutionNameValidator.applyAutoSpacing(
      workplaceName,
      preserveTrailingSpace: false,
    ).trim();
    // Enforce Dental App classification lock (Clinic + Dental Clinic; Ownership editable)
    final effectiveInstitutionType = AppConfig.isDentalApp ? 'Clinic' : institutionType;
    final effectiveServiceCapability = AppConfig.isDentalApp ? 'Dental Clinic' : serviceCapability;

    // 1. Server-wide case/suffix-insensitive duplicate guard BEFORE creating any new Institution record
    final existingDuplicate = await findServerDuplicateInstitution(
      cleanWp,
      city: city,
      province: province,
    );
    if (existingDuplicate != null) {
      if (reuseExistingOnDuplicate) {
        AppLogger.i(
          'ApiService',
          'Reusing existing ERPNext Institution "${existingDuplicate.institutionName}" (${existingDuplicate.name}) during offline sync replay.',
        );
        return existingDuplicate;
      }
      throw DuplicateInstitutionException(existingDuplicate);
    }

    // 2. Enforce institution naming standards (no ALL CAPS, no location-only, require "Dental Clinic" for Dental)
    if (!reuseExistingOnDuplicate) {
      final nameCheck = InstitutionNameValidator.validate(
        cleanWp,
        requireDentalClinic: effectiveServiceCapability == 'Dental Clinic',
        selectedRegion: region,
        selectedProvince: province,
        selectedCity: city,
        selectedBarangay: barangay,
      );
      if (!nameCheck.isValid) {
        throw Exception(nameCheck.errorMessage ?? 'Invalid institution name.');
      }
    }
    final resolvedCity = LocationResolver.resolveCityName(city);
    final resolvedProv = LocationResolver.resolveProvinceName(province);
    final cityId = LocationResolver.resolveCityId(city, null, province);
    final provId = LocationResolver.resolveProvinceId(province);
    final brgyId = (barangay != null && barangay.trim().isNotEmpty)
        ? LocationResolver.resolveBarangayId(barangay, cityFilter: cityId.isNotEmpty ? cityId : city, provinceFilter: province)
        : '';
    final resolvedBrgy = brgyId.isNotEmpty
        ? LocationResolver.resolveBarangayName(brgyId)
        : (barangay?.trim() ?? '');

    // Resolve Region: explicit selection, or auto-derived from province
    String regId = LocationResolver.resolveRegionId(region);
    if (regId.isEmpty || !RegExp(r'^\d{9,10}[A-Za-z]?$').hasMatch(regId)) {
      final autoReg = LocationResolver.resolveRegionFromProvince(province);
      if (autoReg.isNotEmpty) {
        regId = LocationResolver.resolveRegionId(autoReg);
      }
    }
    final resolvedReg = LocationResolver.resolveRegionName(regId.isNotEmpty ? regId : region);
    final now = DateTime.now();
    final note = isCertified
        ? (certificationNote ?? 'Certified by MedRep: Institution is accurate and active for coverage')
        : null;

    final submittedByLabel = loggedInFullName ?? loggedInEmail ?? 'MedRep';
    final scopedProgram = (selectedProgram.trim().isNotEmpty && selectedProgram.trim().toLowerCase() != 'all')
        ? selectedProgram.trim()
        : null;
    final assignedTerrs = getAssignedTerritoryCodesForCurrentUser();
    final scopedTerritory = assignedTerrs.isNotEmpty ? assignedTerrs.first : null;

    Future<Institution> enqueueOfflineInstitution() async {
      final localId = 'OFFLINE-INST-${now.millisecondsSinceEpoch}';
      final localInst = Institution(
        name: localId,
        institutionName: cleanWp,
        regionName: resolvedReg.isNotEmpty ? resolvedReg : region,
        provinceName: resolvedProv.isNotEmpty ? resolvedProv : province,
        cityMunicipality: resolvedCity.isNotEmpty ? resolvedCity : city,
        barangayName: resolvedBrgy.isNotEmpty ? resolvedBrgy : barangay,
        streetAddress: streetAddress,
        rawRegionName: regId.isNotEmpty ? regId : region,
        rawProvinceName: provId.isNotEmpty ? provId : province,
        rawCityMunicipality: cityId.isNotEmpty ? cityId : city,
        workflowState: 'Pending Approval',
        isCustom: true,
        owner: loggedInEmail,
        docstatus: 0,
        ownership: ownership,
        institutionType: effectiveInstitutionType,
        serviceCapability: effectiveServiceCapability,
        resubmissionCount: 0,
        lastSubmittedAt: now,
        requiresDsmApproval: requiresDsmApproval,
        linkedDoctorName: linkedDoctorName,
        isCertified: isCertified,
        certificationNote: note,
        submittedBy: submittedByLabel,
        submittedByEmail: loggedInEmail,
        program: scopedProgram,
        territory: scopedTerritory,
        wasUserSubmitted: true,
      );
      final queueItem = OfflineQueueItem(
        localId: localId,
        ownerUser: _effectiveOfflineOwner.isNotEmpty ? _effectiveOfflineOwner : 'medrep',
        actionType: OfflineActionType.createInstitution,
        priority: OfflineActionType.priorityFor(OfflineActionType.createInstitution),
        payload: {
          'workplaceName': cleanWp,
          'region': region,
          'city': city,
          'province': province,
          if (barangay != null && barangay.trim().isNotEmpty) 'barangay': barangay.trim(),
          'streetAddress': streetAddress,
          'ownership': ownership,
          'institutionType': effectiveInstitutionType,
          'serviceCapability': effectiveServiceCapability,
          'requiresDsmApproval': requiresDsmApproval,
          'linkedDoctorName': linkedDoctorName,
          'isCertified': isCertified,
          'certificationNote': note,
          'submittedBy': submittedByLabel,
          'program': scopedProgram,
          'territory': scopedTerritory,
          'preview_institution': localInst.toJson(),
        },
        createdAt: now.toIso8601String(),
        updatedAt: now.toIso8601String(),
      );
      await _offlineStore.enqueue(queueItem);
      _cachedInstitutions.removeWhere((i) => i.name == localInst.name);
      _cachedInstitutions.insert(0, localInst);
      _institutionsRevision++;
      LocationResolver.registerInstitutions(_cachedInstitutions);
      _recordSyncEvent(
        title: 'Institution Queued Offline',
        subtitle: '$cleanWp saved locally — will sync automatically when online',
        type: 'queued',
      );
      await refreshPendingOfflineQueueState();
      return localInst;
    }

    if (_isOffline) {
      return enqueueOfflineInstitution();
    }

    await ensureCsrfToken();

    // In ERPNext, region_name, province_name, city_municipality, and barangay_name link to PSGC Location
    final bool validRegId = regId.isNotEmpty && RegExp(r'^\d{9,10}[A-Za-z]?$').hasMatch(regId);
    final bool validCityId = cityId.isNotEmpty && RegExp(r'^\d{9,10}[A-Za-z]?$').hasMatch(cityId);
    final bool validProvId = provId.isNotEmpty && RegExp(r'^\d{9,10}[A-Za-z]?$').hasMatch(provId);
    final bool validBrgyId = brgyId.isNotEmpty && RegExp(r'^\d{9,10}[A-Za-z]?$').hasMatch(brgyId);

    final payload = <String, dynamic>{
      'institution_name': cleanWp,
      if (validRegId) 'region_name': regId,
      if (validCityId) 'city_municipality': cityId,
      if (validProvId) 'province_name': provId,
      if (validBrgyId) 'barangay_name': brgyId,
      if (streetAddress != null && streetAddress.trim().isNotEmpty) 'street_address': streetAddress.trim(),
      if (ownership != null) 'ownership': ownership,
      if (effectiveInstitutionType != null) 'institution_type': effectiveInstitutionType,
      if (effectiveServiceCapability != null) 'service_capability': effectiveServiceCapability,
      'requires_dsm_approval': requiresDsmApproval ? 1 : 0,
      if (linkedDoctorName != null) 'linked_doctor_name': linkedDoctorName,
      'last_submitted_at': now.toIso8601String(),
      if (isCertified) 'is_certified': 1,
      if (note != null) 'certification_note': note,
      if (note != null) 'remarks': note,
      if (note != null) 'custom_remarks': note,
    };

    final url = Uri.parse('$baseUrl/api/resource/Institution');
    http.Response res;
    try {
      res = await http
          .post(
            url,
            headers: _headers,
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 15));

      // If LinkValidationError occurs, retry inserting with clean institution_name
      if ((res.statusCode != 200 && res.statusCode != 201) &&
          (res.body.contains('LinkValidationError') || res.body.contains('Could not find') || res.body.contains('field not found'))) {
        res = await http
            .post(
              url,
              headers: _headers,
              body: jsonEncode({
                'institution_name': cleanWp,
                if (ownership != null) 'ownership': ownership,
                if (effectiveInstitutionType != null) 'institution_type': effectiveInstitutionType,
                if (effectiveServiceCapability != null) 'service_capability': effectiveServiceCapability,
              }),
            )
            .timeout(const Duration(seconds: 15));
      }
    } catch (e) {
      if (isConnectivityError(e)) {
        _isOffline = true;
        return enqueueOfflineInstitution();
      }
      rethrow;
    }

    if (res.statusCode == 200 || res.statusCode == 201) {
      final data = jsonDecode(res.body)['data'];
      final created = Institution.fromJson(data);
      final assignedId = created.name;

      // Apply workflow action 'Submit for Approval' to transition Draft -> Pending Approval
      try {
        final wfUrl = Uri.parse('$baseUrl/api/method/frappe.model.workflow.apply_workflow');
        final wfRes = await http.post(
          wfUrl,
          headers: _headers,
          body: jsonEncode({
            'doc': {
              'doctype': 'Institution',
              'name': assignedId,
            },
            'action': 'Submit for Approval',
          }),
        );
        if (wfRes.statusCode != 200) {
          AppLogger.d('ApiService', 'Submit for Approval workflow transition returned ${wfRes.statusCode}: ${wfRes.body}');
        }
      } catch (wfErr) {
        AppLogger.d('ApiService', 'Apply Submit for Approval workflow error: $wfErr');
      }

      // Always log a structured Frappe Comment with PIMS_META so the SFE Web Portal receives 100% of MedRep proposal metadata
      if (assignedId.isNotEmpty) {
        final submittedBy = loggedInFullName ?? loggedInEmail ?? 'MedRep';
        await _postInstitutionMetaComment(
          institutionId: assignedId,
          humanText: note ?? 'Proposed new institution for SFE approval.',
          meta: {
            'institution_name': cleanWp,
            'region_name': resolvedReg.isNotEmpty ? resolvedReg : (regId.isNotEmpty ? regId : region),
            'province_name': resolvedProv.isNotEmpty ? resolvedProv : (provId.isNotEmpty ? provId : province),
            'city_municipality': resolvedCity.isNotEmpty ? resolvedCity : (cityId.isNotEmpty ? cityId : city),
            if (streetAddress != null && streetAddress.trim().isNotEmpty) 'street_address': streetAddress.trim(),
            if (ownership != null) 'ownership': ownership,
            if (effectiveInstitutionType != null) 'institution_type': effectiveInstitutionType,
            if (effectiveServiceCapability != null) 'service_capability': effectiveServiceCapability,
            'workflow_state': 'Pending Approval',
            'docstatus': 0,
            'is_proposal': 1,
            'is_medrep_submission': 1,
            'was_user_submitted': 1,
            'requires_dsm_approval': requiresDsmApproval ? 1 : 0,
            if (linkedDoctorName != null) 'linked_doctor_name': linkedDoctorName,
            'is_certified': isCertified ? 1 : 0,
            if (note != null) 'certification_note': note,
            'resubmission_count': 0,
            'owner': loggedInEmail ?? 'MedRep',
            'submitted_by': submittedBy,
            if (loggedInEmail != null && loggedInEmail!.trim().isNotEmpty) 'submitted_by_email': loggedInEmail!.trim(),
            if (selectedProgram.trim().isNotEmpty && selectedProgram.trim().toLowerCase() != 'all') 'program': selectedProgram.trim(),
            if (getAssignedTerritoryCodesForCurrentUser().isNotEmpty) 'territory': getAssignedTerritoryCodesForCurrentUser().first,
            'submitted_at': now.toIso8601String(),
            'action': isCertified ? 'Initial Proposal (Certified)' : 'Initial Proposal',
            'user': submittedBy,
            'role': isManager ? 'DSM' : 'MedRep',
            'timestamp': now.toIso8601String(),
            'details': 'Proposed new ${effectiveInstitutionType ?? "Facility"} (${ownership ?? "Private"}) at $resolvedCity, $resolvedProv${note != null ? ". $note" : ""}',
          },
        );
      }
      if (isCertified && note != null && assignedId.isNotEmpty) {

        // Attempt direct field persistence on ERPNext DocType for Excel export
        try {
          final setValUrl = Uri.parse('$baseUrl/api/method/frappe.client.set_value');
          await http.post(
            setValUrl,
            headers: _headers,
            body: jsonEncode({
              'doctype': 'Institution',
              'name': assignedId,
              'fieldname': {
                'certification_note': note,
                'remarks': note,
                'is_certified': 1,
              },
            }),
          );
        } catch (_) {}
      }

      final initialAudit = [
        InstitutionAuditLogEntry(
          timestamp: now,
          user: loggedInFullName ?? loggedInEmail ?? 'MedRep',
          role: isManager ? 'DSM' : (isSfe ? 'SFE Specialist' : 'MedRep'),
          action: isCertified ? 'Initial Proposal (Certified)' : 'Initial Proposal',
          details: 'Proposed new $effectiveInstitutionType ($ownership) with capability: $effectiveServiceCapability at $resolvedCity, $resolvedProv${isCertified ? '. $note' : ''}',
          snapshot: {
            'institution_name': cleanWp,
            'ownership': ownership,
            'institution_type': effectiveInstitutionType,
            'service_capability': effectiveServiceCapability,
            'location': '$resolvedCity, $resolvedProv',
            if (isCertified) 'is_certified': 1,
            if (note != null) 'certification_note': note,
          },
        ),
      ];

      final newInst = Institution(
        name: assignedId.isNotEmpty ? assignedId : cleanWp,
        institutionName: cleanWp,
        regionName: resolvedReg.isNotEmpty ? resolvedReg : region,
        provinceName: resolvedProv.isNotEmpty ? resolvedProv : province,
        cityMunicipality: resolvedCity.isNotEmpty ? resolvedCity : city,
        rawRegionName: validRegId ? regId : region,
        rawProvinceName: validProvId ? provId : province,
        rawCityMunicipality: validCityId ? cityId : city,
        workflowState: 'Pending Approval',
        isCustom: true,
        owner: loggedInEmail,
        docstatus: 0,
        ownership: ownership,
        institutionType: effectiveInstitutionType,
        serviceCapability: effectiveServiceCapability,
        resubmissionCount: 0,
        lastSubmittedAt: now,
        requiresDsmApproval: requiresDsmApproval,
        linkedDoctorName: linkedDoctorName,
        isCertified: isCertified,
        certificationNote: note,
        auditTrail: initialAudit,
        submittedBy: submittedByLabel,
        submittedByEmail: loggedInEmail,
        program: scopedProgram,
        territory: scopedTerritory,
        wasUserSubmitted: true,
      );
      _cachedInstitutions.removeWhere((i) => i.name == newInst.name);
      _cachedInstitutions.insert(0, newInst);
      _institutionsRevision++;
      notifyListeners();

      // Trigger background refresh so server-assigned metadata is fully in sync
      fetchInstitutions().catchError((_) => <Institution>[]);

      return newInst;
    } else {
      throw Exception('Failed to create institution: HTTP ${res.statusCode} - ${res.body}');
    }
  }

  /// Resubmit an edited Institution after SFE rejection (Max 2 resubmissions, 1-min cooldown)
  Future<Institution> resubmitInstitutionRequest({
    required String name,
    required String workplaceName,
    String? region,
    required String city,
    required String province,
    String? ownership,
    String? institutionType,
    String? serviceCapability,
    bool requiresDsmApproval = false,
  }) async {
    final existingIdx = _cachedInstitutions.indexWhere((i) => i.name == name);
    final existing = existingIdx >= 0 ? _cachedInstitutions[existingIdx] : null;

    if (existing != null) {
      if (existing.isCooldownActive) {
        throw Exception(
          'Concurrency Lock Active: Please wait ${existing.cooldownRemainingSeconds}s before submitting to prevent concurrent edits.',
        );
      }
      if (existing.resubmissionCount >= 2) {
        throw Exception(
          'Maximum resubmissions reached (2 attempts). Please contact the SFE Specialist directly to resolve this facility.',
        );
      }
    }

    final newCount = (existing?.resubmissionCount ?? 0) + 1;
    final now = DateTime.now();

    final cleanWp = workplaceName.trim();
    final resolvedCity = LocationResolver.resolveCityName(city);
    final resolvedProv = LocationResolver.resolveProvinceName(province);
    final cityId = LocationResolver.resolveCityId(city);
    final provId = LocationResolver.resolveProvinceId(province);

    // Resolve Region: explicit selection, or auto-derived from province
    String regId = LocationResolver.resolveRegionId(region);
    if (regId.isEmpty || !RegExp(r'^\d{10}$').hasMatch(regId)) {
      final autoReg = LocationResolver.resolveRegionFromProvince(province);
      if (autoReg.isNotEmpty) {
        regId = LocationResolver.resolveRegionId(autoReg);
      }
    }
    final resolvedReg = LocationResolver.resolveRegionName(regId.isNotEmpty ? regId : region);

    await ensureCsrfToken();

    final bool validRegId = regId.isNotEmpty && RegExp(r'^\d{9,10}[A-Za-z]?$').hasMatch(regId);
    final bool validCityId = cityId.isNotEmpty && RegExp(r'^\d{9,10}[A-Za-z]?$').hasMatch(cityId);
    final bool validProvId = provId.isNotEmpty && RegExp(r'^\d{9,10}[A-Za-z]?$').hasMatch(provId);

    final payload = <String, dynamic>{
      'institution_name': cleanWp,
      if (validRegId) 'region_name': regId,
      if (validCityId) 'city_municipality': cityId,
      if (validProvId) 'province_name': provId,
      if (ownership != null) 'ownership': ownership,
      if (institutionType != null) 'institution_type': institutionType,
      if (serviceCapability != null) 'service_capability': serviceCapability,
      'rejection_reason': '',
      'is_resubmission': 1,
      'resubmission_count': newCount,
      'last_submitted_at': now.toIso8601String(),
    };

    bool queuedResubOffline = false;
    if (!_isOffline) {
      try {
        final url = Uri.parse('$baseUrl/api/resource/Institution/${Uri.encodeComponent(name)}');
        http.Response putRes = await http
            .put(
              url,
              headers: _headers,
              body: jsonEncode(payload),
            )
            .timeout(const Duration(seconds: 15));

        if ((putRes.statusCode != 200 && putRes.statusCode != 201) &&
            (putRes.body.contains('LinkValidationError') || putRes.body.contains('Could not find'))) {
          putRes = await http
              .put(
                url,
                headers: _headers,
                body: jsonEncode({
                  'institution_name': cleanWp,
                  'rejection_reason': '',
                  'is_resubmission': 1,
                }),
              )
              .timeout(const Duration(seconds: 15));
        }

        try {
          final wfUrl = Uri.parse('$baseUrl/api/method/frappe.model.workflow.apply_workflow');
          await http
              .post(
                wfUrl,
                headers: _headers,
                body: jsonEncode({
                  'doc': {
                    'doctype': 'Institution',
                    'name': name,
                  },
                  'action': 'Submit for Approval',
                }),
              )
              .timeout(const Duration(seconds: 15));
        } catch (_) {}
        final submittedBy = loggedInFullName ?? loggedInEmail ?? 'MedRep';
        final effectiveSubEmail = existing?.submittedByEmail ?? existing?.owner ?? loggedInEmail;
        final effectiveProgram = existing?.program ??
            ((selectedProgram.trim().isNotEmpty && selectedProgram.trim().toLowerCase() != 'all')
                ? selectedProgram.trim()
                : null);
        final assignedTerrs = getAssignedTerritoryCodesForCurrentUser();
        final effectiveTerritory = existing?.territory ?? (assignedTerrs.isNotEmpty ? assignedTerrs.first : null);
        await _postInstitutionMetaComment(
          institutionId: name,
          humanText: 'Modified and resubmitted by $submittedBy (Attempt $newCount/2): $cleanWp',
          meta: {
            'institution_name': cleanWp,
            'region_name': resolvedReg.isNotEmpty ? resolvedReg : (regId.isNotEmpty ? regId : region),
            'province_name': resolvedProv.isNotEmpty ? resolvedProv : (provId.isNotEmpty ? provId : province),
            'city_municipality': resolvedCity.isNotEmpty ? resolvedCity : (cityId.isNotEmpty ? cityId : city),
            if (ownership != null) 'ownership': ownership,
            if (institutionType != null) 'institution_type': institutionType,
            if (serviceCapability != null) 'service_capability': serviceCapability,
            'workflow_state': requiresDsmApproval ? 'Pending DSM Approval' : 'Pending Approval',
            'docstatus': 0,
            'is_proposal': requiresDsmApproval ? 0 : 1,
            'is_medrep_submission': requiresDsmApproval ? 0 : 1,
            'was_user_submitted': 1,
            'rejection_reason': '',
            'is_resubmission': 1,
            'resubmission_count': newCount,
            'submitted_by': existing?.submittedBy ?? submittedBy,
            if (effectiveSubEmail != null && effectiveSubEmail.trim().isNotEmpty) 'submitted_by_email': effectiveSubEmail.trim(),
            if (effectiveProgram != null && effectiveProgram.trim().isNotEmpty) 'program': effectiveProgram.trim(),
            if (effectiveTerritory != null && effectiveTerritory.trim().isNotEmpty) 'territory': effectiveTerritory.trim(),
            'submitted_at': now.toIso8601String(),
            'action': 'Resubmitted (Attempt $newCount/2)',
            'user': submittedBy,
            'role': isManager ? 'DSM' : (isSfe ? 'SFE Specialist' : 'MedRep'),
            'timestamp': now.toIso8601String(),
            'details': 'Modified & resubmitted facility (Attempt $newCount/2): $cleanWp ($ownership, $institutionType, $serviceCapability) at $resolvedCity, $resolvedProv',
          },
        );
      } catch (e) {
        if (isConnectivityError(e)) {
          _isOffline = true;
          queuedResubOffline = true;
        } else {
          rethrow;
        }
      }
    } else {
      queuedResubOffline = true;
    }

    if (queuedResubOffline) {
      final localId = 'OFFLINE-INST-RESUB-${now.millisecondsSinceEpoch}';
      await _offlineStore.enqueue(OfflineQueueItem(
        localId: localId,
        ownerUser: _effectiveOfflineOwner.isNotEmpty ? _effectiveOfflineOwner : 'medrep',
        actionType: OfflineActionType.resubmitInstitution,
        priority: OfflineActionType.priorityFor(OfflineActionType.resubmitInstitution),
        payload: {
          'name': name,
          'workplaceName': cleanWp,
          'region': region,
          'city': city,
          'province': province,
          'ownership': ownership,
          'institutionType': institutionType,
          'serviceCapability': serviceCapability,
          'requiresDsmApproval': requiresDsmApproval,
        },
        createdAt: now.toIso8601String(),
        updatedAt: now.toIso8601String(),
      ));
      _recordSyncEvent(
        title: 'Institution Resubmission Queued',
        subtitle: '$cleanWp queued locally — will sync when online',
        type: 'queued',
      );
      await refreshPendingOfflineQueueState();
    }

    final updatedAudit = List<InstitutionAuditLogEntry>.from(existing?.auditTrail ?? []);
    updatedAudit.add(
      InstitutionAuditLogEntry(
        timestamp: now,
        user: loggedInFullName ?? loggedInEmail ?? 'MedRep',
        role: isManager ? 'DSM' : 'MedRep',
        action: 'Resubmitted (Attempt $newCount/2)',
        details: 'Updated facility: $cleanWp ($ownership, $institutionType, $serviceCapability) at $resolvedCity, $resolvedProv',
        snapshot: {
          'institution_name': cleanWp,
          'ownership': ownership,
          'institution_type': institutionType,
          'service_capability': serviceCapability,
          'location': '$resolvedCity, $resolvedProv',
        },
      ),
    );

    final effectiveResubProgram = existing?.program ??
        ((selectedProgram.trim().isNotEmpty && selectedProgram.trim().toLowerCase() != 'all')
            ? selectedProgram.trim()
            : null);
    final resubAssignedTerrs = getAssignedTerritoryCodesForCurrentUser();
    final effectiveResubTerritory = existing?.territory ?? (resubAssignedTerrs.isNotEmpty ? resubAssignedTerrs.first : null);

    final resubmitted = Institution(
      name: name,
      institutionName: cleanWp,
      regionName: resolvedReg.isNotEmpty ? resolvedReg : region,
      provinceName: resolvedProv.isNotEmpty ? resolvedProv : province,
      cityMunicipality: resolvedCity.isNotEmpty ? resolvedCity : city,
      rawRegionName: validRegId ? regId : region,
      rawProvinceName: validProvId ? provId : province,
      rawCityMunicipality: validCityId ? cityId : city,
      workflowState: requiresDsmApproval ? 'Pending DSM Approval' : 'Pending Approval',
      isCustom: existing?.isCustom ?? true,
      owner: existing?.owner ?? loggedInEmail,
      rejectionReason: '',
      docstatus: 0,
      isResubmission: true,
      resubmissionCount: newCount,
      lastSubmittedAt: now,
      activeEditingLock: null,
      editingUser: null,
      ownership: ownership ?? existing?.ownership,
      institutionType: institutionType ?? existing?.institutionType,
      serviceCapability: serviceCapability ?? existing?.serviceCapability,
      requiresDsmApproval: requiresDsmApproval || (existing?.requiresDsmApproval ?? false),
      linkedDoctorName: existing?.linkedDoctorName,
      isCertified: existing?.isCertified ?? false,
      certificationNote: existing?.certificationNote,
      creation: existing?.creation,
      modified: now.toIso8601String(),
      auditTrail: updatedAudit,
      submittedBy: existing?.submittedBy ?? loggedInFullName ?? loggedInEmail,
      submittedByEmail: existing?.submittedByEmail ?? existing?.owner ?? loggedInEmail,
      program: effectiveResubProgram,
      territory: effectiveResubTerritory,
      wasUserSubmitted: true,
    );

    if (existingIdx >= 0) {
      _cachedInstitutions[existingIdx] = resubmitted;
    } else {
      _cachedInstitutions.insert(0, resubmitted);
    }

    final oldInstName = existing?.institutionName ?? name;

    // Cascade resubmission across linked submissions
    for (int i = 0; i < _cachedSubmissions.length; i++) {
      final sub = _cachedSubmissions[i];
      final bool hasMatch = (sub.institution != null && (sub.institution == name || sub.institution == cleanWp || sub.institution == oldInstName)) ||
          sub.workplaces.any((w) => w.hcpWorkplace == name || w.hcpWorkplace == cleanWp || w.hcpWorkplace == oldInstName || w.workplaceName == name || w.workplaceName == oldInstName);
      if (hasMatch) {
        final updatedWps = sub.workplaces.map((w) {
          if (w.hcpWorkplace == name || w.hcpWorkplace == cleanWp || w.hcpWorkplace == oldInstName || w.workplaceName == name || w.workplaceName == oldInstName) {
            return w.copyWith(
              workplaceName: cleanWp,
              cityMunicipality: resolvedCity.isNotEmpty ? resolvedCity : w.cityMunicipality,
              provinceName: resolvedProv.isNotEmpty ? resolvedProv : w.provinceName,
              regionName: resolvedReg.isNotEmpty ? resolvedReg : w.regionName,
              workflowState: 'Pending Approval',
              rejectionReason: null,
            );
          }
          return w;
        }).toList();
        _cachedSubmissions[i] = sub.copyWith(
          institution: cleanWp,
          workplaces: updatedWps,
          rejectionRemarks: 'Institution resubmitted by MedRep',
          rejectedInstitutionTag: null,
        );
        if (sub.name != null && sub.name!.isNotEmpty) {
          http.put(
            Uri.parse('$baseUrl/api/resource/HCP%20Profile%20Submission/${Uri.encodeComponent(sub.name!)}'),
            headers: _headers,
            body: jsonEncode({
              'institution': cleanWp,
              'rejection_remarks': 'Institution resubmitted by MedRep',
              'rejection_reason': '',
              'rejected_institution_tag': '',
              'table_workplaces': updatedWps.map((w) => w.toJson()).toList(),
            }),
          ).catchError((_) => http.Response('', 500));
        }
      }
    }

    // Cascade resubmission across linked HCP Accounts
    for (int i = 0; i < _cachedHcpAccounts.length; i++) {
      final acc = _cachedHcpAccounts[i];
      final bool hasMatch = (acc.workplaceId != null && (acc.workplaceId == name || acc.workplaceId == cleanWp || acc.workplaceId == oldInstName)) ||
          acc.workplaces.any((w) => w.hcpWorkplace == name || w.hcpWorkplace == cleanWp || w.hcpWorkplace == oldInstName);
      if (hasMatch) {
        final updatedWps = acc.workplaces.map((w) {
          if (w.hcpWorkplace == name || w.hcpWorkplace == cleanWp || w.hcpWorkplace == oldInstName) {
            return w.copyWith(
              cityMunicipality: resolvedCity.isNotEmpty ? resolvedCity : w.cityMunicipality,
              provinceName: resolvedProv.isNotEmpty ? resolvedProv : w.provinceName,
            );
          }
          return w;
        }).toList();
        _cachedHcpAccounts[i] = acc.copyWith(
          workplaceId: cleanWp,
          workplaces: updatedWps,
          workplaceApprovalNote: 'Institution resubmitted for approval',
          rejectedInstitutionTag: null,
          rejectionReason: null,
        );
        if (acc.name != null && acc.name!.isNotEmpty) {
          http.put(
            Uri.parse('$baseUrl/api/resource/HCP%20Account/${Uri.encodeComponent(acc.name!)}'),
            headers: _headers,
            body: jsonEncode({
              'workplace_id': cleanWp,
              'workplace_approval_note': 'Institution resubmitted for approval',
              'rejection_reason': '',
              'rejected_institution_tag': '',
            }),
          ).catchError((_) => http.Response('', 500));
        }
      }
    }

    // Cascade resubmission across linked HCP Doctors
    for (int i = 0; i < _cachedDoctors.length; i++) {
      final doc = _cachedDoctors[i];
      final bool hasMatch = (doc.institution != null && (doc.institution == name || doc.institution == cleanWp || doc.institution == oldInstName)) ||
          doc.workplaces.any((w) => w.workplace == name || w.workplace == cleanWp || w.workplace == oldInstName);
      if (hasMatch) {
        final updatedWps = doc.workplaces.map((w) {
          if (w.workplace == name || w.workplace == cleanWp || w.workplace == oldInstName) {
            return HcpWorkplace(
              workplace: cleanWp,
              address: w.address,
              cityMunicipality: resolvedCity.isNotEmpty ? resolvedCity : w.cityMunicipality,
              provinceName: resolvedProv.isNotEmpty ? resolvedProv : w.provinceName,
              isPrimary: w.isPrimary,
            );
          }
          return w;
        }).toList();
        _cachedDoctors[i] = doc.copyWith(
          institution: cleanWp,
          workplaces: updatedWps,
          workplaceApprovalNote: 'Institution resubmitted for approval',
          rejectedInstitutionTag: null,
          rejectionReason: null,
        );
        if (doc.name != null && doc.name!.isNotEmpty) {
          http.put(
            Uri.parse('$baseUrl/api/resource/HCP/${Uri.encodeComponent(doc.name!)}'),
            headers: _headers,
            body: jsonEncode({
              'institution': cleanWp,
              'workplace_approval_note': 'Institution resubmitted for approval',
              'rejection_reason': '',
              'rejected_institution_tag': '',
            }),
          ).catchError((_) => http.Response('', 500));
        }
      }
    }

    notifyListeners();

    fetchInstitutions().catchError((_) => <Institution>[]);

    return resubmitted;
  }

  /// SFE Normalize Feature: Normalize institution details in database and approve
  Future<Institution> normalizeInstitution({
    required String name,
    required String workplaceName,
    String? region,
    required String city,
    required String province,
    String? ownership,
    String? institutionType,
    String? serviceCapability,
    bool autoApprove = true,
  }) async {
    final existingIdx = _cachedInstitutions.indexWhere((i) => i.name == name);
    final existing = existingIdx >= 0 ? _cachedInstitutions[existingIdx] : null;
    final cleanWp = workplaceName.trim();
    final resolvedCity = LocationResolver.resolveCityName(city);
    final resolvedProv = LocationResolver.resolveProvinceName(province);
    final cityId = LocationResolver.resolveCityId(city);
    final provId = LocationResolver.resolveProvinceId(province);

    String regId = LocationResolver.resolveRegionId(region);
    if (regId.isEmpty || !RegExp(r'^\d{10}$').hasMatch(regId)) {
      final autoReg = LocationResolver.resolveRegionFromProvince(province);
      if (autoReg.isNotEmpty) {
        regId = LocationResolver.resolveRegionId(autoReg);
      }
    }
    final resolvedReg = LocationResolver.resolveRegionName(regId.isNotEmpty ? regId : region);

    await ensureCsrfToken();

    final bool validRegId = regId.isNotEmpty && RegExp(r'^\d{9,10}[A-Za-z]?$').hasMatch(regId);
    final bool validCityId = cityId.isNotEmpty && RegExp(r'^\d{9,10}[A-Za-z]?$').hasMatch(cityId);
    final bool validProvId = provId.isNotEmpty && RegExp(r'^\d{9,10}[A-Za-z]?$').hasMatch(provId);

    final payload = <String, dynamic>{
      'institution_name': cleanWp,
      if (validRegId) 'region_name': regId,
      if (validCityId) 'city_municipality': cityId,
      if (validProvId) 'province_name': provId,
      if (ownership != null) 'ownership': ownership,
      if (institutionType != null) 'institution_type': institutionType,
      if (serviceCapability != null) 'service_capability': serviceCapability,
      if (autoApprove) 'rejection_reason': '',
    };

    if (!_isOffline) {
      final url = Uri.parse('$baseUrl/api/resource/Institution/${Uri.encodeComponent(name)}');
      await http.put(url, headers: _headers, body: jsonEncode(payload));
    }

    if (autoApprove) {
      await approveInstitution(name);
    } else if (!_isOffline) {
      final normActor = loggedInFullName ?? loggedInEmail ?? 'SFE Specialist';
      await _postInstitutionMetaComment(
        institutionId: name,
        humanText: 'Normalized by SFE ($normActor): $cleanWp',
        meta: {
          'institution_name': cleanWp,
          'region_name': resolvedReg.isNotEmpty ? resolvedReg : (regId.isNotEmpty ? regId : region),
          'province_name': resolvedProv.isNotEmpty ? resolvedProv : (provId.isNotEmpty ? provId : province),
          'city_municipality': resolvedCity.isNotEmpty ? resolvedCity : (cityId.isNotEmpty ? cityId : city),
          if (ownership != null) 'ownership': ownership,
          if (institutionType != null) 'institution_type': institutionType,
          if (serviceCapability != null) 'service_capability': serviceCapability,
          'workflow_state': existing?.workflowState ?? 'Pending Approval',
          'docstatus': 0,
          'is_proposal': 1,
          'is_medrep_submission': 1,
          'rejection_reason': existing?.rejectionReason ?? '',
          'action': 'Normalized by SFE',
          'user': normActor,
          'role': isSfe ? 'SFE Specialist' : 'Admin',
          'timestamp': DateTime.now().toIso8601String(),
          'details': 'Standardized facility metadata: $cleanWp ($ownership, $institutionType, $serviceCapability) at $resolvedCity, $resolvedProv',
        },
      );
    }

    final updatedAudit = List<InstitutionAuditLogEntry>.from(existing?.auditTrail ?? []);
    updatedAudit.add(
      InstitutionAuditLogEntry(
        timestamp: DateTime.now(),
        user: loggedInFullName ?? loggedInEmail ?? 'SFE Specialist',
        role: isSfe ? 'SFE Specialist' : 'Admin',
        action: 'Normalized by SFE',
        details: 'Standardized facility metadata: $cleanWp ($ownership, $institutionType, $serviceCapability) at $resolvedCity, $resolvedProv',
        snapshot: {
          'institution_name': cleanWp,
          'ownership': ownership,
          'institution_type': institutionType,
          'service_capability': serviceCapability,
          'location': '$resolvedCity, $resolvedProv',
        },
      ),
    );

    final normalized = Institution(
      name: name,
      institutionName: cleanWp,
      regionName: resolvedReg.isNotEmpty ? resolvedReg : region,
      provinceName: resolvedProv.isNotEmpty ? resolvedProv : province,
      cityMunicipality: resolvedCity.isNotEmpty ? resolvedCity : city,
      rawRegionName: validRegId ? regId : region,
      rawProvinceName: validProvId ? provId : province,
      rawCityMunicipality: validCityId ? cityId : city,
      workflowState: autoApprove
          ? ((existing?.requiresDsmApproval == true) ? 'Pending DSM Approval' : 'Approved')
          : (existing?.workflowState ?? 'Pending Approval'),
      docstatus: autoApprove ? ((existing?.requiresDsmApproval == true) ? 0 : 1) : 0,
      isCustom: existing?.isCustom ?? true,
      ownership: ownership ?? existing?.ownership,
      institutionType: institutionType ?? existing?.institutionType,
      serviceCapability: serviceCapability ?? existing?.serviceCapability,
      resubmissionCount: existing?.resubmissionCount ?? 0,
      rejectionReason: autoApprove ? null : existing?.rejectionReason,
      requiresDsmApproval: existing?.requiresDsmApproval ?? false,
      linkedDoctorName: existing?.linkedDoctorName,
      isCertified: existing?.isCertified ?? false,
      certificationNote: existing?.certificationNote,
      activeEditingLock: null,
      editingUser: null,
      owner: existing?.owner,
      creation: existing?.creation,
      modified: DateTime.now().toIso8601String(),
      auditTrail: updatedAudit,
      submittedBy: existing?.submittedBy,
      submittedByEmail: existing?.submittedByEmail,
      program: existing?.program,
      territory: existing?.territory,
      wasUserSubmitted: existing?.wasUserSubmitted ?? true,
    );

    if (existingIdx >= 0) {
      _cachedInstitutions[existingIdx] = normalized;
    } else {
      _cachedInstitutions.insert(0, normalized);
    }

    // Propagate normalized workplace name and approval to linked HCP Accounts & Doctors
    final oldInstName = existing?.institutionName ?? name;
    for (int i = 0; i < _cachedHcpAccounts.length; i++) {
      final acc = _cachedHcpAccounts[i];
      final bool hasMatch = (acc.workplaceId != null && (acc.workplaceId == name || acc.workplaceId == oldInstName)) ||
          acc.workplaces.any((w) => w.hcpWorkplace == name || w.hcpWorkplace == oldInstName);
      if (hasMatch) {
        final updatedWps = acc.workplaces.map((w) {
          if (w.hcpWorkplace == name || w.hcpWorkplace == oldInstName) {
            return HcpAccountWorkplace(
              hcpWorkplace: cleanWp,
              isPrimary: w.isPrimary,
              preferred: w.preferred,
            );
          }
          return w;
        }).toList();

        _cachedHcpAccounts[i] = acc.copyWith(
          workplaceId: (acc.workplaceId == name || acc.workplaceId == oldInstName) ? cleanWp : acc.workplaceId,
          workplaceApprovalNote: autoApprove ? '' : acc.workplaceApprovalNote,
          workplaces: updatedWps,
        );
      }
    }

    for (int i = 0; i < _cachedDoctors.length; i++) {
      final doc = _cachedDoctors[i];
      final bool hasMatch = (doc.institution != null && (doc.institution == name || doc.institution == oldInstName)) ||
          doc.workplaces.any((w) => w.workplace == name || w.workplace == oldInstName);
      if (hasMatch) {
        final updatedWps = doc.workplaces.map((w) {
          if (w.workplace == name || w.workplace == oldInstName) {
            return HcpWorkplace(
              workplace: cleanWp,
              address: w.address,
              cityMunicipality: resolvedCity.isNotEmpty ? resolvedCity : w.cityMunicipality,
              provinceName: resolvedProv.isNotEmpty ? resolvedProv : w.provinceName,
            );
          }
          return w;
        }).toList();

        _cachedDoctors[i] = doc.copyWith(
          institution: (doc.institution == name || doc.institution == oldInstName) ? cleanWp : doc.institution,
          workplaces: updatedWps,
        );
      }
    }

    notifyListeners();
    fetchInstitutions().catchError((_) => <Institution>[]);
    return normalized;
  }

  /// SFE Approval Action:
  /// - If doctor and inst -> DSM approval
  /// - If institution only -> Done (Approved)
  Future<bool> approveInstitution(String name) async {
    try {
      await ensureCsrfToken();

      final idx = _cachedInstitutions.indexWhere((i) => i.name == name);
      final existing = idx >= 0 ? _cachedInstitutions[idx] : null;
      final bool needsDsm = existing?.requiresDsmApproval == true;

      final targetWorkflowState = needsDsm ? 'Pending DSM Approval' : 'Approved';
      final targetDocstatus = needsDsm ? 0 : 1;
      final actionName = needsDsm ? 'Route to DSM' : 'Approve';

      final wfUrl = Uri.parse('$baseUrl/api/method/frappe.model.workflow.apply_workflow');
      final res = await http.post(
        wfUrl,
        headers: _headers,
        body: jsonEncode({
          'doc': {
            'doctype': 'Institution',
            'name': name,
          },
          'action': actionName,
        }),
      );

      bool success = res.statusCode == 200;

      // Fallback: If workflow action fails but user has write/system manager permissions
      if (!success) {
        final instUrl = Uri.parse('$baseUrl/api/resource/Institution/${Uri.encodeComponent(name)}');
        final putRes = await http.put(
          instUrl,
          headers: _headers,
          body: jsonEncode({
            'workflow_state': targetWorkflowState,
            'docstatus': targetDocstatus,
          }),
        );
        success = putRes.statusCode == 200;
        if (!success) {
          try {
            final setValueUrl = Uri.parse('$baseUrl/api/method/frappe.client.set_value');
            final setRes = await http.post(
              setValueUrl,
              headers: _headers,
              body: jsonEncode({
                'doctype': 'Institution',
                'name': name,
                'fieldname': {
                  'workflow_state': targetWorkflowState,
                  'docstatus': targetDocstatus,
                },
              }),
            );
            success = setRes.statusCode == 200;
          } catch (_) {}
          if (!success) {
            AppLogger.d('ApiService', 'approveInstitution workflow failed (${res.statusCode}: ${res.body}) and fallback failed (${putRes.statusCode}: ${putRes.body})');
          }
        }
      }

      final now = DateTime.now();
      final user = loggedInFullName ?? loggedInEmail ?? (isSfe ? 'SFE Specialist' : 'System Admin');
      final role = isSfe ? 'SFE Specialist' : (isManager ? 'DSM' : 'System Admin');
      final actionLabel = needsDsm ? 'Routed to DSM' : 'Approved';
      final detailsMsg = needsDsm
          ? 'Validated by SFE and routed to DSM for regional approval'
          : 'Institution validated and approved by SFE';

      final existingSubBy = (existing?.submittedBy ?? '').trim();
      final existingOwnerClean = (existing?.owner ?? '').trim();
      final existingSubEmail = (existing?.submittedByEmail ?? '').trim().isNotEmpty
          ? existing!.submittedByEmail!.trim()
          : (existingOwnerClean.contains('@') ? existingOwnerClean : '');
      final existingProg = (existing?.program ?? '').trim();
      final existingTerr = (existing?.territory ?? '').trim();

      final commentPosted = await _postInstitutionMetaComment(
        institutionId: name,
        humanText: '[SFE Governance — $actionLabel] ${existing?.institutionName ?? name} ($targetWorkflowState) by $user',
        meta: {
          'institution_name': existing?.institutionName ?? name,
          'workflow_state': targetWorkflowState,
          'docstatus': targetDocstatus,
          'is_proposal': 0,
          'is_medrep_submission': 0,
          'was_user_submitted': 1,
          if (existingSubBy.isNotEmpty) 'submitted_by': existingSubBy,
          if (existingSubEmail.isNotEmpty) 'submitted_by_email': existingSubEmail,
          if (existingProg.isNotEmpty) 'program': existingProg,
          if (existingTerr.isNotEmpty) 'territory': existingTerr,
          'rejection_reason': '',
          'approved_by': user,
          'approved_at': now.toIso8601String(),
          'action': actionLabel,
          'user': user,
          'role': role,
          'timestamp': now.toIso8601String(),
          'details': detailsMsg,
        },
      );
      if (!success && commentPosted) {
        success = true;
      }

      if (success) {
        final updatedAudit = List<InstitutionAuditLogEntry>.from(existing?.auditTrail ?? []);
        updatedAudit.add(
          InstitutionAuditLogEntry(
            timestamp: now,
            user: user,
            role: role,
            action: actionLabel,
            details: detailsMsg,
            snapshot: {
              'workflow_state': targetWorkflowState,
              'institution_name': existing?.institutionName ?? name,
            },
          ),
        );

        if (idx >= 0 && existing != null) {
          _cachedInstitutions[idx] = existing.copyWith(
            workflowState: targetWorkflowState,
            docstatus: targetDocstatus,
            rejectionReason: '',
            auditTrail: updatedAudit,
            activeEditingLock: null,
            editingUser: null,
            wasUserSubmitted: true,
          );
          _reconcileInstitutionStateAcrossCaches(_cachedInstitutions);
          _institutionsRevision++;
          await _writeToCache(
            _institutionCacheFile,
            jsonEncode(_cachedInstitutions.map((e) => e.toJson()).toList()),
          );
        } else {
          await fetchInstitutions().catchError((_) => <Institution>[]);
        }
        notifyListeners();
        fetchInstitutions().catchError((_) => <Institution>[]);
        return true;
      } else {
        return false;
      }
    } catch (e) {
      AppLogger.d('ApiService', 'approveInstitution exception: $e');
      return false;
    }
  }

  /// DSM Approval Action: District Sales Manager approves an institution validated by SFE
  Future<bool> dsmApproveInstitution(String name) async {
    try {
      await ensureCsrfToken();
      final idx = _cachedInstitutions.indexWhere((i) => i.name == name);
      final existing = idx >= 0 ? _cachedInstitutions[idx] : null;

      const targetWorkflowState = 'Approved';
      const targetDocstatus = 1;

      final wfUrl = Uri.parse('$baseUrl/api/method/frappe.model.workflow.apply_workflow');
      final res = await http.post(
        wfUrl,
        headers: _headers,
        body: jsonEncode({
          'doc': {
            'doctype': 'Institution',
            'name': name,
          },
          'action': 'Approve',
        }),
      );

      bool success = res.statusCode == 200;

      if (!success) {
        final instUrl = Uri.parse('$baseUrl/api/resource/Institution/${Uri.encodeComponent(name)}');
        final putRes = await http.put(
          instUrl,
          headers: _headers,
          body: jsonEncode({
            'workflow_state': targetWorkflowState,
            'docstatus': targetDocstatus,
          }),
        );
        success = putRes.statusCode == 200;
        if (!success) {
          try {
            final setValueUrl = Uri.parse('$baseUrl/api/method/frappe.client.set_value');
            final setRes = await http.post(
              setValueUrl,
              headers: _headers,
              body: jsonEncode({
                'doctype': 'Institution',
                'name': name,
                'fieldname': {
                  'workflow_state': targetWorkflowState,
                  'docstatus': targetDocstatus,
                },
              }),
            );
            success = setRes.statusCode == 200;
          } catch (_) {}
        }
      }

      final now = DateTime.now();
      final user = loggedInFullName ?? loggedInEmail ?? 'DSM';
      final existingSubBy = (existing?.submittedBy ?? '').trim();
      final existingOwnerClean = (existing?.owner ?? '').trim();
      final existingSubEmail = (existing?.submittedByEmail ?? '').trim().isNotEmpty
          ? existing!.submittedByEmail!.trim()
          : (existingOwnerClean.contains('@') ? existingOwnerClean : '');
      final existingProg = (existing?.program ?? '').trim();
      final existingTerr = (existing?.territory ?? '').trim();

      final commentPosted = await _postInstitutionMetaComment(
        institutionId: name,
        humanText: '[DSM Governance — Approved] ${existing?.institutionName ?? name} endorsed and approved by $user',
        meta: {
          'institution_name': existing?.institutionName ?? name,
          'workflow_state': targetWorkflowState,
          'docstatus': targetDocstatus,
          'is_proposal': 0,
          'is_medrep_submission': 0,
          'was_user_submitted': 1,
          if (existingSubBy.isNotEmpty) 'submitted_by': existingSubBy,
          if (existingSubEmail.isNotEmpty) 'submitted_by_email': existingSubEmail,
          if (existingProg.isNotEmpty) 'program': existingProg,
          if (existingTerr.isNotEmpty) 'territory': existingTerr,
          'rejection_reason': '',
          'approved_by': user,
          'approved_at': now.toIso8601String(),
          'action': 'Approved by DSM',
          'user': user,
          'role': 'DSM',
          'timestamp': now.toIso8601String(),
          'details': 'Regional endorsement and final approval granted by District Sales Manager',
        },
      );
      if (!success && commentPosted) {
        success = true;
      }

      if (success) {
        final updatedAudit = List<InstitutionAuditLogEntry>.from(existing?.auditTrail ?? []);
        updatedAudit.add(
          InstitutionAuditLogEntry(
            timestamp: now,
            user: user,
            role: 'DSM',
            action: 'Approved by DSM',
            details: 'Regional endorsement and final approval granted by District Sales Manager',
            snapshot: {
              'workflow_state': targetWorkflowState,
              'institution_name': existing?.institutionName ?? name,
            },
          ),
        );

        if (idx >= 0 && existing != null) {
          _cachedInstitutions[idx] = existing.copyWith(
            workflowState: targetWorkflowState,
            docstatus: targetDocstatus,
            rejectionReason: '',
            auditTrail: updatedAudit,
            activeEditingLock: null,
            editingUser: null,
            wasUserSubmitted: true,
          );
          _reconcileInstitutionStateAcrossCaches(_cachedInstitutions);
          _institutionsRevision++;
          await _writeToCache(
            _institutionCacheFile,
            jsonEncode(_cachedInstitutions.map((e) => e.toJson()).toList()),
          );
        } else {
          await fetchInstitutions().catchError((_) => <Institution>[]);
        }
        notifyListeners();
        fetchInstitutions().catchError((_) => <Institution>[]);
        return true;
      } else {
        return false;
      }
    } catch (e) {
      AppLogger.d('ApiService', 'dsmApproveInstitution exception: $e');
      return false;
    }
  }

  /// Permanently deletes an institution request from ERPNext and local cache
  Future<bool> deleteInstitution(String name) async {
    if (_isOffline) {
      _cachedInstitutions.removeWhere((i) => i.name == name);
      notifyListeners();
      return true;
    }

    try {
      await ensureCsrfToken();
      final url = Uri.parse('$baseUrl/api/resource/Institution/${Uri.encodeComponent(name)}');
      http.Response res = await http.delete(url, headers: _headers);

      // If document is submitted (docstatus: 1), ERPNext requires cancellation first.
      if (res.statusCode != 200 && res.statusCode != 202 && res.statusCode != 204 && res.statusCode != 404 &&
          (res.body.contains('Submitted Record cannot be deleted') || res.body.contains('Cancel'))) {
        try {
          final cancelUrl = Uri.parse('$baseUrl/api/method/frappe.client.cancel');
          await http.post(
            cancelUrl,
            headers: _headers,
            body: jsonEncode({
              'doctype': 'Institution',
              'name': name,
            }),
          );
          res = await http.delete(url, headers: _headers);
        } catch (_) {}
      }

      if (res.statusCode == 200 || res.statusCode == 202 || res.statusCode == 204 || res.statusCode == 404) {
        _cachedInstitutions.removeWhere((i) => i.name == name);
        notifyListeners();
        return true;
      } else {
        String errMsg = 'Server returned HTTP ${res.statusCode}';
        try {
          final errJson = jsonDecode(res.body);
          if (errJson['exception'] != null) {
            errMsg = errJson['exception'].toString().split('\n').first;
          } else if (errJson['_server_messages'] != null) {
            final msgs = jsonDecode(errJson['_server_messages']);
            if (msgs is List && msgs.isNotEmpty) {
              final first = jsonDecode(msgs[0]);
              errMsg = first['message'] ?? errMsg;
            }
          }
        } catch (_) {}
        throw Exception('Failed to delete institution from server: $errMsg');
      }
    } catch (e) {
      AppLogger.d('ApiService', 'deleteInstitution exception: $e');
      rethrow;
    }
  }

  /// SFE Rejection Action: Updates rejection_reason and transitions state to Rejected.
  /// MedReps can continuously modify and resubmit rejected institutions without deletion (up to 2 times).
  /// Rejection automatically propagates across DocTypes (HCP Account, HCP, Institution).
  Future<bool> rejectInstitution(String name, String reason) async {
    try {
      await ensureCsrfToken();
      final cleanReason = reason.trim();

      // 1. Update rejection_reason on the Institution
      final instUrl = Uri.parse('$baseUrl/api/resource/Institution/${Uri.encodeComponent(name)}');
      await http.put(
        instUrl,
        headers: _headers,
        body: jsonEncode({
          'rejection_reason': cleanReason,
        }),
      );

      // 2. Apply workflow action 'Reject'
      final wfUrl = Uri.parse('$baseUrl/api/method/frappe.model.workflow.apply_workflow');
      final res = await http.post(
        wfUrl,
        headers: _headers,
        body: jsonEncode({
          'doc': {
            'doctype': 'Institution',
            'name': name,
          },
          'action': 'Reject',
        }),
      );

      bool success = res.statusCode == 200;

      // Fallback: If apply_workflow failed but user has direct update rights, apply state directly
      if (!success) {
        final putRes = await http.put(
          instUrl,
          headers: _headers,
          body: jsonEncode({
            'rejection_reason': cleanReason,
            'workflow_state': 'Rejected',
            'docstatus': 0,
          }),
        );
        success = putRes.statusCode == 200;
        if (!success) {
          AppLogger.d('ApiService', 'rejectInstitution workflow failed (${res.statusCode}: ${res.body}) and fallback failed (${putRes.statusCode}: ${putRes.body})');
        }
      }

      final idx = _cachedInstitutions.indexWhere((i) => i.name == name);
      final existingInst = idx >= 0 ? _cachedInstitutions[idx] : null;
      final now = DateTime.now();
      final user = loggedInFullName ?? loggedInEmail ?? (isSfe ? 'SFE Specialist' : 'Reviewer');
      final role = isSfe ? 'SFE Specialist' : (isManager ? 'DSM' : 'System Admin');

      final commentPosted = await _postInstitutionMetaComment(
        institutionId: name,
        humanText: '[Governance — Rejected] ${existingInst?.institutionName ?? name} rejected by $user. Reason: $cleanReason',
        meta: {
          'institution_name': existingInst?.institutionName ?? name,
          'workflow_state': 'Rejected',
          'docstatus': 0,
          'is_proposal': 0,
          'is_medrep_submission': 0,
          'rejection_reason': cleanReason,
          'action': 'Rejected',
          'user': user,
          'role': role,
          'timestamp': now.toIso8601String(),
          'details': 'Rejected with reason: $cleanReason',
        },
      );
      if (!success && commentPosted) {
        success = true;
      }

      if (success) {
        String targetInstName = name;

        if (idx >= 0) {
          final old = _cachedInstitutions[idx];
          targetInstName = old.institutionName;
          final updatedAudit = List<InstitutionAuditLogEntry>.from(old.auditTrail);
          updatedAudit.add(
            InstitutionAuditLogEntry(
              timestamp: now,
              user: user,
              role: role,
              action: 'Rejected',
              details: 'Rejected with reason: $cleanReason',
              snapshot: {
                'rejection_reason': cleanReason,
                'institution_name': old.institutionName,
                'resubmission_count': old.resubmissionCount,
              },
            ),
          );

          _cachedInstitutions[idx] = old.copyWith(
            workflowState: 'Rejected',
            rejectionReason: cleanReason,
            docstatus: 0,
            auditTrail: updatedAudit,
            activeEditingLock: null,
            editingUser: null,
          );
        }

        // 3. Propagate rejection with cause note to linked HCP Accounts (In-Memory + Server ReportView)
        final rejectionTag = '[REJECTED INSTITUTION: $cleanReason]';
        for (int i = 0; i < _cachedHcpAccounts.length; i++) {
          final acc = _cachedHcpAccounts[i];
          final bool hasMatch = (acc.workplaceId != null && (acc.workplaceId == name || acc.workplaceId == targetInstName)) ||
              acc.workplaces.any((w) => w.hcpWorkplace == name || w.hcpWorkplace == targetInstName);
          if (hasMatch) {
            _cachedHcpAccounts[i] = acc.copyWith(
              workplaceApprovalNote: rejectionTag,
              rejectedInstitutionTag: rejectionTag,
              rejectionReason: cleanReason,
            );
          }
        }
        try {
          final rvAccUrl = Uri.parse('$baseUrl/api/method/frappe.desk.reportview.get');
          final rvAccRes = await http.post(
            rvAccUrl,
            headers: _headers,
            body: jsonEncode({
              'doctype': 'HCP Account',
              'fields': ['`tabHCP Account`.`name`'],
              'filters': [
                ['HCP Account', 'workplace_id', 'in', [name, targetInstName]]
              ],
              'limit_page_length': 500,
            }),
          );
          if (rvAccRes.statusCode == 200) {
            final data = jsonDecode(rvAccRes.body);
            final values = data['message']?['values'] as List?;
            values?.forEach((row) {
              if (row is List && row.isNotEmpty) {
                final aName = row[0].toString();
                http.put(
                  Uri.parse('$baseUrl/api/resource/HCP%20Account/${Uri.encodeComponent(aName)}'),
                  headers: _headers,
                  body: jsonEncode({
                    'workplace_approval_note': rejectionTag,
                    'rejection_reason': cleanReason,
                    'rejected_institution_tag': rejectionTag,
                  }),
                ).catchError((_) => http.Response('', 500));
              }
            });
          }
        } catch (_) {}

        // 4. Propagate rejection with cause note to linked HCP Profile Submissions (In-Memory + Server ReportView)
        for (int i = 0; i < _cachedSubmissions.length; i++) {
          final sub = _cachedSubmissions[i];
          final bool hasMatch = (sub.institution != null && (sub.institution == name || sub.institution == targetInstName)) ||
              sub.workplaces.any((w) => w.hcpWorkplace == name || w.hcpWorkplace == targetInstName || w.workplaceName == targetInstName);
          if (hasMatch) {
            final updatedWps = sub.workplaces.map((w) {
              if (w.hcpWorkplace == name || w.hcpWorkplace == targetInstName || w.workplaceName == targetInstName) {
                return w.copyWith(workflowState: 'Rejected', rejectionReason: cleanReason);
              }
              return w;
            }).toList();
            _cachedSubmissions[i] = sub.copyWith(
              workplaces: updatedWps,
              rejectionRemarks: rejectionTag,
              rejectedInstitutionTag: rejectionTag,
            );
          }
        }
        try {
          final rvSubUrl = Uri.parse('$baseUrl/api/method/frappe.desk.reportview.get');
          final rvSubRes = await http.post(
            rvSubUrl,
            headers: _headers,
            body: jsonEncode({
              'doctype': 'HCP Profile Submission',
              'fields': ['`tabHCP Profile Submission`.`name`'],
              'filters': [
                ['HCP Profile Submission Workplaces', 'hcp_workplace', 'in', [name, targetInstName]]
              ],
              'limit_page_length': 500,
            }),
          );
          if (rvSubRes.statusCode == 200) {
            final data = jsonDecode(rvSubRes.body);
            final values = data['message']?['values'] as List?;
            values?.forEach((row) {
              if (row is List && row.isNotEmpty) {
                final sName = row[0].toString();
                http.put(
                  Uri.parse('$baseUrl/api/resource/HCP%20Profile%20Submission/${Uri.encodeComponent(sName)}'),
                  headers: _headers,
                  body: jsonEncode({
                    'rejection_reason': cleanReason,
                    'rejected_institution_tag': rejectionTag,
                  }),
                ).catchError((_) => http.Response('', 500));
              }
            });
          }
        } catch (_) {}

        // 5. Propagate rejection to linked HCP Doctors (In-Memory + Server ReportView)
        for (int i = 0; i < _cachedDoctors.length; i++) {
          final doc = _cachedDoctors[i];
          final bool hasMatch = (doc.institution != null && (doc.institution == name || doc.institution == targetInstName)) ||
              doc.workplaces.any((w) => w.workplace == name || w.workplace == targetInstName);
          if (hasMatch) {
            _cachedDoctors[i] = doc.copyWith(
              workplaceApprovalNote: rejectionTag,
              rejectedInstitutionTag: rejectionTag,
              rejectionReason: cleanReason,
            );
          }
        }
        try {
          final rvHcpUrl = Uri.parse('$baseUrl/api/method/frappe.desk.reportview.get');
          final rvHcpRes = await http.post(
            rvHcpUrl,
            headers: _headers,
            body: jsonEncode({
              'doctype': 'HCP',
              'fields': ['`tabHCP`.`name`'],
              'filters': [
                ['HCP', 'institution', 'in', [name, targetInstName]]
              ],
              'limit_page_length': 500,
            }),
          );
          if (rvHcpRes.statusCode == 200) {
            final data = jsonDecode(rvHcpRes.body);
            final values = data['message']?['values'] as List?;
            values?.forEach((row) {
              if (row is List && row.isNotEmpty) {
                final hName = row[0].toString();
                http.put(
                  Uri.parse('$baseUrl/api/resource/HCP/${Uri.encodeComponent(hName)}'),
                  headers: _headers,
                  body: jsonEncode({
                    'workplace_approval_note': rejectionTag,
                    'rejection_reason': cleanReason,
                    'rejected_institution_tag': rejectionTag,
                  }),
                ).catchError((_) => http.Response('', 500));
              }
            });
          }
        } catch (_) {}

        // 6. Trigger local rejection notification strictly if the active user is the submitter
        final oldInst = (idx >= 0) ? _cachedInstitutions[idx] : null;
        if (oldInst != null && NotificationService.isInstitutionOwnedByUser(oldInst, loggedInEmail)) {
          NotificationService.showInstitutionRejectedNotification(
            institutionName: targetInstName,
            reason: cleanReason,
            submittedBy: oldInst.owner,
            institutionId: '${(loggedInEmail ?? '').trim().toLowerCase()}_${name}_$cleanReason',
          ).catchError((e) => AppLogger.e('ApiService', 'Notification dispatch failed: $e'));
        }

        notifyListeners();
        fetchInstitutions().catchError((_) => <Institution>[]);
        return true;
      } else {
        return false;
      }
    } catch (e) {
      AppLogger.d('ApiService', 'rejectInstitution exception: $e');
      return false;
    }
  }

  /// SFE Remediation Action: Remaps a rejected institution to a valid approved masterlist facility.
  /// Replaces the rejected institution in HCP Profile Submission, HCP Account, and HCP DocTypes,
  /// updating status notes and allowing MedReps to immediately continue HCP profiling.
  /// SFE Remediation Action: Remaps a rejected institution to a valid approved masterlist facility.
  /// Replaces the rejected institution in HCP Profile Submission, HCP Account, and HCP DocTypes,
  /// updating status notes and allowing MedReps to immediately continue HCP profiling.
  Future<bool> remapRejectedInstitution({
    required String rejectedInstitutionNameOrId,
    required Institution replacementInstitution,
    String? resolutionNote,
  }) async {
    try {
      await ensureCsrfToken();
      final String note = (resolutionNote != null && resolutionNote.trim().isNotEmpty)
          ? resolutionNote.trim()
          : 'Remapped duplicate/unprofiled institution to approved facility: ${replacementInstitution.institutionName}';

      final String remappedTag = 'Remapped by SFE to: ${replacementInstitution.institutionName}';

      String oldId = rejectedInstitutionNameOrId.trim();
      String oldName = rejectedInstitutionNameOrId.trim();

      final idx = _cachedInstitutions.indexWhere(
          (i) => i.name.toLowerCase() == rejectedInstitutionNameOrId.toLowerCase() ||
                 i.institutionName.toLowerCase() == rejectedInstitutionNameOrId.toLowerCase());
      if (idx >= 0) {
        final old = _cachedInstitutions[idx];
        oldId = old.name;
        oldName = old.institutionName;
      } else {
        final resId = LocationResolver.resolveInstitutionId(rejectedInstitutionNameOrId);
        final resName = LocationResolver.resolveInstitutionName(rejectedInstitutionNameOrId);
        if (resId.isNotEmpty) oldId = resId;
        if (resName.isNotEmpty) oldName = resName;
      }

      // 1. Transition Institution doc in ERPNext using workflow
      final wfUrl = Uri.parse('$baseUrl/api/method/frappe.model.workflow.apply_workflow');
      final wfRes = await http.post(
        wfUrl,
        headers: _headers,
        body: jsonEncode({
          'doc': {
            'doctype': 'Institution',
            'name': oldId,
          },
          'action': 'Remap',
        }),
      );

      // Also ensure rejection_reason / notes are saved on Institution
      final instUrl = Uri.parse('$baseUrl/api/resource/Institution/${Uri.encodeComponent(oldId)}');
      await http.put(
        instUrl,
        headers: _headers,
        body: jsonEncode({
          'rejection_reason': '$remappedTag ($note)',
          if (wfRes.statusCode != 200) 'workflow_state': 'Remapped',
        }),
      );

      final remapNow = DateTime.now();
      final remapUser = loggedInFullName ?? loggedInEmail ?? 'SFE Specialist';
      final remapRole = isSfe ? 'SFE Specialist' : (isAdmin ? 'System Admin' : 'Reviewer');
      await _postInstitutionMetaComment(
        institutionId: oldId,
        humanText: '[SFE Governance — Remapped] $oldName remapped to ${replacementInstitution.institutionName} (${replacementInstitution.name}) by $remapUser',
        meta: {
          'institution_name': oldName,
          'workflow_state': 'Remapped',
          'docstatus': 0,
          'is_proposal': 0,
          'is_medrep_submission': 0,
          'remapped_to_id': replacementInstitution.name,
          'remapped_to_name': replacementInstitution.institutionName,
          'rejection_reason': '$remappedTag ($note)',
          'action': 'Remapped by SFE',
          'user': remapUser,
          'role': remapRole,
          'timestamp': remapNow.toIso8601String(),
          'details': '$remappedTag. $note',
        },
      );

      // 2. Update local cached institution
      if (idx >= 0) {
        final old = _cachedInstitutions[idx];
        final updatedAudit = List<InstitutionAuditLogEntry>.from(old.auditTrail);
        updatedAudit.add(
          InstitutionAuditLogEntry(
            timestamp: remapNow,
            user: remapUser,
            role: remapRole,
            action: 'Remapped by SFE',
            details: '$remappedTag. $note',
            snapshot: {
              'original_rejected': old.institutionName,
              'original_id': old.name,
              'replacement': replacementInstitution.institutionName,
              'replacement_id': replacementInstitution.name,
              'note': note,
            },
          ),
        );
        _cachedInstitutions[idx] = old.copyWith(
          workflowState: 'Remapped',
          rejectionReason: '$remappedTag ($note)',
          auditTrail: updatedAudit,
        );
      }

      // 3. Remap across linked HCP Profile Submissions (Server + Cache)
      final Set<String> targetSubNames = {};
      try {
        final rvSubUrl = Uri.parse('$baseUrl/api/method/frappe.desk.reportview.get');
        final rvSubRes = await http.post(
          rvSubUrl,
          headers: _headers,
          body: jsonEncode({
            'doctype': 'HCP Profile Submission',
            'fields': ['`tabHCP Profile Submission`.`name`'],
            'filters': [
              ['HCP Profile Submission Workplaces', 'hcp_workplace', 'in', [oldId, oldName]]
            ],
            'limit_page_length': 500,
          }),
        );
        if (rvSubRes.statusCode == 200) {
          final data = jsonDecode(rvSubRes.body);
          final values = data['message']?['values'] as List?;
          values?.forEach((row) {
            if (row is List && row.isNotEmpty) {
              targetSubNames.add(row[0].toString());
            }
          });
        }
      } catch (_) {}

      for (final s in _cachedSubmissions) {
        if (s.name != null && (s.institution == oldId || s.institution == oldName || s.workplaces.any((w) => w.hcpWorkplace == oldId || w.hcpWorkplace == oldName || w.workplaceName == oldName || w.workplaceName == oldId))) {
          targetSubNames.add(s.name!);
        }
      }

      for (final subName in targetSubNames) {
        try {
          final subGetUrl = Uri.parse('$baseUrl/api/resource/HCP%20Profile%20Submission/${Uri.encodeComponent(subName)}');
          final subGetRes = await http.get(subGetUrl, headers: _headers);
          if (subGetRes.statusCode == 200) {
            final subDoc = jsonDecode(subGetRes.body)['data'] as Map<String, dynamic>;
            final rawWps = (subDoc['table_workplaces'] as List? ?? []).cast<Map<String, dynamic>>();
            bool modifiedWps = false;
            final updatedWpsList = rawWps.map((wp) {
              final wId = (wp['hcp_workplace'] ?? '').toString();
              final wName = (wp['workplace_name'] ?? '').toString();
              if (wId == oldId || wId == oldName || wName == oldName || wName == oldId) {
                modifiedWps = true;
                final copy = Map<String, dynamic>.from(wp);
                copy['hcp_workplace'] = replacementInstitution.name;
                copy['workplace_name'] = replacementInstitution.institutionName;
                copy['city_municipality'] = replacementInstitution.cityMunicipality;
                copy['province_name'] = replacementInstitution.provinceName;
                copy['city_title'] = replacementInstitution.cityMunicipality;
                copy['province_title'] = replacementInstitution.provinceName;
                return copy;
              }
              return wp;
            }).toList();

            final prevRej = (subDoc['rejection_reason'] ?? '').toString();
            final histNote = prevRej.isNotEmpty && !prevRej.contains('History:')
                ? 'History: Previously Rejected ($prevRej) | $remappedTag'
                : (prevRej.contains('History:') ? prevRej : '$remappedTag ($note)');

            final subPutBody = <String, dynamic>{};
            if (modifiedWps) {
              subPutBody['table_workplaces'] = updatedWpsList;
            }
            if (subDoc['institution'] == oldId || subDoc['institution'] == oldName) {
              subPutBody['institution'] = replacementInstitution.name;
            }
            subPutBody['rejection_reason'] = histNote;
            subPutBody['rejected_institution_tag'] = '[REMAPPED: $remappedTag]';

            await http.put(subGetUrl, headers: _headers, body: jsonEncode(subPutBody));
          }
        } catch (e) {
          AppLogger.e('ApiService', 'Error updating submission $subName: $e');
        }
      }

      // Update in-memory submissions
      for (int i = 0; i < _cachedSubmissions.length; i++) {
        final sub = _cachedSubmissions[i];
        final bool hasMatch = (sub.institution != null && (sub.institution == oldId || sub.institution == oldName)) ||
            sub.workplaces.any((w) => w.hcpWorkplace == oldId || w.hcpWorkplace == oldName || w.workplaceName == oldName || w.workplaceName == oldId);
        if (hasMatch) {
          final updatedWps = sub.workplaces.map((w) {
            if (w.hcpWorkplace == oldId || w.hcpWorkplace == oldName || w.workplaceName == oldName || w.workplaceName == oldId) {
              return w.copyWith(
                hcpWorkplace: replacementInstitution.name,
                workplaceName: replacementInstitution.institutionName,
                cityMunicipality: replacementInstitution.cityMunicipality,
                provinceName: replacementInstitution.provinceName,
                regionName: replacementInstitution.regionName,
                workflowState: 'Approved',
                rejectionReason: null,
              );
            }
            return w;
          }).toList();
          _cachedSubmissions[i] = sub.copyWith(
            institution: (sub.institution == oldId || sub.institution == oldName)
                ? replacementInstitution.name
                : sub.institution,
            workplaces: updatedWps,
            rejectionRemarks: remappedTag,
            rejectedInstitutionTag: '[REMAPPED: $remappedTag]',
          );
        }
      }

      // 4. Remap across linked HCP Doctors (Server + Cache)
      final Set<String> targetDocNames = {};
      try {
        final rvDocUrl = Uri.parse('$baseUrl/api/method/frappe.desk.reportview.get');
        final rvDocRes = await http.post(
          rvDocUrl,
          headers: _headers,
          body: jsonEncode({
            'doctype': 'HCP',
            'fields': ['`tabHCP`.`name`'],
            'filters': [
              ['HCP', 'institution', 'in', [oldId, oldName]]
            ],
            'limit_page_length': 500,
          }),
        );
        if (rvDocRes.statusCode == 200) {
          final data = jsonDecode(rvDocRes.body);
          final values = data['message']?['values'] as List?;
          values?.forEach((row) {
            if (row is List && row.isNotEmpty) {
              targetDocNames.add(row[0].toString());
            }
          });
        }
      } catch (_) {}

      for (final d in _cachedDoctors) {
        if (d.name != null && (d.institution == oldId || d.institution == oldName || d.workplaces.any((w) => w.workplace == oldId || w.workplace == oldName))) {
          targetDocNames.add(d.name!);
        }
      }

      for (final docName in targetDocNames) {
        try {
          final docGetUrl = Uri.parse('$baseUrl/api/resource/HCP/${Uri.encodeComponent(docName)}');
          final docGetRes = await http.get(docGetUrl, headers: _headers);
          if (docGetRes.statusCode == 200) {
            final docData = jsonDecode(docGetRes.body)['data'] as Map<String, dynamic>;
            final rawWps = (docData['hcp_workplace'] as List? ?? []).cast<Map<String, dynamic>>();
            bool modifiedWps = false;
            final updatedWpsList = rawWps.map((wp) {
              final wId = (wp['hcp_workplace'] ?? '').toString();
              if (wId == oldId || wId == oldName) {
                modifiedWps = true;
                final copy = Map<String, dynamic>.from(wp);
                copy['hcp_workplace'] = replacementInstitution.name;
                copy['city_municipality'] = replacementInstitution.cityMunicipality;
                copy['province_name'] = replacementInstitution.provinceName;
                return copy;
              }
              return wp;
            }).toList();

            final prevRej = (docData['rejection_reason'] ?? '').toString();
            final histNote = prevRej.isNotEmpty && !prevRej.contains('History:')
                ? 'History: Previously Rejected ($prevRej) | $remappedTag'
                : (prevRej.contains('History:') ? prevRej : '$remappedTag ($note)');

            final docPutBody = <String, dynamic>{};
            if (modifiedWps) {
              docPutBody['hcp_workplace'] = updatedWpsList;
            }
            if (docData['institution'] == oldId || docData['institution'] == oldName) {
              docPutBody['institution'] = replacementInstitution.name;
              docPutBody['institution_name'] = replacementInstitution.institutionName;
            }
            docPutBody['rejection_reason'] = histNote;
            docPutBody['workplace_approval_note'] = histNote;
            docPutBody['rejected_institution_tag'] = '[REMAPPED: $remappedTag]';

            await http.put(docGetUrl, headers: _headers, body: jsonEncode(docPutBody));
          }
        } catch (e) {
          AppLogger.e('ApiService', 'Error updating doctor $docName: $e');
        }
      }

      // Update in-memory doctors
      for (int i = 0; i < _cachedDoctors.length; i++) {
        final doc = _cachedDoctors[i];
        final bool hasMatch = (doc.institution != null && (doc.institution == oldId || doc.institution == oldName)) ||
            doc.workplaces.any((w) => w.workplace == oldId || w.workplace == oldName);
        if (hasMatch) {
          final updatedWps = doc.workplaces.map((w) {
            if (w.workplace == oldId || w.workplace == oldName) {
              return HcpWorkplace(
                workplace: replacementInstitution.name,
                address: replacementInstitution.institutionName,
                cityMunicipality: replacementInstitution.cityMunicipality,
                provinceName: replacementInstitution.provinceName,
                isPrimary: w.isPrimary,
              );
            }
            return w;
          }).toList();
          _cachedDoctors[i] = doc.copyWith(
            workplaces: updatedWps,
            institution: replacementInstitution.name,
            workplaceApprovalNote: remappedTag,
            rejectedInstitutionTag: '[REMAPPED: $remappedTag]',
            rejectionReason: 'History: Previously Rejected | $remappedTag',
          );
        }
      }

      // 5. Remap across linked HCP Accounts (Server + Cache)
      final Set<String> targetAccNames = {};
      try {
        final rvAccUrl = Uri.parse('$baseUrl/api/method/frappe.desk.reportview.get');
        final rvAccRes = await http.post(
          rvAccUrl,
          headers: _headers,
          body: jsonEncode({
            'doctype': 'HCP Account',
            'fields': ['`tabHCP Account`.`name`'],
            'filters': [
              ['HCP Account', 'workplace_id', 'in', [oldId, oldName]]
            ],
            'limit_page_length': 500,
          }),
        );
        if (rvAccRes.statusCode == 200) {
          final data = jsonDecode(rvAccRes.body);
          final values = data['message']?['values'] as List?;
          values?.forEach((row) {
            if (row is List && row.isNotEmpty) {
              targetAccNames.add(row[0].toString());
            }
          });
        }
      } catch (_) {}

      for (final a in _cachedHcpAccounts) {
        if (a.name != null && (a.workplaceId == oldId || a.workplaceId == oldName || a.workplaces.any((w) => w.hcpWorkplace == oldId || w.hcpWorkplace == oldName))) {
          targetAccNames.add(a.name!);
        }
      }

      for (final accName in targetAccNames) {
        try {
          final accGetUrl = Uri.parse('$baseUrl/api/resource/HCP%20Account/${Uri.encodeComponent(accName)}');
          final accGetRes = await http.get(accGetUrl, headers: _headers);
          if (accGetRes.statusCode == 200) {
            final accData = jsonDecode(accGetRes.body)['data'] as Map<String, dynamic>;
            final rawWps = (accData['workplace_info'] as List? ?? []).cast<Map<String, dynamic>>();
            bool modifiedWps = false;
            final updatedWpsList = rawWps.map((wp) {
              final wId = (wp['hcp_workplace'] ?? '').toString();
              if (wId == oldId || wId == oldName) {
                modifiedWps = true;
                final copy = Map<String, dynamic>.from(wp);
                copy['hcp_workplace'] = replacementInstitution.name;
                copy['city_municipality'] = replacementInstitution.cityMunicipality;
                copy['province_name'] = replacementInstitution.provinceName;
                return copy;
              }
              return wp;
            }).toList();

            final prevRej = (accData['rejection_reason'] ?? '').toString();
            final histNote = prevRej.isNotEmpty && !prevRej.contains('History:')
                ? 'History: Previously Rejected ($prevRej) | $remappedTag'
                : (prevRej.contains('History:') ? prevRej : '$remappedTag ($note)');

            final accPutBody = <String, dynamic>{};
            if (modifiedWps) {
              accPutBody['workplace_info'] = updatedWpsList;
            }
            if (accData['workplace_id'] == oldId || accData['workplace_id'] == oldName) {
              accPutBody['workplace_id'] = replacementInstitution.name;
              accPutBody['workplace'] = replacementInstitution.institutionName;
            }
            accPutBody['workplace_approval_note'] = histNote;
            accPutBody['rejection_reason'] = histNote;
            accPutBody['rejected_institution_tag'] = '[REMAPPED: $remappedTag]';

            await http.put(accGetUrl, headers: _headers, body: jsonEncode(accPutBody));
          }
        } catch (e) {
          AppLogger.e('ApiService', 'Error updating account $accName: $e');
        }
      }

      // Update in-memory accounts
      for (int i = 0; i < _cachedHcpAccounts.length; i++) {
        final acc = _cachedHcpAccounts[i];
        final bool hasMatch = (acc.workplaceId != null && (acc.workplaceId == oldId || acc.workplaceId == oldName)) ||
            acc.workplaces.any((w) => w.hcpWorkplace == oldId || w.hcpWorkplace == oldName);
        if (hasMatch) {
          final updatedWps = acc.workplaces.map((w) {
            if (w.hcpWorkplace == oldId || w.hcpWorkplace == oldName) {
              return HcpAccountWorkplace(
                hcpWorkplace: replacementInstitution.name,
                address: replacementInstitution.institutionName,
                cityMunicipality: replacementInstitution.cityMunicipality,
                provinceName: replacementInstitution.provinceName,
                isPrimary: w.isPrimary,
                preferred: w.preferred,
              );
            }
            return w;
          }).toList();
          _cachedHcpAccounts[i] = acc.copyWith(
            workplaceId: (acc.workplaceId == oldId || acc.workplaceId == oldName)
                ? replacementInstitution.name
                : acc.workplaceId,
            workplaces: updatedWps,
            workplaceApprovalNote: remappedTag,
            rejectedInstitutionTag: '[REMAPPED: $remappedTag]',
            rejectionReason: 'History: Previously Rejected | $remappedTag',
          );
        }
      }

      // 6. Persist local cache files
      _institutionsRevision++;
      await _writeToCache(_institutionCacheFile, jsonEncode(_cachedInstitutions.map((e) => e.toJson()).toList()));
      if (_cachedDoctors.isNotEmpty) {
        await _writeToCache('hcp_cache.json', jsonEncode(_cachedDoctors.map((e) => e.toJson()).toList()));
      }
      if (_cachedHcpAccounts.isNotEmpty) {
        await _writeToCache('hcp_accounts_cache.json', jsonEncode(_cachedHcpAccounts.map((e) => e.toJson()).toList()));
      }
      if (_cachedSubmissions.isNotEmpty) {
        await _writeToCache('submissions_cache.json', jsonEncode(_cachedSubmissions.map((e) => e.toJson()).toList()));
      }

      // 7. Notify MedRep of Remapping
      NotificationService.showInstitutionRemappedNotification(
        oldInstitutionName: oldName,
        newInstitutionName: replacementInstitution.institutionName,
        reason: note,
      ).catchError((e) => AppLogger.e('ApiService', 'Notification dispatch failed: $e'));

      notifyListeners();
      fetchInstitutions().catchError((_) => <Institution>[]);
      AppLogger.i('ApiService', 'Successfully remapped rejected institution $oldName ($oldId) to ${replacementInstitution.institutionName}');
      return true;
    } catch (e, st) {
      AppLogger.e('ApiService', 'remapRejectedInstitution error: $e', e, st);
      return false;
    }
  }

  /// Starts 60-second editing lock on an institution when user clicks "Edit"
  void startEditingCooldown(String nameOrId, {String? user}) {
    final idx = _cachedInstitutions.indexWhere((i) => i.name == nameOrId || i.institutionName.toLowerCase() == nameOrId.toLowerCase());
    if (idx >= 0) {
      final old = _cachedInstitutions[idx];
      final editor = user ?? loggedInFullName ?? loggedInEmail ?? 'User';
      _cachedInstitutions[idx] = old.copyWith(
        activeEditingLock: DateTime.now(),
        editingUser: editor,
      );
      notifyListeners();
    }
  }

  /// Clears active editing cooldown on cancel or submit
  void clearEditingCooldown(String nameOrId) {
    final idx = _cachedInstitutions.indexWhere((i) => i.name == nameOrId || i.institutionName.toLowerCase() == nameOrId.toLowerCase());
    if (idx >= 0) {
      final old = _cachedInstitutions[idx];
      _cachedInstitutions[idx] = old.copyWith(
        activeEditingLock: null,
        editingUser: null,
      );
      notifyListeners();
    }
  }

  /// Retrieve list of HCP/Doctors
  /// Retrieve list of HCP/Doctors with multi-tier resilient fallback (permits MedRep & Manager access)
  Future<List<Hcp>> fetchDoctors() async {
    final String cacheKey = 'doctors_$_variantCacheTag';
    if (!_isOffline &&
        listHttpGetOverrideForTesting == null &&
        _cachedDoctors.isNotEmpty &&
        _isCacheFresh(cacheKey, _doctorsCacheTtl)) {
      return _cachedDoctors;
    }
    if (!_isOffline && listHttpGetOverrideForTesting == null) {
      return _coalescedFetch<List<Hcp>>(
        cacheKey,
        () => AppConfig.isDentalApp ? _fetchDentalDoctors() : _fetchGeneralDoctors(),
      );
    }
    if (AppConfig.isDentalApp) {
      return _fetchDentalDoctors();
    }
    return _fetchGeneralDoctors();
  }

  Future<List<Hcp>> _fetchGeneralDoctors() async {
    if (_isOffline) {
      final cache = await _readFromCache('doctors_cache.json');
      if (cache != null) {
        try {
          final List<dynamic> dataList = jsonDecode(cache);
          final list = dataList.map((json) => Hcp.fromJson(json)).toList();
          _cachedDoctors = list;
          return list;
        } catch (_) {}
      }
      return _cachedDoctors;
    }

    // Tier 1: Query HCP doctype with fields=["*"] via REST Resource API (limit_page_length=0 fetches ALL records)
    try {
      final List<dynamic> allFetched = [];
      final url = Uri.parse('$baseUrl/api/resource/HCP?fields=["*"]&limit_page_length=0');
      final response = await http.get(url, headers: _headers).timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        final List<dynamic> dataList = (body['data'] is List) ? body['data'] : [];
        allFetched.addAll(dataList);

        // Resilient auto-paginator: if Frappe server caps single-query response at >= 5000, fetch remaining pages
        if (dataList.length >= 5000) {
          int offset = dataList.length;
          bool hasMore = true;
          while (hasMore) {
            final pageUrl = Uri.parse('$baseUrl/api/resource/HCP?fields=["*"]&limit_start=$offset&limit_page_length=5000');
            final pageResp = await http.get(pageUrl, headers: _headers).timeout(const Duration(seconds: 15));
            if (pageResp.statusCode == 200) {
              final pageBody = jsonDecode(pageResp.body);
              final List<dynamic> pageList = (pageBody['data'] is List) ? pageBody['data'] : [];
              if (pageList.isEmpty) {
                hasMore = false;
              } else {
                allFetched.addAll(pageList);
                offset += pageList.length;
                if (pageList.length < 5000) hasMore = false;
              }
            } else {
              hasMore = false;
            }
          }
        }

        final list = allFetched.map((json) => Hcp.fromJson(json)).toList();
        _cachedDoctors = list;
        _markCacheFresh('doctors_general');
        await _writeToCache('doctors_cache.json', jsonEncode(allFetched));
        return list;
      }
    } catch (e) {
      AppLogger.w('ApiService', 'Tier 1 fetch doctors error: $e');
    }

    // Tier 2: Whitelisted client method with fields=["*"] strictly from HCP DocType
    try {
      final List<dynamic> allFetched = [];
      final clientUrl = Uri.parse(
        '$baseUrl/api/method/frappe.client.get_list?doctype=HCP&fields=["*"]&limit_page_length=0',
      );
      final clientResp = await http.get(clientUrl, headers: _headers).timeout(const Duration(seconds: 15));
      if (clientResp.statusCode == 200) {
        final body = jsonDecode(clientResp.body);
        final List<dynamic> dataList = (body['message'] is List)
            ? body['message']
            : (body['data'] is List ? body['data'] : []);
        allFetched.addAll(dataList);

        if (dataList.length >= 5000) {
          int offset = dataList.length;
          bool hasMore = true;
          while (hasMore) {
            final pageUrl = Uri.parse(
              '$baseUrl/api/method/frappe.client.get_list?doctype=HCP&fields=["*"]&limit_start=$offset&limit_page_length=5000',
            );
            final pageResp = await http.get(pageUrl, headers: _headers).timeout(const Duration(seconds: 15));
            if (pageResp.statusCode == 200) {
              final pageBody = jsonDecode(pageResp.body);
              final List<dynamic> pageList = (pageBody['message'] is List)
                  ? pageBody['message']
                  : (pageBody['data'] is List ? pageBody['data'] : []);
              if (pageList.isEmpty) {
                hasMore = false;
              } else {
                allFetched.addAll(pageList);
                offset += pageList.length;
                if (pageList.length < 5000) hasMore = false;
              }
            } else {
              hasMore = false;
            }
          }
        }

        final list = allFetched.map((json) => Hcp.fromJson(json)).toList();
        _cachedDoctors = list;
        _markCacheFresh('doctors_general');
        await _writeToCache('doctors_cache.json', jsonEncode(allFetched));
        return list;
      }
    } catch (e) {
      AppLogger.w('ApiService', 'Tier 2 client method fetch doctors error: $e');
    }

    // Tier 3: Query HCP doctype with explicit public fields (permlevel 0 safe for MedRep)
    try {
      final List<dynamic> allFetched = [];
      final urlPublic = Uri.parse(
        '$baseUrl/api/resource/HCP?fields=["name","first_name","middle_name","last_name","hcp_full_name","birth_date","hcp_photo","hcp_type","hcp_practice","is_active","profile_last_updated"]&limit_page_length=0',
      );
      final response = await http.get(urlPublic, headers: _headers).timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        final List<dynamic> dataList = (body['data'] is List) ? body['data'] : [];
        allFetched.addAll(dataList);

        if (dataList.length >= 5000) {
          int offset = dataList.length;
          bool hasMore = true;
          while (hasMore) {
            final pageUrl = Uri.parse(
              '$baseUrl/api/resource/HCP?fields=["name","first_name","middle_name","last_name","hcp_full_name","birth_date","hcp_photo","hcp_type","hcp_practice","is_active","profile_last_updated"]&limit_start=$offset&limit_page_length=5000',
            );
            final pageResp = await http.get(pageUrl, headers: _headers).timeout(const Duration(seconds: 15));
            if (pageResp.statusCode == 200) {
              final pageBody = jsonDecode(pageResp.body);
              final List<dynamic> pageList = (pageBody['data'] is List) ? pageBody['data'] : [];
              if (pageList.isEmpty) {
                hasMore = false;
              } else {
                allFetched.addAll(pageList);
                offset += pageList.length;
                if (pageList.length < 5000) hasMore = false;
              }
            } else {
              hasMore = false;
            }
          }
        }

        final list = allFetched.map((json) => Hcp.fromJson(json)).toList();
        _cachedDoctors = list;
        _markCacheFresh('doctors_general');
        await _writeToCache('doctors_cache.json', jsonEncode(allFetched));
        return list;
      }
    } catch (e) {
      AppLogger.w('ApiService', 'Tier 3 fetch doctors error: $e');
    }

    // Tier 4: Whitelisted client method with explicit fields strictly from HCP DocType
    try {
      final List<dynamic> allFetched = [];
      final clientUrl = Uri.parse(
        '$baseUrl/api/method/frappe.client.get_list?doctype=HCP&fields=["name","first_name","middle_name","last_name","hcp_full_name","birth_date","hcp_photo","hcp_type","hcp_practice","is_active"]&limit_page_length=0',
      );
      final clientResp = await http.get(clientUrl, headers: _headers).timeout(const Duration(seconds: 15));
      if (clientResp.statusCode == 200) {
        final body = jsonDecode(clientResp.body);
        final List<dynamic> dataList = (body['message'] is List)
            ? body['message']
            : (body['data'] is List ? body['data'] : []);
        allFetched.addAll(dataList);

        if (dataList.length >= 5000) {
          int offset = dataList.length;
          bool hasMore = true;
          while (hasMore) {
            final pageUrl = Uri.parse(
              '$baseUrl/api/method/frappe.client.get_list?doctype=HCP&fields=["name","first_name","middle_name","last_name","hcp_full_name","birth_date","hcp_photo","hcp_type","hcp_practice","is_active"]&limit_start=$offset&limit_page_length=5000',
            );
            final pageResp = await http.get(pageUrl, headers: _headers).timeout(const Duration(seconds: 15));
            if (pageResp.statusCode == 200) {
              final pageBody = jsonDecode(pageResp.body);
              final List<dynamic> pageList = (pageBody['message'] is List)
                  ? pageBody['message']
                  : (pageBody['data'] is List ? pageBody['data'] : []);
              if (pageList.isEmpty) {
                hasMore = false;
              } else {
                allFetched.addAll(pageList);
                offset += pageList.length;
                if (pageList.length < 5000) hasMore = false;
              }
            } else {
              hasMore = false;
            }
          }
        }

        final list = allFetched.map((json) => Hcp.fromJson(json)).toList();
        _cachedDoctors = list;
        _markCacheFresh('doctors_general');
        await _writeToCache('doctors_cache.json', jsonEncode(allFetched));
        return list;
      }
    } catch (e) {
      AppLogger.w('ApiService', 'Tier 4 fetch doctors error: $e');
    }

    // Tier 5: Cache fallback from previous successful HCP DocType fetches (ONLY WHEN NETWORK / ALL TIERS FAILED)
    final cache = await _readFromCache('doctors_cache.json');
    if (cache != null) {
      try {
        final List<dynamic> dataList = jsonDecode(cache);
        final list = dataList.map((json) => Hcp.fromJson(json)).toList();
        _cachedDoctors = list;
        return list;
      } catch (_) {}
    }

    if (_cachedDoctors.isNotEmpty) return _cachedDoctors;
    return [];
  }

  /// Dynamically resolves all live `Specialization.name` IDs matching
  /// [specialtyGroup] (defaults to `Dental Medicine`) directly from ERPNext,
  /// without hardcoding environment-specific `SPEC-*` IDs.
  Future<List<String>> fetchSpecializationIdsForGroup({
    String specialtyGroup = HcpDentalFilter.dentalMedicineGroup,
  }) async {
    final trimmedGroup = specialtyGroup.trim();
    if (trimmedGroup.isEmpty || trimmedGroup.toLowerCase() == 'all') {
      return const [];
    }

    if (!_isOffline) {
      final encodedFilters = Uri.encodeQueryComponent(
        jsonEncode([
          ['specialty_group', '=', trimmedGroup],
        ]),
      );
      const fieldsParam =
          '["name","specialty","specialty_group","parent_specialization","is_group"]';

      // Tier 1: Direct REST Resource API filtered by specialty_group
      try {
        final url = Uri.parse(
          '$baseUrl/api/resource/Specialization?fields=$fieldsParam&filters=$encodedFilters&limit_page_length=1000',
        );
        final response = await http.get(url, headers: _headers).timeout(const Duration(seconds: 15));
        if (response.statusCode == 200) {
          final body = jsonDecode(response.body);
          final List<dynamic> dataList = (body['data'] is List) ? body['data'] : [];
          final specs = dataList
              .whereType<Map>()
              .map((j) => Specialization.fromJson(Map<String, dynamic>.from(j)))
              .toList();
          if (specs.isNotEmpty) {
            LocationResolver.registerSpecializations(specs);
          }
          return HcpDentalFilter.extractSpecIdsForGroup(specs, trimmedGroup);
        }
      } catch (e) {
        AppLogger.w('ApiService', 'Tier 1 specialization group ID lookup failed: $e');
      }

      // Tier 2: Whitelisted frappe.client.get_list fallback
      try {
        final rpcUrl = Uri.parse(
          '$baseUrl/api/method/frappe.client.get_list?doctype=Specialization&fields=$fieldsParam&filters=$encodedFilters&limit_page_length=1000',
        );
        final rpcResp = await http.get(rpcUrl, headers: _headers).timeout(const Duration(seconds: 15));
        if (rpcResp.statusCode == 200) {
          final body = jsonDecode(rpcResp.body);
          final List<dynamic> dataList = (body['message'] is List)
              ? body['message']
              : (body['data'] is List ? body['data'] : []);
          final specs = dataList
              .whereType<Map>()
              .map((j) => Specialization.fromJson(Map<String, dynamic>.from(j)))
              .toList();
          if (specs.isNotEmpty) {
            LocationResolver.registerSpecializations(specs);
          }
          return HcpDentalFilter.extractSpecIdsForGroup(specs, trimmedGroup);
        }
      } catch (e) {
        AppLogger.w('ApiService', 'Tier 2 specialization group ID lookup failed: $e');
      }
    }

    // Offline / network-error fallback: derive from cached/bundled specializations
    try {
      final allSpecs = await fetchSpecializations();
      return HcpDentalFilter.extractSpecIdsForGroup(allSpecs, trimmedGroup);
    } catch (_) {
      return const [];
    }
  }

  /// Paginated Frappe REST query for `HCP` with an arbitrary [filters] payload
  /// (supporting child-table filters on `HCP Specialties` and `HCP Workplaces`).
  /// Returns `null` if all network tiers fail so callers can trigger fallbacks.
  Future<List<Map<String, dynamic>>?> _fetchRawDoctorsWithFilters(
    List<List<dynamic>> filters, {
    String fieldsJson = '["*"]',
  }) async {
    final encodedFilters = Uri.encodeQueryComponent(jsonEncode(filters));
    final encodedFields = Uri.encodeQueryComponent(fieldsJson);
    const int pageSize = 5000;

    // Tier 1: Direct REST Resource API
    try {
      final List<Map<String, dynamic>> collected = [];
      int offset = 0;
      bool hasMore = true;
      bool succeeded = false;
      while (hasMore) {
        final url = Uri.parse(
          '$baseUrl/api/resource/HCP?fields=$encodedFields&filters=$encodedFilters&limit_start=$offset&limit_page_length=$pageSize',
        );
        final response = await http.get(url, headers: _headers).timeout(const Duration(seconds: 15));
        if (response.statusCode == 200) {
          succeeded = true;
          final body = jsonDecode(response.body);
          final List<dynamic> pageList = (body['data'] is List) ? body['data'] : [];
          for (final item in pageList) {
            if (item is Map) {
              collected.add(Map<String, dynamic>.from(item));
            }
          }
          if (pageList.length < pageSize) {
            hasMore = false;
          } else {
            offset += pageList.length;
          }
        } else {
          hasMore = false;
        }
      }
      if (succeeded) return collected;
    } catch (e) {
      AppLogger.w('ApiService', 'Tier 1 filtered HCP fetch error: $e');
    }

    // Tier 2: Whitelisted frappe.client.get_list method
    try {
      final List<Map<String, dynamic>> collected = [];
      int offset = 0;
      bool hasMore = true;
      bool succeeded = false;
      while (hasMore) {
        final rpcUrl = Uri.parse(
          '$baseUrl/api/method/frappe.client.get_list?doctype=HCP&fields=$encodedFields&filters=$encodedFilters&limit_start=$offset&limit_page_length=$pageSize',
        );
        final response = await http.get(rpcUrl, headers: _headers).timeout(const Duration(seconds: 15));
        if (response.statusCode == 200) {
          succeeded = true;
          final body = jsonDecode(response.body);
          final List<dynamic> pageList = (body['message'] is List)
              ? body['message']
              : (body['data'] is List ? body['data'] : []);
          for (final item in pageList) {
            if (item is Map) {
              collected.add(Map<String, dynamic>.from(item));
            }
          }
          if (pageList.length < pageSize) {
            hasMore = false;
          } else {
            offset += pageList.length;
          }
        } else {
          hasMore = false;
        }
      }
      if (succeeded) return collected;
    } catch (e) {
      AppLogger.w('ApiService', 'Tier 2 filtered HCP fetch error: $e');
    }

    // Tier 3: Permlevel-0 public fields REST fallback (when fields=["*"] was restricted)
    if (fieldsJson == '["*"]') {
      const publicFields =
          '["name","first_name","middle_name","last_name","hcp_full_name","birth_date","prc_number","hcp_photo","hcp_type","hcp_practice","is_active","profile_last_updated"]';
      final encodedPublic = Uri.encodeQueryComponent(publicFields);
      try {
        final List<Map<String, dynamic>> collected = [];
        int offset = 0;
        bool hasMore = true;
        bool succeeded = false;
        while (hasMore) {
          final url = Uri.parse(
            '$baseUrl/api/resource/HCP?fields=$encodedPublic&filters=$encodedFilters&limit_start=$offset&limit_page_length=$pageSize',
          );
          final response = await http.get(url, headers: _headers).timeout(const Duration(seconds: 15));
          if (response.statusCode == 200) {
            succeeded = true;
            final body = jsonDecode(response.body);
            final List<dynamic> pageList = (body['data'] is List) ? body['data'] : [];
            for (final item in pageList) {
              if (item is Map) {
                collected.add(Map<String, dynamic>.from(item));
              }
            }
            if (pageList.length < pageSize) {
              hasMore = false;
            } else {
              offset += pageList.length;
            }
          } else {
            hasMore = false;
          }
        }
        if (succeeded) return collected;
      } catch (e) {
        AppLogger.w('ApiService', 'Tier 3 filtered HCP fetch error: $e');
      }
    }

    return null;
  }

  /// Internal server query executing chunked `HCP Specialties` child-table
  /// lookups plus optional newly imported unprofiled Dental HCP union
  /// (`SPEC-00115` + `NO REGION`). Returns `null` only if every network call failed.
  Future<List<Map<String, dynamic>>?> _fetchRawDoctorsBySpecialtyIds(
    List<String> specialtyIds, {
    bool includeUnprofiledDental = false,
  }) async {
    final chunks = HcpDentalFilter.chunkIds(specialtyIds);
    if (chunks.isEmpty && !includeUnprofiledDental) {
      return const [];
    }

    final List<Map<String, dynamic>> combinedRows = [];
    bool anySucceeded = false;

    for (final chunk in chunks) {
      final filters = HcpDentalFilter.buildSpecialtyChildFilters(chunk);
      if (filters == null) continue;
      final rows = await _fetchRawDoctorsWithFilters(filters);
      if (rows != null) {
        anySucceeded = true;
        combinedRows.addAll(rows);
      }
    }

    if (includeUnprofiledDental) {
      // Attempt direct dual child-table filter first (Frappe v15 native JOIN)
      final combinedUnprofiled = await _fetchRawDoctorsWithFilters(
        HcpDentalFilter.buildUnprofiledDentalCombinedFilters(),
      );
      if (combinedUnprofiled != null) {
        anySucceeded = true;
        combinedRows.addAll(combinedUnprofiled);
      } else {
        // Fallback: intersect two single-child-table queries safely
        final noSpecRows = await _fetchRawDoctorsWithFilters(
          HcpDentalFilter.buildNoSpecialtyFilters(),
          fieldsJson: '["name"]',
        );
        final noRegionRows = await _fetchRawDoctorsWithFilters(
          HcpDentalFilter.buildNoRegionWorkplaceFilters(),
        );
        if (noSpecRows != null && noRegionRows != null) {
          anySucceeded = true;
          final noSpecNameSet = noSpecRows
              .map((r) => (r['name'] ?? '').toString().trim().toLowerCase())
              .where((n) => n.isNotEmpty)
              .toSet();
          for (final docRow in noRegionRows) {
            final name = (docRow['name'] ?? '').toString().trim().toLowerCase();
            if (name.isNotEmpty && noSpecNameSet.contains(name)) {
              combinedRows.add(docRow);
            }
          }
        }
      }
    }

    if (!anySucceeded) return null;
    return HcpDentalFilter.deduplicateDoctorJsonRows(combinedRows);
  }

  /// Queries `HCP` records linked to [specialtyIds] via the ERPNext
  /// `HCP Specialties` child table (and optionally unions newly imported
  /// unprofiled Dental HCPs matching `SPEC-00115` + `NO REGION`).
  Future<List<Hcp>> fetchDoctorsBySpecialtyIds(
    List<String> specialtyIds, {
    bool includeUnprofiledDental = false,
  }) async {
    final chunks = HcpDentalFilter.chunkIds(specialtyIds);
    if (chunks.isEmpty && !includeUnprofiledDental) {
      return const [];
    }

    if (!_isOffline) {
      final rawRows = await _fetchRawDoctorsBySpecialtyIds(
        specialtyIds,
        includeUnprofiledDental: includeUnprofiledDental,
      );
      if (rawRows != null) {
        return rawRows.map((json) => Hcp.fromJson(json)).toList();
      }
    }

    // Offline or network-failure fallback against local caches
    List<Hcp> fallbackPool = _cachedDoctors;
    if (fallbackPool.isEmpty) {
      final cache = (AppConfig.isDentalApp
              ? await _readFromCache('dental_doctors_cache.json')
              : null) ??
          await _readFromCache('doctors_cache.json');
      if (cache != null) {
        try {
          final List<dynamic> dataList = jsonDecode(cache);
          fallbackPool = dataList
              .whereType<Map>()
              .map((j) => Hcp.fromJson(Map<String, dynamic>.from(j)))
              .toList();
        } catch (_) {}
      }
    }
    return HcpDentalFilter.filterLocalDoctors(
      fallbackPool,
      targetSpecIds: specialtyIds,
      includeUnprofiledDental: includeUnprofiledDental,
    );
  }

  /// Dedicated 2-step server-side Dental HCP loader used automatically when
  /// `AppConfig.isDentalApp == true`:
  /// 1. Dynamically fetches `Specialization` IDs where `specialty_group == "Dental Medicine"`.
  /// 2. Queries `HCP` via `HCP Specialties` child-table filter + unions newly
  ///    imported unprofiled Dental HCPs (`SPEC-00115` + `NO REGION`).
  Future<List<Hcp>> _fetchDentalDoctors() async {
    const String dentalCacheFile = 'dental_doctors_cache.json';

    if (_isOffline) {
      final dentalCache = await _readFromCache(dentalCacheFile);
      if (dentalCache != null) {
        try {
          final List<dynamic> dataList = jsonDecode(dentalCache);
          final list = dataList
              .whereType<Map>()
              .map((j) => Hcp.fromJson(Map<String, dynamic>.from(j)))
              .toList();
          _cachedDoctors = list;
          return list;
        } catch (_) {}
      }
      final dentalSpecIds = await fetchSpecializationIdsForGroup(
        specialtyGroup: HcpDentalFilter.dentalMedicineGroup,
      );
      final filtered = HcpDentalFilter.filterLocalDoctors(
        _cachedDoctors,
        targetSpecIds: dentalSpecIds,
        includeUnprofiledDental: true,
      );
      if (filtered.isNotEmpty) return filtered;
      return _cachedDoctors;
    }

    // Step 1: Dynamically resolve live Dental Medicine Specialization IDs
    final dentalSpecIds = await fetchSpecializationIdsForGroup(
      specialtyGroup: HcpDentalFilter.dentalMedicineGroup,
    );

    // Step 2: Query ERPNext HCP via child-table filters + unprofiled Dental union
    final rawRows = await _fetchRawDoctorsBySpecialtyIds(
      dentalSpecIds,
      includeUnprofiledDental: true,
    );
    if (rawRows != null) {
      final list = rawRows.map((json) => Hcp.fromJson(json)).toList();
      _cachedDoctors = list;
      _markCacheFresh('doctors_dental');
      await _writeToCache(dentalCacheFile, jsonEncode(rawRows));
      return list;
    }

    // Offline / resilience cache fallback when server is unreachable
    final dentalCache = await _readFromCache(dentalCacheFile);
    if (dentalCache != null) {
      try {
        final List<dynamic> dataList = jsonDecode(dentalCache);
        final list = dataList
            .whereType<Map>()
            .map((j) => Hcp.fromJson(Map<String, dynamic>.from(j)))
            .toList();
        _cachedDoctors = list;
        return list;
      } catch (_) {}
    }

    if (_cachedDoctors.isNotEmpty) return _cachedDoctors;
    return [];
  }

  /// Fetch full details of a specific Doctor (HCP) including child tables
  Future<Hcp> fetchDoctorDetail(String name) async {
    // Fast offline lookup directly from primed masterlist cache (preserves all child tables)
    if (_isOffline) {
      final cachedMatch = _cachedDoctors
          .where((d) =>
              d.name == name ||
              d.fullName.toLowerCase() == name.toLowerCase())
          .firstOrNull;
      if (cachedMatch != null) return cachedMatch;
      final cachedJson = (AppConfig.isDentalApp
              ? await _readFromCache('dental_doctors_cache.json')
              : null) ??
          await _readFromCache('doctors_cache.json');
      if (cachedJson != null) {
        try {
          final List<dynamic> dataList = jsonDecode(cachedJson);
          for (final item in dataList) {
            if (item is Map) {
              final doc = Hcp.fromJson(Map<String, dynamic>.from(item));
              if (doc.name == name || doc.fullName.toLowerCase() == name.toLowerCase()) {
                return doc;
              }
            }
          }
        } catch (_) {}
      }
    }

    final url = Uri.parse(
      '$baseUrl/api/resource/HCP/${Uri.encodeComponent(name)}',
    );
    if (!_isOffline) {
      try {
        final response = await http.get(url, headers: _headers).timeout(const Duration(seconds: 15));
        if (response.statusCode == 200) {
          final body = jsonDecode(response.body);
          return Hcp.fromJson(body['data']);
        }
      } catch (e) {
        AppLogger.d('ApiService', 'Fetch doctor detail direct error: $e');
      }

      // Try fallback via frappe.client.get
      try {
        final fallbackUrl = Uri.parse(
          '$baseUrl/api/method/frappe.client.get?doctype=HCP&name=${Uri.encodeComponent(name)}',
        );
        final resp = await http.get(fallbackUrl, headers: _headers).timeout(const Duration(seconds: 15));
        if (resp.statusCode == 200) {
          final body = jsonDecode(resp.body);
          final data = body['message'] ?? body['data'];
          if (data != null) return Hcp.fromJson(data);
        }
      } catch (_) {}
    }

    // Fallback to in-memory cached doctors before falling back to HCP Account summary
    final cachedFallback = _cachedDoctors
        .where((d) => d.name == name || d.fullName.toLowerCase() == name.toLowerCase())
        .firstOrNull;
    if (cachedFallback != null) return cachedFallback;

    // Try fallback via HCP Account
    try {
      final accounts = await fetchHcpAccounts();
      final matched = accounts.firstWhere(
        (a) => a.hcp == name || a.name == name || (a.hcpName != null && a.hcpName!.toLowerCase() == name.toLowerCase()),
      );
      return Hcp(
        name: matched.hcp ?? matched.name,
        firstName: matched.hcpName ?? 'Doctor',
        lastName: '',
        hcpFullName: matched.hcpName,
        hcpType: 'Resident',
        hcpPractice: 'Both',
        specialties: matched.specialties.map((s) => HcpSpecialty(hcpSpecialty: s.hcpSpecialty, subSpecialty: s.subSpecialty, isPrimary: s.preferred)).toList(),
        workplaces: matched.workplaces.map((w) => HcpWorkplace(workplace: w.hcpWorkplace, cityMunicipality: w.cityMunicipality, provinceName: w.provinceName, address: w.address, isPrimary: w.preferred)).toList(),
        contacts: matched.contacts.map((c) => HcpContact(contactNumber: c.contactNumber, emailAddress: c.emailAddress, isPrimary: c.preferred)).toList(),
      );
    } catch (_) {}

    throw Exception('Failed to load doctor details: $name');
  }

  /// Create a new HCP/Doctor record
  Future<Hcp> createDoctor(Hcp hcp) async {
    final url = Uri.parse('$baseUrl/api/resource/HCP');
    try {
      final payload = hcp.toJson();

      final fullNameParts = [
        if (hcp.firstName.trim().isNotEmpty) hcp.firstName.trim(),
        if (hcp.middleName != null && hcp.middleName!.trim().isNotEmpty && hcp.middleName!.trim() != '-') hcp.middleName!.trim(),
        if (hcp.lastName.trim().isNotEmpty) hcp.lastName.trim(),
      ].join(' ');

      final effectiveName = (hcp.hcpFullName != null && hcp.hcpFullName!.trim().isNotEmpty && !hcp.hcpFullName!.trim().startsWith('HCP-'))
          ? hcp.hcpFullName!.trim()
          : (fullNameParts.isNotEmpty ? fullNameParts : '${hcp.firstName.trim()} ${hcp.lastName.trim()}'.trim());

      payload['first_name'] = hcp.firstName.trim();
      payload['middle_name'] = (hcp.middleName != null && hcp.middleName!.trim().isNotEmpty && hcp.middleName!.trim() != '-')
          ? hcp.middleName!.trim()
          : '-';
      payload['last_name'] = hcp.lastName.trim();
      payload['hcp_full_name'] = effectiveName;
      payload['full_name'] = effectiveName;
      payload['doctor_name'] = effectiveName;
      payload['hcp_name'] = effectiveName;
      payload['name_of_doctor'] = effectiveName;
      payload['is_active'] = hcp.isActive ? 1 : 0;
      if (payload['birth_date'] == null || payload['birth_date'].toString().trim().isEmpty) {
        payload.remove('birth_date');
      }
      if (payload['prc_number'] == null || payload['prc_number'].toString().trim().isEmpty) {
        payload.remove('prc_number');
      }

      // Map hcp_type Link field to valid ERPNext key
      final rawType = (payload['hcp_type'] ?? hcp.hcpType ?? '').toString().trim();
      if (rawType.toLowerCase().contains('consultant') || rawType == 'HCP-TYPE-01') {
        payload['hcp_type'] = 'HCP-TYPE-01';
      } else if (rawType.toLowerCase().contains('resident') || rawType == 'HCP-TYPE-02') {
        payload['hcp_type'] = 'HCP-TYPE-02';
      } else if (rawType.toLowerCase().contains('fellow') || rawType == 'HCP-TYPE-03') {
        payload['hcp_type'] = 'HCP-TYPE-03';
      } else {
        payload['hcp_type'] = rawType.isNotEmpty ? rawType : 'HCP-TYPE-01';
      }

      // Map hcp_practice field dynamically (never reject valid ERPNext options like Pending / Not Applicable)
      final rawPractice = (payload['hcp_practice'] ?? hcp.hcpPractice ?? '').toString().trim();
      payload['hcp_practice'] = HcpPracticeResolver.resolveValidPractice(
        rawPractice,
        allowedOptions: _cachedPracticeOptionsByDoctype['HCP'] ?? _cachedHcpPracticeOptions,
        fallback: 'Prescribing',
      );

      // Handle doctor photo upload if base64
      if (payload['hcp_photo'] != null) {
        final hp = payload['hcp_photo'].toString().trim();
        if (hp.startsWith('data:') || hp.length > 200) {
          try {
            Uint8List? rawBytes;
            if (hp.contains(',')) {
              rawBytes = base64Decode(hp.split(',').last.trim());
            } else {
              rawBytes = base64Decode(hp.trim());
            }
            final uploadedUrl = await uploadFile(
              bytes: rawBytes,
              filename: 'hcp_${DateTime.now().millisecondsSinceEpoch}.jpg',
              doctype: 'HCP',
            );
            if (uploadedUrl != null && uploadedUrl.isNotEmpty) {
              payload['hcp_photo'] = uploadedUrl;
              payload['image'] = uploadedUrl;
              payload['photo'] = uploadedUrl;
            } else {
              payload.remove('hcp_photo');
              payload.remove('image');
              payload.remove('photo');
            }
          } catch (e) {
            AppLogger.d('ApiService', 'Could not upload doctor hcp_photo: $e');
            payload.remove('hcp_photo');
            payload.remove('image');
            payload.remove('photo');
          }
        } else {
          payload['image'] = hp;
          payload['photo'] = hp;
        }
      }
      
      // Ensure hcp_specialty Link fields map to valid ERPNext Specialization primary keys
      final specs = await fetchSpecializations().catchError((_) => <Specialization>[]);
      final List<Map<String, dynamic>> cleanSpecs = [];
      if (payload['hcp_specialty'] is List && (payload['hcp_specialty'] as List).isNotEmpty) {
        for (var item in (payload['hcp_specialty'] as List)) {
          if (item is Map<String, dynamic>) {
            final map = Map<String, dynamic>.from(item);
            final rawSpec = (map['hcp_specialty'] ?? map['specialty'] ?? '').toString().trim();
            if (rawSpec.isNotEmpty) {
              final specId = LocationResolver.resolveSpecialtyId(rawSpec, specs.isNotEmpty ? specs : null);
              map['hcp_specialty'] = specId.isNotEmpty ? specId : 'SPEC-00001';
              map['specialty'] = specId.isNotEmpty ? specId : 'SPEC-00001';
            }
            final rawSub = (map['sub_specialty'] ?? '').toString().trim();
            if (rawSub.isNotEmpty && rawSub != 'None' && rawSub != '-') {
              final subId = LocationResolver.resolveSpecialtyId(rawSub, specs.isNotEmpty ? specs : null);
              map['sub_specialty'] = subId.isNotEmpty ? subId : null;
            } else {
              map.remove('sub_specialty');
            }
            final isPref = (map['is_primary'] == 1 || map['is_primary'] == true ||
                map['primary'] == 1 || map['primary'] == true ||
                map['preferred'] == 1 || map['preferred'] == true ||
                map['is_preferred'] == 1 || map['is_preferred'] == true);
            map['is_primary'] = isPref ? 1 : 0;
            map['preferred'] = isPref ? 1 : 0;
            cleanSpecs.add(map);
          }
        }
      }
      if (cleanSpecs.isEmpty) {
        cleanSpecs.add({'hcp_specialty': 'SPEC-00001', 'is_primary': 1, 'preferred': 1});
      }
      payload['hcp_specialty'] = cleanSpecs;

      // Ensure hcp_workplace Link fields map to valid ERPNext Institution primary keys
      final insts = await fetchInstitutions().catchError((_) => <Institution>[]);
      final psgc = await fetchPsgcLocations().catchError((_) => <PsgcLocation>[]);
      final List<Map<String, dynamic>> cleanWps = [];
      if (payload['hcp_workplace'] is List && (payload['hcp_workplace'] as List).isNotEmpty) {
        for (var item in (payload['hcp_workplace'] as List)) {
          if (item is Map<String, dynamic>) {
            final map = Map<String, dynamic>.from(item);
            final rawWp = (map['hcp_workplace'] ?? map['workplace'] ?? map['address'] ?? map['workplace_name'] ?? '').toString().trim();
            final rawProv = (map['province_name'] ?? map['province'] ?? '').toString().trim();
            final rawCity = (map['city_municipality'] ?? map['city'] ?? '').toString().trim();

            final resolvedLoc = LocationResolver.resolveCompleteWorkplaceLocation(
              institutionIdOrName: rawWp,
              cityIdOrName: rawCity,
              provinceIdOrName: rawProv,
              institutions: insts,
              dynamicLocations: psgc,
            );

            final isPref = (map['is_primary'] == 1 || map['is_primary'] == true ||
                map['primary'] == 1 || map['primary'] == true ||
                map['preferred'] == 1 || map['preferred'] == true ||
                map['is_preferred'] == 1 || map['is_preferred'] == true);

            cleanWps.add({
              'hcp_workplace': resolvedLoc.workplaceId,
              'workplace': resolvedLoc.workplaceId,
              'province_name': resolvedLoc.provinceId,
              'city_municipality': resolvedLoc.cityId,
              'is_primary': isPref ? 1 : 0,
              'primary': isPref ? 1 : 0,
              'preferred': isPref ? 1 : 0,
              'is_preferred': isPref ? 1 : 0,
            });
          }
        }
      }
      if (cleanWps.isEmpty) {
        final fallbackInst = _defaultFallbackInstitutionId();
        cleanWps.add({
          'hcp_workplace': fallbackInst,
          'workplace': fallbackInst,
          'province_name': '1380600000',
          'city_municipality': '1380608000',
          'is_primary': 1,
          'preferred': 1,
        });
      }
      payload['hcp_workplace'] = cleanWps;

      // Ensure parent level region_name, province_name, city_municipality, institution are NEVER blank!
      if (cleanWps.isNotEmpty) {
        final prefMap = cleanWps.firstWhere((w) => w['is_primary'] == 1, orElse: () => cleanWps.first);
        if (payload['institution'] == null || payload['institution'].toString().trim().isEmpty) {
          payload['institution'] = prefMap['hcp_workplace'];
        }
        if (payload['province_name'] == null || payload['province_name'].toString().trim().isEmpty) {
          payload['province_name'] = prefMap['province_name'];
        }
        if (payload['city_municipality'] == null || payload['city_municipality'].toString().trim().isEmpty) {
          payload['city_municipality'] = prefMap['city_municipality'];
        }
        if (payload['region_name'] == null || payload['region_name'].toString().trim().isEmpty) {
          final reg = LocationResolver.resolveRegionFromProvince(prefMap['province_name']);
          final regId = LocationResolver.resolveRegionId(reg);
          payload['region_name'] = regId.isNotEmpty ? regId : '1300000000';
        }
      }

      // Ensure contacts are properly structured
      if (payload['contacts'] is List) {
        final List<Map<String, dynamic>> cleanContacts = [];
        for (var item in (payload['contacts'] as List)) {
          if (item is Map<String, dynamic>) {
            final num = (item['contact_number'] ?? item['phone'] ?? item['mobile'] ?? '').toString().trim();
            final em = (item['email_address'] ?? item['email'] ?? '').toString().trim();
            if (num.isNotEmpty || em.isNotEmpty) {
              cleanContacts.add({
                if (num.isNotEmpty) 'contact_number': num,
                if (em.isNotEmpty) 'email_address': em,
                'is_primary': (item['is_primary'] == 1 || item['preferred'] == 1 || item['primary'] == true) ? 1 : 0,
              });
            }
          }
        }
        if (cleanContacts.isNotEmpty) {
          payload['contacts'] = cleanContacts;
          payload['contact_info'] = cleanContacts;
          payload['hcp_contact_info'] = cleanContacts;
        }
      }

      // Log the payload for debugging
      AppLogger.d('ApiService', '[createDoctor] Sending payload to /api/resource/HCP');
      AppLogger.d('ApiService', '[createDoctor] first_name=${payload['first_name']}, last_name=${payload['last_name']}, hcp_type=${payload['hcp_type']}');
      AppLogger.d('ApiService', '[createDoctor] specialties count=${(payload['hcp_specialty'] as List?)?.length ?? 0}');
      AppLogger.d('ApiService', '[createDoctor] workplaces count=${(payload['hcp_workplace'] as List?)?.length ?? 0}');

      final response = await http.post(
        url,
        headers: _headers,
        body: jsonEncode(payload),
      );
      AppLogger.d('ApiService', '[createDoctor] POST /api/resource/HCP status=${response.statusCode}');
      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        AppLogger.d('ApiService', '[createDoctor] Doctor created: ${body['data']?['name']}');
        return Hcp.fromJson(body['data']);
      } else {
        AppLogger.d('ApiService', '[createDoctor] POST failed: ${response.body.length > 300 ? response.body.substring(0, 300) : response.body}');
        
        // Fallback 1: Try frappe.client.insert RPC method
        final rpcUrl = Uri.parse('$baseUrl/api/method/frappe.client.insert');
        final rpcResp = await http.post(
          rpcUrl,
          headers: _headers,
          body: jsonEncode({
            'doc': {
              'doctype': 'HCP',
              ...payload,
            }
          }),
        );
        AppLogger.d('ApiService', '[createDoctor] RPC insert status=${rpcResp.statusCode}');
        if (rpcResp.statusCode == 200) {
          final rpcBody = jsonDecode(rpcResp.body);
          final docData = rpcBody['message'] ?? rpcBody['data'];
          if (docData != null && docData is Map<String, dynamic>) {
            AppLogger.d('ApiService', '[createDoctor] Doctor created via RPC: ${docData['name']}');
            invalidateResourceCaches(doctors: true);
            return Hcp.fromJson(docData);
          }
        }

        // Fallback 2: If child table validation failed, try with minimal mandatory fields
        AppLogger.d('ApiService', '[createDoctor] Retrying with minimal clean fields...');
        final minimalPayload = {
          'first_name': payload['first_name'],
          'middle_name': payload['middle_name'] ?? '-',
          'last_name': payload['last_name'],
          'hcp_full_name': payload['hcp_full_name'],
          'hcp_type': payload['hcp_type'] ?? 'HCP-TYPE-01',
          'hcp_practice': payload['hcp_practice'] ?? 'Prescribing',
          'is_active': 1,
          'hcp_specialty': [
            {'hcp_specialty': cleanSpecs.first['hcp_specialty'] ?? 'SPEC-00001', 'is_primary': 1}
          ],
          'hcp_workplace': [
            {'hcp_workplace': cleanWps.first['hcp_workplace'] ?? _defaultFallbackInstitutionId(), 'is_primary': 1}
          ],
        };

        final minResp = await http.post(
          url,
          headers: _headers,
          body: jsonEncode(minimalPayload),
        ).timeout(const Duration(seconds: 12));
        if (minResp.statusCode == 200) {
          final minBody = jsonDecode(minResp.body);
          AppLogger.d('ApiService', '[createDoctor] Doctor created via minimal payload: ${minBody['data']?['name']}');
          invalidateResourceCaches(doctors: true);
          return Hcp.fromJson(minBody['data']);
        }

        final minRpcResp = await http.post(
          rpcUrl,
          headers: _headers,
          body: jsonEncode({
            'doc': {
              'doctype': 'HCP',
              ...minimalPayload,
            }
          }),
        );
        if (minRpcResp.statusCode == 200) {
          final minRpcBody = jsonDecode(minRpcResp.body);
          final docData = minRpcBody['message'] ?? minRpcBody['data'];
          if (docData != null && docData is Map<String, dynamic>) {
            AppLogger.d('ApiService', '[createDoctor] Doctor created via minimal RPC: ${docData['name']}');
            return Hcp.fromJson(docData);
          }
        }

        throw Exception('Failed to create doctor: HTTP ${response.statusCode} - ${response.body}');
      }
    } catch (e) {
      AppLogger.d('ApiService', '[createDoctor] Error: $e');
      rethrow;
    }
  }

  /// Update an existing HCP/Doctor record
  Future<Hcp> updateDoctor(String name, Hcp hcp) async {
    final isAlreadyLocked = _inFlightHcpIds.contains(name);
    if (!isAlreadyLocked) {
      _inFlightHcpIds.add(name);
    }
    final url = Uri.parse(
      '$baseUrl/api/resource/HCP/${Uri.encodeComponent(name)}',
    );
    try {
      final payload = hcp.toJson();
      final fullNameParts = [
        if (hcp.firstName.trim().isNotEmpty) hcp.firstName.trim(),
        if (hcp.middleName != null && hcp.middleName!.trim().isNotEmpty && hcp.middleName!.trim() != '-') hcp.middleName!.trim(),
        if (hcp.lastName.trim().isNotEmpty) hcp.lastName.trim(),
      ].join(' ');

      final effectiveName = (hcp.hcpFullName != null && hcp.hcpFullName!.trim().isNotEmpty && !hcp.hcpFullName!.trim().startsWith('HCP-'))
          ? hcp.hcpFullName!.trim()
          : (fullNameParts.isNotEmpty ? fullNameParts : '${hcp.firstName.trim()} ${hcp.lastName.trim()}'.trim());

      payload['first_name'] = hcp.firstName.trim();
      payload['middle_name'] = (hcp.middleName != null && hcp.middleName!.trim().isNotEmpty && hcp.middleName!.trim() != '-') ? hcp.middleName!.trim() : '-';
      payload['last_name'] = hcp.lastName.trim();
      payload['hcp_full_name'] = effectiveName;
      payload['full_name'] = effectiveName;
      payload['doctor_name'] = effectiveName;
      payload['hcp_name'] = effectiveName;
      payload['name_of_doctor'] = effectiveName;

      // Ensure hcp_type Link ID is valid
      final rawType = (payload['hcp_type'] ?? hcp.hcpType).toString().trim();
      if (rawType.toLowerCase().contains('consultant') || rawType == 'HCP-TYPE-01') {
        payload['hcp_type'] = 'HCP-TYPE-01';
      } else if (rawType.toLowerCase().contains('resident') || rawType == 'HCP-TYPE-02') {
        payload['hcp_type'] = 'HCP-TYPE-02';
      } else if (rawType.toLowerCase().contains('fellow') || rawType == 'HCP-TYPE-03') {
        payload['hcp_type'] = 'HCP-TYPE-03';
      } else if (rawType.isNotEmpty) {
        payload['hcp_type'] = rawType;
      }

      // Preserve exact live ERPNext hcp_practice Select value (e.g. Dispensing, Prescribing, Both, Pending, Not Applicable)
      final rawPractice = (payload['hcp_practice'] ?? hcp.hcpPractice).toString().trim();
      if (rawPractice.isNotEmpty) {
        payload['hcp_practice'] = HcpPracticeResolver.resolveValidPractice(
          rawPractice,
          allowedOptions: _cachedPracticeOptionsByDoctype['HCP'] ?? _cachedHcpPracticeOptions,
          fallback: 'Prescribing',
        );
      }

      // Handle doctor photo upload if base64
      if (payload['hcp_photo'] != null) {
        final hp = payload['hcp_photo'].toString().trim();
        if (hp.startsWith('data:') || hp.length > 200) {
          try {
            Uint8List? rawBytes;
            if (hp.contains(',')) {
              rawBytes = base64Decode(hp.split(',').last.trim());
            } else {
              rawBytes = base64Decode(hp.trim());
            }
            final uploadedUrl = await uploadFile(
              bytes: rawBytes,
              filename: 'hcp_${DateTime.now().millisecondsSinceEpoch}.jpg',
              doctype: 'HCP',
              docname: name,
            );
            if (uploadedUrl != null && uploadedUrl.isNotEmpty) {
              payload['hcp_photo'] = uploadedUrl;
              payload['image'] = uploadedUrl;
              payload['photo'] = uploadedUrl;
            } else {
              payload.remove('hcp_photo');
              payload.remove('image');
              payload.remove('photo');
            }
          } catch (e) {
            AppLogger.d('ApiService', 'Could not upload doctor hcp_photo: $e');
            payload.remove('hcp_photo');
            payload.remove('image');
            payload.remove('photo');
          }
        } else {
          payload['image'] = hp;
          payload['photo'] = hp;
        }
      }

      // Ensure hcp_specialty Link fields map to valid ERPNext Specialization primary keys
      if (payload['hcp_specialty'] is List && (payload['hcp_specialty'] as List).isNotEmpty) {
        final specs = await fetchSpecializations().catchError((_) => <Specialization>[]);
        final List<Map<String, dynamic>> cleanSpecs = [];
        for (var item in (payload['hcp_specialty'] as List)) {
          if (item is Map<String, dynamic>) {
            final map = Map<String, dynamic>.from(item);
            final rawSpec = (map['hcp_specialty'] ?? map['specialty'] ?? '').toString().trim();
            if (rawSpec.isNotEmpty) {
              final specId = LocationResolver.resolveSpecialtyId(rawSpec, specs.isNotEmpty ? specs : null);
              map['hcp_specialty'] = specId.isNotEmpty ? specId : 'SPEC-00001';
              map['specialty'] = specId.isNotEmpty ? specId : 'SPEC-00001';
            }
            final rawSub = (map['sub_specialty'] ?? '').toString().trim();
            if (rawSub.isNotEmpty && rawSub != 'None' && rawSub != '-') {
              final subId = LocationResolver.resolveSpecialtyId(rawSub, specs.isNotEmpty ? specs : null);
              map['sub_specialty'] = subId.isNotEmpty ? subId : null;
            } else {
              map.remove('sub_specialty');
            }
            cleanSpecs.add(map);
          }
        }
        payload['hcp_specialty'] = cleanSpecs;
      }
      if (payload['birth_date'] == null || payload['birth_date'].toString().trim().isEmpty) {
        payload.remove('birth_date');
      }
      if (payload['prc_number'] == null || payload['prc_number'].toString().trim().isEmpty) {
        payload.remove('prc_number');
      }

      // Ensure hcp_workplace Link fields map to valid ERPNext Institution primary keys
      if (payload['hcp_workplace'] is List && (payload['hcp_workplace'] as List).isNotEmpty) {
        final insts = await fetchInstitutions().catchError((_) => <Institution>[]);
        final psgc = await fetchPsgcLocations().catchError((_) => <PsgcLocation>[]);
        final List<Map<String, dynamic>> cleanWps = [];
        for (var item in (payload['hcp_workplace'] as List)) {
          if (item is Map<String, dynamic>) {
            final map = Map<String, dynamic>.from(item);
            final rawWp = (map['hcp_workplace'] ?? map['workplace'] ?? map['address'] ?? map['workplace_name'] ?? '').toString().trim();
            final rawProv = (map['province_name'] ?? map['province'] ?? '').toString().trim();
            final rawCity = (map['city_municipality'] ?? map['city'] ?? '').toString().trim();

            final resolvedLoc = LocationResolver.resolveCompleteWorkplaceLocation(
              institutionIdOrName: rawWp,
              cityIdOrName: rawCity,
              provinceIdOrName: rawProv,
              institutions: insts,
              dynamicLocations: psgc,
            );

            cleanWps.add({
              'hcp_workplace': resolvedLoc.workplaceId,
              'workplace': resolvedLoc.workplaceId,
              'province_name': resolvedLoc.provinceId,
              'city_municipality': resolvedLoc.cityId,
              'is_primary': map['is_primary'] == 1 ? 1 : 0,
              'preferred': map['preferred'] == 1 ? 1 : 0,
            });
          }
        }
        payload['hcp_workplace'] = cleanWps;

        // Ensure parent level region_name, province_name, city_municipality, institution are NEVER blank!
        if (cleanWps.isNotEmpty) {
          final prefMap = cleanWps.firstWhere((w) => w['is_primary'] == 1, orElse: () => cleanWps.first);
          if (payload['institution'] == null || payload['institution'].toString().trim().isEmpty) {
            payload['institution'] = prefMap['hcp_workplace'];
          }
          if (payload['province_name'] == null || payload['province_name'].toString().trim().isEmpty) {
            payload['province_name'] = prefMap['province_name'];
          }
          if (payload['city_municipality'] == null || payload['city_municipality'].toString().trim().isEmpty) {
            payload['city_municipality'] = prefMap['city_municipality'];
          }
          if (payload['region_name'] == null || payload['region_name'].toString().trim().isEmpty) {
            final reg = LocationResolver.resolveRegionFromProvince(prefMap['province_name']);
            final regId = LocationResolver.resolveRegionId(reg);
            payload['region_name'] = regId.isNotEmpty ? regId : '1300000000';
          }
        }
      }

      final response = await http.put(
        url,
        headers: _headers,
        body: jsonEncode(payload),
      ).timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        return Hcp.fromJson(body['data']);
      } else {
        // Fallback: Try frappe.client.save RPC method
        final rpcUrl = Uri.parse('$baseUrl/api/method/frappe.client.save');
        final rpcResp = await http.post(
          rpcUrl,
          headers: _headers,
          body: jsonEncode({
            'doc': {
              'doctype': 'HCP',
              'name': name,
              ...payload,
            }
          }),
        ).timeout(const Duration(seconds: 15));
        if (rpcResp.statusCode == 200) {
          final rpcBody = jsonDecode(rpcResp.body);
          final docData = rpcBody['message'] ?? rpcBody['data'];
          if (docData != null && docData is Map<String, dynamic>) {
            return Hcp.fromJson(docData);
          }
        }
        throw Exception('Failed to update doctor: HTTP ${response.statusCode} - ${response.body}');
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Update doctor error: $e');
      rethrow;
    } finally {
      invalidateResourceCaches(doctors: true);
      if (!isAlreadyLocked) {
        _inFlightHcpIds.remove(name);
      }
    }
  }

  /// Applies monthly auto-rollover on a list of HCP Accounts.
  /// For any doctor account that was active in a prior month (and not archived),
  /// if they do not yet have an account for the target current month, this automatically
  /// carries them forward into the current month without modifying past archived cycles.
  List<HcpAccount> applyMonthlyAutoRollover(
    List<HcpAccount> rawAccounts, {
    DateTime? referenceDate,
    bool persistToServer = true,
  }) {
    if (rawAccounts.isEmpty) return rawAccounts;
    final now = referenceDate ?? DateTime.now();
    final targetMonthStart = DateTime(now.year, now.month, 1);
    final targetValidFrom = HcpAccount.calculateMonthValidFrom(now);

    // Group accounts by doctor ID, resolved program, and territory so distinct districts never collide
    final Map<String, List<HcpAccount>> byDocProg = {};
    for (final acc in rawAccounts) {
      final hcpId = (acc.hcp ?? '').trim().toLowerCase();
      if (hcpId.isEmpty) continue;
      final prog = LocationResolver.resolveProgramBranch(acc.accountOrProgram).toLowerCase();
      final terr = (acc.territory ?? '').trim().toLowerCase();
      final key = '$hcpId::$prog::$terr';
      byDocProg.putIfAbsent(key, () => []).add(acc);
    }

    final List<HcpAccount> rolledOverAccounts = [];

    byDocProg.forEach((key, accs) {
      // 1. Check if doctor already has an active account for current month
      final hasCurrentMonth = accs.any((a) {
        if (a.isArchived) return false;
        final vFrom = a.validFrom ?? a.startDate;
        if (vFrom != null && vFrom.startsWith(targetValidFrom)) return true;
        return a.isCurrentMonthActive(now);
      });

      if (hasCurrentMonth) return;

      // 2. Find the most recent active account from previous cycles
      final candidates = accs.where((a) {
        if (a.isArchived || !a.isActive) return false;
        final toStr = a.validTo ?? a.endDate;
        if (toStr != null && toStr.isNotEmpty) {
          try {
            final toDate = DateTime.parse(toStr);
            return toDate.isBefore(targetMonthStart);
          } catch (_) {}
        }
        return true;
      }).toList();

      if (candidates.isEmpty) return;

      // Sort by validTo descending to pick the most recent cycle
      candidates.sort((a, b) {
        final aTo = a.validTo ?? a.endDate ?? '';
        final bTo = b.validTo ?? b.endDate ?? '';
        return bTo.compareTo(aTo);
      });

      final sourceAccount = candidates.first;
      final rolledOver = sourceAccount.copyForNewMonth(targetMonth: now);
      rolledOverAccounts.add(rolledOver);
    });

    if (rolledOverAccounts.isEmpty) return rawAccounts;

    return [...rawAccounts, ...rolledOverAccounts];
  }

  /// Deduplicates HCP Accounts per doctor, program, territory, and month so distinct districts never collapse each other
  List<HcpAccount> _deduplicateHcpAccounts(List<HcpAccount> accounts) {
    final Map<String, HcpAccount> canonicalMap = {};
    for (final acc in accounts) {
      final hcpId = (acc.hcp ?? '').trim().toLowerCase();
      if (hcpId.isEmpty) continue;
      final prog = LocationResolver.resolveProgramBranch(acc.accountOrProgram).toLowerCase();
      final terr = (acc.territory ?? '').trim().toLowerCase();
      final mKey = acc.monthKey;
      final key = '$hcpId::$prog::$terr::$mKey';
      if (!canonicalMap.containsKey(key)) {
        canonicalMap[key] = acc;
      } else {
        final existing = canonicalMap[key]!;
        // Keep the richest record with populated child tables or more recent
        if (existing.workplaces.isEmpty && acc.workplaces.isNotEmpty) {
          canonicalMap[key] = acc;
        } else if (existing.specialties.isEmpty && acc.specialties.isNotEmpty) {
          canonicalMap[key] = acc;
        } else if (existing.contacts.isEmpty && acc.contacts.isNotEmpty) {
          canonicalMap[key] = acc;
        }
      }
    }
    return canonicalMap.values.toList();
  }

  /// Pure authoritative resolver extracting a doctor's actual workplace(s) from their
  /// matching `HCP Profile Submission` records (preferring exact HCP ID, matching program,
  /// Processed/Approved state, and preferred workplace rows). Never fabricates a fallback hospital.
  static List<HcpAccountWorkplace> resolveWorkplacesFromSubmissions({
    required HcpAccount account,
    required List<HcpProfileSubmission> submissions,
    List<Institution> institutions = const [],
  }) {
    if (submissions.isEmpty) return const [];
    final accHcpId = (account.hcp ?? '').trim().toLowerCase();
    final accHcpName = (account.hcpName ?? '').trim().toLowerCase();
    final accHasHumanName = accHcpName.isNotEmpty && !accHcpName.startsWith('hcp-');

    int scoreSubmission(HcpProfileSubmission sub) {
      final subHcpId = sub.hcpName.trim().toLowerCase();
      final subParts = [
        if ((sub.firstName ?? '').trim().isNotEmpty) sub.firstName!.trim(),
        if ((sub.middleName ?? '').trim().isNotEmpty && sub.middleName!.trim() != '-') sub.middleName!.trim(),
        if ((sub.lastName ?? '').trim().isNotEmpty) sub.lastName!.trim(),
      ].join(' ').toLowerCase();
      final subFull = (sub.hcpFullName ?? '').trim().toLowerCase();

      final bool idMatch = accHcpId.isNotEmpty && subHcpId.isNotEmpty && accHcpId == subHcpId;
      final bool nameMatch = accHasHumanName &&
          ((subFull.isNotEmpty && subFull == accHcpName) ||
              (subParts.isNotEmpty && subParts == accHcpName));
      if (!idMatch && !nameMatch) return -1000;

      final bool hasWpRows = sub.workplaces.any(
        (w) =>
            (w.workplaceName != null && w.workplaceName!.trim().isNotEmpty) ||
            (w.hcpWorkplace != null && w.hcpWorkplace!.trim().isNotEmpty),
      );
      final bool hasTopInst = sub.institution != null && sub.institution!.trim().isNotEmpty;
      if (!hasWpRows && !hasTopInst) return -1000;

      int score = 0;
      if (idMatch) score += 100;
      if (nameMatch) score += 40;
      if (sub.accountOrProgram != null &&
          sub.accountOrProgram!.trim().isNotEmpty &&
          account.accountOrProgram.trim().isNotEmpty &&
          LocationResolver.isSameProgram(sub.accountOrProgram!, account.accountOrProgram)) {
        score += 50;
      }
      final wf = (sub.workflowState ?? '').trim().toLowerCase();
      if (wf == 'processed' || wf == 'approved') {
        score += 40;
      } else if (wf.contains('pending')) {
        score += 20;
      } else if (wf == 'draft') {
        score += 10;
      } else if (wf.contains('reject') || wf.contains('cancel')) {
        score -= 50;
      }
      return score;
    }

    HcpProfileSubmission? bestSub;
    int bestScore = -999;
    for (final sub in submissions) {
      final sc = scoreSubmission(sub);
      if (sc > bestScore) {
        bestScore = sc;
        bestSub = sub;
      }
    }
    if (bestSub == null) return const [];

    final usableRows = bestSub.workplaces.where((w) {
      final hasId = w.hcpWorkplace != null && w.hcpWorkplace!.trim().isNotEmpty;
      final hasName = w.workplaceName != null && w.workplaceName!.trim().isNotEmpty;
      return hasId || hasName;
    }).toList();

    if (usableRows.isNotEmpty) {
      final prefRows = usableRows.where((w) => w.preferred).toList();
      final selectedRows = prefRows.isNotEmpty ? prefRows : usableRows;
      return selectedRows.map((w) {
        final rawId = (w.hcpWorkplace ?? '').trim();
        final rawName = (w.workplaceName ?? '').trim();
        final primaryRef = rawId.isNotEmpty ? rawId : rawName;
        final resolvedFromId = LocationResolver.resolveInstitutionName(primaryRef, institutions);
        final displayName = (rawName.isNotEmpty && !rawName.toUpperCase().startsWith('INST-'))
            ? rawName
            : (resolvedFromId.isNotEmpty ? resolvedFromId : primaryRef);
        final rawCity = (w.cityTitle != null && w.cityTitle!.trim().isNotEmpty)
            ? w.cityTitle!.trim()
            : w.cityMunicipality;
        final rawProv = (w.provinceTitle != null && w.provinceTitle!.trim().isNotEmpty)
            ? w.provinceTitle!.trim()
            : w.provinceName;
        final loc = LocationResolver.resolveCompleteWorkplaceLocation(
          workplaceNameOrId: primaryRef,
          institutionName: displayName,
          rawCity: rawCity,
          rawProvince: rawProv,
          institutions: institutions,
        );
        return HcpAccountWorkplace(
          hcpWorkplace: displayName,
          cityMunicipality: loc.cityName,
          provinceName: loc.provinceName,
          address: displayName,
          isPrimary: w.preferred || selectedRows.length == 1,
          preferred: w.preferred || selectedRows.length == 1,
        );
      }).toList();
    }

    final topInst = (bestSub.institution ?? '').trim();
    if (topInst.isNotEmpty) {
      final resolved = LocationResolver.resolveInstitutionName(topInst, institutions);
      final displayName = resolved.isNotEmpty ? resolved : topInst;
      final loc = LocationResolver.resolveCompleteWorkplaceLocation(
        workplaceNameOrId: displayName,
        rawCity: bestSub.cityMunicipality,
        rawProvince: bestSub.provinceName,
        institutions: institutions,
      );
      return [
        HcpAccountWorkplace(
          hcpWorkplace: displayName,
          cityMunicipality: loc.cityName,
          provinceName: loc.provinceName,
          address: displayName,
          isPrimary: true,
          preferred: true,
        ),
      ];
    }
    return const [];
  }

  /// Hydrates `HCP Account` child table (`workplace_info` -> `HCP Account Workplace`) rows,
  /// falls back to the doctor's actual `HCP Profile Submission Workplaces` when an account has
  /// no workplace yet, and resolves any uncached `INST-*` IDs (e.g. non-Dental Clinics in Dental
  /// mode) in minimal batched GET/reportview calls.
  Future<List<HcpAccount>> _hydrateHcpAccountWorkplacesFromServer(List<HcpAccount> accounts) async {
    if (_isOffline || accounts.isEmpty) return accounts;

    final Map<String, List<Map<String, String>>> childWpsByAccName = {};
    final Set<String> unresolvedInstIds = {};

    void trackIfInstId(String? candidate) {
      final s = (candidate ?? '').trim();
      if (s.isEmpty) return;
      if (s.toUpperCase().startsWith('INST-')) {
        final resolved = LocationResolver.resolveInstitutionName(s, _cachedInstitutions);
        if (resolved.isEmpty || resolved.toUpperCase().startsWith('INST-')) {
          unresolvedInstIds.add(s.toUpperCase());
        }
      }
    }

    // 1. Batch-fetch HCP Account Workplace child table rows (since REST list fields=["*"] omits child tables)
    try {
      final rvUrl = Uri.parse('$baseUrl/api/method/frappe.desk.reportview.get');
      final rvResp = await http
          .post(
            rvUrl,
            headers: _headers,
            body: jsonEncode({
              'doctype': 'HCP Account',
              'fields': [
                '`tabHCP Account`.`name`',
                '`tabHCP Account Workplace`.`hcp_workplace`',
                '`tabHCP Account Workplace`.`city_municipality`',
                '`tabHCP Account Workplace`.`province_name`',
              ],
              'page_length': 5000,
            }),
          )
          .timeout(const Duration(seconds: 8));
      if (rvResp.statusCode == 200) {
        final body = jsonDecode(rvResp.body);
        final msg = body['message'];
        if (msg is Map) {
          final keys = (msg['keys'] as List?)?.map((e) => e.toString()).toList() ?? const [];
          final values = (msg['values'] as List?) ?? const [];
          final nameIdx = keys.indexOf('name');
          final wpIdx = keys.indexOf('hcp_workplace');
          final cityIdx = keys.indexOf('city_municipality');
          final provIdx = keys.indexOf('province_name');
          if (nameIdx != -1 && wpIdx != -1) {
            for (final row in values) {
              if (row is! List || row.length <= wpIdx || row.length <= nameIdx) continue;
              final accName = (row[nameIdx] ?? '').toString().trim().toUpperCase();
              final wpVal = (row[wpIdx] ?? '').toString().trim();
              if (accName.isEmpty || wpVal.isEmpty) continue;
              final cityVal = (cityIdx != -1 && row.length > cityIdx) ? (row[cityIdx] ?? '').toString().trim() : '';
              final provVal = (provIdx != -1 && row.length > provIdx) ? (row[provIdx] ?? '').toString().trim() : '';
              childWpsByAccName.putIfAbsent(accName, () => []).add({
                'hcp_workplace': wpVal,
                'city_municipality': cityVal,
                'province_name': provVal,
              });
              trackIfInstId(wpVal);
            }
          }
        }
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Batch HCP Account Workplace hydration notice: $e');
    }

    // Track any existing top-level workplace IDs that still need human name resolution
    for (final acc in accounts) {
      trackIfInstId(acc.workplaceId);
      for (final w in acc.workplaces) {
        trackIfInstId(w.hcpWorkplace);
      }
    }

    // Check if any account STILL lacks both child workplaces and top-level workplaceId
    final bool anyMissingWorkplace = accounts.any((acc) {
      final accKey = (acc.name ?? '').trim().toUpperCase();
      final hasChild = accKey.isNotEmpty && (childWpsByAccName[accKey]?.isNotEmpty ?? false);
      final hasOwn = acc.workplaces.isNotEmpty || (acc.workplaceId != null && acc.workplaceId!.trim().isNotEmpty);
      return !hasChild && !hasOwn;
    });

    // 2. Batch-fetch HCP Profile Submission Workplaces for accounts missing workplaces
    final List<HcpProfileSubmission> serverSubWorkplaces = [];
    if (anyMissingWorkplace) {
      try {
        final subRvUrl = Uri.parse('$baseUrl/api/method/frappe.desk.reportview.get');
        final subRvResp = await http
            .post(
              subRvUrl,
              headers: _headers,
              body: jsonEncode({
                'doctype': 'HCP Profile Submission',
                'fields': [
                  '`tabHCP Profile Submission`.`name`',
                  '`tabHCP Profile Submission`.`hcp_name`',
                  '`tabHCP Profile Submission`.`hcp_full_name`',
                  '`tabHCP Profile Submission`.`account_or_program`',
                  '`tabHCP Profile Submission`.`workflow_state`',
                  '`tabHCP Profile Submission`.`modified`',
                  '`tabHCP Profile Submission Workplaces`.`hcp_workplace`',
                  '`tabHCP Profile Submission Workplaces`.`workplace_name`',
                  '`tabHCP Profile Submission Workplaces`.`city_municipality`',
                  '`tabHCP Profile Submission Workplaces`.`province_name`',
                  '`tabHCP Profile Submission Workplaces`.`preferred`',
                ],
                'order_by': '`tabHCP Profile Submission`.`modified` desc',
                'page_length': 5000,
              }),
            )
            .timeout(const Duration(seconds: 8));
        if (subRvResp.statusCode == 200) {
          final body = jsonDecode(subRvResp.body);
          final msg = body['message'];
          if (msg is Map) {
            final keys = (msg['keys'] as List?)?.map((e) => e.toString()).toList() ?? const [];
            final values = (msg['values'] as List?) ?? const [];
            final nameIdx = keys.indexOf('name');
            final hcpIdx = keys.indexOf('hcp_name');
            final fullIdx = keys.indexOf('hcp_full_name');
            final progIdx = keys.indexOf('account_or_program');
            final wfIdx = keys.indexOf('workflow_state');
            final wpIdx = keys.indexOf('hcp_workplace');
            final wpNameIdx = keys.indexOf('workplace_name');
            final cityIdx = keys.indexOf('city_municipality');
            final provIdx = keys.indexOf('province_name');
            final prefIdx = keys.indexOf('preferred');
            if (nameIdx != -1 && (wpIdx != -1 || wpNameIdx != -1)) {
              final Map<String, Map<String, dynamic>> grouped = {};
              for (final row in values) {
                if (row is! List || row.length <= nameIdx) continue;
                final subName = (row[nameIdx] ?? '').toString().trim();
                if (subName.isEmpty) continue;
                final wpId = (wpIdx != -1 && row.length > wpIdx) ? (row[wpIdx] ?? '').toString().trim() : '';
                final wpTitle = (wpNameIdx != -1 && row.length > wpNameIdx) ? (row[wpNameIdx] ?? '').toString().trim() : '';
                if (wpId.isEmpty && wpTitle.isEmpty) continue;
                trackIfInstId(wpId);

                final entry = grouped.putIfAbsent(subName, () {
                  return {
                    'name': subName,
                    'hcp_name': (hcpIdx != -1 && row.length > hcpIdx) ? (row[hcpIdx] ?? '').toString().trim() : '',
                    'hcp_full_name': (fullIdx != -1 && row.length > fullIdx) ? (row[fullIdx] ?? '').toString().trim() : '',
                    'account_or_program': (progIdx != -1 && row.length > progIdx) ? (row[progIdx] ?? '').toString().trim() : '',
                    'workflow_state': (wfIdx != -1 && row.length > wfIdx) ? (row[wfIdx] ?? '').toString().trim() : '',
                    'table_workplaces': <Map<String, dynamic>>[],
                  };
                });
                final prefRaw = (prefIdx != -1 && row.length > prefIdx) ? row[prefIdx] : 0;
                (entry['table_workplaces'] as List<Map<String, dynamic>>).add({
                  'hcp_workplace': wpId,
                  'workplace_name': wpTitle,
                  'city_municipality': (cityIdx != -1 && row.length > cityIdx) ? (row[cityIdx] ?? '').toString().trim() : '',
                  'province_name': (provIdx != -1 && row.length > provIdx) ? (row[provIdx] ?? '').toString().trim() : '',
                  'preferred': (prefRaw == 1 || prefRaw == true || prefRaw.toString() == '1') ? 1 : 0,
                });
              }
              for (final map in grouped.values) {
                serverSubWorkplaces.add(HcpProfileSubmission.fromJson(map));
              }
            }
          }
        }
      } catch (e) {
        AppLogger.d('ApiService', 'Batch Submission Workplace hydration notice: $e');
      }
    }

    // 3. Resolve any uncached INST-* IDs additively (critical in Dental mode when a doctor's workplace is non-Dental)
    if (unresolvedInstIds.isNotEmpty) {
      final idList = unresolvedInstIds.toList();
      for (int i = 0; i < idList.length; i += 100) {
        final chunk = idList.sublist(i, (i + 100 > idList.length) ? idList.length : i + 100);
        try {
          final encodedFilters = Uri.encodeQueryComponent(
            jsonEncode([
              ['name', 'in', chunk],
            ]),
          );
          final instUrl = Uri.parse(
            '$baseUrl/api/resource/Institution?fields=["name","institution_name","city_municipality","province_name"]&filters=$encodedFilters&limit_page_length=0',
          );
          final instResp = await http.get(instUrl, headers: _headers).timeout(const Duration(seconds: 15));
          if (instResp.statusCode == 200) {
            final instBody = jsonDecode(instResp.body);
            final List<dynamic> instData = instBody['data'] ?? [];
            final parsedInsts = instData
                .whereType<Map>()
                .map((m) => Institution.fromJson(Map<String, dynamic>.from(m)))
                .toList();
            if (parsedInsts.isNotEmpty) {
              LocationResolver.registerInstitutionNamesAdditive(parsedInsts);
            }
          }
        } catch (e) {
          AppLogger.d('ApiService', 'Extra institution name lookup notice: $e');
        }
      }
    }

    final combinedSubs = <HcpProfileSubmission>[
      ...serverSubWorkplaces,
      ..._cachedSubmissions,
    ];

    return accounts.map((acc) {
      final accKey = (acc.name ?? '').trim().toUpperCase();
      final childRows = accKey.isNotEmpty ? childWpsByAccName[accKey] : null;
      if (childRows != null && childRows.isNotEmpty) {
        final hydratedWps = <HcpAccountWorkplace>[];
        for (int i = 0; i < childRows.length; i++) {
          final row = childRows[i];
          final wpRaw = row['hcp_workplace'] ?? '';
          if (wpRaw.isEmpty) continue;
          final resolvedName = LocationResolver.resolveInstitutionName(wpRaw, _cachedInstitutions);
          final displayName = resolvedName.isNotEmpty ? resolvedName : wpRaw;
          final loc = LocationResolver.resolveCompleteWorkplaceLocation(
            workplaceNameOrId: wpRaw,
            institutionName: displayName,
            rawCity: row['city_municipality'],
            rawProvince: row['province_name'],
            institutions: _cachedInstitutions,
          );
          hydratedWps.add(
            HcpAccountWorkplace(
              hcpWorkplace: displayName,
              cityMunicipality: loc.cityName,
              provinceName: loc.provinceName,
              address: displayName,
              isPrimary: i == 0,
              preferred: i == 0,
            ),
          );
        }
        if (hydratedWps.isNotEmpty) {
          final effWpId = (acc.workplaceId != null && acc.workplaceId!.trim().isNotEmpty)
              ? acc.workplaceId
              : childRows.first['hcp_workplace'];
          return acc.copyWith(
            workplaceId: effWpId,
            workplaces: hydratedWps,
          );
        }
      }

      if (acc.workplaces.isEmpty && (acc.workplaceId == null || acc.workplaceId!.trim().isEmpty) && combinedSubs.isNotEmpty) {
        final subWps = resolveWorkplacesFromSubmissions(
          account: acc,
          submissions: combinedSubs,
          institutions: _cachedInstitutions,
        );
        if (subWps.isNotEmpty) {
          return acc.copyWith(
            workplaceId: subWps.first.hcpWorkplace,
            workplaces: subWps,
          );
        }
      }
      return acc;
    }).toList();
  }

  /// Enriches an HCP Account with doctor masterlist data if child tables or fields are missing
  HcpAccount _enrichSingleAccountWithMasterData(HcpAccount account) {
    if (account.specialties.isNotEmpty && account.workplaces.isNotEmpty && account.contacts.isNotEmpty) {
      return account;
    }

    // 1. Try finding matching doctor in cachedDoctors
    final doc = _cachedDoctors.where((d) {
      if (account.hcp != null && account.hcp!.isNotEmpty && d.name == account.hcp) {
        return true;
      }
      if (account.hcpName != null && account.hcpName!.isNotEmpty && d.fullName.toLowerCase() == account.hcpName!.toLowerCase()) {
        return true;
      }
      return false;
    }).firstOrNull;

    // 2. Try finding in previous cached accounts for this doctor (preferring same program)
    final sameProgPrevAcc = _cachedHcpAccounts.where((a) =>
        a != account &&
        LocationResolver.isSameProgram(a.accountOrProgram, account.accountOrProgram) &&
        ((a.hcp != null && a.hcp == account.hcp) || (a.hcpName != null && a.hcpName == account.hcpName)) &&
        (a.specialties.isNotEmpty || a.workplaces.isNotEmpty || a.contacts.isNotEmpty)
    ).firstOrNull;
    final prevAcc = sameProgPrevAcc ??
        _cachedHcpAccounts.where((a) =>
            a != account &&
            ((a.hcp != null && a.hcp == account.hcp) || (a.hcpName != null && a.hcpName == account.hcpName)) &&
            (a.specialties.isNotEmpty || a.workplaces.isNotEmpty || a.contacts.isNotEmpty)
        ).firstOrNull;

    List<HcpAccountSpecialization> effectiveSpecs = List.from(account.specialties);
    if (effectiveSpecs.isEmpty) {
      if (prevAcc != null && prevAcc.specialties.isNotEmpty) {
        effectiveSpecs = List.from(prevAcc.specialties);
      } else if (doc != null && doc.specialties.isNotEmpty) {
        effectiveSpecs = doc.specialties.map((s) => HcpAccountSpecialization(
          hcpSpecialty: LocationResolver.resolveSpecialtyName(s.hcpSpecialty),
          subSpecialty: (s.subSpecialty != null && s.subSpecialty!.isNotEmpty && s.subSpecialty != '-')
              ? LocationResolver.resolveSpecialtyName(s.subSpecialty)
              : null,
          isPrimary: s.isPrimary,
          preferred: true,
        )).toList();
      } else if (account.specialty != null && account.specialty!.isNotEmpty) {
        final specResolved = LocationResolver.resolveSpecialtyName(account.specialty);
        final subResolved = (account.subSpecialty != null && account.subSpecialty!.isNotEmpty && account.subSpecialty != '-')
            ? LocationResolver.resolveSpecialtyName(account.subSpecialty)
            : null;
        effectiveSpecs = [
          HcpAccountSpecialization(
            hcpSpecialty: specResolved,
            subSpecialty: subResolved,
            isPrimary: true,
            preferred: true,
          ),
        ];
      }
    }

    List<HcpAccountWorkplace> effectiveWps = List.from(account.workplaces);
    if (effectiveWps.isEmpty) {
      if (account.workplaceId != null && account.workplaceId!.trim().isNotEmpty) {
        final wpResolved = LocationResolver.resolveInstitutionName(account.workplaceId!.trim(), _cachedInstitutions);
        final effName = wpResolved.isNotEmpty ? wpResolved : account.workplaceId!.trim();
        final loc = LocationResolver.resolveCompleteWorkplaceLocation(
          workplaceNameOrId: effName,
          institutions: _cachedInstitutions,
        );
        effectiveWps = [
          HcpAccountWorkplace(
            hcpWorkplace: effName,
            cityMunicipality: loc.cityName,
            provinceName: loc.provinceName,
            address: effName,
            isPrimary: true,
            preferred: true,
          ),
        ];
      } else {
        final fromSubs = resolveWorkplacesFromSubmissions(
          account: account,
          submissions: _cachedSubmissions,
          institutions: _cachedInstitutions,
        );
        if (fromSubs.isNotEmpty) {
          effectiveWps = fromSubs;
        } else if (doc != null && doc.workplaces.isNotEmpty) {
          effectiveWps = doc.workplaces.map((w) {
            final resolvedName = LocationResolver.resolveInstitutionName(w.workplace, _cachedInstitutions);
            final effName = resolvedName.isNotEmpty ? resolvedName : w.workplace;
            final loc = LocationResolver.resolveCompleteWorkplaceLocation(
              workplaceNameOrId: effName,
              rawCity: w.cityMunicipality,
              rawProvince: w.provinceName,
              institutions: _cachedInstitutions,
            );
            return HcpAccountWorkplace(
              hcpWorkplace: effName,
              cityMunicipality: loc.cityName,
              provinceName: loc.provinceName,
              address: (w.address != null && w.address!.isNotEmpty && !w.address!.toUpperCase().startsWith('INST-'))
                  ? w.address
                  : effName,
              isPrimary: w.isPrimary,
              preferred: true,
            );
          }).toList();
        } else if (doc != null && doc.institution != null && doc.institution!.trim().isNotEmpty) {
          final resolvedName = LocationResolver.resolveInstitutionName(doc.institution!.trim(), _cachedInstitutions);
          final effName = resolvedName.isNotEmpty ? resolvedName : doc.institution!.trim();
          final loc = LocationResolver.resolveCompleteWorkplaceLocation(
            workplaceNameOrId: effName,
            institutions: _cachedInstitutions,
          );
          effectiveWps = [
            HcpAccountWorkplace(
              hcpWorkplace: effName,
              cityMunicipality: loc.cityName,
              provinceName: loc.provinceName,
              address: effName,
              isPrimary: true,
              preferred: true,
            ),
          ];
        } else if (prevAcc != null && prevAcc.workplaces.isNotEmpty) {
          effectiveWps = List.from(prevAcc.workplaces);
        }
      }
    }

    List<HcpAccountContact> effectiveContacts = List.from(account.contacts);
    if (effectiveContacts.isEmpty) {
      if (prevAcc != null && prevAcc.contacts.isNotEmpty) {
        effectiveContacts = List.from(prevAcc.contacts);
      } else if (doc != null && doc.contacts.isNotEmpty) {
        final cNum = doc.contacts.first.contactNumber;
        final cEm = doc.contacts.first.emailAddress;
        if ((cNum != null && cNum.isNotEmpty) || (cEm != null && cEm.isNotEmpty)) {
          effectiveContacts = [
            HcpAccountContact(
              contactNumber: cNum,
              emailAddress: cEm,
              isPrimary: true,
              preferred: true,
            ),
          ];
        }
      } else if ((account.contactNumber != null && account.contactNumber!.isNotEmpty) ||
          (account.contactEmail != null && account.contactEmail!.isNotEmpty)) {
        effectiveContacts = [
          HcpAccountContact(
            contactNumber: account.contactNumber,
            emailAddress: account.contactEmail,
            isPrimary: true,
            preferred: true,
          ),
        ];
      }
    }

    return account.copyWith(
      specialties: effectiveSpecs,
      workplaces: effectiveWps,
      contacts: effectiveContacts,
    );
  }

  /// Batch enriches list of accounts with doctor masterlist data
  List<HcpAccount> _enrichAccountsWithMasterDoctors(List<HcpAccount> accounts) {
    return accounts.map((acc) => _enrichSingleAccountWithMasterData(acc)).toList();
  }

  /// Retrieve list of HCP Account doctype records with automatic monthly rollover
  Future<List<HcpAccount>> fetchHcpAccounts({bool enableAutoRollover = true, DateTime? referenceDate}) async {
    final bool canUseDefaultCache = !_isOffline && enableAutoRollover && referenceDate == null;
    if (canUseDefaultCache &&
        _cachedHcpAccounts.isNotEmpty &&
        _isCacheFresh('hcp_accounts', _hcpAccountsCacheTtl)) {
      return _cachedHcpAccounts;
    }
    if (canUseDefaultCache) {
      return _coalescedFetch<List<HcpAccount>>(
        'hcp_accounts',
        () => _fetchHcpAccountsInternal(
          enableAutoRollover: enableAutoRollover,
          referenceDate: referenceDate,
        ),
      );
    }
    return _fetchHcpAccountsInternal(
      enableAutoRollover: enableAutoRollover,
      referenceDate: referenceDate,
    );
  }

  Future<List<HcpAccount>> _fetchHcpAccountsInternal({
    bool enableAutoRollover = true,
    DateTime? referenceDate,
  }) async {
    if (_isOffline) {
      final cache = await _readFromCache('hcp_accounts_cache.json');
      if (cache != null) {
        try {
          final List<dynamic> dataList = jsonDecode(cache);
          final raw = dataList.map((json) => HcpAccount.fromJson(json)).toList();
          final deduplicated = _deduplicateHcpAccounts(raw);
          final enriched = _enrichAccountsWithMasterDoctors(deduplicated);
          return enableAutoRollover ? applyMonthlyAutoRollover(enriched, referenceDate: referenceDate, persistToServer: false) : enriched;
        } catch (_) {}
      }
      return _cachedHcpAccounts;
    }

    final url = Uri.parse(
      '$baseUrl/api/resource/HCP%20Account?fields=["*"]&limit_page_length=0',
    );
    try {
      // Warm institutions in parallel with the HCP Account query instead of blocking sequentially
      final Future<List<Institution>>? instWarmup =
          _cachedInstitutions.isEmpty ? fetchInstitutions().catchError((_) => <Institution>[]) : null;
      final response = await _httpGetList(url, timeout: const Duration(seconds: 12));
      if (instWarmup != null) {
        await instWarmup;
      }
      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        final List<dynamic> dataList = body['data'] ?? [];
        final raw = dataList.map((json) => HcpAccount.fromJson(json)).toList();
        final deduplicated = _deduplicateHcpAccounts(raw);
        final hydrated = await _hydrateHcpAccountWorkplacesFromServer(deduplicated);
        final enriched = _enrichAccountsWithMasterDoctors(hydrated);
        final processed = enableAutoRollover ? applyMonthlyAutoRollover(enriched, referenceDate: referenceDate) : enriched;
        _cachedHcpAccounts = processed;
        if (enableAutoRollover && referenceDate == null) {
          _markCacheFresh('hcp_accounts');
        }
        await _writeToCache('hcp_accounts_cache.json', jsonEncode(hydrated.map((a) => a.toJson()).toList()));
        return processed;
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Fetch HCP Accounts direct error: $e');
    }

    // Fallback via client method
    try {
      final clientUrl = Uri.parse(
        '$baseUrl/api/method/frappe.client.get_list?doctype=HCP%20Account&fields=["*"]&limit_page_length=0',
      );
      final clientResp = await _httpGetList(clientUrl, timeout: const Duration(seconds: 12));
      if (clientResp.statusCode == 200) {
        final body = jsonDecode(clientResp.body);
        final List<dynamic> dataList = (body['message'] is List)
            ? body['message']
            : (body['data'] is List ? body['data'] : []);
        final raw = dataList.map((json) => HcpAccount.fromJson(json)).toList();
        final deduplicated = _deduplicateHcpAccounts(raw);
        final hydrated = await _hydrateHcpAccountWorkplacesFromServer(deduplicated);
        final enriched = _enrichAccountsWithMasterDoctors(hydrated);
        final processed = enableAutoRollover ? applyMonthlyAutoRollover(enriched, referenceDate: referenceDate) : enriched;
        _cachedHcpAccounts = processed;
        if (enableAutoRollover && referenceDate == null) {
          _markCacheFresh('hcp_accounts');
        }
        await _writeToCache('hcp_accounts_cache.json', jsonEncode(hydrated.map((a) => a.toJson()).toList()));
        return processed;
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Fetch HCP Accounts fallback error: $e');
    }

    // Cache fallback
    final cache = await _readFromCache('hcp_accounts_cache.json');
    if (cache != null) {
      try {
        final List<dynamic> dataList = jsonDecode(cache);
        final raw = dataList.map((json) => HcpAccount.fromJson(json)).toList();
        final deduplicated = _deduplicateHcpAccounts(raw);
        final enriched = _enrichAccountsWithMasterDoctors(deduplicated);
        final processed = enableAutoRollover ? applyMonthlyAutoRollover(enriched, referenceDate: referenceDate, persistToServer: false) : enriched;
        _cachedHcpAccounts = processed;
        return processed;
      } catch (_) {}
    }

    return [];
  }

  /// Fetch full details of a specific HCP Account including child tables
  Future<HcpAccount> fetchHcpAccountDetail(String name) async {
    if (_isOffline) {
      final cached = _cachedHcpAccounts.where((a) => a.name == name).firstOrNull;
      if (cached != null) return _enrichSingleAccountWithMasterData(cached);
      final rawCache = await _readFromCache('hcp_accounts_cache.json');
      if (rawCache != null) {
        try {
          final List<dynamic> list = jsonDecode(rawCache);
          for (final item in list) {
            if (item is Map && item['name'] == name) {
              return _enrichSingleAccountWithMasterData(
                HcpAccount.fromJson(Map<String, dynamic>.from(item)),
              );
            }
          }
        } catch (_) {}
      }
      throw Exception('Failed to load HCP Account details offline: $name');
    }
    final url = Uri.parse(
      '$baseUrl/api/resource/HCP%20Account/${Uri.encodeComponent(name)}',
    );
    try {
      final response = await http.get(url, headers: _headers).timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        final acc = HcpAccount.fromJson(body['data']);
        return _enrichSingleAccountWithMasterData(acc);
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Fetch HCP Account detail direct error: $e');
    }

    // Fallback via client method
    try {
      final clientUrl = Uri.parse(
        '$baseUrl/api/method/frappe.client.get?doctype=HCP%20Account&name=${Uri.encodeComponent(name)}',
      );
      final clientResp = await http.get(clientUrl, headers: _headers).timeout(const Duration(seconds: 15));
      if (clientResp.statusCode == 200) {
        final body = jsonDecode(clientResp.body);
        final data = body['message'] ?? body['data'];
        if (data != null) {
          final acc = HcpAccount.fromJson(data);
          return _enrichSingleAccountWithMasterData(acc);
        }
      }
    } catch (_) {}

    // Fallback from cache or _cachedHcpAccounts
    final cached = _cachedHcpAccounts.where((a) => a.name == name).firstOrNull;
    if (cached != null) return _enrichSingleAccountWithMasterData(cached);

    throw Exception('Failed to load HCP Account details: $name');
  }

  /// Find the specific HCP Account for a given doctor under a specific program.
  /// Strictly isolates "preferred" data on a per-program basis.
  Future<HcpAccount?> getAccountForDoctorAndProgram(String hcpId, {String? program}) async {
    final effectiveProgram = (program != null && program.isNotEmpty && program != 'All')
        ? program
        : selectedProgram;
    final cleanProg = LocationResolver.resolveProgramBranch(effectiveProgram).toLowerCase().trim();
    if (cleanProg.isEmpty || cleanProg == 'all') return null;

    try {
      final accounts = await fetchHcpAccounts();
      final matched = accounts.where((a) {
        final matchesHcp = (a.hcp == hcpId || a.name == hcpId || (a.hcpName != null && a.hcpName!.toLowerCase() == hcpId.toLowerCase()));
        if (!matchesHcp) return false;
        if (!LocationResolver.isSameProgram(a.accountOrProgram, effectiveProgram)) return false;
        // Strictly scope to the current user's district/territory so BA1 never loads BA2's account
        if (!isAdmin && !isSfe && !canCurrentUserAccessAccount(a)) return false;
        return true;
      }).firstOrNull;

      if (matched != null) {
        // If child tables are not populated in summary list, fetch full details
        if (matched.name != null && (matched.workplaces.isEmpty || matched.specialties.isEmpty)) {
          try {
            return await fetchHcpAccountDetail(matched.name!);
          } catch (_) {
            return matched;
          }
        }
        return matched;
      }
    } catch (e) {
      AppLogger.d('ApiService', 'getAccountForDoctorAndProgram error: $e');
    }
    return null;
  }

  /// Merge pending offline submissions ahead of server/cached submissions with zero duplicate ghosts.
  List<HcpProfileSubmission> _mergePendingOfflineSubmissions(List<HcpProfileSubmission> serverList) {
    if (_pendingOfflineSubmissions.isEmpty) return serverList;
    final existingNames = serverList
        .map((s) => (s.name ?? '').trim().toLowerCase())
        .where((n) => n.isNotEmpty)
        .toSet();
    final List<HcpProfileSubmission> merged = [];
    for (final offSub in _pendingOfflineSubmissions) {
      final offName = (offSub.name ?? '').trim().toLowerCase();
      // If resubmitting an existing rejected server doc offline, show the updated pending-sync copy instead of stale row
      if (offName.isNotEmpty && !offName.startsWith('offline-') && existingNames.contains(offName)) {
        merged.add(offSub);
      } else if (offName.isEmpty || !existingNames.contains(offName)) {
        merged.add(offSub);
      }
    }
    final replacedNames = merged
        .map((s) => (s.name ?? '').trim().toLowerCase())
        .where((n) => n.isNotEmpty)
        .toSet();
    for (final s in serverList) {
      final sName = (s.name ?? '').trim().toLowerCase();
      if (sName.startsWith('offline-')) continue; // Never retain ghost offline placeholders from cache
      if (sName.isNotEmpty && replacedNames.contains(sName)) continue;
      merged.add(s);
    }
    return merged;
  }

  /// Retrieve list of HCP Profile Submissions (slim projection, single-flight coalesced, TTL cached)
  Future<List<HcpProfileSubmission>> fetchSubmissions() async {
    await refreshPendingOfflineQueueState();
    if (_isOffline) {
      List<HcpProfileSubmission> cachedList = [];
      final cache = isAuthenticated ? await _readFromCache('submissions_cache.json') : null;
      if (cache != null) {
        try {
          final List<dynamic> dataList = jsonDecode(cache);
          cachedList = dataList
              .whereType<Map>()
              .map((json) => HcpProfileSubmission.fromJson(Map<String, dynamic>.from(json)))
              .where((s) => !(s.name ?? '').startsWith('OFFLINE-'))
              .toList();
        } catch (_) {}
      }
      final merged = _mergePendingOfflineSubmissions(cachedList);
      _cachedSubmissions = merged;
      return merged;
    }

    if (!hasLiveServerSession && listHttpGetOverrideForTesting == null) {
      final localOnly = _mergePendingOfflineSubmissions(_cachedSubmissions);
      _cachedSubmissions = localOnly;
      return localOnly;
    }

    if (_cachedSubmissions.isNotEmpty && _isCacheFresh('submissions', _submissionsCacheTtl)) {
      final merged = _mergePendingOfflineSubmissions(_cachedSubmissions);
      _cachedSubmissions = merged;
      return merged;
    }

    return _coalescedFetch<List<HcpProfileSubmission>>(
      'submissions',
      _fetchSubmissionsFromServer,
    );
  }

  Future<List<HcpProfileSubmission>> _fetchSubmissionsFromServer() async {
    final encodedFields = Uri.encodeQueryComponent(submissionListFields);
    final url = Uri.parse(
      '$baseUrl/api/resource/HCP%20Profile%20Submission?fields=$encodedFields&limit_page_length=0&order_by=creation%20desc',
    );
    try {
      var response = await _httpGetList(url, timeout: const Duration(seconds: 12));
      if (response.statusCode != 200) {
        final legacyUrl = Uri.parse(
          '$baseUrl/api/resource/HCP%20Profile%20Submission?fields=${Uri.encodeQueryComponent(legacySubmissionListFields)}&limit_page_length=0&order_by=creation%20desc',
        );
        response = await _httpGetList(legacyUrl, timeout: const Duration(seconds: 12));
      }
      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        final List<dynamic> dataList = body['data'] ?? [];

        // Map dedicated rejection_reason field directly from ERPNext DocType (ONLY for rejected status)
        bool hasRejectedMissingRemarks = false;
        for (var d in dataList) {
          if (d is Map) {
            final wf = (d['workflow_state'] ?? d['status'] ?? '').toString().toLowerCase();
            final isRej = wf == 'rejected' || wf.contains('reject') || d['docstatus'] == 2;
            if (isRej) {
              final reason = d['rejection_reason']?.toString().trim();
              if (reason != null && reason.isNotEmpty) {
                d['rejection_remarks'] = cleanCommentHtml(reason);
              } else {
                hasRejectedMissingRemarks = true;
              }
            } else {
              d['rejection_remarks'] = null;
              d['rejection_reason'] = null;
              d['rejected_by'] = null;
            }
          }
        }

        // Only query Frappe timeline Comments when rejected records actually lack rejection_reason
        if (hasRejectedMissingRemarks) {
          try {
            final commentsUrl = Uri.parse(
              '$baseUrl/api/resource/Comment?filters=[["reference_doctype","=","HCP Profile Submission"]]&fields=["reference_name","content","comment_by","creation"]&order_by=creation%20desc&limit_page_length=200',
            );
            final commResp = await _httpGetList(commentsUrl, timeout: const Duration(seconds: 6));
            if (commResp.statusCode == 200) {
              final commBody = jsonDecode(commResp.body);
              final List<dynamic> commData = commBody['data'] ?? [];
              final Map<String, Map<String, dynamic>> latestComments = {};
              for (var c in commData) {
                if (c is Map) {
                  final rawContent = c['content']?.toString() ?? '';
                  if (SubmissionGeotag.isGeotagAuditComment(rawContent) ||
                      SubmissionGeotag.isGeotagAuditComment(cleanCommentHtml(rawContent))) {
                    continue; // Never surface silent ERPNext geotag audit comments in mobile UI/rejections
                  }
                  final ref = c['reference_name']?.toString() ?? '';
                  if (ref.isNotEmpty && !latestComments.containsKey(ref)) {
                    latestComments[ref] = c.cast<String, dynamic>();
                  }
                }
              }
              for (var d in dataList) {
                if (d is Map) {
                  final wf = (d['workflow_state'] ?? d['status'] ?? '').toString().toLowerCase();
                  final isRej = wf == 'rejected' || wf.contains('reject') || d['docstatus'] == 2;
                  if (!isRej) {
                    d['rejection_remarks'] = null;
                    d['rejected_by'] = null;
                    continue;
                  }
                  final name = d['name']?.toString() ?? '';
                  if (latestComments.containsKey(name)) {
                    if (d['rejection_remarks'] == null || d['rejection_remarks'].toString().trim().isEmpty) {
                      d['rejection_remarks'] = cleanCommentHtml(latestComments[name]!['content']?.toString() ?? '');
                    }
                    d['rejected_by'] ??= latestComments[name]!['comment_by'];
                  }
                }
              }
            }
          } catch (_) {}

          // Fallback/Dedicated enrichment for MedRep/Sales User via getdoc if Comment resource returned 403
          final unpopulatedRejected = dataList.where((d) {
            if (d is! Map) return false;
            final wf = (d['workflow_state'] ?? d['status'] ?? '').toString().toLowerCase();
            final isRej = wf == 'rejected' || wf.contains('reject') || d['docstatus'] == 2;
            final hasRemark = d['rejection_remarks'] != null && d['rejection_remarks'].toString().trim().isNotEmpty;
            return isRej && !hasRemark;
          }).take(10).toList();

          if (unpopulatedRejected.isNotEmpty) {
            await Future.wait(unpopulatedRejected.map((d) async {
              final name = d['name']?.toString() ?? '';
              if (name.isNotEmpty) {
                try {
                  final comments = await fetchSubmissionComments(name).timeout(const Duration(seconds: 5));
                  if (comments.isNotEmpty) {
                    final latest = comments.first;
                    d['rejection_remarks'] = latest['content'];
                    d['rejected_by'] = latest['comment_by'] ?? latest['owner'];
                  }
                } catch (_) {}
              }
            }));
          }
        }

        await _writeToCache('submissions_cache.json', jsonEncode(dataList));
        final list = dataList.map((json) => HcpProfileSubmission.fromJson(json)).toList();
        final merged = _mergePendingOfflineSubmissions(list);
        _cachedSubmissions = merged;
        _markCacheFresh('submissions');
        return merged;
      } else {
        AppLogger.d('ApiService', 'Fetch submissions error: ${response.statusCode} - ${response.body}');
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Fetch submissions direct error: $e');
    }

    // Fallback via client method using slim projection (falls back to ["*"] only if rejected)
    try {
      final clientUrl = Uri.parse(
        '$baseUrl/api/method/frappe.client.get_list?doctype=HCP%20Profile%20Submission&fields=${Uri.encodeQueryComponent(legacySubmissionListFields)}&limit_page_length=0&order_by=creation%20desc',
      );
      final clientResp = await _httpGetList(clientUrl, timeout: const Duration(seconds: 12));
      if (clientResp.statusCode == 200) {
        final body = jsonDecode(clientResp.body);
        final List<dynamic> dataList = (body['message'] is List)
            ? body['message']
            : (body['data'] is List ? body['data'] : []);
        await _writeToCache('submissions_cache.json', jsonEncode(dataList));
        final list = dataList.map((json) => HcpProfileSubmission.fromJson(json)).toList();
        final merged = _mergePendingOfflineSubmissions(list);
        _cachedSubmissions = merged;
        _markCacheFresh('submissions');
        return merged;
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Fetch submissions fallback error: $e');
    }

    // Cache fallback
    final cache = await _readFromCache('submissions_cache.json');
    if (cache != null) {
      try {
        final List<dynamic> dataList = jsonDecode(cache);
        final list = dataList.map((json) => HcpProfileSubmission.fromJson(json)).toList();
        final merged = _mergePendingOfflineSubmissions(list);
        _cachedSubmissions = merged;
        return merged;
      } catch (_) {}
    }

    final offlineOnly = _mergePendingOfflineSubmissions(const []);
    _cachedSubmissions = offlineOnly;
    return offlineOnly;
  }

  /// Fetch full details of a specific HCP Profile Submission including child tables and changes
  Future<HcpProfileSubmission> fetchSubmissionDetail(String name) async {
    // Immediate offline resolution for locally queued submissions (zero doomed network calls)
    final pendingMatch = _pendingOfflineSubmissions
        .where((s) => s.name == name || s.localQueueId == name)
        .firstOrNull;
    if (pendingMatch != null && (name.startsWith('OFFLINE-') || _isOffline)) {
      return pendingMatch;
    }
    if (_isOffline) {
      final cachedMatch = _cachedSubmissions.where((s) => s.name == name).firstOrNull;
      if (cachedMatch != null) return cachedMatch;
    }

    final url = Uri.parse(
      '$baseUrl/api/resource/HCP%20Profile%20Submission/${Uri.encodeComponent(name)}',
    );
    try {
      final response = await http.get(url, headers: _headers).timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        var base = HcpProfileSubmission.fromJson(body['data']);
        base = await _hydrateSubmissionSurveyAnswers(base);
        final isRej = base.isRejected;
        if (!isRej) {
          return base.copyWith(rejectionRemarks: null, rejectedBy: null);
        }
        if (base.rejectionRemarks != null && base.rejectionRemarks!.trim().isNotEmpty) {
          return base;
        }
        try {
          final comments = await fetchSubmissionComments(name);
          if (comments.isNotEmpty) {
            final latest = comments.first;
            final commentText = latest['content']?.toString() ?? '';
            final commentAuthor = latest['comment_by']?.toString() ?? latest['owner']?.toString() ?? '';
            if (commentText.isNotEmpty) {
              return base.copyWith(
                rejectionRemarks: commentText,
                rejectedBy: commentAuthor.isNotEmpty ? commentAuthor : base.rejectedBy,
              );
            }
          }
        } catch (_) {}
        return base;
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Fetch submission detail direct error: $e');
    }

    // Fallback via frappe.client.get
    try {
      final fallbackUrl = Uri.parse(
        '$baseUrl/api/method/frappe.client.get?doctype=HCP%20Profile%20Submission&name=${Uri.encodeComponent(name)}',
      );
      final resp = await http.get(fallbackUrl, headers: _headers);
      if (resp.statusCode == 200) {
        final body = jsonDecode(resp.body);
        final data = body['message'] ?? body['data'];
        if (data != null) {
          var base = HcpProfileSubmission.fromJson(data);
          base = await _hydrateSubmissionSurveyAnswers(base);
          final isRej = base.isRejected;
          if (!isRej) {
            return base.copyWith(rejectionRemarks: null, rejectedBy: null);
          }
          try {
            final comments = await fetchSubmissionComments(name);
            if (comments.isNotEmpty) {
              final latest = comments.first;
              final commentText = latest['content']?.toString() ?? '';
              final commentAuthor = latest['comment_by']?.toString() ?? latest['owner']?.toString() ?? '';
              if (commentText.isNotEmpty) {
                return base.copyWith(
                  rejectionRemarks: commentText,
                  rejectedBy: commentAuthor.isNotEmpty ? commentAuthor : base.rejectedBy,
                );
              }
            }
          } catch (_) {}
          return base;
        }
      }
    } catch (_) {}

    // Fallback via cached list
    try {
      final list = await fetchSubmissions();
      final found = list.firstWhere((s) => s.name == name);
      return found;
    } catch (_) {}

    throw Exception('Failed to load submission details: $name');
  }

  /// Maps recently uploaded `/files/...` URLs to their ERPNext `File` DocType primary keys
  /// so newly created submissions can link the uploaded file cleanly after insert.
  final Map<String, String> _uploadedFileDocIds = {};

  /// Builds Frappe v15-compliant multipart fields for `/api/method/upload_file`.
  ///
  /// Frappe v15 `File.validate()` rejects uploads with HTTP 417 (`ValidationError:
  /// Attached To Name must be a string or an integer`) whenever `doctype` is sent
  /// without a non-empty `docname`. Therefore `doctype`, `docname`, and `fieldname`
  /// are only included when both `doctype` and `docname` are present.
  @visibleForTesting
  static Map<String, String> buildUploadFileFields({
    String? doctype,
    String? docname,
    String? fieldname,
    bool isPrivate = false,
  }) {
    final fields = <String, String>{
      'is_private': isPrivate ? '1' : '0',
    };
    final cleanDoctype = (doctype ?? '').trim();
    final cleanDocname = (docname ?? '').trim();
    final cleanFieldname = (fieldname ?? '').trim();
    if (cleanDoctype.isNotEmpty && cleanDocname.isNotEmpty) {
      fields['doctype'] = cleanDoctype;
      fields['docname'] = cleanDocname;
      if (cleanFieldname.isNotEmpty) {
        fields['fieldname'] = cleanFieldname;
      }
    }
    return fields;
  }

  /// Normalizes a Frappe `upload_file` JSON response into a usable relative/absolute file URL
  /// and caches the returned `File` DocType ID for optional post-create document attachment.
  String? _extractUploadedFileUrl(String responseBody, {required bool isPrivate}) {
    try {
      final body = jsonDecode(responseBody);
      if (body is Map && body['message'] is Map) {
        final msg = body['message'] as Map;
        final rawFileUrl = msg['file_url']?.toString().trim() ?? '';
        final rawFileName = msg['file_name']?.toString().trim() ?? '';
        String resolved = rawFileUrl;
        if (resolved.isEmpty && rawFileName.isNotEmpty) {
          resolved = rawFileName.startsWith('/') || rawFileName.startsWith('http')
              ? rawFileName
              : '${isPrivate ? '/private/files/' : '/files/'}$rawFileName';
        }
        if (resolved.isNotEmpty) {
          final fileDocId = msg['name']?.toString().trim() ?? '';
          if (fileDocId.isNotEmpty) {
            if (_uploadedFileDocIds.length >= 60) {
              _uploadedFileDocIds.remove(_uploadedFileDocIds.keys.first);
            }
            _uploadedFileDocIds[resolved] = fileDocId;
          }
          return resolved;
        }
      }
    } catch (e) {
      AppLogger.w('ApiService', 'Could not parse upload_file response: $e');
    }
    return null;
  }

  /// Best-effort links an already-uploaded `File` record to a newly created ERPNext document
  /// so the image appears both in the `Attach Image` field and the document's Attachments sidebar.
  Future<void> _linkUploadedFileToDocument({
    required String? fileUrl,
    required String doctype,
    required String docname,
    required String fieldname,
  }) async {
    final cleanUrl = (fileUrl ?? '').trim();
    if (cleanUrl.isEmpty || docname.trim().isEmpty) return;
    final fileDocId = _uploadedFileDocIds[cleanUrl];
    if (fileDocId == null || fileDocId.isEmpty) return;
    try {
      await ensureCsrfToken();
      final linkUrl = Uri.parse('$baseUrl/api/resource/File/${Uri.encodeComponent(fileDocId)}');
      final body = jsonEncode({
        'attached_to_doctype': doctype,
        'attached_to_name': docname,
        'attached_to_field': fieldname,
      });
      var resp = await http.put(linkUrl, headers: _headers, body: body).timeout(const Duration(seconds: 15));
      if (resp.statusCode == 400 && resp.body.contains('CSRFTokenError')) {
        _csrfToken = null;
        await ensureCsrfToken();
        resp = await http.put(linkUrl, headers: _headers, body: body).timeout(const Duration(seconds: 15));
      }
      if (resp.statusCode == 200) {
        _uploadedFileDocIds.remove(cleanUrl);
      } else {
        AppLogger.d('ApiService', 'Non-blocking File attach notice (${resp.statusCode}) for $fileDocId -> $docname.$fieldname');
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Non-blocking File attach error for $docname.$fieldname: $e');
    }
  }

  /// Upload a file or image to ERPNext (/api/method/upload_file)
  Future<String?> uploadFile({
    required Uint8List bytes,
    required String filename,
    String? doctype,
    String? docname,
    String? fieldname,
    bool isPrivate = false,
  }) async {
    if (uploadFileOverrideForTesting != null) {
      return uploadFileOverrideForTesting!(bytes, filename, doctype);
    }
    if (_isOffline) return null;
    final url = Uri.parse('$baseUrl/api/method/upload_file');
    try {
      await ensureCsrfToken();
      final initialFields = buildUploadFileFields(
        doctype: doctype,
        docname: docname,
        fieldname: fieldname,
        isPrivate: isPrivate,
      );

      // Standard Frappe v15 multipart/form-data upload
      Future<http.Response> sendMultipart(Map<String, String> fields) async {
        final request = http.MultipartRequest('POST', url);
        _headers.forEach((key, val) {
          if (key.toLowerCase() != 'content-type') {
            request.headers[key] = val;
          }
        });
        request.fields.addAll(fields);
        request.files.add(http.MultipartFile.fromBytes(
          'file',
          bytes,
          filename: filename,
        ));

        final streamedResponse = await request.send().timeout(const Duration(seconds: 25));
        return http.Response.fromStream(streamedResponse).timeout(const Duration(seconds: 25));
      }

      var response = await sendMultipart(initialFields);
      if (response.statusCode == 400 && response.body.contains('CSRFTokenError')) {
        _csrfToken = null;
        await ensureCsrfToken();
        response = await sendMultipart(initialFields);
      }

      if (response.statusCode == 200) {
        final uploaded = _extractUploadedFileUrl(response.body, isPrivate: isPrivate);
        if (uploaded != null && uploaded.isNotEmpty) return uploaded;
      }

      // If an attached upload failed (e.g., doc validation/permission), retry once as an unattached upload
      if (initialFields.containsKey('doctype')) {
        AppLogger.w(
          'ApiService',
          'Attached upload_file failed (HTTP ${response.statusCode}) for $filename; retrying unattached.',
        );
        final unattachedFields = buildUploadFileFields(isPrivate: isPrivate);
        var retryResp = await sendMultipart(unattachedFields);
        if (retryResp.statusCode == 400 && retryResp.body.contains('CSRFTokenError')) {
          _csrfToken = null;
          await ensureCsrfToken();
          retryResp = await sendMultipart(unattachedFields);
        }
        if (retryResp.statusCode == 200) {
          final uploaded = _extractUploadedFileUrl(retryResp.body, isPrivate: isPrivate);
          if (uploaded != null && uploaded.isNotEmpty) return uploaded;
        }
        response = retryResp;
      }

      final errSnippet = response.body.length > 240 ? response.body.substring(0, 240) : response.body;
      AppLogger.w('ApiService', 'uploadFile failed (HTTP ${response.statusCode}) for $filename: $errSnippet');
    } catch (e) {
      if (isConnectivityError(e)) {
        _isOffline = true;
      }
      AppLogger.w('ApiService', 'uploadFile error for $filename: $e');
    }
    return null;
  }

  /// Deterministically resolves the exact ERPNext `HCP Profile Submission WF` transition plan.
  ///
  /// Strictly enforces:
  /// - ALL `Existing HCP` submissions -> action `Submit for Processing`, state `Processed`, `application_status = Applied`, `docstatus = 0` (NEVER `Draft`).
  /// - `New HCP` submissions -> action `Submit for Approval`, state `Pending Approval`, `application_status = Not Applied`, `docstatus = 0` (unless explicitly `Approved`).
  @visibleForTesting
  static ({
    String effectiveProfileAction,
    String actionToApply,
    String targetWorkflowState,
    String targetApplicationStatus,
    int targetDocstatus,
  }) resolveSubmissionWorkflowPlan({
    required String? profileAction,
    required String? hcpName,
    required String? requestedWorkflowState,
  }) {
    final cleanAction = (profileAction ?? '').trim();
    final cleanHcp = (hcpName ?? '').trim();
    final cleanWf = (requestedWorkflowState ?? '').trim();

    final bool isExistingHcp = cleanAction.toLowerCase() == 'existing hcp' ||
        cleanWf.toLowerCase() == 'processed' ||
        (cleanAction.isEmpty && cleanHcp.isNotEmpty);

    if (isExistingHcp) {
      return (
        effectiveProfileAction: 'Existing HCP',
        actionToApply: 'Submit for Processing',
        targetWorkflowState: 'Processed',
        targetApplicationStatus: 'Applied',
        targetDocstatus: 0,
      );
    }

    if (cleanWf.toLowerCase() == 'approved') {
      return (
        effectiveProfileAction: 'New HCP',
        actionToApply: 'Approve',
        targetWorkflowState: 'Approved',
        targetApplicationStatus: 'Applied',
        targetDocstatus: 1,
      );
    }

    return (
      effectiveProfileAction: 'New HCP',
      actionToApply: 'Submit for Approval',
      targetWorkflowState: 'Pending Approval',
      targetApplicationStatus: 'Not Applied',
      targetDocstatus: 0,
    );
  }

  /// Builds strictly schema-valid ERPNext fields for `HCP Profile Submission` state updates.
  /// Intentionally omits the non-existent `status` column (ERPNext uses `workflow_state` + `application_status`).
  @visibleForTesting
  static Map<String, dynamic> buildSubmissionWorkflowStateFields({
    required String targetWorkflowState,
    required String targetApplicationStatus,
    required String effectiveProfileAction,
    int targetDocstatus = 0,
    String? consentSignature,
    String? consentPhoto,
    String? hcpPhoto,
  }) {
    final fields = <String, dynamic>{
      'workflow_state': targetWorkflowState,
      'application_status': targetApplicationStatus,
      'profile_action': effectiveProfileAction,
    };
    if (targetDocstatus != 0) {
      fields['docstatus'] = targetDocstatus;
    }
    if (consentSignature != null && consentSignature.trim().isNotEmpty) {
      fields['consent_signature'] = consentSignature.trim();
    }
    if (consentPhoto != null && consentPhoto.trim().isNotEmpty) {
      fields['consent_photo'] = consentPhoto.trim();
    }
    if (hcpPhoto != null && hcpPhoto.trim().isNotEmpty) {
      fields['hcp_photo'] = hcpPhoto.trim();
    }
    return fields;
  }

  /// Detects ERPNext server-side `KeyError: 'sub_specialty'` thrown inside
  /// `hcp_profile_submission.py:render_specializations()` when transitioning an
  /// Existing HCP submission whose specialization diff contains rows without a
  /// `sub_specialty` value (e.g., all Dental specialties such as General Dentistry).
  static bool isSubSpecialtyServerKeyError(String responseBody) {
    if (responseBody.isEmpty) return false;
    final lower = responseBody.toLowerCase();
    return lower.contains("keyerror: 'sub_specialty'") ||
        lower.contains('keyerror: "sub_specialty"') ||
        (lower.contains('keyerror') && lower.contains('sub_specialty'));
  }

  /// Identifies placeholder "No Specialty" records (`SPEC-00115`) imported for
  /// doctors awaiting real specialization profiling.
  static bool isPlaceholderSpecialtyId(String? rawIdOrName) {
    final norm = (rawIdOrName ?? '').trim().toLowerCase();
    return norm == 'spec-00115' || norm == 'no specialty';
  }

  /// Extracts clean `{hcp_specialty, sub_specialty?}` rows from a submission's
  /// `table_specialties` payload in the exact schema used by `HCP.hcp_specialty`
  /// and `HCP Account.specialization`.
  static List<Map<String, dynamic>> extractSubmissionSpecialtiesForAlignment(
    Map<String, dynamic>? doc,
  ) {
    final rawList = doc?['table_specialties'] ?? doc?['specialties'];
    if (rawList is! List) return const [];
    final seen = <String>{};
    final result = <Map<String, dynamic>>[];
    for (final item in rawList) {
      if (item is! Map) continue;
      final rawSpec = (item['hcp_specialty'] ?? item['specialty'] ?? '').toString().trim();
      final specId = rawSpec.isNotEmpty
          ? LocationResolver.resolveSpecialtyId(rawSpec)
          : '';
      if (specId.isEmpty) continue;
      final rawSub = (item['sub_specialty'] ?? '').toString().trim();
      final subId = (rawSub.isNotEmpty && rawSub != '-' && rawSub.toLowerCase() != 'none')
          ? LocationResolver.resolveSpecialtyId(rawSub)
          : '';
      final key = '${specId.toLowerCase()}::${subId.toLowerCase()}';
      if (seen.add(key)) {
        result.add({
          'hcp_specialty': specId,
          if (subId.isNotEmpty) 'sub_specialty': subId,
        });
      }
    }
    return result;
  }

  /// Builds an additive union of existing universal `HCP` specialties and newly
  /// submitted specialties, stripping placeholder `SPEC-00115` ("No Specialty")
  /// once at least one real specialty is present.
  static List<Map<String, dynamic>> mergeAdditiveHcpSpecialties(
    List<Map<String, dynamic>> existingSpecs,
    List<Map<String, dynamic>> submittedSpecs,
  ) {
    final seen = <String>{};
    final merged = <Map<String, dynamic>>[];
    for (final row in [...existingSpecs, ...submittedSpecs]) {
      final specId = (row['hcp_specialty'] ?? '').toString().trim();
      if (specId.isEmpty) continue;
      final subId = (row['sub_specialty'] ?? '').toString().trim();
      final key = '${specId.toLowerCase()}::${subId.toLowerCase()}';
      if (seen.add(key)) {
        merged.add({
          'hcp_specialty': specId,
          if (subId.isNotEmpty) 'sub_specialty': subId,
        });
      }
    }
    final hasRealSpec = merged.any(
      (r) => !isPlaceholderSpecialtyId(r['hcp_specialty']?.toString()),
    );
    if (hasRealSpec) {
      merged.removeWhere(
        (r) => isPlaceholderSpecialtyId(r['hcp_specialty']?.toString()),
      );
    }
    return merged;
  }

  /// Authoritatively transitions an `HCP Profile Submission` on ERPNext to [targetWfState]
  /// (e.g. `Processed` for every `Existing HCP`) with fresh-doc `apply_workflow` retries,
  /// schema-valid `set_value` / `PUT` fallbacks, and live `GET` verification so no submitted
  /// Existing HCP record is silently left stranded in `Draft`.
  @visibleForTesting
  Future<({bool confirmed, Map<String, dynamic>? serverDoc, String liveWorkflowState})>
      ensureSubmissionWorkflowState({
    required String submissionName,
    required String effectiveProfileAction,
    required String actionToApply,
    required String targetWfState,
    required String targetAppStatus,
    int targetDocstatus = 0,
    Map<String, dynamic>? seedDoc,
    String? linkedSurveyResponseName,
    Map<String, String> missingMediaFallback = const {},
    int maxAttempts = 3,
  }) async {
    final wfUrl = Uri.parse('$baseUrl/api/method/frappe.model.workflow.apply_workflow');
    final docUrl = Uri.parse('$baseUrl/api/resource/HCP%20Profile%20Submission/${Uri.encodeComponent(submissionName)}');
    final setValUrl = Uri.parse('$baseUrl/api/method/frappe.client.set_value');

    Future<http.Response> sendHttp(String method, Uri targetUri, [Map<String, dynamic>? bodyMap]) async {
      if (workflowHttpOverrideForTesting != null) {
        return workflowHttpOverrideForTesting!(method, targetUri, bodyMap);
      }
      if (method == 'GET') {
        return http.get(targetUri, headers: _headers).timeout(const Duration(seconds: 12));
      }
      await ensureCsrfToken();
      Future<http.Response> dispatch() {
        final encoded = jsonEncode(bodyMap ?? const <String, dynamic>{});
        if (method == 'PUT') {
          return http.put(targetUri, headers: _headers, body: encoded).timeout(const Duration(seconds: 12));
        }
        return http.post(targetUri, headers: _headers, body: encoded).timeout(const Duration(seconds: 12));
      }

      var resp = await dispatch();
      if (resp.statusCode == 400 && resp.body.contains('CSRFTokenError')) {
        _csrfToken = null;
        await ensureCsrfToken();
        resp = await dispatch();
      }
      return resp;
    }

    Future<Map<String, dynamic>?> fetchFreshDoc() async {
      for (int attempt = 0; attempt < 2; attempt++) {
        try {
          final resp = await sendHttp('GET', docUrl);
          if (resp.statusCode == 200) {
            final decoded = jsonDecode(resp.body);
            if (decoded is Map && decoded['data'] is Map) {
              return Map<String, dynamic>.from(decoded['data'] as Map);
            }
          }
        } catch (e) {
          AppLogger.d('ApiService', '[WORKFLOW] Fresh GET notice ($submissionName, try ${attempt + 1}): $e');
        }
        if (attempt == 0 && workflowRetryDelayForTesting > Duration.zero) {
          await Future.delayed(workflowRetryDelayForTesting);
        }
      }
      return null;
    }

    String extractState(Map<String, dynamic>? doc) {
      if (doc == null) return '';
      return (doc['workflow_state'] ?? '').toString().trim();
    }

    bool matchesTarget(Map<String, dynamic>? doc) {
      final st = extractState(doc);
      return st.isNotEmpty && st.toLowerCase() == targetWfState.toLowerCase();
    }

    Map<String, dynamic> buildStateFieldsFor(Map<String, dynamic>? currentDoc) {
      String? missingField(String key) {
        final fallbackVal = (missingMediaFallback[key] ?? '').trim();
        if (fallbackVal.isEmpty) return null;
        final liveVal = (currentDoc?[key] ?? '').toString().trim();
        return liveVal.isEmpty ? fallbackVal : null;
      }

      return buildSubmissionWorkflowStateFields(
        targetWorkflowState: targetWfState,
        targetApplicationStatus: targetAppStatus,
        effectiveProfileAction: effectiveProfileAction,
        targetDocstatus: targetDocstatus,
        consentSignature: missingField('consent_signature'),
        consentPhoto: missingField('consent_photo'),
        hcpPhoto: missingField('hcp_photo'),
      );
    }

    Map<String, dynamic>? latestDoc = await fetchFreshDoc();
    if (matchesTarget(latestDoc)) {
      // Align application_status or missing media only if needed, without disturbing confirmed workflow_state
      final needsAppStatusAlign = (latestDoc?['application_status'] ?? '').toString().trim() != targetAppStatus;
      final missingMediaToPatch = <String, dynamic>{};
      for (final entry in missingMediaFallback.entries) {
        if (entry.value.trim().isNotEmpty && (latestDoc?[entry.key] ?? '').toString().trim().isEmpty) {
          missingMediaToPatch[entry.key] = entry.value.trim();
        }
      }
      if (needsAppStatusAlign || missingMediaToPatch.isNotEmpty) {
        try {
          await sendHttp('POST', setValUrl, {
            'doctype': 'HCP Profile Submission',
            'name': submissionName,
            'fieldname': {
              if (needsAppStatusAlign) 'application_status': targetAppStatus,
              ...missingMediaToPatch,
            },
          });
          latestDoc = await fetchFreshDoc() ?? latestDoc;
        } catch (_) {}
      }
      return (
        confirmed: true,
        serverDoc: latestDoc,
        liveWorkflowState: extractState(latestDoc),
      );
    }

    bool confirmed = false;
    bool hitSubSpecialtyKeyError = false;
    bool recoveredViaSubSpecialtyBypass = false;
    final String preservedChangeSummaryHtml =
        (seedDoc?['change_summary_html'] ?? latestDoc?['change_summary_html'] ?? '').toString().trim();
    final String preservedChangesJson =
        (seedDoc?['changes_json'] ?? latestDoc?['changes_json'] ?? '').toString().trim();

    // Stage 1: Authoritative Frappe apply_workflow with fresh-doc refresh on each retry
    for (int attempt = 0; attempt < maxAttempts; attempt++) {
      if (attempt > 0) {
        if (workflowRetryDelayForTesting > Duration.zero) {
          await Future.delayed(workflowRetryDelayForTesting * attempt);
        }
        latestDoc = await fetchFreshDoc() ?? latestDoc;
        if (matchesTarget(latestDoc)) {
          confirmed = true;
          break;
        }
      }

      final docParam = <String, dynamic>{
        if (seedDoc != null) ...seedDoc,
        if (latestDoc != null) ...latestDoc,
        'doctype': 'HCP Profile Submission',
        'name': submissionName,
        'profile_action': effectiveProfileAction,
        if (linkedSurveyResponseName != null && linkedSurveyResponseName.isNotEmpty)
          'survey_response': linkedSurveyResponseName,
      };
      docParam.remove('status');

      try {
        final wfResp = await sendHttp('POST', wfUrl, {
          'doc': docParam,
          'action': actionToApply,
        });
        if (wfResp.statusCode == 200) {
          try {
            final wfBody = jsonDecode(wfResp.body);
            final wfMsg = wfBody is Map ? (wfBody['message'] ?? wfBody['data']) : null;
            if (wfMsg is Map) {
              final wfMap = Map<String, dynamic>.from(wfMsg);
              if (matchesTarget(wfMap)) {
                latestDoc = wfMap;
                confirmed = true;
                break;
              }
            }
          } catch (_) {}
          // Re-verify live state via GET after HTTP 200
          final verified = await fetchFreshDoc();
          if (verified != null) {
            latestDoc = verified;
            if (matchesTarget(verified)) {
              confirmed = true;
              break;
            }
          }
        } else {
          final snippet = wfResp.body.length > 260 ? wfResp.body.substring(0, 260) : wfResp.body;
          AppLogger.w(
            'ApiService',
            'apply_workflow ($actionToApply on $submissionName, attempt ${attempt + 1}/$maxAttempts) non-200: ${wfResp.statusCode} - $snippet',
          );
          if (isSubSpecialtyServerKeyError(wfResp.body)) {
            hitSubSpecialtyKeyError = true;
            break;
          }
        }
      } catch (e) {
        AppLogger.w(
          'ApiService',
          'apply_workflow ($actionToApply on $submissionName, attempt ${attempt + 1}/$maxAttempts) error: $e',
        );
      }
    }

    // Stage 1B: Safe client-side recovery for ERPNext's `KeyError: 'sub_specialty'` bug
    // in `hcp_profile_submission.py:render_specializations()` on Existing HCP updates.
    // Temporarily aligns the compared specialization child tables to match the submission
    // so `apply_workflow('Submit for Processing')` completes cleanly to `Processed`, then
    // immediately restores all HCP Accounts and commits the additive HCP specialties.
    if (!confirmed &&
        hitSubSpecialtyKeyError &&
        targetWfState.toLowerCase() == 'processed') {
      final hcpId = (latestDoc?['hcp_name'] ?? seedDoc?['hcp_name'] ?? '').toString().trim();
      final exactSubSpecs = extractSubmissionSpecialtiesForAlignment(latestDoc ?? seedDoc);
      if (hcpId.isNotEmpty && hcpId != 'NEW-HCP' && exactSubSpecs.isNotEmpty) {
        AppLogger.w(
          'ApiService',
          '[SUBMISSION] Detected ERPNext KeyError(sub_specialty) on $submissionName ($hcpId); executing safe specialization-alignment recovery.',
        );
        final hcpUrl = Uri.parse('$baseUrl/api/resource/HCP/${Uri.encodeComponent(hcpId)}');
        final accListUrl = Uri.parse(
          '$baseUrl/api/resource/HCP%20Account?fields=${Uri.encodeQueryComponent('["name"]')}&filters=${Uri.encodeQueryComponent(jsonEncode([['hcp', '=', hcpId]]))}&limit_page_length=0',
        );

        List<Map<String, dynamic>>? origHcpSpecs;
        bool hcpAligned = false;
        final Map<String, List<Map<String, dynamic>>> origAccountSpecs = {};
        final Set<String> alignedAccounts = {};

        List<Map<String, dynamic>> extractChildSpecs(dynamic rawRows) {
          if (rawRows is! List) return <Map<String, dynamic>>[];
          final out = <Map<String, dynamic>>[];
          for (final r in rawRows) {
            if (r is! Map) continue;
            final sp = (r['hcp_specialty'] ?? '').toString().trim();
            if (sp.isEmpty) continue;
            final sub = (r['sub_specialty'] ?? '').toString().trim();
            out.add({
              'hcp_specialty': sp,
              if (sub.isNotEmpty) 'sub_specialty': sub,
            });
          }
          return out;
        }

        try {
          // 1. Snapshot HCP.hcp_specialty
          try {
            final hcpResp = await sendHttp('GET', hcpUrl);
            if (hcpResp.statusCode == 200) {
              final decoded = jsonDecode(hcpResp.body);
              if (decoded is Map && decoded['data'] is Map) {
                final hcpData = Map<String, dynamic>.from(decoded['data'] as Map);
                origHcpSpecs = extractChildSpecs(hcpData['hcp_specialty']);
              }
            }
          } catch (e) {
            AppLogger.w('ApiService', '[SUBMISSION] Snapshot HCP $hcpId notice: $e');
          }

          // 2. Snapshot all HCP Accounts linked to this HCP
          try {
            final accListResp = await sendHttp('GET', accListUrl);
            if (accListResp.statusCode == 200) {
              final decoded = jsonDecode(accListResp.body);
              final rows = (decoded is Map && decoded['data'] is List) ? decoded['data'] as List : const [];
              for (final row in rows) {
                final accName = (row is Map ? row['name'] : null)?.toString().trim() ?? '';
                if (accName.isEmpty) continue;
                final accUrl = Uri.parse('$baseUrl/api/resource/HCP%20Account/${Uri.encodeComponent(accName)}');
                try {
                  final accResp = await sendHttp('GET', accUrl);
                  if (accResp.statusCode == 200) {
                    final accDecoded = jsonDecode(accResp.body);
                    if (accDecoded is Map && accDecoded['data'] is Map) {
                      final accData = Map<String, dynamic>.from(accDecoded['data'] as Map);
                      origAccountSpecs[accName] = extractChildSpecs(accData['specialization']);
                    }
                  }
                } catch (_) {}
              }
            }
          } catch (e) {
            AppLogger.w('ApiService', '[SUBMISSION] Snapshot HCP Accounts for $hcpId notice: $e');
          }

          // 3. Temporarily align HCP & linked HCP Accounts to submission's table_specialties
          if (origHcpSpecs != null) {
            final putHcp = await sendHttp('PUT', hcpUrl, {'hcp_specialty': exactSubSpecs});
            if (putHcp.statusCode == 200) hcpAligned = true;
          }
          for (final accName in origAccountSpecs.keys) {
            final accUrl = Uri.parse('$baseUrl/api/resource/HCP%20Account/${Uri.encodeComponent(accName)}');
            final putAcc = await sendHttp('PUT', accUrl, {'specialization': exactSubSpecs});
            if (putAcc.statusCode == 200) alignedAccounts.add(accName);
          }

          // 4. Retry authoritative apply_workflow('Submit for Processing')
          latestDoc = await fetchFreshDoc() ?? latestDoc;
          final recoveryDocParam = <String, dynamic>{
            if (seedDoc != null) ...seedDoc,
            if (latestDoc != null) ...latestDoc,
            'doctype': 'HCP Profile Submission',
            'name': submissionName,
            'profile_action': effectiveProfileAction,
            if (linkedSurveyResponseName != null && linkedSurveyResponseName.isNotEmpty)
              'survey_response': linkedSurveyResponseName,
          };
          recoveryDocParam.remove('status');

          final wfResp = await sendHttp('POST', wfUrl, {
            'doc': recoveryDocParam,
            'action': actionToApply,
          });
          if (wfResp.statusCode == 200) {
            try {
              final wfBody = jsonDecode(wfResp.body);
              final wfMsg = wfBody is Map ? (wfBody['message'] ?? wfBody['data']) : null;
              if (wfMsg is Map) {
                final wfMap = Map<String, dynamic>.from(wfMsg);
                if (matchesTarget(wfMap)) {
                  latestDoc = wfMap;
                  confirmed = true;
                  recoveredViaSubSpecialtyBypass = true;
                }
              }
            } catch (_) {}
            if (!confirmed) {
              final verified = await fetchFreshDoc();
              if (verified != null) {
                latestDoc = verified;
                if (matchesTarget(verified)) {
                  confirmed = true;
                  recoveredViaSubSpecialtyBypass = true;
                }
              }
            }
          } else {
            AppLogger.w(
              'ApiService',
              '[SUBMISSION] Stage 1B recovery apply_workflow on $submissionName returned HTTP ${wfResp.statusCode}.',
            );
          }
        } catch (e) {
          AppLogger.w('ApiService', '[SUBMISSION] Stage 1B recovery error on $submissionName: $e');
        } finally {
          // 5. Guaranteed restoration: restore every HCP Account snapshot untouched,
          // and restore HCP.hcp_specialty (additive union if confirmed, exact snapshot if not).
          for (final accName in alignedAccounts) {
            final snapshot = origAccountSpecs[accName];
            if (snapshot == null) continue;
            try {
              final accUrl = Uri.parse('$baseUrl/api/resource/HCP%20Account/${Uri.encodeComponent(accName)}');
              await sendHttp('PUT', accUrl, {'specialization': snapshot});
            } catch (e) {
              AppLogger.w('ApiService', '[SUBMISSION] Restore HCP Account $accName notice: $e');
            }
          }
          if (hcpAligned && origHcpSpecs != null) {
            final finalHcpSpecs = confirmed
                ? mergeAdditiveHcpSpecialties(origHcpSpecs, exactSubSpecs)
                : origHcpSpecs;
            try {
              await sendHttp('PUT', hcpUrl, {'hcp_specialty': finalHcpSpecs});
            } catch (e) {
              AppLogger.w('ApiService', '[SUBMISSION] Restore HCP $hcpId notice: $e');
            }
          }
        }
      }
    }

    // Stage 2: Schema-clean direct alignment fallbacks ONLY if server did not confirm targetWfState
    if (!confirmed) {
      AppLogger.w(
        'ApiService',
        '[SUBMISSION] $submissionName still "${extractState(latestDoc)}" after apply_workflow (expected $targetWfState); running schema-clean set_value + PUT recovery.',
      );
      final cleanFields = buildStateFieldsFor(latestDoc);

      // 2a. Multi-field frappe.client.set_value (strictly without invalid `status` column)
      try {
        final svResp = await sendHttp('POST', setValUrl, {
          'doctype': 'HCP Profile Submission',
          'name': submissionName,
          'fieldname': cleanFields,
        });
        if (svResp.statusCode == 200) {
          final verified = await fetchFreshDoc();
          if (verified != null) latestDoc = verified;
          if (matchesTarget(latestDoc)) {
            confirmed = true;
          }
        } else {
          AppLogger.w('ApiService', 'State alignment set_value ($submissionName) non-200: ${svResp.statusCode}');
        }
      } catch (e) {
        AppLogger.w('ApiService', 'State alignment set_value ($submissionName) error: $e');
      }

      // 2b. REST PUT fallback
      if (!confirmed) {
        try {
          final putResp = await sendHttp('PUT', docUrl, cleanFields);
          if (putResp.statusCode == 200) {
            final verified = await fetchFreshDoc();
            if (verified != null) latestDoc = verified;
            if (matchesTarget(latestDoc)) {
              confirmed = true;
            }
          } else {
            AppLogger.w('ApiService', 'State alignment PUT ($submissionName) non-200: ${putResp.statusCode}');
          }
        } catch (e) {
          AppLogger.w('ApiService', 'State alignment PUT ($submissionName) error: $e');
        }
      }

      // 2c. Scalar frappe.client.set_value fallback for workflow_state, application_status, profile_action
      if (!confirmed) {
        for (final entry in {
          'profile_action': effectiveProfileAction,
          'application_status': targetAppStatus,
          'workflow_state': targetWfState,
        }.entries) {
          try {
            await sendHttp('POST', setValUrl, {
              'doctype': 'HCP Profile Submission',
              'name': submissionName,
              'fieldname': entry.key,
              'value': entry.value,
            });
          } catch (_) {}
        }
        final verified = await fetchFreshDoc();
        if (verified != null) latestDoc = verified;
        if (matchesTarget(latestDoc)) {
          confirmed = true;
        }
      }

      // 2d. One final apply_workflow attempt using the freshest server doc after profile_action/application_status alignment
      if (!confirmed && latestDoc != null) {
        try {
          final finalDocParam = <String, dynamic>{
            ...latestDoc,
            'doctype': 'HCP Profile Submission',
            'name': submissionName,
            'profile_action': effectiveProfileAction,
          };
          finalDocParam.remove('status');
          final finalResp = await sendHttp('POST', wfUrl, {
            'doc': finalDocParam,
            'action': actionToApply,
          });
          if (finalResp.statusCode == 200) {
            final verified = await fetchFreshDoc();
            if (verified != null) latestDoc = verified;
            if (matchesTarget(latestDoc)) {
              confirmed = true;
            }
          }
        } catch (_) {}
      }
    } else {
      // Confirmed via apply_workflow: still restore any missing media, application_status,
      // or the rich mobile Summary of Changes (if Stage 1B bypassed ERPNext's sub_specialty bug)
      // without touching workflow_state.
      final needsAppStatus = (latestDoc?['application_status'] ?? '').toString().trim() != targetAppStatus;
      final patchFields = <String, dynamic>{
        if (needsAppStatus) 'application_status': targetAppStatus,
        if (recoveredViaSubSpecialtyBypass && preservedChangeSummaryHtml.isNotEmpty)
          'change_summary_html': preservedChangeSummaryHtml,
        if (recoveredViaSubSpecialtyBypass && preservedChangesJson.isNotEmpty)
          'changes_json': preservedChangesJson,
      };
      for (final entry in missingMediaFallback.entries) {
        if (entry.value.trim().isNotEmpty && (latestDoc?[entry.key] ?? '').toString().trim().isEmpty) {
          patchFields[entry.key] = entry.value.trim();
        }
      }
      if (patchFields.isNotEmpty) {
        try {
          await sendHttp('POST', setValUrl, {
            'doctype': 'HCP Profile Submission',
            'name': submissionName,
            'fieldname': patchFields,
          });
          latestDoc = await fetchFreshDoc() ?? latestDoc;
        } catch (_) {}
      }
    }

    return (
      confirmed: confirmed || matchesTarget(latestDoc),
      serverDoc: latestDoc,
      liveWorkflowState: extractState(latestDoc),
    );
  }

  /// Create a new HCP Profile Submission record
  Future<HcpProfileSubmission> createSubmission(HcpProfileSubmission submission) async {
    final url = Uri.parse('$baseUrl/api/resource/HCP%20Profile%20Submission');
    try {
      final payload = submission.toJson();

      // Frappe workflow requires insertion in Draft state first.
      // Transitions (Draft → Pending Approval → Approved / Processed) are applied AFTER creation.
      final targetWorkflow = submission.workflowState ?? 'Pending Approval';
      final targetAppStatus = submission.applicationStatus ?? ((targetWorkflow == 'Approved' || targetWorkflow == 'Processed') ? 'Applied' : 'Not Applied');
      payload['application_status'] = targetAppStatus;
      payload.remove('workflow_state');
      payload.remove('status');
      payload['docstatus'] = 0;

      // Ensure consent_photo does not exceed column size (upload to ERPNext /files/ if base64)
      if (payload['consent_photo'] != null) {
        final cp = payload['consent_photo'].toString().trim();
        if (cp.startsWith('local-file://')) {
          payload.remove('consent_photo');
        } else if (cp.startsWith('data:') || cp.length > 200) {
          try {
            Uint8List? rawBytes;
            if (cp.contains(',')) {
              rawBytes = base64Decode(cp.split(',').last.trim());
            } else {
              rawBytes = base64Decode(cp.trim());
            }
            final uploadedUrl = await uploadFile(
              bytes: rawBytes,
              filename: 'consent_${DateTime.now().millisecondsSinceEpoch}.jpg',
              doctype: 'HCP Profile Submission',
              fieldname: 'consent_photo',
            );
            if (uploadedUrl != null && uploadedUrl.isNotEmpty) {
              payload['consent_photo'] = uploadedUrl;
            } else {
              payload.remove('consent_photo');
            }
          } catch (e) {
            AppLogger.d('ApiService', 'Could not upload consent_photo base64: $e');
            payload.remove('consent_photo');
          }
        }
      }

      // Ensure hcp_photo does not exceed column size (upload to ERPNext /files/ if base64)
      if (payload['hcp_photo'] != null) {
        final hp = payload['hcp_photo'].toString().trim();
        if (hp.startsWith('local-file://')) {
          payload.remove('hcp_photo');
        } else if (hp.startsWith('data:') || hp.length > 200) {
          try {
            Uint8List? rawBytes;
            if (hp.contains(',')) {
              rawBytes = base64Decode(hp.split(',').last.trim());
            } else {
              rawBytes = base64Decode(hp.trim());
            }
            final uploadedUrl = await uploadFile(
              bytes: rawBytes,
              filename: 'hcp_${DateTime.now().millisecondsSinceEpoch}.jpg',
              doctype: 'HCP Profile Submission',
              fieldname: 'hcp_photo',
            );
            if (uploadedUrl != null && uploadedUrl.isNotEmpty) {
              payload['hcp_photo'] = uploadedUrl;
            } else {
              payload.remove('hcp_photo');
            }
          } catch (e) {
            AppLogger.d('ApiService', 'Could not upload hcp_photo base64: $e');
            payload.remove('hcp_photo');
          }
        }
      }

      // Pre-warm needed reference lookups in parallel (0ms when TTL caches are already warm)
      final bool hasSpecRows = payload['table_specialties'] is List && (payload['table_specialties'] as List).isNotEmpty;
      final bool hasWpRows = payload['table_workplaces'] is List && (payload['table_workplaces'] as List).isNotEmpty;
      final Future<List<Specialization>>? specsFuture =
          hasSpecRows ? fetchSpecializations().catchError((_) => <Specialization>[]) : null;
      final Future<List<Institution>>? instsFuture =
          hasWpRows ? fetchInstitutions().catchError((_) => <Institution>[]) : null;
      final Future<List<PsgcLocation>>? psgcFuture =
          hasWpRows ? fetchPsgcLocations().catchError((_) => <PsgcLocation>[]) : null;

      // Ensure table_specialties fields store valid Link IDs for Frappe Link fields and human-readable names in data fields
      if (hasSpecRows) {
        final specs = await specsFuture!;
        final List<Map<String, dynamic>> cleanSpecs = [];
        for (var item in (payload['table_specialties'] as List)) {
          if (item is Map<String, dynamic>) {
            final map = Map<String, dynamic>.from(item);
            final isPref = (map['preferred'] == 1 || map['preferred'] == true ||
                map['is_preferred'] == 1 || map['is_preferred'] == true ||
                map['is_primary'] == 1 || map['is_primary'] == true ||
                map['primary'] == 1 || map['primary'] == true);
            map['preferred'] = isPref ? 1 : 0;
            map['is_preferred'] = isPref ? 1 : 0;
            map['is_primary'] = isPref ? 1 : 0;
            map['primary'] = isPref ? 1 : 0;

            final rawSpec = (map['specialty_name'] ?? map['specialty'] ?? map['hcp_specialty'] ?? '').toString().trim();
            if (rawSpec.isNotEmpty) {
              final specId = LocationResolver.resolveSpecialtyId(rawSpec, specs.isNotEmpty ? specs : null);
              final specName = LocationResolver.resolveSpecialtyName(rawSpec, specs.isNotEmpty ? specs : null);
              final finalId = specId.isNotEmpty ? specId : rawSpec;
              final finalName = specName.isNotEmpty ? specName : rawSpec;
              map['hcp_specialty'] = finalId;
              map['specialty'] = finalId;
              map['specialty_name'] = finalName;
            }
            final rawSub = (map['sub_specialty_name'] ?? map['sub_specialty'] ?? '').toString().trim();
            if (rawSub.isNotEmpty && rawSub != 'None' && rawSub != '-') {
              final subId = LocationResolver.resolveSpecialtyId(rawSub, specs.isNotEmpty ? specs : null);
              final subName = LocationResolver.resolveSpecialtyName(rawSub, specs.isNotEmpty ? specs : null);
              final finalSubId = subId.isNotEmpty ? subId : rawSub;
              final finalSubName = subName.isNotEmpty ? subName : rawSub;
              map['sub_specialty'] = finalSubId;
              map['sub_specialty_name'] = finalSubName;
            } else {
              map.remove('sub_specialty');
              map.remove('sub_specialty_name');
            }
            cleanSpecs.add(map);
          }
        }
        payload['table_specialties'] = cleanSpecs;
      }

      // Ensure table_workplaces fields store valid Link IDs for Frappe Link fields and human-readable names in data fields
      if (hasWpRows) {
        final insts = await instsFuture!;
        final psgc = await psgcFuture!;
        final List<Map<String, dynamic>> cleanWps = [];
        for (var item in (payload['table_workplaces'] as List)) {
          if (item is Map<String, dynamic>) {
            final map = Map<String, dynamic>.from(item);
            final isPref = (map['preferred'] == 1 || map['preferred'] == true ||
                map['is_preferred'] == 1 || map['is_preferred'] == true ||
                map['is_primary'] == 1 || map['is_primary'] == true ||
                map['primary'] == 1 || map['primary'] == true);
            map['preferred'] = isPref ? 1 : 0;
            map['is_preferred'] = isPref ? 1 : 0;
            map['is_primary'] = isPref ? 1 : 0;
            map['primary'] = isPref ? 1 : 0;

            final rawWp = (map['workplace_name'] ?? map['workplace'] ?? map['hcp_workplace'] ?? map['address'] ?? '').toString().trim();
            final rawCity = (map['city_municipality'] ?? map['city_title'] ?? map['city_name'] ?? map['city'] ?? '').toString().trim();
            final rawProv = (map['province_name'] ?? map['province_title'] ?? map['province'] ?? '').toString().trim();
            final rawReg = (map['region_name'] ?? map['region_title'] ?? map['region'] ?? '').toString().trim();

            if (rawWp.isNotEmpty) {
              final candidateMatch = insts.where((i) =>
                  i.name == rawWp ||
                  i.name.toLowerCase() == rawWp.toLowerCase() ||
                  i.institutionName.toLowerCase() == rawWp.toLowerCase()
              ).firstOrNull;

              if (candidateMatch != null && candidateMatch.isRejected) {
                throw Exception('Cannot submit doctor profile: Workplace "${candidateMatch.institutionName}" was rejected by SFE Specialist. Please modify and resubmit via Institution Submission.');
              }

              final resolvedLoc = LocationResolver.resolveCompleteWorkplaceLocation(
                institutionIdOrName: rawWp,
                institutionName: candidateMatch?.institutionName ?? rawWp,
                cityIdOrName: rawCity.isNotEmpty ? rawCity : (candidateMatch?.rawCityMunicipality ?? candidateMatch?.cityMunicipality),
                provinceIdOrName: rawProv.isNotEmpty ? rawProv : (candidateMatch?.rawProvinceName ?? candidateMatch?.provinceName),
                regionIdOrName: rawReg.isNotEmpty ? rawReg : (candidateMatch?.rawRegionName ?? candidateMatch?.regionName),
                streetAddress: candidateMatch?.streetAddress,
                institutions: insts,
                dynamicLocations: psgc,
              );

              String resolvedWpId = resolvedLoc.workplaceId;
              // If live institutions weren't loaded or candidate wasn't verified on server, look up live ID now
              if (!_isOffline && (candidateMatch == null || insts.length <= 200)) {
                final searchTerm = candidateMatch?.institutionName.isNotEmpty == true
                    ? candidateMatch!.institutionName
                    : (resolvedLoc.workplaceName.isNotEmpty && resolvedLoc.workplaceName != 'Workplace'
                        ? resolvedLoc.workplaceName
                        : LocationResolver.resolveInstitutionName(rawWp, insts));
                if (searchTerm.isNotEmpty && !searchTerm.toUpperCase().startsWith('INST-')) {
                  final liveId = await _lookupLiveInstitutionId(searchTerm);
                  if (liveId != null && liveId.isNotEmpty) {
                    resolvedWpId = liveId;
                  }
                }
              }

              map['hcp_workplace'] = resolvedWpId;
              map['workplace'] = resolvedWpId;
              map['workplace_name'] = resolvedLoc.workplaceName;
              map['address'] = resolvedLoc.workplaceName;
              map['city_municipality'] = resolvedLoc.cityId;
              map['city'] = resolvedLoc.cityId;
              map['city_title'] = resolvedLoc.cityName;
              map['city_name'] = resolvedLoc.cityName;
              map['province_name'] = resolvedLoc.provinceId;
              map['province'] = resolvedLoc.provinceId;
              map['province_title'] = resolvedLoc.provinceName;
              map['region_name'] = resolvedLoc.regionId;
              map['region_title'] = resolvedLoc.regionName;
            }
            cleanWps.add(map);
          }
        }
        payload['table_workplaces'] = cleanWps;

        // Guarantee parent payload region_name, province_name, city_municipality, institution match resolved live IDs!
        if (cleanWps.isNotEmpty) {
          final prefMap = cleanWps.firstWhere((w) => w['preferred'] == 1, orElse: () => cleanWps.first);
          final resolvedParentInst = (prefMap['hcp_workplace'] ?? prefMap['workplace_name'] ?? '').toString().trim();
          if (resolvedParentInst.isNotEmpty) {
            payload['institution'] = resolvedParentInst;
          }
          if (payload['city_municipality'] == null || payload['city_municipality'].toString().trim().isEmpty) {
            payload['city_municipality'] = prefMap['city_municipality'];
          }
          if (payload['province_name'] == null || payload['province_name'].toString().trim().isEmpty) {
            payload['province_name'] = prefMap['province_name'];
          }
          if (payload['region_name'] == null || payload['region_name'].toString().trim().isEmpty) {
            final regFromProv = LocationResolver.resolveRegionFromProvince(prefMap['province_title'] ?? prefMap['province_name']);
            final regId = LocationResolver.resolveRegionId(regFromProv);
            payload['region_name'] = regId.isNotEmpty ? regId : (prefMap['region_name'] ?? '1300000000');
          }
        }
      }

      // Ensure table_contact_info fields preserve preferred flags
      if (payload['table_contact_info'] is List && (payload['table_contact_info'] as List).isNotEmpty) {
        final List<Map<String, dynamic>> cleanContacts = [];
        for (var item in (payload['table_contact_info'] as List)) {
          if (item is Map<String, dynamic>) {
            final map = Map<String, dynamic>.from(item);
            final isPref = (map['preferred'] == 1 || map['preferred'] == true ||
                map['is_preferred'] == 1 || map['is_preferred'] == true ||
                map['is_primary'] == 1 || map['is_primary'] == true ||
                map['primary'] == 1 || map['primary'] == true);
            map['preferred'] = isPref ? 1 : 0;
            map['is_preferred'] = isPref ? 1 : 0;
            map['is_primary'] = isPref ? 1 : 0;
            map['primary'] = isPref ? 1 : 0;
            cleanContacts.add(map);
          }
        }
        payload['table_contact_info'] = cleanContacts;
      }

      // Ensure profile_action is explicitly set according to doctor status
      final effectiveProfileAction = (submission.profileAction != null && submission.profileAction!.isNotEmpty)
          ? submission.profileAction!
          : (payload['profile_action'] != null && payload['profile_action'].toString().isNotEmpty
              ? payload['profile_action'].toString()
              : (targetWorkflow == 'Processed' || submission.hcpName.isNotEmpty ? 'Existing HCP' : 'New HCP'));
      payload['profile_action'] = effectiveProfileAction;

      // Ensure mandatory fields required by ERPNext are set with valid defaults
      final mn = (payload['middle_name'] ?? submission.middleName ?? '').toString().trim();
      payload['middle_name'] = (mn.isNotEmpty && mn != '-') ? mn : '-';

      final ht = (payload['hcp_type'] ?? submission.hcpType ?? '').toString().trim();
      payload['hcp_type'] = ht.isNotEmpty ? LocationResolver.resolveHcpTypeId(ht) : 'HCP-TYPE-01';

      final hp = (payload['hcp_practice'] ?? submission.hcpPractice ?? '').toString().trim();
      payload['hcp_practice'] = HcpPracticeResolver.resolveValidPractice(
        hp,
        allowedOptions: _cachedPracticeOptionsByDoctype['HCP Profile Submission'] ?? _cachedHcpPracticeOptions,
        fallback: 'Dispensing',
      );
      if (payload['birth_date'] == null || payload['birth_date'].toString().trim().isEmpty) {
        payload.remove('birth_date');
      }
      if (payload['prc_number'] == null || payload['prc_number'].toString().trim().isEmpty) {
        payload.remove('prc_number');
      }

      // Ensure account_or_program resolves to exact ERPNext Branch primary key (e.g. RTMD, FONTERRA ANMUM, etc.)
      final rawProg = (payload['account_or_program'] ?? submission.accountOrProgram ?? '').toString().trim();
      if (rawProg.isNotEmpty) {
        payload['account_or_program'] = LocationResolver.resolveProgramBranch(rawProg);
      }

      // Automatically detect and set accurate Territory Code and Territory Manager upon submission
      if (payload['territory'] == null || payload['territory'].toString().trim().isEmpty ||
          payload['sales_person'] == null || payload['sales_person'].toString().trim().isEmpty) {
        try {
          final targetProg = rawProg.isNotEmpty ? rawProg : selectedProgram;
          final submittingUser = (payload['user_id'] ?? payload['medrep_email'] ?? loggedInEmail ?? '').toString().trim();
          final resolvedTerritory = await resolveUserTerritory(
            userEmail: submittingUser,
            program: targetProg,
            currentTerritory: payload['territory']?.toString(),
            currentSalesPerson: payload['sales_person']?.toString(),
          );
          if (payload['territory'] == null || payload['territory'].toString().trim().isEmpty) {
            payload['territory'] = resolvedTerritory.territoryCode;
          }
          if (payload['sales_person'] == null || payload['sales_person'].toString().trim().isEmpty) {
            payload['sales_person'] = resolvedTerritory.territoryManager;
          }
        } catch (e) {
          AppLogger.d('ApiService', '[SUBMISSION] Territory auto-detection fallback error: $e');
        }
      }

      // Remove non-schema / temporary / mock keys before sending to ERPNext, ensuring all valid doctype fields are preserved
      final allowedDoctypeFields = {
        'doctype',
        'name',
        'hcp_name',
        'hcp_full_name',
        'first_name',
        'middle_name',
        'last_name',
        'show_hcp_form',
        'birth_date',
        'prc_number',
        'hcp_photo',
        'consent_privacy_understood',
        'opt_in_person',
        'opt_email',
        'opt_telephone',
        'opt_sms',
        'opt_no_thanks',
        'consent_signature',
        'consent_photo',
        'hcp_type',
        'hcp_practice',
        'profile_action',
        'table_specialties',
        'table_workplaces',
        'table_contact_info',
        'region_name',
        'province_name',
        'city_municipality',
        'barangay_name',
        'institution',
        'account_or_program',
        'territory',
        'sales_person',
        'user_id',
        'medrep_email',
        'survey_template',
        'survey_template_title',
        'survey_response',
        'answers',
        'submission_date',
        'valid_from',
        'valid_to',
        'validity_period',
        'workflow_state',
        'status',
        'application_status',
        'change_summary_html',
        'changes_json',
        'docstatus',
      };
      _sanitizeSubmissionSurveyPayload(payload, submission);

      payload.removeWhere((k, _) => !allowedDoctypeFields.contains(k));

      await ensureCsrfToken();

      var response = await http.post(
        url,
        headers: _headers,
        body: jsonEncode(payload),
      ).timeout(const Duration(seconds: 15));

      // Automatic CSRF token refresh & retry if server throws CSRFTokenError
      if (response.statusCode == 400 && response.body.contains('CSRFTokenError')) {
        _csrfToken = null;
        await ensureCsrfToken();
        response = await http.post(
          url,
          headers: _headers,
          body: jsonEncode(payload),
        ).timeout(const Duration(seconds: 15));
      }

      String? createdName;
      Map<String, dynamic>? createdData;

      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        createdData = body['data'];
        createdName = createdData != null ? '${createdData['name']}' : null;
      } else {
        // Fallback: frappe.client.insert
        final rpcUrl = Uri.parse('$baseUrl/api/method/frappe.client.insert');
        var rpcResp = await http.post(
          rpcUrl,
          headers: _headers,
          body: jsonEncode({
            'doc': {
              'doctype': 'HCP Profile Submission',
              ...payload,
            }
          }),
        ).timeout(const Duration(seconds: 15));
        if (rpcResp.statusCode == 400 && rpcResp.body.contains('CSRFTokenError')) {
          _csrfToken = null;
          await ensureCsrfToken();
          rpcResp = await http.post(
            rpcUrl,
            headers: _headers,
            body: jsonEncode({
              'doc': {
                'doctype': 'HCP Profile Submission',
                ...payload,
              }
            }),
          ).timeout(const Duration(seconds: 15));
        }
        if (rpcResp.statusCode == 200) {
          final body = jsonDecode(rpcResp.body);
          final resDoc = body['message'] ?? body['data'];
          if (resDoc is Map<String, dynamic>) {
            createdData = resDoc;
            createdName = '${resDoc['name']}';
          }
        } else if (((response.statusCode == 417 && response.body.contains('LinkValidationError') && response.body.contains('Workplace:')) ||
                (rpcResp.statusCode == 417 && rpcResp.body.contains('LinkValidationError') && rpcResp.body.contains('Workplace:'))) &&
            payload['table_workplaces'] is List) {
          // Automatic live server Link ID re-resolution recovery if cached IDs (e.g. INST-00001) diverged from Staging
          bool patchedAny = false;
          final wps = List<dynamic>.from(payload['table_workplaces'] as List);
          for (var idx = 0; idx < wps.length; idx++) {
            if (wps[idx] is Map) {
              final row = Map<String, dynamic>.from(wps[idx] as Map);
              final wpId = (row['hcp_workplace'] ?? '').toString().trim();
              final wpTitle = (row['workplace_name'] ?? row['address'] ?? '').toString().trim();
              final humanQuery = wpTitle.isNotEmpty && !wpTitle.toUpperCase().startsWith('INST-')
                  ? wpTitle
                  : LocationResolver.resolveInstitutionName(wpId, _cachedInstitutions);
              if (humanQuery.isNotEmpty) {
                final liveId = await _lookupLiveInstitutionId(humanQuery, forceServer: true);
                if (liveId != null && liveId.isNotEmpty && liveId != wpId) {
                  row['hcp_workplace'] = liveId;
                  row['workplace'] = liveId;
                  wps[idx] = row;
                  patchedAny = true;
                }
              }
            }
          }
          if (patchedAny) {
            payload['table_workplaces'] = wps;
            final firstPref = wps.whereType<Map>().firstWhere(
              (w) => w['preferred'] == 1,
              orElse: () => wps.whereType<Map>().first,
            );
            if ((firstPref['hcp_workplace'] ?? '').toString().trim().isNotEmpty) {
              payload['institution'] = firstPref['hcp_workplace'];
            }
            final retryRes = await http.post(
              url,
              headers: _headers,
              body: jsonEncode(payload),
            ).timeout(const Duration(seconds: 15));
            if (retryRes.statusCode == 200) {
              final retryBody = jsonDecode(retryRes.body);
              createdData = retryBody['data'];
              createdName = createdData != null ? '${createdData['name']}' : null;
            } else {
              throw Exception('Failed to create submission: ${retryRes.statusCode} - ${retryRes.body}');
            }
          } else {
            throw Exception('Failed to create submission: ${response.statusCode} - ${response.body}');
          }
        } else {
          throw Exception('Failed to create submission: ${response.statusCode} - ${response.body}');
        }
      }

      // After creation, link HCP Survey Response (while still Draft/docstatus=0) and apply exact Workflow State
      if (createdName != null && createdName.isNotEmpty) {
        // Best-effort attach uploaded consent_photo & hcp_photo File records in background
        // (file URLs are already persisted directly on the submission document fields above).
        final String? consentUrlToLink = payload['consent_photo']?.toString();
        final String? hcpUrlToLink = payload['hcp_photo']?.toString();
        if ((consentUrlToLink != null && consentUrlToLink.isNotEmpty) ||
            (hcpUrlToLink != null && hcpUrlToLink.isNotEmpty)) {
          unawaited(
            Future.wait([
              _linkUploadedFileToDocument(
                fileUrl: consentUrlToLink,
                doctype: 'HCP Profile Submission',
                docname: createdName,
                fieldname: 'consent_photo',
              ),
              _linkUploadedFileToDocument(
                fileUrl: hcpUrlToLink,
                doctype: 'HCP Profile Submission',
                docname: createdName,
                fieldname: 'hcp_photo',
              ),
            ]).catchError((_) => const <void>[]),
          );
        }

        // Create and link HCP Survey Response + HCP Survey Answer rows while submission is still editable (docstatus == 0)
        String? linkedSurveyResponseName = submission.surveyResponse;
        if ((submission.surveyTemplate ?? '').trim().isNotEmpty &&
            submission.answers.any((a) => SubmissionAnswer.isAnswerPopulated(a.answer))) {
          final createdSurveyResp = await createOrUpdateSurveyResponse(
            submission: submission,
            submissionName: createdName,
          );
          if (createdSurveyResp?.name != null && createdSurveyResp!.name!.trim().isNotEmpty) {
            linkedSurveyResponseName = createdSurveyResp.name!.trim();
          }
        }

        // Resolve exact ERPNext workflow target: ALL Existing HCP -> Submit for Processing -> Processed (never Draft)
        final wfPlan = resolveSubmissionWorkflowPlan(
          profileAction: effectiveProfileAction,
          hcpName: submission.hcpName,
          requestedWorkflowState: targetWorkflow,
        );
        final actionToApply = wfPlan.actionToApply;
        final targetWfState = wfPlan.targetWorkflowState;
        final targetAppStatus = wfPlan.targetApplicationStatus;
        final targetDocstatus = wfPlan.targetDocstatus;

        final submittedSig = (payload['consent_signature'] ?? '').toString().trim();
        final submittedConsentPhoto = (payload['consent_photo'] ?? '').toString().trim();
        final submittedHcpPhoto = (payload['hcp_photo'] ?? '').toString().trim();
        final mediaFallback = <String, String>{
          if (submittedSig.isNotEmpty) 'consent_signature': submittedSig,
          if (submittedConsentPhoto.isNotEmpty) 'consent_photo': submittedConsentPhoto,
          if (submittedHcpPhoto.isNotEmpty) 'hcp_photo': submittedHcpPhoto,
        };

        var wfOutcome = await ensureSubmissionWorkflowState(
          submissionName: createdName,
          effectiveProfileAction: wfPlan.effectiveProfileAction,
          actionToApply: actionToApply,
          targetWfState: targetWfState,
          targetAppStatus: targetAppStatus,
          targetDocstatus: targetDocstatus,
          seedDoc: createdData ?? payload,
          linkedSurveyResponseName: linkedSurveyResponseName,
          missingMediaFallback: mediaFallback,
          maxAttempts: 3,
        );

        Map<String, dynamic>? confirmedServerData = wfOutcome.serverDoc;

        // Automatic non-destructive masterlist merge & HCP Account sync for Existing HCP
        // Skip duplicate merge pass when submitProfileOfflineAware() just updated HCP + HCP Account milliseconds prior.
        if (actionToApply == 'Submit for Processing' || targetWfState == 'Processed') {
          if (!_skipNextCreateExistingPostMerge) {
            try {
              final mergeSnapshot = confirmedServerData ?? (createdData ?? payload);
              await processExistingSubmission(HcpProfileSubmission.fromJson(mergeSnapshot));
            } catch (e) {
              AppLogger.d('ApiService', '[SUBMISSION] Existing HCP auto-merge notice: $e');
            }
          }

          // Post-merge guarantee: if ERPNext still reported Draft on an Existing HCP, run a final in-place Processed sweep
          if (!wfOutcome.confirmed) {
            AppLogger.w(
              'ApiService',
              '[SUBMISSION] Existing HCP $createdName still "${wfOutcome.liveWorkflowState}" after merge; executing final Processed recovery sweep.',
            );
            wfOutcome = await ensureSubmissionWorkflowState(
              submissionName: createdName,
              effectiveProfileAction: 'Existing HCP',
              actionToApply: 'Submit for Processing',
              targetWfState: 'Processed',
              targetAppStatus: 'Applied',
              targetDocstatus: 0,
              seedDoc: confirmedServerData ?? createdData ?? payload,
              linkedSurveyResponseName: linkedSurveyResponseName,
              missingMediaFallback: mediaFallback,
              maxAttempts: 2,
            );
            confirmedServerData = wfOutcome.serverDoc ?? confirmedServerData;
          }
        }

        // Persist silent geotag via Frappe Comment timeline so ERPNext's Python controller
        // (which regenerates changes_json & change_summary_html on insert/save) cannot overwrite it.
        // Run non-blocking in production so submission finishes without waiting an extra round-trip;
        // await synchronously only when a test override seam is active.
        if (submission.geotag != null) {
          if (postGeotagAuditOverrideForTesting != null) {
            await _postSubmissionGeotagAudit(
              submissionName: createdName,
              geotag: submission.geotag!,
            );
          } else {
            unawaited(
              _postSubmissionGeotagAudit(
                submissionName: createdName,
                geotag: submission.geotag!,
              ).catchError((_) => false),
            );
          }
        }
        invalidateResourceCaches(
          submissions: true,
          doctors: actionToApply == 'Submit for Processing' || targetWfState == 'Processed',
          accounts: actionToApply == 'Submit for Processing' || targetWfState == 'Processed',
        );

        if (confirmedServerData != null) {
          final rawData = Map<String, dynamic>.from(confirmedServerData);
          final currentWf = (rawData['workflow_state'] ?? '').toString().trim();
          // Strictly preserve true server state: only fill targetWfState when confirmed or missing
          if (currentWf.isEmpty && wfOutcome.confirmed) {
            rawData['workflow_state'] = targetWfState;
          }
          rawData['application_status'] = rawData['application_status'] ?? (wfOutcome.confirmed ? targetAppStatus : 'Not Applied');
          rawData['profile_action'] = rawData['profile_action'] ?? wfPlan.effectiveProfileAction;
          if ((rawData['consent_signature'] == null || rawData['consent_signature'].toString().trim().isEmpty) &&
              submittedSig.isNotEmpty) {
            rawData['consent_signature'] = submittedSig;
          }
          if ((rawData['consent_photo'] == null || rawData['consent_photo'].toString().trim().isEmpty) &&
              submittedConsentPhoto.isNotEmpty) {
            rawData['consent_photo'] = submittedConsentPhoto;
          }
          if ((rawData['hcp_photo'] == null || rawData['hcp_photo'].toString().trim().isEmpty) &&
              submittedHcpPhoto.isNotEmpty) {
            rawData['hcp_photo'] = submittedHcpPhoto;
          }
          var freshSub = HcpProfileSubmission.fromJson(rawData);
          if ((freshSub.surveyResponse == null || freshSub.surveyResponse!.trim().isEmpty) &&
              linkedSurveyResponseName != null &&
              linkedSurveyResponseName.isNotEmpty) {
            freshSub = freshSub.copyWith(surveyResponse: linkedSurveyResponseName);
          }
          if (freshSub.geotag == null && submission.geotag != null) {
            freshSub = freshSub.copyWith(geotag: submission.geotag);
          }
          await _updateSubmissionInLocalCache(freshSub);
          return freshSub;
        }

        // If server GET was unreachable after create, never mask an unconfirmed Draft as Processed
        final fallbackData = Map<String, dynamic>.from(createdData ?? payload);
        fallbackData['name'] = createdName;
        fallbackData['workflow_state'] = wfOutcome.confirmed
            ? targetWfState
            : (wfOutcome.liveWorkflowState.isNotEmpty ? wfOutcome.liveWorkflowState : 'Draft');
        fallbackData['application_status'] = wfOutcome.confirmed ? targetAppStatus : 'Not Applied';
        fallbackData['profile_action'] = wfPlan.effectiveProfileAction;
        var unconfirmedResult = HcpProfileSubmission.fromJson(fallbackData);
        if (unconfirmedResult.geotag == null && submission.geotag != null) {
          unconfirmedResult = unconfirmedResult.copyWith(geotag: submission.geotag);
        }
        await _updateSubmissionInLocalCache(unconfirmedResult);
        return unconfirmedResult;
      }

      final fallbackData = Map<String, dynamic>.from(createdData ?? payload);
      fallbackData['name'] = createdName ?? fallbackData['name'];
      fallbackData['workflow_state'] = (effectiveProfileAction == 'Existing HCP' || targetWorkflow == 'Processed') ? 'Processed' : 'Pending Approval';
      fallbackData['application_status'] = (fallbackData['workflow_state'] == 'Processed') ? 'Applied' : 'Not Applied';
      fallbackData['profile_action'] = effectiveProfileAction;
      var result = HcpProfileSubmission.fromJson(fallbackData);
      if (result.geotag == null && submission.geotag != null) {
        result = result.copyWith(geotag: submission.geotag);
      }
      await _updateSubmissionInLocalCache(result);
      return result;
    } catch (e) {
      AppLogger.d('ApiService', 'Create submission error: $e');
      rethrow;
    }
  }

  /// Helper to safely update a server-confirmed submission record inside the local offline cache.
  /// Strictly refuses `OFFLINE-*` placeholder IDs so zero leftover ghost records persist in cache.
  Future<void> _updateSubmissionInLocalCache(HcpProfileSubmission sub) async {
    if (sub.isOfflinePendingSync || (sub.name ?? '').startsWith('OFFLINE-')) {
      return;
    }
    if (sub.name != null && sub.name!.isNotEmpty) {
      _cachedSubmissions.removeWhere((s) => s.name == sub.name);
      _cachedSubmissions.insert(0, sub);
      invalidateResourceCaches(submissions: true);
    }
    try {
      final cache = await _readFromCache('submissions_cache.json');
      final List<dynamic> dataList = cache != null ? List<dynamic>.from(jsonDecode(cache) as List) : <dynamic>[];
      dataList.removeWhere((item) =>
          item is Map && (item['name'] ?? '').toString().startsWith('OFFLINE-'));
      final serialized = sub.toJson();
      if (sub.workflowState != null && sub.workflowState!.isNotEmpty) {
        serialized['workflow_state'] = sub.workflowState;
        serialized['status'] = sub.status ?? sub.workflowState;
      }
      if (sub.applicationStatus != null && sub.applicationStatus!.isNotEmpty) {
        serialized['application_status'] = sub.applicationStatus;
      }
      final index = dataList.indexWhere((item) => (item is Map && item['name'] == sub.name));
      if (index >= 0) {
        dataList[index] = serialized;
      } else {
        dataList.insert(0, serialized);
      }
      await _writeToCache('submissions_cache.json', jsonEncode(dataList));
    } catch (_) {}
  }

  /// Atomic offline-aware profile submission & resubmission entry point for `HcpWizardScreen`.
  /// - When online: executes the exact ERPNext workflow (`Existing HCP` -> Processed + HCP/HCP Account sync;
  ///   `New HCP` -> Pending Approval; Resubmission -> updateSubmission + applyWorkflowAction).
  /// - When offline OR if connectivity drops mid-request: persists 100% of fields + raw photo bytes to
  ///   SQLite (`DbHelper`) so zero data is lost and automatic zero-leftover sync runs when internet returns.
  Future<({HcpProfileSubmission submission, bool queuedOffline})> submitProfileOfflineAware({
    required HcpProfileSubmission submission,
    required bool isExistingDoctor,
    required bool isResubmission,
    String? existingSubmissionName,
    String? resubAction,
    Hcp? existingDoctorUpdate,
    Uint8List? consentPhotoBytes,
    Uint8List? doctorPhotoBytes,
  }) async {
    Future<({HcpProfileSubmission submission, bool queuedOffline})> enqueueAtomically() async {
      final now = DateTime.now();
      final localId = (isResubmission && existingSubmissionName != null && existingSubmissionName.isNotEmpty)
          ? 'OFFLINE-RESUB-${now.millisecondsSinceEpoch}'
          : 'OFFLINE-SUB-${now.millisecondsSinceEpoch}';
      final owner = _effectiveOfflineOwner.isNotEmpty
          ? _effectiveOfflineOwner
          : (submission.userId ?? submission.medrepEmail ?? 'medrep').trim().toLowerCase();

      String? consentPath;
      String? doctorPath;
      if (consentPhotoBytes != null && consentPhotoBytes.isNotEmpty) {
        consentPath = await _offlineStore.saveMediaBytes(localId, 'consent', consentPhotoBytes);
      }
      if (doctorPhotoBytes != null && doctorPhotoBytes.isNotEmpty) {
        doctorPath = await _offlineStore.saveMediaBytes(localId, 'hcp', doctorPhotoBytes);
      }

      final displayName = (isResubmission && existingSubmissionName != null && existingSubmissionName.isNotEmpty)
          ? existingSubmissionName
          : localId;

      final queuedSub = submission.copyWith(
        name: displayName,
        isPendingSync: true,
        localQueueId: localId,
      );

      final actionType = isResubmission
          ? OfflineActionType.resubmitSubmission
          : OfflineActionType.createSubmission;

      final subPayload = queuedSub.toJson();
      // Preserve raw submission metadata needed for exact replay upon reconnect
      subPayload['name'] = displayName;
      subPayload['workflow_state'] = queuedSub.workflowState;
      subPayload['status'] = queuedSub.status;
      subPayload['application_status'] = queuedSub.applicationStatus;
      subPayload['profile_action'] = queuedSub.profileAction;
      subPayload['docstatus'] = queuedSub.docstatus;
      subPayload['is_pending_sync'] = true;
      subPayload['local_queue_id'] = localId;

      final item = OfflineQueueItem(
        localId: localId,
        ownerUser: owner,
        actionType: actionType,
        priority: OfflineActionType.priorityFor(actionType),
        payload: {
          'submission': subPayload,
          'is_existing_doctor': isExistingDoctor,
          'is_resubmission': isResubmission,
          if (existingSubmissionName != null) 'existing_submission_name': existingSubmissionName,
          if (resubAction != null) 'resub_action': resubAction,
        },
        consentPhotoPath: consentPath,
        hcpPhotoPath: doctorPath,
        status: 'pending',
        retryCount: 0,
        createdAt: now.toIso8601String(),
        updatedAt: now.toIso8601String(),
      );

      await _offlineStore.enqueue(item);

      // Optimistic local masterlist update for Existing HCP so offline browsing reflects edits immediately
      if (isExistingDoctor && existingDoctorUpdate != null && (existingDoctorUpdate.name ?? '').isNotEmpty) {
        final docIdx = _cachedDoctors.indexWhere((d) => d.name == existingDoctorUpdate.name);
        if (docIdx >= 0) {
          _cachedDoctors[docIdx] = existingDoctorUpdate;
        }
      }

      final docLabel = (queuedSub.hcpFullName != null && queuedSub.hcpFullName!.trim().isNotEmpty)
          ? queuedSub.hcpFullName!.trim()
          : '${queuedSub.firstName ?? ''} ${queuedSub.lastName ?? ''}'.trim();
      _recordSyncEvent(
        title: 'Profile Saved Offline',
        subtitle: '${docLabel.isNotEmpty ? "Dr. $docLabel" : displayName} queued — will sync automatically when internet returns',
        type: 'queued',
      );
      await refreshPendingOfflineQueueState();
      return (submission: queuedSub, queuedOffline: true);
    }

    if (_isOffline) {
      return enqueueAtomically();
    }

    try {
      // 1. Upload newly captured photos online in parallel; if network drops mid-upload, preserve raw bytes in offline queue!
      String? uploadedConsentUrl = submission.consentPhoto;
      String? uploadedDoctorUrl = submission.hcpPhoto;

      Future<String?> uploadConsentPhoto() async {
        if (consentPhotoBytes == null || consentPhotoBytes.isEmpty) return null;
        var newConsentUrl = await uploadFile(
          bytes: consentPhotoBytes,
          filename: 'consent_${DateTime.now().millisecondsSinceEpoch}.jpg',
          doctype: 'HCP Profile Submission',
          docname: isResubmission ? existingSubmissionName : null,
          fieldname: 'consent_photo',
        );
        if ((newConsentUrl == null || newConsentUrl.isEmpty) && !_isOffline) {
          _csrfToken = null;
          newConsentUrl = await uploadFile(
            bytes: consentPhotoBytes,
            filename: 'consent_${DateTime.now().millisecondsSinceEpoch}.jpg',
          );
        }
        return newConsentUrl;
      }

      Future<String?> uploadDoctorPhoto() async {
        if (doctorPhotoBytes == null || doctorPhotoBytes.isEmpty) return null;
        return uploadFile(
          bytes: doctorPhotoBytes,
          filename: 'hcp_${DateTime.now().millisecondsSinceEpoch}.jpg',
          doctype: 'HCP',
          docname: isExistingDoctor ? existingDoctorUpdate?.name : null,
          fieldname: 'hcp_photo',
        );
      }

      final uploadResults = await Future.wait<String?>([
        uploadConsentPhoto(),
        uploadDoctorPhoto(),
      ]);
      final newConsentUrl = uploadResults[0];
      final newDoctorUrl = uploadResults[1];

      if (consentPhotoBytes != null && consentPhotoBytes.isNotEmpty) {
        if (newConsentUrl != null && newConsentUrl.isNotEmpty) {
          uploadedConsentUrl = newConsentUrl;
        } else if (_isOffline) {
          return await enqueueAtomically();
        } else {
          AppLogger.w('ApiService', 'Consent photo upload failed while online; aborting submission to prevent photo loss.');
          throw Exception('Failed to upload consent photo to server. Please check your connection and try again.');
        }
      }

      if (doctorPhotoBytes != null && doctorPhotoBytes.isNotEmpty) {
        if (newDoctorUrl != null && newDoctorUrl.isNotEmpty) {
          uploadedDoctorUrl = newDoctorUrl;
        } else if (_isOffline) {
          return await enqueueAtomically();
        }
      }

      final enrichedSubmission = submission.copyWith(
        consentPhoto: uploadedConsentUrl ?? submission.consentPhoto,
        hcpPhoto: uploadedDoctorUrl ?? submission.hcpPhoto,
      );

      // 2. Existing Doctor: update universal HCP + sync program HCP Account in parallel before recording submission
      bool preSyncedExisting = false;
      if (isExistingDoctor && existingDoctorUpdate != null && (existingDoctorUpdate.name ?? '').isNotEmpty) {
        final effectiveDoctor = existingDoctorUpdate.copyWith(
          hcpPhoto: uploadedDoctorUrl ?? existingDoctorUpdate.hcpPhoto,
        );
        bool hitConnectivityError = false;
        await Future.wait([
          (() async {
            try {
              await updateDoctor(effectiveDoctor.name!, effectiveDoctor);
            } catch (e) {
              if (isConnectivityError(e)) {
                hitConnectivityError = true;
              } else {
                AppLogger.d('ApiService', 'Non-blocking updateDoctor notice: $e');
              }
            }
          })(),
          (() async {
            try {
              await syncHcpAccount(
                hcpId: effectiveDoctor.name!,
                hcpFullName: enrichedSubmission.hcpFullName ?? effectiveDoctor.fullName,
                prcNumber: enrichedSubmission.prcNumber,
                program: enrichedSubmission.accountOrProgram ?? selectedProgram,
                territory: enrichedSubmission.territory ?? '',
                salesPerson: enrichedSubmission.salesPerson,
                userId: enrichedSubmission.userId ?? loggedInEmail,
                specialties: enrichedSubmission.specialties
                    .where((e) => e.hcpSpecialty != null)
                    .map((e) => HcpAccountSpecialization(
                          hcpSpecialty: e.hcpSpecialty!,
                          subSpecialty: e.subSpecialty,
                          isPrimary: e.preferred,
                          preferred: e.preferred,
                        ))
                    .toList(),
                workplaces: enrichedSubmission.workplaces
                    .where((e) =>
                        (e.hcpWorkplace != null && e.hcpWorkplace!.trim().isNotEmpty) ||
                        (e.workplaceName != null && e.workplaceName!.trim().isNotEmpty))
                    .map((e) {
                      final rawWp = (e.hcpWorkplace != null && e.hcpWorkplace!.trim().isNotEmpty)
                          ? e.hcpWorkplace!.trim()
                          : e.workplaceName!.trim();
                      return HcpAccountWorkplace(
                        hcpWorkplace: rawWp,
                        cityMunicipality: e.cityMunicipality,
                        provinceName: e.provinceName,
                        address: e.workplaceName ?? rawWp,
                        isPrimary: e.preferred,
                        preferred: e.preferred,
                      );
                    })
                    .toList(),
                contacts: enrichedSubmission.contacts
                    .where((e) =>
                        (e.contactNumber != null && e.contactNumber!.isNotEmpty) ||
                        (e.emailAddress != null && e.emailAddress!.isNotEmpty))
                    .map((e) => HcpAccountContact(
                          contactNumber: e.contactNumber,
                          emailAddress: e.emailAddress,
                          isPrimary: e.preferred,
                          preferred: e.preferred,
                        ))
                    .toList(),
              );
            } catch (e) {
              if (isConnectivityError(e)) {
                hitConnectivityError = true;
              } else {
                AppLogger.d('ApiService', 'Pre-submission HCP Account sync notice: $e');
              }
            }
          })(),
        ]);
        if (hitConnectivityError) {
          _isOffline = true;
          return await enqueueAtomically();
        }
        preSyncedExisting = true;
        invalidateResourceCaches(doctors: true, accounts: true);
      }

      // 3. Submit or resubmit against ERPNext
      if (isResubmission && existingSubmissionName != null && existingSubmissionName.isNotEmpty) {
        final effectiveAction = (resubAction != null && resubAction.trim().isNotEmpty)
            ? resubAction.trim()
            : (isExistingDoctor ? 'Submit for Processing' : 'Submit for Approval');
        final currentWfLower = (enrichedSubmission.workflowState ?? enrichedSubmission.status ?? '').trim().toLowerCase();
        final bool isRejectedNewHcpResub = !isExistingDoctor &&
            effectiveAction == 'Submit for Approval' &&
            currentWfLower.contains('reject');

        if (isRejectedNewHcpResub) {
          // On ERPNext, PUT/save while workflow_state stays Rejected -> Rejected triggers
          // sync_submission() -> generate_change_summary() -> 404 "HCP None not found" for New HCPs.
          // Transition Rejected -> Pending Approval FIRST, then persist all edited fields cleanly!
          final transitioned = await applyWorkflowAction(
            enrichedSubmission.copyWith(
              name: existingSubmissionName,
              profileAction: 'New HCP',
            ),
            effectiveAction,
          );
          final updatedDoc = await updateSubmission(
            existingSubmissionName,
            enrichedSubmission.copyWith(
              name: existingSubmissionName,
              profileAction: 'New HCP',
              workflowState: transitioned.workflowState ?? 'Pending Approval',
              status: transitioned.workflowState ?? 'Pending Approval',
              rejectionRemarks: '',
            ),
          );
          return (
            submission: updatedDoc.copyWith(
              workflowState: transitioned.workflowState ?? 'Pending Approval',
              status: transitioned.workflowState ?? 'Pending Approval',
              docstatus: 0,
              rejectionRemarks: '',
            ),
            queuedOffline: false,
          );
        }

        try {
          final updatedDoc = await updateSubmission(existingSubmissionName, enrichedSubmission);
          final transitioned = await applyWorkflowAction(
            isExistingDoctor ? updatedDoc.copyWith(profileAction: 'Existing HCP') : updatedDoc,
            effectiveAction,
          );
          return (submission: transitioned, queuedOffline: false);
        } catch (resubErr) {
          final errLower = resubErr.toString().toLowerCase();
          if (!isExistingDoctor &&
              effectiveAction == 'Submit for Approval' &&
              (errLower.contains('404') || errLower.contains('hcp none') || errLower.contains('doesnotexist'))) {
            AppLogger.w(
              'ApiService',
              '[RESUBMIT] Detected ERPNext Rejected->Rejected 404 on $existingSubmissionName; transitioning to Pending Approval first then persisting edits.',
            );
            final transitioned = await applyWorkflowAction(
              enrichedSubmission.copyWith(
                name: existingSubmissionName,
                profileAction: 'New HCP',
              ),
              effectiveAction,
            );
            final updatedDoc = await updateSubmission(
              existingSubmissionName,
              enrichedSubmission.copyWith(
                name: existingSubmissionName,
                profileAction: 'New HCP',
                workflowState: transitioned.workflowState ?? 'Pending Approval',
                status: transitioned.workflowState ?? 'Pending Approval',
                rejectionRemarks: '',
              ),
            );
            return (
              submission: updatedDoc.copyWith(
                workflowState: transitioned.workflowState ?? 'Pending Approval',
                status: transitioned.workflowState ?? 'Pending Approval',
                docstatus: 0,
                rejectionRemarks: '',
              ),
              queuedOffline: false,
            );
          }
          rethrow;
        }
      }

      HcpProfileSubmission created;
      _skipNextCreateExistingPostMerge = preSyncedExisting;
      try {
        created = await createSubmission(enrichedSubmission);
      } finally {
        _skipNextCreateExistingPostMerge = false;
      }
      // In-place Processed guarantee for Existing HCP (never creates a duplicate submission)
      final bool isExistingSubmission = isExistingDoctor ||
          (enrichedSubmission.profileAction ?? '').trim().toLowerCase() == 'existing hcp';
      if (isExistingSubmission &&
          created.name != null &&
          created.name!.isNotEmpty &&
          !created.name!.startsWith('OFFLINE-') &&
          (created.workflowState ?? '').trim().toLowerCase() != 'processed') {
        AppLogger.w(
          'ApiService',
          '[SUBMISSION] Existing HCP ${created.name} returned "${created.workflowState}"; enforcing Submit for Processing in place.',
        );
        created = await applyWorkflowAction(
          created.copyWith(profileAction: 'Existing HCP'),
          'Submit for Processing',
        );
      }
      return (submission: created, queuedOffline: false);
    } catch (e) {
      if (isConnectivityError(e)) {
        _isOffline = true;
        return enqueueAtomically();
      }
      rethrow;
    }
  }

  /// Verifies that the active Frappe session cookie (`sid`) & CSRF token are live before flushing
  /// the offline queue. Safely re-authenticates enrolled biometric owners; for shared-device MedReps
  /// without stored passwords, pauses cleanly without discarding any queued SQLite records.
  Future<bool> _ensureActiveSessionForSync() async {
    if (ensureSessionOverrideForTesting != null) {
      return ensureSessionOverrideForTesting!();
    }
    if (_sessionCookie == null || _sessionCookie!.isEmpty) {
      final upgraded = await _attemptVolatileSessionUpgrade();
      if (upgraded) {
        _csrfToken = null;
        if (volatileSessionUpgradeOverrideForTesting == null) {
          await ensureCsrfToken();
        }
        return true;
      }
      final restored = await _attemptBiometricSessionRenewal();
      if (!restored) return false;
    }
    try {
      final probe = await http
          .get(Uri.parse('$baseUrl/api/method/frappe.auth.get_logged_user'), headers: _headers)
          .timeout(const Duration(seconds: 10));
      if (probe.statusCode == 200) {
        final body = jsonDecode(probe.body);
        final msg = (body['message'] ?? '').toString().trim().toLowerCase();
        if (msg.isNotEmpty && msg != 'guest') {
          _csrfToken = null;
          await ensureCsrfToken();
          return true;
        }
      }
      if (probe.statusCode == 401 || probe.statusCode == 403 || probe.statusCode == 200) {
        final renewed = await _attemptVolatileSessionUpgrade() ||
            await _attemptBiometricSessionRenewal();
        if (renewed) {
          _csrfToken = null;
          if (volatileSessionUpgradeOverrideForTesting == null) {
            await ensureCsrfToken();
          }
          return true;
        }
        return false;
      }
    } catch (e) {
      if (isConnectivityError(e)) {
        rethrow;
      }
    }
    return false;
  }

  /// Exchanges volatile RAM-only credentials from an offline vault sign-in for a live ERPNext `sid`
  /// on reconnect, immediately wiping the in-memory credentials once verified or rejected.
  Future<bool> _attemptVolatileSessionUpgrade() async {
    final usr = _volatileReauthUsername?.trim() ?? '';
    final pwd = _volatileReauthPassword ?? '';
    if (usr.isEmpty || pwd.isEmpty) return false;
    if (_effectiveOfflineOwner.isNotEmpty && usr.toLowerCase() != _effectiveOfflineOwner) {
      _clearVolatileReauthCredentials();
      return false;
    }

    if (volatileSessionUpgradeOverrideForTesting != null) {
      final sid = await volatileSessionUpgradeOverrideForTesting!(usr, pwd);
      if (sid != null && sid.isNotEmpty) {
        _sessionCookie = sid;
        _isOfflineAuthenticated = false;
        _clearVolatileReauthCredentials();
        notifyListeners();
        return true;
      }
      _clearVolatileReauthCredentials();
      return false;
    }

    try {
      final resp = await http
          .post(
            Uri.parse('$baseUrl/api/method/login'),
            headers: const {'Content-Type': 'application/json', 'Accept': 'application/json'},
            body: jsonEncode({'usr': usr, 'pwd': pwd}),
          )
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        final body = jsonDecode(resp.body);
        if (body['message'] == 'Logged In') {
          final rawCookie = resp.headers['set-cookie'];
          if (rawCookie != null) {
            final sid = rawCookie.split(';').firstWhere(
                  (c) => c.trim().startsWith('sid='),
                  orElse: () => '',
                );
            if (sid.isNotEmpty) {
              _sessionCookie = sid;
              _isOfflineAuthenticated = false;
              _clearVolatileReauthCredentials();
              notifyListeners();
              AppLogger.i('ApiService', 'Upgraded offline vault session to live ERPNext session.');
              return true;
            }
          }
        }
      } else if (resp.statusCode == 401 || resp.statusCode == 403) {
        // Server password changed while offline — wipe RAM credentials and pause sync cleanly
        _clearVolatileReauthCredentials();
        return false;
      }
    } catch (e) {
      if (isConnectivityError(e)) {
        rethrow;
      }
      AppLogger.d('ApiService', 'Volatile session upgrade notice: $e');
    }
    return false;
  }

  Future<bool> _attemptBiometricSessionRenewal() async {
    try {
      final saved = await BiometricService.getSavedCredentials();
      if (saved == null) return false;
      final savedUser = (saved['username'] ?? '').trim().toLowerCase();
      final savedPass = saved['password'] ?? '';
      if (savedUser.isEmpty || savedPass.isEmpty) return false;
      if (_effectiveOfflineOwner.isNotEmpty && savedUser != _effectiveOfflineOwner) {
        return false; // Never renew session with another user's credentials on shared iPads
      }
      final resp = await http
          .post(
            Uri.parse('$baseUrl/api/method/login'),
            headers: const {'Content-Type': 'application/json', 'Accept': 'application/json'},
            body: jsonEncode({'usr': saved['username'], 'pwd': savedPass}),
          )
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        final body = jsonDecode(resp.body);
        if (body['message'] == 'Logged In') {
          final rawCookie = resp.headers['set-cookie'];
          if (rawCookie != null) {
            final sid = rawCookie.split(';').firstWhere(
                  (c) => c.trim().startsWith('sid='),
                  orElse: () => '',
                );
            if (sid.isNotEmpty) {
              _sessionCookie = sid;
              return true;
            }
          }
        }
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Silent session renewal notice: $e');
    }
    return false;
  }

  /// Rewrites any temporary offline institution IDs (`OFFLINE-INST-...` or offline workplace names)
  /// inside a queued submission payload to the server-assigned ERPNext `INST-xxxxx` ID.
  Map<String, dynamic> _applyOfflineInstitutionIdMappings(
    Map<String, dynamic> subMap,
    Map<String, String> idMap,
  ) {
    if (idMap.isEmpty) return subMap;
    final patched = Map<String, dynamic>.from(subMap);

    String resolveId(String raw) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) return trimmed;
      if (idMap.containsKey(trimmed)) return idMap[trimmed]!;
      final lower = trimmed.toLowerCase();
      for (final entry in idMap.entries) {
        if (entry.key.toLowerCase() == lower) return entry.value;
      }
      return trimmed;
    }

    if (patched['institution'] != null) {
      patched['institution'] = resolveId(patched['institution'].toString());
    }

    for (final listKey in ['table_workplaces', 'workplaces']) {
      if (patched[listKey] is List) {
        patched[listKey] = (patched[listKey] as List).map((row) {
          if (row is Map) {
            final m = Map<String, dynamic>.from(row);
            for (final fk in ['hcp_workplace', 'workplace']) {
              if (m[fk] != null) {
                m[fk] = resolveId(m[fk].toString());
              }
            }
            if ((m['hcp_workplace'] ?? '').toString().startsWith('OFFLINE-INST-') && m['workplace_name'] != null) {
              m['hcp_workplace'] = resolveId(m['workplace_name'].toString());
              m['workplace'] = m['hcp_workplace'];
            }
            return m;
          }
          return row;
        }).toList();
      }
    }
    return patched;
  }

  /// Flushes all queued offline institutions and doctor profile submissions in strict dependency order
  /// (Institutions -> ID Remap -> Photo Uploads -> Profile Submissions) with concurrency mutex and
  /// guaranteed zero-leftover cleanup on completion.
  Future<OfflineSyncResult> syncOfflineQueue({bool manual = false}) {
    if (_activeSyncFuture != null) {
      return _activeSyncFuture!;
    }
    final fut = _executeSyncOfflineQueue(manual: manual);
    _activeSyncFuture = fut;
    fut.whenComplete(() {
      if (identical(_activeSyncFuture, fut)) {
        _activeSyncFuture = null;
      }
    });
    return fut;
  }

  Future<OfflineSyncResult> _executeSyncOfflineQueue({bool manual = false}) async {
    final owner = _effectiveOfflineOwner;
    if (owner.isEmpty) {
      return const OfflineSyncResult(skippedOffline: true);
    }
    if (_isOffline) {
      if (manual) {
        final online = await checkOnlineStatus();
        if (!online) {
          final rem = await _offlineStore.getPendingCount(ownerUser: owner);
          return OfflineSyncResult(remainingCount: rem, skippedOffline: true);
        }
      } else {
        final rem = await _offlineStore.getPendingCount(ownerUser: owner);
        return OfflineSyncResult(remainingCount: rem, skippedOffline: true);
      }
    }

    final items = await _offlineStore.getPendingItems(ownerUser: owner);
    if (items.isEmpty) {
      await _offlineStore.pruneIdMappingsIfQueueEmpty(owner);
      await refreshPendingOfflineQueueState();
      return const OfflineSyncResult();
    }

    _isSyncingOfflineQueue = true;
    _lastSyncError = null;
    notifyListeners();

    int syncedCount = 0;
    int failedCount = 0;
    bool requiresReauth = false;
    final List<String> errors = [];

    try {
      final sessionOk = await _ensureActiveSessionForSync();
      if (!sessionOk) {
        requiresReauth = true;
        _syncRequiresReauth = true;
        _lastSyncError = 'Session expired while offline. Please log in again to sync pending records.';
        for (final item in items) {
          await _offlineStore.updateItemStatus(
            item.localId,
            status: 'awaiting_reauth',
            lastError: _lastSyncError,
          );
        }
        await refreshPendingOfflineQueueState();
        return OfflineSyncResult(
          remainingCount: items.length,
          requiresReauth: true,
          errors: [_lastSyncError!],
        );
      }
      _syncRequiresReauth = false;

      // Load any persisted offline institution -> live server INST-xxxxx ID mappings
      final Map<String, String> idMap = await _offlineStore.getIdMappings(ownerUser: owner);

      for (final item in items) {
        if (_isOffline) break;

        await _offlineStore.updateItemStatus(item.localId, status: 'syncing', clearLastError: true);

        try {
          if (item.actionType == OfflineActionType.createInstitution) {
            final p = item.payload;
            final Institution createdInst;
            if (syncInstitutionExecutorForTesting != null) {
              createdInst = await syncInstitutionExecutorForTesting!(p);
            } else {
              createdInst = await createInstitutionRequest(
                workplaceName: (p['workplaceName'] ?? '').toString(),
                region: p['region']?.toString(),
                city: (p['city'] ?? '').toString(),
                province: (p['province'] ?? '').toString(),
                barangay: p['barangay']?.toString(),
                streetAddress: p['streetAddress']?.toString(),
                ownership: p['ownership']?.toString(),
                institutionType: p['institutionType']?.toString(),
                serviceCapability: p['serviceCapability']?.toString(),
                requiresDsmApproval: p['requiresDsmApproval'] == true,
                linkedDoctorName: p['linkedDoctorName']?.toString(),
                isCertified: p['isCertified'] == true,
                certificationNote: p['certificationNote']?.toString(),
                reuseExistingOnDuplicate: true,
              );
            }

            if (createdInst.name.isNotEmpty && !createdInst.name.startsWith('OFFLINE-')) {
              await _offlineStore.saveIdMapping(
                localId: item.localId,
                serverId: createdInst.name,
                ownerUser: owner,
              );
              idMap[item.localId] = createdInst.name;
              final wpName = (p['workplaceName'] ?? '').toString().trim();
              if (wpName.isNotEmpty) {
                await _offlineStore.saveIdMapping(
                  localId: wpName,
                  serverId: createdInst.name,
                  ownerUser: owner,
                );
                idMap[wpName] = createdInst.name;
              }
              _cachedInstitutions.removeWhere((i) => i.name == item.localId || i.name == createdInst.name);
              _cachedInstitutions.insert(0, createdInst);
              LocationResolver.replaceDynamicInstitutionId(item.localId, createdInst);
              await _offlineStore.removeItem(item.localId, deleteAttachedFiles: true);
              syncedCount++;
              _recordSyncEvent(
                title: 'Institution Synced',
                subtitle: '${createdInst.institutionName} synced (${createdInst.name})',
                type: 'synced',
              );
            } else {
              throw Exception('Offline institution sync deferred: server did not assign live ID.');
            }
          } else if (item.actionType == OfflineActionType.resubmitInstitution) {
            final p = item.payload;
            if (syncInstitutionExecutorForTesting != null) {
              await syncInstitutionExecutorForTesting!(p);
            } else {
              final targetName = idMap[(p['name'] ?? '').toString()] ?? (p['name'] ?? '').toString();
              await resubmitInstitutionRequest(
                name: targetName,
                workplaceName: (p['workplaceName'] ?? '').toString(),
                region: p['region']?.toString(),
                city: (p['city'] ?? '').toString(),
                province: (p['province'] ?? '').toString(),
                ownership: p['ownership']?.toString(),
                institutionType: p['institutionType']?.toString(),
                serviceCapability: p['serviceCapability']?.toString(),
                requiresDsmApproval: p['requiresDsmApproval'] == true,
              );
            }
            await _offlineStore.removeItem(item.localId, deleteAttachedFiles: true);
            syncedCount++;
          } else if (item.actionType == OfflineActionType.createSubmission ||
              item.actionType == OfflineActionType.resubmitSubmission) {
            final rawSubMap = item.payload['submission'] is Map
                ? Map<String, dynamic>.from(item.payload['submission'] as Map)
                : Map<String, dynamic>.from(item.payload);
            final remappedSubMap = _applyOfflineInstitutionIdMappings(rawSubMap, idMap);
            // Strip local placeholder name before sending to ERPNext
            final isResub = item.actionType == OfflineActionType.resubmitSubmission ||
                item.payload['is_resubmission'] == true;
            final bool isExistingDoctor = item.payload['is_existing_doctor'] == true ||
                (remappedSubMap['profile_action'] ?? '').toString().trim().toLowerCase() == 'existing hcp';
            final existingSubName = item.payload['existing_submission_name']?.toString();
            final rawResubAction = item.payload['resub_action']?.toString();
            final effectiveResubAction = (rawResubAction != null && rawResubAction.trim().isNotEmpty)
                ? rawResubAction.trim()
                : (isExistingDoctor ? 'Submit for Processing' : 'Submit for Approval');

            if (!isResub && (remappedSubMap['name'] ?? '').toString().startsWith('OFFLINE-')) {
              remappedSubMap.remove('name');
            }
            // Enforce exact ERPNext workflow target matching online mode before deserializing:
            // Existing HCP -> Processed / Applied; New HCP -> Pending Approval / Not Applied
            if (!isResub) {
              if (isExistingDoctor) {
                remappedSubMap['profile_action'] = 'Existing HCP';
                remappedSubMap['workflow_state'] = 'Processed';
                remappedSubMap['status'] = 'Processed';
                remappedSubMap['application_status'] = 'Applied';
              } else {
                remappedSubMap['profile_action'] = 'New HCP';
                final currentWf = (remappedSubMap['workflow_state'] ?? '').toString().trim();
                if (currentWf.isEmpty || currentWf.toLowerCase() == 'draft') {
                  remappedSubMap['workflow_state'] = 'Pending Approval';
                  remappedSubMap['status'] = 'Pending Approval';
                }
                remappedSubMap['application_status'] = 'Not Applied';
              }
            }
            remappedSubMap.remove('is_pending_sync');
            remappedSubMap.remove('local_queue_id');
            remappedSubMap.remove('sync_error');

            // Strip any local-file display placeholders before uploading queued media
            if ((remappedSubMap['consent_photo'] ?? '').toString().trim().startsWith('local-file://')) {
              remappedSubMap.remove('consent_photo');
            }
            if ((remappedSubMap['hcp_photo'] ?? '').toString().trim().startsWith('local-file://')) {
              remappedSubMap.remove('hcp_photo');
            }

            // Upload locally persisted consent & doctor photos before submission
            if (item.consentPhotoPath != null && item.consentPhotoPath!.isNotEmpty) {
              final bytes = await _offlineStore.readMediaBytes(item.consentPhotoPath!);
              if (bytes != null && bytes.isNotEmpty) {
                var uploadedUrl = await uploadFile(
                  bytes: bytes,
                  filename: 'consent_sync_${DateTime.now().millisecondsSinceEpoch}.jpg',
                  doctype: 'HCP Profile Submission',
                  docname: isResub ? existingSubName : null,
                  fieldname: 'consent_photo',
                );
                if ((uploadedUrl == null || uploadedUrl.isEmpty) && !_isOffline) {
                  _csrfToken = null;
                  uploadedUrl = await uploadFile(
                    bytes: bytes,
                    filename: 'consent_sync_${DateTime.now().millisecondsSinceEpoch}.jpg',
                  );
                }
                if (uploadedUrl != null && uploadedUrl.isNotEmpty) {
                  remappedSubMap['consent_photo'] = uploadedUrl;
                } else if (_isOffline) {
                  throw const SocketException('Network dropped while uploading offline consent photo');
                } else {
                  throw Exception('Failed to upload queued consent photo; will retry on next sync');
                }
              }
            }
            if (item.hcpPhotoPath != null && item.hcpPhotoPath!.isNotEmpty) {
              final bytes = await _offlineStore.readMediaBytes(item.hcpPhotoPath!);
              if (bytes != null && bytes.isNotEmpty) {
                final uploadedUrl = await uploadFile(
                  bytes: bytes,
                  filename: 'hcp_sync_${DateTime.now().millisecondsSinceEpoch}.jpg',
                  doctype: 'HCP',
                  fieldname: 'hcp_photo',
                );
                if (uploadedUrl != null && uploadedUrl.isNotEmpty) {
                  remappedSubMap['hcp_photo'] = uploadedUrl;
                } else if (_isOffline) {
                  throw const SocketException('Network dropped while uploading offline doctor photo');
                }
              }
            }

            // Enrich any offline-captured GPS geotag (from changes_json OR top-level geotag)
            // with a resolved street/city/province address now that internet is live.
            SubmissionGeotag? effectiveOfflineTag;
            Map<String, dynamic>? decodedChangesMap;
            final rawChangesJsonStr = (remappedSubMap['changes_json'] ?? '').toString().trim();
            if (rawChangesJsonStr.isNotEmpty) {
              try {
                final decoded = jsonDecode(rawChangesJsonStr);
                if (decoded is Map) {
                  decodedChangesMap = Map<String, dynamic>.from(decoded);
                  if (decodedChangesMap['geotag'] is Map) {
                    effectiveOfflineTag = SubmissionGeotag.fromJson(decodedChangesMap['geotag']);
                  }
                }
              } catch (_) {}
            }
            effectiveOfflineTag ??= SubmissionGeotag.fromJson(remappedSubMap['geotag']);

            if (effectiveOfflineTag != null) {
              final SubmissionGeotag originalTag = effectiveOfflineTag;
              SubmissionGeotag resolvedTag = effectiveOfflineTag;
              if (resolvedTag.isOfflineUnresolved) {
                try {
                  resolvedTag = await GeotagService.enrichAddressIfNeeded(resolvedTag);
                } catch (_) {}
              }
              effectiveOfflineTag = resolvedTag;
              // Keep BOTH top-level remappedSubMap['geotag'] and changes_json['geotag'] in sync
              // so HcpProfileSubmission.fromJson never shadows the enriched tag with a stale offline pin.
              remappedSubMap['geotag'] = resolvedTag.toJson();
              if (decodedChangesMap != null) {
                decodedChangesMap['geotag'] = resolvedTag.toJson();
                remappedSubMap['changes_json'] = jsonEncode(decodedChangesMap);
              }
              if (!resolvedTag.isOfflineUnresolved) {
                final existingHtml = (remappedSubMap['change_summary_html'] ?? '').toString();
                remappedSubMap['change_summary_html'] = SubmissionGeotag.replaceErpNextHtmlBlock(
                  existingHtml,
                  resolvedTag,
                  previousTag: originalTag,
                );
              }
            }

            var subToSync = HcpProfileSubmission.fromJson(remappedSubMap);
            if (subToSync.geotag == null && effectiveOfflineTag != null) {
              subToSync = subToSync.copyWith(geotag: effectiveOfflineTag);
            }
            HcpProfileSubmission syncedDoc;
            if (syncSubmissionExecutorForTesting != null) {
              syncedDoc = await syncSubmissionExecutorForTesting!(
                subToSync,
                isResub,
                isResub ? effectiveResubAction : rawResubAction,
              );
              if (postGeotagAuditOverrideForTesting != null &&
                  subToSync.geotag != null &&
                  (syncedDoc.name ?? '').isNotEmpty) {
                await _postSubmissionGeotagAudit(
                  submissionName: syncedDoc.name!,
                  geotag: subToSync.geotag!,
                );
              }
            } else if (isResub && existingSubName != null && existingSubName.isNotEmpty) {
              final updated = await updateSubmission(existingSubName, subToSync);
              syncedDoc = await applyWorkflowAction(updated, effectiveResubAction);
            } else {
              syncedDoc = await createSubmission(subToSync);
              // Safety verification: if ERPNext ever returned Draft for an Existing HCP, apply Submit for Processing in place (no duplicate)
              if (isExistingDoctor &&
                  syncedDoc.name != null &&
                  syncedDoc.name!.isNotEmpty &&
                  !syncedDoc.name!.startsWith('OFFLINE-') &&
                  (syncedDoc.workflowState ?? '').trim().toLowerCase() != 'processed') {
                syncedDoc = await applyWorkflowAction(
                  syncedDoc.copyWith(profileAction: 'Existing HCP'),
                  'Submit for Processing',
                );
                // If still Draft (e.g., transient server failure right after insert), convert offline item
                // to an in-place resubmission so next sync retries transition on THIS doc with zero duplicates.
                if ((syncedDoc.workflowState ?? '').trim().toLowerCase() != 'processed') {
                  final updatedOfflinePayload = Map<String, dynamic>.from(item.payload);
                  updatedOfflinePayload['is_resubmission'] = true;
                  updatedOfflinePayload['existing_submission_name'] = syncedDoc.name;
                  updatedOfflinePayload['resub_action'] = 'Submit for Processing';
                  await _offlineStore.updateItemStatus(
                    item.localId,
                    status: 'pending',
                    retryCount: item.retryCount + 1,
                    lastError: 'Waiting to finalize Processed status for ${syncedDoc.name}',
                    updatedPayload: updatedOfflinePayload,
                  );
                  throw Exception('Existing HCP ${syncedDoc.name} remained Draft; queued for in-place Processed retry.');
                }
              }
            }

            // ZERO-LEFTOVER CLEANUP: remove SQLite row + temp photo files + any local placeholder
            await _offlineStore.removeItem(item.localId, deleteAttachedFiles: true);
            _cachedSubmissions.removeWhere(
              (s) => s.localQueueId == item.localId || s.name == item.localId,
            );
            syncedCount++;
            final docName = (syncedDoc.hcpFullName ?? '').trim().isNotEmpty
                ? syncedDoc.hcpFullName!.trim()
                : '${syncedDoc.firstName ?? ''} ${syncedDoc.lastName ?? ''}'.trim();
            _recordSyncEvent(
              title: 'Submission Synced',
              subtitle: '${docName.isNotEmpty ? "Dr. $docName" : (syncedDoc.name ?? "Profile")} synced (${syncedDoc.workflowState ?? "Synced"})',
              type: 'synced',
            );
          }
        } catch (e) {
          if (isConnectivityError(e)) {
            _isOffline = true;
            await _offlineStore.updateItemStatus(item.localId, status: 'pending', clearLastError: true);
            break;
          }
          final friendly = formatUserFriendlyError(e, actionLabel: 'sync offline record');
          failedCount++;
          errors.add(friendly);
          _lastSyncError = friendly;
          await _offlineStore.updateItemStatus(
            item.localId,
            status: 'failed',
            retryCount: item.retryCount + 1,
            lastError: friendly,
          );
          _recordSyncEvent(
            title: 'Sync Retry Scheduled',
            subtitle: friendly,
            type: 'error',
          );
        }
      }

      // Prune all temporary ID mappings once the user's queue is completely empty (ZERO leftover data!)
      await _offlineStore.pruneIdMappingsIfQueueEmpty(owner);
      await refreshPendingOfflineQueueState();

      if (syncedCount > 0) {
        _lastSuccessfulSyncAt = DateTime.now();
        _offlineSyncCompletedVersion++;
        // Refresh authoritative ERPNext lists so synced records appear immediately with server IDs
        if (syncSubmissionExecutorForTesting == null && syncInstitutionExecutorForTesting == null && !_isOffline) {
          await Future.wait([
            fetchInstitutions().catchError((_) => <Institution>[]),
            fetchDoctors().catchError((_) => <Hcp>[]),
            fetchHcpAccounts().catchError((_) => <HcpAccount>[]),
            fetchSubmissions().catchError((_) => <HcpProfileSubmission>[]),
          ]);
        }
      }

      final remaining = await _offlineStore.getPendingCount(ownerUser: owner);
      return OfflineSyncResult(
        syncedCount: syncedCount,
        failedCount: failedCount,
        remainingCount: remaining,
        requiresReauth: requiresReauth,
        errors: errors,
      );
    } catch (e) {
      if (isConnectivityError(e)) {
        _isOffline = true;
      }
      final remaining = await _offlineStore.getPendingCount(ownerUser: owner);
      return OfflineSyncResult(
        syncedCount: syncedCount,
        failedCount: failedCount,
        remainingCount: remaining,
        requiresReauth: requiresReauth,
        skippedOffline: _isOffline,
        errors: [...errors, formatUserFriendlyError(e, actionLabel: 'sync offline queue')],
      );
    } finally {
      _isSyncingOfflineQueue = false;
      notifyListeners();
    }
  }

  /// Update/overwrite an existing HCP Profile Submission record (in-place "tamper" to prevent duplicates)
  Future<HcpProfileSubmission> updateSubmission(String submissionName, HcpProfileSubmission submission) async {
    final url = Uri.parse('$baseUrl/api/resource/HCP%20Profile%20Submission/${Uri.encodeComponent(submissionName)}');
    try {
      final payload = submission.toJson();

      // Ensure docstatus and workflow state are properly configured (omit non-existent `status` field)
      final targetWorkflow = submission.workflowState ?? 'Approved';
      final targetAppStatus = submission.applicationStatus ?? 'Applied';
      final targetDocstatus = submission.docstatus;
      payload['workflow_state'] = targetWorkflow;
      payload['application_status'] = targetAppStatus;
      payload.remove('status');
      payload['docstatus'] = targetDocstatus;
      if (targetWorkflow == 'Pending Approval') {
        payload['rejection_reason'] = '';
      }

      // Handle consent_photo if base64 or local-file placeholder
      if (payload['consent_photo'] != null) {
        final cp = payload['consent_photo'].toString().trim();
        if (cp.startsWith('local-file://')) {
          payload.remove('consent_photo');
        } else if (cp.startsWith('data:') || cp.length > 200) {
          try {
            Uint8List? rawBytes;
            if (cp.contains(',')) {
              rawBytes = base64Decode(cp.split(',').last.trim());
            } else {
              rawBytes = base64Decode(cp.trim());
            }
            final uploadedUrl = await uploadFile(
              bytes: rawBytes,
              filename: 'consent_${DateTime.now().millisecondsSinceEpoch}.jpg',
              doctype: 'HCP Profile Submission',
              docname: submissionName,
              fieldname: 'consent_photo',
            );
            if (uploadedUrl != null && uploadedUrl.isNotEmpty) {
              payload['consent_photo'] = uploadedUrl;
            } else {
              payload.remove('consent_photo');
            }
          } catch (e) {
            payload.remove('consent_photo');
          }
        }
      }

      // Handle hcp_photo if base64 or local-file placeholder
      if (payload['hcp_photo'] != null) {
        final hp = payload['hcp_photo'].toString().trim();
        if (hp.startsWith('local-file://')) {
          payload.remove('hcp_photo');
        } else if (hp.startsWith('data:') || hp.length > 200) {
          try {
            Uint8List? rawBytes;
            if (hp.contains(',')) {
              rawBytes = base64Decode(hp.split(',').last.trim());
            } else {
              rawBytes = base64Decode(hp.trim());
            }
            final uploadedUrl = await uploadFile(
              bytes: rawBytes,
              filename: 'hcp_${DateTime.now().millisecondsSinceEpoch}.jpg',
              doctype: 'HCP Profile Submission',
              docname: submissionName,
              fieldname: 'hcp_photo',
            );
            if (uploadedUrl != null && uploadedUrl.isNotEmpty) {
              payload['hcp_photo'] = uploadedUrl;
            } else {
              payload.remove('hcp_photo');
            }
          } catch (e) {
            payload.remove('hcp_photo');
          }
        }
      }

      // Pre-warm needed reference lookups in parallel (0ms when TTL caches are already warm)
      final bool hasUpdSpecRows = payload['table_specialties'] is List && (payload['table_specialties'] as List).isNotEmpty;
      final bool hasUpdWpRows = payload['table_workplaces'] is List && (payload['table_workplaces'] as List).isNotEmpty;
      final Future<List<Specialization>>? updSpecsFuture =
          hasUpdSpecRows ? fetchSpecializations().catchError((_) => <Specialization>[]) : null;
      final Future<List<Institution>>? updInstsFuture =
          hasUpdWpRows ? fetchInstitutions().catchError((_) => <Institution>[]) : null;
      final Future<List<PsgcLocation>>? updPsgcFuture =
          hasUpdWpRows ? fetchPsgcLocations().catchError((_) => <PsgcLocation>[]) : null;

      // Sanitize table_specialties
      if (hasUpdSpecRows) {
        final specs = await updSpecsFuture!;
        final List<Map<String, dynamic>> cleanSpecs = [];
        for (var item in (payload['table_specialties'] as List)) {
          if (item is Map<String, dynamic>) {
            final map = Map<String, dynamic>.from(item);
            final isPref = (map['preferred'] == 1 || map['preferred'] == true ||
                map['is_preferred'] == 1 || map['is_preferred'] == true ||
                map['is_primary'] == 1 || map['is_primary'] == true ||
                map['primary'] == 1 || map['primary'] == true);
            map['preferred'] = isPref ? 1 : 0;
            map['is_preferred'] = isPref ? 1 : 0;
            map['is_primary'] = isPref ? 1 : 0;
            map['primary'] = isPref ? 1 : 0;

            final rawSpec = (map['specialty_name'] ?? map['specialty'] ?? map['hcp_specialty'] ?? '').toString().trim();
            if (rawSpec.isNotEmpty) {
              final specId = LocationResolver.resolveSpecialtyId(rawSpec, specs.isNotEmpty ? specs : null);
              final specName = LocationResolver.resolveSpecialtyName(rawSpec, specs.isNotEmpty ? specs : null);
              map['hcp_specialty'] = specId.isNotEmpty ? specId : rawSpec;
              map['specialty'] = specId.isNotEmpty ? specId : rawSpec;
              map['specialty_name'] = specName.isNotEmpty ? specName : rawSpec;
            }
            final rawSub = (map['sub_specialty_name'] ?? map['sub_specialty'] ?? '').toString().trim();
            if (rawSub.isNotEmpty && rawSub != 'None' && rawSub != '-') {
              final subId = LocationResolver.resolveSpecialtyId(rawSub, specs.isNotEmpty ? specs : null);
              final subName = LocationResolver.resolveSpecialtyName(rawSub, specs.isNotEmpty ? specs : null);
              map['sub_specialty'] = subId.isNotEmpty ? subId : rawSub;
              map['sub_specialty_name'] = subName.isNotEmpty ? subName : rawSub;
            } else {
              map.remove('sub_specialty');
              map.remove('sub_specialty_name');
            }
            cleanSpecs.add(map);
          }
        }
        payload['table_specialties'] = cleanSpecs;
      }

      // Sanitize table_workplaces
      if (hasUpdWpRows) {
        final insts = await updInstsFuture!;
        final psgc = await updPsgcFuture!;
        final List<Map<String, dynamic>> cleanWps = [];
        for (var item in (payload['table_workplaces'] as List)) {
          if (item is Map<String, dynamic>) {
            final map = Map<String, dynamic>.from(item);
            final isPref = (map['preferred'] == 1 || map['preferred'] == true ||
                map['is_preferred'] == 1 || map['is_preferred'] == true ||
                map['is_primary'] == 1 || map['is_primary'] == true ||
                map['primary'] == 1 || map['primary'] == true);
            map['preferred'] = isPref ? 1 : 0;
            map['is_preferred'] = isPref ? 1 : 0;
            map['is_primary'] = isPref ? 1 : 0;
            map['primary'] = isPref ? 1 : 0;

            final rawWp = (map['workplace_name'] ?? map['workplace'] ?? map['hcp_workplace'] ?? map['address'] ?? '').toString().trim();
            final rawCity = (map['city_municipality'] ?? map['city_title'] ?? map['city_name'] ?? map['city'] ?? '').toString().trim();
            final rawProv = (map['province_name'] ?? map['province_title'] ?? map['province'] ?? '').toString().trim();
            final rawReg = (map['region_name'] ?? map['region_title'] ?? map['region'] ?? '').toString().trim();

            if (rawWp.isNotEmpty) {
              final candidateMatch = insts.where((i) =>
                  i.name == rawWp ||
                  i.name.toLowerCase() == rawWp.toLowerCase() ||
                  i.institutionName.toLowerCase() == rawWp.toLowerCase()
              ).firstOrNull;

              if (candidateMatch != null && candidateMatch.isRejected) {
                throw Exception('Cannot update doctor profile: Workplace "${candidateMatch.institutionName}" was rejected by SFE Specialist. Please modify and resubmit via Institution Submission.');
              }

              final resolvedLoc = LocationResolver.resolveCompleteWorkplaceLocation(
                institutionIdOrName: rawWp,
                institutionName: candidateMatch?.institutionName ?? rawWp,
                cityIdOrName: rawCity.isNotEmpty ? rawCity : (candidateMatch?.rawCityMunicipality ?? candidateMatch?.cityMunicipality),
                provinceIdOrName: rawProv.isNotEmpty ? rawProv : (candidateMatch?.rawProvinceName ?? candidateMatch?.provinceName),
                regionIdOrName: rawReg.isNotEmpty ? rawReg : (candidateMatch?.rawRegionName ?? candidateMatch?.regionName),
                streetAddress: candidateMatch?.streetAddress,
                institutions: insts,
                dynamicLocations: psgc,
              );

              String resolvedWpId = resolvedLoc.workplaceId;
              // If live institutions weren't loaded or candidate wasn't verified on server, look up live ID now
              if (!_isOffline && (candidateMatch == null || insts.length <= 200)) {
                final searchTerm = candidateMatch?.institutionName.isNotEmpty == true
                    ? candidateMatch!.institutionName
                    : (resolvedLoc.workplaceName.isNotEmpty && resolvedLoc.workplaceName != 'Workplace'
                        ? resolvedLoc.workplaceName
                        : LocationResolver.resolveInstitutionName(rawWp, insts));
                if (searchTerm.isNotEmpty && !searchTerm.toUpperCase().startsWith('INST-')) {
                  final liveId = await _lookupLiveInstitutionId(searchTerm);
                  if (liveId != null && liveId.isNotEmpty) {
                    resolvedWpId = liveId;
                  }
                }
              }

              map['hcp_workplace'] = resolvedWpId;
              map['workplace'] = resolvedWpId;
              map['workplace_name'] = resolvedLoc.workplaceName;
              map['address'] = resolvedLoc.workplaceName;
              map['city_municipality'] = resolvedLoc.cityId;
              map['city'] = resolvedLoc.cityId;
              map['city_title'] = resolvedLoc.cityName;
              map['city_name'] = resolvedLoc.cityName;
              map['province_name'] = resolvedLoc.provinceId;
              map['province'] = resolvedLoc.provinceId;
              map['province_title'] = resolvedLoc.provinceName;
              map['region_name'] = resolvedLoc.regionId;
              map['region_title'] = resolvedLoc.regionName;
            }
            cleanWps.add(map);
          }
        }
        payload['table_workplaces'] = cleanWps;

        // Guarantee parent payload region_name, province_name, city_municipality, institution match resolved live IDs!
        if (cleanWps.isNotEmpty) {
          final prefMap = cleanWps.firstWhere((w) => w['preferred'] == 1, orElse: () => cleanWps.first);
          final resolvedParentInst = (prefMap['hcp_workplace'] ?? prefMap['workplace_name'] ?? '').toString().trim();
          if (resolvedParentInst.isNotEmpty) {
            payload['institution'] = resolvedParentInst;
          }
          if (payload['city_municipality'] == null || payload['city_municipality'].toString().trim().isEmpty) {
            payload['city_municipality'] = prefMap['city_municipality'];
          }
          if (payload['province_name'] == null || payload['province_name'].toString().trim().isEmpty) {
            payload['province_name'] = prefMap['province_name'];
          }
          if (payload['region_name'] == null || payload['region_name'].toString().trim().isEmpty) {
            final regFromProv = LocationResolver.resolveRegionFromProvince(prefMap['province_title'] ?? prefMap['province_name']);
            final regId = LocationResolver.resolveRegionId(regFromProv);
            payload['region_name'] = regId.isNotEmpty ? regId : (prefMap['region_name'] ?? '1300000000');
          }
        }
      }

      // Sanitize table_contact_info
      if (payload['table_contact_info'] is List && (payload['table_contact_info'] as List).isNotEmpty) {
        final List<Map<String, dynamic>> cleanContacts = [];
        for (var item in (payload['table_contact_info'] as List)) {
          if (item is Map<String, dynamic>) {
            final map = Map<String, dynamic>.from(item);
            final isPref = (map['preferred'] == 1 || map['preferred'] == true ||
                map['is_preferred'] == 1 || map['is_preferred'] == true ||
                map['is_primary'] == 1 || map['is_primary'] == true ||
                map['primary'] == 1 || map['primary'] == true);
            map['preferred'] = isPref ? 1 : 0;
            map['is_preferred'] = isPref ? 1 : 0;
            map['is_primary'] = isPref ? 1 : 0;
            map['primary'] = isPref ? 1 : 0;
            cleanContacts.add(map);
          }
        }
        payload['table_contact_info'] = cleanContacts;
      }

      // Root level links
      if (payload['province_name'] != null || payload['province'] != null) {
        final raw = (payload['province_name'] ?? payload['province']).toString();
        var provId = LocationResolver.resolveProvinceId(raw);
        final provName = LocationResolver.resolveProvinceName(raw);
        if (provId == '1376000000' || provId.startsWith('1376')) {
          provId = '1380600000';
        }
        payload['province_name'] = provId.isNotEmpty ? provId : raw;
        payload['province'] = provId.isNotEmpty ? provId : raw;
        payload['province_title'] = provName.isNotEmpty ? provName : raw;
      }
      if (payload['city_municipality'] != null || payload['city'] != null) {
        final raw = (payload['city_municipality'] ?? payload['city']).toString();
        var cityId = LocationResolver.resolveCityId(raw);
        final cityName = LocationResolver.resolveCityName(raw);
        if (cityId == '133900000' || cityId.startsWith('1339')) {
          cityId = '1380608000';
        }
        payload['city_municipality'] = cityId.isNotEmpty ? cityId : raw;
        payload['city'] = cityId.isNotEmpty ? cityId : raw;
        payload['city_title'] = cityName.isNotEmpty ? cityName : raw;
      }
      if (payload['region_name'] != null || payload['region'] != null) {
        final raw = (payload['region_name'] ?? payload['region']).toString();
        final regId = LocationResolver.resolveRegionId(raw);
        payload['region_name'] = regId.isNotEmpty ? regId : raw;
        payload['region'] = regId.isNotEmpty ? regId : raw;
      }
      if (payload['institution'] != null) {
        final raw = payload['institution'].toString();
        final instId = LocationResolver.resolveInstitutionId(raw);
        final instName = LocationResolver.resolveInstitutionName(raw);
        payload['institution'] = instId.isNotEmpty ? instId : raw;
        payload['institution_name'] = instName.isNotEmpty ? instName : raw;
      }
      if (payload['birth_date'] == null || payload['birth_date'].toString().trim().isEmpty) {
        payload.remove('birth_date');
      }
      if (payload['prc_number'] == null || payload['prc_number'].toString().trim().isEmpty) {
        payload.remove('prc_number');
      }

      final allowedDoctypeFields = {
        'doctype',
        'name',
        'hcp_name',
        'hcp_full_name',
        'first_name',
        'middle_name',
        'last_name',
        'show_hcp_form',
        'birth_date',
        'prc_number',
        'hcp_photo',
        'consent_privacy_understood',
        'opt_in_person',
        'opt_email',
        'opt_telephone',
        'opt_sms',
        'opt_no_thanks',
        'consent_signature',
        'consent_photo',
        'hcp_type',
        'hcp_practice',
        'table_specialties',
        'table_workplaces',
        'table_contact_info',
        'region_name',
        'province_name',
        'city_municipality',
        'barangay_name',
        'institution',
        'account_or_program',
        'territory',
        'sales_person',
        'user_id',
        'medrep_email',
        'survey_template',
        'survey_template_title',
        'survey_response',
        'submission_date',
        'workflow_state',
        'application_status',
        'rejection_reason',
        'docstatus',
        'profile_action',
        'change_summary_html',
        'changes_json',
        'answers',
      };
      _sanitizeSubmissionSurveyPayload(payload, submission);

      payload.removeWhere((k, _) => !allowedDoctypeFields.contains(k));

      await ensureCsrfToken();

      HcpProfileSubmission updatedResult;
      var response = await http.put(
        url,
        headers: _headers,
        body: jsonEncode(payload),
      ).timeout(const Duration(seconds: 15));
      if (response.statusCode == 400 && response.body.contains('CSRFTokenError')) {
        _csrfToken = null;
        await ensureCsrfToken();
        response = await http.put(
          url,
          headers: _headers,
          body: jsonEncode(payload),
        ).timeout(const Duration(seconds: 15));
      }

      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        final data = body['data'] ?? payload;
        data['name'] = submissionName;
        updatedResult = HcpProfileSubmission.fromJson(data);
      } else {
        // Fallback: frappe.client.save
        final rpcUrl = Uri.parse('$baseUrl/api/method/frappe.client.save');
        var rpcResp = await http.post(
          rpcUrl,
          headers: _headers,
          body: jsonEncode({
            'doc': {
              'doctype': 'HCP Profile Submission',
              'name': submissionName,
              ...payload,
            }
          }),
        ).timeout(const Duration(seconds: 15));
        if (rpcResp.statusCode == 400 && rpcResp.body.contains('CSRFTokenError')) {
          _csrfToken = null;
          await ensureCsrfToken();
          rpcResp = await http.post(
            rpcUrl,
            headers: _headers,
            body: jsonEncode({
              'doc': {
                'doctype': 'HCP Profile Submission',
                'name': submissionName,
                ...payload,
              }
            }),
          ).timeout(const Duration(seconds: 15));
        }
        if (rpcResp.statusCode == 200) {
          final body = jsonDecode(rpcResp.body);
          final docData = body['message'] ?? body['data'] ?? payload;
          docData['name'] = submissionName;
          updatedResult = HcpProfileSubmission.fromJson(docData);
        } else {
          // Fallback: frappe.client.set_value for key scalar values
          bool anySetValueOk = false;
          try {
            final setValUrl = Uri.parse('$baseUrl/api/method/frappe.client.set_value');
            for (var entry in payload.entries) {
              if (entry.key != 'doctype' && entry.key != 'name' && entry.value is! List) {
                final svRes = await http.post(
                  setValUrl,
                  headers: _headers,
                  body: jsonEncode({
                    'doctype': 'HCP Profile Submission',
                    'name': submissionName,
                    'fieldname': entry.key,
                    'value': entry.value,
                  }),
                );
                if (svRes.statusCode == 200) {
                  anySetValueOk = true;
                }
              }
            }
          } catch (_) {}
          if (!anySetValueOk) {
            throw Exception('Failed to update submission $submissionName: HTTP ${response.statusCode} - ${response.body}');
          }
          payload['name'] = submissionName;
          updatedResult = HcpProfileSubmission.fromJson(payload);
        }
      }

      if ((submission.surveyTemplate ?? '').trim().isNotEmpty &&
          submission.answers.any((a) => SubmissionAnswer.isAnswerPopulated(a.answer))) {
        final syncedSurveyResp = await createOrUpdateSurveyResponse(
          submission: submission.copyWith(
            surveyResponse: submission.surveyResponse ?? updatedResult.surveyResponse,
          ),
          submissionName: submissionName,
        );
        if (syncedSurveyResp?.name != null && syncedSurveyResp!.name!.trim().isNotEmpty) {
          updatedResult = updatedResult.copyWith(surveyResponse: syncedSurveyResp.name!.trim());
        }
      }

      if (submission.geotag != null) {
        await _postSubmissionGeotagAudit(
          submissionName: submissionName,
          geotag: submission.geotag!,
        );
        if (updatedResult.geotag == null) {
          updatedResult = updatedResult.copyWith(geotag: submission.geotag);
        }
      }

      // Update submissions cache in-place
      try {
        final cache = await _readFromCache('submissions_cache.json');
        if (cache != null) {
          final List<dynamic> dataList = jsonDecode(cache);
          final index = dataList.indexWhere((item) => (item is Map && item['name'] == submissionName));
          if (index >= 0) {
            dataList[index] = updatedResult.toJson();
          } else {
            dataList.insert(0, updatedResult.toJson());
          }
          await _writeToCache('submissions_cache.json', jsonEncode(dataList));
        }
      } catch (_) {}

      return updatedResult;
    } catch (e) {
      AppLogger.d('ApiService', 'Update submission error: $e');
      rethrow;
    }
  }

  /// Apply a workflow transition action on an HCP Profile Submission
  Future<HcpProfileSubmission> applyWorkflowAction(HcpProfileSubmission submission, String action, {String remarks = ''}) async {
    final subName = submission.name;
    if (subName == null || subName.isEmpty) {
      throw Exception('Cannot apply workflow action: submission name is missing.');
    }

    // 1. In-flight Concurrency Mutex Lock (Eliminates Lost Updates)
    if (_inFlightSubmissions.contains(subName)) {
      throw Exception('A workflow transaction for submission "$subName" is currently in progress. Please wait.');
    }
    _inFlightSubmissions.add(subName);

    try {
      // 2. Authoritative Fresh Live Read (Eliminates Fuzzy / Non-Repeatable Reads)
      HcpProfileSubmission liveSubmission = submission;
      try {
        liveSubmission = await fetchSubmissionDetail(subName);
      } catch (e) {
        AppLogger.d('ApiService', '[WORKFLOW] Using provided submission snapshot (live fetch notice: $e)');
      }

      // 3. Idempotency Guards: If already in desired terminal state, return immediately
      if (action == 'Approve' && (liveSubmission.workflowState == 'Approved' || liveSubmission.docstatus == 1)) {
        AppLogger.d('ApiService', '[WORKFLOW] Submission "$subName" is ALREADY approved. Returning current record.');
        return liveSubmission;
      }
      if (action == 'Reject' && liveSubmission.workflowState == 'Rejected') {
        AppLogger.d('ApiService', '[WORKFLOW] Submission "$subName" is ALREADY rejected. Returning current record.');
        return liveSubmission;
      }
      if (liveSubmission.workflowState == 'Processed' && (action == 'Submit for Processing' || action == 'Select for Processing')) {
        AppLogger.d('ApiService', '[WORKFLOW] Submission "$subName" is ALREADY processed. Returning current record.');
        return liveSubmission;
      }

      String targetState = '';
      int targetDocStatus = 0;

      final normalizedAction = action.trim();
      String effectiveAction = normalizedAction;

      switch (normalizedAction) {
        case 'Submit for Processing':
        case 'Select for Processing':
          targetState = 'Processed';
          targetDocStatus = 0;
          effectiveAction = 'Submit for Processing';
          break;
        case 'Submit for Approval':
          targetState = 'Pending Approval';
          targetDocStatus = 0;
          effectiveAction = 'Submit for Approval';
          break;
        case 'Approve':
          targetState = 'Approved';
          targetDocStatus = 1;
          effectiveAction = 'Approve';
          break;
        case 'Reject':
          targetState = 'Rejected';
          targetDocStatus = 0;
          effectiveAction = 'Reject';
          break;
      }

      if (action == 'Approve') {
        _prefetchedWorkflowDetail = liveSubmission;
        _lastApprovedSubmissionResult = null;
        try {
          await approveSubmission(liveSubmission);
        } finally {
          _prefetchedWorkflowDetail = null;
        }
        invalidateResourceCaches(submissions: true, doctors: true, accounts: true);
        if (_lastApprovedSubmissionResult != null &&
            _lastApprovedSubmissionResult!.name == subName) {
          final approved = _lastApprovedSubmissionResult!;
          _lastApprovedSubmissionResult = null;
          return approved;
        }
        final updateUrl = Uri.parse('$baseUrl/api/resource/HCP%20Profile%20Submission/${Uri.encodeComponent(subName)}');
        try {
          final freshResp = await http.get(updateUrl, headers: _headers).timeout(const Duration(seconds: 10));
          if (freshResp.statusCode == 200) {
            final freshBody = jsonDecode(freshResp.body);
            return HcpProfileSubmission.fromJson(freshBody['data']);
          }
        } catch (_) {}
        return liveSubmission.copyWith(workflowState: 'Approved', status: 'Approved', docstatus: 1);
      }

      if (action == 'Reject') {
        _prefetchedWorkflowDetail = liveSubmission;
        try {
          final rejectedSub = await rejectSubmission(subName, remarks: remarks, submission: liveSubmission);
          invalidateResourceCaches(submissions: true);
          return rejectedSub;
        } finally {
          _prefetchedWorkflowDetail = null;
        }
      }

      if (action == 'Submit for Processing' || action == 'Select for Processing') {
        try {
          await processExistingSubmission(liveSubmission);
        } catch (e) {
          AppLogger.d('ApiService', '[WORKFLOW] processExistingSubmission notice: $e');
        }
      }

      // For "Submit for Processing" and "Submit for Approval":
      final effectiveActionProfile = (effectiveAction == 'Submit for Processing')
          ? 'Existing HCP'
          : (liveSubmission.profileAction ?? (liveSubmission.hcpName.isNotEmpty ? 'Existing HCP' : 'New HCP'));
      final targetAppStatus = (targetState == 'Processed' || targetState == 'Approved')
          ? 'Applied'
          : 'Not Applied';

      // Ensure New HCP submissions bypass ERPNext sync_submission hook crash
      if (effectiveActionProfile == 'New HCP') {
        try {
          await ensureCsrfToken();
          final preArmUrl = Uri.parse('$baseUrl/api/method/frappe.client.set_value');
          await http.post(
            preArmUrl,
            headers: _headers,
            body: jsonEncode({
              'doctype': 'HCP Profile Submission',
              'name': subName,
              'fieldname': 'application_status',
              'value': 'Applied',
            }),
          ).timeout(const Duration(seconds: 15));
        } catch (_) {}
      }

      final wfOutcome = await ensureSubmissionWorkflowState(
        submissionName: subName,
        effectiveProfileAction: effectiveActionProfile,
        actionToApply: effectiveAction,
        targetWfState: targetState,
        targetAppStatus: targetAppStatus,
        targetDocstatus: targetDocStatus,
        seedDoc: {
          'doctype': 'HCP Profile Submission',
          'name': subName,
          'profile_action': effectiveActionProfile,
          ...liveSubmission.toJson(),
        },
        maxAttempts: 3,
      );

      final String resolvedState = wfOutcome.confirmed
          ? targetState
          : (wfOutcome.liveWorkflowState.isNotEmpty
              ? wfOutcome.liveWorkflowState
              : (liveSubmission.workflowState ?? 'Draft'));
      final String resolvedAppStatus = wfOutcome.confirmed
          ? targetAppStatus
          : (wfOutcome.serverDoc?['application_status']?.toString().trim().isNotEmpty == true
              ? wfOutcome.serverDoc!['application_status'].toString().trim()
              : (liveSubmission.applicationStatus ?? 'Not Applied'));

      // Update local cache & in-memory cache with authoritative server state
      final transitioned = wfOutcome.serverDoc != null
          ? HcpProfileSubmission.fromJson({
              ...wfOutcome.serverDoc!,
              'workflow_state': resolvedState,
              'application_status': resolvedAppStatus,
              'profile_action': effectiveActionProfile,
            })
          : liveSubmission.copyWith(
              profileAction: effectiveActionProfile,
              workflowState: resolvedState,
              status: resolvedState,
              applicationStatus: resolvedAppStatus,
              docstatus: wfOutcome.confirmed ? targetDocStatus : liveSubmission.docstatus,
            );
      await _updateSubmissionInLocalCache(transitioned);
      return transitioned;
    } finally {
      _inFlightSubmissions.remove(subName);
    }
  }

  /// Bulk approve multiple HCP Profile Submissions sequentially.
  /// Calls [applyWorkflowAction] with 'Approve' for each submission.
  /// Returns a map with 'successCount', 'failureCount', and 'errors'.
  Future<Map<String, dynamic>> bulkApproveSubmissions(
    List<HcpProfileSubmission> submissions, {
    void Function(int current, int total, String doctorName)? onProgress,
  }) async {
    int successCount = 0;
    int failureCount = 0;
    final List<String> errors = [];

    for (int i = 0; i < submissions.length; i++) {
      final sub = submissions[i];
      final docName = (sub.hcpFullName != null && sub.hcpFullName!.isNotEmpty)
          ? sub.hcpFullName!
          : (sub.hcpName.isNotEmpty ? sub.hcpName : (sub.name ?? 'Doctor'));
      if (onProgress != null) {
        onProgress(i + 1, submissions.length, docName);
      }
      try {
        await applyWorkflowAction(sub, 'Approve');
        successCount++;
      } catch (e) {
        failureCount++;
        errors.add('$docName: $e');
        AppLogger.d('ApiService', '[BULK APPROVE ERROR] Failed to approve ${sub.name}: $e');
      }
    }

    // Refresh masterlists and submissions cache in parallel (invalidating TTL first)
    invalidateResourceCaches(submissions: true, doctors: true, accounts: true);
    await Future.wait([
      fetchDoctors().catchError((_) => <Hcp>[]),
      fetchHcpAccounts().catchError((_) => <HcpAccount>[]),
      fetchSubmissions().catchError((_) => <HcpProfileSubmission>[]),
    ]);

    return {
      'successCount': successCount,
      'failureCount': failureCount,
      'errors': errors,
    };
  }

  /// Checks whether [value] looks like a valid email address before sending to Frappe Email fields.
  static bool isValidEmailAddress(String? value) {
    final v = (value ?? '').trim();
    if (v.isEmpty) return false;
    return RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v);
  }

  /// Extracts a concise readable error message from Frappe REST/RPC JSON error bodies.
  String _extractFrappeErrorSummary(String body) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return '';
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map) {
        final serverMsgs = decoded['_server_messages'];
        if (serverMsgs is String && serverMsgs.trim().isNotEmpty) {
          try {
            final msgList = jsonDecode(serverMsgs);
            if (msgList is List && msgList.isNotEmpty) {
              final first = msgList.first;
              if (first is String) {
                try {
                  final inner = jsonDecode(first);
                  if (inner is Map && inner['message'] != null) {
                    final s = cleanCommentHtml(inner['message'].toString()).trim();
                    return s.length > 220 ? '${s.substring(0, 220)}...' : s;
                  }
                } catch (_) {
                  final s = cleanCommentHtml(first).trim();
                  return s.length > 220 ? '${s.substring(0, 220)}...' : s;
                }
              }
            }
          } catch (_) {}
        }
        for (final key in ['exception', 'message', 'exc_type']) {
          final v = decoded[key];
          if (v != null && v.toString().trim().isNotEmpty) {
            final s = cleanCommentHtml(v.toString()).trim();
            return s.length > 220 ? '${s.substring(0, 220)}...' : s;
          }
        }
      }
    } catch (_) {}
    final cleaned = cleanCommentHtml(trimmed).trim();
    return cleaned.length > 220 ? '${cleaned.substring(0, 220)}...' : cleaned;
  }

  /// Sync HCP Account in ERPNext for the doctor under active program
  Future<void> syncHcpAccount({
    required String hcpId,
    required String hcpFullName,
    String? prcNumber,
    required String program,
    required String territory,
    String? salesPerson,
    String? userId,
    List<HcpAccountSpecialization> specialties = const [],
    List<HcpAccountWorkplace> workplaces = const [],
    List<HcpAccountContact> contacts = const [],
  }) async {
    final isAlreadyLocked = hcpId.isNotEmpty && _inFlightHcpIds.contains(hcpId);
    if (!isAlreadyLocked && hcpId.isNotEmpty) {
      _inFlightHcpIds.add(hcpId);
    }
    try {
      await ensureCsrfToken();
      final cleanProgram = LocationResolver.resolveProgramBranch(program);
      final validFrom = HcpAccount.calculateMonthValidFrom();
      final validTo = HcpAccount.calculateMonthValidTo();

      // Check if HCP Account already exists for this doctor, program, and territory in the CURRENT active month
      final targetTerrUpper = territory.trim().toUpperCase();
      final searchUrl = Uri.parse(
        '$baseUrl/api/resource/HCP%20Account?filters=[["hcp","=","$hcpId"]]&fields=["name","account_or_program","territory","user_id","valid_from","valid_to"]&limit_page_length=100',
      );
      final searchResp = await http.get(searchUrl, headers: _headers).timeout(const Duration(seconds: 15));
      String? existingAccountName;
      String? fallbackAccountName;
      final List<dynamic> accountRecords = [];
      bool isSameTerritoryScope(dynamic rec) {
        final recTerrUpper = (rec['territory'] ?? '').toString().trim().toUpperCase();
        if (targetTerrUpper.isEmpty) return true;
        if (recTerrUpper == targetTerrUpper) return true;
        // Only treat an unassigned/blank-territory legacy record as matching if owned by the same user
        if (recTerrUpper.isEmpty) {
          final recUid = (rec['user_id'] ?? '').toString().trim().toLowerCase();
          final targetUid = (userId ?? loggedInEmail ?? '').trim().toLowerCase();
          if (targetUid.isEmpty || recUid.isEmpty || recUid == targetUid) {
            return true;
          }
        }
        return false;
      }

      if (searchResp.statusCode == 200) {
        final searchBody = jsonDecode(searchResp.body);
        accountRecords.addAll(searchBody['data'] ?? []);
        for (var d in accountRecords) {
          final aProg = (d['account_or_program'] ?? '').toString().trim();
          final vFrom = (d['valid_from'] ?? '').toString().trim();
          // Strictly match existing account in the current month AND same territory so BA1 never overwrites BA2
          if (LocationResolver.isSameProgram(aProg, cleanProgram) && isSameTerritoryScope(d)) {
            if (vFrom.startsWith(validFrom)) {
              existingAccountName = d['name'];
              break;
            }
            if (vFrom.isEmpty && fallbackAccountName == null) {
              fallbackAccountName = d['name'];
            }
          }
        }
        existingAccountName ??= fallbackAccountName;
      }

      final effectiveSalesPerson = (salesPerson != null && salesPerson.trim().isNotEmpty)
          ? salesPerson.trim()
          : getTerritoryManagerForTerritory(territory);

      // Filter strictly to the single preferred item for this program's HCP Account
      final prefSpecsList = specialties.where((s) => s.preferred || s.isPrimary).toList();
      final effectiveSpec = prefSpecsList.isNotEmpty
          ? prefSpecsList.first
          : (specialties.isNotEmpty ? specialties.first : null);

      // Clean specialization child table links - strictly 1 preferred row
      final List<Map<String, dynamic>> cleanSpecs = [];
      if (effectiveSpec != null) {
        final sId = LocationResolver.resolveSpecialtyId(effectiveSpec.hcpSpecialty);
        if (sId.isNotEmpty) {
          final subId = (effectiveSpec.subSpecialty != null &&
                  effectiveSpec.subSpecialty!.isNotEmpty &&
                  effectiveSpec.subSpecialty != '-')
              ? LocationResolver.resolveSpecialtyId(effectiveSpec.subSpecialty)
              : null;
          cleanSpecs.add({
            'hcp_specialty': sId,
            if (subId != null && subId.isNotEmpty) 'sub_specialty': subId,
          });
        }
      }

      final usableWorkplaces = workplaces.where((w) {
        final wpRaw = w.hcpWorkplace.trim();
        return wpRaw.isNotEmpty;
      }).toList();

      final prefWpsList = usableWorkplaces.where((w) => w.preferred || w.isPrimary).toList();
      final effectiveWp = prefWpsList.isNotEmpty
          ? prefWpsList.first
          : (usableWorkplaces.isNotEmpty ? usableWorkplaces.first : null);

      // Clean workplace child table links - strictly 1 preferred row (never fabricate Manila Doctors Hospital / INST-00001)
      final List<Map<String, dynamic>> cleanWps = [];
      if (effectiveWp != null) {
        final resolvedLoc = LocationResolver.resolveCompleteWorkplaceLocation(
          institutionIdOrName: effectiveWp.hcpWorkplace,
          institutionName: effectiveWp.address,
          cityIdOrName: effectiveWp.cityMunicipality,
          provinceIdOrName: effectiveWp.provinceName,
          institutions: _cachedInstitutions,
        );
        String resolvedAccountWpId = resolvedLoc.workplaceId;
        if (!_isOffline && (!_institutionsLoadedFromServer || _cachedInstitutions.length <= 200)) {
          final wpQuery = resolvedLoc.workplaceName.isNotEmpty && resolvedLoc.workplaceName != 'Workplace'
              ? resolvedLoc.workplaceName
              : LocationResolver.resolveInstitutionName(effectiveWp.hcpWorkplace, _cachedInstitutions);
          if (wpQuery.isNotEmpty && !wpQuery.toUpperCase().startsWith('INST-')) {
            final liveId = await _lookupLiveInstitutionId(wpQuery, forceServer: true);
            if (liveId != null && liveId.isNotEmpty) {
              resolvedAccountWpId = liveId;
            }
          }
        }
        if (resolvedAccountWpId.trim().isNotEmpty) {
          cleanWps.add({
            'hcp_workplace': resolvedAccountWpId,
            if (resolvedLoc.cityId.trim().isNotEmpty) 'city_municipality': resolvedLoc.cityId,
            if (resolvedLoc.provinceId.trim().isNotEmpty) 'province_name': resolvedLoc.provinceId,
          });
        }
      }

      final prefContactsList = contacts.where((c) => c.preferred || c.isPrimary).toList();
      final effectiveContact = prefContactsList.isNotEmpty
          ? prefContactsList.first
          : (contacts.isNotEmpty ? contacts.first : null);

      // Clean contact child table - strictly 1 preferred row with valid email filtering
      final List<Map<String, dynamic>> cleanContacts = [];
      if (effectiveContact != null) {
        final rawNum = (effectiveContact.contactNumber ?? '').trim();
        final rawEm = (effectiveContact.emailAddress ?? '').trim();
        final bool emIsEmail = isValidEmailAddress(rawEm);
        final bool numIsEmail = isValidEmailAddress(rawNum);
        final String resolvedNum = numIsEmail ? '' : rawNum;
        final String resolvedEm = emIsEmail ? rawEm : (numIsEmail ? rawNum : '');
        if (resolvedNum.isNotEmpty || resolvedEm.isNotEmpty) {
          cleanContacts.add({
            if (resolvedNum.isNotEmpty) 'contact_number': resolvedNum,
            if (resolvedEm.isNotEmpty) 'email_address': resolvedEm,
          });
        }
      }

      // Extract summary top-level fields for preferred data
      final primarySpecId = cleanSpecs.isNotEmpty ? cleanSpecs.first['hcp_specialty'] : null;
      final primarySubSpecId = cleanSpecs.isNotEmpty ? cleanSpecs.first['sub_specialty'] : null;
      final primaryWpId = cleanWps.isNotEmpty ? cleanWps.first['hcp_workplace'] : null;
      final wpApprovalNote = LocationResolver.getInstitutionApprovalStatusNote(primaryWpId, _cachedInstitutions);
      final primaryContactNum = cleanContacts.isNotEmpty ? cleanContacts.first['contact_number'] : null;
      final primaryEmail = cleanContacts.isNotEmpty ? cleanContacts.first['email_address'] : null;

      final Map<String, dynamic> payload = {
        'account_or_program': cleanProgram,
        if (territory.trim().isNotEmpty) 'territory': territory.trim(),
        if (effectiveSalesPerson.trim().isNotEmpty) 'sales_person': effectiveSalesPerson.trim(),
        'user_id': userId ?? loggedInEmail ?? 'jptan@profinsights.biz',
        'hcp': hcpId,
        'hcp_name': hcpFullName,
        if (prcNumber != null && prcNumber.trim().isNotEmpty) 'prc_number': prcNumber.trim(),
        'valid_from': validFrom,
        'valid_to': validTo,
        if (primarySpecId != null) 'specialty': primarySpecId,
        if (primarySubSpecId != null) 'sub_specialty': primarySubSpecId,
        if (primaryWpId != null) 'workplace_id': primaryWpId,
        if (primaryWpId != null) 'workplace_approval_note': wpApprovalNote,
        if (primaryContactNum != null) 'contact_number': primaryContactNum,
        if (primaryEmail != null) 'contact_email': primaryEmail,
        'specialization': cleanSpecs,
        if (cleanWps.isNotEmpty) 'workplace_info': cleanWps,
        'contact_info': cleanContacts,
      };

      Future<bool> updateExistingAccount(String accountName, Map<String, dynamic> bodyPayload) async {
        final updateUrl = Uri.parse('$baseUrl/api/resource/HCP%20Account/${Uri.encodeComponent(accountName)}');
        final resp = await http.put(updateUrl, headers: _headers, body: jsonEncode(bodyPayload)).timeout(const Duration(seconds: 15));
        if (resp.statusCode == 200) return true;
        final rpcUrl = Uri.parse('$baseUrl/api/method/frappe.client.save');
        final rpcResp = await http.post(
          rpcUrl,
          headers: _headers,
          body: jsonEncode({
            'doc': {
              'doctype': 'HCP Account',
              'name': accountName,
              ...bodyPayload,
            }
          }),
        ).timeout(const Duration(seconds: 15));
        if (rpcResp.statusCode == 200) return true;
        final errSummary = _extractFrappeErrorSummary(rpcResp.body.isNotEmpty ? rpcResp.body : resp.body);
        throw Exception('Failed to update HCP Account ($accountName): HTTP ${resp.statusCode}, RPC ${rpcResp.statusCode}${errSummary.isNotEmpty ? " ($errSummary)" : ""}');
      }

      if (existingAccountName != null) {
        await updateExistingAccount(existingAccountName, payload);
      } else {
        final createUrl = Uri.parse('$baseUrl/api/resource/HCP%20Account');
        var resp = await http.post(createUrl, headers: _headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
        if (resp.statusCode != 200) {
          final firstErr = _extractFrappeErrorSummary(resp.body);
          final lowerErr = firstErr.toLowerCase();
          AppLogger.d('ApiService', '[HCP ACCOUNT] Initial POST ${resp.statusCode}: $firstErr');

          // 1. Duplicate fallback -> locate existing HCP Account for doctor+program+territory and PUT instead
          if (lowerErr.contains('duplicate') || lowerErr.contains('already exists') || lowerErr.contains('unique')) {
            String? dupName;
            for (final d in accountRecords) {
              final aProg = (d['account_or_program'] ?? '').toString().trim();
              if (LocationResolver.isSameProgram(aProg, cleanProgram) && isSameTerritoryScope(d) && d['name'] != null) {
                dupName = d['name'].toString();
                break;
              }
            }
            if (dupName == null) {
              try {
                final dupCheckResp = await http.get(searchUrl, headers: _headers);
                if (dupCheckResp.statusCode == 200) {
                  final list = (jsonDecode(dupCheckResp.body)['data'] ?? []) as List<dynamic>;
                  for (final d in list) {
                    final aProg = (d['account_or_program'] ?? '').toString().trim();
                    if (LocationResolver.isSameProgram(aProg, cleanProgram) && isSameTerritoryScope(d) && d['name'] != null) {
                      dupName = d['name'].toString();
                      break;
                    }
                  }
                }
              } catch (_) {}
            }
            if (dupName != null && dupName.isNotEmpty) {
              await updateExistingAccount(dupName, payload);
              return;
            }
          }

          // 2. LinkValidationError / Could not find optional link fallback
          Map<String, dynamic> effectivePayload = Map<String, dynamic>.from(payload);
          if (resp.statusCode == 417 && (lowerErr.contains('linkvalidationerror') || lowerErr.contains('could not find'))) {
            final retryPayload = Map<String, dynamic>.from(payload);
            bool stripped = false;
            if (lowerErr.contains('workplace') || lowerErr.contains('institution')) {
              final wpQuery = (effectiveWp?.address ?? '').trim().isNotEmpty
                  ? effectiveWp!.address!.trim()
                  : LocationResolver.resolveInstitutionName(primaryWpId?.toString(), _cachedInstitutions);
              final liveWpId = wpQuery.isNotEmpty ? await _lookupLiveInstitutionId(wpQuery, forceServer: true) : null;
              if (liveWpId != null && liveWpId.isNotEmpty) {
                retryPayload['workplace_id'] = liveWpId;
                if (retryPayload['workplace_info'] is List) {
                  retryPayload['workplace_info'] = (retryPayload['workplace_info'] as List).map((item) {
                    if (item is Map) {
                      final m = Map<String, dynamic>.from(item);
                      m['hcp_workplace'] = liveWpId;
                      return m;
                    }
                    return item;
                  }).toList();
                }
                stripped = true;
              }
            }
            if (lowerErr.contains('sales person') || lowerErr.contains('sales_person')) {
              retryPayload.remove('sales_person');
              stripped = true;
            }
            if (lowerErr.contains('territory')) {
              retryPayload.remove('territory');
              stripped = true;
            }
            if (lowerErr.contains('sub_specialty') || lowerErr.contains('sub specialty')) {
              retryPayload.remove('sub_specialty');
              if (retryPayload['specialization'] is List) {
                retryPayload['specialization'] = (retryPayload['specialization'] as List).map((item) {
                  if (item is Map) {
                    final m = Map<String, dynamic>.from(item);
                    m.remove('sub_specialty');
                    return m;
                  }
                  return item;
                }).toList();
              }
              stripped = true;
            } else if (lowerErr.contains('specialty')) {
              retryPayload.remove('specialty');
              retryPayload['specialization'] = [];
              stripped = true;
            }
            if (stripped) {
              effectivePayload = retryPayload;
              resp = await http.post(createUrl, headers: _headers, body: jsonEncode(effectivePayload));
              if (resp.statusCode == 200) return;
            }
          }

          final rpcUrl = Uri.parse('$baseUrl/api/method/frappe.client.insert');
          final rpcResp = await http.post(
            rpcUrl,
            headers: _headers,
            body: jsonEncode({
              'doc': {
                'doctype': 'HCP Account',
                ...effectivePayload,
              }
            }),
          ).timeout(const Duration(seconds: 12));
          if (rpcResp.statusCode != 200) {
            final rpcErr = _extractFrappeErrorSummary(rpcResp.body);
            final detail = rpcErr.isNotEmpty ? rpcErr : firstErr;
            throw Exception('Failed to create HCP Account: HTTP ${resp.statusCode}, RPC ${rpcResp.statusCode}${detail.isNotEmpty ? " ($detail)" : ""}');
          }
        }
      }
      invalidateResourceCaches(accounts: true);
    } catch (e) {
      AppLogger.d('ApiService', 'Sync HCP Account error: $e');
      rethrow;
    } finally {
      if (!isAlreadyLocked && hcpId.isNotEmpty) {
        _inFlightHcpIds.remove(hcpId);
      }
    }
  }

  /// Process an Existing HCP submission (Direct Auto-Merge into HCP Masterlist & HCP Account Sync)
  /// Aligned with AGENTS.md:
  /// - Action: 'Submit for Processing' -> State: 'Processed'
  /// - Requires NO Managerial Approval
  /// - Merges automatically upon submission directly into universal HCP record and syncs HCP Account with preferred features active.
  Future<void> processExistingSubmission(HcpProfileSubmission submission) async {
    final subName = submission.name;
    HcpProfileSubmission fullSub = submission;
    final bool alreadyHasChildTables =
        submission.specialties.isNotEmpty || submission.workplaces.isNotEmpty || submission.contacts.isNotEmpty;
    if (subName != null && subName.isNotEmpty && !alreadyHasChildTables) {
      try {
        fullSub = await fetchSubmissionDetail(subName);
      } catch (_) {}
    }

    String effectiveHcpId = (fullSub.hcpName).trim();
    if (effectiveHcpId.isEmpty || effectiveHcpId == 'NEW-HCP') {
      AppLogger.d('ApiService', '[PROCESS EXISTING] Notice: hcpName is empty, cannot update existing doctor masterlist.');
      return;
    }

    final submittingUser = (fullSub.userId != null && fullSub.userId!.trim().isNotEmpty)
        ? fullSub.userId!.trim()
        : ((fullSub.medrepEmail != null && fullSub.medrepEmail!.trim().isNotEmpty)
            ? fullSub.medrepEmail!.trim()
            : (fullSub.owner ?? loggedInEmail ?? ''));
    final targetProg = (fullSub.accountOrProgram != null && fullSub.accountOrProgram!.trim().isNotEmpty)
        ? fullSub.accountOrProgram!.trim()
        : selectedProgram;

    // Fetch existing doctor detail and resolve user territory concurrently
    final territoryFuture = resolveUserTerritory(
      userEmail: submittingUser,
      program: targetProg,
      currentTerritory: fullSub.territory,
      currentSalesPerson: fullSub.salesPerson,
    );

    // 1. Additive Merge into universal HCP Masterlist
    try {
      final existing = await fetchDoctorDetail(effectiveHcpId);

      // Additive merge of specialties
      final Map<String, HcpSpecialty> mergedSpecs = {};
      for (var s in existing.specialties) {
        mergedSpecs[s.hcpSpecialty] = s;
      }
      for (var s in fullSub.specialties) {
        final specId = LocationResolver.resolveSpecialtyId(s.hcpSpecialty);
        if (specId.isNotEmpty) {
          mergedSpecs[specId] = HcpSpecialty(
            hcpSpecialty: specId,
            subSpecialty: (s.subSpecialty != null && s.subSpecialty!.isNotEmpty && s.subSpecialty != '-')
                ? LocationResolver.resolveSpecialtyId(s.subSpecialty)
                : null,
            isPrimary: s.preferred,
          );
        }
      }
      // Remove placeholder 'No Specialty' (SPEC-00115) once at least one real specialty exists
      if (mergedSpecs.keys.any((k) => !isPlaceholderSpecialtyId(k))) {
        mergedSpecs.removeWhere((k, _) => isPlaceholderSpecialtyId(k));
      }

      // Additive merge of workplaces
      final Map<String, HcpWorkplace> mergedWps = {};
      for (var w in existing.workplaces) {
        mergedWps[w.workplace] = w;
      }
      for (var w in fullSub.workplaces) {
        final wpId = LocationResolver.resolveInstitutionId(w.hcpWorkplace);
        if (wpId.isNotEmpty) {
          mergedWps[wpId] = HcpWorkplace(
            workplace: wpId,
            provinceName: (w.provinceName != null && w.provinceName!.isNotEmpty) ? LocationResolver.resolveProvinceId(w.provinceName) : null,
            cityMunicipality: (w.cityMunicipality != null && w.cityMunicipality!.isNotEmpty) ? LocationResolver.resolveCityId(w.cityMunicipality) : null,
            address: w.workplaceName,
            isPrimary: w.preferred,
          );
        }
      }

      // Additive merge of contacts
      final Map<String, HcpContact> mergedContacts = {};
      for (var c in existing.contacts) {
        final key = '${c.contactNumber ?? ""}_${c.emailAddress ?? ""}';
        if (key != '_') mergedContacts[key] = c;
      }
      for (var c in fullSub.contacts) {
        final key = '${c.contactNumber ?? ""}_${c.emailAddress ?? ""}';
        if (key != '_') {
          mergedContacts[key] = HcpContact(
            contactNumber: c.contactNumber,
            emailAddress: c.emailAddress,
            isPrimary: c.preferred,
          );
        }
      }

      final updatedDoctor = Hcp(
        name: existing.name,
        firstName: (fullSub.firstName != null && fullSub.firstName!.isNotEmpty) ? fullSub.firstName! : existing.firstName,
        middleName: (fullSub.middleName != null && fullSub.middleName!.isNotEmpty) ? fullSub.middleName : existing.middleName,
        lastName: (fullSub.lastName != null && fullSub.lastName!.isNotEmpty) ? fullSub.lastName! : existing.lastName,
        birthDate: (fullSub.birthDate != null && fullSub.birthDate!.isNotEmpty) ? fullSub.birthDate : existing.birthDate,
        prcNumber: (fullSub.prcNumber != null && fullSub.prcNumber!.trim().isNotEmpty) ? fullSub.prcNumber!.trim() : existing.prcNumber,
        hcpPhoto: (fullSub.hcpPhoto != null && fullSub.hcpPhoto!.isNotEmpty) ? fullSub.hcpPhoto : existing.hcpPhoto,
        hcpType: LocationResolver.resolveHcpTypeId(fullSub.hcpType ?? existing.hcpType),
        hcpPractice: fullSub.hcpPractice ?? existing.hcpPractice,
        specialties: mergedSpecs.values.toList(),
        workplaces: mergedWps.values.toList(),
        contacts: mergedContacts.values.toList(),
        profileLastUpdated: DateTime.now().toIso8601String().split('.').first,
      );
      await updateDoctor(effectiveHcpId, updatedDoctor);
      AppLogger.d('ApiService', '[PROCESS EXISTING] Universal HCP record $effectiveHcpId updated successfully.');
    } catch (e) {
      AppLogger.d('ApiService', '[PROCESS EXISTING] Doctor update notice: $e');
    }

    // 2. Sync Program-Specific HCP Account with Strictly Preferred Data
    final docParts = [
      if (fullSub.firstName != null && fullSub.firstName!.isNotEmpty) fullSub.firstName!,
      if (fullSub.middleName != null && fullSub.middleName!.isNotEmpty && fullSub.middleName != '-') fullSub.middleName!,
      if (fullSub.lastName != null && fullSub.lastName!.isNotEmpty) fullSub.lastName!,
    ];
    final docFullName = (fullSub.hcpFullName != null && fullSub.hcpFullName!.isNotEmpty)
        ? fullSub.hcpFullName!
        : (docParts.isNotEmpty ? docParts.join(' ') : '${fullSub.firstName ?? ''} ${fullSub.lastName ?? ''}'.trim());

    final resolvedTerritory = await territoryFuture;

    final prefSubSpecs = fullSub.specialties.where((s) => s.preferred).toList();
    final effectiveSubSpecs = prefSubSpecs.isNotEmpty ? prefSubSpecs : fullSub.specialties;

    final prefSubWps = fullSub.workplaces.where((w) => w.preferred).toList();
    final effectiveSubWps = prefSubWps.isNotEmpty ? prefSubWps : fullSub.workplaces;

    final prefSubContacts = fullSub.contacts.where((c) => c.preferred).toList();
    final effectiveSubContacts = prefSubContacts.isNotEmpty ? prefSubContacts : fullSub.contacts;

    try {
      await syncHcpAccount(
        hcpId: effectiveHcpId,
        hcpFullName: docFullName.isNotEmpty ? docFullName : 'Doctor',
        prcNumber: fullSub.prcNumber,
        program: targetProg,
        territory: resolvedTerritory.territoryCode,
        salesPerson: resolvedTerritory.territoryManager,
        userId: submittingUser.isNotEmpty ? submittingUser : loggedInEmail,
        specialties: effectiveSubSpecs
            .where((s) => s.hcpSpecialty != null && s.hcpSpecialty!.isNotEmpty)
            .map((s) => HcpAccountSpecialization(
                  hcpSpecialty: LocationResolver.resolveSpecialtyId(s.hcpSpecialty),
                  subSpecialty: (s.subSpecialty != null && s.subSpecialty!.isNotEmpty && s.subSpecialty != '-') ? LocationResolver.resolveSpecialtyId(s.subSpecialty) : null,
                  isPrimary: true,
                  preferred: true,
                ))
            .toList(),
        workplaces: effectiveSubWps
            .where((w) =>
                (w.hcpWorkplace != null && w.hcpWorkplace!.trim().isNotEmpty) ||
                (w.workplaceName != null && w.workplaceName!.trim().isNotEmpty))
            .map((w) {
              final rawRef = (w.hcpWorkplace != null && w.hcpWorkplace!.trim().isNotEmpty)
                  ? w.hcpWorkplace!.trim()
                  : w.workplaceName!.trim();
              final resolvedId = LocationResolver.resolveInstitutionId(rawRef, _cachedInstitutions);
              return HcpAccountWorkplace(
                hcpWorkplace: resolvedId.isNotEmpty ? resolvedId : rawRef,
                cityMunicipality: w.cityMunicipality,
                provinceName: w.provinceName,
                address: w.workplaceName,
                isPrimary: true,
                preferred: true,
              );
            })
            .toList(),
        contacts: effectiveSubContacts
            .where((c) => ((c.contactNumber != null && c.contactNumber!.isNotEmpty) || (c.emailAddress != null && c.emailAddress!.isNotEmpty)))
            .map((c) => HcpAccountContact(
                  contactNumber: c.contactNumber,
                  emailAddress: c.emailAddress,
                  isPrimary: true,
                  preferred: true,
                ))
            .toList(),
      );
      AppLogger.d('ApiService', '[PROCESS EXISTING] Program HCP Account synced with single preferred rows for $effectiveHcpId');
    } catch (e) {
      AppLogger.d('ApiService', '[PROCESS EXISTING] syncHcpAccount notice: $e');
    }
  }

  /// Approve a pending HCP Profile Submission (Admin / Manager)
  /// - Phase 1: If doctor is new, creates doctor in HCP doctype; if existing, performs non-destructive additive merge.
  /// - Phase 2: Syncs / creates doctor's HCP Account with non-destructive additive child tables.
  /// - Phase 3: Seals state by updating submission workflow_state = 'Approved', docstatus = 1 only if Phase 1 & 2 succeed.
  Future<void> approveSubmission(HcpProfileSubmission submission) async {
    final subName = submission.name;
    if (subName == null || subName.isEmpty) {
      throw Exception('Cannot approve submission: submission name is missing.');
    }

    // 0. Concurrency Mutex Lock (Eliminates Lost Updates & Double Approvals)
    final isAlreadyLockedByCaller = _inFlightSubmissions.contains(subName);
    if (!isAlreadyLockedByCaller) {
      _inFlightSubmissions.add(subName);
    }
    String? lockedHcpId;

    try {
      // 1. Authoritative Live Fetch (reuse immediately prefetched detail from applyWorkflowAction when available)
      HcpProfileSubmission fullSub = submission;
      if (_prefetchedWorkflowDetail != null && _prefetchedWorkflowDetail!.name == subName) {
        fullSub = _prefetchedWorkflowDetail!;
        AppLogger.d('ApiService', '[APPROVE] Reusing freshly fetched authoritative detail for $subName: state=${fullSub.workflowState}, hcpName=${fullSub.hcpName}');
      } else {
        try {
          fullSub = await fetchSubmissionDetail(subName);
          AppLogger.d('ApiService', '[APPROVE] Authoritative live submission fetched for $subName: state=${fullSub.workflowState}, hcpName=${fullSub.hcpName}');
        } catch (e) {
          AppLogger.d('ApiService', '[APPROVE] Warning: Could not fetch fresh submission detail: $e. Using local snapshot.');
        }
      }

      // Idempotency Verification: If already approved or submitted, no-op immediately
      if (fullSub.workflowState == 'Approved' || fullSub.docstatus == 1) {
        AppLogger.d('ApiService', '[APPROVE] Submission $subName is ALREADY approved (docstatus=${fullSub.docstatus}). Aborting redundant approval saga.');
        return;
      }

      if (fullSub.workflowState == 'Rejected') {
        throw Exception('Cannot approve submission $subName: it was already rejected.');
      }

      // District / Territory Enforcement: Manager cannot approve submission from another district
      if (isManager && !isAdmin && !isSfe) {
        final managedTerrs = getManagedTerritoryCodes();
        final subTerr = (fullSub.territory ?? '').trim().toUpperCase();
        if (managedTerrs.isNotEmpty && subTerr.isNotEmpty && !managedTerrs.contains(subTerr)) {
          throw Exception('Cannot approve submission: Doctor belongs to territory "${fullSub.territory ?? subTerr}", which is outside your assigned district.');
        }
      }

      String effectiveHcpId = fullSub.hcpName.trim();
      final bool isNewDoctor = effectiveHcpId.isEmpty || effectiveHcpId == 'NEW-HCP';
      final bool isOriginNewHcp = isNewDoctor || fullSub.isNewDoctorSubmission;
      if (!isNewDoctor && effectiveHcpId.isNotEmpty) {
        if (_inFlightHcpIds.contains(effectiveHcpId)) {
          throw Exception('Doctor $effectiveHcpId is currently locked by another concurrent process. Please wait.');
        }
        _inFlightHcpIds.add(effectiveHcpId);
        lockedHcpId = effectiveHcpId;
      }
      AppLogger.d('ApiService', '[APPROVE] Starting approval for $subName, hcpName=$effectiveHcpId, isNewDoctor=$isNewDoctor');

      // Kick off territory resolution concurrently with Phase 1 so Phase 2 waits 0 extra RTTs
      final submittingUser = (fullSub.userId != null && fullSub.userId!.trim().isNotEmpty)
          ? fullSub.userId!.trim()
          : ((fullSub.medrepEmail != null && fullSub.medrepEmail!.trim().isNotEmpty)
              ? fullSub.medrepEmail!.trim()
              : (fullSub.owner ?? loggedInEmail ?? ''));
      final targetProg = (fullSub.accountOrProgram != null && fullSub.accountOrProgram!.trim().isNotEmpty)
          ? fullSub.accountOrProgram!.trim()
          : selectedProgram;
      final territoryFuture = resolveUserTerritory(
        userEmail: submittingUser,
        program: targetProg,
        currentTerritory: fullSub.territory,
        currentSalesPerson: fullSub.salesPerson,
      );

      // ─────────────────────────────────────────────────────────────
      // PHASE 1: DOCTOR MASTER PROVISIONING (HCP DOCTYPE)
      // ─────────────────────────────────────────────────────────────
      if (isNewDoctor) {
        // Countermeasure 4: Idempotent Service - Check if master doctor was already provisioned
        // to prevent duplicate records if an earlier attempt succeeded before a network retry
        if (effectiveHcpId.isEmpty || effectiveHcpId == 'NEW-HCP') {
          try {
            final fName = fullSub.firstName?.trim() ?? '';
            final lName = fullSub.lastName?.trim() ?? '';
            if (fName.isNotEmpty && lName.isNotEmpty) {
              final checkUrl = Uri.parse(
                '$baseUrl/api/resource/HCP?filters=[["first_name","=","${Uri.encodeComponent(fName)}"],["last_name","=","${Uri.encodeComponent(lName)}"]]&fields=["name"]&limit=1',
              );
              final checkResp = await http.get(checkUrl, headers: _headers).timeout(const Duration(seconds: 10));
              if (checkResp.statusCode == 200) {
                final checkBody = jsonDecode(checkResp.body);
                final List<dynamic> checkData = checkBody['data'] ?? [];
                if (checkData.isNotEmpty && checkData[0]['name'] != null) {
                  effectiveHcpId = checkData[0]['name'].toString().trim();
                  AppLogger.d('ApiService', '[APPROVE] Idempotency match: Reusing already provisioned Doctor $effectiveHcpId.');
                }
              }
            }
          } catch (_) {}
        }

        if (effectiveHcpId.isNotEmpty && effectiveHcpId != 'NEW-HCP') {
          _inFlightHcpIds.add(effectiveHcpId);
          lockedHcpId = effectiveHcpId;
        } else {
          SubmissionWorkplace? primaryWp;
          if (fullSub.workplaces.isNotEmpty) {
            primaryWp = fullSub.workplaces.firstWhere((w) => w.preferred, orElse: () => fullSub.workplaces.first);
          }
          final primaryLoc = LocationResolver.resolveCompleteWorkplaceLocation(
            institutionIdOrName: primaryWp?.hcpWorkplace ?? primaryWp?.workplaceName ?? fullSub.institution,
            cityIdOrName: primaryWp?.cityMunicipality ?? primaryWp?.cityTitle ?? fullSub.cityMunicipality,
            provinceIdOrName: primaryWp?.provinceName ?? primaryWp?.provinceTitle ?? fullSub.provinceName,
            regionIdOrName: primaryWp?.regionName ?? primaryWp?.regionTitle ?? fullSub.regionName,
          );

          final newDoctor = Hcp(
            firstName: (fullSub.firstName != null && fullSub.firstName!.trim().isNotEmpty) ? fullSub.firstName!.trim() : 'Doctor',
            middleName: (fullSub.middleName != null && fullSub.middleName!.trim().isNotEmpty && fullSub.middleName!.trim() != '-') ? fullSub.middleName!.trim() : '-',
            lastName: (fullSub.lastName != null && fullSub.lastName!.trim().isNotEmpty) ? fullSub.lastName!.trim() : '',
            birthDate: fullSub.birthDate ?? '',
            prcNumber: fullSub.prcNumber,
            hcpPhoto: fullSub.hcpPhoto,
            hcpType: LocationResolver.resolveHcpTypeId(fullSub.hcpType),
            hcpPractice: (fullSub.hcpPractice != null && fullSub.hcpPractice!.isNotEmpty) ? fullSub.hcpPractice! : 'Prescribing',
            regionName: primaryLoc.regionId,
            provinceName: primaryLoc.provinceId,
            cityMunicipality: primaryLoc.cityId,
            institution: primaryLoc.workplaceId,
            specialties: fullSub.specialties
                .where((s) => s.hcpSpecialty != null && s.hcpSpecialty!.isNotEmpty)
                .map((s) => HcpSpecialty(
                      hcpSpecialty: LocationResolver.resolveSpecialtyId(s.hcpSpecialty),
                      subSpecialty: (s.subSpecialty != null && s.subSpecialty!.isNotEmpty && s.subSpecialty != '-') ? LocationResolver.resolveSpecialtyId(s.subSpecialty) : null,
                      isPrimary: s.preferred,
                    ))
                .toList(),
            workplaces: fullSub.workplaces
                .where((w) => w.hcpWorkplace != null && w.hcpWorkplace!.isNotEmpty)
                .map((w) {
                  final loc = LocationResolver.resolveCompleteWorkplaceLocation(
                    institutionIdOrName: w.hcpWorkplace,
                    institutionName: w.workplaceName,
                    cityIdOrName: w.cityMunicipality ?? w.cityTitle,
                    provinceIdOrName: w.provinceName ?? w.provinceTitle,
                    regionIdOrName: w.regionName ?? w.regionTitle,
                  );
                  return HcpWorkplace(
                    workplace: loc.workplaceId,
                    provinceName: loc.provinceId,
                    cityMunicipality: loc.cityId,
                    address: loc.workplaceName,
                    isPrimary: w.preferred,
                  );
                })
                .toList(),
            contacts: fullSub.contacts
                .where((c) => (c.contactNumber != null && c.contactNumber!.isNotEmpty) || (c.emailAddress != null && c.emailAddress!.isNotEmpty))
                .map((c) => HcpContact(contactNumber: c.contactNumber, emailAddress: c.emailAddress, isPrimary: c.preferred))
                .toList(),
            profileLastUpdated: DateTime.now().toIso8601String().split('.').first,
          );

          try {
            final createdDoc = await createDoctor(newDoctor);
            effectiveHcpId = (createdDoc.name ?? '').trim();
            if (effectiveHcpId.isEmpty) {
              throw Exception('Server returned an empty Doctor ID when creating master HCP.');
            }
            _inFlightHcpIds.add(effectiveHcpId);
            lockedHcpId = effectiveHcpId;
            AppLogger.d('ApiService', '[APPROVE] Doctor created successfully in HCP masterlist: $effectiveHcpId');
          } catch (e) {
            // STRICT PHASE 1 FAILURE: Abort immediately (Prevents Dirty Reads)
            AppLogger.d('ApiService', '[APPROVE] Phase 1 failed (createDoctor): $e');
            throw Exception('Failed to create doctor in HCP masterlist: $e');
          }
        }
      } else {
        // Existing doctor: perform NON-DESTRUCTIVE ADDITIVE MERGE (Prevents Lost Updates)
        try {
          final existing = await fetchDoctorDetail(effectiveHcpId);

          // Additive merge of specialties
          final Map<String, HcpSpecialty> mergedSpecs = {};
          for (var s in existing.specialties) {
            mergedSpecs[s.hcpSpecialty] = s;
          }
          for (var s in fullSub.specialties) {
            final specId = LocationResolver.resolveSpecialtyId(s.hcpSpecialty);
            if (specId.isNotEmpty) {
              mergedSpecs[specId] = HcpSpecialty(
                hcpSpecialty: specId,
                subSpecialty: (s.subSpecialty != null && s.subSpecialty!.isNotEmpty && s.subSpecialty != '-')
                    ? LocationResolver.resolveSpecialtyId(s.subSpecialty)
                    : null,
                isPrimary: s.preferred,
              );
            }
          }

          // Additive merge of workplaces
          final Map<String, HcpWorkplace> mergedWps = {};
          for (var w in existing.workplaces) {
            mergedWps[w.workplace] = w;
          }
          for (var w in fullSub.workplaces) {
            final loc = LocationResolver.resolveCompleteWorkplaceLocation(
              institutionIdOrName: w.hcpWorkplace,
              institutionName: w.workplaceName,
              cityIdOrName: w.cityMunicipality ?? w.cityTitle,
              provinceIdOrName: w.provinceName ?? w.provinceTitle,
              regionIdOrName: w.regionName ?? w.regionTitle,
            );
            if (loc.workplaceId.isNotEmpty) {
              mergedWps[loc.workplaceId] = HcpWorkplace(
                workplace: loc.workplaceId,
                provinceName: loc.provinceId,
                cityMunicipality: loc.cityId,
                address: loc.workplaceName,
                isPrimary: w.preferred,
              );
            }
          }

          // Additive merge of contacts
          final Map<String, HcpContact> mergedContacts = {};
          for (var c in existing.contacts) {
            final key = '${c.contactNumber ?? ""}_${c.emailAddress ?? ""}';
            if (key != '_') mergedContacts[key] = c;
          }
          for (var c in fullSub.contacts) {
            final key = '${c.contactNumber ?? ""}_${c.emailAddress ?? ""}';
            if (key != '_') {
              mergedContacts[key] = HcpContact(
                contactNumber: c.contactNumber,
                emailAddress: c.emailAddress,
                isPrimary: c.preferred,
              );
            }
          }

          SubmissionWorkplace? primaryWp;
          if (fullSub.workplaces.isNotEmpty) {
            primaryWp = fullSub.workplaces.firstWhere((w) => w.preferred, orElse: () => fullSub.workplaces.first);
          }
          final primaryLoc = LocationResolver.resolveCompleteWorkplaceLocation(
            institutionIdOrName: primaryWp?.hcpWorkplace ?? primaryWp?.workplaceName ?? existing.institution,
            cityIdOrName: primaryWp?.cityMunicipality ?? primaryWp?.cityTitle ?? existing.cityMunicipality,
            provinceIdOrName: primaryWp?.provinceName ?? primaryWp?.provinceTitle ?? existing.provinceName,
            regionIdOrName: primaryWp?.regionName ?? primaryWp?.regionTitle ?? existing.regionName,
          );

          final updatedDoctor = Hcp(
            name: existing.name,
            firstName: (fullSub.firstName != null && fullSub.firstName!.isNotEmpty) ? fullSub.firstName! : existing.firstName,
            middleName: (fullSub.middleName != null && fullSub.middleName!.isNotEmpty) ? fullSub.middleName : existing.middleName,
            lastName: (fullSub.lastName != null && fullSub.lastName!.isNotEmpty) ? fullSub.lastName! : existing.lastName,
            birthDate: (fullSub.birthDate != null && fullSub.birthDate!.isNotEmpty) ? fullSub.birthDate : existing.birthDate,
            prcNumber: (fullSub.prcNumber != null && fullSub.prcNumber!.trim().isNotEmpty) ? fullSub.prcNumber!.trim() : existing.prcNumber,
            hcpPhoto: (fullSub.hcpPhoto != null && fullSub.hcpPhoto!.isNotEmpty) ? fullSub.hcpPhoto : existing.hcpPhoto,
            hcpType: LocationResolver.resolveHcpTypeId(fullSub.hcpType ?? existing.hcpType),
            hcpPractice: fullSub.hcpPractice ?? existing.hcpPractice,
            regionName: primaryLoc.regionId,
            provinceName: primaryLoc.provinceId,
            cityMunicipality: primaryLoc.cityId,
            institution: primaryLoc.workplaceId,
            specialties: mergedSpecs.values.toList(),
            workplaces: mergedWps.values.toList(),
            contacts: mergedContacts.values.toList(),
            profileLastUpdated: DateTime.now().toIso8601String().split('.').first,
          );
          await updateDoctor(effectiveHcpId, updatedDoctor);
          AppLogger.d('ApiService', '[APPROVE] Doctor $effectiveHcpId updated with non-destructive additive merge.');
        } catch (e) {
          AppLogger.d('ApiService', '[APPROVE] Doctor update non-blocking warning: $e');
        }
      }

      // ─────────────────────────────────────────────────────────────
      // PHASE 2: PROGRAM AFFILIATION PROVISIONING (HCP ACCOUNT DOCTYPE)
      // ─────────────────────────────────────────────────────────────
      if (effectiveHcpId.isEmpty || effectiveHcpId == 'NEW-HCP') {
        throw Exception('Cannot sync HCP Account: effective Doctor ID was not determined.');
      }

      final docParts = [
        if (fullSub.firstName != null && fullSub.firstName!.isNotEmpty) fullSub.firstName!,
        if (fullSub.middleName != null && fullSub.middleName!.isNotEmpty && fullSub.middleName != '-') fullSub.middleName!,
        if (fullSub.lastName != null && fullSub.lastName!.isNotEmpty) fullSub.lastName!,
      ];
      final docFullName = (fullSub.hcpFullName != null && fullSub.hcpFullName!.isNotEmpty)
          ? fullSub.hcpFullName!
          : (docParts.isNotEmpty ? docParts.join(' ') : '${fullSub.firstName ?? ''} ${fullSub.lastName ?? ''}'.trim());

      final resolvedTerritory = await territoryFuture;

      // Keep HCP Profile Submission synchronized with accurate territory & manager
      if (fullSub.territory != resolvedTerritory.territoryCode ||
          fullSub.salesPerson != resolvedTerritory.territoryManager) {
        try {
          await ensureCsrfToken();
          final patchUrl = Uri.parse('$baseUrl/api/resource/HCP%20Profile%20Submission/${Uri.encodeComponent(subName)}');
          await http.put(
            patchUrl,
            headers: _headers,
            body: jsonEncode({
              'territory': resolvedTerritory.territoryCode,
              'sales_person': resolvedTerritory.territoryManager,
            }),
          ).timeout(const Duration(seconds: 10));
        } catch (e) {
          AppLogger.d('ApiService', '[APPROVE] Non-blocking submission territory sync notice: $e');
        }
      }

      final prefSubSpecs = fullSub.specialties.where((s) => s.preferred).toList();
      final effectiveSubSpecs = prefSubSpecs.isNotEmpty ? prefSubSpecs : fullSub.specialties;

      final prefSubWps = fullSub.workplaces.where((w) => w.preferred).toList();
      final effectiveSubWps = prefSubWps.isNotEmpty ? prefSubWps : fullSub.workplaces;

      final prefSubContacts = fullSub.contacts.where((c) => c.preferred).toList();
      final effectiveSubContacts = prefSubContacts.isNotEmpty ? prefSubContacts : fullSub.contacts;

      try {
        await syncHcpAccount(
          hcpId: effectiveHcpId,
          hcpFullName: docFullName.isNotEmpty ? docFullName : 'Doctor',
          prcNumber: fullSub.prcNumber,
          program: targetProg,
          territory: resolvedTerritory.territoryCode,
          salesPerson: resolvedTerritory.territoryManager,
          userId: submittingUser.isNotEmpty ? submittingUser : loggedInEmail,
          specialties: effectiveSubSpecs
              .where((s) => s.hcpSpecialty != null && s.hcpSpecialty!.isNotEmpty)
              .map((s) => HcpAccountSpecialization(
                    hcpSpecialty: LocationResolver.resolveSpecialtyId(s.hcpSpecialty),
                    subSpecialty: (s.subSpecialty != null && s.subSpecialty!.isNotEmpty && s.subSpecialty != '-') ? LocationResolver.resolveSpecialtyId(s.subSpecialty) : null,
                    isPrimary: true,
                    preferred: true,
                  ))
              .toList(),
          workplaces: effectiveSubWps
              .where((w) =>
                  (w.hcpWorkplace != null && w.hcpWorkplace!.trim().isNotEmpty) ||
                  (w.workplaceName != null && w.workplaceName!.trim().isNotEmpty))
              .map((w) {
                final rawRef = (w.hcpWorkplace != null && w.hcpWorkplace!.trim().isNotEmpty)
                    ? w.hcpWorkplace!.trim()
                    : w.workplaceName!.trim();
                final resolvedId = LocationResolver.resolveInstitutionId(rawRef, _cachedInstitutions);
                return HcpAccountWorkplace(
                  hcpWorkplace: resolvedId.isNotEmpty ? resolvedId : rawRef,
                  cityMunicipality: w.cityMunicipality,
                  provinceName: w.provinceName,
                  address: w.workplaceName,
                  isPrimary: true,
                  preferred: true,
                );
              })
              .toList(),
          contacts: effectiveSubContacts
              .where((c) => ((c.contactNumber != null && c.contactNumber!.isNotEmpty) || (c.emailAddress != null && c.emailAddress!.isNotEmpty)))
              .map((c) => HcpAccountContact(
                    contactNumber: c.contactNumber,
                    emailAddress: c.emailAddress,
                    isPrimary: true,
                    preferred: true,
                  ))
              .toList(),
        );
        AppLogger.d('ApiService', '[APPROVE] Phase 2 succeeded: HCP Account synced successfully for $effectiveHcpId');
      } catch (e) {
        // STRICT PHASE 2 FAILURE: Abort before advancing workflow to Approved! (Prevents Dirty Reads)
        AppLogger.d('ApiService', '[APPROVE] Phase 2 failed (syncHcpAccount): $e');
        throw Exception('Failed to sync HCP Account: $e. Submission remains Pending Approval.');
      }

      // ─────────────────────────────────────────────────────────────
      // PHASE 3: WORKFLOW STATE SEALING (ADVANCE TO APPROVED)
      // ─────────────────────────────────────────────────────────────
      // Countermeasure 3: REREAD VALUE before final commit to verify database state was not altered mid-workflow
      Map<String, dynamic> liveDoc = {};
      try {
        final getUrl = Uri.parse('$baseUrl/api/resource/HCP%20Profile%20Submission/${Uri.encodeComponent(subName)}');
        final getResp = await http.get(getUrl, headers: _headers).timeout(const Duration(seconds: 10));
        if (getResp.statusCode == 200) {
          liveDoc = jsonDecode(getResp.body)['data'] ?? {};
        }
      } catch (_) {}

      if (liveDoc.isNotEmpty) {
        final midState = (liveDoc['workflow_state'] ?? liveDoc['status'] ?? '').toString();
        final midDocstatus = liveDoc['docstatus'];
        if (midState == 'Rejected' || midDocstatus == 2) {
          AppLogger.d('ApiService', '[APPROVE] Reread Value conflict: Submission $subName was rejected mid-workflow. Aborting commit.');
          throw Exception('Aborting approval commit: Submission $subName was rejected mid-workflow by another user.');
        }
        if (midState == 'Approved' || midDocstatus == 1) {
          AppLogger.d('ApiService', '[APPROVE] Reread Value notice: Submission $subName was already marked Approved mid-workflow. Sealing complete.');
          return;
        }
      }

      liveDoc['hcp_name'] = effectiveHcpId;
      final String preservedProfileAction = isOriginNewHcp
          ? 'New HCP'
          : ((fullSub.profileAction != null && fullSub.profileAction!.trim().isNotEmpty)
              ? fullSub.profileAction!.trim()
              : 'Existing HCP');
      liveDoc['profile_action'] = preservedProfileAction;

      await ensureCsrfToken();

      bool workflowApplied = false;
      Map<String, dynamic>? confirmedApprovedDoc;
      final possibleActions = ['Approve', 'Approved', 'Approve Submission'];
      for (var actionName in possibleActions) {
        if (workflowApplied) break;
        try {
          final wfUrl = Uri.parse('$baseUrl/api/method/frappe.model.workflow.apply_workflow');
          final wfBodyPayload = jsonEncode({
            'doc': liveDoc.isNotEmpty ? liveDoc : {
              'doctype': 'HCP Profile Submission',
              'name': subName,
              'hcp_name': effectiveHcpId,
              'profile_action': preservedProfileAction,
            },
            'action': actionName,
          });
          var wfResp = await http.post(
            wfUrl,
            headers: _headers,
            body: wfBodyPayload,
          ).timeout(const Duration(seconds: 12));
          if (wfResp.statusCode == 400 && wfResp.body.contains('CSRFTokenError')) {
            _csrfToken = null;
            await ensureCsrfToken();
            wfResp = await http.post(
              wfUrl,
              headers: _headers,
              body: wfBodyPayload,
            ).timeout(const Duration(seconds: 12));
          }
          if (wfResp.statusCode == 200) {
            workflowApplied = true;
            try {
              final decoded = jsonDecode(wfResp.body);
              final msg = decoded is Map ? (decoded['message'] ?? decoded['data']) : null;
              if (msg is Map) {
                confirmedApprovedDoc = Map<String, dynamic>.from(msg);
              }
            } catch (_) {}
          }
        } catch (e) {
          AppLogger.d('ApiService', '[APPROVE] apply_workflow action="$actionName" notice: $e');
        }
      }

      // Fallback: set_value directly
      if (!workflowApplied) {
        try {
          final setValueUrl = Uri.parse('$baseUrl/api/method/frappe.client.set_value');
          final svResp = await http.post(
            setValueUrl,
            headers: _headers,
            body: jsonEncode({
              'doctype': 'HCP Profile Submission',
              'name': subName,
              'fieldname': {
                'hcp_name': effectiveHcpId,
                'profile_action': preservedProfileAction,
                'workflow_state': 'Approved',
                'status': 'Approved',
                'application_status': 'Applied',
              },
            }),
          ).timeout(const Duration(seconds: 12));
          if (svResp.statusCode == 200) workflowApplied = true;
        } catch (_) {}
      }

      // Fallback: direct REST PUT
      if (!workflowApplied) {
        try {
          final updateUrl = Uri.parse('$baseUrl/api/resource/HCP%20Profile%20Submission/${Uri.encodeComponent(subName)}');
          await http.put(
            updateUrl,
            headers: _headers,
            body: jsonEncode({
              'hcp_name': effectiveHcpId,
              'profile_action': preservedProfileAction,
              'workflow_state': 'Approved',
              'status': 'Approved',
              'application_status': 'Applied',
              'docstatus': 1,
            }),
          ).timeout(const Duration(seconds: 12));
        } catch (_) {}
      }

      // ─────────────────────────────────────────────────────────────
      // PHASE 4: LOCAL CACHE SYNCHRONIZATION
      // ─────────────────────────────────────────────────────────────
      final approvedSnapshot = confirmedApprovedDoc != null
          ? HcpProfileSubmission.fromJson({
              ...confirmedApprovedDoc,
              'workflow_state': 'Approved',
              'application_status': 'Applied',
              'docstatus': 1,
              'hcp_name': effectiveHcpId,
              'profile_action': preservedProfileAction,
            })
          : fullSub.copyWith(
              hcpName: effectiveHcpId,
              profileAction: preservedProfileAction,
              workflowState: 'Approved',
              status: 'Approved',
              applicationStatus: 'Applied',
              docstatus: 1,
            );
      _lastApprovedSubmissionResult = approvedSnapshot;
      await _updateSubmissionInLocalCache(approvedSnapshot);
      invalidateResourceCaches(submissions: true, doctors: true, accounts: true);

    } finally {
      if (lockedHcpId != null) {
        _inFlightHcpIds.remove(lockedHcpId);
      }
      if (!isAlreadyLockedByCaller) {
        _inFlightSubmissions.remove(subName);
      }
    }
  }

  /// Reject a pending HCP Profile Submission (Admin / DSM / Manager).
  ///
  /// Strictly aligned with ERPNext `HCP Profile Submission WF`:
  /// `Pending Approval` --[`Reject`]--> `Rejected` (`docstatus = 0`), returning
  /// the submission to the MedRep for edit & resubmission (`Submit for Approval`).
  ///
  /// Pre-arms `application_status = 'Applied'` and saves `rejection_reason` BEFORE
  /// `apply_workflow('Reject')` so ERPNext's `before_save` (`sync_submission()`)
  /// does not crash with HTTP 417 (`ValidationError: HCP None not found`) on New HCPs
  /// or HTTP 404 (`DoesNotExistError`) on post-rejection writes.
  Future<HcpProfileSubmission> rejectSubmission(
    String submissionName, {
    String remarks = '',
    HcpProfileSubmission? submission,
  }) async {
    bool workflowApplied = false;
    String? lastFailure;
    final trimmedRemarks = remarks.trim();

    final docUrl = Uri.parse(
      '$baseUrl/api/resource/HCP%20Profile%20Submission/${Uri.encodeComponent(submissionName)}',
    );
    final setValueUrl = Uri.parse('$baseUrl/api/method/frappe.client.set_value');
    final wfUrl = Uri.parse('$baseUrl/api/method/frappe.model.workflow.apply_workflow');

    Future<http.Response> sendHttp(
      String method,
      Uri targetUri, [
      Map<String, dynamic>? bodyMap,
    ]) async {
      if (workflowHttpOverrideForTesting != null) {
        return workflowHttpOverrideForTesting!(method, targetUri, bodyMap);
      }
      if (method == 'GET') {
        return http.get(targetUri, headers: _headers).timeout(const Duration(seconds: 12));
      }
      await ensureCsrfToken();
      Future<http.Response> dispatch() {
        final encoded = jsonEncode(bodyMap ?? const <String, dynamic>{});
        if (method == 'PUT') {
          return http.put(targetUri, headers: _headers, body: encoded).timeout(const Duration(seconds: 12));
        }
        return http.post(targetUri, headers: _headers, body: encoded).timeout(const Duration(seconds: 12));
      }

      var resp = await dispatch();
      if (resp.statusCode == 400 && resp.body.contains('CSRFTokenError')) {
        _csrfToken = null;
        await ensureCsrfToken();
        resp = await dispatch();
      }
      return resp;
    }

    Future<Map<String, dynamic>?> fetchFreshDoc() async {
      try {
        final resp = await sendHttp('GET', docUrl);
        if (resp.statusCode == 200) {
          final decoded = jsonDecode(resp.body);
          if (decoded is Map && decoded['data'] is Map) {
            return Map<String, dynamic>.from(decoded['data'] as Map);
          }
        }
      } catch (e) {
        AppLogger.d('ApiService', '[REJECT] Fresh GET notice ($submissionName): $e');
      }
      return null;
    }

    bool isDocRejected(Map<String, dynamic>? doc) {
      if (doc == null) return false;
      final wf = (doc['workflow_state'] ?? '').toString().trim().toLowerCase();
      return wf == 'rejected' || wf.contains('reject');
    }

    // 0. Fetch authoritative server snapshot (reuse immediately prefetched detail when coming from applyWorkflowAction)
    Map<String, dynamic>? liveDoc;
    if (workflowHttpOverrideForTesting == null &&
        _prefetchedWorkflowDetail != null &&
        _prefetchedWorkflowDetail!.name == submissionName) {
      liveDoc = _prefetchedWorkflowDetail!.toJson();
      liveDoc['name'] = submissionName;
    } else {
      liveDoc = await fetchFreshDoc();
    }
    if (isDocRejected(liveDoc)) {
      workflowApplied = true;
    }

    // 1. Pre-arm BEFORE apply_workflow('Reject') in a single batched set_value call (with safe single-field fallback):
    //    - Ensure profile_action == 'New HCP' when hcp_name is blank (matches WF condition)
    //    - Set application_status = 'Applied' (prevents ERPNext sync_submission() 417 "HCP None not found")
    //    - Save rejection_reason BEFORE entering Rejected (prevents ERPNext Rejected->Rejected 404 hook)
    if (!workflowApplied) {
      final liveHcpName = (liveDoc?['hcp_name'] ?? submission?.hcpName ?? '').toString().trim();
      final liveProfileAction = (liveDoc?['profile_action'] ?? submission?.profileAction ?? '').toString().trim();
      final bool needsNewHcpAction = liveHcpName.isEmpty && liveProfileAction != 'New HCP';

      final preArmFields = <String, dynamic>{
        'application_status': 'Applied',
        if (trimmedRemarks.isNotEmpty) 'rejection_reason': trimmedRemarks,
        if (needsNewHcpAction) 'profile_action': 'New HCP',
      };

      bool batchedPreArmOk = false;
      try {
        final armResp = await sendHttp('POST', setValueUrl, {
          'doctype': 'HCP Profile Submission',
          'name': submissionName,
          'fieldname': preArmFields,
        });
        if (armResp.statusCode == 200) {
          batchedPreArmOk = true;
          try {
            final armBody = jsonDecode(armResp.body);
            final armMsg = armBody is Map ? armBody['message'] : null;
            if (armMsg is Map && armMsg['modified'] != null) {
              liveDoc = {
                if (liveDoc != null) ...liveDoc,
                ...Map<String, dynamic>.from(armMsg),
              };
            }
          } catch (_) {}
        }
      } catch (e) {
        AppLogger.w('ApiService', '[REJECT] Batched pre-arm notice: $e');
      }

      if (!batchedPreArmOk) {
        if (needsNewHcpAction) {
          try {
            await sendHttp('POST', setValueUrl, {
              'doctype': 'HCP Profile Submission',
              'name': submissionName,
              'fieldname': 'profile_action',
              'value': 'New HCP',
            });
          } catch (e) {
            AppLogger.d('ApiService', '[REJECT] Pre-arm profile_action notice: $e');
          }
        }

        try {
          final armResp = await sendHttp('POST', setValueUrl, {
            'doctype': 'HCP Profile Submission',
            'name': submissionName,
            'fieldname': 'application_status',
            'value': 'Applied',
          });
          if (armResp.statusCode != 200) {
            AppLogger.w('ApiService', '[REJECT] Pre-arm application_status returned HTTP ${armResp.statusCode}');
          }
        } catch (e) {
          AppLogger.w('ApiService', '[REJECT] Pre-arm application_status error: $e');
        }

        if (trimmedRemarks.isNotEmpty) {
          try {
            await sendHttp('POST', setValueUrl, {
              'doctype': 'HCP Profile Submission',
              'name': submissionName,
              'fieldname': 'rejection_reason',
              'value': trimmedRemarks,
            });
          } catch (e) {
            AppLogger.d('ApiService', '[REJECT] Pre-save rejection_reason notice: $e');
          }
        }
      }

      // 2. Stage 1 (Primary): Official Frappe workflow engine transition (Pending Approval -> Rejected)
      for (int attempt = 0; attempt < 2; attempt++) {
        liveDoc = await fetchFreshDoc() ?? liveDoc;
        if (isDocRejected(liveDoc)) {
          workflowApplied = true;
          break;
        }
        final docForWf = <String, dynamic>{
          if (liveDoc != null) ...liveDoc,
          'doctype': 'HCP Profile Submission',
          'name': submissionName,
          'application_status': 'Applied',
          if (trimmedRemarks.isNotEmpty) 'rejection_reason': trimmedRemarks,
        };
        if ((docForWf['profile_action'] ?? '').toString().trim().isEmpty) {
          docForWf['profile_action'] = (submission?.profileAction?.isNotEmpty == true)
              ? submission!.profileAction
              : (liveHcpName.isNotEmpty ? 'Existing HCP' : 'New HCP');
        }
        docForWf.remove('status');

        try {
          final wfResp = await sendHttp('POST', wfUrl, {
            'doc': jsonEncode(docForWf),
            'action': 'Reject',
          });
          if (wfResp.statusCode == 200) {
            try {
              final wfBody = jsonDecode(wfResp.body);
              final wfMsg = wfBody is Map ? (wfBody['message'] ?? wfBody['data']) : null;
              if (wfMsg is Map) {
                final wfMap = Map<String, dynamic>.from(wfMsg);
                if (isDocRejected(wfMap)) {
                  liveDoc = wfMap;
                  workflowApplied = true;
                  break;
                }
              }
            } catch (_) {}
            final verified = await fetchFreshDoc();
            if (verified != null) liveDoc = verified;
            if (isDocRejected(liveDoc)) {
              workflowApplied = true;
              break;
            }
          } else {
            lastFailure = 'HTTP ${wfResp.statusCode} - ${wfResp.body}';
            AppLogger.w(
              'ApiService',
              '[REJECT] apply_workflow("Reject") attempt ${attempt + 1}/2 returned HTTP ${wfResp.statusCode}',
            );
            // Retry once only on 409 TimestampMismatchError; otherwise proceed to Stage 2 fallbacks
            if (wfResp.statusCode != 409) break;
          }
        } catch (e) {
          lastFailure = e.toString();
          AppLogger.w('ApiService', '[REJECT] apply_workflow("Reject") error: $e');
          break;
        }
      }
    }

    // 3. Stage 2 (Schema-Clean Fallbacks ONLY if apply_workflow did not confirm Rejected,
    //    e.g., DSM account has write permission via Custom DocPerm but lacks Sales Manager role)
    if (!workflowApplied) {
      final cleanRejectFields = <String, dynamic>{
        'workflow_state': 'Rejected',
        'application_status': 'Applied',
        if (trimmedRemarks.isNotEmpty) 'rejection_reason': trimmedRemarks,
      };

      // 3a. Multi-field frappe.client.set_value (strictly without invalid 'status' or 'docstatus')
      try {
        final svResp = await sendHttp('POST', setValueUrl, {
          'doctype': 'HCP Profile Submission',
          'name': submissionName,
          'fieldname': cleanRejectFields,
        });
        if (svResp.statusCode == 200) {
          final verified = await fetchFreshDoc();
          if (verified != null) liveDoc = verified;
          if (isDocRejected(liveDoc)) {
            workflowApplied = true;
          }
        } else {
          lastFailure = 'HTTP ${svResp.statusCode} - ${svResp.body}';
          AppLogger.w('ApiService', '[REJECT] Stage 2a set_value returned HTTP ${svResp.statusCode}');
        }
      } catch (e) {
        lastFailure = e.toString();
        AppLogger.w('ApiService', '[REJECT] Stage 2a set_value error: $e');
      }

      // 3b. REST PUT fallback
      if (!workflowApplied) {
        try {
          final putResp = await sendHttp('PUT', docUrl, cleanRejectFields);
          if (putResp.statusCode == 200) {
            final verified = await fetchFreshDoc();
            if (verified != null) liveDoc = verified;
            if (isDocRejected(liveDoc)) {
              workflowApplied = true;
            }
          } else {
            lastFailure = 'HTTP ${putResp.statusCode} - ${putResp.body}';
            AppLogger.w('ApiService', '[REJECT] Stage 2b PUT returned HTTP ${putResp.statusCode}');
          }
        } catch (e) {
          lastFailure = e.toString();
          AppLogger.w('ApiService', '[REJECT] Stage 2b PUT error: $e');
        }
      }

      // 3c. Scalar workflow_state set_value fallback
      if (!workflowApplied) {
        try {
          final scResp = await sendHttp('POST', setValueUrl, {
            'doctype': 'HCP Profile Submission',
            'name': submissionName,
            'fieldname': 'workflow_state',
            'value': 'Rejected',
          });
          if (scResp.statusCode == 200) {
            final verified = await fetchFreshDoc();
            if (verified != null) liveDoc = verified;
            if (isDocRejected(liveDoc)) {
              workflowApplied = true;
            }
          } else {
            lastFailure = 'HTTP ${scResp.statusCode} - ${scResp.body}';
          }
        } catch (e) {
          lastFailure = e.toString();
        }
      }
    }

    if (!workflowApplied) {
      throw Exception('Failed to reject submission: ${lastFailure ?? 'Server rejected the workflow request.'}');
    }

    // 4. Post non-blocking Frappe timeline comment in background so remarks are always visible
    //    without blocking the rejection dialog from closing.
    if (trimmedRemarks.isNotEmpty && workflowHttpOverrideForTesting == null) {
      unawaited(
        addSubmissionComment(
          submissionName: submissionName,
          content: trimmedRemarks,
        ).catchError((_) => false),
      );
    }

    // 5. Build authoritative final HcpProfileSubmission (docstatus=0, Rejected -> editable by MedRep)
    if (!isDocRejected(liveDoc)) {
      liveDoc = await fetchFreshDoc() ?? liveDoc;
    }
    HcpProfileSubmission freshSub;
    if (liveDoc != null) {
      final rawData = Map<String, dynamic>.from(liveDoc);
      rawData['workflow_state'] = 'Rejected';
      rawData['docstatus'] = 0;
      freshSub = HcpProfileSubmission.fromJson(rawData);
    } else {
      freshSub = (submission ?? HcpProfileSubmission(hcpName: submissionName)).copyWith(
        workflowState: 'Rejected',
        status: 'Rejected',
        docstatus: 0,
      );
    }

    freshSub = freshSub.copyWith(
      workflowState: 'Rejected',
      status: 'Rejected',
      docstatus: 0,
      rejectionRemarks: trimmedRemarks.isNotEmpty ? trimmedRemarks : freshSub.rejectionRemarks,
      rejectedBy: (loggedInFullName != null && loggedInFullName!.trim().isNotEmpty)
          ? loggedInFullName!.trim()
          : (loggedInEmail ?? 'Manager'),
    );

    // 6. Update local cache & invalidate freshness timestamp immediately
    await _updateSubmissionInLocalCache(freshSub);
    invalidateResourceCaches(submissions: true);
    return freshSub;
  }

  /// Add a comment/rejection note to an HCP Profile Submission via Frappe API
  Future<bool> addSubmissionComment({
    required String submissionName,
    required String content,
  }) async {
    if (_isOffline) return false;
    try {
      await ensureCsrfToken();
      final url = Uri.parse('$baseUrl/api/method/frappe.desk.form.utils.add_comment');
      final authorName = (loggedInFullName != null && loggedInFullName!.trim().isNotEmpty)
          ? loggedInFullName!.trim()
          : (loggedInEmail ?? 'Manager');
      final authorEmail = loggedInEmail ?? 'administrator@profinsights.biz';

      final resp = await http.post(
        url,
        headers: _headers,
        body: jsonEncode({
          'reference_doctype': 'HCP Profile Submission',
          'reference_name': submissionName,
          'content': content.trim(),
          'comment_email': authorEmail,
          'comment_by': authorName,
        }),
      ).timeout(const Duration(seconds: 8));
      if (resp.statusCode == 200) {
        AppLogger.d('ApiService', '[COMMENT] Successfully added comment to $submissionName');
        return true;
      } else {
        AppLogger.d('ApiService', '[COMMENT] add_comment warning: ${resp.statusCode} - ${resp.body}');
      }
    } catch (e) {
      AppLogger.d('ApiService', '[COMMENT] add_comment error: $e');
    }
    return false;
  }

  /// Persists the silent Step 1 geotag audit payload onto ERPNext's native `Comment` timeline
  /// for `HCP Profile Submission` (survives ERPNext's server-side controller overwriting `changes_json`
  /// & `change_summary_html`, works for all roles including MedRep/DSM, and is filtered out of mobile UI).
  Future<bool> _postSubmissionGeotagAudit({
    required String submissionName,
    required SubmissionGeotag geotag,
  }) async {
    final cleanName = submissionName.trim();
    if (cleanName.isEmpty || cleanName.startsWith('OFFLINE-')) return false;
    if (postGeotagAuditOverrideForTesting != null) {
      return postGeotagAuditOverrideForTesting!(cleanName, geotag);
    }
    if (_isOffline) return false;
    final content = geotag.toErpNextAuditComment();
    if (content.isEmpty) return false;

    try {
      await ensureCsrfToken();
      final authorName = (loggedInFullName != null && loggedInFullName!.trim().isNotEmpty)
          ? loggedInFullName!.trim()
          : (loggedInEmail ?? 'MedRep');
      final authorEmail = (loggedInEmail != null && loggedInEmail!.trim().isNotEmpty)
          ? loggedInEmail!.trim()
          : 'administrator@profinsights.biz';

      Future<http.Response> postWithCsrf(Uri target, Map<String, dynamic> bodyMap) async {
        var resp = await http
            .post(target, headers: _headers, body: jsonEncode(bodyMap))
            .timeout(const Duration(seconds: 15));
        if (resp.statusCode == 400 && resp.body.contains('CSRFTokenError')) {
          _csrfToken = null;
          await ensureCsrfToken();
          resp = await http
              .post(target, headers: _headers, body: jsonEncode(bodyMap))
              .timeout(const Duration(seconds: 15));
        }
        return resp;
      }

      // Tier 1 (Primary — works for Sales User / MedRep, DSM, SFE, and Admin)
      final addCommentResp = await postWithCsrf(
        Uri.parse('$baseUrl/api/method/frappe.desk.form.utils.add_comment'),
        {
          'reference_doctype': 'HCP Profile Submission',
          'reference_name': cleanName,
          'content': content,
          'comment_email': authorEmail,
          'comment_by': authorName,
        },
      );
      if (addCommentResp.statusCode == 200 || addCommentResp.statusCode == 201) {
        AppLogger.d('ApiService', '[GEOTAG] Recorded ERPNext audit comment on $cleanName');
        return true;
      }

      // Tier 2 Fallback: direct Comment REST resource
      final restResp = await postWithCsrf(
        Uri.parse('$baseUrl/api/resource/Comment'),
        {
          'doctype': 'Comment',
          'comment_type': 'Comment',
          'reference_doctype': 'HCP Profile Submission',
          'reference_name': cleanName,
          'content': content,
        },
      );
      if (restResp.statusCode == 200 || restResp.statusCode == 201) {
        AppLogger.d('ApiService', '[GEOTAG] Recorded ERPNext audit comment (REST) on $cleanName');
        return true;
      }

      // Tier 3 Fallback: frappe.client.insert
      final rpcResp = await postWithCsrf(
        Uri.parse('$baseUrl/api/method/frappe.client.insert'),
        {
          'doc': {
            'doctype': 'Comment',
            'comment_type': 'Comment',
            'reference_doctype': 'HCP Profile Submission',
            'reference_name': cleanName,
            'content': content,
          },
        },
      );
      return rpcResp.statusCode == 200 || rpcResp.statusCode == 201;
    } catch (e) {
      AppLogger.d('ApiService', '[GEOTAG] Non-blocking audit comment notice ($cleanName): $e');
      return false;
    }
  }

  /// Clean HTML formatting and tags from Frappe rich text comments
  static String cleanCommentHtml(String raw) {
    return raw
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll(r'&#39;', "'")
        .replaceAll('\n\n', '\n')
        .trim();
  }

  /// Fetch all comments for an HCP Profile Submission ordered newest first.
  /// Uses frappe.desk.form.load.getdoc as the primary method so that MedReps (Sales User role)
  /// can read comments without encountering 403 Forbidden on the Comment doctype.
  Future<List<Map<String, dynamic>>> fetchSubmissionComments(String submissionName) async {
    if (_isOffline) return [];

    // 1. Primary: Frappe form load getdoc (allowed for Sales User / MedRep without DocType permission errors)
    try {
      final getDocUrl = Uri.parse(
        '$baseUrl/api/method/frappe.desk.form.load.getdoc?doctype=HCP%20Profile%20Submission&name=${Uri.encodeComponent(submissionName)}',
      );
      final resp = await http.get(getDocUrl, headers: _headers);
      if (resp.statusCode == 200) {
        final body = jsonDecode(resp.body);
        final docinfo = body['docinfo'];
        if (docinfo is Map) {
          final rawComments = docinfo['comments'];
          final userInfo = (docinfo['user_info'] is Map) ? (docinfo['user_info'] as Map) : {};

          if (rawComments is List && rawComments.isNotEmpty) {
            final List<Map<String, dynamic>> parsedList = [];
            for (var c in rawComments) {
              if (c is Map) {
                final map = Map<String, dynamic>.from(c);
                final rawContent = map['content']?.toString() ?? '';
                final cleanedContent = cleanCommentHtml(rawContent);
                if (SubmissionGeotag.isGeotagAuditComment(rawContent) ||
                    SubmissionGeotag.isGeotagAuditComment(cleanedContent)) {
                  continue; // Strictly hide silent ERPNext geotag audit comments from mobile app
                }
                map['content'] = cleanedContent;

                // Resolve friendly author name from docinfo user_info or comment_by
                final owner = map['owner']?.toString() ?? '';
                final currentCommentBy = map['comment_by']?.toString() ?? '';
                if (currentCommentBy.isEmpty || currentCommentBy.contains('@')) {
                  if (userInfo.containsKey(owner) && userInfo[owner] is Map) {
                    final fullname = userInfo[owner]['fullname']?.toString() ?? '';
                    if (fullname.trim().isNotEmpty) {
                      map['comment_by'] = fullname.trim();
                    }
                  }
                }
                parsedList.add(map);
              }
            }

            // Order newest first
            parsedList.sort((a, b) {
              final aCreation = a['creation']?.toString() ?? '';
              final bCreation = b['creation']?.toString() ?? '';
              return bCreation.compareTo(aCreation);
            });

            if (parsedList.isNotEmpty) {
              return parsedList;
            }
          }
        }
      }
    } catch (e) {
      AppLogger.d('ApiService', '[COMMENT] Fetch via getdoc warning: $e');
    }

    // 2. Fallback: Direct Comment resource API (accessible to System Manager / Admin)
    try {
      final filtersJson = jsonEncode([
        ['reference_doctype', '=', 'HCP Profile Submission'],
        ['reference_name', '=', submissionName],
      ]);
      final fieldsJson = jsonEncode(['name', 'content', 'comment_by', 'owner', 'creation']);
      final params = Uri(queryParameters: {
        'filters': filtersJson,
        'fields': fieldsJson,
        'order_by': 'creation desc',
      }).query;
      final url = Uri.parse('$baseUrl/api/resource/Comment?$params');
      final resp = await http.get(url, headers: _headers);
      if (resp.statusCode == 200) {
        final body = jsonDecode(resp.body);
        final List<dynamic> data = body['data'] ?? [];
        final List<Map<String, dynamic>> filtered = [];
        for (final c in data) {
          if (c is Map) {
            final m = Map<String, dynamic>.from(c);
            final rawContent = m['content']?.toString() ?? '';
            final cleanedContent = cleanCommentHtml(rawContent);
            if (SubmissionGeotag.isGeotagAuditComment(rawContent) ||
                SubmissionGeotag.isGeotagAuditComment(cleanedContent)) {
              continue; // Strictly hide silent ERPNext geotag audit comments from mobile app
            }
            m['content'] = cleanedContent;
            filtered.add(m);
          }
        }
        return filtered;
      }
    } catch (e) {
      AppLogger.d('ApiService', '[COMMENT] Fetch via resource/Comment fallback error: $e');
    }

    return [];
  }

  /// Retrieve list of Specializations with multi-tier cache, single-flight coalescing & local fallback
  Future<List<Specialization>> fetchSpecializations() async {
    final bool isDental = AppConfig.isDentalApp;
    final String cacheKey = 'specializations_$_variantCacheTag';
    if (!_isOffline &&
        _cachedSpecializations.isNotEmpty &&
        _isCacheFresh(cacheKey, _specializationsCacheTtl)) {
      return _cachedSpecializations;
    }
    if (!_isOffline) {
      return _coalescedFetch<List<Specialization>>(
        cacheKey,
        () => _fetchSpecializationsInternal(isDental: isDental, cacheKey: cacheKey),
      );
    }
    return _fetchSpecializationsInternal(isDental: isDental, cacheKey: cacheKey);
  }

  Future<List<Specialization>> _fetchSpecializationsInternal({
    required bool isDental,
    required String cacheKey,
  }) async {
    final String specCacheFile = isDental ? 'dental_specializations_cache.json' : 'specializations_cache.json';

    List<Specialization> applyScope(List<Specialization> rawList) {
      LocationResolver.registerSpecializations(rawList);
      final scoped = SpecializationFilter.applyVariantScope(rawList);
      _cachedSpecializations = scoped;
      return scoped;
    }

    if (_isOffline) {
      final cache = await _readFromCache(specCacheFile) ??
          (isDental ? await _readFromCache('specializations_cache.json') : null);
      if (cache != null) {
        try {
          final List<dynamic> dataList = jsonDecode(cache);
          if (dataList.isNotEmpty || isDental) {
            return applyScope(
              dataList.map((json) => Specialization.fromJson(json)).toList(),
            );
          }
        } catch (_) {}
      }
      try {
        final String localData = await rootBundle.loadString('assets/specializations.json');
        final List<dynamic> dataList = jsonDecode(localData);
        return applyScope(
          dataList.map((json) => Specialization.fromJson(json)).toList(),
        );
      } catch (err) {
        AppLogger.d('ApiService', 'Failed to load local fallback specializations: $err');
        return [];
      }
    }

    final String dentalGroupFilter = isDental
        ? '&filters=${Uri.encodeQueryComponent(jsonEncode([['specialty_group', '=', SpecializationFilter.dentalMedicineGroup]]))}'
        : '';

    final url = Uri.parse(
      '$baseUrl/api/resource/Specialization?fields=["name","specialty","specialty_group","parent_specialization","is_group"]$dentalGroupFilter&limit_page_length=1000',
    );
    try {
      final response = await http.get(url, headers: _headers).timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        final List<dynamic> dataList = body['data'] ?? [];
        if (dataList.isNotEmpty || isDental) {
          final rawList = dataList.map((json) => Specialization.fromJson(json)).toList();
          final list = applyScope(rawList);
          _markCacheFresh(cacheKey);
          await _writeToCache(
            specCacheFile,
            jsonEncode(isDental ? list.map((e) => e.toJson()).toList() : dataList),
          );
          return list;
        }
      }
      
      // Fallback attempt: frappe.client.get_list method
      final rpcUrl = Uri.parse(
        '$baseUrl/api/method/frappe.client.get_list?doctype=Specialization&fields=["name","specialty","specialty_group","parent_specialization","is_group"]$dentalGroupFilter&limit_page_length=1000',
      );
      final rpcResp = await http.get(rpcUrl, headers: _headers).timeout(const Duration(seconds: 15));
      if (rpcResp.statusCode == 200) {
        final body = jsonDecode(rpcResp.body);
        final List<dynamic> dataList = (body['message'] is List) ? body['message'] : (body['data'] ?? []);
        if (dataList.isNotEmpty || isDental) {
          final rawList = dataList.map((json) => Specialization.fromJson(json)).toList();
          final list = applyScope(rawList);
          _markCacheFresh(cacheKey);
          await _writeToCache(
            specCacheFile,
            jsonEncode(isDental ? list.map((e) => e.toJson()).toList() : dataList),
          );
          return list;
        }
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Fetch specializations online error: $e');
    }

    // Fallback to cache or bundled asset
    try {
      final cache = await _readFromCache(specCacheFile) ??
          (isDental ? await _readFromCache('specializations_cache.json') : null);
      if (cache != null) {
        final List<dynamic> dataList = jsonDecode(cache);
        if (dataList.isNotEmpty || isDental) {
          return applyScope(
            dataList.map((json) => Specialization.fromJson(json)).toList(),
          );
        }
      }
    } catch (_) {}

    try {
      final String localData = await rootBundle.loadString('assets/specializations.json');
      final List<dynamic> dataList = jsonDecode(localData);
      return applyScope(
        dataList.map((json) => Specialization.fromJson(json)).toList(),
      );
    } catch (err) {
      AppLogger.d('ApiService', 'Failed to load local fallback specializations: $err');
      return [];
    }
  }

  /// Retrieve list of PSGC Locations (single-flight coalesced & TTL cached)
  Future<List<PsgcLocation>> fetchPsgcLocations() async {
    if (!_isOffline &&
        _cachedPsgcLocations.isNotEmpty &&
        _isCacheFresh('psgc_locations', _psgcLocationsCacheTtl)) {
      return _cachedPsgcLocations;
    }
    if (!_isOffline) {
      return _coalescedFetch<List<PsgcLocation>>(
        'psgc_locations',
        _fetchPsgcLocationsInternal,
      );
    }
    return _fetchPsgcLocationsInternal();
  }

  Future<List<PsgcLocation>> _fetchPsgcLocationsInternal() async {
    if (_isOffline) {
      final cache = await _readFromCache('psgc_locations_cache.json');
      if (cache != null) {
        try {
          final List<dynamic> dataList = jsonDecode(cache);
          final list = dataList.map((json) => PsgcLocation.fromJson(json)).toList();
          _cachedPsgcLocations = list;
          LocationResolver.registerPsgcLocations(list);
          return list;
        } catch (_) {}
      }
      try {
        final localData = await rootBundle.loadString('assets/data/psgc_locations.json');
        final List<dynamic> dataList = jsonDecode(localData);
        final list = dataList.map((json) => PsgcLocation.fromJson(json)).toList();
        _cachedPsgcLocations = list;
        LocationResolver.registerPsgcLocations(list);
        return list;
      } catch (_) {}
      return _cachedPsgcLocations;
    }
    final url = Uri.parse(
      '$baseUrl/api/resource/PSGC%20Location?fields=["name","location_label","location_type","parent_psgc_location","psgc_code","is_group"]&filters=[["location_type","in",["Region","Province","City"]]]&limit_page_length=5000&limit=5000',
    );
    try {
      final response = await http.get(url, headers: _headers).timeout(const Duration(seconds: 12));
      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        final List<dynamic> dataList = body['data'] ?? [];
        await _writeToCache('psgc_locations_cache.json', jsonEncode(dataList));
        final list = dataList.map((json) => PsgcLocation.fromJson(json)).toList();
        _cachedPsgcLocations = list;
        _markCacheFresh('psgc_locations');
        LocationResolver.registerPsgcLocations(list);
        return list;
      } else {
        throw Exception('Failed to load PSGC locations: ${response.statusCode}');
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Fetch PSGC locations error: $e');
      final cache = await _readFromCache('psgc_locations_cache.json');
      if (cache != null) {
        try {
          final List<dynamic> dataList = jsonDecode(cache);
          final list = dataList.map((json) => PsgcLocation.fromJson(json)).toList();
          _cachedPsgcLocations = list;
          LocationResolver.registerPsgcLocations(list);
          return list;
        } catch (_) {}
      }
      try {
        final localData = await rootBundle.loadString('assets/data/psgc_locations.json');
        final List<dynamic> dataList = jsonDecode(localData);
        final list = dataList.map((json) => PsgcLocation.fromJson(json)).toList();
        _cachedPsgcLocations = list;
        LocationResolver.registerPsgcLocations(list);
        return list;
      } catch (_) {}
      rethrow;
    }
  }

  /// Retrieve Barangays for a specific City/Municipality from ERPNext `PSGC Location` tree (on-demand + disk cache).
  Future<List<String>> fetchPsgcBarangaysForCity(
    String cityNameOrCode, {
    String? provinceFilter,
  }) async {
    final cityId = LocationResolver.resolveCityId(cityNameOrCode, null, provinceFilter);
    final existing = LocationResolver.getBarangaysForCity(
      cityId.isNotEmpty ? cityId : cityNameOrCode,
      provinceFilter: provinceFilter,
    );
    if (cityId == '2090101000' || cityNameOrCode.trim().toLowerCase() == 'no city') {
      return existing.isNotEmpty ? existing : const ['NO BARANGAY'];
    }
    if (cityId.isEmpty || !RegExp(r'^\d{9,10}[A-Za-z]?$').hasMatch(cityId)) {
      return existing;
    }

    final cacheName = 'psgc_brgy_${cityId.replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_')}.json';
    if (_isOffline) {
      if (existing.isNotEmpty) return existing;
      final cached = await _readFromCache(cacheName);
      if (cached != null) {
        try {
          final List<dynamic> dataList = jsonDecode(cached);
          final list = dataList.map((j) => PsgcLocation.fromJson(Map<String, dynamic>.from(j as Map))).toList();
          LocationResolver.registerPsgcLocations(list);
          return list.map((b) => b.locationLabel.trim()).where((s) => s.isNotEmpty).toSet().toList();
        } catch (_) {}
      }
      return [];
    }

    try {
      final filtersJson = jsonEncode([
        ['parent_psgc_location', '=', cityId],
        ['location_type', '=', 'Barangay'],
      ]);
      const fieldsJson = '["name","location_label","location_type","parent_psgc_location","psgc_code","is_group"]';
      final url = Uri.parse(
        '$baseUrl/api/resource/PSGC%20Location?fields=${Uri.encodeQueryComponent(fieldsJson)}&filters=${Uri.encodeQueryComponent(filtersJson)}&limit_page_length=500&order_by=location_label%20asc',
      );
      final resp = await http.get(url, headers: _headers).timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        final body = jsonDecode(resp.body);
        final List<dynamic> dataList = body['data'] ?? [];
        if (dataList.isNotEmpty) {
          await _writeToCache(cacheName, jsonEncode(dataList));
          final list = dataList.map((j) => PsgcLocation.fromJson(Map<String, dynamic>.from(j as Map))).toList();
          LocationResolver.registerPsgcLocations(list);
          return list.map((b) => b.locationLabel.trim()).where((s) => s.isNotEmpty).toSet().toList();
        }
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Fetch PSGC barangays ($cityId) error: $e');
      final cached = await _readFromCache(cacheName);
      if (cached != null) {
        try {
          final List<dynamic> dataList = jsonDecode(cached);
          final list = dataList.map((j) => PsgcLocation.fromJson(Map<String, dynamic>.from(j as Map))).toList();
          LocationResolver.registerPsgcLocations(list);
          return list.map((b) => b.locationLabel.trim()).where((s) => s.isNotEmpty).toSet().toList();
        } catch (_) {}
      }
    }
    return existing;
  }

  /// Sanitizes `survey_template`, `survey_response`, and `answers` (`HCP Profile Submission Answer`)
  /// inside an outbound `HCP Profile Submission` payload so Frappe Link & REQD validations succeed 100%.
  void _sanitizeSubmissionSurveyPayload(Map<String, dynamic> payload, HcpProfileSubmission submission) {
    final tmpl = (payload['survey_template'] ?? submission.surveyTemplate ?? '').toString().trim();
    if (tmpl.isEmpty) {
      payload.remove('survey_template');
      payload.remove('survey_template_title');
    } else {
      payload['survey_template'] = tmpl;
      final title = (payload['survey_template_title'] ?? submission.surveyTemplateTitle ?? '').toString().trim();
      if (title.isNotEmpty) {
        payload['survey_template_title'] = title;
      } else {
        payload.remove('survey_template_title');
      }
    }

    final respId = (payload['survey_response'] ?? submission.surveyResponse ?? '').toString().trim();
    if (respId.isEmpty) {
      payload.remove('survey_response');
    } else {
      payload['survey_response'] = respId;
    }

    final cleanAnswers = submission.answers
        .where((a) => SubmissionAnswer.isAnswerPopulated(a.answer))
        .map((a) => a.toJson())
        .where((m) =>
            (m['survey_question'] ?? '').toString().trim().isNotEmpty &&
            (m['question_text'] ?? '').toString().trim().isNotEmpty &&
            (m['answer'] ?? '').toString().trim().isNotEmpty)
        .toList();
    payload['answers'] = cleanAnswers;
  }

  /// Hydrates `HCP Profile Submission.answers` from its linked `HCP Survey Response`
  /// when the submission doc has `survey_response` populated but `answers` is empty.
  Future<HcpProfileSubmission> _hydrateSubmissionSurveyAnswers(HcpProfileSubmission base) async {
    if (base.answers.isNotEmpty) return base;
    final respId = (base.surveyResponse ?? '').trim();
    if (respId.isEmpty) return base;

    try {
      final resp = await fetchSurveyResponse(respId);
      if (resp == null || resp.surveyAnswers.isEmpty) return base;

      final Map<String, String> questionLabels = {};
      if (_cachedSurveyTemplates.isEmpty && !_isOffline) {
        await fetchSurveyTemplates().catchError((_) => <HcpSurveyTemplate>[]);
      }
      for (final tmpl in _cachedSurveyTemplates) {
        for (final q in tmpl.questions) {
          if (q.questionId.isNotEmpty) {
            questionLabels[q.questionId] = q.surveyQuestion;
          }
        }
      }

      final hydrated = resp.surveyAnswers
          .where((a) => SubmissionAnswer.isAnswerPopulated(a.answer))
          .map((a) => SubmissionAnswer(
                surveyQuestion: a.surveyQuestion,
                questionText: questionLabels[a.surveyQuestion] ?? a.surveyQuestion,
                answer: a.answer,
              ))
          .toList();
      if (hydrated.isEmpty) return base;
      return base.copyWith(
        surveyTemplate: (base.surveyTemplate != null && base.surveyTemplate!.trim().isNotEmpty)
            ? base.surveyTemplate
            : (resp.surveyTemplate.isNotEmpty ? resp.surveyTemplate : null),
        answers: hydrated,
      );
    } catch (e) {
      AppLogger.d('ApiService', 'Hydrate survey response ($respId) notice: $e');
      return base;
    }
  }

  /// Retrieve active `HCP Survey Template` records (including child `HCP Survey Question` rows)
  /// with multi-tier & cache-aside resilience.
  Future<List<HcpSurveyTemplate>> fetchSurveyTemplates() async {
    if (fetchSurveyTemplatesOverrideForTesting != null) {
      final list = await fetchSurveyTemplatesOverrideForTesting!();
      final filtered = list.where((t) => t.isActive && t.docstatus != 2).toList()
        ..sort((a, b) => b.docstatus.compareTo(a.docstatus));
      _cachedSurveyTemplates = filtered;
      return filtered;
    }

    if (!_isOffline &&
        _cachedSurveyTemplates.isNotEmpty &&
        _isCacheFresh('survey_templates', _surveyTemplatesCacheTtl)) {
      return _cachedSurveyTemplates;
    }

    if (!_isOffline) {
      return _coalescedFetch<List<HcpSurveyTemplate>>(
        'survey_templates',
        _fetchSurveyTemplatesInternal,
      );
    }
    return _fetchSurveyTemplatesInternal();
  }

  Future<List<HcpSurveyTemplate>> _fetchSurveyTemplatesInternal() async {
    Future<List<HcpSurveyTemplate>> readCachedTemplates() async {
      final cache = await _readFromCache('survey_templates_cache.json');
      if (cache != null) {
        try {
          final List<dynamic> list = jsonDecode(cache);
          final parsed = list
              .whereType<Map>()
              .map((e) => HcpSurveyTemplate.fromJson(
                  Map<String, dynamic>.from(e)))
              .where((t) => t.isActive && t.docstatus != 2)
              .toList()
            ..sort((a, b) => b.docstatus.compareTo(a.docstatus));
          _cachedSurveyTemplates = parsed;
          return parsed;
        } catch (_) {}
      }
      return _cachedSurveyTemplates;
    }

    if (_isOffline) {
      return readCachedTemplates();
    }

    List<dynamic> rawHeaders = [];
    try {
      final url = Uri.parse(
        '$baseUrl/api/resource/HCP%20Survey%20Template?fields=["*"]&limit_page_length=200',
      );
      final response = await http.get(url, headers: _headers).timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        if (body is Map && body['data'] is List) {
          rawHeaders = body['data'] as List;
        }
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Fetch survey templates primary error: $e');
    }

    if (rawHeaders.isEmpty) {
      try {
        final rpcUrl = Uri.parse(
          '$baseUrl/api/method/frappe.client.get_list?doctype=HCP%20Survey%20Template&fields=["*"]&limit_page_length=200',
        );
        final rpcResp = await http.get(rpcUrl, headers: _headers).timeout(const Duration(seconds: 15));
        if (rpcResp.statusCode == 200) {
          final body = jsonDecode(rpcResp.body);
          if (body is Map) {
            final dynamic msg = body['message'] ?? body['data'];
            if (msg is List) rawHeaders = msg;
          }
        }
      } catch (e) {
        AppLogger.d('ApiService', 'Fetch survey templates fallback error: $e');
      }
    }

    if (rawHeaders.isNotEmpty) {
      // Fetch all template details in parallel instead of a slow sequential loop
      final resolvedTemplates = await Future.wait<HcpSurveyTemplate?>(
        rawHeaders.whereType<Map>().map((rawItem) async {
          final itemMap = Map<String, dynamic>.from(rawItem);
          final docName = (itemMap['name'] ?? '').toString().trim();
          HcpSurveyTemplate parsed = HcpSurveyTemplate.fromJson(itemMap);
          if (docName.isNotEmpty) {
            bool detailLoaded = false;
            try {
              final detailUrl = Uri.parse(
                '$baseUrl/api/resource/HCP%20Survey%20Template/${Uri.encodeComponent(docName)}',
              );
              final detailResp = await http.get(detailUrl, headers: _headers).timeout(const Duration(seconds: 10));
              if (detailResp.statusCode == 200) {
                final detailBody = jsonDecode(detailResp.body);
                if (detailBody is Map && detailBody['data'] is Map) {
                  parsed = HcpSurveyTemplate.fromJson(
                    Map<String, dynamic>.from(detailBody['data'] as Map),
                  );
                  detailLoaded = true;
                }
              }
            } catch (e) {
              AppLogger.d('ApiService', 'Fetch survey template detail ($docName) error: $e');
            }
            if (!detailLoaded) {
              try {
                final rpcDetailUrl = Uri.parse(
                  '$baseUrl/api/method/frappe.client.get?doctype=HCP%20Survey%20Template&name=${Uri.encodeComponent(docName)}',
                );
                final rpcDetailResp = await http.get(rpcDetailUrl, headers: _headers).timeout(const Duration(seconds: 10));
                if (rpcDetailResp.statusCode == 200) {
                  final detailBody = jsonDecode(rpcDetailResp.body);
                  final docData = detailBody is Map ? (detailBody['message'] ?? detailBody['data']) : null;
                  if (docData is Map) {
                    parsed = HcpSurveyTemplate.fromJson(Map<String, dynamic>.from(docData));
                  }
                }
              } catch (e) {
                AppLogger.d('ApiService', 'Fetch survey template detail RPC ($docName) error: $e');
              }
            }
          }
          return (parsed.isActive && parsed.docstatus != 2) ? parsed : null;
        }),
      );
      final List<HcpSurveyTemplate> templates =
          resolvedTemplates.whereType<HcpSurveyTemplate>().toList();
      // Prefer submitted templates (docstatus=1) before draft templates (docstatus=0)
      templates.sort((a, b) => b.docstatus.compareTo(a.docstatus));
      _cachedSurveyTemplates = templates;
      _markCacheFresh('survey_templates');
      await _writeToCache(
        'survey_templates_cache.json',
        jsonEncode(templates.map((t) => t.toJson()).toList()),
      );
      return templates;
    }

    return readCachedTemplates();
  }

  List<String> _cachedHcpPracticeOptions =
      List<String>.from(HcpPracticeResolver.defaultFallbackOptions);
  final Map<String, List<String>> _cachedPracticeOptionsByDoctype = {};

  /// Live cached `HCP Practice` (`hcp_practice`) Select options fetched from ERPNext.
  List<String> get cachedHcpPracticeOptions =>
      List.unmodifiable(_cachedHcpPracticeOptions);

  Future<List<String>> _fetchSingleDoctypePracticeOptions(String doctype) async {
    // Tier 1: frappe.desk.form.load.getdoctype — accessible to ALL roles (including MedRep)
    // and includes Customize Form / Property Setter option overrides live from ERPNext.
    try {
      final url = Uri.parse(
        '$baseUrl/api/method/frappe.desk.form.load.getdoctype?doctype=${Uri.encodeQueryComponent(doctype)}',
      );
      final resp = await http.get(url, headers: _headers).timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        final body = jsonDecode(resp.body);
        if (body is Map<String, dynamic>) {
          final parsed = HcpPracticeResolver.extractPracticeOptionsFromGetDoctype(
            body,
            doctype: doctype,
          );
          if (parsed.isNotEmpty) return parsed;
        }
      }
    } catch (e) {
      AppLogger.d('ApiService', 'getdoctype hcp_practice fetch error ($doctype): $e');
    }

    // Tier 2: Direct DocType Resource metadata fallback
    try {
      final url = Uri.parse(
        '$baseUrl/api/resource/DocType/${Uri.encodeComponent(doctype)}',
      );
      final resp = await http.get(url, headers: _headers).timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        final body = jsonDecode(resp.body);
        if (body is Map<String, dynamic>) {
          final parsed = HcpPracticeResolver.extractPracticeOptionsFromDocTypeResource(body);
          if (parsed.isNotEmpty) return parsed;
        }
      }
    } catch (e) {
      AppLogger.d('ApiService', 'DocType resource hcp_practice fetch error ($doctype): $e');
    }

    return const [];
  }

  /// Dynamically fetches `HCP Practice` (`hcp_practice`) Select field options
  /// directly from ERPNext DocType metadata (`HCP Profile Submission` and `HCP`)
  /// with disk caching (`hcp_practices_cache.json`) and offline resilience.
  Future<List<String>> fetchHcpPracticeOptions({String? doctype}) async {
    const String cacheFile = 'hcp_practices_cache.json';

    List<String>? readFromDiskMap(String rawJson) {
      try {
        final decoded = jsonDecode(rawJson);
        if (decoded is Map) {
          if (doctype != null && decoded[doctype] is List) {
            final dtList = HcpPracticeResolver.parseSelectOptions(decoded[doctype]);
            if (dtList.isNotEmpty) return dtList;
          }
          if (decoded['merged'] is List) {
            final merged = HcpPracticeResolver.parseSelectOptions(decoded['merged']);
            if (merged.isNotEmpty) return merged;
          }
        } else if (decoded is List) {
          final list = HcpPracticeResolver.parseSelectOptions(decoded);
          if (list.isNotEmpty) return list;
        }
      } catch (_) {}
      return null;
    }

    if (!isAuthenticated) {
      if (doctype != null && (_cachedPracticeOptionsByDoctype[doctype]?.isNotEmpty ?? false)) {
        return List<String>.from(_cachedPracticeOptionsByDoctype[doctype]!);
      }
      return List<String>.from(_cachedHcpPracticeOptions);
    }

    if (_isOffline) {
      final cached = await _readFromCache(cacheFile);
      if (cached != null) {
        final fromDisk = readFromDiskMap(cached);
        if (fromDisk != null && fromDisk.isNotEmpty) {
          _cachedHcpPracticeOptions = fromDisk;
          return fromDisk;
        }
      }
      if (doctype != null && (_cachedPracticeOptionsByDoctype[doctype]?.isNotEmpty ?? false)) {
        return List<String>.from(_cachedPracticeOptionsByDoctype[doctype]!);
      }
      return List<String>.from(_cachedHcpPracticeOptions);
    }

    final results = await Future.wait([
      _fetchSingleDoctypePracticeOptions('HCP Profile Submission'),
      _fetchSingleDoctypePracticeOptions('HCP'),
    ]);
    final subOpts = results[0];
    final hcpOpts = results[1];
    final merged = HcpPracticeResolver.mergeOptions([subOpts, hcpOpts]);

    if (subOpts.isNotEmpty) {
      _cachedPracticeOptionsByDoctype['HCP Profile Submission'] = subOpts;
    }
    if (hcpOpts.isNotEmpty) {
      _cachedPracticeOptionsByDoctype['HCP'] = hcpOpts;
    }

    if (merged.isNotEmpty) {
      _cachedHcpPracticeOptions = merged;
      await _writeToCache(
        cacheFile,
        jsonEncode({
          'HCP Profile Submission': subOpts,
          'HCP': hcpOpts,
          'merged': merged,
        }),
      );
      if (doctype != null) {
        final specific = _cachedPracticeOptionsByDoctype[doctype];
        if (specific != null && specific.isNotEmpty) {
          return List<String>.from(specific);
        }
      }
      return List<String>.from(merged);
    }

    // Network fallback -> disk cache -> resilient defaults
    final cached = await _readFromCache(cacheFile);
    if (cached != null) {
      final fromDisk = readFromDiskMap(cached);
      if (fromDisk != null && fromDisk.isNotEmpty) {
        _cachedHcpPracticeOptions = fromDisk;
        return fromDisk;
      }
    }
    return List<String>.from(_cachedHcpPracticeOptions);
  }

  /// Fetch a single `HCP Survey Response` record (including `survey_answers` child rows)
  /// with REST + RPC fallback and cache-aside resilience.
  Future<HcpSurveyResponse?> fetchSurveyResponse(String responseName) async {
    final trimmed = responseName.trim();
    if (trimmed.isEmpty) return null;

    if (fetchSurveyResponseOverrideForTesting != null) {
      return fetchSurveyResponseOverrideForTesting!(trimmed);
    }

    final safeCacheKey = 'survey_response_${trimmed.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_')}.json';
    Future<HcpSurveyResponse?> readCache() async {
      final cached = await _readFromCache(safeCacheKey);
      if (cached != null) {
        try {
          final decoded = jsonDecode(cached);
          if (decoded is Map) {
            return HcpSurveyResponse.fromJson(Map<String, dynamic>.from(decoded));
          }
        } catch (_) {}
      }
      return null;
    }

    if (_isOffline) {
      return readCache();
    }

    try {
      final url = Uri.parse(
        '$baseUrl/api/resource/HCP%20Survey%20Response/${Uri.encodeComponent(trimmed)}',
      );
      final resp = await http.get(url, headers: _headers).timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        final body = jsonDecode(resp.body);
        if (body is Map && body['data'] is Map) {
          final parsed = HcpSurveyResponse.fromJson(Map<String, dynamic>.from(body['data'] as Map));
          await _writeToCache(safeCacheKey, jsonEncode(parsed.toJson()));
          return parsed;
        }
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Fetch survey response primary ($trimmed) error: $e');
    }

    try {
      final rpcUrl = Uri.parse(
        '$baseUrl/api/method/frappe.client.get?doctype=HCP%20Survey%20Response&name=${Uri.encodeComponent(trimmed)}',
      );
      final rpcResp = await http.get(rpcUrl, headers: _headers).timeout(const Duration(seconds: 15));
      if (rpcResp.statusCode == 200) {
        final body = jsonDecode(rpcResp.body);
        final docData = body is Map ? (body['message'] ?? body['data']) : null;
        if (docData is Map) {
          final parsed = HcpSurveyResponse.fromJson(Map<String, dynamic>.from(docData));
          await _writeToCache(safeCacheKey, jsonEncode(parsed.toJson()));
          return parsed;
        }
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Fetch survey response fallback ($trimmed) error: $e');
    }

    return readCache();
  }

  /// Creates or updates an `HCP Survey Response` record (with child `HCP Survey Answer` rows)
  /// linked bi-directionally to `HCP Profile Submission` (`hcp_profile_submission` <-> `survey_response`).
  ///
  /// Gracefully degrades (logs warning and returns `null`) if the server role lacks permission
  /// on `HCP Survey Response`, so `HCP Profile Submission` is never blocked or rolled back.
  Future<HcpSurveyResponse?> createOrUpdateSurveyResponse({
    required HcpProfileSubmission submission,
    required String submissionName,
  }) async {
    final templateId = (submission.surveyTemplate ?? '').trim();
    final populatedAnswers = submission.answers
        .where((a) => SubmissionAnswer.isAnswerPopulated(a.answer))
        .map((a) => a.toSurveyAnswer())
        .where((a) => a.surveyQuestion.isNotEmpty && a.answer.isNotEmpty)
        .toList();

    if (templateId.isEmpty || populatedAnswers.isEmpty || submissionName.trim().isEmpty) {
      return null;
    }

    final rawDate = (submission.submissionDate ?? '').trim();
    final normalizedDate = rawDate.isNotEmpty
        ? rawDate.replaceFirst('T', ' ').split('.').first
        : DateTime.now().toIso8601String().replaceFirst('T', ' ').split('.').first;

    final rawProgram = (submission.accountOrProgram ?? '').trim();
    final resolvedProgram = rawProgram.isNotEmpty ? LocationResolver.resolveProgramBranch(rawProgram) : null;
    final existingRespId = (submission.surveyResponse ?? '').trim();

    final surveyResp = HcpSurveyResponse(
      name: existingRespId.isNotEmpty ? existingRespId : null,
      surveyTemplate: templateId,
      hcp: submission.hcpName.trim(),
      hcpProfileSubmission: submissionName.trim(),
      responseDate: normalizedDate,
      accountOrProgram: resolvedProgram,
      surveyAnswers: populatedAnswers,
    );

    if (createOrUpdateSurveyResponseOverrideForTesting != null) {
      return createOrUpdateSurveyResponseOverrideForTesting!(surveyResp);
    }

    if (_isOffline) return null;

    try {
      await ensureCsrfToken();
      final payload = surveyResp.toJson();
      String? savedName;
      Map<String, dynamic>? savedData;

      if (existingRespId.isNotEmpty) {
        final putUrl = Uri.parse(
          '$baseUrl/api/resource/HCP%20Survey%20Response/${Uri.encodeComponent(existingRespId)}',
        );
        var resp = await http
            .put(putUrl, headers: _headers, body: jsonEncode(payload))
            .timeout(const Duration(seconds: 15));
        if (resp.statusCode == 400 && resp.body.contains('CSRFTokenError')) {
          _csrfToken = null;
          await ensureCsrfToken();
          resp = await http
              .put(putUrl, headers: _headers, body: jsonEncode(payload))
              .timeout(const Duration(seconds: 15));
        }
        if (resp.statusCode == 200) {
          final body = jsonDecode(resp.body);
          if (body is Map && body['data'] is Map) {
            savedData = Map<String, dynamic>.from(body['data'] as Map);
            savedName = (savedData['name'] ?? existingRespId).toString().trim();
          }
        } else {
          final saveUrl = Uri.parse('$baseUrl/api/method/frappe.client.save');
          final rpcResp = await http
              .post(saveUrl, headers: _headers, body: jsonEncode({'doc': payload}))
              .timeout(const Duration(seconds: 15));
          if (rpcResp.statusCode == 200) {
            final body = jsonDecode(rpcResp.body);
            final doc = body is Map ? (body['message'] ?? body['data']) : null;
            if (doc is Map) {
              savedData = Map<String, dynamic>.from(doc);
              savedName = (savedData['name'] ?? existingRespId).toString().trim();
            }
          }
        }
      } else {
        final postUrl = Uri.parse('$baseUrl/api/resource/HCP%20Survey%20Response');
        var resp = await http
            .post(postUrl, headers: _headers, body: jsonEncode(payload))
            .timeout(const Duration(seconds: 15));
        if (resp.statusCode == 400 && resp.body.contains('CSRFTokenError')) {
          _csrfToken = null;
          await ensureCsrfToken();
          resp = await http
              .post(postUrl, headers: _headers, body: jsonEncode(payload))
              .timeout(const Duration(seconds: 15));
        }
        if (resp.statusCode == 200) {
          final body = jsonDecode(resp.body);
          if (body is Map && body['data'] is Map) {
            savedData = Map<String, dynamic>.from(body['data'] as Map);
            savedName = (savedData['name'] ?? '').toString().trim();
          }
        } else {
          final insertUrl = Uri.parse('$baseUrl/api/method/frappe.client.insert');
          final rpcResp = await http
              .post(insertUrl, headers: _headers, body: jsonEncode({'doc': payload}))
              .timeout(const Duration(seconds: 15));
          if (rpcResp.statusCode == 200) {
            final body = jsonDecode(rpcResp.body);
            final doc = body is Map ? (body['message'] ?? body['data']) : null;
            if (doc is Map) {
              savedData = Map<String, dynamic>.from(doc);
              savedName = (savedData['name'] ?? '').toString().trim();
            }
          } else {
            AppLogger.w(
              'ApiService',
              'Create HCP Survey Response non-200 for $submissionName: REST ${resp.statusCode}, RPC ${rpcResp.statusCode}',
            );
          }
        }
      }

      if (savedName == null || savedName.isEmpty) {
        return null;
      }

      // Link survey_response back onto HCP Profile Submission (while editable)
      if (existingRespId != savedName) {
        bool linked = false;
        try {
          final linkPutUrl = Uri.parse(
            '$baseUrl/api/resource/HCP%20Profile%20Submission/${Uri.encodeComponent(submissionName)}',
          );
          final linkResp = await http
              .put(linkPutUrl, headers: _headers, body: jsonEncode({'survey_response': savedName}))
              .timeout(const Duration(seconds: 15));
          linked = linkResp.statusCode == 200;
        } catch (_) {}
        if (!linked) {
          try {
            final setValUrl = Uri.parse('$baseUrl/api/method/frappe.client.set_value');
            await http
                .post(
                  setValUrl,
                  headers: _headers,
                  body: jsonEncode({
                    'doctype': 'HCP Profile Submission',
                    'name': submissionName,
                    'fieldname': 'survey_response',
                    'value': savedName,
                  }),
                )
                .timeout(const Duration(seconds: 15));
          } catch (e) {
            AppLogger.w('ApiService', 'Link survey_response ($savedName -> $submissionName) notice: $e');
          }
        }
      }

      final result = savedData != null
          ? HcpSurveyResponse.fromJson(savedData)
          : HcpSurveyResponse(
              name: savedName,
              surveyTemplate: templateId,
              hcp: submission.hcpName.trim(),
              hcpProfileSubmission: submissionName.trim(),
              responseDate: normalizedDate,
              accountOrProgram: resolvedProgram,
              surveyAnswers: populatedAnswers,
            );
      final safeCacheKey = 'survey_response_${savedName.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_')}.json';
      await _writeToCache(safeCacheKey, jsonEncode(result.toJson()));
      return result;
    } catch (e) {
      AppLogger.w('ApiService', 'createOrUpdateSurveyResponse ($submissionName) non-fatal error: $e');
      return null;
    }
  }

  /// Retrieve list of HCP Types (used as Link values for hcp_type field) with TTL cache & local fallback
  Future<List<HcpType>> fetchHcpTypes() async {
    if (!_isOffline &&
        _cachedHcpTypes.isNotEmpty &&
        _isCacheFresh('hcp_types', _hcpTypesCacheTtl)) {
      return _cachedHcpTypes;
    }
    if (!_isOffline) {
      return _coalescedFetch<List<HcpType>>('hcp_types', _fetchHcpTypesInternal);
    }
    return _fetchHcpTypesInternal();
  }

  Future<List<HcpType>> _fetchHcpTypesInternal() async {
    if (_isOffline) {
      final cache = await _readFromCache('hcp_types_cache.json');
      if (cache != null) {
        try {
          final List<dynamic> dataList = jsonDecode(cache);
          if (dataList.isNotEmpty) {
            final list = dataList.map((json) => HcpType.fromJson(json)).toList();
            _cachedHcpTypes = list;
            LocationResolver.registerHcpTypes(list);
            return list;
          }
        } catch (_) {}
      }
      try {
        final String localData = await rootBundle.loadString('assets/hcp_types.json');
        final List<dynamic> dataList = jsonDecode(localData);
        final list = dataList.map((json) => HcpType.fromJson(json)).toList();
        _cachedHcpTypes = list;
        LocationResolver.registerHcpTypes(list);
        return list;
      } catch (err) {
        AppLogger.d('ApiService', 'Failed to load local fallback HCP types: $err');
        final list = [
          HcpType(name: 'HCP-TYPE-01', typeName: 'Consultant', description: 'About this type'),
          HcpType(name: 'HCP-TYPE-02', typeName: 'Resident', description: 'About this type'),
          HcpType(name: 'HCP-TYPE-03', typeName: 'Fellow', description: 'About this type'),
        ];
        _cachedHcpTypes = list;
        LocationResolver.registerHcpTypes(list);
        return list;
      }
    }

    final url = Uri.parse(
      '$baseUrl/api/resource/HCP%20Type?fields=["name","hcp_type","description"]&limit_page_length=100',
    );
    try {
      final response = await http.get(url, headers: _headers).timeout(const Duration(seconds: 12));
      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        final List<dynamic> dataList = body['data'] ?? [];
        if (dataList.isNotEmpty) {
          await _writeToCache('hcp_types_cache.json', jsonEncode(dataList));
          final list = dataList.map((json) => HcpType.fromJson(json)).toList();
          _cachedHcpTypes = list;
          _markCacheFresh('hcp_types');
          LocationResolver.registerHcpTypes(list);
          return list;
        }
      }

      // Fallback attempt: frappe.client.get_list method
      final rpcUrl = Uri.parse(
        '$baseUrl/api/method/frappe.client.get_list?doctype=HCP%20Type&fields=["name","hcp_type","description"]&limit_page_length=100',
      );
      final rpcResp = await http.get(rpcUrl, headers: _headers).timeout(const Duration(seconds: 12));
      if (rpcResp.statusCode == 200) {
        final body = jsonDecode(rpcResp.body);
        final List<dynamic> dataList = (body['message'] is List) ? body['message'] : (body['data'] ?? []);
        if (dataList.isNotEmpty) {
          await _writeToCache('hcp_types_cache.json', jsonEncode(dataList));
          final list = dataList.map((json) => HcpType.fromJson(json)).toList();
          _cachedHcpTypes = list;
          _markCacheFresh('hcp_types');
          LocationResolver.registerHcpTypes(list);
          return list;
        }
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Fetch HCP types online error: $e');
    }

    // Fallback to cache or bundled asset
    try {
      final cache = await _readFromCache('hcp_types_cache.json');
      if (cache != null) {
        final List<dynamic> dataList = jsonDecode(cache);
        if (dataList.isNotEmpty) {
          final list = dataList.map((json) => HcpType.fromJson(json)).toList();
          _cachedHcpTypes = list;
          LocationResolver.registerHcpTypes(list);
          return list;
        }
      }
    } catch (_) {}

    try {
      final String localData = await rootBundle.loadString('assets/hcp_types.json');
      final List<dynamic> dataList = jsonDecode(localData);
      final list = dataList.map((json) => HcpType.fromJson(json)).toList();
      _cachedHcpTypes = list;
      LocationResolver.registerHcpTypes(list);
      return list;
    } catch (err) {
      AppLogger.d('ApiService', 'Failed to load local fallback HCP types: $err');
      final list = [
        HcpType(name: 'HCP-TYPE-01', typeName: 'Consultant', description: 'About this type'),
        HcpType(name: 'HCP-TYPE-02', typeName: 'Resident', description: 'About this type'),
        HcpType(name: 'HCP-TYPE-03', typeName: 'Fellow', description: 'About this type'),
      ];
      _cachedHcpTypes = list;
      LocationResolver.registerHcpTypes(list);
      return list;
    }
  }

  List<TerritoryInfo> _territoryInfos = [];
  List<TerritoryInfo> get territoryInfos => _territoryInfos;
  bool _territoryInfosLoadedFromServer = false;

  List<Map<String, dynamic>> _salesPersons = [];
  List<Map<String, dynamic>> get salesPersons => _salesPersons;
  bool _salesPersonsLoadedFromServer = false;

  /// Helper to parse Frappe reportview.get response ({keys: [...], values: [[...]]})
  List<Map<String, dynamic>> _parseReportviewRows(dynamic decoded) {
    final msg = decoded is Map ? decoded['message'] : null;
    if (msg is! Map || msg['keys'] is! List || msg['values'] is! List) {
      return [];
    }
    final keys = (msg['keys'] as List).map((k) => k.toString()).toList();
    final values = msg['values'] as List;
    final List<Map<String, dynamic>> rows = [];
    for (final row in values) {
      if (row is List) {
        final map = <String, dynamic>{};
        for (var i = 0; i < keys.length && i < row.length; i++) {
          map[keys[i]] = row[i];
        }
        rows.add(map);
      }
    }
    return rows;
  }

  /// Retrieve list of Sales Persons from ERPNext with progressive fallbacks, coalescing & local caching
  Future<List<Map<String, dynamic>>> fetchSalesPersons({bool forceRefresh = false}) async {
    if (!forceRefresh && _salesPersonsLoadedFromServer && _salesPersons.isNotEmpty) {
      return _salesPersons;
    }
    if (!forceRefresh && !_isOffline && _sessionCookie != null) {
      return _coalescedFetch<List<Map<String, dynamic>>>(
        'sales_persons',
        () => _fetchSalesPersonsInternal(),
      );
    }
    return _fetchSalesPersonsInternal();
  }

  Future<List<Map<String, dynamic>>> _fetchSalesPersonsInternal() async {
    if (!_isOffline && _sessionCookie != null) {
      const fieldsParam = '["name","sales_person_name","parent_sales_person","employee","is_group"]';
      List<Map<String, dynamic>> fetched = [];

      // Tier 1: REST /api/resource/Sales Person
      try {
        final url = Uri.parse(
          '$baseUrl/api/resource/Sales%20Person?fields=$fieldsParam&limit_page_length=2000',
        );
        final response = await http.get(url, headers: _headers).timeout(const Duration(seconds: 15));
        if (response.statusCode == 200) {
          final body = jsonDecode(response.body);
          final List<dynamic> dataList = body['data'] ?? [];
          for (final item in dataList) {
            if (item is Map) {
              fetched.add(Map<String, dynamic>.from(item));
            }
          }
        }
      } catch (e) {
        AppLogger.d('ApiService', 'Fetch sales persons (resource) error: $e');
      }

      // Tier 2: RPC frappe.client.get_list
      if (fetched.isEmpty) {
        try {
          final rpcUrl = Uri.parse(
            '$baseUrl/api/method/frappe.client.get_list?doctype=Sales%20Person&fields=$fieldsParam&limit_page_length=2000',
          );
          final response = await http.get(rpcUrl, headers: _headers).timeout(const Duration(seconds: 15));
          if (response.statusCode == 200) {
            final body = jsonDecode(response.body);
            final List<dynamic> dataList = (body['message'] is List) ? body['message'] : (body['data'] ?? []);
            for (final item in dataList) {
              if (item is Map) {
                fetched.add(Map<String, dynamic>.from(item));
              }
            }
          }
        } catch (e) {
          AppLogger.d('ApiService', 'Fetch sales persons (get_list) error: $e');
        }
      }

      // Tier 3: Desk reportview.get (works for Sales User / Sales Manager when REST is restricted)
      if (fetched.isEmpty) {
        try {
          final rvPayload = jsonEncode({
            'doctype': 'Sales Person',
            'fields': [
              '`tabSales Person`.`name`',
              '`tabSales Person`.`sales_person_name`',
              '`tabSales Person`.`parent_sales_person`',
              '`tabSales Person`.`employee`',
              '`tabSales Person`.`is_group`',
            ],
            'start': 0,
            'page_length': 2000,
          });
          var rvRes = await http
              .post(Uri.parse('$baseUrl/api/method/frappe.desk.reportview.get'), headers: _headers, body: rvPayload)
              .timeout(const Duration(seconds: 15));
          if (rvRes.statusCode == 400 && rvRes.body.contains('CSRFTokenError')) {
            _csrfToken = null;
            await ensureCsrfToken();
            rvRes = await http
                .post(Uri.parse('$baseUrl/api/method/frappe.desk.reportview.get'), headers: _headers, body: rvPayload)
                .timeout(const Duration(seconds: 15));
          }
          if (rvRes.statusCode == 200) {
            fetched = _parseReportviewRows(jsonDecode(rvRes.body));
          }
        } catch (e) {
          AppLogger.d('ApiService', 'Fetch sales persons (reportview) error: $e');
        }
      }

      if (fetched.isNotEmpty) {
        _salesPersons = fetched;
        _salesPersonsLoadedFromServer = true;
        await _writeToCache('sales_persons_cache.json', jsonEncode(fetched));
        return fetched;
      }
    }

    // Cache fallback (leaves _salesPersonsLoadedFromServer = false so next online fetch refreshes)
    final cached = await _readFromCache('sales_persons_cache.json');
    if (cached != null) {
      try {
        final List<dynamic> decoded = jsonDecode(cached);
        final list = decoded.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        if (list.isNotEmpty) {
          _salesPersons = list;
          return _salesPersons;
        }
      } catch (_) {}
    }

    return _salesPersons;
  }

  /// Retrieve list of rich Territory Info with progressive field-stripping, coalescing & RPC fallbacks
  Future<List<TerritoryInfo>> fetchTerritoryInfos({bool forceRefresh = false}) async {
    if (!forceRefresh && _territoryInfosLoadedFromServer && _territoryInfos.isNotEmpty) {
      return _territoryInfos;
    }
    if (!forceRefresh && !_isOffline && _sessionCookie != null) {
      return _coalescedFetch<List<TerritoryInfo>>(
        'territory_infos',
        () => _fetchTerritoryInfosInternal(),
      );
    }
    return _fetchTerritoryInfosInternal();
  }

  Future<List<TerritoryInfo>> _fetchTerritoryInfosInternal() async {
    if (!_isOffline && _sessionCookie != null) {
      const fieldTiers = <List<String>>[
        ['name', 'territory_name', 'territory_manager', 'parent_territory', 'is_group', 'custom_user_id', 'custom_account_or_program'],
        ['name', 'territory_name', 'territory_manager', 'parent_territory', 'is_group'],
      ];

      List<TerritoryInfo> fetched = [];

      List<TerritoryInfo> parseList(List<dynamic> dataList) {
        final List<TerritoryInfo> list = [];
        final Set<String> seen = {};
        for (final item in dataList) {
          if (item is Map) {
            final tInfo = TerritoryInfo.fromJson(Map<String, dynamic>.from(item));
            final key = tInfo.name.trim().toUpperCase();
            if (key.isNotEmpty && seen.add(key)) {
              list.add(tInfo);
            }
          }
        }
        return list;
      }

      for (final tier in fieldTiers) {
        if (fetched.isNotEmpty) break;
        final fieldsJson = jsonEncode(tier);

        // Tier A: REST /api/resource/Territory
        try {
          final url = Uri.parse(
            '$baseUrl/api/resource/Territory?fields=${Uri.encodeComponent(fieldsJson)}&limit_page_length=2000',
          );
          final response = await http.get(url, headers: _headers).timeout(const Duration(seconds: 15));
          if (response.statusCode == 200) {
            final body = jsonDecode(response.body);
            final List<dynamic> dataList = body['data'] ?? [];
            fetched = parseList(dataList);
          }
        } catch (e) {
          AppLogger.d('ApiService', 'Fetch territory infos (resource) error: $e');
        }

        // Tier B: RPC frappe.client.get_list
        if (fetched.isEmpty) {
          try {
            final rpcUrl = Uri.parse(
              '$baseUrl/api/method/frappe.client.get_list?doctype=Territory&fields=${Uri.encodeComponent(fieldsJson)}&limit_page_length=2000',
            );
            final response = await http.get(rpcUrl, headers: _headers).timeout(const Duration(seconds: 15));
            if (response.statusCode == 200) {
              final body = jsonDecode(response.body);
              final List<dynamic> dataList = (body['message'] is List) ? body['message'] : (body['data'] ?? []);
              fetched = parseList(dataList);
            }
          } catch (e) {
            AppLogger.d('ApiService', 'Fetch territory infos (get_list) error: $e');
          }
        }

        // Tier C: Desk reportview.get
        if (fetched.isEmpty) {
          try {
            final rvPayload = jsonEncode({
              'doctype': 'Territory',
              'fields': tier.map((f) => '`tabTerritory`.`$f`').toList(),
              'start': 0,
              'page_length': 2000,
            });
            var rvRes = await http
                .post(Uri.parse('$baseUrl/api/method/frappe.desk.reportview.get'), headers: _headers, body: rvPayload)
                .timeout(const Duration(seconds: 15));
            if (rvRes.statusCode == 400 && rvRes.body.contains('CSRFTokenError')) {
              _csrfToken = null;
              await ensureCsrfToken();
              rvRes = await http
                  .post(Uri.parse('$baseUrl/api/method/frappe.desk.reportview.get'), headers: _headers, body: rvPayload)
                  .timeout(const Duration(seconds: 15));
            }
            if (rvRes.statusCode == 200) {
              fetched = parseList(_parseReportviewRows(jsonDecode(rvRes.body)));
            }
          } catch (e) {
            AppLogger.d('ApiService', 'Fetch territory infos (reportview) error: $e');
          }
        }
      }

      if (fetched.isNotEmpty) {
        _territoryInfos = fetched;
        _territoryInfosLoadedFromServer = true;
        await _writeToCache('territory_infos_cache.json', jsonEncode(fetched.map((t) => t.toJson()).toList()));
        return fetched;
      }
    }

    // Cache fallback (leaves _territoryInfosLoadedFromServer = false so next online fetch refreshes)
    final cached = await _readFromCache('territory_infos_cache.json');
    if (cached != null) {
      try {
        final List<dynamic> decoded = jsonDecode(cached);
        final list = decoded.map((e) => TerritoryInfo.fromJson(Map<String, dynamic>.from(e as Map))).toList();
        if (list.isNotEmpty) {
          _territoryInfos = list;
          return _territoryInfos;
        }
      } catch (_) {}
    }

    if (_territoryInfos.isNotEmpty) {
      return _territoryInfos;
    }

    // Offline cold-start fallback ONLY (never sets _territoryInfosLoadedFromServer = true)
    final fallback = [
      TerritoryInfo(name: 'BA1-01', territoryName: 'BA1-01', territoryManager: 'KC Casandra Enriquez (BA1-01)', parentTerritory: 'BA1 - SOUTH GMA/BACOLOD/ILOILO'),
      TerritoryInfo(name: 'BA2-05', territoryName: 'BA2-05', territoryManager: 'Ivy Marie Mateo (BA2-05)', parentTerritory: 'BA2 - WEST GMA'),
      TerritoryInfo(name: 'AD0101', territoryName: 'AD0101', territoryManager: 'GRAZIEL RIVO (AD0101)', parentTerritory: 'AD1 - GMA/NORTH LUZON/CENTRAL LUZON'),
      TerritoryInfo(name: 'AD0107', territoryName: 'AD0107', territoryManager: 'LOUIE GLENN MINABES (AD0107)', parentTerritory: 'AD0105 (COOR)'),
      TerritoryInfo(name: 'AD0110', territoryName: 'AD0110', territoryManager: 'JORGE MENGORIO (AD0110)', parentTerritory: 'AD2 - GMA/SOUTH LUZON'),
      TerritoryInfo(name: 'AA1ADC', territoryName: 'AA1ADC', territoryManager: 'MARY GRACE DIPASUPIL (ADC Samples PHSR AA - AA1ADC)', parentTerritory: 'Abbott Samples PHSR'),
      TerritoryInfo(name: 'RND02', territoryName: 'RND02', territoryManager: '', parentTerritory: 'Abbott Samples RND'),
      TerritoryInfo(name: 'RM101', territoryName: 'RM101', territoryManager: '', parentTerritory: 'RiteMed Territories'),
      TerritoryInfo(name: 'VIV-01', territoryName: 'VIV-01', territoryManager: '', parentTerritory: 'Vivaro Territories'),
      TerritoryInfo(name: 'CORE01', territoryName: 'CORE01', territoryManager: '', parentTerritory: 'All Territories'),
      TerritoryInfo(name: 'CORE02', territoryName: 'CORE02', territoryManager: '', parentTerritory: 'All Territories'),
    ];
    _territoryInfos = fallback;
    return fallback;
  }

  /// Get leaf territories filtered for a given program/branch
  List<TerritoryInfo> getLeafTerritoriesForProgram(String program) {
    if (_territoryInfos.isEmpty) {
      return [];
    }
    final pLower = program.toLowerCase().trim();
    final leaves = _territoryInfos.where((t) => !t.isGroup && t.name.isNotEmpty && t.name.toLowerCase() != 'all territories').toList();

    if (pLower.contains('bayer')) {
      final bayer = leaves.where((t) {
        final n = t.name.toUpperCase();
        final parent = (t.parentTerritory ?? '').toLowerCase();
        return n.startsWith('BA') || n.startsWith('BAS') || parent.contains('bayer') || parent.startsWith('ba');
      }).toList();
      if (bayer.isNotEmpty) return bayer;
    }

    if (pLower.contains('abbott diabetes') || pLower.contains('abbott dc') || pLower == 'adc') {
      final adc = leaves.where((t) {
        final n = t.name.toUpperCase();
        final parent = (t.parentTerritory ?? '').toLowerCase();
        return n.startsWith('AD') || parent.contains('abbott dc');
      }).toList();
      if (adc.isNotEmpty) return adc;
    }

    if (pLower.contains('phsr')) {
      final phsr = leaves.where((t) {
        final n = t.name.toUpperCase();
        final parent = (t.parentTerritory ?? '').toLowerCase();
        return n.startsWith('AA') || parent.contains('phsr');
      }).toList();
      if (phsr.isNotEmpty) return phsr;
    }

    if (pLower.contains('rnd')) {
      final rnd = leaves.where((t) {
        final n = t.name.toUpperCase();
        final parent = (t.parentTerritory ?? '').toLowerCase();
        return n.startsWith('RND') || parent.contains('rnd');
      }).toList();
      if (rnd.isNotEmpty) return rnd;
    }

    if (pLower.contains('ritemed') || pLower.contains('rtmd')) {
      final rm = leaves.where((t) {
        final n = t.name.toUpperCase();
        final parent = (t.parentTerritory ?? '').toLowerCase();
        final cprog = (t.customAccountOrProgram ?? '').toLowerCase();
        return n.startsWith('RM') || parent.contains('ritemed') || parent.contains('ngma') || parent.contains('sgma') || cprog.contains('rtmd') || cprog.contains('ritemed');
      }).toList();
      if (rm.isNotEmpty) return rm;
    }

    if (pLower.contains('vivaro')) {
      final viv = leaves.where((t) {
        final n = t.name.toUpperCase();
        final parent = (t.parentTerritory ?? '').toLowerCase();
        return n.startsWith('VIV') || parent.contains('vivaro');
      }).toList();
      if (viv.isNotEmpty) return viv;
    }

    if (pLower.contains('corenergy')) {
      final core = leaves.where((t) => t.name.toUpperCase().startsWith('CORE')).toList();
      if (core.isNotEmpty) return core;
    }

    if (pLower.contains('taisho')) {
      final tai = leaves.where((t) {
        final n = t.name.toUpperCase();
        final parent = (t.parentTerritory ?? '').toLowerCase();
        return n.startsWith('TAI') || n.startsWith('TP') || n.startsWith('TS') || parent.contains('taisho');
      }).toList();
      if (tai.isNotEmpty) return tai;
    }

    if (pLower.contains('fonterra')) {
      final fon = leaves.where((t) {
        final n = t.name.toUpperCase();
        final parent = (t.parentTerritory ?? '').toLowerCase();
        return n.startsWith('FON') || parent.contains('fonterra');
      }).toList();
      if (fon.isNotEmpty) return fon;
    }

    if (pLower.contains('biomerieux')) {
      final bio = leaves.where((t) {
        final n = t.name.toUpperCase();
        final parent = (t.parentTerritory ?? '').toLowerCase();
        return n.startsWith('BIO') || parent.contains('biomerieux');
      }).toList();
      if (bio.isNotEmpty) return bio;
    }

    if (pLower.contains('exeltis')) {
      final exe = leaves.where((t) {
        final n = t.name.toUpperCase();
        final parent = (t.parentTerritory ?? '').toLowerCase();
        return n.startsWith('EXE') || parent.contains('exeltis');
      }).toList();
      if (exe.isNotEmpty) return exe;
    }

    // Default to all leaf territories if program not specifically matched
    return leaves;
  }

  /// Get the assigned territory manager for a given territory code
  String getTerritoryManagerForTerritory(String territoryCode) {
    if (territoryCode.trim().isEmpty) return '';
    if (_territoryInfos.isEmpty) {
      fetchTerritoryInfos(); // fire-and-forget population
    }
    final match = _territoryInfos.firstWhere(
      (t) => t.name.toLowerCase() == territoryCode.toLowerCase().trim() || t.territoryName.toLowerCase() == territoryCode.toLowerCase().trim(),
      orElse: () => TerritoryInfo(name: territoryCode, territoryName: territoryCode, territoryManager: ''),
    );
    return match.territoryManager;
  }

  static const Set<String> _nonCodeParenTags = {
    'COOR', 'COORDINATOR', 'DSM', 'NSM', 'GM', 'BUM', 'SFE', 'ADMIN', 'MANAGER', 'MEDREP', 'MR',
  };

  static String _stripParenthetical(String raw) {
    return raw.replaceAll(RegExp(r'\([^)]*\)'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
  }

  static List<String> _tokenizePersonName(String raw) {
    const ignoreTokens = {'dr', 'mr', 'ms', 'mrs', 'jr', 'sr', 'ii', 'iii'};
    return _stripParenthetical(raw)
        .split(RegExp(r'[^a-z0-9]+'))
        .where((t) => t.length >= 2 && !ignoreTokens.contains(t))
        .toList();
  }

  static bool _matchesPersonName(String candidateRaw, String fullNameLower, List<String> nameTokens) {
    if (fullNameLower.isEmpty || candidateRaw.trim().isEmpty) return false;
    final cleanCand = _stripParenthetical(candidateRaw);
    if (cleanCand.isEmpty) return false;
    if (cleanCand == fullNameLower) return true;
    if (cleanCand.length >= 6 && fullNameLower.length >= 6) {
      if (cleanCand.contains(fullNameLower) || fullNameLower.contains(cleanCand)) {
        return true;
      }
    }
    if (nameTokens.length >= 2) {
      final candTokenSet = _tokenizePersonName(cleanCand).toSet();
      final exactHits = nameTokens.where((tok) => candTokenSet.contains(tok)).length;
      if (exactHits >= 2) return true;
    }
    return false;
  }

  static String? _extractCodeFromSalesPersonName(String spName) {
    final trimmed = spName.trim();
    if (trimmed.isEmpty) return null;
    final match = RegExp(r'\(([^)]+)\)').firstMatch(trimmed);
    if (match != null) {
      var inner = match.group(1)!.trim();
      if (inner.contains(' - ')) {
        inner = inner.split(' - ').last.trim();
      }
      final upper = inner.toUpperCase();
      if (upper.isNotEmpty && !_nonCodeParenTags.contains(upper)) {
        return upper;
      }
      // Handle patterns like "AD0105 (COOR)" where the code precedes the parenthetical tag
      final prefix = trimmed.substring(0, match.start).trim().toUpperCase();
      if (prefix.isNotEmpty && RegExp(r'^[A-Z0-9][A-Z0-9\-]*$').hasMatch(prefix)) {
        return prefix;
      }
    }
    return null;
  }

  ({Set<String> territoryCodes, Set<String> salesPersonNamesLower}) _resolveSalesPersonScope({
    required bool includeDescendants,
  }) {
    final Set<String> codes = {};
    final Set<String> spNamesLower = {};
    if (_salesPersons.isEmpty) {
      return (territoryCodes: codes, salesPersonNamesLower: spNamesLower);
    }

    final empIdLower = (employeeId ?? '').trim().toLowerCase();
    final fullNameLower = _stripParenthetical(loggedInFullName ?? '');
    final nameTokens = _tokenizePersonName(fullNameLower);

    final List<String> queue = [];
    final Set<String> visitedSp = {};

    for (final sp in _salesPersons) {
      final spName = (sp['name'] ?? sp['sales_person_name'] ?? '').toString().trim();
      final spDisplay = (sp['sales_person_name'] ?? sp['name'] ?? '').toString().trim();
      final spEmp = (sp['employee'] ?? '').toString().trim().toLowerCase();
      if (spName.isEmpty) continue;

      bool matched = false;
      if (empIdLower.isNotEmpty && spEmp.isNotEmpty && spEmp == empIdLower) {
        matched = true;
      } else if (_matchesPersonName(spDisplay, fullNameLower, nameTokens) ||
          _matchesPersonName(spName, fullNameLower, nameTokens)) {
        matched = true;
      }

      if (matched) {
        final key = spName.toLowerCase();
        if (visitedSp.add(key)) {
          queue.add(spName);
        }
      }
    }

    if (includeDescendants && queue.isNotEmpty) {
      final Map<String, List<String>> childrenByParent = {};
      for (final sp in _salesPersons) {
        final spName = (sp['name'] ?? sp['sales_person_name'] ?? '').toString().trim();
        final parent = (sp['parent_sales_person'] ?? '').toString().trim().toLowerCase();
        if (spName.isNotEmpty && parent.isNotEmpty) {
          childrenByParent.putIfAbsent(parent, () => []).add(spName);
        }
      }

      var idx = 0;
      while (idx < queue.length) {
        final curr = queue[idx++];
        final children = childrenByParent[curr.toLowerCase()] ?? const [];
        for (final child in children) {
          if (visitedSp.add(child.toLowerCase())) {
            queue.add(child);
          }
        }
      }
    }

    for (final spName in queue) {
      spNamesLower.add(spName.toLowerCase());
      final cleanSp = _stripParenthetical(spName);
      if (cleanSp.isNotEmpty) spNamesLower.add(cleanSp);

      final code = _extractCodeFromSalesPersonName(spName);
      if (code != null && code.isNotEmpty) {
        codes.add(code);
      }

      final spTokens = _tokenizePersonName(spName);
      for (final t in _territoryInfos) {
        final tm = t.territoryManager.trim();
        if (tm.isEmpty) continue;
        if (tm.toLowerCase() == spName.toLowerCase() ||
            (cleanSp.isNotEmpty && _matchesPersonName(tm, cleanSp, spTokens))) {
          final tKey = t.name.trim().toUpperCase();
          if (tKey.isNotEmpty) codes.add(tKey);
        }
      }
    }

    return (territoryCodes: codes, salesPersonNamesLower: spNamesLower);
  }

  /// Get all territory codes managed by the logged-in user (DSM / Coordinator / NSM / GM)
  /// Returns UPPERCASE normalized territory codes. Returns empty set if Admin/SFE (unrestricted).
  Set<String> getManagedTerritoryCodes() {
    if (isAdmin || isSfe) return {}; // Admin and SFE have unrestricted global access
    final email = (loggedInEmail ?? '').trim().toLowerCase();
    final fullNameLower = _stripParenthetical(loggedInFullName ?? '');
    final nameTokens = _tokenizePersonName(fullNameLower);

    // 1. Find root territories directly assigned to this manager in live Territory tree
    final Set<String> roots = {};
    for (final t in _territoryInfos) {
      final uid = (t.customUserId ?? '').trim().toLowerCase();
      final tm = t.territoryManager.trim();
      final tNameUpper = t.name.trim().toUpperCase();
      if (tNameUpper.isEmpty) continue;

      bool isMatch = false;
      if (email.isNotEmpty && uid.isNotEmpty && uid == email) {
        isMatch = true;
      } else if (_matchesPersonName(tm, fullNameLower, nameTokens)) {
        isMatch = true;
      }

      if (isMatch) {
        roots.add(tNameUpper);
      }
    }

    // 2. Also incorporate Sales Person hierarchy (handles territories without custom_user_id)
    final spScope = _resolveSalesPersonScope(includeDescendants: true);
    roots.addAll(spScope.territoryCodes);

    // 3. Offline cold-start fallback ONLY when live Territory & Sales Person trees yielded zero roots
    if (roots.isEmpty) {
      if (email == 'rbviray@profinsights.biz') {
        roots.addAll(['BA1', 'BA1 - SOUTH GMA/BACOLOD/ILOILO']);
      } else if (email == 'mscarisma@profinsights.biz') {
        roots.addAll(['BA2', 'BA2 - NORTH EAST GMA']);
      } else if (email == 'ginlorcullo@profinsights.biz') {
        roots.addAll(['BA2', 'BA2 - WEST GMA']);
      } else if (email == 'cmrinon@profinsights.biz') {
        roots.addAll(['BA3', 'BA3 - SOUTH LUZON | CDO']);
      } else if (email == 'rlbanasihan@profinsights.biz') {
        roots.addAll(['AD1', 'AD1 - GMA/NORTH LUZON/CENTRAL LUZON']);
      } else if (email == 'admendoza@profinsights.biz') {
        roots.addAll(['AD2', 'AD2 - GMA/SOUTH LUZON']);
      } else if (email == 'syucaran@profinsights.biz') {
        roots.addAll(['AD0105', 'AD0105 (COOR)']);
      } else if (email == 'dbdelossantos@profinsights.biz') {
        roots.add('NGMA/NLZ/VIZ');
      }
    }

    if (roots.isEmpty) return {};

    // 4. Recursive BFS across _territoryInfos (handles arbitrary depth: GM -> DSM -> COOR -> MedRep)
    final Map<String, List<TerritoryInfo>> childrenByParent = {};
    final Map<String, TerritoryInfo> byKey = {};
    for (final t in _territoryInfos) {
      final nameKey = t.name.trim().toUpperCase();
      final labelKey = t.territoryName.trim().toUpperCase();
      if (nameKey.isNotEmpty) byKey[nameKey] = t;
      if (labelKey.isNotEmpty) byKey.putIfAbsent(labelKey, () => t);
      final parentKey = (t.parentTerritory ?? '').trim().toUpperCase();
      if (parentKey.isNotEmpty) {
        childrenByParent.putIfAbsent(parentKey, () => []).add(t);
      }
    }

    final Set<String> allManaged = {};
    final List<String> bfsQueue = [];

    void enqueueKey(String key) {
      final k = key.trim().toUpperCase();
      if (k.isNotEmpty && allManaged.add(k)) {
        bfsQueue.add(k);
      }
    }

    for (final root in roots) {
      enqueueKey(root);
      final matchedNode = byKey[root];
      if (matchedNode != null) {
        enqueueKey(matchedNode.name);
        if (matchedNode.territoryName.trim().toUpperCase() != 'ALL TERRITORIES') {
          enqueueKey(matchedNode.territoryName);
        }
      }
    }

    var idx = 0;
    while (idx < bfsQueue.length) {
      final current = bfsQueue[idx++];

      // Direct parent_territory children
      final children = childrenByParent[current] ?? const [];
      for (final child in children) {
        enqueueKey(child.name);
        if (child.territoryName.trim().toUpperCase() != 'ALL TERRITORIES') {
          enqueueKey(child.territoryName);
        }
      }

      // District code prefix match with mandatory hyphen (e.g. BA1 -> BA1-01..03, never AD1 -> AD0101)
      // Only expand prefix for group / descriptive district roots (never expand upward from a leaf like BA1-01)
      final currentNode = byKey[current];
      final bool isDescriptiveOrGroup = (currentNode?.isGroup ?? false) || current.contains(' ') || !current.contains('-');
      if (isDescriptiveOrGroup) {
        final codePrefix = current.split(RegExp(r'[\s\-]+')).first.toUpperCase();
        if (RegExp(r'^[A-Z]{2,4}\d+$').hasMatch(codePrefix)) {
          enqueueKey(codePrefix);
          for (final t in _territoryInfos) {
            final tUpper = t.name.trim().toUpperCase();
            if (tUpper == codePrefix ||
                tUpper.startsWith('$codePrefix-') ||
                tUpper.startsWith('$codePrefix ')) {
              enqueueKey(tUpper);
            }
          }
        }
      }
    }

    return allManaged;
  }

  /// Get exact territory code(s) assigned to the current user (UPPERCASE normalized).
  /// - Admin / SFE: returns empty set (unrestricted).
  /// - Manager (DSM/COOR/NSM/GM): returns full managed district subtree via getManagedTerritoryCodes().
  /// - MedRep: returns ONLY her directly held territory code(s) (never sibling territories in the district).
  Set<String> getAssignedTerritoryCodesForCurrentUser() {
    if (isAdmin || isSfe) return {};
    if (isManager) return getManagedTerritoryCodes();

    final email = (loggedInEmail ?? '').trim().toLowerCase();
    final fullNameLower = _stripParenthetical(loggedInFullName ?? '');
    final nameTokens = _tokenizePersonName(fullNameLower);

    final Set<String> exactUidMatches = {};
    final Set<String> exactUidNonGroup = {};

    // 1. Highest priority: custom_user_id on Territory (authoritative SFE Reconfiguration link)
    if (email.isNotEmpty) {
      for (final t in _territoryInfos) {
        final uid = (t.customUserId ?? '').trim().toLowerCase();
        final tUpper = t.name.trim().toUpperCase();
        if (tUpper.isEmpty || uid.isEmpty) continue;
        if (uid == email) {
          exactUidMatches.add(tUpper);
          if (!t.isGroup) exactUidNonGroup.add(tUpper);
        }
      }
    }
    if (exactUidNonGroup.isNotEmpty) return exactUidNonGroup;

    final Set<String> repCodes = Set<String>.from(exactUidMatches);

    // 2. Sales Person own record (NEVER includes descendants for a MedRep)
    final spScope = _resolveSalesPersonScope(includeDescendants: false);
    repCodes.addAll(spScope.territoryCodes);

    // 3. Non-group Territory matching territory_manager name (only if no direct custom_user_id match)
    if (repCodes.isEmpty && fullNameLower.isNotEmpty) {
      for (final t in _territoryInfos) {
        if (t.isGroup) continue;
        if (_matchesPersonName(t.territoryManager, fullNameLower, nameTokens)) {
          final tUpper = t.name.trim().toUpperCase();
          if (tUpper.isNotEmpty) repCodes.add(tUpper);
        }
      }
    }

    return repCodes;
  }

  /// Strict identity check for ownership matching (handles uppercased HcpAccount.userId safely,
  /// avoids loose substring collisions).
  bool matchesCurrentUserIdentity({String? email, String? salesPerson}) {
    final myEmail = (loggedInEmail ?? '').trim().toLowerCase();
    final candEmail = (email ?? '').trim().toLowerCase();

    if (myEmail.isNotEmpty && candEmail.isNotEmpty) {
      if (candEmail == myEmail) return true;
      // Allow bare-username match ONLY when one side has no '@' and exact local-part matches (len >= 3)
      final myHasAt = myEmail.contains('@');
      final candHasAt = candEmail.contains('@');
      if (myHasAt != candHasAt) {
        final myLocal = myHasAt ? myEmail.split('@').first : myEmail;
        final candLocal = candHasAt ? candEmail.split('@').first : candEmail;
        if (myLocal.length >= 3 && myLocal == candLocal) return true;
      }
    }

    final fullNameLower = _stripParenthetical(loggedInFullName ?? '');
    if (fullNameLower.isNotEmpty && (salesPerson ?? '').trim().isNotEmpty) {
      final nameTokens = _tokenizePersonName(fullNameLower);
      if (_matchesPersonName(salesPerson!, fullNameLower, nameTokens)) {
        return true;
      }
    }

    return false;
  }

  bool _matchesManagedSubordinateSalesPerson(String? salesPerson, Set<String> managedTerrs) {
    final spRaw = (salesPerson ?? '').trim();
    if (spRaw.isEmpty) return false;

    final spScope = _resolveSalesPersonScope(includeDescendants: true);
    final spClean = _stripParenthetical(spRaw);
    if (spScope.salesPersonNamesLower.contains(spRaw.toLowerCase()) ||
        (spClean.isNotEmpty && spScope.salesPersonNamesLower.contains(spClean))) {
      return true;
    }

    // Check if salesPerson matches any territoryManager inside managedTerrs
    if (managedTerrs.isNotEmpty) {
      final spTokens = _tokenizePersonName(spRaw);
      for (final t in _territoryInfos) {
        if (!managedTerrs.contains(t.name.trim().toUpperCase())) continue;
        if (t.territoryManager.trim().isNotEmpty &&
            _matchesPersonName(t.territoryManager, spClean, spTokens)) {
          return true;
        }
      }
    }
    return false;
  }

  /// Canonical access check for HCP Account (Masterlist per Program) across all roles:
  /// - Admin / SFE: unrestricted access.
  /// - DSM / NSM / GM (isManager): strictly restricted to managed district subtree (fail-closed).
  /// - MedRep (isMedRep): strictly restricted to her specific assigned territory/doctors (fail-closed).
  bool canCurrentUserAccessAccount(HcpAccount acc) {
    if (isAdmin || isSfe) return true;

    final accTerr = (acc.territory ?? '').trim().toUpperCase();

    if (isManager) {
      final managedTerrs = getManagedTerritoryCodes();
      if (accTerr.isNotEmpty && managedTerrs.isNotEmpty) {
        return managedTerrs.contains(accTerr);
      }
      if (matchesCurrentUserIdentity(email: acc.userId, salesPerson: acc.salesPerson)) {
        return true;
      }
      return _matchesManagedSubordinateSalesPerson(acc.salesPerson, managedTerrs);
    }

    // MedRep strict isolation
    final repTerrs = getAssignedTerritoryCodesForCurrentUser();
    if (accTerr.isNotEmpty && repTerrs.isNotEmpty) {
      return repTerrs.contains(accTerr);
    }
    return matchesCurrentUserIdentity(email: acc.userId, salesPerson: acc.salesPerson);
  }

  /// Canonical Submitted Institutions list for the Institution Submission window (`All`, `Pending Approval`,
  /// `Pending DSM Approval`, `Approved`, and `Rejected` cards):
  /// - Strictly excludes all ~1,328 baseline ERPNext masterlist imports (those live in Institution Directory).
  /// - Returns ONLY Step 2 / user-submitted institution proposals across all statuses, scoped to the current
  ///   user (MedRep), managed district subtree (DSM/Manager), or global review queue (Admin/SFE).
  List<Institution> getSubmittedInstitutionsForCurrentUser(List<Institution> allInstitutions) {
    final userProg = selectedProgram.trim();
    final bool hasScopedProg = userProg.isNotEmpty && userProg.toLowerCase() != 'all';
    final managedTerrs = isManager && !isAdmin && !isSfe ? getManagedTerritoryCodes() : const <String>{};
    final repTerrs = isMedRep ? getAssignedTerritoryCodesForCurrentUser() : const <String>{};

    bool matchesProgramOrEmpty(String? instProg) {
      final p = (instProg ?? '').trim();
      if (!hasScopedProg || p.isEmpty) return true;
      return LocationResolver.isSameProgram(p, userProg);
    }

    bool submittedByCurrentUser(Institution inst) {
      if (matchesCurrentUserIdentity(
        email: inst.submittedByEmail ?? inst.owner,
        salesPerson: inst.submittedBy ?? inst.owner,
      )) {
        return true;
      }
      for (final entry in inst.auditTrail) {
        final act = entry.action.trim().toLowerCase();
        if (act.contains('proposal') || act.contains('resubmit') || act.contains('submit')) {
          if (matchesCurrentUserIdentity(email: entry.user, salesPerson: entry.user)) {
            return true;
          }
        }
      }
      return false;
    }

    bool matchesManagedSubordinateEmail(Institution inst) {
      if (managedTerrs.isEmpty) return false;
      final candidates = <String>{
        if ((inst.submittedByEmail ?? '').trim().isNotEmpty) inst.submittedByEmail!.trim().toLowerCase(),
        if ((inst.owner ?? '').trim().isNotEmpty) inst.owner!.trim().toLowerCase(),
      };
      if (candidates.isEmpty) return false;
      for (final t in _territoryInfos) {
        if (!managedTerrs.contains(t.name.trim().toUpperCase())) continue;
        final tUid = (t.customUserId ?? '').trim().toLowerCase();
        if (tUid.isNotEmpty && candidates.contains(tUid)) {
          return true;
        }
      }
      return false;
    }

    bool linkedToAccessibleSubmissionOrAccount(Institution inst) {
      final instIdLower = inst.name.trim().toLowerCase();
      final instNameLower = inst.institutionName.trim().toLowerCase();
      if (instIdLower.isEmpty && instNameLower.isEmpty) return false;

      bool matchesWp(String? rawWp) {
        final wp = (rawWp ?? '').trim().toLowerCase();
        if (wp.isEmpty) return false;
        return (instIdLower.isNotEmpty && wp == instIdLower) ||
            (instNameLower.isNotEmpty && wp == instNameLower);
      }

      for (final sub in _cachedSubmissions) {
        if (hasScopedProg && !LocationResolver.isSameProgram(sub.accountOrProgram, userProg)) {
          continue;
        }
        if (!canCurrentUserAccessSubmission(sub)) continue;
        final hitsSub = sub.workplaces.any((w) => matchesWp(w.hcpWorkplace) || matchesWp(w.workplaceName));
        if (hitsSub) return true;
      }

      for (final acc in _cachedHcpAccounts) {
        if (hasScopedProg && !LocationResolver.isSameProgram(acc.accountOrProgram, userProg)) {
          continue;
        }
        if (!canCurrentUserAccessAccount(acc)) continue;
        if (matchesWp(acc.workplaceId) || acc.workplaces.any((w) => matchesWp(w.hcpWorkplace))) {
          return true;
        }
      }
      return false;
    }

    return allInstitutions.where((inst) {
      // Strictly user-submitted / Step 2 proposals (NEVER the ~1,328 baseline masterlist imports)
      if (!inst.isUserSubmittedProposal) return false;

      // Global Admin / SFE: see all user-submitted institutions across statuses (excluding baseline 1,328)
      // If Admin/SFE explicitly holds a field branch/program, or submitted directly, honor that scope cleanly
      if (isAdmin || isSfe) {
        final branchLower = (employeeBranch ?? '').trim().toLowerCase();
        final isGlobalBranch = branchLower.isEmpty ||
            branchLower.contains('head office') ||
            branchLower.contains('sfe') ||
            branchLower.contains('it') ||
            branchLower.contains('admin') ||
            branchLower.contains('operations') ||
            branchLower.contains('corporate');
        if (isGlobalBranch) return true;
        if (submittedByCurrentUser(inst)) return true;
        return matchesProgramOrEmpty(inst.program);
      }

      // Direct submitter match (MedRep or DSM who proposed this institution)
      if (submittedByCurrentUser(inst)) {
        return true;
      }

      final instTerrUpper = (inst.territory ?? '').trim().toUpperCase();

      if (isManager) {
        // DSM / Coordinator / NSM / GM: strictly submissions within their managed district & program
        if (instTerrUpper.isNotEmpty && managedTerrs.isNotEmpty) {
          return managedTerrs.contains(instTerrUpper) && matchesProgramOrEmpty(inst.program);
        }
        if (managedTerrs.isNotEmpty) {
          if (matchesManagedSubordinateEmail(inst) && matchesProgramOrEmpty(inst.program)) {
            return true;
          }
          if (_matchesManagedSubordinateSalesPerson(inst.submittedBy ?? inst.owner, managedTerrs) &&
              matchesProgramOrEmpty(inst.program)) {
            return true;
          }
          return linkedToAccessibleSubmissionOrAccount(inst);
        }
        // Cold-start fallback only when territory tree has not loaded any managed nodes
        if ((inst.program ?? '').trim().isNotEmpty && hasScopedProg) {
          return LocationResolver.isSameProgram(inst.program, userProg);
        }
        return linkedToAccessibleSubmissionOrAccount(inst);
      }

      // MedRep: strictly own submitted institutions (by submitter, assigned territory, or unattributed linked submission)
      if (instTerrUpper.isNotEmpty && repTerrs.isNotEmpty) {
        return repTerrs.contains(instTerrUpper) && matchesProgramOrEmpty(inst.program);
      }
      // Do not pull in another MedRep's explicit submission simply because a doctor references the same workplace
      const genericOwners = {'', 'administrator', 'guest', 'system', 'medrep', 'user'};
      final explicitEmail = (inst.submittedByEmail ?? '').trim().toLowerCase();
      final explicitOwner = (inst.owner ?? '').trim().toLowerCase();
      final explicitName = (inst.submittedBy ?? '').trim().toLowerCase();
      final hasExplicitForeignSubmitter =
          (explicitEmail.isNotEmpty && !genericOwners.contains(explicitEmail)) ||
          (explicitOwner.isNotEmpty && explicitOwner.contains('@') && !genericOwners.contains(explicitOwner)) ||
          (explicitName.isNotEmpty && !genericOwners.contains(explicitName));
      if (hasExplicitForeignSubmitter) {
        return false;
      }
      return linkedToAccessibleSubmissionOrAccount(inst);
    }).toList();
  }

  /// Canonical Approved Institutions list for the Institution Submission `Approved` card:
  /// - Excludes all ~1,328 baseline ERPNext masterlist imports (those belong ONLY in Institution Directory).
  /// - Returns ONLY approved user-submitted institutions belonging to the current user / account / program.
  List<Institution> getApprovedSubmittedInstitutionsForCurrentUser(List<Institution> allInstitutions) {
    return getSubmittedInstitutionsForCurrentUser(allInstitutions)
        .where((inst) => inst.isApproved)
        .toList();
  }

  /// Pick first non-empty email identifier from a submission
  static String primarySubmissionEmail(HcpProfileSubmission sub) {
    for (final candidate in [sub.medrepEmail, sub.userId, sub.owner]) {
      final cleaned = (candidate ?? '').trim();
      if (cleaned.isNotEmpty) return cleaned;
    }
    return '';
  }

  /// Canonical access check for HCP Profile Submission across all roles:
  /// - Admin / SFE: unrestricted access (optional personal filter handled in UI).
  /// - DSM / NSM / GM (isManager): strictly restricted to managed district subtree (fail-closed).
  /// - MedRep (isMedRep): strictly restricted to her specific assigned territory/own submissions (fail-closed).
  bool canCurrentUserAccessSubmission(HcpProfileSubmission sub) {
    if (isAdmin || isSfe) return true;

    final subTerr = (sub.territory ?? '').trim().toUpperCase();
    final bestEmail = primarySubmissionEmail(sub);

    if (isManager) {
      final managedTerrs = getManagedTerritoryCodes();
      if (subTerr.isNotEmpty && managedTerrs.isNotEmpty) {
        return managedTerrs.contains(subTerr);
      }
      if (matchesCurrentUserIdentity(email: bestEmail, salesPerson: sub.salesPerson)) {
        return true;
      }
      return _matchesManagedSubordinateSalesPerson(sub.salesPerson, managedTerrs);
    }

    // MedRep strict isolation
    final repTerrs = getAssignedTerritoryCodesForCurrentUser();
    if (subTerr.isNotEmpty && repTerrs.isNotEmpty) {
      return repTerrs.contains(subTerr);
    }
    return matchesCurrentUserIdentity(email: bestEmail, salesPerson: sub.salesPerson);
  }

  /// Dynamically resolve the accurate Territory Code and Territory Manager for a user and program.
  /// Strictly respects DSM/DM group territories (e.g. BA1, BA2) and never transfers a user's
  /// submission to another district (e.g. BA1 -> BA2).
  Future<ResolvedTerritory> resolveUserTerritory({
    String? userEmail,
    String? userName,
    String? program,
    String? currentTerritory,
    String? currentSalesPerson,
  }) async {
    if (_territoryInfos.isEmpty) {
      await fetchTerritoryInfos();
    }
    if (_salesPersons.isEmpty) {
      await fetchSalesPersons();
    }

    final currentLoggedInEmail = (loggedInEmail ?? '').trim().toLowerCase();
    final effectiveEmail = (userEmail != null && userEmail.trim().isNotEmpty)
        ? userEmail.trim().toLowerCase()
        : currentLoggedInEmail;
    final bool isForCurrentUser = effectiveEmail.isEmpty || effectiveEmail == currentLoggedInEmail;

    // Only default to logged-in user's name/employeeId when resolving for the logged-in user himself
    // (prevents an approving Admin/SFE/DSM from overwriting a submitting user's territory!)
    String effectiveName = (userName != null && userName.trim().isNotEmpty)
        ? userName.trim()
        : (isForCurrentUser ? (loggedInFullName ?? '').trim() : '');

    String empId = isForCurrentUser ? (employeeId ?? '').trim() : '';
    if (effectiveEmail.isNotEmpty && (effectiveName.isEmpty || empId.isEmpty)) {
      final empDoc = await fetchEmployeeDesignation(effectiveEmail);
      if (empDoc != null) {
        if (empDoc['employee_name'] != null && effectiveName.isEmpty) {
          effectiveName = empDoc['employee_name'].toString().trim();
        }
        if (empDoc['name'] != null && empId.isEmpty) {
          empId = empDoc['name'].toString().trim();
        }
      }
    }

    final effectiveProgram = (program != null && program.trim().isNotEmpty)
        ? program.trim()
        : selectedProgram;
    final effectiveNameLower = _stripParenthetical(effectiveName);
    final effectiveNameTokens = _tokenizePersonName(effectiveNameLower);

    // Helper: match a code (like "BA1" or "BA1-01") against _territoryInfos (including DSM group nodes!)
    TerritoryInfo? findTerritoryByCode(String code) {
      final codeUpper = code.trim().toUpperCase();
      if (codeUpper.isEmpty) return null;
      for (final t in _territoryInfos) {
        if (t.name.trim().toUpperCase() == codeUpper ||
            t.territoryName.trim().toUpperCase() == codeUpper) {
          return t;
        }
      }
      // Match descriptive district name starting with "$codeUpper -" (e.g. "BA1 - SOUTH GMA/...")
      for (final t in _territoryInfos) {
        final tUpper = t.name.trim().toUpperCase();
        if (tUpper.startsWith('$codeUpper ') || tUpper.startsWith('$codeUpper-')) {
          if (t.isGroup || tUpper.startsWith('$codeUpper ')) {
            return t;
          }
        }
      }
      return null;
    }

    // Helper: resolve a TerritoryInfo from a matched Sales Person record
    ResolvedTerritory? resolveFromSalesPerson(Map<String, dynamic> sp) {
      final spName = (sp['name'] ?? sp['sales_person_name'] ?? '').toString().trim();
      if (spName.isEmpty) return null;
      final extractedCode = _extractCodeFromSalesPersonName(spName);
      if (extractedCode != null && extractedCode.isNotEmpty) {
        final tInfo = findTerritoryByCode(extractedCode);
        if (tInfo != null) {
          return ResolvedTerritory(
            territoryCode: tInfo.name,
            territoryName: tInfo.territoryName,
            territoryManager: tInfo.territoryManager.isNotEmpty ? tInfo.territoryManager : spName,
          );
        }
        return ResolvedTerritory(
          territoryCode: extractedCode,
          territoryName: extractedCode,
          territoryManager: spName,
        );
      }
      // No parenthetical code on Sales Person (e.g. "Raymond Viray" or "Raymond Viray (DSM)") ->
      // match Territory.territoryManager (non-group first, then group node like BA1)
      final spClean = _stripParenthetical(spName);
      final spTokens = _tokenizePersonName(spClean);
      for (final includeGroups in [false, true]) {
        for (final t in _territoryInfos) {
          if (t.isGroup != includeGroups) continue;
          if (_matchesPersonName(t.territoryManager, spClean, spTokens)) {
            return ResolvedTerritory(
              territoryCode: t.name,
              territoryName: t.territoryName,
              territoryManager: t.territoryManager.isNotEmpty ? t.territoryManager : spName,
            );
          }
        }
      }
      return null;
    }

    // 0. Direct match via custom_user_id and custom_account_or_program on Territory (leaf OR DSM group)
    if (effectiveEmail.isNotEmpty) {
      final tByEmailAndProg = _territoryInfos.firstWhere(
        (t) => (t.customUserId ?? '').trim().toLowerCase() == effectiveEmail &&
               (t.customAccountOrProgram != null &&
                   t.customAccountOrProgram!.trim().isNotEmpty &&
                   LocationResolver.isSameProgram(t.customAccountOrProgram, effectiveProgram)),
        orElse: () => _territoryInfos.firstWhere(
          (t) => (t.customUserId ?? '').trim().toLowerCase() == effectiveEmail,
          orElse: () => TerritoryInfo(name: '', territoryName: '', territoryManager: ''),
        ),
      );
      if (tByEmailAndProg.name.isNotEmpty) {
        return ResolvedTerritory(
          territoryCode: tByEmailAndProg.name,
          territoryName: tByEmailAndProg.territoryName,
          territoryManager: tByEmailAndProg.territoryManager.isNotEmpty ? tByEmailAndProg.territoryManager : effectiveName,
        );
      }
    }

    // 1. Check Sales Person records by linked Employee ID
    if (empId.isNotEmpty) {
      final spByEmp = _salesPersons.firstWhere(
        (sp) => sp['employee']?.toString().trim().toLowerCase() == empId.toLowerCase(),
        orElse: () => <String, dynamic>{},
      );
      if (spByEmp.isNotEmpty) {
        final resolved = resolveFromSalesPerson(spByEmp);
        if (resolved != null) return resolved;
      }
    }

    // 2. Check Sales Person records and Territory.territoryManager by User Full Name
    if (effectiveNameLower.isNotEmpty) {
      for (final sp in _salesPersons) {
        final spName = (sp['name'] ?? sp['sales_person_name'] ?? '').toString().trim();
        final spDisplay = (sp['sales_person_name'] ?? sp['name'] ?? '').toString().trim();
        if (_matchesPersonName(spDisplay, effectiveNameLower, effectiveNameTokens) ||
            _matchesPersonName(spName, effectiveNameLower, effectiveNameTokens)) {
          final resolved = resolveFromSalesPerson(sp);
          if (resolved != null) return resolved;
        }
      }

      // Check Territory records where territory_manager matches effectiveName:
      // Prefer non-group leaf first (MedRep), then group district root (DSM/DM like BA1, BA2)
      for (final includeGroups in [false, true]) {
        for (final t in _territoryInfos) {
          if (t.isGroup != includeGroups) continue;
          if (_matchesPersonName(t.territoryManager, effectiveNameLower, effectiveNameTokens)) {
            return ResolvedTerritory(
              territoryCode: t.name,
              territoryName: t.territoryName,
              territoryManager: t.territoryManager.isNotEmpty ? t.territoryManager : effectiveName,
            );
          }
        }
      }
    }

    // 2.5 DSM / District Root Scope Resolution (ensures DSMs like BA1 rbviray NEVER fall into BA2)
    final Set<String> allowedUserScope = (isForCurrentUser && !isAdmin && !isSfe)
        ? getAssignedTerritoryCodesForCurrentUser()
        : const <String>{};

    if (isForCurrentUser && isManager && !isAdmin && !isSfe && allowedUserScope.isNotEmpty) {
      // Pick the DSM's own district root node from _territoryInfos (group node preferred)
      TerritoryInfo? matchedRoot;
      for (final t in _territoryInfos) {
        if (t.isGroup && allowedUserScope.contains(t.name.trim().toUpperCase())) {
          matchedRoot = t;
          break;
        }
      }
      matchedRoot ??= _territoryInfos.firstWhere(
        (t) => allowedUserScope.contains(t.name.trim().toUpperCase()),
        orElse: () => TerritoryInfo(name: '', territoryName: '', territoryManager: ''),
      );
      if (matchedRoot.name.isNotEmpty) {
        return ResolvedTerritory(
          territoryCode: matchedRoot.name,
          territoryName: matchedRoot.territoryName,
          territoryManager: effectiveName.isNotEmpty
              ? effectiveName
              : (matchedRoot.territoryManager.isNotEmpty ? matchedRoot.territoryManager : matchedRoot.name),
        );
      }
      final fallbackDistrict = allowedUserScope.first;
      return ResolvedTerritory(
        territoryCode: fallbackDistrict,
        territoryName: fallbackDistrict,
        territoryManager: effectiveName.isNotEmpty ? effectiveName : fallbackDistrict,
      );
    }

    // 2.6 Known DSM email fallback (even when approving another DSM's submission offline)
    if (effectiveEmail.isNotEmpty) {
      const dsmEmailRoots = <String, String>{
        'rbviray@profinsights.biz': 'BA1',
        'mscarisma@profinsights.biz': 'BA2',
        'cmrinon@profinsights.biz': 'BA3',
        'rlbanasihan@profinsights.biz': 'AD1',
        'admendoza@profinsights.biz': 'AD2',
        'syucaran@profinsights.biz': 'AD0105',
      };
      final mappedCode = dsmEmailRoots[effectiveEmail];
      if (mappedCode != null) {
        final tInfo = findTerritoryByCode(mappedCode);
        return ResolvedTerritory(
          territoryCode: tInfo?.name ?? mappedCode,
          territoryName: tInfo?.territoryName ?? mappedCode,
          territoryManager: effectiveName.isNotEmpty
              ? effectiveName
              : (tInfo != null && tInfo.territoryManager.isNotEmpty ? tInfo.territoryManager : mappedCode),
        );
      }
    }

    // 3. Check existing territory from submission/account (INCLUDING valid DSM group territories like BA1)
    if (currentTerritory != null && currentTerritory.trim().isNotEmpty) {
      final cCode = currentTerritory.trim();
      final cCodeUpper = cCode.toUpperCase();
      final pLower = effectiveProgram.toLowerCase();
      final isAbbottProg = pLower.contains('abbott');

      // Detect if currentTerritory was a stale default bug (AD0110 on any non-Abbott program)
      // or outside the current user's district/territory scope
      final bool isStaleDefault = (cCodeUpper == 'AD0110' && !isAbbottProg) ||
          cCodeUpper == 'ALL TERRITORIES';
      final bool violatesUserScope = allowedUserScope.isNotEmpty && !allowedUserScope.contains(cCodeUpper);

      if (!isStaleDefault && !violatesUserScope) {
        final matched = findTerritoryByCode(cCode);
        if (matched != null && matched.name.isNotEmpty) {
          final mgr = (currentSalesPerson != null &&
                  currentSalesPerson.trim().isNotEmpty &&
                  currentSalesPerson.trim() != 'Jorge Mengorio')
              ? currentSalesPerson.trim()
              : (matched.territoryManager.isNotEmpty ? matched.territoryManager : effectiveName);
          return ResolvedTerritory(
            territoryCode: matched.name,
            territoryName: matched.territoryName,
            territoryManager: mgr.isNotEmpty ? mgr : effectiveName,
          );
        }
        // Preserve explicit non-stale currentTerritory if _territoryInfos wasn't fully loaded
        return ResolvedTerritory(
          territoryCode: cCode,
          territoryName: cCode,
          territoryManager: (currentSalesPerson != null && currentSalesPerson.trim().isNotEmpty)
              ? currentSalesPerson.trim()
              : effectiveName,
        );
      }
    }

    // 4. Fallback by Program Branch — strictly bounded by allowedUserScope so BA1 can NEVER fall into BA2!
    final progLeaves = getLeafTerritoriesForProgram(effectiveProgram);
    if (allowedUserScope.isNotEmpty) {
      final scopedLeaves = progLeaves.where((t) => allowedUserScope.contains(t.name.trim().toUpperCase())).toList();
      if (scopedLeaves.isNotEmpty) {
        final firstScoped = scopedLeaves.first;
        return ResolvedTerritory(
          territoryCode: firstScoped.name,
          territoryName: firstScoped.territoryName,
          territoryManager: effectiveName.isNotEmpty
              ? effectiveName
              : (firstScoped.territoryManager.isNotEmpty ? firstScoped.territoryManager : firstScoped.name),
        );
      }
      final fallbackCode = allowedUserScope.first;
      return ResolvedTerritory(
        territoryCode: fallbackCode,
        territoryName: fallbackCode,
        territoryManager: effectiveName.isNotEmpty ? effectiveName : fallbackCode,
      );
    }

    if (progLeaves.isNotEmpty) {
      final firstLeaf = progLeaves.first;
      final mgr = firstLeaf.territoryManager.isNotEmpty
          ? firstLeaf.territoryManager
          : (effectiveName.isNotEmpty ? effectiveName : firstLeaf.name);
      return ResolvedTerritory(
        territoryCode: firstLeaf.name,
        territoryName: firstLeaf.territoryName,
        territoryManager: mgr,
      );
    }

    // Ultimate fallback (dynamic non-group territory)
    final nonGroup = _territoryInfos.where((t) => !t.isGroup && t.name.isNotEmpty && t.name.toLowerCase() != 'all territories').toList();
    final defaultLeaf = nonGroup.isNotEmpty ? nonGroup.first : null;

    final isAbbott = effectiveProgram.toLowerCase().contains('abbott');
    final fallbackCode = defaultLeaf?.name ?? (isAbbott ? 'AD0110' : 'TERR-01');
    final fallbackMgr = defaultLeaf != null && defaultLeaf.territoryManager.isNotEmpty
        ? defaultLeaf.territoryManager
        : (effectiveName.isNotEmpty ? effectiveName : (isAbbott ? 'Jorge Mengorio' : ''));

    return ResolvedTerritory(
      territoryCode: fallbackCode,
      territoryName: defaultLeaf?.territoryName ?? fallbackCode,
      territoryManager: fallbackMgr,
    );
  }

  /// Retrieve list of Territories from ERPNext (optionally filtered by program)
  Future<List<String>> fetchTerritories({String? program}) async {
    final infos = await fetchTerritoryInfos();
    if (program != null && program.trim().isNotEmpty && program != 'All') {
      final filtered = getLeafTerritoriesForProgram(program);
      if (filtered.isNotEmpty) {
        return filtered.map((t) => t.name).toList();
      }
    }
    final leaves = infos.where((t) => !t.isGroup && t.name.isNotEmpty && t.name.toLowerCase() != 'all territories').toList();
    return leaves.isNotEmpty ? leaves.map((t) => t.name).toList() : infos.map((t) => t.name).toList();
  }

  /// Retrieve list of Programs / Branches from ERPNext (with TTL cache, coalescing & offline disk cache)
  Future<List<String>> fetchPrograms() async {
    if (!_isOffline &&
        availablePrograms.isNotEmpty &&
        _isCacheFresh('programs', _programsCacheTtl)) {
      return availablePrograms;
    }
    if (!_isOffline) {
      return _coalescedFetch<List<String>>('programs', _fetchProgramsInternal);
    }
    return _fetchProgramsInternal();
  }

  Future<List<String>> _fetchProgramsInternal() async {
    List<String> mergeCurrentBranch(List<String> base) {
      final list = List<String>.from(base);
      final empBranch = (employeeBranch ?? '').trim();
      final currProg = selectedProgram.trim();
      if (empBranch.isNotEmpty && !list.contains(empBranch)) {
        list.add(empBranch);
      }
      if (currProg.isNotEmpty && currProg.toLowerCase() != 'all' && !list.contains(currProg)) {
        list.add(currProg);
      }
      list.sort();
      return list;
    }

    if (_isOffline) {
      final cached = await _readFromCache('programs_cache.json');
      if (cached != null) {
        try {
          final List<dynamic> decoded = jsonDecode(cached);
          final list = decoded.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
          if (list.isNotEmpty) {
            availablePrograms = mergeCurrentBranch(list);
            return availablePrograms;
          }
        } catch (_) {}
      }
      availablePrograms = mergeCurrentBranch(availablePrograms);
      return availablePrograms;
    }
    try {
      List<dynamic> dataList = [];
      final branchUrl = Uri.parse('$baseUrl/api/resource/Branch?fields=["name","branch"]&limit=500');
      final resp = await http.get(branchUrl, headers: _headers).timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        final body = jsonDecode(resp.body);
        dataList = body['data'] ?? [];
      }
      if (dataList.isEmpty) {
        try {
          final rpcUrl = Uri.parse(
            '$baseUrl/api/method/frappe.client.get_list?doctype=Branch&fields=["name","branch"]&limit_page_length=500',
          );
          final rpcResp = await http.get(rpcUrl, headers: _headers).timeout(const Duration(seconds: 15));
          if (rpcResp.statusCode == 200) {
            final body = jsonDecode(rpcResp.body);
            final dynamic msg = body['message'] ?? body['data'];
            if (msg is List) dataList = msg;
          }
        } catch (_) {}
      }
      final List<String> list = [];
      for (var item in dataList) {
        if (item is! Map) continue;
        final name = (item['name'] ?? item['branch'] ?? '').toString().trim();
        if (name.isNotEmpty && !list.contains(name)) {
          list.add(name);
        }
      }
      if (list.isNotEmpty) {
        availablePrograms = mergeCurrentBranch(list);
        _markCacheFresh('programs');
        await _writeToCache('programs_cache.json', jsonEncode(availablePrograms));
        return availablePrograms;
      }
    } catch (e) {
      AppLogger.d('ApiService', 'Fetch programs error: $e');
      final cached = await _readFromCache('programs_cache.json');
      if (cached != null) {
        try {
          final List<dynamic> decoded = jsonDecode(cached);
          final list = decoded.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
          if (list.isNotEmpty) {
            availablePrograms = mergeCurrentBranch(list);
            return availablePrograms;
          }
        } catch (_) {}
      }
    }
    availablePrograms = mergeCurrentBranch(availablePrograms);
    return availablePrograms;
  }
}

class FrappeRepository<T> {
  final ApiService _api;
  final String docType;
  final T Function(Map<String, dynamic>) fromJson;
  final Map<String, dynamic> Function(T) toJson;

  FrappeRepository({
    required ApiService api,
    required this.docType,
    required this.fromJson,
    required this.toJson,
  }) : _api = api;

  String _sanitizeCacheKey(String key) => key.replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');

  /// Fetch list of records of this DocType with 24/7 resilience & local cache fallback
  Future<List<T>> list({
    List<String>? fields,
    List<dynamic>? filters,
    int? limit,
    int? limitStart,
    String? orderBy,
  }) async {
    final Map<String, String> queryParams = {};
    queryParams['fields'] = jsonEncode(fields ?? ['*']);
    if (filters != null) {
      queryParams['filters'] = jsonEncode(filters);
    }
    if (limit != null) {
      queryParams['limit_page_length'] = limit.toString();
    }
    if (limitStart != null) {
      queryParams['limit_start'] = limitStart.toString();
    }
    if (orderBy != null) {
      queryParams['order_by'] = orderBy;
    }

    final uri = Uri.parse('${_api.baseUrl}/api/resource/${Uri.encodeComponent(docType)}')
        .replace(queryParameters: queryParams.isNotEmpty ? queryParams : null);

    final cacheKey = 'frappe_${_sanitizeCacheKey(docType)}_list.json';

    // 1. Attempt live network fetch with timeout & transient error retry
    http.Response? response;
    Exception? lastException;
    for (int attempt = 0; attempt < 2; attempt++) {
      try {
        response = await http.get(uri, headers: _api._headers).timeout(const Duration(seconds: 15));
        if (response.statusCode == 200) {
          break;
        } else if (response.statusCode == 401 || response.statusCode == 403) {
          // Frappe session expired: attempt token renewal
          await _api.ensureCsrfToken();
        }
      } catch (e) {
        lastException = e is Exception ? e : Exception(e.toString());
        if (attempt == 0) {
          await Future.delayed(const Duration(milliseconds: 600));
        }
      }
    }

    if (response != null && response.statusCode == 200) {
      try {
        final body = jsonDecode(response.body);
        final List<dynamic> dataList = body['data'] ?? [];
        final parsed = dataList.map((json) => fromJson(json)).toList();
        // Persist successful fetch to local cache for 24/7 offline survivability
        await _api._writeToCache(cacheKey, response.body);
        return parsed;
      } catch (e) {
        AppLogger.d('ApiService', 'FrappeRepository.list parsing notice for $docType: $e');
      }
    }

    // 2. Resilient Fallback: If network failed or server is temporarily unreachable, serve local cache
    try {
      final cached = await _api._readFromCache(cacheKey);
      if (cached != null && cached.isNotEmpty) {
        final body = jsonDecode(cached);
        final List<dynamic> dataList = body['data'] ?? [];
        if (dataList.isNotEmpty) {
          AppLogger.d('ApiService', '[FrappeRepository] Offline resilience active: serving ${dataList.length} cached $docType records.');
          return dataList.map((json) => fromJson(json)).toList();
        }
      }
    } catch (e) {
      AppLogger.d('ApiService', 'FrappeRepository cache fallback notice for $docType: $e');
    }

    if (lastException != null) {
      AppLogger.d('ApiService', 'FrappeRepository.list network error on $docType: $lastException');
      throw lastException;
    }
    throw Exception('Failed to load list for $docType: ${response?.statusCode ?? 'unreachable'}');
  }

  /// Fetch details of a single record by its name (ID), including its nested child tables with offline fallback
  Future<T> get(String name) async {
    final uri = Uri.parse('${_api.baseUrl}/api/resource/${Uri.encodeComponent(docType)}/${Uri.encodeComponent(name)}');
    final cacheKey = 'frappe_${_sanitizeCacheKey(docType)}_${_sanitizeCacheKey(name)}.json';

    http.Response? response;
    Exception? lastException;

    for (int attempt = 0; attempt < 2; attempt++) {
      try {
        response = await http.get(uri, headers: _api._headers).timeout(const Duration(seconds: 15));
        if (response.statusCode == 200) break;
      } catch (e) {
        lastException = e is Exception ? e : Exception(e.toString());
        if (attempt == 0) {
          await Future.delayed(const Duration(milliseconds: 500));
        }
      }
    }

    if (response != null && response.statusCode == 200) {
      try {
        final body = jsonDecode(response.body);
        await _api._writeToCache(cacheKey, response.body);
        return fromJson(body['data']);
      } catch (e) {
        AppLogger.d('ApiService', 'FrappeRepository.get parsing notice for $docType ($name): $e');
      }
    }

    // Resilient Fallback: Read single record from cache
    try {
      final cached = await _api._readFromCache(cacheKey);
      if (cached != null && cached.isNotEmpty) {
        final body = jsonDecode(cached);
        if (body['data'] != null) {
          AppLogger.d('ApiService', '[FrappeRepository] Offline resilience active: serving cached $docType ($name).');
          return fromJson(body['data']);
        }
      }
    } catch (_) {}

    if (lastException != null) throw lastException;
    throw Exception('Failed to load detail for $docType ($name): ${response?.statusCode ?? 'unreachable'}');
  }

  /// Create a new record with nested child table arrays and resilient timeout
  Future<T> create(T item) async {
    final uri = Uri.parse('${_api.baseUrl}/api/resource/${Uri.encodeComponent(docType)}');
    await _api.ensureCsrfToken();
    try {
      var response = await http.post(
        uri,
        headers: _api._headers,
        body: jsonEncode(toJson(item)),
      ).timeout(const Duration(seconds: 20));

      if (response.statusCode == 400 && response.body.contains('CSRFTokenError')) {
        _api._csrfToken = null;
        await _api.ensureCsrfToken();
        response = await http.post(
          uri,
          headers: _api._headers,
          body: jsonEncode(toJson(item)),
        ).timeout(const Duration(seconds: 20));
      }

      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        return fromJson(body['data']);
      } else {
        throw Exception('Failed to create $docType: ${response.body}');
      }
    } catch (e) {
      AppLogger.d('ApiService', 'FrappeRepository.create error on $docType: $e');
      rethrow;
    }
  }

  /// Update an existing record and dynamically reconcile child tables with resilient timeout
  Future<T> update(String name, T item) async {
    final uri = Uri.parse('${_api.baseUrl}/api/resource/${Uri.encodeComponent(docType)}/${Uri.encodeComponent(name)}');
    await _api.ensureCsrfToken();
    try {
      var response = await http.put(
        uri,
        headers: _api._headers,
        body: jsonEncode(toJson(item)),
      ).timeout(const Duration(seconds: 20));

      if (response.statusCode == 400 && response.body.contains('CSRFTokenError')) {
        _api._csrfToken = null;
        await _api.ensureCsrfToken();
        response = await http.put(
          uri,
          headers: _api._headers,
          body: jsonEncode(toJson(item)),
        ).timeout(const Duration(seconds: 20));
      }

      if (response.statusCode == 200) {
        final body = jsonDecode(response.body);
        return fromJson(body['data']);
      } else {
        throw Exception('Failed to update $docType ($name): ${response.body}');
      }
    } catch (e) {
      AppLogger.d('ApiService', 'FrappeRepository.update error on $docType: $e');
      rethrow;
    }
  }
}



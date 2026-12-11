import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import '../models/local_submission_draft.dart';
import 'app_logger.dart';

/// Priority tiers guaranteeing strict dependency order during offline sync:
/// 1. Institutions created/resubmitted offline sync first so server INST-xxxxx IDs exist.
/// 2. Doctor profile submissions & resubmissions sync next with remapped live INST-xxxxx IDs.
class OfflineActionType {
  static const String createInstitution = 'create_institution';
  static const String resubmitInstitution = 'resubmit_institution';
  static const String createSubmission = 'create_submission';
  static const String resubmitSubmission = 'resubmit_submission';

  static int priorityFor(String actionType) {
    switch (actionType) {
      case createInstitution:
        return 10;
      case resubmitInstitution:
        return 15;
      case createSubmission:
        return 20;
      case resubmitSubmission:
        return 25;
      default:
        return 30;
    }
  }
}

/// Persisted offline queue item stored in SQLite (`pims_hcpnexus_offline.db`).
class OfflineQueueItem {
  final int? id;
  final String localId;
  final String ownerUser;
  final String actionType;
  final int priority;
  final Map<String, dynamic> payload;
  final String? consentPhotoPath;
  final String? hcpPhotoPath;
  final String status; // 'pending', 'syncing', 'failed', 'awaiting_reauth'
  final int retryCount;
  final String? lastError;
  final String createdAt;
  final String updatedAt;

  const OfflineQueueItem({
    this.id,
    required this.localId,
    required this.ownerUser,
    required this.actionType,
    required this.priority,
    required this.payload,
    this.consentPhotoPath,
    this.hcpPhotoPath,
    this.status = 'pending',
    this.retryCount = 0,
    this.lastError,
    required this.createdAt,
    required this.updatedAt,
  });

  OfflineQueueItem copyWith({
    int? id,
    String? localId,
    String? ownerUser,
    String? actionType,
    int? priority,
    Map<String, dynamic>? payload,
    String? consentPhotoPath,
    String? hcpPhotoPath,
    String? status,
    int? retryCount,
    String? lastError,
    bool clearLastError = false,
    String? createdAt,
    String? updatedAt,
  }) {
    return OfflineQueueItem(
      id: id ?? this.id,
      localId: localId ?? this.localId,
      ownerUser: ownerUser ?? this.ownerUser,
      actionType: actionType ?? this.actionType,
      priority: priority ?? this.priority,
      payload: payload ?? this.payload,
      consentPhotoPath: consentPhotoPath ?? this.consentPhotoPath,
      hcpPhotoPath: hcpPhotoPath ?? this.hcpPhotoPath,
      status: status ?? this.status,
      retryCount: retryCount ?? this.retryCount,
      lastError: clearLastError ? null : (lastError ?? this.lastError),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toDbMap() {
    return {
      if (id != null) 'id': id,
      'local_id': localId,
      'owner_user': ownerUser.trim().toLowerCase(),
      'action_type': actionType,
      'priority': priority,
      'payload_json': jsonEncode(payload),
      'consent_photo_path': consentPhotoPath,
      'hcp_photo_path': hcpPhotoPath,
      'status': status,
      'retry_count': retryCount,
      'last_error': lastError,
      'created_at': createdAt,
      'updated_at': updatedAt,
    };
  }

  factory OfflineQueueItem.fromDbMap(Map<String, dynamic> map) {
    Map<String, dynamic> decodedPayload = {};
    final rawPayload = map['payload_json'];
    if (rawPayload is String && rawPayload.isNotEmpty) {
      try {
        final parsed = jsonDecode(rawPayload);
        if (parsed is Map) {
          decodedPayload = Map<String, dynamic>.from(parsed);
        }
      } catch (_) {}
    } else if (rawPayload is Map) {
      decodedPayload = Map<String, dynamic>.from(rawPayload);
    }

    return OfflineQueueItem(
      id: map['id'] is int ? map['id'] as int : int.tryParse('${map['id'] ?? ''}'),
      localId: (map['local_id'] ?? '').toString(),
      ownerUser: (map['owner_user'] ?? '').toString().trim().toLowerCase(),
      actionType: (map['action_type'] ?? '').toString(),
      priority: map['priority'] is int
          ? map['priority'] as int
          : int.tryParse('${map['priority'] ?? ''}') ?? OfflineActionType.priorityFor((map['action_type'] ?? '').toString()),
      payload: decodedPayload,
      consentPhotoPath: map['consent_photo_path']?.toString(),
      hcpPhotoPath: map['hcp_photo_path']?.toString(),
      status: (map['status'] ?? 'pending').toString(),
      retryCount: map['retry_count'] is int ? map['retry_count'] as int : int.tryParse('${map['retry_count'] ?? ''}') ?? 0,
      lastError: map['last_error']?.toString(),
      createdAt: (map['created_at'] ?? '').toString(),
      updatedAt: (map['updated_at'] ?? '').toString(),
    );
  }
}

/// Summary outcome returned by `ApiService.syncOfflineQueue()`.
class OfflineSyncResult {
  final int syncedCount;
  final int failedCount;
  final int remainingCount;
  final bool requiresReauth;
  final bool skippedOffline;
  final List<String> errors;

  const OfflineSyncResult({
    this.syncedCount = 0,
    this.failedCount = 0,
    this.remainingCount = 0,
    this.requiresReauth = false,
    this.skippedOffline = false,
    this.errors = const [],
  });

  bool get isClean => remainingCount == 0 && failedCount == 0 && !requiresReauth;
}

/// Storage abstraction allowing `DbHelper` (SQLite) in production and `InMemoryOfflineSyncStore` in tests.
abstract class OfflineSyncStore {
  Future<void> enqueue(OfflineQueueItem item);
  Future<List<OfflineQueueItem>> getPendingItems({String? ownerUser});
  Future<OfflineQueueItem?> getItemByLocalId(String localId);
  Future<void> updateItemStatus(
    String localId, {
    required String status,
    int? retryCount,
    String? lastError,
    bool clearLastError = false,
    Map<String, dynamic>? updatedPayload,
  });
  Future<void> removeItem(String localId, {bool deleteAttachedFiles = true});
  Future<int> getPendingCount({String? ownerUser});
  Future<void> saveIdMapping({
    required String localId,
    required String serverId,
    required String ownerUser,
  });
  Future<Map<String, String>> getIdMappings({String? ownerUser});
  Future<void> pruneIdMappingsIfQueueEmpty(String ownerUser);
  Future<String?> saveMediaBytes(String localId, String kind, Uint8List bytes);
  Future<Uint8List?> readMediaBytes(String path);
  Future<void> deleteMediaFile(String? path);
}

/// Internal SQLite record for an offline-enrolled account in `offline_auth_vault`.
/// Stores ONLY a salted PBKDF2-HMAC-SHA256 password verifier (never plaintext passwords)
/// alongside the exact role, employee, program, and territory/salesperson snapshots
/// required for 100% accurate offline role & district isolation.
class OfflineAuthVaultRecord {
  final String email;
  final String serverUrl;
  final String passwordHash;
  final String salt;
  final String kdfAlg;
  final int kdfIterations;
  final String? fullName;
  final String userPosition;
  final String roleProfile;
  final List<String> roleNames;
  final bool isRoleAuthorized;
  final bool hasSfeRole;
  final String designation;
  final String? employeeId;
  final String? employeeReportsTo;
  final String? employeeCompany;
  final String? employeeDepartment;
  final String? employeeBranch;
  final String selectedProgram;
  final List<String> availablePrograms;
  final List<Map<String, dynamic>> territoryInfos;
  final List<Map<String, dynamic>> salesPersons;
  final int failedAttempts;
  final String? lockedUntil;
  final String lastOnlineAuthAt;
  final String? lastOfflineAuthAt;
  final String updatedAt;

  const OfflineAuthVaultRecord({
    required this.email,
    required this.serverUrl,
    required this.passwordHash,
    required this.salt,
    this.kdfAlg = 'PBKDF2-HMAC-SHA256',
    this.kdfIterations = 100000,
    this.fullName,
    required this.userPosition,
    required this.roleProfile,
    this.roleNames = const [],
    this.isRoleAuthorized = true,
    this.hasSfeRole = false,
    this.designation = '',
    this.employeeId,
    this.employeeReportsTo,
    this.employeeCompany,
    this.employeeDepartment,
    this.employeeBranch,
    this.selectedProgram = 'COREnergy',
    this.availablePrograms = const [],
    this.territoryInfos = const [],
    this.salesPersons = const [],
    this.failedAttempts = 0,
    this.lockedUntil,
    required this.lastOnlineAuthAt,
    this.lastOfflineAuthAt,
    required this.updatedAt,
  });

  OfflineVaultAccountSummary toRedactedSummary() {
    return OfflineVaultAccountSummary(
      email: email,
      serverUrl: serverUrl,
      fullName: fullName,
      userPosition: userPosition,
      roleProfile: roleProfile,
      designation: designation,
      selectedProgram: selectedProgram,
      lastOnlineAuthAt: lastOnlineAuthAt,
      lastOfflineAuthAt: lastOfflineAuthAt,
      failedAttempts: failedAttempts,
      isLocked: lockedUntil != null &&
          DateTime.tryParse(lockedUntil!) != null &&
          DateTime.tryParse(lockedUntil!)!.isAfter(DateTime.now()),
    );
  }

  OfflineAuthVaultRecord copyWith({
    String? passwordHash,
    String? salt,
    int? kdfIterations,
    String? fullName,
    String? userPosition,
    String? roleProfile,
    List<String>? roleNames,
    bool? isRoleAuthorized,
    bool? hasSfeRole,
    String? designation,
    String? employeeId,
    String? employeeReportsTo,
    String? employeeCompany,
    String? employeeDepartment,
    String? employeeBranch,
    String? selectedProgram,
    List<String>? availablePrograms,
    List<Map<String, dynamic>>? territoryInfos,
    List<Map<String, dynamic>>? salesPersons,
    int? failedAttempts,
    String? lockedUntil,
    bool clearLockedUntil = false,
    String? lastOnlineAuthAt,
    String? lastOfflineAuthAt,
    String? updatedAt,
  }) {
    return OfflineAuthVaultRecord(
      email: email,
      serverUrl: serverUrl,
      passwordHash: passwordHash ?? this.passwordHash,
      salt: salt ?? this.salt,
      kdfAlg: kdfAlg,
      kdfIterations: kdfIterations ?? this.kdfIterations,
      fullName: fullName ?? this.fullName,
      userPosition: userPosition ?? this.userPosition,
      roleProfile: roleProfile ?? this.roleProfile,
      roleNames: roleNames ?? this.roleNames,
      isRoleAuthorized: isRoleAuthorized ?? this.isRoleAuthorized,
      hasSfeRole: hasSfeRole ?? this.hasSfeRole,
      designation: designation ?? this.designation,
      employeeId: employeeId ?? this.employeeId,
      employeeReportsTo: employeeReportsTo ?? this.employeeReportsTo,
      employeeCompany: employeeCompany ?? this.employeeCompany,
      employeeDepartment: employeeDepartment ?? this.employeeDepartment,
      employeeBranch: employeeBranch ?? this.employeeBranch,
      selectedProgram: selectedProgram ?? this.selectedProgram,
      availablePrograms: availablePrograms ?? this.availablePrograms,
      territoryInfos: territoryInfos ?? this.territoryInfos,
      salesPersons: salesPersons ?? this.salesPersons,
      failedAttempts: failedAttempts ?? this.failedAttempts,
      lockedUntil: clearLockedUntil ? null : (lockedUntil ?? this.lockedUntil),
      lastOnlineAuthAt: lastOnlineAuthAt ?? this.lastOnlineAuthAt,
      lastOfflineAuthAt: lastOfflineAuthAt ?? this.lastOfflineAuthAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toDbMap() {
    return {
      'email': email.trim().toLowerCase(),
      'server_url': serverUrl.trim().toLowerCase(),
      'password_hash': passwordHash,
      'salt': salt,
      'kdf_alg': kdfAlg,
      'kdf_iterations': kdfIterations,
      'full_name': fullName,
      'user_position': userPosition,
      'role_profile': roleProfile,
      'role_names_json': jsonEncode(roleNames),
      'is_role_authorized': isRoleAuthorized ? 1 : 0,
      'has_sfe_role': hasSfeRole ? 1 : 0,
      'designation': designation,
      'employee_id': employeeId,
      'employee_reports_to': employeeReportsTo,
      'employee_company': employeeCompany,
      'employee_department': employeeDepartment,
      'employee_branch': employeeBranch,
      'selected_program': selectedProgram,
      'available_programs_json': jsonEncode(availablePrograms),
      'territory_infos_json': jsonEncode(territoryInfos),
      'sales_persons_json': jsonEncode(salesPersons),
      'failed_attempts': failedAttempts,
      'locked_until': lockedUntil,
      'last_online_auth_at': lastOnlineAuthAt,
      'last_offline_auth_at': lastOfflineAuthAt,
      'updated_at': updatedAt,
    };
  }

  static List<String> _decodeStringList(dynamic raw) {
    if (raw == null) return const [];
    try {
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is List) {
        return decoded.map((e) => e.toString()).where((s) => s.isNotEmpty).toList();
      }
    } catch (_) {}
    return const [];
  }

  static List<Map<String, dynamic>> _decodeMapList(dynamic raw) {
    if (raw == null) return const [];
    try {
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is List) {
        return decoded.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
      }
    } catch (_) {}
    return const [];
  }

  factory OfflineAuthVaultRecord.fromDbMap(Map<String, dynamic> map) {
    return OfflineAuthVaultRecord(
      email: (map['email'] ?? '').toString().trim().toLowerCase(),
      serverUrl: (map['server_url'] ?? '').toString().trim().toLowerCase(),
      passwordHash: (map['password_hash'] ?? '').toString(),
      salt: (map['salt'] ?? '').toString(),
      kdfAlg: (map['kdf_alg'] ?? 'PBKDF2-HMAC-SHA256').toString(),
      kdfIterations: map['kdf_iterations'] is int
          ? map['kdf_iterations'] as int
          : int.tryParse('${map['kdf_iterations']}') ?? 100000,
      fullName: map['full_name']?.toString(),
      userPosition: (map['user_position'] ?? 'medRep').toString(),
      roleProfile: (map['role_profile'] ?? '').toString(),
      roleNames: _decodeStringList(map['role_names_json']),
      isRoleAuthorized: map['is_role_authorized'] == 1 || map['is_role_authorized'] == true,
      hasSfeRole: map['has_sfe_role'] == 1 || map['has_sfe_role'] == true,
      designation: (map['designation'] ?? '').toString(),
      employeeId: map['employee_id']?.toString(),
      employeeReportsTo: map['employee_reports_to']?.toString(),
      employeeCompany: map['employee_company']?.toString(),
      employeeDepartment: map['employee_department']?.toString(),
      employeeBranch: map['employee_branch']?.toString(),
      selectedProgram: (map['selected_program'] ?? 'COREnergy').toString(),
      availablePrograms: _decodeStringList(map['available_programs_json']),
      territoryInfos: _decodeMapList(map['territory_infos_json']),
      salesPersons: _decodeMapList(map['sales_persons_json']),
      failedAttempts: map['failed_attempts'] is int
          ? map['failed_attempts'] as int
          : int.tryParse('${map['failed_attempts']}') ?? 0,
      lockedUntil: map['locked_until']?.toString(),
      lastOnlineAuthAt: (map['last_online_auth_at'] ?? '').toString(),
      lastOfflineAuthAt: map['last_offline_auth_at']?.toString(),
      updatedAt: (map['updated_at'] ?? '').toString(),
    );
  }
}

/// Strictly redacted vault summary DTO for Manager/Admin-only audit views.
/// Never contains password hashes, salts, or secrets.
class OfflineVaultAccountSummary {
  final String email;
  final String serverUrl;
  final String? fullName;
  final String userPosition;
  final String roleProfile;
  final String designation;
  final String selectedProgram;
  final String lastOnlineAuthAt;
  final String? lastOfflineAuthAt;
  final int failedAttempts;
  final bool isLocked;

  const OfflineVaultAccountSummary({
    required this.email,
    required this.serverUrl,
    this.fullName,
    required this.userPosition,
    required this.roleProfile,
    required this.designation,
    required this.selectedProgram,
    required this.lastOnlineAuthAt,
    this.lastOfflineAuthAt,
    required this.failedAttempts,
    required this.isLocked,
  });
}

/// Abstract storage contract for the Offline Login Credential Vault.
abstract class OfflineAuthVaultStore {
  Future<void> upsertVaultRecord(OfflineAuthVaultRecord record);
  Future<OfflineAuthVaultRecord?> getVaultRecord({
    required String email,
    required String serverUrl,
  });
  Future<void> updateVaultAuthState({
    required String email,
    required String serverUrl,
    required int failedAttempts,
    String? lockedUntil,
    bool clearLockedUntil = false,
    String? lastOfflineAuthAt,
  });
  Future<List<OfflineVaultAccountSummary>> listRedactedSummaries({String? serverUrl});
  Future<void> removeVaultRecord({required String email, required String serverUrl});
}

/// Storage abstraction for strictly local, unsent HCP Profile Submission Drafts.
/// Completely isolated from `OfflineSyncStore` so local drafts are NEVER auto-synced
/// to ERPNext until the user explicitly submits the form for Approval or Processing.
abstract class SubmissionDraftStore {
  Future<void> upsertDraft(LocalSubmissionDraft draft);
  Future<List<LocalSubmissionDraft>> getDrafts({String? ownerUser});
  Future<LocalSubmissionDraft?> getDraftById(String draftId);
  Future<void> deleteDraft(String draftId, {bool deleteAttachedFiles = true});
  Future<int> getDraftCount({String? ownerUser});
  Future<String?> saveMediaBytes(String localId, String kind, Uint8List bytes);
  Future<Uint8List?> readMediaBytes(String path);
  Future<void> deleteMediaFile(String? path);
}

/// Production SQLite Offline Sync, Local Drafts & Secure Auth Vault Store (`pims_hcpnexus_offline.db`).
/// Falls back cleanly to a protected JSON file in Application Support on desktop/headless platforms
/// where native SQLite bindings are unavailable.
class DbHelper implements OfflineSyncStore, OfflineAuthVaultStore, SubmissionDraftStore {
  DbHelper._internal();
  static final DbHelper instance = DbHelper._internal();

  static const String _dbName = 'pims_hcpnexus_offline.db';
  @visibleForTesting
  static String get databaseNameForTesting => _dbName;
  static const int _dbVersion = 3;
  static const String _queueTable = 'offline_queue';
  static const String _idMapTable = 'offline_id_map';
  static const String _authVaultTable = 'offline_auth_vault';
  static const String _draftsTable = 'local_submission_drafts';

  Database? _db;
  bool _useJsonFallback = false;
  List<OfflineQueueItem> _fallbackQueue = [];
  final Map<String, Map<String, String>> _fallbackIdMaps = {}; // owner -> {localId: serverId}
  final Map<String, OfflineAuthVaultRecord> _fallbackAuthVault = {}; // "email::serverUrl" -> record
  final Map<String, LocalSubmissionDraft> _fallbackDrafts = {}; // draftId -> draft
  bool _fallbackLoaded = false;

  static Future<void> _createSubmissionDraftsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $_draftsTable (
        draft_id TEXT PRIMARY KEY,
        owner_user TEXT NOT NULL,
        program TEXT NOT NULL DEFAULT '',
        last_step INTEGER NOT NULL DEFAULT 0,
        payload_json TEXT NOT NULL,
        consent_photo_path TEXT,
        hcp_photo_path TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_local_drafts_owner_updated
      ON $_draftsTable (owner_user, updated_at DESC)
    ''');
  }

  static Future<void> _createAuthVaultTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $_authVaultTable (
        email TEXT NOT NULL,
        server_url TEXT NOT NULL,
        password_hash TEXT NOT NULL,
        salt TEXT NOT NULL,
        kdf_alg TEXT NOT NULL DEFAULT 'PBKDF2-HMAC-SHA256',
        kdf_iterations INTEGER NOT NULL DEFAULT 100000,
        full_name TEXT,
        user_position TEXT NOT NULL,
        role_profile TEXT NOT NULL,
        role_names_json TEXT NOT NULL DEFAULT '[]',
        is_role_authorized INTEGER NOT NULL DEFAULT 1,
        has_sfe_role INTEGER NOT NULL DEFAULT 0,
        designation TEXT NOT NULL DEFAULT '',
        employee_id TEXT,
        employee_reports_to TEXT,
        employee_company TEXT,
        employee_department TEXT,
        employee_branch TEXT,
        selected_program TEXT NOT NULL DEFAULT 'COREnergy',
        available_programs_json TEXT NOT NULL DEFAULT '[]',
        territory_infos_json TEXT NOT NULL DEFAULT '[]',
        sales_persons_json TEXT NOT NULL DEFAULT '[]',
        failed_attempts INTEGER NOT NULL DEFAULT 0,
        locked_until TEXT,
        last_online_auth_at TEXT NOT NULL,
        last_offline_auth_at TEXT,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (email, server_url)
      )
    ''');
  }

  Future<Database?> _getDatabase() async {
    if (_useJsonFallback) return null;
    if (_db != null && _db!.isOpen) return _db;
    try {
      final dbDir = await getDatabasesPath();
      final dbPath = p.join(dbDir, _dbName);
      _db = await openDatabase(
        dbPath,
        version: _dbVersion,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS $_queueTable (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              local_id TEXT NOT NULL UNIQUE,
              owner_user TEXT NOT NULL,
              action_type TEXT NOT NULL,
              priority INTEGER NOT NULL DEFAULT 20,
              payload_json TEXT NOT NULL,
              consent_photo_path TEXT,
              hcp_photo_path TEXT,
              status TEXT NOT NULL DEFAULT 'pending',
              retry_count INTEGER NOT NULL DEFAULT 0,
              last_error TEXT,
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL
            )
          ''');
          await db.execute('''
            CREATE INDEX IF NOT EXISTS idx_offline_queue_owner_prio
            ON $_queueTable (owner_user, priority, id)
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS $_idMapTable (
              local_id TEXT PRIMARY KEY,
              server_id TEXT NOT NULL,
              owner_user TEXT NOT NULL,
              created_at TEXT NOT NULL
            )
          ''');
          await _createAuthVaultTable(db);
          await _createSubmissionDraftsTable(db);
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            await _createAuthVaultTable(db);
          }
          if (oldVersion < 3) {
            await _createSubmissionDraftsTable(db);
          }
        },
      );
      return _db;
    } catch (e) {
      AppLogger.w('DbHelper', 'SQLite unavailable ($e); activating protected JSON queue fallback.');
      _useJsonFallback = true;
      await _loadJsonFallback();
      return null;
    }
  }

  Future<File?> _getFallbackFile() async {
    try {
      final dir = await getApplicationSupportDirectory();
      return File(p.join(dir.path, 'pims_offline_queue_fallback.json'));
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadJsonFallback() async {
    if (_fallbackLoaded) return;
    _fallbackLoaded = true;
    try {
      final file = await _getFallbackFile();
      if (file != null && await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map) {
          final rawQ = decoded['queue'];
          if (rawQ is List) {
            _fallbackQueue = rawQ
                .whereType<Map>()
                .map((m) => OfflineQueueItem.fromDbMap(Map<String, dynamic>.from(m)))
                .toList();
          }
          final rawMaps = decoded['id_maps'];
          if (rawMaps is Map) {
            rawMaps.forEach((owner, mapVal) {
              if (mapVal is Map) {
                _fallbackIdMaps[owner.toString().toLowerCase()] =
                    mapVal.map((k, v) => MapEntry(k.toString(), v.toString()));
              }
            });
          }
          final rawVault = decoded['auth_vault'];
          if (rawVault is List) {
            for (final v in rawVault.whereType<Map>()) {
              final rec = OfflineAuthVaultRecord.fromDbMap(Map<String, dynamic>.from(v));
              if (rec.email.isNotEmpty) {
                _fallbackAuthVault['${rec.email}::${rec.serverUrl}'] = rec;
              }
            }
          }
          final rawDrafts = decoded['submission_drafts'];
          if (rawDrafts is List) {
            for (final d in rawDrafts.whereType<Map>()) {
              final draft = LocalSubmissionDraft.fromDbMap(Map<String, dynamic>.from(d));
              if (draft.draftId.isNotEmpty) {
                _fallbackDrafts[draft.draftId] = draft;
              }
            }
          }
        }
      }
    } catch (e) {
      AppLogger.w('DbHelper', 'Fallback queue load error: $e');
    }
  }

  Future<void> _persistJsonFallback() async {
    try {
      final file = await _getFallbackFile();
      if (file == null) return;
      if (!await file.parent.exists()) {
        await file.parent.create(recursive: true);
      }
      await file.writeAsString(jsonEncode({
        'queue': _fallbackQueue.map((e) => e.toDbMap()).toList(),
        'id_maps': _fallbackIdMaps,
        'auth_vault': _fallbackAuthVault.values.map((e) => e.toDbMap()).toList(),
        'submission_drafts': _fallbackDrafts.values.map((e) => e.toDbMap()).toList(),
      }));
    } catch (e) {
      AppLogger.w('DbHelper', 'Fallback queue persist error: $e');
    }
  }

  @override
  Future<void> enqueue(OfflineQueueItem item) async {
    final db = await _getDatabase();
    if (db != null) {
      await db.insert(
        _queueTable,
        item.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return;
    }
    await _loadJsonFallback();
    _fallbackQueue.removeWhere((e) => e.localId == item.localId);
    _fallbackQueue.add(item);
    await _persistJsonFallback();
  }

  @override
  Future<List<OfflineQueueItem>> getPendingItems({String? ownerUser}) async {
    final normOwner = (ownerUser ?? '').trim().toLowerCase();
    final db = await _getDatabase();
    if (db != null) {
      final rows = normOwner.isNotEmpty
          ? await db.query(
              _queueTable,
              where: 'owner_user = ?',
              whereArgs: [normOwner],
              orderBy: 'priority ASC, id ASC',
            )
          : await db.query(
              _queueTable,
              orderBy: 'priority ASC, id ASC',
            );
      return rows.map((r) => OfflineQueueItem.fromDbMap(r)).toList();
    }
    await _loadJsonFallback();
    final filtered = normOwner.isNotEmpty
        ? _fallbackQueue.where((e) => e.ownerUser == normOwner).toList()
        : List<OfflineQueueItem>.from(_fallbackQueue);
    filtered.sort((a, b) {
      final pCmp = a.priority.compareTo(b.priority);
      if (pCmp != 0) return pCmp;
      return a.createdAt.compareTo(b.createdAt);
    });
    return filtered;
  }

  @override
  Future<OfflineQueueItem?> getItemByLocalId(String localId) async {
    final db = await _getDatabase();
    if (db != null) {
      final rows = await db.query(
        _queueTable,
        where: 'local_id = ?',
        whereArgs: [localId],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return OfflineQueueItem.fromDbMap(rows.first);
    }
    await _loadJsonFallback();
    return _fallbackQueue.where((e) => e.localId == localId).firstOrNull;
  }

  @override
  Future<void> updateItemStatus(
    String localId, {
    required String status,
    int? retryCount,
    String? lastError,
    bool clearLastError = false,
    Map<String, dynamic>? updatedPayload,
  }) async {
    final nowIso = DateTime.now().toIso8601String();
    final db = await _getDatabase();
    if (db != null) {
      final values = <String, dynamic>{
        'status': status,
        'updated_at': nowIso,
        if (retryCount != null) 'retry_count': retryCount,
        if (clearLastError) 'last_error': null else if (lastError != null) 'last_error': lastError,
        if (updatedPayload != null) 'payload_json': jsonEncode(updatedPayload),
      };
      await db.update(
        _queueTable,
        values,
        where: 'local_id = ?',
        whereArgs: [localId],
      );
      return;
    }
    await _loadJsonFallback();
    final idx = _fallbackQueue.indexWhere((e) => e.localId == localId);
    if (idx >= 0) {
      _fallbackQueue[idx] = _fallbackQueue[idx].copyWith(
        status: status,
        retryCount: retryCount,
        lastError: lastError,
        clearLastError: clearLastError,
        payload: updatedPayload,
        updatedAt: nowIso,
      );
      await _persistJsonFallback();
    }
  }

  @override
  Future<void> removeItem(String localId, {bool deleteAttachedFiles = true}) async {
    final existing = await getItemByLocalId(localId);
    final db = await _getDatabase();
    if (db != null) {
      await db.delete(
        _queueTable,
        where: 'local_id = ?',
        whereArgs: [localId],
      );
    } else {
      await _loadJsonFallback();
      _fallbackQueue.removeWhere((e) => e.localId == localId);
      await _persistJsonFallback();
    }
    if (deleteAttachedFiles && existing != null) {
      await deleteMediaFile(existing.consentPhotoPath);
      await deleteMediaFile(existing.hcpPhotoPath);
    }
  }

  @override
  Future<int> getPendingCount({String? ownerUser}) async {
    final items = await getPendingItems(ownerUser: ownerUser);
    return items.length;
  }

  @override
  Future<void> saveIdMapping({
    required String localId,
    required String serverId,
    required String ownerUser,
  }) async {
    final normOwner = ownerUser.trim().toLowerCase();
    final db = await _getDatabase();
    if (db != null) {
      await db.insert(
        _idMapTable,
        {
          'local_id': localId,
          'server_id': serverId,
          'owner_user': normOwner,
          'created_at': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return;
    }
    await _loadJsonFallback();
    _fallbackIdMaps.putIfAbsent(normOwner, () => {})[localId] = serverId;
    await _persistJsonFallback();
  }

  @override
  Future<Map<String, String>> getIdMappings({String? ownerUser}) async {
    final normOwner = (ownerUser ?? '').trim().toLowerCase();
    final db = await _getDatabase();
    if (db != null) {
      final rows = normOwner.isNotEmpty
          ? await db.query(_idMapTable, where: 'owner_user = ?', whereArgs: [normOwner])
          : await db.query(_idMapTable);
      return {
        for (final r in rows) (r['local_id'] ?? '').toString(): (r['server_id'] ?? '').toString(),
      };
    }
    await _loadJsonFallback();
    if (normOwner.isNotEmpty) {
      return Map<String, String>.from(_fallbackIdMaps[normOwner] ?? const {});
    }
    final merged = <String, String>{};
    for (final m in _fallbackIdMaps.values) {
      merged.addAll(m);
    }
    return merged;
  }

  @override
  Future<void> pruneIdMappingsIfQueueEmpty(String ownerUser) async {
    final normOwner = ownerUser.trim().toLowerCase();
    if (normOwner.isEmpty) return;
    final remaining = await getPendingCount(ownerUser: normOwner);
    if (remaining > 0) return;

    final db = await _getDatabase();
    if (db != null) {
      await db.delete(_idMapTable, where: 'owner_user = ?', whereArgs: [normOwner]);
      return;
    }
    await _loadJsonFallback();
    _fallbackIdMaps.remove(normOwner);
    await _persistJsonFallback();
  }

  @override
  Future<String?> saveMediaBytes(String localId, String kind, Uint8List bytes) async {
    try {
      final dir = await getApplicationSupportDirectory();
      final mediaDir = Directory(p.join(dir.path, 'offline_media'));
      if (!await mediaDir.exists()) {
        await mediaDir.create(recursive: true);
      }
      final safeId = localId.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_');
      final file = File(p.join(mediaDir.path, '${safeId}_$kind.jpg'));
      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    } catch (e) {
      AppLogger.w('DbHelper', 'Failed saving offline media bytes ($kind): $e');
      return null;
    }
  }

  /// Resolves a stored offline/draft media file path robustly across iOS TestFlight
  /// and App Store updates where Apple rotates the app sandbox container UUID.
  ///
  /// 1. Fast path: returns `File(path)` directly when present at the stored path.
  /// 2. Recovery path: looks up `p.basename(path)` inside the active container's
  ///    `<ApplicationSupport>/offline_media/` folder so previously saved draft
  ///    and offline-queue photos survive iOS container relocation intact.
  @visibleForTesting
  static Future<File?> resolveMediaFile(
    String path, {
    Directory? supportDirOverride,
  }) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return null;

    final direct = File(trimmed);
    if (await direct.exists()) {
      return direct;
    }

    final fileName = p.basename(trimmed);
    if (fileName.isEmpty || fileName == '.' || fileName == '..') {
      return null;
    }
    try {
      final supportDir = supportDirOverride ?? await getApplicationSupportDirectory();
      final relocated = File(p.join(supportDir.path, 'offline_media', fileName));
      if (await relocated.exists()) {
        return relocated;
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<Uint8List?> readMediaBytes(String path) async {
    try {
      final file = await resolveMediaFile(path);
      if (file != null) {
        return await file.readAsBytes();
      }
    } catch (e) {
      AppLogger.w('DbHelper', 'Failed reading offline media file: $e');
    }
    return null;
  }

  @override
  Future<void> deleteMediaFile(String? path) async {
    if (path == null || path.trim().isEmpty) return;
    try {
      final file = await resolveMediaFile(path);
      if (file != null) {
        await file.delete();
      }
    } catch (e) {
      AppLogger.d('DbHelper', 'Non-blocking offline media delete notice: $e');
    }
  }

  // =========================================================================
  // OfflineAuthVaultStore Implementation (SQLite v2 `offline_auth_vault`)
  // =========================================================================

  String _vaultKey(String email, String serverUrl) =>
      '${email.trim().toLowerCase()}::${serverUrl.trim().toLowerCase()}';

  @override
  Future<void> upsertVaultRecord(OfflineAuthVaultRecord record) async {
    final db = await _getDatabase();
    if (db != null) {
      await db.insert(
        _authVaultTable,
        record.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return;
    }
    await _loadJsonFallback();
    _fallbackAuthVault[_vaultKey(record.email, record.serverUrl)] = record;
    await _persistJsonFallback();
  }

  @override
  Future<OfflineAuthVaultRecord?> getVaultRecord({
    required String email,
    required String serverUrl,
  }) async {
    final normEmail = email.trim().toLowerCase();
    final normUrl = serverUrl.trim().toLowerCase();
    if (normEmail.isEmpty) return null;
    final db = await _getDatabase();
    if (db != null) {
      final rows = await db.query(
        _authVaultTable,
        where: 'email = ? AND server_url = ?',
        whereArgs: [normEmail, normUrl],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return OfflineAuthVaultRecord.fromDbMap(rows.first);
    }
    await _loadJsonFallback();
    return _fallbackAuthVault[_vaultKey(normEmail, normUrl)];
  }

  @override
  Future<void> updateVaultAuthState({
    required String email,
    required String serverUrl,
    required int failedAttempts,
    String? lockedUntil,
    bool clearLockedUntil = false,
    String? lastOfflineAuthAt,
  }) async {
    final normEmail = email.trim().toLowerCase();
    final normUrl = serverUrl.trim().toLowerCase();
    final nowIso = DateTime.now().toIso8601String();
    final db = await _getDatabase();
    if (db != null) {
      final values = <String, dynamic>{
        'failed_attempts': failedAttempts,
        'updated_at': nowIso,
      };
      if (clearLockedUntil) {
        values['locked_until'] = null;
      } else if (lockedUntil != null) {
        values['locked_until'] = lockedUntil;
      }
      if (lastOfflineAuthAt != null) {
        values['last_offline_auth_at'] = lastOfflineAuthAt;
      }
      await db.update(
        _authVaultTable,
        values,
        where: 'email = ? AND server_url = ?',
        whereArgs: [normEmail, normUrl],
      );
      return;
    }
    await _loadJsonFallback();
    final key = _vaultKey(normEmail, normUrl);
    final existing = _fallbackAuthVault[key];
    if (existing != null) {
      _fallbackAuthVault[key] = existing.copyWith(
        failedAttempts: failedAttempts,
        lockedUntil: lockedUntil,
        clearLockedUntil: clearLockedUntil,
        lastOfflineAuthAt: lastOfflineAuthAt,
        updatedAt: nowIso,
      );
      await _persistJsonFallback();
    }
  }

  @override
  Future<List<OfflineVaultAccountSummary>> listRedactedSummaries({String? serverUrl}) async {
    final normUrl = (serverUrl ?? '').trim().toLowerCase();
    final db = await _getDatabase();
    if (db != null) {
      final rows = normUrl.isNotEmpty
          ? await db.query(
              _authVaultTable,
              where: 'server_url = ?',
              whereArgs: [normUrl],
              orderBy: 'updated_at DESC',
            )
          : await db.query(_authVaultTable, orderBy: 'updated_at DESC');
      return rows.map((r) => OfflineAuthVaultRecord.fromDbMap(r).toRedactedSummary()).toList();
    }
    await _loadJsonFallback();
    final records = normUrl.isNotEmpty
        ? _fallbackAuthVault.values.where((r) => r.serverUrl == normUrl).toList()
        : _fallbackAuthVault.values.toList();
    records.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return records.map((r) => r.toRedactedSummary()).toList();
  }

  @override
  Future<void> removeVaultRecord({required String email, required String serverUrl}) async {
    final normEmail = email.trim().toLowerCase();
    final normUrl = serverUrl.trim().toLowerCase();
    final db = await _getDatabase();
    if (db != null) {
      await db.delete(
        _authVaultTable,
        where: 'email = ? AND server_url = ?',
        whereArgs: [normEmail, normUrl],
      );
      return;
    }
    await _loadJsonFallback();
    _fallbackAuthVault.remove(_vaultKey(normEmail, normUrl));
    await _persistJsonFallback();
  }

  // --- Local Submission Drafts (`local_submission_drafts`) ---

  @override
  Future<void> upsertDraft(LocalSubmissionDraft draft) async {
    final db = await _getDatabase();
    if (db != null) {
      await db.insert(
        _draftsTable,
        draft.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return;
    }
    await _loadJsonFallback();
    _fallbackDrafts[draft.draftId] = draft;
    await _persistJsonFallback();
  }

  @override
  Future<List<LocalSubmissionDraft>> getDrafts({String? ownerUser}) async {
    final normOwner = (ownerUser ?? '').trim().toLowerCase();
    final db = await _getDatabase();
    if (db != null) {
      final rows = normOwner.isNotEmpty
          ? await db.query(
              _draftsTable,
              where: 'owner_user = ?',
              whereArgs: [normOwner],
              orderBy: 'updated_at DESC',
            )
          : await db.query(_draftsTable, orderBy: 'updated_at DESC');
      return rows.map((r) => LocalSubmissionDraft.fromDbMap(r)).toList();
    }
    await _loadJsonFallback();
    final items = normOwner.isNotEmpty
        ? _fallbackDrafts.values.where((d) => d.ownerUser == normOwner).toList()
        : _fallbackDrafts.values.toList();
    items.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return items;
  }

  @override
  Future<LocalSubmissionDraft?> getDraftById(String draftId) async {
    final db = await _getDatabase();
    if (db != null) {
      final rows = await db.query(
        _draftsTable,
        where: 'draft_id = ?',
        whereArgs: [draftId],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return LocalSubmissionDraft.fromDbMap(rows.first);
    }
    await _loadJsonFallback();
    return _fallbackDrafts[draftId];
  }

  @override
  Future<void> deleteDraft(String draftId, {bool deleteAttachedFiles = true}) async {
    final existing = await getDraftById(draftId);
    final db = await _getDatabase();
    if (db != null) {
      await db.delete(
        _draftsTable,
        where: 'draft_id = ?',
        whereArgs: [draftId],
      );
    } else {
      await _loadJsonFallback();
      _fallbackDrafts.remove(draftId);
      await _persistJsonFallback();
    }
    if (deleteAttachedFiles && existing != null) {
      await deleteMediaFile(existing.consentPhotoPath);
      await deleteMediaFile(existing.hcpPhotoPath);
    }
  }

  @override
  Future<int> getDraftCount({String? ownerUser}) async {
    return (await getDrafts(ownerUser: ownerUser)).length;
  }
}

/// Deterministic in-memory `OfflineAuthVaultStore` for unit & widget tests.
@visibleForTesting
class InMemoryOfflineAuthVaultStore implements OfflineAuthVaultStore {
  final Map<String, OfflineAuthVaultRecord> _records = {};

  Map<String, OfflineAuthVaultRecord> get rawRecords => Map.unmodifiable(_records);

  String _key(String email, String serverUrl) =>
      '${email.trim().toLowerCase()}::${serverUrl.trim().toLowerCase()}';

  @override
  Future<void> upsertVaultRecord(OfflineAuthVaultRecord record) async {
    _records[_key(record.email, record.serverUrl)] = record;
  }

  @override
  Future<OfflineAuthVaultRecord?> getVaultRecord({
    required String email,
    required String serverUrl,
  }) async {
    return _records[_key(email, serverUrl)];
  }

  @override
  Future<void> updateVaultAuthState({
    required String email,
    required String serverUrl,
    required int failedAttempts,
    String? lockedUntil,
    bool clearLockedUntil = false,
    String? lastOfflineAuthAt,
  }) async {
    final k = _key(email, serverUrl);
    final existing = _records[k];
    if (existing != null) {
      _records[k] = existing.copyWith(
        failedAttempts: failedAttempts,
        lockedUntil: lockedUntil,
        clearLockedUntil: clearLockedUntil,
        lastOfflineAuthAt: lastOfflineAuthAt,
        updatedAt: DateTime.now().toIso8601String(),
      );
    }
  }

  @override
  Future<List<OfflineVaultAccountSummary>> listRedactedSummaries({String? serverUrl}) async {
    final normUrl = (serverUrl ?? '').trim().toLowerCase();
    final items = normUrl.isNotEmpty
        ? _records.values.where((r) => r.serverUrl == normUrl).toList()
        : _records.values.toList();
    return items.map((r) => r.toRedactedSummary()).toList();
  }

  @override
  Future<void> removeVaultRecord({required String email, required String serverUrl}) async {
    _records.remove(_key(email, serverUrl));
  }
}

/// Deterministic in-memory `OfflineSyncStore` for unit & widget tests.
@visibleForTesting
class InMemoryOfflineSyncStore implements OfflineSyncStore {
  final List<OfflineQueueItem> _items = [];
  final Map<String, Map<String, String>> _idMaps = {};
  final Map<String, Uint8List> _media = {};
  int _seq = 1;

  List<OfflineQueueItem> get rawItems => List.unmodifiable(_items);
  Map<String, Uint8List> get rawMedia => Map.unmodifiable(_media);
  Map<String, Map<String, String>> get rawIdMaps => _idMaps;

  @override
  Future<void> enqueue(OfflineQueueItem item) async {
    _items.removeWhere((e) => e.localId == item.localId);
    _items.add(item.copyWith(id: item.id ?? _seq++));
  }

  @override
  Future<List<OfflineQueueItem>> getPendingItems({String? ownerUser}) async {
    final norm = (ownerUser ?? '').trim().toLowerCase();
    final filtered = norm.isNotEmpty
        ? _items.where((e) => e.ownerUser == norm).toList()
        : List<OfflineQueueItem>.from(_items);
    filtered.sort((a, b) {
      final pCmp = a.priority.compareTo(b.priority);
      if (pCmp != 0) return pCmp;
      return (a.id ?? 0).compareTo(b.id ?? 0);
    });
    return filtered;
  }

  @override
  Future<OfflineQueueItem?> getItemByLocalId(String localId) async {
    return _items.where((e) => e.localId == localId).firstOrNull;
  }

  @override
  Future<void> updateItemStatus(
    String localId, {
    required String status,
    int? retryCount,
    String? lastError,
    bool clearLastError = false,
    Map<String, dynamic>? updatedPayload,
  }) async {
    final idx = _items.indexWhere((e) => e.localId == localId);
    if (idx >= 0) {
      _items[idx] = _items[idx].copyWith(
        status: status,
        retryCount: retryCount,
        lastError: lastError,
        clearLastError: clearLastError,
        payload: updatedPayload,
        updatedAt: DateTime.now().toIso8601String(),
      );
    }
  }

  @override
  Future<void> removeItem(String localId, {bool deleteAttachedFiles = true}) async {
    final existing = await getItemByLocalId(localId);
    _items.removeWhere((e) => e.localId == localId);
    if (deleteAttachedFiles && existing != null) {
      await deleteMediaFile(existing.consentPhotoPath);
      await deleteMediaFile(existing.hcpPhotoPath);
    }
  }

  @override
  Future<int> getPendingCount({String? ownerUser}) async {
    return (await getPendingItems(ownerUser: ownerUser)).length;
  }

  @override
  Future<void> saveIdMapping({
    required String localId,
    required String serverId,
    required String ownerUser,
  }) async {
    _idMaps.putIfAbsent(ownerUser.trim().toLowerCase(), () => {})[localId] = serverId;
  }

  @override
  Future<Map<String, String>> getIdMappings({String? ownerUser}) async {
    final norm = (ownerUser ?? '').trim().toLowerCase();
    if (norm.isNotEmpty) {
      return Map<String, String>.from(_idMaps[norm] ?? const {});
    }
    final merged = <String, String>{};
    for (final m in _idMaps.values) {
      merged.addAll(m);
    }
    return merged;
  }

  @override
  Future<void> pruneIdMappingsIfQueueEmpty(String ownerUser) async {
    final norm = ownerUser.trim().toLowerCase();
    if ((await getPendingCount(ownerUser: norm)) == 0) {
      _idMaps.remove(norm);
    }
  }

  @override
  Future<String?> saveMediaBytes(String localId, String kind, Uint8List bytes) async {
    final key = 'mem://$localId/$kind.jpg';
    _media[key] = bytes;
    return key;
  }

  @override
  Future<Uint8List?> readMediaBytes(String path) async {
    return _media[path];
  }

  @override
  Future<void> deleteMediaFile(String? path) async {
    if (path != null) {
      _media.remove(path);
    }
  }
}

/// Deterministic in-memory `SubmissionDraftStore` for unit & widget tests.
@visibleForTesting
class InMemorySubmissionDraftStore implements SubmissionDraftStore {
  final Map<String, LocalSubmissionDraft> _drafts = {};
  final Map<String, Uint8List> _media = {};

  Map<String, LocalSubmissionDraft> get rawDrafts => Map.unmodifiable(_drafts);
  Map<String, Uint8List> get rawMedia => Map.unmodifiable(_media);

  @override
  Future<void> upsertDraft(LocalSubmissionDraft draft) async {
    _drafts[draft.draftId] = draft;
  }

  @override
  Future<List<LocalSubmissionDraft>> getDrafts({String? ownerUser}) async {
    final norm = (ownerUser ?? '').trim().toLowerCase();
    final list = norm.isNotEmpty
        ? _drafts.values.where((d) => d.ownerUser == norm).toList()
        : _drafts.values.toList();
    list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  @override
  Future<LocalSubmissionDraft?> getDraftById(String draftId) async {
    return _drafts[draftId];
  }

  @override
  Future<void> deleteDraft(String draftId, {bool deleteAttachedFiles = true}) async {
    final existing = _drafts.remove(draftId);
    if (deleteAttachedFiles && existing != null) {
      await deleteMediaFile(existing.consentPhotoPath);
      await deleteMediaFile(existing.hcpPhotoPath);
    }
  }

  @override
  Future<int> getDraftCount({String? ownerUser}) async {
    return (await getDrafts(ownerUser: ownerUser)).length;
  }

  @override
  Future<String?> saveMediaBytes(String localId, String kind, Uint8List bytes) async {
    final key = 'mem-draft://$localId/$kind.jpg';
    _media[key] = bytes;
    return key;
  }

  @override
  Future<Uint8List?> readMediaBytes(String path) async {
    return _media[path];
  }

  @override
  Future<void> deleteMediaFile(String? path) async {
    if (path != null) {
      _media.remove(path);
    }
  }
}

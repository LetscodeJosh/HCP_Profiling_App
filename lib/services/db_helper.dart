import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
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

/// Persisted offline queue item stored in SQLite (`pims_mcp_offline.db`).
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

/// Production SQLite Offline Sync Store (`pims_mcp_offline.db`).
/// Falls back cleanly to a protected JSON file in Application Support on desktop/headless platforms
/// where native SQLite bindings are unavailable.
class DbHelper implements OfflineSyncStore {
  DbHelper._internal();
  static final DbHelper instance = DbHelper._internal();

  static const String _dbName = 'pims_mcp_offline.db';
  static const int _dbVersion = 1;
  static const String _queueTable = 'offline_queue';
  static const String _idMapTable = 'offline_id_map';

  Database? _db;
  bool _useJsonFallback = false;
  List<OfflineQueueItem> _fallbackQueue = [];
  final Map<String, Map<String, String>> _fallbackIdMaps = {}; // owner -> {localId: serverId}
  bool _fallbackLoaded = false;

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
            CREATE TABLE $_queueTable (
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
            CREATE INDEX idx_offline_queue_owner_prio
            ON $_queueTable (owner_user, priority, id)
          ''');
          await db.execute('''
            CREATE TABLE $_idMapTable (
              local_id TEXT PRIMARY KEY,
              server_id TEXT NOT NULL,
              owner_user TEXT NOT NULL,
              created_at TEXT NOT NULL
            )
          ''');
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
      await file.writeAsString(jsonEncode({
        'queue': _fallbackQueue.map((e) => e.toDbMap()).toList(),
        'id_maps': _fallbackIdMaps,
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

  @override
  Future<Uint8List?> readMediaBytes(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) {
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
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (e) {
      AppLogger.d('DbHelper', 'Non-blocking offline media delete notice: $e');
    }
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

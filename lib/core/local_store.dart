/// 本地持久化接口与设备端实现（iOS 走 Keychain + SQLite v3，Web/测试走内存回退）。
library;

import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'acp_models.dart';
import 'local_store_search.dart';

export 'memory_local_store.dart';

/// 本地持久化接口：iOS 走 Keychain + SQLite，Web/测试走内存优雅回退。
abstract class LocalStore {
  Future<void> init();
  Future<ServerConfig> loadConfig();
  Future<void> saveConfig(ServerConfig config);
  Future<String> loadToken();
  Future<void> saveToken(String token);
  Future<String> getOrCreateClientId();
  Future<String?> loadLastSessionId({String serverId = 'default'});
  Future<void> saveLastSessionId(String? sessionId, {String serverId = 'default'});
  Future<List<SessionSummary>> loadSessions({String serverId = 'default'});
  Future<void> saveSessions(List<SessionSummary> sessions, {String serverId = 'default'});
  Future<List<ChatMessage>> loadMessages(String sessionId, {String serverId = 'default'});
  Future<void> saveMessages(
    String sessionId,
    List<ChatMessage> messages, {
    String serverId = 'default',
  });
  /// 跨会话离线全文搜索（0 联网、大小写不敏感，仅检索本地缓存消息）。
  Future<List<CrossSessionSearchHit>> searchCachedMessages(
    String query, {
    required String serverId,
    int limit = 60,
  });
  Future<List<BookmarkedMessage>> loadBookmarks({String serverId = 'default'});
  Future<void> saveBookmark(BookmarkedMessage bookmark, {String serverId = 'default'});
  Future<void> deleteBookmark(String id, {String serverId = 'default'});
  Future<String> loadDraft(String sessionId, {String serverId = 'default'});
  Future<void> saveDraft(String sessionId, String draft, {String serverId = 'default'});
  /// 扫描本地非空草稿索引，返回存在未发送草稿的会话 ID 集合（按 serverId 隔离）。
  Future<Set<String>> loadDraftSessionIds({required String serverId});
  Future<void> clearServerData(String serverId);
  Future<void> deleteSessionData(String sessionId, {String serverId = 'default'});
  Future<Set<String>> loadPinnedSessionIds({String serverId = 'default'});
  Future<void> savePinnedSessionIds(Set<String> ids, {String serverId = 'default'});
  Future<AppPreferences> loadPreferences();
  Future<void> savePreferences(AppPreferences prefs);
  Future<List<ServerProfile>> loadServerProfiles();
  Future<void> saveServerProfiles(List<ServerProfile> profiles);
  Future<String?> loadActiveServerId();
  Future<void> saveActiveServerId(String? id);
  Future<String> loadTokenForServer(String serverId);
  Future<void> saveTokenForServer(String serverId, String token);
  Future<Map<String, int>> loadSyncedUpdatedAt({String serverId = 'default'});
  Future<void> saveSyncedUpdatedAt(Map<String, int> map, {String serverId = 'default'});
  /// 读取本地会话别名映射（按 serverId 隔离）。
  Future<Map<String, String>> loadSessionAliases({String serverId = 'default'});
  Future<void> saveSessionAliases(Map<String, String> aliases, {String serverId = 'default'});
  /// 读取本地已归档隐藏的会话 ID 集合（按 serverId 隔离）。
  Future<Set<String>> loadArchivedSessionIds({String serverId = 'default'});
  Future<void> saveArchivedSessionIds(Set<String> ids, {String serverId = 'default'});
  /// 读取指定服务端的离线暂存待发提示词列表（按创建时间升序）。
  Future<List<OutboxPromptItem>> loadOutboxPrompts({required String serverId});
  /// 保存指定服务端的离线暂存待发提示词列表。
  Future<void> saveOutboxPrompts(List<OutboxPromptItem> items, {required String serverId});
}

class DeviceLocalStore implements LocalStore {
  static const _kConfig = 'agy_server_config_v1';
  static const _kClientId = 'agy_client_id_v1';
  static const _kLastSession = 'agy_last_session_v1';
  static const _kDraftPrefix = 'agy_draft_';
  static const _kTokenKey = 'agy_acp_bearer_token_v1';
  static const _kServerTokenPrefix = 'agy_acp_bearer_token_v2_';
  static const _kPinnedSessions = 'agy_pinned_sessions_v1';
  static const _kPreferences = 'agy_preferences_v1';
  static const _kServerProfiles = 'agy_server_profiles_v1';
  static const _kActiveServerId = 'agy_active_server_id_v1';
  static const _kSyncedUpdatedAt = 'agy_synced_updated_at_v1';
  static const _kSessionAliases = 'agy_session_aliases_v1';
  static const _kArchivedSessions = 'agy_archived_sessions_v1';

  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );
  SharedPreferences? _prefs;
  Database? _db;

  // Web 联调回退内存缓存（按 serverId 隔离）
  final Map<String, Map<String, List<ChatMessage>>> _memMessagesByServer = {};
  final Map<String, List<SessionSummary>> _memSessionsByServer = {};
  final Map<String, List<BookmarkedMessage>> _memBookmarksByServer = {};
  final Map<String, List<OutboxPromptItem>> _memOutboxByServer = {};
  String _memWebToken = '';
  final Map<String, String> _memServerTokens = {};

  String _normServerId(String serverId) {
    final trimmed = serverId.trim();
    return trimmed.isEmpty ? 'default' : trimmed;
  }

  String _scopedKey(String base, String serverId) {
    final sid = _normServerId(serverId);
    return sid == 'default' ? base : '${base}_$sid';
  }

  String _lastSessionKey(String serverId) => _scopedKey(_kLastSession, serverId);
  String _pinnedKey(String serverId) => _scopedKey(_kPinnedSessions, serverId);
  String _syncedUpdatedAtKey(String serverId) =>
      _scopedKey(_kSyncedUpdatedAt, serverId);
  String _aliasesKey(String serverId) => _scopedKey(_kSessionAliases, serverId);
  String _archivedKey(String serverId) =>
      _scopedKey(_kArchivedSessions, serverId);

  String _draftKey(String sessionId, String serverId) {
    final sid = _normServerId(serverId);
    return sid == 'default'
        ? '$_kDraftPrefix$sessionId'
        : '${_kDraftPrefix}srv_${sid}_$sessionId';
  }

  @override
  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    if (!kIsWeb) {
      final dbDir = await getDatabasesPath();
      final dbPath = p.join(dbDir, 'agy_mobile_cache.db');
      _db = await openDatabase(
        dbPath,
        version: 3,
        onCreate: (db, _) => _createV3Schema(db),
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            await _upgradeToV2Schema(db);
          }
          if (oldVersion < 3) {
            await _createOutboxTable(db);
          }
        },
      );
    }
  }

  Future<void> _upgradeToV2Schema(Database db) async {
    await db.execute('''
      CREATE TABLE sessions_v2 (
        server_id TEXT NOT NULL DEFAULT 'default', session_id TEXT NOT NULL,
        title TEXT NOT NULL, cwd TEXT NOT NULL, updated_at INTEGER NOT NULL,
        PRIMARY KEY (server_id, session_id))''');
    await db.execute('''
      INSERT INTO sessions_v2 (server_id, session_id, title, cwd, updated_at)
      SELECT 'default', session_id, title, cwd, updated_at FROM sessions''');
    await db.execute('DROP TABLE sessions');
    await db.execute('ALTER TABLE sessions_v2 RENAME TO sessions');
    await db.execute('''
      CREATE TABLE messages_v2 (
        server_id TEXT NOT NULL DEFAULT 'default', id TEXT NOT NULL,
        session_id TEXT NOT NULL, seq INTEGER NOT NULL, role TEXT NOT NULL,
        text TEXT NOT NULL, thinking TEXT NOT NULL, tool_calls_json TEXT NOT NULL,
        images_json TEXT NOT NULL, created_at INTEGER NOT NULL,
        PRIMARY KEY (server_id, session_id, seq))''');
    await db.execute('''
      INSERT INTO messages_v2 (
        server_id, id, session_id, seq, role, text, thinking,
        tool_calls_json, images_json, created_at)
      SELECT
        'default', id, session_id, seq, role, text, thinking,
        tool_calls_json, images_json, created_at FROM messages''');
    await db.execute('DROP TABLE messages');
    await db.execute('ALTER TABLE messages_v2 RENAME TO messages');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_messages_session ON messages (server_id, session_id, seq)',
    );
    await _createBookmarksTable(db);
  }

  Future<void> _createV2Schema(Database db) async {
    await db.execute('''
      CREATE TABLE sessions (
        server_id TEXT NOT NULL DEFAULT 'default', session_id TEXT NOT NULL,
        title TEXT NOT NULL, cwd TEXT NOT NULL, updated_at INTEGER NOT NULL,
        PRIMARY KEY (server_id, session_id))''');
    await db.execute('''
      CREATE TABLE messages (
        server_id TEXT NOT NULL DEFAULT 'default', id TEXT NOT NULL,
        session_id TEXT NOT NULL, seq INTEGER NOT NULL, role TEXT NOT NULL,
        text TEXT NOT NULL, thinking TEXT NOT NULL, tool_calls_json TEXT NOT NULL,
        images_json TEXT NOT NULL, created_at INTEGER NOT NULL,
        PRIMARY KEY (server_id, session_id, seq))''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_messages_session ON messages (server_id, session_id, seq)',
    );
    await _createBookmarksTable(db);
  }

  Future<void> _createV3Schema(Database db) async {
    await _createV2Schema(db);
    await _createOutboxTable(db);
  }

  Future<void> _createBookmarksTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS bookmarks (
        id TEXT PRIMARY KEY, server_id TEXT NOT NULL, session_id TEXT NOT NULL,
        session_title TEXT NOT NULL, text TEXT NOT NULL, saved_at INTEGER NOT NULL)''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_bookmarks_server_saved ON bookmarks (server_id, saved_at DESC)',
    );
  }

  Future<void> _createOutboxTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS outbox_prompts (
        id TEXT PRIMARY KEY, server_id TEXT NOT NULL, session_id TEXT NOT NULL,
        text TEXT NOT NULL, created_at INTEGER NOT NULL)''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_outbox_server_created ON outbox_prompts (server_id, created_at ASC)',
    );
  }

  @override
  Future<ServerConfig> loadConfig() async {
    final raw = _prefs?.getString(_kConfig);
    if (raw == null || raw.isEmpty) return const ServerConfig();
    try {
      final map = jsonDecode(raw);
      if (map is Map<String, dynamic>) {
        return ServerConfig.fromJson(map);
      }
    } catch (_) {
      // 旧配置 JSON 损坏时回退默认空配置，避免阻塞启动
    }
    return const ServerConfig();
  }

  @override
  Future<void> saveConfig(ServerConfig config) async {
    await _prefs?.setString(_kConfig, jsonEncode(config.toJson()));
  }

  @override
  Future<String> loadToken() async {
    if (kIsWeb) return _memWebToken;
    try {
      return (await _secureStorage.read(key: _kTokenKey)) ?? '';
    } catch (_) {
      return '';
    }
  }

  @override
  Future<void> saveToken(String token) async {
    final clean = token.trim();
    if (kIsWeb) {
      _memWebToken = clean;
      return;
    }
    if (clean.isEmpty) {
      await _secureStorage.delete(key: _kTokenKey);
    } else {
      await _secureStorage.write(key: _kTokenKey, value: clean);
    }
  }

  @override
  Future<String> getOrCreateClientId() async {
    final existing = _prefs?.getString(_kClientId);
    if (existing != null && existing.isNotEmpty) return existing;
    final rng = Random.secure();
    final hex = List.generate(
      12,
      (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final created = 'agy-ios-$hex';
    await _prefs?.setString(_kClientId, created);
    return created;
  }

  @override
  Future<String?> loadLastSessionId({String serverId = 'default'}) async =>
      _prefs?.getString(_lastSessionKey(serverId));

  @override
  Future<void> saveLastSessionId(
    String? sessionId, {
    String serverId = 'default',
  }) async {
    final key = _lastSessionKey(serverId);
    if (sessionId == null || sessionId.isEmpty) {
      await _prefs?.remove(key);
    } else {
      await _prefs?.setString(key, sessionId);
    }
  }

  @override
  Future<List<SessionSummary>> loadSessions({String serverId = 'default'}) async {
    final sid = _normServerId(serverId);
    final db = _db;
    if (db == null) {
      return List<SessionSummary>.from(_memSessionsByServer[sid] ?? const []);
    }
    final rows = await db.query(
      'sessions',
      where: 'server_id = ?',
      whereArgs: [sid],
      orderBy: 'updated_at DESC',
    );
    return rows.map(SessionSummary.fromMap).toList();
  }

  @override
  Future<void> saveSessions(
    List<SessionSummary> sessions, {
    String serverId = 'default',
  }) async {
    final sid = _normServerId(serverId);
    final db = _db;
    if (db == null) {
      _memSessionsByServer[sid] = List<SessionSummary>.from(sessions);
      return;
    }
    await db.transaction((txn) async {
      await txn.delete('sessions', where: 'server_id = ?', whereArgs: [sid]);
      for (final s in sessions) {
        await txn.insert(
          'sessions',
          {...s.toMap(), 'server_id': sid},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  @override
  Future<List<ChatMessage>> loadMessages(
    String sessionId, {
    String serverId = 'default',
  }) async {
    final sid = _normServerId(serverId);
    final db = _db;
    if (db == null) {
      return List<ChatMessage>.from(_memMessagesByServer[sid]?[sessionId] ?? const []);
    }
    final rows = await db.query(
      'messages',
      where: 'server_id = ? AND session_id = ?',
      whereArgs: [sid, sessionId],
      orderBy: 'seq ASC',
    );
    return rows.map(ChatMessage.fromDbMap).toList();
  }

  @override
  Future<void> saveMessages(
    String sessionId,
    List<ChatMessage> messages, {
    String serverId = 'default',
  }) async {
    final sid = _normServerId(serverId);
    final db = _db;
    if (db == null) {
      _memMessagesByServer.putIfAbsent(sid, () => {})[sessionId] =
          List<ChatMessage>.from(messages);
      return;
    }
    await db.transaction((txn) async {
      await txn.delete(
        'messages',
        where: 'server_id = ? AND session_id = ?',
        whereArgs: [sid, sessionId],
      );
      for (var i = 0; i < messages.length; i++) {
        await txn.insert(
          'messages',
          messages[i].toDbMap(sessionId, i, serverId: sid),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  @override
  Future<List<CrossSessionSearchHit>> searchCachedMessages(
    String query, {
    required String serverId,
    int limit = 60,
  }) async {
    final sid = _normServerId(serverId);
    final db = _db;
    if (db == null) {
      return searchInMemoryCachedMessages(
        query,
        sessions: _memSessionsByServer[sid] ?? const [],
        entries: (_memMessagesByServer[sid] ?? const {}).entries,
        limit: limit,
      );
    }
    return searchSqliteCachedMessages(db, serverId: sid, query: query, limit: limit);
  }

  @override
  Future<List<BookmarkedMessage>> loadBookmarks({String serverId = 'default'}) async {
    final sid = _normServerId(serverId);
    final db = _db;
    if (db == null) {
      return List<BookmarkedMessage>.from(_memBookmarksByServer[sid] ?? const []);
    }
    final rows = await db.query(
      'bookmarks',
      where: 'server_id = ?',
      whereArgs: [sid],
      orderBy: 'saved_at DESC',
    );
    return rows.map(BookmarkedMessage.fromMap).toList();
  }

  @override
  Future<void> saveBookmark(
    BookmarkedMessage bookmark, {
    String serverId = 'default',
  }) async {
    final sid = _normServerId(serverId);
    final db = _db;
    if (db == null) {
      final list = _memBookmarksByServer.putIfAbsent(sid, () => []);
      list.removeWhere((b) => b.id == bookmark.id);
      list.insert(0, bookmark);
      return;
    }
    await db.insert(
      'bookmarks',
      bookmark.toMap(serverId: sid),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> deleteBookmark(String id, {String serverId = 'default'}) async {
    final sid = _normServerId(serverId);
    final db = _db;
    if (db == null) {
      _memBookmarksByServer[sid]?.removeWhere((b) => b.id == id);
      return;
    }
    await db.delete('bookmarks', where: 'server_id = ? AND id = ?', whereArgs: [sid, id]);
  }

  @override
  Future<String> loadDraft(String sessionId, {String serverId = 'default'}) async =>
      _prefs?.getString(_draftKey(sessionId, serverId)) ?? '';

  @override
  Future<void> saveDraft(
    String sessionId,
    String draft, {
    String serverId = 'default',
  }) async {
    final key = _draftKey(sessionId, serverId);
    if (draft.isEmpty) {
      await _prefs?.remove(key);
    } else {
      await _prefs?.setString(key, draft);
    }
  }

  @override
  Future<Set<String>> loadDraftSessionIds({required String serverId}) async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    final sid = _normServerId(serverId);
    final prefix = sid == 'default' ? _kDraftPrefix : '${_kDraftPrefix}srv_${sid}_';
    return {
      for (final k in prefs.getKeys())
        if (k.startsWith(prefix) &&
            !(sid == 'default' && k.startsWith('${_kDraftPrefix}srv_')) &&
            k.length > prefix.length &&
            (prefs.getString(k) ?? '').trim().isNotEmpty)
          k.substring(prefix.length),
    };
  }

  @override
  Future<void> deleteSessionData(
    String sessionId, {
    String serverId = 'default',
  }) async {
    final srv = _normServerId(serverId);
    _memMessagesByServer[srv]?.remove(sessionId);
    _memSessionsByServer[srv]?.removeWhere((s) => s.sessionId == sessionId);
    _memOutboxByServer[srv]?.removeWhere((o) => o.sessionId == sessionId);
    final db = _db;
    if (db != null) {
      await db.transaction((txn) async {
        await txn.delete(
          'messages',
          where: 'server_id = ? AND session_id = ?',
          whereArgs: [srv, sessionId],
        );
        await txn.delete(
          'sessions',
          where: 'server_id = ? AND session_id = ?',
          whereArgs: [srv, sessionId],
        );
        await txn.delete(
          'outbox_prompts',
          where: 'server_id = ? AND session_id = ?',
          whereArgs: [srv, sessionId],
        );
      });
    }
    await _prefs?.remove(_draftKey(sessionId, srv));
    final synced = await loadSyncedUpdatedAt(serverId: srv);
    if (synced.remove(sessionId) != null) {
      await saveSyncedUpdatedAt(synced, serverId: srv);
    }
    final aliases = await loadSessionAliases(serverId: srv);
    if (aliases.remove(sessionId) != null) {
      await saveSessionAliases(aliases, serverId: srv);
    }
    final archived = await loadArchivedSessionIds(serverId: srv);
    if (archived.remove(sessionId)) {
      await saveArchivedSessionIds(archived, serverId: srv);
    }
  }

  @override
  Future<void> clearServerData(String serverId) async {
    final sid = _normServerId(serverId);
    _memSessionsByServer.remove(sid);
    _memMessagesByServer.remove(sid);
    _memBookmarksByServer.remove(sid);
    _memOutboxByServer.remove(sid);
    final db = _db;
    if (db != null) {
      await db.transaction((txn) async {
        await txn.delete('sessions', where: 'server_id = ?', whereArgs: [sid]);
        await txn.delete('messages', where: 'server_id = ?', whereArgs: [sid]);
        await txn.delete('bookmarks', where: 'server_id = ?', whereArgs: [sid]);
        await txn.delete('outbox_prompts', where: 'server_id = ?', whereArgs: [sid]);
      });
    }
    final prefs = _prefs;
    if (prefs != null) {
      await prefs.remove(_lastSessionKey(sid));
      await prefs.remove(_pinnedKey(sid));
      await prefs.remove(_syncedUpdatedAtKey(sid));
      await prefs.remove(_aliasesKey(sid));
      await prefs.remove(_archivedKey(sid));
      final nonDefaultPrefix = '${_kDraftPrefix}srv_${sid}_';
      final anyNonDefaultPrefix = '${_kDraftPrefix}srv_';
      final keysToRemove = prefs.getKeys().where((k) {
        if (sid == 'default') {
          return k.startsWith(_kDraftPrefix) &&
              !k.startsWith(anyNonDefaultPrefix);
        }
        return k.startsWith(nonDefaultPrefix);
      }).toList();
      for (final k in keysToRemove) {
        await prefs.remove(k);
      }
    }
  }

  Set<String> _readStringSet(String key) {
    final list = _prefs?.getStringList(key);
    if (list == null) return <String>{};
    return list.where((e) => e.isNotEmpty).toSet();
  }

  Future<void> _writeStringSet(String key, Set<String> ids) async {
    await _prefs?.setStringList(key, ids.where((e) => e.isNotEmpty).toList());
  }

  Map<String, dynamic>? _readJsonMap(String key) {
    final raw = _prefs?.getString(key);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {
      // 损坏的元数据缓存按缺失处理，交由远端刷新重写
    }
    return null;
  }

  @override
  Future<Set<String>> loadPinnedSessionIds({String serverId = 'default'}) async =>
      _readStringSet(_pinnedKey(serverId));

  @override
  Future<void> savePinnedSessionIds(
    Set<String> ids, {
    String serverId = 'default',
  }) =>
      _writeStringSet(_pinnedKey(serverId), ids);

  @override
  Future<AppPreferences> loadPreferences() async {
    final map = _readJsonMap(_kPreferences);
    return map == null ? const AppPreferences() : AppPreferences.fromJson(map);
  }

  @override
  Future<void> savePreferences(AppPreferences prefs) async {
    await _prefs?.setString(_kPreferences, jsonEncode(prefs.toJson()));
  }

  @override
  Future<List<ServerProfile>> loadServerProfiles() async {
    final raw = _prefs?.getString(_kServerProfiles);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          final list = decoded
              .whereType<Map<String, dynamic>>()
              .map(ServerProfile.fromJson)
              .toList();
          if (list.isNotEmpty) return list;
        }
      } catch (_) {
        // 多服务器列表缓存格式异常时回落到旧版单配置迁移逻辑
      }
    }

    // 零丢失迁移：若首次升级且旧单配置已配置，自动迁移为 id='default' 档案并继承旧 Token
    final legacy = await loadConfig();
    if (legacy.isConfigured) {
      final migrated = [ServerProfile(id: 'default', config: legacy)];
      await saveServerProfiles(migrated);
      if ((await loadActiveServerId()) == null) {
        await saveActiveServerId('default');
      }
      final legacyToken = await loadToken();
      if (legacyToken.isNotEmpty &&
          (await loadTokenForServer('default')).isEmpty) {
        await saveTokenForServer('default', legacyToken);
      }
      return migrated;
    }
    return const [];
  }

  @override
  Future<void> saveServerProfiles(List<ServerProfile> profiles) async {
    await _prefs?.setString(
      _kServerProfiles,
      jsonEncode(profiles.map((e) => e.toJson()).toList()),
    );
  }

  @override
  Future<String?> loadActiveServerId() async {
    final raw = _prefs?.getString(_kActiveServerId);
    return (raw == null || raw.isEmpty) ? null : raw;
  }

  @override
  Future<void> saveActiveServerId(String? id) async {
    if (id == null || id.isEmpty) {
      await _prefs?.remove(_kActiveServerId);
    } else {
      await _prefs?.setString(_kActiveServerId, id);
    }
  }

  @override
  Future<String> loadTokenForServer(String serverId) async {
    if (kIsWeb) {
      final v2 = _memServerTokens[serverId];
      if (v2 != null && v2.isNotEmpty) return v2;
      return serverId == 'default' ? _memWebToken : '';
    }
    try {
      final v2 = await _secureStorage.read(key: '$_kServerTokenPrefix$serverId');
      if (v2 != null && v2.isNotEmpty) return v2;
    } catch (_) {
      // Keychain/KeyStore 读取失败时回退旧键或返回空令牌
    }
    return serverId == 'default' ? loadToken() : '';
  }

  @override
  Future<void> saveTokenForServer(String serverId, String token) async {
    final clean = token.trim();
    if (kIsWeb) {
      if (clean.isEmpty) {
        _memServerTokens.remove(serverId);
      } else {
        _memServerTokens[serverId] = clean;
      }
      return;
    }
    final key = '$_kServerTokenPrefix$serverId';
    if (clean.isEmpty) {
      await _secureStorage.delete(key: key);
    } else {
      await _secureStorage.write(key: key, value: clean);
    }
  }

  @override
  Future<Map<String, int>> loadSyncedUpdatedAt({String serverId = 'default'}) async {
    final decoded = _readJsonMap(_syncedUpdatedAtKey(serverId));
    if (decoded == null) return {};
    return {
      for (final e in decoded.entries)
        if (e.value is num) e.key: (e.value as num).toInt(),
    };
  }

  @override
  Future<void> saveSyncedUpdatedAt(
    Map<String, int> map, {
    String serverId = 'default',
  }) async {
    await _prefs?.setString(_syncedUpdatedAtKey(serverId), jsonEncode(map));
  }

  @override
  Future<Map<String, String>> loadSessionAliases({String serverId = 'default'}) async {
    final decoded = _readJsonMap(_aliasesKey(serverId));
    if (decoded == null) return {};
    return {
      for (final e in decoded.entries)
        if (e.value is String && (e.value as String).trim().isNotEmpty)
          e.key: (e.value as String).trim(),
    };
  }

  @override
  Future<void> saveSessionAliases(
    Map<String, String> aliases, {
    String serverId = 'default',
  }) async {
    await _prefs?.setString(_aliasesKey(serverId), jsonEncode(aliases));
  }

  @override
  Future<Set<String>> loadArchivedSessionIds({String serverId = 'default'}) async =>
      _readStringSet(_archivedKey(serverId));

  @override
  Future<void> saveArchivedSessionIds(
    Set<String> ids, {
    String serverId = 'default',
  }) =>
      _writeStringSet(_archivedKey(serverId), ids);

  @override
  Future<List<OutboxPromptItem>> loadOutboxPrompts({required String serverId}) async {
    final sid = _normServerId(serverId);
    final db = _db;
    if (db == null) return List<OutboxPromptItem>.from(_memOutboxByServer[sid] ?? const []);
    final rows = await db.query(
      'outbox_prompts',
      columns: const ['id', 'server_id', 'session_id', 'text', 'created_at'],
      where: 'server_id = ?',
      whereArgs: [sid],
      orderBy: 'created_at ASC',
    );
    return rows.map(OutboxPromptItem.fromDbMap).toList();
  }

  @override
  Future<void> saveOutboxPrompts(List<OutboxPromptItem> items, {required String serverId}) async {
    final sid = _normServerId(serverId);
    final db = _db;
    if (db == null) {
      _memOutboxByServer[sid] = List<OutboxPromptItem>.from(items);
      return;
    }
    await db.transaction((txn) async {
      await txn.delete('outbox_prompts', where: 'server_id = ?', whereArgs: [sid]);
      for (final item in items) {
        await txn.insert('outbox_prompts', item.toDbMap(serverId: sid), conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }
}

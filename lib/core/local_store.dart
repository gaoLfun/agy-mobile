import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'acp_models.dart';

/// 本地持久化接口：iOS 走 Keychain + SQLite，Web/测试走内存优雅回退。
abstract class LocalStore {
  Future<void> init();
  Future<ServerConfig> loadConfig();
  Future<void> saveConfig(ServerConfig config);
  Future<String> loadToken();
  Future<void> saveToken(String token);
  Future<String> getOrCreateClientId();
  Future<String?> loadLastSessionId();
  Future<void> saveLastSessionId(String? sessionId);
  Future<List<SessionSummary>> loadSessions({String serverId = 'default'});
  Future<void> saveSessions(
    List<SessionSummary> sessions, {
    String serverId = 'default',
  });
  Future<List<ChatMessage>> loadMessages(
    String sessionId, {
    String serverId = 'default',
  });
  Future<void> saveMessages(
    String sessionId,
    List<ChatMessage> messages, {
    String serverId = 'default',
  });
  Future<List<BookmarkedMessage>> loadBookmarks({String serverId = 'default'});
  Future<void> saveBookmark(
    BookmarkedMessage bookmark, {
    String serverId = 'default',
  });
  Future<void> deleteBookmark(String id, {String serverId = 'default'});
  Future<String> loadDraft(String sessionId);
  Future<void> saveDraft(String sessionId, String draft);
  Future<Set<String>> loadPinnedSessionIds();
  Future<void> savePinnedSessionIds(Set<String> ids);
  Future<AppPreferences> loadPreferences();
  Future<void> savePreferences(AppPreferences prefs);
  Future<List<ServerProfile>> loadServerProfiles();
  Future<void> saveServerProfiles(List<ServerProfile> profiles);
  Future<String?> loadActiveServerId();
  Future<void> saveActiveServerId(String? id);
  Future<String> loadTokenForServer(String serverId);
  Future<void> saveTokenForServer(String serverId, String token);
  Future<Map<String, int>> loadSyncedUpdatedAt();
  Future<void> saveSyncedUpdatedAt(Map<String, int> map);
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

  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );
  SharedPreferences? _prefs;
  Database? _db;

  // Web 联调回退内存缓存（按 serverId 隔离）
  final Map<String, Map<String, List<ChatMessage>>> _memMessagesByServer = {};
  final Map<String, List<SessionSummary>> _memSessionsByServer = {};
  final Map<String, List<BookmarkedMessage>> _memBookmarksByServer = {};
  String _memWebToken = '';
  final Map<String, String> _memServerTokens = {};

  String _normServerId(String serverId) {
    final trimmed = serverId.trim();
    return trimmed.isEmpty ? 'default' : trimmed;
  }

  @override
  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    if (!kIsWeb) {
      final dbDir = await getDatabasesPath();
      final dbPath = p.join(dbDir, 'agy_mobile_cache.db');
      _db = await openDatabase(
        dbPath,
        version: 2,
        onCreate: (db, _) async {
          await _createV2Schema(db);
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            await db.execute('''
              CREATE TABLE sessions_v2 (
                server_id TEXT NOT NULL DEFAULT 'default',
                session_id TEXT NOT NULL,
                title TEXT NOT NULL,
                cwd TEXT NOT NULL,
                updated_at INTEGER NOT NULL,
                PRIMARY KEY (server_id, session_id)
              )
            ''');
            await db.execute('''
              INSERT INTO sessions_v2 (server_id, session_id, title, cwd, updated_at)
              SELECT 'default', session_id, title, cwd, updated_at FROM sessions
            ''');
            await db.execute('DROP TABLE sessions');
            await db.execute('ALTER TABLE sessions_v2 RENAME TO sessions');

            await db.execute('''
              CREATE TABLE messages_v2 (
                server_id TEXT NOT NULL DEFAULT 'default',
                id TEXT NOT NULL,
                session_id TEXT NOT NULL,
                seq INTEGER NOT NULL,
                role TEXT NOT NULL,
                text TEXT NOT NULL,
                thinking TEXT NOT NULL,
                tool_calls_json TEXT NOT NULL,
                images_json TEXT NOT NULL,
                created_at INTEGER NOT NULL,
                PRIMARY KEY (server_id, session_id, seq)
              )
            ''');
            await db.execute('''
              INSERT INTO messages_v2 (
                server_id, id, session_id, seq, role, text, thinking,
                tool_calls_json, images_json, created_at
              )
              SELECT
                'default', id, session_id, seq, role, text, thinking,
                tool_calls_json, images_json, created_at
              FROM messages
            ''');
            await db.execute('DROP TABLE messages');
            await db.execute('ALTER TABLE messages_v2 RENAME TO messages');
            await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_messages_session ON messages (server_id, session_id, seq)',
            );
            await _createBookmarksTable(db);
          }
        },
      );
    }
  }

  Future<void> _createV2Schema(Database db) async {
    await db.execute('''
      CREATE TABLE sessions (
        server_id TEXT NOT NULL DEFAULT 'default',
        session_id TEXT NOT NULL,
        title TEXT NOT NULL,
        cwd TEXT NOT NULL,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (server_id, session_id)
      )
    ''');
    await db.execute('''
      CREATE TABLE messages (
        server_id TEXT NOT NULL DEFAULT 'default',
        id TEXT NOT NULL,
        session_id TEXT NOT NULL,
        seq INTEGER NOT NULL,
        role TEXT NOT NULL,
        text TEXT NOT NULL,
        thinking TEXT NOT NULL,
        tool_calls_json TEXT NOT NULL,
        images_json TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        PRIMARY KEY (server_id, session_id, seq)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_messages_session ON messages (server_id, session_id, seq)',
    );
    await _createBookmarksTable(db);
  }

  Future<void> _createBookmarksTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS bookmarks (
        id TEXT PRIMARY KEY,
        server_id TEXT NOT NULL,
        session_id TEXT NOT NULL,
        session_title TEXT NOT NULL,
        text TEXT NOT NULL,
        saved_at INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_bookmarks_server_saved ON bookmarks (server_id, saved_at DESC)',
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
    } catch (_) {}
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
  Future<String?> loadLastSessionId() async => _prefs?.getString(_kLastSession);

  @override
  Future<void> saveLastSessionId(String? sessionId) async {
    if (sessionId == null || sessionId.isEmpty) {
      await _prefs?.remove(_kLastSession);
    } else {
      await _prefs?.setString(_kLastSession, sessionId);
    }
  }

  @override
  Future<List<SessionSummary>> loadSessions({
    String serverId = 'default',
  }) async {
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
      return List<ChatMessage>.from(
        _memMessagesByServer[sid]?[sessionId] ?? const [],
      );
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
  Future<List<BookmarkedMessage>> loadBookmarks({
    String serverId = 'default',
  }) async {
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
  Future<void> deleteBookmark(
    String id, {
    String serverId = 'default',
  }) async {
    final sid = _normServerId(serverId);
    final db = _db;
    if (db == null) {
      _memBookmarksByServer[sid]?.removeWhere((b) => b.id == id);
      return;
    }
    await db.delete(
      'bookmarks',
      where: 'server_id = ? AND id = ?',
      whereArgs: [sid, id],
    );
  }

  @override
  Future<String> loadDraft(String sessionId) async =>
      _prefs?.getString('$_kDraftPrefix$sessionId') ?? '';

  @override
  Future<void> saveDraft(String sessionId, String draft) async {
    if (draft.isEmpty) {
      await _prefs?.remove('$_kDraftPrefix$sessionId');
    } else {
      await _prefs?.setString('$_kDraftPrefix$sessionId', draft);
    }
  }

  @override
  Future<Set<String>> loadPinnedSessionIds() async {
    final list = _prefs?.getStringList(_kPinnedSessions);
    if (list == null) return <String>{};
    return list.where((e) => e.isNotEmpty).toSet();
  }

  @override
  Future<void> savePinnedSessionIds(Set<String> ids) async {
    await _prefs?.setStringList(
      _kPinnedSessions,
      ids.where((e) => e.isNotEmpty).toList(),
    );
  }

  @override
  Future<AppPreferences> loadPreferences() async {
    final raw = _prefs?.getString(_kPreferences);
    if (raw == null || raw.isEmpty) return const AppPreferences();
    try {
      final map = jsonDecode(raw);
      if (map is Map<String, dynamic>) {
        return AppPreferences.fromJson(map);
      }
    } catch (_) {}
    return const AppPreferences();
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
      } catch (_) {}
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
    if (raw == null || raw.isEmpty) return null;
    return raw;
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
    } catch (_) {}
    if (serverId == 'default') {
      return loadToken();
    }
    return '';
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
  Future<Map<String, int>> loadSyncedUpdatedAt() async {
    final raw = _prefs?.getString(_kSyncedUpdatedAt);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final out = <String, int>{};
        decoded.forEach((key, value) {
          if (value is num) out[key] = value.toInt();
        });
        return out;
      }
    } catch (_) {}
    return {};
  }

  @override
  Future<void> saveSyncedUpdatedAt(Map<String, int> map) async {
    await _prefs?.setString(_kSyncedUpdatedAt, jsonEncode(map));
  }
}

/// 纯内存存储实现（供单元测试与 Golden 金图测试使用）。
class MemoryLocalStore implements LocalStore {
  ServerConfig config;
  String token;
  String clientId;
  String? lastSessionId;
  List<SessionSummary> sessions;
  final Map<String, List<ChatMessage>> messages;
  final Map<String, List<SessionSummary>> _sessionsByServer = {};
  final Map<String, Map<String, List<ChatMessage>>> _messagesByServer = {};
  final Map<String, List<BookmarkedMessage>> _bookmarksByServer = {};
  final Map<String, String> drafts = {};
  Set<String> pinnedSessionIds;
  AppPreferences preferences;
  List<ServerProfile> serverProfiles;
  String? activeServerId;
  final Map<String, String> serverTokens;
  Map<String, int> syncedUpdatedAt;

  MemoryLocalStore({
    this.config = const ServerConfig(),
    this.token = '',
    this.clientId = 'test-client-1',
    this.lastSessionId,
    List<SessionSummary>? sessions,
    Map<String, List<ChatMessage>>? messages,
    List<BookmarkedMessage>? bookmarks,
    Set<String>? pinnedSessionIds,
    AppPreferences? preferences,
    List<ServerProfile>? serverProfiles,
    this.activeServerId,
    Map<String, String>? serverTokens,
    Map<String, int>? syncedUpdatedAt,
  })  : sessions = sessions ?? [],
        messages = messages ?? {},
        pinnedSessionIds = pinnedSessionIds ?? <String>{},
        preferences = preferences ?? const AppPreferences(),
        serverProfiles = serverProfiles ?? [],
        serverTokens = serverTokens ?? {},
        syncedUpdatedAt = syncedUpdatedAt ?? {} {
    if (bookmarks != null && bookmarks.isNotEmpty) {
      _bookmarksByServer['default'] = List<BookmarkedMessage>.from(bookmarks);
    }
  }

  String _normServerId(String serverId) {
    final trimmed = serverId.trim();
    return trimmed.isEmpty ? 'default' : trimmed;
  }

  @override
  Future<void> init() async {}

  @override
  Future<ServerConfig> loadConfig() async => config;

  @override
  Future<void> saveConfig(ServerConfig c) async => config = c;

  @override
  Future<String> loadToken() async => token;

  @override
  Future<void> saveToken(String t) async => token = t;

  @override
  Future<String> getOrCreateClientId() async => clientId;

  @override
  Future<String?> loadLastSessionId() async => lastSessionId;

  @override
  Future<void> saveLastSessionId(String? s) async => lastSessionId = s;

  @override
  Future<List<SessionSummary>> loadSessions({
    String serverId = 'default',
  }) async {
    final sid = _normServerId(serverId);
    if (sid == 'default') return List<SessionSummary>.from(sessions);
    return List<SessionSummary>.from(_sessionsByServer[sid] ?? const []);
  }

  @override
  Future<void> saveSessions(
    List<SessionSummary> s, {
    String serverId = 'default',
  }) async {
    final sid = _normServerId(serverId);
    if (sid == 'default') {
      sessions = List<SessionSummary>.from(s);
    } else {
      _sessionsByServer[sid] = List<SessionSummary>.from(s);
    }
  }

  @override
  Future<List<ChatMessage>> loadMessages(
    String sessionId, {
    String serverId = 'default',
  }) async {
    final sid = _normServerId(serverId);
    if (sid == 'default') {
      return List<ChatMessage>.from(messages[sessionId] ?? const []);
    }
    return List<ChatMessage>.from(
      _messagesByServer[sid]?[sessionId] ?? const [],
    );
  }

  @override
  Future<void> saveMessages(
    String sessionId,
    List<ChatMessage> m, {
    String serverId = 'default',
  }) async {
    final sid = _normServerId(serverId);
    if (sid == 'default') {
      messages[sessionId] = List<ChatMessage>.from(m);
    } else {
      _messagesByServer.putIfAbsent(sid, () => {})[sessionId] =
          List<ChatMessage>.from(m);
    }
  }

  @override
  Future<List<BookmarkedMessage>> loadBookmarks({
    String serverId = 'default',
  }) async {
    final sid = _normServerId(serverId);
    final list = List<BookmarkedMessage>.from(
      _bookmarksByServer[sid] ?? const [],
    );
    list.sort((a, b) => b.savedAt.compareTo(a.savedAt));
    return list;
  }

  @override
  Future<void> saveBookmark(
    BookmarkedMessage bookmark, {
    String serverId = 'default',
  }) async {
    final sid = _normServerId(serverId);
    final list = _bookmarksByServer.putIfAbsent(sid, () => []);
    list.removeWhere((b) => b.id == bookmark.id);
    list.insert(0, bookmark);
  }

  @override
  Future<void> deleteBookmark(
    String id, {
    String serverId = 'default',
  }) async {
    final sid = _normServerId(serverId);
    _bookmarksByServer[sid]?.removeWhere((b) => b.id == id);
  }

  @override
  Future<String> loadDraft(String sid) async => drafts[sid] ?? '';

  @override
  Future<void> saveDraft(String sid, String d) async => drafts[sid] = d;

  @override
  Future<Set<String>> loadPinnedSessionIds() async =>
      Set<String>.from(pinnedSessionIds);

  @override
  Future<void> savePinnedSessionIds(Set<String> ids) async =>
      pinnedSessionIds = Set<String>.from(ids);

  @override
  Future<AppPreferences> loadPreferences() async => preferences;

  @override
  Future<void> savePreferences(AppPreferences prefs) async =>
      preferences = prefs;

  @override
  Future<List<ServerProfile>> loadServerProfiles() async {
    if (serverProfiles.isNotEmpty) {
      return List<ServerProfile>.from(serverProfiles);
    }
    if (config.isConfigured) {
      serverProfiles = [ServerProfile(id: 'default', config: config)];
      activeServerId ??= 'default';
      if (token.trim().isNotEmpty &&
          (serverTokens['default'] ?? '').isEmpty) {
        serverTokens['default'] = token.trim();
      }
      return List<ServerProfile>.from(serverProfiles);
    }
    return const [];
  }

  @override
  Future<void> saveServerProfiles(List<ServerProfile> profiles) async =>
      serverProfiles = List<ServerProfile>.from(profiles);

  @override
  Future<String?> loadActiveServerId() async => activeServerId;

  @override
  Future<void> saveActiveServerId(String? id) async => activeServerId = id;

  @override
  Future<String> loadTokenForServer(String serverId) async {
    final v2 = serverTokens[serverId];
    if (v2 != null && v2.isNotEmpty) return v2;
    return serverId == 'default' ? token : '';
  }

  @override
  Future<void> saveTokenForServer(String serverId, String t) async {
    final clean = t.trim();
    if (clean.isEmpty) {
      serverTokens.remove(serverId);
    } else {
      serverTokens[serverId] = clean;
    }
  }

  @override
  Future<Map<String, int>> loadSyncedUpdatedAt() async =>
      Map<String, int>.from(syncedUpdatedAt);

  @override
  Future<void> saveSyncedUpdatedAt(Map<String, int> map) async =>
      syncedUpdatedAt = Map<String, int>.from(map);
}

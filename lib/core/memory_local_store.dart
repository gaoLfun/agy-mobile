/// 纯内存本地存储实现（供单元测试、Widget 测试与 Golden 金图测试使用）。
library;

import 'acp_models.dart';
import 'local_store.dart';
import 'local_store_search.dart';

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
  final Map<String, Map<String, String>> _draftsByServer = {};
  Set<String> pinnedSessionIds;
  final Map<String, Set<String>> _pinnedByServer = {};
  AppPreferences preferences;
  List<ServerProfile> serverProfiles;
  String? activeServerId;
  final Map<String, String> serverTokens;
  Map<String, int> syncedUpdatedAt;
  final Map<String, Map<String, int>> _syncedUpdatedAtByServer = {};
  Map<String, String> sessionAliases;
  final Map<String, Map<String, String>> _aliasesByServer = {};
  Set<String> archivedSessionIds;
  final Map<String, Set<String>> _archivedByServer = {};
  final Map<String, List<OutboxPromptItem>> _outboxByServer = {};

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
    Map<String, String>? sessionAliases,
    Set<String>? archivedSessionIds,
  })  : sessions = sessions ?? [],
        messages = messages ?? {},
        pinnedSessionIds = pinnedSessionIds ?? <String>{},
        preferences = preferences ?? const AppPreferences(),
        serverProfiles = serverProfiles ?? [],
        serverTokens = serverTokens ?? {},
        syncedUpdatedAt = syncedUpdatedAt ?? {},
        sessionAliases = sessionAliases ?? {},
        archivedSessionIds = archivedSessionIds ?? <String>{} {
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

  final Map<String, String?> _lastSessionIdByServer = {};

  @override
  Future<String?> loadLastSessionId({String serverId = 'default'}) async {
    final sid = _normServerId(serverId);
    if (sid == 'default') return lastSessionId;
    return _lastSessionIdByServer[sid];
  }

  @override
  Future<void> saveLastSessionId(
    String? s, {
    String serverId = 'default',
  }) async {
    final sid = _normServerId(serverId);
    if (sid == 'default') {
      lastSessionId = s;
    } else {
      _lastSessionIdByServer[sid] = s;
    }
  }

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
  Future<List<CrossSessionSearchHit>> searchCachedMessages(
    String query, {
    required String serverId,
    int limit = 60,
  }) async {
    final sid = _normServerId(serverId);
    if (sid == 'default') {
      return searchInMemoryCachedMessages(
        query,
        sessions: sessions,
        entries: messages.entries,
        limit: limit,
      );
    }
    return searchInMemoryCachedMessages(
      query,
      sessions: _sessionsByServer[sid] ?? const [],
      entries: (_messagesByServer[sid] ?? const {}).entries,
      limit: limit,
    );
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
  Future<String> loadDraft(String sid, {String serverId = 'default'}) async {
    final srv = _normServerId(serverId);
    if (srv == 'default') return drafts[sid] ?? '';
    return _draftsByServer[srv]?[sid] ?? '';
  }

  @override
  Future<void> saveDraft(
    String sid,
    String d, {
    String serverId = 'default',
  }) async {
    final srv = _normServerId(serverId);
    if (srv == 'default') {
      if (d.isEmpty) {
        drafts.remove(sid);
      } else {
        drafts[sid] = d;
      }
    } else {
      if (d.isEmpty) {
        _draftsByServer[srv]?.remove(sid);
      } else {
        _draftsByServer.putIfAbsent(srv, () => {})[sid] = d;
      }
    }
  }

  @override
  Future<Set<String>> loadDraftSessionIds({required String serverId}) async {
    final srv = _normServerId(serverId);
    final map = srv == 'default' ? drafts : (_draftsByServer[srv] ?? const {});
    return {
      for (final e in map.entries)
        if (e.key.isNotEmpty && e.value.trim().isNotEmpty) e.key,
    };
  }

  @override
  Future<void> deleteSessionData(
    String sessionId, {
    String serverId = 'default',
  }) async {
    final srv = _normServerId(serverId);
    if (srv == 'default') {
      sessions.removeWhere((s) => s.sessionId == sessionId);
      messages.remove(sessionId);
      drafts.remove(sessionId);
      syncedUpdatedAt.remove(sessionId);
      sessionAliases.remove(sessionId);
      archivedSessionIds.remove(sessionId);
    } else {
      _sessionsByServer[srv]?.removeWhere((s) => s.sessionId == sessionId);
      _messagesByServer[srv]?.remove(sessionId);
      _draftsByServer[srv]?.remove(sessionId);
      _syncedUpdatedAtByServer[srv]?.remove(sessionId);
      _aliasesByServer[srv]?.remove(sessionId);
      _archivedByServer[srv]?.remove(sessionId);
    }
    _outboxByServer[srv]?.removeWhere((o) => o.sessionId == sessionId);
  }

  @override
  Future<void> clearServerData(String serverId) async {
    final srv = _normServerId(serverId);
    if (srv == 'default') {
      lastSessionId = null;
      sessions = [];
      messages.clear();
      drafts.clear();
      pinnedSessionIds = <String>{};
      syncedUpdatedAt = {};
      sessionAliases = {};
      archivedSessionIds = <String>{};
    } else {
      _lastSessionIdByServer.remove(srv);
      _sessionsByServer.remove(srv);
      _messagesByServer.remove(srv);
      _draftsByServer.remove(srv);
      _pinnedByServer.remove(srv);
      _syncedUpdatedAtByServer.remove(srv);
      _aliasesByServer.remove(srv);
      _archivedByServer.remove(srv);
    }
    _bookmarksByServer.remove(srv);
    _outboxByServer.remove(srv);
  }

  @override
  Future<Set<String>> loadPinnedSessionIds({
    String serverId = 'default',
  }) async {
    final sid = _normServerId(serverId);
    if (sid == 'default') return Set<String>.from(pinnedSessionIds);
    return Set<String>.from(_pinnedByServer[sid] ?? const <String>{});
  }

  @override
  Future<void> savePinnedSessionIds(
    Set<String> ids, {
    String serverId = 'default',
  }) async {
    final sid = _normServerId(serverId);
    if (sid == 'default') {
      pinnedSessionIds = Set<String>.from(ids);
    } else {
      _pinnedByServer[sid] = Set<String>.from(ids);
    }
  }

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
  Future<Map<String, int>> loadSyncedUpdatedAt({
    String serverId = 'default',
  }) async {
    final sid = _normServerId(serverId);
    if (sid == 'default') return Map<String, int>.from(syncedUpdatedAt);
    return Map<String, int>.from(_syncedUpdatedAtByServer[sid] ?? const {});
  }

  @override
  Future<void> saveSyncedUpdatedAt(
    Map<String, int> map, {
    String serverId = 'default',
  }) async {
    final sid = _normServerId(serverId);
    if (sid == 'default') {
      syncedUpdatedAt = Map<String, int>.from(map);
    } else {
      _syncedUpdatedAtByServer[sid] = Map<String, int>.from(map);
    }
  }

  @override
  Future<Map<String, String>> loadSessionAliases({
    String serverId = 'default',
  }) async {
    final sid = _normServerId(serverId);
    if (sid == 'default') return Map<String, String>.from(sessionAliases);
    return Map<String, String>.from(_aliasesByServer[sid] ?? const {});
  }

  @override
  Future<void> saveSessionAliases(
    Map<String, String> aliases, {
    String serverId = 'default',
  }) async {
    final sid = _normServerId(serverId);
    if (sid == 'default') {
      sessionAliases = Map<String, String>.from(aliases);
    } else {
      _aliasesByServer[sid] = Map<String, String>.from(aliases);
    }
  }

  @override
  Future<Set<String>> loadArchivedSessionIds({
    String serverId = 'default',
  }) async {
    final sid = _normServerId(serverId);
    if (sid == 'default') return Set<String>.from(archivedSessionIds);
    return Set<String>.from(_archivedByServer[sid] ?? const <String>{});
  }

  @override
  Future<void> saveArchivedSessionIds(
    Set<String> ids, {
    String serverId = 'default',
  }) async {
    final sid = _normServerId(serverId);
    if (sid == 'default') {
      archivedSessionIds = Set<String>.from(ids);
    } else {
      _archivedByServer[sid] = Set<String>.from(ids);
    }
  }

  @override
  Future<List<OutboxPromptItem>> loadOutboxPrompts({
    required String serverId,
  }) async {
    final sid = _normServerId(serverId);
    final list = List<OutboxPromptItem>.from(_outboxByServer[sid] ?? const []);
    list.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return list;
  }

  @override
  Future<void> saveOutboxPrompts(
    List<OutboxPromptItem> items, {
    required String serverId,
  }) async {
    final sid = _normServerId(serverId);
    final copy = List<OutboxPromptItem>.from(items)
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    _outboxByServer[sid] = copy;
  }
}

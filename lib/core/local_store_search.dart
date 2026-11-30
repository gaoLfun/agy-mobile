import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'acp_models.dart';

final RegExp _searchWsRegExp = RegExp(r'\s+');

/// 规范化离线搜索关键词：合并连续空白并裁剪首尾。
String normalizeOfflineSearchQuery(String query) =>
    query.replaceAll(_searchWsRegExp, ' ').trim();

/// 从原文中提取大小写不敏感命中片段，保留命中词前后上下文并在截断处补 `…`。
String? buildSearchSnippet(
  String source,
  String query, {
  int beforeRadius = 28,
  int afterRadius = 56,
}) {
  final normalizedQuery = normalizeOfflineSearchQuery(query);
  if (normalizedQuery.isEmpty || source.trim().isEmpty) return null;

  final collapsed = source.replaceAll(_searchWsRegExp, ' ').trim();
  if (collapsed.isEmpty) return null;

  final lowerSource = collapsed.toLowerCase();
  final lowerQuery = normalizedQuery.toLowerCase();
  final matchIdx = lowerSource.indexOf(lowerQuery);
  if (matchIdx < 0) return null;

  final start = (matchIdx - beforeRadius).clamp(0, collapsed.length);
  final end =
      (matchIdx + lowerQuery.length + afterRadius).clamp(0, collapsed.length);
  final prefix = start > 0 ? '…' : '';
  final suffix = end < collapsed.length ? '…' : '';
  return '$prefix${collapsed.substring(start, end)}$suffix';
}

String? _matchToolCallsSnippet(List<ToolCallItem> tools, String query) {
  for (final tool in tools) {
    final titleHit = buildSearchSnippet(tool.title, query);
    if (titleHit != null) return '[工具] $titleHit';
    final detail = tool.detail;
    if (detail != null && detail.isNotEmpty) {
      final detailHit = buildSearchSnippet(detail, query);
      if (detailHit != null) return '[工具] $detailHit';
    }
  }
  return null;
}

/// 按正文、思考过程、工具调用摘要优先级匹配单条消息，命中时返回摘要文本。
String? matchMessageSearchSnippet(ChatMessage message, String query) {
  final textHit = buildSearchSnippet(message.text, query);
  if (textHit != null) return textHit;

  final thinkingHit = buildSearchSnippet(message.thinking, query);
  if (thinkingHit != null) return '[思考] $thinkingHit';

  return _matchToolCallsSnippet(message.toolCalls, query);
}

/// 解析会话标题（空串回退为「未命名会话」）。
String resolveCachedSessionTitle(String? rawTitle) {
  final trimmed = rawTitle?.trim() ?? '';
  return trimmed.isEmpty ? '未命名会话' : trimmed;
}

/// 在内存缓存的会话与消息集合中执行跨会话离线检索（供 MemoryLocalStore 与 Web 回退共用）。
List<CrossSessionSearchHit> searchInMemoryCachedMessages(
  String query, {
  required List<SessionSummary> sessions,
  required Iterable<MapEntry<String, List<ChatMessage>>> entries,
  int limit = 60,
}) {
  final normalizedQuery = normalizeOfflineSearchQuery(query);
  if (normalizedQuery.isEmpty || limit <= 0) return const [];

  final titleBySid = <String, String>{
    for (final s in sessions) s.sessionId: resolveCachedSessionTitle(s.title),
  };

  final hits = <CrossSessionSearchHit>[];
  for (final entry in entries) {
    final sid = entry.key;
    final title = titleBySid[sid] ?? '未命名会话';
    for (final msg in entry.value) {
      final snippet = matchMessageSearchSnippet(msg, normalizedQuery);
      if (snippet == null) continue;
      hits.add(CrossSessionSearchHit(
        sessionId: sid,
        sessionTitle: title,
        messageId: msg.id,
        role: msg.role,
        snippet: snippet,
        createdAt: msg.createdAt,
      ));
    }
  }
  hits.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  if (hits.length > limit) {
    return List.unmodifiable(hits.sublist(0, limit));
  }
  return List.unmodifiable(hits);
}

String _escapeSqliteLike(String value) => value
    .replaceAll(r'\', r'\\')
    .replaceAll('%', r'\%')
    .replaceAll('_', r'\_');

bool _hasNonAsciiCaseFolding(String text) {
  for (final code in text.runes) {
    if (code > 127) {
      final ch = String.fromCharCode(code);
      if (ch.toLowerCase() != ch.toUpperCase()) return true;
    }
  }
  return false;
}

List<ToolCallItem> _parseToolCallsJson(String? rawTools) {
  if (rawTools == null || rawTools.isEmpty) return const [];
  try {
    final decoded = jsonDecode(rawTools);
    if (decoded is List) {
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(ToolCallItem.fromJson)
          .toList();
    }
  } catch (_) {
    // 跳过损坏的单条会话 JSON，确保其余会话离线检索继续执行
  }
  return const [];
}

ChatRole _parseChatRole(String? rawRole) {
  return ChatRole.values.firstWhere(
    (r) => r.name == rawRole,
    orElse: () => ChatRole.assistant,
  );
}

/// 在 SQLite 本地缓存库中执行跨会话离线检索（0 联网、支持按 serverId 隔离）。
Future<List<CrossSessionSearchHit>> searchSqliteCachedMessages(
  Database db, {
  required String serverId,
  required String query,
  int limit = 60,
}) async {
  final normalizedQuery = normalizeOfflineSearchQuery(query);
  if (normalizedQuery.isEmpty || limit <= 0) return const [];

  // 含非 ASCII 大小写字符时跳过 SQLite LOWER() 预过滤，交由 Dart 统一做 Unicode 大小写匹配
  final useLikeFilter = !_hasNonAsciiCaseFolding(normalizedQuery) &&
      !normalizedQuery.contains(' ');
  final likePattern = '%${_escapeSqliteLike(normalizedQuery.toLowerCase())}%';

  final whereSql = useLikeFilter
      ? "m.server_id = ? AND (LOWER(m.text) LIKE ? ESCAPE '\\' "
          "OR LOWER(m.thinking) LIKE ? ESCAPE '\\' "
          "OR LOWER(m.tool_calls_json) LIKE ? ESCAPE '\\')"
      : 'm.server_id = ?';
  final args = useLikeFilter
      ? <Object>[serverId, likePattern, likePattern, likePattern, limit * 3]
      : <Object>[serverId];

  final rows = await db.rawQuery(
    '''
    SELECT
      m.id,
      m.session_id,
      m.role,
      m.text,
      m.thinking,
      m.tool_calls_json,
      m.created_at,
      s.title AS session_title
    FROM messages m
    LEFT JOIN sessions s
      ON m.server_id = s.server_id AND m.session_id = s.session_id
    WHERE $whereSql
    ORDER BY m.created_at DESC
    ${useLikeFilter ? 'LIMIT ?' : ''}
    ''',
    args,
  );

  final hits = <CrossSessionSearchHit>[];
  for (final row in rows) {
    final text = (row['text'] as String?) ?? '';
    final thinking = (row['thinking'] as String?) ?? '';
    var snippet = buildSearchSnippet(text, normalizedQuery);
    if (snippet == null) {
      final thinkingHit = buildSearchSnippet(thinking, normalizedQuery);
      if (thinkingHit != null) {
        snippet = '[思考] $thinkingHit';
      }
    }
    if (snippet == null) {
      final tools = _parseToolCallsJson(row['tool_calls_json'] as String?);
      snippet = _matchToolCallsSnippet(tools, normalizedQuery);
    }
    if (snippet == null) continue;

    hits.add(CrossSessionSearchHit(
      sessionId: (row['session_id'] as String?) ?? '',
      sessionTitle: resolveCachedSessionTitle(row['session_title'] as String?),
      messageId: (row['id'] as String?) ?? '',
      role: _parseChatRole(row['role'] as String?),
      snippet: snippet,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (row['created_at'] as int?) ?? 0,
      ),
    ));
    if (hits.length >= limit) break;
  }
  return List.unmodifiable(hits);
}

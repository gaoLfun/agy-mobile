/// 工作区、用量账本、收藏夹、离线通知与跨会话离线搜索领域数据模型。
library;

import 'dart:convert';

import 'acp_models.dart';

class SessionProjectGroup {
  final String projectName;
  final String cwd;
  final List<SessionSummary> sessions;

  const SessionProjectGroup({
    required this.projectName,
    required this.cwd,
    required this.sessions,
  });
}

class AppPreferences {
  static const List<String> defaultQuickPrompts = [
    '先出方案，别急着动手',
    '请跑完完整验证并贴真实输出',
    '帮我 review 一下最近的改动',
  ];

  final String themeMode; // 'system' | 'light' | 'dark'
  final double textScale;
  final bool groupByProject;
  final List<String> quickPrompts;
  final bool localNotificationsEnabled;
  final bool hapticEnabled;
  final bool showThinking;
  final bool showToolCalls;
  final bool keepScreenAwake;
  final double ttsRate;

  const AppPreferences({
    this.themeMode = 'system',
    this.textScale = 1.0,
    this.groupByProject = true,
    this.quickPrompts = defaultQuickPrompts,
    this.localNotificationsEnabled = true,
    this.hapticEnabled = true,
    this.showThinking = true,
    this.showToolCalls = true,
    this.keepScreenAwake = true,
    this.ttsRate = 1.0,
  });

  AppPreferences copyWith({
    String? themeMode,
    double? textScale,
    bool? groupByProject,
    List<String>? quickPrompts,
    bool? localNotificationsEnabled,
    bool? hapticEnabled,
    bool? showThinking,
    bool? showToolCalls,
    bool? keepScreenAwake,
    double? ttsRate,
  }) {
    return AppPreferences(
      themeMode: themeMode ?? this.themeMode,
      textScale: textScale ?? this.textScale,
      groupByProject: groupByProject ?? this.groupByProject,
      quickPrompts: quickPrompts ?? this.quickPrompts,
      localNotificationsEnabled:
          localNotificationsEnabled ?? this.localNotificationsEnabled,
      hapticEnabled: hapticEnabled ?? this.hapticEnabled,
      showThinking: showThinking ?? this.showThinking,
      showToolCalls: showToolCalls ?? this.showToolCalls,
      keepScreenAwake: keepScreenAwake ?? this.keepScreenAwake,
      ttsRate: ttsRate ?? this.ttsRate,
    );
  }

  Map<String, dynamic> toJson() => {
        'themeMode': themeMode,
        'textScale': textScale,
        'groupByProject': groupByProject,
        'quickPrompts': quickPrompts,
        'localNotificationsEnabled': localNotificationsEnabled,
        'hapticEnabled': hapticEnabled,
        'showThinking': showThinking,
        'showToolCalls': showToolCalls,
        'keepScreenAwake': keepScreenAwake,
        'ttsRate': ttsRate,
      };

  factory AppPreferences.fromJson(Map<String, dynamic> json) {
    final rawTheme = json['themeMode'] as String?;
    final themeMode =
        (rawTheme == 'light' || rawTheme == 'dark' || rawTheme == 'system')
            ? rawTheme!
            : 'system';
    final rawScale = json['textScale'];
    final textScale =
        rawScale is num ? rawScale.toDouble().clamp(0.7, 1.6) : 1.0;
    final groupByProject =
        json['groupByProject'] is bool ? json['groupByProject'] as bool : true;
    final rawPrompts = json['quickPrompts'];
    final quickPrompts = rawPrompts is List
        ? rawPrompts
            .whereType<String>()
            .where((s) => s.trim().isNotEmpty)
            .toList()
        : defaultQuickPrompts;
    final localNotificationsEnabled = json['localNotificationsEnabled'] is bool
        ? json['localNotificationsEnabled'] as bool
        : true;
    final hapticEnabled =
        json['hapticEnabled'] is bool ? json['hapticEnabled'] as bool : true;
    final showThinking =
        json['showThinking'] is bool ? json['showThinking'] as bool : true;
    final showToolCalls =
        json['showToolCalls'] is bool ? json['showToolCalls'] as bool : true;
    final keepScreenAwake = json['keepScreenAwake'] is bool
        ? json['keepScreenAwake'] as bool
        : true;
    final rawTtsRate = json['ttsRate'];
    final ttsRate =
        rawTtsRate is num ? rawTtsRate.toDouble().clamp(0.5, 2.0) : 1.0;
    return AppPreferences(
      themeMode: themeMode,
      textScale: textScale,
      groupByProject: groupByProject,
      quickPrompts: List.unmodifiable(quickPrompts),
      localNotificationsEnabled: localNotificationsEnabled,
      hapticEnabled: hapticEnabled,
      showThinking: showThinking,
      showToolCalls: showToolCalls,
      keepScreenAwake: keepScreenAwake,
      ttsRate: ttsRate,
    );
  }
}

class QueuedPromptItem {
  final String id;
  final String text;
  final List<ChatImageAttachment> images;
  final List<ChatFileAttachment> files;
  final DateTime? createdAt;

  const QueuedPromptItem({
    required this.id,
    required this.text,
    this.images = const [],
    this.files = const [],
    this.createdAt,
  });
}

class ModelUsageStat {
  final String model;
  final int turns;
  final int inputTokens;
  final int cacheReadTokens;
  final int outputTokens;

  const ModelUsageStat({
    required this.model,
    required this.turns,
    required this.inputTokens,
    required this.cacheReadTokens,
    required this.outputTokens,
  });

  int get totalTokens => inputTokens + cacheReadTokens + outputTokens;

  Map<String, dynamic> toJson() => {
        'model': model,
        'turns': turns,
        'inputTokens': inputTokens,
        'cacheReadTokens': cacheReadTokens,
        'outputTokens': outputTokens,
      };

  factory ModelUsageStat.fromJson(Map<String, dynamic> j) => ModelUsageStat(
        model: (j['model'] as String?) ?? 'unknown',
        turns: (j['turns'] as num?)?.toInt() ?? 0,
        inputTokens: (j['inputTokens'] as num?)?.toInt() ?? 0,
        cacheReadTokens: (j['cacheReadTokens'] as num?)?.toInt() ?? 0,
        outputTokens: (j['outputTokens'] as num?)?.toInt() ?? 0,
      );
}

class UsageStatsReport {
  final String range;
  final String? sessionId;
  final int totalTurns;
  final int inputTokens;
  final int cacheReadTokens;
  final int outputTokens;
  final double cacheHitRate;
  final int sessionCount;
  final int latestContextTokens;
  final int contextWindowLimit;
  final List<ModelUsageStat> byModel;
  final DateTime? updatedAt;

  const UsageStatsReport({
    required this.range,
    this.sessionId,
    required this.totalTurns,
    required this.inputTokens,
    required this.cacheReadTokens,
    required this.outputTokens,
    required this.cacheHitRate,
    required this.sessionCount,
    this.latestContextTokens = 0,
    this.contextWindowLimit = 1000000,
    this.byModel = const [],
    this.updatedAt,
  });

  Map<String, dynamic> toJson() => {
        'range': range,
        if (sessionId != null) 'sessionId': sessionId,
        'totalTurns': totalTurns,
        'inputTokens': inputTokens,
        'cacheReadTokens': cacheReadTokens,
        'outputTokens': outputTokens,
        'cacheHitRate': cacheHitRate,
        'sessionCount': sessionCount,
        'latestContextTokens': latestContextTokens,
        'contextWindowLimit': contextWindowLimit,
        'byModel': byModel.map((e) => e.toJson()).toList(),
        if (updatedAt != null) 'updatedAt': updatedAt!.toIso8601String(),
      };

  factory UsageStatsReport.fromJson(
    Map<String, dynamic> j, {
    String fallbackRange = '7d',
    String? fallbackSessionId,
  }) {
    final rawModels = j['byModel'];
    final byModel = rawModels is List
        ? rawModels
            .whereType<Map<String, dynamic>>()
            .map(ModelUsageStat.fromJson)
            .toList()
        : const <ModelUsageStat>[];
    DateTime? updatedAt;
    final rawUpdated = j['updatedAt'];
    if (rawUpdated is String) {
      updatedAt = DateTime.tryParse(rawUpdated);
    } else if (rawUpdated is int) {
      updatedAt = DateTime.fromMillisecondsSinceEpoch(rawUpdated);
    }
    return UsageStatsReport(
      range: (j['range'] as String?) ?? fallbackRange,
      sessionId: (j['sessionId'] as String?) ?? fallbackSessionId,
      totalTurns: (j['totalTurns'] as num?)?.toInt() ?? 0,
      inputTokens: (j['inputTokens'] as num?)?.toInt() ?? 0,
      cacheReadTokens: (j['cacheReadTokens'] as num?)?.toInt() ?? 0,
      outputTokens: (j['outputTokens'] as num?)?.toInt() ?? 0,
      cacheHitRate: (j['cacheHitRate'] as num?)?.toDouble() ?? 0.0,
      sessionCount: (j['sessionCount'] as num?)?.toInt() ?? 0,
      latestContextTokens: (j['latestContextTokens'] as num?)?.toInt() ?? 0,
      contextWindowLimit:
          (j['contextWindowLimit'] as num?)?.toInt() ?? 1000000,
      byModel: List.unmodifiable(byModel),
      updatedAt: updatedAt,
    );
  }
}

class BookmarkedMessage {
  final String id;
  final String sessionId;
  final String sessionTitle;
  final String text;
  final DateTime savedAt;

  const BookmarkedMessage({
    required this.id,
    required this.sessionId,
    required this.sessionTitle,
    required this.text,
    required this.savedAt,
  });

  Map<String, dynamic> toMap({String? serverId}) => {
        'id': id,
        'server_id': ?serverId,
        'session_id': sessionId,
        'session_title': sessionTitle,
        'text': text,
        'saved_at': savedAt.millisecondsSinceEpoch,
      };

  factory BookmarkedMessage.fromMap(Map<String, dynamic> m) =>
      BookmarkedMessage(
        id: (m['id'] as String?) ?? '',
        sessionId: (m['session_id'] as String?) ?? '',
        sessionTitle: (m['session_title'] as String?) ?? '未命名会话',
        text: (m['text'] as String?) ?? '',
        savedAt: DateTime.fromMillisecondsSinceEpoch(
          (m['saved_at'] as int?) ?? 0,
        ),
      );
}

/// 跨会话离线全文搜索命中条目（0 联网、0 Token，仅来自本地缓存历史）。
class CrossSessionSearchHit {
  final String sessionId;
  final String sessionTitle;
  final String messageId;
  final ChatRole role;
  final String snippet;
  final DateTime createdAt;

  const CrossSessionSearchHit({
    required this.sessionId,
    required this.sessionTitle,
    required this.messageId,
    required this.role,
    required this.snippet,
    required this.createdAt,
  });

  /// 返回替换部分字段后的副本，便于上层控制器补全本地重命名会话标题。
  CrossSessionSearchHit copyWith({
    String? sessionId,
    String? sessionTitle,
    String? messageId,
    ChatRole? role,
    String? snippet,
    DateTime? createdAt,
  }) {
    return CrossSessionSearchHit(
      sessionId: sessionId ?? this.sessionId,
      sessionTitle: sessionTitle ?? this.sessionTitle,
      messageId: messageId ?? this.messageId,
      role: role ?? this.role,
      snippet: snippet ?? this.snippet,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}

class BridgeNotifyConfig {
  final bool enabled;
  final int minDurationSec;
  final bool onlyWhenDisconnected;

  const BridgeNotifyConfig({
    this.enabled = true,
    this.minDurationSec = 15,
    this.onlyWhenDisconnected = true,
  });

  BridgeNotifyConfig copyWith({
    bool? enabled,
    int? minDurationSec,
    bool? onlyWhenDisconnected,
  }) {
    return BridgeNotifyConfig(
      enabled: enabled ?? this.enabled,
      minDurationSec: minDurationSec ?? this.minDurationSec,
      onlyWhenDisconnected: onlyWhenDisconnected ?? this.onlyWhenDisconnected,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'minDurationSec': minDurationSec,
        'onlyWhenDisconnected': onlyWhenDisconnected,
      };

  factory BridgeNotifyConfig.fromJson(Map<String, dynamic> j) =>
      BridgeNotifyConfig(
        enabled: j['enabled'] is bool ? j['enabled'] as bool : true,
        minDurationSec: (j['minDurationSec'] as num?)?.toInt() ?? 15,
        onlyWhenDisconnected: j['onlyWhenDisconnected'] is bool
            ? j['onlyWhenDisconnected'] as bool
            : true,
      );
}

class ServerDirEntry {
  final String name;
  final String path;

  const ServerDirEntry({required this.name, required this.path});

  factory ServerDirEntry.fromJson(Map<String, dynamic> j) => ServerDirEntry(
        name: (j['name'] as String?) ?? '',
        path: (j['path'] as String?) ?? '',
      );
}

class ServerDirListing {
  final String path;
  final String? parent;
  final bool exists;
  final List<ServerDirEntry> dirs;

  const ServerDirListing({
    required this.path,
    this.parent,
    this.exists = true,
    this.dirs = const [],
  });

  factory ServerDirListing.fromJson(Map<String, dynamic> j) {
    final raw = (j['dirs'] as List<dynamic>?) ?? const [];
    final dirs = <ServerDirEntry>[
      for (final item in raw)
        if (item is Map<String, dynamic>) ServerDirEntry.fromJson(item),
    ];
    return ServerDirListing(
      path: (j['path'] as String?) ?? '',
      parent: j['parent'] as String?,
      exists: j['exists'] is bool ? j['exists'] as bool : true,
      dirs: List.unmodifiable(dirs),
    );
  }
}

class GitChangedFile {
  final String path;
  final String status; // modified / added / deleted / renamed / untracked

  const GitChangedFile({required this.path, required this.status});

  factory GitChangedFile.fromJson(Map<String, dynamic> j) => GitChangedFile(
        path: (j['path'] as String?) ?? '',
        status: (j['status'] as String?) ?? 'modified',
      );
}

/// 工作区 Git 最近提交摘要（只读展示）。
class GitCommitSummary {
  final String hash;
  final String subject;
  final String relativeTime;

  const GitCommitSummary({
    required this.hash,
    required this.subject,
    this.relativeTime = '',
  });

  factory GitCommitSummary.fromJson(Map<String, dynamic> j) => GitCommitSummary(
        hash: (j['hash'] as String?) ?? '',
        subject: (j['subject'] as String?) ?? '',
        relativeTime: (j['relativeTime'] as String?) ?? '',
      );
}

/// 工作区 Git Worktree 条目（只读展示）。
class GitWorktreeItem {
  final String path;
  final String branch;
  final String head;
  final bool isMain;

  const GitWorktreeItem({
    required this.path,
    this.branch = '',
    this.head = '',
    this.isMain = false,
  });

  factory GitWorktreeItem.fromJson(Map<String, dynamic> j) => GitWorktreeItem(
        path: (j['path'] as String?) ?? '',
        branch: (j['branch'] as String?) ?? '',
        head: (j['head'] as String?) ?? '',
        isMain: j['isMain'] == true,
      );
}

class WorkspaceGitStatus {
  final String cwd;
  final bool isRepo;
  final String branch;
  final int dirtyCount;
  final int untrackedCount;
  final int ahead;
  final int behind;
  final List<GitChangedFile> files;
  final List<FileDiffItem> diffs;
  final List<GitCommitSummary> recentCommits;
  final List<GitWorktreeItem> worktrees;

  const WorkspaceGitStatus({
    required this.cwd,
    required this.isRepo,
    this.branch = '',
    this.dirtyCount = 0,
    this.untrackedCount = 0,
    this.ahead = 0,
    this.behind = 0,
    this.files = const [],
    this.diffs = const [],
    this.recentCommits = const [],
    this.worktrees = const [],
  });

  factory WorkspaceGitStatus.fromJson(Map<String, dynamic> j) {
    final rawFiles = (j['files'] as List<dynamic>?) ?? const [];
    final rawDiffs = (j['diffs'] as List<dynamic>?) ?? const [];
    final rawCommits = (j['recentCommits'] as List<dynamic>?) ?? const [];
    final rawWorktrees = (j['worktrees'] as List<dynamic>?) ?? const [];
    final rawAhead = (j['ahead'] as num?)?.toInt() ?? 0;
    final rawBehind = (j['behind'] as num?)?.toInt() ?? 0;
    return WorkspaceGitStatus(
      cwd: (j['cwd'] as String?) ?? '',
      isRepo: j['isRepo'] == true,
      branch: (j['branch'] as String?) ?? '',
      dirtyCount: (j['dirtyCount'] as num?)?.toInt() ?? 0,
      untrackedCount: (j['untrackedCount'] as num?)?.toInt() ?? 0,
      ahead: rawAhead < 0 ? 0 : rawAhead,
      behind: rawBehind < 0 ? 0 : rawBehind,
      files: List.unmodifiable([
        for (final item in rawFiles)
          if (item is Map)
            GitChangedFile.fromJson(Map<String, dynamic>.from(item)),
      ]),
      diffs: List.unmodifiable([
        for (final item in rawDiffs)
          if (item is Map)
            FileDiffItem.fromJson(Map<String, dynamic>.from(item)),
      ]),
      recentCommits: List.unmodifiable([
        for (final item in rawCommits)
          if (item is Map)
            GitCommitSummary.fromJson(Map<String, dynamic>.from(item)),
      ]),
      worktrees: List.unmodifiable([
        for (final item in rawWorktrees)
          if (item is Map)
            GitWorktreeItem.fromJson(Map<String, dynamic>.from(item)),
      ]),
    );
  }
}

class WorkspaceFilePreview {
  final String path;
  final int sizeBytes;
  final bool truncated;
  final String content;

  const WorkspaceFilePreview({
    required this.path,
    required this.sizeBytes,
    this.truncated = false,
    this.content = '',
  });

  factory WorkspaceFilePreview.fromJson(Map<String, dynamic> j) =>
      WorkspaceFilePreview(
        path: (j['path'] as String?) ?? '',
        sizeBytes: (j['sizeBytes'] as num?)?.toInt() ?? 0,
        truncated: j['truncated'] == true,
        content: (j['content'] as String?) ?? '',
      );
}

class ImportedServerBundle {
  final ServerConfig config;
  final String token;

  const ImportedServerBundle({required this.config, required this.token});
}

/// 生成一键迁移/分享配置串（agy://connect?name=...&scheme=...&host=...&token=...&cwd=...）。
String encodeServerImportLink(ServerConfig cfg, String token) {
  return Uri(
    scheme: 'agy',
    host: 'connect',
    queryParameters: {
      'name': cfg.name,
      'scheme': cfg.scheme == 'wss' ? 'wss' : 'ws',
      'host': cfg.normalizedHost,
      if (token.trim().isNotEmpty) 'token': token.trim(),
      'cwd': cfg.defaultCwd.trim().isEmpty ? '/root' : cfg.defaultCwd.trim(),
    },
  ).toString();
}

/// 解析剪贴板一键配置串（支持 agy://connect?... 与 JSON 对象两种格式）。
ImportedServerBundle? parseServerImportLink(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  if (text.startsWith('{') && text.endsWith('}')) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) {
        var host = ((decoded['host'] as String?) ?? '').trim();
        var scheme =
            ((decoded['scheme'] as String?) ?? 'ws').toLowerCase() == 'wss'
                ? 'wss'
                : 'ws';
        final urlRaw = ((decoded['url'] as String?) ?? '').trim();
        if (host.isEmpty && urlRaw.isNotEmpty) {
          final parsedUrl = Uri.tryParse(urlRaw);
          if (parsedUrl != null && parsedUrl.host.isNotEmpty) {
            scheme = parsedUrl.scheme.toLowerCase() == 'wss' ||
                    parsedUrl.scheme.toLowerCase() == 'https'
                ? 'wss'
                : 'ws';
            final portPart = parsedUrl.hasPort ? ':${parsedUrl.port}' : '';
            final pathPart =
                parsedUrl.path.isNotEmpty && parsedUrl.path != '/'
                    ? parsedUrl.path
                    : '';
            host = '${parsedUrl.host}$portPart$pathPart';
          }
        }
        if (host.isEmpty) return null;
        final name = ((decoded['name'] as String?) ?? '').trim();
        final cwd = ((decoded['cwd'] as String?) ??
                (decoded['defaultCwd'] as String?) ??
                '/root')
            .trim();
        final token = ((decoded['token'] as String?) ?? '').trim();
        return ImportedServerBundle(
          config: ServerConfig(
            name: name.isEmpty ? '导入的主机' : name,
            scheme: scheme,
            host: host,
            defaultCwd: cwd.isEmpty ? '/root' : cwd,
          ),
          token: token,
        );
      }
    } catch (_) {
      return null;
    }
  }
  final uri = Uri.tryParse(text);
  if (uri == null || uri.scheme.toLowerCase() != 'agy') return null;
  final q = uri.queryParameters;
  final host = (q['host'] ?? '').trim();
  if (host.isEmpty) return null;
  final scheme = (q['scheme'] ?? 'ws').toLowerCase() == 'wss' ? 'wss' : 'ws';
  final name = (q['name'] ?? '').trim();
  final cwd = (q['cwd'] ?? q['defaultCwd'] ?? '/root').trim();
  final token = (q['token'] ?? '').trim();
  return ImportedServerBundle(
    config: ServerConfig(
      name: name.isEmpty ? '导入的主机' : name,
      scheme: scheme,
      host: host,
      defaultCwd: cwd.isEmpty ? '/root' : cwd,
    ),
    token: token,
  );
}

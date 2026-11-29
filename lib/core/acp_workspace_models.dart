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

  const AppPreferences({
    this.themeMode = 'system',
    this.textScale = 1.0,
    this.groupByProject = true,
    this.quickPrompts = defaultQuickPrompts,
    this.localNotificationsEnabled = true,
    this.hapticEnabled = true,
    this.showThinking = true,
    this.showToolCalls = true,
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
    return AppPreferences(
      themeMode: themeMode,
      textScale: textScale,
      groupByProject: groupByProject,
      quickPrompts: List.unmodifiable(quickPrompts),
      localNotificationsEnabled: localNotificationsEnabled,
      hapticEnabled: hapticEnabled,
      showThinking: showThinking,
      showToolCalls: showToolCalls,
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

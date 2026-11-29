import 'dart:convert';
import 'dart:typed_data';

enum ConnectionPhase { disconnected, connecting, connected, reconnecting, error }

/// 服务器连接配置（不含明文 Token，Token 独立存于 Keychain）。
class ServerConfig {
  final String name;
  final String scheme; // 'ws' 或 'wss'
  final String host; // 如 '100.64.0.1:8795'
  final String defaultCwd;

  const ServerConfig({
    this.name = '我的主机',
    this.scheme = 'ws',
    this.host = '',
    this.defaultCwd = '/root',
  });

  bool get isConfigured => host.trim().isNotEmpty;

  String get normalizedHost {
    var h = host.trim();
    for (final prefix in ['ws://', 'wss://', 'http://', 'https://']) {
      if (h.toLowerCase().startsWith(prefix)) {
        h = h.substring(prefix.length);
      }
    }
    while (h.endsWith('/')) {
      h = h.substring(0, h.length - 1);
    }
    return h;
  }

  Uri? toUri() {
    final h = normalizedHost;
    if (h.isEmpty) return null;
    final cleanScheme = scheme == 'wss' ? 'wss' : 'ws';
    return Uri.tryParse('$cleanScheme://$h');
  }

  ServerConfig copyWith({
    String? name,
    String? scheme,
    String? host,
    String? defaultCwd,
  }) {
    return ServerConfig(
      name: name ?? this.name,
      scheme: scheme ?? this.scheme,
      host: host ?? this.host,
      defaultCwd: defaultCwd ?? this.defaultCwd,
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'scheme': scheme,
        'host': host,
        'defaultCwd': defaultCwd,
      };

  factory ServerConfig.fromJson(Map<String, dynamic> json) => ServerConfig(
        name: (json['name'] as String?) ?? '我的主机',
        scheme: (json['scheme'] as String?) ?? 'ws',
        host: (json['host'] as String?) ?? '',
        defaultCwd: (json['defaultCwd'] as String?) ?? '/root',
      );
}

class ServerProfile {
  final String id;
  final ServerConfig config;

  const ServerProfile({
    required this.id,
    required this.config,
  });

  ServerProfile copyWith({
    String? id,
    ServerConfig? config,
  }) {
    return ServerProfile(
      id: id ?? this.id,
      config: config ?? this.config,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'config': config.toJson(),
      };

  factory ServerProfile.fromJson(Map<String, dynamic> json) {
    final rawConfig = json['config'];
    final config = rawConfig is Map<String, dynamic>
        ? ServerConfig.fromJson(rawConfig)
        : ServerConfig.fromJson(json);
    final rawId = (json['id'] as String?)?.trim() ?? '';
    return ServerProfile(
      id: rawId.isEmpty ? 'default' : rawId,
      config: config,
    );
  }
}

enum SessionRunStatus { idle, running, waitingApproval, completed, interrupted }

SessionRunStatus parseSessionRunStatus(Object? raw) {
  switch (raw) {
    case 'running':
      return SessionRunStatus.running;
    case 'waiting_approval':
    case 'waitingApproval':
      return SessionRunStatus.waitingApproval;
    case 'completed':
      return SessionRunStatus.completed;
    case 'interrupted':
      return SessionRunStatus.interrupted;
    default:
      return SessionRunStatus.idle;
  }
}

class SessionSummary {
  final String sessionId;
  final String title;
  final String cwd;
  final DateTime updatedAt;
  final bool hasServerUpdatedAt;
  final SessionRunStatus runStatus;

  const SessionSummary({
    required this.sessionId,
    required this.title,
    required this.cwd,
    required this.updatedAt,
    this.hasServerUpdatedAt = true,
    this.runStatus = SessionRunStatus.idle,
  });

  SessionSummary copyWith({
    String? title,
    String? cwd,
    DateTime? updatedAt,
    bool? hasServerUpdatedAt,
    SessionRunStatus? runStatus,
  }) {
    return SessionSummary(
      sessionId: sessionId,
      title: title ?? this.title,
      cwd: cwd ?? this.cwd,
      updatedAt: updatedAt ?? this.updatedAt,
      hasServerUpdatedAt: hasServerUpdatedAt ?? this.hasServerUpdatedAt,
      runStatus: runStatus ?? this.runStatus,
    );
  }

  Map<String, dynamic> toMap() => {
        'session_id': sessionId,
        'title': title,
        'cwd': cwd,
        'updated_at': updatedAt.millisecondsSinceEpoch,
      };

  factory SessionSummary.fromMap(Map<String, dynamic> m) => SessionSummary(
        sessionId: (m['session_id'] as String?) ?? '',
        title: (m['title'] as String?) ?? '未命名会话',
        cwd: (m['cwd'] as String?) ?? '/root',
        updatedAt: DateTime.fromMillisecondsSinceEpoch(
          (m['updated_at'] as int?) ?? 0,
        ),
      );
}

enum ChatRole { user, assistant, system }

class FileDiffItem {
  final String path;
  final String? oldText;
  final String? newText;

  const FileDiffItem({
    required this.path,
    this.oldText,
    this.newText,
  });

  Map<String, dynamic> toJson() => {
        'path': path,
        if (oldText != null) 'oldText': oldText,
        if (newText != null) 'newText': newText,
      };

  factory FileDiffItem.fromJson(Map<String, dynamic> j) => FileDiffItem(
        path: (j['path'] as String?) ?? '',
        oldText: j['oldText'] as String?,
        newText: j['newText'] as String?,
      );
}

class ToolCallItem {
  final String toolCallId;
  final String title;
  final String kind;
  final String status; // pending / in_progress / completed / failed
  final String? detail;
  final List<FileDiffItem> fileDiffs;

  const ToolCallItem({
    required this.toolCallId,
    required this.title,
    this.kind = '',
    this.status = 'in_progress',
    this.detail,
    this.fileDiffs = const [],
  });

  ToolCallItem copyWith({
    String? title,
    String? kind,
    String? status,
    String? detail,
    List<FileDiffItem>? fileDiffs,
  }) {
    return ToolCallItem(
      toolCallId: toolCallId,
      title: title ?? this.title,
      kind: kind ?? this.kind,
      status: status ?? this.status,
      detail: detail ?? this.detail,
      fileDiffs: fileDiffs ?? this.fileDiffs,
    );
  }

  Map<String, dynamic> toJson() => {
        'toolCallId': toolCallId,
        'title': title,
        'kind': kind,
        'status': status,
        if (detail != null) 'detail': detail,
        if (fileDiffs.isNotEmpty)
          'fileDiffs': fileDiffs.map((e) => e.toJson()).toList(),
      };

  factory ToolCallItem.fromJson(Map<String, dynamic> j) {
    final rawDiffs = j['fileDiffs'];
    final diffs = rawDiffs is List
        ? rawDiffs
            .whereType<Map<String, dynamic>>()
            .map(FileDiffItem.fromJson)
            .where((d) =>
                d.path.isNotEmpty || d.oldText != null || d.newText != null)
            .toList()
        : const <FileDiffItem>[];
    return ToolCallItem(
      toolCallId: (j['toolCallId'] as String?) ?? '',
      title: (j['title'] as String?) ?? '工具调用',
      kind: (j['kind'] as String?) ?? '',
      status: (j['status'] as String?) ?? 'completed',
      detail: j['detail'] as String?,
      fileDiffs: diffs,
    );
  }
}

class ChatImageAttachment {
  static final Expando<Object> _decodedCache = Expando<Object>();
  static final Object _decodeFailed = Object();

  final String mimeType;
  final String base64Data;
  final String? name;

  const ChatImageAttachment({
    required this.mimeType,
    required this.base64Data,
    this.name,
  });

  /// 懒解码并缓存图片字节（失败或空串返回 null，避免流式重绘每帧重复 base64Decode）。
  Uint8List? get decodedBytes {
    final cached = _decodedCache[this];
    if (cached != null) {
      return identical(cached, _decodeFailed) ? null : cached as Uint8List;
    }
    if (base64Data.isEmpty) {
      _decodedCache[this] = _decodeFailed;
      return null;
    }
    try {
      final bytes = base64Decode(base64Data);
      _decodedCache[this] = bytes;
      return bytes;
    } catch (_) {
      _decodedCache[this] = _decodeFailed;
      return null;
    }
  }

  Map<String, dynamic> toJson() => {
        'mimeType': mimeType,
        'base64Data': base64Data,
        if (name != null) 'name': name,
      };

  factory ChatImageAttachment.fromJson(Map<String, dynamic> j) =>
      ChatImageAttachment(
        mimeType: (j['mimeType'] as String?) ?? 'image/jpeg',
        base64Data: (j['base64Data'] as String?) ?? '',
        name: j['name'] as String?,
      );
}

class ChatMessage {
  final String id;
  final ChatRole role;
  final String text;
  final String thinking;
  final List<ToolCallItem> toolCalls;
  final List<ChatImageAttachment> images;
  final DateTime createdAt;
  final bool isStreaming;

  const ChatMessage({
    required this.id,
    required this.role,
    required this.text,
    this.thinking = '',
    this.toolCalls = const [],
    this.images = const [],
    required this.createdAt,
    this.isStreaming = false,
  });

  ChatMessage copyWith({
    String? text,
    String? thinking,
    List<ToolCallItem>? toolCalls,
    List<ChatImageAttachment>? images,
    bool? isStreaming,
  }) {
    return ChatMessage(
      id: id,
      role: role,
      text: text ?? this.text,
      thinking: thinking ?? this.thinking,
      toolCalls: toolCalls ?? this.toolCalls,
      images: images ?? this.images,
      createdAt: createdAt,
      isStreaming: isStreaming ?? this.isStreaming,
    );
  }

  Map<String, dynamic> toDbMap(
    String sessionId,
    int seq, {
    String serverId = 'default',
  }) =>
      {
        'server_id': serverId,
        'id': id,
        'session_id': sessionId,
        'seq': seq,
        'role': role.name,
        'text': text,
        'thinking': thinking,
        'tool_calls_json': jsonEncode(toolCalls.map((e) => e.toJson()).toList()),
        'images_json': jsonEncode(images.map((e) => e.toJson()).toList()),
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  factory ChatMessage.fromDbMap(Map<String, dynamic> m) {
    final roleStr = (m['role'] as String?) ?? 'assistant';
    final role = ChatRole.values.firstWhere(
      (r) => r.name == roleStr,
      orElse: () => ChatRole.assistant,
    );
    List<ToolCallItem> tools = const [];
    final rawTools = m['tool_calls_json'] as String?;
    if (rawTools != null && rawTools.isNotEmpty) {
      final decoded = jsonDecode(rawTools);
      if (decoded is List) {
        tools = decoded
            .whereType<Map<String, dynamic>>()
            .map(ToolCallItem.fromJson)
            .toList();
      }
    }
    List<ChatImageAttachment> imgs = const [];
    final rawImgs = m['images_json'] as String?;
    if (rawImgs != null && rawImgs.isNotEmpty) {
      final decoded = jsonDecode(rawImgs);
      if (decoded is List) {
        imgs = decoded
            .whereType<Map<String, dynamic>>()
            .map(ChatImageAttachment.fromJson)
            .toList();
      }
    }
    return ChatMessage(
      id: (m['id'] as String?) ?? '',
      role: role,
      text: (m['text'] as String?) ?? '',
      thinking: (m['thinking'] as String?) ?? '',
      toolCalls: tools,
      images: imgs,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (m['created_at'] as int?) ?? 0,
      ),
    );
  }
}

class SelectOption {
  final String id;
  final String name;
  final String description;

  const SelectOption({
    required this.id,
    required this.name,
    this.description = '',
  });
}

class SlashCommandOption {
  final String name;
  final String description;

  const SlashCommandOption({required this.name, this.description = ''});
}

class PermissionOptionItem {
  final String optionId;
  final String name;
  final String kind; // allow_once / allow_always / reject_once / reject_always

  const PermissionOptionItem({
    required this.optionId,
    required this.name,
    required this.kind,
  });
}

class PermissionRequestItem {
  final Object rpcId;
  final String sessionId;
  final String title;
  final String detail;
  final List<PermissionOptionItem> options;

  const PermissionRequestItem({
    required this.rpcId,
    required this.sessionId,
    required this.title,
    required this.detail,
    required this.options,
  });
}

class DiagLogEntry {
  final DateTime time;
  final String level;
  final String message;

  const DiagLogEntry({
    required this.time,
    required this.level,
    required this.message,
  });

  String format() {
    final hh = time.hour.toString().padLeft(2, '0');
    final mm = time.minute.toString().padLeft(2, '0');
    final ss = time.second.toString().padLeft(2, '0');
    return '[$hh:$mm:$ss][$level] $message';
  }
}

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
    final quickPrompts =
        rawPrompts is List
            ? rawPrompts
                .whereType<String>()
                .where((s) => s.trim().isNotEmpty)
                .toList()
            : defaultQuickPrompts;
    final localNotificationsEnabled =
        json['localNotificationsEnabled'] is bool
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
  final DateTime? createdAt;

  const QueuedPromptItem({
    required this.id,
    required this.text,
    this.images = const [],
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

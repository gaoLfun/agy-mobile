import 'dart:convert';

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

class SessionSummary {
  final String sessionId;
  final String title;
  final String cwd;
  final DateTime updatedAt;

  const SessionSummary({
    required this.sessionId,
    required this.title,
    required this.cwd,
    required this.updatedAt,
  });

  SessionSummary copyWith({
    String? title,
    String? cwd,
    DateTime? updatedAt,
  }) {
    return SessionSummary(
      sessionId: sessionId,
      title: title ?? this.title,
      cwd: cwd ?? this.cwd,
      updatedAt: updatedAt ?? this.updatedAt,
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

class ToolCallItem {
  final String toolCallId;
  final String title;
  final String kind;
  final String status; // pending / in_progress / completed / failed
  final String? detail;

  const ToolCallItem({
    required this.toolCallId,
    required this.title,
    this.kind = '',
    this.status = 'in_progress',
    this.detail,
  });

  ToolCallItem copyWith({
    String? title,
    String? kind,
    String? status,
    String? detail,
  }) {
    return ToolCallItem(
      toolCallId: toolCallId,
      title: title ?? this.title,
      kind: kind ?? this.kind,
      status: status ?? this.status,
      detail: detail ?? this.detail,
    );
  }

  Map<String, dynamic> toJson() => {
        'toolCallId': toolCallId,
        'title': title,
        'kind': kind,
        'status': status,
        if (detail != null) 'detail': detail,
      };

  factory ToolCallItem.fromJson(Map<String, dynamic> j) => ToolCallItem(
        toolCallId: (j['toolCallId'] as String?) ?? '',
        title: (j['title'] as String?) ?? '工具调用',
        kind: (j['kind'] as String?) ?? '',
        status: (j['status'] as String?) ?? 'completed',
        detail: j['detail'] as String?,
      );
}

class ChatImageAttachment {
  final String mimeType;
  final String base64Data;
  final String? name;

  const ChatImageAttachment({
    required this.mimeType,
    required this.base64Data,
    this.name,
  });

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

  Map<String, dynamic> toDbMap(String sessionId, int seq) => {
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

  const AppPreferences({
    this.themeMode = 'system',
    this.textScale = 1.0,
    this.groupByProject = true,
    this.quickPrompts = defaultQuickPrompts,
  });

  AppPreferences copyWith({
    String? themeMode,
    double? textScale,
    bool? groupByProject,
    List<String>? quickPrompts,
  }) {
    return AppPreferences(
      themeMode: themeMode ?? this.themeMode,
      textScale: textScale ?? this.textScale,
      groupByProject: groupByProject ?? this.groupByProject,
      quickPrompts: quickPrompts ?? this.quickPrompts,
    );
  }

  Map<String, dynamic> toJson() => {
        'themeMode': themeMode,
        'textScale': textScale,
        'groupByProject': groupByProject,
        'quickPrompts': quickPrompts,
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
    return AppPreferences(
      themeMode: themeMode,
      textScale: textScale,
      groupByProject: groupByProject,
      quickPrompts: List.unmodifiable(quickPrompts),
    );
  }
}

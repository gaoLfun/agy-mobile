/// ACP 核心会话、消息、权限、命令与连接配置领域模型。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'acp_interaction_models.dart';

export 'acp_interaction_models.dart';
export 'acp_workspace_models.dart';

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
  final ToolStructuredDetail? structured;

  const ToolCallItem({
    required this.toolCallId,
    required this.title,
    this.kind = '',
    this.status = 'in_progress',
    this.detail,
    this.fileDiffs = const [],
    this.structured,
  });

  ToolCallItem copyWith({
    String? title,
    String? kind,
    String? status,
    String? detail,
    List<FileDiffItem>? fileDiffs,
    ToolStructuredDetail? structured,
  }) {
    return ToolCallItem(
      toolCallId: toolCallId,
      title: title ?? this.title,
      kind: kind ?? this.kind,
      status: status ?? this.status,
      detail: detail ?? this.detail,
      fileDiffs: fileDiffs ?? this.fileDiffs,
      structured: structured ?? this.structured,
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
        if (structured != null) 'structured': structured!.toJson(),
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
    final rawStructured = j['structured'];
    final structured = rawStructured is Map<String, dynamic>
        ? ToolStructuredDetail.fromJson(rawStructured)
        : null;
    return ToolCallItem(
      toolCallId: (j['toolCallId'] as String?) ?? '',
      title: (j['title'] as String?) ?? '工具调用',
      kind: (j['kind'] as String?) ?? '',
      status: (j['status'] as String?) ?? 'completed',
      detail: j['detail'] as String?,
      fileDiffs: diffs,
      structured: structured,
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

/// 聊天上传的文件附件（按 ACP 标准 embeddedContext resource 块发送，支持文本与二进制）。
class ChatFileAttachment {
  final String name;
  final String mimeType;
  final int sizeBytes;
  final String? textContent;
  final String? base64Data;

  const ChatFileAttachment({
    required this.name,
    required this.mimeType,
    required this.sizeBytes,
    this.textContent,
    this.base64Data,
  });

  bool get isText => textContent != null;

  String get sizeLabel {
    if (sizeBytes >= 1024 * 1024) {
      return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (sizeBytes >= 1024) {
      return '${(sizeBytes / 1024).toStringAsFixed(1)} KB';
    }
    return '$sizeBytes B';
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'mimeType': mimeType,
        'sizeBytes': sizeBytes,
        if (textContent != null) 'textContent': textContent,
        if (base64Data != null) 'base64Data': base64Data,
      };

  factory ChatFileAttachment.fromJson(Map<String, dynamic> j) =>
      ChatFileAttachment(
        name: (j['name'] as String?) ?? 'file',
        mimeType: (j['mimeType'] as String?) ?? 'application/octet-stream',
        sizeBytes: (j['sizeBytes'] as num?)?.toInt() ?? 0,
        textContent: j['textContent'] as String?,
        base64Data: j['base64Data'] as String?,
      );
}

class ChatMessage {
  final String id;
  final ChatRole role;
  final String text;
  final String thinking;
  final List<ToolCallItem> toolCalls;
  final List<ChatImageAttachment> images;
  final List<ChatFileAttachment> files;
  final DateTime createdAt;
  final bool isStreaming;
  final List<MessageBlock> blocks;
  final int? turnDurationMs;
  final int? thinkingDurationMs;
  final String? modelName;
  final int? turnInputTokens;
  final int? turnOutputTokens;
  final int? turnCacheReadTokens;
  final bool isCompaction;

  const ChatMessage({
    required this.id,
    required this.role,
    required this.text,
    this.thinking = '',
    this.toolCalls = const [],
    this.images = const [],
    this.files = const [],
    required this.createdAt,
    this.isStreaming = false,
    this.blocks = const [],
    this.turnDurationMs,
    this.thinkingDurationMs,
    this.modelName,
    this.turnInputTokens,
    this.turnOutputTokens,
    this.turnCacheReadTokens,
    this.isCompaction = false,
  });

  /// 本轮增量总 Token 数（仅当至少存在一项分项 Token 指标时返回非空）。
  int? get turnTotalTokens {
    if (turnInputTokens == null &&
        turnOutputTokens == null &&
        turnCacheReadTokens == null) {
      return null;
    }
    return (turnInputTokens ?? 0) +
        (turnOutputTokens ?? 0) +
        (turnCacheReadTokens ?? 0);
  }

  ChatMessage copyWith({
    String? text,
    String? thinking,
    List<ToolCallItem>? toolCalls,
    List<ChatImageAttachment>? images,
    List<ChatFileAttachment>? files,
    bool? isStreaming,
    List<MessageBlock>? blocks,
    int? turnDurationMs,
    int? thinkingDurationMs,
    String? modelName,
    int? turnInputTokens,
    int? turnOutputTokens,
    int? turnCacheReadTokens,
    bool? isCompaction,
  }) {
    return ChatMessage(
      id: id,
      role: role,
      text: text ?? this.text,
      thinking: thinking ?? this.thinking,
      toolCalls: toolCalls ?? this.toolCalls,
      images: images ?? this.images,
      files: files ?? this.files,
      createdAt: createdAt,
      isStreaming: isStreaming ?? this.isStreaming,
      blocks: blocks ?? this.blocks,
      turnDurationMs: turnDurationMs ?? this.turnDurationMs,
      thinkingDurationMs: thinkingDurationMs ?? this.thinkingDurationMs,
      modelName: modelName ?? this.modelName,
      turnInputTokens: turnInputTokens ?? this.turnInputTokens,
      turnOutputTokens: turnOutputTokens ?? this.turnOutputTokens,
      turnCacheReadTokens: turnCacheReadTokens ?? this.turnCacheReadTokens,
      isCompaction: isCompaction ?? this.isCompaction,
    );
  }

  Map<String, dynamic> toDbMap(
    String sessionId,
    int seq, {
    String serverId = 'default',
  }) {
    final hasMeta = blocks.isNotEmpty ||
        turnDurationMs != null ||
        thinkingDurationMs != null ||
        (modelName != null && modelName!.isNotEmpty) ||
        turnInputTokens != null ||
        turnOutputTokens != null ||
        turnCacheReadTokens != null ||
        isCompaction;
    // 复用 images_json 存放图片、文件元信息与时间线/轮次元数据（0 表结构迁移，不落大文件内容防膨胀）
    final attachments = <Map<String, dynamic>>[
      ...images.map((e) => e.toJson()),
      for (final f in files)
        {
          'kind': 'file',
          'name': f.name,
          'mimeType': f.mimeType,
          'sizeBytes': f.sizeBytes,
        },
      if (hasMeta)
        {
          'kind': '_meta',
          if (blocks.isNotEmpty) 'blocks': blocks.map((b) => b.toJson()).toList(),
          if (turnDurationMs != null) 'turnDurationMs': turnDurationMs,
          if (thinkingDurationMs != null)
            'thinkingDurationMs': thinkingDurationMs,
          if (modelName != null && modelName!.isNotEmpty) 'modelName': modelName,
          if (turnInputTokens != null) 'turnInputTokens': turnInputTokens,
          if (turnOutputTokens != null) 'turnOutputTokens': turnOutputTokens,
          if (turnCacheReadTokens != null)
            'turnCacheReadTokens': turnCacheReadTokens,
          if (isCompaction) 'isCompaction': true,
        },
    ];
    return {
      'server_id': serverId,
      'id': id,
      'session_id': sessionId,
      'seq': seq,
      'role': role.name,
      'text': text,
      'thinking': thinking,
      'tool_calls_json': jsonEncode(toolCalls.map((e) => e.toJson()).toList()),
      'images_json': jsonEncode(attachments),
      'created_at': createdAt.millisecondsSinceEpoch,
    };
  }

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
    final imgs = <ChatImageAttachment>[];
    final files = <ChatFileAttachment>[];
    var blocks = const <MessageBlock>[];
    int? turnDurationMs;
    int? thinkingDurationMs;
    String? modelName;
    int? turnInputTokens;
    int? turnOutputTokens;
    int? turnCacheReadTokens;
    var isCompaction = false;
    final rawImgs = m['images_json'] as String?;
    if (rawImgs != null && rawImgs.isNotEmpty) {
      final decoded = jsonDecode(rawImgs);
      if (decoded is List) {
        for (final item in decoded.whereType<Map<String, dynamic>>()) {
          final kind = item['kind'];
          if (kind == 'file') {
            files.add(ChatFileAttachment.fromJson(item));
          } else if (kind == '_meta') {
            final rawBlocks = item['blocks'];
            if (rawBlocks is List) {
              blocks = List.unmodifiable(
                rawBlocks
                    .whereType<Map<String, dynamic>>()
                    .map(MessageBlock.fromJson),
              );
            }
            turnDurationMs = (item['turnDurationMs'] as num?)?.toInt();
            thinkingDurationMs = (item['thinkingDurationMs'] as num?)?.toInt();
            modelName = item['modelName'] as String?;
            turnInputTokens = (item['turnInputTokens'] as num?)?.toInt();
            turnOutputTokens = (item['turnOutputTokens'] as num?)?.toInt();
            turnCacheReadTokens =
                (item['turnCacheReadTokens'] as num?)?.toInt();
            isCompaction = item['isCompaction'] == true;
          } else {
            imgs.add(ChatImageAttachment.fromJson(item));
          }
        }
      }
    }
    return ChatMessage(
      id: (m['id'] as String?) ?? '',
      role: role,
      text: (m['text'] as String?) ?? '',
      thinking: (m['thinking'] as String?) ?? '',
      toolCalls: tools,
      images: imgs,
      files: files,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (m['created_at'] as int?) ?? 0,
      ),
      blocks: blocks,
      turnDurationMs: turnDurationMs,
      thinkingDurationMs: thinkingDurationMs,
      modelName: modelName,
      turnInputTokens: turnInputTokens,
      turnOutputTokens: turnOutputTokens,
      turnCacheReadTokens: turnCacheReadTokens,
      isCompaction: isCompaction,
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

/// ACP 斜杠命令与技能条目（兼容 2025-2026 `inputHint` 输入占位提示）。
class SlashCommandOption {
  final String name;
  final String description;
  final bool? _explicitBuiltIn;
  final String? inputHint;

  const SlashCommandOption({
    required this.name,
    this.description = '',
    bool? isBuiltIn,
    this.inputHint,
  }) : _explicitBuiltIn = isBuiltIn;

  /// 是否为内置斜杠命令（未显式指定时按官方内置命令表自动归类，其余归为技能）。
  bool get isBuiltIn =>
      _explicitBuiltIn ?? builtInSlashCommandNames.contains(name.toLowerCase());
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
  final String toolCallId;

  const PermissionRequestItem({
    required this.rpcId,
    required this.sessionId,
    required this.title,
    required this.detail,
    required this.options,
    this.toolCallId = '',
  });

  /// 识别 ACP 借用权限通道发出的选择题问答（`interaction_` 前缀），禁止自动审批误答。
  bool get isUserQuestion => toolCallId.startsWith('interaction_');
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

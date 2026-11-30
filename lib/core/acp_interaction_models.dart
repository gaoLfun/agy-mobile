/// ACP 扩展交互模型：任务步骤清单（Plan）、问答表单（Elicitation）、
/// 结构化工具详情（Shell/Read/Write/Search/MCP）、官方额度报告及内置命令分类。
library;

/// 官方 Antigravity CLI 内置斜杠命令清单（与自定义技能区分展示）。
const Set<String> builtInSlashCommandNames = {
  'goal',
  'compact',
  'schedule',
  'browser',
  'plan',
  'grill-me',
  'teamwork',
  'learn',
  'boost',
  'clear',
  'help',
  'usage',
  'quota',
};

/// 实时任务清单单步条目（对应 ACP `session/update` 的 `plan` 通知）。
class PlanStepItem {
  final String content;
  final String status; // pending / in_progress / completed / failed / skipped
  final String priority;

  const PlanStepItem({
    required this.content,
    this.status = 'pending',
    this.priority = 'medium',
  });

  bool get isCompleted => status == 'completed' || status == 'done';
  bool get isInProgress => status == 'in_progress' || status == 'running';
  bool get isFailed => status == 'failed' || status == 'error';
  bool get isSkipped => status == 'skipped';
}

/// 时间线消息块类型（按真实到达顺序保序渲染）。
enum MessageBlockKind { thinking, text, toolCall, compaction }

/// 助手消息内部按到达顺序记录的时间线块（思考、正文、工具调用或上下文压缩分割条）。
class MessageBlock {
  final MessageBlockKind kind;
  final String text;
  final String? toolCallId;

  const MessageBlock({
    required this.kind,
    this.text = '',
    this.toolCallId,
  });

  MessageBlock copyWith({
    MessageBlockKind? kind,
    String? text,
    String? toolCallId,
  }) {
    return MessageBlock(
      kind: kind ?? this.kind,
      text: text ?? this.text,
      toolCallId: toolCallId ?? this.toolCallId,
    );
  }

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        if (text.isNotEmpty) 'text': text,
        if (toolCallId != null && toolCallId!.isNotEmpty)
          'toolCallId': toolCallId,
      };

  factory MessageBlock.fromJson(Map<String, dynamic> j) {
    final kindStr = (j['kind'] as String?) ?? 'text';
    final kind = MessageBlockKind.values.firstWhere(
      (k) => k.name == kindStr,
      orElse: () => MessageBlockKind.text,
    );
    return MessageBlock(
      kind: kind,
      text: (j['text'] as String?) ?? '',
      toolCallId: j['toolCallId'] as String?,
    );
  }
}

/// 代码变更行数统计（用于徽章展示 `+N -M`）。
class DiffStat {
  final int added;
  final int removed;

  const DiffStat({this.added = 0, this.removed = 0});

  bool get isEmpty => added == 0 && removed == 0;
  int get totalChanged => added + removed;

  DiffStat operator +(DiffStat other) =>
      DiffStat(added: added + other.added, removed: removed + other.removed);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DiffStat && added == other.added && removed == other.removed;

  @override
  int get hashCode => Object.hash(added, removed);
}

/// 结构化工具详情类型（用于移动端差异化卡片渲染）。
enum ToolDetailType { shell, read, write, search, mcp }

/// 从 ACP `tool_call` / `tool_call_update` 中提取的结构化元数据。
class ToolStructuredDetail {
  final ToolDetailType type;
  final String? command;
  final int? exitCode;
  final String? output;
  final String? fullOutput;
  final String? rawInputJson;
  final String? rawOutputJson;
  final String? filePath;
  final int? startLine;
  final int? endLine;
  final String? query;
  final String? mcpServer;
  final String? mcpTool;

  const ToolStructuredDetail({
    required this.type,
    this.command,
    this.exitCode,
    this.output,
    this.fullOutput,
    this.rawInputJson,
    this.rawOutputJson,
    this.filePath,
    this.startLine,
    this.endLine,
    this.query,
    this.mcpServer,
    this.mcpTool,
  });

  Map<String, dynamic> toJson() => {
        'type': type.name,
        if (command != null) 'command': command,
        if (exitCode != null) 'exitCode': exitCode,
        if (output != null) 'output': output,
        if (fullOutput != null) 'fullOutput': fullOutput,
        if (rawInputJson != null) 'rawInputJson': rawInputJson,
        if (rawOutputJson != null) 'rawOutputJson': rawOutputJson,
        if (filePath != null) 'filePath': filePath,
        if (startLine != null) 'startLine': startLine,
        if (endLine != null) 'endLine': endLine,
        if (query != null) 'query': query,
        if (mcpServer != null) 'mcpServer': mcpServer,
        if (mcpTool != null) 'mcpTool': mcpTool,
      };

  factory ToolStructuredDetail.fromJson(Map<String, dynamic> j) {
    final typeName = (j['type'] as String?) ?? '';
    final type = ToolDetailType.values.firstWhere(
      (t) => t.name == typeName,
      orElse: () => ToolDetailType.shell,
    );
    return ToolStructuredDetail(
      type: type,
      command: j['command'] as String?,
      exitCode: (j['exitCode'] as num?)?.toInt(),
      output: j['output'] as String?,
      fullOutput: j['fullOutput'] as String?,
      rawInputJson: j['rawInputJson'] as String?,
      rawOutputJson: j['rawOutputJson'] as String?,
      filePath: j['filePath'] as String?,
      startLine: (j['startLine'] as num?)?.toInt(),
      endLine: (j['endLine'] as num?)?.toInt(),
      query: j['query'] as String?,
      mcpServer: j['mcpServer'] as String?,
      mcpTool: j['mcpTool'] as String?,
    );
  }
}

/// ACP Elicitation 表单单选/多选选项。
class ElicitationOption {
  final String value;
  final String label;
  final String description;

  const ElicitationOption({
    required this.value,
    required this.label,
    this.description = '',
  });
}

enum ElicitationFieldType { singleChoice, multiChoice, boolean, text }

/// ACP Elicitation 表单字段定义。
class ElicitationField {
  final String key;
  final String title;
  final String description;
  final ElicitationFieldType type;
  final bool required;
  final List<ElicitationOption> options;
  final String? otherKey;
  final String? otherSentinel;
  final String? defaultValue;

  const ElicitationField({
    required this.key,
    required this.title,
    this.description = '',
    required this.type,
    this.required = false,
    this.options = const [],
    this.otherKey,
    this.otherSentinel,
    this.defaultValue,
  });
}

/// ACP `elicitation/create` 交互请求（兼容表单问答 `form` 与外部 URL 授权 `url` 双模式）。
class ElicitationRequestItem {
  final Object rpcId;
  final String sessionId;
  final String message;
  final List<ElicitationField> fields;
  final String mode;
  final String? url;

  const ElicitationRequestItem({
    required this.rpcId,
    required this.sessionId,
    this.message = '',
    this.fields = const [],
    this.mode = 'form',
    this.url,
  });

  /// 是否为 ACP 2025-2026 URL 外部授权/确认模式。
  bool get isUrlMode => mode == 'url' && (url?.isNotEmpty ?? false);
}

/// 离线纯文本待发送提示词条目（按会话分组持久化至 SQLite v3，轻巧防爆库）。
class OutboxPromptItem {
  final String id;
  final String sessionId;
  final String text;
  final DateTime createdAt;

  const OutboxPromptItem({
    required this.id,
    required this.sessionId,
    required this.text,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'sessionId': sessionId,
        'text': text,
        'createdAt': createdAt.millisecondsSinceEpoch,
      };

  factory OutboxPromptItem.fromJson(Map<String, dynamic> j) {
    final rawCreated = j['createdAt'] ?? j['created_at'];
    DateTime createdAt;
    if (rawCreated is num) {
      createdAt = DateTime.fromMillisecondsSinceEpoch(rawCreated.toInt());
    } else if (rawCreated is String) {
      createdAt = DateTime.tryParse(rawCreated) ??
          DateTime.fromMillisecondsSinceEpoch(0);
    } else {
      createdAt = DateTime.fromMillisecondsSinceEpoch(0);
    }
    return OutboxPromptItem(
      id: (j['id'] as String?) ?? '',
      sessionId: (j['sessionId'] as String?) ??
          (j['session_id'] as String?) ??
          '',
      text: (j['text'] as String?) ?? '',
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toDbMap({required String serverId}) => {
        'id': id,
        'server_id': serverId,
        'session_id': sessionId,
        'text': text,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  factory OutboxPromptItem.fromDbMap(Map<String, dynamic> m) =>
      OutboxPromptItem(
        id: (m['id'] as String?) ?? '',
        sessionId: (m['session_id'] as String?) ?? '',
        text: (m['text'] as String?) ?? '',
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (m['created_at'] as num?)?.toInt() ?? 0,
        ),
      );
}

/// ACP 2025-2026 快捷建议提示词（可用于欢迎卡片或推荐追问）。
class PromptSuggestionItem {
  final String label;
  final String prompt;

  const PromptSuggestionItem({
    required this.label,
    required this.prompt,
  });

  Map<String, dynamic> toJson() => {
        'label': label,
        'prompt': prompt,
      };

  factory PromptSuggestionItem.fromJson(Map<String, dynamic> j) =>
      PromptSuggestionItem(
        label: (j['label'] as String?) ?? '',
        prompt: (j['prompt'] as String?) ?? '',
      );
}

/// 官方 `agy -p /usage` 单条配额窗口项。
class AccountQuotaItem {
  final String pool;
  final String window;
  final double remainingPct;
  final DateTime? resetAt;
  final String rawReset;

  const AccountQuotaItem({
    required this.pool,
    required this.window,
    required this.remainingPct,
    this.resetAt,
    this.rawReset = '',
  });

  factory AccountQuotaItem.fromJson(Map<String, dynamic> j) {
    DateTime? resetAt;
    final rawResetAt = j['resetAt'];
    if (rawResetAt is String && rawResetAt.isNotEmpty) {
      resetAt = DateTime.tryParse(rawResetAt);
    }
    return AccountQuotaItem(
      pool: (j['pool'] as String?) ?? '',
      window: (j['window'] as String?) ?? '',
      remainingPct: (j['remainingPct'] as num?)?.toDouble() ?? 0.0,
      resetAt: resetAt,
      rawReset: (j['rawReset'] as String?) ?? '',
    );
  }
}

/// 官方按需配额查询报告（仅来自 `bridge/quota` -> `agy -p /usage`）。
class AccountQuotaReport {
  final List<AccountQuotaItem> items;
  final String rawText;
  final DateTime? fetchedAt;
  final bool cached;

  const AccountQuotaReport({
    required this.items,
    this.rawText = '',
    this.fetchedAt,
    this.cached = false,
  });

  factory AccountQuotaReport.fromJson(Map<String, dynamic> j) {
    final rawItems = j['items'];
    final items = rawItems is List
        ? rawItems
            .whereType<Map<String, dynamic>>()
            .map(AccountQuotaItem.fromJson)
            .where((e) => e.pool.isNotEmpty)
            .toList(growable: false)
        : const <AccountQuotaItem>[];
    DateTime? fetchedAt;
    final rawFetched = j['fetchedAt'];
    if (rawFetched is String && rawFetched.isNotEmpty) {
      fetchedAt = DateTime.tryParse(rawFetched);
    }
    return AccountQuotaReport(
      items: List.unmodifiable(items),
      rawText: (j['rawText'] as String?) ?? '',
      fetchedAt: fetchedAt,
      cached: j['cached'] == true,
    );
  }
}

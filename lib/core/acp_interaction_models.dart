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

/// 结构化工具详情类型（用于移动端差异化卡片渲染）。
enum ToolDetailType { shell, read, write, search, mcp }

/// 从 ACP `tool_call` / `tool_call_update` 中提取的结构化元数据。
class ToolStructuredDetail {
  final ToolDetailType type;
  final String? command;
  final int? exitCode;
  final String? output;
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

/// ACP `elicitation/create` 问答表单请求。
class ElicitationRequestItem {
  final Object rpcId;
  final String sessionId;
  final String message;
  final List<ElicitationField> fields;

  const ElicitationRequestItem({
    required this.rpcId,
    required this.sessionId,
    required this.message,
    required this.fields,
  });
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

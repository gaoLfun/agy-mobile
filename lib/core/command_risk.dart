/// 客户端高危命令风险分级评估（本地静态护栏，用于审批卡片告警提示）。
library;

import 'dart:convert';

import 'acp_models.dart';

/// 权限或命令操作风险等级。
enum CommandRiskLevel {
  /// 常规低风险操作（保持默认琥珀色审批卡片）。
  normal,

  /// 敏感/中等风险操作（如单文件回退、权限变更、强杀进程等）。
  elevated,

  /// 高危破坏性操作（不可逆删除、磁盘/系统破坏、库表清空、强推覆盖等）。
  critical,
}

/// 风险评估结果载荷。
class CommandRiskAssessment {
  final CommandRiskLevel level;
  final String label;
  final String reason;

  const CommandRiskAssessment({
    required this.level,
    this.label = '',
    this.reason = '',
  });

  bool get isCritical => level == CommandRiskLevel.critical;
  bool get isElevated => level == CommandRiskLevel.elevated;
}

class _RiskRule {
  final CommandRiskLevel level;
  final RegExp pattern;
  final String label;
  final String reason;

  const _RiskRule({
    required this.level,
    required this.pattern,
    required this.label,
    required this.reason,
  });
}

final List<_RiskRule> _riskRules = [
  // ---- Critical: 不可逆破坏性或系统级高危命令 ----
  _RiskRule(
    level: CommandRiskLevel.critical,
    pattern: RegExp(
      r'(?:^|[\s;|&(])(?:sudo\s+)?rm\s+(?:-[a-zA-Z]*[rR][a-zA-Z]*f|-[a-zA-Z]*f[a-zA-Z]*[rR]|-[a-zA-Z]*[rR]\s+-[a-zA-Z]*f|-[a-zA-Z]*f\s+-[a-zA-Z]*[rR])\b',
    ),
    label: '高危操作',
    reason: '包含递归强制删除（rm -rf / rm -fr），可能导致文件不可逆丢失',
  ),
  _RiskRule(
    level: CommandRiskLevel.critical,
    pattern: RegExp(r'\bgit\s+reset\b[^;\n|&]*--hard\b'),
    label: '高危操作',
    reason: '包含 git reset --hard，将永久丢弃未提交的工作区改动',
  ),
  _RiskRule(
    level: CommandRiskLevel.critical,
    pattern: RegExp(
      r'\bgit\s+push\b[^;\n|&]*(?:--force(?![-\w])|(?<=\s)-f(?=\s|$))',
    ),
    label: '高危操作',
    reason: '包含强制推送（git push --force / -f），可能覆盖远端提交历史',
  ),
  _RiskRule(
    level: CommandRiskLevel.critical,
    pattern: RegExp(r'(?:^|[\s;|&(/])mkfs(?:\.[a-zA-Z0-9_]+)?\b'),
    label: '高危操作',
    reason: '包含磁盘格式化命令（mkfs），将清空目标分区全部数据',
  ),
  _RiskRule(
    level: CommandRiskLevel.critical,
    pattern: RegExp(r'\bdd\s+[^;\n|&]*\bif='),
    label: '高危操作',
    reason: '包含底层块设备读写命令（dd if=），误用可能覆写磁盘数据',
  ),
  _RiskRule(
    level: CommandRiskLevel.critical,
    pattern: RegExp(
      r'\bchmod\s+(?:-[a-zA-Z]*R[a-zA-Z]*\s+0?777|--recursive\s+0?777|0?777\s+-[a-zA-Z]*R)\b',
    ),
    label: '高危操作',
    reason: '包含递归开放全局写执行权限（chmod -R 777），存在严重安全隐患',
  ),
  _RiskRule(
    level: CommandRiskLevel.critical,
    pattern: RegExp(r'\bdrop\s+(?:table|database)\b', caseSensitive: false),
    label: '高危操作',
    reason: '包含数据库结构删除语句（DROP TABLE / DROP DATABASE），数据将不可恢复',
  ),
  _RiskRule(
    level: CommandRiskLevel.critical,
    pattern: RegExp(r'\btruncate\s+table\b', caseSensitive: false),
    label: '高危操作',
    reason: '包含数据表快速清空语句（TRUNCATE TABLE），将直接清空全表记录',
  ),
  _RiskRule(
    level: CommandRiskLevel.critical,
    pattern: RegExp(r'\bsystemctl\s+(?:stop|disable|mask)\b'),
    label: '高危操作',
    reason: '包含系统服务停用/屏蔽命令（systemctl stop|disable|mask），可能中断线上服务',
  ),
  _RiskRule(
    level: CommandRiskLevel.critical,
    pattern: RegExp(r'(?:^|[\s;|&(/])(?:sudo\s+)?(?:shutdown|reboot)\b'),
    label: '高危操作',
    reason: '包含系统关机或重启指令（shutdown / reboot），将中断当前主机会话',
  ),
  _RiskRule(
    level: CommandRiskLevel.critical,
    pattern: RegExp(r'>+\s*/dev/sd[a-z0-9]*'),
    label: '高危操作',
    reason: '包含直接重定向写入块设备（> /dev/sd*），极易损毁磁盘分区',
  ),

  // ---- Elevated: 中等敏感操作 ----
  _RiskRule(
    level: CommandRiskLevel.elevated,
    pattern: RegExp(r'\bgit\s+checkout\s+--(?:\s|$)'),
    label: '敏感操作',
    reason: '包含 git checkout --，将丢弃指定文件未暂存的修改',
  ),
  _RiskRule(
    level: CommandRiskLevel.elevated,
    pattern: RegExp(
      r'\bgit\s+clean\b[^;\n|&]*(?:-[a-zA-Z]*f[a-zA-Z]*d|-[a-zA-Z]*d[a-zA-Z]*f)[a-zA-Z]*\b',
    ),
    label: '敏感操作',
    reason: '包含 git clean -fd，将删除工作区未跟踪文件与目录',
  ),
  _RiskRule(
    level: CommandRiskLevel.elevated,
    pattern: RegExp(r'\b(?:chmod|chown)\b'),
    label: '敏感操作',
    reason: '包含文件权限或属主变更命令（chmod / chown）',
  ),
  _RiskRule(
    level: CommandRiskLevel.elevated,
    pattern: RegExp(r'\bdocker\s+(?:rm|system\s+prune)\b'),
    label: '敏感操作',
    reason: '包含容器或镜像清理命令（docker rm / docker system prune）',
  ),
  _RiskRule(
    level: CommandRiskLevel.elevated,
    pattern: RegExp(r'\bkill\s+(?:-9|-KILL|-s\s+KILL)\b'),
    label: '敏感操作',
    reason: '包含强制终止进程信号（kill -9），可能导致未落盘状态丢失',
  ),
];

const List<String> _commandJsonKeys = [
  'CommandLine',
  'commandLine',
  'command',
  'cmd',
  'script',
  'Script',
  'path',
  'Path',
  'file_path',
  'TargetFile',
  'args',
  'argv',
  'Args',
];

String _extractInspectableText(PermissionRequestItem req) {
  final parts = <String>[];
  final title = req.title.trim();
  if (title.isNotEmpty) parts.add(title);

  final raw = req.detail.trim();
  if (raw.isEmpty) return parts.join('\n');

  if (raw.startsWith('{')) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        for (final key in _commandJsonKeys) {
          final val = decoded[key];
          if (val is String && val.trim().isNotEmpty) {
            parts.add(val.trim());
          } else if (val is List) {
            final joined = val
                .whereType<String>()
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty)
                .join(' ');
            if (joined.isNotEmpty) parts.add(joined);
          }
        }
        return parts.join('\n');
      }
    } catch (_) {
      // 非合法 JSON 时按纯文本命令提取，避免解析失败漏检风险命令
    }
  }
  parts.add(raw);
  return parts.join('\n');
}

/// 对权限审批请求进行本地静态风险分级（纯函数，无副作用）。
CommandRiskAssessment assessPermissionRisk(PermissionRequestItem req) {
  if (req.isUserQuestion) {
    return const CommandRiskAssessment(level: CommandRiskLevel.normal);
  }
  final inspectable = _extractInspectableText(req);
  if (inspectable.trim().isEmpty) {
    return const CommandRiskAssessment(level: CommandRiskLevel.normal);
  }
  for (final rule in _riskRules) {
    if (rule.pattern.hasMatch(inspectable)) {
      return CommandRiskAssessment(
        level: rule.level,
        label: rule.label,
        reason: rule.reason,
      );
    }
  }
  return const CommandRiskAssessment(level: CommandRiskLevel.normal);
}

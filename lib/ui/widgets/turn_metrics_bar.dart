import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// 助手回复轮次指标页脚（如 `用时 18s · Neon · 2.4K tok`），点击弹出本轮耗时与 Token 明细小卡片。
class TurnMetricsBar extends StatelessWidget {
  final int? durationMs;
  final int? thinkingDurationMs;
  final String? modelName;
  final int? inputTokens;
  final int? outputTokens;
  final int? cacheReadTokens;
  final bool hapticEnabled;

  const TurnMetricsBar({
    super.key,
    this.durationMs,
    this.thinkingDurationMs,
    this.modelName,
    this.inputTokens,
    this.outputTokens,
    this.cacheReadTokens,
    this.hapticEnabled = false,
  });

  bool get hasAnyMetric =>
      (durationMs != null && durationMs! > 0) ||
      (thinkingDurationMs != null && thinkingDurationMs! > 0) ||
      (modelName != null && modelName!.trim().isNotEmpty) ||
      (inputTokens != null && inputTokens! > 0) ||
      (outputTokens != null && outputTokens! > 0) ||
      (cacheReadTokens != null && cacheReadTokens! > 0);

  int get _totalTokens => (inputTokens ?? 0) + (outputTokens ?? 0);

  static String formatDuration(int ms) {
    if (ms <= 0) return '0s';
    if (ms < 1000) {
      final tenths = (ms / 100).round().clamp(1, 9);
      return '0.${tenths}s';
    }
    final sec = (ms / 1000).round();
    if (sec < 60) return '${sec}s';
    final min = sec ~/ 60;
    final rem = sec % 60;
    return rem == 0 ? '${min}m' : '${min}m${rem}s';
  }

  static String formatTokens(int count) {
    if (count >= 1000000) {
      return '${(count / 1000000).toStringAsFixed(1)}M tok';
    }
    if (count >= 1000) {
      return '${(count / 1000).toStringAsFixed(1)}K tok';
    }
    return '$count tok';
  }

  static String shortModelLabel(String raw) {
    final lower = raw.trim().toLowerCase();
    if (lower.isEmpty) return '';
    if (lower.contains('neon')) return 'Neon';
    if (lower.contains('hydrogen')) return 'Hydrogen';
    if (lower.contains('carbon')) return 'Carbon';
    if (lower.contains('argon')) return 'Argon';
    if (lower.contains('flash')) return 'Flash';
    if (lower.contains('opus')) return 'Opus';
    if (lower.contains('sonnet')) return 'Sonnet';
    if (lower.contains('haiku')) return 'Haiku';
    if (lower.contains('pro')) return 'Pro';
    final trimmed = raw.trim();
    return trimmed.length > 14 ? '${trimmed.substring(0, 14)}…' : trimmed;
  }

  String _summaryText() {
    final parts = <String>[];
    if (durationMs != null && durationMs! > 0) {
      parts.add('用时 ${formatDuration(durationMs!)}');
    }
    final model = shortModelLabel(modelName ?? '');
    if (model.isNotEmpty) {
      parts.add(model);
    }
    if (_totalTokens > 0) {
      parts.add(formatTokens(_totalTokens));
    } else if (cacheReadTokens != null && cacheReadTokens! > 0) {
      parts.add('缓存 ${formatTokens(cacheReadTokens!)}');
    }
    return parts.join(' · ');
  }

  void _showDetailCard(BuildContext context) {
    if (hapticEnabled) {
      HapticFeedback.selectionClick();
    }
    final theme = Theme.of(context);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(
              Icons.insights_rounded,
              size: 20,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                '本轮执行指标',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (durationMs != null && durationMs! > 0)
              _MetricRow(
                label: '总耗时',
                value: formatDuration(durationMs!),
              ),
            if (thinkingDurationMs != null && thinkingDurationMs! > 0)
              _MetricRow(
                label: '思考耗时',
                value: formatDuration(thinkingDurationMs!),
              ),
            if (modelName != null && modelName!.trim().isNotEmpty)
              _MetricRow(
                label: '使用模型',
                value: modelName!.trim(),
              ),
            if (inputTokens != null && inputTokens! > 0)
              _MetricRow(
                label: '输入 Token',
                value: '$inputTokens',
              ),
            if (outputTokens != null && outputTokens! > 0)
              _MetricRow(
                label: '输出 Token',
                value: '$outputTokens',
              ),
            if (cacheReadTokens != null && cacheReadTokens! > 0)
              _MetricRow(
                label: '缓存命中',
                value: '$cacheReadTokens',
              ),
            if (_totalTokens > 0) ...[
              const Divider(height: 16),
              _MetricRow(
                label: '本轮总计',
                value: '$_totalTokens tokens',
                highlight: true,
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!hasAnyMetric) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final summary = _summaryText();
    if (summary.isEmpty) return const SizedBox.shrink();

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => _showDetailCard(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                summary,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant.withValues(
                    alpha: 0.85,
                  ),
                  fontSize: 11,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.info_outline_rounded,
              size: 12,
              color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetricRow extends StatelessWidget {
  final String label;
  final String value;
  final bool highlight;

  const _MetricRow({
    required this.label,
    required this.value,
    this.highlight = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: highlight ? FontWeight.w700 : FontWeight.w500,
                color: highlight
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurface,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// 时间线上下文压缩分割条（如 `── 已压缩上下文 ──`）。
class CompactionDivider extends StatelessWidget {
  final String label;

  const CompactionDivider({super.key, required this.label});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lineColor = theme.colorScheme.outlineVariant.withValues(alpha: 0.7);
    return Row(
      children: [
        Expanded(child: Divider(color: lineColor, thickness: 0.8)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
              fontSize: 11,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        Expanded(child: Divider(color: lineColor, thickness: 0.8)),
      ],
    );
  }
}

/// 助手气泡页脚操作按钮（重试 / 引用 / 复制共用）。
class MessageFooterActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const MessageFooterActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 3),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontSize: 11.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../theme.dart';

/// 2x2 用量统计 KPI 卡片网格。
class UsageKpiGrid extends StatelessWidget {
  final UsageStatsReport report;
  final String Function(int) formatTokens;
  final String Function(double) formatPercent;

  const UsageKpiGrid({
    super.key,
    required this.report,
    required this.formatTokens,
    required this.formatPercent,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: _KpiCard(
                icon: Icons.repeat_rounded,
                label: '调用轮次',
                value: '${report.totalTurns}',
                subtitle: '统计会话 ${report.sessionCount} 个',
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _KpiCard(
                icon: Icons.login_rounded,
                label: '新增输入 Token',
                value: formatTokens(report.inputTokens),
                subtitle: '未命中缓存部分',
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _KpiCard(
                icon: Icons.bolt_rounded,
                label: '缓存命中率',
                value: formatPercent(report.cacheHitRate),
                subtitle: '命中 ${formatTokens(report.cacheReadTokens)}',
                accentColor: const Color(0xFF16A34A),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _KpiCard(
                icon: Icons.logout_rounded,
                label: '输出 Token',
                value: formatTokens(report.outputTokens),
                subtitle: '模型生成回复总量',
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _KpiCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final String subtitle;
  final Color? accentColor;

  const _KpiCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.subtitle,
    this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = accentColor ?? theme.colorScheme.primary;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 15, color: color),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    label,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              value,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontFamily: AgyTheme.monoFont,
                fontFamilyFallback: AgyTheme.fontFallback,
                fontWeight: FontWeight.w700,
                color: accentColor ?? theme.colorScheme.onSurface,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

/// 按模型用量分布列表卡片。
class ModelBreakdownCard extends StatelessWidget {
  final List<ModelUsageStat> models;
  final String Function(int) formatTokens;

  const ModelBreakdownCard({
    super.key,
    required this.models,
    required this.formatTokens,
  });

  @override
  Widget build(BuildContext context) {
    final totalAll = models.fold<int>(0, (sum, m) => sum + m.totalTokens);
    final maxModelTokens = models.fold<int>(
      1,
      (mx, m) => math.max(mx, m.totalTokens),
    );

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            for (var i = 0; i < models.length; i++) ...[
              if (i > 0) const Divider(height: 18),
              _ModelUsageRow(
                stat: models[i],
                shareRatio: totalAll > 0 ? models[i].totalTokens / totalAll : 0,
                barRatio: models[i].totalTokens / maxModelTokens,
                formatTokens: formatTokens,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ModelUsageRow extends StatelessWidget {
  final ModelUsageStat stat;
  final double shareRatio;
  final double barRatio;
  final String Function(int) formatTokens;

  const _ModelUsageRow({
    required this.stat,
    required this.shareRatio,
    required this.barRatio,
    required this.formatTokens,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pct = (shareRatio * 100).toStringAsFixed(1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                stat.model,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${stat.turns} 轮 · $pct%',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: barRatio.clamp(0.02, 1.0),
            minHeight: 6,
            backgroundColor: theme.colorScheme.surfaceContainerHighest,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '输入 ${formatTokens(stat.inputTokens)}  ·  缓存 ${formatTokens(stat.cacheReadTokens)}  ·  输出 ${formatTokens(stat.outputTokens)}',
          style: theme.textTheme.labelSmall?.copyWith(
            fontFamily: AgyTheme.monoFont,
            fontFamilyFallback: AgyTheme.fontFallback,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}

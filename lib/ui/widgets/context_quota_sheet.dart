import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/app_controller.dart';
import '../theme.dart';
import 'account_quota_card.dart';
import 'refresh_feedback.dart';

/// 弹出聊天页「上下文与额度」聚合底部面板：
/// 集中展示当前上下文窗口占用、一键填入 `/compact`、本会话 Token 用量、官方 5h/周剩余额度与全量账本跳转入口。
void showContextQuotaSheet({
  required BuildContext context,
  required AppController controller,
  required VoidCallback onApplyCompact,
  required VoidCallback onOpenUsageStats,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => ContextQuotaSheet(
      controller: controller,
      onApplyCompact: onApplyCompact,
      onOpenUsageStats: onOpenUsageStats,
    ),
  );
}

/// 上下文与额度聚合面板主体，供弹窗与 Widget 测试复用。
class ContextQuotaSheet extends StatefulWidget {
  final AppController controller;
  final VoidCallback onApplyCompact;
  final VoidCallback onOpenUsageStats;

  const ContextQuotaSheet({
    super.key,
    required this.controller,
    required this.onApplyCompact,
    required this.onOpenUsageStats,
  });

  @override
  State<ContextQuotaSheet> createState() => _ContextQuotaSheetState();
}

class _ContextQuotaSheetState extends State<ContextQuotaSheet> {
  @override
  void initState() {
    super.initState();
    // 打开面板时若尚未加载本会话离线账本，静默读取本地统计（0 外部接口，不自动轮询官方配额）
    final ctrl = widget.controller;
    final stats = ctrl.usageStats;
    final needsSessionStats = stats == null ||
        stats.range != 'session' ||
        stats.sessionId != ctrl.activeSessionId;
    if (ctrl.isConnected && !ctrl.isLoadingUsageStats && needsSessionStats) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(ctrl.loadUsageStats(range: 'session'));
        }
      });
    }
  }

  String _formatTokens(int value) {
    if (value >= 1000000) {
      return '${(value / 1000000).toStringAsFixed(2)}M';
    }
    if (value >= 1000) {
      return '${(value / 1000).toStringAsFixed(1)}K';
    }
    return '$value';
  }

  Color _contextAccent(ThemeData theme, double ratio) {
    if (ratio >= 0.90) return theme.colorScheme.error;
    if (ratio >= 0.75) {
      return theme.brightness == Brightness.dark
          ? const Color(0xFFFBBF24)
          : const Color(0xFFB45309);
    }
    return theme.colorScheme.primary;
  }

  Future<void> _refreshSessionUsage(AppController ctrl) async {
    await ctrl.loadUsageStats(range: 'session');
    if (!mounted) return;
    final haptic = ctrl.preferences.hapticEnabled;
    if (ctrl.usageStatsError != null) {
      showRefreshToast(
        context,
        message: '本会话用量刷新失败',
        isError: true,
        haptic: haptic,
        onRetry: () => unawaited(_refreshSessionUsage(ctrl)),
      );
      return;
    }
    showRefreshToast(context, message: '本会话用量已更新', haptic: haptic);
  }

  Future<void> _refreshQuota(AppController ctrl) async {
    await ctrl.loadAccountQuota(force: ctrl.accountQuota != null);
    if (!mounted) return;
    final haptic = ctrl.preferences.hapticEnabled;
    if (ctrl.quotaError != null) {
      showRefreshToast(
        context,
        message: '官方额度查询失败',
        isError: true,
        haptic: haptic,
        onRetry: () => unawaited(_refreshQuota(ctrl)),
      );
      return;
    }
    final cachedHint = ctrl.accountQuota?.cached == true ? '（冷却缓存）' : '';
    showRefreshToast(context, message: '官方额度已更新$cachedHint', haptic: haptic);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sheetHeight = (MediaQuery.sizeOf(context).height * 0.76).clamp(
      360.0,
      640.0,
    );

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final ratio = ctrl.activeContextRatio;
        final pct = (ratio * 100).round().clamp(0, 100);
        final accent = _contextAccent(theme, ratio);
        final stats = ctrl.usageStats;

        return SizedBox(
          height: sheetHeight,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 10, 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.data_usage_rounded,
                      size: 20,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '上下文与额度',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  children: [
                    _buildContextCard(theme, ctrl, ratio, pct, accent),
                    const SizedBox(height: 12),
                    _buildSessionUsageCard(theme, ctrl, stats),
                    const SizedBox(height: 12),
                    AccountQuotaCard(
                      report: ctrl.accountQuota,
                      isLoading: ctrl.isLoadingQuota,
                      error: ctrl.quotaError,
                      isConnected: ctrl.isConnected,
                      onRefresh: () => unawaited(_refreshQuota(ctrl)),
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.of(context).pop();
                          widget.onOpenUsageStats();
                        },
                        icon: const Icon(Icons.bar_chart_rounded, size: 18),
                        label: const Text('查看全量账本与模型分布'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildContextCard(
    ThemeData theme,
    AppController ctrl,
    double ratio,
    int pct,
    Color accent,
  ) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    value: ratio.clamp(0.0, 1.0),
                    strokeWidth: 2.8,
                    color: accent,
                    backgroundColor: theme.colorScheme.surfaceContainerHighest,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '压缩对话上下文',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  '$pct%',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: accent,
                    fontFamily: AgyTheme.monoFont,
                    fontFamilyFallback: AgyTheme.fontFallback,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: ratio.clamp(0.0, 1.0),
                minHeight: 7,
                color: accent,
                backgroundColor: theme.colorScheme.surfaceContainerHighest,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${_formatTokens(ctrl.activeContextTokens)} / '
                    '${_formatTokens(ctrl.activeContextLimit)} tokens',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontFamily: AgyTheme.monoFont,
                      fontFamilyFallback: AgyTheme.fontFallback,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  onPressed: () {
                    Navigator.of(context).pop();
                    widget.onApplyCompact();
                  },
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                  ),
                  icon: const Icon(Icons.compress_rounded, size: 15),
                  label: const Text('填入 /compact'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSessionUsageCard(
    ThemeData theme,
    AppController ctrl,
    UsageStatsReport? stats,
  ) {
    final hasStats = stats != null;
    final hitPct = hasStats
        ? '${(stats.cacheHitRate * 100).clamp(0.0, 100.0).toStringAsFixed(1)}%'
        : '--';
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.analytics_outlined,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '本会话 Token 用量',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (hasStats && stats.updatedAt != null)
                        Text(
                          formatRelativeSyncTime(stats.updatedAt),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: (!ctrl.isConnected || ctrl.isLoadingUsageStats)
                      ? null
                      : () => unawaited(_refreshSessionUsage(ctrl)),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  icon: ctrl.isLoadingUsageStats
                      ? const SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded, size: 15),
                  label: const Text('刷新'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (!hasStats)
              Text(
                ctrl.isConnected
                    ? '点击刷新加载本会话累计轮次、缓存命中与输出消耗'
                    : '连接服务器后可读取本会话用量统计',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: _MiniMetric(
                      label: '轮次',
                      value: '${stats.totalTurns}',
                    ),
                  ),
                  Expanded(
                    child: _MiniMetric(
                      label: '新增输入',
                      value: _formatTokens(stats.inputTokens),
                    ),
                  ),
                  Expanded(
                    child: _MiniMetric(
                      label: '缓存命中',
                      value: hitPct,
                    ),
                  ),
                  Expanded(
                    child: _MiniMetric(
                      label: '输出',
                      value: _formatTokens(stats.outputTokens),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _MiniMetric extends StatelessWidget {
  final String label;
  final String value;

  const _MiniMetric({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            fontSize: 11,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: theme.textTheme.titleSmall?.copyWith(
            fontFamily: AgyTheme.monoFont,
            fontFamilyFallback: AgyTheme.fontFallback,
            fontWeight: FontWeight.w700,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}

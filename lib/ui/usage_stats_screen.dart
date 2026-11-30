import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/app_controller.dart';
import 'widgets/account_quota_card.dart';
import 'widgets/refresh_feedback.dart';
import 'widgets/usage_stats_cards.dart';

/// 纯本地离线用量统计页：展示 4 档时间窗口、2x2 KPI 网格与按模型用量分布。
class UsageStatsScreen extends StatefulWidget {
  final AppController controller;

  const UsageStatsScreen({super.key, required this.controller});

  @override
  State<UsageStatsScreen> createState() => _UsageStatsScreenState();
}

class _UsageStatsScreenState extends State<UsageStatsScreen> {
  @override
  void initState() {
    super.initState();
    // 每次进入页先秒展旧缓存，同时后台静默刷新最新账本（不再停留在旧数据）
    if (!widget.controller.isLoadingUsageStats &&
        widget.controller.isConnected) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(widget.controller.loadUsageStats());
        }
      });
    }
  }

  Future<void> _handleManualRefreshStats() async {
    final ctrl = widget.controller;
    await ctrl.loadUsageStats();
    if (!mounted) return;
    final haptic = ctrl.preferences.hapticEnabled;
    if (ctrl.usageStatsError != null) {
      showRefreshToast(
        context,
        message: '刷新用量统计失败',
        isError: true,
        haptic: haptic,
        onRetry: () => unawaited(_handleManualRefreshStats()),
      );
      return;
    }
    showRefreshToast(context, message: '用量统计已更新', haptic: haptic);
  }

  Future<void> _handleManualRefreshQuota() async {
    final ctrl = widget.controller;
    await ctrl.loadAccountQuota(force: ctrl.accountQuota != null);
    if (!mounted) return;
    final haptic = ctrl.preferences.hapticEnabled;
    if (ctrl.quotaError != null) {
      showRefreshToast(
        context,
        message: '官方额度查询失败',
        isError: true,
        haptic: haptic,
        onRetry: () => unawaited(_handleManualRefreshQuota()),
      );
      return;
    }
    final cachedHint = ctrl.accountQuota?.cached == true ? '（冷却缓存）' : '';
    showRefreshToast(context, message: '官方额度已更新$cachedHint', haptic: haptic);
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

  String _formatPercent(double ratio) {
    final pct = (ratio * 100).clamp(0.0, 100.0);
    return '${pct.toStringAsFixed(1)}%';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final report = ctrl.usageStats;
        final selectedRange = const {'today', '7d', 'session', 'all'}
                .contains(ctrl.usageRange)
            ? ctrl.usageRange
            : '7d';

        return Scaffold(
          appBar: AppBar(
            title: const Text('用量统计'),
            actions: [
              IconButton(
                tooltip: '刷新统计',
                icon: ctrl.isLoadingUsageStats
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded),
                onPressed: ctrl.isLoadingUsageStats
                    ? null
                    : () => unawaited(_handleManualRefreshStats()),
              ),
            ],
          ),
          body: SafeArea(
            child: Column(
              children: [
                TopSyncProgressBar(
                  visible: ctrl.isLoadingUsageStats || ctrl.isLoadingQuota,
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                    children: [
                      // 将官方账号剩余额度卡片置顶，无需翻过长账本即可查看 5h / 周额度
                      AccountQuotaCard(
                        report: ctrl.accountQuota,
                        isLoading: ctrl.isLoadingQuota,
                        error: ctrl.quotaError,
                        isConnected: ctrl.isConnected,
                        onRefresh: () => unawaited(_handleManualRefreshQuota()),
                      ),
                const SizedBox(height: 14),
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  style: SegmentedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    textStyle: theme.textTheme.labelMedium,
                  ),
                  segments: const [
                    ButtonSegment(value: 'today', label: Text('今日')),
                    ButtonSegment(value: '7d', label: Text('近 7 天')),
                    ButtonSegment(value: 'session', label: Text('当前会话')),
                    ButtonSegment(value: 'all', label: Text('全部')),
                  ],
                  selected: {selectedRange},
                  onSelectionChanged: (selection) {
                    unawaited(ctrl.loadUsageStats(range: selection.first));
                  },
                ),
                if (ctrl.usageStatsError != null &&
                    ctrl.usageStatsError!.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.errorContainer
                          .withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      ctrl.usageStatsError!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                if (ctrl.isLoadingUsageStats && report == null)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 48),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (report == null)
                  Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        children: [
                          Icon(
                            Icons.analytics_outlined,
                            size: 40,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            ctrl.isConnected
                                ? '点击右上角刷新加载本机用量账本'
                                : '连接服务器后可读取本机离线账本统计',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  )
                else ...[
                  UsageKpiGrid(
                    report: report,
                    formatTokens: _formatTokens,
                    formatPercent: _formatPercent,
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Text(
                        '按模型用量分布',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '共 ${report.sessionCount} 个会话',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (report.byModel.isEmpty)
                    Card(
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Center(
                          child: Text(
                            '当前时间范围内暂无调用记录',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    )
                  else
                    ModelBreakdownCard(
                      models: report.byModel,
                      formatTokens: _formatTokens,
                    ),
                ],
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer
                        .withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.verified_user_outlined,
                        size: 16,
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '纯本地离线账本统计，0 外部接口调用',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onPrimaryContainer,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
      },
    );
  }
}

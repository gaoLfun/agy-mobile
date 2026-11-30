import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import 'refresh_feedback.dart';

/// 官方账号剩余额度卡片（按需手动触发官方 CLI `/usage`，绝不后台轮询或调私有接口）。
class AccountQuotaCard extends StatelessWidget {
  final AccountQuotaReport? report;
  final bool isLoading;
  final String? error;
  final bool isConnected;
  final VoidCallback onRefresh;

  const AccountQuotaCard({
    super.key,
    required this.report,
    required this.isLoading,
    required this.error,
    required this.isConnected,
    required this.onRefresh,
  });

  String _localizeWindow(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('five hour') || lower.contains('5 hour')) {
      return '5 小时剩余';
    }
    if (lower.contains('weekly')) {
      return '本周剩余';
    }
    return raw;
  }

  String _formatReset(DateTime? resetAt) {
    if (resetAt == null) return '满额未计时';
    final local = resetAt.toLocal();
    final mm = local.month.toString().padLeft(2, '0');
    final dd = local.day.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final mi = local.minute.toString().padLeft(2, '0');
    return '重置 $mm-$dd $hh:$mi';
  }

  Color _barColor(ThemeData theme, double pct) {
    if (pct <= 20) return theme.colorScheme.error;
    if (pct <= 50) return const Color(0xFFD97706);
    return const Color(0xFF16A34A);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
                  Icons.speed_rounded,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '官方账号剩余额度',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: (!isConnected || isLoading) ? null : onRefresh,
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                  ),
                  icon: isLoading
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded, size: 15),
                  label: Text(report == null ? '查询额度' : '刷新'),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              report?.fetchedAt != null
                  ? '仅手动按需查询 · ${formatRelativeSyncTime(report!.fetchedAt)}${report!.cached ? '（冷却缓存）' : ''}'
                  : '仅手动点击时按需执行官方 CLI /usage（30 秒冷却，0 私有接口）',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (error != null && error!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                error!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ] else if (report != null && report!.items.isNotEmpty) ...[
              const SizedBox(height: 12),
              for (var i = 0; i < report!.items.length; i++) ...[
                if (i > 0) const SizedBox(height: 10),
                _QuotaRow(
                  item: report!.items[i],
                  windowLabel: _localizeWindow(report!.items[i].window),
                  resetLabel: _formatReset(report!.items[i].resetAt),
                  barColor: _barColor(theme, report!.items[i].remainingPct),
                ),
              ],
            ] else if (report != null && report!.rawText.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                report!.rawText,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _QuotaRow extends StatelessWidget {
  final AccountQuotaItem item;
  final String windowLabel;
  final String resetLabel;
  final Color barColor;

  const _QuotaRow({
    required this.item,
    required this.windowLabel,
    required this.resetLabel,
    required this.barColor,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pct = item.remainingPct.clamp(0.0, 100.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${item.pool} · $windowLabel',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${pct.toStringAsFixed(0)}%',
              style: theme.textTheme.labelMedium?.copyWith(
                color: barColor,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: pct / 100.0,
            minHeight: 6,
            color: barColor,
            backgroundColor: theme.colorScheme.surfaceContainerHighest,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          resetLabel,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            fontSize: 11,
          ),
        ),
      ],
    );
  }
}

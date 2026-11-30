/// 最近会话秒切底部面板：展示最近访问的最多 5 个会话及运行、待审批、草稿与当前状态，支持单手快速切换。
library;

import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';

/// 弹出最近会话秒切底部面板（最多展示 5 条最近会话，点击立即切换）。
Future<void> showRecentSessionsSheet({
  required BuildContext context,
  required List<SessionSummary> recentSessions,
  required String? activeSessionId,
  required Set<String> runningSessionIds,
  required Set<String> waitingApprovalSessionIds,
  required Set<String> draftSessionIds,
  required String Function(SessionSummary) titleBuilder,
  required ValueChanged<String> onSelectSession,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) {
      final maxHeight = (MediaQuery.of(ctx).size.height * 0.68).clamp(
        240.0,
        460.0,
      );
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: RecentSessionsSheet(
          recentSessions: recentSessions,
          activeSessionId: activeSessionId,
          runningSessionIds: runningSessionIds,
          waitingApprovalSessionIds: waitingApprovalSessionIds,
          draftSessionIds: draftSessionIds,
          titleBuilder: titleBuilder,
          onSelectSession: (sessionId) {
            Navigator.of(ctx).pop();
            onSelectSession(sessionId);
          },
        ),
      );
    },
  );
}

/// 最近会话秒切主体列表组件，支持当前标记、运行中绿点、待审批琥珀点与 `[草稿]` 橙色角标。
class RecentSessionsSheet extends StatelessWidget {
  final List<SessionSummary> recentSessions;
  final String? activeSessionId;
  final Set<String> runningSessionIds;
  final Set<String> waitingApprovalSessionIds;
  final Set<String> draftSessionIds;
  final String Function(SessionSummary) titleBuilder;
  final ValueChanged<String> onSelectSession;

  const RecentSessionsSheet({
    super.key,
    required this.recentSessions,
    required this.activeSessionId,
    required this.runningSessionIds,
    required this.waitingApprovalSessionIds,
    required this.draftSessionIds,
    required this.titleBuilder,
    required this.onSelectSession,
  });

  String _formatTime(DateTime dt) {
    if (dt.millisecondsSinceEpoch <= 0) return '';
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$m-$d $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = recentSessions.take(5).toList();

    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
            child: Row(
              children: [
                Icon(
                  Icons.bolt_rounded,
                  size: 19,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '最近会话速切',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  '最多 5 个',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
              child: Text(
                '暂无最近访问会话',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                itemCount: items.length,
                separatorBuilder: (context, index) => const SizedBox(height: 6),
                itemBuilder: (ctx, index) {
                  final session = items[index];
                  final isCurrent = session.sessionId == activeSessionId;
                  final isRunning = runningSessionIds.contains(session.sessionId);
                  final isWaiting =
                      waitingApprovalSessionIds.contains(session.sessionId);
                  final hasDraft = draftSessionIds.contains(session.sessionId);
                  final rawTitle = titleBuilder(session).trim();
                  final title = rawTitle.isEmpty ? session.title : rawTitle;
                  final timeText = _formatTime(session.updatedAt);

                  return Material(
                    color: isCurrent
                        ? theme.colorScheme.primaryContainer.withValues(
                            alpha: 0.5,
                          )
                        : theme.colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => onSelectSession(session.sessionId),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      if (isRunning) ...[
                                        Tooltip(
                                          message: '运行中',
                                          child: Container(
                                            width: 8,
                                            height: 8,
                                            decoration: const BoxDecoration(
                                              color: Color(0xFF22C55E),
                                              shape: BoxShape.circle,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                      ],
                                      if (isWaiting) ...[
                                        Tooltip(
                                          message: '待审批',
                                          child: Container(
                                            width: 8,
                                            height: 8,
                                            decoration: const BoxDecoration(
                                              color: Color(0xFFF59E0B),
                                              shape: BoxShape.circle,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                      ],
                                      Expanded(
                                        child: Text(
                                          title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                            fontWeight: isCurrent
                                                ? FontWeight.w600
                                                : FontWeight.w500,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Row(
                                    children: [
                                      if (hasDraft) ...[
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 5,
                                            vertical: 1,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFF97316)
                                                .withValues(alpha: 0.16),
                                            borderRadius:
                                                BorderRadius.circular(5),
                                          ),
                                          child: Text(
                                            '[草稿]',
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                              color: const Color(0xFFEA580C),
                                              fontWeight: FontWeight.w700,
                                              fontSize: 10,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                      ],
                                      Expanded(
                                        child: Text(
                                          timeText.isEmpty
                                              ? session.cwd
                                              : '${session.cwd} · $timeText',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                            color: theme
                                                .colorScheme.onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            if (isCurrent) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.primary,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '当前',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: theme.colorScheme.onPrimary,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 10.5,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

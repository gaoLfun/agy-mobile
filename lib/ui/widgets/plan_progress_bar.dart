import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';

/// 实时任务清单进度条（来自 ACP `plan` 通知）：默认紧凑折叠，点击展开全量步骤。
class PlanProgressBar extends StatefulWidget {
  final List<PlanStepItem> steps;

  const PlanProgressBar({super.key, required this.steps});

  @override
  State<PlanProgressBar> createState() => _PlanProgressBarState();
}

class _PlanProgressBarState extends State<PlanProgressBar> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    if (widget.steps.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final total = widget.steps.length;
    final doneCount = widget.steps.where((s) => s.isCompleted).length;
    PlanStepItem? activeStep;
    for (final s in widget.steps) {
      if (s.isInProgress) {
        activeStep = s;
        break;
      }
    }
    final summaryText = activeStep != null
        ? activeStep.content
        : (doneCount == total ? '全部步骤已完成' : '待继续执行');

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.65),
          width: 0.8,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Icon(
                    doneCount == total
                        ? Icons.task_alt_rounded
                        : Icons.checklist_rounded,
                    size: 16,
                    color: doneCount == total
                        ? const Color(0xFF16A34A)
                        : theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '任务清单 $doneCount/$total',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      summaryText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            Divider(
              height: 1,
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 180),
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                itemCount: widget.steps.length,
                separatorBuilder: (_, _) => const SizedBox(height: 5),
                itemBuilder: (_, i) {
                  final step = widget.steps[i];
                  final IconData icon;
                  final Color color;
                  if (step.isCompleted) {
                    icon = Icons.check_circle_rounded;
                    color = const Color(0xFF16A34A);
                  } else if (step.isInProgress) {
                    icon = Icons.play_circle_fill_rounded;
                    color = theme.colorScheme.primary;
                  } else if (step.isFailed) {
                    icon = Icons.cancel_rounded;
                    color = theme.colorScheme.error;
                  } else if (step.isSkipped) {
                    icon = Icons.remove_circle_outline_rounded;
                    color = theme.colorScheme.outline;
                  } else {
                    icon = Icons.radio_button_unchecked_rounded;
                    color = theme.colorScheme.onSurfaceVariant;
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(icon, size: 15, color: color),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          step.content,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: step.isInProgress
                                ? FontWeight.w600
                                : FontWeight.normal,
                            decoration: step.isSkipped
                                ? TextDecoration.lineThrough
                                : null,
                            color: step.isCompleted || step.isSkipped
                                ? theme.colorScheme.onSurfaceVariant
                                : theme.colorScheme.onSurface,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}

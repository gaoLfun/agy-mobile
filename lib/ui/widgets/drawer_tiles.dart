import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';

class DrawerTierBadge extends StatelessWidget {
  final String tierName;

  const DrawerTierBadge({super.key, required this.tierName});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.25),
          width: 0.5,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.workspace_premium_rounded,
            size: 12,
            color: theme.colorScheme.onPrimaryContainer,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              tierName,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onPrimaryContainer,
                fontWeight: FontWeight.w600,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class DrawerSectionLabel extends StatelessWidget {
  final IconData icon;
  final String label;

  const DrawerSectionLabel({
    super.key,
    required this.icon,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
      child: Row(
        children: [
          Icon(icon, size: 13, color: theme.colorScheme.primary),
          const SizedBox(width: 5),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class ProjectGroupHeader extends StatelessWidget {
  final String projectName;
  final int count;
  final bool collapsed;
  final bool canCreate;
  final bool hasRunning;
  final bool hasWaitingApproval;
  final VoidCallback onToggle;
  final VoidCallback onCreateInProject;

  const ProjectGroupHeader({
    super.key,
    required this.projectName,
    required this.count,
    required this.collapsed,
    required this.canCreate,
    this.hasRunning = false,
    this.hasWaitingApproval = false,
    required this.onToggle,
    required this.onCreateInProject,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onToggle,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 6, 4),
        child: Row(
          children: [
            Icon(
              collapsed
                  ? Icons.chevron_right_rounded
                  : Icons.expand_more_rounded,
              size: 18,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.folder_outlined,
              size: 15,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                projectName,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (hasWaitingApproval || hasRunning) ...[
              const SizedBox(width: 4),
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: hasWaitingApproval
                      ? const Color(0xFFF59E0B)
                      : const Color(0xFF2563EB),
                  shape: BoxShape.circle,
                ),
              ),
            ],
            const SizedBox(width: 4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '$count',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            IconButton(
              tooltip: '在此项目新建会话',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.add_rounded, size: 18),
              onPressed: canCreate ? onCreateInProject : null,
            ),
          ],
        ),
      ),
    );
  }
}

class DrawerSessionTile extends StatelessWidget {
  final SessionSummary item;
  final String subtitle;
  final bool selected;
  final bool pinned;
  final SessionRunStatus runStatus;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback onTogglePin;

  const DrawerSessionTile({
    super.key,
    required this.item,
    required this.subtitle,
    required this.selected,
    required this.pinned,
    this.runStatus = SessionRunStatus.idle,
    required this.onTap,
    this.onLongPress,
    required this.onTogglePin,
  });

  Widget? _buildSubtitleRow(ThemeData theme) {
    final badge = _SessionStatusBadge(status: runStatus);
    final hasBadge = runStatus != SessionRunStatus.idle;
    if (!hasBadge && subtitle.isEmpty) return null;
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        children: [
          if (hasBadge) ...[
            badge,
            if (subtitle.isNotEmpty) const SizedBox(width: 6),
          ],
          if (subtitle.isNotEmpty)
            Expanded(
              child: Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: ListTile(
        dense: true,
        contentPadding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
        selected: selected,
        selectedTileColor: theme.colorScheme.primaryContainer.withValues(
          alpha: 0.55,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
        title: Text(
          item.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
          ),
        ),
        subtitle: _buildSubtitleRow(theme),
        trailing: IconButton(
          tooltip: pinned ? '取消置顶' : '置顶会话',
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          padding: EdgeInsets.zero,
          icon: Icon(
            pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
            size: 16,
            color: pinned
                ? theme.colorScheme.primary
                : theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
          ),
          onPressed: onTogglePin,
        ),
        onTap: onTap,
        onLongPress: onLongPress,
      ),
    );
  }
}

class _SessionStatusBadge extends StatelessWidget {
  final SessionRunStatus status;

  const _SessionStatusBadge({required this.status});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    switch (status) {
      case SessionRunStatus.running:
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(
            color: const Color(0xFF2563EB).withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: const BoxDecoration(
                  color: Color(0xFF2563EB),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 4),
              Text(
                '进行中',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: const Color(0xFF2563EB),
                  fontWeight: FontWeight.w600,
                  fontSize: 10.5,
                ),
              ),
            ],
          ),
        );
      case SessionRunStatus.waitingApproval:
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(
            color: const Color(0xFFF59E0B).withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.priority_high_rounded,
                size: 11,
                color: Color(0xFFD97706),
              ),
              const SizedBox(width: 2),
              Text(
                '待审批',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: const Color(0xFFD97706),
                  fontWeight: FontWeight.w600,
                  fontSize: 10.5,
                ),
              ),
            ],
          ),
        );
      case SessionRunStatus.completed:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.check_circle_outline_rounded,
              size: 12,
              color: Color(0xFF16A34A),
            ),
            const SizedBox(width: 3),
            Text(
              '已完成',
              style: theme.textTheme.labelSmall?.copyWith(
                color: const Color(0xFF16A34A),
                fontSize: 10.5,
              ),
            ),
          ],
        );
      case SessionRunStatus.interrupted:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.error_outline_rounded,
              size: 12,
              color: Color(0xFFDC2626),
            ),
            const SizedBox(width: 3),
            Text(
              '已中断',
              style: theme.textTheme.labelSmall?.copyWith(
                color: const Color(0xFFDC2626),
                fontSize: 10.5,
              ),
            ),
          ],
        );
      case SessionRunStatus.idle:
        return const SizedBox.shrink();
    }
  }
}

class DrawerStatusDot extends StatelessWidget {
  final ConnectionPhase phase;

  const DrawerStatusDot({super.key, required this.phase});

  @override
  Widget build(BuildContext context) {
    final Color c;
    switch (phase) {
      case ConnectionPhase.connected:
        c = const Color(0xFF22C55E);
      case ConnectionPhase.connecting:
      case ConnectionPhase.reconnecting:
        c = const Color(0xFFF59E0B);
      case ConnectionPhase.error:
        c = const Color(0xFFEF4444);
      case ConnectionPhase.disconnected:
        c = const Color(0xFF9CA3AF);
    }
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(color: c, shape: BoxShape.circle),
    );
  }
}

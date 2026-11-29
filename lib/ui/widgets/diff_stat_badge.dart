import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// 彩色增删行数徽章（`+N` / `-M`），供审批卡片、变更文件胶囊与 Diff 审查弹窗复用。
class DiffStatBadge extends StatelessWidget {
  /// 新增行数。
  final int added;

  /// 删除行数。
  final int removed;

  /// 紧凑模式（用于胶囊、列表次行等窄空间场景）。
  final bool compact;

  /// 当增删行数均为 0 时是否仍显示 `+0 -0` 占位。
  final bool showZero;

  const DiffStatBadge({
    super.key,
    required this.added,
    required this.removed,
    this.compact = false,
    this.showZero = false,
  });

  @override
  Widget build(BuildContext context) {
    final safeAdded = added < 0 ? 0 : added;
    final safeRemoved = removed < 0 ? 0 : removed;
    if (!showZero && safeAdded == 0 && safeRemoved == 0) {
      return const SizedBox.shrink();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final addBg = isDark ? const Color(0xFF14532D) : const Color(0xFFDCFCE7);
    final addFg = isDark ? const Color(0xFF86EFAC) : const Color(0xFF15803D);
    final delBg = isDark ? const Color(0xFF7F1D1D) : const Color(0xFFFEE2E2);
    final delFg = isDark ? const Color(0xFFFCA5A5) : const Color(0xFFB91C1C);

    final showAdd = safeAdded > 0 || (showZero && safeRemoved == 0);
    final showDel = safeRemoved > 0 || (showZero && safeAdded == 0);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showAdd)
          _StatChip(
            label: '+$safeAdded',
            bg: addBg,
            fg: addFg,
            compact: compact,
          ),
        if (showAdd && showDel) SizedBox(width: compact ? 3 : 4),
        if (showDel)
          _StatChip(
            label: '-$safeRemoved',
            bg: delBg,
            fg: delFg,
            compact: compact,
          ),
      ],
    );
  }
}

class _StatChip extends StatelessWidget {
  final String label;
  final Color bg;
  final Color fg;
  final bool compact;

  const _StatChip({
    required this.label,
    required this.bg,
    required this.fg,
    required this.compact,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 5 : 6,
        vertical: compact ? 1 : 2,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(compact ? 5 : 6),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: fg,
              fontFamily: AgyTheme.monoFont,
              fontFamilyFallback: AgyTheme.fontFallback,
              fontSize: compact ? 10 : 11,
              fontWeight: FontWeight.w700,
              height: 1.2,
            ),
      ),
    );
  }
}

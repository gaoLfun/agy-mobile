/// 文件变更 Diff 审查底部弹窗：汇总总增删行数，并按文件渲染可交互的 Hunk Diff 卡片。
library;

import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../../core/acp_parsers.dart';
import 'diff_hunk_card.dart';
import 'diff_stat_badge.dart';

/// 弹出文件变更 Diff 审查底部弹窗。
void showDiffViewerSheet({
  required BuildContext context,
  required List<FileDiffItem> diffs,
  String title = '变更文件审查',
  ValueChanged<String>? onMentionFile,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => DiffViewerSheet(
      diffs: diffs,
      title: title,
      onMentionFile: onMentionFile,
    ),
  );
}

/// 按文件分卡展示红底删除 (`-`) 与绿底新增 (`+`) 的原生 Diff 审查视图。
class DiffViewerSheet extends StatelessWidget {
  final List<FileDiffItem> diffs;
  final String title;
  final ValueChanged<String>? onMentionFile;

  const DiffViewerSheet({
    super.key,
    required this.diffs,
    this.title = '变更文件审查',
    this.onMentionFile,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final totalStat = aggregateDiffStat(diffs);
    final sheetHeight = (MediaQuery.sizeOf(context).height * 0.78).clamp(
      340.0,
      680.0,
    );

    return SizedBox(
      height: sheetHeight,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 12, 8),
            child: Row(
              children: [
                Icon(
                  Icons.difference_outlined,
                  size: 20,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          '$title (${diffs.length})',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (!totalStat.isEmpty) ...[
                        const SizedBox(width: 8),
                        DiffStatBadge(
                          added: totalStat.added,
                          removed: totalStat.removed,
                        ),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  icon: const Icon(Icons.close_rounded, size: 20),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: diffs.isEmpty
                ? Center(
                    child: Text(
                      '暂无文件变更内容',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(14),
                    itemCount: diffs.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (_, i) => FileDiffCard(
                      diff: diffs[i],
                      onMentionFile: onMentionFile,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

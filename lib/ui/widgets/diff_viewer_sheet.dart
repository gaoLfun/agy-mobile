import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../theme.dart';

/// 弹出文件变更 Diff 审查底部弹窗。
void showDiffViewerSheet({
  required BuildContext context,
  required List<FileDiffItem> diffs,
  String title = '变更文件审查',
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => DiffViewerSheet(diffs: diffs, title: title),
  );
}

/// 按文件分卡展示红底删除 (`-`) 与绿底新增 (`+`) 的原生 Diff 审查视图。
class DiffViewerSheet extends StatelessWidget {
  final List<FileDiffItem> diffs;
  final String title;

  const DiffViewerSheet({
    super.key,
    required this.diffs,
    this.title = '变更文件审查',
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
                  child: Text(
                    '$title (${diffs.length})',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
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
                    itemBuilder: (_, i) => _FileDiffCard(diff: diffs[i]),
                  ),
          ),
        ],
      ),
    );
  }
}

enum _DiffLineKind { context, added, removed, folded }

class _DiffLine {
  final _DiffLineKind kind;
  final String text;

  const _DiffLine(this.kind, this.text);
}

class _FileDiffCard extends StatelessWidget {
  final FileDiffItem diff;

  const _FileDiffCard({required this.diff});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final lines = _computeDiffLines(diff.oldText, diff.newText);
    var additions = 0;
    var deletions = 0;
    for (final line in lines) {
      if (line.kind == _DiffLineKind.added) additions++;
      if (line.kind == _DiffLineKind.removed) deletions++;
    }

    final borderColor = theme.colorScheme.outlineVariant.withValues(alpha: 0.6);
    final headerBg = isDark ? const Color(0xFF1D222B) : const Color(0xFFF3F4F6);

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF11141B) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      clipBehavior: Clip.hardEdge,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: headerBg,
              border: Border(bottom: BorderSide(color: borderColor, width: 0.6)),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.description_outlined,
                  size: 16,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: diff.path.trim().isEmpty
                        ? null
                        : () {
                            Clipboard.setData(
                              ClipboardData(text: diff.path.trim()),
                            );
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('已复制路径：${diff.path.trim()}'),
                                duration: const Duration(seconds: 1),
                              ),
                            );
                          },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(
                        diff.path.isEmpty ? '未命名文件' : diff.path,
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontFamily: AgyTheme.monoFont,
                          fontFamilyFallback: AgyTheme.fontFallback,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (additions > 0)
                  _CountBadge(
                    label: '+$additions',
                    bg: isDark
                        ? const Color(0xFF14532D)
                        : const Color(0xFFDCFCE7),
                    fg: isDark
                        ? const Color(0xFF86EFAC)
                        : const Color(0xFF15803D),
                  ),
                if (additions > 0 && deletions > 0) const SizedBox(width: 4),
                if (deletions > 0)
                  _CountBadge(
                    label: '-$deletions',
                    bg: isDark
                        ? const Color(0xFF7F1D1D)
                        : const Color(0xFFFEE2E2),
                    fg: isDark
                        ? const Color(0xFFFCA5A5)
                        : const Color(0xFFB91C1C),
                  ),
              ],
            ),
          ),
          if (lines.isEmpty)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                '文件内容无变化',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: IntrinsicWidth(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final line in lines)
                      _DiffLineRow(line: line, isDark: isDark),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CountBadge extends StatelessWidget {
  final String label;
  final Color bg;
  final Color fg;

  const _CountBadge({required this.label, required this.bg, required this.fg});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: fg,
              fontFamily: AgyTheme.monoFont,
              fontFamilyFallback: AgyTheme.fontFallback,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}

class _DiffLineRow extends StatelessWidget {
  final _DiffLine line;
  final bool isDark;

  const _DiffLineRow({required this.line, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final Color? bg;
    final Color fg;
    final String prefix;
    switch (line.kind) {
      case _DiffLineKind.added:
        bg = isDark ? const Color(0xFF143523) : const Color(0xFFDCFCE7);
        fg = isDark ? const Color(0xFF86EFAC) : const Color(0xFF166534);
        prefix = '+ ';
      case _DiffLineKind.removed:
        bg = isDark ? const Color(0xFF3E1920) : const Color(0xFFFEE2E2);
        fg = isDark ? const Color(0xFFFCA5A5) : const Color(0xFF991B1B);
        prefix = '- ';
      case _DiffLineKind.context:
        bg = null;
        fg = theme.colorScheme.onSurfaceVariant;
        prefix = '  ';
      case _DiffLineKind.folded:
        bg = theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45);
        fg = theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.85);
        prefix = '⋯ ';
    }

    return Container(
      color: bg,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: Text(
        '$prefix${line.text}',
        style: TextStyle(
          fontFamily: AgyTheme.monoFont,
          fontFamilyFallback: AgyTheme.fontFallback,
          fontSize: 12,
          height: 1.45,
          color: fg,
        ),
      ),
    );
  }
}

List<_DiffLine> _computeDiffLines(String? oldText, String? newText) {
  final oldLines = oldText == null || oldText.isEmpty
      ? const <String>[]
      : oldText.split('\n');
  final newLines = newText == null || newText.isEmpty
      ? const <String>[]
      : newText.split('\n');

  if (oldLines.isEmpty) {
    return [for (final l in newLines) _DiffLine(_DiffLineKind.added, l)];
  }
  if (newLines.isEmpty) {
    return [for (final l in oldLines) _DiffLine(_DiffLineKind.removed, l)];
  }

  // 先做 O(N) 公共前后缀裁剪，让超大文件的局部修改也能精准跑 LCS，不再整篇全红全绿
  var prefix = 0;
  final minLen = math.min(oldLines.length, newLines.length);
  while (prefix < minLen && oldLines[prefix] == newLines[prefix]) {
    prefix++;
  }
  var suffix = 0;
  while (suffix < (minLen - prefix) &&
      oldLines[oldLines.length - 1 - suffix] ==
          newLines[newLines.length - 1 - suffix]) {
    suffix++;
  }

  final midOld = oldLines.sublist(prefix, oldLines.length - suffix);
  final midNew = newLines.sublist(prefix, newLines.length - suffix);
  final raw = <_DiffLine>[
    for (var k = 0; k < prefix; k++) _DiffLine(_DiffLineKind.context, oldLines[k]),
  ];

  if (midOld.isEmpty) {
    for (final l in midNew) {
      raw.add(_DiffLine(_DiffLineKind.added, l));
    }
  } else if (midNew.isEmpty) {
    for (final l in midOld) {
      raw.add(_DiffLine(_DiffLineKind.removed, l));
    }
  } else if (midOld.length * midNew.length > 40000) {
    for (final l in midOld) {
      raw.add(_DiffLine(_DiffLineKind.removed, l));
    }
    for (final l in midNew) {
      raw.add(_DiffLine(_DiffLineKind.added, l));
    }
  } else {
    final m = midOld.length;
    final n = midNew.length;
    final dp = List.generate(m + 1, (_) => List<int>.filled(n + 1, 0));
    for (var i = m - 1; i >= 0; i--) {
      for (var j = n - 1; j >= 0; j--) {
        if (midOld[i] == midNew[j]) {
          dp[i][j] = dp[i + 1][j + 1] + 1;
        } else {
          dp[i][j] = math.max(dp[i + 1][j], dp[i][j + 1]);
        }
      }
    }

    var i = 0;
    var j = 0;
    while (i < m && j < n) {
      if (midOld[i] == midNew[j]) {
        raw.add(_DiffLine(_DiffLineKind.context, midOld[i]));
        i++;
        j++;
      } else if (dp[i + 1][j] >= dp[i][j + 1]) {
        raw.add(_DiffLine(_DiffLineKind.removed, midOld[i]));
        i++;
      } else {
        raw.add(_DiffLine(_DiffLineKind.added, midNew[j]));
        j++;
      }
    }
    while (i < m) {
      raw.add(_DiffLine(_DiffLineKind.removed, midOld[i++]));
    }
    while (j < n) {
      raw.add(_DiffLine(_DiffLineKind.added, midNew[j++]));
    }
  }

  for (var k = oldLines.length - suffix; k < oldLines.length; k++) {
    raw.add(_DiffLine(_DiffLineKind.context, oldLines[k]));
  }
  return _collapseContextRuns(raw);
}

/// 超过 8 行连续未变更上下文时折叠中间行，只保留改动前后各 3 行，方便手机端快速审阅。
List<_DiffLine> _collapseContextRuns(List<_DiffLine> lines) {
  if (lines.length <= 24) return lines;
  const keep = 3;
  final out = <_DiffLine>[];
  var i = 0;
  while (i < lines.length) {
    if (lines[i].kind != _DiffLineKind.context) {
      out.add(lines[i++]);
      continue;
    }
    var j = i;
    while (j < lines.length && lines[j].kind == _DiffLineKind.context) {
      j++;
    }
    final runLen = j - i;
    final atStart = i == 0;
    final atEnd = j == lines.length;
    if (runLen <= (atStart || atEnd ? keep + 2 : keep * 2 + 2)) {
      out.addAll(lines.sublist(i, j));
    } else if (atStart) {
      out.add(_DiffLine(_DiffLineKind.folded, '省略上方 ${runLen - keep} 行未变更代码'));
      out.addAll(lines.sublist(j - keep, j));
    } else if (atEnd) {
      out.addAll(lines.sublist(i, i + keep));
      out.add(_DiffLine(_DiffLineKind.folded, '省略下方 ${runLen - keep} 行未变更代码'));
    } else {
      out.addAll(lines.sublist(i, i + keep));
      out.add(_DiffLine(
        _DiffLineKind.folded,
        '省略中间 ${runLen - keep * 2} 行未变更代码',
      ));
      out.addAll(lines.sublist(j - keep, j));
    }
    i = j;
  }
  return out;
}

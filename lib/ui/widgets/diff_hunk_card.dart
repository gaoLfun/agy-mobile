/// 单个文件 Diff 卡片与 Hunk 折行计算组件：支持双列行号、原地展开折叠上下文与单块 @path:Lstart-Lend 引用。
library;

import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../theme.dart';
import 'diff_stat_badge.dart';

/// Diff 行类型。
enum DiffLineKind { context, added, removed, folded }

/// 单行 Diff 展示模型，保留旧/新文件行号及折叠区隐藏的原始上下文行。
class DiffLine {
  final DiffLineKind kind;
  final String text;
  final int? oldLine;
  final int? newLine;
  final List<DiffLine> hiddenLines;
  final int foldId;

  const DiffLine({
    required this.kind,
    required this.text,
    this.oldLine,
    this.newLine,
    this.hiddenLines = const [],
    this.foldId = -1,
  });
}

/// 连续可见 Diff Hunk 分段，用于按改动块生成精准行号范围引用。
class DiffHunkSegment {
  final List<DiffLine> lines;
  final int startLine;
  final int endLine;
  final bool hasChanges;

  const DiffHunkSegment({
    required this.lines,
    required this.startLine,
    required this.endLine,
    required this.hasChanges,
  });
}

/// 计算并折叠连续未变更上下文行（同时保留完整隐藏行以便原地展开）。
List<DiffLine> computeDiffLinesWithNumbers(String? oldText, String? newText) {
  final oldLines =
      oldText == null || oldText.isEmpty ? const <String>[] : oldText.split('\n');
  final newLines =
      newText == null || newText.isEmpty ? const <String>[] : newText.split('\n');

  if (oldLines.isEmpty) {
    return [
      for (var i = 0; i < newLines.length; i++)
        DiffLine(kind: DiffLineKind.added, text: newLines[i], newLine: i + 1),
    ];
  }
  if (newLines.isEmpty) {
    return [
      for (var i = 0; i < oldLines.length; i++)
        DiffLine(kind: DiffLineKind.removed, text: oldLines[i], oldLine: i + 1),
    ];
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
  var oldNum = 1;
  var newNum = 1;
  final raw = <DiffLine>[
    for (var k = 0; k < prefix; k++)
      DiffLine(
        kind: DiffLineKind.context,
        text: oldLines[k],
        oldLine: oldNum++,
        newLine: newNum++,
      ),
  ];

  if (midOld.isEmpty) {
    for (final l in midNew) {
      raw.add(DiffLine(kind: DiffLineKind.added, text: l, newLine: newNum++));
    }
  } else if (midNew.isEmpty) {
    for (final l in midOld) {
      raw.add(DiffLine(kind: DiffLineKind.removed, text: l, oldLine: oldNum++));
    }
  } else if (midOld.length * midNew.length > 40000) {
    for (final l in midOld) {
      raw.add(DiffLine(kind: DiffLineKind.removed, text: l, oldLine: oldNum++));
    }
    for (final l in midNew) {
      raw.add(DiffLine(kind: DiffLineKind.added, text: l, newLine: newNum++));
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
        raw.add(
          DiffLine(
            kind: DiffLineKind.context,
            text: midOld[i],
            oldLine: oldNum++,
            newLine: newNum++,
          ),
        );
        i++;
        j++;
      } else if (dp[i + 1][j] >= dp[i][j + 1]) {
        raw.add(
          DiffLine(
            kind: DiffLineKind.removed,
            text: midOld[i],
            oldLine: oldNum++,
          ),
        );
        i++;
      } else {
        raw.add(
          DiffLine(
            kind: DiffLineKind.added,
            text: midNew[j],
            newLine: newNum++,
          ),
        );
        j++;
      }
    }
    while (i < m) {
      raw.add(
        DiffLine(
          kind: DiffLineKind.removed,
          text: midOld[i++],
          oldLine: oldNum++,
        ),
      );
    }
    while (j < n) {
      raw.add(
        DiffLine(
          kind: DiffLineKind.added,
          text: midNew[j++],
          newLine: newNum++,
        ),
      );
    }
  }

  for (var k = oldLines.length - suffix; k < oldLines.length; k++) {
    raw.add(
      DiffLine(
        kind: DiffLineKind.context,
        text: oldLines[k],
        oldLine: oldNum++,
        newLine: newNum++,
      ),
    );
  }
  return _collapseContextRuns(raw);
}

/// 超过 8 行连续未变更上下文时折叠中间行，保留被折叠原行以便用户按需点击展开。
List<DiffLine> _collapseContextRuns(List<DiffLine> lines) {
  if (lines.length <= 24) return lines;
  const keep = 3;
  final out = <DiffLine>[];
  var nextFoldId = 0;
  var i = 0;
  while (i < lines.length) {
    if (lines[i].kind != DiffLineKind.context) {
      out.add(lines[i++]);
      continue;
    }
    var j = i;
    while (j < lines.length && lines[j].kind == DiffLineKind.context) {
      j++;
    }
    final runLen = j - i;
    final atStart = i == 0;
    final atEnd = j == lines.length;
    if (runLen <= (atStart || atEnd ? keep + 2 : keep * 2 + 2)) {
      out.addAll(lines.sublist(i, j));
    } else if (atStart) {
      final hidden = lines.sublist(i, j - keep);
      out.add(
        DiffLine(
          kind: DiffLineKind.folded,
          text: '省略上方 ${hidden.length} 行 · 展开隐藏的 ${hidden.length} 行上下文',
          hiddenLines: hidden,
          foldId: nextFoldId++,
        ),
      );
      out.addAll(lines.sublist(j - keep, j));
    } else if (atEnd) {
      out.addAll(lines.sublist(i, i + keep));
      final hidden = lines.sublist(i + keep, j);
      out.add(
        DiffLine(
          kind: DiffLineKind.folded,
          text: '省略下方 ${hidden.length} 行 · 展开隐藏的 ${hidden.length} 行上下文',
          hiddenLines: hidden,
          foldId: nextFoldId++,
        ),
      );
    } else {
      out.addAll(lines.sublist(i, i + keep));
      final hidden = lines.sublist(i + keep, j - keep);
      out.add(
        DiffLine(
          kind: DiffLineKind.folded,
          text: '省略中间 ${hidden.length} 行 · 展开隐藏的 ${hidden.length} 行上下文',
          hiddenLines: hidden,
          foldId: nextFoldId++,
        ),
      );
      out.addAll(lines.sublist(j - keep, j));
    }
    i = j;
  }
  return out;
}

/// 将可见行切分为可独立引用的 Hunk 分段，未展开的折叠行作为分段边界。
List<Object> buildDiffDisplayItems(List<DiffLine> visibleLines) {
  final items = <Object>[];
  final buf = <DiffLine>[];

  void flushBuf() {
    if (buf.isEmpty) return;
    final lines = List<DiffLine>.unmodifiable(buf);
    buf.clear();
    final addedNums = <int>[
      for (final l in lines)
        if (l.kind == DiffLineKind.added && l.newLine != null) l.newLine!,
    ];
    final removedNums = <int>[
      for (final l in lines)
        if (l.kind == DiffLineKind.removed && l.oldLine != null) l.oldLine!,
    ];
    final fallbackNums = <int>[
      for (final l in lines)
        if (l.newLine != null)
          l.newLine!
        else if (l.oldLine != null)
          l.oldLine!,
    ];
    final rangeNums = addedNums.isNotEmpty
        ? addedNums
        : (removedNums.isNotEmpty ? removedNums : fallbackNums);
    final start = rangeNums.isEmpty ? 1 : rangeNums.reduce(math.min);
    final end = rangeNums.isEmpty ? 1 : rangeNums.reduce(math.max);
    items.add(
      DiffHunkSegment(
        lines: lines,
        startLine: start,
        endLine: end,
        hasChanges: addedNums.isNotEmpty || removedNums.isNotEmpty,
      ),
    );
  }

  for (final line in visibleLines) {
    if (line.kind == DiffLineKind.folded) {
      flushBuf();
      items.add(line);
    } else {
      buf.add(line);
    }
  }
  flushBuf();
  return items;
}

/// 单个文件的 Diff 卡片：支持复制路径、折叠上下文原地展开、紧凑双列行号与 Hunk 精准引用。
class FileDiffCard extends StatefulWidget {
  final FileDiffItem diff;
  final ValueChanged<String>? onMentionFile;

  const FileDiffCard({
    super.key,
    required this.diff,
    this.onMentionFile,
  });

  @override
  State<FileDiffCard> createState() => _FileDiffCardState();
}

class _FileDiffCardState extends State<FileDiffCard> {
  late List<DiffLine> _collapsedLines;
  final Set<int> _expandedFoldIds = <int>{};

  @override
  void initState() {
    super.initState();
    _collapsedLines = computeDiffLinesWithNumbers(
      widget.diff.oldText,
      widget.diff.newText,
    );
  }

  @override
  void didUpdateWidget(covariant FileDiffCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.diff.oldText != widget.diff.oldText ||
        oldWidget.diff.newText != widget.diff.newText) {
      _expandedFoldIds.clear();
      _collapsedLines = computeDiffLinesWithNumbers(
        widget.diff.oldText,
        widget.diff.newText,
      );
    }
  }

  List<DiffLine> _visibleLines() {
    if (_expandedFoldIds.isEmpty) return _collapsedLines;
    final out = <DiffLine>[];
    for (final line in _collapsedLines) {
      if (line.kind == DiffLineKind.folded &&
          _expandedFoldIds.contains(line.foldId)) {
        out.addAll(line.hiddenLines);
      } else {
        out.add(line);
      }
    }
    return out;
  }

  void _mentionRange(int startLine, int endLine) {
    final path = widget.diff.path.trim();
    if (path.isEmpty || widget.onMentionFile == null) return;
    final ref = '@$path:L$startLine-L$endLine';
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
    }
    widget.onMentionFile!(ref);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final visible = _visibleLines();
    var additions = 0;
    var deletions = 0;
    var maxLine = 1;
    for (final line in visible) {
      if (line.kind == DiffLineKind.added) additions++;
      if (line.kind == DiffLineKind.removed) deletions++;
      if (line.oldLine != null && line.oldLine! > maxLine) {
        maxLine = line.oldLine!;
      }
      if (line.newLine != null && line.newLine! > maxLine) {
        maxLine = line.newLine!;
      }
    }
    final digits = maxLine >= 1000 ? 4 : (maxLine >= 100 ? 3 : 2);
    final numColWidth = digits * 7.0 + 4.0;
    final displayItems = buildDiffDisplayItems(visible);
    final canMention =
        widget.onMentionFile != null && widget.diff.path.trim().isNotEmpty;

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
                    onTap: widget.diff.path.trim().isEmpty
                        ? null
                        : () {
                            Clipboard.setData(
                              ClipboardData(text: widget.diff.path.trim()),
                            );
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('已复制路径：${widget.diff.path.trim()}'),
                                duration: const Duration(seconds: 1),
                              ),
                            );
                          },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(
                        widget.diff.path.isEmpty ? '未命名文件' : widget.diff.path,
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
                DiffStatBadge(
                  added: additions,
                  removed: deletions,
                  compact: true,
                ),
              ],
            ),
          ),
          if (visible.isEmpty)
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
                    for (final item in displayItems)
                      if (item is DiffLine)
                        _FoldedContextBar(
                          line: item,
                          onExpand: () => setState(
                            () => _expandedFoldIds.add(item.foldId),
                          ),
                        )
                      else if (item is DiffHunkSegment) ...[
                        if (canMention && item.hasChanges)
                          _HunkMentionBar(
                            startLine: item.startLine,
                            endLine: item.endLine,
                            isDark: isDark,
                            onMention: () =>
                                _mentionRange(item.startLine, item.endLine),
                          ),
                        for (final line in item.lines)
                          _DiffLineRow(
                            line: line,
                            isDark: isDark,
                            numColWidth: numColWidth,
                          ),
                      ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _HunkMentionBar extends StatelessWidget {
  final int startLine;
  final int endLine;
  final bool isDark;
  final VoidCallback onMention;

  const _HunkMentionBar({
    required this.startLine,
    required this.endLine,
    required this.isDark,
    required this.onMention,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bg = isDark
        ? theme.colorScheme.primaryContainer.withValues(alpha: 0.18)
        : theme.colorScheme.primaryContainer.withValues(alpha: 0.35);
    return Container(
      color: bg,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '@@ L$startLine-L$endLine @@',
            style: TextStyle(
              fontFamily: AgyTheme.monoFont,
              fontFamilyFallback: AgyTheme.fontFallback,
              fontSize: 11,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 10),
          InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: onMention,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.alternate_email_rounded,
                    size: 13,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 3),
                  Text(
                    '引用改动',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FoldedContextBar extends StatelessWidget {
  final DiffLine line;
  final VoidCallback onExpand;

  const _FoldedContextBar({required this.line, required this.onExpand});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
      child: InkWell(
        onTap: onExpand,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.unfold_more_rounded,
                size: 14,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 6),
              Text(
                line.text,
                style: TextStyle(
                  fontFamily: AgyTheme.monoFont,
                  fontFamilyFallback: AgyTheme.fontFallback,
                  fontSize: 11.5,
                  height: 1.4,
                  color: theme.colorScheme.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DiffLineRow extends StatelessWidget {
  final DiffLine line;
  final bool isDark;
  final double numColWidth;

  const _DiffLineRow({
    required this.line,
    required this.isDark,
    required this.numColWidth,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final Color? bg;
    final Color fg;
    final String prefix;
    switch (line.kind) {
      case DiffLineKind.added:
        bg = isDark ? const Color(0xFF143523) : const Color(0xFFDCFCE7);
        fg = isDark ? const Color(0xFF86EFAC) : const Color(0xFF166534);
        prefix = '+ ';
      case DiffLineKind.removed:
        bg = isDark ? const Color(0xFF3E1920) : const Color(0xFFFEE2E2);
        fg = isDark ? const Color(0xFFFCA5A5) : const Color(0xFF991B1B);
        prefix = '- ';
      case DiffLineKind.context:
      case DiffLineKind.folded:
        bg = null;
        fg = theme.colorScheme.onSurfaceVariant;
        prefix = '  ';
    }
    final gutterColor = theme.colorScheme.onSurfaceVariant.withValues(
      alpha: 0.6,
    );
    final gutterStyle = TextStyle(
      fontFamily: AgyTheme.monoFont,
      fontFamilyFallback: AgyTheme.fontFallback,
      fontSize: 11,
      height: 1.45,
      color: gutterColor,
    );

    return Container(
      color: bg,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: numColWidth,
            child: Text(
              line.oldLine?.toString() ?? '',
              textAlign: TextAlign.right,
              style: gutterStyle,
            ),
          ),
          const SizedBox(width: 4),
          SizedBox(
            width: numColWidth,
            child: Text(
              line.newLine?.toString() ?? '',
              textAlign: TextAlign.right,
              style: gutterStyle,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '$prefix${line.text}',
            style: TextStyle(
              fontFamily: AgyTheme.monoFont,
              fontFamilyFallback: AgyTheme.fontFallback,
              fontSize: 12,
              height: 1.45,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

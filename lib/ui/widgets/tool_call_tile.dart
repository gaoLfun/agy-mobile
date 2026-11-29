import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../theme.dart';
import 'diff_stat_badge.dart';
import 'tool_call_sheet.dart';

/// 思考过程折叠卡片：流式思考中展示最近 2~3 行实时预览，思考完成后自动收起并展示耗时与字数。
class ThinkingAccordion extends StatefulWidget {
  final String thinking;
  final bool isStreaming;
  final int? durationMs;

  const ThinkingAccordion({
    super.key,
    required this.thinking,
    this.isStreaming = false,
    this.durationMs,
  });

  @override
  State<ThinkingAccordion> createState() => _ThinkingAccordionState();
}

class _ThinkingAccordionState extends State<ThinkingAccordion> {
  bool _expanded = false;

  @override
  void didUpdateWidget(covariant ThinkingAccordion oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 流式思考结束时自动折叠，保持对话时间线整洁。
    if (oldWidget.isStreaming && !widget.isStreaming && _expanded) {
      _expanded = false;
    }
  }

  String _formatCharCount(int len) {
    if (len >= 1000) {
      return '${(len / 1000).toStringAsFixed(1)}K 字';
    }
    return '$len 字';
  }

  String _formatDuration(int ms) {
    if (ms <= 0) return '0s';
    if (ms < 1000) {
      final tenths = (ms / 100).round().clamp(1, 9);
      return '0.${tenths}s';
    }
    final sec = (ms / 1000).round();
    if (sec < 60) return '${sec}s';
    final min = sec ~/ 60;
    final rem = sec % 60;
    return rem == 0 ? '${min}m' : '${min}m${rem}s';
  }

  String _tailPreview(String raw) {
    final lines = raw
        .split('\n')
        .map((e) => e.trimRight())
        .where((e) => e.trim().isNotEmpty)
        .toList();
    if (lines.isEmpty) return raw.trim();
    final start = lines.length > 3 ? lines.length - 3 : 0;
    return lines.sublist(start).join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final charLabel = _formatCharCount(widget.thinking.length);
    final String headerText;
    if (widget.isStreaming) {
      headerText = '正在思考… · $charLabel';
    } else if (widget.durationMs != null && widget.durationMs! > 0) {
      headerText = '已思考 ${_formatDuration(widget.durationMs!)} · $charLabel';
    } else {
      headerText = '思考过程（$charLabel）';
    }

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  if (widget.isStreaming)
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: theme.colorScheme.primary,
                      ),
                    )
                  else
                    Icon(
                      Icons.psychology_alt_outlined,
                      size: 16,
                      color: theme.colorScheme.primary,
                    ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      headerText,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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
          if (widget.isStreaming && !_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
              child: Text(
                _tailPreview(widget.thinking),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant.withValues(
                    alpha: 0.85,
                  ),
                  height: 1.4,
                  fontSize: 11.5,
                ),
              ),
            ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
              child: SelectableText(
                widget.thinking,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 单条工具调用卡片：点击卡片打开全屏详情抽屉 [ToolCallSheet]，右侧支持可选内联快速展开。
class ToolCallTile extends StatefulWidget {
  final ToolCallItem tool;
  final bool hapticEnabled;
  final VoidCallback? onOpenSheet;

  const ToolCallTile({
    super.key,
    required this.tool,
    this.hapticEnabled = false,
    this.onOpenSheet,
  });

  @override
  State<ToolCallTile> createState() => _ToolCallTileState();
}

class _ToolCallTileState extends State<ToolCallTile> {
  bool _expanded = false;

  String _structuredHeadline(ToolStructuredDetail s) {
    switch (s.type) {
      case ToolDetailType.shell:
        final firstLine = (s.command ?? '').split('\n').first.trim();
        return firstLine.isNotEmpty ? firstLine : widget.tool.title;
      case ToolDetailType.read:
        final path = s.filePath ?? '';
        final base = path.contains('/') ? path.split('/').last : path;
        final range = s.startLine != null
            ? (s.endLine != null
                ? ' L${s.startLine}-${s.endLine}'
                : ' L${s.startLine}+')
            : '';
        return base.isNotEmpty ? '读取 $base$range' : widget.tool.title;
      case ToolDetailType.write:
        final path = s.filePath ?? '';
        final base = path.contains('/') ? path.split('/').last : path;
        return base.isNotEmpty ? '写入 $base' : widget.tool.title;
      case ToolDetailType.search:
        final q = (s.query ?? '').trim();
        return q.isNotEmpty ? '搜索: $q' : widget.tool.title;
      case ToolDetailType.mcp:
        final srv = (s.mcpServer ?? 'mcp').trim();
        final tool = (s.mcpTool ?? '').trim();
        return tool.isNotEmpty ? '$srv · $tool' : widget.tool.title;
    }
  }

  String _structuredTag(ToolStructuredDetail s) {
    switch (s.type) {
      case ToolDetailType.shell:
        return s.exitCode != null ? 'exit ${s.exitCode}' : 'CMD';
      case ToolDetailType.read:
        return 'READ';
      case ToolDetailType.write:
        return 'WRITE';
      case ToolDetailType.search:
        return 'WEB';
      case ToolDetailType.mcp:
        return 'MCP';
    }
  }

  String _effectiveDetailText() {
    final s = widget.tool.structured;
    if (s == null) return (widget.tool.detail ?? '').trim();
    final buf = <String>[];
    if (s.type == ToolDetailType.shell &&
        (s.command ?? '').trim().isNotEmpty) {
      buf.add('\$ ${s.command!.trim()}');
    } else if ((s.type == ToolDetailType.read ||
            s.type == ToolDetailType.write) &&
        (s.filePath ?? '').trim().isNotEmpty) {
      final range = s.startLine != null
          ? ':${s.startLine}${s.endLine != null ? '-${s.endLine}' : ''}'
          : '';
      buf.add('${s.filePath!.trim()}$range');
    } else if (s.type == ToolDetailType.search &&
        (s.query ?? '').trim().isNotEmpty) {
      buf.add('Query: ${s.query!.trim()}');
    }
    final out = (s.output ?? widget.tool.detail ?? '').trim();
    if (out.isNotEmpty) buf.add(out);
    return buf.join('\n\n');
  }

  void _openFullSheet() {
    if (widget.hapticEnabled) {
      HapticFeedback.selectionClick();
    }
    if (widget.onOpenSheet != null) {
      widget.onOpenSheet!();
      return;
    }
    showToolCallSheet(
      context: context,
      tool: widget.tool,
      hapticEnabled: widget.hapticEnabled,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = widget.tool.status.toLowerCase();
    final structured = widget.tool.structured;
    final Color badgeColor;
    final IconData icon;
    if (status == 'completed' || status == 'done') {
      badgeColor = const Color(0xFF16A34A);
      icon = Icons.check_circle_outline_rounded;
    } else if (status == 'failed' || status == 'error') {
      badgeColor = theme.colorScheme.error;
      icon = Icons.error_outline_rounded;
    } else {
      badgeColor = theme.colorScheme.primary;
      icon = Icons.build_circle_outlined;
    }

    final detailText = _effectiveDetailText();
    final hasDetail = detailText.isNotEmpty;
    final headline = structured != null
        ? _structuredHeadline(structured)
        : widget.tool.title;
    final tagText = structured != null ? _structuredTag(structured) : null;
    final isErrorExit = structured?.type == ToolDetailType.shell &&
        structured?.exitCode != null &&
        structured!.exitCode != 0;
    final isOkExit =
        structured?.type == ToolDetailType.shell && structured?.exitCode == 0;
    final tagColor = isErrorExit
        ? theme.colorScheme.error
        : (isOkExit ? const Color(0xFF16A34A) : theme.colorScheme.primary);

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: _openFullSheet,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Icon(icon, size: 16, color: badgeColor),
                  const SizedBox(width: 8),
                  if (tagText != null) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: tagColor.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        tagText,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: tagColor,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: Text(
                      headline,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontFamily: structured?.type == ToolDetailType.shell
                            ? AgyTheme.monoFont
                            : null,
                        fontFamilyFallback:
                            structured?.type == ToolDetailType.shell
                                ? AgyTheme.fontFallback
                                : null,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (hasDetail)
                    InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () => setState(() => _expanded = !_expanded),
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: Icon(
                          _expanded ? Icons.expand_less : Icons.expand_more,
                          size: 16,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  else
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 16,
                      color: theme.colorScheme.onSurfaceVariant.withValues(
                        alpha: 0.7,
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_expanded && hasDetail)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 6, 10),
              child: Stack(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 30, top: 2),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: 24,
                        maxHeight: 280,
                      ),
                      child: SingleChildScrollView(
                        child: SizedBox(
                          width: double.infinity,
                          child: SelectableText(
                            detailText,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontFamily: AgyTheme.monoFont,
                              fontFamilyFallback: AgyTheme.fontFallback,
                              fontSize: 12,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 0,
                    right: 0,
                    child: Tooltip(
                      message: '复制工具详情',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () {
                          if (widget.hapticEnabled) {
                            HapticFeedback.selectionClick();
                          }
                          Clipboard.setData(
                            ClipboardData(text: detailText),
                          );
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('已复制工具详情'),
                              duration: Duration(seconds: 1),
                            ),
                          );
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: Icon(
                            Icons.copy_rounded,
                            size: 14,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 连续工具调用智能分组条：进行中工具置顶实时可见，达到阈值数量的已完成工具自动折叠汇总。
class ToolCallGroupTile extends StatefulWidget {
  final List<ToolCallItem> tools;
  final bool hapticEnabled;
  final int collapseThreshold;
  final bool initiallyExpanded;

  const ToolCallGroupTile({
    super.key,
    required this.tools,
    this.hapticEnabled = false,
    this.collapseThreshold = 2,
    this.initiallyExpanded = false,
  });

  @override
  State<ToolCallGroupTile> createState() => _ToolCallGroupTileState();
}

class _ToolCallGroupTileState extends State<ToolCallGroupTile> {
  late bool _expanded = widget.initiallyExpanded;

  bool _isFinished(ToolCallItem t) {
    final s = t.status.toLowerCase();
    return s == 'completed' || s == 'done' || s == 'failed' || s == 'error';
  }

  bool _isFailed(ToolCallItem t) {
    final s = t.status.toLowerCase();
    return s == 'failed' || s == 'error';
  }

  String _summarizeCategories(List<ToolCallItem> items) {
    var shell = 0;
    var read = 0;
    var write = 0;
    var search = 0;
    var mcp = 0;
    var other = 0;

    for (final t in items) {
      final type = t.structured?.type;
      final kind = t.kind.toLowerCase();
      if (type == ToolDetailType.shell || kind == 'execute') {
        shell++;
      } else if (type == ToolDetailType.read || kind == 'read') {
        read++;
      } else if (type == ToolDetailType.write ||
          kind == 'edit' ||
          kind == 'write' ||
          t.fileDiffs.isNotEmpty) {
        write++;
      } else if (type == ToolDetailType.search || kind == 'search') {
        search++;
      } else if (type == ToolDetailType.mcp) {
        mcp++;
      } else {
        other++;
      }
    }

    final parts = <String>[
      if (shell > 0) '$shell 命令',
      if (read > 0) '$read 读文件',
      if (write > 0) '$write 改文件',
      if (search > 0) '$search 搜索',
      if (mcp > 0) '$mcp MCP',
      if (other > 0) '$other 工具',
    ];
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final activeTools = <ToolCallItem>[];
    final finishedTools = <ToolCallItem>[];
    for (final tool in widget.tools) {
      if (_isFinished(tool)) {
        finishedTools.add(tool);
      } else {
        activeTools.add(tool);
      }
    }

    final shouldFoldFinished = finishedTools.length >= widget.collapseThreshold;
    final theme = Theme.of(context);
    final hasFailure = finishedTools.any(_isFailed);
    final summaryColor =
        hasFailure ? theme.colorScheme.error : const Color(0xFF16A34A);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final tool in activeTools) ...[
          ToolCallTile(tool: tool, hapticEnabled: widget.hapticEnabled),
          const SizedBox(height: 6),
        ],
        if (!shouldFoldFinished)
          for (var i = 0; i < finishedTools.length; i++) ...[
            ToolCallTile(
              tool: finishedTools[i],
              hapticEnabled: widget.hapticEnabled,
            ),
            if (i < finishedTools.length - 1) const SizedBox(height: 6),
          ]
        else ...[
          Container(
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.55),
              ),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Icon(
                      hasFailure
                          ? Icons.warning_amber_rounded
                          : Icons.done_all_rounded,
                      size: 16,
                      color: summaryColor,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '已执行 ${finishedTools.length} 项操作 · ${_summarizeCategories(finishedTools)}',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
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
          ),
          if (_expanded) ...[
            const SizedBox(height: 6),
            for (var i = 0; i < finishedTools.length; i++) ...[
              ToolCallTile(
                tool: finishedTools[i],
                hapticEnabled: widget.hapticEnabled,
              ),
              if (i < finishedTools.length - 1) const SizedBox(height: 6),
            ],
          ],
        ],
      ],
    );
  }
}

/// 变更文件汇总胶囊（支持可选 `+N / -M` 增删行徽章）。
class ChangedFilesPill extends StatelessWidget {
  final int count;
  final VoidCallback onTap;
  final int? addedLines;
  final int? removedLines;

  const ChangedFilesPill({
    super.key,
    required this.count,
    required this.onTap,
    this.addedLines,
    this.removedLines,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final showStat = addedLines != null || removedLines != null;
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: theme.colorScheme.primaryContainer.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: theme.colorScheme.primary.withValues(alpha: 0.35),
            width: 0.7,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.difference_outlined,
              size: 15,
              color: theme.colorScheme.onPrimaryContainer,
            ),
            const SizedBox(width: 5),
            Text(
              '变更文件 ($count)',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onPrimaryContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (showStat) ...[
              const SizedBox(width: 6),
              DiffStatBadge(
                added: addedLines ?? 0,
                removed: removedLines ?? 0,
                compact: true,
              ),
            ],
            const SizedBox(width: 2),
            Icon(
              Icons.chevron_right_rounded,
              size: 16,
              color: theme.colorScheme.onPrimaryContainer,
            ),
          ],
        ),
      ),
    );
  }
}

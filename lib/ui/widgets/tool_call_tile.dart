import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../theme.dart';

class ThinkingAccordion extends StatefulWidget {
  final String thinking;

  const ThinkingAccordion({super.key, required this.thinking});

  @override
  State<ThinkingAccordion> createState() => _ThinkingAccordionState();
}

class _ThinkingAccordionState extends State<ThinkingAccordion> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
                  Icon(
                    Icons.psychology_alt_outlined,
                    size: 16,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '思考过程（${widget.thinking.length} 字）',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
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

class ToolCallTile extends StatefulWidget {
  final ToolCallItem tool;
  final bool hapticEnabled;

  const ToolCallTile({
    super.key,
    required this.tool,
    this.hapticEnabled = false,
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
            ? (s.endLine != null ? ' L${s.startLine}-${s.endLine}' : ' L${s.startLine}+')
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
    if (s.type == ToolDetailType.shell && (s.command ?? '').trim().isNotEmpty) {
      buf.add('\$ ${s.command!.trim()}');
    } else if ((s.type == ToolDetailType.read || s.type == ToolDetailType.write) &&
        (s.filePath ?? '').trim().isNotEmpty) {
      final range = s.startLine != null
          ? ':${s.startLine}${s.endLine != null ? '-${s.endLine}' : ''}'
          : '';
      buf.add('${s.filePath!.trim()}$range');
    } else if (s.type == ToolDetailType.search && (s.query ?? '').trim().isNotEmpty) {
      buf.add('Query: ${s.query!.trim()}');
    }
    final out = (s.output ?? widget.tool.detail ?? '').trim();
    if (out.isNotEmpty) buf.add(out);
    return buf.join('\n\n');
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
    final isErrorExit =
        structured?.type == ToolDetailType.shell &&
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
            onTap: hasDetail ? () => setState(() => _expanded = !_expanded) : null,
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
                    Icon(
                      _expanded ? Icons.expand_less : Icons.expand_more,
                      size: 16,
                      color: theme.colorScheme.onSurfaceVariant,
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

class ChangedFilesPill extends StatelessWidget {
  final int count;
  final VoidCallback onTap;

  const ChangedFilesPill({
    super.key,
    required this.count,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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

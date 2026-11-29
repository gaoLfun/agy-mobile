import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../../core/acp_parsers.dart';
import '../theme.dart';
import 'code_block_builder.dart';
import 'diff_stat_badge.dart';
import 'diff_viewer_sheet.dart';

/// 弹出工具调用完整详情底部抽屉（支持半屏/全屏切换、关键词过滤与一键复制）。
Future<void> showToolCallSheet({
  required BuildContext context,
  required ToolCallItem tool,
  bool hapticEnabled = false,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => ToolCallSheet(
      tool: tool,
      hapticEnabled: hapticEnabled,
    ),
  );
}

/// 工具调用完整详情弹窗主体（命令行、文件读写路径与行号段、MCP 入出参及完整不截断输出）。
class ToolCallSheet extends StatefulWidget {
  final ToolCallItem tool;
  final bool hapticEnabled;

  const ToolCallSheet({
    super.key,
    required this.tool,
    this.hapticEnabled = false,
  });

  @override
  State<ToolCallSheet> createState() => _ToolCallSheetState();
}

class _ToolCallSheetState extends State<ToolCallSheet> {
  final TextEditingController _filterCtrl = TextEditingController();
  bool _isFullscreen = false;
  String _keyword = '';

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  String _rawOutputText() {
    final s = widget.tool.structured;
    final full = (s?.fullOutput ?? '').trim();
    if (full.isNotEmpty) return full;
    final rawOut = (s?.rawOutputJson ?? '').trim();
    if ((s?.output ?? '').trim().isEmpty && rawOut.isNotEmpty) {
      return _prettyJsonOrRaw(rawOut);
    }
    return (s?.output ?? widget.tool.detail ?? '').trim();
  }

  String _prettyJsonOrRaw(String raw) {
    try {
      final decoded = jsonDecode(raw);
      return const JsonEncoder.withIndent('  ').convert(decoded);
    } catch (_) {
      return raw;
    }
  }

  String _statusLabel(String raw) {
    switch (raw.toLowerCase()) {
      case 'completed':
      case 'done':
        return '已完成';
      case 'failed':
      case 'error':
        return '执行失败';
      case 'pending':
        return '等待中';
      default:
        return '执行中';
    }
  }

  String _typeTag(ToolStructuredDetail? s) {
    if (s == null) {
      return widget.tool.kind.trim().isNotEmpty
          ? widget.tool.kind.trim().toUpperCase()
          : 'TOOL';
    }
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

  Color _statusColor(ThemeData theme) {
    final status = widget.tool.status.toLowerCase();
    if (status == 'completed' || status == 'done') {
      return const Color(0xFF16A34A);
    }
    if (status == 'failed' || status == 'error') {
      return theme.colorScheme.error;
    }
    return theme.colorScheme.primary;
  }

  void _copyText(String text, String toast) {
    if (widget.hapticEnabled) {
      HapticFeedback.selectionClick();
    }
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(toast),
        duration: const Duration(seconds: 1),
      ),
    );
  }

  List<String> _filteredLines(String raw) {
    final lines = raw.split('\n');
    final q = _keyword.trim().toLowerCase();
    if (q.isEmpty) return lines;
    return [
      for (final line in lines)
        if (line.toLowerCase().contains(q)) line,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final screenH = MediaQuery.sizeOf(context).height;
    final sheetHeight = (screenH * (_isFullscreen ? 0.94 : 0.74)).clamp(
      340.0,
      screenH * 0.96,
    );

    final s = widget.tool.structured;
    final statusColor = _statusColor(theme);
    final tag = _typeTag(s);
    final rawOutput = _rawOutputText();
    final totalLines = rawOutput.isEmpty ? 0 : rawOutput.split('\n').length;
    final visibleLines = rawOutput.isEmpty ? const <String>[] : _filteredLines(rawOutput);
    final filteredText = visibleLines.join('\n');

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      height: sheetHeight,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    tag,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: statusColor,
                      fontWeight: FontWeight.w700,
                      fontSize: 10.5,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.tool.title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        _statusLabel(widget.tool.status),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: statusColor,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: _isFullscreen ? '还原半屏' : '全屏查看',
                  icon: Icon(
                    _isFullscreen
                        ? Icons.close_fullscreen_rounded
                        : Icons.open_in_full_rounded,
                    size: 18,
                  ),
                  onPressed: () =>
                      setState(() => _isFullscreen = !_isFullscreen),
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
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 20),
              children: [
                if (s != null) ...[
                  _buildStructuredHeader(context, theme, isDark, s),
                  const SizedBox(height: 12),
                ],
                if (widget.tool.fileDiffs.isNotEmpty) ...[
                  _buildDiffsCard(context, theme),
                  const SizedBox(height: 12),
                ],
                if (rawOutput.isNotEmpty) ...[
                  _buildOutputHeader(
                    theme,
                    totalLines: totalLines,
                    matchedLines: visibleLines.length,
                    copySource: _keyword.trim().isEmpty ? rawOutput : filteredText,
                  ),
                  const SizedBox(height: 8),
                  if (totalLines > 3 || rawOutput.length > 160) ...[
                    TextField(
                      controller: _filterCtrl,
                      onChanged: (v) => setState(() => _keyword = v),
                      style: theme.textTheme.bodySmall,
                      decoration: InputDecoration(
                        hintText: '过滤输出关键词（不区分大小写）',
                        prefixIcon: const Icon(Icons.search_rounded, size: 18),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        suffixIcon: _keyword.isEmpty
                            ? null
                            : IconButton(
                                tooltip: '清空过滤',
                                icon: const Icon(Icons.close_rounded, size: 16),
                                onPressed: () {
                                  _filterCtrl.clear();
                                  setState(() => _keyword = '');
                                },
                              ),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF0D0F14)
                          : const Color(0xFFF3F4F6),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: theme.colorScheme.outlineVariant
                            .withValues(alpha: 0.55),
                      ),
                    ),
                    child: visibleLines.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Center(
                              child: Text(
                                '未匹配到包含 “${_keyword.trim()}” 的输出行',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          )
                        : SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: SelectableText(
                              filteredText,
                              style: TextStyle(
                                fontFamily: AgyTheme.monoFont,
                                fontFamilyFallback: AgyTheme.fontFallback,
                                fontSize: 12,
                                height: 1.45,
                                color: theme.colorScheme.onSurface,
                              ),
                            ),
                          ),
                  ),
                ] else if (s == null && widget.tool.fileDiffs.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Center(
                      child: Text(
                        '暂无更多详细输出',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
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

  Widget _buildStructuredHeader(
    BuildContext context,
    ThemeData theme,
    bool isDark,
    ToolStructuredDetail s,
  ) {
    switch (s.type) {
      case ToolDetailType.shell:
        final cmd = (s.command ?? '').trim();
        return _SectionBox(
          title: '执行命令',
          trailing: cmd.isEmpty
              ? null
              : _MiniActionChip(
                  icon: Icons.copy_rounded,
                  label: '复制命令',
                  onTap: () => _copyText(cmd, '已复制命令'),
                ),
          child: cmd.isEmpty
              ? Text('无命令行参数', style: theme.textTheme.bodySmall)
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SelectableText.rich(
                    buildHighlightedCodeSpan(
                      cmd,
                      language: 'bash',
                      theme: theme,
                      baseStyle: TextStyle(
                        fontFamily: AgyTheme.monoFont,
                        fontFamilyFallback: AgyTheme.fontFallback,
                        fontSize: 12.5,
                        height: 1.45,
                      ),
                    ),
                  ),
                ),
        );

      case ToolDetailType.read:
      case ToolDetailType.write:
        final path = (s.filePath ?? '').trim();
        final rangeText = s.startLine != null
            ? (s.endLine != null
                ? '第 ${s.startLine} - ${s.endLine} 行'
                : '第 ${s.startLine}+ 行')
            : null;
        return _SectionBox(
          title: s.type == ToolDetailType.read ? '读取文件' : '写入文件',
          trailing: path.isEmpty
              ? null
              : _MiniActionChip(
                  icon: Icons.copy_rounded,
                  label: '复制路径',
                  onTap: () => _copyText(path, '已复制文件路径'),
                ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(
                path.isEmpty ? '未提供文件路径' : path,
                style: TextStyle(
                  fontFamily: AgyTheme.monoFont,
                  fontFamilyFallback: AgyTheme.fontFallback,
                  fontSize: 12.5,
                  color: theme.colorScheme.onSurface,
                ),
              ),
              if (rangeText != null) ...[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    rangeText,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ],
          ),
        );

      case ToolDetailType.search:
        final q = (s.query ?? '').trim();
        return _SectionBox(
          title: '搜索关键词',
          trailing: q.isEmpty
              ? null
              : _MiniActionChip(
                  icon: Icons.copy_rounded,
                  label: '复制',
                  onTap: () => _copyText(q, '已复制搜索词'),
                ),
          child: SelectableText(
            q.isEmpty ? '无搜索关键词' : q,
            style: theme.textTheme.bodyMedium,
          ),
        );

      case ToolDetailType.mcp:
        final server = (s.mcpServer ?? 'mcp').trim();
        final tool = (s.mcpTool ?? '').trim();
        final rawIn = (s.rawInputJson ?? '').trim();
        final prettyIn = rawIn.isEmpty ? '' : _prettyJsonOrRaw(rawIn);
        return _SectionBox(
          title: 'MCP 服务调用',
          trailing: prettyIn.isEmpty
              ? null
              : _MiniActionChip(
                  icon: Icons.copy_rounded,
                  label: '复制入参',
                  onTap: () => _copyText(prettyIn, '已复制 MCP 入参'),
                ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _InfoChip(label: 'Server: $server', theme: theme),
                  if (tool.isNotEmpty)
                    _InfoChip(label: 'Tool: $tool', theme: theme),
                ],
              ),
              if (prettyIn.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  '格式化入参',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SelectableText.rich(
                    buildHighlightedCodeSpan(
                      prettyIn,
                      language: 'json',
                      theme: theme,
                      baseStyle: TextStyle(
                        fontFamily: AgyTheme.monoFont,
                        fontFamilyFallback: AgyTheme.fontFallback,
                        fontSize: 12,
                        height: 1.4,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
    }
  }

  Widget _buildDiffsCard(BuildContext context, ThemeData theme) {
    final diffs = widget.tool.fileDiffs;
    final totalStat = aggregateDiffStat(diffs);
    return _SectionBox(
      title: '变更文件 (${diffs.length})',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!totalStat.isEmpty) ...[
            DiffStatBadge(
              added: totalStat.added,
              removed: totalStat.removed,
              compact: true,
            ),
            const SizedBox(width: 6),
          ],
          _MiniActionChip(
            icon: Icons.difference_outlined,
            label: '审查 Diff',
            onTap: () => showDiffViewerSheet(
              context: context,
              diffs: diffs,
              title: '工具变更文件',
            ),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final d in diffs) ...[
            Builder(
              builder: (_) {
                final stat = computeDiffStat(d.oldText, d.newText);
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          d.path.isEmpty ? '未命名文件' : d.path,
                          style: TextStyle(
                            fontFamily: AgyTheme.monoFont,
                            fontFamilyFallback: AgyTheme.fontFallback,
                            fontSize: 12,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (!stat.isEmpty) ...[
                        const SizedBox(width: 6),
                        DiffStatBadge(
                          added: stat.added,
                          removed: stat.removed,
                          compact: true,
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildOutputHeader(
    ThemeData theme, {
    required int totalLines,
    required int matchedLines,
    required String copySource,
  }) {
    final countLabel = _keyword.trim().isEmpty
        ? '$totalLines 行'
        : '匹配 $matchedLines / $totalLines 行';
    return Row(
      children: [
        Expanded(
          child: Text(
            '完整输出（$countLabel）',
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        _MiniActionChip(
          icon: Icons.copy_rounded,
          label: '复制输出',
          onTap: () => _copyText(copySource, '已复制工具输出'),
        ),
      ],
    );
  }
}

class _SectionBox extends StatelessWidget {
  final String title;
  final Widget? trailing;
  final Widget child;

  const _SectionBox({
    required this.title,
    this.trailing,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.55),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 6),
          child,
        ],
      ),
    );
  }
}

class _MiniActionChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _MiniActionChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13, color: theme.colorScheme.primary),
            const SizedBox(width: 4),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  final String label;
  final ThemeData theme;

  const _InfoChip({required this.label, required this.theme});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          fontFamily: AgyTheme.monoFont,
          fontFamilyFallback: AgyTheme.fontFallback,
          color: theme.colorScheme.onPrimaryContainer,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../../core/app_controller.dart';
import '../../core/native_share.dart';
import '../theme.dart';
import 'refresh_feedback.dart';

/// 去除裸链接末尾可能误粘连的中文/全角标点符号。
String sanitizeMarkdownHref(String raw) {
  var cleaned = raw.trim();
  const trailingPunct = '）。，；！？】》”’、';
  while (cleaned.isNotEmpty &&
      trailingPunct.contains(cleaned[cleaned.length - 1])) {
    cleaned = cleaned.substring(0, cleaned.length - 1);
  }
  return cleaned;
}

/// 解析 `file:///path/to/file#L10-L20` 为本地绝对路径与起止行号。
({String path, int? startLine, int? endLine}) parseFileLinkHref(String raw) {
  final stripped = raw.startsWith('file://')
      ? raw.substring('file://'.length)
      : raw;
  final hashIdx = stripped.indexOf('#');
  final pathPart = hashIdx >= 0 ? stripped.substring(0, hashIdx) : stripped;
  final frag = hashIdx >= 0 ? stripped.substring(hashIdx + 1) : '';
  final decodedPath = Uri.decodeFull(pathPart);
  int? startLine;
  int? endLine;
  final lineMatch = RegExp(r'^L?(\d+)(?:-L?(\d+))?$').firstMatch(frag.trim());
  if (lineMatch != null) {
    startLine = int.tryParse(lineMatch.group(1) ?? '');
    endLine = int.tryParse(lineMatch.group(2) ?? '');
  }
  return (path: decodedPath, startLine: startLine, endLine: endLine);
}

/// 点击助手消息中的 `file:///path#L10-L20` 文档链接：直连只读 `bridge/read_file` 预览并高亮目标行。
Future<void> showRemoteFileLinkPreviewSheet({
  required BuildContext context,
  required AppController controller,
  required String filePath,
  int? startLine,
  int? endLine,
}) async {
  final cleanPath = filePath.trim();
  if (cleanPath.isEmpty) return;

  if (!controller.isConnected) {
    await Clipboard.setData(ClipboardData(text: cleanPath));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('未连接服务器，已复制路径：$cleanPath'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
    return;
  }

  final slashIdx = cleanPath.lastIndexOf('/');
  final targetCwd = slashIdx > 0 ? cleanPath.substring(0, slashIdx) : '/';
  final fileName =
      slashIdx >= 0 ? cleanPath.substring(slashIdx + 1) : cleanPath;

  if (!context.mounted) return;
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => _RemoteFileLinkSheet(
      controller: controller,
      fullPath: cleanPath,
      cwd: targetCwd,
      fileName: fileName,
      startLine: startLine,
      endLine: endLine,
    ),
  );
}

class _RemoteFileLinkSheet extends StatefulWidget {
  final AppController controller;
  final String fullPath;
  final String cwd;
  final String fileName;
  final int? startLine;
  final int? endLine;

  const _RemoteFileLinkSheet({
    required this.controller,
    required this.fullPath,
    required this.cwd,
    required this.fileName,
    this.startLine,
    this.endLine,
  });

  @override
  State<_RemoteFileLinkSheet> createState() => _RemoteFileLinkSheetState();
}

class _RemoteFileLinkSheetState extends State<_RemoteFileLinkSheet> {
  final ScrollController _scrollCtrl = ScrollController();
  WorkspaceFilePreview? _preview;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final res = await widget.controller.readWorkspaceFile(
        widget.fileName,
        cwd: widget.cwd,
      );
      if (!mounted) return;
      setState(() {
        _preview = res;
        _loading = false;
      });
      final targetLine = widget.startLine;
      if (targetLine != null && targetLine > 3) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _scrollCtrl.hasClients) {
            final offset = ((targetLine - 3) * 20.0).clamp(
              0.0,
              _scrollCtrl.position.maxScrollExtent,
            );
            _scrollCtrl.jumpTo(offset);
          }
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sheetHeight = (MediaQuery.sizeOf(context).height * 0.80).clamp(
      360.0,
      700.0,
    );
    final lineLabel = widget.startLine != null
        ? (widget.endLine != null && widget.endLine != widget.startLine
            ? 'L${widget.startLine}-L${widget.endLine}'
            : 'L${widget.startLine}')
        : null;

    return SizedBox(
      height: sheetHeight,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
            child: Row(
              children: [
                Icon(
                  Icons.article_outlined,
                  size: 19,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              widget.fileName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (lineLabel != null) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primaryContainer,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                lineLabel,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.colorScheme.onPrimaryContainer,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      Text(
                        widget.fullPath,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '复制路径',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(
                    minWidth: 34,
                    minHeight: 34,
                  ),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.link_rounded, size: 19),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: widget.fullPath));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('已复制文件路径'),
                        duration: Duration(seconds: 1),
                      ),
                    );
                  },
                ),
                if (_preview != null) ...[
                  IconButton(
                    tooltip: '系统分享',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 34,
                      minHeight: 34,
                    ),
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.ios_share_rounded, size: 19),
                    onPressed: () async {
                      final shareBody = _preview!.content.isNotEmpty
                          ? _preview!.content
                          : widget.fullPath;
                      final ok = await NativeShareService.shareText(
                        shareBody,
                        subject: widget.fileName,
                      );
                      if (!context.mounted || ok) return;
                      await Clipboard.setData(ClipboardData(text: shareBody));
                      if (!context.mounted) return;
                      showRefreshToast(context, message: '已复制文件内容到剪贴板');
                    },
                  ),
                  IconButton(
                    tooltip: '复制内容',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 34,
                      minHeight: 34,
                    ),
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.copy_rounded, size: 19),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: _preview!.content));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('已复制文件内容'),
                          duration: Duration(seconds: 1),
                        ),
                      );
                    },
                  ),
                ],
                IconButton(
                  tooltip: '关闭',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(
                    minWidth: 34,
                    minHeight: 34,
                  ),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.close_rounded, size: 20),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.lock_outline_rounded,
                                size: 38,
                                color: theme.colorScheme.error,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                '无法直接预览该文档',
                                style: theme.textTheme.titleSmall,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _error!,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 12),
                              OutlinedButton.icon(
                                onPressed: () {
                                  Clipboard.setData(
                                    ClipboardData(text: widget.fullPath),
                                  );
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('已复制文件路径'),
                                      duration: Duration(seconds: 1),
                                    ),
                                  );
                                },
                                icon: const Icon(Icons.copy_rounded, size: 16),
                                label: const Text('复制路径'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : _buildLinesBody(theme, _preview!),
          ),
        ],
      ),
    );
  }

  Widget _buildLinesBody(ThemeData theme, WorkspaceFilePreview preview) {
    final lines = preview.content.split('\n');
    final hlStart = widget.startLine;
    final hlEnd = widget.endLine ?? widget.startLine;
    return SelectionArea(
      child: ListView.builder(
        controller: _scrollCtrl,
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: lines.length,
        itemBuilder: (_, idx) {
          final lineNo = idx + 1;
          final isHighlighted = hlStart != null &&
              hlEnd != null &&
              lineNo >= hlStart &&
              lineNo <= hlEnd;
          return Container(
            color: isHighlighted
                ? theme.colorScheme.primaryContainer.withValues(alpha: 0.45)
                : null,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 1.5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 38,
                  child: Text(
                    '$lineNo',
                    textAlign: TextAlign.right,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontFamily: AgyTheme.monoFont,
                      fontFamilyFallback: AgyTheme.fontFallback,
                      color: isHighlighted
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurfaceVariant
                              .withValues(alpha: 0.6),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    lines[idx],
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFamily: AgyTheme.monoFont,
                      fontFamilyFallback: AgyTheme.fontFallback,
                      fontSize: 12.5,
                      height: 1.45,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

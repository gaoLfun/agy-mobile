import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import 'chat_status_views.dart';
import 'code_block_builder.dart';
import 'diff_viewer_sheet.dart';
import 'tool_call_tile.dart';

/// 全屏双指缩放查看图片弹窗。
void showFullscreenImagePreview(
  BuildContext context,
  Uint8List bytes, {
  String? title,
}) {
  showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.9),
    builder: (ctx) => Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: SafeArea(
        child: Stack(
          children: [
            Center(
              child: InteractiveViewer(
                minScale: 0.8,
                maxScale: 5.0,
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
            ),
            Positioned(
              top: 8,
              left: 16,
              right: 56,
              child: (title != null && title.trim().isNotEmpty)
                  ? Text(
                      title.trim(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            Positioned(
              top: 4,
              right: 8,
              child: IconButton(
                tooltip: '关闭预览',
                icon: const Icon(Icons.close_rounded, color: Colors.white),
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 长按用户气泡弹出原生快捷操作弹窗：「编辑并重发」（完整带回图文与文件附件）与「复制原文」。
void showUserMessageActionsSheet({
  required BuildContext context,
  required ChatMessage message,
  required bool hapticEnabled,
  required void Function(
    String text,
    List<ChatImageAttachment> images,
    List<ChatFileAttachment> files,
  ) onEditAndResend,
}) {
  final hasText = message.text.trim().isNotEmpty;
  final hasImages = message.images.isNotEmpty;
  final hasFiles = message.files.isNotEmpty;
  if (!hasText && !hasImages && !hasFiles) return;
  if (hapticEnabled) {
    HapticFeedback.mediumImpact();
  }
  final attachParts = <String>[
    if (hasImages) '${message.images.length} 张原图',
    if (hasFiles) '${message.files.length} 个文件',
  ];
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: Text(hasText ? '编辑并重发' : '重新附加附件编辑'),
            subtitle: attachParts.isNotEmpty
                ? Text('将一并带回 ${attachParts.join('、')}附件')
                : null,
            onTap: () {
              if (hapticEnabled) {
                HapticFeedback.selectionClick();
              }
              Navigator.of(ctx).pop();
              onEditAndResend(
                message.text,
                List<ChatImageAttachment>.from(message.images),
                List<ChatFileAttachment>.from(message.files),
              );
            },
          ),
          if (hasText)
            ListTile(
              leading: const Icon(Icons.copy_rounded),
              title: const Text('复制原文'),
              onTap: () {
                if (hapticEnabled) {
                  HapticFeedback.selectionClick();
                }
                Clipboard.setData(ClipboardData(text: message.text));
                Navigator.of(ctx).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('已复制原文'),
                    duration: Duration(seconds: 1),
                  ),
                );
              },
            ),
        ],
      ),
    ),
  );
}

class MessageBubble extends StatelessWidget {
  final ChatMessage message;
  final bool isSearchMatch;
  final bool isActiveSearchMatch;
  final bool isBookmarked;
  final bool hapticEnabled;
  final bool showThinking;
  final bool showToolCalls;
  final VoidCallback? onToggleBookmark;
  final VoidCallback? onRetry;
  final VoidCallback? onLongPressUser;

  const MessageBubble({
    super.key,
    required this.message,
    this.isSearchMatch = false,
    this.isActiveSearchMatch = false,
    this.isBookmarked = false,
    this.hapticEnabled = false,
    this.showThinking = true,
    this.showToolCalls = true,
    this.onToggleBookmark,
    this.onRetry,
    this.onLongPressUser,
  });

  @override
  Widget build(BuildContext context) {
    final hasVisibleThinking = showThinking && message.thinking.trim().isNotEmpty;
    final hasVisibleTools = showToolCalls && message.toolCalls.isNotEmpty;
    if (!message.isStreaming &&
        message.text.trim().isEmpty &&
        !hasVisibleThinking &&
        !hasVisibleTools &&
        message.images.isEmpty &&
        message.files.isEmpty) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    if (message.role == ChatRole.system) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 16),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: theme.colorScheme.errorContainer.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              message.text,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onErrorContainer,
              ),
            ),
          ),
        ),
      );
    }

    if (message.role == ChatRole.user) {
      return _UserBubble(
        message: message,
        isSearchMatch: isSearchMatch,
        isActiveSearchMatch: isActiveSearchMatch,
        onLongPress: onLongPressUser,
      );
    }

    return _AssistantBubble(
      message: message,
      isSearchMatch: isSearchMatch,
      isActiveSearchMatch: isActiveSearchMatch,
      isBookmarked: isBookmarked,
      hapticEnabled: hapticEnabled,
      showThinking: showThinking,
      showToolCalls: showToolCalls,
      onToggleBookmark: onToggleBookmark,
      onRetry: onRetry,
    );
  }
}

class _UserBubble extends StatelessWidget {
  final ChatMessage message;
  final bool isSearchMatch;
  final bool isActiveSearchMatch;
  final VoidCallback? onLongPress;

  const _UserBubble({
    required this.message,
    required this.isSearchMatch,
    required this.isActiveSearchMatch,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final highlightBorder = isActiveSearchMatch
        ? Border.all(color: theme.colorScheme.tertiary, width: 2.2)
        : (isSearchMatch
            ? Border.all(
                color: theme.colorScheme.primary.withValues(alpha: 0.7),
                width: 1.5,
              )
            : null);
    return Padding(
      padding: const EdgeInsets.fromLTRB(48, 6, 14, 6),
      child: Align(
        alignment: Alignment.centerRight,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onLongPress: onLongPress,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: theme.colorScheme.primary,
              border: highlightBorder,
              boxShadow: [
                BoxShadow(
                  color: theme.colorScheme.primary.withValues(alpha: 0.16),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(18),
                topRight: Radius.circular(18),
                bottomLeft: Radius.circular(18),
                bottomRight: Radius.circular(5),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (message.images.isNotEmpty) ...[
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: message.images.map((img) {
                      final bytes = img.decodedBytes;
                      if (bytes == null) {
                        return Container(
                          width: 96,
                          height: 96,
                          decoration: BoxDecoration(
                            color: Colors.white12,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(
                            Icons.broken_image_outlined,
                            color: Colors.white70,
                          ),
                        );
                      }
                      return GestureDetector(
                        onTap: () => showFullscreenImagePreview(
                          context,
                          bytes,
                          title: img.name,
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.memory(
                            bytes,
                            width: 96,
                            height: 96,
                            fit: BoxFit.cover,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  if (message.text.isNotEmpty || message.files.isNotEmpty)
                    const SizedBox(height: 8),
                ],
                if (message.files.isNotEmpty) ...[
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: message.files.map((f) {
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.insert_drive_file_outlined,
                              size: 14,
                              color: theme.colorScheme.onPrimary,
                            ),
                            const SizedBox(width: 4),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 190),
                              child: Text(
                                '${f.name} · ${f.sizeLabel}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.colorScheme.onPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                  if (message.text.isNotEmpty) const SizedBox(height: 8),
                ],
                if (message.text.isNotEmpty)
                  Text(
                    message.text,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onPrimary,
                      height: 1.45,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AssistantBubble extends StatelessWidget {
  final ChatMessage message;
  final bool isSearchMatch;
  final bool isActiveSearchMatch;
  final bool isBookmarked;
  final bool hapticEnabled;
  final bool showThinking;
  final bool showToolCalls;
  final VoidCallback? onToggleBookmark;
  final VoidCallback? onRetry;

  const _AssistantBubble({
    required this.message,
    required this.isSearchMatch,
    required this.isActiveSearchMatch,
    this.isBookmarked = false,
    this.hapticEnabled = false,
    this.showThinking = true,
    this.showToolCalls = true,
    this.onToggleBookmark,
    this.onRetry,
  });

  String _streamingStatusText() {
    if (!showToolCalls && message.toolCalls.isNotEmpty) {
      return '正在执行工具 (${message.toolCalls.length})…';
    }
    if (!showThinking && message.thinking.trim().isNotEmpty) {
      return '正在思考…';
    }
    return '正在生成回复…';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF141821) : Colors.white;
    final fileDiffs = <FileDiffItem>[
      for (final tool in message.toolCalls) ...tool.fileDiffs,
    ];
    final borderColor = isActiveSearchMatch
        ? theme.colorScheme.primary
        : (isSearchMatch
            ? theme.colorScheme.primary.withValues(alpha: 0.55)
            : theme.colorScheme.outlineVariant.withValues(alpha: 0.65));
    final borderWidth = isActiveSearchMatch ? 2.0 : (isSearchMatch ? 1.5 : 0.7);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: borderColor, width: borderWidth),
          boxShadow: isDark
              ? null
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.03),
                    blurRadius: 10,
                    offset: const Offset(0, 2),
                  ),
                ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showThinking && message.thinking.trim().isNotEmpty) ...[
              ThinkingAccordion(thinking: message.thinking.trim()),
              const SizedBox(height: 8),
            ],
            if (showToolCalls && message.toolCalls.isNotEmpty) ...[
              for (final tool in message.toolCalls) ...[
                ToolCallTile(tool: tool, hapticEnabled: hapticEnabled),
                const SizedBox(height: 6),
              ],
              if (fileDiffs.isNotEmpty) ...[
                ChangedFilesPill(
                  count: fileDiffs.length,
                  onTap: () => showDiffViewerSheet(
                    context: context,
                    diffs: fileDiffs,
                  ),
                ),
                const SizedBox(height: 6),
              ],
              const SizedBox(height: 2),
            ],
            if (message.text.trim().isNotEmpty)
              MarkdownBody(
                data: message.text,
                selectable: true,
                onTapLink: (_, href, _) => handleMarkdownLinkTap(context, href),
                builders: {
                  'pre': CodeBlockElementBuilder(hapticEnabled: hapticEnabled),
                },
                styleSheet: buildChatMarkdownStyleSheet(theme),
              )
            else if (message.isStreaming)
              Row(
                children: [
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _streamingStatusText(),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            if (!message.isStreaming &&
                (message.text.trim().isNotEmpty || onRetry != null)) ...[
              const SizedBox(height: 10),
              Divider(
                height: 1,
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (onToggleBookmark != null &&
                        message.text.trim().isNotEmpty) ...[
                      Tooltip(
                        message: isBookmarked ? '取消收藏' : '收藏回复',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () {
                            if (hapticEnabled) {
                              HapticFeedback.selectionClick();
                            }
                            onToggleBookmark!();
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            child: Icon(
                              isBookmarked
                                  ? Icons.star_rounded
                                  : Icons.star_outline_rounded,
                              size: 16,
                              color: isBookmarked
                                  ? const Color(0xFFF59E0B)
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                    if (onRetry != null) ...[
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () {
                          if (hapticEnabled) {
                            HapticFeedback.lightImpact();
                          }
                          onRetry!();
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.refresh_rounded,
                                size: 14,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                '重试',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (message.text.trim().isNotEmpty)
                        const SizedBox(width: 4),
                    ],
                    if (message.text.trim().isNotEmpty)
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () {
                          if (hapticEnabled) {
                            HapticFeedback.selectionClick();
                          }
                          Clipboard.setData(ClipboardData(text: message.text));
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('已复制回复内容'),
                              duration: Duration(seconds: 1),
                            ),
                          );
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.copy_rounded,
                                size: 14,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                '复制',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

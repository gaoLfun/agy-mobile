import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../../core/acp_parsers.dart';
import 'chat_status_views.dart';
import 'code_block_builder.dart';
import 'diff_viewer_sheet.dart';
import 'media_preview_sheets.dart';
import 'tool_call_tile.dart';
import 'turn_metrics_bar.dart';

export 'media_preview_sheets.dart' show showFullscreenImagePreview;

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

/// 聊天消息气泡：支持时间线保序块渲染、压缩分割条、轮次指标页脚与引用追问。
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

  /// 引用当前助手回复进行追问的可选回调。
  final VoidCallback? onQuoteReply;

  /// 超长助手回复跳回本条消息顶部的可选回调。
  final VoidCallback? onScrollToTop;

  /// 点击 `file://` 本地文档链接时的只读预览回调。
  final Future<void> Function(String path, int? startLine, int? endLine)?
      onOpenFileLink;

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
    this.onQuoteReply,
    this.onScrollToTop,
    this.onOpenFileLink,
  });

  @override
  Widget build(BuildContext context) {
    final hasVisibleThinking = showThinking && message.thinking.trim().isNotEmpty;
    final hasVisibleTools = showToolCalls && message.toolCalls.isNotEmpty;
    final hasVisibleBlocks = message.blocks.any((b) {
      if (b.kind == MessageBlockKind.compaction) return true;
      if (b.kind == MessageBlockKind.thinking) {
        return showThinking && b.text.trim().isNotEmpty;
      }
      if (b.kind == MessageBlockKind.toolCall) {
        return showToolCalls && message.toolCalls.isNotEmpty;
      }
      return b.text.trim().isNotEmpty;
    });
    if (!message.isStreaming &&
        !message.isCompaction &&
        !hasVisibleBlocks &&
        message.text.trim().isEmpty &&
        !hasVisibleThinking &&
        !hasVisibleTools &&
        message.images.isEmpty &&
        message.files.isEmpty) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    if (message.role == ChatRole.system) {
      if (message.isCompaction) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
          child: CompactionDivider(
            label: message.text.trim().isEmpty ? '已压缩上下文' : message.text.trim(),
          ),
        );
      }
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
      onQuoteReply: onQuoteReply,
      onScrollToTop: onScrollToTop,
      onOpenFileLink: onOpenFileLink,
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
                      return GestureDetector(
                        onTap: () => showFileAttachmentPreviewSheet(context, f),
                        child: Container(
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
                                constraints:
                                    const BoxConstraints(maxWidth: 190),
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
  final VoidCallback? onQuoteReply;
  final VoidCallback? onScrollToTop;
  final Future<void> Function(String path, int? startLine, int? endLine)?
      onOpenFileLink;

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
    this.onQuoteReply,
    this.onScrollToTop,
    this.onOpenFileLink,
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

  List<Widget> _buildTimelineWidgets(BuildContext context, ThemeData theme) {
    final blocks = message.blocks;
    if (blocks.isEmpty) {
      return _buildLegacyContent(context, theme);
    }

    final toolById = <String, ToolCallItem>{
      for (final t in message.toolCalls) t.toolCallId: t,
    };
    final renderedToolIds = <String>{};
    final children = <Widget>[];

    var i = 0;
    while (i < blocks.length) {
      final block = blocks[i];
      if (block.kind == MessageBlockKind.toolCall) {
        final runTools = <ToolCallItem>[];
        while (i < blocks.length &&
            blocks[i].kind == MessageBlockKind.toolCall) {
          final tid = blocks[i].toolCallId ?? '';
          final tool = toolById[tid];
          if (tool != null && renderedToolIds.add(tid)) {
            runTools.add(tool);
          }
          i++;
        }
        if (showToolCalls && runTools.isNotEmpty) {
          children.add(
            ToolCallGroupTile(
              tools: runTools,
              hapticEnabled: hapticEnabled,
              collapseThreshold: 3,
            ),
          );
          children.add(const SizedBox(height: 8));
        }
        continue;
      }

      if (block.kind == MessageBlockKind.thinking) {
        if (showThinking && block.text.trim().isNotEmpty) {
          final isTailBlock = i == blocks.length - 1;
          children.add(
            ThinkingAccordion(
              thinking: block.text.trim(),
              isStreaming: message.isStreaming && isTailBlock,
              durationMs: message.thinkingDurationMs,
            ),
          );
          children.add(const SizedBox(height: 8));
        }
      } else if (block.kind == MessageBlockKind.compaction) {
        children.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: CompactionDivider(
              label: block.text.trim().isEmpty ? '已压缩上下文' : block.text.trim(),
            ),
          ),
        );
        children.add(const SizedBox(height: 6));
      } else if (block.kind == MessageBlockKind.text) {
        if (block.text.trim().isNotEmpty) {
          children.add(
            SelectionArea(
              child: MarkdownBody(
                data: block.text,
                selectable: false,
                onTapLink: (_, href, _) => handleMarkdownLinkTap(
                  context,
                  href,
                  onOpenFileLink: onOpenFileLink,
                ),
                imageBuilder: (uri, title, alt) =>
                    buildMarkdownImageWidget(context, uri, title, alt),
                builders: {
                  'pre': CodeBlockElementBuilder(hapticEnabled: hapticEnabled),
                },
                styleSheet: buildChatMarkdownStyleSheet(theme),
              ),
            ),
          );
          children.add(const SizedBox(height: 6));
        }
      }
      i++;
    }

    // 兜底：若存在未写入 blocks 的工具调用，补在尾部确保不丢失。
    if (showToolCalls) {
      final orphanTools = [
        for (final t in message.toolCalls)
          if (!renderedToolIds.contains(t.toolCallId)) t,
      ];
      if (orphanTools.isNotEmpty) {
        children.add(
          ToolCallGroupTile(
            tools: orphanTools,
            hapticEnabled: hapticEnabled,
            collapseThreshold: 3,
          ),
        );
        children.add(const SizedBox(height: 8));
      }
    }

    return children;
  }

  List<Widget> _buildLegacyContent(BuildContext context, ThemeData theme) {
    final children = <Widget>[];
    if (showThinking && message.thinking.trim().isNotEmpty) {
      final isThinkingActive = message.isStreaming &&
          message.text.trim().isEmpty &&
          message.toolCalls.isEmpty;
      children.add(
        ThinkingAccordion(
          thinking: message.thinking.trim(),
          isStreaming: isThinkingActive,
          durationMs: message.thinkingDurationMs,
        ),
      );
      children.add(const SizedBox(height: 8));
    }
    if (showToolCalls && message.toolCalls.isNotEmpty) {
      children.add(
        ToolCallGroupTile(
          tools: message.toolCalls,
          hapticEnabled: hapticEnabled,
          collapseThreshold: 3,
        ),
      );
      children.add(const SizedBox(height: 8));
    }
    if (message.text.trim().isNotEmpty) {
      children.add(
        SelectionArea(
          child: MarkdownBody(
            data: message.text,
            selectable: false,
            onTapLink: (_, href, _) => handleMarkdownLinkTap(
              context,
              href,
              onOpenFileLink: onOpenFileLink,
            ),
            imageBuilder: (uri, title, alt) =>
                buildMarkdownImageWidget(context, uri, title, alt),
            builders: {
              'pre': CodeBlockElementBuilder(hapticEnabled: hapticEnabled),
            },
            styleSheet: buildChatMarkdownStyleSheet(theme),
          ),
        ),
      );
    }
    return children;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF141821) : Colors.white;
    final fileDiffs = <FileDiffItem>[
      for (final tool in message.toolCalls) ...tool.fileDiffs,
    ];
    final diffStat = aggregateDiffStat(fileDiffs);
    final borderColor = isActiveSearchMatch
        ? theme.colorScheme.primary
        : (isSearchMatch
            ? theme.colorScheme.primary.withValues(alpha: 0.55)
            : theme.colorScheme.outlineVariant.withValues(alpha: 0.65));
    final borderWidth = isActiveSearchMatch ? 2.0 : (isSearchMatch ? 1.5 : 0.7);

    final metricsBar = TurnMetricsBar(
      durationMs: message.turnDurationMs,
      thinkingDurationMs: message.thinkingDurationMs,
      modelName: message.modelName,
      inputTokens: message.turnInputTokens,
      outputTokens: message.turnOutputTokens,
      cacheReadTokens: message.turnCacheReadTokens,
      hapticEnabled: hapticEnabled,
    );
    final hasText = message.text.trim().isNotEmpty;
    final showFooter = !message.isStreaming &&
        (hasText ||
            onRetry != null ||
            onQuoteReply != null ||
            metricsBar.hasAnyMetric);

    final timelineWidgets = _buildTimelineWidgets(context, theme);
    final hasRenderedBody = timelineWidgets.isNotEmpty;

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
              ...timelineWidgets,
              if (showToolCalls && fileDiffs.isNotEmpty) ...[
                ChangedFilesPill(
                  count: fileDiffs.length,
                  addedLines: diffStat.isEmpty ? null : diffStat.added,
                  removedLines: diffStat.isEmpty ? null : diffStat.removed,
                  onTap: () => showDiffViewerSheet(
                    context: context,
                    diffs: fileDiffs,
                  ),
                ),
                const SizedBox(height: 6),
              ],
              if (!hasRenderedBody && message.isStreaming)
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
                )
              else if (message.isStreaming && !hasText)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _streamingStatusText(),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (showFooter) ...[
                const SizedBox(height: 8),
                Divider(
                  height: 1,
                  color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (metricsBar.hasAnyMetric)
                      Expanded(child: metricsBar)
                    else
                      const Spacer(),
                    if (onToggleBookmark != null && hasText) ...[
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
                              horizontal: 6,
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
                    ],
                    if (onScrollToTop != null && message.text.length > 2000)
                      MessageFooterActionButton(
                        icon: Icons.vertical_align_top_rounded,
                        label: '回开头',
                        onTap: () {
                          if (hapticEnabled) HapticFeedback.selectionClick();
                          onScrollToTop!();
                        },
                      ),
                    if (onRetry != null)
                      MessageFooterActionButton(
                        icon: Icons.refresh_rounded,
                        label: '重试',
                        onTap: () {
                          if (hapticEnabled) HapticFeedback.lightImpact();
                          onRetry!();
                        },
                      ),
                    if (onQuoteReply != null && hasText)
                      MessageFooterActionButton(
                        icon: Icons.format_quote_rounded,
                        label: '引用',
                        onTap: () {
                          if (hapticEnabled) HapticFeedback.selectionClick();
                          onQuoteReply!();
                        },
                      ),
                    if (hasText)
                      MessageFooterActionButton(
                        icon: Icons.copy_rounded,
                        label: '复制',
                        onTap: () {
                          if (hapticEnabled) HapticFeedback.selectionClick();
                          Clipboard.setData(ClipboardData(text: message.text));
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('已复制回复内容'),
                              duration: Duration(seconds: 1),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      );
  }
}

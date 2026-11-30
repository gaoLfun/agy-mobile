import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../../core/app_controller.dart';
import 'media_preview_sheets.dart';
import 'message_bubble.dart';

/// 聊天逆序消息列表（≤12 条短对话靠顶自然排列，长对话懒加载 0ms 贴底最新消息）。
class ChatMessageListView extends StatelessWidget {
  final String sessionKey;
  final ScrollController scrollController;
  final AppController controller;
  final List<ChatMessage> messages;
  final List<int> searchMatches;
  final int activeMatchMsgIdx;
  final String? highlightedMessageId;
  final Map<String, GlobalKey> messageKeys;
  final VoidCallback onDismissKeyboard;
  final VoidCallback onScrollToLatest;
  final void Function(
    String text,
    List<ChatImageAttachment> images,
    List<ChatFileAttachment> files,
  ) onEditAndResend;
  final ValueChanged<ChatMessage>? onQuoteReply;

  const ChatMessageListView({
    super.key,
    required this.sessionKey,
    required this.scrollController,
    required this.controller,
    required this.messages,
    required this.searchMatches,
    required this.activeMatchMsgIdx,
    required this.highlightedMessageId,
    required this.messageKeys,
    required this.onDismissKeyboard,
    required this.onScrollToLatest,
    required this.onEditAndResend,
    this.onQuoteReply,
  });

  @override
  Widget build(BuildContext context) {
    final ctrl = controller;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: onDismissKeyboard,
      child: Align(
        alignment: Alignment.topCenter,
        child: ListView.builder(
          key: ValueKey('msg_list_$sessionKey'),
          controller: scrollController,
          reverse: true,
          shrinkWrap: messages.length <= 12,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(top: 8, bottom: 16),
          itemCount: messages.length,
          itemBuilder: (_, reversedIdx) {
            final i = messages.length - 1 - reversedIdx;
            final msg = messages[i];
            final isMatch = searchMatches.contains(i);
            final isActive = i == activeMatchMsgIdx;
            final isHighlighted = highlightedMessageId == msg.id;
            final key = (isMatch || isHighlighted)
                ? messageKeys.putIfAbsent(msg.id, GlobalKey.new)
                : null;
            final prev = i > 0 ? messages[i - 1] : null;
            final canRetry = !ctrl.isSending &&
                i == messages.length - 1 &&
                msg.role == ChatRole.assistant &&
                !msg.isStreaming &&
                prev != null &&
                prev.role == ChatRole.user &&
                (prev.text.trim().isNotEmpty ||
                    prev.images.isNotEmpty ||
                    prev.files.isNotEmpty);
            final retryPrevMsg = canRetry ? prev : null;
            return KeyedSubtree(
              key: key,
              child: MessageBubble(
                message: msg,
                isSearchMatch: isMatch,
                isActiveSearchMatch: isActive || isHighlighted,
                isBookmarked: ctrl.isMessageBookmarked(msg.id),
                hapticEnabled: ctrl.preferences.hapticEnabled,
                showThinking: ctrl.preferences.showThinking,
                showToolCalls: ctrl.preferences.showToolCalls,
                onToggleBookmark: () => unawaited(ctrl.toggleBookmark(msg)),
                onQuoteReply:
                    onQuoteReply != null && msg.role == ChatRole.assistant
                        ? () => onQuoteReply!(msg)
                        : null,
                onOpenFileLink: (path, startLine, endLine) =>
                    showRemoteFileLinkPreviewSheet(
                  context: context,
                  controller: ctrl,
                  filePath: path,
                  startLine: startLine,
                  endLine: endLine,
                ),
                onRetry: retryPrevMsg == null
                    ? null
                    : () {
                        onScrollToLatest();
                        unawaited(
                          ctrl.sendMessage(
                            retryPrevMsg.text,
                            images: List<ChatImageAttachment>.from(
                              retryPrevMsg.images,
                            ),
                            files: List<ChatFileAttachment>.from(
                              retryPrevMsg.files,
                            ),
                          ),
                        );
                      },
                onLongPressUser: () => showUserMessageActionsSheet(
                  context: context,
                  message: msg,
                  hapticEnabled: ctrl.preferences.hapticEnabled,
                  onEditAndResend: onEditAndResend,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 聊天列表右下角「回到底部最新消息」浮动按钮。
class ScrollToBottomFab extends StatelessWidget {
  final VoidCallback onTap;

  const ScrollToBottomFab({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Positioned(
      right: 14,
      bottom: 12,
      child: Material(
        color: theme.brightness == Brightness.dark
            ? const Color(0xFF1E2430)
            : Colors.white,
        elevation: 3,
        shadowColor: Colors.black.withValues(alpha: 0.18),
        shape: CircleBorder(
          side: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.7),
            width: 0.8,
          ),
        ),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 38,
            height: 38,
            child: Icon(
              Icons.arrow_downward_rounded,
              size: 20,
              color: theme.colorScheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

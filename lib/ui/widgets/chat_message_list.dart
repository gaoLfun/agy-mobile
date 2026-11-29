import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../../core/app_controller.dart';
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

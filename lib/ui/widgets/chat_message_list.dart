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

  /// 长助手消息点击「回开头」时的定位回调。
  final ValueChanged<ChatMessage>? onScrollToMessageTop;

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
    this.onScrollToMessageTop,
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
            final needsKey = isMatch ||
                isHighlighted ||
                (onScrollToMessageTop != null &&
                    msg.role == ChatRole.assistant &&
                    msg.text.length > 2000);
            final key = needsKey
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
              child: RepaintBoundary(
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
                  onScrollToTop: onScrollToMessageTop != null
                      ? () => onScrollToMessageTop!(msg)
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
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 聊天列表右下角「回到底部最新消息」浮动按钮（流式输出时切换为紧凑呼吸提示胶囊）。
class ScrollToBottomFab extends StatelessWidget {
  final VoidCallback onTap;

  /// 当前会话是否正在流式输出回复；为 true 时展示「正在输出」动态胶囊。
  final bool isStreaming;

  const ScrollToBottomFab({
    super.key,
    required this.onTap,
    this.isStreaming = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bgColor = theme.brightness == Brightness.dark
        ? const Color(0xFF1E2430)
        : Colors.white;
    if (!isStreaming) {
      return Positioned(
        right: 14,
        bottom: 12,
        child: Material(
          color: bgColor,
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

    return Positioned(
      right: 14,
      bottom: 12,
      child: RepaintBoundary(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 168),
          child: Material(
            color: bgColor,
            elevation: 3,
            shadowColor: Colors.black.withValues(alpha: 0.18),
            shape: StadiumBorder(
              side: BorderSide(
                color: theme.colorScheme.primary.withValues(alpha: 0.48),
                width: 0.9,
              ),
            ),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: onTap,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _BreathingDot(color: theme.colorScheme.primary),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        '正在输出',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.arrow_downward_rounded,
                      size: 16,
                      color: theme.colorScheme.primary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BreathingDot extends StatefulWidget {
  final Color color;

  const _BreathingDot({required this.color});

  @override
  State<_BreathingDot> createState() => _BreathingDotState();
}

class _BreathingDotState extends State<_BreathingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.35, end: 1.0).animate(
        CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
      ),
      child: Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(
          color: widget.color,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

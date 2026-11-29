import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';

/// 匹配当前会话内含关键词的消息下标列表（按可见开关覆盖正文、思考过程与工具摘要）。
List<int> matchChatMessageIndices(
  List<ChatMessage> messages,
  String query, {
  bool searchThinking = true,
  bool searchToolCalls = true,
}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return const [];
  final hits = <int>[];
  for (var i = 0; i < messages.length; i++) {
    final m = messages[i];
    final inText = m.text.toLowerCase().contains(q);
    final inThinking =
        searchThinking && m.thinking.toLowerCase().contains(q);
    final inTools = searchToolCalls &&
        m.toolCalls.any(
          (t) =>
              t.title.toLowerCase().contains(q) ||
              (t.detail ?? '').toLowerCase().contains(q),
        );
    if (inText || inThinking || inTools) {
      hits.add(i);
    }
  }
  return hits;
}

/// 滚动并定位到指定会话消息气泡（支持逆序列表与屏幕外估算跳点后二次精确定位）。
void scrollToMatchedMessage({
  required ScrollController scrollController,
  required List<ChatMessage> messages,
  required int msgIndex,
  required Map<String, GlobalKey> messageKeys,
  required bool Function() isMounted,
  bool reverse = true,
}) {
  if (msgIndex < 0 || msgIndex >= messages.length) return;
  final key = messageKeys[messages[msgIndex].id];
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!isMounted()) return;
    final ctx = key?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.25,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    } else if (scrollController.hasClients && messages.isNotEmpty) {
      final denom = messages.length > 1 ? messages.length - 1 : 1;
      // reverse=true 时最新消息（末尾下标）在 offset=0，最旧消息（下标 0）在 maxScrollExtent
      final ratio =
          reverse ? (messages.length - 1 - msgIndex) / denom : msgIndex / denom;
      final target = (scrollController.position.maxScrollExtent * ratio)
          .clamp(0.0, scrollController.position.maxScrollExtent);
      scrollController.jumpTo(target);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final retryCtx = key?.currentContext;
        if (isMounted() && retryCtx != null) {
          Scrollable.ensureVisible(
            retryCtx,
            alignment: 0.25,
            duration: const Duration(milliseconds: 180),
          );
        }
      });
    }
  });
}

/// 聊天页顶栏下方的会话内搜索条，显示 `第 X / Y 条` 与上/下一条切换。
class ChatSearchBar extends StatelessWidget {
  final TextEditingController controller;
  final String query;
  final int activeMatchIndex; // 0-based
  final int totalMatches;
  final ValueChanged<String> onChanged;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onClose;

  const ChatSearchBar({
    super.key,
    required this.controller,
    required this.query,
    required this.activeMatchIndex,
    required this.totalMatches,
    required this.onChanged,
    required this.onPrevious,
    required this.onNext,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final hasQuery = query.trim().isNotEmpty;
    final counterText = !hasQuery
        ? ''
        : (totalMatches == 0
            ? '0 / 0'
            : '第 ${activeMatchIndex + 1} / $totalMatches 条');

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 6, 8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF161920) : Colors.white,
        border: Border(
          bottom: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              autofocus: true,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: '搜索当前对话…',
                prefixIcon: const Icon(Icons.search_rounded, size: 18),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                suffixIcon: !hasQuery
                    ? null
                    : Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Center(
                          widthFactor: 1,
                          child: Text(
                            counterText,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: totalMatches == 0
                                  ? theme.colorScheme.error
                                  : theme.colorScheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
              ),
              onChanged: onChanged,
              onSubmitted: (_) => onNext(),
            ),
          ),
          const SizedBox(width: 2),
          IconButton(
            tooltip: '上一条',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 22),
            onPressed: totalMatches > 0 ? onPrevious : null,
          ),
          IconButton(
            tooltip: '下一条',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 22),
            onPressed: totalMatches > 0 ? onNext : null,
          ),
          IconButton(
            tooltip: '关闭搜索',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.close_rounded, size: 20),
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}

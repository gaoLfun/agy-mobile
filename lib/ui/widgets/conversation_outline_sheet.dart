/// 会话轮次大纲目录面板：按「用户提问 + 助手回应」聚合轮次，支持关键词过滤与一键跳转定位。
library;

import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';

/// 单个对话轮次的大纲摘要模型。
class ConversationOutlineTurn {
  final int turnIndex;
  final String targetMessageId;
  final String userSummary;
  final String assistantHeading;
  final int toolCount;
  final int diffFileCount;
  final DateTime? createdAt;

  const ConversationOutlineTurn({
    required this.turnIndex,
    required this.targetMessageId,
    required this.userSummary,
    required this.assistantHeading,
    this.toolCount = 0,
    this.diffFileCount = 0,
    this.createdAt,
  });
}

final RegExp _headingPattern = RegExp(r'^#{1,3}\s+(.+)$');

/// 从消息文本中提取第一条非空行作为摘要（跳过纯代码块围栏标记）。
String _extractFirstNonEmptyLine(String raw) {
  for (final line in raw.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) continue;
    return trimmed;
  }
  return '';
}

/// 从助手回复文本中提取首个一级至三级 Markdown 标题，无标题时回退首行正文摘要。
String _extractAssistantHeading(List<ChatMessage> assistants) {
  for (final msg in assistants) {
    var inCodeFence = false;
    for (final line in msg.text.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
        inCodeFence = !inCodeFence;
        continue;
      }
      if (inCodeFence || trimmed.isEmpty) continue;
      final match = _headingPattern.firstMatch(trimmed);
      if (match != null) {
        final heading = match.group(1)?.replaceFirst(RegExp(r'\s+#+$'), '').trim() ?? '';
        if (heading.isNotEmpty) return heading;
      }
    }
  }
  for (final msg in assistants) {
    final fallback = _extractFirstNonEmptyLine(msg.text);
    if (fallback.isNotEmpty) return fallback;
  }
  return '';
}

String _summarizeUserMessage(ChatMessage user) {
  final line = _extractFirstNonEmptyLine(user.text);
  if (line.isNotEmpty) return line;
  if (user.images.isNotEmpty) return '[图片消息]';
  if (user.files.isNotEmpty) return '[文件附件: ${user.files.first.name}]';
  return '（空提问）';
}

/// 按「用户提问 + 紧随的助手回应」聚合对话轮次，生成大纲目录列表。
List<ConversationOutlineTurn> buildConversationOutline(
  List<ChatMessage> messages,
) {
  final turns = <ConversationOutlineTurn>[];
  ChatMessage? currentUser;
  var currentAssistants = <ChatMessage>[];

  void flushTurn() {
    if (currentUser == null && currentAssistants.isEmpty) return;
    final targetId = currentUser?.id ?? currentAssistants.first.id;
    var toolCount = 0;
    final diffPaths = <String>{};
    var anonymousDiffCount = 0;
    for (final a in currentAssistants) {
      toolCount += a.toolCalls.length;
      for (final tc in a.toolCalls) {
        for (final diff in tc.fileDiffs) {
          final p = diff.path.trim();
          if (p.isEmpty) {
            anonymousDiffCount++;
          } else {
            diffPaths.add(p);
          }
        }
      }
    }
    turns.add(
      ConversationOutlineTurn(
        turnIndex: turns.length + 1,
        targetMessageId: targetId,
        userSummary: currentUser != null ? _summarizeUserMessage(currentUser!) : '',
        assistantHeading: _extractAssistantHeading(currentAssistants),
        toolCount: toolCount,
        diffFileCount: diffPaths.length + anonymousDiffCount,
        createdAt: currentUser?.createdAt ?? currentAssistants.first.createdAt,
      ),
    );
    currentUser = null;
    currentAssistants = <ChatMessage>[];
  }

  for (final msg in messages) {
    if (msg.role == ChatRole.system) continue;
    if (msg.role == ChatRole.user) {
      flushTurn();
      currentUser = msg;
    } else if (msg.role == ChatRole.assistant) {
      currentAssistants.add(msg);
    }
  }
  flushTurn();
  return turns;
}

/// 弹出当前会话轮次大纲目录底部面板，点击轮次立即定位到对应消息。
Future<void> showConversationOutlineSheet({
  required BuildContext context,
  required List<ChatMessage> messages,
  required ValueChanged<String> onJumpToMessageId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) {
      final media = MediaQuery.of(ctx);
      final sheetHeight = (media.size.height * 0.78).clamp(320.0, 640.0);
      return Padding(
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: SizedBox(
          height: sheetHeight,
          child: ConversationOutlineSheet(
            messages: messages,
            onJumpToMessageId: (messageId) {
              Navigator.of(ctx).pop();
              onJumpToMessageId(messageId);
            },
          ),
        ),
      );
    },
  );
}

/// 会话轮次大纲目录主体组件（支持关键词过滤、工具/Diff 统计展示与点击跳转）。
class ConversationOutlineSheet extends StatefulWidget {
  final List<ChatMessage> messages;
  final ValueChanged<String> onJumpToMessageId;

  const ConversationOutlineSheet({
    super.key,
    required this.messages,
    required this.onJumpToMessageId,
  });

  @override
  State<ConversationOutlineSheet> createState() =>
      _ConversationOutlineSheetState();
}

class _ConversationOutlineSheetState extends State<ConversationOutlineSheet> {
  final TextEditingController _filterCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  String _formatTime(DateTime? dt) {
    if (dt == null || dt.millisecondsSinceEpoch <= 0) return '';
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final allTurns = buildConversationOutline(widget.messages);
    final q = _query.trim().toLowerCase();
    final filteredTurns = q.isEmpty
        ? allTurns
        : allTurns.where((t) {
            return t.userSummary.toLowerCase().contains(q) ||
                t.assistantHeading.toLowerCase().contains(q) ||
                '#${t.turnIndex}'.contains(q);
          }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
          child: Row(
            children: [
              Icon(
                Icons.format_list_numbered_rounded,
                size: 19,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '会话轮次大纲',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '共 ${allTurns.length} 轮',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: TextField(
            controller: _filterCtrl,
            decoration: InputDecoration(
              hintText: '过滤轮次提问、标题或 #序号…',
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清空过滤',
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () {
                        _filterCtrl.clear();
                        setState(() => _query = '');
                      },
                    ),
              isDense: true,
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: filteredTurns.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      allTurns.isEmpty ? '当前会话暂无对话轮次' : '未找到匹配的轮次',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                  itemCount: filteredTurns.length,
                  separatorBuilder: (context, index) => const SizedBox(height: 6),
                  itemBuilder: (ctx, index) {
                    final turn = filteredTurns[index];
                    final timeText = _formatTime(turn.createdAt);
                    return Material(
                      color: theme.colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => widget.onJumpToMessageId(turn.targetMessageId),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: theme.colorScheme.primaryContainer,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      '#${turn.turnIndex}',
                                      style: theme.textTheme.labelSmall?.copyWith(
                                        color: theme.colorScheme.onPrimaryContainer,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      turn.userSummary.isEmpty
                                          ? '（助手主动输出）'
                                          : turn.userSummary,
                                      style: theme.textTheme.bodyMedium?.copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (timeText.isNotEmpty) ...[
                                    const SizedBox(width: 6),
                                    Text(
                                      timeText,
                                      style: theme.textTheme.labelSmall?.copyWith(
                                        color: theme.colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              if (turn.assistantHeading.isNotEmpty) ...[
                                const SizedBox(height: 5),
                                Row(
                                  children: [
                                    Icon(
                                      Icons.subdirectory_arrow_right_rounded,
                                      size: 14,
                                      color: theme.colorScheme.primary,
                                    ),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: Text(
                                        turn.assistantHeading,
                                        style: theme.textTheme.bodySmall?.copyWith(
                                          color: theme.colorScheme.onSurfaceVariant,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                              if (turn.toolCount > 0 || turn.diffFileCount > 0) ...[
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: [
                                    if (turn.toolCount > 0)
                                      _OutlineMetaPill(
                                        icon: Icons.build_outlined,
                                        label: '工具 ${turn.toolCount}',
                                      ),
                                    if (turn.diffFileCount > 0)
                                      _OutlineMetaPill(
                                        icon: Icons.difference_outlined,
                                        label: 'Diff ${turn.diffFileCount} 文件',
                                      ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _OutlineMetaPill extends StatelessWidget {
  final IconData icon;
  final String label;

  const _OutlineMetaPill({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 3),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontSize: 10.5,
            ),
          ),
        ],
      ),
    );
  }
}

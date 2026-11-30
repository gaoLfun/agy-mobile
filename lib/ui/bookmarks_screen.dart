import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_controller.dart';
import 'widgets/chat_status_views.dart';
import 'widgets/code_block_builder.dart';
import 'widgets/media_preview_sheets.dart';

/// 星标收藏夹页：顶部搜索 + 按时间倒序展示收藏卡片（复制、跳回原会话、删除）。
class BookmarksScreen extends StatefulWidget {
  final AppController controller;

  const BookmarksScreen({super.key, required this.controller});

  @override
  State<BookmarksScreen> createState() => _BookmarksScreenState();
}

class _BookmarksScreenState extends State<BookmarksScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  final Set<String> _expandedIds = {};
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  String _formatSavedAt(DateTime dt) {
    if (dt.millisecondsSinceEpoch <= 0) return '';
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }

  String _previewMarkdown(String raw) {
    final trimmed = raw.trim();
    if (trimmed.length <= 420) return trimmed;
    var cut = '${trimmed.substring(0, 420).trimRight()}…';
    final fenceCount = RegExp('```').allMatches(cut).length;
    if (fenceCount.isOdd) {
      cut = '$cut\n```';
    }
    return cut;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final q = _query.trim().toLowerCase();
        final sorted = List<BookmarkedMessage>.from(ctrl.bookmarks)
          ..sort((a, b) => b.savedAt.compareTo(a.savedAt));
        final filtered = q.isEmpty
            ? sorted
            : sorted
                .where((b) =>
                    b.text.toLowerCase().contains(q) ||
                    b.sessionTitle.toLowerCase().contains(q))
                .toList();

        return Scaffold(
          appBar: AppBar(
            title: Text('收藏夹 (${ctrl.bookmarks.length})'),
          ),
          body: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                  child: TextField(
                    controller: _searchCtrl,
                    decoration: InputDecoration(
                      hintText: '搜索收藏内容或会话名…',
                      prefixIcon: const Icon(Icons.search_rounded, size: 18),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.close_rounded, size: 18),
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() => _query = '');
                              },
                            ),
                      isDense: true,
                    ),
                    onChanged: (v) => setState(() => _query = v),
                  ),
                ),
                Expanded(
                  child: filtered.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(28),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.star_outline_rounded,
                                  size: 46,
                                  color: theme.colorScheme.onSurfaceVariant
                                      .withValues(alpha: 0.6),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  ctrl.bookmarks.isEmpty
                                      ? '暂无收藏的回复'
                                      : '未找到匹配的收藏',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  ctrl.bookmarks.isEmpty
                                      ? '点击 AI 回复右下角的星标图标，即可将关键结论沉淀到这里'
                                      : '换个关键词试试',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                          itemCount: filtered.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 10),
                          itemBuilder: (_, i) {
                            final bm = filtered[i];
                            final trimmed = bm.text.trim();
                            final canExpand = trimmed.length > 420;
                            final isExpanded = _expandedIds.contains(bm.id);
                            final displayText = (canExpand && !isExpanded)
                                ? _previewMarkdown(trimmed)
                                : trimmed;
                            return _BookmarkCard(
                              bookmark: bm,
                              dateLabel: _formatSavedAt(bm.savedAt),
                              previewText: displayText,
                              canExpand: canExpand,
                              isExpanded: isExpanded,
                              onToggleExpand: canExpand
                                  ? () => setState(() {
                                        if (isExpanded) {
                                          _expandedIds.remove(bm.id);
                                        } else {
                                          _expandedIds.add(bm.id);
                                        }
                                      })
                                  : null,
                              hapticEnabled: ctrl.preferences.hapticEnabled,
                              onCopy: () {
                                if (ctrl.preferences.hapticEnabled) {
                                  HapticFeedback.selectionClick();
                                }
                                Clipboard.setData(ClipboardData(text: bm.text));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('已复制收藏内容'),
                                    duration: Duration(seconds: 1),
                                  ),
                                );
                              },
                              onJumpToSession: bm.sessionId.isEmpty
                                  ? null
                                  : () {
                                      if (ctrl.preferences.hapticEnabled) {
                                        HapticFeedback.selectionClick();
                                      }
                                      unawaited(
                                        ctrl.selectSession(bm.sessionId),
                                      );
                                      Navigator.of(context).pop(bm);
                                    },
                              onDelete: () {
                                if (ctrl.preferences.hapticEnabled) {
                                  HapticFeedback.lightImpact();
                                }
                                final removed = bm;
                                unawaited(ctrl.removeBookmark(removed.id));
                                final messenger = ScaffoldMessenger.of(context);
                                messenger.hideCurrentSnackBar();
                                messenger.showSnackBar(
                                  SnackBar(
                                    content: const Text('已删除收藏'),
                                    duration: const Duration(seconds: 3),
                                    action: SnackBarAction(
                                      label: '撤销',
                                      onPressed: () => unawaited(
                                        ctrl.restoreBookmark(removed),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _BookmarkCard extends StatelessWidget {
  final BookmarkedMessage bookmark;
  final String dateLabel;
  final String previewText;
  final bool canExpand;
  final bool isExpanded;
  final VoidCallback? onToggleExpand;
  final bool hapticEnabled;
  final VoidCallback onCopy;
  final VoidCallback? onJumpToSession;
  final VoidCallback onDelete;

  const _BookmarkCard({
    required this.bookmark,
    required this.dateLabel,
    required this.previewText,
    required this.canExpand,
    required this.isExpanded,
    required this.onToggleExpand,
    required this.hapticEnabled,
    required this.onCopy,
    required this.onJumpToSession,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.star_rounded,
                  size: 16,
                  color: Color(0xFFF59E0B),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    bookmark.sessionTitle,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  dateLabel,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SelectionArea(
              child: MarkdownBody(
                data: previewText,
                selectable: false,
                onTapLink: (_, href, _) => handleMarkdownLinkTap(context, href),
                imageBuilder: (uri, title, alt) =>
                    buildMarkdownImageWidget(context, uri, title, alt),
                builders: {
                  'pre': CodeBlockElementBuilder(hapticEnabled: hapticEnabled),
                },
                styleSheet: buildChatMarkdownStyleSheet(theme, compact: true),
              ),
            ),
            if (canExpand && onToggleExpand != null) ...[
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: onToggleExpand,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: Size.zero,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: Icon(
                    isExpanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 16,
                  ),
                  label: Text(isExpanded ? '收起' : '展开全文'),
                ),
              ),
            ],
            const SizedBox(height: 4),
            Row(
              children: [
                TextButton.icon(
                  onPressed: onCopy,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  icon: const Icon(Icons.copy_rounded, size: 15),
                  label: const Text('复制'),
                ),
                if (onJumpToSession != null)
                  TextButton.icon(
                    onPressed: onJumpToSession,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    icon: const Icon(Icons.open_in_new_rounded, size: 15),
                    label: const Text('跳回原会话'),
                  ),
                const Spacer(),
                IconButton(
                  tooltip: '删除收藏',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    size: 18,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  onPressed: onDelete,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

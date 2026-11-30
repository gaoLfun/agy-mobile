/// 全屏长文本大编辑框弹窗与运行中排队消息条组件。
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_controller.dart';
import '../../core/snippet_cursor.dart';
import 'composer_sheets.dart';

/// 80% 高度原生大编辑框：支持长文本撰写、实时字数统计、插入常用语、清空与发送。
void showExpandedComposerSheet({
  required BuildContext context,
  required AppController controller,
  required TextEditingController inputController,
  int pendingImageCount = 0,
  int pendingFileCount = 0,
  required ValueChanged<String> onDraftChanged,
  required VoidCallback onSend,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _ExpandedComposerBody(
      controller: controller,
      inputController: inputController,
      pendingImageCount: pendingImageCount,
      pendingFileCount: pendingFileCount,
      onDraftChanged: onDraftChanged,
      onSend: onSend,
    ),
  );
}

class _ExpandedComposerBody extends StatefulWidget {
  final AppController controller;
  final TextEditingController inputController;
  final int pendingImageCount;
  final int pendingFileCount;
  final ValueChanged<String> onDraftChanged;
  final VoidCallback onSend;

  const _ExpandedComposerBody({
    required this.controller,
    required this.inputController,
    this.pendingImageCount = 0,
    this.pendingFileCount = 0,
    required this.onDraftChanged,
    required this.onSend,
  });

  @override
  State<_ExpandedComposerBody> createState() => _ExpandedComposerBodyState();
}

class _ExpandedComposerBodyState extends State<_ExpandedComposerBody> {
  late final TextEditingController _editCtrl;

  @override
  void initState() {
    super.initState();
    final initial = widget.inputController.value;
    _editCtrl = TextEditingController.fromValue(initial);
    if (!_editCtrl.selection.isValid) {
      _editCtrl.selection =
          TextSelection.collapsed(offset: initial.text.length);
    }
  }

  @override
  void dispose() {
    _editCtrl.dispose();
    super.dispose();
  }

  void _syncToMain(String value) {
    if (widget.inputController.text != value) {
      widget.inputController.text = value;
      widget.inputController.selection =
          TextSelection.collapsed(offset: value.length);
    }
    widget.onDraftChanged(value);
  }

  void _insertQuickPrompt(String prompt) {
    final nextVal = applySnippetWithCursor(_editCtrl.value, prompt);
    _editCtrl.value = nextVal;
    if (widget.inputController.value != nextVal) {
      widget.inputController.value = nextVal;
    }
    widget.onDraftChanged(nextVal.text);
  }

  void _clearText() {
    if (_editCtrl.text.isEmpty) return;
    if (widget.controller.preferences.hapticEnabled) {
      HapticFeedback.selectionClick();
    }
    _editCtrl.clear();
    _syncToMain('');
  }

  bool get _hasPendingAttachment =>
      widget.pendingImageCount > 0 || widget.pendingFileCount > 0;

  String _countBadgeText(int charCount) {
    final parts = <String>['$charCount 字'];
    if (widget.pendingImageCount > 0) parts.add('图 x${widget.pendingImageCount}');
    if (widget.pendingFileCount > 0) parts.add('文件 x${widget.pendingFileCount}');
    return parts.join(' · ');
  }

  void _handleSend() {
    final hasContent =
        _editCtrl.text.trim().isNotEmpty || _hasPendingAttachment;
    if (!hasContent || !widget.controller.isConnected) {
      return;
    }
    _syncToMain(_editCtrl.text);
    Navigator.of(context).pop();
    widget.onSend();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final media = MediaQuery.of(context);
    final available = media.size.height - media.viewInsets.bottom - 56;
    final sheetHeight = available.clamp(240.0, media.size.height * 0.80);

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        return Padding(
          padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
          child: SizedBox(
            height: sheetHeight,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Row(
                    children: [
                      Text(
                        '长文本编辑',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 8),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _editCtrl,
                        builder: (_, val, _) => Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            _countBadgeText(val.text.length),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: '收起',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close_fullscreen_rounded, size: 19),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                    child: TextField(
                      controller: _editCtrl,
                      autofocus: true,
                      expands: true,
                      maxLines: null,
                      minLines: null,
                      textAlignVertical: TextAlignVertical.top,
                      style: theme.textTheme.bodyLarge?.copyWith(height: 1.5),
                      decoration: const InputDecoration(
                        hintText: '输入详细需求、代码片段或长段说明…',
                        contentPadding: EdgeInsets.all(14),
                      ),
                      onChanged: _syncToMain,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 2, 14, 12),
                  child: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _editCtrl,
                    builder: (_, val, _) {
                      final hasContent =
                          val.text.trim().isNotEmpty || _hasPendingAttachment;
                      return Row(
                        children: [
                          TextButton.icon(
                            onPressed: () => showQuickPromptsSheet(
                              context: context,
                              controller: ctrl,
                              onSelectPrompt: _insertQuickPrompt,
                            ),
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                            ),
                            icon: const Icon(
                              Icons.chat_bubble_outline_rounded,
                              size: 16,
                            ),
                            label: const Text('常用语'),
                          ),
                          TextButton(
                            onPressed: val.text.isEmpty ? null : _clearText,
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                            ),
                            child: const Text('清空'),
                          ),
                          const Spacer(),
                          OutlinedButton(
                            onPressed: () => Navigator.of(context).pop(),
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              minimumSize: const Size(64, 38),
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                            ),
                            child: const Text('完成'),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: (hasContent && ctrl.isConnected)
                                ? _handleSend
                                : null,
                            style: FilledButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              minimumSize: const Size(68, 38),
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                            ),
                            child: Text(ctrl.isSending ? '排队' : '发送'),
                          ),
                        ],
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

/// 排队消息条：发送期间允许继续输入排队，并支持单条移除。
class QueuedPromptsStrip extends StatelessWidget {
  final List<QueuedPromptItem> items;
  final ValueChanged<String> onRemove;

  const QueuedPromptsStrip({
    super.key,
    required this.items,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
          width: 0.6,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                Icons.schedule_send_outlined,
                size: 14,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 5),
              Text(
                '排队中 (${items.length})',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 80),
            child: ListView.separated(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 2),
              itemBuilder: (_, idx) {
                final item = items[idx];
                final label = item.text.trim().isNotEmpty
                    ? item.text.trim()
                    : (item.files.isNotEmpty
                        ? '[文件附件 x${item.files.length}]'
                        : '[图片附件 x${item.images.length}]');
                return Row(
                  children: [
                    Text(
                      '${idx + 1}.',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        label,
                        style: theme.textTheme.bodySmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      tooltip: '移除排队消息',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                      padding: EdgeInsets.zero,
                      icon: const Icon(Icons.close_rounded, size: 15),
                      onPressed: () => onRemove(item.id),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

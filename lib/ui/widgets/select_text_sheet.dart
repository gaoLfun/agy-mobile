/// 纯净选字与局部引用弹窗组件，提供无滚动干扰选区、自定义「引用选区」菜单及助手气泡扩展菜单入口。
library;

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// 弹出纯净选字与局部引用底部面板：支持长文流畅滚动、选区「引用选区」、全文朗读与复制全文。
Future<void> showSelectTextSheet({
  required BuildContext context,
  required String text,
  required ValueChanged<String> onQuoteSelection,
  VoidCallback? onReadAloud,
  bool hapticEnabled = false,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    enableDrag: false,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final maxHeight = MediaQuery.sizeOf(ctx).height * 0.88;
      return ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        child: SizedBox(
          height: maxHeight,
          child: ScaffoldMessenger(
            child: Scaffold(
              backgroundColor: theme.colorScheme.surface,
              body: SelectTextSheet(
                text: text,
                onQuoteSelection: onQuoteSelection,
                onReadAloud: onReadAloud,
                hapticEnabled: hapticEnabled,
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// 纯净选字主体面板：支持独立渲染与单测验证。
class SelectTextSheet extends StatefulWidget {
  final String text;
  final ValueChanged<String> onQuoteSelection;
  final VoidCallback? onReadAloud;
  final bool hapticEnabled;

  const SelectTextSheet({
    super.key,
    required this.text,
    required this.onQuoteSelection,
    this.onReadAloud,
    this.hapticEnabled = false,
  });

  /// 从文本与选区对象安全提取高亮子串（兼容反向拖选与越界下标）。
  static String extractSelectedText(String source, TextSelection selection) {
    if (!selection.isValid || selection.isCollapsed) return '';
    final start = selection.start.clamp(0, source.length);
    final end = selection.end.clamp(0, source.length);
    if (end <= start) return '';
    return source.substring(start, end);
  }

  @override
  State<SelectTextSheet> createState() => _SelectTextSheetState();
}

class _SelectTextSheetState extends State<SelectTextSheet> {
  void _handleQuoteSelection(String selected) {
    final trimmed = selected.trim();
    if (trimmed.isEmpty) return;
    if (widget.hapticEnabled) HapticFeedback.selectionClick();
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
    widget.onQuoteSelection(trimmed);
  }

  void _copyFullText() {
    if (widget.hapticEnabled) HapticFeedback.selectionClick();
    Clipboard.setData(ClipboardData(text: widget.text));
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(
      const SnackBar(
        content: Text('已复制全文'),
        duration: Duration(seconds: 1),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final borderColor =
        theme.colorScheme.outlineVariant.withValues(alpha: 0.55);

    return SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLowest,
              border: Border(
                bottom: BorderSide(color: borderColor, width: 0.7),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.text_fields_rounded,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '选字引用',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (widget.onReadAloud != null) ...[
                  _SheetHeaderActionButton(
                    icon: Icons.volume_up_rounded,
                    label: '全文朗读',
                    onTap: () {
                      if (widget.hapticEnabled) HapticFeedback.selectionClick();
                      if (Navigator.of(context).canPop()) {
                        Navigator.of(context).pop();
                      }
                      widget.onReadAloud!();
                    },
                  ),
                  const SizedBox(width: 4),
                ],
                _SheetHeaderActionButton(
                  icon: Icons.copy_rounded,
                  label: '复制全文',
                  onTap: _copyFullText,
                ),
                IconButton(
                  tooltip: '关闭',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close_rounded, size: 20),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
            color: theme.colorScheme.surfaceContainerLow.withValues(alpha: 0.65),
            child: Text(
              '长按或双击选中任意段落后，在菜单中点击「引用选区」',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
              physics: const AlwaysScrollableScrollPhysics(),
              child: SizedBox(
                width: double.infinity,
                child: SelectableText(
                  widget.text,
                  // 关闭内层独立滚动物理效果，避免与外层长文滚动手势互相抢占。
                  scrollPhysics: const NeverScrollableScrollPhysics(),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    height: 1.62,
                    fontSize: 15,
                  ),
                  contextMenuBuilder: (ctx, editableTextState) {
                    final buttonItems = List<ContextMenuButtonItem>.from(
                      editableTextState.contextMenuButtonItems,
                    );
                    final selected = SelectTextSheet.extractSelectedText(
                      widget.text,
                      editableTextState.textEditingValue.selection,
                    );
                    if (selected.trim().isNotEmpty) {
                      buttonItems.insert(
                        0,
                        ContextMenuButtonItem(
                          label: '引用选区',
                          onPressed: () {
                            ContextMenuController.removeAny();
                            _handleQuoteSelection(selected);
                          },
                        ),
                      );
                    }
                    return AdaptiveTextSelectionToolbar.buttonItems(
                      anchors: editableTextState.contextMenuAnchors,
                      buttonItems: buttonItems,
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SheetHeaderActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _SheetHeaderActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 4),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurface,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 保持视觉占位尺寸不变，同时将子组件的实际布局与触控热区扩大到至少 [minHitSize]。
class CompactHitTarget extends SingleChildRenderObjectWidget {
  final Size visualSize;
  final Size minHitSize;

  const CompactHitTarget({
    super.key,
    required this.visualSize,
    this.minHitSize = const Size(32, 32),
    required Widget super.child,
  });

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderCompactHitTarget(visualSize, minHitSize);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderObject renderObject,
  ) {
    (renderObject as _RenderCompactHitTarget)
      ..visualSize = visualSize
      ..minHitSize = minHitSize;
  }
}

class _RenderCompactHitTarget extends RenderShiftedBox {
  Size _visualSize;
  Size _minHitSize;

  _RenderCompactHitTarget(this._visualSize, this._minHitSize) : super(null);

  set visualSize(Size value) {
    if (_visualSize == value) return;
    _visualSize = value;
    markNeedsLayout();
  }

  set minHitSize(Size value) {
    if (_minHitSize == value) return;
    _minHitSize = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    size = constraints.constrain(_visualSize);
    final child = this.child;
    if (child == null) return;
    final hitW = math.max(size.width, _minHitSize.width);
    final hitH = math.max(size.height, _minHitSize.height);
    child.layout(
      BoxConstraints.tightFor(width: hitW, height: hitH),
      parentUsesSize: true,
    );
    final parentData = child.parentData! as BoxParentData;
    parentData.offset = Offset(
      (size.width - child.size.width) / 2,
      (size.height - child.size.height) / 2,
    );
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null) return false;
    final parentData = child.parentData! as BoxParentData;
    final expanded = parentData.offset & child.size;
    if (!expanded.contains(position)) return false;
    if (hitTestChildren(result, position: position) || hitTestSelf(position)) {
      result.add(BoxHitTestEntry(this, position));
      return true;
    }
    return false;
  }
}

/// 助手气泡底部操作栏末尾的紧凑「更多操作」弹出菜单，收纳「选字 / 局部引用」与「语音朗读」。
class AssistantMoreActionsButton extends StatelessWidget {
  final String text;
  final bool hapticEnabled;
  final ValueChanged<String>? onQuoteSelection;
  final VoidCallback? onReadAloud;

  const AssistantMoreActionsButton({
    super.key,
    required this.text,
    this.hapticEnabled = false,
    this.onQuoteSelection,
    this.onReadAloud,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return CompactHitTarget(
      visualSize: const Size(28, 24),
      minHitSize: const Size(32, 32),
      child: PopupMenuButton<String>(
        tooltip: '消息更多操作',
        onSelected: (value) {
          if (hapticEnabled) HapticFeedback.selectionClick();
          if (value == 'select_quote' && onQuoteSelection != null) {
            showSelectTextSheet(
              context: context,
              text: text,
              onQuoteSelection: onQuoteSelection!,
              onReadAloud: onReadAloud,
              hapticEnabled: hapticEnabled,
            );
          } else if (value == 'read_aloud') {
            onReadAloud?.call();
          }
        },
        itemBuilder: (_) => [
          if (onQuoteSelection != null)
            const PopupMenuItem(
              value: 'select_quote',
              child: Row(
                children: [
                  Icon(Icons.text_fields_rounded, size: 18),
                  SizedBox(width: 10),
                  Text('选字 / 局部引用'),
                ],
              ),
            ),
          if (onReadAloud != null)
            const PopupMenuItem(
              value: 'read_aloud',
              child: Row(
                children: [
                  Icon(Icons.volume_up_rounded, size: 18),
                  SizedBox(width: 10),
                  Text('语音朗读'),
                ],
              ),
            ),
        ],
        child: Center(
          child: Icon(
            Icons.more_horiz_rounded,
            size: 16,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

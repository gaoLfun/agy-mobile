/// 长粘贴自动折叠胶囊模型、纯文本抽离/拼接函数、输入框监听器与预览交互组件。
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// 触发自动折叠胶囊的最小粘贴字符数阈值。
const int smartPasteMinChars = 500;

/// 触发自动折叠胶囊的最小粘贴行数阈值。
const int smartPasteMinLines = 12;

/// 触发单次增量抽离检测的最小长度增量（过滤普通逐字输入/自动补全）。
const int _minDeltaLengthForPasteCheck = 80;

/// 折叠态粘贴长文本片段快照。
class SmartPasteSnippet {
  /// 唯一标识（用于列表键与移除定位）。
  final String id;

  /// 原始粘贴文本全文。
  final String text;

  /// 文本行数（按 `\n` 分割统计）。
  final int lineCount;

  /// 文本字符长度。
  final int charCount;

  const SmartPasteSnippet({
    required this.id,
    required this.text,
    required this.lineCount,
    required this.charCount,
  });

  /// 根据粘贴文本自动统计行数与字数构建片段。
  factory SmartPasteSnippet.fromText(String text, {String? id}) {
    final lines = text.isEmpty ? 0 : text.split('\n').length;
    return SmartPasteSnippet(
      id: id ?? 'paste_${DateTime.now().microsecondsSinceEpoch}',
      text: text,
      lineCount: lines,
      charCount: text.length,
    );
  }
}

/// 判断单段粘贴文本是否达到自动折叠为胶囊的阈值。
bool shouldFoldPastedText(String pasted) {
  if (pasted.length >= smartPasteMinChars) return true;
  return pasted.split('\n').length >= smartPasteMinLines;
}

/// 比对变更前后输入内容，识别单次大段粘贴并将其从输入框文本中抽离。
///
/// 当 `nextText.length - prevText.length >= 80` 且新增插入段满足
/// [shouldFoldPastedText] 时返回抽离结果；否则返回 `null`。
({String remainingText, String pastedSegment, int cursorOffset})?
extractSmartPaste(String prevText, String nextText) {
  if (nextText.length - prevText.length < _minDeltaLengthForPasteCheck) {
    return null;
  }

  final minLen =
      prevText.length < nextText.length ? prevText.length : nextText.length;

  var prefixLen = 0;
  while (prefixLen < minLen &&
      prevText.codeUnitAt(prefixLen) == nextText.codeUnitAt(prefixLen)) {
    prefixLen++;
  }
  // 避免在 UTF-16 代理对中间切分。
  if (prefixLen > 0 && _isHighSurrogate(prevText.codeUnitAt(prefixLen - 1))) {
    prefixLen--;
  }

  var suffixLen = 0;
  final maxSuffix = minLen - prefixLen;
  while (suffixLen < maxSuffix &&
      prevText.codeUnitAt(prevText.length - 1 - suffixLen) ==
          nextText.codeUnitAt(nextText.length - 1 - suffixLen)) {
    suffixLen++;
  }
  if (suffixLen > 0 &&
      _isLowSurrogate(prevText.codeUnitAt(prevText.length - suffixLen))) {
    suffixLen--;
  }

  final pastedEnd = nextText.length - suffixLen;
  if (pastedEnd <= prefixLen) return null;

  final pastedSegment = nextText.substring(prefixLen, pastedEnd);
  if (!shouldFoldPastedText(pastedSegment)) return null;

  final remainingText =
      prevText.substring(0, prefixLen) +
      prevText.substring(prevText.length - suffixLen);

  return (
    remainingText: remainingText,
    pastedSegment: pastedSegment,
    cursorOffset: prefixLen,
  );
}

bool _isHighSurrogate(int codeUnit) => codeUnit >= 0xD800 && codeUnit <= 0xDBFF;

bool _isLowSurrogate(int codeUnit) => codeUnit >= 0xDC00 && codeUnit <= 0xDFFF;

/// 将输入框正文与待发粘贴胶囊列表按顺序以换行拼接为最终发送文本。
String composeTextWithSmartPastes(
  String inputText,
  List<SmartPasteSnippet> pastes,
) {
  if (pastes.isEmpty) return inputText;
  final pastedBlock = pastes.map((p) => p.text).join('\n');
  if (inputText.trim().isEmpty) {
    return pastedBlock;
  }
  return '${inputText.trimRight()}\n$pastedBlock';
}

/// 监听输入框用户变更（跳过代码还原/清空等程序赋值）并自动截留长粘贴。
class SmartPasteInputListener extends StatefulWidget {
  final TextEditingController controller;
  final ValueChanged<SmartPasteSnippet>? onAddSmartPaste;
  final ValueChanged<String> onInputChanged;
  final Widget Function(
    BuildContext context,
    ValueChanged<String> handleChanged,
  ) builder;

  const SmartPasteInputListener({
    super.key,
    required this.controller,
    this.onAddSmartPaste,
    required this.onInputChanged,
    required this.builder,
  });

  @override
  State<SmartPasteInputListener> createState() =>
      _SmartPasteInputListenerState();
}

class _SmartPasteInputListenerState extends State<SmartPasteInputListener> {
  late String _prevBeforeChange;
  late String _committedText;
  bool _isRestoringRemaining = false;

  @override
  void initState() {
    super.initState();
    _committedText = widget.controller.text;
    _prevBeforeChange = _committedText;
    widget.controller.addListener(_onControllerTick);
  }

  @override
  void didUpdateWidget(covariant SmartPasteInputListener oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerTick);
      _committedText = widget.controller.text;
      _prevBeforeChange = _committedText;
      widget.controller.addListener(_onControllerTick);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerTick);
    super.dispose();
  }

  void _onControllerTick() {
    final latest = widget.controller.text;
    if (_isRestoringRemaining) {
      _committedText = latest;
      _prevBeforeChange = latest;
      return;
    }
    if (latest != _committedText) {
      _prevBeforeChange = _committedText;
      _committedText = latest;
    }
  }

  void _handleUserChanged(String nextText) {
    final addHandler = widget.onAddSmartPaste;
    if (addHandler != null) {
      final extracted = extractSmartPaste(_prevBeforeChange, nextText);
      if (extracted != null) {
        final snippet = SmartPasteSnippet.fromText(extracted.pastedSegment);
        _isRestoringRemaining = true;
        try {
          widget.controller.value = TextEditingValue(
            text: extracted.remainingText,
            selection: TextSelection.collapsed(offset: extracted.cursorOffset),
          );
        } finally {
          _isRestoringRemaining = false;
        }
        _prevBeforeChange = extracted.remainingText;
        _committedText = extracted.remainingText;
        addHandler(snippet);
        widget.onInputChanged(extracted.remainingText);
        return;
      }
    }
    _prevBeforeChange = nextText;
    _committedText = nextText;
    widget.onInputChanged(nextText);
  }

  @override
  Widget build(BuildContext context) {
    return widget.builder(context, _handleUserChanged);
  }
}

/// 粘贴长文本胶囊横向条：支持点击弹出全文预览与快捷操作，右上/右侧 `×` 直接移除。
class SmartPasteChipsBar extends StatelessWidget {
  final List<SmartPasteSnippet> pastes;
  final ValueChanged<String> onRemove;
  final ValueChanged<SmartPasteSnippet>? onRestore;

  const SmartPasteChipsBar({
    super.key,
    required this.pastes,
    required this.onRemove,
    this.onRestore,
  });

  @override
  Widget build(BuildContext context) {
    if (pastes.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: pastes.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (_, idx) {
          final item = pastes[idx];
          return GestureDetector(
            onTap: () => showSmartPastePreviewSheet(
              context: context,
              snippet: item,
              onRemove: onRemove,
              onRestore: onRestore,
            ),
            child: Container(
              padding: const EdgeInsets.fromLTRB(8, 0, 4, 0),
              decoration: BoxDecoration(
                color: theme.colorScheme.secondaryContainer
                    .withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: theme.colorScheme.secondary.withValues(alpha: 0.35),
                  width: 0.7,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.content_paste_rounded,
                    size: 14,
                    color: theme.colorScheme.secondary,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '粘贴文本 · ${item.lineCount}行',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Tooltip(
                    message: '移除粘贴文本',
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onRemove(item.id),
                      child: const Padding(
                        padding: EdgeInsets.all(4),
                        child: Icon(Icons.close_rounded, size: 15),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 弹出折叠粘贴片段的全文预览弹窗，支持「复制 / 还原到输入框 / 移除」。
void showSmartPastePreviewSheet({
  required BuildContext context,
  required SmartPasteSnippet snippet,
  required ValueChanged<String> onRemove,
  ValueChanged<SmartPasteSnippet>? onRestore,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final sheetHeight = (MediaQuery.sizeOf(ctx).height * 0.62).clamp(
        260.0,
        540.0,
      );
      return SizedBox(
        height: sheetHeight,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.content_paste_rounded,
                    size: 18,
                    color: theme.colorScheme.secondary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '粘贴文本 · ${snippet.lineCount}行 (${snippet.charCount} 字)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Divider(height: 1),
              const SizedBox(height: 8),
              Expanded(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest
                        .withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      snippet.text,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontFamily: AgyTheme.monoFont,
                        fontFamilyFallback: AgyTheme.fontFallback,
                        height: 1.45,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  TextButton.icon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      onRemove(snippet.id);
                    },
                    icon: const Icon(Icons.delete_outline_rounded, size: 17),
                    label: const Text('移除'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: snippet.text));
                      if (ctx.mounted) {
                        Navigator.of(ctx).pop();
                      }
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('已复制粘贴文本'),
                            duration: Duration(seconds: 2),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text('复制'),
                  ),
                  if (onRestore != null)
                    FilledButton.tonalIcon(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        onRestore(snippet);
                      },
                      icon: const Icon(
                        Icons.input_rounded,
                        size: 17,
                      ),
                      label: const Text('还原到输入框'),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// 常用语与模板片段光标占位解析与精准落点纯函数。
library;

import 'package:flutter/services.dart';

/// 将常用语模板 [template] 插入到 [current] 当前光标或选中区间，并定位光标落点。
///
/// 支持在 [template] 中以首个命中的 `|` 或 `{{}}` 作为光标占位标记：
/// - 命中标记时移除该标记并将 `TextSelection.collapsed` 精确放到标记原位置；
/// - 未命中标记时平滑插入完整文本并将光标置于插入内容末尾；
/// - 当当前文本非空、光标位于末尾且末尾前无空白字符时，自动按需补齐空格或换行。
TextEditingValue applySnippetWithCursor(
  TextEditingValue current,
  String template,
) {
  final text = current.text;
  final sel = current.selection;
  final int start;
  final int end;
  if (sel.isValid) {
    start = sel.start.clamp(0, text.length);
    end = sel.end.clamp(0, text.length);
  } else {
    start = text.length;
    end = text.length;
  }

  final parsed = _extractFirstMarker(template);
  final before = text.substring(0, start);
  final after = text.substring(end);

  final atEnd = start == text.length && end == text.length;
  final needsSeparator =
      atEnd && before.trim().isNotEmpty && !RegExp(r'\s$').hasMatch(before);
  final separator = needsSeparator
      ? ((parsed.text.contains('\n') || before.contains('\n')) ? '\n' : ' ')
      : '';

  final nextText = '$before$separator${parsed.text}$after';
  final nextCursor = before.length + separator.length + parsed.cursorOffset;

  return TextEditingValue(
    text: nextText,
    selection: TextSelection.collapsed(offset: nextCursor),
  );
}

({String text, int cursorOffset}) _extractFirstMarker(String template) {
  final pipeIndex = template.indexOf('|');
  final braceIndex = template.indexOf('{{}}');

  final int markerIndex;
  final int markerLength;

  if (pipeIndex >= 0 && braceIndex >= 0) {
    if (pipeIndex <= braceIndex) {
      markerIndex = pipeIndex;
      markerLength = 1;
    } else {
      markerIndex = braceIndex;
      markerLength = 4;
    }
  } else if (pipeIndex >= 0) {
    markerIndex = pipeIndex;
    markerLength = 1;
  } else if (braceIndex >= 0) {
    markerIndex = braceIndex;
    markerLength = 4;
  } else {
    return (text: template, cursorOffset: template.length);
  }

  final cleaned =
      template.substring(0, markerIndex) +
      template.substring(markerIndex + markerLength);
  return (text: cleaned, cursorOffset: markerIndex);
}

import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// 聊天与收藏夹共用的 Markdown 样式表（支持横滑宽表、高对比链接与独立代码块）。
MarkdownStyleSheet buildChatMarkdownStyleSheet(
  ThemeData theme, {
  bool compact = false,
}) {
  final baseText =
      compact ? theme.textTheme.bodySmall : theme.textTheme.bodyMedium;
  return MarkdownStyleSheet(
    p: baseText?.copyWith(height: compact ? 1.5 : 1.55),
    h1: (compact ? theme.textTheme.titleSmall : theme.textTheme.titleLarge)
        ?.copyWith(fontWeight: FontWeight.w700),
    h2: (compact ? theme.textTheme.titleSmall : theme.textTheme.titleMedium)
        ?.copyWith(fontWeight: compact ? FontWeight.w600 : FontWeight.w700),
    h3: (compact ? theme.textTheme.labelLarge : theme.textTheme.titleSmall)
        ?.copyWith(fontWeight: FontWeight.w600),
    a: baseText?.copyWith(
      color: theme.colorScheme.primary,
      decoration: TextDecoration.underline,
    ),
    listBullet: baseText,
    strong: baseText?.copyWith(fontWeight: FontWeight.w600),
    code: TextStyle(
      fontFamily: AgyTheme.monoFont,
      fontFamilyFallback: AgyTheme.fontFallback,
      fontSize: compact ? 12 : 13,
      color: theme.colorScheme.onSurface,
      backgroundColor:
          theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
    ),
    codeblockDecoration: const BoxDecoration(),
    codeblockPadding: EdgeInsets.zero,
    tableColumnWidth: const IntrinsicColumnWidth(),
    tableScrollbarThumbVisibility: true,
    tableHead: theme.textTheme.bodySmall?.copyWith(
      fontWeight: FontWeight.w600,
    ),
    tableBody: theme.textTheme.bodySmall,
    tableHeadCellsDecoration: BoxDecoration(
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
    ),
    tableCellsPadding: const EdgeInsets.symmetric(
      horizontal: 10,
      vertical: 6,
    ),
    tableBorder: TableBorder.all(
      color: theme.colorScheme.outlineVariant.withValues(alpha: 0.7),
      width: 0.8,
      borderRadius: BorderRadius.circular(8),
    ),
  );
}

/// 轻量多语言词法高亮配色方案（自适应亮/暗色主题）。
class CodeHighlightPalette {
  final Color plain;
  final Color keyword;
  final Color string;
  final Color comment;
  final Color number;
  final Color typeOrAnnotation;
  final Color operatorOrVar;
  final Color diffAdd;
  final Color diffDel;

  const CodeHighlightPalette({
    required this.plain,
    required this.keyword,
    required this.string,
    required this.comment,
    required this.number,
    required this.typeOrAnnotation,
    required this.operatorOrVar,
    required this.diffAdd,
    required this.diffDel,
  });

  factory CodeHighlightPalette.of(ThemeData theme) {
    final isDark = theme.brightness == Brightness.dark;
    if (isDark) {
      return const CodeHighlightPalette(
        plain: Color(0xFFE2E8F0),
        keyword: Color(0xFFC084FC),
        string: Color(0xFF86EFAC),
        comment: Color(0xFF64748B),
        number: Color(0xFFFBBF24),
        typeOrAnnotation: Color(0xFF60A5FA),
        operatorOrVar: Color(0xFF38BDF8),
        diffAdd: Color(0xFF4ADE80),
        diffDel: Color(0xFFF87171),
      );
    }
    return const CodeHighlightPalette(
      plain: Color(0xFF1E293B),
      keyword: Color(0xFF7C3AED),
      string: Color(0xFF15803D),
      comment: Color(0xFF64748B),
      number: Color(0xFFB45309),
      typeOrAnnotation: Color(0xFF2563EB),
      operatorOrVar: Color(0xFF0284C7),
      diffAdd: Color(0xFF15803D),
      diffDel: Color(0xFFB91C1C),
    );
  }
}

/// 将代码文本按语言做轻量词法着色，生成可供 `SelectableText.rich` / `RichText` 使用的 `TextSpan`。
TextSpan buildHighlightedCodeSpan(
  String code, {
  required String language,
  required ThemeData theme,
  TextStyle? baseStyle,
}) {
  final palette = CodeHighlightPalette.of(theme);
  final effectiveStyle = (baseStyle ??
          TextStyle(
            fontFamily: AgyTheme.monoFont,
            fontFamilyFallback: AgyTheme.fontFallback,
            fontSize: 12.5,
            height: 1.45,
          ))
      .copyWith(color: palette.plain);

  // 超大文本直接回退纯文本，避免移动端正则扫描阻塞帧率。
  if (code.isEmpty || code.length > 20000) {
    return TextSpan(text: code, style: effectiveStyle);
  }

  final lang = language.trim().toLowerCase();
  if (lang == 'diff' || lang == 'patch') {
    return _highlightDiff(code, effectiveStyle, palette);
  }

  final hashCommentLangs = const {
    'sh',
    'bash',
    'zsh',
    'shell',
    'py',
    'python',
    'yaml',
    'yml',
    'toml',
    'ini',
    'conf',
    'rb',
    'ruby',
    'perl',
    'dockerfile',
    'makefile',
    'r',
  };
  final sqlCommentLangs = const {'sql', 'lua', 'haskell', 'hs'};
  final allowHashComment = hashCommentLangs.contains(lang) || lang == '代码';
  final allowDashComment = sqlCommentLangs.contains(lang);
  final allowSlashComment = !hashCommentLangs.contains(lang) || lang == '代码';

  final spans = <TextSpan>[];
  var i = 0;
  final n = code.length;
  var plainStart = 0;

  void flushPlain(int end) {
    if (end > plainStart) {
      spans.add(TextSpan(text: code.substring(plainStart, end)));
    }
  }

  while (i < n) {
    final ch = code[i];

    // 1) 行注释：// 或 # 或 --
    if (allowSlashComment &&
        ch == '/' &&
        i + 1 < n &&
        code[i + 1] == '/') {
      flushPlain(i);
      final end = code.indexOf('\n', i);
      final stop = end < 0 ? n : end;
      spans.add(TextSpan(
        text: code.substring(i, stop),
        style: TextStyle(color: palette.comment, fontStyle: FontStyle.italic),
      ));
      i = stop;
      plainStart = i;
      continue;
    }

    if (allowSlashComment &&
        ch == '/' &&
        i + 1 < n &&
        code[i + 1] == '*') {
      flushPlain(i);
      final end = code.indexOf('*/', i + 2);
      final stop = end < 0 ? n : end + 2;
      spans.add(TextSpan(
        text: code.substring(i, stop),
        style: TextStyle(color: palette.comment, fontStyle: FontStyle.italic),
      ));
      i = stop;
      plainStart = i;
      continue;
    }

    if (allowHashComment && ch == '#') {
      // 避开 CSS/HEX 颜色如 #fff / #1E293B（仅在行首或空白后按注释着色，或 Python/Shell 整段）
      final prevIsBoundary = i == 0 ||
          code[i - 1] == '\n' ||
          code[i - 1] == ' ' ||
          code[i - 1] == '\t';
      if (prevIsBoundary || lang != '代码') {
        flushPlain(i);
        final end = code.indexOf('\n', i);
        final stop = end < 0 ? n : end;
        spans.add(TextSpan(
          text: code.substring(i, stop),
          style: TextStyle(color: palette.comment, fontStyle: FontStyle.italic),
        ));
        i = stop;
        plainStart = i;
        continue;
      }
    }

    if (allowDashComment &&
        ch == '-' &&
        i + 1 < n &&
        code[i + 1] == '-') {
      flushPlain(i);
      final end = code.indexOf('\n', i);
      final stop = end < 0 ? n : end;
      spans.add(TextSpan(
        text: code.substring(i, stop),
        style: TextStyle(color: palette.comment, fontStyle: FontStyle.italic),
      ));
      i = stop;
      plainStart = i;
      continue;
    }

    // 2) 字符串字面量（支持三引号与转义符）
    if (ch == '"' || ch == '\'' || ch == '`') {
      flushPlain(i);
      final isTriple = i + 2 < n &&
          code[i + 1] == ch &&
          code[i + 2] == ch &&
          (ch == '"' || ch == '\'');
      var j = i + (isTriple ? 3 : 1);
      while (j < n) {
        final cj = code[j];
        if (cj == '\\' && j + 1 < n) {
          j += 2;
          continue;
        }
        if (isTriple) {
          if (j + 2 < n &&
              code[j] == ch &&
              code[j + 1] == ch &&
              code[j + 2] == ch) {
            j += 3;
            break;
          }
        } else {
          if (cj == ch) {
            j += 1;
            break;
          }
          if (cj == '\n' && ch != '`') {
            break;
          }
        }
        j++;
      }
      spans.add(TextSpan(
        text: code.substring(i, j),
        style: TextStyle(color: palette.string),
      ));
      i = j;
      plainStart = i;
      continue;
    }

    // 3) 注解 / 装饰器 / Shell 变量
    if ((ch == '@' || ch == r'$') &&
        i + 1 < n &&
        _isIdentStart(code.codeUnitAt(i + 1))) {
      flushPlain(i);
      var j = i + 2;
      while (j < n && _isIdentPart(code.codeUnitAt(j))) {
        j++;
      }
      spans.add(TextSpan(
        text: code.substring(i, j),
        style: TextStyle(
          color: ch == '@' ? palette.typeOrAnnotation : palette.operatorOrVar,
        ),
      ));
      i = j;
      plainStart = i;
      continue;
    }

    // 4) 数字字面量（十进制/十六进制/浮点）
    final cu = code.codeUnitAt(i);
    if (_isDigit(cu) && (i == 0 || !_isIdentPart(code.codeUnitAt(i - 1)))) {
      flushPlain(i);
      var j = i + 1;
      while (j < n) {
        final u = code.codeUnitAt(j);
        if (_isDigit(u) ||
            u == 0x2E || // .
            u == 0x5F || // _
            u == 0x78 || // x
            u == 0x58 || // X
            (u >= 0x61 && u <= 0x66) || // a-f
            (u >= 0x41 && u <= 0x46)) {
          j++;
        } else {
          break;
        }
      }
      spans.add(TextSpan(
        text: code.substring(i, j),
        style: TextStyle(color: palette.number),
      ));
      i = j;
      plainStart = i;
      continue;
    }

    // 5) 标识符与关键字 / 类型名
    if (_isIdentStart(cu)) {
      var j = i + 1;
      while (j < n && _isIdentPart(code.codeUnitAt(j))) {
        j++;
      }
      final word = code.substring(i, j);
      if (_codeKeywords.contains(word)) {
        flushPlain(i);
        spans.add(TextSpan(
          text: word,
          style: TextStyle(
            color: palette.keyword,
            fontWeight: FontWeight.w600,
          ),
        ));
        plainStart = j;
      } else if (_codeBuiltins.contains(word) || _isPascalCase(word)) {
        flushPlain(i);
        spans.add(TextSpan(
          text: word,
          style: TextStyle(color: palette.typeOrAnnotation),
        ));
        plainStart = j;
      }
      i = j;
      continue;
    }

    i++;
  }

  flushPlain(n);
  return TextSpan(style: effectiveStyle, children: spans);
}

TextSpan _highlightDiff(
  String code,
  TextStyle effectiveStyle,
  CodeHighlightPalette palette,
) {
  final lines = code.split('\n');
  final children = <TextSpan>[];
  for (var idx = 0; idx < lines.length; idx++) {
    final line = idx < lines.length - 1 ? '${lines[idx]}\n' : lines[idx];
    Color? color;
    if (line.startsWith('+') && !line.startsWith('+++')) {
      color = palette.diffAdd;
    } else if (line.startsWith('-') && !line.startsWith('---')) {
      color = palette.diffDel;
    } else if (line.startsWith('@@')) {
      color = palette.keyword;
    } else if (line.startsWith('diff ') ||
        line.startsWith('index ') ||
        line.startsWith('+++') ||
        line.startsWith('---')) {
      color = palette.comment;
    }
    children.add(TextSpan(
      text: line,
      style: color == null ? null : TextStyle(color: color),
    ));
  }
  return TextSpan(style: effectiveStyle, children: children);
}

bool _isDigit(int cu) => cu >= 0x30 && cu <= 0x39;
bool _isIdentStart(int cu) =>
    (cu >= 0x41 && cu <= 0x5A) || (cu >= 0x61 && cu <= 0x7A) || cu == 0x5F;
bool _isIdentPart(int cu) => _isIdentStart(cu) || _isDigit(cu);
bool _isPascalCase(String word) {
  if (word.length < 2) return false;
  final first = word.codeUnitAt(0);
  if (first < 0x41 || first > 0x5A) return false;
  for (var i = 1; i < word.length; i++) {
    final c = word.codeUnitAt(i);
    if (c >= 0x61 && c <= 0x7A) return true;
  }
  return false;
}

const Set<String> _codeKeywords = {
  // 通用控制流与声明
  'if', 'else', 'elif', 'for', 'while', 'do', 'switch', 'case', 'default',
  'break', 'continue', 'return', 'yield', 'throw', 'throws', 'try', 'catch',
  'finally', 'raise', 'except', 'with', 'as', 'in', 'is', 'not', 'and', 'or',
  'import', 'export', 'from', 'package', 'library', 'part', 'show', 'hide',
  'class', 'struct', 'enum', 'interface', 'mixin', 'extension', 'impl', 'trait',
  'extends', 'implements', 'abstract', 'sealed', 'final', 'const', 'static',
  'late', 'required', 'override', 'var', 'let', 'val', 'mut', 'fn', 'func',
  'function', 'def', 'async', 'await', 'new', 'this', 'super', 'self',
  'public', 'private', 'protected', 'internal', 'typedef', 'type', 'match',
  // Shell / SQL 常用关键字
  'then', 'fi', 'esac', 'done', 'local', 'readonly', 'exit', 'echo', 'cd',
  'grep', 'awk', 'sed', 'curl', 'git', 'flutter', 'dart', 'npm', 'python3',
  'SELECT', 'FROM', 'WHERE', 'INSERT', 'UPDATE', 'DELETE', 'JOIN', 'LEFT',
  'RIGHT', 'INNER', 'ORDER', 'GROUP', 'BY', 'LIMIT', 'AS', 'CREATE', 'TABLE',
  'ALTER', 'DROP', 'INDEX', 'VALUES', 'INTO', 'SET', 'AND', 'OR', 'NOT',
  'select', 'where', 'insert', 'update', 'delete', 'join', 'order',
  'group', 'limit', 'create', 'table', 'alter', 'drop', 'values', 'into',
};

const Set<String> _codeBuiltins = {
  'true', 'false', 'null', 'nil', 'None', 'True', 'False', 'undefined',
  'void', 'bool', 'int', 'double', 'num', 'String', 'List', 'Map', 'Set',
  'Future', 'Stream', 'Widget', 'State', 'BuildContext', 'dynamic', 'Object',
  'str', 'float', 'dict', 'list', 'tuple', 'boolean', 'number', 'string',
  'any', 'never', 'unknown', 'u8', 'u16', 'u32', 'u64', 'i32', 'i64', 'usize',
  'Result', 'Option', 'Some', 'Ok', 'Err', 'print', 'console',
};

/// 自定义 Markdown `pre` 代码块构建器：顶部显示语言徽标、行号开关与独立复制按钮，
/// 下方支持多语言轻量词法高亮与横向滑动。
class CodeBlockElementBuilder extends MarkdownElementBuilder {
  final bool hapticEnabled;
  final bool showLineNumbersByDefault;

  CodeBlockElementBuilder({
    this.hapticEnabled = false,
    this.showLineNumbersByDefault = false,
  });

  @override
  bool isBlockElement() => true;

  @override
  Widget? visitText(dynamic text, TextStyle? preferredStyle) {
    // 实际内容在 visitElementAfterWithContext 中统一构建，避免重复渲染。
    return const SizedBox.shrink();
  }

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    dynamic element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final language = _extractLanguage(element);
    var code = (element.textContent as String?) ?? '';
    if (code.endsWith('\n')) {
      code = code.substring(0, code.length - 1);
    }
    return HighlightedCodeCard(
      language: language,
      code: code,
      hapticEnabled: hapticEnabled,
      initialShowLineNumbers: showLineNumbersByDefault,
    );
  }

  String _extractLanguage(dynamic element) {
    final children = element.children as List<dynamic>?;
    if (children != null) {
      for (final child in children) {
        if (child?.tag == 'code') {
          final attrs = child.attributes as Map<String, String>?;
          final cls = attrs?['class'] ?? '';
          for (final part in cls.split(' ')) {
            if (part.startsWith('language-') && part.length > 9) {
              return part.substring(9);
            }
          }
        }
      }
    }
    return '代码';
  }
}

/// 独立可复用的词法高亮代码块卡片（带语言徽标、行号开关与一键复制）。
class HighlightedCodeCard extends StatefulWidget {
  final String language;
  final String code;
  final bool hapticEnabled;
  final bool initialShowLineNumbers;

  const HighlightedCodeCard({
    super.key,
    required this.language,
    required this.code,
    this.hapticEnabled = false,
    this.initialShowLineNumbers = false,
  });

  @override
  State<HighlightedCodeCard> createState() => _HighlightedCodeCardState();
}

class _HighlightedCodeCardState extends State<HighlightedCodeCard> {
  late bool _showLineNumbers = widget.initialShowLineNumbers;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF0D0F14) : const Color(0xFFF3F4F6);
    final headerBg = isDark ? const Color(0xFF151922) : const Color(0xFFE5E7EB);
    final borderColor = theme.colorScheme.outlineVariant.withValues(alpha: 0.55);
    final lineCount =
        widget.code.isEmpty ? 1 : widget.code.split('\n').length;

    final codeStyle = TextStyle(
      fontFamily: AgyTheme.monoFont,
      fontFamilyFallback: AgyTheme.fontFallback,
      fontSize: 12.5,
      height: 1.45,
    );
    final highlightedSpan = buildHighlightedCodeSpan(
      widget.code,
      language: widget.language,
      theme: theme,
      baseStyle: codeStyle,
    );

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor, width: 0.7),
      ),
      clipBehavior: Clip.hardEdge,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: headerBg,
              border: Border(bottom: BorderSide(color: borderColor, width: 0.5)),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.code_rounded,
                        size: 13,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        widget.language,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontFamily: AgyTheme.monoFont,
                          fontFamilyFallback: AgyTheme.fontFallback,
                          fontWeight: FontWeight.w700,
                          fontSize: 11,
                          color: theme.colorScheme.primary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '$lineCount 行',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant
                          .withValues(alpha: 0.78),
                      fontSize: 10.5,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () {
                    if (widget.hapticEnabled) {
                      HapticFeedback.selectionClick();
                    }
                    setState(() => _showLineNumbers = !_showLineNumbers);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: _showLineNumbers
                        ? BoxDecoration(
                            color: theme.colorScheme.primary
                                .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(5),
                          )
                        : null,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.format_list_numbered_rounded,
                          size: 13,
                          color: _showLineNumbers
                              ? theme.colorScheme.primary
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          '行号',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: _showLineNumbers
                                ? theme.colorScheme.primary
                                : theme.colorScheme.onSurfaceVariant,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () {
                    if (widget.hapticEnabled) {
                      HapticFeedback.selectionClick();
                    }
                    Clipboard.setData(ClipboardData(text: widget.code));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('已复制代码块'),
                        duration: Duration(seconds: 1),
                      ),
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.copy_rounded,
                          size: 13,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          '复制',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(10),
            child: _showLineNumbers
                ? _CodeWithLineNumbers(
                    lineCount: lineCount,
                    highlightedSpan: highlightedSpan,
                    codeStyle: codeStyle,
                    gutterColor: theme.colorScheme.onSurfaceVariant
                        .withValues(alpha: 0.5),
                    dividerColor: borderColor,
                  )
                : SelectableText.rich(highlightedSpan),
          ),
        ],
      ),
    );
  }
}

class _CodeWithLineNumbers extends StatelessWidget {
  final int lineCount;
  final TextSpan highlightedSpan;
  final TextStyle codeStyle;
  final Color gutterColor;
  final Color dividerColor;

  const _CodeWithLineNumbers({
    required this.lineCount,
    required this.highlightedSpan,
    required this.codeStyle,
    required this.gutterColor,
    required this.dividerColor,
  });

  @override
  Widget build(BuildContext context) {
    final widthDigits = lineCount.toString().length;
    final gutterText = List.generate(
      lineCount,
      (i) => (i + 1).toString().padLeft(widthDigits),
    ).join('\n');

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            gutterText,
            textAlign: TextAlign.right,
            style: codeStyle.copyWith(color: gutterColor),
          ),
          Container(
            width: 0.8,
            margin: const EdgeInsets.symmetric(horizontal: 8),
            color: dividerColor,
          ),
          SelectableText.rich(highlightedSpan),
        ],
      ),
    );
  }
}

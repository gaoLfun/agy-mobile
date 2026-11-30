import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'code_block_builder.dart';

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

/// 代码卡片与全屏页共用的紧凑头部操作按钮（支持选中高亮态）。
class CodeHeaderActionChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  const CodeHeaderActionChip({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fgColor = active
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurfaceVariant;
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: active
            ? BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(5),
              )
            : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13, color: fgColor),
            const SizedBox(width: 3),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: fgColor,
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 带左侧固定行号栏的代码文本视图（供内联卡片与全屏横向滚动模式复用）。
class CodeWithLineNumbers extends StatelessWidget {
  final int lineCount;
  final TextSpan highlightedSpan;
  final TextStyle codeStyle;
  final Color gutterColor;
  final Color dividerColor;

  const CodeWithLineNumbers({
    super.key,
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

/// 弹出代码全屏查看页（支持横向滚动、自动换行切换、行号切换与一键复制）。
void showFullscreenCodeSheet({
  required BuildContext context,
  required String language,
  required String code,
  bool hapticEnabled = false,
  bool initialShowLineNumbers = true,
}) {
  showDialog<void>(
    context: context,
    useSafeArea: false,
    builder: (_) => Dialog.fullscreen(
      child: FullscreenCodeSheet(
        language: language,
        code: code,
        hapticEnabled: hapticEnabled,
        initialShowLineNumbers: initialShowLineNumbers,
      ),
    ),
  );
}

/// 全屏代码块查看页：适配手机窄屏，支持横向滚动 / 自动换行 / 行号 / 一键复制。
class FullscreenCodeSheet extends StatefulWidget {
  final String language;
  final String code;
  final bool hapticEnabled;
  final bool initialShowLineNumbers;

  const FullscreenCodeSheet({
    super.key,
    required this.language,
    required this.code,
    this.hapticEnabled = false,
    this.initialShowLineNumbers = true,
  });

  @override
  State<FullscreenCodeSheet> createState() => _FullscreenCodeSheetState();
}

class _FullscreenCodeSheetState extends State<FullscreenCodeSheet> {
  late bool _showLineNumbers = widget.initialShowLineNumbers;
  bool _softWrap = false;

  /// 将已着色的扁平 `TextSpan` 树按换行符切分为逐行 Span，保证软换行时行号严格对齐。
  List<TextSpan> _splitHighlightedSpanByLine(
    TextSpan root,
    TextStyle baseStyle,
  ) {
    final children = root.children;
    if (children == null || children.isEmpty) {
      return [
        for (final line in (root.text ?? '').split('\n'))
          TextSpan(text: line, style: baseStyle),
      ];
    }
    final lines = <List<InlineSpan>>[<InlineSpan>[]];
    for (final child in children) {
      if (child is! TextSpan) continue;
      final text = child.text ?? '';
      final parts = text.split('\n');
      for (var i = 0; i < parts.length; i++) {
        if (parts[i].isNotEmpty) {
          lines.last.add(TextSpan(text: parts[i], style: child.style));
        }
        if (i < parts.length - 1) {
          lines.add(<InlineSpan>[]);
        }
      }
    }
    return [
      for (final lineChildren in lines)
        TextSpan(
          style: baseStyle,
          children: lineChildren.isEmpty
              ? const [TextSpan(text: '')]
              : lineChildren,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF0D0F14) : const Color(0xFFF8FAFC);
    final headerBg = isDark ? const Color(0xFF151922) : const Color(0xFFEFF2F6);
    final borderColor = theme.colorScheme.outlineVariant.withValues(alpha: 0.6);
    final lineCount =
        widget.code.isEmpty ? 1 : widget.code.split('\n').length;
    final codeStyle = TextStyle(
      fontFamily: AgyTheme.monoFont,
      fontFamilyFallback: AgyTheme.fontFallback,
      fontSize: 13,
      height: 1.5,
    );
    final highlightedSpan = buildHighlightedCodeSpan(
      widget.code,
      language: widget.language,
      theme: theme,
      baseStyle: codeStyle,
    );

    return Scaffold(
      backgroundColor: bgColor,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
              decoration: BoxDecoration(
                color: headerBg,
                border: Border(bottom: BorderSide(color: borderColor, width: 0.7)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primary
                                  .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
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
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '$lineCount 行',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant
                                .withValues(alpha: 0.8),
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                  CodeHeaderActionChip(
                    icon: Icons.wrap_text_rounded,
                    label: '换行',
                    active: _softWrap,
                    onTap: () {
                      if (widget.hapticEnabled) {
                        HapticFeedback.selectionClick();
                      }
                      setState(() => _softWrap = !_softWrap);
                    },
                  ),
                  const SizedBox(width: 2),
                  CodeHeaderActionChip(
                    icon: Icons.format_list_numbered_rounded,
                    label: '行号',
                    active: _showLineNumbers,
                    onTap: () {
                      if (widget.hapticEnabled) {
                        HapticFeedback.selectionClick();
                      }
                      setState(() => _showLineNumbers = !_showLineNumbers);
                    },
                  ),
                  const SizedBox(width: 2),
                  Builder(
                    builder: (innerCtx) => CodeHeaderActionChip(
                      icon: Icons.copy_rounded,
                      label: '复制',
                      onTap: () {
                        if (widget.hapticEnabled) {
                          HapticFeedback.selectionClick();
                        }
                        Clipboard.setData(ClipboardData(text: widget.code));
                        ScaffoldMessenger.of(innerCtx).showSnackBar(
                          const SnackBar(
                            content: Text('已复制代码块'),
                            duration: Duration(seconds: 1),
                          ),
                        );
                      },
                    ),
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
            Expanded(
              child: _buildBody(
                theme: theme,
                borderColor: borderColor,
                lineCount: lineCount,
                codeStyle: codeStyle,
                highlightedSpan: highlightedSpan,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody({
    required ThemeData theme,
    required Color borderColor,
    required int lineCount,
    required TextStyle codeStyle,
    required TextSpan highlightedSpan,
  }) {
    final gutterColor =
        theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.52);

    if (!_softWrap) {
      return Scrollbar(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(14),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: _showLineNumbers
                ? CodeWithLineNumbers(
                    lineCount: lineCount,
                    highlightedSpan: highlightedSpan,
                    codeStyle: codeStyle,
                    gutterColor: gutterColor,
                    dividerColor: borderColor,
                  )
                : SelectableText.rich(highlightedSpan),
          ),
        ),
      );
    }

    if (!_showLineNumbers) {
      return Scrollbar(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(14),
          child: SelectableText.rich(highlightedSpan),
        ),
      );
    }

    // 软换行 + 行号模式：按逻辑行逐行渲染并保留跨行自由划词选中。
    final lineSpans = _splitHighlightedSpanByLine(
      highlightedSpan,
      codeStyle.copyWith(color: CodeHighlightPalette.of(theme).plain),
    );
    final digits = lineSpans.length.toString().length;
    final gutterWidth = (digits * 8.5 + 10).clamp(24.0, 64.0);

    return SelectionArea(
      child: ListView.builder(
        padding: const EdgeInsets.all(14),
        itemCount: lineSpans.length,
        itemBuilder: (_, idx) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: gutterWidth,
              child: Text(
                '${idx + 1}',
                textAlign: TextAlign.right,
                style: codeStyle.copyWith(color: gutterColor),
              ),
            ),
            Container(
              width: 0.8,
              height: 19.5,
              margin: const EdgeInsets.symmetric(horizontal: 8),
              color: borderColor,
            ),
            Expanded(
              child: Text.rich(lineSpans[idx]),
            ),
          ],
        ),
      ),
    );
  }
}

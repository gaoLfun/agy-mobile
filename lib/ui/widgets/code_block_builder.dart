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

/// 自定义 Markdown `pre` 代码块构建器：顶部显示语言标签与独立复制按钮，下方支持横向滑动。
class CodeBlockElementBuilder extends MarkdownElementBuilder {
  final bool hapticEnabled;

  CodeBlockElementBuilder({this.hapticEnabled = false});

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
    return _CodeBlockCard(
      language: language,
      code: code,
      hapticEnabled: hapticEnabled,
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

class _CodeBlockCard extends StatelessWidget {
  final String language;
  final String code;
  final bool hapticEnabled;

  const _CodeBlockCard({
    required this.language,
    required this.code,
    this.hapticEnabled = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF0D0F14) : const Color(0xFFF3F4F6);
    final headerBg = isDark ? const Color(0xFF151922) : const Color(0xFFE5E7EB);
    final borderColor = theme.colorScheme.outlineVariant.withValues(alpha: 0.55);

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
                Icon(
                  Icons.code_rounded,
                  size: 14,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    language,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontFamily: AgyTheme.monoFont,
                      fontFamilyFallback: AgyTheme.fontFallback,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () {
                    if (hapticEnabled) {
                      HapticFeedback.selectionClick();
                    }
                    Clipboard.setData(ClipboardData(text: code));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('已复制代码块'),
                        duration: Duration(seconds: 1),
                      ),
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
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
            child: SelectableText(
              code,
              style: TextStyle(
                fontFamily: AgyTheme.monoFont,
                fontFamilyFallback: AgyTheme.fontFallback,
                fontSize: 12.5,
                height: 1.45,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

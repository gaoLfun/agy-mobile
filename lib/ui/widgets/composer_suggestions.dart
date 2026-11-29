import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';

/// 识别行首或正文空格后的 `/query` 命令/技能提及（前缀优先，内置命令与技能统一联想）。
List<SlashCommandOption> matchSlashSuggestions(
  String rawInput,
  List<SlashCommandOption> all, {
  int? cursorOffset,
}) {
  if (all.isEmpty) return const [];
  final end = _safeCursor(rawInput, cursorOffset);
  final before = rawInput.substring(0, end);
  final match = RegExp(r'(?:^|\s)/([^\s/]*)$').firstMatch(before);
  if (match == null) return const [];
  final q = (match.group(1) ?? '').trim().toLowerCase();
  if (q.isEmpty) {
    return all.take(6).toList(growable: false);
  }
  final prefix = <SlashCommandOption>[];
  final contains = <SlashCommandOption>[];
  for (final cmd in all) {
    final name = cmd.name.toLowerCase();
    if (name.startsWith(q)) {
      prefix.add(cmd);
    } else if (name.contains(q) || cmd.description.toLowerCase().contains(q)) {
      contains.add(cmd);
    }
  }
  return [...prefix, ...contains].take(6).toList(growable: false);
}

/// 将光标处（或行首）的 `/xxx` 替换为 `/name `，保留正文前后内容并返回新光标位置。
({String text, int cursorOffset}) applySlashSuggestionWithCursor(
  String rawInput,
  String commandName, {
  int? cursorOffset,
}) {
  final end = _safeCursor(rawInput, cursorOffset);
  final before = rawInput.substring(0, end);
  final after = rawInput.substring(end);
  final match = RegExp(r'(^|\s)/([^\s/]*)$').firstMatch(before);
  if (match == null) {
    final head = '/$commandName ';
    return (text: '$head$rawInput', cursorOffset: head.length);
  }
  final leadingSpace = match.group(1) ?? '';
  final prefix = before.substring(0, match.start);
  final replacedHead = '$prefix$leadingSpace/$commandName ';
  return (text: '$replacedHead$after', cursorOffset: replacedHead.length);
}

int _safeCursor(String rawInput, int? cursorOffset) {
  if (cursorOffset == null || cursorOffset < 0 || cursorOffset > rawInput.length) {
    return rawInput.length;
  }
  return cursorOffset;
}

/// 提取光标之前正在输入的 `@query` 关键词；不在 `@` 上下文或命中邮箱时返回 null。
String? extractAtQuery(String rawInput, {int? cursorOffset}) {
  final end = _safeCursor(rawInput, cursorOffset);
  final before = rawInput.substring(0, end);
  final match = RegExp(r'(?:^|\s)@([^\s@]*)$').firstMatch(before);
  if (match == null) return null;
  return (match.group(1) ?? '').trim();
}

/// 识别光标处（或末尾）的 `@xxx` 文件提及并做模糊匹配（文件名优先，最多返回 6 条）。
List<String> matchAtFileSuggestions(
  String rawInput,
  List<String> allFiles, {
  int? cursorOffset,
}) {
  if (allFiles.isEmpty) return const [];
  final rawQ = extractAtQuery(rawInput, cursorOffset: cursorOffset);
  if (rawQ == null) return const [];
  final q = rawQ.toLowerCase();
  if (q.isEmpty) {
    return allFiles.take(6).toList(growable: false);
  }
  final basePrefix = <String>[];
  final baseContains = <String>[];
  final pathContains = <String>[];
  for (final f in allFiles) {
    final lower = f.toLowerCase();
    final base = lower.contains('/') ? lower.split('/').last : lower;
    if (base.startsWith(q)) {
      basePrefix.add(f);
    } else if (base.contains(q)) {
      baseContains.add(f);
    } else if (lower.contains(q)) {
      pathContains.add(f);
    }
  }
  return [...basePrefix, ...baseContains, ...pathContains]
      .take(6)
      .toList(growable: false);
}

/// 将光标处（或末尾）的 `@xxx` 替换为 `@path `，保留前后文并返回新光标位置。
({String text, int cursorOffset}) applyAtFileSuggestionWithCursor(
  String rawInput,
  String filePath, {
  int? cursorOffset,
}) {
  final end = _safeCursor(rawInput, cursorOffset);
  final before = rawInput.substring(0, end);
  final after = rawInput.substring(end);
  final match = RegExp(r'(^|\s)@([^\s@]*)$').firstMatch(before);
  if (match == null) {
    final inserted = before.trim().isEmpty
        ? '@$filePath '
        : '${before.trimRight()} @$filePath ';
    final nextText = '$inserted$after';
    return (text: nextText, cursorOffset: inserted.length);
  }
  final leadingSpace = match.group(1) ?? '';
  final prefix = before.substring(0, match.start);
  final replacedHead = '$prefix$leadingSpace@$filePath ';
  return (text: '$replacedHead$after', cursorOffset: replacedHead.length);
}

/// 兼容便捷方法：仅返回替换后的完整文本。
String applyAtFileSuggestion(
  String rawInput,
  String filePath, {
  int? cursorOffset,
}) =>
    applyAtFileSuggestionWithCursor(
      rawInput,
      filePath,
      cursorOffset: cursorOffset,
    ).text;

class AtFileSuggestPanel extends StatelessWidget {
  final List<String> files;
  final ValueChanged<String> onSelect;

  const AtFileSuggestPanel({
    super.key,
    required this.files,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      constraints: const BoxConstraints(maxHeight: 196),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: ListView.separated(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 4),
        itemCount: files.length,
        separatorBuilder: (_, _) => Divider(
          height: 1,
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
        ),
        itemBuilder: (_, idx) {
          final filePath = files[idx];
          return InkWell(
            onTap: () => onSelect(filePath),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Icon(
                    Icons.description_outlined,
                    size: 15,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      filePath,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w500,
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

class SlashSuggestPanel extends StatelessWidget {
  final List<SlashCommandOption> commands;
  final ValueChanged<SlashCommandOption> onSelect;

  const SlashSuggestPanel({
    super.key,
    required this.commands,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      constraints: const BoxConstraints(maxHeight: 196),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: ListView.separated(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 4),
        itemCount: commands.length,
        separatorBuilder: (_, _) => Divider(
          height: 1,
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
        ),
        itemBuilder: (_, idx) {
          final cmd = commands[idx];
          return InkWell(
            onTap: () => onSelect(cmd),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: (cmd.isBuiltIn
                              ? theme.colorScheme.primary
                              : theme.colorScheme.tertiary)
                          .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      cmd.isBuiltIn ? '命令' : '技能',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: cmd.isBuiltIn
                            ? theme.colorScheme.primary
                            : theme.colorScheme.tertiary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 148),
                    child: Text(
                      '/${cmd.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (cmd.description.trim().isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        cmd.description.trim(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

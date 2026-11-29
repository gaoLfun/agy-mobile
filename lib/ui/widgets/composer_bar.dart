import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../../core/app_controller.dart';
import 'expanded_composer_sheet.dart';
import 'message_bubble.dart';

/// 聊天底部输入栏与横滑快捷胶囊条。
class ComposerBar extends StatelessWidget {
  final AppController controller;
  final TextEditingController inputController;
  final FocusNode? inputFocusNode;
  final List<ChatImageAttachment> pendingImages;
  final List<ChatFileAttachment> pendingFiles;
  final ValueChanged<int> onRemoveImage;
  final ValueChanged<int>? onRemoveFile;
  final VoidCallback onPickImage;
  final VoidCallback? onExpandInput;
  final VoidCallback? onApplyCompact;
  final ValueChanged<SlashCommandOption>? onSelectSlashCommand;
  final ValueChanged<String>? onSelectAtFile;
  final bool isVoiceListening;
  final VoidCallback? onToggleVoice;
  final VoidCallback onSend;
  final VoidCallback onCancel;
  final VoidCallback onTapModel;
  final VoidCallback onTapThought;
  final VoidCallback onTapMode;
  final VoidCallback onTapAllCommands;
  final VoidCallback onTapQuickPrompts;
  final ValueChanged<String> onInputChanged;

  const ComposerBar({
    super.key,
    required this.controller,
    required this.inputController,
    this.inputFocusNode,
    required this.pendingImages,
    this.pendingFiles = const [],
    required this.onRemoveImage,
    this.onRemoveFile,
    required this.onPickImage,
    this.onExpandInput,
    this.onApplyCompact,
    this.onSelectSlashCommand,
    this.onSelectAtFile,
    this.isVoiceListening = false,
    this.onToggleVoice,
    required this.onSend,
    required this.onCancel,
    required this.onTapModel,
    required this.onTapThought,
    required this.onTapMode,
    required this.onTapAllCommands,
    required this.onTapQuickPrompts,
    required this.onInputChanged,
  });

  void _confirmCompact(BuildContext context, int pct) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('压缩对话上下文'),
        content: Text(
          '当前上下文占用约 $pct%（${controller.activeContextTokens} / '
          '${controller.activeContextLimit} tokens）。\n是否在输入框填入 /compact 命令？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              onApplyCompact?.call();
            },
            child: const Text('填入 /compact'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final queued = controller.queuedPrompts;
    final thoughtLabel = controller.currentThoughtLevel != null
        ? '深度: ${controller.currentThoughtLabel}'
        : '思考深度';
    final hasContext = controller.activeContextTokens > 0;
    final contextRatio = controller.activeContextRatio;
    final contextPct = (contextRatio * 100).round().clamp(0, 100);
    final isHighContext = contextRatio >= 0.75;
    final isCriticalContext = contextRatio >= 0.90;
    final contextAccent = isCriticalContext
        ? theme.colorScheme.error
        : (isHighContext
            ? (isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309))
            : null);
    final contextBg = isCriticalContext
        ? theme.colorScheme.errorContainer.withValues(alpha: 0.75)
        : (isHighContext
            ? const Color(0xFFF59E0B).withValues(alpha: isDark ? 0.22 : 0.16)
            : null);

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141821) : Colors.white,
        border: Border(
          top: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.65),
            width: 0.6,
          ),
        ),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 12,
                  offset: const Offset(0, -2),
                ),
              ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (queued.isNotEmpty) ...[
                QueuedPromptsStrip(
                  items: queued,
                  onRemove: controller.removeQueuedPrompt,
                ),
                const SizedBox(height: 6),
              ],
              if (onSelectSlashCommand != null || onSelectAtFile != null)
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: inputController,
                  builder: (context, value, _) {
                    if (onSelectSlashCommand != null) {
                      final matches = matchSlashSuggestions(
                        value.text,
                        controller.slashCommands,
                      );
                      if (matches.isNotEmpty) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: _SlashSuggestPanel(
                            commands: matches,
                            onSelect: onSelectSlashCommand!,
                          ),
                        );
                      }
                    }
                    if (onSelectAtFile != null) {
                      final fileHits = matchAtFileSuggestions(
                        value.text,
                        controller.workspaceFiles,
                      );
                      if (fileHits.isNotEmpty) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: _AtFileSuggestPanel(
                            files: fileHits,
                            onSelect: onSelectAtFile!,
                          ),
                        );
                      }
                    }
                    return const SizedBox.shrink();
                  },
                ),
              SizedBox(
                height: 32,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    if (hasContext) ...[
                      QuickChip(
                        icon: Icons.data_usage_rounded,
                        label: '上下文 $contextPct%',
                        accentColor: contextAccent,
                        backgroundColor: contextBg,
                        onTap: () => _confirmCompact(context, contextPct),
                      ),
                      const SizedBox(width: 5),
                    ],
                    QuickChip(
                      icon: Icons.auto_awesome_outlined,
                      label: controller.currentModelLabel,
                      onTap: onTapModel,
                    ),
                    const SizedBox(width: 5),
                    QuickChip(
                      icon: Icons.psychology_outlined,
                      label: thoughtLabel,
                      onTap: onTapThought,
                    ),
                    const SizedBox(width: 5),
                    QuickChip(
                      icon: Icons.tune_rounded,
                      label: controller.currentModeLabel,
                      onTap: onTapMode,
                    ),
                    const SizedBox(width: 5),
                    QuickChip(
                      icon: Icons.terminal_rounded,
                      label: '全部命令',
                      onTap: onTapAllCommands,
                    ),
                    const SizedBox(width: 5),
                    QuickChip(
                      icon: Icons.chat_bubble_outline_rounded,
                      label: '常用语',
                      onTap: onTapQuickPrompts,
                    ),
                  ],
                ),
              ),
              if (pendingImages.isNotEmpty) ...[
                const SizedBox(height: 6),
                SizedBox(
                  height: 54,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: pendingImages.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 6),
                    itemBuilder: (_, idx) {
                      final img = pendingImages[idx];
                      final bytes = img.decodedBytes;
                      return Stack(
                        children: [
                          if (bytes == null)
                            Container(
                              width: 54,
                              height: 54,
                              decoration: BoxDecoration(
                                color: theme.colorScheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(
                                Icons.broken_image_outlined,
                                size: 22,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            )
                          else
                            GestureDetector(
                              onTap: () => showFullscreenImagePreview(
                                context,
                                bytes,
                                title: img.name,
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.memory(
                                  bytes,
                                  width: 54,
                                  height: 54,
                                  fit: BoxFit.cover,
                                ),
                              ),
                            ),
                          Positioned(
                            right: 0,
                            top: 0,
                            child: GestureDetector(
                              onTap: () => onRemoveImage(idx),
                              child: Container(
                                decoration: const BoxDecoration(
                                  color: Colors.black54,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.close,
                                  size: 16,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
              if (pendingFiles.isNotEmpty) ...[
                const SizedBox(height: 6),
                SizedBox(
                  height: 36,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: pendingFiles.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 6),
                    itemBuilder: (_, idx) {
                      final f = pendingFiles[idx];
                      return Container(
                        padding: const EdgeInsets.fromLTRB(8, 0, 4, 0),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primaryContainer
                              .withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: theme.colorScheme.primary
                                .withValues(alpha: 0.3),
                            width: 0.7,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.insert_drive_file_outlined,
                              size: 15,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(width: 5),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 160),
                              child: Text(
                                '${f.name} (${f.sizeLabel})',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            if (onRemoveFile != null) ...[
                              const SizedBox(width: 2),
                              GestureDetector(
                                onTap: () => onRemoveFile!(idx),
                                child: const Padding(
                                  padding: EdgeInsets.all(4),
                                  child: Icon(Icons.close_rounded, size: 15),
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  SizedBox(
                    width: 34,
                    height: 40,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      tooltip: '附加图片',
                      icon: const Icon(Icons.attach_file_rounded, size: 20),
                      onPressed: onPickImage,
                    ),
                  ),
                  if (onToggleVoice != null)
                    SizedBox(
                      width: 32,
                      height: 40,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        tooltip: isVoiceListening ? '停止语音听写' : '语音输入',
                        icon: Icon(
                          isVoiceListening
                              ? Icons.mic_rounded
                              : Icons.mic_none_rounded,
                          size: 20,
                          color: isVoiceListening
                              ? theme.colorScheme.error
                              : null,
                        ),
                        onPressed: onToggleVoice,
                      ),
                    ),
                  if (onExpandInput != null)
                    SizedBox(
                      width: 32,
                      height: 40,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        tooltip: '全屏编辑',
                        icon: const Icon(Icons.open_in_full_rounded, size: 17),
                        onPressed: onExpandInput,
                      ),
                    ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: TextField(
                      controller: inputController,
                      focusNode: inputFocusNode,
                      minLines: 1,
                      maxLines: 5,
                      textInputAction: TextInputAction.newline,
                      decoration: const InputDecoration(
                        hintText: '输入指令，/ 或 @…',
                        hintMaxLines: 1,
                        isDense: true,
                      ),
                      onChanged: onInputChanged,
                    ),
                  ),
                  const SizedBox(width: 6),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: inputController,
                    builder: (context, value, _) {
                      final hasContent = value.text.trim().isNotEmpty ||
                          pendingImages.isNotEmpty ||
                          pendingFiles.isNotEmpty;
                      if (controller.isSending) {
                        return Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (hasContent && controller.isConnected) ...[
                              SizedBox(
                                width: 38,
                                height: 38,
                                child: IconButton.filledTonal(
                                  padding: EdgeInsets.zero,
                                  tooltip: '排队发送',
                                  onPressed: onSend,
                                  icon: const Icon(
                                    Icons.playlist_add_rounded,
                                    size: 20,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                            ],
                            SizedBox(
                              width: 38,
                              height: 38,
                              child: IconButton.filledTonal(
                                padding: EdgeInsets.zero,
                                tooltip: '停止生成',
                                style: IconButton.styleFrom(
                                  backgroundColor:
                                      theme.colorScheme.errorContainer,
                                  foregroundColor:
                                      theme.colorScheme.onErrorContainer,
                                ),
                                onPressed: onCancel,
                                icon: const Icon(Icons.stop_rounded, size: 20),
                              ),
                            ),
                          ],
                        );
                      }
                      return SizedBox(
                        width: 40,
                        height: 40,
                        child: IconButton.filled(
                          padding: EdgeInsets.zero,
                          tooltip: '发送',
                          onPressed:
                              (controller.isConnected && hasContent)
                                  ? onSend
                                  : null,
                          icon: const Icon(Icons.arrow_upward_rounded, size: 20),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 当输入框以 `/` 开头且未输入空格/换行时，返回匹配的斜杠命令联想（前缀优先）。
List<SlashCommandOption> matchSlashSuggestions(
  String rawInput,
  List<SlashCommandOption> all,
) {
  if (!rawInput.startsWith('/')) return const [];
  if (rawInput.contains(' ') || rawInput.contains('\n')) return const [];
  final q = rawInput.substring(1).trim().toLowerCase();
  if (q.isEmpty) {
    return all.take(5).toList(growable: false);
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
  return [...prefix, ...contains].take(5).toList(growable: false);
}

/// 识别输入框末尾 `@xxx` 文件提及并做模糊匹配（文件名优先，最多返回 6 条）。
List<String> matchAtFileSuggestions(String rawInput, List<String> allFiles) {
  if (allFiles.isEmpty) return const [];
  final match = RegExp(r'(?:^|\s)@([^\s@]*)$').firstMatch(rawInput);
  if (match == null) return const [];
  final q = (match.group(1) ?? '').trim().toLowerCase();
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

/// 将输入框末尾的 `@xxx` 替换为 `@path `，保留前文不变。
String applyAtFileSuggestion(String rawInput, String filePath) {
  final match = RegExp(r'(^|\s)@([^\s@]*)$').firstMatch(rawInput);
  if (match == null) {
    return rawInput.trim().isEmpty
        ? '@$filePath '
        : '${rawInput.trimRight()} @$filePath ';
  }
  final leadingSpace = match.group(1) ?? '';
  final prefix = rawInput.substring(0, match.start);
  return '$prefix$leadingSpace@$filePath ';
}

class _AtFileSuggestPanel extends StatelessWidget {
  final List<String> files;
  final ValueChanged<String> onSelect;

  const _AtFileSuggestPanel({required this.files, required this.onSelect});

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

class _SlashSuggestPanel extends StatelessWidget {
  final List<SlashCommandOption> commands;
  final ValueChanged<SlashCommandOption> onSelect;

  const _SlashSuggestPanel({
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
                  Text(
                    '/${cmd.name}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w600,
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

class QuickChip extends StatelessWidget {
  final IconData? icon;
  final String label;
  final Color? accentColor;
  final Color? backgroundColor;
  final VoidCallback onTap;

  const QuickChip({
    super.key,
    this.icon,
    required this.label,
    this.accentColor,
    this.backgroundColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = accentColor ?? theme.colorScheme.primary;
    final bg = backgroundColor ??
        theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.65);
    final borderColor = accentColor != null
        ? accentColor!.withValues(alpha: 0.55)
        : theme.colorScheme.outlineVariant.withValues(alpha: 0.5);
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: borderColor,
            width: accentColor != null ? 0.9 : 0.5,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: fg),
              const SizedBox(width: 4),
            ],
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 112),
              child: Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: accentColor,
                  fontWeight: accentColor != null ? FontWeight.w600 : null,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

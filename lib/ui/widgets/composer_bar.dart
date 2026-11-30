/// 聊天底部输入栏、离线待发折叠条与横滑快捷胶囊条组件。
library;

import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../../core/app_controller.dart';
import 'composer_suggestions.dart';
import 'expanded_composer_sheet.dart';
import 'media_preview_sheets.dart';
import 'smart_paste_chip.dart';

export 'composer_suggestions.dart';
export 'smart_paste_chip.dart';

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
  final VoidCallback? onTapContext;
  final ValueChanged<SlashCommandOption>? onSelectSlashCommand;
  final ValueChanged<String>? onSelectAtFile;
  final List<String>? atFileCandidates;
  final bool isVoiceListening;
  final VoidCallback? onToggleVoice;
  final VoidCallback onSend;
  final VoidCallback? onSteer;
  final VoidCallback onCancel;
  final VoidCallback onTapModel;
  final VoidCallback onTapThought;
  final VoidCallback onTapMode;
  final VoidCallback? onToggleAutoApprove;
  final VoidCallback onTapAllCommands;
  final VoidCallback onTapQuickPrompts;
  final ValueChanged<String> onInputChanged;
  final List<OutboxPromptItem> outboxItems;
  final ValueChanged<String>? onRemoveOutboxItem;
  final VoidCallback? onFlushOutbox;
  final ValueChanged<OutboxPromptItem>? onWithdrawOutboxItem;
  final ValueChanged<OutboxPromptItem>? onUndoRemoveOutboxItem;
  final List<SmartPasteSnippet> pendingPastes;
  final ValueChanged<SmartPasteSnippet>? onAddSmartPaste;
  final ValueChanged<String>? onRemoveSmartPaste;
  final ValueChanged<SmartPasteSnippet>? onRestoreSmartPaste;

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
    this.onTapContext,
    this.onSelectSlashCommand,
    this.onSelectAtFile,
    this.atFileCandidates,
    this.isVoiceListening = false,
    this.onToggleVoice,
    required this.onSend,
    this.onSteer,
    required this.onCancel,
    required this.onTapModel,
    required this.onTapThought,
    required this.onTapMode,
    this.onToggleAutoApprove,
    required this.onTapAllCommands,
    required this.onTapQuickPrompts,
    required this.onInputChanged,
    this.outboxItems = const [],
    this.onRemoveOutboxItem,
    this.onFlushOutbox,
    this.onWithdrawOutboxItem,
    this.onUndoRemoveOutboxItem,
    this.pendingPastes = const [],
    this.onAddSmartPaste,
    this.onRemoveSmartPaste,
    this.onRestoreSmartPaste,
  });

  bool _hasContentForText(String text) =>
      text.trim().isNotEmpty ||
      pendingImages.isNotEmpty ||
      pendingFiles.isNotEmpty ||
      pendingPastes.isNotEmpty;

  Widget _buildStopButton(ThemeData theme, {required bool compact}) {
    if (!compact) {
      return SizedBox(
        width: 38,
        height: 38,
        child: IconButton.filledTonal(
          padding: EdgeInsets.zero,
          tooltip: '停止生成',
          style: IconButton.styleFrom(
            backgroundColor: theme.colorScheme.errorContainer,
            foregroundColor: theme.colorScheme.onErrorContainer,
          ),
          onPressed: onCancel,
          icon: const Icon(Icons.stop_rounded, size: 20),
        ),
      );
    }
    return Tooltip(
      message: '停止生成',
      child: SizedBox(
        height: 32,
        child: FilledButton.tonalIcon(
          onPressed: onCancel,
          style: FilledButton.styleFrom(
            backgroundColor: theme.colorScheme.errorContainer,
            foregroundColor: theme.colorScheme.onErrorContainer,
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            visualDensity: VisualDensity.compact,
          ),
          icon: const Icon(Icons.stop_rounded, size: 16),
          label: const Text(
            '停止',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }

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
              if (outboxItems.isNotEmpty) ...[
                OutboxPromptsStrip(
                  items: outboxItems,
                  isConnected: controller.isConnected,
                  onRemove: onRemoveOutboxItem,
                  onFlush: onFlushOutbox,
                  onWithdrawItem: onWithdrawOutboxItem,
                  onUndoRemoveItem: onUndoRemoveOutboxItem,
                ),
                const SizedBox(height: 6),
              ],
              if (queued.isNotEmpty) ...[
                QueuedPromptsStrip(
                  items: queued,
                  onRemove: controller.removeQueuedPrompt,
                ),
                const SizedBox(height: 6),
              ],
              if (isVoiceListening && onToggleVoice != null) ...[
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: onToggleVoice,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.errorContainer
                          .withValues(alpha: 0.75),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: theme.colorScheme.error.withValues(alpha: 0.35),
                        width: 0.8,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.graphic_eq_rounded,
                          size: 16,
                          color: theme.colorScheme.error,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '正在中文端侧听写，轻触此处或麦克风完成',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onErrorContainer,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          '完成',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.error,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
              ],
              if (onSelectSlashCommand != null || onSelectAtFile != null)
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: inputController,
                  builder: (context, value, _) {
                    if (onSelectSlashCommand != null) {
                      final cursor = value.selection.isValid
                          ? value.selection.baseOffset
                          : value.text.length;
                      final matches = matchSlashSuggestions(
                        value.text,
                        controller.slashCommands,
                        cursorOffset: cursor,
                      );
                      if (matches.isNotEmpty) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: SlashSuggestPanel(
                            commands: matches,
                            onSelect: onSelectSlashCommand!,
                          ),
                        );
                      }
                    }
                    if (onSelectAtFile != null) {
                      final cursor = value.selection.isValid
                          ? value.selection.baseOffset
                          : value.text.length;
                      final pool = atFileCandidates ?? controller.workspaceFiles;
                      final fileHits = matchAtFileSuggestions(
                        value.text,
                        pool,
                        cursorOffset: cursor,
                      );
                      if (fileHits.isNotEmpty) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: AtFileSuggestPanel(
                            files: fileHits,
                            onSelect: onSelectAtFile!,
                          ),
                        );
                      }
                    }
                    return const SizedBox.shrink();
                  },
                ),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: inputController,
                builder: (context, value, child) {
                  final isolateStop =
                      controller.isSending && _hasContentForText(value.text);
                  if (!isolateStop) return child!;
                  return Row(
                    children: [
                      Expanded(child: child!),
                      const SizedBox(width: 6),
                      _buildStopButton(theme, compact: true),
                    ],
                  );
                },
                child: SizedBox(
                  height: 32,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      // 常驻环形进度「上下文/额度」胶囊，随时可点开查看上下文占用与官方剩余额度
                      QuickChip(
                        leading: SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(
                            value: hasContext ? contextRatio.clamp(0.04, 1.0) : 0.0,
                            strokeWidth: 2.2,
                            color: contextAccent ?? theme.colorScheme.primary,
                            backgroundColor: theme.colorScheme.outlineVariant
                                .withValues(alpha: 0.45),
                          ),
                        ),
                        label: hasContext ? '上下文 $contextPct%' : '上下文/额度',
                        accentColor: contextAccent,
                        backgroundColor: contextBg,
                        onTap: onTapContext ??
                            () => _confirmCompact(context, contextPct),
                      ),
                      const SizedBox(width: 5),
                      QuickChip(
                        icon: Icons.auto_awesome_outlined,
                        label: controller.currentModelLabel,
                        onTap: onTapModel,
                      ),
                      if (!(controller.availableModels.isNotEmpty &&
                          controller.availableThoughtLevels.isEmpty &&
                          controller.currentThoughtLevel == null)) ...[
                        const SizedBox(width: 5),
                        QuickChip(
                          icon: Icons.psychology_outlined,
                          label: thoughtLabel,
                          onTap: onTapThought,
                        ),
                      ],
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
                      if (onToggleAutoApprove != null &&
                          controller.activeSessionId != null) ...[
                        const SizedBox(width: 5),
                        QuickChip(
                          icon: controller.activeSessionAutoApprove
                              ? Icons.bolt_rounded
                              : Icons.shield_outlined,
                          label: controller.activeSessionAutoApprove
                              ? '免审中'
                              : '会话免审',
                          accentColor: controller.activeSessionAutoApprove
                              ? (isDark
                                  ? const Color(0xFFFBBF24)
                                  : const Color(0xFFB45309))
                              : null,
                          backgroundColor: controller.activeSessionAutoApprove
                              ? const Color(0xFFF59E0B).withValues(
                                  alpha: isDark ? 0.22 : 0.16,
                                )
                              : null,
                          onTap: onToggleAutoApprove!,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (pendingPastes.isNotEmpty) ...[
                const SizedBox(height: 6),
                SmartPasteChipsBar(
                  pastes: pendingPastes,
                  onRemove: (id) => onRemoveSmartPaste?.call(id),
                  onRestore: onRestoreSmartPaste,
                ),
              ],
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
                              behavior: HitTestBehavior.opaque,
                              onTap: () => onRemoveImage(idx),
                              child: Semantics(
                                button: true,
                                label: '移除待发图片',
                                child: SizedBox(
                                  width: 32,
                                  height: 32,
                                  child: Align(
                                    alignment: Alignment.topRight,
                                    child: Padding(
                                      padding: const EdgeInsets.all(3),
                                      child: Container(
                                        width: 18,
                                        height: 18,
                                        decoration: const BoxDecoration(
                                          color: Colors.black54,
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(
                                          Icons.close,
                                          size: 13,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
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
                      return GestureDetector(
                        onTap: () => showFileAttachmentPreviewSheet(context, f),
                        child: Container(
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
                      ),
                    );
                    },
                  ),
                ),
              ],
              if (!controller.isConnected &&
                  (pendingImages.isNotEmpty || pendingFiles.isNotEmpty)) ...[
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest
                        .withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.info_outline_rounded,
                        size: 14,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '当前离线，暂仅支持纯文本离线暂存',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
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
                    child: SmartPasteInputListener(
                      controller: inputController,
                      onAddSmartPaste: onAddSmartPaste,
                      onInputChanged: onInputChanged,
                      builder: (_, handleChanged) => TextField(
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
                        onChanged: handleChanged,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: inputController,
                    builder: (context, value, _) {
                      final hasText = value.text.trim().isNotEmpty;
                      final hasAttachments =
                          pendingImages.isNotEmpty || pendingFiles.isNotEmpty;
                      final hasPastes = pendingPastes.isNotEmpty;
                      final hasContent = hasText || hasAttachments || hasPastes;
                      if (controller.isSending) {
                        if (!hasContent) {
                          return _buildStopButton(theme, compact: false);
                        }
                        if (!controller.isConnected) {
                          return const SizedBox.shrink();
                        }
                        return Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (onSteer != null) ...[
                              SizedBox(
                                width: 36,
                                height: 38,
                                child: IconButton.filled(
                                  padding: EdgeInsets.zero,
                                  tooltip: '立即插话纠偏',
                                  onPressed: onSteer,
                                  icon: const Icon(
                                    Icons.bolt_rounded,
                                    size: 19,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                            ],
                            SizedBox(
                              width: 36,
                              height: 38,
                              child: IconButton.filledTonal(
                                padding: EdgeInsets.zero,
                                tooltip: '排队发送',
                                onPressed: onSend,
                                icon: const Icon(
                                  Icons.playlist_add_rounded,
                                  size: 19,
                                ),
                              ),
                            ),
                          ],
                        );
                      }
                      if (!controller.isConnected &&
                          (hasText || hasPastes) &&
                          !hasAttachments) {
                        return SizedBox(
                          width: 40,
                          height: 40,
                          child: IconButton.filledTonal(
                            padding: EdgeInsets.zero,
                            tooltip: '离线暂存待发',
                            onPressed: onSend,
                            icon: const Icon(
                              Icons.schedule_send_rounded,
                              size: 20,
                            ),
                          ),
                        );
                      }
                      return SizedBox(
                        width: 40,
                        height: 40,
                        child: IconButton.filled(
                          padding: EdgeInsets.zero,
                          tooltip: (!controller.isConnected && hasAttachments)
                              ? '暂仅支持纯文本离线暂存'
                              : '发送',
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

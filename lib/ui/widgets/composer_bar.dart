import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../../core/app_controller.dart';

/// 聊天底部输入栏与横滑快捷胶囊条。
class ComposerBar extends StatelessWidget {
  final AppController controller;
  final TextEditingController inputController;
  final List<ChatImageAttachment> pendingImages;
  final ValueChanged<int> onRemoveImage;
  final VoidCallback onPickImage;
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
    required this.pendingImages,
    required this.onRemoveImage,
    required this.onPickImage,
    required this.onSend,
    required this.onCancel,
    required this.onTapModel,
    required this.onTapThought,
    required this.onTapMode,
    required this.onTapAllCommands,
    required this.onTapQuickPrompts,
    required this.onInputChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final thoughtLabel = controller.currentThoughtLevel != null
        ? '深度: ${controller.currentThoughtLabel}'
        : '思考深度';

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF161920) : Colors.white,
        border: Border(
          top: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 32,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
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
                      return Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.memory(
                              base64Decode(img.base64Data),
                              width: 54,
                              height: 54,
                              fit: BoxFit.cover,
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
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  SizedBox(
                    width: 40,
                    height: 40,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      tooltip: '附加图片',
                      icon: const Icon(Icons.image_outlined, size: 22),
                      onPressed: onPickImage,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: TextField(
                      controller: inputController,
                      minLines: 1,
                      maxLines: 5,
                      textInputAction: TextInputAction.newline,
                      decoration: const InputDecoration(
                        hintText: '输入指令，切后台不刷新…',
                        isDense: true,
                      ),
                      onChanged: onInputChanged,
                    ),
                  ),
                  const SizedBox(width: 6),
                  SizedBox(
                    width: 40,
                    height: 40,
                    child: controller.isSending
                        ? IconButton.filledTonal(
                            padding: EdgeInsets.zero,
                            tooltip: '停止生成',
                            onPressed: onCancel,
                            icon: const Icon(Icons.stop_rounded, size: 20),
                          )
                        : IconButton.filled(
                            padding: EdgeInsets.zero,
                            tooltip: '发送',
                            onPressed: controller.isConnected ? onSend : null,
                            icon: const Icon(Icons.arrow_upward_rounded, size: 20),
                          ),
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

class QuickChip extends StatelessWidget {
  final IconData? icon;
  final String label;
  final VoidCallback onTap;

  const QuickChip({
    super.key,
    this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
            width: 0.5,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: theme.colorScheme.primary),
              const SizedBox(width: 4),
            ],
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 112),
              child: Text(
                label,
                style: theme.textTheme.labelSmall,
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

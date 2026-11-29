import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../theme.dart';

/// 嵌入式权限审批卡片（位于输入框正上方，不与 iOS 键盘打架、不遮挡上下文）。
class PermissionBanner extends StatelessWidget {
  final PermissionRequestItem request;
  final void Function(String? optionId) onAnswer;
  final bool hapticEnabled;
  final String? sourceSessionTitle;
  final VoidCallback? onJumpToSession;

  const PermissionBanner({
    super.key,
    required this.request,
    required this.onAnswer,
    this.hapticEnabled = false,
    this.sourceSessionTitle,
    this.onJumpToSession,
  });

  String _localizeOptionName(PermissionOptionItem opt) {
    switch (opt.kind) {
      case 'allow_once':
        return '允许一次';
      case 'allow_always':
        return '始终允许';
      case 'reject_once':
        return '拒绝';
      case 'reject_always':
        return '始终拒绝';
      default:
        return opt.name;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark
            ? theme.colorScheme.tertiaryContainer.withValues(alpha: 0.72)
            : theme.colorScheme.tertiaryContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: theme.colorScheme.tertiary.withValues(alpha: 0.45),
          width: 0.9,
        ),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: theme.colorScheme.tertiary.withValues(alpha: 0.08),
                  blurRadius: 10,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (sourceSessionTitle != null &&
              sourceSessionTitle!.trim().isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: theme.colorScheme.tertiary.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.swap_horiz_rounded,
                    size: 15,
                    color: theme.colorScheme.onTertiaryContainer,
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      '来自会话：${sourceSessionTitle!.trim()}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onTertiaryContainer,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (onJumpToSession != null) ...[
                    const SizedBox(width: 6),
                    TextButton(
                      onPressed: () {
                        if (hapticEnabled) {
                          HapticFeedback.selectionClick();
                        }
                        onJumpToSession!();
                      },
                      style: TextButton.styleFrom(
                        minimumSize: Size.zero,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                        foregroundColor: theme.colorScheme.primary,
                      ),
                      child: const Text(
                        '跳转查看',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
          Row(
            children: [
              Icon(
                request.isUserQuestion
                    ? Icons.quiz_outlined
                    : Icons.verified_user_outlined,
                size: 18,
                color: theme.colorScheme.onTertiaryContainer,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${request.isUserQuestion ? '请回答问题：' : '权限审批：'}${request.title}',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.onTertiaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          if (request.detail.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 96),
              child: SingleChildScrollView(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface.withValues(alpha: 0.8),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    request.detail,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFamily: AgyTheme.monoFont,
                      fontFamilyFallback: AgyTheme.fontFallback,
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: request.options.map((opt) {
              final isAllowOnce = opt.kind == 'allow_once';
              final isAllow = opt.kind.startsWith('allow');
              final label = _localizeOptionName(opt);
              if (isAllowOnce) {
                return FilledButton(
                  onPressed: () {
                    if (hapticEnabled) {
                      HapticFeedback.lightImpact();
                    }
                    onAnswer(opt.optionId);
                  },
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(84, 38),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  child: Text(label),
                );
              }
              return isAllow
                  ? FilledButton.tonal(
                      onPressed: () {
                        if (hapticEnabled) {
                          HapticFeedback.lightImpact();
                        }
                        onAnswer(opt.optionId);
                      },
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(84, 38),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                      ),
                      child: Text(label),
                    )
                  : OutlinedButton(
                      onPressed: () {
                        if (hapticEnabled) {
                          HapticFeedback.lightImpact();
                        }
                        onAnswer(opt.optionId);
                      },
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(76, 38),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                      ),
                      child: Text(label),
                    );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

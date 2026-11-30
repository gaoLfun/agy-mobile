import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// 刷新交互统一反馈原语（方案 A）：
/// - 主动手动刷新：进行中按钮转圈 + 顶部 2.5px 细同步条 + 完成后轻触觉与短胶囊提示；
/// - 后台静默同步：仅走细同步条，不弹胶囊打扰阅读。

/// 弹出悬浮轻提示胶囊，反馈主动刷新结果（成功 1.6s 自动消失，失败 3s 并可选重试）。
void showRefreshToast(
  BuildContext context, {
  required String message,
  bool isError = false,
  bool haptic = true,
  VoidCallback? onRetry,
}) {
  if (haptic) {
    unawaited(
      isError ? HapticFeedback.mediumImpact() : HapticFeedback.lightImpact(),
    );
  }
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final theme = Theme.of(context);
  final bg = isError
      ? theme.colorScheme.errorContainer
      : theme.colorScheme.inverseSurface;
  final fg = isError
      ? theme.colorScheme.onErrorContainer
      : theme.colorScheme.onInverseSurface;

  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      behavior: SnackBarBehavior.floating,
      elevation: 2,
      duration: Duration(milliseconds: isError ? 3000 : 1600),
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      backgroundColor: bg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      content: Row(
        children: [
          Icon(
            isError
                ? Icons.error_outline_rounded
                : Icons.check_circle_outline_rounded,
            size: 16,
            color: fg,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: fg,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
      action: isError && onRetry != null
          ? SnackBarAction(
              label: '重试',
              textColor: fg,
              onPressed: onRetry,
            )
          : null,
    ),
  );
}

/// 顶栏下方 2.5px 细同步进度条（可选单行轻文案，不遮挡正文阅读；非活跃时零占高）。
class TopSyncProgressBar extends StatelessWidget {
  final bool visible;
  final String? label;

  const TopSyncProgressBar({
    super.key,
    required this.visible,
    this.label,
  });

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const LinearProgressIndicator(minHeight: 2.5),
        if (label != null && label!.trim().isNotEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            color: theme.colorScheme.primaryContainer.withValues(alpha: 0.45),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 11,
                  height: 11,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: theme.colorScheme.primary,
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 将刷新时间格式化为紧凑中文相对时间，方便核对数据是否为最新。
String formatRelativeSyncTime(DateTime? at, {DateTime? now}) {
  if (at == null) return '';
  final ref = (now ?? DateTime.now()).toLocal();
  final local = at.toLocal();
  final diff = ref.difference(local);
  if (diff.inSeconds < 10) return '刚刚更新';
  if (diff.inSeconds < 60) return '${diff.inSeconds} 秒前更新';
  if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前更新';
  final hh = local.hour.toString().padLeft(2, '0');
  final mi = local.minute.toString().padLeft(2, '0');
  return '$hh:$mi 更新';
}

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../../core/native_share.dart';
import '../theme.dart';
import 'refresh_feedback.dart';

export 'remote_file_link_sheet.dart';

/// 全屏双指缩放查看本地字节图片，并支持一键保存至系统相册。
void showFullscreenImagePreview(
  BuildContext context,
  Uint8List bytes, {
  String? title,
}) {
  showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.9),
    builder: (ctx) => Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: ScaffoldMessenger(
        child: Builder(
          builder: (innerCtx) => Scaffold(
            backgroundColor: Colors.black,
            body: SafeArea(
              child: Stack(
                children: [
                  Center(
                    child: InteractiveViewer(
                      minScale: 0.8,
                      maxScale: 5.0,
                      child: Image.memory(bytes, fit: BoxFit.contain),
                    ),
                  ),
                  Positioned(
                    top: 10,
                    left: 16,
                    right: 96,
                    child: (title != null && title.trim().isNotEmpty)
                        ? Text(
                            title.trim(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 13,
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  Positioned(
                    top: 4,
                    right: 48,
                    child: IconButton(
                      tooltip: '保存到相册',
                      icon: const Icon(
                        Icons.download_rounded,
                        color: Colors.white70,
                      ),
                      onPressed: () async {
                        final res =
                            await NativeShareService.saveImageBytes(bytes);
                        if (!innerCtx.mounted) return;
                        showRefreshToast(
                          innerCtx,
                          message:
                              res.ok ? '已保存到系统相册' : (res.error ?? '保存失败'),
                          isError: !res.ok,
                        );
                      },
                    ),
                  ),
                  Positioned(
                    top: 4,
                    right: 8,
                    child: IconButton(
                      tooltip: '关闭预览',
                      icon: const Icon(Icons.close_rounded, color: Colors.white),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// 全屏双指缩放查看网络图片（含加载态、错误兜底与复制链接）。
void showFullscreenNetworkImagePreview(
  BuildContext context,
  String imageUrl, {
  String? title,
}) {
  showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.92),
    builder: (ctx) => Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: SafeArea(
        child: Stack(
          children: [
            Center(
              child: InteractiveViewer(
                minScale: 0.8,
                maxScale: 5.0,
                child: Image.network(
                  imageUrl,
                  fit: BoxFit.contain,
                  loadingBuilder: (_, child, progress) {
                    if (progress == null) return child;
                    return const Center(
                      child: CircularProgressIndicator(color: Colors.white70),
                    );
                  },
                  errorBuilder: (_, _, _) => const Padding(
                    padding: EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.broken_image_outlined,
                          size: 48,
                          color: Colors.white60,
                        ),
                        SizedBox(height: 10),
                        Text(
                          '图片加载失败，可点击右上角复制链接',
                          style: TextStyle(color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 10,
              left: 16,
              right: 96,
              child: Text(
                (title != null && title.trim().isNotEmpty)
                    ? title.trim()
                    : imageUrl,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
            ),
            Positioned(
              top: 4,
              right: 48,
              child: IconButton(
                tooltip: '复制图片链接',
                icon: const Icon(Icons.copy_rounded, color: Colors.white70),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: imageUrl));
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(
                      content: Text('已复制图片链接'),
                      duration: Duration(seconds: 1),
                    ),
                  );
                },
              ),
            ),
            Positioned(
              top: 4,
              right: 8,
              child: IconButton(
                tooltip: '关闭预览',
                icon: const Icon(Icons.close_rounded, color: Colors.white),
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 构建 Markdown 内嵌图片组件：支持网络图、data:image Base64 图点击全屏放大，本地路径友好展示。
Widget buildMarkdownImageWidget(
  BuildContext context,
  Uri uri,
  String? title,
  String? alt,
) {
  final theme = Theme.of(context);
  final raw = uri.toString().trim();
  final label = (alt ?? title ?? '').trim();

  if (raw.startsWith('data:image/')) {
    final commaIdx = raw.indexOf(',');
    if (commaIdx > 0) {
      try {
        final bytes = base64Decode(raw.substring(commaIdx + 1));
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => showFullscreenImagePreview(
              context,
              bytes,
              title: label.isNotEmpty ? label : null,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minWidth: 48,
                  minHeight: 48,
                  maxHeight: 260,
                ),
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
            ),
          ),
        );
      } catch (_) {
        // 忽略关闭预览期间上下文卸载引发的提示条异常
      }
    }
  }

  if (uri.scheme == 'http' || uri.scheme == 'https') {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => showFullscreenNetworkImagePreview(
          context,
          raw,
          title: label.isNotEmpty ? label : null,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: 48,
              minHeight: 48,
              maxHeight: 260,
            ),
            child: Image.network(
              raw,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => _buildImageFallbackChip(
                context,
                theme,
                label: label.isNotEmpty ? label : raw,
                copyText: raw,
                isLocal: false,
              ),
            ),
          ),
        ),
      ),
    );
  }

  final localPath = raw.startsWith('file://')
      ? Uri.decodeFull(raw.substring('file://'.length))
      : raw;
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: _buildImageFallbackChip(
      context,
      theme,
      label: label.isNotEmpty ? '$label ($localPath)' : localPath,
      copyText: localPath,
      isLocal: true,
    ),
  );
}

Widget _buildImageFallbackChip(
  BuildContext context,
  ThemeData theme, {
  required String label,
  required String copyText,
  required bool isLocal,
}) {
  return InkWell(
    borderRadius: BorderRadius.circular(10),
    onTap: () {
      Clipboard.setData(ClipboardData(text: copyText));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isLocal ? '已复制图片路径：$copyText' : '已复制图片链接'),
          duration: const Duration(seconds: 2),
        ),
      );
    },
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isLocal ? Icons.image_outlined : Icons.broken_image_outlined,
            size: 16,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// 预览用户上传的文件附件（文本/代码直读内容并支持复制，二进制展示文件元信息）。
void showFileAttachmentPreviewSheet(
  BuildContext context,
  ChatFileAttachment file, {
  bool hapticEnabled = false,
}) {
  if (hapticEnabled) {
    HapticFeedback.selectionClick();
  }
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final sheetHeight = (MediaQuery.sizeOf(ctx).height * 0.72).clamp(
        300.0,
        640.0,
      );
      final text = file.textContent;
      final hasText = text != null && text.isNotEmpty;
      return SizedBox(
        height: sheetHeight,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
              child: Row(
                children: [
                  Icon(
                    Icons.description_outlined,
                    size: 19,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          file.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '${file.mimeType} · ${file.sizeLabel}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (hasText) ...[
                    IconButton(
                      tooltip: '系统分享',
                      icon: const Icon(Icons.ios_share_rounded, size: 19),
                      onPressed: () async {
                        final ok = await NativeShareService.shareText(
                          text,
                          subject: file.name,
                        );
                        if (!ctx.mounted || ok) return;
                        await Clipboard.setData(ClipboardData(text: text));
                        if (!ctx.mounted) return;
                        showRefreshToast(ctx, message: '已复制文件内容到剪贴板');
                      },
                    ),
                    IconButton(
                      tooltip: '复制文件内容',
                      icon: const Icon(Icons.copy_rounded, size: 19),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: text));
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(
                            content: Text('已复制文件内容'),
                            duration: Duration(seconds: 1),
                          ),
                        );
                      },
                    ),
                  ],
                  IconButton(
                    tooltip: '关闭',
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: hasText
                  ? SelectionArea(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(14),
                        child: SizedBox(
                          width: double.infinity,
                          child: Text(
                            text,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontFamily: AgyTheme.monoFont,
                              fontFamilyFallback: AgyTheme.fontFallback,
                              height: 1.5,
                            ),
                          ),
                        ),
                      ),
                    )
                  : Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.insert_drive_file_outlined,
                              size: 44,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              file.name,
                              style: theme.textTheme.titleSmall,
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              file.base64Data != null
                                  ? '二进制文件（${file.mimeType}，${file.sizeLabel}），暂不支持内联文本预览'
                                  : '历史记录仅保留附件元信息（${file.sizeLabel}），未缓存大文件原文',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
          ],
        ),
      );
    },
  );
}

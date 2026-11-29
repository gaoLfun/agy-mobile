import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';

const MethodChannel _nativeChannel = MethodChannel('com.gaolfun.agymobile/native');

/// 处理 Markdown 链接点击：http/https 唤起系统浏览器，file:// 复制路径。
Future<void> handleMarkdownLinkTap(
  BuildContext context,
  String? href, {
  Future<bool> Function(String url)? externalOpener,
}) async {
  final raw = (href ?? '').trim();
  if (raw.isEmpty) return;
  if (raw.startsWith('file://')) {
    final localPath = Uri.decodeFull(raw.substring('file://'.length));
    await Clipboard.setData(ClipboardData(text: localPath));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已复制本地路径：$localPath'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
    return;
  }

  final lower = raw.toLowerCase();
  if (lower.startsWith('http://') || lower.startsWith('https://')) {
    var opened = false;
    try {
      if (externalOpener != null) {
        opened = await externalOpener(raw);
      } else {
        opened = await _nativeChannel.invokeMethod<bool>(
              'openUrl',
              {'url': raw},
            ) ??
            false;
      }
    } catch (_) {
      opened = false;
    }
    if (!opened) {
      await Clipboard.setData(ClipboardData(text: raw));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('已复制链接到剪贴板'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
    return;
  }

  await Clipboard.setData(ClipboardData(text: raw));
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已复制链接：$raw'),
        duration: const Duration(seconds: 2),
      ),
    );
  }
}

enum ChatAttachmentAction { gallery, camera, file }

/// 弹出附件选择面板：从相册选取 / 拍照上传 / 上传文件。
Future<ChatAttachmentAction?> showAttachmentPickerSheet(BuildContext context) {
  return showModalBottomSheet<ChatAttachmentAction>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('从相册选取'),
            subtitle: const Text('选择截图或已有图片附加到对话'),
            onTap: () => Navigator.of(ctx).pop(ChatAttachmentAction.gallery),
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('拍照上传'),
            subtitle: const Text('使用相机直接拍摄屏幕或文档'),
            onTap: () => Navigator.of(ctx).pop(ChatAttachmentAction.camera),
          ),
          ListTile(
            leading: const Icon(Icons.upload_file_outlined),
            title: const Text('上传文件'),
            subtitle: const Text('从「文件」选择代码、日志、PDF 或文档（≤10MB）'),
            onTap: () => Navigator.of(ctx).pop(ChatAttachmentAction.file),
          ),
          const SizedBox(height: 6),
        ],
      ),
    ),
  );
}

/// 弹出图片来源选择面板（相册选取 / 拍照上传）。
Future<ImageSource?> showImageSourcePickerSheet(BuildContext context) {
  return showModalBottomSheet<ImageSource>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('从相册选取'),
            subtitle: const Text('选择截图或已有图片附加到对话'),
            onTap: () => Navigator.of(ctx).pop(ImageSource.gallery),
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('拍照上传'),
            subtitle: const Text('使用相机直接拍摄屏幕或文档'),
            onTap: () => Navigator.of(ctx).pop(ImageSource.camera),
          ),
          const SizedBox(height: 6),
        ],
      ),
    ),
  );
}

const Set<String> _textFileExts = {
  'txt', 'md', 'markdown', 'json', 'yaml', 'yml', 'toml', 'xml', 'csv', 'tsv',
  'html', 'htm', 'css', 'scss', 'js', 'mjs', 'cjs', 'ts', 'tsx', 'jsx',
  'dart', 'py', 'rb', 'go', 'rs', 'java', 'kt', 'swift', 'c', 'h', 'cpp', 'hpp',
  'sh', 'bash', 'zsh', 'sql', 'ini', 'conf', 'cfg', 'env', 'log', 'diff',
  'patch', 'dockerfile', 'gitignore', 'gradle', 'properties',
};

ChatFileAttachment? _parseNativeFileMap(Map<dynamic, dynamic> raw) {
  final name = (raw['name'] as String?)?.trim() ?? 'file';
  final mimeType =
      (raw['mimeType'] as String?)?.trim() ?? 'application/octet-stream';
  final b64 = (raw['base64'] as String?) ?? '';
  if (b64.isEmpty) return null;
  final bytes = base64Decode(b64);
  final sizeBytes = (raw['size'] as num?)?.toInt() ?? bytes.length;
  final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
  final looksText = mimeType.startsWith('text/') ||
      mimeType == 'application/json' ||
      mimeType == 'application/xml' ||
      _textFileExts.contains(ext);

  String? decodedText;
  if (looksText && bytes.length <= 2 * 1024 * 1024 && !bytes.contains(0)) {
    try {
      decodedText = utf8.decode(bytes);
    } catch (_) {
      decodedText = null;
    }
  }
  return ChatFileAttachment(
    name: name,
    mimeType: mimeType,
    sizeBytes: sizeBytes,
    textContent: decodedText,
    base64Data: decodedText == null ? b64 : null,
  );
}

/// 调起原生系统文件选择器（支持一次多选）并构造 ACP 标准文件附件。
Future<List<ChatFileAttachment>> pickChatFileAttachments({
  Future<dynamic> Function()? nativePicker,
}) async {
  final raw = nativePicker != null
      ? await nativePicker()
      : await _nativeChannel.invokeMethod<dynamic>('pickFile');
  if (raw == null) return const [];
  final out = <ChatFileAttachment>[];
  if (raw is List) {
    for (final item in raw) {
      if (item is Map) {
        final parsed = _parseNativeFileMap(item);
        if (parsed != null) out.add(parsed);
      }
    }
  } else if (raw is Map) {
    final parsed = _parseNativeFileMap(raw);
    if (parsed != null) out.add(parsed);
  }
  return out;
}

/// 保留单文件便捷方法兼容。
Future<ChatFileAttachment?> pickChatFileAttachment({
  Future<Map<dynamic, dynamic>?> Function()? nativePicker,
}) async {
  final list = await pickChatFileAttachments(nativePicker: nativePicker);
  return list.isEmpty ? null : list.first;
}

/// 绑定原生 iOS 端侧语音听写回调（onVoiceResult / onVoiceError）。
void setNativeVoiceCallbacks({
  void Function(String text, bool isFinal)? onResult,
  void Function(String error)? onError,
}) {
  if (onResult == null && onError == null) {
    _nativeChannel.setMethodCallHandler(null);
    return;
  }
  _nativeChannel.setMethodCallHandler((call) async {
    if (call.method == 'onVoiceResult' && call.arguments is Map) {
      final args = call.arguments as Map;
      final text = (args['text'] as String?) ?? '';
      final isFinal = args['isFinal'] == true;
      onResult?.call(text, isFinal);
    } else if (call.method == 'onVoiceError') {
      onError?.call('${call.arguments ?? '语音识别中断'}');
    }
  });
}

Future<bool> startNativeVoiceInput() async {
  return await _nativeChannel.invokeMethod<bool>('startVoiceInput') ?? false;
}

Future<void> stopNativeVoiceInput() async {
  await _nativeChannel.invokeMethod<bool>('stopVoiceInput');
}

/// 从相册或相机选择图片并编码为 ACP 附件；用户取消返回 null。
Future<ChatImageAttachment?> pickChatImageAttachment({
  ImageSource source = ImageSource.gallery,
}) async {
  final picker = ImagePicker();
  final picked = await picker.pickImage(
    source: source,
    maxWidth: 1600,
    imageQuality: 85,
  );
  if (picked == null) return null;
  final bytes = await picked.readAsBytes();
  final lower = picked.name.toLowerCase();
  final mime = lower.endsWith('.png') ? 'image/png' : 'image/jpeg';
  return ChatImageAttachment(
    mimeType: mime,
    base64Data: base64Encode(bytes),
    name: picked.name,
  );
}

class ConnectionStrip extends StatelessWidget {
  final ConnectionPhase phase;
  final String? error;
  final VoidCallback onRetry;

  const ConnectionStrip({
    super.key,
    required this.phase,
    required this.error,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isErr = phase == ConnectionPhase.error;
    final text = isErr
        ? (error ?? '连接失败')
        : (phase == ConnectionPhase.reconnecting ? '正在静默重连…' : '正在连接主机…');
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      color: isErr
          ? theme.colorScheme.errorContainer
          : theme.colorScheme.secondaryContainer,
      child: Row(
        children: [
          if (!isErr)
            const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            Icon(
              Icons.wifi_off_rounded,
              size: 14,
              color: theme.colorScheme.onErrorContainer,
            ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.labelSmall?.copyWith(
                color: isErr
                    ? theme.colorScheme.onErrorContainer
                    : theme.colorScheme.onSecondaryContainer,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (isErr)
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 28),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: onRetry,
              child: const Text('重试'),
            ),
        ],
      ),
    );
  }
}

class EmptySetupGuide extends StatelessWidget {
  final VoidCallback onOpenSettings;

  const EmptySetupGuide({super.key, required this.onOpenSettings});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.hub_outlined,
              size: 52,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 14),
            Text(
              '欢迎使用 Agy 手机端',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '通过内网 ACP 安全桥接直连本机官方 agy，原生渲染不刷屏，聊天历史本地秒开。',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.5,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onOpenSettings,
              icon: const Icon(Icons.settings_rounded),
              label: const Text('配置服务器连接'),
            ),
          ],
        ),
      ),
    );
  }
}

class EmptyChatHint extends StatelessWidget {
  final bool isLoading;
  final VoidCallback onOpenDrawer;

  const EmptyChatHint({
    super.key,
    required this.isLoading,
    required this.onOpenDrawer,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (isLoading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 12),
            Text('正在加载历史消息…'),
          ],
        ),
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '直接发消息开始对话，或打开左上角切换历史会话',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: onOpenDrawer,
              icon: const Icon(Icons.history_rounded, size: 18),
              label: const Text('查看历史会话'),
            ),
          ],
        ),
      ),
    );
  }
}

class MiniConnectionDot extends StatelessWidget {
  final ConnectionPhase phase;

  const MiniConnectionDot({super.key, required this.phase});

  @override
  Widget build(BuildContext context) {
    final Color c;
    switch (phase) {
      case ConnectionPhase.connected:
        c = const Color(0xFF22C55E);
      case ConnectionPhase.connecting:
      case ConnectionPhase.reconnecting:
        c = const Color(0xFFF59E0B);
      case ConnectionPhase.error:
        c = const Color(0xFFEF4444);
      case ConnectionPhase.disconnected:
        c = const Color(0xFF9CA3AF);
    }
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(color: c, shape: BoxShape.circle),
    );
  }
}

class ChatMoreMenuButton extends StatelessWidget {
  final bool isConnected;
  final bool hasActiveSession;
  final bool hasMessages;
  final bool isPinned;
  final VoidCallback onSearch;
  final VoidCallback? onOpenWorkspace;
  final VoidCallback onTogglePin;
  final VoidCallback onExportMarkdown;
  final VoidCallback onReload;

  const ChatMoreMenuButton({
    super.key,
    required this.isConnected,
    required this.hasActiveSession,
    required this.hasMessages,
    required this.isPinned,
    required this.onSearch,
    this.onOpenWorkspace,
    required this.onTogglePin,
    required this.onExportMarkdown,
    required this.onReload,
  });

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: '更多操作',
      icon: const Icon(Icons.more_horiz_rounded),
      onSelected: (value) {
        switch (value) {
          case 'workspace':
            onOpenWorkspace?.call();
          case 'search':
            onSearch();
          case 'pin':
            onTogglePin();
          case 'export':
            onExportMarkdown();
          case 'reload':
            onReload();
        }
      },
      itemBuilder: (_) => [
        if (onOpenWorkspace != null)
          PopupMenuItem(
            value: 'workspace',
            enabled: isConnected,
            child: const Row(
              children: [
                Icon(Icons.account_tree_outlined, size: 18),
                SizedBox(width: 10),
                Text('工作区与 Git'),
              ],
            ),
          ),
        const PopupMenuItem(
          value: 'search',
          child: Row(
            children: [
              Icon(Icons.search_rounded, size: 18),
              SizedBox(width: 10),
              Text('搜索对话'),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'pin',
          enabled: hasActiveSession,
          child: Row(
            children: [
              Icon(
                isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                size: 18,
              ),
              const SizedBox(width: 10),
              Text(isPinned ? '取消置顶会话' : '置顶当前会话'),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'export',
          enabled: hasMessages,
          child: const Row(
            children: [
              Icon(Icons.ios_share_rounded, size: 18),
              SizedBox(width: 10),
              Text('导出 Markdown'),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'reload',
          enabled: isConnected && hasActiveSession,
          child: const Row(
            children: [
              Icon(Icons.refresh_rounded, size: 18),
              SizedBox(width: 10),
              Text('重新加载历史'),
            ],
          ),
        ),
      ],
    );
  }
}

/// 点击聊天顶栏标题弹出的会话信息卡片：展示完整标题、完整工作目录（可复制）与消息条数。
void showSessionInfoSheet({
  required BuildContext context,
  required SessionSummary session,
  required int messageCount,
}) {
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                session.title,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: theme.colorScheme.outlineVariant.withValues(alpha: 0.7),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.folder_outlined,
                      size: 16,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SelectableText(
                        session.cwd.isEmpty ? '/root' : session.cwd,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    IconButton(
                      tooltip: '复制工作目录',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.copy_rounded, size: 17),
                      onPressed: () {
                        final dir = session.cwd.isEmpty ? '/root' : session.cwd;
                        Clipboard.setData(ClipboardData(text: dir));
                        Navigator.of(ctx).pop();
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('已复制目录：$dir'),
                            duration: const Duration(seconds: 2),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '本地已载入 $messageCount 条消息 · 会话 ID：${session.sessionId}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// 聊天页顶栏（严格保持左抽屉 + 标题状态 + 更多菜单 3 元素；更多菜单仅保留当前会话专属操作，不与左抽屉重复）。
class ChatAppBar extends StatelessWidget implements PreferredSizeWidget {
  final SessionSummary? activeSession;
  final ConnectionPhase phase;
  final bool isConnected;
  final bool hasActiveSession;
  final bool hasMessages;
  final bool isPinned;
  final VoidCallback onOpenDrawer;
  final VoidCallback? onTapTitle;
  final VoidCallback? onOpenWorkspace;
  final VoidCallback onSearch;
  final VoidCallback onTogglePin;
  final VoidCallback onExportMarkdown;
  final VoidCallback onReload;

  const ChatAppBar({
    super.key,
    required this.activeSession,
    required this.phase,
    required this.isConnected,
    required this.hasActiveSession,
    required this.hasMessages,
    required this.isPinned,
    required this.onOpenDrawer,
    this.onTapTitle,
    this.onOpenWorkspace,
    required this.onSearch,
    required this.onTogglePin,
    required this.onExportMarkdown,
    required this.onReload,
  });

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight + 0.5);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppBar(
      leading: IconButton(
        tooltip: '会话列表',
        icon: const Icon(Icons.menu_rounded),
        onPressed: onOpenDrawer,
      ),
      titleSpacing: 0,
      title: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: activeSession != null ? onTapTitle : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      activeSession?.title ?? 'Agy 助手',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  MiniConnectionDot(phase: phase),
                ],
              ),
              if (activeSession != null)
                Text(
                  activeSession!.cwd,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          ),
        ),
      ),
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(0.5),
        child: Divider(
          height: 0.5,
          thickness: 0.5,
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.65),
        ),
      ),
      actions: [
        ChatMoreMenuButton(
          isConnected: isConnected,
          hasActiveSession: hasActiveSession,
          hasMessages: hasMessages,
          isPinned: isPinned,
          onOpenWorkspace: onOpenWorkspace,
          onSearch: onSearch,
          onTogglePin: onTogglePin,
          onExportMarkdown: onExportMarkdown,
          onReload: onReload,
        ),
      ],
    );
  }
}

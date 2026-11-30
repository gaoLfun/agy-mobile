/// 聊天页面顶部连接状态条、空引导页、顶栏与会话详情弹窗组件。
library;

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../../core/acp_parsers.dart';
import '../../core/native_bridge.dart';
import 'media_preview_sheets.dart';

export '../../core/native_bridge.dart';

/// 处理 Markdown 链接点击：http/https/mailto/tel 唤起系统应用，file:// 优先打开只读预览并回退复制路径。
Future<void> handleMarkdownLinkTap(
  BuildContext context,
  String? href, {
  Future<bool> Function(String url)? externalOpener,
  Future<void> Function(String path, int? startLine, int? endLine)?
      onOpenFileLink,
}) async {
  final raw = sanitizeMarkdownHref(href ?? '');
  if (raw.isEmpty) return;
  if (raw.startsWith('file://')) {
    final parsed = parseFileLinkHref(raw);
    if (onOpenFileLink != null && parsed.path.isNotEmpty) {
      await onOpenFileLink(parsed.path, parsed.startLine, parsed.endLine);
      return;
    }
    await Clipboard.setData(ClipboardData(text: parsed.path));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已复制本地路径：${parsed.path}'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
    return;
  }

  final lower = raw.toLowerCase();
  if (lower.startsWith('http://') ||
      lower.startsWith('https://') ||
      lower.startsWith('mailto:') ||
      lower.startsWith('tel:')) {
    var opened = false;
    try {
      if (externalOpener != null) {
        opened = await externalOpener(raw);
      } else {
        opened = await openExternalUrlNative(raw);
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

/// 顶部连接状态条：重连中显示进度，被顶号/鉴权暂停或断连失败时展示人性化原因与排查指引。
class ConnectionStrip extends StatefulWidget {
  final ConnectionPhase phase;
  final String? error;
  final String? pausedReason;
  final VoidCallback onRetry;
  final VoidCallback? onOpenSettings;

  const ConnectionStrip({
    super.key,
    required this.phase,
    required this.error,
    this.pausedReason,
    required this.onRetry,
    this.onOpenSettings,
  });

  @override
  State<ConnectionStrip> createState() => _ConnectionStripState();
}

class _ConnectionStripState extends State<ConnectionStrip> {
  bool _showDetail = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (widget.pausedReason == 'superseded') {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
        color: theme.colorScheme.tertiaryContainer,
        child: Row(
          children: [
            Icon(Icons.devices_other_rounded, size: 16, color: theme.colorScheme.onTertiaryContainer),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '已在另一台设备接管连接',
                style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onTertiaryContainer, fontWeight: FontWeight.w600),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 6),
            FilledButton.tonal(
              style: FilledButton.styleFrom(minimumSize: const Size(64, 28), padding: const EdgeInsets.symmetric(horizontal: 10), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
              onPressed: widget.onRetry,
              child: const Text('重新接管'),
            ),
          ],
        ),
      );
    }
    final isAuthPaused = widget.pausedReason == 'auth';
    final isErr = widget.phase == ConnectionPhase.error || isAuthPaused;
    if (!isErr) {
      final text = widget.phase == ConnectionPhase.reconnecting ? '正在静默重连…' : '正在连接主机…';
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        color: theme.colorScheme.secondaryContainer,
        child: Row(
          children: [
            const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSecondaryContainer), maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
        ),
      );
    }

    final raw = (widget.error ?? '').trim();
    final friendly = parseFriendlyConnectionError(raw);
    final titleText = isAuthPaused ? '认证失败（401/403），已停止自动重连，请检查令牌' : friendly.title;
    final btnStyle = TextButton.styleFrom(minimumSize: const Size(44, 28), padding: const EdgeInsets.symmetric(horizontal: 8), tapTargetSize: MaterialTapTargetSize.shrinkWrap, foregroundColor: theme.colorScheme.onErrorContainer);
    final tonalStyle = FilledButton.styleFrom(minimumSize: const Size(52, 28), padding: const EdgeInsets.symmetric(horizontal: 10), tapTargetSize: MaterialTapTargetSize.shrinkWrap);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
      color: theme.colorScheme.errorContainer,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.wifi_off_rounded, size: 16, color: theme.colorScheme.onErrorContainer),
              const SizedBox(width: 8),
              Expanded(child: Text(titleText, style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onErrorContainer, fontWeight: FontWeight.w700), maxLines: 2, overflow: TextOverflow.ellipsis)),
              TextButton(style: btnStyle, onPressed: () => setState(() => _showDetail = !_showDetail), child: Text(_showDetail ? '收起' : '排查')),
              if (widget.onOpenSettings != null)
                isAuthPaused
                    ? FilledButton.tonal(style: tonalStyle, onPressed: widget.onOpenSettings, child: const Text('去设置'))
                    : TextButton(style: btnStyle, onPressed: widget.onOpenSettings, child: const Text('设置')),
              if (isAuthPaused)
                TextButton(style: btnStyle, onPressed: widget.onRetry, child: const Text('重试'))
              else
                FilledButton.tonal(style: tonalStyle, onPressed: widget.onRetry, child: const Text('重试')),
            ],
          ),
          const SizedBox(height: 3),
          Text(friendly.suggestion, style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onErrorContainer.withValues(alpha: 0.9)), maxLines: 2, overflow: TextOverflow.ellipsis),
          if (_showDetail) ...[
            const SizedBox(height: 4),
            Text(
              raw.isNotEmpty && raw != friendly.detail ? '${friendly.detail}\n原始报错：$raw' : friendly.detail,
              style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onErrorContainer.withValues(alpha: 0.8), fontSize: 11),
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
            ),
          ],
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
  final VoidCallback? onOpenOutline;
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
    this.onOpenOutline,
    required this.onTogglePin,
    required this.onExportMarkdown,
    required this.onReload,
  });

  PopupMenuItem<String> _menuItem(
    String value,
    IconData icon,
    String label, {
    bool enabled = true,
  }) =>
      PopupMenuItem<String>(
        value: value,
        enabled: enabled,
        child: Row(
          children: [
            Icon(icon, size: 18),
            const SizedBox(width: 10),
            Text(label),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: '更多操作',
      icon: const Icon(Icons.more_horiz_rounded),
      onSelected: (value) {
        switch (value) {
          case 'workspace':
            onOpenWorkspace?.call();
          case 'outline':
            onOpenOutline?.call();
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
          _menuItem('workspace', Icons.account_tree_outlined, '工作区与 Git', enabled: isConnected),
        if (onOpenOutline != null)
          _menuItem('outline', Icons.format_list_numbered_rounded, '会话轮次大纲', enabled: hasMessages),
        _menuItem('search', Icons.search_rounded, '搜索对话'),
        _menuItem(
          'pin',
          isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
          isPinned ? '取消置顶会话' : '置顶当前会话',
          enabled: hasActiveSession,
        ),
        _menuItem('export', Icons.ios_share_rounded, '导出 Markdown', enabled: hasMessages),
        _menuItem('reload', Icons.refresh_rounded, '重新加载历史', enabled: isConnected && hasActiveSession),
      ],
    );
  }
}

/// 点击聊天顶栏标题弹出的会话信息卡片：展示完整标题、完整工作目录（可复制）、关联目录、消息条数与快捷入口。
void showSessionInfoSheet({
  required BuildContext context,
  required SessionSummary session,
  String? displayTitle,
  required int messageCount,
  List<String> additionalDirectories = const [],
  int turnCount = 0,
  VoidCallback? onOpenOutline,
  VoidCallback? onOpenRecentSessions,
  VoidCallback? onNewSession,
}) {
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final titleText = (displayTitle != null && displayTitle.trim().isNotEmpty)
          ? displayTitle.trim()
          : session.title;
      final showOutlineBtn = onOpenOutline != null && turnCount > 0;
      final hasQuickSwitchOrNew =
          onOpenRecentSessions != null || onNewSession != null;
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                titleText,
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
              if (additionalDirectories.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  '已关联目录 (${additionalDirectories.length})',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final extra in additionalDirectories)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primaryContainer
                              .withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          extra,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              Text(
                '本地已载入 $messageCount 条消息 · 会话 ID：${session.sessionId}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (hasQuickSwitchOrNew) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (onOpenRecentSessions != null)
                        OutlinedButton.icon(
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            onOpenRecentSessions();
                          },
                          icon: const Icon(Icons.history_rounded, size: 17),
                          label: const Text('最近会话'),
                        ),
                      if (showOutlineBtn)
                        FilledButton.tonalIcon(
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            onOpenOutline();
                          },
                          icon: const Icon(Icons.format_list_numbered_rounded, size: 17),
                          label: Text('轮次大纲（$turnCount 轮）'),
                        ),
                      if (onNewSession != null)
                        FilledButton.icon(
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            onNewSession();
                          },
                          icon: const Icon(Icons.add_comment_outlined, size: 17),
                          label: const Text('新建会话'),
                        ),
                    ],
                  ),
                ),
              ] else if (showOutlineBtn) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      onOpenOutline();
                    },
                    icon: const Icon(Icons.format_list_numbered_rounded, size: 18),
                    label: Text('查看轮次大纲（$turnCount 轮）'),
                  ),
                ),
              ],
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
  final String? displayTitle;
  final ConnectionPhase phase;
  final bool isConnected;
  final bool hasActiveSession;
  final bool hasMessages;
  final bool isPinned;
  final bool hideDrawerButton;
  final VoidCallback onOpenDrawer;
  final VoidCallback? onLongPressDrawer;
  final VoidCallback? onTapTitle;
  final VoidCallback? onOpenWorkspace;
  final VoidCallback? onOpenOutline;
  final VoidCallback onSearch;
  final VoidCallback onTogglePin;
  final VoidCallback onExportMarkdown;
  final VoidCallback onReload;

  const ChatAppBar({
    super.key,
    required this.activeSession,
    this.displayTitle,
    required this.phase,
    required this.isConnected,
    required this.hasActiveSession,
    required this.hasMessages,
    required this.isPinned,
    this.hideDrawerButton = false,
    required this.onOpenDrawer,
    this.onLongPressDrawer,
    this.onTapTitle,
    this.onOpenWorkspace,
    this.onOpenOutline,
    required this.onSearch,
    required this.onTogglePin,
    required this.onExportMarkdown,
    required this.onReload,
  });

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight + 0.5);

  Widget? _buildLeading() {
    if (hideDrawerButton) return null;
    if (onLongPressDrawer == null) {
      return IconButton(
        tooltip: '会话列表',
        icon: const Icon(Icons.menu_rounded),
        onPressed: onOpenDrawer,
      );
    }
    return Tooltip(
      message: '会话列表',
      triggerMode: TooltipTriggerMode.manual,
      child: GestureDetector(
        onLongPress: onLongPressDrawer,
        child: IconButton(
          icon: const Icon(Icons.menu_rounded),
          onPressed: onOpenDrawer,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppBar(
      automaticallyImplyLeading: false,
      leading: _buildLeading(),
      titleSpacing: hideDrawerButton ? 14 : 0,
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
                      (displayTitle != null && displayTitle!.trim().isNotEmpty)
                          ? displayTitle!.trim()
                          : (activeSession?.title ?? 'Agy 助手'),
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
          onOpenOutline: onOpenOutline,
          onSearch: onSearch,
          onTogglePin: onTogglePin,
          onExportMarkdown: onExportMarkdown,
          onReload: onReload,
        ),
      ],
    );
  }
}

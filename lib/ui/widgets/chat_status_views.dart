import 'dart:convert';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';

/// 从相册选择图片并编码为 ACP 附件；用户取消返回 null。
Future<ChatImageAttachment?> pickChatImageAttachment() async {
  final picker = ImagePicker();
  final picked = await picker.pickImage(
    source: ImageSource.gallery,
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
  final VoidCallback onNewSession;
  final VoidCallback onReload;
  final VoidCallback onSearch;
  final VoidCallback? onBookmarks;
  final VoidCallback onUsageStats;
  final VoidCallback onExportMarkdown;
  final VoidCallback onSettings;

  const ChatMoreMenuButton({
    super.key,
    required this.isConnected,
    required this.hasActiveSession,
    required this.hasMessages,
    required this.onNewSession,
    required this.onReload,
    required this.onSearch,
    this.onBookmarks,
    required this.onUsageStats,
    required this.onExportMarkdown,
    required this.onSettings,
  });

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: '更多操作',
      icon: const Icon(Icons.more_horiz_rounded),
      onSelected: (value) {
        switch (value) {
          case 'new':
            onNewSession();
          case 'reload':
            onReload();
          case 'search':
            onSearch();
          case 'bookmarks':
            onBookmarks?.call();
          case 'usage':
            onUsageStats();
          case 'export':
            onExportMarkdown();
          case 'settings':
            onSettings();
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'new',
          enabled: isConnected,
          child: const Text('新建会话'),
        ),
        PopupMenuItem(
          value: 'reload',
          enabled: isConnected && hasActiveSession,
          child: const Text('重新加载历史'),
        ),
        const PopupMenuItem(value: 'search', child: Text('搜索对话')),
        if (onBookmarks != null)
          const PopupMenuItem(value: 'bookmarks', child: Text('收藏夹')),
        const PopupMenuItem(value: 'usage', child: Text('用量统计')),
        PopupMenuItem(
          value: 'export',
          enabled: hasMessages,
          child: const Text('导出 Markdown'),
        ),
        const PopupMenuItem(value: 'settings', child: Text('连接设置与日志')),
      ],
    );
  }
}

/// 聊天页顶栏（严格保持左抽屉 + 标题状态 + 更多菜单 3 元素）。
class ChatAppBar extends StatelessWidget implements PreferredSizeWidget {
  final SessionSummary? activeSession;
  final ConnectionPhase phase;
  final bool isConnected;
  final bool hasActiveSession;
  final bool hasMessages;
  final VoidCallback onOpenDrawer;
  final VoidCallback onNewSession;
  final VoidCallback onReload;
  final VoidCallback onSearch;
  final VoidCallback onBookmarks;
  final VoidCallback onUsageStats;
  final VoidCallback onExportMarkdown;
  final VoidCallback onSettings;

  const ChatAppBar({
    super.key,
    required this.activeSession,
    required this.phase,
    required this.isConnected,
    required this.hasActiveSession,
    required this.hasMessages,
    required this.onOpenDrawer,
    required this.onNewSession,
    required this.onReload,
    required this.onSearch,
    required this.onBookmarks,
    required this.onUsageStats,
    required this.onExportMarkdown,
    required this.onSettings,
  });

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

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
      title: Column(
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
      actions: [
        ChatMoreMenuButton(
          isConnected: isConnected,
          hasActiveSession: hasActiveSession,
          hasMessages: hasMessages,
          onNewSession: onNewSession,
          onReload: onReload,
          onSearch: onSearch,
          onBookmarks: onBookmarks,
          onUsageStats: onUsageStats,
          onExportMarkdown: onExportMarkdown,
          onSettings: onSettings,
        ),
      ],
    );
  }
}

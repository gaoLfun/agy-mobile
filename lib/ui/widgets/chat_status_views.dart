import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';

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

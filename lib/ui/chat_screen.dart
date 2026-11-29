import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import '../core/acp_models.dart';
import '../core/app_controller.dart';
import 'session_drawer.dart';
import 'settings_screen.dart';
import 'widgets/message_bubble.dart';
import 'widgets/permission_sheet.dart';

class ChatScreen extends StatefulWidget {
  final AppController controller;

  const ChatScreen({super.key, required this.controller});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> with WidgetsBindingObserver {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final TextEditingController _inputCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final List<ChatImageAttachment> _pendingImages = [];
  String? _loadedDraftSessionId;
  bool _showScrollToBottom = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_onControllerChanged);
    _scrollCtrl.addListener(_onScroll);
    unawaited(_syncDraftIfSessionChanged());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_onControllerChanged);
    _scrollCtrl.dispose();
    _inputCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(widget.controller.handleLifecycleChanged(true));
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      unawaited(widget.controller.handleLifecycleChanged(false));
    }
  }

  void _onControllerChanged() {
    unawaited(_syncDraftIfSessionChanged());
    if (_scrollCtrl.hasClients && !_showScrollToBottom) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollCtrl.hasClients && !_showScrollToBottom) {
          _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
        }
      });
    }
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients) return;
    final distFromBottom =
        _scrollCtrl.position.maxScrollExtent - _scrollCtrl.offset;
    final shouldShow = distFromBottom > 180;
    if (shouldShow != _showScrollToBottom) {
      setState(() => _showScrollToBottom = shouldShow);
    }
  }

  Future<void> _syncDraftIfSessionChanged() async {
    final sid = widget.controller.activeSessionId;
    if (sid == _loadedDraftSessionId) return;
    _loadedDraftSessionId = sid;
    final draft = await widget.controller.loadDraftForActive();
    if (!mounted) return;
    if (_inputCtrl.text != draft) {
      _inputCtrl.text = draft;
    }
  }

  Future<void> _pickImage() async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        imageQuality: 85,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      final lower = picked.name.toLowerCase();
      final mime = lower.endsWith('.png') ? 'image/png' : 'image/jpeg';
      setState(() {
        _pendingImages.add(ChatImageAttachment(
          mimeType: mime,
          base64Data: base64Encode(bytes),
          name: picked.name,
        ));
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('选取图片失败：$e')),
      );
    }
  }

  Future<void> _send() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty && _pendingImages.isEmpty) return;
    final imgs = List<ChatImageAttachment>.from(_pendingImages);
    _inputCtrl.clear();
    setState(() => _pendingImages.clear());
    await widget.controller.sendMessage(text, images: imgs);
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(controller: widget.controller),
      ),
    );
  }

  void _showOptionSheet({
    required String title,
    required List<SelectOption> options,
    required String? currentId,
    required ValueChanged<String> onSelected,
  }) {
    if (options.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('连接并打开会话后可切换')),
      );
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(title, style: Theme.of(ctx).textTheme.titleMedium),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: options.length,
                itemBuilder: (_, i) {
                  final opt = options[i];
                  final selected = opt.id == currentId;
                  return ListTile(
                    title: Text(opt.name),
                    subtitle: opt.description.isEmpty
                        ? null
                        : Text(opt.description, maxLines: 2),
                    trailing: selected
                        ? Icon(
                            Icons.check_rounded,
                            color: Theme.of(ctx).colorScheme.primary,
                          )
                        : null,
                    onTap: () {
                      Navigator.of(ctx).pop();
                      onSelected(opt.id);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final messages = ctrl.activeMessages;
        final perm = ctrl.currentPermission;

        return Scaffold(
          key: _scaffoldKey,
          drawer: SessionDrawer(
            controller: ctrl,
            onOpenSettings: _openSettings,
          ),
          appBar: AppBar(
            leading: IconButton(
              tooltip: '会话列表',
              icon: const Icon(Icons.menu_rounded),
              onPressed: () => _scaffoldKey.currentState?.openDrawer(),
            ),
            titleSpacing: 0,
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        ctrl.activeSession?.title ?? 'Agy 助手',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 6),
                    _MiniDot(phase: ctrl.phase),
                  ],
                ),
                if (ctrl.activeSession != null)
                  Text(
                    ctrl.activeSession!.cwd,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
            actions: [
              PopupMenuButton<String>(
                tooltip: '更多操作',
                icon: const Icon(Icons.more_horiz_rounded),
                onSelected: (value) {
                  switch (value) {
                    case 'new':
                      ctrl.createNewSession();
                    case 'reload':
                      ctrl.reloadSessionHistory();
                    case 'settings':
                      _openSettings();
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'new',
                    enabled: ctrl.isConnected,
                    child: const Text('新建会话'),
                  ),
                  PopupMenuItem(
                    value: 'reload',
                    enabled: ctrl.isConnected && ctrl.activeSessionId != null,
                    child: const Text('重新加载历史'),
                  ),
                  const PopupMenuItem(
                    value: 'settings',
                    child: Text('连接设置与日志'),
                  ),
                ],
              ),
            ],
          ),
          body: Column(
            children: [
              if (ctrl.phase == ConnectionPhase.reconnecting ||
                  ctrl.phase == ConnectionPhase.connecting ||
                  ctrl.phase == ConnectionPhase.error)
                _ConnectionStrip(
                  phase: ctrl.phase,
                  error: ctrl.errorMessage,
                  onRetry: ctrl.connectAndSync,
                ),
              Expanded(
                child: !ctrl.config.isConfigured
                    ? _EmptySetupGuide(onOpenSettings: _openSettings)
                    : Stack(
                        children: [
                          messages.isEmpty
                              ? _EmptyChatHint(
                                  isLoading: ctrl.isLoadingHistory,
                                  onOpenDrawer: () =>
                                      _scaffoldKey.currentState?.openDrawer(),
                                )
                              : ListView.builder(
                                  controller: _scrollCtrl,
                                  padding: const EdgeInsets.only(
                                    top: 8,
                                    bottom: 16,
                                  ),
                                  itemCount: messages.length,
                                  itemBuilder: (_, i) =>
                                      MessageBubble(message: messages[i]),
                                ),
                          if (_showScrollToBottom)
                            Positioned(
                              right: 14,
                              bottom: 12,
                              child: FloatingActionButton.small(
                                heroTag: 'scroll_bottom',
                                onPressed: () {
                                  if (_scrollCtrl.hasClients) {
                                    _scrollCtrl.animateTo(
                                      _scrollCtrl.position.maxScrollExtent,
                                      duration: const Duration(milliseconds: 220),
                                      curve: Curves.easeOut,
                                    );
                                  }
                                },
                                child: const Icon(Icons.arrow_downward_rounded),
                              ),
                            ),
                        ],
                      ),
              ),
              if (perm != null)
                PermissionBanner(
                  request: perm,
                  onAnswer: (optId) =>
                      ctrl.answerPermission(perm, optionId: optId),
                ),
              _ComposerBar(
                controller: ctrl,
                inputController: _inputCtrl,
                pendingImages: _pendingImages,
                onRemoveImage: (i) => setState(() => _pendingImages.removeAt(i)),
                onPickImage: _pickImage,
                onSend: _send,
                onCancel: ctrl.cancelCurrentTurn,
                onTapModel: () => _showOptionSheet(
                  title: '选择模型',
                  options: ctrl.availableModels,
                  currentId: ctrl.currentModelId,
                  onSelected: ctrl.switchModel,
                ),
                onTapMode: () => _showOptionSheet(
                  title: '选择执行模式',
                  options: ctrl.availableModes,
                  currentId: ctrl.currentModeId,
                  onSelected: ctrl.switchMode,
                ),
                onTapCommand: (cmd) {
                  final prefix = '/${cmd.name} ';
                  _inputCtrl.text = prefix;
                  _inputCtrl.selection =
                      TextSelection.collapsed(offset: prefix.length);
                  unawaited(ctrl.saveDraftForActive(prefix));
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ComposerBar extends StatelessWidget {
  final AppController controller;
  final TextEditingController inputController;
  final List<ChatImageAttachment> pendingImages;
  final ValueChanged<int> onRemoveImage;
  final VoidCallback onPickImage;
  final VoidCallback onSend;
  final VoidCallback onCancel;
  final VoidCallback onTapModel;
  final VoidCallback onTapMode;
  final ValueChanged<SlashCommandOption> onTapCommand;

  const _ComposerBar({
    required this.controller,
    required this.inputController,
    required this.pendingImages,
    required this.onRemoveImage,
    required this.onPickImage,
    required this.onSend,
    required this.onCancel,
    required this.onTapModel,
    required this.onTapMode,
    required this.onTapCommand,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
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
                    _QuickChip(
                      icon: Icons.auto_awesome_outlined,
                      label: controller.currentModelLabel,
                      onTap: onTapModel,
                    ),
                    const SizedBox(width: 6),
                    _QuickChip(
                      icon: Icons.tune_rounded,
                      label: controller.currentModeLabel,
                      onTap: onTapMode,
                    ),
                    for (final cmd in controller.slashCommands.take(4)) ...[
                      const SizedBox(width: 6),
                      _QuickChip(
                        label: '/${cmd.name}',
                        onTap: () => onTapCommand(cmd),
                      ),
                    ],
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
                      onChanged: (v) =>
                          unawaited(controller.saveDraftForActive(v)),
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

class _QuickChip extends StatelessWidget {
  final IconData? icon;
  final String label;
  final VoidCallback onTap;

  const _QuickChip({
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
        padding: const EdgeInsets.symmetric(horizontal: 10),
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
              constraints: const BoxConstraints(maxWidth: 140),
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

class _ConnectionStrip extends StatelessWidget {
  final ConnectionPhase phase;
  final String? error;
  final VoidCallback onRetry;

  const _ConnectionStrip({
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

class _EmptySetupGuide extends StatelessWidget {
  final VoidCallback onOpenSettings;

  const _EmptySetupGuide({required this.onOpenSettings});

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

class _EmptyChatHint extends StatelessWidget {
  final bool isLoading;
  final VoidCallback onOpenDrawer;

  const _EmptyChatHint({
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

class _MiniDot extends StatelessWidget {
  final ConnectionPhase phase;

  const _MiniDot({required this.phase});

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

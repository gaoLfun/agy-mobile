import 'dart:async';
import 'dart:convert';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/acp_models.dart';
import '../core/app_controller.dart';
import 'session_drawer.dart';
import 'settings_screen.dart';
import 'widgets/chat_status_views.dart';
import 'widgets/composer_bar.dart';
import 'widgets/composer_sheets.dart';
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

  void _applySlashCommand(SlashCommandOption cmd) {
    final prefix = '/${cmd.name} ';
    _inputCtrl.text = prefix;
    _inputCtrl.selection = TextSelection.collapsed(offset: prefix.length);
    unawaited(widget.controller.saveDraftForActive(prefix));
  }

  void _insertQuickPrompt(String prompt) {
    final current = _inputCtrl.text;
    final next = current.trim().isEmpty
        ? prompt
        : '${current.trimRight()}\n$prompt';
    _inputCtrl.text = next;
    _inputCtrl.selection = TextSelection.collapsed(offset: next.length);
    unawaited(widget.controller.saveDraftForActive(next));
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
                    MiniConnectionDot(phase: ctrl.phase),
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
                ConnectionStrip(
                  phase: ctrl.phase,
                  error: ctrl.errorMessage,
                  onRetry: ctrl.connectAndSync,
                ),
              Expanded(
                child: !ctrl.config.isConfigured
                    ? EmptySetupGuide(onOpenSettings: _openSettings)
                    : Stack(
                        children: [
                          messages.isEmpty
                              ? EmptyChatHint(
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
              ComposerBar(
                controller: ctrl,
                inputController: _inputCtrl,
                pendingImages: _pendingImages,
                onRemoveImage: (i) => setState(() => _pendingImages.removeAt(i)),
                onPickImage: _pickImage,
                onSend: _send,
                onCancel: ctrl.cancelCurrentTurn,
                onTapModel: () => showSelectOptionSheet(
                  context: context,
                  title: '选择模型',
                  options: ctrl.availableModels,
                  currentId: ctrl.currentModelId,
                  onSelected: ctrl.switchModel,
                ),
                onTapThought: () => showSelectOptionSheet(
                  context: context,
                  title: '选择思考深度',
                  options: ctrl.availableThoughtLevels,
                  currentId: ctrl.currentThoughtLevel,
                  onSelected: ctrl.switchThoughtLevel,
                ),
                onTapMode: () => showSelectOptionSheet(
                  context: context,
                  title: '选择执行模式',
                  options: ctrl.availableModes,
                  currentId: ctrl.currentModeId,
                  onSelected: ctrl.switchMode,
                ),
                onTapAllCommands: () => showSlashCommandsSheet(
                  context: context,
                  commands: ctrl.slashCommands,
                  onSelect: _applySlashCommand,
                ),
                onTapQuickPrompts: () => showQuickPromptsSheet(
                  context: context,
                  controller: ctrl,
                  onSelectPrompt: _insertQuickPrompt,
                ),
                onInputChanged: (v) =>
                    unawaited(ctrl.saveDraftForActive(v)),
              ),
            ],
          ),
        );
      },
    );
  }
}

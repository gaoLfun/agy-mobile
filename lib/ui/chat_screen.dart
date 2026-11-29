import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/acp_models.dart';
import '../core/app_controller.dart';
import 'session_drawer.dart';
import 'settings_screen.dart';
import 'usage_stats_screen.dart';
import 'widgets/chat_search_bar.dart';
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
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final List<ChatImageAttachment> _pendingImages = [];
  final Map<String, GlobalKey> _messageKeys = {};
  String? _loadedDraftSessionId;
  bool _showScrollToBottom = false;
  bool _isSearching = false;
  String _searchQuery = '';
  int _activeMatchCursor = 0;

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
    _searchCtrl.dispose();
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
    if (_scrollCtrl.hasClients && !_showScrollToBottom && !_isSearching) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollCtrl.hasClients && !_showScrollToBottom && !_isSearching) {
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
      final attachment = await pickChatImageAttachment();
      if (attachment == null || !mounted) return;
      setState(() => _pendingImages.add(attachment));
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

  void _openUsageStats() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => UsageStatsScreen(controller: widget.controller),
      ),
    );
  }

  void _exportMarkdown() {
    final md = widget.controller.exportActiveSessionMarkdown();
    if (md.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('当前会话暂无可导出内容')),
      );
      return;
    }
    Clipboard.setData(ClipboardData(text: md));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已导出并复制 Markdown 到剪贴板')),
    );
  }

  void _scrollToMessage(List<ChatMessage> messages, int msgIndex) {
    scrollToMatchedMessage(
      scrollController: _scrollCtrl,
      messages: messages,
      msgIndex: msgIndex,
      messageKeys: _messageKeys,
      isMounted: () => mounted,
    );
  }

  void _stepSearchMatch(List<ChatMessage> messages, int delta) {
    final matches = matchChatMessageIndices(messages, _searchQuery);
    if (matches.isEmpty) return;
    final nextCursor = (_activeMatchCursor + delta) % matches.length;
    setState(() => _activeMatchCursor = nextCursor);
    _scrollToMessage(messages, matches[nextCursor]);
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
        final searchMatches = _isSearching
            ? matchChatMessageIndices(messages, _searchQuery)
            : const <int>[];
        final clampedCursor = searchMatches.isEmpty
            ? 0
            : _activeMatchCursor.clamp(0, searchMatches.length - 1);
        final activeMatchMsgIdx =
            searchMatches.isEmpty ? -1 : searchMatches[clampedCursor];

        return Scaffold(
          key: _scaffoldKey,
          drawer: SessionDrawer(
            controller: ctrl,
            onOpenSettings: _openSettings,
            onOpenUsageStats: _openUsageStats,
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
              ChatMoreMenuButton(
                isConnected: ctrl.isConnected,
                hasActiveSession: ctrl.activeSessionId != null,
                hasMessages: messages.isNotEmpty,
                onNewSession: ctrl.createNewSession,
                onReload: () => ctrl.reloadSessionHistory(null, true),
                onSearch: () => setState(() {
                  _isSearching = true;
                  _activeMatchCursor = 0;
                }),
                onUsageStats: _openUsageStats,
                onExportMarkdown: _exportMarkdown,
                onSettings: _openSettings,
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
              if (_isSearching)
                ChatSearchBar(
                  controller: _searchCtrl,
                  query: _searchQuery,
                  activeMatchIndex: clampedCursor,
                  totalMatches: searchMatches.length,
                  onChanged: (v) {
                    setState(() {
                      _searchQuery = v;
                      _activeMatchCursor = 0;
                    });
                    final hits = matchChatMessageIndices(messages, v);
                    if (hits.isNotEmpty) {
                      _scrollToMessage(messages, hits.first);
                    }
                  },
                  onPrevious: () => _stepSearchMatch(messages, -1),
                  onNext: () => _stepSearchMatch(messages, 1),
                  onClose: () {
                    _searchCtrl.clear();
                    setState(() {
                      _isSearching = false;
                      _searchQuery = '';
                      _activeMatchCursor = 0;
                    });
                  },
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
                              : RefreshIndicator(
                                  onRefresh: () =>
                                      ctrl.reloadSessionHistory(null, true),
                                  child: ListView.builder(
                                    controller: _scrollCtrl,
                                    physics:
                                        const AlwaysScrollableScrollPhysics(),
                                    padding: const EdgeInsets.only(
                                      top: 8,
                                      bottom: 16,
                                    ),
                                    itemCount: messages.length,
                                    itemBuilder: (_, i) {
                                      final msg = messages[i];
                                      final isMatch = searchMatches.contains(i);
                                      final isActive = i == activeMatchMsgIdx;
                                      final key = isMatch
                                          ? _messageKeys.putIfAbsent(
                                              msg.id,
                                              GlobalKey.new,
                                            )
                                          : null;
                                      return KeyedSubtree(
                                        key: key,
                                        child: MessageBubble(
                                          message: msg,
                                          isSearchMatch: isMatch,
                                          isActiveSearchMatch: isActive,
                                        ),
                                      );
                                    },
                                  ),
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

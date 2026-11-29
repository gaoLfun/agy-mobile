import 'dart:async';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/acp_models.dart';
import '../core/app_controller.dart';
import 'bookmarks_screen.dart';
import 'session_drawer.dart';
import 'settings_screen.dart';
import 'usage_stats_screen.dart';
import 'widgets/chat_search_bar.dart';
import 'widgets/chat_status_views.dart';
import 'widgets/composer_bar.dart';
import 'widgets/composer_sheets.dart';
import 'widgets/expanded_composer_sheet.dart';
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
  final FocusNode _inputFocusNode = FocusNode();
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final List<ChatImageAttachment> _pendingImages = [];
  final Map<String, List<ChatImageAttachment>> _pendingImagesBySession = {};
  final List<ChatFileAttachment> _pendingFiles = [];
  final Map<String, List<ChatFileAttachment>> _pendingFilesBySession = {};
  final Map<String, GlobalKey> _messageKeys = {};
  String? _loadedDraftSessionId;
  bool _showScrollToBottom = false;
  bool _isSearching = false;
  String _searchQuery = '';
  int _activeMatchCursor = 0;
  BookmarkedMessage? _pendingJumpBookmark;
  String? _highlightedMessageId;
  Timer? _highlightTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_onControllerChanged);
    _scrollCtrl.addListener(_onScroll);
    unawaited(_syncSessionStateIfChanged());
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_onControllerChanged);
    _scrollCtrl.dispose();
    _inputFocusNode.dispose();
    _inputCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  String _currentSessionKey() {
    final sid = widget.controller.activeSessionId;
    return '${widget.controller.activeServerId ?? 'default'}::${sid ?? ''}';
  }

  void _dismissKeyboard() {
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _scrollToLatest({bool animate = false}) {
    if (_showScrollToBottom && mounted) {
      setState(() => _showScrollToBottom = false);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollCtrl.hasClients) return;
      if (_scrollCtrl.offset <= 0.5) return;
      if (animate) {
        _scrollCtrl.animateTo(
          0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      } else {
        _scrollCtrl.jumpTo(0);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(widget.controller.handleLifecycleChanged(true));
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      // iOS 选图/拉通知栏/FaceID 会触发短暂 inactive，不视为进入后台，避免误停重连与误弹本地通知
      unawaited(widget.controller.handleLifecycleChanged(false));
    }
  }

  void _onControllerChanged() {
    final switched = _syncSessionStateIfChangedSync();
    if (switched) {
      unawaited(_loadDraftForCurrentSession());
    }
    _tryConsumePendingBookmarkJump();
    // reverse=true 时最新消息位于 offset=0；用户未上翻历史且未搜索时，保持轻贴底即可
    if (!switched &&
        _pendingJumpBookmark == null &&
        _scrollCtrl.hasClients &&
        !_showScrollToBottom &&
        !_isSearching &&
        _scrollCtrl.offset > 0.5) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _scrollCtrl.hasClients &&
            !_showScrollToBottom &&
            !_isSearching &&
            _scrollCtrl.offset > 0.5) {
          _scrollCtrl.jumpTo(0);
        }
      });
    }
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients) return;
    // reverse=true：offset 即距离底部最新消息的像素距离
    final shouldShow = _scrollCtrl.offset > 180;
    if (shouldShow != _showScrollToBottom) {
      setState(() => _showScrollToBottom = shouldShow);
    }
  }

  /// 切会话/切服时立刻同步隔离待发图片、搜索状态、滚动位置与消息 Key，防止跨会话串台。
  bool _syncSessionStateIfChangedSync() {
    final key = _currentSessionKey();
    if (key == _loadedDraftSessionId) return false;
    final prevKey = _loadedDraftSessionId;
    if (prevKey != null) {
      if (_pendingImages.isNotEmpty) {
        _pendingImagesBySession[prevKey] =
            List<ChatImageAttachment>.from(_pendingImages);
      } else {
        _pendingImagesBySession.remove(prevKey);
      }
      if (_pendingFiles.isNotEmpty) {
        _pendingFilesBySession[prevKey] =
            List<ChatFileAttachment>.from(_pendingFiles);
      } else {
        _pendingFilesBySession.remove(prevKey);
      }
    }
    _loadedDraftSessionId = key;
    final restoredImages =
        _pendingImagesBySession[key] ?? const <ChatImageAttachment>[];
    final restoredFiles =
        _pendingFilesBySession[key] ?? const <ChatFileAttachment>[];
    final hadSearch = _isSearching || _searchQuery.isNotEmpty;
    if (hadSearch) {
      _searchCtrl.clear();
    }
    _messageKeys.clear();
    if (mounted) {
      setState(() {
        _pendingImages
          ..clear()
          ..addAll(restoredImages);
        _pendingFiles
          ..clear()
          ..addAll(restoredFiles);
        _showScrollToBottom = false;
        _isSearching = false;
        _searchQuery = '';
        _activeMatchCursor = 0;
        if (_pendingJumpBookmark?.sessionId != widget.controller.activeSessionId) {
          _highlightedMessageId = null;
        }
      });
    } else {
      _pendingImages
        ..clear()
        ..addAll(restoredImages);
      _pendingFiles
        ..clear()
        ..addAll(restoredFiles);
      _showScrollToBottom = false;
      _isSearching = false;
      _searchQuery = '';
      _activeMatchCursor = 0;
    }
    return true;
  }

  Future<void> _syncSessionStateIfChanged() async {
    _syncSessionStateIfChangedSync();
    await _loadDraftForCurrentSession();
  }

  Future<void> _loadDraftForCurrentSession() async {
    final targetKey = _loadedDraftSessionId;
    final draft = await widget.controller.loadDraftForActive();
    if (!mounted || targetKey != _loadedDraftSessionId) return;
    if (_inputCtrl.text != draft) {
      _inputCtrl.value = TextEditingValue(
        text: draft,
        selection: TextSelection.collapsed(offset: draft.length),
      );
    }
  }

  void _tryConsumePendingBookmarkJump() {
    final target = _pendingJumpBookmark;
    if (target == null) return;
    if (widget.controller.activeSessionId != target.sessionId) return;
    final messages = widget.controller.activeMessages;
    if (messages.isEmpty) return;
    var idx = messages.indexWhere((m) => m.id == target.id);
    if (idx < 0 && target.text.trim().isNotEmpty) {
      final needle = target.text.trim();
      idx = messages.indexWhere((m) => m.text.trim() == needle);
    }
    _pendingJumpBookmark = null;
    if (idx < 0) return;
    final hitId = messages[idx].id;
    _highlightTimer?.cancel();
    if (mounted) {
      setState(() => _highlightedMessageId = hitId);
    }
    _highlightTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted && _highlightedMessageId == hitId) {
        setState(() => _highlightedMessageId = null);
      }
    });
    _scrollToMessage(messages, idx);
  }

  Future<void> _pickAttachment() async {
    final action = await showAttachmentPickerSheet(context);
    if (action == null || !mounted) return;
    if (action == ChatAttachmentAction.file) {
      try {
        final file = await pickChatFileAttachment();
        if (file == null || !mounted) return;
        setState(() => _pendingFiles.add(file));
      } on PlatformException catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message ?? '选择文件失败：${e.code}')),
        );
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('选择文件失败：$e')),
        );
      }
      return;
    }
    final source = action == ChatAttachmentAction.camera
        ? ImageSource.camera
        : ImageSource.gallery;
    try {
      final attachment = await pickChatImageAttachment(source: source);
      if (attachment == null || !mounted) return;
      setState(() => _pendingImages.add(attachment));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('获取图片失败：$e')),
      );
    }
  }

  Future<void> _send() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty && _pendingImages.isEmpty && _pendingFiles.isEmpty) return;
    if (widget.controller.preferences.hapticEnabled) {
      HapticFeedback.lightImpact();
    }
    final imgs = List<ChatImageAttachment>.from(_pendingImages);
    final files = List<ChatFileAttachment>.from(_pendingFiles);
    _inputCtrl.clear();
    final key = _currentSessionKey();
    _pendingImagesBySession.remove(key);
    _pendingFilesBySession.remove(key);
    setState(() {
      _pendingImages.clear();
      _pendingFiles.clear();
    });
    _scrollToLatest();
    await widget.controller.sendMessage(text, images: imgs, files: files);
  }

  void _openSettings() => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SettingsScreen(controller: widget.controller),
        ),
      );

  void _openUsageStats() => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => UsageStatsScreen(controller: widget.controller),
        ),
      );

  Future<void> _openBookmarks() async {
    final jumped = await Navigator.of(context).push<BookmarkedMessage>(
      MaterialPageRoute<BookmarkedMessage>(
        builder: (_) => BookmarksScreen(controller: widget.controller),
      ),
    );
    if (!mounted || jumped == null) return;
    _pendingJumpBookmark = jumped;
    if (widget.controller.activeSessionId == jumped.sessionId) {
      _tryConsumePendingBookmarkJump();
    } else {
      await widget.controller.selectSession(jumped.sessionId);
      if (mounted) _tryConsumePendingBookmarkJump();
    }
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

  List<int> _findSearchMatches(List<ChatMessage> messages, String query) {
    final prefs = widget.controller.preferences;
    return matchChatMessageIndices(
      messages,
      query,
      searchThinking: prefs.showThinking,
      searchToolCalls: prefs.showToolCalls,
    );
  }

  void _scrollToMessage(List<ChatMessage> messages, int msgIndex) {
    scrollToMatchedMessage(
      scrollController: _scrollCtrl,
      messages: messages,
      msgIndex: msgIndex,
      messageKeys: _messageKeys,
      isMounted: () => mounted,
      reverse: true,
    );
  }

  void _stepSearchMatch(List<ChatMessage> messages, int delta) {
    final matches = _findSearchMatches(messages, _searchQuery);
    if (matches.isEmpty) return;
    final nextCursor = (_activeMatchCursor + delta) % matches.length;
    setState(() => _activeMatchCursor = nextCursor);
    _scrollToMessage(messages, matches[nextCursor]);
  }

  void _fillInput(String text, {bool focus = false}) {
    _inputCtrl.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    unawaited(widget.controller.saveDraftForActive(text));
    if (focus) {
      _inputFocusNode.requestFocus();
    }
  }

  void _applySlashCommand(SlashCommandOption cmd) =>
      _fillInput('/${cmd.name} ', focus: true);

  void _insertQuickPrompt(String prompt) {
    final current = _inputCtrl.text;
    final next = current.trim().isEmpty
        ? prompt
        : '${current.trimRight()}\n$prompt';
    _fillInput(next, focus: true);
  }

  void _hapticSelect() {
    if (widget.controller.preferences.hapticEnabled) {
      HapticFeedback.selectionClick();
    }
  }

  Future<void> _handleSafeReload() async {
    final sid = widget.controller.activeSessionId;
    if (sid != null && widget.controller.isSessionActiveOrRunning(sid)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('当前会话正在执行中，已跳过重载以保护任务不中断')),
        );
      }
      return;
    }
    await widget.controller.reloadSessionHistory(null, true);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final messages = ctrl.activeMessages;
        final perm = ctrl.currentPermission;
        final activeSid = ctrl.activeSessionId;
        final searchMatches = _isSearching
            ? _findSearchMatches(messages, _searchQuery)
            : const <int>[];
        final clampedCursor = searchMatches.isEmpty
            ? 0
            : _activeMatchCursor.clamp(0, searchMatches.length - 1);
        final activeMatchMsgIdx =
            searchMatches.isEmpty ? -1 : searchMatches[clampedCursor];
        final sessionKey = _currentSessionKey();

        return Scaffold(
          key: _scaffoldKey,
          onDrawerChanged: (isOpened) {
            if (isOpened) {
              _dismissKeyboard();
              ctrl.handleDrawerOpened();
            }
          },
          drawer: SessionDrawer(
            controller: ctrl,
            onOpenSettings: _openSettings,
            onOpenUsageStats: _openUsageStats,
            onOpenBookmarks: () => unawaited(_openBookmarks()),
          ),
          appBar: ChatAppBar(
            activeSession: ctrl.activeSession,
            phase: ctrl.phase,
            isConnected: ctrl.isConnected,
            hasActiveSession: activeSid != null,
            hasMessages: messages.isNotEmpty,
            isPinned: activeSid != null && ctrl.isPinned(activeSid),
            onOpenDrawer: () {
              _dismissKeyboard();
              _scaffoldKey.currentState?.openDrawer();
            },
            onTapTitle: ctrl.activeSession == null
                ? null
                : () => showSessionInfoSheet(
                      context: context,
                      session: ctrl.activeSession!,
                      messageCount: messages.length,
                    ),
            onSearch: () => setState(() {
              _isSearching = true;
              _activeMatchCursor = 0;
            }),
            onTogglePin: () {
              if (activeSid != null) {
                unawaited(ctrl.togglePinSession(activeSid));
              }
            },
            onExportMarkdown: _exportMarkdown,
            onReload: () => unawaited(_handleSafeReload()),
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
                    final hits = _findSearchMatches(messages, v);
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
                                  onOpenDrawer: () {
                                    _dismissKeyboard();
                                    _scaffoldKey.currentState?.openDrawer();
                                  },
                                )
                              : GestureDetector(
                                  behavior: HitTestBehavior.translucent,
                                  onTap: _dismissKeyboard,
                                  child: Align(
                                    alignment: Alignment.topCenter,
                                    child: ListView.builder(
                                      key: ValueKey('msg_list_$sessionKey'),
                                      controller: _scrollCtrl,
                                      reverse: true,
                                      shrinkWrap: messages.length <= 12,
                                      keyboardDismissBehavior:
                                          ScrollViewKeyboardDismissBehavior
                                              .onDrag,
                                      physics:
                                          const AlwaysScrollableScrollPhysics(),
                                      padding: const EdgeInsets.only(
                                        top: 8,
                                        bottom: 16,
                                      ),
                                      itemCount: messages.length,
                                      itemBuilder: (_, reversedIdx) {
                                        final i =
                                            messages.length - 1 - reversedIdx;
                                        final msg = messages[i];
                                        final isMatch =
                                            searchMatches.contains(i);
                                        final isActive = i == activeMatchMsgIdx;
                                        final isHighlighted =
                                            _highlightedMessageId == msg.id;
                                        final key = (isMatch || isHighlighted)
                                            ? _messageKeys.putIfAbsent(
                                                msg.id,
                                                GlobalKey.new,
                                              )
                                            : null;
                                        final canRetry = !ctrl.isSending &&
                                            i == messages.length - 1 &&
                                            msg.role == ChatRole.assistant &&
                                            !msg.isStreaming &&
                                            i > 0 &&
                                            messages[i - 1].role ==
                                                ChatRole.user &&
                                            (messages[i - 1]
                                                    .text
                                                    .trim()
                                                    .isNotEmpty ||
                                                messages[i - 1]
                                                    .images
                                                    .isNotEmpty);
                                        final retryPrevMsg =
                                            canRetry ? messages[i - 1] : null;
                                        return KeyedSubtree(
                                          key: key,
                                          child: MessageBubble(
                                            message: msg,
                                            isSearchMatch: isMatch,
                                            isActiveSearchMatch:
                                                isActive || isHighlighted,
                                            isBookmarked:
                                                ctrl.isMessageBookmarked(msg.id),
                                            hapticEnabled:
                                                ctrl.preferences.hapticEnabled,
                                            showThinking:
                                                ctrl.preferences.showThinking,
                                            showToolCalls:
                                                ctrl.preferences.showToolCalls,
                                            onToggleBookmark: () => unawaited(
                                              ctrl.toggleBookmark(msg),
                                            ),
                                            onRetry: retryPrevMsg == null
                                                ? null
                                                : () {
                                                    _scrollToLatest();
                                                    unawaited(
                                                      ctrl.sendMessage(
                                                        retryPrevMsg.text,
                                                        images: List<
                                                            ChatImageAttachment>.from(
                                                          retryPrevMsg.images,
                                                        ),
                                                      ),
                                                    );
                                                  },
                                            onLongPressUser: () =>
                                                showUserMessageActionsSheet(
                                              context: context,
                                              message: msg,
                                              hapticEnabled:
                                                  ctrl.preferences.hapticEnabled,
                                              onEditAndResend: (t, imgs) {
                                                if (imgs.isNotEmpty) {
                                                  setState(() {
                                                    _pendingImages
                                                      ..clear()
                                                      ..addAll(imgs);
                                                  });
                                                }
                                                _fillInput(t, focus: true);
                                              },
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ),
                          if (_showScrollToBottom)
                            Positioned(
                              right: 14,
                              bottom: 12,
                              child: Material(
                                color: Theme.of(context).brightness ==
                                        Brightness.dark
                                    ? const Color(0xFF1E2430)
                                    : Colors.white,
                                elevation: 3,
                                shadowColor:
                                    Colors.black.withValues(alpha: 0.18),
                                shape: CircleBorder(
                                  side: BorderSide(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .outlineVariant
                                        .withValues(alpha: 0.7),
                                    width: 0.8,
                                  ),
                                ),
                                child: InkWell(
                                  customBorder: const CircleBorder(),
                                  onTap: () => _scrollToLatest(animate: true),
                                  child: SizedBox(
                                    width: 38,
                                    height: 38,
                                    child: Icon(
                                      Icons.arrow_downward_rounded,
                                      size: 20,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurface,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
              ),
              if (perm != null)
                PermissionBanner(
                  request: perm,
                  hapticEnabled: ctrl.preferences.hapticEnabled,
                  sourceSessionTitle: (perm.sessionId.isNotEmpty &&
                          perm.sessionId != activeSid)
                      ? ctrl.sessionTitleFor(perm.sessionId)
                      : null,
                  onJumpToSession: (perm.sessionId.isNotEmpty &&
                          perm.sessionId != activeSid)
                      ? () => unawaited(ctrl.selectSession(perm.sessionId))
                      : null,
                  onAnswer: (optId) =>
                      ctrl.answerPermission(perm, optionId: optId),
                ),
              ComposerBar(
                controller: ctrl,
                inputController: _inputCtrl,
                inputFocusNode: _inputFocusNode,
                pendingImages: _pendingImages,
                pendingFiles: _pendingFiles,
                onRemoveImage: (i) => setState(() => _pendingImages.removeAt(i)),
                onRemoveFile: (i) => setState(() => _pendingFiles.removeAt(i)),
                onPickImage: _pickAttachment,
                onExpandInput: () => showExpandedComposerSheet(
                  context: context,
                  controller: ctrl,
                  inputController: _inputCtrl,
                  pendingImageCount:
                      _pendingImages.length + _pendingFiles.length,
                  onDraftChanged: (v) =>
                      unawaited(ctrl.saveDraftForActive(v)),
                  onSend: _send,
                ),
                onApplyCompact: () => _fillInput('/compact ', focus: true),
                onSelectSlashCommand: (cmd) =>
                    _fillInput('/${cmd.name} ', focus: true),
                onSend: _send,
                onCancel: () {
                  if (ctrl.preferences.hapticEnabled) {
                    HapticFeedback.mediumImpact();
                  }
                  unawaited(ctrl.cancelCurrentTurn());
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('已请求停止当前生成'),
                      duration: Duration(seconds: 2),
                    ),
                  );
                },
                onTapModel: () => showSelectOptionSheet(
                  context: context,
                  title: '选择模型',
                  options: ctrl.availableModels,
                  currentId: ctrl.currentModelId,
                  onSelected: (id) {
                    _hapticSelect();
                    unawaited(ctrl.switchModel(id));
                  },
                ),
                onTapThought: () => showSelectOptionSheet(
                  context: context,
                  title: '选择思考深度',
                  options: ctrl.availableThoughtLevels,
                  currentId: ctrl.currentThoughtLevel,
                  onSelected: (id) {
                    _hapticSelect();
                    unawaited(ctrl.switchThoughtLevel(id));
                  },
                ),
                onTapMode: () => showSelectOptionSheet(
                  context: context,
                  title: '选择执行模式',
                  options: ctrl.availableModes,
                  currentId: ctrl.currentModeId,
                  onSelected: (id) {
                    _hapticSelect();
                    unawaited(ctrl.switchMode(id));
                  },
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

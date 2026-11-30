/// 聊天主页面视图：承载消息时间线、流式状态条、审批/问答卡片与底部复合输入栏。
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/acp_models.dart';
import '../core/app_controller.dart';
import '../core/native_share.dart';
import 'bookmarks_screen.dart';
import 'session_drawer.dart';
import 'settings_screen.dart';
import 'usage_stats_screen.dart';
import 'widgets/adaptive_chat_scaffold.dart';
import 'widgets/chat_message_list.dart';
import 'widgets/chat_search_bar.dart';
import 'widgets/chat_status_views.dart';
import 'widgets/combined_model_sheet.dart';
import 'widgets/composer_bar.dart';
import 'widgets/composer_sheets.dart';
import 'widgets/context_quota_sheet.dart';
import 'widgets/elicitation_banner.dart';
import 'widgets/expanded_composer_sheet.dart';
import 'widgets/global_search_sheet.dart';
import 'widgets/permission_sheet.dart';
import 'widgets/plan_progress_bar.dart';
import 'widgets/refresh_feedback.dart';
import 'widgets/server_profiles_sheet.dart';
import 'widgets/workspace_inspector_sheet.dart';

part 'chat_screen_actions.dart';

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
  bool _isVoiceListening = false;
  String _voiceBaseText = '';
  Timer? _atSearchTimer;
  List<String>? _atRemoteFiles;
  String _lastAtRemoteQuery = '';
  int _permissionCursor = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_onControllerChanged);
    _scrollCtrl.addListener(_onScroll);
    _initNativeAndNoticeHooks();
    unawaited(_syncSessionStateIfChanged());
  }

  @override
  void dispose() {
    if (_isVoiceListening) {
      unawaited(stopNativeVoiceInput());
    }
    _disposeNativeHooks();
    _atSearchTimer?.cancel();
    _highlightTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_onControllerChanged);
    _scrollCtrl.dispose();
    _inputFocusNode.dispose();
    _inputCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _updateUi(VoidCallback fn) {
    if (mounted) setState(fn);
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
    _consumeControllerNotice();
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
    if (_isVoiceListening) {
      unawaited(stopNativeVoiceInput());
    }
    _atSearchTimer?.cancel();
    _atRemoteFiles = null;
    _lastAtRemoteQuery = '';
    _messageKeys.clear();
    if (mounted) {
      setState(() {
        _isVoiceListening = false;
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

  Future<void> _send() async {
    if (_isVoiceListening) {
      unawaited(stopNativeVoiceInput());
      setState(() => _isVoiceListening = false);
    }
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

  Future<void> _steerActiveTurn() async {
    if (_isVoiceListening) {
      unawaited(stopNativeVoiceInput());
      setState(() => _isVoiceListening = false);
    }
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
    await widget.controller.steerActiveTurn(text, images: imgs, files: files);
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

  void _applyAtFile(String filePath) {
    final sel = _inputCtrl.selection;
    final cursor = sel.isValid ? sel.baseOffset : _inputCtrl.text.length;
    final res = applyAtFileSuggestionWithCursor(
      _inputCtrl.text,
      filePath,
      cursorOffset: cursor,
    );
    _atSearchTimer?.cancel();
    if (_atRemoteFiles != null) {
      setState(() {
        _atRemoteFiles = null;
        _lastAtRemoteQuery = '';
      });
    }
    _inputCtrl.value = TextEditingValue(
      text: res.text,
      selection: TextSelection.collapsed(offset: res.cursorOffset),
    );
    unawaited(widget.controller.saveDraftForActive(res.text));
    _inputFocusNode.requestFocus();
  }

  void _onInputTextChanged(String v) {
    unawaited(widget.controller.saveDraftForActive(v));
    final sel = _inputCtrl.selection;
    final cursor = sel.isValid ? sel.baseOffset : v.length;
    final q = extractAtQuery(v, cursorOffset: cursor);
    if (q == null || q.isEmpty) {
      _atSearchTimer?.cancel();
      if (_atRemoteFiles != null || _lastAtRemoteQuery.isNotEmpty) {
        setState(() {
          _atRemoteFiles = null;
          _lastAtRemoteQuery = '';
        });
      }
      return;
    }
    if (!widget.controller.isConnected || q == _lastAtRemoteQuery) return;
    _atSearchTimer?.cancel();
    _atSearchTimer = Timer(const Duration(milliseconds: 180), () async {
      final hits = await widget.controller.searchWorkspaceFiles(q);
      if (!mounted) return;
      final curQ = extractAtQuery(
        _inputCtrl.text,
        cursorOffset: _inputCtrl.selection.isValid
            ? _inputCtrl.selection.baseOffset
            : _inputCtrl.text.length,
      );
      if (curQ != q) return;
      setState(() {
        _lastAtRemoteQuery = q;
        _atRemoteFiles = hits;
      });
    });
  }

  void _openWorkspaceInspector() {
    _dismissKeyboard();
    showWorkspaceInspectorSheet(
      context: context,
      controller: widget.controller,
      onMentionFile: _applyAtFile,
    );
  }

  void _applySlashCommand(SlashCommandOption cmd) {
    final sel = _inputCtrl.selection;
    final cursor = sel.isValid ? sel.baseOffset : _inputCtrl.text.length;
    final res = applySlashSuggestionWithCursor(
      _inputCtrl.text,
      cmd.name,
      cursorOffset: cursor,
    );
    _inputCtrl.value = TextEditingValue(
      text: res.text,
      selection: TextSelection.collapsed(offset: res.cursorOffset),
    );
    unawaited(widget.controller.saveDraftForActive(res.text));
    _inputFocusNode.requestFocus();
  }

  void _insertQuickPrompt(String prompt) {
    final current = _inputCtrl.text;
    final next = current.trim().isEmpty
        ? prompt
        : '${current.trimRight()}\n$prompt';
    _fillInput(next, focus: true);
  }

  /// 引用助手消息并生成 `> ` Markdown 引用块填入输入框，便于针对指定回复继续追问。
  void _quoteReply(ChatMessage msg) {
    final raw = msg.text.trim().isNotEmpty
        ? msg.text.trim()
        : (msg.thinking.trim().isNotEmpty ? msg.thinking.trim() : '上述回复');
    final clipped = raw.length > 220 ? '${raw.substring(0, 220)}…' : raw;
    final lines = clipped.split('\n').take(4).map((l) => '> $l').join('\n');
    final cur = _inputCtrl.text.trim();
    final next = cur.isEmpty ? '$lines\n\n' : '$lines\n\n$cur';
    _hapticSelect();
    _fillInput(next, focus: true);
  }

  void _hapticSelect() {
    if (widget.controller.preferences.hapticEnabled) {
      HapticFeedback.selectionClick();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final messages = ctrl.activeMessages;
        final perms = ctrl.pendingPermissions;
        final permIdx =
            perms.isEmpty ? 0 : _permissionCursor.clamp(0, perms.length - 1);
        final perm = perms.isEmpty ? null : perms[permIdx];
        final elicitation = ctrl.currentElicitation;
        final planSteps = ctrl.activePlanSteps;
        final activeSid = ctrl.activeSessionId;
        final activeTitle = ctrl.activeSession == null
            ? null
            : ctrl.displayTitleFor(ctrl.activeSession!);
        final searchMatches = _isSearching
            ? _findSearchMatches(messages, _searchQuery)
            : const <int>[];
        final clampedCursor = searchMatches.isEmpty
            ? 0
            : _activeMatchCursor.clamp(0, searchMatches.length - 1);
        final activeMatchMsgIdx =
            searchMatches.isEmpty ? -1 : searchMatches[clampedCursor];
        final sessionKey = _currentSessionKey();

        return AdaptiveChatScaffold(
          scaffoldKey: _scaffoldKey,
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
            onOpenGlobalSearch: _openGlobalSearch,
          ),
          appBarBuilder: (isWideLayout) => ChatAppBar(
            activeSession: ctrl.activeSession,
            displayTitle: activeTitle,
            phase: ctrl.phase,
            isConnected: ctrl.isConnected,
            hasActiveSession: activeSid != null,
            hasMessages: messages.isNotEmpty,
            isPinned: activeSid != null && ctrl.isPinned(activeSid),
            hideDrawerButton: isWideLayout,
            onOpenDrawer: () {
              _dismissKeyboard();
              _scaffoldKey.currentState?.openDrawer();
            },
            onTapTitle: ctrl.activeSession == null
                ? null
                : () => showSessionInfoSheet(
                      context: context,
                      session: ctrl.activeSession!,
                      displayTitle: activeTitle,
                      messageCount: messages.length,
                      additionalDirectories: ctrl.additionalDirsFor(activeSid),
                    ),
            onOpenWorkspace: _openWorkspaceInspector,
            onSearch: () => setState(() {
              _isSearching = true;
              _activeMatchCursor = 0;
            }),
            onTogglePin: () {
              if (activeSid != null) {
                unawaited(ctrl.togglePinSession(activeSid));
              }
            },
            onExportMarkdown: () => unawaited(_exportMarkdown()),
            onReload: () => unawaited(_handleSafeReload()),
          ),
          body: Column(
            children: [
              if (ctrl.phase == ConnectionPhase.reconnecting ||
                  ctrl.phase == ConnectionPhase.connecting ||
                  ctrl.phase == ConnectionPhase.error ||
                  ctrl.autoReconnectPausedReason != null)
                ConnectionStrip(
                  phase: ctrl.phase,
                  error: ctrl.errorMessage,
                  pausedReason: ctrl.autoReconnectPausedReason,
                  onRetry: ctrl.connectAndSync,
                  onOpenSettings: _openSettings,
                ),
              TopSyncProgressBar(
                visible: ctrl.isLoadingHistory && messages.isNotEmpty,
                label: '正在同步历史消息…',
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
              if (planSteps.isNotEmpty) PlanProgressBar(steps: planSteps),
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
                              : ChatMessageListView(
                                  sessionKey: sessionKey,
                                  scrollController: _scrollCtrl,
                                  controller: ctrl,
                                  messages: messages,
                                  searchMatches: searchMatches,
                                  activeMatchMsgIdx: activeMatchMsgIdx,
                                  highlightedMessageId: _highlightedMessageId,
                                  messageKeys: _messageKeys,
                                  onDismissKeyboard: _dismissKeyboard,
                                  onScrollToLatest: _scrollToLatest,
                                  onQuoteReply: _quoteReply,
                                  onScrollToMessageTop: _scrollToMessageTop,
                                  onEditAndResend: (t, imgs, files) {
                                    if (imgs.isNotEmpty || files.isNotEmpty) {
                                      setState(() {
                                        if (imgs.isNotEmpty) {
                                          _pendingImages
                                            ..clear()
                                            ..addAll(imgs);
                                        }
                                        if (files.isNotEmpty) {
                                          _pendingFiles
                                            ..clear()
                                            ..addAll(files);
                                        }
                                      });
                                    }
                                    _fillInput(t, focus: true);
                                  },
                                ),
                          if (_showScrollToBottom)
                            ScrollToBottomFab(
                              isStreaming: ctrl.isSending,
                              onTap: () => _scrollToLatest(animate: true),
                            ),
                        ],
                      ),
              ),
              if (elicitation != null)
                ElicitationBanner(
                  request: elicitation,
                  hapticEnabled: ctrl.preferences.hapticEnabled,
                  sourceSessionTitle: (elicitation.sessionId.isNotEmpty &&
                          elicitation.sessionId != activeSid)
                      ? ctrl.sessionTitleFor(elicitation.sessionId)
                      : null,
                  onJumpToSession: (elicitation.sessionId.isNotEmpty &&
                          elicitation.sessionId != activeSid)
                      ? () => unawaited(ctrl.selectSession(elicitation.sessionId))
                      : null,
                  onSubmit: (content) =>
                      ctrl.answerElicitation(elicitation, content),
                  onDecline: () => ctrl.declineElicitation(elicitation),
                  onCancel: () =>
                      ctrl.declineElicitation(elicitation, cancelled: true),
                ),
              if (perm != null)
                PermissionBanner(
                  request: perm,
                  hapticEnabled: ctrl.preferences.hapticEnabled,
                  totalCount: perms.length,
                  currentIndex: permIdx,
                  onPrev: perms.length > 1
                      ? () => setState(() => _permissionCursor =
                          (permIdx - 1 + perms.length) % perms.length)
                      : null,
                  onNext: perms.length > 1
                      ? () => setState(
                          () => _permissionCursor = (permIdx + 1) % perms.length)
                      : null,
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
              if (ctrl.activePromptSuggestions.isNotEmpty && !ctrl.isSending)
                _buildPromptSuggestionsBar(ctrl),
              ComposerBar(
                controller: ctrl,
                inputController: _inputCtrl,
                inputFocusNode: _inputFocusNode,
                pendingImages: _pendingImages,
                pendingFiles: _pendingFiles,
                outboxItems: ctrl.activeOutboxItems,
                onRemoveOutboxItem: (id) =>
                    unawaited(ctrl.removeOutboxItem(id)),
                onFlushOutbox: () => unawaited(ctrl.flushActiveOutbox()),
                onRemoveImage: (i) => setState(() => _pendingImages.removeAt(i)),
                onRemoveFile: (i) => setState(() => _pendingFiles.removeAt(i)),
                onPickImage: _pickAttachment,
                onExpandInput: () => showExpandedComposerSheet(
                  context: context,
                  controller: ctrl,
                  inputController: _inputCtrl,
                  pendingImageCount: _pendingImages.length,
                  pendingFileCount: _pendingFiles.length,
                  onDraftChanged: (v) =>
                      unawaited(ctrl.saveDraftForActive(v)),
                  onSend: _send,
                ),
                onApplyCompact: () => _fillInput('/compact ', focus: true),
                onTapContext: () => showContextQuotaSheet(
                  context: context,
                  controller: ctrl,
                  onApplyCompact: () => _fillInput('/compact ', focus: true),
                  onOpenUsageStats: _openUsageStats,
                ),
                onSelectSlashCommand: _applySlashCommand,
                onSelectAtFile: _applyAtFile,
                atFileCandidates: _atRemoteFiles,
                isVoiceListening: _isVoiceListening,
                onToggleVoice: _toggleVoiceInput,
                onSend: _send,
                onSteer: _steerActiveTurn,
                onToggleAutoApprove: () {
                  _hapticSelect();
                  ctrl.toggleSessionAutoApprove();
                },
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
                onTapModel: () => showCombinedModelSheet(
                  context: context,
                  controller: ctrl,
                  onSelectionHaptic: _hapticSelect,
                ),
                onTapThought: () => showCombinedModelSheet(
                  context: context,
                  controller: ctrl,
                  onSelectionHaptic: _hapticSelect,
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
                onInputChanged: _onInputTextChanged,
              ),
            ],
          ),
        );
      },
    );
  }
}

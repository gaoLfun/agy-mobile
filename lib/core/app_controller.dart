/// 应用核心状态编排控制器（单向依赖 AcpClient 与 LocalStore，按 Mixin 拆分会话同步与工作区能力）。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'acp_client.dart';
import 'acp_models.dart';
import 'acp_parsers.dart';
import 'command_risk.dart';
import 'deep_link_router.dart';
import 'local_notifier.dart';
import 'local_store.dart';
import 'local_store_search.dart';
import 'native_bridge.dart';
import 'outbox_mixin.dart';
import 'ws_transport.dart';

export 'acp_models.dart'
    show
        AccountQuotaItem, AccountQuotaReport, AppPreferences, BookmarkedMessage,
        BridgeNotifyConfig, CrossSessionSearchHit, DiffStat, ElicitationField,
        ElicitationFieldType, ElicitationOption, ElicitationRequestItem,
        FileDiffItem, MessageBlock, MessageBlockKind, ModelUsageStat,
        OutboxPromptItem, PlanStepItem, PromptSuggestionItem, QueuedPromptItem,
        ServerProfile, SessionProjectGroup, SessionRunStatus, ToolDetailType,
        ToolStructuredDetail, UsageStatsReport;
export 'command_risk.dart'
    show CommandRiskAssessment, CommandRiskLevel, assessPermissionRisk;
export 'deep_link_router.dart'
    show DeepLinkAction, DeepLinkRouter, ParsedDeepLink, parseDeepLink;
export 'local_notifier.dart'
    show DeviceLocalNotifier, LocalNotifier, NoopLocalNotifier;

part 'acp_updates_mixin.dart';
part 'session_sync_mixin.dart';
part 'session_resilience_mixin.dart';
part 'server_profile_mixin.dart';
part 'workspace_extras_mixin.dart';

/// 共享状态基类（按职责拆分为 SessionSyncMixin、ServerProfileMixin 与 WorkspaceExtrasMixin）。
abstract class _AppControllerState extends ChangeNotifier {
  static const int _maxLogs = 200;
  static const int _maxRawTrafficLogs = 300;

  final LocalStore store;
  final LocalNotifier notifier;
  late final AcpClient client;
  late final OutboxManager outbox;

  ServerConfig config = const ServerConfig();
  String token = '';
  String clientId = '';
  List<ServerProfile> serverProfiles = const [];
  String? activeServerId;

  ConnectionPhase phase = ConnectionPhase.disconnected;
  String? errorMessage;
  String? autoReconnectPausedReason;
  String? latestNoticeMessage;
  AcpInitializeInfo? initInfo;

  List<SessionSummary> sessions = const [];
  String? activeSessionId;
  final Map<String, List<ChatMessage>> _messagesBySession = {};
  final Map<String, List<ChatMessage>> _stagingMessages = {};
  final Map<String, DateTime> _loadTailWindowUntil = {};
  final Map<String, Timer> _loadTailFinalizeTimers = {};
  final Map<String, List<PlanStepItem>> _planBySession = {};
  final Map<String, List<PromptSuggestionItem>> _promptSuggestionsBySession = {};
  final List<ElicitationRequestItem> _elicitationQueue = [];
  final Set<String> _autoApproveSessions = {};
  ({String sessionId, String? host})? _pendingDeepLinkSession;
  String? _loadedOutboxServerId;
  bool _bootstrapped = false;
  Duration loadReplayQuietPeriod = const Duration(milliseconds: 200);
  AccountQuotaReport? accountQuota;
  bool isLoadingQuota = false;
  String? quotaError;
  final Map<String, Future<void>> _reloadInFlight = {};
  final Set<String> _materializedSessions = {};
  final Map<String, Completer<void>> _resumingCompleters = {};
  Map<String, int> _syncedSessionUpdatedAt = {};

  List<SelectOption> availableModels = const [];
  String? currentModelId;
  String? _modelConfigOptionId;
  List<SelectOption> availableModes = const [];
  String? currentModeId;
  String? tierName;
  List<SelectOption> availableThoughtLevels = const [];
  String? currentThoughtLevel;
  String? _thoughtConfigOptionId;
  Set<String> pinnedSessionIds = const {};
  Map<String, String> sessionAliases = const {};
  Set<String> archivedSessionIds = const {};
  Set<String> draftSessionIds = const {};
  List<String> recentSessionIds = const [];
  bool _lastKeepAwakeApplied = false;

  /// 轻量应用偏好通知器：供 MaterialApp 独立监听主题与字号，避免流式吐字重建根树。
  final ValueNotifier<AppPreferences> preferencesNotifier =
      ValueNotifier<AppPreferences>(const AppPreferences());

  AppPreferences get preferences => preferencesNotifier.value;
  set preferences(AppPreferences next) => preferencesNotifier.value = next;
  List<SlashCommandOption> slashCommands = const [
    SlashCommandOption(name: 'plan', description: '先制定详细实施规划'),
    SlashCommandOption(name: 'compact', description: '压缩当前对话上下文'),
    SlashCommandOption(name: 'clear', description: '开启全新对话上下文'),
    SlashCommandOption(name: 'grill-me', description: '动手前拷问方案漏洞'),
  ];

  final List<PermissionRequestItem> _permissionQueue = [];
  final List<DiagLogEntry> _logs = [];
  final List<DiagLogEntry> _rawTrafficLogs = [];
  bool captureRawTraffic = false;
  final Map<String, List<QueuedPromptItem>> _queuedPromptsBySession = {};

  UsageStatsReport? usageStats;
  String usageRange = '7d';
  bool isLoadingUsageStats = false;
  String? usageStatsError;
  int activeContextTokens = 0;
  int activeContextLimit = 1000000;
  List<BookmarkedMessage> bookmarks = const [];
  BridgeNotifyConfig bridgeNotifyConfig = const BridgeNotifyConfig();
  List<String> workspaceFiles = const [];
  String? _workspaceFilesCwd;
  final Map<String, List<String>> _sessionAdditionalDirs = {};
  final Map<String, DateTime> _turnStartedAt = {};
  final Map<String, DateTime> _thinkingStartedAt = {};
  final Map<String, int> _thinkingAccumMs = {};
  final Map<String, ({int input, int output, int cache})> _sessionLastUsage = {};
  final Map<String, ({int input, int output, int cache})> _turnBaseUsage = {};
  final Map<String, ({int input, int output, int cache})> _turnUsageDelta = {};

  final Set<String> _sendingSessionIds = {};
  final Set<String> _localPromptInFlight = {};
  final Set<String> _cancelledSessions = {};
  final Set<String> _reconcileAfterTurnFinish = {};
  final Set<String> _turnNotifiedSessions = {};
  bool isLoadingHistory = false;
  bool isRefreshingSessions = false;
  String? lastSessionRefreshError;
  String? lastHistoryReloadError;
  Set<String> remoteRunningSessionIds = const {};
  Set<String> remoteWaitingApprovalSessionIds = const {};
  final Set<String> _expandedProjectCwds = {};
  bool _drawerExpandInitialized = false;
  DateTime? _lastDrawerRefreshAt;
  bool _receivedBridgeStatusSnapshot = false;
  bool _reconnectNeedsReconcile = false;
  bool _inBackground = false;
  bool _disposed = false;
  bool _reconnectedDuringSend = false;
  Future<void>? _connectInFlight;
  Timer? _reconnectTimer;
  Timer? _streamNotifyTimer;
  DateTime? _lastStreamNotifyAt;
  int _reconnectAttempts = 0;
  DateTime? _lastResumeAt;
  int _msgSeq = 0;
  int _notifySeq = 100;

  _AppControllerState({required this.store, required this.notifier});

  String get _currentServerId =>
      (activeServerId != null && activeServerId!.isNotEmpty)
          ? activeServerId!
          : 'default';

  double get activeContextRatio => activeContextLimit > 0
      ? (activeContextTokens / activeContextLimit).clamp(0.0, 1.0)
      : 0.0;

  bool get isConnected => phase == ConnectionPhase.connected;

  List<ChatMessage> get activeMessages =>
      activeSessionId == null
          ? const []
          : List.unmodifiable(_messagesBySession[activeSessionId!] ?? const []);

  SessionSummary? get activeSession {
    final sid = activeSessionId;
    if (sid == null) return null;
    for (final s in sessions) {
      if (s.sessionId == sid) return s;
    }
    return null;
  }

  String _cwdFor(String sid) {
    for (final s in sessions) {
      if (s.sessionId == sid && s.cwd.isNotEmpty) return s.cwd;
    }
    return config.defaultCwd.trim().isEmpty ? '/root' : config.defaultCwd.trim();
  }

  void _notifySafe() {
    if (!_disposed) {
      _syncKeepScreenAwake();
      notifyListeners();
    }
  }

  /// 首帧 0ms 立即渲染，高频流式增量按 40ms 窗口合并，降低长 Markdown 重绘开销。
  void _scheduleStreamNotify() {
    if (_disposed) return;
    final now = DateTime.now();
    final last = _lastStreamNotifyAt;
    if (last == null ||
        now.difference(last) >= const Duration(milliseconds: 40)) {
      _streamNotifyTimer?.cancel();
      _streamNotifyTimer = null;
      _lastStreamNotifyAt = now;
      _notifySafe();
      return;
    }
    if (_streamNotifyTimer != null) return;
    final wait = const Duration(milliseconds: 40) - now.difference(last);
    _streamNotifyTimer = Timer(wait, () {
      _streamNotifyTimer = null;
      if (_disposed) return;
      _lastStreamNotifyAt = DateTime.now();
      _notifySafe();
    });
  }

  void _flushStreamNotify() {
    _streamNotifyTimer?.cancel();
    _streamNotifyTimer = null;
    _lastStreamNotifyAt = DateTime.now();
    _notifySafe();
  }

  void _addLog(String level, String message) {
    _logs.add(DiagLogEntry(time: DateTime.now(), level: level, message: message));
    if (_logs.length > _maxLogs) {
      _logs.removeRange(0, _logs.length - _maxLogs);
    }
  }

  Future<void> connectAndSync();
  Future<void> selectSession(String sessionId);
  Future<void> refreshSessions({bool allowAutoSync = true});
  Future<void> reloadSessionHistory([
    String? explicitSessionId,
    bool forceRefresh = false,
  ]);
  void _scheduleReconnect();
  Future<void> _ensureOutboxLoaded();
  Future<int> flushActiveOutbox();
  Future<void> _consumePendingDeepLinkSession();
  void _handleBridgeNotice(Map<String, dynamic> params);
  void _handlePromptSuggestions(Map<String, dynamic> params, {String? fallbackSid});
  Future<void> _refreshActiveContextUsage(String sid);
  Future<void> refreshBridgeNotifyConfig();
  Future<void> refreshWorkspaceFiles({bool force = false});
  void _notifyTurnCompleted(String sid);
  Future<void> _drainSessionQueue(String sid);
  void _armLoadTailWindow(String sid);
  void _cancelLoadTailWindow(String sid);
  void _applyConfigOptionsList(
    Object? rawConfigs, {
    required String targetSessionId,
  });
  ChatMessage _ensureStreamingAssistant(List<ChatMessage> list);
  void _finalizeMessageList(List<ChatMessage>? list);
  void _finalizeTurnMetrics(String sid);
  void _recordSyncedUpdatedAt(String sid, {int? overrideMs});
  void _syncKeepScreenAwake();
  void _recordRecentSession(String? sid);

  bool isSessionSending(String sid) =>
      _sendingSessionIds.contains(sid) ||
      remoteRunningSessionIds.contains(sid) ||
      remoteWaitingApprovalSessionIds.contains(sid);

  /// 当前活跃会话是否正在生成/执行（按 sessionId 隔离，切换其他会话互不干扰）。
  bool get isSending =>
      activeSessionId != null && isSessionSending(activeSessionId!);

  @visibleForTesting
  set isSending(bool value) {
    final sid = activeSessionId ?? 'default';
    if (value) {
      _sendingSessionIds.add(sid);
    } else {
      _sendingSessionIds.remove(sid);
    }
  }

  bool get hasAnySendingSession =>
      _sendingSessionIds.isNotEmpty ||
      remoteRunningSessionIds.isNotEmpty ||
      remoteWaitingApprovalSessionIds.isNotEmpty;

  SessionRunStatus sessionStatusOf(String sid) {
    if (_permissionQueue.any((p) => p.sessionId == sid) ||
        _elicitationQueue.any((e) => e.sessionId == sid) ||
        remoteWaitingApprovalSessionIds.contains(sid)) {
      return SessionRunStatus.waitingApproval;
    }
    if (_sendingSessionIds.contains(sid) ||
        remoteRunningSessionIds.contains(sid)) {
      return SessionRunStatus.running;
    }
    for (final s in sessions) {
      if (s.sessionId == sid) {
        // 已拿到桥接实时运行快照时，不轻信旧缓存里的 running/waitingApproval，防止状态串台
        if (_receivedBridgeStatusSnapshot &&
            (s.runStatus == SessionRunStatus.running ||
                s.runStatus == SessionRunStatus.waitingApproval)) {
          return SessionRunStatus.idle;
        }
        return s.runStatus;
      }
    }
    return SessionRunStatus.idle;
  }

  bool isSessionActiveOrRunning(String sid) {
    final st = sessionStatusOf(sid);
    return st == SessionRunStatus.running ||
        st == SessionRunStatus.waitingApproval;
  }
}

/// 全局应用状态协调器：
/// - 0 刷新核心：先显示 SQLite 本地缓存，回前台静默重连并优先走 session/resume；
/// - 双缓冲同步：reloadSessionHistory 使用临时缓冲区原子替换，失败无损；
/// - 竞态保护：跟踪 materializedSessions 与 resumingSessions，防止并发 load 重复回放。
class AppController extends _AppControllerState
    with
        _AcpUpdatesMixin,
        _SessionSyncMixin,
        _SessionResilienceMixin,
        _ServerProfileMixin,
        _WorkspaceExtrasMixin {
  AppController({
    required super.store,
    LocalNotifier? notifier,
    AcpWebSocketConnector? connector,
  }) : super(notifier: notifier ?? DeviceLocalNotifier()) {
    outbox = OutboxManager(
      store: store,
      serverIdResolver: () => _currentServerId,
      onChanged: _notifySafe,
    );
    client = AcpClient(
      connector: connector,
      onLog: _addLog,
      onSessionUpdate: _handleSessionUpdate,
      onPermissionRequest: _handlePermissionRequest,
      onElicitationRequest: _handleElicitationRequest,
      onBridgeEvent: _handleBridgeEvent,
      onBridgeRestarted: _handleBridgeRestarted,
      onBridgeSessionStatus: _handleBridgeSessionStatus,
      onBridgeTurnFinished: _handleBridgeTurnFinished,
      onBridgeNotice: _handleBridgeNotice,
      onPromptSuggestions: (p) => _handlePromptSuggestions(p),
      onDisconnected: _handleDisconnected,
      onRawFrame: _handleRawFrame,
    );
  }

  /// 当前活跃会话的离线纯文本待发消息列表。
  List<OutboxPromptItem> get activeOutboxItems =>
      outbox.outboxForSession(activeSessionId);

  /// 删除单条离线待发消息并持久化。
  Future<bool> removeOutboxItem(String id) => outbox.removeOutboxItem(id);

  /// 将已删除的离线待发条目重新加入发件箱并持久化。
  Future<OutboxPromptItem?> restoreOutboxItem(OutboxPromptItem item) =>
      outbox.enqueueOutbox(item.sessionId, item.text);

  List<QueuedPromptItem> get queuedPrompts {
    final sid = activeSessionId;
    if (sid == null) return const [];
    return List.unmodifiable(_queuedPromptsBySession[sid] ?? const []);
  }

  Future<void> bootstrap() async {
    await store.init();
    await notifier.init();
    serverProfiles = List.unmodifiable(await store.loadServerProfiles());
    activeServerId = await store.loadActiveServerId();
    if (serverProfiles.isNotEmpty) {
      ServerProfile matched = serverProfiles.first;
      for (final p in serverProfiles) {
        if (p.id == activeServerId) {
          matched = p;
          break;
        }
      }
      if (activeServerId != matched.id) {
        activeServerId = matched.id;
        await store.saveActiveServerId(activeServerId);
      }
      config = matched.config;
      token = await store.loadTokenForServer(matched.id);
      if (token.isEmpty) {
        token = await store.loadToken();
      }
    } else {
      config = await store.loadConfig();
      token = await store.loadToken();
    }
    await _applyBootstrapDeepLinkServerMatch();
    await _ensureOutboxLoaded();

    _syncedSessionUpdatedAt = Map<String, int>.from(
      await store.loadSyncedUpdatedAt(serverId: _currentServerId),
    );
    clientId = await store.getOrCreateClientId();
    sessions = await store.loadSessions(serverId: _currentServerId);
    bookmarks = List.unmodifiable(
      await store.loadBookmarks(serverId: _currentServerId),
    );
    pinnedSessionIds = Set.unmodifiable(
      await store.loadPinnedSessionIds(serverId: _currentServerId),
    );
    sessionAliases = Map.unmodifiable(
      await store.loadSessionAliases(serverId: _currentServerId),
    );
    archivedSessionIds = Set.unmodifiable(
      await store.loadArchivedSessionIds(serverId: _currentServerId),
    );
    preferences = await store.loadPreferences();
    final lastSid = await store.loadLastSessionId(serverId: _currentServerId);
    if (lastSid != null && lastSid.isNotEmpty) {
      activeSessionId = lastSid;
      final cached = await store.loadMessages(lastSid, serverId: _currentServerId);
      if (cached.isNotEmpty) _messagesBySession[lastSid] = cached;
    }
    await _applyBootstrapDeepLinkSession();
    await _reloadNavigationState();
    _bootstrapped = true;
    _notifySafe();
    if (config.isConfigured) {
      unawaited(connectAndSync());
    }
  }

  /// 仅用于测试与金图：注入静态展示状态。
  @visibleForTesting
  void seedForTest({
    ServerConfig? config,
    ConnectionPhase? phase,
    List<SessionSummary>? sessions,
    String? activeSessionId,
    Map<String, List<ChatMessage>>? messagesBySession,
    List<SelectOption>? models,
    String? currentModelId,
    List<SelectOption>? modes,
    String? currentModeId,
    String? tierName,
    List<SelectOption>? thoughtLevels,
    String? currentThoughtLevel,
    Set<String>? pinnedSessionIds,
    AppPreferences? preferences,
    List<PermissionRequestItem>? permissions,
    List<DiagLogEntry>? logs,
    List<ServerProfile>? serverProfiles,
    String? activeServerId,
    List<QueuedPromptItem>? queuedPrompts,
    UsageStatsReport? usageStats,
    List<DiagLogEntry>? rawTrafficLogs,
    int? activeContextTokens,
    int? activeContextLimit,
    List<BookmarkedMessage>? bookmarks,
    BridgeNotifyConfig? bridgeNotifyConfig,
    List<PlanStepItem>? planSteps,
    List<ElicitationRequestItem>? elicitations,
    AccountQuotaReport? accountQuota,
    Map<String, String>? sessionAliases,
    Set<String>? archivedSessionIds,
  }) {
    if (config != null) this.config = config;
    if (phase != null) this.phase = phase;
    if (sessions != null) this.sessions = sessions;
    if (activeSessionId != null) this.activeSessionId = activeSessionId;
    if (messagesBySession != null) {
      _messagesBySession..clear()..addAll(messagesBySession);
    }
    if (models != null) availableModels = models;
    if (currentModelId != null) this.currentModelId = currentModelId;
    if (modes != null) availableModes = modes;
    if (currentModeId != null) this.currentModeId = currentModeId;
    if (tierName != null) this.tierName = tierName;
    if (thoughtLevels != null) availableThoughtLevels = thoughtLevels;
    if (currentThoughtLevel != null) this.currentThoughtLevel = currentThoughtLevel;
    if (pinnedSessionIds != null) {
      this.pinnedSessionIds = Set.unmodifiable(pinnedSessionIds);
    }
    if (preferences != null) this.preferences = preferences;
    if (permissions != null) _permissionQueue..clear()..addAll(permissions);
    if (logs != null) _logs..clear()..addAll(logs);
    if (serverProfiles != null) this.serverProfiles = List.unmodifiable(serverProfiles);
    if (activeServerId != null) this.activeServerId = activeServerId;
    if (queuedPrompts != null) {
      final targetSid = activeSessionId ?? this.activeSessionId ?? 'default';
      _queuedPromptsBySession[targetSid] = List<QueuedPromptItem>.from(queuedPrompts);
    }
    if (usageStats != null) this.usageStats = usageStats;
    if (rawTrafficLogs != null) _rawTrafficLogs..clear()..addAll(rawTrafficLogs);
    if (activeContextTokens != null) this.activeContextTokens = activeContextTokens;
    if (activeContextLimit != null) this.activeContextLimit = activeContextLimit;
    if (bookmarks != null) this.bookmarks = List.unmodifiable(bookmarks);
    if (bridgeNotifyConfig != null) this.bridgeNotifyConfig = bridgeNotifyConfig;
    if (planSteps != null) {
      final targetSid = activeSessionId ?? this.activeSessionId ?? 'default';
      _planBySession[targetSid] = List<PlanStepItem>.unmodifiable(planSteps);
    }
    if (elicitations != null) _elicitationQueue..clear()..addAll(elicitations);
    if (accountQuota != null) this.accountQuota = accountQuota;
    if (sessionAliases != null) this.sessionAliases = Map.unmodifiable(sessionAliases);
    if (archivedSessionIds != null) {
      this.archivedSessionIds = Set.unmodifiable(archivedSessionIds);
    }
    _notifySafe();
  }

  void removeQueuedPrompt(String id) {
    var removed = false;
    for (final q in _queuedPromptsBySession.values) {
      final before = q.length;
      q.removeWhere((e) => e.id == id);
      if (q.length != before) removed = true;
    }
    if (removed) {
      _notifySafe();
    }
  }

  Future<void> sendMessage(
    String rawText, {
    List<ChatImageAttachment> images = const [],
    List<ChatFileAttachment> files = const [],
  }) async {
    final text = rawText.trim();
    if (text.isEmpty && images.isEmpty && files.isEmpty) return;

    if (activeSessionId == null) {
      if (!isConnected) {
        errorMessage = '当前未连接到服务器';
        _notifySafe();
        return;
      }
      await createNewSession();
      if (activeSessionId == null) return;
    }
    final sid = activeSessionId!;

    if (isSessionSending(sid)) {
      _queuedPromptsBySession.putIfAbsent(sid, () => []).add(
        QueuedPromptItem(
          id: 'q-${DateTime.now().millisecondsSinceEpoch}-${_msgSeq++}',
          text: text,
          images: List.unmodifiable(images),
          files: List.unmodifiable(files),
          createdAt: DateTime.now(),
        ),
      );
      unawaited(store.saveDraft(sid, '', serverId: _currentServerId));
      _setSessionHasDraft(sid, false);
      _notifySafe();
      return;
    }

    if (!isConnected) {
      if (images.isEmpty && files.isEmpty && activeSessionId != null) {
        final item = await outbox.enqueueOutbox(sid, text);
        if (item != null) {
          unawaited(store.saveDraft(sid, '', serverId: _currentServerId));
          _setSessionHasDraft(sid, false);
          errorMessage = null;
          _addLog('INFO', '当前离线，已暂存消息至会话 $sid 离线发件箱');
          _notifySafe();
        }
        return;
      }
      errorMessage = images.isNotEmpty || files.isNotEmpty
          ? '当前离线，暂仅支持纯文本离线暂存'
          : '当前未连接到服务器';
      _notifySafe();
      return;
    }

    _cancelledSessions.remove(sid);
    await _sendSingleTurn(sid, text, images: images, files: files);
    if (!_cancelledSessions.remove(sid)) {
      await _drainSessionQueue(sid);
    }
  }

  @override
  Future<void> _drainSessionQueue(String sid) async {
    while (!_disposed &&
        isConnected &&
        !isSessionSending(sid) &&
        (_queuedPromptsBySession[sid]?.isNotEmpty ?? false)) {
      final next = _queuedPromptsBySession[sid]!.removeAt(0);
      _notifySafe();
      await _sendSingleTurn(
        sid,
        next.text,
        images: next.images,
        files: next.files,
      );
    }
  }

  Future<({bool succeeded, bool acceptedRemotely})> _sendSingleTurn(
    String sid,
    String text, {
    List<ChatImageAttachment> images = const [],
    List<ChatFileAttachment> files = const [],
  }) async {
    final inflight = _resumingCompleters[sid];
    if (inflight != null && !inflight.isCompleted) {
      await inflight.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () {},
      );
    }

    if (!_materializedSessions.contains(sid)) {
      final ok = await _reattachSessionSilently(sid);
      if (!ok) {
        errorMessage = '会话恢复失败，请重试或点击重新加载历史';
        _notifySafe();
        return (succeeded: false, acceptedRemotely: false);
      }
    }

    final list = _messagesBySession.putIfAbsent(sid, () => []);
    final userMsg = ChatMessage(
      id: 'u-${DateTime.now().millisecondsSinceEpoch}-${_msgSeq++}',
      role: ChatRole.user,
      text: text,
      images: images,
      files: files,
      createdAt: DateTime.now(),
    );
    list.add(userMsg);
    _turnNotifiedSessions.remove(sid);
    _localPromptInFlight.add(sid);
    _sendingSessionIds.add(sid);
    _beginTurnMetrics(sid);
    errorMessage = null;
    _notifySafe();
    unawaited(store.saveMessages(sid, list, serverId: _currentServerId));
    unawaited(store.saveDraft(sid, '', serverId: _currentServerId));
    _setSessionHasDraft(sid, false);

    var turnSucceeded = false;
    var stillRunningRemotely = false;
    try {
      var retried = false;
      while (true) {
        _reconnectedDuringSend = false;
        try {
          await client.sendPrompt(
            sessionId: sid,
            text: text,
            images: images,
            files: files,
          );
          _recordSyncedUpdatedAt(
            sid,
            overrideMs: DateTime.now().millisecondsSinceEpoch,
          );
          turnSucceeded = true;
          break;
        } on AcpRpcException catch (e) {
          if (e.code != -1) {
            _appendSendError(list, e);
            break;
          }
          // 应用处于后台/锁屏被 iOS 暂停网络时：不插假报错气泡、不在后台硬重连，等回前台自动无缝续接
          if (_inBackground) {
            stillRunningRemotely = true;
            _addLog('INFO', '应用切后台连接暂停，服务端继续执行，回前台后自动续接');
            break;
          }
          final hasReply = _hasTurnReply(list, userMsg.id);
          if (hasReply || _reconnectedDuringSend) {
            _addLog('INFO', '回复中途网络抖动，已自动重连续接');
            await connectAndSync();
            if (!_disposed &&
                (remoteRunningSessionIds.contains(sid) ||
                    remoteWaitingApprovalSessionIds.contains(sid))) {
              stillRunningRemotely = true;
              _addLog('INFO', '重连确认任务仍在桥接端执行，保持流式接收不中断');
              break;
            }
            if (!_disposed &&
                isConnected &&
                !_materializedSessions.contains(sid)) {
              await _reattachSessionSilently(sid);
            }
            turnSucceeded = hasReply;
            break;
          }
          if (!retried) {
            retried = true;
            _addLog('WARN', '发送瞬间连接中断，正在静默重连检查状态');
            await connectAndSync();
            if (!_disposed &&
                (remoteRunningSessionIds.contains(sid) ||
                    remoteWaitingApprovalSessionIds.contains(sid))) {
              stillRunningRemotely = true;
              _addLog('INFO', '重连确认任务已在桥接端运行，跳过重发直接续接');
              break;
            }
            if (!_disposed && isConnected) {
              if (!_materializedSessions.contains(sid)) {
                final ok = await _reattachSessionSilently(sid);
                if (!ok) {
                  _appendSendError(list, '会话恢复失败');
                  break;
                }
              }
              continue;
            }
          }
          _appendSendError(list, e);
          break;
        } catch (e) {
          _appendSendError(list, e);
          break;
        }
      }
    } finally {
      if (!stillRunningRemotely) {
        _finalizeMessageList(_messagesBySession[sid], sessionId: sid);
        _sendingSessionIds.remove(sid);
      }
      unawaited(store.saveMessages(
        sid,
        _messagesBySession[sid] ?? const [],
        serverId: _currentServerId,
      ));
      _flushStreamNotify();
      if (turnSucceeded && !_disposed) {
        unawaited(_refreshActiveContextUsage(sid));
        unawaited(refreshSessions(allowAutoSync: false));
        if (_hasTurnReply(_messagesBySession[sid] ?? const [], userMsg.id)) {
          _notifyTurnCompleted(sid);
        }
        _turnNotifiedSessions.add(sid);
      }
      _localPromptInFlight.remove(sid);
    }
    return (succeeded: turnSucceeded, acceptedRemotely: stillRunningRemotely);
  }

  @override
  Future<void> switchServer(String serverId) async {
    final willSwitch =
        serverProfiles.any((p) => p.id == serverId) && activeServerId != serverId;
    if (willSwitch) {
      draftSessionIds = const {};
      recentSessionIds = const [];
    }
    await super.switchServer(serverId);
    if (_disposed || !willSwitch) return;
    await _reloadNavigationState();
    _notifySafe();
  }

  @override
  void dispose() {
    _disposed = true;
    _syncKeepScreenAwake();
    _reconnectTimer?.cancel();
    _streamNotifyTimer?.cancel();
    for (final t in _loadTailFinalizeTimers.values) {
      t.cancel();
    }
    _loadTailFinalizeTimers.clear();
    _loadTailWindowUntil.clear();
    preferencesNotifier.dispose();
    outbox.dispose();
    unawaited(client.disconnect(silent: true));
    super.dispose();
  }
}

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'acp_client.dart';
import 'acp_models.dart';
import 'acp_parsers.dart';
import 'local_notifier.dart';
import 'local_store.dart';
import 'ws_transport.dart';

export 'acp_models.dart'
    show
        AppPreferences,
        BookmarkedMessage,
        BridgeNotifyConfig,
        FileDiffItem,
        ModelUsageStat,
        QueuedPromptItem,
        ServerProfile,
        SessionProjectGroup,
        SessionRunStatus,
        UsageStatsReport;
export 'local_notifier.dart'
    show DeviceLocalNotifier, LocalNotifier, NoopLocalNotifier;

part 'session_sync_mixin.dart';
part 'server_profile_mixin.dart';

/// 共享状态基类（拆分为 SessionSyncMixin 与 ServerProfileMixin 保持单文件体量精干）。
abstract class _AppControllerState extends ChangeNotifier {
  static const int _maxLogs = 200;
  static const int _maxRawTrafficLogs = 300;

  final LocalStore store;
  final LocalNotifier notifier;
  late final AcpClient client;

  ServerConfig config = const ServerConfig();
  String token = '';
  String clientId = '';
  List<ServerProfile> serverProfiles = const [];
  String? activeServerId;

  ConnectionPhase phase = ConnectionPhase.disconnected;
  String? errorMessage;
  AcpInitializeInfo? initInfo;

  List<SessionSummary> sessions = const [];
  String? activeSessionId;
  final Map<String, List<ChatMessage>> _messagesBySession = {};
  final Map<String, List<ChatMessage>> _stagingMessages = {};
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
  AppPreferences preferences = const AppPreferences();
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

  final Set<String> _sendingSessionIds = {};
  bool isLoadingHistory = false;
  Set<String> remoteRunningSessionIds = const {};
  Set<String> remoteWaitingApprovalSessionIds = const {};
  final Set<String> _expandedProjectCwds = {};
  bool _drawerExpandInitialized = false;
  DateTime? _lastDrawerRefreshAt;
  bool _receivedBridgeStatusSnapshot = false;
  bool _inBackground = false;
  bool _disposed = false;
  bool _reconnectedDuringSend = false;
  Future<void>? _connectInFlight;
  Timer? _reconnectTimer;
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
      notifyListeners();
    }
  }

  void _addLog(String level, String message) {
    _logs.add(DiagLogEntry(time: DateTime.now(), level: level, message: message));
    if (_logs.length > _maxLogs) {
      _logs.removeRange(0, _logs.length - _maxLogs);
    }
  }

  Future<void> connectAndSync();
  Future<void> _refreshActiveContextUsage(String sid);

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
        remoteWaitingApprovalSessionIds.contains(sid)) {
      return SessionRunStatus.waitingApproval;
    }
    if (_sendingSessionIds.contains(sid) ||
        remoteRunningSessionIds.contains(sid)) {
      return SessionRunStatus.running;
    }
    for (final s in sessions) {
      if (s.sessionId == sid) return s.runStatus;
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
    with _SessionSyncMixin, _ServerProfileMixin {
  AppController({
    required super.store,
    LocalNotifier? notifier,
    AcpWebSocketConnector? connector,
  }) : super(notifier: notifier ?? DeviceLocalNotifier()) {
    client = AcpClient(
      connector: connector,
      onLog: _addLog,
      onSessionUpdate: _handleSessionUpdate,
      onPermissionRequest: _handlePermissionRequest,
      onBridgeEvent: _handleBridgeEvent,
      onBridgeRestarted: _handleBridgeRestarted,
      onBridgeSessionStatus: _handleBridgeSessionStatus,
      onBridgeTurnFinished: _handleBridgeTurnFinished,
      onDisconnected: _handleDisconnected,
      onRawFrame: _handleRawFrame,
    );
  }

  PermissionRequestItem? get currentPermission =>
      _permissionQueue.isEmpty ? null : _permissionQueue.first;

  List<DiagLogEntry> get logs => List.unmodifiable(_logs);

  List<QueuedPromptItem> get queuedPrompts {
    final sid = activeSessionId;
    if (sid == null) return const [];
    return List.unmodifiable(_queuedPromptsBySession[sid] ?? const []);
  }

  String get currentModelLabel {
    if (currentModelId == null) return '模型';
    for (final m in availableModels) {
      if (m.id == currentModelId) return m.name;
    }
    return currentModelId!;
  }

  String get currentModeLabel {
    const zhMode = {
      'default': '默认审批',
      'accept-edits': '自动改文件',
      'auto': '自动执行',
      'plan': '规划模式',
    };
    final id = currentModeId;
    if (id == null) return '模式';
    if (zhMode.containsKey(id)) return zhMode[id]!;
    for (final m in availableModes) {
      if (m.id == id) return m.name;
    }
    return id;
  }

  String get currentThoughtLabel {
    const zhThought = {
      'low': '低',
      'medium': '中',
      'high': '高',
      'xhigh': '极高',
      'max': '最高',
    };
    final id = currentThoughtLevel;
    if (id == null) return '思考';
    final lower = id.toLowerCase();
    if (zhThought.containsKey(lower)) return zhThought[lower]!;
    for (final t in availableThoughtLevels) {
      if (t.id == id) return t.name;
    }
    return id;
  }

  bool isPinned(String sid) => pinnedSessionIds.contains(sid);

  /// 左侧抽屉默认仅展开当前活跃会话所属项目（以及存在进行中/待审批会话的项目），
  /// 避免默认把所有历史项目全部摊开。
  bool isProjectGroupExpanded(SessionProjectGroup group) {
    if (!_drawerExpandInitialized && groupedSessions.isNotEmpty) {
      _drawerExpandInitialized = true;
      final active = activeSession;
      if (active != null) {
        _expandedProjectCwds.add(normalizeCwdPath(active.cwd));
      } else {
        _expandedProjectCwds.add(groupedSessions.first.cwd);
      }
    }
    if (_expandedProjectCwds.contains(group.cwd)) return true;
    return group.sessions.any((s) => isSessionActiveOrRunning(s.sessionId));
  }

  void toggleProjectGroupExpanded(String cwd) {
    if (!_drawerExpandInitialized && groupedSessions.isNotEmpty) {
      _drawerExpandInitialized = true;
      final active = activeSession;
      if (active != null) {
        _expandedProjectCwds.add(normalizeCwdPath(active.cwd));
      } else {
        _expandedProjectCwds.add(groupedSessions.first.cwd);
      }
    }
    if (!_expandedProjectCwds.add(cwd)) {
      _expandedProjectCwds.remove(cwd);
    }
    _notifySafe();
  }

  void handleDrawerOpened() {
    if (!isConnected) return;
    final now = DateTime.now();
    if (_lastDrawerRefreshAt != null &&
        now.difference(_lastDrawerRefreshAt!) < const Duration(seconds: 3)) {
      return;
    }
    _lastDrawerRefreshAt = now;
    unawaited(refreshSessions(allowAutoSync: false));
  }

  List<SessionProjectGroup> get groupedSessions {
    final buckets = <String, List<SessionSummary>>{};
    for (final s in sessions) {
      final norm = normalizeCwdPath(s.cwd);
      buckets.putIfAbsent(norm, () => []).add(s);
    }
    final groups = <SessionProjectGroup>[];
    for (final entry in buckets.entries) {
      final list = List<SessionSummary>.from(entry.value);
      list.sort((a, b) {
        final aPinned = isPinned(a.sessionId);
        final bPinned = isPinned(b.sessionId);
        if (aPinned != bPinned) return aPinned ? -1 : 1;
        return b.updatedAt.compareTo(a.updatedAt);
      });
      groups.add(SessionProjectGroup(
        projectName: projectNameFromCwd(entry.key),
        cwd: entry.key,
        sessions: List.unmodifiable(list),
      ));
    }
    groups.sort((a, b) {
      DateTime latest(List<SessionSummary> items) => items
          .map((e) => e.updatedAt)
          .reduce((x, y) => x.isAfter(y) ? x : y);
      return latest(b.sessions).compareTo(latest(a.sessions));
    });
    return List.unmodifiable(groups);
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

    _syncedSessionUpdatedAt = Map<String, int>.from(
      await store.loadSyncedUpdatedAt(),
    );
    clientId = await store.getOrCreateClientId();
    sessions = await store.loadSessions(serverId: _currentServerId);
    bookmarks = List.unmodifiable(
      await store.loadBookmarks(serverId: _currentServerId),
    );
    pinnedSessionIds = Set.unmodifiable(await store.loadPinnedSessionIds());
    preferences = await store.loadPreferences();
    final lastSid = await store.loadLastSessionId();
    if (lastSid != null && lastSid.isNotEmpty) {
      activeSessionId = lastSid;
      final cached = await store.loadMessages(
        lastSid,
        serverId: _currentServerId,
      );
      if (cached.isNotEmpty) {
        _messagesBySession[lastSid] = cached;
      }
    }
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
  }) {
    if (config != null) this.config = config;
    if (phase != null) this.phase = phase;
    if (sessions != null) this.sessions = sessions;
    if (activeSessionId != null) this.activeSessionId = activeSessionId;
    if (messagesBySession != null) {
      _messagesBySession
        ..clear()
        ..addAll(messagesBySession);
    }
    if (models != null) availableModels = models;
    if (currentModelId != null) this.currentModelId = currentModelId;
    if (modes != null) availableModes = modes;
    if (currentModeId != null) this.currentModeId = currentModeId;
    if (tierName != null) this.tierName = tierName;
    if (thoughtLevels != null) availableThoughtLevels = thoughtLevels;
    if (currentThoughtLevel != null) {
      this.currentThoughtLevel = currentThoughtLevel;
    }
    if (pinnedSessionIds != null) {
      this.pinnedSessionIds = Set.unmodifiable(pinnedSessionIds);
    }
    if (preferences != null) this.preferences = preferences;
    if (permissions != null) {
      _permissionQueue
        ..clear()
        ..addAll(permissions);
    }
    if (logs != null) {
      _logs
        ..clear()
        ..addAll(logs);
    }
    if (serverProfiles != null) {
      this.serverProfiles = List.unmodifiable(serverProfiles);
    }
    if (activeServerId != null) this.activeServerId = activeServerId;
    if (queuedPrompts != null) {
      final targetSid = activeSessionId ?? this.activeSessionId ?? 'default';
      _queuedPromptsBySession[targetSid] = List<QueuedPromptItem>.from(
        queuedPrompts,
      );
    }
    if (usageStats != null) this.usageStats = usageStats;
    if (rawTrafficLogs != null) {
      _rawTrafficLogs
        ..clear()
        ..addAll(rawTrafficLogs);
    }
    if (activeContextTokens != null) {
      this.activeContextTokens = activeContextTokens;
    }
    if (activeContextLimit != null) {
      this.activeContextLimit = activeContextLimit;
    }
    if (bookmarks != null) {
      this.bookmarks = List.unmodifiable(bookmarks);
    }
    if (bridgeNotifyConfig != null) {
      this.bridgeNotifyConfig = bridgeNotifyConfig;
    }
    _notifySafe();
  }

  @override
  Future<void> connectAndSync() {
    final existing = _connectInFlight;
    if (existing != null) return existing;
    final future = _doConnectAndSync();
    _connectInFlight = future;
    return future.whenComplete(() {
      if (identical(_connectInFlight, future)) {
        _connectInFlight = null;
      }
    });
  }

  Future<void> _doConnectAndSync() async {
    final uri = config.toUri();
    if (uri == null) {
      phase = ConnectionPhase.disconnected;
      _notifySafe();
      return;
    }
    _reconnectTimer?.cancel();
    phase =
        _reconnectAttempts > 0
            ? ConnectionPhase.reconnecting
            : ConnectionPhase.connecting;
    errorMessage = null;
    _notifySafe();

    try {
      _receivedBridgeStatusSnapshot = false;
      await client.connect(uri: uri, token: token, clientId: clientId);
      if (_disposed) return;
      initInfo = await client.initialize();
      if (_disposed) return;
      phase = ConnectionPhase.connected;
      _reconnectAttempts = 0;
      _materializedSessions.clear();
      _addLog(
        'INFO',
        '初始化成功: ${initInfo!.agentName} ${initInfo!.agentVersion}',
      );
      _notifySafe();

      await refreshSessions(allowAutoSync: false);
      if (_disposed) return;
      unawaited(refreshBridgeNotifyConfig());
      final sid = activeSessionId;
      if (sid != null && sid.isNotEmpty) {
        final bridgeRunning = remoteRunningSessionIds.contains(sid) ||
            remoteWaitingApprovalSessionIds.contains(sid);
        if (bridgeRunning) {
          // 保护运行中任务：重连发现服务端仍在跑，绝不触发 session/load 或热重启，直接无缝续流
          _sendingSessionIds.add(sid);
          _materializedSessions.add(sid);
          _addLog('INFO', '会话 $sid 正在桥接端执行中，保持流式续接（已跳过重载）');
          _notifySafe();
        } else {
          // 若桥接明确回报无运行中任务，说明后台期间本轮已结束，先复位本地发送态再决定是否拉新
          if (_receivedBridgeStatusSnapshot &&
              _sendingSessionIds.remove(sid)) {
            _finalizeMessageList(_messagesBySession[sid]);
            _notifySafe();
          }
          final hasLocal = _messagesBySession[sid]?.isNotEmpty ?? false;
          final stale = !isSessionActiveOrRunning(sid) && _isSessionStale(sid);
          if (stale || !hasLocal) {
            await reloadSessionHistory(sid, true);
          } else if (initInfo?.canResumeSession ?? true) {
            await _reattachSessionSilently(sid);
          } else {
            await reloadSessionHistory(sid, true);
          }
        }
      }
    } catch (e) {
      if (_disposed) return;
      phase = ConnectionPhase.error;
      errorMessage = '$e';
      _addLog('ERROR', '连接失败: $e');
      _notifySafe();
      _scheduleReconnect();
    }
  }

  /// App 生命周期切换处理：回前台时绝不清空本地缓存，先轻量探活，失败则静默重连 + session/resume。
  Future<void> handleLifecycleChanged(bool resumed) async {
    if (!resumed) {
      _inBackground = true;
      _reconnectTimer?.cancel();
      return;
    }
    _inBackground = false;
    final now = DateTime.now();
    if (_lastResumeAt != null &&
        now.difference(_lastResumeAt!) < const Duration(seconds: 1)) {
      return;
    }
    _lastResumeAt = now;
    if (!config.isConfigured) return;

    _addLog('INFO', '应用回到前台，保持本地画面并静默检查连接');
    if (!client.isConnected || phase != ConnectionPhase.connected) {
      await connectAndSync();
      return;
    }
    try {
      final list = await client.listSessions(
        timeout: const Duration(milliseconds: 2500),
      );
      await _applySessionList(list);
      final sid = activeSessionId;
      if (sid != null &&
          !_materializedSessions.contains(sid) &&
          !_reloadInFlight.containsKey(sid)) {
        await _reattachSessionSilently(sid);
      }
    } catch (e) {
      _addLog('WARN', '回前台探活失败，立即静默重连: $e');
      await connectAndSync();
    }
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
  }) async {
    final text = rawText.trim();
    if (text.isEmpty && images.isEmpty) return;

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
          createdAt: DateTime.now(),
        ),
      );
      unawaited(store.saveDraft(sid, ''));
      _notifySafe();
      return;
    }

    if (!isConnected) {
      errorMessage = '当前未连接到服务器';
      _notifySafe();
      return;
    }

    await _sendSingleTurn(sid, text, images: images);
    await _drainSessionQueue(sid);
  }

  Future<void> _drainSessionQueue(String sid) async {
    while (!_disposed &&
        isConnected &&
        !isSessionSending(sid) &&
        (_queuedPromptsBySession[sid]?.isNotEmpty ?? false)) {
      final next = _queuedPromptsBySession[sid]!.removeAt(0);
      _notifySafe();
      await _sendSingleTurn(sid, next.text, images: next.images);
    }
  }

  Future<void> _sendSingleTurn(
    String sid,
    String text, {
    List<ChatImageAttachment> images = const [],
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
        return;
      }
    }

    final list = _messagesBySession.putIfAbsent(sid, () => []);
    final userMsg = ChatMessage(
      id: 'u-${DateTime.now().millisecondsSinceEpoch}-${_msgSeq++}',
      role: ChatRole.user,
      text: text,
      images: images,
      createdAt: DateTime.now(),
    );
    list.add(userMsg);
    _sendingSessionIds.add(sid);
    errorMessage = null;
    _notifySafe();
    unawaited(store.saveMessages(sid, list, serverId: _currentServerId));
    unawaited(store.saveDraft(sid, ''));

    var turnSucceeded = false;
    var stillRunningRemotely = false;
    try {
      var retried = false;
      while (true) {
        _reconnectedDuringSend = false;
        try {
          await client.sendPrompt(sessionId: sid, text: text, images: images);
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
        _finalizeMessageList(_messagesBySession[sid]);
        _sendingSessionIds.remove(sid);
      }
      unawaited(store.saveMessages(
        sid,
        _messagesBySession[sid] ?? const [],
        serverId: _currentServerId,
      ));
      _notifySafe();
      if (turnSucceeded && !_disposed) {
        unawaited(_refreshActiveContextUsage(sid));
        unawaited(refreshSessions(allowAutoSync: false));
        if (_inBackground &&
            preferences.localNotificationsEnabled &&
            _hasTurnReply(_messagesBySession[sid] ?? const [], userMsg.id)) {
          final title = activeSession?.title.trim().isNotEmpty == true
              ? activeSession!.title.trim()
              : 'Agy';
          final preview =
              _lastAssistantPreview(_messagesBySession[sid] ?? const []);
          unawaited(notifier.show(
            id: _notifySeq++,
            title: '$title · 回复已完成',
            body: preview.isNotEmpty ? preview : '请返回查看最新回复',
          ));
        }
      }
    }
  }

  Future<void> cancelCurrentTurn() async {
    final sid = activeSessionId;
    if (sid == null || !isConnected) return;
    await client.cancelTurn(sid);
    _addLog('INFO', '已请求中断当前回复');
  }

  Future<void> switchModel(String modelId) async {
    final sid = activeSessionId;
    if (sid == null || !isConnected) return;
    final configId = _modelConfigOptionId ?? 'model';
    try {
      await client.setConfigOption(
        sessionId: sid,
        configId: configId,
        value: modelId,
      );
      currentModelId = modelId;
      _addLog('INFO', '已切换模型: $modelId');
      _notifySafe();
    } catch (e) {
      _addLog('WARN', '切换模型失败: $e');
      errorMessage = '切换模型失败: $e';
      _notifySafe();
    }
  }

  Future<void> switchMode(String modeId) async {
    final sid = activeSessionId;
    if (sid == null || !isConnected) return;
    try {
      await client.setMode(sessionId: sid, modeId: modeId);
      currentModeId = modeId;
      _addLog('INFO', '已切换模式: $modeId');
      _notifySafe();
    } catch (e) {
      _addLog('WARN', '切换模式失败: $e');
      errorMessage = '切换模式失败: $e';
      _notifySafe();
    }
  }

  Future<void> switchThoughtLevel(String levelId) async {
    final sid = activeSessionId;
    if (sid == null || !isConnected) return;
    final configId = _thoughtConfigOptionId ?? 'thought_level';
    try {
      await client.setConfigOption(
        sessionId: sid,
        configId: configId,
        value: levelId,
      );
      currentThoughtLevel = levelId;
      _addLog('INFO', '已切换思考深度: $levelId');
      _notifySafe();
    } catch (e) {
      _addLog('WARN', '切换思考深度失败: $e');
      errorMessage = '切换思考深度失败: $e';
      _notifySafe();
    }
  }

  Future<void> togglePinSession(String sid) async {
    final next = Set<String>.from(pinnedSessionIds);
    if (!next.add(sid)) {
      next.remove(sid);
    }
    pinnedSessionIds = Set.unmodifiable(next);
    _notifySafe();
    await store.savePinnedSessionIds(next);
  }

  Future<void> updatePreferences(AppPreferences next) async {
    preferences = next;
    _notifySafe();
    await store.savePreferences(next);
  }

  bool isMessageBookmarked(String msgId) =>
      bookmarks.any((b) => b.id == msgId);

  Future<void> toggleBookmark(ChatMessage msg) async {
    if (isMessageBookmarked(msg.id)) {
      await removeBookmark(msg.id);
      return;
    }
    final sid = activeSessionId ?? '';
    final rawTitle = activeSession?.title.trim() ?? '';
    final sessionTitle = rawTitle.isNotEmpty ? rawTitle : '未命名会话';
    final content = msg.text.isNotEmpty ? msg.text : msg.thinking;
    final item = BookmarkedMessage(
      id: msg.id,
      sessionId: sid,
      sessionTitle: sessionTitle,
      text: content,
      savedAt: DateTime.now(),
    );
    bookmarks = List.unmodifiable([item, ...bookmarks]);
    _notifySafe();
    await store.saveBookmark(item, serverId: _currentServerId);
  }

  Future<void> removeBookmark(String bookmarkId) async {
    final next = bookmarks.where((b) => b.id != bookmarkId).toList();
    if (next.length == bookmarks.length) return;
    bookmarks = List.unmodifiable(next);
    _notifySafe();
    await store.deleteBookmark(bookmarkId, serverId: _currentServerId);
  }

  Future<void> refreshBridgeNotifyConfig() async {
    if (!isConnected) return;
    try {
      final cfg = await client.fetchBridgeNotifyConfig();
      if (_disposed) return;
      bridgeNotifyConfig = cfg;
      _notifySafe();
    } catch (e) {
      if (_disposed) return;
      _addLog('WARN', '获取服务端提醒配置失败: $e');
    }
  }

  Future<void> updateBridgeNotifyConfig(BridgeNotifyConfig next) async {
    final prev = bridgeNotifyConfig;
    bridgeNotifyConfig = next;
    _notifySafe();
    if (!isConnected) return;
    try {
      final saved = await client.updateBridgeNotifyConfig(next);
      if (_disposed) return;
      bridgeNotifyConfig = saved;
      _notifySafe();
    } catch (e) {
      if (_disposed) return;
      bridgeNotifyConfig = prev;
      errorMessage = '更新提醒配置失败: $e';
      _addLog('WARN', '更新服务端提醒配置失败: $e');
      _notifySafe();
    }
  }

  Future<void> sendTestLocalNotification() async {
    await notifier.init();
    await notifier.show(
      id: 9001,
      title: 'Agy 本地提醒测试',
      body: '回复完成或需要权限审批时，将通过系统横幅提醒您。',
    );
  }

  @override
  Future<void> _refreshActiveContextUsage(String sid) async {
    if (!isConnected || _disposed || sid.isEmpty) return;
    try {
      final report = await client.fetchUsageStats(
        range: 'session',
        sessionId: sid,
      );
      if (_disposed || activeSessionId != sid) return;
      activeContextTokens = report.latestContextTokens;
      if (report.contextWindowLimit > 0) {
        activeContextLimit = report.contextWindowLimit;
      }
      _notifySafe();
    } catch (_) {}
  }

  void answerPermission(PermissionRequestItem req, {String? optionId}) {
    _permissionQueue.removeWhere((p) => p.rpcId == req.rpcId);
    client.respondPermission(
      rpcId: req.rpcId,
      optionId: optionId,
      cancelled: optionId == null,
    );
    _notifySafe();
  }

  void clearLogs() {
    _logs.clear();
    _notifySafe();
  }

  Future<String> loadDraftForActive() async {
    final sid = activeSessionId;
    if (sid == null) return '';
    return store.loadDraft(sid);
  }

  Future<void> saveDraftForActive(String text) async {
    final sid = activeSessionId;
    if (sid == null) return;
    await store.saveDraft(sid, text);
  }

  void _handlePermissionRequest(PermissionRequestItem req) {
    _permissionQueue.add(req);
    _notifySafe();
    if (_inBackground && preferences.localNotificationsEnabled) {
      unawaited(notifier.show(
        id: _notifySeq++,
        title: '需要权限审批',
        body: req.title.isNotEmpty ? req.title : '请返回应用确认操作权限',
      ));
    }
  }

  void _handleBridgeEvent(bool isReconnect, String cid) {
    if (cid.isNotEmpty) clientId = cid;
    if (isReconnect && hasAnySendingSession) {
      _reconnectedDuringSend = true;
    }
  }

  void _handleBridgeRestarted() {
    final inFlight = _reloadInFlight.keys.toSet();
    _materializedSessions.removeWhere((sid) => !inFlight.contains(sid));
    remoteRunningSessionIds = const {};
    remoteWaitingApprovalSessionIds = const {};
    _addLog('WARN', '收到 bridge_restarted，已清理非加载中会话的 materialized 状态');
    _notifySafe();
  }

  void _handleBridgeSessionStatus(
    Set<String> runningIds,
    Set<String> waitingApprovalIds,
  ) {
    _receivedBridgeStatusSnapshot = true;
    remoteRunningSessionIds = Set.unmodifiable(runningIds);
    remoteWaitingApprovalSessionIds = Set.unmodifiable(waitingApprovalIds);
    for (final sid in runningIds) {
      _sendingSessionIds.add(sid);
    }
    for (final sid in waitingApprovalIds) {
      _sendingSessionIds.add(sid);
    }
    _notifySafe();
  }

  void _handleBridgeTurnFinished(String sid, String status) {
    if (remoteRunningSessionIds.contains(sid)) {
      final next = Set<String>.from(remoteRunningSessionIds)..remove(sid);
      remoteRunningSessionIds = Set.unmodifiable(next);
    }
    final list = _messagesBySession[sid];
    if (list != null) {
      _finalizeMessageList(list);
      unawaited(store.saveMessages(sid, list, serverId: _currentServerId));
    }
    _recordSyncedUpdatedAt(
      sid,
      overrideMs: DateTime.now().millisecondsSinceEpoch,
    );
    final wasSending = _sendingSessionIds.remove(sid);
    if (wasSending || activeSessionId == sid) {
      if (!_disposed && activeSessionId == sid) {
        unawaited(_refreshActiveContextUsage(sid));
      }
      if (!_disposed &&
          _inBackground &&
          preferences.localNotificationsEnabled &&
          status == 'completed') {
        final matched = sessions.where((s) => s.sessionId == sid);
        final title = matched.isNotEmpty && matched.first.title.trim().isNotEmpty
            ? matched.first.title.trim()
            : 'Agy';
        final preview = _lastAssistantPreview(list ?? const []);
        unawaited(notifier.show(
          id: _notifySeq++,
          title: '$title · 回复已完成',
          body: preview.isNotEmpty ? preview : '请返回查看最新回复',
        ));
      }
    }
    if (!_disposed && isConnected) {
      unawaited(refreshSessions(allowAutoSync: false));
      if (_queuedPromptsBySession[sid]?.isNotEmpty ?? false) {
        unawaited(_drainSessionQueue(sid));
      }
    }
    _notifySafe();
  }

  String _lastAssistantPreview(List<ChatMessage> list) {
    for (var i = list.length - 1; i >= 0; i--) {
      final m = list[i];
      if (m.role == ChatRole.assistant) {
        final single = m.text.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (single.isNotEmpty) {
          return single.length > 80 ? '${single.substring(0, 80)}…' : single;
        }
        if (m.toolCalls.isNotEmpty) {
          return '已完成：${m.toolCalls.last.title}';
        }
      }
    }
    return '';
  }

  void _handleDisconnected(String reason) {
    phase = ConnectionPhase.disconnected;
    _materializedSessions.clear();
    _notifySafe();
    if (!_inBackground && config.isConfigured) {
      _scheduleReconnect();
    }
  }

  bool _hasTurnReply(List<ChatMessage> list, String userMsgId) {
    final idx = list.indexWhere((m) => m.id == userMsgId);
    if (idx < 0) return false;
    for (var i = idx + 1; i < list.length; i++) {
      final m = list[i];
      if (m.role == ChatRole.assistant &&
          (m.text.isNotEmpty ||
              m.thinking.isNotEmpty ||
              m.toolCalls.isNotEmpty)) {
        return true;
      }
    }
    return false;
  }

  void _appendSendError(List<ChatMessage> list, Object error) {
    _addLog('ERROR', '发送消息失败: $error');
    list.add(ChatMessage(
      id: 'sys-${DateTime.now().millisecondsSinceEpoch}-${_msgSeq++}',
      role: ChatRole.system,
      text: '发送失败：$error',
      createdAt: DateTime.now(),
    ));
  }

  void _scheduleReconnect() {
    if (_disposed || _inBackground || !config.isConfigured) return;
    _reconnectTimer?.cancel();
    _reconnectAttempts++;
    final delaySec = (_reconnectAttempts <= 1)
        ? 2
        : (_reconnectAttempts == 2 ? 4 : 8);
    phase = ConnectionPhase.reconnecting;
    _notifySafe();
    _reconnectTimer = Timer(Duration(seconds: delaySec), () {
      if (!_disposed && !_inBackground) {
        unawaited(connectAndSync());
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    unawaited(client.disconnect(silent: true));
    super.dispose();
  }
}

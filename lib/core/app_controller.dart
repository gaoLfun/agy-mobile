import 'dart:async';

import 'package:flutter/foundation.dart';

import 'acp_client.dart';
import 'acp_models.dart';
import 'acp_parsers.dart';
import 'local_store.dart';
import 'ws_transport.dart';

export 'acp_models.dart'
    show
        AppPreferences,
        FileDiffItem,
        ModelUsageStat,
        QueuedPromptItem,
        ServerProfile,
        SessionProjectGroup,
        UsageStatsReport;

part 'session_sync_mixin.dart';
part 'server_profile_mixin.dart';

/// 共享状态基类（拆分为 SessionSyncMixin 与 ServerProfileMixin 保持单文件体量精干）。
abstract class _AppControllerState extends ChangeNotifier {
  static const int _maxLogs = 200;
  static const int _maxRawTrafficLogs = 300;

  final LocalStore store;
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
  final List<QueuedPromptItem> _queuedPrompts = [];

  UsageStatsReport? usageStats;
  String usageRange = '7d';
  bool isLoadingUsageStats = false;
  String? usageStatsError;

  bool isSending = false;
  bool isLoadingHistory = false;
  bool _inBackground = false;
  bool _disposed = false;
  bool _reconnectedDuringSend = false;
  Future<void>? _connectInFlight;
  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;
  DateTime? _lastResumeAt;
  int _msgSeq = 0;

  _AppControllerState({required this.store});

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
}

/// 全局应用状态协调器：
/// - 0 刷新核心：先显示 SQLite 本地缓存，回前台静默重连并优先走 session/resume；
/// - 双缓冲同步：reloadSessionHistory 使用临时缓冲区原子替换，失败无损；
/// - 竞态保护：跟踪 materializedSessions 与 resumingSessions，防止并发 load 重复回放。
class AppController extends _AppControllerState
    with _SessionSyncMixin, _ServerProfileMixin {
  AppController({
    required super.store,
    AcpWebSocketConnector? connector,
  }) {
    client = AcpClient(
      connector: connector,
      onLog: _addLog,
      onSessionUpdate: _handleSessionUpdate,
      onPermissionRequest: _handlePermissionRequest,
      onBridgeEvent: _handleBridgeEvent,
      onDisconnected: _handleDisconnected,
      onRawFrame: _handleRawFrame,
    );
  }

  PermissionRequestItem? get currentPermission =>
      _permissionQueue.isEmpty ? null : _permissionQueue.first;

  List<DiagLogEntry> get logs => List.unmodifiable(_logs);

  List<QueuedPromptItem> get queuedPrompts => List.unmodifiable(_queuedPrompts);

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
    sessions = await store.loadSessions();
    pinnedSessionIds = Set.unmodifiable(await store.loadPinnedSessionIds());
    preferences = await store.loadPreferences();
    final lastSid = await store.loadLastSessionId();
    if (lastSid != null && lastSid.isNotEmpty) {
      activeSessionId = lastSid;
      final cached = await store.loadMessages(lastSid);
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
      _queuedPrompts
        ..clear()
        ..addAll(queuedPrompts);
    }
    if (usageStats != null) this.usageStats = usageStats;
    if (rawTrafficLogs != null) {
      _rawTrafficLogs
        ..clear()
        ..addAll(rawTrafficLogs);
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
      final sid = activeSessionId;
      if (sid != null && sid.isNotEmpty) {
        final hasLocal = _messagesBySession[sid]?.isNotEmpty ?? false;
        final stale = !isSending && _isSessionStale(sid);
        if (hasLocal && !stale && (initInfo?.canResumeSession ?? true)) {
          await _reattachSessionSilently(sid);
        } else {
          await reloadSessionHistory(sid, stale);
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
    final before = _queuedPrompts.length;
    _queuedPrompts.removeWhere((e) => e.id == id);
    if (_queuedPrompts.length != before) {
      _notifySafe();
    }
  }

  Future<void> sendMessage(
    String rawText, {
    List<ChatImageAttachment> images = const [],
  }) async {
    final text = rawText.trim();
    if (text.isEmpty && images.isEmpty) return;

    if (isSending) {
      _queuedPrompts.add(QueuedPromptItem(
        id: 'q-${DateTime.now().millisecondsSinceEpoch}-${_msgSeq++}',
        text: text,
        images: List.unmodifiable(images),
        createdAt: DateTime.now(),
      ));
      if (activeSessionId != null) {
        unawaited(store.saveDraft(activeSessionId!, ''));
      }
      _notifySafe();
      return;
    }

    if (!isConnected) {
      errorMessage = '当前未连接到服务器';
      _notifySafe();
      return;
    }

    await _sendSingleTurn(text, images: images);

    while (!_disposed && _queuedPrompts.isNotEmpty && isConnected) {
      final next = _queuedPrompts.removeAt(0);
      _notifySafe();
      await _sendSingleTurn(next.text, images: next.images);
    }
  }

  Future<void> _sendSingleTurn(
    String text, {
    List<ChatImageAttachment> images = const [],
  }) async {
    if (activeSessionId == null) {
      await createNewSession();
      if (activeSessionId == null) return;
    }
    final sid = activeSessionId!;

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
    isSending = true;
    errorMessage = null;
    _notifySafe();
    unawaited(store.saveMessages(sid, list));
    unawaited(store.saveDraft(sid, ''));

    try {
      var retried = false;
      while (true) {
        _reconnectedDuringSend = false;
        try {
          await client.sendPrompt(sessionId: sid, text: text, images: images);
          break;
        } on AcpRpcException catch (e) {
          if (e.code != -1) {
            _appendSendError(list, e);
            break;
          }
          final hasReply = _hasTurnReply(list, userMsg.id);
          if (hasReply || _reconnectedDuringSend) {
            _addLog('INFO', '回复中途网络抖动，已自动重连续接');
            await connectAndSync();
            if (!_disposed &&
                isConnected &&
                !_materializedSessions.contains(sid)) {
              await _reattachSessionSilently(sid);
            }
            break;
          }
          if (!retried) {
            retried = true;
            _addLog('WARN', '发送瞬间连接中断，正在静默重连并重发');
            await connectAndSync();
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
      _finalizeMessageList(_messagesBySession[sid]);
      isSending = false;
      unawaited(store.saveMessages(sid, _messagesBySession[sid] ?? const []));
      _notifySafe();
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
  }

  void _handleBridgeEvent(bool isReconnect, String cid) {
    if (cid.isNotEmpty) clientId = cid;
    if (isReconnect && isSending) {
      _reconnectedDuringSend = true;
    }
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

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'acp_client.dart';
import 'acp_models.dart';
import 'local_store.dart';
import 'ws_transport.dart';

export 'acp_models.dart' show AppPreferences, SessionProjectGroup;

/// 全局应用状态协调器：
/// - 0 刷新核心：先显示 SQLite 本地缓存，回前台静默重连并优先走 session/resume；
/// - 竞态保护：跟踪 materializedSessions 与 resumingSessions，防止并发 load 重复回放或异步回包拽回旧会话。
class AppController extends ChangeNotifier {
  static const int _maxLogs = 200;

  final LocalStore store;
  late final AcpClient client;

  ServerConfig config = const ServerConfig();
  String token = '';
  String clientId = '';

  ConnectionPhase phase = ConnectionPhase.disconnected;
  String? errorMessage;
  AcpInitializeInfo? initInfo;

  List<SessionSummary> sessions = const [];
  String? activeSessionId;
  final Map<String, List<ChatMessage>> _messagesBySession = {};
  final Set<String> _materializedSessions = {};
  final Map<String, Completer<void>> _resumingCompleters = {};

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

  AppController({
    required this.store,
    AcpWebSocketConnector? connector,
  }) {
    client = AcpClient(
      connector: connector,
      onLog: _addLog,
      onSessionUpdate: _handleSessionUpdate,
      onPermissionRequest: _handlePermissionRequest,
      onBridgeEvent: _handleBridgeEvent,
      onDisconnected: _handleDisconnected,
    );
  }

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

  PermissionRequestItem? get currentPermission =>
      _permissionQueue.isEmpty ? null : _permissionQueue.first;

  List<DiagLogEntry> get logs => List.unmodifiable(_logs);

  bool get isConnected => phase == ConnectionPhase.connected;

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
      final norm = _normalizeCwd(s.cwd);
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
        projectName: _projectNameFromCwd(entry.key),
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
    config = await store.loadConfig();
    token = await store.loadToken();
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
    _notifySafe();
  }

  Future<void> saveServerAndConnect({
    required ServerConfig nextConfig,
    required String nextToken,
  }) async {
    config = nextConfig;
    token = nextToken.trim();
    await store.saveConfig(config);
    await store.saveToken(token);
    notifyListeners();
    await connectAndSync();
  }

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

      await refreshSessions();
      if (_disposed) return;
      final sid = activeSessionId;
      if (sid != null && sid.isNotEmpty) {
        final hasLocal = _messagesBySession[sid]?.isNotEmpty ?? false;
        if (hasLocal && (initInfo?.canResumeSession ?? true)) {
          await _reattachSessionSilently(sid);
        } else {
          await reloadSessionHistory(sid);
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
      if (sid != null && !_materializedSessions.contains(sid)) {
        await _reattachSessionSilently(sid);
      }
    } catch (e) {
      _addLog('WARN', '回前台探活失败，立即静默重连: $e');
      await connectAndSync();
    }
  }

  Future<void> refreshSessions() async {
    if (!isConnected) return;
    try {
      final list = await client.listSessions();
      await _applySessionList(list);
    } catch (e) {
      _addLog('WARN', '获取会话列表失败: $e');
    }
  }

  Future<void> _applySessionList(List<SessionSummary> list) async {
    if (list.isEmpty) return;
    sessions = list;
    unawaited(store.saveSessions(list));
    if (activeSessionId == null && sessions.isNotEmpty) {
      activeSessionId = sessions.first.sessionId;
      unawaited(store.saveLastSessionId(activeSessionId));
      final cached = await store.loadMessages(activeSessionId!);
      if (cached.isNotEmpty) {
        _messagesBySession[activeSessionId!] = cached;
      }
    }
    _notifySafe();
  }

  Future<void> selectSession(String sessionId) async {
    if (activeSessionId == sessionId) return;
    activeSessionId = sessionId;
    unawaited(store.saveLastSessionId(sessionId));

    if (!_messagesBySession.containsKey(sessionId)) {
      final cached = await store.loadMessages(sessionId);
      if (cached.isNotEmpty) {
        _messagesBySession[sessionId] = cached;
      }
    }
    notifyListeners();

    if (!isConnected) return;
    final hasLocal = (_messagesBySession[sessionId]?.isNotEmpty ?? false);
    if (hasLocal && (initInfo?.canResumeSession ?? true)) {
      await _reattachSessionSilently(sessionId);
    } else {
      await reloadSessionHistory(sessionId);
    }
  }

  Future<void> createNewSession({String? cwd}) async {
    if (!isConnected) return;
    final targetCwd =
        (cwd != null && cwd.trim().isNotEmpty)
            ? cwd.trim()
            : (config.defaultCwd.trim().isEmpty ? '/root' : config.defaultCwd.trim());
    try {
      final meta = await client.newSession(cwd: targetCwd);
      final summary = SessionSummary(
        sessionId: meta.sessionId,
        title: '新对话',
        cwd: targetCwd,
        updatedAt: DateTime.now(),
      );
      sessions = [summary, ...sessions.where((s) => s.sessionId != meta.sessionId)];
      activeSessionId = meta.sessionId;
      _messagesBySession[meta.sessionId] = [];
      _materializedSessions.add(meta.sessionId);
      _applyMetadata(meta, targetSessionId: meta.sessionId);
      unawaited(store.saveSessions(sessions));
      unawaited(store.saveLastSessionId(meta.sessionId));
      notifyListeners();
    } catch (e) {
      _addLog('ERROR', '新建会话失败: $e');
      errorMessage = '新建会话失败: $e';
      notifyListeners();
    }
  }

  /// 仅用于显式刷新历史，或首次打开本地无缓存会话。
  Future<void> reloadSessionHistory([String? explicitSessionId]) async {
    final sid = explicitSessionId ?? activeSessionId;
    if (sid == null || !isConnected) return;
    final cwd = _cwdFor(sid);
    isLoadingHistory = true;
    notifyListeners();
    // 使用临时清空再流式回放语义（仅在用户主动刷新或空缓存时发生）
    _messagesBySession[sid] = [];
    try {
      final meta = await client.loadSession(sessionId: sid, cwd: cwd);
      _materializedSessions.add(sid);
      _applyMetadata(meta, targetSessionId: sid);
      _finalizeStreamingMessages(sid);
      unawaited(store.saveMessages(sid, _messagesBySession[sid] ?? const []));
    } catch (e) {
      _addLog('WARN', '加载历史失败: $e');
    } finally {
      isLoadingHistory = false;
      notifyListeners();
    }
  }

  Future<void> sendMessage(
    String rawText, {
    List<ChatImageAttachment> images = const [],
  }) async {
    final text = rawText.trim();
    if (text.isEmpty && images.isEmpty) return;
    if (!isConnected) {
      errorMessage = '当前未连接到服务器';
      notifyListeners();
      return;
    }

    if (activeSessionId == null) {
      await createNewSession();
      if (activeSessionId == null) return;
    }
    final sid = activeSessionId!;

    // 先等待正在进行的静默 resume，避免并发触发 load 导致历史重复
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
        notifyListeners();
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
      _finalizeStreamingMessages(sid);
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
      notifyListeners();
    } catch (e) {
      _addLog('WARN', '切换模型失败: $e');
      errorMessage = '切换模型失败: $e';
      notifyListeners();
    }
  }

  Future<void> switchMode(String modeId) async {
    final sid = activeSessionId;
    if (sid == null || !isConnected) return;
    try {
      await client.setMode(sessionId: sid, modeId: modeId);
      currentModeId = modeId;
      _addLog('INFO', '已切换模式: $modeId');
      notifyListeners();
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
    notifyListeners();
  }

  void clearLogs() {
    _logs.clear();
    notifyListeners();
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

  // ---- 内部状态流转 ----

  Future<bool> _reattachSessionSilently(String sid) async {
    if (!isConnected) return false;
    final existing = _resumingCompleters[sid];
    if (existing != null) {
      await existing.future;
      return _materializedSessions.contains(sid);
    }
    final completer = Completer<void>();
    _resumingCompleters[sid] = completer;
    try {
      final meta = await client.resumeSession(sessionId: sid, cwd: _cwdFor(sid));
      _materializedSessions.add(sid);
      // 若用户已切走其他会话，只标 materialized，绝不把界面拽回旧会话
      _applyMetadata(meta, targetSessionId: sid);
      _addLog('INFO', '已静默附着会话 $sid（0 清屏）');
      notifyListeners();
      return true;
    } on AcpRpcException catch (e) {
      if (e.code == -32601) {
        _addLog('WARN', '服务端不支持 session/resume，回落到 session/load');
        await reloadSessionHistory(sid);
        return _materializedSessions.contains(sid);
      }
      _addLog('WARN', 'session/resume 失败: $e');
      return false;
    } catch (e) {
      _addLog('WARN', '静默附着异常: $e');
      return false;
    } finally {
      if (!completer.isCompleted) completer.complete();
      _resumingCompleters.remove(sid);
    }
  }

  void _applyMetadata(AcpSessionMetadata meta, {required String targetSessionId}) {
    if (meta.tierName != null) {
      tierName = meta.tierName;
    }
    if (activeSessionId != targetSessionId) return;
    if (meta.models.isNotEmpty) {
      availableModels = meta.models;
    }
    if (meta.currentModelId != null) {
      currentModelId = meta.currentModelId;
    }
    if (meta.modelConfigOptionId != null) {
      _modelConfigOptionId = meta.modelConfigOptionId;
    }
    if (meta.modes.isNotEmpty) {
      availableModes = meta.modes;
    }
    if (meta.currentModeId != null) {
      currentModeId = meta.currentModeId;
    }
    if (meta.thoughtLevels.isNotEmpty) {
      availableThoughtLevels = meta.thoughtLevels;
    }
    if (meta.currentThoughtLevel != null) {
      currentThoughtLevel = meta.currentThoughtLevel;
    }
    if (meta.thoughtConfigOptionId != null) {
      _thoughtConfigOptionId = meta.thoughtConfigOptionId;
    }
  }

  void _handleSessionUpdate(Map<String, dynamic> params) {
    final sid = (params['sessionId'] as String?) ?? activeSessionId;
    final update = params['update'];
    if (sid == null || update is! Map<String, dynamic>) return;
    final kind = (update['sessionUpdate'] as String?) ?? '';
    final list = _messagesBySession.putIfAbsent(sid, () => []);

    switch (kind) {
      case 'user_message_chunk':
        final text = _extractText(update['content']);
        if (text.isEmpty) return;
        if (list.isNotEmpty && list.last.role == ChatRole.user && list.last.isStreaming) {
          list[list.length - 1] = list.last.copyWith(text: list.last.text + text);
        } else {
          list.add(ChatMessage(
            id: 'h-u-${_msgSeq++}',
            role: ChatRole.user,
            text: text,
            createdAt: DateTime.now(),
            isStreaming: true,
          ));
        }
        break;

      case 'agent_thought_chunk':
        final delta = _extractText(update['content']);
        if (delta.isEmpty) return;
        final last = _ensureStreamingAssistant(list);
        list[list.length - 1] = last.copyWith(thinking: last.thinking + delta);
        break;

      case 'agent_message_chunk':
        final delta = _extractText(update['content']);
        if (delta.isEmpty) return;
        final last = _ensureStreamingAssistant(list);
        list[list.length - 1] = last.copyWith(text: last.text + delta);
        break;

      case 'tool_call':
      case 'tool_call_update':
        final tid = (update['toolCallId'] as String?) ?? 'tc-${_msgSeq++}';
        final title = (update['title'] as String?) ?? '';
        final toolKind = (update['kind'] as String?) ?? '';
        final status = (update['status'] as String?) ?? 'in_progress';
        final detail = _extractToolDetail(update);
        final last = _ensureStreamingAssistant(list);
        final tools = List<ToolCallItem>.from(last.toolCalls);
        final idx = tools.indexWhere((t) => t.toolCallId == tid);
        if (idx >= 0) {
          tools[idx] = tools[idx].copyWith(
            title: title.isNotEmpty ? title : null,
            kind: toolKind.isNotEmpty ? toolKind : null,
            status: status,
            detail: detail ?? tools[idx].detail,
          );
        } else {
          tools.add(ToolCallItem(
            toolCallId: tid,
            title: title.isNotEmpty ? title : '工具调用',
            kind: toolKind,
            status: status,
            detail: detail,
          ));
        }
        list[list.length - 1] = last.copyWith(toolCalls: tools);
        break;

      case 'available_commands_update':
        final cmds = update['availableCommands'];
        if (cmds is List && cmds.isNotEmpty) {
          final parsed = <SlashCommandOption>[];
          for (final c in cmds) {
            if (c is Map<String, dynamic> && (c['name'] as String?)?.isNotEmpty == true) {
              parsed.add(SlashCommandOption(
                name: c['name'] as String,
                description: (c['description'] as String?) ?? '',
              ));
            }
          }
          if (parsed.isNotEmpty) slashCommands = parsed;
        }
        break;

      case 'current_mode_update':
        final mid = update['currentModeId'] as String?;
        if (mid != null && sid == activeSessionId) {
          currentModeId = mid;
        }
        break;

      default:
        return;
    }

    if (sid == activeSessionId) {
      notifyListeners();
    }
  }

  ChatMessage _ensureStreamingAssistant(List<ChatMessage> list) {
    if (list.isNotEmpty &&
        list.last.role == ChatRole.assistant &&
        list.last.isStreaming) {
      return list.last;
    }
    if (list.isNotEmpty && list.last.isStreaming) {
      list[list.length - 1] = list.last.copyWith(isStreaming: false);
    }
    final created = ChatMessage(
      id: 'a-${DateTime.now().millisecondsSinceEpoch}-${_msgSeq++}',
      role: ChatRole.assistant,
      text: '',
      createdAt: DateTime.now(),
      isStreaming: true,
    );
    list.add(created);
    return created;
  }

  void _finalizeStreamingMessages(String sid) {
    final list = _messagesBySession[sid];
    if (list == null) return;
    list.removeWhere(
      (m) =>
          m.role == ChatRole.assistant &&
          m.text.trim().isEmpty &&
          m.thinking.trim().isEmpty &&
          m.toolCalls.isEmpty &&
          m.images.isEmpty,
    );
    for (var i = 0; i < list.length; i++) {
      if (list[i].isStreaming) {
        list[i] = list[i].copyWith(isStreaming: false);
      }
    }
  }

  void _handlePermissionRequest(PermissionRequestItem req) {
    _permissionQueue.add(req);
    notifyListeners();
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

  String _normalizeCwd(String raw) {
    var trimmed = raw.trim();
    if (trimmed.isEmpty) return '/root';
    while (trimmed.length > 1 && trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  String _projectNameFromCwd(String cwd) {
    if (cwd == '/root') return '主目录 (/root)';
    if (cwd == '/') return '根目录 (/)';
    final idx = cwd.lastIndexOf('/');
    if (idx < 0 || idx == cwd.length - 1) return cwd;
    return cwd.substring(idx + 1);
  }

  void _notifySafe() {
    if (!_disposed) {
      notifyListeners();
    }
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

  String _cwdFor(String sid) {
    for (final s in sessions) {
      if (s.sessionId == sid && s.cwd.isNotEmpty) return s.cwd;
    }
    return config.defaultCwd.trim().isEmpty ? '/root' : config.defaultCwd.trim();
  }

  String _extractText(dynamic content) {
    if (content is String) return content;
    if (content is Map<String, dynamic>) {
      if (content['type'] == 'text' && content['text'] is String) {
        return content['text'] as String;
      }
      if (content['text'] is String) return content['text'] as String;
    }
    return '';
  }

  String? _extractToolDetail(Map<String, dynamic> update) {
    final content = update['content'];
    if (content is List && content.isNotEmpty) {
      final parts = <String>[];
      for (final item in content) {
        if (item is Map<String, dynamic>) {
          final inner = item['content'];
          final t = _extractText(inner ?? item);
          if (t.isNotEmpty) parts.add(t);
        }
      }
      if (parts.isNotEmpty) {
        final joined = parts.join('\n');
        return joined.length > 400 ? '${joined.substring(0, 400)}…' : joined;
      }
    }
    return null;
  }

  void _addLog(String level, String message) {
    _logs.add(DiagLogEntry(time: DateTime.now(), level: level, message: message));
    if (_logs.length > _maxLogs) {
      _logs.removeRange(0, _logs.length - _maxLogs);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    unawaited(client.disconnect(silent: true));
    super.dispose();
  }
}

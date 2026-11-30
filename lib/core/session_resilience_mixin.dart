part of 'app_controller.dart';

/// 会话韧性能力：离线发件箱冲刷、iOS 后台宽限优雅断连与深链/通知会话直达。
mixin _SessionResilienceMixin on _AppControllerState {
  AppController get _self => this as AppController;

  @override
  Future<void> _ensureOutboxLoaded() async {
    final sid = _currentServerId;
    if (_loadedOutboxServerId == sid) return;
    _loadedOutboxServerId = sid;
    await outbox.loadOutboxFromStore();
  }

  /// 顺序冲刷当前活跃会话的离线待发消息（发送失败或未完成则中止并保留剩余条目）。
  @override
  Future<int> flushActiveOutbox() async {
    final sid = activeSessionId;
    if (_disposed || sid == null || sid.isEmpty || !isConnected) return 0;
    await _ensureOutboxLoaded();
    return outbox.drainSession(
      sid,
      sender: (item) async {
        if (_disposed || !isConnected || isSessionSending(item.sessionId)) {
          return false;
        }
        if (activeSessionId != item.sessionId) {
          await selectSession(item.sessionId);
        }
        final res = await _self._sendSingleTurn(item.sessionId, item.text);
        if (!res.succeeded && res.acceptedRemotely) {
          await outbox.removeOutboxItem(item.id);
          return false;
        }
        return res.succeeded;
      },
    );
  }

  @override
  void _syncKeepScreenAwake() {
    final wantAwake =
        !_disposed && !_inBackground && preferences.keepScreenAwake && isSending;
    if (_lastKeepAwakeApplied == wantAwake) return;
    _lastKeepAwakeApplied = wantAwake;
    unawaited(setKeepScreenAwakeNative(wantAwake));
  }

  /// 响应 iOS 后台宽限任务即将到期：先上报 `background` 状态，再优雅断开不触发自动重连。
  Future<void> handleBackgroundGraceExpiring() async {
    _inBackground = true;
    _syncKeepScreenAwake();
    _reconnectTimer?.cancel();
    if (client.isConnected) {
      client.sendBridgeClientState('background');
      await client.disconnect(silent: true);
    }
    phase = ConnectionPhase.disconnected;
    _materializedSessions.clear();
    _addLog('INFO', 'iOS 后台宽限即将到期，已上报 background 并优雅断连');
    _notifySafe();
  }

  /// 预约或立即直达深链/本地通知指定会话（冷启动不被 lastSessionId 覆盖，热启动即刻切换）。
  Future<void> queueDeepLinkSession(String sessionId, {String? host}) async {
    final sid = sessionId.trim();
    if (sid.isEmpty) return;
    final cleanHost = host?.trim();
    final normalizedHost =
        (cleanHost != null && cleanHost.isNotEmpty) ? cleanHost : null;
    _pendingDeepLinkSession = (sessionId: sid, host: normalizedHost);

    if (!_bootstrapped) return;

    final matched = matchServerProfileByHost(serverProfiles, normalizedHost);
    if (matched != null && matched.id != activeServerId) {
      await _self.switchServer(matched.id);
      return;
    }

    if (isConnected) {
      _pendingDeepLinkSession = null;
      await selectSession(sid);
      return;
    }

    activeSessionId = sid;
    final cached = await store.loadMessages(sid, serverId: _currentServerId);
    if (cached.isNotEmpty) {
      _messagesBySession[sid] = cached;
    }
    _notifySafe();
  }

  Future<void> _applyBootstrapDeepLinkServerMatch() async {
    final pending = _pendingDeepLinkSession;
    if (pending == null || pending.host == null) return;
    final matched = matchServerProfileByHost(serverProfiles, pending.host);
    if (matched == null || matched.id == activeServerId) return;
    activeServerId = matched.id;
    await store.saveActiveServerId(matched.id);
    config = matched.config;
    token = await store.loadTokenForServer(matched.id);
    if (token.isEmpty) {
      token = await store.loadToken();
    }
  }

  Future<void> _applyBootstrapDeepLinkSession() async {
    final pending = _pendingDeepLinkSession;
    if (pending == null) return;
    activeSessionId = pending.sessionId;
    final cached = await store.loadMessages(
      pending.sessionId,
      serverId: _currentServerId,
    );
    if (cached.isNotEmpty) {
      _messagesBySession[pending.sessionId] = cached;
    }
  }

  @override
  Future<void> _consumePendingDeepLinkSession() async {
    final pending = _pendingDeepLinkSession;
    if (pending == null || !isConnected) return;
    final matched = matchServerProfileByHost(serverProfiles, pending.host);
    if (matched != null && matched.id != activeServerId) {
      await _self.switchServer(matched.id);
      return;
    }
    _pendingDeepLinkSession = null;
    if (activeSessionId != pending.sessionId) {
      await selectSession(pending.sessionId);
    }
  }

  /// 当前活跃会话的快捷建议提示词列表（来自 `prompt_suggestions_update`）。
  List<PromptSuggestionItem> get activePromptSuggestions {
    final sid = activeSessionId;
    if (sid == null) return const [];
    return List.unmodifiable(_promptSuggestionsBySession[sid] ?? const []);
  }

  /// 消费或清空最新一条桥接/会话提示消息。
  void clearLatestNotice() {
    if (latestNoticeMessage == null) return;
    latestNoticeMessage = null;
    _notifySafe();
  }

  @override
  void _handleBridgeNotice(Map<String, dynamic> params) {
    final msg = (params['message'] as String?)?.trim() ?? '';
    if (msg.isEmpty) return;
    latestNoticeMessage = msg;
    _addLog('INFO', '收到服务端提示: $msg');
    _notifySafe();
  }

  @override
  void _handlePromptSuggestions(
    Map<String, dynamic> params, {
    String? fallbackSid,
  }) {
    final sid = (params['sessionId'] as String?) ?? fallbackSid ?? activeSessionId;
    if (sid == null || sid.isEmpty) return;
    final raw = params['suggestions'] ?? params['promptSuggestions'];
    final items = parsePromptSuggestions(raw);
    if (items.isEmpty) {
      _promptSuggestionsBySession.remove(sid);
    } else {
      _promptSuggestionsBySession[sid] = items;
    }
    if (sid == activeSessionId) {
      _notifySafe();
    }
  }

  /// App 生命周期切换处理：回前台时绝不清空本地缓存，先轻量探活，失败则静默重连 + session/resume。
  Future<void> handleLifecycleChanged(bool resumed) async {
    if (!resumed) {
      _inBackground = true;
      _syncKeepScreenAwake();
      _reconnectTimer?.cancel();
      if (isConnected) {
        client.sendBridgeClientState('background');
      }
      return;
    }
    _inBackground = false;
    _syncKeepScreenAwake();
    final now = DateTime.now();
    if (_lastResumeAt != null &&
        now.difference(_lastResumeAt!) < const Duration(seconds: 1)) {
      return;
    }
    _lastResumeAt = now;
    if (!config.isConfigured || autoReconnectPausedReason != null) return;

    _addLog('INFO', '应用回到前台，保持本地画面并静默检查连接');
    if (!client.isConnected || phase != ConnectionPhase.connected) {
      await connectAndSync();
      return;
    }
    try {
      client.sendBridgeClientState('foreground');
      final list = await client.listSessions(
        timeout: const Duration(milliseconds: 2500),
      );
      await _self._applySessionList(list);
      final sid = activeSessionId;
      if (sid != null &&
          !_materializedSessions.contains(sid) &&
          !_reloadInFlight.containsKey(sid)) {
        await _self._reattachSessionSilently(sid);
      }
    } catch (e) {
      _addLog('WARN', '回前台探活失败，立即静默重连: $e');
      await connectAndSync();
    }
  }

  void _handleDisconnected(String reason) {
    phase = ConnectionPhase.disconnected;
    _materializedSessions.clear();
    if (client.lastCloseReason == 'superseded' ||
        reason.contains('superseded')) {
      autoReconnectPausedReason = 'superseded';
      errorMessage = '当前连接已被其他设备接管，已暂停自动重连';
      _addLog('WARN', '连接已被其他端接管（superseded），已暂停自动重连');
      _notifySafe();
      return;
    }
    _notifySafe();
    if (!_inBackground &&
        config.isConfigured &&
        autoReconnectPausedReason == null) {
      _scheduleReconnect();
    }
  }

  @override
  void _scheduleReconnect() {
    if (_disposed ||
        _inBackground ||
        !config.isConfigured ||
        autoReconnectPausedReason != null) {
      return;
    }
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

  /// 中断当前活跃会话的生成流。
  Future<void> cancelCurrentTurn() async {
    final sid = activeSessionId;
    if (sid == null || !isConnected) return;
    // 主动停止时暂停自动续发剩余排队消息，保留排队条交由用户决策
    _cancelledSessions.add(sid);
    await client.cancelTurn(sid);
    _addLog('INFO', '已请求中断当前回复');
  }

  bool _hasTurnReply(List<ChatMessage> list, String userMsgId) {
    final idx = list.indexWhere((m) => m.id == userMsgId);
    if (idx < 0) return false;
    for (var i = idx + 1; i < list.length; i++) {
      final m = list[i];
      if (m.role == ChatRole.assistant &&
          (m.text.isNotEmpty ||
              m.thinking.isNotEmpty ||
              m.toolCalls.isNotEmpty ||
              m.isCompaction ||
              m.blocks.isNotEmpty)) {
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
}

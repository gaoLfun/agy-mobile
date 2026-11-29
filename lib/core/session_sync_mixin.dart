part of 'app_controller.dart';

/// 连接重连、生命周期、桥接事件同步、双缓冲历史回放与 session/update 处理。
mixin _SessionSyncMixin on _AppControllerState {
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
      _reconnectNeedsReconcile = false;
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
      unawaited(refreshWorkspaceFiles());
      if (_reconnectNeedsReconcile) {
        // 后台并发运行中的全部会话均挂入收尾对齐集合，避免漏掉非当前聚焦会话
        _reconcileAfterTurnFinish.addAll(remoteRunningSessionIds);
        _reconcileAfterTurnFinish.addAll(remoteWaitingApprovalSessionIds);
      }
      final sid = activeSessionId;
      if (sid != null && sid.isNotEmpty) {
        final bridgeRunning = remoteRunningSessionIds.contains(sid) ||
            remoteWaitingApprovalSessionIds.contains(sid);
        final hasLocal = _messagesBySession[sid]?.isNotEmpty ?? false;
        if (bridgeRunning) {
          // 保护运行中任务：重连发现服务端仍在跑，绝不触发 session/load 或热重启，直接无缝续流
          if (_reconnectNeedsReconcile || !hasLocal) {
            _reconcileAfterTurnFinish.add(sid);
          }
          _sendingSessionIds.add(sid);
          _materializedSessions.add(sid);
          _turnNotifiedSessions.remove(sid);
          _addLog('INFO', '会话 $sid 正在桥接端执行中，保持流式续接（已跳过重载）');
          _notifySafe();
        } else {
          // 若桥接明确回报无运行中任务，说明后台期间本轮已结束，先复位本地发送态再决定是否拉新
          if (_receivedBridgeStatusSnapshot &&
              _sendingSessionIds.remove(sid)) {
            _finalizeMessageList(_messagesBySession[sid]);
            _notifySafe();
          }
          final pendingReconcile = _reconcileAfterTurnFinish.remove(sid);
          final stale = !isSessionActiveOrRunning(sid) && _isSessionStale(sid);
          if (_reconnectNeedsReconcile ||
              pendingReconcile ||
              stale ||
              !hasLocal) {
            await reloadSessionHistory(sid, true);
          } else if (initInfo?.canResumeSession ?? true) {
            await _reattachSessionSilently(sid);
          } else {
            await reloadSessionHistory(sid, true);
          }
        }
      }
      _reconnectNeedsReconcile = false;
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

  @override
  Future<void> refreshSessions({bool allowAutoSync = true}) async {
    if (!isConnected) return;
    try {
      final list = await client.listSessions();
      await _applySessionList(list, allowAutoSync: allowAutoSync);
    } catch (e) {
      _addLog('WARN', '获取会话列表失败: $e');
    }
  }

  Future<void> _applySessionList(
    List<SessionSummary> list, {
    bool allowAutoSync = true,
  }) async {
    if (list.isEmpty) return;
    sessions = list;
    unawaited(store.saveSessions(list, serverId: _currentServerId));
    if (activeSessionId == null && sessions.isNotEmpty) {
      activeSessionId = sessions.first.sessionId;
      unawaited(store.saveLastSessionId(
        activeSessionId,
        serverId: _currentServerId,
      ));
      final cached = await store.loadMessages(
        activeSessionId!,
        serverId: _currentServerId,
      );
      if (cached.isNotEmpty) {
        _messagesBySession[activeSessionId!] = cached;
      }
    }
    _notifySafe();

    final sid = activeSessionId;
    if (allowAutoSync &&
        sid != null &&
        !isSessionActiveOrRunning(sid) &&
        !_reloadInFlight.containsKey(sid) &&
        _isSessionStale(sid)) {
      _addLog('INFO', '检测到会话 $sid 跨端更新，后台双缓冲拉新');
      unawaited(reloadSessionHistory(sid, true));
    }
  }

  @override
  Future<void> selectSession(String sessionId) async {
    if (activeSessionId == sessionId) return;
    activeSessionId = sessionId;
    activeContextTokens = 0;
    activeContextLimit = 1000000;
    unawaited(store.saveLastSessionId(sessionId, serverId: _currentServerId));

    if (!_messagesBySession.containsKey(sessionId)) {
      final cached = await store.loadMessages(
        sessionId,
        serverId: _currentServerId,
      );
      if (cached.isNotEmpty) {
        _messagesBySession[sessionId] = cached;
      }
    }
    _notifySafe();

    if (!isConnected) return;
    unawaited(refreshWorkspaceFiles());
    final hasLocal = (_messagesBySession[sessionId]?.isNotEmpty ?? false);
    if (isSessionActiveOrRunning(sessionId)) {
      if (remoteRunningSessionIds.contains(sessionId) ||
          remoteWaitingApprovalSessionIds.contains(sessionId)) {
        _sendingSessionIds.add(sessionId);
        _materializedSessions.add(sessionId);
        if (!hasLocal) {
          _reconcileAfterTurnFinish.add(sessionId);
        }
        _notifySafe();
      }
      if (!hasLocal && !remoteRunningSessionIds.contains(sessionId)) {
        await reloadSessionHistory(sessionId, false);
      }
      return;
    }
    final stale = !isSessionActiveOrRunning(sessionId) &&
        _isSessionStale(sessionId);
    if (stale) {
      _addLog('INFO', '切换会话 $sessionId 检测到远端更新，双缓冲拉新');
      await reloadSessionHistory(sessionId, true);
    } else if (hasLocal && (initInfo?.canResumeSession ?? true)) {
      await _reattachSessionSilently(sessionId);
    } else {
      await reloadSessionHistory(sessionId);
    }
  }

  Future<void> createNewSession({
    String? cwd,
    List<String> additionalDirectories = const [],
  }) async {
    if (!isConnected) return;
    final targetCwd =
        (cwd != null && cwd.trim().isNotEmpty)
            ? cwd.trim()
            : (config.defaultCwd.trim().isEmpty
                ? '/root'
                : config.defaultCwd.trim());
    try {
      final meta = await client.newSession(
        cwd: targetCwd,
        additionalDirectories: additionalDirectories,
      );
      final now = DateTime.now();
      final summary = SessionSummary(
        sessionId: meta.sessionId,
        title: '新对话',
        cwd: targetCwd,
        updatedAt: now,
        runStatus: SessionRunStatus.idle,
      );
      _sendingSessionIds.remove(meta.sessionId);
      _cancelledSessions.remove(meta.sessionId);
      _permissionQueue.removeWhere((p) => p.sessionId == meta.sessionId);
      sessions = [
        summary,
        ...sessions.where((s) => s.sessionId != meta.sessionId),
      ];
      activeSessionId = meta.sessionId;
      if (_drawerExpandInitialized) {
        _expandedProjectCwds.add(normalizeCwdPath(targetCwd));
      }
      activeContextTokens = 0;
      activeContextLimit = 1000000;
      final cleanExtra = additionalDirectories
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      if (cleanExtra.isNotEmpty) {
        _sessionAdditionalDirs[meta.sessionId] = cleanExtra;
      }
      _messagesBySession[meta.sessionId] = [];
      _materializedSessions.add(meta.sessionId);
      _applyMetadata(meta, targetSessionId: meta.sessionId);
      _recordSyncedUpdatedAt(
        meta.sessionId,
        overrideMs: now.millisecondsSinceEpoch,
      );
      unawaited(store.saveSessions(sessions, serverId: _currentServerId));
      unawaited(store.saveLastSessionId(
        meta.sessionId,
        serverId: _currentServerId,
      ));
      unawaited(refreshWorkspaceFiles());
      _notifySafe();
    } catch (e) {
      _addLog('ERROR', '新建会话失败: $e');
      errorMessage = '新建会话失败: $e';
      _notifySafe();
    }
  }

  /// 双缓冲加载会话历史：回放写入临时缓冲区，完成后原子替换，失败保留原本地消息。
  @override
  Future<void> reloadSessionHistory([
    String? explicitSessionId,
    bool forceRefresh = false,
  ]) async {
    final sid = explicitSessionId ?? activeSessionId;
    if (sid == null || !isConnected) return;
    if (isSessionActiveOrRunning(sid)) {
      _addLog('INFO', '会话 $sid 正在执行中，已跳过重载以保护任务不中断');
      return;
    }
    final safeForceRefresh = forceRefresh && remoteRunningSessionIds.isEmpty;
    final existing = _reloadInFlight[sid];
    if (existing != null) {
      return existing;
    }
    final future =
        _doReloadSessionHistory(sid, forceRefresh: safeForceRefresh);
    _reloadInFlight[sid] = future;
    return future.whenComplete(() {
      if (identical(_reloadInFlight[sid], future)) {
        _reloadInFlight.remove(sid);
      }
    });
  }

  Future<void> _doReloadSessionHistory(
    String sid, {
    required bool forceRefresh,
  }) async {
    final cwd = _cwdFor(sid);
    isLoadingHistory = true;
    _stagingMessages[sid] = <ChatMessage>[];
    _notifySafe();
    try {
      final meta = await client.loadSession(
        sessionId: sid,
        cwd: cwd,
        forceRefresh: forceRefresh,
      );
      if (_disposed) return;
      _materializedSessions.add(sid);
      _applyMetadata(meta, targetSessionId: sid);
      final staged = _stagingMessages.remove(sid) ?? <ChatMessage>[];
      _finalizeMessageList(staged);
      _messagesBySession[sid] = staged;
      _recordSyncedUpdatedAt(sid);
      unawaited(store.saveMessages(sid, staged, serverId: _currentServerId));
      unawaited(_refreshActiveContextUsage(sid));
    } catch (e) {
      _stagingMessages.remove(sid);
      _addLog('WARN', '加载历史失败: $e');
    } finally {
      isLoadingHistory = false;
      _notifySafe();
    }
  }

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
      _applyMetadata(meta, targetSessionId: sid);
      _addLog('INFO', '已静默附着会话 $sid（0 清屏）');
      _notifySafe();
      unawaited(_refreshActiveContextUsage(sid));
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
    if (meta.models.isNotEmpty) availableModels = meta.models;
    if (meta.currentModelId != null) currentModelId = meta.currentModelId;
    if (meta.modelConfigOptionId != null) {
      _modelConfigOptionId = meta.modelConfigOptionId;
    }
    if (meta.modes.isNotEmpty) availableModes = meta.modes;
    if (meta.currentModeId != null) currentModeId = meta.currentModeId;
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
    final isStaging = _stagingMessages.containsKey(sid);
    if (!isStaging &&
        !_sendingSessionIds.contains(sid) &&
        !_localPromptInFlight.contains(sid) &&
        (kind == 'user_message_chunk' ||
            kind == 'agent_thought_chunk' ||
            kind == 'agent_message_chunk' ||
            kind == 'tool_call')) {
      _turnNotifiedSessions.remove(sid);
    }
    final list = isStaging
        ? _stagingMessages[sid]!
        : _messagesBySession.putIfAbsent(sid, () => []);

    switch (kind) {
      case 'user_message_chunk':
        final rawContent = update['content'];
        final text = extractTextContent(rawContent);
        final img = extractUserImageAttachment(rawContent);
        final file = extractUserFileAttachment(rawContent);
        if (text.isEmpty && img == null && file == null) return;
        if (list.isNotEmpty &&
            list.last.role == ChatRole.user &&
            list.last.isStreaming) {
          final prev = list.last;
          list[list.length - 1] = prev.copyWith(
            text: text.isNotEmpty ? prev.text + text : prev.text,
            images: img != null ? [...prev.images, img] : prev.images,
            files: file != null ? [...prev.files, file] : prev.files,
          );
        } else {
          list.add(ChatMessage(
            id: 'h-u-${_msgSeq++}',
            role: ChatRole.user,
            text: text,
            images: img != null ? [img] : const [],
            files: file != null ? [file] : const [],
            createdAt: DateTime.now(),
            isStreaming: true,
          ));
        }
        break;

      case 'agent_thought_chunk':
        final delta = extractTextContent(update['content']);
        if (delta.isEmpty) return;
        final last = _ensureStreamingAssistant(list);
        list[list.length - 1] = last.copyWith(thinking: last.thinking + delta);
        break;

      case 'agent_message_chunk':
        final delta = extractTextContent(update['content']);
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
        final detail = extractToolDetail(update);
        final parsedDiffs = extractToolFileDiffs(update);
        final last = _ensureStreamingAssistant(list);
        final tools = List<ToolCallItem>.from(last.toolCalls);
        final idx = tools.indexWhere((t) => t.toolCallId == tid);
        if (idx >= 0) {
          tools[idx] = tools[idx].copyWith(
            title: title.isNotEmpty ? title : null,
            kind: toolKind.isNotEmpty ? toolKind : null,
            status: status,
            detail: detail ?? tools[idx].detail,
            fileDiffs: mergeFileDiffs(tools[idx].fileDiffs, parsedDiffs),
          );
        } else {
          tools.add(ToolCallItem(
            toolCallId: tid,
            title: title.isNotEmpty ? title : '工具调用',
            kind: toolKind,
            status: status,
            detail: detail,
            fileDiffs: List.unmodifiable(parsedDiffs),
          ));
        }
        list[list.length - 1] = last.copyWith(toolCalls: tools);
        break;

      case 'available_commands_update':
        final cmds = update['availableCommands'];
        if (cmds is List && cmds.isNotEmpty) {
          final parsed = <SlashCommandOption>[];
          for (final c in cmds) {
            if (c is Map<String, dynamic> &&
                (c['name'] as String?)?.isNotEmpty == true) {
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

    if (!isStaging && sid == activeSessionId) {
      if (kind == 'agent_message_chunk' || kind == 'agent_thought_chunk') {
        _scheduleStreamNotify();
      } else {
        _flushStreamNotify();
      }
    }
  }

  void _handleBridgeEvent(bool isReconnect, String cid, bool needsReconcile) {
    if (cid.isNotEmpty) clientId = cid;
    if (isReconnect && hasAnySendingSession) {
      _reconnectedDuringSend = true;
    }
    if (isReconnect && needsReconcile) {
      _reconnectNeedsReconcile = true;
      if (_connectInFlight == null && isConnected) {
        // 后台并发运行中的全部会话均挂入收尾对齐集合，避免漏掉非当前聚焦会话
        _reconcileAfterTurnFinish.addAll(remoteRunningSessionIds);
        _reconcileAfterTurnFinish.addAll(remoteWaitingApprovalSessionIds);
        final sid = activeSessionId;
        if (sid != null && sid.isNotEmpty) {
          if (isSessionActiveOrRunning(sid)) {
            _reconcileAfterTurnFinish.add(sid);
          } else {
            unawaited(reloadSessionHistory(sid, true));
          }
        }
        if (_receivedBridgeStatusSnapshot) {
          _reconnectNeedsReconcile = false;
        }
      }
    }
  }

  void _handleBridgeRestarted() {
    final inFlight = _reloadInFlight.keys.toSet();
    _materializedSessions.removeWhere((sid) => !inFlight.contains(sid));
    remoteRunningSessionIds = const {};
    remoteWaitingApprovalSessionIds = const {};
    _permissionQueue.clear();
    _addLog('WARN', '收到 bridge_restarted，已清理非加载中会话的 materialized 与过期审批状态');
    _notifySafe();
  }

  void _handleBridgeSessionStatus(
    Set<String> runningIds,
    Set<String> waitingApprovalIds,
  ) {
    _receivedBridgeStatusSnapshot = true;
    remoteRunningSessionIds = Set.unmodifiable(runningIds);
    remoteWaitingApprovalSessionIds = Set.unmodifiable(waitingApprovalIds);
    final activeRemote = {...runningIds, ...waitingApprovalIds};
    // 双向对账：清理服务端已结束且本地无发信中的残留 sending 态，防止状态卡死/串台
    final staleSending = _sendingSessionIds
        .where(
          (sid) =>
              !activeRemote.contains(sid) && !_localPromptInFlight.contains(sid),
        )
        .toList();
    for (final sid in staleSending) {
      _sendingSessionIds.remove(sid);
      _finalizeMessageList(_messagesBySession[sid]);
    }
    var clearedStaleRun = false;
    final reconciledSessions = sessions.map((s) {
      final isStaleActive = s.runStatus == SessionRunStatus.running ||
          s.runStatus == SessionRunStatus.waitingApproval;
      if (isStaleActive &&
          !activeRemote.contains(s.sessionId) &&
          !_localPromptInFlight.contains(s.sessionId)) {
        clearedStaleRun = true;
        return s.copyWith(runStatus: SessionRunStatus.idle);
      }
      return s;
    }).toList();
    if (clearedStaleRun) {
      sessions = reconciledSessions;
    }
    for (final sid in runningIds) {
      if (!_sendingSessionIds.contains(sid)) {
        _turnNotifiedSessions.remove(sid);
      }
      _sendingSessionIds.add(sid);
    }
    for (final sid in waitingApprovalIds) {
      if (!_sendingSessionIds.contains(sid)) {
        _turnNotifiedSessions.remove(sid);
      }
      _sendingSessionIds.add(sid);
    }
    if (_reconnectNeedsReconcile) {
      _reconcileAfterTurnFinish.addAll(runningIds);
      _reconcileAfterTurnFinish.addAll(waitingApprovalIds);
      if (_connectInFlight == null) {
        _reconnectNeedsReconcile = false;
      }
    }
    _notifySafe();
  }

  void _handleBridgeTurnFinished(String sid, String status) {
    if (remoteRunningSessionIds.contains(sid)) {
      final next = Set<String>.from(remoteRunningSessionIds)..remove(sid);
      remoteRunningSessionIds = Set.unmodifiable(next);
    }
    if (remoteWaitingApprovalSessionIds.contains(sid)) {
      final next = Set<String>.from(remoteWaitingApprovalSessionIds)
        ..remove(sid);
      remoteWaitingApprovalSessionIds = Set.unmodifiable(next);
    }
    _permissionQueue.removeWhere((p) => p.sessionId == sid);
    final nextRunStatus = status == 'interrupted'
        ? SessionRunStatus.interrupted
        : SessionRunStatus.completed;
    var updatedSessionStatus = false;
    final nextSessions = sessions.map((s) {
      if (s.sessionId == sid && s.runStatus != nextRunStatus) {
        updatedSessionStatus = true;
        return s.copyWith(runStatus: nextRunStatus);
      }
      return s;
    }).toList();
    if (updatedSessionStatus) {
      sessions = nextSessions;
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
      if (status == 'completed') {
        _notifyTurnCompleted(sid);
      }
      _turnNotifiedSessions.add(sid);
    }
    final shouldReconcile = _reconcileAfterTurnFinish.remove(sid);
    final wasCancelled =
        _cancelledSessions.remove(sid) || status == 'interrupted';
    if (!_disposed && isConnected) {
      if (shouldReconcile) {
        _addLog('INFO', '会话 $sid 已安全结束，静默双缓冲补全历史');
        unawaited(reloadSessionHistory(sid, true));
      }
      unawaited(refreshSessions(allowAutoSync: false));
      if (!wasCancelled && (_queuedPromptsBySession[sid]?.isNotEmpty ?? false)) {
        unawaited(_drainSessionQueue(sid));
      }
    }
    _flushStreamNotify();
  }

  void _handleDisconnected(String reason) {
    phase = ConnectionPhase.disconnected;
    _materializedSessions.clear();
    _notifySafe();
    if (!_inBackground && config.isConfigured) {
      _scheduleReconnect();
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

  void _finalizeMessageList(List<ChatMessage>? list) {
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

  int? _remoteUpdatedAtMs(String sid) {
    for (final s in sessions) {
      if (s.sessionId == sid && s.hasServerUpdatedAt) {
        return s.updatedAt.millisecondsSinceEpoch;
      }
    }
    return null;
  }

  bool _isSessionStale(String sid) {
    final synced = _syncedSessionUpdatedAt[sid];
    if (synced == null) return false;
    final remote = _remoteUpdatedAtMs(sid);
    if (remote == null) return false;
    return remote > synced;
  }

  void _recordSyncedUpdatedAt(String sid, {int? overrideMs}) {
    final ms = overrideMs ?? _remoteUpdatedAtMs(sid);
    if (ms == null || ms <= 0) return;
    final prev = _syncedSessionUpdatedAt[sid];
    if (prev != null && prev >= ms) return;
    _syncedSessionUpdatedAt[sid] = ms;
    unawaited(store.saveSyncedUpdatedAt(
      _syncedSessionUpdatedAt,
      serverId: _currentServerId,
    ));
  }
}

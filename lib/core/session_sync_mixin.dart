part of 'app_controller.dart';

/// 会话列表同步、跨端 updatedAt 自动拉新、双缓冲历史回放与 session/update 处理。
mixin _SessionSyncMixin on _AppControllerState {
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
      unawaited(store.saveLastSessionId(activeSessionId));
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

  Future<void> selectSession(String sessionId) async {
    if (activeSessionId == sessionId) return;
    activeSessionId = sessionId;
    activeContextTokens = 0;
    activeContextLimit = 1000000;
    unawaited(store.saveLastSessionId(sessionId));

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
    final hasLocal = (_messagesBySession[sessionId]?.isNotEmpty ?? false);
    if (isSessionActiveOrRunning(sessionId)) {
      if (remoteRunningSessionIds.contains(sessionId) ||
          remoteWaitingApprovalSessionIds.contains(sessionId)) {
        _sendingSessionIds.add(sessionId);
        _materializedSessions.add(sessionId);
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

  Future<void> createNewSession({String? cwd}) async {
    if (!isConnected) return;
    final targetCwd =
        (cwd != null && cwd.trim().isNotEmpty)
            ? cwd.trim()
            : (config.defaultCwd.trim().isEmpty
                ? '/root'
                : config.defaultCwd.trim());
    try {
      final meta = await client.newSession(cwd: targetCwd);
      final now = DateTime.now();
      final summary = SessionSummary(
        sessionId: meta.sessionId,
        title: '新对话',
        cwd: targetCwd,
        updatedAt: now,
      );
      sessions = [
        summary,
        ...sessions.where((s) => s.sessionId != meta.sessionId),
      ];
      activeSessionId = meta.sessionId;
      activeContextTokens = 0;
      activeContextLimit = 1000000;
      _messagesBySession[meta.sessionId] = [];
      _materializedSessions.add(meta.sessionId);
      _applyMetadata(meta, targetSessionId: meta.sessionId);
      _recordSyncedUpdatedAt(
        meta.sessionId,
        overrideMs: now.millisecondsSinceEpoch,
      );
      unawaited(store.saveSessions(sessions, serverId: _currentServerId));
      unawaited(store.saveLastSessionId(meta.sessionId));
      _notifySafe();
    } catch (e) {
      _addLog('ERROR', '新建会话失败: $e');
      errorMessage = '新建会话失败: $e';
      _notifySafe();
    }
  }

  /// 双缓冲加载会话历史：回放写入临时缓冲区，完成后原子替换，失败保留原本地消息。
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
    final list = isStaging
        ? _stagingMessages[sid]!
        : _messagesBySession.putIfAbsent(sid, () => []);

    switch (kind) {
      case 'user_message_chunk':
        final text = extractTextContent(update['content']);
        if (text.isEmpty) return;
        if (list.isNotEmpty &&
            list.last.role == ChatRole.user &&
            list.last.isStreaming) {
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
      _notifySafe();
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
    unawaited(store.saveSyncedUpdatedAt(_syncedSessionUpdatedAt));
  }
}

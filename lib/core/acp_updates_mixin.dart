part of 'app_controller.dart';

/// ACP 实时通知处理（含 session_info/config_option/usage/plan/tool_call）、
/// Elicitation 问答表单、会话级流层软免审、运行中插话（Steering）与官方配额查询。
mixin _AcpUpdatesMixin on _AppControllerState {
  /// 当前活跃会话的实时任务清单（来自 ACP `plan` 通知）。
  List<PlanStepItem> get activePlanSteps {
    final sid = activeSessionId;
    if (sid == null) return const [];
    return List.unmodifiable(_planBySession[sid] ?? const []);
  }

  /// 优先返回当前活跃会话的待回答表单，否则返回队列首项。
  ElicitationRequestItem? get currentElicitation {
    if (_elicitationQueue.isEmpty) return null;
    final sid = activeSessionId;
    if (sid != null && sid.isNotEmpty) {
      for (final e in _elicitationQueue) {
        if (e.sessionId == sid) return e;
      }
    }
    return _elicitationQueue.first;
  }

  /// 查询指定会话是否开启了“流层软免审”（仅内存级按会话隔离，不改动服务端全局配置）。
  bool isSessionAutoApprove(String? sid) =>
      sid != null && sid.isNotEmpty && _autoApproveSessions.contains(sid);

  bool get activeSessionAutoApprove => isSessionAutoApprove(activeSessionId);

  /// 切换当前会话的流层软免审开关（遇 `interaction_` 选择题仍会强制拦截弹出）。
  void toggleSessionAutoApprove([String? explicitSessionId]) {
    final sid = explicitSessionId ?? activeSessionId;
    if (sid == null || sid.isEmpty) return;
    if (!_autoApproveSessions.add(sid)) {
      _autoApproveSessions.remove(sid);
      _addLog('INFO', '已关闭会话 $sid 的流层免审');
    } else {
      _addLog('INFO', '已开启会话 $sid 的流层免审（仅自动放行普通工具的 allow_once）');
      // 立即消化该会话已在队列中等待的普通工具审批（绝不误放行 interaction_ 问答）
      final autoItems = _permissionQueue
          .where((p) => p.sessionId == sid && !p.isUserQuestion)
          .toList();
      for (final req in autoItems) {
        _tryAutoApprovePermission(req);
      }
    }
    _notifySafe();
  }

  /// 若当前会话开启流层软免审且非用户选择题，则自动回 `allow_once` 并返回 true。
  bool _tryAutoApprovePermission(PermissionRequestItem req) {
    if (req.isUserQuestion) return false;
    if (!isSessionAutoApprove(req.sessionId)) return false;
    PermissionOptionItem? allowOnce;
    for (final opt in req.options) {
      if (opt.kind == 'allow_once') {
        allowOnce = opt;
        break;
      }
    }
    if (allowOnce == null) return false;
    _permissionQueue.removeWhere((p) => p.rpcId == req.rpcId);
    client.respondPermission(
      rpcId: req.rpcId,
      optionId: allowOnce.optionId,
    );
    _addLog('INFO', '会话免审自动放行: ${req.title} (${allowOnce.optionId})');
    return true;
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

  void _handlePermissionRequest(PermissionRequestItem req) {
    if (_permissionQueue.any((p) => p.rpcId == req.rpcId)) {
      return;
    }
    if (_tryAutoApprovePermission(req)) {
      _notifySafe();
      return;
    }
    _permissionQueue.add(req);
    _notifySafe();
    if (_inBackground && preferences.localNotificationsEnabled) {
      unawaited(notifier.show(
        id: _notifySeq++,
        title: req.isUserQuestion ? '需要回答问题' : '需要权限审批',
        body: req.title.isNotEmpty
            ? req.title
            : (req.isUserQuestion ? '请返回应用选择答案' : '请返回应用确认操作权限'),
      ));
    }
  }

  void _handleElicitationRequest(ElicitationRequestItem req) {
    if (_elicitationQueue.any((e) => e.rpcId == req.rpcId)) {
      return;
    }
    _elicitationQueue.add(req);
    _notifySafe();
    if (_inBackground && preferences.localNotificationsEnabled) {
      unawaited(notifier.show(
        id: _notifySeq++,
        title: '需要回答问题',
        body: req.message.isNotEmpty ? req.message : '请返回应用完成表单选择',
      ));
    }
  }

  /// 提交 ACP Elicitation 问答表单结果。
  void answerElicitation(
    ElicitationRequestItem req,
    Map<String, dynamic> content,
  ) {
    _elicitationQueue.removeWhere((e) => e.rpcId == req.rpcId);
    client.respondElicitation(
      rpcId: req.rpcId,
      action: 'accept',
      content: content,
    );
    _notifySafe();
  }

  /// 跳过或取消 ACP Elicitation 问答表单。
  void declineElicitation(
    ElicitationRequestItem req, {
    bool cancelled = false,
  }) {
    _elicitationQueue.removeWhere((e) => e.rpcId == req.rpcId);
    client.respondElicitation(
      rpcId: req.rpcId,
      action: cancelled ? 'cancel' : 'decline',
    );
    _notifySafe();
  }

  /// 运行中直接插话（Steering）：向正在生成的活跃会话直接追加 `session/prompt` 实时纠偏。
  Future<void> steerActiveTurn(
    String rawText, {
    List<ChatImageAttachment> images = const [],
    List<ChatFileAttachment> files = const [],
  }) async {
    final text = rawText.trim();
    if (text.isEmpty && images.isEmpty && files.isEmpty) return;
    final sid = activeSessionId;
    if (sid == null || !isConnected) return;

    final list = _messagesBySession.putIfAbsent(sid, () => []);
    list.add(ChatMessage(
      id: 'u-steer-${DateTime.now().millisecondsSinceEpoch}-${_msgSeq++}',
      role: ChatRole.user,
      text: text,
      images: images,
      files: files,
      createdAt: DateTime.now(),
    ));
    _sendingSessionIds.add(sid);
    _notifySafe();
    unawaited(store.saveMessages(sid, list, serverId: _currentServerId));
    unawaited(store.saveDraft(sid, '', serverId: _currentServerId));
    _addLog('INFO', '已向运行中会话 $sid 发送插话纠偏');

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
    } catch (e) {
      _addLog('WARN', '运行中插话发送失败: $e');
      if (!_disposed) {
        errorMessage = '插话发送失败：$e';
        _notifySafe();
      }
    }
  }

  /// 按需加载官方账号剩余配额（绝不后台轮询，仅在用户主动点按时调用 `bridge/quota`）。
  Future<void> loadAccountQuota({bool force = false}) async {
    if (!isConnected) {
      quotaError = '当前未连接到服务器';
      _notifySafe();
      return;
    }
    isLoadingQuota = true;
    quotaError = null;
    _notifySafe();
    try {
      accountQuota = await client.fetchAccountQuota(force: force);
    } catch (e) {
      quotaError = '$e';
      _addLog('WARN', '查询官方剩余额度失败: $e');
    } finally {
      isLoadingQuota = false;
      _notifySafe();
    }
  }

  /// 非阻塞开启 200ms 尾包吸收窗：无晚到包时不创建定时器（零阻塞、零 Timer 泄漏），
  /// 一旦在窗口内收到晚到历史 `session/update` 则自动延窗并在静默期满后补做 finalize 与落盘。
  @override
  void _armLoadTailWindow(String sid) {
    _cancelLoadTailWindow(sid);
    if (loadReplayQuietPeriod <= Duration.zero) return;
    _loadTailWindowUntil[sid] = DateTime.now().add(loadReplayQuietPeriod);
  }

  @override
  void _cancelLoadTailWindow(String sid) {
    _loadTailWindowUntil.remove(sid);
    _loadTailFinalizeTimers.remove(sid)?.cancel();
  }

  void _touchLoadTailWindowIfActive(String sid) {
    final until = _loadTailWindowUntil[sid];
    if (until == null) return;
    if (isSessionActiveOrRunning(sid) || _localPromptInFlight.contains(sid)) {
      _cancelLoadTailWindow(sid);
      return;
    }
    final now = DateTime.now();
    if (now.isAfter(until) && !_loadTailFinalizeTimers.containsKey(sid)) {
      _loadTailWindowUntil.remove(sid);
      return;
    }
    final quiet = loadReplayQuietPeriod;
    _loadTailWindowUntil[sid] = now.add(quiet);
    _loadTailFinalizeTimers[sid]?.cancel();
    _loadTailFinalizeTimers[sid] = Timer(quiet, () {
      _loadTailFinalizeTimers.remove(sid);
      _loadTailWindowUntil.remove(sid);
      if (_disposed || isSessionActiveOrRunning(sid)) return;
      final list = _messagesBySession[sid];
      if (list != null) {
        _finalizeMessageList(list);
        unawaited(store.saveMessages(sid, list, serverId: _currentServerId));
        _flushStreamNotify();
      }
    });
  }

  /// 动态应用 ACP `configOptions` 数组（供 `config_option_update` 与 `setConfigOption` 回包共用）。
  @override
  void _applyConfigOptionsList(
    Object? rawConfigs, {
    required String targetSessionId,
  }) {
    if (rawConfigs is! List) return;
    if (activeSessionId != targetSessionId) return;

    var sawThoughtOption = false;
    for (final c in rawConfigs) {
      if (c is! Map<String, dynamic>) continue;
      final cid = (c['id'] as String?) ?? '';
      final cat = (c['category'] as String?) ?? '';

      if (cat == 'model' || cid == 'model') {
        if (cid.isNotEmpty) _modelConfigOptionId = cid;
        final cur = c['currentValue'] as String?;
        if (cur != null && cur.isNotEmpty) {
          currentModelId = cur;
        }
        final opts = _parseConfigSelectOptions(c['options']);
        if (opts.isNotEmpty) {
          availableModels = opts;
        }
      } else if (cat == 'mode' || cid == 'mode') {
        final cur = c['currentValue'] as String?;
        if (cur != null && cur.isNotEmpty) {
          currentModeId = cur;
        }
        final opts = _parseConfigSelectOptions(c['options']);
        if (opts.isNotEmpty) {
          availableModes = opts;
        }
      } else if (cat == 'thought_level' || cid == 'thought_level') {
        sawThoughtOption = true;
        if (cid.isNotEmpty) _thoughtConfigOptionId = cid;
        final cur = c['currentValue'] as String?;
        final opts = _parseConfigSelectOptions(c['options']);
        availableThoughtLevels = opts;
        currentThoughtLevel = (cur != null && cur.isNotEmpty) ? cur : null;
      }
    }

    // 若服务端下发了完整 configOptions 且不再包含思考档位（如无档位模型），自动清空以隐藏选择器
    if (!sawThoughtOption && rawConfigs.isNotEmpty) {
      final hasAnyModelOrMode = rawConfigs.any(
        (c) =>
            c is Map<String, dynamic> &&
            ((c['category'] == 'model' || c['id'] == 'model') ||
                (c['category'] == 'mode' || c['id'] == 'mode')),
      );
      if (hasAnyModelOrMode) {
        availableThoughtLevels = const [];
        currentThoughtLevel = null;
      }
    }
  }

  List<SelectOption> _parseConfigSelectOptions(Object? raw) {
    if (raw is! List) return const [];
    final out = <SelectOption>[];
    for (final o in raw) {
      if (o is! Map<String, dynamic>) continue;
      final val = (o['value'] as String?) ?? (o['id'] as String?) ?? '';
      if (val.isEmpty) continue;
      out.add(SelectOption(
        id: val,
        name: (o['name'] as String?) ?? val,
        description: (o['description'] as String?) ?? '',
      ));
    }
    return List.unmodifiable(out);
  }

  void _handleSessionUpdate(Map<String, dynamic> params) {
    final sid = (params['sessionId'] as String?) ?? activeSessionId;
    final update = params['update'];
    if (sid == null || update is! Map<String, dynamic>) return;
    final kind = (update['sessionUpdate'] as String?) ?? '';
    final isStaging = _stagingMessages.containsKey(sid);
    final isHistoryPayload = kind == 'user_message_chunk' ||
        kind == 'agent_thought_chunk' ||
        kind == 'agent_message_chunk' ||
        kind == 'tool_call' ||
        kind == 'tool_call_update';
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
          final structured = extractStructuredToolDetail(
            update,
            previous: tools[idx].structured,
          );
          tools[idx] = tools[idx].copyWith(
            title: title.isNotEmpty ? title : null,
            kind: toolKind.isNotEmpty ? toolKind : null,
            status: status,
            detail: detail ?? tools[idx].detail,
            fileDiffs: mergeFileDiffs(tools[idx].fileDiffs, parsedDiffs),
            structured: structured,
          );
        } else {
          final structured = extractStructuredToolDetail(update);
          tools.add(ToolCallItem(
            toolCallId: tid,
            title: title.isNotEmpty ? title : '工具调用',
            kind: toolKind,
            status: status,
            detail: detail,
            fileDiffs: List.unmodifiable(parsedDiffs),
            structured: structured,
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
              final name = c['name'] as String;
              parsed.add(SlashCommandOption(
                name: name,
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

      case 'session_info_update':
        final rawTitle = ((update['title'] as String?) ?? '').trim();
        if (rawTitle.isNotEmpty) {
          var changed = false;
          final next = sessions.map((s) {
            if (s.sessionId == sid && s.title != rawTitle) {
              changed = true;
              return s.copyWith(title: rawTitle);
            }
            return s;
          }).toList();
          if (changed) {
            sessions = next;
            unawaited(store.saveSessions(sessions, serverId: _currentServerId));
          }
        }
        break;

      case 'config_option_update':
        final rawConfigs = update['configOptions'] ?? update['options'];
        _applyConfigOptionsList(rawConfigs, targetSessionId: sid);
        break;

      case 'usage_update':
        if (sid == activeSessionId) {
          final rawUsed = update['used'] ??
              update['contextTokens'] ??
              update['inputTokens'] ??
              update['totalTokens'];
          final rawLimit = update['size'] ??
              update['contextWindowLimit'] ??
              update['limit'];
          if (rawUsed is num && rawUsed.toInt() > 0) {
            activeContextTokens = rawUsed.toInt();
          }
          if (rawLimit is num && rawLimit.toInt() > 0) {
            activeContextLimit = rawLimit.toInt();
          }
        }
        break;

      case 'plan':
        final steps = parsePlanSteps(update);
        if (steps.isEmpty) {
          _planBySession.remove(sid);
        } else {
          _planBySession[sid] = steps;
        }
        break;

      default:
        return;
    }

    if (!isStaging && isHistoryPayload) {
      _touchLoadTailWindowIfActive(sid);
    }

    if (!isStaging &&
        (sid == activeSessionId || kind == 'session_info_update')) {
      if (kind == 'agent_message_chunk' || kind == 'agent_thought_chunk') {
        _scheduleStreamNotify();
      } else {
        _flushStreamNotify();
      }
    }
  }
}

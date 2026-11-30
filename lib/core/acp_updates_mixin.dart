part of 'app_controller.dart';

/// ACP 实时通知处理（含时间线保序块、轮次耗时/Token 统计、压缩标记、多条审批队列）、
/// Elicitation 问答表单、会话级流层软免审、运行中插话（Steering）与官方配额查询。
mixin _AcpUpdatesMixin on _AppControllerState {
  /// 当前全部待审批权限请求列表（优先将当前活跃会话排在前面，供 UI 展示 1/N 计数器与左右切换）。
  List<PermissionRequestItem> get pendingPermissions {
    if (_permissionQueue.isEmpty) return const [];
    final sid = activeSessionId;
    if (sid == null || sid.isEmpty) return List.unmodifiable(_permissionQueue);
    return List.unmodifiable([
      ..._permissionQueue.where((p) => p.sessionId == sid),
      ..._permissionQueue.where((p) => p.sessionId != sid),
    ]);
  }

  /// 优先返回当前活跃会话的待审批项，否则返回队列首项。
  PermissionRequestItem? get currentPermission {
    final list = pendingPermissions;
    return list.isEmpty ? null : list.first;
  }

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

  /// 若当前会话开启流层软免审且非用户选择题、非高危破坏性命令，则自动回 `allow_once` 并返回 true。
  bool _tryAutoApprovePermission(PermissionRequestItem req) {
    if (req.isUserQuestion) return false;
    final risk = assessPermissionRisk(req);
    if (risk.level == CommandRiskLevel.critical) {
      _addLog('WARN', '高危操作拒绝自动放行: ${req.title} (${risk.reason})');
      return false;
    }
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
        payload: req.sessionId,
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
        payload: req.sessionId,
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

  bool _isLiveTurnUpdate(String sid, bool isStaging) =>
      !isStaging &&
      (_sendingSessionIds.contains(sid) ||
          _localPromptInFlight.contains(sid) ||
          !_loadTailWindowUntil.containsKey(sid));

  void _beginTurnMetrics(String sid) {
    _turnStartedAt[sid] = DateTime.now();
    _thinkingStartedAt.remove(sid);
    _thinkingAccumMs.remove(sid);
    _turnBaseUsage[sid] =
        _sessionLastUsage[sid] ?? (input: 0, output: 0, cache: 0);
    _turnUsageDelta.remove(sid);
  }

  void _ensureLiveTurnStarted(String sid) {
    if (!_turnStartedAt.containsKey(sid)) {
      _beginTurnMetrics(sid);
    }
  }

  void _startThinkingSpan(String sid) {
    _thinkingStartedAt.putIfAbsent(sid, DateTime.now);
  }

  void _closeThinkingSpan(String sid) {
    final started = _thinkingStartedAt.remove(sid);
    if (started != null) {
      final elapsed = DateTime.now().difference(started).inMilliseconds;
      if (elapsed > 0) {
        _thinkingAccumMs[sid] = (_thinkingAccumMs[sid] ?? 0) + elapsed;
      }
    }
  }

  String? _resolveTurnModelName(String sid) {
    if (sid != activeSessionId) return null;
    final mid = currentModelId;
    if (mid == null || mid.isEmpty) return null;
    for (final m in availableModels) {
      if (m.id == mid) return m.name;
    }
    return mid;
  }

  @override
  void _finalizeTurnMetrics(String sid) {
    _closeThinkingSpan(sid);
    final startAt = _turnStartedAt.remove(sid);
    final thinkMs = _thinkingAccumMs.remove(sid);
    final usageDelta = _turnUsageDelta.remove(sid);
    _turnBaseUsage.remove(sid);
    final list = _messagesBySession[sid];
    if (list == null || list.isEmpty) return;

    var targetIdx = -1;
    for (var i = list.length - 1; i >= 0; i--) {
      final m = list[i];
      if (m.role == ChatRole.assistant) {
        targetIdx = i;
        break;
      }
      if (m.role == ChatRole.user) break;
    }
    if (targetIdx < 0) return;

    final msg = list[targetIdx];
    final turnMs = msg.turnDurationMs ??
        (startAt != null
            ? DateTime.now().difference(startAt).inMilliseconds.clamp(0, 86400000)
            : null);
    final finalThinkMs = msg.thinkingDurationMs ??
        ((thinkMs != null && thinkMs > 0) ? thinkMs : null);
    final model = (msg.modelName != null && msg.modelName!.isNotEmpty)
        ? msg.modelName
        : _resolveTurnModelName(sid);
    final hasUsage = usageDelta != null &&
        (usageDelta.input > 0 || usageDelta.output > 0 || usageDelta.cache > 0);
    list[targetIdx] = msg.copyWith(
      turnDurationMs: turnMs,
      thinkingDurationMs: finalThinkMs,
      modelName: model,
      turnInputTokens: msg.turnInputTokens ?? (hasUsage ? usageDelta.input : null),
      turnOutputTokens:
          msg.turnOutputTokens ?? (hasUsage ? usageDelta.output : null),
      turnCacheReadTokens:
          msg.turnCacheReadTokens ?? (hasUsage ? usageDelta.cache : null),
    );
  }

  int? _firstTokenInt(Map raw, List<String> keys) {
    for (final k in keys) {
      final v = raw[k];
      if (v is num) return v.toInt();
    }
    return null;
  }

  void _recordUsageUpdateTokens(
    String sid,
    Map<String, dynamic> update,
    List<ChatMessage> list,
    bool isStaging,
  ) {
    final rawDelta = update['delta'] ?? update['turnUsage'];
    final isExplicitDelta = rawDelta is Map || update['isDelta'] == true;
    final src = rawDelta is Map
        ? rawDelta
        : (update['usage'] is Map ? update['usage'] as Map : update);
    final inTok = _firstTokenInt(
      src,
      const ['inputTokens', 'input_tokens', 'promptTokens'],
    );
    final outTok = _firstTokenInt(
      src,
      const ['outputTokens', 'output_tokens', 'completionTokens'],
    );
    final cacheTok = _firstTokenInt(src, const [
      'cacheReadTokens', 'cache_read_tokens',
      'cacheReadInputTokens', 'cache_read_input_tokens', 'cachedTokens',
    ]);
    if (inTok == null && outTok == null && cacheTok == null) return;

    if (isExplicitDelta) {
      final prev = _turnUsageDelta[sid] ?? (input: 0, output: 0, cache: 0);
      _turnUsageDelta[sid] = (
        input: prev.input + (inTok ?? 0),
        output: prev.output + (outTok ?? 0),
        cache: prev.cache + (cacheTok ?? 0),
      );
    } else {
      final base = _turnBaseUsage[sid];
      final cumulative = base != null &&
          (base.input > 0 || base.output > 0 || base.cache > 0) &&
          (inTok ?? base.input) >= base.input &&
          (outTok ?? base.output) >= base.output &&
          (cacheTok ?? base.cache) >= base.cache;
      _turnUsageDelta[sid] = (
        input: cumulative ? (inTok != null ? inTok - base.input : 0) : (inTok ?? 0),
        output: cumulative ? (outTok != null ? outTok - base.output : 0) : (outTok ?? 0),
        cache: cumulative ? (cacheTok != null ? cacheTok - base.cache : 0) : (cacheTok ?? 0),
      );
      _sessionLastUsage[sid] = (
        input: inTok ?? _sessionLastUsage[sid]?.input ?? 0,
        output: outTok ?? _sessionLastUsage[sid]?.output ?? 0,
        cache: cacheTok ?? _sessionLastUsage[sid]?.cache ?? 0,
      );
    }

    final delta = _turnUsageDelta[sid];
    if (!isStaging &&
        delta != null &&
        list.isNotEmpty &&
        list.last.role == ChatRole.assistant &&
        (list.last.isStreaming || _turnStartedAt.containsKey(sid))) {
      final rawModel =
          (update['model'] as String?) ?? (update['modelName'] as String?);
      list[list.length - 1] = list.last.copyWith(
        turnInputTokens: delta.input > 0 ? delta.input : null,
        turnOutputTokens: delta.output > 0 ? delta.output : null,
        turnCacheReadTokens: delta.cache > 0 ? delta.cache : null,
        modelName: (rawModel != null && rawModel.trim().isNotEmpty)
            ? rawModel.trim()
            : list.last.modelName,
      );
    }
  }

  /// 按真实到达顺序向消息 blocks 列表追加或合并同类流式块（thinking/text 相邻合并，toolCall 按 ID 去重保序）。
  List<MessageBlock> _appendBlock(List<MessageBlock> existing, MessageBlock next) {
    final out = List<MessageBlock>.from(existing);
    if ((next.kind == MessageBlockKind.thinking ||
            next.kind == MessageBlockKind.text) &&
        out.isNotEmpty &&
        out.last.kind == next.kind) {
      out[out.length - 1] = out.last.copyWith(text: out.last.text + next.text);
      return List.unmodifiable(out);
    }
    if (next.kind == MessageBlockKind.toolCall &&
        next.toolCallId != null &&
        out.any((b) =>
            b.kind == MessageBlockKind.toolCall &&
            b.toolCallId == next.toolCallId)) {
      return existing;
    }
    out.add(next);
    return List.unmodifiable(out);
  }

  void _appendCompactionNotice(List<ChatMessage> list, String label) {
    final clean = label.trim().isNotEmpty ? label.trim() : '已压缩上下文';
    if (list.isNotEmpty &&
        list.last.role == ChatRole.assistant &&
        list.last.isStreaming) {
      final last = list.last;
      final blocks = _appendBlock(
        last.blocks,
        MessageBlock(kind: MessageBlockKind.compaction, text: clean),
      );
      list[list.length - 1] = last.copyWith(blocks: blocks, isCompaction: true);
      return;
    }
    list.add(ChatMessage(
      id: 'cmp-${DateTime.now().millisecondsSinceEpoch}-${_msgSeq++}',
      role: ChatRole.system,
      text: clean,
      createdAt: DateTime.now(),
      isCompaction: true,
      blocks: [MessageBlock(kind: MessageBlockKind.compaction, text: clean)],
    ));
  }

  bool _isFollowingCompactCommand(List<ChatMessage> list) {
    for (var i = list.length - 1; i >= 0; i--) {
      if (list[i].role == ChatRole.user) {
        return list[i].text.trim().toLowerCase() == '/compact';
      }
    }
    return false;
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
        if (_isLiveTurnUpdate(sid, isStaging)) {
          _ensureLiveTurnStarted(sid);
          _startThinkingSpan(sid);
        }
        final last = _ensureStreamingAssistant(list);
        final blocks = _appendBlock(
          last.blocks,
          MessageBlock(kind: MessageBlockKind.thinking, text: delta),
        );
        list[list.length - 1] = last.copyWith(
          thinking: last.thinking + delta,
          blocks: blocks,
        );
        break;

      case 'agent_message_chunk':
        final rawContent = update['content'];
        final delta = extractTextContent(rawContent);
        final isExplicitCompaction = update['compacted'] == true ||
            (rawContent is Map && rawContent['type'] == 'compaction');
        if (isExplicitCompaction) {
          _appendCompactionNotice(
            list,
            delta.isNotEmpty ? delta : '已压缩上下文',
          );
          break;
        }
        if (delta.isEmpty) return;
        if (_isLiveTurnUpdate(sid, isStaging)) {
          _ensureLiveTurnStarted(sid);
          _closeThinkingSpan(sid);
        }
        final last = _ensureStreamingAssistant(list);
        final isCompactReply =
            last.isCompaction || (!isStaging && _isFollowingCompactCommand(list));
        final baseBlocks = (isCompactReply && last.blocks.isEmpty)
            ? const [MessageBlock(kind: MessageBlockKind.compaction, text: '已压缩上下文')]
            : last.blocks;
        final blocks = _appendBlock(
          baseBlocks,
          MessageBlock(kind: MessageBlockKind.text, text: delta),
        );
        list[list.length - 1] = last.copyWith(
          text: last.text + delta,
          blocks: blocks,
          isCompaction: isCompactReply,
        );
        break;

      case 'tool_call':
      case 'tool_call_update':
        if (_isLiveTurnUpdate(sid, isStaging)) {
          _ensureLiveTurnStarted(sid);
          _closeThinkingSpan(sid);
        }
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
        final blocks = _appendBlock(
          last.blocks,
          MessageBlock(kind: MessageBlockKind.toolCall, toolCallId: tid),
        );
        list[list.length - 1] = last.copyWith(toolCalls: tools, blocks: blocks);
        break;

      case 'compaction':
      case 'session_compacted':
      case 'context_compacted':
      case 'compaction_completed':
        final rawLabel = (update['summary'] as String?) ??
            (update['message'] as String?) ??
            extractTextContent(update['content']);
        _appendCompactionNotice(
          list,
          rawLabel.trim().isNotEmpty ? rawLabel.trim() : '已压缩上下文',
        );
        break;

      case 'available_commands_update':
        final parsed = parseAvailableCommandsUpdate(update);
        if (parsed.isNotEmpty) slashCommands = parsed;
        break;

      case 'prompt_suggestions_update':
        _handlePromptSuggestions(update, fallbackSid: sid);
        break;

      case 'session_notice':
      case 'bridge_notice':
        _handleBridgeNotice(update);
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
        _recordUsageUpdateTokens(sid, update, list, isStaging);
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

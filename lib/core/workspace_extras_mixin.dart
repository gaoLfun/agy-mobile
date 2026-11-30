part of 'app_controller.dart';

/// 用量统计、收藏夹、离线提醒配置、Markdown 导出、抽屉分组与模型/偏好管理。
mixin _WorkspaceExtrasMixin on _AppControllerState {
  List<DiagLogEntry> get logs => List.unmodifiable(_logs);

  List<DiagLogEntry> get rawTrafficLogs => List.unmodifiable(_rawTrafficLogs);

  /// 聚合当前活跃会话所有消息的去重文件变更 Diff 列表。
  List<FileDiffItem> get activeSessionDiffs {
    var result = const <FileDiffItem>[];
    for (final msg in activeMessages) {
      for (final tc in msg.toolCalls) {
        if (tc.fileDiffs.isNotEmpty) {
          result = mergeFileDiffs(result, tc.fileDiffs);
        }
      }
    }
    return result;
  }

  /// 返回指定会话的附加工作目录列表。
  List<String> additionalDirsFor(String? sessionId) {
    if (sessionId == null || sessionId.isEmpty) return const [];
    return List.unmodifiable(_sessionAdditionalDirs[sessionId] ?? const []);
  }

  /// 获取会话展示标题：优先返回用户本地重命名的别名，其次回退服务端标题。
  String displayTitleFor(SessionSummary session) {
    final alias = sessionAliases[session.sessionId]?.trim();
    if (alias != null && alias.isNotEmpty) return alias;
    final raw = session.title.trim();
    return raw.isNotEmpty ? raw : '未命名会话';
  }

  /// 按 sessionId 查找会话标题（优先本地别名，未找到或为空时回退「未命名会话」）。
  String sessionTitleFor(String sid) {
    if (sid.isEmpty) return '未命名会话';
    final alias = sessionAliases[sid]?.trim();
    if (alias != null && alias.isNotEmpty) return alias;
    for (final s in sessions) {
      if (s.sessionId == sid) {
        final t = s.title.trim();
        return t.isNotEmpty ? t : '未命名会话';
      }
    }
    return '未命名会话';
  }

  /// 查询指定会话是否已被本地归档隐藏。
  bool isSessionArchived(String sid) => archivedSessionIds.contains(sid);

  /// 本地重命名会话别名（空串时清除别名并恢复服务端原标题，不调用破坏性远端接口）。
  Future<void> renameSessionAlias(String sid, String alias) async {
    if (sid.isEmpty) return;
    final clean = alias.trim();
    final next = Map<String, String>.from(sessionAliases);
    if (clean.isEmpty) {
      next.remove(sid);
    } else {
      next[sid] = clean;
    }
    sessionAliases = Map.unmodifiable(next);
    _notifySafe();
    await store.saveSessionAliases(next, serverId: _currentServerId);
  }

  /// 本地切换会话归档/取消归档状态（仅本地列表隐藏，不调用 session/close）。
  Future<void> toggleArchiveSession(String sid) async {
    if (sid.isEmpty) return;
    final next = Set<String>.from(archivedSessionIds);
    if (!next.add(sid)) {
      next.remove(sid);
    }
    archivedSessionIds = Set.unmodifiable(next);
    _notifySafe();
    await store.saveArchivedSessionIds(next, serverId: _currentServerId);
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

  /// 左侧抽屉默认首次仅展开当前活跃会话所属项目；
  /// 一旦初始化完成，完全尊重用户手动折叠/展开，不再因存在活跃任务而强行锁死展开。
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
    return _expandedProjectCwds.contains(group.cwd);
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

  Future<void> switchModel(String modelId) async {
    final sid = activeSessionId;
    if (sid == null || !isConnected) return;
    final configId = _modelConfigOptionId ?? 'model';
    try {
      final res = await client.setConfigOption(
        sessionId: sid,
        configId: configId,
        value: modelId,
      );
      currentModelId = modelId;
      // 同步解析服务端返回的最新 configOptions，自动匹配新模型专属思考档位
      if (res['configOptions'] is List) {
        _applyConfigOptionsList(res['configOptions'], targetSessionId: sid);
      }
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
      final res = await client.setConfigOption(
        sessionId: sid,
        configId: configId,
        value: levelId,
      );
      currentThoughtLevel = levelId;
      if (res['configOptions'] is List) {
        _applyConfigOptionsList(res['configOptions'], targetSessionId: sid);
      }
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
    await store.savePinnedSessionIds(next, serverId: _currentServerId);
  }

  Future<void> updatePreferences(AppPreferences next) async {
    if (_disposed) return;
    preferences = next;
    _notifySafe();
    await store.savePreferences(next);
  }

  /// 跨会话离线全文搜索（0 联网、0 Token）：
  /// 合并本地持久化缓存与内存活跃会话消息，按时间倒序去重并补全会话展示标题（含本地重命名别名）。
  Future<List<CrossSessionSearchHit>> searchAllSessionsOffline(
    String query,
  ) async {
    final normalized = normalizeOfflineSearchQuery(query);
    if (normalized.isEmpty) return const [];

    const maxHits = 60;
    final storedHits = await store.searchCachedMessages(
      normalized,
      serverId: _currentServerId,
      limit: maxHits,
    );
    final memHits = searchInMemoryCachedMessages(
      normalized,
      sessions: sessions,
      entries: _messagesBySession.entries,
      limit: maxHits,
    );

    final sessionById = <String, SessionSummary>{
      for (final s in sessions) s.sessionId: s,
    };

    String resolveTitle(CrossSessionSearchHit hit) {
      final summary = sessionById[hit.sessionId];
      if (summary != null) return displayTitleFor(summary);
      final alias = sessionAliases[hit.sessionId]?.trim();
      if (alias != null && alias.isNotEmpty) return alias;
      return resolveCachedSessionTitle(hit.sessionTitle);
    }

    final merged = <String, CrossSessionSearchHit>{};
    for (final hit in storedHits) {
      merged['${hit.sessionId}\x00${hit.messageId}'] =
          hit.copyWith(sessionTitle: resolveTitle(hit));
    }
    for (final hit in memHits) {
      merged['${hit.sessionId}\x00${hit.messageId}'] =
          hit.copyWith(sessionTitle: resolveTitle(hit));
    }

    final list = merged.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    if (list.length > maxHits) {
      return List.unmodifiable(list.sublist(0, maxHits));
    }
    return List.unmodifiable(list);
  }

  bool isMessageBookmarked(String msgId) =>
      bookmarks.any((b) => b.id == msgId);

  Future<void> toggleBookmark(ChatMessage msg) async {
    if (isMessageBookmarked(msg.id)) {
      await removeBookmark(msg.id);
      return;
    }
    final sid = activeSessionId ?? '';
    final sessionTitle = sessionTitleFor(sid);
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

  Future<void> restoreBookmark(BookmarkedMessage item) async {
    if (isMessageBookmarked(item.id)) return;
    bookmarks = List.unmodifiable([item, ...bookmarks]);
    _notifySafe();
    await store.saveBookmark(item, serverId: _currentServerId);
  }

  @override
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

  Future<ServerDirListing?> listServerDirs({String? path}) async {
    if (!isConnected) return null;
    try {
      return await client.fetchServerDirs(path: path);
    } catch (e) {
      _addLog('WARN', '获取服务端目录失败: $e');
      return null;
    }
  }

  String _activeWorkspaceCwd() {
    final active = activeSession;
    if (active != null && active.cwd.trim().isNotEmpty) {
      return active.cwd.trim();
    }
    return config.defaultCwd.trim().isEmpty ? '/root' : config.defaultCwd.trim();
  }

  @override
  Future<void> refreshWorkspaceFiles({bool force = false}) async {
    if (!isConnected) return;
    final cwd = _activeWorkspaceCwd();
    if (!force && _workspaceFilesCwd == cwd && workspaceFiles.isNotEmpty) {
      return;
    }
    try {
      final list = await client.fetchWorkspaceFiles(cwd: cwd, limit: 200);
      if (_disposed) return;
      _workspaceFilesCwd = cwd;
      workspaceFiles = List.unmodifiable(list);
      _notifySafe();
    } catch (e) {
      _addLog('WARN', '刷新工作区文件索引失败: $e');
    }
  }

  Future<WorkspaceGitStatus?> loadWorkspaceGitStatus() async {
    if (!isConnected) return null;
    try {
      return await client.fetchGitStatus(cwd: _activeWorkspaceCwd());
    } catch (e) {
      _addLog('WARN', '读取工作区 Git 状态失败: $e');
      return null;
    }
  }

  Future<List<String>> searchWorkspaceFiles(String query) async {
    if (!isConnected) return const [];
    try {
      return await client.fetchWorkspaceFiles(
        cwd: _activeWorkspaceCwd(),
        query: query,
        limit: 120,
      );
    } catch (e) {
      _addLog('WARN', '搜索工作区文件失败: $e');
      return const [];
    }
  }

  Future<WorkspaceFilePreview?> readWorkspaceFile(
    String relPath, {
    String? cwd,
  }) async {
    if (!isConnected) return null;
    try {
      final targetCwd =
          (cwd != null && cwd.trim().isNotEmpty) ? cwd.trim() : _activeWorkspaceCwd();
      return await client.readWorkspaceFile(
        cwd: targetCwd,
        filePath: relPath,
      );
    } catch (e) {
      _addLog('WARN', '读取工作区文件失败: $e');
      rethrow;
    }
  }

  /// 调用官方 ACP session/close 关闭并清理会话。
  Future<void> closeSession(String sessionId) async {
    if (isConnected) {
      try {
        await client.closeSession(sessionId);
      } catch (e) {
        _addLog('WARN', '服务端关闭会话失败（继续本地清理）: $e');
      }
    }
    _materializedSessions.remove(sessionId);
    _sendingSessionIds.remove(sessionId);
    _localPromptInFlight.remove(sessionId);
    _cancelledSessions.remove(sessionId);
    _queuedPromptsBySession.remove(sessionId);
    _permissionQueue.removeWhere((p) => p.sessionId == sessionId);
    _messagesBySession.remove(sessionId);
    _syncedSessionUpdatedAt.remove(sessionId);
    _sessionAdditionalDirs.remove(sessionId);
    final nextRemoteRun = Set<String>.from(remoteRunningSessionIds)
      ..remove(sessionId);
    remoteRunningSessionIds = Set.unmodifiable(nextRemoteRun);
    final nextRemoteWait = Set<String>.from(remoteWaitingApprovalSessionIds)
      ..remove(sessionId);
    remoteWaitingApprovalSessionIds = Set.unmodifiable(nextRemoteWait);
    sessions = sessions.where((s) => s.sessionId != sessionId).toList();
    if (pinnedSessionIds.contains(sessionId)) {
      final nextPins = Set<String>.from(pinnedSessionIds)..remove(sessionId);
      pinnedSessionIds = Set.unmodifiable(nextPins);
      unawaited(store.savePinnedSessionIds(nextPins, serverId: _currentServerId));
    }
    if (sessionAliases.containsKey(sessionId)) {
      final nextAliases = Map<String, String>.from(sessionAliases)
        ..remove(sessionId);
      sessionAliases = Map.unmodifiable(nextAliases);
      unawaited(store.saveSessionAliases(nextAliases, serverId: _currentServerId));
    }
    if (archivedSessionIds.contains(sessionId)) {
      final nextArchived = Set<String>.from(archivedSessionIds)
        ..remove(sessionId);
      archivedSessionIds = Set.unmodifiable(nextArchived);
      unawaited(
        store.saveArchivedSessionIds(nextArchived, serverId: _currentServerId),
      );
    }
    unawaited(store.deleteSessionData(sessionId, serverId: _currentServerId));
    unawaited(store.saveSessions(sessions, serverId: _currentServerId));
    if (recentSessionIds.contains(sessionId)) {
      recentSessionIds = List.unmodifiable(
        recentSessionIds.where((id) => id != sessionId),
      );
    }
    _setSessionHasDraft(sessionId, false);
    if (activeSessionId == sessionId) {
      if (sessions.isNotEmpty) {
        final nextSid = sessions.first.sessionId;
        activeSessionId = null;
        _notifySafe();
        await selectSession(nextSid);
        return;
      }
      activeSessionId = null;
      activeContextTokens = 0;
      workspaceFiles = const [];
      _workspaceFilesCwd = null;
      unawaited(
        store.saveLastSessionId(null, serverId: _currentServerId),
      );
    }
    _notifySafe();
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
  void _notifyTurnCompleted(String sid) {
    if (_disposed ||
        !_inBackground ||
        !preferences.localNotificationsEnabled ||
        !_turnNotifiedSessions.add(sid)) {
      return;
    }
    var title = 'Agy';
    for (final s in sessions) {
      if (s.sessionId == sid && s.title.trim().isNotEmpty) {
        title = s.title.trim();
        break;
      }
    }
    final preview = _lastAssistantPreview(_messagesBySession[sid] ?? const []);
    unawaited(notifier.show(
      id: _notifySeq++,
      title: '$title · 回复已完成',
      body: preview.isNotEmpty ? preview : '请返回查看最新回复',
    ));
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
    } catch (_) {
      // 桥接未支持目录索引或暂不可达时静默忽略，下次连接再同步
    }
  }

  Future<void> loadUsageStats({String? range}) async {
    if (range != null && range.trim().isNotEmpty) {
      usageRange = range.trim();
    }
    if (!isConnected) {
      usageStatsError = '当前未连接到服务器';
      _notifySafe();
      return;
    }
    final sid = usageRange == 'session' ? activeSessionId : null;
    if (usageRange == 'session' && (sid == null || sid.isEmpty)) {
      usageStatsError = '当前无活跃会话';
      _notifySafe();
      return;
    }

    isLoadingUsageStats = true;
    usageStatsError = null;
    _notifySafe();
    try {
      usageStats = await client.fetchUsageStats(
        range: usageRange,
        sessionId: sid,
      );
      if (usageStats != null &&
          usageStats!.sessionId == activeSessionId &&
          activeSessionId != null) {
        activeContextTokens = usageStats!.latestContextTokens;
        if (usageStats!.contextWindowLimit > 0) {
          activeContextLimit = usageStats!.contextWindowLimit;
        }
      }
    } catch (e) {
      usageStatsError = '$e';
      _addLog('WARN', '获取用量统计失败: $e');
    } finally {
      isLoadingUsageStats = false;
      _notifySafe();
    }
  }

  void setCaptureRawTraffic(bool enabled) {
    captureRawTraffic = enabled;
    _notifySafe();
  }

  void clearRawTrafficLogs() {
    _rawTrafficLogs.clear();
    _notifySafe();
  }

  void _handleRawFrame(String direction, String rawJson) {
    if (!captureRawTraffic) return;
    final preview = rawJson.length > 2000
        ? '${rawJson.substring(0, 2000)}…(${rawJson.length}B)'
        : rawJson;
    _rawTrafficLogs.add(DiagLogEntry(
      time: DateTime.now(),
      level: direction,
      message: preview,
    ));
    if (_rawTrafficLogs.length > _AppControllerState._maxRawTrafficLogs) {
      _rawTrafficLogs.removeRange(
        0,
        _rawTrafficLogs.length - _AppControllerState._maxRawTrafficLogs,
      );
    }
    _notifySafe();
  }

  String exportActiveSessionMarkdown() => formatSessionMarkdown(
        session: activeSession,
        messages: activeMessages,
      );

  void clearLogs() {
    _logs.clear();
    _notifySafe();
  }

  Future<void> _reloadNavigationState() async {
    draftSessionIds = Set.unmodifiable(
      await store.loadDraftSessionIds(serverId: _currentServerId),
    );
    _recordRecentSession(activeSessionId);
  }

  @override
  void _recordRecentSession(String? sid) {
    final clean = sid?.trim() ?? '';
    if (clean.isEmpty) return;
    final next = <String>[
      clean,
      for (final id in recentSessionIds)
        if (id != clean) id,
    ];
    recentSessionIds = List.unmodifiable(
      next.length > 5 ? next.sublist(0, 5) : next,
    );
  }

  /// 最近访问的最多 5 个会话摘要（MRU 优先，不足 5 个时按会话更新时间补充非归档会话）。
  List<SessionSummary> get recentSessions {
    final byId = {for (final s in sessions) s.sessionId: s};
    final result = <SessionSummary>[];
    final seen = <String>{};
    for (final id in recentSessionIds) {
      final s = byId[id];
      if (s != null && seen.add(id)) {
        result.add(s);
      }
      if (result.length >= 5) return List.unmodifiable(result);
    }
    final rest = sessions
        .where((s) => !seen.contains(s.sessionId) && !isSessionArchived(s.sessionId))
        .toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    for (final s in rest) {
      result.add(s);
      if (result.length >= 5) break;
    }
    return List.unmodifiable(result);
  }

  /// 更新并持久化常用语列表（自动过滤空白条目）。
  Future<void> updateQuickPrompts(List<String> next) async {
    final cleaned = List<String>.unmodifiable(
      next.map((e) => e.trim()).where((e) => e.isNotEmpty),
    );
    await updatePreferences(preferences.copyWith(quickPrompts: cleaned));
  }

  /// 去重追加一条常用语并持久化（已存在相同内容或为空时返回 false）。
  Future<bool> addQuickPrompt(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    if (preferences.quickPrompts.contains(trimmed)) return false;
    await updateQuickPrompts([...preferences.quickPrompts, trimmed]);
    return true;
  }

  void _setSessionHasDraft(String sid, bool hasDraft) {
    if (sid.isEmpty) return;
    final current = draftSessionIds.contains(sid);
    if (current == hasDraft) return;
    final next = Set<String>.from(draftSessionIds);
    if (hasDraft) {
      next.add(sid);
    } else {
      next.remove(sid);
    }
    draftSessionIds = Set.unmodifiable(next);
  }

  Future<String> loadDraftForActive() async {
    final sid = activeSessionId;
    if (sid == null) return '';
    return store.loadDraft(sid, serverId: _currentServerId);
  }

  Future<void> saveDraftForActive(String text) async {
    final sid = activeSessionId;
    if (sid == null) return;
    await store.saveDraft(sid, text, serverId: _currentServerId);
    final before = draftSessionIds;
    _setSessionHasDraft(sid, text.trim().isNotEmpty);
    if (!identical(before, draftSessionIds)) {
      _notifySafe();
    }
  }
}

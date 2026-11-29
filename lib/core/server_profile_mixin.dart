part of 'app_controller.dart';

/// 多服务器档案切换、离线用量统计、原始协议流量监控、Diff 聚合与 Markdown 导出。
mixin _ServerProfileMixin on _AppControllerState {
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

  Future<void> saveServerAndConnect({
    required ServerConfig nextConfig,
    required String nextToken,
  }) async {
    final cleanToken = nextToken.trim();
    final targetId = (activeServerId != null && activeServerId!.isNotEmpty)
        ? activeServerId!
        : 'default';
    await upsertServerProfile(
      ServerProfile(id: targetId, config: nextConfig),
      token: cleanToken,
      activate: true,
    );
  }

  Future<void> switchServer(String serverId) async {
    ServerProfile? target;
    for (final p in serverProfiles) {
      if (p.id == serverId) {
        target = p;
        break;
      }
    }
    if (target == null) return;
    if (activeServerId == serverId &&
        (isConnected || phase == ConnectionPhase.connecting)) {
      return;
    }

    await client.disconnect(silent: true);
    _reconnectTimer?.cancel();
    _reconnectAttempts = 0;
    _materializedSessions.clear();
    _resumingCompleters.clear();
    _stagingMessages.clear();
    _reloadInFlight.clear();
    _permissionQueue.clear();
    _queuedPromptsBySession.clear();
    _sendingSessionIds.clear();

    activeServerId = target.id;
    config = target.config;
    token = await store.loadTokenForServer(target.id);
    await store.saveActiveServerId(target.id);
    await store.saveConfig(config);
    await store.saveToken(token);

    sessions = await store.loadSessions(serverId: _currentServerId);
    bookmarks = List.unmodifiable(
      await store.loadBookmarks(serverId: _currentServerId),
    );
    activeSessionId = null;
    _messagesBySession.clear();
    availableModels = const [];
    currentModelId = null;
    _modelConfigOptionId = null;
    availableModes = const [];
    currentModeId = null;
    tierName = null;
    availableThoughtLevels = const [];
    currentThoughtLevel = null;
    _thoughtConfigOptionId = null;
    usageStats = null;
    usageStatsError = null;
    activeContextTokens = 0;
    activeContextLimit = 1000000;
    bridgeNotifyConfig = const BridgeNotifyConfig();
    errorMessage = null;
    phase = ConnectionPhase.disconnected;
    _notifySafe();

    if (config.isConfigured) {
      await connectAndSync();
    }
  }

  Future<void> upsertServerProfile(
    ServerProfile profile, {
    required String token,
    bool activate = true,
  }) async {
    final cleanToken = token.trim();
    final nextList = List<ServerProfile>.from(serverProfiles);
    final idx = nextList.indexWhere((p) => p.id == profile.id);
    if (idx >= 0) {
      nextList[idx] = profile;
    } else {
      nextList.add(profile);
    }
    serverProfiles = List.unmodifiable(nextList);
    await store.saveServerProfiles(serverProfiles);
    await store.saveTokenForServer(profile.id, cleanToken);

    if (!activate) {
      _notifySafe();
      return;
    }

    if (activeServerId == profile.id) {
      activeServerId = profile.id;
      config = profile.config;
      this.token = cleanToken;
      await store.saveActiveServerId(profile.id);
      await store.saveConfig(config);
      await store.saveToken(cleanToken);
      _notifySafe();
      await connectAndSync();
    } else {
      await switchServer(profile.id);
    }
  }

  Future<void> deleteServerProfile(String serverId) async {
    final nextList = serverProfiles.where((p) => p.id != serverId).toList();
    serverProfiles = List.unmodifiable(nextList);
    await store.saveServerProfiles(serverProfiles);
    await store.saveTokenForServer(serverId, '');

    if (activeServerId != serverId) {
      _notifySafe();
      return;
    }

    if (serverProfiles.isNotEmpty) {
      await switchServer(serverProfiles.first.id);
      return;
    }

    await client.disconnect(silent: true);
    _reconnectTimer?.cancel();
    _reconnectAttempts = 0;
    _materializedSessions.clear();
    _resumingCompleters.clear();
    _stagingMessages.clear();
    _reloadInFlight.clear();
    _permissionQueue.clear();
    _queuedPromptsBySession.clear();
    _sendingSessionIds.clear();

    activeServerId = null;
    config = const ServerConfig();
    token = '';
    phase = ConnectionPhase.disconnected;
    sessions = const [];
    bookmarks = const [];
    activeSessionId = null;
    _messagesBySession.clear();
    usageStats = null;
    usageStatsError = null;
    activeContextTokens = 0;
    activeContextLimit = 1000000;
    bridgeNotifyConfig = const BridgeNotifyConfig();
    errorMessage = null;
    await store.saveActiveServerId(null);
    await store.saveConfig(config);
    await store.saveToken('');
    _notifySafe();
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
}

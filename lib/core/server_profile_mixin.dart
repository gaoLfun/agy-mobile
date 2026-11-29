part of 'app_controller.dart';

/// 多服务器档案管理与跨服切换隔离。
mixin _ServerProfileMixin on _AppControllerState {
  void _clearTurnMetricsState() {
    _turnStartedAt.clear();
    _thinkingStartedAt.clear();
    _thinkingAccumMs.clear();
    _sessionLastUsage.clear();
    _turnBaseUsage.clear();
    _turnUsageDelta.clear();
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
    _localPromptInFlight.clear();
    _cancelledSessions.clear();
    _reconcileAfterTurnFinish.clear();
    _turnNotifiedSessions.clear();
    remoteRunningSessionIds = const {};
    remoteWaitingApprovalSessionIds = const {};
    _receivedBridgeStatusSnapshot = false;
    _reconnectNeedsReconcile = false;
    _expandedProjectCwds.clear();
    _drawerExpandInitialized = false;
    _clearTurnMetricsState();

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
    _syncedSessionUpdatedAt = Map<String, int>.from(
      await store.loadSyncedUpdatedAt(serverId: _currentServerId),
    );
    pinnedSessionIds = Set.unmodifiable(
      await store.loadPinnedSessionIds(serverId: _currentServerId),
    );
    sessionAliases = Map.unmodifiable(
      await store.loadSessionAliases(serverId: _currentServerId),
    );
    archivedSessionIds = Set.unmodifiable(
      await store.loadArchivedSessionIds(serverId: _currentServerId),
    );
    _messagesBySession.clear();
    final savedLastSid =
        await store.loadLastSessionId(serverId: _currentServerId);
    activeSessionId =
        (savedLastSid != null && savedLastSid.isNotEmpty) ? savedLastSid : null;
    if (activeSessionId != null) {
      final cached = await store.loadMessages(
        activeSessionId!,
        serverId: _currentServerId,
      );
      if (cached.isNotEmpty) {
        _messagesBySession[activeSessionId!] = cached;
      }
    }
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
    workspaceFiles = const [];
    _workspaceFilesCwd = null;
    _sessionAdditionalDirs.clear();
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
    await store.clearServerData(serverId);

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
    _localPromptInFlight.clear();
    _cancelledSessions.clear();
    _reconcileAfterTurnFinish.clear();
    _turnNotifiedSessions.clear();
    remoteRunningSessionIds = const {};
    remoteWaitingApprovalSessionIds = const {};
    _receivedBridgeStatusSnapshot = false;
    _reconnectNeedsReconcile = false;
    _expandedProjectCwds.clear();
    _drawerExpandInitialized = false;
    _clearTurnMetricsState();

    activeServerId = null;
    config = const ServerConfig();
    token = '';
    phase = ConnectionPhase.disconnected;
    sessions = const [];
    bookmarks = const [];
    _syncedSessionUpdatedAt = {};
    pinnedSessionIds = const {};
    sessionAliases = const {};
    archivedSessionIds = const {};
    activeSessionId = null;
    _messagesBySession.clear();
    usageStats = null;
    usageStatsError = null;
    activeContextTokens = 0;
    activeContextLimit = 1000000;
    bridgeNotifyConfig = const BridgeNotifyConfig();
    workspaceFiles = const [];
    _workspaceFilesCwd = null;
    _sessionAdditionalDirs.clear();
    errorMessage = null;
    await store.saveActiveServerId(null);
    await store.saveConfig(config);
    await store.saveToken('');
    _notifySafe();
  }
}

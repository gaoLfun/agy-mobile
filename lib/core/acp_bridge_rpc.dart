part of 'acp_client.dart';

/// 桥接层只读扩展 RPC（统计、提醒配置、目录浏览、Git Diff、文件列表与预览）及会话关闭。
extension AcpBridgeRpcExtension on AcpClient {
  Future<UsageStatsReport> fetchUsageStats({
    required String range,
    String? sessionId,
  }) async {
    final params = <String, dynamic>{
      'range': range,
      if (sessionId != null && sessionId.isNotEmpty) 'sessionId': sessionId,
    };
    final res = await sendRequest(
      'bridge/stats',
      params,
      timeout: const Duration(seconds: 15),
    );
    return AcpClient.parseUsageStats(
      res,
      fallbackRange: range,
      fallbackSessionId: sessionId,
    );
  }

  /// 按需查询官方账号剩余配额（桥接端仅在用户触发时调用官方 CLI `/usage`，带冷却缓存）。
  Future<AccountQuotaReport> fetchAccountQuota({bool force = false}) async {
    final res = await sendRequest(
      'bridge/quota',
      {'force': force},
      timeout: const Duration(seconds: 28),
    );
    return AccountQuotaReport.fromJson(res);
  }

  Future<BridgeNotifyConfig> fetchBridgeNotifyConfig() async {
    final res = await sendRequest(
      'bridge/notify_config',
      <String, dynamic>{},
      timeout: const Duration(seconds: 15),
    );
    return _parseBridgeNotifyConfig(res);
  }

  Future<BridgeNotifyConfig> updateBridgeNotifyConfig(
    BridgeNotifyConfig cfg,
  ) async {
    final res = await sendRequest(
      'bridge/notify_config',
      cfg.toJson(),
      timeout: const Duration(seconds: 15),
    );
    if (!res.containsKey('enabled') &&
        !res.containsKey('minDurationSec') &&
        !res.containsKey('onlyWhenDisconnected') &&
        res['config'] is! Map<String, dynamic>) {
      return cfg;
    }
    return _parseBridgeNotifyConfig(res);
  }

  BridgeNotifyConfig _parseBridgeNotifyConfig(Map<String, dynamic> res) {
    final nested = res['config'];
    if (nested is Map<String, dynamic> && !res.containsKey('enabled')) {
      return BridgeNotifyConfig.fromJson(nested);
    }
    return BridgeNotifyConfig.fromJson(res);
  }

  Future<ServerDirListing> fetchServerDirs({String? path}) async {
    final res = await sendRequest(
      'bridge/list_dirs',
      {if (path != null && path.trim().isNotEmpty) 'path': path.trim()},
      timeout: const Duration(seconds: 10),
    );
    return ServerDirListing.fromJson(res);
  }

  Future<WorkspaceGitStatus> fetchGitStatus({required String cwd}) async {
    final res = await sendRequest(
      'bridge/git_status',
      {'cwd': cwd},
      timeout: const Duration(seconds: 15),
    );
    return WorkspaceGitStatus.fromJson(res);
  }

  Future<List<String>> fetchWorkspaceFiles({
    required String cwd,
    String query = '',
    int limit = 120,
  }) async {
    final res = await sendRequest(
      'bridge/list_files',
      {
        'cwd': cwd,
        if (query.trim().isNotEmpty) 'query': query.trim(),
        'limit': limit,
      },
      timeout: const Duration(seconds: 10),
    );
    final raw = (res['files'] as List<dynamic>?) ?? const [];
    return raw.whereType<String>().toList(growable: false);
  }

  Future<WorkspaceFilePreview> readWorkspaceFile({
    required String cwd,
    required String filePath,
  }) async {
    final res = await sendRequest(
      'bridge/read_file',
      {'cwd': cwd, 'path': filePath},
      timeout: const Duration(seconds: 12),
    );
    return WorkspaceFilePreview.fromJson(res);
  }

  Future<void> closeSession(String sessionId) async {
    await sendRequest(
      'session/close',
      {'sessionId': sessionId},
      timeout: const Duration(seconds: 12),
    );
  }
}

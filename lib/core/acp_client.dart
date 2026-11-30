/// ACP（Agent Client Protocol）JSON-RPC over WebSocket 客户端实现。
/// 负责握手初始化、会话读写、流式通知分发、审批回包与桥接只读扩展调用。
library;

import 'dart:async';
import 'dart:convert';

import 'acp_models.dart';
import 'acp_parsers.dart';
import 'ws_transport.dart';

part 'acp_bridge_rpc.dart';

class AcpRpcException implements Exception {
  final int code;
  final String message;

  const AcpRpcException(this.code, this.message);

  @override
  String toString() => 'ACP 错误 ($code): $message';
}

class AcpInitializeInfo {
  final String agentName;
  final String agentVersion;
  final bool canLoadSession;
  final bool canResumeSession;
  final bool canListSessions;
  final bool supportsImage;

  const AcpInitializeInfo({
    required this.agentName,
    required this.agentVersion,
    required this.canLoadSession,
    required this.canResumeSession,
    required this.canListSessions,
    required this.supportsImage,
  });
}

class AcpSessionMetadata {
  final String sessionId;
  final List<SelectOption> models;
  final String? currentModelId;
  final String? modelConfigOptionId;
  final List<SelectOption> modes;
  final String? currentModeId;
  final String? modeConfigOptionId;
  final String? tierName;
  final List<SelectOption> thoughtLevels;
  final String? currentThoughtLevel;
  final String? thoughtConfigOptionId;

  const AcpSessionMetadata({
    required this.sessionId,
    this.models = const [],
    this.currentModelId,
    this.modelConfigOptionId,
    this.modes = const [],
    this.currentModeId,
    this.modeConfigOptionId,
    this.tierName,
    this.thoughtLevels = const [],
    this.currentThoughtLevel,
    this.thoughtConfigOptionId,
  });
}

/// 极简纯 Dart ACP JSON-RPC 2.0 客户端（严格薄交互，不篡改提示词与上下文）。
class AcpClient {
  final AcpWebSocketConnector _connector;
  final void Function(String level, String message)? onLog;
  final void Function(Map<String, dynamic> update)? onSessionUpdate;
  final void Function(PermissionRequestItem request)? onPermissionRequest;
  final void Function(ElicitationRequestItem request)? onElicitationRequest;
  final void Function(bool isReconnect, String clientId, bool needsReconcile)?
      onBridgeEvent;
  final void Function()? onBridgeRestarted;
  final void Function(Set<String> runningIds, Set<String> waitingApprovalIds)?
      onBridgeSessionStatus;
  final void Function(String sessionId, String status)? onBridgeTurnFinished;
  final void Function(Map<String, dynamic> notice)? onBridgeNotice;
  final void Function(Map<String, dynamic> params)? onPromptSuggestions;
  final void Function(String reason)? onDisconnected;
  void Function(String direction, String rawJson)? onRawFrame;

  AcpWebSocket? _ws;
  StreamSubscription<String>? _sub;
  int _nextId = 1;
  final Map<int, Completer<Map<String, dynamic>>> _pending = {};
  bool _manualClose = false;
  int? lastCloseCode;
  String? lastCloseReason;

  AcpClient({
    AcpWebSocketConnector? connector,
    this.onLog,
    this.onSessionUpdate,
    this.onPermissionRequest,
    this.onElicitationRequest,
    this.onBridgeEvent,
    this.onBridgeRestarted,
    this.onBridgeSessionStatus,
    this.onBridgeTurnFinished,
    this.onBridgeNotice,
    this.onPromptSuggestions,
    this.onDisconnected,
    this.onRawFrame,
  }) : _connector = connector ?? connectPlatformWebSocket;

  bool get isConnected => _ws != null;

  Future<void> connect({
    required Uri uri,
    required String token,
    required String clientId,
  }) async {
    await disconnect(silent: true);
    _manualClose = false;
    lastCloseCode = null;
    lastCloseReason = null;
    final headers = <String, String>{
      'X-Client-Id': clientId,
      if (token.trim().isNotEmpty) 'Authorization': 'Bearer ${token.trim()}',
    };
    _log('INFO', '正在连接 ${uri.scheme}://${uri.authority} (clientId=$clientId)');
    final ws = await _connector(uri, headers: headers);
    _ws = ws;
    _sub = ws.messages.listen(
      _handleRawMessage,
      onError: (Object err) {
        _log('WARN', 'WebSocket 传输错误: $err');
        _handleTransportClosed('传输异常: $err');
      },
      onDone: () {
        _handleTransportClosed('连接已关闭');
      },
    );
  }

  Future<void> disconnect({bool silent = false}) async {
    _manualClose = true;
    await _sub?.cancel();
    _sub = null;
    final ws = _ws;
    _ws = null;
    if (ws != null) {
      await ws.close();
    }
    _failAllPending('连接已断开');
    if (!silent) {
      onDisconnected?.call('主动断开');
    }
  }

  Future<AcpInitializeInfo> initialize() async {
    final res = await sendRequest('initialize', {
      'protocolVersion': 1,
      'clientCapabilities': <String, dynamic>{
        'elicitation': <String, dynamic>{
          'form': <String, dynamic>{},
          'url': <String, dynamic>{},
        },
      },
      'clientInfo': {'name': 'agy-mobile', 'version': '0.13.0'},
    });
    return parseInitializeResult(res);
  }

  Future<List<SessionSummary>> listSessions({
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final res = await sendRequest(
      'session/list',
      <String, dynamic>{},
      timeout: timeout,
    );
    return parseSessionList(res);
  }

  Future<AcpSessionMetadata> newSession({
    required String cwd,
    List<String> additionalDirectories = const [],
  }) async {
    final cleanExtra = additionalDirectories
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final res = await sendRequest('session/new', {
      'cwd': cwd,
      'mcpServers': const <dynamic>[],
      if (cleanExtra.isNotEmpty) 'additionalDirectories': cleanExtra,
    });
    return parseSessionMetadata(res);
  }

  Future<AcpSessionMetadata> resumeSession({
    required String sessionId,
    required String cwd,
  }) async {
    final res = await sendRequest('session/resume', {
      'sessionId': sessionId,
      'cwd': cwd,
      'mcpServers': const <dynamic>[],
    });
    return parseSessionMetadata(res, fallbackSessionId: sessionId);
  }

  Future<AcpSessionMetadata> loadSession({
    required String sessionId,
    required String cwd,
    bool forceRefresh = false,
  }) async {
    final params = <String, dynamic>{
      'sessionId': sessionId,
      'cwd': cwd,
      'mcpServers': const <dynamic>[],
      if (forceRefresh) '_bridgeRefresh': true,
    };
    final res = await sendRequest(
      'session/load',
      params,
      timeout: const Duration(seconds: 45),
    );
    return parseSessionMetadata(res, fallbackSessionId: sessionId);
  }

  Future<Map<String, dynamic>> sendPrompt({
    required String sessionId,
    required String text,
    List<ChatImageAttachment> images = const [],
    List<ChatFileAttachment> files = const [],
  }) async {
    final blocks = <Map<String, dynamic>>[];
    if (text.isNotEmpty) {
      blocks.add({'type': 'text', 'text': text});
    }
    for (final img in images) {
      blocks.add({
        'type': 'image',
        'data': img.base64Data,
        'mimeType': img.mimeType,
      });
    }
    for (final file in files) {
      final safeName = Uri.encodeComponent(file.name);
      final resource = <String, dynamic>{
        'uri': 'file:///uploaded/$safeName',
        'mimeType': file.mimeType,
        if (file.textContent != null)
          'text': file.textContent
        else if (file.base64Data != null)
          'blob': file.base64Data,
      };
      blocks.add({'type': 'resource', 'resource': resource});
    }
    return sendRequest(
      'session/prompt',
      {'sessionId': sessionId, 'prompt': blocks},
      // 长推理或工具执行可能持续数分钟
      timeout: const Duration(minutes: 15),
    );
  }

  Future<void> cancelTurn(String sessionId) async {
    if (_ws == null) return;
    _sendRaw({
      'jsonrpc': '2.0',
      'method': 'session/cancel',
      'params': {'sessionId': sessionId},
    });
  }

  /// 上报客户端前后台状态（`background` / `foreground`），供桥接控制离线提醒判定。
  void sendBridgeClientState(String state) {
    if (_ws == null) return;
    _sendRaw({
      'jsonrpc': '2.0',
      'method': 'bridge/client_state',
      'params': {'state': state},
    });
  }

  Future<void> setMode({
    required String sessionId,
    required String modeId,
  }) async {
    await sendRequest('session/set_mode', {
      'sessionId': sessionId,
      'modeId': modeId,
    });
  }

  Future<Map<String, dynamic>> setConfigOption({
    required String sessionId,
    required String configId,
    required String value,
  }) async {
    return sendRequest('session/set_config_option', {
      'sessionId': sessionId,
      'configId': configId,
      'value': value,
    });
  }

  void respondPermission({
    required Object rpcId,
    String? optionId,
    bool cancelled = false,
  }) {
    final outcome = cancelled || optionId == null
        ? {'outcome': 'cancelled'}
        : {'outcome': 'selected', 'optionId': optionId};
    _sendRaw({
      'jsonrpc': '2.0',
      'id': rpcId,
      'result': {'outcome': outcome},
    });
    _log('INFO', '已回应权限审批 id=$rpcId outcome=${optionId ?? 'cancelled'}');
  }

  /// 回应 ACP `elicitation/create` 表单问答（action: accept / decline / cancel）。
  void respondElicitation({
    required Object rpcId,
    required String action,
    Map<String, dynamic>? content,
  }) {
    final result = <String, dynamic>{
      'action': action,
      if (action == 'accept' && content != null) 'content': content,
    };
    _sendRaw({
      'jsonrpc': '2.0',
      'id': rpcId,
      'result': result,
    });
    _log('INFO', '已回应问答表单 id=$rpcId action=$action');
  }

  Future<Map<String, dynamic>> sendRequest(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 25),
  }) async {
    if (_ws == null) {
      throw const AcpRpcException(-1, '尚未连接到服务器');
    }
    final id = _nextId++;
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;
    _sendRaw({
      'jsonrpc': '2.0',
      'id': id,
      'method': method,
      'params': params,
    });
    _log('DEBUG', '→ $method (#$id)');
    try {
      return await completer.future.timeout(timeout);
    } on TimeoutException {
      _pending.remove(id);
      throw AcpRpcException(-32000, '$method 请求超时');
    }
  }

  void _sendRaw(Map<String, dynamic> payload) {
    final ws = _ws;
    if (ws == null) return;
    final encoded = jsonEncode(payload);
    onRawFrame?.call('OUT', encoded);
    ws.send(encoded);
  }

  void _handleRawMessage(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return;
    onRawFrame?.call('IN', trimmed);
    final dynamic decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      return;
    }
    if (decoded is! Map<String, dynamic>) return;

    // 1) 桥接层事件：{"type": "connected" | "reconnect" | "bridge_restarted" | "bridge_session_status" | "bridge_turn_finished", ...}
    final bridgeType = decoded['type'];
    if (decoded['jsonrpc'] == null) {
      if (bridgeType == 'connected' || bridgeType == 'reconnect') {
        final cid = (decoded['clientId'] as String?) ?? '';
        final needsReconcile =
            bridgeType == 'reconnect' && decoded['needsReconcile'] == true;
        _log(
          'INFO',
          '← 桥接事件: $bridgeType (clientId=$cid'
          '${needsReconcile ? ', needsReconcile=true' : ''})',
        );
        if (decoded.containsKey('runningSessionIds') ||
            decoded.containsKey('pendingPermissionSessionIds')) {
          onBridgeSessionStatus?.call(
            _parseStringSet(decoded['runningSessionIds']),
            _parseStringSet(decoded['pendingPermissionSessionIds']),
          );
        }
        onBridgeEvent?.call(
          bridgeType == 'reconnect',
          cid,
          needsReconcile,
        );
        return;
      }
      if (bridgeType == 'bridge_restarted') {
        _log('WARN', '← 桥接服务已重启，需要重新附着会话');
        onBridgeRestarted?.call();
        return;
      }
      if (bridgeType == 'bridge_session_status') {
        onBridgeSessionStatus?.call(
          _parseStringSet(decoded['runningSessionIds']),
          _parseStringSet(decoded['pendingPermissionSessionIds']),
        );
        return;
      }
      if (bridgeType == 'bridge_turn_finished') {
        final sid = (decoded['sessionId'] as String?) ?? '';
        final status = (decoded['status'] as String?) ?? 'completed';
        if (sid.isNotEmpty) {
          _log('INFO', '← 桥接通知会话 $sid 本轮结束 ($status)');
          onBridgeTurnFinished?.call(sid, status);
        }
        return;
      }
    }

    final hasId = decoded.containsKey('id') && decoded['id'] != null;
    final method = decoded['method'] as String?;

    // 2) JSON-RPC Response（含 id 且无 method）
    if (hasId && method == null) {
      final rawId = decoded['id'];
      final intId = rawId is int ? rawId : int.tryParse('$rawId');
      final completer = intId != null ? _pending.remove(intId) : null;
      if (completer == null || completer.isCompleted) return;
      final err = decoded['error'];
      if (err is Map<String, dynamic>) {
        final code = (err['code'] as int?) ?? -1;
        final msg = (err['message'] as String?) ?? '未知错误';
        _log('WARN', '← #$intId 失败 ($code): $msg');
        completer.completeError(AcpRpcException(code, msg));
      } else {
        final result = decoded['result'];
        completer.complete(
          result is Map<String, dynamic> ? result : <String, dynamic>{},
        );
      }
      return;
    }

    // 3) 服务端发起的 JSON-RPC Request（session/request_permission 与 elicitation/create）
    if (hasId && method == 'session/request_permission') {
      final params = decoded['params'];
      if (params is Map<String, dynamic>) {
        final req = parsePermissionRequest(decoded['id'] as Object, params);
        _log('INFO', '← 收到权限审批: ${req.title}');
        onPermissionRequest?.call(req);
      }
      return;
    }
    if (hasId &&
        (method == 'elicitation/create' || method == 'session/elicitation')) {
      final params = decoded['params'];
      if (params is Map<String, dynamic>) {
        final req = parseElicitationRequest(decoded['id'] as Object, params);
        _log('INFO', '← 收到问答表单: ${req.message}');
        onElicitationRequest?.call(req);
      }
      return;
    }

    // 4) JSON-RPC Notification（session/update、bridge/notice、session_notice、prompt_suggestions_update）
    if (method == 'session/update') {
      final params = decoded['params'];
      if (params is Map<String, dynamic>) {
        onSessionUpdate?.call(params);
      }
    } else if (method == 'bridge/notice' || method == 'session_notice') {
      final params = decoded['params'];
      if (params is Map<String, dynamic>) {
        onBridgeNotice?.call(params);
      }
    } else if (method == 'prompt_suggestions_update') {
      final params = decoded['params'];
      if (params is Map<String, dynamic>) {
        onPromptSuggestions?.call(params);
      }
    }
  }

  void _handleTransportClosed(String reason) {
    final ws = _ws;
    final wasOpen = ws != null;
    if (ws != null) {
      lastCloseCode = ws.closeCode;
      lastCloseReason = ws.closeReason;
    }
    _ws = null;
    _sub = null;
    _failAllPending(reason);
    if (wasOpen && !_manualClose) {
      final suffix = (lastCloseCode != null || lastCloseReason != null)
          ? ' (code=$lastCloseCode, reason=$lastCloseReason)'
          : '';
      _log('WARN', '连接中断: $reason$suffix');
      onDisconnected?.call(reason);
    }
  }

  void _failAllPending(String reason) {
    if (_pending.isEmpty) return;
    final entries = _pending.values.toList();
    _pending.clear();
    for (final c in entries) {
      if (!c.isCompleted) {
        c.completeError(AcpRpcException(-1, reason));
      }
    }
  }

  void _log(String level, String msg) {
    onLog?.call(level, msg);
  }

  // ---- 静态解析辅助（供单元测试直接覆盖 agy acp 1.5.x 真实样本）----

  static AcpInitializeInfo parseInitializeResult(Map<String, dynamic> res) {
    final info = res['agentInfo'] as Map<String, dynamic>? ?? const {};
    final caps = res['agentCapabilities'] as Map<String, dynamic>? ?? const {};
    final promptCaps =
        caps['promptCapabilities'] as Map<String, dynamic>? ?? const {};
    final sessCaps =
        (caps['sessionCapabilities'] ?? caps['session_capabilities'])
            as Map<String, dynamic>? ??
        const {};
    return AcpInitializeInfo(
      agentName: (info['name'] as String?) ?? 'ACP Agent',
      agentVersion: (info['version'] as String?) ?? '',
      canLoadSession:
          (caps['loadSession'] == true) ||
          (caps['load_session'] == true) ||
          sessCaps.containsKey('load'),
      canResumeSession: sessCaps.containsKey('resume'),
      canListSessions: sessCaps.containsKey('list'),
      supportsImage: promptCaps['image'] == true,
    );
  }

  static List<SessionSummary> parseSessionList(Map<String, dynamic> res) {
    final rawList = res['sessions'];
    if (rawList is! List) return const [];
    final out = <SessionSummary>[];
    for (final item in rawList) {
      if (item is! Map<String, dynamic>) continue;
      final sid = (item['sessionId'] as String?) ?? '';
      if (sid.isEmpty) continue;
      final title = ((item['title'] as String?) ?? '').trim();
      final cwd = ((item['cwd'] as String?) ?? '/root').trim();
      DateTime? parsedTime;
      final rawTime = item['updatedAt'] ?? item['updateTime'];
      if (rawTime is String) {
        parsedTime = DateTime.tryParse(rawTime);
      }
      out.add(SessionSummary(
        sessionId: sid,
        title: title.isEmpty ? '未命名会话' : title,
        cwd: cwd.isEmpty ? '/root' : cwd,
        updatedAt: parsedTime ?? DateTime.now(),
        hasServerUpdatedAt: parsedTime != null,
        runStatus: parseSessionRunStatus(item['runStatus']),
      ));
    }
    return out;
  }

  static Set<String> _parseStringSet(Object? raw) {
    if (raw is! List) return const {};
    return raw
        .whereType<String>()
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet();
  }

  static AcpSessionMetadata parseSessionMetadata(
    Map<String, dynamic> res, {
    String fallbackSessionId = '',
  }) {
    final sid = (res['sessionId'] as String?) ?? fallbackSessionId;

    // 1) 解析 models 字段（agy acp 1.5.x 返回完整 27 档含思考强度的 modelId）
    final models = <SelectOption>[];
    String? currentModelId;
    String? modelConfigId;
    final rawModels = res['models'];
    if (rawModels is Map<String, dynamic>) {
      currentModelId = rawModels['currentModelId'] as String?;
      final avail = rawModels['availableModels'];
      if (avail is List) {
        for (final m in avail) {
          if (m is! Map<String, dynamic>) continue;
          final id = (m['modelId'] as String?) ?? '';
          if (id.isEmpty) continue;
          models.add(SelectOption(
            id: id,
            name: (m['name'] as String?) ?? id,
            description: (m['description'] as String?) ?? '',
          ));
        }
      }
    }

    // 2) 解析 modes 字段（default / accept-edits / auto / plan）
    final modes = <SelectOption>[];
    String? currentModeId;
    String? modeConfigId;
    final rawModes = res['modes'];
    if (rawModes is Map<String, dynamic>) {
      currentModeId = rawModes['currentModeId'] as String?;
      final avail = rawModes['availableModes'];
      if (avail is List) {
        for (final m in avail) {
          if (m is! Map<String, dynamic>) continue;
          final id = (m['id'] as String?) ?? '';
          if (id.isEmpty) continue;
          modes.add(SelectOption(
            id: id,
            name: (m['name'] as String?) ?? id,
            description: (m['description'] as String?) ?? '',
          ));
        }
      }
    }

    // 3) 解析 configOptions（优先获取 model / thought_level configId 以便通过 session/set_config_option 切换）
    final thoughtLevels = <SelectOption>[];
    String? currentThoughtLevel;
    String? thoughtConfigOptionId;
    final rawConfigs = res['configOptions'];
    if (rawConfigs is List) {
      for (final c in rawConfigs) {
        if (c is! Map<String, dynamic>) continue;
        final cid = (c['id'] as String?) ?? '';
        final cat = (c['category'] as String?) ?? '';
        if (cat == 'model' || cid == 'model') {
          modelConfigId = cid.isNotEmpty ? cid : 'model';
          final cur = c['currentValue'] as String?;
          final opts = c['options'];
          if (opts is List && opts.isNotEmpty) {
            // 若 configOptions 提供了可切换的 model 选项，优先以它为准保证 set_config_option 100% 合法
            models.clear();
            for (final o in opts) {
              if (o is! Map<String, dynamic>) continue;
              final val = (o['value'] as String?) ?? '';
              if (val.isEmpty) continue;
              models.add(SelectOption(
                id: val,
                name: (o['name'] as String?) ?? val,
                description: (o['description'] as String?) ?? '',
              ));
            }
            if (cur != null && cur.isNotEmpty) {
              currentModelId = cur;
            }
          }
        } else if (cat == 'mode' || cid == 'mode') {
          modeConfigId = cid.isNotEmpty ? cid : 'mode';
        } else if (cat == 'thought_level' || cid == 'thought_level') {
          thoughtConfigOptionId = cid.isNotEmpty ? cid : 'thought_level';
          final cur = c['currentValue'] as String?;
          if (cur != null && cur.isNotEmpty) {
            currentThoughtLevel = cur;
          }
          final opts = c['options'];
          if (opts is List) {
            for (final o in opts) {
              if (o is! Map<String, dynamic>) continue;
              final val =
                  (o['value'] as String?) ?? (o['id'] as String?) ?? '';
              if (val.isEmpty) continue;
              thoughtLevels.add(SelectOption(
                id: val,
                name: (o['name'] as String?) ?? val,
                description: (o['description'] as String?) ?? '',
              ));
            }
          }
        }
      }
    }

    // 4) 解析官方原生扩展字段 _meta.antigravity.tier.name
    String? tierName;
    final meta = res['_meta'];
    if (meta is Map<String, dynamic>) {
      final agy = meta['antigravity'];
      if (agy is Map<String, dynamic>) {
        final tier = agy['tier'];
        if (tier is Map<String, dynamic>) {
          final rawName = (tier['name'] as String?)?.trim();
          if (rawName != null && rawName.isNotEmpty) {
            tierName = rawName;
          }
        }
      }
    }

    return AcpSessionMetadata(
      sessionId: sid,
      models: models,
      currentModelId: currentModelId,
      modelConfigOptionId: modelConfigId,
      modes: modes,
      currentModeId: currentModeId,
      modeConfigOptionId: modeConfigId,
      tierName: tierName,
      thoughtLevels: thoughtLevels,
      currentThoughtLevel: currentThoughtLevel,
      thoughtConfigOptionId: thoughtConfigOptionId,
    );
  }

  static PermissionRequestItem parsePermissionRequest(
    Object rpcId,
    Map<String, dynamic> params,
  ) {
    final sessionId = (params['sessionId'] as String?) ?? '';
    final toolCall = params['toolCall'] as Map<String, dynamic>? ?? const {};
    final toolCallId = (toolCall['toolCallId'] as String?) ?? '';
    final title = (toolCall['title'] as String?) ?? '需要权限审批';
    final rawInput = toolCall['rawInput'];
    final detail = rawInput is String
        ? rawInput
        : (rawInput != null ? const JsonEncoder.withIndent('  ').convert(rawInput) : '');
    final opts = <PermissionOptionItem>[];
    final rawOpts = params['options'];
    if (rawOpts is List) {
      for (final o in rawOpts) {
        if (o is! Map<String, dynamic>) continue;
        final oid = (o['optionId'] as String?) ?? '';
        if (oid.isEmpty) continue;
        opts.add(PermissionOptionItem(
          optionId: oid,
          name: (o['name'] as String?) ?? oid,
          kind: (o['kind'] as String?) ?? '',
        ));
      }
    }
    if (opts.isEmpty) {
      opts.addAll(const [
        PermissionOptionItem(optionId: 'allow_once', name: '允许一次', kind: 'allow_once'),
        PermissionOptionItem(optionId: 'reject_once', name: '拒绝', kind: 'reject_once'),
      ]);
    }
    return PermissionRequestItem(
      rpcId: rpcId,
      sessionId: sessionId,
      title: title,
      detail: detail,
      options: opts,
      toolCallId: toolCallId,
    );
  }

  static UsageStatsReport parseUsageStats(
    Map<String, dynamic> res, {
    String fallbackRange = '7d',
    String? fallbackSessionId,
  }) =>
      UsageStatsReport.fromJson(res, fallbackRange: fallbackRange, fallbackSessionId: fallbackSessionId);
}

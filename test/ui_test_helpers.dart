import 'dart:async';
import 'dart:convert';

import 'package:agy_mobile/core/acp_models.dart';
import 'package:agy_mobile/core/app_controller.dart';
import 'package:agy_mobile/core/local_store.dart';
import 'package:agy_mobile/core/ws_transport.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class RetryFakeWebSocket implements AcpWebSocket {
  final StreamController<String> _incoming = StreamController<String>();
  final List<Map<String, dynamic>> sentPrompts = [];
  final List<Map<String, dynamic>> newSessionCalls = [];
  final List<String> closedSessionIds = [];

  @override
  Stream<String> get messages => _incoming.stream;

  @override
  int? closeCode;

  @override
  String? closeReason;

  void _reply(Object id, Map<String, dynamic> result) {
    if (!_incoming.isClosed) {
      _incoming.add(jsonEncode({'jsonrpc': '2.0', 'id': id, 'result': result}));
    }
  }

  @override
  void send(String text) {
    final msg = jsonDecode(text) as Map<String, dynamic>;
    final id = msg['id'];
    final method = msg['method'] as String?;
    final params = (msg['params'] as Map<String, dynamic>?) ?? const {};
    if (id == null) return;
    if (method == 'initialize') {
      _reply(id, {
        'protocolVersion': 1,
        'agentInfo': {'name': 'FakeACP', 'version': '1.0'},
        'agentCapabilities': {
          'loadSession': true,
          'promptCapabilities': {'image': true, 'embeddedContext': true},
          'sessionCapabilities': {
            'resume': {},
            'load': {},
            'list': {},
            'close': {},
            'additionalDirectories': {},
          },
        },
      });
    } else if (method == 'session/list') {
      _reply(id, {'sessions': const []});
    } else if (method == 'session/resume' || method == 'session/load') {
      _reply(id, {'sessionId': params['sessionId'] ?? 's1'});
    } else if (method == 'session/new') {
      newSessionCalls.add(params);
      _reply(id, {'sessionId': 's-new-${newSessionCalls.length}'});
    } else if (method == 'session/close') {
      final sid = params['sessionId']?.toString() ?? '';
      if (sid.isNotEmpty) closedSessionIds.add(sid);
      _reply(id, const {});
    } else if (method == 'session/prompt') {
      sentPrompts.add(params);
      _reply(id, {'stopReason': 'end_turn'});
    } else if (method == 'bridge/list_dirs') {
      _reply(id, {
        'path': '/root/workspace',
        'parent': '/root',
        'exists': true,
        'dirs': [
          {'name': 'agy-mobile', 'path': '/root/workspace/agy-mobile'},
          {'name': 'demo-service', 'path': '/root/workspace/demo-service'},
        ],
      });
    } else if (method == 'bridge/git_status') {
      _reply(id, {
        'cwd': params['cwd'] ?? '/root/workspace/agy-mobile',
        'isRepo': true,
        'branch': 'main',
        'dirtyCount': 1,
        'files': [
          {
            'path': 'lib/main.dart',
            'status': 'M',
            'staged': false,
            'untracked': false,
            'oldText': 'void main() {}\n',
            'newText': 'void main() => runApp();\n',
          },
        ],
      });
    } else if (method == 'bridge/list_files') {
      _reply(id, {
        'cwd': params['cwd'] ?? '/root/workspace/agy-mobile',
        'files': [
          'lib/main.dart',
          'lib/ui/chat_screen.dart',
          'pubspec.yaml',
        ],
      });
    } else if (method == 'bridge/read_file') {
      _reply(id, {
        'path': params['path'] ?? 'lib/main.dart',
        'size': 25,
        'truncated': false,
        'content': 'void main() => runApp();\n',
      });
    } else {
      _reply(id, const {});
    }
  }

  @override
  void ping() {}

  @override
  Future<void> close() async {
    await _incoming.close();
  }
}

Future<void> setTestViewport(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

List<SlashCommandOption> build31Commands() {
  const names = [
    'plan',
    'compact',
    'clear',
    'grill-me',
    'review',
    'simplify',
    'debug',
    'test',
    'tdd',
    'spike',
    'audit',
    'ops-lifecycle',
    'delivery-gate',
    'github',
    'swarm',
    'goal',
    'schedule',
    'learn',
    'ponytail',
    'grounded-citations',
    'codebase-inspection',
    'systematic-debugging',
    'requesting-code-review',
    'simplify-code',
    'test-driven-development',
    'blocked-page-recovery',
    'installing-cli-tools',
    'git-backed-knowledge-base',
    'subscription-ops',
    'python-debugpy',
    'node-inspect-debugger',
  ];
  return [
    for (var i = 0; i < names.length; i++)
      SlashCommandOption(
        name: names[i],
        description: '内置技能与斜杠命令 #${i + 1}：${names[i]}',
      ),
  ];
}

AppController buildRichController({
  bool withPermission = false,
  String themeMode = 'light',
  double textScale = 1.0,
  bool groupByProject = true,
  int activeContextTokens = 0,
  List<BookmarkedMessage> bookmarks = const [],
  BridgeNotifyConfig bridgeNotifyConfig = const BridgeNotifyConfig(),
}) {
  final ctrl = AppController(store: MemoryLocalStore());
  ctrl.seedForTest(
    config: const ServerConfig(
      name: '主控服务器',
      scheme: 'ws',
      host: '100.64.0.1:8795',
      defaultCwd: '/root',
    ),
    activeServerId: 'default',
    serverProfiles: const [
      ServerProfile(
        id: 'default',
        config: ServerConfig(
          name: '主控服务器',
          scheme: 'ws',
          host: '100.64.0.1:8795',
          defaultCwd: '/root',
        ),
      ),
      ServerProfile(
        id: 'backup',
        config: ServerConfig(
          name: '备用开发机',
          scheme: 'wss',
          host: '100.64.0.2:8795',
          defaultCwd: '/root/workspace',
        ),
      ),
    ],
    phase: ConnectionPhase.connected,
    tierName: 'Google AI Ultra',
    thoughtLevels: const [
      SelectOption(id: 'low', name: '低', description: '快速响应'),
      SelectOption(id: 'medium', name: '中', description: '均衡推理'),
      SelectOption(id: 'high', name: '高', description: '深度思考'),
      SelectOption(id: 'xhigh', name: '极高', description: '复杂攻坚'),
    ],
    currentThoughtLevel: 'high',
    pinnedSessionIds: const {'s1'},
    activeContextTokens: activeContextTokens,
    activeContextLimit: 1000000,
    bookmarks: bookmarks,
    bridgeNotifyConfig: bridgeNotifyConfig,
    preferences: AppPreferences(
      themeMode: themeMode,
      textScale: textScale,
      groupByProject: groupByProject,
    ),
    sessions: [
      SessionSummary(
        sessionId: 's1',
        title: 'Agy 手机端 v0.5.0 稳定性升级',
        cwd: '/root/workspace/agy-mobile',
        updatedAt: DateTime(2026, 11, 29, 14, 20),
        runStatus: SessionRunStatus.running,
      ),
      SessionSummary(
        sessionId: 's4',
        title: '断网续流与防并发重连验证',
        cwd: '/root/workspace/agy-mobile',
        updatedAt: DateTime(2026, 11, 29, 11, 5),
        runStatus: SessionRunStatus.completed,
      ),
      SessionSummary(
        sessionId: 's2',
        title: '机队巡检与 Tailnet 安全核查',
        cwd: '/root/workspace/docs-hub',
        updatedAt: DateTime(2026, 11, 28, 22, 10),
        runStatus: SessionRunStatus.completed,
      ),
      SessionSummary(
        sessionId: 's3',
        title: 'Demo 服务交付质检回归',
        cwd: '/root/workspace/demo-service',
        updatedAt: DateTime(2026, 11, 27, 18, 0),
        runStatus: SessionRunStatus.interrupted,
      ),
    ],
    activeSessionId: 's1',
    models: const [
      SelectOption(id: 'gemini-4-neon', name: 'Gemini 4 Neon'),
      SelectOption(id: 'gemini-4-hydrogen', name: 'Gemini 4 Hydrogen'),
      SelectOption(id: 'gemini-3.8-flash', name: 'Gemini 3.8 Flash'),
    ],
    currentModelId: 'gemini-4-neon',
    modes: const [
      SelectOption(id: 'default', name: '默认审批'),
      SelectOption(id: 'accept-edits', name: '自动改文件'),
      SelectOption(id: 'auto', name: '自动执行'),
      SelectOption(id: 'plan', name: '规划模式'),
    ],
    currentModeId: 'default',
    messagesBySession: {
      's1': [
        ChatMessage(
          id: 'm1',
          role: ChatRole.user,
          text: '帮我看一下本机 ACP 桥接是否仅监听内网，并且验证切后台不刷新。',
          createdAt: DateTime(2026, 11, 29, 13, 25),
        ),
        ChatMessage(
          id: 'm2',
          role: ChatRole.assistant,
          thinking: '先核查监听端口与服务状态，再确认客户端回前台走 session/resume 不清空本地缓存。',
          toolCalls: const [
            ToolCallItem(
              toolCallId: 't1',
              title: '检查端口监听 ss -tlnp | grep 8795',
              status: 'completed',
              detail: 'LISTEN 0 511 100.64.0.1:8795',
            ),
            ToolCallItem(
              toolCallId: 't2',
              title: '更新桥接与双缓冲同步配置',
              status: 'completed',
              detail: 'SECRET_ENV_LEAK_COUNT=0',
              fileDiffs: [
                FileDiffItem(
                  path: 'lib/core/session_sync_mixin.dart',
                  oldText:
                      'final cache = _messagesBySession[sid];\nclearSession(sid);',
                  newText:
                      'final staging = _stagingMessages[sid];\n_messagesBySession[sid] = staging;',
                ),
                FileDiffItem(
                  path: 'server.mjs',
                  oldText: 'const port = 8080;',
                  newText:
                      'const port = 8795;\nconst bindHost = "100.64.0.1";',
                ),
              ],
            ),
          ],
          text: '已完成核查，结果如下：\n\n'
              '- **监听范围**：仅绑定内网网卡 `8795` 端口，公网 0 暴露。\n'
              '- **零刷新重连**：切后台回来优先执行 `session/resume`，本地历史秒开不闪烁。\n\n'
              '```bash\nflutter test --update-goldens\n```',
          createdAt: DateTime(2026, 11, 29, 13, 26),
        ),
      ],
    },
    permissions: withPermission
        ? const [
            PermissionRequestItem(
              rpcId: 42,
              sessionId: 's1',
              title: '执行终端命令',
              detail: 'git status && flutter analyze',
              options: [
                PermissionOptionItem(
                  optionId: 'allow_once',
                  name: 'Allow once',
                  kind: 'allow_once',
                ),
                PermissionOptionItem(
                  optionId: 'allow_always',
                  name: 'Allow always',
                  kind: 'allow_always',
                ),
                PermissionOptionItem(
                  optionId: 'reject_once',
                  name: 'Reject',
                  kind: 'reject_once',
                ),
              ],
            ),
          ]
        : const [],
    logs: [
      DiagLogEntry(
        time: DateTime(2026, 11, 29, 13, 20, 1),
        level: 'INFO',
        message: '正在连接 ws://100.64.0.1:8795 (clientId=agy-ios-demo)',
      ),
      DiagLogEntry(
        time: DateTime(2026, 11, 29, 13, 20, 2),
        level: 'INFO',
        message: '初始化成功: Antigravity ACP Server 1.5.20',
      ),
      DiagLogEntry(
        time: DateTime(2026, 11, 29, 13, 20, 3),
        level: 'INFO',
        message: '已静默附着会话 s1（0 清屏）',
      ),
    ],
  );
  ctrl.slashCommands = build31Commands();
  return ctrl;
}

import 'dart:async';
import 'dart:convert';

import 'package:agy_mobile/core/acp_client.dart';
import 'package:agy_mobile/core/acp_models.dart';
import 'package:agy_mobile/core/acp_parsers.dart';
import 'package:agy_mobile/core/app_controller.dart';
import 'package:agy_mobile/core/local_store.dart';
import 'package:agy_mobile/core/native_bridge.dart';
import 'package:agy_mobile/core/ws_transport.dart';
import 'package:agy_mobile/ui/widgets/composer_bar.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeLocalNotifier implements LocalNotifier {
  int initCalls = 0;
  final List<({int id, String title, String body})> shown = [];

  @override
  String? get initialPayload => null;

  @override
  Future<void> init() async {
    initCalls++;
  }

  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    shown.add((id: id, title: title, body: body));
  }

  @override
  void setOnNotificationTap(void Function(String payload)? handler) {}
}

class _FakeWebSocket implements AcpWebSocket {
  final StreamController<String> _incoming = StreamController<String>();
  final List<Map<String, dynamic>> sent = [];
  final void Function(Map<String, dynamic> msg, _FakeWebSocket ws)? onSend;
  bool closed = false;

  @override
  int? closeCode;

  @override
  String? closeReason;

  _FakeWebSocket({this.onSend});

  @override
  Stream<String> get messages => _incoming.stream;

  void emit(Map<String, dynamic> msg) {
    if (!_incoming.isClosed) {
      _incoming.add(jsonEncode(msg));
    }
  }

  @override
  void send(String text) {
    final decoded = jsonDecode(text) as Map<String, dynamic>;
    sent.add(decoded);
    onSend?.call(decoded, this);
  }

  @override
  void ping() {}

  @override
  Future<void> close() async {
    closed = true;
    await _incoming.close();
  }
}

void main() {
  group('ACP 1.5.x 协议解析', () {
    test('解析 initialize、session/list 与 session/resume 脱敏真实样本', () {
      final init = AcpClient.parseInitializeResult({
        'protocolVersion': 1,
        'agentInfo': {'name': 'Antigravity ACP Server', 'version': '1.5.20'},
        'agentCapabilities': {
          'loadSession': true,
          'promptCapabilities': {'image': true, 'audio': false},
          'sessionCapabilities': {'resume': {}, 'load': {}, 'list': {}},
        },
      });
      expect(init.agentName, 'Antigravity ACP Server');
      expect(init.canResumeSession, isTrue);
      expect(init.canLoadSession, isTrue);
      expect(init.supportsImage, isTrue);

      final list = AcpClient.parseSessionList({
        'sessions': [
          {
            'sessionId': 'sess-1',
            'title': '测试会话一',
            'cwd': '/root/workspace/demo',
          },
        ],
      });
      expect(list.length, 1);
      expect(list.first.title, '测试会话一');

      final meta = AcpClient.parseSessionMetadata({
        'sessionId': 'sess-1',
        'models': {
          'currentModelId': 'gemini-4-neon-high',
          'availableModels': [
            {'modelId': 'gemini-4-neon-high', 'name': 'Gemini 4 Neon (High)'},
          ],
        },
        'modes': {
          'currentModeId': 'default',
          'availableModes': [
            {'id': 'default', 'name': 'Default'},
            {'id': 'plan', 'name': 'Plan'},
          ],
        },
        'configOptions': [
          {
            'id': 'model',
            'category': 'model',
            'currentValue': 'gemini-4-neon',
            'options': [
              {'value': 'gemini-4-neon', 'name': 'Gemini 4 Neon'},
              {'value': 'gemini-4-hydrogen', 'name': 'Gemini 4 Hydrogen'},
            ],
          },
          {
            'id': 'thought_level',
            'category': 'thought_level',
            'currentValue': 'high',
            'options': [
              {'value': 'low', 'name': 'Low'},
              {'value': 'medium', 'name': 'Medium'},
              {'value': 'high', 'name': 'High'},
              {'value': 'xhigh', 'name': 'XHigh'},
              {'value': 'max', 'name': 'Max'},
            ],
          },
        ],
        '_meta': {
          'antigravity': {
            'tier': {'id': 'ultra', 'name': 'Google AI Ultra'},
          },
        },
      });
      expect(meta.modelConfigOptionId, 'model');
      expect(meta.currentModelId, 'gemini-4-neon');
      expect(meta.models.length, 2);
      expect(meta.modes.length, 2);
      expect(meta.tierName, 'Google AI Ultra');
      expect(meta.thoughtConfigOptionId, 'thought_level');
      expect(meta.currentThoughtLevel, 'high');
      expect(meta.thoughtLevels.length, 5);
    });

    test('switchThoughtLevel 发送标准 session/set_config_option 请求', () async {
      final sentMethods = <Map<String, dynamic>>[];
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        lastSessionId: 'sess-1',
        sessions: [
          SessionSummary(
            sessionId: 'sess-1',
            title: '思考深度',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
      );
      final ctrl = AppController(
        store: store,
        connector: (uri, {required headers}) async {
          return _FakeWebSocket(
            onSend: (msg, ws) {
              sentMethods.add(msg);
              final method = msg['method'] as String?;
              final id = msg['id'];
              if (method == 'initialize') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'protocolVersion': 1,
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {},
                  },
                });
              } else if (method == 'session/list') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {'sessionId': 'sess-1', 'title': '思考深度', 'cwd': '/root'},
                    ],
                  },
                });
              } else if (method == 'session/load') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessionId': 'sess-1',
                    '_meta': {
                      'antigravity': {
                        'tier': {'name': 'Google AI Ultra'},
                      },
                    },
                    'configOptions': [
                      {
                        'id': 'thought_level',
                        'category': 'thought_level',
                        'currentValue': 'medium',
                        'options': [
                          {'value': 'low', 'name': 'Low'},
                          {'value': 'medium', 'name': 'Medium'},
                          {'value': 'max', 'name': 'Max'},
                        ],
                      },
                    ],
                  },
                });
              } else if (method == 'session/set_config_option') {
                ws.emit({'jsonrpc': '2.0', 'id': id, 'result': {}});
              }
            },
          );
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(ctrl.tierName, 'Google AI Ultra');
      expect(ctrl.currentThoughtLevel, 'medium');
      expect(ctrl.currentThoughtLabel, '中');

      await ctrl.switchThoughtLevel('max');
      expect(ctrl.currentThoughtLevel, 'max');
      expect(ctrl.currentThoughtLabel, '最高');
      expect(
        sentMethods.last['method'],
        'session/set_config_option',
      );
      expect(sentMethods.last['params'], {
        'sessionId': 'sess-1',
        'configId': 'thought_level',
        'value': 'max',
      });
      ctrl.dispose();
    });
  });

  group('AppController 零刷新重连与防竞态', () {
    test('回前台优先走 session/resume 且绝不清空本地缓存消息', () async {
      late _FakeWebSocket fakeWs;
      final methodsCalled = <String>[];

      final store = MemoryLocalStore(
        config: const ServerConfig(
          name: '测试机',
          scheme: 'ws',
          host: '127.0.0.1:9999',
        ),
        token: 'dummy-token',
        lastSessionId: 'sess-1',
        sessions: [
          SessionSummary(
            sessionId: 'sess-1',
            title: '历史会话',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
        messages: {
          'sess-1': [
            ChatMessage(
              id: 'm1',
              role: ChatRole.user,
              text: '之前发过的问题',
              createdAt: DateTime(2026, 11, 29),
            ),
            ChatMessage(
              id: 'm2',
              role: ChatRole.assistant,
              text: '之前收到的回答',
              createdAt: DateTime(2026, 11, 29),
            ),
          ],
        },
      );

      final ctrl = AppController(
        store: store,
        connector: (uri, {required headers}) async {
          fakeWs = _FakeWebSocket(
            onSend: (msg, ws) {
              final method = msg['method'] as String?;
              if (method != null) methodsCalled.add(method);
              final id = msg['id'];
              if (method == 'initialize') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'protocolVersion': 1,
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {
                      'loadSession': true,
                      'sessionCapabilities': {'resume': {}, 'list': {}},
                    },
                  },
                });
              } else if (method == 'session/list') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {'sessionId': 'sess-1', 'title': '历史会话', 'cwd': '/root'},
                    ],
                  },
                });
              } else if (method == 'session/resume') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessionId': 'sess-1',
                    'modes': {
                      'currentModeId': 'default',
                      'availableModes': [
                        {'id': 'default', 'name': 'Default'},
                      ],
                    },
                  },
                });
              }
            },
          );
          return fakeWs;
        },
      );

      await ctrl.bootstrap();
      // 等待 bootstrap 内 unawaited(connectAndSync()) 完成
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(ctrl.isConnected, isTrue);
      expect(methodsCalled, contains('session/resume'));
      expect(methodsCalled, isNot(contains('session/load')));
      // 本地缓存 2 条消息原样保留，绝未被清空
      expect(ctrl.activeMessages.length, 2);
      expect(ctrl.activeMessages.first.text, '之前发过的问题');

      ctrl.dispose();
    });

    test('收到权限审批后可正确回传 selected optionId', () async {
      late _FakeWebSocket fakeWs;
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
      );
      final ctrl = AppController(
        store: store,
        connector: (uri, {required headers}) async {
          fakeWs = _FakeWebSocket(
            onSend: (msg, ws) {
              if (msg['method'] == 'initialize') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': msg['id'],
                  'result': {
                    'protocolVersion': 1,
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {},
                  },
                });
              } else if (msg['method'] == 'session/list') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': msg['id'],
                  'result': {'sessions': []},
                });
              }
            },
          );
          return fakeWs;
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      fakeWs.emit({
        'jsonrpc': '2.0',
        'id': 77,
        'method': 'session/request_permission',
        'params': {
          'sessionId': 'sess-1',
          'toolCall': {
            'title': '执行命令 git status',
            'rawInput': {'cmd': 'git status'},
          },
          'options': [
            {'optionId': 'allow_once', 'name': 'Allow once', 'kind': 'allow_once'},
            {'optionId': 'reject_once', 'name': 'Reject', 'kind': 'reject_once'},
          ],
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ctrl.currentPermission, isNotNull);
      ctrl.answerPermission(ctrl.currentPermission!, optionId: 'allow_once');
      expect(ctrl.currentPermission, isNull);
      expect(
        fakeWs.sent.last,
        equals({
          'jsonrpc': '2.0',
          'id': 77,
          'result': {
            'outcome': {'outcome': 'selected', 'optionId': 'allow_once'},
          },
        }),
      );
      ctrl.dispose();
    });

    test('并发调用 connectAndSync 只会发送一次 initialize', () async {
      var initCount = 0;
      var connectCount = 0;
      final store = MemoryLocalStore();
      final ctrl = AppController(
        store: store,
        connector: (uri, {required headers}) async {
          connectCount++;
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return _FakeWebSocket(
            onSend: (msg, ws) {
              final method = msg['method'] as String?;
              if (method == 'initialize') {
                initCount++;
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': msg['id'],
                  'result': {
                    'protocolVersion': 1,
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {},
                  },
                });
              } else if (method == 'session/list') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': msg['id'],
                  'result': {'sessions': []},
                });
              }
            },
          );
        },
      );
      ctrl.seedForTest(
        config: const ServerConfig(host: '127.0.0.1:9999'),
      );

      await Future.wait([
        ctrl.connectAndSync(),
        ctrl.connectAndSync(),
        ctrl.connectAndSync(),
      ]);

      expect(connectCount, 1);
      expect(initCount, 1);
      expect(ctrl.isConnected, isTrue);
      ctrl.dispose();
    });

    test('回前台时先做 2.5s 探活，超时失败则立即静默重连并 session/resume', () async {
      var connSeq = 0;
      var resumedOnSecondConn = false;
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        lastSessionId: 'sess-1',
        sessions: [
          SessionSummary(
            sessionId: 'sess-1',
            title: '探活会话',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
        messages: {
          'sess-1': [
            ChatMessage(
              id: 'm1',
              role: ChatRole.user,
              text: 'hi',
              createdAt: DateTime(2026, 11, 29),
            ),
          ],
        },
      );

      final ctrl = AppController(
        store: store,
        connector: (uri, {required headers}) async {
          connSeq++;
          final cur = connSeq;
          var listCalls = 0;
          return _FakeWebSocket(
            onSend: (msg, ws) {
              final method = msg['method'] as String?;
              final id = msg['id'];
              if (method == 'initialize') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'protocolVersion': 1,
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {
                      'sessionCapabilities': {'resume': {}, 'list': {}},
                    },
                  },
                });
              } else if (method == 'session/list') {
                listCalls++;
                // 首次连接正常回包，第二次（回前台探活）故意不回包触发 2.5s 超时
                if (cur == 1 && listCalls > 1) return;
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {'sessionId': 'sess-1', 'title': '探活会话', 'cwd': '/root'},
                    ],
                  },
                });
              } else if (method == 'session/resume') {
                if (cur == 2) resumedOnSecondConn = true;
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': 'sess-1'},
                });
              }
            },
          );
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(ctrl.isConnected, isTrue);

      await ctrl.handleLifecycleChanged(false);
      await ctrl.handleLifecycleChanged(true);

      expect(connSeq, 2);
      expect(resumedOnSecondConn, isTrue);
      expect(ctrl.isConnected, isTrue);
      ctrl.dispose();
    });

    test('置顶排序、groupedSessions 项目分组与偏好设置持久化', () async {
      final store = MemoryLocalStore(
        pinnedSessionIds: {'s-old-pin'},
        preferences: const AppPreferences(themeMode: 'dark', textScale: 1.15),
      );
      final ctrl = AppController(store: store);
      await ctrl.bootstrap();

      expect(ctrl.preferences.themeMode, 'dark');
      expect(ctrl.preferences.textScale, 1.15);
      expect(ctrl.isPinned('s-old-pin'), isTrue);

      ctrl.seedForTest(
        sessions: [
          SessionSummary(
            sessionId: 's-new',
            title: '新会话',
            cwd: '/root/workspace/agy-mobile/',
            updatedAt: DateTime(2026, 11, 29, 12, 0),
          ),
          SessionSummary(
            sessionId: 's-old-pin',
            title: '置顶旧会话',
            cwd: '/root/workspace/agy-mobile',
            updatedAt: DateTime(2026, 11, 28, 8, 0),
          ),
          SessionSummary(
            sessionId: 's-root',
            title: '主目录会话',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 29, 10, 0),
          ),
        ],
        tierName: 'Google AI Ultra',
        thoughtLevels: const [
          SelectOption(id: 'low', name: 'Low'),
          SelectOption(id: 'xhigh', name: 'XHigh'),
        ],
        currentThoughtLevel: 'xhigh',
      );

      expect(ctrl.tierName, 'Google AI Ultra');
      expect(ctrl.currentThoughtLabel, '极高');

      final groups = ctrl.groupedSessions;
      expect(groups.length, 2);
      expect(groups[0].projectName, 'agy-mobile');
      expect(groups[0].cwd, '/root/workspace/agy-mobile');
      expect(
        groups[0].sessions.map((s) => s.sessionId).toList(),
        ['s-old-pin', 's-new'],
      );
      expect(groups[1].projectName, '主目录 (/root)');

      await ctrl.togglePinSession('s-new');
      expect(ctrl.isPinned('s-new'), isTrue);
      expect((await store.loadPinnedSessionIds()), {'s-old-pin', 's-new'});

      await ctrl.togglePinSession('s-old-pin');
      expect(
        ctrl.groupedSessions[0].sessions.map((s) => s.sessionId).toList(),
        ['s-new', 's-old-pin'],
      );

      await ctrl.updatePreferences(
        ctrl.preferences.copyWith(groupByProject: false),
      );
      expect(ctrl.preferences.groupByProject, isFalse);
      expect((await store.loadPreferences()).groupByProject, isFalse);
      ctrl.dispose();
    });

    test('回复中途断线不插入发送失败消息并自动用同 clientId 重连续接', () async {
      var connectionSeq = 0;
      final seenClientIds = <String>[];
      final resumeCalled = <String>[];

      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        clientId: 'fixed-client-id-1',
        lastSessionId: 'sess-1',
        sessions: [
          SessionSummary(
            sessionId: 'sess-1',
            title: '续流测试',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
        messages: {
          'sess-1': [
            ChatMessage(
              id: 'm0',
              role: ChatRole.user,
              text: '历史问题',
              createdAt: DateTime(2026, 11, 29),
            ),
          ],
        },
      );

      final ctrl = AppController(
        store: store,
        connector: (uri, {required headers}) async {
          connectionSeq++;
          seenClientIds.add(headers['X-Client-Id'] ?? '');
          final currentConn = connectionSeq;

          late _FakeWebSocket ws;
          ws = _FakeWebSocket(
            onSend: (msg, sock) {
              final method = msg['method'] as String?;
              final id = msg['id'];
              if (method == 'initialize') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'protocolVersion': 1,
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {
                      'sessionCapabilities': {'resume': {}, 'list': {}},
                    },
                  },
                });
              } else if (method == 'session/list') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {'sessionId': 'sess-1', 'title': '续流测试', 'cwd': '/root'},
                    ],
                  },
                });
              } else if (method == 'session/resume') {
                resumeCalled.add('conn-$currentConn');
                if (currentConn == 2) {
                  // 模拟桥接重连后回放缓冲的后续流式片段
                  sock.emit({
                    'jsonrpc': '2.0',
                    'method': 'session/update',
                    'params': {
                      'sessionId': 'sess-1',
                      'update': {
                        'sessionUpdate': 'agent_message_chunk',
                        'content': {'type': 'text', 'text': '后半段'},
                      },
                    },
                  });
                }
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': 'sess-1'},
                });
              } else if (method == 'session/prompt') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'method': 'session/update',
                  'params': {
                    'sessionId': 'sess-1',
                    'update': {
                      'sessionUpdate': 'agent_message_chunk',
                      'content': {'type': 'text', 'text': '前半段'},
                    },
                  },
                });
                // 回复中途模拟传输断开
                Future<void>.delayed(
                  const Duration(milliseconds: 15),
                  () => ws.close(),
                );
              }
            },
          );
          return ws;
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(ctrl.isConnected, isTrue);

      await ctrl.sendMessage('继续分析');

      expect(ctrl.isConnected, isTrue);
      expect(ctrl.isSending, isFalse);
      expect(seenClientIds, ['fixed-client-id-1', 'fixed-client-id-1']);
      expect(resumeCalled, contains('conn-2'));
      expect(
        ctrl.activeMessages.where((m) => m.role == ChatRole.system),
        isEmpty,
      );
      expect(ctrl.activeMessages.last.role, ChatRole.assistant);
      expect(ctrl.activeMessages.last.text, '前半段后半段');
      expect(
        ctrl.logs.any((l) => l.message.contains('回复中途网络抖动，已自动重连续接')),
        isTrue,
      );
      ctrl.dispose();
    });

    test('发送瞬间断线未收到回复时自动重连并静默重发一次 prompt', () async {
      var promptAttempts = 0;
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        clientId: 'fixed-client-id-2',
        lastSessionId: 'sess-1',
        sessions: [
          SessionSummary(
            sessionId: 'sess-1',
            title: '重发测试',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
      );

      final ctrl = AppController(
        store: store,
        connector: (uri, {required headers}) async {
          late _FakeWebSocket ws;
          ws = _FakeWebSocket(
            onSend: (msg, sock) {
              final method = msg['method'] as String?;
              final id = msg['id'];
              if (method == 'initialize') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'protocolVersion': 1,
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {
                      'sessionCapabilities': {'resume': {}, 'list': {}},
                    },
                  },
                });
              } else if (method == 'session/list') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {'sessionId': 'sess-1', 'title': '重发测试', 'cwd': '/root'},
                    ],
                  },
                });
              } else if (method == 'session/resume' ||
                  method == 'session/load') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': 'sess-1'},
                });
              } else if (method == 'session/prompt') {
                promptAttempts++;
                if (promptAttempts == 1) {
                  Future<void>.microtask(() => ws.close());
                } else {
                  sock.emit({
                    'jsonrpc': '2.0',
                    'method': 'session/update',
                    'params': {
                      'sessionId': 'sess-1',
                      'update': {
                        'sessionUpdate': 'agent_message_chunk',
                        'content': {'type': 'text', 'text': '重发成功'},
                      },
                    },
                  });
                  sock.emit({
                    'jsonrpc': '2.0',
                    'id': id,
                    'result': {'stopReason': 'end_turn'},
                  });
                }
              }
            },
          );
          return ws;
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 40));

      await ctrl.sendMessage('你好');

      expect(promptAttempts, 2);
      expect(
        ctrl.activeMessages.where((m) => m.role == ChatRole.system),
        isEmpty,
      );
      expect(ctrl.activeMessages.last.text, '重发成功');
      ctrl.dispose();
    });
  });

  group('v0.3.0 核心升级验证', () {
    test('双缓冲 reloadSessionHistory 失败保留原消息，成功原子替换且附带 _bridgeRefresh', () async {
      var failLoad = true;
      late Completer<void> allowSecondLoadFinish;
      final recordedParams = <Map<String, dynamic>>[];

      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        lastSessionId: 'sess-1',
        sessions: [
          SessionSummary(
            sessionId: 'sess-1',
            title: '双缓冲会话',
            cwd: '/root',
            updatedAt: DateTime.utc(2026, 11, 29, 9, 0),
          ),
        ],
        messages: {
          'sess-1': [
            ChatMessage(
              id: 'cached-1',
              role: ChatRole.user,
              text: '旧缓存问题',
              createdAt: DateTime(2026, 11, 29, 9, 0),
            ),
            ChatMessage(
              id: 'cached-2',
              role: ChatRole.assistant,
              text: '旧缓存回答',
              createdAt: DateTime(2026, 11, 29, 9, 0),
            ),
          ],
        },
      );

      final ctrl = AppController(
        store: store,
        connector: (uri, {required headers}) async {
          return _FakeWebSocket(
            onSend: (msg, ws) async {
              final method = msg['method'] as String?;
              final id = msg['id'];
              if (method == 'initialize') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'protocolVersion': 1,
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {
                      'loadSession': true,
                      'sessionCapabilities': {'resume': {}, 'load': {}, 'list': {}},
                    },
                  },
                });
              } else if (method == 'session/list') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {
                        'sessionId': 'sess-1',
                        'title': '双缓冲会话',
                        'cwd': '/root',
                        'updatedAt': '2026-11-29T09:00:00.000Z',
                      },
                    ],
                  },
                });
              } else if (method == 'session/resume') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': 'sess-1'},
                });
              } else if (method == 'session/load') {
                final params =
                    (msg['params'] as Map<String, dynamic>?) ?? const {};
                recordedParams.add(params);
                if (failLoad) {
                  // 先吐出半截流式回放再报错，验证 staging 隔离不污染现有界面
                  ws.emit({
                    'jsonrpc': '2.0',
                    'method': 'session/update',
                    'params': {
                      'sessionId': 'sess-1',
                      'update': {
                        'sessionUpdate': 'agent_message_chunk',
                        'content': {'type': 'text', 'text': '半截失败脏数据'},
                      },
                    },
                  });
                  ws.emit({
                    'jsonrpc': '2.0',
                    'id': id,
                    'error': {'code': -32000, 'message': '回放中断'},
                  });
                } else {
                  ws.emit({
                    'jsonrpc': '2.0',
                    'method': 'session/update',
                    'params': {
                      'sessionId': 'sess-1',
                      'update': {
                        'sessionUpdate': 'user_message_chunk',
                        'content': {'type': 'text', 'text': '最新电脑端提问'},
                      },
                    },
                  });
                  ws.emit({
                    'jsonrpc': '2.0',
                    'method': 'session/update',
                    'params': {
                      'sessionId': 'sess-1',
                      'update': {
                        'sessionUpdate': 'agent_message_chunk',
                        'content': {'type': 'text', 'text': '最新电脑端回复'},
                      },
                    },
                  });
                  await allowSecondLoadFinish.future;
                  ws.emit({
                    'jsonrpc': '2.0',
                    'id': id,
                    'result': {'sessionId': 'sess-1'},
                  });
                }
              }
            },
          );
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 40));

      // 1) 失败时原本地消息毫发无损
      await ctrl.reloadSessionHistory(null, true);
      expect(recordedParams.last['_bridgeRefresh'], isTrue);
      expect(ctrl.activeMessages.map((m) => m.text).toList(), ['旧缓存问题', '旧缓存回答']);
      expect(ctrl.isLoadingHistory, isFalse);

      // 2) 成功回放期间界面仍显示旧消息（0 白屏），完成后原子替换并持久化
      failLoad = false;
      allowSecondLoadFinish = Completer<void>();
      final reloadFuture = ctrl.reloadSessionHistory(null, true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ctrl.isLoadingHistory, isTrue);
      expect(ctrl.activeMessages.map((m) => m.text).toList(), ['旧缓存问题', '旧缓存回答']);

      allowSecondLoadFinish.complete();
      await reloadFuture;
      expect(ctrl.isLoadingHistory, isFalse);
      expect(ctrl.activeMessages.map((m) => m.text).toList(), ['最新电脑端提问', '最新电脑端回复']);
      expect(ctrl.activeMessages.every((m) => !m.isStreaming), isTrue);
      expect(
        (await store.loadMessages('sess-1')).map((m) => m.text).toList(),
        ['最新电脑端提问', '最新电脑端回复'],
      );
      ctrl.dispose();
    });

    test('跨端 updatedAt 变新在 refreshSessions 与 selectSession 时自动后台双缓冲拉新', () async {
      var remoteTime = '2026-11-29T09:00:00.000Z';
      final loadParamsBySid = <String, List<Map<String, dynamic>>>{};

      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        lastSessionId: 'sess-1',
        syncedUpdatedAt: {
          'sess-1': DateTime.parse('2026-11-29T09:00:00.000Z').millisecondsSinceEpoch,
          'sess-2': DateTime.parse('2026-11-29T09:00:00.000Z').millisecondsSinceEpoch,
        },
        sessions: [
          SessionSummary(
            sessionId: 'sess-1',
            title: '会话1',
            cwd: '/root',
            updatedAt: DateTime.parse('2026-11-29T09:00:00.000Z'),
          ),
          SessionSummary(
            sessionId: 'sess-2',
            title: '会话2',
            cwd: '/root',
            updatedAt: DateTime.parse('2026-11-29T09:00:00.000Z'),
          ),
        ],
        messages: {
          'sess-1': [
            ChatMessage(
              id: 's1-m1',
              role: ChatRole.user,
              text: 's1 旧消息',
              createdAt: DateTime(2026, 11, 29, 9, 0),
            ),
          ],
          'sess-2': [
            ChatMessage(
              id: 's2-m1',
              role: ChatRole.user,
              text: 's2 旧消息',
              createdAt: DateTime(2026, 11, 29, 9, 0),
            ),
          ],
        },
      );

      final ctrl = AppController(
        store: store,
        connector: (uri, {required headers}) async {
          return _FakeWebSocket(
            onSend: (msg, ws) {
              final method = msg['method'] as String?;
              final id = msg['id'];
              if (method == 'initialize') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'protocolVersion': 1,
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {
                      'loadSession': true,
                      'sessionCapabilities': {'resume': {}, 'load': {}, 'list': {}},
                    },
                  },
                });
              } else if (method == 'session/list') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {
                        'sessionId': 'sess-1',
                        'title': '会话1',
                        'cwd': '/root',
                        'updatedAt': remoteTime,
                      },
                      {
                        'sessionId': 'sess-2',
                        'title': '会话2',
                        'cwd': '/root',
                        'updatedAt': remoteTime,
                      },
                    ],
                  },
                });
              } else if (method == 'session/resume') {
                final sid = (msg['params'] as Map<String, dynamic>)['sessionId'];
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': sid},
                });
              } else if (method == 'session/load') {
                final params = msg['params'] as Map<String, dynamic>;
                final sid = params['sessionId'] as String;
                loadParamsBySid.putIfAbsent(sid, () => []).add(params);
                ws.emit({
                  'jsonrpc': '2.0',
                  'method': 'session/update',
                  'params': {
                    'sessionId': sid,
                    'update': {
                      'sessionUpdate': 'agent_message_chunk',
                      'content': {'type': 'text', 'text': '$sid 电脑端最新消息'},
                    },
                  },
                });
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': sid},
                });
              }
            },
          );
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(loadParamsBySid, isEmpty);

      // 模拟电脑端新写了消息，服务端 updatedAt 推进
      remoteTime = '2026-11-29T09:05:00.000Z';
      await ctrl.refreshSessions();
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(loadParamsBySid['sess-1']?.length, 1);
      expect(loadParamsBySid['sess-1']?.first['_bridgeRefresh'], isTrue);
      expect(ctrl.activeMessages.single.text, 'sess-1 电脑端最新消息');
      expect(
        (await store.loadSyncedUpdatedAt())['sess-1'],
        DateTime.parse('2026-11-29T09:05:00.000Z').millisecondsSinceEpoch,
      );

      // 切换到 sess-2 时同样检测到远端 updatedAt 晚于本地同步时间并触发拉新
      await ctrl.selectSession('sess-2');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(loadParamsBySid['sess-2']?.length, 1);
      expect(loadParamsBySid['sess-2']?.first['_bridgeRefresh'], isTrue);
      expect(ctrl.activeMessages.single.text, 'sess-2 电脑端最新消息');
      ctrl.dispose();
    });

    test('ToolCall Diff 块解析、合并、SQLite 兼容序列化与 activeSessionDiffs 聚合', () async {
      // 兼容旧 JSON（无 fileDiffs 字段）
      final legacyItem = ToolCallItem.fromJson({
        'toolCallId': 'legacy-1',
        'title': '旧记录',
        'status': 'completed',
      });
      expect(legacyItem.fileDiffs, isEmpty);

      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        lastSessionId: 'sess-1',
        sessions: [
          SessionSummary(
            sessionId: 'sess-1',
            title: 'Diff 会话',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
      );

      late _FakeWebSocket fakeWs;
      final ctrl = AppController(
        store: store,
        connector: (uri, {required headers}) async {
          fakeWs = _FakeWebSocket(
            onSend: (msg, ws) {
              final method = msg['method'] as String?;
              final id = msg['id'];
              if (method == 'initialize') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'protocolVersion': 1,
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {},
                  },
                });
              } else if (method == 'session/list') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessions': []},
                });
              } else if (method == 'session/load') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'method': 'session/update',
                  'params': {
                    'sessionId': 'sess-1',
                    'update': {
                      'sessionUpdate': 'tool_call',
                      'toolCallId': 'tc-diff-1',
                      'title': '编辑核心文件',
                      'status': 'in_progress',
                      'content': [
                        {'type': 'text', 'text': '正在写入'},
                        {
                          'type': 'diff',
                          'path': 'lib/core/a.dart',
                          'oldText': 'int a = 1;',
                          'newText': 'int a = 2;',
                        },
                      ],
                    },
                  },
                });
                ws.emit({
                  'jsonrpc': '2.0',
                  'method': 'session/update',
                  'params': {
                    'sessionId': 'sess-1',
                    'update': {
                      'sessionUpdate': 'tool_call_update',
                      'toolCallId': 'tc-diff-1',
                      'status': 'completed',
                      'content': [
                        {
                          'type': 'diff',
                          'path': 'lib/core/a.dart',
                          'oldText': 'int a = 1;',
                          'newText': 'int a = 3;',
                        },
                        {
                          'type': 'diff',
                          'path': 'lib/core/b.dart',
                          'oldText': null,
                          'newText': 'class B {}',
                        },
                      ],
                    },
                  },
                });
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': 'sess-1'},
                });
              }
            },
          );
          return fakeWs;
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 40));

      final diffs = ctrl.activeSessionDiffs;
      expect(diffs.length, 2);
      expect(diffs[0].path, 'lib/core/a.dart');
      expect(diffs[0].newText, 'int a = 3;');
      expect(diffs[1].path, 'lib/core/b.dart');
      expect(diffs[1].oldText, isNull);
      expect(diffs[1].newText, 'class B {}');

      // 验证 DB Map 往返序列化保留 fileDiffs
      final roundTrip = ChatMessage.fromDbMap(
        ctrl.activeMessages.last.toDbMap('sess-1', 0),
      );
      expect(roundTrip.toolCalls.single.fileDiffs.length, 2);
      expect(roundTrip.toolCalls.single.fileDiffs.first.newText, 'int a = 3;');
      ctrl.dispose();
    });

    test('QueuedPromptItem 生成中排队、删除取消与按 FIFO 顺序发送', () async {
      final promptOrder = <String>[];
      final promptGates = <Completer<void>>[];

      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        lastSessionId: 'sess-1',
        sessions: [
          SessionSummary(
            sessionId: 'sess-1',
            title: '排队会话',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
      );

      final ctrl = AppController(
        store: store,
        connector: (uri, {required headers}) async {
          return _FakeWebSocket(
            onSend: (msg, ws) async {
              final method = msg['method'] as String?;
              final id = msg['id'];
              if (method == 'initialize') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'protocolVersion': 1,
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {
                      'sessionCapabilities': {'resume': {}, 'list': {}},
                    },
                  },
                });
              } else if (method == 'session/list') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {'sessionId': 'sess-1', 'title': '排队会话', 'cwd': '/root'},
                    ],
                  },
                });
              } else if (method == 'session/load' ||
                  method == 'session/resume') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': 'sess-1'},
                });
              } else if (method == 'session/prompt') {
                final prompt = (msg['params'] as Map<String, dynamic>)['prompt']
                    as List<dynamic>;
                final text = (prompt.first as Map<String, dynamic>)['text']
                    as String;
                promptOrder.add(text);
                final gate = Completer<void>();
                promptGates.add(gate);
                await gate.future;
                ws.emit({
                  'jsonrpc': '2.0',
                  'method': 'session/update',
                  'params': {
                    'sessionId': 'sess-1',
                    'update': {
                      'sessionUpdate': 'agent_message_chunk',
                      'content': {'type': 'text', 'text': '收到:$text'},
                    },
                  },
                });
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'stopReason': 'end_turn'},
                });
              }
            },
          );
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 40));

      final firstSend = ctrl.sendMessage('第一条');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ctrl.isSending, isTrue);

      await ctrl.sendMessage('第二条');
      await ctrl.sendMessage('撤销条');
      await ctrl.sendMessage('第三条');
      expect(ctrl.queuedPrompts.map((e) => e.text).toList(), [
        '第二条',
        '撤销条',
        '第三条',
      ]);

      final cancelId = ctrl.queuedPrompts[1].id;
      ctrl.removeQueuedPrompt(cancelId);
      expect(ctrl.queuedPrompts.map((e) => e.text).toList(), ['第二条', '第三条']);

      // 放行第一条 -> 自动发第二条 -> 放行第二条 -> 自动发第三条
      promptGates[0].complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(promptOrder, ['第一条', '第二条']);
      promptGates[1].complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(promptOrder, ['第一条', '第二条', '第三条']);
      promptGates[2].complete();
      await firstSend;

      expect(ctrl.isSending, isFalse);
      expect(ctrl.queuedPrompts, isEmpty);
      expect(promptOrder, ['第一条', '第二条', '第三条']);
      ctrl.dispose();
    });

    test('多服务器档案零丢失迁移、切换、增删与独立 Token 隔离', () async {
      final connectedHosts = <String>[];
      final authHeaders = <String>[];

      final store = MemoryLocalStore(
        config: const ServerConfig(
          name: '老用户主机',
          scheme: 'ws',
          host: '127.0.0.1:9991',
          defaultCwd: '/root',
        ),
        token: 'legacy-secret-token',
      );

      final ctrl = AppController(
        store: store,
        connector: (uri, {required headers}) async {
          connectedHosts.add(uri.authority);
          authHeaders.add(headers['Authorization'] ?? '');
          return _FakeWebSocket(
            onSend: (msg, ws) {
              if (msg['method'] == 'initialize') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': msg['id'],
                  'result': {
                    'protocolVersion': 1,
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {},
                  },
                });
              } else if (msg['method'] == 'session/list') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': msg['id'],
                  'result': {'sessions': []},
                });
              }
            },
          );
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 40));

      // 自动迁移旧配置到 id='default' 档案且继承旧 Token
      expect(ctrl.serverProfiles.length, 1);
      expect(ctrl.serverProfiles.first.id, 'default');
      expect(ctrl.serverProfiles.first.config.name, '老用户主机');
      expect(ctrl.activeServerId, 'default');
      expect(ctrl.token, 'legacy-secret-token');
      expect(connectedHosts, ['127.0.0.1:9991']);
      expect(authHeaders, ['Bearer legacy-secret-token']);

      // 新增并激活第二台服务器
      await ctrl.upsertServerProfile(
        const ServerProfile(
          id: 'srv-2',
          config: ServerConfig(
            name: '云端备机',
            scheme: 'ws',
            host: '127.0.0.1:9992',
            defaultCwd: '/srv',
          ),
        ),
        token: 'token-2',
        activate: true,
      );
      expect(ctrl.serverProfiles.length, 2);
      expect(ctrl.activeServerId, 'srv-2');
      expect(ctrl.config.name, '云端备机');
      expect(connectedHosts.last, '127.0.0.1:9992');
      expect(authHeaders.last, 'Bearer token-2');

      // 一键切回 default
      await ctrl.switchServer('default');
      expect(ctrl.activeServerId, 'default');
      expect(connectedHosts.last, '127.0.0.1:9991');
      expect(authHeaders.last, 'Bearer legacy-secret-token');

      // 删除当前 default 后自动切到剩余的 srv-2
      await ctrl.deleteServerProfile('default');
      expect(ctrl.serverProfiles.length, 1);
      expect(ctrl.activeServerId, 'srv-2');
      expect(connectedHosts.last, '127.0.0.1:9992');
      ctrl.dispose();
    });

    test('bridge/stats 用量统计解析、原始帧开关与 Markdown 导出', () async {
      final statsRequests = <Map<String, dynamic>>[];

      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        lastSessionId: 'sess-1',
        sessions: [
          SessionSummary(
            sessionId: 'sess-1',
            title: '统计与导出会话',
            cwd: '/root/workspace/agy-mobile',
            updatedAt: DateTime.utc(2026, 11, 29, 10, 0),
          ),
        ],
        messages: {
          'sess-1': [
            ChatMessage(
              id: 'u1',
              role: ChatRole.user,
              text: '帮我看下统计并导出报告',
              createdAt: DateTime(2026, 11, 29, 10, 0),
            ),
            ChatMessage(
              id: 'a1',
              role: ChatRole.assistant,
              thinking: '核查本地账本与改动文件',
              toolCalls: const [
                ToolCallItem(
                  toolCallId: 'tc1',
                  title: '读取本地账本',
                  status: 'completed',
                  fileDiffs: [
                    FileDiffItem(
                      path: 'lib/core/app_controller.dart',
                      oldText: 'a',
                      newText: 'b',
                    ),
                  ],
                ),
              ],
              text: '已完成统计分析。',
              createdAt: DateTime(2026, 11, 29, 10, 1),
            ),
          ],
        },
      );

      final ctrl = AppController(
        store: store,
        connector: (uri, {required headers}) async {
          return _FakeWebSocket(
            onSend: (msg, ws) {
              final method = msg['method'] as String?;
              final id = msg['id'];
              if (method == 'initialize') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'protocolVersion': 1,
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {
                      'sessionCapabilities': {'resume': {}, 'list': {}},
                    },
                  },
                });
              } else if (method == 'session/list') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessions': []},
                });
              } else if (method == 'session/resume') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': 'sess-1'},
                });
              } else if (method == 'bridge/stats') {
                final params = (msg['params'] as Map<String, dynamic>?) ?? {};
                statsRequests.add(params);
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'range': params['range'] ?? '7d',
                    'sessionId': params['sessionId'],
                    'totalTurns': 42,
                    'inputTokens': 12000,
                    'cacheReadTokens': 188000,
                    'outputTokens': 6500,
                    'cacheHitRate': 0.94,
                    'sessionCount': 6,
                    'byModel': [
                      {
                        'model': 'gemini-4-neon-high',
                        'turns': 30,
                        'inputTokens': 9000,
                        'cacheReadTokens': 150000,
                        'outputTokens': 5000,
                      },
                    ],
                    'updatedAt': '2026-11-29T10:05:00.000Z',
                  },
                });
              }
            },
          );
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 40));

      // 默认关闭原始流量抓包
      expect(ctrl.captureRawTraffic, isFalse);
      expect(ctrl.rawTrafficLogs, isEmpty);

      // 打开抓包后发 bridge/stats 请求，记录 OUT 与 IN 帧
      ctrl.setCaptureRawTraffic(true);
      await ctrl.loadUsageStats(range: 'session');
      expect(statsRequests.last, {'range': 'session', 'sessionId': 'sess-1'});
      expect(ctrl.usageStats, isNotNull);
      expect(ctrl.usageStats!.totalTurns, 42);
      expect(ctrl.usageStats!.cacheHitRate, 0.94);
      expect(ctrl.usageStats!.byModel.single.model, 'gemini-4-neon-high');
      expect(ctrl.usageStats!.updatedAt, DateTime.parse('2026-11-29T10:05:00.000Z'));

      expect(ctrl.rawTrafficLogs.any((l) => l.level == 'OUT' && l.message.contains('bridge/stats')), isTrue);
      expect(ctrl.rawTrafficLogs.any((l) => l.level == 'IN' && l.message.contains('"totalTurns":42')), isTrue);

      ctrl.clearRawTrafficLogs();
      expect(ctrl.rawTrafficLogs, isEmpty);

      // Markdown 导出
      final md = ctrl.exportActiveSessionMarkdown();
      expect(md, contains('# 统计与导出会话'));
      expect(md, contains('## 目录'));
      expect(md, contains('第 1 轮 · 用户'));
      expect(md, contains('第 1 轮 · 助手'));
      expect(md, contains('读取本地账本'));
      expect(md, contains('已完成统计分析。'));
      ctrl.dispose();
    });
  });

  group('v0.4.0 核心修复与新特性验证', () {
    test('Bug 1: _reattachSessionSilently 不推进 synced 水位，冷启动 stale 自动走 forceRefresh', () async {
      final t1 = DateTime.utc(2026, 11, 29, 9, 0);
      final t2 = DateTime.utc(2026, 11, 29, 9, 10);

      // 1) 无 synced 水位时静默 resume 不得偷推进 syncedUpdatedAt
      final store1 = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        lastSessionId: 'sess-1',
        sessions: [
          SessionSummary(
            sessionId: 'sess-1',
            title: '会话1',
            cwd: '/root',
            updatedAt: t1,
          ),
        ],
        messages: {
          'sess-1': [
            ChatMessage(
              id: 'm1',
              role: ChatRole.user,
              text: '旧消息',
              createdAt: t1,
            ),
          ],
        },
      );
      final ctrl1 = AppController(
        store: store1,
        notifier: const NoopLocalNotifier(),
        connector: (uri, {required headers}) async => _FakeWebSocket(
          onSend: (msg, ws) {
            final method = msg['method'] as String?;
            final id = msg['id'];
            if (method == 'initialize') {
              ws.emit({
                'jsonrpc': '2.0',
                'id': id,
                'result': {
                  'protocolVersion': 1,
                  'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                  'agentCapabilities': {
                    'loadSession': true,
                    'sessionCapabilities': {'resume': {}, 'load': {}, 'list': {}},
                  },
                },
              });
            } else if (method == 'session/list') {
              ws.emit({
                'jsonrpc': '2.0',
                'id': id,
                'result': {
                  'sessions': [
                    {
                      'sessionId': 'sess-1',
                      'title': '会话1',
                      'cwd': '/root',
                      'updatedAt': t2.toIso8601String(),
                    },
                  ],
                },
              });
            } else if (method == 'session/resume') {
              ws.emit({
                'jsonrpc': '2.0',
                'id': id,
                'result': {'sessionId': 'sess-1'},
              });
            }
          },
        ),
      );
      await ctrl1.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect((await store1.loadSyncedUpdatedAt())['sess-1'], isNull);
      ctrl1.dispose();

      // 2) 冷启动检测到 synced(t1) < remote(t2) 时，跳过 resume 直接走 _bridgeRefresh: true 的 session/load
      final methodsCalled = <String>[];
      final loadParams = <Map<String, dynamic>>[];
      final store2 = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        lastSessionId: 'sess-1',
        syncedUpdatedAt: {'sess-1': t1.millisecondsSinceEpoch},
        sessions: [
          SessionSummary(
            sessionId: 'sess-1',
            title: '会话1',
            cwd: '/root',
            updatedAt: t1,
          ),
        ],
        messages: {
          'sess-1': [
            ChatMessage(
              id: 'm1',
              role: ChatRole.user,
              text: '手机旧缓存',
              createdAt: t1,
            ),
          ],
        },
      );
      final ctrl2 = AppController(
        store: store2,
        notifier: const NoopLocalNotifier(),
        connector: (uri, {required headers}) async => _FakeWebSocket(
          onSend: (msg, ws) {
            final method = msg['method'] as String?;
            final id = msg['id'];
            if (method != null) methodsCalled.add(method);
            if (method == 'initialize') {
              ws.emit({
                'jsonrpc': '2.0',
                'id': id,
                'result': {
                  'protocolVersion': 1,
                  'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                  'agentCapabilities': {
                    'loadSession': true,
                    'sessionCapabilities': {'resume': {}, 'load': {}, 'list': {}},
                  },
                },
              });
            } else if (method == 'session/list') {
              ws.emit({
                'jsonrpc': '2.0',
                'id': id,
                'result': {
                  'sessions': [
                    {
                      'sessionId': 'sess-1',
                      'title': '会话1',
                      'cwd': '/root',
                      'updatedAt': t2.toIso8601String(),
                    },
                  ],
                },
              });
            } else if (method == 'session/load') {
              loadParams.add((msg['params'] as Map<String, dynamic>?) ?? {});
              ws.emit({
                'jsonrpc': '2.0',
                'method': 'session/update',
                'params': {
                  'sessionId': 'sess-1',
                  'update': {
                    'sessionUpdate': 'agent_message_chunk',
                    'content': {'type': 'text', 'text': '冷启动拉取的电脑端新回复'},
                  },
                },
              });
              ws.emit({
                'jsonrpc': '2.0',
                'id': id,
                'result': {'sessionId': 'sess-1'},
              });
            } else if (method == 'session/prompt') {
              ws.emit({
                'jsonrpc': '2.0',
                'id': id,
                'result': {'stopReason': 'end_turn'},
              });
            }
          },
        ),
      );

      await ctrl2.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(methodsCalled, isNot(contains('session/resume')));
      expect(methodsCalled, contains('session/load'));
      expect(loadParams.single['_bridgeRefresh'], isTrue);
      expect(ctrl2.activeMessages.single.text, '冷启动拉取的电脑端新回复');
      expect(
        (await store2.loadSyncedUpdatedAt())['sess-1'],
        t2.millisecondsSinceEpoch,
      );

      // 3) session/prompt 完成后同步推进 synced 水位
      await ctrl2.sendMessage('继续提问');
      expect(
        (await store2.loadSyncedUpdatedAt())['sess-1']!,
        greaterThanOrEqualTo(t2.millisecondsSinceEpoch),
      );
      ctrl2.dispose();
    });

    test('Bug 2: bridge_restarted 清理非加载中会话的 materialized 状态并记日志', () async {
      late _FakeWebSocket fakeWs;
      final resumeCalls = <String>[];
      final reloadGate = Completer<void>();

      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        lastSessionId: 'sess-1',
        sessions: [
          SessionSummary(
            sessionId: 'sess-1',
            title: '会话1',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 29),
          ),
          SessionSummary(
            sessionId: 'sess-2',
            title: '会话2',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
        messages: {
          'sess-1': [
            ChatMessage(
              id: 'm1',
              role: ChatRole.user,
              text: 'hi',
              createdAt: DateTime(2026, 11, 29),
            ),
          ],
        },
      );

      final ctrl = AppController(
        store: store,
        notifier: const NoopLocalNotifier(),
        connector: (uri, {required headers}) async {
          fakeWs = _FakeWebSocket(
            onSend: (msg, ws) async {
              final method = msg['method'] as String?;
              final id = msg['id'];
              if (method == 'initialize') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'protocolVersion': 1,
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {
                      'loadSession': true,
                      'sessionCapabilities': {'resume': {}, 'load': {}, 'list': {}},
                    },
                  },
                });
              } else if (method == 'session/list') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessions': []},
                });
              } else if (method == 'session/resume') {
                final sid =
                    (msg['params'] as Map<String, dynamic>)['sessionId'] as String;
                resumeCalls.add(sid);
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': sid},
                });
              } else if (method == 'session/load') {
                await reloadGate.future;
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': 'sess-2'},
                });
              } else if (method == 'session/prompt') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'stopReason': 'end_turn'},
                });
              }
            },
          );
          return fakeWs;
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(resumeCalls, ['sess-1']);

      // 启动 sess-2 加载，期间收到 bridge_restarted
      final pendingReload = ctrl.reloadSessionHistory('sess-2', true);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      fakeWs.emit({'type': 'bridge_restarted'});
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(
        ctrl.logs.any((l) => l.message.contains('bridge_restarted')),
        isTrue,
      );

      reloadGate.complete();
      await pendingReload;

      // sess-1 已被清理 materialized，发送消息前必须重新 session/resume
      await ctrl.sendMessage('重启后重发');
      expect(resumeCalls, ['sess-1', 'sess-1']);
      ctrl.dispose();
    });

    test('Bug 4: extractToolFileDiffs 解析 rawInput 兜底且不误判只读工具', () {
      final replaceDiffs = extractToolFileDiffs({
        'sessionUpdate': 'tool_call',
        'rawInput': {
          'Path': 'lib/core/app_controller.dart',
          'Target': 'oldLine',
          'Replacement': 'newLine',
        },
      });
      expect(replaceDiffs.length, 1);
      expect(replaceDiffs.single.path, 'lib/core/app_controller.dart');
      expect(replaceDiffs.single.oldText, 'oldLine');
      expect(replaceDiffs.single.newText, 'newLine');

      final snakeDiffs = extractToolFileDiffs({
        'sessionUpdate': 'tool_call_update',
        'rawInput': {
          'file_path': 'lib/main.dart',
          'old_string': 'a',
          'new_string': 'b',
        },
      });
      expect(snakeDiffs.single.path, 'lib/main.dart');
      expect(snakeDiffs.single.oldText, 'a');
      expect(snakeDiffs.single.newText, 'b');

      final createDiffs = extractToolFileDiffs({
        'sessionUpdate': 'tool_call',
        'rawInput': {
          'path': 'lib/core/local_notifier.dart',
          'Content': 'class LocalNotifier {}',
        },
      });
      expect(createDiffs.single.path, 'lib/core/local_notifier.dart');
      expect(createDiffs.single.oldText, isNull);
      expect(createDiffs.single.newText, 'class LocalNotifier {}');

      // 仅含 path 的只读调用不产生 Diff
      final readOnly = extractToolFileDiffs({
        'sessionUpdate': 'tool_call',
        'rawInput': {'path': 'README.md'},
      });
      expect(readOnly, isEmpty);
    });

    test('Bug 3 + 收藏夹: 按 serverId 隔离本地缓存与书签增删查', () async {
      final store = MemoryLocalStore(
        serverProfiles: const [
          ServerProfile(
            id: 'default',
            config: ServerConfig(name: '主机A', host: '127.0.0.1:9991'),
          ),
          ServerProfile(
            id: 'srv-2',
            config: ServerConfig(name: '主机B', host: '127.0.0.1:9992'),
          ),
        ],
        activeServerId: 'default',
      );
      await store.saveSessions(
        [
          SessionSummary(
            sessionId: 's-a',
            title: 'A 会话',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
        serverId: 'default',
      );
      await store.saveSessions(
        [
          SessionSummary(
            sessionId: 's-b',
            title: 'B 会话',
            cwd: '/srv',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
        serverId: 'srv-2',
      );
      await store.saveMessages(
        's-a',
        [
          ChatMessage(
            id: 'ma',
            role: ChatRole.assistant,
            text: 'A 消息',
            createdAt: DateTime(2026, 11, 29),
          ),
        ],
        serverId: 'default',
      );
      await store.saveMessages(
        's-b',
        [
          ChatMessage(
            id: 'mb',
            role: ChatRole.assistant,
            text: 'B 消息',
            createdAt: DateTime(2026, 11, 29),
          ),
        ],
        serverId: 'srv-2',
      );

      expect((await store.loadSessions(serverId: 'default')).single.sessionId, 's-a');
      expect((await store.loadSessions(serverId: 'srv-2')).single.sessionId, 's-b');
      expect((await store.loadMessages('s-a', serverId: 'srv-2')), isEmpty);
      expect((await store.loadMessages('s-b', serverId: 'srv-2')).single.text, 'B 消息');

      final ctrl = AppController(
        store: store,
        notifier: const NoopLocalNotifier(),
      );
      await ctrl.bootstrap();

      ctrl.seedForTest(
        activeSessionId: 's-a',
        sessions: await store.loadSessions(serverId: 'default'),
      );
      final msg = ChatMessage(
        id: 'fav-1',
        role: ChatRole.assistant,
        text: '值得收藏的结论',
        createdAt: DateTime(2026, 11, 29),
      );
      await ctrl.toggleBookmark(msg);
      expect(ctrl.isMessageBookmarked('fav-1'), isTrue);
      expect(ctrl.bookmarks.single.sessionTitle, 'A 会话');
      expect((await store.loadBookmarks(serverId: 'default')).length, 1);
      expect((await store.loadBookmarks(serverId: 'srv-2')), isEmpty);

      // 切换服务器后不串台
      await ctrl.switchServer('srv-2');
      expect(ctrl.bookmarks, isEmpty);
      expect(ctrl.isMessageBookmarked('fav-1'), isFalse);

      // 切回 default 仍存在，再移除收藏
      await ctrl.switchServer('default');
      expect(ctrl.bookmarks.length, 1);
      await ctrl.removeBookmark('fav-1');
      expect(ctrl.bookmarks, isEmpty);
      expect((await store.loadBookmarks(serverId: 'default')), isEmpty);
      ctrl.dispose();
    });

    test('上下文占用率、bridge/notify_config 与双提醒本地通知触发', () async {
      late _FakeWebSocket fakeWs;
      final fakeNotifier = _FakeLocalNotifier();
      var notifyConfig = const BridgeNotifyConfig(
        enabled: true,
        minDurationSec: 15,
        onlyWhenDisconnected: true,
      );

      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        lastSessionId: 'sess-1',
        sessions: [
          SessionSummary(
            sessionId: 'sess-1',
            title: '通知测试会话',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
      );

      final ctrl = AppController(
        store: store,
        notifier: fakeNotifier,
        connector: (uri, {required headers}) async {
          fakeWs = _FakeWebSocket(
            onSend: (msg, ws) {
              final method = msg['method'] as String?;
              final id = msg['id'];
              if (method == 'initialize') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'protocolVersion': 1,
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {'loadSession': true},
                  },
                });
              } else if (method == 'session/list') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {'sessionId': 'sess-1', 'title': '通知测试会话', 'cwd': '/root'},
                    ],
                  },
                });
              } else if (method == 'session/load') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': 'sess-1'},
                });
              } else if (method == 'bridge/stats') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'range': 'session',
                    'sessionId': 'sess-1',
                    'totalTurns': 3,
                    'inputTokens': 5000,
                    'cacheReadTokens': 175000,
                    'outputTokens': 1200,
                    'cacheHitRate': 0.97,
                    'sessionCount': 1,
                    'latestContextTokens': 180000,
                    'contextWindowLimit': 1000000,
                  },
                });
              } else if (method == 'bridge/notify_config') {
                final params =
                    (msg['params'] as Map<String, dynamic>?) ?? const {};
                if (params.isNotEmpty) {
                  notifyConfig = BridgeNotifyConfig.fromJson(params);
                }
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': notifyConfig.toJson(),
                });
              } else if (method == 'session/prompt') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'method': 'session/update',
                  'params': {
                    'sessionId': 'sess-1',
                    'update': {
                      'sessionUpdate': 'agent_message_chunk',
                      'content': {'type': 'text', 'text': '后台任务已完成'},
                    },
                  },
                });
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'stopReason': 'end_turn'},
                });
              }
            },
          );
          return fakeWs;
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(fakeNotifier.initCalls, 1);
      expect(ctrl.activeContextTokens, 180000);
      expect(ctrl.activeContextLimit, 1000000);
      expect(ctrl.activeContextRatio, closeTo(0.18, 0.0001));

      // 更新服务端离线提醒配置
      await ctrl.updateBridgeNotifyConfig(
        const BridgeNotifyConfig(
          enabled: true,
          minDurationSec: 60,
          onlyWhenDisconnected: false,
        ),
      );
      expect(ctrl.bridgeNotifyConfig.minDurationSec, 60);
      expect(ctrl.bridgeNotifyConfig.onlyWhenDisconnected, isFalse);

      // 测试按钮直接触发本地通知
      await ctrl.sendTestLocalNotification();
      expect(fakeNotifier.shown.length, 1);

      // 前台时不自动弹本地通知
      await ctrl.sendMessage('前台消息');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(fakeNotifier.shown.length, 1);

      // 切到后台后：完成回复 + 权限审批均触发本地通知
      await ctrl.handleLifecycleChanged(false);
      await ctrl.sendMessage('后台消息');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(fakeNotifier.shown.length, 2);
      expect(fakeNotifier.shown.last.title, contains('通知测试会话'));

      fakeWs.emit({
        'jsonrpc': '2.0',
        'id': 88,
        'method': 'session/request_permission',
        'params': {
          'sessionId': 'sess-1',
          'toolCall': {'title': '执行 flutter test'},
          'options': [
            {'optionId': 'allow_once', 'name': '允许', 'kind': 'allow_once'},
          ],
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(fakeNotifier.shown.length, 3);
      expect(fakeNotifier.shown.last.body, '执行 flutter test');

      // 关闭本地横幅开关后不再弹出自动通知
      await ctrl.updatePreferences(
        ctrl.preferences.copyWith(localNotificationsEnabled: false, hapticEnabled: false),
      );
      expect(ctrl.preferences.hapticEnabled, isFalse);
      await ctrl.sendMessage('关闭提醒后的消息');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(fakeNotifier.shown.length, 3);

      // 验证 seedForTest 与 AppPreferences 序列化
      final roundTripPrefs = AppPreferences.fromJson(ctrl.preferences.toJson());
      expect(roundTripPrefs.localNotificationsEnabled, isFalse);
      expect(roundTripPrefs.hapticEnabled, isFalse);
      ctrl.seedForTest(activeContextTokens: 800000, activeContextLimit: 1000000);
      expect(ctrl.activeContextRatio, closeTo(0.8, 0.0001));

      ctrl.dispose();
    });
  });

  group('v0.5.0 防任务中断、运行状态同步与抽屉默认折叠', () {
    test('断线重连收到 runningSessionIds 保持流式续跑不发 session/load，直至 bridge_turn_finished 结束',
        () async {
      var connSeq = 0;
      var loadCalls = 0;
      late _FakeWebSocket conn2Ws;
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        clientId: 'client-v5-1',
        lastSessionId: 'sess-run',
        syncedUpdatedAt: {'sess-run': 1000},
        sessions: [
          SessionSummary(
            sessionId: 'sess-run',
            title: '运行中任务',
            cwd: '/root/workspace/agy-mobile',
            updatedAt: DateTime.fromMillisecondsSinceEpoch(1000),
          ),
        ],
        messages: {
          'sess-run': [
            ChatMessage(
              id: 'm-0',
              role: ChatRole.user,
              text: '历史消息',
              createdAt: DateTime(2026, 11, 29, 10, 0),
            ),
          ],
        },
      );

      final ctrl = AppController(
        store: store,
        notifier: _FakeLocalNotifier(),
        connector: (uri, {required headers}) async {
          connSeq++;
          final curConn = connSeq;
          late _FakeWebSocket ws;
          ws = _FakeWebSocket(
            onSend: (msg, sock) {
              final id = msg['id'];
              final method = msg['method'] as String?;
              if (method == 'initialize') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'agentInfo': {'name': 'agy', 'version': '1.5.0'},
                    'agentCapabilities': {
                      'sessionCapabilities': {'list': {}, 'resume': {}, 'load': {}},
                    },
                  },
                });
              } else if (method == 'session/list') {
                // 模拟运行中任务推进了磁盘 mtime
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {
                        'sessionId': 'sess-run',
                        'title': '运行中任务',
                        'cwd': '/root/workspace/agy-mobile',
                        'updatedAt': DateTime.fromMillisecondsSinceEpoch(
                          curConn == 1 ? 1000 : 9999,
                        ).toIso8601String(),
                        'runStatus': curConn == 1 ? 'completed' : 'running',
                      },
                      {
                        'sessionId': 'sess-done',
                        'title': '其他已完成项目',
                        'cwd': '/root/workspace/other-proj',
                        'updatedAt': DateTime.fromMillisecondsSinceEpoch(500)
                            .toIso8601String(),
                        'runStatus': 'completed',
                      },
                    ],
                  },
                });
              } else if (method == 'bridge/notify_config') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'enabled': true,
                    'minDurationSec': 15,
                    'onlyWhenDisconnected': true,
                  },
                });
              } else if (method == 'bridge/stats') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'range': 'session',
                    'totalTurns': 1,
                    'inputTokens': 100,
                    'cacheReadTokens': 0,
                    'outputTokens': 50,
                    'cacheHitRate': 0,
                    'sessionCount': 1,
                    'latestContextTokens': 100,
                    'contextWindowLimit': 1000000,
                    'byModel': <dynamic>[],
                  },
                });
              } else if (method == 'session/resume') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': 'sess-run'},
                });
              } else if (method == 'session/load') {
                loadCalls++;
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': 'sess-run'},
                });
              } else if (method == 'session/prompt') {
                sock.emit({
                  'type': 'bridge_session_status',
                  'runningSessionIds': ['sess-run'],
                  'pendingPermissionSessionIds': <String>[],
                });
                sock.emit({
                  'jsonrpc': '2.0',
                  'method': 'session/update',
                  'params': {
                    'sessionId': 'sess-run',
                    'update': {
                      'sessionUpdate': 'agent_message_chunk',
                      'content': {'type': 'text', 'text': '上半段'},
                    },
                  },
                });
                Future<void>.delayed(
                  const Duration(milliseconds: 15),
                  () => ws.close(),
                );
              }
            },
          );
          if (curConn == 2) {
            conn2Ws = ws;
            Future<void>.microtask(() {
              ws.emit({
                'type': 'reconnect',
                'clientId': 'client-v5-1',
                'runningSessionIds': ['sess-run'],
                'pendingPermissionSessionIds': <String>[],
              });
            });
          }
          return ws;
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 40));

      // 验证项目分组默认仅展开当前活跃会话所属项目，其他已完成项目默认折叠
      final groups = ctrl.groupedSessions;
      expect(groups.length, 2);
      final activeGroup =
          groups.firstWhere((g) => g.cwd == '/root/workspace/agy-mobile');
      final otherGroup =
          groups.firstWhere((g) => g.cwd == '/root/workspace/other-proj');
      expect(ctrl.isProjectGroupExpanded(activeGroup), isTrue);
      expect(ctrl.isProjectGroupExpanded(otherGroup), isFalse);

      await ctrl.sendMessage('开始长任务');
      // 即使 WS 断过且 mtime 变新，桥接仍在运行 -> 绝不能触发 session/load 且保持 isSending=true
      expect(loadCalls, 0);
      expect(ctrl.isSending, isTrue);
      expect(ctrl.sessionStatusOf('sess-run'), SessionRunStatus.running);
      expect(ctrl.sessionStatusOf('sess-done'), SessionRunStatus.completed);

      // 运行期间手动触发 reloadSessionHistory 也必须被拦截保护
      await ctrl.reloadSessionHistory('sess-run', true);
      expect(loadCalls, 0);

      // 桥接续流并发送 bridge_turn_finished 后平滑收敛
      conn2Ws.emit({
        'jsonrpc': '2.0',
        'method': 'session/update',
        'params': {
          'sessionId': 'sess-run',
          'update': {
            'sessionUpdate': 'agent_message_chunk',
            'content': {'type': 'text', 'text': '+下半段'},
          },
        },
      });
      conn2Ws.emit({
        'type': 'bridge_turn_finished',
        'sessionId': 'sess-run',
        'status': 'completed',
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(ctrl.isSending, isFalse);
      expect(ctrl.activeMessages.last.text, '上半段+下半段');
      expect(loadCalls, 0);
      ctrl.dispose();
    });

    test('切后台时发送中连接被 iOS 暂停不插假红字报错，回前台平滑恢复', () async {
      var connSeq = 0;
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        clientId: 'client-v6-bg',
        lastSessionId: 'sess-bg',
        syncedUpdatedAt: {'sess-bg': 1000},
        sessions: [
          SessionSummary(
            sessionId: 'sess-bg',
            title: '后台锁屏测试',
            cwd: '/root/workspace/agy-mobile',
            updatedAt: DateTime.fromMillisecondsSinceEpoch(1000),
          ),
        ],
        messages: {
          'sess-bg': [
            ChatMessage(
              id: 'm-bg-0',
              role: ChatRole.user,
              text: '历史',
              createdAt: DateTime(2026, 11, 29, 10, 0),
            ),
          ],
        },
      );

      final ctrl = AppController(
        store: store,
        notifier: _FakeLocalNotifier(),
        connector: (uri, {required headers}) async {
          connSeq++;
          final cur = connSeq;
          late _FakeWebSocket ws;
          ws = _FakeWebSocket(
            onSend: (msg, sock) {
              final id = msg['id'];
              final method = msg['method'] as String?;
              if (method == 'initialize') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'agentInfo': {'name': 'agy', 'version': '1.5.0'},
                    'agentCapabilities': {
                      'sessionCapabilities': {'list': {}, 'resume': {}, 'load': {}},
                    },
                  },
                });
              } else if (method == 'session/list') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {
                        'sessionId': 'sess-bg',
                        'title': '后台锁屏测试',
                        'cwd': '/root/workspace/agy-mobile',
                        'updatedAt': DateTime.fromMillisecondsSinceEpoch(
                          cur == 1 ? 1000 : 2000,
                        ).toIso8601String(),
                        'runStatus': cur == 1 ? 'completed' : 'completed',
                      },
                    ],
                  },
                });
              } else if (method == 'bridge/notify_config') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'enabled': true,
                    'minDurationSec': 15,
                    'onlyWhenDisconnected': true,
                  },
                });
              } else if (method == 'bridge/stats') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'range': 'session',
                    'totalTurns': 1,
                    'inputTokens': 10,
                    'cacheReadTokens': 0,
                    'outputTokens': 10,
                    'cacheHitRate': 0,
                    'sessionCount': 1,
                    'latestContextTokens': 10,
                    'contextWindowLimit': 1000000,
                    'byModel': <dynamic>[],
                  },
                });
              } else if (method == 'session/resume') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': 'sess-bg'},
                });
              } else if (method == 'session/load') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'method': 'session/update',
                  'params': {
                    'sessionId': 'sess-bg',
                    'update': {
                      'sessionUpdate': 'agent_message_chunk',
                      'content': {'type': 'text', 'text': '锁屏期间已完成回复'},
                    },
                  },
                });
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': 'sess-bg'},
                });
              } else if (method == 'session/prompt') {
                // 发送后切到后台并模拟 iOS 挂起断开连接
                Future<void>.delayed(
                  const Duration(milliseconds: 10),
                  () => ws.close(),
                );
              }
            },
          );
          if (cur == 2) {
            Future<void>.microtask(() {
              ws.emit({
                'type': 'reconnect',
                'clientId': 'client-v6-bg',
                'runningSessionIds': <String>[],
                'pendingPermissionSessionIds': <String>[],
              });
            });
          }
          return ws;
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      // 模拟发送后立即锁屏进后台
      final sendFuture = ctrl.sendMessage('后台长任务');
      await ctrl.handleLifecycleChanged(false);
      await sendFuture;

      // 后台期间不插入假“发送失败”系统气泡，且不发起无意义的后台重连
      expect(connSeq, 1);
      expect(
        ctrl.activeMessages.where((m) => m.role == ChatRole.system),
        isEmpty,
      );

      // 亮屏回前台：自动重连发现服务端已完成并双缓冲拉回完整回复
      await ctrl.handleLifecycleChanged(true);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(connSeq, 2);
      expect(ctrl.isSending, isFalse);
      expect(ctrl.activeMessages.last.text, '锁屏期间已完成回复');

      // 顺带验证 AppPreferences showThinking / showToolCalls 序列化
      final p = AppPreferences.fromJson(
        const AppPreferences(showThinking: false, showToolCalls: false)
            .toJson(),
      );
      expect(p.showThinking, isFalse);
      expect(p.showToolCalls, isFalse);
      final legacy = AppPreferences.fromJson(const {'themeMode': 'dark'});
      expect(legacy.showThinking, isTrue);
      expect(legacy.showToolCalls, isTrue);

      ctrl.dispose();
    });

    test('v0.7.0 多会话独立发送态与排队列表隔离：A 运行中切去 B 互不干扰', () async {
      final promptCompleters = <String, Completer<void>>{};
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        clientId: 'client-v7-multi',
        lastSessionId: 'sess-a',
        sessions: [
          SessionSummary(
            sessionId: 'sess-a',
            title: '会话 A',
            cwd: '/root/workspace/agy-mobile',
            updatedAt: DateTime(2026, 11, 29, 12, 0),
          ),
          SessionSummary(
            sessionId: 'sess-b',
            title: '会话 B',
            cwd: '/root/workspace/agy-mobile',
            updatedAt: DateTime(2026, 11, 29, 11, 0),
          ),
        ],
        messages: {
          'sess-a': [
            ChatMessage(
              id: 'ma-0',
              role: ChatRole.user,
              text: 'A 历史',
              createdAt: DateTime(2026, 11, 29, 11, 0),
            ),
          ],
          'sess-b': [
            ChatMessage(
              id: 'mb-0',
              role: ChatRole.user,
              text: 'B 历史',
              createdAt: DateTime(2026, 11, 29, 10, 0),
            ),
          ],
        },
      );

      final ctrl = AppController(
        store: store,
        notifier: _FakeLocalNotifier(),
        connector: (uri, {required headers}) async {
          return _FakeWebSocket(
            onSend: (msg, sock) {
              final id = msg['id'];
              final method = msg['method'] as String?;
              final params = msg['params'] as Map<String, dynamic>? ?? const {};
              if (method == 'initialize') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'agentInfo': {'name': 'agy', 'version': '1.5.0'},
                    'agentCapabilities': {
                      'sessionCapabilities': {'list': {}, 'resume': {}, 'load': {}},
                    },
                  },
                });
              } else if (method == 'session/list') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {
                        'sessionId': 'sess-a',
                        'title': '会话 A',
                        'cwd': '/root/workspace/agy-mobile',
                      },
                      {
                        'sessionId': 'sess-b',
                        'title': '会话 B',
                        'cwd': '/root/workspace/agy-mobile',
                      },
                    ],
                  },
                });
              } else if (method == 'bridge/notify_config') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'enabled': true,
                    'minDurationSec': 15,
                    'onlyWhenDisconnected': true,
                  },
                });
              } else if (method == 'bridge/stats') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'range': 'session',
                    'totalTurns': 1,
                    'inputTokens': 10,
                    'cacheReadTokens': 0,
                    'outputTokens': 10,
                    'cacheHitRate': 0,
                    'sessionCount': 1,
                    'latestContextTokens': 10,
                    'contextWindowLimit': 1000000,
                    'byModel': <dynamic>[],
                  },
                });
              } else if (method == 'session/resume') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': params['sessionId']},
                });
              } else if (method == 'session/prompt') {
                final sid = params['sessionId'] as String;
                final c = Completer<void>();
                promptCompleters[sid] = c;
                c.future.then((_) {
                  sock.emit({
                    'jsonrpc': '2.0',
                    'method': 'session/update',
                    'params': {
                      'sessionId': sid,
                      'update': {
                        'sessionUpdate': 'agent_message_chunk',
                        'content': {'type': 'text', 'text': '$sid 完成'},
                      },
                    },
                  });
                  sock.emit({
                    'jsonrpc': '2.0',
                    'id': id,
                    'result': {'stopReason': 'end_turn'},
                  });
                });
              }
            },
          );
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      // 在会话 A 发起长任务并排队一条
      final sendA = ctrl.sendMessage('A 任务一');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(ctrl.isSending, isTrue);
      await ctrl.sendMessage('A 排队任务');
      expect(ctrl.queuedPrompts.length, 1);

      // 切到会话 B：B 不受 A 发送态与排队列表影响，可直接发起新消息
      await ctrl.selectSession('sess-b');
      expect(ctrl.isSending, isFalse);
      expect(ctrl.queuedPrompts, isEmpty);
      expect(ctrl.sessionStatusOf('sess-a'), SessionRunStatus.running);

      final sendB = ctrl.sendMessage('B 独立任务');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(ctrl.isSending, isTrue);
      promptCompleters['sess-b']!.complete();
      await sendB;
      expect(ctrl.isSending, isFalse);
      expect(ctrl.activeMessages.last.text, 'sess-b 完成');

      // 切回会话 A：仍处于运行中且排队保留
      await ctrl.selectSession('sess-a');
      expect(ctrl.isSending, isTrue);
      expect(ctrl.queuedPrompts.length, 1);
      promptCompleters['sess-a']!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      promptCompleters['sess-a']!.complete();
      await sendA;
      expect(ctrl.isSending, isFalse);
      expect(ctrl.queuedPrompts, isEmpty);

      ctrl.dispose();
    });
  });

  group('v0.8.0 核心修复、后台补全闭环与跨服隔离', () {
    test('Bug 1: 多会话切走后本地通知标题按完成 sid 查找且同一轮最多弹 1 次', () async {
      final fakeNotifier = _FakeLocalNotifier();
      late _FakeWebSocket ws;
      final promptCompleters = <String, Completer<void>>{};
      final promptRpcIds = <String, Object>{};

      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        lastSessionId: 'sess-a',
        sessions: [
          SessionSummary(
            sessionId: 'sess-a',
            title: '前端构建会话',
            cwd: '/root/a',
            updatedAt: DateTime(2026, 11, 29, 12, 0),
          ),
          SessionSummary(
            sessionId: 'sess-b',
            title: '后端排障会话',
            cwd: '/root/b',
            updatedAt: DateTime(2026, 11, 29, 11, 0),
          ),
        ],
        messages: {
          'sess-a': [
            ChatMessage(
              id: 'a0',
              role: ChatRole.user,
              text: 'init a',
              createdAt: DateTime(2026, 11, 29),
            ),
          ],
          'sess-b': [
            ChatMessage(
              id: 'b0',
              role: ChatRole.user,
              text: 'init b',
              createdAt: DateTime(2026, 11, 29),
            ),
          ],
        },
      );

      final ctrl = AppController(
        store: store,
        notifier: fakeNotifier,
        connector: (uri, {required headers}) async {
          ws = _FakeWebSocket(
            onSend: (msg, sock) {
              final id = msg['id'];
              final method = msg['method'] as String?;
              final params = msg['params'] as Map<String, dynamic>? ?? const {};
              if (method == 'initialize') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {
                      'sessionCapabilities': {'list': {}, 'resume': {}, 'load': {}},
                    },
                  },
                });
              } else if (method == 'session/list') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {'sessionId': 'sess-a', 'title': '前端构建会话', 'cwd': '/root/a'},
                      {'sessionId': 'sess-b', 'title': '后端排障会话', 'cwd': '/root/b'},
                    ],
                  },
                });
              } else if (method == 'bridge/notify_config') {
                sock.emit({'jsonrpc': '2.0', 'id': id, 'result': {}});
              } else if (method == 'bridge/stats') {
                sock.emit({'jsonrpc': '2.0', 'id': id, 'result': {'range': 'session'}});
              } else if (method == 'session/resume') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': params['sessionId']},
                });
              } else if (method == 'session/prompt') {
                final sid = params['sessionId'] as String;
                promptRpcIds[sid] = id!;
                final c = Completer<void>();
                promptCompleters[sid] = c;
                c.future.then((_) {
                  sock.emit({
                    'jsonrpc': '2.0',
                    'method': 'session/update',
                    'params': {
                      'sessionId': sid,
                      'update': {
                        'sessionUpdate': 'agent_message_chunk',
                        'content': {'type': 'text', 'text': '$sid 搞定'},
                      },
                    },
                  });
                  sock.emit({
                    'jsonrpc': '2.0',
                    'id': id,
                    'result': {'stopReason': 'end_turn'},
                  });
                });
              }
            },
          );
          return ws;
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      // 在 sess-a 发消息，然后切去 sess-b 并切后台
      final sendA = ctrl.sendMessage('跑构建');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await ctrl.selectSession('sess-b');
      expect(ctrl.activeSessionId, 'sess-b');
      await ctrl.handleLifecycleChanged(false);

      // 情况 1: session/prompt 先返回，bridge_turn_finished 紧随其后 -> 仅弹 1 次且标题为“前端构建会话”
      promptCompleters['sess-a']!.complete();
      await sendA;
      ws.emit({
        'type': 'bridge_turn_finished',
        'sessionId': 'sess-a',
        'status': 'completed',
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(fakeNotifier.shown.length, 1);
      expect(fakeNotifier.shown.last.title, '前端构建会话 · 回复已完成');
      expect(fakeNotifier.shown.last.body, 'sess-a 搞定');

      // 情况 2: bridge_turn_finished 先到达，session/prompt 后返回 -> 同样仅弹 1 次且标题为“后端排障会话”
      await ctrl.handleLifecycleChanged(true);
      final sendB = ctrl.sendMessage('查日志');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await ctrl.handleLifecycleChanged(false);
      ws.emit({
        'jsonrpc': '2.0',
        'method': 'session/update',
        'params': {
          'sessionId': 'sess-b',
          'update': {
            'sessionUpdate': 'agent_message_chunk',
            'content': {'type': 'text', 'text': 'sess-b 先完成'},
          },
        },
      });
      ws.emit({
        'type': 'bridge_turn_finished',
        'sessionId': 'sess-b',
        'status': 'completed',
      });
      await Future<void>.delayed(const Duration(milliseconds: 10));
      promptCompleters['sess-b']!.complete();
      await sendB;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(fakeNotifier.shown.length, 2);
      expect(fakeNotifier.shown.last.title, '后端排障会话 · 回复已完成');

      ctrl.dispose();
    });

    test('Bug 2 & Bug 3: 权限审批优先当前会话、sessionTitleFor 与 ChatImageAttachment 懒解码缓存',
        () {
      final store = MemoryLocalStore();
      final ctrl = AppController(store: store, notifier: _FakeLocalNotifier());
      ctrl.seedForTest(
        activeSessionId: 'sess-a',
        sessions: [
          SessionSummary(
            sessionId: 'sess-a',
            title: '当前会话 A',
            cwd: '/root/a',
            updatedAt: DateTime(2026, 11, 29),
          ),
          SessionSummary(
            sessionId: 'sess-b',
            title: '后台会话 B',
            cwd: '/root/b',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
        permissions: const [
          PermissionRequestItem(
            rpcId: 101,
            sessionId: 'sess-b',
            title: '后台审批',
            detail: 'rm -rf tmp',
            options: [],
          ),
          PermissionRequestItem(
            rpcId: 102,
            sessionId: 'sess-a',
            title: '当前审批',
            detail: 'git status',
            options: [],
          ),
        ],
      );

      expect(ctrl.sessionTitleFor('sess-a'), '当前会话 A');
      expect(ctrl.sessionTitleFor('sess-b'), '后台会话 B');
      expect(ctrl.sessionTitleFor('missing'), '未命名会话');
      expect(ctrl.sessionTitleFor(''), '未命名会话');

      // 优先命中当前会话 sess-a
      expect(ctrl.currentPermission?.rpcId, 102);
      ctrl.answerPermission(ctrl.currentPermission!, optionId: 'allow_once');
      // 剩余后台会话 sess-b 审批
      expect(ctrl.currentPermission?.rpcId, 101);
      expect(ctrl.sessionTitleFor(ctrl.currentPermission!.sessionId), '后台会话 B');

      // Bug 3: 懒解码缓存命中与异常容错
      const tinyPng =
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=';
      const validImg = ChatImageAttachment(
        mimeType: 'image/png',
        base64Data: tinyPng,
      );
      final b1 = validImg.decodedBytes;
      final b2 = validImg.decodedBytes;
      expect(b1, isNotNull);
      expect(identical(b1, b2), isTrue);

      const brokenImg = ChatImageAttachment(
        mimeType: 'image/png',
        base64Data: '%%%not-valid-base64%%%',
      );
      expect(brokenImg.decodedBytes, isNull);
      expect(brokenImg.decodedBytes, isNull);
      const emptyImg = ChatImageAttachment(mimeType: 'image/png', base64Data: '');
      expect(emptyImg.decodedBytes, isNull);

      ctrl.dispose();
    });

    test('后台补全闭环: reconnect needsReconcile 与冷启动运行中均在 turn 结束后双缓冲补全',
        () async {
      var connSeq = 0;
      var loadCalls = 0;
      bool? lastForceRefresh;
      late _FakeWebSocket ws2;
      late _FakeWebSocket ws3;

      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        clientId: 'client-reconcile',
        lastSessionId: 'sess-rec',
        syncedUpdatedAt: {'sess-rec': 1000},
        sessions: [
          SessionSummary(
            sessionId: 'sess-rec',
            title: '断网补全会话',
            cwd: '/root/proj',
            updatedAt: DateTime.fromMillisecondsSinceEpoch(1000),
          ),
        ],
        // 冷启动本地无消息（!hasLocal），验证 bridgeRunning && !hasLocal 场景
      );

      final ctrl = AppController(
        store: store,
        notifier: _FakeLocalNotifier(),
        connector: (uri, {required headers}) async {
          connSeq++;
          final cur = connSeq;
          late _FakeWebSocket ws;
          ws = _FakeWebSocket(
            onSend: (msg, sock) {
              final id = msg['id'];
              final method = msg['method'] as String?;
              final params = msg['params'] as Map<String, dynamic>? ?? const {};
              if (method == 'initialize') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {
                      'loadSession': true,
                      'sessionCapabilities': {'list': {}, 'resume': {}, 'load': {}},
                    },
                  },
                });
              } else if (method == 'session/list') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {
                        'sessionId': 'sess-rec',
                        'title': '断网补全会话',
                        'cwd': '/root/proj',
                        'updatedAt': DateTime.fromMillisecondsSinceEpoch(1000)
                            .toIso8601String(),
                        'runStatus': cur == 3 ? 'completed' : 'running',
                      },
                    ],
                  },
                });
              } else if (method == 'bridge/notify_config') {
                sock.emit({'jsonrpc': '2.0', 'id': id, 'result': {}});
              } else if (method == 'bridge/stats') {
                sock.emit({'jsonrpc': '2.0', 'id': id, 'result': {'range': 'session'}});
              } else if (method == 'session/load') {
                loadCalls++;
                lastForceRefresh = params['_bridgeRefresh'] == true;
                sock.emit({
                  'jsonrpc': '2.0',
                  'method': 'session/update',
                  'params': {
                    'sessionId': 'sess-rec',
                    'update': {
                      'sessionUpdate': 'agent_message_chunk',
                      'content': {'type': 'text', 'text': '补全第$cur次历史'},
                    },
                  },
                });
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': 'sess-rec'},
                });
              }
            },
          );

          if (cur == 1) {
            Future<void>.microtask(() {
              ws.emit({
                'type': 'connected',
                'clientId': 'client-reconcile',
                'runningSessionIds': ['sess-rec'],
                'pendingPermissionSessionIds': <String>[],
              });
            });
          } else if (cur == 2) {
            ws2 = ws;
            Future<void>.microtask(() {
              ws.emit({
                'type': 'reconnect',
                'clientId': 'client-reconcile',
                'needsReconcile': true,
                'runningSessionIds': ['sess-rec'],
                'pendingPermissionSessionIds': <String>[],
              });
            });
          } else if (cur == 3) {
            ws3 = ws;
            Future<void>.microtask(() {
              ws.emit({
                'type': 'reconnect',
                'clientId': 'client-reconcile',
                'needsReconcile': true,
                'runningSessionIds': <String>[],
                'pendingPermissionSessionIds': <String>[],
              });
            });
          }
          return ws;
        },
      );

      // 1) 冷启动发现运行中且 !hasLocal：绝不立即 load，等待 bridge_turn_finished 后再补全
      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(ctrl.isSending, isTrue);
      expect(loadCalls, 0);

      // 2) 重连携带 needsReconcile=true 且仍在运行：依然保护不中断（loadCalls 仍为 0）
      await ctrl.connectAndSync();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(loadCalls, 0);

      // 3) 收到 bridge_turn_finished：自动静默双缓冲 reloadSessionHistory('sess-rec', true)
      ws2.emit({
        'type': 'bridge_turn_finished',
        'sessionId': 'sess-rec',
        'status': 'completed',
      });
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(loadCalls, 1);
      expect(lastForceRefresh, isTrue);
      expect(ctrl.activeMessages.last.text, '补全第2次历史');

      // 4) 重连携带 needsReconcile=true 且任务已结束：直接在 _doConnectAndSync 触发双缓冲 reload
      await ctrl.connectAndSync();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(loadCalls, 2);
      expect(lastForceRefresh, isTrue);
      expect(ctrl.activeMessages.last.text, '补全第3次历史');
      expect(ws3.closed, isFalse);

      ctrl.dispose();
    });

    test('Bug 6: 跨服水位 syncedUpdatedAt 与置顶会话 pinnedSessionIds 按 serverId 严格隔离',
        () async {
      final store = MemoryLocalStore(
        serverProfiles: const [
          ServerProfile(
            id: 'default',
            config: ServerConfig(name: '默认服', host: '127.0.0.1:8795'),
          ),
          ServerProfile(
            id: 'srv-2',
            config: ServerConfig(name: '备服二', host: '127.0.0.1:8796'),
          ),
        ],
        activeServerId: 'default',
        pinnedSessionIds: const {'s-def-pin'},
        syncedUpdatedAt: {'s-def-pin': 1111},
      );

      final ctrl = AppController(
        store: store,
        notifier: _FakeLocalNotifier(),
        connector: (uri, {required headers}) async {
          return _FakeWebSocket(
            onSend: (msg, sock) {
              final id = msg['id'];
              final method = msg['method'] as String?;
              if (method == 'initialize') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {'sessionCapabilities': {'list': {}}},
                  },
                });
              } else if (method == 'session/list') {
                final isSrv2 = uri.authority.endsWith(':8796');
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {
                        'sessionId': isSrv2 ? 's-2-pin' : 's-def-pin',
                        'title': isSrv2 ? '二号服会话' : '默认服会话',
                        'cwd': '/root',
                        'updatedAt': DateTime.fromMillisecondsSinceEpoch(
                          isSrv2 ? 2222 : 1111,
                        ).toIso8601String(),
                      },
                    ],
                  },
                });
              } else if (method == 'bridge/notify_config') {
                sock.emit({'jsonrpc': '2.0', 'id': id, 'result': {}});
              } else if (method == 'session/load') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': msg['params']['sessionId']},
                });
              }
            },
          );
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(ctrl.pinnedSessionIds, {'s-def-pin'});

      // 切到 srv-2：置顶不应泄漏默认服的 s-def-pin
      await ctrl.switchServer('srv-2');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(ctrl.pinnedSessionIds, isEmpty);
      await ctrl.togglePinSession('s-2-pin');
      expect(ctrl.pinnedSessionIds, {'s-2-pin'});
      expect(
        await store.loadPinnedSessionIds(serverId: 'default'),
        {'s-def-pin'},
      );
      expect(
        await store.loadPinnedSessionIds(serverId: 'srv-2'),
        {'s-2-pin'},
      );
      expect(
        (await store.loadSyncedUpdatedAt(serverId: 'srv-2'))['s-2-pin'],
        2222,
      );
      expect(
        (await store.loadSyncedUpdatedAt(serverId: 'default'))['s-2-pin'],
        isNull,
      );

      // 切回 default：恢复默认服置顶与水位
      await ctrl.switchServer('default');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(ctrl.pinnedSessionIds, {'s-def-pin'});
      expect(
        (await store.loadSyncedUpdatedAt(serverId: 'default'))['s-def-pin'],
        1111,
      );

      ctrl.dispose();
    });
  });

  group('v0.8.1 全局审查修复回归', () {
    test('P1-2: 重连补发同 rpcId 的 session/request_permission 自动去重', () async {
      final notifier = _FakeLocalNotifier();
      late _FakeWebSocket wsRef;
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:8795'),
        lastSessionId: 'sess-p',
        sessions: [
          SessionSummary(
            sessionId: 'sess-p',
            title: '审批去重会话',
            cwd: '/root',
            updatedAt: DateTime.fromMillisecondsSinceEpoch(1000),
          ),
        ],
      );

      final ctrl = AppController(
        store: store,
        notifier: notifier,
        connector: (uri, {required headers}) async {
          wsRef = _FakeWebSocket(
            onSend: (msg, sock) {
              final id = msg['id'];
              final method = msg['method'] as String?;
              if (method == 'initialize') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {'sessionCapabilities': {'list': {}}},
                  },
                });
              } else if (method == 'session/list') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {'sessionId': 'sess-p', 'title': '审批去重会话', 'cwd': '/root'},
                    ],
                  },
                });
              } else if (method == 'bridge/notify_config' ||
                  method == 'session/load') {
                sock.emit({'jsonrpc': '2.0', 'id': id, 'result': {}});
              }
            },
          );
          return wsRef;
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await ctrl.handleLifecycleChanged(false);

      final permFrame = {
        'jsonrpc': '2.0',
        'id': 7788,
        'method': 'session/request_permission',
        'params': {
          'sessionId': 'sess-p',
          'toolCall': {'toolCallId': 'tc-dup', 'title': '运行部署脚本'},
          'options': [
            {'optionId': 'allow_once', 'name': '允许一次', 'kind': 'allow_once'},
          ],
        },
      };
      wsRef.emit(permFrame);
      wsRef.emit(permFrame);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(ctrl.currentPermission?.rpcId, 7788);
      expect(notifier.shown.length, 1);
      ctrl.answerPermission(
        ctrl.currentPermission!,
        optionId: 'allow_once',
      );
      expect(ctrl.currentPermission, isNull);
      ctrl.dispose();
    });

    test('P1-3: 重连 needsReconcile 时后台非聚焦运行中会话结束后也自动补全', () async {
      var connSeq = 0;
      late _FakeWebSocket ws2;
      final loadedSids = <String>[];
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:8795'),
        lastSessionId: 'sess-b',
        sessions: [
          SessionSummary(
            sessionId: 'sess-a',
            title: '后台并发会话A',
            cwd: '/root',
            updatedAt: DateTime.fromMillisecondsSinceEpoch(1000),
          ),
          SessionSummary(
            sessionId: 'sess-b',
            title: '当前聚焦会话B',
            cwd: '/root',
            updatedAt: DateTime.fromMillisecondsSinceEpoch(1000),
          ),
        ],
        messages: {
          'sess-b': [
            ChatMessage(
              id: 'b-1',
              role: ChatRole.assistant,
              text: 'B 旧缓存',
              createdAt: DateTime(2026, 11, 29),
            ),
          ],
        },
      );

      final ctrl = AppController(
        store: store,
        notifier: _FakeLocalNotifier(),
        connector: (uri, {required headers}) async {
          connSeq++;
          final cur = connSeq;
          late _FakeWebSocket ws;
          ws = _FakeWebSocket(
            onSend: (msg, sock) {
              final id = msg['id'];
              final method = msg['method'] as String?;
              final params = msg['params'] as Map<String, dynamic>? ?? const {};
              if (method == 'initialize') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {
                      'loadSession': true,
                      'sessionCapabilities': {'list': {}, 'resume': {}, 'load': {}},
                    },
                  },
                });
              } else if (method == 'session/list') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {
                        'sessionId': 'sess-a',
                        'title': '后台并发会话A',
                        'cwd': '/root',
                        'updatedAt': DateTime.fromMillisecondsSinceEpoch(1000)
                            .toIso8601String(),
                      },
                      {
                        'sessionId': 'sess-b',
                        'title': '当前聚焦会话B',
                        'cwd': '/root',
                        'updatedAt': DateTime.fromMillisecondsSinceEpoch(1000)
                            .toIso8601String(),
                      },
                    ],
                  },
                });
              } else if (method == 'bridge/notify_config' ||
                  method == 'bridge/stats' ||
                  method == 'session/resume') {
                sock.emit({'jsonrpc': '2.0', 'id': id, 'result': {}});
              } else if (method == 'session/load') {
                final sid = params['sessionId'] as String;
                loadedSids.add(sid);
                sock.emit({
                  'jsonrpc': '2.0',
                  'method': 'session/update',
                  'params': {
                    'sessionId': sid,
                    'update': {
                      'sessionUpdate': 'agent_message_chunk',
                      'content': {'type': 'text', 'text': '$sid-补全完成'},
                    },
                  },
                });
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': sid},
                });
              }
            },
          );
          if (cur == 2) {
            ws2 = ws;
            Future<void>.microtask(() {
              ws.emit({
                'type': 'reconnect',
                'clientId': 'client-bg-reconcile',
                'needsReconcile': true,
                'runningSessionIds': ['sess-a'],
                'pendingPermissionSessionIds': <String>[],
              });
            });
          }
          return ws;
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      loadedSids.clear();

      // 重连时聚焦 sess-b（空闲），后台 sess-a 仍在运行
      await ctrl.connectAndSync();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(loadedSids, ['sess-b']);
      expect(ctrl.remoteRunningSessionIds, {'sess-a'});

      // 后台 sess-a 完成后自动触发双缓冲 session/load 补全
      ws2.emit({
        'type': 'bridge_turn_finished',
        'sessionId': 'sess-a',
        'status': 'completed',
      });
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(loadedSids, ['sess-b', 'sess-a']);
      expect(
        (await store.loadMessages('sess-a')).last.text,
        'sess-a-补全完成',
      );
      ctrl.dispose();
    });

    test('P2-4: 切服清空远端运行态快照并按 serverId 隔离恢复 lastSessionId', () async {
      final store = MemoryLocalStore(
        serverProfiles: const [
          ServerProfile(
            id: 'default',
            config: ServerConfig(name: '服一', host: '127.0.0.1:8795'),
          ),
          ServerProfile(
            id: 'srv-2',
            config: ServerConfig(name: '服二', host: '127.0.0.1:8796'),
          ),
        ],
        activeServerId: 'default',
        lastSessionId: 's1-last',
        messages: {
          's1-last': [
            ChatMessage(
              id: 'm-s1',
              role: ChatRole.assistant,
              text: '服一记忆消息',
              createdAt: DateTime(2026, 11, 29),
            ),
          ],
        },
      );
      await store.saveLastSessionId('s2-last', serverId: 'srv-2');
      await store.saveMessages(
        's2-last',
        [
          ChatMessage(
            id: 'm-s2',
            role: ChatRole.assistant,
            text: '服二记忆消息',
            createdAt: DateTime(2026, 11, 29),
          ),
        ],
        serverId: 'srv-2',
      );

      final ctrl = AppController(
        store: store,
        notifier: _FakeLocalNotifier(),
        connector: (uri, {required headers}) async {
          final isSrv1 = uri.authority.endsWith(':8795');
          late _FakeWebSocket ws;
          ws = _FakeWebSocket(
            onSend: (msg, sock) {
              final id = msg['id'];
              final method = msg['method'] as String?;
              if (method == 'initialize') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {'sessionCapabilities': {'list': {}, 'resume': {}}},
                  },
                });
              } else if (method == 'session/list') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {
                        'sessionId': isSrv1 ? 's1-last' : 's2-last',
                        'title': isSrv1 ? '服一会话' : '服二会话',
                        'cwd': '/root',
                      },
                    ],
                  },
                });
              } else if (method == 'bridge/notify_config' ||
                  method == 'session/resume' ||
                  method == 'session/load') {
                sock.emit({'jsonrpc': '2.0', 'id': id, 'result': {}});
              }
            },
          );
          if (isSrv1) {
            Future<void>.microtask(() {
              ws.emit({
                'type': 'connected',
                'clientId': 'c-s1',
                'runningSessionIds': ['s1-last'],
                'pendingPermissionSessionIds': ['s1-last'],
              });
            });
          }
          return ws;
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(ctrl.activeSessionId, 's1-last');
      expect(ctrl.remoteRunningSessionIds, {'s1-last'});
      expect(ctrl.remoteWaitingApprovalSessionIds, {'s1-last'});

      // 切到 srv-2：必须清空服一运行态，并自动恢复服二独立 lastSessionId
      await ctrl.switchServer('srv-2');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(ctrl.remoteRunningSessionIds, isEmpty);
      expect(ctrl.remoteWaitingApprovalSessionIds, isEmpty);
      expect(ctrl.activeSessionId, 's2-last');
      expect(ctrl.activeMessages.single.text, '服二记忆消息');

      // 切回 default：仍保持服一独立 lastSessionId
      await ctrl.switchServer('default');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(ctrl.activeSessionId, 's1-last');
      expect(ctrl.activeMessages.single.text, '服一记忆消息');
      ctrl.dispose();
    });
  });

  group('v0.8.2 习惯审查 8 项修复回归', () {
    test('P1-2: bridge_turn_finished 仅清同会话过期审批，bridge_restarted 清全量审批',
        () async {
      late _FakeWebSocket wsRef;
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:8795'),
        lastSessionId: 's-a',
        sessions: [
          SessionSummary(
            sessionId: 's-a',
            title: '会话A',
            cwd: '/root',
            updatedAt: DateTime.fromMillisecondsSinceEpoch(1000),
          ),
          SessionSummary(
            sessionId: 's-b',
            title: '会话B',
            cwd: '/root',
            updatedAt: DateTime.fromMillisecondsSinceEpoch(1000),
          ),
        ],
      );

      final ctrl = AppController(
        store: store,
        notifier: _FakeLocalNotifier(),
        connector: (uri, {required headers}) async {
          wsRef = _FakeWebSocket(
            onSend: (msg, sock) {
              final id = msg['id'];
              final method = msg['method'] as String?;
              if (method == 'initialize') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {'sessionCapabilities': {'list': {}}},
                  },
                });
              } else if (method == 'session/list') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {'sessionId': 's-a', 'title': '会话A', 'cwd': '/root'},
                      {'sessionId': 's-b', 'title': '会话B', 'cwd': '/root'},
                    ],
                  },
                });
              } else {
                sock.emit({'jsonrpc': '2.0', 'id': id, 'result': {}});
              }
            },
          );
          return wsRef;
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      wsRef.emit({
        'jsonrpc': '2.0',
        'id': 501,
        'method': 'session/request_permission',
        'params': {
          'sessionId': 's-a',
          'toolCall': {'toolCallId': 'tc-a', 'title': 'A 审批'},
          'options': [
            {'optionId': 'allow_once', 'name': '允许', 'kind': 'allow_once'},
          ],
        },
      });
      wsRef.emit({
        'jsonrpc': '2.0',
        'id': 502,
        'method': 'session/request_permission',
        'params': {
          'sessionId': 's-b',
          'toolCall': {'toolCallId': 'tc-b', 'title': 'B 审批'},
          'options': [
            {'optionId': 'allow_once', 'name': '允许', 'kind': 'allow_once'},
          ],
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ctrl.currentPermission?.rpcId, 501);

      // s-a 结束 -> 仅清理 s-a 的 501，保留 s-b 的 502
      wsRef.emit({
        'type': 'bridge_turn_finished',
        'sessionId': 's-a',
        'status': 'interrupted',
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ctrl.currentPermission?.rpcId, 502);

      // 运行时重启 bridge_restarted -> 清空全部过期审批
      wsRef.emit({'type': 'bridge_restarted'});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ctrl.currentPermission, isNull);
      ctrl.dispose();
    });

    test('P2-6: 草稿按 serverId 隔离且 deleteServerProfile 彻底清理该服孤儿数据',
        () async {
      final store = MemoryLocalStore(
        serverProfiles: const [
          ServerProfile(
            id: 'default',
            config: ServerConfig(name: '默认服', host: '127.0.0.1:8795'),
          ),
          ServerProfile(
            id: 'srv-del',
            config: ServerConfig(name: '待删服', host: '127.0.0.1:8796'),
          ),
        ],
        activeServerId: 'default',
        lastSessionId: 'same-sid',
      );
      await store.saveDraft('same-sid', '默认服草稿', serverId: 'default');
      await store.saveDraft('same-sid', '待删服草稿', serverId: 'srv-del');
      await store.saveLastSessionId('same-sid', serverId: 'srv-del');
      await store.saveSessions(
        [
          SessionSummary(
            sessionId: 'same-sid',
            title: '待删服会话',
            cwd: '/srv',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
        serverId: 'srv-del',
      );
      await store.saveMessages(
        'same-sid',
        [
          ChatMessage(
            id: 'm-del',
            role: ChatRole.user,
            text: '待删服消息',
            createdAt: DateTime(2026, 11, 29),
          ),
        ],
        serverId: 'srv-del',
      );
      await store.saveBookmark(
        BookmarkedMessage(
          id: 'bm-del',
          sessionId: 'same-sid',
          sessionTitle: '待删服会话',
          text: '待删服收藏',
          savedAt: DateTime(2026, 11, 29),
        ),
        serverId: 'srv-del',
      );
      await store.savePinnedSessionIds({'same-sid'}, serverId: 'srv-del');
      await store.saveSyncedUpdatedAt({'same-sid': 9999}, serverId: 'srv-del');

      final ctrl = AppController(
        store: store,
        notifier: _FakeLocalNotifier(),
        connector: (uri, {required headers}) async {
          return _FakeWebSocket(
            onSend: (msg, sock) {
              final id = msg['id'];
              final method = msg['method'] as String?;
              if (method == 'initialize') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {'sessionCapabilities': {'list': {}}},
                  },
                });
              } else if (method == 'session/list') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessions': const []},
                });
              } else {
                sock.emit({'jsonrpc': '2.0', 'id': id, 'result': {}});
              }
            },
          );
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      // 同 sessionId 在两个服的草稿严格隔离
      expect(await ctrl.loadDraftForActive(), '默认服草稿');
      await ctrl.switchServer('srv-del');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(await ctrl.loadDraftForActive(), '待删服草稿');

      // 删除 srv-del -> 自动切回 default 且 srv-del 孤儿缓存全部清零
      await ctrl.deleteServerProfile('srv-del');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(ctrl.activeServerId, 'default');
      expect(await ctrl.loadDraftForActive(), '默认服草稿');
      expect(await store.loadDraft('same-sid', serverId: 'srv-del'), '');
      expect(await store.loadLastSessionId(serverId: 'srv-del'), isNull);
      expect(await store.loadSessions(serverId: 'srv-del'), isEmpty);
      expect(await store.loadMessages('same-sid', serverId: 'srv-del'), isEmpty);
      expect(await store.loadBookmarks(serverId: 'srv-del'), isEmpty);
      expect(await store.loadPinnedSessionIds(serverId: 'srv-del'), isEmpty);
      expect(await store.loadSyncedUpdatedAt(serverId: 'srv-del'), isEmpty);
      ctrl.dispose();
    });
  });

  group('v0.8.4 停止防误续发与流式节流回归', () {
    test('cancelCurrentTurn 主动停止后不自动续发排队消息，保留排队条供用户处置', () async {
      final promptTexts = <String>[];
      final turnGate = Completer<void>();
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:8795'),
        lastSessionId: 's-stop',
        sessions: [
          SessionSummary(
            sessionId: 's-stop',
            title: '停止队列保护会话',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
      );

      final ctrl = AppController(
        store: store,
        notifier: _FakeLocalNotifier(),
        connector: (uri, {required headers}) async {
          return _FakeWebSocket(
            onSend: (msg, sock) async {
              final id = msg['id'];
              final method = msg['method'] as String?;
              if (method == 'initialize') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {'sessionCapabilities': {'list': {}, 'resume': {}}},
                  },
                });
              } else if (method == 'session/list') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {'sessionId': 's-stop', 'title': '停止队列保护会话', 'cwd': '/root'},
                    ],
                  },
                });
              } else if (method == 'session/resume' ||
                  method == 'session/load' ||
                  method == 'bridge/notify_config') {
                sock.emit({'jsonrpc': '2.0', 'id': id, 'result': {}});
              } else if (method == 'session/cancel') {
                if (!turnGate.isCompleted) turnGate.complete();
              } else if (method == 'session/prompt') {
                final prompt =
                    (msg['params'] as Map<String, dynamic>)['prompt'] as List;
                promptTexts.add((prompt.first as Map<String, dynamic>)['text'] as String);
                await turnGate.future;
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'stopReason': 'cancelled'},
                });
              }
            },
          );
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      final firstTurn = ctrl.sendMessage('第一条任务');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await ctrl.sendMessage('不应自动发出的排队任务');
      expect(ctrl.queuedPrompts.length, 1);

      await ctrl.cancelCurrentTurn();
      await firstTurn;
      await Future<void>.delayed(const Duration(milliseconds: 30));

      // 第一条被取消，第二条留在队列中绝不被自动发出
      expect(promptTexts, ['第一条任务']);
      expect(ctrl.queuedPrompts.length, 1);
      expect(ctrl.queuedPrompts.single.text, '不应自动发出的排队任务');
      ctrl.dispose();
    });

    test('高频流式 chunk 合并节流降低通知频次，首帧立即生效且内容零丢失', () async {
      late _FakeWebSocket wsRef;
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:8795'),
        lastSessionId: 's-throttle',
        sessions: [
          SessionSummary(
            sessionId: 's-throttle',
            title: '节流会话',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
      );

      final ctrl = AppController(
        store: store,
        notifier: _FakeLocalNotifier(),
        connector: (uri, {required headers}) async {
          wsRef = _FakeWebSocket(
            onSend: (msg, sock) {
              final id = msg['id'];
              final method = msg['method'] as String?;
              if (method == 'initialize') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {'sessionCapabilities': {'list': {}, 'resume': {}}},
                  },
                });
              } else if (method == 'session/list') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {'sessionId': 's-throttle', 'title': '节流会话', 'cwd': '/root'},
                    ],
                  },
                });
              } else if (method == 'session/resume' ||
                  method == 'session/load' ||
                  method == 'bridge/notify_config') {
                sock.emit({'jsonrpc': '2.0', 'id': id, 'result': {}});
              }
            },
          );
          return wsRef;
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      var notifyCount = 0;
      ctrl.addListener(() => notifyCount++);

      // 同一毫秒突发 25 个流式 chunk
      for (var i = 0; i < 25; i++) {
        wsRef.emit({
          'jsonrpc': '2.0',
          'method': 'session/update',
          'params': {
            'sessionId': 's-throttle',
            'update': {
              'sessionUpdate': 'agent_message_chunk',
              'content': {'type': 'text', 'text': 'a'},
            },
          },
        });
      }
      await Future<void>.delayed(const Duration(milliseconds: 60));

      // 合并后通知远少于 25 次，且 25 个字符一个不少
      expect(notifyCount, lessThan(6));
      expect(ctrl.activeMessages.last.text.length, 25);
      ctrl.dispose();
    });
  });

  group('v0.8.5 抽屉自由折叠、权威运行态对账与文件上传协议回归', () {
    test('Item 1 & 3: 有活跃任务的项目允许手动折叠，且桥接快照会清理残留进行中状态', () async {
      late _FakeWebSocket wsRef;
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:8795'),
        lastSessionId: 's-old',
        sessions: [
          SessionSummary(
            sessionId: 's-old',
            title: '旧会话',
            cwd: '/root/workspace/demo',
            updatedAt: DateTime(2026, 11, 29),
            runStatus: SessionRunStatus.running,
          ),
        ],
      );
      final ctrl = AppController(
        store: store,
        notifier: _FakeLocalNotifier(),
        connector: (uri, {required headers}) async {
          wsRef = _FakeWebSocket(
            onSend: (msg, sock) {
              final id = msg['id'];
              final method = msg['method'] as String?;
              if (method == 'initialize') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {
                      'sessionCapabilities': {'list': {}, 'resume': {}},
                    },
                  },
                });
              } else if (method == 'session/list') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {
                        'sessionId': 's-old',
                        'title': '旧会话',
                        'cwd': '/root/workspace/demo',
                        'runStatus': 'running',
                      },
                    ],
                  },
                });
              } else if (method == 'session/new') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': 's-brand-new'},
                });
              } else if (method == 'bridge/notify_config' ||
                  method == 'session/resume' ||
                  method == 'session/load') {
                sock.emit({'jsonrpc': '2.0', 'id': id, 'result': {}});
              }
            },
          );
          Future<void>.microtask(() {
            wsRef.emit({
              'type': 'connected',
              'clientId': 'c-status-sync',
              'runningSessionIds': ['s-old'],
              'pendingPermissionSessionIds': <String>[],
            });
          });
          return wsRef;
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 40));

      // 1) s-old 正在运行且默认展开，但手动点击折叠必须生效（不再锁死展开）
      final grp = ctrl.groupedSessions.single;
      expect(ctrl.sessionStatusOf('s-old'), SessionRunStatus.running);
      expect(ctrl.isProjectGroupExpanded(grp), isTrue);
      ctrl.toggleProjectGroupExpanded(grp.cwd);
      expect(ctrl.isProjectGroupExpanded(grp), isFalse);

      // 2) 服务端发来权威空快照：残留 _sendingSessionIds 与 sessions.runStatus 立即归零
      wsRef.emit({
        'type': 'bridge_session_status',
        'runningSessionIds': <String>[],
        'pendingPermissionSessionIds': <String>[],
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ctrl.sessionStatusOf('s-old'), SessionRunStatus.idle);
      expect(ctrl.isSessionSending('s-old'), isFalse);

      // 3) 新建会话在指定工作空间创建且状态严格为 idle
      await ctrl.createNewSession(cwd: '/root/workspace/custom-proj');
      expect(ctrl.activeSessionId, 's-brand-new');
      expect(ctrl.activeSession?.cwd, '/root/workspace/custom-proj');
      expect(ctrl.sessionStatusOf('s-brand-new'), SessionRunStatus.idle);
      ctrl.dispose();
    });

    test('Item 4: 文件附件按 ACP resource 块（text/blob）发送并兼容 SQLite 序列化', () async {
      final sentPrompts = <Map<String, dynamic>>[];
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:8795'),
        lastSessionId: 's-file',
        sessions: [
          SessionSummary(
            sessionId: 's-file',
            title: '文件上传会话',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
      );
      final ctrl = AppController(
        store: store,
        notifier: _FakeLocalNotifier(),
        connector: (uri, {required headers}) async {
          return _FakeWebSocket(
            onSend: (msg, sock) {
              final id = msg['id'];
              final method = msg['method'] as String?;
              if (method == 'initialize') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {'sessionCapabilities': {'list': {}, 'resume': {}}},
                  },
                });
              } else if (method == 'session/list') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {'sessionId': 's-file', 'title': '文件上传会话', 'cwd': '/root'},
                    ],
                  },
                });
              } else if (method == 'session/prompt') {
                sentPrompts.add(msg['params'] as Map<String, dynamic>);
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'stopReason': 'end_turn'},
                });
              } else if (method == 'bridge/notify_config' ||
                  method == 'session/resume' ||
                  method == 'session/load') {
                sock.emit({'jsonrpc': '2.0', 'id': id, 'result': {}});
              }
            },
          );
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      const textFile = ChatFileAttachment(
        name: 'notes.md',
        mimeType: 'text/markdown',
        sizeBytes: 12,
        textContent: '# Hello ACP\n',
      );
      const binFile = ChatFileAttachment(
        name: 'report.pdf',
        mimeType: 'application/pdf',
        sizeBytes: 4,
        base64Data: 'JVBERi0=',
      );

      await ctrl.sendMessage(
        '请分析这两个附件',
        files: const [textFile, binFile],
      );

      expect(sentPrompts.length, 1);
      final blocks = sentPrompts.single['prompt'] as List<dynamic>;
      expect(blocks.length, 3);
      expect((blocks[0] as Map)['type'], 'text');
      final resText = (blocks[1] as Map)['resource'] as Map;
      expect((blocks[1] as Map)['type'], 'resource');
      expect(resText['text'], '# Hello ACP\n');
      expect(resText['mimeType'], 'text/markdown');
      final resBin = (blocks[2] as Map)['resource'] as Map;
      expect((blocks[2] as Map)['type'], 'resource');
      expect(resBin['blob'], 'JVBERi0=');
      expect(resBin['mimeType'], 'application/pdf');

      // DB 往返保留文件元信息且不膨胀存储大正文
      final userMsg = ctrl.activeMessages.last;
      final restored = ChatMessage.fromDbMap(userMsg.toDbMap('s-file', 0));
      expect(restored.files.length, 2);
      expect(restored.files[0].name, 'notes.md');
      expect(restored.files[1].name, 'report.pdf');
      expect(restored.files[1].base64Data, isNull);
      ctrl.dispose();
    });
  });

  group('v0.8.6 审计缺口清零与开源标杆能力回归', () {
    test('user_message_chunk 历史回放还原用户图片与文件（text/blob）附件', () async {
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:8795'),
        lastSessionId: 's-replay',
        sessions: [
          SessionSummary(
            sessionId: 's-replay',
            title: '历史附件回放',
            cwd: '/root/workspace/agy-mobile',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
      );
      final ctrl = AppController(
        store: store,
        notifier: _FakeLocalNotifier(),
        connector: (uri, {required headers}) async {
          return _FakeWebSocket(
            onSend: (msg, sock) {
              final id = msg['id'];
              final method = msg['method'] as String?;
              if (method == 'initialize') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {
                      'loadSession': true,
                      'sessionCapabilities': {'list': {}, 'resume': {}, 'load': {}},
                    },
                  },
                });
              } else if (method == 'session/list') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {
                        'sessionId': 's-replay',
                        'title': '历史附件回放',
                        'cwd': '/root/workspace/agy-mobile',
                      },
                    ],
                  },
                });
              } else if (method == 'session/load') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'method': 'session/update',
                  'params': {
                    'sessionId': 's-replay',
                    'update': {
                      'sessionUpdate': 'user_message_chunk',
                      'content': {'type': 'text', 'text': '看图和文件'},
                    },
                  },
                });
                sock.emit({
                  'jsonrpc': '2.0',
                  'method': 'session/update',
                  'params': {
                    'sessionId': 's-replay',
                    'update': {
                      'sessionUpdate': 'user_message_chunk',
                      'content': {
                        'type': 'image',
                        'mimeType': 'image/png',
                        'data': 'iVBORw0KGgo=',
                        'name': 'shot.png',
                      },
                    },
                  },
                });
                sock.emit({
                  'jsonrpc': '2.0',
                  'method': 'session/update',
                  'params': {
                    'sessionId': 's-replay',
                    'update': {
                      'sessionUpdate': 'user_message_chunk',
                      'content': {
                        'type': 'resource',
                        'resource': {
                          'uri': 'file:///uploaded/app.log',
                          'mimeType': 'text/plain',
                          'text': 'hello log',
                        },
                      },
                    },
                  },
                });
                sock.emit({
                  'jsonrpc': '2.0',
                  'method': 'session/update',
                  'params': {
                    'sessionId': 's-replay',
                    'update': {
                      'sessionUpdate': 'user_message_chunk',
                      'content': {
                        'type': 'resource',
                        'resource': {
                          'uri': 'file:///uploaded/spec.pdf',
                          'mimeType': 'application/pdf',
                          'blob': 'JVBERi0=',
                        },
                      },
                    },
                  },
                });
                sock.emit({'jsonrpc': '2.0', 'id': id, 'result': {}});
              } else {
                sock.emit({'jsonrpc': '2.0', 'id': id, 'result': {}});
              }
            },
          );
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await ctrl.reloadSessionHistory('s-replay', true);

      expect(ctrl.activeMessages.length, 1);
      final u = ctrl.activeMessages.single;
      expect(u.role, ChatRole.user);
      expect(u.text, '看图和文件');
      expect(u.images.length, 1);
      expect(u.images.single.mimeType, 'image/png');
      expect(u.images.single.base64Data, 'iVBORw0KGgo=');
      expect(u.files.length, 2);
      expect(u.files[0].name, 'app.log');
      expect(u.files[0].textContent, 'hello log');
      expect(u.files[1].name, 'spec.pdf');
      expect(u.files[1].base64Data, 'JVBERi0=');
      ctrl.dispose();
    });

    test('一键配置串 agy://connect 与 JSON 双向编解码及非法输入拦截', () {
      const cfg = ServerConfig(
        name: '内网主控',
        scheme: 'ws',
        host: '100.64.0.1:8795',
        defaultCwd: '/root/workspace/agy-mobile',
      );
      final uriStr = encodeServerImportLink(cfg, 'tok-secret-demo');
      expect(uriStr.startsWith('agy://connect?'), isTrue);

      final parsedUri = parseServerImportLink(uriStr);
      expect(parsedUri, isNotNull);
      expect(parsedUri!.config.name, '内网主控');
      expect(parsedUri.config.scheme, 'ws');
      expect(parsedUri.config.host, '100.64.0.1:8795');
      expect(parsedUri.config.defaultCwd, '/root/workspace/agy-mobile');
      expect(parsedUri.token, 'tok-secret-demo');

      final parsedJson = parseServerImportLink(
        jsonEncode({
          'url': 'wss://demo.example.com:8795/acp',
          'name': '云端节点',
          'token': 'abc123',
          'cwd': '/srv/app',
        }),
      );
      expect(parsedJson, isNotNull);
      expect(parsedJson!.config.scheme, 'wss');
      expect(parsedJson.config.host, 'demo.example.com:8795/acp');
      expect(parsedJson.config.defaultCwd, '/srv/app');
      expect(parsedJson.token, 'abc123');

      expect(parseServerImportLink('not-a-valid-link'), isNull);
      expect(parseServerImportLink('https://example.com/foo'), isNull);
    });

    test('session/new 携带 additionalDirectories 且 session/close 清理会话列表', () async {
      final recordedNew = <Map<String, dynamic>>[];
      final recordedClose = <String>[];
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:8795'),
        lastSessionId: 's-keep',
        sessions: [
          SessionSummary(
            sessionId: 's-keep',
            title: '保留会话',
            cwd: '/root/workspace/agy-mobile',
            updatedAt: DateTime(2026, 11, 29, 10, 0),
          ),
          SessionSummary(
            sessionId: 's-bye',
            title: '待关闭会话',
            cwd: '/root/workspace/demo-service',
            updatedAt: DateTime(2026, 11, 29, 9, 0),
          ),
        ],
      );
      final ctrl = AppController(
        store: store,
        notifier: _FakeLocalNotifier(),
        connector: (uri, {required headers}) async {
          return _FakeWebSocket(
            onSend: (msg, sock) {
              final id = msg['id'];
              final method = msg['method'] as String?;
              final params = (msg['params'] as Map<String, dynamic>?) ?? const {};
              if (method == 'initialize') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {
                      'sessionCapabilities': {
                        'list': {},
                        'resume': {},
                        'close': {},
                        'additionalDirectories': {},
                      },
                    },
                  },
                });
              } else if (method == 'session/list') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {
                        'sessionId': 's-keep',
                        'title': '保留会话',
                        'cwd': '/root/workspace/agy-mobile',
                      },
                      {
                        'sessionId': 's-bye',
                        'title': '待关闭会话',
                        'cwd': '/root/workspace/demo-service',
                      },
                    ],
                  },
                });
              } else if (method == 'session/new') {
                recordedNew.add(params);
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': 's-multi-dir'},
                });
              } else if (method == 'session/close') {
                recordedClose.add(params['sessionId'].toString());
                sock.emit({'jsonrpc': '2.0', 'id': id, 'result': {}});
              } else {
                sock.emit({'jsonrpc': '2.0', 'id': id, 'result': {}});
              }
            },
          );
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      await ctrl.createNewSession(
        cwd: '/root/workspace/agy-mobile',
        additionalDirectories: const ['/root/workspace/agy-acp-bridge'],
      );
      expect(recordedNew.single['cwd'], '/root/workspace/agy-mobile');
      expect(
        recordedNew.single['additionalDirectories'],
        ['/root/workspace/agy-acp-bridge'],
      );
      expect(ctrl.activeSessionId, 's-multi-dir');

      await ctrl.closeSession('s-bye');
      expect(recordedClose, ['s-bye']);
      expect(ctrl.sessions.any((s) => s.sessionId == 's-bye'), isFalse);
      ctrl.dispose();
    });

    test('@ 文件路径模糊联想匹配与精准替换不误伤邮箱地址', () {
      const files = [
        'lib/main.dart',
        'lib/ui/chat_screen.dart',
        'lib/ui/widgets/composer_bar.dart',
        'pubspec.yaml',
      ];
      expect(matchAtFileSuggestions('请检查 @comp', files), [
        'lib/ui/widgets/composer_bar.dart',
      ]);
      // 邮箱中的 @ 不触发联想
      expect(matchAtFileSuggestions('发给 test@comp', files), isEmpty);
      expect(
        applyAtFileSuggestion('请检查 @comp', 'lib/ui/widgets/composer_bar.dart'),
        '请检查 @lib/ui/widgets/composer_bar.dart ',
      );
    });
  });

  group('v0.8.7 安全加固、关会话清库切换、附件总预算与光标 @ 联想回归', () {
    test('关闭当前活跃会话自动清库并完整切到下一会话（加载历史+刷新工作区索引）', () async {
      final resumedIds = <String>[];
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:8795'),
        lastSessionId: 's-cur',
        syncedUpdatedAt: {'s-cur': 1000, 's-next': 2000},
        sessions: [
          SessionSummary(
            sessionId: 's-cur',
            title: '当前要关的会话',
            cwd: '/root/workspace/proj-a',
            updatedAt: DateTime(2026, 11, 29, 12, 0),
          ),
          SessionSummary(
            sessionId: 's-next',
            title: '下一个保留会话',
            cwd: '/root/workspace/proj-b',
            updatedAt: DateTime(2026, 11, 29, 11, 0),
          ),
        ],
        messages: {
          's-cur': [
            ChatMessage(
              id: 'm-a',
              role: ChatRole.user,
              text: '旧消息 A',
              createdAt: DateTime(2026, 11, 29, 12, 0),
            ),
          ],
          's-next': [
            ChatMessage(
              id: 'm-b',
              role: ChatRole.user,
              text: '保留消息 B',
              createdAt: DateTime(2026, 11, 29, 11, 0),
            ),
          ],
        },
      );
      final ctrl = AppController(
        store: store,
        notifier: _FakeLocalNotifier(),
        connector: (uri, {required headers}) async {
          return _FakeWebSocket(
            onSend: (msg, sock) {
              final id = msg['id'];
              final method = msg['method'] as String?;
              final params = (msg['params'] as Map<String, dynamic>?) ?? const {};
              if (method == 'initialize') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {
                      'sessionCapabilities': {'list': {}, 'resume': {}, 'close': {}},
                    },
                  },
                });
              } else if (method == 'session/list') {
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {'sessionId': 's-cur', 'title': '当前要关的会话', 'cwd': '/root/workspace/proj-a'},
                      {'sessionId': 's-next', 'title': '下一个保留会话', 'cwd': '/root/workspace/proj-b'},
                    ],
                  },
                });
              } else if (method == 'session/resume') {
                resumedIds.add(params['sessionId'].toString());
                sock.emit({'jsonrpc': '2.0', 'id': id, 'result': {}});
              } else if (method == 'bridge/list_files') {
                final cwd = params['cwd']?.toString() ?? '';
                sock.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'cwd': cwd,
                    'files': cwd.contains('proj-b') ? ['b_main.dart'] : ['a_main.dart'],
                  },
                });
              } else {
                sock.emit({'jsonrpc': '2.0', 'id': id, 'result': {}});
              }
            },
          );
        },
      );

      await store.saveDraft('s-cur', '未发草稿');
      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(ctrl.activeSessionId, 's-cur');

      await ctrl.closeSession('s-cur');
      await Future<void>.delayed(const Duration(milliseconds: 40));

      // 已彻底清库，且自动切到 s-next 并加载了 s-next 的消息、resume 和工作区文件
      expect(await store.loadMessages('s-cur'), isEmpty);
      expect(await store.loadDraft('s-cur'), isEmpty);
      expect((await store.loadSyncedUpdatedAt()).containsKey('s-cur'), isFalse);
      expect(ctrl.activeSessionId, 's-next');
      expect(ctrl.activeMessages.single.text, '保留消息 B');
      expect(resumedIds.contains('s-next'), isTrue);
      expect(ctrl.workspaceFiles, ['b_main.dart']);
      ctrl.dispose();
    });

    test('待发图片与文件累计附件预算校验拦截 >5 个文件或 >10MB 负载', () {
      final sixFiles = List.generate(
        6,
        (i) => ChatFileAttachment(
          name: 'f$i.txt',
          mimeType: 'text/plain',
          sizeBytes: 100,
          textContent: 'ok',
        ),
      );
      expect(
        checkPendingAttachmentBudget(
          existingImages: const [],
          existingFiles: const [],
          addingFiles: sixFiles,
        ),
        contains('最多附加 5 个文件'),
      );

      const bigExisting = ChatFileAttachment(
        name: 'a.bin',
        mimeType: 'application/octet-stream',
        sizeBytes: 6 * 1024 * 1024,
        base64Data: 'AAAA',
      );
      const bigAdding = ChatFileAttachment(
        name: 'b.bin',
        mimeType: 'application/octet-stream',
        sizeBytes: 5 * 1024 * 1024,
        base64Data: 'BBBB',
      );
      expect(
        checkPendingAttachmentBudget(
          existingImages: const [],
          existingFiles: const [bigExisting],
          addingFiles: const [bigAdding],
        ),
        contains('超出单条消息 10MB 上限'),
      );

      expect(
        checkPendingAttachmentBudget(
          existingImages: const [],
          existingFiles: const [bigExisting],
          addingFiles: const [
            ChatFileAttachment(
              name: 'small.txt',
              mimeType: 'text/plain',
              sizeBytes: 1024,
              textContent: 'hi',
            ),
          ],
        ),
        isNull,
      );
    });

    test('光标中间位置 @ 联想提取与精准替换保留前后文及光标位置', () {
      const files = [
        'lib/core/native_bridge.dart',
        'lib/ui/chat_screen.dart',
      ];
      const text = '请帮我核查 @nat 以及后面的逻辑';
      const cursor = 10; // 紧跟在 "@nat" 之后
      expect(extractAtQuery(text, cursorOffset: cursor), 'nat');
      expect(
        matchAtFileSuggestions(text, files, cursorOffset: cursor),
        ['lib/core/native_bridge.dart'],
      );
      final res = applyAtFileSuggestionWithCursor(
        text,
        'lib/core/native_bridge.dart',
        cursorOffset: cursor,
      );
      expect(res.text, '请帮我核查 @lib/core/native_bridge.dart  以及后面的逻辑');
      expect(
        res.text.substring(0, res.cursorOffset),
        '请帮我核查 @lib/core/native_bridge.dart ',
      );
    });
  });

  group('v0.9.0 ACP 协议补齐、Elicitation、软免审、插话、结构化工具与官方配额回归', () {
    test('session_info_update / config_option_update / usage_update / plan 全量通知解析', () async {
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        lastSessionId: 'sess-1',
        sessions: [
          SessionSummary(
            sessionId: 'sess-1',
            title: '新对话',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
      );
      late _FakeWebSocket fakeWs;
      final ctrl = AppController(
        store: store,
        connector: (uri, {required headers}) async {
          fakeWs = _FakeWebSocket(
            onSend: (msg, ws) {
              final method = msg['method'] as String?;
              final id = msg['id'];
              if (method == 'initialize') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'protocolVersion': 1,
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {
                      'sessionCapabilities': {'resume': {}, 'list': {}},
                    },
                  },
                });
              } else if (method == 'session/list') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {'sessionId': 'sess-1', 'title': '新对话', 'cwd': '/root'},
                    ],
                  },
                });
              } else if (method == 'session/resume' || method == 'session/load') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': 'sess-1'},
                });
              }
            },
          );
          return fakeWs;
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      // 1) session_info_update 实时更新会话标题
      fakeWs.emit({
        'jsonrpc': '2.0',
        'method': 'session/update',
        'params': {
          'sessionId': 'sess-1',
          'update': {
            'sessionUpdate': 'session_info_update',
            'title': '自动生成的新标题',
          },
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(ctrl.activeSession?.title, '自动生成的新标题');

      // 2) config_option_update 切到无思考档位模型后自动清空思考深度
      fakeWs.emit({
        'jsonrpc': '2.0',
        'method': 'session/update',
        'params': {
          'sessionId': 'sess-1',
          'update': {
            'sessionUpdate': 'config_option_update',
            'configOptions': [
              {
                'id': 'model',
                'category': 'model',
                'currentValue': 'gemini-4-neon',
                'options': [
                  {'value': 'gemini-4-neon', 'name': 'Neon'},
                  {'value': 'orchestrator', 'name': 'Orchestrator'},
                ],
              },
              {
                'id': 'thought_level',
                'category': 'thought_level',
                'currentValue': 'xhigh',
                'options': [
                  {'value': 'high', 'name': 'High'},
                  {'value': 'xhigh', 'name': 'XHigh'},
                ],
              },
            ],
          },
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(ctrl.currentModelId, 'gemini-4-neon');
      expect(ctrl.currentThoughtLevel, 'xhigh');
      expect(ctrl.availableThoughtLevels.length, 2);

      fakeWs.emit({
        'jsonrpc': '2.0',
        'method': 'session/update',
        'params': {
          'sessionId': 'sess-1',
          'update': {
            'sessionUpdate': 'config_option_update',
            'configOptions': [
              {
                'id': 'model',
                'category': 'model',
                'currentValue': 'orchestrator',
                'options': [
                  {'value': 'gemini-4-neon', 'name': 'Neon'},
                  {'value': 'orchestrator', 'name': 'Orchestrator'},
                ],
              },
            ],
          },
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(ctrl.currentModelId, 'orchestrator');
      expect(ctrl.availableThoughtLevels, isEmpty);
      expect(ctrl.currentThoughtLevel, isNull);

      // 3) usage_update 实时刷新上下文占用
      fakeWs.emit({
        'jsonrpc': '2.0',
        'method': 'session/update',
        'params': {
          'sessionId': 'sess-1',
          'update': {
            'sessionUpdate': 'usage_update',
            'used': 245000,
            'size': 1000000,
          },
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(ctrl.activeContextTokens, 245000);
      expect(ctrl.activeContextLimit, 1000000);

      // 4) plan 实时更新任务清单
      fakeWs.emit({
        'jsonrpc': '2.0',
        'method': 'session/update',
        'params': {
          'sessionId': 'sess-1',
          'update': {
            'sessionUpdate': 'plan',
            'entries': [
              {'content': '分析协议', 'status': 'completed'},
              {'content': '补全测试', 'status': 'in_progress'},
            ],
          },
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(ctrl.activePlanSteps.length, 2);
      expect(ctrl.activePlanSteps.first.isCompleted, isTrue);
      expect(ctrl.activePlanSteps.last.isInProgress, isTrue);
      ctrl.dispose();
    });

    test('session/load 200ms 非阻塞尾包吸收窗捕获晚到历史片段并自动落盘', () async {
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        lastSessionId: 'sess-1',
        sessions: [
          SessionSummary(
            sessionId: 'sess-1',
            title: '尾包测试',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
      );
      final ctrl = AppController(
        store: store,
        connector: (uri, {required headers}) async {
          return _FakeWebSocket(
            onSend: (msg, ws) {
              final method = msg['method'] as String?;
              final id = msg['id'];
              if (method == 'initialize') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'protocolVersion': 1,
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {'loadSession': true},
                  },
                });
              } else if (method == 'session/list') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {'sessionId': 'sess-1', 'title': '尾包测试', 'cwd': '/root'},
                    ],
                  },
                });
              } else if (method == 'session/load') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'method': 'session/update',
                  'params': {
                    'sessionId': 'sess-1',
                    'update': {
                      'sessionUpdate': 'agent_message_chunk',
                      'content': {'type': 'text', 'text': '前半段历史'},
                    },
                  },
                });
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': 'sess-1'},
                });
                // 模拟 session/load 回包 40ms 后才到达的尾包历史
                Future<void>.delayed(const Duration(milliseconds: 40), () {
                  ws.emit({
                    'jsonrpc': '2.0',
                    'method': 'session/update',
                    'params': {
                      'sessionId': 'sess-1',
                      'update': {
                        'sessionUpdate': 'agent_message_chunk',
                        'content': {'type': 'text', 'text': '晚到的尾包'},
                      },
                    },
                  });
                });
              }
            },
          );
        },
      );
      ctrl.loadReplayQuietPeriod = const Duration(milliseconds: 120);

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 220));

      final saved = await store.loadMessages('sess-1');
      expect(saved.map((m) => m.text).join(), contains('前半段历史'));
      expect(saved.map((m) => m.text).join(), contains('晚到的尾包'));
      expect(ctrl.activeMessages.every((m) => !m.isStreaming), isTrue);
      ctrl.dispose();
    });

    test('会话级流层软免审自动放行普通工具 allow_once 但严守不误放行 interaction_ 选择题', () async {
      final sentReplies = <Map<String, dynamic>>[];
      late _FakeWebSocket fakeWs;
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        lastSessionId: 'sess-1',
        sessions: [
          SessionSummary(
            sessionId: 'sess-1',
            title: '免审测试',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
      );
      final ctrl = AppController(
        store: store,
        connector: (uri, {required headers}) async {
          fakeWs = _FakeWebSocket(
            onSend: (msg, ws) {
              final method = msg['method'] as String?;
              final id = msg['id'];
              if (method == null && id != null) {
                sentReplies.add(msg);
                return;
              }
              if (method == 'initialize') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'protocolVersion': 1,
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {
                      'sessionCapabilities': {'resume': {}, 'list': {}},
                    },
                  },
                });
              } else if (method == 'session/list') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {'sessionId': 'sess-1', 'title': '免审测试', 'cwd': '/root'},
                    ],
                  },
                });
              } else if (method == 'session/resume' || method == 'session/load') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': 'sess-1'},
                });
              }
            },
          );
          return fakeWs;
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      ctrl.toggleSessionAutoApprove();
      expect(ctrl.activeSessionAutoApprove, isTrue);

      // 1) 普通工具审批 -> 自动回 allow_once，不入队列
      fakeWs.emit({
        'jsonrpc': '2.0',
        'id': 8801,
        'method': 'session/request_permission',
        'params': {
          'sessionId': 'sess-1',
          'toolCall': {'toolCallId': 'tc-shell-1', 'title': '运行测试'},
          'options': [
            {'optionId': 'opt_allow', 'name': 'Allow', 'kind': 'allow_once'},
            {'optionId': 'opt_deny', 'name': 'Deny', 'kind': 'reject_once'},
          ],
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(ctrl.currentPermission, isNull);
      expect(sentReplies.single['id'], 8801);
      expect(
        (sentReplies.single['result'] as Map)['outcome'],
        {'outcome': 'selected', 'optionId': 'opt_allow'},
      );

      // 2) interaction_ 选择题 -> 绝不自动放行，必须留给用户手动选择
      fakeWs.emit({
        'jsonrpc': '2.0',
        'id': 8802,
        'method': 'session/request_permission',
        'params': {
          'sessionId': 'sess-1',
          'toolCall': {'toolCallId': 'interaction_q1', 'title': '选择部署环境'},
          'options': [
            {'optionId': 'staging', 'name': '测试环境', 'kind': 'allow_once'},
            {'optionId': 'prod', 'name': '生产环境', 'kind': 'allow_once'},
          ],
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(ctrl.currentPermission, isNotNull);
      expect(ctrl.currentPermission!.isUserQuestion, isTrue);
      expect(sentReplies.length, 1);
      ctrl.dispose();
    });

    test('Elicitation 问答表单解析与回传 + 结构化工具提取 + 斜杠正文联想 + 运行中插话 + 官方配额', () async {
      // 1) 结构化工具详情解析
      final shell = extractStructuredToolDetail({
        'name': 'run_command',
        'kind': 'execute',
        'rawInput': {'CommandLine': 'flutter test'},
        'rawOutput': {'exit_code': 0, 'output': 'All tests passed'},
      });
      expect(shell?.type, ToolDetailType.shell);
      expect(shell?.command, 'flutter test');
      expect(shell?.exitCode, 0);

      final read = extractStructuredToolDetail({
        'name': 'read_file',
        'kind': 'read',
        'rawInput': {'Path': '/root/a.dart', 'StartLine': 10, 'EndLine': 50},
      });
      expect(read?.type, ToolDetailType.read);
      expect(read?.startLine, 10);
      expect(read?.endLine, 50);

      final mcp = extractStructuredToolDetail({'name': 'mcp_kb_bm_search'});
      expect(mcp?.type, ToolDetailType.mcp);
      expect(mcp?.mcpServer, 'kb');
      expect(mcp?.mcpTool, 'bm_search');

      // 2) 内置命令 vs 技能分类与正文空格后 / 替换
      const cmds = [
        SlashCommandOption(name: 'plan', description: '规划'),
        SlashCommandOption(name: 'delivery-gate', description: '质检技能'),
      ];
      expect(cmds[0].isBuiltIn, isTrue);
      expect(cmds[1].isBuiltIn, isFalse);
      final slashHits = matchSlashSuggestions(
        '请帮我跑一下 /del',
        cmds,
        cursorOffset: '请帮我跑一下 /del'.length,
      );
      expect(slashHits.map((e) => e.name).toList(), ['delivery-gate']);
      final applied = applySlashSuggestionWithCursor(
        '请帮我跑一下 /del 检查代码',
        'delivery-gate',
        cursorOffset: '请帮我跑一下 /del'.length,
      );
      expect(applied.text, '请帮我跑一下 /delivery-gate  检查代码');

      // 3) Elicitation 表单解析、回传 + 运行中插话 + bridge/quota
      final sentFrames = <Map<String, dynamic>>[];
      late _FakeWebSocket fakeWs;
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        lastSessionId: 'sess-1',
        sessions: [
          SessionSummary(
            sessionId: 'sess-1',
            title: '交互测试',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
      );
      final ctrl = AppController(
        store: store,
        connector: (uri, {required headers}) async {
          fakeWs = _FakeWebSocket(
            onSend: (msg, ws) {
              sentFrames.add(msg);
              final method = msg['method'] as String?;
              final id = msg['id'];
              if (method == 'initialize') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'protocolVersion': 1,
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {
                      'sessionCapabilities': {'resume': {}, 'list': {}},
                    },
                  },
                });
              } else if (method == 'session/list') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {'sessionId': 'sess-1', 'title': '交互测试', 'cwd': '/root'},
                    ],
                  },
                });
              } else if (method == 'session/resume' || method == 'session/load') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'sessionId': 'sess-1'},
                });
              } else if (method == 'bridge/quota') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'items': [
                      {
                        'pool': 'Gemini Models',
                        'window': 'Five Hour Limit Remaining',
                        'remainingPct': 96,
                        'resetAt': '2026-11-29T21:17:23.000Z',
                      },
                    ],
                    'fetchedAt': '2026-11-29T17:00:00.000Z',
                    'cached': false,
                  },
                });
              } else if (method == 'session/prompt') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {'stopReason': 'end_turn'},
                });
              }
            },
          );
          return fakeWs;
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      // Elicitation 请求 -> 提交答案
      fakeWs.emit({
        'jsonrpc': '2.0',
        'id': 9901,
        'method': 'elicitation/create',
        'params': {
          'sessionId': 'sess-1',
          'message': '请选择目标方案',
          'requestedSchema': {
            'type': 'object',
            'required': ['plan'],
            'properties': {
              'plan': {
                'title': '方案',
                'oneOf': [
                  {'const': 'a', 'title': '方案 A'},
                  {'const': 'b', 'title': '方案 B'},
                ],
              },
            },
          },
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(ctrl.currentElicitation, isNotNull);
      expect(ctrl.currentElicitation!.fields.single.options.length, 2);
      ctrl.answerElicitation(ctrl.currentElicitation!, {'plan': 'a'});
      expect(ctrl.currentElicitation, isNull);
      final elReply = sentFrames.lastWhere((m) => m['id'] == 9901);
      expect((elReply['result'] as Map)['action'], 'accept');
      expect((elReply['result'] as Map)['content'], {'plan': 'a'});

      // 运行中直接插话（不入队列）
      ctrl.isSending = true;
      await ctrl.steerActiveTurn('改用方案 B');
      expect(ctrl.queuedPrompts, isEmpty);
      expect(
        sentFrames.any((m) => m['method'] == 'session/prompt'),
        isTrue,
      );

      // 按需查询官方配额
      await ctrl.loadAccountQuota(force: true);
      expect(ctrl.accountQuota?.items.length, 1);
      expect(ctrl.accountQuota?.items.single.remainingPct, 96);
      ctrl.dispose();
    });
  });

  group('v0.10.0 时间线保序块、轮次指标、完整工具输出、DiffStat 与本地别名归档', () {
    test('ChatMessage.toDbMap / fromDbMap 兼容旧记录并完整往返 blocks 与轮次元数据', () {
      // 1) 旧 SQLite 记录（images_json 无 _meta）向后兼容
      final legacy = ChatMessage.fromDbMap({
        'id': 'm-legacy',
        'role': 'assistant',
        'text': '旧消息',
        'thinking': '',
        'tool_calls_json': '[]',
        'images_json': '[]',
        'created_at': 1700000000000,
      });
      expect(legacy.blocks, isEmpty);
      expect(legacy.turnDurationMs, isNull);
      expect(legacy.thinkingDurationMs, isNull);
      expect(legacy.modelName, isNull);
      expect(legacy.turnInputTokens, isNull);
      expect(legacy.turnTotalTokens, isNull);
      expect(legacy.isCompaction, isFalse);

      // 2) 新记录完整往返
      final rich = ChatMessage(
        id: 'm-rich',
        role: ChatRole.assistant,
        text: '正文一正文二',
        thinking: '先检查日志',
        toolCalls: const [
          ToolCallItem(toolCallId: 'tc-1', title: '执行命令', status: 'completed'),
        ],
        createdAt: DateTime.fromMillisecondsSinceEpoch(1700000001000),
        blocks: const [
          MessageBlock(kind: MessageBlockKind.thinking, text: '先检查日志'),
          MessageBlock(kind: MessageBlockKind.text, text: '正文一'),
          MessageBlock(kind: MessageBlockKind.toolCall, toolCallId: 'tc-1'),
          MessageBlock(kind: MessageBlockKind.text, text: '正文二'),
          MessageBlock(kind: MessageBlockKind.compaction, text: '已压缩上下文'),
        ],
        turnDurationMs: 18200,
        thinkingDurationMs: 5400,
        modelName: 'Gemini 4 Neon (High)',
        turnInputTokens: 1200,
        turnOutputTokens: 450,
        turnCacheReadTokens: 800,
        isCompaction: true,
      );
      final restored = ChatMessage.fromDbMap(rich.toDbMap('sess-1', 0));
      expect(restored.blocks.length, 5);
      expect(restored.blocks[0].kind, MessageBlockKind.thinking);
      expect(restored.blocks[1].text, '正文一');
      expect(restored.blocks[2].kind, MessageBlockKind.toolCall);
      expect(restored.blocks[2].toolCallId, 'tc-1');
      expect(restored.blocks[3].text, '正文二');
      expect(restored.blocks[4].kind, MessageBlockKind.compaction);
      expect(restored.turnDurationMs, 18200);
      expect(restored.thinkingDurationMs, 5400);
      expect(restored.modelName, 'Gemini 4 Neon (High)');
      expect(restored.turnInputTokens, 1200);
      expect(restored.turnOutputTokens, 450);
      expect(restored.turnCacheReadTokens, 800);
      expect(restored.turnTotalTokens, 2450);
      expect(restored.isCompaction, isTrue);
    });

    test('流式块保序聚合、思考/轮次耗时、模型名、usage_update 增量与上下文压缩', () async {
      late _FakeWebSocket fakeWs;
      var promptCount = 0;
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        lastSessionId: 'sess-1',
        sessions: [
          SessionSummary(
            sessionId: 'sess-1',
            title: '保序测试',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
      );
      final ctrl = AppController(
        store: store,
        connector: (uri, {required headers}) async {
          fakeWs = _FakeWebSocket(
            onSend: (msg, ws) {
              final method = msg['method'] as String?;
              final id = msg['id'];
              if (method == 'initialize') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'protocolVersion': 1,
                    'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                    'agentCapabilities': {
                      'sessionCapabilities': {'resume': {}, 'list': {}},
                    },
                  },
                });
              } else if (method == 'session/list') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessions': [
                      {'sessionId': 'sess-1', 'title': '保序测试', 'cwd': '/root'},
                    ],
                  },
                });
              } else if (method == 'session/resume' || method == 'session/load') {
                ws.emit({
                  'jsonrpc': '2.0',
                  'id': id,
                  'result': {
                    'sessionId': 'sess-1',
                    'models': {
                      'currentModelId': 'gemini-4-neon-high',
                      'availableModels': [
                        {
                          'modelId': 'gemini-4-neon-high',
                          'name': 'Gemini 4 Neon (High)',
                        },
                      ],
                    },
                  },
                });
              } else if (method == 'session/prompt') {
                promptCount++;
                final currentPrompt = promptCount;
                unawaited(() async {
                  if (currentPrompt == 1) {
                    ws.emit({
                      'jsonrpc': '2.0',
                      'method': 'session/update',
                      'params': {
                        'sessionId': 'sess-1',
                        'update': {
                          'sessionUpdate': 'agent_thought_chunk',
                          'content': {'type': 'text', 'text': '思考中…'},
                        },
                      },
                    });
                    await Future<void>.delayed(const Duration(milliseconds: 25));
                    ws.emit({
                      'jsonrpc': '2.0',
                      'method': 'session/update',
                      'params': {
                        'sessionId': 'sess-1',
                        'update': {
                          'sessionUpdate': 'agent_message_chunk',
                          'content': {'type': 'text', 'text': '先读文件：'},
                        },
                      },
                    });
                    ws.emit({
                      'jsonrpc': '2.0',
                      'method': 'session/update',
                      'params': {
                        'sessionId': 'sess-1',
                        'update': {
                          'sessionUpdate': 'tool_call',
                          'toolCallId': 'tc-a',
                          'title': '读取 README',
                          'status': 'in_progress',
                        },
                      },
                    });
                    ws.emit({
                      'jsonrpc': '2.0',
                      'method': 'session/update',
                      'params': {
                        'sessionId': 'sess-1',
                        'update': {
                          'sessionUpdate': 'tool_call_update',
                          'toolCallId': 'tc-a',
                          'status': 'completed',
                        },
                      },
                    });
                    ws.emit({
                      'jsonrpc': '2.0',
                      'method': 'session/update',
                      'params': {
                        'sessionId': 'sess-1',
                        'update': {
                          'sessionUpdate': 'agent_message_chunk',
                          'content': {'type': 'text', 'text': '已完成读取。'},
                        },
                      },
                    });
                    ws.emit({
                      'jsonrpc': '2.0',
                      'method': 'session/update',
                      'params': {
                        'sessionId': 'sess-1',
                        'update': {
                          'sessionUpdate': 'usage_update',
                          'used': 1500,
                          'size': 1000000,
                          'inputTokens': 1000,
                          'outputTokens': 200,
                          'cacheReadTokens': 300,
                        },
                      },
                    });
                  } else {
                    ws.emit({
                      'jsonrpc': '2.0',
                      'method': 'session/update',
                      'params': {
                        'sessionId': 'sess-1',
                        'update': {
                          'sessionUpdate': 'agent_message_chunk',
                          'content': {'type': 'text', 'text': '第二轮完成'},
                        },
                      },
                    });
                    ws.emit({
                      'jsonrpc': '2.0',
                      'method': 'session/update',
                      'params': {
                        'sessionId': 'sess-1',
                        'update': {
                          'sessionUpdate': 'usage_update',
                          'used': 2100,
                          'size': 1000000,
                          'inputTokens': 1400,
                          'outputTokens': 350,
                          'cacheReadTokens': 450,
                        },
                      },
                    });
                  }
                  ws.emit({
                    'jsonrpc': '2.0',
                    'id': id,
                    'result': {'stopReason': 'end_turn'},
                  });
                }());
              }
            },
          );
          return fakeWs;
        },
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      // 第一轮：验证块顺序 thinking -> text -> toolCall -> text 及耗时/Token
      await ctrl.sendMessage('第一问');
      final m1 = ctrl.activeMessages.last;
      expect(m1.role, ChatRole.assistant);
      expect(m1.blocks.map((b) => b.kind).toList(), [
        MessageBlockKind.thinking,
        MessageBlockKind.text,
        MessageBlockKind.toolCall,
        MessageBlockKind.text,
      ]);
      expect(m1.blocks[1].text, '先读文件：');
      expect(m1.blocks[2].toolCallId, 'tc-a');
      expect(m1.blocks[3].text, '已完成读取。');
      expect(m1.thinkingDurationMs, isNotNull);
      expect(m1.thinkingDurationMs!, greaterThanOrEqualTo(15));
      expect(m1.turnDurationMs, isNotNull);
      expect(m1.turnDurationMs!, greaterThanOrEqualTo(15));
      expect(m1.modelName, 'Gemini 4 Neon (High)');
      expect(m1.turnInputTokens, 1000);
      expect(m1.turnOutputTokens, 200);
      expect(m1.turnCacheReadTokens, 300);

      // 第二轮：累计 usage_update 自动求差为增量
      await ctrl.sendMessage('第二问');
      final m2 = ctrl.activeMessages.last;
      expect(m2.turnInputTokens, 400);
      expect(m2.turnOutputTokens, 150);
      expect(m2.turnCacheReadTokens, 150);

      // 上下文压缩通知插入 compaction 消息
      fakeWs.emit({
        'jsonrpc': '2.0',
        'method': 'session/update',
        'params': {
          'sessionId': 'sess-1',
          'update': {
            'sessionUpdate': 'session_compacted',
            'summary': '已压缩早期对话上下文',
          },
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(ctrl.activeMessages.last.isCompaction, isTrue);
      expect(ctrl.activeMessages.last.text, '已压缩早期对话上下文');

      // 多条待审批权限队列（当前会话优先 + 逐条消化）
      fakeWs.emit({
        'jsonrpc': '2.0',
        'id': 701,
        'method': 'session/request_permission',
        'params': {
          'sessionId': 'sess-other',
          'toolCall': {'toolCallId': 't1', 'title': '其他会话审批'},
          'options': [
            {'optionId': 'allow_once', 'name': '允许', 'kind': 'allow_once'},
          ],
        },
      });
      fakeWs.emit({
        'jsonrpc': '2.0',
        'id': 702,
        'method': 'session/request_permission',
        'params': {
          'sessionId': 'sess-1',
          'toolCall': {'toolCallId': 't2', 'title': '当前会话审批1'},
          'options': [
            {'optionId': 'allow_once', 'name': '允许', 'kind': 'allow_once'},
          ],
        },
      });
      fakeWs.emit({
        'jsonrpc': '2.0',
        'id': 703,
        'method': 'session/request_permission',
        'params': {
          'sessionId': 'sess-1',
          'toolCall': {'toolCallId': 't3', 'title': '当前会话审批2'},
          'options': [
            {'optionId': 'allow_once', 'name': '允许', 'kind': 'allow_once'},
          ],
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(ctrl.pendingPermissions.length, 3);
      expect(ctrl.pendingPermissions.first.rpcId, 702);
      expect(ctrl.currentPermission?.rpcId, 702);
      ctrl.answerPermission(ctrl.pendingPermissions.first, optionId: 'allow_once');
      expect(ctrl.pendingPermissions.length, 2);
      expect(ctrl.pendingPermissions.first.rpcId, 703);

      ctrl.dispose();
    });

    test('extractStructuredToolDetail 完整输出、DiffStat 与 parseFriendlyConnectionError', () {
      // 1) 超过 600 字的命令输出保留 fullOutput (<=8000) 及 rawInput/rawOutput JSON
      final longOut = List.generate(120, (i) => 'line-$i-output-text').join('\n');
      final detail = extractStructuredToolDetail({
        'name': 'run_command',
        'kind': 'execute',
        'rawInput': {'CommandLine': 'flutter analyze'},
        'rawOutput': {'exit_code': 0, 'output': longOut},
      });
      expect(detail?.fullOutput?.length, greaterThan(1000));
      expect(detail?.rawInputJson, contains('flutter analyze'));
      expect(detail?.rawOutputJson, contains('exit_code'));

      // 2) 增量 update 未带 rawInput 时保留先前的 rawInputJson
      final updated = extractStructuredToolDetail(
        {
          'toolCallId': 'tc-1',
          'rawOutput': {'exit_code': 1, 'output': 'failed'},
        },
        previous: detail,
      );
      expect(updated?.command, 'flutter analyze');
      expect(updated?.exitCode, 1);
      expect(updated?.rawInputJson, contains('flutter analyze'));

      // 3) computeDiffStat & aggregateDiffStat
      final s1 = computeDiffStat('a\nb\nc\n', 'a\nx\ny\nc\n');
      expect(s1.added, 2);
      expect(s1.removed, 1);
      final agg = aggregateDiffStat(const [
        FileDiffItem(path: 'a.dart', oldText: '1\n2', newText: '1\n2\n3'),
        FileDiffItem(path: 'b.dart', oldText: 'x\ny', newText: 'x'),
      ]);
      expect(agg.added, 1);
      expect(agg.removed, 1);

      // 4) parseFriendlyConnectionError 精确分流 4 类错误
      expect(
        parseFriendlyConnectionError('WebSocketException: HTTP status code: 401 Unauthorized').title,
        contains('401'),
      );
      expect(
        parseFriendlyConnectionError('bridge_restarted while attaching').title,
        contains('重启'),
      );
      expect(
        parseFriendlyConnectionError('SocketException: OS Error: Connection refused, port = 8795').title,
        contains('离线'),
      );
      expect(
        parseFriendlyConnectionError('SocketException: Network is unreachable (Tailscale)').title,
        contains('Tailscale'),
      );
    });

    test('会话本地重命名与归档按 serverId 隔离且不调用 session/close', () async {
      final sentMethods = <String>[];
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '127.0.0.1:9999'),
        lastSessionId: 'sess-1',
        sessions: [
          SessionSummary(
            sessionId: 'sess-1',
            title: '原始标题一',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 29),
          ),
        ],
      );
      await store.saveSessionAliases({'sess-1': '备用服别名'}, serverId: 'srv-b');
      await store.saveArchivedSessionIds({'sess-1'}, serverId: 'srv-b');
      expect(await store.loadSessionAliases(serverId: 'default'), isEmpty);
      expect(await store.loadArchivedSessionIds(serverId: 'default'), isEmpty);

      final ctrl = AppController(
        store: store,
        connector: (uri, {required headers}) async => _FakeWebSocket(
          onSend: (msg, ws) {
            final method = msg['method'] as String?;
            if (method != null) sentMethods.add(method);
            final id = msg['id'];
            if (method == 'initialize') {
              ws.emit({
                'jsonrpc': '2.0',
                'id': id,
                'result': {
                  'protocolVersion': 1,
                  'agentInfo': {'name': 'Agy', 'version': '1.5.20'},
                  'agentCapabilities': {
                    'sessionCapabilities': {'resume': {}, 'list': {}},
                  },
                },
              });
            } else if (method == 'session/list') {
              ws.emit({
                'jsonrpc': '2.0',
                'id': id,
                'result': {
                  'sessions': [
                    {'sessionId': 'sess-1', 'title': '原始标题一', 'cwd': '/root'},
                  ],
                },
              });
            } else if (method == 'session/resume' || method == 'session/load') {
              ws.emit({
                'jsonrpc': '2.0',
                'id': id,
                'result': {'sessionId': 'sess-1'},
              });
            }
          },
        ),
      );

      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final sum = ctrl.sessions.first;
      expect(ctrl.displayTitleFor(sum), '原始标题一');

      await ctrl.renameSessionAlias('sess-1', '移动端调试');
      expect(ctrl.sessionAliases['sess-1'], '移动端调试');
      expect(ctrl.displayTitleFor(sum), '移动端调试');
      expect(ctrl.sessionTitleFor('sess-1'), '移动端调试');

      await ctrl.renameSessionAlias('sess-1', '   ');
      expect(ctrl.displayTitleFor(sum), '原始标题一');

      expect(ctrl.isSessionArchived('sess-1'), isFalse);
      await ctrl.toggleArchiveSession('sess-1');
      expect(ctrl.isSessionArchived('sess-1'), isTrue);
      expect(ctrl.archivedSessionIds, contains('sess-1'));
      expect(sentMethods.contains('session/close'), isFalse);

      await ctrl.toggleArchiveSession('sess-1');
      expect(ctrl.isSessionArchived('sess-1'), isFalse);
      ctrl.dispose();
    });

    test('switchServer 与 deleteServerProfile 严格隔离并复位 sessionAliases 与 archivedSessionIds', () async {
      final store = MemoryLocalStore(
        serverProfiles: const [
          ServerProfile(id: 'srv-a', config: ServerConfig(name: '服 A')),
          ServerProfile(id: 'srv-b', config: ServerConfig(name: '服 B')),
        ],
        activeServerId: 'srv-a',
      );
      await store.saveSessionAliases({'sess-1': 'A服别名'}, serverId: 'srv-a');
      await store.saveArchivedSessionIds({'sess-1'}, serverId: 'srv-a');
      await store.saveSessionAliases({'sess-2': 'B服别名'}, serverId: 'srv-b');

      final ctrl = AppController(store: store);
      await ctrl.bootstrap();
      expect(ctrl.sessionAliases, {'sess-1': 'A服别名'});
      expect(ctrl.archivedSessionIds, {'sess-1'});

      // 切到服 B：必须加载 B 服别名/归档，绝不把 A 服状态带入 B 服
      await ctrl.switchServer('srv-b');
      expect(ctrl.sessionAliases, {'sess-2': 'B服别名'});
      expect(ctrl.archivedSessionIds, isEmpty);
      await ctrl.toggleArchiveSession('sess-2');
      expect(await store.loadArchivedSessionIds(serverId: 'srv-b'), {'sess-2'});
      expect(await store.loadArchivedSessionIds(serverId: 'srv-a'), {'sess-1'});

      // 删空所有服务器档案：内存态必须彻底归零
      await ctrl.deleteServerProfile('srv-a');
      await ctrl.deleteServerProfile('srv-b');
      expect(ctrl.sessionAliases, isEmpty);
      expect(ctrl.archivedSessionIds, isEmpty);
      ctrl.dispose();
    });
  });
}

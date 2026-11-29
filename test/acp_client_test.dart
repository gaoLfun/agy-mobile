import 'dart:async';
import 'dart:convert';

import 'package:agy_mobile/core/acp_client.dart';
import 'package:agy_mobile/core/acp_models.dart';
import 'package:agy_mobile/core/app_controller.dart';
import 'package:agy_mobile/core/local_store.dart';
import 'package:agy_mobile/core/ws_transport.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeWebSocket implements AcpWebSocket {
  final StreamController<String> _incoming = StreamController<String>();
  final List<Map<String, dynamic>> sent = [];
  final void Function(Map<String, dynamic> msg, _FakeWebSocket ws)? onSend;
  bool closed = false;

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
}

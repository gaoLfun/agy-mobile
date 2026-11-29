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
}

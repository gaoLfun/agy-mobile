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
        ],
      });
      expect(meta.modelConfigOptionId, 'model');
      expect(meta.currentModelId, 'gemini-4-neon');
      expect(meta.models.length, 2);
      expect(meta.modes.length, 2);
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
  });
}

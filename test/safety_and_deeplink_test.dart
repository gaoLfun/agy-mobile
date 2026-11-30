/// 客户端安全护栏、深链路由、本地通知载荷与后台宽限原生桥接回归测试。
library;

import 'dart:async';
import 'dart:convert';

import 'package:agy_mobile/core/acp_models.dart';
import 'package:agy_mobile/core/app_controller.dart';
import 'package:agy_mobile/core/memory_local_store.dart';
import 'package:agy_mobile/core/native_bridge.dart';
import 'package:agy_mobile/core/ws_transport.dart';
import 'package:agy_mobile/ui/theme.dart';
import 'package:agy_mobile/ui/widgets/permission_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'ui_test_helpers.dart';

PermissionRequestItem _makePerm({
  String title = '执行终端命令',
  required String detail,
  String toolCallId = '',
}) {
  return PermissionRequestItem(
    rpcId: 1,
    sessionId: 'sess-test',
    title: title,
    detail: detail,
    toolCallId: toolCallId,
    options: const [
      PermissionOptionItem(
        optionId: 'allow_once',
        name: 'Allow once',
        kind: 'allow_once',
      ),
      PermissionOptionItem(
        optionId: 'reject_once',
        name: 'Reject',
        kind: 'reject_once',
      ),
    ],
  );
}

void main() {
  group('command_risk 高危命令分级护栏', () {
    test('全套 critical 破坏性命令（纯文本与 JSON command/cmd/script/CommandLine）精准命中', () {
      const criticalSamples = <String>[
        'rm -rf /tmp/build',
        'sudo rm -fr ./dist',
        'git reset --hard HEAD~1',
        'git push --force origin main',
        'git push origin main -f',
        'mkfs.ext4 /dev/sdb1',
        'dd if=/dev/zero of=/dev/sda bs=1M',
        'chmod -R 777 /var/www',
        'psql -c "DROP TABLE users;"',
        'mysql -e "drop database prod_db"',
        'TRUNCATE TABLE audit_logs;',
        'systemctl stop nginx',
        'systemctl disable caddy',
        'systemctl mask sshd',
        'shutdown -h now',
        'sudo reboot',
        'cat payload > /dev/sda',
      ];

      for (final cmd in criticalSamples) {
        final plainRes = assessPermissionRisk(_makePerm(detail: cmd));
        expect(
          plainRes.level,
          CommandRiskLevel.critical,
          reason: '纯文本应判定为 critical: $cmd',
        );
        expect(plainRes.label, '高危操作');
        expect(plainRes.reason, isNotEmpty);
      }

      // JSON 字段提取（command / cmd / script / CommandLine）
      final jsonCmd = assessPermissionRisk(
        _makePerm(detail: jsonEncode({'command': 'rm -rf ./cache'})),
      );
      expect(jsonCmd.level, CommandRiskLevel.critical);

      final jsonCmdShort = assessPermissionRisk(
        _makePerm(detail: jsonEncode({'cmd': 'git push -f'})),
      );
      expect(jsonCmdShort.level, CommandRiskLevel.critical);

      final jsonScript = assessPermissionRisk(
        _makePerm(detail: jsonEncode({'script': 'DROP TABLE sessions;'})),
      );
      expect(jsonScript.level, CommandRiskLevel.critical);

      final jsonUpper = assessPermissionRisk(
        _makePerm(detail: jsonEncode({'CommandLine': 'systemctl stop demo'})),
      );
      expect(jsonUpper.level, CommandRiskLevel.critical);
    });

    test('elevated 敏感命令精准命中', () {
      const elevatedSamples = <String>[
        'git checkout -- lib/main.dart',
        'git clean -fd',
        'chmod 600 config.env',
        'chown app:app /srv/app',
        'docker rm old-container',
        'docker system prune -af',
        'kill -9 12345',
      ];

      for (final cmd in elevatedSamples) {
        final res = assessPermissionRisk(_makePerm(detail: cmd));
        expect(
          res.level,
          CommandRiskLevel.elevated,
          reason: '应判定为 elevated: $cmd',
        );
        expect(res.label, '敏感操作');
        expect(res.reason, isNotEmpty);
      }
    });

    test('normal 常规命令、文档 diff 文本与选择题不误报', () {
      const normalSamples = <String>[
        'git status && flutter analyze',
        'flutter test test/golden_ui_test.dart',
        'git push origin feat-fix-ui',
        'ls -la /tmp',
      ];
      for (final cmd in normalSamples) {
        final res = assessPermissionRisk(_makePerm(detail: cmd));
        expect(res.level, CommandRiskLevel.normal, reason: '不应误报: $cmd');
      }

      // 修改文档内容恰好包含 rm -rf 字样时，path-only 提取不误判为命令
      final docEdit = assessPermissionRisk(
        _makePerm(
          title: '编辑文档',
          detail: jsonEncode({
            'path': 'README.md',
            'new_string': '注意不要运行 rm -rf /',
          }),
        ),
      );
      expect(docEdit.level, CommandRiskLevel.normal);

      // 交互式选择题不触发命令告警
      final question = assessPermissionRisk(
        _makePerm(
          title: '请选择执行策略',
          detail: '是否跳过 rm -rf 清理步骤？',
          toolCallId: 'interaction_q1',
        ),
      );
      expect(question.level, CommandRiskLevel.normal);
    });
  });

  group('deep_link_router 统一深链解析', () {
    test('解析 agy://connect?... 生成 ServerProfile 与 token', () {
      const raw =
          'agy://connect?name=%E7%A4%BA%E4%BE%8B%E4%B8%BB%E6%9C%BA&scheme=wss&host=demo.example.com%3A8795&token=tok_demo_123&cwd=%2Fsrv%2Fapp';
      final parsed = DeepLinkRouter.parse(raw);
      expect(parsed, isNotNull);
      expect(parsed!.action, DeepLinkAction.connect);
      expect(parsed.serverProfile, isNotNull);
      expect(parsed.serverProfile!.config.name, '示例主机');
      expect(parsed.serverProfile!.config.scheme, 'wss');
      expect(parsed.serverProfile!.config.host, 'demo.example.com:8795');
      expect(parsed.serverProfile!.config.defaultCwd, '/srv/app');
      expect(parsed.token, 'tok_demo_123');
      expect(parsed.sessionId, isNull);
    });

    test('解析 agy://session/<sessionId>?host=... 与无 host 格式', () {
      final withHost = parseDeepLink(
        'agy://session/sess-abc-123?host=demo.example.com%3A8795',
      );
      expect(withHost, isNotNull);
      expect(withHost!.action, DeepLinkAction.openSession);
      expect(withHost.sessionId, 'sess-abc-123');
      expect(withHost.host, 'demo.example.com:8795');
      expect(withHost.serverProfile, isNull);

      final withoutHost = parseDeepLink('agy://session/sess-only');
      expect(withoutHost, isNotNull);
      expect(withoutHost!.action, DeepLinkAction.openSession);
      expect(withoutHost.sessionId, 'sess-only');
      expect(withoutHost.host, isNull);

      final rebuilt = DeepLinkRouter.buildSessionLink(
        'sess-rt',
        host: '198.51.100.10:8795',
      );
      final roundTrip = DeepLinkRouter.parse(rebuilt);
      expect(roundTrip?.sessionId, 'sess-rt');
      expect(roundTrip?.host, '198.51.100.10:8795');
    });

    test('拦截非 agy scheme 与缺失参数深链', () {
      expect(DeepLinkRouter.parse(''), isNull);
      expect(DeepLinkRouter.parse('https://example.com/connect?host=a'), isNull);
      expect(DeepLinkRouter.parse('agy://connect?name=missing-host'), isNull);
      expect(DeepLinkRouter.parse('agy://session/'), isNull);
      expect(DeepLinkRouter.parse('agy://unknown/foo'), isNull);
    });
  });

  group('LocalNotifier 与 NativeBridge 契约测试', () {
    test('NoopLocalNotifier 支持可选 payload 与点击回调注册', () async {
      const notifier = NoopLocalNotifier();
      expect(notifier.initialPayload, isNull);
      await notifier.init();
      await notifier.show(
        id: 1,
        title: '回复已完成',
        body: '点击查看会话',
        payload: 'sess-notify-1',
      );
      notifier.setOnNotificationTap((_) {});
    });

    test('setBackgroundGraceExpiringHandler 响应原生 onBackgroundGraceExpiring 事件',
        () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      var fired = 0;
      setBackgroundGraceExpiringHandler(() {
        fired++;
      });
      addTearDown(() => setBackgroundGraceExpiringHandler(null));

      const codec = StandardMethodCodec();
      final msg = codec.encodeMethodCall(
        const MethodCall('onBackgroundGraceExpiring'),
      );
      await TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger
          .handlePlatformMessage(
        'com.gaolfun.agymobile/native',
        msg,
        (_) {},
      );
      expect(fired, 1);
    });

    test('AcpWebSocket 支持透传与模拟 closeCode / closeReason', () async {
      final AcpWebSocket ws = RetryFakeWebSocket();
      final sub = ws.messages.listen((_) {});
      expect(ws.closeCode, isNull);
      expect(ws.closeReason, isNull);
      (ws as RetryFakeWebSocket)
        ..closeCode = 1000
        ..closeReason = 'superseded';
      expect(ws.closeCode, 1000);
      expect(ws.closeReason, 'superseded');
      await ws.close();
      await sub.cancel();
    });
  });

  group('PermissionBanner 高危红色告警渲染（375x667 零溢出）', () {
    testWidgets('critical 命令显示红色高危操作徽标、告警边框与风险说明条', (tester) async {
      await setTestViewport(tester, const Size(375, 667));
      final theme = AgyTheme.light();
      final req = _makePerm(
        detail: jsonEncode({'command': 'rm -rf /tmp/staging-data'}),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: PermissionBanner(
                request: req,
                onAnswer: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('高危操作'), findsOneWidget);
      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
      expect(find.byIcon(Icons.gpp_bad_outlined), findsOneWidget);
      expect(find.textContaining('rm -rf'), findsWidgets);

      final container = tester.widget<Container>(
        find.byType(Container).first,
      );
      final decoration = container.decoration as BoxDecoration;
      final border = decoration.border as Border;
      expect(border.top.color, theme.colorScheme.error);
    });

    testWidgets('normal 命令不显示高危徽标且零溢出', (tester) async {
      await setTestViewport(tester, const Size(375, 667));
      final theme = AgyTheme.light();
      final req = _makePerm(detail: 'git status && flutter analyze');

      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: PermissionBanner(
                request: req,
                onAnswer: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('高危操作'), findsNothing);
      expect(find.byIcon(Icons.gpp_bad_outlined), findsNothing);
      expect(find.byIcon(Icons.verified_user_outlined), findsOneWidget);
    });
  });

  group('阶段 A 核心控制层接线回归测试', () {
    test('高危命令（rm -rf /）在开启会话免审时被强制拦截，普通命令正常放行', () async {
      final ws = _PhaseAFakeSocket();
      final notifier = _RecordingNotifier();
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '198.51.100.10:8795'),
        lastSessionId: 's1',
        sessions: [
          SessionSummary(
            sessionId: 's1',
            title: '测试会话',
            cwd: '/srv/app',
            updatedAt: DateTime(2026, 11, 30),
          ),
        ],
      );
      final ctrl = AppController(
        store: store,
        notifier: notifier,
        connector: (_, {required headers}) async => ws,
      );
      await ctrl.bootstrap();
      await ctrl.connectAndSync();

      // 验证 initialize 携带 0.13.1 与 elicitation url 能力
      final initMsg = ws.sent.firstWhere((m) => m['method'] == 'initialize');
      final initParams = initMsg['params'] as Map<String, dynamic>;
      expect((initParams['clientInfo'] as Map)['version'], '0.13.1');
      expect(
        ((initParams['clientCapabilities'] as Map)['elicitation'] as Map)
            .containsKey('url'),
        isTrue,
      );

      ctrl.toggleSessionAutoApprove('s1');
      expect(ctrl.activeSessionAutoApprove, isTrue);

      // 切后台时发高危权限请求，应强制拦截并附带 sessionId payload 发本地通知
      await ctrl.handleLifecycleChanged(false);
      ws.emit({
        'jsonrpc': '2.0',
        'id': 901,
        'method': 'session/request_permission',
        'params': {
          'sessionId': 's1',
          'toolCall': {
            'toolCallId': 'tc-danger',
            'title': '执行清理命令',
            'rawInput': {'command': 'rm -rf /'},
          },
          'options': [
            {'optionId': 'allow_once', 'name': 'Allow', 'kind': 'allow_once'},
            {'optionId': 'reject_once', 'name': 'Reject', 'kind': 'reject_once'},
          ],
        },
      });
      await Future<void>.delayed(Duration.zero);

      expect(ctrl.pendingPermissions.length, 1);
      expect(ctrl.pendingPermissions.first.rpcId, 901);
      expect(
        ws.sent.where((m) => m['id'] == 901),
        isEmpty,
        reason: 'critical 命令绝不可自动放行',
      );
      expect(notifier.shown.last.payload, 's1');

      // 普通命令在免审开启时正常自动放行
      ws.emit({
        'jsonrpc': '2.0',
        'id': 902,
        'method': 'session/request_permission',
        'params': {
          'sessionId': 's1',
          'toolCall': {
            'toolCallId': 'tc-safe',
            'title': '检查状态',
            'rawInput': {'command': 'git status'},
          },
          'options': [
            {'optionId': 'allow_once', 'name': 'Allow', 'kind': 'allow_once'},
          ],
        },
      });
      await Future<void>.delayed(Duration.zero);
      expect(ws.sent.where((m) => m['id'] == 902).length, 1);

      ctrl.dispose();
    });

    test('superseded 断开与 401 鉴权失败均立即停止自动重连', () async {
      // 1) superseded 断开
      final ws = _PhaseAFakeSocket();
      final ctrl1 = AppController(
        store: MemoryLocalStore(
          config: const ServerConfig(host: '198.51.100.10:8795'),
          lastSessionId: 's1',
        ),
        notifier: const NoopLocalNotifier(),
        connector: (_, {required headers}) async => ws,
      );
      await ctrl1.bootstrap();
      await ctrl1.connectAndSync();
      expect(ctrl1.isConnected, isTrue);

      ws.closeCode = 1000;
      ws.closeReason = 'superseded';
      await ws.closeFromRemote();
      await Future<void>.delayed(Duration.zero);

      expect(ctrl1.phase, ConnectionPhase.disconnected);
      expect(ctrl1.autoReconnectPausedReason, 'superseded');
      ctrl1.dispose();

      // 2) 401 鉴权失败停止自动重连
      var connectAttempts = 0;
      final ctrl2 = AppController(
        store: MemoryLocalStore(
          config: const ServerConfig(host: '198.51.100.10:8795'),
        ),
        notifier: const NoopLocalNotifier(),
        connector: (_, {required headers}) async {
          connectAttempts++;
          throw Exception('HTTP status code: 401 Unauthorized');
        },
      );
      ctrl2.seedForTest(
        config: const ServerConfig(host: '198.51.100.10:8795'),
      );
      await ctrl2.connectAndSync();
      expect(connectAttempts, 1);
      expect(ctrl2.phase, ConnectionPhase.error);
      expect(ctrl2.autoReconnectPausedReason, 'auth');
      ctrl2.dispose();
    });

    test('断网发文本自动入离线发件箱并在重连后自动续发', () async {
      final ws = _PhaseAFakeSocket();
      final store = MemoryLocalStore(
        config: const ServerConfig(host: '198.51.100.10:8795'),
        lastSessionId: 's1',
        sessions: [
          SessionSummary(
            sessionId: 's1',
            title: '离线发件测试',
            cwd: '/srv/app',
            updatedAt: DateTime(2026, 11, 30),
          ),
        ],
      );
      final ctrl = AppController(
        store: store,
        notifier: const NoopLocalNotifier(),
        connector: (_, {required headers}) async => ws,
      );
      await ctrl.bootstrap();

      // 未连接时发送纯文本，自动进入离线发件箱且不报错
      expect(ctrl.isConnected, isFalse);
      await ctrl.sendMessage('离线待发指令一');
      await ctrl.sendMessage('离线待发指令二');
      expect(ctrl.errorMessage, isNull);
      expect(ctrl.activeOutboxItems.length, 2);
      expect(
        (await store.loadOutboxPrompts(serverId: 'default')).length,
        2,
      );

      // 重连成功后自动触发续发并清空发件箱
      await ctrl.connectAndSync();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final promptTexts = ws.sent
          .where((m) => m['method'] == 'session/prompt')
          .map((m) => ((m['params'] as Map)['prompt'] as List).first['text'])
          .toList();
      expect(promptTexts, ['离线待发指令一', '离线待发指令二']);
      expect(ctrl.activeOutboxItems, isEmpty);

      ctrl.dispose();
    });

    test('后台宽限到期优雅断连、通知分发、冷启动深链直达不被 lastSid 覆盖', () async {
      final ws = _PhaseAFakeSocket();
      final store = MemoryLocalStore(
        serverProfiles: const [
          ServerProfile(
            id: 'srv-a',
            config: ServerConfig(name: 'A', host: 'a.example.com:8795'),
          ),
          ServerProfile(
            id: 'srv-b',
            config: ServerConfig(name: 'B', host: 'b.example.com:8795'),
          ),
        ],
        activeServerId: 'srv-a',
        lastSessionId: 's-old',
        sessions: [
          SessionSummary(
            sessionId: 's-old',
            title: '旧会话',
            cwd: '/srv/a',
            updatedAt: DateTime(2026, 11, 30),
          ),
          SessionSummary(
            sessionId: 's-target',
            title: '目标会话',
            cwd: '/srv/b',
            updatedAt: DateTime(2026, 11, 30),
          ),
        ],
      );
      final ctrl = AppController(
        store: store,
        notifier: const NoopLocalNotifier(),
        connector: (_, {required headers}) async => ws,
      );

      // 冷启动深链指向 srv-b 的 s-target
      await ctrl.queueDeepLinkSession('s-target', host: 'b.example.com:8795');
      await ctrl.bootstrap();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(ctrl.activeServerId, 'srv-b');
      expect(ctrl.activeSessionId, 's-target');

      // bridge/notice、prompt_suggestions_update 与 inputHint 透传
      ws.emit({
        'jsonrpc': '2.0',
        'method': 'bridge/notice',
        'params': {'message': '检测到外部会话更新，稍后同步'},
      });
      ws.emit({
        'jsonrpc': '2.0',
        'method': 'prompt_suggestions_update',
        'params': {
          'sessionId': 's-target',
          'suggestions': [
            {'label': '继续检查', 'prompt': '请继续检查日志'},
          ],
        },
      });
      ws.emit({
        'jsonrpc': '2.0',
        'method': 'session/update',
        'params': {
          'sessionId': 's-target',
          'update': {
            'sessionUpdate': 'available_commands_update',
            'availableCommands': [
              {
                'name': 'plan',
                'description': '规划模式',
                'input': {'hint': '<目标任务>'},
              },
            ],
          },
        },
      });
      await Future<void>.delayed(Duration.zero);
      expect(ctrl.latestNoticeMessage, '检测到外部会话更新，稍后同步');
      ctrl.clearLatestNotice();
      expect(ctrl.latestNoticeMessage, isNull);
      expect(ctrl.activePromptSuggestions.single.prompt, '请继续检查日志');
      expect(ctrl.slashCommands.first.inputHint, '<目标任务>');

      // 后台宽限到期发送 bridge/client_state(background) 并优雅断开
      await ctrl.handleBackgroundGraceExpiring();
      expect(ctrl.phase, ConnectionPhase.disconnected);
      final stateFrame = ws.sent.lastWhere(
        (m) => m['method'] == 'bridge/client_state',
      );
      expect((stateFrame['params'] as Map)['state'], 'background');

      ctrl.dispose();
    });
  });
}

class _RecordingNotifier implements LocalNotifier {
  final List<({int id, String title, String body, String? payload})> shown = [];

  @override
  String? get initialPayload => null;

  @override
  Future<void> init() async {}

  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    shown.add((id: id, title: title, body: body, payload: payload));
  }

  @override
  void setOnNotificationTap(void Function(String payload)? handler) {}
}

class _PhaseAFakeSocket implements AcpWebSocket {
  final StreamController<String> _incoming = StreamController<String>.broadcast();
  final List<Map<String, dynamic>> sent = [];

  @override
  int? closeCode;

  @override
  String? closeReason;

  @override
  Stream<String> get messages => _incoming.stream;

  void emit(Map<String, dynamic> msg) {
    if (!_incoming.isClosed) {
      _incoming.add(jsonEncode(msg));
    }
  }

  Future<void> closeFromRemote() async {
    if (!_incoming.isClosed) {
      await _incoming.close();
    }
  }

  @override
  void send(String text) {
    final msg = jsonDecode(text) as Map<String, dynamic>;
    sent.add(msg);
    final id = msg['id'];
    final method = msg['method'] as String?;
    final params = (msg['params'] as Map<String, dynamic>?) ?? const {};
    if (id == null) return;
    if (method == 'initialize') {
      emit({
        'jsonrpc': '2.0',
        'id': id,
        'result': {
          'protocolVersion': 1,
          'agentInfo': {'name': 'FakeACP', 'version': '1.0'},
          'agentCapabilities': {
            'loadSession': true,
            'sessionCapabilities': {'resume': {}, 'load': {}, 'list': {}},
          },
        },
      });
    } else if (method == 'session/list') {
      emit({
        'jsonrpc': '2.0',
        'id': id,
        'result': {
          'sessions': [
            {
              'sessionId': 's1',
              'title': '测试会话',
              'cwd': '/srv/app',
              'updatedAt': '2026-11-30T00:00:00.000Z',
            },
          ],
        },
      });
    } else if (method == 'session/resume' || method == 'session/load') {
      emit({
        'jsonrpc': '2.0',
        'id': id,
        'result': {'sessionId': params['sessionId'] ?? 's1'},
      });
    } else if (method == 'session/prompt') {
      emit({
        'jsonrpc': '2.0',
        'id': id,
        'result': {'stopReason': 'end_turn'},
      });
    } else {
      emit({'jsonrpc': '2.0', 'id': id, 'result': const {}});
    }
  }

  @override
  void ping() {}

  @override
  Future<void> close() async {
    if (!_incoming.isClosed) {
      await _incoming.close();
    }
  }
}

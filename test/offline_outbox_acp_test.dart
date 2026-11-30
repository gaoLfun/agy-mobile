/// 离线发件箱（MemoryLocalStore + OutboxManager + ComposerBar）与
/// ACP 2025-2026 新标准解析及 URL Elicitation 回归测试。
library;

import 'package:agy_mobile/core/acp_models.dart';
import 'package:agy_mobile/core/acp_parsers.dart';
import 'package:agy_mobile/core/app_controller.dart';
import 'package:agy_mobile/core/local_store.dart';
import 'package:agy_mobile/core/outbox_mixin.dart';
import 'package:agy_mobile/ui/chat_screen.dart';
import 'package:agy_mobile/ui/theme.dart';
import 'package:agy_mobile/ui/widgets/chat_status_views.dart';
import 'package:agy_mobile/ui/widgets/composer_bar.dart';
import 'package:agy_mobile/ui/widgets/elicitation_banner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'ui_test_helpers.dart';

void main() {
  group('ACP 2025-2026 模型与解析器', () {
    test('parseAvailableCommands 支持提取 input.hint 与 inputHint', () {
      final commands = parseAvailableCommands([
        {
          'name': 'plan',
          'description': '制定实施规划',
          'input': {'hint': '输入目标模块与约束'},
        },
        {
          'name': 'review',
          'description': '代码审查',
          'inputHint': '指定分支或文件路径',
        },
        {
          'name': 'compact',
          'description': '压缩上下文',
        },
      ]);
      expect(commands.length, 3);
      expect(commands[0].inputHint, '输入目标模块与约束');
      expect(commands[1].inputHint, '指定分支或文件路径');
      expect(commands[2].inputHint, isNull);

      final fromUpdate = parseAvailableCommandsUpdate({
        'sessionUpdate': 'available_commands_update',
        'availableCommands': [
          {
            'name': 'spike',
            'description': '快速原型验证',
            'input': {'hint': '待验证假设'},
          },
        ],
      });
      expect(fromUpdate.single.name, 'spike');
      expect(fromUpdate.single.inputHint, '待验证假设');
    });

    test('parseElicitationRequest 兼容 url 模式与传统 form 模式', () {
      final urlReq = parseElicitationRequest(101, {
        'sessionId': 's1',
        'mode': 'url',
        'url': 'https://auth.example.com/oauth/device?code=XYZ',
        'message': '请在浏览器完成 OAuth 授权',
      });
      expect(urlReq.isUrlMode, isTrue);
      expect(urlReq.mode, 'url');
      expect(urlReq.url, 'https://auth.example.com/oauth/device?code=XYZ');
      expect(urlReq.fields, isEmpty);

      final formReq = parseElicitationRequest(102, {
        'sessionId': 's1',
        'message': '请选择方案',
        'requestedSchema': {
          'type': 'object',
          'properties': {
            'choice': {
              'title': '方案',
              'enum': ['a', 'b'],
            },
          },
        },
      });
      expect(formReq.isUrlMode, isFalse);
      expect(formReq.mode, 'form');
      expect(formReq.url, isNull);
      expect(formReq.fields.length, 1);
    });

    test('OutboxPromptItem 与 PromptSuggestionItem 支持 Map/JSON 往返', () {
      final created = DateTime.fromMillisecondsSinceEpoch(1764500000000);
      final outbox = OutboxPromptItem(
        id: 'ob-1',
        sessionId: 's1',
        text: '请检查离线队列',
        createdAt: created,
      );
      final decoded = OutboxPromptItem.fromJson(outbox.toJson());
      expect(decoded.id, 'ob-1');
      expect(decoded.sessionId, 's1');
      expect(decoded.text, '请检查离线队列');
      expect(decoded.createdAt.millisecondsSinceEpoch, 1764500000000);

      final dbDecoded =
          OutboxPromptItem.fromDbMap(outbox.toDbMap(serverId: 'srv-a'));
      expect(dbDecoded.id, 'ob-1');
      expect(dbDecoded.sessionId, 's1');
      expect(dbDecoded.text, '请检查离线队列');

      final suggestions = parsePromptSuggestions([
        {'label': '看报错', 'prompt': '帮我分析最近的测试报错'},
      ]);
      expect(suggestions.single.label, '看报错');
      expect(suggestions.single.prompt, '帮我分析最近的测试报错');
      final sugBack =
          PromptSuggestionItem.fromJson(suggestions.single.toJson());
      expect(sugBack.label, '看报错');
      expect(sugBack.prompt, '帮我分析最近的测试报错');
    });
  });

  group('MemoryLocalStore 与 OutboxManager 离线发件箱', () {
    test('MemoryLocalStore 按 serverId 隔离存取并在清理时同步删除', () async {
      final store = MemoryLocalStore();
      await store.saveOutboxPrompts(
        [
          OutboxPromptItem(
            id: 'a1',
            sessionId: 's1',
            text: '第一条',
            createdAt: DateTime(2026, 11, 30, 10, 0),
          ),
          OutboxPromptItem(
            id: 'a2',
            sessionId: 's2',
            text: '第二条',
            createdAt: DateTime(2026, 11, 30, 10, 1),
          ),
        ],
        serverId: 'srv-1',
      );
      await store.saveOutboxPrompts(
        [
          OutboxPromptItem(
            id: 'b1',
            sessionId: 's1',
            text: '另一主机',
            createdAt: DateTime(2026, 11, 30, 10, 2),
          ),
        ],
        serverId: 'srv-2',
      );

      final list1 = await store.loadOutboxPrompts(serverId: 'srv-1');
      final list2 = await store.loadOutboxPrompts(serverId: 'srv-2');
      expect(list1.map((e) => e.id).toList(), ['a1', 'a2']);
      expect(list2.map((e) => e.id).toList(), ['b1']);

      await store.deleteSessionData('s1', serverId: 'srv-1');
      final afterSessionDel = await store.loadOutboxPrompts(serverId: 'srv-1');
      expect(afterSessionDel.map((e) => e.id).toList(), ['a2']);

      await store.clearServerData('srv-1');
      expect(await store.loadOutboxPrompts(serverId: 'srv-1'), isEmpty);
      expect(await store.loadOutboxPrompts(serverId: 'srv-2'), hasLength(1));
    });

    test('OutboxManager 支持增删清、Store 重载与断线保护 Drain', () async {
      final store = MemoryLocalStore();
      var notifyCount = 0;
      final mgr = OutboxManager(
        store: store,
        serverIdResolver: () => 'srv-main',
        onChanged: () => notifyCount++,
      );

      expect(await mgr.enqueueOutbox('s1', '   '), isNull);
      final first = await mgr.enqueueOutbox('s1', '第一条离线消息');
      final second = await mgr.enqueueOutbox('s1', '第二条离线消息');
      final other = await mgr.enqueueOutbox('s2', '其他会话消息');
      expect(first, isNotNull);
      expect(second, isNotNull);
      expect(other, isNotNull);
      expect(mgr.totalCount, 3);
      expect(mgr.outboxForSession('s1').length, 2);
      expect(mgr.outboxForSession(null), isEmpty);
      expect(notifyCount, 3);

      // 重建新实例验证持久化恢复
      final reloaded = OutboxManager(
        store: store,
        serverIdResolver: () => 'srv-main',
      );
      await reloaded.loadOutboxFromStore();
      expect(reloaded.outboxForSession('s1').length, 2);
      expect(reloaded.outboxForSession('s2').length, 1);

      // 删除单条
      expect(await reloaded.removeOutboxItem(first!.id), isTrue);
      expect(await reloaded.removeOutboxItem('not-exist'), isFalse);
      expect(reloaded.outboxForSession('s1').single.id, second!.id);

      // 清空单会话
      await reloaded.clearOutboxForSession('s2');
      expect(reloaded.outboxForSession('s2'), isEmpty);

      // Drain 中途遇到发送失败时立即中止并保留剩余项
      await reloaded.enqueueOutbox('s1', '第三条离线消息');
      final sentTexts = <String>[];
      final count = await reloaded.drainSession(
        's1',
        sender: (item) async {
          if (item.text == '第三条离线消息') return false;
          sentTexts.add(item.text);
          return true;
        },
      );
      expect(count, 1);
      expect(sentTexts, ['第二条离线消息']);
      expect(reloaded.outboxForSession('s1').single.text, '第三条离线消息');
    });
  });

  group('UI 适配与 375x667 窄屏零溢出', () {
    testWidgets('断网态 ComposerBar 可点暂存按钮、附件提示与离线待发折叠条 (375x667)',
        (tester) async {
      await setTestViewport(tester, const Size(375, 667));
      final ctrl = AppController(store: MemoryLocalStore());
      ctrl.seedForTest(
        phase: ConnectionPhase.disconnected,
        activeSessionId: 's1',
        sessions: [
          SessionSummary(
            sessionId: 's1',
            title: '离线测试会话',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 30, 12, 0),
          ),
        ],
      );
      ctrl.slashCommands = const [
        SlashCommandOption(
          name: 'plan',
          description: '先出方案',
          inputHint: '输入改动目标',
        ),
      ];

      final inputCtrl = TextEditingController(text: '离线记录一条任务');
      var sendTapped = 0;
      String? removedId;
      var flushed = 0;

      final items = [
        OutboxPromptItem(
          id: 'ob-1',
          sessionId: 's1',
          text: '离线待发第一条较长内容用于验证窄屏省略号不会溢出',
          createdAt: DateTime(2026, 11, 30, 12, 0),
        ),
        OutboxPromptItem(
          id: 'ob-2',
          sessionId: 's1',
          text: '离线待发第二条',
          createdAt: DateTime(2026, 11, 30, 12, 1),
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ComposerBar(
                controller: ctrl,
                inputController: inputCtrl,
                pendingImages: const [],
                onRemoveImage: (_) {},
                onPickImage: () {},
                onSelectSlashCommand: (_) {},
                onSend: () => sendTapped++,
                onCancel: () {},
                onTapModel: () {},
                onTapThought: () {},
                onTapMode: () {},
                onTapAllCommands: () {},
                onTapQuickPrompts: () {},
                onInputChanged: (_) {},
                outboxItems: items,
                onRemoveOutboxItem: (id) => removedId = id,
                onFlushOutbox: () => flushed++,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 断网有文本时发送按钮切换为「离线暂存待发」且可点击
      final sendFinder = find.byTooltip('离线暂存待发');
      expect(sendFinder, findsOneWidget);
      expect(find.byIcon(Icons.schedule_send_rounded), findsWidgets);
      await tester.tap(sendFinder);
      await tester.pump();
      expect(sendTapped, 1);

      // 折叠条默认单行，展开后可删除单条
      expect(find.text('离线待发 2 条'), findsOneWidget);
      await tester.tap(find.text('离线待发 2 条'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('删除离线暂存'), findsNWidgets(2));
      await tester.tap(find.byTooltip('删除离线暂存').first);
      await tester.pump();
      expect(removedId, 'ob-1');

      // 输入 /plan 验证命令联想副标题展示 inputHint
      inputCtrl.text = '/pl';
      inputCtrl.selection = const TextSelection.collapsed(offset: 3);
      await tester.pumpAndSettle();
      expect(find.text('参数提示：输入改动目标'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 联网后待发折叠条显示「立即发送」
      ctrl.seedForTest(phase: ConnectionPhase.connected);
      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ComposerBar(
                controller: ctrl,
                inputController: inputCtrl,
                pendingImages: const [],
                onRemoveImage: (_) {},
                onPickImage: () {},
                onSend: () => sendTapped++,
                onCancel: () {},
                onTapModel: () {},
                onTapThought: () {},
                onTapMode: () {},
                onTapAllCommands: () {},
                onTapQuickPrompts: () {},
                onInputChanged: (_) {},
                outboxItems: items,
                onRemoveOutboxItem: (id) => removedId = id,
                onFlushOutbox: () => flushed++,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('立即发送'));
      await tester.pump();
      expect(flushed, 1);
      expect(tester.takeException(), isNull);

      // 断网且携带附件时提示暂仅支持纯文本，且禁止暂存发送
      ctrl.seedForTest(phase: ConnectionPhase.disconnected);
      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ComposerBar(
                controller: ctrl,
                inputController: TextEditingController(text: '带图片测试'),
                pendingImages: const [
                  ChatImageAttachment(
                    mimeType: 'image/png',
                    base64Data: '***invalid***',
                    name: 'demo.png',
                  ),
                ],
                onRemoveImage: (_) {},
                onPickImage: () {},
                onSend: () => sendTapped++,
                onCancel: () {},
                onTapModel: () {},
                onTapThought: () {},
                onTapMode: () {},
                onTapAllCommands: () {},
                onTapQuickPrompts: () {},
                onInputChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('当前离线，暂仅支持纯文本离线暂存'), findsOneWidget);
      expect(find.byTooltip('暂仅支持纯文本离线暂存'), findsOneWidget);
      expect(tester.takeException(), isNull);

      inputCtrl.dispose();
      ctrl.dispose();
    });

    testWidgets('ElicitationBanner URL 模式渲染域名安全提醒、Safari 打开与回包 (375x667)',
        (tester) async {
      await setTestViewport(tester, const Size(375, 667));
      String? openedUrl;
      Map<String, dynamic>? submitted;
      var cancelled = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            body: ElicitationBanner(
              request: const ElicitationRequestItem(
                rpcId: 501,
                sessionId: 's1',
                mode: 'url',
                url: 'https://login.example.org/oauth/authorize?state=abc',
                message: '请前往外部浏览器完成账号授权登录',
              ),
              onOpenUrl: (u) async {
                openedUrl = u;
                return true;
              },
              onSubmit: (payload) => submitted = payload,
              onDecline: () {},
              onCancel: () => cancelled = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('目标域名：login.example.org'), findsOneWidget);
      expect(find.text('在 Safari 中打开'), findsOneWidget);
      expect(find.text('我已完成'), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('在 Safari 中打开'));
      await tester.pump();
      expect(
        openedUrl,
        'https://login.example.org/oauth/authorize?state=abc',
      );

      await tester.tap(find.text('我已完成'));
      await tester.pump();
      expect(submitted, isEmpty);

      await tester.tap(find.text('取消'));
      await tester.pump();
      expect(cancelled, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ConnectionStrip 区分 superseded 接管与 auth 鉴权失败条 (375x667)',
        (tester) async {
      await setTestViewport(tester, const Size(375, 667));
      var retried = 0;
      var openedSettings = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            body: Column(
              children: [
                ConnectionStrip(
                  phase: ConnectionPhase.disconnected,
                  error: 'superseded',
                  pausedReason: 'superseded',
                  onRetry: () => retried++,
                  onOpenSettings: () => openedSettings++,
                ),
                ConnectionStrip(
                  phase: ConnectionPhase.error,
                  error: '401 Unauthorized',
                  pausedReason: 'auth',
                  onRetry: () => retried++,
                  onOpenSettings: () => openedSettings++,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('已在另一台设备接管连接'), findsOneWidget);
      expect(find.text('重新接管'), findsOneWidget);
      expect(find.text('认证失败（401/403），已停止自动重连，请检查令牌'), findsOneWidget);
      expect(find.text('去设置'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('重新接管'));
      await tester.tap(find.text('去设置'));
      await tester.pump();
      expect(retried, 1);
      expect(openedSettings, 1);
    });

    testWidgets('ChatScreen 宽屏双栏隐藏左上抽屉按钮并挂载离线待发条 (1024x768)',
        (tester) async {
      await setTestViewport(tester, const Size(1024, 768));
      final ctrl = buildRichController();
      await ctrl.outbox.enqueueOutbox('s1', '宽屏离线暂存验证');

      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: ChatScreen(controller: ctrl),
        ),
      );
      await tester.pumpAndSettle();

      // 宽屏 >= 840px 时左侧常驻侧边栏，顶栏隐藏抽屉菜单图标
      expect(find.byTooltip('会话列表'), findsNothing);
      expect(find.text('离线待发 1 条'), findsOneWidget);
      expect(tester.takeException(), isNull);

      ctrl.dispose();
    });
  });
}

/// v0.13.1 第二路操作体验收尾回归测试（高危二次确认、停止钮防误杀隔离、待发图热区、全屏编辑与撤销闭环）。
library;

import 'dart:convert';

import 'package:agy_mobile/core/acp_models.dart';
import 'package:agy_mobile/core/app_controller.dart';
import 'package:agy_mobile/core/local_store.dart';
import 'package:agy_mobile/ui/chat_screen.dart';
import 'package:agy_mobile/ui/theme.dart';
import 'package:agy_mobile/ui/widgets/composer_bar.dart';
import 'package:agy_mobile/ui/widgets/composer_sheets.dart';
import 'package:agy_mobile/ui/widgets/expanded_composer_sheet.dart';
import 'package:agy_mobile/ui/widgets/permission_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'ui_test_helpers.dart';

const String _tinyPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=';

PermissionRequestItem _makePerm({
  required String detail,
  String title = '执行终端命令',
}) =>
    PermissionRequestItem(
      rpcId: 101,
      sessionId: 's1',
      title: title,
      detail: detail,
      options: const [
        PermissionOptionItem(
          optionId: 'allow_once',
          name: 'Allow once',
          kind: 'allow_once',
        ),
        PermissionOptionItem(
          optionId: 'allow_always',
          name: 'Always allow',
          kind: 'allow_always',
        ),
        PermissionOptionItem(
          optionId: 'reject_once',
          name: 'Reject',
          kind: 'reject_once',
        ),
      ],
    );

void main() {
  group('高危审批二次确认护栏 (375x667)', () {
    testWidgets('critical 命令允许类需二次确认，取消不执行、确认才执行，拒绝一键直达', (
      tester,
    ) async {
      await setTestViewport(tester, const Size(375, 667));
      final answered = <String?>[];
      final req = _makePerm(
        detail: jsonEncode({'command': 'rm -rf /tmp/staging-data'}),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: PermissionBanner(
                request: req,
                onAnswer: answered.add,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1) 点「允许一次」先弹二次确认弹窗，未直接回调
      await tester.tap(find.text('允许一次'));
      await tester.pumpAndSettle();
      expect(find.text('确认执行高危操作？'), findsOneWidget);
      expect(find.textContaining('rm -rf /tmp/staging-data'), findsWidgets);
      expect(answered, isEmpty);

      // 2) 点「取消」不执行
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('确认执行高危操作？'), findsNothing);
      expect(answered, isEmpty);

      // 3) 点「始终允许」后点「确认执行」才回调
      await tester.tap(find.text('始终允许'));
      await tester.pumpAndSettle();
      expect(find.text('确认执行高危操作？'), findsOneWidget);
      await tester.tap(find.text('确认执行'));
      await tester.pumpAndSettle();
      expect(answered, ['allow_always']);

      // 4) 点「拒绝」仍一键直达，不弹窗
      await tester.tap(find.text('拒绝'));
      await tester.pumpAndSettle();
      expect(find.text('确认执行高危操作？'), findsNothing);
      expect(answered, ['allow_always', 'reject_once']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('normal 与 elevated 权限保持一键直达，不弹二次确认', (tester) async {
      await setTestViewport(tester, const Size(375, 667));
      final answered = <String?>[];
      final normalReq = _makePerm(detail: 'git status');
      final elevatedReq = _makePerm(detail: 'chmod 600 /tmp/demo.key');

      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            body: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                PermissionBanner(request: normalReq, onAnswer: answered.add),
                PermissionBanner(request: elevatedReq, onAnswer: answered.add),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('允许一次').first);
      await tester.pumpAndSettle();
      expect(find.text('确认执行高危操作？'), findsNothing);
      expect(answered, ['allow_once']);

      await tester.tap(find.text('允许一次').last);
      await tester.pumpAndSettle();
      expect(find.text('确认执行高危操作？'), findsNothing);
      expect(answered, ['allow_once', 'allow_once']);
      expect(tester.takeException(), isNull);
    });
  });

  group('输入栏停止钮防误杀物理隔离与待发图 32x32 热区 (375x667)', () {
    testWidgets('isSending 有文本时停止钮物理移至上方操作行，空文本时保留右侧大按钮', (
      tester,
    ) async {
      await setTestViewport(tester, const Size(375, 667));
      final ctrl = buildRichController();
      ctrl.isSending = true;
      ctrl.seedForTest(phase: ConnectionPhase.connected);
      addTearDown(ctrl.dispose);

      final inputCtrl = TextEditingController();
      addTearDown(inputCtrl.dispose);
      var cancelCount = 0;
      var sendCount = 0;
      var steerCount = 0;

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
                onSend: () => sendCount++,
                onSteer: () => steerCount++,
                onCancel: () => cancelCount++,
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

      // 空输入时右侧保留「停止生成」大按钮，无排队/插话按钮
      expect(find.byTooltip('停止生成'), findsOneWidget);
      expect(find.byTooltip('排队发送'), findsNothing);
      final idleStopRect = tester.getRect(find.byTooltip('停止生成'));
      expect(idleStopRect.size, const Size(38, 38));

      // 输入文本后「停止生成」物理隔离到上方操作行右端，与「排队发送」垂直彻底分离
      await tester.enterText(
        find.widgetWithText(TextField, '输入指令，/ 或 @…'),
        '补充任务约束',
      );
      await tester.pumpAndSettle();

      final stopFinder = find.byTooltip('停止生成');
      final queueFinder = find.byTooltip('排队发送');
      final steerFinder = find.byTooltip('立即插话纠偏');
      expect(stopFinder, findsOneWidget);
      expect(queueFinder, findsOneWidget);
      expect(steerFinder, findsOneWidget);

      final stopRect = tester.getRect(stopFinder);
      final queueRect = tester.getRect(queueFinder);
      expect(stopRect.bottom, lessThan(queueRect.top));
      expect(queueRect.center.dy - stopRect.center.dy, greaterThan(30));

      await tester.tap(steerFinder);
      await tester.tap(queueFinder);
      await tester.tap(stopFinder);
      await tester.pump();
      expect(steerCount, 1);
      expect(sendCount, 1);
      expect(cancelCount, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('待发图片右上角删除热区达 32x32pt 且不挡预览点击', (tester) async {
      await setTestViewport(tester, const Size(375, 667));
      final ctrl = buildRichController();
      addTearDown(ctrl.dispose);
      final inputCtrl = TextEditingController();
      addTearDown(inputCtrl.dispose);
      final removedIndices = <int>[];

      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ComposerBar(
                controller: ctrl,
                inputController: inputCtrl,
                pendingImages: const [
                  ChatImageAttachment(
                    mimeType: 'image/png',
                    base64Data: _tinyPngBase64,
                    name: 'shot.png',
                  ),
                ],
                onRemoveImage: removedIndices.add,
                onPickImage: () {},
                onSend: () {},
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

      final removeHitFinder = find.bySemanticsLabel('移除待发图片');
      expect(removeHitFinder, findsOneWidget);
      final hitRect = tester.getRect(removeHitFinder);
      expect(hitRect.width, greaterThanOrEqualTo(32));
      expect(hitRect.height, greaterThanOrEqualTo(32));

      // 点击 32x32 热区偏内侧边缘也应精确命中删除，而非穿透为图片预览
      await tester.tapAt(hitRect.bottomLeft + const Offset(4, -4));
      await tester.pumpAndSettle();
      expect(removedIndices, [0]);
      expect(tester.takeException(), isNull);
    });
  });

  group('全屏大编辑框粘贴胶囊、离线暂存与撤销清空 (375x667)', () {
    testWidgets('仅粘贴胶囊 + 离线态可切换为「离线暂存」并触发发送关闭大框', (
      tester,
    ) async {
      await setTestViewport(tester, const Size(375, 667));
      final ctrl = AppController(store: MemoryLocalStore());
      ctrl.seedForTest(phase: ConnectionPhase.disconnected);
      addTearDown(ctrl.dispose);

      final inputCtrl = TextEditingController();
      addTearDown(inputCtrl.dispose);
      var sent = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showExpandedComposerSheet(
                  context: ctx,
                  controller: ctrl,
                  inputController: inputCtrl,
                  pendingPasteCount: 2,
                  onDraftChanged: (_) {},
                  onSend: () => sent++,
                ),
                child: const Text('打开大框'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开大框'));
      await tester.pumpAndSettle();

      expect(find.text('已附带 2 条粘贴片段'), findsOneWidget);
      expect(find.text('离线暂存'), findsOneWidget);
      await tester.tap(find.text('离线暂存'));
      await tester.pumpAndSettle();

      expect(sent, 1);
      expect(find.text('长文本编辑'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('离线带图片附件时禁用发送，点击「清空」后支持 3 秒撤销恢复原稿与主输入框', (
      tester,
    ) async {
      await setTestViewport(tester, const Size(375, 667));
      final ctrl = AppController(store: MemoryLocalStore());
      ctrl.seedForTest(phase: ConnectionPhase.disconnected);
      addTearDown(ctrl.dispose);

      final inputCtrl = TextEditingController(text: '保留这段重要长草稿');
      addTearDown(inputCtrl.dispose);
      final drafts = <String>[];

      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showExpandedComposerSheet(
                  context: ctx,
                  controller: ctrl,
                  inputController: inputCtrl,
                  pendingImageCount: 1,
                  onDraftChanged: drafts.add,
                  onSend: () {},
                ),
                child: const Text('打开大框'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开大框'));
      await tester.pumpAndSettle();

      // 离线带图片附件时发送按钮置灰不可点击
      final sendBtn = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '发送'),
      );
      expect(sendBtn.onPressed, isNull);

      // 点「清空」立即清空并回传空草稿，同时弹出「撤销」SnackBar
      await tester.tap(find.text('清空'));
      await tester.pumpAndSettle();
      expect(inputCtrl.text, isEmpty);
      expect(drafts.last, isEmpty);
      expect(find.text('撤销'), findsOneWidget);

      // 点「撤销」立即恢复原稿并回填主输入框
      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      expect(inputCtrl.text, '保留这段重要长草稿');
      expect(drafts.last, '保留这段重要长草稿');
      expect(find.text('保留这段重要长草稿'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('常用语与离线待发撤销删除及全文预览 (375x667)', () {
    testWidgets('showQuickPromptsSheet 删除常用语后弹撤销 SnackBar 并恢复到原索引', (
      tester,
    ) async {
      await setTestViewport(tester, const Size(375, 667));
      final ctrl = AppController(store: MemoryLocalStore());
      await ctrl.updatePreferences(
        ctrl.preferences.copyWith(
          quickPrompts: const ['第一条常用语', '第二条常用语', '第三条常用语'],
        ),
      );
      addTearDown(ctrl.dispose);

      final updates = <List<String>>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showQuickPromptsSheet(
                  context: ctx,
                  controller: ctrl,
                  onSelectPrompt: (_) {},
                  onUpdatePrompts: (next) {
                    updates.add(next);
                    ctrl.updatePreferences(
                      ctrl.preferences.copyWith(quickPrompts: next),
                    );
                  },
                ),
                child: const Text('打开常用语'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开常用语'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('删除常用语').at(1));
      await tester.pumpAndSettle();
      expect(
        ctrl.preferences.quickPrompts,
        ['第一条常用语', '第三条常用语'],
      );
      expect(find.text('已删除常用语'), findsOneWidget);
      expect(find.text('撤销'), findsOneWidget);

      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      expect(
        ctrl.preferences.quickPrompts,
        ['第一条常用语', '第二条常用语', '第三条常用语'],
      );
      expect(updates.last, ['第一条常用语', '第二条常用语', '第三条常用语']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('OutboxPromptsStrip 支持全文预览、复制、撤回编辑与撤销删除', (
      tester,
    ) async {
      await setTestViewport(tester, const Size(375, 667));
      final items = <OutboxPromptItem>[
        OutboxPromptItem(
          id: 'ob-1',
          sessionId: 's1',
          text: '第一行离线任务\n第二行详细部署核对清单与回滚要求',
          createdAt: DateTime(2026, 11, 30, 15, 0),
        ),
        OutboxPromptItem(
          id: 'ob-2',
          sessionId: 's1',
          text: '第二条简短离线待发',
          createdAt: DateTime(2026, 11, 30, 15, 1),
        ),
      ];
      final removedIds = <String>[];
      final withdrawn = <OutboxPromptItem>[];
      final undone = <OutboxPromptItem>[];
      String? clipboardText;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboardText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (ctx, setState) => OutboxPromptsStrip(
                items: items,
                isConnected: false,
                onRemove: (id) {
                  removedIds.add(id);
                  setState(() => items.removeWhere((e) => e.id == id));
                },
                onWithdrawItem: withdrawn.add,
                onUndoRemoveItem: (item) {
                  undone.add(item);
                  setState(() => items.insert(0, item));
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 展开后点第一条进入全文预览弹窗
      await tester.tap(find.text('离线待发 2 条'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('第一行离线任务'));
      await tester.pumpAndSettle();

      expect(find.text('离线待发详情'), findsOneWidget);
      expect(find.text('复制'), findsOneWidget);
      expect(find.text('撤回输入框编辑'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);

      // 复制全文
      await tester.tap(find.text('复制'));
      await tester.pumpAndSettle();
      expect(clipboardText, '第一行离线任务\n第二行详细部署核对清单与回滚要求');

      // 再次打开点「撤回输入框编辑」
      await tester.tap(find.textContaining('第一行离线任务'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('撤回输入框编辑'));
      await tester.pumpAndSettle();
      expect(withdrawn.single.id, 'ob-1');

      // 点垃圾桶删除后弹 3 秒撤销 SnackBar，点撤销恢复
      await tester.tap(find.byTooltip('删除离线暂存').first);
      await tester.pumpAndSettle();
      expect(removedIds, ['ob-1']);
      expect(items.length, 1);
      expect(find.text('撤销'), findsOneWidget);

      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      expect(undone.single.id, 'ob-1');
      expect(items.length, 2);
      expect(tester.takeException(), isNull);
    });
  });

  group('ChatScreen 流程衔接回归 (375x667)', () {
    testWidgets('切会话自动停 TTS，发消息收键盘，新审批到达收键盘', (tester) async {
      await setTestViewport(tester, const Size(375, 667));
      const nativeCh = MethodChannel('com.gaolfun.agymobile/native');
      var stopSpeakingCalls = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeCh, (call) async {
        if (call.method == 'speakText') return true;
        if (call.method == 'stopSpeaking') {
          stopSpeakingCalls++;
          return null;
        }
        return null;
      });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(nativeCh, null),
      );

      final fakeWs = RetryFakeWebSocket();
      final ctrl = AppController(
        store: MemoryLocalStore(),
        notifier: NoopLocalNotifier(),
        connector: (_, {required headers}) async => fakeWs,
      );
      ctrl.seedForTest(
        config: const ServerConfig(
          name: '主控',
          scheme: 'ws',
          host: '100.64.0.1:8795',
        ),
      );
      await ctrl.connectAndSync();
      ctrl.seedForTest(
        phase: ConnectionPhase.connected,
        sessions: [
          SessionSummary(
            sessionId: 's1',
            title: '会话一',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 30, 12, 0),
          ),
          SessionSummary(
            sessionId: 's2',
            title: '会话二',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 30, 12, 1),
          ),
        ],
        activeSessionId: 's1',
        messagesBySession: {
          's1': [
            ChatMessage(
              id: 'm1',
              role: ChatRole.assistant,
              text: '这是一段需要语音朗读的回复内容。',
              createdAt: DateTime(2026, 11, 30, 12, 0),
            ),
          ],
          's2': const [],
        },
      );
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: ChatScreen(controller: ctrl),
        ),
      );
      await tester.pumpAndSettle();

      // 1) 通过消息更多操作触发语音朗读，随后切会话应自动停播并隐藏 TtsMiniBar
      await tester.tap(find.byTooltip('消息更多操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('语音朗读'));
      await tester.pumpAndSettle();
      expect(find.text('正在朗读'), findsOneWidget);

      await ctrl.selectSession('s2');
      await tester.pumpAndSettle();
      expect(stopSpeakingCalls, greaterThanOrEqualTo(1));
      expect(find.text('正在朗读'), findsNothing);

      // 2) 输入框获焦后普通发送消息自动收起焦点
      final fieldFinder = find.widgetWithText(TextField, '输入指令，/ 或 @…');
      await tester.tap(fieldFinder);
      await tester.enterText(fieldFinder, '发送后应自动收起键盘');
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.hasFocus, isTrue);

      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.context?.widget is EditableText, isFalse);

      // 3) 再次聚焦输入框时新审批到达，应自动收起键盘焦点
      await tester.tap(fieldFinder);
      await tester.pump();
      ctrl.seedForTest(
        permissions: [
          _makePerm(detail: 'git status'),
        ],
      );
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.context?.widget is EditableText, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('免审开启 3 秒撤销、覆盖草稿恢复原稿与离线入箱轻提示', (tester) async {
      await setTestViewport(tester, const Size(375, 667));
      final ctrl = buildRichController();
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: ChatScreen(controller: ctrl),
        ),
      );
      await tester.pumpAndSettle();

      // 1) 开启「会话免审」后弹 3 秒带「关闭」的 SnackBar，点「关闭」立即回退
      final barScroll = find.descendant(
        of: find.byType(ComposerBar),
        matching: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.right,
        ),
      );
      await tester.scrollUntilVisible(
        find.text('会话免审'),
        120,
        scrollable: barScroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('会话免审'));
      await tester.pumpAndSettle();
      expect(ctrl.activeSessionAutoApprove, isTrue);
      expect(find.text('已开启本会话免审，仅放行普通工具、高危命令仍拦截'), findsOneWidget);

      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(ctrl.activeSessionAutoApprove, isFalse);

      // 2) 输入草稿后，滚动到历史用户消息并长按「编辑并重发」覆盖草稿，弹「恢复原草稿」并可撤销恢复
      final fieldFinder = find.widgetWithText(TextField, '输入指令，/ 或 @…');
      await tester.enterText(fieldFinder, '我未发出的重要草稿');
      await tester.pumpAndSettle();

      final userMsgFinder =
          find.text('帮我看一下本机 ACP 桥接是否仅监听内网，并且验证切后台不刷新。');
      await tester.ensureVisible(userMsgFinder);
      await tester.pumpAndSettle();
      await tester.longPress(userMsgFinder);
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑并重发'));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(
          TextField,
          '帮我看一下本机 ACP 桥接是否仅监听内网，并且验证切后台不刷新。',
        ),
        findsOneWidget,
      );
      expect(find.text('恢复原草稿'), findsOneWidget);

      await tester.tap(find.text('恢复原草稿'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, '我未发出的重要草稿'), findsOneWidget);

      // 3) 离线暂存成功弹出轻提示「已加入离线待发，连线后自动发送」
      ctrl.seedForTest(phase: ConnectionPhase.disconnected);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('离线暂存待发'));
      await tester.pumpAndSettle();
      expect(find.text('已加入离线待发，连线后自动发送'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

/// 气泡手势与纯净选字回归测试：覆盖 SelectTextSheet、SwipeToQuoteWrapper、用户气泡存为常用语及助手扩展菜单。
library;

import 'package:agy_mobile/core/acp_models.dart';
import 'package:agy_mobile/core/app_controller.dart';
import 'package:agy_mobile/core/local_store.dart';
import 'package:agy_mobile/ui/theme.dart';
import 'package:agy_mobile/ui/widgets/chat_message_list.dart';
import 'package:agy_mobile/ui/widgets/chat_status_views.dart';
import 'package:agy_mobile/ui/widgets/message_bubble.dart';
import 'package:agy_mobile/ui/widgets/select_text_sheet.dart';
import 'package:agy_mobile/ui/widgets/swipe_quote_wrapper.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'ui_test_helpers.dart';

void main() {
  testWidgets('SelectTextSheet 支持长文 375x667 零溢出、全文朗读、复制全文与局部选区「引用选区」',
      (tester) async {
    await setTestViewport(tester, const Size(375, 667));
    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });

    final longBody = List.generate(
      24,
      (i) => '第 ${i + 1} 段：验证纯净选字与局部引用功能，支持流畅滚动且不发生横向溢出。',
    ).join('\n\n');

    String? quotedSelection;
    var readAloudCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showSelectTextSheet(
                  context: ctx,
                  text: longBody,
                  onQuoteSelection: (s) => quotedSelection = s,
                  onReadAloud: () => readAloudCount++,
                ),
                child: const Text('打开选字'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开选字'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(SelectTextSheet), findsOneWidget);
    expect(find.text('全文朗读'), findsOneWidget);
    expect(find.text('复制全文'), findsOneWidget);

    await tester.tap(find.text('全文朗读'));
    await tester.pumpAndSettle();
    expect(readAloudCount, 1);
    expect(find.byType(SelectTextSheet), findsNothing);

    // 重新打开选字弹窗验证「复制全文」与「引用选区」
    await tester.tap(find.text('打开选字'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectTextSheet), findsOneWidget);

    await tester.tap(find.text('复制全文'));
    await tester.pump();
    expect(copiedText, longBody);

    // 模拟在 SelectableText 中选中前 12 个字符并长按弹出自定义上下文菜单「引用选区」
    final selectableFinder = find.descendant(
      of: find.byType(SelectTextSheet),
      matching: find.byType(SelectableText),
    );
    expect(selectableFinder, findsOneWidget);
    final editableState = tester.state<EditableTextState>(
      find.descendant(
        of: selectableFinder,
        matching: find.byType(EditableText),
      ),
    );
    editableState.userUpdateTextEditingValue(
      editableState.textEditingValue.copyWith(
        selection: const TextSelection(baseOffset: 0, extentOffset: 12),
      ),
      SelectionChangedCause.longPress,
    );
    editableState.showToolbar();
    await tester.pumpAndSettle();

    expect(find.text('引用选区'), findsOneWidget);
    await tester.tap(find.text('引用选区'));
    await tester.pumpAndSettle();

    expect(quotedSelection, longBody.substring(0, 12));
    expect(find.byType(SelectTextSheet), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('SelectTextSheet.extractSelectedText 安全处理折叠与越界选区', () {
    expect(
      SelectTextSheet.extractSelectedText(
        'hello world',
        const TextSelection.collapsed(offset: 3),
      ),
      '',
    );
    expect(
      SelectTextSheet.extractSelectedText(
        'hello world',
        const TextSelection(baseOffset: 11, extentOffset: 6),
      ),
      'world',
    );
    expect(
      SelectTextSheet.extractSelectedText(
        'abc',
        const TextSelection(baseOffset: 0, extentOffset: 99),
      ),
      'abc',
    );
  });

  testWidgets('SwipeToQuoteWrapper 左滑 >68px 触发且震动、<68px 不触发、右滑不触发',
      (tester) async {
    await setTestViewport(tester, const Size(375, 667));
    var hapticCalls = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate' &&
            call.arguments == 'HapticFeedbackType.selectionClick') {
          hapticCalls++;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });

    var triggerCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: Scaffold(
          body: Center(
            child: SwipeToQuoteWrapper(
              onTrigger: () => triggerCount++,
              child: const SizedBox(
                width: 340,
                height: 64,
                child: ColoredBox(
                  color: Colors.blueGrey,
                  child: Center(child: Text('测试气泡内容')),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1) 右滑（dx > 0）不触发也不向右移动
    await tester.drag(find.text('测试气泡内容'), const Offset(90, 0));
    await tester.pumpAndSettle();
    expect(triggerCount, 0);
    expect(hapticCalls, 0);

    // 2) 左滑未超阈值（DragStartBehavior.start 下含 slop 总位移 60px < 68px）松手仅回弹不触发
    await tester.drag(find.text('测试气泡内容'), const Offset(-60, 0));
    await tester.pumpAndSettle();
    expect(triggerCount, 0);
    expect(hapticCalls, 0);

    // 3) 左滑超过阈值（> 68px）松手触发一次震动与回调，并校验最大阻尼位移 <= 80px
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('测试气泡内容')),
      kind: PointerDeviceKind.touch,
    );
    await gesture.moveBy(const Offset(-160, 0));
    await tester.pump();
    expect(find.text('引用'), findsOneWidget);
    expect(hapticCalls, 1);

    final transformWidget = tester.widget<Transform>(
      find.descendant(
        of: find.byType(SwipeToQuoteWrapper),
        matching: find.byWidgetPredicate(
          (w) => w is Transform && w.child is SizedBox,
        ),
      ),
    );
    final translatedX = transformWidget.transform.getTranslation().x;
    expect(translatedX, lessThan(0));
    expect(translatedX.abs(), lessThanOrEqualTo(80.0));

    await gesture.up();
    await tester.pumpAndSettle();
    expect(triggerCount, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SwipeToQuoteWrapper 斜向滑动（|dx| <= |dy| * 1.4）立即让给列表上下滚而不误触',
      (tester) async {
    await setTestViewport(tester, const Size(375, 667));
    var triggerCount = 0;
    final vCtrl = ScrollController();
    addTearDown(vCtrl.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: Scaffold(
          body: ListView.builder(
            controller: vCtrl,
            itemCount: 20,
            itemBuilder: (_, idx) => SwipeToQuoteWrapper(
              onTrigger: () => triggerCount++,
              child: SizedBox(
                height: 80,
                child: Center(child: Text('列表气泡_$idx')),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 斜向左上划：|-60| <= 50 * 1.4 (70)，应立即 reject 让列表垂直滚动
    await tester.drag(find.text('列表气泡_2'), const Offset(-60, -50));
    await tester.pumpAndSettle();
    expect(triggerCount, 0);
    expect(vCtrl.offset, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('SwipeToQuoteWrapper 内层横向滚动代码块优先胜出而不误触左滑引用',
      (tester) async {
    await setTestViewport(tester, const Size(375, 667));
    var triggerCount = 0;
    final hCtrl = ScrollController();
    addTearDown(hCtrl.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: Scaffold(
          body: SwipeToQuoteWrapper(
            onTrigger: () => triggerCount++,
            child: SingleChildScrollView(
              controller: hCtrl,
              scrollDirection: Axis.horizontal,
              child: const SizedBox(
                width: 900,
                height: 60,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('超长横向代码块内容示例_0123456789'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(-120, 0),
    );
    await tester.pumpAndSettle();
    expect(triggerCount, 0);
    expect(hCtrl.offset, greaterThan(0));
  });

  testWidgets('showUserMessageActionsSheet 支持「存为常用语」并正确回调', (tester) async {
    await setTestViewport(tester, const Size(375, 667));
    var savedCount = 0;
    final userMsg = ChatMessage(
      id: 'u1',
      role: ChatRole.user,
      text: '请帮我逐行审查本次变更边界与异常分支',
      createdAt: DateTime(2026, 11, 30, 10, 0),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showUserMessageActionsSheet(
                  context: ctx,
                  message: userMsg,
                  hapticEnabled: false,
                  onEditAndResend: (_, _, _) {},
                  onSaveAsQuickPrompt: () => savedCount++,
                ),
                child: const Text('弹出菜单'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('弹出菜单'));
    await tester.pumpAndSettle();
    expect(find.text('存为常用语'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('存为常用语'));
    await tester.pumpAndSettle();
    expect(savedCount, 1);
    expect(find.text('存为常用语'), findsNothing);
  });

  testWidgets('助手气泡「更多操作」弹出「选字 / 局部引用」与「语音朗读」且 375x667 零溢出',
      (tester) async {
    await setTestViewport(tester, const Size(375, 667));
    var readAloudCount = 0;
    String? quotedSelection;
    final assistantMsg = ChatMessage(
      id: 'a1',
      role: ChatRole.assistant,
      text: '已定位到根本原因：缓存水位更新时机早于持久化提交。',
      createdAt: DateTime(2026, 11, 30, 10, 1),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: MessageBubble(
              message: assistantMsg,
              onQuoteReply: () {},
              onQuoteSelection: (s) => quotedSelection = s,
              onReadAloud: () => readAloudCount++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('消息更多操作'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('消息更多操作'));
    await tester.pumpAndSettle();
    expect(find.text('选字 / 局部引用'), findsOneWidget);
    expect(find.text('语音朗读'), findsOneWidget);

    await tester.tap(find.text('语音朗读'));
    await tester.pumpAndSettle();
    expect(readAloudCount, 1);

    await tester.tap(find.byTooltip('消息更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('选字 / 局部引用'));
    await tester.pumpAndSettle();

    expect(find.byType(SelectTextSheet), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 确认关闭不报错且引用回调字段可达
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectTextSheet), findsNothing);
    expect(quotedSelection, isNull);
  });

  testWidgets('ChatMessageListView 集成左滑引用助手、左滑编辑用户与长按存为常用语',
      (tester) async {
    await setTestViewport(tester, const Size(375, 667));
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final ctrl = AppController(store: MemoryLocalStore());
    addTearDown(ctrl.dispose);
    final scrollCtrl = ScrollController();
    addTearDown(scrollCtrl.dispose);

    final msgs = [
      ChatMessage(
        id: 'm1',
        role: ChatRole.user,
        text: '请总结本次 Flutter 性能优化要点',
        createdAt: DateTime(2026, 11, 30, 10, 0),
      ),
      ChatMessage(
        id: 'm2',
        role: ChatRole.assistant,
        text: '1. 使用 RepaintBoundary 隔离列表重绘。\n2. 保持构建函数纯度。\n\n'
            '```dart\nfinal veryLongHorizontalLine = "abcdefghijklmnopqrstuvwxyz_0123456789_abcdefghijklmnopqrstuvwxyz";\n```',
        createdAt: DateTime(2026, 11, 30, 10, 1),
      ),
    ];

    String? editedText;
    ChatMessage? quotedMsg;
    String? savedQuickPrompt;

    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: Scaffold(
          body: ChatMessageListView(
            sessionKey: 's1',
            scrollController: scrollCtrl,
            controller: ctrl,
            messages: msgs,
            searchMatches: const [],
            activeMatchMsgIdx: -1,
            highlightedMessageId: null,
            messageKeys: {},
            onDismissKeyboard: () {},
            onScrollToLatest: () {},
            onEditAndResend: (t, _, _) => editedText = t,
            onQuoteReply: (m) => quotedMsg = m,
            onQuoteSelection: (_) {},
            onReadAloud: (_) {},
            onSaveAsQuickPrompt: (t) => savedQuickPrompt = t,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 在代码块内横向拖动优先滚动代码，不误触发左滑引用
    final codeScrollFinder = find.descendant(
      of: find.byType(MessageBubble),
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.right,
      ),
    );
    expect(codeScrollFinder, findsOneWidget);
    final codeScrollState = tester.state<ScrollableState>(codeScrollFinder);
    final codeStartPoint = tester.getTopLeft(codeScrollFinder) +
        const Offset(180, 12);
    await tester.dragFrom(codeStartPoint, const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(codeScrollState.position.pixels, greaterThan(0));
    expect(quotedMsg, isNull);

    // 在正文文本上左滑助手气泡触发引用（iOS 平台下 SelectionArea 主动让出水平滑动）
    await tester.drag(find.textContaining('RepaintBoundary'), const Offset(-110, 0));
    await tester.pumpAndSettle();
    expect(quotedMsg?.id, 'm2');

    // 左滑用户气泡触发编辑并重发
    await tester.drag(find.text('请总结本次 Flutter 性能优化要点'), const Offset(-110, 0));
    await tester.pumpAndSettle();
    expect(editedText, '请总结本次 Flutter 性能优化要点');

    // 长按用户气泡弹出菜单并存为常用语
    await tester.longPress(find.text('请总结本次 Flutter 性能优化要点'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('存为常用语'));
    await tester.pumpAndSettle();
    expect(savedQuickPrompt, '请总结本次 Flutter 性能优化要点');
    expect(tester.takeException(), isNull);
  });

  testWidgets('MessageBubble 星标与更多操作按钮热区 >= 32x32 且会话信息面板三大快捷入口直达',
      (tester) async {
    await setTestViewport(tester, const Size(375, 667));
    var bookmarkTaps = 0;
    var recentTaps = 0;
    var outlineTaps = 0;
    var newSessionTaps = 0;
    final assistantMsg = ChatMessage(
      id: 'a2',
      role: ChatRole.assistant,
      text: '已扩大气泡页脚按钮触控热区并补齐会话信息面板快捷入口。',
      createdAt: DateTime(2026, 11, 30, 10, 2),
    );
    final session = SessionSummary(
      sessionId: 's-quick',
      title: '快捷入口联调',
      cwd: '/root/workspace/agy-mobile',
      updatedAt: DateTime(2026, 11, 30, 10, 2),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Column(
              children: [
                MessageBubble(
                  message: assistantMsg,
                  onToggleBookmark: () => bookmarkTaps++,
                  onQuoteReply: () {},
                  onQuoteSelection: (_) {},
                  onReadAloud: () {},
                ),
                ElevatedButton(
                  onPressed: () => showSessionInfoSheet(
                    context: ctx,
                    session: session,
                    messageCount: 8,
                    turnCount: 4,
                    onOpenRecentSessions: () => recentTaps++,
                    onOpenOutline: () => outlineTaps++,
                    onNewSession: () => newSessionTaps++,
                  ),
                  child: const Text('打开信息卡'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final starFinder = find.byTooltip('收藏回复');
    final moreFinder = find.byTooltip('消息更多操作');
    expect(tester.getSize(starFinder).width, greaterThanOrEqualTo(32));
    expect(tester.getSize(starFinder).height, greaterThanOrEqualTo(32));
    expect(tester.getSize(moreFinder).width, greaterThanOrEqualTo(32));
    expect(tester.getSize(moreFinder).height, greaterThanOrEqualTo(32));

    // 点击星标边缘（中心偏移 -13, -13）依然命中
    await tester.tapAt(tester.getCenter(starFinder) + const Offset(-13, -13));
    await tester.pumpAndSettle();
    expect(bookmarkTaps, 1);

    // 点击更多操作边缘（中心偏移 +13, +13）依然弹出菜单
    await tester.tapAt(tester.getCenter(moreFinder) + const Offset(13, 13));
    await tester.pumpAndSettle();
    expect(find.text('选字 / 局部引用'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    // 验证会话信息面板三大快捷入口
    await tester.tap(find.text('打开信息卡'));
    await tester.pumpAndSettle();
    expect(find.text('最近会话'), findsOneWidget);
    expect(find.text('轮次大纲（4 轮）'), findsOneWidget);
    expect(find.text('新建会话'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('最近会话'));
    await tester.pumpAndSettle();
    expect(recentTaps, 1);

    await tester.tap(find.text('打开信息卡'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('轮次大纲（4 轮）'));
    await tester.pumpAndSettle();
    expect(outlineTaps, 1);

    await tester.tap(find.text('打开信息卡'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建会话'));
    await tester.pumpAndSettle();
    expect(newSessionTaps, 1);
    expect(tester.takeException(), isNull);
  });
}

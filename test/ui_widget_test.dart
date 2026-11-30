import 'package:agy_mobile/core/acp_models.dart';
import 'package:agy_mobile/core/app_controller.dart';
import 'package:agy_mobile/core/local_store.dart';
import 'package:agy_mobile/main.dart';
import 'package:agy_mobile/ui/bookmarks_screen.dart';
import 'package:agy_mobile/ui/settings_screen.dart';
import 'package:agy_mobile/ui/theme.dart';
import 'package:agy_mobile/ui/usage_stats_screen.dart';
import 'package:agy_mobile/ui/widgets/chat_search_bar.dart';
import 'package:agy_mobile/ui/widgets/composer_bar.dart';
import 'package:agy_mobile/ui/widgets/diff_viewer_sheet.dart';
import 'package:agy_mobile/ui/widgets/expanded_composer_sheet.dart';
import 'package:agy_mobile/ui/widgets/media_preview_sheets.dart';
import 'package:agy_mobile/ui/widgets/refresh_feedback.dart';
import 'package:agy_mobile/ui/widgets/tool_call_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'ui_test_helpers.dart';

class _LifecycleSpyController extends AppController {
  final List<bool> lifecycleEvents = [];

  _LifecycleSpyController() : super(store: MemoryLocalStore());

  @override
  Future<void> handleLifecycleChanged(bool resumed) async {
    lifecycleEvents.add(resumed);
  }
}

/// 跨平台（Linux + macOS CI）纯 Widget 交互与 375x667 窄屏回归测试，
/// 不依赖系统字体路径与像素金图，随每次 CI 构建自动全量执行。
void main() {
  testWidgets('P1-3: iOS 短暂 inactive 不触发后台态，仅 paused/hidden 标记后台',
      (tester) async {
    await setTestViewport(tester, const Size(375, 667));
    final ctrl = _LifecycleSpyController();
    ctrl.seedForTest(
      config: const ServerConfig(
        name: '主控服务器',
        scheme: 'ws',
        host: '100.64.0.1:8795',
      ),
      phase: ConnectionPhase.connected,
      sessions: [
        SessionSummary(
          sessionId: 's1',
          title: '生命周期校验',
          cwd: '/root',
          updatedAt: DateTime(2026, 11, 29, 14, 0),
        ),
      ],
      activeSessionId: 's1',
    );
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();

    // 1) 选图 / 下拉通知栏 / FaceID 触发短暂 inactive -> resumed：不标记进入后台
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(ctrl.lifecycleEvents, isEmpty);

    // 2) 真正切后台按 Flutter 标准状态机迁移：inactive -> hidden -> paused
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    expect(ctrl.lifecycleEvents, [false]);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(ctrl.lifecycleEvents, [false, false]);

    // 3) 切回前台标准路径：paused -> hidden -> inactive -> resumed
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(ctrl.lifecycleEvents.last, isTrue);
    ctrl.dispose();
  });

  testWidgets('v0.5.0 顶栏更多菜单去重校验（仅保留当前会话专属操作）', (tester) async {
    await setTestViewport(tester, const Size(390, 844));
    final ctrl = buildRichController();
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    expect(find.text('搜索对话'), findsOneWidget);
    expect(find.text('工作区与 Git'), findsOneWidget);
    expect(find.text('取消置顶会话'), findsOneWidget);
    expect(find.text('导出 Markdown'), findsOneWidget);
    expect(find.text('重新加载历史'), findsOneWidget);
    expect(find.text('新建会话'), findsNothing);
    expect(find.text('收藏夹'), findsNothing);
    expect(find.text('用量统计'), findsNothing);
    expect(find.text('连接设置与日志'), findsNothing);
    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });

  testWidgets('v0.6.0 显示思考过程与显示工具调用开关即时隐藏/显示对应卡片', (tester) async {
    await setTestViewport(tester, const Size(390, 844));
    final ctrl = buildRichController();
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();

    expect(find.textContaining('思考过程'), findsOneWidget);
    expect(find.textContaining('检查端口监听'), findsOneWidget);
    expect(find.text('变更文件 (2)'), findsOneWidget);

    await ctrl.updatePreferences(ctrl.preferences.copyWith(showThinking: false));
    await tester.pumpAndSettle();
    expect(find.textContaining('思考过程'), findsNothing);
    expect(find.textContaining('检查端口监听'), findsOneWidget);

    await ctrl.updatePreferences(ctrl.preferences.copyWith(showToolCalls: false));
    await tester.pumpAndSettle();
    expect(find.textContaining('检查端口监听'), findsNothing);
    expect(find.text('变更文件 (2)'), findsNothing);
    expect(find.textContaining('已完成核查'), findsOneWidget);
    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });

  testWidgets('v0.7.0 斜杠命令联想、左抽屉仅看活跃筛选、宽表横滑与图片来源面板', (tester) async {
    await setTestViewport(tester, const Size(375, 667));
    final ctrl = buildRichController();
    const tinyPngBase64 =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=';
    ctrl.seedForTest(
      messagesBySession: {
        's1': [
          ChatMessage(
            id: 'img-u',
            role: ChatRole.user,
            text: '看这张截图',
            images: const [
              ChatImageAttachment(
                mimeType: 'image/png',
                base64Data: tinyPngBase64,
                name: 'screen.png',
              ),
            ],
            createdAt: DateTime(2026, 11, 29, 14, 0),
          ),
          ChatMessage(
            id: 'tbl-a',
            role: ChatRole.assistant,
            text: '参考 [发布页](https://github.com/gaoLfun/agy-mobile/releases)\n\n'
                '| 模块名称 | 协议状态 | 延迟 | 覆盖端 | 备注说明 |\n'
                '| --- | --- | --- | --- | --- |\n'
                '| Bridge | active | 1.8ms | Tailnet | 防中断护栏已启用 |\n',
            createdAt: DateTime(2026, 11, 29, 14, 1),
          ),
        ],
      },
    );

    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '/co');
    await tester.pumpAndSettle();
    expect(find.text('/compact'), findsOneWidget);
    await tester.tap(find.text('/compact'));
    await tester.pumpAndSettle();
    expect(find.text('/compact '), findsOneWidget);

    await tester.tap(find.byType(Image).first);
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.tap(find.byTooltip('关闭预览'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('附加图片'));
    await tester.pumpAndSettle();
    expect(find.text('从相册选取'), findsOneWidget);
    expect(find.text('拍照上传'), findsOneWidget);
    Navigator.of(tester.element(find.text('从相册选取'))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('会话列表'));
    await tester.pumpAndSettle();
    expect(find.text('仅看活跃任务 (1)'), findsOneWidget);
    await tester.tap(find.text('仅看活跃任务 (1)'));
    await tester.pumpAndSettle();
    expect(find.text('断网续流与防并发重连验证'), findsNothing);
    expect(find.text('Agy 手机端 v0.5.0 稳定性升级'), findsWidgets);

    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });

  testWidgets('v0.4.0 interactive flows & narrow 375x667 checks',
      (tester) async {
    await setTestViewport(tester, const Size(390, 844));
    final ctrl = buildRichController(activeContextTokens: 800000);
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();

    await tester.tap(find.text('上下文 80%'));
    await tester.pumpAndSettle();
    expect(find.text('压缩对话上下文'), findsOneWidget);
    await tester.tap(find.text('填入 /compact'));
    await tester.pumpAndSettle();
    expect(find.text('/compact '), findsOneWidget);

    await tester.longPress(
      find.text('帮我看一下本机 ACP 桥接是否仅监听内网，并且验证切后台不刷新。'),
    );
    await tester.pumpAndSettle();
    expect(find.text('编辑并重发'), findsOneWidget);
    expect(find.text('复制原文'), findsOneWidget);
    await tester.tap(find.text('编辑并重发'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(
        TextField,
        '帮我看一下本机 ACP 桥接是否仅监听内网，并且验证切后台不刷新。',
      ),
      findsOneWidget,
    );

    await setTestViewport(tester, const Size(375, 667));
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AgyTheme.light(),
        home: BookmarksScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AgyTheme.light(),
        home: SettingsScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    ctrl.dispose();
  });

  testWidgets('themeMode & textScale & drawer pin & narrow 375x667 checks',
      (tester) async {
    await setTestViewport(tester, const Size(390, 844));
    final ctrl = buildRichController(themeMode: 'system', textScale: 1.0);
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();

    await ctrl.updatePreferences(
      ctrl.preferences.copyWith(themeMode: 'dark', textScale: 1.15),
    );
    await tester.pumpAndSettle();
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.themeMode, ThemeMode.dark);
    final innerCtx = tester.element(find.byType(Scaffold).first);
    expect(MediaQuery.textScalerOf(innerCtx).scale(10), closeTo(11.5, 0.01));

    await tester.tap(find.byTooltip('会话列表'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('取消置顶').first);
    await tester.pumpAndSettle();
    expect(ctrl.isPinned('s1'), isFalse);

    await setTestViewport(tester, const Size(375, 667));
    ctrl.seedForTest(
      usageStats: const UsageStatsReport(
        range: 'today',
        totalTurns: 19,
        inputTokens: 12300,
        cacheReadTokens: 210000,
        outputTokens: 4800,
        cacheHitRate: 0.945,
        sessionCount: 3,
        byModel: [
          ModelUsageStat(
            model: 'gemini-4-neon-high',
            turns: 19,
            inputTokens: 12300,
            cacheReadTokens: 210000,
            outputTokens: 4800,
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AgyTheme.light(),
        home: UsageStatsScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    ctrl.dispose();
  });

  testWidgets('v0.8.0 流式进度文案、无效图片占位与工具详情复制 (375x667)',
      (tester) async {
    await setTestViewport(tester, const Size(375, 667));
    final ctrl = buildRichController();
    await ctrl.updatePreferences(
      ctrl.preferences.copyWith(showThinking: false, showToolCalls: false),
    );
    ctrl.seedForTest(
      messagesBySession: {
        's1': [
          ChatMessage(
            id: 'u-bad-img',
            role: ChatRole.user,
            text: '看图',
            images: const [
              ChatImageAttachment(
                mimeType: 'image/png',
                base64Data: 'invalid-base64!!!',
                name: 'broken.png',
              ),
            ],
            createdAt: DateTime(2026, 11, 29, 15, 0),
          ),
          ChatMessage(
            id: 'a-stream',
            role: ChatRole.assistant,
            text: '',
            thinking: '正在分析路由与缓存逻辑',
            toolCalls: const [
              ToolCallItem(
                toolCallId: 'tc1',
                title: '检查日志',
                status: 'in_progress',
              ),
              ToolCallItem(
                toolCallId: 'tc2',
                title: '核验配置',
                status: 'completed',
                detail: 'PORT=8795\nBIND=100.64.0.1',
              ),
            ],
            isStreaming: true,
            createdAt: DateTime(2026, 11, 29, 15, 1),
          ),
        ],
      },
    );
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pump();
    expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
    expect(find.text('正在执行工具 (2)…'), findsOneWidget);

    await ctrl.updatePreferences(
      ctrl.preferences.copyWith(showThinking: false, showToolCalls: true),
    );
    await tester.pump();
    expect(find.text('正在思考…'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.expand_more).last);
    await tester.pump();
    expect(find.byTooltip('复制工具详情'), findsOneWidget);
    await tester.tap(find.byTooltip('复制工具详情'));
    await tester.pump();
    expect(find.text('已复制工具详情'), findsOneWidget);

    await ctrl.updatePreferences(
      ctrl.preferences.copyWith(showThinking: true, showToolCalls: true),
    );
    await tester.pump();
    expect(find.text('正在生成回复…'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: Scaffold(
          body: ComposerBar(
            controller: ctrl,
            inputController: TextEditingController(),
            pendingImages: const [
              ChatImageAttachment(
                mimeType: 'image/png',
                base64Data: '***invalid***',
                name: 'bad.png',
              ),
            ],
            onRemoveImage: (_) {},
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
    );
    await tester.pump();
    expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });

  testWidgets('v0.8.0 收藏夹展开收起、宽表横滑与链接点击 (375x667)',
      (tester) async {
    await setTestViewport(tester, const Size(375, 667));
    final longBody =
        '${List.filled(13, '这是一段较长的收藏内容用于验证超过四百二十字不再死截断而是按需展开全文。').join()}\n\n'
        '[发布说明](https://github.com/gaoLfun/agy-mobile/releases)\n\n'
        '| 模块 | 状态 | 延迟 | 覆盖范围 | 备注 |\n'
        '| --- | --- | --- | --- | --- |\n'
        '| Runtime | active | 1.2ms | Tailnet | 完整尾部标记 TAIL_OK |\n';
    final ctrl = buildRichController(
      bookmarks: [
        BookmarkedMessage(
          id: 'bm-long',
          sessionId: 's1',
          sessionTitle: '长文与宽表收藏验证',
          text: longBody,
          savedAt: DateTime(2026, 11, 29, 16, 0),
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AgyTheme.light(),
        home: BookmarksScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('展开全文'), findsOneWidget);
    expect(find.textContaining('TAIL_OK'), findsNothing);
    await tester.tap(find.text('展开全文'));
    await tester.pumpAndSettle();
    expect(find.text('收起'), findsOneWidget);
    expect(find.textContaining('TAIL_OK'), findsOneWidget);

    String? copiedClipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedClipboard = (call.arguments as Map?)?['text'] as String?;
        }
        return null;
      },
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.gaolfun.agymobile/native'),
      (call) async => false,
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.gaolfun.agymobile/native'),
        null,
      );
    });
    final linkFinder = find.text('发布说明', findRichText: true);
    await Scrollable.ensureVisible(tester.element(linkFinder), alignment: 0.3);
    await tester.pumpAndSettle();
    await tester.tap(linkFinder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      copiedClipboard,
      'https://github.com/gaoLfun/agy-mobile/releases',
    );
    expect(find.text('已复制链接到剪贴板'), findsOneWidget);

    await tester.ensureVisible(find.text('收起'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(find.text('展开全文'), findsOneWidget);
    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });

  testWidgets('v0.8.0 最后一条助手回复快捷重试（仅末条且原样透传文本与图片）',
      (tester) async {
    await setTestViewport(tester, const Size(375, 667));
    final fakeWs = RetryFakeWebSocket();
    final ctrl = AppController(
      store: MemoryLocalStore(),
      notifier: NoopLocalNotifier(),
      connector: (_, {required headers}) async => fakeWs,
    );
    ctrl.seedForTest(
      config: const ServerConfig(
        name: '主控服务器',
        scheme: 'ws',
        host: '100.64.0.1:8795',
      ),
      sessions: [
        SessionSummary(
          sessionId: 's1',
          title: '重试校验会话',
          cwd: '/root',
          updatedAt: DateTime(2026, 11, 29, 16, 10),
        ),
      ],
      activeSessionId: 's1',
    );
    await ctrl.connectAndSync();
    const tinyPngBase64 =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=';
    const rawUserText = '  请原样检查   第一行\n第二行   ';
    ctrl.seedForTest(
      messagesBySession: {
        's1': [
          ChatMessage(
            id: 'u1',
            role: ChatRole.user,
            text: '第一轮问题',
            createdAt: DateTime(2026, 11, 29, 16, 1),
          ),
          ChatMessage(
            id: 'a1',
            role: ChatRole.assistant,
            text: '第一轮回复',
            createdAt: DateTime(2026, 11, 29, 16, 2),
          ),
          ChatMessage(
            id: 'u2',
            role: ChatRole.user,
            text: rawUserText,
            images: const [
              ChatImageAttachment(
                mimeType: 'image/png',
                base64Data: tinyPngBase64,
                name: 'retry.png',
              ),
            ],
            createdAt: DateTime(2026, 11, 29, 16, 3),
          ),
          ChatMessage(
            id: 'a2',
            role: ChatRole.assistant,
            text: '第二轮回复',
            createdAt: DateTime(2026, 11, 29, 16, 4),
          ),
        ],
      },
    );

    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();

    expect(find.text('重试'), findsOneWidget);

    ctrl.isSending = true;
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pump();
    expect(find.text('重试'), findsNothing);

    ctrl.isSending = false;
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pump();
    expect(find.text('重试'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();

    expect(fakeWs.sentPrompts.length, 1);
    final promptList = fakeWs.sentPrompts.first['prompt'] as List<dynamic>;
    final textBlock = promptList.whereType<Map<String, dynamic>>().firstWhere(
          (b) => b['type'] == 'text',
        );
    final imageBlock = promptList.whereType<Map<String, dynamic>>().firstWhere(
          (b) => b['type'] == 'image',
        );
    expect(textBlock['text'], rawUserText.trim());
    expect(imageBlock['data'], tinyPngBase64);
    expect(imageBlock['mimeType'], 'image/png');
    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });

  testWidgets('v0.8.3 切长会话直达最新消息、重置搜索、去下拉误触、空输入禁发与发送回底',
      (tester) async {
    await setTestViewport(tester, const Size(390, 844));
    List<ChatMessage> makeLongMessages(String prefix) => List.generate(
          30,
          (i) => ChatMessage(
            id: '$prefix-m$i',
            role: i.isEven ? ChatRole.user : ChatRole.assistant,
            text: '$prefix 第$i条消息：用于验证长会话切入时直接落在最新消息底部而不是顶部。',
            createdAt: DateTime(2026, 11, 29, 10, i),
          ),
        );

    final store = MemoryLocalStore(
      config: const ServerConfig(host: '127.0.0.1:8795'),
      lastSessionId: 's1',
      sessions: [
        SessionSummary(
          sessionId: 's1',
          title: '长会话一',
          cwd: '/root/p1',
          updatedAt: DateTime(2026, 11, 29, 10, 30),
        ),
        SessionSummary(
          sessionId: 's2',
          title: '长会话二',
          cwd: '/root/p2',
          updatedAt: DateTime(2026, 11, 29, 10, 31),
        ),
      ],
      messages: {
        's1': makeLongMessages('S1'),
        's2': makeLongMessages('S2'),
      },
    );
    final ctrl = AppController(
      store: store,
      notifier: NoopLocalNotifier(),
      connector: (_, {required headers}) async => RetryFakeWebSocket(),
    );
    await ctrl.bootstrap();
    await ctrl.connectAndSync();
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();

    // 1) 无顶部误触 RefreshIndicator，消息列表 reverse=true 且滑动收键盘
    expect(find.byType(RefreshIndicator), findsNothing);
    final listFinder = find.byKey(const ValueKey('msg_list_default::s1'));
    final listView = tester.widget<ListView>(listFinder);
    expect(listView.reverse, isTrue);
    expect(
      listView.keyboardDismissBehavior,
      ScrollViewKeyboardDismissBehavior.onDrag,
    );
    // 冷启动即停在最新消息 S1 第29条，且无回底悬浮按钮
    expect(find.textContaining('S1 第29条消息'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_downward_rounded), findsNothing);

    // 2) 空输入时发送按钮禁用，输入后启用
    final sendBtnBefore = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.arrow_upward_rounded),
    );
    expect(sendBtnBefore.onPressed, isNull);

    // 3) 在 s1 往上翻老历史并打开会话内搜索，再切换到 s2
    await tester.drag(listFinder, const Offset(0, 800));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.arrow_downward_rounded), findsOneWidget);

    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('搜索对话'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatSearchBar), findsOneWidget);

    await ctrl.selectSession('s2');
    await tester.pumpAndSettle();

    // 切到 s2 后：旧搜索条关闭、回底按钮复位、直达最新消息 S2 第29条
    expect(find.byType(ChatSearchBar), findsNothing);
    expect(find.byIcon(Icons.arrow_downward_rounded), findsNothing);
    expect(find.textContaining('S2 第29条消息'), findsOneWidget);

    // 4) 在 s2 上翻历史后发新消息，自动回到底部看到刚发的内容
    final list2Finder = find.byKey(const ValueKey('msg_list_default::s2'));
    await tester.drag(list2Finder, const Offset(0, 800));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.arrow_downward_rounded), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, '输入指令，/ 或 @…'),
      '刚发的新指令',
    );
    await tester.pump();
    final sendBtnAfter = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.arrow_upward_rounded),
    );
    expect(sendBtnAfter.onPressed, isNotNull);
    await tester.tap(find.widgetWithIcon(IconButton, Icons.arrow_upward_rounded));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.arrow_downward_rounded), findsNothing);
    expect(find.text('刚发的新指令'), findsOneWidget);
    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });

  testWidgets('v0.8.3 抽屉搜索一键清空与滑动收键盘、全屏编辑器纯图发送及隐藏开关过滤搜索',
      (tester) async {
    await setTestViewport(tester, const Size(390, 844));
    // 1) 隐藏思考/工具开关过滤搜索结果
    final sampleMsgs = [
      ChatMessage(
        id: 'm1',
        role: ChatRole.assistant,
        thinking: '秘密思考关键词ALPHA',
        toolCalls: const [
          ToolCallItem(
            toolCallId: 't1',
            title: '工具关键词BETA',
            status: 'completed',
          ),
        ],
        text: '正文关键词GAMMA',
        createdAt: DateTime(2026, 11, 29),
      ),
    ];
    expect(
      matchChatMessageIndices(sampleMsgs, 'ALPHA', searchThinking: false),
      isEmpty,
    );
    expect(
      matchChatMessageIndices(sampleMsgs, 'BETA', searchToolCalls: false),
      isEmpty,
    );
    expect(
      matchChatMessageIndices(
        sampleMsgs,
        'GAMMA',
        searchThinking: false,
        searchToolCalls: false,
      ),
      [0],
    );

    // 2) 抽屉搜索框清除按钮与列表滑动收键盘
    final ctrl = buildRichController();
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('会话列表'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('清空搜索'), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextField, '搜索历史会话…'),
      '测试过滤词',
    );
    await tester.pump();
    expect(find.byTooltip('清空搜索'), findsOneWidget);
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pump();
    expect(find.byTooltip('清空搜索'), findsNothing);

    // 3) 全屏编辑器支持纯图发送并显示图数徽标
    var sentFromExpanded = false;
    final expandedInputCtrl = TextEditingController();
    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => showExpandedComposerSheet(
                context: ctx,
                controller: ctrl,
                inputController: expandedInputCtrl,
                pendingImageCount: 2,
                onDraftChanged: (_) {},
                onSend: () => sentFromExpanded = true,
              ),
              child: const Text('打开大编辑框'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开大编辑框'));
    await tester.pumpAndSettle();
    expect(find.text('0 字 · 图 x2'), findsOneWidget);
    await tester.tap(find.text('发送'));
    await tester.pumpAndSettle();
    expect(sentFromExpanded, isTrue);
    expect(tester.takeException(), isNull);
    expandedInputCtrl.dispose();
    ctrl.dispose();
  });

  testWidgets('v0.8.3 收藏夹跳回原会话自动切换并滚动定位目标消息', (tester) async {
    await setTestViewport(tester, const Size(390, 844));
    final s1Msgs = List.generate(
      24,
      (i) => ChatMessage(
        id: 's1-msg-$i',
        role: i.isEven ? ChatRole.user : ChatRole.assistant,
        text: i == 3 ? '被收藏的目标关键结论BM_TARGET_3' : '普通历史消息第$i条用于撑开列表高度',
        createdAt: DateTime(2026, 11, 29, 11, i),
      ),
    );
    final store = MemoryLocalStore(
      config: const ServerConfig(host: '127.0.0.1:8795'),
      lastSessionId: 's2',
      sessions: [
        SessionSummary(
          sessionId: 's1',
          title: '历史目标会话',
          cwd: '/root',
          updatedAt: DateTime(2026, 11, 29, 11, 30),
        ),
        SessionSummary(
          sessionId: 's2',
          title: '当前浏览会话',
          cwd: '/root',
          updatedAt: DateTime(2026, 11, 29, 11, 31),
        ),
      ],
      messages: {
        's1': s1Msgs,
        's2': [
          ChatMessage(
            id: 's2-m0',
            role: ChatRole.assistant,
            text: '会话二消息',
            createdAt: DateTime(2026, 11, 29, 11, 31),
          ),
        ],
      },
      bookmarks: [
        BookmarkedMessage(
          id: 's1-msg-3',
          sessionId: 's1',
          sessionTitle: '历史目标会话',
          text: '被收藏的目标关键结论BM_TARGET_3',
          savedAt: DateTime(2026, 11, 29, 11, 32),
        ),
      ],
    );
    final ctrl = AppController(
      store: store,
      notifier: NoopLocalNotifier(),
      connector: (_, {required headers}) async => RetryFakeWebSocket(),
    );
    await ctrl.bootstrap();
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();
    expect(ctrl.activeSessionId, 's2');

    await tester.tap(find.byTooltip('会话列表'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('收藏夹'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('跳回原会话'));
    await tester.pumpAndSettle();
    // 清除 2.6s 高亮定时器避免 pending timer 报错
    await tester.pump(const Duration(seconds: 3));

    expect(ctrl.activeSessionId, 's1');
    expect(find.text('被收藏的目标关键结论BM_TARGET_3'), findsOneWidget);
    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });

  testWidgets('v0.8.4 删服二次确认、删收藏可撤销、大文件 Diff 裁剪、点击顶栏看完整目录与长按带回原图',
      (tester) async {
    await setTestViewport(tester, const Size(390, 844));
    const tinyPngBase64 =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=';

    // 1) 大文件 Diff（>220 行仅改中间 1 行）：精准前后缀裁剪与折叠，不再整篇全红全绿
    final baseLines = List.generate(230, (i) => 'line_$i = original_value_$i;');
    final newLines = List<String>.from(baseLines)
      ..[115] = 'line_115 = UPDATED_TARGET_LINE;';
    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: Scaffold(
          body: DiffViewerSheet(
            diffs: [
              FileDiffItem(
                path: 'lib/core/huge_file.dart',
                oldText: baseLines.join('\n'),
                newText: newLines.join('\n'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('+1'), findsNWidgets(2));
    expect(find.text('-1'), findsNWidgets(2));
    expect(find.textContaining('省略上方'), findsOneWidget);
    expect(find.textContaining('UPDATED_TARGET_LINE'), findsOneWidget);

    // 2) 设置页删除服务器档案必须先弹二次确认框（点取消不删除）
    final ctrl = buildRichController(
      bookmarks: [
        BookmarkedMessage(
          id: 'bm-undo',
          sessionId: 's1',
          sessionTitle: '收藏撤销测试',
          text: '关键部署结论 UNDO_CHECK',
          savedAt: DateTime(2026, 11, 29, 14, 0),
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: SettingsScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    final delProfileBtn = find.byTooltip('删除档案');
    if (delProfileBtn.evaluate().isNotEmpty) {
      await tester.tap(delProfileBtn.first);
      await tester.pumpAndSettle();
      expect(find.text('删除服务器档案'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(ctrl.serverProfiles, isNotEmpty);
    }

    // 3) 收藏夹删除提供「撤销」按钮，点击后恢复原收藏
    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: BookmarksScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('删除收藏'));
    await tester.pumpAndSettle();
    expect(ctrl.bookmarks, isEmpty);
    expect(find.text('撤销'), findsOneWidget);
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(ctrl.bookmarks.length, 1);
    expect(ctrl.bookmarks.single.id, 'bm-undo');

    // 4) 聊天顶栏点击查看完整路径 + 长按图文用户气泡带回原图
    ctrl.seedForTest(
      messagesBySession: {
        's1': [
          ChatMessage(
            id: 'u-img',
            role: ChatRole.user,
            text: '看下这张截图',
            images: const [
              ChatImageAttachment(
                mimeType: 'image/png',
                base64Data: tinyPngBase64,
                name: 'cap.png',
              ),
            ],
            createdAt: DateTime(2026, 11, 29, 14, 1),
          ),
        ],
      },
    );
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();

    await tester.tap(find.text(ctrl.activeSession!.title));
    await tester.pumpAndSettle();
    expect(find.byTooltip('复制工作目录'), findsOneWidget);
    Navigator.of(tester.element(find.byTooltip('复制工作目录'))).pop();
    await tester.pumpAndSettle();

    await tester.longPress(find.text('看下这张截图'));
    await tester.pumpAndSettle();
    expect(find.text('将一并带回 1 张原图附件'), findsOneWidget);
    await tester.tap(find.text('编辑并重发'));
    await tester.pumpAndSettle();
    // 原图已带回待发区（出现删除小圆叉图标）
    expect(find.byIcon(Icons.close), findsOneWidget);
    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });

  testWidgets('v0.8.5 新建会话工作空间选择器与原生文件上传胶囊交互回归', (tester) async {
    await setTestViewport(tester, const Size(390, 844));
    final fakeWs = RetryFakeWebSocket();
    final ctrl = AppController(
      store: MemoryLocalStore(),
      notifier: NoopLocalNotifier(),
      connector: (_, {required headers}) async => fakeWs,
    );
    ctrl.seedForTest(
      config: const ServerConfig(
        name: '主控服务器',
        scheme: 'ws',
        host: '100.64.0.1:8795',
        defaultCwd: '/root/workspace',
      ),
      sessions: [
        SessionSummary(
          sessionId: 's1',
          title: '现有项目会话',
          cwd: '/root/workspace/agy-mobile',
          updatedAt: DateTime(2026, 11, 29, 15, 0),
        ),
      ],
      activeSessionId: 's1',
    );
    await ctrl.connectAndSync();
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();

    // 1) 点左抽屉「新建会话」弹出工作空间选择器
    await tester.tap(find.byTooltip('会话列表'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建会话'));
    await tester.pumpAndSettle();
    expect(find.text('选择项目 / 工作空间'), findsOneWidget);
    expect(find.text('agy-mobile (当前)'), findsOneWidget);
    Navigator.of(tester.element(find.text('选择项目 / 工作空间'))).pop();
    await tester.pumpAndSettle();
    // 关闭左抽屉
    await tester.tapAt(const Offset(360, 400));
    await tester.pumpAndSettle();

    // 2) 点击附件按钮弹出 3 项选择（相册 / 拍照 / 上传文件），选文件后展示文件胶囊并激活发送按钮
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.gaolfun.agymobile/native'),
      (call) async {
        if (call.method == 'pickFile') {
          return <String, dynamic>{
            'name': 'deploy.log',
            'mimeType': 'text/plain',
            'size': 15,
            'base64': 'b2sgZGVwbG95IGxvZw==',
          };
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.gaolfun.agymobile/native'),
        null,
      );
    });

    await tester.tap(find.byTooltip('附加图片'));
    await tester.pumpAndSettle();
    expect(find.text('从相册选取'), findsOneWidget);
    expect(find.text('拍照上传'), findsOneWidget);
    expect(find.text('上传文件'), findsOneWidget);
    await tester.tap(find.text('上传文件'));
    await tester.pumpAndSettle();

    expect(find.textContaining('deploy.log'), findsOneWidget);
    final sendBtn = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.arrow_upward_rounded),
    );
    expect(sendBtn.onPressed, isNotNull);
    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });

  testWidgets('v0.8.6 附件重试/编辑/全屏徽标、工作区 Git/文件预览、@联想、语音听写与一键导入回归', (
    tester,
  ) async {
    await setTestViewport(tester, const Size(390, 844));
    const tinyPngBase64 =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
    final fakeWs = RetryFakeWebSocket();
    final ctrl = AppController(
      store: MemoryLocalStore(),
      notifier: NoopLocalNotifier(),
      connector: (_, {required headers}) async => fakeWs,
    );
    ctrl.seedForTest(
      config: const ServerConfig(
        name: '主控服务器',
        scheme: 'ws',
        host: '100.64.0.1:8795',
        defaultCwd: '/root/workspace/agy-mobile',
      ),
      sessions: [
        SessionSummary(
          sessionId: 's1',
          title: '工作区回归会话',
          cwd: '/root/workspace/agy-mobile',
          updatedAt: DateTime(2026, 11, 29, 15, 20),
        ),
      ],
      activeSessionId: 's1',
      messagesBySession: {
        's1': [
          ChatMessage(
            id: 'u-file-only',
            role: ChatRole.user,
            text: '',
            files: const [
              ChatFileAttachment(
                name: 'notes.md',
                mimeType: 'text/markdown',
                sizeBytes: 12,
                textContent: '# Demo\n',
              ),
            ],
            createdAt: DateTime(2026, 11, 29, 15, 21),
          ),
          ChatMessage(
            id: 'a-1',
            role: ChatRole.assistant,
            text: '已收到文件',
            createdAt: DateTime(2026, 11, 29, 15, 22),
          ),
        ],
      },
    );
    await ctrl.connectAndSync();
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();

    // 1) 纯文件末轮快捷重试：按钮可见，点击后透传原文件 resource 块
    expect(find.text('重试'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(fakeWs.sentPrompts.length, 1);
    final retryBlocks = fakeWs.sentPrompts.single['prompt'] as List<dynamic>;
    expect(retryBlocks.any((b) => (b as Map)['type'] == 'resource'), isTrue);

    // 2) 长按纯文件气泡「编辑并重发」带回文件附件到待发区
    await tester.longPress(find.textContaining('notes.md').first);
    await tester.pumpAndSettle();
    expect(find.text('将一并带回 1 个文件附件'), findsOneWidget);
    await tester.tap(find.text('重新附加附件编辑'));
    await tester.pumpAndSettle();

    // 3) 全屏编辑弹窗徽标区分图片与文件数量（先点全屏按钮验证已带回的文件显示「文件 x1」）
    await tester.tap(find.byTooltip('全屏编辑'));
    await tester.pumpAndSettle();
    expect(find.textContaining('文件 x1'), findsOneWidget);
    Navigator.of(tester.element(find.textContaining('文件 x1'))).pop();
    await tester.pumpAndSettle();

    // 4) 顶栏更多 -> 工作区与 Git -> 切项目文件 Tab -> 预览并 @引用回输入框
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('工作区与 Git'));
    await tester.pumpAndSettle();
    expect(find.text('工作区与 Git（0 Token）'), findsOneWidget);
    expect(find.textContaining('分支：main'), findsOneWidget);
    expect(find.text('lib/main.dart'), findsOneWidget);

    await tester.tap(find.textContaining('项目文件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('main.dart').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('void main() => runApp();'), findsOneWidget);
    await tester.tap(find.text('引用').last);
    await tester.pumpAndSettle();

    final textField = tester.widget<TextField>(find.byType(TextField).last);
    expect(textField.controller?.text, contains('@lib/main.dart'));

    // 5) 语音听写按钮调用原生通道并接收 onVoiceResult 实时写回输入框
    var voiceStarted = false;
    const nativeCh = MethodChannel('com.gaolfun.agymobile/native');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      nativeCh,
      (call) async {
        if (call.method == 'startVoiceInput') {
          voiceStarted = true;
          return true;
        }
        if (call.method == 'stopVoiceInput') return true;
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        nativeCh,
        null,
      );
    });

    await tester.tap(find.byTooltip('语音输入'));
    await tester.pump();
    expect(voiceStarted, isTrue);

    final voiceCodec = const StandardMethodCodec();
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      nativeCh.name,
      voiceCodec.encodeMethodCall(
        const MethodCall('onVoiceResult', {'text': '帮我看下日志', 'isFinal': true}),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(textField.controller?.text, contains('帮我看下日志'));

    // 6) SettingsScreen 剪贴板一键导入 agy://connect?...
    final importLink = encodeServerImportLink(
      const ServerConfig(
        name: '新测试节点',
        scheme: 'wss',
        host: '100.64.9.9:8795',
        defaultCwd: '/srv/demo',
      ),
      'tok-imported-99',
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': importLink};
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

    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: SettingsScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('剪贴板导入'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('剪贴板导入'));
    await tester.pumpAndSettle();
    expect(find.text('100.64.9.9:8795'), findsOneWidget);
    expect(find.text('/srv/demo'), findsOneWidget);

    // 7) 同时带图片与文件附件时全屏编辑框显示「图 x1 · 文件 x2」
    final editCtrl = TextEditingController(text: tinyPngBase64.substring(0, 8));
    addTearDown(editCtrl.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              onPressed: () => showExpandedComposerSheet(
                context: ctx,
                controller: ctrl,
                inputController: editCtrl,
                pendingImageCount: 1,
                pendingFileCount: 2,
                onDraftChanged: (_) {},
                onSend: () {},
              ),
              child: const Text('打开混合附件编辑器'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开混合附件编辑器'));
    await tester.pumpAndSettle();
    expect(find.textContaining('图 x1 · 文件 x2'), findsOneWidget);
    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });

  testWidgets('v0.8.7 语音状态条与切后台/切会话自动停麦、Deep Link 弹窗、安全分享分层、新增服导入与多目录详情回归', (
    tester,
  ) async {
    await setTestViewport(tester, const Size(390, 844));
    final fakeWs = RetryFakeWebSocket();
    final ctrl = AppController(
      store: MemoryLocalStore(),
      notifier: NoopLocalNotifier(),
      connector: (_, {required headers}) async => fakeWs,
    );
    ctrl.seedForTest(
      config: const ServerConfig(
        name: '主控服务器',
        scheme: 'ws',
        host: '100.64.0.1:8795',
        defaultCwd: '/root/workspace/agy-mobile',
      ),
      sessions: [
        SessionSummary(
          sessionId: 's1',
          title: '会话 A',
          cwd: '/root/workspace/agy-mobile',
          updatedAt: DateTime(2026, 11, 29, 15, 20),
        ),
        SessionSummary(
          sessionId: 's2',
          title: '会话 B',
          cwd: '/root/workspace/demo-service',
          updatedAt: DateTime(2026, 11, 29, 15, 10),
        ),
      ],
      activeSessionId: 's1',
    );
    await ctrl.connectAndSync();

    // 1) 创建带关联目录的新会话，点顶栏标题展示已关联目录
    await ctrl.createNewSession(
      cwd: '/root/workspace/agy-mobile',
      additionalDirectories: const ['/root/workspace/agy-acp-bridge'],
    );
    var stopVoiceCalls = 0;
    const nativeCh = MethodChannel('com.gaolfun.agymobile/native');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      nativeCh,
      (call) async {
        if (call.method == 'startVoiceInput') return true;
        if (call.method == 'stopVoiceInput') {
          stopVoiceCalls++;
          return true;
        }
        if (call.method == 'getInitialDeepLink') return null;
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        nativeCh,
        null,
      );
    });

    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();

    await tester.tap(find.text('新对话'));
    await tester.pumpAndSettle();
    expect(find.text('已关联目录 (1)'), findsOneWidget);
    expect(find.text('/root/workspace/agy-acp-bridge'), findsOneWidget);
    Navigator.of(tester.element(find.text('已关联目录 (1)'))).pop();
    await tester.pumpAndSettle();

    // 2) 开启语音显示脉冲状态条，收到原生 onVoiceStopped 后自动复位隐藏状态条
    await tester.tap(find.byTooltip('语音输入'));
    await tester.pumpAndSettle();
    expect(find.textContaining('正在中文端侧听写'), findsOneWidget);

    const codec = StandardMethodCodec();
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      nativeCh.name,
      codec.encodeMethodCall(const MethodCall('onVoiceStopped')),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('正在中文端侧听写'), findsNothing);

    // 3) 再次开启语音后切会话，自动触发 stopVoiceInput 并隐藏状态条防串台
    await tester.tap(find.byTooltip('语音输入'));
    await tester.pumpAndSettle();
    expect(find.textContaining('正在中文端侧听写'), findsOneWidget);
    await ctrl.selectSession('s2');
    await tester.pumpAndSettle();
    expect(stopVoiceCalls, greaterThanOrEqualTo(1));
    expect(find.textContaining('正在中文端侧听写'), findsNothing);

    // 4) 收到系统 onDeepLink 唤起确认导入弹窗
    final deepLink = encodeServerImportLink(
      const ServerConfig(
        name: '深链节点',
        scheme: 'wss',
        host: '100.64.8.8:8795',
        defaultCwd: '/srv/deep',
      ),
      'tok-deep-1',
    );
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      nativeCh.name,
      codec.encodeMethodCall(MethodCall('onDeepLink', deepLink)),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(find.text('导入服务器连接配置'), findsOneWidget);
    expect(find.textContaining('100.64.8.8:8795'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    // 5) SettingsScreen 分享分层（不含 Token 复制）与新增服务器弹窗剪贴板导入
    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData' && call.arguments is Map) {
          copiedText = (call.arguments as Map)['text'] as String?;
          return null;
        }
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': deepLink};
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

    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: SettingsScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip('复制一键配置串'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byTooltip('复制一键配置串'));
    await tester.pumpAndSettle();
    expect(find.text('仅复制地址配置（不含 Token）'), findsOneWidget);
    expect(find.text('复制完整配置（含明文 Token）'), findsOneWidget);
    await tester.tap(find.text('仅复制地址配置（不含 Token）'));
    await tester.pumpAndSettle();
    expect(copiedText, isNotNull);
    expect(copiedText!.contains('token='), isFalse);

    // 打开新增服务器档案弹窗 -> 点「剪贴板导入」自动填入主机与目录
    await tester.scrollUntilVisible(
      find.text('新增服务器'),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('新增服务器'));
    await tester.pumpAndSettle();
    expect(find.text('新增服务器档案'), findsOneWidget);
    await tester.tap(find.text('剪贴板导入').last);
    await tester.pumpAndSettle();
    expect(find.text('100.64.8.8:8795'), findsOneWidget);
    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });

  testWidgets('v0.9.0 任务清单、Elicitation 问答卡、结构化工具卡、命令分组、免审开关、运行中插话与官方额度窄屏零溢出回归', (
    tester,
  ) async {
    await setTestViewport(tester, const Size(375, 667));
    final fakeWs = RetryFakeWebSocket();
    final ctrl = AppController(
      store: MemoryLocalStore(),
      notifier: NoopLocalNotifier(),
      connector: (_, {required headers}) async => fakeWs,
    );
    ctrl.seedForTest(
      config: const ServerConfig(
        name: '主控服务器',
        scheme: 'ws',
        host: '100.64.0.1:8795',
        defaultCwd: '/root/workspace/agy-mobile',
      ),
      phase: ConnectionPhase.connected,
      sessions: [
        SessionSummary(
          sessionId: 's1',
          title: 'v0.9.0 综合验证',
          cwd: '/root/workspace/agy-mobile',
          updatedAt: DateTime(2026, 11, 29, 17, 30),
        ),
      ],
      activeSessionId: 's1',
      models: const [
        SelectOption(id: 'orchestrator', name: 'Orchestrator'),
      ],
      currentModelId: 'orchestrator',
      thoughtLevels: const [],
      planSteps: const [
        PlanStepItem(content: '升级后端桥接', status: 'completed'),
        PlanStepItem(content: '渲染手机端组件', status: 'in_progress'),
      ],
      elicitations: const [
        ElicitationRequestItem(
          rpcId: 7701,
          sessionId: 's1',
          message: '请选择发布渠道',
          fields: [
            ElicitationField(
              key: 'channel',
              title: '发布渠道',
              type: ElicitationFieldType.singleChoice,
              required: true,
              options: [
                ElicitationOption(value: 'beta', label: '测试版'),
                ElicitationOption(value: 'stable', label: '正式版'),
              ],
            ),
          ],
        ),
      ],
      messagesBySession: {
        's1': [
          ChatMessage(
            id: 'a-tools',
            role: ChatRole.assistant,
            text: '工具调用已完成。',
            toolCalls: const [
              ToolCallItem(
                toolCallId: 'tc-cmd',
                title: 'Run tests',
                kind: 'execute',
                status: 'completed',
                structured: ToolStructuredDetail(
                  type: ToolDetailType.shell,
                  command: 'flutter test',
                  exitCode: 0,
                  output: 'All tests passed!',
                ),
              ),
              ToolCallItem(
                toolCallId: 'tc-mcp',
                title: 'mcp_kb_bm_search',
                status: 'completed',
                structured: ToolStructuredDetail(
                  type: ToolDetailType.mcp,
                  mcpServer: 'kb',
                  mcpTool: 'bm_search',
                ),
              ),
            ],
            createdAt: DateTime(2026, 11, 29, 17, 31),
          ),
        ],
      },
      accountQuota: AccountQuotaReport(
        items: [
          AccountQuotaItem(
            pool: 'Gemini Models',
            window: 'Five Hour Limit Remaining',
            remainingPct: 96,
            resetAt: DateTime.utc(2026, 11, 29, 21, 17),
          ),
        ],
        fetchedAt: DateTime.utc(2026, 11, 29, 17, 30),
      ),
    );
    ctrl.slashCommands = const [
      SlashCommandOption(name: 'plan', description: '制定方案'),
      SlashCommandOption(name: 'delivery-gate', description: '交付质检技能'),
    ];

    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();

    // 1) 无思考档位模型自动隐藏「思考深度」胶囊
    expect(find.text('思考深度'), findsNothing);

    // 2) 任务清单进度条可见且可展开
    expect(find.text('任务清单 1/2'), findsOneWidget);
    await tester.tap(find.text('任务清单 1/2'));
    await tester.pumpAndSettle();
    expect(find.text('升级后端桥接'), findsOneWidget);

    // 3) 结构化工具卡片展示 exit 0 与 MCP 徽章
    expect(find.text('exit 0'), findsOneWidget);
    expect(find.text('MCP'), findsOneWidget);

    // 4) Elicitation 问答表单可见且可提交
    expect(find.text('请选择发布渠道'), findsOneWidget);
    await tester.tap(find.text('正式版'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('提交回答'));
    await tester.pumpAndSettle();
    expect(ctrl.currentElicitation, isNull);

    // 5) 全部命令弹窗按「内置命令」与「自定义技能」分组展示
    final barScroll = find.descendant(
      of: find.byType(ComposerBar),
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.right,
      ),
    );
    await tester.scrollUntilVisible(
      find.text('全部命令'),
      120,
      scrollable: barScroll,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部命令'));
    await tester.pumpAndSettle();
    expect(find.textContaining('内置命令 (1)'), findsOneWidget);
    expect(find.textContaining('自定义技能 (1)'), findsOneWidget);
    Navigator.of(tester.element(find.textContaining('内置命令 (1)'))).pop();
    await tester.pumpAndSettle();

    // 6) 运行中提供「立即插话纠偏」与「排队发送」双按钮（375px 零溢出）
    ctrl.isSending = true;
    ctrl.seedForTest(phase: ConnectionPhase.connected);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '补充要求');
    await tester.pumpAndSettle();
    expect(find.byTooltip('立即插话纠偏'), findsOneWidget);
    expect(find.byTooltip('排队发送'), findsOneWidget);

    // 7) 用量页展示官方账号剩余额度卡片（375px 零溢出）
    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: UsageStatsScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('官方账号剩余额度'), findsOneWidget);
    expect(find.text('96%'), findsOneWidget);
    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });

  testWidgets(
      'v0.10.0 全套 375x667 窄屏回归：上下文额度聚合/置顶、模型思考一体、时间线保序与工具抽屉、多审批1/N、目录树行号@引用、重命名归档、引用追问与断连诊断',
      (tester) async {
    await setTestViewport(tester, const Size(375, 667));
    final fakeWs = RetryFakeWebSocket();
    final ctrl = AppController(
      store: MemoryLocalStore(),
      notifier: NoopLocalNotifier(),
      connector: (_, {required headers}) async => fakeWs,
    );
    final longOutput = List.generate(40, (i) => 'line_$i: ok').join('\n');
    ctrl.seedForTest(
      config: const ServerConfig(
        name: '主控服务器',
        scheme: 'ws',
        host: '100.64.0.1:8795',
        defaultCwd: '/root/workspace/agy-mobile',
      ),
    );
    await ctrl.connectAndSync();
    ctrl.seedForTest(
      phase: ConnectionPhase.connected,
      sessions: [
        SessionSummary(
          sessionId: 's1',
          title: '原始服务端标题',
          cwd: '/root/workspace/agy-mobile',
          updatedAt: DateTime(2026, 11, 29, 18, 0),
        ),
        SessionSummary(
          sessionId: 's2',
          title: '待归档旧会话',
          cwd: '/root/workspace/agy-mobile',
          updatedAt: DateTime(2026, 11, 28, 18, 0),
        ),
      ],
      activeSessionId: 's1',
      activeContextTokens: 240000,
      activeContextLimit: 1000000,
      models: const [
        SelectOption(id: 'gemini-4-neon-high', name: 'Gemini 4 Neon'),
        SelectOption(id: 'claude-opus-5-5-high', name: 'Claude Opus 5.5'),
        SelectOption(id: 'gpt-5-codex', name: 'GPT-5 Codex'),
        SelectOption(id: 'orchestrator', name: 'Orchestrator'),
      ],
      currentModelId: 'gemini-4-neon-high',
      thoughtLevels: const [
        SelectOption(id: 'low', name: 'Low'),
        SelectOption(id: 'high', name: 'High'),
      ],
      currentThoughtLevel: 'high',
      accountQuota: AccountQuotaReport(
        items: [
          AccountQuotaItem(
            pool: 'Gemini Models',
            window: 'Five Hour Limit Remaining',
            remainingPct: 88,
            resetAt: DateTime.utc(2026, 11, 29, 22, 0),
          ),
        ],
        fetchedAt: DateTime.utc(2026, 11, 29, 18, 0),
      ),
      permissions: const [
        PermissionRequestItem(
          rpcId: 101,
          sessionId: 's1',
          title: '执行终端命令',
          detail: '{"command":"flutter analyze"}',
          options: [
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
        ),
        PermissionRequestItem(
          rpcId: 102,
          sessionId: 's1',
          title: '编辑文件',
          detail: '{"file_path":"lib/main.dart","old_string":"a","new_string":"b"}',
          options: [
            PermissionOptionItem(
              optionId: 'allow_once',
              name: 'Allow once',
              kind: 'allow_once',
            ),
          ],
        ),
      ],
      messagesBySession: {
        's1': [
          ChatMessage(
            id: 'comp-1',
            role: ChatRole.system,
            text: '已压缩早期对话上下文',
            isCompaction: true,
            createdAt: DateTime(2026, 11, 29, 17, 58),
          ),
          ChatMessage(
            id: 'a-v10',
            role: ChatRole.assistant,
            thinking: '先梳理时间线块顺序与多工具聚合。',
            thinkingDurationMs: 2400,
            turnDurationMs: 4200,
            modelName: 'gemini-4-neon-high',
            turnInputTokens: 1200,
            turnOutputTokens: 360,
            turnCacheReadTokens: 8400,
            toolCalls: [
              ToolCallItem(
                toolCallId: 'tc-1',
                title: '读取配置',
                status: 'completed',
                structured: ToolStructuredDetail(
                  type: ToolDetailType.shell,
                  command: 'cat pubspec.yaml',
                  exitCode: 0,
                  output: 'name: agy_mobile',
                  fullOutput: longOutput,
                  rawInputJson: '{"command":"cat pubspec.yaml"}',
                ),
              ),
              const ToolCallItem(
                toolCallId: 'tc-2',
                title: '检查依赖',
                status: 'completed',
              ),
              const ToolCallItem(
                toolCallId: 'tc-3',
                title: '运行分析',
                status: 'completed',
              ),
            ],
            blocks: const [
              MessageBlock(
                kind: MessageBlockKind.thinking,
                text: '先梳理时间线块顺序与多工具聚合。',
              ),
              MessageBlock(kind: MessageBlockKind.toolCall, toolCallId: 'tc-1'),
              MessageBlock(kind: MessageBlockKind.toolCall, toolCallId: 'tc-2'),
              MessageBlock(kind: MessageBlockKind.toolCall, toolCallId: 'tc-3'),
              MessageBlock(
                kind: MessageBlockKind.text,
                text: '核查完成。\n\n```dart\nfinal ready = true;\n```',
              ),
            ],
            text: '核查完成。\n\n```dart\nfinal ready = true;\n```',
            createdAt: DateTime(2026, 11, 29, 18, 1),
          ),
        ],
      },
    );
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();

    // 1) 多条权限审批 1/2 切换
    expect(find.text('1/2'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.chevron_right_rounded));
    await tester.pumpAndSettle();
    expect(find.text('2/2'), findsOneWidget);
    expect(find.textContaining('编辑文件'), findsOneWidget);

    // 2) 上下文胶囊 -> ContextQuotaSheet 聚合面板（含官方剩余额度与一键 /compact）
    await tester.tap(find.text('上下文 24%'));
    await tester.pumpAndSettle();
    expect(find.text('上下文与额度'), findsOneWidget);
    expect(find.text('官方账号剩余额度'), findsOneWidget);
    expect(find.text('88%'), findsOneWidget);
    await tester.tap(find.text('填入 /compact'));
    await tester.pumpAndSettle();
    expect(find.text('/compact '), findsOneWidget);

    // 清空输入框，验证引用追问插入 `> ` 引用块
    await tester.enterText(find.widgetWithText(TextField, '输入指令，/ 或 @…'), '');
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.format_quote_rounded));
    await tester.pumpAndSettle();
    final quotedField = tester.widget<TextField>(
      find.widgetWithText(TextField, '输入指令，/ 或 @…'),
    );
    expect(quotedField.controller?.text, contains('> 核查完成。'));

    // 3) 模型胶囊 -> CombinedModelSheet 分组、搜索与底部联动思考深度
    await tester.tap(find.text('Gemini 4 Neon'));
    await tester.pumpAndSettle();
    expect(find.text('模型与思考深度'), findsOneWidget);
    expect(find.text('Gemini (1)'), findsOneWidget);
    expect(find.text('Claude (1)'), findsOneWidget);
    expect(find.text('GPT (1)'), findsOneWidget);
    expect(find.text('Orchestrator (1)'), findsOneWidget);
    expect(find.text('思考深度'), findsOneWidget);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();

    // 4) 工具折叠组展开 -> 点击工具卡打开 ToolCallSheet 全屏抽屉
    await tester.ensureVisible(find.textContaining('已执行 3 项操作'));
    await tester.tap(find.textContaining('已执行 3 项操作'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('cat pubspec.yaml'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('cat pubspec.yaml'));
    await tester.pumpAndSettle();
    expect(find.textContaining('line_0: ok'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('line_39: ok'),
      120,
      scrollable: find.descendant(
        of: find.byType(ToolCallSheet),
        matching: find.byType(Scrollable),
      ).first,
    );
    expect(find.textContaining('line_39: ok'), findsOneWidget);
    Navigator.of(tester.element(find.textContaining('line_39: ok'))).pop();
    await tester.pumpAndSettle();

    // 5) 压缩分割条与轮次指标页脚
    expect(find.text('已压缩早期对话上下文'), findsOneWidget);
    expect(find.textContaining('用时 4s · Neon'), findsOneWidget);

    // 6) 会话本地重命名与归档折叠（「显示已归档」切换）
    await tester.tap(find.byTooltip('会话列表'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('会话操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名（本地别名）'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '我的别名会话');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('我的别名会话'), findsWidgets);

    await tester.tap(find.byTooltip('会话操作').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('归档隐藏（本地）'));
    await tester.pumpAndSettle();
    expect(find.text('待归档旧会话'), findsNothing);
    expect(find.text('显示已归档 (1)'), findsOneWidget);
    await tester.tap(find.text('显示已归档 (1)'));
    await tester.pumpAndSettle();
    expect(find.text('待归档旧会话'), findsOneWidget);
    // 关闭左抽屉
    await tester.tapAt(const Offset(360, 400));
    await tester.pumpAndSettle();

    // 7) 工作区目录树与预览勾选起止行号 @path:L1-L2 引用
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('工作区与 Git'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('项目文件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('main.dart').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('1').last);
    await tester.pump();
    await tester.tap(find.text('2').last);
    await tester.pumpAndSettle();
    expect(find.text('引用 L1-L2'), findsOneWidget);
    await tester.tap(find.text('引用 L1-L2'));
    await tester.pumpAndSettle();
    final afterRangeField = tester.widget<TextField>(
      find.widgetWithText(TextField, '输入指令，/ 或 @…'),
    );
    expect(afterRangeField.controller?.text, contains('@lib/main.dart:L1-L2'));

    // 8) 断连人性化诊断卡片
    ctrl.seedForTest(phase: ConnectionPhase.error);
    ctrl.errorMessage = 'HTTP 401 Unauthorized';
    await tester.pumpAndSettle();
    expect(find.text('Token 鉴权失败（401）'), findsOneWidget);
    await tester.tap(find.text('排查'));
    await tester.pumpAndSettle();
    expect(find.textContaining('原始报错：HTTP 401 Unauthorized'), findsOneWidget);

    // 9) UsageStatsScreen 官方剩余额度置顶校验（位于时间分段切换上方）
    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: UsageStatsScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('官方账号剩余额度')).dy,
      lessThan(tester.getTopLeft(find.text('今日')).dy),
    );

    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });

  testWidgets('v0.10.1 链接单击打开、file://文档行号预览、助手内嵌图片放大与用户文件附件点击预览回归', (
    tester,
  ) async {
    await setTestViewport(tester, const Size(375, 667));
    const tinyPngBase64 =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
    final openedUrls = <String>[];
    const nativeCh = MethodChannel('com.gaolfun.agymobile/native');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      nativeCh,
      (call) async {
        if (call.method == 'openUrl' && call.arguments is Map) {
          openedUrls.add((call.arguments as Map)['url'] as String);
          return true;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        nativeCh,
        null,
      );
    });

    // 1) sanitizeMarkdownHref 去除中文尾部标点 + parseFileLinkHref 解析行号段
    expect(
      sanitizeMarkdownHref('https://example.com/a.ipa）。'),
      'https://example.com/a.ipa',
    );
    final parsedFile = parseFileLinkHref(
      'file:///root/workspace/demo/lib/main.dart#L1-L2',
    );
    expect(parsedFile.path, '/root/workspace/demo/lib/main.dart');
    expect(parsedFile.startLine, 1);
    expect(parsedFile.endLine, 2);

    final fakeWs = RetryFakeWebSocket();
    final ctrl = AppController(
      store: MemoryLocalStore(),
      notifier: NoopLocalNotifier(),
      connector: (_, {required headers}) async => fakeWs,
    );
    ctrl.seedForTest(
      config: const ServerConfig(
        name: '主控服务器',
        scheme: 'ws',
        host: '100.64.0.1:8795',
        defaultCwd: '/root/workspace/demo',
      ),
      sessions: [
        SessionSummary(
          sessionId: 's1',
          title: '链接与附件测试',
          cwd: '/root/workspace/demo',
          updatedAt: DateTime(2026, 11, 30, 0, 10),
        ),
      ],
      activeSessionId: 's1',
      messagesBySession: {
        's1': [
          ChatMessage(
            id: 'u-doc',
            role: ChatRole.user,
            text: '看下我发的文件',
            files: const [
              ChatFileAttachment(
                name: 'report.txt',
                mimeType: 'text/plain',
                sizeBytes: 18,
                textContent: 'LINE_ONE\nLINE_TWO',
              ),
            ],
            createdAt: DateTime(2026, 11, 30, 0, 10),
          ),
          ChatMessage(
            id: 'a-rich-links',
            role: ChatRole.assistant,
            text:
                '[点击下载](https://example.com/app.ipa)\n\n'
                '[main.dart](file:///root/workspace/demo/lib/main.dart#L1-L2)\n\n'
                '![内嵌示例图](data:image/png;base64,$tinyPngBase64)',
            createdAt: DateTime(2026, 11, 30, 0, 11),
          ),
        ],
      },
    );
    await ctrl.connectAndSync();
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();

    // 2) 点击用户文件附件胶囊弹出原文预览抽屉
    await tester.tap(find.textContaining('report.txt'));
    await tester.pumpAndSettle();
    expect(find.textContaining('LINE_ONE'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();

    // 3) 点击助手回复内嵌 data:image 图片弹出全屏预览
    await tester.tap(find.byType(Image).first);
    await tester.pumpAndSettle();
    expect(find.byTooltip('关闭预览'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭预览'));
    await tester.pumpAndSettle();

    // 4) 点击外链触发原生 openUrl 通道（不被 SelectableText 吞事件）
    await tester.tap(find.text('点击下载', findRichText: true));
    await tester.pumpAndSettle();
    expect(openedUrls, ['https://example.com/app.ipa']);

    // 5) 点击 file://#L1-L2 文档链接直接打开只读预览抽屉并展示行号标签 L1-L2
    await tester.tap(find.text('main.dart', findRichText: true));
    await tester.pumpAndSettle();
    expect(find.text('L1-L2'), findsOneWidget);
    expect(find.textContaining('void main() => runApp();'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });

  testWidgets(
      'v0.10.2 方案A刷新反馈回归：顶部同步条、抽屉刷新、历史重载与用量统计轻提示胶囊 (375x667)',
      (tester) async {
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // 1) 相对更新时间格式化单测
    final baseNow = DateTime(2026, 11, 30, 12, 30, 0);
    expect(
      formatRelativeSyncTime(DateTime(2026, 11, 30, 12, 29, 55), now: baseNow),
      '刚刚更新',
    );
    expect(
      formatRelativeSyncTime(DateTime(2026, 11, 30, 12, 29, 30), now: baseNow),
      '30 秒前更新',
    );
    expect(
      formatRelativeSyncTime(DateTime(2026, 11, 30, 12, 25, 0), now: baseNow),
      '5 分钟前更新',
    );

    final fakeWs = RetryFakeWebSocket();
    final ctrl = AppController(
      store: MemoryLocalStore(),
      notifier: NoopLocalNotifier(),
      connector: (_, {required headers}) async => fakeWs,
    );
    ctrl.seedForTest(
      config: const ServerConfig(
        name: '主控服务器',
        scheme: 'ws',
        host: '100.64.0.1:8795',
        defaultCwd: '/root/workspace/demo',
      ),
      sessions: [
        SessionSummary(
          sessionId: 's1',
          title: '刷新反馈会话',
          cwd: '/root/workspace/demo',
          updatedAt: DateTime(2026, 11, 30, 0, 20),
        ),
      ],
      activeSessionId: 's1',
      messagesBySession: {
        's1': [
          ChatMessage(
            id: 'm1',
            role: ChatRole.assistant,
            text: '已有历史消息，测试顶部同步条与重载提示',
            createdAt: DateTime(2026, 11, 30, 0, 21),
          ),
        ],
      },
    );
    await ctrl.connectAndSync();
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();

    // 2) 聊天页已有消息重载进行中：显示顶部 2.5px 细同步条 + 「正在同步历史消息…」
    ctrl.isLoadingHistory = true;
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    ctrl.notifyListeners();
    await tester.pump();
    expect(find.text('正在同步历史消息…'), findsOneWidget);
    ctrl.isLoadingHistory = false;
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    ctrl.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('正在同步历史消息…'), findsNothing);

    // 3) 顶栏更多菜单点「重新加载历史」→ 弹出轻提示胶囊
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新加载历史'));
    await tester.pumpAndSettle();
    expect(find.textContaining('历史已'), findsOneWidget);

    // 4) 打开左抽屉点「刷新列表」→ 弹出「已刷新 · 共 1 个会话」胶囊
    await tester.tap(find.byTooltip('会话列表'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('刷新列表'));
    await tester.pumpAndSettle();
    expect(find.text('已刷新 · 共 1 个会话'), findsOneWidget);

    // 5) 进入用量统计页点右上角「刷新统计」→ 弹出「用量统计已更新」胶囊
    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: UsageStatsScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('刷新统计'));
    await tester.pumpAndSettle();
    expect(find.text('用量统计已更新'), findsOneWidget);

    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });
}

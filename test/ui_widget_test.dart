import 'package:agy_mobile/core/acp_models.dart';
import 'package:agy_mobile/core/app_controller.dart';
import 'package:agy_mobile/core/local_store.dart';
import 'package:agy_mobile/main.dart';
import 'package:agy_mobile/ui/bookmarks_screen.dart';
import 'package:agy_mobile/ui/settings_screen.dart';
import 'package:agy_mobile/ui/theme.dart';
import 'package:agy_mobile/ui/usage_stats_screen.dart';
import 'package:agy_mobile/ui/widgets/composer_bar.dart';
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

  testWidgets('v0.5.0 顶栏更多菜单去重校验（仅保留当前会话 4 项操作）', (tester) async {
    await setTestViewport(tester, const Size(390, 844));
    final ctrl = buildRichController();
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    expect(find.text('搜索对话'), findsOneWidget);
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

    await tester.tap(find.text('核验配置'));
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
}

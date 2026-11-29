import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agy_mobile/core/acp_models.dart';
import 'package:agy_mobile/core/app_controller.dart';
import 'package:agy_mobile/core/local_store.dart';
import 'package:agy_mobile/core/ws_transport.dart';
import 'package:agy_mobile/main.dart';
import 'package:agy_mobile/ui/bookmarks_screen.dart';
import 'package:agy_mobile/ui/settings_screen.dart';
import 'package:agy_mobile/ui/theme.dart';
import 'package:agy_mobile/ui/usage_stats_screen.dart';
import 'package:agy_mobile/ui/widgets/composer_bar.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _RetryFakeWebSocket implements AcpWebSocket {
  final StreamController<String> _incoming = StreamController<String>();
  final List<Map<String, dynamic>> sentPrompts = [];

  @override
  Stream<String> get messages => _incoming.stream;

  void _reply(Object id, Map<String, dynamic> result) {
    if (!_incoming.isClosed) {
      _incoming.add(jsonEncode({'jsonrpc': '2.0', 'id': id, 'result': result}));
    }
  }

  @override
  void send(String text) {
    final msg = jsonDecode(text) as Map<String, dynamic>;
    final id = msg['id'];
    final method = msg['method'] as String?;
    final params = (msg['params'] as Map<String, dynamic>?) ?? const {};
    if (id == null) return;
    if (method == 'initialize') {
      _reply(id, {
        'protocolVersion': 1,
        'agentInfo': {'name': 'FakeACP', 'version': '1.0'},
        'agentCapabilities': {
          'loadSession': true,
          'promptCapabilities': {'image': true},
          'sessionCapabilities': {'resume': {}, 'load': {}, 'list': {}},
        },
      });
    } else if (method == 'session/list') {
      _reply(id, {'sessions': const []});
    } else if (method == 'session/resume' || method == 'session/load') {
      _reply(id, {'sessionId': params['sessionId'] ?? 's1'});
    } else if (method == 'session/prompt') {
      sentPrompts.add(params);
      _reply(id, {'stopReason': 'end_turn'});
    } else {
      _reply(id, const {});
    }
  }

  @override
  void ping() {}

  @override
  Future<void> close() async {
    await _incoming.close();
  }
}

/// 生成 iPhone 15 (390x844) 与 iPhone SE (375x667) 真中文像素截图，
/// 严格校验零 RenderFlex overflow、零文字裁切、零按钮漂移。
void main() {
  setUpAll(() async {
    final latinFile = File(
      '/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf',
    );
    final monoFile = File(
      '/usr/share/fonts/truetype/noto/NotoSansMono-Regular.ttf',
    );
    final cjkFile = File(
      '/usr/share/fonts/truetype/droid/DroidSansFallbackFull.ttf',
    );
    if (!latinFile.existsSync()) return;
    final latinData = ByteData.sublistView(await latinFile.readAsBytes());
    final monoData = monoFile.existsSync()
        ? ByteData.sublistView(await monoFile.readAsBytes())
        : latinData;
    final latinLoader = FontLoader('AgyGoldenLatin')
      ..addFont(Future.value(latinData));
    await latinLoader.load();

    final monoLoader = FontLoader('AgyGoldenMono')
      ..addFont(Future.value(monoData));
    await monoLoader.load();

    final fallbacks = <String>[];
    if (cjkFile.existsSync()) {
      final cjkData = ByteData.sublistView(await cjkFile.readAsBytes());
      final cjkLoader = FontLoader('AgyGoldenCjk')
        ..addFont(Future.value(cjkData));
      await cjkLoader.load();
      fallbacks.add('AgyGoldenCjk');
    }

    AgyTheme.testFontFamily = 'AgyGoldenLatin';
    AgyTheme.testMonoFontFamily = 'AgyGoldenMono';
    AgyTheme.testFontFallback = fallbacks.isEmpty ? null : fallbacks;
  });

  tearDownAll(() {
    AgyTheme.testFontFamily = null;
    AgyTheme.testMonoFontFamily = null;
    AgyTheme.testFontFallback = null;
  });

  Future<void> setViewport(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  List<SlashCommandOption> build31Commands() {
    const names = [
      'plan',
      'compact',
      'clear',
      'grill-me',
      'review',
      'simplify',
      'debug',
      'test',
      'tdd',
      'spike',
      'audit',
      'ops-lifecycle',
      'delivery-gate',
      'github',
      'swarm',
      'goal',
      'schedule',
      'learn',
      'ponytail',
      'grounded-citations',
      'codebase-inspection',
      'systematic-debugging',
      'requesting-code-review',
      'simplify-code',
      'test-driven-development',
      'blocked-page-recovery',
      'installing-cli-tools',
      'git-backed-knowledge-base',
      'subscription-ops',
      'python-debugpy',
      'node-inspect-debugger',
    ];
    return [
      for (var i = 0; i < names.length; i++)
        SlashCommandOption(
          name: names[i],
          description: '内置技能与斜杠命令 #${i + 1}：${names[i]}',
        ),
    ];
  }

  AppController buildRichController({
    bool withPermission = false,
    String themeMode = 'light',
    double textScale = 1.0,
    bool groupByProject = true,
    int activeContextTokens = 0,
    List<BookmarkedMessage> bookmarks = const [],
    BridgeNotifyConfig bridgeNotifyConfig = const BridgeNotifyConfig(),
  }) {
    final ctrl = AppController(store: MemoryLocalStore());
    ctrl.seedForTest(
      config: const ServerConfig(
        name: '主控服务器',
        scheme: 'ws',
        host: '100.64.0.1:8795',
        defaultCwd: '/root',
      ),
      activeServerId: 'default',
      serverProfiles: const [
        ServerProfile(
          id: 'default',
          config: ServerConfig(
            name: '主控服务器',
            scheme: 'ws',
            host: '100.64.0.1:8795',
            defaultCwd: '/root',
          ),
        ),
        ServerProfile(
          id: 'backup',
          config: ServerConfig(
            name: '备用开发机',
            scheme: 'wss',
            host: '100.64.0.2:8795',
            defaultCwd: '/root/workspace',
          ),
        ),
      ],
      phase: ConnectionPhase.connected,
      tierName: 'Google AI Ultra',
      thoughtLevels: const [
        SelectOption(id: 'low', name: '低', description: '快速响应'),
        SelectOption(id: 'medium', name: '中', description: '均衡推理'),
        SelectOption(id: 'high', name: '高', description: '深度思考'),
        SelectOption(id: 'xhigh', name: '极高', description: '复杂攻坚'),
      ],
      currentThoughtLevel: 'high',
      pinnedSessionIds: const {'s1'},
      activeContextTokens: activeContextTokens,
      activeContextLimit: 1000000,
      bookmarks: bookmarks,
      bridgeNotifyConfig: bridgeNotifyConfig,
      preferences: AppPreferences(
        themeMode: themeMode,
        textScale: textScale,
        groupByProject: groupByProject,
      ),
      sessions: [
        SessionSummary(
          sessionId: 's1',
          title: 'Agy 手机端 v0.5.0 稳定性升级',
          cwd: '/root/workspace/agy-mobile',
          updatedAt: DateTime(2026, 11, 29, 14, 20),
          runStatus: SessionRunStatus.running,
        ),
        SessionSummary(
          sessionId: 's4',
          title: '断网续流与防并发重连验证',
          cwd: '/root/workspace/agy-mobile',
          updatedAt: DateTime(2026, 11, 29, 11, 5),
          runStatus: SessionRunStatus.completed,
        ),
        SessionSummary(
          sessionId: 's2',
          title: '机队巡检与 Tailnet 安全核查',
          cwd: '/root/knowledge/paseo-knowledge',
          updatedAt: DateTime(2026, 11, 28, 22, 10),
          runStatus: SessionRunStatus.completed,
        ),
        SessionSummary(
          sessionId: 's3',
          title: 'SPMS 政企交付质检回归',
          cwd: '/root/workspace/SPMS',
          updatedAt: DateTime(2026, 11, 27, 18, 0),
          runStatus: SessionRunStatus.interrupted,
        ),
      ],
      activeSessionId: 's1',
      models: const [
        SelectOption(id: 'gemini-4-neon', name: 'Gemini 4 Neon'),
        SelectOption(id: 'gemini-4-hydrogen', name: 'Gemini 4 Hydrogen'),
        SelectOption(id: 'gemini-3.8-flash', name: 'Gemini 3.8 Flash'),
      ],
      currentModelId: 'gemini-4-neon',
      modes: const [
        SelectOption(id: 'default', name: '默认审批'),
        SelectOption(id: 'accept-edits', name: '自动改文件'),
        SelectOption(id: 'auto', name: '自动执行'),
        SelectOption(id: 'plan', name: '规划模式'),
      ],
      currentModeId: 'default',
      messagesBySession: {
        's1': [
          ChatMessage(
            id: 'm1',
            role: ChatRole.user,
            text: '帮我看一下本机 ACP 桥接是否仅监听内网，并且验证切后台不刷新。',
            createdAt: DateTime(2026, 11, 29, 13, 25),
          ),
          ChatMessage(
            id: 'm2',
            role: ChatRole.assistant,
            thinking: '先核查监听端口与服务状态，再确认客户端回前台走 session/resume 不清空本地缓存。',
            toolCalls: const [
              ToolCallItem(
                toolCallId: 't1',
                title: '检查端口监听 ss -tlnp | grep 8795',
                status: 'completed',
                detail: 'LISTEN 0 511 100.64.0.1:8795',
              ),
              ToolCallItem(
                toolCallId: 't2',
                title: '更新桥接与双缓冲同步配置',
                status: 'completed',
                detail: 'SECRET_ENV_LEAK_COUNT=0',
                fileDiffs: [
                  FileDiffItem(
                    path: 'lib/core/session_sync_mixin.dart',
                    oldText: 'final cache = _messagesBySession[sid];\nclearSession(sid);',
                    newText: 'final staging = _stagingMessages[sid];\n_messagesBySession[sid] = staging;',
                  ),
                  FileDiffItem(
                    path: 'server.mjs',
                    oldText: 'const port = 8080;',
                    newText: 'const port = 8795;\nconst bindHost = "100.64.0.1";',
                  ),
                ],
              ),
            ],
            text: '已完成核查，结果如下：\n\n'
                '- **监听范围**：仅绑定内网网卡 `8795` 端口，公网 0 暴露。\n'
                '- **零刷新重连**：切后台回来优先执行 `session/resume`，本地历史秒开不闪烁。\n\n'
                '```bash\nflutter test --update-goldens\n```',
            createdAt: DateTime(2026, 11, 29, 13, 26),
          ),
        ],
      },
      permissions: withPermission
          ? const [
              PermissionRequestItem(
                rpcId: 42,
                sessionId: 's1',
                title: '执行终端命令',
                detail: 'git status && flutter analyze',
                options: [
                  PermissionOptionItem(
                    optionId: 'allow_once',
                    name: 'Allow once',
                    kind: 'allow_once',
                  ),
                  PermissionOptionItem(
                    optionId: 'allow_always',
                    name: 'Allow always',
                    kind: 'allow_always',
                  ),
                  PermissionOptionItem(
                    optionId: 'reject_once',
                    name: 'Reject',
                    kind: 'reject_once',
                  ),
                ],
              ),
            ]
          : const [],
      logs: [
        DiagLogEntry(
          time: DateTime(2026, 11, 29, 13, 20, 1),
          level: 'INFO',
          message: '正在连接 ws://100.64.0.1:8795 (clientId=agy-ios-demo)',
        ),
        DiagLogEntry(
          time: DateTime(2026, 11, 29, 13, 20, 2),
          level: 'INFO',
          message: '初始化成功: Antigravity ACP Server 1.5.20',
        ),
        DiagLogEntry(
          time: DateTime(2026, 11, 29, 13, 20, 3),
          level: 'INFO',
          message: '已静默附着会话 s1（0 清屏）',
        ),
      ],
    );
    ctrl.slashCommands = build31Commands();
    return ctrl;
  }

  testWidgets('01_setup_guide (iPhone 15 390x844)', (tester) async {
    await setViewport(tester, const Size(390, 844));
    final ctrl = AppController(store: MemoryLocalStore());
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(AgyMobileApp),
      matchesGoldenFile('goldens/01_setup_guide.png'),
    );
    ctrl.dispose();
  });

  testWidgets('02_chat_rich (iPhone 15 390x844)', (tester) async {
    await setViewport(tester, const Size(390, 844));
    final ctrl = buildRichController(
      activeContextTokens: 180000,
      bookmarks: [
        BookmarkedMessage(
          id: 'm2',
          sessionId: 's1',
          sessionTitle: 'Agy 手机端 v0.2.0 UI 升级',
          text: '已完成核查，结果如下',
          savedAt: DateTime(2026, 11, 29, 13, 30),
        ),
      ],
    );
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();
    expect(find.text('上下文 18%'), findsOneWidget);
    expect(find.text('深度: 高'), findsOneWidget);
    expect(find.text('默认审批'), findsOneWidget);
    expect(find.byIcon(Icons.star_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(AgyMobileApp),
      matchesGoldenFile('goldens/02_chat_rich.png'),
    );
    ctrl.dispose();
  });

  testWidgets('03_chat_permission_se (iPhone SE 375x667 窄屏审批)', (tester) async {
    await setViewport(tester, const Size(375, 667));
    final ctrl = buildRichController(withPermission: true);
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(AgyMobileApp),
      matchesGoldenFile('goldens/03_chat_permission_se.png'),
    );
    ctrl.dispose();
  });

  testWidgets('04_session_drawer (iPhone 15 390x844 抽屉默认折叠+运行状态徽标)',
      (tester) async {
    await setViewport(tester, const Size(390, 844));
    final ctrl = buildRichController();
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('会话列表'));
    await tester.pumpAndSettle();
    expect(find.text('Google AI Ultra'), findsOneWidget);
    expect(find.text('置顶会话 (1)'), findsOneWidget);
    expect(find.text('agy-mobile'), findsOneWidget);
    expect(find.text('进行中'), findsWidgets);
    expect(find.text('已完成'), findsOneWidget);
    // 非当前活跃且无运行中任务的其余项目默认保持折叠，避免全部摊开
    expect(find.text('paseo-knowledge'), findsOneWidget);
    expect(find.text('SPMS'), findsOneWidget);
    expect(find.text('机队巡检与 Tailnet 安全核查'), findsNothing);
    expect(find.text('SPMS 政企交付质检回归'), findsNothing);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(AgyMobileApp),
      matchesGoldenFile('goldens/04_session_drawer.png'),
    );
    ctrl.dispose();
  });

  testWidgets('v0.5.0 顶栏更多菜单去重校验（仅保留当前会话 4 项操作）', (tester) async {
    await setViewport(tester, const Size(390, 844));
    final ctrl = buildRichController();
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    expect(find.text('搜索对话'), findsOneWidget);
    expect(find.text('取消置顶会话'), findsOneWidget);
    expect(find.text('导出 Markdown'), findsOneWidget);
    expect(find.text('重新加载历史'), findsOneWidget);
    // 已在左抽屉中提供的全局项不再重复出现在右上角菜单
    expect(find.text('新建会话'), findsNothing);
    expect(find.text('收藏夹'), findsNothing);
    expect(find.text('用量统计'), findsNothing);
    expect(find.text('连接设置与日志'), findsNothing);
    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });

  testWidgets('v0.6.0 显示思考过程与显示工具调用开关即时隐藏/显示对应卡片', (tester) async {
    await setViewport(tester, const Size(390, 844));
    final ctrl = buildRichController();
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();

    // 默认开启：思考过程、工具调用与变更文件卡片均可见
    expect(find.textContaining('思考过程'), findsOneWidget);
    expect(find.textContaining('检查端口监听'), findsOneWidget);
    expect(find.text('变更文件 (2)'), findsOneWidget);

    // 关闭「思考过程」
    await ctrl.updatePreferences(ctrl.preferences.copyWith(showThinking: false));
    await tester.pumpAndSettle();
    expect(find.textContaining('思考过程'), findsNothing);
    expect(find.textContaining('检查端口监听'), findsOneWidget);

    // 关闭「工具调用」
    await ctrl.updatePreferences(ctrl.preferences.copyWith(showToolCalls: false));
    await tester.pumpAndSettle();
    expect(find.textContaining('检查端口监听'), findsNothing);
    expect(find.text('变更文件 (2)'), findsNothing);
    // 正文回复仍清晰展示
    expect(find.textContaining('已完成核查'), findsOneWidget);
    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });

  testWidgets('v0.7.0 斜杠命令联想、左抽屉仅看活跃筛选、宽表横滑与图片来源面板', (tester) async {
    await setViewport(tester, const Size(375, 667));
    final ctrl = buildRichController();
    // 注入一条带 Markdown 链接、宽表格与 1x1 图片的消息验证全场景零溢出
    final tinyPngBase64 =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=';
    ctrl.seedForTest(
      messagesBySession: {
        's1': [
          ChatMessage(
            id: 'img-u',
            role: ChatRole.user,
            text: '看这张截图',
            images: [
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

    // 1) 输入 /co 自动弹出命令联想条，点击填入 /compact
    await tester.enterText(find.byType(TextField), '/co');
    await tester.pumpAndSettle();
    expect(find.text('/compact'), findsOneWidget);
    await tester.tap(find.text('/compact'));
    await tester.pumpAndSettle();
    expect(find.text('/compact '), findsOneWidget);

    // 2) 点击用户图片弹出全屏缩放查看器并可关闭
    await tester.tap(find.byType(Image).first);
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.tap(find.byTooltip('关闭预览'));
    await tester.pumpAndSettle();

    // 3) 点击附加图片弹出相册/拍照双选项菜单
    await tester.tap(find.byTooltip('附加图片'));
    await tester.pumpAndSettle();
    expect(find.text('从相册选取'), findsOneWidget);
    expect(find.text('拍照上传'), findsOneWidget);
    Navigator.of(tester.element(find.text('从相册选取'))).pop();
    await tester.pumpAndSettle();

    // 4) 左抽屉「仅看活跃任务 (1)」筛选正常生效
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

  testWidgets('05_settings (iPhone 15 390x844 浅色设置页)', (tester) async {
    await setViewport(tester, const Size(390, 844));
    final ctrl = buildRichController(themeMode: 'light');
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AgyTheme.light(),
        home: SettingsScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('套餐档位：Google AI Ultra（仅读取官方 ACP 协议公开信息）'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/05_settings.png'),
    );
    ctrl.dispose();
  });

  testWidgets('06_diag_logs (iPhone 15 390x844 诊断日志)', (tester) async {
    await setViewport(tester, const Size(390, 844));
    final ctrl = buildRichController();
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AgyTheme.light(),
        home: DiagnosticLogsScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/06_diag_logs.png'),
    );
    ctrl.dispose();
  });

  testWidgets('07_settings_dark (iPhone 15 390x844 深色设置页)', (tester) async {
    await setViewport(tester, const Size(390, 844));
    final ctrl = buildRichController(themeMode: 'dark', textScale: 1.15);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AgyTheme.light(),
        darkTheme: AgyTheme.dark(),
        themeMode: ThemeMode.dark,
        home: SettingsScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/07_settings_dark.png'),
    );
    ctrl.dispose();
  });

  testWidgets('08_commands_sheet (31 个命令搜索弹窗)', (tester) async {
    await setViewport(tester, const Size(390, 844));
    final ctrl = buildRichController();
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();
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
    expect(find.text('全部命令 (31)'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(AgyMobileApp),
      matchesGoldenFile('goldens/08_commands_sheet.png'),
    );
    ctrl.dispose();
  });

  testWidgets('09_quick_prompts_sheet (常用语管理与填入弹窗)', (tester) async {
    await setViewport(tester, const Size(390, 844));
    final ctrl = buildRichController();
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();
    final barScroll = find.descendant(
      of: find.byType(ComposerBar),
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.right,
      ),
    );
    await tester.scrollUntilVisible(
      find.text('常用语'),
      120,
      scrollable: barScroll,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('常用语'));
    await tester.pumpAndSettle();
    expect(find.text('常用语 (3)'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(AgyMobileApp),
      matchesGoldenFile('goldens/09_quick_prompts_sheet.png'),
    );
    ctrl.dispose();
  });

  testWidgets('10_usage_stats (iPhone 15 390x844 用量统计页)', (tester) async {
    await setViewport(tester, const Size(390, 844));
    final ctrl = buildRichController();
    ctrl.seedForTest(
      usageStats: UsageStatsReport(
        range: '7d',
        totalTurns: 128,
        inputTokens: 148200,
        cacheReadTokens: 2410500,
        outputTokens: 64300,
        cacheHitRate: 0.942,
        sessionCount: 14,
        byModel: const [
          ModelUsageStat(
            model: 'gemini-4-neon-high',
            turns: 72,
            inputTokens: 86400,
            cacheReadTokens: 1620000,
            outputTokens: 39200,
          ),
          ModelUsageStat(
            model: 'gemini-4-hydrogen-high',
            turns: 44,
            inputTokens: 48200,
            cacheReadTokens: 680500,
            outputTokens: 20100,
          ),
          ModelUsageStat(
            model: 'gemini-3.8-flash-medium',
            turns: 12,
            inputTokens: 13600,
            cacheReadTokens: 110000,
            outputTokens: 5000,
          ),
        ],
        updatedAt: DateTime(2026, 11, 29, 14, 30),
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
    expect(find.text('94.2%'), findsOneWidget);
    expect(find.text('纯本地离线账本统计，0 外部接口调用'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/10_usage_stats.png'),
    );
    ctrl.dispose();
  });

  testWidgets('11_diff_viewer (iPhone 15 390x844 红绿 Diff 审查弹窗)',
      (tester) async {
    await setViewport(tester, const Size(390, 844));
    final ctrl = buildRichController();
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();
    await tester.tap(find.text('变更文件 (2)'));
    await tester.pumpAndSettle();
    expect(find.text('变更文件审查 (2)'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(AgyMobileApp),
      matchesGoldenFile('goldens/11_diff_viewer.png'),
    );
    ctrl.dispose();
  });

  testWidgets('12_chat_search_queue (搜索+排队+独立代码块卡片)', (tester) async {
    await setViewport(tester, const Size(390, 844));
    final ctrl = buildRichController();
    ctrl.seedForTest(
      messagesBySession: {
        's1': [
          ChatMessage(
            id: 'sq1',
            role: ChatRole.user,
            text: '请检查 ACP 双缓冲同步逻辑',
            createdAt: DateTime(2026, 11, 29, 14, 10),
          ),
          ChatMessage(
            id: 'sq2',
            role: ChatRole.assistant,
            text: 'ACP 同步已切换为原子替换，示例如下：\n\n'
                '```dart\nFuture<void> syncBuffer() async {\n  await reloadSessionHistory(null, true);\n}\n```',
            createdAt: DateTime(2026, 11, 29, 14, 11),
          ),
        ],
      },
      queuedPrompts: [
        QueuedPromptItem(
          id: 'q1',
          text: '顺便跑一下 flutter analyze 验证零警告',
          createdAt: DateTime(2026, 11, 29, 14, 12),
        ),
        QueuedPromptItem(
          id: 'q2',
          text: '更新 13 张真像素金图并核查排版',
          createdAt: DateTime(2026, 11, 29, 14, 12),
        ),
      ],
    );
    ctrl.isSending = true;
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('搜索对话'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '搜索当前对话…'), 'ACP');
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, '输入指令，切后台不刷新…'),
      '继续下一轮审查',
    );
    await tester.pumpAndSettle();

    expect(find.text('第 1 / 2 条'), findsOneWidget);
    expect(find.text('排队中 (2)'), findsOneWidget);
    expect(find.text('dart'), findsOneWidget);
    expect(find.byTooltip('排队发送'), findsOneWidget);
    expect(find.byTooltip('停止生成'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(AgyMobileApp),
      matchesGoldenFile('goldens/12_chat_search_queue.png'),
    );
    ctrl.dispose();
  });

  testWidgets('13_traffic_monitor (iPhone 15 390x844 原始 ACP 帧监控)',
      (tester) async {
    await setViewport(tester, const Size(390, 844));
    final ctrl = buildRichController();
    ctrl.setCaptureRawTraffic(true);
    ctrl.seedForTest(
      rawTrafficLogs: [
        DiagLogEntry(
          time: DateTime(2026, 11, 29, 14, 25, 1),
          level: 'OUT',
          message:
              '{"jsonrpc":"2.0","id":7,"method":"bridge/stats","params":{"range":"7d"}}',
        ),
        DiagLogEntry(
          time: DateTime(2026, 11, 29, 14, 25, 2),
          level: 'IN',
          message:
              '{"jsonrpc":"2.0","id":7,"result":{"totalTurns":128,"cacheHitRate":0.942}}',
        ),
        DiagLogEntry(
          time: DateTime(2026, 11, 29, 14, 25, 4),
          level: 'OUT',
          message:
              '{"jsonrpc":"2.0","id":8,"method":"session/load","params":{"sessionId":"s1","_bridgeRefresh":true}}',
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AgyTheme.light(),
        home: DiagnosticLogsScreen(
          controller: ctrl,
          initialShowRawTraffic: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('OUT ↑'), findsNWidgets(2));
    expect(find.text('IN ↓'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/13_traffic_monitor.png'),
    );
    ctrl.dispose();
  });

  testWidgets('14_bookmarks (iPhone 15 390x844 收藏夹页)', (tester) async {
    await setViewport(tester, const Size(390, 844));
    final ctrl = buildRichController(
      bookmarks: [
        BookmarkedMessage(
          id: 'bm-1',
          sessionId: 's1',
          sessionTitle: 'Agy 手机端 v0.4.0 UI 升级',
          text: '已完成核心层双缓冲同步与本地提醒升级：\n\n'
              '- 仅在 `session/load` / `session/prompt` 完成推进水位\n'
              '- 收到 `bridge_restarted` 自动清理缓存\n\n'
              '```dart\nawait controller.sendTestLocalNotification();\n```',
          savedAt: DateTime(2026, 11, 29, 15, 18),
        ),
        BookmarkedMessage(
          id: 'bm-2',
          sessionId: 's2',
          sessionTitle: '机队巡检与 Tailnet 安全核查',
          text: '全部节点出口 IP 与端口监听核验正常，0 公网暴露，0 凭据残留。',
          savedAt: DateTime(2026, 11, 28, 22, 15),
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
    expect(find.text('收藏夹 (2)'), findsOneWidget);
    expect(find.text('跳回原会话'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/14_bookmarks.png'),
    );
    ctrl.dispose();
  });

  testWidgets('15_expanded_composer (iPhone 15 390x844 长文本全屏编辑弹窗)',
      (tester) async {
    await setViewport(tester, const Size(390, 844));
    final ctrl = buildRichController(activeContextTokens: 820000);
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, '输入指令，切后台不刷新…'),
      '请协助核查以下 v0.4.0 变更：\n1. 离线任务完成与审批提醒阈值\n2. 上下文占用率预警与 /compact 快捷触发\n3. 收藏夹与长按用户气泡快捷编辑重发',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('全屏编辑'));
    await tester.pumpAndSettle();
    expect(find.text('长文本编辑'), findsOneWidget);
    expect(find.text('清空'), findsOneWidget);
    expect(find.text('完成'), findsOneWidget);
    expect(find.text('发送'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(AgyMobileApp),
      matchesGoldenFile('goldens/15_expanded_composer.png'),
    );
    ctrl.dispose();
  });

  testWidgets('16_notify_settings (iPhone 15 390x844 完成与审批提醒设置)',
      (tester) async {
    await setViewport(tester, const Size(390, 844));
    final ctrl = buildRichController(
      bridgeNotifyConfig: const BridgeNotifyConfig(
        enabled: true,
        minDurationSec: 15,
        onlyWhenDisconnected: true,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AgyTheme.light(),
        home: SettingsScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(
      tester.element(find.text('完成与审批提醒')),
      alignment: 0.04,
    );
    await tester.pumpAndSettle();
    expect(find.text('完成与审批提醒'), findsOneWidget);
    expect(find.text('App 本地横幅提醒'), findsOneWidget);
    expect(find.text('测试提醒'), findsOneWidget);
    expect(find.text('锁屏离线推送'), findsOneWidget);
    expect(find.text('立即 (0s)'), findsOneWidget);
    expect(find.text('15 秒'), findsOneWidget);
    expect(find.text('60 秒'), findsOneWidget);
    expect(find.text('仅离线时推送'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/16_notify_settings.png'),
    );
    ctrl.dispose();
  });

  testWidgets('v0.4.0 interactive flows & narrow 375x667 checks',
      (tester) async {
    await setViewport(tester, const Size(390, 844));
    final ctrl = buildRichController(activeContextTokens: 800000);
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();

    // 上下文芯片点击弹窗并填入 /compact
    await tester.tap(find.text('上下文 80%'));
    await tester.pumpAndSettle();
    expect(find.text('压缩对话上下文'), findsOneWidget);
    await tester.tap(find.text('填入 /compact'));
    await tester.pumpAndSettle();
    expect(find.text('/compact '), findsOneWidget);

    // 长按用户气泡弹出快捷菜单并点击「编辑并重发」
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

    // 窄屏 iPhone SE (375x667) 验证收藏夹与设置页零溢出
    await setViewport(tester, const Size(375, 667));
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
    await setViewport(tester, const Size(390, 844));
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

    // 窄屏 iPhone SE (375x667) 验证新增页面零溢出
    await setViewport(tester, const Size(375, 667));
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

  testWidgets(
      '17_cross_session_permission_se (375x667 跨会话审批归属提示与跳转)',
      (tester) async {
    await setViewport(tester, const Size(375, 667));
    final ctrl = buildRichController();
    ctrl.seedForTest(
      permissions: const [
        PermissionRequestItem(
          rpcId: 99,
          sessionId: 's2',
          title: '允许写入巡检报告',
          detail: 'cat /root/report.md',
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
      ],
    );
    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();

    expect(find.text('来自会话：机队巡检与 Tailnet 安全核查'), findsOneWidget);
    expect(find.text('跳转查看'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(AgyMobileApp),
      matchesGoldenFile('goldens/17_cross_session_permission_se.png'),
    );

    await tester.tap(find.text('跳转查看'));
    await tester.pumpAndSettle();
    expect(ctrl.activeSessionId, 's2');
    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });

  testWidgets(
      'v0.8.0 流式进度文案、无效图片占位与工具详情复制 (375x667)',
      (tester) async {
    await setViewport(tester, const Size(375, 667));
    final ctrl = buildRichController();
    // 1) 关闭工具调用与思考过程时，流式空正文动态展示状态文案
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
    // 无效 base64 显示占位图标，不崩溃
    expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
    // showToolCalls=false 且 toolCalls 非空 -> 正在执行工具 (2)…
    expect(find.text('正在执行工具 (2)…'), findsOneWidget);

    // 开启 showToolCalls，保持 showThinking=false -> 正在思考…
    await ctrl.updatePreferences(
      ctrl.preferences.copyWith(showThinking: false, showToolCalls: true),
    );
    await tester.pump();
    expect(find.text('正在思考…'), findsOneWidget);

    // 2) 展开工具详情后点击复制图标弹出轻提示
    await tester.tap(find.text('核验配置'));
    await tester.pump();
    expect(find.byTooltip('复制工具详情'), findsOneWidget);
    await tester.tap(find.byTooltip('复制工具详情'));
    await tester.pump();
    expect(find.text('已复制工具详情'), findsOneWidget);

    // 开启 showThinking=true -> 正在生成回复…
    await ctrl.updatePreferences(
      ctrl.preferences.copyWith(showThinking: true, showToolCalls: true),
    );
    await tester.pump();
    expect(find.text('正在生成回复…'), findsOneWidget);

    // 3) ComposerBar 待发送图片为无效 base64 时也安全展示占位图标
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
    await setViewport(tester, const Size(375, 667));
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

    // 点击 Markdown 链接（测试环境无原生浏览器返回 false，自动复制并弹提示）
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
    await setViewport(tester, const Size(375, 667));
    final fakeWs = _RetryFakeWebSocket();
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

    // 仅最后一条助手回复显示「重试」
    expect(find.text('重试'), findsOneWidget);

    // 发送中时不显示「重试」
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

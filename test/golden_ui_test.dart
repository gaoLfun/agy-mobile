import 'dart:io';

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

  final setViewport = setTestViewport;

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
    expect(find.text('docs-hub'), findsOneWidget);
    expect(find.text('demo-service'), findsOneWidget);
    expect(find.text('机队巡检与 Tailnet 安全核查'), findsNothing);
    expect(find.text('Demo 服务交付质检回归'), findsNothing);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(AgyMobileApp),
      matchesGoldenFile('goldens/04_session_drawer.png'),
    );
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
}

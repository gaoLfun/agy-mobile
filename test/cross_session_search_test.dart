import 'package:agy_mobile/core/acp_models.dart';
import 'package:agy_mobile/core/app_controller.dart';
import 'package:agy_mobile/core/local_store.dart';
import 'package:agy_mobile/core/local_store_search.dart';
import 'package:agy_mobile/main.dart';
import 'package:agy_mobile/ui/chat_screen.dart';
import 'package:agy_mobile/ui/theme.dart';
import 'package:agy_mobile/ui/widgets/global_search_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'ui_test_helpers.dart';

void main() {
  test('AgyTheme 缓存浅色与深色 ThemeData 单例并在字体覆写变化时自动重建', () {
    final light1 = AgyTheme.light();
    final light2 = AgyTheme.light();
    final dark1 = AgyTheme.dark();
    final dark2 = AgyTheme.dark();

    expect(identical(light1, light2), isTrue);
    expect(identical(light1, AgyTheme.lightTheme), isTrue);
    expect(identical(dark1, dark2), isTrue);
    expect(identical(dark1, AgyTheme.darkTheme), isTrue);

    final prevFont = AgyTheme.testFontFamily;
    addTearDown(() => AgyTheme.testFontFamily = prevFont);
    AgyTheme.testFontFamily = 'CustomTestFont';
    final lightCustom = AgyTheme.light();
    expect(identical(lightCustom, light1), isFalse);
    expect(identical(lightCustom, AgyTheme.light()), isTrue);
  });

  testWidgets('流式 notifyListeners 不重建 MaterialApp，仅偏好变化时重建', (tester) async {
    await setTestViewport(tester, const Size(390, 844));
    final ctrl = AppController(store: MemoryLocalStore());
    ctrl.seedForTest(
      phase: ConnectionPhase.connected,
      sessions: [
        SessionSummary(
          sessionId: 's1',
          title: '主会话',
          cwd: '/root/work',
          updatedAt: DateTime(2026, 11, 30, 9, 0),
        ),
      ],
      activeSessionId: 's1',
      messagesBySession: {
        's1': [
          ChatMessage(
            id: 'm1',
            role: ChatRole.assistant,
            text: '初始化回复',
            createdAt: DateTime(2026, 11, 30, 9, 0),
          ),
        ],
      },
    );

    await tester.pumpWidget(AgyMobileApp(controller: ctrl));
    await tester.pumpAndSettle();

    final appBefore = tester.widget<MaterialApp>(find.byType(MaterialApp));

    // 模拟高频流式吐字连续触发 ChangeNotifier.notifyListeners()
    for (var i = 0; i < 8; i++) {
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      ctrl.notifyListeners();
    }
    await tester.pump();

    final appAfterStream = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(identical(appAfterStream, appBefore), isTrue);

    // 仅当 preferences 更新时，preferencesNotifier 驱动 MaterialApp 重建
    await ctrl.updatePreferences(
      ctrl.preferences.copyWith(themeMode: 'dark', textScale: 1.15),
    );
    await tester.pump();

    final appAfterPrefs = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(identical(appAfterPrefs, appBefore), isFalse);
    expect(appAfterPrefs.themeMode, ThemeMode.dark);
    expect(tester.takeException(), isNull);

    ctrl.dispose();
  });

  test('MemoryLocalStore.searchCachedMessages 支持大小写不敏感、上下文摘要与 serverId 隔离', () async {
    final longPrefix = List.filled(12, '前置上下文内容').join(' ');
    final longSuffix = List.filled(12, '后续收尾说明').join(' ');
    final store = MemoryLocalStore(
      sessions: [
        SessionSummary(
          sessionId: 's1',
          title: '架构排查',
          cwd: '/root/app',
          updatedAt: DateTime(2026, 11, 30, 10, 0),
        ),
        SessionSummary(
          sessionId: 's2',
          title: '性能优化',
          cwd: '/root/app',
          updatedAt: DateTime(2026, 11, 30, 11, 0),
        ),
      ],
      messages: {
        's1': [
          ChatMessage(
            id: 'm1',
            role: ChatRole.user,
            text: '$longPrefix Flutter WebSocket 重连策略 $longSuffix',
            createdAt: DateTime(2026, 11, 30, 10, 1),
          ),
          ChatMessage(
            id: 'm2',
            role: ChatRole.assistant,
            text: '常规响应正文',
            thinking: '正在检查 WebSocket 心跳超时阈值',
            createdAt: DateTime(2026, 11, 30, 10, 2),
          ),
        ],
        's2': [
          ChatMessage(
            id: 'm3',
            role: ChatRole.assistant,
            text: '完成测试',
            toolCalls: const [
              ToolCallItem(
                toolCallId: 'tc1',
                title: 'Run WEBSOCKET bench',
                detail: 'latency=12ms',
              ),
            ],
            createdAt: DateTime(2026, 11, 30, 11, 5),
          ),
        ],
      },
    );

    await store.saveSessions(
      [
        SessionSummary(
          sessionId: 's-other',
          title: '另一台服务器会话',
          cwd: '/srv',
          updatedAt: DateTime(2026, 11, 30, 12, 0),
        ),
      ],
      serverId: 'srv-2',
    );
    await store.saveMessages(
      's-other',
      [
        ChatMessage(
          id: 'm-other',
          role: ChatRole.user,
          text: 'websocket in srv-2',
          createdAt: DateTime(2026, 11, 30, 12, 1),
        ),
      ],
      serverId: 'srv-2',
    );

    expect(
      await store.searchCachedMessages('   ', serverId: 'default'),
      isEmpty,
    );

    final hits = await store.searchCachedMessages(
      'websocket',
      serverId: 'default',
      limit: 2,
    );
    expect(hits, hasLength(2));
    // 按时间倒序排列：m3 (11:05) -> m2 (10:02)
    expect(hits[0].sessionId, 's2');
    expect(hits[0].messageId, 'm3');
    expect(hits[0].sessionTitle, '性能优化');
    expect(hits[0].snippet, contains('[工具]'));
    expect(hits[1].sessionId, 's1');
    expect(hits[1].messageId, 'm2');
    expect(hits[1].snippet, contains('[思考]'));

    final allDefaultHits = await store.searchCachedMessages(
      'WEBSOCKET',
      serverId: 'default',
    );
    expect(allDefaultHits, hasLength(3));
    expect(allDefaultHits[2].snippet, startsWith('…'));
    expect(allDefaultHits[2].snippet, endsWith('…'));

    final srv2Hits = await store.searchCachedMessages(
      'websocket',
      serverId: 'srv-2',
    );
    expect(srv2Hits, hasLength(1));
    expect(srv2Hits.first.sessionId, 's-other');
  });

  test('buildSearchSnippet 合并空白并保留命中上下文', () {
    final snippet = buildSearchSnippet(
      '第一行内容\n\n第二行  Offline   Search  测试片段',
      'offline search',
    );
    expect(snippet, isNotNull);
    expect(snippet, contains('Offline Search'));
  });

  test('AppController.searchAllSessionsOffline 自动补全本地重命名别名且 0 联网可用', () async {
    final store = MemoryLocalStore(
      sessions: [
        SessionSummary(
          sessionId: 's1',
          title: '原始服务端标题',
          cwd: '/root/app',
          updatedAt: DateTime(2026, 11, 30, 9, 0),
        ),
      ],
      messages: {
        's1': [
          ChatMessage(
            id: 'm1',
            role: ChatRole.user,
            text: '离线缓存检索验证关键词 AlphaToken',
            createdAt: DateTime(2026, 11, 30, 9, 5),
          ),
        ],
      },
      sessionAliases: {'s1': '自定义重命名会话'},
    );
    final ctrl = AppController(store: store);
    await ctrl.bootstrap();

    expect(ctrl.isConnected, isFalse);
    final hits = await ctrl.searchAllSessionsOffline('alphatoken');
    expect(hits, hasLength(1));
    expect(hits.first.sessionId, 's1');
    expect(hits.first.messageId, 'm1');
    expect(hits.first.sessionTitle, '自定义重命名会话');

    ctrl.dispose();
  });

  testWidgets('GlobalSearchSheet 在 375x667 窄屏零溢出，支持空态、无结果与点击跳转回调', (
    tester,
  ) async {
    await setTestViewport(tester, const Size(375, 667));
    final store = MemoryLocalStore(
      sessions: [
        SessionSummary(
          sessionId: 's1',
          title: '排查数据库锁',
          cwd: '/root/db',
          updatedAt: DateTime(2026, 11, 30, 8, 30),
        ),
        SessionSummary(
          sessionId: 's2',
          title: 'UI 布局重构',
          cwd: '/root/ui',
          updatedAt: DateTime(2026, 11, 30, 9, 45),
        ),
      ],
      messages: {
        's1': [
          ChatMessage(
            id: 'msg-db-1',
            role: ChatRole.assistant,
            text: '建议检查事务边界与索引覆盖情况',
            createdAt: DateTime(2026, 11, 30, 8, 35),
          ),
        ],
        's2': [
          ChatMessage(
            id: 'msg-ui-1',
            role: ChatRole.user,
            text: '修复窄屏下的事务状态徽章对齐问题',
            createdAt: DateTime(2026, 11, 30, 9, 50),
          ),
        ],
      },
      sessionAliases: {'s1': '数据库锁排查（别名）'},
    );
    final ctrl = AppController(store: store);
    await ctrl.bootstrap();

    String? tappedSessionId;
    String? tappedMessageId;

    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: Scaffold(
          body: SafeArea(
            child: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () {
                    showGlobalSearchSheet(
                      context: context,
                      controller: ctrl,
                      onSelectHit: (sid, mid) {
                        tappedSessionId = sid;
                        tappedMessageId = mid;
                      },
                    );
                  },
                  child: const Text('打开全局搜索'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开全局搜索'));
    await tester.pumpAndSettle();

    // 初始空态
    expect(find.text('输入关键词检索跨会话本地历史'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 输入无匹配词（验证防抖检索后呈现无结果态）
    await tester.enterText(find.byType(TextField), '绝对不存在的关键词XYZ');
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pumpAndSettle();
    expect(find.text('未找到匹配的本地缓存消息'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 输入命中关键词并按回车即时检索
    await tester.enterText(find.byType(TextField), '事务');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('2 条命中'), findsOneWidget);
    expect(find.text('数据库锁排查（别名）'), findsOneWidget);
    expect(find.text('UI 布局重构'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 点击命中项，验证弹窗自动关闭并回传 (sessionId, messageId)
    await tester.tap(find.text('数据库锁排查（别名）'));
    await tester.pumpAndSettle();

    expect(tappedSessionId, 's1');
    expect(tappedMessageId, 'msg-db-1');
    expect(find.byType(GlobalSearchSheet), findsNothing);
    expect(tester.takeException(), isNull);

    ctrl.dispose();
  });

  testWidgets('ChatScreen 抽屉打开全局搜索跳转会话高亮，且导出 Markdown 触发原生 shareText', (
    tester,
  ) async {
    await setTestViewport(tester, const Size(390, 844));
    const channel = MethodChannel('com.gaolfun.agymobile/native');
    final shareCalls = <Map<dynamic, dynamic>>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'shareText') {
        shareCalls.add(call.arguments as Map<dynamic, dynamic>);
        return true;
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final sessions = [
      SessionSummary(
        sessionId: 's1',
        title: '当前会话一',
        cwd: '/root/p1',
        updatedAt: DateTime(2026, 11, 30, 10, 0),
      ),
      SessionSummary(
        sessionId: 's2',
        title: '目标会话二',
        cwd: '/root/p2',
        updatedAt: DateTime(2026, 11, 30, 11, 0),
      ),
    ];
    final msgS1 = [
      ChatMessage(
        id: 'm-s1',
        role: ChatRole.assistant,
        text: '会话一初始内容',
        createdAt: DateTime(2026, 11, 30, 10, 1),
      ),
    ];
    final msgS2 = [
      ChatMessage(
        id: 'm-s2-target',
        role: ChatRole.assistant,
        text: '跨会话精准定位Token 详情段落',
        createdAt: DateTime(2026, 11, 30, 11, 1),
      ),
    ];
    final store = MemoryLocalStore(
      sessions: sessions,
      messages: {'s1': msgS1, 's2': msgS2},
    );
    final ctrl = AppController(store: store);
    ctrl.seedForTest(
      config: const ServerConfig(
        name: '测试主机',
        scheme: 'ws',
        host: '127.0.0.1:8795',
      ),
      phase: ConnectionPhase.disconnected,
      sessions: sessions,
      activeSessionId: 's1',
      messagesBySession: {'s1': msgS1},
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: ChatScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();
    expect(ctrl.activeSessionId, 's1');

    // 从左侧抽屉点击「跨会话全文搜索」入口
    await tester.tap(find.byTooltip('会话列表'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('跨会话全文搜索'));
    await tester.pumpAndSettle();

    // 输入关键词并回车检索，点击命中项跨会话跳转并高亮目标消息
    await tester.enterText(
      find.descendant(
        of: find.byType(GlobalSearchSheet),
        matching: find.byType(TextField),
      ),
      '跨会话精准定位Token',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.byType(GlobalSearchSheet),
        matching: find.text('目标会话二'),
      ),
    );
    await tester.pumpAndSettle();

    expect(ctrl.activeSessionId, 's2');
    expect(find.text('跨会话精准定位Token 详情段落'), findsOneWidget);

    // 导出 Markdown 应优先触发原生 shareText，且返回 true 时不重复弹剪贴板提示
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('导出 Markdown'));
    await tester.pumpAndSettle();

    expect(shareCalls, hasLength(1));
    expect(shareCalls.first['subject'], '目标会话二');
    expect(
      shareCalls.first['text']?.toString(),
      contains('跨会话精准定位Token 详情段落'),
    );
    expect(find.text('已导出并复制 Markdown 到剪贴板'), findsNothing);
    expect(tester.takeException(), isNull);

    ctrl.dispose();
  });
}

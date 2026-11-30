/// 会话轮次大纲目录、最近会话秒切、抽屉草稿角标与顶栏入口回归测试（覆盖 375x667 零溢出与多服隔离）。
library;

import 'package:agy_mobile/core/acp_models.dart';
import 'package:agy_mobile/core/app_controller.dart';
import 'package:agy_mobile/core/local_store.dart';
import 'package:agy_mobile/ui/chat_screen.dart';
import 'package:agy_mobile/ui/session_drawer.dart';
import 'package:agy_mobile/ui/theme.dart';
import 'package:agy_mobile/ui/widgets/chat_status_views.dart';
import 'package:agy_mobile/ui/widgets/conversation_outline_sheet.dart';
import 'package:agy_mobile/ui/widgets/drawer_tiles.dart';
import 'package:agy_mobile/ui/widgets/recent_sessions_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ui_test_helpers.dart';

void main() {
  group('buildConversationOutline 纯函数', () {
    test('按用户提问与助手回应聚合轮次，正确提取标题、首行摘要、工具数与去重 Diff 文件数', () {
      final t1 = DateTime(2026, 11, 30, 10, 0);
      final t2 = DateTime(2026, 11, 30, 10, 5);
      final messages = [
        ChatMessage(
          id: 'sys-0',
          role: ChatRole.system,
          text: '已自动压缩早期上下文',
          createdAt: t1,
          isCompaction: true,
        ),
        ChatMessage(
          id: 'u1',
          role: ChatRole.user,
          text: '\n  请帮我检查网关鉴权配置\n顺便看看端口监听情况',
          createdAt: t1,
        ),
        ChatMessage(
          id: 'a1',
          role: ChatRole.assistant,
          text: '```bash\n# 代码块内的注释不应被当作标题\nss -tlnp\n```\n\n## 鉴权与端口核查结论\n一切正常。',
          toolCalls: const [
            ToolCallItem(
              toolCallId: 'tc1',
              title: '检查监听',
              status: 'completed',
              fileDiffs: [
                FileDiffItem(path: 'lib/a.dart', oldText: 'a', newText: 'b'),
                FileDiffItem(path: 'lib/b.dart', oldText: 'c', newText: 'd'),
              ],
            ),
            ToolCallItem(
              toolCallId: 'tc2',
              title: '复改同一文件',
              status: 'completed',
              fileDiffs: [
                FileDiffItem(path: 'lib/a.dart', oldText: 'b', newText: 'e'),
              ],
            ),
          ],
          createdAt: t1,
        ),
        ChatMessage(
          id: 'u2',
          role: ChatRole.user,
          text: '补充跑一次回归测试',
          createdAt: t2,
        ),
        ChatMessage(
          id: 'a2',
          role: ChatRole.assistant,
          text: '全部 12 项测试已通过，没有发现异常。',
          createdAt: t2,
        ),
        ChatMessage(
          id: 'u3',
          role: ChatRole.user,
          text: '',
          images: const [
            ChatImageAttachment(mimeType: 'image/png', base64Data: 'AAAA'),
          ],
          createdAt: t2,
        ),
      ];

      final outline = buildConversationOutline(messages);
      expect(outline.length, 3);

      expect(outline[0].turnIndex, 1);
      expect(outline[0].targetMessageId, 'u1');
      expect(outline[0].userSummary, '请帮我检查网关鉴权配置');
      expect(outline[0].assistantHeading, '鉴权与端口核查结论');
      expect(outline[0].toolCount, 2);
      expect(outline[0].diffFileCount, 2);
      expect(outline[0].createdAt, t1);

      expect(outline[1].turnIndex, 2);
      expect(outline[1].targetMessageId, 'u2');
      expect(outline[1].userSummary, '补充跑一次回归测试');
      expect(outline[1].assistantHeading, '全部 12 项测试已通过，没有发现异常。');
      expect(outline[1].toolCount, 0);
      expect(outline[1].diffFileCount, 0);

      expect(outline[2].turnIndex, 3);
      expect(outline[2].targetMessageId, 'u3');
      expect(outline[2].userSummary, '[图片消息]');
      expect(outline[2].assistantHeading, '');
    });
  });

  group('ConversationOutlineSheet 与 RecentSessionsSheet（375x667 零溢出）', () {
    testWidgets('ConversationOutlineSheet 支持过滤与点击跳转到指定消息', (tester) async {
      await setTestViewport(tester, const Size(375, 667));
      String? jumpedId;
      final messages = [
        ChatMessage(
          id: 'u1',
          role: ChatRole.user,
          text: '排查 WebSocket 断线重连问题',
          createdAt: DateTime(2026, 11, 30, 9, 10),
        ),
        ChatMessage(
          id: 'a1',
          role: ChatRole.assistant,
          text: '### 重连退避策略修复\n已将退避上限调整为 30 秒。',
          toolCalls: const [
            ToolCallItem(
              toolCallId: 't1',
              title: '修改重连逻辑',
              status: 'completed',
              fileDiffs: [FileDiffItem(path: 'lib/ws.dart', oldText: '1', newText: '2')],
            ),
          ],
          createdAt: DateTime(2026, 11, 30, 9, 11),
        ),
        ChatMessage(
          id: 'u2',
          role: ChatRole.user,
          text: '补齐 iOS 音频会话配置',
          createdAt: DateTime(2026, 11, 30, 9, 20),
        ),
        ChatMessage(
          id: 'a2',
          role: ChatRole.assistant,
          text: '# 朗读与防熄屏完成\n已支持前后台切换。',
          createdAt: DateTime(2026, 11, 30, 9, 21),
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  onPressed: () => showConversationOutlineSheet(
                    context: ctx,
                    messages: messages,
                    onJumpToMessageId: (id) => jumpedId = id,
                  ),
                  child: const Text('打开大纲'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开大纲'));
      await tester.pumpAndSettle();

      expect(find.text('会话轮次大纲'), findsOneWidget);
      expect(find.text('共 2 轮'), findsOneWidget);
      expect(find.text('排查 WebSocket 断线重连问题'), findsOneWidget);
      expect(find.text('重连退避策略修复'), findsOneWidget);
      expect(find.text('工具 1'), findsOneWidget);
      expect(find.text('Diff 1 文件'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 按关键词过滤大纲
      await tester.enterText(find.byType(TextField), '防熄屏');
      await tester.pumpAndSettle();
      expect(find.text('排查 WebSocket 断线重连问题'), findsNothing);
      expect(find.text('补齐 iOS 音频会话配置'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 点击轮次关闭弹窗并回调 targetMessageId
      await tester.tap(find.text('补齐 iOS 音频会话配置'));
      await tester.pumpAndSettle();
      expect(jumpedId, 'u2');
      expect(find.text('会话轮次大纲'), findsNothing);
    });

    testWidgets('RecentSessionsSheet 最多展示 5 条、多状态点与 [草稿] 角标且 375x667 零溢出', (
      tester,
    ) async {
      await setTestViewport(tester, const Size(375, 667));
      String? selectedId;
      final sessions = List.generate(
        7,
        (i) => SessionSummary(
          sessionId: 's$i',
          title: '非常长的会话标题测试字符串_$i用于验证窄屏下不会发生横向溢出问题',
          cwd: '/root/workspace/project_$i',
          updatedAt: DateTime(2026, 11, 30, 12, i),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  onPressed: () => showRecentSessionsSheet(
                    context: ctx,
                    recentSessions: sessions,
                    activeSessionId: 's0',
                    runningSessionIds: const {'s1'},
                    waitingApprovalSessionIds: const {'s2'},
                    draftSessionIds: const {'s2', 's3'},
                    titleBuilder: (s) => s.title,
                    onSelectSession: (id) => selectedId = id,
                  ),
                  child: const Text('秒切面板'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('秒切面板'));
      await tester.pumpAndSettle();

      expect(find.text('最近会话速切'), findsOneWidget);
      expect(find.text('当前'), findsOneWidget);
      expect(find.text('[草稿]'), findsNWidgets(2));
      expect(find.byTooltip('运行中'), findsOneWidget);
      expect(find.byTooltip('待审批'), findsOneWidget);
      // 最多只显示前 5 条，s5/s6 不应出现
      expect(find.textContaining('字符串_4'), findsOneWidget);
      expect(find.textContaining('字符串_5'), findsNothing);
      expect(find.textContaining('字符串_6'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.tap(find.textContaining('字符串_3'));
      await tester.pumpAndSettle();
      expect(selectedId, 's3');
      expect(find.text('最近会话速切'), findsNothing);
    });
  });

  group('抽屉 [草稿] 角标、顶栏入口与本地草稿索引', () {
    testWidgets('DrawerSessionTile 与 SessionDrawer 展示 [草稿] 标签且默认 false 无影响', (
      tester,
    ) async {
      await setTestViewport(tester, const Size(375, 667));
      final ctrl = buildRichController();

      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            body: SessionDrawer(
              controller: ctrl,
              onOpenSettings: () {},
              draftSessionIds: const {'s1', 's4'},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // s1 置顶区域 + agy-mobile 展开分组内 s1 与 s4 共出现 3 个 [草稿] 标签
      expect(find.text('[草稿]'), findsNWidgets(3));
      expect(tester.takeException(), isNull);

      // 单独验证 DrawerSessionTile 默认 hasDraft == false 不渲染 [草稿]
      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            body: DrawerSessionTile(
              item: SessionSummary(
                sessionId: 'x1',
                title: '普通会话',
                cwd: '/root',
                updatedAt: DateTime(2026, 11, 30, 8, 0),
              ),
              subtitle: '08:00',
              selected: false,
              pinned: false,
              onTap: () {},
              onTogglePin: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('[草稿]'), findsNothing);
      ctrl.dispose();
    });

    testWidgets('ChatAppBar 长按菜单按钮、信息卡按钮与更多菜单大纲入口正常触发', (tester) async {
      await setTestViewport(tester, const Size(375, 667));
      var drawerTapped = 0;
      var drawerLongPressed = 0;
      var outlineFromMenu = 0;
      var outlineFromInfo = 0;
      final session = SessionSummary(
        sessionId: 's1',
        title: '长对话重构',
        cwd: '/root/workspace/agy-mobile',
        updatedAt: DateTime(2026, 11, 30, 12, 0),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            appBar: ChatAppBar(
              activeSession: session,
              phase: ConnectionPhase.connected,
              isConnected: true,
              hasActiveSession: true,
              hasMessages: true,
              isPinned: false,
              onOpenDrawer: () => drawerTapped++,
              onLongPressDrawer: () => drawerLongPressed++,
              onOpenOutline: () => outlineFromMenu++,
              onSearch: () {},
              onTogglePin: () {},
              onExportMarkdown: () {},
              onReload: () {},
            ),
            body: Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  onPressed: () => showSessionInfoSheet(
                    context: ctx,
                    session: session,
                    messageCount: 6,
                    turnCount: 3,
                    onOpenOutline: () => outlineFromInfo++,
                  ),
                  child: const Text('会话信息'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 单击打开抽屉，长按触发最近会话秒切
      await tester.tap(find.byTooltip('会话列表'));
      await tester.pumpAndSettle();
      expect(drawerTapped, 1);
      expect(drawerLongPressed, 0);

      await tester.longPress(find.byTooltip('会话列表'));
      await tester.pumpAndSettle();
      expect(drawerTapped, 1);
      expect(drawerLongPressed, 1);

      // 更多菜单「会话轮次大纲」
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      expect(find.text('会话轮次大纲'), findsOneWidget);
      await tester.tap(find.text('会话轮次大纲'));
      await tester.pumpAndSettle();
      expect(outlineFromMenu, 1);

      // 会话信息卡片快捷按钮「查看轮次大纲（3 轮）」
      await tester.tap(find.text('会话信息'));
      await tester.pumpAndSettle();
      expect(find.text('查看轮次大纲（3 轮）'), findsOneWidget);
      await tester.tap(find.text('查看轮次大纲（3 轮）'));
      await tester.pumpAndSettle();
      expect(outlineFromInfo, 1);
      expect(find.text('查看轮次大纲（3 轮）'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    test('MemoryLocalStore.loadDraftSessionIds 支持多服隔离并排除空草稿', () async {
      final store = MemoryLocalStore();
      await store.saveDraft('s1', '默认服未发草稿', serverId: 'default');
      await store.saveDraft('s2', '   ', serverId: 'default');
      await store.saveDraft('s3', '', serverId: 'default');
      await store.saveDraft('s2', '二号服草稿', serverId: 'srv-2');
      await store.saveDraft('s9', '三号服草稿', serverId: 'srv-3');

      expect(await store.loadDraftSessionIds(serverId: 'default'), {'s1'});
      expect(await store.loadDraftSessionIds(serverId: ''), {'s1'});
      expect(await store.loadDraftSessionIds(serverId: 'srv-2'), {'s2'});
      expect(await store.loadDraftSessionIds(serverId: 'srv-3'), {'s9'});

      await store.deleteSessionData('s1', serverId: 'default');
      expect(await store.loadDraftSessionIds(serverId: 'default'), isEmpty);

      await store.clearServerData('srv-2');
      expect(await store.loadDraftSessionIds(serverId: 'srv-2'), isEmpty);
      expect(await store.loadDraftSessionIds(serverId: 'srv-3'), {'s9'});
    });

    test('DeviceLocalStore.loadDraftSessionIds 按 serverId 扫描兼容 default 与 srv_ 前缀', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({
        'agy_draft_s1': '默认服草稿',
        'agy_draft_s_empty': '   ',
        'agy_draft_srv_srvA_s2': 'A服草稿',
        'agy_draft_srv_srvB_s3': 'B服草稿',
        'agy_draft_srv_srvA_blank': '',
      });

      final store = DeviceLocalStore();
      expect(await store.loadDraftSessionIds(serverId: 'default'), {'s1'});
      expect(await store.loadDraftSessionIds(serverId: ''), {'s1'});
      expect(await store.loadDraftSessionIds(serverId: 'srvA'), {'s2'});
      expect(await store.loadDraftSessionIds(serverId: 'srvB'), {'s3'});
    });
  });

  group('v0.13.0 核心控制层与 ChatScreen 全链路接线', () {
    test('AppController 维护 draftSessionIds、recentSessionIds（MRU<=5）、常用语增改与流式保亮屏联动',
        () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final awakeCalls = <bool>[];
      const nativeChannel = MethodChannel('com.gaolfun.agymobile/native');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
        if (call.method == 'setKeepScreenAwake' && call.arguments is Map) {
          awakeCalls.add((call.arguments as Map)['enabled'] == true);
          return true;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(nativeChannel, null);
      });

      final store = MemoryLocalStore(
        activeServerId: 'srv1',
        serverProfiles: const [
          ServerProfile(
            id: 'srv1',
            config: ServerConfig(name: 'S1', host: ''),
          ),
          ServerProfile(
            id: 'srv2',
            config: ServerConfig(name: 'S2', host: ''),
          ),
        ],
      );
      await store.saveLastSessionId('s1', serverId: 'srv1');
      await store.saveDraft('s2', '未发草稿', serverId: 'srv1');
      await store.saveDraft('s9', '二服草稿', serverId: 'srv2');
      await store.saveSessions([
        for (var i = 1; i <= 6; i++)
          SessionSummary(
            sessionId: 's$i',
            title: '会话 $i',
            cwd: '/root',
            updatedAt: DateTime(2026, 11, 30, 10, i),
          ),
      ], serverId: 'srv1');

      final ctrl = AppController(store: store);
      await ctrl.bootstrap();
      expect(ctrl.draftSessionIds, {'s2'});
      expect(ctrl.recentSessionIds, ['s1']);

      // 验证 MRU 顺序与 5 条上限
      for (final sid in ['s2', 's3', 's4', 's5', 's6', 's3']) {
        await ctrl.selectSession(sid);
      }
      expect(ctrl.recentSessionIds, ['s3', 's6', 's5', 's4', 's2']);
      expect(ctrl.recentSessions.length, 5);
      expect(ctrl.recentSessions.first.sessionId, 's3');

      // 实时草稿同步
      await ctrl.saveDraftForActive('新草稿内容');
      expect(ctrl.draftSessionIds, {'s2', 's3'});
      await ctrl.saveDraftForActive('');
      expect(ctrl.draftSessionIds, {'s2'});

      // 常用语去重追加与更新
      expect(await ctrl.addQuickPrompt('请帮我审查 |'), isTrue);
      expect(await ctrl.addQuickPrompt('请帮我审查 |'), isFalse);
      expect(ctrl.preferences.quickPrompts, contains('请帮我审查 |'));
      await ctrl.updateQuickPrompts(['A', ' ', 'B']);
      expect(ctrl.preferences.quickPrompts, ['A', 'B']);

      // 流式保亮屏联动（去重 + 切后台/关闭常亮/dispose 必复位 false）
      ctrl.seedForTest(activeSessionId: 's3');
      ctrl.isSending = true;
      await ctrl.updatePreferences(ctrl.preferences.copyWith(keepScreenAwake: true));
      await Future<void>.delayed(Duration.zero);
      expect(awakeCalls.last, isTrue);

      final beforeCount = awakeCalls.length;
      await ctrl.handleLifecycleChanged(false);
      await Future<void>.delayed(Duration.zero);
      expect(awakeCalls.length, beforeCount + 1);
      expect(awakeCalls.last, isFalse);

      await ctrl.handleLifecycleChanged(true);
      await Future<void>.delayed(Duration.zero);
      expect(awakeCalls.last, isTrue);

      // 切服清空并加载目标服草稿索引
      await ctrl.switchServer('srv2');
      expect(ctrl.draftSessionIds, {'s9'});

      ctrl.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(awakeCalls.last, isFalse);
    });

    testWidgets('ChatScreen 长按菜单按钮秒切最近会话 + 会话信息卡跳转轮次大纲', (
      tester,
    ) async {
      await setTestViewport(tester, const Size(375, 667));
      final ctrl = buildRichController();
      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: ChatScreen(controller: ctrl),
        ),
      );
      await tester.pumpAndSettle();

      // 长按左上菜单按钮弹出最近会话秒切面板
      await tester.longPress(find.byTooltip('会话列表'));
      await tester.pumpAndSettle();
      expect(find.text('最近会话速切'), findsOneWidget);
      await tester.tap(find.text('断网续流与防并发重连验证'));
      await tester.pumpAndSettle();
      expect(ctrl.activeSessionId, 's4');

      // 切回 s1 后点顶栏标题打开会话信息卡，再点击「查看轮次大纲（1 轮）」
      await ctrl.selectSession('s1');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Agy 手机端 v0.5.0 稳定性升级'));
      await tester.pumpAndSettle();
      expect(find.text('查看轮次大纲（1 轮）'), findsOneWidget);
      await tester.tap(find.text('查看轮次大纲（1 轮）'));
      await tester.pumpAndSettle();
      expect(find.text('会话轮次大纲'), findsOneWidget);
      expect(tester.takeException(), isNull);
      ctrl.dispose();
    });
  });
}

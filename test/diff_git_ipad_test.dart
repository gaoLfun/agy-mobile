/// Agy Mobile v0.12.0 Diff 审查精进、Git 只读增强视图与 iPad 宽屏自适应布局回归测试。
library;

import 'dart:async';
import 'dart:convert';

import 'package:agy_mobile/core/acp_models.dart';
import 'package:agy_mobile/core/app_controller.dart';
import 'package:agy_mobile/core/local_store.dart';
import 'package:agy_mobile/core/ws_transport.dart';
import 'package:agy_mobile/ui/theme.dart';
import 'package:agy_mobile/ui/widgets/adaptive_chat_scaffold.dart';
import 'package:agy_mobile/ui/widgets/diff_hunk_card.dart';
import 'package:agy_mobile/ui/widgets/diff_viewer_sheet.dart';
import 'package:agy_mobile/ui/widgets/workspace_inspector_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'ui_test_helpers.dart';

class _GitRichFakeSocket implements AcpWebSocket {
  final StreamController<String> _incoming = StreamController<String>();

  @override
  Stream<String> get messages => _incoming.stream;

  @override
  int? get closeCode => null;

  @override
  String? get closeReason => null;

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
        'agentCapabilities': {'loadSession': true},
      });
    } else if (method == 'session/list') {
      _reply(id, {'sessions': const []});
    } else if (method == 'bridge/git_status') {
      _reply(id, {
        'cwd': params['cwd'] ?? '/root/workspace/agy-mobile',
        'isRepo': true,
        'branch': 'feat/v12-diff-ipad',
        'dirtyCount': 1,
        'untrackedCount': 0,
        'ahead': 2,
        'behind': 1,
        'recentCommits': [
          {
            'hash': 'abc1234567890',
            'subject': 'feat(ui): enhance diff viewer line numbers',
            'relativeTime': '5 分钟前',
          },
          {
            'hash': 'def9876543210',
            'subject': 'fix(git): support worktree listing',
            'relativeTime': '2 小时前',
          },
        ],
        'worktrees': [
          {
            'path': '/root/workspace/agy-mobile',
            'branch': 'main',
            'head': 'abc1234',
            'isMain': true,
          },
          {
            'path': '/root/workspace/agy-mobile-wt',
            'branch': 'feat/v12-diff-ipad',
            'head': 'def9876',
            'isMain': false,
          },
        ],
        'files': [
          {'path': 'lib/core/demo.dart', 'status': 'modified'},
        ],
        'diffs': [
          {
            'path': 'lib/core/demo.dart',
            'oldText': 'line1\nline2\nold_line3\nline4\n',
            'newText': 'line1\nline2\nnew_line3a\nnew_line3b\nline4\n',
          },
        ],
      });
    } else if (method == 'bridge/list_files') {
      _reply(id, {
        'cwd': params['cwd'] ?? '/root/workspace/agy-mobile',
        'files': ['lib/core/demo.dart'],
      });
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('WorkspaceGitStatus 模型向后兼容与扩展字段解析', () {
    test('缺省扩展字段时安全回落为 0 与空列表', () {
      final status = WorkspaceGitStatus.fromJson({
        'cwd': '/repo',
        'isRepo': true,
        'branch': 'main',
        'dirtyCount': 1,
      });
      expect(status.ahead, 0);
      expect(status.behind, 0);
      expect(status.recentCommits, isEmpty);
      expect(status.worktrees, isEmpty);
    });

    test('正确解析 ahead/behind/recentCommits/worktrees 并清洗负值', () {
      final status = WorkspaceGitStatus.fromJson({
        'cwd': '/repo',
        'isRepo': true,
        'branch': 'feat/test',
        'ahead': 3,
        'behind': -2,
        'recentCommits': [
          {
            'hash': '1a2b3c4d5e',
            'subject': 'init commit',
            'relativeTime': '10m ago',
          },
        ],
        'worktrees': [
          {
            'path': '/repo',
            'branch': 'main',
            'head': '1a2b3c4',
            'isMain': true,
          },
          {
            'path': '/repo-wt',
            'branch': 'feat/test',
            'head': '5e6f7a8',
            'isMain': false,
          },
        ],
      });
      expect(status.ahead, 3);
      expect(status.behind, 0);
      expect(status.recentCommits, hasLength(1));
      expect(status.recentCommits.first.hash, '1a2b3c4d5e');
      expect(status.recentCommits.first.subject, 'init commit');
      expect(status.recentCommits.first.relativeTime, '10m ago');
      expect(status.worktrees, hasLength(2));
      expect(status.worktrees.first.isMain, isTrue);
      expect(status.worktrees.last.path, '/repo-wt');
      expect(status.worktrees.last.branch, 'feat/test');
    });
  });

  group('DiffViewerSheet 行号、上下文原地展开与单块引用', () {
    test('computeDiffLinesWithNumbers 保留折叠上下文原行与双列行号', () {
      final oldLines = List.generate(40, (i) => 'line_${i + 1}');
      final newLines = List<String>.from(oldLines)..[20] = 'line_21_updated';
      final lines = computeDiffLinesWithNumbers(
        oldLines.join('\n'),
        newLines.join('\n'),
      );
      final folded = lines.where((l) => l.kind == DiffLineKind.folded).toList();
      expect(folded, hasLength(2));
      expect(folded.first.hiddenLines, isNotEmpty);
      expect(folded.first.hiddenLines.first.text, 'line_1');
      expect(folded.first.hiddenLines.first.oldLine, 1);
      expect(folded.first.hiddenLines.first.newLine, 1);

      final added = lines.firstWhere((l) => l.kind == DiffLineKind.added);
      expect(added.oldLine, isNull);
      expect(added.newLine, 21);
    });

    testWidgets('点击展开隐藏上下文并在开启 onMentionFile 时回调 @path:Lstart-Lend 且关窗',
        (tester) async {
      await setTestViewport(tester, const Size(390, 844));
      final oldLines = List.generate(40, (i) => 'context_${i + 1}');
      final newLines = List<String>.from(oldLines)
        ..[20] = 'edited_line_21'
        ..insert(21, 'added_line_22');
      String? mentioned;

      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showDiffViewerSheet(
                  context: ctx,
                  diffs: [
                    FileDiffItem(
                      path: 'lib/ui/demo_widget.dart',
                      oldText: oldLines.join('\n'),
                      newText: newLines.join('\n'),
                    ),
                  ],
                  onMentionFile: (v) => mentioned = v,
                ),
                child: const Text('打开 Diff'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开 Diff'));
      await tester.pumpAndSettle();

      // 折叠前首行 context_1 不可见；点击「展开隐藏的」原地展开
      expect(find.text('  context_1'), findsNothing);
      final foldFinder = find.textContaining('展开隐藏的').first;
      await tester.tap(foldFinder);
      await tester.pumpAndSettle();
      expect(find.text('  context_1'), findsOneWidget);

      // 点击 Hunk「引用改动」应返回 @<path>:L21-L22 并自动关闭弹窗
      await tester.tap(find.text('引用改动'));
      await tester.pumpAndSettle();
      expect(mentioned, '@lib/ui/demo_widget.dart:L21-L22');
      expect(find.text('变更文件审查 (1)'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('WorkspaceInspectorSheet Git 只读增强视图 (375x667 零溢出)', () {
    testWidgets('渲染 ahead/behind、可折叠最近提交与 Worktrees 并透传单块引用',
        (tester) async {
      await setTestViewport(tester, const Size(375, 667));
      String? copiedClipboard;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedClipboard = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final fakeWs = _GitRichFakeSocket();
      final ctrl = AppController(
        store: MemoryLocalStore(),
        notifier: NoopLocalNotifier(),
        connector: (_, {required headers}) async => fakeWs,
      );
      ctrl.seedForTest(
        config: const ServerConfig(
          name: '主控端',
          scheme: 'ws',
          host: '100.64.0.1:8795',
          defaultCwd: '/root/workspace/agy-mobile',
        ),
      );
      await ctrl.connectAndSync();

      String? capturedMention;
      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showWorkspaceInspectorSheet(
                  context: ctx,
                  controller: ctrl,
                  onMentionFile: (v) => capturedMention = v,
                ),
                child: const Text('打开工作区'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开工作区'));
      await tester.pumpAndSettle();

      expect(find.text('↑2'), findsOneWidget);
      expect(find.text('↓1'), findsOneWidget);
      expect(find.text('最近提交 (2)'), findsOneWidget);
      expect(find.text('Worktrees (2)'), findsOneWidget);

      // 展开最近提交并长按复制提交哈希
      await tester.tap(find.text('最近提交 (2)'));
      await tester.pumpAndSettle();
      expect(find.text('abc1234'), findsOneWidget);
      expect(find.text('5 分钟前'), findsOneWidget);
      await tester.longPress(find.text('abc1234'));
      await tester.pumpAndSettle();
      expect(copiedClipboard, 'abc1234567890');

      // 展开 Worktrees 并点击复制路径
      await tester.tap(find.text('Worktrees (2)'));
      await tester.pumpAndSettle();
      expect(find.text('/root/workspace/agy-mobile-wt'), findsOneWidget);
      await tester.tap(find.text('/root/workspace/agy-mobile-wt'));
      await tester.pumpAndSettle();
      expect(copiedClipboard, '/root/workspace/agy-mobile-wt');

      // 点击文件进入 Diff 并点单块「引用改动」，自动关两层弹窗并回填
      await tester.tap(find.text('lib/core/demo.dart'));
      await tester.pumpAndSettle();
      expect(find.text('demo.dart (1)'), findsOneWidget);
      await tester.tap(find.text('引用改动').last);
      await tester.pumpAndSettle();

      expect(capturedMention, 'lib/core/demo.dart:L3-L4');
      expect(find.text('工作区与 Git（0 Token）'), findsNothing);
      expect(tester.takeException(), isNull);
      ctrl.dispose();
    });
  });

  group('AdaptiveChatScaffold 宽屏双栏与窄屏单栏切换', () {
    Widget buildAdaptiveHarness(GlobalKey<ScaffoldState> scaffoldKey) {
      return MaterialApp(
        theme: AgyTheme.light(),
        home: AdaptiveChatScaffold(
          scaffoldKey: scaffoldKey,
          drawer: const Drawer(
            child: Center(child: Text('会话侧边栏')),
          ),
          appBarBuilder: (isWide) => AppBar(
            leading: isWide
                ? null
                : IconButton(
                    tooltip: '打开抽屉',
                    icon: const Icon(Icons.menu),
                    onPressed: () => scaffoldKey.currentState?.openDrawer(),
                  ),
            title: Text(isWide ? '宽屏标题' : '窄屏标题'),
          ),
          body: const Center(child: Text('主聊天区')),
        ),
      );
    }

    testWidgets('1024x768 宽屏渲染常驻侧边栏并隐藏抽屉菜单按钮', (tester) async {
      await setTestViewport(tester, const Size(1024, 768));
      final key = GlobalKey<ScaffoldState>();
      await tester.pumpWidget(buildAdaptiveHarness(key));
      await tester.pumpAndSettle();

      expect(find.text('宽屏标题'), findsOneWidget);
      expect(find.text('会话侧边栏'), findsOneWidget);
      expect(find.text('主聊天区'), findsOneWidget);
      expect(find.byTooltip('打开抽屉'), findsNothing);
      expect(find.byType(VerticalDivider), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('390x844 窄屏退回原生抽屉 Scaffold', (tester) async {
      await setTestViewport(tester, const Size(390, 844));
      final key = GlobalKey<ScaffoldState>();
      await tester.pumpWidget(buildAdaptiveHarness(key));
      await tester.pumpAndSettle();

      expect(find.text('窄屏标题'), findsOneWidget);
      expect(find.text('会话侧边栏'), findsNothing);
      expect(find.byTooltip('打开抽屉'), findsOneWidget);
      expect(find.byType(VerticalDivider), findsNothing);

      await tester.tap(find.byTooltip('打开抽屉'));
      await tester.pumpAndSettle();
      expect(find.text('会话侧边栏'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

import 'dart:async';
import 'dart:convert';

import 'package:agy_mobile/core/acp_models.dart';
import 'package:agy_mobile/core/app_controller.dart';
import 'package:agy_mobile/core/memory_local_store.dart';
import 'package:agy_mobile/core/native_share.dart';
import 'package:agy_mobile/core/ws_transport.dart';
import 'package:agy_mobile/main.dart';
import 'package:agy_mobile/ui/session_drawer.dart';
import 'package:agy_mobile/ui/theme.dart';
import 'package:agy_mobile/ui/widgets/media_preview_sheets.dart';
import 'package:agy_mobile/ui/widgets/workspace_file_preview_sheet.dart';
import 'package:agy_mobile/ui/widgets/workspace_inspector_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'ui_test_helpers.dart';

/// 模拟支持可配置 Git 脏文件数量、文件列表与刷新计数的新增工作区假 WebSocket。
class _IosWorkspaceFakeSocket implements AcpWebSocket {
  final StreamController<String> _incoming = StreamController<String>();
  final int dirtyFileCount;
  int gitStatusCalls = 0;
  int listFilesCalls = 0;
  int listSessionsCalls = 0;

  _IosWorkspaceFakeSocket({this.dirtyFileCount = 15});

  @override
  Stream<String> get messages => _incoming.stream;

  @override
  int? closeCode;

  @override
  String? closeReason;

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
    switch (method) {
      case 'initialize':
        _reply(id, {
          'protocolVersion': 1,
          'agentInfo': {'name': 'FakeACP', 'version': '1.0'},
          'agentCapabilities': {
            'loadSession': true,
            'promptCapabilities': {'image': true, 'embeddedContext': true},
            'sessionCapabilities': {
              'resume': {},
              'load': {},
              'list': {},
              'close': {},
            },
          },
        });
      case 'session/list':
        listSessionsCalls++;
        _reply(id, {
          'sessions': [
            {
              'sessionId': 's1',
              'title': '工作区与抽屉联调会话',
              'cwd': '/root/workspace/agy-mobile',
              'updatedAt': '2026-11-30T01:00:00.000Z',
            },
          ],
        });
      case 'session/resume':
      case 'session/load':
        _reply(id, {'sessionId': params['sessionId'] ?? 's1'});
      case 'bridge/git_status':
        gitStatusCalls++;
        _reply(id, {
          'cwd': params['cwd'] ?? '/root/workspace/agy-mobile',
          'isRepo': true,
          'branch': 'feat/ios-share',
          'dirtyCount': dirtyFileCount,
          'files': [
            for (var i = 1; i <= dirtyFileCount; i++)
              {
                'path': 'lib/file_$i.dart',
                'status': i == 1 ? 'added' : 'modified',
              },
          ],
          'diffs': [
            {
              'path': 'lib/file_1.dart',
              'oldText': '',
              'newText': 'const version = 1;\n',
            },
          ],
        });
      case 'bridge/list_files':
        listFilesCalls++;
        _reply(id, {
          'cwd': params['cwd'] ?? '/root/workspace/agy-mobile',
          'files': [
            'lib/file_1.dart',
            'lib/file_2.dart',
            'pubspec.yaml',
          ],
        });
      case 'bridge/read_file':
        _reply(id, {
          'path': params['path'] ?? 'lib/file_1.dart',
          'sizeBytes': 32,
          'truncated': false,
          'content': 'const line1 = 1;\nconst line2 = 2;\n',
        });
      default:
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
  const nativeChannel = MethodChannel('com.gaolfun.agymobile/native');
  const tinyPngBase64 =
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

  group('NativeShareService 通道单测与降级校验', () {
    test('shareText 正常透传参数并在 MissingPluginException 时回落剪贴板', () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      String? clipboardText;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData' && call.arguments is Map) {
            clipboardText = (call.arguments as Map)['text'] as String?;
          } else if (call.method == 'Clipboard.getData') {
            return <String, dynamic>{'text': clipboardText};
          }
          return null;
        },
      );
      messenger.setMockMethodCallHandler(
        nativeChannel,
        (call) async {
          calls.add(call);
          if (call.method == 'shareText') return true;
          return null;
        },
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(nativeChannel, null);
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final emptyOk = await NativeShareService.shareText('');
      expect(emptyOk, isFalse);
      expect(calls, isEmpty);

      final ok = await NativeShareService.shareText(
        '分享正文内容',
        subject: 'readme.md',
      );
      expect(ok, isTrue);
      expect(calls.length, 1);
      expect(calls.first.method, 'shareText');
      expect(calls.first.arguments, {
        'text': '分享正文内容',
        'subject': 'readme.md',
      });

      // 移除 mock 触发 MissingPluginException，验证安全降级回落剪贴板并返回 false
      messenger.setMockMethodCallHandler(nativeChannel, null);
      final fallbackOk = await NativeShareService.shareText('降级回落文本');
      expect(fallbackOk, isFalse);
      expect(clipboardText, '降级回落文本');
    });

    test('saveImageBytes 校验成功、拒绝授权与 MissingPluginException 降级', () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final bytes = Uint8List.fromList(base64Decode(tinyPngBase64));

      final emptyRes = await NativeShareService.saveImageBytes(Uint8List(0));
      expect(emptyRes.ok, isFalse);
      expect(emptyRes.error, isNotNull);

      var denyMode = false;
      Uint8List? receivedBytes;
      messenger.setMockMethodCallHandler(
        nativeChannel,
        (call) async {
          if (call.method == 'saveImageBytes') {
            final args = call.arguments as Map<dynamic, dynamic>;
            receivedBytes = args['bytes'] as Uint8List?;
            if (denyMode) {
              return {'ok': false, 'error': '未获得相册写入权限，请在系统设置中允许保存图片'};
            }
            return {'ok': true};
          }
          return null;
        },
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(nativeChannel, null);
      });

      final okRes = await NativeShareService.saveImageBytes(bytes);
      expect(okRes.ok, isTrue);
      expect(okRes.error, isNull);
      expect(receivedBytes, bytes);

      denyMode = true;
      final deniedRes = await NativeShareService.saveImageBytes(bytes);
      expect(deniedRes.ok, isFalse);
      expect(deniedRes.error, contains('相册写入权限'));

      messenger.setMockMethodCallHandler(nativeChannel, null);
      final missingRes = await NativeShareService.saveImageBytes(bytes);
      expect(missingRes.ok, isFalse);
      expect(missingRes.error, '当前环境不支持原生相册保存');
    });
  });

  group('媒体与文档预览分享/存相册 UI 测试', () {
    testWidgets('全屏图片预览保存相册按钮与附件/远程文档分享按钮工作正常', (
      tester,
    ) async {
      await setTestViewport(tester, const Size(390, 844));
      final bytes = Uint8List.fromList(base64Decode(tinyPngBase64));
      final sharedCalls = <Map<String, dynamic>>[];
      var saveCalls = 0;

      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        nativeChannel,
        (call) async {
          if (call.method == 'saveImageBytes') {
            saveCalls++;
            return {'ok': true};
          }
          if (call.method == 'shareText') {
            sharedCalls.add(
              Map<String, dynamic>.from(call.arguments as Map),
            );
            return true;
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          nativeChannel,
          null,
        );
      });

      final fakeWs = _IosWorkspaceFakeSocket(dirtyFileCount: 2);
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
      );
      await ctrl.connectAndSync();

      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Column(
                children: [
                  TextButton(
                    onPressed: () => showFullscreenImagePreview(
                      ctx,
                      bytes,
                      title: 'preview.png',
                    ),
                    child: const Text('打开图片'),
                  ),
                  TextButton(
                    onPressed: () => showFileAttachmentPreviewSheet(
                      ctx,
                      const ChatFileAttachment(
                        name: 'notes.md',
                        mimeType: 'text/markdown',
                        sizeBytes: 12,
                        textContent: '# 附件正文',
                      ),
                    ),
                    child: const Text('打开附件'),
                  ),
                  TextButton(
                    onPressed: () => unawaited(
                      showRemoteFileLinkPreviewSheet(
                        context: ctx,
                        controller: ctrl,
                        filePath: '/root/workspace/agy-mobile/lib/file_1.dart',
                        startLine: 1,
                        endLine: 2,
                      ),
                    ),
                    child: const Text('打开远程文档'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      // 1) 全屏图片预览：点击「保存到相册」触发 saveImageBytes 并弹出成功胶囊
      await tester.tap(find.text('打开图片'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('保存到相册'));
      await tester.pumpAndSettle();
      expect(saveCalls, 1);
      expect(find.text('已保存到系统相册'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭预览'));
      await tester.pumpAndSettle();

      // 2) 文件附件预览：点击「系统分享」触发 shareText
      await tester.tap(find.text('打开附件'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('系统分享'));
      await tester.pumpAndSettle();
      expect(sharedCalls.length, 1);
      expect(sharedCalls.first['text'], '# 附件正文');
      expect(sharedCalls.first['subject'], 'notes.md');
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();

      // 3) 远程只读文档预览：加载后点击「系统分享」触发 shareText
      await tester.tap(find.text('打开远程文档'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('系统分享'));
      await tester.pumpAndSettle();
      expect(sharedCalls.length, 2);
      expect(sharedCalls.last['subject'], 'file_1.dart');
      expect(sharedCalls.last['text'], contains('const line1 = 1;'));
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      ctrl.dispose();
    });
  });

  group('工作区拆瘦、Git 一键引用与下拉刷新 UI 测试', () {
    testWidgets('Git 一键引用前 12 项并附注、双向 RefreshIndicator 及文件预览拆出组件', (
      tester,
    ) async {
      await setTestViewport(tester, const Size(390, 844));
      final fakeWs = _IosWorkspaceFakeSocket(dirtyFileCount: 15);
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
            title: '工作区回归',
            cwd: '/root/workspace/agy-mobile',
            updatedAt: DateTime(2026, 11, 30, 1, 0),
          ),
        ],
        activeSessionId: 's1',
      );
      await ctrl.connectAndSync();

      await tester.pumpWidget(AgyMobileApp(controller: ctrl));
      await tester.pumpAndSettle();

      // 打开工作区弹窗
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('工作区与 Git'));
      await tester.pumpAndSettle();

      // 验证 Git Tab 存在 RefreshIndicator，下拉触发增量刷新
      expect(find.byType(RefreshIndicator), findsOneWidget);
      final beforeGitCalls = fakeWs.gitStatusCalls;
      await tester.fling(find.byType(ListView).last, const Offset(0, 320), 1000);
      await tester.pumpAndSettle();
      expect(fakeWs.gitStatusCalls, greaterThan(beforeGitCalls));
      expect(find.textContaining('工作区已更新（15 处变更'), findsOneWidget);

      // 切换文件 Tab 并验证 RefreshIndicator 与拆出的 WorkspaceFilePreviewSheet
      await tester.tap(find.textContaining('项目文件'));
      await tester.pumpAndSettle();
      expect(find.byType(RefreshIndicator), findsOneWidget);
      final beforeFileCalls = fakeWs.listFilesCalls;
      await tester.fling(find.byType(ListView).last, const Offset(0, 320), 1000);
      await tester.pumpAndSettle();
      expect(fakeWs.listFilesCalls, greaterThan(beforeFileCalls));

      await tester.tap(find.text('file_1.dart').last);
      await tester.pumpAndSettle();
      expect(find.byType(WorkspaceFilePreviewSheet), findsOneWidget);
      await tester.tap(find.text('1').last);
      await tester.pump();
      await tester.tap(find.text('2').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('引用 L1-L2'));
      await tester.pumpAndSettle();

      final inputAfterFile = tester.widget<TextField>(
        find.widgetWithText(TextField, '输入指令，/ 或 @…'),
      );
      expect(inputAfterFile.controller?.text, contains('@lib/file_1.dart:L1-L2'));
      inputAfterFile.controller?.clear();
      await tester.pump();

      // 重新打开工作区，在 Git Tab 点击「引用改动」验证前 12 项 + 超限附注 + 无双 @@
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('工作区与 Git'));
      await tester.pumpAndSettle();
      expect(find.text('引用改动'), findsOneWidget);
      await tester.tap(find.text('引用改动'));
      await tester.pumpAndSettle();

      expect(find.text('工作区与 Git（0 Token）'), findsNothing);
      final inputText = tester
          .widget<TextField>(find.widgetWithText(TextField, '输入指令，/ 或 @…'))
          .controller!
          .text;
      expect(inputText, contains('@lib/file_1.dart'));
      expect(inputText, contains('@lib/file_12.dart'));
      expect(inputText, isNot(contains('file_13.dart')));
      expect(inputText, isNot(contains('@@')));
      expect(inputText, contains('仅附前 12 / 共 15 项改动'));

      expect(tester.takeException(), isNull);
      ctrl.dispose();
    });

    testWidgets('showWorkspaceInspectorSheet 直接回调也保持紧凑路径串', (tester) async {
      await setTestViewport(tester, const Size(390, 844));
      final fakeWs = _IosWorkspaceFakeSocket(dirtyFileCount: 3);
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
      await tester.tap(find.text('引用改动'));
      await tester.pumpAndSettle();
      expect(capturedMention, 'lib/file_1.dart @lib/file_2.dart @lib/file_3.dart');

      expect(tester.takeException(), isNull);
      ctrl.dispose();
    });
  });

  group('SessionDrawer 下拉刷新与跨会话全局搜索入口测试', () {
    testWidgets('抽屉下拉刷新调用 session/list；仅在传入回调时展示全文搜按钮', (
      tester,
    ) async {
      await setTestViewport(tester, const Size(390, 844));
      final fakeWs = _IosWorkspaceFakeSocket(dirtyFileCount: 1);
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
      );
      await ctrl.connectAndSync();

      // 1) onOpenGlobalSearch == null 时不渲染「跨会话全文搜索」按钮
      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            body: SessionDrawer(
              controller: ctrl,
              onOpenSettings: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('跨会话全文搜索'), findsNothing);
      expect(find.byType(RefreshIndicator), findsOneWidget);

      // 2) onOpenGlobalSearch != null 时渲染按钮并可点击触发回调，且支持手势下拉刷新
      var globalSearchOpened = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            body: SessionDrawer(
              controller: ctrl,
              onOpenSettings: () {},
              onOpenGlobalSearch: () => globalSearchOpened++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final beforeRefreshCalls = fakeWs.listSessionsCalls;
      await tester.fling(find.byType(ListView), const Offset(0, 320), 1000);
      await tester.pumpAndSettle();
      expect(fakeWs.listSessionsCalls, greaterThan(beforeRefreshCalls));
      expect(find.textContaining('已刷新 · 共'), findsOneWidget);

      expect(find.byTooltip('跨会话全文搜索'), findsOneWidget);
      await tester.tap(find.byTooltip('跨会话全文搜索'));
      await tester.pumpAndSettle();
      expect(globalSearchOpened, 1);

      expect(tester.takeException(), isNull);
      ctrl.dispose();
    });
  });
}

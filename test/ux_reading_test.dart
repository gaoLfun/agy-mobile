import 'package:agy_mobile/core/acp_models.dart';
import 'package:agy_mobile/core/app_controller.dart';
import 'package:agy_mobile/core/local_store.dart';
import 'package:agy_mobile/ui/theme.dart';
import 'package:agy_mobile/ui/widgets/chat_message_list.dart';
import 'package:agy_mobile/ui/widgets/code_block_builder.dart';
import 'package:agy_mobile/ui/widgets/message_bubble.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'ui_test_helpers.dart';

void main() {
  String buildNumberedLines(int count) {
    return List.generate(
      count,
      (i) => 'final line${i + 1} = "sample_value_${i + 1}_with_long_suffix";',
    ).join('\n');
  }

  testWidgets('30 行代码块在 375x667 窄屏下默认折叠、可展开收起并全屏查看零溢出',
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

    final code30 = buildNumberedLines(30);
    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: HighlightedCodeCard(
              language: 'dart',
              code: code30,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('30 行'), findsOneWidget);
    expect(find.text('展开全部 30 行'), findsOneWidget);
    expect(find.textContaining('sample_value_14_'), findsOneWidget);
    expect(find.textContaining('sample_value_15_'), findsNothing);
    expect(find.byTooltip('全屏查看'), findsOneWidget);

    // 折叠态下点击复制仍完整复制全部 30 行代码
    await tester.tap(find.text('复制'));
    await tester.pump();
    expect(copiedText, code30);

    // 展开后可看到第 30 行，按钮切换为「收起」
    await tester.tap(find.text('展开全部 30 行'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('收起'), findsOneWidget);
    expect(find.textContaining('sample_value_30_'), findsOneWidget);

    // 切换行号零溢出
    await tester.tap(find.text('行号'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // 点击「收起」恢复为前 14 行预览
    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(find.text('展开全部 30 行'), findsOneWidget);
    expect(find.textContaining('sample_value_30_'), findsNothing);

    // 打开全屏查看页：验证横向滚动、换行切换、行号切换与关闭
    await tester.tap(find.byTooltip('全屏查看'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(FullscreenCodeSheet), findsOneWidget);
    expect(find.textContaining('sample_value_30_'), findsWidgets);

    // 切换自动换行（含行号模式）
    await tester.tap(
      find.descendant(
        of: find.byType(FullscreenCodeSheet),
        matching: find.text('换行'),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // 在全屏页关闭行号并切回横向滚动
    await tester.tap(
      find.descendant(
        of: find.byType(FullscreenCodeSheet),
        matching: find.text('行号'),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(FullscreenCodeSheet), findsNothing);
  });

  testWidgets('<= 25 行代码块不默认折叠，<= 12 行隐藏全屏按钮保持短卡片紧凑',
      (tester) async {
    await setTestViewport(tester, const Size(375, 667));
    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                HighlightedCodeCard(
                  language: 'dart',
                  code: buildNumberedLines(10),
                ),
                HighlightedCodeCard(
                  language: 'dart',
                  code: buildNumberedLines(25),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('展开全部'), findsNothing);
    // 10 行不显示全屏按钮，25 行显示 1 个全屏按钮
    expect(find.byTooltip('全屏查看'), findsOneWidget);
    expect(find.textContaining('sample_value_25_'), findsOneWidget);
  });

  testWidgets('ScrollToBottomFab 普通态与流式输出态胶囊渲染正常且 375x667 零溢出',
      (tester) async {
    await setTestViewport(tester, const Size(375, 667));
    var tapCount = 0;

    // 1) 普通非流式态：简洁圆形向下按钮，不显示「正在输出」
    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: Scaffold(
          body: Stack(
            children: [
              const SizedBox.expand(),
              ScrollToBottomFab(
                onTap: () => tapCount++,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('正在输出'), findsNothing);
    expect(find.byIcon(Icons.arrow_downward_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_downward_rounded));
    expect(tapCount, 1);

    // 2) 流式输出态：紧凑胶囊（呼吸色点 + 正在输出 + 向下箭头）
    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.dark(),
        home: Scaffold(
          body: Stack(
            children: [
              const SizedBox.expand(),
              ScrollToBottomFab(
                isStreaming: true,
                onTap: () => tapCount++,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull);
    expect(find.text('正在输出'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_downward_rounded), findsOneWidget);

    await tester.tap(find.text('正在输出'));
    expect(tapCount, 2);
  });

  testWidgets('超长助手回复(>2000字)展示「回开头」按钮且 375x667 窄屏全页脚按钮零溢出',
      (tester) async {
    await setTestViewport(tester, const Size(375, 667));
    var scrollTopCount = 0;

    final msg2000 = ChatMessage(
      id: 'm-2000',
      role: ChatRole.assistant,
      text: '字' * 2000,
      createdAt: DateTime(2026, 11, 30, 9, 0),
    );
    final msg2001 = ChatMessage(
      id: 'm-2001',
      role: ChatRole.assistant,
      text: '字' * 2001,
      modelName: 'gemini-4-neon-high',
      turnDurationMs: 18000,
      turnInputTokens: 1200,
      turnOutputTokens: 1200,
      createdAt: DateTime(2026, 11, 30, 9, 1),
    );

    // 恰好 2000 字不展示「回开头」
    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: MessageBubble(
              message: msg2000,
              onToggleBookmark: () {},
              onRetry: () {},
              onQuoteReply: () {},
              onScrollToTop: () => scrollTopCount++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('回开头'), findsNothing);

    // 超过 2000 字且传入 onScrollToTop：展示「回开头」且窄屏不溢出
    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: MessageBubble(
              message: msg2001,
              onToggleBookmark: () {},
              onRetry: () {},
              onQuoteReply: () {},
              onScrollToTop: () => scrollTopCount++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('回开头'), findsOneWidget);
    expect(find.byIcon(Icons.vertical_align_top_rounded), findsOneWidget);

    await tester.ensureVisible(find.text('回开头'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('回开头'));
    expect(scrollTopCount, 1);

    // 未传 onScrollToTop 时不展示「回开头」
    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: MessageBubble(message: msg2001),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('回开头'), findsNothing);
  });

  testWidgets('ChatMessageListView 外包 RepaintBoundary 隔离重绘并透传 onScrollToMessageTop',
      (tester) async {
    await setTestViewport(tester, const Size(375, 667));
    final ctrl = AppController(store: MemoryLocalStore());
    final longMsg = ChatMessage(
      id: 'm-long',
      role: ChatRole.assistant,
      text: '长文本验证' * 500,
      createdAt: DateTime(2026, 11, 30, 9, 5),
    );
    final messageKeys = <String, GlobalKey>{};
    final scrollCtrl = ScrollController();
    addTearDown(() {
      scrollCtrl.dispose();
      ctrl.dispose();
    });

    ChatMessage? scrolledTarget;
    await tester.pumpWidget(
      MaterialApp(
        theme: AgyTheme.light(),
        home: Scaffold(
          body: ChatMessageListView(
            sessionKey: 's-ux',
            scrollController: scrollCtrl,
            controller: ctrl,
            messages: [longMsg],
            searchMatches: const [],
            activeMatchMsgIdx: -1,
            highlightedMessageId: null,
            messageKeys: messageKeys,
            onDismissKeyboard: () {},
            onScrollToLatest: () {},
            onEditAndResend: (_, _, _) {},
            onScrollToMessageTop: (msg) => scrolledTarget = msg,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final boundaryFinder = find.ancestor(
      of: find.byType(MessageBubble),
      matching: find.byType(RepaintBoundary),
    );
    expect(boundaryFinder, findsWidgets);
    expect(messageKeys.containsKey('m-long'), isTrue);

    await tester.tap(find.text('回开头'));
    expect(scrolledTarget?.id, 'm-long');
  });
}

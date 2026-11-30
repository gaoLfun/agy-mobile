/// 常用语光标占位、长按拖拽排序与长粘贴自动折叠胶囊独立回归测试。
library;

import 'package:agy_mobile/core/app_controller.dart';
import 'package:agy_mobile/core/local_store.dart';
import 'package:agy_mobile/core/snippet_cursor.dart';
import 'package:agy_mobile/ui/theme.dart';
import 'package:agy_mobile/ui/widgets/composer_bar.dart';
import 'package:agy_mobile/ui/widgets/composer_sheets.dart';
import 'package:agy_mobile/ui/widgets/expanded_composer_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'ui_test_helpers.dart';

void main() {
  group('applySnippetWithCursor 纯函数', () {
    test('支持 | 占位并在空输入中精准落点', () {
      final res = applySnippetWithCursor(
        TextEditingValue.empty,
        '请检查 | 的并发安全',
      );
      expect(res.text, '请检查  的并发安全');
      expect(res.selection, const TextSelection.collapsed(offset: 4));
    });

    test('支持 {{}} 占位并在两者共存时取首个命中', () {
      final braceFirst = applySnippetWithCursor(
        TextEditingValue.empty,
        '修复 {{}} 中的 | 异常',
      );
      expect(braceFirst.text, '修复  中的 | 异常');
      expect(braceFirst.selection, const TextSelection.collapsed(offset: 3));

      final pipeFirst = applySnippetWithCursor(
        TextEditingValue.empty,
        '修复 | 中的 {{}} 异常',
      );
      expect(pipeFirst.text, '修复  中的 {{}} 异常');
      expect(pipeFirst.selection, const TextSelection.collapsed(offset: 3));
    });

    test('无标记时平滑插入并自动补分隔，光标置末尾', () {
      final res = applySnippetWithCursor(
        const TextEditingValue(
          text: '你好',
          selection: TextSelection.collapsed(offset: 2),
        ),
        '先出方案，别急着动手',
      );
      expect(res.text, '你好 先出方案，别急着动手');
      expect(
        res.selection,
        TextSelection.collapsed(offset: res.text.length),
      );
    });

    test('支持选中区间中间替换并精准落点', () {
      const origin = '请分析 TARGET 然后输出结论';
      final start = origin.indexOf('TARGET');
      final end = start + 'TARGET'.length;
      final res = applySnippetWithCursor(
        TextEditingValue(
          text: origin,
          selection: TextSelection(baseOffset: start, extentOffset: end),
        ),
        '`{{}}`',
      );
      expect(res.text, '请分析 `` 然后输出结论');
      expect(res.selection, TextSelection.collapsed(offset: start + 1));
    });
  });

  group('SmartPaste 纯函数', () {
    test('shouldFoldPastedText 校验字符数与行数阈值', () {
      expect(shouldFoldPastedText('a' * (smartPasteMinChars - 1)), isFalse);
      expect(shouldFoldPastedText('a' * smartPasteMinChars), isTrue);

      final elevenLines = List.generate(11, (i) => 'line $i').join('\n');
      final twelveLines = List.generate(12, (i) => 'line $i').join('\n');
      expect(shouldFoldPastedText(elevenLines), isFalse);
      expect(shouldFoldPastedText(twelveLines), isTrue);
    });

    test('extractSmartPaste 保留前后提问并精确抽离大段粘贴', () {
      final smallDelta = extractSmartPaste('a', 'a${'b' * 78}');
      expect(smallDelta, isNull);

      final shortLines = List.generate(8, (i) => 'log_$i: ok_12345').join('\n');
      expect(extractSmartPaste('', shortLines), isNull);

      final fifteenLines = List.generate(
        15,
        (i) => '2026-11-30 INFO worker-$i completed',
      ).join('\n');
      const prefix = '请分析这段日志：';
      const suffix = ' 谢谢';
      final extracted = extractSmartPaste(
        '$prefix$suffix',
        '$prefix$fifteenLines$suffix',
      );
      expect(extracted, isNotNull);
      expect(extracted!.remainingText, '$prefix$suffix');
      expect(extracted.pastedSegment, fifteenLines);
      expect(extracted.cursorOffset, prefix.length);
    });

    test('composeTextWithSmartPastes 按顺序以换行拼接文本与胶囊', () {
      final p1 = SmartPasteSnippet.fromText('block1', id: 'p1');
      final p2 = SmartPasteSnippet.fromText('block2', id: 'p2');
      expect(composeTextWithSmartPastes('提问内容', const []), '提问内容');
      expect(composeTextWithSmartPastes('   ', [p1, p2]), 'block1\nblock2');
      expect(
        composeTextWithSmartPastes('请看以下输出：\n', [p1, p2]),
        '请看以下输出：\nblock1\nblock2',
      );
    });
  });

  group('常用语拖拽排序、编辑提示与大编辑框光标落点', () {
    testWidgets('showQuickPromptsSheet 支持长按拖拽排序并立即持久化，弹窗含 | 提示 (375x667)', (
      tester,
    ) async {
      await setTestViewport(tester, const Size(375, 667));
      final ctrl = AppController(store: MemoryLocalStore());
      addTearDown(ctrl.dispose);

      final persistedUpdates = <List<String>>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showQuickPromptsSheet(
                    context: ctx,
                    controller: ctrl,
                    onSelectPrompt: (_) {},
                    onUpdatePrompts: (next) {
                      persistedUpdates.add(next);
                      ctrl.updatePreferences(
                        ctrl.preferences.copyWith(quickPrompts: next),
                      );
                    },
                  ),
                  child: const Text('打开常用语'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开常用语'));
      await tester.pumpAndSettle();

      final initial = List<String>.from(ctrl.preferences.quickPrompts);
      expect(initial.length, greaterThanOrEqualTo(3));

      // 长按第 0 项并向下拖过第 1 项与第 2 项
      final firstItem = find.text(initial[0]);
      final thirdItem = find.text(initial[2]);
      final startCenter = tester.getCenter(firstItem);
      final targetBottom = tester.getBottomLeft(thirdItem).dy + 12;
      final gesture = await tester.startGesture(startCenter);
      await tester.pump(const Duration(milliseconds: 650));
      await gesture.moveTo(Offset(startCenter.dx, targetBottom));
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pumpAndSettle();

      expect(persistedUpdates, isNotEmpty);
      expect(ctrl.preferences.quickPrompts.first, isNot(initial.first));
      expect(tester.takeException(), isNull);

      // 空输入点「添加」弹出新增常用语对话框，显示 | 光标占位提示
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();
      expect(find.text('新增常用语'), findsOneWidget);
      expect(find.text('提示：可用 | 标记插入后的光标落点'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, '输入常用语内容…'),
        '检查 | 是否有泄露',
      );
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(ctrl.preferences.quickPrompts.contains('检查 | 是否有泄露'), isTrue);
      expect(tester.takeException(), isNull);

      // 右滑编辑已有常用语，弹窗同样显示 | 提示并支持保存
      await tester.drag(
        find.text('检查 | 是否有泄露'),
        const Offset(240, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('编辑常用语'), findsOneWidget);
      expect(find.text('提示：可用 | 标记插入后的光标落点'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, '输入常用语内容…'),
        '检查 {{}} 是否泄露',
      );
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(ctrl.preferences.quickPrompts.contains('检查 {{}} 是否泄露'), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('expanded_composer_sheet 插入带 | 的常用语后精准定位光标', (
      tester,
    ) async {
      await setTestViewport(tester, const Size(375, 667));
      final ctrl = buildRichController();
      await ctrl.updatePreferences(
        ctrl.preferences.copyWith(
          quickPrompts: const ['分析 `|` 的根因'],
        ),
      );
      addTearDown(ctrl.dispose);

      final inputCtrl = TextEditingController(text: '前置说明');
      addTearDown(inputCtrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () => showExpandedComposerSheet(
                  context: ctx,
                  controller: ctrl,
                  inputController: inputCtrl,
                  onDraftChanged: (_) {},
                  onSend: () {},
                ),
                child: const Text('展开编辑'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('展开编辑'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('常用语'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('分析 `|` 的根因'));
      await tester.pumpAndSettle();

      expect(inputCtrl.text, '前置说明 分析 `` 的根因');
      expect(
        inputCtrl.selection,
        const TextSelection.collapsed(offset: '前置说明 分析 `'.length),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('ComposerBar 长粘贴自动折叠胶囊与预览还原 (375x667)', () {
    testWidgets('粘贴 15 行文本自动折成胶囊，支持预览/还原/移除且零溢出', (
      tester,
    ) async {
      await setTestViewport(tester, const Size(375, 667));
      final ctrl = buildRichController();
      addTearDown(ctrl.dispose);

      final inputCtrl = TextEditingController(text: '请看日志：');
      addTearDown(inputCtrl.dispose);

      final pastedLines = List.generate(
        15,
        (i) => 'E/Worker($i): connection timeout at step $i',
      ).join('\n');

      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: _SmartPasteHarness(
            controller: ctrl,
            inputController: inputCtrl,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 模拟用户在现有提问后一次性粘贴 15 行长日志
      await tester.enterText(
        find.widgetWithText(TextField, '输入指令，/ 或 @…'),
        '请看日志：$pastedLines',
      );
      await tester.pumpAndSettle();

      expect(inputCtrl.text, '请看日志：');
      expect(find.text('粘贴文本 · 15行'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 清空输入框文本后，有胶囊时仍允许发送
      inputCtrl.clear();
      await tester.pumpAndSettle();
      final sendBtn = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.arrow_upward_rounded),
      );
      expect(sendBtn.onPressed, isNotNull);

      // 点击胶囊弹出预览，校验「复制 / 还原到输入框 / 移除」三按钮与内容无溢出
      await tester.tap(find.text('粘贴文本 · 15行'));
      await tester.pumpAndSettle();
      expect(find.text('复制'), findsOneWidget);
      expect(find.text('还原到输入框'), findsOneWidget);
      expect(find.text('移除'), findsOneWidget);
      expect(find.textContaining('connection timeout at step 14'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 点击「还原到输入框」将原文回填输入框并移除胶囊，且不会再次被折叠
      await tester.tap(find.text('还原到输入框'));
      await tester.pumpAndSettle();
      expect(find.text('粘贴文本 · 15行'), findsNothing);
      expect(inputCtrl.text, pastedLines);
      expect(tester.takeException(), isNull);

      // 再次触发粘贴并通过右上 × 直接移除
      inputCtrl.clear();
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, '输入指令，/ 或 @…'),
        pastedLines,
      );
      await tester.pumpAndSettle();
      expect(find.text('粘贴文本 · 15行'), findsOneWidget);

      await tester.tap(find.byTooltip('移除粘贴文本'));
      await tester.pumpAndSettle();
      expect(find.text('粘贴文本 · 15行'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}

class _SmartPasteHarness extends StatefulWidget {
  final AppController controller;
  final TextEditingController inputController;

  const _SmartPasteHarness({
    required this.controller,
    required this.inputController,
  });

  @override
  State<_SmartPasteHarness> createState() => _SmartPasteHarnessState();
}

class _SmartPasteHarnessState extends State<_SmartPasteHarness> {
  final List<SmartPasteSnippet> _pastes = [];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Align(
        alignment: Alignment.bottomCenter,
        child: ComposerBar(
          controller: widget.controller,
          inputController: widget.inputController,
          pendingImages: const [],
          pendingPastes: _pastes,
          onAddSmartPaste: (s) => setState(() => _pastes.add(s)),
          onRemoveSmartPaste: (id) =>
              setState(() => _pastes.removeWhere((p) => p.id == id)),
          onRestoreSmartPaste: (s) => setState(() {
            _pastes.removeWhere((p) => p.id == s.id);
            final cur = widget.inputController.text;
            final next = cur.trim().isEmpty ? s.text : '$cur\n${s.text}';
            widget.inputController.value = TextEditingValue(
              text: next,
              selection: TextSelection.collapsed(offset: next.length),
            );
          }),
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
    );
  }
}

/// 端侧语音朗读（TTS）与流式保亮屏（Keep Screen Awake）回归测试套件。
library;

import 'package:agy_mobile/core/app_controller.dart';
import 'package:agy_mobile/core/memory_local_store.dart';
import 'package:agy_mobile/core/native_bridge.dart';
import 'package:agy_mobile/core/tts_service.dart';
import 'package:agy_mobile/ui/settings_screen.dart';
import 'package:agy_mobile/ui/theme.dart';
import 'package:agy_mobile/ui/widgets/tts_mini_bar.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const nativeChannel = MethodChannel('com.gaolfun.agymobile/native');

  group('prepareMarkdownForTts', () {
    test('跳过围栏代码块并清洗链接、标题与表格符号', () {
      const raw = '''
# 排查结论

这是 **核心原因**，详见 [设计文档](https://example.com/docs?a=1) 与 https://example.com/raw 。

```dart
void main() {
  print('secret');
}
```

请运行 `flutter test` 验证：

| 模块 | 状态 |
| --- | --- |
| TTS | 通过 |
''';
      final cleaned = prepareMarkdownForTts(raw);
      expect(cleaned, contains('排查结论'));
      expect(cleaned, contains('这是 核心原因，详见 设计文档 与 链接 。'));
      expect(cleaned, contains('此处省略一段代码。'));
      expect(cleaned, isNot(contains("print('secret')")));
      expect(cleaned, isNot(contains('https://')));
      expect(cleaned, isNot(contains('**')));
      expect(cleaned, isNot(contains('`')));
      expect(cleaned, isNot(contains('|')));
      expect(cleaned, contains('请运行 flutter test 验证：'));
      expect(cleaned, contains('模块 状态'));
      expect(cleaned, contains('TTS 通过'));
    });

    test('空白输入返回空串', () {
      expect(prepareMarkdownForTts('   \n\t  '), isEmpty);
    });
  });

  group('TtsController', () {
    test('播放、暂停、倍速循环与停止状态流转完整', () async {
      final spokenCalls = <(String, double)>[];
      var pauseCalls = 0;
      var stopCalls = 0;
      final ratesNotified = <double>[];

      final tts = TtsController(
        bindNativeHandler: false,
        speakFn: (text, {double rate = 1.0}) async {
          spokenCalls.add((text, rate));
          return true;
        },
        pauseFn: () async {
          pauseCalls++;
        },
        stopFn: () async {
          stopCalls++;
        },
        onRateChanged: ratesNotified.add,
      );

      expect(tts.state, TtsPlaybackState.idle);
      expect(tts.rate, 1.0);
      expect(tts.activeMessageId, isNull);

      final ok = await tts.speakMarkdown('msg-1', '**你好**，详见 https://a.b');
      expect(ok, isTrue);
      expect(tts.state, TtsPlaybackState.speaking);
      expect(tts.activeMessageId, 'msg-1');
      expect(spokenCalls.single, ('你好，详见 链接', 1.0));

      await tts.togglePause();
      expect(tts.state, TtsPlaybackState.paused);
      expect(pauseCalls, 1);

      await tts.togglePause();
      expect(tts.state, TtsPlaybackState.speaking);
      expect(pauseCalls, 2);

      await tts.cycleRate();
      expect(tts.rate, 1.25);
      expect(ratesNotified, [1.25]);
      expect(spokenCalls.last, ('你好，详见 链接', 1.25));

      await tts.cycleRate();
      expect(tts.rate, 1.5);
      await tts.cycleRate();
      expect(tts.rate, 1.0);

      tts.handleNativeState('paused');
      expect(tts.state, TtsPlaybackState.paused);
      tts.handleNativeState('idle');
      expect(tts.state, TtsPlaybackState.idle);
      expect(tts.activeMessageId, isNull);

      await tts.speakMarkdown('msg-2', '第二条');
      expect(tts.activeMessageId, 'msg-2');
      await tts.stop();
      expect(tts.state, TtsPlaybackState.idle);
      expect(tts.activeMessageId, isNull);
      expect(stopCalls, 1);

      tts.dispose();
    });

    test('底层返回 false 时安全回落到 idle', () async {
      final tts = TtsController(
        bindNativeHandler: false,
        speakFn: (text, {double rate = 1.0}) async => false,
        stopFn: () async {},
        pauseFn: () async {},
      );
      final ok = await tts.speakMarkdown('m1', '测试文本');
      expect(ok, isFalse);
      expect(tts.state, TtsPlaybackState.idle);
      expect(tts.activeMessageId, isNull);
      tts.dispose();
    });
  });

  group('TtsMiniBar', () {
    testWidgets('idle 零占高，播放态在 375x667 窄屏零溢出且交互正常', (tester) async {
      await tester.binding.setSurfaceSize(const Size(375, 667));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final tts = TtsController(
        bindNativeHandler: false,
        speakFn: (text, {double rate = 1.0}) async => true,
        stopFn: () async {},
        pauseFn: () async {},
      );
      addTearDown(tts.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: Scaffold(
            body: Column(
              children: [
                TtsMiniBar(tts: tts),
                const Expanded(child: SizedBox.shrink()),
              ],
            ),
          ),
        ),
      );

      expect(find.text('正在朗读'), findsNothing);
      expect(tester.getSize(find.byType(TtsMiniBar)).height, 0);

      await tts.speakMarkdown('m1', '这是一段测试朗读内容');
      await tester.pumpAndSettle();

      expect(find.text('正在朗读'), findsOneWidget);
      expect(find.text('1.0x'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('1.0x'));
      await tester.pumpAndSettle();
      expect(find.text('1.25x'), findsOneWidget);

      await tester.tap(find.byTooltip('暂停朗读'));
      await tester.pumpAndSettle();
      expect(find.text('已暂停'), findsOneWidget);

      await tester.tap(find.byTooltip('停止朗读'));
      await tester.pumpAndSettle();
      expect(find.text('已暂停'), findsNothing);
      expect(tester.getSize(find.byType(TtsMiniBar)).height, 0);
      expect(tester.takeException(), isNull);
    });
  });

  group('AppPreferences & SettingsScreen', () {
    test('AppPreferences 默认值、序列化与旧配置向后兼容', () {
      const defaults = AppPreferences();
      expect(defaults.keepScreenAwake, isTrue);
      expect(defaults.ttsRate, 1.0);

      final updated = defaults.copyWith(keepScreenAwake: false, ttsRate: 1.5);
      final roundTrip = AppPreferences.fromJson(updated.toJson());
      expect(roundTrip.keepScreenAwake, isFalse);
      expect(roundTrip.ttsRate, 1.5);

      final legacy = AppPreferences.fromJson(const {'themeMode': 'dark'});
      expect(legacy.themeMode, 'dark');
      expect(legacy.keepScreenAwake, isTrue);
      expect(legacy.ttsRate, 1.0);
    });

    testWidgets('设置页展示并切换「生成时保持屏幕常亮」开关', (tester) async {
      await tester.binding.setSurfaceSize(const Size(375, 667));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final ctrl = AppController(store: MemoryLocalStore());
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AgyTheme.light(),
          home: SettingsScreen(controller: ctrl),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('生成时保持屏幕常亮'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(ctrl.preferences.keepScreenAwake, isTrue);

      await tester.tap(find.text('生成时保持屏幕常亮'));
      await tester.pumpAndSettle();
      expect(ctrl.preferences.keepScreenAwake, isFalse);
      expect(tester.takeException(), isNull);
    });
  });

  group('NativeBridge keepAwake & TTS channel', () {
    test('未注册原生插件时安全降级且不抛异常', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, null);

      await setKeepScreenAwakeNative(true);
      expect(await speakTextNative('测试文本', rate: 1.25), isFalse);
      await pauseOrResumeSpeakingNative();
      await stopSpeakingNative();
    });

    test('Mock MethodChannel 验证保亮屏参数与 TTS 状态事件派发', () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
        calls.add(call);
        if (call.method == 'speakText') return true;
        return true;
      });
      addTearDown(() {
        setTtsStateHandler(null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(nativeChannel, null);
      });

      await setKeepScreenAwakeNative(true);
      await setKeepScreenAwakeNative(false);
      expect(calls[0].method, 'setKeepScreenAwake');
      expect(calls[0].arguments, {'enabled': true});
      expect(calls[1].method, 'setKeepScreenAwake');
      expect(calls[1].arguments, {'enabled': false});

      final events = <String>[];
      setTtsStateHandler(events.add);

      final ok = await speakTextNative('朗读内容', rate: 1.5);
      expect(ok, isTrue);
      expect(calls[2].method, 'speakText');
      expect(calls[2].arguments, {'text': '朗读内容', 'rate': 1.5});

      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      await messenger.handlePlatformMessage(
        nativeChannel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onTtsStateChanged', {'state': 'speaking'}),
        ),
        (_) {},
      );
      await messenger.handlePlatformMessage(
        nativeChannel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onTtsStateChanged', {'state': 'paused'}),
        ),
        (_) {},
      );
      await messenger.handlePlatformMessage(
        nativeChannel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onTtsStateChanged', {'state': 'idle'}),
        ),
        (_) {},
      );

      expect(events, ['speaking', 'paused', 'idle']);

      await pauseOrResumeSpeakingNative();
      await stopSpeakingNative();
      expect(calls[3].method, 'pauseOrResumeSpeaking');
      expect(calls[4].method, 'stopSpeaking');
    });
  });
}

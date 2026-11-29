import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 在本地 Golden 测试中加载真实中文字体与 Material Icons，避免方块占位符。
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();

  final latinFont = File('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf');
  final monoFont = File('/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf');
  final cjkFont = File('/usr/share/fonts/truetype/droid/DroidSansFallbackFull.ttf');

  final latinData = latinFont.existsSync()
      ? ByteData.sublistView(await latinFont.readAsBytes())
      : null;
  final monoData = monoFont.existsSync()
      ? ByteData.sublistView(await monoFont.readAsBytes())
      : null;
  final cjkData = cjkFont.existsSync()
      ? ByteData.sublistView(await cjkFont.readAsBytes())
      : null;

  for (final family in ['Roboto', '.AppleSystemUIFont', 'PingFang SC']) {
    final loader = FontLoader(family);
    if (latinData != null) loader.addFont(Future.value(latinData));
    if (cjkData != null) loader.addFont(Future.value(cjkData));
    await loader.load();
  }
  if (monoData != null || cjkData != null) {
    final monoLoader = FontLoader('monospace');
    if (monoData != null) monoLoader.addFont(Future.value(monoData));
    if (cjkData != null) monoLoader.addFont(Future.value(cjkData));
    await monoLoader.load();
  }

  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter';
  final iconFont = File(
    '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  if (iconFont.existsSync()) {
    final bytes = await iconFont.readAsBytes();
    final loader = FontLoader('MaterialIcons');
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
  }

  await testMain();
}

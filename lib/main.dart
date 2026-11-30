/// Agy Mobile 应用入口：初始化控制器并按偏好独立驱动 MaterialApp，避免流式输出触发全树重建。
library;

import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';

import 'core/app_controller.dart';
import 'core/local_store.dart';
import 'ui/chat_screen.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = AppController(store: DeviceLocalStore());
  unawaited(controller.bootstrap());
  runApp(AgyMobileApp(controller: controller));
}

class AgyMobileApp extends StatelessWidget {
  final AppController controller;

  const AgyMobileApp({super.key, required this.controller});

  ThemeMode _resolveThemeMode(String mode) {
    switch (mode) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  @override
  Widget build(BuildContext context) {
    // 仅监听轻量 preferencesNotifier，彻底隔离流式吐字期间 notifyListeners() 对 MaterialApp 的整树重建
    return ValueListenableBuilder<AppPreferences>(
      valueListenable: controller.preferencesNotifier,
      builder: (context, prefs, _) {
        final scale = prefs.textScale.clamp(0.85, 1.3);
        return MaterialApp(
          title: 'Agy',
          debugShowCheckedModeBanner: false,
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: AgyTheme.light(),
          darkTheme: AgyTheme.dark(),
          themeMode: _resolveThemeMode(prefs.themeMode),
          builder: (context, child) {
            return MediaQuery.withClampedTextScaling(
              minScaleFactor: scale,
              maxScaleFactor: scale,
              child: child ?? const SizedBox.shrink(),
            );
          },
          home: ChatScreen(controller: controller),
        );
      },
    );
  }
}

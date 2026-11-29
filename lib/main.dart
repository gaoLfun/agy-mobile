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

  @override
  Widget build(BuildContext context) {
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
      themeMode: ThemeMode.system,
      home: ChatScreen(controller: controller),
    );
  }
}

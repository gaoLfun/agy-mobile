import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// 本地通知抽象：iOS 真机走本地横幅，Web/桌面/单测安全回退。
abstract class LocalNotifier {
  Future<void> init();
  Future<void> show({
    required int id,
    required String title,
    required String body,
  });
}

/// 纯空实现（供单元测试与无头验证使用）。
class NoopLocalNotifier implements LocalNotifier {
  const NoopLocalNotifier();

  @override
  Future<void> init() async {}

  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
  }) async {}
}

/// 基于 flutter_local_notifications 的 iOS 免证书本地横幅提醒实现。
class DeviceLocalNotifier implements LocalNotifier {
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  bool get _isIosDevice =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  Future<void> init() async {
    if (!_isIosDevice || _initialized) return;
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          iOS: DarwinInitializationSettings(
            requestAlertPermission: true,
            requestBadgePermission: true,
            requestSoundPermission: true,
          ),
        ),
      );
      _initialized = true;
    } catch (_) {
      // 通知插件在测试环境或无权限设备上可能不可用，静默降级不阻断主流程
    }
  }

  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
  }) async {
    if (!_isIosDevice) return;
    try {
      if (!_initialized) {
        await init();
      }
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: const NotificationDetails(
          iOS: DarwinNotificationDetails(
            presentAlert: true,
            presentBanner: true,
            presentList: true,
            presentSound: true,
          ),
        ),
      );
    } catch (_) {
      // 本地通知投递失败时静默降级，避免影响主业务状态更新
    }
  }
}

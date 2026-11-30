/// 本地通知抽象与 iOS 本地横幅实现，支持点击通知回传载荷与冷启动直达。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// 本地通知抽象：iOS 真机走本地横幅，Web/桌面/单测安全回退。
abstract class LocalNotifier {
  /// 冷启动点击通知拉起应用时携带的载荷（如 sessionId）；无则为 null。
  String? get initialPayload;

  Future<void> init();

  Future<void> show({
    required int id,
    required String title,
    required String body,
    String? payload,
  });

  /// 注册点击通知横幅时的回调（仅在 payload 非空时触发）。
  void setOnNotificationTap(void Function(String payload)? handler);
}

/// 纯空实现（供单元测试与无头验证使用）。
class NoopLocalNotifier implements LocalNotifier {
  const NoopLocalNotifier();

  @override
  String? get initialPayload => null;

  @override
  Future<void> init() async {}

  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {}

  @override
  void setOnNotificationTap(void Function(String payload)? handler) {}
}

/// 基于 flutter_local_notifications 的 iOS 免证书本地横幅提醒实现。
class DeviceLocalNotifier implements LocalNotifier {
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  String? _initialPayload;
  void Function(String payload)? _onNotificationTap;

  @override
  String? get initialPayload => _initialPayload;

  @override
  void setOnNotificationTap(void Function(String payload)? handler) {
    _onNotificationTap = handler;
  }

  bool get _isIosDevice =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  void _handleNotificationResponse(NotificationResponse response) {
    final raw = response.payload?.trim() ?? '';
    if (raw.isNotEmpty) {
      _onNotificationTap?.call(raw);
    }
  }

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
        onDidReceiveNotificationResponse: _handleNotificationResponse,
      );
      final launchDetails = await _plugin.getNotificationAppLaunchDetails();
      if (launchDetails != null && launchDetails.didNotificationLaunchApp) {
        final raw = launchDetails.notificationResponse?.payload?.trim() ?? '';
        if (raw.isNotEmpty) {
          _initialPayload = raw;
        }
      }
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
    String? payload,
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
        payload: payload,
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

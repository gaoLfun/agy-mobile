import 'package:flutter/services.dart';

/// iOS 原生分享与保存图片到相册服务（零第三方依赖，复用原生桥接通道）。
class NativeShareService {
  static const MethodChannel _channel =
      MethodChannel('com.gaolfun.agymobile/native');

  const NativeShareService._();

  /// 调用系统原生分享面板分享文本；无原生插件实现时自动回落至剪贴板并返回 false。
  static Future<bool> shareText(String text, {String? subject}) async {
    if (text.isEmpty) return false;
    final cleanSubject = subject?.trim();
    try {
      final ok = await _channel.invokeMethod<bool>('shareText', <String, dynamic>{
        'text': text,
        if (cleanSubject != null && cleanSubject.isNotEmpty)
          'subject': cleanSubject,
      });
      return ok ?? false;
    } on MissingPluginException {
      await Clipboard.setData(ClipboardData(text: text));
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 将图片原始字节保存到系统相册，返回保存状态与友好中文错误提示。
  static Future<({bool ok, String? error})> saveImageBytes(
    Uint8List bytes,
  ) async {
    if (bytes.isEmpty) {
      return (ok: false, error: '图片数据为空，无法保存');
    }
    try {
      final raw = await _channel.invokeMethod<dynamic>(
        'saveImageBytes',
        <String, dynamic>{'bytes': bytes},
      );
      if (raw is Map) {
        final ok = raw['ok'] == true;
        final err = raw['error']?.toString().trim();
        return (
          ok: ok,
          error: ok
              ? null
              : (err != null && err.isNotEmpty ? err : '保存图片到相册失败'),
        );
      }
      if (raw == true) {
        return (ok: true, error: null);
      }
      return (ok: false, error: '当前环境不支持保存图片到相册');
    } on MissingPluginException {
      return (ok: false, error: '当前环境不支持原生相册保存');
    } on PlatformException catch (e) {
      final msg = e.message?.trim();
      return (
        ok: false,
        error: msg != null && msg.isNotEmpty ? msg : '保存到相册失败',
      );
    }
  }
}

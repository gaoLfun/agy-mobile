/// 跨平台 WebSocket 传输抽象接口与连接工厂。
library;

import 'ws_transport_stub.dart'
    if (dart.library.io) 'ws_transport_io.dart'
    if (dart.library.js_interop) 'ws_transport_web.dart';

/// 跨平台 WebSocket 传输抽象：
/// - iOS / 原生平台走 dart:io WebSocket，支持自定义 Authorization 与 X-Client-Id Header；
/// - Web 联调环境通过本机测试代理注入 Header，不削弱生产桥接安全。
abstract class AcpWebSocket {
  Stream<String> get messages;
  int? get closeCode;
  String? get closeReason;
  void send(String text);
  void ping();
  Future<void> close();
}

typedef AcpWebSocketConnector = Future<AcpWebSocket> Function(
  Uri uri, {
  required Map<String, String> headers,
});

Future<AcpWebSocket> connectPlatformWebSocket(
  Uri uri, {
  required Map<String, String> headers,
}) =>
    createPlatformWebSocket(uri, headers: headers);

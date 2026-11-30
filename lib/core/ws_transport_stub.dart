/// WebSocket 传输层平台条件导入兜底桩实现。
library;

import 'ws_transport.dart';

Future<AcpWebSocket> createPlatformWebSocket(
  Uri uri, {
  required Map<String, String> headers,
}) {
  throw UnsupportedError('当前平台不支持 WebSocket 连接');
}

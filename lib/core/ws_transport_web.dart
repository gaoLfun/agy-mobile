/// Web 平台 WebSocket 传输层实现（基于 web_socket_channel）。
library;

import 'dart:async';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'ws_transport.dart';

class _WebAcpWebSocket implements AcpWebSocket {
  final WebSocketChannel _channel;
  final StreamController<String> _controller = StreamController<String>();

  _WebAcpWebSocket(this._channel) {
    _channel.stream.listen(
      (data) {
        if (data is String) {
          _controller.add(data);
        }
      },
      onError: _controller.addError,
      onDone: _controller.close,
    );
  }

  @override
  Stream<String> get messages => _controller.stream;

  @override
  int? get closeCode => _channel.closeCode;

  @override
  String? get closeReason => _channel.closeReason;

  @override
  void send(String text) {
    _channel.sink.add(text);
  }

  @override
  void ping() {}

  @override
  Future<void> close() async {
    try {
      await _channel.sink.close();
    } catch (_) {
      // WebSocket Sink 可能已关闭，忽略收尾异常
    }
  }
}

Future<AcpWebSocket> createPlatformWebSocket(
  Uri uri, {
  required Map<String, String> headers,
}) async {
  final channel = WebSocketChannel.connect(uri);
  await channel.ready.timeout(const Duration(seconds: 10));
  return _WebAcpWebSocket(channel);
}

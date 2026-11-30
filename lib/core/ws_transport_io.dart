/// 原生 IO 平台（iOS/macOS/Linux）WebSocket 传输层实现，支持自定义 Bearer 鉴权请求头。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ws_transport.dart';

class _IoAcpWebSocket implements AcpWebSocket {
  final WebSocket _socket;
  final StreamController<String> _controller = StreamController<String>();

  _IoAcpWebSocket(this._socket) {
    // 协议级 Ping 由 dart:io 底层每 25s 维护（切后台时由上层控制断开/重连）
    _socket.pingInterval = const Duration(seconds: 25);
    _socket.listen(
      (data) {
        if (data is String) {
          _controller.add(data);
        } else if (data is List<int>) {
          _controller.add(utf8.decode(data, allowMalformed: true));
        }
      },
      onError: _controller.addError,
      onDone: _controller.close,
    );
  }

  @override
  Stream<String> get messages => _controller.stream;

  @override
  int? get closeCode => _socket.closeCode;

  @override
  String? get closeReason => _socket.closeReason;

  @override
  void send(String text) {
    if (_socket.readyState == WebSocket.open) {
      _socket.add(text);
    }
  }

  @override
  void ping() {
    // dart:io 已由 pingInterval 发送标准 WebSocket Ping 帧，无需额外应用层噪声请求
  }

  @override
  Future<void> close() async {
    try {
      await _socket.close();
    } catch (_) {
      // Socket 可能已由对端关闭，忽略收尾异常
    }
  }
}

Future<AcpWebSocket> createPlatformWebSocket(
  Uri uri, {
  required Map<String, String> headers,
}) async {
  final socket = await WebSocket.connect(
    uri.toString(),
    headers: headers,
  ).timeout(const Duration(seconds: 10));
  return _IoAcpWebSocket(socket);
}

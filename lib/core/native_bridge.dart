/// iOS 原生能力 MethodChannel 桥接（外链跳转、语音听写、系统文件选择与 Deep Link 监听）。
library;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import 'acp_models.dart';

const MethodChannel _nativeChannel =
    MethodChannel('com.gaolfun.agymobile/native');

const int maxPendingFileCount = 5;
const int maxPendingTotalBytes = 10 * 1024 * 1024;

const Set<String> _textFileExts = {
  'txt', 'md', 'markdown', 'json', 'yaml', 'yml', 'toml', 'xml', 'csv', 'tsv',
  'html', 'htm', 'css', 'scss', 'js', 'mjs', 'cjs', 'ts', 'tsx', 'jsx',
  'dart', 'py', 'rb', 'go', 'rs', 'java', 'kt', 'swift', 'c', 'h', 'cpp',
  'hpp', 'cs', 'php', 'sh', 'bash', 'zsh', 'sql', 'ini', 'conf', 'cfg',
  'env', 'log', 'gradle', 'properties', 'dockerfile', 'makefile', 'gitignore',
};

void Function(String text, bool isFinal)? _voiceResultCb;
void Function(String error)? _voiceErrorCb;
VoidCallback? _voiceStoppedCb;
void Function(String url)? _deepLinkCb;
void Function()? _backgroundGraceExpiringCb;
void Function(String state)? _ttsStateCb;

void _syncNativeChannelHandler() {
  if (_voiceResultCb == null &&
      _voiceErrorCb == null &&
      _voiceStoppedCb == null &&
      _deepLinkCb == null &&
      _backgroundGraceExpiringCb == null &&
      _ttsStateCb == null) {
    _nativeChannel.setMethodCallHandler(null);
    return;
  }
  _nativeChannel.setMethodCallHandler((call) async {
    if (call.method == 'onVoiceResult' && call.arguments is Map) {
      final args = call.arguments as Map;
      final text = (args['text'] as String?) ?? '';
      final isFinal = args['isFinal'] == true;
      _voiceResultCb?.call(text, isFinal);
    } else if (call.method == 'onVoiceError') {
      _voiceErrorCb?.call('${call.arguments ?? '语音识别中断'}');
    } else if (call.method == 'onVoiceStopped') {
      _voiceStoppedCb?.call();
    } else if (call.method == 'onDeepLink' && call.arguments is String) {
      _deepLinkCb?.call(call.arguments as String);
    } else if (call.method == 'onBackgroundGraceExpiring') {
      _backgroundGraceExpiringCb?.call();
    } else if (call.method == 'onTtsStateChanged') {
      String? state;
      if (call.arguments is Map) {
        state = (call.arguments as Map)['state'] as String?;
      } else if (call.arguments is String) {
        state = call.arguments as String;
      }
      if (state != null && state.isNotEmpty) {
        _ttsStateCb?.call(state);
      }
    }
  });
}

/// 绑定原生 iOS 端侧语音听写回调（onVoiceResult / onVoiceError / onVoiceStopped）。
void setNativeVoiceCallbacks({
  void Function(String text, bool isFinal)? onResult,
  void Function(String error)? onError,
  VoidCallback? onStopped,
}) {
  _voiceResultCb = onResult;
  _voiceErrorCb = onError;
  _voiceStoppedCb = onStopped;
  _syncNativeChannelHandler();
}

/// 绑定原生 iOS Deep Link（agy://connect?...）热唤起回调。
void setNativeDeepLinkCallback(void Function(String url)? onDeepLink) {
  _deepLinkCb = onDeepLink;
  _syncNativeChannelHandler();
}

/// 绑定 iOS 后台宽限任务即将到期回调（供上层提前优雅断开传输连接）。
void setBackgroundGraceExpiringHandler(void Function()? handler) {
  _backgroundGraceExpiringCb = handler;
  _syncNativeChannelHandler();
}

/// 绑定 iOS 端侧语音朗读状态回调（'speaking' | 'paused' | 'idle'）。
void setTtsStateHandler(void Function(String state)? handler) {
  _ttsStateCb = handler;
  _syncNativeChannelHandler();
}

/// 设置 iOS 前台屏幕常亮开关（在非支持平台或测试环境安全降级）。
Future<void> setKeepScreenAwakeNative(bool enabled) async {
  try {
    await _nativeChannel.invokeMethod<bool>('setKeepScreenAwake', {
      'enabled': enabled,
    });
  } on MissingPluginException {
    // 单元测试或非支持平台无原生通道实现，安全忽略
  } on PlatformException {
    // 原生通道调用异常时不阻断业务流程
  }
}

/// 调用 iOS 端侧 AVSpeechSynthesizer 朗读纯文本（未注册原生实现时返回 false）。
Future<bool> speakTextNative(String text, {double rate = 1.0}) async {
  if (text.trim().isEmpty) return false;
  try {
    return await _nativeChannel.invokeMethod<bool>('speakText', {
          'text': text,
          'rate': rate,
        }) ??
        false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

/// 停止 iOS 端侧语音朗读（非支持平台安全降级）。
Future<void> stopSpeakingNative() async {
  try {
    await _nativeChannel.invokeMethod<bool>('stopSpeaking');
  } on MissingPluginException {
    // 非支持平台或测试环境安全忽略
  } on PlatformException {
    // 停止异常时不阻断上层状态复位
  }
}

/// 切换 iOS 端侧语音朗读的暂停或继续状态（非支持平台安全降级）。
Future<void> pauseOrResumeSpeakingNative() async {
  try {
    await _nativeChannel.invokeMethod<bool>('pauseOrResumeSpeaking');
  } on MissingPluginException {
    // 非支持平台或测试环境安全忽略
  } on PlatformException {
    // 切换异常时依赖状态回调或上层兜底
  }
}

/// 读取并消费冷启动阶段缓存的 agy:// Deep Link（若无返回 null）。
Future<String?> consumeInitialDeepLink() async {
  try {
    return await _nativeChannel.invokeMethod<String>('getInitialDeepLink');
  } catch (_) {
    return null;
  }
}

Future<bool> openExternalUrlNative(String url) async {
  return await _nativeChannel.invokeMethod<bool>('openUrl', {'url': url}) ??
      false;
}

Future<bool> startNativeVoiceInput() async {
  return await _nativeChannel.invokeMethod<bool>('startVoiceInput') ?? false;
}

Future<void> stopNativeVoiceInput() async {
  try {
    await _nativeChannel.invokeMethod<bool>('stopVoiceInput');
  } catch (_) {
    // 非 iOS 或未处于语音识别态时原生通道可忽略停止异常
  }
}

ChatFileAttachment? _parseNativeFileMap(Map<dynamic, dynamic> raw) {
  final name = (raw['name'] as String?)?.trim() ?? '';
  final mime = (raw['mimeType'] as String?)?.trim() ?? 'application/octet-stream';
  final b64 = (raw['base64'] as String?) ?? '';
  final size = (raw['size'] as num?)?.toInt() ?? 0;
  if (name.isEmpty || b64.isEmpty) return null;

  final dotIdx = name.lastIndexOf('.');
  final ext = dotIdx >= 0 ? name.substring(dotIdx + 1).toLowerCase() : '';
  final lowerName = name.toLowerCase();
  final looksText = mime.startsWith('text/') ||
      mime.contains('json') ||
      mime.contains('xml') ||
      mime.contains('yaml') ||
      mime.contains('javascript') ||
      _textFileExts.contains(ext) ||
      _textFileExts.contains(lowerName);

  if (looksText && size <= 2 * 1024 * 1024) {
    try {
      final decoded = utf8.decode(base64Decode(b64));
      return ChatFileAttachment(
        name: name,
        mimeType: mime == 'application/octet-stream' ? 'text/plain' : mime,
        sizeBytes: size,
        textContent: decoded,
      );
    } catch (_) {
      // 非合法 UTF-8，回退二进制 blob
    }
  }
  return ChatFileAttachment(
    name: name,
    mimeType: mime,
    sizeBytes: size,
    base64Data: b64,
  );
}

/// 调起原生系统文件选择器（支持一次多选）并构造 ACP 标准文件附件。
Future<List<ChatFileAttachment>> pickChatFileAttachments({
  Future<dynamic> Function()? nativePicker,
}) async {
  final raw = nativePicker != null
      ? await nativePicker()
      : await _nativeChannel.invokeMethod<dynamic>('pickFile');
  if (raw == null) return const [];
  final out = <ChatFileAttachment>[];
  if (raw is List) {
    for (final item in raw) {
      if (item is Map) {
        final parsed = _parseNativeFileMap(item);
        if (parsed != null) out.add(parsed);
      }
    }
  } else if (raw is Map) {
    final parsed = _parseNativeFileMap(raw);
    if (parsed != null) out.add(parsed);
  }
  return out;
}

/// 保留单文件便捷方法兼容。
Future<ChatFileAttachment?> pickChatFileAttachment({
  Future<Map<dynamic, dynamic>?> Function()? nativePicker,
}) async {
  final list = await pickChatFileAttachments(nativePicker: nativePicker);
  return list.isEmpty ? null : list.first;
}

/// 估算待发图片+文件累计原始字节数，校验是否超过单条消息安全上限（防止触发桥接 16MB 帧限制断线）。
String? checkPendingAttachmentBudget({
  required List<ChatImageAttachment> existingImages,
  required List<ChatFileAttachment> existingFiles,
  List<ChatImageAttachment> addingImages = const [],
  List<ChatFileAttachment> addingFiles = const [],
}) {
  final nextFileCount = existingFiles.length + addingFiles.length;
  if (nextFileCount > maxPendingFileCount) {
    return '单条消息最多附加 $maxPendingFileCount 个文件（当前已有 ${existingFiles.length} 个）';
  }
  int totalBytes = 0;
  for (final img in [...existingImages, ...addingImages]) {
    totalBytes += (img.base64Data.length * 3) ~/ 4;
  }
  for (final f in [...existingFiles, ...addingFiles]) {
    if (f.sizeBytes > 0) {
      totalBytes += f.sizeBytes;
    } else if (f.textContent != null) {
      totalBytes += utf8.encode(f.textContent!).length;
    } else if (f.base64Data != null) {
      totalBytes += (f.base64Data!.length * 3) ~/ 4;
    }
  }
  if (totalBytes > maxPendingTotalBytes) {
    final mb = (totalBytes / (1024 * 1024)).toStringAsFixed(1);
    return '待发图片与文件总计约 ${mb}MB，超出单条消息 10MB 上限，请先发送或移除部分附件';
  }
  return null;
}

/// 从相册或相机选择图片并编码为 ACP 附件；用户取消返回 null。
Future<ChatImageAttachment?> pickChatImageAttachment({
  ImageSource source = ImageSource.gallery,
}) async {
  final picker = ImagePicker();
  final picked = await picker.pickImage(
    source: source,
    maxWidth: 1600,
    imageQuality: 85,
  );
  if (picked == null) return null;
  final bytes = await picked.readAsBytes();
  final lower = picked.name.toLowerCase();
  final mime = lower.endsWith('.png') ? 'image/png' : 'image/jpeg';
  return ChatImageAttachment(
    mimeType: mime,
    base64Data: base64Encode(bytes),
    name: picked.name,
  );
}

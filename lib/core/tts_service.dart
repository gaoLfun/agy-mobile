/// 端侧 Markdown 语音朗读清洗与播放状态控制器（零第三方依赖、可注入测试桩）。
library;

import 'package:flutter/foundation.dart';

import 'native_bridge.dart';

/// 端侧 TTS 播放状态。
enum TtsPlaybackState { idle, speaking, paused }

/// 原生端侧语音朗读函数签名。
typedef TtsSpeakFn = Future<bool> Function(String text, {double rate});

/// 原生端侧停止朗读函数签名。
typedef TtsStopFn = Future<void> Function();

/// 原生端侧暂停/继续朗读函数签名。
typedef TtsPauseFn = Future<void> Function();

final RegExp _fencedBlockRe = RegExp(r'```[\s\S]*?```|~~~[\s\S]*?~~~');
final RegExp _unclosedFenceRe = RegExp(r'(```|~~~)[\s\S]*$');
final RegExp _markdownImageRe = RegExp(r'!\[([^\]]*)\]\([^)\s]+(?:\s+"[^"]*")?\)');
final RegExp _markdownLinkRe = RegExp(r'\[([^\]]+)\]\([^)\s]+(?:\s+"[^"]*")?\)');
final RegExp _bareUrlRe = RegExp(r'https?://[^\s<>()]+');
final RegExp _headingPrefixRe = RegExp(r'^\s{0,3}#{1,6}\s*', multiLine: true);
final RegExp _blockquotePrefixRe = RegExp(r'^\s{0,3}>\s?', multiLine: true);
final RegExp _listBulletPrefixRe = RegExp(r'^\s*[-*+]\s+', multiLine: true);
final RegExp _hrLineRe = RegExp(r'^\s*([-*_])\1{2,}\s*$', multiLine: true);
final RegExp _tableDividerRe = RegExp(
  r'^\s*\|?(?:\s*:?-+:?\s*\|)+\s*:?-+:?\s*\|?\s*$',
  multiLine: true,
);
final RegExp _boldDoubleRe = RegExp(r'\*\*(.+?)\*\*|__(.+?)__', dotAll: true);
final RegExp _strikeRe = RegExp(r'~~(.+?)~~', dotAll: true);
final RegExp _italicSingleRe = RegExp(r'(?<!\*)\*([^*\n]+)\*(?!\*)');
final RegExp _multiSpaceRe = RegExp(r'[ \t]{2,}');
final RegExp _multiNewlineRe = RegExp(r'\n{2,}');

/// 将 Markdown 原文清洗为适合端侧语音朗读的纯文本（自动跳过代码块与链接 URL）。
String prepareMarkdownForTts(String raw) {
  if (raw.trim().isEmpty) return '';

  var text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

  // 1. 跳过围栏代码块（含未闭合流式尾块），保留简明口播提示
  text = text.replaceAll(_fencedBlockRe, '\n此处省略一段代码。\n');
  text = text.replaceAll(_unclosedFenceRe, '\n此处省略一段代码。\n');

  // 2. 图片与超链接：保留可读文案，去掉目标 URL；裸链接统一念作「链接」
  text = text.replaceAllMapped(_markdownImageRe, (m) {
    final alt = (m.group(1) ?? '').trim();
    return alt.isEmpty ? '' : alt;
  });
  text = text.replaceAllMapped(_markdownLinkRe, (m) => m.group(1) ?? '');
  text = text.replaceAll(_bareUrlRe, '链接');

  // 3. 剥离行内反引号与 Markdown 结构标记（标题、引用、列表符号、分割线、表格竖线与强调符）
  text = text.replaceAll('`', '');
  text = text.replaceAll(_hrLineRe, '');
  text = text.replaceAll(_tableDividerRe, '');
  text = text.replaceAll(_headingPrefixRe, '');
  text = text.replaceAll(_blockquotePrefixRe, '');
  text = text.replaceAll(_listBulletPrefixRe, '');
  text = text.replaceAll('|', ' ');

  text = text.replaceAllMapped(
    _boldDoubleRe,
    (m) => m.group(1) ?? m.group(2) ?? '',
  );
  text = text.replaceAllMapped(_strikeRe, (m) => m.group(1) ?? '');
  text = text.replaceAllMapped(_italicSingleRe, (m) => m.group(1) ?? '');
  text = text.replaceAll('**', '').replaceAll('~~', '');

  // 4. 按行整理空白与多余空行
  final cleanedLines = text
      .split('\n')
      .map((line) => line.replaceAll(_multiSpaceRe, ' ').trim())
      .where((line) => line.isNotEmpty)
      .toList();

  return cleanedLines.join('\n').replaceAll(_multiNewlineRe, '\n').trim();
}

/// 端侧语音朗读状态控制器：管理朗读态、倍速循环及与原生通道同步。
class TtsController extends ChangeNotifier {
  /// 支持循环切换的倍速档位。
  static const List<double> supportedRates = [1.0, 1.25, 1.5];

  final TtsSpeakFn _speakFn;
  final TtsStopFn _stopFn;
  final TtsPauseFn _pauseFn;
  final VoidCallback? _cleanupNativeHandler;
  final ValueChanged<double>? onRateChanged;

  TtsPlaybackState _state = TtsPlaybackState.idle;
  double _rate;
  String? _activeMessageId;
  String? _lastSpokenText;
  int _speakSeq = 0;
  bool _disposed = false;

  TtsController({
    double initialRate = 1.0,
    TtsSpeakFn? speakFn,
    TtsStopFn? stopFn,
    TtsPauseFn? pauseFn,
    bool bindNativeHandler = true,
    this.onRateChanged,
  })  : _rate = _normalizeRate(initialRate),
        _speakFn = speakFn ?? speakTextNative,
        _stopFn = stopFn ?? stopSpeakingNative,
        _pauseFn = pauseFn ?? pauseOrResumeSpeakingNative,
        _cleanupNativeHandler =
            bindNativeHandler ? (() => setTtsStateHandler(null)) : null {
    if (bindNativeHandler) {
      setTtsStateHandler(handleNativeState);
    }
  }

  TtsPlaybackState get state => _state;
  double get rate => _rate;
  String? get activeMessageId => _activeMessageId;
  bool get isPlaying => _state == TtsPlaybackState.speaking;
  bool get isPaused => _state == TtsPlaybackState.paused;
  bool get isActive => _state != TtsPlaybackState.idle;

  static double _normalizeRate(double value) {
    for (final candidate in supportedRates) {
      if ((value - candidate).abs() < 0.05) return candidate;
    }
    if (value >= 1.38) return 1.5;
    if (value >= 1.12) return 1.25;
    return 1.0;
  }

  /// 同步原生侧 `onTtsStateChanged` 事件回调。
  void handleNativeState(String rawState) {
    if (_disposed) return;
    switch (rawState) {
      case 'speaking':
        if (_activeMessageId == null) return;
        if (_state != TtsPlaybackState.speaking) {
          _state = TtsPlaybackState.speaking;
          notifyListeners();
        }
      case 'paused':
        if (_activeMessageId == null) return;
        if (_state != TtsPlaybackState.paused) {
          _state = TtsPlaybackState.paused;
          notifyListeners();
        }
      case 'idle':
        if (_state != TtsPlaybackState.idle || _activeMessageId != null) {
          _state = TtsPlaybackState.idle;
          _activeMessageId = null;
          _lastSpokenText = null;
          notifyListeners();
        }
    }
  }

  /// 清洗并朗读指定消息的 Markdown 正文；若清洗后无有效朗读内容则返回 false。
  Future<bool> speakMarkdown(String messageId, String rawMarkdown) async {
    final cleaned = prepareMarkdownForTts(rawMarkdown);
    if (cleaned.isEmpty) {
      await stop();
      return false;
    }
    final seq = ++_speakSeq;
    _activeMessageId = messageId;
    _lastSpokenText = cleaned;
    _state = TtsPlaybackState.speaking;
    _safeNotify();

    final ok = await _speakFn(cleaned, rate: _rate);
    if (_disposed || _speakSeq != seq) return ok;
    if (!ok) {
      _state = TtsPlaybackState.idle;
      _activeMessageId = null;
      _lastSpokenText = null;
      _safeNotify();
    }
    return ok;
  }

  /// 在「正在朗读」与「已暂停」之间切换。
  Future<void> togglePause() async {
    if (_state == TtsPlaybackState.idle) return;
    _state = _state == TtsPlaybackState.speaking
        ? TtsPlaybackState.paused
        : TtsPlaybackState.speaking;
    _safeNotify();
    await _pauseFn();
  }

  /// 按 `1.0x -> 1.25x -> 1.5x -> 1.0x` 循环切换倍速；若正在朗读则以新倍速立即续播。
  Future<void> cycleRate() async {
    final idx = supportedRates.indexOf(_rate);
    final nextIdx = idx < 0 ? 0 : (idx + 1) % supportedRates.length;
    _rate = supportedRates[nextIdx];
    onRateChanged?.call(_rate);
    _safeNotify();

    if (_state == TtsPlaybackState.speaking &&
        _activeMessageId != null &&
        _lastSpokenText != null &&
        _lastSpokenText!.isNotEmpty) {
      final seq = ++_speakSeq;
      final ok = await _speakFn(_lastSpokenText!, rate: _rate);
      if (_disposed || _speakSeq != seq) return;
      if (!ok) {
        _state = TtsPlaybackState.idle;
        _activeMessageId = null;
        _lastSpokenText = null;
        _safeNotify();
      }
    }
  }

  /// 停止当前朗读并复位为空闲态。
  Future<void> stop() async {
    _speakSeq++;
    final changed =
        _state != TtsPlaybackState.idle || _activeMessageId != null;
    _state = TtsPlaybackState.idle;
    _activeMessageId = null;
    _lastSpokenText = null;
    if (changed) {
      _safeNotify();
    }
    await _stopFn();
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cleanupNativeHandler?.call();
    super.dispose();
  }
}

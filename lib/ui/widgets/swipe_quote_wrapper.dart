/// 气泡单手左滑快捷手势包装与用户气泡快捷菜单：仅响应右向左滑动（dx < 0），支持阻尼位移、阈值轻震动与弹簧回弹。
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';

/// 长按用户气泡弹出原生快捷操作弹窗：「编辑并重发」、「复制原文」与可选「存为常用语」。
void showUserMessageActionsSheet({
  required BuildContext context,
  required ChatMessage message,
  required bool hapticEnabled,
  required void Function(
    String text,
    List<ChatImageAttachment> images,
    List<ChatFileAttachment> files,
  ) onEditAndResend,
  VoidCallback? onSaveAsQuickPrompt,
}) {
  final hasText = message.text.trim().isNotEmpty;
  final hasImages = message.images.isNotEmpty;
  final hasFiles = message.files.isNotEmpty;
  if (!hasText && !hasImages && !hasFiles) return;
  if (hapticEnabled) HapticFeedback.mediumImpact();
  final attachParts = <String>[
    if (hasImages) '${message.images.length} 张原图',
    if (hasFiles) '${message.files.length} 个文件',
  ];
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: Text(hasText ? '编辑并重发' : '重新附加附件编辑'),
            subtitle: attachParts.isNotEmpty
                ? Text('将一并带回 ${attachParts.join('、')}附件')
                : null,
            onTap: () {
              if (hapticEnabled) HapticFeedback.selectionClick();
              Navigator.of(ctx).pop();
              onEditAndResend(
                message.text,
                List<ChatImageAttachment>.from(message.images),
                List<ChatFileAttachment>.from(message.files),
              );
            },
          ),
          if (hasText)
            ListTile(
              leading: const Icon(Icons.copy_rounded),
              title: const Text('复制原文'),
              onTap: () {
                if (hapticEnabled) HapticFeedback.selectionClick();
                Clipboard.setData(ClipboardData(text: message.text));
                Navigator.of(ctx).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('已复制原文'),
                    duration: Duration(seconds: 1),
                  ),
                );
              },
            ),
          if (hasText && onSaveAsQuickPrompt != null)
            ListTile(
              leading: const Icon(Icons.bolt_rounded),
              title: const Text('存为常用语'),
              onTap: () {
                if (hapticEnabled) HapticFeedback.selectionClick();
                Navigator.of(ctx).pop();
                onSaveAsQuickPrompt();
              },
            ),
        ],
      ),
    ),
  );
}

/// 仅接受右向左（dx < 0）且水平位移明显占优（|dx| > |dy| * 1.4）的水平手势识别器，
/// 确保垂直斜划立即让位给列表上下滚动，右滑让位给返回与抽屉手势。
class _LeftOnlyHorizontalDragGestureRecognizer
    extends HorizontalDragGestureRecognizer {
  _LeftOnlyHorizontalDragGestureRecognizer({super.debugOwner})
      : super(supportedDevices: null);

  int? _primaryPointer;
  Offset _cumulativeDelta = Offset.zero;
  bool _isAccepted = false;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    if (_primaryPointer == null) {
      _primaryPointer = event.pointer;
      _cumulativeDelta = Offset.zero;
      _isAccepted = false;
    }
  }

  @override
  void addAllowedPointerPanZoom(PointerPanZoomStartEvent event) {
    super.addAllowedPointerPanZoom(event);
    if (_primaryPointer == null) {
      _primaryPointer = event.pointer;
      _cumulativeDelta = Offset.zero;
      _isAccepted = false;
    }
  }

  @override
  void handleEvent(PointerEvent event) {
    if (!_isAccepted &&
        event.pointer == _primaryPointer &&
        (event is PointerMoveEvent || event is PointerPanZoomUpdateEvent)) {
      final delta = event is PointerMoveEvent
          ? event.delta
          : (event as PointerPanZoomUpdateEvent).panDelta;
      _cumulativeDelta += delta;
      final slop = computeHitSlop(event.kind, gestureSettings);
      final absDx = _cumulativeDelta.dx.abs();
      final absDy = _cumulativeDelta.dy.abs();
      // 右滑或垂直斜划（未满足 |dx| > |dy| * 1.4）超过触控容差立即 reject，让给上下滚动或返回手势。
      if (_cumulativeDelta.dx > slop ||
          (absDy > slop && absDx <= absDy * 1.4)) {
        resolve(GestureDisposition.rejected);
        return;
      }
    }
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    final slop = computeHitSlop(pointerDeviceKind, gestureSettings);
    final absDx = _cumulativeDelta.dx.abs();
    final absDy = _cumulativeDelta.dy.abs();
    return globalDistanceMoved < -slop && absDx > absDy * 1.4;
  }

  @override
  void acceptGesture(int pointer) {
    _isAccepted = true;
    super.acceptGesture(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _primaryPointer = null;
    _cumulativeDelta = Offset.zero;
    _isAccepted = false;
    super.didStopTrackingLastPointer(pointer);
  }
}

/// 包裹聊天消息气泡实现单手左滑快捷触发（如引用回复 / 编辑重发）。
class SwipeToQuoteWrapper extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTrigger;
  final IconData icon;
  final String hintLabel;
  final bool hapticEnabled;

  /// 触发快捷动作所需的最小左滑像素距离。
  static const double triggerThreshold = 68.0;

  /// 阻尼后的最大视觉左移距离。
  static const double maxVisualOffset = 80.0;

  const SwipeToQuoteWrapper({
    super.key,
    required this.child,
    required this.onTrigger,
    this.icon = Icons.format_quote_rounded,
    this.hintLabel = '引用',
    this.hapticEnabled = true,
  });

  @override
  State<SwipeToQuoteWrapper> createState() => _SwipeToQuoteWrapperState();
}

class _SwipeToQuoteWrapperState extends State<SwipeToQuoteWrapper>
    with SingleTickerProviderStateMixin {
  late final AnimationController _reboundCtrl;
  Animation<double>? _reboundAnim;

  double _rawLeftDistance = 0.0;
  double _visualOffset = 0.0;
  bool _crossedThreshold = false;

  @override
  void initState() {
    super.initState();
    _reboundCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    )..addListener(() {
        final anim = _reboundAnim;
        if (anim != null && mounted) {
          setState(() => _visualOffset = anim.value);
        }
      });
  }

  @override
  void dispose() {
    _reboundCtrl.dispose();
    super.dispose();
  }

  /// 将原始左滑距离映射为带橡皮筋阻尼的负向位移，严格限制在 [-maxVisualOffset, 0]。
  double _applyDamping(double rawLeft) {
    if (rawLeft <= 0) return 0.0;
    const threshold = SwipeToQuoteWrapper.triggerThreshold;
    const maxOffset = SwipeToQuoteWrapper.maxVisualOffset;
    if (rawLeft <= threshold) {
      return -rawLeft;
    }
    final extra = rawLeft - threshold;
    final dampedExtra = (maxOffset - threshold) * (extra / (extra + 24.0));
    return -(threshold + dampedExtra).clamp(0.0, maxOffset);
  }

  void _handleDragStart(DragStartDetails details) {
    if (_reboundCtrl.isAnimating) {
      _reboundCtrl.stop();
    }
    _rawLeftDistance = 0.0;
    _crossedThreshold = false;
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    // 仅累计水平方向位移，反向右拉回退至 0 为止，绝不向右越过原点。
    final nextRaw = (_rawLeftDistance - details.delta.dx).clamp(0.0, 240.0);
    final nextVisual = _applyDamping(nextRaw);
    final nowCrossed = nextRaw > SwipeToQuoteWrapper.triggerThreshold;
    if (nowCrossed && !_crossedThreshold && widget.hapticEnabled) {
      HapticFeedback.selectionClick();
    }
    setState(() {
      _rawLeftDistance = nextRaw;
      _visualOffset = nextVisual;
      _crossedThreshold = nowCrossed;
    });
  }

  void _handleDragEnd(DragEndDetails details) {
    final shouldTrigger = _crossedThreshold;
    _springBack();
    if (shouldTrigger) {
      widget.onTrigger?.call();
    }
  }

  void _handleDragCancel() {
    _springBack();
  }

  void _springBack() {
    final start = _visualOffset;
    _rawLeftDistance = 0.0;
    _crossedThreshold = false;
    if (start == 0.0) return;
    _reboundAnim = Tween<double>(begin: start, end: 0.0).animate(
      CurvedAnimation(parent: _reboundCtrl, curve: Curves.easeOutBack),
    );
    _reboundCtrl.forward(from: 0.0);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onTrigger == null) {
      return widget.child;
    }
    final isActive = _visualOffset < -0.5 || _reboundCtrl.isAnimating;
    final progress =
        (-_visualOffset / SwipeToQuoteWrapper.triggerThreshold).clamp(0.0, 1.0);
    final theme = Theme.of(context);
    final badgeBg = _crossedThreshold
        ? theme.colorScheme.primary
        : theme.colorScheme.surfaceContainerHighest;
    final badgeFg = _crossedThreshold
        ? theme.colorScheme.onPrimary
        : theme.colorScheme.onSurfaceVariant;

    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: <Type, GestureRecognizerFactory>{
        _LeftOnlyHorizontalDragGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<
                _LeftOnlyHorizontalDragGestureRecognizer>(
          () => _LeftOnlyHorizontalDragGestureRecognizer(debugOwner: this),
          (_LeftOnlyHorizontalDragGestureRecognizer instance) {
            instance
              ..dragStartBehavior = DragStartBehavior.start
              ..onStart = _handleDragStart
              ..onUpdate = _handleDragUpdate
              ..onEnd = _handleDragEnd
              ..onCancel = _handleDragCancel;
          },
        ),
      },
      child: Stack(
        alignment: Alignment.centerRight,
        children: [
          if (isActive)
            Positioned(
              right: 12,
              child: IgnorePointer(
                child: Opacity(
                  opacity: progress,
                  child: Transform.scale(
                    scale: _crossedThreshold ? 1.08 : (0.75 + 0.25 * progress),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: badgeBg,
                            shape: BoxShape.circle,
                            boxShadow: _crossedThreshold
                                ? [
                                    BoxShadow(
                                      color: theme.colorScheme.primary
                                          .withValues(alpha: 0.28),
                                      blurRadius: 8,
                                      offset: const Offset(0, 2),
                                    ),
                                  ]
                                : null,
                          ),
                          child: Icon(widget.icon, size: 18, color: badgeFg),
                        ),
                        if (widget.hintLabel.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            widget.hintLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 10,
                              fontWeight: _crossedThreshold
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: _crossedThreshold
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          Transform.translate(
            offset: Offset(_visualOffset, 0),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}

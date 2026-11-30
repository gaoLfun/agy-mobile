/// 原生 ACP Elicitation 交互卡片（支持表单问答 `form` 与外部 URL 授权 `url` 双模式）。
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../../core/native_bridge.dart';

/// 原生 ACP Elicitation 交互卡片（单选/多选/布尔/自由输入及 URL 外部浏览器确认）。
class ElicitationBanner extends StatefulWidget {
  final ElicitationRequestItem request;
  final void Function(Map<String, dynamic> content) onSubmit;
  final VoidCallback onDecline;
  final VoidCallback? onCancel;
  final Future<bool> Function(String url)? onOpenUrl;
  final bool hapticEnabled;
  final String? sourceSessionTitle;
  final VoidCallback? onJumpToSession;

  const ElicitationBanner({
    super.key,
    required this.request,
    required this.onSubmit,
    required this.onDecline,
    this.onCancel,
    this.onOpenUrl,
    this.hapticEnabled = false,
    this.sourceSessionTitle,
    this.onJumpToSession,
  });

  @override
  State<ElicitationBanner> createState() => _ElicitationBannerState();
}

class _ElicitationBannerState extends State<ElicitationBanner> {
  final Map<String, String> _singleValues = {};
  final Map<String, Set<String>> _multiValues = {};
  final Map<String, bool> _boolValues = {};
  final Map<String, TextEditingController> _textCtrls = {};

  @override
  void initState() {
    super.initState();
    _initDefaults();
  }

  @override
  void didUpdateWidget(covariant ElicitationBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.request.rpcId != widget.request.rpcId) {
      _disposeControllers();
      _singleValues.clear();
      _multiValues.clear();
      _boolValues.clear();
      _initDefaults();
    }
  }

  void _initDefaults() {
    for (final f in widget.request.fields) {
      switch (f.type) {
        case ElicitationFieldType.singleChoice:
          if (f.defaultValue != null && f.defaultValue!.isNotEmpty) {
            _singleValues[f.key] = f.defaultValue!;
          } else if (f.options.isNotEmpty) {
            _singleValues[f.key] = f.options.first.value;
          }
          if (f.otherKey != null) {
            _textCtrls[f.otherKey!] = TextEditingController();
          }
          break;
        case ElicitationFieldType.multiChoice:
          _multiValues[f.key] = <String>{};
          if (f.otherKey != null) {
            _textCtrls[f.otherKey!] = TextEditingController();
          }
          break;
        case ElicitationFieldType.boolean:
          _boolValues[f.key] = f.defaultValue == 'true';
          break;
        case ElicitationFieldType.text:
          _textCtrls[f.key] = TextEditingController(text: f.defaultValue ?? '');
          break;
      }
    }
  }

  void _disposeControllers() {
    for (final c in _textCtrls.values) {
      c.dispose();
    }
    _textCtrls.clear();
  }

  @override
  void dispose() {
    _disposeControllers();
    super.dispose();
  }

  void _handleSubmit() {
    if (widget.hapticEnabled) {
      HapticFeedback.lightImpact();
    }
    final payload = <String, dynamic>{};
    for (final f in widget.request.fields) {
      switch (f.type) {
        case ElicitationFieldType.singleChoice:
          final v = _singleValues[f.key];
          if (v != null && v.isNotEmpty) {
            payload[f.key] = v;
          }
          if (f.otherKey != null) {
            final otherText = _textCtrls[f.otherKey!]?.text.trim() ?? '';
            if (otherText.isNotEmpty) {
              payload[f.otherKey!] = otherText;
            }
          }
          break;
        case ElicitationFieldType.multiChoice:
          final set = _multiValues[f.key] ?? const <String>{};
          payload[f.key] = set.toList(growable: false);
          if (f.otherKey != null) {
            final otherText = _textCtrls[f.otherKey!]?.text.trim() ?? '';
            if (otherText.isNotEmpty) {
              payload[f.otherKey!] = otherText;
            }
          }
          break;
        case ElicitationFieldType.boolean:
          payload[f.key] = _boolValues[f.key] ?? false;
          break;
        case ElicitationFieldType.text:
          final t = _textCtrls[f.key]?.text.trim() ?? '';
          if (t.isNotEmpty || f.required) {
            payload[f.key] = t;
          }
          break;
      }
    }
    widget.onSubmit(payload);
  }

  Widget _buildField(ThemeData theme, ElicitationField f) {
    final otherCtrl = f.otherKey != null ? _textCtrls[f.otherKey!] : null;
    final showOtherInput = otherCtrl != null &&
        (f.otherSentinel == null ||
            (f.type == ElicitationFieldType.singleChoice &&
                _singleValues[f.key] == f.otherSentinel) ||
            (f.type == ElicitationFieldType.multiChoice &&
                (_multiValues[f.key]?.contains(f.otherSentinel) ?? false)));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          f.required ? '${f.title} *' : f.title,
          style: theme.textTheme.labelMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        if (f.description.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              f.description,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        const SizedBox(height: 6),
        if (f.type == ElicitationFieldType.singleChoice)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: f.options.map((opt) {
              final selected = _singleValues[f.key] == opt.value;
              return ChoiceChip(
                label: Text(opt.label),
                selected: selected,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => setState(() => _singleValues[f.key] = opt.value),
              );
            }).toList(),
          )
        else if (f.type == ElicitationFieldType.multiChoice)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: f.options.map((opt) {
              final set = _multiValues.putIfAbsent(f.key, () => <String>{});
              final selected = set.contains(opt.value);
              return FilterChip(
                label: Text(opt.label),
                selected: selected,
                visualDensity: VisualDensity.compact,
                onSelected: (checked) {
                  setState(() {
                    if (checked) {
                      set.add(opt.value);
                    } else {
                      set.remove(opt.value);
                    }
                  });
                },
              );
            }).toList(),
          )
        else if (f.type == ElicitationFieldType.boolean)
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('是'),
                selected: _boolValues[f.key] == true,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => setState(() => _boolValues[f.key] = true),
              ),
              ChoiceChip(
                label: const Text('否'),
                selected: _boolValues[f.key] != true,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => setState(() => _boolValues[f.key] = false),
              ),
            ],
          )
        else
          TextField(
            controller: _textCtrls[f.key],
            decoration: const InputDecoration(
              hintText: '输入回答…',
              isDense: true,
            ),
          ),
        if (showOtherInput) ...[
          const SizedBox(height: 6),
          TextField(
            controller: otherCtrl,
            decoration: const InputDecoration(
              hintText: '补充说明（可选）…',
              isDense: true,
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _openTargetUrl(BuildContext context, String rawUrl) async {
    if (widget.hapticEnabled) {
      HapticFeedback.lightImpact();
    }
    final opener = widget.onOpenUrl ?? openExternalUrlNative;
    var opened = false;
    try {
      opened = await opener(rawUrl);
    } catch (e) {
      // 非 iOS 原生环境或系统未注册 URL 处理器时降级提示用户，不吞错也不崩溃
      debugPrint('打开外部 URL 失败: $e');
    }
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('无法拉起外部浏览器，请检查链接或稍后重试')),
      );
    }
  }

  Widget _buildUrlModeBody(BuildContext context, ThemeData theme) {
    final rawUrl = widget.request.url?.trim() ?? '';
    final parsed = Uri.tryParse(rawUrl);
    final isSafeHttp = parsed != null &&
        (parsed.scheme == 'https' || parsed.scheme == 'http') &&
        parsed.host.isNotEmpty;
    final hostLabel =
        (parsed != null && parsed.host.isNotEmpty) ? parsed.host : rawUrl;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: (isSafeHttp
                      ? theme.colorScheme.secondary
                      : theme.colorScheme.error)
                  .withValues(alpha: 0.35),
              width: 0.8,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(
                    isSafeHttp
                        ? Icons.verified_user_outlined
                        : Icons.gpp_maybe_outlined,
                    size: 15,
                    color: isSafeHttp
                        ? theme.colorScheme.primary
                        : theme.colorScheme.error,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '目标域名：$hostLabel',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                isSafeHttp
                    ? '即将跳转外部浏览器，请核对完整域名是否为可信服务地址后再完成确认。'
                    : '检测到非 http/https 外部链接，已禁止自动打开以保障安全。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: isSafeHttp
                      ? theme.colorScheme.onSurfaceVariant
                      : theme.colorScheme.error,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: isSafeHttp ? () => _openTargetUrl(context, rawUrl) : null,
              style: FilledButton.styleFrom(
                minimumSize: const Size(100, 36),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              icon: const Icon(Icons.open_in_new_rounded, size: 16),
              label: const Text('在 Safari 中打开'),
            ),
            FilledButton.tonal(
              onPressed: () {
                if (widget.hapticEnabled) {
                  HapticFeedback.lightImpact();
                }
                widget.onSubmit(const {});
              },
              style: FilledButton.styleFrom(
                minimumSize: const Size(80, 36),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              child: const Text('我已完成'),
            ),
            OutlinedButton(
              onPressed: () {
                if (widget.hapticEnabled) {
                  HapticFeedback.selectionClick();
                }
                (widget.onCancel ?? widget.onDecline)();
              },
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(64, 36),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              child: const Text('取消'),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isUrlMode = widget.request.isUrlMode;
    final titleText = widget.request.message.trim().isNotEmpty
        ? widget.request.message
        : (isUrlMode ? '请在外部浏览器中完成确认' : '请回答以下问题');
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark
            ? theme.colorScheme.secondaryContainer.withValues(alpha: 0.72)
            : theme.colorScheme.secondaryContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: theme.colorScheme.secondary.withValues(alpha: 0.45),
          width: 0.9,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.sourceSessionTitle != null &&
              widget.sourceSessionTitle!.trim().isNotEmpty) ...[
            Row(
              children: [
                Icon(
                  Icons.swap_horiz_rounded,
                  size: 15,
                  color: theme.colorScheme.onSecondaryContainer,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    '来自会话：${widget.sourceSessionTitle!.trim()}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSecondaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (widget.onJumpToSession != null)
                  TextButton(
                    onPressed: widget.onJumpToSession,
                    style: TextButton.styleFrom(
                      minimumSize: Size.zero,
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('跳转'),
                  ),
              ],
            ),
            const SizedBox(height: 6),
          ],
          Row(
            children: [
              Icon(
                isUrlMode ? Icons.open_in_browser_rounded : Icons.quiz_outlined,
                size: 18,
                color: theme.colorScheme.onSecondaryContainer,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  titleText,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.onSecondaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          if (isUrlMode)
            _buildUrlModeBody(context, theme)
          else ...[
            if (widget.request.fields.isNotEmpty) ...[
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 200),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var i = 0; i < widget.request.fields.length; i++) ...[
                        if (i > 0) const SizedBox(height: 10),
                        _buildField(theme, widget.request.fields[i]),
                      ],
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                FilledButton(
                  onPressed: _handleSubmit,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(84, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  child: const Text('提交回答'),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: () {
                    if (widget.hapticEnabled) {
                      HapticFeedback.selectionClick();
                    }
                    widget.onDecline();
                  },
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(68, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  child: const Text('跳过'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

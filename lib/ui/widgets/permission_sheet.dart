/// 嵌入式权限审批卡片组件（含结构化命令/Diff 预览、队列切换及高危命令红色告警护栏）。
library;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../../core/acp_parsers.dart';
import '../../core/command_risk.dart';
import '../theme.dart';
import 'code_block_builder.dart';
import 'diff_stat_badge.dart';
import 'diff_viewer_sheet.dart';

/// 嵌入式权限审批卡片（位于输入框正上方，支持结构化命令/Diff 预览及多条审批 `1/N` 切换）。
class PermissionBanner extends StatelessWidget {
  final PermissionRequestItem request;
  final void Function(String? optionId) onAnswer;
  final bool hapticEnabled;
  final String? sourceSessionTitle;
  final VoidCallback? onJumpToSession;

  /// 待审批总条数（大于 1 时显示 `1/N` 计数与左右切换控件）。
  final int? totalCount;

  /// 当前展示项在待审批队列中的索引（从 0 开始）。
  final int? currentIndex;

  /// 切换到上一条待审批项回调。
  final VoidCallback? onPrev;

  /// 切换到下一条待审批项回调。
  final VoidCallback? onNext;

  const PermissionBanner({
    super.key,
    required this.request,
    required this.onAnswer,
    this.hapticEnabled = false,
    this.sourceSessionTitle,
    this.onJumpToSession,
    this.totalCount,
    this.currentIndex,
    this.onPrev,
    this.onNext,
  });

  String _localizeOptionName(PermissionOptionItem opt) {
    switch (opt.kind) {
      case 'allow_once':
        return '允许一次';
      case 'allow_always':
        return '始终允许';
      case 'reject_once':
        return '拒绝';
      case 'reject_always':
        return '始终拒绝';
      default:
        return opt.name;
    }
  }

  _ParsedPermissionInput _parseRawInput() {
    final raw = request.detail.trim();
    if (raw.isEmpty) return const _ParsedPermissionInput.empty();

    Map<String, dynamic>? jsonMap;
    if (raw.startsWith('{')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          jsonMap = decoded;
        }
      } catch (_) {
        // 非合法 JSON 格式时回退按纯文本或命令串解析
        jsonMap = null;
      }
    }

    if (jsonMap != null) {
      final cmd = _firstNonEmpty(jsonMap, const [
        'CommandLine',
        'command',
        'cmd',
      ]);
      if (cmd != null) {
        final cwd = _firstNonEmpty(jsonMap, const ['Cwd', 'cwd']);
        return _ParsedPermissionInput.command(command: cmd, cwd: cwd);
      }

      final path = _firstNonEmpty(jsonMap, const [
        'Path',
        'path',
        'file_path',
        'TargetFile',
      ]);
      final oldText = _firstString(jsonMap, const [
        'Target',
        'old_string',
        'oldText',
        'TargetContent',
      ]);
      final newText = _firstString(jsonMap, const [
        'Replacement',
        'new_string',
        'newText',
        'ReplacementContent',
        'Content',
        'content',
        'CodeContent',
      ]);
      if (path != null && (oldText != null || newText != null)) {
        return _ParsedPermissionInput.fileDiff(
          diff: FileDiffItem(path: path, oldText: oldText, newText: newText),
        );
      }
      final chunks = jsonMap['ReplacementChunks'];
      if (path != null && chunks is List && chunks.isNotEmpty) {
        final oldBuf = <String>[];
        final newBuf = <String>[];
        for (final c in chunks) {
          if (c is Map) {
            final t = c['TargetContent'];
            final r = c['ReplacementContent'];
            if (t is String) oldBuf.add(t);
            if (r is String) newBuf.add(r);
          }
        }
        if (oldBuf.isNotEmpty || newBuf.isNotEmpty) {
          return _ParsedPermissionInput.fileDiff(
            diff: FileDiffItem(
              path: path,
              oldText: oldBuf.isEmpty ? null : oldBuf.join('\n'),
              newText: newBuf.isEmpty ? null : newBuf.join('\n'),
            ),
          );
        }
      }
      final pretty = const JsonEncoder.withIndent('  ').convert(jsonMap);
      return _ParsedPermissionInput.plain(text: pretty);
    }

    final lowerTitle = request.title.toLowerCase();
    if (lowerTitle.contains('命令') ||
        lowerTitle.contains('command') ||
        lowerTitle.contains('shell') ||
        lowerTitle.contains('bash')) {
      return _ParsedPermissionInput.command(command: raw);
    }
    return _ParsedPermissionInput.plain(text: raw);
  }

  static String? _firstNonEmpty(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = m[k];
      if (v is String && v.trim().isNotEmpty) return v.trim();
    }
    return null;
  }

  static String? _firstString(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = m[k];
      if (v is String) return v;
    }
    return null;
  }

  static bool _isRejectOption(PermissionOptionItem opt) =>
      opt.kind.startsWith('reject') || opt.optionId.startsWith('reject');

  String _criticalSummaryText(_ParsedPermissionInput parsed) {
    for (final s in [parsed.command, parsed.diff?.path, parsed.text]) {
      final t = s?.trim();
      if (t != null && t.isNotEmpty) return t;
    }
    return request.title;
  }

  /// 高危命令点击允许类选项时先弹二次确认弹窗，拒绝类与普通/中危仍一键直达。
  Future<void> _handleOptionTap(
    BuildContext context,
    PermissionOptionItem opt,
    CommandRiskAssessment risk,
    _ParsedPermissionInput parsed,
  ) async {
    if (hapticEnabled) HapticFeedback.lightImpact();
    if (!risk.isCritical || _isRejectOption(opt)) {
      onAnswer(opt.optionId);
      return;
    }
    final summary = _criticalSummaryText(parsed);
    final label = _localizeOptionName(opt);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return AlertDialog(
          title: Row(children: [
            Icon(Icons.warning_amber_rounded, size: 20, color: theme.colorScheme.error),
            const SizedBox(width: 8),
            const Expanded(child: Text('确认执行高危操作？')),
          ]),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320, maxHeight: 220),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      summary,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontFamily: AgyTheme.monoFont,
                        fontFamilyFallback: AgyTheme.fontFallback,
                      ),
                      maxLines: 5,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (risk.reason.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      risk.reason,
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error, fontWeight: FontWeight.w600),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Text('操作：$label', style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: FilledButton.styleFrom(backgroundColor: theme.colorScheme.error, foregroundColor: theme.colorScheme.onError),
              child: const Text('确认执行'),
            ),
          ],
        );
      },
    );
    if (confirmed == true) onAnswer(opt.optionId);
  }

  Widget _buildOptionButton(BuildContext context, PermissionOptionItem opt, CommandRiskAssessment risk, _ParsedPermissionInput parsed) {
    final label = _localizeOptionName(opt);
    void onPressed() => _handleOptionTap(context, opt, risk, parsed);
    final allowStyle = FilledButton.styleFrom(minimumSize: const Size(84, 38), padding: const EdgeInsets.symmetric(horizontal: 14));
    if (opt.kind == 'allow_once') return FilledButton(onPressed: onPressed, style: allowStyle, child: Text(label));
    if (opt.kind.startsWith('allow')) return FilledButton.tonal(onPressed: onPressed, style: allowStyle, child: Text(label));
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(minimumSize: const Size(76, 38), padding: const EdgeInsets.symmetric(horizontal: 14)),
      child: Text(label),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final parsed = _parseRawInput();
    final risk = assessPermissionRisk(request);
    final isCritical = risk.isCritical;
    final total = totalCount ?? 1;
    final idx = ((currentIndex ?? 0).clamp(0, total > 0 ? total - 1 : 0));
    final accentColor =
        isCritical ? theme.colorScheme.error : theme.colorScheme.tertiary;
    final headerFg = isCritical
        ? theme.colorScheme.onErrorContainer
        : theme.colorScheme.onTertiaryContainer;

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isCritical
            ? theme.colorScheme.errorContainer.withValues(alpha: isDark ? 0.82 : 0.9)
            : theme.colorScheme.tertiaryContainer.withValues(alpha: isDark ? 0.72 : 0.55),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isCritical ? accentColor : accentColor.withValues(alpha: 0.45),
          width: isCritical ? 1.5 : 0.9,
        ),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: accentColor.withValues(alpha: isCritical ? 0.14 : 0.08),
                  blurRadius: 10,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (sourceSessionTitle != null && sourceSessionTitle!.trim().isNotEmpty) ...[
            _SourceSessionHeader(
              sessionTitle: sourceSessionTitle!.trim(),
              hapticEnabled: hapticEnabled,
              onJumpToSession: onJumpToSession,
            ),
            const SizedBox(height: 8),
          ],
          Row(
            children: [
              Icon(
                isCritical
                    ? Icons.warning_amber_rounded
                    : (request.isUserQuestion ? Icons.quiz_outlined : Icons.verified_user_outlined),
                size: 18,
                color: isCritical ? theme.colorScheme.error : headerFg,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${request.isUserQuestion ? '请回答问题：' : '权限审批：'}${request.title}',
                  style: theme.textTheme.titleSmall?.copyWith(color: headerFg, fontWeight: FontWeight.w600),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (isCritical) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: theme.colorScheme.error, borderRadius: BorderRadius.circular(6)),
                  child: Text(
                    risk.label,
                    style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onError, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
              if (total > 1) ...[
                const SizedBox(width: 6),
                _QueuePager(
                  current: idx + 1,
                  total: total,
                  hapticEnabled: hapticEnabled,
                  onPrev: onPrev,
                  onNext: onNext,
                ),
              ],
            ],
          ),
          if (isCritical && risk.reason.isNotEmpty) ...[
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(color: theme.colorScheme.error.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
              child: Row(
                children: [
                  Icon(Icons.gpp_bad_outlined, size: 14, color: theme.colorScheme.error),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      risk.reason,
                      style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.error, fontWeight: FontWeight.w600),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (!parsed.isEmpty) ...[
            const SizedBox(height: 8),
            _PermissionPreviewCard(
              parsed: parsed,
              hapticEnabled: hapticEnabled,
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: request.options
                .map((opt) => _buildOptionButton(context, opt, risk, parsed))
                .toList(),
          ),
        ],
      ),
    );
  }
}

class _SourceSessionHeader extends StatelessWidget {
  final String sessionTitle;
  final bool hapticEnabled;
  final VoidCallback? onJumpToSession;

  const _SourceSessionHeader({
    required this.sessionTitle,
    required this.hapticEnabled,
    this.onJumpToSession,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: theme.colorScheme.tertiary.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(
            Icons.swap_horiz_rounded,
            size: 15,
            color: theme.colorScheme.onTertiaryContainer,
          ),
          const SizedBox(width: 5),
          Expanded(
            child: Text(
              '来自会话：$sessionTitle',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onTertiaryContainer,
                fontWeight: FontWeight.w600,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (onJumpToSession != null) ...[
            const SizedBox(width: 6),
            TextButton(
              onPressed: () {
                if (hapticEnabled) {
                  HapticFeedback.selectionClick();
                }
                onJumpToSession!();
              },
              style: TextButton.styleFrom(
                minimumSize: Size.zero,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
                foregroundColor: theme.colorScheme.primary,
              ),
              child: const Text(
                '跳转查看',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _QueuePager extends StatelessWidget {
  final int current;
  final int total;
  final bool hapticEnabled;
  final VoidCallback? onPrev;
  final VoidCallback? onNext;

  const _QueuePager({
    required this.current,
    required this.total,
    required this.hapticEnabled,
    this.onPrev,
    this.onNext,
  });

  Widget _pagerBtn(ThemeData theme, IconData icon, VoidCallback? onTap) => InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap == null
            ? null
            : () {
                if (hapticEnabled) HapticFeedback.selectionClick();
                onTap();
              },
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: Icon(
            icon,
            size: 16,
            color: onTap != null
                ? theme.colorScheme.onSurface
                : theme.colorScheme.onSurface.withValues(alpha: 0.35),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _pagerBtn(theme, Icons.chevron_left_rounded, onPrev),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              '$current/$total',
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w700,
                fontFamily: AgyTheme.monoFont,
                fontFamilyFallback: AgyTheme.fontFallback,
              ),
            ),
          ),
          _pagerBtn(theme, Icons.chevron_right_rounded, onNext),
        ],
      ),
    );
  }
}

enum _ParsedKind { empty, command, fileDiff, plain }

class _ParsedPermissionInput {
  final _ParsedKind kind;
  final String? command;
  final String? cwd;
  final FileDiffItem? diff;
  final String? text;

  const _ParsedPermissionInput.empty()
      : kind = _ParsedKind.empty,
        command = null,
        cwd = null,
        diff = null,
        text = null;

  const _ParsedPermissionInput.command({required this.command, this.cwd})
      : kind = _ParsedKind.command,
        diff = null,
        text = null;

  const _ParsedPermissionInput.fileDiff({required this.diff})
      : kind = _ParsedKind.fileDiff,
        command = null,
        cwd = null,
        text = null;

  const _ParsedPermissionInput.plain({required this.text})
      : kind = _ParsedKind.plain,
        command = null,
        cwd = null,
        diff = null;

  bool get isEmpty => kind == _ParsedKind.empty;
}

class _PermissionPreviewCard extends StatelessWidget {
  final _ParsedPermissionInput parsed;
  final bool hapticEnabled;

  const _PermissionPreviewCard({
    required this.parsed,
    required this.hapticEnabled,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    if (parsed.kind == _ParsedKind.command) {
      final cmd = parsed.command ?? '';
      return ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 112),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0D0F14) : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(8),
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (parsed.cwd != null && parsed.cwd!.isNotEmpty) ...[
                  Text(
                    parsed.cwd!,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontSize: 10.5,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                ],
                RichText(
                  text: buildHighlightedCodeSpan(
                    cmd,
                    language: 'bash',
                    theme: theme,
                    baseStyle: TextStyle(
                      fontFamily: AgyTheme.monoFont,
                      fontFamilyFallback: AgyTheme.fontFallback,
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (parsed.kind == _ParsedKind.fileDiff && parsed.diff != null) {
      final diff = parsed.diff!;
      final stat = computeDiffStat(diff.oldText, diff.newText);
      final baseName = diff.path.contains('/')
          ? diff.path.split('/').last
          : (diff.path.isEmpty ? '未命名文件' : diff.path);
      final previewLines = _buildMiniDiffPreviewLines(diff);

      return InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () {
          if (hapticEnabled) HapticFeedback.selectionClick();
          showDiffViewerSheet(
            context: context,
            diffs: [diff],
            title: '审批文件变更预览',
          );
        },
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface.withValues(alpha: 0.88),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.description_outlined,
                    size: 14,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      baseName,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontFamily: AgyTheme.monoFont,
                        fontFamilyFallback: AgyTheme.fontFallback,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  DiffStatBadge(
                    added: stat.added,
                    removed: stat.removed,
                    compact: true,
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.open_in_full_rounded,
                    size: 13,
                    color: theme.colorScheme.primary,
                  ),
                ],
              ),
              if (previewLines.isNotEmpty) ...[
                const SizedBox(height: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 84),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final item in previewLines)
                          Container(
                            color: item.isAdded
                                ? (isDark
                                    ? const Color(0xFF143523)
                                    : const Color(0xFFDCFCE7))
                                : (isDark
                                    ? const Color(0xFF3E1920)
                                    : const Color(0xFFFEE2E2)),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            child: Text(
                              '${item.isAdded ? '+ ' : '- '}${item.line}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: AgyTheme.monoFont,
                                fontFamilyFallback: AgyTheme.fontFallback,
                                fontSize: 11,
                                color: item.isAdded
                                    ? (isDark
                                        ? const Color(0xFF86EFAC)
                                        : const Color(0xFF166534))
                                    : (isDark
                                        ? const Color(0xFFFCA5A5)
                                        : const Color(0xFF991B1B)),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 96),
      child: SingleChildScrollView(
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface.withValues(alpha: 0.8),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            parsed.text ?? '',
            style: theme.textTheme.bodySmall?.copyWith(
              fontFamily: AgyTheme.monoFont,
              fontFamilyFallback: AgyTheme.fontFallback,
              fontSize: 12,
            ),
          ),
        ),
      ),
    );
  }

  List<_MiniDiffLine> _buildMiniDiffPreviewLines(FileDiffItem diff) {
    final out = <_MiniDiffLine>[];
    final oldLines = (diff.oldText ?? '').isEmpty
        ? const <String>[]
        : diff.oldText!.split('\n');
    final newLines = (diff.newText ?? '').isEmpty
        ? const <String>[]
        : diff.newText!.split('\n');
    for (final line in oldLines.take(3)) {
      out.add(_MiniDiffLine(isAdded: false, line: line));
    }
    for (final line in newLines.take(3)) {
      out.add(_MiniDiffLine(isAdded: true, line: line));
    }
    return out;
  }
}

class _MiniDiffLine {
  final bool isAdded;
  final String line;

  const _MiniDiffLine({required this.isAdded, required this.line});
}

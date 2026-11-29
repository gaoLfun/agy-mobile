import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/acp_models.dart';
import '../core/app_controller.dart';
import 'theme.dart';

/// 连接诊断日志与原始 ACP 协议流量监控页。
class DiagnosticLogsScreen extends StatefulWidget {
  final AppController controller;
  final bool initialShowRawTraffic;

  const DiagnosticLogsScreen({
    super.key,
    required this.controller,
    this.initialShowRawTraffic = false,
  });

  @override
  State<DiagnosticLogsScreen> createState() => _DiagnosticLogsScreenState();
}

class _DiagnosticLogsScreenState extends State<DiagnosticLogsScreen> {
  late bool _showRawTraffic;

  @override
  void initState() {
    super.initState();
    _showRawTraffic = widget.initialShowRawTraffic;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final List<DiagLogEntry> activeLogs =
            _showRawTraffic ? ctrl.rawTrafficLogs : ctrl.logs;

        return Scaffold(
          appBar: AppBar(
            title: const Text('诊断与流量监控'),
            actions: [
              IconButton(
                tooltip: _showRawTraffic ? '复制原始帧' : '复制全部日志',
                icon: const Icon(Icons.copy_all_rounded),
                onPressed: activeLogs.isEmpty
                    ? null
                    : () {
                        final all = activeLogs.map((e) => e.format()).join('\n');
                        Clipboard.setData(ClipboardData(text: all));
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              _showRawTraffic ? '已复制原始 ACP 帧' : '已复制全部诊断日志',
                            ),
                          ),
                        );
                      },
              ),
              IconButton(
                tooltip: _showRawTraffic ? '清空流量帧' : '清空日志',
                icon: const Icon(Icons.delete_outline_rounded),
                onPressed: activeLogs.isEmpty
                    ? null
                    : (_showRawTraffic
                        ? ctrl.clearRawTrafficLogs
                        : ctrl.clearLogs),
              ),
            ],
          ),
          body: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                  child: SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<bool>(
                      showSelectedIcon: false,
                      style: SegmentedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      segments: const [
                        ButtonSegment(value: false, label: Text('简明日志')),
                        ButtonSegment(value: true, label: Text('原始 ACP 帧')),
                      ],
                      selected: {_showRawTraffic},
                      onSelectionChanged: (s) =>
                          setState(() => _showRawTraffic = s.first),
                    ),
                  ),
                ),
                if (_showRawTraffic)
                  Container(
                    margin: const EdgeInsets.fromLTRB(12, 2, 12, 6),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.sensors_rounded,
                          size: 16,
                          color: ctrl.captureRawTraffic
                              ? const Color(0xFF16A34A)
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            ctrl.captureRawTraffic
                                ? '实时抓包已开启（记录最近 300 帧）'
                                : '实时抓包已关闭（按需开启省内存）',
                            style: theme.textTheme.labelMedium,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Switch(
                          value: ctrl.captureRawTraffic,
                          onChanged: ctrl.setCaptureRawTraffic,
                        ),
                      ],
                    ),
                  ),
                const Divider(height: 1),
                Expanded(
                  child: activeLogs.isEmpty
                      ? Center(
                          child: Text(
                            _showRawTraffic
                                ? (ctrl.captureRawTraffic
                                    ? '等待原始 ACP JSON-RPC 帧…'
                                    : '开启上方抓包开关后将记录收发原始帧')
                                : '暂无连接日志',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: activeLogs.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 6),
                          itemBuilder: (_, idx) {
                            final entry =
                                activeLogs[activeLogs.length - 1 - idx];
                            if (!_showRawTraffic) {
                              return SelectableText(
                                entry.format(),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  fontFamily: AgyTheme.monoFont,
                                  fontFamilyFallback: AgyTheme.fontFallback,
                                  fontSize: 12,
                                ),
                              );
                            }
                            return _RawFrameTile(entry: entry);
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _RawFrameTile extends StatelessWidget {
  final DiagLogEntry entry;

  const _RawFrameTile({required this.entry});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isOut = entry.level.toUpperCase() == 'OUT';
    final isDark = theme.brightness == Brightness.dark;
    final tagBg = isOut
        ? (isDark ? const Color(0xFF1E3A8A) : const Color(0xFFDBEAFE))
        : (isDark ? const Color(0xFF14532D) : const Color(0xFFDCFCE7));
    final tagFg = isOut
        ? (isDark ? const Color(0xFF93C5FD) : const Color(0xFF1D4ED8))
        : (isDark ? const Color(0xFF86EFAC) : const Color(0xFF15803D));
    final hh = entry.time.hour.toString().padLeft(2, '0');
    final mm = entry.time.minute.toString().padLeft(2, '0');
    final ss = entry.time.second.toString().padLeft(2, '0');

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: tagBg,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  isOut ? 'OUT ↑' : 'IN ↓',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: tagFg,
                    fontFamily: AgyTheme.monoFont,
                    fontFamilyFallback: AgyTheme.fontFallback,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '$hh:$mm:$ss',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontFamily: AgyTheme.monoFont,
                  fontFamilyFallback: AgyTheme.fontFallback,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SelectableText(
            entry.message,
            style: theme.textTheme.bodySmall?.copyWith(
              fontFamily: AgyTheme.monoFont,
              fontFamilyFallback: AgyTheme.fontFallback,
              fontSize: 11.5,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

/// 顶部迷你语音朗读控制条：仅在朗读或暂停态展示，支持倍速切换、暂停/继续与停止。
library;

import 'package:material_ui/material_ui.dart';

import '../../core/tts_service.dart';

/// 端侧语音朗读顶部迷你控制条（空闲态自动零占高隐藏）。
class TtsMiniBar extends StatelessWidget {
  final TtsController tts;

  const TtsMiniBar({super.key, required this.tts});

  String _formatRate(double rate) {
    if ((rate - 1.25).abs() < 0.01) return '1.25x';
    return '${rate.toStringAsFixed(1)}x';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: tts,
      builder: (context, _) {
        if (tts.state == TtsPlaybackState.idle) {
          return const SizedBox.shrink();
        }
        final theme = Theme.of(context);
        final cs = theme.colorScheme;
        final isPaused = tts.state == TtsPlaybackState.paused;

        return Material(
          color: cs.surfaceContainerHigh,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: cs.outlineVariant.withValues(alpha: 0.6),
                  width: 0.5,
                ),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  isPaused
                      ? Icons.pause_circle_outline_rounded
                      : Icons.graphic_eq_rounded,
                  size: 18,
                  color: cs.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isPaused ? '已暂停' : '正在朗读',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: cs.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                InkWell(
                  onTap: () => tts.cycleRate(),
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: cs.secondaryContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      _formatRate(tts.rate),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: cs.onSecondaryContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: isPaused ? '继续朗读' : '暂停朗读',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  padding: EdgeInsets.zero,
                  iconSize: 20,
                  icon: Icon(
                    isPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                  ),
                  onPressed: () => tts.togglePause(),
                ),
                IconButton(
                  tooltip: '停止朗读',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  padding: EdgeInsets.zero,
                  iconSize: 19,
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => tts.stop(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

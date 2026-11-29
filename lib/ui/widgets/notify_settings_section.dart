import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_controller.dart';

/// 设置页「完成与审批提醒」分区：本地横幅提醒 + 锁屏离线推送配置。
class NotifySettingsSection extends StatelessWidget {
  final AppController controller;

  const NotifySettingsSection({super.key, required this.controller});

  int _nearestThreshold(int seconds) {
    if (seconds <= 0) return 0;
    if (seconds >= 45) return 60;
    return 15;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final prefs = controller.preferences;
    final notifyCfg = controller.bridgeNotifyConfig;
    final segStyle = SegmentedButton.styleFrom(
      visualDensity: VisualDensity.compact,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 8),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('完成与审批提醒', style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('App 本地横幅提醒'),
          subtitle: const Text('任务完成或需权限审批时在本机弹出横幅提醒'),
          value: prefs.localNotificationsEnabled,
          onChanged: (v) {
            if (prefs.hapticEnabled) {
              HapticFeedback.selectionClick();
            }
            unawaited(
              controller.updatePreferences(
                prefs.copyWith(localNotificationsEnabled: v),
              ),
            );
          },
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: () {
              if (prefs.hapticEnabled) {
                HapticFeedback.lightImpact();
              }
              unawaited(controller.sendTestLocalNotification());
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('已发送测试本地提醒'),
                  duration: Duration(seconds: 2),
                ),
              );
            },
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              minimumSize: const Size(104, 34),
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            icon: const Icon(Icons.notifications_active_outlined, size: 16),
            label: const Text('测试提醒'),
          ),
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('锁屏离线推送'),
          subtitle: const Text('客户端退至后台或断开时由桥接端推送提醒'),
          value: notifyCfg.enabled,
          onChanged: (v) {
            if (prefs.hapticEnabled) {
              HapticFeedback.selectionClick();
            }
            unawaited(
              controller.updateBridgeNotifyConfig(
                notifyCfg.copyWith(enabled: v),
              ),
            );
          },
        ),
        const SizedBox(height: 4),
        Text(
          '触发阈值',
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 6),
        SegmentedButton<int>(
          showSelectedIcon: false,
          style: segStyle,
          segments: const [
            ButtonSegment(value: 0, label: Text('立即 (0s)')),
            ButtonSegment(value: 15, label: Text('15 秒')),
            ButtonSegment(value: 60, label: Text('60 秒')),
          ],
          selected: {_nearestThreshold(notifyCfg.minDurationSec)},
          onSelectionChanged: notifyCfg.enabled
              ? (s) {
                  if (prefs.hapticEnabled) {
                    HapticFeedback.selectionClick();
                  }
                  unawaited(
                    controller.updateBridgeNotifyConfig(
                      notifyCfg.copyWith(minDurationSec: s.first),
                    ),
                  );
                }
              : null,
        ),
        const SizedBox(height: 4),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('仅离线时推送'),
          subtitle: const Text('仅当手机端未保持前台连接时触发推送'),
          value: notifyCfg.onlyWhenDisconnected,
          onChanged: notifyCfg.enabled
              ? (v) {
                  if (prefs.hapticEnabled) {
                    HapticFeedback.selectionClick();
                  }
                  unawaited(
                    controller.updateBridgeNotifyConfig(
                      notifyCfg.copyWith(onlyWhenDisconnected: v),
                    ),
                  );
                }
              : null,
        ),
      ],
    );
  }
}

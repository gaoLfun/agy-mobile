import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/acp_models.dart';
import '../core/app_controller.dart';
import 'theme.dart';

class SettingsScreen extends StatefulWidget {
  final AppController controller;

  const SettingsScreen({super.key, required this.controller});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _hostCtrl;
  late final TextEditingController _tokenCtrl;
  late final TextEditingController _cwdCtrl;
  late String _scheme;
  bool _obscureToken = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final cfg = widget.controller.config;
    _nameCtrl = TextEditingController(text: cfg.name);
    _hostCtrl = TextEditingController(text: cfg.host);
    _tokenCtrl = TextEditingController(text: widget.controller.token);
    _cwdCtrl = TextEditingController(text: cfg.defaultCwd);
    _scheme = cfg.scheme == 'wss' ? 'wss' : 'ws';
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _hostCtrl.dispose();
    _tokenCtrl.dispose();
    _cwdCtrl.dispose();
    super.dispose();
  }

  double _nearestTextScale(double value) {
    if (value <= 0.95) return 0.9;
    if (value >= 1.08) return 1.15;
    return 1.0;
  }

  String _phaseLabel(ConnectionPhase phase) {
    switch (phase) {
      case ConnectionPhase.connected:
        return '已连接';
      case ConnectionPhase.connecting:
        return '正在连接';
      case ConnectionPhase.reconnecting:
        return '后台重连中';
      case ConnectionPhase.error:
        return '连接异常';
      case ConnectionPhase.disconnected:
        return '未连接';
    }
  }

  Future<void> _saveAndConnect() async {
    final host = _hostCtrl.text.trim();
    if (host.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先填写主机地址与端口')),
      );
      return;
    }
    setState(() => _saving = true);
    final next = ServerConfig(
      name: _nameCtrl.text.trim().isEmpty ? '我的主机' : _nameCtrl.text.trim(),
      scheme: _scheme,
      host: host,
      defaultCwd: _cwdCtrl.text.trim().isEmpty ? '/root' : _cwdCtrl.text.trim(),
    );
    await widget.controller.saveServerAndConnect(
      nextConfig: next,
      nextToken: _tokenCtrl.text.trim(),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (widget.controller.isConnected) {
      Navigator.of(context).pop();
    } else if (widget.controller.errorMessage != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(widget.controller.errorMessage!)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final prefs = ctrl.preferences;
        final tier = ctrl.tierName?.trim() ?? '';
        final segStyle = SegmentedButton.styleFrom(
          visualDensity: VisualDensity.compact,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 8),
        );

        return Scaffold(
          appBar: AppBar(title: const Text('设置与连接')),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text('服务器状态', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            _SettingsStatusDot(phase: ctrl.phase),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                ctrl.config.isConfigured
                                    ? '${ctrl.config.name} · ${_phaseLabel(ctrl.phase)}'
                                    : '未配置服务器',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        if (tier.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primaryContainer
                                  .withValues(alpha: 0.5),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.workspace_premium_rounded,
                                  size: 16,
                                  color: theme.colorScheme.onPrimaryContainer,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    '套餐档位：$tier（仅读取官方 ACP 协议公开信息）',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color:
                                          theme.colorScheme.onPrimaryContainer,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Text('外观与习惯', style: theme.textTheme.titleSmall),
                const SizedBox(height: 10),
                Text(
                  '主题模式',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  style: segStyle,
                  segments: const [
                    ButtonSegment(value: 'system', label: Text('跟随系统')),
                    ButtonSegment(value: 'light', label: Text('浅色')),
                    ButtonSegment(value: 'dark', label: Text('深色')),
                  ],
                  selected: {prefs.themeMode},
                  onSelectionChanged: (s) => unawaited(
                    ctrl.updatePreferences(prefs.copyWith(themeMode: s.first)),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '字体大小',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                SegmentedButton<double>(
                  showSelectedIcon: false,
                  style: segStyle,
                  segments: const [
                    ButtonSegment(value: 0.9, label: Text('小 0.9x')),
                    ButtonSegment(value: 1.0, label: Text('标准 1.0x')),
                    ButtonSegment(value: 1.15, label: Text('大 1.15x')),
                  ],
                  selected: {_nearestTextScale(prefs.textScale)},
                  onSelectionChanged: (s) => unawaited(
                    ctrl.updatePreferences(prefs.copyWith(textScale: s.first)),
                  ),
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('默认按项目分组'),
                  subtitle: const Text('在会话抽屉中按工作目录折叠展示历史会话'),
                  value: prefs.groupByProject,
                  onChanged: (v) => unawaited(
                    ctrl.updatePreferences(prefs.copyWith(groupByProject: v)),
                  ),
                ),
                const SizedBox(height: 12),
                const Divider(),
                const SizedBox(height: 12),
                Text('服务器配置', style: theme.textTheme.titleSmall),
                const SizedBox(height: 10),
                TextField(
                  controller: _nameCtrl,
                  decoration: const InputDecoration(
                    labelText: '显示名称',
                    hintText: '例如：主控服务器',
                  ),
                ),
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'ws', label: Text('ws（内网直连）')),
                    ButtonSegment(value: 'wss', label: Text('wss（TLS）')),
                  ],
                  selected: {_scheme},
                  onSelectionChanged: (s) => setState(() => _scheme = s.first),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _hostCtrl,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: '主机地址与端口',
                    hintText: '例如：100.64.0.1:8795',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _tokenCtrl,
                  obscureText: _obscureToken,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: 'Bearer Token（钥匙串）',
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscureToken
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: () =>
                          setState(() => _obscureToken = !_obscureToken),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _cwdCtrl,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: '默认工作目录',
                    hintText: '/root',
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _saving ? null : _saveAndConnect,
                  icon: _saving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.link_rounded),
                  label: Text(_saving ? '正在连接…' : '保存并连接'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                  ),
                ),
                const SizedBox(height: 20),
                const Divider(),
                const SizedBox(height: 6),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.terminal_rounded),
                  title: const Text('连接诊断日志'),
                  subtitle: const Text('查看最近 200 条连接与协议记录，一键复制排障'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            DiagnosticLogsScreen(controller: widget.controller),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SettingsStatusDot extends StatelessWidget {
  final ConnectionPhase phase;

  const _SettingsStatusDot({required this.phase});

  @override
  Widget build(BuildContext context) {
    final Color c;
    switch (phase) {
      case ConnectionPhase.connected:
        c = const Color(0xFF22C55E);
      case ConnectionPhase.connecting:
      case ConnectionPhase.reconnecting:
        c = const Color(0xFFF59E0B);
      case ConnectionPhase.error:
        c = const Color(0xFFEF4444);
      case ConnectionPhase.disconnected:
        c = const Color(0xFF9CA3AF);
    }
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(color: c, shape: BoxShape.circle),
    );
  }
}

class DiagnosticLogsScreen extends StatelessWidget {
  final AppController controller;

  const DiagnosticLogsScreen({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final logs = controller.logs;
        return Scaffold(
          appBar: AppBar(
            title: const Text('连接诊断日志'),
            actions: [
              IconButton(
                tooltip: '复制全部日志',
                icon: const Icon(Icons.copy_all_rounded),
                onPressed: logs.isEmpty
                    ? null
                    : () {
                        final all = logs.map((e) => e.format()).join('\n');
                        Clipboard.setData(ClipboardData(text: all));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('已复制全部诊断日志')),
                        );
                      },
              ),
              IconButton(
                tooltip: '清空日志',
                icon: const Icon(Icons.delete_outline_rounded),
                onPressed: logs.isEmpty ? null : controller.clearLogs,
              ),
            ],
          ),
          body: SafeArea(
            child: logs.isEmpty
                ? Center(
                    child: Text(
                      '暂无连接日志',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: logs.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 4),
                    itemBuilder: (_, idx) {
                      final entry = logs[logs.length - 1 - idx];
                      return SelectableText(
                        entry.format(),
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontFamily: AgyTheme.monoFont,
                          fontFamilyFallback: AgyTheme.fontFallback,
                          fontSize: 12,
                        ),
                      );
                    },
                  ),
          ),
        );
      },
    );
  }
}

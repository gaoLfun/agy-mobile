import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../../core/app_controller.dart';

/// 设置页内嵌的多服务器档案列表卡片（支持一键切换、编辑与删除）。
class ServerProfilesCard extends StatelessWidget {
  final AppController controller;

  const ServerProfilesCard({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final profiles = controller.serverProfiles;
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        children: [
          for (var i = 0; i < profiles.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            Builder(
              builder: (context) {
                final p = profiles[i];
                final isActive = p.id == controller.activeServerId;
                return ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
                  leading: Icon(
                    isActive
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 20,
                    color: isActive
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                  title: Text(
                    p.config.name,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: isActive ? FontWeight.w600 : FontWeight.normal,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${p.config.scheme}://${p.config.normalizedHost}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: '编辑档案',
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        onPressed: () => showServerProfileEditorSheet(
                          context: context,
                          controller: controller,
                          existing: p,
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: '删除档案',
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.delete_outline_rounded, size: 18),
                        onPressed: () => _confirmDeleteProfile(
                          context,
                          controller,
                          p,
                        ),
                      ),
                    ],
                  ),
                  onTap: isActive
                      ? null
                      : () => unawaited(controller.switchServer(p.id)),
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}

/// 删除服务器档案前二次确认，防止误触一键清空本地缓存与钥匙串凭据。
Future<void> _confirmDeleteProfile(
  BuildContext context,
  AppController controller,
  ServerProfile profile,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('删除服务器档案'),
      content: Text(
        '确定删除「${profile.config.name}」（${profile.config.normalizedHost}）？\n'
        '该服务器对应的钥匙串 Token 及本地历史缓存、收藏与草稿将被一并清除。',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(ctx).colorScheme.error,
            foregroundColor: Theme.of(ctx).colorScheme.onError,
          ),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('删除'),
        ),
      ],
    ),
  );
  if (confirmed == true) {
    await controller.deleteServerProfile(profile.id);
  }
}

/// 抽屉顶部主机卡片点击弹出的多服务器快速切换弹窗。
void showServerProfilesSheet({
  required BuildContext context,
  required AppController controller,
  required VoidCallback onOpenSettings,
}) {
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    builder: (ctx) => ListenableBuilder(
      listenable: controller,
      builder: (ctx, _) {
        final theme = Theme.of(ctx);
        final profiles = controller.serverProfiles;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.dns_outlined,
                      size: 18,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '切换主机档案 (${profiles.length})',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        onOpenSettings();
                      },
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('新增/管理'),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              if (profiles.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    '暂无已保存的主机档案，请点击右上角「新增/管理」配置。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    itemCount: profiles.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final profile = profiles[i];
                      final isActive = profile.id == controller.activeServerId;
                      return ListTile(
                        leading: Icon(
                          isActive
                              ? Icons.radio_button_checked_rounded
                              : Icons.radio_button_unchecked_rounded,
                          color: isActive
                              ? theme.colorScheme.primary
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                        title: Text(
                          profile.config.name,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight:
                                isActive ? FontWeight.w600 : FontWeight.normal,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${profile.config.scheme}://${profile.config.normalizedHost}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: isActive
                            ? Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.primaryContainer,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '当前',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: theme.colorScheme.onPrimaryContainer,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              )
                            : null,
                        onTap: () {
                          Navigator.of(ctx).pop();
                          unawaited(controller.switchServer(profile.id));
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );
}

/// 在设置页中新增或编辑单个服务器档案的底部弹窗。
Future<void> showServerProfileEditorSheet({
  required BuildContext context,
  required AppController controller,
  ServerProfile? existing,
}) async {
  final initialToken = existing == null
      ? ''
      : await controller.store.loadTokenForServer(existing.id);
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => _ServerProfileEditorBody(
      controller: controller,
      existing: existing,
      initialToken: initialToken,
    ),
  );
}

class _ServerProfileEditorBody extends StatefulWidget {
  final AppController controller;
  final ServerProfile? existing;
  final String initialToken;

  const _ServerProfileEditorBody({
    required this.controller,
    required this.existing,
    required this.initialToken,
  });

  @override
  State<_ServerProfileEditorBody> createState() =>
      _ServerProfileEditorBodyState();
}

class _ServerProfileEditorBodyState extends State<_ServerProfileEditorBody> {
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
    final cfg = widget.existing?.config ?? const ServerConfig();
    _nameCtrl = TextEditingController(
      text: widget.existing == null ? '' : cfg.name,
    );
    _hostCtrl = TextEditingController(text: cfg.host);
    _tokenCtrl = TextEditingController(text: widget.initialToken);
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

  Future<void> _importFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final bundle = parseServerImportLink(data?.text ?? '');
    if (bundle == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('剪贴板未识别到 agy://connect?... 或 JSON 配置串'),
        ),
      );
      return;
    }
    setState(() {
      _nameCtrl.text = bundle.config.name;
      _scheme = bundle.config.scheme;
      _hostCtrl.text = bundle.config.host;
      _tokenCtrl.text = bundle.token;
      _cwdCtrl.text = bundle.config.defaultCwd;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已填入「${bundle.config.name}」，点击保存即可连接')),
    );
  }

  Future<void> _submit() async {
    final host = _hostCtrl.text.trim();
    if (host.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请填写主机地址与端口')),
      );
      return;
    }
    setState(() => _saving = true);
    final id = widget.existing?.id ??
        'srv_${DateTime.now().millisecondsSinceEpoch}';
    final nextCfg = ServerConfig(
      name: _nameCtrl.text.trim().isEmpty ? '新主机' : _nameCtrl.text.trim(),
      scheme: _scheme,
      host: host,
      defaultCwd: _cwdCtrl.text.trim().isEmpty ? '/root' : _cwdCtrl.text.trim(),
    );
    await widget.controller.upsertServerProfile(
      ServerProfile(id: id, config: nextCfg),
      token: _tokenCtrl.text.trim(),
      activate: true,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (widget.controller.isConnected) {
      Navigator.of(context).pop();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.controller.errorMessage ?? '已保存配置，但连接失败，请核对地址与 Token',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.existing == null ? '新增服务器档案' : '编辑服务器档案',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: _saving ? null : _importFromClipboard,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  icon: const Icon(Icons.assignment_returned_outlined, size: 16),
                  label: const Text('剪贴板导入'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: '显示名称',
                hintText: '例如：办公节点 / 备用机',
              ),
            ),
            const SizedBox(height: 10),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'ws', label: Text('ws（内网直连）')),
                ButtonSegment(value: 'wss', label: Text('wss（TLS）')),
              ],
              selected: {_scheme},
              onSelectionChanged: (s) => setState(() => _scheme = s.first),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _hostCtrl,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: '主机地址与端口',
                hintText: '例如：100.64.0.1:8795',
              ),
            ),
            const SizedBox(height: 10),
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
            const SizedBox(height: 10),
            TextField(
              controller: _cwdCtrl,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: '默认工作目录',
                hintText: '/root',
              ),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: _saving ? null : _submit,
              icon: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check_rounded),
              label: Text(_saving ? '正在保存连接…' : '保存并切换连接'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(44),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 响应系统唤起 Deep Link（agy://connect?...）：弹出确认框，经用户确认后再写入档案并连接。
Future<void> showDeepLinkImportDialog({
  required BuildContext context,
  required AppController controller,
  required String rawUrl,
}) async {
  final bundle = parseServerImportLink(rawUrl);
  if (bundle == null || !context.mounted) return;
  final cfg = bundle.config;
  final hasToken = bundle.token.trim().isNotEmpty;
  final choice = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('导入服务器连接配置'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('名称：${cfg.name}'),
          const SizedBox(height: 4),
          Text('地址：${cfg.scheme}://${cfg.normalizedHost}'),
          const SizedBox(height: 4),
          Text('默认目录：${cfg.defaultCwd}'),
          const SizedBox(height: 4),
          Text('Token：${hasToken ? '已包含（将存入系统钥匙串）' : '未包含'}'),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('取消'),
        ),
        if (controller.config.isConfigured)
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop('new'),
            child: const Text('存为新档案'),
          ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop('apply'),
          child: Text(controller.config.isConfigured ? '覆盖当前并连接' : '导入并连接'),
        ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return;
  if (choice == 'new') {
    await controller.upsertServerProfile(
      ServerProfile(
        id: 'srv_${DateTime.now().millisecondsSinceEpoch}',
        config: cfg,
      ),
      token: bundle.token,
      activate: true,
    );
  } else {
    await controller.saveServerAndConnect(
      nextConfig: cfg,
      nextToken: bundle.token,
    );
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已导入并切换到「${cfg.name}」')),
    );
  }
}

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../../core/app_controller.dart';
import '../theme.dart';

/// 通用单选弹窗：模型 / 思考深度 / 执行模式。
void showSelectOptionSheet({
  required BuildContext context,
  required String title,
  required List<SelectOption> options,
  required String? currentId,
  required ValueChanged<String> onSelected,
}) {
  if (options.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('连接并打开会话后可切换')),
    );
    return;
  }
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(title, style: Theme.of(ctx).textTheme.titleMedium),
          ),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: options.length,
              itemBuilder: (_, i) {
                final opt = options[i];
                final selected = opt.id == currentId;
                return ListTile(
                  title: Text(opt.name),
                  subtitle: opt.description.isEmpty
                      ? null
                      : Text(opt.description, maxLines: 2),
                  trailing: selected
                      ? Icon(
                          Icons.check_rounded,
                          color: Theme.of(ctx).colorScheme.primary,
                        )
                      : null,
                  onTap: () {
                    Navigator.of(ctx).pop();
                    onSelected(opt.id);
                  },
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

/// 带搜索的「全部命令」弹窗，点击后填入 `/name `。
void showSlashCommandsSheet({
  required BuildContext context,
  required List<SlashCommandOption> commands,
  required ValueChanged<SlashCommandOption> onSelect,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => _SlashCommandsSheetBody(
      commands: commands,
      onSelect: onSelect,
    ),
  );
}

class _SlashCommandsSheetBody extends StatefulWidget {
  final List<SlashCommandOption> commands;
  final ValueChanged<SlashCommandOption> onSelect;

  const _SlashCommandsSheetBody({
    required this.commands,
    required this.onSelect,
  });

  @override
  State<_SlashCommandsSheetBody> createState() =>
      _SlashCommandsSheetBodyState();
}

class _SlashCommandsSheetBodyState extends State<_SlashCommandsSheetBody> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.commands
        : widget.commands
            .where((c) =>
                c.name.toLowerCase().contains(q) ||
                c.description.toLowerCase().contains(q))
            .toList();
    final builtIn = filtered.where((c) => c.isBuiltIn).toList(growable: false);
    final skills = filtered.where((c) => !c.isBuiltIn).toList(growable: false);
    final entries = <Object>[
      if (builtIn.isNotEmpty) '内置命令 (${builtIn.length})',
      ...builtIn,
      if (skills.isNotEmpty) '自定义技能 (${skills.length})',
      ...skills,
    ];
    final sheetHeight = (MediaQuery.sizeOf(context).height * 0.65).clamp(
      300.0,
      560.0,
    );

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: sheetHeight,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Row(
                children: [
                  Text(
                    '全部命令 (${widget.commands.length})',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '点击填入输入框',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                controller: _searchCtrl,
                decoration: InputDecoration(
                  hintText: '搜索命令或技能…',
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                        ),
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: entries.isEmpty
                  ? Center(
                      child: Text(
                        '未找到匹配命令',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      itemCount: entries.length,
                      itemBuilder: (_, i) {
                        final item = entries[i];
                        if (item is String) {
                          return Padding(
                            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                            child: Text(
                              item,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          );
                        }
                        final cmd = item as SlashCommandOption;
                        return ListTile(
                          dense: true,
                          title: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  '/${cmd.name}',
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontFamily: AgyTheme.monoFont,
                                    fontFamilyFallback: AgyTheme.fontFallback,
                                    fontWeight: FontWeight.w600,
                                    color: theme.colorScheme.primary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: (cmd.isBuiltIn
                                          ? theme.colorScheme.primary
                                          : theme.colorScheme.tertiary)
                                      .withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Text(
                                  cmd.isBuiltIn ? '命令' : '技能',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    fontSize: 10,
                                    color: cmd.isBuiltIn
                                        ? theme.colorScheme.primary
                                        : theme.colorScheme.tertiary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          subtitle: cmd.description.isEmpty
                              ? null
                              : Text(
                                  cmd.description,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                          onTap: () {
                            Navigator.of(context).pop();
                            widget.onSelect(cmd);
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 常用语弹窗：一键填入，且支持弹窗内快速新增与删除。
void showQuickPromptsSheet({
  required BuildContext context,
  required AppController controller,
  required ValueChanged<String> onSelectPrompt,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => _QuickPromptsSheetBody(
      controller: controller,
      onSelectPrompt: onSelectPrompt,
    ),
  );
}

class _QuickPromptsSheetBody extends StatefulWidget {
  final AppController controller;
  final ValueChanged<String> onSelectPrompt;

  const _QuickPromptsSheetBody({
    required this.controller,
    required this.onSelectPrompt,
  });

  @override
  State<_QuickPromptsSheetBody> createState() => _QuickPromptsSheetBodyState();
}

class _QuickPromptsSheetBodyState extends State<_QuickPromptsSheetBody> {
  final TextEditingController _addCtrl = TextEditingController();

  @override
  void dispose() {
    _addCtrl.dispose();
    super.dispose();
  }

  void _addPrompt() {
    final text = _addCtrl.text.trim();
    if (text.isEmpty) return;
    final prefs = widget.controller.preferences;
    final current = List<String>.from(prefs.quickPrompts);
    if (!current.contains(text)) {
      current.add(text);
      unawaited(widget.controller.updatePreferences(
        prefs.copyWith(quickPrompts: List.unmodifiable(current)),
      ));
    }
    _addCtrl.clear();
  }

  void _removePrompt(int index) {
    final prefs = widget.controller.preferences;
    final current = List<String>.from(prefs.quickPrompts);
    if (index < 0 || index >= current.length) return;
    current.removeAt(index);
    unawaited(widget.controller.updatePreferences(
      prefs.copyWith(quickPrompts: List.unmodifiable(current)),
    ));
  }

  Future<void> _restoreDefaults() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('恢复默认常用语'),
        content: const Text('将用系统内置常用语替换当前列表，确定继续？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('恢复默认'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final prefs = widget.controller.preferences;
    await widget.controller.updatePreferences(
      prefs.copyWith(quickPrompts: AppPreferences.defaultQuickPrompts),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sheetHeight = (MediaQuery.sizeOf(context).height * 0.58).clamp(
      280.0,
      500.0,
    );

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final prompts = widget.controller.preferences.quickPrompts;
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SizedBox(
            height: sheetHeight,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Row(
                    children: [
                      Text(
                        '常用语 (${prompts.length})',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: _restoreDefaults,
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text('恢复默认'),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _addCtrl,
                          textInputAction: TextInputAction.done,
                          decoration: const InputDecoration(
                            hintText: '输入新的常用语…',
                            isDense: true,
                          ),
                          onSubmitted: (_) => _addPrompt(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.tonal(
                        onPressed: _addPrompt,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(64, 40),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                        ),
                        child: const Text('添加'),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: prompts.isEmpty
                      ? Center(
                          child: Text(
                            '暂无常用语，可在上方输入添加',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          itemCount: prompts.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (_, i) {
                            final item = prompts[i];
                            return ListTile(
                              dense: true,
                              title: Text(
                                item,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: IconButton(
                                tooltip: '删除常用语',
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 18,
                                ),
                                onPressed: () => _removePrompt(i),
                              ),
                              onTap: () {
                                Navigator.of(context).pop();
                                widget.onSelectPrompt(item);
                              },
                            );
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

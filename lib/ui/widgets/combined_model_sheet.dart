import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../../core/app_controller.dart';
import '../theme.dart';

/// 模型分组枚举：按主流行商与编排器归类，方便窄屏快速定位模型。
enum _ModelFamily {
  gemini('Gemini'),
  claude('Claude'),
  gpt('GPT'),
  orchestrator('Orchestrator'),
  other('其他模型');

  final String label;
  const _ModelFamily(this.label);
}

/// 弹出「模型 + 思考深度」一体选择弹窗：
/// 支持按 Gemini / Claude / GPT / Orchestrator 分组展示、关键字搜索，并在底部实时联动切换当前模型的思考深度档位。
void showCombinedModelSheet({
  required BuildContext context,
  required AppController controller,
  VoidCallback? onSelectionHaptic,
}) {
  if (controller.availableModels.isEmpty &&
      controller.availableThoughtLevels.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('连接并打开会话后可切换')),
    );
    return;
  }
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => CombinedModelSheet(
      controller: controller,
      onSelectionHaptic: onSelectionHaptic,
    ),
  );
}

/// 模型与思考深度联动选择面板主体，供弹窗与测试直接挂载。
class CombinedModelSheet extends StatefulWidget {
  final AppController controller;
  final VoidCallback? onSelectionHaptic;

  const CombinedModelSheet({
    super.key,
    required this.controller,
    this.onSelectionHaptic,
  });

  @override
  State<CombinedModelSheet> createState() => _CombinedModelSheetState();
}

class _CombinedModelSheetState extends State<CombinedModelSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  String? _switchingModelId;
  String? _switchingThoughtId;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  _ModelFamily _classifyModel(SelectOption opt) {
    final hay = '${opt.id} ${opt.name}'.toLowerCase();
    if (hay.contains('orchestrator')) return _ModelFamily.orchestrator;
    if (hay.contains('gemini')) return _ModelFamily.gemini;
    if (hay.contains('claude')) return _ModelFamily.claude;
    if (hay.contains('gpt') ||
        hay.contains('openai') ||
        RegExp(r'(^|[-_ ])o[134]([-_ ]|$)').hasMatch(hay)) {
      return _ModelFamily.gpt;
    }
    return _ModelFamily.other;
  }

  String _localizeThoughtLabel(SelectOption opt) {
    const zhThought = {
      'low': '低',
      'medium': '中',
      'high': '高',
      'xhigh': '极高',
      'max': '最高',
    };
    final lower = opt.id.toLowerCase();
    return zhThought[lower] ?? opt.name;
  }

  Future<void> _handleSelectModel(SelectOption model) async {
    if (_switchingModelId != null) return;
    widget.onSelectionHaptic?.call();
    if (model.id == widget.controller.currentModelId) return;
    setState(() => _switchingModelId = model.id);
    try {
      await widget.controller.switchModel(model.id);
    } finally {
      if (mounted) {
        setState(() => _switchingModelId = null);
      }
    }
  }

  Future<void> _handleSelectThought(SelectOption level) async {
    if (_switchingThoughtId != null) return;
    widget.onSelectionHaptic?.call();
    if (level.id == widget.controller.currentThoughtLevel) return;
    setState(() => _switchingThoughtId = level.id);
    try {
      await widget.controller.switchThoughtLevel(level.id);
    } finally {
      if (mounted) {
        setState(() => _switchingThoughtId = null);
      }
    }
  }

  List<Object> _buildGroupedEntries(List<SelectOption> models) {
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? models
        : models
            .where((m) =>
                m.name.toLowerCase().contains(q) ||
                m.id.toLowerCase().contains(q) ||
                m.description.toLowerCase().contains(q))
            .toList(growable: false);

    final buckets = <_ModelFamily, List<SelectOption>>{
      for (final f in _ModelFamily.values) f: <SelectOption>[],
    };
    for (final m in filtered) {
      buckets[_classifyModel(m)]!.add(m);
    }

    final entries = <Object>[];
    for (final family in _ModelFamily.values) {
      final list = buckets[family]!;
      if (list.isEmpty) continue;
      entries.add('${family.label} (${list.length})');
      entries.addAll(list);
    }
    return entries;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sheetHeight = (MediaQuery.sizeOf(context).height * 0.72).clamp(
      340.0,
      620.0,
    );

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final entries = _buildGroupedEntries(ctrl.availableModels);
        final thoughts = ctrl.availableThoughtLevels;
        final currentThoughtId = ctrl.currentThoughtLevel;

        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SizedBox(
            height: sheetHeight,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 10, 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.auto_awesome_outlined,
                        size: 20,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '模型与思考深度',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      TextButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text('完成'),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: TextField(
                    controller: _searchCtrl,
                    decoration: InputDecoration(
                      hintText: '搜索模型名称或 ID…',
                      prefixIcon: const Icon(Icons.search_rounded, size: 18),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '清空搜索',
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
                            ctrl.availableModels.isEmpty
                                ? '暂无可用模型'
                                : '未找到匹配模型',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      : ListView.builder(
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          itemCount: entries.length,
                          itemBuilder: (_, idx) {
                            final item = entries[idx];
                            if (item is String) {
                              return Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 10, 16, 4),
                                child: Text(
                                  item,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              );
                            }
                            final model = item as SelectOption;
                            final selected = model.id == ctrl.currentModelId;
                            final isBusy = _switchingModelId == model.id;
                            final showId = model.id != model.name &&
                                model.description.isEmpty;
                            return ListTile(
                              dense: true,
                              selected: selected,
                              selectedTileColor: theme
                                  .colorScheme.primaryContainer
                                  .withValues(alpha: 0.4),
                              title: Text(
                                model.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: selected
                                      ? FontWeight.w600
                                      : FontWeight.normal,
                                ),
                              ),
                              subtitle: model.description.isNotEmpty
                                  ? Text(
                                      model.description,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    )
                                  : (showId
                                      ? Text(
                                          model.id,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                            fontFamily: AgyTheme.monoFont,
                                            fontFamilyFallback:
                                                AgyTheme.fontFallback,
                                            color: theme
                                                .colorScheme.onSurfaceVariant,
                                          ),
                                        )
                                      : null),
                              trailing: isBusy
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : (selected
                                      ? Icon(
                                          Icons.check_rounded,
                                          color: theme.colorScheme.primary,
                                        )
                                      : null),
                              onTap: () => unawaited(_handleSelectModel(model)),
                            );
                          },
                        ),
                ),
                // 底部联动思考深度区域：切换模型后随服务端返回 configOptions 实时更新可选档位
                Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerLow,
                    border: Border(
                      top: BorderSide(
                        color: theme.colorScheme.outlineVariant
                            .withValues(alpha: 0.65),
                      ),
                    ),
                  ),
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  child: SafeArea(
                    top: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.psychology_outlined,
                              size: 16,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '思考深度',
                              style: theme.textTheme.labelLarge?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (thoughts.isNotEmpty &&
                                currentThoughtId != null) ...[
                              const SizedBox(width: 8),
                              Text(
                                '当前：${ctrl.currentThoughtLabel}',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.colorScheme.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                            const Spacer(),
                            if (_switchingThoughtId != null)
                              const SizedBox(
                                width: 14,
                                height: 14,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (thoughts.isEmpty)
                          Text(
                            '当前模型无需单独设置思考深度',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          )
                        else
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: thoughts.map((opt) {
                              final selected = opt.id == currentThoughtId;
                              return ChoiceChip(
                                label: Text(_localizeThoughtLabel(opt)),
                                selected: selected,
                                showCheckmark: false,
                                visualDensity: VisualDensity.compact,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                onSelected: (_) =>
                                    unawaited(_handleSelectThought(opt)),
                              );
                            }).toList(growable: false),
                          ),
                      ],
                    ),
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

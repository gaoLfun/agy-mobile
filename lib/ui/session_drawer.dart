/// 左侧历史会话抽屉：支持按工作目录分组、活跃筛选、重命名/归档、下拉刷新与跨会话离线搜索入口。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/acp_models.dart';
import '../core/app_controller.dart';
import 'bookmarks_screen.dart';
import 'usage_stats_screen.dart';
import 'widgets/drawer_tiles.dart';
import 'widgets/new_session_sheet.dart';
import 'widgets/refresh_feedback.dart';
import 'widgets/server_profiles_sheet.dart';

class SessionDrawer extends StatefulWidget {
  final AppController controller;
  final VoidCallback onOpenSettings;
  final VoidCallback? onOpenUsageStats;
  final VoidCallback? onOpenBookmarks;
  final VoidCallback? onOpenGlobalSearch;
  final Set<String> draftSessionIds;

  const SessionDrawer({
    super.key,
    required this.controller,
    required this.onOpenSettings,
    this.onOpenUsageStats,
    this.onOpenBookmarks,
    this.onOpenGlobalSearch,
    this.draftSessionIds = const {},
  });

  @override
  State<SessionDrawer> createState() => _SessionDrawerState();
}

class _SessionDrawerState extends State<SessionDrawer> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  bool _onlyActive = false;
  bool _showArchived = false;

  Future<void> _handleManualRefresh(AppController ctrl) async {
    await ctrl.refreshSessions();
    if (!mounted) return;
    final err = ctrl.lastSessionRefreshError;
    if (err != null) {
      showRefreshToast(
        context,
        message: '刷新会话列表失败',
        isError: true,
        haptic: ctrl.preferences.hapticEnabled,
        onRetry: () => unawaited(_handleManualRefresh(ctrl)),
      );
      return;
    }
    showRefreshToast(
      context,
      message: '已刷新 · 共 ${ctrl.sessions.length} 个会话',
      haptic: ctrl.preferences.hapticEnabled,
    );
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  bool _matchesFilter(AppController ctrl, SessionSummary s) {
    if (!_showArchived && ctrl.isSessionArchived(s.sessionId)) {
      return false;
    }
    if (_onlyActive && !ctrl.isSessionActiveOrRunning(s.sessionId)) {
      return false;
    }
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return ctrl.displayTitleFor(s).toLowerCase().contains(q) ||
        s.title.toLowerCase().contains(q) ||
        s.cwd.toLowerCase().contains(q);
  }

  void _openSessionActions(
    BuildContext context,
    AppController ctrl,
    SessionSummary item,
  ) {
    final title = ctrl.displayTitleFor(item);
    showSessionActionsSheet(
      context: context,
      displayTitle: title,
      pinned: ctrl.isPinned(item.sessionId),
      archived: ctrl.isSessionArchived(item.sessionId),
      onRename: () => unawaited(
        showRenameSessionDialog(
          context: context,
          currentTitle: title,
          originalTitle: item.title,
          onSubmit: (alias) => unawaited(
            ctrl.renameSessionAlias(item.sessionId, alias),
          ),
        ),
      ),
      onTogglePin: () => unawaited(ctrl.togglePinSession(item.sessionId)),
      onToggleArchive: () => unawaited(
        ctrl.toggleArchiveSession(item.sessionId),
      ),
      onCloseSession: () => unawaited(_confirmCloseSession(context, ctrl, item)),
    );
  }

  Future<void> _confirmCloseSession(
    BuildContext context,
    AppController ctrl,
    SessionSummary item,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('关闭并移除会话'),
        content: Text(
          '确定关闭「${ctrl.displayTitleFor(item)}」并从列表移除？\n（将调用官方 ACP session/close 释放服务端内存）',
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
            child: const Text('关闭会话'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ctrl.closeSession(item.sessionId);
    }
  }

  String _formatTime(DateTime dt) {
    if (dt.millisecondsSinceEpoch <= 0) return '';
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$m-$d $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ctrl = widget.controller;
    final prefs = ctrl.preferences;
    final tier = ctrl.tierName?.trim() ?? '';

    final activeTaskCount = ctrl.sessions
        .where((s) => ctrl.isSessionActiveOrRunning(s.sessionId))
        .length;
    final pinnedItems = ctrl.sessions
        .where((s) => ctrl.isPinned(s.sessionId) && _matchesFilter(ctrl, s))
        .toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

    return Drawer(
      width: 300,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 6, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => showServerProfilesSheet(
                        context: context,
                        controller: ctrl,
                        onOpenSettings: () {
                          Navigator.of(context).pop();
                          widget.onOpenSettings();
                        },
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: DrawerStatusDot(phase: ctrl.phase),
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          ctrl.config.isConfigured
                                              ? ctrl.config.name
                                              : '未配置主机',
                                          style: theme.textTheme.titleMedium
                                              ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      const SizedBox(width: 2),
                                      Icon(
                                        Icons.unfold_more_rounded,
                                        size: 16,
                                        color:
                                            theme.colorScheme.onSurfaceVariant,
                                      ),
                                    ],
                                  ),
                                  Text(
                                    _phaseText(ctrl.phase),
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  if (tier.isNotEmpty) ...[
                                    const SizedBox(height: 5),
                                    DrawerTierBadge(tierName: tier),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '用量统计',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 36,
                      minHeight: 36,
                    ),
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.bar_chart_rounded, size: 21),
                    onPressed: () {
                      Navigator.of(context).pop();
                      if (widget.onOpenUsageStats != null) {
                        widget.onOpenUsageStats!();
                      } else {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => UsageStatsScreen(controller: ctrl),
                          ),
                        );
                      }
                    },
                  ),
                  IconButton(
                    tooltip: '连接设置',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 36,
                      minHeight: 36,
                    ),
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.settings_outlined, size: 21),
                    onPressed: () {
                      Navigator.of(context).pop();
                      widget.onOpenSettings();
                    },
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: ctrl.isConnected
                          ? () async {
                              final selection = await showNewSessionSheet(
                                context: context,
                                controller: ctrl,
                              );
                              if (selection == null || !context.mounted) return;
                              Navigator.of(context).pop();
                              unawaited(
                                ctrl.createNewSession(
                                  cwd: selection.cwd,
                                  additionalDirectories:
                                      selection.additionalDirectories,
                                ),
                              );
                            }
                          : null,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('新建会话'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(40),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton.filledTonal(
                    tooltip: '刷新列表',
                    onPressed: (!ctrl.isConnected || ctrl.isRefreshingSessions)
                        ? null
                        : () => unawaited(_handleManualRefresh(ctrl)),
                    icon: ctrl.isRefreshingSessions
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded, size: 20),
                  ),
                  const SizedBox(width: 6),
                  IconButton.filledTonal(
                    tooltip: '收藏夹',
                    onPressed: () {
                      Navigator.of(context).pop();
                      if (widget.onOpenBookmarks != null) {
                        widget.onOpenBookmarks!();
                      } else {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => BookmarksScreen(controller: ctrl),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.star_outline_rounded, size: 20),
                  ),
                ],
              ),
            ),
            TopSyncProgressBar(visible: ctrl.isRefreshingSessions),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
              child: widget.onOpenGlobalSearch == null
                  ? _buildSessionSearchField()
                  : Row(
                      children: [
                        Expanded(child: _buildSessionSearchField()),
                        const SizedBox(width: 6),
                        IconButton.filledTonal(
                          tooltip: '跨会话全文搜索',
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints(
                            minWidth: 38,
                            minHeight: 38,
                          ),
                          padding: EdgeInsets.zero,
                          icon: const Icon(Icons.manage_search_rounded, size: 20),
                          onPressed: () {
                            if (Scaffold.maybeOf(context)?.isDrawerOpen ==
                                true) {
                              Navigator.of(context).pop();
                            }
                            widget.onOpenGlobalSearch!();
                          },
                        ),
                      ],
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<bool>(
                  showSelectedIcon: false,
                  style: SegmentedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: theme.textTheme.labelMedium,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  segments: const [
                    ButtonSegment<bool>(
                      value: true,
                      icon: Icon(Icons.folder_outlined, size: 15),
                      label: Text('按项目'),
                    ),
                    ButtonSegment<bool>(
                      value: false,
                      icon: Icon(Icons.schedule_rounded, size: 15),
                      label: Text('按时间'),
                    ),
                  ],
                  selected: {prefs.groupByProject},
                  onSelectionChanged: (selection) {
                    unawaited(ctrl.updatePreferences(
                      prefs.copyWith(groupByProject: selection.first),
                    ));
                  },
                ),
              ),
            ),
            if (activeTaskCount > 0 || _onlyActive)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => setState(() => _onlyActive = !_onlyActive),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: _onlyActive
                          ? const Color(0xFF2563EB).withValues(alpha: 0.14)
                          : theme.colorScheme.surfaceContainerHighest
                              .withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: _onlyActive
                            ? const Color(0xFF2563EB).withValues(alpha: 0.55)
                            : theme.colorScheme.outlineVariant
                                .withValues(alpha: 0.45),
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: const BoxDecoration(
                            color: Color(0xFF2563EB),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '仅看活跃任务 ($activeTaskCount)',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: _onlyActive
                                  ? const Color(0xFF2563EB)
                                  : theme.colorScheme.onSurface,
                              fontWeight: _onlyActive
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                        Icon(
                          _onlyActive
                              ? Icons.filter_alt_rounded
                              : Icons.filter_alt_outlined,
                          size: 16,
                          color: _onlyActive
                              ? const Color(0xFF2563EB)
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            const Divider(height: 1),
            Expanded(
              child: _buildSessionList(
                context,
                ctrl: ctrl,
                groupByProject: prefs.groupByProject,
                pinnedItems: pinnedItems,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSessionList(
    BuildContext context, {
    required AppController ctrl,
    required bool groupByProject,
    required List<SessionSummary> pinnedItems,
  }) {
    final theme = Theme.of(context);
    final groups = ctrl.groupedSessions;
    final archivedCount = ctrl.sessions
        .where((s) => ctrl.isSessionArchived(s.sessionId))
        .length;
    final hasAnyVisible = groupByProject
        ? groups.any((g) => g.sessions.any((s) => _matchesFilter(ctrl, s)))
        : ctrl.sessions.any((s) => _matchesFilter(ctrl, s));

    if (!hasAnyVisible && pinnedItems.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => _handleManualRefresh(ctrl),
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _onlyActive
                            ? '当前没有进行中或待审批的会话'
                            : (archivedCount > 0 && !_showArchived
                                ? '当前会话均已归档隐藏'
                                : (ctrl.isConnected
                                    ? '暂无历史会话'
                                    : '连接服务器后将显示本机历史会话')),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      if (_onlyActive) ...[
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: () => setState(() => _onlyActive = false),
                          child: const Text('查看全部会话'),
                        ),
                      ],
                      if (archivedCount > 0 && !_showArchived) ...[
                        const SizedBox(height: 8),
                        TextButton.icon(
                          onPressed: () => setState(() => _showArchived = true),
                          icon: const Icon(Icons.unarchive_outlined, size: 17),
                          label: Text('显示已归档 ($archivedCount)'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final children = <Widget>[];

    if (pinnedItems.isNotEmpty) {
      children.add(
        DrawerSectionLabel(
          icon: Icons.push_pin_rounded,
          label: '置顶会话 (${pinnedItems.length})',
        ),
      );
      for (final item in pinnedItems) {
        children.add(
          DrawerSessionTile(
            item: item,
            displayTitle: ctrl.displayTitleFor(item),
            subtitle: item.cwd,
            selected: item.sessionId == ctrl.activeSessionId,
            pinned: true,
            archived: ctrl.isSessionArchived(item.sessionId),
            hasDraft: widget.draftSessionIds.contains(item.sessionId),
            runStatus: ctrl.sessionStatusOf(item.sessionId),
            onTap: () {
              Navigator.of(context).pop();
              ctrl.selectSession(item.sessionId);
            },
            onLongPress: () => _openSessionActions(context, ctrl, item),
            onMoreActions: () => _openSessionActions(context, ctrl, item),
            onTogglePin: () => ctrl.togglePinSession(item.sessionId),
          ),
        );
      }
      children.add(const Padding(
        padding: EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Divider(height: 1),
      ));
    }

    if (groupByProject) {
      final forceExpand = _query.trim().isNotEmpty || _onlyActive;
      for (final group in groups) {
        final visible =
            group.sessions.where((s) => _matchesFilter(ctrl, s)).toList();
        if (visible.isEmpty) continue;
        final hasWaitingApproval = visible.any(
          (s) => ctrl.sessionStatusOf(s.sessionId) ==
              SessionRunStatus.waitingApproval,
        );
        final hasRunning = visible.any(
          (s) => ctrl.sessionStatusOf(s.sessionId) == SessionRunStatus.running,
        );
        final collapsed = !forceExpand && !ctrl.isProjectGroupExpanded(group);
        children.add(
          ProjectGroupHeader(
            projectName: group.projectName,
            count: visible.length,
            collapsed: collapsed,
            canCreate: ctrl.isConnected,
            hasRunning: hasRunning,
            hasWaitingApproval: hasWaitingApproval,
            onToggle: () => ctrl.toggleProjectGroupExpanded(group.cwd),
            onCreateInProject: () {
              Navigator.of(context).pop();
              ctrl.createNewSession(cwd: group.cwd);
            },
          ),
        );
        if (!collapsed) {
          for (final item in visible) {
            children.add(
              DrawerSessionTile(
                item: item,
                displayTitle: ctrl.displayTitleFor(item),
                subtitle: _formatTime(item.updatedAt),
                selected: item.sessionId == ctrl.activeSessionId,
                pinned: ctrl.isPinned(item.sessionId),
                archived: ctrl.isSessionArchived(item.sessionId),
                hasDraft: widget.draftSessionIds.contains(item.sessionId),
                runStatus: ctrl.sessionStatusOf(item.sessionId),
                onTap: () {
                  Navigator.of(context).pop();
                  ctrl.selectSession(item.sessionId);
                },
                onLongPress: () => _openSessionActions(context, ctrl, item),
                onMoreActions: () => _openSessionActions(context, ctrl, item),
                onTogglePin: () => ctrl.togglePinSession(item.sessionId),
              ),
            );
          }
        }
      }
    } else {
      final unpinned = ctrl.sessions
          .where((s) => !ctrl.isPinned(s.sessionId) && _matchesFilter(ctrl, s))
          .toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      if (pinnedItems.isNotEmpty && unpinned.isNotEmpty) {
        children.add(
          const DrawerSectionLabel(
            icon: Icons.schedule_rounded,
            label: '最近会话',
          ),
        );
      }
      for (final item in unpinned) {
        final timeStr = _formatTime(item.updatedAt);
        children.add(
          DrawerSessionTile(
            item: item,
            displayTitle: ctrl.displayTitleFor(item),
            subtitle: timeStr.isEmpty ? item.cwd : '${item.cwd} · $timeStr',
            selected: item.sessionId == ctrl.activeSessionId,
            pinned: false,
            archived: ctrl.isSessionArchived(item.sessionId),
            hasDraft: widget.draftSessionIds.contains(item.sessionId),
            runStatus: ctrl.sessionStatusOf(item.sessionId),
            onTap: () {
              Navigator.of(context).pop();
              ctrl.selectSession(item.sessionId);
            },
            onLongPress: () => _openSessionActions(context, ctrl, item),
            onMoreActions: () => _openSessionActions(context, ctrl, item),
            onTogglePin: () => ctrl.togglePinSession(item.sessionId),
          ),
        );
      }
    }

    if (archivedCount > 0 || _showArchived) {
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          child: OutlinedButton.icon(
            onPressed: () => setState(() => _showArchived = !_showArchived),
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
            ),
            icon: Icon(
              _showArchived
                  ? Icons.visibility_off_outlined
                  : Icons.archive_outlined,
              size: 16,
            ),
            label: Text(
              _showArchived
                  ? '隐藏已归档 ($archivedCount)'
                  : '显示已归档 ($archivedCount)',
            ),
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _handleManualRefresh(ctrl),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.symmetric(vertical: 6),
        children: children,
      ),
    );
  }

  /// 构建会话标题/目录本地过滤输入框（抽屉顶部搜索栏）。
  Widget _buildSessionSearchField() {
    return TextField(
      controller: _searchCtrl,
      decoration: InputDecoration(
        hintText: '搜索历史会话…',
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
    );
  }

  String _phaseText(ConnectionPhase phase) {
    switch (phase) {
      case ConnectionPhase.connected:
        return '已连接（0 刷新同步）';
      case ConnectionPhase.connecting:
        return '正在连接…';
      case ConnectionPhase.reconnecting:
        return '后台重连中…';
      case ConnectionPhase.error:
        return '连接异常';
      case ConnectionPhase.disconnected:
        return '未连接';
    }
  }
}

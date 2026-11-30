/// 工作区审查底部弹窗（0 Token）：Tab 1 查看 Git 分支、ahead/behind、最近提交、Worktrees、一键引用改动与 Diff；Tab 2 浏览目录树并勾选行号引用。
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../../core/app_controller.dart';
import '../theme.dart';
import 'diff_viewer_sheet.dart';
import 'refresh_feedback.dart';
import 'workspace_file_preview_sheet.dart';

/// 工作区审查底部弹窗（0 Token）：Tab 1 查看 Git 分支、一键引用改动与 Diff；Tab 2 浏览目录树并勾选行号引用。
void showWorkspaceInspectorSheet({
  required BuildContext context,
  required AppController controller,
  required ValueChanged<String> onMentionFile,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => _WorkspaceInspectorBody(
      controller: controller,
      onMentionFile: onMentionFile,
    ),
  );
}

class _WorkspaceInspectorBody extends StatefulWidget {
  final AppController controller;
  final ValueChanged<String> onMentionFile;

  const _WorkspaceInspectorBody({
    required this.controller,
    required this.onMentionFile,
  });

  @override
  State<_WorkspaceInspectorBody> createState() =>
      _WorkspaceInspectorBodyState();
}

class _WorkspaceInspectorBodyState extends State<_WorkspaceInspectorBody> {
  static const int _maxBulkMentionFiles = 12;

  final TextEditingController _searchCtrl = TextEditingController();
  int _tab = 0; // 0 = Git 变更, 1 = 项目文件
  WorkspaceGitStatus? _gitStatus;
  bool _loadingGit = true;
  List<String> _files = const [];
  bool _loadingFiles = false;
  String _query = '';
  final Set<String> _expandedDirs = {};
  bool _treeExpandInitialized = false;
  bool _commitsExpanded = false;
  bool _worktreesExpanded = false;

  @override
  void initState() {
    super.initState();
    _files = widget.controller.workspaceFiles;
    _initExpandedDirsIfNeeded(_files);
    unawaited(_refreshGit());
    unawaited(_refreshFiles());
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _initExpandedDirsIfNeeded(List<String> files) {
    if (_treeExpandInitialized || files.isEmpty) return;
    _treeExpandInitialized = true;
    final tree = _buildWorkspaceTree(files);
    if (files.length <= 30) {
      _expandedDirs.addAll(_collectDirPaths(tree));
    } else {
      for (final node in tree) {
        if (node.isDir) _expandedDirs.add(node.fullPath);
      }
    }
  }

  Future<void> _refreshGit() async {
    setState(() => _loadingGit = true);
    final res = await widget.controller.loadWorkspaceGitStatus();
    if (!mounted) return;
    setState(() {
      _gitStatus = res;
      _loadingGit = false;
    });
  }

  /// 手动刷新工作区 Git 状态与文件目录树，并通过方案 A 轻提示胶囊反馈结果。
  Future<void> _handleManualRefresh() async {
    if (_loadingGit || _loadingFiles) return;
    await Future.wait([_refreshGit(), _refreshFiles(query: _query)]);
    if (!mounted) return;
    final haptic = widget.controller.preferences.hapticEnabled;
    if (_gitStatus == null && _files.isEmpty && !widget.controller.isConnected) {
      showRefreshToast(
        context,
        message: '工作区刷新失败：未连接服务器',
        isError: true,
        haptic: haptic,
        onRetry: () => unawaited(_handleManualRefresh()),
      );
      return;
    }
    showRefreshToast(
      context,
      message: _gitStatus?.isRepo == true
          ? '工作区已更新（${_gitStatus!.files.length} 处变更 · ${_files.length} 项）'
          : '文件列表已更新（共 ${_files.length} 项）',
      haptic: haptic,
    );
  }

  Future<void> _refreshFiles({String query = ''}) async {
    setState(() => _loadingFiles = true);
    final res = await widget.controller.searchWorkspaceFiles(query);
    if (!mounted) return;
    setState(() {
      _files = res;
      _loadingFiles = false;
      if (query.trim().isEmpty) _initExpandedDirsIfNeeded(res);
    });
  }

  /// 汇总 Git 脏文件路径（最多前 12 项，超限附注）并回填输入框后关闭弹窗。
  void _mentionAllDirtyFiles(WorkspaceGitStatus gs) {
    final paths = <String>[];
    for (final f in gs.files) {
      final p = f.path.trim();
      if (p.isNotEmpty && !paths.contains(p)) paths.add(p);
    }
    if (paths.isEmpty) return;
    final selected = paths.take(_maxBulkMentionFiles).toList();
    final rest = selected.skip(1).map((p) => '@$p').join(' ');
    final omitted = paths.length - selected.length;
    final note = omitted > 0 ? '（仅附前 $_maxBulkMentionFiles / 共 ${paths.length} 项改动）' : '';
    // 首项由上层 _applyAtFile 自动补 @，其余项自带 @，避免拼接双 @@。
    final payload = [selected.first, if (rest.isNotEmpty) rest, if (note.isNotEmpty) note].join(' ');
    Navigator.of(context).pop();
    widget.onMentionFile(payload);
  }

  Future<void> _openFilePreview(String relPath) async {
    try {
      final preview = await widget.controller.readWorkspaceFile(relPath);
      if (!mounted || preview == null) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (ctx) => WorkspaceFilePreviewSheet(
          preview: preview,
          onMention: (mentionPath) {
            Navigator.of(ctx).pop();
            Navigator.of(context).pop();
            widget.onMentionFile(mentionPath);
          },
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('无法预览文件：$e')));
    }
  }

  Widget _buildMentionIconButton(String path) => IconButton(
        tooltip: '引用到输入框',
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
        padding: EdgeInsets.zero,
        icon: const Icon(Icons.alternate_email_rounded, size: 16),
        onPressed: () {
          Navigator.of(context).pop();
          widget.onMentionFile(path);
        },
      );

  Widget _buildEmptyRefreshList(ThemeData theme, String message) => RefreshIndicator(
        onRefresh: _handleManualRefresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 72),
          children: [
            Center(
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sheetHeight = (MediaQuery.sizeOf(context).height * 0.78).clamp(380.0, 680.0);
    final busy = _loadingGit || _loadingFiles;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: sheetHeight,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 12, 8),
              child: Row(
                children: [
                  Icon(Icons.account_tree_outlined, size: 20, color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('工作区与 Git（0 Token）', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                  ),
                  IconButton(
                    tooltip: '刷新',
                    visualDensity: VisualDensity.compact,
                    icon: busy
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.refresh_rounded, size: 20),
                    onPressed: busy ? null : () => unawaited(_handleManualRefresh()),
                  ),
                ],
              ),
            ),
            TopSyncProgressBar(visible: busy),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<int>(
                  showSelectedIcon: false,
                  style: SegmentedButton.styleFrom(visualDensity: VisualDensity.compact, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                  segments: [
                    ButtonSegment(value: 0, label: Text(_gitStatus?.isRepo == true ? 'Git 变更 (${_gitStatus!.dirtyCount})' : 'Git 变更')),
                    ButtonSegment(value: 1, label: Text('项目文件 (${_files.length})')),
                  ],
                  selected: {_tab},
                  onSelectionChanged: (s) => setState(() => _tab = s.first),
                ),
              ),
            ),
            const Divider(height: 1),
            Expanded(child: _tab == 0 ? _buildGitTab(theme) : _buildFilesTab(theme)),
          ],
        ),
      ),
    );
  }

  void _openDiffViewer(List<FileDiffItem> diffs, String title) {
    showDiffViewerSheet(
      context: context,
      diffs: diffs,
      title: title,
      onMentionFile: (mention) {
        // DiffViewerSheet 返回 @path:Lstart-Lend，剥离首部 @ 以免上层 _applyAtFile 重复拼接 @@。
        final normalized =
            mention.startsWith('@') ? mention.substring(1) : mention;
        final nav = Navigator.of(context);
        if (mounted && nav.canPop()) {
          nav.pop();
        }
        widget.onMentionFile(normalized);
      },
    );
  }

  Widget _buildGitTab(ThemeData theme) {
    if (_loadingGit && _gitStatus == null) return const Center(child: CircularProgressIndicator());
    final gs = _gitStatus;
    if (gs == null) return _buildEmptyRefreshList(theme, '连接服务器后可查看工作区 Git 状态');
    if (!gs.isRepo) return _buildEmptyRefreshList(theme, '当前工作目录不是 Git 仓库\n${gs.cwd}');

    return RefreshIndicator(
      onRefresh: _handleManualRefresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(14),
        children: [
          _buildGitSummaryCard(theme, gs),
          if (gs.recentCommits.isNotEmpty) ...[
            const SizedBox(height: 10),
            _buildRecentCommitsCard(theme, gs.recentCommits),
          ],
          if (gs.worktrees.length > 1) ...[
            const SizedBox(height: 10),
            _buildWorktreesCard(theme, gs.worktrees),
          ],
          const SizedBox(height: 10),
          if (gs.files.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text('工作区干净，暂无未提交改动', style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ),
            )
          else
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: [
                  for (var i = 0; i < gs.files.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    _buildGitFileTile(theme, gs, gs.files[i]),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAheadBehindChip(ThemeData theme, String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(6)),
        child: Text(label, style: theme.textTheme.labelSmall?.copyWith(color: color, fontFamily: AgyTheme.monoFont, fontWeight: FontWeight.w700)),
      );

  Widget _buildGitSummaryCard(ThemeData theme, WorkspaceGitStatus gs) => Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.call_split_rounded, size: 16, color: theme.colorScheme.primary),
                  const SizedBox(width: 6),
                  Expanded(child: Text('分支：${gs.branch} · 变更 ${gs.dirtyCount} 个文件', style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis)),
                  if (gs.ahead > 0) ...[const SizedBox(width: 6), _buildAheadBehindChip(theme, '↑${gs.ahead}', const Color(0xFF16A34A))],
                  if (gs.behind > 0) ...[const SizedBox(width: 4), _buildAheadBehindChip(theme, '↓${gs.behind}', const Color(0xFFD97706))],
                ],
              ),
              if (gs.files.isNotEmpty || gs.diffs.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (gs.files.isNotEmpty)
                      OutlinedButton.icon(onPressed: () => _mentionAllDirtyFiles(gs), style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 10)), icon: const Icon(Icons.alternate_email_rounded, size: 15), label: const Text('引用改动')),
                    if (gs.diffs.isNotEmpty)
                      FilledButton.tonal(onPressed: () => _openDiffViewer(gs.diffs, '工作区全量 Diff'), style: FilledButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 10)), child: const Text('全量 Diff')),
                  ],
                ),
              ],
            ],
          ),
        ),
      );

  void _copyWithToast(String text, String toastLabel) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(toastLabel), duration: const Duration(seconds: 1)));
  }

  Widget _buildCollapsibleGitCard(ThemeData theme, {required IconData icon, required String title, required bool expanded, required VoidCallback onToggle, required List<Widget> children}) => Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.hardEdge,
        child: Column(
          children: [
            InkWell(
              onTap: onToggle,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                child: Row(
                  children: [
                    Icon(icon, size: 16, color: theme.colorScheme.primary),
                    const SizedBox(width: 6),
                    Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600))),
                    Icon(expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18, color: theme.colorScheme.onSurfaceVariant),
                  ],
                ),
              ),
            ),
            if (expanded)
              for (final child in children) ...[const Divider(height: 1), child],
          ],
        ),
      );

  Widget _buildRecentCommitsCard(ThemeData theme, List<GitCommitSummary> commits) => _buildCollapsibleGitCard(
        theme,
        icon: Icons.history_rounded,
        title: '最近提交 (${commits.length})',
        expanded: _commitsExpanded,
        onToggle: () => setState(() => _commitsExpanded = !_commitsExpanded),
        children: [
          for (final c in commits)
            InkWell(
              onLongPress: c.hash.trim().isEmpty ? null : () => _copyWithToast(c.hash.trim(), '已复制提交哈希：${c.hash.trim().length > 7 ? c.hash.trim().substring(0, 7) : c.hash.trim()}'),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(5)),
                      child: Text(c.hash.length > 7 ? c.hash.substring(0, 7) : c.hash, style: theme.textTheme.labelSmall?.copyWith(fontFamily: AgyTheme.monoFont, fontWeight: FontWeight.w600)),
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text(c.subject, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall)),
                    if (c.relativeTime.isNotEmpty) ...[const SizedBox(width: 6), Text(c.relativeTime, style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant))],
                  ],
                ),
              ),
            ),
        ],
      );

  Widget _buildWorktreesCard(ThemeData theme, List<GitWorktreeItem> worktrees) => _buildCollapsibleGitCard(
        theme,
        icon: Icons.workspaces_outlined,
        title: 'Worktrees (${worktrees.length})',
        expanded: _worktreesExpanded,
        onToggle: () => setState(() => _worktreesExpanded = !_worktreesExpanded),
        children: [
          for (final w in worktrees)
            InkWell(
              onTap: w.path.trim().isEmpty ? null : () => _copyWithToast(w.path.trim(), '已复制路径：${w.path.trim()}'),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(child: Text(w.branch.isNotEmpty ? w.branch : (w.head.isNotEmpty ? w.head : 'HEAD'), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w600))),
                              if (w.isMain) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                  decoration: BoxDecoration(color: theme.colorScheme.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(4)),
                                  child: Text('主', style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.primary, fontSize: 10, fontWeight: FontWeight.w600)),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(w.path, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(fontFamily: AgyTheme.monoFont, fontFamilyFallback: AgyTheme.fontFallback, color: theme.colorScheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(Icons.content_copy_rounded, size: 14, color: theme.colorScheme.onSurfaceVariant),
                  ],
                ),
              ),
            ),
        ],
      );

  Widget _buildGitFileTile(ThemeData theme, WorkspaceGitStatus gs, GitChangedFile item) {
    final matchingDiff = gs.diffs.where((d) => d.path == item.path).toList();
    final (badge, color) = switch (item.status) {
      'added' => ('A', const Color(0xFF16A34A)),
      'deleted' => ('D', theme.colorScheme.error),
      'untracked' => ('?', const Color(0xFFD97706)),
      'renamed' => ('R', const Color(0xFF7C3AED)),
      _ => ('M', theme.colorScheme.primary),
    };
    return ListTile(
      dense: true,
      leading: Container(
        width: 22,
        height: 22,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(6)),
        child: Text(badge, style: theme.textTheme.labelSmall?.copyWith(color: color, fontFamily: AgyTheme.monoFont, fontWeight: FontWeight.w700)),
      ),
      title: Text(
        item.path,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall?.copyWith(fontFamily: AgyTheme.monoFont, fontFamilyFallback: AgyTheme.fontFallback),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildMentionIconButton(item.path),
          if (matchingDiff.isNotEmpty) const Icon(Icons.chevron_right_rounded, size: 18),
        ],
      ),
      onTap: () {
        if (matchingDiff.isNotEmpty) {
          _openDiffViewer(matchingDiff, item.path.split('/').last);
        } else if (item.status != 'deleted') {
          unawaited(_openFilePreview(item.path));
        }
      },
    );
  }

  Widget _buildFilesTab(ThemeData theme) {
    final tree = _buildWorkspaceTree(_files);
    final allDirs = _collectDirPaths(tree);
    final forceExpand = _query.trim().isNotEmpty;
    final flatRows = _flattenTree(tree, expandedDirs: _expandedDirs, forceExpand: forceExpand, depth: 0);
    final allExpanded = allDirs.isNotEmpty && allDirs.every(_expandedDirs.contains);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 10, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  decoration: InputDecoration(
                    hintText: '搜索项目文件路径…',
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清空',
                            icon: const Icon(Icons.close_rounded, size: 18),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _query = '');
                              unawaited(_refreshFiles());
                            },
                          ),
                    isDense: true,
                  ),
                  onChanged: (v) {
                    setState(() => _query = v);
                    unawaited(_refreshFiles(query: v));
                  },
                ),
              ),
              if (allDirs.isNotEmpty && !forceExpand) ...[
                const SizedBox(width: 4),
                IconButton(
                  tooltip: allExpanded ? '全部折叠' : '全部展开',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(allExpanded ? Icons.unfold_less_rounded : Icons.unfold_more_rounded, size: 20),
                  onPressed: () => setState(() => allExpanded ? _expandedDirs.clear() : _expandedDirs.addAll(allDirs)),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: _loadingFiles && _files.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : flatRows.isEmpty
                  ? _buildEmptyRefreshList(theme, '未找到匹配文件')
                  : RefreshIndicator(
                      onRefresh: _handleManualRefresh,
                      child: ListView.separated(
                        physics: const AlwaysScrollableScrollPhysics(),
                        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: const EdgeInsets.fromLTRB(10, 2, 10, 16),
                        itemCount: flatRows.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (_, idx) => flatRows[idx].node.isDir
                            ? _buildDirRow(theme, flatRows[idx], forceExpand)
                            : _buildFileRow(theme, flatRows[idx]),
                      ),
                    ),
        ),
      ],
    );
  }

  Widget _buildDirRow(ThemeData theme, ({_TreeNode node, int depth}) row, bool forceExpand) {
    final expanded = forceExpand || _expandedDirs.contains(row.node.fullPath);
    return InkWell(
      onTap: forceExpand
          ? null
          : () => setState(() {
                if (!_expandedDirs.add(row.node.fullPath)) _expandedDirs.remove(row.node.fullPath);
              }),
      child: Padding(
        padding: EdgeInsets.fromLTRB(6 + row.depth * 14.0, 7, 8, 7),
        child: Row(
          children: [
            Icon(expanded ? Icons.expand_more_rounded : Icons.chevron_right_rounded, size: 18, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 4),
            Icon(expanded ? Icons.folder_open_rounded : Icons.folder_outlined, size: 17, color: const Color(0xFFD97706)),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                row.node.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(fontFamily: AgyTheme.monoFont, fontFamilyFallback: AgyTheme.fontFallback, fontWeight: FontWeight.w600),
              ),
            ),
            Text('${row.node.fileCount}', style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }

  Widget _buildFileRow(ThemeData theme, ({_TreeNode node, int depth}) row) {
    final (icon, color) = _fileTypeAppearance(theme, row.node.name);
    return InkWell(
      onTap: () => unawaited(_openFilePreview(row.node.fullPath)),
      child: Padding(
        padding: EdgeInsets.fromLTRB(26 + row.depth * 14.0, 5, 2, 5),
        child: Row(
          children: [
            Icon(icon, size: 17, color: color),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                row.node.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(fontFamily: AgyTheme.monoFont, fontFamilyFallback: AgyTheme.fontFallback),
              ),
            ),
            _buildMentionIconButton(row.node.fullPath),
          ],
        ),
      ),
    );
  }
}

class _TreeNode {
  final String name, fullPath;
  final bool isDir;
  final Map<String, _TreeNode> map = {};
  List<_TreeNode> children = const [];
  int fileCount = 0;

  _TreeNode(this.name, this.fullPath, this.isDir);
}

List<_TreeNode> _buildWorkspaceTree(List<String> files) {
  final roots = <String, _TreeNode>{};
  for (final raw in files) {
    final parts = raw.trim().split('/').where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) continue;
    var map = roots;
    final buf = <String>[];
    for (var i = 0; i < parts.length; i++) {
      final part = parts[i];
      buf.add(part);
      final isLast = i == parts.length - 1;
      final node = map.putIfAbsent(part, () => _TreeNode(part, buf.join('/'), !isLast));
      if (isLast) node.fileCount = 1;
      map = node.map;
    }
  }
  int cmp(_TreeNode a, _TreeNode b) =>
      a.isDir != b.isDir ? (a.isDir ? -1 : 1) : a.name.toLowerCase().compareTo(b.name.toLowerCase());
  int finalize(_TreeNode node) {
    if (!node.isDir) return 1;
    node.children = node.map.values.toList()..sort(cmp);
    return node.fileCount = node.children.fold<int>(0, (s, c) => s + finalize(c));
  }

  final top = roots.values.toList()..sort(cmp);
  for (final n in top) {
    finalize(n);
  }
  return top;
}

List<String> _collectDirPaths(List<_TreeNode> nodes) => [
      for (final n in nodes)
        if (n.isDir) ...[n.fullPath, ..._collectDirPaths(n.children)],
    ];

List<({_TreeNode node, int depth})> _flattenTree(
  List<_TreeNode> nodes, {
  required Set<String> expandedDirs,
  required bool forceExpand,
  required int depth,
}) =>
    [
      for (final n in nodes) ...[
        (node: n, depth: depth),
        if (n.isDir && (forceExpand || expandedDirs.contains(n.fullPath)))
          ..._flattenTree(n.children, expandedDirs: expandedDirs, forceExpand: forceExpand, depth: depth + 1),
      ],
    ];

(IconData, Color) _fileTypeAppearance(ThemeData theme, String fileName) {
  final dot = fileName.lastIndexOf('.');
  final ext = dot >= 0 ? fileName.substring(dot + 1).toLowerCase() : '';
  return switch (ext) {
    'dart' => (Icons.code_rounded, const Color(0xFF0284C7)),
    'js' || 'jsx' || 'ts' || 'tsx' || 'mjs' => (Icons.javascript_rounded, const Color(0xFFD97706)),
    'py' || 'sh' || 'bash' || 'zsh' => (Icons.terminal_rounded, const Color(0xFF16A34A)),
    'yaml' || 'yml' || 'json' || 'toml' || 'xml' => (Icons.tune_rounded, const Color(0xFF7C3AED)),
    'md' || 'txt' || 'rst' => (Icons.article_outlined, const Color(0xFF0D9488)),
    'png' || 'jpg' || 'jpeg' || 'webp' || 'svg' => (Icons.image_outlined, const Color(0xFFDB2777)),
    _ => (Icons.description_outlined, theme.colorScheme.primary),
  };
}

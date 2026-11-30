import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../../core/app_controller.dart';
import '../theme.dart';
import 'diff_viewer_sheet.dart';
import 'refresh_feedback.dart';

/// 工作区审查底部弹窗（0 Token）：Tab 1 查看 Git 分支与 Diff；Tab 2 浏览可折叠目录树并支持勾选行号 `@path:L10-L35` 引用。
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
  final TextEditingController _searchCtrl = TextEditingController();
  int _tab = 0; // 0 = Git 变更, 1 = 项目文件
  WorkspaceGitStatus? _gitStatus;
  bool _loadingGit = true;
  List<String> _files = const [];
  bool _loadingFiles = false;
  String _query = '';
  final Set<String> _expandedDirs = {};
  bool _treeExpandInitialized = false;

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

  Future<void> _handleManualRefresh() async {
    if (_loadingGit || _loadingFiles) return;
    await Future.wait([_refreshGit(), _refreshFiles(query: _query)]);
    if (!mounted) return;
    final haptic = widget.controller.preferences.hapticEnabled;
    if (_gitStatus == null && _files.isEmpty && !widget.controller.isConnected) {
      showRefreshToast(context, message: '工作区刷新失败：未连接服务器', isError: true, haptic: haptic, onRetry: () => unawaited(_handleManualRefresh()));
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

  Future<void> _openFilePreview(String relPath) async {
    try {
      final preview = await widget.controller.readWorkspaceFile(relPath);
      if (!mounted || preview == null) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (ctx) => _FilePreviewSheet(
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sheetHeight = (MediaQuery.sizeOf(context).height * 0.78).clamp(380.0, 680.0);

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
                    child: Text(
                      '工作区与 Git（0 Token）',
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  IconButton(
                    tooltip: '刷新',
                    visualDensity: VisualDensity.compact,
                    icon: (_loadingGit || _loadingFiles)
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.refresh_rounded, size: 20),
                    onPressed: (_loadingGit || _loadingFiles) ? null : () => unawaited(_handleManualRefresh()),
                  ),
                ],
              ),
            ),
            TopSyncProgressBar(visible: _loadingGit || _loadingFiles),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<int>(
                  showSelectedIcon: false,
                  style: SegmentedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  segments: [
                    ButtonSegment(
                      value: 0,
                      label: Text(_gitStatus != null && _gitStatus!.isRepo
                          ? 'Git 变更 (${_gitStatus!.dirtyCount})'
                          : 'Git 变更'),
                    ),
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

  Widget _buildGitTab(ThemeData theme) {
    if (_loadingGit && _gitStatus == null) return const Center(child: CircularProgressIndicator());
    final gs = _gitStatus;
    if (gs == null) {
      return Center(
        child: Text('连接服务器后可查看工作区 Git 状态',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      );
    }
    if (!gs.isRepo) {
      return Center(
        child: Text('当前工作目录不是 Git 仓库\n${gs.cwd}',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(Icons.call_split_rounded, size: 16, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '分支：${gs.branch} · 变更 ${gs.dirtyCount} 个文件',
                    style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (gs.diffs.isNotEmpty)
                  FilledButton.tonal(
                    onPressed: () => showDiffViewerSheet(
                      context: context,
                      diffs: gs.diffs,
                      title: '工作区全量 Diff',
                    ),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    child: const Text('全量 Diff'),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        if (gs.files.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: Center(
              child: Text('工作区干净，暂无未提交改动',
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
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
    );
  }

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
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          badge,
          style: theme.textTheme.labelSmall?.copyWith(
            color: color,
            fontFamily: AgyTheme.monoFont,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      title: Text(
        item.path,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall?.copyWith(
          fontFamily: AgyTheme.monoFont,
          fontFamilyFallback: AgyTheme.fontFallback,
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: '引用到输入框',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.alternate_email_rounded, size: 16),
            onPressed: () {
              Navigator.of(context).pop();
              widget.onMentionFile(item.path);
            },
          ),
          if (matchingDiff.isNotEmpty) const Icon(Icons.chevron_right_rounded, size: 18),
        ],
      ),
      onTap: () {
        if (matchingDiff.isNotEmpty) {
          showDiffViewerSheet(
            context: context,
            diffs: matchingDiff,
            title: item.path.split('/').last,
          );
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
    final flatRows = _flattenTree(
      tree,
      expandedDirs: _expandedDirs,
      forceExpand: forceExpand,
      depth: 0,
    );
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
                  icon: Icon(
                    allExpanded ? Icons.unfold_less_rounded : Icons.unfold_more_rounded,
                    size: 20,
                  ),
                  onPressed: () => setState(() {
                    if (allExpanded) {
                      _expandedDirs.clear();
                    } else {
                      _expandedDirs.addAll(allDirs);
                    }
                  }),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: _loadingFiles && _files.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : flatRows.isEmpty
                  ? Center(
                      child: Text('未找到匹配文件',
                          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                    )
                  : ListView.separated(
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(10, 2, 10, 16),
                      itemCount: flatRows.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, idx) {
                        final row = flatRows[idx];
                        return row.node.isDir
                            ? _buildDirRow(theme, row, forceExpand)
                            : _buildFileRow(theme, row);
                      },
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
                if (!_expandedDirs.add(row.node.fullPath)) {
                  _expandedDirs.remove(row.node.fullPath);
                }
              }),
      child: Padding(
        padding: EdgeInsets.fromLTRB(6 + row.depth * 14.0, 7, 8, 7),
        child: Row(
          children: [
            Icon(expanded ? Icons.expand_more_rounded : Icons.chevron_right_rounded,
                size: 18, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 4),
            Icon(expanded ? Icons.folder_open_rounded : Icons.folder_outlined,
                size: 17, color: const Color(0xFFD97706)),
            const SizedBox(width: 6),
            Expanded(
              child: Text(row.node.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: AgyTheme.monoFont,
                    fontFamilyFallback: AgyTheme.fontFallback,
                    fontWeight: FontWeight.w600,
                  )),
            ),
            Text('${row.node.fileCount}',
                style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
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
              child: Text(row.node.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: AgyTheme.monoFont,
                    fontFamilyFallback: AgyTheme.fontFallback,
                  )),
            ),
            IconButton(
              tooltip: '引用到输入框',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.alternate_email_rounded, size: 16),
              onPressed: () {
                Navigator.of(context).pop();
                widget.onMentionFile(row.node.fullPath);
              },
            ),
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
  int cmp(_TreeNode a, _TreeNode b) => a.isDir != b.isDir
      ? (a.isDir ? -1 : 1)
      : a.name.toLowerCase().compareTo(b.name.toLowerCase());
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
          ..._flattenTree(n.children,
              expandedDirs: expandedDirs, forceExpand: forceExpand, depth: depth + 1),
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

class _FilePreviewSheet extends StatefulWidget {
  final WorkspaceFilePreview preview;
  final ValueChanged<String> onMention;

  const _FilePreviewSheet({required this.preview, required this.onMention});

  @override
  State<_FilePreviewSheet> createState() => _FilePreviewSheetState();
}

class _FilePreviewSheetState extends State<_FilePreviewSheet> {
  late final List<String> _lines;
  int? _startLine;
  int? _endLine;

  @override
  void initState() {
    super.initState();
    _lines = widget.preview.content.isEmpty ? const [''] : widget.preview.content.split('\n');
  }

  void _onTapLine(int lineNum) {
    setState(() {
      if (_startLine == null) {
        _startLine = lineNum;
        _endLine = null;
      } else if (_endLine == null) {
        if (lineNum == _startLine) {
          _startLine = null;
        } else {
          _endLine = math.max(_startLine!, lineNum);
          _startLine = math.min(_startLine!, lineNum);
        }
      } else {
        _startLine = lineNum;
        _endLine = null;
      }
    });
  }

  String _rangeLabel() {
    final s = _startLine;
    if (s == null) return '';
    final e = _endLine;
    return (e == null || e == s) ? 'L$s' : 'L$s-L$e';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final height = (MediaQuery.sizeOf(context).height * 0.78).clamp(360.0, 680.0);
    final rangeText = _rangeLabel();
    final gutterWidth = _lines.length >= 1000 ? 48.0 : 38.0;

    return SizedBox(
      height: height,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 12, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.preview.path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontFamily: AgyTheme.monoFont,
                      fontFamilyFallback: AgyTheme.fontFallback,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: () => widget.onMention(
                    rangeText.isEmpty ? widget.preview.path : '${widget.preview.path}:$rangeText',
                  ),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  icon: const Icon(Icons.alternate_email_rounded, size: 15),
                  label: Text(rangeText.isEmpty ? '引用' : '引用 $rangeText'),
                ),
                IconButton(
                  tooltip: '复制代码',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: widget.preview.content));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已复制文件内容'), duration: Duration(seconds: 1)),
                    );
                  },
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    rangeText.isEmpty ? '轻触任意行可勾选起止行号进行精准 @引用' : '已选行范围：$rangeText（再点一行可扩展或重选）',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: rangeText.isEmpty ? theme.colorScheme.onSurfaceVariant : theme.colorScheme.primary,
                      fontWeight: rangeText.isEmpty ? null : FontWeight.w600,
                    ),
                  ),
                ),
                if (rangeText.isNotEmpty)
                  TextButton(
                    onPressed: () => setState(() {
                      _startLine = null;
                      _endLine = null;
                    }),
                    style: TextButton.styleFrom(
                      minimumSize: Size.zero,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('清除'),
                  ),
              ],
            ),
          ),
          if (widget.preview.truncated)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '文件较大，当前仅预览前 200 KB（总计 ${widget.preview.sizeBytes} 字节）',
                  style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.tertiary),
                ),
              ),
            ),
          const Divider(height: 1),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: _lines.length,
              itemBuilder: (_, idx) {
                final lineNum = idx + 1;
                final s = _startLine;
                final selected = s != null && lineNum >= s && lineNum <= (_endLine ?? s);
                return InkWell(
                  onTap: () => _onTapLine(lineNum),
                  child: Container(
                    color: selected ? theme.colorScheme.primaryContainer.withValues(alpha: 0.48) : null,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: gutterWidth,
                          child: Text(
                            '$lineNum',
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontFamily: AgyTheme.monoFont,
                              fontFamilyFallback: AgyTheme.fontFallback,
                              fontSize: 11,
                              height: 1.48,
                              color: selected ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.65),
                              fontWeight: selected ? FontWeight.w700 : FontWeight.normal,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Text(
                              _lines[idx],
                              softWrap: false,
                              style: TextStyle(fontFamily: AgyTheme.monoFont, fontFamilyFallback: AgyTheme.fontFallback, fontSize: 12, height: 1.48, color: theme.colorScheme.onSurface),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

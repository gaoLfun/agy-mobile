import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../../core/app_controller.dart';
import '../theme.dart';
import 'diff_viewer_sheet.dart';

/// 工作区审查底部弹窗（0 Token）：Tab 1 查看全仓 Git 分支与红绿 Diff；Tab 2 浏览与只读预览源码文件。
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

  @override
  void initState() {
    super.initState();
    _files = widget.controller.workspaceFiles;
    unawaited(_refreshGit());
    unawaited(_refreshFiles());
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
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

  Future<void> _refreshFiles({String query = ''}) async {
    setState(() => _loadingFiles = true);
    final res = await widget.controller.searchWorkspaceFiles(query);
    if (!mounted) return;
    setState(() {
      _files = res;
      _loadingFiles = false;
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
          onMention: () {
            Navigator.of(ctx).pop();
            Navigator.of(context).pop();
            widget.onMentionFile(preview.path);
          },
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('无法预览文件：$e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sheetHeight = (MediaQuery.sizeOf(context).height * 0.78).clamp(
      380.0,
      680.0,
    );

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
                  Icon(
                    Icons.account_tree_outlined,
                    size: 20,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '工作区与 Git（0 Token）',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '刷新',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                    onPressed: () {
                      unawaited(_refreshGit());
                      unawaited(_refreshFiles(query: _query));
                    },
                  ),
                ],
              ),
            ),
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
                      label: Text(
                        _gitStatus != null && _gitStatus!.isRepo
                            ? 'Git 变更 (${_gitStatus!.dirtyCount})'
                            : 'Git 变更',
                      ),
                    ),
                    ButtonSegment(
                      value: 1,
                      label: Text('项目文件 (${_files.length})'),
                    ),
                  ],
                  selected: {_tab},
                  onSelectionChanged: (s) => setState(() => _tab = s.first),
                ),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _tab == 0 ? _buildGitTab(theme) : _buildFilesTab(theme),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGitTab(ThemeData theme) {
    if (_loadingGit && _gitStatus == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final gs = _gitStatus;
    if (gs == null) {
      return Center(
        child: Text(
          '连接服务器后可查看工作区 Git 状态',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    if (!gs.isRepo) {
      return Center(
        child: Text(
          '当前工作目录不是 Git 仓库\n${gs.cwd}',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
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
                Icon(
                  Icons.call_split_rounded,
                  size: 16,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '分支：${gs.branch} · 变更 ${gs.dirtyCount} 个文件',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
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
              child: Text(
                '工作区干净，暂无未提交改动',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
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

  Widget _buildGitFileTile(
    ThemeData theme,
    WorkspaceGitStatus gs,
    GitChangedFile item,
  ) {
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
          if (matchingDiff.isNotEmpty)
            const Icon(Icons.chevron_right_rounded, size: 18),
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
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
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
        Expanded(
          child: _loadingFiles && _files.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : _files.isEmpty
                  ? Center(
                      child: Text(
                        '未找到匹配文件',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.separated(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(14, 2, 14, 16),
                      itemCount: _files.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, idx) {
                        final rel = _files[idx];
                        return ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 6,
                          ),
                          leading: Icon(
                            Icons.description_outlined,
                            size: 17,
                            color: theme.colorScheme.primary,
                          ),
                          title: Text(
                            rel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontFamily: AgyTheme.monoFont,
                              fontFamilyFallback: AgyTheme.fontFallback,
                            ),
                          ),
                          trailing: IconButton(
                            tooltip: '引用到输入框',
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(
                              minWidth: 30,
                              minHeight: 30,
                            ),
                            padding: EdgeInsets.zero,
                            icon: const Icon(
                              Icons.alternate_email_rounded,
                              size: 16,
                            ),
                            onPressed: () {
                              Navigator.of(context).pop();
                              widget.onMentionFile(rel);
                            },
                          ),
                          onTap: () => unawaited(_openFilePreview(rel)),
                        );
                      },
                    ),
        ),
      ],
    );
  }
}

class _FilePreviewSheet extends StatelessWidget {
  final WorkspaceFilePreview preview;
  final VoidCallback onMention;

  const _FilePreviewSheet({required this.preview, required this.onMention});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final height = (MediaQuery.sizeOf(context).height * 0.78).clamp(
      360.0,
      680.0,
    );
    return SizedBox(
      height: height,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    preview.path,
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
                  onPressed: onMention,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  icon: const Icon(Icons.alternate_email_rounded, size: 15),
                  label: const Text('引用'),
                ),
                IconButton(
                  tooltip: '复制代码',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: preview.content));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('已复制文件内容'),
                        duration: Duration(seconds: 1),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          if (preview.truncated)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '文件较大，当前仅预览前 200 KB（总计 ${preview.sizeBytes} 字节）',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.tertiary,
                  ),
                ),
              ),
            ),
          const Divider(height: 1),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(14),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SelectableText(
                  preview.content,
                  style: TextStyle(
                    fontFamily: AgyTheme.monoFont,
                    fontFamilyFallback: AgyTheme.fontFallback,
                    fontSize: 12,
                    height: 1.48,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../../core/app_controller.dart';

class NewSessionSelection {
  final String cwd;
  final List<String> additionalDirectories;

  const NewSessionSelection({
    required this.cwd,
    this.additionalDirectories = const [],
  });
}

/// 新建会话工作空间选择弹窗：快捷选择最近项目、在线浏览服务器目录、附加多目录或自定义路径。
Future<NewSessionSelection?> showNewSessionSheet({
  required BuildContext context,
  required AppController controller,
}) {
  return showModalBottomSheet<NewSessionSelection>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => _NewSessionSheetBody(controller: controller),
  );
}

class _NewSessionSheetBody extends StatefulWidget {
  final AppController controller;

  const _NewSessionSheetBody({required this.controller});

  @override
  State<_NewSessionSheetBody> createState() => _NewSessionSheetBodyState();
}

class _NewSessionSheetBodyState extends State<_NewSessionSheetBody> {
  final TextEditingController _pathCtrl = TextEditingController();
  final List<String> _extraDirs = [];
  ServerDirListing? _listing;
  bool _loadingDirs = false;
  String? _browseError;

  @override
  void initState() {
    super.initState();
    final initialCwd = widget.controller.activeSession?.cwd.trim().isNotEmpty ==
            true
        ? widget.controller.activeSession!.cwd.trim()
        : widget.controller.config.defaultCwd.trim();
    _pathCtrl.text = initialCwd.isEmpty ? '/root' : initialCwd;
    if (widget.controller.isConnected) {
      unawaited(_loadDirs());
    }
  }

  @override
  void dispose() {
    _pathCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadDirs({String? path}) async {
    setState(() {
      _loadingDirs = true;
      _browseError = null;
    });
    final res = await widget.controller.listServerDirs(path: path);
    if (!mounted) return;
    setState(() {
      _loadingDirs = false;
      if (res == null) {
        _browseError = '暂无法读取服务器目录，可直接选择下方历史项目或手输路径';
      } else {
        _listing = res;
      }
    });
  }

  String _normDir(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed == '/') return trimmed;
    return trimmed.replaceAll(RegExp(r'/+$'), '');
  }

  List<String> _recentWorkspaces() {
    final seen = <String>{};
    final out = <String>[];
    void addPath(String raw) {
      final norm = _normDir(raw);
      if (norm.isNotEmpty && seen.add(norm)) out.add(norm);
    }

    final activeCwd = widget.controller.activeSession?.cwd ?? '';
    if (activeCwd.trim().isNotEmpty) addPath(activeCwd);
    for (final g in widget.controller.groupedSessions) {
      addPath(g.cwd);
    }
    final def = widget.controller.config.defaultCwd.trim();
    addPath(def.isEmpty ? '/root' : def);
    return out;
  }

  void _toggleExtraDir(String raw) {
    final norm = _normDir(raw);
    if (norm.isEmpty) return;
    setState(() {
      if (_extraDirs.contains(norm)) {
        _extraDirs.remove(norm);
      } else {
        _extraDirs.add(norm);
      }
    });
  }

  void _pickAndClose(String cwd) {
    final trimmed = _normDir(cwd);
    if (trimmed.isEmpty) return;
    final extras = _extraDirs.where((d) => d != trimmed).toList(growable: false);
    Navigator.of(context).pop(
      NewSessionSelection(cwd: trimmed, additionalDirectories: extras),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final recent = _recentWorkspaces();
    final activeCwd = widget.controller.activeSession != null
        ? _normDir(widget.controller.activeSession!.cwd)
        : '';
    final sheetHeight = (MediaQuery.sizeOf(context).height * 0.72).clamp(
      360.0,
      620.0,
    );

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: sheetHeight,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Row(
                children: [
                  Icon(
                    Icons.create_new_folder_outlined,
                    size: 20,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '选择项目 / 工作空间',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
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
                      controller: _pathCtrl,
                      autocorrect: false,
                      textInputAction: TextInputAction.done,
                      decoration: const InputDecoration(
                        hintText: '输入或选择工作目录，如 /root/workspace/xxx',
                        prefixIcon: Icon(Icons.folder_outlined, size: 18),
                        isDense: true,
                      ),
                      onSubmitted: _pickAndClose,
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => _pickAndClose(_pathCtrl.text),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(64, 42),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    child: const Text('新建'),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                children: [
                  Text(
                    '常用项目',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: recent.map((cwd) {
                      final isCur = cwd == activeCwd;
                      final label =
                          cwd == '/' ? '/' : cwd.split('/').last;
                      return ActionChip(
                        avatar: Icon(
                          Icons.folder_rounded,
                          size: 15,
                          color: isCur
                              ? theme.colorScheme.primary
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                        label: Text(isCur ? '$label (当前)' : label),
                        tooltip: cwd,
                        onPressed: () => _pickAndClose(cwd),
                      );
                    }).toList(),
                  ),
                  if (_extraDirs.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      '附加关联目录 (${_extraDirs.length})',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: _extraDirs.map((dir) {
                        final label = dir == '/' ? '/' : dir.split('/').last;
                        return InputChip(
                          label: Text(label),
                          tooltip: dir,
                          onDeleted: () => _toggleExtraDir(dir),
                        );
                      }).toList(),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Text(
                        '服务器目录',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (_listing != null)
                        Expanded(
                          child: Text(
                            _listing!.path,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      if (_listing?.parent != null)
                        TextButton.icon(
                          onPressed: _loadingDirs
                              ? null
                              : () => _loadDirs(path: _listing!.parent),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                          ),
                          icon: const Icon(Icons.arrow_upward_rounded, size: 15),
                          label: const Text('上级'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (_loadingDirs)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 20),
                      child: Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    )
                  else if (_browseError != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        _browseError!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  else if (_listing != null) ...[
                    Card(
                      margin: EdgeInsets.zero,
                      child: Column(
                        children: [
                          ListTile(
                            dense: true,
                            leading: Icon(
                              Icons.add_circle_outline_rounded,
                              size: 18,
                              color: theme.colorScheme.primary,
                            ),
                            title: Text(
                              '在当前目录新建 (${_listing!.path})',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            onTap: () => _pickAndClose(_listing!.path),
                          ),
                          if (_listing!.dirs.isNotEmpty)
                            const Divider(height: 1),
                          for (var i = 0; i < _listing!.dirs.length; i++) ...[
                            if (i > 0) const Divider(height: 1),
                            ListTile(
                              dense: true,
                              leading: const Icon(
                                Icons.folder_outlined,
                                size: 18,
                              ),
                              title: Text(
                                _listing!.dirs[i].name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: '附加为关联目录',
                                    visualDensity: VisualDensity.compact,
                                    constraints: const BoxConstraints(
                                      minWidth: 30,
                                      minHeight: 30,
                                    ),
                                    padding: EdgeInsets.zero,
                                    icon: Icon(
                                      _extraDirs.contains(
                                        _normDir(_listing!.dirs[i].path),
                                      )
                                          ? Icons.playlist_add_check_rounded
                                          : Icons.playlist_add_rounded,
                                      size: 17,
                                    ),
                                    onPressed: () =>
                                        _toggleExtraDir(_listing!.dirs[i].path),
                                  ),
                                  TextButton(
                                    onPressed: () =>
                                        _pickAndClose(_listing!.dirs[i].path),
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      minimumSize: Size.zero,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                    ),
                                    child: const Text('选择'),
                                  ),
                                  IconButton(
                                    tooltip: '进入子目录',
                                    visualDensity: VisualDensity.compact,
                                    constraints: const BoxConstraints(
                                      minWidth: 32,
                                      minHeight: 32,
                                    ),
                                    padding: EdgeInsets.zero,
                                    icon: const Icon(
                                      Icons.chevron_right_rounded,
                                      size: 18,
                                    ),
                                    onPressed: () => _loadDirs(
                                      path: _listing!.dirs[i].path,
                                    ),
                                  ),
                                ],
                              ),
                              onTap: () =>
                                  _pickAndClose(_listing!.dirs[i].path),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

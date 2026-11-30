import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../../core/app_controller.dart';
import '../../core/local_store_search.dart';

/// 弹出跨会话离线全文搜索底部面板（0 联网、0 Token，仅检索本地缓存会话历史）。
Future<void> showGlobalSearchSheet({
  required BuildContext context,
  required AppController controller,
  required void Function(String sessionId, String messageId) onSelectHit,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) {
      final media = MediaQuery.of(ctx);
      final sheetHeight = (media.size.height * 0.82).clamp(360.0, 680.0);
      return Padding(
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: SizedBox(
          height: sheetHeight,
          child: GlobalSearchSheet(
            controller: controller,
            onSelectHit: (sessionId, messageId) {
              Navigator.of(ctx).pop();
              onSelectHit(sessionId, messageId);
            },
          ),
        ),
      );
    },
  );
}

/// 跨会话离线全文搜索主体，支持防抖与回车即时搜索、空态/无结果提示与命中高亮。
class GlobalSearchSheet extends StatefulWidget {
  final AppController controller;
  final void Function(String sessionId, String messageId) onSelectHit;

  const GlobalSearchSheet({
    super.key,
    required this.controller,
    required this.onSelectHit,
  });

  @override
  State<GlobalSearchSheet> createState() => _GlobalSearchSheetState();
}

class _GlobalSearchSheetState extends State<GlobalSearchSheet> {
  final TextEditingController _queryCtrl = TextEditingController();
  Timer? _debounceTimer;
  int _searchGen = 0;
  String _activeQuery = '';
  bool _isSearching = false;
  List<CrossSessionSearchHit> _hits = const [];

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _queryCtrl.dispose();
    super.dispose();
  }

  void _handleQueryChanged(String raw) {
    _debounceTimer?.cancel();
    final trimmed = normalizeOfflineSearchQuery(raw);
    if (trimmed.isEmpty) {
      _searchGen++;
      setState(() {
        _activeQuery = '';
        _isSearching = false;
        _hits = const [];
      });
      return;
    }
    setState(() {
      _activeQuery = trimmed;
      _isSearching = true;
    });
    _debounceTimer = Timer(const Duration(milliseconds: 180), () {
      unawaited(_executeSearch(trimmed));
    });
  }

  void _handleSubmitted(String raw) {
    _debounceTimer?.cancel();
    final trimmed = normalizeOfflineSearchQuery(raw);
    if (trimmed.isEmpty) {
      _searchGen++;
      setState(() {
        _activeQuery = '';
        _isSearching = false;
        _hits = const [];
      });
      return;
    }
    unawaited(_executeSearch(trimmed));
  }

  void _clearQuery() {
    _debounceTimer?.cancel();
    _queryCtrl.clear();
    _searchGen++;
    setState(() {
      _activeQuery = '';
      _isSearching = false;
      _hits = const [];
    });
  }

  Future<void> _executeSearch(String query) async {
    final gen = ++_searchGen;
    if (mounted) {
      setState(() {
        _activeQuery = query;
        _isSearching = true;
      });
    }
    final results = await widget.controller.searchAllSessionsOffline(query);
    if (!mounted || gen != _searchGen) return;
    setState(() {
      _hits = results;
      _isSearching = false;
    });
  }

  String _roleLabel(ChatRole role) {
    switch (role) {
      case ChatRole.user:
        return '我';
      case ChatRole.assistant:
        return '助手';
      case ChatRole.system:
        return '系统';
    }
  }

  Color _roleColor(ThemeData theme, ChatRole role) {
    switch (role) {
      case ChatRole.user:
        return theme.colorScheme.primary;
      case ChatRole.assistant:
        return theme.colorScheme.tertiary;
      case ChatRole.system:
        return theme.colorScheme.outline;
    }
  }

  String _formatTime(DateTime dt) {
    if (dt.millisecondsSinceEpoch <= 0) return '';
    final now = DateTime.now();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
      return '$hh:$mm';
    }
    final mo = dt.month.toString().padLeft(2, '0');
    final dd = dt.day.toString().padLeft(2, '0');
    return '$mo-$dd $hh:$mm';
  }

  Widget _buildHighlightedSnippet(ThemeData theme, String snippet) {
    final baseStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      height: 1.4,
    );
    final query = _activeQuery;
    if (query.isEmpty) {
      return Text(
        snippet,
        style: baseStyle,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      );
    }

    final lowerSnippet = snippet.toLowerCase();
    final lowerQuery = query.toLowerCase();
    final idx = lowerSnippet.indexOf(lowerQuery);
    if (idx < 0 || idx + lowerQuery.length > snippet.length) {
      return Text(
        snippet,
        style: baseStyle,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      );
    }

    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: [
          if (idx > 0) TextSpan(text: snippet.substring(0, idx)),
          TextSpan(
            text: snippet.substring(idx, idx + lowerQuery.length),
            style: TextStyle(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w700,
              backgroundColor: theme.colorScheme.primaryContainer.withValues(
                alpha: 0.55,
              ),
            ),
          ),
          if (idx + lowerQuery.length < snippet.length)
            TextSpan(text: snippet.substring(idx + lowerQuery.length)),
        ],
      ),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasQuery = _activeQuery.isNotEmpty;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 12, 8),
          child: Row(
            children: [
              Icon(
                Icons.manage_search_rounded,
                size: 20,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '跨会话离线搜索',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  hasQuery && !_isSearching
                      ? '${_hits.length} 条命中'
                      : '本地缓存 · 0 联网',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: TextField(
            controller: _queryCtrl,
            autofocus: true,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: '搜索历史消息、思考过程或工具摘要…',
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              isDense: true,
              suffixIcon: _queryCtrl.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清空',
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: _clearQuery,
                    ),
            ),
            onChanged: _handleQueryChanged,
            onSubmitted: _handleSubmitted,
          ),
        ),
        if (_isSearching)
          const LinearProgressIndicator(minHeight: 2)
        else
          const Divider(height: 1),
        Expanded(
          child: _buildBody(theme, hasQuery),
        ),
      ],
    );
  }

  Widget _buildBody(ThemeData theme, bool hasQuery) {
    if (!hasQuery) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.history_edu_rounded,
                size: 36,
                color: theme.colorScheme.outline,
              ),
              const SizedBox(height: 10),
              Text(
                '输入关键词检索跨会话本地历史',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 4),
              Text(
                '完全离线检索本机 SQLite 缓存，不消耗 Token 与网络流量',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    if (!_isSearching && _hits.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.search_off_rounded,
                size: 36,
                color: theme.colorScheme.outline,
              ),
              const SizedBox(height: 10),
              Text(
                '未找到匹配的本地缓存消息',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 4),
              Text(
                '请更换关键词，或先打开对应会话同步历史记录',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
      itemCount: _hits.length,
      separatorBuilder: (_, _) => const SizedBox(height: 6),
      itemBuilder: (context, index) {
        final hit = _hits[index];
        final accent = _roleColor(theme, hit.role);
        final timeStr = _formatTime(hit.createdAt);

        return Material(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => widget.onSelectHit(hit.sessionId, hit.messageId),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          _roleLabel(hit.role),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: accent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          hit.sessionTitle,
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (timeStr.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Text(
                          timeStr,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),
                  _buildHighlightedSnippet(theme, hit.snippet),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

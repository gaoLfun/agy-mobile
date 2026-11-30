import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/acp_models.dart';
import '../theme.dart';

/// 工作区只读文件预览弹窗：支持点选单行或起止行号区间生成 `@path:L10-L35` 精准引用与代码复制。
class WorkspaceFilePreviewSheet extends StatefulWidget {
  final WorkspaceFilePreview preview;
  final ValueChanged<String> onMention;

  const WorkspaceFilePreviewSheet({
    super.key,
    required this.preview,
    required this.onMention,
  });

  @override
  State<WorkspaceFilePreviewSheet> createState() =>
      _WorkspaceFilePreviewSheetState();
}

class _WorkspaceFilePreviewSheetState extends State<WorkspaceFilePreviewSheet> {
  late final List<String> _lines;
  int? _startLine;
  int? _endLine;

  @override
  void initState() {
    super.initState();
    _lines = widget.preview.content.isEmpty
        ? const ['']
        : widget.preview.content.split('\n');
  }

  /// 点击行号：首次选中起点，第二次点击扩展为区间，第三次点击重置为新起点。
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
    final height = (MediaQuery.sizeOf(context).height * 0.78).clamp(
      360.0,
      680.0,
    );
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
                    rangeText.isEmpty
                        ? widget.preview.path
                        : '${widget.preview.path}:$rangeText',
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
                    Clipboard.setData(
                      ClipboardData(text: widget.preview.content),
                    );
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
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    rangeText.isEmpty
                        ? '轻触任意行可勾选起止行号进行精准 @引用'
                        : '已选行范围：$rangeText（再点一行可扩展或重选）',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: rangeText.isEmpty
                          ? theme.colorScheme.onSurfaceVariant
                          : theme.colorScheme.primary,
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
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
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
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.tertiary,
                  ),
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
                final selected =
                    s != null && lineNum >= s && lineNum <= (_endLine ?? s);
                return InkWell(
                  onTap: () => _onTapLine(lineNum),
                  child: Container(
                    color: selected
                        ? theme.colorScheme.primaryContainer.withValues(
                            alpha: 0.48,
                          )
                        : null,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 2,
                    ),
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
                              color: selected
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.onSurfaceVariant
                                      .withValues(alpha: 0.65),
                              fontWeight: selected
                                  ? FontWeight.w700
                                  : FontWeight.normal,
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

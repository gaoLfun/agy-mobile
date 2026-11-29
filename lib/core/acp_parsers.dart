import 'acp_models.dart';

/// 从 ACP content 块提取纯文本。
String extractTextContent(dynamic content) {
  if (content is String) return content;
  if (content is Map<String, dynamic>) {
    if (content['type'] == 'text' && content['text'] is String) {
      return content['text'] as String;
    }
    if (content['text'] is String) return content['text'] as String;
  }
  return '';
}

/// 从 tool_call / tool_call_update 提取纯文本详情（跳过 diff 块以避免与结构化 Diff 重复）。
String? extractToolDetail(Map<String, dynamic> update) {
  final content = update['content'];
  if (content is List && content.isNotEmpty) {
    final parts = <String>[];
    for (final item in content) {
      if (item is Map<String, dynamic>) {
        if (item['type'] == 'diff') continue;
        final inner = item['content'];
        final t = extractTextContent(inner ?? item);
        if (t.isNotEmpty) parts.add(t);
      }
    }
    if (parts.isNotEmpty) {
      final joined = parts.join('\n');
      return joined.length > 400 ? '${joined.substring(0, 400)}…' : joined;
    }
  }
  return null;
}

/// 从 tool_call / tool_call_update 的 content 数组中解析 type == 'diff' 变更项，
/// 无结构化 diff 块时回退解析 rawInput 中的文件编辑参数。
List<FileDiffItem> extractToolFileDiffs(Map<String, dynamic> update) {
  final diffs = <FileDiffItem>[];
  final content = update['content'];
  if (content is List && content.isNotEmpty) {
    for (final item in content) {
      if (item is! Map<String, dynamic>) continue;
      if (item['type'] != 'diff') continue;
      final path = (item['path'] as String?)?.trim() ?? '';
      final oldText = item['oldText'] as String?;
      final newText = item['newText'] as String?;
      if (path.isEmpty && oldText == null && newText == null) continue;
      diffs.add(FileDiffItem(
        path: path,
        oldText: oldText,
        newText: newText,
      ));
    }
  }
  if (diffs.isNotEmpty) return diffs;

  final rawInput = update['rawInput'];
  if (rawInput is Map) {
    final path = _firstNonEmptyString(rawInput, const [
      'Path',
      'path',
      'file_path',
      'TargetFile',
    ]);
    final oldText = _firstStringOrNull(rawInput, const [
      'Target',
      'old_string',
      'oldText',
      'TargetContent',
    ]);
    final newText = _firstStringOrNull(rawInput, const [
      'Replacement',
      'new_string',
      'newText',
      'ReplacementContent',
      'Content',
      'content',
      'CodeContent',
    ]);
    if (oldText != null || newText != null) {
      diffs.add(FileDiffItem(
        path: path,
        oldText: oldText,
        newText: newText,
      ));
    }
  }
  return diffs;
}

String _firstNonEmptyString(Map raw, List<String> keys) {
  for (final k in keys) {
    final v = raw[k];
    if (v is String && v.trim().isNotEmpty) {
      return v.trim();
    }
  }
  return '';
}

String? _firstStringOrNull(Map raw, List<String> keys) {
  for (final k in keys) {
    final v = raw[k];
    if (v is String) return v;
  }
  return null;
}

/// 合并同一工具调用先后推送的文件 Diff（按 path 去重并保留最新内容）。
List<FileDiffItem> mergeFileDiffs(
  List<FileDiffItem> existing,
  List<FileDiffItem> incoming,
) {
  if (incoming.isEmpty) return existing;
  if (existing.isEmpty) return List.unmodifiable(incoming);
  final merged = List<FileDiffItem>.from(existing);
  for (final d in incoming) {
    final idx = d.path.isNotEmpty
        ? merged.indexWhere((e) => e.path == d.path)
        : -1;
    if (idx >= 0) {
      merged[idx] = d;
    } else {
      merged.add(d);
    }
  }
  return List.unmodifiable(merged);
}

String normalizeCwdPath(String raw) {
  var trimmed = raw.trim();
  if (trimmed.isEmpty) return '/root';
  while (trimmed.length > 1 && trimmed.endsWith('/')) {
    trimmed = trimmed.substring(0, trimmed.length - 1);
  }
  return trimmed;
}

String projectNameFromCwd(String cwd) {
  if (cwd == '/root') return '主目录 (/root)';
  if (cwd == '/') return '根目录 (/)';
  final idx = cwd.lastIndexOf('/');
  if (idx < 0 || idx == cwd.length - 1) return cwd;
  return cwd.substring(idx + 1);
}

/// 将活跃会话格式化为整洁 Markdown（含标题、目录、用户/AI 轮次、工具摘要）。
String formatSessionMarkdown({
  SessionSummary? session,
  required List<ChatMessage> messages,
}) {
  final title =
      (session != null && session.title.trim().isNotEmpty)
          ? session.title.trim()
          : '未命名会话';
  final buf = StringBuffer()..writeln('# $title')..writeln();
  if (session != null) {
    buf.writeln('- 工作目录：`${session.cwd}`');
    buf.writeln('- 更新时间：${session.updatedAt.toIso8601String()}');
    buf.writeln();
  }
  if (messages.isEmpty) {
    buf.writeln('暂无对话记录。');
    return buf.toString();
  }

  final toc = <String>[];
  final body = StringBuffer();
  var userTurn = 0;
  var assistantTurn = 0;

  for (var i = 0; i < messages.length; i++) {
    final msg = messages[i];
    final String heading;
    switch (msg.role) {
      case ChatRole.user:
        userTurn++;
        heading = '第 $userTurn 轮 · 用户';
        break;
      case ChatRole.assistant:
        assistantTurn++;
        heading = '第 $assistantTurn 轮 · 助手';
        break;
      case ChatRole.system:
        heading = '系统消息 #${i + 1}';
        break;
    }
    final preview = _previewLine(
      msg.text.isNotEmpty
          ? msg.text
          : (msg.toolCalls.isNotEmpty ? msg.toolCalls.first.title : '（空内容）'),
    );
    toc.add('- $heading：$preview');

    body.writeln('### $heading');
    body.writeln();
    if (msg.images.isNotEmpty) {
      body.writeln('> 附带图片：${msg.images.length} 张');
      body.writeln();
    }
    if (msg.thinking.trim().isNotEmpty) {
      body.writeln('<details>');
      body.writeln('<summary>思考过程</summary>');
      body.writeln();
      body.writeln(msg.thinking.trim());
      body.writeln();
      body.writeln('</details>');
      body.writeln();
    }
    if (msg.toolCalls.isNotEmpty) {
      body.writeln('**工具调用摘要：**');
      for (final tc in msg.toolCalls) {
        final diffSuffix =
            tc.fileDiffs.isNotEmpty ? '（变更 ${tc.fileDiffs.length} 个文件）' : '';
        body.writeln('- `[${tc.status}]` ${tc.title}$diffSuffix');
      }
      body.writeln();
    }
    if (msg.text.trim().isNotEmpty) {
      body.writeln(msg.text.trim());
      body.writeln();
    }
  }

  buf.writeln('## 目录');
  buf.writeln();
  for (final item in toc) {
    buf.writeln(item);
  }
  buf.writeln();
  buf.writeln('---');
  buf.writeln();
  buf.write(body.toString());
  return buf.toString();
}

String _previewLine(String raw) {
  final singleLine = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (singleLine.length <= 40) return singleLine;
  return '${singleLine.substring(0, 40)}…';
}

/// 从 user_message_chunk 的 content 中提取图片附件（兼容 session/load 历史回放）。
ChatImageAttachment? extractUserImageAttachment(dynamic content) {
  if (content is! Map<String, dynamic>) return null;
  if (content['type'] != 'image') return null;
  final data = (content['data'] as String?) ?? '';
  if (data.isEmpty) return null;
  final mime = (content['mimeType'] as String?) ?? 'image/jpeg';
  return ChatImageAttachment(mimeType: mime, base64Data: data);
}

/// 从 user_message_chunk 的 content 中提取 ACP resource 文件附件（兼容历史回放）。
ChatFileAttachment? extractUserFileAttachment(dynamic content) {
  if (content is! Map<String, dynamic>) return null;
  if (content['type'] != 'resource') return null;
  final res = content['resource'];
  if (res is! Map<String, dynamic>) return null;
  final uriStr = (res['uri'] as String?) ?? '';
  var name = 'file';
  if (uriStr.isNotEmpty) {
    final parsed = Uri.tryParse(uriStr);
    final segs = parsed?.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segs != null && segs.isNotEmpty) {
      name = Uri.decodeComponent(segs.last);
    } else {
      name = uriStr.split('/').last;
    }
  }
  final mime = (res['mimeType'] as String?) ?? 'application/octet-stream';
  final text = res['text'] as String?;
  final blob = res['blob'] as String?;
  final sizeBytes = text != null
      ? text.length
      : (blob != null ? (blob.length * 3) ~/ 4 : 0);
  return ChatFileAttachment(
    name: name,
    mimeType: mime,
    sizeBytes: sizeBytes,
    textContent: text,
    base64Data: blob,
  );
}

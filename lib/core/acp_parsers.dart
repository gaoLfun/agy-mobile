/// ACP 协议载荷纯函数解析器（内容提取、Diff 提取与统计、任务清单及 Elicitation 解析）。
library;

import 'dart:convert';
import 'dart:math' as math;

import 'acp_models.dart';

export 'acp_extra_parsers.dart';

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

String _truncateChars(String text, int maxChars) =>
    text.length > maxChars ? '${text.substring(0, maxChars)}…' : text;

/// 从 tool_call / tool_call_update 提取纯文本详情（跳过 diff 块以避免与结构化 Diff 重复）。
String? extractToolDetail(Map<String, dynamic> update, {int maxChars = 400}) {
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
      return _truncateChars(parts.join('\n'), maxChars);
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
    final path = _firstNonEmptyString(
      rawInput,
      const ['Path', 'path', 'file_path', 'TargetFile'],
    );
    final oldText = _firstStringOrNull(
      rawInput,
      const ['Target', 'old_string', 'oldText', 'TargetContent'],
    );
    final newText = _firstStringOrNull(rawInput, const [
      'Replacement', 'new_string', 'newText',
      'ReplacementContent', 'Content', 'content', 'CodeContent',
    ]);
    if (oldText != null || newText != null) {
      diffs.add(FileDiffItem(path: path, oldText: oldText, newText: newText));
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

String? _formatJsonSnippet(Object? raw, {int maxChars = 8000}) {
  if (raw == null) return null;
  if (raw is String) {
    final t = raw.trim();
    return t.isEmpty ? null : _truncateChars(t, maxChars);
  }
  try {
    final encoded = const JsonEncoder.withIndent('  ').convert(raw);
    return encoded.isEmpty ? null : _truncateChars(encoded, maxChars);
  } catch (_) {
    final text = raw.toString().trim();
    return text.isEmpty ? null : _truncateChars(text, maxChars);
  }
}

/// 从 ACP `tool_call` / `tool_call_update` 提取结构化工具详情（Shell/Read/Write/Search/MCP），
/// 同时保留最高 8000 字符完整输出与 rawInput/rawOutput JSON 供全屏抽屉展示。
ToolStructuredDetail? extractStructuredToolDetail(
  Map<String, dynamic> update, {
  ToolStructuredDetail? previous,
}) {
  final rawName = ((update['name'] as String?) ??
          (update['toolName'] as String?) ??
          '')
      .trim();
  final rawTitle = ((update['title'] as String?) ?? '').trim();
  final kind = ((update['kind'] as String?) ?? '').trim().toLowerCase();
  final rawInput = update['rawInput'];
  final rawOutput = update['rawOutput'];
  final inputMap = rawInput is Map ? rawInput : null;
  final outputMap = rawOutput is Map ? rawOutput : null;
  final rawInputJson = _formatJsonSnippet(rawInput) ?? previous?.rawInputJson;
  final rawOutputJson =
      _formatJsonSnippet(rawOutput) ?? previous?.rawOutputJson;

  final lowerName = rawName.toLowerCase();
  final lowerTitle = rawTitle.toLowerCase();
  final contentFullOut = extractToolDetail(update, maxChars: 8000);
  final contentShortOut = extractToolDetail(update);
  final rawOutString = rawOutput is String && rawOutput.trim().isNotEmpty
      ? rawOutput
      : (outputMap != null
          ? _firstStringOrNull(
              outputMap,
              const ['output', 'stdout', 'stderr', 'result', 'text'],
            )
          : null);
  final mergedFullOut = (contentFullOut != null && contentFullOut.isNotEmpty)
      ? contentFullOut
      : ((rawOutString != null && rawOutString.trim().isNotEmpty)
          ? _truncateChars(rawOutString, 8000)
          : previous?.fullOutput);
  final mergedShortOut =
      (contentShortOut != null && contentShortOut.isNotEmpty)
          ? contentShortOut
          : ((rawOutString != null && rawOutString.trim().isNotEmpty)
              ? _truncateChars(rawOutString, 600)
              : previous?.output);

  ToolStructuredDetail? matched;

  // 1) MCP 工具调用（mcp_<server>_<tool>）
  final mcpCandidate = lowerName.startsWith('mcp_')
      ? rawName
      : (lowerTitle.startsWith('mcp_') ? rawTitle : '');
  if (mcpCandidate.isNotEmpty) {
    final rest = mcpCandidate.substring(4);
    final sep = rest.indexOf('_');
    final server = sep > 0 ? rest.substring(0, sep) : 'mcp';
    final tool = sep > 0 && sep + 1 < rest.length ? rest.substring(sep + 1) : rest;
    matched = ToolStructuredDetail(
      type: ToolDetailType.mcp,
      mcpServer: server,
      mcpTool: tool,
    );
  }

  // 2) Shell 命令执行（run_command / execute）
  final cmd = inputMap != null
      ? _firstNonEmptyString(inputMap, const ['CommandLine', 'command', 'cmd'])
      : '';
  if (matched == null &&
      (lowerName == 'run_command' ||
          kind == 'execute' ||
          cmd.isNotEmpty ||
          previous?.type == ToolDetailType.shell)) {
    int? exitCode = previous?.exitCode;
    if (outputMap != null) {
      final ec = outputMap['exit_code'] ?? outputMap['exitCode'];
      if (ec is num) exitCode = ec.toInt();
    }
    final finalCmd = cmd.isNotEmpty ? cmd : previous?.command;
    if (finalCmd != null && finalCmd.isNotEmpty) {
      matched = ToolStructuredDetail(
        type: ToolDetailType.shell,
        command: finalCmd,
        exitCode: exitCode,
      );
    }
  }

  // 3) 网页搜索（search_web）
  final query = inputMap != null
      ? _firstNonEmptyString(inputMap, const ['query', 'Query', 'search_query'])
      : '';
  if (matched == null &&
      (lowerName == 'search_web' ||
          (kind == 'search' && query.isNotEmpty) ||
          (previous?.type == ToolDetailType.search && query.isEmpty))) {
    final finalQuery = query.isNotEmpty ? query : previous?.query;
    if (finalQuery != null && finalQuery.isNotEmpty) {
      matched = ToolStructuredDetail(type: ToolDetailType.search, query: finalQuery);
    }
  }

  // 4) 文件写入/编辑（write_file / edit_file / replace_file_content）
  if (matched == null &&
      (lowerName == 'write_file' ||
          lowerName == 'edit_file' ||
          lowerName == 'replace_file_content' ||
          lowerName == 'multi_replace_file_content' ||
          kind == 'edit' ||
          previous?.type == ToolDetailType.write)) {
    final path = inputMap != null
        ? _firstNonEmptyString(
            inputMap,
            const ['Path', 'path', 'file_path', 'TargetFile'],
          )
        : '';
    final finalPath = path.isNotEmpty ? path : previous?.filePath;
    if (finalPath != null && finalPath.isNotEmpty) {
      matched = ToolStructuredDetail(type: ToolDetailType.write, filePath: finalPath);
    }
  }

  // 5) 文件读取（read_file / kind == read）
  if (matched == null &&
      (lowerName == 'read_file' ||
          kind == 'read' ||
          previous?.type == ToolDetailType.read)) {
    String path = inputMap != null
        ? _firstNonEmptyString(inputMap, const ['Path', 'path', 'file_path'])
        : '';
    if (path.isEmpty) {
      final locs = update['locations'];
      if (locs is List && locs.isNotEmpty) {
        final first = locs.first;
        if (first is String) {
          path = first.trim();
        } else if (first is Map && first['path'] is String) {
          path = (first['path'] as String).trim();
        }
      }
    }
    final startLine = _firstIntOrNull(inputMap, const ['StartLine', 'startLine', 'offset']) ??
        previous?.startLine;
    final endLine = _firstIntOrNull(inputMap, const ['EndLine', 'endLine']) ??
        previous?.endLine;
    final finalPath = path.isNotEmpty ? path : previous?.filePath;
    if (finalPath != null && finalPath.isNotEmpty) {
      matched = ToolStructuredDetail(
        type: ToolDetailType.read,
        filePath: finalPath,
        startLine: startLine,
        endLine: endLine,
      );
    }
  }

  if (matched == null) return previous;
  return ToolStructuredDetail(
    type: matched.type,
    command: matched.command,
    exitCode: matched.exitCode,
    filePath: matched.filePath,
    startLine: matched.startLine,
    endLine: matched.endLine,
    query: matched.query,
    mcpServer: matched.mcpServer,
    mcpTool: matched.mcpTool,
    output: mergedShortOut,
    fullOutput: mergedFullOut,
    rawInputJson: rawInputJson,
    rawOutputJson: rawOutputJson,
  );
}

int? _firstIntOrNull(Map? raw, List<String> keys) {
  if (raw == null) return null;
  for (final k in keys) {
    final v = raw[k];
    if (v is num) return v.toInt();
  }
  return null;
}

/// 解析 ACP `session/update` 的 `plan` 通知为步骤清单。
List<PlanStepItem> parsePlanSteps(Map<String, dynamic> update) {
  final raw = update['entries'] ?? update['steps'] ?? update['plan'];
  if (raw is! List) return const [];
  final out = <PlanStepItem>[];
  for (final item in raw) {
    if (item is! Map<String, dynamic>) continue;
    final content = ((item['content'] as String?) ??
            (item['title'] as String?) ??
            '')
        .trim();
    if (content.isEmpty) continue;
    final status =
        ((item['status'] as String?) ?? 'pending').trim().toLowerCase();
    final priority =
        ((item['priority'] as String?) ?? 'medium').trim().toLowerCase();
    out.add(PlanStepItem(content: content, status: status, priority: priority));
  }
  return List.unmodifiable(out);
}

/// 解析 ACP `elicitation/create` 请求（支持 `form` 表单问答与 `url` 外部浏览器授权双模式）。
ElicitationRequestItem parseElicitationRequest(
  Object rpcId,
  Map<String, dynamic> params,
) {
  final sessionId = (params['sessionId'] as String?) ?? '';
  final rawMode = ((params['mode'] as String?) ?? 'form').trim().toLowerCase();
  final mode = rawMode.isEmpty ? 'form' : rawMode;
  final rawUrl = (params['url'] as String?)?.trim();
  final url = (rawUrl != null && rawUrl.isNotEmpty) ? rawUrl : null;
  final fallbackMsg = mode == 'url' ? '请在外部浏览器中完成确认' : '请回答以下问题';
  final message = ((params['message'] as String?) ??
          (params['title'] as String?) ??
          fallbackMsg)
      .trim();
  final schema = params['requestedSchema'] ?? params['schema'];
  final fields = <ElicitationField>[];

  if (mode != 'url' && schema is Map<String, dynamic>) {
    final props = schema['properties'];
    final reqList = schema['required'];
    final requiredKeys = reqList is List
        ? reqList.whereType<String>().toSet()
        : const <String>{};

    if (props is Map<String, dynamic>) {
      // 识别 `<key>_other` 伴随文本字段，与主选项合并展示
      final otherPairedKeys = <String>{};
      for (final k in props.keys) {
        if (k.endsWith('_other')) {
          final base = k.substring(0, k.length - '_other'.length);
          if (props.containsKey(base)) {
            otherPairedKeys.add(k);
          }
        }
      }

      for (final entry in props.entries) {
        if (otherPairedKeys.contains(entry.key)) continue;
        final prop = entry.value;
        if (prop is! Map<String, dynamic>) continue;
        final key = entry.key;
        final title = ((prop['title'] as String?) ?? key).trim();
        final desc = ((prop['description'] as String?) ?? '').trim();
        final isReq = requiredKeys.contains(key);
        final otherKey = props.containsKey('${key}_other') ? '${key}_other' : null;
        final rawType = (prop['type'] as String?) ?? 'string';
        final defaultVal = prop['default']?.toString();

        if (rawType == 'boolean') {
          fields.add(ElicitationField(
            key: key,
            title: title,
            description: desc,
            type: ElicitationFieldType.boolean,
            required: isReq,
            defaultValue: defaultVal,
          ));
          continue;
        }

        if (rawType == 'array') {
          final items = prop['items'];
          final opts = items is Map<String, dynamic>
              ? _extractChoiceOptions(items)
              : const <ElicitationOption>[];
          if (opts.isNotEmpty) {
            fields.add(ElicitationField(
              key: key,
              title: title,
              description: desc,
              type: ElicitationFieldType.multiChoice,
              required: isReq,
              options: opts,
              otherKey: otherKey,
              otherSentinel: _findOtherSentinel(opts, otherKey),
            ));
            continue;
          }
        }

        final choiceOpts = _extractChoiceOptions(prop);
        if (choiceOpts.isNotEmpty) {
          fields.add(ElicitationField(
            key: key,
            title: title,
            description: desc,
            type: ElicitationFieldType.singleChoice,
            required: isReq,
            options: choiceOpts,
            otherKey: otherKey,
            otherSentinel: _findOtherSentinel(choiceOpts, otherKey),
            defaultValue: defaultVal,
          ));
        } else {
          fields.add(ElicitationField(
            key: key,
            title: title,
            description: desc,
            type: ElicitationFieldType.text,
            required: isReq,
            defaultValue: defaultVal,
          ));
        }
      }
    }
  }

  return ElicitationRequestItem(
    rpcId: rpcId,
    sessionId: sessionId,
    message: message.isEmpty ? fallbackMsg : message,
    fields: List.unmodifiable(fields),
    mode: mode,
    url: url,
  );
}

List<ElicitationOption> _extractChoiceOptions(Map<String, dynamic> prop) {
  final rawUnion = prop['oneOf'] ?? prop['anyOf'];
  if (rawUnion is List && rawUnion.isNotEmpty) {
    final out = <ElicitationOption>[];
    for (final item in rawUnion) {
      if (item is! Map<String, dynamic>) continue;
      final val = item['const']?.toString() ?? '';
      if (val.isEmpty) continue;
      final label = ((item['title'] as String?) ?? val).trim();
      final desc = ((item['description'] as String?) ?? '').trim();
      out.add(ElicitationOption(value: val, label: label, description: desc));
    }
    if (out.isNotEmpty) return List.unmodifiable(out);
  }
  final rawEnum = prop['enum'];
  if (rawEnum is List && rawEnum.isNotEmpty) {
    final names = prop['enumNames'] is List ? prop['enumNames'] as List : null;
    final out = <ElicitationOption>[];
    for (var i = 0; i < rawEnum.length; i++) {
      final val = rawEnum[i]?.toString() ?? '';
      if (val.isEmpty) continue;
      final label = (names != null && i < names.length && names[i] is String)
          ? (names[i] as String).trim()
          : val;
      out.add(ElicitationOption(value: val, label: label.isEmpty ? val : label));
    }
    if (out.isNotEmpty) return List.unmodifiable(out);
  }
  return const [];
}

String? _findOtherSentinel(List<ElicitationOption> opts, String? otherKey) {
  if (otherKey == null) return null;
  for (final o in opts) {
    if (o.value.toLowerCase() == 'other') return o.value;
  }
  return null;
}

List<String> _splitDiffLines(String? text) {
  if (text == null || text.isEmpty) return const [];
  var norm = text.replaceAll('\r\n', '\n');
  if (norm.endsWith('\n')) {
    norm = norm.substring(0, norm.length - 1);
  }
  return norm.isEmpty ? const [] : norm.split('\n');
}

/// 计算单段文本变更的新增与删除行数（先剥离公共前后缀，中小片段用 LCS 精确统计）。
DiffStat computeDiffStat(String? oldText, String? newText) {
  if (oldText == newText) return const DiffStat();
  final oldLines = _splitDiffLines(oldText);
  final newLines = _splitDiffLines(newText);
  if (oldLines.isEmpty) return DiffStat(added: newLines.length);
  if (newLines.isEmpty) return DiffStat(removed: oldLines.length);

  var prefix = 0;
  final minLen = math.min(oldLines.length, newLines.length);
  while (prefix < minLen && oldLines[prefix] == newLines[prefix]) {
    prefix++;
  }
  var suffix = 0;
  while (suffix < minLen - prefix &&
      oldLines[oldLines.length - 1 - suffix] ==
          newLines[newLines.length - 1 - suffix]) {
    suffix++;
  }
  final m = oldLines.length - prefix - suffix;
  final n = newLines.length - prefix - suffix;
  if (m == 0 && n == 0) return const DiffStat();
  if (m == 0) return DiffStat(added: n);
  if (n == 0) return DiffStat(removed: m);

  if (m * n <= 160000) {
    var prev = List<int>.filled(n + 1, 0);
    var curr = List<int>.filled(n + 1, 0);
    for (var i = 0; i < m; i++) {
      final a = oldLines[prefix + i];
      for (var j = 0; j < n; j++) {
        curr[j + 1] = a == newLines[prefix + j]
            ? prev[j] + 1
            : math.max(prev[j + 1], curr[j]);
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
      curr.fillRange(0, n + 1, 0);
    }
    final lcs = prev[n];
    return DiffStat(added: n - lcs, removed: m - lcs);
  }

  // 超大文件变更退化为行频次差统计，保证移动端 O(N) 响应不卡顿
  final freq = <String, int>{};
  for (var i = 0; i < m; i++) {
    final line = oldLines[prefix + i];
    freq[line] = (freq[line] ?? 0) + 1;
  }
  var kept = 0;
  for (var j = 0; j < n; j++) {
    final line = newLines[prefix + j];
    final left = freq[line] ?? 0;
    if (left > 0) {
      freq[line] = left - 1;
      kept++;
    }
  }
  return DiffStat(added: n - kept, removed: m - kept);
}

/// 汇总多个文件 Diff 的总增删行数。
DiffStat aggregateDiffStat(List<FileDiffItem> diffs) {
  var added = 0;
  var removed = 0;
  for (final d in diffs) {
    final stat = computeDiffStat(d.oldText, d.newText);
    added += stat.added;
    removed += stat.removed;
  }
  return DiffStat(added: added, removed: removed);
}

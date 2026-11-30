/// ACP 扩展解析与格式化纯函数：会话 Markdown 导出、友好连接错误映射及
/// ACP 2025-2026 斜杠命令提示与快捷建议解析。
library;

import 'acp_models.dart';

/// 解析 ACP `available_commands_update` 中的斜杠命令列表（兼容 `input.hint` 与 `inputHint`）。
List<SlashCommandOption> parseAvailableCommands(Object? rawCommands) {
  if (rawCommands is! List || rawCommands.isEmpty) return const [];
  final parsed = <SlashCommandOption>[];
  for (final item in rawCommands) {
    if (item is! Map) continue;
    final name = (item['name'] as String?)?.trim() ?? '';
    if (name.isEmpty) continue;
    final description = (item['description'] as String?) ?? '';
    String? inputHint;
    final rawInput = item['input'];
    if (rawInput is Map) {
      final hint = (rawInput['hint'] as String?)?.trim();
      if (hint != null && hint.isNotEmpty) {
        inputHint = hint;
      }
    }
    if (inputHint == null) {
      final directHint = (item['inputHint'] as String?)?.trim();
      if (directHint != null && directHint.isNotEmpty) {
        inputHint = directHint;
      }
    }
    final isBuiltIn =
        item['isBuiltIn'] is bool ? item['isBuiltIn'] as bool : null;
    parsed.add(SlashCommandOption(
      name: name,
      description: description,
      isBuiltIn: isBuiltIn,
      inputHint: inputHint,
    ));
  }
  return List.unmodifiable(parsed);
}

/// 从 `available_commands_update` 事件载荷中解析斜杠命令列表。
List<SlashCommandOption> parseAvailableCommandsUpdate(
  Map<String, dynamic> update,
) =>
    parseAvailableCommands(update['availableCommands']);

/// 解析 ACP 2025-2026 快捷建议提示词列表（兼容 `label`/`title` 与 `prompt`/`text`）。
List<PromptSuggestionItem> parsePromptSuggestions(Object? rawSuggestions) {
  if (rawSuggestions is! List || rawSuggestions.isEmpty) return const [];
  final out = <PromptSuggestionItem>[];
  for (final item in rawSuggestions) {
    if (item is! Map) continue;
    final prompt = ((item['prompt'] as String?) ??
            (item['text'] as String?) ??
            '')
        .trim();
    if (prompt.isEmpty) continue;
    final label = ((item['label'] as String?) ??
            (item['title'] as String?) ??
            prompt)
        .trim();
    out.add(PromptSuggestionItem(label: label, prompt: prompt));
  }
  return List.unmodifiable(out);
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

const _friendlyConnErrorTable = <({
  List<String> keys,
  String title,
  String detail,
  String suggestion,
})>[
  (
    keys: ['401', 'unauthorized', 'invalid token', 'forbidden', '403', '鉴权', '认证失败'],
    title: 'Token 鉴权失败（401）',
    detail: '服务端拒绝了当前连接凭证，可能是 Bearer Token 不匹配或已更换。',
    suggestion: '请前往「设置」重新核对并填入服务端配置的访问 Token 后重连。',
  ),
  (
    keys: ['bridge_restarted', 'restarting', '重启中', '正在重启', '503', 'service unavailable'],
    title: '运行时重启中',
    detail: '服务端桥接进程或 Agent 运行时正在重新初始化，连接将在就绪后恢复。',
    suggestion: '请稍等 3~5 秒后点击重试，进行中的会话历史会自动对齐同步。',
  ),
  (
    keys: [
      'connection refused', 'econnrefused', 'was not upgraded',
      'not upgraded to websocket', '502', '504', 'bad gateway', '桥接', '连接已关闭',
    ],
    title: '桥接服务离线或端口未监听',
    detail: '目标主机网络可达，但桥接端口拒绝连接或未返回 WebSocket 握手响应。',
    suggestion: '请在主机确认 ACP 桥接服务正在运行，并核对端口号与 ws/wss 协议配置。',
  ),
  (
    keys: [
      'tailscale', 'timed out', 'timeout', 'failed host lookup',
      'no route to host', 'network is unreachable', 'enetunreach', 'ehostunreach',
      'socketexception', 'connection reset', '网络不可达', '超时',
    ],
    title: 'Tailscale 或网络不可达',
    detail: '当前设备无法抵达目标服务器地址，可能是私网隧道未开启或当前网络受限。',
    suggestion: '请检查手机端 Tailscale 开关与 VPN 连接状态，并确认服务器在线且地址无误。',
  ),
];

/// 将底层连接错误解析为用户友好的标题、原因说明与排查建议。
({String title, String detail, String suggestion}) parseFriendlyConnectionError(
  String rawError,
) {
  final lower = rawError.toLowerCase();
  for (final rule in _friendlyConnErrorTable) {
    if (rule.keys.any(lower.contains)) {
      return (title: rule.title, detail: rule.detail, suggestion: rule.suggestion);
    }
  }
  final detail = rawError.trim();
  return (
    title: '连接异常',
    detail: detail.isEmpty ? '建立或维持服务器连接时发生未知异常。' : detail,
    suggestion: '请检查网络与服务器配置后点击重试，或在诊断日志中查看原始报错。',
  );
}

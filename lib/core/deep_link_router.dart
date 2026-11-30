/// 统一深链路由器，支持解析 `agy://connect` 服务器导入与 `agy://session/<sessionId>` 会话直达链接。
library;

import 'acp_models.dart';

/// 深链支持的路由动作类型。
enum DeepLinkAction {
  /// 导入或切换服务器档案（`agy://connect?...`）。
  connect,

  /// 跳转打开指定会话（`agy://session/<sessionId>?host=...`）。
  openSession,
}

/// 统一深链解析结果。
class ParsedDeepLink {
  final DeepLinkAction action;

  /// connect 动作解析出的服务器档案配置。
  final ServerProfile? serverProfile;

  /// connect 动作附带的鉴权 Token（仅内存传递，不落盘或打印日志）。
  final String? token;

  /// openSession 动作的目标会话 ID。
  final String? sessionId;

  /// 目标主机标识（connect 取自配置 host，openSession 取自可选 ?host= 查询参数）。
  final String? host;

  const ParsedDeepLink.connect({
    required ServerProfile profile,
    this.token,
  })  : action = DeepLinkAction.connect,
        serverProfile = profile,
        sessionId = null,
        host = null;

  const ParsedDeepLink.openSession({
    required String this.sessionId,
    this.host,
  })  : action = DeepLinkAction.openSession,
        serverProfile = null,
        token = null;
}

/// 统一深链解析入口，兼容大小写 scheme 与可选主机/路径格式。
class DeepLinkRouter {
  const DeepLinkRouter._();

  /// 解析 `agy://` 深链字符串；非法格式或未知动作返回 null。
  static ParsedDeepLink? parse(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final uri = Uri.tryParse(text);
    if (uri == null || uri.scheme.toLowerCase() != 'agy') return null;

    final route = uri.host.trim().toLowerCase();
    final segments = uri.pathSegments
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    if (route == 'connect' ||
        (route.isEmpty &&
            segments.isNotEmpty &&
            segments.first.toLowerCase() == 'connect')) {
      final bundle = parseServerImportLink(text);
      if (bundle == null) return null;
      final explicitId =
          (uri.queryParameters['id'] ?? uri.queryParameters['serverId'] ?? '')
              .trim();
      final profileId = explicitId.isNotEmpty
          ? explicitId
          : 'srv_${bundle.config.normalizedHost}';
      return ParsedDeepLink.connect(
        profile: ServerProfile(id: profileId, config: bundle.config),
        token: bundle.token,
      );
    }

    if (route == 'session' ||
        (route.isEmpty &&
            segments.length >= 2 &&
            segments.first.toLowerCase() == 'session')) {
      final sid = route == 'session'
          ? (segments.isNotEmpty
              ? segments.first
              : (uri.queryParameters['sessionId'] ??
                      uri.queryParameters['id'] ??
                      '')
                  .trim())
          : segments[1];
      if (sid.isEmpty) return null;
      final rawHost = (uri.queryParameters['host'] ?? '').trim();
      return ParsedDeepLink.openSession(
        sessionId: sid,
        host: rawHost.isEmpty ? null : rawHost,
      );
    }

    return null;
  }

  /// 构造会话直达深链（`agy://session/<sessionId>?host=...`）。
  static String buildSessionLink(String sessionId, {String? host}) {
    final sid = sessionId.trim();
    final cleanHost = host?.trim() ?? '';
    return Uri(
      scheme: 'agy',
      host: 'session',
      pathSegments: [sid],
      queryParameters: cleanHost.isEmpty ? null : {'host': cleanHost},
    ).toString();
  }
}

/// 便捷顶层解析函数，等价于 [DeepLinkRouter.parse]。
ParsedDeepLink? parseDeepLink(String raw) => DeepLinkRouter.parse(raw);

/// 根据深链中的 `host` 参数在已配置服务器档案中查找匹配项（忽略协议头与尾随斜杠）。
ServerProfile? matchServerProfileByHost(
  List<ServerProfile> profiles,
  String? host,
) {
  final target = ServerConfig(host: host ?? '').normalizedHost.toLowerCase();
  if (target.isEmpty) return null;
  for (final p in profiles) {
    if (p.config.normalizedHost.toLowerCase() == target) {
      return p;
    }
  }
  return null;
}

/// 判断连接异常文本是否属于 HTTP 401/403 鉴权失败（触发后应暂停自动重连）。
bool isAuthFailureMessage(String raw) {
  final lower = raw.toLowerCase();
  return lower.contains('401') ||
      lower.contains('403') ||
      lower.contains('unauthorized') ||
      lower.contains('forbidden') ||
      lower.contains('invalid token') ||
      lower.contains('鉴权失败') ||
      lower.contains('认证失败');
}

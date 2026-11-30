/**
 * WebSocket 安全防护与心跳保活模块。
 *
 * 职责：
 * 1) 提供基于 Ping/Pong 的心跳保活定时器（默认 18000ms，支持 WS_PING_INTERVAL_MS 配置），
 *    及时终止无响应的僵尸连接；
 * 2) 校验 HTTP Upgrade 请求的 Origin（默认放行无 Origin 的原生客户端，拦截未知浏览器源，
 *    支持 ALLOWED_ORIGINS 逗号分隔白名单）；
 * 3) 提供单 IP 滑动窗口 401 限流（60 秒内超过 15 次失败后返回 429 Too Many Requests + Retry-After）；
 * 4) 统一执行路径放行（/ 与 /acp）及恒定时间 Bearer 令牌校验。
 */
import crypto from 'node:crypto';

export const DEFAULT_HEARTBEAT_INTERVAL_MS = 18000;
export const DEFAULT_AUTH_WINDOW_MS = 60 * 1000;
export const DEFAULT_AUTH_MAX_FAILURES = 15;
export const DEFAULT_ALLOWED_WS_PATHS = Object.freeze(['/', '/acp']);

function normalizeOriginValue(raw) {
  const text = String(raw || '').trim();
  if (!text) return '';
  if (text === 'null') return 'null';
  try {
    return new URL(text).origin.toLowerCase();
  } catch {
    // 非标准 Origin 字符串按去尾斜杠的小写原值处理
    return text.replace(/\/+$/, '').toLowerCase();
  }
}

/**
 * 解析逗号分隔的允许 Origin 白名单。
 */
export function parseAllowedOrigins(raw = process.env.ALLOWED_ORIGINS) {
  const set = new Set();
  if (typeof raw !== 'string' || !raw.trim()) {
    return set;
  }
  for (const part of raw.split(',')) {
    const norm = normalizeOriginValue(part);
    if (norm) set.add(norm);
  }
  return set;
}

/**
 * 校验 WebSocket 握手 Origin：无 Origin 头默认放行（原生客户端），有 Origin 头须命中白名单。
 */
export function isOriginAllowed(originHeader, allowedOrigins) {
  const raw = Array.isArray(originHeader) ? originHeader[0] : originHeader;
  if (typeof raw !== 'string' || !raw.trim()) {
    return true;
  }
  const normalized = normalizeOriginValue(raw);
  if (!normalized) return true;
  const allowSet =
    allowedOrigins instanceof Set
      ? allowedOrigins
      : Array.isArray(allowedOrigins)
        ? new Set(allowedOrigins.map((item) => normalizeOriginValue(item)).filter(Boolean))
        : parseAllowedOrigins(typeof allowedOrigins === 'string' ? allowedOrigins : '');
  return allowSet.has(normalized);
}

/**
 * 使用恒定时间比较校验 Authorization: Bearer <token>。
 */
export function isBearerAuthorized(authHeader, expectedTokenBuf) {
  const raw = Array.isArray(authHeader) ? authHeader[0] : authHeader;
  if (typeof raw !== 'string' || !Buffer.isBuffer(expectedTokenBuf) || expectedTokenBuf.length === 0) {
    return false;
  }
  const match = raw.match(/^Bearer\s+(.+)$/i);
  if (!match) return false;
  const actual = Buffer.from(match[1].trim(), 'utf8');
  return actual.length === expectedTokenBuf.length && crypto.timingSafeEqual(actual, expectedTokenBuf);
}

/**
 * 解析客户端真实源 IP，用于单 IP 鉴权失败限流统计。
 */
export function extractClientIp(req) {
  const addr = req?.socket?.remoteAddress;
  return typeof addr === 'string' && addr.trim() ? addr.trim() : 'unknown';
}

/**
 * 创建单 IP 滑动窗口 401 鉴权失败限流器。
 * 默认 60 秒窗口内累计失败达到 15 次后，后续请求立即触发 429 拦截。
 */
export function createAuthRateLimiter({
  windowMs = DEFAULT_AUTH_WINDOW_MS,
  maxFailures = DEFAULT_AUTH_MAX_FAILURES,
  nowFn = Date.now,
} = {}) {
  const records = new Map();

  function pruneIp(ip, now) {
    const list = records.get(ip);
    if (!list || list.length === 0) return [];
    const cutoff = now - windowMs;
    let firstValid = 0;
    while (firstValid < list.length && list[firstValid] <= cutoff) {
      firstValid += 1;
    }
    if (firstValid >= list.length) {
      records.delete(ip);
      return [];
    }
    if (firstValid > 0) {
      list.splice(0, firstValid);
    }
    return list;
  }

  function sweepExpired(now) {
    for (const key of Array.from(records.keys())) {
      pruneIp(key, now);
    }
  }

  return {
    check(ip) {
      const now = nowFn();
      const key = String(ip || 'unknown');
      const list = pruneIp(key, now);
      const limited = list.length >= maxFailures;
      const retryAfterSec = limited
        ? Math.max(1, Math.ceil((list[0] + windowMs - now) / 1000))
        : 0;
      return {
        limited,
        count: list.length,
        remaining: Math.max(0, maxFailures - list.length),
        retryAfterSec,
      };
    },
    recordFailure(ip) {
      const now = nowFn();
      const key = String(ip || 'unknown');
      if (records.size > 1000 && !records.has(key)) {
        sweepExpired(now);
      }
      const list = pruneIp(key, now);
      list.push(now);
      records.set(key, list);
      const limited = list.length > maxFailures;
      const retryAfterSec = list.length > 0
        ? Math.max(1, Math.ceil((list[0] + windowMs - now) / 1000))
        : 1;
      return {
        limited,
        count: list.length,
        retryAfterSec,
      };
    },
    reset(ip) {
      if (ip === undefined) {
        records.clear();
      } else {
        records.delete(String(ip || 'unknown'));
      }
    },
  };
}

/**
 * 启动 WebSocketServer 心跳保活，周期性发送 Ping 并强杀未按期回 Pong 的死连接。
 */
export function startHeartbeat(wss, { intervalMs } = {}) {
  const envMs = Number(process.env.WS_PING_INTERVAL_MS);
  const resolvedMs =
    typeof intervalMs === 'number' && Number.isFinite(intervalMs) && intervalMs > 0
      ? intervalMs
      : Number.isFinite(envMs) && envMs > 0
        ? envMs
        : DEFAULT_HEARTBEAT_INTERVAL_MS;

  const aliveMap = new WeakMap();
  const tracked = new WeakSet();

  function trackSocket(ws) {
    if (!ws || typeof ws !== 'object' || tracked.has(ws)) return;
    tracked.add(ws);
    aliveMap.set(ws, true);
    if (typeof ws.on === 'function') {
      ws.on('pong', () => {
        aliveMap.set(ws, true);
      });
    }
  }

  const onConnection = (ws) => {
    trackSocket(ws);
  };

  if (typeof wss?.on === 'function') {
    wss.on('connection', onConnection);
  }
  if (wss?.clients) {
    for (const ws of wss.clients) {
      trackSocket(ws);
    }
  }

  const timer = setInterval(() => {
    if (!wss?.clients) return;
    for (const ws of wss.clients) {
      if (!ws || (ws.readyState !== undefined && ws.readyState !== 1)) {
        continue;
      }
      if (!tracked.has(ws)) {
        trackSocket(ws);
      }
      if (aliveMap.get(ws) === false) {
        try {
          if (typeof ws.terminate === 'function') {
            ws.terminate();
          } else if (typeof ws.close === 'function') {
            ws.close(1001, 'heartbeat timeout');
          }
        } catch (err) {
          console.warn(`[ws_guard] 终止失活连接失败: ${err.message}`);
        }
        continue;
      }
      aliveMap.set(ws, false);
      try {
        if (typeof ws.ping === 'function') {
          ws.ping();
        }
      } catch (err) {
        console.warn(`[ws_guard] 发送心跳 ping 失败: ${err.message}`);
      }
    }
  }, resolvedMs);
  timer.unref?.();

  return {
    intervalMs: resolvedMs,
    timer,
    stop() {
      clearInterval(timer);
      if (typeof wss?.off === 'function') {
        wss.off('connection', onConnection);
      } else if (typeof wss?.removeListener === 'function') {
        wss.removeListener('connection', onConnection);
      }
    },
  };
}

/**
 * 统一判定 WebSocket Upgrade 请求是否允许接入（路径 -> Origin -> 限流 -> Bearer 鉴权）。
 */
export function authorizeUpgradeRequest(
  req,
  {
    expectedToken,
    allowedOrigins = parseAllowedOrigins(),
    rateLimiter,
    allowedPaths = DEFAULT_ALLOWED_WS_PATHS,
  },
) {
  let pathname = '/';
  try {
    pathname = new URL(req?.url || '/', 'http://localhost').pathname;
  } catch {
    // 非法 URL 路径按未匹配路由拒绝
    return { ok: false, statusCode: 404, statusText: 'Not Found', headers: {} };
  }

  if (!allowedPaths.includes(pathname)) {
    return { ok: false, statusCode: 404, statusText: 'Not Found', headers: {} };
  }

  if (!isOriginAllowed(req?.headers?.origin, allowedOrigins)) {
    return { ok: false, statusCode: 403, statusText: 'Forbidden', headers: {} };
  }

  const clientIp = extractClientIp(req);
  if (rateLimiter) {
    const limitStatus = rateLimiter.check(clientIp);
    if (limitStatus.limited) {
      return {
        ok: false,
        statusCode: 429,
        statusText: 'Too Many Requests',
        headers: { 'Retry-After': String(limitStatus.retryAfterSec) },
      };
    }
  }

  if (!isBearerAuthorized(req?.headers?.authorization, expectedToken)) {
    if (rateLimiter) {
      rateLimiter.recordFailure(clientIp);
    }
    return { ok: false, statusCode: 401, statusText: 'Unauthorized', headers: {} };
  }

  return { ok: true, pathname, clientIp };
}

/**
 * 构造原生 HTTP socket 拒绝响应报文。
 */
export function formatHttpRejection({ statusCode, statusText, headers = {} }) {
  const lines = [`HTTP/1.1 ${statusCode} ${statusText}`];
  for (const [k, v] of Object.entries(headers)) {
    lines.push(`${k}: ${v}`);
  }
  lines.push('Connection: close', 'Content-Length: 0', '', '');
  return lines.join('\r\n');
}

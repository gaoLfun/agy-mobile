/**
 * 离线任务完成与审批等待提醒分发模块。
 *
 * 职责：持久化客户端提醒偏好，并在客户端断连（含后台静默）或满足时长阈值时按需触发外部通知。
 * 支持通道：
 * 1) AGY_NOTIFY_CMD 外部可执行脚本（10s 超时保护）；
 * 2) 原生 fetch 推送（8s 超时 AbortController，0 第三方依赖，默认全部关闭）：
 *    - Bark（AGY_BARK_URL）
 *    - ntfy（AGY_NTFY_URL + 可选 AGY_NTFY_TOKEN）
 *    - 通用 Webhook（AGY_WEBHOOK_URL）
 */
import fs from 'node:fs';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
export const NOTIFY_CONFIG_PATH =
  (process.env.NOTIFY_CONFIG_PATH || '').trim() || path.join(__dirname, 'notify_config.json');
const NOTIFY_CMD = (process.env.AGY_NOTIFY_CMD || '').trim();
const NOTIFY_TIMEOUT_MS = 10000;
const HTTP_NOTIFY_TIMEOUT_MS = 8000;

export const DEFAULT_NOTIFY_CONFIG = Object.freeze({
  enabled: true,
  minDurationSec: 15,
  onlyWhenDisconnected: true,
});

function sanitizeConfig(raw) {
  const src = raw && typeof raw === 'object' ? raw : {};
  return {
    enabled: typeof src.enabled === 'boolean' ? src.enabled : DEFAULT_NOTIFY_CONFIG.enabled,
    minDurationSec:
      typeof src.minDurationSec === 'number' && Number.isFinite(src.minDurationSec) && src.minDurationSec >= 0
        ? src.minDurationSec
        : DEFAULT_NOTIFY_CONFIG.minDurationSec,
    onlyWhenDisconnected:
      typeof src.onlyWhenDisconnected === 'boolean'
        ? src.onlyWhenDisconnected
        : DEFAULT_NOTIFY_CONFIG.onlyWhenDisconnected,
  };
}

function loadInitialConfig() {
  try {
    if (!fs.existsSync(NOTIFY_CONFIG_PATH)) {
      return { ...DEFAULT_NOTIFY_CONFIG };
    }
    const raw = fs.readFileSync(NOTIFY_CONFIG_PATH, 'utf8');
    return sanitizeConfig(JSON.parse(raw));
  } catch (err) {
    console.error(`[offline_notify] failed to load config, using defaults: ${err.message}`);
    return { ...DEFAULT_NOTIFY_CONFIG };
  }
}

let currentConfig = loadInitialConfig();

/**
 * 返回当前离线提醒配置的浅拷贝。
 */
export function getNotifyConfig() {
  return { ...currentConfig };
}

/**
 * 校验并更新离线提醒配置；无更新字段时直接返回当前配置而不写盘。
 */
export function updateNotifyConfig(params) {
  if (!params || typeof params !== 'object' || Array.isArray(params)) {
    return getNotifyConfig();
  }

  const hasEnabled = Object.prototype.hasOwnProperty.call(params, 'enabled') && params.enabled !== undefined;
  const hasMinDuration =
    Object.prototype.hasOwnProperty.call(params, 'minDurationSec') && params.minDurationSec !== undefined;
  const hasOnlyDisconnected =
    Object.prototype.hasOwnProperty.call(params, 'onlyWhenDisconnected') && params.onlyWhenDisconnected !== undefined;

  if (!hasEnabled && !hasMinDuration && !hasOnlyDisconnected) {
    return getNotifyConfig();
  }

  const next = { ...currentConfig };
  if (hasEnabled) {
    if (typeof params.enabled !== 'boolean') {
      throw new Error('Invalid param: enabled must be a boolean');
    }
    next.enabled = params.enabled;
  }
  if (hasMinDuration) {
    if (
      typeof params.minDurationSec !== 'number' ||
      !Number.isFinite(params.minDurationSec) ||
      params.minDurationSec < 0
    ) {
      throw new Error('Invalid param: minDurationSec must be a non-negative finite number');
    }
    next.minDurationSec = params.minDurationSec;
  }
  if (hasOnlyDisconnected) {
    if (typeof params.onlyWhenDisconnected !== 'boolean') {
      throw new Error('Invalid param: onlyWhenDisconnected must be a boolean');
    }
    next.onlyWhenDisconnected = params.onlyWhenDisconnected;
  }

  const tmpPath = `${NOTIFY_CONFIG_PATH}.tmp`;
  fs.writeFileSync(tmpPath, `${JSON.stringify(next, null, 2)}\n`, { encoding: 'utf8', mode: 0o600 });
  fs.renameSync(tmpPath, NOTIFY_CONFIG_PATH);
  currentConfig = next;
  return getNotifyConfig();
}

/**
 * 构造会话深链，供推送通知点击直达对应会话。
 */
export function buildSessionDeepLink(sessionId) {
  const sid = typeof sessionId === 'string' ? sessionId.trim() : '';
  return sid ? `agy://session/${encodeURIComponent(sid)}` : 'agy://session';
}

function encodeHttpHeaderValue(value) {
  const str = String(value ?? '');
  if (/^[\x20-\x7e]*$/.test(str)) return str;
  // Fetch Headers 仅接受 ByteString；非 ASCII 标题按 RFC 2047 UTF-8 Base64 编码
  return `=?UTF-8?B?${Buffer.from(str, 'utf8').toString('base64')}?=`;
}

async function postWithTimeout(
  channelName,
  rawUrl,
  init,
  fetchImpl = globalThis.fetch,
  timeoutMs = HTTP_NOTIFY_TIMEOUT_MS,
) {
  let parsed;
  try {
    parsed = new URL(rawUrl);
  } catch {
    console.error(`[offline_notify] ${channelName} URL 格式无效，已跳过`);
    return { channel: channelName, ok: false, skipped: true };
  }
  if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
    console.error(`[offline_notify] ${channelName} 仅支持 http/https 协议，已跳过`);
    return { channel: channelName, ok: false, skipped: true };
  }
  if (typeof fetchImpl !== 'function') {
    console.error(`[offline_notify] ${channelName} 缺少 fetch 实现，已跳过`);
    return { channel: channelName, ok: false, skipped: true };
  }

  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  timer.unref?.();
  try {
    const res = await fetchImpl(parsed.toString(), { ...init, signal: controller.signal });
    if (!res.ok) {
      console.error(`[offline_notify] ${channelName} HTTP ${res.status}`);
      return { channel: channelName, ok: false, status: res.status };
    }
    return { channel: channelName, ok: true, status: res.status };
  } catch (err) {
    console.error(`[offline_notify] ${channelName} dispatch failed: ${err.message}`);
    return { channel: channelName, ok: false, error: err.message };
  } finally {
    clearTimeout(timer);
  }
}

/**
 * 通过 Node 原生 fetch 分发 Bark / ntfy / 通用 Webhook 推送（默认全关闭，8s 超时保护）。
 */
export async function dispatchHttpAlerts({
  title,
  body,
  sessionId = '',
  env = process.env,
  fetchImpl = globalThis.fetch,
  timeoutMs = HTTP_NOTIFY_TIMEOUT_MS,
} = {}) {
  const srcEnv = env && typeof env === 'object' ? env : process.env;
  const barkUrl = String(srcEnv.AGY_BARK_URL || '').trim();
  const ntfyUrl = String(srcEnv.AGY_NTFY_URL || '').trim();
  const ntfyToken = String(srcEnv.AGY_NTFY_TOKEN || '').trim();
  const webhookUrl = String(srcEnv.AGY_WEBHOOK_URL || '').trim();

  const deepLink = buildSessionDeepLink(sessionId);
  const tasks = [];

  if (barkUrl) {
    tasks.push(
      postWithTimeout(
        'bark',
        barkUrl,
        {
          method: 'POST',
          headers: { 'Content-Type': 'application/json; charset=utf-8' },
          body: JSON.stringify({
            title,
            body,
            url: deepLink,
            group: 'Agy',
          }),
        },
        fetchImpl,
        timeoutMs,
      ),
    );
  }

  if (ntfyUrl) {
    const headers = {
      'Content-Type': 'text/plain; charset=utf-8',
      Title: encodeHttpHeaderValue(title),
      Click: deepLink,
    };
    if (ntfyToken) {
      headers.Authorization = `Bearer ${ntfyToken}`;
    }
    tasks.push(
      postWithTimeout(
        'ntfy',
        ntfyUrl,
        {
          method: 'POST',
          headers,
          body: String(body ?? ''),
        },
        fetchImpl,
        timeoutMs,
      ),
    );
  }

  if (webhookUrl) {
    tasks.push(
      postWithTimeout(
        'webhook',
        webhookUrl,
        {
          method: 'POST',
          headers: { 'Content-Type': 'application/json; charset=utf-8' },
          body: JSON.stringify({
            title,
            body,
            sessionId: typeof sessionId === 'string' ? sessionId : '',
            deepLink,
          }),
        },
        fetchImpl,
        timeoutMs,
      ),
    );
  }

  if (tasks.length === 0) return [];
  return Promise.all(tasks);
}

/**
 * 非阻塞触发已配置的离线提醒通道（外部命令 AGY_NOTIFY_CMD + 原生 fetch HTTP 推送）。
 */
export function sendUrgentAlert(title, body, childEnv, options = {}) {
  const env = childEnv && typeof childEnv === 'object' ? childEnv : process.env;
  const cmd = String(env.AGY_NOTIFY_CMD ?? NOTIFY_CMD).trim();
  if (cmd) {
    try {
      const proc = spawn(
        cmd,
        ['--channel', 'urgent', '--title', title, body],
        { env, stdio: 'ignore' },
      );
      const timer = setTimeout(() => {
        try {
          if (proc.exitCode === null && !proc.killed) {
            proc.kill('SIGKILL');
          }
        } catch {
          // 忽略超时强杀异常
        }
      }, NOTIFY_TIMEOUT_MS);
      timer.unref();
      proc.once('error', (err) => {
        clearTimeout(timer);
        console.error(`[offline_notify] spawn error: ${err.message}`);
      });
      proc.once('exit', () => {
        clearTimeout(timer);
      });
      proc.unref();
    } catch (err) {
      console.error(`[offline_notify] dispatch failed: ${err.message}`);
    }
  }

  void dispatchHttpAlerts({
    title,
    body,
    sessionId: options?.sessionId,
    env,
    fetchImpl: options?.fetchImpl,
    timeoutMs: options?.timeoutMs,
  });
}

/**
 * session/prompt 响应返回时按配置决定是否推送完成提醒。
 */
export function maybeNotifyPromptDone({
  sessionId,
  sessionTitle,
  durationSec,
  isDisconnected,
  childEnv,
  fetchImpl,
}) {
  const cfg = currentConfig;
  if (!cfg.enabled) return false;
  if (cfg.onlyWhenDisconnected && !isDisconnected) return false;
  if (durationSec < cfg.minDurationSec) return false;

  const sessLabel = sessionTitle || (sessionId ? sessionId.slice(0, 8) : '当前会话');
  const durText = durationSec >= 1 ? `${Math.round(durationSec)}s` : `${durationSec.toFixed(1)}s`;
  sendUrgentAlert('✅ Agy 回复已完成', `会话：${sessLabel}\n耗时：${durText}`, childEnv, {
    sessionId,
    fetchImpl,
  });
  return true;
}

/**
 * session/request_permission 到达时按配置决定是否推送权限审批提醒。
 */
export function maybeNotifyPermissionRequest({
  sessionId,
  sessionTitle,
  toolTitle,
  isDisconnected,
  childEnv,
  fetchImpl,
}) {
  const cfg = currentConfig;
  if (!cfg.enabled) return false;
  if (cfg.onlyWhenDisconnected && !isDisconnected) return false;

  const sessLabel = sessionTitle || (sessionId ? sessionId.slice(0, 8) : '当前会话');
  const toolLabel = typeof toolTitle === 'string' && toolTitle.trim() ? toolTitle.trim() : '需要权限审批';
  sendUrgentAlert('⚠️ Agy 需要权限审批', `会话：${sessLabel}\n操作：${toolLabel}`, childEnv, {
    sessionId,
    fetchImpl,
  });
  return true;
}

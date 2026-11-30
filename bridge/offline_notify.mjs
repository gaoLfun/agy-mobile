/**
 * 离线任务完成与审批等待提醒分发模块。
 *
 * 职责：持久化客户端提醒偏好，并在客户端断连（或满足时长阈值）时按需触发外部通知命令。
 * 安全约束：外部通知命令默认关闭（需通过环境变量 AGY_NOTIFY_CMD 显式配置），并强制 10s 超时保护。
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
 * 非阻塞调用环境变量 AGY_NOTIFY_CMD 指定的外部通知脚本推送提醒（默认关闭，10s 超时保护）。
 */
export function sendUrgentAlert(title, body, childEnv) {
  if (!NOTIFY_CMD) return;
  try {
    const proc = spawn(
      NOTIFY_CMD,
      ['--channel', 'urgent', '--title', title, body],
      { env: childEnv, stdio: 'ignore' },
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

/**
 * session/prompt 响应返回时按配置决定是否推送完成提醒。
 */
export function maybeNotifyPromptDone({ sessionId, sessionTitle, durationSec, isDisconnected, childEnv }) {
  const cfg = currentConfig;
  if (!cfg.enabled) return false;
  if (cfg.onlyWhenDisconnected && !isDisconnected) return false;
  if (durationSec < cfg.minDurationSec) return false;

  const sessLabel = sessionTitle || (sessionId ? sessionId.slice(0, 8) : '当前会话');
  const durText = durationSec >= 1 ? `${Math.round(durationSec)}s` : `${durationSec.toFixed(1)}s`;
  sendUrgentAlert('✅ Agy 回复已完成', `会话：${sessLabel}\n耗时：${durText}`, childEnv);
  return true;
}

/**
 * session/request_permission 到达时按配置决定是否推送权限审批提醒。
 */
export function maybeNotifyPermissionRequest({ sessionId, sessionTitle, toolTitle, isDisconnected, childEnv }) {
  const cfg = currentConfig;
  if (!cfg.enabled) return false;
  if (cfg.onlyWhenDisconnected && !isDisconnected) return false;

  const sessLabel = sessionTitle || (sessionId ? sessionId.slice(0, 8) : '当前会话');
  const toolLabel = typeof toolTitle === 'string' && toolTitle.trim() ? toolTitle.trim() : '需要权限审批';
  sendUrgentAlert('⚠️ Agy 需要权限审批', `会话：${sessLabel}\n操作：${toolLabel}`, childEnv);
  return true;
}

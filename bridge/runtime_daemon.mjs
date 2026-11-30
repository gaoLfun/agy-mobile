/**
 * 独立常驻 ACP 运行时守护进程（推荐运行在独立 systemd cgroup: agy-acp-runtime.service）。
 *
 * 职责极简且稳定，日常无需修改或重启：
 * 1) 管理唯一 1 个官方 agy acp --stdio 子进程，绝不加载任何敏感凭据环境；
 * 2) 通过 0600 权限本地 Unix Socket 暴露给 agy-acp-bridge.service；
 * 3) 当上层 WebSocket 桥接重启时，本进程与 agy acp 的 stdin/stdout 管道纹丝不动，
 *    彻底杜绝 Agent 重启桥接时中断当前运行任务；
 * 4) 在桥接重启的短窗口内缓存 agy stdout 输出与运行中任务状态，新桥接连上即无缝续流。
 */
import fs from 'node:fs';
import net from 'node:net';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { getTranscriptMtimeMs } from './local_stats.mjs';

const SOCK_PATH = process.env.AGY_RUNTIME_SOCK || '/run/agy-acp-bridge/acp.sock';
const AGY_BIN = process.env.AGY_BIN || '/usr/local/bin/agy';
const AGY_ARGS = process.env.AGY_ARGS_JSON
  ? JSON.parse(process.env.AGY_ARGS_JSON)
  : ['acp', '--stdio'];
const MAX_LINE_BYTES = 16 * 1024 * 1024;
const MAX_BUFFER_BYTES = 16 * 1024 * 1024;
const MAX_BUFFER_LINES = 5000;
const REINIT_TIMEOUT_MS = 15000;
const PENDING_REQ_TTL_MS = 15 * 60 * 1000;
const PROMPT_REQ_TTL_MS = 2 * 60 * 60 * 1000;
const DEFERRED_SETTLE_DELAY_MS = 500;
const DEFERRED_QUIET_LIMIT_MS = 120 * 1000;

function readBridgeVersion() {
  try {
    const pkgPath = path.join(path.dirname(fileURLToPath(import.meta.url)), 'package.json');
    const pkg = JSON.parse(fs.readFileSync(pkgPath, 'utf8'));
    return typeof pkg?.version === 'string' && pkg.version.trim() ? pkg.version.trim() : '0.12.0';
  } catch (err) {
    console.warn(`[agy-runtime] 读取 package.json 版本号失败，回落默认值: ${err.message}`);
    return '0.12.0';
  }
}

const DEFAULT_INIT_PARAMS = {
  protocolVersion: 1,
  clientCapabilities: { elicitation: { form: {}, url: {} } },
  clientInfo: { name: 'agy-mobile', version: readBridgeVersion() },
};

// 严格剔除任何潜在敏感环境变量（runtime unit 本身也不加载 .secrets）
const childEnv = { ...process.env };
for (const key of Object.keys(childEnv)) {
  if (/TOKEN|SECRET|PASSWORD|BIND_HOST|BIND_PORT/i.test(key)) {
    delete childEnv[key];
  }
}

let child = null;
let bridgeSocket = null;
let reinitPending = null;
let reinitSeq = 0;
let lastInitPayload = structuredClone(DEFAULT_INIT_PARAMS);
let lastInitResult = null;
let dispatchChain = Promise.resolve();

const activePrompts = new Map(); // sessionId -> { reqIds: Set<string>, startedAt: number }
const pendingPermissions = new Map(); // rpcIdKey -> { sessionId, toolTitle, rawLine }
const pendingElicitations = new Map(); // rpcIdKey -> { sessionId, title, rawLine }
const activeToolsBySession = new Map(); // sessionId -> Map<toolCallId, { keepsOpen: boolean }>
const deferredTurns = new Map(); // sessionId -> { startedAt, settleTimer, quietTimer }
const pendingClientReqs = new Map(); // rpcIdKey -> { method, sessionId, startedAt }
const loadedMtimes = new Map(); // sessionId -> mtimeMs
const disconnectedBuffer = []; // buffered JSON frame strings while bridge is restarting
let disconnectedBufferBytes = 0;
let disconnectedBufferTruncated = false;

function shouldToolKeepTurnOpen(update) {
  if (!update || typeof update !== 'object') return true;
  const toolCallId = typeof update.toolCallId === 'string' ? update.toolCallId : '';
  if (toolCallId.startsWith('interaction_')) return false;
  const title = typeof update.title === 'string' ? update.title.trim().toLowerCase() : '';
  const name = typeof update.name === 'string' ? update.name.trim().toLowerCase() : '';
  const toolName = name || title;
  if (toolName === 'ask_question' || toolName.startsWith('ask_question')) return false;
  const rawInput = update.rawInput;
  if (rawInput && typeof rawInput === 'object' && !Array.isArray(rawInput)) {
    if (rawInput.IsDaemon === true) return false;
    if (
      (toolName === 'schedule' || toolName.includes('schedule')) &&
      typeof rawInput.CronExpression === 'string' &&
      rawInput.CronExpression.trim().length > 0
    ) {
      return false;
    }
  }
  return true;
}

function hasQualifyingRunningTools(sessionId) {
  const tools = activeToolsBySession.get(sessionId);
  if (!tools || tools.size === 0) return false;
  for (const item of tools.values()) {
    if (item?.keepsOpen) return true;
  }
  return false;
}

function clearDeferredTurn(sessionId) {
  const deferred = deferredTurns.get(sessionId);
  if (!deferred) return;
  if (deferred.settleTimer) clearTimeout(deferred.settleTimer);
  if (deferred.quietTimer) clearTimeout(deferred.quietTimer);
  deferredTurns.delete(sessionId);
}

function settleDeferredTurn(sessionId, status = 'completed') {
  const deferred = deferredTurns.get(sessionId);
  if (!deferred) return;
  clearDeferredTurn(sessionId);
  activePrompts.delete(sessionId);
  activeToolsBySession.delete(sessionId);
  for (const [permKey, permVal] of pendingPermissions.entries()) {
    if (permVal?.sessionId === sessionId) pendingPermissions.delete(permKey);
  }
  for (const [elKey, elVal] of pendingElicitations.entries()) {
    if (elVal?.sessionId === sessionId) pendingElicitations.delete(elKey);
  }
  sendFrameToBridge(
    {
      __ctrl: 'deferred_turn_settled',
      sessionId,
      status,
      startedAt: deferred.startedAt,
    },
    { bufferable: true },
  );
  broadcastStatus();
}

function scheduleDeferredSettle(sessionId, delayMs) {
  const deferred = deferredTurns.get(sessionId);
  if (!deferred) return;
  if (deferred.settleTimer) clearTimeout(deferred.settleTimer);
  deferred.settleTimer = setTimeout(() => {
    settleDeferredTurn(sessionId, 'completed');
  }, delayMs);
  deferred.settleTimer.unref();
}

function armDeferredQuietTimer(sessionId) {
  const deferred = deferredTurns.get(sessionId);
  if (!deferred) return;
  if (deferred.quietTimer) clearTimeout(deferred.quietTimer);
  deferred.quietTimer = setTimeout(() => {
    settleDeferredTurn(sessionId, 'completed');
  }, DEFERRED_QUIET_LIMIT_MS);
  deferred.quietTimer.unref();
}

function buildStatusSnapshot() {
  const runningSessionIds = Array.from(activePrompts.keys());
  const waitingSet = new Set();
  for (const v of pendingPermissions.values()) {
    if (typeof v?.sessionId === 'string' && v.sessionId.length > 0) waitingSet.add(v.sessionId);
  }
  for (const v of pendingElicitations.values()) {
    if (typeof v?.sessionId === 'string' && v.sessionId.length > 0) waitingSet.add(v.sessionId);
  }
  return {
    runningSessionIds,
    pendingPermissionSessionIds: Array.from(waitingSet),
  };
}

function sendFrameToBridge(frameObj, { bufferable = false } = {}) {
  const encoded = `${JSON.stringify(frameObj)}\n`;
  if (bridgeSocket && !bridgeSocket.destroyed && bridgeSocket.writable) {
    bridgeSocket.write(encoded);
    return true;
  }
  if (!bufferable) return false;
  const bytes = Buffer.byteLength(encoded, 'utf8');
  if (bytes > MAX_BUFFER_BYTES) {
    disconnectedBufferTruncated = true;
    return false;
  }
  while (
    disconnectedBuffer.length >= MAX_BUFFER_LINES ||
    disconnectedBufferBytes + bytes > MAX_BUFFER_BYTES
  ) {
    const dropped = disconnectedBuffer.shift();
    if (!dropped) break;
    disconnectedBufferBytes -= Buffer.byteLength(dropped, 'utf8');
    disconnectedBufferTruncated = true;
  }
  disconnectedBuffer.push(encoded);
  disconnectedBufferBytes += bytes;
  return false;
}

function broadcastStatus() {
  sendFrameToBridge({ __ctrl: 'status', ...buildStatusSnapshot() }, { bufferable: false });
}

function recordPendingReq(id, method, sessionId) {
  const now = Date.now();
  for (const [k, v] of pendingClientReqs.entries()) {
    const ttl = v?.method === 'session/prompt' ? PROMPT_REQ_TTL_MS : PENDING_REQ_TTL_MS;
    if (!v || typeof v.startedAt !== 'number' || now - v.startedAt > ttl) {
      if (v?.method === 'session/prompt' && v.sessionId) {
        const active = activePrompts.get(v.sessionId);
        if (active) {
          active.reqIds.delete(k);
          if (active.reqIds.size === 0 && !deferredTurns.has(v.sessionId)) {
            activePrompts.delete(v.sessionId);
          }
        }
      }
      pendingClientReqs.delete(k);
    }
  }
  if (pendingClientReqs.size > 1000) pendingClientReqs.clear();
  pendingClientReqs.set(String(id), { method, sessionId, startedAt: now });
}

function terminateChild(proc) {
  if (!proc || proc.exitCode !== null || proc.killed) return;
  proc.kill('SIGTERM');
  const timer = setTimeout(() => {
    if (proc.exitCode === null) proc.kill('SIGKILL');
  }, 3000);
  timer.unref();
}

function terminateChildAndWait(proc) {
  if (!proc || proc.exitCode !== null || proc.killed) return Promise.resolve();
  return new Promise((resolve) => {
    let settled = false;
    const done = () => {
      if (settled) return;
      settled = true;
      clearTimeout(killTimer);
      clearTimeout(giveUpTimer);
      resolve();
    };
    proc.once('exit', done);
    proc.kill('SIGTERM');
    const killTimer = setTimeout(() => {
      if (proc.exitCode === null) proc.kill('SIGKILL');
    }, 2000);
    const giveUpTimer = setTimeout(done, 3500);
    killTimer.unref();
    giveUpTimer.unref();
  });
}

function handleChildStdoutLine(proc, line) {
  let parsed = null;
  try {
    parsed = JSON.parse(line);
  } catch {
    // 非 JSON 行原样透传
  }

  let resolvedMeta = null;
  let statusChanged = false;

  if (parsed && typeof parsed === 'object') {
    // 拦截内部热重启 initialize 响应
    if (reinitPending && parsed.id === reinitPending.id && !('method' in parsed)) {
      const pending = reinitPending;
      reinitPending = null;
      clearTimeout(pending.timer);
      if (parsed.error) {
        pending.reject(new Error(parsed.error.message || 'reinit failed'));
      } else {
        pending.resolve(parsed);
      }
      return;
    }

    if ('id' in parsed && parsed.id !== null && !('method' in parsed)) {
      const key = String(parsed.id);
      const meta = pendingClientReqs.get(key);
      if (meta) {
        pendingClientReqs.delete(key);
        resolvedMeta = meta;
        if (meta.method === 'initialize' && !parsed.error && parsed.result) {
          lastInitResult = parsed.result;
        } else if (
          (meta.method === 'session/prompt' ||
            meta.method === 'session/load' ||
            meta.method === 'session/resume') &&
          meta.sessionId
        ) {
          loadedMtimes.set(meta.sessionId, getTranscriptMtimeMs(meta.sessionId));
          if (meta.method === 'session/prompt') {
            const active = activePrompts.get(meta.sessionId);
            if (active) {
              active.reqIds.delete(key);
            }
            const stopReason = parsed.result?.stopReason;
            const isCancelledOrErr =
              Boolean(parsed.error) || stopReason === 'cancelled' || stopReason === 'interrupted';
            const remainingInFlight = active ? active.reqIds.size : 0;

            if (!isCancelledOrErr && remainingInFlight > 0) {
              // 同会话仍有插话（Steering）请求未返回，保持运行态
              resolvedMeta = { ...meta, deferredTurn: true };
            } else if (!isCancelledOrErr && hasQualifyingRunningTools(meta.sessionId)) {
              // 存在仍在执行的非守护工具：延迟结算，待工具收尾与后续回复完成后再结束轮次
              if (!deferredTurns.has(meta.sessionId)) {
                deferredTurns.set(meta.sessionId, {
                  startedAt: typeof meta.startedAt === 'number' ? meta.startedAt : Date.now(),
                  settleTimer: null,
                  quietTimer: null,
                });
                armDeferredQuietTimer(meta.sessionId);
              }
              resolvedMeta = { ...meta, deferredTurn: true };
            } else {
              clearDeferredTurn(meta.sessionId);
              activePrompts.delete(meta.sessionId);
              activeToolsBySession.delete(meta.sessionId);
              statusChanged = true;
              // 回合已结束（含取消/超时/异常），顺手清理该会话未回应的死审批与死问答
              for (const [permKey, permVal] of pendingPermissions.entries()) {
                if (permVal?.sessionId === meta.sessionId) {
                  pendingPermissions.delete(permKey);
                  statusChanged = true;
                }
              }
              for (const [elKey, elVal] of pendingElicitations.entries()) {
                if (elVal?.sessionId === meta.sessionId) {
                  pendingElicitations.delete(elKey);
                  statusChanged = true;
                }
              }
            }
          }
        } else if (meta.method === 'session/new' && typeof parsed.result?.sessionId === 'string') {
          loadedMtimes.set(parsed.result.sessionId, getTranscriptMtimeMs(parsed.result.sessionId));
        } else if (meta.method === 'session/close' && meta.sessionId) {
          loadedMtimes.delete(meta.sessionId);
          clearDeferredTurn(meta.sessionId);
          activeToolsBySession.delete(meta.sessionId);
          if (activePrompts.delete(meta.sessionId)) {
            statusChanged = true;
          }
          for (const [permKey, permVal] of pendingPermissions.entries()) {
            if (permVal?.sessionId === meta.sessionId) {
              pendingPermissions.delete(permKey);
              statusChanged = true;
            }
          }
          for (const [elKey, elVal] of pendingElicitations.entries()) {
            if (elVal?.sessionId === meta.sessionId) {
              pendingElicitations.delete(elKey);
              statusChanged = true;
            }
          }
        }
      }
    } else if (parsed.method === 'session/update') {
      const sid = typeof parsed.params?.sessionId === 'string' ? parsed.params.sessionId : '';
      const update = parsed.params?.update;
      if (sid && update && typeof update === 'object') {
        const kind = update.sessionUpdate;
        if (kind === 'tool_call' || kind === 'tool_call_update') {
          const tid = typeof update.toolCallId === 'string' ? update.toolCallId : '';
          const status = typeof update.status === 'string' ? update.status.toLowerCase() : 'in_progress';
          if (tid) {
            let map = activeToolsBySession.get(sid);
            if (!map) {
              map = new Map();
              activeToolsBySession.set(sid, map);
            }
            if (status === 'completed' || status === 'done' || status === 'failed' || status === 'error' || status === 'cancelled') {
              map.delete(tid);
              if (deferredTurns.has(sid) && !hasQualifyingRunningTools(sid)) {
                armDeferredQuietTimer(sid);
              }
            } else {
              const prev = map.get(tid);
              const keepsOpen = prev ? prev.keepsOpen && shouldToolKeepTurnOpen(update) : shouldToolKeepTurnOpen(update);
              map.set(tid, { keepsOpen });
            }
          }
        } else if (kind === 'usage_update') {
          if (deferredTurns.has(sid) && !hasQualifyingRunningTools(sid)) {
            scheduleDeferredSettle(sid, DEFERRED_SETTLE_DELAY_MS);
          }
        } else if (
          (kind === 'agent_message_chunk' || kind === 'agent_thought_chunk') &&
          deferredTurns.has(sid) &&
          !hasQualifyingRunningTools(sid)
        ) {
          armDeferredQuietTimer(sid);
        }
      }
    } else if (parsed.method === 'session/request_permission') {
      const sid = typeof parsed.params?.sessionId === 'string' ? parsed.params.sessionId : '';
      const toolTitle = parsed.params?.toolCall?.title || parsed.params?.title || '';
      if ('id' in parsed && parsed.id !== null) {
        pendingPermissions.set(String(parsed.id), { sessionId: sid, toolTitle, rawLine: line });
        statusChanged = true;
      }
    } else if (parsed.method === 'elicitation/create' || parsed.method === 'session/elicitation') {
      const sid = typeof parsed.params?.sessionId === 'string' ? parsed.params.sessionId : '';
      const title = parsed.params?.message || parsed.params?.title || '请回答问题';
      if ('id' in parsed && parsed.id !== null) {
        pendingElicitations.set(String(parsed.id), { sessionId: sid, title, rawLine: line });
        statusChanged = true;
      }
    }
  }

  sendFrameToBridge(
    {
      __ctrl: 'acp_out',
      line,
      meta: resolvedMeta,
    },
    { bufferable: true },
  );

  if (statusChanged) {
    broadcastStatus();
  }
}

function clearAllRuntimeTracking() {
  for (const sid of Array.from(deferredTurns.keys())) {
    clearDeferredTurn(sid);
  }
  activePrompts.clear();
  activeToolsBySession.clear();
  pendingPermissions.clear();
  pendingElicitations.clear();
  pendingClientReqs.clear();
  lastInitResult = null;
}

function spawnChild() {
  const proc = spawn(AGY_BIN, AGY_ARGS, {
    stdio: ['pipe', 'pipe', 'pipe'],
    env: childEnv,
  });
  child = proc;
  let stdoutBuf = '';

  const failReinit = (msg) => {
    if (reinitPending) {
      const pending = reinitPending;
      reinitPending = null;
      clearTimeout(pending.timer);
      pending.reject(new Error(msg));
    }
  };

  proc.on('error', (err) => {
    console.error(`[agy-runtime] spawn error: ${err.message}`);
    if (child !== proc) return;
    failReinit(err.message);
    child = null;
    clearAllRuntimeTracking();
    sendFrameToBridge({ __ctrl: 'child_exited', code: -1, signal: 'SPAWN_ERROR' }, { bufferable: false });
  });

  proc.stdin.on('error', (err) => console.error(`[agy-runtime] stdin error: ${err.message}`));

  proc.stdout.setEncoding('utf8');
  proc.stdout.on('data', (chunk) => {
    if (child !== proc) return;
    stdoutBuf += chunk;
    if (stdoutBuf.length > MAX_LINE_BYTES) {
      console.error('[agy-runtime] stdout line exceeded 16MB cap, dropping buffer');
      stdoutBuf = '';
      return;
    }
    let idx;
    while ((idx = stdoutBuf.indexOf('\n')) !== -1) {
      const line = stdoutBuf.slice(0, idx).replace(/\r$/, '');
      stdoutBuf = stdoutBuf.slice(idx + 1);
      if (!line) continue;
      handleChildStdoutLine(proc, line);
    }
  });

  proc.stderr.setEncoding('utf8');
  proc.stderr.on('data', (chunk) => {
    if (child === proc) process.stderr.write(`[agy-acp] ${chunk}`);
  });

  proc.on('exit', (code, signal) => {
    console.error(`[agy-runtime] agy exited code=${code} signal=${signal}`);
    if (child !== proc) return;
    failReinit(`agent exited code=${code} signal=${signal}`);
    child = null;
    clearAllRuntimeTracking();
    loadedMtimes.clear();
    sendFrameToBridge({ __ctrl: 'child_exited', code, signal }, { bufferable: false });
  });

  console.log(`[agy-runtime] spawned agy pid=${proc.pid}`);
  return proc;
}

function ensureChildAlive() {
  const alive = Boolean(child && child.exitCode === null && !child.killed);
  if (!alive) {
    spawnChild();
    return false;
  }
  return true;
}

async function hotRestartChild() {
  if (activePrompts.size > 0) {
    return { ok: false, skipped: true, reason: 'prompts_in_flight' };
  }
  const oldProc = child;
  child = null;
  loadedMtimes.clear();
  clearAllRuntimeTracking();
  await terminateChildAndWait(oldProc);

  const newProc = spawnChild();
  const reinitId = `__runtime_reinit__${++reinitSeq}`;
  const res = await new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      if (reinitPending?.id === reinitId) reinitPending = null;
      reject(new Error('runtime reinit initialize timeout'));
    }, REINIT_TIMEOUT_MS);
    timer.unref();
    reinitPending = { id: reinitId, resolve, reject, timer };
    newProc.stdin.write(
      `${JSON.stringify({
        jsonrpc: '2.0',
        id: reinitId,
        method: 'initialize',
        params: lastInitPayload,
      })}\n`,
    );
  });
  if (res && res.result) {
    lastInitResult = res.result;
  }
  sendFrameToBridge({ __ctrl: 'child_restarted' }, { bufferable: true });
  return { ok: true, skipped: false };
}

async function handleBridgeFrame(frame) {
  if (!frame || typeof frame !== 'object') return;
  const ctrl = frame.__ctrl;

  if (ctrl === 'ensure') {
    const wasAlive = ensureChildAlive();
    const bufferTruncated = disconnectedBufferTruncated;
    const sent = sendFrameToBridge(
      {
        __ctrl: 'ready',
        wasAlive,
        bufferTruncated,
        childPid: child?.pid || null,
        lastInitResult,
        loadedMtimes: Object.fromEntries(loadedMtimes.entries()),
        pendingPermissionLines: Array.from(pendingPermissions.values())
          .map((v) => v?.rawLine)
          .filter((v) => typeof v === 'string' && v.length > 0),
        pendingElicitationLines: Array.from(pendingElicitations.values())
          .map((v) => v?.rawLine)
          .filter((v) => typeof v === 'string' && v.length > 0),
        ...buildStatusSnapshot(),
      },
      { bufferable: false },
    );
    if (sent) {
      disconnectedBufferTruncated = false;
    }
    if (disconnectedBuffer.length > 0 && bridgeSocket && !bridgeSocket.destroyed && bridgeSocket.writable) {
      for (const line of disconnectedBuffer) {
        bridgeSocket.write(line);
      }
      disconnectedBuffer.length = 0;
      disconnectedBufferBytes = 0;
    }
    return;
  }

  if (ctrl === 'hot_restart') {
    const reqId = frame.id;
    try {
      const outcome = await hotRestartChild();
      sendFrameToBridge(
        { __ctrl: 'hot_restart_result', id: reqId, ...outcome },
        { bufferable: false },
      );
    } catch (err) {
      sendFrameToBridge(
        { __ctrl: 'hot_restart_result', id: reqId, ok: false, error: err.message },
        { bufferable: false },
      );
    }
    return;
  }

  if (ctrl === 'acp' && typeof frame.line === 'string') {
    ensureChildAlive();
    let msg = null;
    try {
      msg = JSON.parse(frame.line);
    } catch {
      // 忽略非合法 JSON 的上行 ACP 帧
      return;
    }
    const method = typeof msg?.method === 'string' ? msg.method : '';
    const params = msg?.params && typeof msg.params === 'object' ? msg.params : null;

    if (!method && 'id' in msg && msg.id !== null) {
      const removedPerm = pendingPermissions.delete(String(msg.id));
      const removedEl = pendingElicitations.delete(String(msg.id));
      if (removedPerm || removedEl) {
        broadcastStatus();
      }
    }
    if (method === 'initialize' && params) {
      lastInitPayload = structuredClone(params);
    }
    if (method === 'session/cancel' && typeof params?.sessionId === 'string' && params.sessionId) {
      if (deferredTurns.has(params.sessionId)) {
        settleDeferredTurn(params.sessionId, 'interrupted');
      }
    }
    if (
      (method === 'session/load' || method === 'session/resume' || method === 'session/prompt') &&
      typeof params?.sessionId === 'string' &&
      params.sessionId
    ) {
      loadedMtimes.set(params.sessionId, getTranscriptMtimeMs(params.sessionId));
      if (method === 'session/prompt' && 'id' in msg && msg.id !== undefined && msg.id !== null) {
        clearDeferredTurn(params.sessionId);
        let active = activePrompts.get(params.sessionId);
        if (!active) {
          active = { reqIds: new Set(), startedAt: Date.now() };
          activePrompts.set(params.sessionId, active);
        }
        active.reqIds.add(String(msg.id));
        broadcastStatus();
      }
    }
    if (
      'id' in msg &&
      msg.id !== undefined &&
      msg.id !== null &&
      (method === 'initialize' ||
        method === 'session/list' ||
        method === 'session/load' ||
        method === 'session/resume' ||
        method === 'session/prompt' ||
        method === 'session/new' ||
        method === 'session/close')
    ) {
      recordPendingReq(msg.id, method, typeof params?.sessionId === 'string' ? params.sessionId : '');
    }

    if (child?.stdin?.writable) {
      child.stdin.write(`${frame.line}\n`);
    }
  }
}

const sockDir = path.dirname(SOCK_PATH);
fs.mkdirSync(sockDir, { recursive: true, mode: 0o700 });
try {
  fs.unlinkSync(SOCK_PATH);
} catch {
  // 首次启动不存在旧 socket
}

const server = net.createServer((socket) => {
  if (bridgeSocket && bridgeSocket !== socket) {
    try {
      bridgeSocket.destroy();
    } catch {
      // 旧桥接连接可能已断开，忽略销毁异常
    }
  }
  bridgeSocket = socket;
  let buf = '';
  socket.setEncoding('utf8');

  socket.on('data', (chunk) => {
    buf += chunk;
    if (buf.length > MAX_LINE_BYTES) {
      console.error('[agy-runtime] bridge frame exceeded 16MB cap, clearing');
      buf = '';
      return;
    }
    let idx;
    while ((idx = buf.indexOf('\n')) !== -1) {
      const line = buf.slice(0, idx).replace(/\r$/, '');
      buf = buf.slice(idx + 1);
      if (!line) continue;
      let frame;
      try {
        frame = JSON.parse(line);
      } catch {
        // 忽略损坏的 IPC 控制帧
        continue;
      }
      dispatchChain = dispatchChain
        .then(() => handleBridgeFrame(frame))
        .catch((err) => console.error(`[agy-runtime] dispatch error: ${err.message}`));
    }
  });

  socket.on('close', () => {
    if (bridgeSocket === socket) {
      bridgeSocket = null;
    }
  });

  socket.on('error', (err) => {
    console.error(`[agy-runtime] bridge socket error: ${err.message}`);
  });
});

server.listen(SOCK_PATH, () => {
  try {
    fs.chmodSync(SOCK_PATH, 0o600);
  } catch (err) {
    console.warn(`[agy-runtime] failed to chmod socket: ${err.message}`);
  }
  console.log(`[agy-runtime] listening on unix://${SOCK_PATH}`);
});

for (const sig of ['SIGINT', 'SIGTERM']) {
  process.on(sig, () => {
    terminateChild(child);
    try {
      fs.unlinkSync(SOCK_PATH);
    } catch {
      // 退出收尾时 socket 文件可能已移除，忽略清理异常
    }
    server.close(() => process.exit(0));
    setTimeout(() => process.exit(0), 2000).unref();
  });
}

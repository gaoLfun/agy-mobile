/**
 * Agy ACP WebSocket 桥接服务主入口。
 *
 * 职责：
 * 1) 对外暴露 Bearer Token 鉴权的 WebSocket（/acp）与只读健康检查接口；
 * 2) 通过本地 Unix Socket（RuntimeClient）与常驻 ACP 运行时解耦通信，实现热重启零中断；
 * 3) 提供零 Token 扩展接口（离线用量统计、工作区只读文件/Git 视图、按需 /usage 额度查询与离线提醒）。
 */
import http from 'node:http';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { WebSocketServer, WebSocket } from 'ws';
import {
  authorizeUpgradeRequest,
  createAuthRateLimiter,
  formatHttpRejection,
  parseAllowedOrigins,
  startHeartbeat,
} from './ws_guard.mjs';
import {
  getLocalUsageStats,
  getTranscriptMtimeMs,
} from './local_stats.mjs';
import {
  getWorkspaceGitStatus,
  isBlockedAbsolutePath,
  listWorkspaceFiles,
  readWorkspaceFile,
} from './workspace_fs.mjs';
import {
  maybeNotifyPermissionRequest,
  maybeNotifyPromptDone,
  updateNotifyConfig,
} from './offline_notify.mjs';
import { getAccountQuota } from './quota_query.mjs';
import { RuntimeClient } from './runtime_client.mjs';

const HOST = process.env.BIND_HOST || '127.0.0.1';
const PORT = Number(process.env.BIND_PORT || 8795);
const DEFAULT_CWD = (process.env.DEFAULT_CWD || '').trim() || os.homedir();
const TOKEN = process.env.AGY_ACP_BEARER_TOKEN || '';
const MAX_PAYLOAD_BYTES = 16 * 1024 * 1024;
const MAX_BUFFER_BYTES = 16 * 1024 * 1024;
const MAX_BUFFER_LINES = 5000;

function readBridgeVersion() {
  try {
    const pkgPath = path.join(path.dirname(fileURLToPath(import.meta.url)), 'package.json');
    const pkg = JSON.parse(fs.readFileSync(pkgPath, 'utf8'));
    return typeof pkg?.version === 'string' && pkg.version.trim() ? pkg.version.trim() : '0.12.0';
  } catch (err) {
    console.warn(`[agy-bridge] 读取 package.json 版本号失败，回落默认值: ${err.message}`);
    return '0.12.0';
  }
}

const BRIDGE_VERSION = readBridgeVersion();

if (!TOKEN) {
  console.error('AGY_ACP_BEARER_TOKEN is required');
  process.exit(1);
}

const { AGY_ACP_BEARER_TOKEN: _t, BIND_HOST: _h, BIND_PORT: _p, ...childEnv } = process.env;
const expectedToken = Buffer.from(TOKEN, 'utf8');

let activeWs = null;
let clientAppState = 'foreground';
let lastClientId = '';
const wsBuffer = [];
let wsBufferBytes = 0;
let wsBufferTruncated = false;
let initialRuntimeAttachPending = true;
const sessionTitles = new Map();
// 仅记录本桥接运行期明确观测到的回合终态（completed / interrupted），不再从磁盘尾行瞎猜 running
const sessionLastTerminalStatus = new Map();
let dispatchChain = Promise.resolve();

function isClientDisconnected() {
  return !activeWs || activeWs.readyState !== WebSocket.OPEN || clientAppState === 'background';
}

function rememberSessionTitle(sessionId, title) {
  if (typeof sessionId !== 'string' || !sessionId) return;
  if (typeof title !== 'string' || !title.trim()) return;
  if (sessionTitles.size >= 500) {
    const oldest = sessionTitles.keys().next().value;
    if (oldest !== undefined) sessionTitles.delete(oldest);
  }
  sessionTitles.set(sessionId, title.trim());
}

function deliverToWs(line) {
  if (activeWs && activeWs.readyState === WebSocket.OPEN) {
    activeWs.send(line);
    return;
  }
  const bytes = Buffer.byteLength(line, 'utf8');
  if (bytes > MAX_BUFFER_BYTES) {
    wsBufferTruncated = true;
    return;
  }
  while (wsBuffer.length >= MAX_BUFFER_LINES || wsBufferBytes + bytes > MAX_BUFFER_BYTES) {
    const dropped = wsBuffer.shift();
    if (!dropped) break;
    wsBufferBytes -= Buffer.byteLength(dropped, 'utf8');
    wsBufferTruncated = true;
  }
  wsBuffer.push(line);
  wsBufferBytes += bytes;
}

function sendRpcResult(ws, id, result) {
  if (ws.readyState === WebSocket.OPEN && id !== undefined) {
    ws.send(JSON.stringify({ jsonrpc: '2.0', id, result }));
  }
}

function sendRpcError(ws, id, code, message) {
  if (ws.readyState === WebSocket.OPEN && id !== undefined) {
    ws.send(JSON.stringify({ jsonrpc: '2.0', id, error: { code, message } }));
  }
}

function buildStatusPayload() {
  return {
    runningSessionIds: Array.from(runtime.runningSessionIds),
    pendingPermissionSessionIds: Array.from(runtime.pendingPermissionSessionIds),
  };
}

function broadcastSessionStatus() {
  if (!activeWs || activeWs.readyState !== WebSocket.OPEN) return;
  activeWs.send(JSON.stringify({ type: 'bridge_session_status', ...buildStatusPayload() }));
}

function rememberTerminalStatus(sessionId, status) {
  if (typeof sessionId !== 'string' || !sessionId) return;
  if (sessionLastTerminalStatus.size >= 500) {
    const oldest = sessionLastTerminalStatus.keys().next().value;
    if (oldest !== undefined) sessionLastTerminalStatus.delete(oldest);
  }
  sessionLastTerminalStatus.set(sessionId, status);
}

function resolveSessionRunStatus(sessionId) {
  if (runtime.pendingPermissionSessionIds.has(sessionId)) return 'waiting_approval';
  if (runtime.runningSessionIds.has(sessionId)) return 'running';
  if (sessionLastTerminalStatus.has(sessionId)) return sessionLastTerminalStatus.get(sessionId);
  return 'idle';
}

const runtime = new RuntimeClient({
  onAcpOut(line, meta) {
    let outLine = line;
    let parsed = null;
    let postTurnFinishedEvent = null;
    try {
      parsed = JSON.parse(line);
    } catch {
      // 非 JSON 行原样透传
    }

    const isDisconnected = isClientDisconnected();

    if (parsed && typeof parsed === 'object') {
      if ('id' in parsed && parsed.id !== null && !('method' in parsed) && meta) {
        if (meta.method === 'initialize' && !parsed.error && parsed.result) {
          runtime.lastInitResult = parsed.result;
        } else if (meta.method === 'session/list' && Array.isArray(parsed.result?.sessions)) {
          for (const sess of parsed.result.sessions) {
            if (sess && typeof sess.sessionId === 'string') {
              rememberSessionTitle(sess.sessionId, sess.title);
              const mtimeMs = getTranscriptMtimeMs(sess.sessionId);
              if (mtimeMs > 0) sess.updatedAt = new Date(mtimeMs).toISOString();
              sess.runStatus = resolveSessionRunStatus(sess.sessionId);
            }
          }
          outLine = JSON.stringify(parsed);
        } else if (
          (meta.method === 'session/prompt' ||
            meta.method === 'session/load' ||
            meta.method === 'session/resume') &&
          meta.sessionId
        ) {
          runtime.loadedMtimes.set(meta.sessionId, getTranscriptMtimeMs(meta.sessionId));
          if (meta.method === 'session/prompt') {
            if (!meta.deferredTurn) {
              const stopReason = parsed.result?.stopReason;
              const finishStatus =
                parsed.error || stopReason === 'cancelled' || stopReason === 'interrupted'
                  ? 'interrupted'
                  : 'completed';
              rememberTerminalStatus(meta.sessionId, finishStatus);
              postTurnFinishedEvent = JSON.stringify({
                type: 'bridge_turn_finished',
                sessionId: meta.sessionId,
                status: finishStatus,
              });
              if (!parsed.error && finishStatus === 'completed') {
                const startedAt = typeof meta.startedAt === 'number' ? meta.startedAt : Date.now();
                const durationSec = Math.max(0, (Date.now() - startedAt) / 1000);
                maybeNotifyPromptDone({
                  sessionId: meta.sessionId,
                  sessionTitle: sessionTitles.get(meta.sessionId),
                  durationSec,
                  isDisconnected,
                  childEnv,
                });
              }
            }
          }
        } else if (meta.method === 'session/new' && typeof parsed.result?.sessionId === 'string') {
          sessionLastTerminalStatus.delete(parsed.result.sessionId);
          runtime.loadedMtimes.set(parsed.result.sessionId, getTranscriptMtimeMs(parsed.result.sessionId));
        } else if (meta.method === 'session/close' && meta.sessionId) {
          sessionLastTerminalStatus.delete(meta.sessionId);
          sessionTitles.delete(meta.sessionId);
          runtime.loadedMtimes.delete(meta.sessionId);
          const changed =
            runtime.runningSessionIds.delete(meta.sessionId) ||
            runtime.pendingPermissionSessionIds.delete(meta.sessionId);
          if (changed) {
            broadcastSessionStatus();
          }
        }
      } else if (parsed.method === 'session/update') {
        const sid = parsed.params?.sessionId;
        const update = parsed.params?.update;
        if (update && update.sessionUpdate === 'session_info_update') {
          rememberSessionTitle(sid, update.title);
        }
      } else if (parsed.method === 'session/request_permission') {
        const sid = typeof parsed.params?.sessionId === 'string' ? parsed.params.sessionId : '';
        const toolCallId = typeof parsed.params?.toolCall?.toolCallId === 'string'
          ? parsed.params.toolCall.toolCallId
          : '';
        const rawTitle = parsed.params?.toolCall?.title || parsed.params?.title || '';
        const toolTitle = toolCallId.startsWith('interaction_')
          ? `回答问题：${rawTitle}`
          : rawTitle;
        maybeNotifyPermissionRequest({
          sessionId: sid,
          sessionTitle: sid ? sessionTitles.get(sid) : undefined,
          toolTitle,
          isDisconnected,
          childEnv,
        });
      } else if (parsed.method === 'elicitation/create' || parsed.method === 'session/elicitation') {
        const sid = typeof parsed.params?.sessionId === 'string' ? parsed.params.sessionId : '';
        const msgTitle = parsed.params?.message || parsed.params?.title || '请回答问题';
        maybeNotifyPermissionRequest({
          sessionId: sid,
          sessionTitle: sid ? sessionTitles.get(sid) : undefined,
          toolTitle: `问答表单：${msgTitle}`,
          isDisconnected,
          childEnv,
        });
      }
    }

    deliverToWs(outLine);
    if (postTurnFinishedEvent) {
      deliverToWs(postTurnFinishedEvent);
    }
  },
  onReady(ready) {
    if (initialRuntimeAttachPending) {
      initialRuntimeAttachPending = false;
      if (ready?.wasAlive) {
        wsBufferTruncated = true;
      }
    }
    if (ready?.bufferTruncated) {
      wsBufferTruncated = true;
    }
    if (ready?.afterSocketDrop && activeWs && activeWs.readyState === WebSocket.OPEN) {
      if (ready.childChanged || !ready?.wasAlive) {
        activeWs.send(JSON.stringify({ type: 'bridge_restarted' }));
      }
      broadcastSessionStatus();
    }
  },
  onStatus() {
    broadcastSessionStatus();
  },
  onDeferredTurnSettled(frame) {
    const sid = typeof frame?.sessionId === 'string' ? frame.sessionId : '';
    const finishStatus = frame?.status === 'interrupted' ? 'interrupted' : 'completed';
    if (!sid) return;
    rememberTerminalStatus(sid, finishStatus);
    deliverToWs(
      JSON.stringify({
        type: 'bridge_turn_finished',
        sessionId: sid,
        status: finishStatus,
      }),
    );
    if (finishStatus === 'completed') {
      const startedAt = typeof frame.startedAt === 'number' ? frame.startedAt : Date.now();
      const durationSec = Math.max(0, (Date.now() - startedAt) / 1000);
      const isDisconnected = isClientDisconnected();
      maybeNotifyPromptDone({
        sessionId: sid,
        sessionTitle: sessionTitles.get(sid),
        durationSec,
        isDisconnected,
        childEnv,
      });
    }
  },
  onChildRestarted() {
    deliverToWs(JSON.stringify({ type: 'bridge_restarted' }));
  },
  onChildExited(code, signal) {
    console.error(`[agy-bridge] runtime child exited code=${code} signal=${signal}`);
    if (activeWs && activeWs.readyState === WebSocket.OPEN) {
      activeWs.close(1011, 'agent exited');
    }
  },
});

async function handleBridgeStats(ws, msg) {
  try {
    const params = msg.params && typeof msg.params === 'object' ? msg.params : {};
    const stats = await getLocalUsageStats(params);
    sendRpcResult(ws, msg.id, stats);
  } catch (err) {
    console.error(`[bridge/stats] error: ${err.message}`);
    sendRpcError(ws, msg.id, -32603, err.message);
  }
}

async function handleBridgeQuota(ws, msg) {
  try {
    const params = msg.params && typeof msg.params === 'object' ? msg.params : {};
    const quota = await getAccountQuota({ force: Boolean(params.force) });
    sendRpcResult(ws, msg.id, quota);
  } catch (err) {
    console.error(`[bridge/quota] error: ${err.message}`);
    sendRpcError(ws, msg.id, -32603, err.message);
  }
}

function handleBridgeNotifyConfig(ws, msg) {
  try {
    const params = msg.params && typeof msg.params === 'object' ? msg.params : null;
    const cfg = updateNotifyConfig(params);
    sendRpcResult(ws, msg.id, cfg);
  } catch (err) {
    console.error(`[bridge/notify_config] error: ${err.message}`);
    sendRpcError(ws, msg.id, -32602, err.message);
  }
}

/**
 * 记录客户端前后台状态，供后台静默期按离线口径触发提醒。
 */
function handleBridgeClientState(ws, msg) {
  const params = msg.params && typeof msg.params === 'object' ? msg.params : {};
  const nextState = typeof params.state === 'string' ? params.state.trim() : '';
  if (nextState !== 'background' && nextState !== 'foreground') {
    if (msg.id !== undefined && msg.id !== null) {
      sendRpcError(ws, msg.id, -32602, 'Invalid state: expected background or foreground');
    }
    return;
  }
  clientAppState = nextState;
  if (msg.id !== undefined && msg.id !== null) {
    sendRpcResult(ws, msg.id, { state: clientAppState });
  }
}

/**
 * 只读枚举服务器工作空间子目录（供手机端新建会话选项目使用，跳过隐藏与敏感目录）。
 */
function handleBridgeListDirs(ws, msg) {
  try {
    const params = msg.params && typeof msg.params === 'object' ? msg.params : {};
    const rawPath = typeof params.path === 'string' ? params.path.trim() : '';
    let basePath = rawPath || DEFAULT_CWD;
    basePath = path.resolve(basePath);
    if (isBlockedAbsolutePath(basePath)) {
      sendRpcError(ws, msg.id, -32003, '出于安全限制，禁止浏览系统或凭据目录');
      return;
    }
    if (!fs.existsSync(basePath) || !fs.statSync(basePath).isDirectory()) {
      sendRpcResult(ws, msg.id, { path: basePath, parent: path.dirname(basePath), exists: false, dirs: [] });
      return;
    }
    const realBase = fs.realpathSync(basePath);
    if (isBlockedAbsolutePath(realBase)) {
      sendRpcError(ws, msg.id, -32003, '出于安全限制，禁止浏览系统或凭据目录');
      return;
    }
    const entries = fs.readdirSync(realBase, { withFileTypes: true });
    const dirs = [];
    for (const ent of entries) {
      if (!ent.isDirectory()) continue;
      if (ent.name.startsWith('.')) continue;
      const candidate = path.join(realBase, ent.name);
      if (isBlockedAbsolutePath(candidate)) continue;
      dirs.push({ name: ent.name, path: candidate });
    }
    dirs.sort((a, b) => a.name.localeCompare(b.name));
    const parent = path.dirname(realBase);
    sendRpcResult(ws, msg.id, {
      path: realBase,
      parent: parent !== realBase && !isBlockedAbsolutePath(parent) ? parent : null,
      exists: true,
      dirs: dirs.slice(0, 120),
    });
  } catch (err) {
    console.error(`[bridge/list_dirs] error: ${err.message}`);
    sendRpcError(ws, msg.id, -32603, err.message);
  }
}

async function handleBridgeGitStatus(ws, msg) {
  try {
    const params = msg.params && typeof msg.params === 'object' ? msg.params : {};
    const res = await getWorkspaceGitStatus({ cwd: params.cwd });
    sendRpcResult(ws, msg.id, res);
  } catch (err) {
    console.error(`[bridge/git_status] error: ${err.message}`);
    sendRpcError(ws, msg.id, -32603, err.message);
  }
}

async function handleBridgeListFiles(ws, msg) {
  try {
    const params = msg.params && typeof msg.params === 'object' ? msg.params : {};
    const res = await listWorkspaceFiles({
      cwd: params.cwd,
      query: params.query,
      limit: params.limit,
    });
    sendRpcResult(ws, msg.id, res);
  } catch (err) {
    console.error(`[bridge/list_files] error: ${err.message}`);
    sendRpcError(ws, msg.id, -32603, err.message);
  }
}

async function handleBridgeReadFile(ws, msg) {
  try {
    const params = msg.params && typeof msg.params === 'object' ? msg.params : {};
    const res = await readWorkspaceFile({
      cwd: params.cwd,
      filePath: params.path,
    });
    sendRpcResult(ws, msg.id, res);
  } catch (err) {
    console.error(`[bridge/read_file] error: ${err.message}`);
    sendRpcError(ws, msg.id, -32603, err.message);
  }
}

async function handleAcpMessage(msg, ws) {
  if (activeWs !== ws) return;
  try {
    await runtime.ensureConnected();
  } catch (err) {
    console.error(`[agy-bridge] runtime connect failed: ${err.message}`);
    sendRpcError(ws, msg.id, -32000, `Runtime unavailable: ${err.message}`);
    return;
  }

  const method = typeof msg?.method === 'string' ? msg.method : '';
  const params = msg?.params && typeof msg.params === 'object' ? msg.params : null;

  if (method === 'initialize' && params && runtime.lastInitResult) {
    sendRpcResult(ws, msg.id, runtime.lastInitResult);
    return;
  }

  if (method === 'session/load' && params) {
    const sid = typeof params.sessionId === 'string' ? params.sessionId : '';
    const forceRefresh = Boolean(params._bridgeRefresh);
    if ('_bridgeRefresh' in params) delete params._bridgeRefresh;

    if (sid && runtime.runningSessionIds.has(sid)) {
      console.log(`[agy-bridge] skip session/load sid=${sid}: prompt is currently running`);
      sendRpcError(ws, msg.id, -32001, 'Session is currently running; reload skipped to protect active turn');
      return;
    }

    const diskMtime = sid ? getTranscriptMtimeMs(sid) : 0;
    const prevMtime = sid ? runtime.loadedMtimes.get(sid) : undefined;
    if (sid && prevMtime !== undefined && (diskMtime > prevMtime || forceRefresh)) {
      if (runtime.runningSessionIds.size > 0) {
        console.log(`[agy-bridge] skip hot-restart sid=${sid}: ${runtime.runningSessionIds.size} prompt(s) in-flight`);
        if (diskMtime > prevMtime && ws.readyState === WebSocket.OPEN) {
          ws.send(
            JSON.stringify({
              jsonrpc: '2.0',
              method: 'bridge/notice',
              params: {
                code: 'external_update_deferred',
                sessionId: sid,
                message: '检测到外部会话更新，待当前后台任务结束后将自动同步',
              },
            }),
          );
        }
      } else {
        console.log(`[agy-bridge] hot-restart sid=${sid} force=${forceRefresh} mtime=${diskMtime} prev=${prevMtime}`);
        try {
          await runtime.requestHotRestart();
        } catch (err) {
          console.error(`[agy-bridge] hot-restart failed: ${err.message}`);
          sendRpcError(ws, msg.id, -32000, `Bridge hot-restart failed: ${err.message}`);
          return;
        }
        if (activeWs !== ws) return;
      }
    }

    if (sid) {
      runtime.loadedMtimes.set(sid, getTranscriptMtimeMs(sid));
    }
  } else if ((method === 'session/resume' || method === 'session/prompt') && params) {
    if ('_bridgeRefresh' in params) delete params._bridgeRefresh;
    const sid = typeof params.sessionId === 'string' ? params.sessionId : '';
    if (sid) {
      runtime.loadedMtimes.set(sid, getTranscriptMtimeMs(sid));
    }
  }

  runtime.sendAcpLine(JSON.stringify(msg));
}

const server = http.createServer((req, res) => {
  let pathname = '/';
  try {
    pathname = new URL(req.url || '/', 'http://localhost').pathname;
  } catch {
    // 非法 URL 路径统一走默认 426 响应
    pathname = '/';
  }
  if (req.method === 'GET' && pathname === '/healthz') {
    const body = JSON.stringify({
      ok: true,
      runtimeConnected: runtime.isConnected,
      version: BRIDGE_VERSION,
    });
    res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
    res.end(body);
    return;
  }
  res.writeHead(426, { 'Content-Type': 'text/plain' });
  res.end('Upgrade Required\n');
});
const wss = new WebSocketServer({ noServer: true, maxPayload: MAX_PAYLOAD_BYTES });
const allowedOrigins = parseAllowedOrigins();
const authLimiter = createAuthRateLimiter();
const heartbeat = startHeartbeat(wss);

server.on('upgrade', (req, socket, head) => {
  socket.on('error', () => socket.destroy());
  const decision = authorizeUpgradeRequest(req, {
    expectedToken,
    allowedOrigins,
    rateLimiter: authLimiter,
  });
  if (!decision.ok) {
    socket.end(formatHttpRejection(decision));
    return;
  }
  wss.handleUpgrade(req, socket, head, (ws) => wss.emit('connection', ws, req));
});

wss.on('connection', (ws, req) => {
  const rawId = req.headers['x-client-id'];
  const reqId = (Array.isArray(rawId) ? rawId[0] : rawId || '').trim() || crypto.randomUUID();

  if (activeWs && activeWs !== ws) {
    const prev = activeWs;
    activeWs = null;
    prev.close(1000, 'superseded');
  }
  activeWs = ws;
  clientAppState = 'foreground';

  ws.on('close', () => {
    if (activeWs === ws) {
      activeWs = null;
    }
  });
  ws.on('error', (err) => console.error(`[ws] ${err.message}`));

  const readyPromise = runtime
    .ensureConnected()
    .then((ready) => {
      if (activeWs !== ws || ws.readyState !== WebSocket.OPEN) return false;
      const wasAlive = Boolean(ready?.wasAlive);
      const isReconnect = Boolean(wasAlive && (lastClientId === reqId || lastClientId === ''));
      if (!isReconnect) {
        wsBuffer.length = 0;
        wsBufferBytes = 0;
        wsBufferTruncated = false;
      }
      lastClientId = reqId;

      const needsReconcile = Boolean(isReconnect && wsBufferTruncated);
      ws.send(
        JSON.stringify({
          type: isReconnect ? 'reconnect' : 'connected',
          clientId: reqId,
          ...(needsReconcile ? { needsReconcile: true } : {}),
          ...buildStatusPayload(),
        }),
      );
      if (isReconnect) {
        wsBufferTruncated = false;
      }

      const sentPermissionIds = new Set();
      if (isReconnect && wsBuffer.length > 0) {
        for (const line of wsBuffer) {
          try {
            const parsed = JSON.parse(line);
            if (parsed && typeof parsed === 'object' && 'id' in parsed && !('method' in parsed)) {
              continue;
            }
            if (
              parsed &&
              (parsed.method === 'session/request_permission' ||
                parsed.method === 'elicitation/create' ||
                parsed.method === 'session/elicitation') &&
              parsed.id !== undefined
            ) {
              sentPermissionIds.add(String(parsed.id));
            }
          } catch {
            // 非 JSON 原样透传
          }
          ws.send(line);
        }
        wsBuffer.length = 0;
        wsBufferBytes = 0;
      }

      // 无论冷启动还是桥接重启，凡有尚未回应的权限审批与问答表单请求，补发原始帧防卡片丢失卡死
      const pendingLines = [
        ...(Array.isArray(ready?.pendingPermissionLines) ? ready.pendingPermissionLines : []),
        ...(Array.isArray(ready?.pendingElicitationLines) ? ready.pendingElicitationLines : []),
      ];
      for (const permLine of pendingLines) {
        try {
          const parsed = JSON.parse(permLine);
          if (parsed && parsed.id !== undefined && sentPermissionIds.has(String(parsed.id))) {
            continue;
          }
        } catch {
          // 原样补发
        }
        ws.send(permLine);
      }
      return true;
    })
    .catch((err) => {
      console.error(`[agy-bridge] runtime ensure failed on connect: ${err.message}`);
      if (ws.readyState === WebSocket.OPEN) {
        ws.close(1011, 'runtime unavailable');
      }
      return false;
    });

  ws.on('message', (data) => {
    const text = data.toString('utf8').trim();
    if (!text) return;
    let msg;
    try {
      msg = JSON.parse(text);
    } catch (err) {
      console.error(`[ws] dropped invalid JSON frame: ${err.message}`);
      return;
    }

    if (msg && typeof msg === 'object' && msg.method === 'bridge/stats') {
      handleBridgeStats(ws, msg);
      return;
    }
    if (msg && typeof msg === 'object' && msg.method === 'bridge/quota') {
      handleBridgeQuota(ws, msg);
      return;
    }
    if (msg && typeof msg === 'object' && msg.method === 'bridge/notify_config') {
      handleBridgeNotifyConfig(ws, msg);
      return;
    }
    if (msg && typeof msg === 'object' && msg.method === 'bridge/client_state') {
      handleBridgeClientState(ws, msg);
      return;
    }
    if (msg && typeof msg === 'object' && msg.method === 'bridge/list_dirs') {
      handleBridgeListDirs(ws, msg);
      return;
    }
    if (msg && typeof msg === 'object' && msg.method === 'bridge/git_status') {
      handleBridgeGitStatus(ws, msg);
      return;
    }
    if (msg && typeof msg === 'object' && msg.method === 'bridge/list_files') {
      handleBridgeListFiles(ws, msg);
      return;
    }
    if (msg && typeof msg === 'object' && msg.method === 'bridge/read_file') {
      handleBridgeReadFile(ws, msg);
      return;
    }

    dispatchChain = dispatchChain
      .then(() => readyPromise)
      .then((ok) => (ok ? handleAcpMessage(msg, ws) : undefined))
      .catch((err) => console.error(`[agy-bridge] dispatch error: ${err.message}`));
  });
});

// 启动即预连接 runtime，第一时间接管重启窗口内缓存的 agy 输出与状态
runtime.ensureConnected().catch((err) => {
  console.warn(`[agy-bridge] initial runtime attach pending: ${err.message}`);
});

for (const sig of ['SIGINT', 'SIGTERM']) {
  process.on(sig, () => {
    // 绝不终止 runtime_daemon 中的 agy acp 进程！仅优雅断开本桥接连接让 systemd 秒级重启。
    heartbeat.stop();
    if (activeWs && activeWs.readyState === WebSocket.OPEN) {
      activeWs.close(1012, 'bridge restarting');
    }
    runtime.close();
    server.close(() => process.exit(0));
    setTimeout(() => process.exit(0), 1500).unref();
  });
}

server.listen(PORT, HOST, () => console.log(`agy-acp-bridge listening on ${HOST}:${PORT}`));

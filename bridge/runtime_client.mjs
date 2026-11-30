/**
 * 本地 Unix Socket 客户端：连接到常驻 agy-acp-runtime.service 守护进程。
 * 当上层 agy-acp-bridge.service 重启时，本客户端仅断开 socket，绝不影响对端运行的 agy acp 进程。
 */
import net from 'node:net';

const DEFAULT_SOCK_PATH = '/run/agy-acp-bridge/acp.sock';
const MAX_LINE_BYTES = 16 * 1024 * 1024;
const CONTROL_TIMEOUT_MS = 20000;

export class RuntimeClient {
  constructor({
    sockPath = process.env.AGY_RUNTIME_SOCK || DEFAULT_SOCK_PATH,
    onAcpOut,
    onStatus,
    onDeferredTurnSettled,
    onChildRestarted,
    onChildExited,
    onReady,
  }) {
    this.sockPath = sockPath;
    this.onAcpOut = onAcpOut;
    this.onStatus = onStatus;
    this.onDeferredTurnSettled = onDeferredTurnSettled;
    this.onChildRestarted = onChildRestarted;
    this.onChildExited = onChildExited;
    this.onReady = onReady;

    this.socket = null;
    this.connectPromise = null;
    this.readyWaiters = [];
    this.hotRestartPending = new Map();
    this.reqSeq = 0;
    this.closing = false;

    this.runningSessionIds = new Set();
    this.pendingPermissionSessionIds = new Set();
    this.pendingPermissionLines = [];
    this.pendingElicitationLines = [];
    this.loadedMtimes = new Map();
    this.lastChildPid = null;
    this.lastInitResult = null;
    this.bufferTruncated = false;
    this.reconnectTimer = null;
    this.hadDisconnect = false;
  }

  get isConnected() {
    return Boolean(this.socket && !this.socket.destroyed && this.socket.writable);
  }

  async ensureConnected() {
    if (this.isConnected) {
      return this._sendEnsure();
    }
    if (!this.connectPromise) {
      this.connectPromise = this._connect().finally(() => {
        this.connectPromise = null;
      });
    }
    await this.connectPromise;
    return this._sendEnsure();
  }

  _connect() {
    return new Promise((resolve, reject) => {
      const sock = net.createConnection({ path: this.sockPath });
      let settled = false;
      let buf = '';

      sock.setEncoding('utf8');
      sock.once('connect', () => {
        settled = true;
        if (this.reconnectTimer) {
          clearTimeout(this.reconnectTimer);
          this.reconnectTimer = null;
        }
        this.socket = sock;
        resolve();
      });
      sock.on('error', (err) => {
        if (!settled) {
          settled = true;
          reject(err);
        } else if (!this.closing) {
          console.error(`[runtime-client] socket error: ${err.message}`);
        }
      });
      sock.on('data', (chunk) => {
        if (this.socket !== sock) return;
        buf += chunk;
        if (buf.length > MAX_LINE_BYTES) {
          console.error('[runtime-client] buffer overflow, clearing');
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
            continue;
          }
          this._handleFrame(frame);
        }
      });
      sock.on('close', () => {
        if (this.socket === sock) {
          this.socket = null;
          // Unix Socket 断开后清空过期状态快照，待重连拿到最新 ready 再对齐
          this.loadedMtimes.clear();
          this.lastInitResult = null;
          this.bufferTruncated = false;
          this.pendingPermissionLines = [];
          this.pendingElicitationLines = [];
          this._applyStatus([], []);
        }
        for (const w of this.readyWaiters.splice(0)) {
          clearTimeout(w.timer);
          w.reject(new Error('runtime socket closed'));
        }
        for (const [id, p] of this.hotRestartPending.entries()) {
          clearTimeout(p.timer);
          p.reject(new Error('runtime socket closed'));
          this.hotRestartPending.delete(id);
        }
        if (!this.closing) {
          this.hadDisconnect = true;
          this._scheduleReconnect();
        }
      });
    });
  }

  _scheduleReconnect() {
    if (this.closing || this.reconnectTimer || this.isConnected) return;
    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = null;
      if (this.closing || this.isConnected) return;
      this.ensureConnected().catch(() => {
        if (!this.closing) this._scheduleReconnect();
      });
    }, 2000);
    this.reconnectTimer.unref();
  }

  _sendEnsure() {
    return new Promise((resolve, reject) => {
      if (!this.isConnected) {
        reject(new Error('runtime socket not connected'));
        return;
      }
      const timer = setTimeout(() => {
        const idx = this.readyWaiters.indexOf(entry);
        if (idx >= 0) this.readyWaiters.splice(idx, 1);
        reject(new Error('runtime ensure timeout'));
      }, CONTROL_TIMEOUT_MS);
      timer.unref();
      const entry = { resolve, reject, timer };
      this.readyWaiters.push(entry);
      this.socket.write(`${JSON.stringify({ __ctrl: 'ensure' })}\n`);
    });
  }

  async requestHotRestart() {
    await this.ensureConnected();
    const id = ++this.reqSeq;
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.hotRestartPending.delete(id);
        reject(new Error('runtime hot_restart timeout'));
      }, CONTROL_TIMEOUT_MS);
      timer.unref();
      this.hotRestartPending.set(id, { resolve, reject, timer });
      this.socket.write(`${JSON.stringify({ __ctrl: 'hot_restart', id })}\n`);
    });
  }

  sendAcpLine(line) {
    if (!this.isConnected) return false;
    this.socket.write(`${JSON.stringify({ __ctrl: 'acp', line })}\n`);
    return true;
  }

  _applyStatus(running, pendingPerm) {
    this.runningSessionIds = new Set(Array.isArray(running) ? running : []);
    this.pendingPermissionSessionIds = new Set(Array.isArray(pendingPerm) ? pendingPerm : []);
  }

  _handleFrame(frame) {
    if (!frame || typeof frame !== 'object') return;
    const ctrl = frame.__ctrl;

    if (ctrl === 'ready') {
      this._applyStatus(frame.runningSessionIds, frame.pendingPermissionSessionIds);
      this.lastInitResult = frame.lastInitResult || null;
      this.bufferTruncated = Boolean(frame.bufferTruncated);
      this.pendingPermissionLines = Array.isArray(frame.pendingPermissionLines)
        ? frame.pendingPermissionLines.filter((v) => typeof v === 'string' && v.length > 0)
        : [];
      this.pendingElicitationLines = Array.isArray(frame.pendingElicitationLines)
        ? frame.pendingElicitationLines.filter((v) => typeof v === 'string' && v.length > 0)
        : [];
      this.loadedMtimes.clear();
      if (frame.loadedMtimes && typeof frame.loadedMtimes === 'object') {
        for (const [k, v] of Object.entries(frame.loadedMtimes)) {
          if (typeof v === 'number') this.loadedMtimes.set(k, v);
        }
      }
      const afterSocketDrop = this.hadDisconnect;
      this.hadDisconnect = false;
      const nextChildPid = typeof frame.childPid === 'number' ? frame.childPid : null;
      const childChanged =
        afterSocketDrop &&
        (!frame.wasAlive ||
          (this.lastChildPid !== null && nextChildPid !== null && nextChildPid !== this.lastChildPid));
      if (nextChildPid !== null) {
        this.lastChildPid = nextChildPid;
      }
      const readyPayload = {
        ...frame,
        afterSocketDrop,
        childChanged,
        bufferTruncated: this.bufferTruncated,
        pendingPermissionLines: [...this.pendingPermissionLines],
        pendingElicitationLines: [...this.pendingElicitationLines],
      };
      this.onReady?.(readyPayload);
      for (const w of this.readyWaiters.splice(0)) {
        clearTimeout(w.timer);
        w.resolve(readyPayload);
      }
      return;
    }

    if (ctrl === 'status') {
      this._applyStatus(frame.runningSessionIds, frame.pendingPermissionSessionIds);
      this.onStatus?.(
        Array.from(this.runningSessionIds),
        Array.from(this.pendingPermissionSessionIds),
      );
      return;
    }

    if (ctrl === 'hot_restart_result') {
      const pending = this.hotRestartPending.get(frame.id);
      if (pending) {
        this.hotRestartPending.delete(frame.id);
        clearTimeout(pending.timer);
        if (frame.error) {
          pending.reject(new Error(frame.error));
        } else {
          pending.resolve(frame);
        }
      }
      return;
    }

    if (ctrl === 'deferred_turn_settled') {
      this.onDeferredTurnSettled?.(frame);
      return;
    }

    if (ctrl === 'child_restarted') {
      this.loadedMtimes.clear();
      this.pendingPermissionLines = [];
      this.pendingElicitationLines = [];
      this._applyStatus([], []);
      this.onChildRestarted?.();
      return;
    }

    if (ctrl === 'child_exited') {
      this.loadedMtimes.clear();
      this.lastInitResult = null;
      this.bufferTruncated = false;
      this.pendingPermissionLines = [];
      this.pendingElicitationLines = [];
      this._applyStatus([], []);
      this.onChildExited?.(frame.code, frame.signal);
      return;
    }

    if (ctrl === 'acp_out' && typeof frame.line === 'string') {
      this.onAcpOut?.(frame.line, frame.meta || null);
    }
  }

  close() {
    this.closing = true;
    if (this.reconnectTimer) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = null;
    }
    if (this.socket) {
      try {
        this.socket.end();
        this.socket.destroy();
      } catch {
        // 连接关闭收尾阶段忽略重复销毁异常
      }
      this.socket = null;
    }
  }
}

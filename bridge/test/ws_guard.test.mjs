/**
 * ws_guard.mjs 单元测试：心跳超时回收、Origin 白名单校验、单 IP 401 滑动限流及升级守卫集成校验。
 */
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { EventEmitter } from 'node:events';
import { WebSocketServer, WebSocket } from 'ws';
import {
  authorizeUpgradeRequest,
  createAuthRateLimiter,
  formatHttpRejection,
  isBearerAuthorized,
  isOriginAllowed,
  parseAllowedOrigins,
  startHeartbeat,
} from '../ws_guard.mjs';

describe('ws_guard Origin 校验与 Bearer 鉴权', () => {
  it('默认放行无 Origin 头的原生客户端，拒绝未知浏览器 Origin', () => {
    const emptyAllow = parseAllowedOrigins('');
    assert.equal(isOriginAllowed(undefined, emptyAllow), true);
    assert.equal(isOriginAllowed('', emptyAllow), true);
    assert.equal(isOriginAllowed('   ', emptyAllow), true);
    assert.equal(isOriginAllowed('https://evil.example.com', emptyAllow), false);
    assert.equal(isOriginAllowed('null', emptyAllow), false);
  });

  it('支持 ALLOWED_ORIGINS 逗号分隔白名单并规范化尾斜杠', () => {
    const allowed = parseAllowedOrigins('https://app.example.com/, http://localhost:5173');
    assert.equal(isOriginAllowed('https://app.example.com', allowed), true);
    assert.equal(isOriginAllowed('http://localhost:5173', allowed), true);
    assert.equal(isOriginAllowed('https://other.example.com', allowed), false);
  });

  it('恒定时间校验 Bearer Token', () => {
    const expected = Buffer.from('secret-token-value', 'utf8');
    assert.equal(isBearerAuthorized('Bearer secret-token-value', expected), true);
    assert.equal(isBearerAuthorized('bearer  secret-token-value ', expected), true);
    assert.equal(isBearerAuthorized('Bearer wrong-token', expected), false);
    assert.equal(isBearerAuthorized('Basic abc', expected), false);
    assert.equal(isBearerAuthorized(undefined, expected), false);
  });
});

describe('ws_guard 单 IP 滑动窗口 401 限流与心跳回收', () => {
  it('60 秒内超过 15 次 401 失败后返回 429 并附带 Retry-After，窗口滑过后恢复', () => {
    let now = 1_000_000;
    const limiter = createAuthRateLimiter({
      windowMs: 60_000,
      maxFailures: 15,
      nowFn: () => now,
    });
    const expectedToken = Buffer.from('valid-token', 'utf8');
    const makeBadReq = (ip = '192.0.2.50') => ({
      url: '/acp',
      headers: { authorization: 'Bearer wrong' },
      socket: { remoteAddress: ip },
    });

    for (let i = 1; i <= 15; i += 1) {
      const dec = authorizeUpgradeRequest(makeBadReq(), {
        expectedToken,
        rateLimiter: limiter,
      });
      assert.equal(dec.ok, false);
      assert.equal(dec.statusCode, 401, `第 ${i} 次失败应返回 401`);
    }

    const blocked = authorizeUpgradeRequest(makeBadReq(), {
      expectedToken,
      rateLimiter: limiter,
    });
    assert.equal(blocked.ok, false);
    assert.equal(blocked.statusCode, 429);
    assert.ok(Number(blocked.headers['Retry-After']) >= 1);

    // 其他 IP 不受影响
    const otherIp = authorizeUpgradeRequest(
      {
        url: '/',
        headers: { authorization: 'Bearer valid-token' },
        socket: { remoteAddress: '192.0.2.51' },
      },
      { expectedToken, rateLimiter: limiter },
    );
    assert.equal(otherIp.ok, true);

    // 滑出 60 秒窗口后自动解封
    now += 61_000;
    const recovered = authorizeUpgradeRequest(
      {
        url: '/acp',
        headers: { authorization: 'Bearer valid-token' },
        socket: { remoteAddress: '192.0.2.50' },
      },
      { expectedToken, rateLimiter: limiter },
    );
    assert.equal(recovered.ok, true);
  });

  it('startHeartbeat 周期发送 ping，收到 pong 保留连接，未回 pong 即 terminate 回收', async () => {
    class MockWs extends EventEmitter {
      constructor(autoPong) {
        super();
        this.readyState = 1;
        this.autoPong = autoPong;
        this.pingCount = 0;
        this.terminated = false;
      }
      ping() {
        this.pingCount += 1;
        if (this.autoPong) {
          queueMicrotask(() => this.emit('pong'));
        }
      }
      terminate() {
        this.terminated = true;
        this.readyState = 3;
      }
    }

    const wss = new EventEmitter();
    const healthyWs = new MockWs(true);
    const zombieWs = new MockWs(false);
    wss.clients = new Set([healthyWs, zombieWs]);

    const hb = startHeartbeat(wss, { intervalMs: 25 });
    try {
      await new Promise((r) => setTimeout(r, 90));
      assert.ok(healthyWs.pingCount >= 2);
      assert.equal(healthyWs.terminated, false);
      assert.equal(zombieWs.terminated, true);
    } finally {
      hb.stop();
    }
  });

  it('HTTP 升级同时放行 / 与 /acp，拒绝未知路径与非法 Origin', async () => {
    const expectedToken = Buffer.from('bridge-test-token', 'utf8');
    const allowedOrigins = parseAllowedOrigins('https://trusted.example.com');
    const rateLimiter = createAuthRateLimiter();

    const server = http.createServer((req, res) => {
      const pathname = new URL(req.url || '/', 'http://localhost').pathname;
      if (req.method === 'GET' && pathname === '/healthz') {
        res.writeHead(200, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ ok: true, runtimeConnected: false, version: '0.12.0' }));
        return;
      }
      res.writeHead(426);
      res.end('Upgrade Required');
    });
    const wss = new WebSocketServer({ noServer: true });
    wss.on('connection', (ws) => ws.send('hello'));

    server.on('upgrade', (req, socket, head) => {
      const dec = authorizeUpgradeRequest(req, { expectedToken, allowedOrigins, rateLimiter });
      if (!dec.ok) {
        socket.end(formatHttpRejection(dec));
        return;
      }
      wss.handleUpgrade(req, socket, head, (ws) => wss.emit('connection', ws, req));
    });

    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
    const { port } = server.address();

    try {
      const healthzRes = await fetch(`http://127.0.0.1:${port}/healthz`);
      assert.equal(healthzRes.status, 200);
      assert.deepEqual(await healthzRes.json(), { ok: true, runtimeConnected: false, version: '0.12.0' });

      const healthRes = await fetch(`http://127.0.0.1:${port}/health`);
      assert.equal(healthRes.status, 426);

      // 测试 / 与 /acp 均可连接
      for (const pathSuffix of ['/', '/acp']) {
        const msg = await new Promise((resolve, reject) => {
          const client = new WebSocket(`ws://127.0.0.1:${port}${pathSuffix}`, {
            headers: { Authorization: 'Bearer bridge-test-token' },
          });
          client.once('message', (data) => {
            client.close();
            resolve(data.toString('utf8'));
          });
          client.once('error', reject);
        });
        assert.equal(msg, 'hello');
      }

      // 未知浏览器 Origin 应被 403 拒绝
      const originErr = await new Promise((resolve) => {
        const client = new WebSocket(`ws://127.0.0.1:${port}/acp`, {
          headers: {
            Authorization: 'Bearer bridge-test-token',
            Origin: 'https://untrusted.example.com',
          },
        });
        client.once('unexpected-response', (_req, res) => {
          resolve(res.statusCode);
        });
      });
      assert.equal(originErr, 403);
    } finally {
      wss.close();
      await new Promise((resolve) => server.close(resolve));
    }
  });
});

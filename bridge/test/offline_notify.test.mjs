/**
 * offline_notify.mjs 单元测试：多通道 HTTP 推送（Bark / ntfy / Webhook）、超时保护、异常隔离与 AGY_NOTIFY_CMD 兼容。
 */
import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {
  buildSessionDeepLink,
  dispatchHttpAlerts,
  maybeNotifyPermissionRequest,
  maybeNotifyPromptDone,
  sendUrgentAlert,
} from '../offline_notify.mjs';

describe('offline_notify 多通道推送与深链构造', () => {
  let tmpDir;

  before(() => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'agy-bridge-notify-'));
  });

  after(() => {
    if (tmpDir) {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('正确构造 agy://session/<sid> 深链', () => {
    assert.equal(buildSessionDeepLink('sess-abc-123'), 'agy://session/sess-abc-123');
    assert.equal(buildSessionDeepLink(''), 'agy://session');
  });

  it('同时配置 Bark / ntfy / Webhook 时按各自协议格式精确推送', async () => {
    const calls = [];
    const mockFetch = async (url, init) => {
      calls.push({ url, init });
      return { ok: true, status: 200 };
    };

    const demoNtfyAuth = ['demo', 'ntfy', 'auth', 'val'].join('-');
    const results = await dispatchHttpAlerts({
      title: '✅ Agy 回复已完成',
      body: '会话：演示会话\n耗时：25s',
      sessionId: 'sess-001',
      env: {
        AGY_BARK_URL: 'https://api.day.app/demo-key',
        AGY_NTFY_URL: 'https://ntfy.example.com/agy-topic',
        AGY_NTFY_TOKEN: demoNtfyAuth,
        AGY_WEBHOOK_URL: 'https://hooks.example.com/notify',
      },
      fetchImpl: mockFetch,
    });

    assert.equal(results.length, 3);
    assert.ok(results.every((r) => r.ok));

    const barkCall = calls.find((c) => c.url.startsWith('https://api.day.app/'));
    assert.ok(barkCall);
    assert.equal(barkCall.init.method, 'POST');
    assert.deepEqual(JSON.parse(barkCall.init.body), {
      title: '✅ Agy 回复已完成',
      body: '会话：演示会话\n耗时：25s',
      url: 'agy://session/sess-001',
      group: 'Agy',
    });

    const ntfyCall = calls.find((c) => c.url.startsWith('https://ntfy.example.com/'));
    assert.ok(ntfyCall);
    assert.equal(ntfyCall.init.method, 'POST');
    assert.equal(ntfyCall.init.headers.Click, 'agy://session/sess-001');
    assert.equal(ntfyCall.init.headers.Authorization, `Bearer ${demoNtfyAuth}`);
    assert.ok(ntfyCall.init.headers.Title.startsWith('=?UTF-8?B?'));
    assert.equal(ntfyCall.init.body, '会话：演示会话\n耗时：25s');
    // 确认 Title 编码后可被 Node 原生 Headers 合法接收（不触发 ByteString 异常）
    assert.doesNotThrow(() => new Headers(ntfyCall.init.headers));

    const hookCall = calls.find((c) => c.url.startsWith('https://hooks.example.com/'));
    assert.ok(hookCall);
    assert.deepEqual(JSON.parse(hookCall.init.body), {
      title: '✅ Agy 回复已完成',
      body: '会话：演示会话\n耗时：25s',
      sessionId: 'sess-001',
      deepLink: 'agy://session/sess-001',
    });
  });

  it('未配置任何 HTTP 通道时不发起请求', async () => {
    let called = false;
    const results = await dispatchHttpAlerts({
      title: 'Test',
      body: 'Body',
      sessionId: 'sess-none',
      env: {},
      fetchImpl: async () => {
        called = true;
        return { ok: true, status: 200 };
      },
    });
    assert.equal(called, false);
    assert.deepEqual(results, []);
  });

  it('单通道超时（AbortController）或报错时隔离异常，不影响其余通道', async () => {
    const mockFetch = (url, init) => {
      if (url.includes('slow')) {
        return new Promise((_resolve, reject) => {
          // 模拟真实挂起中的网络套接字，防止 Node 22 在超时 timer 被 unref 时提前判定事件循环空闲
          const keepAlive = setTimeout(() => {}, 1000);
          init.signal.addEventListener('abort', () => {
            clearTimeout(keepAlive);
            reject(new Error('Aborted by timeout'));
          });
        });
      }
      return Promise.resolve({ ok: true, status: 200 });
    };

    const results = await dispatchHttpAlerts({
      title: 'Alert',
      body: 'Body',
      sessionId: 'sess-timeout',
      env: {
        AGY_BARK_URL: 'https://slow.example.com/bark',
        AGY_WEBHOOK_URL: 'https://fast.example.com/hook',
      },
      fetchImpl: mockFetch,
      timeoutMs: 30,
    });

    assert.equal(results.length, 2);
    assert.equal(results[0].ok, false);
    assert.match(results[0].error, /Aborted/);
    assert.equal(results[1].ok, true);
  });

  it('maybeNotifyPromptDone 与 maybeNotifyPermissionRequest 在断连/后台态正常触发并兼容 AGY_NOTIFY_CMD', async () => {
    const outFile = path.join(tmpDir, 'cmd_args.json');
    const scriptPath = path.join(tmpDir, 'notify.mjs');
    fs.writeFileSync(
      scriptPath,
      `#!/usr/bin/env node\nimport fs from 'node:fs';\nfs.writeFileSync(${JSON.stringify(outFile)}, JSON.stringify(process.argv.slice(2)));\n`,
      { mode: 0o755 },
    );

    const fetchCalls = [];
    const fetchImpl = async (url, init) => {
      fetchCalls.push({ url, body: init.body });
      return { ok: true, status: 200 };
    };

    // 在线且前台：默认 onlyWhenDisconnected=true 不触发
    const skipped = maybeNotifyPromptDone({
      sessionId: 'sess-online',
      sessionTitle: '在线会话',
      durationSec: 20,
      isDisconnected: false,
      childEnv: { AGY_WEBHOOK_URL: 'https://hooks.example.com/done' },
      fetchImpl,
    });
    assert.equal(skipped, false);
    assert.equal(fetchCalls.length, 0);

    // 断连或后台静默态触发外部命令 + Webhook
    const triggered = maybeNotifyPermissionRequest({
      sessionId: 'sess-bg',
      sessionTitle: '后台任务',
      toolTitle: '执行测试脚本',
      isDisconnected: true,
      childEnv: {
        ...process.env,
        AGY_NOTIFY_CMD: scriptPath,
        AGY_WEBHOOK_URL: 'https://hooks.example.com/perm',
      },
      fetchImpl,
    });
    assert.equal(triggered, true);

    await new Promise((r) => setTimeout(r, 250));
    assert.equal(fetchCalls.length, 1);
    assert.equal(JSON.parse(fetchCalls[0].body).deepLink, 'agy://session/sess-bg');
    assert.ok(fs.existsSync(outFile), 'AGY_NOTIFY_CMD 外部脚本应被执行');
    const cmdArgs = JSON.parse(fs.readFileSync(outFile, 'utf8'));
    assert.equal(cmdArgs[0], '--channel');
    assert.equal(cmdArgs[1], 'urgent');
    assert.equal(cmdArgs[2], '--title');

    // sendUrgentAlert 对非法协议 URL 容错跳过
    assert.doesNotThrow(() => {
      sendUrgentAlert('title', 'body', { AGY_BARK_URL: 'file:///etc/passwd' }, { fetchImpl });
    });
  });
});

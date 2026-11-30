/**
 * qr_ascii.mjs 与 pair.mjs 单元测试：QR 编码矩阵结构、Unicode 半块渲染、.env 读取与 TTY 安全拦截。
 */
import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { encodeQrMatrix, renderQrAscii } from '../qr_ascii.mjs';
import { buildConnectUri, loadBridgeEnv, parseEnvFile, runPairCli } from '../pair.mjs';

describe('qr_ascii 纯 JS Byte-mode QR 编码与渲染', () => {
  it('生成合规尺寸、定位图案、时序线与固定深色模块的矩阵', () => {
    const sampleParam = '0'.repeat(32);
    const uri = `agy://connect?host=192.0.2.10%3A8795&token=${sampleParam}`;
    const qr = encodeQrMatrix(uri);
    assert.ok(qr.version >= 3 && qr.version <= 14);
    assert.equal(qr.size, 4 * qr.version + 17);
    assert.equal(qr.modules.length, qr.size);

    // 校验左上角 7x7 Finder Pattern 边框全 1、内环全 0、中心 3x3 全 1
    for (let i = 0; i < 7; i += 1) {
      assert.equal(qr.modules[0][i], 1);
      assert.equal(qr.modules[6][i], 1);
      assert.equal(qr.modules[i][0], 1);
      assert.equal(qr.modules[i][6], 1);
      assert.equal(qr.modules[0][qr.size - 7 + i], 1);
      assert.equal(qr.modules[qr.size - 7][i], 1);
    }
    assert.equal(qr.modules[3][3], 1);
    assert.equal(qr.modules[1][1], 0);
    // 校验固定深色模块 (4*V + 9, 8)
    assert.equal(qr.modules[4 * qr.version + 9][8], 1);
    // 校验第 6 行与第 6 列时序图案交替
    for (let c = 8; c < qr.size - 8; c += 1) {
      assert.equal(qr.modules[6][c], c % 2 === 0 ? 1 : 0);
      assert.equal(qr.modules[c][6], c % 2 === 0 ? 1 : 0);
    }
  });

  it('Unicode 上下半块渲染仅包含 █ ▀ ▄ 空格且行高与静区对齐', () => {
    const qr = encodeQrMatrix('https://example.com/pair');
    const quietZone = 2;
    const ascii = renderQrAscii(qr, { quietZone });
    const lines = ascii.split('\n');
    const expectedRows = Math.ceil((qr.size + quietZone * 2) / 2);
    assert.equal(lines.length, expectedRows);
    assert.equal(lines[0].length, qr.size + quietZone * 2);
    assert.match(ascii, /^[█▀▄ \n]+$/);
    // 顶部静区行（2 行浅色合并为 1 行全 █）
    assert.equal(lines[0], '█'.repeat(qr.size + quietZone * 2));
  });

  it('支持长配对链接（含 cwd 与 64 位 Hex Token）自动升版编码', () => {
    const longUri =
      'agy://connect?host=198.51.100.42%3A8795&token=' +
      'a'.repeat(64) +
      '&cwd=%2Fhome%2Fdeveloper%2Fprojects%2Fagy-mobile-workspace';
    const qr = encodeQrMatrix(longUri);
    assert.ok(qr.version >= 6);
    assert.equal(qr.modules.length, 4 * qr.version + 17);
  });
});

describe('pair.mjs 环境加载、Deep Link 构造与 TTY 防护', () => {
  let tmpDir;

  before(() => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'agy-bridge-pair-'));
  });

  after(() => {
    if (tmpDir) {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('parseEnvFile 与 loadBridgeEnv 正确读取 .env 且不覆盖已有环境变量', () => {
    const parsed = parseEnvFile(`
# 注释
BIND_HOST="192.0.2.20"
export BIND_PORT='9001'
AGY_ACP_BEARER_TOKEN=tok-from-file
DEFAULT_CWD=/srv/workspaces
`);
    assert.equal(parsed.BIND_HOST, '192.0.2.20');
    assert.equal(parsed.BIND_PORT, '9001');

    const envFile = path.join(tmpDir, '.env');
    fs.writeFileSync(
      envFile,
      'BIND_HOST=192.0.2.20\nBIND_PORT=9001\nAGY_ACP_BEARER_TOKEN=file-token\nDEFAULT_CWD=/srv/work\n',
    );
    const merged = loadBridgeEnv({
      envPath: envFile,
      baseEnv: { BIND_HOST: '198.51.100.5' },
    });
    assert.equal(merged.BIND_HOST, '198.51.100.5');
    assert.equal(merged.BIND_PORT, '9001');
    assert.equal(merged.AGY_ACP_BEARER_TOKEN, 'file-token');
    assert.equal(merged.DEFAULT_CWD, '/srv/work');
  });

  it('buildConnectUri 生成紧凑 agy://connect 链接并兼容 IPv6', () => {
    const uri = buildConnectUri({
      bindHost: '192.0.2.8',
      bindPort: '8795',
      token: 'my-secret-token',
    });
    const parsed = new URL(uri);
    assert.equal(parsed.protocol, 'agy:');
    assert.equal(parsed.host, 'connect');
    assert.equal(parsed.searchParams.get('host'), '192.0.2.8:8795');
    assert.equal(parsed.searchParams.get('token'), 'my-secret-token');
    assert.equal(parsed.searchParams.has('cwd'), false);

    const v6Uri = buildConnectUri({
      bindHost: 'fd00::1',
      bindPort: '8795',
      token: 'tok6',
      defaultCwd: '/srv/app',
    });
    const parsedV6 = new URL(v6Uri);
    assert.equal(parsedV6.searchParams.get('host'), '[fd00::1]:8795');
    assert.equal(parsedV6.searchParams.get('cwd'), '/srv/app');
  });

  it('非 TTY 默认拒绝打印令牌，传入 --print 时允许输出并附带清屏提示', async () => {
    const envFile = path.join(tmpDir, 'pair.env');
    fs.writeFileSync(
      envFile,
      'BIND_HOST=192.0.2.33\nBIND_PORT=8795\nAGY_ACP_BEARER_TOKEN=test-pair-token-123\n',
    );

    const makeStream = (isTTY) => {
      let buf = '';
      return {
        isTTY,
        write(chunk) {
          buf += String(chunk);
        },
        readAll() {
          return buf;
        },
      };
    };

    const nonTtyOut = makeStream(false);
    const nonTtyErr = makeStream(false);
    const denied = await runPairCli({
      argv: [],
      env: {},
      envPath: envFile,
      stdout: nonTtyOut,
      stderr: nonTtyErr,
    });
    assert.equal(denied.ok, false);
    assert.equal(denied.exitCode, 1);
    assert.equal(nonTtyOut.readAll(), '');
    assert.match(nonTtyErr.readAll(), /--print/);

    const printOut = makeStream(false);
    const printErr = makeStream(false);
    const printed = await runPairCli({
      argv: ['--print'],
      env: {},
      envPath: envFile,
      stdout: printOut,
      stderr: printErr,
    });
    assert.equal(printed.ok, true);
    assert.equal(printed.exitCode, 0);
    const text = printOut.readAll();
    assert.match(text, /agy:\/\/connect\?/);
    assert.match(text, /按回车或 60 秒后自动清屏/);
    assert.match(text, /[█▀▄]/);
  });
});

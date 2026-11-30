/**
 * 终端交互式扫码配对工具（npm run pair / node pair.mjs）。
 *
 * 职责：
 * 1) 从当前环境变量或同目录 .env 文件读取 BIND_HOST、BIND_PORT、AGY_ACP_BEARER_TOKEN 与 DEFAULT_CWD；
 * 2) 构造紧凑的 agy://connect?host=...&token=... 配对深链，并渲染纯文本 Unicode 二维码；
 * 3) 安全防护：默认要求交互终端（stdout.isTTY），禁止在非 TTY 管道日志中意外泄露令牌；
 *    确需非交互输出供脚本或单测核验时，需显式传入 --print 参数；
 * 4) 交互展示后等待按回车或 60 秒超时自动发送清屏与回滚缓冲擦除序列（\x1b[2J\x1b[3J\x1b[H）。
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { renderQrAscii } from './qr_ascii.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
export const DEFAULT_CLEAR_DELAY_MS = 60 * 1000;
export const CLEAR_SCREEN_SEQUENCE = '\x1b[2J\x1b[3J\x1b[H';

/**
 * 解析 .env 文本内容为键值对象，自动忽略注释行、空行与可选引号。
 */
export function parseEnvFile(content) {
  const result = {};
  const lines = String(content || '').split(/\r?\n/);
  for (const rawLine of lines) {
    const trimmed = rawLine.trim();
    if (!trimmed || trimmed.startsWith('#')) continue;
    const withoutExport = trimmed.startsWith('export ') ? trimmed.slice(7).trim() : trimmed;
    const eqIdx = withoutExport.indexOf('=');
    if (eqIdx <= 0) continue;
    const key = withoutExport.slice(0, eqIdx).trim();
    if (!/^[A-Za-z_][A-Za-z0-9_]*$/.test(key)) continue;
    let val = withoutExport.slice(eqIdx + 1).trim();
    if (
      (val.startsWith('"') && val.endsWith('"') && val.length >= 2) ||
      (val.startsWith("'") && val.endsWith("'") && val.length >= 2)
    ) {
      val = val.slice(1, -1);
    }
    result[key] = val;
  }
  return result;
}

/**
 * 合并环境变量与 bridge/.env 文件（已有进程环境变量优先，不覆盖）。
 */
export function loadBridgeEnv({
  envPath = path.join(__dirname, '.env'),
  baseEnv = process.env,
} = {}) {
  const merged = { ...(baseEnv || {}) };
  try {
    if (envPath && fs.existsSync(envPath)) {
      const fileVars = parseEnvFile(fs.readFileSync(envPath, 'utf8'));
      for (const [k, v] of Object.entries(fileVars)) {
        if (merged[k] === undefined || String(merged[k]).trim() === '') {
          merged[k] = v;
        }
      }
    }
  } catch (err) {
    console.warn(`[pair] 读取环境文件失败（已忽略）: ${err.message}`);
  }
  return merged;
}

/**
 * 构造紧凑的 agy://connect 配对深链。
 */
export function buildConnectUri({
  bindHost = '127.0.0.1',
  bindPort = '8795',
  token = '',
  defaultCwd = '',
} = {}) {
  const cleanToken = String(token || '').trim();
  if (!cleanToken) {
    throw new Error('缺少 AGY_ACP_BEARER_TOKEN，无法生成配对二维码');
  }
  const rawHost = String(bindHost || '').trim() || '127.0.0.1';
  const rawPort = String(bindPort || '').trim() || '8795';
  const hostAuthority = rawHost.includes(':') && !rawHost.startsWith('[')
    ? `[${rawHost}]:${rawPort}`
    : `${rawHost}:${rawPort}`;

  const params = new URLSearchParams();
  params.set('host', hostAuthority);
  params.set('token', cleanToken);
  const cleanCwd = String(defaultCwd || '').trim();
  if (cleanCwd) {
    params.set('cwd', cleanCwd);
  }
  return `agy://connect?${params.toString()}`;
}

/**
 * 执行扫码配对 CLI 主逻辑（支持通过参数注入 I/O 以便单元测试）。
 */
export async function runPairCli({
  argv = process.argv.slice(2),
  env = process.env,
  envPath = path.join(__dirname, '.env'),
  stdout = process.stdout,
  stderr = process.stderr,
  stdin = process.stdin,
  clearDelayMs = DEFAULT_CLEAR_DELAY_MS,
} = {}) {
  const args = Array.isArray(argv) ? argv : [];
  const printMode = args.includes('--print');
  const isTty = Boolean(stdout?.isTTY);

  if (!isTty && !printMode) {
    stderr.write(
      '错误：当前标准输出不是交互终端（TTY），为防止凭据写入日志已拒绝输出；如需非交互检查请添加 --print 参数。\n',
    );
    return { ok: false, exitCode: 1, reason: 'non_tty' };
  }

  const mergedEnv = loadBridgeEnv({ envPath, baseEnv: env });
  let uri;
  try {
    uri = buildConnectUri({
      bindHost: mergedEnv.BIND_HOST,
      bindPort: mergedEnv.BIND_PORT,
      token: mergedEnv.AGY_ACP_BEARER_TOKEN,
      defaultCwd: mergedEnv.DEFAULT_CWD,
    });
  } catch (err) {
    stderr.write(`错误：${err.message}\n`);
    return { ok: false, exitCode: 1, reason: 'missing_token' };
  }

  const qrText = renderQrAscii(uri);
  const hostDisplay = `${(mergedEnv.BIND_HOST || '127.0.0.1').trim()}:${(mergedEnv.BIND_PORT || '8795').trim()}`;

  stdout.write('\n=== Agy Mobile 扫码配对 ===\n');
  stdout.write(`服务地址: ${hostDisplay}\n`);
  if (mergedEnv.BIND_HOST === '0.0.0.0' || mergedEnv.BIND_HOST === '::') {
    stdout.write('提示：当前 BIND_HOST 为通配地址，请在客户端连接时替换为实际可达内网 IP。\n');
  }
  stdout.write(`\n${qrText}\n\n`);
  stdout.write(`配对链接: ${uri}\n`);
  stdout.write('按回车或 60 秒后自动清屏（含终端回滚缓存）...\n');

  if (printMode) {
    return { ok: true, exitCode: 0, uri, cleared: false };
  }

  await new Promise((resolve) => {
    let settled = false;
    const finish = () => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      if (typeof stdin?.removeListener === 'function') {
        stdin.removeListener('data', onData);
      }
      if (typeof stdin?.pause === 'function') {
        stdin.pause();
      }
      stdout.write(CLEAR_SCREEN_SEQUENCE);
      resolve();
    };

    const onData = () => {
      finish();
    };

    const timer = setTimeout(finish, clearDelayMs);
    timer.unref?.();

    if (stdin && typeof stdin.once === 'function') {
      if (typeof stdin.resume === 'function') {
        stdin.resume();
      }
      stdin.once('data', onData);
    }
  });

  return { ok: true, exitCode: 0, uri, cleared: true };
}

const isMainModule =
  Boolean(process.argv[1]) &&
  path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);

if (isMainModule) {
  runPairCli()
    .then((res) => {
      if (!res.ok) process.exit(res.exitCode || 1);
    })
    .catch((err) => {
      console.error(`[pair] 执行失败: ${err.message}`);
      process.exit(1);
    });
}

/**
 * 合规版账号剩余额度按需查询模块。
 *
 * 设计红线：
 * 1) 严禁读取 OAuth Token 或直连任何私有接口；
 * 2) 仅在用户主动触发 bridge/quota 时调用官方 /usr/local/bin/agy -p /usage；
 * 3) 内置 30 秒冷却缓存与并发合并，绝不后台轮询。
 */
import { execFile } from 'node:child_process';

const AGY_BIN = process.env.AGY_BIN || '/usr/local/bin/agy';
const CACHE_TTL_MS = 30 * 1000;
const EXEC_TIMEOUT_MS = 25 * 1000;

let cachedReport = null;
let cachedAtMs = 0;
let inFlightPromise = null;

/**
 * 构建干净子进程环境，剔除桥接自身敏感变量。
 */
function buildCleanEnv() {
  const env = { ...process.env };
  for (const key of Object.keys(env)) {
    if (/TOKEN|SECRET|PASSWORD|BIND_HOST|BIND_PORT/i.test(key)) {
      delete env[key];
    }
  }
  return env;
}

/**
 * 解析官方 `agy -p /usage` 标准文本输出。
 *
 * 典型行样本：
 * Gemini Models          Weekly Limit Remaining     66%   2026-12-03 07:12 UTC
 * Claude and GPT models  Five Hour Limit Remaining  100%  1970-01-01 00:00 UTC
 */
export function parseUsageCommandOutput(rawText) {
  const text = typeof rawText === 'string' ? rawText : '';
  const lines = text.split(/\r?\n/);
  const items = [];
  const spaceLineRe = /^(.+?)\s{2,}(.+?)\s+(\d+(?:\.\d+)?)%\s+(.+?)\s*$/;

  for (const rawLine of lines) {
    const line = rawLine.trim();
    if (!line || /^quota:?$/i.test(line)) continue;
    let pool = '';
    let windowLabel = '';
    let pctStr = '';
    let rawReset = '';

    if (line.includes('\t')) {
      const cols = line.split('\t').map((c) => c.trim()).filter(Boolean);
      if (cols.length < 3) continue;
      pool = cols[0];
      windowLabel = cols[1];
      pctStr = cols[2].replace(/%$/, '').trim();
      rawReset = cols[3] || '';
    } else {
      const match = spaceLineRe.exec(line);
      if (!match) continue;
      pool = match[1].trim();
      windowLabel = match[2].trim();
      pctStr = match[3].trim();
      rawReset = match[4].trim();
    }

    const remainingPct = Number(pctStr);
    if (!Number.isFinite(remainingPct)) continue;

    let resetAt = null;
    if (rawReset && !rawReset.startsWith('1970-01-01')) {
      const normalized = rawReset.includes('T')
        ? rawReset
        : rawReset.replace(/\s+UTC$/i, 'Z').replace(' ', 'T');
      const parsed = Date.parse(normalized);
      if (!Number.isNaN(parsed)) {
        resetAt = new Date(parsed).toISOString();
      }
    }
    items.push({
      pool,
      window: windowLabel,
      remainingPct,
      resetAt,
      rawReset,
    });
  }

  return {
    items,
    rawText: text.trim(),
  };
}

function runAgyUsageOnce() {
  return new Promise((resolve, reject) => {
    execFile(
      AGY_BIN,
      ['-p', '/usage'],
      {
        env: buildCleanEnv(),
        timeout: EXEC_TIMEOUT_MS,
        maxBuffer: 256 * 1024,
      },
      (err, stdout, stderr) => {
        if (err) {
          const detail = (stderr || stdout || err.message || '').trim();
          reject(new Error(`查询官方额度失败: ${detail.slice(0, 240)}`));
          return;
        }
        const parsed = parseUsageCommandOutput(stdout);
        resolve({
          ...parsed,
          fetchedAt: new Date().toISOString(),
          source: 'official_cli_usage',
        });
      },
    );
  });
}

/**
 * 按需获取官方账号剩余配额（带 30 秒冷却缓存与并发合并）。
 */
export async function getAccountQuota({ force = false } = {}) {
  const now = Date.now();
  if (!force && cachedReport && now - cachedAtMs < CACHE_TTL_MS) {
    return { ...cachedReport, cached: true };
  }
  if (!inFlightPromise) {
    inFlightPromise = runAgyUsageOnce()
      .then((report) => {
        cachedReport = report;
        cachedAtMs = Date.now();
        return report;
      })
      .finally(() => {
        inFlightPromise = null;
      });
  }
  const report = await inFlightPromise;
  return { ...report, cached: false };
}

/**
 * 本地离线用量账本统计模块（纯本地只读增量解析 transcript.jsonl，0 外部网络调用）。
 *
 * 职责：统计 today / 7d / session / all 四档 Token 消耗、缓存命中率、按模型分布与会话尾态。
 * 配置：可通过环境变量 AGY_BRAIN_DIR 自定义会话账本目录，默认 ~/.gemini/antigravity-cli/brain。
 */
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';

const BRAIN_DIR =
  (process.env.AGY_BRAIN_DIR || '').trim() ||
  path.join(os.homedir(), '.gemini/antigravity-cli/brain');
const CONTEXT_WINDOW_LIMIT = 1000000;
const VALID_RANGES = new Set(['today', '7d', 'session', 'all']);
const SAFE_SID_RE = /^[a-zA-Z0-9._-]+$/;

// filePath -> { mtimeMs, size, latestContextTokens, minTs, maxTs, allSummary, entries }
const fileCache = new Map();
// filePath -> { mtimeMs, size, terminal }
const tailStateCache = new Map();
const RUNNING_RECENCY_MS = 5 * 60 * 1000;
const TAIL_READ_BYTES = 16384;

/**
 * 校验 sessionId 并返回对应的本地 transcript.jsonl 路径，非法 id 返回 null。
 */
export function getTranscriptPath(sessionId, brainDir = BRAIN_DIR) {
  if (typeof sessionId !== 'string' || !sessionId || sessionId.includes('..') || !SAFE_SID_RE.test(sessionId)) {
    return null;
  }
  return path.join(brainDir, sessionId, '.system_generated', 'logs', 'transcript.jsonl');
}

/**
 * 同步读取会话 transcript.jsonl 的 mtimeMs（不存在时返回 0）。
 */
export function getTranscriptMtimeMs(sessionId, brainDir = BRAIN_DIR) {
  const filePath = getTranscriptPath(sessionId, brainDir);
  if (!filePath) return 0;
  try {
    return fs.statSync(filePath).mtimeMs || 0;
  } catch {
    return 0;
  }
}

/**
 * 仅读取本地 transcript.jsonl 末尾 16KB 推断跨端会话运行状态（0 网络请求、按 mtime+size 缓存）。
 * 返回 'idle' | 'running' | 'completed' | 'interrupted'。
 */
export function getSessionTranscriptState(sessionId, brainDir = BRAIN_DIR) {
  const filePath = getTranscriptPath(sessionId, brainDir);
  if (!filePath) return 'idle';
  let st;
  try {
    st = fs.statSync(filePath, { throwIfNoEntry: false });
  } catch {
    tailStateCache.delete(filePath);
    return 'idle';
  }
  if (!st || st.size === 0) {
    tailStateCache.delete(filePath);
    return 'idle';
  }

  const mtimeMs = st.mtimeMs || 0;
  const size = st.size || 0;
  let cached = tailStateCache.get(filePath);
  if (!cached || cached.mtimeMs !== mtimeMs || cached.size !== size) {
    let terminal = false;
    let fd;
    try {
      const readLen = Math.min(size, TAIL_READ_BYTES);
      const buf = Buffer.allocUnsafe(readLen);
      fd = fs.openSync(filePath, 'r');
      fs.readSync(fd, buf, 0, readLen, size - readLen);
      const lines = buf.toString('utf8').split('\n');
      for (let i = lines.length - 1; i >= 0; i -= 1) {
        const line = lines[i].trim();
        if (!line) continue;
        try {
          const rec = JSON.parse(line);
          if (rec && typeof rec === 'object') {
            terminal =
              rec.type === 'PLANNER_RESPONSE' &&
              rec.status === 'DONE' &&
              (!Array.isArray(rec.tool_calls) || rec.tool_calls.length === 0);
            break;
          }
        } catch {
          // 忽略尾部半行或非 JSON 行
        }
      }
    } catch {
      return 'idle';
    } finally {
      if (fd !== undefined) {
        try {
          fs.closeSync(fd);
        } catch {
          // 文件描述符可能已关闭，忽略收尾清理异常
        }
      }
    }
    cached = { mtimeMs, size, terminal };
    if (tailStateCache.size > 500) tailStateCache.clear();
    tailStateCache.set(filePath, cached);
  }

  if (cached.terminal) return 'completed';
  return Date.now() - mtimeMs <= RUNNING_RECENCY_MS ? 'running' : 'interrupted';
}

function getCutoffMs(range) {
  if (range === 'today') {
    const now = new Date();
    return new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
  }
  if (range === '7d') {
    return Date.now() - 7 * 24 * 3600 * 1000;
  }
  return 0;
}

function addModelMetric(modelMap, model, inp, cache, out, turns = 1) {
  let entry = modelMap.get(model);
  if (!entry) {
    entry = { model, turns: 0, inputTokens: 0, cacheReadTokens: 0, outputTokens: 0 };
    modelMap.set(model, entry);
  }
  entry.turns += turns;
  entry.inputTokens += inp;
  entry.cacheReadTokens += cache;
  entry.outputTokens += out;
}

async function parseTranscriptFile(filePath, mtimeMs, size) {
  let raw;
  try {
    raw = await fsp.readFile(filePath, 'utf8');
  } catch {
    return null;
  }

  let turns = 0;
  let inputTokens = 0;
  let cacheReadTokens = 0;
  let outputTokens = 0;
  let latestContextTokens = 0;
  let minTs = Infinity;
  let maxTs = 0;
  const byModel = new Map();
  const entries = [];
  let idx = 0;

  while (idx < raw.length) {
    let nl = raw.indexOf('\n', idx);
    if (nl === -1) nl = raw.length;
    const line = raw.slice(idx, nl);
    idx = nl + 1;
    // 跳过非 PLANNER_RESPONSE 行，避免解析大体积 thinking / tool_calls
    if (!line.includes('"PLANNER_RESPONSE"')) continue;

    let rec;
    try {
      rec = JSON.parse(line);
    } catch {
      continue;
    }
    if (!rec || rec.type !== 'PLANNER_RESPONSE') continue;
    if (rec.input_tokens === undefined && rec.output_tokens === undefined) continue;

    const inp = Number(rec.input_tokens) || 0;
    const cache = Number(rec.cache_read_tokens) || 0;
    const out = Number(rec.output_tokens) || 0;
    const model = typeof rec.model === 'string' && rec.model.trim() ? rec.model.trim() : 'unknown';
    const parsedTs = Date.parse(rec.created_at);
    const ts = Number.isFinite(parsedTs) ? parsedTs : 0;

    turns += 1;
    inputTokens += inp;
    cacheReadTokens += cache;
    outputTokens += out;
    latestContextTokens = inp + cache;

    if (ts > 0) {
      if (ts < minTs) minTs = ts;
      if (ts > maxTs) maxTs = ts;
    }

    addModelMetric(byModel, model, inp, cache, out, 1);
    entries.push({ ts, model, inp, cache, out });
  }

  return {
    mtimeMs,
    size,
    latestContextTokens,
    minTs,
    maxTs,
    allSummary: { turns, inputTokens, cacheReadTokens, outputTokens, byModel },
    entries,
  };
}

function lookupFileStatus(filePath) {
  let st;
  try {
    st = fs.statSync(filePath, { throwIfNoEntry: false });
  } catch {
    fileCache.delete(filePath);
    return null;
  }
  if (!st) {
    fileCache.delete(filePath);
    return null;
  }
  const mtimeMs = st.mtimeMs || 0;
  const size = st.size || 0;
  const cached = fileCache.get(filePath);
  if (cached && cached.mtimeMs === mtimeMs && cached.size === size) {
    return { hit: true, parsed: cached };
  }
  return { hit: false, filePath, mtimeMs, size };
}

async function parseAndCacheFile(filePath, mtimeMs, size) {
  const parsed = await parseTranscriptFile(filePath, mtimeMs, size);
  if (!parsed) {
    fileCache.delete(filePath);
    return null;
  }
  fileCache.set(filePath, parsed);
  return parsed;
}

async function getOrParseFile(filePath) {
  const status = lookupFileStatus(filePath);
  if (!status) return null;
  if (status.hit) return status.parsed;
  return parseAndCacheFile(status.filePath, status.mtimeMs, status.size);
}

function accumulateFile(parsed, cutoffMs, totals, modelMap) {
  if (!parsed || parsed.allSummary.turns === 0) return;

  if (cutoffMs <= 0 || (parsed.minTs !== Infinity && parsed.minTs >= cutoffMs)) {
    const s = parsed.allSummary;
    totals.sessionCount += 1;
    totals.turns += s.turns;
    totals.inputTokens += s.inputTokens;
    totals.cacheReadTokens += s.cacheReadTokens;
    totals.outputTokens += s.outputTokens;
    for (const m of s.byModel.values()) {
      addModelMetric(modelMap, m.model, m.inputTokens, m.cacheReadTokens, m.outputTokens, m.turns);
    }
    return;
  }

  if (parsed.maxTs < cutoffMs) return;

  let matched = 0;
  for (const e of parsed.entries) {
    if (e.ts < cutoffMs) continue;
    matched += 1;
    totals.turns += 1;
    totals.inputTokens += e.inp;
    totals.cacheReadTokens += e.cache;
    totals.outputTokens += e.out;
    addModelMetric(modelMap, e.model, e.inp, e.cache, e.out, 1);
  }
  if (matched > 0) {
    totals.sessionCount += 1;
  }
}

function buildReport(range, sessionId, totals, modelMap) {
  const denom = totals.inputTokens + totals.cacheReadTokens;
  const cacheHitRate = denom > 0 ? Number((totals.cacheReadTokens / denom).toFixed(4)) : 0;
  const byModel = Array.from(modelMap.values()).sort(
    (a, b) => (b.inputTokens + b.cacheReadTokens + b.outputTokens) - (a.inputTokens + a.cacheReadTokens + a.outputTokens),
  );
  return {
    range,
    sessionId: sessionId || null,
    totalTurns: totals.turns,
    inputTokens: totals.inputTokens,
    cacheReadTokens: totals.cacheReadTokens,
    outputTokens: totals.outputTokens,
    cacheHitRate,
    sessionCount: totals.sessionCount,
    latestContextTokens: range === 'session' ? (totals.latestContextTokens || 0) : 0,
    contextWindowLimit: CONTEXT_WINDOW_LIMIT,
    byModel,
    updatedAt: new Date().toISOString(),
  };
}

/**
 * 纯本地只读增量扫描 transcript.jsonl，按范围聚合 token 用量与上下文占用统计。
 */
export async function getLocalUsageStats(
  { range = 'all', sessionId = null } = {},
  { brainDir = BRAIN_DIR } = {},
) {
  const normRange = VALID_RANGES.has(range) ? range : 'all';
  const normSid = typeof sessionId === 'string' && sessionId.trim() ? sessionId.trim() : null;

  if (normRange === 'session') {
    const filePath = getTranscriptPath(normSid, brainDir);
    const totals = {
      turns: 0,
      inputTokens: 0,
      cacheReadTokens: 0,
      outputTokens: 0,
      sessionCount: 0,
      latestContextTokens: 0,
    };
    const modelMap = new Map();
    if (!filePath) {
      return buildReport('session', normSid, totals, modelMap);
    }
    const parsed = await getOrParseFile(filePath);
    if (parsed) {
      totals.latestContextTokens = parsed.latestContextTokens;
      accumulateFile(parsed, 0, totals, modelMap);
    }
    return buildReport('session', normSid, totals, modelMap);
  }

  const cutoffMs = getCutoffMs(normRange);
  const modelMap = new Map();
  const totals = {
    turns: 0,
    inputTokens: 0,
    cacheReadTokens: 0,
    outputTokens: 0,
    sessionCount: 0,
    latestContextTokens: 0,
  };

  let entries = [];
  try {
    entries = fs.readdirSync(brainDir, { withFileTypes: true });
  } catch {
    return buildReport(normRange, null, totals, modelMap);
  }

  const files = [];
  const misses = [];
  for (const d of entries) {
    if (!d.isDirectory()) continue;
    const fp = getTranscriptPath(d.name, brainDir);
    if (!fp) continue;
    files.push(fp);
    const status = lookupFileStatus(fp);
    if (!status) continue;
    if (status.hit) {
      accumulateFile(status.parsed, cutoffMs, totals, modelMap);
    } else {
      misses.push(status);
    }
  }

  if (misses.length > 0) {
    const parsedMisses = await Promise.all(
      misses.map((m) => parseAndCacheFile(m.filePath, m.mtimeMs, m.size)),
    );
    for (const parsed of parsedMisses) {
      accumulateFile(parsed, cutoffMs, totals, modelMap);
    }
  }

  if (fileCache.size > files.length + 20) {
    const active = new Set(files);
    for (const key of fileCache.keys()) {
      if (!active.has(key)) fileCache.delete(key);
    }
  }

  return buildReport(normRange, null, totals, modelMap);
}

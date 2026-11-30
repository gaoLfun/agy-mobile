/**
 * 纯只读工作区辅助模块：为移动端提供 0-Token Git Diff 审查、@ 文件联想与源码只读预览。
 * 安全底线：
 * 1) 严禁 shell 拼接，统一 execFile 传参；
 * 2) 严格限制在请求 cwd 目录树内（realpath 防符号链接穿越）；
 * 3) 硬拦截任何敏感凭据路径（.env / .secrets / .ssh / *.pem / *.key 等）。
 */
import fsp from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFile);

const MAX_READ_BYTES = 200 * 1024;
const MAX_DIFF_FILE_BYTES = 120 * 1024;
const MAX_DIFF_FILES = 30;
const DIFF_CONCURRENCY = 4;
const MAX_LIST_FILES = 1500;
const LIST_CACHE_TTL_MS = 10000;

const SKIP_DIRS = new Set([
  '.git',
  'node_modules',
  'build',
  '.dart_tool',
  '.next',
  '.nuxt',
  'dist',
  'target',
  '.gradle',
  'Pods',
  '__pycache__',
  '.venv',
  'venv',
  '.secrets',
  '.ssh',
  '.gnupg',
]);

const HOME_DIR = path.posix.normalize(os.homedir().replace(/\\/g, '/'));
const BLOCKED_ABS_PREFIXES = Array.from(
  new Set([
    '/etc',
    '/proc',
    '/sys',
    '/dev',
    '/run',
    '/var/run',
    '/boot',
    '/root/.secrets',
    '/root/.ssh',
    '/root/.gnupg',
    `${HOME_DIR}/.secrets`,
    `${HOME_DIR}/.ssh`,
    `${HOME_DIR}/.gnupg`,
  ]),
);

const BLOCKED_PATH_SEGMENTS = new Set(['.secrets', '.ssh', '.gnupg', '.git']);

const SENSITIVE_NAME_RE =
  /(^|\/)(\.env(\..+)?|.*\.env|\.secrets?|\.ssh|\.npmrc|\.netrc|\.pypirc|\.pgpass|id_rsa(\..*)?|id_ed25519(\..*)?|credentials(\..+)?|service[-_]?account.*\.json|.*_token.*|.*secret.*|.*password.*|.*\.pem|.*\.key|.*\.p12|.*\.pfx|.*\.jks|.*\.keystore)$/i;

const SENSITIVE_PATH_RE = /(^|\/)(\.git\/config|\.docker\/config\.json|\.kube\/config)$/i;

const fileListCache = new Map(); // cwd -> { ts, files }

export function isBlockedAbsolutePath(absPath) {
  const norm = path.posix.normalize(String(absPath || '').replace(/\\/g, '/'));
  if (!norm || norm === '/' || !norm.startsWith('/')) return true;
  for (const prefix of BLOCKED_ABS_PREFIXES) {
    if (norm === prefix || norm.startsWith(`${prefix}/`)) return true;
  }
  const parts = norm.split('/').filter(Boolean);
  return parts.some((p) => BLOCKED_PATH_SEGMENTS.has(p));
}

export function isSensitiveRelativePath(relPath) {
  const norm = String(relPath || '').replace(/\\/g, '/').replace(/^\/+/, '');
  if (!norm || norm.includes('..')) return true;
  if (SENSITIVE_NAME_RE.test(norm) || SENSITIVE_PATH_RE.test(norm)) return true;
  const parts = norm.split('/');
  return parts.some((p) => BLOCKED_PATH_SEGMENTS.has(p));
}

async function resolveSafeCwd(rawCwd) {
  const target = typeof rawCwd === 'string' && rawCwd.trim() ? rawCwd.trim() : '/root';
  const preAbs = path.resolve(target);
  if (isBlockedAbsolutePath(preAbs)) {
    throw new Error('出于安全限制，禁止访问系统或凭据目录');
  }
  const resolved = await fsp.realpath(preAbs);
  if (isBlockedAbsolutePath(resolved)) {
    throw new Error('出于安全限制，禁止访问系统或凭据目录');
  }
  const st = await fsp.stat(resolved);
  if (!st.isDirectory()) {
    throw new Error('工作目录不存在');
  }
  return resolved;
}

async function runGit(cwd, args, timeoutMs = 8000) {
  const { stdout } = await execFileAsync('git', args, {
    cwd,
    timeout: timeoutMs,
    maxBuffer: 4 * 1024 * 1024,
  });
  return stdout;
}

/**
 * 枚举工作区相对文件路径（供 @ 模糊联想与项目文件浏览器使用）。
 */
export async function listWorkspaceFiles({ cwd, query = '', limit = 50 } = {}) {
  const root = await resolveSafeCwd(cwd);
  const now = Date.now();
  let cached = fileListCache.get(root);
  if (!cached || now - cached.ts > LIST_CACHE_TTL_MS) {
    const files = [];
    const queue = [''];
    while (queue.length > 0 && files.length < MAX_LIST_FILES) {
      const relDir = queue.shift();
      const absDir = relDir ? path.join(root, relDir) : root;
      let entries;
      try {
        entries = await fsp.readdir(absDir, { withFileTypes: true });
      } catch {
        // 单目录读取失败（如权限受限或瞬时删除）时跳过
        continue;
      }
      entries.sort((a, b) => a.name.localeCompare(b.name));
      for (const ent of entries) {
        if (files.length >= MAX_LIST_FILES) break;
        const nextRel = relDir ? `${relDir}/${ent.name}` : ent.name;
        if (ent.isDirectory()) {
          if (SKIP_DIRS.has(ent.name) || ent.name.startsWith('.')) continue;
          queue.push(nextRel);
        } else if (ent.isFile()) {
          if (isSensitiveRelativePath(nextRel)) continue;
          files.push(nextRel);
        }
      }
    }
    cached = { ts: now, files };
    if (fileListCache.size > 32) fileListCache.clear();
    fileListCache.set(root, cached);
  }

  const q = String(query || '').trim().toLowerCase();
  const maxItems = Math.max(1, Math.min(Number(limit) || 50, 200));
  if (!q) {
    return { cwd: root, total: cached.files.length, files: cached.files.slice(0, maxItems) };
  }
  const prefixHits = [];
  const baseHits = [];
  const subHits = [];
  for (const f of cached.files) {
    const lower = f.toLowerCase();
    const base = path.posix.basename(lower);
    if (base.startsWith(q)) {
      prefixHits.push(f);
    } else if (base.includes(q)) {
      baseHits.push(f);
    } else if (lower.includes(q)) {
      subHits.push(f);
    }
  }
  const merged = [...prefixHits, ...baseHits, ...subHits];
  return { cwd: root, total: merged.length, files: merged.slice(0, maxItems) };
}

/**
 * 严格限定在工作区内的只读文件内容预览（跳过二进制与敏感文件）。
 */
export async function readWorkspaceFile({ cwd, filePath } = {}) {
  const root = await resolveSafeCwd(cwd);
  const rawRel = typeof filePath === 'string' ? filePath.trim() : '';
  if (!rawRel) throw new Error('缺少文件路径');
  const candidate = path.isAbsolute(rawRel) ? rawRel : path.resolve(root, rawRel);
  const preRel = path.relative(root, candidate).replace(/\\/g, '/');
  if (preRel.startsWith('..') || path.isAbsolute(preRel)) {
    throw new Error('拒绝访问工作区外的文件');
  }
  if (isSensitiveRelativePath(preRel)) {
    throw new Error('出于安全限制，禁止预览敏感凭据文件');
  }
  const realTarget = await fsp.realpath(candidate);
  const rel = path.relative(root, realTarget).replace(/\\/g, '/');
  if (rel.startsWith('..') || path.isAbsolute(rel)) {
    throw new Error('拒绝访问工作区外的文件');
  }
  if (isSensitiveRelativePath(rel)) {
    throw new Error('出于安全限制，禁止预览敏感凭据文件');
  }
  const st = await fsp.stat(realTarget);
  if (!st.isFile()) throw new Error('目标不是普通文件');
  const readBytes = Math.min(st.size, MAX_READ_BYTES);
  const fd = await fsp.open(realTarget, 'r');
  let buf;
  try {
    buf = Buffer.allocUnsafe(readBytes);
    if (readBytes > 0) {
      await fd.read(buf, 0, readBytes, 0);
    }
  } finally {
    await fd.close();
  }
  if (buf.includes(0)) {
    throw new Error('暂不支持预览二进制文件');
  }
  return {
    path: rel,
    sizeBytes: st.size,
    truncated: st.size > MAX_READ_BYTES,
    content: buf.toString('utf8'),
  };
}

/**
 * 使用固定并发上限执行异步任务列表，避免大量子进程同时拉起。
 */
async function runWithConcurrency(items, concurrency, worker) {
  if (!items.length) return;
  const limit = Math.max(1, Math.min(concurrency, items.length));
  let cursor = 0;
  const runners = Array.from({ length: limit }, async () => {
    while (cursor < items.length) {
      const idx = cursor;
      cursor += 1;
      await worker(items[idx], idx);
    }
  });
  await Promise.all(runners);
}

async function readAheadBehind(repoRoot) {
  try {
    const out = (await runGit(repoRoot, ['rev-list', '--left-right', '--count', '@{u}...HEAD'], 4000)).trim();
    const parts = out.split(/\s+/);
    if (parts.length >= 2) {
      const behind = Number.parseInt(parts[0], 10);
      const ahead = Number.parseInt(parts[1], 10);
      return {
        ahead: Number.isFinite(ahead) && ahead > 0 ? ahead : 0,
        behind: Number.isFinite(behind) && behind > 0 ? behind : 0,
      };
    }
  } catch {
    // 当前分支未配置 upstream 或尚无提交时回落 0/0
  }
  return { ahead: 0, behind: 0 };
}

async function readRecentCommits(repoRoot) {
  try {
    const out = await runGit(repoRoot, ['log', '-n', '5', '--format=%h%x1f%s%x1f%cr'], 4000);
    const commits = [];
    for (const line of out.split(/\r?\n/)) {
      if (!line) continue;
      const [hash = '', subject = '', relativeTime = ''] = line.split('\x1f');
      if (!hash) continue;
      commits.push({
        hash: hash.trim(),
        subject: subject.trim(),
        relativeTime: relativeTime.trim(),
      });
    }
    return commits;
  } catch {
    // 空仓库或尚无提交历史时返回空数组
    return [];
  }
}

async function readGitWorktrees(repoRoot) {
  try {
    const out = await runGit(repoRoot, ['worktree', 'list', '--porcelain'], 4000);
    const blocks = out.trim().split(/\r?\n\r?\n/);
    const worktrees = [];
    for (let idx = 0; idx < blocks.length; idx += 1) {
      const block = blocks[idx];
      if (!block.trim()) continue;
      let wtPath = '';
      let head = '';
      let branch = '';
      let isDetached = false;
      for (const rawLine of block.split(/\r?\n/)) {
        const line = rawLine.trim();
        if (line.startsWith('worktree ')) {
          wtPath = line.slice(9).trim();
        } else if (line.startsWith('HEAD ')) {
          head = line.slice(5).trim();
        } else if (line.startsWith('branch ')) {
          branch = line.slice(7).trim().replace(/^refs\/heads\//, '');
        } else if (line === 'detached') {
          isDetached = true;
        } else if (line === 'bare' && !branch) {
          branch = 'bare';
        }
      }
      if (!wtPath || isBlockedAbsolutePath(wtPath)) {
        continue;
      }
      worktrees.push({
        path: wtPath,
        branch: branch || (isDetached ? 'detached' : ''),
        head,
        isMain: idx === 0,
      });
    }
    return worktrees;
  } catch {
    // 兼容旧版 git 或 worktree 列表读取失败场景
    return [];
  }
}

async function loadFileDiffEntry(repoRoot, { relPath, status }) {
  let oldText = null;
  let newText = null;
  if (status !== 'untracked' && status !== 'added') {
    try {
      const headContent = await runGit(repoRoot, ['show', `HEAD:${relPath}`], 4000);
      if (Buffer.byteLength(headContent, 'utf8') <= MAX_DIFF_FILE_BYTES && !headContent.includes('\u0000')) {
        oldText = headContent;
      }
    } catch {
      // HEAD 中不存在该文件或命令超时时回落空基准
      oldText = null;
    }
  }
  if (status !== 'deleted') {
    try {
      const abs = path.join(repoRoot, relPath);
      const realAbs = await fsp.realpath(abs);
      const realRel = path.relative(repoRoot, realAbs).replace(/\\/g, '/');
      if (
        !realRel.startsWith('..') &&
        !path.isAbsolute(realRel) &&
        !isBlockedAbsolutePath(realAbs) &&
        !isSensitiveRelativePath(realRel)
      ) {
        const st = await fsp.stat(realAbs);
        if (st.isFile() && st.size <= MAX_DIFF_FILE_BYTES) {
          const buf = await fsp.readFile(realAbs);
          if (!buf.includes(0)) {
            newText = buf.toString('utf8');
          }
        }
      }
    } catch {
      // 工作区文件不可读或越界时跳过新版内容
      newText = null;
    }
  }
  if (oldText !== null || newText !== null) {
    return { path: relPath, oldText, newText };
  }
  return null;
}

/**
 * 读取工作区当前 Git 分支、同步差值、近期提交、Worktree 与变更文件对比 Diff（0 Token）。
 */
export async function getWorkspaceGitStatus({ cwd } = {}) {
  const root = await resolveSafeCwd(cwd);
  let repoRoot = '';
  try {
    repoRoot = (await runGit(root, ['rev-parse', '--show-toplevel'])).trim();
  } catch {
    // 非 Git 仓库时返回统一只读空结构
    return {
      cwd: root,
      isRepo: false,
      branch: '',
      dirtyCount: 0,
      untrackedCount: 0,
      ahead: 0,
      behind: 0,
      recentCommits: [],
      worktrees: [],
      files: [],
      diffs: [],
    };
  }

  const [branch, porcelain, aheadBehind, recentCommits, worktrees] = await Promise.all([
    runGit(repoRoot, ['rev-parse', '--abbrev-ref', 'HEAD'])
      .then((out) => out.trim())
      .catch(() => 'HEAD'),
    runGit(repoRoot, [
      '-c',
      'core.quotepath=false',
      'status',
      '--porcelain=v1',
      '-uall',
    ]),
    readAheadBehind(repoRoot),
    readRecentCommits(repoRoot),
    readGitWorktrees(repoRoot),
  ]);

  const lines = porcelain.split('\n').filter((l) => l.length >= 4);
  const files = [];
  const diffTargets = [];
  let untrackedCount = 0;

  for (const line of lines) {
    const xy = line.slice(0, 2);
    let relPath = line.slice(3).trim();
    if (relPath.includes(' -> ')) {
      relPath = relPath.split(' -> ').pop().trim();
    }
    if (relPath.startsWith('"') && relPath.endsWith('"')) {
      relPath = relPath.slice(1, -1);
    }
    if (!relPath || isSensitiveRelativePath(relPath)) continue;

    let status = 'modified';
    if (xy === '??') {
      status = 'untracked';
      untrackedCount += 1;
    } else if (xy.includes('D')) {
      status = 'deleted';
    } else if (xy.includes('A')) {
      status = 'added';
    } else if (xy.includes('R')) {
      status = 'renamed';
    }

    files.push({ path: relPath, status });
    if (diffTargets.length < MAX_DIFF_FILES) {
      diffTargets.push({ slot: diffTargets.length, relPath, status });
    }
  }

  const diffSlots = new Array(diffTargets.length).fill(null);
  await runWithConcurrency(diffTargets, DIFF_CONCURRENCY, async (target) => {
    diffSlots[target.slot] = await loadFileDiffEntry(repoRoot, target);
  });
  const diffs = diffSlots.filter(Boolean);

  return {
    cwd: repoRoot,
    isRepo: true,
    branch,
    dirtyCount: files.length,
    untrackedCount,
    ahead: aheadBehind.ahead,
    behind: aheadBehind.behind,
    recentCommits,
    worktrees,
    files,
    diffs,
  };
}

/**
 * workspace_fs.mjs 单元测试：敏感路径/目录穿越拦截、目录扫描、只读预览、大文件截断与二进制拦截。
 */
import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import {
  getWorkspaceGitStatus,
  isBlockedAbsolutePath,
  isSensitiveRelativePath,
  listWorkspaceFiles,
  readWorkspaceFile,
} from '../workspace_fs.mjs';

describe('workspace_fs 敏感路径与目录穿越拦截', () => {
  it('拦截高危绝对路径与敏感目录片段', () => {
    const blocked = [
      '',
      '/',
      'relative/path',
      '/etc/passwd',
      '/proc/self/environ',
      '/root/.secrets',
      '/root/.secrets/bridge.env',
      '/root/.ssh',
      '/root/.ssh/id_rsa',
      '/root/.gnupg/secring.gpg',
      '/tmp/demo/.secrets/token.json',
      '/tmp/demo/.ssh/config',
      '/tmp/demo/.git/config',
    ];
    for (const p of blocked) {
      assert.equal(isBlockedAbsolutePath(p), true, `应拦截绝对路径: ${p}`);
    }
    assert.equal(isBlockedAbsolutePath('/tmp/safe-project/src/index.mjs'), false);
  });

  it('拦截敏感相对路径与 .. 目录穿越', () => {
    const sensitive = [
      '',
      '../outside.txt',
      'a/../../etc/passwd',
      '.env',
      '.env.local',
      '.env.production',
      'config/.env',
      'prod.env',
      '.secrets',
      '.secrets/api.key',
      '.ssh/id_rsa',
      'id_rsa',
      'id_rsa.pub',
      'id_ed25519',
      'certs/server.key',
      'certs/ca.pem',
      'certs/client.p12',
      'credentials.json',
      'service-account-prod.json',
      'github_token.txt',
      'app_secret.yaml',
      'db_password.txt',
      '.git/config',
      '.docker/config.json',
      '.kube/config',
    ];
    for (const rel of sensitive) {
      assert.equal(isSensitiveRelativePath(rel), true, `应拦截相对路径: ${rel}`);
    }

    const safe = ['README.md', 'src/index.mjs', 'test/bridge.test.mjs', 'docs/guide.md'];
    for (const rel of safe) {
      assert.equal(isSensitiveRelativePath(rel), false, `不应误拦安全路径: ${rel}`);
    }
  });
});

describe('workspace_fs 临时工作区扫描与只读读取', () => {
  let baseTmpDir;
  let workspaceDir;
  let outsideFile;

  before(() => {
    baseTmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'agy-bridge-ws-'));
    workspaceDir = path.join(baseTmpDir, 'repo');
    outsideFile = path.join(baseTmpDir, 'outside.txt');

    fs.mkdirSync(path.join(workspaceDir, 'src'), { recursive: true });
    fs.mkdirSync(path.join(workspaceDir, 'docs'), { recursive: true });
    fs.mkdirSync(path.join(workspaceDir, 'app_dir'), { recursive: true });
    fs.mkdirSync(path.join(workspaceDir, 'node_modules', 'pkg'), { recursive: true });
    fs.mkdirSync(path.join(workspaceDir, '.git'), { recursive: true });
    fs.mkdirSync(path.join(workspaceDir, '.hidden'), { recursive: true });
    fs.mkdirSync(path.join(workspaceDir, '.secrets'), { recursive: true });

    fs.writeFileSync(outsideFile, 'OUTSIDE_SECRET_DATA', 'utf8');
    fs.writeFileSync(path.join(workspaceDir, 'README.md'), '# Bridge Demo\n你好世界\n', 'utf8');
    fs.writeFileSync(path.join(workspaceDir, 'src', 'app.mjs'), 'export const ok = true;\n', 'utf8');
    fs.writeFileSync(path.join(workspaceDir, 'src', 'app_helper.mjs'), 'export const helper = 1;\n', 'utf8');
    fs.writeFileSync(path.join(workspaceDir, 'docs', 'my_app_notes.md'), 'notes\n', 'utf8');
    fs.writeFileSync(path.join(workspaceDir, 'app_dir', 'guide.md'), 'guide\n', 'utf8');

    // 应被跳过的敏感文件与忽略目录
    fs.writeFileSync(path.join(workspaceDir, '.env'), 'SECRET=123\n', 'utf8');
    fs.writeFileSync(path.join(workspaceDir, 'id_rsa'), 'PRIVATE_KEY_PLACEHOLDER\n', 'utf8');
    fs.writeFileSync(path.join(workspaceDir, 'src', 'private.key'), 'KEY_PLACEHOLDER\n', 'utf8');
    fs.writeFileSync(path.join(workspaceDir, '.secrets', 'token.txt'), 'TOKEN\n', 'utf8');
    fs.writeFileSync(path.join(workspaceDir, 'node_modules', 'pkg', 'index.js'), 'module.exports = 1;\n', 'utf8');
    fs.writeFileSync(path.join(workspaceDir, '.git', 'config'), '[core]\n', 'utf8');
    fs.writeFileSync(path.join(workspaceDir, '.hidden', 'note.txt'), 'hidden\n', 'utf8');

    // 大文件（超过 200KB）与二进制文件
    const largeContent = 'A'.repeat(210 * 1024);
    fs.writeFileSync(path.join(workspaceDir, 'large.txt'), largeContent, 'utf8');
    fs.writeFileSync(
      path.join(workspaceDir, 'binary.bin'),
      Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x00, 0x01, 0x02]),
    );

    // 符号链接穿越测试
    fs.symlinkSync(outsideFile, path.join(workspaceDir, 'escape_link.txt'));
    fs.symlinkSync(path.join(workspaceDir, '.env'), path.join(workspaceDir, 'env_link.txt'));
  });

  after(() => {
    if (baseTmpDir) {
      fs.rmSync(baseTmpDir, { recursive: true, force: true });
    }
  });

  it('listWorkspaceFiles 过滤敏感文件、忽略目录与符号链接，并按前缀/文件名/路径排序', async () => {
    const res = await listWorkspaceFiles({ cwd: workspaceDir });
    assert.equal(res.cwd, fs.realpathSync(workspaceDir));
    assert.deepEqual(res.files.sort(), [
      'README.md',
      'app_dir/guide.md',
      'binary.bin',
      'docs/my_app_notes.md',
      'large.txt',
      'src/app.mjs',
      'src/app_helper.mjs',
    ].sort());

    const qRes = await listWorkspaceFiles({ cwd: workspaceDir, query: 'app', limit: 3 });
    assert.equal(qRes.total, 4);
    assert.equal(qRes.files.length, 3);
    // basename 前缀命中 (app.mjs, app_helper.mjs) 排在 basename 包含 (my_app_notes.md) 前，路径包含 (app_dir/guide.md) 垫底
    assert.deepEqual(qRes.files.slice(0, 2).sort(), ['src/app.mjs', 'src/app_helper.mjs']);
    assert.equal(qRes.files[2], 'docs/my_app_notes.md');

    const qAll = await listWorkspaceFiles({ cwd: workspaceDir, query: 'app', limit: 10 });
    assert.equal(qAll.files[3], 'app_dir/guide.md');
  });

  it('readWorkspaceFile 正常读取文本文件并拒绝敏感/越界/符号链接穿越', async () => {
    const res = await readWorkspaceFile({ cwd: workspaceDir, filePath: 'README.md' });
    assert.equal(res.path, 'README.md');
    assert.equal(res.truncated, false);
    assert.equal(res.content, '# Bridge Demo\n你好世界\n');
    assert.equal(res.sizeBytes, Buffer.byteLength('# Bridge Demo\n你好世界\n', 'utf8'));

    await assert.rejects(
      () => readWorkspaceFile({ cwd: workspaceDir, filePath: '../outside.txt' }),
      /拒绝访问工作区外的文件/,
    );
    await assert.rejects(
      () => readWorkspaceFile({ cwd: workspaceDir, filePath: outsideFile }),
      /拒绝访问工作区外的文件/,
    );
    await assert.rejects(
      () => readWorkspaceFile({ cwd: workspaceDir, filePath: 'escape_link.txt' }),
      /拒绝访问工作区外的文件/,
    );
    await assert.rejects(
      () => readWorkspaceFile({ cwd: workspaceDir, filePath: 'env_link.txt' }),
      /禁止预览敏感凭据文件/,
    );
    await assert.rejects(
      () => readWorkspaceFile({ cwd: workspaceDir, filePath: '.env' }),
      /禁止预览敏感凭据文件/,
    );
    await assert.rejects(
      () => readWorkspaceFile({ cwd: workspaceDir, filePath: 'id_rsa' }),
      /禁止预览敏感凭据文件/,
    );
    await assert.rejects(
      () => readWorkspaceFile({ cwd: workspaceDir, filePath: 'src/private.key' }),
      /禁止预览敏感凭据文件/,
    );
    await assert.rejects(
      () => readWorkspaceFile({ cwd: '/root/.secrets', filePath: 'anything' }),
      /禁止访问系统或凭据目录/,
    );
    await assert.rejects(
      () => readWorkspaceFile({ cwd: path.join(os.homedir(), '.ssh'), filePath: 'id_rsa' }),
      /禁止访问系统或凭据目录/,
    );
    await assert.rejects(
      () => readWorkspaceFile({ cwd: workspaceDir, filePath: 'src' }),
      /目标不是普通文件/,
    );
    await assert.rejects(
      () => readWorkspaceFile({ cwd: workspaceDir, filePath: '' }),
      /缺少文件路径/,
    );
  });

  it('readWorkspaceFile 对超大文件执行 200KB 截断并拦截二进制文件', async () => {
    const largeRes = await readWorkspaceFile({ cwd: workspaceDir, filePath: 'large.txt' });
    assert.equal(largeRes.sizeBytes, 210 * 1024);
    assert.equal(largeRes.truncated, true);
    assert.equal(Buffer.byteLength(largeRes.content, 'utf8'), 200 * 1024);

    await assert.rejects(
      () => readWorkspaceFile({ cwd: workspaceDir, filePath: 'binary.bin' }),
      /暂不支持预览二进制文件/,
    );
  });

  it('getWorkspaceGitStatus 对非 Git 临时目录返回 isRepo=false', async () => {
    const gitStatus = await getWorkspaceGitStatus({ cwd: workspaceDir });
    assert.equal(gitStatus.isRepo, false);
    assert.equal(gitStatus.dirtyCount, 0);
    assert.equal(gitStatus.ahead, 0);
    assert.equal(gitStatus.behind, 0);
    assert.deepEqual(gitStatus.recentCommits, []);
    assert.deepEqual(gitStatus.worktrees, []);
    assert.deepEqual(gitStatus.files, []);
    assert.deepEqual(gitStatus.diffs, []);
  });

  it('getWorkspaceGitStatus 返回 4 路并发 Diff、ahead/behind、recentCommits 与 worktrees', async () => {
    const gitTmp = fs.mkdtempSync(path.join(os.tmpdir(), 'agy-bridge-git-'));
    const bareDir = path.join(gitTmp, 'remote.git');
    const repoDir = path.join(gitTmp, 'main-repo');
    const peerCloneDir = path.join(gitTmp, 'peer-clone');
    const wtDir = path.join(gitTmp, 'wt-feat');

    const run = (cwd, args) => execFileSync('git', args, { cwd, stdio: 'pipe' });

    try {
      fs.mkdirSync(bareDir);
      run(bareDir, ['init', '--bare', '-b', 'main']);

      run(gitTmp, ['clone', bareDir, repoDir]);
      run(repoDir, ['config', 'user.name', 'Test User']);
      run(repoDir, ['config', 'user.email', 'test@example.com']);
      run(repoDir, ['checkout', '-B', 'main']);

      for (let i = 1; i <= 6; i += 1) {
        fs.writeFileSync(path.join(repoDir, `file_${i}.txt`), `v1-${i}\n`, 'utf8');
      }
      run(repoDir, ['add', '.']);
      run(repoDir, ['commit', '-m', 'chore: initial files']);
      run(repoDir, ['push', '-u', 'origin', 'main']);

      // 从另一个克隆推送 1 个提交到 origin/main，制造 behind=1
      run(gitTmp, ['clone', bareDir, peerCloneDir]);
      run(peerCloneDir, ['config', 'user.name', 'Peer User']);
      run(peerCloneDir, ['config', 'user.email', 'peer@example.com']);
      fs.writeFileSync(path.join(peerCloneDir, 'peer.txt'), 'from peer\n', 'utf8');
      run(peerCloneDir, ['add', 'peer.txt']);
      run(peerCloneDir, ['commit', '-m', 'feat: remote commit']);
      run(peerCloneDir, ['push', 'origin', 'main']);

      run(repoDir, ['fetch', 'origin']);

      // 在本地制造 2 个未推送提交（ahead=2）
      fs.writeFileSync(path.join(repoDir, 'local_1.txt'), 'l1\n', 'utf8');
      run(repoDir, ['add', 'local_1.txt']);
      run(repoDir, ['commit', '-m', 'feat: local commit 1']);
      fs.writeFileSync(path.join(repoDir, 'local_2.txt'), 'l2\n', 'utf8');
      run(repoDir, ['add', 'local_2.txt']);
      run(repoDir, ['commit', '-m', 'feat: local commit 2']);

      // 添加辅助 worktree
      run(repoDir, ['worktree', 'add', '-b', 'feat/demo', wtDir]);

      // 制造 7 个工作区改动，覆盖 4 路并发池
      for (let i = 1; i <= 6; i += 1) {
        fs.writeFileSync(path.join(repoDir, `file_${i}.txt`), `v2-${i}\n`, 'utf8');
      }
      fs.writeFileSync(path.join(repoDir, 'new_untracked.txt'), 'new\n', 'utf8');

      const res = await getWorkspaceGitStatus({ cwd: repoDir });
      assert.equal(res.isRepo, true);
      assert.equal(res.branch, 'main');
      assert.equal(res.ahead, 2);
      assert.equal(res.behind, 1);
      assert.equal(res.dirtyCount, 7);
      assert.equal(res.untrackedCount, 1);
      assert.equal(res.diffs.length, 7);
      assert.equal(res.diffs[0].oldText, 'v1-1\n');
      assert.equal(res.diffs[0].newText, 'v2-1\n');

      assert.equal(res.recentCommits.length, 3);
      assert.equal(res.recentCommits[0].subject, 'feat: local commit 2');
      assert.ok(res.recentCommits[0].hash.length >= 7);
      assert.ok(res.recentCommits[0].relativeTime.length > 0);

      assert.equal(res.worktrees.length, 2);
      const mainWt = res.worktrees.find((w) => w.isMain);
      const featWt = res.worktrees.find((w) => !w.isMain);
      assert.ok(mainWt);
      assert.equal(mainWt.branch, 'main');
      assert.equal(mainWt.path, fs.realpathSync(repoDir));
      assert.ok(featWt);
      assert.equal(featWt.branch, 'feat/demo');
      assert.equal(featWt.path, fs.realpathSync(wtDir));
    } finally {
      fs.rmSync(gitTmp, { recursive: true, force: true });
    }
  });
});

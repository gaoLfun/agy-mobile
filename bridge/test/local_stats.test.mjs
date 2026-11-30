/**
 * local_stats.mjs 单元测试：模拟 JSONL 账本，验证 today / 7d / session / all 四档聚合、token 计数与缓存命中率。
 */
import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {
  getLocalUsageStats,
  getSessionTranscriptState,
  getTranscriptPath,
} from '../local_stats.mjs';

function writeTranscript(brainDir, sessionId, lines) {
  const filePath = getTranscriptPath(sessionId, brainDir);
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
  const body = lines
    .map((item) => (typeof item === 'string' ? item : JSON.stringify(item)))
    .join('\n') + '\n';
  fs.writeFileSync(filePath, body, 'utf8');
  return filePath;
}

describe('local_stats 路径校验与四档聚合统计', () => {
  let brainDir;

  before(() => {
    brainDir = fs.mkdtempSync(path.join(os.tmpdir(), 'agy-bridge-stats-'));

    const now = new Date();
    const todayStartMs = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
    const todayTs = new Date(
      Date.now() - todayStartMs >= 2000 ? Date.now() - 1000 : todayStartMs + 1000,
    ).toISOString();
    const twoDaysAgoTs = new Date(todayStartMs - 2 * 24 * 3600 * 1000).toISOString();
    const tenDaysAgoTs = new Date(Date.now() - 10 * 24 * 3600 * 1000).toISOString();

    // session-a：跨 10d / 2d / today 三条有效记录 + 干扰行（非 PLANNER_RESPONSE、坏 JSON、无 token）
    writeTranscript(brainDir, 'session-a', [
      { type: 'USER_INPUT', created_at: todayTs, text: 'hello' },
      '{"type":"PLANNER_RESPONSE", broken_json',
      { type: 'PLANNER_RESPONSE', created_at: todayTs, model: 'gemini-4-hydrogen' },
      {
        type: 'PLANNER_RESPONSE',
        created_at: tenDaysAgoTs,
        model: 'gemini-4-hydrogen',
        input_tokens: 100,
        cache_read_tokens: 300,
        output_tokens: 40,
      },
      {
        type: 'PLANNER_RESPONSE',
        created_at: twoDaysAgoTs,
        model: 'gemini-4-hydrogen',
        input_tokens: 200,
        cache_read_tokens: 600,
        output_tokens: 80,
      },
      {
        type: 'PLANNER_RESPONSE',
        created_at: todayTs,
        model: 'gemini-4-hydrogen',
        input_tokens: 100,
        cache_read_tokens: 900,
        output_tokens: 50,
        status: 'DONE',
        tool_calls: [],
      },
    ]);

    // session-b：今日两条不同模型记录，验证 byModel 排序与多模型汇总
    writeTranscript(brainDir, 'session-b', [
      {
        type: 'PLANNER_RESPONSE',
        created_at: todayTs,
        model: 'gemini-4-neon',
        input_tokens: 300,
        cache_read_tokens: 700,
        output_tokens: 120,
        status: 'RUNNING',
        tool_calls: [{ name: 'read_file' }],
      },
      {
        type: 'PLANNER_RESPONSE',
        created_at: todayTs,
        model: 'gemini-4-hydrogen',
        input_tokens: 50,
        cache_read_tokens: 150,
        output_tokens: 25,
      },
    ]);

    // session-c：仅 10 天前记录（today/7d 不应计入，all 应计入）
    writeTranscript(brainDir, 'session-c', [
      {
        type: 'PLANNER_RESPONSE',
        created_at: tenDaysAgoTs,
        model: 'gemini-3.8-flash',
        input_tokens: 400,
        cache_read_tokens: 600,
        output_tokens: 100,
      },
    ]);
  });

  after(() => {
    if (brainDir) {
      fs.rmSync(brainDir, { recursive: true, force: true });
    }
  });

  it('getTranscriptPath 校验非法 sessionId 并返回标准账本路径', () => {
    assert.equal(getTranscriptPath('', brainDir), null);
    assert.equal(getTranscriptPath('../escape', brainDir), null);
    assert.equal(getTranscriptPath('a/b', brainDir), null);
    assert.equal(getTranscriptPath('foo..bar', brainDir), null);
    assert.equal(
      getTranscriptPath('sess_01.ok-id', brainDir),
      path.join(brainDir, 'sess_01.ok-id', '.system_generated', 'logs', 'transcript.jsonl'),
    );
  });

  it('range=today 仅聚合今日记录并正确计算缓存命中率', async () => {
    const res = await getLocalUsageStats({ range: 'today' }, { brainDir });
    // session-a today: inp=100, cache=900, out=50
    // session-b today: inp=350, cache=850, out=145
    // total: turns=3, inp=450, cache=1750, out=195, denom=2200, hitRate=1750/2200=0.7955
    assert.equal(res.range, 'today');
    assert.equal(res.sessionId, null);
    assert.equal(res.sessionCount, 2);
    assert.equal(res.totalTurns, 3);
    assert.equal(res.inputTokens, 450);
    assert.equal(res.cacheReadTokens, 1750);
    assert.equal(res.outputTokens, 195);
    assert.equal(res.cacheHitRate, Number((1750 / 2200).toFixed(4)));
    assert.equal(res.latestContextTokens, 0);
    assert.equal(res.byModel.length, 2);
    // gemini-4-hydrogen: 150 + 1050 + 75 = 1275 > gemini-4-neon: 300 + 700 + 120 = 1120
    assert.equal(res.byModel[0].model, 'gemini-4-hydrogen');
    assert.equal(res.byModel[0].turns, 2);
    assert.equal(res.byModel[1].model, 'gemini-4-neon');
    assert.equal(res.byModel[1].turns, 1);
  });

  it('range=7d 聚合近 7 天记录并排除 10 天前账本', async () => {
    const res = await getLocalUsageStats({ range: '7d' }, { brainDir });
    // today totals (450, 1750, 195, 3 turns) + session-a 2d ago (200, 600, 80, 1 turn)
    // total: turns=4, inp=650, cache=2350, out=275, denom=3000, hitRate=2350/3000=0.7833
    assert.equal(res.range, '7d');
    assert.equal(res.sessionCount, 2);
    assert.equal(res.totalTurns, 4);
    assert.equal(res.inputTokens, 650);
    assert.equal(res.cacheReadTokens, 2350);
    assert.equal(res.outputTokens, 275);
    assert.equal(res.cacheHitRate, Number((2350 / 3000).toFixed(4)));
    assert.equal(res.latestContextTokens, 0);
  });

  it('range=all 聚合全部历史会话与模型明细', async () => {
    const res = await getLocalUsageStats({ range: 'all' }, { brainDir });
    // 7d (4 turns, 650, 2350, 275) + session-a 10d (100, 300, 40) + session-c 10d (400, 600, 100)
    // total: turns=6, inp=1150, cache=3250, out=415, denom=4400
    assert.equal(res.range, 'all');
    assert.equal(res.sessionCount, 3);
    assert.equal(res.totalTurns, 6);
    assert.equal(res.inputTokens, 1150);
    assert.equal(res.cacheReadTokens, 3250);
    assert.equal(res.outputTokens, 415);
    assert.equal(res.cacheHitRate, Number((3250 / 4400).toFixed(4)));
    assert.equal(res.byModel.length, 3);
  });

  it('range=session 精确统计单会话全量用量、上下文窗口占用与异常会话兜底', async () => {
    const res = await getLocalUsageStats(
      { range: 'session', sessionId: 'session-a' },
      { brainDir },
    );
    // session-a: 3 turns, inp=400, cache=1800, out=170, latestContextTokens = 100 + 900 = 1000
    assert.equal(res.range, 'session');
    assert.equal(res.sessionId, 'session-a');
    assert.equal(res.sessionCount, 1);
    assert.equal(res.totalTurns, 3);
    assert.equal(res.inputTokens, 400);
    assert.equal(res.cacheReadTokens, 1800);
    assert.equal(res.outputTokens, 170);
    assert.equal(res.cacheHitRate, Number((1800 / 2200).toFixed(4)));
    assert.equal(res.latestContextTokens, 1000);
    assert.equal(res.contextWindowLimit, 1000000);

    const missing = await getLocalUsageStats(
      { range: 'session', sessionId: 'non-existent' },
      { brainDir },
    );
    assert.equal(missing.totalTurns, 0);
    assert.equal(missing.cacheHitRate, 0);
    assert.equal(missing.latestContextTokens, 0);

    const traversal = await getLocalUsageStats(
      { range: 'session', sessionId: '../escape' },
      { brainDir },
    );
    assert.equal(traversal.totalTurns, 0);
    assert.equal(traversal.sessionCount, 0);
  });

  it('getSessionTranscriptState 正确识别 completed / running / idle 状态', () => {
    assert.equal(getSessionTranscriptState('session-a', brainDir), 'completed');
    assert.equal(getSessionTranscriptState('session-b', brainDir), 'running');
    assert.equal(getSessionTranscriptState('missing-sid', brainDir), 'idle');
  });
});

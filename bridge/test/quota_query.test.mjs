/**
 * quota_query.mjs 单元测试：纯函数 parseUsageCommandOutput 解析与异常容错（绝不真实调用 agy CLI）。
 */
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { parseUsageCommandOutput } from '../quota_query.mjs';

describe('quota_query parseUsageCommandOutput 纯函数解析', () => {
  it('解析标准空格分隔输出：5 hour / Weekly 剩余百分比、重置时间与 1970 满额未计时', () => {
    const sample = [
      'Quota:',
      'Gemini Models          Weekly Limit Remaining     66%   2026-12-03 07:12 UTC',
      'Claude and GPT models  Five Hour Limit Remaining  100%  1970-01-01 00:00 UTC',
    ].join('\n');

    const res = parseUsageCommandOutput(sample);
    assert.equal(res.rawText, sample);
    assert.equal(res.items.length, 2);

    assert.deepEqual(res.items[0], {
      pool: 'Gemini Models',
      window: 'Weekly Limit Remaining',
      remainingPct: 66,
      resetAt: '2026-12-03T07:12:00.000Z',
      rawReset: '2026-12-03 07:12 UTC',
    });

    // 1970-01-01 表示满额尚未触发倒计时，resetAt 必须为 null
    assert.deepEqual(res.items[1], {
      pool: 'Claude and GPT models',
      window: 'Five Hour Limit Remaining',
      remainingPct: 100,
      resetAt: null,
      rawReset: '1970-01-01 00:00 UTC',
    });
  });

  it('解析 Tab 分隔输出、小数百分比、ISO 时间与缺省重置时间', () => {
    const sample = [
      'Gemini Pro\tFive Hour Limit Remaining\t42.5%\t2026-12-01T15:30:00Z',
      'Claude Pool\tWeekly Limit Remaining\t0%\t',
      'GPT Pool\tFive Hour Limit\t88%',
    ].join('\n');

    const res = parseUsageCommandOutput(sample);
    assert.equal(res.items.length, 3);
    assert.deepEqual(res.items[0], {
      pool: 'Gemini Pro',
      window: 'Five Hour Limit Remaining',
      remainingPct: 42.5,
      resetAt: '2026-12-01T15:30:00.000Z',
      rawReset: '2026-12-01T15:30:00Z',
    });
    assert.deepEqual(res.items[1], {
      pool: 'Claude Pool',
      window: 'Weekly Limit Remaining',
      remainingPct: 0,
      resetAt: null,
      rawReset: '',
    });
    assert.deepEqual(res.items[2], {
      pool: 'GPT Pool',
      window: 'Five Hour Limit',
      remainingPct: 88,
      resetAt: null,
      rawReset: '',
    });
  });

  it('对空值、无效百分比、非预期噪声文本与非法日期容错', () => {
    assert.deepEqual(parseUsageCommandOutput(null), { items: [], rawText: '' });
    assert.deepEqual(parseUsageCommandOutput(undefined), { items: [], rawText: '' });
    assert.deepEqual(parseUsageCommandOutput('   \r\n  '), { items: [], rawText: '' });

    const noisy = [
      'Quota',
      'Some unrelated status banner',
      'Broken\tColOnly',
      'InvalidPct\tWeekly\tNaN%\t2026-12-03 07:12 UTC',
      'Gemini Flash\tFive Hour Limit Remaining\t95%\tnot-a-valid-date',
    ].join('\n');

    const res = parseUsageCommandOutput(noisy);
    assert.equal(res.items.length, 1);
    assert.deepEqual(res.items[0], {
      pool: 'Gemini Flash',
      window: 'Five Hour Limit Remaining',
      remainingPct: 95,
      resetAt: null,
      rawReset: 'not-a-valid-date',
    });
  });
});

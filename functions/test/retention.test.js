'use strict';
// 364차: 오래된 기록 자동 정리
const test = require('node:test');
const assert = require('node:assert');
const { cutoffMs, dateKeyOf, retentionPlan, runRetention, createMemoryRetention, RULES } = require('../src/retention');

const kst = (y, m, d, h = 0) => Date.UTC(y, m - 1, d, h) - 9 * 3600 * 1000; // 한국 시각 → UTC ms

test('보관 기준 날짜 — 한국 날짜, 달 끝 처리, 해 넘김', () => {
  const now = kst(2027, 2, 13, 5); // 2027-02-13 05시(한국)
  assert.equal(dateKeyOf(cutoffMs(now, 14)), '2025-12-13');
  assert.equal(dateKeyOf(cutoffMs(now, 6)), '2026-08-13');
  assert.equal(dateKeyOf(cutoffMs(now, 3)), '2026-11-13');
  assert.equal(cutoffMs(now, 3), kst(2026, 11, 13)); // 그날 한국 0시
  // 5월 31일의 3개월 전 → 2월 마지막 날
  assert.equal(dateKeyOf(cutoffMs(kst(2027, 5, 31, 1), 3)), '2027-02-28');
  // 한국 새벽 1시(UTC로는 전날)도 한국 날짜 기준
  assert.equal(dateKeyOf(cutoffMs(kst(2027, 3, 1, 1), 1)), '2027-02-01');
  const plan = retentionPlan(now);
  assert.deepEqual(plan.map((p) => [p.col, p.months]), RULES.map((r) => [r.col, r.months]));
  assert.deepEqual(Object.fromEntries(plan.map((p) => [p.col, p.months])), {
    orders: 14, staff_calls: 3, stockLogs: 14, stockReports: 14, expiries: 14, stock_counts: 14, taskLogs: 6, stock_items: 14,
  });
});

test('매장마다 기간 지난 것만 지움 (경계 날짜는 남김)', async () => {
  const now = kst(2027, 2, 13, 5);
  const stores = {
    platform6: {
      orders: [
        { id: 'old', timestamp: kst(2025, 12, 12, 23) }, // 14개월 기준(2025-12-13 0시) 전 → 지움
        { id: 'edge', timestamp: kst(2025, 12, 13, 0) }, // 기준 그 시각 → 남김
        { id: 'new', timestamp: kst(2027, 2, 1) },
      ],
      staff_calls: [{ id: 'c1', timestamp: kst(2026, 11, 1) }, { id: 'c2', timestamp: kst(2027, 1, 1) }],
      taskLogs: [{ id: 't1', date: '2026-08-12' }, { id: 't2', date: '2026-08-13' }],
      stockLogs: [{ id: 's1', at: kst(2025, 1, 1) }],
      'stock_items/*/history': [{ id: 'h1', item: '원두', at: kst(2025, 6, 1) }, { id: 'h2', item: '원두', at: kst(2026, 6, 1) }],
      stock_items: [{ id: '원두', at: kst(2020, 1, 1) }], // 품목 문서 자체는 안 지움(sub 규칙은 history만)
    },
    test1: { orders: [{ id: 'x', timestamp: kst(2024, 1, 1) }] },
  };
  const logs = [];
  const r = await runRetention({ data: createMemoryRetention(stores), nowMs: now, log: (m) => logs.push(m) });
  assert.equal(r.stores, 2);
  assert.equal(r.deleted, 6);
  assert.deepEqual(stores.platform6.orders.map((d) => d.id), ['edge', 'new']);
  assert.deepEqual(stores.platform6.staff_calls.map((d) => d.id), ['c2']);
  assert.deepEqual(stores.platform6.taskLogs.map((d) => d.id), ['t2']);
  assert.deepEqual(stores.platform6.stockLogs, []);
  assert.deepEqual(stores.platform6['stock_items/*/history'].map((d) => d.id), ['h2']);
  assert.equal(stores.platform6.stock_items.length, 1);
  assert.deepEqual(stores.test1.orders, []);
  assert.deepEqual(r.byRule, { orders: 2, staff_calls: 1, taskLogs: 1, stockLogs: 1, stock_items: 1 });
  assert.equal(r.errors.length, 0);
  assert.ok(logs.some((l) => l.includes('platform6 패드 주문 1건')));
});

test('한 매장·한 종류가 실패해도 나머지는 계속', async () => {
  const data = {
    listStoreIds: async () => ['a', 'b'],
    deleteOlder: async (s, rule) => {
      if (s === 'a' && rule.col === 'orders') throw new Error('boom');
      return rule.col === 'orders' ? 3 : 0;
    },
  };
  const r = await runRetention({ data, nowMs: kst(2027, 2, 13) });
  assert.equal(r.deleted, 3);
  assert.equal(r.errors.length, 1);
  assert.match(r.errors[0], /a\/orders: boom/);
});

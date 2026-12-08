'use strict';
// 인기 보드게임 순위 (197차)
const test = require('node:test');
const assert = require('node:assert');
const { createHandler } = require('../src/app');
const { createMemoryAttempts } = require('../src/attempts');
const { createMemoryStores } = require('../src/stores');
const { rankPopular, computePopular, refreshAllStores, createMemoryPopular, createPopularRoutes } = require('../src/popular');

test('rankPopular: 상세 1점 · 검색으로 연 것 +2점 · 영상 재생 3점', () => {
  const list = rankPopular(
    [
      { date: '2026-11-30', gameViews: { a: 5, b: 2, c: 1 }, searchViews: { b: 2, c: 9 } },
      { date: '2026-12-01', gameViews: { a: 1 } },
    ],
    [{ date: '2026-12-01', games: { c: 1, d: 2 } }],
  );
  const by = Object.fromEntries(list.map((g) => [g.id, g]));
  assert.equal(by.a.score, 6); // 상세 6
  assert.equal(by.b.score, 2 + 2 * 2); // 상세 2 + 검색 2
  assert.equal(by.c.searches, 1); // 검색은 상세 횟수까지만
  assert.equal(by.c.score, 1 + 2 + 3);
  assert.equal(by.d.score, 6);
  // 같은 점수면 영상 재생 많은 것 → 검색 많은 것 → ID
  assert.deepEqual(list.map((g) => g.id), ['d', 'c', 'b', 'a']);
  assert.deepEqual(rankPopular([], []), []);
});

test('computePopular: 30일 안만, 매장에 없는 게임 빼고, 날짜가 바뀌면 어제 순위를 옮겨 둠', async () => {
  const data = createMemoryPopular({
    daily: { p6: [
      { date: '2026-11-30', gameViews: { a: 3, b: 5, gone: 50 } },
      { date: '2026-10-01', gameViews: { old: 99 } }, // 30일 밖
    ] },
    video: { p6: [{ date: '2026-12-01', games: { a: 2 } }] },
    available: { p6: ['a', 'b', 'old'] },
  });
  const day1 = Date.UTC(2026, 11, 1, 3, 0); // 한국 12-01 12시
  const d1 = await computePopular({ data, storeId: 'p6', nowMs: day1 });
  assert.equal(d1.date, '2026-12-01');
  assert.equal(d1.from, '2026-11-02');
  assert.deepEqual(d1.items.map((i) => i.id), ['a', 'b']); // a = 3 + 6
  assert.deepEqual(d1.yesterday, []);
  // 같은 날 다시 — 어제 순위 그대로(없음)
  data.saved.p6.items = [{ id: 'b' }, { id: 'a' }];
  const d1b = await computePopular({ data, storeId: 'p6', nowMs: day1 + 3600e3 });
  assert.deepEqual(d1b.yesterday, []);
  // 다음 날 — 전날 마지막 순위가 yesterday로
  const d2 = await computePopular({ data, storeId: 'p6', nowMs: day1 + 86400e3 });
  assert.equal(d2.date, '2026-12-02');
  assert.deepEqual(d2.yesterday, ['a', 'b']);
  assert.equal(d2.yesterdayDate, '2026-12-01');
  // 그날 다시 계산해도 yesterday 유지
  const d2b = await computePopular({ data, storeId: 'p6', nowMs: day1 + 86400e3 + 3600e3 });
  assert.deepEqual(d2b.yesterday, ['a', 'b']);
});

test('refreshAllStores: 운영 중인 매장만, 한 매장이 실패해도 계속', async () => {
  const stores = createMemoryStores({
    p6: { name: '플랫폼6', account: {} },
    bad: { name: '오류', account: {} },
    waiting: { name: '대기', account: {}, status: 'pending' },
  });
  const data = createMemoryPopular({ daily: { p6: [{ date: '2026-12-01', gameViews: { a: 1 } }] }, available: { p6: ['a'] } });
  const orig = data.daysSince;
  data.daysSince = async (id, from) => { if (id === 'bad') throw new Error('boom'); return orig(id, from); };
  const warns = [];
  const r = await refreshAllStores({ data, stores, nowMs: Date.UTC(2026, 11, 1, 3), log: { warn: (...a) => warns.push(a) } });
  assert.deepEqual(r, { stores: 2, ok: 1, skipped: 0 });
  assert.equal(warns.length, 1);
  assert.deepEqual(data.saved.p6.items.map((i) => i.id), ['a']);
  assert.equal(data.saved.waiting, undefined);
});

test('292차 refreshAllStores: 영업 시간을 정한 매장은 영업 시간 앞뒤 1시간에만 계산', async () => {
  const stores = createMemoryStores({ p6: { name: '플랫폼6', account: {} }, free: { name: '영업 시간 없음', account: {} } });
  const data = createMemoryPopular({
    daily: { p6: [{ date: '2026-12-07', gameViews: { a: 1 } }], free: [{ date: '2026-12-07', gameViews: { a: 1 } }] },
    available: { p6: ['a'], free: ['a'] },
    hours: { p6: { open: '13:00', close: '02:00' } },
  });
  const kst = (d, h) => Date.UTC(2026, 11, d, h - 9);
  assert.deepEqual(await refreshAllStores({ data, stores, nowMs: kst(8, 6) }), { stores: 2, ok: 1, skipped: 1 }); // 새벽 6시: p6 쉼
  assert.equal(data.saved.p6, undefined);
  assert.ok(data.saved.free);
  assert.deepEqual(await refreshAllStores({ data, stores, nowMs: kst(8, 12) }), { stores: 2, ok: 2, skipped: 0 }); // 열기 1시간 전
  assert.deepEqual(await refreshAllStores({ data, stores, nowMs: kst(9, 2) }), { stores: 2, ok: 2, skipped: 0 }); // 닫은 뒤 1시간 안
});

test('POST /api/popular/refresh: 관리자만, 자기 매장', async () => {
  const fakeVerify = async (t) => {
    if (t === 'admin') return { uid: 'admin-web.platform6', admin: true, store: 'platform6' };
    if (t === 'pad') return { uid: 'pad.platform6.1', pad: true, store: 'platform6', room: 1 };
    throw new Error('bad');
  };
  const stores = createMemoryStores({ platform6: { name: '플랫폼6', account: {} } });
  const data = createMemoryPopular({ daily: { platform6: [{ date: '2026-12-01', gameViews: { a: 2 } }] }, available: { platform6: ['a'] } });
  const now = () => Date.UTC(2026, 11, 1, 3);
  const httpError = (status, code, message) => Object.assign(new Error(message), { status, code });
  const h = createHandler({
    bgg: {}, stores, verifyIdToken: fakeVerify, createToken: async () => 'x', attempts: createMemoryAttempts(), now,
    popular: createPopularRoutes({ data, now, httpError }),
  });
  const call = (token) => h({ method: 'POST', path: '/api/popular/refresh', query: {}, body: {}, headers: token ? { authorization: `Bearer ${token}` } : {} });
  assert.equal((await call()).status, 401);
  assert.equal((await call('pad')).status, 403);
  const r = await call('admin');
  assert.equal(r.status, 200);
  assert.deepEqual(r.body.items.map((i) => [i.id, i.score]), [['a', 2]]);
  assert.ok(data.saved.platform6);
  const none = createHandler({ bgg: {}, stores, verifyIdToken: fakeVerify, createToken: async () => 'x', attempts: createMemoryAttempts(), now });
  assert.equal((await none({ method: 'POST', path: '/api/popular/refresh', query: {}, body: {}, headers: { authorization: 'Bearer admin' } })).status, 503);
});

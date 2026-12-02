'use strict';
// 221차: 건의함 — 관리자가 보내고 목록 보기, 운영자가 모든 매장 건의 보기·답장·상태
const test = require('node:test');
const assert = require('node:assert');
const { createSuggestionRoutes, createMemorySuggestions } = require('../src/suggestions');

const httpError = (status, code, message) => Object.assign(new Error(message), { status, code });
const ctxFor = (store, admin = true) => ({
  requireAdmin: async () => {
    if (!admin) throw httpError(403, 'FORBIDDEN', '관리자만');
    return { store, admin: true };
  },
  rate: () => {},
});

test('관리자가 건의를 보내고 내 매장 것만 보고, 운영자가 답장', async () => {
  const data = createMemorySuggestions();
  let t = 1000;
  const r = createSuggestionRoutes({ data, httpError, now: () => t++ });
  const a = await r.route({ method: 'POST', body: { category: 'feature', text: '  게임 추천 기능 주세요 ' } }, '/api/suggest/create', ctxFor('p6'));
  await r.route({ method: 'POST', body: { category: '이상한값', text: '다른 매장 건의' } }, '/api/suggest/create', ctxFor('test1'));
  await assert.rejects(r.route({ method: 'POST', body: { text: '   ' } }, '/api/suggest/create', ctxFor('p6')), /써 주세요/);
  await assert.rejects(r.route({ method: 'POST', body: { text: 'x'.repeat(1001) } }, '/api/suggest/create', ctxFor('p6')), /1000자/);
  await assert.rejects(r.route({ method: 'POST', body: { text: 'a' } }, '/api/suggest/create', ctxFor('p6', false)), /관리자만/);

  const mine = await r.route({ method: 'GET' }, '/api/suggest/list', ctxFor('p6'));
  assert.equal(mine.items.length, 1);
  assert.deepEqual([mine.items[0].text, mine.items[0].category, mine.items[0].status], ['게임 추천 기능 주세요', 'feature', 'new']);

  const all = await r.opsRoute({ method: 'GET', query: {} }, '/api/ops/suggestions');
  assert.equal(all.items.length, 2);
  assert.equal(all.items[0].storeId, 'test1'); // 최근 것 먼저
  assert.equal(all.items[0].category, 'etc');
  assert.equal(all.items[1].storeName, '매장 p6');

  await r.opsRoute({ method: 'POST', body: { storeId: 'p6', id: a.id, reply: '다음 업데이트에 넣을게요' } }, '/api/ops/suggestions/reply');
  let m = (await r.route({ method: 'GET' }, '/api/suggest/list', ctxFor('p6'))).items[0];
  assert.deepEqual([m.reply, m.status], ['다음 업데이트에 넣을게요', 'seen']);
  assert.ok(m.repliedAt);

  await r.opsRoute({ method: 'POST', body: { storeId: 'p6', id: a.id, status: 'done' } }, '/api/ops/suggestions/reply');
  const open = await r.opsRoute({ method: 'GET', query: { status: 'open' } }, '/api/ops/suggestions');
  assert.deepEqual(open.items.map((x) => x.storeId), ['test1']);
  await assert.rejects(r.opsRoute({ method: 'POST', body: { storeId: 'p6', id: 'nope', status: 'done' } }, '/api/ops/suggestions/reply'), /없는 건의/);
  await assert.rejects(r.opsRoute({ method: 'POST', body: { storeId: 'p6', id: a.id, status: 'x' } }, '/api/ops/suggestions/reply'), /상태/);
});

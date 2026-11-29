'use strict';
// 159차: 게임 영어 이름 + 자세한 설명(AI 요약) + 설명 번역 — 네트워크 없이 (가짜 BGG·AI·번역기)
const test = require('node:test');
const assert = require('node:assert');
const { createGameInfoRoutes, createMemoryGameInfoData, parseSummary } = require('../src/game-info');
const { createHandler } = require('../src/app');
const { createMemoryAttempts } = require('../src/attempts');
const { createMemoryStores } = require('../src/stores');

const httpError = (status, code, message) => Object.assign(new Error(message), { status, code });

function fakeBgg(details, searchMap = {}) {
  const calls = { search: [], details: [] };
  return {
    calls,
    async search(q) { calls.search.push(q); return searchMap[q] || []; },
    async fetchDetailsBatch(ids) {
      calls.details.push([...ids]);
      return new Map(ids.filter((id) => details[id]).map((id) => [id, details[id]]));
    },
  };
}
function fakeTranslator() {
  const calls = [];
  const fn = async (texts, target) => { calls.push({ texts: [...texts], target }); return texts.map((t) => `[${target}]${t}`); };
  fn.calls = calls;
  return fn;
}
const SUMMARY = '보석 칩을 모아 카드를 사고, 카드가 주는 할인으로 더 비싼 카드를 사서 먼저 15점을 모으면 이겨요.';

test('parseSummary: JSON에서 summary만, 너무 짧거나 이상하면 null', () => {
  assert.equal(parseSummary(`여기요 {"summary":"${SUMMARY}"}`), SUMMARY);
  assert.equal(parseSummary('{"summary":"짧음"}'), null);
  assert.equal(parseSummary('그냥 글'), null);
});

test('영어 이름·AI 요약·번역을 채우고, 있는 건 건드리지 않음', async () => {
  const data = createMemoryGameInfoData({ s: {
    a: { title: '스플렌더', geekId: '148228' },
    b: { title: '딕싯', geekId: '39856', bggName: 'Dixit', description: '이미 있는 설명이에요. 사장님이 직접 썼어요.' },
    c: { title: '이상한게임' },
    d: { title: '아줄' },
  } });
  const bgg = fakeBgg(
    { 148228: { bggName: 'Splendor', description: 'Splendor is a game of chip-collecting...' },
      230802: { bggName: 'Azul', description: 'Introduced by the Moors...' } },
    { '아줄': [{ id: '230802', name: 'Azul' }], '이상한게임': [{ id: '1' }, { id: '2' }] },
  );
  const llmCalls = [];
  const llm = async ({ user }) => { llmCalls.push(user); return `{"summary":"${SUMMARY}"}`; };
  const tr = fakeTranslator();
  const r = createGameInfoRoutes({ data, bgg, llm, translator: tr, httpError });
  const out = await r.fill('s', { gameIds: ['a', 'b', 'c', 'd'] });
  const by = Object.fromEntries(out.results.map((x) => [x.id, x]));
  assert.deepEqual([by.a.name, by.a.summary, by.a.translated], ['filled', 'filled', true]);
  assert.deepEqual([by.b.name, by.b.summary, by.b.translated], ['had', 'had', true]); // 있던 설명은 번역만
  assert.deepEqual([by.c.name, by.c.summary], ['notFound', 'noBgg']); // 검색 결과 2개 → 짐작 안 함
  assert.deepEqual([by.d.name, by.d.summary], ['filled', 'filled']); // 검색 결과 1개
  const g = data.games.s;
  assert.equal(g.a.bggName, 'Splendor');
  assert.equal(g.a.description, SUMMARY);
  assert.equal(g.a.descriptionSource, 'ai');
  assert.equal(g.a.translations.ja.description, `[ja]${SUMMARY}`);
  assert.equal(g.a.translations._descSrc, SUMMARY);
  assert.equal(g.d.geekId, undefined); // 검색으로 찾은 번호는 저장 안 함
  assert.equal(g.b.description, '이미 있는 설명이에요. 사장님이 직접 썼어요.');
  assert.equal(llmCalls.length, 2);
  assert.ok(llmCalls[0].includes('Splendor'));
  assert.equal(out.aiCalls, 2);
  assert.equal(tr.calls.length, 3); // 언어마다 한 번에
  assert.equal(tr.calls[0].texts.length, 3);

  // 다시 부르면 BGG·AI·번역 모두 안 부름
  const before = bgg.calls.details.length;
  const out2 = await r.fill('s', { gameIds: ['a', 'b'] });
  assert.equal(bgg.calls.details.length, before);
  assert.equal(tr.calls.length, 3);
  assert.deepEqual(out2.results.map((x) => x.translated), [false, false]);
});

test('번역만(설명을 고친 뒤), 설명을 지우면 번역도 지움, AI·번역기 없으면 건너뜀', async () => {
  const data = createMemoryGameInfoData({ s: {
    a: { title: '스플렌더', description: '새로 고친 설명이에요. 칩을 모아요.', translations: { _descSrc: '옛 설명', en: { description: 'old' } } },
    b: { title: '딕싯', translations: { _descSrc: '옛 설명', en: { description: 'old' }, zh: { description: 'old' } } },
    c: { title: '카탄', geekId: '13' },
  } });
  const tr = fakeTranslator();
  const r = createGameInfoRoutes({ data, bgg: fakeBgg({ 13: { bggName: 'CATAN', description: 'x' } }), translator: tr, httpError });
  await r.fill('s', { gameIds: ['a', 'b'], names: false, summaries: false });
  assert.equal(data.games.s.a.translations.en.description, '[en]새로 고친 설명이에요. 칩을 모아요.');
  assert.equal((data.games.s.b.translations.en || {}).description, undefined);
  assert.equal(data.games.s.b.translations._descSrc, undefined);
  const out = await r.fill('s', { gameIds: ['c'] });
  assert.deepEqual([out.results[0].name, out.results[0].summary], ['filled', 'noAi']);
  await assert.rejects(r.fill('s', { gameIds: [] }), /게임을 골라/);
  await assert.rejects(r.fill('s', { gameIds: Array.from({ length: 11 }, (_, i) => `g${i}`) }), /10개/);
});

test('/api/games/info 는 관리자만, 이용량(aiCalls·bggCalls) 기록', async () => {
  const stores = createMemoryStores({ platform6: { name: '플랫폼6', account: {} } });
  const data = createMemoryGameInfoData({ platform6: { a: { title: '카탄', geekId: '13' } } });
  const gameInfo = createGameInfoRoutes({
    data, bgg: fakeBgg({ 13: { bggName: 'CATAN', description: 'Trade and build.' } }),
    llm: async () => `{"summary":"${SUMMARY}"}`, translator: fakeTranslator(), httpError,
  });
  const tokens = { admin: { uid: 'admin-web.platform6', store: 'platform6', admin: true }, pad: { uid: 'pad.platform6.1', store: 'platform6', pad: true, room: 1 } };
  const handler = createHandler({
    bgg: {}, stores, attempts: createMemoryAttempts(), gameInfo,
    verifyIdToken: async (t) => { if (!tokens[t]) throw new Error('bad'); return tokens[t]; },
    createToken: async () => 'x',
  });
  const call = (tok) => handler({ method: 'POST', path: '/api/games/info', headers: { authorization: `Bearer ${tok}` }, body: { gameIds: ['a'] }, query: {} });
  const denied = await call('pad');
  assert.equal(denied.status, 403);
  const ok = await call('admin');
  assert.equal(ok.status, 200, JSON.stringify(ok.body));
  assert.equal(ok.body.results[0].summary, 'filled');
  assert.equal(data.games.platform6.a.bggName, 'CATAN');
  const usage = await stores.usageSince('platform6', '2000-01-01');
  assert.equal(usage.reduce((n, d) => n + (d.aiCalls || 0), 0), 1);
});

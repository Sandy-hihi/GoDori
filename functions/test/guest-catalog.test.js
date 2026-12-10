'use strict';
// 손님 폰 게임 목록 (327차) — 스냅샷 허용 칸·meta 확인 주기·catalog 캐시·관리자 새로 만들기
const test = require('node:test');
const assert = require('node:assert');
const { createHandler } = require('../src/app');
const { createMemoryAttempts } = require('../src/attempts');
const { createMemoryStores } = require('../src/stores');
const { pickGame, buildCatalog, createMemoryGuest, createGuestRoutes, CHECK_EVERY_MS } = require('../src/guest-catalog');

const httpError = (status, code, message) => Object.assign(new Error(message), { status, code });

const FULL_GAME = {
  title: '스플렌더', bggName: 'Splendor', players: '2~4인', minPlayers: 2, maxPlayers: 4, time: '30분', difficulty: '쉬움', weight: 1.8,
  genres: ['전략'], imageUrl: 'https://img/a.jpg', imageHd: 'https://img/hd.jpg', imageHdBase: 'https://img/a.jpg',
  description: '보석을 모아요', howTo: '1\n2\n3', goodFor: '가족', pickNote: '인기', tags: '카드',
  isRecommended: true, staffPick: true, staffPickName: '민수', staffPickNote: '재밌어요', isAvailable: true,
  // ↓ 손님에게 나가면 안 되는 것들
  wifiPassword: 'secret-wifi', memo: '사장님 메모', geekId: 123, rulebookUrl: 'https://x/pdf', ruleVideo: 'r2:key', purchasePrice: 30000,
  translations: { en: { description: 'Collect gems', time: '30 min', internalNote: 'x' }, fr: { description: 'x' } },
};

test('pickGame: 허용한 칸만 — 와이파이·메모·구매가 등은 안 나감', () => {
  const g = pickGame('g1', FULL_GAME);
  const json = JSON.stringify(g);
  for (const bad of ['secret-wifi', '사장님 메모', 'wifiPassword', 'memo', 'purchasePrice', 'r2:key', 'rulebookUrl', 'geekId', 'internalNote', '"fr"']) {
    assert.ok(!json.includes(bad), `${bad} 가 나감`);
  }
  assert.equal(g.title, '스플렌더');
  assert.equal(g.imageHd, 'https://img/hd.jpg');
  assert.deepEqual(g.translations.en, { description: 'Collect gems', time: '30 min' });
  assert.equal(g.staffName, '민수');
});

test('pickGame: 고화질은 사진이 안 바뀌었을 때만, https 아닌 사진 주소는 뺌', () => {
  assert.equal(pickGame('a', { ...FULL_GAME, imageHdBase: 'https://old.jpg' }).imageHd, undefined);
  assert.equal(pickGame('a', { ...FULL_GAME, imageUrl: 'http://insecure/a.jpg', imageHd: '' }).imageUrl, undefined);
  assert.equal(pickGame('a', { title: 'x', genre: '파티' }).genres[0], '파티'); // 예전 genre 칸
});

test('buildCatalog: 못 쓰는 게임 제외 · 난이도는 매장이 정한 구간(weight) 기준 · 이름 없으면 뺌', () => {
  const info = { hours: { open: '12:00', close: '24:00', closedDays: [1], secret: 'x' }, wifi: 'pw', difficulty: { levels: [
    { id: 1, ko: '아주쉬움', en: 'VE', zh: '', ja: '', color: 0xFF112233, max: 1 }, { id: 2, ko: '쉬움', en: 'E', color: 0xFF000000, max: 2 },
    { id: 3, ko: '보통', color: 1, max: 3 }, { id: 4, ko: '어려움', color: 1, max: 4 }, { id: 5, ko: '아주어려움', color: 1, max: 5 }, { id: 6, ko: '전문', color: 1 },
  ] } };
  const c = buildCatalog({
    store: 'p6', name: '플랫폼6', nowMs: 1000, storeInfo: info, genres: { items: ['전략', '파티'], translations: { en: { 전략: 'Strategy' } } },
    games: [
      { id: 'b', ...FULL_GAME, weight: 2.5 }, // 이 매장 구간으론 '어려움'(3 미만 아님 → 4 미만)
      { id: 'a', ...FULL_GAME, isAvailable: false },
      { id: 'c', isAvailable: true }, // 이름 없음
    ],
  });
  assert.equal(c.games.length, 1);
  assert.equal(c.games[0].difficulty, '보통'); // weight 2.5: max 1,2 지나 3 미만 → 3단계
  assert.deepEqual(c.hours, { open: '12:00', close: '24:00', closedDays: [1] });
  assert.ok(!JSON.stringify(c).includes('wifi'));
  assert.equal(c.difficulty[0].color, '112233');
  assert.equal(c.name, '플랫폼6');
  assert.equal(c.genres.translations.en['전략'], 'Strategy');
});

function setup(settings = { p6: { listEnabled: true } }, extra = {}) {
  let t = Date.UTC(2026, 11, 11, 12);
  const mem = createMemoryGuest({ settings, games: { p6: [{ id: 'a', ...FULL_GAME }] }, sig: { p6: 's1' }, ...extra });
  const routes = createGuestRoutes({ data: mem, getAccount: async () => ({ name: '플랫폼6' }), now: () => t, httpError });
  const ctx = { ip: '1.1.1.1', rate: () => {}, storeStatus: async (s) => (s === 'p6' ? 'active' : s === 'off' ? 'suspended' : null), requireAdmin: async () => ({ store: 'p6' }) };
  const meta = (s = 'p6') => routes.route({ method: 'GET', query: { s } }, '/api/guest/meta', ctx);
  return { mem, routes, ctx, meta, advance: (ms) => { t += ms; } };
}

test('meta: 꺼져 있으면 아무것도 안 만들고 읽지도 않음', async () => {
  const { mem, meta } = setup({ p6: {} });
  const r = await meta();
  assert.equal(r.body.enabled, false);
  assert.equal(mem.counters.readParts, 0);
  assert.equal(mem.counters.readSignature, 0);
});

test('meta: 처음엔 만들고, 60분 안엔 다시 확인도 안 하고, 60분 뒤 같은 서명이면 확인만, 달라지면 새로 만듦', async () => {
  const { mem, meta, advance } = setup();
  const r1 = await meta();
  assert.equal(r1.body.enabled, true);
  assert.equal(r1.body.name, '플랫폼6');
  assert.match(r1.body.catalog, /^\/api\/guest\/catalog\?s=p6&v=[a-z0-9]+$/);
  assert.equal(mem.counters.saveSnapshot, 1);
  assert.match(r1.cache, /s-maxage=600/);

  advance(CHECK_EVERY_MS - 1000);
  await meta();
  assert.equal(mem.counters.saveSnapshot, 1);
  const sigReadsBefore = mem.counters.readSignature;

  advance(2000); // 60분 지남, 서명 같음 → 확인만
  const r3 = await meta();
  assert.equal(mem.counters.readSignature, sigReadsBefore + 1);
  assert.equal(mem.counters.saveSnapshot, 1);
  assert.equal(r3.body.v, r1.body.v);

  advance(CHECK_EVERY_MS + 1000);
  mem.sig.p6 = 's2'; // 게임이 바뀜
  const r4 = await meta();
  assert.equal(mem.counters.saveSnapshot, 2);
  assert.notEqual(r4.body.v, r1.body.v);
  assert.equal(mem.files.size, 1); // 지난 버전은 지움
});

test('meta: 새로 만들기가 실패해도 예전 목록이 있으면 그걸로 답함 (없으면 오류)', async () => {
  const { mem, meta, advance } = setup();
  const r1 = await meta();
  mem.readParts = async () => { throw new Error('boom'); };
  mem.sig.p6 = 's2';
  advance(CHECK_EVERY_MS + 1000);
  const r2 = await meta();
  assert.equal(r2.body.v, r1.body.v);
  const fresh = setup();
  fresh.mem.readParts = async () => { throw new Error('boom'); };
  await assert.rejects(fresh.meta(), /boom/);
});

test('meta·catalog: 이상한 매장 주소·없는 매장·정지 매장은 막음', async () => {
  const { meta, routes, ctx } = setup();
  await assert.rejects(meta('A B'), (e) => e.status === 400);
  await assert.rejects(meta('../x'), (e) => e.status === 400);
  await assert.rejects(meta('nobody'), (e) => e.status === 404);
  await assert.rejects(meta('off'), (e) => e.status === 404);
  await assert.rejects(routes.route({ method: 'GET', query: { s: 'p6', v: '../x' } }, '/api/guest/catalog', ctx), (e) => e.status === 400);
});

test('catalog: 켜진 매장만 · 스냅샷을 긴 캐시로 내보냄 · 없는 버전은 404', async () => {
  const { mem, meta, routes, ctx } = setup();
  const m = await meta();
  const get = (v) => routes.route({ method: 'GET', query: { s: 'p6', v } }, '/api/guest/catalog', ctx);
  const r = await get(m.body.v);
  assert.equal(r.body.games[0].title, '스플렌더');
  assert.match(r.cache, /s-maxage=31536000/);
  await assert.rejects(get('zzzz'), (e) => e.status === 404);
  mem.settings.p6.listEnabled = false;
  await assert.rejects(get(m.body.v), (e) => e.status === 404);
});

test('rebuild: 관리자가 누르면 바로 새로 만듦, 로그인 없으면 거절', async () => {
  const { mem, routes, ctx } = setup();
  const r = await routes.route({ method: 'POST', query: {} }, '/api/guest/rebuild', ctx);
  assert.equal(r.body.ok, true);
  assert.equal(r.body.games, 1);
  assert.equal(mem.counters.saveSnapshot, 1);
  const noAuth = { ...ctx, requireAdmin: async () => { throw httpError(401, 'UNAUTHORIZED', 'x'); } };
  await assert.rejects(routes.route({ method: 'POST', query: {} }, '/api/guest/rebuild', noAuth), (e) => e.status === 401);
});

test('app: /api/guest/meta는 로그인 없이, Cache-Control이 route 값 · 연결 안 된 서버는 503', async () => {
  const stores = createMemoryStores({ p6: { name: '플랫폼6', status: 'active' } });
  const mem = createMemoryGuest({ settings: { p6: { listEnabled: true } }, games: { p6: [{ id: 'a', ...FULL_GAME }] } });
  const now = () => Date.UTC(2026, 11, 11, 12);
  const mk = (guest) => createHandler({ bgg: {}, stores, verifyIdToken: async () => ({}), createToken: async () => 'x', attempts: createMemoryAttempts(), now, guest });
  const h = mk(createGuestRoutes({ data: mem, getAccount: (s) => stores.getAccount(s), now, httpError }));
  const r = await h({ method: 'GET', path: '/api/guest/meta', query: { s: 'p6' }, body: null, headers: {} });
  assert.equal(r.status, 200);
  assert.equal(r.body.enabled, true);
  assert.match(r.headers['Cache-Control'], /s-maxage=600/);
  const cat = await h({ method: 'GET', path: '/api/guest/catalog', query: { s: 'p6', v: r.body.v }, body: null, headers: {} });
  assert.equal(cat.status, 200);
  assert.match(cat.headers['Cache-Control'], /immutable/);
  const off = await mk(null)({ method: 'GET', path: '/api/guest/meta', query: { s: 'p6' }, body: null, headers: {} });
  assert.equal(off.status, 503);
});

test('운영자 스위치(features.guestWeb)가 설정 문서 listEnabled를 같이 켜고 끔 · 사장님(관리자)은 못 바꿈 (329차)', async () => {
  const { createMemoryOps } = require('../src/ops');
  const stores = createMemoryStores({ platform6: { name: '플랫폼6', status: 'active', account: {}, features: {} } });
  const mem = createMemoryGuest({ settings: { platform6: {} }, games: { platform6: [{ id: 'a', ...FULL_GAME }] } });
  const now = () => Date.UTC(2026, 11, 11, 12);
  const guest = createGuestRoutes({ data: mem, getAccount: (s) => stores.getAccount(s), now, httpError });
  const h = createHandler({
    bgg: {}, stores, ops: createMemoryOps({ password: 'ops-password-1' }),
    verifyIdToken: async (t) => {
      if (t === 'ops-token') return { uid: 'ops', ops: true };
      if (t === 'admin-token') return { uid: 'admin.platform6', admin: true, store: 'platform6' };
      throw new Error('bad token');
    },
    createToken: async () => 'x', attempts: createMemoryAttempts(), now, guest,
  });
  const meta = () => h({ method: 'GET', path: '/api/guest/meta', query: { s: 'platform6' }, body: null, headers: {} });
  assert.equal((await meta()).body.enabled, false);
  const own = await h({ method: 'POST', path: '/api/store/features', query: {}, body: { guestWeb: true }, headers: { authorization: 'Bearer admin-token' } });
  assert.equal(own.status, 403);
  assert.equal((await meta()).body.enabled, false);
  const on = await h({ method: 'POST', path: '/api/ops/store-features', query: {}, body: { storeId: 'platform6', guestWeb: true }, headers: { authorization: 'Bearer ops-token' } });
  assert.equal(on.status, 200);
  assert.equal(on.body.features.guestWeb, true);
  assert.equal((await meta()).body.enabled, true);
  await h({ method: 'POST', path: '/api/ops/store-features', query: {}, body: { storeId: 'platform6', guestWeb: false }, headers: { authorization: 'Bearer ops-token' } });
  assert.equal((await meta()).body.enabled, false);
});

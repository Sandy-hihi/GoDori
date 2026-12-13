'use strict';
// 손님 폰 게임 목록 (327차) — 스냅샷 허용 칸·meta 확인 주기·catalog 캐시·관리자 새로 만들기
const test = require('node:test');
const assert = require('node:assert');
const { createHandler } = require('../src/app');
const { createMemoryAttempts } = require('../src/attempts');
const { createMemoryStores } = require('../src/stores');
const { pickGame, buildCatalog, pickMenu, buildMenu, createMemoryGuest, createGuestRoutes, CHECK_EVERY_MS } = require('../src/guest-catalog');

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

test('pickGame: 게임 위치(369차) — 쓴 그대로 나감(번역 안 함), 비면 칸 없음, 번역 칸에 있어도 무시', () => {
  assert.equal(pickGame('a', { ...FULL_GAME, location: '  ㄱ선반 2층 ' }).location, 'ㄱ선반 2층');
  assert.equal('location' in pickGame('a', FULL_GAME), false);
  assert.equal('location' in pickGame('a', { ...FULL_GAME, location: '   ' }), false);
  const g = pickGame('a', { ...FULL_GAME, location: 'A', translations: { en: { location: 'Shelf', description: 'd' } } });
  assert.deepEqual(g.translations.en, { description: 'd' });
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

test('관리자 [새로 만들기]도 운영자가 켜지 않은 매장은 거절 · 게임을 읽지 않음 (329차)', async () => {
  const { mem, routes, ctx } = setup({ p6: {} });
  await assert.rejects(routes.route({ method: 'POST', query: {} }, '/api/guest/rebuild', ctx), (e) => e.status === 403 && e.code === 'OFF');
  assert.equal(mem.counters.readParts, 0);
});

// ── 334차: 메뉴 스냅샷 ──
const MENU_DOCS = [
  { id: 'm2', name: '라떼', category: '커피', price: 4500, imageUrl: 'https://img/l.jpg', sortOrder: 1, translations: { en: { name: 'Latte', secret: 'x' }, fr: { name: 'x' } },
    optionGroups: [{ groupName: '사이즈', isRequired: true, maxSelect: 1, translations: { en: { groupName: 'Size' } }, options: [
      { name: 'R', price: 0, isDefault: true }, { name: 'L', price: 500, translations: { en: { name: 'Large' } } }, { name: 'XL', price: 900 } ] }],
    posSoldOutOptions: ['사이즈|XL'], costPrice: 1200, posCode: 'ZZ9' },
  { id: 'm1', name: '아메리카노', category: '커피', price: '3000', sortOrder: 0 },
  { id: 'm3', name: '피자', category: '음식', price: 9000, isSoldOut: true },
  { id: 'm4', name: '숨은 메뉴', category: '없는카테고리', price: 100 },
  { id: 'm5', name: '', category: '커피', price: 100 },
  { id: 'm6', name: '쿠키', category: '음식', price: 2000, posSoldOut: true, optionGroups: [{ groupName: '빈그룹', options: [] }] },
];

test('pickMenu: 허용한 칸만 · 포스 품절 옵션은 soldOut · 원가·포스 코드·모르는 언어는 안 나감', () => {
  const m = pickMenu('m2', MENU_DOCS[0]);
  const json = JSON.stringify(m);
  for (const bad of ['costPrice', 'ZZ9', '1200', 'secret', '"fr"', 'posCode']) assert.ok(!json.includes(bad), `${bad} 가 나감`);
  assert.equal(m.price, 4500);
  assert.deepEqual(m.tr, { en: 'Latte' });
  assert.equal(m.groups[0].name, '사이즈');
  assert.equal(m.groups[0].required, true);
  assert.deepEqual(m.groups[0].tr, { en: 'Size' });
  assert.equal(m.groups[0].options[1].tr.en, 'Large');
  assert.equal(m.groups[0].options[2].soldOut, true); // posSoldOutOptions
  assert.equal(m.groups[0].options[0].isDefault, true);
  assert.equal(pickMenu('x', { name: 'a', category: 'b', price: 'abc' }).price, 0);
});

test('buildMenu: 카테고리 순서 → sortOrder 순 · 매장 카테고리에 없는 메뉴·이름 없는 메뉴 제외 · 품절은 표시만', () => {
  const c = buildMenu({ store: 'p6', nowMs: 5, menus: MENU_DOCS, categories: { list: ['커피', '음식'], translations: { en: { 커피: 'Coffee' } } } });
  assert.deepEqual(c.items.map((i) => i.id), ['m1', 'm2', 'm6', 'm3']);
  assert.deepEqual(c.categories, [{ name: '커피', tr: { en: 'Coffee' } }, { name: '음식' }]);
  assert.equal(c.items[3].soldOut, true);
  assert.equal(c.items[2].soldOut, true); // 포스 품절
  assert.equal(c.items[2].groups, undefined); // 선택지 없는 옵션 그룹은 뺌
  assert.equal(c.items[0].price, 3000); // 글자 가격도 숫자로
});

test('meta: 주문을 켠 매장은 메뉴 스냅샷도 만들고 menu 주소를 줌 · 60분 안엔 다시 안 읽음 · 목록만 켠 매장은 메뉴를 안 읽음', async () => {
  const menus = { p6: MENU_DOCS };
  const categories = { p6: { list: ['커피', '음식'] } };
  const on = setup({ p6: { listEnabled: true, orderEnabled: true } }, { menus, categories });
  const r1 = await on.meta();
  assert.match(r1.body.menu, /^\/api\/guest\/menu\?s=p6&v=[a-z0-9]+$/);
  assert.equal(on.mem.counters.readMenuParts, 1);
  on.advance(CHECK_EVERY_MS - 1000);
  await on.meta();
  assert.equal(on.mem.counters.readMenuParts, 1);
  on.advance(2000);
  await on.meta();
  assert.equal(on.mem.counters.readMenuParts, 2);

  const m = await on.routes.route({ method: 'GET', query: { s: 'p6', v: r1.body.menuV } }, '/api/guest/menu', on.ctx);
  assert.equal(m.body.items.length, 4);
  assert.match(m.cache, /immutable/);
  const none = await on.routes.route({ method: 'GET', query: { s: 'p6', v: 'zzzz' } }, '/api/guest/menu', on.ctx).catch((e) => e);
  assert.equal(none.status, 404);

  const listOnly = setup({ p6: { listEnabled: true } }, { menus, categories });
  const r = await listOnly.meta();
  assert.equal(r.body.menu, undefined);
  assert.equal(listOnly.mem.counters.readMenuParts || 0, 0);
  const off = await listOnly.routes.route({ method: 'GET', query: { s: 'p6', v: 'abc' } }, '/api/guest/menu', listOnly.ctx).catch((e) => e);
  assert.equal(off.status, 404);
});

test('refreshMenu: 3분 안엔 새로 만들지 않고 지금 것을 줌 · 3분 뒤엔 새로 · 주문 꺼진 매장은 null · 메뉴 메타 실패해도 목록은 나옴', async () => {
  const menus = { p6: MENU_DOCS };
  const categories = { p6: { list: ['커피', '음식'] } };
  const x = setup({ p6: { listEnabled: true, orderEnabled: true } }, { menus, categories });
  await x.meta();
  const a = await x.routes.refreshMenu('p6');
  assert.equal(a.reused, true);
  assert.equal(x.mem.counters.readMenuParts, 1);
  x.advance(3 * 60 * 1000 + 1);
  const b = await x.routes.refreshMenu('p6');
  assert.equal(b.reused, false);
  assert.equal(x.mem.counters.readMenuParts, 2);
  assert.equal(await setup({ p6: { listEnabled: true } }).routes.refreshMenu('p6'), null);

  const bad = setup({ p6: { listEnabled: true, orderEnabled: true } }, { menus, categories });
  bad.mem.readMenuParts = async () => { throw new Error('boom'); };
  const r = await bad.meta();
  assert.equal(r.body.enabled, true);
  assert.equal(r.body.menu, undefined);
});

test('룰 영상 표시(336차): 영상 모드(주문 켠 매장)에서만 video 칸 · 매장 영상 또는 같은 BGG 번호 공용 영상 · 꺼진 매장 스냅샷은 예전과 똑같음', () => {
  const off = pickGame('a', FULL_GAME, null); // 영상 모드 아님
  assert.equal('video' in off, false);
  const none = pickGame('a', { ...FULL_GAME, geekId: 999 }, null, new Set(['123']));
  assert.equal('video' in none, false); // 공용 영상 번호가 다르고 매장 영상도 없음 (ruleVideo가 글자면 무시)
  const shared = pickGame('a', FULL_GAME, null, new Set(['123']));
  assert.equal(shared.video, true);
  const own = pickGame('b', { ...FULL_GAME, geekId: undefined, ruleVideo: { q720: { key: 'rule-videos/p6/b/1.mp4' } } }, null, new Set());
  assert.equal(own.video, true);
  assert.equal(JSON.stringify(own).includes('rule-videos'), false); // 파일 키는 안 나감
  const a = buildCatalog({ store: 'p6', games: [{ id: 'a', ...FULL_GAME }], nowMs: 1 });
  assert.equal(JSON.stringify(a).includes('"video"'), false);
  const b = buildCatalog({ store: 'p6', games: [{ id: 'a', ...FULL_GAME }], nowMs: 1, sharedVideoIds: new Set(['123']) });
  assert.equal(b.games[0].video, true);
});

test('meta(336차): 주문 켠 매장은 영상 표시를 넣어 만들고 서명에 꼬리표 · 인기 순위 위 5개를 30분에 한 번만 읽음 · 목록만 켠 매장은 예전 그대로', async () => {
  const x = setup({ p6: { orderEnabled: true } }, { sharedVideos: ['123'], popular: { p6: ['a', 'b', 'c', 'd', 'e', 'f'] } });
  const m = (await x.meta()).body;
  assert.deepEqual(m.popular, ['a', 'b', 'c', 'd', 'e']);
  const cat = await x.routes.route({ method: 'GET', query: { s: 'p6', v: m.v } }, '/api/guest/catalog', x.ctx);
  assert.equal(cat.body.games[0].video, true);
  assert.equal(x.mem.settings.p6.catalogSig, 's1.v1'); // 영상 모드 꼬리표
  await x.meta();
  await x.meta();
  assert.equal(x.mem.counters.readPopular, 1); // 30분 안엔 다시 안 읽음
  x.advance(31 * 60 * 1000);
  await x.meta();
  assert.equal(x.mem.counters.readPopular, 2);

  const list = setup({ p6: { listEnabled: true } }, { sharedVideos: ['123'], popular: { p6: ['a'] } });
  const lm = (await list.meta()).body;
  assert.equal('popular' in lm, false);
  assert.equal(list.mem.counters.readPopular || 0, 0);
  const lc = await list.routes.route({ method: 'GET', query: { s: 'p6', v: lm.v } }, '/api/guest/catalog', list.ctx);
  assert.equal(JSON.stringify(lc.body).includes('"video"'), false);
  assert.equal(list.mem.settings.p6.catalogSig, 's1'); // 꼬리표 없음
});

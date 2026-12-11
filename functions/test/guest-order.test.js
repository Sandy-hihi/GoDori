'use strict';
// 손님 폰 주문 서버 (329차, 2단계) — 입장·키·제한·awaiting 흐름·수락 한 번만·세션·store 없는 토큰
const test = require('node:test');
const assert = require('node:assert');
const { createHandler } = require('../src/app');
const { createMemoryAttempts } = require('../src/attempts');
const { createMemoryStores } = require('../src/stores');
const { createMemoryOrders } = require('../src/orders');
const { createGuestOrderRoutes, createMemoryGuestOrder, normalizeConfig, seoulDay } = require('../src/guest');

const httpError = (status, code, message) => Object.assign(new Error(message), { status, code });
const MENUS = {
  platform6: {
    m1: { name: '아메리카노', category: '커피', price: 3000, isAvailable: true },
    m2: { name: '피자', category: '음식', price: 90000, isAvailable: true },
  },
};
const T0 = Date.UTC(2026, 11, 11, 5); // 한국 14시

function make({ web = { orderEnabled: true }, order = {}, hours = undefined, status = 'active', menuApi = null, videoApi = null } = {}) {
  let t = T0;
  const stores = createMemoryStores({ platform6: { name: '플랫폼6', status, account: {}, features: {} } });
  const mem = createMemoryGuestOrder({
    settings: { platform6: { web, order } },
    keys: { platform6: { 3: { key: 'KEY3' }, 4: { key: 'KEY4' } } },
    hours: { platform6: hours },
  });
  const orderData = createMemoryOrders({ menus: MENUS, rooms: 11 });
  const calls = { toss: [], stock: [], stats: [] };
  const tokens = [];
  const guestOrder = createGuestOrderRoutes({
    data: mem,
    orderData,
    menuApi,
    videoApi,
    afterCreate: async (user, orderId) => { calls.toss.push([user, orderId]); return null; },
    onCreated: async (s, orderId) => { calls.stock.push([s, orderId]); return null; },
    onAccepted: async (s, orderId) => { calls.stats.push([s, orderId]); return null; }, // 332차: 통계는 접수된 주문만
    now: () => t,
    httpError,
  });
  const h = createHandler({
    bgg: {},
    stores,
    verifyIdToken: async (tok) => {
      if (tok === 'admin-token') return { uid: 'admin.platform6', admin: true, store: 'platform6' };
      if (tok === 'pad-token') return { uid: 'pad.platform6.3', pad: true, store: 'platform6', room: 3 };
      throw new Error('bad token');
    },
    createToken: async () => 'x',
    attempts: createMemoryAttempts(),
    now: () => t,
    guestOrder,
  });
  const call = (method, path, body, token, ip = '1.1.1.1') => h({ method, path, query: {}, body, headers: { ...(token ? { authorization: `Bearer ${token}` } : {}), 'x-forwarded-for': ip } });
  const enter = (table = 3, k = 'KEY3', ip) => call('POST', '/api/guest/enter', { storeId: 'platform6', table, k }, null, ip);
  const place = (token, lines = [{ menuId: 'm1', quantity: 2, options: [] }]) => call('POST', '/api/guest/order', { lines, notes: '' }, token);
  return { h, mem, call, enter, place, calls, tokens, advance: (ms) => { t += ms; } };
}

test('설정 범위·날짜 계산', () => {
  assert.deepEqual(normalizeConfig({}), { paused: false, mode: 'approveAll', sessionHours: 4, awaitMinutes: 10, maxAmount: 100000, dailyLimit: 300 });
  const c = normalizeConfig({ mode: 'prepaid', sessionHours: 99, awaitMinutes: 1, maxAmount: -5, dailyLimit: 'x', paused: true });
  assert.equal(c.mode, 'approveAll');
  assert.equal(c.sessionHours, 12);
  assert.equal(c.awaitMinutes, 3);
  assert.equal(c.maxAmount, 1000);
  assert.equal(c.dailyLimit, 300);
  assert.equal(c.paused, true);
  assert.equal(seoulDay(Date.UTC(2026, 11, 10, 16)), '20261211'); // UTC 16시 = 한국 다음날 1시
});

test('입장: 키가 맞으면 손님 토큰(store 없음) · 틀리거나 꺼짐·없는 테이블은 같은 오류', async () => {
  const x = make();
  const ok = await x.enter();
  assert.equal(ok.status, 200);
  assert.equal(ok.body.mode, 'approveAll');
  assert.match(ok.body.token, /^g1\.platform6\.[A-Za-z0-9]+$/); // 334차: Firebase 토큰이 아니라 세션 번호 — 기존 API의 verifyIdToken이 거절함
  assert.ok(!JSON.stringify(ok.body).includes('admin'));

  const bad = await x.enter(3, 'nope');
  const noTable = await x.enter(9, 'KEY3');
  const off = await make({ web: {} }).enter();
  assert.equal(bad.status, 403);
  for (const r of [bad, noTable, off]) assert.equal(r.body.error, 'ENTER_FAIL');
  assert.equal(bad.body.message, off.body.message);
  assert.equal((await make({ status: 'suspended' }).enter()).body.error, 'ENTER_FAIL');
});

test('입장: 일시정지·영업 시간 밖·테이블당 세션 상한', async () => {
  assert.equal((await make({ order: { paused: true } }).enter()).body.error, 'PAUSED');
  const closed = await make({ hours: { open: '10:00', close: '12:00', closedDays: [] } }).enter(); // 14시
  assert.equal(closed.body.error, 'CLOSED');
  const x = make();
  for (let i = 0; i < 20; i++) assert.equal((await x.enter(3, 'KEY3', `9.9.9.${i}`)).status, 200);
  assert.equal((await x.enter(3, 'KEY3', '8.8.8.8')).status, 429);
  assert.equal((await x.enter(4, 'KEY4', '8.8.8.8')).status, 200); // 다른 테이블은 영향 없음
});

test('주문: 서버가 가격을 다시 계산해 awaiting으로 저장 · 포스·재고는 아직 안 감', async () => {
  const x = make();
  const { token } = (await x.enter()).body;
  const r = await x.place(token);
  assert.equal(r.status, 200);
  assert.equal(r.body.status, 'awaiting');
  assert.equal(r.body.price, 6000);
  const o = x.mem.orders.get(r.body.orderId);
  assert.equal(o.status, 'awaiting');
  assert.equal(o.origin, 'guest');
  assert.equal(o.room, '#3');
  assert.equal(o.expireAt, T0 + 10 * 60 * 1000);
  assert.equal(x.calls.toss.length, 0);
  assert.equal(x.calls.stock.length, 0);
  assert.equal(x.calls.stats.length, 0); // 332차: 확인 대기 주문은 통계에 안 셈
  assert.equal(x.mem.daily.get(`platform6:${seoulDay(T0)}`), 1);
});

test('주문: 금액 상한·없는 메뉴·잘못된 내용·확인 대기 2건 제한', async () => {
  const x = make();
  const { token } = (await x.enter()).body;
  assert.equal((await x.place(token, [{ menuId: 'm2', quantity: 2, options: [] }])).body.error, 'AMOUNT'); // 18만 > 10만
  assert.equal((await x.place(token, [{ menuId: 'zzz', quantity: 1, options: [] }])).body.error, 'MENU_CHANGED');
  assert.equal((await x.place(token, [])).status, 400);
  assert.equal((await x.place(token)).status, 200);
  assert.equal((await x.place(token)).status, 200);
  const third = await x.place(token);
  assert.equal(third.status, 429);
  assert.equal(third.body.error, 'TOO_MANY');
});

test('주문: 세션이 닫히거나 만료되면 거절 · 로그인 없이·가짜 토큰도 거절', async () => {
  const x = make();
  const { token } = (await x.enter()).body;
  assert.equal((await x.place(null)).status, 401);
  assert.equal((await x.place('admin-token')).status, 401); // store가 있는 관리자 토큰은 손님 API 불가
  assert.equal((await x.place('pad-token')).status, 401);
  x.advance(4 * 60 * 60 * 1000 + 1000);
  const late = await x.place(token);
  assert.equal(late.status, 401);
  assert.equal(late.body.error, 'SESSION');
  const y = make();
  const t2 = (await y.enter()).body.token;
  await y.call('POST', '/api/guest/close-table', { table: 3 }, 'admin-token');
  assert.equal((await y.place(t2)).body.error, 'SESSION');
});

test('주문: 하루 상한 · 일시정지로 바뀌면 바로 막힘', async () => {
  const x = make({ order: { dailyLimit: 1, awaitMinutes: 3 } });
  const a = (await x.enter(3, 'KEY3', '1.1.1.1')).body.token;
  const b = (await x.enter(4, 'KEY4', '1.1.1.2')).body.token;
  assert.equal((await x.place(a)).status, 200);
  assert.equal((await x.place(b)).body.error, 'DAILY_LIMIT');
  x.mem.settings.platform6.order = { paused: true };
  assert.equal((await x.place(a)).body.error, 'PAUSED');
});

test('수락: 관리자만 · awaiting → pending · 포스·재고는 한 번만 · 두 번 눌러도 안전', async () => {
  const x = make();
  const { token } = (await x.enter()).body;
  const { orderId } = (await x.place(token)).body;
  assert.equal((await x.call('POST', '/api/order/respond', { orderId, action: 'accept' }, token)).status, 401); // 손님 토큰은 Firebase 토큰이 아니라서 관리자 API가 거절
  assert.equal((await x.call('POST', '/api/order/respond', { orderId, action: 'accept' }, 'pad-token')).status, 403);
  assert.equal((await x.call('POST', '/api/order/respond', { orderId, action: 'accept' })).status, 401);
  const [a, b] = await Promise.all([
    x.call('POST', '/api/order/respond', { orderId, action: 'accept' }, 'admin-token'),
    x.call('POST', '/api/order/respond', { orderId, action: 'accept' }, 'admin-token'),
  ]);
  assert.equal(a.status, 200);
  assert.equal(b.status, 200);
  assert.equal(x.mem.orders.get(orderId).status, 'pending');
  assert.equal(x.calls.toss.length, 1);
  assert.equal(x.calls.stock.length, 1);
  assert.equal(x.calls.stats.length, 1); // 332차: 수락할 때 한 번만 셈
  assert.deepEqual(x.calls.toss[0], [{ store: 'platform6' }, orderId]);
  assert.equal([...x.mem.sessions.values()][0].approved, true);
  // 이미 접수된 주문을 거절하려 하면 알려 줌
  assert.equal((await x.call('POST', '/api/order/respond', { orderId, action: 'reject' }, 'admin-token')).body.error, 'DONE');
});

test('거절·만료·없는 주문·패드 주문에 respond', async () => {
  const x = make();
  const { token } = (await x.enter()).body;
  const { orderId } = (await x.place(token)).body;
  const rej = await x.call('POST', '/api/order/respond', { orderId, action: 'reject' }, 'admin-token');
  assert.equal(rej.body.status, 'rejected');
  assert.equal(x.calls.toss.length, 0);
  assert.equal((await x.call('POST', '/api/order/respond', { orderId, action: 'reject' }, 'admin-token')).body.already, true);

  const y = make();
  const t2 = (await y.enter()).body.token;
  const o2 = (await y.place(t2)).body.orderId;
  y.advance(10 * 60 * 1000 + 1);
  const late = await y.call('POST', '/api/order/respond', { orderId: o2, action: 'accept' }, 'admin-token');
  assert.equal(late.status, 409);
  assert.equal(late.body.error, 'EXPIRED');
  assert.equal(y.mem.orders.get(o2).status, 'expired');
  assert.equal(y.calls.toss.length, 0);

  assert.equal((await y.call('POST', '/api/order/respond', { orderId: 'nope', action: 'accept' }, 'admin-token')).status, 404);
  assert.equal((await y.call('POST', '/api/order/respond', { orderId: 'x', action: 'maybe' }, 'admin-token')).status, 400);
  y.mem.orders.set('pad1', { storeId: 'platform6', status: 'pending', room: '#3' });
  assert.equal((await y.call('POST', '/api/order/respond', { orderId: 'pad1', action: 'accept' }, 'admin-token')).body.error, 'NOT_GUEST');
});

test('첫 주문만 수락(approveFirst): 수락 뒤 같은 폰의 다음 주문은 바로 접수', async () => {
  const x = make({ order: { mode: 'approveFirst' } });
  const { token } = (await x.enter()).body;
  const first = (await x.place(token)).body;
  assert.equal(first.status, 'awaiting');
  await x.call('POST', '/api/order/respond', { orderId: first.orderId, action: 'accept' }, 'admin-token');
  const second = (await x.place(token)).body;
  assert.equal(second.status, 'pending');
  assert.equal(x.mem.orders.get(second.orderId).expireAt, undefined);
  assert.equal(x.calls.toss.length, 2);
  assert.equal(x.calls.stock.length, 2);
  assert.equal(x.calls.stats.length, 2); // 332차: 자동 접수도 셈
  // 다른 폰의 첫 주문은 여전히 수락 필요
  const other = (await x.enter(3, 'KEY3', '2.2.2.2')).body.token;
  assert.equal((await x.place(other)).body.status, 'awaiting');
});

test('QR 키: 관리자만 · 없는 키는 만들어 줌 · 바꾸면 그 테이블 세션이 닫힘', async () => {
  const x = make();
  assert.equal((await x.call('POST', '/api/guest/keys', {}, null)).status, 401);
  assert.equal((await x.call('POST', '/api/guest/keys', {}, 'pad-token')).status, 403);
  const first = await x.call('POST', '/api/guest/keys', {}, 'admin-token');
  assert.equal(first.status, 200);
  assert.equal(first.body.tables.length, 11); // 방 11개
  assert.equal(first.body.tables.find((t) => t.table === 3).key, 'KEY3'); // 있던 키는 그대로
  assert.ok(first.body.tables.find((t) => t.table === 5).key.length >= 20);
  const { token } = (await x.enter()).body;
  const rot = await x.call('POST', '/api/guest/keys', { rotate: 3 }, 'admin-token');
  assert.notEqual(rot.body.tables.find((t) => t.table === 3).key, 'KEY3');
  assert.equal((await x.place(token)).body.error, 'SESSION'); // 예전 QR로 들어온 세션은 닫힘
  assert.equal((await x.enter(3, 'KEY3')).body.error, 'ENTER_FAIL'); // 예전 키는 더 못 씀
  assert.equal((await x.call('POST', '/api/guest/keys', { rotate: 99 }, 'admin-token')).status, 400);
});

test('손님 토큰으로는 기존 매장 API가 전부 거절됨 (store 없음)', async () => {
  const x = make();
  const { token } = (await x.enter()).body;
  for (const [m, p, b] of [
    ['POST', '/api/order/create', { lines: [{ menuId: 'm1', quantity: 1, options: [] }] }],
    ['POST', '/api/store/features', { adminDashboard: true }],
    ['POST', '/api/guest/rebuild', {}],
    ['POST', '/api/guest/keys', {}],
    ['POST', '/api/guest/close-table', { table: 3 }],
    ['POST', '/api/toss/send-order', { orderId: 'x' }],
  ]) {
    const r = await x.call(m, p, b, token);
    assert.ok([401, 403, 404, 503].includes(r.status), `${p} → ${r.status}`);
    assert.notEqual(r.status, 200, p);
  }
});

test('정산되면 세션 닫기 (closeTable)', async () => {
  const x = make();
  const { token } = (await x.enter()).body;
  const { createGuestOrderRoutes: mk } = require('../src/guest');
  const api = mk({ data: x.mem, orderData: createMemoryOrders({ menus: MENUS }), createToken: async () => 'x', httpError });
  assert.equal(await api.closeTable('platform6', 3), 1);
  assert.equal(await api.closeTable('platform6', 'abc'), 0);
  assert.equal((await x.place(token)).body.error, 'SESSION');
});

test('운영자 스위치가 꺼진 매장은 QR 키·테이블 닫기도 거절 (기존 패드 매장 보호)', async () => {
  const x = make({ web: {} });
  assert.equal((await x.call('POST', '/api/guest/keys', {}, 'admin-token')).body.error, 'OFF');
  assert.equal((await x.call('POST', '/api/guest/close-table', { table: 3 }, 'admin-token')).body.error, 'OFF');
  assert.equal(x.mem.keys, undefined);
  assert.equal((await x.enter()).body.error, 'ENTER_FAIL');
});

test('주문 설정(332차): 관리자만 · 값 없이 부르면 지금 설정 · 범위 검사 · 저장하면 바로 적용', async () => {
  const x = make();
  assert.equal((await x.call('POST', '/api/guest/settings', {}, null)).status, 401);
  assert.equal((await x.call('POST', '/api/guest/settings', {}, 'pad-token')).status, 403);
  const cur = await x.call('POST', '/api/guest/settings', {}, 'admin-token');
  assert.deepEqual(cur.body.settings, { paused: false, mode: 'approveAll', sessionHours: 4, awaitMinutes: 10, maxAmount: 100000, dailyLimit: 300 });
  for (const bad of [{ mode: 'prepaid' }, { maxAmount: 10 }, { sessionHours: 2.5 }, { awaitMinutes: '5' }, { dailyLimit: 5000 }, { paused: 'yes' }]) {
    const r = await x.call('POST', '/api/guest/settings', bad, 'admin-token');
    assert.equal(r.status, 400, JSON.stringify(bad));
    assert.equal(r.body.error, 'INVALID_SETTING');
  }
  assert.deepEqual((await x.call('POST', '/api/guest/settings', {}, 'admin-token')).body.settings, cur.body.settings); // 잘못된 값은 아무것도 안 바꿈
  const { token } = (await x.enter()).body;
  const saved = await x.call('POST', '/api/guest/settings', { paused: true, mode: 'approveFirst', maxAmount: 5000 }, 'admin-token');
  assert.equal(saved.body.settings.mode, 'approveFirst');
  assert.equal(saved.body.settings.sessionHours, 4); // 안 보낸 값은 그대로
  assert.equal((await x.place(token)).body.error, 'PAUSED'); // 일시 중지 바로 적용
  await x.call('POST', '/api/guest/settings', { paused: false }, 'admin-token');
  assert.equal((await x.place(token)).body.error, 'AMOUNT'); // 아메리카노 2잔 6,000원 > 최대 5,000원
});

test('주문 설정: 운영자 스위치가 꺼진 매장은 거절', async () => {
  const x = make({ web: {} });
  assert.equal((await x.call('POST', '/api/guest/settings', {}, 'admin-token')).body.error, 'OFF');
  assert.deepEqual(x.mem.settings.platform6.order, {}); // 아무것도 안 씀
});

// ── 334차: 내 주문 상태 조회 · 메뉴 새로 받기 · 세션 번호 토큰 ──
test('내 주문 조회: 내 세션 주문만 · 상태 변화가 보임 · 확인 시간이 지나면 expired · 로그인·남의 토큰은 거절', async () => {
  const x = make({ order: { awaitMinutes: 3 } });
  const a = (await x.enter(3, 'KEY3', '1.1.1.1')).body.token;
  const b = (await x.enter(4, 'KEY4', '1.1.1.2')).body.token;
  const list = (tok) => x.call('POST', '/api/guest/orders', {}, tok);
  assert.deepEqual((await list(a)).body.orders, []);
  const { orderId } = (await x.place(a)).body;
  await x.place(b);
  const r1 = (await list(a)).body;
  assert.equal(r1.orders.length, 1); // 다른 테이블 손님의 주문은 안 보임
  assert.equal(r1.orders[0].orderId, orderId);
  assert.equal(r1.orders[0].status, 'awaiting');
  assert.equal(r1.orders[0].price, 6000);
  assert.deepEqual(r1.orders[0].items, ['아메리카노 x 2']);
  assert.equal(r1.orders[0].notes, ''); // '추가사항 없음'은 비워서
  assert.ok(r1.orders[0].expireAt > 0);
  assert.equal(r1.table, 3);
  assert.ok(!JSON.stringify(r1).includes('sid') && !JSON.stringify(r1).includes('roomColor'));

  await x.call('POST', '/api/order/respond', { orderId, action: 'accept' }, 'admin-token');
  const r2 = (await list(a)).body.orders[0];
  assert.equal(r2.status, 'pending');
  assert.equal(r2.expireAt, undefined);

  const b2 = (await x.place(a)).body.orderId; // 확인 대기가 시간이 지나면
  x.advance(3 * 60 * 1000 + 1000);
  const late = (await list(a)).body.orders.find((o) => o.orderId === b2);
  assert.equal(late.status, 'expired');

  assert.equal((await x.call('POST', '/api/guest/orders', {}, null)).status, 401);
  assert.equal((await x.call('POST', '/api/guest/orders', {}, 'admin-token')).status, 401);
  assert.equal((await x.call('POST', '/api/guest/orders', {}, 'g1.platform6.nope')).status, 401); // 없는 세션
  assert.equal((await x.call('POST', '/api/guest/orders', {}, 'g1.other.s1')).status, 403); // 없는 매장 → store 상태 확인에서 거절
});

test('손님 토큰: 형식이 다르면 거절 · 기존 관리자 API에는 통하지 않음 · 세션이 닫히면 조회도 안 됨', async () => {
  const x = make();
  const a = (await x.enter()).body.token;
  for (const bad of ['g1.platform6', 'g1..s1', 'g2.platform6.s1', 'g1.platform6.s1/../x', 'g1.PLATFORM6.s1']) {
    assert.equal((await x.call('POST', '/api/guest/orders', {}, bad)).status, 401, bad);
  }
  assert.equal((await x.call('POST', '/api/guest/keys', {}, a)).status, 401); // 관리자 API
  await x.call('POST', '/api/guest/close-table', { table: 3 }, 'admin-token');
  assert.equal((await x.call('POST', '/api/guest/orders', {}, a)).body.error, 'SESSION');

  // 조회는 세션 문서를 20초 기억 — 읽기를 아끼는 대신 테이블을 닫은 뒤 최대 20초는 조회가 됨(주문 보내기는 바로 막힘)
  const y = make();
  const b = (await y.enter()).body.token;
  assert.equal((await y.call('POST', '/api/guest/orders', {}, b)).status, 200);
  await y.call('POST', '/api/guest/close-table', { table: 3 }, 'admin-token');
  assert.equal((await y.call('POST', '/api/guest/orders', {}, b)).status, 200);
  assert.equal((await y.place(b)).body.error, 'SESSION');
  y.advance(21 * 1000);
  assert.equal((await y.call('POST', '/api/guest/orders', {}, b)).body.error, 'SESSION');
});

test('메뉴 새로 받기: 손님만 · 주소를 돌려줌 · 연결 안 됐거나 주문이 꺼진 매장은 거절', async () => {
  const asked = [];
  const menuApi = { refreshMenu: async (s) => { asked.push(s); return { v: 'abc1' }; }, menuUrl: (s, v) => `/api/guest/menu?s=${s}&v=${v}` };
  const x = make({ menuApi });
  const a = (await x.enter()).body.token;
  const r = await x.call('POST', '/api/guest/menu-refresh', {}, a);
  assert.equal(r.status, 200);
  assert.deepEqual(r.body, { ok: true, menuV: 'abc1', menu: '/api/guest/menu?s=platform6&v=abc1' });
  assert.deepEqual(asked, ['platform6']);
  assert.equal((await x.call('POST', '/api/guest/menu-refresh', {}, null)).status, 401);
  assert.equal((await x.call('POST', '/api/guest/menu-refresh', {}, 'admin-token')).status, 401);
  assert.equal(asked.length, 1);

  const off = make({ menuApi: { refreshMenu: async () => null, menuUrl: () => '' } });
  const t2 = (await off.enter()).body.token;
  assert.equal((await off.call('POST', '/api/guest/menu-refresh', {}, t2)).body.error, 'OFF');
  const none = make();
  const t3 = (await none.enter()).body.token;
  assert.equal((await none.call('POST', '/api/guest/menu-refresh', {}, t3)).body.error, 'NO_MENU');
});

test('룰 영상(336차): 세션이 있어야 재생 주소를 받음 · 손님용(인트로 없음) 옵션 · 세션 밖은 거절', async () => {
  const asked = [];
  const videoApi = { playUrl: async (q, store, opts) => { asked.push([q, store, opts]); return { q720: { url: 'https://r2/x', sizeBytes: 1000 }, chapters: [{ t: 1, title: '준비' }] }; } };
  const x = make({ videoApi });
  const a = (await x.enter()).body.token;
  const r = await x.call('POST', '/api/guest/video', { gameId: 'g1' }, a);
  assert.equal(r.status, 200);
  assert.equal(r.body.ok, true);
  assert.equal(r.body.q720.url, 'https://r2/x');
  assert.deepEqual(asked, [[{ gameId: 'g1', count: '1' }, 'platform6', { guest: true }]]);
  assert.equal((await x.call('POST', '/api/guest/video', { gameId: 'g1' }, null)).status, 401); // 로그인 없이 못 받음
  assert.equal((await x.call('POST', '/api/guest/video', { gameId: 'g1' }, 'admin-token')).status, 401);
  assert.equal((await x.call('POST', '/api/guest/video', {}, a)).body.error, 'INVALID_GAME_ID');
  assert.equal(asked.length, 1);
  const none = make();
  const t2 = (await none.enter()).body.token;
  assert.equal((await none.call('POST', '/api/guest/video', { gameId: 'g1' }, t2)).body.error, 'NO_VIDEO');
});

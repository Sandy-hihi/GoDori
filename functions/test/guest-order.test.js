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

function make({ web = { orderEnabled: true }, order = {}, hours = undefined, status = 'active' } = {}) {
  let t = T0;
  const stores = createMemoryStores({ platform6: { name: '플랫폼6', status, account: {}, features: {} } });
  const mem = createMemoryGuestOrder({
    settings: { platform6: { web, order } },
    keys: { platform6: { 3: { key: 'KEY3' }, 4: { key: 'KEY4' } } },
    hours: { platform6: hours },
  });
  const orderData = createMemoryOrders({ menus: MENUS, rooms: 11 });
  const calls = { toss: [], stock: [] };
  const tokens = [];
  const guestOrder = createGuestOrderRoutes({
    data: mem,
    orderData,
    createToken: async (uid, claims) => { tokens.push([uid, claims]); return `guest:${JSON.stringify(claims)}`; },
    afterCreate: async (user, orderId) => { calls.toss.push([user, orderId]); return null; },
    onCreated: async (s, orderId) => { calls.stock.push([s, orderId]); return null; },
    now: () => t,
    httpError,
  });
  const h = createHandler({
    bgg: {},
    stores,
    verifyIdToken: async (tok) => {
      if (tok === 'admin-token') return { uid: 'admin.platform6', admin: true, store: 'platform6' };
      if (tok === 'pad-token') return { uid: 'pad.platform6.3', pad: true, store: 'platform6', room: 3 };
      if (tok.startsWith('guest:')) return JSON.parse(tok.slice(6));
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
  const [uid, claims] = x.tokens[0];
  assert.match(uid, /^guest\.platform6\./);
  assert.equal(claims.guest, true);
  assert.equal(claims.gstore, 'platform6');
  assert.equal(claims.table, 3);
  assert.ok(!('store' in claims) && !('admin' in claims) && !('pad' in claims));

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
  assert.equal((await x.call('POST', '/api/order/respond', { orderId, action: 'accept' }, token)).status, 403); // 손님 토큰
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

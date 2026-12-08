'use strict';
// 239차: 재고 지금 수량·부족 신고 (src/stock-live.js)
const test = require('node:test');
const assert = require('node:assert');
const { createStockLiveRoutes, createMemoryStockLive, seoulDay } = require('../src/stock-live');

const httpError = (status, code, message) => Object.assign(new Error(message), { status, code });
const PAD = { uid: 'admin-pad.p6', admin: true, store: 'p6' };
const STAFF = { uid: 'stock-staff.p6.minsu', stock: true, store: 'p6', staff: 'minsu' }; // 247차: 직원 개인 아이디
const GUEST = { uid: 'pad.p6.3', pad: true, store: 'p6' };

function make({ features = { stock: true }, items, account = null } = {}) {
  const data = createMemoryStockLive({
    p6: items || {
      cola: { name: '콜라', unit: '캔', minQty: 24, alertOn: true, qty: 30 },
      cup: { name: '종이컵', unit: '줄', minQty: 5 }, // 알림 안 켬
      sleeve: { name: '슬리브', unit: '개' },
    },
  });
  const sent = [];
  let t = Date.UTC(2026, 11, 3, 3, 0); // 한국 12-03 12:00
  const r = createStockLiveRoutes({ data, notify: async (s, m) => { sent.push(m); return 1; }, httpError, now: () => t });
  const call = (user, path, body) => r.route({ method: 'POST', body }, path, {
    requireStoreUser: async () => ({ ...user }), rate: () => {}, features: async () => features,
    ...(account ? { account: async () => ({ ...account, features }) } : {}),
  });
  return { data, sent, call, later: (ms) => { t += ms; } };
}

test('수량 바꾸기: 지금 수량으로·더하기/빼기, 기록 하나, 없는 품목은 건너뜀', async () => {
  const { data, call, sent } = make();
  const res = await call(PAD, '/api/stock/qty', {
    changes: [{ itemId: 'sleeve', mode: 'set', value: 100 }, { itemId: 'sleeve', mode: 'add', value: -12 }, { itemId: 'nope', mode: 'set', value: 1 }],
    source: 'task', by: '도유석',
  });
  assert.deepEqual(res.items, [{ id: 'sleeve', before: null, after: 88 }]);
  assert.equal(data.st.items.p6.sleeve.qty, 88);
  assert.equal(data.st.logs.length, 1);
  assert.equal(data.st.logs[0].by, '도유석');
  assert.equal(data.st.logs[0].source, 'task');
  assert.equal(data.st.logs[0].changes.length, 2);
  assert.equal(data.st.logs[0].reason, 'task'); // 업무에서 온 건 사유도 업무
  assert.deepEqual(data.st.history.sleeve, [{ delta: 88, before: null, after: 88, reason: 'task', by: '도유석' }]); // 품목 기록은 합쳐서 한 줄
  assert.equal(sent.length, 0);
  await call(PAD, '/api/stock/qty', { changes: [{ itemId: 'sleeve', mode: 'add', value: 12 }], reason: 'in' });
  assert.deepEqual(data.st.history.sleeve.at(-1), { delta: 12, before: 88, after: 100, reason: 'in', by: '매장 패드' });
  await call(PAD, '/api/stock/qty', { changes: [{ itemId: 'sleeve', mode: 'set', value: 100 }] }); // 같은 숫자 → 품목 기록 없음
  assert.equal(data.st.history.sleeve.length, 2);
  assert.equal(data.st.logs.at(-1).reason, 'fix');
  // 0 아래로는 안 내려감
  await call(PAD, '/api/stock/qty', { changes: [{ itemId: 'sleeve', mode: 'add', value: -1000 }] });
  assert.equal(data.st.items.p6.sleeve.qty, 0);
  await assert.rejects(call(PAD, '/api/stock/qty', { changes: [{ itemId: 'sleeve', mode: 'set', value: -1 }] }), /0 이상/);
  await assert.rejects(call(PAD, '/api/stock/qty', { changes: [] }), /바꿀 재고/);
  await assert.rejects(call(PAD, '/api/stock/qty', { changes: [{ itemId: 'a/b', value: 1 }] }), /어느 품목/);
});

test('부족 알림: 알림 켠 품목이 적정 재고보다 적어질 때만, 하루 한 번', async () => {
  const { data, call, sent, later } = make();
  await call(STAFF, '/api/stock/qty', { changes: [{ itemId: 'cup', mode: 'set', value: 1 }] }); // 알림 안 켬
  assert.equal(sent.length, 0);
  const r = await call(STAFF, '/api/stock/qty', { changes: [{ itemId: 'cola', mode: 'set', value: 10 }] });
  assert.equal(r.alerted, 1);
  assert.equal(sent[0].title, '재고 부족: 콜라');
  assert.equal(sent[0].body, '콜라 10캔 남음 (적정 24캔)');
  assert.equal(data.st.items.p6.cola.lowAlertDay, seoulDay(Date.UTC(2026, 11, 3, 3, 0)));
  assert.equal(data.st.logs.at(-1).by, '직원');
  await call(STAFF, '/api/stock/qty', { changes: [{ itemId: 'cola', mode: 'add', value: -2 }] }); // 같은 날 또 → 안 보냄
  assert.equal(sent.length, 1);
  later(24 * 60 * 60 * 1000); // 다음 날
  await call(STAFF, '/api/stock/qty', { changes: [{ itemId: 'cola', mode: 'add', value: -1 }] });
  assert.equal(sent.length, 2);
});

test('재고 부족 신고: 품목과 상관없이 항상 알림, 글만도 됨', async () => {
  const { data, call, sent } = make();
  const a = await call(PAD, '/api/stock/report', { itemId: 'cup', by: '김알바' }); // 알림 안 켠 품목이어도
  assert.equal(a.pushed, 1);
  assert.equal(sent[0].title, '재고 부족 신고');
  assert.equal(sent[0].body, '종이컵 (김알바)');
  await call(STAFF, '/api/stock/report', { text: '빨대 다 떨어짐' });
  assert.equal(sent[1].body, '빨대 다 떨어짐 (직원)');
  assert.equal(data.st.reports[0].from, 'pad');
  assert.equal(data.st.reports[1].from, 'phone');
  await assert.rejects(call(PAD, '/api/stock/report', {}), /품목을 고르거나/);
  await assert.rejects(call(PAD, '/api/stock/report', { itemId: 'nope' }), /없는 품목/);
});

test('재고관리를 안 쓰는 매장·손님 패드는 막힘', async () => {
  await assert.rejects(make({ features: { stock: true, useStock: false } }).call(PAD, '/api/stock/qty', { changes: [{ itemId: 'cola', value: 1 }] }), /쓰지 않는/);
  await assert.rejects(make({ features: {} }).call(PAD, '/api/stock/report', { text: 'x' }), /쓰지 않는/);
  await assert.rejects(make().call(GUEST, '/api/stock/qty', { changes: [{ itemId: 'cola', value: 1 }] }), /바꿀 수 없는/);
});

test('247차: 직원 개인 아이디 — 기록 이름은 명단 이름, 멈춘 아이디·예전 partner 로그인은 막힘', async () => {
  const account = { staffAccounts: { minsu: { key: 'k1', name: '민수', hash: 'x', active: true }, jiho: { key: 'k2', name: '지호', hash: 'x', active: false } } };
  const { data, call, sent } = make({ account });
  // 다른 이름을 보내도 로그인한 직원 이름으로 남음
  await call(STAFF, '/api/stock/qty', { changes: [{ itemId: 'sleeve', mode: 'set', value: 10 }], by: '사장님' });
  assert.equal(data.st.logs.at(-1).by, '민수');
  await call(STAFF, '/api/stock/report', { text: '빨대' });
  assert.match(sent.at(-1).body, /민수/);
  // 그만둔(멈춘) 직원
  const JIHO = { uid: 'stock-staff.p6.jiho', stock: true, store: 'p6', staff: 'jiho' };
  await assert.rejects(call(JIHO, '/api/stock/qty', { changes: [{ itemId: 'sleeve', mode: 'set', value: 1 }] }), /사용이 멈춘/);
  // 명단에서 빠진 아이디
  const GONE = { uid: 'stock-staff.p6.who', stock: true, store: 'p6', staff: 'who' };
  await assert.rejects(call(GONE, '/api/stock/qty', { changes: [{ itemId: 'sleeve', mode: 'set', value: 1 }] }), /사용이 멈춘/);
  // 예전 공용 partner 로그인
  const OLD = { uid: 'stock.p6', stock: true, store: 'p6' };
  await assert.rejects(call(OLD, '/api/stock/qty', { changes: [{ itemId: 'sleeve', mode: 'set', value: 1 }] }), /다시 로그인/);
  // 매장용 패드는 보낸 이름 그대로
  await call(PAD, '/api/stock/qty', { changes: [{ itemId: 'sleeve', mode: 'set', value: 3 }], by: '지호' });
  assert.equal(data.st.logs.at(-1).by, '지호');
});

// ── 292차: 패드 주문 → 재고 자동 차감 ──
const { orderStockChanges, orderNote } = require('../src/stock-live');
const OWNER = { uid: 'stock-owner.p6', stock: true, store: 'p6' };
const WEB = { uid: 'admin-web.p6', admin: true, store: 'p6' };

test('292차 주문 → 뺄 재고 계산: 개수만큼, 옵션 조건, 같은 품목 합침, 잘못된 연결 무시', () => {
  const menus = new Map([
    ['ame', { stockUse: [{ item: 'cup', qty: 1 }, { item: 'bean', qty: 1, when: { group: '샷', name: '샷 추가' } }] }],
    ['cola', { stockUse: [{ item: 'cola', qty: 1 }, { item: 'cup', qty: 0.5 }, { item: 'a/b', qty: 1 }, { item: 'x', qty: -1 }] }],
    ['none', {}],
  ]);
  const lines = [
    { menuId: 'ame', quantity: 2, options: [{ group: '샷', name: '샷 추가', price: 500 }] },
    { menuId: 'ame', quantity: 1, options: [] },
    { menuId: 'cola', quantity: 2 },
    { menuId: 'none', quantity: 1 },
  ];
  assert.deepEqual(orderStockChanges(lines, menus), [{ itemId: 'cup', value: -4 }, { itemId: 'bean', value: -2 }, { itemId: 'cola', value: -2 }]);
  assert.deepEqual(orderStockChanges([], menus), []);
  assert.equal(orderNote({ room: '#3', lines: [{ name: '아메리카노', quantity: 2 }] }), '주문 #3 · 아메리카노 x2');
});

function makeOrder({ on = true, features = { stock: true } } = {}) {
  const data = createMemoryStockLive({
    p6: {
      cola: { name: '콜라', unit: '캔', minQty: 24, alertOn: true, qty: 25 },
      cup: { name: '종이컵', unit: '개', qty: 1 },
      bean: { name: '원두', unit: 'g' }, // 지금 수량 모름
    },
  });
  if (on) data.config.p6 = { orderDeduct: true };
  const sent = [];
  const t = Date.UTC(2026, 11, 3, 3, 0);
  const r = createStockLiveRoutes({ data, notify: async (s, m) => { sent.push(m); return 1; }, httpError, now: () => t, features: async () => features });
  const call = (user, path, body) => r.route({ method: 'POST', body }, path, {
    requireStoreUser: async () => ({ ...user }), rate: () => {}, features: async () => features,
  });
  const menus = new Map([['cola', { stockUse: [{ item: 'cola', qty: 1 }, { item: 'cup', qty: 1 }, { item: 'bean', qty: 10 }] }]]);
  const doc = { room: '#3', lines: [{ menuId: 'cola', name: '콜라', quantity: 2, options: [] }] };
  return { data, sent, r, call, menus, doc };
}

test('292차 주문 차감: 켠 매장만, 모르는 수량은 안 뺌, 0 아래로 안 내려감, 부족 알림, 기록에 주문 번호', async () => {
  const off = makeOrder({ on: false });
  assert.deepEqual(await off.r.deductOrder('p6', 'o1', off.doc, off.menus), { skipped: 'OFF' });
  const noStock = makeOrder({ features: { stock: false } });
  assert.deepEqual(await noStock.r.deductOrder('p6', 'o1', noStock.doc, noStock.menus), { skipped: 'OFF' });

  const { data, sent, r, doc, menus } = makeOrder();
  const res = await r.deductOrder('p6', 'o1', doc, menus);
  assert.deepEqual(res.items, [{ id: 'cola', before: 25, after: 23 }, { id: 'cup', before: 1, after: 0 }]);
  assert.equal(data.st.items.p6.bean.qty, undefined); // 모름 → 그대로
  assert.equal(sent.length, 1); // 콜라 적정 24 아래
  const log = data.st.logs[0];
  assert.equal(log.source, 'order');
  assert.equal(log.orderId, 'o1');
  assert.equal(log.note, '주문 #3 · 콜라 x2');
  assert.deepEqual(await r.deductOrder('p6', 'o2', { room: '#1', lines: [{ menuId: 'x', quantity: 1 }] }, menus), { skipped: 'NO_LINK' });
});

test('292차 주문 되돌리기: 뺀 만큼만 다시 더함, 한 번만, 사장님·관리자만, 주문 기록만', async () => {
  const { data, r, call, doc, menus } = makeOrder();
  await r.deductOrder('p6', 'o1', doc, menus);
  const logId = data.st.logs[0].id;
  await assert.rejects(call(STAFF, '/api/stock/undo-order', { logId }), (e) => e.status === 403);
  const res = await call(OWNER, '/api/stock/undo-order', { logId });
  assert.deepEqual(res.items, [{ id: 'cola', before: 23, after: 25 }, { id: 'cup', before: 0, after: 1 }]); // 종이컵은 실제로 뺀 1개만
  await assert.rejects(call(PAD, '/api/stock/undo-order', { logId }), (e) => e.status === 403); // 매장 패드(PIN)는 안 됨
  await assert.rejects(call(WEB, '/api/stock/undo-order', { logId }), (e) => e.status === 409);
  await call(PAD, '/api/stock/qty', { changes: [{ itemId: 'cola', mode: 'add', value: 1 }] });
  const fixLog = data.st.logs[data.st.logs.length - 1];
  fixLog.id = 'fix1';
  await assert.rejects(call(WEB, '/api/stock/undo-order', { logId: 'fix1' }), (e) => e.status === 400);
  await assert.rejects(call(WEB, '/api/stock/undo-order', { logId: 'nope' }), (e) => e.status === 404);
  // 재고 앱이 주문인 척 못 함
  await call(STAFF, '/api/stock/qty', { changes: [{ itemId: 'cola', mode: 'add', value: -1 }], source: 'order', reason: 'order' });
  const last = data.st.logs[data.st.logs.length - 1];
  assert.notEqual(last.source, 'order');
  assert.notEqual(last.reason, 'order');
});

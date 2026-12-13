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

// ── 313차: 토스 포스 연결 매장 — 포스 주문 줄로 차감·취소 복구 ──
function makePos({ orderDeduct = true, tossPos = true, via = 'plugin' } = {}) {
  const data = createMemoryStockLive({
    p6: { pepsi: { name: '펩시 제로 라임', unit: '캔', qty: 10 }, cup: { name: '컵', unit: '개', qty: 100 }, ice: { name: '얼음', unit: 'kg', qty: 5 } },
  });
  data.config.p6 = { orderDeduct };
  data.posLink.p6 = { mode: 'live', via };
  data.stockMenus.p6 = [
    { id: 'm-pepsi', stockUse: [{ item: 'pepsi', qty: 1 }] },
    { id: 'm-ame', stockUse: [{ item: 'cup', qty: 1 }, { item: 'ice', qty: 0.2, when: { group: '온도', name: 'ICE' } }] },
    { id: 'm-ame-big', stockUse: [{ item: 'cup', qty: 2 }] },
  ];
  const menuMap = { 'm-pepsi': '100', 'm-ame': '200', 'm-ame-big': '200:7=71' };
  let t = Date.UTC(2026, 11, 10, 3, 0);
  data.st.later = (ms) => { t += ms; };
  const r = createStockLiveRoutes({ data, notify: async () => 1, httpError, now: () => t, features: async () => ({ stock: true, tossPos }) });
  const send = (body) => r.applyPosLines('p6', menuMap, body);
  return { data, r, send };
}
const L = (itemId, quantity, choices = []) => ({ itemId, quantity, choices });

test('포스 연결 매장: 플러그인 줄 신호가 오기 전엔 패드 주문 때 빼고, 온 뒤로는 포스 주문 줄로만 뺌', async () => {
  const { data, r, send } = makePos();
  const padDoc = { room: '#2', lines: [{ menuId: 'm-pepsi', quantity: 1, options: [] }] };
  const menus = new Map([['m-pepsi', { stockUse: [{ item: 'pepsi', qty: 1 }] }]]);
  // 플러그인 0.5.0을 올리기 전 — 예전처럼(재고 차감이 멈추지 않음)
  assert.equal((await r.deductOrder('p6', 'o0', padDoc, menus)).ok, true);
  assert.equal(data.st.items.p6.pepsi.qty, 9);
  const res = await send({ posOrderId: 'P1001', orderState: 'OPENED', unpaid: 1500, lines: [L('100', 2)] });
  assert.equal(res.ok, true);
  assert.equal(data.st.items.p6.pepsi.qty, 7);
  assert.ok(data.posLink.p6.linesAt > 0);
  // 줄 신호를 받은 뒤(설정은 1분 기억이라 1분 뒤부터) — 패드 주문 때는 안 뺌
  data.st.later(61 * 1000);
  assert.deepEqual(await r.deductOrder('p6', 'o1', padDoc, menus), { skipped: 'POS' });
  assert.equal(data.st.items.p6.pepsi.qty, 7);
  assert.equal(data.st.logs.at(-1).source, 'pos');
  assert.equal(data.st.logs.at(-1).reason, 'order');
});

test('포스 연결 안 된 매장·스위치 꺼진 매장은 예전처럼(패드 주문 때 뺌 / 포스 줄은 무시)', async () => {
  const a = makePos({ via: 'api' });
  const menus = new Map([['m-pepsi', { stockUse: [{ item: 'pepsi', qty: 1 }] }]]);
  const res = await a.r.deductOrder('p6', 'o1', { room: '#2', lines: [{ menuId: 'm-pepsi', quantity: 1, options: [] }] }, menus);
  assert.equal(res.ok, true);
  assert.equal(a.data.st.items.p6.pepsi.qty, 9);
  assert.equal(a.data.posLink.p6.linesAt, undefined);
  assert.deepEqual(await a.send({ posOrderId: 'P1', orderState: 'OPENED', lines: [L('100', 1)] }), { skipped: 'OFF' });
  const b = makePos({ orderDeduct: false });
  assert.deepEqual(await b.send({ posOrderId: 'P1', orderState: 'OPENED', lines: [L('100', 1)] }), { skipped: 'OFF' });
  assert.equal(b.data.st.items.p6.pepsi.qty, 10);
});

test('같은 신호가 여러 번 와도 한 번만, 줄이 늘면 차이만 더 뺌, 줄이 줄면 되돌림', async () => {
  const { data, send } = makePos();
  await send({ posOrderId: 'P2', orderState: 'OPENED', lines: [L('100', 1)] });
  await send({ posOrderId: 'P2', orderState: 'OPENED', lines: [L('100', 1)] });
  assert.equal(data.st.items.p6.pepsi.qty, 9);
  await send({ posOrderId: 'P2', orderState: 'OPENED', lines: [L('100', 3)] });
  assert.equal(data.st.items.p6.pepsi.qty, 7);
  await send({ posOrderId: 'P2', orderState: 'OPENED', lines: [L('100', 1)] });
  assert.equal(data.st.items.p6.pepsi.qty, 9);
  assert.equal(data.st.logs.at(-1).reason, 'cancel');
});

test('포스 취소 → 전부 되돌림(사유 주문 취소), 취소 신호가 두 번 와도 한 번만, 결제 완료는 취소가 아님', async () => {
  const { data, send } = makePos();
  await send({ posOrderId: 'P3', orderState: 'OPENED', lines: [L('100', 2)] });
  await send({ posOrderId: 'P3', orderState: 'COMPLETED', unpaid: 0, lines: [L('100', 2)] }); // 결제 완료 — 그대로
  assert.equal(data.st.items.p6.pepsi.qty, 8);
  await send({ posOrderId: 'P4', orderState: 'OPENED', lines: [L('100', 3)] });
  assert.equal(data.st.items.p6.pepsi.qty, 5);
  await send({ posOrderId: 'P4', orderState: 'CANCELLED', unpaid: 0 });
  await send({ posOrderId: 'P4', orderState: 'CANCELLED', unpaid: 0 });
  assert.equal(data.st.items.p6.pepsi.qty, 8);
  assert.equal(data.st.logs.at(-1).reason, 'cancel');
  assert.match(data.st.logs.at(-1).note, /^주문 취소/);
  await send({ posOrderId: 'P5', orderState: 'OPENED', lines: [L('100', 1)] });
  await send({ posOrderId: 'P5', orderState: 'COMPLETED', unpaid: 1500 }); // 결제 없이 비움 = 복구
  assert.equal(data.st.items.p6.pepsi.qty, 8);
});

test('0 아래로 안 내려가고, 되돌릴 땐 실제로 뺀 만큼만', async () => {
  const { data, send } = makePos();
  data.st.items.p6.pepsi.qty = 1;
  await send({ posOrderId: 'P6', orderState: 'OPENED', lines: [L('100', 3)] });
  assert.equal(data.st.items.p6.pepsi.qty, 0);
  await send({ posOrderId: 'P6', orderState: 'CANCELLED' });
  assert.equal(data.st.items.p6.pepsi.qty, 1);
});

test('고정 옵션이 맞는 메뉴를 고르고, 선택지(when)는 포스 선택 이름으로 봄', async () => {
  const { data, send } = makePos();
  await send({ posOrderId: 'P7', orderState: 'OPENED', lines: [L('200', 1, [{ id: '99', title: 'ICE' }])] });
  assert.equal(data.st.items.p6.cup.qty, 99);
  assert.equal(data.st.items.p6.ice.qty, 4.8);
  await send({ posOrderId: 'P8', orderState: 'OPENED', lines: [L('200', 1, [{ id: '71', title: '큰 컵' }])] }); // 고정 옵션 7=71 → 컵 2개, 얼음 없음
  assert.equal(data.st.items.p6.cup.qty, 97);
  assert.equal(data.st.items.p6.ice.qty, 4.8);
  await send({ posOrderId: 'P9', orderState: 'OPENED', lines: [L('555', 4)] }); // 연결 안 된 포스 상품
  assert.equal(data.st.items.p6.cup.qty, 97);
});

test('포스 연결 목록은 30분 기억(메뉴를 매번 읽지 않음)', async () => {
  const { data, send } = makePos();
  await send({ posOrderId: 'A', orderState: 'OPENED', lines: [L('100', 1)] });
  await send({ posOrderId: 'B', orderState: 'OPENED', lines: [L('100', 1)] });
  assert.equal(data.stockMenuReads, 1);
});

test('317차 업무 완료 알림: 제목 필수, 사장님 폰으로 푸시만', async () => {
  const { data, call, sent } = make();
  const a = await call(PAD, '/api/stock/task-notify', { title: '마감 사진', text: '온도 4도', by: '김알바' });
  assert.equal(a.pushed, 1);
  assert.equal(sent.at(-1).title, '업무 완료: 마감 사진');
  assert.equal(sent.at(-1).body, '온도 4도 (김알바)');
  assert.equal(data.st.reports.length, 0);
  await assert.rejects(call(PAD, '/api/stock/task-notify', {}), /어느 업무/);
});

// 369차: 세트 줄·구성품 줄이 같은 재고를 둘 다 연결해 둬도 한 번만 빠짐
test('포스 줄 재고: 세트 줄과 구성품 줄이 겹치면 큰 쪽 한 번만, 한쪽에만 있는 재고·단품은 그대로', () => {
  const { posStockWanted } = require('../src/stock-live');
  const links = [
    { itemId: 'SET1', fixed: [], uses: [{ item: 'skin', qty: 1 }, { item: 'rice', qty: 1 }, { item: 'cheese', qty: 1, when: { name: '치즈 추가' } }] },
    { itemId: 'SKIN', fixed: [], uses: [{ item: 'skin', qty: 1 }] },
    { itemId: 'TTEOK', fixed: [], uses: [{ item: 'rice', qty: 1 }, { item: 'sauce', qty: 1 }] },
  ];
  const setLine = { itemId: 'SET1', quantity: 1, choices: [{ id: 'c1', title: '치즈 추가' }] };
  const parts = [{ itemId: 'SKIN', quantity: 1, choices: [], set: true }, { itemId: 'TTEOK', quantity: 1, choices: [], set: true }];
  // 세트 1개: 닭껍질·떡 겹침 → 1개씩, 소스(구성품에만)·치즈(세트에만)는 그대로
  assert.deepEqual(posStockWanted([setLine, ...parts], links, ['SET1']), { skin: 1, rice: 1, sauce: 1, cheese: 1 });
  // 세트 2개 + 닭껍질 단품 1개: 단품은 따로 더해짐
  const two = [{ ...setLine, quantity: 2 }, { ...parts[0], quantity: 2 }, { ...parts[1], quantity: 2 }, { itemId: 'SKIN', quantity: 1, choices: [] }];
  assert.deepEqual(posStockWanted(two, links, ['SET1']), { skin: 3, rice: 2, sauce: 2, cheese: 2 });
  // 구성품 줄이 아직 안 붙은 주문(세트 줄만): 세트 줄 연결로 뺌 → 나중에 붙어도 같은 값
  assert.deepEqual(posStockWanted([setLine], links, ['SET1']), { skin: 1, rice: 1, cheese: 1 });
  // 세트 목록을 못 받은(옛 호출) 경우는 예전처럼 다 더함
  assert.deepEqual(posStockWanted([setLine, ...parts], links), { skin: 2, rice: 2, sauce: 1, cheese: 1 });
});

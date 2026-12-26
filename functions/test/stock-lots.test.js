'use strict';
// 442차: 재고 로트(유통기한별 수량) — 빼는 순서·폐기·유통기한 붙이기 + 실제 서버용 저장 코드(가짜 Firestore)
const test = require('node:test');
const assert = require('node:assert');
const { nextLots, lotChange, planWaste, planLabel, validDay, sumLots, LOT_MAX } = require('../src/stock-lots');
const { createStockLiveRoutes, createFirestoreStockLive } = require('../src/stock-live');
const { createFakeFirestore } = require('./fake-firestore');
const { createHandler } = require('../src/app');
const { createMemoryStores } = require('../src/stores');
const { createMemoryAttempts } = require('../src/attempts');

const today = '2026-12-26';
const L = (exp, qty) => ({ exp, qty });

test('입고: 유통기한을 넣으면 그 날짜로, 같은 날짜는 합치고, 안 넣으면 모름(로트 안 생김)', () => {
  assert.deepEqual(nextLots(undefined, 5, 15, { today, exp: '2027-03-31' }), [L('2027-03-31', 10)]);
  assert.deepEqual(nextLots([L('2027-03-31', 10)], 15, 18, { today, exp: '2027-03-31' }), [L('2027-03-31', 13)]);
  assert.deepEqual(nextLots([L('2027-03-31', 10)], 15, 18, { today }), [L('2027-03-31', 10)]);
  assert.equal(lotChange({ qty: 5 }, 5, 3, { today }), null); // 로트 없는 품목은 쓸 것 없음
});

test('빼기: 모르는 것 → 빠른 날짜(FEFO) → 지난 것은 마지막', () => {
  const lots = [L('2026-12-20', 2), L('2026-12-31', 3), L('2027-06-30', 4)]; // 합 9, 전체 11 → 모름 2
  assert.deepEqual(nextLots(lots, 11, 9, { today }), lots);
  assert.deepEqual(nextLots(lots, 11, 8, { today }), [L('2026-12-20', 2), L('2026-12-31', 2), L('2027-06-30', 4)]);
  assert.deepEqual(nextLots(lots, 11, 4, { today }), [L('2026-12-20', 2), L('2027-06-30', 2)]);
  assert.deepEqual(nextLots(lots, 11, 1, { today }), [L('2026-12-20', 1)]);
  assert.deepEqual(nextLots(lots, 11, 0, { today }), []);
  assert.deepEqual(nextLots([L(today, 1), L('2027-01-01', 1)], 2, 1, { today }), [L('2027-01-01', 1)]); // 오늘까지인 것은 아직 씀
});

test('폐기로 뺄 땐 지난 것부터', () => {
  assert.deepEqual(nextLots([L('2026-12-20', 2), L('2026-12-31', 3)], 7, 5, { today, waste: true }), [L('2026-12-31', 3)]);
});

test('어긋난 로트(합 > 수량)·이상한 값은 맞추고, 너무 많으면 먼 날짜부터 모름으로', () => {
  assert.equal(sumLots(nextLots([L('2026-12-31', 9)], 4, 4, { today })), 4);
  assert.deepEqual(nextLots([L('엉터리', 3), L('2027-02-30', 1), { exp: '2027-01-01', qty: -1 }, null], 4, 3, { today }), []);
  const many = Array.from({ length: LOT_MAX }, (_, i) => L(`2027-01-${String(i + 1).padStart(2, '0')}`, 1));
  const r = nextLots(many, 30, 31, { today, exp: '2030-01-01' });
  assert.equal(r.length, LOT_MAX);
  assert.ok(!r.some((l) => l.exp === '2030-01-01'));
  assert.ok(validDay('2028-02-29') && !validDay('2027-02-29') && !validDay('2027-1-1'));
});

test('폐기 처리·유통기한 붙이기 계획', () => {
  const doc = { qty: 10, lots: [L('2026-12-20', 2), L('2027-01-10', 3)] };
  assert.deepEqual(planWaste(doc, '2026-12-20', 2), { before: 10, after: 8, lots: [L('2027-01-10', 3)] });
  assert.equal(planWaste(doc, '2026-12-20', 1).error, 'CHANGED');
  assert.equal(planWaste(doc, '2026-12-21', 2).error, 'NO_LOT');
  assert.deepEqual(planLabel(doc, '2027-05-05', 5).lots.at(-1), L('2027-05-05', 5));
  assert.deepEqual(planLabel(doc, '2027-05-05', 6), { error: 'TOO_MANY', unknown: 5 });
});

// ── 실제 서버용 저장 코드 ──
const httpError = (status, code, message) => Object.assign(new Error(message), { status, code });
const P = 'stores/p6/stock_items/';
function setup() {
  const db = createFakeFirestore();
  db.docs.set(`${P}cola`, { name: '콜라', unit: '캔', qty: 5, minQty: 4, alertOn: true });
  db.docs.set(`${P}cup`, { name: '컵', unit: '줄', qty: 9 });
  const pushed = [];
  const r = createStockLiveRoutes({ data: createFirestoreStockLive(db), httpError, now: () => Date.parse('2026-12-26T06:00:00Z'), notify: async (s, m) => { pushed.push(m); return 1; } });
  const ctx = { requireStoreUser: async () => ({ uid: 'admin-pad.p6', admin: true, store: 'p6' }), features: async () => ({ stock: true }), rate: () => {} };
  const post = (path, body) => r.route({ method: 'POST', body }, path, ctx);
  return { db, post, pushed, item: (id) => db.docs.get(P + id), hist: (id) => [...db.docs].filter(([k]) => k.startsWith(`${P}${id}/history/`)).map(([, v]) => v) };
}

test('입고(유통기한) → 주문처럼 빼기 → 폐기까지 문서·기록', async () => {
  const t = setup();
  await t.post('/api/stock/qty', { changes: [{ itemId: 'cola', mode: 'add', value: 10, expires: '2026-12-25' }], source: 'pad', reason: 'in' });
  assert.equal(t.item('cola').qty, 15);
  assert.deepEqual(t.item('cola').lots, [L('2026-12-25', 10)]);
  assert.match(t.hist('cola')[0].note, /유통기한 2026-12-25/);
  await assert.rejects(t.post('/api/stock/lot', { itemId: 'cola', action: 'waste', expires: '2026-12-25', qty: 9 }), (e) => e.status === 409 && e.code === 'CHANGED');
  await t.post('/api/stock/lot', { itemId: 'cola', action: 'waste', expires: '2026-12-25', qty: 10 });
  assert.equal(t.item('cola').qty, 5);
  assert.ok(!('lots' in t.item('cola'))); // 다 빠지면 칸 자체를 지움
  assert.equal(t.hist('cola').at(-1).reason, 'waste');
  await assert.rejects(t.post('/api/stock/lot', { itemId: 'cola', action: 'waste', expires: '2026-12-25', qty: 10 }), (e) => e.code === 'NO_LOT'); // 두 번 눌러도 한 번만
  assert.equal(t.item('cola').qty, 5);
});

test('유통기한 붙이기는 수량·기록을 안 바꾸고, 폐기로 적정 아래가 되면 부족 알림', async () => {
  const t = setup();
  await t.post('/api/stock/lot', { itemId: 'cola', action: 'label', expires: '2026-12-24', qty: 2 });
  assert.equal(t.item('cola').qty, 5);
  assert.equal(t.hist('cola').length, 0);
  await assert.rejects(t.post('/api/stock/lot', { itemId: 'cola', action: 'label', expires: '2027-01-01', qty: 4 }), (e) => e.code === 'TOO_MANY');
  await t.post('/api/stock/lot', { itemId: 'cola', action: 'waste', expires: '2026-12-24', qty: 2 });
  assert.equal(t.item('cola').qty, 3);
  assert.equal(t.pushed.length, 1);
});

test('잘못된 날짜·동작은 거절, 빼기에 딸려 온 유통기한은 무시, 로트 없는 품목엔 lots 칸이 안 생김', async () => {
  const t = setup();
  await assert.rejects(t.post('/api/stock/qty', { changes: [{ itemId: 'cola', mode: 'add', value: 1, expires: '2027-02-30' }] }), (e) => e.code === 'BAD_EXPIRES');
  await assert.rejects(t.post('/api/stock/lot', { itemId: 'cola', action: 'x', expires: '2027-01-01', qty: 1 }), (e) => e.code === 'BAD_ACTION');
  await t.post('/api/stock/qty', { changes: [{ itemId: 'cup', mode: 'add', value: -2, expires: '2027-01-01' }] });
  assert.equal(t.item('cup').qty, 7);
  assert.ok(!('lots' in t.item('cup')));
});

test('포스 주문: FEFO로 빠지고, 취소하면 수량·유통기한 모두 원래대로, 같은 신호는 한 번만', async () => {
  const db = createFakeFirestore();
  db.docs.set(`${P}cola`, { name: '콜라', qty: 6, lots: [L('2026-12-31', 2), L('2027-06-30', 4)] });
  const data = createFirestoreStockLive(db);
  const meta = { source: 'pos', by: '포스 주문', at: Date.parse('2026-12-26T06:00:00Z'), orderId: 'A', deductNote: 'd', restoreNote: 'r', deductReason: 'order', restoreReason: 'cancel' };
  await data.applyPosLedger('p6', 'A', { cola: 3 }, meta);
  await data.applyPosLedger('p6', 'A', { cola: 3 }, meta);
  assert.equal(db.docs.get(`${P}cola`).qty, 3);
  assert.deepEqual(db.docs.get(`${P}cola`).lots, [L('2027-06-30', 3)]);
  await data.applyPosLedger('p6', 'A', {}, meta);
  assert.equal(db.docs.get(`${P}cola`).qty, 6);
  assert.deepEqual(db.docs.get(`${P}cola`).lots, [L('2026-12-31', 2), L('2027-06-30', 4)]);
  await data.applyPosLedger('p6', 'A', {}, meta);
  assert.equal(db.docs.get(`${P}cola`).qty, 6);
});

test('443차 포스 주문 개수를 줄이면 나중에 뺀 유통기한부터 돌아오고, 그사이 다른 주문·입고가 있어도 뺀 만큼만', async () => {
  const db = createFakeFirestore();
  db.docs.set(`${P}cola`, { name: '콜라', qty: 7, lots: [L('2026-12-31', 2), L('2027-06-30', 4)] }); // 모름 1
  const data = createFirestoreStockLive(db);
  const m = (orderId) => ({ source: 'pos', by: '포스 주문', at: Date.parse('2026-12-26T06:00:00Z'), orderId, deductNote: 'd', restoreNote: 'r', deductReason: 'order', restoreReason: 'cancel' });
  const lots = () => db.docs.get(`${P}cola`).lots;
  await data.applyPosLedger('p6', 'A', { cola: 5 }, m('A')); // 모름 1 · 12/31 2 · 6/30 2
  assert.deepEqual(lots(), [L('2027-06-30', 2)]);
  await data.applyPosLedger('p6', 'A', { cola: 2 }, m('A')); // 3개 줄임 → 6/30 2 · 12/31 1
  assert.deepEqual(lots(), [L('2026-12-31', 1), L('2027-06-30', 4)]);
  await data.applyPosLedger('p6', 'B', { cola: 1 }, m('B')); // 다른 주문이 12/31 1을 씀
  await data.applyPosLedger('p6', 'A', {}, m('A')); // A 취소 → 12/31 1 + 모름 1
  assert.deepEqual(lots(), [L('2026-12-31', 1), L('2027-06-30', 4)]);
  assert.equal(db.docs.get(`${P}cola`).qty, 6);
  await data.applyPosLedger('p6', 'B', {}, m('B'));
  assert.equal(db.docs.get(`${P}cola`).qty, 7);
});

test('재고 조사처럼 품목이 200개 넘어도 모두 바뀌고 기록은 하나', async () => {
  const db = createFakeFirestore();
  for (let i = 0; i < 250; i++) db.docs.set(`${P}i${i}`, { name: `품목${i}`, qty: 1 });
  const r = await createFirestoreStockLive(db).applyQty('p6', Array.from({ length: 250 }, (_, i) => ({ itemId: `i${i}`, mode: 'set', value: 2 })), { source: 'count', reason: 'count', by: '나', at: Date.now() });
  assert.equal(r.length, 250);
  assert.ok([...Array(250).keys()].every((i) => db.docs.get(`${P}i${i}`).qty === 2));
  const logs = [...db.docs].filter(([k]) => k.includes('/stockLogs/'));
  assert.equal(logs.length, 1);
  assert.equal(logs[0][1].changes.length, 250);
});

test('패드 주문 차감 → [되돌리기]: 로트 있는 품목도 수량이 그대로 돌아오고 한 번만', async () => {
  const db = createFakeFirestore();
  db.docs.set(`${P}cola`, { name: '콜라', qty: 5, lots: [L('2026-12-31', 2), L('2027-06-30', 2)] }); // 모름 1
  const data = createFirestoreStockLive(db);
  const at = Date.parse('2026-12-26T06:00:00Z');
  await data.applyOrderQty('p6', [{ itemId: 'cola', value: -4 }], { source: 'order', reason: 'order', by: '패드 주문', note: 'n', orderId: 'o', room: '3', at });
  assert.equal(db.docs.get(`${P}cola`).qty, 1);
  assert.deepEqual(db.docs.get(`${P}cola`).lots, [L('2027-06-30', 1)]);
  const logId = [...db.docs.keys()].find((k) => k.includes('/stockLogs/')).split('/').pop();
  await data.undoOrderLog('p6', logId, { by: '사장님', at, reason: 'undo' });
  assert.equal(db.docs.get(`${P}cola`).qty, 5);
  assert.deepEqual(db.docs.get(`${P}cola`).lots, [L('2026-12-31', 2), L('2027-06-30', 2)]); // 유통기한도 원래대로
  assert.equal((await data.undoOrderLog('p6', logId, { by: '사장님', at, reason: 'undo' })).error, 'ALREADY');
  assert.equal(db.docs.get(`${P}cola`).qty, 5);
});

// 새 주소를 stock-live.js에만 만들고 app.js(서버 입구)에 안 적으면 배포 뒤에야 '없는 주소'로 실패함 → 여기서 잡음
test('재고 서버의 모든 주소가 app.js 입구를 지나감', async () => {
  const src = require('node:fs').readFileSync(require.resolve('../src/stock-live'), 'utf8');
  const paths = [...new Set([...src.matchAll(/path === '(\/api\/stock\/[\w-]+)'/g)].map((m) => m[1]))];
  assert.ok(paths.includes('/api/stock/lot') && paths.length >= 5);
  const seen = [];
  const h = createHandler({
    bgg: {}, stores: createMemoryStores({ p6: { name: 'p6', account: {} } }), getLegacySecrets: async () => ({}),
    verifyIdToken: async () => ({ uid: 'admin-web.p6', admin: true, store: 'p6' }), createToken: async () => 'x', attempts: createMemoryAttempts(),
    stockLive: { route: async (req, path) => { seen.push(path); return { ok: true }; } },
  });
  for (const path of paths) {
    const r = await h({ method: 'POST', path, query: {}, body: {}, headers: { authorization: 'Bearer t' } });
    assert.equal(r.status, 200, path);
  }
  assert.deepEqual(seen, paths);
});

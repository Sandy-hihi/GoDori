'use strict';
// 442차: 재고 로트(유통기한별 수량) — 빼는 순서·폐기·유통기한 붙이기 + 실제 서버용 저장 코드(가짜 Firestore)
const test = require('node:test');
const assert = require('node:assert');
const lotsLib = require('../src/stock-lots');

const { validDay, sumLots, lotChange, LOT_MAX } = lotsLib;
const { createStockLiveRoutes, createFirestoreStockLive } = require('../src/stock-live');
const { createFakeFirestore } = require('./fake-firestore');
const { createHandler } = require('../src/app');
const { createMemoryStores } = require('../src/stores');
const { createMemoryAttempts } = require('../src/attempts');

const today = '2026-12-26';
const L = (exp, qty) => ({ exp, qty });
// 445차: 로트에 id·들어온 날이 붙음 → 유통기한·수량만 견줄 때 씀 (L처럼 id 없는 것은 442차 때 저장된 모양)
const pick = (lots) => lots && lots.map((l) => ({ exp: l.exp, qty: l.qty }));
const nextLots = (raw, b, a, { exp, ...o }) => pick(lotsLib.nextLots(raw, b, a, { ...o, add: exp ? { id: `x${exp}`, exp, on: '' } : null }));
const planWaste = (doc, exp, qty) => { const r = lotsLib.planWaste(doc, { exp }, qty); return r.error ? r : { before: r.before, after: r.after, lots: pick(r.lots) }; };
const planLabel = (doc, exp, qty) => { const r = lotsLib.planLabel(doc, { id: 'n', exp, on: today }, qty); return r.error ? r : { lots: pick(r.lots) }; };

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
  const many = Array.from({ length: LOT_MAX }, (_, i) => L(new Date(Date.UTC(2027, 0, 1 + i)).toISOString().slice(0, 10), 1));
  const r = nextLots(many, LOT_MAX, LOT_MAX + 1, { today, exp: '2030-01-01' });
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
  assert.deepEqual(pick(t.item('cola').lots), [L('2026-12-25', 10)]);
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
  assert.deepEqual(pick(db.docs.get(`${P}cola`).lots), [L('2027-06-30', 3)]);
  await data.applyPosLedger('p6', 'A', {}, meta);
  assert.equal(db.docs.get(`${P}cola`).qty, 6);
  assert.deepEqual(pick(db.docs.get(`${P}cola`).lots), [L('2026-12-31', 2), L('2027-06-30', 4)]);
  await data.applyPosLedger('p6', 'A', {}, meta);
  assert.equal(db.docs.get(`${P}cola`).qty, 6);
});

test('443차 포스 주문 개수를 줄이면 나중에 뺀 유통기한부터 돌아오고, 그사이 다른 주문·입고가 있어도 뺀 만큼만', async () => {
  const db = createFakeFirestore();
  db.docs.set(`${P}cola`, { name: '콜라', qty: 7, lots: [L('2026-12-31', 2), L('2027-06-30', 4)] }); // 모름 1
  const data = createFirestoreStockLive(db);
  const m = (orderId) => ({ source: 'pos', by: '포스 주문', at: Date.parse('2026-12-26T06:00:00Z'), orderId, deductNote: 'd', restoreNote: 'r', deductReason: 'order', restoreReason: 'cancel' });
  const lots = () => pick(db.docs.get(`${P}cola`).lots);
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
  assert.deepEqual(pick(db.docs.get(`${P}cola`).lots), [L('2027-06-30', 1)]);
  const logId = [...db.docs.keys()].find((k) => k.includes('/stockLogs/')).split('/').pop();
  await data.undoOrderLog('p6', logId, { by: '사장님', at, reason: 'undo' });
  assert.equal(db.docs.get(`${P}cola`).qty, 5);
  assert.deepEqual(pick(db.docs.get(`${P}cola`).lots), [L('2026-12-31', 2), L('2027-06-30', 2)]); // 유통기한도 원래대로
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

// ── 445차: 건별 재고·소분·되돌리기 ──
const NOW = Date.parse('2026-12-30T06:00:00Z');
function shop(uid = 'admin-web.p6') {
  const db = createFakeFirestore();
  const pushed = [];
  const clock = { t: NOW };
  const data = createFirestoreStockLive(db);
  const r = createStockLiveRoutes({ data, httpError, now: () => clock.t, notify: async (s, m) => { pushed.push(m); return 1; } });
  const ctx = { requireStoreUser: async () => ({ uid, admin: true, store: 'p6' }), features: async () => ({ stock: true }), rate: () => {} };
  const post = (path, body) => r.route({ method: 'POST', body }, `/api/stock/${path}`, ctx);
  const sub = (id, c) => [...db.docs].filter(([k]) => k.startsWith(`${P}${id}/${c}/`)).map(([k, v]) => ({ key: k.split('/').pop(), ...v }));
  return { db, data, pushed, clock, post, item: (id) => db.docs.get(P + id), hist: (id) => sub(id, 'history'), recs: (id) => sub(id, 'lots'), add: (id, d) => db.docs.set(P + id, d),
    come: (id, value, expires, x = {}) => post('qty', { changes: [{ itemId: id, mode: 'add', value, lot: true, ...(expires ? { expires } : {}), ...x }], source: 'web', reason: 'in' }) };
}
const code = (c) => (e) => e.code === c;
const flat = (o) => JSON.stringify(Object.entries(o).filter(([k]) => !/At$|By$|AlertDay$/.test(k)).sort());

test('445차 입고: 유통기한이 같아도 한 건씩 따로, 먼저 들어온 것부터 씀, 안 적은 것도 한 건', async () => {
  const t = shop();
  t.add('cola', { name: '콜라', unit: '캔', qty: 0 });
  await t.come('cola', 2, '2027-01-31');
  t.clock.t += 86400000;
  await t.come('cola', 3, '2027-01-31');
  assert.deepEqual(t.item('cola').lots.map((l) => [l.exp, l.on, l.qty]), [['2027-01-31', '2026-12-30', 2], ['2027-01-31', '2026-12-31', 3]]);
  const first = t.item('cola').lots[0].id;
  await t.data.applyOrderQty('p6', [{ itemId: 'cola', value: -3 }], { source: 'order', reason: 'order', by: 'x', note: 'n', orderId: 'o', room: '1', at: t.clock.t });
  assert.deepEqual(t.item('cola').lots.map((l) => [l.on, l.qty]), [['2026-12-31', 2]]);
  await t.come('cola', 1, '');
  assert.equal(t.item('cola').lots[0].exp, '');
  assert.equal(t.recs('cola').length, 3); // 품절된 건도 기록은 남음
  // 로트 하나의 변동 내역
  const h = t.hist('cola').filter((x) => (x.lotIds || []).includes(first)).map((x) => { const m = x.lots.find((l) => l.id === first); return [x.reason, m.d, m.left]; });
  assert.deepEqual(h, [['in', 2, 2], ['order', -2, 0]]);
});

test('445차 요청서 예시: 100g 두 소분에서 150g 사용 → 0g·50g', async () => {
  const t = shop();
  t.add('a', { name: 'A', unit: 'g', qty: 0 });
  await t.come('a', 100, '2027-01-20');
  await t.come('a', 100, '2027-01-05');
  await t.post('qty', { changes: [{ itemId: 'a', mode: 'add', value: -150 }], source: 'web', reason: 'use' });
  assert.deepEqual(pick(t.item('a').lots), [L('2027-01-20', 50)]);
  assert.equal(t.item('a').qty, 50);
});

async function chicken() {
  const t = shop();
  t.add('ck', { name: '치킨', unit: '봉', qty: 0, minQty: 1, alertOn: true });
  await t.post('split', { itemId: 'ck', on: true });
  await t.come('ck', 2, '2027-01-31', { of: 'pack' });
  await t.come('ck', 1, '2027-01-10', { of: 'pack' });
  return t;
}

test('445차 소분: 유통기한 가장 빠른 봉지 1개가 줄고 소분만큼 늘어남, 두 번 보내도 한 번', async () => {
  const t = await chicken();
  assert.equal(t.item('ck').packQty, 3);
  assert.equal(t.item('ck').qty, 0);
  const body = { itemId: 'ck', count: 10, expires: '2027-01-08', key: 'k-12345678' };
  await t.post('portion', body);
  assert.equal((await t.post('portion', body)).already, true);
  assert.deepEqual([t.item('ck').packQty, t.item('ck').qty], [2, 10]);
  assert.deepEqual(pick(t.item('ck').packs), [L('2027-01-31', 2)]);
  assert.deepEqual(pick(t.item('ck').lots), [L('2027-01-08', 10)]);
  const rec = t.recs('ck').find((r) => r.of === 'use');
  assert.equal(rec.src, t.recs('ck').find((r) => r.exp === '2027-01-10').key); // 어느 봉지에서 나왔는지
  await assert.rejects(t.post('portion', { itemId: 'ck', count: 5, expires: '2027-02-01' }), code('TOO_LATE'));
  await assert.rejects(t.post('portion', { itemId: 'ck', count: 5, expires: '2026-12-29' }), code('PAST'));
  await assert.rejects(t.post('portion', { itemId: 'ck', count: 0, expires: '2027-01-08' }), code('BAD_VALUE'));
  assert.deepEqual([t.item('ck').packQty, t.item('ck').qty], [2, 10]);
});

test('445차 소분: 소분 전이 없으면 물어보고(force), 지난 봉지뿐이면 막음, 소분 안 쓰는 상품은 거절', async () => {
  const t = await chicken();
  t.add('ck', { ...t.item('ck'), packQty: 0 });
  delete t.item('ck').packs;
  t.db.docs.set(`${P}ck`, Object.fromEntries(Object.entries(t.item('ck')).filter(([k]) => k !== 'packs')));
  await assert.rejects(t.post('portion', { itemId: 'ck', count: 5, expires: '2027-01-08' }), code('NO_PACK'));
  await t.post('portion', { itemId: 'ck', count: 5, expires: '2027-01-08', force: true });
  assert.deepEqual([t.item('ck').packQty, t.item('ck').qty], [0, 5]);
  await t.come('ck', 1, '2026-12-01', { of: 'pack' });
  await assert.rejects(t.post('portion', { itemId: 'ck', count: 5, expires: '2027-01-08' }), code('EXPIRED'));
  t.add('cola', { name: '콜라', qty: 3 });
  await assert.rejects(t.post('portion', { itemId: 'cola', count: 5, expires: '2027-01-08' }), code('NOT_SPLIT'));
  await assert.rejects(t.come('cola', 1, '', { of: 'pack' }), code('NOT_SPLIT'));
  assert.equal(t.item('cola').qty, 3);
});

test('445차 되돌리기: 소분·사용·입고·폐기가 처음과 똑같이, 한 번만, 쓴 뒤엔 막음', async () => {
  const t = await chicken();
  const s0 = flat(t.item('ck'));
  await t.post('portion', { itemId: 'ck', count: 10, expires: '2027-01-08', key: 'k-aaaaaaaa' });
  const s1 = flat(t.item('ck'));
  await t.post('undo', { itemId: 'ck', historyId: 'k-aaaaaaaa-p' });
  assert.equal(flat(t.item('ck')), s0);
  await assert.rejects(t.post('undo', { itemId: 'ck', historyId: 'k-aaaaaaaa-u' }), code('ALREADY')); // 짝도 같이 되돌려짐
  await t.post('portion', { itemId: 'ck', count: 10, expires: '2027-01-08', key: 'k-bbbbbbbb' });
  await t.post('qty', { changes: [{ itemId: 'ck', mode: 'add', value: -4 }], source: 'web', reason: 'use' });
  await assert.rejects(t.post('undo', { itemId: 'ck', historyId: 'k-bbbbbbbb-u' }), code('USED'));
  const use = t.hist('ck').find((h) => h.reason === 'use');
  await t.post('undo', { itemId: 'ck', historyId: use.key });
  assert.equal(t.item('ck').qty, Object.fromEntries(JSON.parse(s1)).qty);
  const lot = t.item('ck').packs[0];
  const before = flat(t.item('ck'));
  await t.post('lot', { itemId: 'ck', action: 'waste', of: 'pack', lotId: lot.id, qty: lot.qty });
  assert.equal(t.item('ck').packQty, 0);
  await t.post('undo', { itemId: 'ck', historyId: t.hist('ck').find((h) => h.reason === 'waste').key });
  assert.equal(flat(t.item('ck')), before);
  t.add('cola', { name: '콜라', qty: 3 });
  await t.come('cola', 5, '2027-03-31');
  await t.post('undo', { itemId: 'cola', historyId: t.hist('cola')[0].key });
  assert.equal(t.item('cola').qty, 3);
  assert.ok(!('lots' in t.item('cola')));
  await t.data.applyOrderQty('p6', [{ itemId: 'cola', value: -1 }], { source: 'order', reason: 'order', by: 'x', note: 'n', orderId: 'o', room: '1', at: NOW });
  await assert.rejects(t.post('undo', { itemId: 'cola', historyId: t.hist('cola').find((h) => h.reason === 'order').key }), code('NOT_REVERTABLE'));
});

test('445차 소분이 모자란 주문: 0까지만 빼고 소분 전은 그대로, 알림은 하루 한 번·소분하면 다시', async () => {
  const t = await chicken();
  await t.post('portion', { itemId: 'ck', count: 2, expires: '2027-01-08' });
  t.pushed.length = 0;
  const r = createStockLiveRoutes({ data: { ...t.data, getStockConfig: async () => ({ orderDeduct: true }) }, httpError, now: () => t.clock.t, features: async () => ({ stock: true }), notify: async (s, m) => { t.pushed.push(m); return 1; } });
  const menus = new Map([['m', { stockUse: [{ item: 'ck', qty: 1 }] }]]);
  const order = (q) => r.deductOrder('p6', `o${Math.random()}`, { room: 3, lines: [{ menuId: 'm', name: '치킨', quantity: q }] }, menus);
  await order(3);
  assert.deepEqual([t.item('ck').packQty, t.item('ck').qty], [2, 0]);
  assert.equal(t.pushed.length, 1);
  assert.match(t.pushed[0].title, /소분이 부족해요: 치킨/);
  await order(1); // 이미 0 — 같은 날엔 다시 안 보냄
  assert.equal(t.pushed.length, 1);
  await t.post('portion', { itemId: 'ck', count: 1, expires: '2027-01-08' });
  await order(2);
  assert.equal(t.pushed.filter((m) => /소분이 부족해요/.test(m.title)).length, 2);
});

test('445차 포스 주문도 소분이 모자라면 알림, 소분 안 쓰는 상품은 예전처럼 조용히', async () => {
  const t = await chicken();
  t.add('cola', { name: '콜라', qty: 1 });
  const m = { source: 'pos', by: '포스 주문', at: NOW, orderId: 'A', deductNote: 'd', restoreNote: 'r', deductReason: 'order', restoreReason: 'cancel' };
  const r = await t.data.applyPosLedger('p6', 'A', { ck: 2, cola: 3 }, m);
  assert.deepEqual(r.shorts.map((x) => [x.id, x.short]), [['ck', 2]]);
  assert.equal(t.item('ck').packQty, 3);
  assert.deepEqual((await t.data.applyPosLedger('p6', 'A', {}, m)).shorts, []);
});

test('445차 소분 사용 켜고 끄기: 수량·단위·기준·기록이 옮겨 가고, 양쪽 다 있으면 못 끔, 매장 패드는 못 바꿈', async () => {
  const t = shop();
  t.add('ck', { name: '치킨', unit: '봉', qty: 1, minQty: 2 });
  await t.come('ck', 2, '2027-01-31');
  await t.post('split', { itemId: 'ck', on: true });
  const d = t.item('ck');
  assert.deepEqual([d.split, d.packQty, d.qty, d.packUnit, d.packMin, 'minQty' in d, 'lots' in d], [true, 3, 0, '봉', 2, false, false]);
  assert.deepEqual(pick(d.packs), [L('2027-01-31', 2)]);
  assert.equal(t.recs('ck')[0].of, 'pack');
  await t.post('split', { itemId: 'ck', on: false });
  const e = t.item('ck');
  assert.deepEqual([e.split, e.packQty, e.qty, e.minQty, pick(e.lots)[0].qty, e.unit], [undefined, undefined, 3, 2, 2, '봉']);
  assert.equal(t.recs('ck')[0].of, 'use');
  await t.post('split', { itemId: 'ck', on: true });
  await t.post('portion', { itemId: 'ck', count: 5, expires: '2027-01-08' });
  await assert.rejects(t.post('split', { itemId: 'ck', on: false }), code('BOTH'));
  await assert.rejects(shop('admin-pad.p6').post('split', { itemId: 'ck', on: true }), code('FORBIDDEN'));
});

test('445차 알림 이름: 소분 기준 아래면 소분 필요, 소분 전 기준 아래면 발주 필요', async () => {
  const t = await chicken();
  t.add('ck', { ...t.item('ck'), packMin: 3, minQty: 20 });
  t.pushed.length = 0;
  await t.post('portion', { itemId: 'ck', count: 10, expires: '2027-01-08' });
  assert.deepEqual(t.pushed.map((m) => m.title), ['발주 필요: 치킨']); // 방금 소분했으니 소분 필요는 안 보냄
  await t.post('qty', { changes: [{ itemId: 'ck', mode: 'add', value: -1 }], source: 'web', reason: 'use' });
  assert.equal(t.pushed.at(-1).title, '소분 필요: 치킨');
});

test('445차 소분 사용을 켜기 전 기록·주문은 되돌려도 소분에 안 섞임 (봉지 4개가 소분 4개로 돌아오지 않게)', async () => {
  const t = shop();
  t.add('ck', { name: '치킨', unit: '봉', qty: 12 });
  const m = (o) => ({ source: 'pos', by: '포스 주문', at: t.clock.t, orderId: o, deductNote: 'd', restoreNote: 'r', deductReason: 'order', restoreReason: 'cancel' });
  t.add('cola', { name: '콜라', qty: 9 });
  await t.data.applyPosLedger('p6', 'A', { ck: 3, cola: 1 }, m('A'));
  await t.data.applyOrderQty('p6', [{ itemId: 'ck', value: -1 }], { source: 'order', reason: 'order', by: 'x', note: 'n', orderId: 'o', room: '1', at: t.clock.t });
  await t.post('qty', { changes: [{ itemId: 'ck', mode: 'add', value: -2 }], source: 'web', reason: 'use' });
  const use = t.hist('ck').find((h) => h.reason === 'use').key;
  const log = [...t.db.docs].find(([k, v]) => k.includes('/stockLogs/') && v.source === 'order')[0].split('/').pop();
  t.clock.t += 60000;
  await t.post('split', { itemId: 'ck', on: true, unit: '개' });
  assert.deepEqual([t.item('ck').packQty, t.item('ck').qty, t.item('ck').packUnit, t.item('ck').unit], [6, 0, '봉', '개']);
  assert.equal(t.hist('ck').filter((h) => h.reason === 'split').length, 2);
  t.clock.t += 60000;
  await assert.rejects(t.post('undo', { itemId: 'ck', historyId: use }), code('NOT_REVERTABLE'));
  await t.data.undoOrderLog('p6', log, { by: 's', at: t.clock.t, reason: 'undo' });
  await t.data.applyPosLedger('p6', 'A', { ck: 3, cola: 2 }, m('A')); // 콜라만 바뀜
  t.clock.t += 60000;
  await t.data.applyPosLedger('p6', 'A', {}, m('A')); // 취소
  assert.deepEqual([t.item('ck').packQty, t.item('ck').qty, t.item('cola').qty], [6, 0, 9]);
  await t.data.applyPosLedger('p6', 'B', { ck: 2 }, m('B')); // 켠 뒤 주문은 소분에서
  assert.equal(t.item('ck').packQty, 6);
});

test('445차 되돌리기: 예전(442차) 유통기한 입고 기록은 막고, 유통기한 없는 예전 입고는 됨', async () => {
  const t = shop();
  t.add('a', { name: 'a', qty: 15, lots: [L('2027-01-01', 5)] });
  const old = (id, x) => t.db.docs.set(`${P}a/history/${id}`, { at: null, delta: 5, before: 10, after: 15, reason: 'in', source: 'pad', by: 'x', ...x });
  old('h1', { note: '유통기한 2027-01-01' });
  old('h2', {});
  await assert.rejects(t.post('undo', { itemId: 'a', historyId: 'h1' }), code('NOT_REVERTABLE'));
  await t.post('undo', { itemId: 'a', historyId: 'h2' });
  assert.deepEqual([t.item('a').qty, pick(t.item('a').lots)[0].qty], [10, 5]);
});

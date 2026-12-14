'use strict';
// 392차: PC 포스 연동 서버 — 가짜 포스 기기로 연결 → 주문 가져가기 → 접수 → 결제 완료 알림까지
const test = require('node:test');
const assert = require('node:assert');
const { createPcposRoutes, snapshotMenu, roomFromTableTitle } = require('../src/pcpos-routes');
const { createMemoryPcposData } = require('../src/pcpos-data');
const { createMemoryTossData } = require('../src/toss-data');
const { createMemoryStores } = require('../src/stores');

const httpError = (status, code, message) => Object.assign(new Error(message), { status, code });
const T0 = Date.UTC(2026, 11, 14, 8, 0); // 한국 12-14 17:00
const PAD_ORDER = () => ({
  room: '#3', price: '7000', notes: '추가사항 없음', status: 'pending', time: '17:00',
  lines: [{ menuId: 'm1', name: '아메리카노', category: '커피', basePrice: 3000, quantity: 2, options: [{ group: '온도', name: 'ICE', price: 500 }] }],
});

function make({ tossCfg = null, menus = {}, orders = null } = {}) {
  let t = T0;
  const stores = createMemoryStores({
    cafe: { name: '카페', account: {}, features: { pcPos: true, tossPos: true } },
    plat: { name: '플랫폼6', account: {} },
    toss1: { name: '토스매장', account: {}, features: { tossPos: true } },
  });
  const data = createMemoryPcposData({
    menus: { cafe: menus },
    categories: { cafe: { list: ['커피'] } },
  });
  const tossData = createMemoryTossData({ orders: { cafe: orders || { o1: PAD_ORDER() }, plat: { p1: PAD_ORDER() } } });
  if (tossCfg) tossData.configs.set('toss1', tossCfg);
  const settled = [];
  const api = createPcposRoutes({ data, tossData, stores, httpError, now: () => t, onSettled: (s, r) => settled.push([s, r]) });
  const ctx = { rate() {} };
  const call = (path, body) => api.route({ method: 'POST', body }, `/api/pcpos/${path}`, ctx);
  const ops = (method, path, body = {}, query = {}) => api.opsRoute({ method, body, query }, `/api/ops/pcpos/${path}`);
  return { api, data, tossData, stores, call, ops, settled, tick: (ms) => { t += ms; }, now: () => t };
}

async function connect(m, storeId = 'cafe') {
  const d = await m.ops('POST', 'device', { storeId, name: '카운터 PC' });
  const h = await m.call('hello', { storeId, code: d.code, name: '카운터 PC', version: '0.1.0' });
  return { storeId, deviceId: h.deviceId, token: h.token, hello: h };
}
const ev = (seq, type, payload) => ({ seq, type, payload });
const keyOf = (id) => `godori-cafe-${id}`;

test('연결: 운영자가 만든 코드로 기기 열쇠를 받고, 틀린 코드·시간 지난 코드·꺼진 매장은 막힘', async () => {
  const m = make();
  await assert.rejects(m.ops('POST', 'device', { storeId: 'plat', name: 'x' }), (e) => e.code === 'PCPOS_OFF'); // 스위치 꺼진 매장은 기기도 못 만듦
  const d = await m.ops('POST', 'device', { storeId: 'cafe', name: 'PC1' });
  await assert.rejects(m.call('hello', { storeId: 'cafe', code: 'WRONG123' }), (e) => e.status === 403 && e.code === 'PCPOS_BAD_CODE');
  m.tick(31 * 60 * 1000);
  await assert.rejects(m.call('hello', { storeId: 'cafe', code: d.code }), (e) => e.code === 'PCPOS_BAD_CODE');
  const d2 = await m.ops('POST', 'device', { storeId: 'cafe', name: 'PC2' });
  const h = await m.call('hello', { storeId: 'cafe', code: d2.code.toLowerCase(), version: '0.1.0' });
  assert.equal(h.approved, true);
  assert.match(h.deviceId, /^[a-f0-9]{16}$/);
  assert.ok(h.token.length >= 40);
  await assert.rejects(m.call('hello', { storeId: 'cafe', code: d2.code }), (e) => e.code === 'PCPOS_BAD_CODE'); // 한 번만
  // 열쇠로 다시 hello
  const again = await m.call('hello', { storeId: 'cafe', deviceId: h.deviceId, token: h.token });
  assert.equal(again.approved, true);
  assert.equal(again.pollMs, 4000);
  // 틀린 열쇠는 승인 안 됨으로 알려 줌(에러 아님)
  const bad = await m.call('hello', { storeId: 'cafe', deviceId: h.deviceId, token: 'nope' });
  assert.equal(bad.approved, false);
  // 해시만 저장(열쇠 원문은 저장 안 함)
  const stored = JSON.stringify(m.data.configs.get('cafe'));
  assert.ok(!stored.includes(h.token));
  assert.ok(!stored.includes(d2.code));
});

test('운영자가 기기 승인을 끄면 poll이 막히고(최대 5분 뒤), 지우면 열쇠가 못 씀', async () => {
  const m = make();
  const c = await connect(m);
  await m.call('poll', c);
  await m.ops('POST', 'device-approve', { storeId: 'cafe', deviceId: c.deviceId, approved: false });
  await assert.rejects(m.call('poll', c), (e) => e.status === 403 && e.code === 'PCPOS_NOT_APPROVED');
  await m.ops('POST', 'device-approve', { storeId: 'cafe', deviceId: c.deviceId, approved: true });
  await m.call('poll', c);
  await m.ops('POST', 'device-remove', { storeId: 'cafe', deviceId: c.deviceId });
  await assert.rejects(m.call('poll', c), (e) => e.code === 'PCPOS_NOT_APPROVED');
  await assert.rejects(m.call('poll', { storeId: 'plat', deviceId: c.deviceId, token: c.token }), (e) => e.code === 'PCPOS_NOT_APPROVED'); // 다른 매장 열쇠 아님
  const s = await m.ops('GET', 'status', {}, { storeId: 'cafe' });
  assert.equal(s.pcPos, true);
  assert.ok(!JSON.stringify(s).includes('Hash'));
});

test('패드 주문: 서버에 대기(queued) → poll로 한 포스만 가져감 → ack 성공이면 sent·방 결제 대기에 넣음', async () => {
  const m = make();
  const c = await connect(m);
  const r = await m.api.sendOrder({ store: 'cafe', pad: true, room: 3 }, 'o1', () => assert.fail('토스로 가면 안 됨'));
  assert.equal(r.queued, true);
  assert.equal((await m.tossData.getOrder('cafe', 'o1')).tossPos.mode, 'pcpos');
  const p = await m.call('poll', c);
  assert.equal(p.orders.length, 1);
  const o = p.orders[0];
  assert.equal(o.orderKey, 'godori-cafe-o1');
  assert.equal(o.room, '#3');
  assert.equal(o.notes, ''); // 패드 기본 문구는 빈 메모로
  assert.deepEqual(o.lines[0], { menuId: 'm1', name: '아메리카노', category: '커피', basePrice: 3000, quantity: 2, options: [{ group: '온도', name: 'ICE', price: 500 }] });
  assert.equal((await m.tossData.getOrder('cafe', 'o1')).tossPos.state, 'claimed');
  assert.equal((await m.call('poll', c)).orders.length, 0); // 가져간 주문은 다시 안 줌
  await m.call('ack', { ...c, acks: [{ orderKey: o.orderKey, ok: true, posOrderId: 'ord-1', tableId: 't3', tableName: '3번방', round: 1, appended: false, posAmount: 7000, mismatches: [] }] });
  const t = (await m.tossData.getOrder('cafe', 'o1')).tossPos;
  assert.equal(t.state, 'sent');
  assert.equal(t.tableTitle, '3번방');
  assert.equal(t.posOrderId, 'ord-1');
  assert.deepEqual(m.tossData.rooms.get('cafe/3').open, ['o1']);
  // 같은 ack를 또 받아도 그대로
  await m.call('ack', { ...c, acks: [{ orderKey: o.orderKey, ok: true, posOrderId: 'other' }] });
  assert.equal((await m.tossData.getOrder('cafe', 'o1')).tossPos.posOrderId, 'ord-1');
});

test('ack 실패: 이유가 주문에 남고 failed, 포스가 답이 없으면 90초 뒤 다시 줌', async () => {
  const m = make();
  const c = await connect(m);
  await m.api.sendOrder({ store: 'cafe', pad: true, room: 3 }, 'o1', () => assert.fail('x'));
  const p = await m.call('poll', c);
  await m.call('ack', { ...c, acks: [{ orderKey: p.orders[0].orderKey, ok: false, code: 'SOLD_OUT', error: '품절: 아메리카노' }] });
  const t = (await m.tossData.getOrder('cafe', 'o1')).tossPos;
  assert.equal(t.state, 'failed');
  assert.equal(t.code, 'SOLD_OUT');
  assert.equal(t.mode, 'pcpos');
  // 다시 보내기(관리자 '다시') → 같은 orderKey로 다시 줌
  await m.api.sendOrder({ store: 'cafe', pad: true, room: 3 }, 'o1', () => assert.fail('x'));
  assert.equal((await m.call('poll', c)).orders.length, 1);
  // 답 없이 90초 지나면 다시 줌
  m.tick(95 * 1000);
  assert.equal((await m.call('poll', c)).orders.length, 1);
});

test('알림: 결제 완료로 닫히면 그 포스 주문에 든 패드 주문이 COMPLETED, 방 정산', async () => {
  const m = make({ orders: { o1: PAD_ORDER(), o2: { ...PAD_ORDER(), room: '#3' } } });
  const c = await connect(m);
  for (const id of ['o1', 'o2']) {
    await m.api.sendOrder({ store: 'cafe', pad: true, room: 3 }, id, () => assert.fail('x'));
    await m.call('poll', c);
    await m.call('ack', { ...c, acks: [{ orderKey: keyOf(id), ok: true, posOrderId: 'ord-1', tableName: '3번방' }] });
  }
  const pads = [{ orderKey: keyOf('o1'), state: 'active' }, { orderKey: keyOf('o2'), state: 'active' }];
  // 일부 결제
  let r = await m.call('event', { ...c, streamId: 'S1', events: [ev(1, 'payment.updated', { orderId: 'ord-1', paid: 4000, remaining: 3000, paymentState: 'partial', padOrders: pads })] });
  assert.equal(r.ackedSeq, 1);
  assert.deepEqual(m.tossData.rooms.get('cafe/3').posPayment, { paid: 4000, unpaid: 3000, posOrderId: 'ord-1', at: new Date(T0).toISOString() });
  // 닫힘(다 결제)
  r = await m.call('event', { ...c, streamId: 'S1', events: [ev(2, 'order.closed', { orderId: 'ord-1', total: 7000, paid: 7000, remaining: 0, padOrders: pads })] });
  assert.equal(r.ackedSeq, 2);
  for (const id of ['o1', 'o2']) assert.equal((await m.tossData.getOrder('cafe', id)).tossPos.posState, 'COMPLETED');
  assert.deepEqual(m.tossData.rooms.get('cafe/3').open, []);
  assert.equal(m.tossData.rooms.get('cafe/3').paidInCycle !== undefined, true);
  assert.deepEqual(m.settled, [['cafe', 3]]);
  assert.equal((await m.tossData.getOrder('cafe', 'o1')).status, 'completed'); // 서빙 안 한 주문도 완료로
});

test('알림: 남은 금액이 있는 채로 닫히면 취소 취급, 주문 취소·줄 지움은 취소, 지운 줄만 취소됨', async () => {
  const m = make({ orders: { o1: PAD_ORDER(), o2: PAD_ORDER(), o3: PAD_ORDER() } });
  const c = await connect(m);
  for (const id of ['o1', 'o2', 'o3']) {
    await m.api.sendOrder({ store: 'cafe', pad: true, room: 3 }, id, () => assert.fail('x'));
    await m.call('poll', c);
    await m.call('ack', { ...c, acks: [{ orderKey: keyOf(id), ok: true, posOrderId: `ord-${id}` }] });
  }
  // o1만 줄이 모두 지워짐 → 그 주문만 포스 취소
  await m.call('event', { ...c, streamId: 'S1', events: [ev(1, 'line.voided', { orderId: 'ord-o1', padOrders: [{ orderKey: keyOf('o1'), state: 'cancelled' }, { orderKey: keyOf('o2'), state: 'active' }] })] });
  assert.equal((await m.tossData.getOrder('cafe', 'o1')).tossPos.posState, 'CANCELLED');
  assert.equal((await m.tossData.getOrder('cafe', 'o2')).tossPos.posState, undefined);
  // o2 결제 없이 닫힘(남은 금액 있음) → 결제 완료가 아님
  await m.call('event', { ...c, streamId: 'S1', events: [ev(2, 'order.closed', { orderId: 'ord-o2', total: 7000, paid: 0, remaining: 7000, padOrders: [{ orderKey: keyOf('o2'), state: 'active' }] })] });
  assert.equal((await m.tossData.getOrder('cafe', 'o2')).tossPos.posState, 'CANCELLED');
  // o3 주문 취소
  await m.call('event', { ...c, streamId: 'S1', events: [ev(3, 'order.cancelled', { orderId: 'ord-o3', padOrders: [{ orderKey: keyOf('o3'), state: 'active' }] })] });
  assert.equal((await m.tossData.getOrder('cafe', 'o3')).tossPos.posState, 'CANCELLED');
  // 결제 취소 → 일부 결제 표시 지움
  await m.call('event', { ...c, streamId: 'S1', events: [ev(4, 'payment.cancelled', { orderId: 'ord-o3', paid: 0, remaining: 7000, padOrders: [{ orderKey: keyOf('o3'), state: 'active' }] })] });
  assert.equal(m.tossData.rooms.get('cafe/3').posPayment, null);
});

test('알림 중복 제거: 같은 번호는 한 번만, 번호 순서대로, 처리 실패하면 그 번호 앞까지만 받음, DB를 새로 만들면(streamId 바뀜) 처음부터', async () => {
  const m = make();
  const c = await connect(m);
  await m.api.sendOrder({ store: 'cafe', pad: true, room: 3 }, 'o1', () => assert.fail('x'));
  await m.call('poll', c);
  await m.call('ack', { ...c, acks: [{ orderKey: keyOf('o1'), ok: true, posOrderId: 'ord-1' }] });
  const pads = [{ orderKey: keyOf('o1'), state: 'active' }];
  const settle = ev(1, 'day.settled', { salesDay: '2026-12-14', net: 7000, gross: 7000, refunds: 0, discountTotal: 0, orderCount: 1, methods: { card: 7000 }, settleId: 'a' });
  let r = await m.call('event', { ...c, streamId: 'S1', events: [ev(3, 'order.closed', { orderId: 'ord-1', paid: 7000, remaining: 0, padOrders: pads }), settle, ev(2, 'unknown.thing', {})] });
  assert.equal(r.ackedSeq, 3); // 번호 순서대로(1,2,3) 처리하고 3까지 받음
  assert.equal(m.data.days.get('cafe/2026-12-14').net, 7000);
  const writes = m.data.counters.writes;
  // 같은 알림을 다시 보내면(응답을 못 받았을 때) 아무 일도 안 함
  r = await m.call('event', { ...c, streamId: 'S1', events: [ev(1, 'day.settled', { salesDay: '2026-12-14', net: 99999 }), ev(3, 'order.closed', { orderId: 'ord-1', padOrders: pads })] });
  assert.equal(r.ackedSeq, 3);
  assert.equal(m.data.days.get('cafe/2026-12-14').net, 7000);
  assert.equal(m.data.counters.writes, writes);
  // 같은 날 다시 정산하면 마지막 값으로 덮어씀(합산 아님)
  await m.call('event', { ...c, streamId: 'S1', events: [ev(4, 'day.settled', { salesDay: '2026-12-14', net: 8000, gross: 8000, methods: { card: 5000, cash: 3000 }, settleId: 'b' })] });
  assert.equal(m.data.days.get('cafe/2026-12-14').net, 8000);
  assert.equal(m.data.days.get('cafe/2026-12-14').settleId, 'b');
  // 포스 DB를 새로 만들어 번호가 1부터 다시 시작해도(streamId 바뀜) 새 알림으로 처리
  r = await m.call('event', { ...c, streamId: 'S2', events: [ev(1, 'day.settled', { salesDay: '2026-12-15', net: 100, methods: {} })] });
  assert.equal(r.ackedSeq, 1);
  assert.equal(m.data.days.get('cafe/2026-12-15').net, 100);
  await assert.rejects(m.call('event', { ...c, events: [] }), (e) => e.code === 'NO_STREAM');
});

test('알림 처리가 실패하면 그 번호 앞까지만 받았다고 답함(포스가 이 번호부터 다시 보냄)', async () => {
  const m = make();
  const c = await connect(m);
  const real = m.data.saveDay;
  let fail = true;
  m.data.saveDay = async (...a) => { if (fail) throw new Error('일시 오류'); return real(...a); };
  const days = [ev(1, 'unknown.thing', {}), ev(2, 'day.settled', { salesDay: '2026-12-14', net: 1 }), ev(3, 'day.settled', { salesDay: '2026-12-15', net: 2 })];
  let r = await m.call('event', { ...c, streamId: 'S1', events: days });
  assert.equal(r.ackedSeq, 1);
  assert.equal(r.failed.seq, 2);
  fail = false;
  r = await m.call('event', { ...c, streamId: 'S1', events: days });
  assert.equal(r.ackedSeq, 3);
  assert.equal(m.data.days.size, 2);
});

test('옮기기·합석: 새 테이블 이름의 방으로 주문 방 번호가 따라감', async () => {
  const m = make();
  const c = await connect(m);
  await m.api.sendOrder({ store: 'cafe', pad: true, room: 3 }, 'o1', () => assert.fail('x'));
  await m.call('poll', c);
  await m.call('ack', { ...c, acks: [{ orderKey: keyOf('o1'), ok: true, posOrderId: 'ord-1', tableName: '3번방' }] });
  await m.call('event', { ...c, streamId: 'S1', events: [ev(1, 'order.moved', { orderId: 'ord-1', fromTableId: 't3', toTableId: 't5', tableName: '5번방', padOrders: [{ orderKey: keyOf('o1'), state: 'active' }] })] });
  const o = await m.tossData.getOrder('cafe', 'o1');
  assert.equal(o.room, '#5');
  assert.equal(o.tossPos.tableTitle, '5번방');
  assert.deepEqual(m.tossData.rooms.get('cafe/5').open, ['o1']);
});

test('메뉴 스냅샷: 처음엔 싣고, 같은 menuRev면 안 싣고, 바뀌면(우편함 번호) 새로 싣고, 연달아 고쳐도 1분에 한 번만 다시 만듦', async () => {
  const menus = {
    m1: { name: '아메리카노', category: '커피', price: 3000, posName: 'AMR', optionGroups: [{ groupName: '온도', isRequired: true, options: [{ name: 'HOT', price: 0 }, { name: 'ICE', price: 500, soldOut: true }] }] },
    m2: { name: '시간 요금', category: '커피', price: 1000, visibility: 'pos', isSoldOut: true },
    m3: { name: '', category: '커피', price: 1 },
  };
  const m = make({ menus });
  const c = await connect(m);
  const p = await m.call('poll', c);
  assert.equal(p.full, true);
  assert.equal(p.menuRev, 0);
  assert.deepEqual(p.menus.map((x) => x.menuId).sort(), ['m1', 'm2']); // 이름 없는 메뉴는 뺌
  const m1 = p.menus.find((x) => x.menuId === 'm1');
  assert.equal(m1.posName, 'AMR');
  assert.equal(m1.name, '아메리카노');
  assert.deepEqual(m1.optionGroups, [{ name: '온도', required: true, options: [{ name: 'HOT' }, { name: 'ICE', price: 500, soldOut: true }] }]);
  const m2 = p.menus.find((x) => x.menuId === 'm2');
  assert.equal(m2.visibility, 'pos');
  assert.equal(m2.soldOut, true);
  const reads = m.data.counters.reads;
  assert.equal((await m.call('poll', { ...c, menuRev: 0 })).menus, undefined); // 같은 판이면 안 실음
  m.tick(5000);
  assert.equal((await m.call('poll', { ...c, menuRev: 0 })).menus, undefined);
  assert.equal(m.data.counters.reads, reads, '바뀐 게 없으면 메뉴·우편함을 다시 안 읽음(우편함은 1분 뒤에)');
  // 메뉴가 바뀜(트리거가 우편함 번호를 올림)
  assert.equal(await m.api.onMenuWritten('cafe'), true);
  assert.equal(await m.api.onMenuWritten('plat'), false); // 꺼진 매장은 안 올림
  assert.equal(m.data.mails.get('plat'), undefined);
  m.tick(61 * 1000);
  const p2 = await m.call('poll', { ...c, menuRev: 0 });
  assert.equal(p2.menuRev, 1);
  assert.equal(p2.menus.length, 2);
  // 또 바뀌어도 1분 안엔 같은 판을 다시 만들지 않음
  await m.api.onMenuWritten('cafe');
  m.tick(61 * 1000);
  const readsBefore = m.data.counters.reads;
  const p3 = await m.call('poll', { ...c, menuRev: 1 });
  assert.equal(p3.menuRev, 2);
  assert.ok(m.data.counters.reads - readsBefore <= 5, '메뉴 3개 + 카테고리 1개 + 우편함 1개');
});

test('포스가 바꾼 값(menu.changed): 같은 고도리 메뉴 ID의 품절·판매중지·가격만 반영, 이름은 안 건드림, 같은 값이면 쓰기 0', async () => {
  const menus = { m1: { name: '아메리카노', category: '커피', price: 3000 } };
  const m = make({ menus });
  const c = await connect(m);
  const ch = (seq, p) => m.call('event', { ...c, streamId: 'S1', events: [ev(seq, 'menu.changed', { godoriMenuId: 'm1', godoriMenuIds: ['m1', 'nope', '../x'], ...p })] });
  await ch(1, { soldOut: true, active: true, price: 3000, name: '다른 이름' });
  assert.equal(m.data.menus.cafe.m1.posSoldOut, true);
  assert.equal(m.data.menus.cafe.m1.name, '아메리카노');
  const w = m.data.counters.writes;
  await ch(2, { soldOut: true, active: true, price: 3000 });
  assert.equal(m.data.counters.writes, w - 0 + 1, '이벤트 번호 기록 1번만(메뉴 쓰기 0)');
  await ch(3, { soldOut: false, active: false, price: 3500 }); // 판매 중지 = 품절 취급
  assert.equal(m.data.menus.cafe.m1.posSoldOut, true);
  assert.equal(m.data.menus.cafe.m1.price, 3500);
  await ch(4, { soldOut: false, active: true, price: 3500 });
  assert.equal(m.data.menus.cafe.m1.posSoldOut, undefined);
});

test('스위치가 꺼진 매장: 주문은 예전(토스) 경로 그대로, PC 포스 저장소는 읽지도 쓰지도 않음', async () => {
  const m = make();
  let called = 0;
  const r = await m.api.sendOrder({ store: 'plat', pad: true, room: 3 }, 'p1', async () => { called++; return { ok: true, fromToss: true }; });
  assert.equal(called, 1);
  assert.equal(r.fromToss, true);
  const r2 = await m.api.sendOrder({ store: 'toss1', pad: true, room: 3 }, 'x', async () => ({ ok: true, fromToss: true }));
  assert.equal(r2.fromToss, true);
  assert.deepEqual(m.data.counters, { reads: 0, writes: 0 });
  await assert.rejects(m.call('poll', { storeId: 'plat', deviceId: '0123456789abcdef', token: 'x' }), (e) => e.status === 403);
  await assert.rejects(m.call('hello', { storeId: 'plat', code: 'ABCDEFGH' }), (e) => e.status === 403);
  assert.equal((await m.tossData.getOrder('plat', 'p1')).tossPos, undefined); // 주문 문서도 그대로
});

test('한 매장에 포스 하나만: 토스가 연결된 매장은 pcPos를 못 켜고, pcPos가 켜진 매장은 토스를 못 붙임', async () => {
  const m = make({ tossCfg: { mode: 'live', merchantId: '123' } });
  await assert.rejects(m.api.beforeFeatureChange('toss1', { pcPos: true }), (e) => e.status === 409 && e.code === 'TOSS_LINKED');
  // 토스가 없는 매장은 켜지고, 앱 표시용 tossPos도 같이 켜짐
  assert.deepEqual(await m.api.beforeFeatureChange('plat', { pcPos: true }), { pcPos: true, tossPos: true });
  // 끄면 tossPos도 같이 끔 (켜져 있던 매장만)
  assert.deepEqual(await m.api.beforeFeatureChange('cafe', { pcPos: false }), { pcPos: false, tossPos: false });
  assert.deepEqual(await m.api.beforeFeatureChange('plat', { pcPos: false }), { pcPos: false }); // 원래 꺼진 매장은 tossPos 안 건드림
  assert.deepEqual(await m.api.beforeFeatureChange('plat', { tossPos: true }), { tossPos: true }); // 다른 스위치는 그대로
  assert.ok(await m.api.blockToss('cafe'));
  assert.equal(await m.api.blockToss('toss1'), null);
});

test('우편함: 새 주문이 없으면 주문 목록을 안 읽고(1분마다 우편함 1번), 새 주문이 오면 바로 읽음 — 영업 밖엔 5분', async () => {
  const m = make();
  const c = await connect(m);
  await m.call('poll', c); // 처음엔 읽음
  const base = m.data.counters.reads;
  for (let i = 0; i < 10; i++) {
    m.tick(4000);
    await m.call('poll', c);
  }
  assert.ok(m.data.counters.reads - base <= 1, '40초 동안 읽기 0~1');
  await m.api.sendOrder({ store: 'cafe', pad: true, room: 3 }, 'o1', () => assert.fail('x'));
  m.tick(4000);
  assert.equal((await m.call('poll', c)).orders.length, 1, '같은 서버로 들어온 주문은 다음 poll에 바로');
  // 다른 서버 인스턴스로 들어온 주문(표시 없이 우편함 번호만 바뀜)은 1분 안에
  await m.tossData.setOrderToss('cafe', 'o1', { state: 'sent' });
  await m.tossData.ordersMap.set('cafe/o9', { ...PAD_ORDER(), tossPos: { state: 'queued', mode: 'pcpos', queuedAt: 'x' } });
  await m.data.bumpQv('cafe');
  m.tick(61 * 1000);
  assert.equal((await m.call('poll', c)).orders.length, 1);
});

test('도우미: 포스 테이블 이름 → 방 번호, 메뉴·주문 줄 모양', () => {
  assert.equal(roomFromTableTitle('3번방'), 3);
  assert.equal(roomFromTableTitle('방 12'), 12);
  assert.equal(roomFromTableTitle('Room5'), 5);
  assert.equal(roomFromTableTitle('카운터'), null);
  assert.equal(snapshotMenu('a', { name: ' 라떼 ', price: '4500', category: '커피' }).price, 4500);
  assert.equal(snapshotMenu('a', { name: '라떼', price: 0 }).price, 0);
  assert.equal(snapshotMenu('a', { name: '라떼', posName: '  ' }).posName, undefined);
});

test('잘못된 알림 한 건(4xx)은 건너뛰어 뒤 알림이 막히지 않음', async () => {
  const m = make();
  const c = await connect(m);
  const r = await m.call('event', { ...c, streamId: 'S1', events: [ev(1, 'pad.ack', { orderKey: keyOf('o1'), ok: true }), ev(2, 'day.settled', { salesDay: '2026-12-14', net: 5, methods: {} })] });
  assert.equal(r.ackedSeq, 2);
  assert.equal(m.data.days.get('cafe/2026-12-14').net, 5);
});

test('틀린 열쇠는 60초 동안 설정 문서를 다시 읽지 않고, 승인하면 바로 풀림', async () => {
  const m = make();
  const c = await connect(m);
  const bad = { ...c, token: 'wrong' };
  await assert.rejects(m.call('poll', bad), (e) => e.status === 403);
  const r0 = m.data.counters.reads;
  for (let i = 0; i < 5; i++) await assert.rejects(m.call('poll', bad), (e) => e.status === 403);
  assert.equal(m.data.counters.reads, r0);
  m.tick(61 * 1000);
  await assert.rejects(m.call('poll', bad), (e) => e.status === 403);
  assert.ok(m.data.counters.reads > r0);
  // 승인 취소 → 막힘, 다시 승인 → 바로 통과(실패 기억이 지워짐)
  await m.ops('POST', 'device-approve', { storeId: 'cafe', deviceId: c.deviceId, approved: false });
  await assert.rejects(m.call('poll', c), (e) => e.status === 403);
  await m.ops('POST', 'device-approve', { storeId: 'cafe', deviceId: c.deviceId, approved: true });
  await m.call('poll', c);
});

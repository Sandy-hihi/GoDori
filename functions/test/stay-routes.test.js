'use strict';
// 377차: 방 입실·인원 추가·퇴실 + 시간 요금
const test = require('node:test');
const assert = require('node:assert');
const { createStayRoutes, createMemoryStayData } = require('../src/stay-routes');

const kst = (y, m, d, h = 0, mi = 0) => Date.UTC(y, m - 1, d, h, mi) - 9 * 3600 * 1000;

const PRICING = {
  unitMin: 10,
  plans: [
    {
      id: 'normal', name: '일반', kind: 'time', minMinutes: 60, hourPrice: 2400, unitPrice: 400, cap: { planId: 'allday', byPrice: true },
      pos: { hours: { 1: '101', 2: '102', 3: '103' }, optionId: '900', choices: { 0: '9000', 10: '9010', 20: '9020', 30: '9030', 40: '9040', 50: '9050' } },
    },
    { id: 'allday', name: 'ALL DAY PASS', kind: 'flat', price: 8000, pos: { itemId: '300' } },
  ],
  guests: [{ id: 'g', name: '일반', plan: 'normal' }],
  countPos: { first: '50' },
  sendOnCheckin: false, // 377차 시험은 입실 때 포스에 안 넣음 (380차 시험은 아래에서 켬)
};

const CATALOG = new Map([
  ['50', { id: '50', price: { priceValue: 0 } }],
  ['51', { id: '51', price: { priceValue: 0 } }],
  ['101', { id: '101', price: { priceValue: 2400 }, options: [{ id: '900', choices: [{ id: '9000', priceValue: 0 }, { id: '9030', priceValue: 1200 }] }] }],
  ['102', { id: '102', price: { priceValue: 4800 }, options: [{ id: '900', choices: [{ id: '9000', priceValue: 0 }] }] }],
  ['300', { id: '300', price: { priceValue: 8000 } }],
]);

function setup({ mode = 'plugin', pricing = PRICING } = {}) {
  let t = kst(2026, 12, 14, 14, 0);
  const data = createMemoryStayData({ pricing: { platform6: pricing } });
  const marked = [];
  const toss = {
    stayPos: async () => (mode === 'plugin' ? { mode, catalogById: CATALOG } : { mode: 'manual', reason: '토스 POS 연동을 안 쓰는 매장이에요' }),
    markQueued: (s) => marked.push(s),
  };
  let n = 0;
  const routes = createStayRoutes({
    data, toss, now: () => t, newId: () => `g${++n}`,
    httpError: (status, code, message) => Object.assign(new Error(message), { status, code }),
  });
  const ctx = (admin = true) => ({
    requireAdmin: async () => {
      if (!admin) throw Object.assign(new Error('관리자만'), { status: 403 });
      return { store: 'platform6', uid: 'admin-pad.platform6', admin: true };
    },
    rate: () => {},
  });
  const call = async (path, body, admin = true) => {
    try {
      return { status: 200, body: await routes.route({ method: 'POST', body }, path, ctx(admin)) };
    } catch (e) {
      return { status: e.status || 500, error: e.code, message: e.message };
    }
  };
  return { call, data, marked, tick: (min) => { t += min * 60000; }, now: () => t };
}

test('입실 → 인원 추가(자기 시각부터) → 계산 → 포스로 퇴실', async () => {
  const { call, data, marked, tick } = setup();
  assert.equal((await call('/api/stay/checkin', { room: 4, people: { g: 2 } }, false)).status, 403);
  assert.equal((await call('/api/stay/checkin', { room: 4, people: { g: 0 } })).status, 400);
  assert.equal((await call('/api/stay/checkin', { room: 0, people: { g: 1 } })).status, 400);
  const c1 = await call('/api/stay/checkin', { room: 4, people: { g: 2, nope: 3 } }); // 없는 손님 구분은 버림
  assert.equal(c1.status, 200);
  assert.equal(c1.body.added, false);
  assert.deepEqual(c1.body.stay.groups[0].people, { g: 2 });
  tick(50);
  const c2 = await call('/api/stay/checkin', { room: 4, people: { g: 1 } }); // 14:50 추가 인원
  assert.equal(c2.body.added, true);
  assert.equal(c2.body.stay.groups.length, 2);
  tick(45); // 15:35 퇴실
  const q = await call('/api/stay/quote', { room: 4 });
  assert.equal(q.status, 200);
  // 2명 × 1시간 40분(1:35 → 올림) = 2 × 4000, 1명 × 1시간(45분 → 최소) = 2400
  assert.deepEqual(q.body.quote.groups.map((g) => g.items.map((x) => [x.qty, x.billed, x.amount])), [[[2, 100, 8000]], [[1, 60, 2400]]]);
  assert.equal(q.body.quote.total, 10400);
  assert.equal(q.body.pos.mode, 'plugin');
  assert.equal(q.body.pos.canSend, false); // 40분 옵션(9040)이 포스 목록에 없음 → 포스 값 계산은 되지만…
  // 포스 목록에 없는 선택지 → 문제로 알려 주고 보내기 막음
  assert.match(q.body.pos.reason, /포스 옵션/);
  // 직접 입력으로 퇴실
  const out = await call('/api/stay/checkout', { room: 4, atMs: q.body.atMs, v: q.body.v, send: false });
  assert.equal(out.status, 200);
  assert.equal(out.body.sent, false);
  assert.equal(data.rooms.platform6[4].stay, null);
  assert.equal(data.rooms.platform6[4].stayLast.total, 10400);
  assert.equal(data.orders.length, 0);
  assert.equal(marked.length, 0);
});

test('포스로 보내기 — 주문 문서(kind stay, posLines, queued)를 만들고 플러그인 조회 표시', async () => {
  const { call, data, marked, tick } = setup();
  await call('/api/stay/checkin', { room: 3, people: { g: 3 } });
  tick(85); // 1시간 25분 → 1시간 30분
  const q = await call('/api/stay/quote', { room: 3 });
  // 1시간 30분 선택지(9030)는 목록에 있음
  assert.equal(q.body.pos.canSend, true, q.body.pos.reason);
  assert.equal(q.body.pos.posTotal, 3600 * 3);
  assert.equal(q.body.pos.posAmountOk, true);
  assert.deepEqual(q.body.pos.lines.map((l) => l.label), ['인원 × 3', '일반 1시간 30분 × 3']);
  // 그사이 인원이 바뀌면 그 계산으로는 퇴실 못 함
  await call('/api/stay/group', { room: 3, groupId: 'g1', people: { g: 4 } });
  assert.equal((await call('/api/stay/checkout', { room: 3, atMs: q.body.atMs, v: q.body.v, send: true })).error, 'CHANGED');
  const q2 = await call('/api/stay/quote', { room: 3 });
  const out = await call('/api/stay/checkout', { room: 3, atMs: q2.body.atMs, v: q2.body.v, send: true });
  assert.equal(out.status, 200);
  assert.equal(out.body.sent, true);
  assert.equal(data.orders.length, 1);
  const o = data.orders[0];
  assert.equal(o.kind, 'stay');
  assert.equal(o.room, '#3');
  assert.equal(o.price, String(3600 * 4));
  assert.equal(o.status, 'completed');
  assert.deepEqual(o.tossPos.state, 'queued');
  assert.deepEqual(o.posLines.map((l) => [l.itemId, l.qty, l.choiceId || null]), [['50', 4, null], ['101', 4, '9030']]);
  assert.deepEqual(marked, ['platform6']);
  assert.equal(data.rooms.platform6[3].stayLast.orderId, o.id);
  // 두 번 퇴실 못 함
  assert.equal((await call('/api/stay/checkout', { room: 3, atMs: q2.body.atMs, v: q2.body.v, send: true })).error, 'NO_STAY');
  // 오래된 계산(15분 넘음)
  await call('/api/stay/checkin', { room: 5, people: { g: 1 } });
  const q3 = await call('/api/stay/quote', { room: 5 });
  tick(16);
  assert.equal((await call('/api/stay/checkout', { room: 5, atMs: q3.body.atMs, v: q3.body.v, send: false })).error, 'STALE_QUOTE');
});

test('포스 연동 안 한 매장 — 금액만(보내기 막음), 무제한 자동 전환, 입실 취소, 고치기', async () => {
  const { call, data, tick } = setup({ mode: 'manual' });
  await call('/api/stay/checkin', { room: 1, people: { g: 1 }, minutesAgo: 30 }); // 30분 전에 왔다고
  assert.equal((await call('/api/stay/checkin', { room: 1, people: { g: 1 }, minutesAgo: 9999 })).status, 400);
  tick(200); // 3시간 50분 → 9,200 > 8,000 → ALL DAY PASS
  const q = await call('/api/stay/quote', { room: 1 });
  const x = q.body.quote.groups[0].items[0];
  assert.deepEqual([x.planId, x.amount, x.capped], ['allday', 8000, true]);
  assert.equal(q.body.pos.mode, 'manual');
  assert.equal(q.body.pos.canSend, false);
  assert.match(q.body.pos.reason, /연동/);
  assert.deepEqual(q.body.pos.lines.map((l) => l.label), ['인원 × 1', 'ALL DAY PASS × 1']); // 직원이 보고 넣을 줄
  assert.equal((await call('/api/stay/checkout', { room: 1, atMs: q.body.atMs, v: q.body.v, send: true })).error, 'CANNOT_SEND');
  // 인원을 0으로 고치면 그 묶음이 지워지고, 묶음이 없으면 입실 기록도 없음
  const g = data.rooms.platform6[1].stay.groups[0].id;
  await call('/api/stay/group', { room: 1, groupId: g, people: {} });
  assert.equal(data.rooms.platform6[1].stay, null);
  assert.equal((await call('/api/stay/quote', { room: 1 })).error, 'NO_STAY');
  await call('/api/stay/checkin', { room: 2, people: { g: 2 } });
  assert.equal((await call('/api/stay/cancel', { room: 2 })).body.had, true);
  assert.equal(data.rooms.platform6[2].stay, null);
});

test('이용 요금 설정이 없으면 입실 못 함 · 미리보기는 저장 전 설정으로', async () => {
  const { call } = setup({ pricing: null });
  assert.equal((await call('/api/stay/checkin', { room: 1, people: { g: 1 } })).error, 'NO_PRICING');
  const p = await call('/api/stay/preview', { pricing: PRICING, groups: [{ elapsedMin: 130, people: { g: 2 } }, { elapsedMin: 20, people: { g: 1 } }] });
  assert.equal(p.status, 200);
  // 2명 × 2시간 10분(5,200) + 1명 최소 1시간(2,400)
  assert.equal(p.body.quote.total, 5200 * 2 + 2400);
  assert.equal(p.body.text.length, 2);
  assert.equal((await call('/api/stay/preview', { pricing: {}, groups: [{ elapsedMin: 10, people: {} }] })).body.ok, false);
  assert.equal((await call('/api/stay/preview', { pricing: PRICING, groups: [] })).status, 400);
});

test('검사 1·6: 퇴실 뒤 새 손님은 v가 달라 옛 계산 창으로 퇴실 못 함 · 금액이 다르면 거절', async () => {
  const { call, tick } = setup();
  await call('/api/stay/checkin', { room: 2, people: { g: 1 } });
  tick(30);
  const oldQ = (await call('/api/stay/quote', { room: 2 })).body;
  // 다른 기기가 퇴실 → 새 손님 입실
  const q2 = (await call('/api/stay/quote', { room: 2 })).body;
  assert.equal((await call('/api/stay/checkout', { room: 2, atMs: q2.atMs, v: q2.v, send: false })).status, 200);
  tick(1);
  await call('/api/stay/checkin', { room: 2, people: { g: 3 } });
  const r = await call('/api/stay/checkout', { room: 2, atMs: oldQ.atMs, v: oldQ.v, send: false });
  assert.equal(r.status, 409);
  assert.equal(r.error, 'CHANGED');
  // 계산 창 금액과 다르면 거절
  tick(5);
  const q3 = (await call('/api/stay/quote', { room: 2 })).body;
  const bad = await call('/api/stay/checkout', { room: 2, atMs: q3.atMs, v: q3.v, total: q3.quote.total + 400, send: false });
  assert.equal(bad.status, 409);
  const ok = await call('/api/stay/checkout', { room: 2, atMs: q3.atMs, v: q3.v, total: q3.quote.total, send: false });
  assert.equal(ok.status, 200);
});

test('380차: 입실할 때 포스에 인원(0원)·정액 상품을 바로 — 늘면 더 넣고, 줄면 안내, 퇴실 땐 남은 시간 요금만', async () => {
  const pricing = {
    ...PRICING, sendOnCheckin: true,
    guests: [
      { id: 'g', name: '일반', plan: 'normal', pos: { first: '50', extra: '51' } },
      { id: 'a', name: '올데이', plan: 'allday' },
    ],
  };
  const { call, data, marked, tick } = setup({ pricing });
  const r = await call('/api/stay/checkin', { room: 7, people: { g: 2, a: 1 } });
  assert.equal(r.status, 200);
  assert.deepEqual(r.body.posSent, ['일반 × 2', 'ALL DAY PASS × 1']);
  assert.equal(data.orders.length, 1);
  const o1 = data.orders[0];
  assert.equal(o1.kind, 'stayIn');
  assert.deepEqual(o1.posLines.map((l) => [l.itemId, l.qty]), [['50', 2], ['300', 1]]);
  assert.equal(o1.price, '8000');
  assert.equal(marked.length, 1);
  const g1 = data.rooms.platform6[7].stay.groups[0];
  assert.deepEqual(g1.sent.people, { g: 2, a: 1 });
  assert.deepEqual(g1.sent.orders, [o1.id]);
  // 포스에 아직 안 들어갔으면 퇴실 때 포스로 못 보냄
  tick(70);
  let q = (await call('/api/stay/quote', { room: 7 })).body;
  assert.equal(q.pos.canSend, false);
  assert.match(q.pos.reason, /아직 포스에 안 들어갔어요/);
  o1.tossPos.state = 'sent';
  // 같은 묶음 인원 늘림(일반 2 → 3) → 늘어난 1명만 더 넣음 / 줄임은 안내
  const e1 = await call('/api/stay/group', { room: 7, groupId: g1.id, people: { g: 3, a: 1 } });
  assert.deepEqual(e1.body.posSent, ['일반 × 1']);
  assert.deepEqual(e1.body.posFix, []);
  data.orders[1].tossPos.state = 'sent';
  const e2 = await call('/api/stay/group', { room: 7, groupId: g1.id, people: { g: 3 } });
  assert.deepEqual(e2.body.posFix, ['ALL DAY PASS × 1']);
  assert.deepEqual(e2.body.posSent, []);
  await call('/api/stay/group', { room: 7, groupId: g1.id, people: { g: 3, a: 1 } }); // 다시 1명 → 다시 넣음
  data.orders[2].tossPos.state = 'sent';
  // 늦게 온 사람 → '추가'(51)
  tick(10);
  const late = await call('/api/stay/checkin', { room: 7, people: { g: 1 } });
  assert.deepEqual(late.body.posSent, ['일반 추가 × 1']);
  data.orders[3].tossPos.state = 'sent';
  // 퇴실: 인원·정액은 이미 넣어서 시간 요금만 (처음 묶음 90분, 늦게 온 사람 10분 → 기본 1시간)
  tick(10);
  q = (await call('/api/stay/quote', { room: 7 })).body;
  assert.equal(q.pos.canSend, true);
  assert.deepEqual(q.pos.lines.map((l) => l.label), ['일반 1시간 30분 × 3', '일반 1시간 × 1']);
  assert.equal(q.pos.alreadyAmount, 8000);
  assert.ok(q.pos.already.includes('ALL DAY PASS × 1'));
  const out = await call('/api/stay/checkout', { room: 7, atMs: q.atMs, v: q.v, total: q.quote.total, send: true });
  assert.equal(out.status, 200);
  const last = data.orders[data.orders.length - 1];
  assert.equal(last.kind, 'stay');
  assert.ok(last.posLines.every((l) => l.itemId !== '300' && l.itemId !== '50' && l.itemId !== '51'));
});

test('380차: 입실 취소 — 포스에 넣은 것은 지우라고 안내', async () => {
  const { call } = setup({ pricing: { ...PRICING, sendOnCheckin: true } });
  await call('/api/stay/checkin', { room: 8, people: { g: 2 } });
  const c = await call('/api/stay/cancel', { room: 8 });
  assert.deepEqual(c.body.posFix, ['인원 × 2']);
});

test('380차: 포스 연동 안 한 매장은 입실 때 아무것도 안 넣음', async () => {
  const { call, data } = setup({ mode: 'manual', pricing: { ...PRICING, sendOnCheckin: true } });
  const r = await call('/api/stay/checkin', { room: 9, people: { g: 2 } });
  assert.deepEqual(r.body.posSent, []);
  assert.equal(data.orders.length, 0);
});

test('380차 검사: 입실 뒤 요금제가 바뀌면 — 온 시각 고치기 막고, 설정이 바뀌었으면 퇴실 포스 보내기 막음 · 퇴실 주문 금액은 정액 뺌', async () => {
  // 손님 구분: 월요일 14시 전에 오면 정액(ALL DAY), 아니면 시간
  const pricing = {
    ...PRICING, sendOnCheckin: true,
    guests: [{ id: 'g', name: '일반', plan: 'normal', rules: [{ days: [], from: '00:00', to: '13:30', plan: 'allday' }] }],
  };
  const { call, data, tick } = setup({ pricing }); // 지금 = 월 14:00
  await call('/api/stay/checkin', { room: 3, people: { g: 1 }, minutesAgo: 60 }); // 13:00 → 정액
  data.orders[0].tossPos.state = 'sent';
  const gid = data.rooms.platform6[3].stay.groups[0].id;
  const r = await call('/api/stay/group', { room: 3, groupId: gid, people: { g: 1 }, minutesAgo: 0 }); // 14:00 → 시간제로 바뀜
  assert.equal(r.status, 409);
  assert.equal(r.error, 'PLAN_CHANGED');
  // 시간제 손님 한 명 더(14:00) → 퇴실 주문 금액은 시간 요금만
  await call('/api/stay/checkin', { room: 3, people: { g: 1 } });
  data.orders[1].tossPos.state = 'sent';
  tick(60);
  const q = (await call('/api/stay/quote', { room: 3 })).body;
  assert.equal(q.pos.alreadyAmount, 8000);
  const out = await call('/api/stay/checkout', { room: 3, atMs: q.atMs, v: q.v, total: q.quote.total, send: true });
  assert.equal(out.status, 200);
  assert.equal(data.orders[data.orders.length - 1].price, String(q.quote.total - 8000));
  // 설정이 바뀐 경우: 입실 때 정액이었는데 지금 규칙이 없어짐 → 보내기 막음
  const { call: call2, data: data2 } = setup({ pricing });
  await call2('/api/stay/checkin', { room: 4, people: { g: 1 }, minutesAgo: 60 });
  data2.orders[0].tossPos.state = 'sent';
  data2.pricing.platform6 = { ...pricing, guests: [{ id: 'g', name: '일반', plan: 'normal' }] };
  const q2 = (await call2('/api/stay/quote', { room: 4 })).body;
  assert.equal(q2.pos.canSend, false);
  assert.match(q2.pos.reason, /요금 설정이 바뀌어/);
});

test('390차: 손님 구분을 고를 수 있는 때 — 청소년은 평일만 (주말엔 거절)', async () => {
  const pricing = { ...PRICING, guests: [{ id: 'g', name: '일반', plan: 'normal' }, { id: 'y', name: '청소년', plan: 'normal', show: { days: [1, 2, 3, 4, 5] } }] };
  const { call, tick } = setup({ pricing }); // 월 14:00
  assert.equal((await call('/api/stay/checkin', { room: 1, people: { y: 2 } })).status, 200);
  tick(5 * 24 * 60); // 토 14:00
  const r = await call('/api/stay/checkin', { room: 2, people: { y: 1, g: 1 } });
  assert.equal(r.status, 400);
  assert.equal(r.error, 'GUEST_HIDDEN');
  assert.equal((await call('/api/stay/checkin', { room: 2, people: { g: 2 } })).status, 200);
});

test('428차: 포스 결제로 정리된 입실 기록 되살리기', async () => {
  const { call, data, now } = setup();
  const stay = { v: 7, startedAt: now() - 3600000, groups: [{ id: 'g1', at: now() - 3600000, people: { g: 2 } }] };
  data.rooms.platform6 = { 5: { stay: null, stayLast: { at: now() - 60000, closedBy: 'pos', stay } } };
  const r = await call('/api/stay/restore', { room: 5 });
  assert.equal(r.status, 200);
  assert.deepEqual(data.rooms.platform6[5].stay.groups, stay.groups);
  assert.ok(data.rooms.platform6[5].stay.v > 7);
  assert.equal((await call('/api/stay/restore', { room: 5 })).status, 409); // 이미 있음
  data.rooms.platform6[6] = { stayLast: { at: now() - 13 * 3600000, closedBy: 'pos', stay } };
  assert.equal((await call('/api/stay/restore', { room: 6 })).status, 409); // 12시간 지남
});

test('439차: 부분 퇴실 — 나가는 사람만 계산·포스로, 남은 사람은 그대로, 마지막 퇴실에 기록', async () => {
  const pricing = {
    ...PRICING, sendOnCheckin: true,
    guests: [
      { id: 'g', name: '일반', plan: 'normal', pos: { first: '50', extra: '51' } },
      { id: 'a', name: '올데이', plan: 'allday' },
    ],
  };
  const { call, data, tick } = setup({ pricing });
  await call('/api/stay/checkin', { room: 3, people: { g: 3, a: 1 } }); // 14:00
  data.orders[0].tossPos.state = 'sent';
  tick(30);
  await call('/api/stay/checkin', { room: 3, people: { g: 1 } }); // 14:30 늦게 온 1명
  data.orders[1].tossPos.state = 'sent';
  const st = data.rooms.platform6[3].stay;
  const [g1, g2] = st.groups;
  tick(60); // 15:30
  // 잘못된 요청
  assert.equal((await call('/api/stay/quote', { room: 3, leave: [] })).status, 400);
  assert.equal((await call('/api/stay/quote', { room: 3, leave: [{ groupId: g1.id, people: { g: 4 } }] })).error, 'CHANGED');
  assert.equal((await call('/api/stay/quote', { room: 3, leave: [{ groupId: 'zz', people: { g: 1 } }] })).error, 'CHANGED');
  assert.equal((await call('/api/stay/quote', { room: 3, leave: [{ groupId: g1.id, people: { g: 3, a: 1 } }, { groupId: g2.id, people: { g: 1 } }] })).error, 'ALL_LEAVE');
  // 처음 묶음에서 일반 1명 + 올데이 1명 먼저 퇴실 (90분)
  const leave = [{ groupId: g1.id, people: { g: 1, a: 1 } }];
  const q = (await call('/api/stay/quote', { room: 3, leave })).body;
  assert.equal(q.partial, true);
  assert.equal(q.quote.groups.length, 1); // 사람 없는 묶음은 안 보임
  assert.equal(q.quote.total, 3600 + 8000); // 1시간 30분 3,600 + 올데이 8,000
  assert.deepEqual(q.pos.lines.map((l) => l.label), ['일반 1시간 30분 × 1']); // 인원·정액은 입실 때 넣음
  assert.equal(q.pos.alreadyAmount, 8000);
  assert.deepEqual(q.pos.already, ['일반 × 1', 'ALL DAY PASS × 1']);
  assert.equal(q.pos.canSend, true);
  const out = await call('/api/stay/checkout', { room: 3, atMs: q.atMs, v: q.v, total: q.quote.total, send: true, leave });
  assert.equal(out.status, 200);
  assert.equal(out.body.partial, true);
  const o = data.orders[data.orders.length - 1];
  assert.equal(o.kind, 'stay');
  assert.equal(o.price, '3600');
  assert.equal(o.items[0], '먼저 퇴실 (2명)');
  // 남은 사람: 처음 묶음 일반 2, 늦게 온 1 — 포스에 넣은 인원도 줄어듦
  const s2 = data.rooms.platform6[3].stay;
  assert.ok(s2);
  assert.deepEqual(s2.groups[0].people, { g: 2 });
  assert.deepEqual(s2.groups[0].sent.people, { g: 2 });
  assert.equal(s2.left.length, 1);
  assert.equal(s2.left[0].orderId, o.id);
  // 옛 계산 창(v)으로 다시 부분 퇴실 못 함
  assert.equal((await call('/api/stay/checkout', { room: 3, atMs: q.atMs, v: q.v, total: q.quote.total, send: true, leave })).error, 'CHANGED');
  // 인원 추가해도 먼저 나간 기록 유지
  await call('/api/stay/checkin', { room: 3, people: { g: 1 } });
  data.orders[data.orders.length - 1].tossPos.state = 'sent';
  assert.equal(data.rooms.platform6[3].stay.left.length, 1);
  // 나머지 퇴실: 남은 사람만 계산, stayLast에 먼저 나간 기록
  tick(10);
  const q2 = (await call('/api/stay/quote', { room: 3 })).body;
  assert.equal(q2.quote.groups[0].items[0].qty, 2);
  assert.ok(q2.quote.groups.every((g) => g.items.length)); // 빈 묶음 제목 없음
  const end = await call('/api/stay/checkout', { room: 3, atMs: q2.atMs, v: q2.v, total: q2.quote.total, send: false }); // 시험용 포스 목록엔 40·10분 옵션이 없어 직접 입력으로
  assert.equal(end.status, 200);
  assert.equal(data.rooms.platform6[3].stay, null);
  assert.equal(data.rooms.platform6[3].stayLast.left.length, 1);
});

test('439차: 부분 퇴실 — 처음 묶음이 다 나가도 늦게 온 사람은 그대로 / 남은 사람을 고치기로 0명 만들면 입실 끝', async () => {
  const { call, data, tick } = setup({ mode: 'manual' });
  await call('/api/stay/checkin', { room: 5, people: { g: 1 } });
  tick(20);
  await call('/api/stay/checkin', { room: 5, people: { g: 2 } });
  const [g1, g2] = data.rooms.platform6[5].stay.groups;
  tick(60);
  const leave = [{ groupId: g1.id, people: { g: 1 } }];
  const q = (await call('/api/stay/quote', { room: 5, leave })).body;
  assert.equal(q.pos.canSend, false); // 연동 안 한 매장은 직접 입력
  assert.equal((await call('/api/stay/checkout', { room: 5, atMs: q.atMs, v: q.v, total: q.quote.total, send: true, leave })).error, 'CANNOT_SEND');
  const out = await call('/api/stay/checkout', { room: 5, atMs: q.atMs, v: q.v, total: q.quote.total, send: false, leave });
  assert.equal(out.status, 200);
  assert.equal(data.orders.length, 0);
  const s = data.rooms.platform6[5].stay;
  assert.equal(s.groups.length, 2); // 묶음 순서 유지(첫 묶음은 0명)
  assert.deepEqual(s.groups[0].people, {});
  // 늦게 온 묶음은 퇴실 때 '추가' 묶음 그대로
  const q2 = (await call('/api/stay/quote', { room: 5 })).body;
  assert.equal(q2.quote.total, 2 * 2400);
  assert.equal(q2.quote.groups.length, 1); // 다 나간 첫 묶음은 안 보임
  // 남은 2명을 고치기로 0명 → 입실 기록 끝
  const e = await call('/api/stay/group', { room: 5, groupId: g2.id, people: {} });
  assert.equal(e.status, 200);
  assert.equal(data.rooms.platform6[5].stay, null);
});

test('440차: 1인 0원 요금제(직원)는 포스에 시간 줄을 안 넣음 — 분 옵션이 없어도 퇴실 막지 않음', async () => {
  const pricing = {
    ...PRICING, sendOnCheckin: true,
    plans: [...PRICING.plans, { id: 'staff', name: '직원', kind: 'time', minMinutes: 60, hourPrice: 0, unitPrice: 0, pos: { hours: {} } }],
    guests: [{ id: 'g', name: '일반', plan: 'normal' }, { id: 's', name: '직원', plan: 'staff' }],
  };
  const { call, data, tick } = setup({ pricing });
  await call('/api/stay/checkin', { room: 8, people: { s: 1 } });
  data.orders[0].tossPos.state = 'sent';
  tick(80);
  const q = (await call('/api/stay/quote', { room: 8 })).body;
  assert.equal(q.quote.total, 0);
  assert.deepEqual(q.pos.lines, []);
  assert.equal(q.pos.reason, '');
  assert.equal(q.pos.nothing, true);
  // 일반 손님과 같이 있으면 일반 손님 줄만
  await call('/api/stay/checkin', { room: 8, people: { g: 1 } });
  data.orders[data.orders.length - 1].tossPos.state = 'sent';
  tick(60);
  const q2 = (await call('/api/stay/quote', { room: 8 })).body;
  assert.deepEqual(q2.pos.lines.map((l) => l.label), ['일반 1시간 × 1']);
  const out = await call('/api/stay/checkout', { room: 8, atMs: q2.atMs, v: q2.v, total: q2.quote.total, send: true });
  assert.equal(out.status, 200);
});

test('440차: 입실 때 포스에 안 넣는 매장 — 직원(0원)만 퇴실하면 넣을 것 없음, 직접 퇴실 됨', async () => {
  const pricing = {
    ...PRICING, countPos: {},
    plans: [...PRICING.plans, { id: 'staff', name: '직원', kind: 'time', minMinutes: 60, hourPrice: 0, unitPrice: 0, pos: { hours: {} } }],
    guests: [{ id: 'g', name: '일반', plan: 'normal' }, { id: 's', name: '직원', plan: 'staff' }],
  };
  const { call, data, tick } = setup({ pricing });
  await call('/api/stay/checkin', { room: 9, people: { s: 1, g: 1 } });
  const gid = data.rooms.platform6[9].stay.groups[0].id;
  tick(80);
  const leave = [{ groupId: gid, people: { s: 1 } }];
  const q = (await call('/api/stay/quote', { room: 9, leave })).body;
  assert.equal(q.pos.nothing, true);
  assert.deepEqual(q.pos.already, []);
  const out = await call('/api/stay/checkout', { room: 9, atMs: q.atMs, v: q.v, total: q.quote.total, send: false, leave });
  assert.equal(out.status, 200);
  assert.equal(data.rooms.platform6[9].stay.left[0].nothing, 'zero');
});

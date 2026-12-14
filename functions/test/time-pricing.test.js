'use strict';
// 377차: 시간 요금 계산 — 플랫폼6 포스 구성(1시간 2,400 · 10분 400 · ALL DAY PASS 8,000 · 청소년 평일 전용)을 본뜬 설정으로
const test = require('node:test');
const assert = require('node:assert');
const { cleanPricing, quoteStay, stayPosLines, billedMinutes, splitHours, kstParts } = require('../src/time-pricing');

const kst = (y, m, d, h = 0, mi = 0) => Date.UTC(y, m - 1, d, h, mi) - 9 * 3600 * 1000;
const MON = [2026, 12, 14]; // 월요일
const SAT = [2026, 12, 19]; // 토요일

const RAW = {
  unitMin: 10,
  graceMin: 0,
  plans: [
    {
      id: 'normal', name: '일반', kind: 'time', minMinutes: 60, hourPrice: 2400, unitPrice: 400,
      cap: { planId: 'allday', byPrice: true },
      pos: { hours: { 0: '100', 1: '101', 2: '102', 3: '103' }, optionId: '900', choices: { 0: '9000', 10: '9010', 20: '9020', 30: '9030', 40: '9040', 50: '9050' } },
    },
    {
      id: 'youth', name: '청소년 평일', kind: 'time', minMinutes: 60, hourPrice: 2000, unitPrice: 300,
      cap: { planId: 'allday', byPrice: true },
      pos: { hours: { 1: '201', 2: '202' }, optionId: '901', choices: { 0: '9100', 10: '9110', 20: '9120', 30: '9130', 40: '9140', 50: '9150' } },
    },
    { id: 'allday', name: 'ALL DAY PASS', kind: 'flat', price: 8000, pos: { itemId: '300' } },
    { id: 'staff', name: '직원', kind: 'flat', price: 0, pos: { itemId: '301' } },
    { id: 'bad', kind: 'time', pos: { hours: { '01': '1', x: '2' } } }, // 이름 없음 → '요금제', 잘못된 키는 버림
  ],
  guests: [
    { id: 'g', name: '일반', plan: 'normal' },
    { id: 'y', name: '청소년', plan: 'normal', rules: [{ days: [1, 2, 3, 4, 5], plan: 'youth' }] },
    { id: 's', name: '직원', plan: 'staff' },
    { id: 'x', name: '없는 요금제', plan: 'nope' }, // 버려짐
  ],
  countPos: { first: '50', extra: '51' },
};

test('설정 다듬기', () => {
  const p = cleanPricing(RAW);
  assert.equal(p.enabled, true);
  assert.deepEqual(p.guests.map((g) => g.id), ['g', 'y', 's']);
  assert.deepEqual(p.plans.find((x) => x.id === 'bad').pos.hours, {});
  assert.equal(p.plans.find((x) => x.id === 'bad').name, '요금제');
  assert.equal(cleanPricing({ unitMin: 7 }).unitMin, 10); // 60을 못 나누면 10
  assert.equal(cleanPricing({}).enabled, false);
  // 무제한 전환은 정액 요금제로만
  assert.equal(cleanPricing({ plans: [{ id: 'a', cap: { planId: 'b' } }, { id: 'b', kind: 'time' }], guests: [{ id: 'g', plan: 'a' }] }).plans[0].cap.planId, null);
});

test('청구 분 — 최소 1시간, 10분 단위 올림, 유예', () => {
  const p = cleanPricing(RAW);
  const plan = p.plans[0];
  assert.equal(billedMinutes(20, plan, p), 60); // 일찍 나가도 1시간
  assert.equal(billedMinutes(60, plan, p), 60);
  assert.equal(billedMinutes(61, plan, p), 70);
  assert.equal(billedMinutes(130, plan, p), 130);
  const g = cleanPricing({ ...RAW, graceMin: 5 });
  assert.equal(billedMinutes(65, g.plans[0], g), 60); // 5분까지는 내림
  assert.equal(billedMinutes(66, g.plans[0], g), 70);
});

test('늦게 온 인원은 자기 시각부터 · 청소년은 평일만 전용 요금 · 무제한 자동 전환', () => {
  const p = cleanPricing(RAW);
  const now = kst(...MON, 16, 25);
  const q = quoteStay(p, [
    { id: 'a', atMs: kst(...MON, 14, 0), people: { g: 2, y: 1 } }, // 2시간 25분 → 2시간 30분
    { id: 'b', atMs: kst(...MON, 15, 50), people: { g: 1 } }, // 35분 → 최소 1시간
  ], now);
  assert.equal(q.ok, true);
  const a = q.groups[0].items;
  assert.deepEqual(a.map((x) => [x.guestId, x.planId, x.billed, x.unitAmount, x.amount]), [
    ['g', 'normal', 150, 6000, 12000], // 2×2400 + 3×400
    ['y', 'youth', 150, 4900, 4900], // 2×2000 + 3×300
  ]);
  assert.deepEqual(q.groups[1].items.map((x) => [x.billed, x.amount]), [[60, 2400]]);
  assert.equal(q.total, 12000 + 4900 + 2400);
  // 토요일 청소년 = 일반 요금
  const sat = quoteStay(p, [{ id: 'a', atMs: kst(...SAT, 14, 0), people: { y: 1 } }], kst(...SAT, 15, 0));
  assert.equal(sat.groups[0].items[0].planId, 'normal');
  // 3시간 20분 = 8,000 → ALL DAY PASS
  const long = quoteStay(p, [{ id: 'a', atMs: kst(...MON, 12, 0), people: { g: 1 } }], kst(...MON, 15, 15));
  assert.deepEqual(long.groups[0].items.map((x) => [x.planId, x.amount, x.capped, x.capFrom]), [['allday', 8000, true, '일반']]);
  // 직원(정액 0원)
  assert.equal(quoteStay(p, [{ id: 'a', atMs: kst(...MON, 12, 0), people: { s: 1 } }], kst(...MON, 18, 0)).total, 0);
  // 설정 없음
  assert.equal(quoteStay(cleanPricing({}), [], 0).ok, false);
});

test('포스 줄 — 인원 상품, 같은 요금·시간 합치기, 분 옵션, 포스 값 비교', () => {
  const p = cleanPricing(RAW);
  const q = quoteStay(p, [
    { id: 'a', atMs: kst(...MON, 14, 0), people: { g: 2 } },
    { id: 'b', atMs: kst(...MON, 14, 0), people: { g: 1 } }, // 같은 시각 → 같은 줄로 합침
    { id: 'c', atMs: kst(...MON, 15, 0), people: { s: 1 } },
  ], kst(...MON, 15, 25));
  const catalog = new Map([
    ['50', { id: '50', price: { priceValue: 0 } }],
    ['51', { id: '51', price: { priceValue: 0 } }],
    ['101', { id: '101', price: { priceValue: 2400 }, options: [{ id: '900', choices: [{ id: '9030', priceValue: 1200 }] }] }],
    ['301', { id: '301', price: { priceValue: 0 } }],
  ]);
  const r = stayPosLines(p, q, catalog);
  assert.deepEqual(r.lines.map((l) => [l.itemId, l.qty, l.choiceId || null]), [
    ['50', 2, null], ['51', 2, null], // 첫 묶음 '인원', 그 뒤 '추가 인원'(380차부터 같은 상품은 한 줄)
    ['101', 3, '9030'], // 1시간 30분 × 3
    ['301', 1, null],
  ]);
  assert.equal(r.problems.length, 0);
  assert.equal(r.posTotal, 3600 * 3);
  assert.equal(r.posAmountOk, true);
  // 포스 값이 다르면 알려 줌
  catalog.set('101', { id: '101', price: { priceValue: 2500 }, options: [{ id: '900', choices: [{ id: '9030', priceValue: 1200 }] }] });
  assert.equal(stayPosLines(p, q, catalog).posAmountOk, false);
});

test('긴 시간은 시간 상품 여러 줄로, 연결이 모자라면 문제로', () => {
  assert.deepEqual(splitHours(3, { 1: 'a', 2: 'b', 3: 'c' }), [3]);
  assert.deepEqual(splitHours(5, { 1: 'a', 2: 'b', 3: 'c' }), [3, 2]);
  assert.deepEqual(splitHours(7, { 1: 'a', 3: 'c' }), [3, 3, 1]);
  assert.equal(splitHours(0, { 1: 'a' }), null);
  const p = cleanPricing({ ...RAW, plans: RAW.plans.map((x) => (x.id === 'normal' ? { ...x, cap: {} } : x)) }); // 무제한 끔
  const q = quoteStay(p, [{ id: 'a', atMs: kst(...MON, 10, 0), people: { g: 1 } }], kst(...MON, 14, 40));
  const r = stayPosLines(p, q);
  assert.deepEqual(r.lines.filter((l) => l.itemId !== '50').map((l) => [l.itemId, l.choiceId]), [['103', '9000'], ['101', '9040']]); // 3시간 00분 + 1시간 40분
  // 청소년 요금제엔 0시간 상품이 없음 — 최소 0분 설정이면 0시간을 못 넣음
  const p2 = cleanPricing({ ...RAW, plans: RAW.plans.map((x) => (x.id === 'youth' ? { ...x, minMinutes: 0 } : x)) });
  const q2 = quoteStay(p2, [{ id: 'a', atMs: kst(...MON, 10, 0), people: { y: 1 } }], kst(...MON, 10, 30));
  assert.match(stayPosLines(p2, q2).problems[0], /0시간/);
});

test('한국 요일·시각', () => {
  assert.deepEqual(kstParts(kst(...MON, 0, 30)), { day: 1, min: 30 });
  assert.deepEqual(kstParts(kst(2026, 12, 20, 23, 59)), { day: 7, min: 23 * 60 + 59 });
});

test('검사 2~5: 최소 시간 단위 배수 · 0원 정액 전환 안 함 · 밤 넘는 시간대 요일 · 시간 기준 전환은 실제 머문 시간', () => {
  const { cleanPricing, personCharge, planFor } = require('../src/time-pricing');
  const kst = (y, m, d, h = 0, mi = 0) => Date.UTC(y, m - 1, d, h, mi) - 9 * 3600 * 1000;
  // 2: 단위 60분·최소 30분 → 최소 60분
  const p1 = cleanPricing({ unitMin: 60, plans: [{ id: 'a', kind: 'time', minMinutes: 30, hourPrice: 3000, unitPrice: 3000 }], guests: [{ id: 'g', plan: 'a' }] });
  assert.equal(p1.plans[0].minMinutes, 60);
  assert.equal(personCharge(p1, p1.plans[0], 10).amount, 3000);
  // 3: 0원 정액은 전환 대상이어도 무시
  const p2 = cleanPricing({ plans: [
    { id: 'a', kind: 'time', minMinutes: 60, hourPrice: 3000, unitPrice: 500, cap: { planId: 'z' } },
    { id: 'z', kind: 'flat', price: 0 },
  ], guests: [{ id: 'g', plan: 'a' }] });
  const c2 = personCharge(p2, p2.plans[0], 90);
  assert.equal(c2.capped, false);
  assert.equal(c2.amount, 4500);
  // 5: 시간 기준(240분 넘으면) — 3시간 51분은 전환 안 함(올림 4시간이어도), 241분은 전환
  const p3 = cleanPricing({ plans: [
    { id: 'a', kind: 'time', minMinutes: 60, hourPrice: 3000, unitPrice: 500, cap: { planId: 'z', byPrice: false, afterMin: 240 } },
    { id: 'z', kind: 'flat', price: 15000 },
  ], guests: [{ id: 'g', plan: 'a' }] });
  assert.equal(personCharge(p3, p3.plans[0], 231).amount, 12000);
  assert.equal(personCharge(p3, p3.plans[0], 240).capped, false);
  assert.equal(personCharge(p3, p3.plans[0], 241).amount, 15000);
  // 4: '금 22:00~02:00' — 토 01:00(금요일 밤) 맞음, 금 01:00(목요일 밤) 안 맞음
  const p4 = cleanPricing({ plans: [
    { id: 'a', kind: 'time', hourPrice: 3000, unitPrice: 500 }, { id: 'n', kind: 'time', hourPrice: 2000, unitPrice: 300 },
  ], guests: [{ id: 'g', plan: 'a', rules: [{ days: [5], from: '22:00', to: '02:00', plan: 'n' }] }] });
  assert.equal(planFor(p4, 'g', kst(2026, 12, 18, 23, 0)).id, 'n'); // 금 23:00
  assert.equal(planFor(p4, 'g', kst(2026, 12, 19, 1, 0)).id, 'n'); // 토 01:00
  assert.equal(planFor(p4, 'g', kst(2026, 12, 18, 1, 0)).id, 'a'); // 금 01:00
});

test('378차: 추가 요금 단위를 요금제마다 — 일반 10분 · 청소년 30분, 유예는 단위보다 작게', () => {
  const { cleanPricing, personCharge, stayPosLines, quoteStay } = require('../src/time-pricing');
  const p = cleanPricing({ unitMin: 10, graceMin: 5, plans: [
    { id: 'a', kind: 'time', minMinutes: 60, hourPrice: 3000, unitPrice: 500 },
    { id: 'y', kind: 'time', unitMin: 30, minMinutes: 60, hourPrice: 2000, unitPrice: 1000,
      pos: { hours: { 1: '11' }, optionId: '800', choices: { 0: '900', 10: '910', 20: '920', 30: '930' } } },
    { id: 'b', kind: 'time', unitMin: 7, minMinutes: 60, hourPrice: 1, unitPrice: 1 }, // 60을 못 나누면 매장 값
  ], guests: [{ id: 'g', plan: 'a' }, { id: 'yg', plan: 'y' }] });
  assert.equal(p.plans[0].unitMin, 10);
  assert.equal(p.plans[1].unitMin, 30);
  assert.equal(p.plans[2].unitMin, 10);
  assert.deepEqual(Object.keys(p.plans[1].pos.choices).map(Number), [0, 30]); // 30분 단위면 0·30분 옵션만
  // 일반: 75분 → 유예 5분 → 70분 = 3,500 / 76분 → 80분 = 4,000
  assert.equal(personCharge(p, p.plans[0], 75).amount, 3500);
  assert.equal(personCharge(p, p.plans[0], 76).amount, 4000);
  // 청소년(30분 단위, 유예 5분): 65분까지 60분 = 2,000 / 66~95분 → 90분 = 3,000 / 96분 → 120분 = 4,000
  assert.equal(personCharge(p, p.plans[1], 65).amount, 2000);
  assert.equal(personCharge(p, p.plans[1], 66).amount, 3000);
  assert.equal(personCharge(p, p.plans[1], 95).amount, 3000);
  assert.equal(personCharge(p, p.plans[1], 96).amount, 4000);
  const now = Date.UTC(2026, 11, 14, 6, 0);
  const q = quoteStay(p, [{ id: 'x', atMs: now - 80 * 60000, people: { yg: 2 } }], now);
  const pos = stayPosLines(p, q);
  assert.deepEqual(pos.problems, []);
  assert.deepEqual(pos.lines.map((l) => [l.itemId, l.qty, l.choiceId]), [['11', 2, '930']]);
});

test('381차: 선택지가 총 시간인 포스 상품(청소년 2,000 + 1시간·1시간 30분(1,000)·2시간(2,000)…)', () => {
  const { cleanPricing, quoteStay, stayPosLines } = require('../src/time-pricing');
  const choices = { 60: '700', 90: '701', 120: '702', 150: '703', 360: '710' };
  const p = cleanPricing({ unitMin: 10, plans: [
    { id: 'y', name: '청소년', kind: 'time', unitMin: 30, minMinutes: 60, hourPrice: 2000, unitPrice: 1000,
      pos: { total: true, hours: { 1: '600' }, optionId: '69', choices } },
  ], guests: [{ id: 'yg', name: '청소년', plan: 'y' }] });
  assert.equal(p.plans[0].pos.total, true);
  assert.deepEqual(Object.keys(p.plans[0].pos.choices).map(Number), [60, 90, 120, 150, 360]);
  const now = Date.UTC(2026, 11, 14, 6, 0);
  const catalog = new Map([['600', { id: '600', price: { priceValue: 2000 }, options: [{ id: '69', choices: [
    { id: '700', priceValue: 0 }, { id: '701', priceValue: 1000 }, { id: '702', priceValue: 2000 }, { id: '703', priceValue: 3000 },
  ] }] }]]);
  const q = quoteStay(p, [{ id: 'a', atMs: now - 80 * 60000, people: { yg: 2 } }], now); // 80분 → 90분
  const r = stayPosLines(p, q, catalog);
  assert.deepEqual(r.problems, []);
  assert.deepEqual(r.lines.map((l) => [l.itemId, l.qty, l.optionId, l.choiceId, l.label]), [['600', 2, '69', '701', '청소년 1시간 30분 × 2']]);
  assert.equal(r.posTotal, 6000);
  assert.equal(r.posAmountOk, true);
  // 선택지에 없는 시간(3시간) → 문제
  const q3 = quoteStay(p, [{ id: 'a', atMs: now - 180 * 60000, people: { yg: 1 } }], now);
  assert.match(stayPosLines(p, q3).problems[0], /3시간 선택지가 없어요/);
});

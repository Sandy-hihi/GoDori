'use strict';
// 토스 POS 연동 (64차) — 네트워크 없이: 가짜 토스 서버 + 가짜 fetch
const test = require('node:test');
const assert = require('node:assert');
const { createHandler } = require('../src/app');
const { createMemoryAttempts } = require('../src/attempts');
const { createMemoryStores } = require('../src/stores');
const { createMemoryTossData } = require('../src/toss-data');
const { createTossRoutes } = require('../src/toss-routes');
const { createMemoryOps } = require('../src/ops');
const {
  TossError, createTossClient, buildTossOrder, fakeCatalogFromMenus, signWebhook, verifyWebhook, parseOrderKey, orderKeyOf, parseMapEntry, normName,
  cleanOptLinks, optLinkOf, pluginLineItems, tossLinkHealth,
} = require('../src/toss');

const MENUS = [
  { id: 'm1', name: '아메리카노', price: 3000, category: '음료',
    optionGroups: [{ groupName: '온도', isRequired: true, options: [{ name: 'HOT', price: 0 }, { name: 'ICE', price: 500 }] },
      { groupName: '샷', isRequired: false, options: [{ name: '샷 추가', price: 500 }] }] },
  { id: 'm2', name: '감자튀김', price: 5000, category: '음식', optionGroups: [] },
  { id: 'm3', name: '라면', price: 4500, category: '음식', isSoldOut: true, optionGroups: [] },
];
const line = (menuId, name, basePrice, quantity, options = [], category = '음료') => ({ menuId, name, category, basePrice, quantity, options });
const ORDER = {
  room: '#3', price: '11500', notes: '얼음 적게', status: 'pending',
  items: ['아메리카노 (ICE, 샷 추가) x 1', '감자튀김 x 1', '쿠키 x 1'],
  lines: [
    line('m1', '아메리카노', 3000, 1, [{ group: '온도', name: 'ICE', price: 500 }, { group: '샷', name: '샷 추가', price: 500 }]),
    line('m2', '감자튀김', 5000, 1, [], '음식'),
    line('m9', '쿠키', 2500, 1, [], '디저트'),
  ],
};

test('buildTossOrder: 포스에서 필수 옵션으로 묶인 메뉴 — 옵션을 골라 둔 연결 (99차)', () => {
  // 실제 매장 포스: '에이드' 한 상품 + 필수 옵션 [Only Ice: ICE] [에이드: 레모네이드·자몽에이드…] [당도: 기본·더 달게]
  const ade = {
    id: '500', title: '에이드', price: { priceValue: 4500 }, state: 'ON_SALE',
    options: [
      { id: '51', title: 'Only Ice', minChoices: 1, maxChoices: 1, choices: [{ id: '511', title: 'ICE', priceValue: 0 }] },
      { id: '52', title: '에이드', minChoices: 1, maxChoices: 1, choices: [{ id: '521', title: '레모네이드', priceValue: 0 }, { id: '522', title: '자몽에이드', priceValue: 300 }] },
      { id: '53', title: '당도', minChoices: 1, maxChoices: 1, choices: [{ id: '531', title: '기본', priceValue: 0 }, { id: '532', title: '더 달게', priceValue: 0 }] },
    ],
  };
  const cat = new Map([['500', ade]]);
  const order = { room: '#2', price: '9600', notes: '', lines: [line('a1', '자몽 에이드', 4800, 2, [{ group: '얼음', name: '아이스', price: 0 }, { group: '당도', name: '더달게', price: 0 }])] };
  // 자몽에이드 고정 + 고도리 옵션 '아이스'→ICE, '더달게'→더 달게 (띄어쓰기·영한 표기 무시)
  const r = buildTossOrder({ storeId: 's', orderId: 'o', order, menuMap: { a1: '500:52=522' }, catalogById: cat });
  const li = r.body.order.lineItems[0];
  assert.equal(li.targetType, 'ITEM');
  assert.deepEqual(li.optionChoices.map((c) => c.optionChoiceId), ['511', '532', '522']); // 279차: 손님 옵션 먼저, 골라 둔 값(기본값)은 뒤
  assert.equal(li.itemPrice.priceValue, 4500); // 4800 - 고정 옵션 300 → 합계는 고도리 그대로
  assert.equal(r.body.order.chargePrice.totalAmount, 9600);
  assert.deepEqual(r.warnings, []);
  // 필수 옵션(당도)이 빠지면 이름만 + 안내
  const o2 = { ...order, lines: [line('a1', '자몽 에이드', 4800, 2, [{ group: '얼음', name: '아이스', price: 0 }])] };
  const r2 = buildTossOrder({ storeId: 's', orderId: 'o', order: o2, menuMap: { a1: '500:52=522' }, catalogById: cat });
  assert.equal(r2.body.order.lineItems[0].targetType, 'AD_HOC');
  assert.match(r2.warnings[0], /필수 옵션 '당도'/);
  // 골라 둔 옵션이 포스에서 사라지면 이름만
  const r3 = buildTossOrder({ storeId: 's', orderId: 'o', order, menuMap: { a1: '500:52=999' }, catalogById: cat });
  assert.equal(r3.body.order.lineItems[0].targetType, 'AD_HOC');
  // 연결 값 모양
  assert.deepEqual(parseMapEntry('500:52=522,53=531'), { itemId: '500', fixed: [{ optionId: '52', choiceId: '522' }, { optionId: '53', choiceId: '531' }] });
  assert.equal(parseMapEntry('500:52'), null);
  assert.equal(normName(' 왕메리카노(32oz) '), normName('왕메리카노'));
  assert.equal(normName('바닐라 라뗴'), normName('바닐라라떼'));
});

test('279차: 세트 — 손님이 고른 옵션이 골라 둔 기본값보다 먼저 · 옵션 직접 연결 · 0원 옵션 빼고 보내기', () => {
  // 포스 세트: [소스(필수): 양념치킨·머스타드] [떡볶이(필수): 기본맛·로제] [토핑(필수): 없음·치즈추가]
  const set = {
    id: '700', title: '떡볶이-치킨 세트', price: { priceValue: 12700 }, state: 'ON_SALE',
    options: [
      { id: '71', title: '소스', minChoices: 1, maxChoices: 1, choices: [{ id: '711', title: '양념치킨', priceValue: 0 }, { id: '712', title: '머스타드', priceValue: 0 }] },
      { id: '72', title: '떡볶이', minChoices: 1, maxChoices: 1, choices: [{ id: '721', title: '기본맛', priceValue: 0 }, { id: '722', title: '로제', priceValue: 500 }] },
      { id: '73', title: '토핑', minChoices: 1, maxChoices: 1, choices: [{ id: '731', title: '없음', priceValue: 0 }, { id: '732', title: '치즈추가', priceValue: 2500 }] },
    ],
  };
  const cat = new Map([['700', set]]);
  const menuMap = { s1: '700:72=721,73=731' }; // 떡볶이·토핑 기본값
  const optLinks = cleanOptLinks([
    { m: 's1', g: '치킨', n: '양념', c: '71=711' },
    { m: 's1', g: '떡볶이', n: '매콤', c: '72=721' },
    { m: 's1', g: '토핑', n: '떡볶이 치즈 추가', c: '73=732' },
  ]);
  const order = (opts, base = 12700) => ({ room: '#3', price: '', notes: '', lines: [line('s1', '떡볶이 치킨 세트', base, 1, opts)] });
  // 머스타드(이름 같음) + 로제(이름 같음) + 치즈 추가(직접 연결) → 기본값은 안 씀
  const r = buildTossOrder({ storeId: 's', orderId: 'o', menuMap, optLinks, catalogById: cat,
    order: order([{ group: '치킨', name: '머스타드', price: 0 }, { group: '떡볶이', name: '로제', price: 500 }, { group: '토핑', name: '떡볶이 치즈 추가', price: 2500 }]) });
  const li = r.body.order.lineItems[0];
  assert.equal(li.targetType, 'ITEM');
  assert.deepEqual(li.optionChoices.map((c) => c.optionChoiceId), ['712', '722', '732']);
  assert.equal(li.itemPrice.priceValue, 12700);
  // 양념(직접 연결) + 매콤(직접 연결), 토핑 안 고름 → 토핑만 기본값 '없음'
  const r2 = buildTossOrder({ storeId: 's', orderId: 'o', menuMap, optLinks, catalogById: cat,
    order: order([{ group: '치킨', name: '양념', price: 0 }, { group: '떡볶이', name: '매콤', price: 0 }]) });
  assert.deepEqual(r2.body.order.lineItems[0].optionChoices.map((c) => c.optionChoiceId), ['711', '721', '731']);
  assert.deepEqual(r2.warnings, []);
  // '-' = 포스에 안 보냄(0원 옵션만). 값 있는 옵션을 빼려 하면 이름만
  const skip = cleanOptLinks([{ m: 's1', g: '떡볶이', n: '매콤', c: '-' }, { m: 's1', g: '토핑', n: '떡볶이 치즈 추가', c: '-' }]);
  const r3 = buildTossOrder({ storeId: 's', orderId: 'o', menuMap: { s1: '700:71=711,72=721,73=731' }, optLinks: skip, catalogById: cat,
    order: order([{ group: '떡볶이', name: '매콤', price: 0 }]) });
  assert.equal(r3.body.order.lineItems[0].targetType, 'ITEM');
  const r4 = buildTossOrder({ storeId: 's', orderId: 'o', menuMap: { s1: '700:71=711,72=721,73=731' }, optLinks: skip, catalogById: cat,
    order: order([{ group: '토핑', name: '떡볶이 치즈 추가', price: 2500 }]) });
  assert.equal(r4.body.order.lineItems[0].targetType, 'AD_HOC');
  // 다른 메뉴의 연결은 안 씀 · 메모에 [고도리] 없음
  assert.equal(optLinkOf(optLinks, 'other', '치킨', '양념'), null);
  assert.equal(r.body.order.memo, '3번 방');
  // 잘못된 연결 값은 거절
  assert.throws(() => cleanOptLinks([{ m: 's1', g: 'a', n: 'b', c: 'x' }]), (e) => e.code === 'INVALID_OPT_LINK');
});

test('282차: 옵션 → 다른 포스 상품으로 보내기 (치즈 떡볶이 › 로제 → 로제 떡볶이)', () => {
  const topping = { id: '8', title: '토핑', minChoices: 1, maxChoices: 1, choices: [{ id: '81', title: '추가 없음', priceValue: 0 }, { id: '82', title: '치즈 추가', priceValue: 1000 }] };
  const cat = new Map([
    ['700', { id: '700', title: '매콤 떡볶이', price: { priceValue: 7000 }, state: 'ON_SALE', options: [topping] }],
    ['701', { id: '701', title: '로제 떡볶이', price: { priceValue: 7500 }, state: 'ON_SALE', options: [topping] }],
  ]);
  const menuMap = { c1: '700:8=82' };
  const optLinks = cleanOptLinks([
    { m: 'c1', g: '맛', n: '매콤', c: '-' },
    { m: 'c1', g: '맛', n: '로제', c: '@701:8=82' },
  ]);
  const mk = (opts, base = 8000) => ({ room: '#1', price: '', notes: '', lines: [line('c1', '치즈 떡볶이', base, 1, opts)] });
  const a = buildTossOrder({ storeId: 's', orderId: 'o', menuMap, optLinks, catalogById: cat, order: mk([{ group: '맛', name: '매콤', price: 0 }]) });
  assert.equal(a.body.order.lineItems[0].targetId, '700');
  assert.deepEqual(a.body.order.lineItems[0].optionChoices.map((c) => c.optionChoiceId), ['82']);
  assert.deepEqual(a.warnings, []);
  const b = buildTossOrder({ storeId: 's', orderId: 'o', menuMap, optLinks, catalogById: cat, order: mk([{ group: '맛', name: '로제', price: 500 }], 8000) });
  const li = b.body.order.lineItems[0];
  assert.equal(li.targetId, '701');
  assert.deepEqual(li.optionChoices.map((c) => c.optionChoiceId), ['82']);
  assert.equal(li.itemPrice.priceValue, 8500 - 1000);
  // 바꿀 상품이 포스에 없으면 이름만
  const c = buildTossOrder({ storeId: 's', orderId: 'o', menuMap, optLinks: cleanOptLinks([{ m: 'c1', g: '맛', n: '로제', c: '@999' }]), catalogById: cat, order: mk([{ group: '맛', name: '로제', price: 0 }]) });
  assert.equal(c.body.order.lineItems[0].targetType, 'AD_HOC');
  assert.deepEqual(optLinkOf(optLinks, 'c1', '맛', '로제').swap.itemId, '701');
  assert.throws(() => cleanOptLinks([{ m: 'c1', g: 'a', n: 'b', c: '@x' }]), (e) => e.code === 'INVALID_OPT_LINK');
});

test('285차: 옵션 → 다른 포스 상품 + 줄 할인(리뷰 이벤트 감자튀김 3,500원 −3,500원)', () => {
  const potato = { id: '900', title: '케이준 감자 튀김', category: { id: 5, title: '튀김' }, price: { priceValue: 3500 }, state: 'ON_SALE',
    options: [{ id: '9', title: '소스', minChoices: 1, maxChoices: 1, choices: [{ id: '91', title: '케찹', priceValue: 500 }] }] };
  const ev = { id: '800', title: '리뷰 이벤트', category: { id: 1, title: '이용' }, price: { priceValue: 0 }, state: 'ON_SALE', options: [] };
  const cat = new Map([['800', ev], ['900', potato]]);
  const optLinks = cleanOptLinks([{ m: 'r1', g: '리뷰', n: '감자 튀김', c: '@900:9=91!all' }, { m: 'r1', g: '리뷰', n: '일부', c: '@900:9=91!1000' }]);
  assert.deepEqual(optLinkOf(optLinks, 'r1', '리뷰', '감자 튀김').discount, { all: true });
  assert.deepEqual(optLinkOf(optLinks, 'r1', '리뷰', '일부').discount, { amount: 1000 });
  const mk = (n, q) => ({ room: '#1', price: '', notes: '', lines: [line('r1', '리뷰 이벤트', 1000, q, [{ group: '리뷰', name: n, price: 0 }])] });
  const r = buildTossOrder({ storeId: 's', orderId: 'o', menuMap: { r1: '800' }, optLinks, catalogById: cat, order: mk('감자 튀김', 2) });
  const pl = pluginLineItems(r.body.order.lineItems, cat);
  assert.equal(pl.length, 2); // 수량 2 → 1개씩 2줄
  assert.equal(pl[0].item.id, 900);
  assert.deepEqual(pl[0].discounts, [{ title: '리뷰 이벤트', amountMoney: { value: 4000 } }]); // 3500 + 케찹 500
  assert.equal(pl[0].quantity.value, 1);
  const r2 = buildTossOrder({ storeId: 's', orderId: 'o', menuMap: { r1: '800' }, optLinks, catalogById: cat, order: mk('일부', 1) });
  assert.deepEqual(pluginLineItems(r2.body.order.lineItems, cat)[0].discounts[0].amountMoney.value, 1000);
  assert.ok(!JSON.stringify(r.body).includes('lineDiscount'));
  assert.throws(() => cleanOptLinks([{ m: 'r1', g: 'a', n: 'b', c: '@900!x' }]), (e) => e.code === 'INVALID_OPT_LINK');
});

test('buildTossOrder: 연결된 메뉴는 포스 상품·옵션 ID로, 나머지는 임의 상품', () => {
  const catalog = fakeCatalogFromMenus(MENUS);
  const americano = catalog[0];
  const { body, warnings } = buildTossOrder({
    storeId: 'platform6', orderId: 'abc123', order: ORDER,
    menuMap: { m1: americano.id }, catalogById: new Map(catalog.map((i) => [i.id, i])), nowIso: '2026-11-06T00:00:00.000Z',
  });
  const o = body.order;
  assert.equal(o.orderKey, 'godori-platform6-abc123');
  assert.equal(o.orderNumber, '3번 방');
  assert.match(o.memo, /3번 방 · 요청: 얼음 적게/);
  assert.deepEqual(body.payments, []);
  assert.equal(o.lineItems[0].targetType, 'ITEM');
  assert.equal(o.lineItems[0].targetId, americano.id);
  assert.deepEqual(o.lineItems[0].optionChoices.map((c) => c.optionChoiceId),
    [americano.options[0].choices[1].id, americano.options[1].choices[0].id]);
  assert.equal(o.lineItems[1].targetType, 'AD_HOC'); // 연결 안 함
  assert.equal(o.lineItems[1].item.title, '감자튀김');
  assert.equal(o.chargePrice.totalAmount, 11500);
  assert.equal(o.chargePrice.taxAmount + o.chargePrice.supplyAmount, 11500);
  assert.deepEqual(warnings, []);
  // 옵션 이름이 다르면 이름만(임의 상품) + 안내
  const odd = { ...ORDER, lines: [line('m1', '아메리카노', 3000, 2, [{ group: '온도', name: '미지근', price: 0 }])], price: '6000' };
  const r2 = buildTossOrder({ storeId: 'platform6', orderId: 'x', order: odd, menuMap: { m1: americano.id }, catalogById: new Map([[americano.id, americano]]) });
  assert.equal(r2.body.order.lineItems[0].targetType, 'AD_HOC');
  assert.equal(r2.warnings.length, 1);
  // 예전 패드 주문(lines 없음)은 못 보냄
  assert.throws(() => buildTossOrder({ storeId: 'platform6', orderId: 'x', order: { room: '#1', items: ['a x 1'] } }), (e) => e.code === 'NO_LINES');
});

test('orderKey 풀기 (매장 아이디에 - 있어도)', () => {
  assert.deepEqual(parseOrderKey(orderKeyOf('new-cafe', 'AbC123')), { storeId: 'new-cafe', orderId: 'AbC123' });
  assert.equal(parseOrderKey('other-1-2'), null);
});

test('웹훅 서명 확인', () => {
  const now = 1_800_000_000_000;
  const raw = Buffer.from('{"id":"w1"}');
  const sig = signWebhook('sec', String(now), raw);
  const h = (ts, s) => ({ 'x-toss-timestamp': String(ts), 'x-toss-signature': s });
  assert.equal(verifyWebhook({ secret: 'sec', headers: h(now, sig), rawBody: raw, now }), true);
  assert.equal(verifyWebhook({ secret: 'sec', headers: h(now, sig), rawBody: Buffer.from('{"id":"w2"}'), now }), false);
  assert.equal(verifyWebhook({ secret: 'other', headers: h(now, sig), rawBody: raw, now }), false);
  assert.equal(verifyWebhook({ secret: 'sec', headers: h(now, sig), rawBody: raw, now: now + 10 * 60 * 1000 }), false); // 오래된 것
  assert.equal(verifyWebhook({ secret: 'sec', headers: {}, rawBody: raw, now }), false);
});

test('진짜 토스 클라이언트: 헤더·성공·실패·429 한 번 재시도', async () => {
  const calls = [];
  const replies = [
    { status: 200, body: { resultType: 'SUCCESS', success: { id: 42, name: '테스트 매장' } } },
    { status: 429, body: { resultType: 'FAIL', error: { errorCode: 'TOO_MANY', reason: 'x' } } },
    { status: 200, body: { resultType: 'SUCCESS', success: [{ id: '1', title: 'A' }] } },
    { status: 400, body: { resultType: 'FAIL', error: { errorCode: 'CATALOG_ITEM_SOLD_OUT', reason: '품절' } } },
  ];
  const fetchImpl = async (url, init) => {
    calls.push({ url, init });
    const r = replies.shift();
    return { status: r.status, ok: r.status < 300, headers: { get: () => null }, text: async () => JSON.stringify(r.body) };
  };
  const c = createTossClient({ accessKey: 'ak', secretKey: 'sk', fetchImpl, sleep: async () => {} });
  assert.equal((await c.getMerchant(42)).name, '테스트 매장');
  assert.equal(calls[0].url, 'https://open-api.tossplace.com/api-public/openapi/v1/merchants/42');
  assert.equal(calls[0].init.headers['x-access-key'], 'ak');
  assert.equal(calls[0].init.headers['x-secret-key'], 'sk');
  assert.match(calls[0].init.headers['user-agent'], /^godori\//);
  assert.deepEqual((await c.listCatalogItems(42)).map((i) => i.title), ['A']); // 429 뒤 재시도
  assert.match(calls[2].url, /catalog\/items\?page=1&size=500$/);
  await assert.rejects(c.createOrder(42, { order: {} }, { printOrderSheet: true }), (e) => e instanceof TossError && e.code === 'CATALOG_ITEM_SOLD_OUT');
  assert.match(calls[3].url, /order\/orders\?printOrderSheet=true$/);
});

// ── API 전체 흐름 ──
const fakeVerify = async (t) => {
  if (t === 'admin') return { uid: 'admin-web.platform6', admin: true, store: 'platform6' };
  if (t === 'pad3') return { uid: 'pad.platform6.3', pad: true, store: 'platform6', room: 3 };
  if (t === 'pad4') return { uid: 'pad.platform6.4', pad: true, store: 'platform6', room: 4 };
  if (t === 'ops') return { uid: 'ops', ops: true };
  throw new Error('bad');
};
// 250·251차: 기기 열쇠는 운영자가 그 포스 시리얼을 등록해 둬야 — 시리얼 등록 → 그 포스의 신호에 열쇠
async function linkDev(call, dev, storeId = 'platform6') {
  const c = await call('POST', '/api/ops/toss/plugin-serial', { token: 'ops', body: { storeId, serial: dev.serial } });
  assert.equal(c.status, 200, JSON.stringify(c.body));
  const h = await call('POST', '/api/toss/plugin/hello', { body: { ...dev } });
  assert.ok(h.body.deviceToken, JSON.stringify(h.body));
  return h.body.deviceToken;
}

function make({ tossOn = true, webhookSecret = 'whsec', orders = {}, live = null, menus = MENUS } = {}) {
  const stores = createMemoryStores({ platform6: { name: '플랫폼6', account: {}, features: { tossPos: tossOn } } });
  const data = createMemoryTossData({ menus: { platform6: menus }, orders: { platform6: orders } });
  let t = 1_800_000_000_000;
  const now = () => t;
  const toss = createTossRoutes({
    data, stores, webhookSecret, now, live,
    httpError: (status, code, message) => Object.assign(new Error(message), { status, code }),
  });
  const h = createHandler({ bgg: {}, stores, verifyIdToken: fakeVerify, createToken: async () => 'x', attempts: createMemoryAttempts(), toss, now, ops: createMemoryOps({ password: 'ops-password-1' }) });
  const call = (method, path, { token, body, query, headers = {}, rawBody } = {}) =>
    h({ method, path, query: query || {}, body, rawBody, headers: { ...(token ? { authorization: `Bearer ${token}` } : {}), ...headers } });
  return { h, call, data, stores, tick: (ms) => { t += ms; }, now };
}

test('운영자: 가짜 포스로 연결 → 관리자: 상품 목록·메뉴 연결 → 패드: 주문 보내기', async () => {
  const { call, data } = make({ orders: { o1: ORDER, o2: { ...ORDER, room: '#4' }, o3: { ...ORDER, lines: [line('m3', '라면', 4500, 1, [], '음식')], price: '4500' }, old: { room: '#3', items: ['a x 1'], price: '1' } } });
  // 연결 전
  assert.equal((await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'o1' } })).body.error, 'TOSS_NOT_LINKED');
  assert.equal((await call('POST', '/api/ops/toss/link', { token: 'admin', body: { storeId: 'platform6', mode: 'fake' } })).status, 403);
  const link = await call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'fake' } });
  assert.equal(link.status, 200);
  assert.equal(link.body.merchantId, 'fake-platform6');
  assert.equal((await call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'live', merchantId: '123' } })).body.error, 'NOT_INSTALLED');

  const cat = await call('GET', '/api/toss/catalog', { token: 'admin' });
  assert.equal(cat.status, 200);
  assert.deepEqual(cat.body.items.map((i) => i.title), ['아메리카노', '감자튀김', '라면']);
  assert.equal(cat.body.items[2].soldOut, true);
  assert.equal((await call('GET', '/api/toss/catalog', { token: 'pad3' })).status, 403);
  const ids = Object.fromEntries(cat.body.items.map((i) => [i.title, i.id]));
  const mm = await call('POST', '/api/toss/menu-map', { token: 'admin', body: { map: { m1: ids['아메리카노'], m3: ids['라면'] } } });
  assert.equal(mm.status, 200);
  assert.equal(mm.body.menuMap.m1, ids['아메리카노']);
  assert.equal((await call('POST', '/api/toss/menu-map', { token: 'admin', body: { map: { m1: 'abc' } } })).status, 400);

  // 패드 3번: 자기 방 주문 → 보냄
  const sent = await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'o1' } });
  assert.equal(sent.status, 200);
  assert.equal(sent.body.ok, true);
  assert.equal(sent.body.tossPos.state, 'sent');
  const fakeOrders = data.sandbox.get('fake-platform6');
  assert.equal(fakeOrders.length, 1);
  assert.equal(fakeOrders[0].lineItems[0].targetType, 'ITEM');
  assert.deepEqual(fakeOrders[0].lineItems[0].optionChoices.map((c) => c.title), ['ICE', '샷 추가']); // 가짜 포스엔 옵션 이름도 저장
  assert.equal(fakeOrders[0].orderKey, 'godori-platform6-o1');
  // 두 번 보내도 한 번만
  const again = await call('POST', '/api/toss/send-order', { token: 'admin', body: { orderId: 'o1' } });
  assert.equal(again.body.already, true);
  assert.equal(data.sandbox.get('fake-platform6').length, 1);
  // 다른 방 주문은 패드가 못 보냄
  assert.equal((await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'o2' } })).status, 403);
  // 포스에서 품절 → 실패로 남고 관리자 화면에 보임
  const sold = await call('POST', '/api/toss/send-order', { token: 'admin', body: { orderId: 'o3' } });
  assert.equal(sold.body.ok, false);
  assert.match(sold.body.tossPos.error, /품절/);
  const old = await call('POST', '/api/toss/send-order', { token: 'admin', body: { orderId: 'old' } });
  assert.equal(old.body.tossPos.code, 'NO_LINES');
  const status = await call('GET', '/api/toss/status', { token: 'admin' });
  assert.equal(status.body.linked, true);
  assert.equal(status.body.mode, 'fake');
  assert.deepEqual(status.body.failed.map((f) => f.id).sort(), ['o3', 'old']);
  // 가짜 포스 주문은 운영자가 봄
  const fo = await call('GET', '/api/ops/toss/fake-orders', { token: 'ops', query: { storeId: 'platform6' } });
  assert.equal(fo.body.orders.length, 1);
  // 운영자 overview
  const ov = await call('GET', '/api/ops/toss/overview', { token: 'ops' });
  assert.equal(ov.body.links.platform6.mode, 'fake');
  assert.equal(ov.body.links.platform6.mapped, 2);
  assert.equal(ov.body.liveReady, false);
  // 연결 끊기
  await call('POST', '/api/ops/toss/unlink', { token: 'ops', body: { storeId: 'platform6' } });
  assert.equal((await call('GET', '/api/toss/status', { token: 'admin' })).body.linked, false);
});

test('토스 POS 연동이 꺼진 매장은 안 보냄', async () => {
  const { call } = make({ tossOn: false, orders: { o1: ORDER } });
  await call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'fake' } });
  assert.equal((await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'o1' } })).body.error, 'TOSS_OFF');
});

test('웹훅: 서명·중복·앱 설치·주문 상태', async () => {
  const { call, data, now } = make({ orders: { o1: ORDER } });
  const send = (ev, { secret = 'whsec', id = ev.id } = {}) => {
    const raw = Buffer.from(JSON.stringify(ev));
    const ts = String(now());
    return call('POST', '/api/toss/webhook', {
      body: ev, rawBody: raw,
      headers: { 'x-toss-timestamp': ts, 'x-toss-signature': signWebhook(secret, ts, raw), 'x-toss-webhook-id': id },
    });
  };
  const install = { id: 'w1', type: 'app.installation.created.v1', merchantId: 777, createdAt: '2026-11-06T00:00:00Z',
    data: { merchant: { id: 777, name: '플랫폼6 보드카페', businessNumber: '1234567890' } } };
  assert.equal((await send(install, { secret: 'wrong' })).status, 401);
  assert.equal((await send(install)).status, 200);
  assert.equal((await send(install)).body.duplicate, true);
  assert.equal(data.installs.get('777').businessNumber, '1234567890');
  // 설치 기록이 있으면 진짜 연결 가능 (키가 없어도 연결 표시는 됨)
  const link = await call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'live', merchantId: '777' } });
  assert.equal(link.body.merchantName, '플랫폼6 보드카페');
  // 키가 없으면 보내기는 실패로 남음
  const s = await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'o1' } });
  assert.equal(s.body.tossPos.code, 'TOSS_NO_KEYS');
  // 주문 상태 웹훅 → 주문 문서에 표시. 다른 가맹점에서 온 건 무시
  await send({ id: 'w2', type: 'order.order.completed.v1', merchantId: 999, data: { orderKey: 'godori-platform6-o1' } });
  assert.equal((await data.getOrder('platform6', 'o1')).tossPos.posState, undefined);
  await send({ id: 'w3', type: 'order.order.declined.v1', merchantId: 777, createdAt: '2026-11-06T01:00:00Z', data: { orderKey: 'godori-platform6-o1', declinedReason: '재료 소진' } });
  const o = await data.getOrder('platform6', 'o1');
  assert.equal(o.tossPos.posState, 'DECLINED');
  assert.equal(o.tossPos.posReason, '재료 소진');
});

test('방 결제 끝 (81차): 포스로 보낸 그 방 주문이 다 완료되면 settledAt — 가짜 포스 결제 완료·웹훅', async () => {
  const { call, data, tick } = make({ orders: { a: ORDER, b: { ...ORDER }, c: { ...ORDER, room: '#4' } } });
  await call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'fake' } });
  for (const [tok, id] of [['pad3', 'a'], ['pad3', 'b'], ['pad4', 'c']]) {
    assert.equal((await call('POST', '/api/toss/send-order', { token: tok, body: { orderId: id } })).body.ok, true);
  }
  assert.deepEqual(data.rooms.get('platform6/3').open, ['a', 'b']);
  const fakes = Object.fromEntries(data.sandbox.get('fake-platform6').map((o) => [o.orderKey, o.id]));
  const done = (orderId, extra = {}) => call('POST', '/api/ops/toss/fake-complete', {
    token: 'ops', body: { storeId: 'platform6', orderKey: `godori-platform6-${orderId}`, id: fakes[`godori-platform6-${orderId}`], ...extra },
  });
  assert.equal((await call('POST', '/api/ops/toss/fake-complete', { token: 'admin', body: {} })).status, 403);
  assert.equal((await done('a', { orderKey: 'godori-other-store-a' })).body.error, 'INVALID_ORDER_KEY');
  // 한 건만 끝남 → 아직
  const r1 = await done('a');
  assert.equal(r1.body.settled, false);
  assert.equal(r1.body.open, 1);
  assert.equal(data.rooms.get('platform6/3').settledAt, undefined);
  assert.equal(data.sandbox.get('fake-platform6').find((o) => o.orderKey === 'godori-platform6-a').posState, 'COMPLETED');
  assert.equal((await data.getOrder('platform6', 'a')).tossPos.posState, 'COMPLETED');
  // 남은 한 건 → 정산 끝, 다른 방은 그대로
  tick(1000);
  const r2 = await done('b');
  assert.equal(r2.body.settled, true);
  const room3 = data.rooms.get('platform6/3');
  assert.deepEqual(room3.open, []);
  assert.ok(room3.settledAt);
  assert.equal(room3.paidInCycle, false);
  assert.deepEqual(data.rooms.get('platform6/4').open, ['c']);
  // 같은 주문을 또 눌러도 다시 정산하지 않음
  assert.equal((await done('b')).body.settled, false);
  assert.equal(data.rooms.get('platform6/3').settledAt, room3.settledAt);
});

test('주문 내역 (84차): 포스로 들어간 주문은 cycle에, 결제되면 paid, 정산 끝이면 비움', async () => {
  const { call, data } = make({ orders: { a: ORDER, b: { ...ORDER, price: '5000' } } });
  await call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'fake' } });
  await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'a' } });
  await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'b' } });
  // 같은 주문을 다시 보내도 cycle에 한 번만
  await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'a' } });
  let cycle = data.rooms.get('platform6/3').cycle;
  assert.deepEqual(cycle.map((e) => [e.id, e.state]), [['a', 'open'], ['b', 'open']]);
  assert.equal(cycle[1].price, '5000');
  assert.ok(cycle[0].at);
  assert.ok(cycle[0].lines.length > 0);
  assert.equal(typeof cycle[0].lines[0].name, 'string');
  assert.ok(cycle[0].lines[0].options.every((x) => typeof x === 'string'));
  const fakes = Object.fromEntries(data.sandbox.get('fake-platform6').map((o) => [o.orderKey, o.id]));
  const done = (id) => call('POST', '/api/ops/toss/fake-complete', {
    token: 'ops', body: { storeId: 'platform6', orderKey: `godori-platform6-${id}`, id: fakes[`godori-platform6-${id}`] },
  });
  await done('a'); // 일행 한 명이 먼저 결제 → 결제됨으로 남김
  cycle = data.rooms.get('platform6/3').cycle;
  assert.deepEqual(cycle.map((e) => [e.id, e.state]), [['a', 'paid'], ['b', 'open']]);
  await done('b'); // 다 결제 → 정산 끝, 비움
  assert.deepEqual(data.rooms.get('platform6/3').cycle, []);
});

test('주문 내역: 취소는 cancelled, 요약은 옛 주문(lines 없음)·옵션 객체도 처리', async () => {
  const { cycleEntry, CYCLE_MAX } = require('../src/toss-data');
  const { data } = make();
  const e = (id) => cycleEntry(id, { price: 3000, items: ['아메리카노 x 1'], lines: [{ menuId: 'm1', name: '아메리카노', quantity: '2', options: [{ group: '온도', name: 'ICE', price: 500 }] }] }, 't');
  assert.deepEqual(e('x').lines[0], { menuId: 'm1', name: '아메리카노', quantity: 2, options: ['ICE'] });
  assert.equal(e('x').price, '3000');
  assert.deepEqual(cycleEntry('y', { items: ['라면 x 1'] }, 't').lines, []);
  await data.openRoomOrder('platform6', 3, 'x', e('x'));
  await data.openRoomOrder('platform6', 3, 'y', e('y'));
  await data.closeRoomOrder('platform6', 3, 'x', { paid: false, atIso: 't1' });
  assert.deepEqual(data.rooms.get('platform6/3').cycle.map((c) => c.state), ['cancelled', 'open']);
  // 최대 개수
  for (let i = 0; i < CYCLE_MAX + 5; i++) await data.openRoomOrder('platform6', 5, `o${i}`, e(`o${i}`));
  const c5 = data.rooms.get('platform6/5').cycle;
  assert.equal(c5.length, CYCLE_MAX);
  assert.equal(c5[c5.length - 1].id, `o${CYCLE_MAX + 4}`);
});

test('방 결제 끝: 취소만 있으면 정산 아님, 완료가 섞이면 정산', async () => {
  const { data } = make();
  await data.openRoomOrder('platform6', 3, 'x');
  await data.openRoomOrder('platform6', 3, 'y');
  assert.equal((await data.closeRoomOrder('platform6', 3, 'x', { paid: false, atIso: 't1' })).settled, false);
  assert.equal((await data.closeRoomOrder('platform6', 3, 'y', { paid: false, atIso: 't2' })).settled, false);
  assert.equal(data.rooms.get('platform6/3').settledAt, undefined);
  await data.openRoomOrder('platform6', 3, 'z');
  await data.openRoomOrder('platform6', 3, 'w');
  assert.equal((await data.closeRoomOrder('platform6', 3, 'z', { paid: true, atIso: 't3' })).settled, false);
  assert.equal((await data.closeRoomOrder('platform6', 3, 'w', { paid: false, atIso: 't4' })).settled, true);
  assert.equal(data.rooms.get('platform6/3').settledAt, 't4');
  assert.equal((await data.closeRoomOrder('platform6', 3, 'nope', { paid: true, atIso: 't5' })).settled, false);
});

test('포스 주문 확인 (95차): 가짜 포스는 저장된 주문에서, 진짜는 주문 키 조회 — 없음·오류도 표시', async () => {
  const { call } = make({ orders: { a: ORDER, b: { ...ORDER } } });
  assert.equal((await call('GET', '/api/ops/toss/lookup', { token: 'ops', query: { storeId: 'platform6' } })).body.error, 'TOSS_NOT_LINKED');
  await call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'fake' } });
  await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'a' } });
  assert.equal((await call('GET', '/api/ops/toss/lookup', { token: 'admin', query: { storeId: 'platform6' } })).status, 403);
  const r = await call('GET', '/api/ops/toss/lookup', { token: 'ops', query: { storeId: 'platform6' } });
  assert.equal(r.status, 200);
  assert.equal(r.body.mode, 'fake');
  assert.equal(r.body.results.length, 1);
  assert.equal(r.body.results[0].found, true);
  assert.equal(r.body.results[0].toss.orderState, 'OPENED');
  assert.equal(r.body.results[0].toss.orderNumber, '3번 방');

  // 진짜: 첫 주문은 토스에 있음, 둘째는 404
  const calls = [];
  const live = {
    mode: 'live',
    listCatalogItems: async () => [],
    createOrder: async (mid, body) => ({ id: `t-${body.order.orderKey}` }),
    getOrderByKey: async (mid, key) => {
      calls.push([mid, key]);
      if (key.endsWith('-b')) throw Object.assign(new Error('없는 주문'), { status: 404, code: 'ORDER_NOT_FOUND' });
      return { id: '999', orderState: 'OPENED', source: 'OPEN_API', orderNumber: '3번 방', chargePrice: { totalAmount: 11500 }, lineItems: [{}, {}] };
    },
  };
  const m = make({ orders: { a: ORDER, b: { ...ORDER } }, live });
  await m.call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'live', merchantId: '738910' } });
  await m.call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'a' } });
  m.tick(1000);
  await m.call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'b' } });
  const lr = await m.call('GET', '/api/ops/toss/lookup', { token: 'ops', query: { storeId: 'platform6' } });
  assert.equal(lr.status, 200);
  assert.equal(lr.body.mode, 'live');
  assert.deepEqual(lr.body.results.map((x) => [x.orderId, x.found]), [['b', false], ['a', true]]);
  assert.equal(lr.body.results[0].code, 'ORDER_NOT_FOUND');
  assert.equal(lr.body.results[1].toss.totalAmount, 11500);
  assert.deepEqual(calls.map((c) => c[0]), ['738910', '738910']);
  assert.equal(calls[1][1], 'godori-platform6-a');
});

test('포스 플러그인 신호 (96차): 로그인 없이 저장, 크기 줄임, 운영자만 목록 — 연결된 매장 표시', async () => {
  const { call, data } = make();
  await call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'live', merchantId: '738910' } });
  // 가맹점 ID 없는 'boot'·오류 신호 — 저장 없이 기록만
  const boot = await call('POST', '/api/toss/plugin/hello', { body: { stage: 'boot', version: '0.1.1', errors: ['merchant: x'] } });
  assert.equal(boot.status, 200);
  assert.equal(boot.body.saved, false);
  assert.equal(data.plugins.size, 0);
  const tables = Array.from({ length: 400 }, (_, i) => ({ id: i + 1, hallId: 7, title: `기본홀${i + 1}`, hasOrder: i === 0 }));
  const r = await call('POST', '/api/toss/plugin/hello', {
    body: { merchantId: 738910, merchantName: '테스트보겜카', serial: '26BP0000WP01528', version: '0.1.0',
      halls: [{ id: 7, title: '기본홀' }], tables, tableError: '' },
  });
  assert.equal(r.status, 200);
  assert.equal(r.body.linkedStore, null); // 가짜 make()에는 live 클라이언트가 없어 연결이 안 됨
  const saved = data.plugins.get('738910');
  assert.equal(saved.tables.length, 300);
  assert.equal(saved.tables[0].hasOrder, true);
  assert.equal(saved.serial, '26BP0000WP01528');
  assert.equal(saved.count, 1);
  assert.deepEqual(saved.errors, []);
  assert.equal((await call('GET', '/api/ops/toss/plugins', { token: 'admin' })).status, 403);
  const list = await call('GET', '/api/ops/toss/plugins', { token: 'ops' });
  assert.equal(list.status, 200);
  assert.equal(list.body.plugins.length, 1);
  assert.equal(list.body.plugins[0].merchantId, '738910');

  // 진짜로 연결된 매장이면 linkedStore
  const live = { mode: 'live', listCatalogItems: async () => [], createOrder: async () => ({ id: '1' }) };
  const m = make({ live });
  await m.call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'live', merchantId: '738910' } });
  const r2 = await m.call('POST', '/api/toss/plugin/hello', { body: { merchantId: '738910', tableError: 'x'.repeat(500) } });
  assert.equal(r2.body.linkedStore, 'platform6');
  assert.equal(m.data.plugins.get('738910').tableError.length, 200);
  const l2 = await m.call('GET', '/api/ops/toss/plugins', { token: 'ops' });
  assert.equal(l2.body.plugins[0].linkedStore, 'platform6');
});

test('포스 플러그인 2단계 (100차): 기기 승인 → 패드 주문 대기 → 플러그인이 가져가 테이블에 넣음 → 포스 완료로 방 정산', async () => {
  const catalog = fakeCatalogFromMenus(MENUS);
  const live = { mode: 'live', listCatalogItems: async () => catalog, createOrder: async () => { throw new Error('Open API로 보내면 안 됨'); } };
  // 플러그인은 포스 상품과 연결된 메뉴만 넣음 → 쿠키(연결할 포스 상품 없음) 뺀 주문
  const PORDER = { ...ORDER, lines: ORDER.lines.slice(0, 2), price: '9000' };
  const { call, data, tick } = make({ live, orders: { a: PORDER, b: { ...PORDER, price: '5000' }, c: { ...PORDER, room: '#4' } } });
  await call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'live', merchantId: '738910' } });
  await call('POST', '/api/toss/menu-map', { token: 'admin', body: { map: { m1: catalog[0].id, m2: catalog[1].id } } });
  // 가짜 포스엔 플러그인 못 씀, 진짜에서만
  assert.equal((await call('POST', '/api/ops/toss/config', { token: 'ops', body: { storeId: 'platform6', via: 'x' } })).status, 400);
  assert.equal((await call('POST', '/api/ops/toss/config', { token: 'ops', body: { storeId: 'platform6', via: 'plugin' } })).status, 200);
  assert.equal((await call('GET', '/api/ops/toss/overview', { token: 'ops' })).body.links.platform6.via, 'plugin');

  // 패드 주문 → 서버에 대기
  const q = await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'a' } });
  assert.equal(q.body.tossPos.state, 'queued');
  assert.equal((await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'a' } })).body.already, true);
  await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'b' } });

  // 기기 등록(250·251차): 가맹점 ID·시리얼만으로는 열쇠를 안 줌 → 운영자가 그 시리얼을 등록해 둬야 열쇠(바로 승인)
  const dev = { merchantId: 738910, serial: 'POS1', version: '0.4.11' };
  const h0 = await call('POST', '/api/toss/plugin/hello', { body: { ...dev } });
  assert.equal(h0.body.deviceToken, undefined);
  assert.equal(h0.body.needCode, true);
  assert.match(h0.body.deviceProblem, /POS1/);
  assert.deepEqual(await data.getPluginDevices('738910'), {}); // 기기도 안 만듦
  const token = await linkDev(call, dev);
  assert.equal((await call('POST', '/api/toss/plugin/poll', { body: { ...dev, token: 'nope' } })).status, 403);
  const pl = await call('GET', '/api/ops/toss/plugins', { token: 'ops' });
  assert.equal(pl.body.plugins[0].devices.POS1.approved, true);
  assert.equal(pl.body.plugins[0].devices.POS1.linkedBy, 'code');
  assert.equal(pl.body.plugins[0].devices.POS1.tokenHash, undefined);
  const h2 = await call('POST', '/api/toss/plugin/hello', { body: { ...dev, token } });
  assert.equal(h2.body.approved, true);
  assert.equal(h2.body.deviceToken, undefined);
  assert.equal(h2.body.via, 'plugin');
  // 등록은 한 번만 — 연결된 기기라도 열쇠 없이(시리얼만으로) 다시 열쇠를 못 받음
  const h3 = await call('POST', '/api/toss/plugin/hello', { body: { ...dev } });
  assert.equal(h3.body.deviceToken, undefined);
  assert.equal(h3.body.needCode, true);

  // 가져가기 — 다른 포스는 같은 주문을 못 받음
  const p1 = await call('POST', '/api/toss/plugin/poll', { body: { ...dev, token } });
  assert.equal(p1.status, 200);
  assert.deepEqual(p1.body.orders.map((o) => o.orderId).sort(), ['a', 'b']);
  const oa = p1.body.orders.find((o) => o.orderId === 'a');
  assert.equal(oa.room, 3);
  assert.equal(oa.orderKey, 'godori-platform6-a');
  assert.equal(oa.lineItems[0].item.id, Number(catalog[0].id));
  assert.equal(oa.lineItems[0].quantity.value, 1);
  assert.equal(oa.lineItems[0].optionChoices.length, 2);
  assert.equal(oa.lineItems[1].item.title, '감자튀김');
  // 포스 SDK 검사: category는 {id: 숫자, title}
  assert.equal(String(oa.lineItems[0].item.category.id), String(fakeCatalogFromMenus(MENUS)[0].category.id)); // 안전한 정수면 숫자(가짜 포스 ID는 커서 문자열)
  assert.equal(oa.lineItems[0].item.category.title, '음료');
  assert.equal((await call('POST', '/api/toss/plugin/poll', { body: { ...dev, token } })).body.orders.length, 0);

  // 결과: a는 새 주문, b는 같은 테이블 열린 주문에 덧붙임, 남의 주문엔 못 씀
  const ack = (body) => call('POST', '/api/toss/plugin/ack', { body: { ...dev, token, ...body } });
  assert.equal((await ack({ orderId: 'c', ok: true, posOrderId: '9' })).status, 409);
  assert.equal((await ack({ orderId: 'a', ok: true, posOrderId: '777', tableId: 963261, tableTitle: '기본홀03', posAmount: 11500 })).status, 200);
  assert.equal((await ack({ orderId: 'b', ok: true, posOrderId: '777', tableId: 963261, tableTitle: '기본홀03', appended: true })).status, 200);
  assert.equal((await ack({ orderId: 'a', ok: true, posOrderId: '777' })).body.already, true);
  const ta = (await data.getOrder('platform6', 'a')).tossPos;
  assert.equal(ta.state, 'sent');
  assert.equal(ta.mode, 'plugin');
  assert.equal(ta.tableTitle, '기본홀03');
  assert.equal(ta.claimedAtMs, undefined);
  assert.deepEqual(data.rooms.get('platform6/3').open, ['a', 'b']);

  // 실패하면 failed, 관리자가 다시 보내면 다시 대기
  await call('POST', '/api/toss/send-order', { token: 'pad4', body: { orderId: 'c' } });
  const p2 = await call('POST', '/api/toss/plugin/poll', { body: { ...dev, token } });
  assert.deepEqual(p2.body.orders.map((o) => o.orderId), ['c']);
  await ack({ orderId: 'c', ok: false, code: 'NO_TABLE', error: '4번 방에 맞는 테이블이 없어요.' });
  assert.equal((await data.getOrder('platform6', 'c')).tossPos.state, 'failed');
  assert.equal((await call('POST', '/api/toss/send-order', { token: 'admin', body: { orderId: 'c' } })).body.tossPos.state, 'queued');
  // 가져간 뒤 답이 없으면 1분 30초 뒤 다시 가져갈 수 있음
  assert.equal((await call('POST', '/api/toss/plugin/poll', { body: { ...dev, token } })).body.orders.length, 1);
  assert.equal((await call('POST', '/api/toss/plugin/poll', { body: { ...dev, token } })).body.orders.length, 0);
  tick(91 * 1000);
  assert.equal((await call('POST', '/api/toss/plugin/poll', { body: { ...dev, token } })).body.orders.length, 1);

  // 포스 주문 완료(남은 금액 0) → 그 포스 주문에 들어간 고도리 주문 둘 다 결제 → 방 정산
  const ev = (body) => call('POST', '/api/toss/plugin/event', { body: { ...dev, token, ...body } });
  // 113차: 열린 주문 신호는 그 포스 주문의 고도리 주문을 찾되(줄·일부 결제 확인) 정산은 안 함
  const opened = (await ev({ posOrderId: '777', orderState: 'OPENED' })).body;
  assert.equal(opened.matched, 2);
  assert.equal(opened.cancelled, 0);
  // 313차: 재고용 줄 신호 — 재고 쪽을 안 붙인 서버에선 조용히 넘어감(상태 신호는 안 건드림)
  assert.equal((await ev({ kind: 'lines', posOrderId: '777', orderState: 'OPENED', lines: [{ itemId: '1', quantity: 1, choices: [] }] })).body.stock, 'OFF');
  const done = await ev({ posOrderId: '777', orderState: 'COMPLETED', unpaid: 0 });
  assert.equal(done.body.matched, 2);
  assert.equal(done.body.settled, true);
  assert.ok(data.rooms.get('platform6/3').settledAt);
  assert.equal((await data.getOrder('platform6', 'b')).tossPos.posState, 'COMPLETED');

  // 승인 취소 → 주문 못 받음 → 다시 승인
  await call('POST', '/api/ops/toss/plugin-device', { token: 'ops', body: { merchantId: '738910', serial: 'POS1', approved: false } });
  assert.equal((await call('POST', '/api/toss/plugin/poll', { body: { ...dev, token } })).status, 403);
  await call('POST', '/api/ops/toss/plugin-device', { token: 'ops', body: { merchantId: '738910', serial: 'POS1', approved: true } });
  // 기기 지우기 → 그 열쇠는 못 씀, 다시 등록하기 전엔 새 열쇠 없음
  await call('POST', '/api/ops/toss/plugin-device', { token: 'ops', body: { merchantId: '738910', serial: 'POS1', remove: true } });
  assert.equal((await call('POST', '/api/toss/plugin/poll', { body: { ...dev, token } })).status, 403);
  const h4 = await call('POST', '/api/toss/plugin/hello', { body: { ...dev } });
  assert.equal(h4.body.deviceToken, undefined);
  assert.equal(h4.body.needCode, true);
});

test('292차 포스 플러그인 비용: 대기 주문 표시가 있을 때만 주문 조회, 없으면 1분마다 한 번(다른 서버로 들어온 주문 대비)', async () => {
  const live = { mode: 'live', listCatalogItems: async () => fakeCatalogFromMenus(MENUS), createOrder: async () => ({ id: '1' }) };
  const cat = fakeCatalogFromMenus(MENUS);
  const one = { ...ORDER, lines: ORDER.lines.slice(0, 1), price: '4000' };
  const { call, data, tick } = make({ live, orders: { a: one, b: one } });
  await call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'live', merchantId: '738910' } });
  await call('POST', '/api/toss/menu-map', { token: 'admin', body: { map: { m1: cat[0].id } } });
  await call('POST', '/api/ops/toss/config', { token: 'ops', body: { storeId: 'platform6', via: 'plugin' } });
  const dev = { merchantId: '738910', serial: 'P', version: '0.4.11' };
  const token = await linkDev(call, dev);
  let queries = 0;
  const list = data.listPluginOrders.bind(data);
  data.listPluginOrders = async (...a) => { queries++; return list(...a); };
  const poll = async () => (await call('POST', '/api/toss/plugin/poll', { body: { ...dev, token } })).body;

  // 서버가 켜진 뒤 첫 확인은 조회, 그 뒤 1분 안엔 조회 안 함
  assert.equal((await poll()).orders.length, 0);
  assert.equal(queries, 1);
  assert.equal((await poll()).pollMs, 3000);
  assert.equal(queries, 1);

  // 이 서버로 들어온 주문 → 다음 확인 때 바로 가져감
  await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'a' } });
  assert.deepEqual((await poll()).orders.map((o) => o.orderId), ['a']);
  assert.equal(queries, 2);
  // 가져갔는데 답이 없는 동안은 계속 조회(1분 30초 뒤 다시 가져갈 수 있게)
  await poll();
  assert.equal(queries, 3);
  await call('POST', '/api/toss/plugin/ack', { body: { ...dev, token, orderId: 'a', ok: true, posOrderId: '5' } });
  await poll(); // 남은 대기 주문 없음 → 표시 지움
  assert.equal(queries, 4);
  await poll();
  assert.equal(queries, 4);

  // 다른 서버(인스턴스)로 들어온 주문: 이 서버는 표시가 없어서 1분 안엔 못 봄 → 1분 뒤 안전 확인 때 가져감
  await data.setOrderToss('platform6', 'b', { state: 'queued', mode: 'plugin', queuedAt: new Date().toISOString() });
  assert.equal((await poll()).orders.length, 0);
  assert.equal(queries, 4);
  tick(61 * 1000);
  assert.deepEqual((await poll()).orders.map((o) => o.orderId), ['b']);
  assert.equal(queries, 5);

  // 매장 설정 영업 시간 밖이면 확인 간격 1분 (설정을 저장하면 이 서버는 기억을 새로)
  data.storeHours.set('platform6', { open: '13:00', close: '14:00', closedDays: [1, 2, 3, 4, 5, 6, 7] });
  assert.equal((await poll()).pollMs, 3000); // 아직 5분 기억
  await call('POST', '/api/toss/menu-map', { token: 'admin', body: { map: { m1: cat[0].id } } });
  assert.equal((await poll()).pollMs, 60000);
});

test('292차 포스 플러그인: 조회하는 사이 들어온 주문 표시는 안 지움 · 가맹점을 다른 매장으로 옮기면 예전 매장 주문을 안 가져감', async () => {
  const live = { mode: 'live', listCatalogItems: async () => fakeCatalogFromMenus(MENUS), createOrder: async () => ({ id: '1' }) };
  const cat = fakeCatalogFromMenus(MENUS);
  const one = { ...ORDER, lines: ORDER.lines.slice(0, 1), price: '4000' };
  const { call, data } = make({ live, orders: { a: one, b: one } });
  await call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'live', merchantId: '738910' } });
  await call('POST', '/api/toss/menu-map', { token: 'admin', body: { map: { m1: cat[0].id } } });
  await call('POST', '/api/ops/toss/config', { token: 'ops', body: { storeId: 'platform6', via: 'plugin' } });
  const dev = { merchantId: '738910', serial: 'P', version: '0.4.11' };
  const token = await linkDev(call, dev);
  const poll = async () => (await call('POST', '/api/toss/plugin/poll', { body: { ...dev, token } })).body;
  await poll(); // 첫 조회(비어 있음)

  // 조회가 Firestore를 기다리는 사이 이 서버로 주문이 들어옴 → 빈 결과를 받아도 표시를 지우지 않음
  const list = data.listPluginOrders.bind(data);
  let once = true;
  data.listPluginOrders = async (...a) => {
    const r = await list(...a);
    if (once) {
      once = false;
      await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'a' } });
    }
    return r;
  };
  await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'b' } }); // 표시 켜기
  await data.setOrderToss('platform6', 'b', { state: 'sent' }); // b는 다른 포스가 이미 넣음 → 조회 결과 비어 있음
  assert.equal((await poll()).orders.length, 0); // 이 조회 도중 a가 들어옴
  assert.deepEqual((await poll()).orders.map((o) => o.orderId), ['a']); // 1분 안 기다리고 바로

  // 다른 서버에서 연결을 끊음(이 서버는 5분 기억에 예전 연결이 남음) → 주문을 만들기 전에 새로 읽고 안 가져감
  data.listPluginOrders = list;
  await call('POST', '/api/toss/plugin/ack', { body: { ...dev, token, orderId: 'a', ok: true, posOrderId: '5' } });
  await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'b' } }); // b를 다시 대기로 (표시 켜짐)
  await data.setOrderToss('platform6', 'b', { state: 'queued', mode: 'plugin', queuedAt: new Date().toISOString() });
  await data.clearConfig('platform6'); // 라우트를 안 거침 = 다른 서버에서 끊은 것
  const r = await poll();
  assert.equal(r.orders.length, 0);
  assert.equal((await data.getOrder('platform6', 'b')).tossPos.state, 'queued');
});

test('포스 플러그인: 결제 없이 완료(남은 금액 있음)는 결제로 안 봄, 취소도 정산 아님', async () => {
  const live = { mode: 'live', listCatalogItems: async () => fakeCatalogFromMenus(MENUS), createOrder: async () => ({ id: '1' }) };
  const cat = fakeCatalogFromMenus(MENUS);
  const { call, data } = make({ live, orders: { a: { ...ORDER, lines: ORDER.lines.slice(0, 1), price: '4000' } } });
  await call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'live', merchantId: '738910' } });
  await call('POST', '/api/toss/menu-map', { token: 'admin', body: { map: { m1: cat[0].id } } });
  await call('POST', '/api/ops/toss/config', { token: 'ops', body: { storeId: 'platform6', via: 'plugin' } });
  const dev = { merchantId: '738910', serial: 'P', version: '0.2.0' };
  const token = await linkDev(call, dev);
  await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'a' } });
  await call('POST', '/api/toss/plugin/poll', { body: { ...dev, token } });
  await call('POST', '/api/toss/plugin/ack', { body: { ...dev, token, orderId: 'a', ok: true, posOrderId: '5' } });
  const r = await call('POST', '/api/toss/plugin/event', { body: { ...dev, token, posOrderId: '5', orderState: 'COMPLETED', unpaid: 3000 } });
  assert.equal(r.body.settled, false);
  assert.equal((await data.getOrder('platform6', 'a')).tossPos.posState, 'CANCELLED');
  assert.ok(!data.rooms.get('platform6/3').settledAt);
});

test('포스 플러그인: 포스 상품과 연결 안 된 메뉴가 있으면 가져갈 때 바로 실패(포스 SDK가 상품 ID를 요구)', async () => {
  const live = { mode: 'live', listCatalogItems: async () => fakeCatalogFromMenus(MENUS), createOrder: async () => ({ id: '1' }) };
  const { call, data } = make({ live, orders: { a: ORDER } });
  await call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'live', merchantId: '738910' } });
  await call('POST', '/api/ops/toss/config', { token: 'ops', body: { storeId: 'platform6', via: 'plugin' } });
  const dev = { merchantId: '738910', serial: 'P', version: '0.2.1' };
  const token = await linkDev(call, dev);
  await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'a' } });
  const p = await call('POST', '/api/toss/plugin/poll', { body: { ...dev, token } });
  assert.equal(p.body.orders.length, 0);
  const t = (await data.getOrder('platform6', 'a')).tossPos;
  assert.equal(t.state, 'failed');
  assert.equal(t.code, 'NOT_MAPPED');
  assert.match(t.error, /아메리카노, 감자튀김|감자튀김/);
});

test('250·251차: 포스 시리얼 등록 — 30분·한 번·그 가맹점만, 연결 안 된 매장은 못 함, 예전 방식 열쇠는 폐기', async () => {
  const live = { mode: 'live', listCatalogItems: async () => fakeCatalogFromMenus(MENUS), createOrder: async () => ({ id: '1' }) };
  const { call, data, tick } = make({ live });
  const reg = (serial, token = 'ops') => call('POST', '/api/ops/toss/plugin-serial', { token, body: { storeId: 'platform6', serial } });
  const hello = (merchantId, serial, extra = {}) => call('POST', '/api/toss/plugin/hello', { body: { merchantId, serial, version: '0.4.11', ...extra } });
  // 진짜 포스와 연결 전엔 못 함, 운영자만, 시리얼 모양 검사
  assert.equal((await reg('POS-A1')).body.error, 'NOT_LINKED');
  await call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'live', merchantId: '738910' } });
  assert.equal((await reg('POS-A1', 'admin')).status, 403);
  assert.equal((await reg('a b')).status, 400);
  assert.equal((await reg('POS-A1')).status, 200);
  // 다른 가맹점의 같은 시리얼은 못 받음
  assert.equal((await hello('999', 'POS-A1')).body.deviceToken, undefined);
  // 등록한 시리얼 → 열쇠(한 번만)
  const ok = await hello('738910', 'POS-A1');
  assert.ok(ok.body.deviceToken);
  assert.equal(ok.body.approved, true);
  assert.equal((await hello('738910', 'POS-A1')).body.deviceToken, undefined);
  // 등록 안 한 시리얼은 기기도 안 생김
  assert.equal((await hello('738910', 'POS-B2')).body.needCode, true);
  assert.deepEqual(Object.keys(await data.getPluginDevices('738910')), ['POS-A1']);
  // 30분 지나면 못 씀
  await reg('POS-C3');
  tick(31 * 60 * 1000);
  assert.match((await hello('738910', 'POS-C3')).body.deviceProblem, /30분/);
  // 다시 등록하면 연결된 기기도 지우고 새 열쇠(예전 열쇠는 못 씀)
  const oldTok = ok.body.deviceToken;
  await reg('POS-A1');
  assert.equal((await call('POST', '/api/toss/plugin/poll', { body: { merchantId: '738910', serial: 'POS-A1', token: oldTok, version: '0.4.11' } })).status, 403);
  assert.ok((await hello('738910', 'POS-A1')).body.deviceToken);
  // 예전 방식(등록 없이 받은) 열쇠는 더 못 씀 → hello에 needCode, 다시 승인도 안 됨
  await data.setPluginDevice('738910', 'OLD1', { tokenHash: require('crypto').createHash('sha256').update('oldtok').digest('hex'), approved: true });
  assert.equal((await call('POST', '/api/toss/plugin/poll', { body: { merchantId: '738910', serial: 'OLD1', token: 'oldtok', version: '0.4.9' } })).status, 403);
  const oh = await hello('738910', 'OLD1', { token: 'oldtok', version: '0.4.9' });
  assert.equal(oh.body.needCode, true);
  assert.match(oh.body.deviceProblem, /예전 방식/);
  assert.equal((await call('POST', '/api/ops/toss/plugin-device', { token: 'ops', body: { merchantId: '738910', serial: 'OLD1', approved: true } })).body.error, 'NEED_CODE');
});

test('세트 구성품 (103차): 관리자가 세트 → 구성품 저장 → 포스 플러그인이 poll 때 받음(번호가 같으면 안 보냄)', async () => {
  const live = { mode: 'live', listCatalogItems: async () => fakeCatalogFromMenus(MENUS), createOrder: async () => ({ id: '1' }) };
  const { call } = make({ live });
  await call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'live', merchantId: '738910' } });
  const dev = { merchantId: '738910', serial: 'P', version: '0.3.0' };
  const token = await linkDev(call, dev);
  const save = (map) => call('POST', '/api/toss/set-map', { token: 'admin', body: { map } });
  // 잘못된 값
  assert.equal((await save({ abc: [{ entry: '1', qty: 1 }] })).status, 400);
  assert.equal((await save({ 500: [{ entry: '500', qty: 1 }] })).status, 400);
  assert.equal((await save({ 500: [{ entry: '11', qty: 0 }] })).status, 400);
  assert.equal((await save({ 500: [{ entry: 'x', qty: 1 }] })).status, 400);
  assert.equal((await call('POST', '/api/toss/set-map', { token: 'pad3', body: { map: {} } })).status, 403);
  // 저장: 떡볶이 닭껍질 세트(500) → 떡볶이(11, 옵션 7=71) 1개 + 닭껍질튀김(12) 2개, 구성품 없는 세트는 빠짐
  const ok = await save({ 500: [{ entry: '11:7=71', qty: 1 }, { entry: '12', qty: 2 }], 501: [] });
  assert.equal(ok.status, 200);
  assert.deepEqual(Object.keys(ok.body.setMap), ['500']);
  assert.deepEqual((await call('GET', '/api/toss/status', { token: 'admin' })).body.setMap['500'][1], { entry: '12', qty: 2 });
  // 플러그인 방식이 아니어도(직원이 포스에서 직접 누른 세트) 구성표는 받음
  const p1 = await call('POST', '/api/toss/plugin/poll', { body: { ...dev, token } });
  assert.equal(p1.status, 200);
  assert.deepEqual(p1.body.sets, [{ setId: 500, parts: [{ itemId: 11, qty: 1, choices: [{ id: 71, quantity: 1 }] }, { itemId: 12, qty: 2, choices: [] }] }]);
  assert.ok(p1.body.setMapRev > 0);
  const p2 = await call('POST', '/api/toss/plugin/poll', { body: { ...dev, token, setMapRev: p1.body.setMapRev } });
  assert.equal(p2.body.sets, undefined);
  // 옵션 조건 (세트에서 [떡볶이] 로제 → 로제 떡볶이)
  assert.equal((await save({ 500: [{ entry: '12', qty: 1, when: '7' }] })).status, 400);
  const w = await save({ 500: [{ entry: '12', qty: 1 }, { entry: '13', qty: 1, when: '8=81' }, { entry: '14', qty: 1, when: '8=82' }] });
  assert.equal(w.status, 200);
  assert.deepEqual(w.body.setMap['500'][1], { entry: '13', qty: 1, when: '8=81' });
  const pw = await call('POST', '/api/toss/plugin/poll', { body: { ...dev, token, setMapRev: p1.body.setMapRev } });
  assert.deepEqual(pw.body.sets[0].parts.map((x) => x.whenChoice), [undefined, 81, 82]);
  // 284차: 조건 여러 개(모두 골랐을 때만)
  assert.equal((await save({ 500: [{ entry: '12', qty: 1, when: '8=81,x' }] })).status, 400);
  const w2 = await save({ 500: [{ entry: '12', qty: 1, when: '8=81,9=92' }] });
  assert.equal(w2.status, 200);
  const pw2 = await call('POST', '/api/toss/plugin/poll', { body: { ...dev, token, setMapRev: pw.body.setMapRev } });
  assert.deepEqual(pw2.body.sets[0].parts[0].whenChoices, [81, 92]);
  assert.equal(pw2.body.sets[0].parts[0].whenChoice, 81);
  // 비우기 → 빈 목록을 다시 보냄
  await call('POST', '/api/toss/set-map', { token: 'admin', body: { map: {} } });
  const p3 = await call('POST', '/api/toss/plugin/poll', { body: { ...dev, token, setMapRev: p1.body.setMapRev } });
  assert.deepEqual(p3.body.sets, []);
});

// 113차: 토스 포스 플러그인 3단계 — 줄만 지움·일부 결제·테이블 옮기기/합치기·연결 안 된 메뉴(기타 상품)·포스 품절 따라가기·알림
async function pluginSetup({ orders, menuMap, menus } = {}) {
  const catalog = fakeCatalogFromMenus(menus || MENUS);
  const live = { mode: 'live', listCatalogItems: async () => catalog, createOrder: async () => ({ id: '1' }) };
  const ctx = make({ live, orders, menus: menus || MENUS }); // 289차: 고도리 메뉴도 같은 목록
  const { call } = ctx;
  await call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'live', merchantId: '738910' } });
  await call('POST', '/api/toss/menu-map', { token: 'admin', body: { map: menuMap || { m1: catalog[0].id, m2: catalog[1].id } } });
  await call('POST', '/api/ops/toss/config', { token: 'ops', body: { storeId: 'platform6', via: 'plugin' } });
  const dev = { merchantId: '738910', serial: 'P', version: '0.4.0' };
  const token = await linkDev(call, dev);
  const poll = (body = {}) => call('POST', '/api/toss/plugin/poll', { body: { ...dev, token, ...body } });
  const ack = (body) => call('POST', '/api/toss/plugin/ack', { body: { ...dev, token, ...body } });
  const ev = (body) => call('POST', '/api/toss/plugin/event', { body: { ...dev, token, ...body } });
  return { ...ctx, catalog, poll, ack, ev };
}

test('113차: 포스에서 고도리 주문 줄을 모두 지우면 그 주문만 취소, 일부 결제는 방에 표시 → 다 내면 정산·표시 지움', async () => {
  const PO = { ...ORDER, lines: ORDER.lines.slice(0, 2), price: '9000' };
  const { call, data, poll, ack, ev } = await pluginSetup({ orders: { a: PO, b: { ...PO, price: '5000' } } });
  await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'a' } });
  await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'b' } });
  assert.equal((await poll()).body.orders.length, 2);
  await ack({ orderId: 'a', ok: true, posOrderId: '777', lineIds: ['L1', 'L2'] });
  await ack({ orderId: 'b', ok: true, posOrderId: '777', appended: true, lineIds: ['L3', 'L4'] });
  assert.deepEqual((await data.getOrder('platform6', 'a')).tossPos.lineIds, ['L1', 'L2']);
  // b의 줄 하나만 지움 → 남은 줄 수만 표시
  let r = (await ev({ posOrderId: '777', orderState: 'OPENED', lineIds: ['L1', 'L2', 'L3'], paid: 0, unpaid: 14000 })).body;
  assert.equal(r.partial, 1);
  assert.equal((await data.getOrder('platform6', 'b')).tossPos.linesLeft, 1);
  // a의 줄을 모두 지움 → a만 취소, 방 결제 대기에서 빠짐
  r = (await ev({ posOrderId: '777', orderState: 'OPENED', lineIds: ['L3'], paid: 0, unpaid: 5000 })).body;
  assert.equal(r.cancelled, 1);
  const ta = (await data.getOrder('platform6', 'a')).tossPos;
  assert.equal(ta.posState, 'CANCELLED');
  assert.ok(ta.posReason);
  assert.deepEqual(data.rooms.get('platform6/3').open, ['b']);
  assert.equal(data.rooms.get('platform6/3').cycle.find((e) => e.id === 'a').state, 'cancelled');
  // 일부 결제
  r = (await ev({ posOrderId: '777', orderState: 'OPENED', lineIds: ['L3'], paid: 3000, unpaid: 2000 })).body;
  assert.equal(r.partialPaid, true);
  assert.deepEqual({ ...data.rooms.get('platform6/3').posPayment, at: undefined }, { paid: 3000, unpaid: 2000, posOrderId: '777', at: undefined });
  // 다 냄 → b 결제, 정산, 일부 결제 표시 지움. 이미 줄 지움으로 취소한 a는 그대로 취소
  const done = (await ev({ posOrderId: '777', orderState: 'COMPLETED', unpaid: 0 })).body;
  assert.equal(done.settled, true);
  assert.equal(data.rooms.get('platform6/3').posPayment, null);
  assert.equal((await data.getOrder('platform6', 'a')).tossPos.posState, 'CANCELLED');
  assert.equal((await data.getOrder('platform6', 'b')).tossPos.posState, 'COMPLETED');
});

test('113차: 포스 테이블 옮기기·합치기 → 고도리 주문 테이블·포스 주문 번호를 따라감, 합친 주문이 끝나면 정산', async () => {
  const PO = { ...ORDER, lines: ORDER.lines.slice(0, 1), price: '4000' };
  const { call, data, poll, ack, ev } = await pluginSetup({ orders: { a: PO } });
  await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'a' } });
  await poll();
  await ack({ orderId: 'a', ok: true, posOrderId: '10', tableId: 1, tableTitle: '기본홀03', lineIds: ['X1'] });
  assert.equal((await ev({ kind: 'move', posOrderId: '10', toTableId: 2, toTableTitle: '기본홀05' })).body.matched, 1);
  assert.equal((await data.getOrder('platform6', 'a')).tossPos.tableTitle, '기본홀05');
  assert.equal((await ev({ kind: 'merge', fromPosOrderId: '10' })).status, 400);
  assert.equal((await ev({ kind: 'merge', fromPosOrderId: '10', toPosOrderId: '20', toTableId: 3, toTableTitle: '기본홀07' })).body.matched, 1);
  const t = (await data.getOrder('platform6', 'a')).tossPos;
  assert.equal(t.posOrderId, '20');
  assert.equal(t.mergedFrom, '10');
  assert.equal(t.lineIds, undefined); // 합치면 줄 추적은 그만둠
  // 합쳐진(없어진) 예전 포스 주문의 취소 신호는 이제 아무 주문에도 안 걸림
  assert.equal((await ev({ posOrderId: '10', orderState: 'CANCELLED' })).body.matched, 0);
  const done = (await ev({ posOrderId: '20', orderState: 'COMPLETED', unpaid: 0 })).body;
  assert.equal(done.matched, 1);
  assert.equal(done.settled, true);
});

test('114차: 자리이동·합석이면 방도 테이블을 따라감 — 원래 방은 비우고(패드 처음 화면) 결제 대기·주문 내역·주문 방 번호를 옮김', async () => {
  const PO = { ...ORDER, lines: ORDER.lines.slice(0, 1), price: '4000' };
  const { call, data, poll, ack, ev } = await pluginSetup({ orders: { a: PO, b: { ...PO, room: '#2' }, c: { ...PO, room: '#5' }, d: { ...PO, status: 'preparing' } } });
  for (const [id, pad] of [['a', 'pad3'], ['b', 'admin'], ['c', 'admin']]) {
    await call('POST', '/api/toss/send-order', { token: pad, body: { orderId: id } });
  }
  await poll();
  await ack({ orderId: 'a', ok: true, posOrderId: '30', tableTitle: '기본홀03' });
  await ack({ orderId: 'b', ok: true, posOrderId: '20', tableTitle: '기본홀02' });
  await ack({ orderId: 'c', ok: true, posOrderId: '50', tableTitle: '기본홀05' });
  // 자리이동: 3번 방(기본홀03) → 기본홀07
  const mv = (await ev({ kind: 'move', posOrderId: '30', toTableId: 7, toTableTitle: '기본홀07' })).body;
  assert.equal(mv.toRoom, 7);
  // 114차 2: 포스로 안 간 같은 방 주문(d — 준비 중)도 같이 옮김
  assert.deepEqual(mv.movedRooms, [{ from: 3, orders: 2, calls: 0, emptied: true }]);
  assert.equal((await data.getOrder('platform6', 'd')).room, '#7');
  const r3 = data.rooms.get('platform6/3');
  assert.deepEqual(r3.open, []);
  assert.deepEqual(r3.cycle, []);
  assert.ok(r3.settledAt); // 3번 방 패드 → 처음 화면
  assert.equal(r3.movedTo, 7);
  assert.deepEqual(data.rooms.get('platform6/7').open, ['a']);
  assert.equal(data.rooms.get('platform6/7').cycle[0].id, 'a');
  assert.equal((await data.getOrder('platform6', 'a')).room, '#7');
  // 합석: 5번 방 주문을 2번 방 주문에 합침 → 합친 주문이 있던 2번 방으로
  const mg = (await ev({ kind: 'merge', fromPosOrderId: '50', toPosOrderId: '20', toTableId: 2, toTableTitle: '기본홀02' })).body;
  assert.equal(mg.toRoom, 2);
  assert.deepEqual(data.rooms.get('platform6/2').open.sort(), ['b', 'c']);
  assert.ok(data.rooms.get('platform6/5').settledAt);
  // 합친 주문 결제 → 2번 방 정산(두 주문 다 결제)
  const done = (await ev({ posOrderId: '20', orderState: 'COMPLETED', unpaid: 0 })).body;
  assert.equal(done.matched, 2);
  assert.equal(done.settled, true);
  // 카운터처럼 방 번호를 모르는 테이블로 옮기면 방은 그대로
  const cnt = (await ev({ kind: 'move', posOrderId: '30', toTableId: 99, toTableTitle: '카운터' })).body;
  assert.equal(cnt.toRoom, null);
  assert.equal((await data.getOrder('platform6', 'a')).room, '#7');
});

test('113차: 연결 안 된 메뉴 — 기타 상품을 정하면 그 상품 줄(값 0)+메모로, 안 정하면 예전처럼 실패', async () => {
  const { call, data, catalog, poll } = await pluginSetup({ orders: { a: ORDER, b: ORDER } });
  // 기타 상품 없음 → 쿠키 때문에 실패
  await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'a' } });
  assert.equal((await poll()).body.orders.length, 0);
  assert.equal((await data.getOrder('platform6', 'a')).tossPos.code, 'NOT_MAPPED');
  // 기타 상품 정하기 (라면 상품을 기타로 씀 — 시험용)
  assert.equal((await call('POST', '/api/toss/etc-item', { token: 'admin', body: { itemId: 'x' } })).status, 400);
  assert.equal((await call('POST', '/api/toss/etc-item', { token: 'pad3', body: { itemId: '1' } })).status, 403);
  const etc = catalog[2];
  assert.equal((await call('POST', '/api/toss/etc-item', { token: 'admin', body: { itemId: etc.id } })).status, 200);
  assert.equal((await call('GET', '/api/toss/status', { token: 'admin' })).body.etcItemId, String(etc.id));
  await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'b' } });
  const p = (await poll()).body.orders;
  assert.equal(p.length, 1);
  const cookie = p[0].lineItems[2];
  assert.equal(String(cookie.item.id), String(Number.isSafeInteger(Number(etc.id)) ? Number(etc.id) : etc.id));
  assert.equal(cookie.chargePrice.value, 0);
  assert.equal(cookie.memo, '쿠키 2500원');
  assert.ok(p[0].warnings.some((w) => /쿠키/.test(w) && /2500원/.test(w)));
  // 지우기
  assert.equal((await call('POST', '/api/toss/etc-item', { token: 'admin', body: { itemId: null } })).body.etcItemId, null);
});

test('113차: 포스 품절 → 고도리 메뉴 posSoldOut (1분마다, 바뀐 것만), 플러그인 알림 저장', async () => {
  const menus = MENUS.map((m) => ({ ...m, optionGroups: [...m.optionGroups] }));
  const { call, data, poll, tick, catalog } = await pluginSetup({ menus });
  // 라면(m3) 포스 상품은 품절 — m3를 그 상품에 연결
  await call('POST', '/api/toss/menu-map', { token: 'admin', body: { map: { m3: catalog[2].id } } });
  tick(61 * 1000);
  await poll({ notes: ['세트 구성품 줄이 남았어요', ''] });
  const m3 = (await data.listMenus('platform6')).find((m) => m.id === 'm3');
  assert.equal(m3.posSoldOut, true);
  assert.deepEqual((await call('GET', '/api/toss/status', { token: 'admin' })).body.posSoldOutMenus, ['m3']);
  const notes = (await call('GET', '/api/ops/toss/plugins', { token: 'ops' })).body.plugins[0].notes;
  assert.deepEqual(notes.map((n) => n.text), ['세트 구성품 줄이 남았어요']);
  // 포스에서 다시 판매 → 1분 뒤 풀림
  catalog[2].state = 'ON_SALE';
  await poll();
  assert.equal((await data.listMenus('platform6')).find((m) => m.id === 'm3').posSoldOut, true); // 1분 안 지남
  tick(61 * 1000);
  await poll();
  assert.equal((await data.listMenus('platform6')).find((m) => m.id === 'm3').posSoldOut, false);
});

test('120차·250차: 코드 없는 기기는 아무리 많아도 기기가 안 생김, 연결 안 된 가맹점 신호는 10분 60번', async () => {
  const { call, data } = await pluginSetup(); // 738910에 연결된 기기 P 1대
  const hello = (merchantId, serial) => call('POST', '/api/toss/plugin/hello', { body: { merchantId, serial, version: '0.4.0' } });
  for (let i = 1; i <= 6; i++) assert.equal((await hello('738910', `S${i}`)).body.needCode, true);
  assert.deepEqual(Object.keys(await data.getPluginDevices('738910')), ['P']);
  // 연결 안 된 가맹점: 전체 10분 60번
  let last;
  for (let i = 0; i < 61; i++) last = await hello(String(100000 + i), 'X');
  assert.equal(last.status, 429);
});

test('120차: 포스 옵션 선택지 품절 → 고도리 posSoldOutOptions, 골라 둔 필수 선택이 품절이면 메뉴 품절', async () => {
  const menus = MENUS.map((m) => ({ ...m, optionGroups: [...m.optionGroups] }));
  const { call, data, poll, tick, catalog } = await pluginSetup({ menus });
  const ame = catalog[0];
  const temp = ame.options[0];
  // m2를 '아메리카노 + 온도 HOT 골라 둠'으로 연결 (에이드 › 자몽에이드 같은 경우)
  await call('POST', '/api/toss/menu-map', { token: 'admin', body: { map: { m1: ame.id, m2: `${ame.id}:${temp.id}=${temp.choices[0].id}` } } });
  temp.choices[1].state = 'SOLD_OUT'; // ICE 품절
  tick(61 * 1000);
  await poll();
  let m = await data.listMenus('platform6');
  assert.deepEqual(m.find((x) => x.id === 'm1').posSoldOutOptions, ['온도|ICE']);
  assert.notEqual(m.find((x) => x.id === 'm1').posSoldOut, true);
  assert.equal(m.find((x) => x.id === 'm2').posSoldOutOptions, undefined); // m2는 온도를 골라 둬서 해당 없음
  // HOT 품절 → 골라 둔 m2는 메뉴 품절, m1은 두 선택지 모두 품절
  temp.choices[0].state = 'SOLD_OUT';
  tick(61 * 1000);
  await poll();
  m = await data.listMenus('platform6');
  assert.equal(m.find((x) => x.id === 'm2').posSoldOut, true);
  assert.deepEqual(m.find((x) => x.id === 'm1').posSoldOutOptions, ['온도|HOT', '온도|ICE']);
  // 다시 판매 → 풀림
  temp.choices[0].state = 'ON_SALE';
  temp.choices[1].state = 'ON_SALE';
  tick(61 * 1000);
  await poll();
  m = await data.listMenus('platform6');
  assert.equal(m.find((x) => x.id === 'm2').posSoldOut, false);
  assert.deepEqual(m.find((x) => x.id === 'm1').posSoldOutOptions, []);
});

test('287차: 포스 품절 따라가기 끄기(꺼지면 따라온 품절 표시도 풀림) · 켜면 다시', async () => {
  const menus = MENUS.map((m) => ({ ...m, optionGroups: [...m.optionGroups] }));
  const { call, data, poll, tick, catalog } = await pluginSetup({ menus });
  await call('POST', '/api/toss/menu-map', { token: 'admin', body: { map: { m3: catalog[2].id } } });
  tick(61 * 1000);
  await poll();
  assert.equal((await data.listMenus('platform6')).find((m) => m.id === 'm3').posSoldOut, true);
  assert.equal((await call('GET', '/api/toss/status', { token: 'admin' })).body.soldOutSync, true);
  const off = await call('POST', '/api/toss/sold-out-sync', { token: 'admin', body: { on: false } });
  assert.equal(off.status, 200);
  assert.equal((await data.listMenus('platform6')).find((m) => m.id === 'm3').posSoldOut, false); // 바로 풀림
  assert.equal((await call('GET', '/api/toss/status', { token: 'admin' })).body.soldOutSync, false);
  tick(61 * 1000);
  await poll();
  assert.equal((await data.listMenus('platform6')).find((m) => m.id === 'm3').posSoldOut, false); // 꺼져 있으면 다시 안 따라감
  await call('POST', '/api/toss/sold-out-sync', { token: 'admin', body: { on: true } });
  tick(61 * 1000);
  await poll();
  assert.equal((await data.listMenus('platform6')).find((m) => m.id === 'm3').posSoldOut, true);
  assert.equal((await call('POST', '/api/toss/sold-out-sync', { token: 'pad3', body: { on: false } })).status, 403);
});

test('287차: 연결 점검 — 지운 메뉴의 연결은 자동 정리, 포스에서 사라진 상품·옵션·세트는 목록', async () => {
  const menus = [{ id: 'k1', name: '치즈 떡볶이', price: 9900, optionGroups: [{ groupName: '떡볶이', options: [{ name: '매콤', price: 0 }, { name: '로제', price: 0 }] }] }];
  const catalog = [
    { id: '700', title: '매콤 떡볶이', category: { id: 1, title: '음식' }, price: { priceValue: 7000 }, options: [{ id: '8', title: '토핑', choices: [{ id: '82', title: '치즈 추가' }] }] },
  ];
  const h = tossLinkHealth({
    menus, catalog,
    menuMap: { k1: '700:8=82', gone: '700', k2: '555' },
    optLinks: [
      { m: 'k1', g: '떡볶이', n: '로제', c: '@701:8=82' }, // 바꿀 상품이 포스에 없음
      { m: 'k1', g: '떡볶이', n: '매콤', c: '-' },
      { m: 'gone', g: 'a', n: 'b', c: '-' }, // 메뉴가 없음
      { m: 'k1', g: '떡볶이', n: '없는옵션', c: '-' }, // 옵션이 없음
    ],
    setMap: { 999: [{ entry: '700', qty: 1 }], 700: [{ entry: '888', qty: 1 }] },
  });
  assert.deepEqual(h.orphans.menuIds, ['gone', 'k2']); // 둘 다 고도리 메뉴 목록에 없음
  assert.equal(h.orphans.optLinks.length, 2);
  const kinds = h.problems.map((p) => p.kind);
  assert.deepEqual(kinds, ['opt', 'set', 'set']);
  assert.match(h.problems[0].text, /바꿔 보낼 포스 상품이 포스에서 사라졌어요/);
  // 포스 목록을 못 읽으면 포스 쪽 점검은 건너뜀(지운 메뉴 정리만)
  assert.deepEqual(tossLinkHealth({ menus, catalog: null, menuMap: { k1: '999', gone: '1' } }).problems, []);
});

test('287차: 바꿔 보낼 포스 상품이 품절이면 그 옵션 품절 (품절 스캔·옵션 키)', () => {
  const { posSoldOutScan, posSoldOutOptionKeys } = require('../src/toss');
  const cat = [
    { id: '700', title: '매콤', state: 'ON_SALE', options: [] },
    { id: '701', title: '로제', state: 'SOLD_OUT', options: [] },
  ];
  const optLinks = [{ m: 'k1', g: '떡볶이', n: '로제', c: '@701' }];
  const scan = posSoldOutScan({ k1: '700' }, cat, optLinks);
  assert.deepEqual(scan.menus, []);
  assert.deepEqual(scan.choiceSig, ['k1:@701']);
  const keys = posSoldOutOptionKeys({ id: 'k1', optionGroups: [{ groupName: '떡볶이', options: [{ name: '매콤' }, { name: '로제' }] }] }, '700', cat[0], optLinks, new Map(cat.map((i) => [i.id, i])));
  assert.deepEqual(keys, ['떡볶이|로제']);
});

test('289차: 메인 포스 상품이 품절이어도 다른 포스 상품 옵션이 있으면 메뉴는 살리고 메인으로 가는 옵션만 품절 (스캔·옵션 키)', () => {
  const { posSoldOutScan, posSoldOutOptionKeys, posSoldOutRescued } = require('../src/toss');
  const cat = [
    { id: '700', title: '매콤', state: 'SOLD_OUT', options: [] },
    { id: '701', title: '로제', state: 'ON_SALE', options: [] },
  ];
  const byId = new Map(cat.map((i) => [i.id, i]));
  const optLinks = [{ m: 'k1', g: '떡볶이', n: '로제', c: '@701' }, { m: 'k1', g: '떡볶이', n: '매콤', c: '-' }];
  const scan = posSoldOutScan({ k1: '700', k3: '700' }, cat, optLinks);
  assert.deepEqual(scan.menus, ['k3']); // 바꿔 보낼 옵션이 없는 메뉴는 그대로 품절
  assert.deepEqual(scan.partial, ['k1']);
  assert.deepEqual(scan.choiceSig, ['k1:!main']);
  const menu = { id: 'k1', optionGroups: [
    { groupName: '떡볶이', isRequired: true, options: [{ name: '매콤' }, { name: '로제' }, { name: '기본' }] },
    { groupName: '추가', options: [{ name: '계란' }] }, // 다른 상품 옵션이 없는 그룹은 건드리지 않음
  ] };
  assert.deepEqual(posSoldOutOptionKeys(menu, '700', cat[0], optLinks, byId), ['떡볶이|매콤', '떡볶이|기본']);
  assert.equal(posSoldOutRescued(menu, optLinks, byId), true);
  // 필수 그룹이 아니면 안 고르고 담을 수 있어 살리지 않음
  assert.equal(posSoldOutRescued({ ...menu, optionGroups: [{ ...menu.optionGroups[0], isRequired: false }] }, optLinks, byId), false);
  // 바꿔 보낼 상품이 포스에서 사라졌으면 살리지 않음 (검사관 2번)
  const gone = [{ m: 'k1', g: '떡볶이', n: '로제', c: '@999' }];
  assert.deepEqual(posSoldOutScan({ k1: '700' }, cat, gone).menus, ['k1']);
  assert.equal(posSoldOutRescued(menu, gone, byId), false);
  // 바꿔 보낼 상품까지 품절이면 메뉴 품절
  cat[1].state = 'SOLD_OUT';
  assert.deepEqual(posSoldOutScan({ k1: '700' }, cat, optLinks).menus, ['k1']);
});

test('289차: 품절 따라가기 — 메인 상품 품절 → 필수 그룹의 다른 포스 상품 옵션으로 메뉴 살림, 필수 아니면 메뉴 품절', async () => {
  const g = (req) => [{ groupName: '떡볶이', isRequired: req, options: [{ name: '매콤', price: 0 }, { name: '로제', price: 0 }] }];
  const menus = [
    { id: 'k1', name: '치즈 떡볶이', price: 9900, category: '음식', optionGroups: g(true) },
    { id: 'k2', name: '반반 떡볶이', price: 9900, category: '음식', optionGroups: g(false) },
    { id: 'r1', name: '로제 떡볶이', price: 9900, category: '음식', optionGroups: [] },
  ];
  const { call, data, poll, tick, catalog } = await pluginSetup({ menus });
  const [main, , rose] = catalog;
  await call('POST', '/api/toss/menu-map', { token: 'admin', body: { map: { k1: main.id, k2: main.id, r1: rose.id } } });
  const link = (m) => [{ m, g: '떡볶이', n: '로제', c: `@${rose.id}` }, { m, g: '떡볶이', n: '매콤', c: '-' }];
  assert.equal((await call('POST', '/api/toss/opt-links', { token: 'admin', body: { links: [...link('k1'), ...link('k2')] } })).status, 200);
  main.state = 'SOLD_OUT';
  tick(61 * 1000);
  await poll();
  let m = await data.listMenus('platform6');
  assert.notEqual(m.find((x) => x.id === 'k1').posSoldOut, true);
  assert.deepEqual(m.find((x) => x.id === 'k1').posSoldOutOptions, ['떡볶이|매콤']);
  assert.equal(m.find((x) => x.id === 'k2').posSoldOut, true);
  // 1분 뒤 그대로면 결정 유지 — 메뉴를 다시 읽지 않음(비용)
  const listMenus = data.listMenus;
  let reads = 0;
  data.listMenus = async (...a) => { reads += 1; return listMenus.apply(data, a); };
  tick(61 * 1000);
  await poll();
  data.listMenus = listMenus;
  assert.equal(reads, 0);
  m = await data.listMenus('platform6');
  assert.notEqual(m.find((x) => x.id === 'k1').posSoldOut, true);
  assert.equal(m.find((x) => x.id === 'k2').posSoldOut, true);
  // 메인 품절 중 '다른 상품' 연결을 매콤으로 옮기면 → 다음 확인 때 품절 옵션도 로제로 바뀜 (검사관 1번)
  await call('POST', '/api/toss/opt-links', { token: 'admin', body: { links: [{ m: 'k1', g: '떡볶이', n: '매콤', c: `@${rose.id}` }, ...link('k2')] } });
  tick(1000);
  await poll();
  m = await data.listMenus('platform6');
  assert.deepEqual(m.find((x) => x.id === 'k1').posSoldOutOptions, ['떡볶이|로제']);
  assert.notEqual(m.find((x) => x.id === 'k1').posSoldOut, true);
  await call('POST', '/api/toss/opt-links', { token: 'admin', body: { links: [...link('k1'), ...link('k2')] } });
  tick(61 * 1000);
  await poll();
  assert.deepEqual((await data.listMenus('platform6')).find((x) => x.id === 'k1').posSoldOutOptions, ['떡볶이|매콤']);
  // 품절 따라가기 끄면 살린 메뉴의 옵션 품절도 풀림, 켜면 다시
  await call('POST', '/api/toss/sold-out-sync', { token: 'admin', body: { on: false } });
  m = await data.listMenus('platform6');
  assert.deepEqual(m.find((x) => x.id === 'k1').posSoldOutOptions, []);
  assert.equal(m.find((x) => x.id === 'k2').posSoldOut, false);
  await call('POST', '/api/toss/sold-out-sync', { token: 'admin', body: { on: true } });
  tick(61 * 1000);
  await poll();
  m = await data.listMenus('platform6');
  assert.deepEqual(m.find((x) => x.id === 'k1').posSoldOutOptions, ['떡볶이|매콤']);
  assert.equal(m.find((x) => x.id === 'k2').posSoldOut, true);
  // 로제까지 품절 → k1도 메뉴 품절
  rose.state = 'SOLD_OUT';
  tick(61 * 1000);
  await poll();
  m = await data.listMenus('platform6');
  assert.equal(m.find((x) => x.id === 'k1').posSoldOut, true);
  // 둘 다 다시 판매 → 모두 풀림
  main.state = 'ON_SALE';
  rose.state = 'ON_SALE';
  tick(61 * 1000);
  await poll();
  m = await data.listMenus('platform6');
  assert.equal(m.find((x) => x.id === 'k1').posSoldOut, false);
  assert.equal(m.find((x) => x.id === 'k2').posSoldOut, false);
  assert.deepEqual(m.find((x) => x.id === 'k1').posSoldOutOptions, []);
});

test('289차: 업그레이드 첫 확인 — 예전 방식으로 메뉴 전체 품절이던 메뉴가 풀리고 메인으로 가는 옵션만 품절', async () => {
  const menus = [
    { id: 'k1', name: '치즈 떡볶이', price: 9900, category: '음식', optionGroups: [{ groupName: '떡볶이', isRequired: true, options: [{ name: '매콤', price: 0 }, { name: '로제', price: 0 }] }] },
    { id: 'r1', name: '로제 떡볶이', price: 9900, category: '음식', optionGroups: [] },
  ];
  const { call, data, poll, tick, catalog } = await pluginSetup({ menus });
  const [main, rose] = catalog;
  await call('POST', '/api/toss/menu-map', { token: 'admin', body: { map: { k1: main.id, r1: rose.id } } });
  await call('POST', '/api/toss/opt-links', { token: 'admin', body: { links: [{ m: 'k1', g: '떡볶이', n: '로제', c: `@${rose.id}` }] } });
  main.state = 'SOLD_OUT';
  // 287차 서버가 남긴 상태: 메뉴 전체 품절, 선택지 기억엔 '!main' 없음
  await data.setMenusPosSoldOut('platform6', { k1: true });
  await data.patchConfig('platform6', { posSoldOutMenus: ['k1'], posSoldOutChoices: [] });
  tick(61 * 1000);
  await poll();
  const k1 = (await data.listMenus('platform6')).find((x) => x.id === 'k1');
  assert.equal(k1.posSoldOut, false);
  assert.deepEqual(k1.posSoldOutOptions, ['떡볶이|매콤']);
});

test('290차: 포스로 보내지 못한 주문 지우기 — 목록에서만 빠지고 주문은 남음, 관리자만', async () => {
  const { call, data } = make({ orders: { a: { ...ORDER, tossPos: { state: 'failed', error: '품절' } }, b: { ...ORDER, tossPos: { state: 'sent' } } } });
  await call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'fake' } });
  assert.equal((await call('GET', '/api/toss/status', { token: 'admin' })).body.failed.length, 1);
  assert.equal((await call('POST', '/api/toss/dismiss-failed', { token: 'pad3', body: { orderId: 'a' } })).status, 403);
  assert.equal((await call('POST', '/api/toss/dismiss-failed', { token: 'admin', body: { orderId: 'a/b' } })).status, 400);
  assert.equal((await call('POST', '/api/toss/dismiss-failed', { token: 'admin', body: { orderId: 'zz' } })).status, 404);
  assert.equal((await call('POST', '/api/toss/dismiss-failed', { token: 'admin', body: { orderId: 'b' } })).status, 409); // 보낸 주문은 못 지움
  const r = await call('POST', '/api/toss/dismiss-failed', { token: 'admin', body: { orderId: 'a' } });
  assert.equal(r.status, 200);
  assert.equal((await call('GET', '/api/toss/status', { token: 'admin' })).body.failed.length, 0);
  const a = await data.getOrder('platform6', 'a');
  assert.equal(a.tossPos.state, 'dismissed');
  assert.equal(a.tossPos.error, '품절'); // 이유는 기록에 남김
  assert.ok(a.tossPos.dismissedAt);
  assert.equal((await call('POST', '/api/toss/dismiss-failed', { token: 'admin', body: { orderId: 'a' } })).status, 409);
  // 지운 주문은 다른 기기에서 '다시 보내기'를 눌러도 포스로 안 감 (이중 입력 막기)
  const again = await call('POST', '/api/toss/send-order', { token: 'admin', body: { orderId: 'a' } });
  assert.equal(again.body.ok, false);
  assert.equal(again.body.already, true);
  assert.equal((await data.getOrder('platform6', 'a')).tossPos.state, 'dismissed');
});

test('290차: 포스 플러그인 매장 — 지운 주문은 다시 보내기를 눌러도 대기열에 안 들어감', async () => {
  const { call, data, poll } = await pluginSetup({ orders: { a: { ...ORDER, tossPos: { state: 'failed', mode: 'plugin', error: 'x' } } } });
  assert.equal((await call('POST', '/api/toss/dismiss-failed', { token: 'admin', body: { orderId: 'a' } })).status, 200);
  const r = await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'a' } });
  assert.equal(r.body.ok, false);
  assert.equal((await data.getOrder('platform6', 'a')).tossPos.state, 'dismissed');
  assert.equal(((await poll()).body.orders || []).length, 0);
});

test('방 결제 대기 비우기 (102차): 운영자만, 남은 방 목록 → 비우면 open·cycle 비고 정산 표시는 없음', async () => {
  const { call, data } = make({ orders: { a: ORDER, b: { ...ORDER, room: '#4' } } });
  await call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'fake' } });
  await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'a' } });
  await call('POST', '/api/toss/send-order', { token: 'pad4', body: { orderId: 'b' } });
  assert.equal((await call('GET', '/api/ops/toss/rooms', { token: 'admin', query: { storeId: 'platform6' } })).status, 403);
  const list = await call('GET', '/api/ops/toss/rooms', { token: 'ops', query: { storeId: 'platform6' } });
  assert.deepEqual(list.body.rooms.map((r) => [r.room, r.open]), [[3, 1], [4, 1]]);
  assert.equal(list.body.rooms[0].orders[0].id, 'a');
  assert.equal((await call('POST', '/api/ops/toss/room-clear', { token: 'ops', body: { storeId: 'platform6', room: 'x' } })).status, 400);
  const c = await call('POST', '/api/ops/toss/room-clear', { token: 'ops', body: { storeId: 'platform6', room: 3 } });
  assert.equal(c.body.cleared, 1);
  const r3 = data.rooms.get('platform6/3');
  assert.deepEqual(r3.open, []);
  assert.deepEqual(r3.cycle, []);
  assert.ok(!r3.settledAt);
  const after = await call('GET', '/api/ops/toss/rooms', { token: 'ops', query: { storeId: 'platform6' } });
  assert.deepEqual(after.body.rooms.map((r) => r.room), [4]);
});

test('웹훅 비밀값이 없으면 503', async () => {
  const { call } = make({ webhookSecret: '' });
  assert.equal((await call('POST', '/api/toss/webhook', { body: {}, rawBody: Buffer.from('{}') })).status, 503);
});

test('114차 2: 단체손님 — 묶인 테이블의 방들을 roomStatus.group에 (표시만), 풀면 지움', async () => {
  const { call, data } = await pluginSetup({ orders: {} });
  const dev = { merchantId: '738910', serial: 'P', version: '0.4.1' };
  const hello = (tables) => call('POST', '/api/toss/plugin/hello', { body: { ...dev, tables } });
  const T = (id, title, groupId) => ({ id, hallId: 1, title, ...(groupId != null ? { groupId } : {}) });
  await hello([T(1, '기본홀01'), T(2, '기본홀02', 9), T(3, '기본홀03', 9), T(4, '카운터', 8), T(5, '기본홀05', 8)]);
  assert.deepEqual(data.rooms.get('platform6/2').group, { id: 9, rooms: [2, 3] });
  // 115차: 토스 묶음 색도 같이 (바뀌면 다시 씀)
  await hello([T(1, '기본홀01'), { ...T(2, '기본홀02', 9), groupColor: '#E05297' }, { ...T(3, '기본홀03', 9), groupColor: '#E05297' }, T(4, '카운터', 8), T(5, '기본홀05', 8)]);
  assert.deepEqual(data.rooms.get('platform6/3').group, { id: 9, rooms: [2, 3], color: '#E05297' });
  await hello([T(1, '기본홀01'), T(2, '기본홀02', 9), T(3, '기본홀03', 9), T(4, '카운터', 8), T(5, '기본홀05', 8)]);
  assert.deepEqual(data.rooms.get('platform6/3').group, { id: 9, rooms: [2, 3] });
  // 카운터 + 5번: 방 번호를 아는 건 5번뿐이어도 묶음 표시
  assert.deepEqual(data.rooms.get('platform6/5').group, { id: 8, rooms: [5] });
  assert.equal(data.rooms.get('platform6/1'), undefined);
  // 풂 → 지움
  await hello([T(1, '기본홀01'), T(2, '기본홀02'), T(3, '기본홀03'), T(4, '카운터'), T(5, '기본홀05')]);
  assert.equal(data.rooms.get('platform6/2').group, null);
  assert.equal(data.rooms.get('platform6/5').group, null);
});

test('115차: 합석해서 포스가 줄 ID를 새로 만들어도 취소로 보지 않음(금액 그대로) · 줄 수가 줄면 예전처럼 취소', async () => {
  const PO = { ...ORDER, lines: ORDER.lines.slice(0, 1), price: '3500' };
  const { call, data, poll, ack, ev } = await pluginSetup({ orders: { a: { ...PO, room: '#1' }, b: { ...PO, room: '#2' } } });
  for (const id of ['a', 'b']) await call('POST', '/api/toss/send-order', { token: 'admin', body: { orderId: id } });
  await poll();
  await ack({ orderId: 'a', ok: true, posOrderId: '10', tableTitle: '기본홀01', lineIds: ['L1'] });
  await ack({ orderId: 'b', ok: true, posOrderId: '20', tableTitle: '기본홀02', lineIds: ['L2'] });
  await ev({ posOrderId: '10', orderState: 'OPENED', paid: 0, unpaid: 3500, lineIds: ['L1'] });
  await ev({ posOrderId: '20', orderState: 'OPENED', paid: 0, unpaid: 3500, lineIds: ['L2'] });
  // 1번을 2번에 합석 → 포스가 합친 주문 줄을 새 ID로
  await ev({ kind: 'merge', fromPosOrderId: '10', toPosOrderId: '20', toTableId: 2, toTableTitle: '기본홀02' });
  const r = (await ev({ posOrderId: '20', orderState: 'OPENED', paid: 0, unpaid: 7000, lineIds: ['N1', 'N2'] })).body;
  assert.equal(r.cancelled, 0);
  assert.deepEqual(data.rooms.get('platform6/2').open.sort(), ['a', 'b']);
  assert.equal((await data.getOrder('platform6', 'b')).tossPos.lineIds, undefined); // 줄 추적은 그만둠
  assert.notEqual((await data.getOrder('platform6', 'a')).tossPos.posState, 'CANCELLED');
  const done = (await ev({ posOrderId: '20', orderState: 'COMPLETED', unpaid: 0 })).body;
  assert.equal(done.settled, true);
});

test('115차: 1번·2번 손님 자리 맞교환 — 각자 주문이 서로 바뀐 방으로, 두 방 패드 모두 처음 화면 · 관리자 결제 대기 비우기', async () => {
  const PO = { ...ORDER, lines: ORDER.lines.slice(0, 1), price: '3500' };
  const { call, data, poll, ack, ev } = await pluginSetup({ orders: { a: { ...PO, room: '#1' }, b: { ...PO, room: '#2' } } });
  for (const id of ['a', 'b']) await call('POST', '/api/toss/send-order', { token: 'admin', body: { orderId: id } });
  await poll();
  await ack({ orderId: 'a', ok: true, posOrderId: '10', tableTitle: '기본홀01' });
  await ack({ orderId: 'b', ok: true, posOrderId: '20', tableTitle: '기본홀02' });
  const m1 = (await ev({ kind: 'move', posOrderId: '10', toTableId: 2, toTableTitle: '기본홀02' })).body;
  assert.deepEqual(m1.movedRooms, [{ from: 1, orders: 1, calls: 0, emptied: true }]);
  const m2 = (await ev({ kind: 'move', posOrderId: '20', toTableId: 1, toTableTitle: '기본홀01' })).body;
  assert.deepEqual(m2.movedRooms, [{ from: 2, orders: 1, calls: 0, emptied: false }]);
  assert.equal((await data.getOrder('platform6', 'a')).room, '#2');
  assert.equal((await data.getOrder('platform6', 'b')).room, '#1');
  assert.deepEqual(data.rooms.get('platform6/1').open, ['b']);
  assert.deepEqual(data.rooms.get('platform6/2').open, ['a']);
  assert.ok(data.rooms.get('platform6/1').settledAt && data.rooms.get('platform6/2').settledAt); // 두 패드 처음 화면
  // 관리자 방 현황판 '결제 대기 비우기'
  assert.equal((await call('POST', '/api/toss/room-clear', { token: 'pad3', body: { room: 2 } })).status, 403);
  data.rooms.get('platform6/2').stay = { v: 1, groups: [{ at: 1, people: { g: 2 } }] }; // 384차: 입실 기록이 있는 방
  const c = await call('POST', '/api/toss/room-clear', { token: 'admin', body: { room: 2 } });
  assert.equal(c.body.cleared, 1);
  assert.equal(c.body.orders, 1); // 116차: 진행 중 주문(a)도 완료로
  assert.equal(data.rooms.get('platform6/2').stay, null); // 384차: 방 비우기는 입실 기록도 지움
  assert.deepEqual(data.rooms.get('platform6/2').open, []);
  assert.equal((await data.getOrder('platform6', 'a')).status, 'completed');
  assert.ok(data.rooms.get('platform6/2').settledAt);
});

test('117차: 포스 계산서 — 테이블별 합계를 방 번호로 (포스에서 직접 넣은 메뉴 포함), 바뀐 방만 · 없어지면 지움', async () => {
  const { data, ev } = await pluginSetup({ orders: {} });
  const r1 = (await ev({ kind: 'bills', bills: [
    { tableId: 1, tableTitle: '기본홀01', posOrderId: '10', total: 5500, paid: 0, unpaid: 5500 },
    { tableId: 2, tableTitle: '기본홀02', posOrderId: '20', total: 7500, paid: 0, unpaid: 7500 },
    { tableId: 99, tableTitle: '카운터', posOrderId: '30', total: 3000, paid: 0, unpaid: 3000 },
  ] })).body;
  assert.equal(r1.rooms, 2);
  assert.equal(data.rooms.get('platform6/2').posBill.total, 7500);
  assert.deepEqual(data.rooms.get('platform6/1').posBill.tables, ['기본홀01']);
  // 2번만 바뀜(일부 결제) → 1번은 그대로
  const r2 = (await ev({ kind: 'bills', bills: [
    { tableId: 1, tableTitle: '기본홀01', posOrderId: '10', total: 5500, paid: 0, unpaid: 5500 },
    { tableId: 2, tableTitle: '기본홀02', posOrderId: '20', total: 7500, paid: 4000, unpaid: 3500 },
  ] })).body;
  assert.equal(r2.rooms, 1);
  assert.equal(data.rooms.get('platform6/2').posBill.unpaid, 3500);
  // 123차: 손님이 옮겨 간 방(movedTo)에 포스로만 새 주문 → '옮김' 표시 지움
  data.rooms.set('platform6/1', { ...data.rooms.get('platform6/1'), movedTo: 2 });
  await ev({ kind: 'bills', bills: [
    { tableId: 1, tableTitle: '기본홀01', posOrderId: '11', total: 6000, paid: 0, unpaid: 6000 },
    { tableId: 2, tableTitle: '기본홀02', posOrderId: '20', total: 7500, paid: 4000, unpaid: 3500 },
  ] });
  assert.equal(data.rooms.get('platform6/1').movedTo, null);
  // 1번 결제 끝(테이블 비움) → 지움
  await ev({ kind: 'bills', bills: [{ tableId: 2, tableTitle: '기본홀02', posOrderId: '20', total: 7500, paid: 4000, unpaid: 3500 }] });
  assert.equal(data.rooms.get('platform6/1').posBill, null);
});

test('344차: 방 현황판 포스 메뉴 이름 — 줄 알림이 계산서보다 먼저 와도·나중에 와도 방에 이름으로, 끝나면 지움', async () => {
  const { call, data, ev, catalog } = await pluginSetup({ orders: {} });
  const [ame] = catalog; // 아메리카노(온도 옵션)
  // ① 줄 알림 먼저(방을 아직 모름) → 서버만 보는 곳에 두었다가 계산서로 이어지면 방에
  const r = await ev({ kind: 'lines', posOrderId: 'P10', orderState: 'OPENED', lines: [
    { itemId: ame.id, quantity: 1, choices: [{ id: '1', title: 'ICE' }] },
    { itemId: ame.id, quantity: 2, choices: [{ id: '1', title: 'ICE' }] }, // 같은 이름·선택지는 합침
    { itemId: '999999', quantity: 1, choices: [] }, // 포스 목록에 없는 상품 → 번호로
    { itemId: ame.id, quantity: 1, choices: [], set: true }, // 0.5.1 세트 구성품 줄 → 뺌
  ] });
  assert.equal(r.status, 200);
  assert.equal(data.rooms.get('platform6/1'), undefined);
  await ev({ kind: 'bills', bills: [{ tableId: 1, tableTitle: '기본홀01', posOrderId: 'P10', total: 9000, paid: 0, unpaid: 9000 }] });
  assert.deepEqual(data.rooms.get('platform6/1').posItems.P10, [
    { n: ame.title, q: 3, o: ['ICE'] },
    { n: '포스 상품 999999', q: 1, o: [] },
  ]);
  // ② 방을 안 뒤의 줄 알림은 바로 방에
  await ev({ kind: 'lines', posOrderId: 'P10', orderState: 'OPENED', lines: [{ itemId: ame.id, quantity: 1, choices: [] }] });
  assert.deepEqual(data.rooms.get('platform6/1').posItems.P10, [{ n: ame.title, q: 1, o: [] }]);
  // ③ 같은 방에 포스 주문이 하나 더(합석) → 둘 다
  await ev({ kind: 'lines', posOrderId: 'P11', orderState: 'OPENED', lines: [{ itemId: ame.id, quantity: 1, choices: [] }] });
  await ev({ kind: 'bills', bills: [
    { tableId: 1, tableTitle: '기본홀01', posOrderId: 'P10', total: 9000, paid: 0, unpaid: 9000 },
    { tableId: 21, tableTitle: '1번', posOrderId: 'P11', total: 3000, paid: 0, unpaid: 3000 },
  ] });
  assert.deepEqual(Object.keys(data.rooms.get('platform6/1').posItems).sort(), ['P10', 'P11']);
  assert.deepEqual(data.rooms.get('platform6/1').posBill.ids, ['P10', 'P11']); // 화면은 이 목록의 이름만
  // ④ P11이 방에서 빠짐 → 그 이름만 지움
  await ev({ kind: 'bills', bills: [{ tableId: 1, tableTitle: '기본홀01', posOrderId: 'P10', total: 9000, paid: 0, unpaid: 9000 }] });
  assert.deepEqual(Object.keys(data.rooms.get('platform6/1').posItems), ['P10']);
  // ⑤ 포스 주문 끝(완료) → 서버만 보는 곳·방에서 지움, 테이블 비우면 방 표시도 비움
  await ev({ kind: 'lines', posOrderId: 'P10', orderState: 'COMPLETED', unpaid: 0, lines: [] });
  assert.equal(data.posOrderLines.has('platform6/P10'), false);
  assert.equal(data.rooms.get('platform6/1').posItems.P10, undefined);
  await ev({ kind: 'lines', posOrderId: 'P12', orderState: 'OPENED', lines: [{ itemId: ame.id, quantity: 1, choices: [] }] });
  await ev({ kind: 'bills', bills: [{ tableId: 1, tableTitle: '기본홀01', posOrderId: 'P12', total: 3000, paid: 0, unpaid: 3000 }] });
  assert.ok(data.rooms.get('platform6/1').posItems.P12);
  await ev({ kind: 'bills', bills: [] });
  assert.equal(data.rooms.get('platform6/1').posItems, null);
  // ⑥ 방 비우기 → 표시 지움, 포스에 아직 열려 있으면 다음 계산서 신호에 이름도 다시
  await ev({ kind: 'bills', bills: [{ tableId: 1, tableTitle: '기본홀01', posOrderId: 'P12', total: 3000, paid: 0, unpaid: 3000 }] });
  assert.equal((await call('POST', '/api/toss/room-clear', { token: 'admin', body: { room: 1 } })).status, 200);
  assert.equal(data.rooms.get('platform6/1').posItems, null);
  await ev({ kind: 'bills', bills: [{ tableId: 1, tableTitle: '기본홀01', posOrderId: 'P12', total: 3000, paid: 0, unpaid: 3000 }] });
  assert.ok(data.rooms.get('platform6/1').posItems.P12);
  // 이상한 포스 주문 번호는 무시
  assert.equal((await ev({ kind: 'lines', posOrderId: 'a/b', orderState: 'OPENED', lines: [] })).status, 200);
  // 취소 신호도 지움
  await ev({ kind: 'lines', posOrderId: 'P12', orderState: 'CANCELLED', lines: [] });
  assert.equal(data.rooms.get('platform6/1').posItems.P12, undefined);
});

test('344차: 재고 쪽(onPosLines)이 있어도 stock 답은 그대로, 포스 상품 목록을 못 읽으면 번호로', async () => {
  const stores = createMemoryStores({ platform6: { name: '플랫폼6', account: {}, features: { tossPos: true } } });
  const data = createMemoryTossData({ menus: { platform6: MENUS }, orders: { platform6: {} } });
  const live = { mode: 'live', listCatalogItems: async () => { throw new Error('토스 목록 실패'); }, createOrder: async () => ({ id: '1' }) };
  let got = null;
  const toss = createTossRoutes({
    data, stores, live, webhookSecret: 'whsec', now: () => 1_800_000_000_000,
    httpError: (status, code, message) => Object.assign(new Error(message), { status, code }),
    onPosLines: async (storeId, menuMap, body) => { got = body; return { ok: true }; },
  });
  const h = createHandler({ bgg: {}, stores, verifyIdToken: fakeVerify, createToken: async () => 'x', attempts: createMemoryAttempts(), toss, now: () => 1_800_000_000_000 });
  const call = (method, path, { token, body } = {}) => h({ method, path, query: {}, body, headers: token ? { authorization: `Bearer ${token}` } : {} });
  await call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'live', merchantId: '738910' } });
  await call('POST', '/api/ops/toss/config', { token: 'ops', body: { storeId: 'platform6', via: 'plugin' } });
  const dev = { merchantId: '738910', serial: 'P', version: '0.5.0' };
  const token = await linkDev(call, dev);
  const r = await call('POST', '/api/toss/plugin/event', { body: { ...dev, token, kind: 'lines', posOrderId: 'Q1', orderState: 'OPENED', lines: [{ itemId: '42', quantity: 2, choices: [] }] } });
  assert.equal(r.body.stock, 'APPLIED');
  assert.equal(got.lines[0].itemId, '42');
  assert.deepEqual(data.posOrderLines.get('platform6/Q1'), [{ n: '포스 상품 42', q: 2, o: [] }]);
});

test('353차: 포스에 0원 메뉴만 있어도(줄이 있으면) 방 계산서를 남김 — 줄도 없으면 예전처럼 빼기', async () => {
  const { data, ev } = await pluginSetup({ orders: {} });
  await ev({ kind: 'bills', bills: [
    { tableId: 1, tableTitle: '기본홀01', posOrderId: 'Z1', total: 0, paid: 0, unpaid: 0, lines: 1 },
    { tableId: 2, tableTitle: '기본홀02', posOrderId: 'Z2', total: 0, paid: 0, unpaid: 0, lines: 0 },
  ] });
  assert.deepEqual(data.rooms.get('platform6/1').posBill.total, 0);
  assert.deepEqual(data.rooms.get('platform6/1').posBill.ids, ['Z1']);
  assert.equal(data.rooms.get('platform6/1').posBill.lines, undefined); // 줄 수는 저장 안 함
  assert.equal(data.rooms.get('platform6/2'), undefined);
  // 0원 줄을 지워 줄이 없어지면 방 비움
  await ev({ kind: 'bills', bills: [{ tableId: 1, tableTitle: '기본홀01', posOrderId: 'Z1', total: 0, paid: 0, unpaid: 0, lines: 0 }] });
  assert.equal(data.rooms.get('platform6/1').posBill, null);
});

test('252차: 방 비우기는 포스 계산서 표시도 지우고, 포스에 아직 열려 있으면 다음 계산서 신호에 다시 보임', async () => {
  const { call, data, ev } = await pluginSetup({ orders: {} });
  const bill = [{ tableId: 2, tableTitle: '기본홀02', posOrderId: '20', total: 7500, paid: 0, unpaid: 7500 }];
  await ev({ kind: 'bills', bills: bill });
  assert.equal(data.rooms.get('platform6/2').posBill.unpaid, 7500);
  assert.equal((await call('POST', '/api/toss/room-clear', { token: 'admin', body: { room: 2 } })).status, 200);
  assert.equal(data.rooms.get('platform6/2').posBill, null);
  await ev({ kind: 'bills', bills: bill }); // 포스엔 아직 열려 있음 → 같은 값이어도 다시
  assert.equal(data.rooms.get('platform6/2').posBill.unpaid, 7500);
});

test('118차: 합석 때 포스가 원래 주문 취소를 먼저 보내도 — 합치기 신호가 오면 되살려 합친 방 금액이 맞음', async () => {
  const PO = { ...ORDER, lines: ORDER.lines.slice(0, 1), price: '3500' };
  const { call, data, poll, ack, ev } = await pluginSetup({ orders: { a: { ...PO, room: '#1' }, b: { ...PO, room: '#2' } } });
  for (const id of ['a', 'b']) await call('POST', '/api/toss/send-order', { token: 'admin', body: { orderId: id } });
  await poll();
  await ack({ orderId: 'a', ok: true, posOrderId: '10', tableTitle: '기본홀01' });
  await ack({ orderId: 'b', ok: true, posOrderId: '20', tableTitle: '기본홀02' });
  // 취소가 먼저 옴 → 1번 주문 취소 처리
  await ev({ posOrderId: '10', orderState: 'CANCELLED', unpaid: 3500 });
  assert.equal(data.rooms.get('platform6/1').cycle[0].state, 'cancelled');
  // 그다음 합치기 신호 → 되살려서 2번 방으로
  const mg = (await ev({ kind: 'merge', fromPosOrderId: '10', toPosOrderId: '20', toTableId: 2, toTableTitle: '기본홀02' })).body;
  assert.equal(mg.revived, 1);
  const r2 = data.rooms.get('platform6/2');
  assert.deepEqual(r2.open.sort(), ['a', 'b']);
  assert.ok(r2.cycle.every((e) => e.state === 'open'));
  const done = (await ev({ posOrderId: '20', orderState: 'COMPLETED', unpaid: 0 })).body;
  assert.equal(done.matched, 2);
  assert.equal(done.settled, true);
  // 125차: 정산되면 서빙 완료를 안 누른 음식 주문도 완료로
  assert.equal((await data.getOrder('platform6', 'a')).status, 'completed');
  assert.equal((await data.getOrder('platform6', 'b')).status, 'completed');
});

test('125차: 관리자 패드에서 지운 주문이 결제 대기에 남아도 — 포스 테이블이 비면 빼고 방을 비움', async () => {
  const PO = { ...ORDER, lines: ORDER.lines.slice(0, 1), price: '3500' };
  const { call, data, poll, ack, ev } = await pluginSetup({ orders: { a: PO } });
  await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'a' } });
  await poll();
  await ack({ orderId: 'a', ok: true, posOrderId: '30', tableTitle: '기본홀03' });
  await ev({ kind: 'bills', bills: [{ tableId: 3, tableTitle: '기본홀03', posOrderId: '30', total: 3500, paid: 0, unpaid: 3500 }] });
  data.ordersMap.delete('platform6/a'); // 관리자 패드에서 주문 삭제
  await ev({ posOrderId: '30', orderState: 'CANCELLED', unpaid: 3500 }); // 찾을 주문이 없음
  assert.deepEqual(data.rooms.get('platform6/3').open, ['a']);
  const r = (await ev({ kind: 'bills', bills: [] })).body; // 포스 테이블 비움
  assert.equal(r.pruned, 1);
  assert.deepEqual(data.rooms.get('platform6/3').open, []);
  assert.deepEqual(data.rooms.get('platform6/3').cycle, []);
});

// 216차: 한 가맹점이 두 매장에 연결돼 있으면(테스트 포스를 platform6에서 안 끊고 test1에도 연결) 토스 연동을 켠 매장으로
test('216차: 같은 가맹점이 두 매장에 연결 — 플러그인은 토스 연동을 켠 매장 주문을 가져감', async () => {
  const catalog = fakeCatalogFromMenus(MENUS);
  const live = { mode: 'live', listCatalogItems: async () => catalog, createOrder: async () => { throw new Error('no'); } };
  // 'aaa-cafe'가 목록에서 먼저 나오고 토스 연동은 꺼짐(예전엔 이 매장으로 갔음)
  const stores = createMemoryStores({
    'aaa-cafe': { name: '먼저', account: {}, features: { tossPos: false } },
    platform6: { name: '플랫폼6', account: {}, features: { tossPos: true } },
  });
  const PORDER = { ...ORDER, lines: ORDER.lines.slice(0, 2), price: '9000' };
  const data = createMemoryTossData({ menus: { platform6: MENUS, 'aaa-cafe': MENUS }, orders: { platform6: { a: PORDER } } });
  const toss = createTossRoutes({
    data, stores, live, webhookSecret: 'whsec', now: () => 1_800_000_000_000,
    httpError: (status, code, message) => Object.assign(new Error(message), { status, code }),
  });
  const h = createHandler({ bgg: {}, stores, verifyIdToken: fakeVerify, createToken: async () => 'x', attempts: createMemoryAttempts(), toss, now: () => 1_800_000_000_000 });
  const call = (method, path, { token, body } = {}) =>
    h({ method, path, query: {}, body, headers: token ? { authorization: `Bearer ${token}` } : {} });
  for (const storeId of ['aaa-cafe', 'platform6']) {
    assert.equal((await call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId, mode: 'live', merchantId: '738910' } })).status, 200);
    assert.equal((await call('POST', '/api/ops/toss/config', { token: 'ops', body: { storeId, via: 'plugin' } })).status, 200);
  }
  await call('POST', '/api/toss/menu-map', { token: 'admin', body: { map: { m1: catalog[0].id, m2: catalog[1].id } } });
  assert.equal((await call('POST', '/api/toss/send-order', { token: 'pad3', body: { orderId: 'a' } })).body.tossPos.state, 'queued');
  const dev = { merchantId: 738910, serial: 'POS1', version: '0.4.9' };
  const token = await linkDev(call, dev);
  const hi = await call('POST', '/api/toss/plugin/hello', { body: { ...dev, token } });
  assert.equal(hi.body.linkedStore, 'platform6');
  const p = await call('POST', '/api/toss/plugin/poll', { body: { ...dev, token } });
  assert.equal(p.status, 200, JSON.stringify(p.body));
  assert.deepEqual(p.body.orders.map((o) => o.orderId), ['a']);
});


test('271차 주차: 포스 테이블이 비면(퇴실) 그 방 차 10분 뒤 자동 출차 · 다시 열리면 취소 · 방 비우기도 퇴실', async () => {
  const { call, data, ev, now, tick } = await pluginSetup({ orders: {} });
  const before = now() - 60 * 60 * 1000;
  data.parked.set('platform6/c1', { room: 2, out: false, inAtMs: before });
  data.parked.set('platform6/c2', { room: 3, out: false, inAtMs: before });
  data.parked.set('platform6/c3', { room: 2, out: true, inAtMs: before }); // 이미 출차
  data.parked.set('test1/c4', { room: 2, out: false, inAtMs: before }); // 다른 매장
  const b2 = { tableId: 2, tableTitle: '기본홀02', posOrderId: '20', total: 7500, paid: 0, unpaid: 7500 };
  const b3 = { tableId: 3, tableTitle: '기본홀03', posOrderId: '30', total: 3500, paid: 0, unpaid: 3500 };
  await ev({ kind: 'bills', bills: [b2, b3] });
  assert.equal(data.parked.get('platform6/c1').autoOutAtMs, undefined);
  // 2번 방 결제 끝 → 2번 방 차만
  const r = (await ev({ kind: 'bills', bills: [b3] })).body;
  assert.equal(r.parkedLeft, 1);
  const c1 = data.parked.get('platform6/c1');
  assert.equal(c1.autoOutBy, 'pos');
  assert.equal(c1.autoOutAtMs, now() + 10 * 60 * 1000);
  assert.equal(data.parked.get('platform6/c2').autoOutAtMs, undefined);
  assert.equal(data.parked.get('platform6/c3').autoOutAtMs, undefined);
  assert.equal(data.parked.get('test1/c4').autoOutAtMs, undefined);
  // 1분 뒤 2번 테이블이 다시 열림(신호가 잠깐 비었음) → 취소
  tick(60 * 1000);
  await ev({ kind: 'bills', bills: [b2, b3] });
  assert.equal(data.parked.get('platform6/c1').autoOutAtMs, undefined);
  // 다시 퇴실 → 5분 뒤 다음 손님이 같은 방에 앉음 → 앞 차는 그대로 자동 출차
  await ev({ kind: 'bills', bills: [b3] });
  const at2 = data.parked.get('platform6/c1').autoOutAtMs;
  assert.ok(at2);
  tick(5 * 60 * 1000);
  await ev({ kind: 'bills', bills: [b2, b3] });
  assert.equal(data.parked.get('platform6/c1').autoOutAtMs, at2);
  // 관리자 방 비우기(3번) → 'clear'로 걸림, 포스에 아직 열려 다시 보여도 취소 안 함
  assert.equal((await call('POST', '/api/toss/room-clear', { token: 'admin', body: { room: 3 } })).status, 200);
  assert.equal(data.parked.get('platform6/c2').autoOutBy, 'clear');
  await ev({ kind: 'bills', bills: [b2, b3] });
  assert.equal(data.parked.get('platform6/c2').autoOutBy, 'clear');
  // 퇴실 뒤에 등록한 차는 안 걸림
  data.parked.set('platform6/c5', { room: 2, out: false, inAtMs: now() + 60 * 1000 });
  await ev({ kind: 'bills', bills: [b3] });
  assert.equal(data.parked.get('platform6/c5').autoOutAtMs, undefined);
  assert.ok(data.parked.get('platform6/c1').autoOutAtMs);
});

// ── 356차: 관리자 웹 '주문 기록' 포스 계산서 (토스 Open API 주문 목록) ──
test('356차: 토스 클라이언트 주문 목록 — 커서로 이어 읽고 from·to를 넘김', async () => {
  const calls = [];
  const replies = [
    { items: [{ id: '1' }, { id: '2' }], cursor: 'c2' },
    { items: [{ id: '3' }], cursor: null },
  ];
  const fetchImpl = async (url) => {
    calls.push(url);
    return { status: 200, ok: true, headers: { get: () => null }, text: async () => JSON.stringify({ resultType: 'SUCCESS', success: replies.shift() }) };
  };
  const c = createTossClient({ accessKey: 'ak', secretKey: 'sk', fetchImpl, sleep: async () => {} });
  const r = await c.listOrders(42, { from: '2026-12-12T15:00:00.000Z', to: '2026-12-13T15:00:00.000Z' });
  assert.deepEqual(r.orders.map((o) => o.id), ['1', '2', '3']);
  assert.equal(r.more, false);
  const u0 = new URL(calls[0]);
  assert.equal(u0.pathname, '/api-public/openapi/v1/merchants/42/order/orders/by-cursor');
  assert.equal(u0.searchParams.get('from'), '2026-12-12T15:00:00.000Z');
  assert.equal(u0.searchParams.get('size'), '100');
  assert.equal(u0.searchParams.get('cursor'), null);
  assert.equal(new URL(calls[1]).searchParams.get('cursor'), 'c2');
  // 쪽수 한도를 넘으면 more
  const many = createTossClient({ accessKey: 'a', secretKey: 's', sleep: async () => {},
    fetchImpl: async () => ({ status: 200, ok: true, headers: { get: () => null }, text: async () => JSON.stringify({ resultType: 'SUCCESS', success: { items: [{ id: 'x' }], cursor: 'n' } }) }) });
  const r2 = await many.listOrders(1, { maxPages: 2 });
  assert.equal(r2.orders.length, 2);
  assert.equal(r2.more, true);
});

test('356차: 주문 기록 포스 계산서 — 관리자만, 기간 검사, 화면용 모양, 30초 기억', async () => {
  const { posOrderView } = require('../src/toss-routes');
  let listCalls = 0;
  const live = {
    mode: 'live',
    listCatalogItems: async () => [],
    listOrders: async (mid, { from, to }) => {
      listCalls++;
      assert.equal(mid, '738910');
      assert.ok(from < to);
      return {
        more: false,
        orders: [
          {
            id: '777', orderState: 'COMPLETED', orderKey: 'pos-abc', orderNumber: '12', source: 'POS',
            createdAt: '2026-12-12T10:00:00Z', completedAt: '2026-12-12T11:30:00Z',
            chargePrice: { listPrice: 19000, discountAmount: 1000, totalAmount: 18000 },
            lineItems: [
              { item: { title: '게임 이용 요금' }, itemPrice: { priceValue: 4000 }, quantity: 3, optionChoices: [] },
              { item: { title: '아메리카노' }, itemPrice: { priceValue: 3500 }, quantity: 2,
                optionChoices: [{ title: 'ICE', priceValue: 0, quantity: 1 }, { title: '샷 추가', priceValue: 500, quantity: 2 }] },
            ],
          },
          { id: '778', orderState: 'CANCELLED', orderKey: 'godori-platform6-o9', source: 'PLUGIN_123', cancelledAt: '2026-12-12T12:00:00Z',
            chargePrice: { totalAmount: 0 }, lineItems: [] },
        ],
      };
    },
  };
  const m = make({ live });
  await m.call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'live', merchantId: '738910' } });
  const query = { from: '2026-12-11T15:00:00.000Z', to: '2026-12-12T15:00:00.000Z' };
  assert.equal((await m.call('GET', '/api/toss/pos-orders', { token: 'pad3', query })).status, 403);
  assert.equal((await m.call('GET', '/api/toss/pos-orders', { token: 'admin', query: { from: 'x', to: query.to } })).status, 400);
  assert.equal((await m.call('GET', '/api/toss/pos-orders', { token: 'admin', query: { from: '2026-11-01T00:00:00Z', to: query.to } })).status, 400); // 362차: 32일 넘음
  const r = await m.call('GET', '/api/toss/pos-orders', { token: 'admin', query });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.equal(r.body.orders.length, 2);
  const a = r.body.orders[0];
  assert.equal(a.total, 18000);
  assert.equal(a.discount, 1000);
  assert.equal(a.godori, false);
  assert.equal(a.at, '2026-12-12T11:30:00Z');
  assert.deepEqual(a.lines[0], { name: '게임 이용 요금', qty: 3, options: [], amount: 12000 });
  assert.deepEqual(a.lines[1], { name: '아메리카노', qty: 2, options: ['ICE', '샷 추가×2'], amount: 9000 }); // (3500 + 500×2) × 2
  assert.equal(r.body.orders[1].godori, true);
  assert.equal(r.body.orders[1].at, '2026-12-12T12:00:00Z');
  // 30초 안 같은 기간은 토스를 다시 안 부름
  await m.call('GET', '/api/toss/pos-orders', { token: 'admin', query });
  assert.equal(listCalls, 1);
  m.tick(31 * 1000);
  await m.call('GET', '/api/toss/pos-orders', { token: 'admin', query });
  assert.equal(listCalls, 2);
  // 모양이 조금 달라도({value}) 죽지 않음
  assert.equal(posOrderView({ id: 1, lineItems: [{ quantity: { value: 2 }, itemPrice: { priceValue: 100 } }] }).lines[0].amount, 200);
});

test('356차: 주문 기록 포스 계산서 — 토스 연동 안 한 매장·가짜 포스', async () => {
  const off = make({ tossOn: false });
  const query = { from: '2026-12-11T15:00:00.000Z', to: '2026-12-12T15:00:00.000Z' };
  assert.equal((await off.call('GET', '/api/toss/pos-orders', { token: 'admin', query })).body.error, 'TOSS_OFF');
  const f = make();
  await f.call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'fake' } });
  const r = await f.call('GET', '/api/toss/pos-orders', { token: 'admin', query });
  assert.equal(r.status, 200);
  assert.equal(r.body.mode, 'fake');
  assert.deepEqual(r.body.orders, []);
});

test('357차: 주문 기록 포스 계산서 칸 — 토스 POS 탭에서 끄면 토스를 안 부름', async () => {
  let listCalls = 0;
  const live = { mode: 'live', listCatalogItems: async () => [], listOrders: async () => { listCalls++; return { orders: [], more: false }; } };
  const m = make({ live });
  await m.call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'live', merchantId: '738910' } });
  assert.equal((await m.call('GET', '/api/toss/status', { token: 'admin' })).body.posLog, true); // 기본 켜짐
  assert.equal((await m.call('POST', '/api/toss/pos-log', { token: 'pad3', body: { on: false } })).status, 403);
  const off = await m.call('POST', '/api/toss/pos-log', { token: 'admin', body: { on: false } });
  assert.equal(off.body.posLog, false);
  assert.equal((await m.call('GET', '/api/toss/status', { token: 'admin' })).body.posLog, false);
  const query = { from: '2026-12-11T15:00:00.000Z', to: '2026-12-12T15:00:00.000Z' };
  const r = await m.call('GET', '/api/toss/pos-orders', { token: 'admin', query });
  assert.equal(r.body.off, true);
  assert.equal(listCalls, 0);
  await m.call('POST', '/api/toss/pos-log', { token: 'admin', body: { on: true } });
  const r2 = await m.call('GET', '/api/toss/pos-orders', { token: 'admin', query });
  assert.equal(r2.body.off, undefined);
  assert.equal(listCalls, 1);
});

test('358차: 운영자가 토스 연동을 끄면 포스 품절 표시·방 포스 흔적이 지워짐 (처음부터 꺼진 매장·다른 기능 변경은 건드리지 않음)', async () => {
  const menus = MENUS.map((m) => ({ ...m, optionGroups: [...m.optionGroups] }));
  const { call, data, poll, tick, catalog } = await pluginSetup({ menus });
  await call('POST', '/api/toss/menu-map', { token: 'admin', body: { map: { m3: catalog[2].id } } });
  tick(61 * 1000);
  await poll();
  assert.equal((await data.listMenus('platform6')).find((m) => m.id === 'm3').posSoldOut, true);
  await data.openRoomOrder('platform6', 3, 'a');
  await data.setRoomBills('platform6', { 3: { total: 9000, paid: 0, unpaid: 9000 } });
  assert.equal((await data.listRooms('platform6')).find((r) => String(r.room) === '3').open.length, 1);
  // 다른 기능만 바꾸면 그대로
  await call('POST', '/api/ops/store-features', { token: 'ops', body: { storeId: 'platform6', stock: true } });
  assert.equal((await data.listMenus('platform6')).find((m) => m.id === 'm3').posSoldOut, true);
  // 토스 끄기 → 정리
  const r = await call('POST', '/api/ops/store-features', { token: 'ops', body: { storeId: 'platform6', tossPos: false } });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.equal(r.body.tossCleanup.soldOut >= 1, true);
  assert.equal((await data.listMenus('platform6')).find((m) => m.id === 'm3').posSoldOut, false);
  const room = (await data.listRooms('platform6')).find((x) => String(x.room) === '3');
  assert.deepEqual(room.open || [], []);
  assert.equal(room.posBill == null, true);
  // 이미 꺼진 매장을 다시 꺼도 정리 없음
  const again = await call('POST', '/api/ops/store-features', { token: 'ops', body: { storeId: 'platform6', tossPos: false } });
  assert.equal(again.body.tossCleanup, undefined);
});

test('360차: 연결 점검(/api/toss/health) — 60초 기억, ?fresh=1·연결 저장·다른 매장은 새로, 결과는 같음', async () => {
  const { call, data, tick, catalog } = await pluginSetup();
  let reads = 0;
  const orig = data.listMenus;
  data.listMenus = async (...a) => { reads++; return orig.apply(data, a); };
  const h1 = await call('GET', '/api/toss/health', { token: 'admin' });
  assert.equal(h1.status, 200, JSON.stringify(h1.body));
  assert.equal(reads, 1);
  const h2 = await call('GET', '/api/toss/health', { token: 'admin' });
  assert.equal(reads, 1); // 기억한 결과
  assert.deepEqual(h2.body, h1.body);
  await call('GET', '/api/toss/health', { token: 'admin', query: { fresh: '1' } });
  assert.equal(reads, 2); // 새로 점검
  await call('GET', '/api/toss/health', { token: 'admin' });
  assert.equal(reads, 2);
  await call('POST', '/api/toss/menu-map', { token: 'admin', body: { map: { m1: catalog[0].id } } }); // 연결을 바꾸면 기억 비움
  await call('GET', '/api/toss/health', { token: 'admin' });
  assert.equal(reads, 3);
  tick(61 * 1000); // 60초 지나면 새로
  await call('GET', '/api/toss/health', { token: 'admin' });
  assert.equal(reads, 4);
  // 꺼진 매장은 기억과 상관없이 거절
  const off = make({ tossOn: false });
  assert.equal((await off.call('GET', '/api/toss/health', { token: 'admin' })).body.error, 'TOSS_OFF');
});

test('362차: 주문 기록 CSV — 31일까지 받고, 긴 기간은 더 많이(최대 50쪽) 읽음', async () => {
  const seen = [];
  const live = { mode: 'live', listCatalogItems: async () => [], listOrders: async (mid, o) => { seen.push(o); return { orders: [], more: false }; } };
  const m = make({ live });
  await m.call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'live', merchantId: '738910' } });
  const r = await m.call('GET', '/api/toss/pos-orders', { token: 'admin', query: { from: '2026-11-11T15:00:00.000Z', to: '2026-12-12T15:00:00.000Z' } });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.equal(seen[0].maxPages, 50);
  await m.call('GET', '/api/toss/pos-orders', { token: 'admin', query: { from: '2026-12-11T15:00:00.000Z', to: '2026-12-12T15:00:00.000Z' } });
  assert.equal(seen[1].maxPages, 10);
});

test('377차: 퇴실 시간 요금 주문(posLines) — 플러그인이 메뉴 연결 없이 포스 상품 그대로 가져감 · stayPos 매장 판단', async () => {
  const catalog = fakeCatalogFromMenus(MENUS);
  const live = { mode: 'live', listCatalogItems: async () => catalog, createOrder: async () => ({ id: '1' }) };
  const item = catalog[0];
  const opt = item.options[0];
  const STAY = {
    kind: 'stay', room: '#4', price: '7200', items: ['이용 요금 (2명)'], status: 'completed', lines: [],
    posLines: [{ itemId: item.id, qty: 2, label: '일반 1시간 30분 × 2', optionId: opt.id, choiceId: opt.choices[0].id }],
    tossPos: { state: 'queued', mode: 'plugin', queuedAt: '2026-12-14T06:00:00.000Z' },
  };
  const BAD = { ...STAY, posLines: [{ itemId: '999999', qty: 1, label: '없는 상품' }] };
  const { call, data } = make({ live, orders: { s1: STAY, s2: BAD } });
  await call('POST', '/api/ops/toss/link', { token: 'ops', body: { storeId: 'platform6', mode: 'live', merchantId: '738910' } });
  await call('POST', '/api/ops/toss/config', { token: 'ops', body: { storeId: 'platform6', via: 'plugin' } });
  const dev = { merchantId: 738910, serial: 'POS1', version: '0.5.0' };
  const token = await linkDev(call, dev);
  const p = await call('POST', '/api/toss/plugin/poll', { body: { ...dev, token } });
  assert.deepEqual(p.body.orders.map((o) => o.orderId), ['s1']);
  const o = p.body.orders[0];
  assert.equal(o.room, 4);
  assert.equal(o.orderKey, 'godori-platform6-s1');
  assert.equal(o.lineItems.length, 1);
  assert.equal(String(o.lineItems[0].item.id), String(item.id));
  assert.equal(o.lineItems[0].quantity.value, 2);
  assert.equal(String(o.lineItems[0].optionChoices[0].id), String(opt.choices[0].id));
  const bad = (await data.getOrder('platform6', 's2')).tossPos;
  assert.equal(bad.state, 'failed');
  assert.equal(bad.code, 'NOT_MAPPED');

  // stayPos: 플러그인 매장 → plugin + 상품 목록 / 연동 안 함 → manual
  const stores = createMemoryStores({ platform6: { name: '플랫폼6', account: {}, features: { tossPos: true } }, off: { name: '끔', account: {}, features: { tossPos: false } } });
  const tdata = createMemoryTossData({ menus: { platform6: MENUS }, orders: {} });
  const toss = createTossRoutes({ data: tdata, stores, live, httpError: (status, code, message) => Object.assign(new Error(message), { status, code }) });
  assert.equal((await toss.stayPos('off')).mode, 'manual');
  assert.equal((await toss.stayPos('platform6')).mode, 'manual'); // 아직 연결 전
  await tdata.patchConfig('platform6', { merchantId: '738910', mode: 'live', via: 'plugin' });
  const sp = await toss.stayPos('platform6');
  assert.equal(sp.mode, 'plugin');
  assert.ok(sp.catalogById.has(String(item.id)));
  await tdata.patchConfig('platform6', { via: 'api' });
  assert.match((await toss.stayPos('platform6')).reason, /플러그인/);
});

test('377차: 방 통째로 옮기면 입실 기록도 같이 (옮겨 갈 방에 입실 기록이 있으면 그대로 둠 — 맞교환)', () => {
  const { moveRoom } = require('../src/toss-data');
  const stay = { v: 5, startedAt: 1000, groups: [{ id: 'a', at: 1000, people: { g: 2 } }] };
  const r = moveRoom({ open: [], cycle: [], stay }, { open: [] }, null, '2026-12-14T05:00:00Z', 3, { resetFrom: true });
  assert.equal(r.fromUpdate.stay, null);
  assert.deepEqual(r.toUpdate.stay.groups, stay.groups);
  assert.equal(r.toUpdate.stay.v, 6);
  const t = { v: 9, startedAt: 500, groups: [{ id: 'b', at: 500, people: { g: 1 } }] };
  const m = moveRoom({ open: [], cycle: [], stay }, { open: [], stay: t }, null, '2026-12-14T05:00:00Z', 3, { resetFrom: true });
  assert.equal(m.toUpdate.stay, undefined);
  assert.equal(m.fromUpdate.stay, undefined);
  assert.equal(m.stayKept, true);
  // 골라서 옮기기(resetFrom 없음)는 입실 기록 그대로
  const p = moveRoom({ open: [], cycle: [], stay }, { open: [] }, [], '2026-12-14T05:00:00Z', 3);
  assert.equal(p.toUpdate.stay, undefined);
});

test('428차: 포스에서 다 결제해 테이블이 비면 퇴실 안 누른 입실 기록도 정리 (자리 이동은 빼고) · 할인은 양수로', async () => {
  const { data, ev } = await pluginSetup({ orders: {} });
  await ev({ kind: 'bills', bills: [
    { tableId: 1, tableTitle: '기본홀01', posOrderId: '10', total: 9600, paid: 0, unpaid: 9600 },
    { tableId: 2, tableTitle: '기본홀02', posOrderId: '20', total: 4800, paid: 0, unpaid: 4800 },
  ] });
  const stay = { v: 3, startedAt: 1, groups: [{ id: 'g', at: 1, people: { n: 2 } }] };
  data.rooms.set('platform6/1', { ...data.rooms.get('platform6/1'), stay });
  data.rooms.set('platform6/2', { ...data.rooms.get('platform6/2'), stay });
  // 2번 손님이 3번으로 자리 이동(같은 포스 주문 20) + 1번은 포스에서 다 결제
  const r = (await ev({ kind: 'bills', bills: [{ tableId: 3, tableTitle: '기본홀03', posOrderId: '20', total: 4800, paid: 0, unpaid: 4800 }] })).body;
  assert.equal(r.staysClosed, 1);
  assert.equal(data.rooms.get('platform6/1').stay, null);
  assert.equal(data.rooms.get('platform6/1').stayLast.closedBy, 'pos');
  assert.ok(data.rooms.get('platform6/2').stay); // 자리 이동은 그대로 (이동 신호가 옮김)
  assert.equal(data.rooms.get('platform6/1').stayLast.stay.v, 3); // 되살리기용으로 통째로 남김
  // 검사: 방금 입실(10분 안 — 선불) · 한꺼번에 여러 방이 비면 정리 안 함
  await ev({ kind: 'bills', bills: [
    { tableId: 4, tableTitle: '기본홀04', posOrderId: '40', total: 8000, paid: 0, unpaid: 8000 },
    { tableId: 5, tableTitle: '기본홀05', posOrderId: '50', total: 8000, paid: 0, unpaid: 8000 },
    { tableId: 6, tableTitle: '기본홀06', posOrderId: '60', total: 8000, paid: 0, unpaid: 8000 },
  ] });
  data.rooms.set('platform6/4', { ...data.rooms.get('platform6/4'), stay: { v: 1, groups: [{ id: 'x', at: 9e15, people: { n: 1 } }] } });
  data.rooms.set('platform6/5', { ...data.rooms.get('platform6/5'), stay });
  data.rooms.set('platform6/6', { ...data.rooms.get('platform6/6'), stay });
  const r2 = (await ev({ kind: 'bills', bills: [{ tableId: 6, tableTitle: '기본홀06', posOrderId: '60', total: 8000, paid: 0, unpaid: 8000 }] })).body;
  assert.equal(r2.staysClosed, 1); // 5번만 (4번은 방금 입실 — 시험 시계보다 뒤)
  assert.ok(data.rooms.get('platform6/4').stay);
  assert.equal(data.rooms.get('platform6/5').stay, null);
  const r3 = (await ev({ kind: 'bills', bills: [] })).body; // 6번 하나만 비면 정리됨
  assert.equal(r3.staysClosed, 1);
  // 할인: 토스는 discountAmount를 음수로 줌
  const { posOrderView } = require('../src/toss-routes');
  if (posOrderView) assert.equal(posOrderView({ id: '1', chargePrice: { listPrice: 3500, discountAmount: -300, totalAmount: 3200 } }).discount, 300);
});

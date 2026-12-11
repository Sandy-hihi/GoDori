// 334차 주문 화면 시험 — 순수 함수(장바구니·옵션·주문 본문·메뉴 바뀜 맞추기·조회 주기) + 가짜 서버로 화면 흐름
import test from 'node:test';
import assert from 'node:assert/strict';
import { JSDOM } from 'jsdom';
import { createServer } from 'vite';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import {
  menuSections, initPicks, togglePick, picksValid, unitPrice, addToCart, setQty, cartCount, cartTotal, orderBody, reconcileCart,
  cartKey, sessionUsable, keyFromSearch, pollDelay, won, menuName, categoryName,
  videoQualities, sizeMb, subtitleTracks, chapterText, clockText, isPopular, orderClock,
} from '../src/lib.js';
import { T } from '../src/i18n.js';

const LATTE = {
  id: 'm2', name: '라떼', category: '커피', price: 4500, tr: { en: 'Latte' },
  groups: [
    { name: '사이즈', required: true, max: 1, tr: { en: 'Size' }, options: [{ name: 'R', price: 0, isDefault: true }, { name: 'L', price: 500, tr: { en: 'Large' } }, { name: 'XL', price: 900, soldOut: true }] },
    { name: '토핑', max: 2, options: [{ name: '샷', price: 500 }, { name: '시럽', price: 300 }, { name: '휘핑', price: 700 }] },
  ],
};
const AMERI = { id: 'm1', name: '아메리카노', category: '커피', price: 3000 };
const PIZZA = { id: 'm3', name: '피자', category: '음식', price: 9000, soldOut: true };
const MENU = { schema: 1, categories: [{ name: '커피', tr: { en: 'Coffee' } }, { name: '음식' }, { name: '빈카테고리' }], items: [PIZZA, AMERI, LATTE] };

test('메뉴 구역: 카테고리 순서 · 품절은 뒤로 · 빈 카테고리 제외 · 번역은 이름만 바뀜', () => {
  const s = menuSections(MENU);
  assert.deepEqual(s.map((x) => x.cat.name), ['커피', '음식']);
  assert.deepEqual(s[0].items.map((i) => i.id), ['m1', 'm2']);
  assert.equal(menuName(LATTE, 'en'), 'Latte');
  assert.equal(menuName(LATTE, 'ja'), '라떼'); // 번역이 없으면 원래 이름
  assert.equal(categoryName(MENU.categories[0], 'en'), 'Coffee');
  assert.equal(won(12000, 'ko'), '12,000원');
  assert.equal(won(12000, 'en'), '₩12,000');
});

test('옵션: 기본값 · 1개 선택은 바꿔 선택 · 최대 개수 · 필수 · 가격 합', () => {
  let p = initPicks(LATTE);
  assert.deepEqual(p, [['R'], []]);
  assert.ok(picksValid(LATTE, p));
  p = togglePick(LATTE, p, 0, 'L');
  assert.deepEqual(p[0], ['L']); // 라디오처럼 바뀜
  p = togglePick(LATTE, p, 1, '샷');
  p = togglePick(LATTE, p, 1, '시럽');
  const same = togglePick(LATTE, p, 1, '휘핑'); // 최대 2개
  assert.deepEqual(same[1], ['샷', '시럽']);
  assert.equal(unitPrice(LATTE, p), 4500 + 500 + 500 + 300);
  p = togglePick(LATTE, p, 0, 'L'); // 같은 걸 다시 누르면 해제 → 필수라 통과 못 함
  assert.ok(!picksValid(LATTE, p));
  assert.deepEqual(initPicks({ id: 'x', price: 1, groups: [{ name: 'g', max: 1, options: [{ name: 'a', isDefault: true, soldOut: true }] }] }), [[]]); // 품절 기본값은 안 고름
});

test('장바구니: 같은 메뉴·같은 옵션은 합침 · 개수 바꾸기·빼기 · 합계 · 99개 상한', () => {
  let c = addToCart([], AMERI, [], 1);
  c = addToCart(c, AMERI, [], 2);
  assert.equal(c.length, 1);
  assert.equal(c[0].qty, 3);
  c = addToCart(c, LATTE, [['R'], []], 1);
  c = addToCart(c, LATTE, [['L'], ['샷']], 2); // 옵션이 다르면 다른 줄
  assert.equal(c.length, 3);
  assert.equal(cartCount(c), 6);
  assert.equal(cartTotal(c), 3000 * 3 + 4500 + (4500 + 500 + 500) * 2);
  assert.equal(cartKey(LATTE, [['샷', '시럽'], []]), cartKey(LATTE, [['시럽', '샷'], []])); // 고른 순서 무관
  c = setQty(c, c[0].key, 0);
  assert.equal(c.length, 2);
  assert.equal(addToCart([], AMERI, [], 99).concat().length, 1);
  assert.equal(addToCart(addToCart([], AMERI, [], 98), AMERI, [], 5)[0].qty, 99);
});

test('주문 본문: 메뉴 ID·개수·옵션 이름(원래 글자)만 — 가격·번역 이름은 안 보냄', () => {
  const c = addToCart(addToCart([], LATTE, [['L'], ['샷']], 2), AMERI, [], 1);
  const b = orderBody(c, '  얼음 적게  ');
  assert.deepEqual(b, {
    lines: [
      { menuId: 'm2', quantity: 2, options: [{ group: '사이즈', name: 'L' }, { group: '토핑', name: '샷' }] },
      { menuId: 'm1', quantity: 1, options: [] },
    ],
    notes: '얼음 적게',
  });
  const json = JSON.stringify(b);
  assert.ok(!json.includes('4500') && !json.includes('Latte') && !json.includes('price'));
  assert.equal(orderBody(c, 'x'.repeat(400)).notes.length, 300);
});

test('메뉴가 바뀐 뒤 장바구니 맞추기: 사라진·품절·옵션 품절 줄은 빼고 나머지는 새 메뉴로', () => {
  const cart = addToCart(addToCart(addToCart([], AMERI, [], 1), LATTE, [['L'], ['샷']], 1), PIZZA, [], 1);
  const fresh = {
    categories: MENU.categories,
    items: [
      { ...AMERI, price: 3500 }, // 가격 바뀜 → 새 가격으로
      { ...LATTE, groups: [{ ...LATTE.groups[0], options: [{ name: 'R', price: 0 }, { name: 'L', price: 500, soldOut: true }] }, LATTE.groups[1]] }, // 선택한 L이 품절
      { ...PIZZA, soldOut: false },
    ],
  };
  const r = reconcileCart(cart, fresh);
  assert.equal(r.removed, 1);
  assert.deepEqual(r.cart.map((l) => l.item.id), ['m1', 'm3']);
  assert.equal(cartTotal(r.cart), 3500 + 9000);
  assert.equal(reconcileCart(cart, { items: [] }).removed, 3);
});

test('세션·QR 키·조회 주기', () => {
  const now = 1_000_000;
  assert.ok(sessionUsable({ token: 'g1.p6.abc', expiresAt: now + 3 * 60 * 1000 }, now));
  assert.ok(!sessionUsable({ token: 'g1.p6.abc', expiresAt: now + 30 * 1000 }, now)); // 곧 끝나면 새로
  assert.ok(!sessionUsable({ token: 'bad', expiresAt: now + 1e9 }, now));
  assert.ok(!sessionUsable(null, now));
  assert.equal(keyFromSearch('?k=AbCdEf123_-x'), 'AbCdEf123_-x');
  assert.equal(keyFromSearch('?k=짧'), null);
  assert.equal(keyFromSearch(''), null);
  assert.equal(pollDelay([], 0), null);
  assert.equal(pollDelay([{ status: 'awaiting' }], 1000), 5000);
  assert.equal(pollDelay([{ status: 'awaiting' }], 3 * 60 * 1000), 8000);
  assert.equal(pollDelay([{ status: 'preparing' }, { status: 'ready' }], 0), 30000);
  assert.equal(pollDelay([{ status: 'awaiting' }], 16 * 60 * 1000), null); // 15분 뒤엔 멈춤
  assert.equal(pollDelay([{ status: 'ready' }, { status: 'rejected' }, { status: 'expired' }, { status: 'completed' }], 0), null); // 끝난 주문뿐이면 멈춤
});

test('번역: 4개 언어가 같은 글자 칸을 가짐 (주문 화면)', () => {
  const keys = Object.keys(T.ko);
  for (const l of ['en', 'zh', 'ja']) {
    assert.deepEqual(keys.filter((k) => !(k in T[l])), [], l);
    assert.deepEqual(Object.keys(T.ko.err).filter((k) => !(k in T[l].err)), [], `${l} err`);
    assert.deepEqual(Object.keys(T.ko.st).filter((k) => !(k in T[l].st)), [], `${l} st`);
  }
});

// ── 화면 흐름 (가짜 서버) ──
const CATALOG = { schema: 1, store: 'p6', name: '플랫폼6', builtAt: 1, hours: null, difficulty: [], genres: { items: [], translations: {} }, games: [{ id: 'a', title: '스플렌더', players: '2~4인', time: '30분', genres: [] }] };

async function boot(path, handlers) {
  const dom = new JSDOM('<!doctype html><div id="app"></div>', { url: `https://x.web.app${path}`, pretendToBeVisual: true });
  const w = dom.window;
  const set = (k, v) => Object.defineProperty(globalThis, k, { value: v, configurable: true, writable: true });
  for (const k of ['window', 'document', 'location', 'history', 'localStorage', 'HTMLElement', 'Node', 'Event', 'MouseEvent', 'KeyboardEvent']) set(k, w[k]);
  set('navigator', w.navigator);
  w.localStorage.setItem('godori.lang', 'ko');
  set('requestAnimationFrame', w.requestAnimationFrame.bind(w));
  set('cancelAnimationFrame', w.cancelAnimationFrame.bind(w));
  const calls = [];
  set('fetch', async (url, init) => {
    const path = String(url).split('?')[0];
    const body = init && init.body ? JSON.parse(init.body) : null;
    calls.push({ path, body, auth: init && init.headers && init.headers.Authorization });
    const h = handlers[path];
    if (!h) return { ok: false, status: 404, json: async () => ({ error: 'NOT_FOUND' }) };
    const r = await h(body, init);
    return { ok: !r.error, status: r.status || (r.error ? 400 : 200), json: async () => r };
  });
  const vite = await createServer({ server: { middlewareMode: true }, appType: 'custom', logLevel: 'silent', optimizeDeps: { noDiscovery: true }, cacheDir: join(tmpdir(), `godori-vite-${process.pid}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`) });
  const { App } = await vite.ssrLoadModule('/src/app.jsx');
  const { render, h } = await import('preact');
  render(h(App, {}), w.document.getElementById('app'));
  const tick = (ms = 60) => new Promise((r) => setTimeout(r, ms));
  const click = async (el) => { el.click(); await tick(150); };
  // 느린 PC에서도 되게: 고정 시간 대신 조건이 될 때까지(최대 15초) 기다림
  const until = async (fn, what = '') => {
    for (let i = 0; i < 300; i++) { let v = false; try { v = fn(); } catch (_) { /* 아직 */ } if (v) return v; await tick(50); }
    throw new Error(`기다리다 시간 초과: ${what || fn}`);
  };
  // 닫을 때 화면을 내려서 주문 상태 조회 타이머(5초 간격)가 남아 시험이 안 끝나는 일이 없게 함
  const close = async () => { render(null, w.document.getElementById('app')); await tick(20); await vite.close(); };
  return { w, calls, tick, click, until, close, $: (s) => w.document.querySelector(s), $$: (s) => [...w.document.querySelectorAll(s)] };
}

function server(extra = {}) {
  const state = { orders: [], placed: [] };
  return {
    state,
    handlers: {
      '/api/guest/meta': async () => ({ ok: true, enabled: true, order: true, name: '플랫폼6', v: 'v1', catalog: '/api/guest/catalog?s=p6&v=v1', menu: '/api/guest/menu?s=p6&v=m1', menuV: 'm1' }),
      '/api/guest/catalog': async () => CATALOG,
      '/api/guest/menu': async () => MENU,
      '/api/guest/enter': async () => ({ ok: true, token: 'g1.p6.sid1', sid: 'sid1', table: 7, mode: 'approveAll', expiresAt: Date.now() + 4 * 3600 * 1000, awaitMinutes: 10, maxAmount: 100000 }),
      '/api/guest/orders': async () => ({ ok: true, orders: state.orders, expiresAt: 0, table: 7 }),
      '/api/guest/order': async (body) => { state.placed.push(body); state.orders = [{ orderId: 'o1', status: 'awaiting', price: 3000, items: ['아메리카노 x 1'], notes: '', time: '15시 07분', at: 1, expireAt: Date.now() + 600000 }]; return { ok: true, orderId: 'o1', status: 'awaiting', price: 3000 }; },
      ...extra,
    },
  };
}

test('화면: QR로 들어오면 입장 → 메뉴 → 담기 → 장바구니(테이블 번호 크게) → 주문 → 내 주문에 확인 대기', async () => {
  const sv = server();
  const s = await boot('/t/p6/7?k=KEY12345678', sv.handlers);
  try {
    await s.until(() => s.$('.menu') && /아메리카노/.test(s.$('.menu').textContent), '메뉴 표시');
    const paths = s.calls.map((c) => c.path);
    assert.ok(paths.includes('/api/guest/enter'));
    assert.deepEqual(s.calls.find((c) => c.path === '/api/guest/enter').body, { storeId: 'p6', table: 7, k: 'KEY12345678' });
    assert.match(s.$('header').textContent, /7번 테이블/);
    assert.equal(s.$$('.tab').length, 3);
    assert.ok(s.$$('.cat h2').some((h) => /커피/.test(h.textContent)));
    assert.match(s.$('.menu').textContent, /아메리카노/);
    assert.match(s.$('.menu').textContent, /피자/);
    assert.ok(s.$('.mcard.out')); // 품절 표시

    // 옵션 없는 메뉴도 줄을 누르면 시트에서 담음(341차: + 버튼 없앰)
    assert.equal(s.$('.plus'), null);
    await s.click(s.$$('.mmain')[0]);
    await s.until(() => s.$('.sheet'), '시트');
    await s.click(s.$('.sheet .btn.primary'));
    await s.until(() => s.$('.cartbar') && /1개 · 3,000원/.test(s.$('.cartbar').textContent), '장바구니 바 1개');
    // 옵션 있는 메뉴(라떼) → 시트에서 필수 옵션 확인 후 담기
    const latte = s.$$('.mmain').find((b) => /라떼/.test(b.textContent));
    await s.click(latte);
    await s.until(() => s.$('.sheet'), '옵션 시트');
    assert.match(s.$('.sheet').textContent, /사이즈/);
    assert.match(s.$('.sheet').textContent, /필수/);
    assert.match(s.$('.sheet').textContent, /품절/); // XL 품절 옵션
    assert.ok(s.$$('.sheet input').find((i) => i.disabled)); // 품절 옵션은 못 고름
    await s.click(s.$('.sheet .btn.primary'));
    await s.until(() => s.$('.cartbar') && /2개 · 7,500원/.test(s.$('.cartbar').textContent), '장바구니 바 2개');

    await s.click(s.$('.cartbar'));
    await s.until(() => s.$('.tablebig'), '장바구니 시트');
    assert.match(s.$('.tablebig').textContent, /7번 테이블로 주문해요/);
    assert.match(s.$('.sheet').textContent, /결제는 나갈 때 계산대에서/);
    // 라떼 줄 빼기: 라떼 줄의 − 버튼
    await s.click(s.$$('.clines li')[1].querySelector('.stepper button'));
    await s.until(() => s.$$('.clines li').length === 1, '라떼 줄 빠짐');
    s.$('textarea').value = '얼음 적게';
    s.$('textarea').dispatchEvent(new s.w.Event('input', { bubbles: true }));
    await s.tick();
    await s.click(s.$('.foot .btn.primary'));
    await s.until(() => s.$('.orders') && /직원이 확인하는 중이에요/.test(s.$('.orders').textContent), '내 주문 표시');
    assert.deepEqual(sv.state.placed[0], { lines: [{ menuId: 'm1', quantity: 1, options: [] }], notes: '얼음 적게' });
    assert.equal(s.calls.find((c) => c.path === '/api/guest/order').auth, 'Bearer g1.p6.sid1');
    assert.match(s.$('.tab.on').textContent, /내 주문/);
    assert.match(s.$('.orders').textContent, /직원이 확인하는 중이에요/);
    assert.match(s.$('.orders').textContent, /아메리카노 x 1/);
    assert.equal(s.$('.cartbar'), null);
  } catch (e) {
    // 느린 PC·윈도우에서 실패하면 바로 원인이 보이게 화면 상태를 같이 찍음
    console.error('[첫 화면 시험 실패]', e && e.stack ? e.stack : e);
    console.error('[호출 기록]', JSON.stringify(s.calls.map((c) => c.path)));
    console.error('[화면]', s.w.document.body.innerHTML.slice(0, 1500));
    throw e;
  } finally { await s.close(); }
});

test('화면: 서버가 거절하면 안내 글자(언어별) — 품절이면 메뉴를 새로 받고 장바구니에서 뺌 · QR 없이 들어오면 게임 목록만', async () => {
  const sv = server();
  let fresh = false;
  sv.handlers['/api/guest/order'] = async () => ({ error: 'SOLD_OUT', status: 409, message: '품절' });
  sv.handlers['/api/guest/menu-refresh'] = async () => { fresh = true; return { ok: true, menuV: 'm2', menu: '/api/guest/menu?s=p6&v=m2' }; };
  sv.handlers['/api/guest/menu'] = async (b, init) => (fresh ? { ...MENU, items: MENU.items.map((i) => (i.id === 'm1' ? { ...i, soldOut: true } : i)) } : MENU);
  const s = await boot('/t/p6/7?k=KEY12345678', sv.handlers);
  try {
    await s.until(() => s.$('.mmain'), '메뉴 표시');
    await s.click(s.$$('.mmain')[0]);
    await s.until(() => s.$('.sheet'), '시트');
    await s.click(s.$('.sheet .btn.primary'));
    await s.until(() => s.$('.cartbar'), '장바구니 바');
    await s.click(s.$('.cartbar'));
    await s.click(s.$('.foot .btn.primary'));
    await s.until(() => fresh && s.$('.banner.warn') && s.$('.mcard.out') && !s.$('.cartbar'), '품절 처리');
    assert.ok(fresh);
    assert.match(s.$('.banner.warn').textContent, /품절된 메뉴가 있어요|메뉴를 새로 불러왔어요|일부를 장바구니에서 뺐어요/);
    assert.ok(s.$('.mcard.out')); // 아메리카노도 품절로 바뀜
    assert.equal(s.$('.cartbar'), null); // 품절된 줄은 빠져서 장바구니가 비어 있음
  } finally { await s.close(); }

  const none = await boot('/t/p6/7', sv.handlers); // k 없음
  try {
    await none.until(() => none.$('.banner') && none.$$('.card').length === 1, '게임 목록');
    assert.ok(!none.calls.some((c) => c.path === '/api/guest/enter'));
    assert.match(none.$('.banner').textContent, /QR을 찍으면/);
    assert.equal(none.$$('.card').length, 1); // 게임 목록은 보임
  } finally { await none.close(); }

  const bad = await boot('/t/p6/7?k=KEY12345678', { ...sv.handlers, '/api/guest/enter': async () => ({ error: 'ENTER_FAIL', status: 403, message: 'x' }) });
  try {
    await bad.until(() => bad.$('.banner'), '오류 안내');
    assert.match(bad.$('.banner').textContent, /QR 주소가 올바르지 않거나/);
    assert.equal(bad.$$('.tab').length, 0);
  } finally { await bad.close(); }
});

test('화면: 저장된 세션이 있으면 다시 입장하지 않음 · 목록 주소(/s/)·주문 꺼진 매장은 예전 화면 그대로', async () => {
  const sv = server();
  const s = await boot('/t/p6/7?k=KEY12345678', sv.handlers);
  try {
    await s.until(() => s.$('.menu'), '메뉴 표시');
    assert.ok(s.w.localStorage.getItem('godori.s.p6.7'));
    assert.equal(s.calls.filter((c) => c.path === '/api/guest/enter').length, 1);
  } finally { await s.close(); }

  const list = await boot('/s/p6', sv.handlers);
  try {
    await list.until(() => list.$$('.card').length === 1, '게임 목록');
    assert.ok(!list.calls.some((c) => c.path === '/api/guest/enter' || c.path === '/api/guest/menu'));
    assert.equal(list.$$('.tab').length, 0);
  } finally { await list.close(); }

  const off = await boot('/t/p6/7?k=KEY12345678', { ...sv.handlers, '/api/guest/meta': async () => ({ ok: true, enabled: true, order: false, name: 'x', v: 'v1', catalog: '/api/guest/catalog?s=p6&v=v1' }) });
  try {
    await off.until(() => off.$$('.card').length === 1, '게임 목록');
    assert.ok(!off.calls.some((c) => c.path === '/api/guest/enter'));
    assert.equal(off.$$('.card').length, 1);
  } finally { await off.close(); }
});

test('룰 영상 도우미(336차): 화질은 보통(720p) 먼저 · https만 · 자막은 손님 언어가 기본 · 목차 번역 · 시간 글자', () => {
  const qs = videoQualities({ q1080: { url: 'https://r2/1080.mp4', sizeBytes: 50 * 1048576 }, q720: { url: 'https://r2/720.mp4', sizeBytes: 20 * 1048576 } });
  assert.deepEqual(qs.map((x) => x.q), ['720', '1080']);
  assert.equal(sizeMb(qs[0].sizeBytes), 20);
  assert.equal(sizeMb(0), 0);
  assert.equal(sizeMb(1000), 1); // 작아도 1MB로
  assert.deepEqual(videoQualities({ q720: { url: 'http://insecure/x.mp4' } }), []);
  assert.deepEqual(videoQualities(null), []);
  const tr = subtitleTracks({ subtitleText: { en: 'WEBVTT\n\n1\n00:00:01.000 --> 00:00:02.000\nHi', zh: 'WEBVTT\n', ja: 'not vtt' } }, 'en');
  assert.deepEqual(tr.map((x) => [x.lang, x.on]), [['en', true], ['zh', false]]);
  assert.deepEqual(subtitleTracks({ subtitleText: { en: 'WEBVTT\n' } }, 'ko').map((x) => x.on), [false]); // 한국어는 영상에 박혀 있음
  assert.equal(chapterText({ title: '준비', tr: { en: 'Setup' } }, 'en'), 'Setup');
  assert.equal(chapterText({ title: '준비', tr: { en: 'Setup' } }, 'ja'), '준비');
  assert.equal(clockText(65), '1:05');
  const at = Date.UTC(2026, 11, 11, 9, 49); // 서울 18:49
  assert.match(orderClock(at, 'ko'), /오후\s*6:49/);
  assert.match(orderClock(at, 'en'), /6:49\s*PM/);
  assert.equal(orderClock(0, 'ko'), '');
  assert.equal(clockText(-3), '0:00');
  assert.ok(isPopular(['a', 'b'], 'a'));
  assert.ok(!isPopular(undefined, 'a'));
});

test('화면: 게임 상세에 룰 영상(누를 때만 주소 받음·화질 고르기·목차) · 인기 배지 · 목록 주소(/s/)에는 영상 칸 없음', async () => {
  const VID = { ok: true, q720: { url: 'https://r2/720.mp4', sizeBytes: 20 * 1048576 }, q1080: { url: 'https://r2/1080.mp4', sizeBytes: 60 * 1048576 },
    chapters: [{ t: 0, title: '준비' }, { t: 75, title: '진행', tr: { en: 'Play' } }], subtitleText: { en: 'WEBVTT\n', zh: 'WEBVTT\n' } };
  const cat = { ...CATALOG, games: [{ ...CATALOG.games[0], video: true }] };
  const sv = server({
    '/api/guest/catalog': async () => cat,
    '/api/guest/meta': async () => ({ ok: true, enabled: true, order: true, name: '플랫폼6', v: 'v1', catalog: '/api/guest/catalog?s=p6&v=v1', menu: '/api/guest/menu?s=p6&v=m1', menuV: 'm1', popular: ['a'] }),
    '/api/guest/video': async () => VID,
  });
  const s = await boot('/t/p6/7?k=KEY12345678', sv.handlers);
  try {
    await s.until(() => s.$('.menu'), '메뉴 표시');
    await s.click(s.$$('.tab')[1]); // 게임 탭
    await s.until(() => s.$$('.card').length === 1, '게임 목록');
    assert.ok(s.$('.badge.hot'), '인기 배지');
    assert.equal(s.$('.badge.hot').textContent, '인기');
    await s.click(s.$('.card'));
    await s.until(() => s.$('.vbtn'), '영상 버튼');
    assert.ok(!s.calls.some((c) => c.path === '/api/guest/video'), '누르기 전엔 주소를 안 받음');
    assert.ok(!s.$('video'));
    await s.click(s.$('.vbtn'));
    await s.until(() => s.$('video.vplayer'), '영상 표시');
    const call = s.calls.find((c) => c.path === '/api/guest/video');
    assert.deepEqual(call.body, { gameId: 'a' });
    assert.equal(call.auth, 'Bearer g1.p6.sid1');
    assert.equal(s.$('video').getAttribute('src'), 'https://r2/720.mp4'); // 보통 화질 먼저
    assert.equal(s.$$('.vq .chip').length, 2);
    assert.match(s.$('.vq .chip.on').textContent, /보통 화질 · 20MB/);
    assert.equal(s.$$('.vchaps li').length, 2);
    assert.match(s.$$('.vchaps li')[1].textContent, /1:15진행/);
    await s.click(s.$$('.vq .chip')[1]);
    await s.until(() => s.$('video').getAttribute('src') === 'https://r2/1080.mp4', '높은 화질');
    // 자막: 화면 언어(한국어)와 상관없이 고를 수 있음 — 처음엔 꺼짐
    assert.equal(s.$$('.vsub .chip').length, 3); // 끄기 · English · 中文 (일본어 파일은 시험 데이터에 없음)
    assert.equal(s.$('.vsub .chip.on').textContent, '끄기');
    assert.equal(s.$$('video track').length, 2);
    await s.click(s.$$('.vsub .chip')[1]);
    assert.equal(s.$('.vsub .chip.on').textContent, 'English');
    await s.click(s.$$('.vsub .chip')[0]);
    assert.equal(s.$('.vsub .chip.on').textContent, '끄기');
  } finally { await s.close(); }

  const list = await boot('/s/p6', { ...sv.handlers });
  try {
    await list.until(() => list.$$('.card').length === 1, '게임 목록');
    await list.click(list.$('.card'));
    await list.until(() => list.$('.sheet'), '상세');
    assert.ok(!list.$('.vbox') && !list.$('.vbtn'), '세션 없는 목록 주소에는 영상 칸이 없음');
    assert.ok(list.$('.badge.hot')); // 인기 배지는 서버(meta)가 순위를 준 매장이면 /s/ 목록에서도 보임 (세션 필요 없음)
  } finally { await list.close(); }
});

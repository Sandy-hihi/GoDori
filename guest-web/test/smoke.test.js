// 화면 연기 시험: 가짜 서버 응답으로 앱을 jsdom에 띄워 목록·검색·필터·상세·언어 바꾸기·꺼짐 화면이 에러 없이 도는지
import test from 'node:test';
import assert from 'node:assert/strict';
import { JSDOM } from 'jsdom';
import { createServer } from 'vite';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const CATALOG = {
  schema: 1, store: 'p6', name: '플랫폼6', builtAt: 1,
  hours: { open: '12:00', close: '24:00', closedDays: [1] },
  difficulty: [
    { id: 1, key: '매우쉬움', ko: '매우쉬움', en: 'Very easy', zh: '非常简单', ja: 'とても簡単', color: '00A1E9', max: 1.3 },
    { id: 2, key: '쉬움', ko: '쉬움', en: 'Easy', zh: '简单', ja: '簡単', color: '23AC3A', max: 1.6 },
    { id: 3, key: '보통', ko: '보통', en: 'Medium', zh: '普通', ja: '普通', color: 'F29700', max: 2.1 },
    { id: 4, key: '어려움', ko: '어려움', en: 'Hard', zh: '困难', ja: '難しい', color: 'EA5417', max: 2.6 },
    { id: 5, key: '매우어려움', ko: '매우어려움', en: 'Very hard', zh: '非常困难', ja: 'とても難しい', color: 'D80051', max: 3.1 },
    { id: 6, key: '전문', ko: '전문', en: 'Expert', zh: '专家', ja: '上級', color: '231917', max: null },
  ],
  genres: { items: ['전략', '파티'], translations: { en: { 전략: 'Strategy' } } },
  games: [
    { id: 'a', title: '스플렌더', bggName: 'Splendor', players: '2~4인', time: '30분', difficulty: '쉬움', genres: ['전략'], recommended: true, description: '보석을 모아요', howTo: '하나\n둘', imageUrl: 'https://img/a.jpg' },
    { id: 'b', title: '루미큐브', bggName: 'Rummikub', players: '2~4인', time: '1시간', difficulty: '보통', genres: ['파티'] },
  ],
};

async function boot(path, metaOverride) {
  const dom = new JSDOM('<!doctype html><div id="app"></div>', { url: `https://x.web.app${path}`, pretendToBeVisual: true });
  const w = dom.window;
  const set = (k, v) => Object.defineProperty(globalThis, k, { value: v, configurable: true, writable: true });
  for (const k of ['window', 'document', 'location', 'history', 'localStorage', 'HTMLElement', 'Node', 'Event', 'MouseEvent', 'KeyboardEvent']) set(k, w[k]);
  set('navigator', w.navigator);
  w.localStorage.setItem('godori.lang', 'ko'); // jsdom 기본 언어는 영어 — 한국어로 시작
  set('requestAnimationFrame', w.requestAnimationFrame.bind(w));
  set('cancelAnimationFrame', w.cancelAnimationFrame.bind(w));
  const calls = [];
  set('fetch', async (url) => {
    calls.push(String(url));
    if (String(url).startsWith('/api/guest/meta')) {
      const body = metaOverride || { ok: true, enabled: true, name: '플랫폼6', v: 'v1', catalog: '/api/guest/catalog?s=p6&v=v1' };
      return { ok: true, status: 200, json: async () => body };
    }
    return { ok: true, status: 200, json: async () => CATALOG };
  });
  const vite = await createServer({ server: { middlewareMode: true }, appType: 'custom', logLevel: 'silent', optimizeDeps: { noDiscovery: true }, cacheDir: join(tmpdir(), `godori-vite-${process.pid}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`) });
  const { App } = await vite.ssrLoadModule('/src/app.jsx');
  const { render, h } = await import('preact');
  render(h(App, {}), w.document.getElementById('app'));
  const tick = () => new Promise((r) => setTimeout(r, 60));
  return { w, calls, tick, close: () => vite.close(), $: (s) => w.document.querySelector(s), $$: (s) => [...w.document.querySelectorAll(s)] };
}

test('목록 화면: 불러와서 그리고, 검색·언어·상세·꺼짐이 동작', async () => {
  const s = await boot('/t/p6/7');
  try {
    await s.tick(); await s.tick();
    assert.deepEqual(s.calls.map((c) => c.split('?')[0]), ['/api/guest/meta', '/api/guest/catalog']);
    assert.match(s.$('header').textContent, /플랫폼6/);
    assert.match(s.$('header').textContent, /7번 테이블/);
    assert.equal(s.$$('.card').length, 2);
    assert.match(s.$('.card').textContent, /루미큐브/); // 가나다순
    assert.match(s.$('.count').textContent, /2/);
    assert.match(s.$('.hours').textContent, /12:00~24:00/);

    // 초성 검색
    const input = s.$('.search');
    input.value = 'ㅅㅍㄹㄷ';
    input.dispatchEvent(new s.w.Event('input', { bubbles: true }));
    await s.tick();
    assert.equal(s.$$('.card').length, 1);
    assert.match(s.$('.card').textContent, /스플렌더/);

    // 상세 열기 → 닫기
    s.$('.card').click();
    await s.tick();
    assert.ok(s.$('.sheet'));
    assert.match(s.$('.sheet').textContent, /보석을 모아요/);
    assert.match(s.$('.sheet').textContent, /Splendor/); // 한국어 화면: 이름 아래 영어 이름
    s.$('.x').click();
    await s.tick();

    // 언어 영어 → 게임 이름은 영어, 장르는 번역
    const sel = s.$('.lang select');
    sel.value = 'en';
    sel.dispatchEvent(new s.w.Event('change', { bubbles: true }));
    await s.tick();
    assert.match(s.$('.card').textContent, /Splendor/);
    assert.match(s.$('.card').textContent, /Strategy/);
    assert.match(s.$('.card').textContent, /2–4 players/);
    // html lang은 effect에서 바뀌어서(느린 PC에선 60ms 안에 안 끝날 수 있음) 잠깐 기다려 확인
    for (let i = 0; i < 40 && s.w.document.documentElement.lang !== 'en'; i++) await s.tick();
    assert.equal(s.w.document.documentElement.lang, 'en');
  } finally { await s.close(); }
});

test('꺼진 매장·잘못된 주소는 안내 화면', async () => {
  const off = await boot('/s/p6', { ok: true, enabled: false });
  try {
    await off.tick(); await off.tick();
    assert.ok(off.$('.notice'));
    assert.equal(off.$$('.card').length, 0);
  } finally { await off.close(); }
  const bad = await boot('/nothing');
  try {
    await bad.tick();
    assert.ok(bad.$('.notice'));
    assert.deepEqual(bad.calls, []);
  } finally { await bad.close(); }
});

'use strict';
// 자동 번역 (83차) — 네트워크 없이: 가짜 번역기 + 메모리 저장소
const test = require('node:test');
const assert = require('node:assert');
const { createHandler } = require('../src/app');
const { createMemoryAttempts } = require('../src/attempts');
const { createMemoryStores } = require('../src/stores');
const {
  createTranslateRoutes, createGoogleTranslator, createMemoryTranslateData, planMenu,
} = require('../src/translate');

// 가짜 번역기: '[en]원문' 처럼 돌려줌 + 몇 번·몇 글자 불렸는지 셈
function fakeTranslator() {
  const calls = [];
  const fn = async (texts, target) => {
    calls.push({ texts: [...texts], target });
    return texts.map((t) => `[${target}]${t}`);
  };
  fn.calls = calls;
  return fn;
}
const httpError = (status, code, message) => Object.assign(new Error(message), { status, code });

const MENUS = {
  platform6: {
    m1: { name: '아메리카노', price: 3500, category: '커피',
      optionGroups: [{ groupName: '온도', isRequired: true, options: [{ name: 'HOT', price: 0 }, { name: '아이스', price: 500 }] }] },
    m2: { name: '레몬 에이드', price: 5000, optionGroups: [] },
  },
};
const SETTINGS = {
  platform6: {
    notices: [{ type: 'text', title: '이용안내', content: '음식물 반입 금지' }, { type: 'image', title: '가격표', content: 'https://x/y.png' }],
    events: [{ type: 'text', title: '새로운 이벤트', content: '' }],
  },
};

test('처음엔 전부 번역, 다시 부르면 아무것도 안 함, 글을 고치면 그것만', async () => {
  const data = createMemoryTranslateData({ menus: MENUS, settings: SETTINGS });
  const tr = fakeTranslator();
  const t = createTranslateRoutes({ data, translator: tr, httpError });

  const r1 = await t.syncStore('platform6');
  assert.deepEqual([r1.menus, r1.notices, r1.events], [2, 1, 1]);
  assert.deepEqual(tr.calls.map((c) => c.target), ['en', 'zh-CN', 'ja']); // 언어마다 한 번에 모아서
  const m1 = data.menus.platform6.m1;
  assert.equal(m1.translations.en.name, '[en]아메리카노');
  assert.equal(m1.translations.zh.name, '[zh-CN]아메리카노');
  assert.equal(m1.translations.ja.name, '[ja]아메리카노');
  assert.equal(m1.optionGroups[0].translations.en.groupName, '[en]온도');
  assert.equal(m1.optionGroups[0].options[1].translations.ja.name, '[ja]아이스');
  assert.equal(m1.optionGroups[0].options[1].price, 500); // 다른 칸은 그대로
  assert.equal(m1.price, 3500);
  const notices = data.settings.platform6.notices;
  assert.equal(notices[0].translations.en.content, '[en]음식물 반입 금지');
  assert.equal(notices[1].translations.en.title, '[en]가격표');
  assert.equal(notices[1].translations.en.content, undefined); // 사진 글은 제목만
  assert.equal(notices[1].content, 'https://x/y.png');
  assert.deepEqual(Object.keys(data.settings.platform6.events[0].translations.en), ['title']); // 빈 내용은 안 보냄
  assert.ok(r1.chars > 0);

  // 다시 부르면 번역 API를 안 부름
  const before = tr.calls.length;
  const r2 = await t.syncStore('platform6');
  assert.deepEqual([r2.menus, r2.notices, r2.events, r2.chars], [0, 0, 0, 0]);
  assert.equal(tr.calls.length, before);

  // 메뉴 이름을 고치면 그 글만 다시 (옵션은 그대로)
  data.menus.platform6.m2.name = '자몽 에이드';
  const r3 = await t.syncStore('platform6');
  assert.equal(r3.menus, 1);
  assert.deepEqual(tr.calls.slice(before).map((c) => c.texts), [['자몽 에이드'], ['자몽 에이드'], ['자몽 에이드']]);
  assert.equal(data.menus.platform6.m2.translations.en.name, '[en]자몽 에이드');

  // 관리자 웹이 옵션 그룹을 새로 저장해 번역이 빠지면 다시 채움
  data.menus.platform6.m1.optionGroups = [{ groupName: '온도', options: [{ name: 'HOT', price: 0 }] }];
  const r4 = await t.syncStore('platform6');
  assert.equal(r4.menus, 1);
  assert.equal(data.menus.platform6.m1.optionGroups[0].options[0].translations.zh.name, '[zh-CN]HOT');
});

test('이름이 지워지면 번역도 지움, 다른 매장은 안 건드림', async () => {
  const data = createMemoryTranslateData({ menus: { ...MENUS, other: { x: { name: '라면' } } }, settings: {} });
  const t = createTranslateRoutes({ data, translator: fakeTranslator(), httpError });
  await t.syncStore('platform6');
  data.menus.platform6.m2.name = '  ';
  await t.syncStore('platform6');
  assert.equal(data.menus.platform6.m2.translations, undefined);
  assert.equal(data.menus.other.x.translations, undefined);
  assert.equal(planMenu(data.menus.platform6.m1).units.length, 0);
});

test('API: 관리자만, 번역기가 없으면 503, 번역 API 오류는 502 + 문구', async () => {
  const fakeVerify = async (tok) => {
    if (tok === 'admin') return { uid: 'admin-web.platform6', admin: true, store: 'platform6' };
    if (tok === 'pad3') return { uid: 'pad.platform6.3', pad: true, store: 'platform6', room: 3 };
    throw new Error('bad');
  };
  const make = (translator) => {
    const stores = createMemoryStores({ platform6: { name: '플랫폼6', account: {} } });
    const data = createMemoryTranslateData({ menus: MENUS, settings: SETTINGS });
    const translate = createTranslateRoutes({ data, translator, httpError });
    const h = createHandler({ bgg: {}, stores, verifyIdToken: fakeVerify, createToken: async () => 'x', attempts: createMemoryAttempts(), translate });
    return (token) => h({ method: 'POST', path: '/api/translate/sync', query: {}, body: {}, headers: token ? { authorization: `Bearer ${token}` } : {} });
  };
  const call = make(fakeTranslator());
  assert.equal((await call()).status, 401);
  assert.equal((await call('pad3')).status, 403);
  const ok = await call('admin');
  assert.equal(ok.status, 200);
  assert.equal(ok.body.menus, 2);
  assert.equal((await make(null)('admin')).status, 503);
  const broken = await make(async () => { throw new Error('Cloud Translation API가 꺼져 있어요. (운영자: Google Cloud 콘솔에서 켜기)'); })('admin');
  assert.equal(broken.status, 502);
  assert.match(broken.body.message, /꺼져 있어요/);
});

test('Google 번역기: 요청 모양·100개씩 나누기·꺼져 있을 때 문구', async () => {
  const calls = [];
  const fetchImpl = async (url, init) => {
    calls.push({ url, init, body: JSON.parse(init.body) });
    const q = JSON.parse(init.body).q;
    return { ok: true, status: 200, text: async () => JSON.stringify({ data: { translations: q.map((s) => ({ translatedText: `T:${s}` })) } }) };
  };
  const g = createGoogleTranslator({ getAccessToken: async () => 'tok', fetchImpl });
  const texts = Array.from({ length: 150 }, (_, i) => `글${i}`);
  const out = await g(texts, 'ja');
  assert.equal(out.length, 150);
  assert.equal(out[149], 'T:글149');
  assert.equal(calls.length, 2);
  assert.equal(calls[0].url, 'https://translation.googleapis.com/language/translate/v2');
  assert.equal(calls[0].init.headers.authorization, 'Bearer tok');
  assert.deepEqual({ ...calls[0].body, q: calls[0].body.q.length }, { q: 100, source: 'ko', target: 'ja', format: 'text' });

  const off = createGoogleTranslator({
    getAccessToken: async () => 'tok',
    fetchImpl: async () => ({ ok: false, status: 403, text: async () => '{"error":{"status":"PERMISSION_DENIED","details":[{"reason":"SERVICE_DISABLED"}]}}' }),
  });
  await assert.rejects(off(['a'], 'en'), /꺼져 있어요/);
});

// 104차: 고정 번역표 + 카테고리 번역
test('고정 번역표에 있는 말은 구글에 안 보내고, 이미 틀리게 번역된 것도 고침', async () => {
  const data = createMemoryTranslateData({
    menus: { s: {
      w: { name: '왕메리카노', price: 4000,
        translations: { _src: JSON.stringify({ name: '왕메리카노' }), en: { name: 'King Americano' }, zh: { name: '王美式' }, ja: { name: '王メリカノ' } } },
      v: { name: '바닐라 라뗴', price: 5000 },
    } },
    settings: { s: { categories: { list: ['커피', '하이볼/캔맥주'] } } },
  });
  const tr = fakeTranslator();
  const t = createTranslateRoutes({ data, translator: tr, httpError });
  const r = await t.syncStore('s');
  assert.equal(data.menus.s.w.translations.ja.name, 'ジャンボアメリカーノ');
  assert.equal(data.menus.s.v.translations.ja.name, 'バニララテ'); // 띄어쓰기·'뗴' 오타 무시
  assert.deepEqual(tr.calls.map((c) => c.texts), [['커피'], ['커피'], ['커피']]); // 표에 없는 것만 구글로
  const cat = data.settings.s.categories;
  assert.equal(cat.translations.ja['커피'], '[ja]커피');
  assert.equal(cat.translations.ja['하이볼/캔맥주'], 'ハイボール／缶ビール');
  assert.equal(r.categories, 1);

  // 다시 부르면 아무것도 안 함, 순서만 바꿔도 안 함
  cat.list = ['하이볼/캔맥주', '커피'];
  const r2 = await t.syncStore('s');
  assert.equal(tr.calls.length, 3);
  assert.deepEqual([r2.menus, r2.categories], [0, 0]);

  // 카테고리를 지우고 새로 넣으면 새 것만 번역, 지운 것의 번역은 정리
  cat.list = ['커피', '디저트'];
  await t.syncStore('s');
  assert.deepEqual(tr.calls.slice(3).map((c) => c.texts), [['디저트'], ['디저트'], ['디저트']]);
  assert.deepEqual(Object.keys(cat.translations.en).sort(), ['디저트', '커피'].sort());
});

test('120차: 매장 번역 고침표 — 같은 원문이 쓰인 곳 모두, 비운 언어는 구글, 지우면 구글 번역으로 되돌림', async () => {
  const settings = JSON.parse(JSON.stringify(SETTINGS));
  settings.platform6.categories = { list: ['커피', '에이드'] };
  settings.platform6.translationOverrides = [{ src: '아메리카노', ja: 'アメリカン', en: '' }, { src: '커피', en: 'Coffee & Espresso' }];
  const menus = JSON.parse(JSON.stringify(MENUS));
  menus.platform6.m3 = { name: '아메리카노', price: 4000, optionGroups: [] }; // 같은 이름이 두 곳
  const data = createMemoryTranslateData({ menus, settings });
  const tr = fakeTranslator();
  const t = createTranslateRoutes({ data, translator: tr, httpError });
  await t.syncStore('platform6');
  for (const id of ['m1', 'm3']) {
    const m = data.menus.platform6[id];
    assert.equal(m.translations.ja.name, 'アメリカン'); // 고침표
    assert.equal(m.translations.en.name, '[en]아메리카노'); // 비운 언어는 구글
    assert.deepEqual(m.translations._fixed, ['name']);
  }
  // 고친 언어는 구글에 안 보냄
  assert.ok(!tr.calls.find((c) => c.target === 'ja').texts.includes('아메리카노'));
  const cat = data.settings.platform6.categories.translations;
  assert.equal(cat.en['커피'], 'Coffee & Espresso');
  assert.deepEqual(cat._fixed, ['커피', '에이드']); // 에이드는 GLOSSARY
  // 이미 번역된 뒤에 고침표를 바꾸면 다시 씀
  data.settings.platform6.translationOverrides = [{ src: '아메리카노', ja: 'アメリカーノ（ホット・アイス）' }];
  await t.syncStore('platform6');
  assert.equal(data.menus.platform6.m1.translations.ja.name, 'アメリカーノ（ホット・アイス）');
  assert.equal(data.settings.platform6.categories.translations.en['커피'], '[en]커피'); // 커피 고침을 지움 → 구글로
  assert.deepEqual(data.settings.platform6.categories.translations._fixed, ['에이드']);
  // 모두 지우면 구글 번역으로 되돌림
  data.settings.platform6.translationOverrides = [];
  await t.syncStore('platform6');
  assert.equal(data.menus.platform6.m1.translations.ja.name, '[ja]아메리카노');
  assert.equal(data.menus.platform6.m1.translations._fixed, undefined);
  // 더 바뀐 게 없으면 아무것도 안 함
  const before = tr.calls.length;
  const r = await t.syncStore('platform6');
  assert.equal(r.menus, 0);
  assert.equal(tr.calls.length, before);
});

// 159차: 게임 장르(settings/genres)도 카테고리처럼 번역 — items는 그대로
test('게임 장르 번역: 새 장르만, 지운 장르 번역은 정리', async () => {
  const data = createMemoryTranslateData({ settings: { s: { genres: { items: ['전략', '파티'] } } } });
  const tr = fakeTranslator();
  const t = createTranslateRoutes({ data, translator: tr, httpError });
  const r = await t.syncStore('s');
  const g = data.settings.s.genres;
  assert.equal(r.genres, 1);
  assert.equal(g.translations.en['전략'], '[en]전략');
  assert.equal(g.translations.ja['파티'], '[ja]파티');
  assert.deepEqual(g.items, ['전략', '파티']);
  const r2 = await t.syncStore('s');
  assert.equal(r2.genres, 0);
  assert.equal(tr.calls.length, 3);
  g.items = ['전략', '추리'];
  await t.syncStore('s');
  assert.deepEqual(tr.calls.slice(3).map((c) => c.texts), [['추리'], ['추리'], ['추리']]);
  assert.deepEqual(Object.keys(g.translations.zh).sort(), ['전략', '추리'].sort());
});

// 168차: 홈 화면 꾸미기에 사장님이 쓴 글(인사말·사진 카드 한 줄 멘트 등)도 번역 — 배치는 그대로
test('홈 화면 사장님 글 번역: 한 줄 멘트·인사말·왼쪽 QR 문구, 바꾸면 그 글만', async () => {
  const layout = {
    sidebar: { items: ['logo', { type: 'qr', options: { url: 'https://x', label: '리뷰 남겨 주세요' } }] },
    widgets: [
      { id: 'w1', type: 'greeting', options: { small: '안녕!', text: '오늘도 즐겁게' } },
      { id: 'w3', type: 'foodOrder', options: { subtitle: '커피 한 잔 어때요' } },
      { id: 'w4', type: 'gameList' },
      { id: 'w5', type: 'clock', options: { text: '안 번역' } },
    ],
  };
  const data = createMemoryTranslateData({ settings: { s: { homeLayout: layout } } });
  const tr = fakeTranslator();
  const t = createTranslateRoutes({ data, translator: tr, httpError });
  const r = await t.syncStore('s');
  const h = data.settings.s.homeLayout;
  assert.equal(r.homeTexts, 1);
  assert.equal(h.textTranslations.en['커피 한 잔 어때요'], '[en]커피 한 잔 어때요');
  assert.equal(h.textTranslations.ja['리뷰 남겨 주세요'], '[ja]리뷰 남겨 주세요');
  assert.equal(h.textTranslations.zh['안녕!'], '[zh-CN]안녕!');
  assert.equal(h.textTranslations.en['안 번역'], undefined);
  assert.equal(h.widgets.length, 4);
  assert.equal((await t.syncStore('s')).homeTexts, 0);
  const before = tr.calls.length;
  h.widgets[1].options.subtitle = '맥주도 있어요';
  await t.syncStore('s');
  assert.deepEqual(tr.calls.slice(before).map((c) => c.texts), [['맥주도 있어요'], ['맥주도 있어요'], ['맥주도 있어요']]);
  assert.equal(h.textTranslations.en['커피 한 잔 어때요'], undefined);
  assert.equal(h.textTranslations.en['오늘도 즐겁게'], '[en]오늘도 즐겁게');
});

// 162차: Claude 번역기 — 40개씩, 결과 모양이 이상하면 구글로 / 엔진 표시가 바뀌면 예전 번역을 한 번 다시
test('Claude 번역기: 묶어서 보내고, 이상하면 fallback', async () => {
  const { createClaudeTranslator } = require('../src/translate');
  const sent = [];
  const llm = async ({ system, user }) => { sent.push({ system, n: JSON.parse(user).length }); return JSON.stringify(JSON.parse(user).map((t) => `C:${t}`)); };
  const t = createClaudeTranslator({ llm, chunk: 2 });
  assert.deepEqual(await t(['가', '나', '다'], 'ja'), ['C:가', 'C:나', 'C:다']);
  assert.deepEqual(sent.map((x) => x.n), [2, 1]);
  assert.match(sent[0].system, /Japanese/);
  const fb = fakeTranslator();
  const broken = createClaudeTranslator({ llm: async () => '["하나만"]', fallback: fb });
  assert.deepEqual(await broken(['가', '나'], 'en'), ['[en]가', '[en]나']);
  await assert.rejects(createClaudeTranslator({ llm: async () => 'x' })(['가'], 'en'));
});

test('엔진 표시(engine)가 바뀌면 메뉴·카테고리를 한 번 다시 번역', async () => {
  const data = createMemoryTranslateData({ menus: MENUS, settings: { platform6: { categories: { list: ['커피'] } } } });
  const g = fakeTranslator();
  await createTranslateRoutes({ data, translator: g, httpError }).syncStore('platform6');
  const n1 = g.calls.length;
  const c = fakeTranslator();
  const claude = createTranslateRoutes({ data, translator: c, httpError, engine: 'claude1' });
  await claude.syncStore('platform6');
  assert.ok(c.calls.length >= 3);
  assert.equal(data.menus.platform6.m2.translations.en.name, '[en]레몬 에이드');
  assert.equal(data.settings.platform6.categories.translations._engine, 'claude1');
  const n2 = c.calls.length;
  const r = await claude.syncStore('platform6'); // 다시 부르면 안 함
  assert.equal(c.calls.length, n2);
  assert.deepEqual([r.menus, r.categories], [0, 0]);
  assert.ok(n1 > 0);
});

// 199차: 홈 화면 사장님 글 — 와이파이 QR 아래 안내(hint)도 번역 대상, 줄바꿈은 그대로
test('homeTextsOf includes wifi hint with line breaks', () => {
  const { homeTextsOf } = require('../src/translate');
  const list = homeTextsOf({
    widgets: [
      { type: 'foodOrder', options: { subtitle: '주문하신 메뉴는\n자리로 가져다 드려요!' } },
      { type: 'wifi', options: { ssid: 'x', hint: '카메라로 찍으면\n바로 연결돼요' } },
      { type: 'wifi', options: { ssid: 'y' } },
    ],
    sidebar: { items: [{ type: 'note', options: { text: '짧은 글' } }] },
  });
  assert.deepStrictEqual(list, ['주문하신 메뉴는\n자리로 가져다 드려요!', '카메라로 찍으면\n바로 연결돼요', '짧은 글']);
});

// 206차: 패드 팝업 공지 — 직접 쓴 공지 글만 번역해 textTranslations에, 글을 바꾸면 새 글만
test('패드 팝업 공지 번역', async () => {
  const data = createMemoryTranslateData({ settings: { s: { padNotice: { id: '1', text: '잠시 후 이벤트가 시작돼요!' } } } });
  const tr = fakeTranslator();
  const t = createTranslateRoutes({ data, translator: tr, httpError });
  const r = await t.syncStore('s');
  const n = data.settings.s.padNotice;
  assert.equal(r.padNotice, 1);
  assert.equal(n.textTranslations.en['잠시 후 이벤트가 시작돼요!'], '[en]잠시 후 이벤트가 시작돼요!');
  assert.equal((await t.syncStore('s')).padNotice, 0);
  n.text = '오늘은 일찍 마감해요';
  await t.syncStore('s');
  assert.equal(n.textTranslations.ja['오늘은 일찍 마감해요'], '[ja]오늘은 일찍 마감해요');
  assert.equal(n.textTranslations.ja['잠시 후 이벤트가 시작돼요!'], undefined);
  // 공지를 내리면(글 없음) 번역할 것 없음
  n.text = '';
  const before = tr.calls.length;
  await t.syncStore('s');
  assert.equal(tr.calls.length, before);
});

// 214차: 기본 문구(builtIn)는 번역 안 함 · 저장한 공지 문구 목록은 저장할 때 한 번 번역({N}은 그대로)
test('공지 기본 문구는 번역 안 하고, 문구 목록은 한 번만 번역', async () => {
  const data = createMemoryTranslateData({ settings: { s: {
    padNotice: { id: '1', text: '잠시 주문이 어려워요. 조금만 기다려 주세요!', builtIn: true },
    padNoticePresets: { items: [{ label: '마감', text: '마감 {N}분 전이에요' }, { label: '청소', text: '청소 중이에요' }] },
  } } });
  const tr = fakeTranslator();
  const t = createTranslateRoutes({ data, translator: tr, httpError });
  const r = await t.syncStore('s');
  assert.equal(r.padNotice, 0);
  assert.equal(r.noticePresets, 1);
  const p = data.settings.s.padNoticePresets;
  assert.equal(p.textTranslations.en['마감 {N}분 전이에요'], '[en]마감 {N}분 전이에요');
  assert.equal(p.textTranslations.ja['청소 중이에요'], '[ja]청소 중이에요');
  assert.equal(data.settings.s.padNotice.textTranslations, undefined);
  const before = tr.calls.length;
  assert.equal((await t.syncStore('s')).noticePresets, 0);
  assert.equal(tr.calls.length, before);
});

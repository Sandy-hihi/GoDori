'use strict';
// 159·162차: 게임 영어 이름 + 설명 묶음(소개·간단 규칙·이런 분께, 4개 언어) + 중국어·일본어 이름 + 번역 — 네트워크 없이
const test = require('node:test');
const assert = require('node:assert');
const { createGameInfoRoutes, createMemoryGameInfoData, parseSummary, parseInfo } = require('../src/game-info');
const { createHandler } = require('../src/app');
const { createMemoryAttempts } = require('../src/attempts');
const { createMemoryStores } = require('../src/stores');

const httpError = (status, code, message) => Object.assign(new Error(message), { status, code });

function fakeBgg(details, searchMap = {}) {
  const calls = { search: [], details: [] };
  return {
    calls,
    async search(q) { calls.search.push(q); return searchMap[q] || []; },
    async fetchDetailsBatch(ids) {
      calls.details.push([...ids]);
      return new Map(ids.filter((id) => details[id]).map((id) => [id, details[id]]));
    },
  };
}
function fakeTranslator() {
  const calls = [];
  const fn = async (texts, target) => { calls.push({ texts: [...texts], target }); return texts.map((t) => `[${target}]${t}`); };
  fn.calls = calls;
  return fn;
}
const SUMMARY = '보석 칩을 모아 카드를 사고, 카드가 주는 할인으로 더 비싼 카드를 사서 먼저 15점을 모으면 이겨요.';
const pack = (p) => ({ summary: `${p}${SUMMARY}`, howTo: [`${p}목표: 15점`, `${p}내 차례: 칩 또는 카드`, `${p}게임 끝: 15점`], goodFor: `${p}2~4명 가볍게` });
const AI = (extra = {}) => JSON.stringify({ ko: pack(''), en: pack('E '), zh: pack('Z '), ja: pack('J '), nameZh: null, nameJa: null, ...extra });

test('parseSummary·parseInfo: 한국어 필수, 이름은 BGG 다른 이름 목록 안에서만', () => {
  assert.equal(parseSummary(`여기요 {"summary":"${SUMMARY}"}`), SUMMARY);
  assert.equal(parseSummary('{"summary":"짧음"}'), null);
  assert.equal(parseSummary('그냥 글'), null);
  const r = parseInfo(AI({ nameZh: '璀璨宝石', nameJa: '宝石の煌き', }), ['璀璨宝石', '宝石の煌き', 'Splendor: Duel']);
  assert.equal(r.ko.description, SUMMARY);
  assert.equal(r.ko.howTo.split('\n').length, 3);
  assert.equal(r.ja.goodFor, 'J 2~4명 가볍게');
  assert.equal(r.nameZh, '璀璨宝石');
  assert.equal(r.nameJa, '宝石の煌き');
  const made = parseInfo(AI({ nameZh: '我编的名字', nameJa: 'つくった' }), ['璀璨宝石']);
  assert.equal(made.nameZh, null); // 목록에 없음 → 버림
  assert.equal(made.nameJa, null);
  assert.equal(parseInfo('{"ko":{"summary":"짧음"}}'), null);
});

test('영어 이름·AI 4개 언어 묶음을 채우고, 있는 건 건드리지 않음', async () => {
  const data = createMemoryGameInfoData({ s: {
    a: { title: '스플렌더', geekId: '148228', minPlayers: 2, maxPlayers: 4 },
    b: { title: '딕싯', geekId: '39856', bggName: 'Dixit', description: '이미 있는 설명이에요. 사장님이 직접 썼어요.', descriptionSource: 'manual' },
    c: { title: '이상한게임' },
    d: { title: '아줄' },
  } });
  const bgg = fakeBgg(
    { 148228: { bggName: 'Splendor', description: 'Splendor is a game of chip-collecting...', altNames: ['璀璨宝石', '宝石の煌き'] },
      230802: { bggName: 'Azul', description: 'Introduced by the Moors...' } },
    { '아줄': [{ id: '230802', name: 'Azul' }], '이상한게임': [{ id: '1' }, { id: '2' }] },
  );
  const llmCalls = [];
  const llm = async ({ user }) => { llmCalls.push(user); return AI({ nameZh: '璀璨宝石', nameJa: '宝石の煌き' }); };
  const tr = fakeTranslator();
  const r = createGameInfoRoutes({ data, bgg, llm, translator: tr, httpError });
  const out = await r.fill('s', { gameIds: ['a', 'b', 'c', 'd'] });
  const by = Object.fromEntries(out.results.map((x) => [x.id, x]));
  assert.deepEqual([by.a.name, by.a.summary, by.a.translated], ['filled', 'filled', true]);
  assert.deepEqual([by.b.name, by.b.summary, by.b.translated], ['had', 'had', true]); // 있던 설명은 번역만
  assert.deepEqual([by.c.name, by.c.summary], ['notFound', 'noBgg']); // 검색 결과 2개 → 짐작 안 함
  assert.deepEqual([by.d.name, by.d.summary], ['filled', 'filled']); // 검색 결과 1개
  const g = data.games.s;
  assert.equal(g.a.bggName, 'Splendor');
  assert.equal(g.a.description, SUMMARY);
  assert.equal(g.a.howTo.split('\n')[0], '목표: 15점');
  assert.equal(g.a.goodFor, '2~4명 가볍게');
  assert.equal(g.a.descriptionSource, 'ai');
  assert.equal(g.a.nameZh, '璀璨宝石');
  assert.equal(g.a.translations.ja.description, `J ${SUMMARY}`); // AI가 같이 쓴 일본어 (번역기 안 거침)
  assert.equal(g.a.translations.en.howTo.split('\n')[2], 'E 게임 끝: 15점');
  assert.equal(g.d.nameZh, undefined); // 다른 이름 목록 없음
  assert.equal(g.d.geekId, undefined); // 검색으로 찾은 번호는 저장 안 함
  assert.equal(g.b.description, '이미 있는 설명이에요. 사장님이 직접 썼어요.');
  assert.equal(g.b.translations.en.description, '[en]이미 있는 설명이에요. 사장님이 직접 썼어요.');
  assert.ok(llmCalls[0].includes('Splendor') && llmCalls[0].includes('璀璨宝石'));
  assert.equal(out.aiCalls, 2);
  assert.equal(tr.calls.length, 3); // b 하나만 번역 (언어마다 한 번)

  // 다시 부르면 BGG·AI·번역 모두 안 부름
  const before = bgg.calls.details.length;
  const out2 = await r.fill('s', { gameIds: ['a', 'b'] });
  assert.equal(bgg.calls.details.length, before);
  assert.equal(tr.calls.length, 3);
  assert.deepEqual(out2.results.map((x) => x.translated), [false, false]);

  // force: AI가 쓴 a는 다시, 사장님이 쓴 b는 그대로
  const out3 = await r.fill('s', { gameIds: ['a', 'b'], force: true });
  assert.deepEqual(out3.results.map((x) => x.summary), ['filled', 'had']);
  assert.equal(llmCalls.length, 3);
});

test('번역만(설명을 고친 뒤), 설명을 지우면 번역도 지움, AI·번역기 없으면 건너뜀, 이상한 답은 failed', async () => {
  const data = createMemoryGameInfoData({ s: {
    a: { title: '스플렌더', description: '새로 고친 설명이에요. 칩을 모아요.', howTo: '목표: 점수\n내 차례: 칩\n끝: 15점', translations: { _descSrc: '옛 설명', en: { description: 'old' } } },
    b: { title: '딕싯', translations: { _descSrc: '옛 설명', en: { description: 'old' }, zh: { description: 'old' } } },
    c: { title: '카탄', geekId: '13' },
    e: { title: '아그리콜라', geekId: '31260' },
  } });
  const tr = fakeTranslator();
  const bgg = fakeBgg({ 13: { bggName: 'CATAN', description: 'x' }, 31260: { bggName: 'Agricola', description: 'farm' } });
  const r = createGameInfoRoutes({ data, bgg, translator: tr, httpError });
  await r.fill('s', { gameIds: ['a', 'b'], names: false, summaries: false });
  assert.equal(data.games.s.a.translations.en.description, '[en]새로 고친 설명이에요. 칩을 모아요.');
  assert.equal(data.games.s.a.translations.zh.howTo, '[zh-CN]목표: 점수\n내 차례: 칩\n끝: 15점');
  assert.equal(data.games.s.a.translations.ja.goodFor, undefined); // 빈 칸은 번역 안 함
  assert.equal((data.games.s.b.translations.en || {}).description, undefined);
  assert.equal(data.games.s.b.translations._descSrc, undefined);
  const out = await r.fill('s', { gameIds: ['c'] });
  assert.deepEqual([out.results[0].name, out.results[0].summary], ['filled', 'noAi']);
  const bad = createGameInfoRoutes({ data, bgg, llm: async () => '몰라요', translator: tr, httpError });
  const out2 = await bad.fill('s', { gameIds: ['e'] });
  assert.equal(out2.results[0].summary, 'failed');
  assert.equal(data.games.s.e.description, undefined);
  await assert.rejects(r.fill('s', { gameIds: [] }), /게임을 골라/);
  await assert.rejects(r.fill('s', { gameIds: Array.from({ length: 11 }, (_, i) => `g${i}`) }), /10개/);
});

test('/api/games/info 는 관리자만, 이용량(aiCalls·bggCalls) 기록', async () => {
  const stores = createMemoryStores({ platform6: { name: '플랫폼6', account: {} } });
  const data = createMemoryGameInfoData({ platform6: { a: { title: '카탄', geekId: '13' } } });
  const gameInfo = createGameInfoRoutes({
    data, bgg: fakeBgg({ 13: { bggName: 'CATAN', description: 'Trade and build.' } }),
    llm: async () => AI(), translator: fakeTranslator(), httpError,
  });
  const tokens = { admin: { uid: 'admin-web.platform6', store: 'platform6', admin: true }, pad: { uid: 'pad.platform6.1', store: 'platform6', pad: true, room: 1 } };
  const handler = createHandler({
    bgg: {}, stores, attempts: createMemoryAttempts(), gameInfo,
    verifyIdToken: async (t) => { if (!tokens[t]) throw new Error('bad'); return tokens[t]; },
    createToken: async () => 'x',
  });
  const call = (tok) => handler({ method: 'POST', path: '/api/games/info', headers: { authorization: `Bearer ${tok}` }, body: { gameIds: ['a'] }, query: {} });
  const denied = await call('pad');
  assert.equal(denied.status, 403);
  const ok = await call('admin');
  assert.equal(ok.status, 200, JSON.stringify(ok.body));
  assert.equal(ok.body.results[0].summary, 'filled');
  assert.equal(data.games.platform6.a.bggName, 'CATAN');
  const usage = await stores.usageSince('platform6', '2000-01-01');
  assert.equal(usage.reduce((n, d) => n + (d.aiCalls || 0), 0), 1);
});

// 168차: 상세 화면 고화질 사진 주소(imageHd) — geekId 있는 것만, 있으면 그대로(force면 다시)
test('고화질 사진: BGG 원본 주소를 imageHd에, 설명 채우기 때도 같이', async () => {
  const IMG = 'https://cf.geekdo-images.com/abc__original/img/x=/0x0/pic1.jpg';
  const data = createMemoryGameInfoData({ s: {
    a: { title: '카탄', geekId: '13' },
    b: { title: '한국 게임' },
    c: { title: '사진 없음', geekId: '99' },
    d: { title: '이미 있음', geekId: '31260', imageHd: 'https://old', imageUrl: 'u1', imageHdBase: 'u1' },
    e: { title: '사진 바뀜', geekId: '31260', imageHd: 'https://old', imageUrl: 'u2', imageHdBase: 'u1' },
  } });
  const bgg = fakeBgg({ 13: { bggName: 'CATAN', image: IMG }, 99: { bggName: 'X', image: 'http://insecure' }, 31260: { bggName: 'Agricola', image: IMG } });
  const r = createGameInfoRoutes({ data, bgg, httpError });
  const out = await r.hdImages('s', { gameIds: ['a', 'b', 'c', 'd', 'e', 'zz'] });
  assert.deepEqual(out.results.map((x) => x.status), ['filled', 'noBgg', 'noImage', 'had', 'filled']);
  assert.equal(data.games.s.e.imageHdBase, 'u2');
  assert.equal(data.games.s.a.imageHd, IMG);
  assert.equal(data.games.s.d.imageHd, 'https://old');
  assert.deepEqual(bgg.calls.details, [['13', '99', '31260']]);
  const again = await r.hdImages('s', { gameIds: ['d'], force: true });
  assert.equal(again.results[0].status, 'filled');
  assert.equal(data.games.s.d.imageHd, IMG);
  await assert.rejects(r.hdImages('s', { gameIds: Array.from({ length: 41 }, (_, i) => `g${i}`) }), /40개/);
  // 설명 채우기(fill) 때 받은 BGG 상세로도 넣음
  const data2 = createMemoryGameInfoData({ s: { a: { title: '카탄', geekId: '13' } } });
  const r2 = createGameInfoRoutes({ data: data2, bgg: fakeBgg({ 13: { bggName: 'CATAN', image: IMG } }), httpError });
  await r2.fill('s', { gameIds: ['a'], summaries: false });
  assert.equal(data2.games.s.a.imageHd, IMG);
});

// 163차: AI 실패 이유 + 429는 기다렸다 다시
test('AI 실패 이유를 결과에, 429는 다시 시도', async () => {
  const { aiReason } = require('../src/game-info');
  assert.match(aiReason({ status: 401 }), /키/);
  assert.match(aiReason({ status: 429 }), /너무 많/);
  assert.match(aiReason({ name: 'AbortError' }), /시간 초과/);
  const data = createMemoryGameInfoData({ s: { a: { title: '카탄', geekId: '13' }, b: { title: '아그리콜라', geekId: '31260' } } });
  const bgg = fakeBgg({ 13: { bggName: 'CATAN', description: 'x' }, 31260: { bggName: 'Agricola', description: 'farm' } });
  let n = 0;
  const flaky = async ({ user }) => {
    if (user.includes('CATAN') && n++ === 0) throw Object.assign(new Error('AI 응답 오류 429'), { status: 429 });
    if (user.includes('Agricola')) throw Object.assign(new Error('AI 응답 오류 401 authentication_error'), { status: 401 });
    return AI();
  };
  const r = createGameInfoRoutes({ data, bgg, llm: flaky, translator: fakeTranslator(), httpError, retryDelays: [1] });
  const out = await r.fill('s', { gameIds: ['a', 'b'] });
  assert.equal(out.results[0].summary, 'filled');
  assert.equal(out.results[1].summary, 'failed');
  assert.match(out.results[1].reason, /키/);
});

// 205차: 못 찾은 게임은 기록해 두고, skipMissed면 BGG에 다시 묻지 않음 — 다시 찾기·이름/번호를 바꾸면 다시
test('못 찾은 게임은 infoMiss로 남기고 skipMissed면 건너뜀', async () => {
  const data = createMemoryGameInfoData({ s: {
    c: { title: '이상한게임' },
    d: { title: '아줄' },
  } });
  const bgg = fakeBgg(
    { 230802: { bggName: 'Azul', description: 'Introduced by the Moors...' } },
    { '이상한게임': [], '아줄': [{ id: '230802', name: 'Azul' }] },
  );
  const r = createGameInfoRoutes({ data, bgg, llm: async () => AI(), translator: fakeTranslator(), httpError });
  const out = await r.fill('s', { gameIds: ['c', 'd'], skipMissed: true });
  assert.deepEqual(out.results.map((x) => [x.name, x.summary]), [['notFound', 'noBgg'], ['filled', 'filled']]);
  assert.equal(data.games.s.c.infoMiss.key, '이상한게임|');
  assert.equal(data.games.s.d.infoMiss, undefined);
  assert.deepEqual(bgg.calls.search, ['이상한게임', '아줄']);

  // 두 번째: 못 찾은 c는 BGG 검색 안 함
  const out2 = await r.fill('s', { gameIds: ['c'], skipMissed: true });
  assert.deepEqual([out2.results[0].name, out2.results[0].summary], ['missed', 'missed']);
  assert.equal(bgg.calls.search.length, 2);

  // 다시 찾기(skipMissed 없음)는 다시 검색
  await r.fill('s', { gameIds: ['c'] });
  assert.equal(bgg.calls.search.length, 3);

  // 사장님이 BGG 번호를 넣으면 열쇠가 달라져 skipMissed여도 다시 찾고, 찾으면 기록을 지움
  data.games.s.c.geekId = '230802';
  const out4 = await r.fill('s', { gameIds: ['c'], skipMissed: true });
  assert.deepEqual([out4.results[0].name, out4.results[0].summary], ['filled', 'filled']);
  assert.equal(data.games.s.c.infoMiss, undefined);
});

// 215차: 크레딧이 없거나 키가 막히면 그 요청의 나머지 게임은 AI를 부르지 않음 (이름 채우기는 계속)
test('크레딧 문제면 나머지는 AI 안 부름', async () => {
  const { aiBlocked } = require('../src/game-info');
  assert.equal(aiBlocked({ status: 400, message: 'Your credit balance is too low' }), true);
  assert.equal(aiBlocked({ status: 401 }), true);
  assert.equal(aiBlocked({ status: 429 }), false);
  assert.equal(aiBlocked({ status: 400, message: 'bad request' }), false);
  const games = {}, details = {};
  for (let i = 1; i <= 4; i++) {
    games[`g${i}`] = { title: `게임${i}`, geekId: String(100 + i) };
    details[100 + i] = { bggName: `Game ${i}`, description: 'desc' };
  }
  const data = createMemoryGameInfoData({ s: games });
  let calls = 0;
  const llm = async () => { calls++; throw Object.assign(new Error('Your credit balance is too low'), { status: 400 }); };
  const r = createGameInfoRoutes({ data, bgg: fakeBgg(details), llm, translator: fakeTranslator(), httpError });
  const out = await r.fill('s', { gameIds: ['g1', 'g2', 'g3', 'g4'] });
  assert.ok(calls <= 3, `AI 호출 ${calls}번`);
  assert.ok(out.results.every((x) => x.summary === 'failed' && x.aiBlocked === true && /크레딧/.test(x.reason)));
  assert.ok(out.results.every((x) => x.name === 'filled')); // 영어 이름은 계속
});

// 370차: AI 실패도 infoMiss(kind 'ai')로 남겨 skipMissed면 건너뜀 — 크레딧 문제는 안 남김
test('AI 실패는 kind ai로 기록하고 skipMissed면 건너뜀, 크레딧 문제는 기록 안 함', async () => {
  const data = createMemoryGameInfoData({ s: { a: { title: '가', geekId: '1' }, b: { title: '나', geekId: '2' } } });
  const bgg = fakeBgg({ 1: { bggName: 'A', description: 'desc' }, 2: { bggName: 'B', description: 'desc' } });
  let calls = 0;
  const llm = async () => { calls++; return '이상한 답'; };
  const r = createGameInfoRoutes({ data, bgg, llm, translator: fakeTranslator(), httpError });
  const out = await r.fill('s', { gameIds: ['a'], skipMissed: true });
  assert.equal(out.results[0].summary, 'failed');
  assert.equal(data.games.s.a.infoMiss.kind, 'ai');
  assert.equal(data.games.s.a.bggName, 'A');
  const n = calls;
  const out2 = await r.fill('s', { gameIds: ['a'], skipMissed: true });
  assert.equal(out2.results[0].summary, 'missed');
  assert.equal(calls, n);
  // 다시 시도(skipMissed 없음)는 AI를 다시 부름
  await r.fill('s', { gameIds: ['a'] });
  assert.ok(calls > n);
  // 크레딧 문제는 기록하지 않음
  const llm2 = async () => { throw Object.assign(new Error('Your credit balance is too low'), { status: 400 }); };
  const r2 = createGameInfoRoutes({ data, bgg, llm: llm2, translator: fakeTranslator(), httpError });
  await r2.fill('s', { gameIds: ['b'] });
  assert.equal(data.games.s.b.infoMiss, undefined);
});

// 370차: 게임 골라 다시 쓰기 — includeManual이면 사장님이 쓴 설명도, renewName이면 영어 이름도 다시
test('includeManual·renewName: 골라서 다시 쓰기', async () => {
  const data = createMemoryGameInfoData({ s: {
    a: { title: '아줄', geekId: '230802', bggName: 'Old', description: '내가 쓴 설명', descriptionSource: 'manual' },
    b: { title: '이름없음', bggName: 'Keep', description: 'x', descriptionSource: 'ai' },
  } });
  const bgg = fakeBgg({ 230802: { bggName: 'Azul', description: 'Introduced by the Moors...' } }, { '이름없음': [] });
  const r = createGameInfoRoutes({ data, bgg, llm: async () => AI(), translator: fakeTranslator(), httpError });
  // force만: 사장님이 쓴 설명은 그대로
  const o1 = await r.fill('s', { gameIds: ['a'], force: true });
  assert.equal(o1.results[0].summary, 'had');
  assert.equal(data.games.s.a.bggName, 'Old');
  // includeManual + renewName: 덮어씀
  const o2 = await r.fill('s', { gameIds: ['a'], force: true, includeManual: true, renewName: true });
  assert.deepEqual([o2.results[0].name, o2.results[0].summary], ['filled', 'filled']);
  assert.equal(data.games.s.a.bggName, 'Azul');
  assert.equal(data.games.s.a.descriptionSource, 'ai');
  // renewName인데 BGG에서 못 찾으면 있던 이름 그대로, 못 찾음 기록도 안 남김
  const o3 = await r.fill('s', { gameIds: ['b'], renewName: true, summaries: false });
  assert.equal(o3.results[0].name, 'had');
  assert.equal(data.games.s.b.bggName, 'Keep');
  assert.equal(data.games.s.b.infoMiss, undefined);
});

// 370차: 붙여넣은 자료로 쓰기 — BGG 안 부름, 자료만 AI에 보냄, 영어 이름은 비었을 때만 AI가 채우고 표시
test('sources: 자료로 설명 쓰기(BGG 안 부름), AI 영어 이름 표시, 자료 부족은 실패', async () => {
  const data = createMemoryGameInfoData({ s: {
    a: { title: '탐삭탐정단' },
    b: { title: '머더 미스터리', bggName: 'Real Name' },
    c: { title: '자료없음' },
  } });
  const bgg = fakeBgg({});
  const seen = [];
  const llm = async ({ system, user }) => {
    seen.push({ system, user });
    if (/EMPTY/.test(user)) return JSON.stringify({ error: '자료 부족' });
    return AI({ nameEn: 'Tamsak Detective Agency' });
  };
  const r = createGameInfoRoutes({ data, bgg, llm, translator: fakeTranslator(), httpError });
  const out = await r.fill('s', { gameIds: ['a', 'b', 'c'], force: true, sources: { a: '상자 뒷면: 탐정단이 되어 사건을 풀어요', b: '자료 글', c: 'EMPTY' } });
  assert.equal(bgg.calls.search.length, 0);
  assert.equal(bgg.calls.details.length, 0);
  assert.ok(seen.every((x) => /자료에 있는 내용만/.test(x.system)));
  assert.ok(/상자 뒷면/.test(seen[0].user));
  assert.deepEqual([out.results[0].name, out.results[0].summary], ['aiNamed', 'filled']);
  assert.equal(data.games.s.a.bggName, 'Tamsak Detective Agency');
  assert.equal(data.games.s.a.bggNameAi, true);
  assert.equal(data.games.s.a.descriptionSource, 'material');
  // 영어 이름이 이미 있으면 덮지 않음
  assert.equal(data.games.s.b.bggName, 'Real Name');
  assert.equal(data.games.s.b.bggNameAi, undefined);
  assert.equal(out.results[1].summary, 'filled');
  // 자료 부족
  assert.equal(out.results[2].summary, 'failed');
  assert.match(out.results[2].reason, /자료/);
  // 자료로 쓴 설명은 force만으로는 안 바뀜 (includeManual 있어야)
  const out2 = await r.fill('s', { gameIds: ['a'], force: true });
  assert.equal(out2.results[0].summary, 'had');
});

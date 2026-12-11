'use strict';
// 338차: AI 크레딧 계량·스위치·월 한도 — 네트워크 없이
const test = require('node:test');
const assert = require('node:assert');
const {
  milliOfTokens, milliOfChars, toCredits, monthKey, cleanLimit, cleanFeatureLimits, createCreditMeter, meterLlm, meterTranslator, createMemoryCredits,
} = require('../src/credits');
const { createClaudeTranslator } = require('../src/translate');
const { createGameInfoRoutes, createMemoryGameInfoData, aiBlocked, aiReason } = require('../src/game-info');
const { createHandler } = require('../src/app');
const { createMemoryAttempts } = require('../src/attempts');
const { createMemoryStores } = require('../src/stores');
const { callClaude } = require('../src/ai');

const httpError = (status, code, message) => Object.assign(new Error(message), { status, code });

function meterOf({ features = { aiGameInfo: true, aiTranslate: true, googleTranslate: true }, clock = { t: Date.UTC(2026, 11, 11, 3) } } = {}) {
  const data = createMemoryCredits();
  const meter = createCreditMeter({ data, getFeatures: async () => features, now: () => clock.t, ttlMs: 0, httpError });
  return { data, meter, features, clock };
}

test('크레딧 환산: 토큰·글자 → 밀리크레딧 (1크레딧 = 1000)', () => {
  // Opus 5.5 입력 1,500·출력 1,500 = $0.036 = 36크레딧 (서버 비용 총정리 2-2절의 가정)
  assert.equal(milliOfTokens('claude-opus-5-5', 1500, 1500), 36000);
  assert.equal(toCredits(36000), 36);
  assert.equal(milliOfTokens('claude-sonnet-5-5', 1000, 1000), 12000);
  assert.equal(milliOfTokens('claude-haiku-5-5', 1000, 1000), 600);
  assert.equal(milliOfTokens('claude-opus-5-5-20260101', 1000, 0), 4000); // 날짜가 붙은 이름도
  assert.equal(milliOfTokens('claude-new-9', 1000, 0), 4000); // 모르는 모델은 가장 비싼 값
  assert.equal(milliOfTokens('claude-opus-5-5', 0, 0), 0);
  assert.equal(milliOfChars(1000), 20000); // 구글 번역 1,000자 = 20크레딧
  assert.equal(milliOfChars(0), 0);
});

test('달 키는 서울 시각 기준', () => {
  assert.equal(monthKey(new Date(Date.UTC(2026, 11, 31, 14, 59))), '2026-12'); // 서울 23:59
  assert.equal(monthKey(new Date(Date.UTC(2026, 11, 31, 15, 0))), '2027-01'); // 서울 다음 달 00:00
});

test('한도 값 검사', () => {
  assert.equal(cleanLimit(null, httpError), null);
  assert.equal(cleanLimit(500, httpError), 500);
  assert.equal(cleanLimit('300', httpError), 300);
  assert.equal(cleanLimit(0, httpError), 0);
  for (const bad of [-1, 'abc', NaN, undefined, 1e12, '']) {
    assert.throws(() => cleanLimit(bad, httpError), (e) => e.code === 'INVALID_LIMIT', String(bad));
  }
});

test('한도가 없으면(무제한) 막지 않고 사용량만 기록', async () => {
  const { meter, data } = meterOf();
  await meter.check('s1', 'aiGameInfo');
  await meter.record('s1', 'aiGameInfo', { model: 'claude-opus-5-5', inputTokens: 1500, outputTokens: 1500 });
  await meter.check('s1', 'aiGameInfo'); // 아무리 써도 통과
  const sum = await meter.summary('s1');
  assert.equal(sum.monthlyLimit, null);
  assert.equal(sum.used, 36);
  assert.equal(sum.exhausted, false);
  assert.equal(sum.remaining, null);
  assert.equal(sum.byFeature.aiGameInfo.credits, 36);
  assert.equal(sum.byFeature.aiGameInfo.calls, 1);
  assert.equal(sum.byFeature.aiTranslate.calls, 0);
  assert.equal(sum.inTok, 1500);
  assert.equal(data.usage.size, 1);
});

test('월 한도를 다 쓰면 그 매장만 막힘, 달이 바뀌면 새로 시작', async () => {
  const { meter, clock } = meterOf();
  await meter.setLimit('s1', 50);
  await meter.record('s1', 'aiGameInfo', { model: 'claude-opus-5-5', inputTokens: 1500, outputTokens: 1500 }); // 36
  await meter.check('s1', 'aiGameInfo'); // 36 < 50 통과
  await meter.record('s1', 'aiTranslate', { model: 'claude-sonnet-5-5', inputTokens: 1000, outputTokens: 1000 }); // +12 = 48
  await meter.check('s1', 'aiTranslate'); // 48 < 50 통과
  await meter.record('s1', 'aiTranslate', { chars: 1000 }); // +20 = 68
  for (const f of ['aiGameInfo', 'aiTranslate']) {
    await assert.rejects(meter.check('s1', f), (e) => e.code === 'CREDITS_EXHAUSTED' && e.status === 402 && e.creditBlock === true);
  }
  await meter.check('s2', 'aiGameInfo'); // 다른 매장은 그대로
  const sum = await meter.summary('s1');
  assert.deepEqual([sum.used, sum.monthlyLimit, sum.remaining, sum.exhausted], [68, 50, 0, true]);
  clock.t = Date.UTC(2027, 0, 1, 0, 0); // 다음 달
  await meter.check('s1', 'aiGameInfo');
  assert.equal((await meter.summary('s1')).used, 0);
});

test('한도 0이면 처음부터 못 씀, 한도를 올리면 바로 다시 씀', async () => {
  const { meter } = meterOf();
  await meter.setLimit('s1', 0);
  await assert.rejects(meter.check('s1', 'aiTranslate'), (e) => e.code === 'CREDITS_EXHAUSTED');
  await meter.setLimit('s1', 10);
  await meter.check('s1', 'aiTranslate');
  await meter.setLimit('s1', null);
  await meter.check('s1', 'aiTranslate');
});

test('기능 스위치를 끄면 그 기능만 막힘', async () => {
  const { meter, features } = meterOf({ features: { aiGameInfo: false, aiTranslate: true } });
  await assert.rejects(meter.check('s1', 'aiGameInfo'), (e) => e.code === 'FEATURE_OFF' && e.status === 403 && e.creditBlock === true);
  await meter.check('s1', 'aiTranslate');
  features.aiGameInfo = true;
  await meter.check('s1', 'aiGameInfo');
});

test('매장 정보가 없는 호출은 세지도 막지도 않음', async () => {
  const { meter, data } = meterOf({ features: { aiGameInfo: false } });
  await meter.check(undefined, 'aiGameInfo');
  assert.equal(await meter.record(undefined, 'aiGameInfo', { model: 'claude-opus-5-5', inputTokens: 100, outputTokens: 100 }), 0);
  assert.equal(data.usage.size, 0);
});

test('기록이 실패해도 호출 결과는 그대로', async () => {
  const data = createMemoryCredits();
  data.addUsage = async () => { throw new Error('디스크 꽉 참'); };
  const meter = createCreditMeter({ data, now: () => Date.UTC(2026, 11, 11), httpError });
  const warn = console.warn;
  console.warn = () => {};
  try {
    assert.equal(await meter.record('s1', 'aiGameInfo', { model: 'claude-opus-5-5', inputTokens: 10, outputTokens: 10 }) > 0, true);
  } finally { console.warn = warn; }
});

test('meterLlm: 확인 → 호출 → 응답의 토큰으로 기록. 막히면 호출 안 함', async () => {
  const { meter } = meterOf();
  await meter.setLimit('s1', 40);
  let calls = 0;
  const llm = meterLlm({
    meter, feature: 'aiGameInfo', model: 'claude-opus-5-5',
    call: async ({ onUsage }) => { calls++; onUsage({ input_tokens: 1500, output_tokens: 1500 }); return '답'; },
  });
  assert.equal(await llm({ system: 's', user: 'u', store: 's1' }), '답'); // 36
  assert.equal(await llm({ system: 's', user: 'u', store: 's1' }), '답'); // 36 < 40 이라 한 번 더 (한도를 조금 넘을 수 있음)
  await assert.rejects(llm({ system: 's', user: 'u', store: 's1' }), (e) => e.code === 'CREDITS_EXHAUSTED');
  assert.equal(calls, 2);
  assert.equal((await meter.summary('s1')).used, 72);
  // store가 없으면 그냥 호출만
  assert.equal(await llm({ system: 's', user: 'u' }), '답');
  assert.equal(calls, 3);
});

test('meterLlm: usage가 없으면 글자 수로 어림해 기록', async () => {
  const { meter } = meterOf();
  const llm = meterLlm({ meter, feature: 'aiTranslate', model: 'claude-sonnet-5-5', call: async () => 'x'.repeat(1000) });
  await llm({ system: 'a'.repeat(500), user: 'b'.repeat(500), store: 's1' });
  const sum = await meter.summary('s1');
  assert.equal(sum.inTok, 700);
  assert.equal(sum.outTok, 700);
  assert.ok(sum.used > 0);
});

test('callClaude: onUsage에 응답의 usage를 넘김, 안 줘도 예전처럼 동작', async () => {
  const fetchImpl = async () => ({ ok: true, json: async () => ({ content: [{ type: 'text', text: '안녕' }], usage: { input_tokens: 12, output_tokens: 3 } }) });
  let got = null;
  assert.equal(await callClaude({ apiKey: 'k', model: 'm', system: 's', user: 'u', fetchImpl, onUsage: (u) => { got = u; } }), '안녕');
  assert.deepEqual(got, { input_tokens: 12, output_tokens: 3 });
  assert.equal(await callClaude({ apiKey: 'k', model: 'm', system: 's', user: 'u', fetchImpl }), '안녕');
});

test('meterTranslator: 글자 수를 크레딧으로 셈, 한도가 끝나면 번역 안 함', async () => {
  const { meter } = meterOf();
  await meter.setLimit('s1', 1);
  let calls = 0;
  const tr = meterTranslator({ meter, feature: 'aiTranslate', translate: async (texts) => { calls++; return texts.map((t) => `[x]${t}`); } });
  assert.deepEqual(await tr(['가나다', '라마'], 'en', { store: 's1' }), ['[x]가나다', '[x]라마']);
  assert.equal((await meter.summary('s1')).chars, 5);
  assert.equal((await meter.summary('s1')).byFeature.aiTranslate.credits, 0.1); // 5자 × 0.02
  await tr(['가'.repeat(100)], 'en', { store: 's1' }); // 한도(1)는 아직 안 넘었으니 통과 → 2.1크레딧
  await assert.rejects(tr(['나'], 'en', { store: 's1' }), (e) => e.code === 'CREDITS_EXHAUSTED');
  assert.equal(calls, 2);
});

test('Claude 번역기: Claude가 막히면(꺼짐·한도) 구글로, 구글도 막히면 그 에러가 그대로 나감', async () => {
  const blockedErr = Object.assign(new Error('이번 달 자동 번역(Claude) 크레딧을 모두 썼어요.'), { status: 402, code: 'FEATURE_CREDITS_EXHAUSTED', creditBlock: true });
  let fallbackCalls = 0;
  const seenCtx = [];
  const fallback = async (texts, target, ctx) => { fallbackCalls++; seenCtx.push(ctx && ctx.store); return texts.map((t) => `[g]${t}`); };
  const seen = [];
  const blocked = createClaudeTranslator({ llm: async (a) => { seen.push(a.store); throw blockedErr; }, fallback });
  assert.deepEqual(await blocked(['안녕'], 'en', { store: 's1' }), ['[g]안녕']); // 341차: 구글로 이어 번역
  assert.equal(fallbackCalls, 1);
  assert.deepEqual(seen, ['s1']); // 매장을 llm까지 넘김
  assert.deepEqual(seenCtx, ['s1']); // 구글에도 매장을 넘겨 거기서 따로 셈·막음
  // 구글도 막히면(스위치·한도) 그 에러가 그대로
  const googleBlocked = Object.assign(new Error('구글 번역이 꺼져 있어요.'), { status: 403, code: 'FEATURE_OFF', creditBlock: true });
  const both = createClaudeTranslator({ llm: async () => { throw blockedErr; }, fallback: async () => { throw googleBlocked; } });
  await assert.rejects(both(['안녕'], 'en', { store: 's1' }), (e) => e.code === 'FEATURE_OFF' && e.creditBlock === true);
  // 다른 이유로 실패하면 예전처럼 구글로
  const flaky = createClaudeTranslator({ llm: async () => { throw new Error('AI 응답 오류 500'); }, fallback });
  assert.deepEqual(await flaky(['안녕'], 'en', { store: 's1' }), ['[g]안녕']);
  assert.equal(fallbackCalls, 2);
});

test('번역 두 가지는 따로: 구글 번역 스위치·한도가 Claude 번역과 별개', async () => {
  const { meter } = meterOf();
  await meter.setLimits('s1', { featureLimits: { googleTranslate: 3 } });
  const tr = meterTranslator({ meter, feature: 'googleTranslate', translate: async (texts) => texts.map((t) => `[g]${t}`) });
  await tr(['12345678'], 'en', { store: 's1' }); // 8자 = 0.16크레딧 — 한도 3 전
  const big = 'x'.repeat(200); // 4크레딧 → 합 4.16 ≥ 3
  await tr([big], 'en', { store: 's1' });
  await assert.rejects(tr(['안녕'], 'en', { store: 's1' }), (e) => e.code === 'FEATURE_CREDITS_EXHAUSTED' && /구글 번역/.test(e.message));
  await meter.check('s1', 'aiTranslate'); // Claude 번역은 그대로
  await meter.check('s1', 'aiGameInfo');
  const sum = await meter.summary('s1');
  assert.equal(sum.byFeature.googleTranslate.credits, 4.2);
  assert.equal(sum.byFeature.aiTranslate.credits, 0);
  assert.equal(sum.byFeature.googleTranslate.exhausted, true);
  // 구글 번역 스위치만 끄기
  const off = meterOf({ features: { aiGameInfo: true, aiTranslate: true, googleTranslate: false } });
  await assert.rejects(off.meter.check('s1', 'googleTranslate'), (e) => e.code === 'FEATURE_OFF' && /구글 번역/.test(e.message));
  await off.meter.check('s1', 'aiTranslate');
});

test('게임 설명 AI: 크레딧 끝/기능 꺼짐이면 그 자리에서 AI를 멈추고 이유를 보여 줌', () => {
  const e = Object.assign(new Error('이번 달 AI 크레딧을 모두 썼어요.'), { status: 402, code: 'CREDITS_EXHAUSTED', creditBlock: true });
  assert.equal(aiBlocked(e), true);
  assert.equal(aiReason(e), '이번 달 AI 크레딧을 모두 썼어요.');
  const off = Object.assign(new Error('게임 설명 AI이 꺼져 있어요.'), { status: 403, code: 'FEATURE_OFF', creditBlock: true });
  assert.equal(aiReason(off), '게임 설명 AI이 꺼져 있어요.'); // 403이어도 '키가 틀렸어요'가 아님
  assert.equal(aiBlocked(new Error('그냥 오류')), false);
});

test('게임 설명 AI: 한도가 끝나면 남은 게임은 AI를 안 부르고 매장을 llm까지 넘김', async () => {
  const data = createMemoryGameInfoData({ s: {
    a: { title: '가', geekId: '1' }, b: { title: '나', geekId: '2' }, c: { title: '다', geekId: '3' }, d: { title: '라', geekId: '4' }, e: { title: '마', geekId: '5' },
  } });
  const bgg = {
    async search() { return []; },
    async fetchDetailsBatch(ids) { return new Map(ids.map((id) => [id, { bggName: `G${id}`, description: '이것은 충분히 긴 BGG 영어 설명입니다. '.repeat(5), altNames: [] }])); },
  };
  const stores = [];
  const err = Object.assign(new Error('이번 달 AI 크레딧을 모두 썼어요.'), { status: 402, code: 'CREDITS_EXHAUSTED', creditBlock: true });
  const llm = async ({ store }) => { stores.push(store); throw err; };
  const r = createGameInfoRoutes({ data, bgg, llm, translator: null, httpError, retryDelays: [] });
  const out = await r.fill('s', { gameIds: ['a', 'b', 'c', 'd', 'e'] });
  assert.equal(stores.length, 3); // 동시에 시작한 3개까지만 부르고, 막힌 걸 안 뒤로는 안 부름 (d·e)
  assert.ok(stores.every((x) => x === 's'));
  assert.ok(out.results.every((x) => x.summary === 'failed' && x.aiBlocked === true && /크레딧/.test(x.reason)));
});

// ── 운영자 API ──
function makeHandler(credits) {
  const stores = createMemoryStores({ platform6: { name: '플랫폼6', account: { padPassword: 'p', pin: '123456', webPassword: 'w' }, rooms: 11 }, cafe2: { name: '새 카페', account: {}, rooms: 3 } });
  const h = createHandler({
    bgg: {}, stores, verifyIdToken: async (t) => { if (t === 'ops-token') return { uid: 'ops', ops: true }; if (t === 'admin-token') return { uid: 'admin-web.platform6', admin: true, store: 'platform6' }; throw new Error('bad'); },
    createToken: async () => 'x', attempts: createMemoryAttempts(), credits,
    ops: { async verify() { return true; } },
  });
  return { h, stores };
}
const call = (h, method, path, { body, query, token = 'ops-token' } = {}) => h({
  method, path, query: query || {}, body, headers: token ? { authorization: `Bearer ${token}` } : {},
});

test('운영자 API: 매장별 월 한도·사용량·스위치', async () => {
  const { meter } = meterOf();
  const { h } = makeHandler(meter);
  await meter.record('platform6', 'aiGameInfo', { model: 'claude-opus-5-5', inputTokens: 1500, outputTokens: 1500 });

  let r = await call(h, 'GET', '/api/ops/credits');
  assert.equal(r.status, 200);
  const p6 = r.body.stores.find((s) => s.id === 'platform6');
  assert.equal(p6.used, 36);
  assert.equal(p6.monthlyLimit, null);
  assert.deepEqual(p6.features, { aiGameInfo: true, aiTranslate: true, googleTranslate: true }); // 기본 켜짐 — 예전 매장 그대로
  assert.equal(r.body.stores.length, 2);
  r = await call(h, 'GET', '/api/ops/credits', { query: { storeId: 'cafe2' } });
  assert.deepEqual(r.body.stores.map((s) => s.id), ['cafe2']);

  r = await call(h, 'POST', '/api/ops/store-credits', { body: { storeId: 'cafe2', monthlyLimit: 300 } });
  assert.deepEqual([r.status, r.body.monthlyLimit], [200, 300]);
  r = await call(h, 'GET', '/api/ops/credits', { query: { storeId: 'cafe2' } });
  assert.equal(r.body.stores[0].monthlyLimit, 300);
  r = await call(h, 'POST', '/api/ops/store-credits', { body: { storeId: 'cafe2', monthlyLimit: null } });
  assert.equal(r.body.monthlyLimit, null);
  assert.equal((await call(h, 'POST', '/api/ops/store-credits', { body: { storeId: 'cafe2', monthlyLimit: -5 } })).body.error, 'INVALID_LIMIT');
  assert.equal((await call(h, 'POST', '/api/ops/store-credits', { body: { storeId: 'cafe2' } })).status, 400);
  assert.equal((await call(h, 'POST', '/api/ops/store-credits', { body: { storeId: 'nope-store', monthlyLimit: 5 } })).status, 404);

  // 스위치는 기존 store-features로 (운영자만)
  r = await call(h, 'POST', '/api/ops/store-features', { body: { storeId: 'cafe2', aiGameInfo: false } });
  assert.equal(r.body.features.aiGameInfo, false);
  assert.equal(r.body.features.aiTranslate, true);
  // 사장님(관리자)은 못 바꿈, 운영자 아닌 사람은 크레딧 API도 못 봄
  r = await call(h, 'POST', '/api/store/features', { body: { aiGameInfo: true }, token: 'admin-token' });
  assert.equal(r.status, 403);
  assert.equal((await call(h, 'GET', '/api/ops/credits', { token: 'admin-token' })).status, 403);
  assert.equal((await call(h, 'POST', '/api/ops/store-credits', { body: { storeId: 'cafe2', monthlyLimit: 1 }, token: 'admin-token' })).status, 403);
});

test('크레딧 연결이 없으면(예전 배포) 운영자 API는 빈 값', async () => {
  const { h } = makeHandler(null);
  const r = await call(h, 'GET', '/api/ops/credits');
  assert.deepEqual([r.status, r.body.stores], [200, []]);
  assert.equal((await call(h, 'POST', '/api/ops/store-credits', { body: { storeId: 'cafe2', monthlyLimit: 5 } })).status, 503);
});

// ── 340차: 기능(API)별 한도 ──

test('기능별 한도 검사: 모르는 기능·이상한 값은 에러, null은 지움', () => {
  assert.deepEqual(cleanFeatureLimits({ aiGameInfo: 100, aiTranslate: null, googleTranslate: 5 }, httpError), { aiGameInfo: 100, aiTranslate: null, googleTranslate: 5 });
  assert.deepEqual(cleanFeatureLimits({ aiGameInfo: '40' }, httpError), { aiGameInfo: 40 });
  assert.throws(() => cleanFeatureLimits({ nope: 5 }, httpError), (e) => e.code === 'INVALID_FEATURE');
  assert.throws(() => cleanFeatureLimits({ aiGameInfo: -1 }, httpError), (e) => e.code === 'INVALID_LIMIT');
  for (const bad of [null, 5, 'x', []]) assert.throws(() => cleanFeatureLimits(bad, httpError), (e) => e.code === 'INVALID_LIMIT', String(bad));
});

test('기능별 한도: 그 기능만 막히고 다른 기능·다른 매장은 그대로', async () => {
  const { meter } = meterOf();
  await meter.setLimits('s1', { featureLimits: { aiGameInfo: 40 } });
  await meter.record('s1', 'aiGameInfo', { model: 'claude-opus-5-5', inputTokens: 1500, outputTokens: 1500 }); // 36
  await meter.check('s1', 'aiGameInfo'); // 36 < 40
  await meter.record('s1', 'aiGameInfo', { model: 'claude-opus-5-5', inputTokens: 1500, outputTokens: 1500 }); // 72 ≥ 40
  await assert.rejects(meter.check('s1', 'aiGameInfo'), (e) => e.code === 'FEATURE_CREDITS_EXHAUSTED' && e.status === 402 && e.creditBlock === true && /게임 설명 AI/.test(e.message));
  await meter.check('s1', 'aiTranslate'); // 번역은 한도 없음 → 계속 씀
  await meter.check('s2', 'aiGameInfo'); // 다른 매장은 그대로
  const sum = await meter.summary('s1');
  assert.equal(sum.exhausted, false); // 전체 한도는 안 정함
  assert.deepEqual(sum.featureLimits, { aiGameInfo: 40, aiTranslate: null, googleTranslate: null });
  assert.deepEqual([sum.byFeature.aiGameInfo.limit, sum.byFeature.aiGameInfo.exhausted, sum.byFeature.aiGameInfo.remaining], [40, true, 0]);
  assert.deepEqual([sum.byFeature.aiTranslate.limit, sum.byFeature.aiTranslate.exhausted, sum.byFeature.aiTranslate.remaining], [null, false, null]);
});

test('기능별 한도 0이면 그 기능만 처음부터 못 씀, 지우면(null) 다시 씀', async () => {
  const { meter } = meterOf();
  await meter.setLimits('s1', { featureLimits: { aiTranslate: 0 } });
  await assert.rejects(meter.check('s1', 'aiTranslate'), (e) => e.code === 'FEATURE_CREDITS_EXHAUSTED');
  await meter.check('s1', 'aiGameInfo');
  const now = await meter.setLimits('s1', { featureLimits: { aiTranslate: null } });
  assert.deepEqual(now, { monthlyLimit: null, featureLimits: {} });
  await meter.check('s1', 'aiTranslate');
});

test('전체 한도와 기능별 한도가 둘 다 걸림 — 전체가 먼저, 달이 바뀌면 새로 시작', async () => {
  const { meter, clock } = meterOf();
  await meter.setLimits('s1', { monthlyLimit: 50, featureLimits: { aiGameInfo: 30, aiTranslate: 100 } });
  await meter.record('s1', 'aiTranslate', { chars: 2000 }); // 40 — 번역 한도(100)는 안 넘었고 전체(50)도 안 넘음
  await meter.check('s1', 'aiTranslate');
  await meter.record('s1', 'aiTranslate', { chars: 1000 }); // 60 ≥ 전체 50
  await assert.rejects(meter.check('s1', 'aiGameInfo'), (e) => e.code === 'CREDITS_EXHAUSTED'); // 게임 설명은 자기 한도(30) 전이지만 전체가 끝남
  await assert.rejects(meter.check('s1', 'aiTranslate'), (e) => e.code === 'CREDITS_EXHAUSTED');
  clock.t = Date.UTC(2027, 0, 1, 0, 0);
  await meter.check('s1', 'aiGameInfo');
  await meter.check('s1', 'aiTranslate');
});

test('setLimits: 안 보낸 쪽은 그대로, 잘못된 값이면 아무것도 저장하지 않음', async () => {
  const { meter } = meterOf();
  await meter.setLimits('s1', { monthlyLimit: 500, featureLimits: { aiGameInfo: 200 } });
  let now = await meter.setLimits('s1', { featureLimits: { aiTranslate: 30 } });
  assert.deepEqual(now, { monthlyLimit: 500, featureLimits: { aiGameInfo: 200, aiTranslate: 30 } });
  now = await meter.setLimits('s1', { monthlyLimit: null });
  assert.deepEqual(now, { monthlyLimit: null, featureLimits: { aiGameInfo: 200, aiTranslate: 30 } });
  await assert.rejects(meter.setLimits('s1', { monthlyLimit: 7, featureLimits: { nope: 1 } }), (e) => e.code === 'INVALID_FEATURE');
  assert.deepEqual(await meter.setLimits('s1', {}), { monthlyLimit: null, featureLimits: { aiGameInfo: 200, aiTranslate: 30 } }); // 7이 저장되지 않음
});

test('운영자 API: 기능별 한도 저장·조회·검사', async () => {
  const { meter } = meterOf();
  const { h } = makeHandler(meter);
  let r = await call(h, 'POST', '/api/ops/store-credits', { body: { storeId: 'cafe2', monthlyLimit: 300, featureLimits: { aiGameInfo: 120, aiTranslate: null } } });
  assert.deepEqual([r.status, r.body.monthlyLimit, r.body.featureLimits], [200, 300, { aiGameInfo: 120 }]);
  r = await call(h, 'GET', '/api/ops/credits', { query: { storeId: 'cafe2' } });
  const s = r.body.stores[0];
  assert.equal(s.monthlyLimit, 300);
  assert.deepEqual(s.featureLimits, { aiGameInfo: 120, aiTranslate: null, googleTranslate: null });
  assert.equal(s.byFeature.aiGameInfo.limit, 120);
  assert.equal(s.byFeature.aiTranslate.limit, null);
  // 기능별만 보내도 전체 한도는 그대로
  r = await call(h, 'POST', '/api/ops/store-credits', { body: { storeId: 'cafe2', featureLimits: { aiGameInfo: null } } });
  assert.deepEqual([r.body.monthlyLimit, r.body.featureLimits], [300, {}]);
  assert.equal((await call(h, 'POST', '/api/ops/store-credits', { body: { storeId: 'cafe2', featureLimits: { nope: 1 } } })).body.error, 'INVALID_FEATURE');
  assert.equal((await call(h, 'POST', '/api/ops/store-credits', { body: { storeId: 'cafe2', featureLimits: { aiGameInfo: -3 } } })).body.error, 'INVALID_LIMIT');
  assert.equal((await call(h, 'POST', '/api/ops/store-credits', { body: { storeId: 'cafe2', featureLimits: 'x' } })).status, 400);
  assert.equal((await call(h, 'POST', '/api/ops/store-credits', { body: { storeId: 'cafe2', featureLimits: { aiGameInfo: 5 } }, token: 'admin-token' })).status, 403);
});

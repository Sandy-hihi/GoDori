'use strict';
// AI 크레딧 계량 (338차) — Claude·번역 호출을 '크레딧'이라는 우리 기준 하나로 세고, 매장별 스위치·월 한도로 막는다.
//
//  ■ 크레딧 단위
//    1 크레딧 = 원가 약 $0.001. 정수로 저장하려고 1,000분의 1(밀리크레딧)을 쓴다.
//      Claude   밀리크레딧 = 입력 토큰 × 입력 단가($/백만 토큰) + 출력 토큰 × 출력 단가   (예: Opus 5.5 입력 1,500·출력 1,500 = 36크레딧)
//      구글 번역  밀리크레딧 = 글자 수 × 20                                              (백만 자 $20 → 한 글자 0.02크레딧)
//    ★단가는 'MODEL_RATES'에서 한 곳만 고친다. 처음 값은 메뉴얼 모음\서버 비용 총정리.md 1절(2026-12-09)에서 옮김.
//
//  ■ 저장 (서버만 — firestore.rules에 안 적힌 곳은 막혀 있음)
//    stores/{매장}/private/credits          { monthlyLimit: 숫자(크레딧) | null(무제한), featureLimits: { aiGameInfo?: 숫자, aiTranslate?: 숫자 }, updatedAt }   ← 한도. 문서가 없으면 무제한
//                                           (340차) featureLimits = 기능(API)별 월 한도. 없는 기능은 그 기능만의 한도 없음 — 전체 한도(monthlyLimit)와 따로 둘 다 걸림
//    stores/{매장}/usageMonthly/{YYYY-MM}   { month, milli, calls, inTok, outTok, chars, f_<기능>_milli, f_<기능>_calls }   ← 달마다 새로(서울 시각)
//    기능 스위치는 stores/{매장}.features.aiGameInfo · aiTranslate · googleTranslate (stores.js FEATURE_DEFAULTS — 기본 켜짐)
//
//  ■ 막는 규칙
//    호출 직전 check(): 기능이 꺼졌으면 FEATURE_OFF(403), 이번 달 전체 사용량 ≥ 전체 한도면 CREDITS_EXHAUSTED(402),
//      (340차) 그 기능의 이번 달 사용량 ≥ 그 기능의 한도면 FEATURE_CREDITS_EXHAUSTED(402) — 다른 기능은 계속 씀.
//    호출 직후 record(): 쓴 만큼 더함. → 동시에 몇 건이 겹치면 한도를 조금(호출 몇 번 분량) 넘을 수 있음.
//    한도가 없는(무제한) 매장도 사용량은 기록한다 — 한도가 없다고 기능이 바뀌지는 않음(기존 매장 영향 없음).
//    매장 정보(store)가 없는 호출(AI 추천 등)은 세지도 막지도 않는다.
//
//  ■ 비용(Firestore): 매장·인스턴스마다 30초 기억 → 기능 확인 2 + 한도 1 + 사용량 1 읽기를 30초에 한 번. 호출 한 번마다 쓰기 1.

const MILLI = 1000;
const USD_PER_CREDIT = 0.001;

// 백만 토큰당 USD (입력·출력)
const MODEL_RATES = {
  'claude-opus-5-5': { in: 4, out: 20 },
  'claude-sonnet-5-5': { in: 2, out: 10 },
  'claude-haiku-5-5': { in: 0.1, out: 0.5 },
};
const FALLBACK_RATE = MODEL_RATES['claude-opus-5-5']; // 모르는 모델은 가장 비싼 값으로 (모자라게 세지 않도록)
const GOOGLE_MILLI_PER_CHAR = 20; // 백만 자 $20

// 스위치로 켜고 끄는 AI 기능 (stores.js FEATURE_DEFAULTS와 같은 이름)
const AI_FEATURES = {
  aiGameInfo: '게임 설명 AI',
  aiTranslate: '자동 번역(Claude)',
  googleTranslate: '구글 번역', // 341차: Claude 번역과 따로 — 스위치·한도·사용량이 각각. 구글만 쓰는 매장·Claude가 실패했을 때의 대체
};

const MAX_LIMIT = 100_000_000; // 크레딧 (입력 실수 막기)

function rateOf(model) {
  const m = String(model || '');
  const key = Object.keys(MODEL_RATES).find((k) => m === k || m.startsWith(`${k}-`));
  return key ? MODEL_RATES[key] : FALLBACK_RATE;
}

/** Claude 호출 한 번의 밀리크레딧 (토큰 → 크레딧) */
function milliOfTokens(model, inputTokens, outputTokens) {
  const r = rateOf(model);
  const v = Math.max(0, Number(inputTokens) || 0) * r.in + Math.max(0, Number(outputTokens) || 0) * r.out;
  return v > 0 ? Math.max(1, Math.round(v)) : 0;
}

/** 구글 번역 글자 수 → 밀리크레딧 */
function milliOfChars(chars) {
  const n = Math.max(0, Number(chars) || 0);
  return n > 0 ? Math.max(1, Math.round(n * GOOGLE_MILLI_PER_CHAR)) : 0;
}

const toCredits = (milli) => Math.round(((Number(milli) || 0) / MILLI) * 10) / 10; // 화면용: 소수 첫째 자리

// 서울 시각 기준 'YYYY-MM' (달이 바뀌면 사용량이 새로 시작)
function monthKey(date = new Date()) {
  return new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Seoul' }).format(date).slice(0, 7);
}

function blockedError(status, code, message) {
  return Object.assign(new Error(message), { status, code, creditBlock: true });
}
const isCreditBlock = (e) => !!(e && e.creditBlock);

// 운영자가 보낸 한도 값 → 숫자(크레딧) 또는 null(무제한). 이상한 값은 에러
function cleanLimit(v, httpError) {
  if (v === null) return null;
  const n = typeof v === 'string' && v.trim() !== '' ? Number(v) : v;
  if (typeof n !== 'number' || !Number.isFinite(n) || n < 0 || n > MAX_LIMIT) {
    throw httpError(400, 'INVALID_LIMIT', `한도는 0 이상 ${MAX_LIMIT.toLocaleString('en-US')} 이하 숫자이거나 비워 두세요(무제한).`);
  }
  return Math.round(n);
}

// (340차) 기능별 한도 { aiGameInfo: 숫자|null, ... } → 검사한 같은 모양. 모르는 기능 이름·이상한 값은 에러. null = 그 기능 한도 없음(지움)
function cleanFeatureLimits(v, httpError) {
  if (!v || typeof v !== 'object' || Array.isArray(v)) throw httpError(400, 'INVALID_LIMIT', '기능별 한도는 { 기능이름: 숫자 또는 null } 모양이어야 해요.');
  const out = {};
  for (const [k, n] of Object.entries(v)) {
    if (!Object.prototype.hasOwnProperty.call(AI_FEATURES, k)) throw httpError(400, 'INVALID_FEATURE', `모르는 기능이에요: ${String(k).slice(0, 40)}`);
    out[k] = cleanLimit(n === undefined ? null : n, httpError);
  }
  return out;
}

/**
 * data: { getLimits(store) → { monthlyLimit: 숫자|null, featureLimits: {기능: 숫자} }, setLimit(store, 숫자|null), setFeatureLimits(store, {기능: 숫자|null}),
 *         getUsage(store, month) → {milli, calls, ...}|null,
 *         addUsage(store, month, { feature, milli, calls, inTok, outTok, chars }) }
 * getFeatures: async (store) → { aiGameInfo, aiTranslate, ... } | null
 */
function createCreditMeter({ data, getFeatures = async () => null, now = () => Date.now(), ttlMs = 30_000, httpError = (s, c, m) => Object.assign(new Error(m), { status: s, code: c }) }) {
  const cache = new Map(); // store → { at, month, features, limit, featureLimits, milli, fMilli }

  async function load(store) {
    const month = monthKey(new Date(now()));
    const hit = cache.get(store);
    if (hit && hit.month === month && now() - hit.at < ttlMs) return hit;
    const [features, limits, usage] = await Promise.all([getFeatures(store), data.getLimits(store), data.getUsage(store, month)]);
    const u = usage || {};
    const fMilli = {};
    for (const f of Object.keys(AI_FEATURES)) fMilli[f] = Number(u[`f_${f}_milli`] || 0);
    const s = {
      at: now(), month, features: features || {},
      limit: limits && typeof limits.monthlyLimit === 'number' ? limits.monthlyLimit : null,
      featureLimits: (limits && limits.featureLimits) || {},
      milli: Number(u.milli || 0), fMilli,
    };
    cache.set(store, s);
    return s;
  }

  const invalidate = (store) => { if (store) cache.delete(store); else cache.clear(); };

  /** 호출 직전 — 기능이 꺼졌거나 한도를 다 썼으면 에러 (creditBlock) */
  async function check(store, feature) {
    if (!store) return;
    const s = await load(store);
    if (s.features[feature] === false) {
      throw blockedError(403, 'FEATURE_OFF', `${AI_FEATURES[feature] || 'AI 기능'}이 꺼져 있어요. 운영자에게 문의해 주세요.`);
    }
    if (s.limit != null && s.milli >= s.limit * MILLI) {
      throw blockedError(402, 'CREDITS_EXHAUSTED', '이번 달 AI 크레딧을 모두 썼어요. 다음 달 1일에 다시 채워져요. (급하면 운영자에게 문의해 주세요)');
    }
    const fl = s.featureLimits[feature];
    if (typeof fl === 'number' && (s.fMilli[feature] || 0) >= fl * MILLI) { // 340차: 이 기능만의 월 한도
      throw blockedError(402, 'FEATURE_CREDITS_EXHAUSTED', `이번 달 ${AI_FEATURES[feature] || 'AI 기능'} 크레딧을 모두 썼어요. 다음 달 1일에 다시 채워져요. (급하면 운영자에게 문의해 주세요)`);
    }
  }

  /** 호출 직후 — 쓴 만큼 더함. 기록이 실패해도 호출 결과는 그대로(경고만) */
  async function record(store, feature, { model, inputTokens = 0, outputTokens = 0, chars = 0, milli = null } = {}) {
    if (!store) return 0;
    const m = milli != null ? milli : (chars > 0 && !inputTokens && !outputTokens ? milliOfChars(chars) : milliOfTokens(model, inputTokens, outputTokens));
    if (!m) return 0;
    const hit = cache.get(store);
    if (hit) { // 같은 인스턴스 안에서는 바로 반영
      hit.milli += m;
      if (hit.fMilli) hit.fMilli[feature] = (hit.fMilli[feature] || 0) + m;
    }
    try {
      await data.addUsage(store, monthKey(new Date(now())), { feature, milli: m, calls: 1, inTok: Math.round(inputTokens) || 0, outTok: Math.round(outputTokens) || 0, chars: Math.round(chars) || 0 });
    } catch (e) {
      console.warn('[크레딧] 기록 실패', store, e && e.message);
    }
    return m;
  }

  /** 운영자 화면용 — 한 매장의 이번 달 요약 (캐시를 안 쓰고 새로 읽음) */
  async function summary(store, features = null) {
    const month = monthKey(new Date(now()));
    const [limits, usage] = await Promise.all([data.getLimits(store), data.getUsage(store, month)]);
    const u = usage || {};
    const fl = (limits && limits.featureLimits) || {};
    const byFeature = {};
    const featureLimits = {};
    for (const f of Object.keys(AI_FEATURES)) {
      const fm = Number(u[`f_${f}_milli`] || 0);
      const flim = typeof fl[f] === 'number' ? fl[f] : null; // 340차: 기능별 한도
      featureLimits[f] = flim;
      byFeature[f] = {
        credits: toCredits(fm), calls: Number(u[`f_${f}_calls`] || 0),
        limit: flim,
        remaining: flim == null ? null : Math.max(0, Math.round((flim - toCredits(fm)) * 10) / 10),
        exhausted: flim != null && fm >= flim * MILLI,
      };
    }
    const lim = limits && typeof limits.monthlyLimit === 'number' ? limits.monthlyLimit : null;
    const used = toCredits(u.milli);
    return {
      store, month, monthlyLimit: lim, used,
      remaining: lim == null ? null : Math.max(0, Math.round((lim - used) * 10) / 10),
      exhausted: lim != null && Number(u.milli || 0) >= lim * MILLI,
      calls: Number(u.calls || 0), inTok: Number(u.inTok || 0), outTok: Number(u.outTok || 0), chars: Number(u.chars || 0),
      byFeature, featureLimits,
      ...(features ? { features: Object.fromEntries(Object.keys(AI_FEATURES).map((f) => [f, features[f] !== false])) } : {}),
    };
  }

  async function setLimit(store, value) {
    const limit = cleanLimit(value, httpError);
    await data.setLimit(store, limit);
    invalidate(store);
    return limit;
  }

  /** 340차: 전체 한도·기능별 한도를 한 번에 — 둘 다 검사한 뒤에 저장. 안 보낸 쪽은 그대로. 반환: 지금 값 { monthlyLimit, featureLimits } */
  async function setLimits(store, { monthlyLimit, featureLimits } = {}) {
    const m = monthlyLimit !== undefined ? cleanLimit(monthlyLimit, httpError) : undefined;
    const f = featureLimits !== undefined ? cleanFeatureLimits(featureLimits, httpError) : undefined;
    if (m !== undefined) await data.setLimit(store, m);
    if (f !== undefined && Object.keys(f).length) await data.setFeatureLimits(store, f);
    invalidate(store);
    return data.getLimits(store);
  }

  return { check, record, summary, setLimit, setLimits, invalidate };
}

// ── 호출을 감싸는 도우미 (한 곳에서 세기) ──

/**
 * Claude 호출 감싸기. call({ system, user, onUsage }) → 글. 반환: async ({ system, user, store }) → 글
 * onUsage(usage)에 Anthropic 응답의 usage({input_tokens, output_tokens})가 옴. 없으면 글자 수로 어림(한국어 1글자 ≈ 0.7토큰 → 올려서 계산).
 */
function meterLlm({ meter, feature, model, call }) {
  return async ({ system, user, store }) => {
    if (meter && store) await meter.check(store, feature);
    let usage = null;
    const text = await call({ system, user, onUsage: (u) => { usage = u; } });
    if (meter && store) {
      const input = usage && Number.isFinite(usage.input_tokens) ? usage.input_tokens : Math.ceil((String(system || '').length + String(user || '').length) * 0.7);
      const output = usage && Number.isFinite(usage.output_tokens) ? usage.output_tokens : Math.ceil(String(text || '').length * 0.7);
      await meter.record(store, feature, { model, inputTokens: input, outputTokens: output });
    }
    return text;
  };
}

/** 구글 번역 감싸기. translate(texts, target) → texts. 반환: async (texts, target, { store }) → texts */
function meterTranslator({ meter, feature, translate }) {
  if (!translate) return translate;
  return async (texts, target, ctx = {}) => {
    const store = ctx && ctx.store;
    if (meter && store) await meter.check(store, feature);
    const out = await translate(texts, target, ctx);
    if (meter && store) await meter.record(store, feature, { chars: texts.reduce((n, t) => n + String(t || '').length, 0) });
    return out;
  };
}

// ── 저장소 ──

function createFirestoreCredits(db) {
  const { FieldValue } = require('firebase-admin/firestore');
  const limitRef = (s) => db.collection('stores').doc(s).collection('private').doc('credits');
  const usageRef = (s, month) => db.collection('stores').doc(s).collection('usageMonthly').doc(month);
  return {
    async getLimit(store) {
      const d = await limitRef(store).get();
      const v = d.exists ? d.get('monthlyLimit') : null;
      return typeof v === 'number' ? v : null;
    },
    async getLimits(store) { // 한 번 읽어 전체 한도 + 기능별 한도 (340차)
      const d = await limitRef(store).get();
      const featureLimits = {};
      if (d.exists) {
        const f = d.get('featureLimits');
        if (f && typeof f === 'object') for (const [k, n] of Object.entries(f)) if (typeof n === 'number') featureLimits[k] = n;
      }
      const v = d.exists ? d.get('monthlyLimit') : null;
      return { monthlyLimit: typeof v === 'number' ? v : null, featureLimits };
    },
    async setLimit(store, limit) {
      await limitRef(store).set({ monthlyLimit: limit, updatedAt: FieldValue.serverTimestamp() }, { merge: true });
    },
    async setFeatureLimits(store, map) { // { 기능: 숫자|null } — null이면 그 기능 한도를 지움
      const upd = {};
      for (const [k, n] of Object.entries(map)) upd[k] = n == null ? FieldValue.delete() : n;
      await limitRef(store).set({ featureLimits: upd, updatedAt: FieldValue.serverTimestamp() }, { merge: true });
    },
    async getUsage(store, month) {
      const d = await usageRef(store, month).get();
      return d.exists ? d.data() : null;
    },
    async addUsage(store, month, { feature, milli, calls, inTok, outTok, chars }) {
      const inc = (n) => FieldValue.increment(n);
      await usageRef(store, month).set({
        month, milli: inc(milli), calls: inc(calls), inTok: inc(inTok), outTok: inc(outTok), chars: inc(chars),
        [`f_${feature}_milli`]: inc(milli), [`f_${feature}_calls`]: inc(calls),
      }, { merge: true });
    },
  };
}

function createMemoryCredits() {
  const limits = new Map();
  const featureLimits = new Map(); // store → { 기능: 숫자 }
  const usage = new Map(); // `${store}|${month}` → 문서
  return {
    limits,
    featureLimits,
    usage,
    async getLimit(store) { return limits.has(store) ? limits.get(store) : null; },
    async getLimits(store) { return { monthlyLimit: limits.has(store) ? limits.get(store) : null, featureLimits: { ...(featureLimits.get(store) || {}) } }; },
    async setLimit(store, limit) { limits.set(store, limit); },
    async setFeatureLimits(store, map) {
      const cur = { ...(featureLimits.get(store) || {}) };
      for (const [k, n] of Object.entries(map)) { if (n == null) delete cur[k]; else cur[k] = n; }
      featureLimits.set(store, cur);
    },
    async getUsage(store, month) { const u = usage.get(`${store}|${month}`); return u ? { ...u } : null; },
    async addUsage(store, month, { feature, milli, calls, inTok, outTok, chars }) {
      const k = `${store}|${month}`;
      const u = usage.get(k) || { month };
      const add = (f, n) => { u[f] = (u[f] || 0) + n; };
      add('milli', milli); add('calls', calls); add('inTok', inTok); add('outTok', outTok); add('chars', chars);
      add(`f_${feature}_milli`, milli); add(`f_${feature}_calls`, calls);
      usage.set(k, u);
    },
  };
}

module.exports = {
  MILLI, USD_PER_CREDIT, MODEL_RATES, AI_FEATURES, MAX_LIMIT,
  milliOfTokens, milliOfChars, toCredits, monthKey, cleanLimit, cleanFeatureLimits, isCreditBlock,
  createCreditMeter, meterLlm, meterTranslator, createFirestoreCredits, createMemoryCredits,
};

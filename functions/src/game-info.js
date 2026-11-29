'use strict';
// 159차: 게임 영어 이름 + 자세한 설명(AI 요약) + 설명 번역 — 관리자 웹 '보드게임 관리'
//
//   POST /api/games/info (관리자)  { gameIds: [...최대 10개], names?: true, summaries?: true, force?: false }
//     → { results: [{ id, title, name, summary, translated }], aiCalls, bggCalls, chars }
//   - name(영어 이름): 'filled' 채움 | 'had' 이미 있음 | 'notFound' BGG에서 못 찾음 | 'skipped'
//       geekId가 있으면 그 게임의 BGG 원래 이름(primary). 없으면 한국어 이름으로 BGG 검색 → 결과가 딱 1개일 때만.
//       (geekId는 바꾸지 않음 — 공용 룰 영상이 geekId로 붙어서, 검색으로 짐작한 번호를 저장하면 위험)
//   - summary(자세한 설명): 'filled' AI가 새로 씀 | 'had' 이미 있음 | 'noBgg' BGG 설명 없음 | 'noAi' AI 연결 안 됨
//       | 'failed' AI 실패 | 'skipped'. BGG 영어 설명을 읽고 한국어 2~3문장을 '새로' 씀(원문을 옮기지 않음 — 저작권)
//   - translated: 설명(description)이 바뀌었으면 영어·중국어·일본어로 번역해 translations.{en,zh,ja}.description
//       (손님 패드 guestField가 읽음). translations._descSrc = 번역한 원문 — 같으면 다시 번역 안 함.
//   names:false, summaries:false 로 부르면 번역만 (관리자가 설명을 직접 고친 뒤 — game_edit_dialog.dart)
//
// 비용: AI(Claude Haiku) 게임 하나 약 0.3원 남짓, 번역은 설명 1개 × 3개 언어(보통 150자 × 3) — Google 번역 월 50만 자 무료 안.

const MAX_IDS = 10;
const MAX_DESC = 600; // 관리자가 직접 쓰는 설명 최대 글자 (game_form.dart와 같음)
const LANGS = [['en', 'en'], ['zh', 'zh-CN'], ['ja', 'ja']];
const str = (v) => (typeof v === 'string' ? v.trim() : '');

const SUMMARY_SYSTEM =
  '너는 보드게임 카페 손님 패드에 들어갈 게임 소개를 쓰는 사람이야. ' +
  '보드게임긱(BGG)의 영어 게임 설명을 읽고, 손님이 이 게임이 어떤 게임인지 바로 알 수 있게 한국어로 2~3문장(120~200자) 소개를 새로 써. ' +
  '배경 이야기·역사·출판 정보·수상 경력·확장판·구성물 목록은 빼고, 무엇을 하는 게임인지와 어떻게 이기는지만 쉽게 써. ' +
  '원문 문장을 그대로 옮기지 말고 네 말로 다시 써. 설명에 없는 사실은 지어내지 마. 말투는 친근한 해요체. ' +
  '게임 이름은 문장에 넣지 마. 답은 JSON 하나만 출력해: {"summary":"..."}';

function parseSummary(text) {
  const m = /\{[\s\S]*\}/.exec(String(text || ''));
  if (!m) return null;
  try {
    const s = str(JSON.parse(m[0]).summary);
    if (s.length < 20 || s.length > 400) return null;
    return s;
  } catch (_) {
    return null;
  }
}

// 번역 대상인지: 설명이 있고 지난번 번역 원문과 다르면 true. 설명이 비었는데 번역이 남아 있으면 'clear'
function translateNeed(game) {
  const desc = str(game.description);
  const tr = (game.translations && typeof game.translations === 'object') ? game.translations : {};
  if (!desc) {
    const left = LANGS.some(([c]) => tr[c] && str(tr[c].description)) || tr._descSrc;
    return left ? 'clear' : false;
  }
  if (tr._descSrc !== desc) return true;
  return LANGS.some(([c]) => !(tr[c] && str(tr[c].description)));
}

async function pool(items, size, fn) {
  const out = new Array(items.length);
  let next = 0;
  async function worker() {
    while (next < items.length) {
      const i = next++;
      out[i] = await fn(items[i], i);
    }
  }
  await Promise.all(Array.from({ length: Math.min(size, items.length) }, worker));
  return out;
}

/**
 * data: { get(storeId, id) → 게임 | null, update(storeId, id, patch) }
 *   patch: { bggName?, description?, descriptionSource?, 'translations.en.description': 글|null(지우기), ... }
 * bgg: { search(q) → [{id,name}], fetchDetailsBatch(ids) → Map(id → { bggName, description }) }
 * llm: async ({ system, user }) → text, 없으면(null) 요약 안 함
 * translator: async (texts[], target) → texts[], 없으면 번역 안 함
 */
function createGameInfoRoutes({ data, bgg, llm = null, translator = null, httpError }) {
  async function fill(storeId, body) {
    const ids = [...new Set((Array.isArray(body && body.gameIds) ? body.gameIds : []).map(str).filter(Boolean))];
    if (!ids.length) throw httpError(400, 'NO_GAMES', '게임을 골라 주세요.');
    if (ids.length > MAX_IDS) throw httpError(400, 'TOO_MANY', `한 번에 ${MAX_IDS}개까지 할 수 있어요.`);
    const wantNames = body.names !== false;
    const wantSummaries = body.summaries !== false;
    const force = body.force === true;

    const games = [];
    for (const id of ids) {
      const g = await data.get(storeId, id);
      if (g) games.push({ id, g, patch: {}, result: { id, title: str(g.title), name: 'skipped', summary: 'skipped', translated: false } });
    }

    // 1) BGG 번호 정하기 (geekId, 없으면 이름 검색 결과가 딱 1개일 때)
    let bggCalls = 0;
    for (const x of games) {
      x.needName = wantNames && !str(x.g.bggName);
      x.needSummary = wantSummaries && (force || !str(x.g.description));
      if (wantNames && !x.needName) x.result.name = 'had';
      if (wantSummaries && !x.needSummary) x.result.summary = 'had';
      if (!x.needName && !x.needSummary) continue;
      x.bggId = /^\d+$/.test(str(x.g.geekId)) ? str(x.g.geekId) : null;
      if (!x.bggId && x.result.title) {
        try {
          bggCalls++;
          const found = await bgg.search(x.result.title);
          if (Array.isArray(found) && found.length === 1) x.bggId = String(found[0].id);
        } catch (e) {
          console.warn('[게임 정보] BGG 검색 실패', x.result.title, e && e.message);
        }
      }
      if (!x.bggId) {
        if (x.needName) x.result.name = 'notFound';
        if (x.needSummary) x.result.summary = 'noBgg';
      }
    }

    // 2) BGG 상세 (이름·설명)
    const want = [...new Set(games.filter((x) => x.bggId).map((x) => x.bggId))];
    let details = new Map();
    if (want.length) {
      bggCalls++;
      details = await bgg.fetchDetailsBatch(want);
    }

    // 3) 영어 이름 + AI 요약
    let aiCalls = 0;
    await pool(games.filter((x) => x.bggId), 4, async (x) => {
      const d = details.get(x.bggId);
      if (x.needName) {
        const name = d && str(d.bggName);
        if (name) {
          x.patch.bggName = name;
          x.result.name = 'filled';
        } else {
          x.result.name = 'notFound';
        }
      }
      if (!x.needSummary) return;
      const desc = d && str(d.description);
      if (!desc) { x.result.summary = 'noBgg'; return; }
      if (!llm) { x.result.summary = 'noAi'; return; }
      try {
        aiCalls++;
        const name = str(d.bggName) || x.result.title;
        const text = await llm({ system: SUMMARY_SYSTEM, user: `게임: ${name}\n\n설명:\n${desc.slice(0, 3000)}` });
        const s = parseSummary(text);
        if (!s) { x.result.summary = 'failed'; return; }
        x.patch.description = s;
        x.patch.descriptionSource = 'ai';
        x.result.summary = 'filled';
      } catch (e) {
        console.warn('[게임 정보] AI 요약 실패', x.id, e && e.message);
        x.result.summary = 'failed';
      }
    });

    // 4) 설명 번역 (바뀐 것만)
    let chars = 0;
    const toTr = [];
    for (const x of games) {
      const merged = { ...x.g, ...('description' in x.patch ? { description: x.patch.description } : {}) };
      const need = translateNeed(merged);
      if (need === 'clear') {
        for (const [c] of LANGS) x.patch[`translations.${c}.description`] = null;
        x.patch['translations._descSrc'] = null;
      } else if (need) {
        toTr.push({ x, text: str(merged.description) });
      }
    }
    if (toTr.length && translator) {
      try {
        const texts = toTr.map((t) => t.text);
        for (const [code, target] of LANGS) {
          const out = await translator(texts, target);
          chars += texts.reduce((n, t) => n + t.length, 0);
          toTr.forEach((t, i) => { t.x.patch[`translations.${code}.description`] = str(out[i]) || null; });
        }
        for (const t of toTr) {
          t.x.patch['translations._descSrc'] = t.text;
          t.x.result.translated = true;
        }
      } catch (e) {
        // 번역 실패해도 이름·설명은 저장 (다음에 다시 부르면 번역함). 반쯤 들어간 번역은 빼고 저장
        console.warn('[게임 정보] 번역 실패', e && e.message);
        for (const t of toTr) {
          for (const k of Object.keys(t.x.patch)) if (k.startsWith('translations.')) delete t.x.patch[k];
        }
      }
    }

    // 5) 저장
    for (const x of games) {
      if (Object.keys(x.patch).length) await data.update(storeId, x.id, x.patch);
    }
    return { results: games.map((x) => x.result), aiCalls, bggCalls, chars };
  }

  async function route(req, path, ctx) {
    if (path === '/api/games/info' && req.method === 'POST') {
      const user = await ctx.requireAdmin(req);
      ctx.rate(`game-info:${user.store}`, 30, 60 * 1000, '게임 정보 요청');
      const out = await fill(user.store, req.body || {});
      if (ctx.recordUsage && (out.aiCalls || out.bggCalls)) {
        await ctx.recordUsage(user.store, { aiCalls: out.aiCalls, bggCalls: out.bggCalls });
      }
      return out;
    }
    throw httpError(404, 'NOT_FOUND', '없는 주소예요.');
  }

  return { route, fill };
}

// Firestore 저장소 — patch 안의 null = 칸 지우기
function createFirestoreGameInfoData(db) {
  const { FieldValue } = require('firebase-admin/firestore');
  const ref = (s, id) => db.collection('stores').doc(s).collection('games').doc(id);
  return {
    async get(s, id) {
      const d = await ref(s, id).get();
      return d.exists ? d.data() : null;
    },
    async update(s, id, patch) {
      const u = {};
      for (const [k, v] of Object.entries(patch)) u[k] = v === null ? FieldValue.delete() : v;
      await ref(s, id).update(u);
    },
  };
}

// 테스트용
function createMemoryGameInfoData(games = {}) {
  const g = JSON.parse(JSON.stringify(games)); // { store: { id: game } }
  return {
    games: g,
    async get(s, id) {
      const v = (g[s] || {})[id];
      return v ? JSON.parse(JSON.stringify(v)) : null;
    },
    async update(s, id, patch) {
      const doc = g[s][id];
      for (const [k, v] of Object.entries(patch)) {
        const parts = k.split('.');
        let o = doc;
        for (const p of parts.slice(0, -1)) o = o[p] = (o[p] && typeof o[p] === 'object') ? o[p] : {};
        const last = parts[parts.length - 1];
        if (v === null) delete o[last];
        else o[last] = v;
      }
    },
  };
}

module.exports = { createGameInfoRoutes, createFirestoreGameInfoData, createMemoryGameInfoData, parseSummary, translateNeed, MAX_DESC };

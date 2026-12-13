'use strict';
// 159차: 게임 영어 이름 + 자세한 설명(AI 요약) + 설명 번역 — 관리자 웹 '보드게임 관리'
// 162차: AI(Opus)가 게임 하나에 한 번 — 게임 소개·간단 규칙 3줄·이런 분께 추천을 한국어·영어·중국어(간체)·일본어로 한꺼번에,
//        중국어·일본어 공식 이름(BGG '다른 이름' 목록 안에서만 고름 — 없으면 null → 손님 화면은 영어 이름)
//
//   POST /api/games/info (관리자)  { gameIds: [...최대 10개], names?: true, summaries?: true, force?: false }
//     → { results: [{ id, title, name, summary, translated }], aiCalls, bggCalls, chars }
//   - name(영어 이름): 'filled' | 'had' | 'notFound' | 'skipped'
//       geekId가 있으면 그 게임의 BGG 원래 이름(primary). 없으면 한국어 이름으로 BGG 검색 → 결과가 딱 1개일 때만.
//       (geekId는 바꾸지 않음 — 공용 룰 영상이 geekId로 붙어서, 검색으로 짐작한 번호를 저장하면 위험)
//   - summary(설명 묶음): 'filled' AI가 씀 | 'had' 이미 있음 | 'noBgg' BGG 설명 없음 | 'noAi' AI 연결 안 됨 | 'failed' | 'skipped'
//       force: AI가 쓴 것(descriptionSource 'ai')도 다시 씀 — 사장님이 고친 것('manual')은 그대로
//   - translated: 사장님이 고친 설명 묶음이 바뀌었으면 translator(Claude, 안 되면 구글)로 영어·중국어·일본어
//   skipMissed(205차): true면 예전에 BGG에서 못 찾은 게임(infoMiss.key == 지금 '이름|BGG 번호')은 BGG에 다시 묻지 않고
//       name 'missed' · summary 'missed'로 돌려줌 — 관리자 웹 [채우기]가 기본으로 켬([못 찾은 게임도 다시 찾기]를 고르면 끔).
//       못 찾으면 infoMiss {key, at, kind 'bgg'|'ai'(370차: AI 실패도), reason?}를 저장, 나중에 다 채워지면 지움. 이름이나 BGG 번호를 바꾸면 key가 달라져 다시 찾음.
//   includeManual·renewName(370차): 관리자 웹 [게임 골라서 다시 쓰기]용 — force와 같이 쓰면 사장님이 고친 설명도 덮어씀 / 영어 이름도 BGG에서 다시 받음
//   sources(370차): { 게임id: 붙여넣은 자료(최대 6000자) } — BGG에 없는 게임용. 그 게임은 BGG를 안 부르고 자료에 있는 내용만으로 4개 언어 묶음을 씀
//       (descriptionSource 'material' — 'manual'처럼 force로는 안 바뀜). 영어 이름이 비어 있으면 AI가 옮겨 bggName에 넣고 bggNameAi:true,
//       결과 name 'aiNamed'. BGG 공식 이름이 나중에 들어오면 bggNameAi를 지움.
//   names:false, summaries:false = 번역만 (관리자가 설명을 직접 고친 뒤 — game_edit_dialog.dart)
//
// 저장 (games/{id}): description(소개), howTo(간단 규칙 — 줄바꿈 3줄), goodFor(이런 분께), descriptionSource 'ai'|'manual',
//   nameZh·nameJa(공식 이름, 없으면 안 씀), translations.{en,zh,ja}.{description,howTo,goodFor}, translations._descSrc(번역한 원문 묶음)
//   손님 패드 guestField가 translations[언어][칸]을 읽음
//
// 비용(162차, Opus 5.5 $4/$20 per 1M): 게임 하나 입력 약 1.5천·출력 약 1.3천 토큰 ≈ $0.03. 660개 ≈ $20 (Max 월 API 크레딧 안)

const MAX_IDS = 10;
const HD_MAX_IDS = 40; // 168차: 고화질 사진은 AI가 없어 빠름 (BGG 10개씩 묶음 4번)
// 168차: BGG 상세의 원본 사진 주소 — https만
function hdUrlOf(d) {
  const u = d && typeof d.image === 'string' ? d.image.trim() : '';
  return /^https:\/\//.test(u) ? u : null;
}
// imageHdBase = 받을 때의 imageUrl — 사장님이 사진을 바꾸면(또는 정액권 앱 사진이 바뀌면) 달라져서 패드는 새 사진을 쓰고, 다음에 다시 받음
const hdFresh = (g) => !!(g && typeof g.imageHd === 'string' && g.imageHd && (g.imageHdBase || '') === (g.imageUrl || ''));
const LANGS = [['en', 'en'], ['zh', 'zh-CN'], ['ja', 'ja']];
const FIELDS = ['description', 'howTo', 'goodFor'];
const str = (v) => (typeof v === 'string' ? v.trim() : '');
const kanaRe = /[\u3040-\u30ff]/;
const hanRe = /[\u4e00-\u9fff]/;

const SUMMARY_SYSTEM =
  '너는 한국 보드게임 카페 손님 패드에 들어갈 게임 안내를 쓰는 사람이야. 보드게임긱(BGG)의 영어 설명과 게임 정보(JSON)를 받아서 아래를 써.\n' +
  '1) summary: 한국어 2~3문장(120~200자). 무엇을 하는 게임인지와 어떻게 이기는지. 배경 이야기·역사·출판·수상·확장판·구성물 목록은 빼. ' +
  '원문 문장을 옮기지 말고 네 말로. 게임 이름은 넣지 마. 친근한 해요체.\n' +
  '2) howTo: 한국어 3줄 배열 — ["목표: …", "내 차례: …", "게임 끝: …"] 각 60자 이내. 설명에 있는 것만 쓰고, 설명에 없는 세부 규칙(숫자·카드 이름 등)은 지어내지 말고 일반적으로 써.\n' +
  '3) goodFor: 한국어 한 줄(40자 이내) "이런 분께 추천" — 인원·시간·난이도(weight 1 쉬움~5 어려움)·게임 성격을 보고. 예: "2~4명이 30분 안에 가볍게 즐기고 싶을 때".\n' +
  '4) en·zh(간체)·ja: 위 세 가지를 그 언어로 자연스럽게 옮긴 것 (howTo는 3줄 배열 — "Goal: …", "目标：…", "目的：…" 식으로).\n' +
  '5) nameZh·nameJa: alternateNames 목록 안에 있는 이름만 그대로 골라. nameZh = 중국어 간체 정식 이름(번체만 있으면 null), ' +
  'nameJa = 일본어 정식 이름(가나가 들어간 이름 또는 일본판 이름). 목록에 없으면 null. 절대 새로 만들지 마.\n' +
  '답은 JSON 하나만: {"ko":{"summary":"","howTo":["","",""],"goodFor":""},"en":{…},"zh":{…},"ja":{…},"nameZh":null,"nameJa":null}';

// 370차: 사장님이 붙여넣은 자료(상자 뒷면·룰북·판매 페이지 글)로 쓰는 경우 — BGG에 없는 게임용. 자료에 없는 내용은 지어내지 않게
const SRC_MAX = 6000;
const SOURCE_SYSTEM =
  '너는 한국 보드게임 카페 손님 패드에 들어갈 게임 안내를 쓰는 사람이야. 사장님이 붙여넣은 자료(상자 뒷면 글·룰북 일부·판매 페이지 글)와 게임 정보(JSON)를 받아서 아래를 써.\n' +
  '★자료에 있는 내용만 써. 자료에 없는 규칙·숫자·구성물·이야기는 절대 지어내지 마. 자료가 게임 설명이 아니거나 너무 짧아 쓸 수 없으면 {"error":"자료 부족"} 이것만 답해.\n' +
  SUMMARY_SYSTEM.slice(SUMMARY_SYSTEM.indexOf('1) summary'), SUMMARY_SYSTEM.indexOf('5) nameZh')) +
  '5) nameEn: 이 게임의 영어 이름. 자료에 영어 이름이 있으면 그대로, 없으면 한국어 제목을 자연스러운 영어 제목으로 옮겨(뜻을 옮기고, 사람·지역 이름 같은 고유명사는 로마자로). 모르겠으면 null.\n' +
  '6) nameZh·nameJa는 항상 null.\n' +
  '답은 JSON 하나만: {"ko":{"summary":"","howTo":["","",""],"goodFor":""},"en":{…},"zh":{…},"ja":{…},"nameEn":null,"nameZh":null,"nameJa":null}';

function parseJson(text) {
  const m = /\{[\s\S]*\}/.exec(String(text || ''));
  if (!m) return null;
  try {
    return JSON.parse(m[0]);
  } catch (_) {
    return null;
  }
}

// 언어 하나의 묶음 → { description, howTo(줄바꿈), goodFor } 또는 null
function cleanPack(p, minLen = 20) {
  if (!p || typeof p !== 'object') return null;
  const description = str(p.summary || p.description);
  const lines = Array.isArray(p.howTo) ? p.howTo.map(str).filter(Boolean).slice(0, 3) : str(p.howTo).split('\n').map(str).filter(Boolean).slice(0, 3);
  const goodFor = str(p.goodFor);
  if (description.length < minLen || description.length > 500) return null;
  if (lines.some((l) => l.length > 160)) return null;
  if (goodFor.length > 120) return null;
  return { description, howTo: lines.join('\n'), goodFor };
}

// AI 답 → { ko, en, zh, ja, nameZh, nameJa } 또는 null (한국어는 꼭, 다른 언어는 없으면 빼고 나중에 번역)
function parseInfo(text, altNames = []) {
  const j = parseJson(text);
  if (!j) return null;
  const ko = cleanPack(j.ko);
  if (!ko) return null;
  const out = { ko };
  for (const [c] of LANGS) {
    const p = cleanPack(j[c], c === 'en' ? 20 : 8);
    if (p) out[c] = p;
  }
  const alts = new Set(altNames.map(str));
  const zh = str(j.nameZh);
  const ja = str(j.nameJa);
  // 목록에 있는 이름만 (지어낸 이름 막기) + 글자 모양 확인
  out.nameZh = zh && alts.has(zh) && hanRe.test(zh) && !kanaRe.test(zh) ? zh : null;
  out.nameJa = ja && alts.has(ja) && (kanaRe.test(ja) || hanRe.test(ja)) ? ja : null;
  // 370차: 자료로 쓸 때만 쓰임 — AI가 옮긴 영어 이름 (영어 글자가 있고 한글·가나·한자가 없을 때만)
  const en = str(j.nameEn);
  out.nameEn = en && en.length >= 2 && en.length <= 80 && /[A-Za-z]/.test(en) && !/[\u3131-\uD7A3\u3040-\u30ff\u4e00-\u9fff]/.test(en) ? en : null;
  return out;
}

// 159차 테스트 호환 — 요약 한 줄만 꺼냄
function parseSummary(text) {
  const j = parseJson(text);
  const s = j && (j.ko ? str(j.ko.summary) : str(j.summary));
  return s && s.length >= 20 && s.length <= 400 ? s : null;
}

const srcKey = (g) => JSON.stringify(FIELDS.map((f) => str(g[f])));

// 번역 대상인지: 설명 묶음이 있고 지난번 번역 원문과 다르면 true. 묶음이 비었는데 번역이 남아 있으면 'clear'
function translateNeed(game) {
  const empty = FIELDS.every((f) => !str(game[f]));
  const tr = (game.translations && typeof game.translations === 'object') ? game.translations : {};
  if (empty) {
    const left = LANGS.some(([c]) => tr[c] && FIELDS.some((f) => str(tr[c][f]))) || tr._descSrc;
    return left ? 'clear' : false;
  }
  if (tr._descSrc !== srcKey(game)) return true;
  return LANGS.some(([c]) => !(tr[c] && str(tr[c].description)));
}

// 163차: AI 실패 이유를 관리자 웹에 짧게 (모두 실패했을 때 원인을 바로 알게)
function aiReason(e) {
  if (e && e.creditBlock) return String(e.message); // 338차: 스위치 꺼짐·월 크레딧 끝 (credits.js)
  const st = e && e.status;
  if (st === 401 || st === 403) return 'AI 키가 틀렸거나 권한이 없어요 (ANTHROPIC_API_KEY 다시 등록)';
  if (st === 404) return 'AI 모델 이름을 못 찾았어요';
  if (st === 400 && /credit|billing/i.test(String(e.message))) return 'AI 크레딧이 없어요';
  if (st === 400) return 'AI 요청이 거절됐어요 (크레딧·요청 모양 확인)';
  if (st === 429) return 'AI 요청이 너무 많아요 (잠시 뒤 다시)';
  if (st === 529 || st >= 500) return 'AI 서버가 바빠요 (잠시 뒤 다시)';
  if (e && (e.name === 'AbortError' || /abort/i.test(String(e.message)))) return 'AI 답이 너무 늦어요 (시간 초과)';
  return `AI 오류: ${String((e && e.message) || e).slice(0, 80)}`;
}
// 215차: 크레딧이 없거나 키가 막힘 — 다시 불러도 계속 실패하므로 그 자리에서 AI를 멈춤 (result.aiBlocked)
const aiBlocked = (e) => !!e && (e.creditBlock === true || e.status === 401 || e.status === 403 || (e.status === 400 && /credit|billing/i.test(String(e.message))));
const retryable = (e) => e && (e.status === 429 || e.status === 529 || (e.status >= 500 && e.status < 600));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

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

const playersOf = (g) => {
  const mn = Number(g.minPlayers);
  const mx = Number(g.maxPlayers);
  if (mn > 0 && mx > 0) return mn === mx ? `${mn}` : `${mn}-${mx}`;
  return str(g.players);
};

/**
 * data: { get(storeId, id) → 게임 | null, update(storeId, id, patch) }
 *   patch: { bggName?, description?, …, 'translations.en.description': 글|null(지우기), ... }
 * bgg: { search(q) → [{id,name}], fetchDetailsBatch(ids) → Map(id → { bggName, description, altNames }) }
 * llm: async ({ system, user }) → text (162차: Opus, 긴 답), 없으면(null) AI 안 씀
 * translator: async (texts[], target) → texts[] (Claude → 안 되면 구글), 없으면 번역 안 함
 */
// 205차: 못 찾음 기록의 열쇠 — 게임 이름이나 BGG 번호가 바뀌면 다시 찾게
const missKeyOf = (g) => `${String((g && g.title) ?? '').trim()}|${String((g && g.geekId) ?? '').trim()}`;
const missedBefore = (g) => !!(g && g.infoMiss && typeof g.infoMiss === 'object' && g.infoMiss.key === missKeyOf(g));

function createGameInfoRoutes({ data, bgg, llm = null, translator = null, httpError, retryDelays = [4000, 10000] }) {
  async function fill(storeId, body) {
    const ids = [...new Set((Array.isArray(body && body.gameIds) ? body.gameIds : []).map(str).filter(Boolean))];
    if (!ids.length) throw httpError(400, 'NO_GAMES', '게임을 골라 주세요.');
    if (ids.length > MAX_IDS) throw httpError(400, 'TOO_MANY', `한 번에 ${MAX_IDS}개까지 할 수 있어요.`);
    const wantNames = body.names !== false;
    const wantSummaries = body.summaries !== false;
    const force = body.force === true;
    const skipMissed = body.skipMissed === true; // 205차
    const includeManual = body.includeManual === true; // 370차: 게임을 골라 다시 쓸 때만 — 사장님이 쓴 설명도 덮어씀
    // 370차: sources { 게임id: 붙여넣은 자료 } — BGG에 없는 게임용. 있는 게임은 BGG를 안 부르고 그 글만으로 씀
    const sources = (body.sources && typeof body.sources === 'object' && !Array.isArray(body.sources)) ? body.sources : {};
    const renewName = body.renewName === true; // 370차: 영어 이름이 있어도 BGG에서 다시 받음 (못 찾으면 있던 이름 그대로)

    const games = [];
    for (const id of ids) {
      const g = await data.get(storeId, id);
      if (g) games.push({ id, g, patch: {}, result: { id, title: str(g.title), name: 'skipped', summary: 'skipped', translated: false } });
    }

    // 1) BGG 번호 정하기 (geekId, 없으면 이름 검색 결과가 딱 1개일 때)
    let bggCalls = 0;
    for (const x of games) {
      x.renewOnly = wantNames && renewName && !!str(x.g.bggName); // 370차
      x.needName = wantNames && (!str(x.g.bggName) || renewName);
      // 370차: 'material'(자료로 쓴 설명)도 사장님이 정한 글처럼 — 골라서 덮어쓰기(includeManual) 없이는 force로 안 바꿈
      const manual = x.g.descriptionSource === 'manual' || x.g.descriptionSource === 'material';
      x.needSummary = wantSummaries && (!str(x.g.description) || (force && (!manual || includeManual)));
      // 370차: 자료로 쓰기 — 자료는 사장님이 일부러 준 것이라 직접 쓴 설명이 아니면 항상 새로 씀. 영어 이름은 비어 있을 때만 AI가 채움(BGG 이름을 덮지 않음)
      const srcText = str(sources[x.id]).slice(0, SRC_MAX);
      if (srcText && wantSummaries && (!manual || includeManual)) {
        x.matSrc = srcText;
        x.needSummary = true;
        x.needName = wantNames && !str(x.g.bggName);
        x.renewOnly = false;
      }
      if (wantNames && !x.needName) x.result.name = 'had';
      if (wantSummaries && !x.needSummary) x.result.summary = 'had';
      if (!x.needName && !x.needSummary) continue;
      // 205차: 예전에 못 찾은 게임은 BGG에 다시 묻지 않음 (관리자가 '다시 찾기'를 고르면 skipMissed=false)
      if (x.matSrc) continue; // 370차: 자료로 쓰는 게임은 BGG에 안 물음 (아래 3-2)
      if (skipMissed && missedBefore(x.g)) {
        if (x.needName) x.result.name = 'missed';
        if (x.needSummary) x.result.summary = 'missed';
        x.needName = false;
        x.needSummary = false;
        x.missedSkip = true;
        continue;
      }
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
        if (x.needName) x.result.name = x.renewOnly ? 'had' : 'notFound';
        if (x.needSummary) x.result.summary = 'noBgg';
      }
    }

    // 2) BGG 상세 (이름·설명·다른 이름)
    const want = [...new Set(games.filter((x) => x.bggId).map((x) => x.bggId))];
    let details = new Map();
    if (want.length) {
      bggCalls++;
      details = await bgg.fetchDetailsBatch(want);
    }

    // 3) 영어 이름 + AI (한 게임에 한 번 — 4개 언어 묶음 + 중국어·일본어 이름)
    let aiCalls = 0;
    let blocked = null; // 215차: 크레딧·키 문제 이유 (한 번 나오면 이 요청의 나머지 AI는 안 부름)
    // 370차: AI 한 번 부르기 — BGG 설명으로 쓸 때와 붙여넣은 자료로 쓸 때(material) 같이 씀
    async function aiWrite(x, system, user, altNames, material) {
      try {
        aiCalls++;
        const ask = () => llm({ system, user, store: storeId }); // 338차: store — 크레딧 계량
        let text;
        // 163차: 요청 한도(429)·서버 바쁨(5xx·529)은 조금 기다렸다 다시 (최대 2번)
        for (let a = 0; ; a++) {
          try {
            text = await ask();
            break;
          } catch (e) {
            if (!retryable(e) || a >= retryDelays.length) throw e;
            await sleep(retryDelays[a]);
          }
        }
        if (material) {
          const j = parseJson(text);
          if (j && j.error) { x.result.summary = 'failed'; x.result.reason = '붙여넣은 자료로는 설명을 쓸 수 없어요 (게임 설명이 안 보이거나 너무 짧아요)'; return; }
        }
        const r = parseInfo(text, altNames);
        if (!r) { x.result.summary = 'failed'; x.result.reason = 'AI 답 모양이 이상해요'; return; }
        Object.assign(x.patch, r.ko);
        x.patch.descriptionSource = material ? 'material' : 'ai';
        if (r.nameZh) x.patch.nameZh = r.nameZh;
        if (r.nameJa) x.patch.nameJa = r.nameJa;
        // 370차: 자료로 쓸 때 영어 이름이 비어 있으면 AI가 옮긴 이름을 넣고 'AI 번역 이름' 표시(bggNameAi)를 남김
        if (material && x.needName) {
          if (r.nameEn) {
            x.patch.bggName = r.nameEn;
            x.patch.bggNameAi = true;
            x.result.name = 'aiNamed';
          } // AI가 이름을 못 옮기면 'skipped' 그대로 (못 찾음 기록을 안 남김)
        }
        // AI가 같이 쓴 언어는 그대로 저장, 빠진 언어는 아래 번역에서
        let all = true;
        for (const [c] of LANGS) {
          if (!r[c]) { all = false; continue; }
          for (const f of FIELDS) x.patch[`translations.${c}.${f}`] = r[c][f] || null;
        }
        if (all) {
          x.patch['translations._descSrc'] = srcKey(r.ko);
          x.result.translated = true;
        }
        x.result.summary = 'filled';
      } catch (e) {
        console.warn('[게임 정보] AI 실패', x.id, e && e.message);
        x.result.summary = 'failed';
        x.result.reason = aiReason(e);
        if (aiBlocked(e)) {
          blocked = blocked || x.result.reason;
          x.result.aiBlocked = true;
        }
      }
    }

    await pool(games.filter((x) => x.bggId), 3, async (x) => { // 163차: 동시 5 → 3 (Opus 요청 한도)
      const d = details.get(x.bggId);
      // 168차: 받은 김에 상세 화면용 고화질 사진 주소도 (없을 때만)
      const hd = hdUrlOf(d);
      if (hd && !hdFresh(x.g)) Object.assign(x.patch, { imageHd: hd, imageHdBase: str(x.g.imageUrl) });
      if (x.needName) {
        const name = d && str(d.bggName);
        if (name) {
          x.patch.bggName = name;
          if (x.g.bggNameAi) x.patch.bggNameAi = null; // 370차: BGG 공식 이름이 들어오면 'AI 번역 이름' 표시 지움
          x.result.name = 'filled';
        } else {
          x.result.name = x.renewOnly ? 'had' : 'notFound';
        }
      }
      if (!x.needSummary) return;
      const desc = d && str(d.description);
      if (!desc) { x.result.summary = 'noBgg'; return; }
      if (!llm) { x.result.summary = 'noAi'; return; }
      // 215차: 이 요청에서 이미 크레딧·키 문제로 막혔으면 나머지 게임은 AI를 부르지 않음
      if (blocked) { x.result.summary = 'failed'; x.result.reason = blocked; x.result.aiBlocked = true; return; }
      const altNames = (d && Array.isArray(d.altNames)) ? d.altNames : [];
      const info = {
        bggName: str(d.bggName) || x.result.title,
        koreanName: x.result.title,
        players: playersOf(x.g),
        time: str(x.g.time),
        weight: x.g.weight ?? d.weight ?? null,
        alternateNames: altNames,
      };
      await aiWrite(x, SUMMARY_SYSTEM, `게임 정보: ${JSON.stringify(info)}\n\nBGG 설명:\n${desc.slice(0, 3500)}`, altNames, false);
    });

    // 3-2) 370차: 붙여넣은 자료로 쓰는 게임 (BGG를 안 부름)
    await pool(games.filter((x) => x.matSrc), 3, async (x) => {
      if (!llm) { x.result.summary = 'noAi'; return; }
      if (blocked) { x.result.summary = 'failed'; x.result.reason = blocked; x.result.aiBlocked = true; return; }
      const info = { koreanName: x.result.title, englishName: str(x.g.bggName) || null, players: playersOf(x.g), time: str(x.g.time), weight: x.g.weight ?? null };
      await aiWrite(x, SOURCE_SYSTEM, `게임 정보: ${JSON.stringify(info)}\n\n사장님이 붙여넣은 자료:\n${x.matSrc}`, [], true);
    });

    // 4) 번역 (설명 묶음이 바뀐 것만 — 사장님이 고쳤거나 AI가 언어를 빠뜨린 것)
    let chars = 0;
    const toTr = [];
    for (const x of games) {
      if (x.result.translated) continue;
      const merged = { ...x.g };
      for (const f of FIELDS) if (f in x.patch) merged[f] = x.patch[f];
      const need = translateNeed(merged);
      if (need === 'clear') {
        for (const [c] of LANGS) for (const f of FIELDS) x.patch[`translations.${c}.${f}`] = null;
        x.patch['translations._descSrc'] = null;
      } else if (need) {
        toTr.push({ x, ko: { description: str(merged.description), howTo: str(merged.howTo), goodFor: str(merged.goodFor) } });
      }
    }
    if (toTr.length && translator) {
      try {
        // 칸마다 글 하나씩 (빈 칸은 안 보냄)
        const slots = [];
        for (const t of toTr) for (const f of FIELDS) if (t.ko[f]) slots.push({ t, f, text: t.ko[f] });
        const texts = slots.map((s2) => s2.text);
        await Promise.all(LANGS.map(async ([code, target]) => {
          const out = texts.length ? await translator(texts, target, { store: storeId }) : [];
          chars += texts.reduce((n, t) => n + t.length, 0);
          slots.forEach((s2, i) => { s2.t.x.patch[`translations.${code}.${s2.f}`] = str(out[i]) || null; });
          for (const t of toTr) for (const f of FIELDS) if (!t.ko[f]) t.x.patch[`translations.${code}.${f}`] = null;
        }));
        for (const t of toTr) {
          t.x.patch['translations._descSrc'] = srcKey(t.ko);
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

    // 205차: 못 찾음 기록 — BGG에서 이름·설명을 못 찾았으면 남기고, 다 채워졌으면 지움 (AI 실패는 잠깐 문제라 안 남김)
    for (const x of games) {
      if (x.missedSkip) continue;
      const miss = x.result.name === 'notFound' || x.result.summary === 'noBgg';
      // 370차: AI 실패(크레딧·키 문제는 빼고)도 기록 — 관리자 웹 [채우기]가 기본으로 건너뛰고 [실패한 게임 다시 시도]를 고르면 다시 함
      const aiFail = !miss && x.result.summary === 'failed' && !x.result.aiBlocked;
      if (miss) x.patch.infoMiss = { key: missKeyOf(x.g), at: Date.now(), kind: 'bgg' };
      else if (aiFail) x.patch.infoMiss = { key: missKeyOf(x.g), at: Date.now(), kind: 'ai', reason: str(x.result.reason).slice(0, 80) };
      else if (x.g.infoMiss && (x.needName || x.needSummary)) x.patch.infoMiss = null;
    }

    // 5) 저장
    for (const x of games) {
      if (Object.keys(x.patch).length) await data.update(storeId, x.id, x.patch);
    }
    return { results: games.map((x) => x.result), aiCalls, bggCalls, chars };
  }

  // 168차: 상세 화면 고화질 사진 — BGG 원본 사진 주소(image)를 imageHd에 (목록은 예전 imageUrl 그대로).
  // geekId가 있는 게임만(이름 검색은 안 함). 사진은 패드가 BGG 사진 서버에서 바로 받음(서버는 주소만 저장 — 비용 거의 없음).
  // body { gameIds ≤ HD_MAX_IDS, force } → { results: [{ id, title, status: filled|had|noBgg|noImage }], bggCalls }
  async function hdImages(storeId, body) {
    const ids = [...new Set((Array.isArray(body && body.gameIds) ? body.gameIds : []).map(str).filter(Boolean))];
    if (!ids.length) throw httpError(400, 'NO_GAMES', '게임을 골라 주세요.');
    if (ids.length > HD_MAX_IDS) throw httpError(400, 'TOO_MANY', `한 번에 ${HD_MAX_IDS}개까지 할 수 있어요.`);
    const force = body.force === true;
    const games = [];
    for (const id of ids) {
      const g = await data.get(storeId, id);
      if (!g) continue;
      const bggId = /^\d+$/.test(str(g.geekId)) ? str(g.geekId) : null;
      const status = !bggId ? 'noBgg' : (hdFresh(g) && !force ? 'had' : null);
      games.push({ id, g, bggId, result: { id, title: str(g.title), status } });
    }
    const want = [...new Set(games.filter((x) => !x.result.status).map((x) => x.bggId))];
    let bggCalls = 0;
    let details = new Map();
    if (want.length) {
      bggCalls++;
      details = await bgg.fetchDetailsBatch(want);
    }
    for (const x of games) {
      if (x.result.status) continue;
      const hd = hdUrlOf(details.get(x.bggId));
      if (!hd) { x.result.status = 'noImage'; continue; }
      if (hd !== str(x.g.imageHd) || !hdFresh(x.g)) await data.update(storeId, x.id, { imageHd: hd, imageHdBase: str(x.g.imageUrl) });
      x.result.status = 'filled';
    }
    return { results: games.map((x) => x.result), bggCalls };
  }

  async function route(req, path, ctx) {
    if (path === '/api/games/hd-images' && req.method === 'POST') {
      const user = await ctx.requireAdmin(req);
      ctx.rate(`game-hd:${user.store}`, 60, 60 * 1000, '고화질 사진 요청');
      const out = await hdImages(user.store, req.body || {});
      if (ctx.recordUsage && out.bggCalls) await ctx.recordUsage(user.store, { bggCalls: out.bggCalls });
      return out;
    }
    if (path === '/api/games/info' && req.method === 'POST') {
      const user = await ctx.requireAdmin(req);
      ctx.rate(`game-info:${user.store}`, 60, 60 * 1000, '게임 정보 요청');
      const out = await fill(user.store, req.body || {});
      if (ctx.recordUsage && (out.aiCalls || out.bggCalls)) {
        await ctx.recordUsage(user.store, { aiCalls: out.aiCalls, bggCalls: out.bggCalls });
      }
      return out;
    }
    throw httpError(404, 'NOT_FOUND', '없는 주소예요.');
  }

  return { route, fill, hdImages };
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

module.exports = { aiBlocked, missKeyOf, hdUrlOf, HD_MAX_IDS, aiReason, createGameInfoRoutes, createFirestoreGameInfoData, createMemoryGameInfoData, parseSummary, parseInfo, translateNeed, MAX_DESC: 600 };

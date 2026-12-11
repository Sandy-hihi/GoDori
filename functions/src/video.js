'use strict';
// 룰 설명 영상 API (영상 파일은 Cloudflare R2에 있음 — src/r2.js)
//
//   POST /api/video/upload-url  (관리자) { gameId, quality: '1080'|'720', size, contentType }
//        -> { uploadUrl, key, contentType, expiresIn }   관리자 웹이 이 주소로 파일을 직접 PUT
//   POST /api/video/confirm     (관리자) { gameId, quality, key, meta: { width, height, fps, durationSec, videoCodec } }
//        -> { video }   올라간 파일을 확인하고 games/{gameId}.ruleVideo.q1080(또는 q720)에 기록, 예전 파일은 지움
//   POST /api/video/delete      (관리자) { gameId, quality: '1080'|'720'|'all' } -> { ok }
//   GET  /api/video/play-url?gameId=..&count=1  (로그인한 패드·관리자)
//        -> { q1080: { url, width, height }, q720: {...}, expiresIn }   재생용 임시 주소. count=0이면 재생 횟수 안 셈
//
// 47차부터 매장별: 게임 문서는 stores/{매장}/games/{gameId}, 새로 올리는 파일 키는 rule-videos/<매장>/<게임>/…
// (그 전에 올린 rule-videos/<게임>/… 키도 재생·삭제는 그대로 됨)
//
// 92차 공용 영상 보관함: 운영자가 BGG 번호 기준으로 한 번만 올리면 모든 매장이 같이 씀 (매장마다 같은 영상을 따로 저장하지 않게)
//   파일 키 rule-videos/_shared/<BGG 번호>/<시각>_<화질>.mp4  ('_'는 매장 아이디에 못 쓰는 글자라 매장 폴더와 안 겹침)
//   기록 Firestore shared/ruleVideos { videos: { <BGG 번호>: { title, q1080, q720, updatedAt } }, updatedAt } (서버만 씀, 로그인한 앱은 읽기)
//   재생: 매장 영상(games.ruleVideo)이 있으면 그것, 없으면 그 게임 geekId의 공용 영상
//   POST /api/ops/shared-video/upload-url { bggId, quality, size, contentType } · confirm { bggId, quality, key, meta, title } · delete { bggId, quality }
//   GET  /api/ops/shared-video/list  (운영자, app.js opsRoute)
// 348차 BGG 연결: 룰이 같은 다른 판(예: 버건디의 성 2011·2019판)은 BGG 번호만 더 연결해서 영상 하나를 같이 씀
//   POST /api/ops/shared-video/alias { bggId: 원래 영상 번호, aliasId: 연결할 번호 } · /alias-remove { aliasId }
//   기록: shared/ruleVideos.videos[연결한 번호] = { ...원래 영상 기록 사본, aliasOf: 원래 번호 } — 서버가 원래 영상이 바뀔 때마다 사본을 다시 만듦
//   (패드·손님 폰은 번호로 찾기만 하므로 앱 고침 없이 그대로 동작, 파일은 R2에 한 벌, 읽기·쓰기 횟수도 그대로)
//   연결된 번호는 직접 올리기·목차·자막·지우기를 막음(원래 번호에서 함). 원래 영상을 다 지우면 연결도 같이 사라짐
// 349차 매장별 영상 현황: POST /api/ops/shared-video/store-status { storeId } (운영자 [확인하기]를 누를 때만 그 매장 게임을 한 번 읽음)
//   → { counts, groups: { shared, alias, own, none, noBgg }, hiddenSkipped } · none(영상 없음)에는 이름이 비슷한 공용 영상 suggestions(추천만, 연결은 운영자가 직접)
//
// 146차 매장 인트로 영상: 운영자가 매장마다 3~10초짜리 짧은 영상을 하나 올리면, 그 매장 패드에서 룰 영상 앞에 먼저 나옴
//   파일 키 rule-videos/_intro/<매장>/<시각>_intro.mp4   기록 Firestore _ops/introVideos { videos: { <매장>: info } } (서버만)
//   재생: play-url 응답에 intro: { url, durationSec } 를 같이 줌 → 패드가 인트로를 틀고 끝나면 바로 룰 영상 (미리 열어 둠)
//   POST /api/ops/intro-video/upload-url { storeId, size, contentType } · confirm { storeId, key, meta } · delete { storeId }
//   GET  /api/ops/intro-video/list  (운영자, app.js opsRoute)
//
// 157차 목차(재생바 타임스탬프): 영상마다 [{ t: 초, title, tr: { en, zh, ja } }] — 재생바에 표시·눌러서 이동
//   매장 영상 games/{id}.ruleVideo.chapters, 공용 영상 shared/ruleVideos.videos[BGG].chapters (서버만 씀)
//   POST /api/video/chapters (관리자) { gameId, chapters: [{ t, title }] }  · POST /api/ops/shared-video/chapters (운영자) { bggId, chapters }
//   저장할 때 제목을 영어·중국어·일본어로 자동 번역(tr, 바뀐 제목만 — translator 없거나 실패하면 번역 없이 저장 → 패드는 한국어)
//   play-url 응답에 chapters를 같이 줌 (따로 읽기 없음)
// 166차: 시간 순서가 뒤바뀐 목차는 정렬하지 않고 거절. 저장 시각 chaptersAt(영상 uploadedAt보다 이르면 '예전 영상 기준일 수 있음')
//
// 186차 외국어 자막(WebVTT, en·zh·ja): 영상에 박힌 한국어 자막의 번역 — tools/rule_video_subtitles.mjs가 만든 .vtt
//   파일 키 <영상 폴더>/<시각>_sub_<언어>.vtt (영상과 같은 폴더 — 매장 rule-videos/<매장>/<게임>/, 공용 rule-videos/_shared/<BGG>/)
//   기록은 작게 subs: { base, at, langs: ['en','zh','ja'], cues: { en: 줄 수 } } (키는 base + at + '_sub_' + 언어 + '.vtt')
//     — 공용 기록 shared/ruleVideos는 패드가 하루 1번 통째로 읽는 문서라 키를 언어마다 따로 적지 않음
//   POST /api/video/subtitles (관리자) { gameId, subs: { en: 'WEBVTT…', zh, ja } } · POST /api/ops/shared-video/subtitles (운영자) { bggId, subs }
//     보낸 언어들로 통째로 바꿈(빠진 언어는 지움, subs가 비면 자막 전부 지움). 서버가 R2에 직접 올림(작은 글 파일이라)
//   play-url 응답에 subtitles: { en: 주소, zh, ja } (따로 읽기 없음). 영상을 다 지우면 자막도 지움
//
// 영상 규격(41차): 1080p 30fps H.264 + AAC, MP4. 720p 파일은 선택(있으면 패드가 버퍼링 때 720p로 바꿔 틂).
// R2 설정이 없으면(아직 Cloudflare 연결 전) 모든 영상 API가 503 R2_NOT_CONNECTED.

const MAX_BYTES = 700 * 1024 * 1024; // 8분 1080p ≈ 250MB. 여유 있게 700MB까지
const UPLOAD_EXPIRES = 60 * 60; // 올리기 임시 주소 1시간 (올리기 "시작"까지만 유효하면 됨)
const PLAY_EXPIRES = 4 * 60 * 60; // 재생 임시 주소 4시간
const QUALITIES = ['1080', '720'];
const KEY_PREFIX = 'rule-videos/';
const SHARED_PREFIX = `${KEY_PREFIX}_shared/`;
const BGG_ID_RE = /^\d{1,9}$/;
const INTRO_PREFIX = `${KEY_PREFIX}_intro/`;
const INTRO_MAX_BYTES = 50 * 1024 * 1024; // 10초 1080p면 보통 5~15MB
const INTRO_MIN_SEC = 3;
const INTRO_MAX_SEC = 10;
const INTRO_SLACK_SEC = 0.5; // 인코딩하면 길이가 조금씩 달라져서 앞뒤 0.5초는 봐 줌

const MAX_CHAPTERS = 30;
const CHAPTER_TITLE_MAX = 40;
const CHAPTER_LANGS = [['en', 'en'], ['zh', 'zh-CN'], ['ja', 'ja']]; // translate.js LANGS와 같게
const SUB_LANGS = ['en', 'zh', 'ja']; // 186차 외국어 자막
const SUB_MAX_BYTES = 256 * 1024; // 자막 하나 보통 5~20KB
const SUB_TYPE = 'text/vtt; charset=utf-8';

function fmtSec(sec) {
  const s = Math.floor(sec);
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}

function httpError(status, code, message) {
  const e = new Error(message);
  e.status = status;
  e.code = code;
  return e;
}

function cleanGameId(v) {
  const id = String(v == null ? '' : v).trim();
  // Firestore 문서 ID 규칙: '/' 불가, '.'·'..' 불가, 1500바이트 이하 (여기선 150자로 제한)
  if (!id || id.length > 150 || id.includes('/') || id === '.' || id === '..' || /[\u0000-\u001f]/.test(id)) {
    throw httpError(400, 'INVALID_GAME_ID', '게임 ID가 올바르지 않아요.');
  }
  return id;
}

function cleanQuality(v, { allowAll = false } = {}) {
  const q = String(v == null ? '' : v).trim();
  if (QUALITIES.includes(q) || (allowAll && q === 'all')) return q;
  throw httpError(400, 'INVALID_QUALITY', '화질은 1080 또는 720이어야 해요.');
}

function cleanBggId(v) {
  const id = String(v == null ? '' : v).trim();
  if (!BGG_ID_RE.test(id)) throw httpError(400, 'INVALID_BGG_ID', 'BGG 번호(숫자)를 확인해 주세요.');
  return id;
}

// 게임 문서의 BGG 번호 (없거나 이상하면 null)
function bggIdOf(game) {
  const id = String((game && game.geekId) == null ? '' : game.geekId).trim();
  return BGG_ID_RE.test(id) ? id : null;
}

// 157차: 목차 검사 → [{ t, title }] (빈 배열 = 목차 지우기). durationSec가 있으면 영상 길이 안쪽만
// 166차: 시간 순서대로 와야 함(같거나 앞 목차보다 빠르면 거절 — 몇 번째 목차인지 알려 줌)
function cleanChapters(v, durationSec) {
  if (v == null) return [];
  if (!Array.isArray(v)) throw httpError(400, 'INVALID_CHAPTERS', '목차 형식이 올바르지 않아요.');
  if (v.length > MAX_CHAPTERS) throw httpError(400, 'TOO_MANY_CHAPTERS', `목차는 ${MAX_CHAPTERS}개까지 넣을 수 있어요.`);
  const out = [];
  for (const c of v) {
    const t = Number(c && c.t);
    const title = String((c && c.title) == null ? '' : c.title).replace(/\s+/g, ' ').trim();
    if (!Number.isFinite(t) || t < 0 || t > 24 * 3600) throw httpError(400, 'INVALID_CHAPTERS', '목차 시간이 올바르지 않아요.');
    if (!title) throw httpError(400, 'INVALID_CHAPTERS', `${fmtSec(t)} 목차의 제목이 비어 있어요.`);
    if (title.length > CHAPTER_TITLE_MAX) {
      throw httpError(400, 'INVALID_CHAPTERS', `목차 제목은 ${CHAPTER_TITLE_MAX}자까지예요. (${fmtSec(t)} ${title.slice(0, 10)}…)`);
    }
    if (durationSec && t >= durationSec) {
      throw httpError(400, 'CHAPTER_AFTER_END', `${fmtSec(t)} 목차가 영상 길이(${fmtSec(durationSec)})보다 뒤예요.`);
    }
    const rt = Math.round(t * 10) / 10;
    const prev = out[out.length - 1];
    if (prev && rt <= prev.t) {
      throw httpError(400, 'CHAPTER_ORDER', rt === prev.t
        ? `${out.length + 1}번째 목차(${fmtSec(rt)})가 앞 목차와 시간이 같아요.`
        : `${out.length + 1}번째 목차(${fmtSec(rt)})가 앞 목차(${fmtSec(prev.t)})보다 빨라요. 시간 순서대로 적어 주세요.`);
    }
    out.push({ t: rt, title });
  }
  return out;
}

// 186차: WebVTT 글 검사 → { text, cues } (BOM·CRLF 정리). durationSec가 있으면 자막이 영상보다 2초 넘게 길면 거절
function cleanVtt(v, durationSec, lang) {
  const name = { en: '영어', zh: '중국어', ja: '일본어' }[lang] || lang;
  if (typeof v !== 'string') throw httpError(400, 'INVALID_SUBTITLE', `${name} 자막이 글이 아니에요.`);
  let t = v.replace(/^\uFEFF/, '').replace(/\r\n?/g, '\n');
  if (Buffer.byteLength(t, 'utf8') > SUB_MAX_BYTES) throw httpError(413, 'SUBTITLE_TOO_LARGE', `${name} 자막 파일이 너무 커요.`);
  if (!/^WEBVTT(?:[ \t][^\n]*)?(?:\n|$)/.test(t)) throw httpError(400, 'NOT_VTT', `${name} 자막이 WebVTT 형식이 아니에요.`);
  if (t.includes('\u0000')) throw httpError(400, 'INVALID_SUBTITLE', `${name} 자막에 이상한 글자가 있어요.`);
  const re = /(?:(\d+):)?(\d{2}):(\d{2})\.(\d{3})[ \t]+-->[ \t]+(?:(\d+):)?(\d{2}):(\d{2})\.(\d{3})/g;
  const sec = (h, m, s, ms) => Number(h || 0) * 3600 + Number(m) * 60 + Number(s) + Number(ms) / 1000;
  let cues = 0;
  let maxEnd = 0;
  for (let m = re.exec(t); m; m = re.exec(t)) {
    const a = sec(m[1], m[2], m[3], m[4]);
    const b = sec(m[5], m[6], m[7], m[8]);
    if (b < a) throw httpError(400, 'INVALID_SUBTITLE', `${name} 자막 ${cues + 1}번째 줄: 끝 시간이 시작보다 빨라요.`);
    cues++;
    maxEnd = Math.max(maxEnd, b);
  }
  if (!cues) throw httpError(400, 'EMPTY_SUBTITLE', `${name} 자막에 자막 줄이 없어요.`);
  if (durationSec && maxEnd > durationSec + 2) {
    throw httpError(400, 'SUBTITLE_TOO_LONG', `${name} 자막(${fmtSec(maxEnd)})이 영상 길이(${fmtSec(durationSec)})보다 길어요. 영상 버전이 맞는지 확인해 주세요.`);
  }
  if (!t.endsWith('\n')) t += '\n';
  return { text: t, cues };
}

// 349차: 게임 이름 비교용 — 판·연도·괄호·기호를 떼고 소문자로 ('버건디의 성 (2019)' ≈ '버건디의 성 2판')
function normTitle(t) {
  return String(t == null ? '' : t)
    .toLowerCase()
    .replace(/\([^)]*\)|\[[^\]]*\]/g, ' ')
    .replace(/(개정판|리메이크|리마스터|한국어판|한글판|영문판|디럭스|에디션|edition|deluxe|\d+\s*판|\d+(th|nd|rd|st)\b|(19|20)\d\d)/g, ' ')
    .replace(/[^0-9a-z가-힣]/g, '');
}

// 349차: 영상 없는 게임 하나에 이름이 비슷한 공용 영상(원래 번호만) 후보 — 같거나, 짧은 쪽(4자 이상)이 긴 쪽에 들어 있으면 후보
function suggestFor(names, primaries) {
  const mine = names.map(normTitle).filter((n) => n.length >= 2);
  const out = [];
  for (const p of primaries) {
    const t = normTitle(p.title);
    if (t.length < 2) continue;
    let score = 0;
    for (const n of mine) {
      if (n === t) score = Math.max(score, 2);
      else if (Math.min(n.length, t.length) >= 4 && (n.includes(t) || t.includes(n))) score = Math.max(score, 1);
    }
    if (score) out.push({ bggId: p.bggId, title: p.title, score });
  }
  out.sort((a, b) => b.score - a.score || a.title.localeCompare(b.title));
  return out.slice(0, 3).map(({ bggId, title }) => ({ bggId, title }));
}

const num = (v, max) => {
  const n = Number(v);
  return Number.isFinite(n) && n > 0 && n <= max ? n : null;
};

/**
 * storage: createR2Storage(...) 결과 또는 null(연결 안 됨)
 * games:   { get(storeId, gameId) -> 문서 데이터|null, setRuleVideo(storeId, gameId, 'q1080'|'q720', info|null) }
 * stats:   { recordPlay(storeId, gameId, title, bytesEst), recordUpload?(storeId, bytes, oldBytes), recordRemove?(storeId, bytes) }  (선택)
 *          bytesEst = 처음 여는 화질 파일 크기(전송량 추정용), upload/remove는 매장별 R2 저장 용량 기록용
 * 모든 함수의 storeId는 로그인 토큰의 매장 (app.js가 넘김)
 * shared:  공용 영상 기록 (92차, 없으면 공용 영상 안 씀)
 *          { get(bggId) -> { title, q1080?, q720? }|null, set(bggId, 'q1080'|'q720', info|null, title), list() -> { <bggId>: entry } }
 * intros:  매장 인트로 영상 기록 (146차, 없으면 인트로 안 씀)
 *          { get(storeId) -> info|null, set(storeId, info|null), list() -> { <storeId>: info } }
 * translator: 157차 목차 제목 번역 async (texts[], target) => texts[] (translate.js createGoogleTranslator, 없으면 번역 안 함)
 */
// 337차: 손님 폰에 자막 글자를 직접 보내려고 R2 임시 주소에서 받아 옴 (폰이 R2에서 직접 받으면 CORS 설정이 필요해서)
async function defaultFetchText(url) {
  const r = await fetch(url, { signal: AbortSignal.timeout(5000) });
  if (!r.ok) throw new Error(`HTTP ${r.status}`);
  return r.text();
}

function createVideoApi({ storage, games, shared = null, intros = null, stats = null, translator = null, now = () => Date.now(), fetchText = defaultFetchText }) {
  function needStorage() {
    if (!storage) throw httpError(503, 'R2_NOT_CONNECTED', '영상 저장소(Cloudflare R2)가 아직 연결되지 않았어요.');
  }

  function needStore(storeId) {
    if (typeof storeId !== 'string' || !/^[a-z0-9][a-z0-9-]{2,29}$/.test(storeId)) {
      throw httpError(403, 'RELOGIN', '매장 아이디로 다시 로그인해 주세요.');
    }
    return storeId;
  }

  async function needGame(storeId, gameId) {
    const g = await games.get(storeId, gameId);
    if (!g) throw httpError(404, 'GAME_NOT_FOUND', '게임을 찾을 수 없어요.');
    return g;
  }

  function needShared() {
    if (!shared) throw httpError(503, 'NO_SHARED', '공용 영상 기능이 연결되지 않았어요.');
  }

  // 348차: 연결된 BGG 번호(aliasOf 사본)는 직접 고치지 않음 — 원래 번호에서 고침
  function notAlias(entry, bggId) {
    if (entry && entry.aliasOf) {
      throw httpError(409, 'IS_ALIAS', `BGG #${bggId}는 BGG #${entry.aliasOf}의 영상에 연결돼 있어요. 영상·목차·자막은 #${entry.aliasOf}에서 고치거나, 연결을 푼 뒤 다시 해 주세요.`);
    }
    return entry;
  }

  function needIntros() {
    if (!intros) throw httpError(503, 'NO_INTRO', '인트로 영상 기능이 연결되지 않았어요.');
  }

  // 올리기 전 검사 (매장·공용 같이 씀) → { quality, contentType }
  function checkUpload(body, { maxBytes = MAX_BYTES, quality: fixedQuality = null } = {}) {
    const quality = fixedQuality || cleanQuality(body.quality);
    const size = Number(body.size);
    if (!Number.isFinite(size) || size <= 0) throw httpError(400, 'INVALID_SIZE', '파일 크기를 확인해 주세요.');
    if (size > maxBytes) {
      throw httpError(413, 'TOO_LARGE', `영상이 너무 커요. ${Math.round(maxBytes / 1024 / 1024)}MB 이하로 만들어 주세요.`);
    }
    const contentType = String(body.contentType || 'video/mp4').toLowerCase();
    if (contentType !== 'video/mp4') throw httpError(415, 'NOT_MP4', 'MP4 영상만 올릴 수 있어요.');
    return { quality, contentType };
  }

  // 145차: 파일 앞부분이 MP4 모양인지(4~7번째 바이트 'ftyp') — 이름만 .mp4인 다른 파일(실행 파일·HTML 등)을 막음
  function looksLikeMp4(buf) {
    return Buffer.isBuffer(buf) && buf.length >= 12 && buf.toString('latin1', 4, 8) === 'ftyp';
  }

  // 올라간 파일 확인 (키 모양 → 저장소 HEAD → 크기 → 145차: 파일 앞부분이 MP4인지) → 저장할 정보
  async function checkUploaded(key, prefix, quality, metaBody, maxBytes = MAX_BYTES) {
    const rest = key.startsWith(prefix) ? key.slice(prefix.length) : '';
    if (!new RegExp(`^\\d{10,16}_${quality}\\.mp4$`).test(rest)) {
      throw httpError(400, 'INVALID_KEY', '올린 파일 정보가 올바르지 않아요. 다시 올려 주세요.');
    }
    const head = await storage.head(key);
    if (!head) throw httpError(404, 'UPLOAD_MISSING', '영상이 저장소에 올라가지 않았어요. 다시 올려 주세요.');
    if (head.size > maxBytes) {
      await storage.remove(key).catch(() => {});
      throw httpError(413, 'TOO_LARGE', '영상이 너무 커요.');
    }
    if (typeof storage.readStart === 'function') {
      const start = await storage.readStart(key, 16);
      if (!looksLikeMp4(start)) {
        await storage.remove(key).catch(() => {});
        throw httpError(415, 'NOT_MP4', 'MP4 영상 파일이 아니에요. 영상을 MP4로 다시 만들어 올려 주세요.');
      }
    }
    const meta = metaBody && typeof metaBody === 'object' ? metaBody : {};
    return {
      key,
      sizeBytes: head.size,
      width: num(meta.width, 10000),
      height: num(meta.height, 10000),
      fps: num(meta.fps, 1000),
      durationSec: num(meta.durationSec, 24 * 3600),
      videoCodec: typeof meta.videoCodec === 'string' ? meta.videoCodec.slice(0, 20) : null,
      uploadedAt: new Date(now()),
    };
  }

  async function uploadUrl(body, storeId) {
    needStorage();
    needStore(storeId);
    const gameId = cleanGameId(body.gameId);
    const { quality, contentType } = checkUpload(body);
    await needGame(storeId, gameId);
    const key = `${KEY_PREFIX}${storeId}/${gameId}/${now()}_${quality}.mp4`;
    return { uploadUrl: storage.uploadUrl(key, contentType, UPLOAD_EXPIRES), key, contentType, expiresIn: UPLOAD_EXPIRES };
  }

  async function confirm(body, storeId) {
    needStorage();
    needStore(storeId);
    const gameId = cleanGameId(body.gameId);
    const quality = cleanQuality(body.quality);
    const key = String(body.key || '');
    // 다른 매장·다른 게임·다른 화질 칸에 남의 파일을 끼워 넣지 못하게 키 모양을 확인
    const game = await needGame(storeId, gameId);
    const info = await checkUploaded(key, `${KEY_PREFIX}${storeId}/${gameId}/`, quality, body.meta);
    const head = { size: info.sizeBytes };
    const field = `q${quality}`;
    const old = game.ruleVideo && game.ruleVideo[field] && game.ruleVideo[field].key;
    await games.setRuleVideo(storeId, gameId, field, info);
    if (stats && stats.recordUpload) {
      const oldBytes = old && old !== key ? Number(game.ruleVideo[field].sizeBytes || 0) : null;
      await stats.recordUpload(storeId, head.size, oldBytes).catch((e) => console.warn('[영상] 용량 기록 실패', e && e.message));
    }
    if (old && old !== key) {
      await storage.remove(old).catch((e) => console.warn('[영상] 예전 파일 삭제 실패', old, e && e.message));
    }
    return { video: { ...info, uploadedAt: info.uploadedAt.toISOString() } };
  }

  async function remove(body, storeId) {
    needStorage();
    needStore(storeId);
    const gameId = cleanGameId(body.gameId);
    const quality = cleanQuality(body.quality || 'all', { allowAll: true });
    const game = await games.get(storeId, gameId);
    const rv = (game && game.ruleVideo) || {};
    const fields = quality === 'all' ? QUALITIES.map((q) => `q${q}`) : [`q${quality}`];
    for (const f of fields) {
      const key = rv[f] && rv[f].key;
      if (game && rv[f]) {
        await games.setRuleVideo(storeId, gameId, f, null);
        if (stats && stats.recordRemove) {
          await stats.recordRemove(storeId, Number(rv[f].sizeBytes || 0)).catch((e) => console.warn('[영상] 용량 기록 실패', e && e.message));
        }
      }
      if (key) await storage.remove(key).catch((e) => console.warn('[영상] 파일 삭제 실패', key, e && e.message));
    }
    // 186차: 영상을 다 지우면 자막도
    if (game && rv.subs && !QUALITIES.some((q) => rv[`q${q}`] && !fields.includes(`q${q}`))) {
      await games.setRuleVideo(storeId, gameId, 'subs', null);
      await removeSubFiles(rv.subs);
    }
    // 157차: 영상을 다 지우면 목차도
    if (game && rv.chapters && !QUALITIES.some((q) => rv[`q${q}`] && !fields.includes(`q${q}`))) {
      await games.setRuleVideo(storeId, gameId, 'chapters', null);
      if (rv.chaptersAt) await games.setRuleVideo(storeId, gameId, 'chaptersAt', null);
    }
    return { ok: true };
  }

  // opts.guest(336차 손님 폰): 인트로 영상은 안 줌(폰 데이터 절약) · 화질마다 파일 크기(sizeBytes)를 같이 줌
  async function playUrl(query, storeId, opts = {}) {
    needStorage();
    needStore(storeId);
    const gameId = cleanGameId(query.gameId);
    const game = await needGame(storeId, gameId);
    let rv = game.ruleVideo || {};
    const out = urlsOf(rv, { expiresIn: PLAY_EXPIRES });
    // 92차: 매장 영상이 없으면 같은 BGG 번호의 공용 영상
    if (!out.q1080 && !out.q720 && shared) {
      const bggId = bggIdOf(game);
      const entry = bggId ? await shared.get(bggId) : null;
      if (entry) {
        urlsOf(entry, out);
        if (out.q1080 || out.q720) {
          rv = entry;
          out.shared = true;
        }
      }
    }
    if (!out.q1080 && !out.q720) throw httpError(404, 'NO_VIDEO', '등록된 룰 영상이 없어요.');
    if (opts.guest) {
      for (const q of QUALITIES) {
        const v = rv[`q${q}`];
        if (out[`q${q}`] && v && Number(v.sizeBytes) > 0) out[`q${q}`].sizeBytes = Number(v.sizeBytes);
      }
    }
    // 157차: 목차 (재생바 표시) — 영상 기록에 같이 있어서 따로 안 읽음
    const ch = chaptersOut(rv.chapters);
    if (ch.length) out.chapters = ch;
    // 186차: 외국어 자막 주소 (영상 기록에 같이 있어서 따로 안 읽음)
    const su = subUrls(rv.subs);
    if (su && opts.guest) {
      // 337차 손님 폰: 자막 글자를 같이 줌(폰이 R2에서 따로 받지 않아도 되게 — R2 CORS 설정 불필요). 하나가 실패해도 나머지는 줌
      const texts = {};
      await Promise.all(Object.entries(su).map(async ([l, url]) => {
        try {
          const t = String(await fetchText(url));
          if (t.startsWith('WEBVTT') && Buffer.byteLength(t, 'utf8') <= SUB_MAX_BYTES) texts[l] = t;
        } catch (e) {
          console.warn('[영상] 자막 받기 실패', gameId, l, e && e.message);
        }
      }));
      if (Object.keys(texts).length) out.subtitleText = texts;
    } else if (su) {
      out.subtitles = su;
    }
    // 146차: 매장 인트로 영상 (있으면 패드가 룰 영상 앞에 틂). 기록을 못 읽어도 룰 영상은 그대로
    let introBytes = 0;
    if (intros && !opts.guest) {
      try {
        const it = await intros.get(storeId);
        if (it && typeof it.key === 'string' && it.key.startsWith(`${INTRO_PREFIX}${storeId}/`)) {
          out.intro = { url: storage.downloadUrl(it.key, PLAY_EXPIRES), durationSec: it.durationSec || null };
          introBytes = Number(it.sizeBytes || 0);
        }
      } catch (e) {
        console.warn('[인트로] 기록 읽기 실패', storeId, e && e.message);
      }
    }
    if (stats && String(query.count) !== '0') {
      try {
        const first = rv.q1080 || rv.q720 || {};
        await stats.recordPlay(storeId, gameId, String(game.title || ''), Number(first.sizeBytes || 0) + introBytes);
      } catch (e) {
        console.warn('[영상] 재생 기록 실패', gameId, e && e.message); // 기록이 안 돼도 재생은 됨
      }
    }
    return out;
  }

  // ── 157차 목차 ──

  // 저장된 목차 → 응답용 (모양이 이상한 건 뺌)
  function chaptersOut(v) {
    if (!Array.isArray(v)) return [];
    return v
      .filter((c) => c && Number.isFinite(Number(c.t)) && typeof c.title === 'string' && c.title)
      .map((c) => {
        const o = { t: Number(c.t), title: c.title };
        if (c.tr && typeof c.tr === 'object') {
          const tr = {};
          for (const [code] of CHAPTER_LANGS) if (typeof c.tr[code] === 'string' && c.tr[code]) tr[code] = c.tr[code];
          if (Object.keys(tr).length) o.tr = tr;
        }
        return o;
      });
  }

  // 제목 번역 붙이기 — 예전 목차에 같은 제목의 번역이 있으면 그대로 씀(번역 글자 수 아낌)
  async function withTranslations(list, old, storeId = undefined) { // 338차: storeId — 매장이 올린 영상의 목차 번역만 크레딧에 셈(공용 영상은 운영자 몫)
    const prev = new Map(chaptersOut(old).filter((c) => c.tr).map((c) => [c.title, c.tr]));
    const need = [...new Set(list.map((c) => c.title).filter((t) => !prev.has(t)))];
    const got = new Map();
    let translated = true;
    if (need.length) {
      if (!translator) {
        translated = false;
      } else {
        try {
          for (const [code, target] of CHAPTER_LANGS) {
            const res = await translator(need, target, { store: storeId });
            need.forEach((t, i) => {
              const m = got.get(t) || {};
              const v = String((res && res[i]) || '').trim().slice(0, 100);
              if (v) m[code] = v;
              got.set(t, m);
            });
          }
        } catch (e) {
          console.warn('[목차] 번역 실패', e && e.message);
          translated = false;
        }
      }
    }
    const chapters = list.map((c) => {
      const tr = prev.get(c.title) || got.get(c.title);
      return tr && Object.keys(tr).length ? { ...c, tr } : c;
    });
    return { chapters, translated };
  }

  const durationOf = (rv) => {
    const v = (rv && (rv.q1080 || rv.q720)) || {};
    return Number(v.durationSec) > 0 ? Number(v.durationSec) : null;
  };

  // 매장 영상 목차 (관리자) { gameId, chapters } — chapters가 비면 목차 지움
  async function setChapters(body, storeId) {
    needStore(storeId);
    const gameId = cleanGameId(body.gameId);
    const game = await needGame(storeId, gameId);
    const rv = game.ruleVideo || {};
    if (!rv.q1080 && !rv.q720) {
      throw httpError(404, 'NO_VIDEO', '이 게임에 매장이 올린 룰 영상이 없어요. 영상을 먼저 올려 주세요.');
    }
    const { chapters, translated } = await withTranslations(cleanChapters(body.chapters, durationOf(rv)), rv.chapters, storeId);
    await games.setRuleVideo(storeId, gameId, 'chapters', chapters.length ? chapters : null);
    await games.setRuleVideo(storeId, gameId, 'chaptersAt', chapters.length ? new Date(now()) : null); // 166차
    return { chapters, translated };
  }

  // 공용 영상 목차 (운영자) { bggId, chapters }
  async function sharedChapters(body) {
    needShared();
    const bggId = cleanBggId(body.bggId);
    const entry = notAlias(await shared.get(bggId), bggId); // 348차
    if (!entry || (!entry.q1080 && !entry.q720)) throw httpError(404, 'NO_VIDEO', '이 BGG 번호의 공용 영상이 없어요.');
    const { chapters, translated } = await withTranslations(cleanChapters(body.chapters, durationOf(entry)), entry.chapters);
    await shared.set(bggId, 'chapters', chapters.length ? chapters : null);
    await shared.set(bggId, 'chaptersAt', chapters.length ? new Date(now()) : null); // 166차
    return { chapters, translated };
  }

  // 저장 정보 { q1080, q720 } → 재생 주소를 out에 넣음
  function urlsOf(rv, out) {
    for (const q of QUALITIES) {
      const v = rv && rv[`q${q}`];
      if (v && typeof v.key === 'string' && v.key.startsWith(KEY_PREFIX)) {
        out[`q${q}`] = { url: storage.downloadUrl(v.key, PLAY_EXPIRES), width: v.width || null, height: v.height || null };
      }
    }
    return out;
  }

  // ── 공용 영상 보관함 (92차, 운영자만 — app.js opsRoute) ──

  async function sharedUploadUrl(body) {
    needStorage();
    needShared();
    const bggId = cleanBggId(body.bggId);
    notAlias(await shared.get(bggId), bggId); // 348차
    const { quality, contentType } = checkUpload(body);
    const key = `${SHARED_PREFIX}${bggId}/${now()}_${quality}.mp4`;
    return { uploadUrl: storage.uploadUrl(key, contentType, UPLOAD_EXPIRES), key, contentType, expiresIn: UPLOAD_EXPIRES };
  }

  async function sharedConfirm(body) {
    needStorage();
    needShared();
    const bggId = cleanBggId(body.bggId);
    const quality = cleanQuality(body.quality);
    const title = String(body.title == null ? '' : body.title).replace(/\s+/g, ' ').trim().slice(0, 100);
    const info = await checkUploaded(String(body.key || ''), `${SHARED_PREFIX}${bggId}/`, quality, body.meta);
    const field = `q${quality}`;
    const entry = notAlias(await shared.get(bggId), bggId); // 348차
    const old = entry && entry[field] && entry[field].key;
    await shared.set(bggId, field, info, title || (entry && entry.title) || '');
    if (old && old !== info.key) {
      await storage.remove(old).catch((e) => console.warn('[공용 영상] 예전 파일 삭제 실패', old, e && e.message));
    }
    return { video: { ...info, uploadedAt: info.uploadedAt.toISOString() } };
  }

  async function sharedRemove(body) {
    needStorage();
    needShared();
    const bggId = cleanBggId(body.bggId);
    const quality = cleanQuality(body.quality || 'all', { allowAll: true });
    const entry = notAlias((await shared.get(bggId)) || {}, bggId); // 348차
    const fields = quality === 'all' ? QUALITIES.map((q) => `q${q}`) : [`q${quality}`];
    for (const f of fields) {
      const key = entry[f] && entry[f].key;
      if (entry[f]) await shared.set(bggId, f, null);
      if (key) await storage.remove(key).catch((e) => console.warn('[공용 영상] 파일 삭제 실패', key, e && e.message));
    }
    // 186차: 영상이 다 없어지면(기록도 같이 없어짐) 자막 파일도 지움
    if (entry.subs && !QUALITIES.some((q) => entry[`q${q}`] && !fields.includes(`q${q}`))) await removeSubFiles(entry.subs);
    return { ok: true };
  }

  async function sharedList() {
    needShared();
    const map = (await shared.list()) || {};
    const iso = (d) => (d && typeof d.toDate === 'function' ? d.toDate() : d instanceof Date ? d : null);
    const out = [];
    let bytes = 0;
    const aliases = {}; // 348차: 원래 번호 → 연결된 번호들 (연결된 번호는 따로 줄을 만들지 않고 용량도 다시 세지 않음)
    for (const [bggId, e] of Object.entries(map)) {
      if (e && e.aliasOf) (aliases[e.aliasOf] = aliases[e.aliasOf] || []).push(bggId);
    }
    for (const [bggId, e] of Object.entries(map)) {
      if (e && e.aliasOf) continue;
      const item = { bggId, title: (e && e.title) || '' };
      if (aliases[bggId]) item.aliases = aliases[bggId].sort((a, b) => Number(a) - Number(b));
      for (const q of QUALITIES) {
        const v = e && e[`q${q}`];
        if (v && v.key) {
          const at = iso(v.uploadedAt);
          item[`q${q}`] = { sizeBytes: Number(v.sizeBytes || 0), width: v.width || null, height: v.height || null,
            durationSec: v.durationSec || null, uploadedAt: at ? at.toISOString() : null };
          bytes += Number(v.sizeBytes || 0);
        }
      }
      const ch = chaptersOut(e && e.chapters); // 157차
      if (ch.length) {
        item.chapters = ch;
        const at = iso(e.chaptersAt); // 166차
        item.chaptersAt = at ? at.toISOString() : null;
      }
      const si = subsInfo(e && e.subs); // 186차
      if (si) item.subtitles = si;
      if (item.q1080 || item.q720) out.push(item);
    }
    out.sort((a, b) => a.title.localeCompare(b.title) || a.bggId.localeCompare(b.bggId));
    return { videos: out, totalBytes: bytes, connected: !!storage };
  }

  // ── 매장 인트로 영상 (146차, 운영자만 — app.js opsRoute가 매장이 있는지 먼저 확인) ──

  async function introUploadUrl(body) {
    needStorage();
    needIntros();
    const storeId = needStore(String(body.storeId == null ? '' : body.storeId).trim());
    const { contentType } = checkUpload(body, { maxBytes: INTRO_MAX_BYTES, quality: 'intro' });
    const key = `${INTRO_PREFIX}${storeId}/${now()}_intro.mp4`;
    return { uploadUrl: storage.uploadUrl(key, contentType, UPLOAD_EXPIRES), key, contentType, expiresIn: UPLOAD_EXPIRES };
  }

  async function introConfirm(body) {
    needStorage();
    needIntros();
    const storeId = needStore(String(body.storeId == null ? '' : body.storeId).trim());
    const key = String(body.key || '');
    const dur = Number(body.meta && body.meta.durationSec);
    if (!Number.isFinite(dur) || dur < INTRO_MIN_SEC - INTRO_SLACK_SEC || dur > INTRO_MAX_SEC + INTRO_SLACK_SEC) {
      if (key.startsWith(`${INTRO_PREFIX}${storeId}/`)) await storage.remove(key).catch(() => {});
      throw httpError(400, 'INTRO_LENGTH', `인트로 영상은 ${INTRO_MIN_SEC}~${INTRO_MAX_SEC}초로 만들어 주세요.`);
    }
    const info = await checkUploaded(key, `${INTRO_PREFIX}${storeId}/`, 'intro', body.meta, INTRO_MAX_BYTES);
    const old = await intros.get(storeId);
    await intros.set(storeId, info);
    if (old && old.key && old.key !== info.key) {
      await storage.remove(old.key).catch((e) => console.warn('[인트로] 예전 파일 삭제 실패', old.key, e && e.message));
    }
    return { video: { ...info, uploadedAt: info.uploadedAt.toISOString() } };
  }

  async function introRemove(body) {
    needIntros();
    const storeId = needStore(String(body.storeId == null ? '' : body.storeId).trim());
    const old = await intros.get(storeId);
    if (old) await intros.set(storeId, null);
    if (old && old.key && storage) {
      await storage.remove(old.key).catch((e) => console.warn('[인트로] 파일 삭제 실패', old.key, e && e.message));
    }
    return { ok: true, removed: !!old };
  }

  async function introList() {
    needIntros();
    const map = (await intros.list()) || {};
    const iso = (d) => (d && typeof d.toDate === 'function' ? d.toDate() : d instanceof Date ? d : null);
    const out = {};
    for (const [storeId, v] of Object.entries(map)) {
      if (!v || !v.key) continue;
      const at = iso(v.uploadedAt);
      out[storeId] = { sizeBytes: Number(v.sizeBytes || 0), width: v.width || null, height: v.height || null,
        durationSec: v.durationSec || null, uploadedAt: at ? at.toISOString() : null,
        // 운영자 미리 보기용 (1시간)
        previewUrl: storage ? storage.downloadUrl(v.key, 60 * 60) : null };
    }
    return { intros: out, connected: !!storage };
  }

  // 93차: 한 매장이 올린 영상을 공용 보관함으로 옮김 { storeId, dryRun(기본 true — 미리 보기만) }
  //   파일은 R2에 그대로 두고 기록만 옮김(복사 비용 없음): shared에 같은 키로 적고 → 게임 문서의 ruleVideo를 지움.
  //   BGG 번호(geekId)가 없거나, 그 BGG 번호의 공용 영상이 이미 있으면 건너뜀(매장 영상으로 남음).
  async function moveStoreToShared(body) {
    needStorage();
    needShared();
    if (!games.listWithVideo) throw httpError(503, 'NO_LIST', '게임 목록 기능이 연결되지 않았어요.');
    const storeId = needStore(String(body.storeId == null ? '' : body.storeId).trim());
    const dryRun = body.dryRun !== false;
    const list = await games.listWithVideo(storeId); // [{ id, title, geekId, ruleVideo }]
    const moved = [];
    const skipped = [];
    const taken = new Set();
    for (const g of list) {
      const rv = (g && g.ruleVideo) || {};
      const fields = QUALITIES.map((q) => `q${q}`)
        .filter((f) => rv[f] && typeof rv[f].key === 'string' && rv[f].key.startsWith(KEY_PREFIX));
      if (!fields.length) continue;
      const bggId = bggIdOf(g);
      const item = {
        gameId: g.id,
        title: String(g.title || ''),
        bggId,
        qualities: fields.map((f) => f.slice(1)),
        sizeBytes: fields.reduce((n, f) => n + Number(rv[f].sizeBytes || 0), 0),
      };
      if (!bggId) {
        skipped.push({ ...item, reason: 'BGG 번호 없음' });
        continue;
      }
      if (taken.has(bggId) || (await shared.get(bggId))) {
        skipped.push({ ...item, reason: '이 BGG 번호의 공용 영상이 이미 있음' });
        continue;
      }
      taken.add(bggId);
      if (!dryRun) {
        for (const f of fields) {
          await shared.set(bggId, f, rv[f], item.title); // 공용에 먼저 적고 (영상이 비는 순간이 없게)
          await games.setRuleVideo(storeId, g.id, f, null); // 매장 기록을 지움 (파일은 안 지움)
          if (stats && stats.recordRemove) {
            await stats.recordRemove(storeId, Number(rv[f].sizeBytes || 0)).catch((e) => console.warn('[영상] 용량 기록 실패', e && e.message));
          }
        }
        if (subKeys(rv.subs).length) { // 186차: 자막도 같이 (파일은 그대로 — 기록의 base가 매장 폴더를 가리킴)
          await shared.set(bggId, 'subs', rv.subs);
          await games.setRuleVideo(storeId, g.id, 'subs', null);
        }
        if (Array.isArray(rv.chapters) && rv.chapters.length) { // 157차: 목차도 같이
          await shared.set(bggId, 'chapters', rv.chapters);
          if (rv.chaptersAt) await shared.set(bggId, 'chaptersAt', rv.chaptersAt);
          await games.setRuleVideo(storeId, g.id, 'chapters', null);
          if (rv.chaptersAt) await games.setRuleVideo(storeId, g.id, 'chaptersAt', null);
        }
      }
      moved.push(item);
    }
    return { dryRun, storeId, moved, skipped };
  }

  // ── 186차 외국어 자막 ──

  // 기록 → [[언어, 키]] (모양이 이상하면 빈 목록)
  function subKeys(subs) {
    if (!subs || typeof subs.base !== 'string' || !subs.base.startsWith(KEY_PREFIX) || !subs.base.endsWith('/')) return [];
    const at = Number(subs.at);
    if (!Number.isFinite(at) || at <= 0) return [];
    const langs = Array.isArray(subs.langs) ? subs.langs.filter((l) => SUB_LANGS.includes(l)) : [];
    return langs.map((l) => [l, `${subs.base}${at}_sub_${l}.vtt`]);
  }
  function subUrls(subs) {
    const keys = subKeys(subs);
    if (!keys.length || !storage) return null;
    const out = {};
    for (const [l, key] of keys) out[l] = storage.downloadUrl(key, PLAY_EXPIRES);
    return out;
  }
  function subsInfo(subs) {
    const keys = subKeys(subs);
    if (!keys.length) return null;
    return { langs: keys.map(([l]) => l), cues: (subs.cues && typeof subs.cues === 'object') ? subs.cues : {},
      uploadedAt: new Date(Number(subs.at)).toISOString() };
  }
  async function removeSubFiles(subs, keep = null) {
    const keepSet = new Set(subKeys(keep).map(([, k]) => k));
    for (const [, key] of subKeys(subs)) {
      if (keepSet.has(key) || !storage) continue;
      await storage.remove(key).catch((e) => console.warn('[자막] 파일 삭제 실패', key, e && e.message));
    }
  }
  // { subs: { en, zh, ja } } → 새 기록(없으면 null). 파일은 R2에 직접 올림
  async function putSubs(base, body, durationSec) {
    needStorage();
    if (typeof storage.put !== 'function') throw httpError(503, 'R2_NOT_CONNECTED', '영상 저장소가 자막 올리기를 지원하지 않아요.');
    const input = body && body.subs && typeof body.subs === 'object' ? body.subs : {};
    const unknown = Object.keys(input).filter((k) => !SUB_LANGS.includes(k));
    if (unknown.length) throw httpError(400, 'INVALID_LANG', `자막 언어는 ${SUB_LANGS.join('·')}만 돼요. (${unknown.join(', ')})`);
    const clean = {};
    for (const l of SUB_LANGS) {
      const v = input[l];
      if (v == null || v === '') continue;
      clean[l] = cleanVtt(v, durationSec, l);
    }
    const langs = Object.keys(clean);
    if (!langs.length) return null;
    const at = now();
    const done = [];
    try {
      for (const l of langs) {
        const key = `${base}${at}_sub_${l}.vtt`;
        await storage.put(key, clean[l].text, SUB_TYPE);
        done.push(key);
      }
    } catch (e) {
      for (const k of done) await storage.remove(k).catch(() => {});
      throw httpError(502, 'SUBTITLE_UPLOAD_FAILED', '자막을 저장소에 올리지 못했어요. 다시 시도해 주세요.');
    }
    return { base, at, langs, cues: Object.fromEntries(langs.map((l) => [l, clean[l].cues])) };
  }

  // 매장 영상 자막 (관리자) { gameId, subs }
  async function setSubtitles(body, storeId) {
    needStore(storeId);
    const gameId = cleanGameId(body.gameId);
    const game = await needGame(storeId, gameId);
    const rv = game.ruleVideo || {};
    if (!rv.q1080 && !rv.q720) throw httpError(404, 'NO_VIDEO', '매장 룰 영상을 먼저 올려 주세요.');
    const subs = await putSubs(`${KEY_PREFIX}${storeId}/${gameId}/`, body, durationOf(rv));
    await games.setRuleVideo(storeId, gameId, 'subs', subs);
    await removeSubFiles(rv.subs, subs);
    return { subtitles: subsInfo(subs) };
  }

  // 공용 영상 자막 (운영자) { bggId, subs }
  async function sharedSubtitles(body) {
    needShared();
    const bggId = cleanBggId(body.bggId);
    const entry = notAlias(await shared.get(bggId), bggId); // 348차
    if (!entry || (!entry.q1080 && !entry.q720)) throw httpError(404, 'NO_VIDEO', '이 BGG 번호의 공용 영상이 없어요.');
    const subs = await putSubs(`${SHARED_PREFIX}${bggId}/`, body, durationOf(entry));
    await shared.set(bggId, 'subs', subs);
    await removeSubFiles(entry.subs, subs);
    return { subtitles: subsInfo(subs) };
  }

  // 348차 BGG 연결 (운영자) { bggId: 원래 영상 번호, aliasId: 같은 영상을 쓸 다른 번호 }
  async function sharedAlias(body) {
    needShared();
    if (!shared.setAlias) throw httpError(503, 'NO_ALIAS', 'BGG 연결 기능이 연결되지 않았어요.');
    const bggId = cleanBggId(body.bggId);
    const aliasId = cleanBggId(body.aliasId);
    if (aliasId === bggId) throw httpError(400, 'SAME_BGG', '같은 번호는 연결할 수 없어요.');
    const main = await shared.get(bggId);
    if (!main || (!main.q1080 && !main.q720)) throw httpError(404, 'NO_VIDEO', `BGG #${bggId}의 공용 영상이 없어요. 영상부터 올려 주세요.`);
    if (main.aliasOf) throw httpError(409, 'IS_ALIAS', `BGG #${bggId}는 이미 #${main.aliasOf}에 연결된 번호예요. 원래 영상 번호로 연결해 주세요.`);
    const cur = await shared.get(aliasId);
    if (cur && !cur.aliasOf) {
      throw httpError(409, 'ALIAS_HAS_VIDEO', `BGG #${aliasId}에는 이미 따로 올린 공용 영상이 있어요. 그 영상을 먼저 지운 뒤 연결해 주세요.`);
    }
    await shared.setAlias(aliasId, bggId);
    return { ok: true, bggId, aliasId };
  }

  async function sharedAliasRemove(body) {
    needShared();
    if (!shared.setAlias) throw httpError(503, 'NO_ALIAS', 'BGG 연결 기능이 연결되지 않았어요.');
    const aliasId = cleanBggId(body.aliasId);
    const cur = await shared.get(aliasId);
    if (!cur || !cur.aliasOf) throw httpError(404, 'NOT_ALIAS', `BGG #${aliasId}는 연결된 번호가 아니에요.`);
    await shared.setAlias(aliasId, null);
    return { ok: true, aliasId };
  }

  // 349차 매장별 영상 현황 (운영자) { storeId } — 매장 게임을 분류: 공용 영상 / 연결된 번호 / 매장 영상 / 영상 없음 / BGG 번호 없음
  async function sharedStoreStatus(body) {
    needShared();
    if (!games.listAll) throw httpError(503, 'NO_LIST', '게임 목록 기능이 연결되지 않았어요.');
    const storeId = needStore(String(body.storeId == null ? '' : body.storeId).trim());
    const map = (await shared.list()) || {};
    const hasVideo = (e) => !!(e && (e.q1080 || e.q720));
    const primaries = Object.entries(map)
      .filter(([, e]) => hasVideo(e) && !e.aliasOf)
      .map(([bggId, e]) => ({ bggId, title: String(e.title || '') }));
    const list = await games.listAll(storeId); // [{ id, title, bggName, geekId, isAvailable, ruleVideo, ruleVideoUrl }]
    const groups = { shared: [], alias: [], own: [], none: [], noBgg: [] };
    let hiddenSkipped = 0;
    for (const g of list) {
      if (g && g.isAvailable === false) {
        hiddenSkipped++;
        continue;
      }
      const bggId = bggIdOf(g);
      const item = { id: g.id, title: String(g.title || ''), bggId };
      const rv = g.ruleVideo || {};
      const own = QUALITIES.some((q) => rv[`q${q}`] && rv[`q${q}`].key) || String(g.ruleVideoUrl || '').startsWith('http');
      if (own) {
        groups.own.push(item);
        continue;
      }
      if (!bggId) {
        groups.noBgg.push(item);
        continue;
      }
      const e = map[bggId];
      if (hasVideo(e)) {
        if (e.aliasOf) {
          const m = map[e.aliasOf];
          groups.alias.push({ ...item, primary: e.aliasOf, primaryTitle: String((m && m.title) || '') });
        } else {
          groups.shared.push(item);
        }
        continue;
      }
      groups.none.push({ ...item, suggestions: suggestFor([g.title, g.bggName, g.titleEn], primaries) });
    }
    for (const k of Object.keys(groups)) groups[k].sort((a, b) => a.title.localeCompare(b.title));
    const counts = Object.fromEntries(Object.entries(groups).map(([k, v]) => [k, v.length]));
    return { storeId, total: list.length - hiddenSkipped, counts, groups, hiddenSkipped };
  }

  return { uploadUrl, confirm, remove, playUrl, sharedUploadUrl, sharedConfirm, sharedRemove, sharedList, moveStoreToShared,
    introUploadUrl, introConfirm, introRemove, introList, setChapters, sharedChapters, setSubtitles, sharedSubtitles,
    sharedAlias, sharedAliasRemove, sharedStoreStatus };
}

// 메모리 인트로 기록 (테스트·로컬 개발용) — Firestore 쪽은 index.js createIntroVideos
function createMemoryIntroVideos() {
  const map = new Map();
  return {
    map,
    async get(storeId) { return map.has(storeId) ? { ...map.get(storeId) } : null; },
    async set(storeId, info) { if (info == null) map.delete(storeId); else map.set(storeId, info); },
    async list() { return Object.fromEntries(map); },
  };
}

// 348차: 연결된 BGG 번호(aliasOf) 사본을 원래 영상 기록에서 다시 만듦 — videos 객체를 직접 고침.
// 원래 영상이 없어졌거나 원래 번호 자신이 연결 번호면 사본을 지움. 반환: 바뀐 게 있으면 true
function syncAliasCopies(videos) {
  let changed = false;
  for (const k of Object.keys(videos)) {
    const a = videos[k];
    if (!a || !a.aliasOf) continue;
    const m = videos[a.aliasOf];
    if (!m || m.aliasOf || (!m.q1080 && !m.q720)) {
      delete videos[k];
      changed = true;
    } else {
      videos[k] = { ...m, aliasOf: a.aliasOf };
    }
  }
  return changed;
}

// 메모리 공용 영상 기록 (테스트·로컬 개발용) — Firestore 쪽은 index.js createSharedVideos
function createMemorySharedVideos() {
  const map = new Map();
  const clone = (v) => JSON.parse(JSON.stringify(v));
  function sync() {
    const obj = Object.fromEntries(map);
    syncAliasCopies(obj);
    map.clear();
    for (const [k, v] of Object.entries(obj)) map.set(k, v);
  }
  return {
    map,
    async get(bggId) { return map.has(bggId) ? clone(map.get(bggId)) : null; },
    async set(bggId, field, info, title) {
      const e = map.get(bggId) || { title: '' };
      if (title) e.title = title;
      if (info == null) delete e[field];
      else e[field] = info;
      if (!e.q1080 && !e.q720) map.delete(bggId);
      else map.set(bggId, e);
      sync();
    },
    async setAlias(aliasId, primaryId) {
      if (primaryId == null) {
        if (map.get(aliasId) && map.get(aliasId).aliasOf) map.delete(aliasId);
        return;
      }
      const m = map.get(primaryId);
      if (!m || m.aliasOf) throw new Error('원래 영상이 없어요');
      map.set(aliasId, { ...clone(m), aliasOf: primaryId });
    },
    async list() { return Object.fromEntries(map); },
  };
}

module.exports = { createVideoApi, syncAliasCopies, normTitle, suggestFor, cleanChapters, cleanVtt, SUB_LANGS, MAX_CHAPTERS, createMemorySharedVideos, createMemoryIntroVideos, INTRO_PREFIX, INTRO_MAX_BYTES, MAX_BYTES, PLAY_EXPIRES, UPLOAD_EXPIRES, SHARED_PREFIX };

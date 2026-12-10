'use strict';
// 손님 폰 게임 목록 (327차 설계 → 1단계, 설계서: 메뉴얼 모음\손님 폰 QR 주문 설계서.md)
//
//   손님 폰은 Firestore를 직접 읽지 않는다. 서버가 게임·장르·난이도·영업 시간을 '허용한 칸만' 골라 JSON 한 파일(스냅샷)로 만들어
//   Cloud Storage에 두고, 손님 폰은 아래 주소로 받는다 (Hosting CDN이 캐시 → 읽기·함수 호출을 아낌).
//     GET  /api/guest/meta?s=매장                → 켜져 있는지·스냅샷 주소(버전 포함)·매장 이름. CDN 10분 캐시
//     GET  /api/guest/catalog?s=매장&v=버전      → 스냅샷 JSON. 버전이 주소에 들어 있어 1년 캐시(바뀌면 주소가 바뀜)
//     POST /api/guest/rebuild (관리자)            → 지금 새로 만들기 ([손님 폰 목록 새로 만들기] 버튼)
//
//   설정: stores/{매장}/settings/guestWeb { listEnabled:false, orderEnabled:false, (서버가 씀) catalogV, catalogBuiltAt, catalogSig, checkedAt }
//     기본은 꺼짐 → 켜기 전에는 매장에 아무 변화 없음. (listEnabled 또는 orderEnabled 중 하나라도 켜지면 목록이 열림)
//   새로 만드는 때: ① 처음 ② 관리자 버튼 ③ meta가 불릴 때 마지막 확인 후 60분이 지났고 서명(sig)이 달라졌을 때
//     sig = 게임 최근 syncAt + 지운 게임 + 새로고침 신호 + 영업 시간·난이도(storeInfo)·장르 문서의 바뀐 시각 → 5번 읽기(확인 1번)
//     새로 만들기 1번 = 게임 문서 전부 읽기(약 650) + 설정 3~4 — 바뀐 날만. 손님이 없으면 확인도 안 함(meta가 안 불림).
//   안전: 스냅샷에는 아래 ALLOW 칸만 들어간다 (와이파이·메모·비밀번호·내부 ID 등은 코드로 막힘 — 시험으로 확인).

const MIN = 60 * 1000;
const CHECK_EVERY_MS = 60 * MIN;
const SCHEMA = 1;

const LANGS = ['en', 'zh', 'ja'];
const TR_FIELDS = ['description', 'howTo', 'goodFor', 'pickNote', 'tags', 'time', 'players'];

function str(v) {
  return v == null ? '' : String(v).trim();
}
function int(v) {
  const n = typeof v === 'number' ? v : Number(String(v == null ? '' : v).trim());
  return Number.isFinite(n) ? Math.trunc(n) : null;
}
function tsMs(v) {
  if (!v) return 0;
  if (typeof v === 'number') return v;
  if (typeof v.toMillis === 'function') return v.toMillis();
  if (v instanceof Date) return v.getTime();
  if (typeof v._seconds === 'number') return v._seconds * 1000 + Math.floor((v._nanoseconds || 0) / 1e6);
  return 0;
}
function httpsUrl(v) {
  const s = str(v);
  return s.startsWith('https://') ? s : '';
}

// 게임 문서 → 손님이 봐도 되는 칸만. difficultyKey: (game) => 난이도 key (매장이 정한 구간 기준)
function pickGame(id, g, difficultyKey) {
  const out = { id: String(id) };
  out.title = str(g.title);
  const bgg = str(g.bggName);
  if (bgg) out.bggName = bgg;
  out.players = str(g.players);
  const mn = int(g.minPlayers);
  const mx = int(g.maxPlayers);
  if (mn != null) out.minPlayers = mn;
  if (mx != null) out.maxPlayers = mx;
  out.time = str(g.time);
  const diff = difficultyKey ? str(difficultyKey(g)) : str(g.difficulty);
  if (diff) out.difficulty = diff;
  const genres = Array.isArray(g.genres) && g.genres.length ? g.genres : g.genre ? [g.genre] : [];
  out.genres = genres.map(str).filter(Boolean);
  const img = httpsUrl(g.imageUrl);
  if (img) out.imageUrl = img;
  // 상세 사진: 고화질은 사진이 바뀌지 않았을 때만 (손님 패드와 같은 규칙, 168차)
  const hd = httpsUrl(g.imageHd);
  if (hd && str(g.imageHdBase) === str(g.imageUrl)) out.imageHd = hd;
  for (const f of ['description', 'howTo', 'goodFor', 'pickNote', 'tags']) {
    const v = str(g[f]);
    if (v) out[f] = v;
  }
  if (g.isRecommended === true) out.recommended = true;
  if (g.staffPick === true) {
    out.staffPick = true;
    const n = str(g.staffPickName);
    const t = str(g.staffPickNote);
    if (n) out.staffName = n;
    if (t) out.staffNote = t;
  }
  if (g.expansion === true) out.expansion = true;
  // NEW 배지: 등록 시각(밀리초) — 폰이 30일 안인지 계산
  if (g.newHidden !== true) {
    const t = tsMs(g.timestamp);
    if (t) out.addedAt = t;
  }
  const tr = {};
  const trSrc = g.translations && typeof g.translations === 'object' ? g.translations : {};
  for (const l of LANGS) {
    const src = trSrc[l];
    if (!src || typeof src !== 'object') continue;
    const o = {};
    for (const f of TR_FIELDS) {
      const v = str(src[f]);
      if (v) o[f] = v;
    }
    if (Object.keys(o).length) tr[l] = o;
  }
  if (Object.keys(tr).length) out.translations = tr;
  return out;
}

// 난이도 문서(storeInfo.difficulty.levels) → 손님 폰용 { id, key?, ko, en, zh, ja, color, max }
const DEFAULT_LEVELS = [
  { id: 1, key: '매우쉬움', ko: '매우쉬움', en: 'Very easy', zh: '非常简单', ja: 'とても簡単', color: '00A1E9', max: 1.3 },
  { id: 2, key: '쉬움', ko: '쉬움', en: 'Easy', zh: '简单', ja: '簡単', color: '23AC3A', max: 1.6 },
  { id: 3, key: '보통', ko: '보통', en: 'Medium', zh: '普通', ja: '普通', color: 'F29700', max: 2.1 },
  { id: 4, key: '어려움', ko: '어려움', en: 'Hard', zh: '困难', ja: '難しい', color: 'EA5417', max: 2.6 },
  { id: 5, key: '매우어려움', ko: '매우어려움', en: 'Very hard', zh: '非常困难', ja: 'とても難しい', color: 'D80051', max: 3.1 },
  { id: 6, key: '전문', ko: '전문', en: 'Expert', zh: '专家', ja: '上級', color: '231917', max: null },
];

function normalizeLevels(raw) {
  const list = raw && Array.isArray(raw.levels) ? raw.levels : null;
  if (!list || list.length !== 6) return DEFAULT_LEVELS.map((l) => ({ ...l }));
  const byId = new Map();
  for (const l of list) if (l && Number.isInteger(l.id)) byId.set(l.id, l);
  return DEFAULT_LEVELS.map((d) => {
    const s = byId.get(d.id);
    if (!s) return { ...d };
    const color = typeof s.color === 'number' ? (s.color & 0xffffff).toString(16).padStart(6, '0').toUpperCase() : d.color;
    const max = d.max == null ? null : Number.isFinite(Number(s.max)) ? Number(s.max) : d.max;
    return { id: d.id, key: d.key, ko: str(s.ko) || d.ko, en: str(s.en), zh: str(s.zh), ja: str(s.ja), color, max };
  });
}

// weight가 있으면 매장이 정한 구간 기준, 없으면 저장된 난이도 key (손님 패드 gameDifficultyKey와 같은 규칙)
function makeDifficultyKey(levels) {
  return (g) => {
    const w = typeof g.weight === 'number' ? g.weight : Number(g.weight);
    if (g.weight != null && Number.isFinite(w) && w > 0) {
      for (const l of levels) if (l.max == null || w < l.max) return l.key;
    }
    return str(g.difficulty);
  };
}

function normalizeGenres(raw) {
  const items = raw && Array.isArray(raw.items) ? raw.items.map(str).filter(Boolean) : [];
  const out = { items, translations: {} };
  const tr = raw && raw.translations && typeof raw.translations === 'object' ? raw.translations : {};
  for (const l of LANGS) {
    const m = tr[l];
    if (!m || typeof m !== 'object') continue;
    const o = {};
    for (const [k, v] of Object.entries(m)) if (str(v)) o[str(k)] = str(v);
    if (Object.keys(o).length) out.translations[l] = o;
  }
  return out;
}

function normalizeHours(raw) {
  if (!raw || typeof raw !== 'object') return null;
  const open = str(raw.open);
  const close = str(raw.close);
  if (!/^\d{1,2}:\d{2}$/.test(open) || !/^\d{1,2}:\d{2}$/.test(close)) return null;
  const closedDays = Array.isArray(raw.closedDays) ? raw.closedDays.map(Number).filter((d) => Number.isInteger(d) && d >= 1 && d <= 7) : [];
  const h = { open, close, closedDays };
  const lo = str(raw.lastOrder);
  if (/^\d{1,2}:\d{2}$/.test(lo)) h.lastOrder = lo;
  return h;
}

// 순수 함수: 읽어 온 것 → 스냅샷 객체. parts = { games: [{id, ...data}], genres, storeInfo, name }
function buildCatalog({ store, name, games, genres, storeInfo, nowMs }) {
  const info = storeInfo || {};
  const levels = normalizeLevels(info.difficulty);
  const diffKey = makeDifficultyKey(levels);
  const list = [];
  for (const g of games || []) {
    if (!g || g.isAvailable !== true) continue;
    const item = pickGame(g.id, g, diffKey);
    if (!item.title && !item.bggName) continue;
    list.push(item);
  }
  list.sort((a, b) => a.id.localeCompare(b.id)); // 같은 데이터면 같은 파일(내용 비교·캐시에 유리)
  return {
    schema: SCHEMA,
    store,
    name: str(name),
    builtAt: nowMs,
    hours: normalizeHours(info.hours),
    difficulty: levels,
    genres: normalizeGenres(genres),
    games: list,
  };
}

// ── 데이터 접근 ──
// Firestore: stores/{매장}/games(isAvailable) · settings/{storeInfo,genres,appRefresh,gameDeletes,guestWeb}
// 스냅샷 파일: Storage stores/{매장}/guest/catalog-{v}.json (지난 버전은 새로 만들 때 지움)
function createFirestoreGuest(db, getBucket) {
  const { FieldValue } = require('firebase-admin/firestore');
  const store = (id) => db.collection('stores').doc(id);
  const settings = (id) => store(id).collection('settings');
  return {
    async getGuestSettings(storeId) {
      const d = await settings(storeId).doc('guestWeb').get();
      return d.exists ? d.data() : {};
    },
    async patchGuestSettings(storeId, fields) {
      await settings(storeId).doc('guestWeb').set({ ...fields, serverAt: FieldValue.serverTimestamp() }, { merge: true });
    },
    // 바뀜 확인용 서명 — 읽기 5
    async readSignature(storeId) {
      const [latest, del, refresh, info, genres] = await Promise.all([
        store(storeId).collection('games').orderBy('syncAt', 'desc').limit(1).get(),
        settings(storeId).doc('gameDeletes').get(),
        settings(storeId).doc('appRefresh').get(),
        settings(storeId).doc('storeInfo').get(),
        settings(storeId).doc('genres').get(),
      ]);
      const ut = (d) => (d.exists && d.updateTime ? d.updateTime.toMillis() : 0);
      const latestSync = latest.docs.length ? tsMs(latest.docs[0].get('syncAt')) : 0;
      const r = refresh.exists ? refresh.data() : {};
      return [latestSync, ut(del), tsMs(r.gamesUpdatedAt), tsMs(r.gamesChangedAt), ut(info), ut(genres)].join('.');
    },
    async readParts(storeId) {
      const [games, info, genres] = await Promise.all([
        store(storeId).collection('games').where('isAvailable', '==', true).get(),
        settings(storeId).doc('storeInfo').get(),
        settings(storeId).doc('genres').get(),
      ]);
      return {
        games: games.docs.map((d) => ({ id: d.id, ...d.data() })),
        storeInfo: info.exists ? info.data() : {},
        genres: genres.exists ? genres.data() : {},
      };
    },
    async saveSnapshot(storeId, v, json) {
      const bucket = getBucket();
      const prefix = `stores/${storeId}/guest/catalog-`;
      const file = bucket.file(`${prefix}${v}.json`);
      await file.save(JSON.stringify(json), { contentType: 'application/json; charset=utf-8', resumable: false });
      const [files] = await bucket.getFiles({ prefix });
      await Promise.all(files.filter((f) => f.name !== file.name).map((f) => f.delete().catch(() => {})));
    },
    async loadSnapshot(storeId, v) {
      const file = getBucket().file(`stores/${storeId}/guest/catalog-${v}.json`);
      const [exists] = await file.exists();
      if (!exists) return null;
      const [buf] = await file.download();
      return JSON.parse(buf.toString('utf8'));
    },
  };
}

// 테스트용 메모리 구현
function createMemoryGuest({ settings = {}, games = {}, storeInfo = {}, genres = {}, sig = {} } = {}) {
  const files = new Map();
  const counters = { readSignature: 0, readParts: 0, saveSnapshot: 0 };
  return {
    files,
    counters,
    settings,
    sig,
    async getGuestSettings(s) {
      return JSON.parse(JSON.stringify(settings[s] || {}));
    },
    async patchGuestSettings(s, f) {
      settings[s] = { ...(settings[s] || {}), ...f };
    },
    async readSignature(s) {
      counters.readSignature++;
      return sig[s] || '0';
    },
    async readParts(s) {
      counters.readParts++;
      return { games: games[s] || [], storeInfo: storeInfo[s] || {}, genres: genres[s] || {} };
    },
    async saveSnapshot(s, v, json) {
      counters.saveSnapshot++;
      for (const k of [...files.keys()]) if (k.startsWith(`${s}/`)) files.delete(k);
      files.set(`${s}/${v}`, JSON.parse(JSON.stringify(json)));
    },
    async loadSnapshot(s, v) {
      return files.get(`${s}/${v}`) || null;
    },
  };
}

// ── API ──
// route 반환: { body, cache?, status? } — app.js가 cache를 Cache-Control로 바꿔 줌
function createGuestRoutes({ data, getAccount, now = () => Date.now(), httpError, metaCacheSec = 600 }) {
  async function rebuild(storeId, account) {
    const nowMs = now();
    const [parts, sig] = await Promise.all([data.readParts(storeId), data.readSignature(storeId)]);
    const catalog = buildCatalog({ store: storeId, name: account && account.name, nowMs, ...parts });
    const v = nowMs.toString(36);
    await data.saveSnapshot(storeId, v, catalog);
    await data.patchGuestSettings(storeId, { catalogV: v, catalogBuiltAt: nowMs, catalogSig: sig, checkedAt: nowMs, catalogGames: catalog.games.length, name: catalog.name });
    return { v, games: catalog.games.length, builtAt: nowMs, name: catalog.name };
  }

  function storeParam(req) {
    const s = str(req.query && req.query.s).toLowerCase();
    if (!/^[a-z0-9][a-z0-9_-]{0,40}$/.test(s)) throw httpError(400, 'BAD_STORE', '매장 주소가 잘못됐어요.');
    return s;
  }

  // 로그인 없는 주소는 매장 상태만 확인(app.js가 1분 기억 — 읽기 거의 0). 이름은 새로 만들 때 설정 문서에 적어 둠
  async function requireActive(storeId, ctx) {
    const status = await ctx.storeStatus(storeId);
    if (status !== 'active') throw httpError(404, 'NO_STORE', '지금은 열 수 없는 매장이에요.');
  }

  async function route(req, path, ctx) {
    if (path === '/api/guest/meta' && req.method === 'GET') {
      ctx.rate(`guest-meta:${ctx.ip}`, 60, MIN, '손님 폰 안내');
      const storeId = storeParam(req);
      await requireActive(storeId, ctx);
      let st = await data.getGuestSettings(storeId);
      const on = st.listEnabled === true || st.orderEnabled === true;
      if (!on) return { status: 200, body: { ok: true, enabled: false }, cache: `public, max-age=60, s-maxage=${metaCacheSec}` };
      const nowMs = now();
      let stale = !st.catalogV;
      if (!stale && nowMs - (Number(st.checkedAt) || 0) >= CHECK_EVERY_MS) {
        // 다른 요청이 또 확인하지 않게 먼저 찍음 (인스턴스끼리 겹치면 한 번 더 확인하는 정도)
        await data.patchGuestSettings(storeId, { checkedAt: nowMs });
        stale = (await data.readSignature(storeId)) !== st.catalogSig;
      }
      if (stale) {
        try {
          const r = await rebuild(storeId, await getAccount(storeId));
          st = { ...st, catalogV: r.v, catalogBuiltAt: r.builtAt, name: r.name };
        } catch (e) {
          if (!st.catalogV) throw e; // 처음이면 줄 게 없음. 예전 것이 있으면 그걸로 (다음 확인 때 다시)
          console.warn('[손님 폰] 목록 새로 만들기 실패', storeId, e && e.message);
        }
      }
      return {
        status: 200,
        cache: `public, max-age=60, s-maxage=${metaCacheSec}`,
        body: {
          ok: true,
          enabled: true,
          list: st.listEnabled === true || st.orderEnabled === true,
          order: st.orderEnabled === true,
          name: str(st.name),
          v: st.catalogV,
          builtAt: st.catalogBuiltAt,
          catalog: `/api/guest/catalog?s=${encodeURIComponent(storeId)}&v=${encodeURIComponent(st.catalogV)}`,
        },
      };
    }
    if (path === '/api/guest/catalog' && req.method === 'GET') {
      ctx.rate(`guest-cat:${ctx.ip}`, 30, MIN, '손님 폰 게임 목록');
      const storeId = storeParam(req);
      const v = str(req.query && req.query.v);
      if (!/^[a-z0-9]{1,20}$/.test(v)) throw httpError(400, 'BAD_VERSION', '버전이 잘못됐어요.');
      const st = await data.getGuestSettings(storeId); // 꺼진 매장·정지 매장은 안 내보냄 (CDN에 이미 있는 건 그대로)
      if (!(st.listEnabled === true || st.orderEnabled === true)) throw httpError(404, 'OFF', '지금은 열 수 없어요.');
      await requireActive(storeId, ctx);
      const snap = await data.loadSnapshot(storeId, v);
      if (!snap) throw httpError(404, 'NO_CATALOG', '목록이 바뀌었어요. 새로 고쳐 주세요.');
      return { status: 200, body: snap, cache: 'public, max-age=3600, s-maxage=31536000, immutable' };
    }
    if (path === '/api/guest/rebuild' && req.method === 'POST') {
      const user = await ctx.requireAdmin(req);
      ctx.rate(`guest-rebuild:${user.store}`, 10, 60 * MIN, '손님 폰 목록 새로 만들기');
      await requireActive(user.store, ctx);
      return { status: 200, body: { ok: true, ...(await rebuild(user.store, await getAccount(user.store))) } };
    }
    throw httpError(404, 'NOT_FOUND', '없는 주소예요.');
  }

  // 329차: 운영자 페이지 스위치(features.guestWeb)와 같이 목록 켜기·끄기를 설정 문서에 적음 (meta·catalog는 이 값을 읽음)
  async function setListEnabled(storeId, on) {
    await data.patchGuestSettings(storeId, { listEnabled: on === true, updatedAt: now() });
  }
  return { route, rebuild, setListEnabled };
}

module.exports = {
  CHECK_EVERY_MS, SCHEMA, pickGame, buildCatalog, normalizeLevels, makeDifficultyKey,
  createFirestoreGuest, createMemoryGuest, createGuestRoutes,
};

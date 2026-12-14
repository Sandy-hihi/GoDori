'use strict';
// 손님 폰 게임 목록 (327차 설계 → 1단계, 설계서: QR기능지원\손님 폰 QR 주문 설계서.md)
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
// sharedVideoIds: 공용 룰 영상이 있는 BGG 번호 모음(Set) — 주문을 켠 매장(영상 모드)일 때만 넘김. 없으면 영상 칸을 아예 안 만듦(예전 스냅샷과 똑같이)
function pickGame(id, g, difficultyKey, sharedVideoIds = null) {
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
  // 369차: 게임 위치(사장님이 쓴 글자 그대로, 번역 안 함 — TR_FIELDS에 넣지 않음). 비면 칸 자체를 안 만듦(예전 스냅샷과 똑같이)
  const loc = str(g.location).slice(0, 60);
  if (loc) out.location = loc;
  if (g.isRecommended === true) out.recommended = true;
  if (g.staffPick === true) {
    out.staffPick = true;
    const n = str(g.staffPickName);
    const t = str(g.staffPickNote);
    if (n) out.staffName = n;
    if (t) out.staffNote = t;
  }
  if (g.expansion === true) out.expansion = true;
  // 336차: 룰 영상이 있는 게임 표시 (주문을 켠 매장만) — 매장 영상 또는 같은 BGG 번호의 공용 영상. 재생 주소는 세션이 있어야 받음
  if (sharedVideoIds) {
    const rv = g.ruleVideo && typeof g.ruleVideo === 'object' ? g.ruleVideo : {};
    const own = ['q1080', 'q720'].some((q) => rv[q] && typeof rv[q].key === 'string' && rv[q].key);
    const bgg = str(g.geekId);
    if (own || (bgg && sharedVideoIds.has(bgg))) out.video = true;
  }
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
function buildCatalog({ store, name, games, genres, storeInfo, nowMs, sharedVideoIds = null }) {
  const info = storeInfo || {};
  const levels = normalizeLevels(info.difficulty);
  const diffKey = makeDifficultyKey(levels);
  const list = [];
  for (const g of games || []) {
    if (!g || g.isAvailable !== true) continue;
    const item = pickGame(g.id, g, diffKey, sharedVideoIds);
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

// ── 메뉴 스냅샷 (334차, 4단계) ──
// 손님 폰이 주문 화면에서 보는 메뉴. 게임 목록과 따로 파일(menu-{v}.json)로 만들어 둠 — 메뉴 읽기는 문서 수만큼이라 한 시간에 한 번만 새로 만듦.
// 허용한 칸만: 이름·카테고리·가격·사진·품절·옵션(이름·가격·필수·최대 개수·품절)·번역. 가격은 보여주기용 — 진짜 가격은 주문 때 서버가 메뉴 문서로 다시 계산.
const { padVisible } = require('./menu-visibility');
const MENU_LANGS = ['en', 'zh', 'ja'];

function trOf(src, field) {
  const out = {};
  if (!src || typeof src !== 'object') return out;
  for (const l of MENU_LANGS) {
    const t = src[l];
    const v = t && typeof t === 'object' ? str(t[field]) : '';
    if (v) out[l] = v;
  }
  return out;
}

function pickMenu(id, m) {
  const out = { id: String(id), name: str(m.name), category: str(m.category) };
  const price = int(m.price);
  out.price = price != null && price > 0 ? price : 0;
  const img = httpsUrl(m.imageUrl);
  if (img) out.imageUrl = img;
  if (m.isSoldOut === true || m.isSoldOut === 'true' || m.posSoldOut === true) out.soldOut = true;
  const so = Number(m.sortOrder);
  if (Number.isFinite(so)) out.sortOrder = so;
  const tr = trOf(m.translations, 'name');
  if (Object.keys(tr).length) out.tr = tr;
  const posOut = Array.isArray(m.posSoldOutOptions) ? m.posSoldOutOptions.map(str) : [];
  const groups = [];
  for (const g of Array.isArray(m.optionGroups) ? m.optionGroups : []) {
    if (!g || typeof g !== 'object') continue;
    const opts = [];
    for (const o of Array.isArray(g.options) ? g.options : []) {
      if (!o || typeof o !== 'object' || !str(o.name)) continue;
      const op = { name: str(o.name), price: Number.isInteger(o.price) ? Math.max(0, o.price) : 0 };
      if (o.isDefault === true) op.isDefault = true;
      if (o.soldOut === true || posOut.includes(`${str(g.groupName)}|${str(o.name)}`)) op.soldOut = true;
      const otr = trOf(o.translations, 'name');
      if (Object.keys(otr).length) op.tr = otr;
      opts.push(op);
    }
    if (!opts.length) continue;
    const max = Math.min(99, Math.max(1, int(g.maxSelect == null ? 1 : g.maxSelect) || 1));
    const gr = { name: str(g.groupName), max, options: opts };
    if (g.isRequired === true) gr.required = true;
    const gtr = trOf(g.translations, 'groupName');
    if (Object.keys(gtr).length) gr.tr = gtr;
    groups.push(gr);
  }
  if (groups.length) out.groups = groups;
  return out;
}

// parts = { menus: [{id, ...data}], categories: { list, translations } } → 카테고리 순서대로, 그 안은 sortOrder(없으면 뒤) → 이름 순
function buildMenu({ store, menus, categories, nowMs }) {
  const c = categories && typeof categories === 'object' ? categories : {};
  const list = Array.isArray(c.list) ? c.list.map(str).filter(Boolean) : [];
  const ctr = c.translations && typeof c.translations === 'object' ? c.translations : {};
  const cats = list.map((name) => {
    const tr = {};
    for (const l of MENU_LANGS) {
      const m = ctr[l];
      const v = m && typeof m === 'object' ? str(m[name]) : '';
      if (v) tr[l] = v;
    }
    return Object.keys(tr).length ? { name, tr } : { name };
  });
  const order = new Map(list.map((n, i) => [n, i]));
  const items = [];
  for (const m of menus || []) {
    if (!m || !padVisible(m)) continue; // 392차: 포스 전용 메뉴는 손님 폰에 안 보임
    const it = pickMenu(m.id, m);
    if (!it.name || !order.has(it.category)) continue; // 매장 카테고리에 없는 메뉴는 손님 패드에도 안 보임
    items.push(it);
  }
  const so = (x) => (typeof x.sortOrder === 'number' ? x.sortOrder : 1e9);
  items.sort((a, b) => order.get(a.category) - order.get(b.category) || so(a) - so(b) || a.name.localeCompare(b.name) || a.id.localeCompare(b.id));
  return { schema: SCHEMA, store, builtAt: nowMs, categories: cats, items };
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
    async readSignature(storeId, video = false) {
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
      // 336차: 영상 모드(주문을 켠 매장)는 꼬리표를 붙여, 주문을 켠 뒤 한 번은 영상 표시를 넣어 다시 만들게 함 (꺼진 매장 서명은 예전과 똑같음)
      return [latestSync, ut(del), tsMs(r.gamesUpdatedAt), tsMs(r.gamesChangedAt), ut(info), ut(genres)].join('.') + (video ? '.v1' : '');
    },
    async readParts(storeId, video = false) {
      const [games, info, genres, shared] = await Promise.all([
        store(storeId).collection('games').where('isAvailable', '==', true).get(),
        settings(storeId).doc('storeInfo').get(),
        settings(storeId).doc('genres').get(),
        video ? db.collection('shared').doc('ruleVideos').get() : null, // 336차: 공용 영상 보관함(문서 1개)
      ]);
      const out = {
        games: games.docs.map((d) => ({ id: d.id, ...d.data() })),
        storeInfo: info.exists ? info.data() : {},
        genres: genres.exists ? genres.data() : {},
      };
      if (video) {
        const vids = shared && shared.exists ? shared.get('videos') : null;
        out.sharedVideoIds = new Set(vids && typeof vids === 'object' ? Object.keys(vids) : []);
      }
      return out;
    },
    // 336차: 인기 순위 위쪽 id 몇 개 — 서버가 매시간 계산해 둔 문서 1개 (settings/popularGames items[].id)
    async readPopular(storeId, n = 5) {
      const d = await settings(storeId).doc('popularGames').get();
      const items = d.exists && Array.isArray(d.get('items')) ? d.get('items') : [];
      return items.map((i) => str(i && i.id)).filter(Boolean).slice(0, n);
    },
    async readMenuParts(storeId) { // 읽기 = 메뉴 문서 수 + 1
      const [menus, cats] = await Promise.all([store(storeId).collection('menus').get(), settings(storeId).doc('categories').get()]);
      return { menus: menus.docs.map((d) => ({ id: d.id, ...d.data() })), categories: cats.exists ? cats.data() : {} };
    },
    async saveMenuSnapshot(storeId, v, json) {
      const bucket = getBucket();
      const prefix = `stores/${storeId}/guest/menu-`;
      const file = bucket.file(`${prefix}${v}.json`);
      await file.save(JSON.stringify(json), { contentType: 'application/json; charset=utf-8', resumable: false });
      const [files] = await bucket.getFiles({ prefix });
      await Promise.all(files.filter((f) => f.name !== file.name).map((f) => f.delete().catch(() => {})));
    },
    async loadMenuSnapshot(storeId, v) {
      const file = getBucket().file(`stores/${storeId}/guest/menu-${v}.json`);
      const [exists] = await file.exists();
      if (!exists) return null;
      const [buf] = await file.download();
      return JSON.parse(buf.toString('utf8'));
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
function createMemoryGuest({ settings = {}, games = {}, storeInfo = {}, genres = {}, sig = {}, menus = {}, categories = {}, sharedVideos = [], popular = {} } = {}) {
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
    async readSignature(s, video = false) {
      counters.readSignature++;
      return (sig[s] || '0') + (video ? '.v1' : '');
    },
    async readParts(s, video = false) {
      counters.readParts++;
      const out = { games: games[s] || [], storeInfo: storeInfo[s] || {}, genres: genres[s] || {} };
      if (video) out.sharedVideoIds = new Set(sharedVideos);
      return out;
    },
    async readPopular(s, n = 5) {
      counters.readPopular = (counters.readPopular || 0) + 1;
      return (popular[s] || []).slice(0, n);
    },
    async saveSnapshot(s, v, json) {
      counters.saveSnapshot++;
      for (const k of [...files.keys()]) if (k.startsWith(`${s}/`) && !k.startsWith(`${s}/menu/`)) files.delete(k);
      files.set(`${s}/${v}`, JSON.parse(JSON.stringify(json)));
    },
    async loadSnapshot(s, v) {
      return files.get(`${s}/${v}`) || null;
    },
    async readMenuParts(s) {
      counters.readMenuParts = (counters.readMenuParts || 0) + 1;
      return { menus: menus[s] || [], categories: categories[s] || {} };
    },
    async saveMenuSnapshot(s, v, json) {
      counters.saveMenuSnapshot = (counters.saveMenuSnapshot || 0) + 1;
      files.set(`${s}/menu/${v}`, JSON.parse(JSON.stringify(json)));
    },
    async loadMenuSnapshot(s, v) {
      return files.get(`${s}/menu/${v}`) || null;
    },
  };
}

// ── API ──
// route 반환: { body, cache?, status? } — app.js가 cache를 Cache-Control로 바꿔 줌
function createGuestRoutes({ data, getAccount, now = () => Date.now(), httpError, metaCacheSec = 600 }) {
  async function rebuild(storeId, account, video = false) {
    const nowMs = now();
    const [parts, sig] = await Promise.all([data.readParts(storeId, video), data.readSignature(storeId, video)]);
    const catalog = buildCatalog({ store: storeId, name: account && account.name, nowMs, ...parts });
    const v = nowMs.toString(36);
    await data.saveSnapshot(storeId, v, catalog);
    await data.patchGuestSettings(storeId, { catalogV: v, catalogBuiltAt: nowMs, catalogSig: sig, checkedAt: nowMs, catalogGames: catalog.games.length, name: catalog.name });
    return { v, games: catalog.games.length, builtAt: nowMs, name: catalog.name };
  }

  // 메뉴 스냅샷 — 주문 켠 매장만. 읽기 = 메뉴 문서 수 + 1 (약 100)
  async function rebuildMenu(storeId) {
    const nowMs = now();
    const parts = await data.readMenuParts(storeId);
    const menu = buildMenu({ store: storeId, nowMs, ...parts });
    const v = nowMs.toString(36);
    await data.saveMenuSnapshot(storeId, v, menu);
    await data.patchGuestSettings(storeId, { menuV: v, menuBuiltAt: nowMs, menuCheckedAt: nowMs, menuItems: menu.items.length });
    return { v, items: menu.items.length, builtAt: nowMs };
  }
  // 손님 폰이 '품절·메뉴 바뀜' 오류를 만났을 때 — 마지막으로 만든 지 minAgeMs가 안 지났으면 새로 만들지 않고 지금 것을 줌 (읽기 폭주 방지)
  async function refreshMenu(storeId, minAgeMs = 3 * MIN) {
    const st = await data.getGuestSettings(storeId);
    if (st.orderEnabled !== true) return null;
    const nowMs = now();
    if (st.menuV && nowMs - (Number(st.menuBuiltAt) || 0) < minAgeMs) return { v: st.menuV, builtAt: st.menuBuiltAt, reused: true };
    return { ...(await rebuildMenu(storeId)), reused: false };
  }
  // 336차: 인기 순위(위 5개) — 주문을 켠 매장만. 서버가 매시간 계산해 둔 문서 1개를 30분에 한 번만 읽음(인스턴스 기억). 읽기 실패해도 meta는 그대로
  const popCache = new Map();
  async function popularOf(storeId) {
    const hit = popCache.get(storeId);
    if (hit && now() - hit.at < 30 * MIN) return hit.ids;
    let ids = hit ? hit.ids : [];
    try {
      ids = typeof data.readPopular === 'function' ? await data.readPopular(storeId, 5) : [];
    } catch (e) {
      console.warn('[손님 폰] 인기 순위 읽기 실패', storeId, e && e.message);
    }
    if (popCache.size > 200) popCache.clear();
    popCache.set(storeId, { ids, at: now() });
    return ids;
  }
  const menuUrl = (storeId, v) => `/api/guest/menu?s=${encodeURIComponent(storeId)}&v=${encodeURIComponent(v)}`;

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
        stale = (await data.readSignature(storeId, st.orderEnabled === true)) !== st.catalogSig;
      }
      if (stale) {
        try {
          const r = await rebuild(storeId, await getAccount(storeId), st.orderEnabled === true);
          st = { ...st, catalogV: r.v, catalogBuiltAt: r.builtAt, name: r.name };
        } catch (e) {
          if (!st.catalogV) throw e; // 처음이면 줄 게 없음. 예전 것이 있으면 그걸로 (다음 확인 때 다시)
          console.warn('[손님 폰] 목록 새로 만들기 실패', storeId, e && e.message);
        }
      }
      // 334차: 주문을 켠 매장은 메뉴 스냅샷도 — 마지막 확인 후 60분이 지났으면 새로 만듦(메뉴 문서는 바뀜을 싸게 알 길이 없어 시간으로)
      if (st.orderEnabled === true) {
        const nowM = now();
        if (!st.menuV || nowM - (Number(st.menuCheckedAt) || 0) >= CHECK_EVERY_MS) {
          await data.patchGuestSettings(storeId, { menuCheckedAt: nowM });
          try {
            const r = await rebuildMenu(storeId);
            st = { ...st, menuV: r.v, menuBuiltAt: r.builtAt };
          } catch (e) {
            console.warn('[손님 폰] 메뉴 새로 만들기 실패', storeId, e && e.message);
          }
        }
      }
      const popular = st.orderEnabled === true ? await popularOf(storeId) : [];
      return {
        status: 200,
        cache: `public, max-age=60, s-maxage=${metaCacheSec}`,
        body: {
          ok: true,
          enabled: true,
          ...(popular.length ? { popular } : {}),
          ...(st.orderEnabled === true && st.menuV ? { menu: menuUrl(storeId, st.menuV), menuV: st.menuV } : {}),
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
    if (path === '/api/guest/menu' && req.method === 'GET') {
      ctx.rate(`guest-menu:${ctx.ip}`, 30, MIN, '손님 폰 메뉴');
      const storeId = storeParam(req);
      const v = str(req.query && req.query.v);
      if (!/^[a-z0-9]{1,20}$/.test(v)) throw httpError(400, 'BAD_VERSION', '버전이 잘못됐어요.');
      const st = await data.getGuestSettings(storeId);
      if (st.orderEnabled !== true) throw httpError(404, 'OFF', '지금은 열 수 없어요.');
      await requireActive(storeId, ctx);
      const snap = await data.loadMenuSnapshot(storeId, v);
      if (!snap) throw httpError(404, 'NO_MENU', '메뉴가 바뀌었어요. 새로 고쳐 주세요.');
      return { status: 200, body: snap, cache: 'public, max-age=600, s-maxage=31536000, immutable' };
    }
    if (path === '/api/guest/rebuild' && req.method === 'POST') {
      const user = await ctx.requireAdmin(req);
      ctx.rate(`guest-rebuild:${user.store}`, 10, 60 * MIN, '손님 폰 목록 새로 만들기');
      await requireActive(user.store, ctx);
      const gs = await data.getGuestSettings(user.store); // 운영자가 켜지 않은 매장은 목록을 만들지 않음(게임 읽기 약 650 방지)
      if (!(gs.listEnabled === true || gs.orderEnabled === true)) throw httpError(403, 'OFF', '손님 폰 기능이 꺼져 있어요. 운영자에게 요청해 주세요.');
      const out = await rebuild(user.store, await getAccount(user.store), gs.orderEnabled === true);
      const menu = gs.orderEnabled === true ? await rebuildMenu(user.store) : null; // 334차: 주문을 켠 매장은 메뉴도 같이
      return { status: 200, body: { ok: true, ...out, ...(menu ? { menuItems: menu.items } : {}) } };
    }
    throw httpError(404, 'NOT_FOUND', '없는 주소예요.');
  }

  // 329차: 운영자 페이지 스위치(features.guestWeb)와 같이 목록 켜기·끄기를 설정 문서에 적음 (meta·catalog는 이 값을 읽음)
  async function setListEnabled(storeId, on) {
    await data.patchGuestSettings(storeId, { listEnabled: on === true, updatedAt: now() });
  }
  return { route, rebuild, rebuildMenu, refreshMenu, menuUrl, setListEnabled };
}

module.exports = {
  CHECK_EVERY_MS, SCHEMA, pickGame, buildCatalog, pickMenu, buildMenu, normalizeLevels, makeDifficultyKey,
  createFirestoreGuest, createMemoryGuest, createGuestRoutes,
};

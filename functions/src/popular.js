'use strict';
// 인기 보드게임 순위 (197차) — 손님 패드 홈 '인기 보드게임' 위젯(예전 포털 실시간 검색어처럼 1~10위가 돌아감)
//
//   자동 순위 = 최근 30일(오늘 포함, 한국 날짜) 점수
//     게임 상세 1번 = 1점 · 그중 검색해서 연 것 = +2점(합 3점) · 룰 영상 재생 1번 = 3점
//     (statsDaily.gameViews·searchViews — src/insights.js, videoStatsDaily.games — index.js createVideoStats)
//   지운 게임·매장에 없는 게임(isAvailable != true)은 뺌. 위 20개까지 저장 → 패드가 관리자 고정 순위와 섞어 10개를 보여 줌
//   (고정 순위는 홈 배치 위젯 설정 options.pins — 패드·관리자 웹이 섞음, 서버는 모름)
//
//   저장: stores/{매장}/settings/popularGames (서버만 씀, 그 매장 패드·관리자는 읽기 — firestore.rules settings 읽기 규칙)
//     { date: 'YYYY-MM-DD', from, days: 30, items: [{ id, score, views, searches, plays }],
//       yesterday: [게임 ID…], yesterdayDate, updatedAt }
//     yesterday = 날짜가 바뀐 뒤 처음 계산할 때 '전날 마지막 순위'를 옮겨 둔 것 → 패드가 ▲▼·NEW 표시
//
//   계산 때: index.js popularRanks(매시간, 운영 중인 매장 전부) · POST /api/popular/refresh(관리자 웹 [지금 다시 계산])
//   읽기 수(매장 하나, 한 번): statsDaily ≤30 + videoStatsDaily ≤30 + 후보 게임 ≤40 + 순위 문서 1 ≈ 100

const { seoulDateKey } = require('./stores');
const { isOpenAt } = require('./store-hours');

const DAYS = 30;
// 292차: 영업 시간(매장 설정)이 있는 매장은 영업 시간 앞뒤 1시간 안에서만 매시간 계산 (밤·휴무일엔 순위가 거의 안 바뀜 — 서버 비용)
//   영업 시간을 안 정한 매장은 예전처럼 24번. 계산 1번 ≈ 읽기 100, 영업 시간 확인 = 읽기 1(storeInfo)
const HOURS_MARGIN_MIN = 60;
const TOP = 20;
const CANDIDATES = 40;
const DAY_MS = 86400 * 1000;
const MIN = 60 * 1000;
const WEIGHT = { view: 1, search: 2, play: 3 };

function num(v) {
  const n = typeof v === 'number' ? v : Number(v);
  return Number.isFinite(n) && n > 0 ? n : 0;
}

// rows: statsDaily 문서들, videoRows: videoStatsDaily 문서들 → 점수 높은 순 [{ id, score, views, searches, plays }]
function rankPopular(rows = [], videoRows = []) {
  const games = new Map();
  const g = (id) => {
    if (!games.has(id)) games.set(id, { id, score: 0, views: 0, searches: 0, plays: 0 });
    return games.get(id);
  };
  for (const r of rows) {
    for (const [id, n] of Object.entries((r && r.gameViews) || {})) g(id).views += num(n);
    for (const [id, n] of Object.entries((r && r.searchViews) || {})) g(id).searches += num(n);
  }
  for (const v of videoRows) {
    for (const [id, n] of Object.entries((v && v.games) || {})) g(id).plays += num(n);
  }
  const list = [];
  for (const x of games.values()) {
    x.searches = Math.min(x.searches, x.views);
    x.score = x.views * WEIGHT.view + x.searches * WEIGHT.search + x.plays * WEIGHT.play;
    if (x.score > 0) list.push(x);
  }
  return list.sort((a, b) => b.score - a.score || b.plays - a.plays || b.searches - a.searches || a.id.localeCompare(b.id));
}

// 매장 하나 계산해서 저장. data: createFirestorePopular / createMemoryPopular
async function computePopular({ data, storeId, nowMs }) {
  const today = seoulDateKey(new Date(nowMs));
  const from = seoulDateKey(new Date(nowMs - (DAYS - 1) * DAY_MS));
  const [rows, videoRows, prev] = await Promise.all([
    data.daysSince(storeId, from), data.videoDaysSince(storeId, from), data.getPopular(storeId),
  ]);
  const candidates = rankPopular(rows, videoRows).slice(0, CANDIDATES);
  const available = await data.availableGames(storeId, candidates.map((c) => c.id));
  const items = candidates.filter((c) => available.has(c.id)).slice(0, TOP);

  let yesterday = prev && Array.isArray(prev.yesterday) ? prev.yesterday.map(String) : [];
  let yesterdayDate = (prev && prev.yesterdayDate) || null;
  if (prev && prev.date && prev.date !== today && Array.isArray(prev.items)) {
    yesterday = prev.items.map((i) => String(i && i.id)).filter(Boolean);
    yesterdayDate = prev.date;
  }
  const doc = { date: today, from, days: DAYS, items, yesterday: yesterday.slice(0, TOP), yesterdayDate };
  await data.savePopular(storeId, doc);
  return doc;
}

// 운영 중인 매장 전부 (매시간). 한 매장이 실패해도 나머지는 계속
async function refreshAllStores({ data, stores, nowMs, log = console }) {
  const list = (await stores.listStores()).filter((s) => s.status === 'active');
  let ok = 0;
  let skipped = 0;
  for (const s of list) {
    try {
      const hours = data.getStoreHours ? await data.getStoreHours(s.id) : null;
      if (isOpenAt(hours, nowMs, HOURS_MARGIN_MIN) === false) {
        skipped++;
        continue;
      }
      await computePopular({ data, storeId: s.id, nowMs });
      ok++;
    } catch (e) {
      log.warn('[인기 순위] 계산 실패', s.id, e && e.message);
    }
  }
  return { stores: list.length, ok, skipped };
}

// ── 저장소 ──

function createFirestorePopular(db) {
  const { FieldValue } = require('firebase-admin/firestore');
  const store = (id) => db.collection('stores').doc(id);
  return {
    async daysSince(storeId, from) {
      const snap = await store(storeId).collection('statsDaily').where('date', '>=', from).get();
      return snap.docs.map((d) => d.data());
    },
    async videoDaysSince(storeId, from) {
      const snap = await store(storeId).collection('videoStatsDaily').where('date', '>=', from).get();
      return snap.docs.map((d) => d.data());
    },
    // 292차: 매장 설정 영업 시간 (없으면 null)
    async getStoreHours(storeId) {
      const d = await store(storeId).collection('settings').doc('storeInfo').get();
      return d.exists ? d.data().hours || null : null;
    },
    async getPopular(storeId) {
      const d = await store(storeId).collection('settings').doc('popularGames').get();
      return d.exists ? d.data() : null;
    },
    async savePopular(storeId, doc) {
      await store(storeId).collection('settings').doc('popularGames').set({ ...doc, updatedAt: FieldValue.serverTimestamp() });
    },
    // 지금 매장에 있는(isAvailable == true) 게임 ID만
    async availableGames(storeId, ids) {
      if (!ids.length) return new Set();
      const games = store(storeId).collection('games');
      const docs = await db.getAll(...ids.map((id) => games.doc(id)));
      return new Set(docs.filter((d) => d.exists && d.get('isAvailable') === true).map((d) => d.id));
    },
  };
}

// 테스트용 — daily: { 매장: [statsDaily 문서] }, video: { 매장: [videoStatsDaily 문서] }, available: { 매장: [게임 ID] }
function createMemoryPopular({ daily = {}, video = {}, available = {}, saved = {}, hours = {} } = {}) {
  return {
    saved,
    async getStoreHours(storeId) {
      return hours[storeId] || null;
    },
    async daysSince(storeId, from) {
      return (daily[storeId] || []).filter((d) => d.date >= from);
    },
    async videoDaysSince(storeId, from) {
      return (video[storeId] || []).filter((d) => d.date >= from);
    },
    async getPopular(storeId) {
      return saved[storeId] ? JSON.parse(JSON.stringify(saved[storeId])) : null;
    },
    async savePopular(storeId, doc) {
      saved[storeId] = JSON.parse(JSON.stringify(doc));
    },
    async availableGames(storeId, ids) {
      const has = new Set(available[storeId] || []);
      return new Set(ids.filter((id) => has.has(id)));
    },
  };
}

// ── API ── POST /api/popular/refresh (관리자) → 그 매장 순위를 지금 다시 계산해서 돌려줌
function createPopularRoutes({ data, now = () => Date.now(), httpError }) {
  async function route(req, path, ctx) {
    if (path === '/api/popular/refresh' && req.method === 'POST') {
      const user = await ctx.requireAdmin(req);
      ctx.rate(`popular-refresh:${user.store}`, 20, 60 * MIN, '인기 순위 다시 계산');
      return computePopular({ data, storeId: user.store, nowMs: now() });
    }
    throw httpError(404, 'NOT_FOUND', '없는 주소예요.');
  }
  return { route };
}

module.exports = {
  DAYS, TOP, WEIGHT, rankPopular, computePopular, refreshAllStores,
  createFirestorePopular, createMemoryPopular, createPopularRoutes,
};

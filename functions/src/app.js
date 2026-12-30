'use strict';
// 고도리 관리자 웹이 쓰는 BGG(보드게임긱) 조회 API.
// 게임 데이터 저장은 지금처럼 앱(Flutter)이 Firestore/Storage에 직접 하고, 이 서버는 BGG에서
// 정보·사진을 "가져오는" 일만 한다. (BGG는 브라우저에서 직접 부를 수 없어서 서버가 대신 부른다)
//
//   GET  /api/health              상태 확인 (로그인 불필요)
//   POST /api/auth/store-login    { storeId, password, room, pin? } -> { token, role, store, room } | { needPin }  패드 로그인 (47차)
//   POST /api/auth/login          { storeId, password } -> { token }  관리자 웹 로그인
//   POST /api/store/passwords     (관리자) { padPassword?, pin?, webPassword? }  매장 비밀번호 바꾸기
//   POST /api/admin/migrate-legacy { legacyPassword, storeId, storeName, padPassword }  예전 데이터를 매장으로 복사 (한 번)
//   GET  /api/stores/check-id?id=  아이디 쓸 수 있는지 / POST /api/stores/signup  사장님 가입 신청 (48차, 승인 대기로 만들어짐)
//   POST /api/usage/report        (패드·관리자) { reads }  앱이 센 Firestore 읽기 수 보고
//   POST /api/auth/verify-exit    (패드·관리자) { password }  패드 로그아웃 전 확인 — 패드 비밀번호 또는 관리자 PIN (55차)
//   POST /api/store/features      (관리자) { adminDashboard }  패드 관리자 대시보드 켜기·끄기 (59차, tossPos는 운영자만)
//   /api/ops/*                    운영자 페이지 (로그인, 매장 목록·승인·정지·삭제, 이용 통계, 216차 비밀번호 초기화) — 아래 opsRoute
//   GET  /api/bgg/search?q=이름     이름으로 검색 -> { results: [{ id, name, yearPublished, thumbnail }] }
//   GET  /api/bgg/lookup?id=13     geek ID 상세 -> { geekId, name, bggName, minPlayers, maxPlayers, recommendedPlayers, weight, rank, difficulty }
//   GET  /api/bgg/image?id=13      사진 -> { dataUrl, contentType }
//   POST /api/bgg/details          { ids: [...] } 여러 개 상세(대용량 추가용, 한 번에 최대 30개) -> { games: [...], missing: [...] }
//   /api/video/*                   룰 설명 영상(Cloudflare R2) — 자세한 건 src/video.js
//   /api/toss/*, /api/ops/toss/*   토스 POS 연동 (64차) — 자세한 건 src/toss-routes.js
//   /api/stats/*, /api/ops/insights  매장 통계 — 인기 메뉴·인기 게임 (65차) — 자세한 건 src/insights.js
//   /api/translate/sync           (관리자) 메뉴·공지·이벤트 자동 번역 (83차) — 자세한 건 src/translate.js
//   POST /api/games/info          (관리자) 게임 영어 이름·자세한 설명(AI 요약)·설명 번역 (159차) — src/game-info.js
//   POST /api/order/create        (손님 패드) 주문 만들기 — 가격·이름은 서버가 메뉴 문서로 계산 (147차) — src/orders.js
//   POST /api/auth/stock-login    { storeId, password } -> { token, role }  재고 앱 로그인 (148차 — 재고관리를 신청한 매장만)
//                                 패드 비밀번호 → 직원 { stock: true, store } / 관리자 웹 비밀번호 → 사장님 { admin: true, stock: true, store }
//                                 247차: 직원은 개인 아이디 { storeId, user: 아이디, password } → { stock: true, store, staff: 아이디 } (partner 없앰)
//   POST /api/staff/save          (관리자 웹·사장님 재고 앱) 직원 명단·개인 아이디 (247차) — src/staff.js
//
// 로그인 흐름 (Firebase Authentication, 47차부터 매장별)
//   1) 패드: 매장 아이디 + 패드 비밀번호 + 방 번호(관리자는 0 → PIN 한 번 더) / 관리자 웹: 매장 아이디 + 비밀번호
//   2) 서버가 stores/{매장}/private/account 와 비교 (보안 규칙상 앱에서 읽을 수 없음)
//   3) 맞으면 커스텀 토큰: 패드 { pad: true, store, room } / 관리자 { admin: true, store } -> 앱이 signInWithCustomToken
//      (Firebase가 로그인을 기기에 저장해서 다음에 켤 때 자동 로그인)
//   4) Firestore/Storage 보안 규칙은 token.store 가 그 매장인지, admin·pad·room 으로 권한을 나눔
// /api/bgg/* 와 영상 올리기·지우기는 그 매장 관리자만, /api/video/play-url 은 그 매장 패드·관리자.

const crypto = require('crypto');
const { STAFF_ID_RE, saveStaff, checkStaffPassword } = require('./staff'); // 247차: 직원 개인 아이디
const { STORE_ID_RE, MAX_ROOMS, RESERVED_IDS, STATUSES, cleanStoreId, hashSecret, checkSecret, secretOf, plainHashField, safeEqual, statusError, seoulDateKey, OWNER_FEATURES, cleanFeatures, featureOn } = require('./stores');

const MIN = 60 * 1000;
const IMAGE_MAX_BYTES = 1.5 * 1024 * 1024;
const DETAILS_MAX_IDS = 30;
// 로그인 실패 제한: 같은 IP 15분에 5번 틀리면 그 IP만 잠시 잠금
const LOGIN_LIMITS = [
  { key: (ip) => `ip:${ip}`, max: 5, windowMs: 15 * MIN },
];
// 전체(모든 IP·모든 매장) 1시간 30번은 잠그지 않고 서버 기록에 경보만 남김 (DEF-011, 91차)
// — 예전엔 잠갔는데, 그러면 누구 한 명이 틀린 비밀번호 30번으로 모든 매장 로그인을 1시간 막을 수 있었음
const LOGIN_WATCH = { key: 'global', max: 30, windowMs: 60 * MIN };
// 145차: 매장(아이디)마다 15분 20번 틀리면 그 매장 로그인만 15분 잠금 — IP를 바꿔 가며(또는 X-Forwarded-For를 꾸며서)
// 비밀번호를 맞춰 보는 것을 막음. 다른 매장은 그대로라 91차(DEF-011)의 '한 명이 모든 매장을 막는' 문제는 없음.
// 이미 로그인해 있는 패드·관리자 웹은 영향 없음(새 로그인만 잠김).
const STORE_LIMIT = { key: (storeId) => `store:${storeId}`, max: 20, windowMs: 15 * MIN };
// 147차: 운영자 로그인은 IP와 상관없이 1시간에 10번 틀리면 1시간 잠금 — 운영자 계정은 모든 매장을 관리해서
// IP를 바꿔 가며(X-Forwarded-For를 꾸며서) 비밀번호를 맞춰 보는 것을 막음.
// 대신 누가 일부러 10번 틀리면 운영자도 최대 1시간 못 들어감(사용자 결정 11-24 '잠금만 추가'). 맞히면 기록 초기화.
const OPS_LIMIT = { key: 'ops-login', max: 10, windowMs: 60 * MIN };

// 난이도: BGG geek weight 구간 (월정액권 앱과 같은 기준·색 — 매장 난이도 스티커 색)
const DIFFICULTY_BUCKETS = [
  { max: 1.3, label: '매우쉬움', color: '#00a1e9' },
  { max: 1.6, label: '쉬움', color: '#23ac3a' },
  { max: 2.1, label: '보통', color: '#f29700' },
  { max: 2.6, label: '어려움', color: '#ea5417' },
  { max: 3.1, label: '매우어려움', color: '#d80051' },
];
const DIFFICULTY_EXPERT = { label: '전문', color: '#231917' };
function difficultyFromWeight(weight) {
  if (weight == null || !Number.isFinite(weight)) return null;
  for (const b of DIFFICULTY_BUCKETS) if (weight < b.max) return { label: b.label, color: b.color };
  return { ...DIFFICULTY_EXPERT };
}

function httpError(status, code, message) {
  const e = new Error(message);
  e.status = status;
  e.code = code;
  return e;
}

function bggFail(e) {
  const code = e && e.code;
  if (code === 'BGG_NOT_FOUND') return httpError(404, code, 'BGG에서 게임을 찾을 수 없어요.');
  if (code === 'BGG_NO_IMAGE') return httpError(422, code, '이 게임은 BGG에 등록된 사진이 없어요. 사진을 직접 올려 주세요.');
  if (code === 'BGG_IMAGE_TOO_LARGE') return httpError(413, code, 'BGG 사진 용량이 너무 커요. 사진을 직접 올려 주세요.');
  if (code === 'BGG_IMAGE_UNSUPPORTED_TYPE') return httpError(415, code, '지원하지 않는 사진 형식이에요. 사진을 직접 올려 주세요.');
  if (code === 'BGG_RELAY_OFFLINE') return httpError(503, code, 'BGG 중계 설정이 없어요. BGG 비밀값 등록을 먼저 해 주세요.');
  console.error('[BGG 연결 실패]', e && e.message, e);
  return httpError(502, 'BGG_UNAVAILABLE', 'BGG(보드게임긱)에 연결하지 못했어요. 잠시 후 다시 시도해 주세요.');
}

function detailView(d) {
  return {
    geekId: String(d.id),
    name: d.name,
    bggName: d.bggName && d.bggName !== d.name ? d.bggName : null,
    minPlayers: d.minPlayers,
    maxPlayers: d.maxPlayers,
    recommendedPlayers: d.recommendedPlayers || null,
    weight: d.weight ?? null,
    rank: d.rank ?? null,
    difficulty: difficultyFromWeight(d.weight),
    // 플레이 시간(분, BGG 박스 기준) — 관리자 웹이 소요시간 글자로 바꿔 저장
    minPlayTime: d.minPlayTime ?? null,
    maxPlayTime: d.maxPlayTime ?? null,
    playingTime: d.playingTime ?? null,
  };
}

// 인스턴스 안에서만 세는 간단한 횟수 제한 (함수 인스턴스 수 자체도 index.js에서 제한함)
function createLimiter(now) {
  const hits = new Map();
  return function limit(key, max, windowMs) {
    const t = now();
    const list = (hits.get(key) || []).filter((x) => t - x < windowMs);
    if (list.length >= max) {
      hits.set(key, list);
      return false;
    }
    list.push(t);
    hits.set(key, list);
    return true;
  };
}

// 로컬 개발(flutter run -d chrome = localhost)과 배포된 사이트(관리자 웹 godori-pad, 운영자 godori-ops, 예전 platform6-boardpad)에서만 허용 (49차)
const ALLOWED_ORIGIN_RE = /^(https?:\/\/(localhost|127\.0\.0\.1)(:\d+)?|https:\/\/(platform6-boardpad|godori-pad|godori-ops)\.(web\.app|firebaseapp\.com))$/;

// 요청한 쪽 IP (Hosting을 거치면 x-forwarded-for 맨 앞이 손님 IP). 위조될 수 있어서 전체 제한도 같이 둔다.
function clientIp(headers) {
  const xff = String(headers['x-forwarded-for'] || '').split(',')[0].trim();
  return xff || 'unknown';
}

// stores:           매장 계정 (src/stores.js createFirestoreStores / createMemoryStores)
// getLegacySecrets: async () => ({ pin, webPassword })   예전 settings/adminPin (데이터 옮기기 확인용)
// verifyIdToken:    async (idToken) => 디코딩된 토큰 (틀리면 throw)
// createToken:      async (uid, claims) => 커스텀 토큰 문자열
// attempts:         로그인 실패 기록 (src/attempts.js)
// video:            룰 영상 API (src/video.js createVideoApi). 없으면 /api/video/* 는 503
// ops:              운영자 계정 (src/ops.js)   monitoring: 프로젝트 전체 사용량 (src/ops.js createMonitoring, 없으면 안내)
// revokeStoreTokens: async (storeId, only?) => 그 매장 패드·관리자 로그인 끊기 (정지·거절할 때 — 전부,
//                    120차 비밀번호 바꿀 때 only = { pads, adminPad, adminWeb } 고른 것만)
// toss:             토스 POS 연동 API (src/toss-routes.js createTossRoutes). 없으면 /api/toss/* 는 503
// insights:         매장 통계 API (src/insights.js createInsightRoutes, 65차). 없으면 /api/stats/* 는 503
// translate:        자동 번역 API (src/translate.js createTranslateRoutes, 83차). 없으면 /api/translate/* 는 503
// deleteStoreFiles: async (storeId, r2Keys) => 매장 통째로 지울 때 사진(Storage)·룰 영상(R2) 파일 지우기 (132차)
// orders:           손님 패드 주문 만들기 (src/orders.js createOrderRoutes, 147차). 없으면 /api/order/* 는 503
// p6sync:           월 정액권 앱 → 고도리 게임 맞추기 (src/p6-sync.js createP6SyncRoutes, 149차). 없으면 /api/p6/* 는 503
// gameInfo:         게임 영어 이름·자세한 설명(AI 요약)·설명 번역 (src/game-info.js, 159차). 없으면 /api/games/* 는 503
// ownerPush:        사장님 휴대폰 알림 + 주차 답하기 (src/owner-push.js, 233차). 없으면 /api/owner/*·/api/parking/* 는 503
// stockLive:        재고 지금 수량 바꾸기·재고 부족 신고 (src/stock-live.js, 239차). 없으면 /api/stock/* 는 503
// popular:          인기 보드게임 순위 다시 계산 (src/popular.js createPopularRoutes, 197차). 없으면 /api/popular/* 는 503
function createHandler({
  bgg, stores, getLegacySecrets = async () => ({}), verifyIdToken, createToken, attempts, video = null,
  ops = null, monitoring = null, revokeStoreTokens = async () => {}, now = () => Date.now(), toss = null, insights = null,
  translate = null, deleteStoreFiles = async () => ({}), orders = null, p6sync = null, gameInfo = null, popular = null,
  suggestions = null, // 221차: 건의함
  ownerPush = null, // 233차: 사장님 휴대폰 알림 + 주차 답하기
  stockLive = null, // 239차: 재고 지금 수량·부족 신고
  guestOrder = null, // 329차: 손님 폰 주문(src/guest.js) — 입장·주문·수락·QR 키
  guest = null, // 327차: 손님 폰 게임 목록(src/guest-catalog.js) — 없으면 /api/guest/* 는 503
  credits = null, // 338차: AI 크레딧 계량(src/credits.js) — 운영자 페이지 월 한도·사용량. 없으면 /api/ops/credits 는 빈 값
  stay = null, // 377차: 방 입실·인원 추가·퇴실 + 시간 요금(src/stay-routes.js) — 없으면 /api/stay/* 는 503
  pcpos = null, // 392차: PC 포스 연동(src/pcpos-routes.js) — /api/pcpos/*(포스 기기)·/api/ops/pcpos/*(운영자). 없으면 503
}) {
  const limit = createLimiter(now);

  // 매장 상태(운영 중인지) — 요청마다 문서를 읽지 않게 1분 기억
  const statusCache = new Map();
  async function storeStatus(storeId) {
    const hit = statusCache.get(storeId);
    if (hit && now() - hit.at < MIN) return hit.status;
    const status = await stores.getStatus(storeId);
    statusCache.set(storeId, { status, at: now() });
    return status;
  }

  // 이용량 기록은 실패해도 요청은 그대로
  function recordUsage(storeId, fields) {
    return Promise.resolve()
      .then(() => stores.recordUsage(storeId, fields))
      .catch((e) => console.warn('[이용량] 기록 실패', storeId, e && e.message));
  }

  // 로그인한 사용자의 토큰 확인 -> 디코딩된 토큰
  async function requireUser(req) {
    const m = /^Bearer\s+(.+)$/i.exec(String(req.headers.authorization || ''));
    if (!m) throw httpError(401, 'UNAUTHORIZED', '로그인이 필요해요. 다시 로그인해 주세요.');
    let decoded;
    try {
      decoded = await verifyIdToken(m[1].trim());
    } catch (_) {
      throw httpError(401, 'UNAUTHORIZED', '로그인이 만료됐어요. 다시 로그인해 주세요.');
    }
    if (!decoded) throw httpError(401, 'UNAUTHORIZED', '로그인이 필요해요. 다시 로그인해 주세요.');
    return decoded;
  }

  // 매장 아이디로 로그인한 패드·관리자 (예전 익명 로그인·매장 없는 관리자 토큰은 다시 로그인)
  async function requireStoreUser(req) {
    const decoded = await requireUser(req);
    if (typeof decoded.store !== 'string' || !STORE_ID_RE.test(decoded.store)) {
      throw httpError(403, 'RELOGIN', '매장 아이디로 다시 로그인해 주세요.');
    }
    const status = await storeStatus(decoded.store);
    if (status === null) throw httpError(403, 'RELOGIN', '없는 매장이에요. 다시 로그인해 주세요.');
    const blocked = statusError(status);
    if (blocked) throw blocked;
    return decoded;
  }

  async function requireOps(req) {
    const decoded = await requireUser(req);
    if (decoded.ops !== true) throw httpError(403, 'FORBIDDEN', '운영자만 쓸 수 있어요.');
    return decoded;
  }

  // 329차: 손님 폰 토큰 { guest, gstore, table, sid } — store가 없어서 requireStoreUser는 이 토큰을 거절함
  async function requireGuest(req) {
    const decoded = await requireUser(req);
    if (decoded.guest !== true || typeof decoded.gstore !== 'string' || !STORE_ID_RE.test(decoded.gstore) || typeof decoded.sid !== 'string' || !Number.isInteger(decoded.table)) {
      throw httpError(401, 'SESSION', '주문 시간이 지났어요. 테이블의 QR을 다시 찍어 주세요.');
    }
    const status = await storeStatus(decoded.gstore);
    if (status !== 'active') throw httpError(403, 'CLOSED', '지금은 주문할 수 없는 매장이에요.');
    return decoded;
  }

  async function requireAdmin(req) {
    const decoded = await requireStoreUser(req);
    if (decoded.admin !== true) throw httpError(403, 'FORBIDDEN', '관리자만 쓸 수 있어요.');
    return decoded;
  }

  // ── 로그인 실패 제한 (같은 IP 15분 5번 → 잠금, 전체 1시간 30번 → 경보만) ──
  async function checkLock(ip, storeId = null) {
    for (const l of LOGIN_LIMITS) {
      if (await attempts.isLocked(l.key(ip), l.max, l.windowMs)) {
        throw httpError(429, 'TOO_MANY', '비밀번호를 너무 많이 틀렸어요. 잠시 뒤에 다시 시도해 주세요.');
      }
    }
    if (storeId && await attempts.isLocked(STORE_LIMIT.key(storeId), STORE_LIMIT.max, STORE_LIMIT.windowMs)) {
      throw httpError(429, 'TOO_MANY', '비밀번호를 너무 많이 틀렸어요. 잠시 뒤에 다시 시도해 주세요.');
    }
  }
  async function resetLock(ip, storeId = null) {
    await attempts.reset(LOGIN_LIMITS[0].key(ip));
    if (storeId) await attempts.reset(STORE_LIMIT.key(storeId));
  }
  // 145차: 글자로 저장돼 있던 비밀번호는 로그인에 성공한 순간 해시로 바꿔 저장(실패해도 로그인은 그대로)
  async function upgradePlain(storeId, account, kind, given) {
    const field = plainHashField(account, kind);
    if (!field) return;
    await Promise.resolve(stores.setSecrets(storeId, { [field]: hashSecret(given) }))
      .catch((e) => console.warn('[비밀번호] 해시로 바꾸기 실패', storeId, field, e && e.message));
  }
  async function fail(ip, code, message, storeId = null) {
    for (const l of LOGIN_LIMITS) await attempts.recordFail(l.key(ip), l.windowMs);
    if (storeId) await attempts.recordFail(STORE_LIMIT.key(storeId), STORE_LIMIT.windowMs);
    await attempts.recordFail(LOGIN_WATCH.key, LOGIN_WATCH.windowMs);
    if (await attempts.isLocked(LOGIN_WATCH.key, LOGIN_WATCH.max, LOGIN_WATCH.windowMs)) {
      console.warn(`[로그인 경보] 1시간 동안 틀린 로그인이 ${LOGIN_WATCH.max}번을 넘었어요 — 여러 IP에서 비밀번호를 맞춰 보는 중일 수 있음 (마지막 IP ${ip})`);
    }
    return httpError(401, code, message);
  }

  // 받침에 따라 을/를, 이/가 (91차 — '비밀번호을' 고침. 패드 앱 번역표 guest_messages.dart와 글자가 같아야 함)
  function josa(word, withFinal, withoutFinal) {
    const c = word.charCodeAt(word.length - 1) - 0xAC00;
    return word + (c >= 0 && c < 11172 && c % 28 !== 0 ? withFinal : withoutFinal);
  }
  function textField(v, what, max = 100) {
    const s = typeof v === 'string' ? v.trim() : '';
    if (!s) throw httpError(400, 'EMPTY_PASSWORD', `${josa(what, '을', '를')} 입력해 주세요.`);
    if (s.length > max) throw httpError(400, 'INVALID_PASSWORD', `${josa(what, '이', '가')} 너무 길어요.`);
    return s;
  }

  // 아이디·비밀번호 확인 (틀리면 어느 쪽이 틀렸는지 알려 주지 않음)
  async function checkStorePassword(ip, storeId, given, kind) {
    const account = await stores.getAccount(storeId);
    const ok = account ? checkSecret(given, secretOf(account, kind)) : false;
    if (ok === null) {
      throw httpError(503, 'NO_PASSWORD',
        kind === 'pad' ? '이 매장은 패드 비밀번호가 아직 없어요. 관리자 웹 → 매장 설정에서 만들어 주세요.'
                       : '이 매장은 관리자 비밀번호가 설정되어 있지 않아요.');
    }
    if (!ok) throw await fail(ip, 'WRONG_PASSWORD', '아이디 또는 비밀번호가 올바르지 않습니다.', storeId);
    await upgradePlain(storeId, account, kind, given);
    // 비밀번호가 맞은 뒤에만 승인 대기·정지 여부를 알려 줌
    const blocked = statusError(account.status);
    if (blocked) throw blocked;
    return account;
  }

  // 손님 패드 로그인: { storeId, password, room, pin? }
  //   room 1~방 개수 → 그 방 손님 패드 토큰 { pad: true, store, room }
  //   room 0 → 비밀번호가 맞으면 { needPin: true } → pin까지 보내면 관리자 토큰 { admin: true, store }
  async function storeLogin(req) {
    const body = req.body || {};
    const storeId = cleanStoreId(body.storeId);
    const password = textField(body.password, '비밀번호');
    const room = Number(body.room);
    if (!Number.isInteger(room) || room < 0 || room > MAX_ROOMS) {
      throw httpError(400, 'INVALID_ROOM', '방 번호를 확인해 주세요. (관리자는 0)');
    }
    const ip = clientIp(req.headers);
    await checkLock(ip, storeId);
    const account = await checkStorePassword(ip, storeId, password, 'pad');

    if (room === 0) {
      // 59차: 매장이 패드 관리자 대시보드를 끈 경우 (비밀번호가 맞은 뒤에만 알려 줌)
      if (account.features && account.features.adminDashboard === false) {
        throw httpError(403, 'DASHBOARD_OFF', '이 매장은 패드 관리자 대시보드(방 번호 0)가 꺼져 있어요. 관리자 웹 → 매장 설정에서 다시 켜 주세요.');
      }
      const pin = typeof body.pin === 'string' ? body.pin.trim() : '';
      if (!pin) return { needPin: true, store: storeId, storeName: account.name };
      if (pin.length > 20) throw httpError(400, 'INVALID_PASSWORD', 'PIN이 너무 길어요.');
      const ok = checkSecret(pin, secretOf(account, 'pin'));
      if (ok === null) throw httpError(503, 'NO_PIN', '이 매장은 관리자 PIN이 설정되어 있지 않아요.');
      if (!ok) throw await fail(ip, 'WRONG_PIN', 'PIN이 올바르지 않습니다.', storeId);
      await upgradePlain(storeId, account, 'pin', pin);
      await resetLock(ip, storeId);
      await recordUsage(storeId, { logins: 1 });
      return { role: 'admin', store: storeId, storeName: account.name, room: 0,
        token: await createToken(`admin-pad.${storeId}`, { admin: true, store: storeId }) };
    }

    const count = await stores.getRoomCount(storeId);
    if (room > count) throw httpError(400, 'INVALID_ROOM', `이 매장의 방 번호는 1~${count}번이에요. (관리자는 0)`);
    await resetLock(ip, storeId);
    await recordUsage(storeId, { logins: 1 });
    return { role: 'pad', store: storeId, storeName: account.name, room,
      token: await createToken(`pad.${storeId}.${room}`, { pad: true, store: storeId, room }) };
  }

  // 관리자 웹 로그인: { storeId, password } — webPassword (없으면 PIN)
  async function webLogin(req) {
    const body = req.body || {};
    const storeId = cleanStoreId(body.storeId);
    const password = textField(body.password, '비밀번호');
    const ip = clientIp(req.headers);
    await checkLock(ip, storeId);
    const account = await checkStorePassword(ip, storeId, password, 'web');
    await resetLock(ip, storeId);
    await recordUsage(storeId, { logins: 1 });
    return { role: 'admin', store: storeId, storeName: account.name,
      token: await createToken(`admin-web.${storeId}`, { admin: true, store: storeId }) };
  }

  // ── 재고 앱 로그인 (148차) ── { storeId, password }
  //   패드 비밀번호 → 직원 토큰 { stock: true, store } — 재고 항목 읽기 + 재고 조사 숫자 쓰기만 (firestore.rules stock_*)
  //   관리자 웹 비밀번호(없으면 PIN) → 사장님 토큰 { admin: true, stock: true, store } — 앱에서 결과 확인·조사 지우기까지
  //   매장 기능 features.stock(운영자가 켬)이 꺼져 있으면 비밀번호가 맞아도 403 STOCK_OFF
  //   232차: 사장님이 매장 설정에서 재고관리 '사용'을 끄면(useStock false) 403 STOCK_UNUSED
  //   233차: 사장님은 주차 관리만 켠 매장도 들어올 수 있음(휴대폰 알림·주차 요청) — 직원은 재고관리가 켜져 있어야
  //   233차: { storeId, user: 'master'|'partner', password } — 아이디로 사장님(master)·직원(partner)을 나눔.
  //          비밀번호는 앱에서 바꾸기 전까지 master = 관리자 웹 비밀번호, partner = 패드 비밀번호 (stockPassword로 바꿈)
  //          user가 없으면(예전 앱) 예전처럼 비밀번호 종류로 나눔
  async function stockLogin(req) {
    const body = req.body || {};
    const storeId = cleanStoreId(body.storeId);
    const password = textField(body.password, '비밀번호');
    const user = typeof body.user === 'string' ? body.user.trim().toLowerCase() : '';
    // 247차: 직원 공용 아이디 partner는 없앰 — 직원마다 개인 아이디(사장님이 관리자 웹 직원 명단에서 만듦)
    if (user === 'partner') {
      throw httpError(400, 'PARTNER_GONE', '직원 공용 아이디(partner)는 없어졌어요. 사장님께 개인 아이디를 받아 주세요.');
    }
    if (user && user !== 'master' && !STAFF_ID_RE.test(user)) {
      throw httpError(400, 'BAD_USER', '아이디는 master(사장님) 또는 사장님이 만들어 준 개인 아이디예요.');
    }
    const ip = clientIp(req.headers);
    await checkLock(ip, storeId);
    const account = await stores.getAccount(storeId);
    let web = false;
    let staff = null; // 247차: { key, name, hash, active } — 맞은 직원 아이디
    if (account && user && user !== 'master') {
      const a = (account.staffAccounts || {})[user];
      if (a && typeof a.hash === 'string' && checkSecret(password, { hash: a.hash }) === true) staff = a;
    } else if (account) {
      // master, 또는 아이디 없이 보낸 예전 앱 = 사장님 비밀번호만 (예전의 '패드 비밀번호 = 직원'은 없앰)
      web = checkSecret(password, secretOf(account, user === 'master' ? 'master' : 'web')) === true;
    }
    if (!web && !staff) throw await fail(ip, 'WRONG_PASSWORD', '아이디 또는 비밀번호가 올바르지 않습니다.', storeId);
    // 앱 전용 비밀번호가 없어 관리자 웹 비밀번호로 맞았을 때만 그 칸을 해시로 (145차)
    if (web && (!user || typeof account.stockMasterHash !== 'string' || !account.stockMasterHash.startsWith('scrypt$'))) {
      await upgradePlain(storeId, account, 'web', password);
    }
    if (staff && staff.active === false) {
      throw httpError(403, 'STAFF_OFF', '사용이 멈춘 아이디예요. 사장님께 물어봐 주세요.');
    }
    const blocked = statusError(account.status);
    if (blocked) throw blocked;
    const ownerOk = web && featureOn(account.features, 'parking');
    if (!ownerOk && (!account.features || account.features.stock !== true)) {
      throw httpError(403, 'STOCK_OFF', '이 매장은 재고관리 기능을 아직 신청하지 않았어요. 고도리 운영자에게 신청해 주세요.');
    }
    if (!ownerOk && !featureOn(account.features, 'stock')) {
      throw httpError(403, 'STOCK_UNUSED', '재고관리가 꺼져 있어요. 관리자 웹 매장 설정에서 재고관리를 \'사용\'으로 바꿔 주세요.');
    }
    await resetLock(ip, storeId);
    await recordUsage(storeId, { logins: 1 });
    return web
      ? { role: 'owner', store: storeId, storeName: account.name,
          token: await createToken(`stock-owner.${storeId}`, { admin: true, stock: true, store: storeId }) }
      : { role: 'staff', store: storeId, storeName: account.name, user, name: staff.name,
          token: await createToken(`stock-staff.${storeId}.${user}`, { stock: true, store: storeId, staff: user }) };
  }

  // ── 233차: 재고 앱 비밀번호 바꾸기 { current, next } — 로그인한 사람의 아이디(master·partner) 비밀번호만 ──
  //   바꾸면 그 뒤로는 앱 전용 비밀번호(stockMasterHash·stockPartnerHash) — 관리자 웹·패드 비밀번호는 그대로
  //   잊어버리면 운영자가 Firestore stores/{매장}/private/account 의 stockMasterHash(또는 stockPartnerHash)를 지우면
  //   다시 관리자 웹(패드) 비밀번호로 들어올 수 있음
  async function stockPassword(req) {
    const decoded = await requireStoreUser(req);
    if (decoded.stock !== true) throw httpError(403, 'FORBIDDEN', '재고 앱에서만 바꿀 수 있어요.');
    const storeId = decoded.store;
    const master = decoded.admin === true && decoded.uid === `stock-owner.${storeId}`;
    const body = req.body || {};
    // 247차: 직원 개인 아이디는 자기 비밀번호만 (staffAccounts) — 예전 partner 로그인은 다시 로그인
    if (!master) return staffPassword(req, decoded, body);
    const current = textField(body.current, '지금 비밀번호');
    const next = String(body.next == null ? '' : body.next).trim();
    const [min, max] = master ? [6, 100] : [4, 50];
    if (next.length < min || next.length > max) {
      throw httpError(400, 'INVALID_PASSWORD', `새 비밀번호는 ${min}자 이상으로 정해 주세요.`);
    }
    const ip = clientIp(req.headers);
    await checkLock(ip, storeId);
    const account = await stores.getAccount(storeId);
    if (!account || checkSecret(current, secretOf(account, master ? 'master' : 'partner')) !== true) {
      throw await fail(ip, 'WRONG_PASSWORD', '지금 비밀번호가 맞지 않아요.', storeId);
    }
    await resetLock(ip, storeId);
    await stores.setSecrets(storeId, { [master ? 'stockMasterHash' : 'stockPartnerHash']: hashSecret(next) });
    console.log(`[재고 앱 비밀번호] ${storeId} ${master ? 'master' : 'partner'} 바꿈`);
    return { ok: true, user: master ? 'master' : 'partner' };
  }

  // 247차: 직원 개인 아이디 비밀번호 바꾸기 — 잊어버리면 사장님이 관리자 웹 직원 명단에서 초기화
  async function staffPassword(req, decoded, body) {
    const storeId = decoded.store;
    const id = typeof decoded.staff === 'string' ? decoded.staff : '';
    if (!id || decoded.uid !== `stock-staff.${storeId}.${id}`) {
      throw httpError(403, 'RELOGIN', '직원 아이디가 바뀌었어요. 사장님께 받은 개인 아이디로 다시 로그인해 주세요.');
    }
    const current = textField(body.current, '지금 비밀번호');
    const next = checkStaffPassword(body.next, httpError);
    const ip = clientIp(req.headers);
    await checkLock(ip, storeId);
    const account = await stores.getAccount(storeId);
    const accounts = { ...((account && account.staffAccounts) || {}) };
    const mine = accounts[id];
    if (!mine || mine.active === false) throw httpError(403, 'STAFF_OFF', '사용이 멈춘 아이디예요. 사장님께 물어봐 주세요.');
    if (checkSecret(current, { hash: mine.hash }) !== true) {
      throw await fail(ip, 'WRONG_PASSWORD', '지금 비밀번호가 맞지 않아요.', storeId);
    }
    await resetLock(ip, storeId);
    accounts[id] = { ...mine, hash: hashSecret(next) };
    await stores.saveStaff(storeId, await staffPublic(storeId), accounts);
    console.log(`[재고 앱 비밀번호] ${storeId} 직원 ${id} 바꿈`);
    return { ok: true, user: id };
  }
  // 공개 명단은 그대로 다시 씀 (비밀번호만 바꿀 때)
  async function staffPublic(storeId) {
    const d = (await stores.getStaffDoc(storeId)) || {};
    return { members: Array.isArray(d.members) ? d.members : [], names: Array.isArray(d.names) ? d.names : [] };
  }

  // ── 가입 (48차) ──
  // 같은 IP 1시간 3번, 전체 하루 30번까지 신청 (실패 기록 저장소를 횟수 세기에 같이 씀)
  const SIGNUP_LIMITS = [
    { key: (ip) => `signup:${ip}`, max: 3, windowMs: 60 * MIN },
    { key: () => 'signup:global', max: 30, windowMs: 24 * 60 * MIN },
  ];

  function checkNewId(raw) {
    const storeId = cleanStoreId(raw);
    if (RESERVED_IDS.includes(storeId)) throw httpError(400, 'RESERVED_ID', '이 아이디는 쓸 수 없어요. 다른 아이디를 골라 주세요.');
    return storeId;
  }

  async function checkId(req) {
    rate(`checkid:${clientIp(req.headers)}`, 30, MIN, '아이디 확인');
    const storeId = checkNewId((req.query || {}).id);
    return { id: storeId, available: !(await stores.exists(storeId)) };
  }

  // { storeId, storeName, ownerName, phone, webPassword, agree } → 승인 대기 매장
  async function signup(req) {
    const body = req.body || {};
    const storeId = checkNewId(body.storeId);
    const name = String(body.storeName || '').trim();
    const ownerName = String(body.ownerName || '').trim();
    const phone = String(body.phone || '').trim();
    const webPassword = String(body.webPassword || '').trim();
    if (!name || name.length > 40) throw httpError(400, 'INVALID_NAME', '매장 이름을 1~40자로 입력해 주세요.');
    if (!ownerName || ownerName.length > 30) throw httpError(400, 'INVALID_OWNER', '사장님 이름을 입력해 주세요.');
    if (!/^[0-9+\-\s()]{9,20}$/.test(phone)) throw httpError(400, 'INVALID_PHONE', '연락처를 확인해 주세요. (승인 연락용)');
    if (webPassword.length < 8 || webPassword.length > 100) throw httpError(400, 'INVALID_PASSWORD', '관리자 웹 비밀번호는 8자 이상으로 정해 주세요.');
    if (body.agree !== true) throw httpError(400, 'NO_AGREE', '가입 승인 연락을 위한 이름·연락처 저장에 동의해 주세요.');
    const ip = clientIp(req.headers);
    for (const l of SIGNUP_LIMITS) {
      if (await attempts.isLocked(l.key(ip), l.max, l.windowMs)) {
        throw httpError(429, 'TOO_MANY', '가입 신청이 너무 많아요. 잠시 뒤에 다시 시도해 주세요.');
      }
    }
    for (const l of SIGNUP_LIMITS) await attempts.recordFail(l.key(ip), l.windowMs);
    await stores.createSignup({
      storeId,
      name,
      profile: { ownerName, phone },
      account: { webPasswordHash: hashSecret(webPassword) },
    });
    return { ok: true, store: storeId, status: 'pending' };
  }

  // ── 패드 로그아웃 확인 (55차): 홈 왼쪽 위를 길게 누르면 묻는 비밀번호 — 패드 비밀번호 또는 관리자 PIN ──
  // 손님이 우연히 길게 눌러 로그아웃되지 않게. 틀리면 로그인과 같은 실패 횟수에 셈
  async function verifyExit(req) {
    const user = await requireStoreUser(req);
    const given = textField((req.body || {}).password, '비밀번호');
    const ip = clientIp(req.headers);
    await checkLock(ip);
    const account = (await stores.getAccount(user.store)) || {};
    const pad = checkSecret(given, secretOf(account, 'pad')) === true;
    const ok = pad || checkSecret(given, secretOf(account, 'pin')) === true;
    if (!ok) throw await fail(ip, 'WRONG_PASSWORD', '비밀번호가 올바르지 않습니다.');
    await upgradePlain(user.store, account, pad ? 'pad' : 'pin', given);
    await attempts.reset(LOGIN_LIMITS[0].key(ip));
    // 132차: kind — 패드 비밀번호였으면 앱이 인터넷 끊길 때 쓸 확인값(해시)을 패드에 저장
    return { ok: true, kind: pad ? 'pad' : 'pin' };
  }

  // ── 매장 기능 켜기·끄기 (59차) — 사장님은 adminDashboard·useTasks·useStock·useParking(232차)만, 나머지는 운영자 페이지에서 ──
  async function setStoreFeatures(req) {
    const user = await requireAdmin(req);
    rate(`features:${user.store}`, 20, MIN, '설정 변경');
    const fields = cleanFeatures(req.body, OWNER_FEATURES);
    return { ok: true, store: user.store, features: await stores.setFeatures(user.store, fields) };
  }

  // ── 앱이 센 Firestore 읽기 보고 (매장별 사용량 추정용) ──
  async function usageReport(req) {
    const user = await requireStoreUser(req);
    rate(`usage:${user.uid || 'unknown'}`, 20, 60 * MIN, '사용량 보고');
    const reads = Math.trunc(Number((req.body || {}).reads));
    if (!Number.isFinite(reads) || reads < 0 || reads > 50000) throw httpError(400, 'INVALID', '보고 값이 올바르지 않아요.');
    if (reads > 0) await recordUsage(user.store, { clientReads: reads });
    return { ok: true };
  }

  // ── 운영자 페이지 (48차) ──
  async function opsRoute(req, path) {
    const body = req.body && typeof req.body === 'object' ? req.body : {};
    if (!ops) throw httpError(503, 'NO_OPS', '운영자 기능이 연결되지 않았어요.');

    if (path === '/api/ops/login' && req.method === 'POST') {
      const given = textField(body.password, '비밀번호');
      const ip = clientIp(req.headers);
      await checkLock(ip);
      if (await attempts.isLocked(OPS_LIMIT.key, OPS_LIMIT.max, OPS_LIMIT.windowMs)) {
        throw httpError(429, 'TOO_MANY', '운영자 비밀번호를 너무 많이 틀렸어요. 1시간 뒤에 다시 시도해 주세요.');
      }
      const acc = (await ops.getAccount()) || {};
      const ok = checkSecret(given, { hash: acc.passwordHash, plain: acc.password });
      if (ok === null) throw httpError(503, 'NO_PASSWORD', '운영자 비밀번호가 없어요. Firebase 콘솔 → Firestore에 _ops/account 문서(password 필드)를 만들어 주세요.');
      if (!ok) {
        await attempts.recordFail(OPS_LIMIT.key, OPS_LIMIT.windowMs);
        throw await fail(ip, 'WRONG_PASSWORD', '비밀번호가 올바르지 않습니다.');
      }
      // 145차: 콘솔에서 글자로 넣은 운영자 비밀번호도 첫 로그인 때 해시로
      if (!(typeof acc.passwordHash === 'string' && acc.passwordHash.startsWith('scrypt$'))) {
        await Promise.resolve(ops.setPasswordHash(hashSecret(given))).catch((e) => console.warn('[운영자] 해시로 바꾸기 실패', e && e.message));
      }
      await attempts.reset(LOGIN_LIMITS[0].key(ip));
      await attempts.reset(OPS_LIMIT.key);
      return { token: await createToken('ops', { ops: true }) };
    }

    await requireOps(req);
    rate('ops', 120, MIN, '운영자 요청');

    if (path === '/api/ops/stores' && req.method === 'GET') {
      const list = await stores.listStores();
      const order = { pending: 0, active: 1, suspended: 2, rejected: 3 };
      list.sort((a, b) => (order[a.status] - order[b.status]) || String(a.id).localeCompare(String(b.id)));
      return { stores: list };
    }
    if (path === '/api/ops/store-status' && req.method === 'POST') {
      const storeId = cleanStoreId(body.storeId);
      const status = String(body.status || '');
      if (!STATUSES.includes(status) || status === 'pending') throw httpError(400, 'INVALID_STATUS', '상태는 active·suspended·rejected 중 하나예요.');
      await stores.setStatus(storeId, status);
      statusCache.delete(storeId);
      let seeded = [];
      if (status === 'active' && stores.seedDefaults) {
        // 132차: 처음 승인할 때 기본 데이터(장르·메뉴 카테고리·이용 안내 공지) 넣기 — 실패해도 승인은 그대로
        seeded = await Promise.resolve(stores.seedDefaults(storeId)).catch((e) => { console.warn('[운영] 기본 데이터 실패', storeId, e && e.message); return []; });
      }
      if (status !== 'active') {
        // 이미 로그인한 패드·관리자도 끊기 (토큰 갱신이 막혀 1시간 안에 로그아웃, 규칙은 바로 막음)
        await Promise.resolve(revokeStoreTokens(storeId)).catch((e) => console.warn('[운영] 로그인 끊기 실패', storeId, e && e.message));
      }
      return { ok: true, store: storeId, status, seeded };
    }
    // 132차: 매장 이름 바꾸기 — 운영자 페이지에서만 { storeId, name }
    if (path === '/api/ops/store-rename' && req.method === 'POST') {
      const storeId = cleanStoreId(body.storeId);
      const name = String(body.name || '').trim();
      if (!name || name.length > 40) throw httpError(400, 'INVALID_NAME', '매장 이름은 1~40자로 써 주세요.');
      await stores.rename(storeId, name);
      statusCache.delete(storeId);
      return { ok: true, store: storeId, name };
    }
    // 216차: 매장 비밀번호 초기화(사장님이 잊었을 때) { storeId, padPassword?, pin?, webPassword? } — 관리자 웹과 같은 규칙·같은 패드 로그아웃
    //   패드 비밀번호를 바꾸면 그 매장 손님·관리자 패드가 모두 로그아웃(120차) — 운영자 페이지 확인 창에서 알림
    if (path === '/api/ops/store-passwords' && req.method === 'POST') {
      const storeId = cleanStoreId(body.storeId);
      const status = await stores.getStatus(storeId);
      if (status == null) throw httpError(404, 'NO_STORE', '없는 매장이에요.');
      rate(`ops-pw:${storeId}`, 10, MIN, '비밀번호 변경');
      const r = await applyPasswords(storeId, body);
      console.log(`[운영] ${storeId} 비밀번호 초기화: ${r.changed.join(', ')}`);
      return { ...r, store: storeId };
    }
    // 59차: 매장 기능 켜기·끄기 { storeId, adminDashboard?, tossPos? }
    if (path === '/api/ops/store-features' && req.method === 'POST') {
      const storeId = cleanStoreId(body.storeId);
      let fields = cleanFeatures(body);
      if (pcpos && pcpos.beforeFeatureChange) fields = await pcpos.beforeFeatureChange(storeId, fields); // 392차: pcPos 켜면 토스 연결 확인 + 앱 표시용 tossPos 같이
      const prevToss = Object.prototype.hasOwnProperty.call(fields, 'tossPos') && toss && toss.onTossOff ? ((await stores.getAccount(storeId)) || {}).features : null;
      const features = await stores.setFeatures(storeId, fields);
      // 358차: 토스 연동을 켜져 있다가 끄면 포스에서 따라온 품절 표시·방 포스 흔적을 지움 (처음부터 꺼져 있던 매장은 아무것도 안 읽음)
      let tossCleanup;
      if (prevToss && prevToss.tossPos === true && fields.tossPos === false) tossCleanup = await toss.onTossOff(storeId).catch((e) => ({ errors: [String(e && e.message)] }));
      if (credits) credits.invalidate(storeId); // 338차: AI 스위치(aiGameInfo·aiTranslate·googleTranslate)를 이 인스턴스가 바로 알게
      // 329차: 손님 폰(QR) 목록 스위치는 운영자만 — 설정 문서(listEnabled)에도 같이 적어 meta·catalog가 읽게 함
      if (Object.prototype.hasOwnProperty.call(fields, 'guestWeb') && guest && guest.setListEnabled) {
        await guest.setListEnabled(storeId, fields.guestWeb);
      }
      if (Object.prototype.hasOwnProperty.call(fields, 'guestOrder') && guestOrder && guestOrder.setOrderEnabled) {
        await guestOrder.setOrderEnabled(storeId, fields.guestOrder);
      }
      return { ok: true, store: storeId, features, ...(tossCleanup ? { tossCleanup } : {}) };
    }
    if (path === '/api/ops/store-delete' && req.method === 'POST') {
      const storeId = cleanStoreId(body.storeId);
      const status = await stores.getStatus(storeId);
      if (status == null) throw httpError(404, 'NO_STORE', '없는 매장이에요.');
      if (status === 'pending' || status === 'rejected') {
        await stores.deleteSignup(storeId);
        statusCache.delete(storeId);
        return { ok: true };
      }
      // 132차: 운영하던 매장 탈퇴 — 정지한 매장만, 매장 아이디를 한 번 더 써야 지움 (게임·메뉴·주문·사진·영상 전부)
      if (status !== 'suspended') throw httpError(409, 'NOT_DELETABLE', '운영 중인 매장은 먼저 정지하세요.');
      if (String(body.confirm || '') !== storeId) throw httpError(400, 'CONFIRM', '지우려면 매장 아이디를 정확히 써 주세요.');
      await Promise.resolve(revokeStoreTokens(storeId)).catch((e) => console.warn('[운영] 로그인 끊기 실패', storeId, e && e.message));
      const { r2Keys = [], games = 0 } = (await stores.deleteStoreAll(storeId)) || {};
      // 146차: 매장 인트로 영상도 (기록 + R2 파일)
      if (video && video.introRemove) {
        await Promise.resolve(video.introRemove({ storeId })).catch((e) => console.warn('[운영] 인트로 지우기 실패', storeId, e && e.message));
      }
      statusCache.delete(storeId);
      let files = {};
      try {
        files = (await deleteStoreFiles(storeId, r2Keys)) || {};
      } catch (e) {
        console.warn('[운영] 파일 지우기 실패', storeId, e && e.message);
        files = { error: String((e && e.message) || e) };
      }
      return { ok: true, store: storeId, games, files };
    }
    if (path === '/api/ops/usage' && req.method === 'GET') {
      const days = Math.min(90, Math.max(1, Math.trunc(Number((req.query || {}).days)) || 30));
      const from = seoulDateKey(new Date(now() - (days - 1) * 86400 * 1000));
      const list = await stores.listStores();
      const out = [];
      for (const s of list) {
        const rows = await stores.usageSince(s.id, from);
        const totals = {};
        for (const r of rows) for (const [k, v] of Object.entries(r)) if (k !== 'date' && typeof v === 'number') totals[k] = (totals[k] || 0) + v;
        out.push({ id: s.id, name: s.name, status: s.status, r2Bytes: s.r2Bytes, r2Files: s.r2Files, totals, days: rows.sort((a, b) => String(a.date).localeCompare(String(b.date))) });
      }
      return { from, days, stores: out };
    }
    // 338차: AI 크레딧 — 이번 달 사용량·월 한도·기능 스위치. ?storeId=가 있으면 그 매장만, 없으면 전체(매장마다 문서 2개 읽음)
    if (path === '/api/ops/credits' && req.method === 'GET') {
      if (!credits) return { month: null, stores: [] };
      const onlyRaw = String((req.query || {}).storeId || '').trim();
      const only = onlyRaw ? cleanStoreId(onlyRaw) : '';
      // 한 매장만 볼 땐 매장 목록을 통째로 읽지 않음(문서 2개)
      const one = only ? await stores.getAccount(only) : null;
      const list = only ? (one ? [{ id: only, name: one.name, status: one.status, features: one.features }] : []) : await stores.listStores();
      const rows = [];
      for (const s of list) rows.push({ id: s.id, name: s.name, status: s.status, ...(await credits.summary(s.id, s.features)) });
      return { month: rows.length ? rows[0].month : null, stores: rows };
    }
    // 338차: 매장별 월 한도 { storeId, monthlyLimit: 숫자(크레딧) | null(무제한) } — 0이면 이 매장은 AI를 못 씀
    if (path === '/api/ops/store-credits' && req.method === 'POST') {
      if (!credits) throw httpError(503, 'NO_CREDITS', '크레딧 기능이 연결되지 않았어요.');
      const storeId = cleanStoreId(body.storeId);
      if (!(await stores.exists(storeId))) throw httpError(404, 'NO_STORE', '없는 매장이에요.');
      // 340차: 전체 한도(monthlyLimit)와 기능별 한도(featureLimits: { aiGameInfo·aiTranslate·googleTranslate: 숫자|null })를 같이 또는 따로 — 안 보낸 쪽은 그대로
      const hasMonthly = Object.prototype.hasOwnProperty.call(body, 'monthlyLimit');
      const hasFeature = body.featureLimits !== undefined;
      if (!hasMonthly && !hasFeature) throw httpError(400, 'NOTHING', '월 한도를 보내 주세요(무제한이면 null).');
      const now = await credits.setLimits(storeId, {
        ...(hasMonthly ? { monthlyLimit: body.monthlyLimit } : {}),
        ...(hasFeature ? { featureLimits: body.featureLimits } : {}),
      });
      console.log(`[운영] ${storeId} AI 월 한도: ${now.monthlyLimit == null ? '무제한' : now.monthlyLimit} · 기능별 ${JSON.stringify(now.featureLimits)}`);
      return { ok: true, store: storeId, monthlyLimit: now.monthlyLimit, featureLimits: now.featureLimits };
    }
    // 349차: 운영자 페이지 BGG 이름 검색 (공용 영상 'BGG 연결' 창 — 관리자 웹 게임 추가의 /api/bgg/search와 같은 검색, 매장 사용량엔 안 셈)
    if (path === '/api/ops/bgg/search' && req.method === 'GET') {
      const q = String((req.query || {}).q || '').trim().slice(0, 60);
      if (!q) throw httpError(400, 'EMPTY_QUERY', '검색어를 입력해 주세요.');
      rate('ops-search', 20, MIN);
      try {
        return { results: await bgg.search(q) };
      } catch (e) {
        throw bggFail(e);
      }
    }
    if (path === '/api/ops/project-usage' && req.method === 'GET') {
      const days = Math.min(90, Math.max(1, Math.trunc(Number((req.query || {}).days)) || 30));
      if (!monitoring) return { days: [], totals: {}, errors: { all: '프로젝트 사용량 연결이 없어요.' } };
      try {
        return await monitoring.summary(days);
      } catch (e) {
        return { days: [], totals: {}, errors: { all: String((e && e.message) || e).slice(0, 200) } };
      }
    }
    if (path === '/api/ops/project-usage/hourly' && req.method === 'GET') { // 324차: 시간대별 Firestore 읽기
      const hours = Math.min(168, Math.max(1, Math.trunc(Number((req.query || {}).hours)) || 72));
      if (!monitoring || !monitoring.hourlyReads) return { hours: [], error: '프로젝트 사용량 연결이 없어요.' };
      try {
        return await monitoring.hourlyReads(hours);
      } catch (e) {
        return { hours: [], error: String((e && e.message) || e).slice(0, 200) };
      }
    }
    if (path === '/api/ops/recount-r2' && req.method === 'POST') {
      return stores.recountR2(cleanStoreId(body.storeId));
    }
    if (path === '/api/ops/password' && req.method === 'POST') {
      const v = String(body.password || '').trim();
      if (v.length < 10 || v.length > 100) throw httpError(400, 'INVALID_PASSWORD', '운영자 비밀번호는 10자 이상으로 정해 주세요.');
      await ops.setPasswordHash(hashSecret(v));
      return { ok: true };
    }
    // 92차: 공용 룰 영상 보관함 (BGG 번호 기준, 모든 매장이 같이 씀 — src/video.js)
    const sharedRoutes = {
      'GET /api/ops/shared-video/list': 'sharedList',
      'POST /api/ops/shared-video/upload-url': 'sharedUploadUrl',
      'POST /api/ops/shared-video/confirm': 'sharedConfirm',
      'POST /api/ops/shared-video/delete': 'sharedRemove',
      'POST /api/ops/shared-video/move-store': 'moveStoreToShared', // 93차: 매장 영상 → 공용 { storeId, dryRun }
      'POST /api/ops/shared-video/chapters': 'sharedChapters', // 157차: 목차 { bggId, chapters }
      'POST /api/ops/shared-video/subtitles': 'sharedSubtitles', // 186차: 외국어 자막 { bggId, subs: { en, zh, ja } }
      'POST /api/ops/shared-video/alias': 'sharedAlias', // 348차: BGG 연결 { bggId: 원래 번호, aliasId }
      'POST /api/ops/shared-video/alias-remove': 'sharedAliasRemove', // 348차: 연결 풀기 { aliasId }
      'POST /api/ops/shared-video/store-status': 'sharedStoreStatus', // 349차: 매장별 영상 현황 { storeId }
    };
    const sharedFn = sharedRoutes[`${req.method} ${path}`];
    if (sharedFn) {
      if (!video) throw httpError(503, 'R2_NOT_CONNECTED', '영상 저장소가 아직 연결되지 않았어요.');
      return video[sharedFn](body);
    }
    // 146차: 매장 인트로 영상 (매장마다 3~10초, 룰 영상 앞에 나옴 — src/video.js intro*)
    const introRoutes = {
      'GET /api/ops/intro-video/list': 'introList',
      'POST /api/ops/intro-video/upload-url': 'introUploadUrl',
      'POST /api/ops/intro-video/confirm': 'introConfirm',
      'POST /api/ops/intro-video/delete': 'introRemove',
    };
    const introFn = introRoutes[`${req.method} ${path}`];
    if (introFn) {
      if (!video || !video.introList) throw httpError(503, 'R2_NOT_CONNECTED', '영상 저장소가 아직 연결되지 않았어요.');
      if (introFn !== 'introList') {
        const storeId = cleanStoreId(body.storeId);
        if ((await stores.getStatus(storeId)) == null) throw httpError(404, 'NO_STORE', '없는 매장이에요.');
        return video[introFn]({ ...body, storeId });
      }
      return video[introFn](body);
    }
    throw httpError(404, 'NOT_FOUND', '없는 주소예요.');
  }

  // 관리자 웹 '매장 설정': 비밀번호 바꾸기 { padPassword?, pin?, webPassword? }
  async function setPasswords(req) {
    const user = await requireAdmin(req);
    rate(`pw:${user.store}`, 10, MIN, '비밀번호 변경');
    return applyPasswords(user.store, req.body || {});
  }

  // 216차: 매장 비밀번호 바꾸기 본체 — 관리자 웹(setPasswords)과 운영자 페이지 '비밀번호 초기화'(/api/ops/store-passwords)가 같이 씀
  async function applyPasswords(storeId, body) {
    const fields = {};
    if (body.padPassword != null) {
      const v = String(body.padPassword).trim();
      if (v.length < 4 || v.length > 50) throw httpError(400, 'INVALID_PASSWORD', '패드 비밀번호는 4~50자로 정해 주세요.');
      fields.padPasswordHash = hashSecret(v);
    }
    if (body.pin != null) {
      const v = String(body.pin).trim();
      if (!/^\d{4,10}$/.test(v)) throw httpError(400, 'INVALID_PIN', '관리자 PIN은 숫자 4~10자리로 정해 주세요.');
      fields.pinHash = hashSecret(v);
    }
    if (body.webPassword != null) {
      const v = String(body.webPassword).trim();
      if (v.length < 6 || v.length > 100) throw httpError(400, 'INVALID_PASSWORD', '관리자 웹 비밀번호는 6자 이상으로 정해 주세요.');
      fields.webPasswordHash = hashSecret(v);
    }
    if (!Object.keys(fields).length) throw httpError(400, 'NOTHING', '바꿀 비밀번호를 입력해 주세요.');
    await stores.setSecrets(storeId, fields);
    // 120차: 패드 강제 로그아웃 — stores/{매장}.authEpoch {pad, admin} = 지금. 패드가 이 값을 보고 로그인 시각이 앞이면 로그아웃(pad_session_guard.dart)
    //   패드 비밀번호 → 손님 패드 + 관리자 패드(방 0도 패드 비밀번호로 들어옴) / PIN → 관리자 패드만 / 관리자 웹 비밀번호 → 패드는 그대로
    const kick = {};
    const t = now();
    if (fields.padPasswordHash) {
      kick.pad = t;
      kick.admin = t;
    }
    if (fields.pinHash) kick.admin = t;
    if (Object.keys(kick).length) {
      await stores.setAuthEpoch(storeId, kick);
      // 앱이 꺼져 있던 패드도 다음에 켤 때·1시간 안에 풀리게 갱신 토큰 취소 (관리자 웹은 그대로)
      await Promise.resolve(revokeStoreTokens(storeId, { pads: kick.pad != null, adminPad: kick.admin != null, adminWeb: false }))
        .catch((e) => console.warn('[비밀번호] 패드 로그인 끊기 실패', storeId, e && e.message));
    }
    return {
      ok: true,
      changed: Object.keys(fields).map((k) => k.replace(/Hash$/, '')),
      loggedOut: { pads: kick.pad != null, adminPad: kick.admin != null },
    };
  }

  // 예전(매장 1곳) 데이터를 새 매장으로 복사: { legacyPassword, storeId, storeName, padPassword }
  // legacyPassword = 예전 관리자 웹 비밀번호(없으면 예전 PIN). 딱 한 번만 됨 ("매장 데이터 옮기기.ps1")
  async function migrateLegacy(req) {
    const body = req.body || {};
    const storeId = cleanStoreId(body.storeId);
    const given = textField(body.legacyPassword, '예전 관리자 비밀번호');
    const name = String(body.storeName || '').trim().slice(0, 40);
    const padPassword = String(body.padPassword || '').trim();
    if (padPassword.length < 4 || padPassword.length > 50) throw httpError(400, 'INVALID_PASSWORD', '패드 비밀번호는 4~50자로 정해 주세요.');
    const ip = clientIp(req.headers);
    await checkLock(ip);
    const legacy = (await getLegacySecrets()) || {};
    const pin = String(legacy.pin || '');
    const expected = String(legacy.webPassword || '') || pin;
    if (!expected) throw httpError(503, 'NO_PASSWORD', '예전 관리자 비밀번호(settings/adminPin)가 없어요.');
    if (!safeEqual(given, expected)) throw await fail(ip, 'WRONG_PASSWORD', '예전 관리자 비밀번호가 올바르지 않습니다.');
    const account = { padPasswordHash: hashSecret(padPassword) };
    // 145차: 예전 PIN·웹 비밀번호도 글자 대신 해시로 옮김
    if (pin) account.pinHash = hashSecret(pin);
    if (legacy.webPassword) account.webPasswordHash = hashSecret(String(legacy.webPassword));
    const copied = await stores.migrateLegacy({ storeId, name, account });
    return { ok: true, store: storeId, copied };
  }

  function rate(key, max, windowMs, what = 'BGG 요청') {
    if (!limit(key, max, windowMs)) throw httpError(429, 'TOO_MANY', `${what}이 너무 잦아요. 잠시 후 다시 시도해 주세요.`);
  }

  async function videoRoute(req, path) {
    const body = req.body && typeof req.body === 'object' ? req.body : {};
    if (path === '/api/video/play-url' && req.method === 'GET') {
      const user = await requireStoreUser(req);
      rate(`play:${user.uid || 'unknown'}`, 30, MIN, '영상 요청');
      rate('play', 600, MIN, '영상 요청');
      if (!video) throw httpError(503, 'R2_NOT_CONNECTED', '영상 저장소가 아직 연결되지 않았어요.');
      return video.playUrl(req.query || {}, user.store);
    }
    const routes = {
      '/api/video/upload-url': 'uploadUrl',
      '/api/video/confirm': 'confirm',
      '/api/video/delete': 'remove',
      '/api/video/chapters': 'setChapters', // 157차: 매장 영상 목차 { gameId, chapters }
      '/api/video/subtitles': 'setSubtitles', // 186차: 매장 영상 외국어 자막 { gameId, subs }
    };
    if (routes[path] && req.method === 'POST') {
      const user = await requireAdmin(req);
      rate(`video-admin:${user.store}`, 120, MIN, '영상 요청');
      if (!video) throw httpError(503, 'R2_NOT_CONNECTED', '영상 저장소가 아직 연결되지 않았어요.');
      return video[routes[path]](body, user.store);
    }
    throw httpError(404, 'NOT_FOUND', '없는 주소예요.');
  }

  // req: { method, path, query: {k:v}, headers: {소문자 키}, body }
  // 반환: { status, headers, body }
  async function handle(req) {
    const origin = req.headers.origin || '';
    const cors = {};
    if (origin && ALLOWED_ORIGIN_RE.test(origin)) {
      cors['Access-Control-Allow-Origin'] = origin;
      cors['Vary'] = 'Origin';
      cors['Access-Control-Allow-Headers'] = 'content-type, authorization';
      cors['Access-Control-Allow-Methods'] = 'GET, POST, OPTIONS';
      cors['Access-Control-Max-Age'] = '3600';
    }
    const reply = (status, body) => ({ status, headers: { ...cors, 'Cache-Control': 'no-store' }, body });

    if (req.method === 'OPTIONS') return reply(204, null);
    const path = String(req.path || '').replace(/\/+$/, '');

    try {
      if (path === '/api/health' && req.method === 'GET') return reply(200, { ok: true });
      if (path === '/api/auth/store-login' && req.method === 'POST') return reply(200, await storeLogin(req));
      if (path === '/api/auth/login' && req.method === 'POST') return reply(200, await webLogin(req));
      if (path === '/api/auth/stock-login' && req.method === 'POST') return reply(200, await stockLogin(req)); // 148차
      if (path === '/api/auth/stock-password' && req.method === 'POST') return reply(200, await stockPassword(req)); // 233차
      if (path === '/api/staff/save' && req.method === 'POST') { // 247차: 직원 명단·개인 아이디
        const user = await requireAdmin(req);
        rate(`staff:${user.store}`, 30, MIN, '직원 명단');
        return reply(200, await saveStaff({
          stores, user, body: req.body || {}, httpError, hashSecret,
          revokeStaff: (s, ids) => revokeStoreTokens(s, { pads: false, adminPad: false, adminWeb: false, staffIds: ids }),
        }));
      }
      if (path === '/api/store/passwords' && req.method === 'POST') return reply(200, await setPasswords(req));
      if (path === '/api/admin/migrate-legacy' && req.method === 'POST') return reply(200, await migrateLegacy(req));
      if (path === '/api/stores/check-id' && req.method === 'GET') return reply(200, await checkId(req));
      if (path === '/api/stores/signup' && req.method === 'POST') return reply(200, await signup(req));
      if (path === '/api/usage/report' && req.method === 'POST') return reply(200, await usageReport(req));
      if (path === '/api/auth/verify-exit' && req.method === 'POST') return reply(200, await verifyExit(req));
      if (path === '/api/store/features' && req.method === 'POST') return reply(200, await setStoreFeatures(req));
      // 65차: 매장 통계 — 패드가 주문·게임 조회를 보고, 운영자가 매장별 인기 메뉴·게임을 봄
      if (path.startsWith('/api/stats/')) {
        if (!insights) throw httpError(503, 'NO_INSIGHTS', '매장 통계가 서버에 연결되지 않았어요.');
        return reply(200, await insights.route(req, path, { requireStoreUser, rate }));
      }
      // 221차: 건의함 — 관리자 웹이 운영자에게 건의 (src/suggestions.js)
      if (path.startsWith('/api/suggest/')) {
        if (!suggestions) throw httpError(503, 'NO_SUGGEST', '건의함이 서버에 연결되지 않았어요.');
        return reply(200, await suggestions.route(req, path, { requireAdmin, rate }));
      }
      // 239차: 재고 지금 수량 바꾸기·재고 부족 신고 (src/stock-live.js)
      if (path === '/api/stock/qty' || path === '/api/stock/report' || path === '/api/stock/task-notify' || path === '/api/stock/undo-order' || path === '/api/stock/lot'
        || path === '/api/stock/portion' || path === '/api/stock/undo' || path === '/api/stock/split') { // 292차 undo-order · 442차 lot · 445차 소분·되돌리기
        if (!stockLive) throw httpError(503, 'NO_STOCK_LIVE', '재고 수량 기능이 서버에 연결되지 않았어요.');
        const features = async (s) => ((await stores.getAccount(s)) || {}).features || null;
        const account = async (s) => stores.getAccount(s); // 247차: 직원 아이디가 아직 쓰는 중인지·이름 (같은 문서 한 번만 읽음)
        return reply(200, await stockLive.route(req, path, { requireStoreUser, rate, features, account }));
      }
      // 233차: 사장님 휴대폰 알림 등록 + 주차 답하기 (src/owner-push.js)
      if (path.startsWith('/api/owner/') || path.startsWith('/api/parking/')) {
        if (!ownerPush) throw httpError(503, 'NO_OWNER_PUSH', '사장님 알림이 서버에 연결되지 않았어요.');
        const features = async (s) => ((await stores.getAccount(s)) || {}).features || null;
        return reply(200, await ownerPush.route(req, path, { requireAdmin, rate, features }));
      }
      if (path === '/api/ops/suggestions' || path === '/api/ops/suggestions/reply') {
        await requireOps(req);
        rate('ops', 120, MIN, '운영자 요청');
        if (!suggestions) throw httpError(503, 'NO_SUGGEST', '건의함이 서버에 연결되지 않았어요.');
        return reply(200, await suggestions.opsRoute(req, path));
      }
      // 197차: 인기 보드게임 순위 — 관리자 웹 [지금 다시 계산]
      if (path.startsWith('/api/popular/')) {
        if (!popular) throw httpError(503, 'NO_POPULAR', '인기 순위 계산이 서버에 연결되지 않았어요.');
        return reply(200, await popular.route(req, path, { requireAdmin, rate }));
      }
      // 329차: 손님 폰 주문 — 입장(로그인 없음)·주문(손님 토큰)·수락 /api/order/respond(관리자)·QR 키(관리자). 목록(meta·catalog)보다 먼저 봄
      if (guestOrder && guestOrder.owns(path)) {
        const out = await guestOrder.route(req, path, { requireAdmin, requireGuest, rate, ip: clientIp(req.headers), storeStatus });
        return { status: out.status || 200, headers: { ...cors, 'Cache-Control': out.cache || 'no-store' }, body: out.body };
      }
      // 327차: 손님 폰 게임 목록 — 로그인 없이 읽는 주소(meta·catalog)는 CDN이 캐시할 수 있게 Cache-Control을 route가 정함
      if (path.startsWith('/api/guest/')) {
        if (!guest) throw httpError(503, 'NO_GUEST', '손님 폰 기능이 서버에 연결되지 않았어요.');
        const out = await guest.route(req, path, { requireAdmin, rate, ip: clientIp(req.headers), storeStatus });
        return { status: out.status || 200, headers: { ...cors, 'Cache-Control': out.cache || 'no-store' }, body: out.body };
      }
      // 377차: 방 입실·퇴실 + 시간 요금 (관리자 패드·관리자 웹)
      if (path.startsWith('/api/stay/')) {
        if (!stay) throw httpError(503, 'NO_STAY', '입실·퇴실 기능이 서버에 연결되지 않았어요. (배포 4번)');
        return reply(200, await stay.route(req, path, { requireAdmin, rate }));
      }
      if (path.startsWith('/api/order/')) {
        if (!orders) throw httpError(503, 'NO_ORDERS', '주문 서버가 연결되지 않았어요.');
        return reply(200, await orders.route(req, path, { requireStoreUser, rate }));
      }
      // 149차: 월 정액권 앱 게임 맞추기 — 관리자 웹 버튼(/api/p6/sync) + 정액권 앱 서버 신호(/api/p6/hook, 서명)
      if (path.startsWith('/api/p6/')) {
        if (!p6sync) throw httpError(503, 'NO_P6_SYNC', '월 정액권 앱 연동이 서버에 연결되지 않았어요.');
        return reply(200, await p6sync.route(req, path, { requireAdmin, rate }));
      }
      // 159차: 게임 영어 이름 + 자세한 설명(AI 요약) + 설명 번역
      if (path.startsWith('/api/games/')) {
        if (!gameInfo) throw httpError(503, 'NO_GAME_INFO', '게임 정보 채우기가 서버에 연결되지 않았어요.');
        try {
          return reply(200, await gameInfo.route(req, path, { requireAdmin, rate, recordUsage }));
        } catch (e) {
          if (e && e.status) throw e;
          if (e && /^BGG_/.test(String(e.code || ''))) throw bggFail(e);
          throw e;
        }
      }
      // 83차: 자동 번역 — 관리자 웹이 메뉴·공지·이벤트를 저장한 뒤 부름
      if (path.startsWith('/api/translate/')) {
        if (!translate) throw httpError(503, 'NO_TRANSLATE', '자동 번역이 서버에 연결되지 않았어요.');
        return reply(200, await translate.route(req, path, { requireAdmin, rate }));
      }
      if (path === '/api/ops/insights' || path === '/api/ops/insights/adjust' || path === '/api/ops/video-stats') { // video-stats = 룰 영상 통계(112차) · adjust = 통계 수량 조절(307차)
        await requireOps(req);
        rate('ops', 120, MIN, '운영자 요청');
        if (!insights) throw httpError(503, 'NO_INSIGHTS', '매장 통계가 서버에 연결되지 않았어요.');
        return reply(200, await insights.opsRoute(req, path));
      }
      if (path.startsWith('/api/ops/pcpos/')) { // 392차
        await requireOps(req);
        rate('ops', 120, MIN, '운영자 요청');
        if (!pcpos) throw httpError(503, 'NO_PCPOS', 'PC 포스 연동이 서버에 연결되지 않았어요.');
        return reply(200, await pcpos.opsRoute(req, path));
      }
      if (path.startsWith('/api/pcpos/')) { // 392차: 로그인 없음 — 포스 기기 열쇠(deviceId·token)로 확인
        if (!pcpos) throw httpError(503, 'NO_PCPOS', 'PC 포스 연동이 서버에 연결되지 않았어요.');
        return reply(200, await pcpos.route(req, path, { rate, ip: clientIp(req.headers) }));
      }
      if (path.startsWith('/api/ops/toss/')) {
        await requireOps(req);
        rate('ops', 120, MIN, '운영자 요청');
        if (!toss) throw httpError(503, 'NO_TOSS', '토스 POS 연동이 서버에 연결되지 않았어요.');
        return reply(200, await toss.opsRoute(req, path));
      }
      if (path.startsWith('/api/ops/')) return reply(200, await opsRoute(req, path));
      if (path.startsWith('/api/toss/')) {
        if (!toss) throw httpError(503, 'NO_TOSS', '토스 POS 연동이 서버에 연결되지 않았어요.');
        return reply(200, await toss.route(req, path, { requireStoreUser, requireAdmin, rate }));
      }

      if (path.startsWith('/api/video/')) return reply(200, await videoRoute(req, path));

      if (path.startsWith('/api/bgg/')) {
        const user = await requireAdmin(req);
        await recordUsage(user.store, { bggCalls: 1 });
      }

      if (path === '/api/bgg/search' && req.method === 'GET') {
        const q = String(req.query.q || '').trim().slice(0, 60);
        if (!q) throw httpError(400, 'EMPTY_QUERY', '검색어를 입력해 주세요.');
        rate('search', 20, MIN);
        try {
          return reply(200, { results: await bgg.search(q) });
        } catch (e) {
          throw bggFail(e);
        }
      }

      if (path === '/api/bgg/lookup' && req.method === 'GET') {
        const id = String(req.query.id || '').trim();
        if (!/^\d+$/.test(id)) throw httpError(400, 'INVALID_BGG_ID', 'BGG geek ID는 숫자로 입력해 주세요.');
        rate('lookup', 30, MIN);
        let d;
        try {
          d = await bgg.fetchDetails(id);
        } catch (e) {
          throw bggFail(e);
        }
        if (!d.name || !Number.isFinite(d.minPlayers) || !Number.isFinite(d.maxPlayers)) {
          throw httpError(422, 'BGG_INCOMPLETE', '이 게임은 BGG에 인원 정보가 없어요. 직접 입력해 주세요.');
        }
        return reply(200, detailView(d));
      }

      if (path === '/api/bgg/image' && req.method === 'GET') {
        const id = String(req.query.id || '').trim();
        if (!/^\d+$/.test(id)) throw httpError(400, 'INVALID_BGG_ID', 'BGG geek ID를 확인해 주세요.');
        rate('image', 60, MIN);
        let img;
        try {
          img = await bgg.fetchImage(id, { maxBytes: IMAGE_MAX_BYTES });
        } catch (e) {
          throw bggFail(e);
        }
        return reply(200, {
          contentType: img.contentType,
          dataUrl: `data:${img.contentType};base64,${Buffer.from(img.buffer).toString('base64')}`,
        });
      }

      if (path === '/api/bgg/details' && req.method === 'POST') {
        const raw = Array.isArray(req.body && req.body.ids) ? req.body.ids : [];
        const ids = Array.from(new Set(raw.map((x) => String(x || '').trim()).filter((x) => /^\d+$/.test(x))));
        if (!ids.length) throw httpError(400, 'INVALID_BGG_ID', 'geek ID가 없어요.');
        if (ids.length > DETAILS_MAX_IDS) throw httpError(400, 'TOO_MANY_IDS', `한 번에 ${DETAILS_MAX_IDS}개까지만 조회할 수 있어요.`);
        rate('details', 15, MIN);
        let map;
        try {
          map = await bgg.fetchDetailsBatch(ids);
        } catch (e) {
          throw bggFail(e);
        }
        const games = [];
        const missing = [];
        for (const id of ids) {
          const d = map.get(id);
          if (!d || !d.name || !Number.isFinite(d.minPlayers) || !Number.isFinite(d.maxPlayers)) missing.push(id);
          else games.push(detailView(d));
        }
        return reply(200, { games, missing });
      }

      throw httpError(404, 'NOT_FOUND', '없는 주소예요.');
    } catch (e) {
      const status = e.status || 500;
      if (status === 500) console.error('[API 오류]', e);
      return reply(status, { error: e.code || 'INTERNAL', message: status === 500 ? '서버 오류가 났어요.' : e.message });
    }
  }

  return handle;
}

module.exports = { createHandler, difficultyFromWeight };

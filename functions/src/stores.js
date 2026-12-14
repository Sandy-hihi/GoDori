'use strict';
// 매장 계정 (47차) — 여러 매장이 각자 데이터·설정을 갖는 구조
//
// Firestore
//   stores/{storeId}                    { name, status, createdAt, features, authEpoch }    매장 기본 정보 (누구나 읽기, 쓰기는 서버만)
//        authEpoch: { pad, admin }  120차 — 비밀번호를 바꾼 시각(ms). 그보다 먼저 로그인한 패드는 스스로 로그아웃
//        status: 'pending'(가입 승인 대기) | 'active'(운영 중, 없으면 이걸로 봄) | 'suspended'(정지) | 'rejected'(거절)
//        features: { adminDashboard, tossPos }  매장별 기능 켜기·끄기 (59차, 아래 FEATURE_DEFAULTS)
//   stores/{storeId}/private/account    { padPassword(Hash), pin(Hash), webPassword(Hash) }  서버만 읽음
//   stores/{storeId}/private/profile    { ownerName, phone, signedUpAt, approvedAt, ... }    가입 정보 (서버만)
//   stores/{storeId}/private/usage      { r2Bytes, r2Files }   룰 영상 저장 용량 (서버만)
//   stores/{storeId}/usageDaily/{날짜}   { date, logins, videoPlays, videoBytesEst, videoUploads, videoUploadBytes,
//                                         bggCalls, aiCalls, clientReads }   하루 이용량 (서버만, 운영자 페이지가 봄)
//   stores/{storeId}/games, menus, orders, staff_calls, settings, videoStats, videoStatsDaily
//
// 매장 아이디 = 로그인 아이디. 영어 소문자·숫자·'-' 3~30자 (예: platform6)
// 비밀번호 3가지
//   padPassword  손님 패드 로그인 (아이디 + 비밀번호 + 방 번호)
//   pin          방 번호 0으로 로그인할 때 한 번 더 묻는 관리자 PIN (숫자)
//   webPassword  관리자 웹 (없으면 pin)
// 콘솔에서 새 매장을 만들 땐 그냥 글자로 넣어도 됨(padPassword 등). 관리자 웹 '매장 설정'에서 바꾸면
// scrypt 해시(…Hash 필드)로 저장하고 글자 필드는 지움.

const crypto = require('crypto');

// 132차: 새 매장 기본 데이터 (운영자가 승인할 때 — 없는 문서만 만듦). 사장님이 관리자 웹에서 바로 고쳐 쓰면 됨
const DEFAULT_SETTINGS = {
  genres: { items: ['파티', '가족', '전략', '추상전략', '추리', '머메', '2인', '협력'] },
  categories: { list: ['커피', '음료', '음식', '디저트', '추가메뉴'] },
  notices: {
    items: [
      {
        type: 'text',
        title: '이용 안내',
        content: '· 이용 요금과 시간은 카운터에 물어봐 주세요.\n'
          + '· 게임을 다 하면 구성품을 모두 상자에 넣어 주세요.\n'
          + '· 음식·음료는 왼쪽 메뉴의 \'음식 주문\'에서 주문할 수 있어요.\n'
          + '· 도움이 필요하면 왼쪽 아래 \'직원 호출\'을 눌러 주세요.',
      },
    ],
  },
  events: { items: [] },
};

const STORE_ID_RE = /^[a-z0-9][a-z0-9-]{2,29}$/;
const STATUSES = ['pending', 'active', 'suspended', 'rejected'];
// 가입할 때 못 쓰는 아이디
const RESERVED_IDS = ['ops', 'admin', 'api', 'www', 'root', 'stores', 'store', 'godori', 'test', 'system', 'support', 'help'];
// 하루 이용량에 기록하는 칸 (이 밖의 이름은 무시)
const USAGE_FIELDS = ['logins', 'videoPlays', 'videoBytesEst', 'videoUploads', 'videoUploadBytes', 'bggCalls', 'aiCalls', 'clientReads'];

function seoulDateKey(date = new Date()) {
  return new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Seoul' }).format(date);
}

function statusOf(account) {
  const s = account && account.status;
  return STATUSES.includes(s) ? s : 'active';
}

// 로그인 막을 때 문구 (비밀번호가 맞은 뒤에만 보여 줌)
function statusError(status) {
  if (status === 'pending') return httpError(403, 'PENDING', '가입 승인을 기다리고 있어요. 승인되면 로그인할 수 있어요.');
  if (status === 'rejected') return httpError(403, 'REJECTED', '가입이 승인되지 않았어요. 운영자에게 문의해 주세요.');
  if (status === 'suspended') return httpError(403, 'SUSPENDED', '이용이 정지된 매장이에요. 운영자에게 문의해 주세요.');
  return null;
}
// 매장별 기능 켜기·끄기 (59차) — stores/{매장}.features. 값이 없으면 아래 기본값
//   adminDashboard  패드 방 번호 0 관리자 대시보드(주문 현황). 사장님이 관리자 웹 '매장 설정'에서, 운영자도 바꿀 수 있음
//   tossPos         토스 POS 연동. 운영자 페이지에서만 바꿈 (사장님은 보기만)
//   stock           재고관리(148차) — 신청한 매장만. 운영자 페이지에서만 켬. 켜지면 관리자 웹 '재고관리' 탭 + 재고 앱 로그인
//   232차 매장용 패드(방 0) 업무·재고·주차 — '운영자 허용 + 사장님 사용':
//     tasks·stock·parking   운영자가 허용(운영자 페이지에서만)
//     useTasks·useStock·useParking   사장님이 관리자 웹 매장 설정에서 '사용' (허용된 것만 보임)
//     실제로 보임 = 허용 && 사용. useStock 기본 true — 예전부터 재고관리를 쓰던 매장은 그대로 보이게
const FEATURE_DEFAULTS = {
  adminDashboard: true, tossPos: false, stock: false, p6Sync: false, // p6Sync = 월 정액권 앱 게임 연동(149차, 운영자만)
  tasks: false, parking: false, useTasks: false, useStock: true, useParking: false, // 232차
  autoUpdate: false, // 240차: 태블릿 앱 새 버전을 빈 시간에 설치 창으로 (사장님이 켬, 기본 꺼짐)
  guestOrder: false, // 329차: 손님 폰 주문(2단계) — 운영자만, settings/guestWeb.orderEnabled도 같이 씀
  qrOnly: false, // 330차: QR 전용(패드 없는) 매장 — 운영자만. 관리자 웹에서 패드용 탭(이벤트·공지·홈 꾸미기·패드 공지·방 현황판)을 숨김
  guestWeb: false, // 329차: 손님 폰(QR) 게임 목록 — 운영자 페이지에서만 켬(settings/guestWeb.listEnabled도 같이 씀)
  aiGameInfo: true, // 338차: 게임 설명 AI(Claude Opus) — 운영자만. 기본 켜짐(예전 매장 그대로), 끄면 그 매장은 AI 호출 안 함 (credits.js)
  aiTranslate: true, // 338차: 자동 번역(Claude Sonnet) — 운영자만. 기본 켜짐 (341차: 구글 번역은 아래 googleTranslate로 따로)
  pcPos: false, // 392차: PC 포스 연동 매장 — 운영자만. 켜면 관리자 웹 메뉴에 '노출 범위'·'포스용 이름' 칸이 보임 (연동 종류는 토스 설정 via 'pcpos'가 기준 — 아래 2단계)
  googleTranslate: true, // 341차: 구글 번역 — 운영자만. 기본 켜짐. Claude 번역이 꺼졌거나 한도가 끝났거나 실패하면 이쪽으로 번역(이것도 꺼져 있으면 번역 안 됨)
};
const OWNER_FEATURES = ['adminDashboard', 'useTasks', 'useStock', 'useParking', 'autoUpdate']; // 사장님(관리자)이 직접 바꿀 수 있는 것
const OPS_ONLY_MESSAGES = {
  tossPos: '토스 POS 연동은 운영자에게 요청해 주세요.',
  stock: '재고관리는 운영자에게 신청해 주세요.',
  p6Sync: '월 정액권 앱 연동은 운영자에게 요청해 주세요.',
  tasks: '업무 분배는 운영자에게 신청해 주세요.',
  parking: '주차 관리는 운영자에게 신청해 주세요.',
  guestWeb: '손님 폰(QR)은 운영자에게 신청해 주세요.',
  guestOrder: '손님 폰 주문은 운영자에게 신청해 주세요.',
  qrOnly: 'QR 전용 매장 설정은 운영자에게 요청해 주세요.',
  aiGameInfo: '게임 설명 AI는 운영자에게 요청해 주세요.',
  aiTranslate: '자동 번역(Claude)은 운영자에게 요청해 주세요.',
  googleTranslate: '구글 번역은 운영자에게 요청해 주세요.',
  pcPos: 'PC 포스 연동은 운영자에게 요청해 주세요.',
};
// 232차: 허용 && 사용 (재고 앱 로그인 등 서버 검사용)
function featureOn(features, key) {
  const f = features || {};
  const use = 'use' + key[0].toUpperCase() + key.slice(1);
  const useOn = typeof f[use] === 'boolean' ? f[use] : FEATURE_DEFAULTS[use];
  return f[key] === true && useOn !== false;
}

function featuresOf(storeData) {
  const f = (storeData && storeData.features) || {};
  const out = {};
  for (const [k, def] of Object.entries(FEATURE_DEFAULTS)) out[k] = typeof f[k] === 'boolean' ? f[k] : def;
  return out;
}

// 요청 값에서 기능 칸만 골라냄 (allowed 밖의 이름·불리언이 아닌 값은 400)
function cleanFeatures(body, allowed = Object.keys(FEATURE_DEFAULTS)) {
  const out = {};
  for (const [k, v] of Object.entries(body || {})) {
    if (k === 'storeId') continue;
    if (!Object.prototype.hasOwnProperty.call(FEATURE_DEFAULTS, k)) throw httpError(400, 'INVALID_FEATURE', `모르는 설정이에요: ${k}`);
    if (!allowed.includes(k)) throw httpError(403, 'OPS_ONLY', OPS_ONLY_MESSAGES[k] || '운영자만 바꿀 수 있는 설정이에요.');
    if (typeof v !== 'boolean') throw httpError(400, 'INVALID_FEATURE', `${k}는 true/false로 보내 주세요.`);
    out[k] = v;
  }
  if (!Object.keys(out).length) throw httpError(400, 'NOTHING', '바꿀 설정이 없어요.');
  return out;
}

const MAX_ROOMS = 30; // firestore.rules·앱(RoomSettingsService.maxCount)과 같아야 함
const DEFAULT_ROOMS = 11;

function httpError(status, code, message) {
  const e = new Error(message);
  e.status = status;
  e.code = code;
  return e;
}

function cleanStoreId(v) {
  const id = String(v == null ? '' : v).trim().toLowerCase();
  if (!STORE_ID_RE.test(id)) {
    throw httpError(400, 'INVALID_STORE_ID', '매장 아이디는 영어 소문자·숫자·-로 3~30자예요.');
  }
  return id;
}

function safeEqual(a, b) {
  const ab = Buffer.from(String(a));
  const bb = Buffer.from(String(b));
  if (ab.length !== bb.length) return false;
  return crypto.timingSafeEqual(ab, bb);
}

const SCRYPT = { N: 16384, r: 8, p: 1 };

function hashSecret(plain) {
  const salt = crypto.randomBytes(16);
  const hash = crypto.scryptSync(String(plain), salt, 32, SCRYPT);
  return `scrypt$${salt.toString('hex')}$${hash.toString('hex')}`;
}

// 저장된 값(해시 또는 글자)과 비교. 둘 다 없으면 null (설정 안 됨)
function checkSecret(given, { hash, plain }) {
  if (typeof hash === 'string' && hash.startsWith('scrypt$')) {
    const [, saltHex, hashHex] = hash.split('$');
    try {
      const want = Buffer.from(hashHex, 'hex');
      const got = crypto.scryptSync(String(given), Buffer.from(saltHex, 'hex'), want.length, SCRYPT);
      return want.length > 0 && crypto.timingSafeEqual(want, got);
    } catch (_) {
      return false;
    }
  }
  if (plain != null && String(plain) !== '') return safeEqual(given, String(plain));
  return null;
}

// account 문서에서 비밀번호 종류별로 꺼내기. kind: 'pad' | 'pin' | 'web'(없으면 pin)
function secretOf(account, kind) {
  const a = account || {};
  // 233차: 재고 앱 master(사장님)·partner(직원) 비밀번호 — 앱에서 바꾸기 전엔 관리자 웹·패드 비밀번호를 그대로 씀
  if (kind === 'master') return hasHash(a.stockMasterHash) ? { hash: a.stockMasterHash } : secretOf(a, 'web');
  if (kind === 'partner') return hasHash(a.stockPartnerHash) ? { hash: a.stockPartnerHash } : secretOf(a, 'pad');
  if (kind === 'pad') return { hash: a.padPasswordHash, plain: a.padPassword };
  if (kind === 'pin') return { hash: a.pinHash, plain: a.pin };
  const hasWeb = (a.webPasswordHash || '') !== '' || (a.webPassword != null && String(a.webPassword) !== '');
  return hasWeb ? { hash: a.webPasswordHash, plain: a.webPassword } : { hash: a.pinHash, plain: a.pin };
}

function hasHash(h) {
  return typeof h === 'string' && h.startsWith('scrypt$');
}

// 145차: 글자(평문)로 저장된 비밀번호면 해시로 바꿀 칸 이름(예: 'padPasswordHash'), 이미 해시거나 없으면 null
// — 로그인에 성공한 순간 맞은 값을 scrypt로 저장하고 글자 칸은 지움(app.js upgradePlain)
function plainHashField(account, kind) {
  const a = account || {};
  let field = 'pinHash';
  if (kind === 'pad') field = 'padPasswordHash';
  else if (kind === 'web') {
    const hasWeb = (a.webPasswordHash || '') !== '' || (a.webPassword != null && String(a.webPassword) !== '');
    if (hasWeb) field = 'webPasswordHash';
  }
  const hash = a[field];
  if (typeof hash === 'string' && hash.startsWith('scrypt$')) return null;
  const plain = a[field.replace(/Hash$/, '')];
  return plain != null && String(plain) !== '' ? field : null;
}

function parseRoomCount(data) {
  const v = data && data.count;
  const n = typeof v === 'number' ? Math.trunc(v) : parseInt(v, 10);
  return Number.isFinite(n) && n >= 1 && n <= MAX_ROOMS ? n : DEFAULT_ROOMS;
}

// 예전(매장 1곳) 구조에서 옮길 컬렉션
const LEGACY_COLLECTIONS = ['games', 'menus', 'orders', 'staff_calls', 'videoStats', 'videoStatsDaily', 'settings'];

function cleanUsage(fields) {
  const out = {};
  for (const k of USAGE_FIELDS) {
    const n = Number(fields && fields[k]);
    if (Number.isFinite(n) && n !== 0) out[k] = Math.round(n);
  }
  return out;
}

// Firestore용 저장소 (index.js에서 db를 넘김)
function createFirestoreStores(db) {
  const { FieldValue, Timestamp } = require('firebase-admin/firestore');
  const storeRef = (id) => db.collection('stores').doc(id);
  const priv = (id, doc) => storeRef(id).collection('private').doc(doc);
  const iso = (v) => (v && typeof v.toDate === 'function' ? v.toDate().toISOString() : null);
  return {
    async getAccount(storeId) {
      const [store, acc] = await Promise.all([storeRef(storeId).get(), priv(storeId, 'account').get()]);
      if (!store.exists) return null;
      return { ...(acc.exists ? acc.data() : {}), name: String(store.get('name') || ''), status: statusOf(store.data()), features: featuresOf(store.data()) };
    },
    async getStatus(storeId) {
      const store = await storeRef(storeId).get();
      return store.exists ? statusOf(store.data()) : null;
    },
    // 기능 켜기·끄기 (59차): 보낸 칸만 바꾸고 바뀐 뒤 전체 값을 돌려줌
    async setFeatures(storeId, fields) {
      const ref = storeRef(storeId);
      const doc = await ref.get();
      if (!doc.exists) throw httpError(404, 'NO_STORE', '없는 매장이에요.');
      const update = { featuresUpdatedAt: FieldValue.serverTimestamp() };
      for (const [k, v] of Object.entries(fields)) update[`features.${k}`] = v;
      await ref.update(update);
      return featuresOf({ features: { ...((doc.data() || {}).features || {}), ...fields } });
    },
    // 가입 신청: 아이디가 비어 있을 때만 만듦 (동시에 같은 아이디로 신청해도 하나만)
    async createSignup({ storeId, name, profile, account }) {
      await db.runTransaction(async (tx) => {
        const ref = storeRef(storeId);
        if ((await tx.get(ref)).exists) throw httpError(409, 'ID_TAKEN', '이미 쓰고 있는 매장 아이디예요. 다른 아이디를 골라 주세요.');
        tx.set(ref, { name, status: 'pending', createdAt: FieldValue.serverTimestamp() });
        tx.set(priv(storeId, 'account'), { ...account, updatedAt: FieldValue.serverTimestamp() });
        tx.set(priv(storeId, 'profile'), { ...profile, signedUpAt: FieldValue.serverTimestamp() });
      });
    },
    async exists(storeId) {
      return (await storeRef(storeId).get()).exists;
    },
    // 운영자 페이지: 전체 매장 (매장마다 문서 3개 읽음)
    async listStores() {
      const snap = await db.collection('stores').get();
      return Promise.all(snap.docs.map(async (d) => {
        const [profile, usage] = await Promise.all([priv(d.id, 'profile').get(), priv(d.id, 'usage').get()]);
        const p = profile.exists ? profile.data() : {};
        const u = usage.exists ? usage.data() : {};
        return {
          id: d.id,
          name: String(d.get('name') || ''),
          status: statusOf(d.data()),
          features: featuresOf(d.data()),
          createdAt: iso(d.get('createdAt')),
          migratedFromLegacy: d.get('migratedFromLegacy') === true,
          ownerName: String(p.ownerName || ''),
          phone: String(p.phone || ''),
          signedUpAt: iso(p.signedUpAt),
          statusChangedAt: iso(p.statusChangedAt),
          r2Bytes: Number(u.r2Bytes || 0),
          r2Files: Number(u.r2Files || 0),
        };
      }));
    },
    async setStatus(storeId, status) {
      const ref = storeRef(storeId);
      if (!(await ref.get()).exists) throw httpError(404, 'NO_STORE', '없는 매장이에요.');
      const batch = db.batch();
      batch.update(ref, { status });
      batch.set(priv(storeId, 'profile'), { statusChangedAt: FieldValue.serverTimestamp(), ...(status === 'active' ? { approvedAt: FieldValue.serverTimestamp() } : {}) }, { merge: true });
      await batch.commit();
    },
    // 132차: 매장 이름 바꾸기 (운영자 페이지에서만)
    async rename(storeId, name) {
      const ref = storeRef(storeId);
      if (!(await ref.get()).exists) throw httpError(404, 'NO_STORE', '없는 매장이에요.');
      await ref.update({ name, renamedAt: FieldValue.serverTimestamp() });
    },
    // 132차: 새 매장 기본 데이터 — 없는 문서만 만듦(이미 있으면 그대로), 처음 한 번 seededAt 표시
    async seedDefaults(storeId) {
      const ref = storeRef(storeId);
      if ((await ref.get()).get('seededAt')) return []; // 한 번 넣었으면(사장님이 지웠어도) 다시 안 넣음
      const made = [];
      for (const [docId, data] of Object.entries(DEFAULT_SETTINGS)) {
        try {
          await ref.collection('settings').doc(docId).create({ ...data, seededAt: FieldValue.serverTimestamp() });
          made.push(docId);
        } catch (e) {
          if (!(e && (e.code === 6 || /already exists/i.test(String(e.message))))) throw e;
        }
      }
      await ref.set({ seededAt: FieldValue.serverTimestamp() }, { merge: true });
      return made;
    },
    // 132차: 매장 통째로 지우기 — 룰 영상 파일 키(R2)를 먼저 모아 돌려주고, stores/{매장} 아래 문서를 모두 지움
    //   (사진 등 Firebase Storage stores/{매장}/ 과 R2 파일은 index.js deleteStoreFiles가 지움)
    async deleteStoreAll(storeId) {
      const ref = storeRef(storeId);
      if (!(await ref.get()).exists) throw httpError(404, 'NO_STORE', '없는 매장이에요.');
      const games = await ref.collection('games').get();
      const r2Keys = [];
      for (const d of games.docs) {
        const rv = d.get('ruleVideo') || {};
        for (const q of ['q1080', 'q720']) if (rv[q] && rv[q].key) r2Keys.push(String(rv[q].key));
      }
      await db.recursiveDelete(ref);
      return { r2Keys, games: games.size };
    },
    // 승인 대기·거절된 매장만 지움 (운영한 적 있는 매장의 데이터는 지우지 않음)
    async deleteSignup(storeId) {
      const ref = storeRef(storeId);
      const doc = await ref.get();
      if (!doc.exists) throw httpError(404, 'NO_STORE', '없는 매장이에요.');
      if (!['pending', 'rejected'].includes(statusOf(doc.data()))) {
        throw httpError(409, 'NOT_DELETABLE', '승인 대기·거절된 매장만 지울 수 있어요. 운영 중인 매장은 먼저 정지하세요.');
      }
      const batch = db.batch();
      for (const name of ['account', 'profile', 'usage']) batch.delete(priv(storeId, name));
      batch.delete(ref);
      await batch.commit();
    },
    // 하루 이용량 더하기 (실패해도 요청은 계속 — 부르는 쪽에서 catch)
    async recordUsage(storeId, fields) {
      const inc = cleanUsage(fields);
      if (!Object.keys(inc).length) return;
      const date = seoulDateKey();
      const data = { date };
      for (const [k, v] of Object.entries(inc)) data[k] = FieldValue.increment(v);
      await storeRef(storeId).collection('usageDaily').doc(date).set(data, { merge: true });
    },
    async usageSince(storeId, fromDate) {
      const snap = await storeRef(storeId).collection('usageDaily').where('date', '>=', fromDate).get();
      return snap.docs.map((d) => d.data());
    },
    async addR2Usage(storeId, bytes, files) {
      await priv(storeId, 'usage').set({ r2Bytes: FieldValue.increment(bytes), r2Files: FieldValue.increment(files) }, { merge: true });
    },
    // 룰 영상 저장 용량 다시 세기 (게임 문서를 전부 읽음 — 운영자가 버튼으로만)
    async recountR2(storeId) {
      const snap = await storeRef(storeId).collection('games').get();
      let bytes = 0;
      let files = 0;
      for (const d of snap.docs) {
        const rv = d.get('ruleVideo') || {};
        for (const q of ['q1080', 'q720']) {
          if (rv[q] && rv[q].key) {
            files++;
            bytes += Number(rv[q].sizeBytes || 0);
          }
        }
      }
      await priv(storeId, 'usage').set({ r2Bytes: bytes, r2Files: files, recountedAt: Timestamp.now() });
      return { r2Bytes: bytes, r2Files: files, games: snap.size };
    },
    async getRoomCount(storeId) {
      const doc = await storeRef(storeId).collection('settings').doc('rooms').get();
      return parseRoomCount(doc.exists ? doc.data() : null);
    },
    // 120차: 비밀번호를 바꾼 시각 — stores/{매장}.authEpoch { pad?, admin? } (ms). 패드가 보고 강제 로그아웃(누구나 읽기, 쓰기는 서버만)
    async setAuthEpoch(storeId, epoch) {
      await storeRef(storeId).set({ authEpoch: epoch }, { merge: true });
    },
    // fields: { padPasswordHash?, pinHash?, webPasswordHash? } — 같은 종류의 글자 필드는 지움
    async setSecrets(storeId, fields) {
      const update = { updatedAt: FieldValue.serverTimestamp() };
      for (const [k, v] of Object.entries(fields)) {
        update[k] = v;
        update[k.replace(/Hash$/, '')] = FieldValue.delete();
      }
      await storeRef(storeId).collection('private').doc('account').set(update, { merge: true });
    },
    // 247차: 직원 명단 (staff.js) — 공개 명단 settings/staff + 비밀번호 private/account.staffAccounts(통째로 바꿈)
    async getStaffDoc(storeId) {
      const d = await storeRef(storeId).collection('settings').doc('staff').get();
      return d.exists ? d.data() : null;
    },
    async saveStaff(storeId, { members, names }, accounts) {
      const batch = db.batch();
      batch.set(storeRef(storeId).collection('settings').doc('staff'), { members, names, updatedAt: FieldValue.serverTimestamp() });
      batch.set(priv(storeId, 'account'), { staffAccounts: accounts, updatedAt: FieldValue.serverTimestamp() }, { mergeFields: ['staffAccounts', 'updatedAt'] });
      await batch.commit();
    },
    // 예전 데이터(맨 위 컬렉션)를 stores/{storeId}/… 로 복사. 원본은 그대로 둠(백업)
    async migrateLegacy({ storeId, name, account }) {
      const ref = storeRef(storeId);
      // 한 번만: 이미 옮긴 매장이 있으면 막음 (예전 비밀번호로 가짜 매장을 더 만들지 못하게)
      const done = await db.collection('stores').where('migratedFromLegacy', '==', true).limit(1).get();
      if (!done.empty) throw httpError(409, 'ALREADY_MIGRATED', `이미 옮겼어요. (매장 아이디 ${done.docs[0].id})`);
      if ((await ref.get()).exists) throw httpError(409, 'STORE_EXISTS', '이미 있는 매장 아이디예요.');
      const counts = {};
      let batch = db.batch();
      let n = 0;
      const flush = async () => {
        if (n > 0) await batch.commit();
        batch = db.batch();
        n = 0;
      };
      for (const col of LEGACY_COLLECTIONS) {
        const snap = await db.collection(col).get();
        counts[col] = 0;
        for (const doc of snap.docs) {
          if (col === 'settings' && doc.id === 'adminPin') continue; // 비밀번호는 private/account로
          batch.set(ref.collection(col).doc(doc.id), doc.data());
          counts[col]++;
          if (++n >= 400) await flush();
        }
      }
      batch.set(ref.collection('private').doc('account'), { ...account, updatedAt: FieldValue.serverTimestamp() });
      batch.set(ref, { name, status: 'active', createdAt: FieldValue.serverTimestamp(), migratedFromLegacy: true });
      n += 2;
      await flush();
      return counts;
    },
  };
}

// 테스트용: 메모리 저장소
function createMemoryStores(initial = {}) {
  const stores = new Map(Object.entries(initial).map(([k, v]) => [k, { rooms: DEFAULT_ROOMS, ...v }]));
  const usage = []; // [storeId, date, fields]
  return {
    stores,
    usage,
    async getAccount(id) {
      const s = stores.get(id);
      return s ? { ...(s.account || {}), name: s.name || '', status: statusOf(s), features: featuresOf(s) } : null;
    },
    async getStatus(id) {
      const s = stores.get(id);
      return s ? statusOf(s) : null;
    },
    async setFeatures(id, fields) {
      const s = stores.get(id);
      if (!s) throw httpError(404, 'NO_STORE', '없는 매장이에요.');
      s.features = { ...(s.features || {}), ...fields };
      return featuresOf(s);
    },
    async createSignup({ storeId, name, profile, account }) {
      if (stores.has(storeId)) throw httpError(409, 'ID_TAKEN', '이미 쓰고 있는 매장 아이디예요. 다른 아이디를 골라 주세요.');
      stores.set(storeId, { name, status: 'pending', account, profile, rooms: DEFAULT_ROOMS });
    },
    async exists(id) {
      return stores.has(id);
    },
    async listStores() {
      return [...stores.entries()].map(([id, s]) => ({
        id, name: s.name || '', status: statusOf(s), features: featuresOf(s), ownerName: (s.profile || {}).ownerName || '',
        phone: (s.profile || {}).phone || '', r2Bytes: s.r2Bytes || 0, r2Files: s.r2Files || 0,
      }));
    },
    async setStatus(id, status) {
      if (!stores.has(id)) throw httpError(404, 'NO_STORE', '없는 매장이에요.');
      stores.get(id).status = status;
    },
    async rename(id, name) {
      if (!stores.has(id)) throw httpError(404, 'NO_STORE', '없는 매장이에요.');
      stores.get(id).name = name;
    },
    async seedDefaults(id) {
      const s = stores.get(id);
      if (s.seededAt) return [];
      s.seededAt = true;
      s.settings = s.settings || {};
      const made = [];
      for (const [docId, data] of Object.entries(DEFAULT_SETTINGS)) {
        if (s.settings[docId]) continue;
        s.settings[docId] = JSON.parse(JSON.stringify(data));
        made.push(docId);
      }
      return made;
    },
    async deleteStoreAll(id) {
      const s = stores.get(id);
      if (!s) throw httpError(404, 'NO_STORE', '없는 매장이에요.');
      stores.delete(id);
      return { r2Keys: [...(s.r2Keys || [])], games: (s.games || []).length };
    },
    async deleteSignup(id) {
      const s = stores.get(id);
      if (!s) throw httpError(404, 'NO_STORE', '없는 매장이에요.');
      if (!['pending', 'rejected'].includes(statusOf(s))) throw httpError(409, 'NOT_DELETABLE', '승인 대기·거절된 매장만 지울 수 있어요.');
      stores.delete(id);
    },
    async recordUsage(id, fields) {
      const inc = cleanUsage(fields);
      if (Object.keys(inc).length) usage.push([id, seoulDateKey(), inc]);
    },
    async usageSince(id, fromDate) {
      const byDate = new Map();
      for (const [sid, date, inc] of usage) {
        if (sid !== id || date < fromDate) continue;
        const d = byDate.get(date) || { date };
        for (const [k, v] of Object.entries(inc)) d[k] = (d[k] || 0) + v;
        byDate.set(date, d);
      }
      return [...byDate.values()];
    },
    async addR2Usage(id, bytes, files) {
      const s = stores.get(id);
      s.r2Bytes = (s.r2Bytes || 0) + bytes;
      s.r2Files = (s.r2Files || 0) + files;
    },
    async recountR2(id) {
      return { r2Bytes: (stores.get(id) || {}).r2Bytes || 0, r2Files: 0, games: 0 };
    },
    async getRoomCount(id) {
      return (stores.get(id) || {}).rooms || DEFAULT_ROOMS;
    },
    async setAuthEpoch(id, epoch) {
      const s = stores.get(id);
      s.authEpoch = { ...(s.authEpoch || {}), ...epoch };
    },
    async setSecrets(id, fields) {
      const s = stores.get(id);
      s.account = s.account || {};
      for (const [k, v] of Object.entries(fields)) {
        s.account[k] = v;
        delete s.account[k.replace(/Hash$/, '')];
      }
    },
    async getStaffDoc(id) {
      return (stores.get(id) || {}).staffDoc || null;
    },
    async saveStaff(id, { members, names }, accounts) {
      const s = stores.get(id);
      s.staffDoc = JSON.parse(JSON.stringify({ members, names }));
      s.account = { ...(s.account || {}), staffAccounts: JSON.parse(JSON.stringify(accounts)) };
    },
    async migrateLegacy({ storeId, name, account }) {
      if ([...stores.values()].some((s) => s.migrated)) throw httpError(409, 'ALREADY_MIGRATED', '이미 옮겼어요.');
      if (stores.has(storeId)) throw httpError(409, 'STORE_EXISTS', '이미 있는 매장 아이디예요.');
      stores.set(storeId, { name, account, status: 'active', rooms: DEFAULT_ROOMS, migrated: true });
      return { games: 0 };
    },
  };
}

module.exports = {
  STORE_ID_RE,
  STATUSES,
  RESERVED_IDS,
  USAGE_FIELDS,
  seoulDateKey,
  statusOf,
  statusError,
  FEATURE_DEFAULTS,
  OWNER_FEATURES,
  featureOn,
  featuresOf,
  cleanFeatures,
  MAX_ROOMS,
  cleanStoreId,
  hashSecret,
  checkSecret,
  secretOf,
  plainHashField,
  parseRoomCount,
  safeEqual,
  createFirestoreStores,
  createMemoryStores,
  LEGACY_COLLECTIONS,
};

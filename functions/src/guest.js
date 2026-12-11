'use strict';
// 손님 폰 주문 서버 (329차, 2단계) — 설계서: QR기능지원\손님 폰 QR 주문 설계서.md 3~6절
//
//   POST /api/guest/enter        { storeId, table, k }  → { token, sid, table, mode, expiresAt, awaitMinutes }   (로그인 없음, 속도 제한)
//   POST /api/guest/order        { lines, notes }       → { orderId, status: 'awaiting'|'pending', price }        (손님 토큰 guest)
//   POST /api/order/respond      { orderId, action: 'accept'|'reject' }  → 관리자만. awaiting → pending | rejected
//   POST /api/guest/keys         { rotate?: 테이블 번호 | 'all' }  → { tables: [{ table, key }] }                  (관리자 — QR 인쇄용)
//   POST /api/guest/close-table  { table }                → 그 테이블의 활성 세션을 모두 닫음                     (관리자)
//   POST /api/guest/settings     { paused?, mode?, sessionHours?, awaitMinutes?, maxAmount?, dailyLimit? } → { settings }  (관리자 — 값 없이 부르면 지금 설정, 332차)
//
// 손님 토큰: 334차부터 Firebase 로그인 없이 세션 번호 하나 — `g1.{매장}.{세션ID}` (세션 ID는 Firestore 자동 ID, 추측 불가).
//   서버가 매번 세션 문서(활성·만료 전·테이블)를 확인한다. Firebase ID 토큰(관리자·패드)과 모양이 달라 서로 안 통함 —
//   관리자·패드 토큰으로 손님 API를 부르면 401, 손님 토큰으로 기존 API를 부르면 verifyIdToken에서 거절. (예전 329차: 커스텀 토큰 {guest,gstore,table,sid} — 폰에 Firebase SDK가 필요해 그만둠)
//   POST /api/guest/orders   {}  → { orders: [{orderId,status,price,items,time,expireAt?}], expiresAt }   (손님 — 내 주문 상태 조회)
//   POST /api/guest/menu-refresh {} → { menu, menuV }                                                      (손님 — 품절·메뉴 바뀜 오류 때 메뉴 새로 받기, 3분에 한 번만 실제로 새로 만듦)
// 켜기: 운영자 페이지 features.guestOrder → settings/guestWeb.orderEnabled (app.js store-features가 같이 씀). 기본 꺼짐.
// 사장님 설정: settings/guestOrder { paused, mode: 'approveAll'|'approveFirst', sessionHours, awaitMinutes, maxAmount, dailyLimit } — 서버가 범위로 자름.
// 주문 상태: 'awaiting'(확인 대기) → 'pending'(접수 — 이때 포스 전송·재고 차감) | 'rejected' | 'expired'. 'awaiting'은 기존 화면에 안 뜸(상태 pending만 봄).
// 비용(설계서 7절): 입장 읽기 약 4·쓰기 1 / 주문 읽기 약 9·쓰기 3 / 수락 읽기 약 12·쓰기 약 8 (+포스·재고) — 켠 매장만.

const crypto = require('node:crypto');
const { buildOrder } = require('./orders');
const { isOpenAt } = require('./store-hours');

const MIN = 60 * 1000;
const STORE_RE = /^[a-z0-9][a-z0-9_-]{0,40}$/;
const MAX_TABLE = 30; // firestore.rules roomOk · orders.js 와 같게
const DEFAULT_ROOMS = 11;
const MAX_SESSIONS_PER_TABLE = 20;
const MAX_AWAITING_PER_SESSION = 2;
const MAX_AWAITING_PER_TABLE = 3;

const MSG = {
  enterFail: 'QR 주소가 올바르지 않거나 지금은 주문할 수 없어요. 직원에게 문의해 주세요.',
  closed: '지금은 영업 시간이 아니에요.',
  paused: '지금은 폰 주문을 받지 않아요. 직원에게 말씀해 주세요.',
  session: '주문 시간이 지났어요. 테이블의 QR을 다시 찍어 주세요.',
  tooMany: '지금 확인 중인 주문이 있어요. 직원이 확인한 뒤에 다시 주문해 주세요.',
  amount: '한 번에 주문할 수 있는 금액을 넘었어요. 나눠서 주문해 주세요.',
  daily: '오늘은 폰 주문을 더 받을 수 없어요. 직원에게 말씀해 주세요.',
  table: '이 테이블 번호로는 주문할 수 없어요. 직원에게 알려 주세요.',
  invalid: '주문 내용이 올바르지 않아요. 장바구니를 비우고 다시 담아 주세요.',
  expired: '확인 시간이 지나 주문이 취소됐어요. 손님께 다시 주문해 달라고 해 주세요.',
  notFound: '없는 주문이에요.',
  notGuest: '손님 폰 주문이 아니에요.',
  done: '이미 처리된 주문이에요.',
};

const str = (v) => (v == null ? '' : String(v));
const clamp = (v, lo, hi, dflt) => {
  const n = Number(v);
  return Number.isFinite(n) ? Math.min(hi, Math.max(lo, Math.trunc(n))) : dflt;
};

// 사장님 설정(settings/guestOrder)을 범위 안으로 — 잘못된 값·빈 값은 기본값
function normalizeConfig(order) {
  const o = order || {};
  return {
    paused: o.paused === true,
    mode: o.mode === 'approveFirst' ? 'approveFirst' : 'approveAll', // prepaid는 2차 — 지금은 모두 수락으로
    sessionHours: clamp(o.sessionHours, 1, 12, 4),
    awaitMinutes: clamp(o.awaitMinutes, 3, 30, 10),
    maxAmount: clamp(o.maxAmount, 1000, 1000000, 100000),
    dailyLimit: clamp(o.dailyLimit, 1, 2000, 300),
  };
}

function safeEqual(a, b) {
  const x = Buffer.from(str(a));
  const y = Buffer.from(str(b));
  if (x.length !== y.length) return false;
  return crypto.timingSafeEqual(x, y);
}

const newKey = () => crypto.randomBytes(16).toString('base64url');
const ipHash = (ip, store) => crypto.createHash('sha256').update(`${store}|${ip}`).digest('hex').slice(0, 16);

function seoulDay(ms) {
  const d = new Date(ms + 9 * 60 * MIN);
  return `${d.getUTCFullYear()}${String(d.getUTCMonth() + 1).padStart(2, '0')}${String(d.getUTCDate()).padStart(2, '0')}`;
}

// data: createFirestoreGuestOrder / createMemoryGuestOrder
// orderData: orders.js의 createFirestoreOrders (getMenus·getRoomCount·getFlow)
// afterCreate(user, orderId) · onCreated(storeId, orderId, doc, menus): orders.js 와 같은 것 — 수락(또는 자동 접수) 때 실행
function createGuestOrderRoutes({ data, orderData, createToken = null, afterCreate = null, onCreated = null, onAccepted = null, menuApi = null, videoApi = null, now = () => Date.now(), httpError }) {
  const err = httpError;

  function storeParam(v) {
    const s = str(v).toLowerCase();
    if (!STORE_RE.test(s)) throw err(400, 'ENTER_FAIL', MSG.enterFail);
    return s;
  }
  const tableParam = (v, code = 'ENTER_FAIL', msg = MSG.enterFail) => {
    const n = Number(v);
    if (!Number.isInteger(n) || n < 1 || n > MAX_TABLE) throw err(400, code, msg);
    return n;
  };

  async function roomCount(storeId) {
    const c = await orderData.getRoomCount(storeId);
    return Number.isInteger(c) && c >= 1 ? Math.min(c, MAX_TABLE) : DEFAULT_ROOMS;
  }

  async function finalize(storeId, orderId, doc, menus) {
    const [toss, stock, stats] = await Promise.allSettled([
      afterCreate ? afterCreate({ store: storeId }, orderId) : Promise.resolve(null),
      onCreated ? onCreated(storeId, orderId, doc, menus) : Promise.resolve(null),
      onAccepted ? onAccepted(storeId, orderId) : Promise.resolve(null), // 332차: 매출 통계에 셈(접수된 주문만)
    ]);
    if (toss.status === 'rejected') {
      const code = toss.reason && toss.reason.code;
      if (code !== 'TOSS_OFF' && code !== 'TOSS_NOT_LINKED') console.error('[손님 폰] 접수 뒤 포스 보내기 실패', storeId, orderId, toss.reason);
    }
    if (stock.status === 'rejected') console.error('[손님 폰] 접수 뒤 재고 차감 실패', storeId, orderId, stock.reason);
    if (stats.status === 'rejected') console.error('[손님 폰] 접수 뒤 통계 집계 실패', storeId, orderId, stats.reason);
  }

  // ── 입장 ──
  async function enter(req, ctx) {
    ctx.rate(`genter:${ctx.ip}`, 30, MIN, '손님 폰 입장');
    const body = req.body && typeof req.body === 'object' ? req.body : {};
    const storeId = storeParam(body.storeId);
    const table = tableParam(body.table);
    ctx.rate(`genter-s:${storeId}`, 300, MIN, '손님 폰 입장(매장)');
    const status = await ctx.storeStatus(storeId);
    if (status !== 'active') throw err(403, 'ENTER_FAIL', MSG.enterFail);
    const { web, order } = await data.getConfig(storeId);
    if (web.orderEnabled !== true) throw err(403, 'ENTER_FAIL', MSG.enterFail);
    const keys = await data.getKeys(storeId);
    const k = keys[String(table)] && keys[String(table)].key;
    if (!k || !safeEqual(k, body.k)) throw err(403, 'ENTER_FAIL', MSG.enterFail); // 힌트 없이 같은 오류
    if (table > (await roomCount(storeId))) throw err(403, 'ENTER_FAIL', MSG.enterFail);
    const cfg = normalizeConfig(order);
    if (cfg.paused) throw err(403, 'PAUSED', MSG.paused);
    const nowMs = now();
    const hours = await data.getHours(storeId);
    if (isOpenAt(hours, nowMs, 30) === false) throw err(403, 'CLOSED', MSG.closed);
    const active = await data.countActiveSessions(storeId, table, nowMs);
    if (active >= MAX_SESSIONS_PER_TABLE) throw err(429, 'TOO_MANY', MSG.tooMany);
    const expiresAt = nowMs + cfg.sessionHours * 60 * MIN;
    const sid = await data.createSession(storeId, { table, status: 'active', approved: false, createdAt: nowMs, expiresAt, ipHash: ipHash(ctx.ip, storeId), orderCount: 0 });
    const token = `g1.${storeId}.${sid}`;
    return { ok: true, token, sid, table, mode: cfg.mode, expiresAt, awaitMinutes: cfg.awaitMinutes, maxAmount: cfg.maxAmount };
  }

  // 손님 토큰 확인 — 세션 문서 1번 읽기. 돌려주는 값: { gstore, sid, table, session }
  const sessionCache = new Map(); // 주문 상태 조회용 — 세션 문서를 20초 동안 기억(몇 초마다 부르는 조회가 읽기를 안 늘리게). 주문 보내기는 안 씀
  async function requireGuest(req, ctx, { cacheMs = 0 } = {}) {
    const m = /^Bearer\s+g1\.([a-z0-9][a-z0-9_-]{0,40})\.([A-Za-z0-9]{1,64})$/.exec(str(req.headers && req.headers.authorization).trim());
    if (!m) throw err(401, 'SESSION', MSG.session);
    const status = await ctx.storeStatus(m[1]);
    if (status !== 'active') throw err(403, 'CLOSED', '지금은 주문할 수 없는 매장이에요.');
    const ck = `${m[1]}.${m[2]}`;
    const hit = cacheMs > 0 ? sessionCache.get(ck) : null;
    let s;
    if (hit && now() - hit.at < cacheMs) s = hit.s;
    else {
      s = await data.getSession(m[1], m[2]);
      if (cacheMs > 0 && s) {
        if (sessionCache.size > 500) sessionCache.clear();
        sessionCache.set(ck, { s, at: now() });
      }
    }
    if (!s || s.status !== 'active' || Number(s.expiresAt) <= now()) throw err(401, 'SESSION', MSG.session);
    return { gstore: m[1], sid: m[2], table: Number(s.table), session: s };
  }

  // ── 주문 ──
  async function order(req, ctx) {
    ctx.rate(`gorder-ip:${ctx.ip}`, 40, MIN, '손님 폰 주문');
    const user = await requireGuest(req, ctx);
    const storeId = user.gstore;
    ctx.rate(`gorder:${user.sid}`, 8, MIN, '손님 폰 주문');
    ctx.rate(`gorder-s:${storeId}`, 120, MIN, '손님 폰 주문(매장)');
    const session = user.session;
    const { web, order: orderCfg } = await data.getConfig(storeId);
    if (web.orderEnabled !== true) throw err(403, 'PAUSED', MSG.paused);
    const cfg = normalizeConfig(orderCfg);
    if (cfg.paused) throw err(403, 'PAUSED', MSG.paused);
    const nowMs = now();
    const hours = await data.getHours(storeId);
    if (isOpenAt(hours, nowMs, 0) === false) throw err(403, 'CLOSED', MSG.closed);
    const table = Number(user.table);
    if (table > (await roomCount(storeId))) throw err(403, 'TABLE', MSG.table);

    const awaiting = await data.awaitingCounts(storeId, { sid: user.sid, table, nowMs });
    if (awaiting.session >= MAX_AWAITING_PER_SESSION || awaiting.table >= MAX_AWAITING_PER_TABLE) throw err(429, 'TOO_MANY', MSG.tooMany);
    const day = seoulDay(nowMs);
    if ((await data.getDailyCount(storeId, day)) >= cfg.dailyLimit) throw err(429, 'DAILY_LIMIT', MSG.daily);

    const body = req.body && typeof req.body === 'object' ? req.body : {};
    const ids = Array.isArray(body.lines)
      ? [...new Set(body.lines.map((l) => (l && typeof l.menuId === 'string' && /^[A-Za-z0-9_-]{1,100}$/.test(l.menuId) ? l.menuId : null)).filter(Boolean))]
      : [];
    if (ids.length > 50) throw err(400, 'INVALID_ORDER', MSG.invalid);
    const [menus, flow] = await Promise.all([ids.length ? orderData.getMenus(storeId, ids) : new Map(), orderData.getFlow(storeId)]);
    const doc = buildOrder({ body, room: table, menus, flow, nowMs, err });
    if (Number(doc.price) > cfg.maxAmount) throw err(400, 'AMOUNT', MSG.amount);

    const auto = cfg.mode === 'approveFirst' && session.approved === true; // 첫 주문을 수락받은 폰은 바로 접수
    const stored = { ...doc, status: auto ? 'pending' : 'awaiting', origin: 'guest', sid: user.sid, table, ...(auto ? {} : { expireAt: nowMs + cfg.awaitMinutes * MIN }) };
    const orderId = await data.createOrder(storeId, stored);
    await Promise.all([data.bumpDaily(storeId, day), data.bumpSession(storeId, user.sid)]).catch((e) => console.warn('[손님 폰] 횟수 기록 실패', storeId, e && e.message));
    if (auto) await finalize(storeId, orderId, stored, menus);
    return { ok: true, orderId, status: stored.status, price: Number(doc.price), ...(auto ? {} : { expireAt: stored.expireAt }) };
  }

  // ── 내 주문 상태 (손님 폰이 5~30초마다 부름) — 읽기: 내 주문 수(보통 1~3) + 세션 문서(20초 기억) ──
  async function myOrders(req, ctx) {
    ctx.rate(`gorders-ip:${ctx.ip}`, 60, MIN, '손님 폰 주문 상태');
    const user = await requireGuest(req, ctx, { cacheMs: 20 * 1000 });
    ctx.rate(`gorders:${user.sid}`, 30, MIN, '손님 폰 주문 상태');
    const nowMs = now();
    const list = await data.listSessionOrders(user.gstore, user.sid);
    const orders = list
      .map((o) => {
        const waiting = o.status === 'awaiting';
        const lapsed = waiting && Number(o.expireAt) <= nowMs; // 시간이 지난 확인 대기는 만료로 보임
        return {
          orderId: o.id,
          status: lapsed ? 'expired' : str(o.status),
          price: Number(o.price) || 0,
          items: Array.isArray(o.items) ? o.items.map(str) : [],
          notes: str(o.notes) === '추가사항 없음' ? '' : str(o.notes),
          time: str(o.time),
          at: Number(o.createdAt) || 0,
          ...(waiting && !lapsed ? { expireAt: Number(o.expireAt) } : {}),
        };
      })
      .sort((a, b) => b.at - a.at)
      .slice(0, 10);
    return { ok: true, orders, expiresAt: Number(user.session.expiresAt), table: user.table };
  }

  async function menuRefresh(req, ctx) {
    ctx.rate(`gmenu-ip:${ctx.ip}`, 20, MIN, '손님 폰 메뉴 새로 받기');
    const user = await requireGuest(req, ctx);
    ctx.rate(`gmenu-s:${user.gstore}`, 10, MIN, '손님 폰 메뉴 새로 받기(매장)');
    if (!menuApi) throw err(503, 'NO_MENU', '메뉴를 새로 받을 수 없어요.');
    const r = await menuApi.refreshMenu(user.gstore);
    if (!r) throw err(403, 'OFF', '손님 폰 주문이 꺼져 있어요.');
    return { ok: true, menuV: r.v, menu: menuApi.menuUrl(user.gstore, r.v) };
  }

  // 336차: 룰 영상 재생 주소 — 주문 QR로 들어온 폰(세션 있음)만. R2 임시 주소(4시간)·목차·자막을 줌. 인트로는 빼고 화질별 파일 크기를 같이 줌.
  // 비용: 재생 1번 = 게임 문서 읽기 1(+공용 영상이면 1, 1분 기억)·재생 기록 쓰기 — 영상 파일은 R2에서 바로 받음
  async function video(req, ctx) {
    ctx.rate(`gvideo-ip:${ctx.ip}`, 30, 10 * MIN, '손님 폰 룰 영상');
    const user = await requireGuest(req, ctx, { cacheMs: 20 * 1000 });
    ctx.rate(`gvideo-s:${user.gstore}.${user.sid}`, 20, 10 * MIN, '손님 폰 룰 영상(세션)');
    if (!videoApi) throw err(503, 'NO_VIDEO', '룰 영상을 볼 수 없어요.');
    const body = req.body && typeof req.body === 'object' ? req.body : {};
    const gameId = str(body.gameId);
    if (!gameId) throw err(400, 'INVALID_GAME_ID', '게임을 찾을 수 없어요.');
    const r = await videoApi.playUrl({ gameId, count: '1' }, user.gstore, { guest: true });
    return { ok: true, ...r };
  }

  // ── 직원 수락·거절 ──
  async function respond(req, ctx) {
    const user = await ctx.requireAdmin(req);
    ctx.rate(`grespond:${user.store}`, 120, MIN, '손님 폰 주문 수락');
    const body = req.body && typeof req.body === 'object' ? req.body : {};
    const orderId = str(body.orderId);
    if (!/^[A-Za-z0-9]{1,64}$/.test(orderId)) throw err(400, 'INVALID_ORDER', MSG.notFound);
    const action = body.action;
    if (action !== 'accept' && action !== 'reject') throw err(400, 'INVALID_ACTION', '수락 또는 거절만 할 수 있어요.');
    const r = await data.respond(user.store, orderId, action, now());
    if (r.code === 'NOT_FOUND') throw err(404, 'NO_ORDER', MSG.notFound);
    if (r.code === 'NOT_GUEST') throw err(400, 'NOT_GUEST', MSG.notGuest);
    if (r.code === 'EXPIRED') throw err(409, 'EXPIRED', MSG.expired);
    if (r.code === 'DONE') {
      // 이미 같은 결과로 처리됨(두 번 눌림·두 화면) = 성공으로 — 다른 결과면 알림
      const sameResult = action === 'reject' ? r.status === 'rejected' : r.status !== 'rejected' && r.status !== 'expired';
      if (sameResult) return { ok: true, already: true, status: r.status };
      throw err(409, 'DONE', MSG.done);
    }
    if (action === 'accept') {
      // 이 요청만 여기 옴(트랜잭션이 한 번만 awaiting → pending으로 바꿈) → 포스·재고는 한 번만
      if (r.sid) await data.approveSession(user.store, r.sid).catch((e) => console.warn('[손님 폰] 세션 승인 표시 실패', user.store, e && e.message));
      const ids = [...new Set((r.order.lines || []).map((l) => l && l.menuId).filter(Boolean))];
      const menus = ids.length ? await orderData.getMenus(user.store, ids) : new Map();
      await finalize(user.store, orderId, { ...r.order, status: 'pending' }, menus);
    }
    return { ok: true, status: action === 'accept' ? 'pending' : 'rejected' };
  }

  const OFF_MSG = '손님 폰 주문이 꺼져 있어요. 운영자에게 요청해 주세요.';
  async function requireOn(storeId) { // 운영자 스위치(features.guestOrder → settings/guestWeb.orderEnabled)가 꺼진 매장은 QR 키·세션 API도 안 씀
    const { web } = await data.getConfig(storeId);
    if (web.orderEnabled !== true) throw err(403, 'OFF', OFF_MSG);
  }

  // ── QR 키 (관리자) ──
  async function keys(req, ctx) {
    const user = await ctx.requireAdmin(req);
    ctx.rate(`gkeys:${user.store}`, 30, 60 * MIN, '손님 폰 QR 키');
    await requireOn(user.store);
    const body = req.body && typeof req.body === 'object' ? req.body : {};
    const count = await roomCount(user.store);
    const cur = await data.getKeys(user.store);
    const next = {};
    let changed = false;
    const rotate = body.rotate === 'all' ? 'all' : body.rotate == null ? null : tableParam(body.rotate, 'INVALID_TABLE', MSG.table);
    for (let t = 1; t <= count; t++) {
      const old = cur[String(t)];
      if (!old || !old.key || rotate === 'all' || rotate === t) {
        next[String(t)] = { key: newKey(), rotatedAt: now() };
        changed = true;
      } else {
        next[String(t)] = old;
      }
    }
    if (Object.keys(cur).some((t) => !(t in next))) changed = true; // 줄어든 방 번호의 키는 지움
    if (changed) await data.setKeys(user.store, next);
    if (rotate != null) { // 키를 바꾸면 이미 들어온 세션도 닫음
      const tables = rotate === 'all' ? Array.from({ length: count }, (_, i) => i + 1) : [rotate];
      await Promise.all(tables.map((t) => data.closeTableSessions(user.store, t))).catch(() => {});
    }
    return { ok: true, tables: Object.keys(next).map(Number).sort((a, b) => a - b).map((t) => ({ table: t, key: next[String(t)].key })) };
  }

  // ── 주문 설정 (관리자) — 332차. 값 없이 부르면 지금 설정만 돌려줌. 서버가 범위를 검사해 저장(보안 규칙 변경 없음)
  const SETTING_RANGES = [
    ['sessionHours', 1, 12, '주문 가능 시간(시간)'],
    ['awaitMinutes', 3, 30, '확인 대기 시간(분)'],
    ['maxAmount', 1000, 1000000, '한 번에 주문할 수 있는 최대 금액(원)'],
    ['dailyLimit', 1, 2000, '하루 주문 수 한도'],
  ];
  async function settingsApi(req, ctx) {
    const user = await ctx.requireAdmin(req);
    ctx.rate(`gsettings:${user.store}`, 60, MIN, '손님 폰 주문 설정');
    await requireOn(user.store);
    const body = req.body && typeof req.body === 'object' ? req.body : {};
    const { order } = await data.getConfig(user.store);
    const cur = normalizeConfig(order);
    const patch = {};
    if (body.paused !== undefined) {
      if (typeof body.paused !== 'boolean') throw err(400, 'INVALID_SETTING', '일시 중지는 켜기·끄기로만 바꿀 수 있어요.');
      patch.paused = body.paused;
    }
    if (body.mode !== undefined) {
      if (body.mode !== 'approveAll' && body.mode !== 'approveFirst') throw err(400, 'INVALID_SETTING', '수락 방식은 모두 수락 또는 첫 주문만 수락이에요.');
      patch.mode = body.mode;
    }
    for (const [key, lo, hi, label] of SETTING_RANGES) {
      if (body[key] === undefined) continue;
      const v = body[key];
      if (typeof v !== 'number' || !Number.isInteger(v) || v < lo || v > hi) throw err(400, 'INVALID_SETTING', `${label}은 ${lo}~${hi} 사이 정수여야 해요.`);
      patch[key] = v;
    }
    if (Object.keys(patch).length) await data.patchOrderSettings(user.store, patch, now());
    return { ok: true, settings: normalizeConfig({ ...cur, ...patch }) };
  }

  async function closeTableApi(req, ctx) {
    const user = await ctx.requireAdmin(req);
    ctx.rate(`gclose:${user.store}`, 60, MIN, '테이블 비우기');
    await requireOn(user.store);
    const body = req.body && typeof req.body === 'object' ? req.body : {};
    const table = tableParam(body.table, 'INVALID_TABLE', MSG.table);
    return { ok: true, closed: await data.closeTableSessions(user.store, table) };
  }

  // 포스 결제가 끝나 방이 정산되면(toss-routes onSettled) 그 테이블의 폰 세션을 닫음 — 실패해도 정산은 그대로
  async function closeTable(storeId, table) {
    const t = Number(table);
    if (!Number.isInteger(t) || t < 1) return 0;
    return data.closeTableSessions(storeId, t);
  }

  const PATHS = ['/api/guest/enter', '/api/guest/order', '/api/guest/orders', '/api/guest/menu-refresh', '/api/guest/video', '/api/guest/keys', '/api/guest/close-table', '/api/guest/settings', '/api/order/respond'];
  async function route(req, path, ctx) {
    if (req.method === 'POST') {
      if (path === '/api/guest/enter') return { status: 200, body: await enter(req, ctx), cache: 'no-store' };
      if (path === '/api/guest/order') return { status: 200, body: await order(req, ctx), cache: 'no-store' };
      if (path === '/api/guest/orders') return { status: 200, body: await myOrders(req, ctx), cache: 'no-store' };
      if (path === '/api/guest/menu-refresh') return { status: 200, body: await menuRefresh(req, ctx), cache: 'no-store' };
      if (path === '/api/guest/video') return { status: 200, body: await video(req, ctx), cache: 'no-store' };
      if (path === '/api/guest/keys') return { status: 200, body: await keys(req, ctx), cache: 'no-store' };
      if (path === '/api/guest/close-table') return { status: 200, body: await closeTableApi(req, ctx), cache: 'no-store' };
      if (path === '/api/guest/settings') return { status: 200, body: await settingsApi(req, ctx), cache: 'no-store' };
      if (path === '/api/order/respond') return { status: 200, body: await respond(req, ctx), cache: 'no-store' };
    }
    throw err(404, 'NOT_FOUND', '없는 주소예요.');
  }

  return {
    route,
    closeTable,
    owns: (path) => PATHS.includes(path),
    setOrderEnabled: (storeId, on) => data.patchGuestSettings(storeId, { orderEnabled: on === true, updatedAt: now() }),
  };
}

// ── Firestore ──
// stores/{매장}/guestSessions/{sid}  { table, status, approved, createdAt, expiresAt, ipHash, orderCount }  (서버만 — 규칙에 없음)
// stores/{매장}/guestDaily/{YYYYMMDD} { orders }                                                          (서버만)
// stores/{매장}/private/guestKeys     { tables: { "7": { key, rotatedAt } } }                             (private/* = 서버만)
// stores/{매장}/orders/{id}           기존 필드 + { origin:'guest', sid, table, expireAt(ms), acceptedAt?(ms) }
function createFirestoreGuestOrder(db) {
  const { FieldValue } = require('firebase-admin/firestore');
  const store = (id) => db.collection('stores').doc(id);
  const settings = (id) => store(id).collection('settings');
  const sessions = (id) => store(id).collection('guestSessions');
  return {
    async getConfig(storeId) {
      const [web, ord] = await Promise.all([settings(storeId).doc('guestWeb').get(), settings(storeId).doc('guestOrder').get()]);
      return { web: web.exists ? web.data() : {}, order: ord.exists ? ord.data() : {} };
    },
    async patchGuestSettings(storeId, fields) {
      await settings(storeId).doc('guestWeb').set({ ...fields, serverAt: FieldValue.serverTimestamp() }, { merge: true });
    },
    async patchOrderSettings(storeId, fields, nowMs) { // 332차: settings/guestOrder (관리자 설정 — 서버가 범위를 검사해서만 씀)
      await settings(storeId).doc('guestOrder').set({ ...fields, updatedAt: nowMs, serverAt: FieldValue.serverTimestamp() }, { merge: true });
    },
    async getHours(storeId) {
      const d = await settings(storeId).doc('storeInfo').get();
      return d.exists ? d.get('hours') : null;
    },
    async getKeys(storeId) {
      const d = await store(storeId).collection('private').doc('guestKeys').get();
      return d.exists ? d.get('tables') || {} : {};
    },
    async setKeys(storeId, tables) {
      await store(storeId).collection('private').doc('guestKeys').set({ tables, updatedAt: FieldValue.serverTimestamp() });
    },
    async countActiveSessions(storeId, table, nowMs) {
      const snap = await sessions(storeId).where('table', '==', table).where('status', '==', 'active').limit(40).get();
      let active = 0;
      const stale = [];
      for (const d of snap.docs) {
        if (Number(d.get('expiresAt')) > nowMs) active++;
        else stale.push(d.ref);
      }
      if (stale.length) { // 만료된 세션은 닫아 둠(다음 확인이 가벼워지게)
        const b = db.batch();
        stale.forEach((r) => b.update(r, { status: 'closed' }));
        await b.commit().catch(() => {});
      }
      return active;
    },
    async createSession(storeId, s) {
      const ref = await sessions(storeId).add(s);
      return ref.id;
    },
    async getSession(storeId, sid) {
      if (!/^[A-Za-z0-9]{1,64}$/.test(str(sid))) return null;
      const d = await sessions(storeId).doc(sid).get();
      return d.exists ? d.data() : null;
    },
    async bumpSession(storeId, sid) {
      await sessions(storeId).doc(sid).update({ orderCount: FieldValue.increment(1) });
    },
    async approveSession(storeId, sid) {
      await sessions(storeId).doc(sid).update({ approved: true });
    },
    async closeTableSessions(storeId, table) {
      const snap = await sessions(storeId).where('table', '==', table).where('status', '==', 'active').limit(100).get();
      if (snap.empty) return 0;
      const b = db.batch();
      snap.docs.forEach((d) => b.update(d.ref, { status: 'closed' }));
      await b.commit();
      return snap.size;
    },
    async awaitingCounts(storeId, { sid, table, nowMs }) {
      const col = store(storeId).collection('orders');
      const [bySid, byRoom] = await Promise.all([
        col.where('status', '==', 'awaiting').where('sid', '==', sid).limit(5).get(),
        col.where('status', '==', 'awaiting').where('room', '==', `#${table}`).limit(8).get(),
      ]);
      const live = (snap) => snap.docs.filter((d) => Number(d.get('expireAt')) > nowMs).length; // 만료된 건 세지 않음
      return { session: live(bySid), table: live(byRoom) };
    },
    async listSessionOrders(storeId, sid) {
      const snap = await store(storeId).collection('orders').where('sid', '==', sid).limit(20).get();
      return snap.docs.map((d) => {
        const x = d.data();
        const ts = x.timestamp && typeof x.timestamp.toMillis === 'function' ? x.timestamp.toMillis() : 0;
        return { id: d.id, ...x, createdAt: ts };
      });
    },
    async getDailyCount(storeId, day) {
      const d = await store(storeId).collection('guestDaily').doc(day).get();
      return d.exists ? Number(d.get('orders')) || 0 : 0;
    },
    async bumpDaily(storeId, day) {
      await store(storeId).collection('guestDaily').doc(day).set({ orders: FieldValue.increment(1) }, { merge: true });
    },
    async createOrder(storeId, doc) {
      const ref = await store(storeId).collection('orders').add({ ...doc, timestamp: FieldValue.serverTimestamp() });
      return ref.id;
    },
    // awaiting → pending|rejected 를 트랜잭션으로 한 번만. 돌려주는 값: { code?, status?, order?, sid? }
    async respond(storeId, orderId, action, nowMs) {
      const ref = store(storeId).collection('orders').doc(orderId);
      return db.runTransaction(async (tx) => {
        const snap = await tx.get(ref);
        if (!snap.exists) return { code: 'NOT_FOUND' };
        const o = snap.data();
        if (o.origin !== 'guest') return { code: 'NOT_GUEST' };
        if (o.status !== 'awaiting') return { code: 'DONE', status: o.status };
        if (Number(o.expireAt) <= nowMs) {
          tx.update(ref, { status: 'expired', expiredAt: nowMs });
          return { code: 'EXPIRED' };
        }
        if (action === 'accept') tx.update(ref, { status: 'pending', acceptedAt: nowMs });
        else tx.update(ref, { status: 'rejected', rejectedAt: nowMs });
        return { status: action === 'accept' ? 'pending' : 'rejected', order: o, sid: o.sid };
      });
    },
  };
}

// 시험용 메모리 저장소 — 같은 모양
function createMemoryGuestOrder({ settings = {}, keys = {}, hours = {}, orders = new Map(), sessions = new Map() } = {}) {
  let n = 0;
  const daily = new Map();
  const get = (o, s) => o[s] || {};
  return {
    orders,
    sessions,
    daily,
    settings,
    async getConfig(s) { return { web: get(settings, s).web || {}, order: get(settings, s).order || {} }; },
    async patchGuestSettings(s, f) { settings[s] = { ...get(settings, s), web: { ...(get(settings, s).web || {}), ...f } }; },
    async patchOrderSettings(s, f) { settings[s] = { ...get(settings, s), order: { ...(get(settings, s).order || {}), ...f } }; },
    async getHours(s) { return hours[s] === undefined ? null : hours[s]; },
    async getKeys(s) { return keys[s] || {}; },
    async setKeys(s, t) { keys[s] = t; },
    async countActiveSessions(s, table, nowMs) {
      return [...sessions.values()].filter((x) => x.store === s && x.table === table && x.status === 'active' && x.expiresAt > nowMs).length;
    },
    async createSession(s, x) { const id = `s${++n}`; sessions.set(id, { store: s, ...x }); return id; },
    async getSession(s, sid) { const x = sessions.get(sid); return x && x.store === s ? { ...x } : null; },
    async bumpSession(s, sid) { sessions.get(sid).orderCount++; },
    async approveSession(s, sid) { sessions.get(sid).approved = true; },
    async closeTableSessions(s, table) {
      let c = 0;
      for (const x of sessions.values()) if (x.store === s && x.table === table && x.status === 'active') { x.status = 'closed'; c++; }
      return c;
    },
    async awaitingCounts(s, { sid, table, nowMs }) {
      const live = [...orders.values()].filter((o) => o.storeId === s && o.status === 'awaiting' && o.expireAt > nowMs);
      return { session: live.filter((o) => o.sid === sid).length, table: live.filter((o) => o.room === `#${table}`).length };
    },
    async listSessionOrders(s, sid) {
      return [...orders.entries()].filter(([, o]) => o.storeId === s && o.sid === sid).map(([id, o], i) => ({ id, ...o, createdAt: o.createdAt || i + 1 }));
    },
    async getDailyCount(s, day) { return daily.get(`${s}:${day}`) || 0; },
    async bumpDaily(s, day) { daily.set(`${s}:${day}`, (daily.get(`${s}:${day}`) || 0) + 1); },
    async createOrder(s, doc) { const id = `g${++n}`; orders.set(id, { storeId: s, ...doc }); return id; },
    async respond(s, orderId, action, nowMs) {
      const o = orders.get(orderId);
      if (!o || o.storeId !== s) return { code: 'NOT_FOUND' };
      if (o.origin !== 'guest') return { code: 'NOT_GUEST' };
      if (o.status !== 'awaiting') return { code: 'DONE', status: o.status };
      if (o.expireAt <= nowMs) { o.status = 'expired'; return { code: 'EXPIRED' }; }
      const before = { ...o };
      o.status = action === 'accept' ? 'pending' : 'rejected';
      return { status: o.status, order: before, sid: o.sid };
    },
  };
}

module.exports = { MSG, normalizeConfig, seoulDay, createGuestOrderRoutes, createFirestoreGuestOrder, createMemoryGuestOrder };

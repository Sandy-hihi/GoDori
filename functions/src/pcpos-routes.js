'use strict';
// PC 포스 연동 서버 (392차) — 고도리 PC 포스(PC포스\)가 밖으로만 연결하는 poll 방식. 서버가 포스로 밀어 주지 않음(웹소켓 없음).
//
//   POST /api/pcpos/hello   (기기 열쇠) 처음엔 { storeId, code, name, version } → { deviceId, token } (운영자가 만든 1회용 코드, 30분),
//                           그 뒤엔 { storeId, deviceId, token } 으로 '살아 있어요' + 승인 상태·poll 간격
//   POST /api/pcpos/poll    { storeId, deviceId, token, menuRev? } → { orders[], pollMs, menuRev?, full?, menus? }
//                           패드 주문 내려주기(한 포스만 가져감 — claimed) + 메뉴가 바뀌었을 때만 메뉴 스냅샷
//   POST /api/pcpos/ack     { …, acks: [{ orderKey, ok, posOrderId, tableId, tableName, round, appended, posAmount, mismatches | code, error }] }
//   POST /api/pcpos/event   { …, streamId, events: [{ seq, type, payload }] } → { ackedSeq } — (기기, streamId, seq)로 중복 제거
//   운영자: GET /api/ops/pcpos/status?storeId= · POST /api/ops/pcpos/device { storeId, name } · device-approve · device-remove
//
// 켜진 매장(features.pcPos)에서만 동작. 꺼진 매장·승인 전 기기는 Firestore를 거의 안 읽음(열쇠 5분 기억).
// 비용(매장 1곳 하루 추정): 서버 요청 약 1.1만 · 읽기 약 2,000~2,300 · 쓰기 약 550 — 주문 확인은 '우편함' 문서 1개를 1분마다 읽고,
//   주문 목록·메뉴 목록은 우편함이 바뀌었을 때만 읽음. 설계서: 메뉴얼 모음\서버 비용 총정리.md
// 토스 연동과 한 매장에 같이 못 씀 — 켤 때 토스 연결이 있으면 거절(beforeFeatureChange), 토스를 연결할 때 pcPos가 켜져 있으면 거절(blockToss)

const crypto = require('crypto');
const { cycleEntry, CLAIM_TIMEOUT_MS } = require('./toss-data');
const { orderKeyOf, parseOrderKey } = require('./toss');
const { isOpenAt } = require('./store-hours');
const { menuVisibility, posNameOf } = require('./menu-visibility');

const POLL_OPEN_MS = 4000; // 영업 시간 안
const POLL_CLOSED_MS = 60 * 1000; // 영업 시간(앞뒤 30분) 밖
const POLL_IDLE_MS = 30 * 1000; // 승인 전·꺼진 매장
const FAIL_CACHE_MS = 60 * 1000; // 틀린 열쇠를 기억하는 시간
const AUTH_CACHE_MS = 5 * 60 * 1000; // 기기 열쇠·매장 스위치 기억 — 승인 취소는 최대 5분 뒤 적용
const MAIL_CHECK_MS = 60 * 1000; // 우편함(새 주문·메뉴 바뀜) 확인 간격 — 같은 서버로 들어온 주문은 바로
const MAIL_CLOSED_MS = 5 * 60 * 1000; // 영업 시간 밖
const MENU_BUILD_MIN_MS = 60 * 1000; // 메뉴 스냅샷을 다시 만드는 최소 간격 (메뉴를 연달아 고쳐도 한 번에)
const SEEN_WRITE_MS = 10 * 60 * 1000; // 기기 '마지막 접속' 기록 간격
const HOURS_CACHE_MS = 10 * 60 * 1000;
const CODE_TTL_MS = 30 * 60 * 1000;
const MAX_ORDERS_PER_POLL = 5;
const LINES_GONE = '포스에서 이 주문 줄을 모두 지웠어요.';
const TERMINAL = new Set(['COMPLETED', 'CANCELLED']);
const STORE_RE = /^[a-z0-9][a-z0-9-]{2,29}$/;
const DEVICE_RE = /^[a-f0-9]{16}$/;
const ID_RE = /^[A-Za-z0-9]{1,40}$/;
const CODE_CHARS = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

const sha = (s) => crypto.createHash('sha256').update(String(s)).digest('hex');
const cleanText = (v, max) => String(v == null ? '' : v).replace(/[\u0000-\u001f]/g, ' ').trim().slice(0, max);
const num = (v) => (Number.isFinite(Number(v)) ? Number(v) : null);
const roomOf = (order) => {
  const m = /^#(\d{1,3})$/.exec(String((order && order.room) || ''));
  return m ? Number(m[1]) : null;
};
// 포스 테이블 이름 → 방 번호 ('3번방'·'방3'·'3번'·'room3'·'3', 없으면 이름 끝 숫자). 토스 플러그인과 같은 규칙
function roomFromTableTitle(title) {
  const s = String(title || '').replace(/\s+/g, '').toLowerCase();
  const m = /^(?:(\d{1,3})번방?|방(\d{1,3})|room(\d{1,3})|(\d{1,3}))$/.exec(s);
  if (m) return Number(m[1] || m[2] || m[3] || m[4]) || null;
  const end = /(\d{1,3})$/.exec(s);
  return end ? Number(end[1]) || null : null;
}

// 고도리 메뉴 문서 → 포스가 받는 스냅샷 한 줄 (설계서 9-4)
function snapshotMenu(id, m) {
  const name = cleanText(m.name, 80);
  if (!name) return null;
  const out = { menuId: String(id), name, category: cleanText(m.category, 40) };
  const pn = posNameOf(m);
  if (pn && pn !== m.name) out.posName = cleanText(pn, 80);
  const price = Number(m.price);
  out.price = Number.isInteger(price) && price > 0 ? price : 0;
  if (m.isSoldOut === true || m.isSoldOut === 'true' || m.posSoldOut === true) out.soldOut = true;
  const vis = menuVisibility(m);
  if (vis !== 'both') out.visibility = vis;
  if (m.taxFree === true) out.taxFree = true;
  const groups = [];
  for (const g of Array.isArray(m.optionGroups) ? m.optionGroups : []) {
    if (!g || typeof g !== 'object') continue;
    const opts = [];
    for (const o of Array.isArray(g.options) ? g.options : []) {
      if (!o || typeof o !== 'object' || !cleanText(o.name, 60)) continue;
      const op = { name: cleanText(o.name, 60) };
      if (Number.isInteger(o.price) && o.price > 0) op.price = o.price;
      if (o.soldOut === true) op.soldOut = true;
      opts.push(op);
    }
    if (!opts.length) continue;
    const gr = { name: cleanText(g.groupName, 60), options: opts };
    if (g.isRequired === true) gr.required = true;
    groups.push(gr);
  }
  if (groups.length) out.optionGroups = groups;
  return out;
}

// 패드 주문 문서 → 포스가 받는 주문 (설계서 9절). 패드 기본 문구 '추가사항 없음'은 빈 메모로
function padOrderOf(storeId, orderId, order) {
  const notes = cleanText(order.notes, 200);
  return {
    orderKey: orderKeyOf(storeId, orderId), orderId, room: String(order.room || ''), price: Number(order.price) || null,
    notes: notes === '추가사항 없음' ? '' : notes,
    lines: (Array.isArray(order.lines) ? order.lines : []).slice(0, 100).map((l) => ({
      menuId: String((l && l.menuId) || ''), name: cleanText(l && l.name, 80), category: cleanText(l && l.category, 40),
      basePrice: Number(l && l.basePrice) || 0, quantity: Math.min(999, Math.max(1, Number(l && l.quantity) || 1)),
      options: (Array.isArray(l && l.options) ? l.options : []).slice(0, 30).map((o) => ({
        group: cleanText(o && o.group, 60), name: cleanText(o && o.name, 60), price: Number(o && o.price) || 0,
      })),
    })),
  };
}

// data: pcpos-data.js · tossData: toss-data.js(주문·방 상태 저장소를 그대로 씀) · stores: getAccount
// onSettled(storeId, room, order): 방 정산 뒤(손님 폰 세션 닫기) · onMenuApplied: 쓰지 않음
function createPcposRoutes({ data, tossData, stores, httpError, now = () => Date.now(), onSettled = null }) {
  const td = tossData;

  // ── 이 서버 인스턴스 메모리 (여러 인스턴스면 각자 — 틀려도 우편함이 바로잡음) ──
  const failCache = new Map(); // 틀린 열쇠 → 60초간 같은 실패(설정 문서를 다시 안 읽음)
  const authCache = new Map(); // `${매장}:${기기}:${sha(token)}` → { auth, at }
  const featCache = new Map(); // 매장 → { on, at }
  const hoursCache = new Map(); // 매장 → { v, at }
  const states = new Map(); // 매장 → { pending, checkedAt, mail, lastQv, snap }
  const seenAt = new Map(); // `${매장}:${기기}` → ms
  const stateOf = (s) => {
    if (!states.has(s)) states.set(s, { pending: false, gen: 0, checkedAt: 0, mail: null, lastQv: null, snap: null });
    return states.get(s);
  };

  const mark = (s) => { const st = stateOf(s); st.pending = true; st.gen++; };

  async function featureOn(storeId, { fresh = false } = {}) {
    const hit = featCache.get(storeId);
    if (!fresh && hit && now() - hit.at < AUTH_CACHE_MS) return hit.on;
    const account = await stores.getAccount(storeId);
    const on = !!(account && account.features && account.features.pcPos === true);
    featCache.set(storeId, { on, at: now() });
    return on;
  }

  async function hoursOf(storeId) {
    const hit = hoursCache.get(storeId);
    if (hit && now() - hit.at < HOURS_CACHE_MS) return hit.v;
    const v = await td.getStoreHours(storeId).catch(() => null);
    hoursCache.set(storeId, { v, at: now() });
    return v;
  }
  async function pollMsFor(storeId) {
    return isOpenAt(await hoursOf(storeId), now(), 30) === false ? POLL_CLOSED_MS : POLL_OPEN_MS;
  }

  function ids(body) {
    const storeId = String(body.storeId || '');
    const deviceId = String(body.deviceId || '');
    if (!STORE_RE.test(storeId) || !DEVICE_RE.test(deviceId)) throw httpError(400, 'INVALID_PCPOS', '매장·포스 기기 정보가 없어요.');
    return { storeId, deviceId };
  }

  // 기기 열쇠 확인 — fresh면 기억을 안 쓰고 읽음(알림 중복 제거용 번호를 최신으로 보려고). dev는 fresh일 때만 믿음
  async function auth(body, { fresh = false } = {}) {
    const { storeId, deviceId } = ids(body);
    const token = String(body.token || '').slice(0, 100);
    const key = `${storeId}:${deviceId}:${sha(token)}`;
    const hit = authCache.get(key);
    if (!fresh && hit && now() - hit.at < AUTH_CACHE_MS) return hit.auth;
    const bad = failCache.get(key);
    if (bad && now() - bad < FAIL_CACHE_MS) throw httpError(403, 'PCPOS_NOT_APPROVED', '운영자 승인 전이거나 연동이 꺼진 포스 기기예요.');
    const cfg = await data.getConfig(storeId);
    const dev = cfg && cfg.devices ? cfg.devices[deviceId] : null;
    const keyOk = !!(dev && token && dev.tokenHash && dev.tokenHash === sha(token));
    const approved = keyOk && dev.approved === true && (await featureOn(storeId));
    const result = { storeId, deviceId, approved, dev: fresh ? dev : null };
    if (!approved) {
      if (failCache.size > 500) failCache.clear();
      failCache.set(key, now());
    }
    if (!approved) throw httpError(403, 'PCPOS_NOT_APPROVED', '운영자 승인 전이거나 연동이 꺼진 포스 기기예요.');
    authCache.set(key, { auth: result, at: now() });
    return result;
  }

  async function markSeen(storeId, deviceId, version) {
    const k = `${storeId}:${deviceId}`;
    if (now() - (seenAt.get(k) || 0) < SEEN_WRITE_MS) return;
    seenAt.set(k, now());
    await data.setDevice(storeId, deviceId, { lastSeenAt: new Date(now()).toISOString(), ...(version ? { version } : {}) }).catch(() => {});
  }

  // ── hello ──
  async function hello(body, ctx) {
    const storeId = String(body.storeId || '');
    if (!STORE_RE.test(storeId)) throw httpError(400, 'INVALID_PCPOS', '매장 아이디를 확인해 주세요.');
    ctx.rate(`pcpos-hello:${storeId}`, 30, 10 * 60 * 1000, 'PC 포스 신호');
    const version = cleanText(body.version, 20);
    const code = cleanText(body.code, 20).toUpperCase().replace(/[^A-Z0-9]/g, '');
    if (code) {
      ctx.rate('pcpos-code', 60, 10 * 60 * 1000, 'PC 포스 연결 코드');
      const cfg = await data.getConfig(storeId);
      const h = sha(`pcpos-code:${storeId}:${code}`);
      const entry = Object.entries((cfg && cfg.devices) || {}).find(([, d]) => d && d.codeHash === h);
      if (!entry || !(Number(entry[1].codeExpiresAtMs) > now())) {
        throw httpError(403, 'PCPOS_BAD_CODE', '연결 코드가 맞지 않거나 시간(30분)이 지났어요. 운영자에게 새 코드를 받아 주세요.');
      }
      if (!(await featureOn(storeId, { fresh: true }))) throw httpError(403, 'PCPOS_OFF', '이 매장은 PC 포스 연동이 꺼져 있어요.');
      const token = crypto.randomBytes(24).toString('hex');
      const at = new Date(now()).toISOString();
      await data.setDevice(storeId, entry[0], {
        tokenHash: sha(token), approved: true, codeHash: null, codeExpiresAtMs: null, linkedAt: at, lastSeenAt: at, version,
        ...(cleanText(body.name, 40) ? { reportedName: cleanText(body.name, 40) } : {}),
      });
      authCache.clear(); failCache.clear();
      console.log(`[PC포스] ${storeId} 기기 ${entry[0]}(${entry[1].name || ''}) 코드로 연결 v${version || '?'}`);
      return { ok: true, approved: true, deviceId: entry[0], token, storeId, pollMs: await pollMsFor(storeId), at };
    }
    try {
      const a = await auth(body);
      await markSeen(a.storeId, a.deviceId, version);
      return { ok: true, approved: true, storeId, pollMs: await pollMsFor(storeId), at: new Date(now()).toISOString() };
    } catch (e) {
      if (e && e.code === 'PCPOS_NOT_APPROVED') {
        return { ok: true, approved: false, pollMs: POLL_IDLE_MS, problem: '승인 전이거나 연동이 꺼졌거나 열쇠가 맞지 않아요 — 운영자에게 확인해 주세요.' };
      }
      throw e;
    }
  }

  // ── 메뉴 스냅샷 ──
  async function snapshotFor(storeId, st, rev, haveRev) {
    if (haveRev === rev) return null; // 포스가 이미 같은 판을 가짐
    if (st.snap && st.snap.rev === rev) return st.snap;
    if (st.snap && now() - st.snap.builtAt < MENU_BUILD_MIN_MS) return haveRev === st.snap.rev ? null : st.snap;
    const parts = await data.readMenuParts(storeId);
    const menus = parts.menus.map((m) => snapshotMenu(m.id, m)).filter(Boolean);
    st.snap = { rev, menus, builtAt: now() };
    return st.snap;
  }

  // ── poll ──
  async function poll(body, ctx) {
    const { storeId, deviceId } = await auth(body);
    ctx.rate(`pcpos-poll:${storeId}:${deviceId}`, 60, 60 * 1000, 'PC 포스 주문 확인');
    const nowMs = now();
    const pollMs = await pollMsFor(storeId);
    const out = { orders: [], pollMs };
    const st = stateOf(storeId);
    const every = pollMs === POLL_CLOSED_MS ? MAIL_CLOSED_MS : MAIL_CHECK_MS;
    let mailRead = false;
    if (st.pending || !st.mail || nowMs - st.checkedAt >= every) {
      st.mail = await data.getMail(storeId);
      st.checkedAt = nowMs;
      mailRead = true;
    }
    // 주문: 우편함 번호가 바뀌었거나 이 서버로 새 주문이 들어왔거나 아직 답 없는 주문이 있을 때만 목록을 읽음
    const qvChanged = mailRead && st.lastQv !== st.mail.qv;
    if (qvChanged || st.pending) {
      st.lastQv = st.mail.qv;
      const gen = st.gen;
      const listed = await td.listPluginOrders(storeId);
      // 답 없는 주문이 남았으면 다음 확인 때도 조회, 없으면 표시 지움 — 조회하는 사이 새 주문 표시가 켜졌으면(gen 바뀜) 안 지움
      if (listed.length) st.pending = true;
      else if (st.gen === gen) st.pending = false;
      const waiting = listed
        .filter((o) => {
          const t = o.tossPos || {};
          return t.mode === 'pcpos' && (t.state === 'queued' || (t.state === 'claimed' && nowMs - (Number(t.claimedAtMs) || 0) > CLAIM_TIMEOUT_MS));
        })
        .sort((a, b) => String((a.tossPos || {}).queuedAt || '').localeCompare(String((b.tossPos || {}).queuedAt || '')))
        .slice(0, MAX_ORDERS_PER_POLL);
      for (const o of waiting) {
        const order = await td.claimPluginOrder(storeId, o.id, deviceId, nowMs);
        if (!order) continue;
        if (!Array.isArray(order.lines) || !order.lines.length) {
          await td.setOrderToss(storeId, o.id, {
            state: 'failed', mode: 'pcpos', failedAt: new Date(nowMs).toISOString(), code: 'NO_LINES',
            error: '포스로 보낼 주문 줄이 없어요(시간 요금 등) — 포스에 직접 입력해 주세요.', claimedBy: undefined, claimedAtMs: undefined,
          }, { countAttempt: true });
          continue;
        }
        out.orders.push(padOrderOf(storeId, o.id, order));
      }
    }
    // 메뉴: 포스가 가진 판(menuRev)과 우편함의 판이 다를 때만
    const rev = st.mail.menuRev;
    const snap = await snapshotFor(storeId, st, rev, num(body.menuRev));
    if (snap) {
      out.menuRev = snap.rev;
      out.full = true;
      out.menus = snap.menus;
    }
    return out;
  }

  // ── 방·주문 상태 반영 ──
  async function trackOpen(storeId, order, orderId, nowIso) {
    const room = roomOf(order);
    if (room == null) return;
    try {
      await td.openRoomOrder(storeId, room, orderId, cycleEntry(orderId, order, nowIso));
    } catch (e) {
      console.error('[PC포스] 방 결제 목록', storeId, orderId, e);
    }
  }

  async function applyAck(storeId, a, nowIso) {
    const key = parseOrderKey(a && a.orderKey);
    if (!key || key.storeId !== storeId) return { skipped: true };
    const order = await td.getOrder(storeId, key.orderId);
    if (!order) return { skipped: true };
    const t = order.tossPos || {};
    if (t.mode !== 'pcpos') return { skipped: true }; // 다른 연동(토스)으로 보낸 주문은 안 건드림
    if (t.state === 'sent' || t.state === 'dismissed') return { already: true };
    if (a.ok === true) {
      const posOrderId = cleanText(a.posOrderId, 60);
      if (!posOrderId) throw httpError(400, 'NO_POS_ORDER', '포스 주문 ID가 없어요.');
      const warnings = (Array.isArray(a.mismatches) ? a.mismatches : []).slice(0, 10)
        .map((m) => `가격이 달라요: ${cleanText(m && m.name, 40)} 패드 ${num(m && m.padPrice)}원 / 포스 ${num(m && m.posPrice)}원`);
      const patch = {
        state: 'sent', mode: 'pcpos', posOrderId, sentAt: nowIso, tableId: cleanText(a.tableId, 60) || undefined,
        tableTitle: cleanText(a.tableName, 40), appended: a.appended === true, warnings, claimedAtMs: undefined,
        ...(num(a.posAmount) != null ? { posAmount: num(a.posAmount) } : {}),
      };
      await td.setOrderToss(storeId, key.orderId, patch, { countAttempt: true });
      await trackOpen(storeId, order, key.orderId, nowIso);
      return { ok: true };
    }
    await td.setOrderToss(storeId, key.orderId, {
      state: 'failed', mode: 'pcpos', failedAt: nowIso, code: cleanText(a.code, 40) || 'PCPOS_FAILED',
      error: cleanText(a.error, 200) || '포스에 주문을 넣지 못했어요.', claimedBy: undefined, claimedAtMs: undefined,
    }, { countAttempt: true });
    return { ok: true, failed: true };
  }

  async function ack(body, ctx) {
    const { storeId, deviceId } = await auth(body);
    ctx.rate(`pcpos-ack:${storeId}`, 120, 60 * 1000, 'PC 포스 접수 결과');
    const nowIso = new Date(now()).toISOString();
    const list = (Array.isArray(body.acks) ? body.acks : []).slice(0, 20);
    let done = 0;
    for (const a of list) {
      if (!a || typeof a !== 'object') continue;
      try {
        await applyAck(storeId, a, nowIso);
        done++;
      } catch (e) {
        console.error('[PC포스] 접수 결과 처리 실패', storeId, a.orderKey, e); // 한 건이 틀려도 나머지는 처리
      }
    }
    mark(storeId); // 답을 받았으니 다음 확인 때 남은 주문이 있나 한 번 더
    return { ok: true, done, deviceId };
  }

  // padOrders [{ orderKey, state }] → [{ id, state }] (이 매장 것만)
  function padEntries(storeId, payload) {
    return (Array.isArray(payload && payload.padOrders) ? payload.padOrders : []).slice(0, 50).map((p) => {
      const k = parseOrderKey(p && p.orderKey);
      return k && k.storeId === storeId ? { id: k.orderId, state: p.state === 'cancelled' ? 'cancelled' : 'active' } : null;
    }).filter(Boolean);
  }

  async function loadOrders(storeId, entries) {
    const out = [];
    for (const e of entries) {
      const order = await td.getOrder(storeId, e.id);
      if (order && (order.tossPos || {}).mode === 'pcpos') out.push({ ...e, order });
    }
    return out;
  }

  async function setPosState(storeId, o, state, nowIso, reason = '') {
    const t = o.order.tossPos || {};
    if (t.posState === state) return false;
    if (t.posState === 'CANCELLED' && t.posReason) return false; // 줄을 지워 이미 취소한 주문
    await td.setOrderToss(storeId, o.id, { posState: state, posStateAt: nowIso, ...(reason ? { posReason: reason } : {}) });
    const room = roomOf(o.order);
    if (!TERMINAL.has(state) || room == null) return false;
    const r = await td.closeRoomOrder(storeId, room, o.id, { paid: state === 'COMPLETED', atIso: nowIso });
    if (r && r.settled === true) {
      try {
        const n = await td.completeRoomOrders(storeId, room, nowIso);
        if (n) console.log(`[PC포스] ${storeId} ${room}번 방 정산 — 서빙 안 한 주문 ${n}건 완료로`);
      } catch (e) {
        console.error('[PC포스] 정산 뒤 주문 완료 실패', storeId, room, e);
      }
      if (onSettled) Promise.resolve().then(() => onSettled(storeId, room, o.order)).catch((e) => console.warn('[PC포스] 손님 폰 세션 닫기 실패', storeId, room, e && e.message));
    }
    return true;
  }

  // 옮기기·합석 — 새 테이블 이름의 방으로 (같은 방이면 아무것도 안 함)
  async function moveRooms(storeId, orders, tableName, posOrderId, nowIso, kind) {
    const toRoom = roomFromTableTitle(tableName);
    const byRoom = new Map();
    for (const o of orders) {
      await td.setOrderToss(storeId, o.id, { posOrderId: String(posOrderId), tableTitle: cleanText(tableName, 40), ...(kind === 'merged' ? { mergedAt: nowIso } : { movedAt: nowIso }) });
      const r = roomOf(o.order);
      if (r == null || toRoom == null || r === toRoom) continue;
      byRoom.set(r, [...(byRoom.get(r) || []), o.id]);
    }
    for (const [fromRoom, moveIds] of byRoom) await td.moveWholeRoom(storeId, fromRoom, toRoom, nowIso, moveIds);
    return toRoom;
  }

  async function handleEvent(storeId, ev, nowIso) {
    const p = ev.payload && typeof ev.payload === 'object' ? ev.payload : {};
    switch (ev.type) {
      case 'pad.ack':
        await applyAck(storeId, p, nowIso);
        return;
      case 'line.voided': {
        const gone = await loadOrders(storeId, padEntries(storeId, p).filter((e) => e.state === 'cancelled'));
        for (const o of gone) await setPosState(storeId, o, 'CANCELLED', nowIso, LINES_GONE);
        return;
      }
      case 'order.cancelled': {
        for (const o of await loadOrders(storeId, padEntries(storeId, p))) await setPosState(storeId, o, 'CANCELLED', nowIso);
        return;
      }
      case 'order.closed': {
        // 다 결제돼 닫힌 것만 '결제 완료'. 남은 금액이 있으면(결제 없이 닫음) 취소로 — 토스 연동과 같은 규칙
        const state = Number(p.remaining) > 0 ? 'CANCELLED' : 'COMPLETED';
        for (const o of await loadOrders(storeId, padEntries(storeId, p).filter((e) => e.state === 'active'))) await setPosState(storeId, o, state, nowIso);
        return;
      }
      case 'payment.updated':
      case 'payment.cancelled': {
        const live = await loadOrders(storeId, padEntries(storeId, p).filter((e) => e.state === 'active'));
        const paid = Math.max(0, Number(p.paid) || 0);
        const unpaid = Math.max(0, Number(p.remaining) || 0);
        for (const room of [...new Set(live.map((o) => roomOf(o.order)).filter((r) => r != null))]) {
          if (paid > 0 && unpaid > 0) await td.setRoomPayment(storeId, room, { paid, unpaid, posOrderId: String(p.orderId || ''), at: nowIso });
          else if (paid === 0) await td.setRoomPayment(storeId, room, null);
        }
        return;
      }
      case 'order.moved':
      case 'order.merged': {
        const live = await loadOrders(storeId, padEntries(storeId, p).filter((e) => e.state === 'active'));
        if (live.length) await moveRooms(storeId, live, p.tableName, p.orderId, nowIso, ev.type === 'order.merged' ? 'merged' : 'moved');
        return;
      }
      case 'menu.changed': {
        const want = (Array.isArray(p.godoriMenuIds) ? p.godoriMenuIds : []).map(String).filter((x) => ID_RE.test(x)).slice(0, 20);
        if (!want.length) return;
        const fields = { posSoldOut: p.soldOut === true || p.active === false ? true : null };
        if (Number.isInteger(p.price) && p.price >= 0) fields.price = p.price;
        await data.applyMenuChanges(storeId, want.map((id) => ({ id, fields })));
        return;
      }
      case 'day.settled': {
        const day = cleanText(p.salesDay, 10);
        if (!/^\d{4}-\d{2}-\d{2}$/.test(day)) return;
        const methods = {};
        if (p.methods && typeof p.methods === 'object') {
          for (const [k, v] of Object.entries(p.methods).slice(0, 10)) methods[cleanText(k, 20)] = num(v) || 0;
        }
        await data.saveDay(storeId, day, {
          salesDay: day, net: num(p.net) || 0, gross: num(p.gross) || 0, refunds: num(p.refunds) || 0, discountTotal: num(p.discountTotal) || 0,
          orderCount: num(p.orderCount) || 0, methods, expectedCash: num(p.expectedCash), countedCash: num(p.countedCash), diff: num(p.diff),
          ...(p.settleId ? { settleId: cleanText(p.settleId, 60) } : {}), at: nowIso,
        });
        return;
      }
      default:
        return; // 모르는 알림은 받은 것으로만 셈(다음 번호로 넘어감)
    }
  }

  async function event(body, ctx) {
    const { storeId, deviceId, dev } = await auth(body, { fresh: true });
    ctx.rate(`pcpos-event:${storeId}`, 120, 60 * 1000, 'PC 포스 알림');
    const streamId = cleanText(body.streamId, 40);
    if (!streamId) throw httpError(400, 'NO_STREAM', '알림 묶음 번호(streamId)가 없어요.');
    const prev = dev && dev.stream && dev.stream.id === streamId ? Number(dev.stream.seq) || 0 : 0; // 다른 포스 DB면 처음부터
    const list = (Array.isArray(body.events) ? body.events : [])
      .filter((e) => e && Number.isInteger(e.seq) && e.seq > prev && typeof e.type === 'string')
      .sort((a, b) => a.seq - b.seq).slice(0, 100);
    const nowIso = new Date(now()).toISOString();
    let acked = prev;
    let failed = null;
    for (const ev of list) {
      try {
        await handleEvent(storeId, ev, nowIso);
        acked = ev.seq;
      } catch (e) {
        failed = { seq: ev.seq, type: ev.type, error: String((e && e.message) || e).slice(0, 200) };
        console.error('[PC포스] 알림 처리 실패', storeId, ev.type, ev.seq, e);
        // 잘못된 내용(4xx)은 다시 보내도 똑같이 실패 — 건너뛰어 뒤 알림이 막히지 않게. 일시 오류(그 외)만 이 번호 앞까지만 '받음' → 포스가 다시 보냄
        if (e && Number.isInteger(e.status) && e.status >= 400 && e.status < 500) { acked = ev.seq; continue; }
        break;
      }
    }
    if (acked !== prev || !(dev && dev.stream && dev.stream.id === streamId)) {
      await data.setDevice(storeId, deviceId, { stream: { id: streamId, seq: acked }, lastSeenAt: nowIso });
      authCache.clear(); failCache.clear();
    }
    return { ok: true, ackedSeq: acked, ...(failed ? { failed } : {}) };
  }

  // ── 주문 보내기 (패드·손님 폰 주문을 만든 뒤 index.js에서 부름) ──
  // pcPos가 꺼진 매장은 fallback(토스 연동 sendOrder)을 그대로 — 스위치 확인은 5분 기억이라 토스 매장 읽기 +0~1/5분
  async function sendOrder(user, orderId, fallback) {
    if (!(await featureOn(user.store))) return fallback();
    const order = await td.getOrder(user.store, orderId);
    if (!order) throw httpError(404, 'NO_ORDER', '없는 주문이에요.');
    if (user.pad === true && order.room !== `#${Number(user.room)}`) throw httpError(403, 'FORBIDDEN', '이 방의 주문이 아니에요.');
    const t = order.tossPos || {};
    if (['sent', 'queued', 'claimed'].includes(t.state)) return { ok: true, already: true, tossPos: t };
    if (t.state === 'dismissed') return { ok: false, already: true, tossPos: t };
    const nowIso = new Date(now()).toISOString();
    if (!Array.isArray(order.lines) || !order.lines.length) {
      const patch = { state: 'failed', mode: 'pcpos', failedAt: nowIso, code: 'NO_LINES', error: '포스로 보낼 주문 줄이 없어요 — 포스에 직접 입력해 주세요.' };
      await td.setOrderToss(user.store, orderId, patch, { countAttempt: true });
      return { ok: false, tossPos: patch };
    }
    const patch = { state: 'queued', mode: 'pcpos', queuedAt: nowIso, code: undefined, error: undefined, failedAt: undefined, claimedBy: undefined, claimedAtMs: undefined };
    await td.setOrderToss(user.store, orderId, patch);
    mark(user.store); // 이 서버로 오는 다음 확인 때 바로 조회
    await data.bumpQv(user.store).catch((e) => console.warn('[PC포스] 우편함 갱신 실패', user.store, e && e.message)); // 다른 서버 인스턴스를 위해
    return { ok: true, queued: true, tossPos: patch };
  }

  // 메뉴 문서가 바뀔 때(index.js 트리거) — 켜진 매장만 우편함 번호를 올림
  async function onMenuWritten(storeId) {
    if (!(await featureOn(storeId))) return false;
    await data.bumpMenuRev(storeId);
    return true;
  }

  // ── 운영자 ──
  const opsOf = (cfg, devices) => Object.entries(devices || {}).map(([id, d]) => ({
    id, name: d.name || '', approved: d.approved === true, hasKey: !!d.tokenHash, codePending: !!d.codeHash && Number(d.codeExpiresAtMs) > now(),
    createdAt: d.createdAt || null, lastSeenAt: d.lastSeenAt || null, version: d.version || '',
    ...(d.stream ? { lastSeq: Number(d.stream.seq) || 0 } : {}),
  }));

  async function opsRoute(req, path) {
    const body = req.body && typeof req.body === 'object' ? req.body : {};
    const { cleanStoreId } = require('./stores');
    if (path === '/api/ops/pcpos/status' && req.method === 'GET') {
      const storeId = cleanStoreId((req.query || {}).storeId);
      const account = await stores.getAccount(storeId);
      const cfg = await data.getConfig(storeId);
      const tossCfg = await td.getConfig(storeId);
      return { storeId, pcPos: !!(account && account.features && account.features.pcPos === true), tossLinked: !!(tossCfg && tossCfg.merchantId), devices: opsOf(cfg, cfg && cfg.devices) };
    }
    if (path === '/api/ops/pcpos/device' && req.method === 'POST') {
      const storeId = cleanStoreId(body.storeId);
      if (!(await featureOn(storeId, { fresh: true }))) throw httpError(409, 'PCPOS_OFF', '먼저 이 매장의 PC 포스 연동 스위치를 켜 주세요.');
      const name = cleanText(body.name, 40) || 'PC 포스';
      const deviceId = crypto.randomBytes(8).toString('hex');
      let code = '';
      for (const b of crypto.randomBytes(8)) code += CODE_CHARS[b % CODE_CHARS.length];
      const expiresAtMs = now() + CODE_TTL_MS;
      await data.setDevice(storeId, deviceId, { name, approved: false, codeHash: sha(`pcpos-code:${storeId}:${code}`), codeExpiresAtMs: expiresAtMs, createdAt: new Date(now()).toISOString() });
      return { ok: true, storeId, deviceId, code, expiresAtMs };
    }
    if (path === '/api/ops/pcpos/device-approve' && req.method === 'POST') {
      const { storeId, deviceId } = ids({ storeId: cleanStoreId(body.storeId), deviceId: body.deviceId });
      if (typeof body.approved !== 'boolean') throw httpError(400, 'INVALID', 'approved는 true/false예요.');
      const cfg = await data.getConfig(storeId);
      if (!cfg || !cfg.devices || !cfg.devices[deviceId]) throw httpError(404, 'NO_DEVICE', '없는 기기예요.');
      await data.setDevice(storeId, deviceId, { approved: body.approved });
      authCache.clear(); failCache.clear();
      return { ok: true };
    }
    if (path === '/api/ops/pcpos/device-remove' && req.method === 'POST') {
      const { storeId, deviceId } = ids({ storeId: cleanStoreId(body.storeId), deviceId: body.deviceId });
      await data.setDevice(storeId, deviceId, null);
      authCache.clear(); failCache.clear();
      return { ok: true };
    }
    throw httpError(404, 'NOT_FOUND', '없는 주소예요.');
  }

  async function route(req, path, ctx) {
    const body = req.body && typeof req.body === 'object' ? req.body : {};
    if (ctx.ip) ctx.rate(`pcpos-ip:${ctx.ip}`, 600, 60 * 1000, 'PC 포스 요청'); // 열쇠 확인 전 — 같은 IP가 설정 문서를 마구 읽게 하지 못하도록
    if (req.method === 'POST') {
      if (path === '/api/pcpos/hello') return hello(body, ctx);
      if (path === '/api/pcpos/poll') return poll(body, ctx);
      if (path === '/api/pcpos/ack') return ack(body, ctx);
      if (path === '/api/pcpos/event') return event(body, ctx);
    }
    throw httpError(404, 'NOT_FOUND', '없는 주소예요.');
  }

  // 운영자가 pcPos 스위치를 바꿀 때(app.js) — 켜면 토스 연결이 있는지 보고, 앱의 '포스 연동 매장' 표시(tossPos)도 같이 맞춤. fields를 고쳐서 돌려줌
  async function beforeFeatureChange(storeId, fields) {
    if (!Object.prototype.hasOwnProperty.call(fields, 'pcPos')) return fields;
    featCache.delete(storeId);
    authCache.clear(); failCache.clear();
    if (fields.pcPos === true) {
      const tossCfg = await td.getConfig(storeId);
      if (tossCfg && tossCfg.merchantId) throw httpError(409, 'TOSS_LINKED', '이 매장은 토스 POS에 연결돼 있어요. 한 매장에는 포스 하나만 연결할 수 있어요 — 먼저 운영자 페이지에서 토스 연결을 해제해 주세요.');
      return { ...fields, tossPos: true };
    }
    const account = await stores.getAccount(storeId);
    if (account && account.features && account.features.pcPos === true) return { ...fields, tossPos: false };
    return fields;
  }

  // 토스 연결을 만들려 할 때(toss-routes opsRoute) — pcPos가 켜져 있으면 거절 메시지
  async function blockToss(storeId) {
    const account = await stores.getAccount(storeId);
    return account && account.features && account.features.pcPos === true
      ? '이 매장은 PC 포스 연동이 켜져 있어요. 한 매장에는 포스 하나만 연결할 수 있어요 — 먼저 PC 포스 연동 스위치를 꺼 주세요.'
      : null;
  }

  return { route, opsRoute, sendOrder, onMenuWritten, beforeFeatureChange, blockToss, clearCache: () => { authCache.clear(); failCache.clear(); featCache.clear(); states.clear(); } };
}

module.exports = { createPcposRoutes, snapshotMenu, padOrderOf, roomFromTableTitle, POLL_OPEN_MS, POLL_CLOSED_MS, MAIL_CHECK_MS };

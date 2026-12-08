'use strict';
// 239차: 재고 '지금 수량' + 재고 부족 신고 (claude/매장패드-업그레이드-계획.md 4단계)
//   수량은 모두 이 서버를 거쳐 바뀜 — 적정 재고 아래로 떨어진 순간 사장님 폰 알림(owner-push.js notifyOwner)까지 한 번에
//
//   POST /api/stock/qty     (매장용 패드·관리자 웹 = 관리자 토큰 / 재고 앱 직원·사장님 = stock 토큰)
//        { changes: [{ itemId, mode: 'set'|'add', value }], source: 'pad'|'phone'|'web'|'task'|'count', by?, note?, countId? }
//        → { ok, items: [{ id, before, after }], alerted }
//        항목마다 qty·qtyAt·qtyBy를 쓰고, 요청 하나 = 기록 하나(stockLogs { source, reason, by, note, countId?, at, changes[] })
//        + 품목마다 입출고 기록 stock_items/{id}/history { at, delta, before, after, reason, source, by, note } — 토스 재고관리처럼 품목 상세에 표로
//        reason(조정 사유): in 입고 · use 사용 · waste 폐기 · count 재고 조사 · fix 수량 수정 · task 업무 · etc 기타
//        알림: 사장님이 '부족 알림'을 켠 품목(alertOn)이 적정 재고(minQty)보다 적어지면 — 같은 품목은 하루에 한 번(lowAlertDay)
//   POST /api/stock/report  { itemId?, text?, by? } → { ok, id, pushed }  직원이 직접 누른 [재고 부족] — ★품목과 상관없이 항상 알림
//        stockReports { itemId?, name, text, by, from, at, status: 'open'|'done' }
//
// 비용: 수량 바꾸기 1번 = 읽기(매장 계정 1 + 바뀐 품목 수) + 쓰기(품목 수 + 기록 1). 알림은 FCM(무료)
//
// 292차: 패드 주문 → 재고 자동 차감
//   메뉴 문서 stockUse = [{ item: 재고 품목 ID, qty: 1, when?: { group: '옵션 그룹', name: '선택지' } }]
//     (관리자 웹 '재고관리 > 메뉴 연결'. when이 있으면 손님이 그 선택지를 골랐을 때만)
//   매장 스위치 settings/stockConfig.orderDeduct = true 이고 재고관리를 쓰는 매장만. 주문을 만든 바로 뒤 서버가(orders.js onCreated)
//   트랜잭션으로 뺌 — 지금 수량을 모르는 품목(qty 없음)은 안 뺌, 0 아래로는 안 내려감.
//   기록: stockLogs { source:'order', reason:'order', orderId, room, note:'주문 #3 · 아메리카노 x2', changes[] } + 품목 history
//   POST /api/stock/undo-order { logId } (관리자 웹·사장님 — 매장 패드는 안 됨) → 그 주문이 뺀 만큼 다시 더함(한 번만), 원래 기록에 undoneAt
//   빼다가 실패해도 주문은 그대로 들어감(영업이 먼저).
//   비용(주문 1건, 연결 품목 k개): 읽기 k(+ 스위치·매장 계정은 1분 기억) · 쓰기 2k+1

const MAX_CHANGES = 500;
const MAX_VALUE = 1_000_000;
const SOURCES = ['pad', 'phone', 'web', 'task', 'count'];
const REASONS = ['in', 'use', 'waste', 'count', 'fix', 'task', 'etc'];
// 292차: 서버만 쓰는 사유 — 재고 앱이 보내는 /api/stock/qty 에선 못 고름(주문인 척 못 하게)
const ORDER_SOURCE = 'order';
const ORDER_REASON = 'order';
const UNDO_REASON = 'undo';
const CONFIG_CACHE_MS = 60 * 1000;

const round3 = (n) => Math.round(n * 1000) / 1000;
const same = (a, b) => String(a == null ? '' : a).trim() === String(b == null ? '' : b).trim();

// 292차: 주문 줄(lines) + 메뉴 문서들 → 뺄 재고 [{ itemId, value(음수) }] (품목마다 합침)
//   when = { group, name } — 그 줄에서 손님이 그 선택지를 골랐을 때만(group이 비면 이름만 봄)
function orderStockChanges(lines, menus) {
  const total = new Map();
  for (const line of Array.isArray(lines) ? lines : []) {
    const menu = menus && menus.get ? menus.get(line.menuId) : null;
    const uses = menu && Array.isArray(menu.stockUse) ? menu.stockUse : [];
    const qty = Number.isInteger(line.quantity) && line.quantity > 0 ? line.quantity : 0;
    const opts = Array.isArray(line.options) ? line.options : [];
    for (const u of uses) {
      if (!u || typeof u.item !== 'string' || !u.item || u.item.includes('/')) continue;
      const per = Number(u.qty);
      if (!Number.isFinite(per) || per <= 0 || per > 1000) continue;
      const w = u.when && typeof u.when === 'object' ? u.when : null;
      if (w && w.name && !opts.some((o) => o && same(o.name, w.name) && (!w.group || same(o.group, w.group)))) continue;
      total.set(u.item, (total.get(u.item) || 0) + per * qty);
    }
  }
  return [...total].filter(([, v]) => v > 0).map(([itemId, v]) => ({ itemId, value: -round3(v) }));
}

// '주문 #3 · 아메리카노 x2, 콜라 x1' (100자까지)
function orderNote(doc) {
  const names = (Array.isArray(doc && doc.lines) ? doc.lines : []).map((l) => `${l.name} x${l.quantity}`).join(', ');
  return `주문 ${doc && doc.room ? doc.room : ''} · ${names}`.slice(0, 100);
}
const str = (v, max) => (typeof v === 'string' ? v.trim().slice(0, max) : '');

function seoulDay(ms) {
  return new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Seoul' }).format(new Date(ms));
}

function numText(n) {
  return Number.isInteger(n) ? String(n) : String(Math.round(n * 100) / 100);
}

// 누가 바꿨는지 — 이름을 안 보냈으면 토큰으로
//   247차: 직원 개인 아이디로 로그인했으면 보낸 이름은 무시하고 명단 이름 그대로 (다른 사람 이름으로 못 남김)
function whoOf(user, given, staffName = '') {
  if (staffName) return staffName.slice(0, 20);
  const by = str(given, 20);
  if (by) return by;
  const uid = String(user.uid || '');
  if (uid.startsWith('admin-pad.')) return '매장 패드';
  if (uid.startsWith('admin-web.')) return '관리자 웹';
  if (uid.startsWith('stock-owner.')) return '사장님';
  if (user.stock === true) return '직원';
  return '';
}

function createStockLiveRoutes({ data, notify = async () => 0, httpError, now = () => Date.now(), features = null }) {
  // 292차: 부족 알림 — 사장님이 고른 품목만, 하루 한 번 (수량 바꾸기·주문 차감·되돌리기가 같이 씀)
  async function alertLow(storeId, results, at) {
    const day = seoulDay(at);
    const low = results.filter((r) => r.alertOn === true && typeof r.minQty === 'number'
      && r.after < r.minQty && r.lowAlertDay !== day);
    if (!low.length) return 0;
    await data.markLow(storeId, low.map((r) => r.id), day);
    const line = (r) => `${r.name} ${numText(r.after)}${r.unit} 남음 (적정 ${numText(r.minQty)}${r.unit})`;
    await notify(storeId, low.length === 1
      ? { title: `재고 부족: ${low[0].name}`, body: line(low[0]), data: { kind: 'stockLow' } }
      : { title: `재고 부족 ${low.length}개`, body: low.slice(0, 6).map(line).join('\n'), data: { kind: 'stockLow' } });
    return low.length;
  }

  // 292차: 매장이 주문 차감을 켰는지 (재고관리 기능 + settings/stockConfig.orderDeduct) — 1분 기억
  const configCache = new Map(); // storeId → { on, at }
  async function orderDeductOn(storeId) {
    const hit = configCache.get(storeId);
    if (hit && now() - hit.at < CONFIG_CACHE_MS) return hit.on;
    let on = false;
    const f = features ? ((await features(storeId)) || {}) : {};
    const useStock = typeof f.useStock === 'boolean' ? f.useStock : true;
    if (f.stock === true && useStock) on = ((await data.getStockConfig(storeId)) || {}).orderDeduct === true;
    configCache.set(storeId, { on, at: now() });
    return on;
  }

  // 292차: 주문을 만든 바로 뒤 (orders.js onCreated) — 실패는 부른 쪽이 삼킴
  async function deductOrder(storeId, orderId, doc, menus) {
    if (!(await orderDeductOn(storeId))) return { skipped: 'OFF' };
    const changes = orderStockChanges(doc && doc.lines, menus);
    if (!changes.length) return { skipped: 'NO_LINK' };
    const at = now();
    const results = await data.applyOrderQty(storeId, changes, {
      source: ORDER_SOURCE, reason: ORDER_REASON, by: '패드 주문', note: orderNote(doc), orderId: String(orderId), room: String((doc && doc.room) || ''), at,
    });
    const alerted = await alertLow(storeId, results, at);
    return { ok: true, items: results.map((r) => ({ id: r.id, before: r.before, after: r.after })), alerted };
  }
  async function guard(req, ctx) {
    const user = await ctx.requireStoreUser(req);
    if (user.admin !== true && user.stock !== true) throw httpError(403, 'FORBIDDEN', '재고를 바꿀 수 없는 로그인이에요.');
    // 247차: 예전 직원 공용 로그인(partner = uid stock.{매장})은 끊음 → 개인 아이디로 다시 로그인
    if (user.admin !== true && user.uid === `stock.${user.store}`) {
      throw httpError(403, 'RELOGIN', '직원 아이디가 바뀌었어요. 사장님께 받은 개인 아이디로 다시 로그인해 주세요.');
    }
    const acc = ctx.account ? ((await ctx.account(user.store)) || {}) : null;
    if (acc && user.admin !== true && typeof user.staff === 'string') {
      const me = (acc.staffAccounts || {})[user.staff];
      if (!me || me.active === false) throw httpError(403, 'STAFF_OFF', '사용이 멈춘 아이디예요. 사장님께 물어봐 주세요.');
      user.staffName = String(me.name || '');
    }
    const f = (acc ? acc.features : await ctx.features(user.store)) || {};
    const useStock = typeof f.useStock === 'boolean' ? f.useStock : true;
    if (f.stock !== true || !useStock) throw httpError(403, 'STOCK_OFF', '재고관리를 쓰지 않는 매장이에요.');
    return user;
  }

  async function route(req, path, ctx) {
    if (path === '/api/stock/qty' && req.method === 'POST') {
      const user = await guard(req, ctx);
      ctx.rate(`stock-qty:${user.store}`, 120, 60 * 1000, '재고 수량');
      const body = req.body || {};
      const raw = Array.isArray(body.changes) ? body.changes : [];
      if (!raw.length) throw httpError(400, 'NOTHING', '바꿀 재고가 없어요.');
      if (raw.length > MAX_CHANGES) throw httpError(400, 'TOO_MANY', `한 번에 ${MAX_CHANGES}개까지 바꿀 수 있어요.`);
      const changes = raw.map((c) => {
        const itemId = str(c && c.itemId, 64);
        const mode = c && c.mode === 'add' ? 'add' : 'set';
        const value = Number(c && c.value);
        if (!itemId || itemId.includes('/')) throw httpError(400, 'BAD_ITEM', '어느 품목인지 알 수 없어요.');
        if (!Number.isFinite(value) || Math.abs(value) > MAX_VALUE) throw httpError(400, 'BAD_VALUE', '숫자를 확인해 주세요.');
        if (mode === 'set' && value < 0) throw httpError(400, 'BAD_VALUE', '수량은 0 이상이에요.');
        return { itemId, mode, value };
      });
      const source = SOURCES.includes(body.source) ? body.source : (user.admin === true ? 'pad' : 'phone');
      const reason = REASONS.includes(body.reason) ? body.reason
        : source === 'count' ? 'count' : source === 'task' ? 'task' : 'fix';
      const by = whoOf(user, body.by, user.staffName);
      const at = now();
      const results = await data.applyQty(user.store, changes, {
        source, reason, by, note: str(body.note, 100), countId: str(body.countId, 64), at,
      });
      const alerted = await alertLow(user.store, results, at); // 부족 알림 — 사장님이 고른 품목만, 하루 한 번
      return { ok: true, items: results.map((r) => ({ id: r.id, before: r.before, after: r.after })), alerted };
    }

    // 292차: 주문 차감 되돌리기 — 관리자(웹·매장 패드)·사장님만, 한 번만
    if (path === '/api/stock/undo-order' && req.method === 'POST') {
      const user = await guard(req, ctx);
      // 매장 패드(PIN — 직원도 앎)는 막음: 되돌리면 재고가 늘어나서 (staff.js 직원 관리와 같은 기준)
      const uid = String(user.uid || '');
      if (!(user.admin === true && uid.startsWith('admin-web.')) && !uid.startsWith('stock-owner.')) {
        throw httpError(403, 'FORBIDDEN', '사장님 재고 앱이나 관리자 웹에서만 되돌릴 수 있어요.');
      }
      ctx.rate(`stock-undo:${user.store}`, 30, 60 * 1000, '주문 되돌리기');
      const logId = str((req.body || {}).logId, 64);
      if (!logId || logId.includes('/')) throw httpError(400, 'BAD_LOG', '어느 기록인지 알 수 없어요.');
      const at = now();
      const by = whoOf(user, (req.body || {}).by, user.staffName);
      const r = await data.undoOrderLog(user.store, logId, { by, at, reason: UNDO_REASON });
      if (r.error === 'NO_LOG') throw httpError(404, 'NO_LOG', '없는 기록이에요.');
      if (r.error === 'NOT_ORDER') throw httpError(400, 'NOT_ORDER', '패드 주문으로 뺀 기록만 되돌릴 수 있어요.');
      if (r.error === 'ALREADY') throw httpError(409, 'ALREADY', '이미 되돌린 주문이에요.');
      const alerted = await alertLow(user.store, r.results, at);
      return { ok: true, items: r.results.map((x) => ({ id: x.id, before: x.before, after: x.after })), alerted };
    }

    if (path === '/api/stock/report' && req.method === 'POST') {
      const user = await guard(req, ctx);
      ctx.rate(`stock-report:${user.store}`, 30, 60 * 60 * 1000, '재고 부족 신고');
      const body = req.body || {};
      const itemId = str(body.itemId, 64);
      const text = str(body.text, 100);
      let name = '';
      if (itemId) {
        if (itemId.includes('/')) throw httpError(400, 'BAD_ITEM', '어느 품목인지 알 수 없어요.');
        const item = await data.getItem(user.store, itemId);
        if (!item) throw httpError(404, 'NO_ITEM', '없는 품목이에요.');
        name = String(item.name || '');
      }
      if (!name && !text) throw httpError(400, 'EMPTY', '품목을 고르거나 무엇이 떨어졌는지 써 주세요.');
      const by = whoOf(user, body.by, user.staffName);
      const from = user.admin === true && String(user.uid || '').startsWith('admin-pad.') ? 'pad' : user.admin === true && String(user.uid || '').startsWith('admin-web.') ? 'web' : 'phone';
      const id = await data.addReport(user.store, { itemId: itemId || null, name, text, by, from, at: now(), status: 'open' });
      const what = [name, text].filter(Boolean).join(' — ');
      const pushed = await notify(user.store, {
        title: '재고 부족 신고',
        body: by ? `${what} (${by})` : what,
        data: { kind: 'stockReport', id },
      });
      return { ok: true, id, pushed };
    }
    throw httpError(404, 'NOT_FOUND', '없는 주소예요.');
  }

  return { route, deductOrder };
}

function createFirestoreStockLive(db) {
  const { FieldValue, Timestamp } = require('firebase-admin/firestore');
  const store = (s) => db.collection('stores').doc(s);
  const items = (s) => store(s).collection('stock_items');
  return {
    async getItem(s, id) {
      const d = await items(s).doc(id).get();
      return d.exists ? d.data() : null;
    },
    // 바뀐 품목 결과 [{ id, name, unit, before, after, minQty, alertOn, lowAlertDay }] — 없는 품목은 건너뜀
    async applyQty(s, changes, { source, reason, by, note, countId, at }) {
      const ids = [...new Set(changes.map((c) => c.itemId))];
      const docs = await db.getAll(...ids.map((id) => items(s).doc(id)));
      const cur = new Map();
      for (const d of docs) if (d.exists) cur.set(d.id, d.data());
      const results = [];
      const logChanges = [];
      const after = new Map();
      for (const c of changes) {
        const d = cur.get(c.itemId);
        if (!d) continue;
        const before = after.has(c.itemId) ? after.get(c.itemId) : (typeof d.qty === 'number' ? d.qty : null);
        const next = Math.max(0, c.mode === 'add' ? (before || 0) + c.value : c.value);
        after.set(c.itemId, next);
        logChanges.push({ itemId: c.itemId, name: String(d.name || ''), unit: String(d.unit || ''), mode: c.mode, value: c.value, before, after: next });
      }
      const seen = new Set();
      for (const lc of [...logChanges].reverse()) {
        if (seen.has(lc.itemId)) continue;
        seen.add(lc.itemId);
        const d = cur.get(lc.itemId);
        const first = logChanges.find((x) => x.itemId === lc.itemId);
        results.unshift({
          id: lc.itemId, name: lc.name, unit: lc.unit, before: first.before, after: lc.after,
          minQty: typeof d.minQty === 'number' ? d.minQty : null, alertOn: d.alertOn === true, lowAlertDay: d.lowAlertDay || '',
        });
      }
      if (!results.length) return results;
      const ts = Timestamp.fromMillis(at);
      let batch = db.batch();
      let n = 0;
      for (const r of results) {
        batch.update(items(s).doc(r.id), { qty: r.after, qtyAt: ts, qtyBy: by });
        // 품목 입출고 기록 — 바뀐 게 없으면(같은 숫자) 안 남김
        if (r.before !== r.after) {
          batch.set(items(s).doc(r.id).collection('history').doc(), {
            at: ts, delta: r.after - (r.before || 0), before: r.before, after: r.after, reason, source, by,
            ...(note ? { note } : {}),
          });
          n++;
        }
        if (++n >= 400) {
          await batch.commit();
          batch = db.batch();
          n = 0;
        }
      }
      batch.set(store(s).collection('stockLogs').doc(), {
        source, reason, by, at: ts, changes: logChanges,
        ...(note ? { note } : {}), ...(countId ? { countId } : {}),
      });
      await batch.commit();
      return results;
    },
    // 292차: 매장 스위치 (settings/stockConfig.orderDeduct)
    async getStockConfig(s) {
      const d = await store(s).collection('settings').doc('stockConfig').get();
      return d.exists ? d.data() : null;
    },
    // 292차: 주문 차감 — 트랜잭션(주문 두 건이 동시에 와도 안 꼬이게). 지금 수량을 모르는 품목은 안 뺌, 0 아래로는 안 내려감
    async applyOrderQty(s, changes, meta) {
      const ts = Timestamp.fromMillis(meta.at);
      return db.runTransaction(async (tx) => {
        const refs = changes.map((c) => items(s).doc(c.itemId));
        const docs = await tx.getAll(...refs);
        const results = [];
        const logChanges = [];
        docs.forEach((d, i) => {
          if (!d.exists) return;
          const cur = d.data();
          if (typeof cur.qty !== 'number') return;
          const c = changes[i];
          const before = cur.qty;
          const after = Math.max(0, round3(before + c.value));
          if (after === before) return; // 이미 0개 — 쓸 것 없음
          logChanges.push({ itemId: c.itemId, name: String(cur.name || ''), unit: String(cur.unit || ''), mode: 'add', value: c.value, before, after });
          results.push({
            id: c.itemId, name: String(cur.name || ''), unit: String(cur.unit || ''), before, after,
            minQty: typeof cur.minQty === 'number' ? cur.minQty : null, alertOn: cur.alertOn === true, lowAlertDay: cur.lowAlertDay || '',
          });
        });
        if (!results.length) return results;
        for (const r of results) {
          tx.update(items(s).doc(r.id), { qty: r.after, qtyAt: ts, qtyBy: meta.by });
          if (r.before !== r.after) {
            tx.set(items(s).doc(r.id).collection('history').doc(), {
              at: ts, delta: round3(r.after - r.before), before: r.before, after: r.after, reason: meta.reason, source: meta.source, by: meta.by, note: meta.note,
            });
          }
        }
        tx.set(store(s).collection('stockLogs').doc(), {
          source: meta.source, reason: meta.reason, by: meta.by, at: ts, note: meta.note, orderId: meta.orderId, room: meta.room, changes: logChanges,
        });
        return results;
      });
    },
    // 292차: 주문 차감 되돌리기 — 그 기록이 실제로 뺀 만큼(after - before) 다시 더함, 한 번만
    async undoOrderLog(s, logId, meta) {
      const ts = Timestamp.fromMillis(meta.at);
      const logRef = store(s).collection('stockLogs').doc(logId);
      return db.runTransaction(async (tx) => {
        const log = await tx.get(logRef);
        if (!log.exists) return { error: 'NO_LOG' };
        const L = log.data();
        if (L.source !== ORDER_SOURCE || L.reason !== ORDER_REASON) return { error: 'NOT_ORDER' };
        if (L.undoneAt) return { error: 'ALREADY' };
        const back = (Array.isArray(L.changes) ? L.changes : [])
          .map((c) => ({ itemId: String(c.itemId || ''), value: round3((Number(c.before) || 0) - (Number(c.after) || 0)) }))
          .filter((c) => c.itemId && !c.itemId.includes('/') && c.value > 0);
        const docs = back.length ? await tx.getAll(...back.map((c) => items(s).doc(c.itemId))) : [];
        const results = [];
        const logChanges = [];
        docs.forEach((d, i) => {
          if (!d.exists) return;
          const cur = d.data();
          const before = typeof cur.qty === 'number' ? cur.qty : 0;
          const after = round3(before + back[i].value);
          logChanges.push({ itemId: back[i].itemId, name: String(cur.name || ''), unit: String(cur.unit || ''), mode: 'add', value: back[i].value, before, after });
          results.push({
            id: back[i].itemId, name: String(cur.name || ''), unit: String(cur.unit || ''), before, after,
            minQty: typeof cur.minQty === 'number' ? cur.minQty : null, alertOn: cur.alertOn === true, lowAlertDay: cur.lowAlertDay || '',
          });
        });
        const note = `되돌림 · ${String(L.note || '')}`.slice(0, 100);
        for (const r of results) {
          tx.update(items(s).doc(r.id), { qty: r.after, qtyAt: ts, qtyBy: meta.by });
          tx.set(items(s).doc(r.id).collection('history').doc(), {
            at: ts, delta: round3(r.after - r.before), before: r.before, after: r.after, reason: meta.reason, source: ORDER_SOURCE, by: meta.by, note,
          });
        }
        tx.update(logRef, { undoneAt: ts, undoneBy: meta.by });
        tx.set(store(s).collection('stockLogs').doc(), {
          source: ORDER_SOURCE, reason: meta.reason, by: meta.by, at: ts, note, orderId: String(L.orderId || ''), undoOf: logId, changes: logChanges,
        });
        return { results };
      });
    },
    async markLow(s, ids, day) {
      const batch = db.batch();
      for (const id of ids) batch.update(items(s).doc(id), { lowAlertDay: day });
      await batch.commit();
    },
    async addReport(s, doc) {
      const ref = await store(s).collection('stockReports').add({ ...doc, at: Timestamp.fromMillis(doc.at) });
      return ref.id;
    },
    FieldValue,
  };
}

function createMemoryStockLive(seed = {}) {
  const st = { items: JSON.parse(JSON.stringify(seed)), logs: [], reports: [], history: {} }; // items: { store: { id: doc } }, history: { id: [..] }
  return {
    st,
    async getItem(s, id) {
      return (st.items[s] || {})[id] || null;
    },
    async applyQty(s, changes, meta) {
      const out = new Map();
      const logChanges = [];
      for (const c of changes) {
        const d = (st.items[s] || {})[c.itemId];
        if (!d) continue;
        const before = typeof d.qty === 'number' ? d.qty : null;
        const next = Math.max(0, c.mode === 'add' ? (before || 0) + c.value : c.value);
        if (!out.has(c.itemId)) out.set(c.itemId, { id: c.itemId, name: d.name, unit: d.unit || '', before, minQty: typeof d.minQty === 'number' ? d.minQty : null, alertOn: d.alertOn === true, lowAlertDay: d.lowAlertDay || '' });
        out.get(c.itemId).after = next;
        d.qty = next;
        d.qtyBy = meta.by;
        logChanges.push({ itemId: c.itemId, name: d.name, mode: c.mode, value: c.value, before, after: next });
      }
      if (out.size) st.logs.push({ ...meta, changes: logChanges });
      for (const r of out.values()) {
        if (r.before !== r.after) (st.history[r.id] ||= []).push({ delta: r.after - (r.before || 0), before: r.before, after: r.after, reason: meta.reason, by: meta.by });
      }
      return [...out.values()];
    },
    async markLow(s, ids, day) {
      for (const id of ids) st.items[s][id].lowAlertDay = day;
    },
    config: {}, // 292차 (시험용) { store: { orderDeduct } }
    async getStockConfig(s) {
      return this.config[s] || null;
    },
    async applyOrderQty(s, changes, meta) {
      const results = [];
      const logChanges = [];
      for (const c of changes) {
        const d = (st.items[s] || {})[c.itemId];
        if (!d || typeof d.qty !== 'number') continue;
        const before = d.qty;
        const after = Math.max(0, round3(before + c.value));
        if (after === before) continue;
        d.qty = after;
        logChanges.push({ itemId: c.itemId, name: d.name, unit: d.unit || '', mode: 'add', value: c.value, before, after });
        results.push({ id: c.itemId, name: d.name, unit: d.unit || '', before, after, minQty: typeof d.minQty === 'number' ? d.minQty : null, alertOn: d.alertOn === true, lowAlertDay: d.lowAlertDay || '' });
      }
      if (results.length) st.logs.push({ id: `L${st.logs.length + 1}`, ...meta, changes: logChanges });
      return results;
    },
    async undoOrderLog(s, logId, meta) {
      const L = st.logs.find((l) => l.id === logId);
      if (!L) return { error: 'NO_LOG' };
      if (L.source !== ORDER_SOURCE || L.reason !== ORDER_REASON) return { error: 'NOT_ORDER' };
      if (L.undoneAt) return { error: 'ALREADY' };
      const results = [];
      for (const c of L.changes) {
        const d = (st.items[s] || {})[c.itemId];
        const v = round3(c.before - c.after);
        if (!d || !(v > 0)) continue;
        const before = typeof d.qty === 'number' ? d.qty : 0;
        d.qty = round3(before + v);
        results.push({ id: c.itemId, name: d.name, unit: d.unit || '', before, after: d.qty, minQty: null, alertOn: false, lowAlertDay: '' });
      }
      L.undoneAt = meta.at;
      st.logs.push({ id: `L${st.logs.length + 1}`, source: ORDER_SOURCE, reason: meta.reason, by: meta.by, undoOf: logId, changes: [] });
      return { results };
    },
    async addReport(s, doc) {
      st.reports.push(doc);
      return `r${st.reports.length}`;
    },
  };
}

module.exports = { createStockLiveRoutes, createFirestoreStockLive, createMemoryStockLive, seoulDay, REASONS, orderStockChanges, orderNote };

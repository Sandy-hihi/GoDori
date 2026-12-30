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
//   POST /api/stock/task-notify { title, text?, by? } → { ok, pushed }  317차: 업무 완료 뒤 사장님 폰 알림만 (시간당 60번까지, 기록 없음)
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

// 313차: 토스 포스 연결 매장 — 차감 시점을 '포스에 주문이 입력됐을 때'로 (패드 주문 때는 안 뺌)
//   플러그인(0.5.0)이 포스 주문 줄을 서버로 보냄(/api/toss/plugin/event kind:'lines') → applyPosLines
//   포스 상품 ID(+고정 옵션)로 고도리 메뉴를 거꾸로 찾아(메뉴 연결 menuMap) 그 메뉴의 stockUse로 뺌 — 직원이 포스에서 직접 친 서비스 항목도 같은 상품이면 빠짐
//   장부 stores/{매장}/stockPosLedger/{포스주문ID} { applied: { 품목ID: 이 포스 주문이 실제로 뺀 양 } } — 줄이 늘면 차이만 더 빼고,
//   취소(CANCELLED, 또는 결제 없이 완료)면 뺀 만큼 되돌림(사유 '주문 취소'). 같은 신호가 여러 번 와도 결과가 같음(차이만 반영)
//   비용(포스 주문 1건·신호 n번): 읽기 n×(장부 1 + 바뀐 품목 k) · 쓰기 처음 2k+2 / 취소 때 2k+2 (메뉴·연결 목록은 30분 기억)
const { parseMapEntry } = require('./toss');
// 442차: 로트(유통기한별 수량) — qty 계산은 그대로 두고, qty가 바뀔 때 lots 꼬리표만 따라가게 함. 읽기·쓰기 횟수는 안 늘어남(같은 문서에 같이 씀)
//   POST /api/stock/qty 의 changes[]에 expires('YYYY-MM-DD')를 넣으면(더하기일 때만) 그 유통기한 로트로 들어감
//   POST /api/stock/lot { itemId, action: 'waste', expires, qty } → 그 로트를 재고에서 뺌(사유 폐기). qty = 화면에서 본 개수
//                       { itemId, action: 'label', expires, qty } → 유통기한 모르는 재고에 날짜 붙이기(수량 그대로)
//   443차: 주문이 뺀 유통기한을 같이 적어 둠 — 포스 장부 stockPosLedger.lots { 품목ID: [{exp,qty}] }, 패드 주문 기록 stockLogs.changes[].lots
//     → 취소·되돌리기 때 '유통기한 모름'이 아니라 빠졌던 유통기한으로 돌아감(같은 문서에 칸만 더함, 쓰기 횟수 그대로)
// 445차: 재고 개선 요청서(2026-12-30) — 입고·소분 한 건 = 로트 하나, 소분 전/소분 따로 셈
//   품목 split: true = 소분 쓰는 상품 → qty·lots = 소분(포스·패드 주문이 빼는 것, 예전 그대로) · packQty·packs = 소분 전(packUnit 단위, packMin 발주 기준)
//   changes[].of = 'pack' → 소분 전 재고를 바꿈 · changes[].lot = true → 유통기한을 안 적어도 입고 한 건으로 기록
//   로트 기록 stock_items/{id}/lots/{로트} { of, exp, on, qty0, at, by, source, src? } — 만들 때 한 번만 씀(남은 양은 품목 문서 배열, 없으면 품절)
//   history에 lots [{ id, exp, on, d, left }]·lotIds(로트별 변동 내역 찾기), of, op(소분 한 번 = 두 줄), undoneAt
//   POST /api/stock/portion { itemId, count, expires, key?, force?, by?, note? } → 소분 전 1개 차감 + 소분 count 추가
//   POST /api/stock/undo    { itemId, historyId } → 입고·사용·폐기·소분 되돌리기(한 번만, 들어온 것은 하나도 안 썼을 때만)
//   POST /api/stock/split   { itemId, on, unit? 소분 단위 } → 소분 사용 켜기(지금 수량이 소분 전으로)·끄기 (관리자 웹·사장님)
//   소분이 모자란 주문: 0까지만 빼고 알림(소분 전은 안 건드림) — 품목마다 하루 한 번, 소분하거나 채우면 다시 알림(shortDay)
const { randomBytes } = require('node:crypto');
const { validDay, nextLots, diffLots, changed, orderLots, planWaste, planLabel, planPortion, planRevert, cleanLots } = require('./stock-lots');
const newLotId = () => randomBytes(8).toString('hex');

const MAX_CHANGES = 500;
const MAX_VALUE = 1_000_000;
const SOURCES = ['pad', 'phone', 'web', 'task', 'count'];
const REASONS = ['in', 'use', 'waste', 'count', 'fix', 'task', 'etc'];
// 292차: 서버만 쓰는 사유 — 재고 앱이 보내는 /api/stock/qty 에선 못 고름(주문인 척 못 하게)
const ORDER_SOURCE = 'order';
const ORDER_REASON = 'order';
const UNDO_REASON = 'undo';
const PORTION_REASON = 'portion'; // 445차 소분
const REVERT_REASON = 'revert'; // 445차 되돌리기
const REVERTABLE = ['in', 'use', 'waste', 'etc', PORTION_REASON];
const PACK = 'pack'; // 소분 전
const SPLIT_REASON = 'split'; // 445차 소분 사용 켜기·끄기로 수량이 옮겨 감
// 소분 사용을 켜고 끄면 수량의 단위(봉 ↔ 소분 개수)가 바뀜 → 그 전 기록·주문은 되돌려도 수량에 안 섞이게 splitAt과 견줌
const ms = (t) => (t && typeof t.toMillis === 'function' ? t.toMillis() : 0);
const beforeSplit = (doc, t) => ms(doc && doc.splitAt) > 0 && ms(t) < ms(doc.splitAt);
const CONFIG_CACHE_MS = 60 * 1000;
const POS_LINKS_CACHE_MS = 30 * 60 * 1000;
const POS_SOURCE = 'pos';
const POS_FRESH_MS = 14 * 24 * 3600 * 1000; // 플러그인(0.5.0)이 줄 신호를 보낸 지 이만큼 안 됐으면 '포스로 뺀다'고 봄
const POS_MARK_EVERY_MS = 60 * 60 * 1000;
const CANCEL_REASON = 'cancel';
const MAX_POS_LINES = 200;
const QTY_CHUNK = 200;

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

const normName = (s) => String(s == null ? '' : s).toLowerCase().replace(/\([^)]*\)/g, '').replace(/\s+/g, '');

// 313차: 포스 주문 줄 → 있어야 할 재고 차감량 { 품목ID: 양(양수) }
//   links = [{ itemId(포스 상품), fixed: [{ optionId, choiceId }], uses: stockUse[] }] (고도리 메뉴 연결을 거꾸로)
//   lines = [{ itemId, quantity, choices: [{ id, title? }] }]
//   같은 포스 상품에 연결된 메뉴가 여럿이면 고정 옵션이 모두 맞는 것 중 가장 구체적인(고정 옵션 많은) 하나
//   369차: 세트 줄(setIds에 든 포스 상품)과 그 구성품 줄(set:true)이 같은 재고를 다 연결해 두면 두 번 빠졌음
//     → 품목마다 '세트 줄 합'과 '구성품 줄 합' 중 큰 쪽 한 번만. 한쪽에만 연결한 재고는 그대로. 세트 줄 아닌 줄(단품 등)은 그대로 더함
function posStockWanted(lines, links, setIds) {
  const total = new Map(); // 세트 줄도 구성품 줄도 아닌 줄
  const setTotal = new Map(); // 세트 줄
  const partTotal = new Map(); // 구성품 줄(set:true)
  const setSet = new Set((Array.isArray(setIds) ? setIds : []).map(String));
  for (const line of (Array.isArray(lines) ? lines : []).slice(0, MAX_POS_LINES)) {
    if (!line || line.itemId == null) continue;
    const qty = Number(line.quantity);
    if (!Number.isFinite(qty) || qty <= 0 || qty > 1000) continue;
    const choices = Array.isArray(line.choices) ? line.choices : [];
    const ids = new Set(choices.map((c) => String(c && c.id)));
    let best = null;
    for (const l of links) {
      if (l.itemId !== String(line.itemId)) continue;
      if (!l.fixed.every((f) => ids.has(f.choiceId))) continue;
      if (!best || l.fixed.length > best.fixed.length) best = l;
    }
    if (!best) continue;
    const bucket = line.set === true ? partTotal : (setSet.has(String(line.itemId)) ? setTotal : total);
    const titles = choices.map((c) => normName(c && c.title)).filter(Boolean);
    for (const u of best.uses) {
      if (!u || typeof u.item !== 'string' || !u.item || u.item.includes('/')) continue;
      const per = Number(u.qty);
      if (!Number.isFinite(per) || per <= 0 || per > 1000) continue;
      const w = u.when && typeof u.when === 'object' ? u.when : null;
      if (w && w.name && !titles.includes(normName(w.name))) continue;
      bucket.set(u.item, (bucket.get(u.item) || 0) + per * qty);
    }
  }
  for (const k of new Set([...setTotal.keys(), ...partTotal.keys()])) {
    total.set(k, (total.get(k) || 0) + Math.max(setTotal.get(k) || 0, partTotal.get(k) || 0));
  }
  const out = {};
  for (const [k, v] of total) if (v > 0) out[k] = round3(v);
  return out;
}

// 313차: 장부(이미 뺀 양)와 지금 있어야 할 양의 차이만 반영할 계획
//   qtyOf(id) → 지금 수량(숫자) | null(수량 모름) | undefined(품목 없음)
//   moves = [{ itemId, value(부호 있음) }] — 뺄 땐 0 아래로 안 내려가게 실제로 뺀 만큼만 장부에 적음, 되돌릴 땐 장부에 있는 만큼까지만
function planPosLedger(wanted, applied, qtyOf) {
  const next = {};
  const moves = [];
  const ids = new Set([...Object.keys(wanted || {}), ...Object.keys(applied || {})]);
  for (const id of ids) {
    const want = Number((wanted || {})[id]) || 0;
    const have = Number((applied || {})[id]) || 0;
    const diff = round3(want - have);
    const q = qtyOf(id);
    if (q === undefined) { // 품목이 지워짐 — 더 할 게 없음(장부만 맞춤)
      if (want > 0 && have > 0) next[id] = have;
      continue;
    }
    if (diff === 0) {
      if (have > 0) next[id] = have;
      continue;
    }
    if (diff > 0) {
      if (typeof q !== 'number') { if (have > 0) next[id] = have; continue; } // 수량을 모르는 품목은 안 뺌
      const took = round3(Math.min(diff, q));
      if (took > 0) moves.push({ itemId: id, value: -took });
      if (round3(have + took) > 0) next[id] = round3(have + took);
    } else {
      const back = round3(-diff);
      if (typeof q === 'number') moves.push({ itemId: id, value: back });
      if (want > 0) next[id] = want;
    }
  }
  return { next, moves };
}

// 442차: 수량 바꾸기 계산 (실제 서버·시험용이 같이 씀) — 수량 식은 239차 그대로, 로트만 따라감
//   get(id) → 품목 문서 | undefined. lots: 품목 → 바뀐 로트 | null, expires: 품목 → 이번에 들어온 유통기한
// side: '' = 사용 재고(소분) · 'pack' = 소분 전 (445차)
const sideOf = (d, of) => (of === PACK ? { qty: d.packQty, lots: d.packs } : { qty: d.qty, lots: d.lots });
function resultOf(id, d, before, after, of = '') {
  const pack = of === PACK;
  const min = pack ? d.packMin : d.minQty;
  return {
    id, name: String(d.name || ''), unit: String((pack ? d.packUnit || '봉' : d.unit) || ''), before, after,
    minQty: typeof min === 'number' ? min : null, alertOn: d.alertOn === true, lowAlertDay: (pack ? d.packAlertDay : d.lowAlertDay) || '',
    ...(d.split === true ? { split: true } : {}), ...(pack ? { of } : {}),
  };
}
const logOf = (id, d, of, mode, value, before, after) => ({
  itemId: id, name: String(d.name || '') + (of === PACK ? ' (소분 전)' : ''), unit: resultOf(id, d, before, after, of).unit, mode, value, before, after, ...(of === PACK ? { of } : {}),
});
// history 한 줄에 붙는 로트 움직임
const moveField = (moves) => (moves && moves.length ? { lots: moves, lotIds: moves.map((m) => m.id) } : {});

function runQtyChanges(changes, get, { today, reason }) {
  const st = new Map(); // id|of → { id, of, d, first, qty, lots, expires, added }
  const logChanges = [];
  for (const c of changes) {
    const d = get(c.itemId);
    const of = c.of === PACK ? PACK : '';
    if (!d || (of && d.split !== true)) continue;
    const key = `${c.itemId}|${of}`;
    const side = sideOf(d, of);
    const first = typeof side.qty === 'number' ? side.qty : null;
    const s = st.get(key) || { id: c.itemId, of, d, first, qty: first, lots: side.lots, expires: '', added: [] };
    const before = s.qty;
    const after = Math.max(0, c.mode === 'add' ? (before || 0) + c.value : c.value);
    const add = c.mode === 'add' && c.value > 0 && (c.expires || (c.lot && c.lotId)) ? { id: c.lotId || `x${c.expires}`, exp: c.expires || '', on: today } : null;
    s.lots = nextLots(s.lots, before, after, { today, add, waste: reason === 'waste' });
    if (add && c.lotId) s.added.push({ ...add, qty0: after - (before || 0) });
    if (c.expires) s.expires = c.expires;
    s.qty = after;
    st.set(key, s);
    logChanges.push(logOf(c.itemId, d, of, c.mode, c.value, before, after));
  }
  const sides = [...st.values()].map((s) => ({
    id: s.id, of: s.of, before: s.first, after: s.qty, expires: s.expires, added: s.added, result: resultOf(s.id, s.d, s.first, s.qty, s.of),
    lots: changed(sideOf(s.d, s.of).lots, s.lots), moves: diffLots(sideOf(s.d, s.of).lots, s.lots), refill: !s.of && s.qty > (s.first || 0) && !!s.d.shortDay,
  }));
  return { results: sides.map((x) => x.result), logChanges, sides };
}
const shortOf = (id, d, short) => ({ id, name: String(d.name || ''), unit: String(d.unit || ''), short, shortDay: d.shortDay || '' });
const takenField = (taken) => (taken.length ? { lots: taken } : {});
// 포스 장부에 적을 '빼 간 로트' — 아직 뺀 채인 품목 것만
function ledgerLots(taken, applied) {
  const out = {};
  for (const [id, l] of Object.entries(taken)) if (applied[id] > 0 && l && l.length) out[id] = l;
  return Object.keys(out).length ? { lots: out } : {};
}
const lotNote = (note, expires) => [note, expires ? `유통기한 ${expires}` : ''].filter(Boolean).join(' · ').slice(0, 130);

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
  //   445차: 소분 쓰는 상품은 소분이 모자라면 '소분 필요', 소분 전이 모자라면 '발주 필요'
  async function alertLow(storeId, results, at) {
    const day = seoulDay(at);
    const low = results.filter((r) => r.alertOn === true && typeof r.minQty === 'number'
      && r.after < r.minQty && r.lowAlertDay !== day);
    if (!low.length) return 0;
    const use = low.filter((r) => r.of !== PACK);
    const pack = low.filter((r) => r.of === PACK);
    if (use.length) await data.markLow(storeId, use.map((r) => r.id), day);
    if (pack.length) await data.markLow(storeId, pack.map((r) => r.id), day, 'packAlertDay');
    const what = (r) => (r.of === PACK ? '발주 필요' : r.split ? '소분 필요' : '재고 부족');
    const line = (r) => `${r.name} ${numText(r.after)}${r.unit} 남음 (적정 ${numText(r.minQty)}${r.unit})`;
    await notify(storeId, low.length === 1
      ? { title: `${what(low[0])}: ${low[0].name}`, body: line(low[0]), data: { kind: 'stockLow' } }
      : { title: `재고 부족 ${low.length}개`, body: low.slice(0, 6).map((r) => (r.split ? `[${what(r)}] ` : '') + line(r)).join('\n'), data: { kind: 'stockLow' } });
    return low.length;
  }
  // 445차: 소분이 모자란 채 주문이 들어옴 → 0까지만 뺐다고 알림 (품목마다 하루 한 번, 소분·입고로 늘면 다시). 부족 알림을 안 켠 품목도 보냄
  async function alertShort(storeId, shorts, at) {
    const day = seoulDay(at);
    const list = (shorts || []).filter((r) => r.shortDay !== day);
    if (!list.length) return [];
    await data.markLow(storeId, list.map((r) => r.id), day, 'shortDay');
    const line = (r) => `${r.name} ${numText(r.short)}${r.unit} 모자라요`;
    await notify(storeId, {
      title: list.length === 1 ? `소분이 부족해요: ${list[0].name}` : `소분이 부족해요 ${list.length}개`,
      body: `${list.slice(0, 6).map(line).join('\n')}\n주문이 들어왔는데 소분 재고가 모자라 0까지만 뺐어요.`,
      data: { kind: 'stockLow' },
    });
    return list.map((r) => r.id);
  }

  // 292차: 매장이 주문 차감을 켰는지 (재고관리 기능 + settings/stockConfig.orderDeduct) — 1분 기억
  const configCache = new Map(); // storeId → { on, pos, at }
  // 313차: pos = 토스 포스 연결 매장(features.tossPos + 플러그인 연결) — 이런 매장은 '포스에 주문이 입력됐을 때' 뺌(패드 주문 때는 안 뺌)
  async function deductMode(storeId) {
    const hit = configCache.get(storeId);
    if (hit && now() - hit.at < CONFIG_CACHE_MS) return hit;
    let on = false;
    let pos = false; // 포스로 뺌(패드 주문 때는 안 뺌)
    let linked = false; // 토스 포스(플러그인) 연결 매장
    let linesAt = 0;
    const f = features ? ((await features(storeId)) || {}) : {};
    const useStock = typeof f.useStock === 'boolean' ? f.useStock : true;
    if (f.stock === true && useStock) {
      on = ((await data.getStockConfig(storeId)) || {}).orderDeduct === true;
      if (on && f.tossPos === true && data.getPosLink) {
        const c = (await data.getPosLink(storeId)) || {};
        linked = c.mode === 'live' && c.via === 'plugin';
        linesAt = Number(c.linesAt) || 0;
        // ★플러그인 0.5.0이 줄 신호를 처음 보내기 전(또는 14일 넘게 없을 때)엔 예전처럼 패드 주문 때 뺌 — 플러그인을 올리기 전에 재고 차감이 멈추지 않게
        pos = linked && now() - linesAt < POS_FRESH_MS;
      }
    }
    const v = { on, pos, linked, linesAt, at: now() };
    configCache.set(storeId, v);
    return v;
  }
  async function orderDeductOn(storeId) {
    return (await deductMode(storeId)).on;
  }

  // 292차: 주문을 만든 바로 뒤 (orders.js onCreated) — 실패는 부른 쪽이 삼킴
  async function deductOrder(storeId, orderId, doc, menus) {
    const mode = await deductMode(storeId);
    if (!mode.on) return { skipped: 'OFF' };
    if (mode.pos) return { skipped: 'POS' }; // 313차: 포스 연결 매장은 포스 주문 줄로 뺌(applyPosLines)
    const changes = orderStockChanges(doc && doc.lines, menus);
    if (!changes.length) return { skipped: 'NO_LINK' };
    const at = now();
    const results = await data.applyOrderQty(storeId, changes, {
      source: ORDER_SOURCE, reason: ORDER_REASON, by: '패드 주문', note: orderNote(doc), orderId: String(orderId), room: String((doc && doc.room) || ''), at,
    });
    const short = await alertShort(storeId, results.shorts, at); // 같은 품목은 '소분 필요'까지 두 번 안 보냄
    const alerted = await alertLow(storeId, results.filter((r) => !short.includes(r.id)), at);
    return { ok: true, items: results.map((r) => ({ id: r.id, before: r.before, after: r.after })), alerted };
  }
  // 313차: 포스 주문 줄(플러그인 kind:'lines')로 재고 반영 — toss-routes pluginEvent가 부름. 실패해도 영업(신호 응답)은 그대로
  //   body: { posOrderId, orderState, unpaid, lines: [{ itemId, quantity, choices: [{ id, title? }] }] }, menuMap: 고도리 메뉴 ID → 포스 상품 값
  const linksCache = new Map(); // storeId → { key, links, at }
  async function posLinks(storeId, menuMap) {
    const key = JSON.stringify(menuMap || {});
    const hit = linksCache.get(storeId);
    if (hit && hit.key === key && now() - hit.at < POS_LINKS_CACHE_MS) return hit.links;
    const menus = await data.getStockMenus(storeId); // stockUse가 있는 메뉴만
    const links = [];
    for (const m of menus) {
      const e = parseMapEntry((menuMap || {})[m.id]);
      if (e && Array.isArray(m.stockUse) && m.stockUse.length) links.push({ itemId: e.itemId, fixed: e.fixed, uses: m.stockUse });
    }
    linksCache.set(storeId, { key, links, at: now() });
    return links;
  }
  async function applyPosLines(storeId, menuMap, body) {
    const mode = await deductMode(storeId);
    if (!mode.on || !mode.linked) return { skipped: 'OFF' };
    if (!mode.pos || now() - mode.linesAt > POS_MARK_EVERY_MS) { // 줄 신호를 받았다고 적어 둠(한 시간에 한 번) → 이 뒤로 패드 주문 때 차감은 꺼짐
      try {
        await data.markPosLines(storeId, now());
        mode.pos = true;
        mode.linesAt = now();
      } catch (e) {
        console.error('[재고] 포스 신호 표시 실패', storeId, e && e.message);
      }
    }
    const posOrderId = str(body && body.posOrderId, 40);
    if (!posOrderId || posOrderId.includes('/')) return { skipped: 'NO_ORDER' };
    const state = str(body.orderState, 20);
    const cancelled = state === 'CANCELLED' || (state === 'COMPLETED' && Number(body.unpaid) > 0); // 결제 없이 비운 주문 = 취소로 봄
    let wanted = {};
    if (!cancelled) {
      if (!Array.isArray(body.lines)) return { skipped: 'NO_LINES' };
      const links = await posLinks(storeId, menuMap);
      wanted = links.length ? posStockWanted(body.lines, links, body.setIds) : {};
    }
    const at = now();
    const suffix = posOrderId.slice(-6);
    const out = await data.applyPosLedger(storeId, posOrderId, wanted, {
      source: POS_SOURCE, by: '포스 주문', at, orderId: posOrderId,
      deductNote: `포스 주문 #${suffix}`, restoreNote: `주문 취소 · 포스 주문 #${suffix}`.slice(0, 100),
      deductReason: ORDER_REASON, restoreReason: CANCEL_REASON,
    });
    const short = await alertShort(storeId, out.shorts, at);
    const alerted = await alertLow(storeId, out.results.filter((r) => r.after < r.before && !short.includes(r.id)), at);
    return { ok: true, cancelled, items: out.results.map((r) => ({ id: r.id, before: r.before, after: r.after })), alerted };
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
        const expires = str(c && c.expires, 10);
        if (expires && !validDay(expires)) throw httpError(400, 'BAD_EXPIRES', '유통기한 날짜를 확인해 주세요.');
        const came = mode === 'add' && value > 0 && (expires || c.lot === true);
        return { itemId, mode, value, ...(came ? { lot: true, lotId: newLotId(), ...(expires ? { expires } : {}) } : {}), ...(c.of === PACK ? { of: PACK } : {}) };
      });
      const source = SOURCES.includes(body.source) ? body.source : (user.admin === true ? 'pad' : 'phone');
      const reason = REASONS.includes(body.reason) ? body.reason
        : source === 'count' ? 'count' : source === 'task' ? 'task' : 'fix';
      const by = whoOf(user, body.by, user.staffName);
      const at = now();
      const results = await data.applyQty(user.store, changes, {
        source, reason, by, note: str(body.note, 100), countId: str(body.countId, 64), at,
      });
      if (!results.length && changes.some((c) => c.of === PACK)) throw httpError(409, 'NOT_SPLIT', '소분을 쓰지 않는 상품이에요. 화면을 새로 열어 주세요.');
      const alerted = await alertLow(user.store, results, at); // 부족 알림 — 사장님이 고른 품목만, 하루 한 번
      return { ok: true, items: results.map((r) => ({ id: r.id, before: r.before, after: r.after, ...(r.of ? { of: r.of } : {}) })), alerted };
    }

    // 442차: 로트 폐기·유통기한 붙이기
    if (path === '/api/stock/lot' && req.method === 'POST') {
      const user = await guard(req, ctx);
      ctx.rate(`stock-lot:${user.store}`, 60, 60 * 1000, '유통기한');
      const body = req.body || {};
      const itemId = str(body.itemId, 64);
      const expires = str(body.expires, 10);
      const qty = Number(body.qty);
      if (!itemId || itemId.includes('/')) throw httpError(400, 'BAD_ITEM', '어느 품목인지 알 수 없어요.');
      const lotId = str(body.lotId, 40);
      if (!validDay(expires) && !(lotId && body.action === 'waste')) throw httpError(400, 'BAD_EXPIRES', '유통기한 날짜를 확인해 주세요.');
      if (!Number.isFinite(qty) || round3(qty) <= 0 || qty > MAX_VALUE) throw httpError(400, 'BAD_VALUE', '개수를 확인해 주세요.');
      if (body.action !== 'waste' && body.action !== 'label') throw httpError(400, 'BAD_ACTION', '무엇을 할지 알 수 없어요.');
      const at = now();
      const by = whoOf(user, body.by, user.staffName);
      const source = SOURCES.includes(body.source) ? body.source : (user.admin === true ? 'pad' : 'phone');
      const r = await data.changeLot(user.store, itemId, {
        action: body.action, expires, lotId: body.action === 'waste' ? lotId : newLotId(), of: body.of === PACK ? PACK : '', qty: round3(qty), by, source, at,
      });
      if (r.error === 'NO_ITEM') throw httpError(404, 'NO_ITEM', '없는 품목이에요.');
      if (r.error === 'NO_LOT') throw httpError(409, 'NO_LOT', '이미 다 쓰거나 폐기한 유통기한이에요.');
      if (r.error === 'CHANGED') throw httpError(409, 'CHANGED', '그사이 수량이 바뀌었어요. 바뀐 개수를 확인하고 다시 눌러 주세요.');
      if (r.error === 'TOO_MANY') throw httpError(409, 'TOO_MANY', `유통기한을 모르는 재고가 ${numText(r.unknown)}개뿐이에요. 새로 들어온 것이면 입고로 넣어 주세요.`);
      if (r.error === 'FULL') throw httpError(409, 'FULL', '유통기한을 더 나눌 수 없어요. 지난 것을 먼저 폐기 처리해 주세요.');
      const alerted = await alertLow(user.store, r.results, at);
      return { ok: true, items: r.results.map((x) => ({ id: x.id, before: x.before, after: x.after })), alerted };
    }

    // 445차: 소분
    if (path === '/api/stock/portion' && req.method === 'POST') {
      const user = await guard(req, ctx);
      ctx.rate(`stock-portion:${user.store}`, 60, 60 * 1000, '소분');
      const body = req.body || {};
      const itemId = str(body.itemId, 64);
      const expires = str(body.expires, 10);
      const count = round3(Number(body.count));
      const key = str(body.key, 40);
      const at = now();
      if (!itemId || itemId.includes('/')) throw httpError(400, 'BAD_ITEM', '어느 품목인지 알 수 없어요.');
      if (!Number.isFinite(count) || count <= 0 || count > MAX_VALUE) throw httpError(400, 'BAD_VALUE', '소분한 개수를 확인해 주세요.');
      if (!validDay(expires)) throw httpError(400, 'BAD_EXPIRES', '소분 유통기한을 골라 주세요.');
      if (expires < seoulDay(at)) throw httpError(400, 'PAST', '이미 지난 날짜예요. 소분 유통기한을 확인해 주세요.');
      if (key && !/^[\w-]{8,40}$/.test(key)) throw httpError(400, 'BAD_KEY', '다시 시도해 주세요.');
      const r = await data.portion(user.store, itemId, {
        count, expires, op: key || newLotId(), lotId: newLotId(), force: body.force === true, note: str(body.note, 100),
        by: whoOf(user, body.by, user.staffName), source: SOURCES.includes(body.source) ? body.source : (user.admin === true ? 'pad' : 'phone'), at,
      });
      if (r.error === 'NO_ITEM') throw httpError(404, 'NO_ITEM', '없는 품목이에요.');
      if (r.error === 'NOT_SPLIT') throw httpError(409, 'NOT_SPLIT', '소분을 쓰지 않는 상품이에요. 상품 설정에서 소분 사용을 켜 주세요.');
      if (r.error === 'NO_PACK') throw httpError(409, 'NO_PACK', '소분 전 재고가 없어요. 입고를 먼저 넣거나, 소분만 등록할 수 있어요.');
      if (r.error === 'EXPIRED') throw httpError(409, 'EXPIRED', `소분 전 재고의 유통기한이 지났어요(${r.exp}). 먼저 폐기 처리해 주세요.`);
      if (r.error === 'TOO_LATE') throw httpError(409, 'TOO_LATE', `소분 유통기한이 원래 유통기한(${r.exp})보다 늦어요.`);
      const alerted = await alertLow(user.store, r.results.filter((x) => x.of === PACK), at); // 방금 소분했는데 '소분 필요'는 안 보냄
      return { ok: true, ...(r.already ? { already: true } : {}), items: r.results.map((x) => ({ id: x.id, before: x.before, after: x.after, ...(x.of ? { of: x.of } : {}) })), alerted };
    }

    // 445차: 되돌리기 (입고·사용·폐기·소분) — 주문이 뺀 것은 주문 취소로
    if (path === '/api/stock/undo' && req.method === 'POST') {
      const user = await guard(req, ctx);
      ctx.rate(`stock-revert:${user.store}`, 30, 60 * 1000, '되돌리기');
      const body = req.body || {};
      const itemId = str(body.itemId, 64);
      const historyId = str(body.historyId, 64);
      if (!itemId || itemId.includes('/') || !historyId || historyId.includes('/')) throw httpError(400, 'BAD_ITEM', '어느 기록인지 알 수 없어요.');
      const at = now();
      const r = await data.revert(user.store, itemId, historyId, {
        by: whoOf(user, body.by, user.staffName), source: SOURCES.includes(body.source) ? body.source : (user.admin === true ? 'pad' : 'phone'), at,
      });
      if (r.error === 'NO_ITEM' || r.error === 'NO_LOG') throw httpError(404, r.error, '없는 기록이에요.');
      if (r.error === 'NOT_REVERTABLE') throw httpError(400, r.error, '이 기록은 되돌릴 수 없어요. 수량 조정으로 고쳐 주세요.');
      if (r.error === 'ALREADY') throw httpError(409, r.error, '이미 되돌린 기록이에요.');
      if (r.error === 'USED') throw httpError(409, r.error, '그사이 일부를 써서 되돌릴 수 없어요. 수량 조정으로 고쳐 주세요.');
      const alerted = await alertLow(user.store, r.results, at);
      return { ok: true, items: r.results.map((x) => ({ id: x.id, before: x.before, after: x.after, ...(x.of ? { of: x.of } : {}) })), alerted };
    }

    // 445차: 소분 사용 켜기·끄기 — 수량이 소분 전 ↔ 사용 재고로 옮겨 가므로 관리자 웹·사장님만
    if (path === '/api/stock/split' && req.method === 'POST') {
      const user = await guard(req, ctx);
      const uid = String(user.uid || '');
      if (!(user.admin === true && uid.startsWith('admin-web.')) && !uid.startsWith('stock-owner.')) {
        throw httpError(403, 'FORBIDDEN', '사장님 재고 앱이나 관리자 웹에서만 바꿀 수 있어요.');
      }
      ctx.rate(`stock-split:${user.store}`, 30, 60 * 1000, '소분 사용');
      const body = req.body || {};
      const itemId = str(body.itemId, 64);
      if (!itemId || itemId.includes('/')) throw httpError(400, 'BAD_ITEM', '어느 품목인지 알 수 없어요.');
      const r = await data.setSplit(user.store, itemId, body.on === true, {
        at: now(), by: whoOf(user, body.by, user.staffName), unit: str(body.unit, 10), source: user.admin === true ? 'web' : 'phone',
      });
      if (r.error === 'NO_ITEM') throw httpError(404, 'NO_ITEM', '없는 품목이에요.');
      if (r.error === 'BOTH') throw httpError(409, 'BOTH', '소분 재고가 남아 있어서 끌 수 없어요. 소분을 다 쓰거나 폐기한 뒤에 꺼 주세요.');
      return { ok: true };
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
    // 317차: 업무 완료 뒤 '사장님 알림' — 완료 유형에 알림을 켜 둔 업무가 완료되면 패드가 부름 (기록은 안 남기고 푸시만)
    if (path === '/api/stock/task-notify' && req.method === 'POST') {
      const user = await guard(req, ctx);
      ctx.rate(`task-notify:${user.store}`, 60, 60 * 60 * 1000, '업무 완료 알림');
      const body = req.body || {};
      const title = str(body.title, 60);
      const text = str(body.text, 160);
      if (!title) throw httpError(400, 'EMPTY', '어느 업무인지 알 수 없어요.');
      const by = whoOf(user, body.by, user.staffName);
      const pushed = await notify(user.store, {
        title: `업무 완료: ${title}`,
        body: [text, by ? `(${by})` : ''].filter(Boolean).join(' ') || '완료했어요.',
        data: { kind: 'taskDone' },
      });
      return { ok: true, pushed };
    }
    throw httpError(404, 'NOT_FOUND', '없는 주소예요.');
  }

  return { route, deductOrder, applyPosLines };
}

function createFirestoreStockLive(db) {
  const { FieldValue, Timestamp } = require('firebase-admin/firestore');
  const store = (s) => db.collection('stores').doc(s);
  const items = (s) => store(s).collection('stock_items');
  // 442차: 바뀐 로트만 같이 씀 — 없으면 칸을 지움(로트 안 쓰는 품목은 예전 모양 그대로)
  const lotField = (lots, of) => (lots ? { [of === PACK ? 'packs' : 'lots']: lots.length ? lots : FieldValue.delete() } : {});
  // 445차: 품목 문서의 한쪽(사용 재고·소분 전) 쓰기
  const sideField = (of, after, lots, ts, by) => ({ [of === PACK ? 'packQty' : 'qty']: after, qtyAt: ts, qtyBy: by, ...lotField(lots, of) });
  const putLot = (tx, ref, of, l, m, ts) => tx.set(ref.collection('lots').doc(l.id), {
    of: of === PACK ? PACK : 'use', exp: l.exp, on: l.on, qty0: l.qty0, at: ts, by: m.by, source: m.source, ...(l.src ? { src: l.src } : {}),
  });
  return {
    async getItem(s, id) {
      const d = await items(s).doc(id).get();
      return d.exists ? d.data() : null;
    },
    // 바뀐 품목 결과 [{ id, name, unit, before, after, minQty, alertOn, lowAlertDay }] — 없는 품목은 건너뜀
    // 442차: 트랜잭션으로 — 예전엔 읽고 나서 따로 써서, 수량 조정과 포스 주문이 겹치면 한쪽이 사라질 수 있었음
    //   품목 200개씩(보통 한 번). 기록(stockLogs)은 마지막 묶음에 하나
    async applyQty(s, changes, { source, reason, by, note, countId, at }) {
      const ts = Timestamp.fromMillis(at);
      const today = seoulDay(at);
      const ids = [...new Set(changes.map((c) => c.itemId))];
      const allResults = [];
      const allLogs = [];
      for (let i = 0; i < ids.length; i += QTY_CHUNK) {
        const part = new Set(ids.slice(i, i + QTY_CHUNK));
        const last = i + QTY_CHUNK >= ids.length;
        const r = await db.runTransaction(async (tx) => {
          const docs = await tx.getAll(...[...part].map((id) => items(s).doc(id)));
          const cur = new Map();
          for (const d of docs) if (d.exists) cur.set(d.id, d.data());
          const st = runQtyChanges(changes.filter((c) => part.has(c.itemId)), (id) => cur.get(id), { today, reason });
          for (const x of st.sides) {
            const ref = items(s).doc(x.id);
            tx.update(ref, { ...sideField(x.of, x.after, x.lots, ts, by), ...(x.refill ? { shortDay: FieldValue.delete() } : {}) });
            for (const l of x.added) putLot(tx, ref, x.of, l, { by, source }, ts); // 445차: 입고 한 건 = 기록 하나
            // 품목 입출고 기록 — 바뀐 게 없으면(같은 숫자) 안 남김
            if (x.before !== x.after) {
              const n = lotNote(note, x.expires);
              tx.set(ref.collection('history').doc(), {
                at: ts, delta: x.after - (x.before || 0), before: x.before, after: x.after, reason, source, by, ...(n ? { note: n } : {}), ...(x.of ? { of: x.of } : {}), ...moveField(x.moves),
              });
            }
          }
          const logs = [...allLogs, ...st.logChanges];
          if (last && logs.length) {
            tx.set(store(s).collection('stockLogs').doc(), {
              source, reason, by, at: ts, changes: logs, ...(note ? { note } : {}), ...(countId ? { countId } : {}),
            });
          }
          return st;
        });
        allResults.push(...r.results);
        allLogs.push(...r.logChanges);
      }
      return allResults;
    },
    // 442차: 로트 폐기·유통기한 붙이기
    async changeLot(s, itemId, m) {
      const ts = Timestamp.fromMillis(m.at);
      const ref = items(s).doc(itemId);
      return db.runTransaction(async (tx) => {
        const d = await tx.get(ref);
        if (!d.exists) return { error: 'NO_ITEM' };
        const cur = d.data();
        if (m.of && cur.split !== true) return { error: 'NO_LOT' };
        const side = sideOf(cur, m.of);
        const add = { id: m.lotId, exp: m.expires, on: seoulDay(m.at) };
        const p = m.action === 'waste' ? planWaste(side, m.lotId ? { id: m.lotId } : { exp: m.expires }, m.qty) : planLabel(side, add, m.qty);
        if (p.error) return p;
        if (m.action === 'label') {
          tx.update(ref, lotField(p.lots, m.of));
          putLot(tx, ref, m.of, { ...add, qty0: m.qty }, m, ts);
          return { results: [] };
        }
        const note = lotNote('', p.exp);
        const delta = round3(p.after - p.before);
        tx.update(ref, sideField(m.of, p.after, p.lots, ts, m.by));
        tx.set(ref.collection('history').doc(), { at: ts, delta, before: p.before, after: p.after, reason: 'waste', source: m.source, by: m.by, ...(note ? { note } : {}), ...(m.of ? { of: m.of } : {}), ...moveField(p.moves) });
        tx.set(store(s).collection('stockLogs').doc(), { source: m.source, reason: 'waste', by: m.by, at: ts, ...(note ? { note } : {}), changes: [logOf(itemId, cur, m.of, 'add', delta, p.before, p.after)] });
        return { results: [resultOf(itemId, cur, p.before, p.after, m.of)] };
      });
    },
    // 445차: 소분 — 소분 전 1개 → 소분 count개. op(앱이 보낸 key)가 같으면 두 번 눌러도 한 번만
    async portion(s, itemId, m) {
      const ts = Timestamp.fromMillis(m.at);
      const ref = items(s).doc(itemId);
      const hist = ref.collection('history');
      return db.runTransaction(async (tx) => {
        const [d, done] = await tx.getAll(ref, hist.doc(`${m.op}-u`));
        if (!d.exists) return { error: 'NO_ITEM' };
        if (done.exists) return { already: true, results: [] };
        const cur = d.data();
        const add = { id: m.lotId, exp: m.expires, on: seoulDay(m.at) };
        const p = planPortion(cur, { count: m.count, add, today: seoulDay(m.at), force: m.force });
        if (p.error) return p;
        const src = p.pack && p.pack.moves.length ? p.pack.moves[0].id : '';
        const base = { at: ts, reason: PORTION_REASON, source: m.source, by: m.by, op: m.op };
        const results = [];
        const logs = [];
        if (p.pack) {
          const { before, after } = p.pack;
          tx.set(hist.doc(`${m.op}-p`), { ...base, delta: round3(after - before), before, after, of: PACK, ...(m.note ? { note: m.note } : {}), ...moveField(p.pack.moves) });
          results.push(resultOf(itemId, cur, before, after, PACK));
          logs.push(logOf(itemId, cur, PACK, 'add', round3(after - before), before, after));
        }
        const { before, after } = p.use;
        tx.set(hist.doc(`${m.op}-u`), { ...base, delta: m.count, before, after, note: lotNote(m.note, m.expires), ...moveField(p.use.moves) });
        results.push(resultOf(itemId, cur, before, after));
        logs.push(logOf(itemId, cur, '', 'add', m.count, before, after));
        tx.update(ref, {
          ...(p.pack ? sideField(PACK, p.pack.after, p.pack.lots, ts, m.by) : {}), ...sideField('', after, p.use.lots, ts, m.by),
          ...(cur.shortDay ? { shortDay: FieldValue.delete() } : {}),
        });
        putLot(tx, ref, '', { ...add, qty0: m.count, src }, m, ts);
        tx.set(store(s).collection('stockLogs').doc(), { source: m.source, reason: PORTION_REASON, by: m.by, at: ts, note: lotNote(m.note, m.expires), changes: logs });
        return { results };
      });
    },
    // 445차: 되돌리기 — 소분은 두 줄(소분 전·소분)을 같이
    async revert(s, itemId, historyId, m) {
      const ts = Timestamp.fromMillis(m.at);
      const ref = items(s).doc(itemId);
      const hist = ref.collection('history');
      return db.runTransaction(async (tx) => {
        const [d, h] = await tx.getAll(ref, hist.doc(historyId));
        if (!d.exists) return { error: 'NO_ITEM' };
        if (!h.exists) return { error: 'NO_LOG' };
        const H = h.data();
        const cur = d.data();
        if (H.undoneAt) return { error: 'ALREADY' };
        if (!REVERTABLE.includes(H.reason) || [ORDER_SOURCE, POS_SOURCE].includes(H.source) || typeof H.delta !== 'number' || !H.delta) return { error: 'NOT_REVERTABLE' };
        if (beforeSplit(cur, H.at)) return { error: 'NOT_REVERTABLE' };
        // 442·443차 입고 기록엔 어느 로트인지가 없음 → 유통기한 있는 입고를 되돌리면 다른 재고에서 빠지므로 막음
        if (H.delta > 0 && !H.lots && /유통기한/.test(H.note || '')) return { error: 'NOT_REVERTABLE' };
        const rows = [{ ref: hist.doc(historyId), h: H }];
        if (H.reason === PORTION_REASON) {
          const other = historyId.endsWith('-u') ? `${H.op}-p` : `${H.op}-u`;
          const o = await tx.get(hist.doc(other));
          if (o.exists) rows.push({ ref: hist.doc(other), h: o.data() });
        }
        if (rows.some((r) => r.h.of === PACK) && cur.split !== true) return { error: 'NOT_REVERTABLE' };
        const plans = rows.map((r) => ({ ...r, of: r.h.of === PACK ? PACK : '', p: planRevert(sideOf(cur, r.h.of), r.h, seoulDay(m.at)) }));
        const bad = plans.find((x) => x.p.error);
        if (bad) return bad.p;
        const note = `되돌림 · ${String(H.note || '')}`.replace(/ · $/, '').slice(0, 130);
        const logs = [];
        const results = [];
        let patch = {};
        for (const { ref: hr, h: row, of, p } of plans) {
          const delta = round3(p.after - p.before);
          patch = { ...patch, ...sideField(of, p.after, p.lots, ts, m.by) };
          tx.update(hr, { undoneAt: ts, undoneBy: m.by });
          tx.set(hist.doc(), { at: ts, delta, before: p.before, after: p.after, reason: REVERT_REASON, source: m.source, by: m.by, note, undoOf: row.op || historyId, ...(of ? { of } : {}), ...moveField(p.moves) });
          logs.push(logOf(itemId, cur, of, 'add', delta, p.before, p.after));
          results.push(resultOf(itemId, cur, p.before, p.after, of));
        }
        tx.update(ref, patch);
        tx.set(store(s).collection('stockLogs').doc(), { source: m.source, reason: REVERT_REASON, by: m.by, at: ts, note, changes: logs });
        return { results };
      });
    },
    // 445차: 소분 사용 켜기 = 지금 수량이 소분 전으로(소분 0) · 끄기 = 한쪽만 남아 있을 때만
    async setSplit(s, itemId, on, m) {
      const ts = Timestamp.fromMillis(m.at);
      const ref = items(s).doc(itemId);
      return db.runTransaction(async (tx) => {
        const d = await tx.get(ref);
        if (!d.exists) return { error: 'NO_ITEM' };
        const cur = d.data();
        if ((cur.split === true) === on) return { ok: true };
        if (!on && cur.qty > 0 && cur.packQty > 0) return { error: 'BOTH' };
        const move = on || !(cur.qty > 0); // 끌 때 소분만 남아 있으면 수량은 그대로
        const recs = move ? (await tx.get(ref.collection('lots'))).docs : [];
        const from = sideOf(cur, on ? '' : PACK);
        const put = (k, v) => ({ [k]: v === undefined || v === null || (Array.isArray(v) && !v.length) ? FieldValue.delete() : v });
        const lots = cleanLots(from.lots);
        // 적정 재고도 봉지 기준이었으므로 같이 옮김 — 소분 기준은 비워 두고 사장님이 새로 정함
        const unit = on ? { packUnit: cur.unit || '봉', unit: m.unit || '개', ...put('packMin', cur.minQty), ...put('minQty', null) }
          : { ...(move ? { unit: cur.packUnit || cur.unit || '개', ...put('minQty', cur.packMin) } : {}), ...put('packMin', null), ...put('packUnit', null) };
        tx.update(ref, {
          split: on ? true : FieldValue.delete(), splitAt: ts, qtyAt: ts, qtyBy: m.by, ...unit,
          ...(move && on ? { packQty: typeof from.qty === 'number' ? from.qty : 0, ...put('packs', lots), qty: 0, ...put('lots', null) } : {}),
          ...(move && !on ? { qty: typeof from.qty === 'number' ? from.qty : 0, ...put('lots', lots) } : {}),
          ...(!on ? { ...put('packQty', null), ...put('packs', null) } : {}),
        });
        for (const r of recs) if (on ? r.data().of === 'use' : r.data().of === PACK) tx.update(ref.collection('lots').doc(r.id), { of: on ? PACK : 'use' });
        // 수량이 옮겨 간 기록 두 줄
        if (move && from.qty > 0) {
          const next = { ...cur, unit: unit.unit, packUnit: unit.packUnit || cur.packUnit };
          const to = on ? { before: 0, after: from.qty } : { before: typeof cur.qty === 'number' ? cur.qty : 0, after: from.qty };
          const rows = [[on ? '' : PACK, from.qty, 0, on ? cur : next], [on ? PACK : '', to.before, to.after, next]];
          const note = on ? '소분 사용 켬' : '소분 사용 끔';
          for (const [of, before, after] of rows) {
            tx.set(ref.collection('history').doc(), { at: ts, delta: round3(after - before), before, after, reason: SPLIT_REASON, source: m.source, by: m.by, note, ...(of ? { of } : {}) });
          }
          tx.set(store(s).collection('stockLogs').doc(), { source: m.source, reason: SPLIT_REASON, by: m.by, at: ts, note, changes: rows.map(([of, before, after, d2]) => logOf(itemId, d2, of, 'add', round3(after - before), before, after)) });
        }
        return { ok: true };
      });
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
        const lots = new Map(); // 442차
        const shorts = []; // 445차: 소분이 모자란 품목
        docs.forEach((d, i) => {
          if (!d.exists) return;
          const cur = d.data();
          if (typeof cur.qty !== 'number') return;
          const c = changes[i];
          const before = cur.qty;
          const after = Math.max(0, round3(before + c.value));
          const short = round3(-c.value - (before - after));
          if (cur.split === true && short > 0) shorts.push(shortOf(c.itemId, cur, short));
          if (after === before) return; // 이미 0개 — 쓸 것 없음
          const ol = orderLots(cur, before, after, [], seoulDay(meta.at));
          lots.set(c.itemId, ol);
          logChanges.push({ itemId: c.itemId, name: String(cur.name || ''), unit: String(cur.unit || ''), mode: 'add', value: c.value, before, after, ...takenField(ol.taken) });
          results.push(resultOf(c.itemId, cur, before, after));
        });
        results.shorts = shorts;
        if (!results.length) return results;
        for (const r of results) {
          tx.update(items(s).doc(r.id), { qty: r.after, qtyAt: ts, qtyBy: meta.by, ...lotField(lots.get(r.id).lots) });
          if (r.before !== r.after) {
            tx.set(items(s).doc(r.id).collection('history').doc(), {
              at: ts, delta: round3(r.after - r.before), before: r.before, after: r.after, reason: meta.reason, source: meta.source, by: meta.by, note: meta.note, ...moveField(lots.get(r.id).moves),
            });
          }
        }
        tx.set(store(s).collection('stockLogs').doc(), {
          source: meta.source, reason: meta.reason, by: meta.by, at: ts, note: meta.note, orderId: meta.orderId, room: meta.room, changes: logChanges,
        });
        return results;
      });
    },
    // 313차: 토스 포스 연결(settings 아님 — private/tossPos) · stockUse가 있는 메뉴 · 포스 주문 장부 반영
    async getPosLink(s) {
      const d = await store(s).collection('private').doc('tossPos').get();
      if (!d.exists) return null;
      const t = d.data().linesAt;
      return { mode: d.data().mode, via: d.data().via, linesAt: t && typeof t.toMillis === 'function' ? t.toMillis() : 0 };
    },
    async markPosLines(s, atMs) {
      await store(s).collection('private').doc('tossPos').set({ linesAt: Timestamp.fromMillis(atMs) }, { merge: true });
    },
    async getStockMenus(s) {
      const q = await store(s).collection('menus').where('stockUse', '!=', null).get();
      return q.docs.map((d) => ({ id: d.id, stockUse: d.data().stockUse }));
    },
    // 장부(포스 주문이 이미 뺀 양)와 있어야 할 양(wanted)의 차이만 반영 — 트랜잭션. 뺀 건 사유 'order', 되돌린 건 'cancel'(주문 취소)
    async applyPosLedger(s, posOrderId, wanted, meta) {
      const ts = Timestamp.fromMillis(meta.at);
      const lref = store(s).collection('stockPosLedger').doc(posOrderId);
      return db.runTransaction(async (tx) => {
        const ld = await tx.get(lref);
        const applied = ld.exists && ld.data().applied && typeof ld.data().applied === 'object' ? ld.data().applied : {};
        const taken = { ...((ld.exists && ld.data().lots) || {}) }; // 443차
        const ids = [...new Set([...Object.keys(wanted), ...Object.keys(applied)])].filter((id) => id && !id.includes('/'));
        if (!ids.length) return { results: [] };
        const docs = await tx.getAll(...ids.map((id) => items(s).doc(id)));
        const cur = new Map();
        for (const d of docs) if (d.exists) cur.set(d.id, d.data());
        // 445차: 소분 사용을 켜기·끄기 전에 뺀 품목은 그대로 둠(봉지로 뺀 것을 소분으로 돌려주지 않게)
        const frozen = Object.keys(applied).filter((id) => applied[id] > 0 && (((ld.data() || {}).frozen || []).includes(id) || beforeSplit(cur.get(id), ld.data().at)));
        const open = (o) => Object.fromEntries(Object.entries(o).filter(([id]) => !frozen.includes(id)));
        const plan = planPosLedger(open(wanted), open(applied), (id) => (cur.has(id) ? (typeof cur.get(id).qty === 'number' ? cur.get(id).qty : null) : undefined));
        const frozenApplied = Object.fromEntries(frozen.map((id) => [id, applied[id]]));
        if (frozen.length) plan.next = { ...plan.next, ...frozenApplied };
        const ledgerChanged = frozen.length
          ? JSON.stringify(Object.entries(plan.next).sort()) !== JSON.stringify(Object.entries(applied).sort())
          : JSON.stringify(plan.next) !== JSON.stringify(applied);
        // 445차: 소분이 모자라 다 못 뺀 품목
        const shorts = Object.keys(wanted).filter((id) => !frozen.includes(id) && cur.has(id) && cur.get(id).split === true && typeof cur.get(id).qty === 'number')
          .map((id) => shortOf(id, cur.get(id), round3((Number(wanted[id]) || 0) - (plan.next[id] || 0)))).filter((x) => x.short > 0);
        if (!plan.moves.length && !ledgerChanged) return { results: [], shorts };
        const results = [];
        const logs = { out: [], back: [] };
        for (const m of plan.moves) {
          const d = cur.get(m.itemId);
          const before = d.qty;
          const after = Math.max(0, round3(before + m.value));
          if (after === before) continue;
          const ch = logOf(m.itemId, d, '', 'add', round3(after - before), before, after);
          (m.value < 0 ? logs.out : logs.back).push(ch);
          results.push(resultOf(m.itemId, d, before, after));
          const reason = m.value < 0 ? meta.deductReason : meta.restoreReason;
          const note = m.value < 0 ? meta.deductNote : meta.restoreNote;
          const ol = orderLots(d, before, after, taken[m.itemId], seoulDay(meta.at));
          taken[m.itemId] = ol.taken;
          tx.update(items(s).doc(m.itemId), { qty: after, qtyAt: ts, qtyBy: meta.by, ...lotField(ol.lots) });
          tx.set(items(s).doc(m.itemId).collection('history').doc(), { at: ts, delta: ch.value, before, after, reason, source: meta.source, by: meta.by, note, ...moveField(ol.moves) });
        }
        for (const [list, reason, note] of [[logs.out, meta.deductReason, meta.deductNote], [logs.back, meta.restoreReason, meta.restoreNote]]) {
          if (!list.length) continue;
          tx.set(store(s).collection('stockLogs').doc(), { source: meta.source, reason, by: meta.by, at: ts, note, orderId: meta.orderId, changes: list });
        }
        tx.set(lref, { applied: plan.next, ...ledgerLots(taken, plan.next), ...(frozen.length ? { frozen } : {}), at: ts, expireAt: Timestamp.fromMillis(meta.at + 14 * 24 * 3600 * 1000) });
        return { results, shorts };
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
          .map((c) => ({ itemId: String(c.itemId || ''), value: round3((Number(c.before) || 0) - (Number(c.after) || 0)), lots: c.lots }))
          .filter((c) => c.itemId && !c.itemId.includes('/') && c.value > 0);
        const docs = back.length ? await tx.getAll(...back.map((c) => items(s).doc(c.itemId))) : [];
        const results = [];
        const logChanges = [];
        const lots = new Map(); // 443차
        docs.forEach((d, i) => {
          if (!d.exists) return;
          const cur = d.data();
          if (beforeSplit(cur, L.at)) return; // 445차: 소분 사용을 바꾸기 전 주문
          const before = typeof cur.qty === 'number' ? cur.qty : 0;
          const after = round3(before + back[i].value);
          lots.set(back[i].itemId, orderLots(cur, before, after, back[i].lots, seoulDay(meta.at)));
          logChanges.push({ itemId: back[i].itemId, name: String(cur.name || ''), unit: String(cur.unit || ''), mode: 'add', value: back[i].value, before, after });
          results.push({
            id: back[i].itemId, name: String(cur.name || ''), unit: String(cur.unit || ''), before, after,
            minQty: typeof cur.minQty === 'number' ? cur.minQty : null, alertOn: cur.alertOn === true, lowAlertDay: cur.lowAlertDay || '',
          });
        });
        const note = `되돌림 · ${String(L.note || '')}`.slice(0, 100);
        for (const r of results) {
          tx.update(items(s).doc(r.id), { qty: r.after, qtyAt: ts, qtyBy: meta.by, ...lotField(lots.get(r.id).lots) });
          tx.set(items(s).doc(r.id).collection('history').doc(), {
            at: ts, delta: round3(r.after - r.before), before: r.before, after: r.after, reason: meta.reason, source: ORDER_SOURCE, by: meta.by, note, ...moveField(lots.get(r.id).moves),
          });
        }
        tx.update(logRef, { undoneAt: ts, undoneBy: meta.by });
        tx.set(store(s).collection('stockLogs').doc(), {
          source: ORDER_SOURCE, reason: meta.reason, by: meta.by, at: ts, note, orderId: String(L.orderId || ''), undoOf: logId, changes: logChanges,
        });
        return { results };
      });
    },
    async markLow(s, ids, day, field = 'lowAlertDay') {
      const batch = db.batch();
      for (const id of ids) batch.update(items(s).doc(id), { [field]: day });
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
  const setLots = (d, lots) => { if (lots && lots.length) d.lots = lots; else if (lots) delete d.lots; }; // 442차
  const st = { items: JSON.parse(JSON.stringify(seed)), logs: [], reports: [], history: {} }; // items: { store: { id: doc } }, history: { id: [..] }
  return {
    st,
    async getItem(s, id) {
      return (st.items[s] || {})[id] || null;
    },
    async applyQty(s, changes, meta) {
      const box = st.items[s] || {};
      const r = runQtyChanges(changes, (id) => box[id], { today: seoulDay(meta.at), reason: meta.reason });
      for (const x of r.sides) {
        const d = box[x.id];
        d[x.of ? 'packQty' : 'qty'] = x.after;
        d.qtyBy = meta.by;
        if (x.of) { if (x.lots) d.packs = x.lots; } else setLots(d, x.lots);
        const note = lotNote(meta.note, x.expires);
        if (x.before !== x.after) (st.history[x.id] ||= []).push({ delta: x.after - (x.before || 0), before: x.before, after: x.after, reason: meta.reason, by: meta.by, ...(note ? { note } : {}) });
      }
      if (r.results.length) st.logs.push({ ...meta, changes: r.logChanges });
      return r.results;
    },
    async changeLot(s, itemId, m) {
      const d = (st.items[s] || {})[itemId];
      if (!d) return { error: 'NO_ITEM' };
      const p = m.action === 'waste' ? planWaste(d, m.lotId ? { id: m.lotId } : { exp: m.expires }, m.qty) : planLabel(d, { id: m.lotId, exp: m.expires, on: seoulDay(m.at) }, m.qty);
      if (p.error) return p;
      setLots(d, p.lots);
      if (m.action === 'label') return { results: [] };
      d.qty = p.after;
      (st.history[itemId] ||= []).push({ delta: round3(p.after - p.before), before: p.before, after: p.after, reason: 'waste', by: m.by, note: lotNote('', m.expires) });
      return { results: [resultOf(itemId, d, p.before, p.after)] };
    },
    async markLow(s, ids, day, field = 'lowAlertDay') {
      for (const id of ids) st.items[s][id][field] = day;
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
        const ol = orderLots(d, before, after, [], seoulDay(meta.at));
        setLots(d, ol.lots);
        d.qty = after;
        logChanges.push({ itemId: c.itemId, name: d.name, unit: d.unit || '', mode: 'add', value: c.value, before, after, ...takenField(ol.taken) });
        results.push({ id: c.itemId, name: d.name, unit: d.unit || '', before, after, minQty: typeof d.minQty === 'number' ? d.minQty : null, alertOn: d.alertOn === true, lowAlertDay: d.lowAlertDay || '' });
      }
      if (results.length) st.logs.push({ id: `L${st.logs.length + 1}`, ...meta, changes: logChanges });
      return results;
    },
    // 313차 (시험용)
    posLink: {}, // { store: { mode, via } }
    stockMenus: {}, // { store: [{ id, stockUse }] }
    ledger: {}, // { store: { posOrderId: { applied } } }
    stockMenuReads: 0,
    async getPosLink(s) {
      return this.posLink[s] || null;
    },
    async markPosLines(s, atMs) {
      (this.posLink[s] ||= {}).linesAt = atMs;
    },
    async getStockMenus(s) {
      this.stockMenuReads++;
      return this.stockMenus[s] || [];
    },
    async applyPosLedger(s, posOrderId, wanted, meta) {
      const L = ((this.ledger[s] ||= {})[posOrderId] ||= { applied: {} });
      const plan = planPosLedger(wanted, L.applied, (id) => { const d = (st.items[s] || {})[id]; return d ? (typeof d.qty === 'number' ? d.qty : null) : undefined; });
      const results = [];
      for (const m of plan.moves) {
        const d = st.items[s][m.itemId];
        const before = d.qty;
        const after = Math.max(0, round3(before + m.value));
        if (after === before) continue;
        const ol = orderLots(d, before, after, (L.lots ||= {})[m.itemId], seoulDay(meta.at));
        L.lots[m.itemId] = ol.taken;
        setLots(d, ol.lots);
        d.qty = after;
        const reason = m.value < 0 ? meta.deductReason : meta.restoreReason;
        st.logs.push({ id: `L${st.logs.length + 1}`, source: meta.source, reason, by: meta.by, orderId: meta.orderId, note: m.value < 0 ? meta.deductNote : meta.restoreNote, changes: [{ itemId: m.itemId, value: after - before, before, after }] });
        results.push({ id: m.itemId, name: d.name, unit: d.unit || '', before, after, minQty: typeof d.minQty === 'number' ? d.minQty : null, alertOn: d.alertOn === true, lowAlertDay: d.lowAlertDay || '' });
      }
      L.applied = plan.next;
      return { results };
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
        setLots(d, orderLots(d, before, round3(before + v), c.lots, seoulDay(meta.at)).lots);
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

module.exports = { createStockLiveRoutes, createFirestoreStockLive, createMemoryStockLive, seoulDay, REASONS, orderStockChanges, orderNote, posStockWanted, planPosLedger };

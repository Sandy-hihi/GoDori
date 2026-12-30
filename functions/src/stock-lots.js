'use strict';
// 442·445차: 재고 로트 — 입고·소분 한 건 = 로트 하나 (메뉴얼 모음/재고 로트 설계서.md)
//   품목 문서에는 '남은 것'만: lots(사용 재고 = 소분, 소분 안 쓰는 상품은 입고 그대로) · packs(소분 전 재고, 소분 쓰는 상품만)
//     [{ id, exp: 'YYYY-MM-DD' | '', on: 들어온 날, qty }] — 유통기한 빠른 순, 같으면 먼저 들어온 순. exp '' = 유통기한 안 적음
//     다 쓰면 배열에서 빠짐(= 품절). 기록은 stock_items/{품목}/lots/{로트}(처음 수량)와 history에 남음
//   예전(442차) 로트는 id가 없음 → 'x날짜'를 id로 봄
//   ★총수량(qty·packQty)이 기준 — 로트는 총수량을 절대 바꾸지 않음(주문·포스 차감 계산은 예전 그대로)
//   ★로트 합 ≤ 총수량. 나머지는 '기록 없는 재고'(예전부터 있던 것·재고 조사로 늘어난 것)
//   빼는 순서: 기록 없는 재고 → 유통기한 안 적은 것 → 안 지난 것 중 빠른 날짜(FEFO, 같으면 먼저 들어온 것) → 지난 것.
//     모름을 먼저 빼는 까닭: 날짜 있는 재고를 먼저 뺀 것으로 치면 실제로는 남아 있는데 유통기한 알림이 사라짐(놓치는 쪽이 더 위험)
//     지난 것은 자동으로 쓰지 않고 [폐기 처리]를 기다림. 다만 그것밖에 안 남았으면 뺌(총수량을 맞춰야 하므로)
const LOT_MAX = 60;
const round3 = (n) => Math.round(n * 1000) / 1000;

function validDay(v) {
  if (typeof v !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(v)) return false;
  const d = new Date(`${v}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === v;
}

const byAge = (a, b) => (a.exp < b.exp ? -1 : a.exp > b.exp ? 1 : a.on < b.on ? -1 : a.on > b.on ? 1 : a.id < b.id ? -1 : a.id > b.id ? 1 : 0);

function cleanLots(raw) {
  const m = new Map();
  for (const l of Array.isArray(raw) ? raw : []) {
    if (!l || typeof l.qty !== 'number' || !Number.isFinite(l.qty) || l.qty <= 0) continue;
    const exp = validDay(l.exp) ? l.exp : '';
    const id = typeof l.id === 'string' && l.id ? l.id : exp ? `x${exp}` : '';
    if (!id) continue;
    const had = m.get(id);
    if (had) had.qty = round3(had.qty + l.qty);
    else m.set(id, { id, exp, on: validDay(l.on) ? l.on : '', qty: round3(l.qty) });
  }
  return [...m.values()].filter((l) => l.qty > 0).sort(byAge);
}

const sumLots = (lots) => round3(lots.reduce((n, l) => n + l.qty, 0));
const isDead = (l, today) => l.exp !== '' && l.exp < today;
const useOrder = (lots, today) => [...lots.filter((l) => !isDead(l, today)), ...lots.filter((l) => isDead(l, today))];

// order 순서대로 need만큼 덜어냄(lots를 직접 고침) → 못 덜어낸 양
function take(order, need) {
  let left = round3(need);
  for (const l of order) {
    if (left <= 0) break;
    const t = Math.min(l.qty, left);
    l.qty = round3(l.qty - t);
    left = round3(left - t);
  }
  return left;
}

// 수량이 before → after로 바뀔 때의 새 로트
//   add = 이번에 들어온 것 { id, exp, on } (늘 때만), back = 취소로 돌아오는 로트(443차), waste = 폐기로 뺌(지난 것부터)
function nextLots(raw, before, after, { today, add = null, waste = false, back = [] } = {}) {
  const lots = cleanLots(raw);
  if (!lots.length && !add && !back.length) return [];
  const total = typeof before === 'number' && before > 0 ? before : 0;
  if (sumLots(lots) > total) take(useOrder(lots, today), sumLots(lots) - total); // 어긋나 있으면 먼저 맞춤
  const delta = round3((after || 0) - total);
  if (delta > 0) {
    let left = delta;
    for (const b of add ? [{ ...add, qty: delta }] : cleanLots(back)) {
      const qty = Math.min(b.qty, left);
      if (qty > 0) lots.push({ ...b, qty }); // 같은 로트는 cleanLots가 합침
      left = round3(left - qty);
    }
  } else if (delta < 0) {
    let need = -delta;
    const unknown = Math.max(0, round3(total - sumLots(lots)));
    if (waste) need = take(lots.filter((l) => isDead(l, today)), need);
    need = round3(need - Math.min(unknown, need));
    take(useOrder(lots, today), need);
  }
  return cleanLots(lots).slice(0, LOT_MAX); // 넘치면 가장 먼 날짜가 '기록 없는 재고'로
}

function sameLots(raw, b) {
  const a = Array.isArray(raw) ? raw : [];
  return a.length === b.length && a.every((l, i) => l && l.id === b[i].id && l.exp === b[i].exp && l.on === b[i].on && l.qty === b[i].qty);
}
// 저장할 로트 | null(쓸 것 없음). 로트가 없는 품목은 늘 null → 예전과 똑같은 쓰기
const changed = (raw, next) => (sameLots(raw, next) ? null : next);
const lotChange = (doc, before, after, opts) => changed(doc && doc.lots, nextLots(doc && doc.lots, before, after, opts));

// 로트마다 얼마나 바뀌었나 [{ id, exp, on, d, left }] — history에 같이 적어 '변동 내역'·되돌리기에 씀
function diffLots(raw, next) {
  const a = new Map(cleanLots(raw).map((l) => [l.id, l]));
  const b = new Map(cleanLots(next).map((l) => [l.id, l]));
  const out = [];
  for (const l of [...a.values(), ...[...b.values()].filter((x) => !a.has(x.id))]) {
    const left = b.has(l.id) ? b.get(l.id).qty : 0;
    const d = round3(left - (a.has(l.id) ? a.get(l.id).qty : 0));
    if (d) out.push({ id: l.id, exp: l.exp, on: l.on, d, left });
  }
  return out;
}

// 443차: 주문이 뺄 때 어느 로트에서 뺐는지 적어 두었다가(taken) 취소하면 그 로트로 돌려놓음
//   → { lots: 바뀐 로트 | null, taken: 이 주문이 아직 빼 간 로트, moves }. 기록 없는 재고에서 뺀 몫은 적지 않음(뺀 양 − taken 합)
//   일부만 돌아오면(주문 개수를 줄임) 뺀 순서의 거꾸로 = 나중에 뺀 것부터
function orderLots(doc, before, after, taken, today) {
  const had = cleanLots(taken);
  if (after < before) {
    const next = nextLots(doc.lots, before, after, { today });
    const moves = diffLots(doc.lots, next);
    const used = moves.map((m) => ({ id: m.id, exp: m.exp, on: m.on, qty: -m.d }));
    take(used, Math.max(0, sumLots(used) - (before - after))); // 어긋난 로트를 맞추느라 준 몫은 뺌
    return { lots: changed(doc.lots, next), taken: cleanLots([...had, ...used]), moves };
  }
  const rest = had.map((l) => ({ ...l }));
  take(useOrder(rest, today).reverse(), after - before);
  const back = had.map((l, i) => ({ ...l, qty: round3(l.qty - rest[i].qty) }));
  const next = nextLots(doc.lots, before, after, { today, back });
  return { lots: changed(doc.lots, next), taken: cleanLots(rest), moves: diffLots(doc.lots, next) };
}

// side = { qty, lots } (소분 또는 소분 전). [폐기 처리] — 화면에서 본 개수와 다르면(그사이 주문·두 번 누름) 안 함
//   key = { id } (445차 앱) 또는 { exp } (442차 앱)
function planWaste(side, key, seenQty) {
  const lots = cleanLots(side.lots);
  const seen = round3(seenQty);
  const same = lots.filter((l) => (key.id ? l.id === key.id : l.exp === key.exp));
  if (!same.length) return { error: 'NO_LOT' };
  const lot = same.find((l) => l.qty === seen);
  if (!lot) return { error: 'CHANGED' };
  const before = typeof side.qty === 'number' ? side.qty : 0;
  const after = round3(before - Math.min(lot.qty, before));
  const next = nextLots(lots.filter((l) => l !== lot), after, after, { today: '' });
  return { before, after, lots: next, moves: diffLots(side.lots, next), exp: lot.exp };
}

// 이미 있는 재고(기록 없음)에 유통기한 붙이기 — 총수량은 그대로. add = { id, exp, on }
function planLabel(side, add, qty) {
  const lots = cleanLots(side.lots);
  const total = typeof side.qty === 'number' ? side.qty : 0;
  const unknown = Math.max(0, round3(total - sumLots(lots)));
  if (qty > unknown) return { error: 'TOO_MANY', unknown };
  if (lots.length >= LOT_MAX) return { error: 'FULL' };
  const next = cleanLots([...lots, { ...add, qty: round3(qty) }]);
  return { lots: next, moves: diffLots(side.lots, next) };
}

// 445차 소분: 소분 전 재고에서 유통기한이 가장 빠른 것 1개를 뜯어 소분 count개를 만듦
//   add = { id, exp: 소분 유통기한, on }. force = 소분 전 재고가 0이어도 소분만 등록
function planPortion(doc, { count, add, today, force = false }) {
  if (doc.split !== true) return { error: 'NOT_SPLIT' };
  const have = typeof doc.packQty === 'number' ? doc.packQty : 0;
  let pack = null;
  if (have >= 1) {
    const after = round3(have - 1);
    const next = nextLots(doc.packs, have, after, { today });
    const moves = diffLots(doc.packs, next);
    const exps = moves.map((m) => m.exp).filter(Boolean).sort();
    if (exps.length && exps[0] < today) return { error: 'EXPIRED', exp: exps[0] };
    if (exps.length && add.exp > exps[0]) return { error: 'TOO_LATE', exp: exps[0] };
    pack = { before: have, after, lots: changed(doc.packs, next), moves };
  } else if (!force) return { error: 'NO_PACK' };
  const before = typeof doc.qty === 'number' ? doc.qty : 0;
  const after = round3(before + count);
  const next = nextLots(doc.lots, before, after, { today, add });
  return { pack, use: { before: typeof doc.qty === 'number' ? doc.qty : null, after, lots: changed(doc.lots, next), moves: diffLots(doc.lots, next) } };
}

// 445차 되돌리기: 기록 h = { delta, lots: moves } 를 거꾸로. 늘었던 것을 되돌릴 땐 그 로트가 하나도 안 쓰였을 때만
function planRevert(side, h, today) {
  const before = typeof side.qty === 'number' ? side.qty : 0;
  const moves = Array.isArray(h.lots) ? h.lots : [];
  const after = round3(before - h.delta);
  if (h.delta < 0) {
    const back = moves.filter((m) => m.d < 0).map((m) => ({ id: m.id, exp: m.exp, on: m.on, qty: -m.d }));
    const next = nextLots(side.lots, before, after, { today, back });
    return { before, after, lots: changed(side.lots, next), moves: diffLots(side.lots, next) };
  }
  const lots = cleanLots(side.lots);
  const unknown = Math.max(0, round3(before - sumLots(lots)));
  const add = moves.filter((m) => m.d > 0);
  for (const m of add) {
    const l = lots.find((x) => x.id === m.id);
    if (!l || l.qty < m.d) return { error: 'USED' };
    l.qty = round3(l.qty - m.d);
  }
  if (after < 0 || round3(h.delta - add.reduce((n, m) => n + m.d, 0)) > unknown) return { error: 'USED' };
  const next = cleanLots(lots);
  return { before, after, lots: changed(side.lots, next), moves: diffLots(side.lots, next) };
}

module.exports = { LOT_MAX, round3, validDay, cleanLots, sumLots, nextLots, changed, lotChange, diffLots, orderLots, planWaste, planLabel, planPortion, planRevert };

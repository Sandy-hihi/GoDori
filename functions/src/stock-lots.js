'use strict';
// 442차: 재고 로트 — 품목 하나의 수량을 유통기한별로 나눠 적은 꼬리표 (메뉴얼 모음/재고 로트 설계서.md)
//   stock_items/{id}.lots = [{ exp: 'YYYY-MM-DD', qty }]  유통기한 빠른 순, 같은 날짜는 하나로 합침
//   ★총수량은 지금처럼 qty 하나가 기준 — 로트는 qty를 절대 바꾸지 않음(주문·포스 차감 계산은 예전 그대로).
//   ★로트 합 ≤ qty. 나머지(qty − 로트 합)는 '유통기한 모름' — 따로 저장하지 않음(로트가 없는 예전 품목 = 전부 모름)
//   빼는 순서: 유통기한 모름(먼저 있던 재고) → 안 지난 것 중 빠른 날짜(FEFO) → 지난 것.
//     모름을 먼저 빼는 까닭: 날짜 있는 재고를 먼저 뺀 것으로 치면 실제로는 남아 있는데 유통기한 알림이 사라짐(놓치는 쪽이 더 위험)
//     지난 것은 자동으로 쓰지 않고 [폐기 처리]를 기다림. 다만 그것밖에 안 남았으면 뺌(총수량을 맞춰야 하므로)
const LOT_MAX = 30;
const round3 = (n) => Math.round(n * 1000) / 1000;

function validDay(v) {
  if (typeof v !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(v)) return false;
  const d = new Date(`${v}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === v;
}

function cleanLots(raw) {
  const m = new Map();
  for (const l of Array.isArray(raw) ? raw : []) {
    if (!l || !validDay(l.exp) || typeof l.qty !== 'number' || !Number.isFinite(l.qty) || l.qty <= 0) continue;
    m.set(l.exp, round3((m.get(l.exp) || 0) + l.qty));
  }
  return [...m].filter(([, qty]) => qty > 0).map(([exp, qty]) => ({ exp, qty })).sort((a, b) => (a.exp < b.exp ? -1 : 1));
}

const sumLots = (lots) => round3(lots.reduce((n, l) => n + l.qty, 0));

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

// 수량이 before → after로 바뀔 때의 새 로트. back = 취소로 돌아오는 로트(443차), exp = 이번에 들어온 것의 유통기한(늘 때만), waste = 폐기로 뺌(지난 것부터)
function nextLots(raw, before, after, { today, exp = '', waste = false, back = [] } = {}) {
  const lots = cleanLots(raw);
  if (!lots.length && !exp && !back.length) return [];
  const total = typeof before === 'number' && before > 0 ? before : 0;
  const live = lots.filter((l) => l.exp >= today);
  const dead = lots.filter((l) => l.exp < today);
  if (sumLots(lots) > total) take([...live, ...dead], sumLots(lots) - total); // 어긋나 있으면 먼저 맞춤
  const delta = round3((after || 0) - total);
  if (delta > 0) {
    let left = delta;
    for (const b of validDay(exp) ? [{ exp, qty: delta }] : cleanLots(back)) {
      const qty = Math.min(b.qty, left);
      if (qty > 0) lots.push({ exp: b.exp, qty }); // 같은 날짜는 cleanLots가 합침
      left = round3(left - qty);
    }
  } else if (delta < 0) {
    let need = -delta;
    const unknown = Math.max(0, round3(total - sumLots(lots)));
    if (waste) need = take(dead, need);
    need = round3(need - Math.min(unknown, need));
    take([...live, ...dead], need);
  }
  return cleanLots(lots).slice(0, LOT_MAX); // 넘치면 가장 먼 날짜가 '모름'으로
}

function sameLots(a, b) {
  const x = Array.isArray(a) ? a : [];
  return x.length === b.length && x.every((l, i) => l && l.exp === b[i].exp && l.qty === b[i].qty);
}

// 바뀐 로트 목록 | null(쓸 것 없음). 로트가 없는 품목은 늘 null → 예전과 똑같은 쓰기
function lotChange(doc, before, after, opts) {
  const next = nextLots(doc && doc.lots, before, after, opts);
  return sameLots(doc && doc.lots, next) ? null : next;
}

// 443차: 주문이 뺄 때 어느 유통기한에서 뺐는지 적어 두었다가(taken) 취소하면 그 유통기한으로 돌려놓음
//   → { lots: 바뀐 로트 | null, taken: 이 주문이 아직 빼 간 로트 }. 유통기한 모름에서 뺀 몫은 적지 않음(뺀 양 − taken 합)
//   일부만 돌아오면(주문 개수를 줄임) 뺀 순서의 거꾸로 = 나중에 뺀 것부터
function orderLots(doc, before, after, taken, today) {
  const had = cleanLots(taken);
  if (after < before) {
    const next = nextLots(doc.lots, before, after, { today });
    const left = new Map(next.map((l) => [l.exp, l.qty]));
    const used = cleanLots(doc.lots).map((l) => ({ exp: l.exp, qty: round3(l.qty - (left.get(l.exp) || 0)) }));
    take(used, Math.max(0, sumLots(used) - (before - after))); // 어긋난 로트를 맞추느라 준 몫은 뺌
    return { lots: sameLots(doc.lots, next) ? null : next, taken: cleanLots([...had, ...used]) };
  }
  const rest = had.map((l) => ({ ...l }));
  take([...rest.filter((l) => l.exp >= today), ...rest.filter((l) => l.exp < today)].reverse(), after - before);
  const back = cleanLots(had.map((l, i) => ({ exp: l.exp, qty: round3(l.qty - rest[i].qty) })));
  return { lots: lotChange(doc, before, after, { today, back }), taken: cleanLots(rest) };
}

// [폐기 처리] 계획 — 화면에서 본 개수와 다르면(그사이 주문이 들어옴·두 번 누름) 안 함
function planWaste(doc, exp, seenQty) {
  const lots = cleanLots(doc.lots);
  const lot = lots.find((l) => l.exp === exp);
  if (!lot) return { error: 'NO_LOT' };
  const before = typeof doc.qty === 'number' ? doc.qty : 0;
  if (lot.qty !== round3(seenQty)) return { error: 'CHANGED' };
  const gone = Math.min(lot.qty, before);
  return { before, after: round3(before - gone), lots: nextLots(lots.filter((l) => l !== lot), round3(before - gone), round3(before - gone), { today: '' }) };
}

// 이미 있는 재고(유통기한 모름)에 유통기한 붙이기 — 총수량은 그대로
function planLabel(doc, exp, qty) {
  const lots = cleanLots(doc.lots);
  const total = typeof doc.qty === 'number' ? doc.qty : 0;
  const unknown = Math.max(0, round3(total - sumLots(lots)));
  if (qty > unknown) return { error: 'TOO_MANY', unknown };
  const same = lots.find((l) => l.exp === exp);
  if (!same && lots.length >= LOT_MAX) return { error: 'FULL' };
  if (same) same.qty = round3(same.qty + qty);
  else lots.push({ exp, qty: round3(qty) });
  return { lots: cleanLots(lots) };
}

module.exports = { LOT_MAX, validDay, cleanLots, sumLots, nextLots, lotChange, orderLots, planWaste, planLabel };

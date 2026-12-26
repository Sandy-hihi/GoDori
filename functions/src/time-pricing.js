'use strict';
// 377차: 시간 요금 계산 — 방 입실·인원 추가·퇴실(src/stay-routes.js)과 관리자 웹 '이용 요금' 미리보기가 같이 씀
//   설정: stores/{매장}/settings/timePricing (관리자 웹이 씀, 서버는 읽을 때마다 cleanPricing으로 다듬음)
//
//   요금제(plans)
//     time: 최소 청구 minMinutes(기본 60 — 일찍 나가도 이만큼), 그 뒤 unitMin(378차부터 요금제마다 — 없으면 매장 값, 기본 10)분 단위 올림(유예 graceMin분까지는 내림),
//           요금 = 시간 × hourPrice + 남은 단위 × unitPrice. cap(무제한 자동 전환): 요금이 무제한 요금 이상이거나(byPrice) afterMin분 이상이면 그 정액 요금제로
//     flat: 시간과 상관없이 price (ALL DAY PASS·보드트레인·제휴 모임·직원·게임 안 함 등)
//   손님 구분(guests): 입실할 때 사람마다 고름. 조건(rules: 요일·시간대 — 그 손님이 온 시각 기준)이 맞으면 그 요금제, 아니면 기본 요금제
//     예: 청소년 — 평일이면 '청소년 평일' 요금제, 주말이면 '일반'
//   늦게 온 인원은 자기가 온 시각부터 따로 계산 (사용자 결정 2026-12-14)
//
//   포스 줄(포스 연동 매장): 직원이 넣던 모양 그대로 — 시간 상품(0·1·2·3시간 …)에 분 옵션(00분·10분 …)을 고르고 수량 = 인원
//     예: 3명 × 1시간 30분 → '1시간' × 3 (30분). 연결된 시간 상품보다 길면 여러 줄로 나눔(3시간 + 1시간 …)
//     포스는 우리가 보낸 가격이 아니라 포스 상품 값으로 계산하므로, 포스 상품 목록이 있으면 포스 기준 합계도 같이 계산해 다르면 알려 줌

const MAX_PLANS = 20;
const MAX_GUESTS = 20;
const MAX_RULES = 10;
const MAX_HOURS = 24;
const ID_RE = /^[A-Za-z0-9_-]{1,24}$/;
const POS_ID_RE = /^\d{1,19}$/;

const int = (v, min, max, dflt) => {
  const n = typeof v === 'number' ? v : parseInt(String(v == null ? '' : v), 10);
  if (!Number.isFinite(n)) return dflt;
  return Math.min(max, Math.max(min, Math.trunc(n)));
};
const text = (v, n) => String(v == null ? '' : v).replace(/\s+/g, ' ').trim().slice(0, n);
// 포스 선택지 값 (toss.js choicePrice와 같음 — 상품 목록 모양이 priceValue·price{priceValue}·price 여러 가지)
const choicePrice = (c) => {
  const v = c && (c.priceValue != null ? c.priceValue : c.price && typeof c.price === 'object' ? c.price.priceValue : c.price);
  const n = Number(v);
  return Number.isFinite(n) ? Math.max(0, Math.trunc(n)) : 0;
};
const posId = (v) => (v != null && POS_ID_RE.test(String(v)) ? String(v) : null);
const hhmm = (v) => (/^([01]\d|2[0-3]):[0-5]\d$/.test(String(v || '')) ? String(v) : '');
const minOf = (s) => (s ? Number(s.slice(0, 2)) * 60 + Number(s.slice(3, 5)) : null);

function cleanPlan(p, storeUnit) {
  if (!p || typeof p !== 'object' || !ID_RE.test(String(p.id || ''))) return null;
  // 378차: 추가 요금 단위를 요금제마다 (60을 나누는 값만, 아니면 매장 값)
  const ownUnit = int(p.unitMin, 1, 60, 0);
  const unitMin = ownUnit && 60 % ownUnit === 0 ? ownUnit : storeUnit;
  const kind = p.kind === 'flat' ? 'flat' : 'time';
  const base = { id: String(p.id), name: text(p.name, 30) || '요금제', kind };
  const pos = p.pos && typeof p.pos === 'object' ? p.pos : {};
  if (kind === 'flat') {
    return { ...base, price: int(p.price, 0, 10000000, 0), pos: { itemId: posId(pos.itemId) } };
  }
  const hours = {};
  const rawHours = pos.hours && typeof pos.hours === 'object' ? pos.hours : {};
  for (const [k, v] of Object.entries(rawHours)) {
    const h = int(k, 0, MAX_HOURS, -1);
    if (h >= 0 && String(h) === String(k) && posId(v)) hours[h] = posId(v);
  }
  const choices = {};
  // 381차: total = 선택지가 '총 시간'(1시간·1시간 30분·…·6시간)인 상품 하나 — 선택지 키가 총 분(60·90·…), 아니면 분 옵션(0~59)
  const total = pos.total === true;
  const rawChoices = pos.choices && typeof pos.choices === 'object' ? pos.choices : {};
  for (const [k, v] of Object.entries(rawChoices)) {
    const m = int(k, 0, total ? 24 * 60 : 59, -1);
    if (m >= 0 && String(m) === String(k) && m % unitMin === 0 && posId(v)) choices[m] = posId(v);
  }
  const cap = p.cap && typeof p.cap === 'object' ? p.cap : {};
  return {
    ...base,
    // 검사 2: 최소 시간은 계산 단위의 배수로 올림 (단위 60분·최소 30분 → 60분) — 반 단위 금액·연결 못 하는 분 옵션 막기
    unitMin,
    minMinutes: Math.ceil(int(p.minMinutes, 0, 600, 60) / unitMin) * unitMin,
    hourPrice: int(p.hourPrice, 0, 10000000, 0),
    unitPrice: int(p.unitPrice, 0, 10000000, 0),
    cap: {
      planId: ID_RE.test(String(cap.planId || '')) ? String(cap.planId) : null,
      byPrice: cap.byPrice !== false,
      afterMin: cap.afterMin == null || cap.afterMin === '' ? null : int(cap.afterMin, 1, 24 * 60, null),
    },
    pos: { hours, optionId: posId(pos.optionId), choices, total },
  };
}

/// 설정 다듬기 — 모르는 칸·틀린 값은 버리고 기본값. 요금제·손님 구분이 없으면 enabled false
function cleanPricing(raw) {
  const r = raw && typeof raw === 'object' ? raw : {};
  let unitMin = int(r.unitMin, 1, 60, 10);
  if (60 % unitMin !== 0) unitMin = 10;
  const graceMin = int(r.graceMin, 0, 59, 0); // 378차: 요금제마다 단위가 달라 계산할 때 그 단위보다 작게 맞춤
  const plans = [];
  for (const p of (Array.isArray(r.plans) ? r.plans : []).slice(0, MAX_PLANS)) {
    const c = cleanPlan(p, unitMin);
    if (c && !plans.some((x) => x.id === c.id)) plans.push(c);
  }
  const planIds = new Set(plans.map((p) => p.id));
  for (const p of plans) {
    // 무제한 전환은 정액 요금제로만, 자기 자신 X
    if (p.kind === 'time' && p.cap.planId && (!planIds.has(p.cap.planId) || plans.find((x) => x.id === p.cap.planId).kind !== 'flat')) p.cap.planId = null;
  }
  const guests = [];
  for (const g of (Array.isArray(r.guests) ? r.guests : []).slice(0, MAX_GUESTS)) {
    if (!g || typeof g !== 'object' || !ID_RE.test(String(g.id || '')) || !planIds.has(String(g.plan || ''))) continue;
    if (guests.some((x) => x.id === String(g.id))) continue;
    const rules = [];
    for (const rule of (Array.isArray(g.rules) ? g.rules : []).slice(0, MAX_RULES)) {
      if (!rule || !planIds.has(String(rule.plan || ''))) continue;
      const days = [...new Set((Array.isArray(rule.days) ? rule.days : []).map((d) => int(d, 1, 7, 0)).filter((d) => d >= 1))].sort();
      const from = hhmm(rule.from);
      const to = hhmm(rule.to);
      rules.push({ days, from, to, plan: String(rule.plan) });
    }
    const gp = g.pos && typeof g.pos === 'object' ? g.pos : {}; // 380차: 손님 구분마다 입실 상품(0원 '인원'·'청소년' 등) · 늦게 온 사람 상품
    // 390차: 이 손님 구분을 고를 수 있는 때(요일·시간대 — 온 시각 기준). 없으면 언제나
    const sh = g.show && typeof g.show === 'object' ? g.show : null;
    const show = sh ? {
      days: [...new Set((Array.isArray(sh.days) ? sh.days : []).map((d) => int(d, 1, 7, 0)).filter((d) => d >= 1))].sort(),
      from: hhmm(sh.from), to: hhmm(sh.to),
    } : null;
    guests.push({
      id: String(g.id), name: text(g.name, 20) || '손님', plan: String(g.plan), rules, pos: { first: posId(gp.first), extra: posId(gp.extra) },
      show: show && (show.days.length || show.from || show.to) ? show : null,
    });
  }
  const cp = r.countPos && typeof r.countPos === 'object' ? r.countPos : {};
  return {
    enabled: r.enabled !== false && plans.length > 0 && guests.length > 0,
    sendOnCheckin: r.sendOnCheckin !== false, // 380차: 입실할 때 포스에 인원·정액 상품을 바로 넣기 (포스 플러그인 매장만)
    unitMin,
    graceMin,
    plans,
    guests,
    countPos: { first: posId(cp.first), extra: posId(cp.extra) },
  };
}

// 한국 시각 → { day: 1(월)~7(일), min: 0~1439 }
function kstParts(ms) {
  const k = new Date(ms + 9 * 3600 * 1000);
  const wd = k.getUTCDay(); // 0 = 일
  return { day: wd === 0 ? 7 : wd, min: k.getUTCHours() * 60 + k.getUTCMinutes() };
}

function ruleMatches(rule, atMs) {
  const { day, min } = kstParts(atMs);
  const f = minOf(rule.from);
  const t = minOf(rule.to);
  const okDay = (d) => !rule.days.length || rule.days.includes(d);
  if (f == null && t == null) return okDay(day);
  const from = f == null ? 0 : f;
  const to = t == null ? 24 * 60 : t;
  if (from <= to) return okDay(day) && min >= from && min < to;
  // 밤을 넘는 시간대(예: 금 22:00~02:00) — 자정 넘은 부분은 전날 요일로 봄 (토 01:00 = 금요일 밤)
  if (min >= from) return okDay(day);
  if (min < to) return okDay(day === 1 ? 7 : day - 1);
  return false;
}

/// 그 손님 구분이 [atMs]에 온 사람에게 쓸 요금제
function planFor(pricing, guestId, atMs) {
  const g = pricing.guests.find((x) => x.id === guestId);
  if (!g) return null;
  const rule = g.rules.find((r) => ruleMatches(r, atMs));
  const id = rule ? rule.plan : g.plan;
  return pricing.plans.find((p) => p.id === id) || null;
}

/// 청구 분 — 최소 청구(minMinutes) 뒤 unitMin 단위 올림(유예 graceMin 이하 나머지는 내림)
function billedMinutes(elapsedMin, plan, pricing) {
  const e = Math.max(0, Math.floor(elapsedMin));
  if (e <= plan.minMinutes) return plan.minMinutes;
  const unit = plan.unitMin || pricing.unitMin;
  const grace = Math.min(pricing.graceMin, unit - 1);
  let units = Math.floor(e / unit);
  if (e % unit > grace) units += 1;
  return Math.max(plan.minMinutes, units * unit);
}

function timeAmount(billed, plan, pricing) {
  return Math.floor(billed / 60) * plan.hourPrice + ((billed % 60) / (plan.unitMin || pricing.unitMin)) * plan.unitPrice;
}

/// 한 사람 몫 — { plan(실제로 쓴 요금제), billed, amount, capped }
function personCharge(pricing, plan, elapsedMin) {
  if (plan.kind === 'flat') return { plan, billed: null, amount: plan.price, capped: false };
  const billed = billedMinutes(elapsedMin, plan, pricing);
  const amount = timeAmount(billed, plan, pricing);
  const capPlan = plan.cap.planId ? pricing.plans.find((p) => p.id === plan.cap.planId && p.kind === 'flat' && p.price > 0) : null; // 검사 3: 0원 정액은 전환 안 함
  // 검사 5: 시간 기준 전환은 올림한 청구 시간이 아니라 실제 머문 시간이 기준 시간을 '넘으면'
  const stayed = Math.max(0, Math.floor(elapsedMin));
  if (capPlan && ((plan.cap.byPrice && amount >= capPlan.price) || (plan.cap.afterMin != null && stayed > plan.cap.afterMin))) {
    return { plan: capPlan, billed, amount: capPlan.price, capped: true, from: plan };
  }
  return { plan, billed, amount, capped: false };
}

const durText = (m) => (m == null ? '' : `${Math.floor(m / 60)}시간${m % 60 ? ` ${m % 60}분` : ''}`);

/// 계산 — groups: [{ id, atMs, people: { 손님 구분 ID: 인원 } }] (온 순서), nowMs = 퇴실(계산) 시각
///   → { ok, error?, total, groups: [{ id, atMs, elapsedMin, items: [{ guestId, guestName, planId, planName, kind, qty, billed, unitAmount, amount, capped, capFrom }] }] }
function quoteStay(pricing, groups, nowMs) {
  if (!pricing.enabled) return { ok: false, error: '이용 요금 설정이 아직 없어요. 관리자 웹 \'이용 요금\'에서 요금제와 손님 구분을 만들어 주세요.', total: 0, groups: [] };
  let total = 0;
  const out = [];
  for (const g of groups) {
    const elapsedMin = Math.max(0, Math.floor((nowMs - g.atMs) / 60000));
    const items = [];
    for (const [guestId, n] of Object.entries(g.people || {})) {
      const qty = int(n, 0, 99, 0);
      if (!qty) continue;
      const guest = pricing.guests.find((x) => x.id === guestId);
      const plan = planFor(pricing, guestId, g.atMs);
      if (!guest || !plan) {
        return { ok: false, error: `손님 구분 '${guest ? guest.name : guestId}'의 요금제를 찾지 못했어요. 이용 요금 설정을 확인해 주세요.`, total: 0, groups: [] };
      }
      const c = personCharge(pricing, plan, elapsedMin);
      items.push({
        guestId, guestName: guest.name, planId: c.plan.id, planName: c.plan.name, kind: c.plan.kind, qty,
        billed: c.billed, unitAmount: c.amount, amount: c.amount * qty, capped: c.capped, capFrom: c.capped ? c.from.name : null,
      });
      total += c.amount * qty;
    }
    out.push({ id: g.id, atMs: g.atMs, elapsedMin, items });
  }
  return { ok: true, total, groups: out };
}

/// 시간 h를 연결된 시간 상품들로 나눔 — 정확히 있으면 하나, 없으면 큰 것부터(1시간 이상). 못 만들면 null
function splitHours(h, hours) {
  if (hours[h] != null) return [h];
  const keys = Object.keys(hours).map(Number).filter((k) => k >= 1).sort((a, b) => b - a);
  const parts = [];
  let left = h;
  while (left > 0) {
    if (hours[left] != null) {
      parts.push(left);
      left = 0;
      break;
    }
    const k = keys.find((x) => x <= left);
    if (k == null) return null;
    parts.push(k);
    left -= k;
  }
  return parts.length ? parts : null;
}

/// 포스에 넣을 줄 — quote 결과 → { lines: [{ itemId, qty, optionId?, choiceId?, label }], problems: [], posTotal?, posAmountOk? }
///   catalogById(Map 포스 상품 ID → 상품)가 있으면 포스 값으로 합계를 계산해 우리 계산과 비교
function stayPosLines(pricing, quote, catalogById = null, sentByGroup = {}) {
  const lines = [];
  const problems = [];
  let already = 0; // 380차: 입실 때 포스에 이미 넣은 정액 금액
  // 인원 세기 상품(0원 — '인원'·'청소년'·'추가 인원' 등): 380차부터 손님 구분마다(없으면 매장 공통), 첫 묶음 first · 늦게 온 묶음 extra.
  //   입실 때 포스에 이미 넣은 사람(sentByGroup)은 빼고
  const counts = new Map();
  quote.groups.forEach((g, i) => {
    const sent = sentByGroup[g.id] || null;
    for (const x of g.items) {
      const left = Math.max(0, x.qty - (sent ? Number(sent.people[x.guestId]) || 0 : 0));
      const guest = pricing.guests.find((y) => y.id === x.guestId);
      const id = guest ? countItemFor(pricing, guest, i === 0) : null;
      if (!id || !left) continue;
      const name = i === 0 ? (guest.pos.first ? guest.name : '인원') : (guest.pos.extra || guest.pos.first ? `${guest.name} 추가` : '추가 인원');
      const c = counts.get(id);
      if (c) c.qty += left;
      else counts.set(id, { itemId: id, qty: left, name });
    }
  });
  for (const c of counts.values()) lines.push({ itemId: c.itemId, qty: c.qty, label: `${c.name} × ${c.qty}` });
  // 요금 줄 — 같은 요금제·같은 청구 시간은 합침. 입실 때 정액 상품으로 이미 넣은 사람은 뺌
  const merged = new Map();
  for (const g of quote.groups) {
    const sent = sentByGroup[g.id] || null;
    for (const x of g.items) {
      // 380차 검사: 입실 때 넣은 요금제와 지금 요금제가 다르면(설정이 바뀜) 자동으로 못 맞춤 — 포스로 보내기 막고 직원이 맞춤
      if (sent && sent.plans[x.guestId]) {
        const base = planFor(pricing, x.guestId, g.atMs);
        if (base && base.id !== sent.plans[x.guestId]) {
          const was = pricing.plans.find((p) => p.id === sent.plans[x.guestId]);
          problems.push(`입실 뒤 요금 설정이 바뀌어 '${x.guestName}' 손님이 입실 때 '${was ? was.name : '예전 요금제'}'로 들어갔는데 지금은 '${base.name}'이에요 — 포스에서 직접 맞춰 주세요.`);
        }
      }
      const skip = sent && x.kind === 'flat' && !x.capped && sent.plans[x.guestId] === x.planId ? Math.min(x.qty, Number(sent.people[x.guestId]) || 0) : 0;
      already += skip * x.unitAmount;
      const qty = x.qty - skip;
      if (!qty) continue;
      const key = `${x.planId}|${x.kind === 'flat' ? '' : x.billed}`;
      const m = merged.get(key);
      if (m) m.qty += qty;
      else merged.set(key, { ...x, qty });
    }
  }
  for (const x of merged.values()) {
    const plan = pricing.plans.find((p) => p.id === x.planId);
    // 440차: 1인 요금이 0원인 시간 요금 줄(예: '직원' 0원 시간 요금제)은 포스에 넣지 않음 — 넣어도 0원이고, 분 옵션 연결이 없어 퇴실을 막던 문제.
    //   0원 정액은 포스 상품을 연결해 둔 경우만 넣음(직원 표시용으로 일부러 연결한 매장), 연결이 없으면 그냥 건너뜀
    if (!x.unitAmount && (plan.kind !== 'flat' || !plan.pos.itemId)) continue;
    if (plan.kind === 'flat') {
      if (!plan.pos.itemId) problems.push(`'${plan.name}' 요금제에 포스 상품이 연결되지 않았어요.`);
      else lines.push({ itemId: plan.pos.itemId, qty: x.qty, label: `${plan.name} × ${x.qty}` });
      continue;
    }
    // 381차: 선택지가 총 시간인 상품 — 상품 하나 + 그 시간 선택지 (예: '청소년' + '1시간 30분')
    if (plan.pos.total) {
      const itemId = plan.pos.hours[1] || Object.values(plan.pos.hours)[0] || null;
      const choiceId = plan.pos.optionId ? plan.pos.choices[x.billed] : null;
      if (!itemId) problems.push(`'${plan.name}' 요금제에 포스 상품이 연결되지 않았어요.`);
      else if (plan.pos.optionId && choiceId == null) problems.push(`'${plan.name}' 요금제의 포스 상품에 ${durText(x.billed)} 선택지가 없어요.`);
      else {
        lines.push({
          itemId, qty: x.qty, ...(choiceId != null ? { optionId: plan.pos.optionId, choiceId } : {}),
          label: `${plan.name} ${durText(x.billed)} × ${x.qty}`,
        });
      }
      continue;
    }
    const h = Math.floor(x.billed / 60);
    const rem = x.billed % 60;
    const parts = splitHours(h, plan.pos.hours);
    if (!parts) {
      problems.push(`'${plan.name}' 요금제에 ${h}시간을 넣을 포스 시간 상품이 연결되지 않았어요.`);
      continue;
    }
    if (rem && (!plan.pos.optionId || plan.pos.choices[rem] == null)) {
      problems.push(`'${plan.name}' 요금제에 ${rem}분 옵션이 연결되지 않았어요.`);
      continue;
    }
    parts.forEach((ph, i) => {
      const last = i === parts.length - 1;
      const m = last ? rem : 0;
      const choiceId = plan.pos.optionId ? plan.pos.choices[m] : null;
      lines.push({
        itemId: plan.pos.hours[ph], qty: x.qty, ...(choiceId != null ? { optionId: plan.pos.optionId, choiceId } : {}),
        label: `${plan.name} ${ph}시간${m ? ` ${m}분` : ''} × ${x.qty}`,
      });
    });
  }
  const out = { lines, problems, already };
  if (catalogById) {
    let posTotal = 0;
    for (const l of lines) {
      const item = catalogById.get(String(l.itemId));
      if (!item) {
        problems.push(`연결한 포스 상품(${l.label})이 포스에 없어요.`);
        continue;
      }
      let unit = Number(item.price && item.price.priceValue) || 0;
      if (l.optionId) {
        const opt = (item.options || []).find((o) => String(o.id) === String(l.optionId));
        const ch = opt && (opt.choices || []).find((c) => String(c.id) === String(l.choiceId));
        if (!ch) problems.push(`연결한 포스 옵션(${l.label})이 포스에 없어요.`);
        else unit += choicePrice(ch);
      }
      posTotal += unit * l.qty;
    }
    out.posTotal = posTotal;
    out.posAmountOk = posTotal === quote.total - already;
  }
  return out;
}

/// 380차: 인원(0원) 상품 — 손님 구분 것이 먼저, 없으면 매장 공통. 늦게 온 사람은 extra(없으면 first)
function countItemFor(pricing, guest, isFirst) {
  const gp = guest.pos || {};
  const c = pricing.countPos || {};
  return isFirst ? gp.first || c.first || null : gp.extra || gp.first || c.extra || c.first || null;
}

/// 380차: 입실할 때 포스에 넣을 줄 — 정액 요금제 손님은 정액 상품, 시간 요금제 손님은 인원(0원) 상품
///   people: { 손님 구분 ID: 인원 }, atMs: 온 시각(요금제 고르기), isFirst: 첫 묶음인지
///   → { lines: [{ itemId, qty, label }], problems, plans: { 손님 구분 ID: 요금제 ID }, flatAmount }
function checkinPosLines(pricing, people, atMs, isFirst) {
  const byItem = new Map();
  const problems = [];
  const plans = {};
  let flatAmount = 0;
  for (const [guestId, n] of Object.entries(people || {})) {
    const qty = int(n, 0, 99, 0);
    if (!qty) continue;
    const guest = pricing.guests.find((x) => x.id === guestId);
    const plan = planFor(pricing, guestId, atMs);
    if (!guest || !plan) {
      problems.push(`손님 구분 '${guest ? guest.name : guestId}'의 요금제를 찾지 못했어요.`);
      continue;
    }
    plans[guestId] = plan.id;
    let itemId;
    let name;
    if (plan.kind === 'flat') {
      if (!plan.pos.itemId) {
        problems.push(`'${plan.name}' 요금제에 포스 상품이 연결되지 않았어요.`);
        continue;
      }
      itemId = plan.pos.itemId;
      name = plan.name;
      flatAmount += plan.price * qty;
    } else {
      itemId = countItemFor(pricing, guest, isFirst);
      if (!itemId) continue; // 인원 상품을 안 쓰는 매장
      name = isFirst ? (guest.pos.first ? guest.name : '인원') : (guest.pos.extra || guest.pos.first ? `${guest.name} 추가` : '추가 인원');
    }
    const m = byItem.get(itemId);
    if (m) m.qty += qty;
    else byItem.set(itemId, { itemId, qty, name });
  }
  return { lines: [...byItem.values()].map((l) => ({ itemId: l.itemId, qty: l.qty, label: `${l.name} × ${l.qty}` })), problems, plans, flatAmount };
}

/// 390차: 손님 구분을 [atMs]에 온 사람에게 고를 수 있는지 (요일·시간대 — 밤을 넘기면 자정 뒤는 전날 요일)
function guestAvailable(guest, atMs) {
  return !guest || !guest.show || ruleMatches(guest.show, atMs);
}

module.exports = {
  guestAvailable,
  checkinPosLines, countItemFor,
  cleanPricing, quoteStay, stayPosLines, planFor, billedMinutes, personCharge, splitHours, kstParts, durText,
};

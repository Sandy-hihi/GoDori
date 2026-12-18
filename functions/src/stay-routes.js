'use strict';
// 377차: 방 입실·인원 추가·퇴실 + 시간 요금 자동 계산 (관리자 패드 '방 현황판' 탭·관리자 웹 방 현황판)
//   입실 기록: stores/{매장}/roomStatus/{방}.stay = { v, startedAt(ms), groups: [{ id, at(ms), people: { 손님 구분 ID: 인원 } }] }
//     — 방 현황판이 이미 roomStatus를 구독하므로 읽기가 늘지 않음. 서버만 씀(이 파일). 토스 정산·'방 비우기'는 merge라 stay를 안 지움
//     — 퇴실하면 stay를 지우고 stayLast(마지막 퇴실 요약)를 남김
//   요금: src/time-pricing.js (설정 = settings/timePricing, 관리자 웹 '이용 요금')
//   포스: 토스 POS 연동 + 포스 플러그인(진짜 포스) 매장만 퇴실 때 그 방 포스 테이블에 시간 요금 줄을 넣음
//     — 주문 문서(kind 'stay', posLines = 포스 상품 ID 그대로)를 'queued'로 만들면 플러그인이 패드 주문처럼 가져가 테이블에 덧붙임(toss-routes pluginPoll)
//     — 그 밖(연동 안 함·가짜 포스·Open API 방식·연결 부족)은 금액과 넣을 줄만 보여 주고 직원이 포스에 직접 입력(manual)
//   API (관리자만 — 관리자 패드(방 0)·관리자 웹)
//     POST /api/stay/checkin  { room, people, minutesAgo? }        입실(방이 비어 있으면) 또는 인원 추가(이미 입실한 방 — 그 사람은 지금부터 따로 계산)
//     POST /api/stay/group    { room, groupId, people, minutesAgo? } 인원·온 시각 고치기(인원이 모두 0이면 그 묶음 지움)
//     POST /api/stay/cancel   { room }                              입실 취소(요금 없이 지움)
//     POST /api/stay/quote    { room }                              지금 퇴실하면 얼마인지 + 포스 줄
//     POST /api/stay/checkout { room, atMs, v, send }               계산 창에서 본 그 시각(atMs)·그 입실 기록(v)으로 퇴실 — send면 포스로
//     POST /api/stay/preview  { pricing, groups: [{ elapsedMin, people, daysAgo?, at? }] }  관리자 웹 설정 미리보기(저장 전 설정으로)
//   비용: 입실·추가·고치기·퇴실마다 roomStatus 쓰기 1(+읽기 1), 퇴실·계산 때 설정 읽기 1, 포스로 보내면 주문 문서 쓰기 1. 포스 상품 목록은 toss-routes 1분 기억

const { cleanPricing, quoteStay, stayPosLines, checkinPosLines, planFor, guestAvailable } = require('./time-pricing');

const MAX_PEOPLE = 99;
const MAX_GROUPS = 20;
const MAX_AGO_MIN = 12 * 60;
const QUOTE_FRESH_MS = 15 * 60 * 1000; // 계산 창을 띄운 뒤 15분 안에 퇴실을 눌러야 그 시각으로 (그보다 오래면 다시 계산)

function cleanPeople(raw, pricing) {
  const out = {};
  if (!raw || typeof raw !== 'object') return out;
  for (const [k, v] of Object.entries(raw)) {
    if (!pricing.guests.some((g) => g.id === k)) continue;
    const n = Math.trunc(Number(v));
    if (Number.isFinite(n) && n > 0) out[k] = Math.min(MAX_PEOPLE, n);
  }
  return out;
}
const peopleCount = (p) => Object.values(p || {}).reduce((s, n) => s + (Number(n) || 0), 0);

function seoulTime(ms) {
  const k = new Date(ms + 9 * 3600 * 1000);
  const two = (n) => String(n).padStart(2, '0');
  return `${two(k.getUTCHours())}:${two(k.getUTCMinutes())}`;
}

const dur = (m) => (m == null ? '' : `${Math.floor(m / 60)}시간${m % 60 ? ` ${m % 60}분` : ''}`);

// 주문 기록·포스 메모에 남길 한 줄씩 — '일반 3명 · 2시간 10분 · 15,600원'
function quoteText(quote) {
  const lines = [];
  for (const g of quote.groups) {
    for (const x of g.items) {
      lines.push(`${x.guestName}${x.planName !== x.guestName ? `(${x.planName})` : ''} ${x.qty}명${x.billed != null && x.kind === 'time' ? ` · ${dur(x.billed)}` : ''}`
        + `${x.capped ? ` · ${x.capFrom}→${x.planName}` : ''} · ${x.amount.toLocaleString('ko-KR')}원`);
    }
  }
  return lines;
}

/// data: { getPricing(s), getStay(s, room) → stay|null, updateStay(s, room, fn(stay) → { stay, result }), finishStay(s, room, v, { last, order }) → { ok, orderId?, conflict? } }
/// toss: { stayPos(storeId) → { mode: 'plugin'|'manual', reason, catalogById? }, markQueued(storeId) } | null
function createStayRoutes({ data, toss = null, now = () => Date.now(), httpError, newId = () => Math.random().toString(36).slice(2, 10) }) {
  const bad = (msg) => httpError(400, 'INVALID', msg);

  function roomOf(body) {
    const n = Math.trunc(Number(body.room));
    if (!Number.isFinite(n) || n < 1 || n > 999) throw bad('방 번호가 올바르지 않아요.');
    return n;
  }
  function agoOf(body) {
    const n = body.minutesAgo == null ? 0 : Math.trunc(Number(body.minutesAgo));
    if (!Number.isFinite(n) || n < 0 || n > MAX_AGO_MIN) throw bad('온 시각이 올바르지 않아요. (12시간 전까지)');
    return n;
  }
  async function pricingOf(storeId) {
    const p = cleanPricing(await data.getPricing(storeId));
    if (!p.enabled) throw httpError(409, 'NO_PRICING', "이용 요금 설정이 아직 없어요. 관리자 웹 '이용 요금'에서 요금제와 손님 구분을 만들어 주세요.");
    return p;
  }

  const linkOf = (storeId) => (toss ? toss.stayPos(storeId).catch((e) => ({ mode: 'manual', failed: true, reason: `포스 연결을 확인하지 못했어요: ${e && e.message}` })) : Promise.resolve({ mode: 'manual', reason: '' }));

  /// 380차: 입실 때 포스에 넣은 것 — { 묶음 ID: { people, plans } } + 아직 포스에 안 들어간(대기·실패) 입실 주문이 있는지
  async function sentOf(storeId, stay, pricing) {
    const sentByGroup = {};
    const already = [];
    const ids = [];
    (stay && Array.isArray(stay.groups) ? stay.groups : []).forEach((g, i) => {
      const s = g && g.sent;
      if (!s || !s.people) return;
      sentByGroup[String(g.id)] = { people: s.people, plans: s.plans || {} };
      for (const id of Array.isArray(s.orders) ? s.orders : []) ids.push(String(id));
      already.push(...checkinPosLines(pricing, s.people, Number(g.at), i === 0).lines.map((l) => l.label));
    });
    let pending = 0;
    let dismissed = 0;
    if (ids.length && data.getOrderStates) {
      const states = await data.getOrderStates(storeId, ids);
      // 포스에 들어감(sent)·관리자가 지움(dismissed = 직원이 직접 처리)이 아니면 아직
      pending = ids.filter((id) => !['sent', 'dismissed'].includes(states[id] || 'sent')).length;
      dismissed = ids.filter((id) => states[id] === 'dismissed').length;
    }
    return { sentByGroup, already, pending, dismissed };
  }

  async function posFor(storeId, pricing, quote, sent = { sentByGroup: {}, already: [], pending: 0 }) {
    const link = await linkOf(storeId);
    const built = stayPosLines(pricing, quote, link.catalogById || null, sent.sentByGroup);
    const nothing = !built.problems.length && built.lines.length === 0; // 380차: 입실 때 다 넣어서 더 넣을 게 없음
    const pendingMsg = sent.pending ? `입실 때 포스로 보낸 주문 ${sent.pending}건이 아직 포스에 안 들어갔어요 — 위 '포스로 보내지 못한 주문'에서 [다시] 보내거나 포스에 직접 넣은 뒤 다시 계산해 주세요.` : '';
    const canSend = link.mode === 'plugin' && !built.problems.length && built.lines.length > 0 && !sent.pending;
    return {
      mode: link.mode,
      canSend,
      nothing: nothing && !sent.pending,
      reason: link.mode !== 'plugin' ? link.reason || '' : [pendingMsg, ...built.problems].filter(Boolean).join(' '),
      lines: built.lines.map((l) => ({ label: l.label, qty: l.qty })),
      already: sent.already,
      // 380차 검사: 관리자가 지운 입실 주문 — 포스에 직접 넣었는지 직원이 확인
      alreadyNote: sent.dismissed ? `입실 주문 ${sent.dismissed}건은 '포스로 보내지 못한 주문'에서 지웠어요 — 그 상품을 포스에 직접 넣었는지 확인해 주세요.` : '',
      alreadyAmount: built.already || 0,
      raw: built.lines,
      posTotal: built.posTotal == null ? null : built.posTotal,
      posAmountOk: built.posAmountOk == null ? null : built.posAmountOk,
    };
  }

  /// 380차: 입실(인원 추가)할 때 포스로 넣을 주문 — 포스 플러그인 매장 + '입실할 때 바로 넣기'일 때만. 넣을 게 없으면 null
  function checkinOrder(pricing, link, room, people, at, isFirst) {
    if (!pricing.sendOnCheckin || !link) return { order: null, warn: [] };
    if (link.mode !== 'plugin') return { order: null, warn: link.failed ? [link.reason] : [] }; // 380차 검사: 포스 확인 실패는 알림
    const b = checkinPosLines(pricing, people, at, isFirst);
    if (b.problems.length) return { order: null, warn: b.problems };
    const missing = b.lines.filter((l) => link.catalogById && !link.catalogById.has(String(l.itemId))).map((l) => l.label);
    if (missing.length) return { order: null, warn: [`포스에 없는 입실 상품이 있어요: ${missing.join(', ')}`] };
    if (!b.lines.length) return { order: null, warn: [] };
    const t = now();
    const n = peopleCount(people);
    return {
      plans: b.plans,
      labels: b.lines.map((l) => l.label),
      warn: [],
      order: {
        kind: 'stayIn', origin: 'stay', room: `#${room}`, time: seoulTime(t), price: String(b.flatAmount),
        items: [`입실 (${n}명)`, ...b.lines.map((l) => l.label)].slice(0, 40), notes: '입실 — 인원·정액 상품', status: 'completed', flow: 'serve',
        lines: [], posLines: b.lines.map((l) => ({ itemId: String(l.itemId), qty: l.qty, label: l.label })),
        tossPos: { state: 'queued', mode: 'plugin', queuedAt: new Date(t).toISOString() },
      },
    };
  }
  const addSent = (sent, people, plans) => {
    const s = sent && sent.people ? { people: { ...sent.people }, plans: { ...(sent.plans || {}) }, orders: [...(sent.orders || [])] } : { people: {}, plans: {}, orders: [] };
    for (const [k, v] of Object.entries(people)) s.people[k] = (Number(s.people[k]) || 0) + v;
    Object.assign(s.plans, plans);
    return s;
  };
  /// 390차: 그 시각에 고를 수 없는 손님 구분이 있으면 거절 (예: 청소년은 평일만)
  function checkAvailable(pricing, people, atMs) {
    for (const k of Object.keys(people)) {
      const g = pricing.guests.find((x) => x.id === k);
      if (g && !guestAvailable(g, atMs)) throw httpError(400, 'GUEST_HIDDEN', `'${g.name}'은(는) 이 요일·시간에는 고를 수 없어요. 다른 손님 구분으로 넣어 주세요.`);
    }
  }
  /// 380차: 줄인 인원·지운 입실 — 포스에 이미 들어간 것은 직원이 포스에서 직접 지움 (안내 글)
  const fixText = (pricing, people, at, isFirst) => checkinPosLines(pricing, people, at, isFirst).lines.map((l) => l.label);

  function groupsOf(stay) {
    return (stay && Array.isArray(stay.groups) ? stay.groups : []).map((g) => ({ id: String(g.id), atMs: Number(g.at), people: g.people || {} }));
  }

  async function quote(storeId, room, atMs) {
    const pricing = await pricingOf(storeId);
    const stay = await data.getStay(storeId, room);
    if (!stay || !groupsOf(stay).length) throw httpError(409, 'NO_STAY', '입실 기록이 없는 방이에요.');
    const q = quoteStay(pricing, groupsOf(stay), atMs);
    if (!q.ok) throw httpError(409, 'PRICING', q.error);
    const pos = await posFor(storeId, pricing, q, await sentOf(storeId, stay, pricing));
    return { pricing, stay, q, pos };
  }

  async function route(req, path, ctx) {
    const user = await ctx.requireAdmin(req);
    ctx.rate(`stay:${user.store}`, 120, 60 * 1000, '입실·퇴실');
    const body = req.body && typeof req.body === 'object' ? req.body : {};
    const storeId = user.store;
    if (req.method !== 'POST') throw httpError(405, 'METHOD', 'POST만 받아요.');

    if (path === '/api/stay/checkin') {
      const room = roomOf(body);
      const pricing = await pricingOf(storeId);
      const people = cleanPeople(body.people, pricing);
      if (!peopleCount(people)) throw bad('인원을 한 명 이상 넣어 주세요.');
      const at = now() - agoOf(body) * 60000;
      checkAvailable(pricing, people, at);
      const link = pricing.sendOnCheckin ? await linkOf(storeId) : null;
      const r = await data.updateStay(storeId, room, (stay) => {
        const groups = stay && Array.isArray(stay.groups) ? stay.groups : [];
        if (groups.length >= MAX_GROUPS) throw bad('한 방에 인원 추가는 20번까지예요.');
        const g = { id: newId(), at, people };
        // 380차: 입실할 때 포스에 인원(0원)·정액 상품을 바로 넣음 — 방이 '사용 중'으로 보이게
        const ci = checkinOrder(pricing, link, room, people, at, !groups.length);
        if (ci.order) g.sent = addSent(null, people, ci.plans);
        // 검사 1: 새 입실은 v를 지금 시각(ms)부터 — 퇴실 뒤 새 손님의 v가 옛 계산 창의 v와 겹치지 않게
        const next = { v: groups.length ? (Number(stay.v) || 0) + 1 : Math.max(now(), (Number(stay && stay.v) || 0) + 1), startedAt: groups.length ? Number(stay.startedAt) || at : at, groups: [...groups, g] };
        return {
          stay: next, order: ci.order, orderGroupId: g.id,
          result: { ok: true, added: !!groups.length, groupId: g.id, stay: next, posSent: ci.order ? ci.labels : [], posWarn: ci.warn },
        };
      });
      if (r.posSent.length && toss && toss.markQueued) toss.markQueued(storeId);
      return r;
    }

    if (path === '/api/stay/group') {
      const room = roomOf(body);
      const pricing = await pricingOf(storeId);
      const people = cleanPeople(body.people, pricing);
      const groupId = String(body.groupId || '');
      const at = body.minutesAgo == null ? null : now() - agoOf(body) * 60000;
      const link = pricing.sendOnCheckin ? await linkOf(storeId) : null;
      const r = await data.updateStay(storeId, room, (stay) => {
        const groups = stay && Array.isArray(stay.groups) ? stay.groups : [];
        const i = groups.findIndex((g) => String(g.id) === groupId);
        if (i < 0) throw httpError(409, 'NO_GROUP', '이미 바뀐 입실 기록이에요. 다시 열어 주세요.');
        const old = groups[i];
        const gAt = at != null ? at : Number(old.at);
        // 390차: 새로 넣거나 늘린 손님 구분만 그 시각에 고를 수 있는지 확인 (이미 있던 인원은 그대로 둠)
        const more = {};
        for (const [k, n] of Object.entries(people)) if (n > (Number((old.people || {})[k]) || 0)) more[k] = n;
        checkAvailable(pricing, more, gAt);
        // 380차 검사: 입실 때 포스에 넣은 묶음은 온 시각을 고쳐 요금제가 바뀌면 막음(정액이 두 번 들어가지 않게)
        if (at != null && old.sent && old.sent.plans) {
          for (const [k, pid] of Object.entries(old.sent.plans)) {
            const np = planFor(pricing, k, gAt);
            if (np && np.id !== pid) {
              throw httpError(409, 'PLAN_CHANGED', `온 시각을 바꾸면 요금제가 '${np.name}'(으)로 바뀌는데, 입실 때 포스에 이미 다른 요금제로 넣었어요. 입실을 취소하고(포스에서도 지우고) 다시 넣어 주세요.`);
            }
          }
        }
        // 380차: 입실 때 포스에 넣은 묶음이면 — 늘어난 인원은 포스에 더 넣고, 줄어든 인원은 직원이 포스에서 지우도록 안내
        let ci = { order: null, warn: [] };
        let posFix = [];
        let sent = old.sent || null;
        if (sent && sent.people) {
          const inc = {};
          const dec = {};
          for (const k of new Set([...Object.keys(sent.people), ...Object.keys(people)])) {
            const d = (Number(people[k]) || 0) - (Number(sent.people[k]) || 0);
            if (d > 0) inc[k] = d;
            if (d < 0) dec[k] = -d;
          }
          if (Object.keys(dec).length) {
            posFix = fixText(pricing, dec, Number(old.at), i === 0);
            sent = { ...sent, people: { ...sent.people } };
            for (const [k, d] of Object.entries(dec)) sent.people[k] = (Number(sent.people[k]) || 0) - d;
          }
          if (Object.keys(inc).length) {
            ci = checkinOrder(pricing, link, room, inc, gAt, i === 0);
            if (ci.order) sent = addSent(sent, inc, ci.plans);
          }
        }
        const list = peopleCount(people)
          ? groups.map((g, j) => (j === i ? { ...g, people, ...(at != null ? { at } : {}), ...(sent ? { sent } : {}) } : g))
          : groups.filter((_, j) => j !== i);
        if (!peopleCount(people) && old.sent && old.sent.people) posFix = fixText(pricing, old.sent.people, Number(old.at), i === 0);
        const extra = { posSent: ci.order ? ci.labels : [], posWarn: ci.warn, posFix };
        if (!list.length) return { stay: null, result: { ok: true, stay: null, ...extra } };
        const next = { v: (Number(stay.v) || 0) + 1, startedAt: Math.min(...list.map((g) => Number(g.at))), groups: list };
        return { stay: next, order: ci.order, orderGroupId: groupId, result: { ok: true, stay: next, ...extra } };
      });
      if (r.posSent.length && toss && toss.markQueued) toss.markQueued(storeId);
      return r;
    }

    // 428차: 포스 결제로 정리된 입실 기록 되살리기 (12시간 안, 그 방에 지금 입실 기록이 없을 때)
    if (path === '/api/stay/restore') {
      const room = roomOf(body);
      if (!data.restoreStay) throw httpError(501, 'NO_RESTORE', '되살리기를 할 수 없어요.');
      const r = await data.restoreStay(storeId, room, now());
      if (!r.ok) throw httpError(409, 'NO_RESTORE', r.message);
      return { ok: true, stay: r.stay };
    }

    if (path === '/api/stay/cancel') {
      const room = roomOf(body);
      const pricing = cleanPricing(await data.getPricing(storeId));
      return data.updateStay(storeId, room, (stay) => {
        // 380차: 입실 때 포스에 넣은 것은 직원이 포스에서 지우도록 안내
        const posFix = [];
        (stay && Array.isArray(stay.groups) ? stay.groups : []).forEach((g, i) => {
          if (g && g.sent && g.sent.people) posFix.push(...fixText(pricing, g.sent.people, Number(g.at), i === 0));
        });
        return { stay: null, result: { ok: true, had: !!stay, posFix } };
      });
    }

    if (path === '/api/stay/quote') {
      const room = roomOf(body);
      const atMs = now();
      const { stay, q, pos } = await quote(storeId, room, atMs);
      const { raw, ...posView } = pos;
      return { ok: true, atMs, v: Number(stay.v) || 0, quote: q, pos: posView, text: quoteText(q) };
    }

    if (path === '/api/stay/checkout') {
      const room = roomOf(body);
      const atMs = Math.trunc(Number(body.atMs));
      const t = now();
      if (!Number.isFinite(atMs) || atMs > t + 60000 || t - atMs > QUOTE_FRESH_MS) {
        throw httpError(409, 'STALE_QUOTE', '계산한 지 오래됐어요. 다시 계산해 주세요.');
      }
      const { stay, q, pos } = await quote(storeId, room, atMs);
      if ((Number(stay.v) || 0) !== Math.trunc(Number(body.v))) {
        throw httpError(409, 'CHANGED', '그사이 인원이 바뀌었어요. 다시 계산해 주세요.');
      }
      // 검사 6: 계산 창에서 본 금액과 다르면(그사이 요금 설정이 바뀜) 거절
      if (body.total != null && Math.trunc(Number(body.total)) !== q.total) {
        throw httpError(409, 'CHANGED', '그사이 요금 설정이 바뀌었어요. 다시 계산해 주세요.');
      }
      const send = body.send === true;
      if (send && !pos.canSend) throw httpError(409, 'CANNOT_SEND', pos.reason || '이 매장은 포스로 보낼 수 없어요. 포스에 직접 입력해 주세요.');
      const text = quoteText(q);
      const people = groupsOf(stay).reduce((s, g) => s + peopleCount(g.people), 0);
      const last = {
        at: atMs, startedAt: Number(stay.startedAt) || null, people, total: q.total, sent: send,
        lines: text.slice(0, 40), posLines: pos.lines.slice(0, 40), // 손님 패드도 읽는 문서라 직원 uid는 안 남김
      };
      const nowIso = new Date(t).toISOString();
      const order = send ? {
        // 380차 검사: 입실 때 넣은 정액은 입실 주문 금액에 있으니 빼고 (주문 내역 합계가 두 번 잡히지 않게)
        kind: 'stay', origin: 'stay', room: `#${room}`, time: seoulTime(atMs), price: String(q.total - (pos.alreadyAmount || 0)),
        items: [`이용 요금 (${people}명)`, ...text].slice(0, 40), notes: '이용 요금 — 퇴실 때 자동 계산', status: 'completed', flow: 'serve',
        lines: [], posLines: pos.raw.map((l) => ({ itemId: String(l.itemId), qty: l.qty, label: l.label, ...(l.choiceId != null ? { optionId: String(l.optionId), choiceId: String(l.choiceId) } : {}) })),
        tossPos: { state: 'queued', mode: 'plugin', queuedAt: nowIso },
      } : null;
      const r = await data.finishStay(storeId, room, Number(stay.v) || 0, { last, order });
      if (r.conflict) throw httpError(409, 'CHANGED', '그사이 입실 기록이 바뀌었어요. 다시 계산해 주세요.');
      if (send && toss && toss.markQueued) toss.markQueued(storeId);
      console.log(`[입실] ${storeId} ${room}번 퇴실 ${q.total}원 ${send ? `→ 포스(주문 ${r.orderId})` : '(직접 입력)'} · ${text.join(' | ')}`);
      return { ok: true, total: q.total, sent: send, orderId: r.orderId || null, text, pos: { mode: pos.mode, lines: pos.lines } };
    }

    if (path === '/api/stay/preview') {
      const pricing = cleanPricing(body.pricing);
      const t = now();
      const groups = (Array.isArray(body.groups) ? body.groups : []).slice(0, 5).map((g, i) => {
        const elapsed = Math.min(24 * 60, Math.max(0, Math.trunc(Number(g && g.elapsedMin) || 0)));
        // at: 손님이 온 시각(ms) — 없으면 지금에서 elapsed를 뺀 시각 (요일·시간대 조건 확인용)
        const at = Number.isFinite(Number(g && g.at)) ? Math.trunc(Number(g.at)) : t - elapsed * 60000;
        return { id: `p${i}`, atMs: at, people: cleanPeople(g && g.people, pricing), endMs: at + elapsed * 60000 };
      });
      if (!groups.length) throw bad('미리 볼 손님을 넣어 주세요.');
      const endMs = Math.max(...groups.map((g) => g.endMs));
      const q = quoteStay(pricing, groups, endMs);
      if (!q.ok) return { ok: false, error: q.error };
      const pos = await posFor(storeId, pricing, q);
      const { raw, ...posView } = pos;
      return { ok: true, quote: q, pos: posView, text: quoteText(q) };
    }

    throw httpError(404, 'NOT_FOUND', '없는 주소예요.');
  }

  return { route };
}

function restoreCheck(doc, nowMs) {
  if (doc && doc.stay) return { ok: false, message: '이 방에는 지금 입실 기록이 있어요.' };
  const last = doc && doc.stayLast;
  if (!last || last.closedBy !== 'pos' || !last.stay) return { ok: false, message: '되살릴 입실 기록이 없어요.' };
  if (nowMs - (Number(last.at) || 0) > 12 * 3600 * 1000) return { ok: false, message: '12시간이 지나 되살릴 수 없어요.' };
  const stay = { ...last.stay, v: Math.max(nowMs, (Number(last.stay.v) || 0) + 1) };
  return { ok: true, stay };
}

function createFirestoreStayData(db, { FieldValue }) {
  const store = (s) => db.collection('stores').doc(s);
  const roomRef = (s, r) => store(s).collection('roomStatus').doc(String(r));
  return {
    async getPricing(storeId) {
      const d = await store(storeId).collection('settings').doc('timePricing').get();
      return d.exists ? d.data() : null;
    },
    async getStay(storeId, room) {
      const d = await roomRef(storeId, room).get();
      return d.exists ? d.get('stay') || null : null;
    },
    async updateStay(storeId, room, fn) {
      return db.runTransaction(async (tx) => {
        const ref = roomRef(storeId, room);
        const d = await tx.get(ref);
        const { stay, result, order, orderGroupId } = fn(d.exists ? d.get('stay') || null : null);
        // 380차: 입실 때 포스로 넣을 주문을 같은 트랜잭션에서 만들고 그 묶음의 sent.orders에 번호를 남김
        if (order && stay) {
          const oref = store(storeId).collection('orders').doc();
          tx.set(oref, { ...order, timestamp: FieldValue.serverTimestamp() });
          const g = (stay.groups || []).find((x) => String(x.id) === String(orderGroupId));
          if (g && g.sent) g.sent = { ...g.sent, orders: [...(g.sent.orders || []), oref.id].slice(-20) };
          result.orderId = oref.id;
        }
        tx.set(ref, { stay: stay || null, updatedAt: FieldValue.serverTimestamp() }, { merge: true });
        return result;
      });
    },
    // 428차: 포스 결제로 정리된 입실 기록(stayLast.stay) 되살리기
    async restoreStay(storeId, room, nowMs) {
      return db.runTransaction(async (tx) => {
        const ref = roomRef(storeId, room);
        const d = await tx.get(ref);
        const r = restoreCheck(d.exists ? d.data() : {}, nowMs);
        if (!r.ok) return r;
        tx.set(ref, { stay: r.stay, stayLast: { ...d.get('stayLast'), stay: null, restoredAt: nowMs }, updatedAt: FieldValue.serverTimestamp() }, { merge: true });
        return r;
      });
    },
    // 380차: 입실 주문들의 포스 상태 { 주문 ID: tossPos.state } (지워진 주문은 빠짐)
    async getOrderStates(storeId, ids) {
      const refs = ids.slice(0, 40).map((id) => store(storeId).collection('orders').doc(id));
      const docs = refs.length ? await db.getAll(...refs) : [];
      const out = {};
      for (const d of docs) if (d.exists) out[d.id] = String((d.get('tossPos') || {}).state || '');
      return out;
    },
    // 퇴실 — 계산한 그 입실 기록(v)일 때만: stay 지우고 stayLast, 포스로 보내면 주문 문서도 같이(한 번에)
    async finishStay(storeId, room, v, { last, order }) {
      return db.runTransaction(async (tx) => {
        const ref = roomRef(storeId, room);
        const d = await tx.get(ref);
        const stay = d.exists ? d.get('stay') : null;
        if (!stay || (Number(stay.v) || 0) !== v) return { conflict: true };
        let orderId = null;
        if (order) {
          const oref = store(storeId).collection('orders').doc();
          orderId = oref.id;
          tx.set(oref, { ...order, timestamp: FieldValue.serverTimestamp() });
        }
        tx.set(ref, { stay: null, stayLast: { ...last, ...(orderId ? { orderId } : {}) }, updatedAt: FieldValue.serverTimestamp() }, { merge: true });
        return { ok: true, orderId };
      });
    },
  };
}

// 테스트용
function createMemoryStayData({ pricing = {}, rooms = {} } = {}) {
  const orders = [];
  return {
    pricing,
    rooms,
    orders,
    async getPricing(s) {
      return pricing[s] || null;
    },
    async getStay(s, r) {
      return ((rooms[s] || {})[r] || {}).stay || null;
    },
    async updateStay(s, r, fn) {
      rooms[s] = rooms[s] || {};
      const cur = rooms[s][r] || {};
      const { stay, result, order, orderGroupId } = fn(cur.stay || null);
      if (order && stay) {
        const id = `o${orders.length + 1}`;
        orders.push({ id, ...order });
        const g = (stay.groups || []).find((x) => String(x.id) === String(orderGroupId));
        if (g && g.sent) g.sent = { ...g.sent, orders: [...(g.sent.orders || []), id] };
        result.orderId = id;
      }
      rooms[s][r] = { ...cur, stay: stay || null };
      return result;
    },
    async restoreStay(s, r, nowMs) {
      rooms[s] = rooms[s] || {};
      const cur = rooms[s][r] || {};
      const c = restoreCheck(cur, nowMs);
      if (c.ok) rooms[s][r] = { ...cur, stay: c.stay, stayLast: { ...cur.stayLast, stay: null, restoredAt: nowMs } };
      return c;
    },
    async getOrderStates(s, ids) {
      const out = {};
      for (const o of orders) if (ids.includes(o.id)) out[o.id] = String((o.tossPos || {}).state || '');
      return out;
    },
    async finishStay(s, r, v, { last, order }) {
      const cur = (rooms[s] || {})[r] || {};
      if (!cur.stay || (Number(cur.stay.v) || 0) !== v) return { conflict: true };
      let orderId = null;
      if (order) {
        orderId = `o${orders.length + 1}`;
        orders.push({ id: orderId, ...order });
      }
      rooms[s][r] = { ...cur, stay: null, stayLast: { ...last, ...(orderId ? { orderId } : {}) } };
      return { ok: true, orderId };
    },
  };
}

module.exports = { createStayRoutes, createFirestoreStayData, createMemoryStayData, quoteText };

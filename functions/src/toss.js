'use strict';
// 토스 POS 연동 (64차) — 토스플레이스 Open API
//   문서: https://docs.tossplace.com/guide/pos-integration/open-api/intro.html
//   기본 주소 https://open-api.tossplace.com/api-public/openapi/v1, 헤더 x-access-key · x-secret-key · User-Agent(없으면 403 차단)
//   응답 { resultType: 'SUCCESS', success } / { resultType: 'FAIL', error: { errorCode, reason } }
//   매장(가맹점)마다 호출 제한 초당 10번(최대 100번 몰아서) — 넘으면 429
//
// 이 파일
//   createTossClient   진짜 토스 서버 호출 (키가 생기면 index.js에서 TOSS_ENABLED = true)
//   createFakeToss     가짜 토스 서버 — 키 없이 개발·시연용. 매장의 고도리 메뉴로 가짜 포스 상품을 만들고,
//                      문서에 적힌 거부 조건(없는 상품·품절·옵션 개수·같은 orderKey)을 흉내 냄
//   buildTossOrder     고도리 주문 문서 → 토스 '주문 생성' 요청 본문
//   verifyWebhook      웹훅 서명 확인 (HMAC-SHA256, 'v1=' + hex)
//
// ★ 진짜 키로 확인 전이라 추측한 부분: 임의 상품(AD_HOC)의 item.category 모양({ title }), 오류 코드 이름,
//   상품 목록 응답이 배열인지. 키를 받으면 테스트 가맹점에서 먼저 확인할 것.

const crypto = require('crypto');

const TOSS_BASE_URL = 'https://open-api.tossplace.com/api-public/openapi/v1';
const USER_AGENT = 'godori/1.0 (+https://godori-pad.web.app)';
const ORDER_KEY_PREFIX = 'godori-';

class TossError extends Error {
  constructor(status, code, message) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

// ── 진짜 토스 서버 ──
function createTossClient({ accessKey, secretKey, fetchImpl = fetch, baseUrl = TOSS_BASE_URL, timeoutMs = 15000, sleep }) {
  const wait = sleep || ((ms) => new Promise((r) => setTimeout(r, ms)));

  async function request(method, path, { query, body } = {}, retried = false) {
    const url = new URL(baseUrl + path);
    for (const [k, v] of Object.entries(query || {})) if (v != null) url.searchParams.set(k, String(v));
    let res;
    try {
      res = await fetchImpl(url.toString(), {
        method,
        headers: {
          'x-access-key': accessKey,
          'x-secret-key': secretKey,
          'content-type': 'application/json',
          'user-agent': USER_AGENT,
        },
        body: body == null ? undefined : JSON.stringify(body),
        signal: AbortSignal.timeout(timeoutMs),
      });
    } catch (e) {
      throw new TossError(502, 'TOSS_UNREACHABLE', '토스 서버에 연결하지 못했어요. 잠시 후 다시 시도해 주세요.');
    }
    const text = await res.text();
    let json = null;
    try {
      json = text ? JSON.parse(text) : null;
    } catch (_) {}
    if (res.status === 429 && !retried) {
      // 매장별 호출 제한 — 한 번만 잠깐 기다렸다 다시
      const reset = Number(res.headers.get && res.headers.get('x-ratelimit-reset'));
      const ms = Number.isFinite(reset) ? Math.min(2000, Math.max(200, reset - Date.now())) : 1000;
      await wait(ms);
      return request(method, path, { query, body }, true);
    }
    if (res.ok && json && json.resultType === 'SUCCESS') return json.success;
    const err = (json && json.error) || {};
    const eventId = res.headers.get ? res.headers.get('x-toss-event-id') : null;
    if (eventId) console.warn('[토스] 실패', method, path, res.status, err.errorCode, 'x-toss-event-id', eventId);
    if (!json && res.status === 403) {
      throw new TossError(403, 'TOSS_BLOCKED', '토스 서버가 요청을 막았어요(HTML 403). User-Agent·호출 IP를 확인해야 해요.');
    }
    throw new TossError(res.status || 502, String(err.errorCode || `HTTP_${res.status}`),
      String(err.reason || `토스 서버 오류 (${res.status})`));
  }

  const m = (merchantId) => `/merchants/${encodeURIComponent(String(merchantId))}`;
  return {
    mode: 'live',
    getMerchant: (merchantId) => request('GET', m(merchantId)),
    async listCatalogItems(merchantId) {
      const all = [];
      for (let page = 1; page <= 20; page++) {
        const got = await request('GET', `${m(merchantId)}/catalog/items`, { query: { page, size: 500 } });
        const list = Array.isArray(got) ? got : (got && (got.items || got.content || got.list)) || [];
        all.push(...list);
        if (list.length < 500) break;
      }
      return all;
    },
    createOrder: (merchantId, body, { printOrderSheet = false } = {}) =>
      request('POST', `${m(merchantId)}/order/orders`, { query: { printOrderSheet }, body }),
    // 95차: 주문 키로 토스 주문 한 건 조회 (운영자 '포스 주문 확인' — 포스 화면에 안 보일 때 토스에 있는지 확인)
    getOrderByKey: (merchantId, orderKey) =>
      request('GET', `${m(merchantId)}/order/orders/by-order-key/${encodeURIComponent(String(orderKey))}`),
    // 356차: 주문 목록 (커서 방식 — 문서 권장). from·to는 '결제가 마지막으로 바뀐 시각' 기준(ISO), 상태는 토스 기본값(COMPLETED·CANCELLED)
    //   응답 { items: Order[], cursor: String? } — 커서가 없으면 끝. maxPages(×100건)까지만 읽고 more로 알려 줌
    async listOrders(merchantId, { from, to, maxPages = 10 } = {}) {
      const orders = [];
      let cursor = null;
      for (let p = 0; p < maxPages; p++) {
        const got = await request('GET', `${m(merchantId)}/order/orders/by-cursor`, {
          query: { from, to, size: 100, sortOrder: 'DESC', ...(cursor ? { cursor } : {}) },
        });
        const list = Array.isArray(got) ? got : (got && (got.items || got.content)) || [];
        orders.push(...list);
        cursor = got && !Array.isArray(got) && got.cursor ? String(got.cursor) : null;
        if (!cursor || !list.length) return { orders, more: false };
      }
      return { orders, more: true };
    },
  };
}

// ── 가짜 토스 서버 (개발용) ──
// 15자리 hex → 10진 숫자 글자 (토스 ID 형식 \d{1,19}에 맞춤, 같은 입력이면 항상 같은 값)
function numericId(seed) {
  const hex = crypto.createHash('sha1').update(String(seed)).digest('hex').slice(0, 15);
  return BigInt('0x' + hex).toString();
}

const asInt = (v) => {
  const n = typeof v === 'number' ? v : parseInt(String(v == null ? '' : v), 10);
  return Number.isFinite(n) ? Math.trunc(n) : 0;
};

// 고도리 메뉴 [{ id, name, price, category, isSoldOut, optionGroups: [{ groupName, isRequired, options: [{ name, price }] }] }]
// → 토스 카탈로그 상품 모양
function fakeCatalogFromMenus(menus) {
  return (menus || []).map((menu) => {
    const groups = Array.isArray(menu.optionGroups) ? menu.optionGroups : [];
    const name = String(menu.name || '이름 없음');
    return {
      id: numericId(`item:${menu.id}`),
      title: name,
      category: { id: numericId(`cat:${menu.category || ''}`), title: String(menu.category || '') },
      price: { title: name, priceType: 'FIXED', priceUnit: 1, priceValue: asInt(menu.price) },
      state: menu.isSoldOut === true ? 'SOLD_OUT' : 'ON_SALE',
      enabled: true,
      options: groups.map((g, gi) => ({
        id: numericId(`opt:${menu.id}:${gi}`),
        title: String(g.groupName || `옵션 ${gi + 1}`),
        required: g.isRequired === true,
        minChoices: g.isRequired === true ? 1 : 0,
        maxChoices: 1,
        choices: (Array.isArray(g.options) ? g.options : []).map((o, oi) => ({
          id: numericId(`choice:${menu.id}:${gi}:${oi}`),
          title: String(o.name || ''),
          priceValue: asInt(o.price),
          state: 'ON_SALE',
        })),
      })),
    };
  });
}

// sandbox: { catalog: async (merchantId) => items, addOrder: async (merchantId, order) => (같은 orderKey면 throw), merchant: async (merchantId) => {...} }
function createFakeToss({ sandbox, now = () => Date.now() }) {
  const fail = (code, message) => new TossError(400, code, message);
  return {
    mode: 'fake',
    async getMerchant(merchantId) {
      return (await sandbox.merchant(merchantId)) || { id: merchantId, name: '가짜 포스' };
    },
    listCatalogItems: (merchantId) => sandbox.catalog(merchantId),
    // 356차: 가짜 포스엔 직원이 포스에서 넣은 주문이 없음 → 빈 목록
    async listOrders() {
      return { orders: [], more: false };
    },
    async createOrder(merchantId, body, { printOrderSheet = false } = {}) {
      const order = body && body.order;
      if (!order || !order.orderKey) throw fail('INVALID_REQUEST', 'orderKey가 없어요.');
      if (!Array.isArray(body.payments)) throw fail('INVALID_REQUEST', 'payments가 없어요.');
      if (!Array.isArray(order.lineItems) || !order.lineItems.length) throw fail('INVALID_REQUEST', '주문 내역이 없어요.');
      const items = new Map((await sandbox.catalog(merchantId)).map((i) => [String(i.id), i]));
      for (const li of order.lineItems) {
        if (!(li.quantity >= 1 && li.quantity <= 999)) throw fail('INVALID_REQUEST', '수량은 1~999개예요.');
        if (li.targetType !== 'ITEM') continue; // 임의 상품은 검사 없음
        const item = items.get(String(li.targetId));
        if (!item) throw fail('CATALOG_ITEM_NOT_FOUND', `포스에 없는 상품이에요. (${li.targetId})`);
        if (item.state === 'SOLD_OUT') throw fail('CATALOG_ITEM_SOLD_OUT', `포스에서 품절인 상품이에요: ${item.title}`);
        const choices = li.optionChoices || [];
        for (const opt of item.options || []) {
          const picked = choices.filter((c) => String(c.optionId) === String(opt.id)).length;
          if (picked < (opt.minChoices || 0) || (opt.maxChoices && picked > opt.maxChoices)) {
            throw fail('INVALID_OPTION_CHOICE_COUNT', `옵션 '${opt.title}' 선택 개수가 맞지 않아요. (${item.title})`);
          }
        }
        for (const c of choices) {
          const opt = (item.options || []).find((o) => String(o.id) === String(c.optionId));
          const choice = opt && (opt.choices || []).find((x) => String(x.id) === String(c.optionChoiceId));
          if (!choice) throw fail('CATALOG_OPTION_NOT_FOUND', `포스에 없는 옵션이에요. (${item.title})`);
          if (choice.state === 'SOLD_OUT') throw fail('CATALOG_OPTION_SOLD_OUT', `포스에서 품절인 옵션이에요: ${choice.title}`);
        }
      }
      // 운영자 페이지에서 읽기 쉽게: 포스 상품 옵션은 ID만 오므로 가짜 포스에 저장할 때 옵션 이름을 붙여 둠
      const lineItems = order.lineItems.map((li) => {
        if (li.targetType !== 'ITEM') return li;
        const item = items.get(String(li.targetId));
        return {
          ...li,
          optionChoices: (li.optionChoices || []).map((c) => {
            const opt = (item.options || []).find((o) => String(o.id) === String(c.optionId));
            const choice = (opt.choices || []).find((x) => String(x.id) === String(c.optionChoiceId));
            return { ...c, title: choice.title };
          }),
        };
      });
      const created = {
        id: numericId(`order:${merchantId}:${order.orderKey}`),
        merchantId,
        source: 'OPEN_API',
        orderState: 'OPENED',
        orderKey: order.orderKey,
        orderNumber: order.orderNumber || null,
        createdAt: new Date(now()).toISOString(),
        lineItems,
        memo: order.memo || null,
        chargePrice: order.chargePrice,
        payments: [],
        printOrderSheet: printOrderSheet === true,
      };
      await sandbox.addOrder(merchantId, created); // 같은 orderKey면 sandbox가 DUPLICATED_ORDER_KEY
      return created;
    },
  };
}

// ── 고도리 주문 → 토스 주문 생성 요청 ──
// order: Firestore 주문 문서 { room '#3', price, notes, lines: [{ menuId, name, category, basePrice, quantity, options: [{ group, name, price }] }] }
// menuMap: { 고도리 메뉴 ID: 토스 상품 ID }   catalogById: Map(토스 상품 ID → 상품)
// → { body: { order, payments: [] }, warnings: [문구] }   (결제는 손님이 카운터 포스에서 → payments 비움)
// ── 메뉴 연결 값 (99차) ──
// '123' 또는 '123:45=678,46=679' (상품ID:옵션ID=선택ID — 포스 필수 옵션을 미리 골라 둠, 최대 10개)
const MAP_ENTRY_RE = /^(\d{1,19})(?::(\d{1,19}=\d{1,19}(?:,\d{1,19}=\d{1,19}){0,9}))?$/;
function parseMapEntry(v) {
  const m = MAP_ENTRY_RE.exec(String(v == null ? '' : v));
  if (!m) return null;
  const fixed = m[2] ? m[2].split(',').map((p) => {
    const [optionId, choiceId] = p.split('=');
    return { optionId, choiceId };
  }) : [];
  return { itemId: m[1], fixed };
}
// 이름 비교: 띄어쓰기·대소문자·괄호 안 글자 무시, 흔한 오타·영한 표기 맞춤 (왕메리카노(32oz) = 왕메리카노, 라뗴 = 라떼, 아이스 = ICE)
const NAME_ALIAS = { 아이스: 'ice', 차갑게: 'ice', 핫: 'hot', 따뜻하게: 'hot', 뜨겁게: 'hot', 따뜻한: 'hot', 차가운: 'ice' };
function normName(s) {
  const t = String(s == null ? '' : s).toLowerCase().replace(/\([^)]*\)/g, '').replace(/뗴/g, '떼').replace(/쉐이크/g, '셰이크').replace(/\s+/g, '');
  return NAME_ALIAS[t] || t;
}
const sameName = (a, b) => normName(a) !== '' && normName(a) === normName(b);
const isRequiredOption = (o) => !!o && (o.required === true || o.isRequired === true || asInt(o.minChoices) > 0 || asInt(o.minSelectCount) > 0);
const choicePrice = (c) => Math.max(0, asInt(c && (c.priceValue != null ? c.priceValue : c.price && typeof c.price === 'object' ? c.price.priceValue : c.price)));

// 100차: buildTossOrder의 Open API 줄 → 포스 플러그인 SDK order.add/addMenu 줄 (PluginOrderItemDto)
//   ITEM: item.id·optionChoices[].id = 포스 상품·선택 ID, chargePrice = 상품 1개 값(옵션 값은 포스가 선택 ID로 더한다고 보고 뺌 — 시험으로 확인할 것)
//   연결 안 된 메뉴(AD_HOC): 포스 상품 ID가 없음 → 이름·값만 보내고 옵션은 줄 메모로
//     ★100차 시험: 포스 SDK가 item.id(숫자)를 꼭 요구해서 포스가 받지 않음 → poll에서 미리 '연결 안 된 메뉴'로 실패 처리(이 모양은 안 쓰임)
const safeId = (v) => {
  const n = Number(v);
  return Number.isSafeInteger(n) ? n : String(v);
};
function pluginLineItems(lineItems, catalogById = new Map()) {
  return (lineItems || []).flatMap((li) => {
    const unit = Math.max(0, asInt(li.itemPrice && li.itemPrice.priceValue));
    if (li.targetType === 'ITEM') {
      const item = catalogById.get(String(li.targetId)) || {};
      const one = {
        diningOption: 'HERE',
        // 100차 시험: 포스 SDK가 zod로 검사 — item.id·category.id는 숫자, category는 꼭 있어야 함(Open API 상품 목록은 ID가 문자열)
        item: {
          id: safeId(li.targetId),
          title: String(item.title || (li.itemPrice && li.itemPrice.title) || ''),
          category: {
            id: safeId((item.category && item.category.id) != null ? item.category.id : 0),
            title: String((item.category && item.category.title) || ''),
          },
          ...(item.code ? { code: String(item.code) } : {}),
          type: 'ITEM',
        },
        quantity: { value: li.quantity },
        chargePrice: { value: unit },
        optionChoices: (li.optionChoices || []).map((c) => ({ id: safeId(c.optionChoiceId), quantity: c.quantity || 1 })),
        // 113차: 연결 안 된 메뉴를 '고도리 기타' 상품으로 넣을 때 원래 메뉴 이름·옵션·값
        ...(li.memo ? { memo: String(li.memo).slice(0, 100) } : {}),
      };
      // 285차: 줄 할인 — 포스는 chargePrice를 무시하고 상품 값(+고른 선택 값)으로 계산하므로 전액이면 그 값만큼. 수량은 1개씩 줄로 나눠 할인 값이 어긋나지 않게
      const d = li[DISC];
      if (!d) return [one];
      let full = asInt(item.price && item.price.priceValue);
      for (const c of li.optionChoices || []) {
        for (const o of item.options || []) {
          const ch = (o.choices || []).find((x) => String(x.id) === String(c.optionChoiceId));
          if (ch) full += choicePrice(ch);
        }
      }
      const amount = d.all ? full : Math.min(full || d.amount, d.amount);
      const n = Math.max(1, asInt(li.quantity));
      return Array.from({ length: n }, () => ({ ...one, quantity: { value: 1 }, ...(amount > 0 ? { discounts: [{ title: d.title, amountMoney: { value: amount } }] } : {}) }));
    }
    const opts = li.optionChoices || [];
    const optTotal = opts.reduce((s, c) => s + Math.max(0, asInt(c.price)), 0);
    const memo = opts.map((c) => `${c.title}${asInt(c.price) ? `(+${asInt(c.price)})` : ''}`).join(', ').slice(0, 100);
    return [{
      diningOption: 'HERE',
      item: { title: String((li.item && li.item.title) || ''), ...(li.item && li.item.category ? { category: li.item.category } : {}), type: 'ITEM' },
      quantity: { value: li.quantity },
      chargePrice: { value: unit + optTotal },
      optionChoices: [],
      ...(memo ? { memo } : {}),
    }];
  });
}

// 279차: 고도리 옵션 → 포스 옵션 선택 직접 연결 (이름이 달라서 자동으로 못 맞추는 옵션)
//   optLinks: [{ m: 고도리 메뉴 ID, g: 옵션 그룹 이름, n: 옵션 이름, c: '포스옵션ID=선택ID' 또는 '-'(포스에 안 보냄 — 0원 옵션만) }] (최대 500)
const OPT_LINKS_MAX = 500;
// 285차: 뒤에 '!all'(상품 값 전액 할인) 또는 '!금액' 을 붙이면 그 줄에 할인을 붙임 (예: 리뷰 이벤트 감자튀김 → 3,500원 −3,500원)
const OPT_LINK_RE = /^(?:-|\d{1,19}=\d{1,19}|@\d{1,19}(?::\d{1,19}=\d{1,19}(?:,\d{1,19}=\d{1,19})*)?(?:!(?:all|\d{1,7}))?)$/;
const DISC = Symbol('lineDiscount'); // JSON에 안 실림 — pluginLineItems가 읽음 // 282차: '@상품ID[:옵션ID=선택ID,…]' = 이 옵션을 고르면 다른 포스 상품으로 보냄
function cleanOptLinks(raw) {
  if (!Array.isArray(raw)) throw new TossError(400, 'INVALID_OPT_LINKS', '옵션 연결이 올바르지 않아요.');
  if (raw.length > OPT_LINKS_MAX) throw new TossError(400, 'TOO_MANY_OPT_LINKS', `옵션 연결은 ${OPT_LINKS_MAX}개까지예요.`);
  const seen = new Set();
  const out = [];
  for (const l of raw) {
    const m = String((l && l.m) || '');
    const g = String((l && l.g) || '').slice(0, 60);
    const n = String((l && l.n) || '').slice(0, 60);
    const c = String((l && l.c) || '');
    if (!/^[A-Za-z0-9_-]{1,64}$/.test(m) || !n || !OPT_LINK_RE.test(c)) throw new TossError(400, 'INVALID_OPT_LINK', '옵션 연결이 올바르지 않아요.');
    const k = `${m}|${normName(g)}|${normName(n)}`;
    if (seen.has(k)) continue;
    seen.add(k);
    out.push({ m, g, n, c });
  }
  return out;
}
// 그 메뉴의 옵션 하나에 걸린 직접 연결 → null | { skip: true } | { optionId, choiceId }
function optLinkOf(optLinks, menuId, group, name) {
  for (const l of Array.isArray(optLinks) ? optLinks : []) {
    if (!l || String(l.m) !== String(menuId)) continue;
    if (normName(l.g) !== normName(group) || normName(l.n) !== normName(name)) continue;
    if (l.c === '-') return { skip: true };
    if (String(l.c || '').startsWith('@')) {
      const [base, d] = String(l.c).slice(1).split('!');
      const e = parseMapEntry(base);
      return e ? { swap: e, discount: d ? (d === 'all' ? { all: true } : { amount: Number(d) }) : null } : null;
    }
    const [optionId, choiceId] = String(l.c || '').split('=');
    if (optionId && choiceId) return { optionId, choiceId };
  }
  return null;
}

function buildTossOrder({ storeId, orderId, order, menuMap = {}, optLinks = [], catalogById = new Map(), nowIso = new Date().toISOString() }) {
  const lines = Array.isArray(order.lines) ? order.lines : [];
  if (!lines.length) {
    throw new TossError(400, 'NO_LINES', '예전 패드에서 들어온 주문이라 포스로 보낼 수 없어요. 포스에 직접 입력해 주세요.');
  }
  if (lines.length > 100) throw new TossError(400, 'TOO_MANY_LINES', '한 주문에 메뉴가 100줄을 넘어요.');
  const warnings = [];
  let total = 0;
  const lineItems = lines.map((line) => {
    const name = String(line.name || '이름 없음').slice(0, 100);
    const base = Math.max(0, asInt(line.basePrice));
    const quantity = Math.min(999, Math.max(1, asInt(line.quantity)));
    const options = (Array.isArray(line.options) ? line.options : []).slice(0, 25);
    total += (base + options.reduce((s, o) => s + Math.max(0, asInt(o.price)), 0)) * quantity;
    const itemPrice = { title: name, priceType: 'FIXED', priceUnit: 1, priceValue: base, isTaxFree: false, taxInclusive: true };

    // 99차: 연결 값 = '상품ID' 또는 '상품ID:옵션ID=선택ID,…' (포스에서 한 상품에 필수 옵션으로 묶인 메뉴 — 예: 에이드 › 자몽에이드)
    // 282차: 옵션 하나가 '다른 포스 상품으로 보내기'면 그 상품으로 바꿔 보냄 (예: 치즈 떡볶이 › 로제 → 로제 떡볶이(치즈 추가)). 그 옵션은 따로 안 보냄
    let entry = parseMapEntry(menuMap[line.menuId]);
    let swapOpt = null;
    let swapErr = '';
    let swapDisc = null;
    for (const o of options) {
      const l = optLinkOf(optLinks, line.menuId, o.group, o.name);
      if (!l || !l.swap) continue;
      if (swapOpt) { swapErr = `'${name}'에 '다른 포스 상품으로 보내기' 옵션이 둘 이상 골라졌어요 — 이름만 보냈어요.`; break; }
      swapOpt = o;
      entry = l.swap;
      swapDisc = l.discount || null;
    }
    const item = entry && !swapErr ? catalogById.get(entry.itemId) : null;
    if (swapErr) warnings.push(swapErr);
    if (entry && !swapErr && !item) warnings.push(`'${name}'에 연결한 포스 상품이 포스에 없어요 — 이름만 보냈어요.`);
    if (item) {
      const all = item.options || [];
      const picked = [];
      let fixedPrice = 0;
      let problem = '';
      // 279차: 손님이 고른 옵션 먼저 (직접 연결 → 이름 같은 선택). 골라 둔 포스 옵션(fixed)은 '기본값' —
      //   손님 옵션이 그 포스 옵션 칸에 안 들어갔을 때만 씀 (예전엔 늘 골라 둔 값이라 세트에서 손님이 고른 옵션이 무시됐음)
      for (const o of options) {
        if (o === swapOpt) continue;
        const link = optLinkOf(optLinks, line.menuId, o.group, o.name);
        if (link && link.skip) {
          if (asInt(o.price) > 0) {
            problem = `'${name}'의 옵션 '${o.name}'은 값이 있어서 빼고 보낼 수 없어요 — 이름만 보냈어요.`;
            break;
          }
          continue;
        }
        if (link) {
          const opt = all.find((x) => String(x.id) === link.optionId);
          const choice = opt && (opt.choices || []).find((c) => String(c.id) === link.choiceId);
          if (!choice) {
            problem = `'${name}'의 옵션 '${o.name}'에 연결한 포스 옵션이 포스에 없어요 — 이름만 보냈어요. (옵션 연결을 다시 해 주세요)`;
            break;
          }
          picked.push({ optionId: String(opt.id), optionChoiceId: String(choice.id), price: Math.max(0, asInt(o.price)), quantity: 1 });
          continue;
        }
        const hit = (x) => (x.choices || []).find((c) => sameName(c.title, o.name));
        const opt = all.find((x) => sameName(x.title, o.group) && hit(x)) || all.find(hit);
        if (!opt) {
          problem = `'${name}'의 옵션 '${o.name}'이 포스 옵션과 달라서 이름만 보냈어요. (관리자 웹 메뉴 연결에서 옵션을 연결해 주세요)`;
          break;
        }
        picked.push({ optionId: String(opt.id), optionChoiceId: String(hit(opt).id), price: Math.max(0, asInt(o.price)), quantity: 1 });
      }
      for (const f of problem ? [] : entry.fixed) {
        if (picked.some((p) => p.optionId === f.optionId)) continue; // 손님이 이 칸을 골랐음
        const opt = all.find((x) => String(x.id) === f.optionId);
        const choice = opt && (opt.choices || []).find((c) => String(c.id) === f.choiceId);
        if (!choice) {
          problem = `'${name}'에 골라 둔 포스 옵션이 포스에 없어요 — 이름만 보냈어요. (메뉴 연결을 다시 해 주세요)`;
          break;
        }
        const p = choicePrice(choice);
        fixedPrice += p;
        picked.push({ optionId: String(opt.id), optionChoiceId: String(choice.id), price: p, quantity: 1 });
      }
      const missing = problem ? null : all.find((x) => isRequiredOption(x) && !picked.some((p) => p.optionId === String(x.id)));
      if (missing) problem = `'${name}'에 포스 필수 옵션 '${missing.title}'이 빠져서 이름만 보냈어요. (관리자 웹 메뉴 연결에서 골라 두세요)`;
      if (!problem) {
        const posPrice = item.price && item.price.priceValue;
        const want = base + (swapOpt ? Math.max(0, asInt(swapOpt.price)) : 0);
        if (!swapDisc && posPrice != null && asInt(posPrice) + fixedPrice !== want) {
          warnings.push(`'${name}' 가격이 포스(${asInt(posPrice) + fixedPrice}원)와 고도리(${want}원)가 달라요.`);
        }
        // 골라 둔 옵션 값만큼 상품 값에서 빼서 합계는 고도리 가격 그대로
        const priced = { ...itemPrice, priceValue: Math.max(0, base + (swapOpt ? Math.max(0, asInt(swapOpt.price)) : 0) - fixedPrice) };
        const out = { diningOption: 'HERE', targetType: 'ITEM', targetId: String(item.id), itemPrice: priced, quantity, optionChoices: picked };
        if (swapDisc) out[DISC] = { title: name.slice(0, 30), ...swapDisc };
        return out;
      }
      warnings.push(problem);
    }
    // 연결 안 된 메뉴 → 임의 상품(AD_HOC): 포스 매출에는 이 이름으로 잡힘
    return {
      diningOption: 'HERE',
      targetType: 'AD_HOC',
      item: { title: name, category: { title: String(line.category || '고도리 주문').slice(0, 50) } },
      itemPrice,
      quantity,
      optionChoices: options.map((o) => ({
        option: { title: String(o.group || '옵션').slice(0, 50) },
        title: String(o.name || '').slice(0, 50),
        price: Math.max(0, asInt(o.price)),
        quantity: 1,
      })),
    };
  });

  const docTotal = asInt(order.price);
  if (docTotal && docTotal !== total) warnings.push(`합계가 패드(${docTotal}원)와 계산 값(${total}원)이 달라요 — 계산 값으로 보냈어요.`);
  const tax = Math.round(total / 11); // 부가세 포함 가격 기준
  const room = String(order.room || '').replace(/^#/, '');
  const notes = String(order.notes || '').trim();
  const memo = [room ? `${room}번 방` : '패드 주문', // 279차: '[고도리]' 머리말 뺌(포스 현황 카드에 계속 보여서)
    notes && notes !== '추가사항 없음' ? `요청: ${notes}` : '']
    .filter(Boolean).join(' · ');
  return {
    warnings,
    body: {
      order: {
        orderKey: orderKeyOf(storeId, orderId),
        orderNumber: (room ? `${room}번 방` : '패드').slice(0, 64),
        lineItems,
        chargePrice: {
          listPrice: total, discountAmount: 0, tipAmount: 0, serviceChargeAmount: 0,
          taxAmount: tax, supplyAmount: total - tax, taxExemptAmount: 0, totalAmount: total,
        },
        memo: memo.slice(0, 1000),
        openedAt: nowIso,
      },
      payments: [],
    },
  };
}

const orderKeyOf = (storeId, orderId) => `${ORDER_KEY_PREFIX}${storeId}-${orderId}`;

// 'godori-<매장>-<주문ID>' → { storeId, orderId } (매장 아이디에 '-'가 있어도 마지막 '-' 뒤가 주문 ID)
function parseOrderKey(key) {
  const m = /^godori-([a-z0-9][a-z0-9-]{2,29})-([A-Za-z0-9]{1,40})$/.exec(String(key || ''));
  return m ? { storeId: m[1], orderId: m[2] } : null;
}

// 웹훅 서명: HMAC-SHA256(secret, `${x-toss-timestamp}.${원본 본문}`) → 'v1=' + hex
function signWebhook(secret, timestamp, rawBody) {
  const mac = crypto.createHmac('sha256', String(secret));
  mac.update(`${timestamp}.`);
  mac.update(Buffer.isBuffer(rawBody) ? rawBody : Buffer.from(String(rawBody == null ? '' : rawBody), 'utf8'));
  return `v1=${mac.digest('hex')}`;
}

function verifyWebhook({ secret, headers, rawBody, now = Date.now(), toleranceMs = 5 * 60 * 1000 }) {
  const ts = String(headers['x-toss-timestamp'] || '');
  const sig = String(headers['x-toss-signature'] || '');
  if (!secret || !/^\d{10,16}$/.test(ts) || !sig) return false;
  if (Math.abs(now - Number(ts)) > toleranceMs) return false;
  const want = Buffer.from(signWebhook(secret, ts, rawBody));
  return sig.split(',').map((s) => s.trim()).some((s) => {
    const got = Buffer.from(s);
    return got.length === want.length && crypto.timingSafeEqual(got, want);
  });
}

// ── 세트 구성품 (103차) ──
// 토스 포스는 세트 상품을 팔면 세트 상품 재고만 줄이고 구성품(떡볶이·닭껍질튀김) 재고는 그대로 → 사장님이 손으로 줄였음.
// 토스 API로는 재고를 직접 못 바꿔서(플러그인 SDK·Open API 상품은 읽기만), 포스 플러그인이 세트가 든 포스 주문에
// 구성품을 0원 줄로 덧붙여 토스가 구성품 재고를 줄이게 함(세트 상품 자체는 토스에서 재고 관리를 꺼 둠).
// setMap: { 포스 세트 상품 ID: [{ entry: '상품ID' 또는 '상품ID:옵션ID=선택ID,…'(메뉴 연결과 같은 모양), qty: 1~20, when?: '옵션ID=선택ID' }] (1~20개) } — 최대 100세트
//   when(103차 추가): 세트 줄에서 그 옵션 선택을 골랐을 때만 빼는 구성품 (예: [떡볶이] 로제 → 로제 떡볶이). 없으면 항상
const SET_MAX = 100;
const SET_PARTS_MAX = 20;
const WHEN_ONE = /^(\d{1,19})=(\d{1,19})$/;
const WHEN_MAX = 5;
// 284차: 조건 여러 개 = '옵션ID=선택ID,옵션ID=선택ID' (모두 골랐을 때만)
const whenList = (v) => String(v || '').split(',').filter(Boolean);
const whenOk = (v) => { const l = whenList(v); return l.length >= 1 && l.length <= WHEN_MAX && l.every((x) => WHEN_ONE.test(x)); };
function cleanSetMap(raw) {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) throw new TossError(400, 'INVALID_SET_MAP', '세트 구성이 올바르지 않아요.');
  const keys = Object.keys(raw);
  if (keys.length > SET_MAX) throw new TossError(400, 'TOO_MANY_SETS', `세트는 ${SET_MAX}개까지 정할 수 있어요.`);
  const out = {};
  for (const setId of keys) {
    if (!/^\d{1,19}$/.test(setId)) throw new TossError(400, 'INVALID_SET', '세트 상품 ID가 올바르지 않아요.');
    const parts = raw[setId];
    if (!Array.isArray(parts) || !parts.length) continue; // 구성품이 없으면 세트에서 뺌
    if (parts.length > SET_PARTS_MAX) throw new TossError(400, 'TOO_MANY_PARTS', `세트 하나에 구성품은 ${SET_PARTS_MAX}개까지예요.`);
    out[setId] = parts.map((p) => {
      const entry = String((p && p.entry) || '');
      const parsed = parseMapEntry(entry);
      const qty = asInt(p && p.qty);
      if (!parsed) throw new TossError(400, 'INVALID_PART', '구성품 상품 ID가 올바르지 않아요.');
      if (parsed.itemId === setId) throw new TossError(400, 'SELF_PART', '세트 상품을 자기 구성품으로 넣을 수 없어요.');
      if (qty < 1 || qty > 20) throw new TossError(400, 'INVALID_QTY', '구성품 개수는 1~20개예요.');
      const when = String((p && p.when) || '');
      if (when && !whenOk(when)) throw new TossError(400, 'INVALID_WHEN', '구성품 조건(옵션 선택)이 올바르지 않아요.');
      return when ? { entry, qty, when } : { entry, qty };
    });
  }
  return out;
}
// 120차: 포스 품절 → 고도리 (상품 + 옵션 선택지)
//   menuMap·포스 상품 목록 → { menus: 품절인 고도리 메뉴 ID(상품 품절 또는 골라 둔 필수 선택이 품절),
//                              choiceSig: ['메뉴ID:옵션ID=선택ID,…'] (골라 두지 않은 옵션에서 품절인 선택지 — 바뀌었는지 볼 때만 씀) }
function posSoldOutScan(menuMap, catalog, optLinks = []) {
  const byId = new Map((catalog || []).map((i) => [String(i.id), i]));
  const menus = [];
  const choiceSig = [];
  const swapSold = swapSoldByMenu(optLinks, byId); // 287차: '다른 포스 상품으로 보내기' 옵션도 그 상품이 품절이면
  const swapCount = swapCountByMenu(optLinks, byId); // 289차
  const partial = [];
  for (const [menuId, v] of Object.entries(menuMap || {})) {
    const e = parseMapEntry(v);
    const item = e && byId.get(e.itemId);
    if (!item) continue;
    const opts = item.options || [];
    let sold = item.state === 'SOLD_OUT';
    for (const f of e.fixed) {
      const opt = opts.find((x) => String(x.id) === f.optionId);
      const c = opt && (opt.choices || []).find((x) => String(x.id) === f.choiceId);
      if (c && c.state === 'SOLD_OUT') sold = true;
    }
    const fixedOpts = new Set(e.fixed.map((f) => f.optionId));
    const sc = [];
    // 289차: 메인 상품이 품절이어도 팔 수 있는 '다른 포스 상품으로 보내기' 옵션이 있으면 메뉴 전체 품절 대신 후보(partial)
    //   → 메뉴 문서(필수 그룹인지)를 보고 toss-routes가 정함. 그때 메인 상품으로 가는 옵션만 품절(posSoldOutOptionKeys)
    if (sold && (swapCount.get(menuId) || 0) > (swapSold.get(menuId) || []).length) {
      partial.push(menuId);
      sc.push('!main');
    } else if (sold) menus.push(menuId);
    for (const o of opts) {
      if (fixedOpts.has(String(o.id))) continue;
      for (const c of o.choices || []) if (c.state === 'SOLD_OUT') sc.push(`${o.id}=${c.id}`);
    }
    for (const x of swapSold.get(menuId) || []) sc.push(x);
    if (sc.length) choiceSig.push(`${menuId}:${sc.sort().join(',')}`);
  }
  return { menus: menus.sort(), choiceSig: choiceSig.sort(), partial: partial.sort() };
}
// 289차: 메뉴 ID → '다른 포스 상품으로 보내기' 옵션 연결 개수 (포스에 그 상품이 있는 것만 — 사라진 상품으로는 메뉴를 살리지 않음)
function swapCountByMenu(optLinks, byId) {
  const out = new Map();
  for (const l of Array.isArray(optLinks) ? optLinks : []) {
    const c = String((l && l.c) || '');
    if (!c.startsWith('@')) continue;
    const e = parseMapEntry(c.slice(1).split('!')[0]);
    if (!e || !byId.has(String(e.itemId))) continue;
    out.set(String(l.m), (out.get(String(l.m)) || 0) + 1);
  }
  return out;
}
// 289차: 메인 포스 상품(+골라 둔 필수 선택)이 품절인지
function mainItemSold(e, item) {
  if (!e || !item) return false;
  return swapItemSold(e, new Map([[String(item.id), item]]));
}
// 289차: '다른 포스 상품으로 보내기' 옵션이 든 그룹인지
function swapGroupOf(menu, g, optLinks) {
  const group = String((g && g.groupName) || '');
  return (Array.isArray(g && g.options) ? g.options : []).some((o) => {
    const l = optLinkOf(optLinks, menu && menu.id, group, String((o && o.name) || ''));
    return !!(l && l.swap);
  });
}
// 289차: 메인 상품이 품절이어도 손님이 주문할 수 있는지 — 필수 그룹에 팔 수 있는 '다른 포스 상품' 옵션이 있으면
//   (필수가 아니면 안 고르고 담을 수 있어 메인 상품으로 감 → 메뉴 품절 그대로)
function posSoldOutRescued(menu, optLinks = [], byId = new Map()) {
  for (const g of Array.isArray(menu && menu.optionGroups) ? menu.optionGroups : []) {
    if (!g || g.isRequired !== true) continue;
    const group = String(g.groupName || '');
    for (const o of Array.isArray(g.options) ? g.options : []) {
      if (o && o.soldOut === true) continue; // 손으로 켠 선택지 품절
      const l = optLinkOf(optLinks, menu.id, group, String((o && o.name) || ''));
      if (l && l.swap && byId.has(String(l.swap.itemId)) && !swapItemSold(l.swap, byId)) return true;
    }
  }
  return false;
}
// 287차: 메뉴 ID → 포스에서 품절인 '바꿔 보낼 상품' 표식 ['@상품ID'] (고른 필수 선택이 품절이어도 품절)
function swapItemSold(swap, byId) {
  const item = byId.get(String(swap.itemId));
  if (!item) return false;
  if (item.state === 'SOLD_OUT') return true;
  for (const f of swap.fixed || []) {
    const opt = (item.options || []).find((x) => String(x.id) === f.optionId);
    const c = opt && (opt.choices || []).find((x) => String(x.id) === f.choiceId);
    if (c && c.state === 'SOLD_OUT') return true;
  }
  return false;
}
function swapSoldByMenu(optLinks, byId) {
  const out = new Map();
  for (const l of Array.isArray(optLinks) ? optLinks : []) {
    const c = String((l && l.c) || '');
    if (!c.startsWith('@')) continue;
    const e = parseMapEntry(c.slice(1).split('!')[0]);
    if (e && swapItemSold(e, byId)) (out.get(String(l.m)) || out.set(String(l.m), []).get(String(l.m))).push(`@${e.itemId}`);
  }
  return out;
}
// 고도리 메뉴 옵션 중 포스에서 품절인 선택지 → ['그룹 이름|선택지 이름'] (주문 보낼 때와 같은 이름 맞추기 — buildTossOrder)
function posSoldOutOptionKeys(menu, mapValue, item, optLinks = [], byId = new Map()) {
  const e = parseMapEntry(mapValue);
  if (!e || !item) return [];
  const free = item.options || []; // 279차: 골라 둔 옵션은 기본값이라 손님 옵션도 그 칸에 들어갈 수 있음
  const mainSold = mainItemSold(e, item); // 289차
  const keys = [];
  for (const g of Array.isArray(menu && menu.optionGroups) ? menu.optionGroups : []) {
    const group = String((g && g.groupName) || '');
    const toMainSold = mainSold && swapGroupOf(menu, g, optLinks); // 289차: 이 그룹에서 메인 상품으로 가는 옵션은 품절
    for (const o of Array.isArray(g && g.options) ? g.options : []) {
      const name = String((o && o.name) || '');
      const link = optLinkOf(optLinks, menu && menu.id, group, name); // 279차: 직접 연결
      if (link && link.swap) { // 287차: 바꿔 보낼 포스 상품이 품절이면 그 옵션 품절
        if (swapItemSold(link.swap, byId)) keys.push(`${group}|${name}`);
        continue;
      }
      if (toMainSold) { keys.push(`${group}|${name}`); continue; } // 289차: '포스에 안 보냄'·메인 옵션 연결·자동 모두 메인 상품
      if (link) {
        if (link.skip) continue;
        const lo = free.find((x) => String(x.id) === link.optionId);
        const lc = lo && (lo.choices || []).find((c) => String(c.id) === link.choiceId);
        if (lc && lc.state === 'SOLD_OUT') keys.push(`${group}|${name}`);
        continue;
      }
      const hit = (x) => (x.choices || []).find((c) => sameName(c.title, name));
      const opt = free.find((x) => sameName(x.title, group) && hit(x)) || free.find(hit);
      if (opt && hit(opt).state === 'SOLD_OUT') keys.push(`${group}|${name}`);
    }
  }
  return keys;
}

// 287차: 연결 점검 — ① 고도리 메뉴가 지워져 쓸모없어진 연결(orphans: 자동으로 지움) ② 포스에서 사라진 상품·옵션(problems: 사람이 고쳐야 함)
//   menus = 고도리 메뉴 목록([{id, name, optionGroups}]), catalog = 포스 상품 목록(null이면 포스 쪽 점검은 건너뜀)
function tossLinkHealth({ menuMap = {}, optLinks = [], setMap = {}, menus = [], catalog = null }) {
  const byMenu = new Map((menus || []).map((m) => [String(m.id), m]));
  const byId = catalog ? new Map(catalog.map((i) => [String(i.id), i])) : null;
  const orphans = { menuIds: [], optLinks: [] };
  const problems = [];
  const label = (id) => { const m = byMenu.get(String(id)); return m ? String(m.name || id) : String(id); };
  const hasChoice = (item, optionId, choiceId) => {
    const o = (item.options || []).find((x) => String(x.id) === String(optionId));
    return !!(o && (o.choices || []).some((c) => String(c.id) === String(choiceId)));
  };
  // 이 연결 값('상품ID[:옵션ID=선택ID,…]')이 포스에 그대로 있는지 → 이유 문구 또는 ''
  const entryGone = (entry) => {
    if (!byId) return '';
    const item = byId.get(entry.itemId);
    if (!item) return '포스 상품이 포스에서 사라졌어요';
    for (const f of entry.fixed || []) if (!hasChoice(item, f.optionId, f.choiceId)) return '골라 둔 포스 옵션이 포스에서 사라졌어요';
    return '';
  };
  for (const [id, v] of Object.entries(menuMap || {})) {
    if (!byMenu.has(String(id))) { orphans.menuIds.push(String(id)); continue; }
    const e = parseMapEntry(v);
    const why = e && entryGone(e);
    if (why) problems.push({ kind: 'menu', menuId: String(id), text: `메뉴 '${label(id)}' 연결: ${why} — 토스 POS 연동 › 메뉴 연결에서 다시 골라 주세요` });
  }
  for (const l of Array.isArray(optLinks) ? optLinks : []) {
    const m = byMenu.get(String(l.m));
    const names = m ? new Set() : null;
    if (m) for (const g of m.optionGroups || []) for (const o of (g && g.options) || []) names.add(`${normName(g.groupName)}|${normName(o.name)}`);
    if (!m || !names.has(`${normName(l.g)}|${normName(l.n)}`)) { orphans.optLinks.push(l); continue; }
    if (!byId) continue;
    const c = String(l.c || '');
    let why = '';
    if (c.startsWith('@')) {
      const e = parseMapEntry(c.slice(1).split('!')[0]);
      why = e ? entryGone(e) : '';
      if (why) why = `바꿔 보낼 ${why}`;
    } else if (c !== '-') {
      const [oid, cid] = c.split('=');
      const owner = byId.get(String(parseMapEntry(menuMap[l.m]) ? parseMapEntry(menuMap[l.m]).itemId : ''));
      if (owner && !hasChoice(owner, oid, cid)) why = '연결한 포스 옵션이 포스에서 사라졌어요';
    }
    if (why) problems.push({ kind: 'opt', menuId: String(l.m), text: `메뉴 '${label(l.m)}'의 옵션 '${l.n}': ${why} — 메뉴 연결에서 다시 골라 주세요` });
  }
  if (byId) {
    for (const [setId, parts] of Object.entries(setMap || {})) {
      const set = byId.get(String(setId));
      if (!set) { problems.push({ kind: 'set', text: `세트 구성품: 세트 상품(${setId})이 포스에서 사라졌어요 — 세트 구성품에서 지워 주세요` }); continue; }
      for (const p of parts || []) {
        const e = parseMapEntry(p.entry);
        const why = e && entryGone(e);
        if (why) problems.push({ kind: 'set', text: `세트 '${set.title}'의 구성품: ${why} — 세트 구성품에서 다시 골라 주세요` });
      }
    }
  }
  return { orphans, problems };
}

// 플러그인에 보낼 모양: [{ setId, parts: [{ itemId(숫자), qty, choices: [{ id(숫자), quantity: 1 }], whenChoice?(숫자 — 세트 줄의 옵션 선택 ID) }] }]
function setMapForPlugin(setMap) {
  return Object.entries(setMap || {}).map(([setId, parts]) => ({
    setId: safeId(setId),
    parts: (parts || []).map((p) => {
      const e = parseMapEntry(p.entry);
      if (!e) return null;
      const ws = whenOk(p.when) ? whenList(p.when).map((x) => safeId(WHEN_ONE.exec(x)[2])) : [];
      return {
        itemId: safeId(e.itemId), qty: asInt(p.qty) || 1, choices: e.fixed.map((f) => ({ id: safeId(f.choiceId), quantity: 1 })),
        ...(ws.length ? { whenChoice: ws[0] } : {}), // 옛 플러그인(0.4.11 이하)은 첫 조건만 봄
        ...(ws.length > 1 ? { whenChoices: ws } : {}), // 0.4.12~: 모두 골랐을 때만
      };
    }).filter(Boolean),
  })).filter((s) => s.parts.length);
}

// 관리자 웹 메뉴 연결 화면에 보낼 모양 (필요한 칸만)
function catalogView(items) {
  return (items || []).map((i) => ({
    id: String(i.id),
    title: String(i.title || ''),
    category: (i.category && i.category.title) || '',
    price: i.price && i.price.priceValue != null ? asInt(i.price.priceValue) : null,
    soldOut: i.state === 'SOLD_OUT',
    enabled: i.enabled !== false,
    // 99차: 옵션·선택에 ID·필수 여부·값 (메뉴 연결에서 필수 옵션을 미리 골라 두려고)
    options: (i.options || []).map((o) => ({
      id: String(o.id),
      title: String(o.title || ''),
      required: isRequiredOption(o),
      choices: (o.choices || []).map((c) => ({ id: String(c.id), title: String(c.title || ''), price: choicePrice(c) })),
    })),
  }));
}

module.exports = {
  TOSS_BASE_URL,
  USER_AGENT,
  TossError,
  createTossClient,
  createFakeToss,
  fakeCatalogFromMenus,
  numericId,
  buildTossOrder,
  orderKeyOf,
  parseOrderKey,
  signWebhook,
  verifyWebhook,
  catalogView,
  parseMapEntry,
  normName,
  posSoldOutScan,
  posSoldOutOptionKeys,
  posSoldOutRescued,
  pluginLineItems,
  tossLinkHealth,
  cleanSetMap,
  setMapForPlugin,
  cleanOptLinks,
  optLinkOf,
};

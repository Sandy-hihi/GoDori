'use strict';
// 토스 POS 연동 API (64차) — app.js가 /api/toss/* 와 /api/ops/toss/* 를 여기로 넘김
//
//   POST /api/toss/webhook        토스가 보내는 웹훅 (로그인 없음, 서명 확인) — 앱 설치·주문 상태
//   POST /api/toss/plugin/hello   (96차, 로그인 없음) 토스 포스 플러그인(toss-plugin/)이 켜질 때·10분마다 보내는 신호
//                                 { merchantId, merchantName, serial, version, halls[], tables[], tableError, errors[], stage, reason } → _tossPlugin/{merchantId}
//                                 가맹점 ID가 없는 신호(플러그인 0.1.1 'boot'·오류)는 저장 없이 기록만 '[토스 플러그인] boot 가맹점 없음 …'
//                                 ★지금은 누구나 보낼 수 있음(시험용 — 저장만 하고 주문·결제는 안 건드림). 주문을 넘기기 전에 매장별 키를 붙일 것
//   POST /api/toss/plugin/poll    (100차, 포스 플러그인 — 승인된 기기 열쇠) { merchantId, serial, token } → { orders[], pollMs }
//                                 이 가맹점에 연결된 매장(via 'plugin')의 대기 주문을 가져감(한 포스만 — claimed)
//   POST /api/toss/plugin/ack     (100차) { …, orderId, ok, posOrderId, tableId, tableTitle, appended, posAmount, error } 포스에 넣은 결과
//                                 113차 lineIds: 이 고도리 주문이 포스 주문에 만든 줄 ID (포스에서 그 줄만 지웠는지 알아보려고)
//   POST /api/toss/plugin/event   (100차) { …, posOrderId, orderState, paymentState, unpaid } 포스 주문이 끝남(완료·취소) → 방 정산
//                                 113차: 열린 주문도 { …, paid, unpaid, lineIds } — 일부 결제(방 posPayment)·고도리 줄을 모두 지움(그 주문 취소)
//                                 113차 kind 'move' { posOrderId, toTableId, toTableTitle } / 'merge' { fromPosOrderId, toPosOrderId, toTableId, toTableTitle }
//                                   — 포스에서 테이블을 옮기거나 합침 → 고도리 주문의 테이블·포스 주문 번호를 따라 바꿈
//                                   114차: ★방도 테이블을 따라감 — 옮긴 테이블 이름의 방 번호(기본홀03 = 3번 방, 합석은 합친 주문이 있던 방)로
//                                   결제 대기·주문 내역·주문 문서 room을 옮기고, 원래 방이 비면 그 방 패드는 처음 화면·기본 언어로(settledAt)
//   113차 poll: body.notes[] = 플러그인 알림(세트 구성품 줄이 남음 등) → _tossPlugin/{가맹점}.notes. 1분마다 포스 상품 품절을 고도리 메뉴 posSoldOut으로
//   POST /api/toss/etc-item       (113차, 관리자) { itemId | null } 포스 상품과 연결 안 된 메뉴를 받을 포스 상품('고도리 기타' 0원 권장)
//                                 → 그 줄은 이 상품으로 넣고 줄 메모에 원래 메뉴 이름·옵션·값 (포스가 상품 값으로 계산 — 직원이 금액 확인)
//   POST /api/toss/send-order     (패드·관리자) { orderId }  주문을 포스로 보내기. 패드는 주문 직후 자동, 관리자는 '다시 보내기'
//                                 100차: via 'plugin' 매장은 서버에 'queued'로 두고 포스 플러그인이 가져감
//   GET  /api/toss/status         (관리자) 연결 상태·메뉴 연결표·보내기 실패한 주문
//   GET  /api/toss/catalog        (관리자) 포스 상품 목록 (메뉴 연결 화면용)
//   POST /api/toss/menu-map       (관리자) { map: { 고도리 메뉴 ID: 토스 상품 ID | '상품ID:옵션ID=선택ID,…' (99차) | null } }
//   POST /api/toss/set-map        (103차, 관리자) { map: { 포스 세트 상품 ID: [{ entry: '상품ID[:옵션ID=선택ID,…]', qty }] } } 통째로 바꿈
//                                 → 포스 플러그인이 poll 때 받아서(setMapRev가 바뀌었을 때만) 세트가 든 포스 주문에 구성품을 0원 줄로 덧붙임
//                                   (토스가 구성품 재고를 줄이게 — 토스 API로는 재고를 직접 못 바꿈)
//   GET  /api/ops/toss/overview   (운영자) 매장별 연결 상태 + 토스 '앱 설치' 매장 목록 + 진짜 키 등록 여부
//   POST /api/ops/toss/link       (운영자) { storeId, mode: 'fake' | 'live', merchantId? }  매장 ↔ 포스 연결
//   POST /api/ops/toss/unlink     (운영자) { storeId }
//   GET  /api/ops/toss/lookup     (운영자) ?storeId=  최근 포스로 보낸 주문 5건을 토스(또는 가짜 포스)에서 주문 키로 다시 조회 (95차)
//   GET  /api/ops/toss/plugins    (운영자) 포스 플러그인 신호 목록 + 어느 매장과 연결된 가맹점인지 (96차)
//   POST /api/ops/toss/config     (운영자) { storeId, printOrderSheet?, via?: 'plugin' | 'api' } (100차 via — 실제 포스에 주문을 넣는 길)
//   POST /api/ops/toss/plugin-device (100차, 운영자) { merchantId, serial, approved: true|false } 또는 { …, remove: true }
//   POST /api/ops/toss/plugin-serial (251차, 운영자) { storeId, serial } 포스 시리얼 미리 등록(30분·한 번) — 그 시리얼 포스가 신호를 보내면 열쇠
//   GET  /api/ops/toss/rooms?storeId=   (102차, 운영자) 결제 대기 주문이 남은 방 목록
//   POST /api/ops/toss/room-clear { storeId, room }  (102차, 운영자) 그 방 결제 대기·주문 내역 비우기(정산 표시 없이 — 패드는 그대로)
//   GET  /api/ops/toss/fake-orders?storeId=   (운영자) 가짜 포스에 들어온 주문
//   POST /api/ops/toss/fake-complete  (운영자) { storeId, orderKey, id }  가짜 포스에서 '결제 완료' 흉내 (81차 — 진짜는 주문 완료 웹훅)
//
// 방 결제 끝 (81차): 포스로 보낸 주문을 stores/{매장}/roomStatus/{방}.open 에 넣고, 완료·취소 웹훅이 오면 뺌.
//   목록이 비고 그사이 완료(COMPLETED)가 있었으면 settledAt → 그 방 패드가 로그인 때 고른 언어로 돌아감.
//   (방 이용료는 카운터 포스에서 따로 받아서 모름 — '패드로 시킨 주문이 다 결제됐는지' 기준)
//
// 보내기 조건: 매장 features.tossPos(59차, 운영자가 켬) + private/tossPos 연결(가짜 또는 진짜) + 주문에 lines(64차 패드)
// 가짜 연결(mode 'fake'): merchantId 'fake-<매장>', 상품은 그 매장 고도리 메뉴로 만든 가짜 포스 상품 (src/toss.js)

const {
  TossError, createFakeToss, fakeCatalogFromMenus, buildTossOrder, parseOrderKey, orderKeyOf, verifyWebhook, catalogView, parseMapEntry,
  pluginLineItems, cleanSetMap, setMapForPlugin, posSoldOutScan, posSoldOutOptionKeys, posSoldOutRescued, cleanOptLinks, tossLinkHealth,
} = require('./toss');
const { isOpenAt } = require('./store-hours');
const { cycleEntry, CLAIM_TIMEOUT_MS } = require('./toss-data');
const crypto = require('crypto');

const PLUGIN_POLL_MS = 3000; // 100차: 포스 플러그인이 주문을 물어보는 간격 (폴링 — 웹소켓은 커지면 바꿀 것 23번)
const PLUGIN_IDLE_MS = 30000; // 플러그인으로 보내지 않는 매장·승인 전 기기
// 292차: 서버 비용 — 플러그인은 3초마다 묻지만 Firestore 주문 조회는 '대기 주문이 생겼다'는 표시가 있을 때만.
//   표시는 이 서버(인스턴스) 메모리에만 있어서, 다른 인스턴스로 들어온 주문·서버 재시작을 위해 PLUGIN_SAFETY_MS마다 한 번은 조회.
//   (예전: 3초마다 조회 → 결과가 없어도 1 읽기 → 포스 12시간 = 하루 약 14,400 읽기)
const PLUGIN_SAFETY_MS = 60 * 1000;
const PLUGIN_AUTH_CACHE_MS = 2 * 60 * 1000; // 기기 승인 기억 (예전 30초) — 승인 취소는 최대 2분 뒤 적용
const PLUGIN_CLOSED_MS = 60 * 1000; // 292차: 매장 설정 영업 시간(앞뒤 30분) 밖이면 플러그인 확인 간격 1분 (포스를 켜 두는 매장 대비)
const PLUGIN_LINK_CACHE_MS = 5 * 60 * 1000; // 매장 연결·설정 기억 (예전 30초) — 주문을 실제로 만들 땐 새로 읽음
// 204차: 포스 플러그인 Sentry(오류·로그 수집) DSN — 승인된 기기에만 hello 답으로 줌. 비우면 플러그인은 Sentry를 안 켬.
//   DSN은 공개돼도 되는 값(보내기 전용)이지만 공개 저장소 플러그인 코드에 박지 않고 여기서 줌 → 바꿔도 플러그인 재검수 없이 서버 배포(4번)만.
//   ★토스 개발자센터 '고도리 보드게임 패드(포스)' ACL에 DSN의 수집 호스트(https://oNNN.ingest.<지역>.sentry.io)를 넣어야 보내짐.
const PLUGIN_SENTRY_DSN = 'https://279a87198a09029dfb4403ea7577f1f7@o4512527062138880.ingest.us.sentry.io/4512527090974720'; // 217차 (Sentry 프로젝트 godori-pad-pos, 미국 지역)
const HELLO_UNLINKED_MAX = 60; // 120차: 연결 안 된 가맹점 hello — 전체 10분 60번
// 250차: 기기 열쇠는 운영자 승인 없이 안 줌(토스 검수 권고 — 가맹점 ID·시리얼만으로 열쇠를 주지 않음)
//   251차: 250차의 '포스 설정 화면에 연결 코드 넣기'는 웹 워커 플러그인에 설정 화면(외부서비스 설정)이 없어서 못 씀 →
//   토스 권고의 첫째 안 '매장별로 미리 등록한 단말 시리얼에만 발급'으로: 운영자가 그 가맹점의 포스 시리얼을 등록하면
//   30분 안에 그 시리얼이 보낸 첫 신호에 한 번만 열쇠. 등록 안 된 시리얼은 기기도 안 만듦(승인 화면에 안 올라옴)
//   120차의 '승인 전 기기 최대 수'는 승인 전 기기 자체가 없어져서 뺌. 기기 표시 linkedBy 'code'는 250차 이름 그대로(= 운영자가 등록)
const DEVICE_REG_TTL_MS = 30 * 60 * 1000; // 시리얼 등록 유효 시간
const regKey = (merchantId, serial) => sha(`reg:${merchantId}:${serial}`);
const SOLD_OUT_SYNC_MS = 60 * 1000; // 113차: 포스 품절 → 고도리 메뉴 posSoldOut 확인 간격
const sha = (s) => crypto.createHash('sha256').update(String(s)).digest('hex');

const FAKE_PREFIX = 'fake-';
const CATALOG_CACHE_MS = 60 * 1000;

// 356차: 관리자 웹 '주문 기록' — 포스 계산서(토스 Open API 주문 목록)를 화면용으로 줄임
//   토스 주문 모델: lineItems[{ item{title}, itemPrice{priceValue}, optionChoices[{title, priceValue, quantity}], quantity }],
//   chargePrice{ listPrice, discountAmount, totalAmount }, orderState, orderKey, orderNumber, source, createdAt·completedAt·cancelledAt·updatedAt
//   ★테이블(방) 정보는 토스 주문 모델에 없음. 고도리가 만든 주문(orderKey 'godori-')에도 직원이 포스에서 덧붙인 줄이 섞일 수 있어
//     숨기지 않고 표시만(godori). 패드 주문 문서의 tossPos.posOrderId와 같은 계산서인지는 화면에서 맞춰 봄
const POS_ORDERS_CACHE_MS = 30 * 1000;
const HEALTH_CACHE_MS = 60 * 1000; // 360차: 연결 점검 결과 기억 시간
const POS_ORDERS_MAX_RANGE_MS = 32 * 24 * 60 * 60 * 1000; // 362차: 주문 기록 CSV(최대 31일) — 화면은 하루씩
const POS_ORDERS_LONG_MS = 2 * 24 * 60 * 60 * 1000; // 이보다 길면(CSV) 더 많이 읽음
const posNum = (v) => {
  if (v && typeof v === 'object' && 'value' in v) return posNum(v.value);
  const n = Number(v);
  return Number.isFinite(n) ? n : 0;
};
function posOrderView(o) {
  const lines = (Array.isArray(o && o.lineItems) ? o.lineItems : []).slice(0, 100).map((li) => {
    const qty = posNum(li.quantity) || 1;
    const choices = Array.isArray(li.optionChoices) ? li.optionChoices : [];
    const unit = posNum(li.itemPrice && li.itemPrice.priceValue)
      + choices.reduce((n, c) => n + posNum(c.priceValue) * (posNum(c.quantity) || 1), 0);
    return {
      name: String((li.item && li.item.title) || '이름 없음').slice(0, 80),
      qty,
      options: choices.map((c) => {
        const t = String(c.title || '').slice(0, 40);
        const q = posNum(c.quantity) || 1;
        return q > 1 ? `${t}×${q}` : t;
      }).filter(Boolean),
      amount: unit * qty,
    };
  });
  const cp = (o && o.chargePrice) || {};
  const state = String((o && o.orderState) || '');
  const at = (o && (state === 'CANCELLED' ? o.cancelledAt : o.completedAt)) || (o && (o.updatedAt || o.createdAt)) || null;
  return {
    id: String((o && o.id) || ''),
    state,
    number: o && o.orderNumber != null ? String(o.orderNumber).slice(0, 40) : '',
    source: String((o && o.source) || ''),
    godori: String((o && o.orderKey) || '').startsWith('godori-'),
    at: at ? String(at) : null,
    createdAt: o && o.createdAt ? String(o.createdAt) : null,
    total: posNum(cp.totalAmount),
    discount: Math.abs(posNum(cp.discountAmount)), // 428차: 토스는 할인을 음수(-300)로 줌 — 화면 '할인 -300원'·CSV는 양수로
    lines,
  };
}
const ORDER_EVENTS = {
  'order.order.accepted.v1': 'ACCEPTED',
  'order.order.declined.v1': 'DECLINED',
  'order.order.expired.v1': 'EXPIRED',
  'order.order.opened.v1': 'OPENED',
  'order.order.completed.v1': 'COMPLETED',
  'order.order.cancelled.v1': 'CANCELLED',
};

// 주문이 끝난 상태 — 방 결제 대기 목록에서 뺌 (COMPLETED만 '결제 완료'로 셈)
const TERMINAL = new Set(['COMPLETED', 'CANCELLED', 'DECLINED', 'EXPIRED']);
// 114차: 포스 테이블 이름 → 방 번호 (플러그인 pickTable의 반대: 'N번방'·'방N'·'N번'·'roomN'·'N' → 없으면 이름 끝 숫자). 카운터 등은 null
function roomFromTableTitle(title) {
  const s = String(title || '').replace(/\s+/g, '').toLowerCase();
  const m = /^(?:(\d{1,3})번방?|방(\d{1,3})|room(\d{1,3})|(\d{1,3}))$/.exec(s);
  if (m) return Number(m[1] || m[2] || m[3] || m[4]) || null;
  const end = /(\d{1,3})$/.exec(s);
  return end ? Number(end[1]) || null : null;
}
const roomOf = (order) => {
  const m = /^#(\d{1,3})$/.exec(String((order && order.room) || ''));
  return m ? Number(m[1]) : null;
};

// data: src/toss-data.js   live: 진짜 토스 클라이언트(키 없으면 null)   webhookSecret: 웹훅 비밀값(없으면 웹훅 503)
function createTossRoutes({ data, stores, live = null, webhookSecret = '', now = () => Date.now(), httpError, onPosLines = null, onSettled = null, blockLink = null }) {
  const fake = createFakeToss({
    now,
    sandbox: {
      merchant: async (mid) => ({ id: mid, name: '가짜 포스(개발용)' }),
      catalog: async (mid) => fakeCatalogFromMenus(await data.listMenus(String(mid).slice(FAKE_PREFIX.length))),
      addOrder: (mid, order) => data.addFakeOrder(mid, order),
    },
  });

  function clientFor(cfg) {
    if (cfg.mode === 'fake') return fake;
    if (!live) throw httpError(503, 'TOSS_NO_KEYS', '토스 키가 아직 서버에 등록되지 않았어요. (운영자: 토스 비밀값 등록 후 배포)');
    return live;
  }

  // 포스 상품 목록 — 같은 가맹점이면 1분 기억 (주문마다 토스를 부르지 않게). 가짜는 메뉴가 바로 반영되게 기억 안 함
  const catalogCache = new Map();
  const posOrdersCache = new Map(); // 356차: 주문 기록 포스 계산서 (30초)
  const healthCache = new Map(); // 360차: 연결 점검 결과 (매장 → { at, result }, 60초) — 연결·메뉴 연결을 바꾸면 비움(linkCache.clear()와 같이). 매장 설정·토스 POS 탭을 열 때마다 메뉴 문서를 다 읽던 것을 줄임
  async function catalogOf(cfg, { fresh = false } = {}) {
    const key = `${cfg.mode}:${cfg.merchantId}`;
    const hit = catalogCache.get(key);
    if (!fresh && cfg.mode !== 'fake' && hit && now() - hit.at < CATALOG_CACHE_MS) return hit.items;
    const items = await clientFor(cfg).listCatalogItems(cfg.merchantId);
    catalogCache.set(key, { items, at: now() });
    return items;
  }

  const tossFail = (e) => {
    if (e instanceof TossError) return httpError(e.status === 429 ? 429 : 502, e.code, `토스: ${e.message}`);
    return e;
  };

  async function linkedConfig(storeId) {
    const account = await stores.getAccount(storeId);
    if (!account || !account.features || account.features.tossPos !== true) {
      throw httpError(409, 'TOSS_OFF', '이 매장은 토스 POS 연동을 쓰지 않아요. (운영자 페이지에서 켜야 해요)');
    }
    const cfg = await data.getConfig(storeId);
    if (!cfg || !cfg.merchantId) throw httpError(409, 'TOSS_NOT_LINKED', '아직 포스와 연결되지 않았어요. 운영자에게 연결을 요청해 주세요.');
    return cfg;
  }

  // 81차: 포스로 들어간 주문을 그 방 결제 대기 목록에 (실패해도 주문 보내기는 성공으로)
  // 84차: 손님 패드 '주문 내역'용 요약도 같이 (roomStatus.cycle)
  async function trackOpen(storeId, order, orderId) {
    const room = roomOf(order);
    if (room == null) return;
    try {
      await data.openRoomOrder(storeId, room, orderId, cycleEntry(orderId, order, new Date(now()).toISOString()));
    } catch (e) {
      console.error('[토스] 방 결제 목록', storeId, orderId, e);
    }
  }

  // 포스 주문 상태 반영 (웹훅·가짜 포스 '결제 완료') → 끝난 상태면 방 목록에서 빼고 정산 여부 돌려줌
  async function applyOrderEvent(storeId, orderId, order, state, atIso, reason = '') {
    await data.setOrderToss(storeId, orderId, { posState: state, posStateAt: atIso, ...(reason ? { posReason: reason } : {}) });
    const room = roomOf(order);
    if (!TERMINAL.has(state) || room == null) return { settled: false, open: null };
    const r = await data.closeRoomOrder(storeId, room, orderId, { paid: state === 'COMPLETED', atIso });
    // 125차: 방 결제가 다 끝나면(정산) 그 방에서 아직 서빙 완료를 안 누른 음식 주문도 '완료'로
    //   (보드게임 카페는 나갈 때 결제 — 사용자 결정. 먼저 결제하고 나중에 받는 주문도 주문현황에서 빠짐)
    if (r && r.settled === true) {
      try {
        const n = await data.completeRoomOrders(storeId, room, atIso);
        if (n) console.log(`[토스] ${storeId} ${room}번 방 정산 — 서빙 안 한 주문 ${n}건 완료로`);
      } catch (e) {
        console.error('[토스] 정산 뒤 주문 완료 실패', storeId, room, e);
      }
      // 329차: 정산된 방의 손님 폰 세션을 닫음(QR 재사용 방지) — 실패해도 정산은 그대로
      if (onSettled) Promise.resolve().then(() => onSettled(storeId, room, order)).catch((e) => console.warn('[토스] 손님 폰 세션 닫기 실패', storeId, room, e && e.message));
    }
    return r;
  }

  // ── 주문 보내기 ──
  async function sendOrder(user, orderId) {
    const cfg = await linkedConfig(user.store);
    if (cfg.mode === 'live' && cfg.via === 'plugin') return queueForPlugin(user, orderId);
    const claim = await data.claimOrder(user.store, orderId, now());
    if (!claim.order) throw httpError(404, 'NO_ORDER', '없는 주문이에요.');
    if (user.pad === true && claim.order.room !== `#${Number(user.room)}`) {
      throw httpError(403, 'FORBIDDEN', '이 방의 주문이 아니에요.');
    }
    if (!claim.ok) {
      const t = claim.order.tossPos || {};
      return { ok: t.state === 'sent', already: true, tossPos: t };
    }
    const nowIso = new Date(now()).toISOString();
    try {
      const catalog = await catalogOf(cfg);
      const { body, warnings } = buildTossOrder({
        storeId: user.store,
        orderId,
        order: claim.order,
        menuMap: cfg.menuMap || {},
        optLinks: cfg.optLinks || [], // 279차
        catalogById: new Map(catalog.map((i) => [String(i.id), i])),
        nowIso,
      });
      const created = await clientFor(cfg).createOrder(cfg.merchantId, body, { printOrderSheet: cfg.printOrderSheet === true });
      const patch = {
        state: 'sent', mode: cfg.mode, posOrderId: String((created && created.id) || ''), sentAt: nowIso,
        warnings, code: undefined, error: undefined, failedAt: undefined,
      };
      await data.setOrderToss(user.store, orderId, patch, { countAttempt: true });
      await trackOpen(user.store, claim.order, orderId);
      return { ok: true, tossPos: patch };
    } catch (e) {
      const known = e instanceof TossError || (e && e.status && e.code);
      if (!known) console.error('[토스] 보내기 오류', user.store, orderId, e);
      // 같은 orderKey = 이미 포스에 들어간 주문 (예: 응답을 못 받은 채 다시 보냄) → 보낸 것으로 봄
      if (e && e.code === 'DUPLICATED_ORDER_KEY') {
        const patch = { state: 'sent', mode: cfg.mode, sentAt: nowIso, warnings: ['포스에 이미 들어가 있던 주문이에요.'] };
        await data.setOrderToss(user.store, orderId, patch, { countAttempt: true });
        await trackOpen(user.store, claim.order, orderId);
        return { ok: true, tossPos: patch };
      }
      const patch = {
        state: 'failed', mode: cfg.mode, failedAt: nowIso,
        code: String((e && e.code) || 'ERROR'),
        error: known ? String(e.message) : '포스로 보내지 못했어요. 잠시 후 다시 시도해 주세요.',
      };
      await data.setOrderToss(user.store, orderId, patch, { countAttempt: true });
      return { ok: false, tossPos: patch };
    }
  }

  // 292차: 매장별 '조회해 볼 주문이 있을 수 있음' 표시와 마지막 조회 시각 (이 인스턴스 메모리)
  const pluginPending = new Map(); // storeId → 표시를 켠 횟수(세대) — 조회 중에 새로 켜진 표시는 안 지우려고
  const pluginCheckedAt = new Map(); // storeId → ms
  function pluginShouldCheck(storeId) {
    return pluginPending.has(storeId) || now() - (pluginCheckedAt.get(storeId) || 0) >= PLUGIN_SAFETY_MS;
  }
  let pluginSeq = 0; // 계속 커지기만 하는 번호 — 지웠다 다시 켠 표시도 다른 세대로 보이게
  function pluginMark(storeId) {
    pluginPending.set(storeId, ++pluginSeq);
  }
  // 100차: 포스 플러그인으로 보내는 매장 — 서버에 'queued'로 두면 포스 플러그인이 가져가서 방에 연결된 테이블에 넣음
  async function queueForPlugin(user, orderId) {
    const order = await data.getOrder(user.store, orderId);
    if (!order) throw httpError(404, 'NO_ORDER', '없는 주문이에요.');
    if (user.pad === true && order.room !== `#${Number(user.room)}`) throw httpError(403, 'FORBIDDEN', '이 방의 주문이 아니에요.');
    const t = order.tossPos || {};
    if (['sent', 'queued', 'claimed'].includes(t.state)) return { ok: true, already: true, tossPos: t };
    if (t.state === 'dismissed') return { ok: false, already: true, tossPos: t }; // 290차: 관리자가 지운 주문은 다시 안 보냄
    const nowIso = new Date(now()).toISOString();
    if ((!Array.isArray(order.lines) || !order.lines.length) && !(Array.isArray(order.posLines) && order.posLines.length)) { // 377차: 시간 요금(posLines)은 됨
      const patch = { state: 'failed', mode: 'plugin', failedAt: nowIso, code: 'NO_LINES', error: '예전 패드에서 들어온 주문이라 포스로 보낼 수 없어요. 포스에 직접 입력해 주세요.' };
      await data.setOrderToss(user.store, orderId, patch, { countAttempt: true });
      return { ok: false, tossPos: patch };
    }
    const patch = {
      state: 'queued', mode: 'plugin', queuedAt: nowIso,
      code: undefined, error: undefined, failedAt: undefined, claimedBy: undefined, claimedAtMs: undefined,
    };
    await data.setOrderToss(user.store, orderId, patch);
    pluginMark(user.store); // 292차: 이 서버로 오는 다음 확인 때 바로 조회
    return { ok: true, queued: true, tossPos: patch };
  }

  // ── 포스 플러그인 (100차) ──
  // 기기 = 가맹점 + 포스 시리얼. 처음 신호(hello) 때 서버가 열쇠(token)를 주고, 운영자가 승인해야 주문을 받음.
  // (플러그인 코드는 공개 저장소라 코드 안에 비밀값을 둘 수 없음 → 기기마다 받은 열쇠 + 운영자 승인)
  const authCache = new Map(); // `${merchantId}:${serial}:${sha(token)}` → { approved, at }
  async function pluginDevice(body) {
    const merchantId = String(body.merchantId == null ? '' : body.merchantId);
    const serial = cleanText(body.serial, 40);
    if (!/^\d{1,19}$/.test(merchantId) || !serial) throw httpError(400, 'INVALID_PLUGIN', '가맹점·포스 기기 정보가 없어요.');
    const token = String(body.token || '').slice(0, 100);
    const dev = (await data.getPluginDevices(merchantId))[serial] || null;
    // 250차: 연결 코드로 만든 기기만(linkedBy 'code') — 예전 방식(hello만으로 받은) 열쇠는 더 받지 않음 = 기존 열쇠 폐기
    const ok = !!(dev && token && dev.linkedBy === 'code' && dev.tokenHash === sha(token));
    return { merchantId, serial, dev, ok, approved: ok && dev.approved === true };
  }
  async function pluginAuth(body) {
    const key = `${body.merchantId}:${body.serial}:${sha(body.token || '')}`;
    const hit = authCache.get(key);
    let auth;
    if (hit && now() - hit.at < PLUGIN_AUTH_CACHE_MS) {
      auth = hit.auth;
    } else {
      auth = await pluginDevice(body);
      authCache.set(key, { auth, at: now() });
    }
    if (!auth.approved) throw httpError(403, 'PLUGIN_NOT_APPROVED', '운영자 승인 전인 포스 기기예요.');
    return auth;
  }
  const linkCache = new Map(); // merchantId → { v: { storeId, cfg } | null, at }
  async function pluginStore(merchantId, { fresh = false } = {}) {
    const hit = linkCache.get(merchantId);
    if (!fresh && hit && now() - hit.at < PLUGIN_LINK_CACHE_MS) return hit.v;
    // 216차: 한 가맹점이 두 매장에 연결돼 있으면(예: 테스트 포스를 platform6에서 안 끊고 test1에도 연결) 예전엔 목록에서
    //   먼저 나온 매장으로 감 → 토스 연동을 켠 매장(features.tossPos)을 먼저, 없으면 예전처럼 처음 연결된 매장
    let v = null;
    let off = null;
    for (const s of await stores.listStores()) {
      const cfg = await data.getConfig(s.id);
      if (cfg && cfg.mode === 'live' && String(cfg.merchantId) === merchantId) {
        if (s.features && s.features.tossPos === true) {
          v = { storeId: s.id, cfg };
          break;
        }
        if (!off) off = { storeId: s.id, cfg };
      }
    }
    if (!v) v = off;
    if (v && data.getStoreHours) {
      try { v.hours = await data.getStoreHours(v.storeId); } catch (e) { v.hours = null; }
    }
    linkCache.set(merchantId, { v, at: now() });
    return v;
  }

  // 103차: 세트 구성표 — 플러그인이 가진 번호(setMapRev)와 다를 때만 보냄
  function setsFor(cfg, body) {
    const rev = Number(cfg.setMapRev) || 0;
    if (Number(body.setMapRev) === rev) return {};
    return { setMapRev: rev, sets: setMapForPlugin(cfg.setMap || {}) };
  }

  // 113차: 연결 안 된 메뉴 줄(AD_HOC) → '고도리 기타' 포스 상품 줄 (값 0 — 포스는 상품 값으로 계산, 메모에 원래 값)
  function etcLine(li, etc, warnings) {
    if (li.targetType === 'ITEM') return li;
    const opts = li.optionChoices || [];
    const unit = Math.max(0, Number(li.itemPrice && li.itemPrice.priceValue) || 0) + opts.reduce((s, c) => s + Math.max(0, Number(c.price) || 0), 0);
    const name = String((li.item && li.item.title) || '');
    const optText = opts.map((c) => `${c.title}${Number(c.price) ? `+${Number(c.price)}` : ''}`).join(', ');
    warnings.push(`'${name}'은(는) 포스 상품과 연결되지 않아 '${etc.title}'(으)로 넣었어요 — 포스에서 금액(${unit * li.quantity}원)을 확인해 주세요.`);
    return {
      diningOption: 'HERE', targetType: 'ITEM', targetId: String(etc.id),
      itemPrice: { ...(li.itemPrice || {}), title: String(etc.title || ''), priceValue: 0 },
      quantity: li.quantity, optionChoices: [],
      memo: `${name}${optText ? ` (${optText})` : ''} ${unit}원`,
    };
  }

  // 113차: 포스 플러그인 알림 저장
  async function saveNotes(merchantId, raw) {
    const notes = (Array.isArray(raw) ? raw : []).slice(0, 10).map((n) => cleanText(n, 200)).filter(Boolean);
    if (!notes.length) return;
    const at = new Date(now()).toISOString();
    await data.addPluginNotes(merchantId, notes.map((text) => ({ at, text })));
    console.log(`[토스 플러그인] 가맹점 ${merchantId} 알림: ${notes.join(' | ')}`);
  }

  // 113차: 포스 품절 → 고도리 메뉴 posSoldOut (메뉴 연결된 포스 상품 기준, 1분마다, 바뀐 메뉴만 씀)
  //   토스는 품절을 바꾸는 API가 없어서 반대 방향(고도리 → 포스)은 못 함
  const soldOutSyncAt = new Map(); // storeId → ms
  // 287차: 포스 품절 따라가기를 끄거나 꺼 둔 매장 — 따라온 품절 표시를 모두 풀어 줌 (포스 재고 숫자가 꼬여 잘못 품절일 때 사장님이 끌 수 있게)
  async function clearPosSoldOut(storeId, cfg) {
    const menus = Array.isArray(cfg.posSoldOutMenus) ? cfg.posSoldOutMenus.map(String) : [];
    const choiceIds = (Array.isArray(cfg.posSoldOutChoices) ? cfg.posSoldOutChoices : []).map((s) => String(s).split(':')[0]);
    if (!menus.length && !choiceIds.length) return;
    await data.setMenusPosSoldOut(storeId, Object.fromEntries(menus.map((id) => [id, false])));
    await data.setMenusPosSoldOutOptions(storeId, Object.fromEntries(choiceIds.map((id) => [id, []])));
    await data.patchConfig(storeId, { posSoldOutMenus: [], posSoldOutChoices: [] });
    cfg.posSoldOutMenus = [];
    cfg.posSoldOutChoices = [];
    console.log(`[토스] 포스 품절 따라가기 꺼짐 → 따라온 품절 표시 풀음 ${storeId}: 메뉴 ${menus.length}개 · 선택지 ${choiceIds.length}개`);
  }
  // 289차: 메뉴·옵션 연결을 바꾸면 다음 확인 때 선택지 품절을 모든 메뉴 다시 계산(같은 품절이어도 품절로 갈 옵션이 바뀔 수 있음)
  //   — 비우지 않고 표식(',~')만 붙여야 서명이 사라진 메뉴의 옛 품절 표시도 풀림. 메뉴 읽기는 저장할 때 한 번만 늘어남
  async function staleSoldOutChoices(storeId) {
    const cfg = (await data.getConfig(storeId)) || {};
    const list = Array.isArray(cfg.posSoldOutChoices) ? cfg.posSoldOutChoices.map(String) : [];
    if (list.length) await data.patchConfig(storeId, { posSoldOutChoices: list.map((s) => (s.endsWith(',~') ? s : `${s},~`)) });
    soldOutSyncAt.delete(storeId);
    linkCache.clear(); healthCache.clear(); // 292차: 연결 설정 기억이 5분이라 — 메뉴·옵션 연결을 바꾸면 이 서버는 바로 새로 읽게
  }
  async function syncPosSoldOut(storeId, cfg) {
    if (cfg.soldOutSync === false) {
      try { await clearPosSoldOut(storeId, cfg); } catch (e) { console.error('[토스] 포스 품절 표시 풀기 실패', storeId, e && e.message ? e.message : e); }
      return;
    }
    const t = now();
    if (t - (soldOutSyncAt.get(storeId) || 0) < SOLD_OUT_SYNC_MS) return;
    soldOutSyncAt.set(storeId, t);
    try {
      const catalog = await catalogOf(cfg);
      // 120차: 골라 둔 필수 선택(예: 에이드 › 자몽)이 품절이어도 그 메뉴 품절 + 옵션 선택지 품절은 menus/{id}.posSoldOutOptions
      const scan = posSoldOutScan(cfg.menuMap, catalog, cfg.optLinks || []); // 287차: 바꿔 보낼 상품 품절도
      // 289차: 메인 상품 품절이지만 '다른 포스 상품' 옵션으로 살릴 수 있는 후보 — 선택지(choiceSig '!main')가 바뀔 때만 메뉴를 보고 정함,
      //   안 바뀌었으면 지난번 결정(posSoldOutMenus에 있었는지) 그대로 → 메뉴 읽기 늘지 않음
      const partial = new Set(scan.partial || []);
      const rescued = new Map();
      // 선택지 품절: 바뀐 메뉴만 고도리 메뉴 옵션 이름으로 다시 계산 (바뀐 게 있을 때만 메뉴를 읽음)
      const sigOf = (list) => new Map((list || []).map((s) => [String(s).split(':')[0], String(s)]));
      const prev = sigOf(Array.isArray(cfg.posSoldOutChoices) ? cfg.posSoldOutChoices : []);
      const cur = sigOf(scan.choiceSig);
      const changedIds = [...new Set([...prev.keys(), ...cur.keys()])].filter((id) => prev.get(id) !== cur.get(id));
      if (changedIds.length) {
        const byId = new Map(catalog.map((i) => [String(i.id), i]));
        const menus = new Map((await data.listMenus(storeId)).map((m) => [String(m.id), m]));
        const optChanges = {};
        for (const id of changedIds) {
          const menu = menus.get(id);
          if (!menu) continue;
          const e = parseMapEntry((cfg.menuMap || {})[id]);
          optChanges[id] = cur.has(id) && e ? posSoldOutOptionKeys({ ...menu, id }, cfg.menuMap[id], byId.get(e.itemId), cfg.optLinks || [], byId) : [];
          if (partial.has(id)) rescued.set(id, posSoldOutRescued({ ...menu, id }, cfg.optLinks || [], byId)); // 289차
        }
        await data.setMenusPosSoldOutOptions(storeId, optChanges);
        console.log(`[토스] 포스 선택지 품절 → 고도리 ${storeId}: 바뀐 메뉴 ${Object.keys(optChanges).length}개`);
      }
      const before = (Array.isArray(cfg.posSoldOutMenus) ? cfg.posSoldOutMenus.map(String) : []).sort();
      const partialSold = [...partial].filter((id) => (rescued.has(id) ? !rescued.get(id) : before.includes(id)));
      const next = [...new Set([...scan.menus, ...partialSold])].sort();
      const menusChanged = before.join(',') !== next.join(',');
      if (menusChanged) {
        const changes = {};
        for (const id of next) if (!before.includes(id)) changes[id] = true;
        for (const id of before) if (!next.includes(id)) changes[id] = false;
        await data.setMenusPosSoldOut(storeId, changes);
        console.log(`[토스] 포스 품절 → 고도리 ${storeId}: 품절 ${next.length}개 (바뀐 메뉴 ${Object.keys(changes).length}개)`);
      }
      // 289차: 기억(posSoldOutChoices·posSoldOutMenus)은 메뉴를 다 쓴 뒤 한 번에 — 중간에 실패하면 다음 분에 다시 계산
      if (changedIds.length || menusChanged) {
        await data.patchConfig(storeId, { posSoldOutChoices: scan.choiceSig, posSoldOutMenus: next });
        cfg.posSoldOutChoices = scan.choiceSig;
        cfg.posSoldOutMenus = next;
      }
    } catch (e) {
      console.error('[토스] 포스 품절 확인 실패', storeId, e && e.message ? e.message : e);
    }
  }

  async function pluginPoll(body, ctx) {
    const auth = await pluginAuth(body);
    ctx.rate(`toss-plugin-poll:${auth.merchantId}:${auth.serial}`, 60, 60 * 1000, '포스 플러그인 주문 확인');
    await saveNotes(auth.merchantId, body.notes);
    const link = await pluginStore(auth.merchantId);
    if (!link) return { orders: [], pollMs: PLUGIN_IDLE_MS, idle: true };
    if (link.cfg.via !== 'plugin') return { orders: [], pollMs: PLUGIN_IDLE_MS, idle: true, ...setsFor(link.cfg, body) };
    let { storeId, cfg } = link;
    await syncPosSoldOut(storeId, cfg);
    // 292차: 대기 주문 표시가 없고 마지막 조회가 1분 안이면 Firestore를 안 읽고 '없음'
    const pollMs = isOpenAt(link.hours, now(), 30) === false ? PLUGIN_CLOSED_MS : PLUGIN_POLL_MS;
    if (!pluginShouldCheck(storeId)) return { orders: [], pollMs, ...setsFor(cfg, body) };
    const nowMs = now();
    const nowIso = new Date(nowMs).toISOString();
    const gen = pluginPending.get(storeId);
    const listed = await data.listPluginOrders(storeId);
    pluginCheckedAt.set(storeId, nowMs);
    // queued·claimed가 남아 있으면(가져갔는데 아직 답이 없는 주문 포함) 다음 확인 때도 조회, 없으면 표시 지움
    //   — 단, 조회하는 사이에 이 서버로 새 주문이 들어와 표시가 다시 켜졌으면(세대가 바뀜) 안 지움
    if (listed.length) {
      if (!pluginPending.has(storeId)) pluginMark(storeId);
    } else if (pluginPending.get(storeId) === gen) {
      pluginPending.delete(storeId);
    }
    const waiting = listed
      .filter((o) => {
        const t = o.tossPos || {};
        return t.state === 'queued' || nowMs - (Number(t.claimedAtMs) || 0) > CLAIM_TIMEOUT_MS;
      })
      .sort((a, b) => String((a.tossPos || {}).queuedAt || '').localeCompare(String((b.tossPos || {}).queuedAt || '')))
      .slice(0, 5);
    const out = [];
    let catalogById = null;
    if (waiting.length) {
      // 292차: 연결 설정은 5분 기억하지만, 주문을 만들 땐 메뉴 연결이 최신이어야 해서 새로 읽음
      const freshLink = await pluginStore(auth.merchantId, { fresh: true });
      // 그새 연결이 끊겼거나 다른 매장으로 옮겼거나 플러그인 방식이 아니면 가져가지 않음(다음 확인 때 새 연결로)
      if (!freshLink || freshLink.storeId !== storeId || freshLink.cfg.via !== 'plugin') {
        return { orders: [], pollMs, ...setsFor(cfg, body) };
      }
      cfg = freshLink.cfg;
    }
    for (const o of waiting) {
      const order = await data.claimPluginOrder(storeId, o.id, auth.serial, nowMs);
      if (!order) continue;
      try {
        if (!catalogById) catalogById = new Map((await catalogOf(cfg)).map((i) => [String(i.id), i]));
        // 377차: 퇴실 시간 요금(src/stay-routes.js) — 줄이 이미 포스 상품 ID라 메뉴 연결 없이 그대로 (시간 상품 + 분 옵션, 수량 = 인원)
        if (Array.isArray(order.posLines)) {
          const lines = order.posLines.slice(0, 100).map((l) => ({
            diningOption: 'HERE', targetType: 'ITEM', targetId: String(l.itemId),
            itemPrice: { title: String(l.label || ''), priceType: 'FIXED', priceUnit: 1, priceValue: 0, isTaxFree: false, taxInclusive: true },
            quantity: Math.min(999, Math.max(1, Number(l.qty) || 1)),
            optionChoices: l.choiceId != null ? [{ optionId: String(l.optionId), optionChoiceId: String(l.choiceId), quantity: 1 }] : [],
          }));
          const missing = lines.filter((li) => !catalogById.has(li.targetId)).map((li) => li.itemPrice.title || li.targetId);
          if (!lines.length || missing.length) {
            throw new TossError(400, 'NOT_MAPPED', `포스에 없는 시간 요금 상품이 있어요: ${missing.join(', ') || '줄 없음'} — 관리자 웹 '이용 요금'에서 포스 상품 연결을 확인해 주세요.`);
          }
          out.push({
            orderId: o.id, orderKey: orderKeyOf(storeId, o.id), room: roomOf(order), memo: order.kind === 'stayIn' ? '고도리 입실' : '고도리 이용 요금', // 380차 입실 주문
            price: Number(order.price) || null, lineItems: pluginLineItems(lines, catalogById), warnings: [],
          });
          continue;
        }
        const { body: built, warnings } = buildTossOrder({ storeId, orderId: o.id, order, menuMap: cfg.menuMap || {}, optLinks: cfg.optLinks || [], catalogById, nowIso });
        // 113차: 연결 안 된 메뉴 → 관리자가 정한 '고도리 기타' 포스 상품 줄 + 메모(원래 이름·옵션·값). 포스는 그 상품 값으로 계산
        const etc = cfg.etcItemId ? catalogById.get(String(cfg.etcItemId)) : null;
        const lines = etc ? built.order.lineItems.map((li) => etcLine(li, etc, warnings)) : built.order.lineItems;
        // 포스 플러그인은 포스 상품 ID 없는 줄(연결 안 된 메뉴·옵션 이름이 달라 이름만 보내는 줄)을 받지 않음 (SDK가 item.id 숫자를 요구)
        const unmapped = lines.filter((li) => li.targetType !== 'ITEM').map((li) => (li.item && li.item.title) || '?');
        if (unmapped.length) {
          throw new TossError(400, 'NOT_MAPPED', `포스 상품과 연결되지 않은 메뉴가 있어요: ${unmapped.join(', ')}`
            + `${warnings.length ? ` (${warnings.join(' / ')})` : ''} — 관리자 웹 토스 POS 설정 '메뉴 연결'에서 연결한 뒤 다시 보내 주세요.`
            + `${cfg.etcItemId && !etc ? ' (연결 안 된 메뉴를 받을 포스 상품이 포스에 없어요)' : ''}`);
        }
        out.push({
          orderId: o.id, orderKey: built.order.orderKey, room: roomOf(order), memo: built.order.memo,
          price: built.order.chargePrice ? built.order.chargePrice.totalAmount : null,
          lineItems: pluginLineItems(lines, catalogById), warnings,
        });
      } catch (e) {
        const known = e instanceof TossError || (e && e.status && e.code);
        if (!known) console.error('[토스 플러그인] 주문 만들기 오류', storeId, o.id, e);
        await data.setOrderToss(storeId, o.id, {
          state: 'failed', mode: 'plugin', failedAt: nowIso, code: String((e && e.code) || 'ERROR'),
          error: known ? String(e.message) : '포스로 보낼 주문을 만들지 못했어요.', claimedBy: undefined, claimedAtMs: undefined,
        }, { countAttempt: true });
      }
    }
    return { orders: out, pollMs, ...setsFor(cfg, body) };
  }

  async function pluginAck(body, ctx) {
    const auth = await pluginAuth(body);
    ctx.rate(`toss-plugin-ack:${auth.merchantId}`, 120, 60 * 1000, '포스 플러그인 결과');
    const link = await pluginStore(auth.merchantId);
    if (!link) throw httpError(409, 'TOSS_NOT_LINKED', '이 가맹점과 연결된 매장이 없어요.');
    const orderId = String(body.orderId || '');
    if (!/^[A-Za-z0-9]{1,40}$/.test(orderId)) throw httpError(400, 'INVALID_ORDER', '주문 ID가 올바르지 않아요.');
    const order = await data.getOrder(link.storeId, orderId);
    if (!order) throw httpError(404, 'NO_ORDER', '없는 주문이에요.');
    const t = order.tossPos || {};
    if (t.state === 'sent') return { ok: true, already: true };
    if (t.state !== 'claimed' || t.claimedBy !== auth.serial) throw httpError(409, 'NOT_YOURS', '이 포스가 가져간 주문이 아니에요.');
    const nowIso = new Date(now()).toISOString();
    const warnings = (Array.isArray(body.warnings) ? body.warnings : []).slice(0, 10).map((w) => cleanText(w, 200)).filter(Boolean);
    if (body.ok === true) {
      const posOrderId = cleanText(body.posOrderId, 40);
      if (!posOrderId) throw httpError(400, 'NO_POS_ORDER', '포스 주문 ID가 없어요.');
      // 113차: 이 주문이 만든 포스 줄 ID (포스에서 그 줄을 지웠는지 알아보려고)
      const lineIds = (Array.isArray(body.lineIds) ? body.lineIds : []).slice(0, 100).map((x) => cleanText(x, 60)).filter(Boolean);
      const patch = {
        state: 'sent', mode: 'plugin', posOrderId, sentAt: nowIso, tableId: cleanNum(body.tableId), tableTitle: cleanText(body.tableTitle, 40),
        appended: body.appended === true, warnings, claimedAtMs: undefined, ...(lineIds.length ? { lineIds } : {}),
      };
      await data.setOrderToss(link.storeId, orderId, patch, { countAttempt: true });
      await trackOpen(link.storeId, order, orderId);
      console.log(`[토스 플러그인] 주문 ${link.storeId}/${orderId} ${order.room || ''} → 포스 주문 ${posOrderId} 테이블 ${patch.tableTitle || '-'}`
        + `${patch.appended ? ' (열린 주문에 덧붙임)' : ''} · 고도리 ${order.price || '?'}원 / 포스 ${cleanNum(body.posAmount) == null ? '?' : cleanNum(body.posAmount)}원`
        + `${warnings.length ? ` · ${warnings.join(' | ')}` : ''}`);
      return { ok: true };
    }
    const patch = {
      state: 'failed', mode: 'plugin', failedAt: nowIso, code: cleanText(body.code, 40) || 'PLUGIN_FAILED',
      error: cleanText(body.error, 200) || '포스에 주문을 넣지 못했어요.', warnings, claimedBy: undefined, claimedAtMs: undefined,
    };
    await data.setOrderToss(link.storeId, orderId, patch, { countAttempt: true });
    console.log(`[토스 플러그인] 주문 ${link.storeId}/${orderId} 실패: ${patch.code} ${patch.error}`);
    return { ok: true };
  }

  // 포스 주문이 끝나면(완료·취소) 그 포스 주문에 들어간 고도리 주문을 모두 정리 → 방 정산
  async function pluginEvent(body, ctx) {
    const auth = await pluginAuth(body);
    const kind = cleanText(body.kind, 10) || 'state';
    // 313차: 재고용 'lines' 신호는 포스 주문마다 와서 따로 셈(상태 신호 한도에 안 섞이게)
    if (kind === 'lines') ctx.rate(`toss-plugin-lines:${auth.merchantId}`, 240, 60 * 1000, '포스 주문 줄 신호');
    else ctx.rate(`toss-plugin-event:${auth.merchantId}`, 120, 60 * 1000, '포스 플러그인 신호');
    const link = await pluginStore(auth.merchantId);
    if (!link) return { ok: true, matched: 0 };
    const nowIso = new Date(now()).toISOString();
    if (kind === 'lines') return pluginLinesEvent(link, body);
    if (kind === 'move' || kind === 'merge') return pluginMoveEvent(link.storeId, kind, body, nowIso);
    if (kind === 'bills') return syncRoomBills(link.storeId, link.cfg, body.bills, nowIso); // 117차
    const posOrderId = cleanText(body.posOrderId, 40);
    if (!posOrderId) throw httpError(400, 'NO_POS_ORDER', '포스 주문 ID가 없어요.');
    const orderState = cleanText(body.orderState, 20);
    const unpaid = Math.max(0, Number(body.unpaid) || 0);
    const paid = Math.max(0, Number(body.paid) || 0);
    // 113차: 아직 열린 포스 주문 — 일부 결제(나눠 내기)·고도리 줄만 지움
    if (orderState === 'OPENED' || orderState === 'REQUESTED') {
      const list = await data.findOrdersByPosOrder(link.storeId, posOrderId);
      if (!list.length) return { ok: true, matched: 0 };
      const present = Array.isArray(body.lineIds) ? new Set(body.lineIds.map((x) => String(x))) : null;
      let cancelled = 0;
      let partial = 0;
      // 115차: 줄이 '지워졌는지'는 포스 주문 줄 수가 줄었을 때만 봄 — 합석하면 포스가 줄 ID를 새로 만들어서
      //   예전 줄 ID가 다 안 보여도 줄 수는 늘어남(→ 취소로 잘못 보던 것: 합석하면 금액이 꼬임). 그때는 줄 추적만 그만둠
      const live = list.filter((o) => !TERMINAL.has((o.tossPos || {}).posState));
      const known = new Set(live.flatMap((o) => (Array.isArray((o.tossPos || {}).lineIds) ? o.tossPos.lineIds.map(String) : [])));
      const counts = live.map((o) => (o.tossPos || {}).posLineCount).filter((n) => Number.isInteger(n));
      const prevCount = counts.length ? Math.max(...counts) : known.size;
      const shrank = present != null && present.size < prevCount;
      for (const o of live) {
        const t = o.tossPos || {};
        if (!present) continue;
        const patch = {};
        if (t.posLineCount !== present.size) patch.posLineCount = present.size;
        if (Array.isArray(t.lineIds) && t.lineIds.length) {
          const left = t.lineIds.filter((id) => present.has(String(id)));
          if (left.length < t.lineIds.length && !shrank) {
            patch.lineIds = undefined;
            patch.linesLeft = undefined;
          } else if (!left.length) {
            await applyOrderEvent(link.storeId, o.id, o, 'CANCELLED', nowIso, LINES_GONE);
            cancelled++;
            continue;
          } else if (left.length < t.lineIds.length && t.linesLeft !== left.length) {
            patch.linesLeft = left.length;
            partial++;
          }
        }
        if (Object.keys(patch).length) await data.setOrderToss(link.storeId, o.id, patch);
      }
      // 일부 결제: 결제된 돈이 있고 남은 돈도 있으면 그 방에 표시 (다 내면 COMPLETED로 와서 정산 때 지움)
      let rooms = 0;
      if (paid > 0 && unpaid > 0) {
        for (const r of [...new Set(list.map((o) => roomOf(o)).filter((x) => x != null))]) {
          await data.setRoomPayment(link.storeId, r, { paid, unpaid, posOrderId, at: nowIso });
          rooms++;
        }
      }
      if (cancelled || partial || rooms) {
        console.log(`[토스 플러그인] 포스 주문 ${posOrderId} 열림 — 고도리 주문 취소 ${cancelled} · 일부 줄 지움 ${partial}`
          + `${rooms ? ` · 일부 결제 ${paid}원(남은 ${unpaid}원)` : ''}`);
      }
      return { ok: true, matched: list.length, cancelled, partial, partialPaid: rooms > 0 };
    }
    // 완료인데 남은 금액이 있으면(결제 없이 테이블만 비움 등) 결제로 보지 않음
    const state = orderState === 'CANCELLED' ? 'CANCELLED' : orderState === 'COMPLETED' ? (unpaid > 0 ? 'CANCELLED' : 'COMPLETED') : null;
    if (!state) return { ok: true, matched: 0 };
    const list = await data.findOrdersByPosOrder(link.storeId, posOrderId);
    let settled = false;
    for (const o of list) {
      const t = o.tossPos || {};
      if (t.posState === state) continue;
      if (t.posState === 'CANCELLED' && t.posReason) continue; // 113차: 포스에서 줄을 지워 이미 취소한 주문
      const r = await applyOrderEvent(link.storeId, o.id, o, state, nowIso);
      settled = settled || r.settled === true;
    }
    console.log(`[토스 플러그인] 포스 주문 ${posOrderId} ${orderState}(남은 ${unpaid}원) → 고도리 주문 ${list.length}건 ${state}${settled ? ' · 방 정산' : ''}`);
    return { ok: true, matched: list.length, settled };
  }

  // 313차: 포스 주문 줄 → 재고 차감·취소 복구 (stock-live applyPosLines) — 재고 쪽이 실패해도 신호는 성공으로 답함(영업이 먼저)
  async function pluginLinesEvent(link, body) {
    const lines = Array.isArray(body.lines) ? body.lines.slice(0, 200).map((l) => ({
      itemId: cleanText(l && l.itemId, 20),
      quantity: Number(l && l.quantity),
      choices: (Array.isArray(l && l.choices) ? l.choices : []).slice(0, 30).map((c) => ({ id: cleanText(c && c.id, 20), title: cleanText(c && c.title, 60) })),
      set: l && l.set === true, // 344차: 0.5.1~ 세트 구성품(0원 줄)이면 true — 메뉴 이름 표시에서 뺌(재고는 그대로 셈)
    })) : undefined;
    let stock = 'OFF';
    if (onPosLines) {
      try {
        const r = await onPosLines(link.storeId, link.cfg.menuMap || {}, {
          posOrderId: cleanText(body.posOrderId, 40), orderState: cleanText(body.orderState, 20), unpaid: Math.max(0, Number(body.unpaid) || 0), lines,
          setIds: Object.keys((link.cfg && link.cfg.setMap) || {}), // 369차: 세트 줄·구성품 줄이 같은 재고를 두 번 빼지 않게
        });
        stock = r && r.ok ? 'APPLIED' : (r && r.skipped) || 'NONE';
      } catch (e) {
        console.error('[토스 플러그인] 포스 주문 재고 반영 실패', link.storeId, e && e.message);
        stock = 'ERROR';
      }
    }
    try {
      await posItemsFromLines(link, body, lines); // 344차
    } catch (e) {
      console.error('[토스 플러그인] 포스 주문 메뉴 이름 저장 실패', link.storeId, e && e.message);
    }
    return { ok: true, stock };
  }
  // 344차: 방 현황판에 포스에서 친 주문의 실제 메뉴 이름 — 줄 알림(상품 ID·수량·선택지 이름) + 포스 상품 목록(토스 API, 1분 캐시 — Firestore 읽기 아님)
  //   posOrderLines/{포스 주문}(서버만)에 늘 두고, 그 포스 주문이 계산서 신호로 이어진 방이면 roomStatus/{방}.posItems.{포스 주문}에도.
  //   계산서 신호가 늦게 와서 방을 아직 모르면 syncRoomBills가 새로 이어질 때 posOrderLines를 읽어 채움. 끝난 주문(완료·취소)은 지움
  async function posItemsFromLines(link, body, lines) {
    const id = cleanText(body.posOrderId, 40);
    if (!POS_ORDER_ID.test(id)) return;
    const st = cleanText(body.orderState, 20);
    let items = null;
    if (st !== 'CANCELLED' && st !== 'COMPLETED') {
      if (!Array.isArray(lines)) return;
      let byId = new Map();
      try {
        byId = new Map((await catalogOf(link.cfg)).map((i) => [String(i.id), i]));
      } catch (e) {
        console.warn('[토스 플러그인] 메뉴 이름용 포스 상품 목록 실패 — 번호로 씀', link.storeId, e && e.message);
      }
      items = posItemsOf(lines, byId);
    }
    await data.savePosOrderLines(link.storeId, id, items, now());
    // 방 찾기: 기억해 둔 설정(계산서 신호가 같은 곳을 고침)에서 먼저, 없을 때만 새로 읽음(서버가 여러 대라 늦을 수 있어서) — 읽기 아끼기
    const roomOfId = (cfg) => (Array.isArray(cfg && cfg.roomBills) ? cfg.roomBills : []).find((b) => Array.isArray(b && b.posOrderIds) && b.posOrderIds.includes(id));
    const rb = roomOfId(link.cfg) || roomOfId(await data.getConfig(link.storeId));
    if (rb) await data.setRoomPosItems(link.storeId, rb.room, { [id]: items });
  }

  // 113차: 포스에서 테이블 옮기기·합치기 — 고도리 주문의 테이블(·합치면 포스 주문 번호)을 따라 바꿈. 방 번호·정산은 그대로
  //   합치면 줄 ID가 바뀔 수 있어서 줄 추적(lineIds)은 그만둠
  const LINES_GONE = '포스에서 이 주문 줄을 모두 지웠어요.';
  const POS_ORDER_ID = /^[A-Za-z0-9_-]{1,40}$/; // 344차
  // 344차: 줄 알림 → 방 현황판 메뉴 이름 [{ n: 이름, q: 수량, o: [선택지 이름] }] (같은 이름·선택지는 합침, 세트 구성품 줄은 뺌)
  function posItemsOf(lines, byId) {
    const m = new Map();
    for (const l of lines || []) {
      const q = Math.round(Number(l && l.quantity) || 0);
      if (!l || !l.itemId || q <= 0 || l.set === true) continue;
      const item = byId.get(String(l.itemId));
      const n = String((item && item.title) || `포스 상품 ${l.itemId}`).slice(0, 40);
      const o = (l.choices || []).map((c) => String((c && c.title) || '').slice(0, 30)).filter(Boolean).slice(0, 8);
      const k = `${n}|${o.join(',')}`;
      const cur = m.get(k);
      if (cur) cur.q += q;
      else m.set(k, { n, q, o });
    }
    return [...m.values()].slice(0, 40);
  }
  async function pluginMoveEvent(storeId, kind, body, nowIso) {
    const from = cleanText(kind === 'merge' ? body.fromPosOrderId : body.posOrderId, 40);
    const to = cleanText(body.toPosOrderId, 40);
    if (!from || (kind === 'merge' && !to)) throw httpError(400, 'NO_POS_ORDER', '포스 주문 ID가 없어요.');
    const list = await data.findOrdersByPosOrder(storeId, from);
    const table = { tableId: cleanNum(body.toTableId), tableTitle: cleanText(body.toTableTitle, 40) };
    // 118차: 합석하면 포스가 원래 주문에 '취소'를 먼저 보낼 때가 있음(합석 신호보다 먼저 와서 취소로 처리됨 → 합친 방 금액이 모자람)
    //   → 합치기 신호가 오면 10분 안에 포스 취소로 처리된 그 주문들을 되살림(줄 지움으로 취소된 것은 그대로)
    let revived = 0;
    if (kind === 'merge') {
      for (const o of list) {
        const t = o.tossPos || {};
        const at = Date.parse(t.posStateAt || '');
        if (t.posState !== 'CANCELLED' || t.posReason === LINES_GONE || !(now() - at < 10 * 60 * 1000)) continue;
        await data.setOrderToss(storeId, o.id, { posState: 'OPENED', posStateAt: nowIso, posReason: undefined, revivedAt: nowIso });
        o.tossPos = { ...t, posState: 'OPENED', posReason: undefined };
        const room = roomOf(o);
        if (room != null) await data.openRoomOrder(storeId, room, o.id, cycleEntry(o.id, o, nowIso), { revive: true });
        revived++;
      }
    }
    // 114차: 옮겨 갈 방 — 합석이면 합친 포스 주문에 이미 있는 고도리 주문의 방, 없으면(또는 자리이동) 테이블 이름의 방 번호
    let toRoom = null;
    if (kind === 'merge') {
      const there = (await data.findOrdersByPosOrder(storeId, to)).map((o) => roomOf(o)).filter((r) => r != null);
      if (there.length) toRoom = there[0];
    }
    if (toRoom == null) toRoom = roomFromTableTitle(table.tableTitle);
    for (const o of list) {
      await data.setOrderToss(storeId, o.id, kind === 'merge'
        ? { ...table, posOrderId: to, mergedFrom: from, mergedAt: nowIso, lineIds: undefined, linesLeft: undefined, posLineCount: undefined }
        : { ...table, movedAt: nowIso });
    }
    // 114차 2: 토스처럼 — 옮긴 테이블의 방 정보를 새 방으로(결제 대기·주문 내역·그 방 주문, 방이 비면 확인 안 한 호출도)
    // 115차: 옮기는 건 이 포스 주문의 고도리 주문 + 포스로 안 간 그 방 주문만 — 다른 포스 주문(맞교환한 손님)은 그대로
    const fromRooms = new Set();
    for (const o of list) {
      const r = roomOf(o);
      if (r == null || toRoom == null || r === toRoom) continue;
      fromRooms.add(r);
    }
    const movedRooms = [];
    for (const fromRoom of fromRooms) {
      const r = await data.moveWholeRoom(storeId, fromRoom, toRoom, nowIso, list.map((o) => o.id));
      movedRooms.push({ from: fromRoom, orders: r.orders, calls: r.calls, emptied: r.emptied });
      if (r.stayKept) console.log(`[입실] ${storeId} ${fromRoom}번 → ${toRoom}번 옮기기: 옮겨 갈 방에 입실 기록이 있어 입실 기록은 안 옮김 (직원이 방 현황판에서 고침)`);
    }
    console.log(`[토스 플러그인] 포스 ${kind === 'merge' ? `주문 합치기${body.guessed === true ? '(추정 — 합석 신호 없이)' : ''} ${from} → ${to}` : `테이블 옮기기 ${from}`}`
      + ` → ${table.tableTitle || table.tableId || '?'}${toRoom != null ? `(${toRoom}번 방)` : ''} · 고도리 주문 ${list.length}건`
      + `${revived ? ` · 취소로 처리됐던 ${revived}건 되살림` : ''}`
      + `${movedRooms.length ? ` · 방 옮김 ${movedRooms.map((m) => `${m.from}→${toRoom}(주문 ${m.orders}건${m.calls ? `·호출 ${m.calls}건` : ''}${m.emptied ? '' : ' · 원래 방에 다른 손님 남음'})`).join(', ')}` : ''}`);
    return { ok: true, matched: list.length, toRoom, movedRooms, revived };
  }

  // ── 웹훅 ──
  async function webhook(req) {
    if (!webhookSecret) throw httpError(503, 'TOSS_NO_WEBHOOK_SECRET', '웹훅 비밀값이 아직 등록되지 않았어요.');
    if (!verifyWebhook({ secret: webhookSecret, headers: req.headers, rawBody: req.rawBody, now: now() })) {
      throw httpError(401, 'BAD_SIGNATURE', '서명이 맞지 않아요.');
    }
    const ev = req.body && typeof req.body === 'object' ? req.body : {};
    const id = String(req.headers['x-toss-webhook-id'] || ev.id || '');
    const type = String(ev.type || '');
    if (!id || !type) throw httpError(400, 'BAD_EVENT', '이벤트 형식이 아니에요.');
    if (!(await data.recordWebhook(id, type))) return { ok: true, duplicate: true };
    const d = ev.data || {};
    const merchantId = String(ev.merchantId == null ? '' : ev.merchantId);

    if (type === 'app.installation.created.v1') {
      const m = d.merchant || {};
      await data.saveInstallation(merchantId || String(m.id), {
        name: String(m.name || ''),
        businessNumber: String(m.businessNumber || ''),
        installedAt: String(ev.createdAt || new Date(now()).toISOString()),
        removedAt: null,
      });
    } else if (/^app\.installation\..*(deleted|removed|uninstalled)/.test(type)) {
      await data.saveInstallation(merchantId, { removedAt: String(ev.createdAt || new Date(now()).toISOString()) });
    } else if (ORDER_EVENTS[type]) {
      const key = parseOrderKey(d.orderKey);
      if (key) {
        const cfg = await data.getConfig(key.storeId);
        // 그 매장에 연결된 가맹점에서 온 이벤트만 (다른 가맹점이 같은 모양 키를 보내도 무시)
        const order = cfg && String(cfg.merchantId) === merchantId ? await data.getOrder(key.storeId, key.orderId) : null;
        if (order) {
          await applyOrderEvent(key.storeId, key.orderId, order, ORDER_EVENTS[type],
            String(ev.createdAt || new Date(now()).toISOString()),
            d.declinedReason ? String(d.declinedReason).slice(0, 200) : '');
        }
      }
    }
    return { ok: true };
  }

  const cleanMenuId = (v) => {
    const s = String(v == null ? '' : v);
    if (!/^[A-Za-z0-9_-]{1,64}$/.test(s)) throw httpError(400, 'INVALID_MENU', '메뉴 ID가 올바르지 않아요.');
    return s;
  };

  // 96차: 포스 플러그인 신호 — 크기를 줄여서 저장만 함
  const cleanText = (v, max) => String(v == null ? '' : v).replace(/[\u0000-\u001f]/g, ' ').trim().slice(0, max);
  const cleanNum = (v) => (Number.isSafeInteger(Number(v)) ? Number(v) : null);
  // 114차 2: 단체손님 묶음 → 방 번호 묶음. 테이블 2개 이상 묶였고 방 번호를 아는 테이블이 있을 때만
  //   private/tossPos.roomGroups = [{room, id, rooms}] (배열 — merge로 저장해도 지난 값이 안 섞이게), 바뀐 방만 roomStatus.group 씀
  async function syncRoomGroups(storeId, cfg, tables) {
    const byGroup = new Map();
    for (const t of tables) if (t.groupId != null) byGroup.set(t.groupId, [...(byGroup.get(t.groupId) || []), t]);
    const next = [];
    for (const [id, ts] of byGroup) {
      if (ts.length < 2) continue;
      const rooms = [...new Set(ts.map((t) => roomFromTableTitle(t.title)).filter((r) => r != null))].sort((a, b) => a - b);
      const color = (ts.find((t) => t.groupColor) || {}).groupColor || '';
      for (const room of rooms) next.push({ room, id, rooms, ...(color ? { color } : {}) });
    }
    next.sort((a, b) => a.room - b.room);
    const prev = Array.isArray(cfg.roomGroups) ? cfg.roomGroups : [];
    const key = (g) => `${g.room}:${g.id}:${(g.rooms || []).join(',')}:${g.color || ''}`;
    if (prev.map(key).join('|') === next.map(key).join('|')) return false;
    const changes = {};
    for (const g of prev) changes[g.room] = null;
    for (const g of next) changes[g.room] = { id: g.id, rooms: g.rooms, ...(g.color ? { color: g.color } : {}) };
    for (const g of prev) {
      const n = next.find((x) => x.room === g.room);
      if (n && key(n) === key(g)) delete changes[g.room];
    }
    await data.setRoomGroups(storeId, changes);
    await data.patchConfig(storeId, { roomGroups: next });
    cfg.roomGroups = next;
    return true;
  }

  // 117차: 포스 계산서 — 테이블마다 열린 포스 주문 합계·결제 전 금액(직원이 포스에서 직접 넣은 메뉴 포함) → 방 번호별로 합쳐
  //   roomStatus/{방}.posBill {total, paid, unpaid, tables, at} (바뀐 방만, 없어지면 null). 지난 값은 private/tossPos.roomBills(배열)
  async function syncRoomBills(storeId, cfg, raw, nowIso) {
    const list = (Array.isArray(raw) ? raw : []).slice(0, 100);
    const byRoom = new Map();
    for (const b of list) {
      const room = roomFromTableTitle(cleanText(b && b.tableTitle, 40));
      if (room == null) continue;
      const cur = byRoom.get(room) || { room, total: 0, paid: 0, unpaid: 0, tables: [], posOrderIds: [], lines: 0 };
      cur.lines += Math.max(0, Math.round(Number(b && b.lines) || 0)); // 353차: 0원 메뉴만 있어도 열린 주문이면 방을 남김
      const pid = cleanText(b && b.posOrderId, 40); // 344차: 포스 주문 → 방 (메뉴 이름 표시용)
      if (POS_ORDER_ID.test(pid) && !cur.posOrderIds.includes(pid)) cur.posOrderIds.push(pid);
      cur.total += Math.max(0, Math.round(Number(b.total) || 0));
      cur.paid += Math.max(0, Math.round(Number(b.paid) || 0));
      cur.unpaid += Math.max(0, Math.round(Number(b.unpaid) || 0));
      cur.tables.push(cleanText(b.tableTitle, 40));
      byRoom.set(room, cur);
    }
    // 353차: 0원 메뉴만 있는 포스 주문(줄이 있음)도 손님이 있는 방 — 예전엔 합계·결제 전이 0이면 빼서 '비어 있음'이 됐음
    const next = [...byRoom.values()].filter((b) => b.total > 0 || b.unpaid > 0 || b.lines > 0).map(({ lines, ...b }) => b).sort((a, b) => a.room - b.room);
    const prev = Array.isArray(cfg.roomBills) ? cfg.roomBills : [];
    const key = (b) => `${b.room}:${b.total}:${b.paid}:${b.unpaid}:${(b.tables || []).join(',')}:${(b.posOrderIds || []).join(',')}`;
    const changes = {};
    for (const b of prev) if (!next.some((x) => x.room === b.room)) changes[b.room] = null;
    for (const b of next) {
      const p = prev.find((x) => x.room === b.room);
      // 344차: ids = 지금 이 방에 이어진 포스 주문 — 화면은 posItems 중 이것만 보여 줌(다른 서버가 옛 기억으로 남긴 이름을 걸러 냄)
      if (!p || key(p) !== key(b)) changes[b.room] = { total: b.total, paid: b.paid, unpaid: b.unpaid, tables: b.tables, ids: b.posOrderIds, at: nowIso };
    }
    const rooms = Object.keys(changes);
    // 344차: 방마다 이어진 포스 주문이 바뀌면 메뉴 이름(posItems)도 — 새로 이어진 건 posOrderLines에서 읽고, 빠진 건 지움
    const idsOf = (b) => (b && Array.isArray(b.posOrderIds) ? b.posOrderIds : []);
    const itemChanges = [];
    for (const b of next) {
      const p = prev.find((x) => x.room === b.room);
      const added = idsOf(b).filter((x) => !idsOf(p).includes(x));
      const gone = p ? idsOf(p).filter((x) => !idsOf(b).includes(x)) : [];
      if (added.length || gone.length) itemChanges.push({ room: b.room, added, gone });
    }
    if (rooms.length || itemChanges.length) {
      if (rooms.length) await data.setRoomBills(storeId, changes);
      await data.patchConfig(storeId, { roomBills: next });
      cfg.roomBills = next;
    }
    for (const c of itemChanges) {
      try {
        const found = c.added.length ? await data.getPosOrderLines(storeId, c.added) : {};
        const ch = {};
        for (const id of c.added) if (found[id]) ch[id] = found[id];
        for (const id of c.gone) ch[id] = null;
        await data.setRoomPosItems(storeId, c.room, ch);
      } catch (e) {
        console.error('[토스 플러그인] 방 메뉴 이름 채우기 실패', storeId, c.room, e && e.message);
      }
    }
    // 271차 주차: 포스 테이블이 빈 방(퇴실) → 그 방 차 10분 뒤 자동 출차. 다시 열린 방 → 포스로 건 자동 출차 취소
    //   주차 기록이 실패해도 포스 계산서 처리는 그대로(로그만)
    let parkedLeft = 0;
    try {
      const nowMs = Date.parse(nowIso);
      const left = rooms.filter((x) => changes[x] === null);
      const back = rooms.filter((x) => changes[x] && !prev.some((p) => Number(p.room) === Number(x)));
      if (left.length && data.markParkedLeft) parkedLeft = await data.markParkedLeft(storeId, left, nowMs, 'pos');
      if (back.length && data.cancelParkedLeft) await data.cancelParkedLeft(storeId, back, nowMs);
    } catch (e) {
      console.error('[주차] 퇴실 자동 출차 표시 실패', storeId, e && e.message);
    }
    // 428차: 포스 테이블이 빈 방(포스에서 다 결제·비움) — 퇴실을 안 누른 입실 기록이 남아 있으면 정리(방 현황판이 '이용 중'으로 남지 않게).
    //   단, 같은 포스 주문이 다른 방으로 옮겨 간 경우(자리 이동·합석)는 빼기 — 입실 기록은 자리 이동 신호가 옮김
    let staysClosed = 0;
    // 검사: 포스가 막 켜져 테이블을 못 읽은 것처럼 여러 방이 한꺼번에 비면 입실 기록은 건드리지 않음
    const goneCount = rooms.filter((x) => changes[x] === null).length;
    const allGone = next.length === 0 && goneCount >= 2;
    if (allGone) console.warn(`[입실] ${storeId} 포스 계산서가 한꺼번에 ${goneCount}개 방에서 비어 — 입실 기록은 정리하지 않음`);
    if (data.closeStayByPos && !allGone) {
      for (const r of rooms.filter((x) => changes[x] === null)) {
        const was = prev.find((p) => Number(p.room) === Number(r));
        const moved = idsOf(was).some((id) => next.some((b) => Number(b.room) !== Number(r) && idsOf(b).includes(id)));
        if (moved) continue;
        try {
          if (await data.closeStayByPos(storeId, Number(r), nowIso)) {
            staysClosed++;
            console.log(`[입실] ${storeId} ${r}번 방 포스 테이블이 비어 — 퇴실 처리 안 한 입실 기록을 정리함(포스에서 결제)`);
          }
        } catch (e) {
          console.error('[입실] 포스 테이블 빈 방 입실 기록 정리 실패', storeId, r, e && e.message);
        }
      }
    }
    // 125차: 포스 테이블이 빈 방 — 결제 대기에 주문 문서가 없는 주문(관리자 패드에서 지움 등)이 남아 있으면 빼기
    //   (주문 문서가 없으면 포스 결제·취소 신호가 와도 찾을 수 없어 방이 영영 '결제 대기'로 남음)
    let pruned = 0;
    for (const r of rooms.filter((x) => changes[x] === null)) {
      try {
        const n = await data.pruneMissingOrders(storeId, Number(r), nowIso);
        if (n) console.log(`[토스 플러그인] ${storeId} ${r}번 방 포스 테이블이 비어 — 지워진 주문 ${n}건을 결제 대기에서 뺌`);
        pruned += n;
      } catch (e) {
        console.error('[토스] 지워진 주문 정리 실패', storeId, r, e);
      }
    }
    return { ok: true, rooms: rooms.length, pruned, parkedLeft, staysClosed };
  }

  async function pluginHello(body, ctx) {
    const list = (v, max) => (Array.isArray(v) ? v.slice(0, max) : []);
    const stage = cleanText(body.stage, 20) || 'hello';
    const reason = cleanText(body.reason, 20);
    const errors = list(body.errors, 10).map((e) => cleanText(e, 200)).filter(Boolean);
    const merchantId = String(body.merchantId == null ? '' : body.merchantId);
    // 0.1.1: 켜지자마자 보내는 'boot'·오류 신호는 가맹점 ID가 없음 — 저장하지 않고 기록만
    if (!/^\d{1,19}$/.test(merchantId)) {
      ctx.rate('toss-plugin:none', 60, 10 * 60 * 1000, '포스 플러그인 신호');
      console.log(`[토스 플러그인] ${stage}${reason ? `(${reason})` : ''} 가맹점 없음 v${cleanText(body.version, 20) || '?'}`
        + `${errors.length ? ` · 오류: ${errors.join(' | ')}` : ''}`);
      return { ok: true, saved: false, at: new Date(now()).toISOString() };
    }
    ctx.rate(`toss-plugin:${merchantId}`, 30, 10 * 60 * 1000, '포스 플러그인 신호');
    const halls = list(body.halls, 50).map((h) => ({ id: cleanNum(h && h.id), title: cleanText(h && h.title, 40) }));
    const tables = list(body.tables, 300).map((t) => ({
      id: cleanNum(t && t.id), hallId: cleanNum(t && t.hallId), title: cleanText(t && t.title, 40), hasOrder: !!(t && t.hasOrder),
      ...(t && cleanNum(t.groupId) != null ? { groupId: cleanNum(t.groupId) } : {}), // 114차: 단체손님(테이블 묶기)
      ...(t && t.groupColor ? { groupColor: cleanText(t.groupColor, 20) } : {}), // 115차: 토스 묶음 색
      ...(t && Array.isArray(t.groupTableIds) ? { groupTableIds: t.groupTableIds.slice(0, 20).map((v) => cleanNum(v)) } : {}), // 118차: 기록용
    }));
    // 114차: 묶인 테이블 — 기록에만 ('단체손님 묶음 7: 기본홀01, 기본홀02')
    const groups = new Map();
    for (const t of tables) if (t.groupId != null) groups.set(t.groupId, [...(groups.get(t.groupId) || []), `${t.title}${t.groupTableIds ? `[${t.groupTableIds.join(',')}]` : ''}`]);
    const info = {
      merchantName: cleanText(body.merchantName, 60),
      serial: cleanText(body.serial, 40),
      version: cleanText(body.version, 20),
      halls, tables,
      tableError: cleanText(body.tableError, 200),
      errors,
    };
    const link = await pluginStore(merchantId, { fresh: true });
    const linkedStore = link ? link.storeId : null;
    // 120차: hello 횟수 제한 — 어느 매장과도 연결 안 된 가맹점 신호는 전체 합쳐 10분 60번까지
    //   (공개 저장소라 주소를 알 수 있음 — 아무 가맹점 번호로 마구 보내 기록·기기가 쌓이지 않게. 가맹점마다 10분 30번은 위에서)
    if (!link) ctx.rate('toss-plugin:unlinked', HELLO_UNLINKED_MAX, 10 * 60 * 1000, '포스 플러그인 신호');
    await data.savePluginHello(merchantId, info);
    // 114차 2: 단체손님 — 묶인 테이블의 방들을 roomStatus/{방}.group에 (방 현황판이 같은 색 테두리로 표시만)
    if (link && !info.tableError && tables.length) {
      try {
        await syncRoomGroups(link.storeId, link.cfg, tables);
      } catch (e) {
        console.log(`[토스 플러그인] 단체손님 표시 저장 실패: ${e && e.message}`);
      }
    }
    // 100차: 기기 등록 → 250차: 운영자가 만든 1회용 연결 코드(포스 설정 화면에 입력)를 가져온 기기에만 새 열쇠(바로 승인됨)
    let deviceToken;
    let approved = false;
    let deviceProblem = '';
    let needCode = false;
    // 열쇠를 저장하지 못하는 예전 플러그인(0.1.x)의 신호로는 기기를 등록하지 않음 (100차 시험: 0.1.2 신호로 만든 기기를
    // 승인했더니 0.2.0은 열쇠가 없어 '승인됐는데 열쇠가 안 맞음'에 걸림)
    const canKeepToken = /^(\d+)\.(\d+)/.test(info.version) && !/^0\.[01]\./.test(info.version);
    if (info.serial && canKeepToken) {
      const auth = await pluginDevice({ merchantId, serial: info.serial, token: body.token });
      const at = new Date(now()).toISOString();
      if (auth.ok) {
        approved = auth.approved;
        await data.setPluginDevice(merchantId, info.serial, { lastSeenAt: at, version: info.version });
      } else {
        // 251차: 운영자가 이 가맹점에 이 시리얼을 등록해 뒀으면(30분 안·한 번) 열쇠
        const r = await data.takeLinkCode(regKey(merchantId, info.serial), merchantId, now());
        if (r.ok) {
          deviceToken = crypto.randomBytes(24).toString('hex');
          await data.setPluginDevice(merchantId, info.serial, {
            tokenHash: sha(deviceToken), approved: true, linkedBy: 'code', linkedStore: r.storeId, linkedAt: at,
            firstSeenAt: (auth.dev && auth.dev.firstSeenAt) || at, lastSeenAt: at, version: info.version,
          });
          approved = true;
          authCache.clear();
          console.log(`[토스 플러그인] 가맹점 ${merchantId} 포스 ${info.serial} 등록된 시리얼로 연결 (매장 ${r.storeId})`);
        } else {
          needCode = true;
          deviceProblem = r.why === 'EXPIRED'
            ? `포스 ${info.serial} 등록 시간(30분)이 지났어요 — 운영자 페이지 [포스 플러그인]에서 다시 등록해 주세요.`
            : auth.dev
              ? `예전 방식 열쇠라 더 쓰지 않아요 — 운영자 페이지 [포스 플러그인]에서 포스 ${info.serial}을(를) 다시 등록해 주세요.`
              : `등록 전인 포스예요(시리얼 ${info.serial}) — 운영자 페이지 [포스 플러그인]에서 이 시리얼을 등록해 주세요.`;
        }
      }
    }
    console.log(`[토스 플러그인] 가맹점 ${merchantId}(${info.merchantName}) 매장 ${linkedStore || '-'} 포스 ${info.serial || '-'} v${info.version || '?'}`
      + ` 홀 ${halls.length} · 테이블 ${tables.length}${info.tableError ? ` · 테이블 오류: ${info.tableError}` : ''}`
      + ` · 기기 ${deviceToken ? '등록된 시리얼로 새 열쇠' : approved ? '승인됨' : needCode ? '등록 필요' : '승인 취소됨'}`
      + ` · 보내기 ${link && link.cfg.via === 'plugin' ? '플러그인' : '안 함'}`
      + `${groups.size ? ` · 단체손님 묶음 ${[...groups].map(([g, ts]) => `${g}: ${ts.join(', ')}`).join(' / ')}` : ''}`
      + `${errors.length ? ` · 오류: ${errors.join(' | ')}` : ''}${reason ? ` (${reason})` : ''}`);
    return {
      ok: true, linkedStore, at: new Date(now()).toISOString(), approved, ...(deviceToken ? { deviceToken } : {}),
      ...(needCode ? { needCode: true } : {}),
      ...(deviceProblem ? { deviceProblem } : {}), via: link && link.cfg.via === 'plugin' ? 'plugin' : 'api',
      pollMs: approved && link && link.cfg.via === 'plugin' ? PLUGIN_POLL_MS : PLUGIN_IDLE_MS,
      ...(approved && PLUGIN_SENTRY_DSN ? { sentryDsn: PLUGIN_SENTRY_DSN } : {}), // 204차
    };
  }

  // 관리자·패드 API — ctx: app.js의 requireStoreUser 등
  async function route(req, path, ctx) {
    const body = req.body && typeof req.body === 'object' ? req.body : {};
    if (path === '/api/toss/webhook' && req.method === 'POST') return webhook(req);
    if (path === '/api/toss/plugin/hello' && req.method === 'POST') return pluginHello(body, ctx);
    if (path === '/api/toss/plugin/poll' && req.method === 'POST') return pluginPoll(body, ctx);
    if (path === '/api/toss/plugin/ack' && req.method === 'POST') return pluginAck(body, ctx);
    if (path === '/api/toss/plugin/event' && req.method === 'POST') return pluginEvent(body, ctx);

    if (path === '/api/toss/send-order' && req.method === 'POST') {
      const user = await ctx.requireStoreUser(req);
      ctx.rate(`toss-send:${user.store}`, 60, 60 * 1000, '포스 보내기');
      const orderId = String(body.orderId || '');
      if (!/^[A-Za-z0-9]{1,40}$/.test(orderId)) throw httpError(400, 'INVALID_ORDER', '주문 ID가 올바르지 않아요.');
      return sendOrder(user, orderId);
    }

    const user = await ctx.requireAdmin(req);
    ctx.rate(`toss-admin:${user.store}`, 60, 60 * 1000, '포스 요청');

    if (path === '/api/toss/status' && req.method === 'GET') {
      const account = await stores.getAccount(user.store);
      const cfg = (await data.getConfig(user.store)) || {};
      const failed = (await data.listFailedOrders(user.store)).map((o) => ({
        id: o.id, room: o.room || '', time: o.time || '', price: o.price || '', items: o.items || [],
        error: (o.tossPos || {}).error || '', failedAt: (o.tossPos || {}).failedAt || null,
      })).sort((a, b) => String(b.failedAt).localeCompare(String(a.failedAt)));
      return {
        enabled: !!(account && account.features && account.features.tossPos),
        linked: !!cfg.merchantId,
        mode: cfg.mode || null,
        merchantName: cfg.merchantName || '',
        printOrderSheet: cfg.printOrderSheet === true,
        menuMap: cfg.menuMap || {},
        optLinks: Array.isArray(cfg.optLinks) ? cfg.optLinks : [], // 279차
        setMap: cfg.setMap || {},
        etcItemId: cfg.etcItemId || null, // 113차
        posSoldOutMenus: Array.isArray(cfg.posSoldOutMenus) ? cfg.posSoldOutMenus : [], // 113차
        soldOutSync: cfg.soldOutSync !== false, // 287차: 포스 품절 따라가기 (기본 켜짐)
        posLog: cfg.posLog !== false, // 357차: 주문 기록에 포스 계산서 칸 (기본 켜짐)
        failed,
      };
    }
    if (path === '/api/toss/catalog' && req.method === 'GET') {
      const cfg = await linkedConfig(user.store);
      try {
        return { mode: cfg.mode, items: catalogView(await catalogOf(cfg, { fresh: true })) };
      } catch (e) {
        throw tossFail(e);
      }
    }
    if (path === '/api/toss/menu-map' && req.method === 'POST') {
      await linkedConfig(user.store);
      const map = body.map && typeof body.map === 'object' ? body.map : null;
      if (!map || !Object.keys(map).length || Object.keys(map).length > 500) throw httpError(400, 'NOTHING', '바꿀 연결이 없어요.');
      const clean = {};
      for (const [k, v] of Object.entries(map)) {
        // 99차: '상품ID' 또는 '상품ID:옵션ID=선택ID,…' (필수 옵션을 미리 골라 둔 연결)
        const itemId = v == null || v === '' ? null : String(v);
        if (itemId != null && !parseMapEntry(itemId)) throw httpError(400, 'INVALID_ITEM', '포스 상품 ID가 올바르지 않아요.');
        clean[cleanMenuId(k)] = itemId;
      }
      await data.setMenuMap(user.store, clean);
      await staleSoldOutChoices(user.store); // 289차
      return { ok: true, menuMap: ((await data.getConfig(user.store)) || {}).menuMap || {} };
    }
    // 113차: 연결 안 된 메뉴를 받을 포스 상품
    // 115차: 관리자 방 현황판 비우기 → 116차 '방 비우기': 결제 대기·주문 내역 + 진행 중 주문은 완료로 + 호출 확인 + 그 방 패드 처음 화면
    //   (운영자 /api/ops/toss/room-clear는 예전대로 결제 대기만 — 패드 그대로)
    if (path === '/api/toss/room-clear' && req.method === 'POST') {
      const room = Number(body.room);
      if (!Number.isInteger(room) || room < 1 || room > 999) throw httpError(400, 'INVALID_ROOM', '방 번호를 확인해 주세요.');
      const r = await data.resetRoom(user.store, room, new Date(now()).toISOString());
      // 252차: 포스 계산서 기억(roomBills)에서도 그 방을 뺌 → 포스 테이블에 아직 열린 주문이 있으면 다음 계산서 신호 때 다시 보임
      try {
        const cfg = (await data.getConfig(user.store)) || {};
        if (Array.isArray(cfg.roomBills) && cfg.roomBills.some((b) => Number(b && b.room) === room)) {
          await data.patchConfig(user.store, { roomBills: cfg.roomBills.filter((b) => Number(b && b.room) !== room) });
          linkCache.clear(); healthCache.clear(); // 플러그인 신호가 기억해 둔 설정(30초)도 새로
        }
      } catch (e) {
        console.warn('[토스] 방 비우기 — 포스 계산서 기억 지우기 실패', user.store, room, e && e.message);
      }
      // 271차 주차: 방 비우기 = 퇴실 → 그 방 차 10분 뒤 자동 출차 (실패해도 방 비우기는 그대로)
      try {
        if (data.markParkedLeft) await data.markParkedLeft(user.store, [room], now(), 'clear');
      } catch (e) {
        console.error('[주차] 방 비우기 자동 출차 표시 실패', user.store, room, e && e.message);
      }
      console.log(`[토스] 관리자 방 비우기 ${user.store} ${room}번 방 — 결제 대기 ${r.open.length}건(${r.open.join(', ')}) · 진행 중 주문 완료 ${r.orders}건 · 호출 확인 ${r.calls}건`);
      return { ok: true, cleared: r.open.length, orders: r.orders, calls: r.calls };
    }
    // 290차: 포스로 보내지 못한 주문 지우기 — 목록·관리자 패드 '포스 실패'에서만 빠짐(주문 기록은 그대로, tossPos.state 'dismissed')
    if (path === '/api/toss/dismiss-failed' && req.method === 'POST') {
      const orderId = String(body.orderId || '');
      if (!/^[A-Za-z0-9]{1,40}$/.test(orderId)) throw httpError(400, 'INVALID_ORDER', '주문 ID가 올바르지 않아요.');
      const r = await data.dismissFailed(user.store, orderId, new Date(now()).toISOString()); // 'failed'일 때만 (트랜잭션)
      if (r === 'none') throw httpError(404, 'NO_ORDER', '없는 주문이에요.');
      if (r !== 'ok') throw httpError(409, 'NOT_FAILED', '포스 실패 상태인 주문만 지울 수 있어요. 새로고침해 주세요.');
      return { ok: true };
    }
    // 287차: 포스 품절 → 고도리 따라가기 켜고 끄기 (끄면 따라온 품절 표시도 바로 풀림)
    if (path === '/api/toss/sold-out-sync' && req.method === 'POST') {
      await linkedConfig(user.store);
      const on = body.on === true;
      await data.patchConfig(user.store, { soldOutSync: on });
      linkCache.clear(); healthCache.clear();
      if (!on) await clearPosSoldOut(user.store, (await data.getConfig(user.store)) || {});
      return { ok: true, soldOutSync: on };
    }
    // 357차: 주문 기록 오른쪽 '포스 계산서' 칸 켜고 끄기 (토스 POS 탭 설정, 기본 켜짐)
    if (path === '/api/toss/pos-log' && req.method === 'POST') {
      await linkedConfig(user.store);
      const on = body.on === true;
      await data.patchConfig(user.store, { posLog: on });
      return { ok: true, posLog: on };
    }
    // 356차: 관리자 웹 '주문 기록' 포스 계산서 — 화면을 열 때·날짜를 바꿀 때·새로 보기 때 토스 Open API에서 그 기간 포스 주문(완료·취소)을 읽음.
    //   Firestore는 연결 설정만(약 2건). 같은 매장·같은 기간은 30초 기억. 기간은 최대 2일, 최대 1,000건
    //   357차: 토스 POS 탭에서 꺼 두면(posLog false) 토스를 안 부르고 { off: true }
    if (path === '/api/toss/pos-orders' && req.method === 'GET') {
      const q = req.query || {};
      const from = Date.parse(String(q.from || ''));
      const to = Date.parse(String(q.to || ''));
      if (!Number.isFinite(from) || !Number.isFinite(to) || to <= from || to - from > POS_ORDERS_MAX_RANGE_MS) {
        throw httpError(400, 'INVALID_RANGE', '조회 기간이 올바르지 않아요. (최대 31일)');
      }
      const cfg = await linkedConfig(user.store);
      if (cfg.posLog === false) return { ok: true, off: true, mode: cfg.mode, more: false, orders: [] };
      const key = `${user.store}|${cfg.mode}:${cfg.merchantId}|${from}|${to}`;
      const hit = posOrdersCache.get(key);
      if (hit && now() - hit.at < POS_ORDERS_CACHE_MS) return hit.result;
      let got;
      try {
        // 오늘을 보면 to가 내일 0시(미래) — 토스에 미래 시각을 넘기지 않게 지금으로 자름
        const toQ = Math.max(from + 1000, Math.min(to, now()));
        got = await clientFor(cfg).listOrders(cfg.merchantId, {
          from: new Date(from).toISOString(),
          to: new Date(toQ).toISOString(),
          maxPages: to - from > POS_ORDERS_LONG_MS ? 50 : 10, // 362차: CSV(긴 기간)는 최대 5,000건, 화면(하루)은 1,000건
        });
      } catch (e) {
        throw tossFail(e);
      }
      const result = {
        ok: true,
        mode: cfg.mode,
        more: got.more === true,
        orders: (got.orders || []).map(posOrderView).filter((o) => o.id),
      };
      if (posOrdersCache.size > 200) posOrdersCache.clear();
      posOrdersCache.set(key, { at: now(), result });
      return result;
    }
    // 287차: 연결 점검 — 고도리 메뉴가 지워져 쓸모없어진 연결은 자동으로 지우고, 포스에서 사라진 상품·옵션은 목록으로 알려 줌
    if (path === '/api/toss/health' && req.method === 'GET') {
      const cfg = await linkedConfig(user.store);
      // 360차: 60초 안에 같은 매장이 다시 물으면 기억해 둔 결과 (화면의 [다시 점검]·연결을 저장한 뒤는 ?fresh=1로 새로)
      const fresh = String((req.query || {}).fresh || '') === '1';
      const hitH = healthCache.get(user.store);
      if (!fresh && hitH && now() - hitH.at < HEALTH_CACHE_MS) return hitH.result;
      const menus = await data.listMenus(user.store);
      let catalog = null;
      try {
        catalog = await catalogOf(cfg);
      } catch (e) {
        console.warn('[토스] 연결 점검 — 포스 상품 목록 못 읽음', user.store, e && e.message);
      }
      const h = tossLinkHealth({ menuMap: cfg.menuMap, optLinks: cfg.optLinks, setMap: cfg.setMap, menus, catalog });
      const pruned = { menus: h.orphans.menuIds.length, optLinks: h.orphans.optLinks.length };
      if (pruned.menus || pruned.optLinks) {
        if (pruned.menus) await data.setMenuMap(user.store, Object.fromEntries(h.orphans.menuIds.map((id) => [id, null])));
        if (pruned.optLinks) {
          const drop = new Set(h.orphans.optLinks.map((l) => `${l.m}|${l.g}|${l.n}`));
          await data.patchConfig(user.store, { optLinks: (cfg.optLinks || []).filter((l) => !drop.has(`${l.m}|${l.g}|${l.n}`)) });
        }
        linkCache.clear(); healthCache.clear();
        console.log(`[토스] 연결 점검 자동 정리 ${user.store}: 지운 메뉴의 연결 ${pruned.menus}개 · 없어진 옵션의 연결 ${pruned.optLinks}개`);
      }
      const healthResult = { ok: true, catalogOk: !!catalog, pruned, problems: h.problems };
      if (healthCache.size > 200) healthCache.clear();
      healthCache.set(user.store, { at: now(), result: healthResult });
      return healthResult;
    }
    if (path === '/api/toss/etc-item' && req.method === 'POST') {
      await linkedConfig(user.store);
      const v = body.itemId == null || body.itemId === '' ? null : String(body.itemId);
      if (v != null && !/^\d{1,19}$/.test(v)) throw httpError(400, 'INVALID_ITEM', '포스 상품 ID가 올바르지 않아요.');
      await data.patchConfig(user.store, { etcItemId: v });
      linkCache.clear(); healthCache.clear();
      return { ok: true, etcItemId: v };
    }
    // 279차: 고도리 옵션 → 포스 옵션 선택 직접 연결 (목록 통째로 바꿈)
    if (path === '/api/toss/opt-links' && req.method === 'POST') {
      await linkedConfig(user.store);
      let clean;
      try {
        clean = cleanOptLinks(body.links);
      } catch (err) {
        if (err instanceof TossError) throw httpError(400, err.code, err.message);
        throw err;
      }
      await data.patchConfig(user.store, { optLinks: clean });
      await staleSoldOutChoices(user.store); // 289차
      linkCache.clear(); healthCache.clear();
      return { ok: true, optLinks: clean };
    }
    if (path === '/api/toss/set-map' && req.method === 'POST') {
      await linkedConfig(user.store);
      let clean;
      try {
        clean = cleanSetMap(body.map);
      } catch (e) {
        if (e instanceof TossError) throw httpError(400, e.code, e.message);
        throw e;
      }
      const before = (await data.getConfig(user.store)) || {};
      await data.setSetMap(user.store, clean, Math.max(now(), (Number(before.setMapRev) || 0) + 1));
      linkCache.clear(); healthCache.clear(); // 포스 플러그인이 다음 확인 때 바로 받게
      return { ok: true, setMap: ((await data.getConfig(user.store)) || {}).setMap || {} };
    }
    throw httpError(404, 'NOT_FOUND', '없는 주소예요.');
  }

  // 운영자 API (app.js가 requireOps를 먼저 확인함)
  async function opsRoute(req, path) {
    const body = req.body && typeof req.body === 'object' ? req.body : {};
    const { cleanStoreId } = require('./stores');
    if (path === '/api/ops/toss/overview' && req.method === 'GET') {
      const list = await stores.listStores();
      const links = {};
      for (const s of list) {
        const cfg = await data.getConfig(s.id);
        if (cfg && cfg.merchantId) {
          links[s.id] = {
            mode: cfg.mode, merchantId: String(cfg.merchantId), merchantName: cfg.merchantName || '',
            printOrderSheet: cfg.printOrderSheet === true, mapped: Object.keys(cfg.menuMap || {}).length,
            via: cfg.via === 'plugin' ? 'plugin' : 'api',
          };
        }
      }
      return { liveReady: !!live, webhookReady: !!webhookSecret, links, installations: await data.listInstallations() };
    }
    if (path === '/api/ops/toss/link' && req.method === 'POST') {
      const storeId = cleanStoreId(body.storeId);
      if (!(await stores.exists(storeId))) throw httpError(404, 'NO_STORE', '없는 매장이에요.');
      if (blockLink) { // 392차: PC 포스 연동이 켜진 매장엔 토스를 같이 연결하지 않음 (blockLink가 없으면 예전과 똑같이)
        const why = await blockLink(storeId);
        if (why) throw httpError(409, 'PCPOS_ON', why);
      }
      const before = (await data.getConfig(storeId)) || {};
      let cfg;
      if (body.mode === 'fake') {
        cfg = { mode: 'fake', merchantId: `${FAKE_PREFIX}${storeId}`, merchantName: '가짜 포스(개발용)' };
      } else if (body.mode === 'live') {
        const merchantId = String(body.merchantId || '');
        if (!/^\d{1,19}$/.test(merchantId)) throw httpError(400, 'INVALID_MERCHANT', '토스 가맹점 ID(숫자)를 확인해 주세요.');
        const inst = (await data.listInstallations()).find((i) => String(i.merchantId) === merchantId);
        if (!inst && !live) throw httpError(400, 'NOT_INSTALLED', '이 가맹점에서 고도리 앱을 설치한 기록이 없어요.');
        cfg = { mode: 'live', merchantId, merchantName: (inst && inst.name) || '', businessNumber: (inst && inst.businessNumber) || '' };
      } else {
        throw httpError(400, 'INVALID_MODE', "mode는 'fake' 또는 'live'예요.");
      }
      // 가맹점이 바뀌면 메뉴 연결표는 다른 포스 상품 ID라 비움
      const sameMerchant = String(before.merchantId || '') === cfg.merchantId;
      await data.setConfig(storeId, {
        ...cfg,
        printOrderSheet: before.printOrderSheet === true,
        menuMap: sameMerchant ? before.menuMap || {} : {},
        ...(sameMerchant && Array.isArray(before.optLinks) ? { optLinks: before.optLinks } : {}), // 279차
        ...(sameMerchant && cfg.mode === 'live' && before.via === 'plugin' ? { via: 'plugin' } : {}),
        linkedAt: new Date(now()).toISOString(),
      });
      linkCache.clear(); healthCache.clear(); // 292차: 포스 플러그인 연결 기억(5분)을 바로 새로 — 다른 매장으로 옮긴 가맹점이 예전 매장 주문을 가져가지 않게
      return { ok: true, store: storeId, ...cfg, menuMapCleared: !sameMerchant && Object.keys(before.menuMap || {}).length > 0 };
    }
    if (path === '/api/ops/toss/unlink' && req.method === 'POST') {
      const storeId = cleanStoreId(body.storeId);
      await data.clearConfig(storeId);
      linkCache.clear(); healthCache.clear(); // 292차
      return { ok: true };
    }
    if (path === '/api/ops/toss/config' && req.method === 'POST') {
      const storeId = cleanStoreId(body.storeId);
      const patch = {};
      if (body.printOrderSheet !== undefined) {
        if (typeof body.printOrderSheet !== 'boolean') throw httpError(400, 'INVALID', 'printOrderSheet는 true/false예요.');
        patch.printOrderSheet = body.printOrderSheet;
      }
      if (body.via !== undefined) {
        if (body.via !== 'plugin' && body.via !== 'api') throw httpError(400, 'INVALID', "via는 'plugin' 또는 'api'예요.");
        patch.via = body.via;
      }
      if (!Object.keys(patch).length) throw httpError(400, 'NOTHING', '바꿀 설정이 없어요.');
      const cfg = await data.getConfig(storeId);
      if (!cfg) throw httpError(409, 'TOSS_NOT_LINKED', '먼저 포스와 연결해 주세요.');
      if (patch.via === 'plugin' && cfg.mode !== 'live') throw httpError(409, 'NOT_LIVE', '실제 포스에 연결된 매장에서만 플러그인으로 보낼 수 있어요.');
      await data.patchConfig(storeId, patch);
      linkCache.clear(); healthCache.clear();
      return { ok: true };
    }
    // 95차: 포스 화면에 주문이 안 보일 때 — 토스 서버에 그 주문이 정말 있는지 주문 키로 확인
    if (path === '/api/ops/toss/lookup' && req.method === 'GET') {
      const storeId = cleanStoreId((req.query || {}).storeId);
      const cfg = await data.getConfig(storeId);
      if (!cfg || !cfg.merchantId) throw httpError(409, 'TOSS_NOT_LINKED', '먼저 포스와 연결해 주세요.');
      const sent = await data.listSentOrders(storeId, 5);
      const fakeList = cfg.mode === 'fake' ? await data.listFakeOrders(cfg.merchantId) : null;
      const results = [];
      for (const o of sent) {
        const t = o.tossPos || {};
        const orderKey = orderKeyOf(storeId, o.id);
        const row = {
          orderId: o.id, room: o.room || '', time: o.time || '', price: o.price || '', items: o.items || [],
          sentAt: t.sentAt || null, sentMode: t.mode || '', posOrderId: t.posOrderId || '', posState: t.posState || '', orderKey,
        };
        if (t.mode && t.mode !== cfg.mode) {
          results.push({ ...row, found: null, note: `지금 연결(${cfg.mode})과 다른 포스(${t.mode})로 보낸 주문이라 조회하지 않았어요.` });
          continue;
        }
        try {
          const got = fakeList
            ? fakeList.find((f) => f.orderKey === orderKey) || null
            : await clientFor(cfg).getOrderByKey(cfg.merchantId, orderKey);
          if (!got) {
            results.push({ ...row, found: false, code: 'NOT_FOUND', error: '포스에 이 주문이 없어요.' });
          } else {
            results.push({
              ...row, found: true,
              toss: {
                id: String(got.id || ''), orderState: got.orderState || '', source: got.source || '', orderNumber: got.orderNumber || '',
                createdAt: got.createdAt || null, openedAt: got.openedAt || null, totalAmount: got.chargePrice ? got.chargePrice.totalAmount : null,
                lineItems: (got.lineItems || []).length, memo: got.memo || '',
              },
            });
          }
        } catch (e) {
          const notFound = e && (e.status === 404 || /NOT_FOUND/i.test(String(e.code)));
          results.push({ ...row, found: notFound ? false : null, code: String((e && e.code) || 'ERROR'), error: String((e && e.message) || e) });
        }
      }
      return { mode: cfg.mode, merchantId: String(cfg.merchantId), merchantName: cfg.merchantName || '', results };
    }
    // 96차: 포스 플러그인 신호
    if (path === '/api/ops/toss/plugins' && req.method === 'GET') {
      const links = {};
      for (const s of await stores.listStores()) {
        const cfg = await data.getConfig(s.id);
        if (cfg && cfg.mode === 'live' && cfg.merchantId) links[String(cfg.merchantId)] = s.id;
      }
      // 100차: 기기 열쇠(tokenHash)는 빼고 보냄
      return {
        plugins: (await data.listPluginHellos()).map((p) => ({
          ...p,
          devices: Object.fromEntries(Object.entries(p.devices || {}).map(([serial, d]) => {
            const { tokenHash, ...rest } = d || {};
            return [serial, { ...rest, hasToken: !!tokenHash }];
          })),
          linkedStore: links[String(p.merchantId)] || null,
        })),
      };
    }
    // 251차: 포스 시리얼 미리 등록 { storeId, serial } — 그 매장이 진짜 포스(가맹점)와 연결돼 있어야 함.
    //   30분 안에 그 시리얼 포스가 신호를 보내면 한 번만 열쇠(이미 있는 기기는 지워서 다음 신호에 새 열쇠)
    if (path === '/api/ops/toss/plugin-serial' && req.method === 'POST') {
      const storeId = cleanStoreId(body.storeId);
      const serial = cleanText(body.serial, 40);
      if (!serial || !/^[A-Za-z0-9._-]{1,40}$/.test(serial)) throw httpError(400, 'INVALID_SERIAL', '포스 시리얼 번호를 확인해 주세요.');
      const cfg = (await data.getConfig(storeId)) || {};
      if (cfg.mode !== 'live' || !cfg.merchantId) throw httpError(409, 'NOT_LINKED', "먼저 '포스 연결'에서 진짜 포스(가맹점)와 연결해 주세요.");
      const merchantId = String(cfg.merchantId);
      const expiresAtMs = now() + DEVICE_REG_TTL_MS;
      await data.saveLinkCode(regKey(merchantId, serial), { storeId, merchantId, serial, createdAt: new Date(now()).toISOString(), expiresAtMs });
      const devices = await data.getPluginDevices(merchantId);
      if (devices[serial]) await data.setPluginDevice(merchantId, serial, null);
      authCache.clear();
      console.log(`[토스 플러그인] ${storeId} 포스 시리얼 ${serial} 등록 (가맹점 ${merchantId}, 30분)`);
      return { ok: true, serial, merchantId, expiresAt: new Date(expiresAtMs).toISOString() };
    }
    if (path === '/api/ops/toss/plugin-device' && req.method === 'POST') {
      const merchantId = String(body.merchantId == null ? '' : body.merchantId);
      const serial = cleanText(body.serial, 40);
      if (!/^\d{1,19}$/.test(merchantId) || !serial) throw httpError(400, 'INVALID', '가맹점·기기 번호를 확인해 주세요.');
      const devices = await data.getPluginDevices(merchantId);
      if (!devices[serial]) throw httpError(404, 'NO_DEVICE', '신호를 보낸 적 없는 기기예요.');
      if (body.remove === true) await data.setPluginDevice(merchantId, serial, null);
      else if (typeof body.approved === 'boolean') {
        // 250차: 연결 코드로 연결하지 않은 기기(예전 방식 열쇠)는 다시 승인할 수 없음
        if (body.approved && devices[serial].linkedBy !== 'code') {
          throw httpError(409, 'NEED_CODE', '예전 방식으로 등록된 기기예요 — 이 시리얼을 다시 등록해 주세요.');
        }
        await data.setPluginDevice(merchantId, serial, { approved: body.approved });
      }
      else throw httpError(400, 'INVALID', 'approved(true/false) 또는 remove가 필요해요.');
      authCache.clear();
      return { ok: true };
    }
    // 102차: 방 결제 대기 — 끝나지 않는 주문(예: 95차 Open API 시험 주문)이 남아 방이 정산되지 않을 때 운영자가 비움
    if (path === '/api/ops/toss/rooms' && req.method === 'GET') {
      const storeId = cleanStoreId((req.query || {}).storeId);
      const list = await data.listRooms(storeId);
      const rooms = [];
      for (const r of list) {
        const open = Array.isArray(r.open) ? r.open.map(String) : [];
        const cycle = Array.isArray(r.cycle) ? r.cycle : [];
        if (!open.length && !cycle.length) continue;
        const orders = [];
        for (const id of open.slice(0, 20)) {
          const o = await data.getOrder(storeId, id);
          const t = (o && o.tossPos) || {};
          orders.push({
            id, time: (o && o.time) || '', price: (o && o.price) || '', items: (o && o.items) || [],
            mode: t.mode || '', state: t.state || '', posState: t.posState || '', sentAt: t.sentAt || null, tableTitle: t.tableTitle || '',
          });
        }
        rooms.push({ room: Number(r.room) || r.room, open: open.length, cycle: cycle.length, orders, settledAt: r.settledAt || null });
      }
      rooms.sort((a, b) => Number(a.room) - Number(b.room));
      return { rooms };
    }
    if (path === '/api/ops/toss/room-clear' && req.method === 'POST') {
      const storeId = cleanStoreId(body.storeId);
      const room = Number(body.room);
      if (!Number.isInteger(room) || room < 1 || room > 999) throw httpError(400, 'INVALID_ROOM', '방 번호를 확인해 주세요.');
      const r = await data.clearRoom(storeId, room);
      console.log(`[토스] 운영자 방 결제 대기 비움 ${storeId} ${room}번 방 — 주문 ${r.open.length}건(${r.open.join(', ')})`);
      return { ok: true, cleared: r.open.length };
    }
    if (path === '/api/ops/toss/fake-orders' && req.method === 'GET') {
      const storeId = cleanStoreId((req.query || {}).storeId);
      return { orders: await data.listFakeOrders(`${FAKE_PREFIX}${storeId}`) };
    }
    if (path === '/api/ops/toss/fake-complete' && req.method === 'POST') {
      const storeId = cleanStoreId(body.storeId);
      const cfg = await data.getConfig(storeId);
      if (!cfg || cfg.mode !== 'fake') throw httpError(409, 'NOT_FAKE', '가짜 포스로 연결된 매장에서만 쓸 수 있어요.');
      const key = parseOrderKey(body.orderKey);
      if (!key || key.storeId !== storeId) throw httpError(400, 'INVALID_ORDER_KEY', '주문 키가 올바르지 않아요.');
      const order = await data.getOrder(storeId, key.orderId);
      if (!order) throw httpError(404, 'NO_ORDER', '없는 주문이에요.');
      const atIso = new Date(now()).toISOString();
      const r = await applyOrderEvent(storeId, key.orderId, order, 'COMPLETED', atIso);
      const fid = String(body.id == null ? '' : body.id);
      if (/^\d{1,19}$/.test(fid)) await data.markFakeOrder(cfg.merchantId, fid, { posState: 'COMPLETED', completedAt: atIso });
      return { ok: true, settled: r.settled === true, open: r.open };
    }
    throw httpError(404, 'NOT_FOUND', '없는 주소예요.');
  }

  // 358차: 운영자가 매장의 토스 연동(features.tossPos)을 끌 때 — 포스에서 따라온 품절 표시(기억 목록에 없는 것도)와 방마다 남은 포스 흔적을 지움.
  //   안 지우면 포스 신호가 끊겨 '포스 품절'과 '결제 대기'가 영원히 남고, 사장님은 관리자 웹에서 풀 방법이 없음. 실패해도 끄기는 그대로(운영자 화면에 알림만)
  async function onTossOff(storeId) {
    const out = { soldOut: 0, rooms: 0, errors: [] };
    try {
      const cfg = (await data.getConfig(storeId)) || {};
      const ids = new Set([...(Array.isArray(cfg.posSoldOutMenus) ? cfg.posSoldOutMenus.map(String) : [])]);
      if (data.listPosSoldOutMenuIds) for (const id of await data.listPosSoldOutMenuIds(storeId)) ids.add(String(id));
      const choiceIds = (Array.isArray(cfg.posSoldOutChoices) ? cfg.posSoldOutChoices : []).map((x) => String(x).split(':')[0]);
      for (const id of choiceIds) ids.add(id);
      if (ids.size) {
        const list = [...ids];
        out.soldOut = await data.setMenusPosSoldOut(storeId, Object.fromEntries(list.map((id) => [id, false])));
        await data.setMenusPosSoldOutOptions(storeId, Object.fromEntries(list.map((id) => [id, []])));
      }
      if (cfg.posSoldOutMenus || cfg.posSoldOutChoices) await data.patchConfig(storeId, { posSoldOutMenus: [], posSoldOutChoices: [] });
    } catch (e) {
      out.errors.push(`품절 표시: ${e && e.message ? e.message : e}`);
    }
    try {
      if (data.clearPosRoomState) out.rooms = await data.clearPosRoomState(storeId);
    } catch (e) {
      out.errors.push(`방 포스 흔적: ${e && e.message ? e.message : e}`);
    }
    linkCache.clear(); healthCache.clear();
    soldOutSyncAt.delete(storeId);
    console.log(`[토스] 연동 꺼짐 → 정리 ${storeId}: 품절 표시 메뉴 ${out.soldOut}개 · 방 ${out.rooms}개${out.errors.length ? ` · 실패 ${out.errors.join(' / ')}` : ''}`);
    return out;
  }

  // 377차: 퇴실 시간 요금(src/stay-routes.js) — 포스 테이블에 넣을 수 있는 매장인지 + 포스 상품 목록(1분 기억)
  //   plugin = 토스 POS 연동 켬 + 진짜 포스(live) + 포스 플러그인 방식. 그 밖은 manual(직원이 포스에 직접 입력) — 연결돼 있으면 목록은 같이(가격 비교용)
  async function stayPos(storeId) {
    const account = await stores.getAccount(storeId);
    if (!account || !account.features || account.features.tossPos !== true) {
      return { mode: 'manual', reason: '토스 POS 연동을 안 쓰는 매장이에요 — 계산된 금액을 포스에 직접 입력해 주세요.' };
    }
    const cfg = await data.getConfig(storeId);
    if (!cfg || !cfg.merchantId) return { mode: 'manual', reason: '아직 포스와 연결되지 않았어요 — 포스에 직접 입력해 주세요.' };
    let catalogById = null;
    try {
      catalogById = new Map((await catalogOf(cfg)).map((i) => [String(i.id), i]));
    } catch (e) {
      return { mode: 'manual', reason: `포스 상품 목록을 읽지 못했어요(${tossFail(e).message}) — 포스에 직접 입력해 주세요.` };
    }
    if (cfg.mode !== 'live' || cfg.via !== 'plugin') {
      return {
        mode: 'manual', catalogById,
        reason: cfg.mode === 'fake' ? '가짜 포스(개발용)로 연결돼 있어요 — 포스에 직접 입력해 주세요.' : '포스 플러그인 방식으로 연결된 매장만 시간 요금을 포스 테이블에 넣을 수 있어요 — 포스에 직접 입력해 주세요.',
      };
    }
    return { mode: 'plugin', catalogById };
  }

  return {
    route, opsRoute, sendOrder, onTossOff, clearCatalogCache: () => catalogCache.clear(),
    stayPos, markQueued: (storeId) => pluginMark(storeId), // 377차
  };
}

module.exports = { createTossRoutes, FAKE_PREFIX, posOrderView };

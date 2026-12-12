// 고도리 토스 포스 플러그인
//
// 토스 포스 안(웹 워커, 화면 없음)에서 돌면서 고도리 서버(https://godori-pad.web.app/api/toss/plugin/*)와 이야기함.
//   96차 0.1.x: '살아 있어요' 신호(hello) — 가맹점·포스 시리얼·홀·테이블 목록
//     0.1.1 켜지자마자 'boot' 신호·단계별 오류, 0.1.2 table.getHalls() = {halls:[…]}(문서와 다름) → asList로 받음
//   100차 0.2.0: 2단계 — 패드 주문을 방에 맞는 테이블에 넣기 (폴링)
//     ① hello 때 서버가 이 기기 열쇠(deviceToken)를 줌 → storage에 저장. 운영자 페이지에서 승인해야 주문을 받음
//        (플러그인 코드는 공개 저장소라 비밀값을 넣을 수 없어서)
//     ② 승인되면 몇 초마다(서버가 정한 pollMs) POST /plugin/poll → 대기 주문을 가져옴(서버가 한 포스에만 줌)
//     ③ 방 N에 맞는 테이블: 이름이 'N번 방'·'방N'처럼 같은 것 → 없으면 이름 끝 숫자가 N인 것(기본홀03 = 3번 방)
//        그 테이블에 열린 주문이 있으면 addMenu(새 줄만), 없으면 add({tableId, orderKey, memo}) → POST /plugin/ack
//     ④ 넣은 포스 주문이 완료·취소되면(order 'complete'·'update', payment 'paid') POST /plugin/event → 서버가 방 정산
//     같은 주문을 두 번 넣지 않게 넣은 주문 번호를 storage에 기억(서버에 결과를 못 알렸을 때 다시 받아도 결과만 다시 알림)
//   주문 가져오기는 폴링 — 매장이 많아지면 웹소켓으로 (고도리 '서비스 커지면 바꿀 것' 23번). poll()만 바꾸면 되게 따로 둠.
//   103차 0.3.0: 세트 구성품 재고 — 토스는 세트를 팔면 세트 상품 재고만 줄이고 구성품 재고는 그대로라서,
//     세트가 든 포스 주문(패드 주문이든 직원이 포스에서 직접 누른 주문이든)에 구성품을 0원 줄로 덧붙임 → 토스가 구성품 재고를 줄임.
//     구성표는 관리자 웹 '토스 POS 연동 > 세트 구성품'에서 정하고, poll 때 바뀌었으면 서버가 같이 줌(sets·setMapRev).
//     열린 주문(OPENED·REQUESTED)에만. 이미 있는 0원 구성품 줄 + 이 포스에서 덧붙인 개수(godori.parts)를 보고 모자란 만큼만 덧붙임.
//     ★세트를 결제 전에 지워도 덧붙인 구성품 줄은 남음(SDK에 줄 지우기가 없음) — 직원이 포스에서 같이 지워야 함.
//   0.3.1: 덧붙이기 결과·실패를 서버 기록에(가맹점 ID 없이 — 저장된 테이블 목록을 덮지 않게)
//   0.3.2: 구성품 조건(whenChoice) — 세트 줄에서 그 옵션 선택을 골랐을 때만 (예: [떡볶이] 로제 → 로제 떡볶이)
//   0.3.3: 11-16 시험 — 포스가 줄의 chargePrice 0을 무시하고 상품 값으로 받음(로제 떡볶이 x2 16,800원이 계산서에 더해짐)
//          → 구성품은 1개씩 줄로 넣고, 그 줄에 상품 값(+ 골라 둔 옵션 값)만큼 할인(discounts)을 붙여 0원으로 만듦
//          → 이미 있는 구성품 줄은 memo(SET_MEMO)로 알아봄
//   113차 0.4.0: 3단계
//     · 넣은 주문이 만든 포스 줄 ID를 서버에(ack lineIds) → 포스에서 그 고도리 주문 줄을 모두 지우면 그 주문만 취소로
//     · 열린 주문이 바뀔 때도 신호(orderState OPENED + paid·unpaid·lineIds) → 일부 결제(나눠 내기)를 패드·방 현황판에
//       (같은 내용이면 다시 안 보냄 — lastSig)
//     · 테이블 옮기기·합치기(table 'move'·'merge') → 서버가 고도리 주문의 테이블·포스 주문 번호를 따라 바꿈
//       합쳐져 없어진 포스 주문의 '취소' 신호는 보내지 않음(4초 기다려 합치기 신호가 먼저 오게)
//     · 놓친 신호 다시 확인: 고도리 주문이 든 열린 포스 주문(godori.open)을 2분마다 다시 읽어 보냄
//     · 켜질 때·10분마다 오늘 열린 포스 주문을 훑어 세트 구성품 덧붙이기(포스가 꺼져 있던 동안 들어온 세트 주문)
//     · 세트를 뺐는데 구성품 줄이 남으면 알림(poll notes → 운영자 페이지 '포스 플러그인' 창) — SDK에 줄 지우기가 없어 직원이 지워야 함
//   114차 0.4.1: 단체손님(테이블 묶기 — PluginTable.group {id, tableIds}) 알아보기용 — 신호(hello) 테이블에 groupId,
//     테이블이 바뀌면(table 'update'·'add'·'clear') 5초 뒤 신호 한 번 더 → 서버 기록에 묶인 테이블이 찍힘 (처리 방법은 시험 뒤에 정함)
//   115차 0.4.2: 단체손님을 풀어도 묶음이 남던 것 — group.tableIds에 자기 테이블이 있고 2개 이상일 때만 묶음으로 봄,
//     테이블 이벤트를 놓쳐도 1분마다 묶음을 다시 읽어(포스 안이라 무료) 바뀌었을 때만 신호. 토스 묶음 색(group.color)도 보냄
//   125차 0.4.8: 같은 포스 주문 알림이 한꺼번에 여러 번 와도 서버엔 한 번(도는 중이면 끝난 뒤 한 번 더만)
//   313차 0.5.0: 재고 — 포스 주문(고도리가 넣은 것 + 직원이 포스에서 직접 친 것 모두)의 줄을 서버로 알림(event kind 'lines':
//     상품 ID·수량·고른 선택지 ID/이름뿐 — 가격·손님·테이블 정보는 안 보냄). 서버가 메뉴 연결을 거꾸로 찾아 재고를 빼고,
//     포스에서 주문을 취소하면(또는 결제 없이 비우면) 되돌림. 주문을 읽기만 함(바꾸지 않음) · 타이머로 훑지 않음 —
//     포스 이벤트(order add·update·complete)가 올 때만, 같은 내용이면 안 보내고, 한 번에 하나씩 차례로(서버 한도 보호)
//   345차 0.5.1: 토스 0.5.0(v30) 조건부 승인 권고 반영
//     ① 자리 이동·합석을 내용으로 추정한(guessed) 대상 포스 주문이 원래 고도리 주문이 아니었으면 세트 구성품 덧붙이기에서 뺌
//        (godori.guessed — 상태 알림은 그대로 하려고 godori.mine에는 넣되, 추정이 틀려도 직원이 받은 주문에 구성품 줄이 붙지 않게)
//     ② 줄 알림(kind 'lines')에 세트 구성품 줄 표시(set: true) — 서버 방 현황판 메뉴 이름에서 뺌(재고는 그대로 셈)
//     ③ 버전 메모에 줄 알림 범위(이 포스의 모든 주문 — 직원이 직접 받은 주문 포함 · 재고 차감용 · 손님 정보 없음)를 적음
//     ④ (353차) 계산서 신호 서명에 '줄이 있는지'도 — 0원 메뉴만 넣거나 지웠을 때도 다시 보냄(서버가 0원 방도 남김)
//   319차 0.5.0(같은 버전, 검수 전): 자리 이동도 토스가 '원래 주문 취소 + 새 주문(새 줄 ID)'으로 처리해 고도리에 '포스에서 취소'로 뜨던 것 —
//     줄 ID로 못 찾으면 내용으로 한 번 더 찾음(다른 테이블만, 후보가 딱 하나일 때만, 아니면 예전처럼 취소):
//       ① 빈 테이블로 자리 이동 = 취소 전후 20초 안에 새로 생긴 주문(openedAt·createdAt)의 상품·옵션·수량이 취소된 주문과 똑같음
//       ② 다른 고도리 주문 테이블로 합석 = 20초 안에 바뀐 주문(updatedAt)이고, 지금 내용 = 그 주문을 전에 본 내용 + 취소된 내용
//          (전에 본 내용이 없는 주문 — 직원이 포스에서만 받은 테이블 — 이면 짐작하지 않고 취소로)
//       고도리가 방금(30초 안) 패드 주문을 넣은 포스 주문은 후보에서 뺌 — 다른 방이 같은 상품을 주문한 것과 헷갈리지 않게
//     (116차 '줄 개수만 보고 짐작'은 진짜 취소를 잘못 봐서 뺐음 — 이번엔 시각 + 내용이 정확히 맞아야 함) 서버 기록엔 '(추정)'. 주문은 읽기만
//   314차 0.5.0(같은 버전, 검수 전): 토스 검수 권고(0.4.12 조건부 승인) — 구성품 줄을 덧붙인 뒤 주문을 다시 읽어(getOrder)
//     그 주문의 구성품 줄이 0원(chargePrice 0)인지 확인. 아니면(구성표의 옵션이 포스에서 사라졌거나 값이 바뀌어 할인이 모자람)
//     운영자 알림(poll notes → 운영자 페이지 '포스 플러그인' 창) + 서버 기록·Sentry + 포스 화면 안내(결제 전에 직원이 고치게).
//     주문은 바꾸지 않음(읽기만) — SDK에 줄 지우기·고치기가 없어서 사람이 포스에서 고침
//   284차 0.4.12: 구성품 조건 여러 개(whenChoices — 모두 골랐을 때만, 예: 로제 + 치즈 추가)
//   251차 0.4.11: 0.4.10의 '포스 설정 → 외부서비스 설정에 연결 코드'는 웹 워커 플러그인엔 그 화면이 없어서 못 씀 →
//     운영자가 운영자 페이지에서 이 포스의 시리얼을 미리 등록 → 30분 안에 이 포스가 보낸 신호에 한 번만 열쇠(서버).
//     플러그인은 열쇠가 없으면 그냥 신호(hello)만 보내고, 등록 전이면 포스 화면에 시리얼을 한 번 알려 줌. 설정 화면 코드는 뺌
//   250차 0.4.10: 토스 라이브 검수 반려(12-04) 반영
//     ① 세트 구성품 덧붙이기는 고도리가 넣은 포스 주문(godori.mine)에만 — 직원이 포스에서 직접 받은 주문엔 안 붙임
//     ② 타이머(10분·켜진 뒤 15초)에서 주문 목록을 훑어 덧붙이던 scanOpenOrders를 뺌(타이머에서 주문을 바꾸지 않음)
//        — 고도리 주문은 넣은 직후(place → kickSetParts)와 주문 추가·변경 이벤트에서 덧붙임
//     ③ 기기 열쇠: hello만으로는 안 줌(→ 251차 0.4.11부터 운영자 시리얼 등록). 예전 방식(0.4.9 이하) 열쇠는 서버가 더 받지 않음
//     ④ order.add·addMenu가 오류(시한 초과 등)여도 실제로 들어갔을 수 있음 → 테이블 주문을 다시 읽어 확인,
//        모르면 POS_UNKNOWN(서버가 다시 내려주지 않음 — 직원이 포스 확인)
//     ⑤ webpack production 빌드, zip은 dist/ 폴더만(템플릿과 같게)
//   204차 0.4.9: 라이브 검수 전 — Sentry 오류·로그 수집(토스 권장). DSN은 고도리 서버가 hello 답으로 줌(승인된 기기만)
//     → DSN을 바꿔도 플러그인 재검수 없이 서버 배포만. 받은 DSN은 storage에 두고 다음에 켜질 때 바로 씀.
//     주문 키·기기 열쇠·손님 정보는 안 보냄(beforeSend·beforeSendLog에서 godori-… 키 가림, console·http 자동 기록 끔).
//     122차 합석 확인용 기록(merge-check)은 판정 한 줄만(다른 테이블 줄 ID 목록은 뺌)
//   122차 0.4.7: 토스는 합석 때 'merge' 신호를 안 보냄(11-18 서버 기록 — 원래 주문에 CANCELLED만) →
//     고도리 포스 주문이 CANCELLED면 4초 뒤 다른 테이블 열린 주문들에 그 주문의 줄 ID가 그대로 있는지 봄 →
//     딱 한 주문에 있으면 그 주문으로 합석(merge 신호와 같게 처리). 줄 ID는 열린 동안 받은 것 + 취소된 주문에 남은 것.
//     확인용: 그때 줄 ID들을 서버 기록에 ('merge-check')
//   119차 0.4.6: 116차 합석 추정(신호 없이 줄 수로 짐작)을 뺌 — 진짜 취소를 합석으로 잘못 볼 수 있어서.
//     합석 신호가 취소보다 늦게 와도 서버가 되살림(118차)
//   118차 0.4.5: 단체손님 — 0.4.2의 tableIds 조건이 묶음을 못 알아봐서 풂(하나만 남은 묶음만 뺌), tableIds를 서버 기록에
//   117차 0.4.4: 포스 계산서 금액 — 테이블마다 열린 주문의 합계·결제 전 금액이 바뀌면 서버에 (event kind 'bills')
//     → 관리자 방 현황판에 '포스 계산서 N원 (포스에서 추가 M원)'. 직원이 포스에서 직접 넣은 메뉴도 금액엔 들어감
//   116차 0.4.3(119차에 뺌): 합석 신호(table 'merge')가 안 와도 — 고도리 포스 주문이 취소되면 다른 테이블 주문 중 그만큼 줄이 늘고
//     같은 상품이 든 주문이 딱 하나면 그 주문으로 합쳐진 것으로 봄(테이블 화면의 주문 줄 수를 시각과 함께 기억)
import { posPluginSdk } from "@tossplace/pos-plugin-sdk";
import * as Sentry from "@sentry/browser";

const SERVER = "https://godori-pad.web.app";
const VERSION = "0.5.1";
const PLUGIN_ID = "godori-pad-pos";
const HELLO_EVERY_MS = 10 * 60 * 1000;
const WAIT_MS = 30 * 1000; // 승인 전·플러그인으로 안 보내는 매장
const K_TOKEN = "godori.token";
const K_DONE = "godori.done"; // { 고도리 주문 ID: { posOrderId, tableId, tableTitle, appended } } — 최근 200개
const K_MINE = "godori.mine"; // 고도리 주문을 넣은 포스 주문 ID — 최근 300개
const K_PARTS = "godori.parts"; // 103차 { 포스 주문 ID: { 구성품 상품 ID: 덧붙인 개수 } } — 최근 200개
const K_SENTRY = "godori.sentryDsn"; // 204차: 서버가 준 Sentry DSN
const K_GUESSED = "godori.guessed"; // 345차: 자리 이동·합석을 추정해서 이어 받은(원래 고도리 주문이 아니던) 포스 주문 — 세트 구성품 덧붙이기 안 함, 최근 100개
const K_OPEN = "godori.open"; // 113차 { 포스 주문 ID: 넣은 시각 ms } — 아직 안 끝난 고도리 포스 주문 (다시 확인용)
const RECHECK_MS = 2 * 60 * 1000; // 113차: 열린 고도리 포스 주문 다시 확인 간격
const OPEN_KEEP_MS = 2 * 86400 * 1000; // 이틀 넘은 건 그만 확인
const SET_MEMO = "세트 구성품(재고 차감용)";
const SET_DISCOUNT = "세트 구성품";

type Obj = Record<string, any>;

const errText = (e: unknown): string => {
  if (e && typeof e === "object") {
    const o = e as { code?: unknown; message?: unknown; name?: unknown };
    return [o.name, o.code, o.message].filter((x) => x != null && x !== "").map(String).join(" ") || String(e);
  }
  return String(e);
};
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

// ── 204차: Sentry (오류·로그 수집 — 토스 라이브 배포 권장) ──
//   토스 가이드: 개발자센터 ACL에 DSN의 수집 호스트(https://oNNN.ingest….sentry.io)를 넣어야 보내짐
let sentryOn = false;
const DSN_RE = /^https:\/\/[0-9a-f]+@[a-z0-9.-]+\/\d+$/i;
const hide = (v: string) => v.replace(/godori-[A-Za-z0-9_-]+/g, "godori-***"); // 주문 키(orderKey)는 식별값이라 가림
function hideDeep<T>(v: T, depth = 0): T {
  if (typeof v === "string") return hide(v) as unknown as T;
  if (!v || typeof v !== "object" || depth > 6) return v;
  if (Array.isArray(v)) return v.map((x) => hideDeep(x, depth + 1)) as unknown as T;
  const o: Obj = {};
  for (const [k, x] of Object.entries(v as Obj)) o[k] = /token|secret|key|password/i.test(k) ? "***" : hideDeep(x, depth + 1);
  return o as T;
}
function startSentry(dsn: string) {
  if (sentryOn || !DSN_RE.test(dsn)) return;
  try {
    Sentry.init({
      dsn,
      release: `${PLUGIN_ID}@${VERSION}`,
      enableLogs: true,
      sendDefaultPii: false,
      beforeBreadcrumb: (b) => (b.category === "console" || b.category === "fetch" || b.category === "xhr" ? null : b),
      beforeSend: (e) => hideDeep(e),
      beforeSendLog: (l) => hideDeep(l),
    });
    sentryOn = true;
    tagSentry();
    sLog("info", `플러그인 켜짐 v${VERSION}`);
  } catch (e) {
    console.log("[고도리] Sentry 시작 실패", errText(e));
  }
}
function tagSentry() {
  if (!sentryOn) return;
  if (state.serial) Sentry.setTag("pos_serial", state.serial);
  if (state.merchantId != null) Sentry.setTag("merchant_id", String(state.merchantId));
}
// 서버 기록과 별개로 Sentry 로그에도 (Sentry가 꺼져 있으면 console만)
function sLog(level: "info" | "warn" | "error", text: string, attrs: Obj = {}) {
  if (level !== "info") console.log(`[고도리] ${text}`);
  if (!sentryOn) return;
  try {
    Sentry.logger[level](text.slice(0, 500), { version: VERSION, ...attrs });
  } catch {
    // 로그 실패는 무시
  }
}
function sError(e: unknown, where: string, extra: Obj = {}) {
  if (!sentryOn) return;
  try {
    Sentry.captureException(e instanceof Error ? e : new Error(`${where}: ${errText(e)}`), { tags: { where }, extra });
  } catch {
    // 무시
  }
}
// 배열이면 그대로, 객체면 안의 배열을 찾아서 (0.1.2: getHalls가 {halls:[…]})
const asList = (v: unknown): Obj[] => {
  if (Array.isArray(v)) return v as Obj[];
  if (v && typeof v === "object") {
    const o = v as Obj;
    for (const k of ["content", "items", "list", "data", "halls", "tables", "result", "success"]) {
      if (Array.isArray(o[k])) return o[k] as Obj[];
      if (o[k] && typeof o[k] === "object") {
        const inner = asList(o[k]);
        if (inner.length) return inner;
      }
    }
  }
  return [];
};

// ── 저장 (포스 storage) ──
async function loadJson<T>(key: string, fallback: T): Promise<T> {
  try {
    const s = await posPluginSdk.storage.get(key);
    return s ? (JSON.parse(s) as T) : fallback;
  } catch {
    return fallback;
  }
}
async function saveJson(key: string, v: unknown) {
  try {
    await posPluginSdk.storage.set(key, JSON.stringify(v));
  } catch (e) {
    console.log("[고도리] 저장 실패", key, errText(e));
  }
}
async function remember(orderId: string, info: Obj) {
  const done = await loadJson<Obj>(K_DONE, {});
  done[orderId] = info;
  const keys = Object.keys(done);
  for (const k of keys.slice(0, Math.max(0, keys.length - 200))) delete done[k];
  await saveJson(K_DONE, done);
  await rememberPosOrder(String(info.posOrderId));
}

// 113차: 고도리 주문이 든 포스 주문 기억 (끝났는지 확인·다시 확인용)
async function rememberPosOrder(posOrderId: string) {
  const mine = await loadJson<string[]>(K_MINE, []);
  if (!mine.includes(posOrderId)) await saveJson(K_MINE, [...mine, posOrderId].slice(-300));
  const open = await loadJson<Obj>(K_OPEN, {});
  if (!open[posOrderId]) {
    open[posOrderId] = Date.now();
    await saveJson(K_OPEN, open);
  }
}
async function forgetOpen(posOrderId: string) {
  const open = await loadJson<Obj>(K_OPEN, {});
  if (open[posOrderId] == null) return;
  delete open[posOrderId];
  await saveJson(K_OPEN, open);
}
const lineIdsOf = (order: Obj | null | undefined): string[] =>
  (((order && order.lineItems) as Obj[]) || []).map((li) => String(li && li.id)).filter((x) => x && x !== "undefined");
async function readLineIds(posOrderId: string): Promise<string[]> {
  try {
    return lineIdsOf((await posPluginSdk.order.getOrder(posOrderId)) as Obj);
  } catch {
    return [];
  }
}

// ── 서버 ──
const state = {
  merchantId: null as number | null,
  merchantName: "",
  serial: "",
  token: "",
  approved: false,
  pollMs: WAIT_MS,
  needCode: false, // 250·251차: 서버가 운영자 등록을 기다림(열쇠 없음·예전 열쇠)
};

async function post(path: string, body: Obj): Promise<{ code: number; json: Obj }> {
  const res = await posPluginSdk.http.post(`${SERVER}/api/toss/plugin/${path}`, { version: VERSION, ...body },
    [["Content-Type", "application/json"]], { timeoutMs: 10000 });
  let json: Obj = {};
  try {
    json = typeof res.body === "string" ? JSON.parse(res.body) : (res.body as Obj) || {};
  } catch {
    json = {};
  }
  return { code: Number(res.code), json };
}
const who = () => ({ merchantId: state.merchantId, serial: state.serial, token: state.token });

async function identify(errors: string[]) {
  if (state.merchantId == null) {
    try {
      const m = await posPluginSdk.merchant.getMerchant();
      state.merchantId = m.id;
      state.merchantName = m.name;
    } catch (e) {
      errors.push(`merchant: ${errText(e)}`);
    }
  }
  if (!state.serial) {
    try {
      state.serial = (await posPluginSdk.device.getDeviceInfo()).serialNumber || "";
    } catch (e) {
      errors.push(`device: ${errText(e)}`);
    }
  }
  if (!state.token) state.token = (await posPluginSdk.storage.get(K_TOKEN).catch(() => undefined)) || "";
}

async function readTables(): Promise<{ tables: Obj[]; error: string }> {
  try {
    return { tables: asList(await posPluginSdk.table.getTables()), error: "" };
  } catch (e) {
    // 테이블 API는 '음식점 → 후불형 매장'에서만 켜짐
    return { tables: [], error: errText(e) };
  }
}

// 115차: 단체손님 묶음 — 풀린 뒤에도 group이 남아 있을 수 있어서 tableIds로 한 번 더 확인
function groupOf(x: Obj): { groupId: number; groupColor: string; groupTableIds: number[] | null } | null {
  const g = x && x.group;
  if (!g || g.id == null) return null;
  // 118차: 0.4.2의 '자기 테이블이 tableIds에 있어야' 조건 때문에 묶음이 안 보였음 → 풀려서 하나만 남은 묶음만 뺌
  //   (묶음은 서버가 같은 groupId 테이블이 2개 이상일 때만 표시) · tableIds는 서버 기록용으로 같이 보냄
  if (Array.isArray(g.tableIds) && g.tableIds.length === 1) return null;
  return {
    groupId: Number(g.id), groupColor: String(g.color ?? "").slice(0, 20),
    groupTableIds: Array.isArray(g.tableIds) ? g.tableIds.slice(0, 20).map((v: unknown) => Number(v)) : null,
  };
}
function groupSigOf(tables: Obj[]): string {
  return tables
    .map((t) => ({ t, g: groupOf(t) }))
    .filter((x) => x.g)
    .map((x) => `${x.g!.groupId}:${x.t.id}:${x.g!.groupColor}`)
    .sort()
    .join(",");
}

async function hello(reason: string) {
  const errors: string[] = [];
  try {
    await identify(errors);
    let halls: Obj[] = [];
    let tableError = "";
    try {
      halls = asList(await posPluginSdk.table.getHalls()).map((h) => ({ id: Number(h.id), title: String(h.title ?? "") }));
    } catch (e) {
      tableError = `halls: ${errText(e)}`;
    }
    const t = await readTables();
    if (t.error) tableError = [tableError, `tables: ${t.error}`].filter(Boolean).join(" / ");
    const tables = t.tables.map((x) => ({
      id: Number(x.id), hallId: Number(x.hallId), title: String(x.title ?? ""), hasOrder: !!x.order,
      ...(groupOf(x) || {}), // 114차: 단체손님 (115차: 풀린 묶음은 뺌·색)
    }));
    if (!t.error) lastGroupSig = groupSigOf(t.tables);
    const { code, json } = await post("hello", {
      stage: "hello", reason, ...who(), merchantName: state.merchantName, halls, tables, tableError, errors,
    });
    if (code !== 200) {
      console.log(`[고도리] 신호(${reason}) → ${code}`, json);
      sLog("warn", `신호(${reason}) 서버 응답 ${code}`, { code: String(json.code || "") });
      return;
    }
    if (json.deviceToken) {
      state.token = String(json.deviceToken);
      await posPluginSdk.storage.set(K_TOKEN, state.token);
      sLog("info", "운영자가 등록한 포스로 고도리와 연결됨");
    }
    // 250·251차: 서버가 운영자 등록을 기다리면 가진 열쇠(예전 방식)는 버림 → 운영자가 이 시리얼을 등록하면 다음 hello(30초 안)에서 연결
    state.needCode = json.needCode === true;
    if (state.needCode && state.token) {
      state.token = "";
      await posPluginSdk.storage.set(K_TOKEN, "").catch(() => undefined);
    }
    if (state.needCode) askForRegister();
    state.approved = json.approved === true;
    state.pollMs = Number(json.pollMs) || WAIT_MS;
    if (json.deviceProblem) sLog("warn", String(json.deviceProblem));
    // 204차: Sentry DSN (서버가 승인된 기기에만 줌)
    if (typeof json.sentryDsn === "string" && DSN_RE.test(json.sentryDsn)) {
      const saved = await posPluginSdk.storage.get(K_SENTRY).catch(() => undefined);
      if (saved !== json.sentryDsn) await posPluginSdk.storage.set(K_SENTRY, json.sentryDsn).catch(() => undefined);
      startSentry(json.sentryDsn);
    }
    tagSentry();
  } catch (e) {
    console.log(`[고도리] 신호(${reason}) 실패`, errText(e));
    sError(e, "hello", { reason });
  }
}

// ── 방 → 테이블 ──
const norm = (s: unknown) => String(s ?? "").replace(/\s+/g, "").toLowerCase();
function pickTable(tables: Obj[], room: number): Obj | null {
  const names = [`${room}번방`, `방${room}`, `${room}번`, `room${room}`, `${room}`];
  const same = tables.find((t) => names.includes(norm(t.title)));
  if (same) return same;
  const byNumber = tables.filter((t) => {
    const m = /(\d+)\s*$/.exec(String(t.title ?? ""));
    return !!m && Number(m[1]) === room;
  });
  return byNumber[0] || null;
}

// ── 주문 넣기 ──
async function ack(body: Obj) {
  try {
    const { code, json } = await post("ack", { ...who(), ...body });
    if (code !== 200) sLog("warn", `결과 알리기 서버 응답 ${code}`, { ok: String(body.ok), code: String(json.code || "") });
  } catch (e) {
    console.log("[고도리] 결과 알리기 실패", errText(e));
    sError(e, "ack");
  }
}

async function place(o: Obj) {
  const orderId = String(o.orderId);
  const done = await loadJson<Obj>(K_DONE, {});
  if (done[orderId]) {
    // 이미 넣었는데 서버가 결과를 못 받았던 주문 — 결과만 다시
    await ack({ orderId, ok: true, ...done[orderId], warnings: o.warnings || [] });
    return;
  }
  const room = Number(o.room);
  const { tables, error } = await readTables();
  if (error) {
    sLog("error", `포스 테이블을 읽지 못함: ${error}`);
    await ack({ orderId, ok: false, code: "NO_TABLE_API", error: `포스 테이블을 읽지 못했어요: ${error}`.slice(0, 200) });
    return;
  }
  const table = Number.isFinite(room) ? pickTable(tables, room) : null;
  if (!table) {
    sLog("warn", `방에 맞는 포스 테이블 없음 (${room}번 방)`, { room, tables: tables.length });
    await ack({ orderId, ok: false, code: "NO_TABLE", error: `${Number.isFinite(room) ? `${room}번 방` : "이 주문"}에 맞는 포스 테이블이 없어요.` });
    return;
  }
  const open = table.order && ["OPENED", "REQUESTED"].includes(String(table.order.orderState)) ? table.order : null;
  let posOrder: Obj | null = null;
  let before: string[] = []; // 113차: 덧붙이기 전 줄 — 새로 생긴 줄만 이 고도리 주문 것
  try {
    if (open) {
      before = await readLineIds(String(open.id));
      posOrder = await posPluginSdk.order.addMenu(String(open.id), { discounts: [], lineItems: o.lineItems } as any);
    } else {
      posOrder = await posPluginSdk.order.add({
        orderKey: o.orderKey, memo: o.memo, tableId: Number(table.id), discounts: [], lineItems: o.lineItems,
      } as any);
    }
  } catch (e) {
    // 250차(검수 권고 ③): 시한 초과 등으로 오류가 났어도 포스에는 들어갔을 수 있음 → 다시 읽어 확인
    const chk = await confirmPlaced(o, Number(table.id), open ? String(open.id) : "", before);
    if (chk.placed) {
      sLog("warn", `포스 오류였지만 주문은 들어가 있었음: ${errText(e)}`, { room, appended: !!open });
      posOrder = chk.order;
    } else if (chk.unknown) {
      sLog("error", `포스에 들어갔는지 모름: ${errText(e)}`, { room, appended: !!open });
      await ack({ orderId, ok: false, code: "POS_UNKNOWN",
        error: `포스에 들어갔는지 확인하지 못했어요 — 포스 ${String(table.title ?? "")} 테이블을 먼저 확인하고, 없을 때만 [다시]를 눌러 주세요. (${errText(e)})`.slice(0, 200) });
      return;
    } else {
      sLog("error", `포스가 주문을 받지 않음: ${errText(e)}`, { room, appended: !!open, lines: (o.lineItems || []).length });
      await ack({ orderId, ok: false, code: "POS_REJECTED", error: `포스가 주문을 받지 않았어요: ${errText(e)}`.slice(0, 200) });
      return;
    }
  }
  const posOrderId = String((posOrder && posOrder.id) || (open && open.id) || "");
  let after = lineIdsOf(posOrder);
  if (!after.length && posOrderId) after = await readLineIds(posOrderId);
  const info = {
    posOrderId,
    tableId: Number(table.id),
    tableTitle: String(table.title ?? ""),
    appended: !!open,
    lineIds: after.filter((id) => !before.includes(id)).slice(0, 100),
  };
  if (!info.posOrderId) {
    await ack({ orderId, ok: false, code: "NO_POS_ID", error: "포스가 주문 번호를 돌려주지 않았어요." });
    return;
  }
  await remember(orderId, info);
  placedAt.set(String(info.posOrderId), Date.now()); // 319차: 고도리가 방금 넣은 주문은 '자리 이동·합석' 후보에서 뺌
  { // 345차: 고도리가 직접 패드 주문을 넣었으니 이제 진짜 고도리 주문 → 추정 표시를 풀어 구성품 덧붙이기 대상으로
    const g = await loadJson<string[]>(K_GUESSED, []);
    if (g.includes(String(info.posOrderId))) await saveJson(K_GUESSED, g.filter((x) => x !== String(info.posOrderId)));
  }
  if (placedAt.size > 200) placedAt.delete(placedAt.keys().next().value as string);
  kickSetParts(info.posOrderId);
  const amount = posOrder && posOrder.chargePrice ? posOrder.chargePrice.chargePriceValue : null;
  sLog("info", `패드 주문을 포스에 넣음 — ${info.tableTitle}${info.appended ? " (덧붙임)" : ""}`, { room, posOrderId: info.posOrderId, lines: info.lineIds.length, amount });
  await ack({ orderId, ok: true, ...info, posAmount: amount, warnings: o.warnings || [] });
}

// 250차: 주문 넣기가 오류였을 때 실제로 들어갔는지 — 덧붙이기면 그 주문에 새 줄이 생겼는지, 새 주문이면 그 테이블에 같은 주문 키
async function confirmPlaced(o: Obj, tableId: number, openId: string, before: string[]): Promise<{ placed: boolean; unknown: boolean; order: Obj | null }> {
  await sleep(1500);
  try {
    if (openId) {
      const order = (await posPluginSdk.order.getOrder(openId)) as Obj;
      const added = lineIdsOf(order).filter((id) => !before.includes(id));
      return added.length ? { placed: true, unknown: false, order } : { placed: false, unknown: false, order: null };
    }
    const { tables, error } = await readTables();
    if (error) return { placed: false, unknown: true, order: null };
    const t = tables.find((x) => Number(x.id) === tableId);
    const cur = t && t.order ? (t.order as Obj) : null;
    if (cur && String(cur.orderKey || "") === String(o.orderKey || "")) return { placed: true, unknown: false, order: cur };
    return { placed: false, unknown: false, order: null };
  } catch {
    return { placed: false, unknown: true, order: null };
  }
}

// 폴링 — 웹소켓으로 바꿀 때는 이 함수만 바꾸면 됨
async function poll() {
  const sending = notes.slice(0, 10);
  const { code, json } = await post("poll", { ...who(), setMapRev: sets.rev, ...(sending.length ? { notes: sending } : {}) });
  if (code === 200 && sending.length) notes.splice(0, sending.length);
  if (code === 403) {
    state.approved = false;
    state.pollMs = WAIT_MS;
    return;
  }
  if (code !== 200) {
    sLog("warn", `주문 확인(poll) 서버 응답 ${code}`);
    state.pollMs = WAIT_MS;
    return;
  }
  state.pollMs = Number(json.pollMs) || WAIT_MS;
  applySets(json);
  for (const o of (json.orders as Obj[]) || []) {
    try {
      await place(o);
    } catch (e) {
      sError(e, "place");
      await ack({ orderId: String(o.orderId), ok: false, code: "PLUGIN_ERROR", error: errText(e).slice(0, 200) });
    }
  }
}

async function loop() {
  for (;;) {
    try {
      if (state.approved) await poll();
      else await hello("wait"); // 운영자가 승인하면 다음 신호에서 approved
    } catch (e) {
      console.log("[고도리] 반복 중 오류", errText(e));
      sError(e, "loop");
    }
    await sleep(Math.max(1000, state.pollMs));
  }
}

// ── 세트 구성품 덧붙이기 (103차) ──
type SetPart = { itemId: number; qty: number; choices: { id: number; quantity: number }[]; whenChoice?: number; whenChoices?: number[] };
const sets = { rev: -1, map: new Map<number, SetPart[]>() };
function applySets(json: Obj) {
  if (!Array.isArray(json.sets)) return; // 바뀐 게 없으면 서버가 안 보냄
  sets.map = new Map((json.sets as Obj[]).map((s) => [Number(s.setId), ((s.parts as SetPart[]) || [])]));
  sets.rev = Number(json.setMapRev) || 0;
  console.log(`[고도리] 세트 구성표 ${sets.map.size}개 (번호 ${sets.rev})`);
  setLog("info", `세트 구성표 받음 ${sets.map.size}개 (번호 ${sets.rev})`);
}

const partsBusy = new Set<string>();
const partsAgain = new Set<string>();
function kickSetParts(posOrderId: string) {
  if (!posOrderId || !sets.map.size) return;
  if (partsBusy.has(posOrderId)) {
    partsAgain.add(posOrderId); // 덧붙이는 중에 또 바뀜 → 끝나고 한 번 더 확인
    return;
  }
  partsBusy.add(posOrderId);
  (async () => {
    try {
      do {
        partsAgain.delete(posOrderId);
        await addSetParts(posOrderId);
      } while (partsAgain.has(posOrderId));
    } catch (e) {
      console.log("[고도리] 세트 구성품 덧붙이기 실패", posOrderId, errText(e));
      setLog("error", `실패 ${posOrderId}: ${errText(e)}`);
      sError(e, "set-parts", { posOrderId });
    } finally {
      partsBusy.delete(posOrderId);
    }
  })();
}

// 113차: 운영자에게 보일 알림 (다음 poll 때 보냄, 같은 알림은 한 번만)
const notes: string[] = [];
const noted = new Set<string>();
function pushNote(key: string, text: string) {
  if (noted.has(key)) return;
  noted.add(key);
  notes.push(text.slice(0, 200));
  if (notes.length > 30) notes.splice(0, notes.length - 30);
}

// 0.3.1: 서버 기록(firebase functions:log)에 남김 — 가맹점 ID를 빼고 보내서 서버가 저장은 안 하고 기록만
//   (가맹점 ID를 넣어 hello로 보내면 저장된 테이블 목록이 빈 목록으로 덮임 — 0.3.0 실수)
function setLog(stage: string, text: string) {
  sLog(stage === "error" ? "error" : "info", `세트 구성품: ${text}`);
  post("hello", { stage, reason: "set-parts", errors: [`가맹점 ${state.merchantId} 포스 ${state.serial}: ${text}`.slice(0, 200)] }).catch(() => undefined);
}

const num = (v: unknown) => Number(v) || 0;
async function addSetParts(posOrderId: string) {
  // 250차(검수 반려 ①): 고도리가 넣은(또는 고도리 주문이 합쳐진) 포스 주문에만 — 직원이 포스에서 직접 받은 주문은 건드리지 않음
  const mine = await loadJson<string[]>(K_MINE, []);
  if (!mine.includes(String(posOrderId))) return;
  // 345차: 자리 이동·합석을 추정해서 이어 받은 주문은 안 붙임(추정이 틀리면 직원이 받은 주문일 수 있음) — 고도리가 그 주문에 패드 주문을 넣으면 풀림
  if ((await loadJson<string[]>(K_GUESSED, [])).includes(String(posOrderId))) return;
  const order = (await posPluginSdk.order.getOrder(posOrderId)) as Obj;
  const st = String(order.orderState);
  if (st !== "OPENED" && st !== "REQUESTED") return; // 결제 끝·취소된 주문엔 안 붙임
  const lines = (order.lineItems as Obj[]) || [];
  // 세트 줄 → 필요한 구성품 개수 (같은 구성품은 합침)
  const need = new Map<number, { qty: number; part: SetPart; dining: string }>();
  for (const li of lines) {
    const parts = sets.map.get(num(li.item && li.item.id));
    if (!parts) continue;
    const n = num(li.quantity && li.quantity.value);
    const picked = new Set(((li.optionChoices as Obj[]) || []).map((c) => num(c && c.id)));
    for (const p of parts) {
      // 284차: 조건이 여러 개면(whenChoices) 모두 골랐을 때만
      const need2 = Array.isArray(p.whenChoices) && p.whenChoices.length ? p.whenChoices : p.whenChoice != null ? [p.whenChoice] : [];
      if (need2.some((c) => !picked.has(num(c)))) continue; // 그 옵션을 안 고른 세트
      const cur = need.get(p.itemId);
      need.set(p.itemId, { qty: (cur ? cur.qty : 0) + n * num(p.qty), part: cur ? cur.part : p, dining: cur ? cur.dining : String(li.diningOption || "HERE") });
    }
  }
  // 113차: 세트를 뺐는데 덧붙인 구성품 줄이 남았는지 (SDK에 줄 지우기가 없어 알림만)
  const ours = new Map<number, { n: number; title: string }>();
  for (const li of lines) {
    if (String(li.memo || "") !== SET_MEMO) continue;
    const id = num(li.item && li.item.id);
    const cur = ours.get(id);
    ours.set(id, { n: (cur ? cur.n : 0) + num(li.quantity && li.quantity.value), title: String((li.item && li.item.title) || id) });
  }
  for (const [id, o] of ours) {
    const extra = o.n - (need.get(id) ? need.get(id)!.qty : 0);
    if (extra > 0) {
      pushNote(`orphan:${posOrderId}:${id}:${extra}`,
        `포스 주문 ${posOrderId}: 세트를 뺐는데 구성품 '${o.title}' 줄 ${extra}개가 남았어요 — 포스에서 직접 지워 주세요(0원 줄이라 금액은 그대로).`);
    }
  }
  if (!need.size) return;
  // 이미 있는 구성품 줄 (메모로 알아봄 — 0.3.2까지 넣은 줄도 같은 메모)
  const have = new Map<number, number>();
  for (const li of lines) {
    const id = num(li.item && li.item.id);
    if (!need.has(id) || (String(li.memo || "") !== SET_MEMO && num(li.chargePrice && li.chargePrice.value) !== 0)) continue;
    have.set(id, (have.get(id) || 0) + num(li.quantity && li.quantity.value));
  }
  const all = await loadJson<Obj>(K_PARTS, {});
  const added: Obj = { ...(all[posOrderId] || {}) };
  const lineItems: Obj[] = [];
  for (const [itemId, n] of need) {
    const got = Math.max(have.get(itemId) || 0, num(added[itemId]));
    const missing = n.qty - got;
    if (missing <= 0) continue;
    const c = ((await posPluginSdk.catalog.getCatalog(itemId)) || {}) as Obj;
    const cat = (c.category || {}) as Obj;
    // 1개 값 = 상품 값 + 골라 둔 옵션 선택 값 → 이만큼 할인해서 0원
    const picks = new Set((n.part.choices || []).map((x) => num(x.id)));
    let unit = num(c.price && c.price.priceValue);
    for (const o of (c.options as Obj[]) || []) {
      for (const ch of (o.choices as Obj[]) || []) if (picks.has(num(ch.id))) unit += num(ch.priceValue);
    }
    for (let k = 0; k < missing; k++) {
      lineItems.push({
        diningOption: n.dining,
        item: { id: itemId, title: String(c.title ?? ""), category: { id: num(cat.id), title: String(cat.title ?? "") }, ...(c.code ? { code: String(c.code) } : {}), type: "ITEM" },
        quantity: { value: 1 },
        chargePrice: { value: 0 },
        optionChoices: n.part.choices || [],
        ...(unit > 0 ? { discounts: [{ title: SET_DISCOUNT, amountMoney: { value: unit } }] } : {}),
        memo: SET_MEMO,
      });
    }
    added[itemId] = got + missing;
  }
  if (!lineItems.length) return;
  const placed = (await posPluginSdk.order.addMenu(posOrderId, { discounts: [], lineItems } as any)) as Obj;
  all[posOrderId] = added;
  const keys = Object.keys(all);
  for (const k of keys.slice(0, Math.max(0, keys.length - 200))) delete all[k];
  await saveJson(K_PARTS, all);
  const done = lineItems.map((l) => `${l.item.title}(-${l.discounts ? l.discounts[0].amountMoney.value : 0})`).join(", ");
  console.log(`[고도리] 세트 구성품 덧붙임 ${posOrderId}:`, done);
  setLog("info", `덧붙임 ${posOrderId}: ${done}`);
  await checkZeroParts(posOrderId, placed);
}

// 314차(토스 검수 권고): 구성품 줄을 덧붙인 뒤 그 주문의 구성품 줄(memo SET_MEMO)이 손님 계산서에 0원인지 확인 → 아니면 알림만(주문은 안 바꿈)
//   addMenu가 돌려준 주문을 먼저 쓰고(줄이 없으면 getOrder로 다시 읽음), 새 줄만이 아니라 그 주문의 구성품 줄 전체를 봄
//   (포스가 같은 줄에 합쳐도 놓치지 않게). 같은 줄은 한 번만 알림(zeroWarned). 음수(할인이 더 큼)는 손님 손해가 아니라 안 잡음
const zeroWarned = new Set<string>();
async function checkZeroParts(posOrderId: string, placed: Obj | null) {
  let order = placed && Array.isArray(placed.lineItems) && placed.lineItems.length ? placed : null;
  if (!order) {
    try {
      order = (await posPluginSdk.order.getOrder(posOrderId)) as Obj;
    } catch (e) {
      sLog("warn", `구성품 0원 확인용 주문 읽기 실패 ${posOrderId}: ${errText(e)}`);
      return;
    }
  }
  const bad = ((order.lineItems as Obj[]) || []).filter((li) =>
    String(li.memo || "") === SET_MEMO && num(li.chargePrice && li.chargePrice.value) > 0 && !zeroWarned.has(`${posOrderId}:${String(li.id)}`));
  if (!bad.length) return;
  for (const li of bad) zeroWarned.add(`${posOrderId}:${String(li.id)}`);
  if (zeroWarned.size > 500) zeroWarned.clear();
  const total = bad.reduce((s, li) => s + num(li.chargePrice && li.chargePrice.value), 0);
  const what = bad.slice(0, 2).map((li) => `${String((li.item && li.item.title) || "").slice(0, 20)} ${num(li.chargePrice && li.chargePrice.value)}원`).join(", ")
    + (bad.length > 2 ? ` 외 ${bad.length - 2}줄` : "");
  pushNote(`nonzero:${posOrderId}:${bad.map((li) => String(li.id)).join(",")}`,
    `세트 구성품 줄이 0원이 아니에요(+${total}원) — 결제 전에 포스에서 그 줄을 지우거나 할인, 관리자 웹 '세트 구성품'의 옵션 확인. 포스 주문 ${posOrderId}: ${what}`);
  setLog("error", `0원 아님 ${posOrderId}: ${what}`);
  try {
    posPluginSdk.toast.warn({ message: `세트 구성품 줄에 ${total}원이 남았어요 — 결제 전에 포스에서 '${SET_MEMO}' 줄을 확인해 주세요` });
  } catch (e) { /* 화면 안내 실패는 무시(알림은 보냄) */ }
}

// ── 포스 주문 상태 알림 ──
// 100차: 끝(완료·취소) → 서버가 방 정산. 113차: 열린 주문도 바뀌면(일부 결제·줄 지움) 보냄 — 같은 내용이면 다시 안 보냄
const lastSig = new Map<string, string>();
const merged = new Set<string>(); // 113차: 다른 주문에 합쳐져 없어진 포스 주문
// 125차: 같은 포스 주문 알림이 한꺼번에 여러 번(결제·완료·변경 이벤트) 와도 한 번씩 차례로 — 도는 중이면 끝난 뒤 한 번 더만
const reporting = new Map<string, boolean>(); // 포스 주문 ID → 끝난 뒤 다시 볼지
async function report(posOrderId: string, why: string) {
  const id = String(posOrderId);
  if (reporting.has(id)) {
    reporting.set(id, true);
    return;
  }
  reporting.set(id, false);
  try {
    await reportOnce(id, why);
  } finally {
    const again = reporting.get(id) === true;
    reporting.delete(id);
    if (again) report(id, `${why}+`);
  }
}
async function reportOnce(posOrderId: string, why: string) {
  const id = String(posOrderId);
  try {
    const mine = await loadJson<string[]>(K_MINE, []);
    if (!mine.includes(id) || merged.has(id)) return; // 고도리 주문이 안 들어간(또는 합쳐진) 포스 주문
    const order = (await posPluginSdk.order.getOrder(id)) as Obj;
    const st = String(order.orderState);
    const terminal = st === "COMPLETED" || st === "CANCELLED";
    if (st === "CANCELLED") {
      await sleep(4000); // 합치기면 'merge' 신호가 곧 옴 — 그때는 취소로 보내지 않음
      if (merged.has(id)) return;
      if (await mergeByLines(id, order)) return; // 122차: 토스는 합석 신호를 안 보냄 — 같은 줄 ID로 찾음
    }
    const pp = (order.paymentPrice || {}) as Obj;
    const paid = num(pp.paymentPaidValue);
    const unpaid = num(pp.paymentUnpaidValue);
    const lineIds = lineIdsOf(order).slice(0, 100);
    if (!terminal && lineIds.length) knownLines.set(id, lineIds); // 122차: 합석 찾기용
    if (!terminal && lineIds.length) { // 319차: 내용으로 찾기용 (최근 300개) — 바로 전 내용도(합석 신호보다 이 갱신이 먼저 올 수 있음)
      const cur = contentOf(order);
      const old = knownContent.get(id);
      if (old && old.size && !sameContent(old, cur)) knownPrev.set(id, old);
      knownContent.delete(id);
      knownContent.set(id, cur);
      if (knownContent.size > 300) { const k = knownContent.keys().next().value as string; knownContent.delete(k); knownPrev.delete(k); }
    }
    const sig = terminal ? st : `${st}:${paid}:${unpaid}:${lineIds.join(",")}`;
    if (lastSig.get(id) === sig) return;
    const { code } = await post("event", {
      ...who(), posOrderId: id, orderState: st, paymentState: order.paymentState, paid, unpaid, lineIds, reason: why,
    });
    if (code === 200) {
      lastSig.set(id, sig);
      if (terminal) await forgetOpen(id);
      if (terminal || why === "paid" || why === "pay-cancel") sLog("info", `포스 주문 상태 알림 ${st} (${why})`, { posOrderId: id, paid, unpaid });
    } else {
      sLog("warn", `포스 주문 상태 알림 서버 응답 ${code} (${why})`, { posOrderId: id, orderState: st });
    }
  } catch (e) {
    console.log("[고도리] 주문 상태 알리기 실패", id, errText(e));
    sError(e, "report", { posOrderId: id, why });
  }
}

// 113차: 놓친 신호 다시 확인 — 열린 고도리 포스 주문을 다시 읽어 보냄(같으면 안 보냄), 이틀 넘은 건 그만
async function recheck() {
  const open = await loadJson<Obj>(K_OPEN, {});
  const old = Date.now() - OPEN_KEEP_MS;
  for (const [id, at] of Object.entries(open)) {
    if (num(at) < old) {
      await forgetOpen(id);
      continue;
    }
    await report(id, "recheck");
  }
}

// ── 313차 0.5.0: 재고용 주문 줄 알림 ──
//   이벤트(add·update·complete)가 올 때만 그 포스 주문을 읽어 서버로(타이머로 주문을 훑지 않음 — 0.4.10 검수 반려 반영). 주문은 바꾸지 않음
const lastLinesSig = new Map<string, string>();
const linesPending = new Set<string>(); // 줄 서 있는 포스 주문(돌 때 최신 내용을 읽으니 한 번만 서 있으면 됨)
let linesChain: Promise<void> = Promise.resolve();
function reportLines(posOrderId: string, why: string) {
  const id = String(posOrderId);
  if (!id || id === "undefined" || linesPending.has(id)) return;
  linesPending.add(id);
  linesChain = linesChain
    .then(async () => {
      linesPending.delete(id);
      await reportLinesOnce(id, why);
      await sleep(300); // 서버 신호 한도(분당) 보호 — 한꺼번에 몰려도 천천히
    })
    .catch(() => undefined);
}
async function reportLinesOnce(id: string, why: string) {
  try {
    if (!state.token || state.merchantId == null) return; // 아직 승인 전
    const order = (await posPluginSdk.order.getOrder(id)) as Obj;
    const st = String(order.orderState);
    const pp = (order.paymentPrice || {}) as Obj;
    const unpaid = num(pp.paymentUnpaidValue);
    const dead = st === "CANCELLED" || (st === "COMPLETED" && unpaid > 0); // 취소 · 결제 없이 비움 → 서버가 재고를 되돌림
    const lines = dead
      ? []
      : (((order.lineItems as Obj[]) || []).slice(0, 200)
          .map((li) => {
            const item = (li && li.item) as Obj | undefined;
            const q = li && li.quantity;
            const quantity = q && typeof q === "object" ? num((q as Obj).value) : num(q);
            const choices = (((li && li.optionChoices) as Obj[]) || []).slice(0, 30).map((c) => ({
              id: String(c && c.id),
              title: String((c && (c.title ?? c.name)) ?? "").slice(0, 60),
            }));
            // 345차: 고도리가 덧붙인 세트 구성품(0원) 줄 표시 — 서버 방 현황판 메뉴 이름에서 뺌
            return { itemId: item && item.id != null ? String(item.id) : "", quantity, choices, ...(String((li && li.memo) || "") === SET_MEMO ? { set: true } : {}) };
          })
          .filter((l) => l.itemId && l.quantity > 0));
    if (!dead && !lines.length && !lastLinesSig.has(id)) return; // 줄 없는 빈 주문은 알릴 것 없음
    const sig = `${st}:${dead ? "x" : "o"}:${lines.map((l) => `${l.itemId}x${l.quantity}[${l.choices.map((c) => c.id).join(",")}]`).join("|")}`;
    if (lastLinesSig.get(id) === sig) return;
    const { code } = await post("event", { ...who(), kind: "lines", posOrderId: id, orderState: st, unpaid, lines, reason: why });
    if (code === 200) {
      lastLinesSig.set(id, sig);
      if (lastLinesSig.size > 500) lastLinesSig.delete(lastLinesSig.keys().next().value as string);
    } else {
      sLog("warn", `포스 주문 줄 알림 서버 응답 ${code} (${why})`, { orderState: st });
    }
  } catch (e) {
    console.log("[고도리] 주문 줄 알리기 실패", errText(e));
    sError(e, "report-lines", { why });
  }
}

// 122차: 합석 찾기 — 취소된 고도리 포스 주문의 줄 ID가 그대로 든 다른 열린 주문(테이블 화면)이 딱 하나면 그 주문으로 합침
const knownLines = new Map<string, string[]>(); // 포스 주문 ID → 열려 있을 때 본 줄 ID
// 319차: 내용(상품 ID + 고른 선택지 → 수량 합) — 자리 이동·합석 때 새 주문의 줄 ID가 바뀌어도 찾게
const knownContent = new Map<string, Map<string, number>>();
const knownPrev = new Map<string, Map<string, number>>(); // 바로 전에 본 내용
const MOVE_WINDOW_MS = 20 * 1000; // 토스 자리 이동은 취소와 새 주문이 거의 같은 순간
const placedAt = new Map<string, number>(); // 고도리가 패드 주문을 넣은(add·addMenu) 포스 주문 → 시각
function contentOf(order: Obj | null | undefined): Map<string, number> {
  const m = new Map<string, number>();
  for (const li of ((order && order.lineItems) as Obj[]) || []) {
    const itemId = li && li.item && li.item.id != null ? String(li.item.id) : "";
    if (!itemId) continue;
    const q = li.quantity;
    const n = q && typeof q === "object" ? num((q as Obj).value) : num(q);
    if (n <= 0) continue;
    const ch = (((li.optionChoices as Obj[]) || []).map((c) => String(c && c.id))).sort().join(",");
    const k = `${itemId}[${ch}]`;
    m.set(k, (m.get(k) || 0) + n);
  }
  return m;
}
const sameContent = (a: Map<string, number>, b: Map<string, number>) =>
  a.size > 0 && a.size === b.size && [...a].every(([k, n]) => b.get(k) === n);
function addContent(a: Map<string, number>, b: Map<string, number>): Map<string, number> {
  const m = new Map(a);
  for (const [k, n] of b) m.set(k, (m.get(k) || 0) + n);
  return m;
}
const timeOf = (v: unknown) => { const t = Date.parse(String(v || "")); return Number.isFinite(t) ? t : NaN; };
// 기준 시각 앞뒤 20초(MOVE_WINDOW_MS) 안인지 (시각이 없으면 아님 — 짐작하지 않음)
const near = (v: unknown, at: number) => { const t = timeOf(v); return Number.isFinite(t) && Math.abs(t - at) <= MOVE_WINDOW_MS; };
async function mergeByLines(id: string, order: Obj): Promise<boolean> {
  try {
    const mine = new Set([...(knownLines.get(id) || []), ...lineIdsOf(order)]);
    const { tables, error } = await readTables();
    const seen: string[] = [];
    const hits: { orderId: string; tableId: number; title: string; n: number }[] = [];
    for (const t of tables) {
      const o = t.order as Obj | undefined;
      if (!o || o.id == null || String(o.id) === id) continue;
      const ids = lineIdsOf(o);
      seen.push(`${t.title} ${o.id} [${ids.join(",")}]`);
      const n = ids.filter((x) => mine.has(x)).length;
      if (n > 0) hits.push({ orderId: String(o.id), tableId: Number(t.id), title: String(t.title ?? ""), n });
    }
    // 319차: 같은 줄 ID가 없으면 내용으로 — 취소 시각(없으면 지금) 앞뒤 20초 안에 생겼고 내용이 똑같거나(이동), 바뀌었고 전 내용+취소 내용과 같은(합석) 주문이 딱 하나
    let byContent: { orderId: string; tableId: number; title: string } | null = null;
    let contentNote = "";
    if (!hits.length) {
      const c0 = contentOf(order);
      const mineContent = c0.size ? c0 : knownContent.get(id) || new Map<string, number>();
      const at = Number.isFinite(timeOf(order.cancelledAt)) ? timeOf(order.cancelledAt) : Date.now();
      const fromTable = order.tableId != null ? Number(order.tableId) : NaN;
      const found: { orderId: string; tableId: number; title: string }[] = [];
      if (mineContent.size) {
        for (const t of tables) {
          const o = t.order as Obj | undefined;
          if (!o || o.id == null || String(o.id) === id) continue;
          if (Number(t.id) === fromTable) continue; // 같은 테이블(취소하고 다시 넣음)은 이동이 아님
          if (Math.abs(Date.now() - (placedAt.get(String(o.id)) ?? -Infinity)) <= MOVE_WINDOW_MS + 10 * 1000) continue; // 고도리가 방금 넣은 패드 주문(같은 상품을 다른 방이 주문)
          if (!["OPENED", "REQUESTED"].includes(String(o.orderState))) continue;
          const now2 = contentOf(o);
          const fresh = (near(o.openedAt, at) || near(o.createdAt, at)) && sameContent(now2, mineContent); // ① 빈 테이블로 이동
          const befores = [knownContent.get(String(o.id)), knownPrev.get(String(o.id))].filter((x): x is Map<string, number> => !!x && x.size > 0);
          const joined = !fresh && near(o.updatedAt, at) && befores.some((b) => sameContent(now2, addContent(b, mineContent))); // ② 합석
          if (fresh || joined) found.push({ orderId: String(o.id), tableId: Number(t.id), title: String(t.title ?? "") });
        }
      }
      if (found.length === 1) byContent = found[0];
      contentNote = !mineContent.size ? " · 내용 모름" : found.length === 1 ? "" : ` · 내용 같은 주문 ${found.length}개`;
    }
    const verdict = hits.length === 1 ? `합석 → ${hits[0].title} ${hits[0].orderId} (같은 줄 ${hits[0].n}개)`
      : hits.length ? `후보 ${hits.length}개라 취소로`
      : byContent ? `자리 이동·합석 → ${byContent.title} ${byContent.orderId} (내용·시각 일치)`
      : `같은 줄 없음${contentNote} → 취소로`;
    // 204차: 판정 한 줄만 (0.4.7~0.4.8은 다른 테이블 줄 ID 목록까지 보냄)
    const line = `취소된 포스 주문 ${id} 줄 ${mine.size}개 · 열린 주문 ${seen.length}개 확인 · ${verdict}${error ? ` · 테이블 오류 ${error}` : ""}`.slice(0, 200);
    post("hello", { stage: "info", reason: "merge-check", errors: [line] }).catch(() => undefined);
    sLog("info", line);
    const to = hits.length === 1 && mine.size ? hits[0] : !hits.length ? byContent : null;
    if (!to) return false;
    await onMerge({ from: { order: { id } }, to: { order: { id: to.orderId }, table: { id: to.tableId } } }, to === byContent);
    if (merged.has(id)) { knownContent.delete(id); knownPrev.delete(id); }
    return merged.has(id);
  } catch (e) {
    console.log("[고도리] 합석 찾기 실패", id, errText(e));
    sError(e, "merge-check", { posOrderId: id });
    return false;
  }
}

// 113차: 테이블 옮기기·합치기
async function tableTitleOf(tableId: unknown): Promise<string> {
  const { tables } = await readTables();
  const t = tables.find((x) => Number(x.id) === Number(tableId));
  return t ? String(t.title ?? "") : "";
}
async function onMove(p: Obj) {
  try {
    const id = String((p && p.order && p.order.id) || "");
    const mine = await loadJson<string[]>(K_MINE, []);
    if (!id || !mine.includes(id)) return;
    const toTableId = p.to && p.to.table ? p.to.table.id : null;
    await post("event", { ...who(), kind: "move", posOrderId: id, toTableId, toTableTitle: await tableTitleOf(toTableId) });
  } catch (e) {
    console.log("[고도리] 테이블 옮기기 알리기 실패", errText(e));
    sError(e, "move");
  }
}
async function onMerge(p: Obj, guessed = false) {
  try {
    const from = String((p && p.from && p.from.order && p.from.order.id) || "");
    const to = String((p && p.to && p.to.order && p.to.order.id) || "");
    const mine = await loadJson<string[]>(K_MINE, []);
    if (!from || !to || !mine.includes(from)) return;
    merged.add(from);
    if (guessed && !mine.includes(to)) { // 345차: 추정으로 처음 이어 받는 주문 → 구성품 덧붙이기에서 뺌
      const g = await loadJson<string[]>(K_GUESSED, []);
      if (!g.includes(to)) await saveJson(K_GUESSED, [...g, to].slice(-100));
    }
    await rememberPosOrder(to);
    await forgetOpen(from);
    const toTableId = p.to && p.to.table ? p.to.table.id : null;
    await post("event", {
      ...who(), kind: "merge", fromPosOrderId: from, toPosOrderId: to, toTableId, toTableTitle: await tableTitleOf(toTableId),
      ...(guessed ? { guessed: true } : {}), // 319차: 내용으로 찾은 것 — 서버 기록에 '(추정)'
    });
    lastSig.delete(to);
    report(to, "merge");
  } catch (e) {
    console.log("[고도리] 테이블 합치기 알리기 실패", errText(e));
    sError(e, "merge");
  }
}

// 114차: 테이블이 바뀌면 5초 뒤(여러 번 와도 한 번) 묶음(group)을 보고, 묶음이 달라졌을 때만 신호
//   (테이블 'update'는 주문이 바뀔 때마다 와서 매번 신호를 보내면 서버 횟수 제한·저장 비용이 늘어남)
let tableTimer: ReturnType<typeof setTimeout> | null = null;
let lastGroupSig = "";
function tableChanged() {
  if (tableTimer) return;
  tableTimer = setTimeout(async () => {
    tableTimer = null;
    const { tables, error } = await readTables();
    if (error) return;
    await sendBills(tables); // 117차
    const sig = groupSigOf(tables);
    if (sig === lastGroupSig) return;
    lastGroupSig = sig;
    hello("table");
  }, 5000);
}

// 117차: 테이블마다 열린 포스 주문 계산서(합계·결제 전) — 바뀌었을 때만 서버에 (승인된 기기만)
let lastBillSig: string | null = null;
async function sendBills(tables: Obj[]) {
  if (!state.approved) return;
  const bills = tables
    .filter((t) => t.order && t.order.id != null && ["OPENED", "REQUESTED", undefined].includes(t.order.orderState))
    .map((t) => {
      const o = t.order as Obj;
      const pp = (o.paymentPrice || {}) as Obj;
      const cp = (o.chargePrice || {}) as Obj;
      const paid = num(pp.paymentPaidValue);
      const unpaid = num(pp.paymentUnpaidValue);
      const total = num(cp.chargePriceValue) || paid + unpaid;
      return { tableId: Number(t.id), tableTitle: String(t.title ?? ""), posOrderId: String(o.id), total, paid, unpaid, lines: asList(o.lineItems).length };
    })
    .sort((a, b) => a.tableId - b.tableId)
    .slice(0, 100);
  // 353차: 줄이 있는지(0원 메뉴만 있는 주문도 손님 있음 — 서버가 방을 남김)도 바뀌면 다시 보냄
  const sig = bills.map((b) => `${b.tableId}:${b.posOrderId}:${b.total}:${b.paid}:${b.unpaid}:${b.lines > 0 ? 1 : 0}`).join("|");
  if (sig === lastBillSig) return;
  try {
    const { code } = await post("event", { ...who(), kind: "bills", bills });
    if (code === 200) lastBillSig = sig;
  } catch (e) {
    console.log("[고도리] 계산서 알리기 실패", errText(e));
    sError(e, "bills");
  }
}

// 250차(검수 반려 ②): 113차 scanOpenOrders(10분·켜진 뒤 15초 타이머로 열린 주문을 훑어 덧붙이기)는 뺌.
//   고도리 주문은 넣은 직후(place → kickSetParts)와 주문 추가·변경 이벤트에서 덧붙임.

// 251차: 운영자 등록 전 — 포스 화면에 이 포스의 시리얼을 한 번 알려 줌(운영자 페이지에 넣을 번호)
let asked = false;
function askForRegister() {
  if (asked) return;
  asked = true;
  sLog("warn", `운영자 등록이 필요한 포스 (시리얼 ${state.serial})`);
  try {
    posPluginSdk.toast.warn({ message: `고도리 연결 전이에요 — 운영자에게 이 포스 번호를 알려 주세요: ${state.serial || "확인 불가"}` });
  } catch {
    // 알림을 못 띄워도 괜찮음(운영자 페이지 [포스 플러그인] 창에 마지막 신호 시리얼이 보임)
  }
}

async function main() {
  // 204차: 지난번에 받은 DSN이 있으면 바로 켬 (켜질 때 오류도 잡게)
  try {
    const dsn = await posPluginSdk.storage.get(K_SENTRY);
    if (dsn) startSentry(String(dsn));
  } catch {
    // 없음
  }
  try {
    await post("hello", { stage: "boot", reason: "boot" });
  } catch (e) {
    console.log("[고도리] boot 신호 실패", errText(e));
  }
  try {
    posPluginSdk.error.addErrorListener((e) => {
      post("hello", { stage: "error", reason: "sdk-error", errors: [errText(e)] }).catch(() => undefined);
      sError(e, "sdk-error"); // 204차: 토스 가이드 — POS SDK 오류를 Sentry로
    });
  } catch (e) {
    console.log("[고도리] 오류 리스너 못 붙임", errText(e));
  }
  try {
    posPluginSdk.order.on("complete", (id) => {
      report(String(id), "complete");
      reportLines(String(id), "complete"); // 313차 재고
      tableChanged(); // 117차: 계산서 금액
    });
    posPluginSdk.order.on("update", (id) => {
      report(String(id), "update");
      reportLines(String(id), "update"); // 313차 재고
      tableChanged(); // 117차: 포스에서 메뉴를 더 넣으면 계산서 금액
      kickSetParts(String(id)); // 103차: 직원이 포스에서 세트를 더 넣었을 때도
    });
    posPluginSdk.order.on("add", (id) => {
      reportLines(String(id), "add"); // 313차 재고
      kickSetParts(String(id));
      tableChanged();
    });
    posPluginSdk.payment.on("paid", (_paymentId, orderId) => {
      report(String(orderId), "paid");
      tableChanged();
    });
    posPluginSdk.payment.on("cancel", (_paymentId, orderId) => report(String(orderId), "pay-cancel")); // 113차: 결제 취소도
  } catch (e) {
    post("hello", { stage: "error", reason: "events", errors: [`on: ${errText(e)}`] }).catch(() => undefined);
  }
  try {
    posPluginSdk.table.on("move", (p) => onMove(p as unknown as Obj)); // 113차
    posPluginSdk.table.on("merge", (p) => onMerge(p as unknown as Obj));
    // 114차: 테이블이 바뀌면(단체손님 묶기 등) 5초 뒤 신호 한 번 — 묶인 테이블(groupId)을 서버 기록에
    for (const ev of ["update", "add", "clear"] as const) posPluginSdk.table.on(ev, () => tableChanged());
  } catch (e) {
    post("hello", { stage: "error", reason: "table-events", errors: [`table.on: ${errText(e)}`] }).catch(() => undefined);
  }
  await hello("start");
  setInterval(() => hello("timer"), HELLO_EVERY_MS);
  setInterval(() => {
    if (state.approved) recheck().catch(() => undefined);
  }, RECHECK_MS);
  setInterval(() => tableChanged(), 60 * 1000); // 115차: 테이블 이벤트를 놓쳐도 묶음을 1분마다 다시 봄
  setTimeout(() => recheck().catch(() => undefined), 15 * 1000); // 켜진 뒤 놓친 결제·취소 신호 다시 확인(주문은 안 바꿈)
  loop();
}

main();

'use strict';
// Firebase Cloud Functions 진입점. Hosting이 "/api/**" 요청을 이 함수(api)로 넘겨 준다. (firebase.json)
// 매장 로그인(/api/auth/*, 47차)과 BGG 조회(/api/bgg/*), 룰 설명 영상(/api/video/*, Cloudflare R2)을 처리한다.
// 배포 전에 BGG 비밀값 3개를 등록해야 한다 — 고도리 폴더의 "BGG 비밀값 등록.ps1" 참고.
//   BGG_APPS_SCRIPT_URL : BGG 중계용 Google Apps Script 주소 (월정액권 앱과 같은 것)
//   BGG_RELAY_SECRET    : 그 중계의 비밀키
//   BGG_APP_TOKEN       : BGG API 토큰 (중계를 못 쓸 때 직접 호출용)
// AI 게임 추천은 비밀값 1개가 더 필요하다 — "AI 비밀값 등록.ps1" 참고.
//   ANTHROPIC_API_KEY   : Claude API 키. 비어 있으면 AI 없이 규칙으로만 추천한다.
const { onRequest } = require('firebase-functions/https');
const { onSchedule } = require('firebase-functions/scheduler');
const { onDocumentWritten } = require('firebase-functions/firestore');
const { defineSecret } = require('firebase-functions/params');

const BGG_APP_TOKEN = defineSecret('BGG_APP_TOKEN');
const BGG_RELAY_SECRET = defineSecret('BGG_RELAY_SECRET');
const BGG_APPS_SCRIPT_URL = defineSecret('BGG_APPS_SCRIPT_URL');
// AI 게임 추천(ai, dailyPicks 함수) 사용 여부. 지금은 꺼 둠 — 코드는 남겨 두고 배포만 안 함.
// 다시 켜려면 true로 바꾸고, firebase.json에 "/api/ai/**" → ai 경로를 "/api/**" 앞에 되살리고,
// 앱의 kAiRecommendEnabled(lib/models/home_layout.dart)도 true로.
// 꺼 두면 ANTHROPIC_API_KEY 비밀값도 선언하지 않음 (선언만 있어도 배포할 때 키를 물어봄)
const AI_ENABLED = false;
// 159차: 게임 '자세한 설명' AI 요약(관리자 웹 보드게임 관리 → src/game-info.js)은 api 함수가 같은 Claude 키를 씀.
// 켜 두면 배포할 때 ANTHROPIC_API_KEY 비밀값이 있어야 함 — 없으면 "AI 비밀값 등록.ps1"을 먼저 실행.
// 끄면(false) 영어 이름 채우기·설명 번역은 그대로 되고, AI 요약만 '연결 안 됨'으로 건너뜀.
const SUMMARY_AI_ENABLED = true;
// 162차: 손님 패드 번역도 Claude로 (Max 플랜 월 API 크레딧). Claude가 실패하거나 크레딧이 떨어지면 구글 번역으로 자동.
// 엔진 표시(TRANSLATE_ENGINE)를 바꾸면 예전 번역이 모두 한 번 다시 번역됨 (관리자 웹 로그인·저장 때 /api/translate/sync)
const CLAUDE_TRANSLATE = SUMMARY_AI_ENABLED;
// 164차: claude1 때는 키 헤더 문제(401)로 실제로는 구글 번역이 들어갔음 → claude2로 올려 한 번 더 Claude로
const TRANSLATE_ENGINE = CLAUDE_TRANSLATE ? 'claude2' : '';
const GAME_INFO_MODEL = 'claude-opus-5-5'; // 게임 설명 묶음(4개 언어) — 가장 좋은 글
const TRANSLATE_MODEL = 'claude-sonnet-5-5'; // 메뉴·공지 번역 — 빠르고 충분히 좋음 (관리자 웹 요청 60초 안에)
const ANTHROPIC_API_KEY = AI_ENABLED || SUMMARY_AI_ENABLED ? defineSecret('ANTHROPIC_API_KEY') : null;

// ── 룰 설명 영상 저장소 (Cloudflare R2) ──
// 처음엔 꺼 둠(false) → 영상 API가 "아직 연결되지 않았어요"(503)로 답함. 켜는 순서는
// 고도리 폴더의 "R2 룰 영상 연결 방법.txt" 참고:
//   1) Cloudflare에서 R2 버킷·API 토큰 만들기  2) "R2 비밀값 등록.ps1"로 키 2개 등록
//   3) 아래 R2_ACCOUNT_ID에 계정 ID 넣고 R2_ENABLED = true  4) 배포.bat 4번(서버 함수 배포)
// 비밀값(R2_ACCESS_KEY_ID, R2_SECRET_ACCESS_KEY)은 선언만 있어도 배포할 때 값이 있어야 해서 스위치로 켜고 끔.
// 계정 ID·버킷 이름은 비밀이 아님(임시 주소에도 들어감).
const R2_ENABLED = true;
const R2_ACCOUNT_ID = '32fc10eaf11157e570fe820dd557c5af'; // Cloudflare 대시보드 → R2 → 오른쪽 "Account ID" (32자리 영문·숫자)
const R2_BUCKET = 'godori-rule-videos';
const R2_ACCESS_KEY_ID = R2_ENABLED ? defineSecret('R2_ACCESS_KEY_ID') : null;
const R2_SECRET_ACCESS_KEY = R2_ENABLED ? defineSecret('R2_SECRET_ACCESS_KEY') : null;

// ── 토스 POS 연동 (64차, 토스플레이스 Open API) ──
// 키가 없어도 '가짜 포스'(운영자 페이지에서 매장을 가짜로 연결)로 개발·시연할 수 있음.
// 진짜로 켜는 순서는 고도리 폴더의 "토스 POS 연결 방법.txt":
//   1) 토스플레이스 개발자센터에서 앱(API)·키·웹훅 만들기  2) "토스 비밀값 등록.ps1"로 3개 등록
//   3) 아래 TOSS_ENABLED = true  4) 배포.bat 4번
// 비밀값은 선언만 있어도 배포할 때 값이 있어야 해서 R2처럼 스위치로 켜고 끔.
const TOSS_ENABLED = true; // 68차: 토스플레이스 키·웹훅 비밀값 등록 끝 (11-06)
const TOSS_ACCESS_KEY = TOSS_ENABLED ? defineSecret('TOSS_ACCESS_KEY') : null;
const TOSS_SECRET_KEY = TOSS_ENABLED ? defineSecret('TOSS_SECRET_KEY') : null;
const TOSS_WEBHOOK_SECRET = TOSS_ENABLED ? defineSecret('TOSS_WEBHOOK_SECRET') : null;

// ── 자동 번역 (83차, Google Cloud Translation 기본 v2) ──
// 메뉴·공지·이벤트 글을 영어·중국어·일본어로 (src/translate.js). 비밀값 없이 함수 서비스 계정 권한으로 부름.
// 켜기 전에 Google Cloud 콘솔에서 'Cloud Translation API'를 사용 설정해야 함(꺼져 있으면 관리자 웹 저장은 되고 번역만 실패).
// 월 50만 자 무료. ★서비스가 커지면 Claude 번역으로 바꿀 후보 (프로젝트 문서 claude/고도리-서비스-커지면-바꿀-것.md)
const TRANSLATE_ENABLED = true;

// ── 월 정액권 앱 게임 연동 (149차, src/p6-sync.js) ──
// 관리자 웹 [정액권 앱과 맞추기] 버튼은 비밀값 없이 됨. 정액권 앱 서버가 보내는 '게임 바뀜' 신호(/api/p6/hook)는
// 두 앱이 나눠 가진 비밀값으로 서명 확인 — 고도리 폴더 "정액권 앱 연동 비밀값 등록.ps1"로 P6_HOOK_SECRET 을 먼저 등록해야 배포됨.
const P6_HOOK_ENABLED = true;
const P6_HOOK_SECRET = P6_HOOK_ENABLED ? defineSecret('P6_HOOK_SECRET') : null;

const REGION = 'asia-northeast3'; // 서울

let db = null;
function getDb() {
  if (db) return db;
  const { initializeApp, getApps } = require('firebase-admin/app');
  const { getFirestore } = require('firebase-admin/firestore');
  if (!getApps().length) initializeApp();
  db = getFirestore();
  return db;
}

function getAdminAuth() {
  getDb(); // 앱 초기화
  const { getAuth } = require('firebase-admin/auth');
  return getAuth();
}

let handle = null;
function getHandle() {
  if (handle) return handle;
  const { createBggClient } = require('./src/bgg-client');
  const { createHandler } = require('./src/app');
  const { createFirestoreAttempts } = require('./src/attempts');
  const { createVideoApi } = require('./src/video');
  const { createR2Storage } = require('./src/r2');
  const { createFirestoreStores } = require('./src/stores');
  const { createFirestoreOps, createMonitoring } = require('./src/ops');
  const { createTossClient } = require('./src/toss');
  const { createTossRoutes } = require('./src/toss-routes');
  const { createFirestoreTossData } = require('./src/toss-data');
  const { createPcposRoutes } = require('./src/pcpos-routes');
  const { createFirestorePcposData } = require('./src/pcpos-data');
  const { createFirestoreInsights, createInsightRoutes } = require('./src/insights');
  const { createTranslateRoutes, createGoogleTranslator, createFirestoreTranslateData } = require('./src/translate');
  const { createOrderRoutes, createFirestoreOrders } = require('./src/orders');
  const { createP6SyncRoutes, createFirestoreP6Data, p6Fetcher } = require('./src/p6-sync');
  const { createGameInfoRoutes, createFirestoreGameInfoData } = require('./src/game-info');
  const { createPopularRoutes, createFirestorePopular } = require('./src/popular');
  const { createGuestRoutes, createFirestoreGuest } = require('./src/guest-catalog');
  const { createGuestOrderRoutes, createFirestoreGuestOrder } = require('./src/guest');
  const { createSuggestionRoutes, createFirestoreSuggestions } = require('./src/suggestions'); // 221차: 건의함
  const { createOwnerPushRoutes, createFirestoreOwnerPush, createFcmPush } = require('./src/owner-push'); // 233차: 사장님 폰 알림·주차 답
  const { createStockLiveRoutes, createFirestoreStockLive } = require('./src/stock-live'); // 239차: 재고 지금 수량·부족 신고

  const db = getDb();
  // 233·239차: 사장님 폰 알림 — 주차 답(ownerPush)과 재고 알림(stockLive)이 같이 씀
  const ownerPushRoutes = createOwnerPushRoutes({
    data: createFirestoreOwnerPush(db),
    push: createFcmPush(),
    httpError: (status, code, message) => Object.assign(new Error(message), { status, code }),
  });
  const storesData = createFirestoreStores(db);
  // 338차: AI 크레딧 계량 — Claude·번역 호출을 한 곳에서 세고, 매장별 스위치(features.aiGameInfo·aiTranslate·googleTranslate)·월 한도로 막음 (src/credits.js)
  const { createCreditMeter, createFirestoreCredits, meterTranslator } = require('./src/credits');
  const creditMeter = createCreditMeter({
    data: createFirestoreCredits(db),
    getFeatures: async (s) => ((await storesData.getAccount(s)) || {}).features || null,
  });
  // 239·292차: 재고 지금 수량·부족 신고 + 패드 주문 자동 차감(주문 라우트도 같이 씀)
  const stockLiveRoutes = createStockLiveRoutes({
    data: createFirestoreStockLive(db),
    notify: (storeId, msg) => ownerPushRoutes.notifyOwner(storeId, msg),
    features: async (s) => ((await storesData.getAccount(s)) || {}).features || null,
    httpError: (status, code, message) => Object.assign(new Error(message), { status, code }),
  });
  const url = (BGG_APPS_SCRIPT_URL.value() || '').trim();
  const secret = (BGG_RELAY_SECRET.value() || '').trim();

  const bggClient = createBggClient({
    token: (BGG_APP_TOKEN.value() || '').trim(),
    relay: url && secret ? { resolve: async () => ({ url, secret, transport: 'appsscript' }) } : undefined,
  });
  const googleTranslator = () => (TRANSLATE_ENABLED
    ? meterTranslator({ // 338차: 구글 번역도 글자 수로 크레딧에 셈
        meter: creditMeter,
        feature: 'googleTranslate', // 341차: Claude 번역(aiTranslate)과 따로 셈·막음
        translate: createGoogleTranslator({
          getAccessToken: async () => {
            const { applicationDefault } = require('firebase-admin/app');
            return (await applicationDefault().getAccessToken()).access_token;
          },
        }),
      })
    : null);
  // 162차: Claude 번역(실패하면 구글). 키가 없으면 구글만
  const { createClaudeTranslator } = require('./src/translate');
  const trLlm = CLAUDE_TRANSLATE ? makeLlm({ model: TRANSLATE_MODEL, maxTokens: 4000, timeoutMs: 45000, meter: creditMeter, feature: 'aiTranslate' }) : null;
  const bestTranslator = () => (trLlm ? createClaudeTranslator({ llm: trLlm, fallback: googleTranslator() }) : googleTranslator());

  // 167차: 정액권 앱 연동(p6sync)도 같이 쓰려고 밖으로 꺼냄
  const translateRoutes = createTranslateRoutes({
    data: createFirestoreTranslateData(db),
    translator: TRANSLATE_ENABLED ? bestTranslator() : null, // 162차: Claude(실패하면 구글)
    engine: TRANSLATE_ENGINE,
    httpError: (status, code, message) => Object.assign(new Error(message), { status, code }),
  });

  // 329차: 손님 폰 주문 — 토스 정산(onSettled)이 세션을 닫으려고 먼저 자리만 잡고 아래에서 만듦
  let guestOrderApi = null;
  let pcposRoutes = null; // 392차: PC 포스 연동 — 아래 토스 다음에 만듦(토스 연결 막기가 이걸 부름)
  // 토스 POS 연동 (64차) — 204차: orders(주문 만들기)에서도 sendOrder를 쓰려고 밖으로 꺼냄
  const tossRoutes = createTossRoutes({
    data: createFirestoreTossData(db),
    stores: storesData,
    live: TOSS_ENABLED
      ? createTossClient({ accessKey: TOSS_ACCESS_KEY.value().trim(), secretKey: TOSS_SECRET_KEY.value().trim() })
      : null,
    webhookSecret: TOSS_ENABLED ? TOSS_WEBHOOK_SECRET.value().trim() : '',
    blockLink: (storeId) => (pcposRoutes ? pcposRoutes.blockToss(storeId) : null), // 392차: PC 포스가 켜진 매장엔 토스를 안 붙임
    httpError: (status, code, message) => Object.assign(new Error(message), { status, code }),
    // 313차: 포스 주문 줄 신호 → 재고 차감·취소 복구
    onPosLines: (storeId, menuMap, body) => stockLiveRoutes.applyPosLines(storeId, menuMap, body),
    // 329차: 정산된 주문이 손님 폰 주문(origin 'guest')일 때만 그 테이블 세션을 닫음 — 패드 매장은 읽기·쓰기 0(주문 문서는 이미 읽은 것)
    onSettled: (storeId, room, order) => (guestOrderApi && order && order.origin === 'guest' ? guestOrderApi.closeTable(storeId, room) : null),
  });
  const httpErr = (status, code, message) => Object.assign(new Error(message), { status, code });
  // 392차: PC 포스 연동 (src/pcpos-routes.js) — 주문·방 상태 저장소는 토스와 같은 것을 씀. 스위치(features.pcPos)가 꺼진 매장은 아무것도 안 함
  pcposRoutes = createPcposRoutes({
    data: createFirestorePcposData(db),
    tossData: createFirestoreTossData(db),
    stores: storesData,
    httpError: httpErr,
    onSettled: (storeId, room, order) => (guestOrderApi && order && order.origin === 'guest' ? guestOrderApi.closeTable(storeId, room) : null),
  });
  // 주문 보내기: pcPos 켠 매장은 PC 포스로, 아니면 예전 그대로(토스)
  const sendToPos = (user, orderId) => pcposRoutes.sendOrder(user, orderId, () => tossRoutes.sendOrder(user, orderId));
  const insightApi = createInsightRoutes({
    data: createFirestoreInsights(db),
    stores: storesData,
    httpError: (status, code, message) => Object.assign(new Error(message), { status, code }),
  });
  // 손님 폰 게임 목록·메뉴 스냅샷 (327·334차) — 손님 폰 주문(guestOrderApi)이 메뉴 새로 받기에 같이 씀
  const guestApi = createGuestRoutes({
    data: createFirestoreGuest(db, () => {
      const { getStorage } = require('firebase-admin/storage');
      return getStorage().bucket();
    }),
    getAccount: (storeId) => storesData.getAccount(storeId),
    httpError: (status, code, message) => Object.assign(new Error(message), { status, code }),
  });
  // 룰 영상 (R2) — 관리자 웹·패드 API와 손님 폰 영상 재생이 같이 씀 (336차: 아래 handle에서 위로 옮김)
  const videoApi = createVideoApi({
    storage: R2_ENABLED
      ? createR2Storage({
          accountId: R2_ACCOUNT_ID,
          bucket: R2_BUCKET,
          accessKeyId: R2_ACCESS_KEY_ID.value(),
          secretAccessKey: R2_SECRET_ACCESS_KEY.value(),
        })
      : null,
    games: createGameStore(db),
    shared: createSharedVideos(db),
    intros: createIntroVideos(db),
    stats: createVideoStats(db),
    // 157차: 목차 제목 번역 (자동 번역과 같은 Google 번역, 바뀐 제목만 — 목차 하나에 보통 100자 안팎)
    translator: TRANSLATE_ENABLED ? bestTranslator() : null, // 162차: Claude(실패하면 구글)
  });
  guestOrderApi = createGuestOrderRoutes({
    menuApi: guestApi, // 334차
    videoApi, // 336차: 손님 폰 룰 영상 재생 주소
    data: createFirestoreGuestOrder(db),
    orderData: createFirestoreOrders(db),
    // 334차: 손님 토큰은 세션 번호(g1.매장.세션) — 커스텀 토큰을 안 만듦
    // 수락(또는 첫 주문 수락 뒤 자동 접수) 때만 포스 전송·재고 차감 — 패드 주문과 같은 함수
    afterCreate: sendToPos,
    onCreated: (storeId, orderId, doc, menus) => stockLiveRoutes.deductOrder(storeId, orderId, doc, menus),
    // 332차: 접수된 손님 폰 주문을 매출 통계에 셈(패드 주문은 패드가 /api/stats/order를 부름) — 한 주문 한 번만
    onAccepted: (storeId, orderId) => insightApi.countServerOrder(storeId, orderId),
    httpError: httpErr,
  });

  handle = createHandler({
    bgg: bggClient,
    // 159차: 게임 영어 이름·자세한 설명(AI 요약)·설명 번역 — 관리자 웹 보드게임 관리
    gameInfo: createGameInfoRoutes({
      data: createFirestoreGameInfoData(db),
      bgg: bggClient,
      llm: SUMMARY_AI_ENABLED ? makeLlm({ model: GAME_INFO_MODEL, maxTokens: 3000, timeoutMs: 50000, meter: creditMeter, feature: 'aiGameInfo' }) : null,
      translator: bestTranslator(),
      httpError: (status, code, message) => Object.assign(new Error(message), { status, code }),
    }),
    // 매장 계정 (stores/{매장}/private/account — 서버만 읽음, 보안 규칙이 앱의 읽기를 막음)
    stores: storesData,
    // 토스 POS 연동 (64차): 키가 없으면 가짜 포스만 (204차: 주문 만들기에서도 쓰려고 밖에서 만듦)
    toss: tossRoutes,
    pcpos: pcposRoutes, // 392차: PC 포스 연동(/api/pcpos/*·/api/ops/pcpos/*)
    // 377차: 방 입실·인원 추가·퇴실 + 시간 요금 — 포스 연동(플러그인) 매장은 퇴실 때 그 방 포스 테이블에 시간 요금 줄
    stay: (() => {
      const { createStayRoutes, createFirestoreStayData } = require('./src/stay-routes');
      const { FieldValue } = require('firebase-admin/firestore');
      return createStayRoutes({
        data: createFirestoreStayData(db, { FieldValue }),
        toss: tossRoutes,
        httpError: (status, code, message) => Object.assign(new Error(message), { status, code }),
      });
    })(),
    // 매장 통계 (65차): 패드 주문·게임 상세 조회를 stores/{매장}/statsDaily 에 셈 → 운영자 페이지 '매장 통계'
    //   332차: 손님 폰 주문도 세려고 위(insightApi)에서 만든 것을 같이 씀
    insights: insightApi,
    // 건의함 (221차): 관리자 웹 '건의함' → 운영자 페이지 '건의함'
    suggestions: createSuggestionRoutes({
      data: createFirestoreSuggestions(db),
      httpError: (status, code, message) => Object.assign(new Error(message), { status, code }),
    }),
    // 사장님 휴대폰 알림 + 주차 답하기 (233차): 매장용 패드 답 → 사장님으로 로그인한 폰 앱에만 FCM 알림
    ownerPush: ownerPushRoutes,
    // 재고 지금 수량·부족 신고 (239차): 적정 재고 아래로 떨어지면·직접 신고하면 사장님 폰 알림(ownerPushRoutes.notifyOwner)
    stockLive: stockLiveRoutes,
    // 손님 폰 주문 (329차): 입장·주문·수락·QR 키 (src/guest.js)
    guestOrder: guestOrderApi,
    // 손님 폰 게임 목록 (327차): 스냅샷 JSON을 Storage에 만들고 meta·catalog로 내보냄 (src/guest-catalog.js)
    guest: guestApi,
    // 인기 보드게임 순위 (197차): 관리자 웹 [지금 다시 계산] — 평소엔 아래 popularRanks가 매시간
    popular: createPopularRoutes({
      data: createFirestorePopular(db),
      httpError: (status, code, message) => Object.assign(new Error(message), { status, code }),
    }),
    // 손님 패드 주문 (147차): 가격·이름을 서버가 메뉴 문서로 계산해서 stores/{매장}/orders 에 씀
    orders: createOrderRoutes({
      data: createFirestoreOrders(db),
      // 204차: 주문을 만든 바로 뒤 서버가 포스로 보냄(토스 연동 매장만 — 아니면 TOSS_OFF로 조용히 넘어감)
      afterCreate: sendToPos,
      // 292차: 주문을 만든 뒤 연결된 재고 자동 차감(매장이 켠 경우만 — src/stock-live.js)
      onCreated: (storeId, orderId, doc, menus) => stockLiveRoutes.deductOrder(storeId, orderId, doc, menus),
      httpError: (status, code, message) => Object.assign(new Error(message), { status, code }),
    }),
    // 월 정액권 앱 게임 맞추기 (149차): 관리자 웹 버튼 /api/p6/sync + 정액권 앱 신호 /api/p6/hook
    // 167차: 새 장르가 생기면 바로 자동 번역 (예전엔 관리자 웹 로그인·저장 때까지 손님 패드 장르가 한국어로 남았음)
    p6sync: createP6SyncRoutes({
      onGenresAdded: (storeId) => translateRoutes.syncStore(storeId),
      data: createFirestoreP6Data(db, () => {
        const { getStorage } = require('firebase-admin/storage');
        return getStorage().bucket();
      }),
      fetcher: p6Fetcher,
      stores: storesData,
      hookSecret: P6_HOOK_ENABLED ? (P6_HOOK_SECRET.value() || '').trim() : '',
      httpError: (status, code, message) => Object.assign(new Error(message), { status, code }),
    }),
    // 자동 번역 (83차): 관리자 웹이 저장한 뒤 /api/translate/sync
    translate: translateRoutes,
    // 운영자 페이지 (48차): _ops/account, 프로젝트 전체 사용량(Cloud Monitoring)
    ops: createFirestoreOps(db),
    monitoring: createMonitoring({
      projectId: process.env.GCLOUD_PROJECT || process.env.GCP_PROJECT || 'platform6-boardpad',
      getAccessToken: async () => {
        const { applicationDefault } = require('firebase-admin/app');
        return (await applicationDefault().getAccessToken()).access_token;
      },
    }),
    // 정지·거절한 매장: 패드(pad.<매장>.1~30)·관리자 로그인의 갱신 토큰 취소 (없는 사용자는 건너뜀)
    //   120차: 비밀번호를 바꿀 때는 only = { pads, adminPad, adminWeb } 로 고른 것만
    revokeStoreTokens: async (storeId, only = { pads: true, adminPad: true, adminWeb: true }) => {
      const auth = getAdminAuth();
      const uids = [];
      if (only.adminWeb) uids.push(`admin-web.${storeId}`, `stock-owner.${storeId}`); // 148차: 재고 앱 사장님 로그인(관리자 웹 비밀번호)
      if (only.adminPad) uids.push(`admin-pad.${storeId}`);
      if (only.pads) for (let i = 1; i <= 30; i++) uids.push(`pad.${storeId}.${i}`);
      if (only.pads) uids.push(`stock.${storeId}`); // 148차: 재고 앱 직원 로그인(패드 비밀번호)
      if (Array.isArray(only.staffIds)) for (const id of only.staffIds) uids.push(`stock-staff.${storeId}.${id}`); // 247차: 직원 개인 아이디
      await Promise.all(uids.map((uid) => auth.revokeRefreshTokens(uid).catch(() => {})));
    },
    // 132차: 매장을 통째로 지울 때 파일도 — Firebase Storage stores/{매장}/ 아래 사진 전부 + 그 매장 룰 영상(R2)
    //   R2는 목록 기능이 없어서 게임 문서에 적혀 있던 키만 지움. 공용 보관함(_shared) 영상은 건드리지 않음
    deleteStoreFiles: async (storeId, r2Keys = []) => {
      getDb();
      const { getStorage } = require('firebase-admin/storage');
      const bucket = getStorage().bucket();
      const [files] = await bucket.getFiles({ prefix: `stores/${storeId}/` });
      let storage = 0;
      for (const f of files) {
        await f.delete().then(() => { storage++; }, (e) => console.warn('[운영] 사진 지우기 실패', f.name, e && e.message));
      }
      let r2 = 0;
      const mine = r2Keys.filter((k) => typeof k === 'string' && k.startsWith(`rule-videos/${storeId}/`));
      if (R2_ENABLED && mine.length) {
        const r2s = createR2Storage({
          accountId: R2_ACCOUNT_ID,
          bucket: R2_BUCKET,
          accessKeyId: R2_ACCESS_KEY_ID.value(),
          secretAccessKey: R2_SECRET_ACCESS_KEY.value(),
        });
        for (const k of mine) {
          await r2s.remove(k).then(() => { r2++; }, (e) => console.warn('[운영] 영상 지우기 실패', k, e && e.message));
        }
      }
      return { storage, r2 };
    },
    // 예전(매장 1곳) 관리자 비밀번호 — '매장 데이터 옮기기'를 할 때만 확인용으로 읽음
    getLegacySecrets: async () => {
      const doc = await db.collection('settings').doc('adminPin').get();
      const d = doc.data() || {};
      return { pin: String(d.pin || ''), webPassword: String(d.webPassword || '') };
    },
    verifyIdToken: (idToken) => getAdminAuth().verifyIdToken(idToken),
    // 고정 사용자 ID로 로그인: 패드 pad.<매장>.<방>, 관리자 admin-pad.<매장> / admin-web.<매장>
    // 토큰에 붙는 표시(store, pad, room, admin)가 보안 규칙의 근거. 토큰이 갱신돼도 그대로 남음
    // (토큰 발급에는 함수 서비스 계정에 "서비스 계정 토큰 생성자" 권한이 필요 — 32차에 설정함)
    createToken: (uid, claims) => getAdminAuth().createCustomToken(uid, claims),
    attempts: createFirestoreAttempts(db),
    video: videoApi, // 336차: 위에서 만든 것을 손님 폰 주문(guestOrderApi)도 같이 씀
    credits: creditMeter, // 338차: 운영자 페이지 AI 크레딧(월 한도·사용량)
  });
  return handle;
}

// 게임 문서의 룰 영상 칸 (stores/{매장}/games/{id}.ruleVideo.q1080 / q720)
function createGameStore(db) {
  const { FieldValue, FieldPath } = require('firebase-admin/firestore');
  const game = (storeId, gameId) => db.collection('stores').doc(storeId).collection('games').doc(gameId);
  return {
    async get(storeId, gameId) {
      const doc = await game(storeId, gameId).get();
      return doc.exists ? doc.data() : null;
    },
    // 93차: 영상이 있는 게임 (운영자 '매장 영상을 공용으로 옮기기' — 가끔 한 번이라 전체를 읽음)
    async listWithVideo(storeId) {
      const snap = await db.collection('stores').doc(storeId).collection('games').get();
      return snap.docs
        .map((d) => ({ id: d.id, ...d.data() }))
        .filter((g) => g.ruleVideo && (g.ruleVideo.q1080 || g.ruleVideo.q720));
    },
    // 349차: 매장 게임 전체 (운영자 '매장별 영상 현황' [확인하기]를 누를 때만 — 게임 수만큼 읽기)
    async listAll(storeId) {
      const snap = await db.collection('stores').doc(storeId).collection('games').get();
      return snap.docs.map((d) => {
        const g = d.data();
        return { id: d.id, title: g.title, bggName: g.bggName, titleEn: g.titleEn, geekId: g.geekId, isAvailable: g.isAvailable,
          ruleVideo: g.ruleVideo && (g.ruleVideo.q1080 || g.ruleVideo.q720) ? g.ruleVideo : null, ruleVideoUrl: g.ruleVideoUrl };
      });
    },
    async setRuleVideo(storeId, gameId, field, info) {
      // 패드 게임 목록에 바로 반영하려면 관리자 웹의 '손님 앱 새로고침' (영상마다 자동으로 하면 패드 읽기 비용이 커짐)
      await game(storeId, gameId).update(new FieldPath('ruleVideo', field), info == null ? FieldValue.delete() : info);
    },
  };
}

// 92차 공용 룰 영상 기록: shared/ruleVideos { videos: { <BGG 번호>: { title, q1080, q720, updatedAt } }, updatedAt }
// 서버만 씀. 앱(패드·관리자 웹)은 firestore.rules로 읽기만 — 패드 게임 목록(game_catalog.dart)이 하루 1번 같이 읽음
// 재생 때마다 읽지 않게 1분 기억 (운영자가 바꾸면 그 인스턴스는 바로 비움)
function createSharedVideos(db) {
  const { FieldValue } = require('firebase-admin/firestore');
  const { syncAliasCopies } = require('./src/video');
  const ref = db.collection('shared').doc('ruleVideos');
  let cache = null;
  let cacheAt = 0;
  async function all() {
    if (cache && Date.now() - cacheAt < 60 * 1000) return cache;
    const doc = await ref.get();
    cache = (doc.exists && doc.get('videos')) || {};
    cacheAt = Date.now();
    return cache;
  }
  return {
    async get(bggId) {
      const v = (await all())[bggId];
      return v ? { ...v } : null;
    },
    async set(bggId, field, info, title) {
      await db.runTransaction(async (tx) => {
        const doc = await tx.get(ref);
        const videos = { ...((doc.exists && doc.get('videos')) || {}) };
        const e = { ...(videos[bggId] || { title: '' }) };
        if (title) e.title = title;
        if (info == null) delete e[field];
        else e[field] = info;
        if (!e.q1080 && !e.q720) delete videos[bggId];
        else videos[bggId] = { ...e, updatedAt: new Date() };
        syncAliasCopies(videos); // 348차: 연결된 BGG 번호의 사본도 같이 (같은 문서·같은 쓰기 1번)
        tx.set(ref, { videos, updatedAt: FieldValue.serverTimestamp() });
      });
      cache = null;
    },
    // 348차: aliasId(다른 판 BGG 번호)가 primaryId의 영상을 같이 쓰게 함. primaryId가 null이면 연결 풀기
    async setAlias(aliasId, primaryId) {
      await db.runTransaction(async (tx) => {
        const doc = await tx.get(ref);
        const videos = { ...((doc.exists && doc.get('videos')) || {}) };
        if (primaryId == null) {
          if (!(videos[aliasId] && videos[aliasId].aliasOf)) return;
          delete videos[aliasId];
        } else {
          const m = videos[primaryId];
          if (!m || m.aliasOf || (!m.q1080 && !m.q720)) throw new Error('원래 영상이 없어요');
          const cur = videos[aliasId];
          if (cur && !cur.aliasOf) throw new Error('이미 따로 올린 영상이 있어요');
          videos[aliasId] = { ...m, aliasOf: primaryId };
        }
        tx.set(ref, { videos, updatedAt: FieldValue.serverTimestamp() });
      });
      cache = null;
    },
    async list() {
      cache = null;
      return all();
    },
  };
}

// 146차 매장 인트로 영상 기록: _ops/introVideos { videos: { <매장>: { key, sizeBytes, width, height, durationSec, uploadedAt } } }
// _ops는 서버만 읽고 씀(firestore.rules). 재생 때마다 읽지 않게 1분 기억 (운영자가 바꾸면 그 인스턴스는 바로 비움)
function createIntroVideos(db) {
  const { FieldValue } = require('firebase-admin/firestore');
  const ref = db.collection('_ops').doc('introVideos');
  let cache = null;
  let cacheAt = 0;
  async function all() {
    if (cache && Date.now() - cacheAt < 60 * 1000) return cache;
    const doc = await ref.get();
    cache = (doc.exists && doc.get('videos')) || {};
    cacheAt = Date.now();
    return cache;
  }
  return {
    async get(storeId) {
      const v = (await all())[storeId];
      return v ? { ...v } : null;
    },
    async set(storeId, info) {
      await db.runTransaction(async (tx) => {
        const doc = await tx.get(ref);
        const videos = { ...((doc.exists && doc.get('videos')) || {}) };
        if (info == null) delete videos[storeId];
        else videos[storeId] = info;
        tx.set(ref, { videos, updatedAt: FieldValue.serverTimestamp() });
      });
      cache = null;
    },
    async list() {
      cache = null;
      return all();
    },
  };
}

// 재생 통계 (서버만 씀, 관리자만 읽음 — firestore.rules)
//   stores/{매장}/usageDaily/{날짜}  videoPlays·videoBytesEst (48차, 운영자 이용 통계) · private/usage r2Bytes·r2Files
//   stores/{매장}/videoStats/{gameId}          { gameId, title, plays, lastPlayedAt }
//   stores/{매장}/videoStatsDaily/{YYYY-MM-DD} { date, plays, games: { <gameId>: 횟수 } }   한국 날짜 기준
function createVideoStats(db) {
  const { FieldValue } = require('firebase-admin/firestore');
  return {
    async recordPlay(storeId, gameId, title, bytesEst = 0) {
      const date = seoulDateKey();
      const store = db.collection('stores').doc(storeId);
      const batch = db.batch();
      batch.set(
        store.collection('usageDaily').doc(date),
        { date, videoPlays: FieldValue.increment(1), videoBytesEst: FieldValue.increment(Math.round(bytesEst) || 0) },
        { merge: true }
      );
      batch.set(
        store.collection('videoStats').doc(gameId),
        { gameId, title, plays: FieldValue.increment(1), lastPlayedAt: FieldValue.serverTimestamp() },
        { merge: true }
      );
      batch.set(
        store.collection('videoStatsDaily').doc(date),
        { date, plays: FieldValue.increment(1), games: { [gameId]: FieldValue.increment(1) } },
        { merge: true }
      );
      await batch.commit();
    },
    // 올리기: 하루 기록(올린 수·용량) + 매장 R2 저장 용량 (바꾼 거면 예전 파일 크기만큼 뺌)
    async recordUpload(storeId, bytes, oldBytes) {
      const date = seoulDateKey();
      const store = db.collection('stores').doc(storeId);
      const batch = db.batch();
      batch.set(store.collection('usageDaily').doc(date),
        { date, videoUploads: FieldValue.increment(1), videoUploadBytes: FieldValue.increment(bytes) }, { merge: true });
      batch.set(store.collection('private').doc('usage'),
        { r2Bytes: FieldValue.increment(bytes - (oldBytes || 0)), r2Files: FieldValue.increment(oldBytes == null ? 1 : 0) }, { merge: true });
      await batch.commit();
    },
    async recordRemove(storeId, bytes) {
      await db.collection('stores').doc(storeId).collection('private').doc('usage')
        .set({ r2Bytes: FieldValue.increment(-bytes), r2Files: FieldValue.increment(-1) }, { merge: true });
    },
  };
}

// Express 스타일 요청을 우리 핸들러 형식으로 바꿔 부르고 응답을 돌려줌
async function serve(handler, req, res) {
  const headers = {};
  for (const [k, v] of Object.entries(req.headers || {})) headers[k.toLowerCase()] = Array.isArray(v) ? v[0] : v;
  const out = await handler({
    method: req.method,
    path: req.path,
    query: req.query || {},
    headers,
    body: req.body,
    rawBody: req.rawBody, // 토스 웹훅 서명 확인용 원본 본문 (64차)
  });
  res.status(out.status);
  for (const [k, v] of Object.entries(out.headers || {})) res.set(k, v);
  if (out.body == null) res.end();
  else res.json(out.body);
}

exports.api = onRequest(
  {
    region: REGION,
    secrets: [
      BGG_APP_TOKEN, BGG_RELAY_SECRET, BGG_APPS_SCRIPT_URL,
      ...(R2_ENABLED ? [R2_ACCESS_KEY_ID, R2_SECRET_ACCESS_KEY] : []),
      ...(TOSS_ENABLED ? [TOSS_ACCESS_KEY, TOSS_SECRET_KEY, TOSS_WEBHOOK_SECRET] : []),
      ...(P6_HOOK_ENABLED ? [P6_HOOK_SECRET] : []),
      ...(SUMMARY_AI_ENABLED ? [ANTHROPIC_API_KEY] : []), // 159차: 게임 설명 AI 요약
    ],
    maxInstances: 3, // 요청 폭주 시 비용 상한
    timeoutSeconds: 120, // BGG 중계가 느릴 때 재시도까지 기다릴 수 있게
    memory: '256MiB',
  },
  (req, res) => serve(getHandle(), req, res)
);

// ── AI 게임 추천 ──

// 162차: opts { model, maxTokens, timeoutMs } — 게임 설명(Opus)·번역(Sonnet)은 모델·길이를 따로
// 338차: opts.meter·opts.feature가 있으면 호출 직전 스위치·월 한도를 확인하고 직후 토큰을 크레딧으로 셈 (호출에 store를 넘긴 경우만 — src/credits.js meterLlm)
function makeLlm(opts = {}) {
  const { callClaude, DEFAULT_MODEL } = require('./src/ai');
  const apiKey = (ANTHROPIC_API_KEY.value() || '').trim();
  if (!apiKey) return null; // 키가 없으면 규칙 추천만
  const model = (opts.model || process.env.AI_MODEL || DEFAULT_MODEL).trim();
  const call = ({ system, user, onUsage }) => callClaude({
    apiKey, model, system, user, onUsage,
    ...(opts.maxTokens ? { maxTokens: opts.maxTokens } : {}),
    ...(opts.timeoutMs ? { timeoutMs: opts.timeoutMs } : {}),
  });
  if (!opts.meter) return ({ system, user }) => call({ system, user });
  const { meterLlm } = require('./src/credits');
  return meterLlm({ meter: opts.meter, feature: opts.feature, model, call });
}

async function loadAvailableGames() {
  const snap = await getDb().collection('games').where('isAvailable', '==', true).get();
  return new Map(snap.docs.map((d) => [d.id, d.data()]));
}

let aiHandle = null;
function getAiHandle() {
  if (aiHandle) return aiHandle;
  const { createAiHandler } = require('./src/ai');
  aiHandle = createAiHandler({ loadGames: loadAvailableGames, llm: makeLlm() });
  return aiHandle;
}

// 손님 패드의 "우리 테이블 맞춤 추천" (Hosting이 /api/ai/** 를 이 함수로 넘김)
const aiFunction = AI_ENABLED && onRequest(
  {
    region: REGION,
    secrets: [ANTHROPIC_API_KEY],
    maxInstances: 3,
    timeoutSeconds: 60,
    memory: '256MiB',
  },
  (req, res) => serve(getAiHandle(), req, res)
);

function seoulDateKey(date = new Date()) {
  // 한국 시간 기준 날짜 (YYYY-MM-DD)
  return new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Seoul' }).format(date);
}

// 매일 오전 10시(한국 시간)에 "오늘의 추천 게임"을 골라 settings/aiPicks 에 저장
const dailyPicksFunction = AI_ENABLED && onSchedule(
  {
    region: REGION,
    schedule: 'every day 10:00',
    timeZone: 'Asia/Seoul',
    secrets: [ANTHROPIC_API_KEY],
    timeoutSeconds: 120,
    memory: '256MiB',
  },
  async () => {
    const { dailyPicks } = require('./src/ai');
    const db = getDb();

    // 홈 화면 배치의 AI 위젯 설정에서 "추천에서 뺄 게임"을 읽음
    let exclude = [];
    try {
      const layout = (await db.collection('settings').doc('homeLayout').get()).data() || {};
      for (const w of Array.isArray(layout.widgets) ? layout.widgets : []) {
        if (w && w.type === 'aiPick' && w.options && Array.isArray(w.options.exclude)) {
          exclude = exclude.concat(w.options.exclude.map(String));
        }
      }
    } catch (e) {
      console.warn('[오늘의 추천] 배치 읽기 실패', e && e.message);
    }

    const result = await dailyPicks({
      games: await loadAvailableGames(),
      llm: makeLlm(),
      dateKey: seoulDateKey(),
      exclude,
      count: 4,
    });
    const { FieldValue } = require('firebase-admin/firestore');
    await db.collection('settings').doc('aiPicks').set({ ...result, generatedAt: FieldValue.serverTimestamp() });
    console.log(`[오늘의 추천] ${result.date} ${result.source} ${result.picks.map((p) => p.title).join(', ')}`);
  }
);

// 292차: 게임 문서가 바뀌면 syncAt(서버 시각)을 찍고, 지우면 settings/gameDeletes에 적음 → 패드가 바뀐 게임만 받음 (src/game-sync.js)
//   관리자 웹·정액권 동기화·BGG·룰 영상 등 게임을 고치는 곳이 어디든 빠짐없이. 게임 1개 바뀔 때 = 함수 2번(찍기 + 찍은 것 무시) + 쓰기 1번,
//   지울 땐 함수 1번 + 읽기 1(매장 문서) + 쓰기 1. (관리자 '게임 관리' 화면이 열려 있으면 그 리스너도 찍을 때마다 +1 읽기)
//   ★Firestore 트리거는 데이터베이스와 같은 지역이어야 함(데이터베이스가 서울 asia-northeast3라고 봄 — 배포 때 지역 오류가 나면 확인)
exports.gameSyncStamp = onDocumentWritten(
  { region: REGION, document: 'stores/{storeId}/games/{gameId}', memory: '256MiB', maxInstances: 3, retry: false },
  async (event) => {
    const { syncAction } = require('./src/game-sync');
    const { FieldValue, Timestamp } = require('firebase-admin/firestore');
    const before = event.data && event.data.before && event.data.before.exists ? event.data.before.data() : null;
    const after = event.data && event.data.after && event.data.after.exists ? event.data.after.data() : null;
    const action = syncAction(before, after);
    if (!action) return;
    const db = getDb();
    const { storeId, gameId } = event.params;
    if (action === 'stamp') {
      await db.collection('stores').doc(storeId).collection('games').doc(gameId)
        .update({ syncAt: FieldValue.serverTimestamp() })
        .catch((e) => { if (!(e && e.code === 5)) throw e; }); // 그새 지워짐(NOT_FOUND)이면 그만
      return;
    }
    // 지운 게임: 실제로 지운 시각(event.time)으로 적음 — 트리거는 순서가 보장 안 돼서, 다시 만든 게임의 syncAt보다 늦게 적히지 않게.
    //   트랜잭션 없이 한 칸만 합침(매장 통째로 지울 때 수백 개가 몰려도 안 부딪힘). 매장 문서가 없으면(통째로 지우는 중) 안 씀
    const storeRef = db.collection('stores').doc(storeId);
    if (!(await storeRef.get()).exists) return;
    const at = Timestamp.fromDate(new Date(event.time || Date.now()));
    await storeRef.collection('settings').doc('gameDeletes')
      .set({ ids: { [gameId]: at }, updatedAt: FieldValue.serverTimestamp() }, { merge: true });
  }
);

// 392차: 메뉴 문서가 바뀌면(관리자 웹·포스 품절·가져오기 등 어디서든) PC 포스 연동을 켠 매장의 '우편함' 메뉴 번호를 +1 → 포스가 다음 poll에서 메뉴를 새로 받음
//   꺼진 매장은 스위치 확인 1번(5분 기억)만 하고 끝남 — 쓰기 0. 메뉴 1개 바뀔 때 = 함수 1번 (+ 켠 매장은 읽기 0~1·쓰기 1)
exports.pcposMenuStamp = onDocumentWritten(
  { region: REGION, document: 'stores/{storeId}/menus/{menuId}', memory: '256MiB', maxInstances: 3, retry: false },
  async (event) => {
    const { createPcposRoutes } = require('./src/pcpos-routes');
    const { createFirestorePcposData } = require('./src/pcpos-data');
    const { createFirestoreStores } = require('./src/stores');
    const db = getDb();
    if (!pcposStampApi) {
      pcposStampApi = createPcposRoutes({
        data: createFirestorePcposData(db), tossData: null, stores: createFirestoreStores(db),
        httpError: (status, code, message) => Object.assign(new Error(message), { status, code }),
      });
    }
    await pcposStampApi.onMenuWritten(event.params.storeId);
  }
);
let pcposStampApi = null;

// 197차: 인기 보드게임 순위 — 매시간 운영 중인 매장마다 최근 30일 상세 열람·검색·룰 영상 재생으로 계산
//   → stores/{매장}/settings/popularGames (src/popular.js). 매장 하나에 읽기 약 100번 × 하루 24번
exports.popularRanks = onSchedule(
  {
    region: REGION,
    schedule: 'every 60 minutes',
    timeZone: 'Asia/Seoul',
    timeoutSeconds: 300,
    memory: '256MiB',
  },
  async () => {
    const { createFirestorePopular, refreshAllStores } = require('./src/popular');
    const { createFirestoreStores } = require('./src/stores');
    const db = getDb();
    const r = await refreshAllStores({ data: createFirestorePopular(db), stores: createFirestoreStores(db), nowMs: Date.now() });
    console.log(`[인기 순위] 매장 ${r.ok}/${r.stores} (영업 시간 밖 쉼 ${r.skipped})`);
  }
);

// 364차: 오래된 기록 자동 정리 — 매일 05:20(한국, 영업 시간 밖). 패드 주문 14개월 · 재고 기록 14개월 · 업무 기록 6개월 · 직원 호출 3개월
//   품목별 재고 이력(stock_items/*/history)도 14개월. 매장·종류마다 하루 최대 2,000건 지움(남으면 다음 날). 비용: 지우는 문서마다 읽기 1 + 삭제 1 (src/retention.js)
exports.recordRetention = onSchedule(
  {
    region: REGION,
    schedule: 'every day 05:20',
    timeZone: 'Asia/Seoul',
    timeoutSeconds: 540,
    memory: '256MiB',
  },
  async () => {
    const { runRetention, createFirestoreRetention } = require('./src/retention');
    const { Timestamp } = require('firebase-admin/firestore');
    const r = await runRetention({ data: createFirestoreRetention(getDb(), { Timestamp }), nowMs: Date.now(), log: (m) => console.log(m) });
    console.log(`[기록 정리] 매장 ${r.stores} · 지움 ${r.deleted}건 ${JSON.stringify(r.byRule)}`);
    if (r.errors.length) console.error(`[기록 정리] 오류 ${r.errors.length}건: ${r.errors.join(' | ')}`); // 서버 기록에서 알림을 걸 수 있게
  }
);

if (AI_ENABLED) {
  exports.ai = aiFunction;
  exports.dailyPicks = dailyPicksFunction;
}

'use strict';
// 364차: 오래된 기록 자동 정리 — 매일 새벽(한국 시간 05:20) 서버가 매장마다 보관 기간이 지난 기록을 지움 (index.js recordRetention)
//   사용자 결정(2026-12-13): 패드 주문 14개월 · 재고 기록 14개월 · 업무 기록 6개월 · 직원 호출 3개월
//   TTL(문서마다 expireAt) 대신 서버가 날짜로 찾아 지우는 이유: 직원 호출·업무 기록·재고 조사는 패드·폰 앱이 직접 만들어서
//   expireAt을 넣으려면 앱 업데이트·보안 규칙이 같이 바뀌어야 하고, 이미 쌓인 예전 문서엔 적용이 안 됨.
//   비용: 지우는 문서마다 읽기 1 + 삭제 1(평소 하루 수십 건), 매장 목록 읽기(매장 수), 함수 하루 1번.
//   한 번에 너무 많이 지우지 않게 매장·종류마다 하루 최대 MAX_PER_RUN 건 — 남으면 다음 날 이어서.
//   ★매출 통계(statsDaily)·작업 기록은 따로라 주문을 지워도 통계는 그대로. 지우기 전에 필요하면 관리자 웹 CSV로 받아 둠(362차).

const MAX_PER_RUN = 2000;
const BATCH = 400;

// col: 매장 아래 컬렉션 · sub: 있으면 col 문서마다 그 아래 컬렉션(품목별 이력) · field: 날짜 칸 · type: 'ts'(Timestamp) | 'dateKey'('YYYY-MM-DD' 글자) · months: 보관 개월
const RULES = [
  { col: 'orders', field: 'timestamp', type: 'ts', months: 14, label: '패드 주문' }, // 손님 폰 주문(guest)도 같은 컬렉션
  { col: 'staff_calls', field: 'timestamp', type: 'ts', months: 3, label: '직원 호출' },
  { col: 'stockLogs', field: 'at', type: 'ts', months: 14, label: '재고 입출고 기록' },
  { col: 'stockReports', field: 'at', type: 'ts', months: 14, label: '재고 부족 신고' },
  { col: 'expiries', field: 'createdAt', type: 'ts', months: 14, label: '유통기한 기록' },
  { col: 'stock_counts', field: 'startedAt', type: 'ts', months: 14, label: '재고 조사' },
  { col: 'taskLogs', field: 'date', type: 'dateKey', months: 6, label: '업무 기록' },
  // 품목별 재고 이력(stock_items/{품목}/history) — 입출고 기록(stockLogs)과 같은 사건을 품목마다 나눠 둔 것이라 같이 14개월 (364차 사용자 결정)
  { col: 'stock_items', sub: 'history', field: 'at', type: 'ts', months: 14, label: '품목별 재고 이력' },
];

// 한국 날짜로 [months]개월 전 그날 0시 (UTC ms) — 예: 2027-02-13 → 14개월 전 2025-12-13 0시(한국)
//   달 끝 날짜(31일 등)가 없는 달이면 그달 마지막 날로
function cutoffMs(nowMs, months) {
  const k = new Date(nowMs + 9 * 3600 * 1000); // 한국 시각을 UTC 칸에
  const y = k.getUTCFullYear();
  const m = k.getUTCMonth() - months;
  const last = new Date(Date.UTC(y, m + 1, 0)).getUTCDate(); // 그 달의 마지막 날
  const d = Math.min(k.getUTCDate(), last);
  return Date.UTC(y, m, d) - 9 * 3600 * 1000;
}

// 'YYYY-MM-DD' (한국 날짜)
function dateKeyOf(ms) {
  const k = new Date(ms + 9 * 3600 * 1000);
  const two = (n) => String(n).padStart(2, '0');
  return `${k.getUTCFullYear()}-${two(k.getUTCMonth() + 1)}-${two(k.getUTCDate())}`;
}

// 규칙마다 기준 (이보다 오래된 것을 지움)
function retentionPlan(nowMs) {
  return RULES.map((r) => {
    const ms = cutoffMs(nowMs, r.months);
    return { ...r, cutoffMs: ms, cutoffKey: dateKeyOf(ms) };
  });
}

// data: { listStoreIds() → [id], deleteOlder(storeId, rule, limit) → 지운 개수 }
async function runRetention({ data, nowMs, log = () => {} }) {
  const plan = retentionPlan(nowMs);
  const ids = await data.listStoreIds();
  const result = { stores: ids.length, deleted: 0, byRule: {}, errors: [] };
  for (const storeId of ids) {
    for (const rule of plan) {
      try {
        const n = await data.deleteOlder(storeId, rule, MAX_PER_RUN);
        if (n) {
          result.deleted += n;
          result.byRule[rule.col] = (result.byRule[rule.col] || 0) + n;
          log(`[기록 정리] ${storeId} ${rule.label} ${n}건 (${rule.months}개월 지난 것, 기준 ${rule.cutoffKey} 전)`);
        }
      } catch (e) {
        result.errors.push(`${storeId}/${rule.col}: ${e && e.message}`);
      }
    }
  }
  return result;
}

function createFirestoreRetention(db, { Timestamp }) {
  return {
    async listStoreIds() {
      const refs = await db.collection('stores').listDocuments(); // 문서 읽기 없이 ID만
      return refs.map((r) => r.id);
    },
    async deleteOlder(storeId, rule, limit) {
      const base = db.collection('stores').doc(storeId).collection(rule.col);
      const bound = rule.type === 'dateKey' ? rule.cutoffKey : Timestamp.fromMillis(rule.cutoffMs);
      // 품목별 이력: 품목 목록(문서 ID만)을 읽고 품목마다 그 아래 history에서 지움 — 품목 안 컬렉션이라 색인 필요 없음
      const cols = rule.sub ? (await base.listDocuments()).map((r) => r.collection(rule.sub)) : [base];
      let total = 0;
      for (const col of cols) {
        while (total < limit) {
          const snap = await col.where(rule.field, '<', bound).limit(Math.min(BATCH, limit - total)).select().get();
          if (snap.empty) break;
          const batch = db.batch();
          for (const d of snap.docs) batch.delete(d.ref);
          await batch.commit();
          total += snap.size;
          if (snap.size < BATCH) break;
        }
        if (total >= limit) break;
      }
      return total;
    },
  };
}

// 테스트용: { [storeId]: { [col]: [{ id, ...fields }] } } — ts 칸은 ms 숫자. 품목별 이력은 키 'stock_items/*/history'
function createMemoryRetention(stores) {
  return {
    async listStoreIds() {
      return Object.keys(stores);
    },
    async deleteOlder(storeId, rule, limit) {
      const key = rule.sub ? `${rule.col}/*/${rule.sub}` : rule.col;
      const list = (stores[storeId] && stores[storeId][key]) || [];
      const bound = rule.type === 'dateKey' ? rule.cutoffKey : rule.cutoffMs;
      const old = list.filter((d) => d[rule.field] != null && d[rule.field] < bound).slice(0, limit);
      if (stores[storeId]) stores[storeId][key] = list.filter((d) => !old.includes(d));
      return old.length;
    },
  };
}

module.exports = { RULES, MAX_PER_RUN, cutoffMs, dateKeyOf, retentionPlan, runRetention, createFirestoreRetention, createMemoryRetention };

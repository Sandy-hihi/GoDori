'use strict';

// 292차: 패드가 '바뀐 게임만' 받게 — 게임 문서가 바뀔 때마다 서버가 syncAt(서버 시각)을 찍고, 지운 게임은 따로 적어 둠.
//   예전: 날짜가 바뀌거나 '손님 앱 새로고침'·정액권 신호가 오면 패드마다 게임 약 650개를 전부 다시 받음
//         (패드 11대면 한 번에 약 7,100 읽기 — 출시 첫 달처럼 수정이 잦으면 하루 수만 읽기)
//   지금: 패드는 마지막으로 본 syncAt 뒤에 바뀐 게임만 받음(stores/{매장}/games where syncAt > t) + 지운 게임 목록 문서 1개
//   찍는 곳: index.js gameSyncStamp (Firestore 트리거 — 관리자 웹·정액권 동기화·BGG·룰 영상 등 게임을 고치는 곳이 어디든 빠짐없이)
//   지운 게임: stores/{매장}/settings/gameDeletes = { ids: { 게임ID: 지운 시각(Timestamp) } } — 한 칸씩 합침(merge)
//     게임을 지우는 일은 드물어서 문서가 크게 자라지 않음. 커지면 pruneDeletes로 오래된 것 정리(아직 안 씀 — '서비스 커지면 바꿀 것')

const DELETE_KEEP_DAYS = 30;

// 키 순서와 상관없이 같은 값이면 같은 글자
function stable(v) {
  if (v === undefined) return 'u';
  if (v === null || typeof v !== 'object') return JSON.stringify(v);
  if (typeof v.toMillis === 'function') return `ts:${v.toMillis()}`;
  if (Array.isArray(v)) return `[${v.map(stable).join(',')}]`;
  return `{${Object.keys(v).sort().map((k) => `${JSON.stringify(k)}:${stable(v[k])}`).join(',')}}`;
}

function withoutSync(d) {
  if (!d || typeof d !== 'object') return d;
  const { syncAt, ...rest } = d; // eslint-disable-line no-unused-vars
  return rest;
}

// 'stamp' = syncAt을 새로 찍음, 'deleted' = 지운 게임 기록, null = 할 일 없음(syncAt만 바뀜 = 우리가 찍은 것 → 무한 반복 막기)
function syncAction(before, after) {
  if (!after) return before ? 'deleted' : null;
  if (!before) return 'stamp';
  return stable(withoutSync(before)) === stable(withoutSync(after)) ? null : 'stamp';
}

// 지운 게임 목록에서 오래된 것 빼기 → 남길 { id: ms }
function pruneDeletes(ids, nowMs, keepDays = DELETE_KEEP_DAYS) {
  const out = {};
  const limit = nowMs - keepDays * 86400 * 1000;
  for (const [id, t] of Object.entries(ids || {})) {
    const ms = t && typeof t.toMillis === 'function' ? t.toMillis() : Number(t);
    if (Number.isFinite(ms) && ms >= limit) out[id] = ms;
  }
  return out;
}

module.exports = { DELETE_KEEP_DAYS, stable, syncAction, pruneDeletes };

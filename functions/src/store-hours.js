'use strict';

// 292차: 매장 영업 시간 — stores/{매장}/settings/storeInfo.hours = { open:'HH:MM', close:'HH:MM', lastOrder?:'HH:MM', closedDays:[1=월 … 7=일] }
//   관리자 웹 '매장 설정'에서 저장 (앱 lib/models/home_extra.dart StoreHours와 같은 규칙).
//   close가 open보다 이르면 다음 날 새벽까지, 같으면 24시간. 휴무일은 '그날 문을 여는 영업'이 쉼(자정 넘긴 새벽은 전날 기준).
//   시간은 한국 시각(UTC+9, 서머타임 없음)으로 계산.
// 쓰는 곳: 인기 순위 예약 작업(영업 시간 앞뒤 1시간만), 포스 플러그인 확인 간격(영업 시간 밖엔 1분)

const KST_MS = 9 * 60 * 60 * 1000;

function parseTime(v) {
  const m = /^(\d{1,2}):(\d{2})$/.exec(String(v == null ? '' : v).trim());
  if (!m) return null;
  const h = Number(m[1]);
  const mi = Number(m[2]);
  if (h > 24 || mi > 59 || (h === 24 && mi > 0)) return null;
  return h * 60 + mi;
}

// 저장된 값 → { open, close, closedDays } (분 단위) 또는 null(영업 시간 없음·잘못된 값)
function normalizeHours(raw) {
  if (!raw || typeof raw !== 'object') return null;
  const open = parseTime(raw.open);
  const close = parseTime(raw.close);
  if (open == null || close == null) return null;
  const days = Array.isArray(raw.closedDays) ? raw.closedDays : [];
  const closedDays = [...new Set(days.map((d) => Number(d)).filter((d) => Number.isInteger(d) && d >= 1 && d <= 7))];
  return { open, close, closedDays };
}

// 한국 시각 기준 { minute(0~1439), weekday(1=월 … 7=일) }
function seoulClock(ms) {
  const d = new Date(ms + KST_MS);
  const wd = d.getUTCDay(); // 0=일
  return { minute: d.getUTCHours() * 60 + d.getUTCMinutes(), weekday: wd === 0 ? 7 : wd };
}

function openAtMs(h, ms) {
  const { minute: m, weekday: today } = seoulClock(ms);
  const yesterday = today === 1 ? 7 : today - 1;
  const { open: o, close: c, closedDays } = h;
  if (o === c) return !closedDays.includes(today); // 24시간
  if (c > o) return !closedDays.includes(today) && m >= o && m < c;
  if (m >= o) return !closedDays.includes(today); // 자정 넘김: 오늘 문 연 뒤
  if (m < c) return !closedDays.includes(yesterday); // 어제 영업의 새벽
  return false;
}

// 영업 중인지 (앞뒤 marginMin분 여유). 영업 시간이 없으면 null — 쓰는 쪽은 '모름 = 예전처럼'으로 다룸
function isOpenAt(rawHours, ms, marginMin = 0) {
  const h = normalizeHours(rawHours);
  if (!h) return null;
  if (openAtMs(h, ms)) return true;
  if (marginMin > 0) {
    const step = marginMin * 60 * 1000;
    if (openAtMs(h, ms + step) || openAtMs(h, ms - step)) return true;
  }
  return false;
}

module.exports = { parseTime, normalizeHours, seoulClock, isOpenAt };

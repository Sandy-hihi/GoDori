const test = require('node:test');
const assert = require('node:assert/strict');
const { parseTime, normalizeHours, isOpenAt } = require('../src/store-hours');

// 한국 시각 → ms (2026-12-07은 월요일)
const kst = (y, mo, d, h, mi = 0) => Date.UTC(y, mo - 1, d, h - 9, mi);

test('292차 영업 시간: 글자 읽기', () => {
  assert.equal(parseTime('9:00'), 540);
  assert.equal(parseTime('24:00'), 1440);
  assert.equal(parseTime('24:30'), null);
  assert.equal(parseTime('ab'), null);
  assert.equal(normalizeHours({ open: '13:00' }), null);
  assert.deepEqual(normalizeHours({ open: '13:00', close: '2:00', closedDays: [1, 1, 9, '3'] }), { open: 780, close: 120, closedDays: [1, 3] });
});

test('292차 영업 시간: 보통 · 자정 넘김 · 휴무일 · 여유 · 없음', () => {
  const day = { open: '12:00', close: '22:00' };
  assert.equal(isOpenAt(day, kst(2026, 12, 7, 11, 59)), false);
  assert.equal(isOpenAt(day, kst(2026, 12, 7, 12, 0)), true);
  assert.equal(isOpenAt(day, kst(2026, 12, 7, 22, 0)), false);
  assert.equal(isOpenAt(day, kst(2026, 12, 7, 22, 30), 60), true); // 닫고 1시간 안
  assert.equal(isOpenAt(day, kst(2026, 12, 7, 23, 30), 60), false);
  assert.equal(isOpenAt(day, kst(2026, 12, 7, 11, 10), 60), true); // 열기 1시간 전

  const night = { open: '13:00', close: '02:00', closedDays: [1] }; // 월요일 휴무
  assert.equal(isOpenAt(night, kst(2026, 12, 7, 15)), false); // 월요일 낮
  assert.equal(isOpenAt(night, kst(2026, 12, 8, 1)), false); // 화요일 새벽 = 월요일 영업(쉼)
  assert.equal(isOpenAt(night, kst(2026, 12, 8, 15)), true); // 화요일
  assert.equal(isOpenAt(night, kst(2026, 12, 9, 1, 30)), true); // 수요일 새벽 = 화요일 영업
  assert.equal(isOpenAt(night, kst(2026, 12, 9, 3)), false);

  assert.equal(isOpenAt({ open: '00:00', close: '00:00' }, kst(2026, 12, 7, 4)), true); // 24시간
  assert.equal(isOpenAt(null, kst(2026, 12, 7, 4)), null);
  assert.equal(isOpenAt({}, kst(2026, 12, 7, 4)), null);
});

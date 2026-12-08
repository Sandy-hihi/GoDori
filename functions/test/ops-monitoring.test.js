'use strict';
// 303차: 프로젝트 사용량 — Hosting 전송 지표가 들어가고, 한 지표가 실패해도 나머지는 그대로
const test = require('node:test');
const assert = require('node:assert/strict');
const { createMonitoring, METRICS } = require('../src/ops');

test('METRICS 에 hostingSentBytes 가 있다', () => {
  assert.ok(METRICS.some((m) => m.key === 'hostingSentBytes' && m.type === 'firebasehosting.googleapis.com/network/sent_bytes_count'));
});

test('summary: 지표 하나가 실패해도 나머지 합계는 나오고 실패한 칸만 errors', async () => {
  const fetchImpl = async (url) => {
    const u = decodeURIComponent(String(url));
    if (u.includes('firebasehosting')) return { ok: false, status: 404, json: async () => ({ error: { message: 'metric not found' } }) };
    return {
      ok: true,
      status: 200,
      json: async () => ({ timeSeries: [{ points: [{ interval: { endTime: '2026-12-08T00:00:00Z' }, value: { int64Value: '5' } }] }] }),
    };
  };
  const m = createMonitoring({ projectId: 'p', getAccessToken: async () => 't', fetchImpl, now: () => Date.parse('2026-12-09T00:00:00Z') });
  const r = await m.summary(7);
  assert.equal(r.totals.firestoreReads, 5);
  assert.equal(r.totals.hostingSentBytes, undefined);
  assert.match(r.errors.hostingSentBytes, /metric not found/);
  assert.equal(r.days.length, 1);
});

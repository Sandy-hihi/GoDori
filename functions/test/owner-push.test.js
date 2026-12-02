'use strict';
// 233차: 사장님 휴대폰 알림 등록 + 주차 답하기 (src/owner-push.js) + 사장님은 주차만 켠 매장도 폰 앱 로그인
const test = require('node:test');
const assert = require('node:assert');
const { createOwnerPushRoutes, createMemoryOwnerPush, isOwnerApp, parkingResult } = require('../src/owner-push');
const { createHandler } = require('../src/app');
const { createMemoryAttempts } = require('../src/attempts');
const { createMemoryStores } = require('../src/stores');

const httpError = (status, code, message) => Object.assign(new Error(message), { status, code });
const OWNER = { uid: 'stock-owner.p6', admin: true, stock: true, store: 'p6' };
const STAFF = { uid: 'stock.p6', stock: true, store: 'p6' };
const PAD = { uid: 'admin-pad.p6', admin: true, store: 'p6' };
const WEB = { uid: 'admin-web.p6', admin: true, store: 'p6' };

function make({ parking = true } = {}) {
  const data = createMemoryOwnerPush();
  const sent = [];
  const push = {
    async send(tokens, msg) {
      sent.push({ tokens, msg });
      return tokens.filter((t) => t.startsWith('dead'));
    },
  };
  const r = createOwnerPushRoutes({ data, push, httpError, now: () => 1000 });
  const ctx = (user) => ({
    requireAdmin: async () => {
      if (!user.admin) throw httpError(403, 'FORBIDDEN', '관리자만');
      return user;
    },
    rate: () => {},
    features: async () => ({ parking }),
  });
  const call = (user, path, body) => r.route({ method: 'POST', body }, path, ctx(user));
  return { data, sent, call };
}

test('알림 토큰은 사장님 폰 앱만 등록 — 직원·패드·관리자 웹은 안 됨', async () => {
  const { data, call } = make();
  assert.equal(isOwnerApp(OWNER), true);
  assert.equal(isOwnerApp({ ...OWNER, uid: 'stock-owner.other' }), false);
  await assert.rejects(call(STAFF, '/api/owner/push-token', { token: 't1' }), /관리자만/);
  await assert.rejects(call(PAD, '/api/owner/push-token', { token: 't1' }), /사장님/);
  await assert.rejects(call(WEB, '/api/owner/push-token', { token: 't1' }), /사장님/);
  await assert.rejects(call(OWNER, '/api/owner/push-token', { token: '' }), /토큰/);
  const ok = await call(OWNER, '/api/owner/push-token', { token: 't1' });
  assert.equal(ok.devices, 1);
  await call(OWNER, '/api/owner/push-token', { token: 't1' }); // 같은 기기 다시 → 1대 그대로
  assert.equal((await data.listDevices('p6')).length, 1);
  const off = await call(OWNER, '/api/owner/push-token', { token: 't1', on: false }); // 로그아웃
  assert.equal(off.devices, 0);
});

test('주차 답: 기다리는 요청에만, 사장님 폰으로 알림, 없어진 토큰은 지움', async () => {
  const { data, sent, call } = make();
  data.st.parking.p6 = { r1: { status: 'waiting', note: '흰색 쏘나타' }, r2: { status: 'cancelled' } };
  await call(OWNER, '/api/owner/push-token', { token: 'phone-a' });
  await call(OWNER, '/api/owner/push-token', { token: 'dead-b' });
  await assert.rejects(call(PAD, '/api/parking/answer', { id: 'r1', answer: 'maybe' }), /있음·없음/);
  await assert.rejects(call(PAD, '/api/parking/answer', { id: 'r1', answer: 'text', text: '  ' }), /글/);
  await assert.rejects(call(PAD, '/api/parking/answer', { id: 'nope', answer: 'yes' }), /없는 요청/);
  await assert.rejects(call(PAD, '/api/parking/answer', { id: 'r2', answer: 'yes' }), /이미/);
  await assert.rejects(call(STAFF, '/api/parking/answer', { id: 'r1', answer: 'yes' }), /관리자만/);

  const res = await call(PAD, '/api/parking/answer', { id: 'r1', answer: 'yes', text: '지하 2층' });
  assert.deepEqual(res, { ok: true, pushed: 1 });
  const d = data.st.parking.p6.r1;
  assert.deepEqual([d.status, d.answer, d.text, d.answeredBy], ['answered', 'yes', '지하 2층', 'pad']);
  assert.equal(sent.length, 1);
  assert.deepEqual(sent[0].tokens.sort(), ['dead-b', 'phone-a']);
  assert.equal(sent[0].msg.title, '주차 자리 있음');
  assert.equal(sent[0].msg.body, '있음 · 지하 2층\n요청: 흰색 쏘나타');
  assert.deepEqual((await data.listDevices('p6')).map((x) => x.token), ['phone-a']); // dead-b 지워짐
  await assert.rejects(call(PAD, '/api/parking/answer', { id: 'r1', answer: 'no' }), /이미/); // 두 번 답 안 됨
  assert.equal(parkingResult('text', '5분 뒤 빠짐'), '5분 뒤 빠짐');
});

test('주차 관리를 허용 안 한 매장은 답 못 씀', async () => {
  const { data, call } = make({ parking: false });
  data.st.parking.p6 = { r1: { status: 'waiting' } };
  await assert.rejects(call(PAD, '/api/parking/answer', { id: 'r1', answer: 'yes' }), /주차 관리/);
});

test('폰 앱 로그인: 사장님은 주차만 켠 매장도 됨, 직원은 재고관리가 있어야', async () => {
  const stores = createMemoryStores({
    platform6: { name: '플랫폼6', status: 'active', account: { padPassword: 'pad-pass', pin: '123456', webPassword: 'web-pass' }, features: { parking: true, useParking: true } },
  });
  const h = createHandler({
    bgg: {}, stores, verifyIdToken: async () => { throw new Error('x'); },
    createToken: async (uid) => `custom:${uid}`, attempts: createMemoryAttempts(),
  });
  const login = (password, ip) => h({ method: 'POST', path: '/api/auth/stock-login', query: {}, body: { storeId: 'platform6', password }, headers: { 'x-forwarded-for': ip } });
  const owner = await login('web-pass', '1.1.1.1');
  assert.equal(owner.status, 200);
  assert.equal(owner.body.role, 'owner');
  const staff = await login('pad-pass', '1.1.1.2');
  assert.equal(staff.status, 403);
  assert.equal(staff.body.error, 'STOCK_OFF');
});

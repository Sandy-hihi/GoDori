'use strict';
// 247차: 직원 개인 아이디 (src/staff.js + 재고 앱 로그인) — 실행: cd functions && node --test test/*.test.js
const test = require('node:test');
const assert = require('node:assert');
const { createHandler } = require('../src/app');
const { createMemoryAttempts } = require('../src/attempts');
const { createMemoryStores } = require('../src/stores');

function make({ staffDoc } = {}) {
  const stores = createMemoryStores({
    platform6: { name: '플랫폼6', status: 'active', account: { padPassword: 'pad-pass', pin: '123456', webPassword: 'web-pass' }, features: { stock: true } },
  });
  if (staffDoc) stores.stores.get('platform6').staffDoc = staffDoc;
  const tokens = [];
  const revoked = [];
  const h = createHandler({
    bgg: {},
    stores,
    verifyIdToken: async (t) => {
      if (t === 'web') return { uid: 'admin-web.platform6', admin: true, store: 'platform6' };
      if (t === 'owner') return { uid: 'stock-owner.platform6', admin: true, stock: true, store: 'platform6' };
      if (t === 'adminpad') return { uid: 'admin-pad.platform6', admin: true, store: 'platform6' };
      if (t.startsWith('staff:')) { const id = t.slice(6); return { uid: `stock-staff.platform6.${id}`, stock: true, store: 'platform6', staff: id }; }
      throw new Error('bad token');
    },
    createToken: async (uid, claims) => { tokens.push([uid, claims]); return `custom:${uid}`; },
    attempts: createMemoryAttempts(),
    revokeStoreTokens: async (s, only) => { revoked.push(only.staffIds); },
  });
  let ip = 0;
  const save = (body, token = 'web') => h({ method: 'POST', path: '/api/staff/save', query: {}, body, headers: { authorization: `Bearer ${token}` } });
  const login = (user, password) => h({ method: 'POST', path: '/api/auth/stock-login', query: {}, body: { storeId: 'platform6', user, password }, headers: { 'x-forwarded-for': `9.9.9.${++ip}` } });
  const pw = (id, current, next) => h({ method: 'POST', path: '/api/auth/stock-password', query: {}, body: { current, next }, headers: { authorization: `Bearer staff:${id}`, 'x-forwarded-for': `8.8.8.${++ip}` } });
  return { h, stores, tokens, revoked, save, login, pw };
}

test('직원 추가 → 개인 아이디로 로그인, 토큰에 아이디, 이름 돌려줌', async () => {
  const t = make();
  const r = await t.save({ action: 'add', name: '민수', id: 'MinSu', password: '1234' });
  assert.equal(r.status, 200);
  assert.equal(r.body.members.length, 1);
  assert.equal(r.body.members[0].id, 'minsu');
  const doc = await t.stores.getStaffDoc('platform6');
  assert.deepEqual(doc.names, ['민수']);
  assert.equal(JSON.stringify(doc).includes('scrypt'), false); // 공개 명단엔 비밀번호 없음
  const acc = await t.stores.getAccount('platform6');
  assert.ok(acc.staffAccounts.minsu.hash.startsWith('scrypt$'));

  const ok = await t.login('minsu', '1234');
  assert.equal(ok.status, 200);
  assert.equal(ok.body.role, 'staff');
  assert.equal(ok.body.name, '민수');
  assert.deepEqual(t.tokens.at(-1), ['stock-staff.platform6.minsu', { stock: true, store: 'platform6', staff: 'minsu' }]);
  assert.equal((await t.login('minsu', 'nope')).status, 401);
  assert.equal((await t.login('master', 'web-pass')).body.role, 'owner');
});

test('이름·아이디 겹침, 잘못된 아이디·비밀번호, 매장용 패드·직원은 명단을 못 바꿈', async () => {
  const t = make();
  await t.save({ action: 'add', name: '민수', id: 'minsu', password: '1234' });
  assert.equal((await t.save({ action: 'add', name: '민수' })).body.error, 'SAME_NAME');
  assert.equal((await t.save({ action: 'add', name: '지호', id: 'minsu', password: '1234' })).body.error, 'SAME_ID');
  assert.equal((await t.save({ action: 'add', name: '지호', id: 'partner', password: '1234' })).body.error, 'BAD_STAFF_ID');
  assert.equal((await t.save({ action: 'add', name: '지호', id: '지호', password: '1234' })).body.error, 'BAD_STAFF_ID');
  assert.equal((await t.save({ action: 'add', name: '지호', id: 'jiho', password: '12' })).body.error, 'INVALID_PASSWORD');
  assert.equal((await t.save({ action: 'add', name: '지호' }, 'adminpad')).status, 403);
  assert.equal((await t.save({ action: 'add', name: '지호' }, 'staff:minsu')).status, 403);
  // 사장님 재고 앱은 됨, 아이디 없이 이름만도 됨
  const r = await t.save({ action: 'add', name: '지호' }, 'owner');
  assert.equal(r.status, 200);
  assert.equal(r.body.members[1].id, null);
});

test('그만둠(멈춤) → 로그인 막힘·휴대폰 로그인 끊김, 다시 쓰기, 지우기', async () => {
  const t = make();
  const { members } = (await t.save({ action: 'add', name: '민수', id: 'minsu', password: '1234' })).body;
  const key = members[0].key;
  await t.save({ action: 'active', key, active: false });
  assert.deepEqual(t.revoked.at(-1), ['minsu']);
  assert.deepEqual((await t.stores.getStaffDoc('platform6')).names, []); // 업무 완료 고르기에서도 빠짐
  assert.equal((await t.login('minsu', '1234')).body.error, 'STAFF_OFF');
  await t.save({ action: 'active', key, active: true });
  assert.equal((await t.login('minsu', '1234')).status, 200);
  await t.save({ action: 'remove', key });
  assert.equal((await t.login('minsu', '1234')).status, 401);
  assert.deepEqual((await t.stores.getAccount('platform6')).staffAccounts, {});
});

test('비밀번호 초기화·아이디 바꾸기·이름 바꾸기, 직원이 앱에서 자기 비밀번호 바꾸기', async () => {
  const t = make();
  const key = (await t.save({ action: 'add', name: '민수', id: 'minsu', password: '1234' })).body.members[0].key;
  await t.save({ action: 'login', key, id: 'minsu', password: '5678' }); // 초기화
  assert.equal((await t.login('minsu', '1234')).status, 401);
  assert.equal((await t.login('minsu', '5678')).status, 200);
  await t.save({ action: 'login', key, id: 'ms', password: '5678' });
  assert.equal((await t.save({ action: 'login', key, id: 'ms2', password: '5678' })).status, 200);
  assert.equal((await t.login('minsu', '5678')).status, 401);
  assert.equal((await t.login('ms2', '5678')).status, 200);
  await t.save({ action: 'rename', key, name: '김민수' });
  assert.equal((await t.login('ms2', '5678')).body.name, '김민수');
  // 직원이 자기 비밀번호 바꾸기
  assert.equal((await t.pw('ms2', 'nope', 'abcd')).status, 401);
  const c = await t.pw('ms2', '5678', 'abcd');
  assert.equal(c.status, 200);
  assert.equal(c.body.user, 'ms2');
  assert.equal((await t.login('ms2', 'abcd')).status, 200);
  assert.equal((await t.stores.getStaffDoc('platform6')).members[0].name, '김민수'); // 공개 명단 그대로
});

test('예전 알바 이름(names만)은 처음 저장할 때 명단으로 옮김', async () => {
  const t = make({ staffDoc: { names: ['민수', '지호', '민수', ' '] } });
  const r = await t.save({ action: 'add', name: '서연', id: 'seoyeon', password: '1234' });
  assert.deepEqual(r.body.members.map((m) => [m.name, m.id]), [['민수', null], ['지호', null], ['서연', 'seoyeon']]);
  const key = r.body.members[0].key;
  await t.save({ action: 'login', key, id: 'minsu', password: '1111' });
  assert.equal((await t.login('minsu', '1111')).body.name, '민수');
});

test('sync: 예전 이름 명단을 그대로 옮겨 key를 줌', async () => {
  const t = make({ staffDoc: { names: ['민수'] } });
  const r = await t.save({ action: 'sync' });
  assert.equal(r.status, 200);
  assert.equal(r.body.members[0].name, '민수');
  assert.ok(r.body.members[0].key);
  assert.equal((await t.stores.getStaffDoc('platform6')).members[0].key, r.body.members[0].key);
});

test('311차 근무 타임: 직원마다 타임 ID 저장 · 이름 바꾸기·그만둠에도 남음 · 틀린 값 거절 · 패드·직원은 못 바꿈', async () => {
  const t = make();
  const key = (await t.save({ action: 'add', name: '민수', id: 'minsu', password: '1234' })).body.members[0].key;
  assert.deepEqual((await t.stores.getStaffDoc('platform6')).members[0].shifts, []); // 처음엔 빈 목록
  const r = await t.save({ action: 'shifts', key, shifts: ['abc123', 'Zx_9-k', 'abc123'] }); // 중복은 한 번만
  assert.equal(r.status, 200);
  assert.deepEqual(r.body.members[0].shifts, ['abc123', 'Zx_9-k']);
  await t.save({ action: 'rename', key, name: '김민수' });
  await t.save({ action: 'active', key, active: false });
  assert.deepEqual((await t.stores.getStaffDoc('platform6')).members[0].shifts, ['abc123', 'Zx_9-k']);
  // 비밀번호(해시)와 섞이지 않음 — 공개 명단에만
  assert.equal(JSON.stringify(await t.stores.getAccount('platform6')).includes('abc123'), false);
  // 비우기
  assert.deepEqual((await t.save({ action: 'shifts', key, shifts: [] })).body.members[0].shifts, []);
  // 틀린 값
  assert.equal((await t.save({ action: 'shifts', key, shifts: 'abc' })).body.error, 'BAD_SHIFTS');
  assert.equal((await t.save({ action: 'shifts', key, shifts: ['a/b'] })).body.error, 'BAD_SHIFTS');
  assert.equal((await t.save({ action: 'shifts', key, shifts: [123] })).body.error, 'BAD_SHIFTS');
  assert.equal((await t.save({ action: 'shifts', key, shifts: Array.from({ length: 21 }, (_, i) => `s${i}`) })).body.error, 'BAD_SHIFTS');
  assert.equal((await t.save({ action: 'shifts', key: 'nope', shifts: [] })).body.error, 'NO_STAFF');
  // 매장용 패드·직원은 못 바꿈, 사장님 재고 앱은 됨
  assert.equal((await t.save({ action: 'shifts', key, shifts: ['abc123'] }, 'adminpad')).status, 403);
  assert.equal((await t.save({ action: 'shifts', key, shifts: ['abc123'] }, 'staff:minsu')).status, 403);
  assert.equal((await t.save({ action: 'shifts', key, shifts: ['abc123'] }, 'owner')).status, 200);
  // 추가할 때 같이 줄 수도 있음
  const a = await t.save({ action: 'add', name: '지호', shifts: ['t1'] });
  assert.deepEqual(a.body.members[1].shifts, ['t1']);
  // 예전 명단(shifts 칸 없음)은 빈 목록으로 읽힘
  const old = make({ staffDoc: { members: [{ key: 'k1', name: '서연', id: null, active: true }] } });
  assert.deepEqual((await old.save({ action: 'sync' })).body.members[0].shifts, []);
});

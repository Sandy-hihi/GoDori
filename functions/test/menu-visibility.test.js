'use strict';
// 392차: 메뉴 노출 범위(visibility)·포스용 이름(posName) — 값이 없으면 예전과 똑같이, pos면 패드·손님 폰에서 빠짐
const test = require('node:test');
const assert = require('node:assert');
const { menuVisibility, padVisible, posNameOf } = require('../src/menu-visibility');
const { buildOrder, MSG } = require('../src/orders');
const { buildMenu } = require('../src/guest-catalog');
const { planMenu } = require('../src/translate');
const { featuresOf } = require('../src/stores');

const err = (status, code, message) => Object.assign(new Error(message), { status, code });

test('menuVisibility: 값이 없거나 이상하면 both, pos·pad만 인정', () => {
  assert.equal(menuVisibility({}), 'both');
  assert.equal(menuVisibility(null), 'both');
  assert.equal(menuVisibility({ visibility: 'both' }), 'both');
  assert.equal(menuVisibility({ visibility: 'POS' }), 'both');
  assert.equal(menuVisibility({ visibility: 7 }), 'both');
  assert.equal(menuVisibility({ visibility: 'pos' }), 'pos');
  assert.equal(menuVisibility({ visibility: 'pad' }), 'pad');
  assert.equal(padVisible({}), true);
  assert.equal(padVisible({ visibility: 'pad' }), true);
  assert.equal(padVisible({ visibility: 'pos' }), false);
});

test('posNameOf: 비면 메뉴 이름 그대로', () => {
  assert.equal(posNameOf({ name: '아메리카노' }), '아메리카노');
  assert.equal(posNameOf({ name: '아메리카노', posName: '  ' }), '아메리카노');
  assert.equal(posNameOf({ name: '아메리카노', posName: 'AMR' }), 'AMR');
});

test('주문: pos 전용 메뉴는 409 MENU_CHANGED, both·pad·값 없음은 그대로 됨', () => {
  const menus = new Map([
    ['a', { name: 'A', category: 'c', price: 1000 }],
    ['b', { name: 'B', category: 'c', price: 2000, visibility: 'both' }],
    ['c', { name: 'C', category: 'c', price: 3000, visibility: 'pad', posName: 'CC' }],
    ['d', { name: 'D', category: 'c', price: 4000, visibility: 'pos' }],
  ]);
  const build = (ids) => buildOrder({ body: { lines: ids.map((menuId) => ({ menuId, quantity: 1 })) }, room: 3, menus, flow: null, nowMs: 0, err });
  const ok = build(['a', 'b', 'c']);
  assert.equal(ok.price, '6000');
  assert.deepEqual(ok.lines.map((l) => l.name), ['A', 'B', 'C']); // 패드 주문 줄 이름은 메뉴 이름 그대로(posName 아님)
  assert.throws(() => build(['a', 'd']), (e) => e.status === 409 && e.code === 'MENU_CHANGED' && e.message === MSG.changed);
});

test('손님 폰 메뉴 목록: pos 전용 메뉴는 빠지고 나머지는 그대로', () => {
  const menus = [
    { id: 'a', name: 'A', category: '커피', price: 1000 },
    { id: 'd', name: 'D', category: '커피', price: 4000, visibility: 'pos' },
    { id: 'c', name: 'C', category: '커피', price: 3000, visibility: 'pad' },
  ];
  const r = buildMenu({ store: 's', nowMs: 1, menus, categories: { list: ['커피'] } });
  assert.deepEqual(r.items.map((i) => i.id), ['a', 'c']);
  // 칸이 하나도 없는 예전 메뉴만 있을 때 결과가 같은지
  const old = buildMenu({ store: 's', nowMs: 1, menus: [menus[0]], categories: { list: ['커피'] } });
  assert.deepEqual(old.items.map((i) => i.id), ['a']);
});

test('번역: pos 전용 메뉴는 번역할 칸이 없음(예전 번역은 그대로), 보통 메뉴는 그대로 번역', () => {
  assert.equal(planMenu({ name: '아메리카노', visibility: 'pos', optionGroups: [{ groupName: '온도', options: [{ name: 'HOT' }] }] }).units.length, 0);
  assert.ok(planMenu({ name: '아메리카노' }).units.length > 0);
  assert.ok(planMenu({ name: '아메리카노', visibility: 'pad' }).units.length > 0);
});

test('features.pcPos: 기본 꺼짐', () => {
  assert.equal(featuresOf({}).pcPos, false);
  assert.equal(featuresOf({ features: { pcPos: true } }).pcPos, true);
});

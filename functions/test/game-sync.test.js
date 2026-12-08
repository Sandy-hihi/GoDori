const test = require('node:test');
const assert = require('node:assert/strict');
const { syncAction, pruneDeletes, stable } = require('../src/game-sync');

const ts = (ms) => ({ toMillis: () => ms });

test('292차 게임 syncAt: 새로 만듦·내용 바뀜은 찍고, syncAt만 바뀐 건(우리가 찍은 것) 안 찍음, 지움은 기록', () => {
  assert.equal(syncAction(null, { title: 'A' }), 'stamp');
  assert.equal(syncAction({ title: 'A' }, { title: 'B' }), 'stamp');
  assert.equal(syncAction({ title: 'A', syncAt: ts(1) }, { title: 'A', syncAt: ts(2) }), null);
  assert.equal(syncAction({ title: 'A', n: { x: 1, y: 2 } }, { n: { y: 2, x: 1 }, title: 'A', syncAt: ts(5) }), null); // 키 순서만 다름
  assert.equal(syncAction({ title: 'A', t: ts(1) }, { title: 'A', t: ts(2) }), 'stamp'); // 다른 시각 칸은 내용
  assert.equal(syncAction({ title: 'A' }, null), 'deleted');
  assert.equal(syncAction(null, null), null);
  assert.notEqual(stable({ a: [1, 2] }), stable({ a: [2, 1] }));
});

test('292차 지운 게임 목록: 30일 넘은 것은 정리', () => {
  const now = Date.UTC(2026, 11, 9);
  const day = 86400 * 1000;
  assert.deepEqual(pruneDeletes({ a: ts(now - 2 * day), b: ts(now - 40 * day), c: now - day }, now), { a: now - 2 * day, c: now - day });
  assert.deepEqual(pruneDeletes(undefined, now), {});
});

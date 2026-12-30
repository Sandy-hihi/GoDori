'use strict';
// 442차: 시험용 가짜 Firestore — stock-live.js가 쓰는 만큼만(문서 읽기·쓰기, 배치, 트랜잭션). 읽기·쓰기 횟수도 셈
const { FieldValue } = require('firebase-admin/firestore');
const isDelete = (v) => v instanceof FieldValue && v.isEqual(FieldValue.delete());

function createFakeFirestore() {
  const docs = new Map();
  const count = { reads: 0, writes: 0 };
  let auto = 0;
  const snap = (ref) => {
    count.reads++;
    const d = docs.get(ref.path);
    return { id: ref.id, exists: d !== undefined, data: () => (d === undefined ? undefined : { ...d }) };
  };
  const put = (ref, v, merge) => {
    const out = merge ? { ...(docs.get(ref.path) || {}) } : {};
    for (const [k, x] of Object.entries(v)) {
      if (x === undefined) throw new Error(`undefined 값: ${ref.path}.${k}`);
      if (isDelete(x)) delete out[k];
      else out[k] = x;
    }
    docs.set(ref.path, out);
    count.writes++;
  };
  const upd = (ref, v) => {
    if (!docs.has(ref.path)) throw new Error(`없는 문서 update: ${ref.path}`);
    put(ref, v, true);
  };
  const doc = (path) => ({
    path,
    id: path.split('/').pop(),
    collection: (c) => col(`${path}/${c}`),
    get: async () => snap(doc(path)),
    set: async (v, o) => put(doc(path), v, o && o.merge),
    update: async (v) => upd(doc(path), v),
  });
  const list = (path) => {
    const ids = [...docs.keys()].filter((k) => k.startsWith(`${path}/`) && !k.slice(path.length + 1).includes('/'));
    if (!ids.length) count.reads++; // 빈 조회도 읽기 1
    return { docs: ids.map((k) => snap(doc(k))) };
  };
  const col = (path) => ({ path, isCol: true, get: async () => list(path), doc: (id) => doc(`${path}/${id || `auto${++auto}`}`) });
  const writer = () => {
    const ops = [];
    return { ops, set: (r, v, o) => ops.push(() => put(r, v, o && o.merge)), update: (r, v) => ops.push(() => upd(r, v)) };
  };
  return {
    docs,
    count,
    collection: col,
    getAll: async (...refs) => refs.map(snap),
    batch() {
      const w = writer();
      return { ...w, commit: async () => w.ops.forEach((f) => f()) };
    },
    async runTransaction(fn) {
      const w = writer();
      const read = (f) => { if (w.ops.length) throw new Error('트랜잭션: 쓰기 뒤에 읽음'); return f(); };
      const r = await fn({ get: async (ref) => read(() => (ref.isCol ? list(ref.path) : snap(ref))), getAll: async (...refs) => read(() => refs.map(snap)), set: w.set, update: w.update });
      w.ops.forEach((f) => f());
      return r;
    },
  };
}
module.exports = { createFakeFirestore };

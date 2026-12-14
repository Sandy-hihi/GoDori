'use strict';
// PC 포스 연동 저장소 (392차) — 전부 서버만 읽고 씀 (private·pcposDays는 firestore.rules에 열린 경로 없음)
//
//   stores/{매장}/private/pcPos      { devices: { 기기ID: { name, approved, tokenHash?, codeHash?, codeExpiresAtMs?, createdAt, lastSeenAt, version,
//                                        stream: { id, seq } } } }
//        stream = 포스가 보낸 알림 중복 제거용 — 마지막으로 처리한 (포스 DB 식별자, 알림 번호). 번호가 이 값 이하면 이미 처리한 알림
//   stores/{매장}/private/pcPosMail  { qv(새 주문이 들어올 때마다 +1), menuRev(메뉴 문서가 바뀔 때마다 +1 — 트리거) }
//        포스가 poll로 1분마다 읽는 '우편함' — 주문·메뉴 바뀜을 문서 하나로 알림 (주문 목록·메뉴 목록을 매번 읽지 않게)
//   stores/{매장}/pcposDays/{영업일} 포스 하루 정산 요약(day.settled) — 같은 날 여러 번 정산하면 마지막 값으로 덮어씀
//   주문 문서의 tossPos 칸은 토스와 같은 모양을 씀 (mode 'pcpos') — 앱의 '포스 ✓'·주문 내역·방 정산 표시가 그대로 동작

function createFirestorePcposData(db) {
  const { FieldValue } = require('firebase-admin/firestore');
  const store = (id) => db.collection('stores').doc(id);
  const cfgRef = (id) => store(id).collection('private').doc('pcPos');
  const mailRef = (id) => store(id).collection('private').doc('pcPosMail');
  return {
    async getConfig(storeId) {
      const d = await cfgRef(storeId).get();
      return d.exists ? d.data() : null;
    },
    // 기기 하나만 고침 (patch == null이면 지움). 같은 문서의 다른 기기는 안 건드림
    async setDevice(storeId, deviceId, patch) {
      await cfgRef(storeId).set({ devices: { [deviceId]: patch == null ? FieldValue.delete() : patch } }, { merge: true });
    },
    async getMail(storeId) {
      const d = await mailRef(storeId).get();
      const v = d.exists ? d.data() : {};
      return { qv: Number(v.qv) || 0, menuRev: Number(v.menuRev) || 0 };
    },
    async bumpQv(storeId) {
      await mailRef(storeId).set({ qv: FieldValue.increment(1) }, { merge: true });
    },
    async bumpMenuRev(storeId) {
      await mailRef(storeId).set({ menuRev: FieldValue.increment(1) }, { merge: true });
    },
    // 메뉴 스냅샷 재료 — 읽기 = 메뉴 문서 수 + 1
    async readMenuParts(storeId) {
      const [menus, cats] = await Promise.all([store(storeId).collection('menus').get(), store(storeId).collection('settings').doc('categories').get()]);
      return { menus: menus.docs.map((d) => ({ id: d.id, ...d.data() })), categories: cats.exists ? cats.data() : {} };
    },
    // 포스가 바꾼 값 반영 — changes: [{ id, fields }] 중 실제로 달라지는 것만 씀. 반영한 메뉴 수
    async applyMenuChanges(storeId, changes) {
      if (!changes.length) return 0;
      const refs = changes.map((c) => store(storeId).collection('menus').doc(c.id));
      const snaps = await db.getAll(...refs);
      const batch = db.batch();
      let n = 0;
      snaps.forEach((s, i) => {
        if (!s.exists) return;
        const cur = s.data();
        const diff = {};
        for (const [k, v] of Object.entries(changes[i].fields)) {
          if (v === null) {
            if (cur[k] !== undefined) diff[k] = FieldValue.delete();
          } else if (cur[k] !== v) {
            diff[k] = v;
          }
        }
        if (Object.keys(diff).length) {
          batch.update(s.ref, diff);
          n++;
        }
      });
      if (n) await batch.commit();
      return n;
    },
    async saveDay(storeId, salesDay, doc) {
      await store(storeId).collection('pcposDays').doc(salesDay).set({ ...doc, updatedAt: FieldValue.serverTimestamp() });
    },
  };
}

function createMemoryPcposData({ menus = {}, categories = {} } = {}) {
  const configs = new Map();
  const mails = new Map();
  const days = new Map(); // `${store}/${day}`
  const menuStore = JSON.parse(JSON.stringify(menus)); // { 매장: { id: 메뉴 } }
  const counters = { reads: 0, writes: 0 };
  const clone = (v) => (v === undefined ? v : JSON.parse(JSON.stringify(v)));
  return {
    configs, mails, days, menus: menuStore, counters,
    async getConfig(s) {
      counters.reads++;
      return clone(configs.get(s)) || null;
    },
    async setDevice(s, id, patch) {
      counters.writes++;
      const cur = configs.get(s) || { devices: {} };
      if (patch == null) delete cur.devices[id];
      else cur.devices[id] = { ...(cur.devices[id] || {}), ...clone(patch), ...(patch.stream ? { stream: { ...((cur.devices[id] || {}).stream || {}), ...patch.stream } } : {}) };
      configs.set(s, cur);
    },
    async getMail(s) {
      counters.reads++;
      const m = mails.get(s) || {};
      return { qv: Number(m.qv) || 0, menuRev: Number(m.menuRev) || 0 };
    },
    async bumpQv(s) {
      counters.writes++;
      const m = mails.get(s) || {};
      mails.set(s, { ...m, qv: (Number(m.qv) || 0) + 1 });
    },
    async bumpMenuRev(s) {
      counters.writes++;
      const m = mails.get(s) || {};
      mails.set(s, { ...m, menuRev: (Number(m.menuRev) || 0) + 1 });
    },
    async readMenuParts(s) {
      const all = menuStore[s] || {};
      counters.reads += Object.keys(all).length + 1;
      return { menus: Object.entries(all).map(([id, m]) => ({ id, ...clone(m) })), categories: clone(categories[s]) || {} };
    },
    async applyMenuChanges(s, changes) {
      let n = 0;
      for (const c of changes) {
        const cur = (menuStore[s] || {})[c.id];
        counters.reads++;
        if (!cur) continue;
        let changed = false;
        for (const [k, v] of Object.entries(c.fields)) {
          if (v === null) {
            if (cur[k] !== undefined) { delete cur[k]; changed = true; }
          } else if (cur[k] !== v) {
            cur[k] = v;
            changed = true;
          }
        }
        if (changed) { n++; counters.writes++; }
      }
      return n;
    },
    async saveDay(s, day, doc) {
      counters.writes++;
      days.set(`${s}/${day}`, clone(doc));
    },
  };
}

module.exports = { createFirestorePcposData, createMemoryPcposData };

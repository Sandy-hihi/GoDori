'use strict';
// 233차: 사장님 휴대폰 알림(푸시) + 주차 답하기
//   사장님 폰 앱 = '고도리 재고' 앱(kr.godori.stock)에 관리자 웹 비밀번호로 로그인한 것(토큰 uid 'stock-owner.<매장>')
//   ★알림은 사장님으로 로그인한 앱에만 — 직원 로그인·관리자 웹·패드는 알림 토큰을 등록할 수 없음
//
//   POST /api/owner/push-token  (사장님 폰 앱) { token, on } → { ok, devices }
//        on false(로그아웃)면 그 기기 토큰을 지움. 매장마다 기기 최대 MAX_DEVICES(오래된 것부터 지움)
//   POST /api/parking/answer    (매장용 패드 — 관리자 토큰) { id, answer: 'yes'|'no'|'text', text } → { ok, pushed }
//        서버가 '기다리는 중'인 요청에만 답을 쓰고(트랜잭션) 사장님 폰으로 알림.
//        답을 서버로 보내는 이유: 문서 변경 트리거 없이 알림까지 한 번에 (Firestore 규칙은 앱이 직접 답 쓰는 것을 막음)
//
// 저장: stores/{매장}/ownerDevices/{토큰 해시 32자} = { token, at, platform } — 서버만 읽고 씀(규칙에 없음 = 막힘)
// 비용: 알림 = Firebase Cloud Messaging(무료). 답 1번 = 읽기 3번(매장·요청·기기 목록) + 쓰기 1번

const crypto = require('node:crypto');

const MAX_DEVICES = 10;
const MAX_TEXT = 100;
const ANSWERS = ['yes', 'no', 'text'];
const str = (v) => (typeof v === 'string' ? v.trim() : '');
const tokenId = (t) => crypto.createHash('sha256').update(t).digest('hex').slice(0, 32);

function isOwnerApp(user) {
  return !!user && user.admin === true && user.stock === true && typeof user.uid === 'string'
    && user.uid === `stock-owner.${user.store}`;
}

// 결과 한 줄 — 앱 ParkingRequest.result와 같게
function parkingResult(answer, text) {
  const label = answer === 'yes' ? '있음' : answer === 'no' ? '없음' : '';
  return [label, text].filter(Boolean).join(' · ');
}

function createOwnerPushRoutes({ data, push, httpError, now = () => Date.now() }) {
  // 사장님 기기 모두에 알림. 없어진 토큰(앱 삭제 등)은 지움. 실패해도 답하기는 성공으로 둠
  async function notifyOwner(storeId, message) {
    const devices = await data.listDevices(storeId);
    if (!devices.length || !push) return 0;
    let bad = [];
    try {
      bad = await push.send(devices.map((d) => d.token), message);
    } catch (e) {
      console.warn('[사장님 알림] 보내기 실패', storeId, e && e.message);
      return 0;
    }
    const badSet = new Set(bad);
    for (const d of devices) if (badSet.has(d.token)) await data.deleteDevice(storeId, d.id).catch(() => {});
    console.log(`[사장님 알림] ${storeId} ${devices.length - badSet.size}/${devices.length}대 — ${message.title}`);
    return devices.length - badSet.size;
  }

  async function route(req, path, ctx) {
    if (path === '/api/owner/push-token' && req.method === 'POST') {
      const user = await ctx.requireAdmin(req);
      if (!isOwnerApp(user)) {
        throw httpError(403, 'OWNER_APP_ONLY', '알림은 사장님(관리자 웹 비밀번호)으로 로그인한 휴대폰 앱에서만 받을 수 있어요.');
      }
      ctx.rate(`owner-push:${user.store}`, 30, 60 * 60 * 1000, '알림 등록');
      const body = req.body || {};
      const token = str(body.token);
      if (!token || token.length > 4096) throw httpError(400, 'BAD_TOKEN', '알림 토큰이 없어요.');
      const id = tokenId(token);
      if (body.on === false) {
        await data.deleteDevice(user.store, id);
        return { ok: true, devices: (await data.listDevices(user.store)).length };
      }
      const platform = ['android', 'ios'].includes(body.platform) ? body.platform : 'android';
      await data.saveDevice(user.store, id, { token, at: now(), platform });
      // 오래된 기기부터 정리
      const list = (await data.listDevices(user.store)).sort((a, b) => (b.at || 0) - (a.at || 0));
      for (const d of list.slice(MAX_DEVICES)) await data.deleteDevice(user.store, d.id);
      return { ok: true, devices: Math.min(list.length, MAX_DEVICES) };
    }

    if (path === '/api/parking/answer' && req.method === 'POST') {
      const user = await ctx.requireAdmin(req);
      ctx.rate(`parking-answer:${user.store}`, 60, 60 * 1000, '주차 답');
      const features = (await ctx.features(user.store)) || {};
      if (features.parking !== true) throw httpError(403, 'PARKING_OFF', '주차 관리를 쓰지 않는 매장이에요.');
      const body = req.body || {};
      const id = str(body.id);
      const answer = str(body.answer);
      const text = str(body.text).slice(0, MAX_TEXT);
      if (!id || id.length > 64 || id.includes('/')) throw httpError(400, 'BAD_ID', '어느 요청인지 알 수 없어요.');
      if (!ANSWERS.includes(answer)) throw httpError(400, 'BAD_ANSWER', '답은 있음·없음·직접 쓰기 중 하나예요.');
      if (answer === 'text' && !text) throw httpError(400, 'EMPTY', '보낼 글을 써 주세요.');
      const by = String(user.uid || '').startsWith('admin-pad.') ? 'pad' : 'web';
      const r = await data.answerParking(user.store, id, { answer, text, by });
      if (r === null) throw httpError(404, 'NO_REQUEST', '없는 요청이에요.');
      if (r === 'NOT_WAITING') throw httpError(409, 'ALREADY', '이미 답했거나 취소된 요청이에요.');
      const result = parkingResult(answer, text);
      const pushed = await notifyOwner(user.store, {
        title: answer === 'no' ? '주차 자리 없음' : answer === 'yes' ? '주차 자리 있음' : '주차 답이 왔어요',
        body: r.note ? `${result}\n요청: ${r.note}` : result,
        data: { kind: 'parking', id },
      });
      return { ok: true, pushed };
    }
    throw httpError(404, 'NOT_FOUND', '없는 주소예요.');
  }

  return { route, notifyOwner };
}

function createFirestoreOwnerPush(db) {
  const { FieldValue } = require('firebase-admin/firestore');
  const store = (s) => db.collection('stores').doc(s);
  const devices = (s) => store(s).collection('ownerDevices');
  return {
    async listDevices(s) {
      const snap = await devices(s).limit(50).get();
      return snap.docs.map((d) => ({ id: d.id, ...d.data() }));
    },
    async saveDevice(s, id, doc) {
      await devices(s).doc(id).set(doc);
    },
    async deleteDevice(s, id) {
      await devices(s).doc(id).delete();
    },
    // 기다리는 중인 요청에만 답 — 없으면 null, 이미 답했으면 'NOT_WAITING', 됐으면 요청 내용 { note }
    async answerParking(s, id, { answer, text, by }) {
      const ref = store(s).collection('parking').doc(id);
      return db.runTransaction(async (tx) => {
        const d = await tx.get(ref);
        if (!d.exists) return null;
        if (d.get('status') !== 'waiting') return 'NOT_WAITING';
        tx.update(ref, { status: 'answered', answer, text, answeredBy: by, answeredAt: FieldValue.serverTimestamp() });
        return { note: String(d.get('note') || '') };
      });
    },
  };
}

// Firebase Cloud Messaging — 보낼 수 없는 토큰(앱 삭제·로그아웃 안 하고 지움 등) 목록을 돌려줌
function createFcmPush() {
  const { getMessaging } = require('firebase-admin/messaging');
  const DEAD = new Set(['messaging/registration-token-not-registered', 'messaging/invalid-registration-token', 'messaging/invalid-argument']);
  return {
    async send(tokens, { title, body, data = {} }) {
      const res = await getMessaging().sendEachForMulticast({
        tokens,
        notification: { title, body },
        data: Object.fromEntries(Object.entries(data).map(([k, v]) => [k, String(v)])),
        android: { priority: 'high', notification: { sound: 'default' } },
        apns: { payload: { aps: { sound: 'default' } } },
      });
      const bad = [];
      res.responses.forEach((r, i) => {
        if (!r.success && r.error && DEAD.has(r.error.code)) bad.push(tokens[i]);
      });
      return bad;
    },
  };
}

function createMemoryOwnerPush() {
  const st = { devices: {}, parking: {} }; // devices: { store: { id: doc } }, parking: { store: { id: doc } }
  return {
    st,
    async listDevices(s) {
      return Object.entries(st.devices[s] || {}).map(([id, d]) => ({ id, ...d }));
    },
    async saveDevice(s, id, doc) {
      (st.devices[s] ||= {})[id] = doc;
    },
    async deleteDevice(s, id) {
      if (st.devices[s]) delete st.devices[s][id];
    },
    async answerParking(s, id, { answer, text, by }) {
      const d = (st.parking[s] || {})[id];
      if (!d) return null;
      if (d.status !== 'waiting') return 'NOT_WAITING';
      Object.assign(d, { status: 'answered', answer, text, answeredBy: by, answeredAt: Date.now() });
      return { note: d.note || '' };
    },
  };
}

module.exports = { createOwnerPushRoutes, createFirestoreOwnerPush, createMemoryOwnerPush, createFcmPush, isOwnerApp, parkingResult, tokenId };

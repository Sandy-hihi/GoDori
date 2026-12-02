'use strict';
// 221차: 건의함 — 매장 관리자(관리자 웹 '건의함')가 운영자에게 원하는 것·불편한 것을 보내고, 운영자(운영자 페이지 '건의함')가 상태·답장을 씀
//
//   POST /api/suggest/create (관리자) { category, text } → { ok, id }   (매장마다 1시간 20개)
//   GET  /api/suggest/list   (관리자)                    → { items: [...] } 내 매장 건의 최근 50개 (답장 포함)
//   GET  /api/ops/suggestions (운영자) ?status=open|all   → { items: [... + storeId, storeName] } 모든 매장 최근 200개
//   POST /api/ops/suggestions/reply (운영자) { storeId, id, status?, reply? } → { ok }
//
// 저장: stores/{매장}/suggestions/{id} = { category, text, status: 'new'|'seen'|'done', createdAt, updatedAt,
//        reply?, repliedAt?, by?(관리자 웹 로그인 이름 — 없으면 '') } — 서버만 씀(Firestore 규칙은 앱에서 이 컬렉션을 못 읽고 못 씀)
// 비용: 건의 1개 = 쓰기 1번, 관리자 목록 = 읽기 최대 50번, 운영자 목록 = 읽기 최대 200번(열 때만)

const CATEGORIES = ['feature', 'bug', 'etc'];
const STATUSES = ['new', 'seen', 'done'];
const MAX_TEXT = 1000;
const MAX_REPLY = 1000;
const str = (v) => (typeof v === 'string' ? v.trim() : '');

function createSuggestionRoutes({ data, httpError, now = () => Date.now() }) {
  const clean = (x) => ({
    id: x.id,
    category: CATEGORIES.includes(x.category) ? x.category : 'etc',
    text: str(x.text),
    status: STATUSES.includes(x.status) ? x.status : 'new',
    createdAt: x.createdAt || null,
    updatedAt: x.updatedAt || null,
    reply: str(x.reply),
    repliedAt: x.repliedAt || null,
  });

  async function route(req, path, ctx) {
    if (path === '/api/suggest/create' && req.method === 'POST') {
      const user = await ctx.requireAdmin(req);
      ctx.rate(`suggest:${user.store}`, 20, 60 * 60 * 1000, '건의');
      const body = req.body || {};
      const text = str(body.text);
      if (!text) throw httpError(400, 'EMPTY', '건의 내용을 써 주세요.');
      if (text.length > MAX_TEXT) throw httpError(400, 'TOO_LONG', `건의는 ${MAX_TEXT}자까지 쓸 수 있어요.`);
      const category = CATEGORIES.includes(body.category) ? body.category : 'etc';
      const at = now();
      const id = await data.add(user.store, { category, text, status: 'new', createdAt: at, updatedAt: at });
      console.log(`[건의] ${user.store} ${category} ${text.length}자`);
      return { ok: true, id };
    }
    if (path === '/api/suggest/list' && req.method === 'GET') {
      const user = await ctx.requireAdmin(req);
      ctx.rate(`suggest-list:${user.store}`, 60, 60 * 1000, '건의 목록');
      const items = await data.listStore(user.store, 50);
      return { items: items.map(clean) };
    }
    throw httpError(404, 'NOT_FOUND', '없는 주소예요.');
  }

  async function opsRoute(req, path) {
    if (path === '/api/ops/suggestions' && req.method === 'GET') {
      const status = str(req.query && req.query.status) || 'all';
      const items = await data.listAll(200);
      let out = items.map((x) => ({ ...clean(x), storeId: x.storeId }));
      if (status === 'open') out = out.filter((x) => x.status !== 'done');
      // 매장 이름 (운영자가 알아보기 쉽게) — 건의가 있는 매장 문서만 읽음
      try {
        const names = await data.storeNames([...new Set(out.map((x) => x.storeId))]);
        out = out.map((x) => ({ ...x, storeName: names.get(x.storeId) || '' }));
      } catch (e) {
        console.warn('[건의] 매장 이름 못 읽음', e && e.message);
      }
      return { items: out };
    }
    if (path === '/api/ops/suggestions/reply' && req.method === 'POST') {
      const body = req.body || {};
      const storeId = str(body.storeId);
      const id = str(body.id);
      if (!storeId || !id) throw httpError(400, 'BAD_ID', '어느 건의인지 알 수 없어요.');
      const patch = { updatedAt: now() };
      if (body.status !== undefined) {
        if (!STATUSES.includes(body.status)) throw httpError(400, 'BAD_STATUS', '상태는 new·seen·done 중 하나예요.');
        patch.status = body.status;
      }
      if (body.reply !== undefined) {
        const reply = str(body.reply);
        if (reply.length > MAX_REPLY) throw httpError(400, 'TOO_LONG', `답장은 ${MAX_REPLY}자까지예요.`);
        patch.reply = reply;
        patch.repliedAt = reply ? now() : null;
        if (reply && body.status === undefined) patch.status = 'seen'; // 답장을 쓰면 '확인함'
      }
      const ok = await data.update(storeId, id, patch);
      if (!ok) throw httpError(404, 'NO_SUGGESTION', '없는 건의예요.');
      return { ok: true };
    }
    throw httpError(404, 'NOT_FOUND', '없는 주소예요.');
  }

  return { route, opsRoute };
}

function createFirestoreSuggestions(db) {
  const { FieldValue } = require('firebase-admin/firestore');
  const col = (s) => db.collection('stores').doc(s).collection('suggestions');
  const toPlain = (d) => ({ id: d.id, storeId: d.ref.parent.parent ? d.ref.parent.parent.id : '', ...d.data() });
  return {
    async add(s, doc) {
      const ref = await col(s).add(doc);
      return ref.id;
    },
    async listStore(s, limit) {
      const snap = await col(s).orderBy('createdAt', 'desc').limit(limit).get();
      return snap.docs.map(toPlain);
    },
    // 모든 매장 — 컬렉션 그룹 정렬은 따로 색인이 필요해서(firestore.indexes) 정렬 없이 읽고 여기서 정렬
    // (건의가 수백 개를 넘으면 색인을 만들고 orderBy로 — 서비스 커지면 바꿀 것 34번)
    async listAll(limit) {
      const snap = await db.collectionGroup('suggestions').limit(1000).get();
      return snap.docs.map(toPlain).sort((a, b) => (b.createdAt || 0) - (a.createdAt || 0)).slice(0, limit);
    },
    async storeNames(ids) {
      const m = new Map();
      if (!ids.length) return m;
      const docs = await db.getAll(...ids.map((id) => db.collection('stores').doc(id)));
      for (const d of docs) m.set(d.id, d.exists ? String(d.get('name') || '') : '');
      return m;
    },
    async update(s, id, patch) {
      const ref = col(s).doc(id);
      const d = await ref.get();
      if (!d.exists) return false;
      const u = {};
      for (const [k, v] of Object.entries(patch)) u[k] = v === null ? FieldValue.delete() : v;
      await ref.update(u);
      return true;
    },
  };
}

function createMemorySuggestions() {
  const st = {}; // { store: { id: doc } }
  let n = 0;
  return {
    st,
    async add(s, doc) {
      const id = `s${++n}`;
      (st[s] = st[s] || {})[id] = { ...doc };
      return id;
    },
    async listStore(s, limit) {
      return Object.entries(st[s] || {})
        .map(([id, d]) => ({ id, storeId: s, ...d }))
        .sort((a, b) => b.createdAt - a.createdAt)
        .slice(0, limit);
    },
    async listAll(limit) {
      const all = [];
      for (const s of Object.keys(st)) for (const [id, d] of Object.entries(st[s])) all.push({ id, storeId: s, ...d });
      return all.sort((a, b) => b.createdAt - a.createdAt).slice(0, limit);
    },
    async storeNames(ids) {
      return new Map(ids.map((id) => [id, `매장 ${id}`]));
    },
    async update(s, id, patch) {
      const d = (st[s] || {})[id];
      if (!d) return false;
      for (const [k, v] of Object.entries(patch)) {
        if (v === null) delete d[k];
        else d[k] = v;
      }
      return true;
    },
  };
}

module.exports = { createSuggestionRoutes, createFirestoreSuggestions, createMemorySuggestions, CATEGORIES, STATUSES };

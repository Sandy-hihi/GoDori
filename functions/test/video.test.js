'use strict';
// 룰 영상 API(/api/video/*)와 R2 임시 주소 서명 확인. 실행: cd functions && node --test test/*.test.js
const test = require('node:test');
const assert = require('node:assert');
const { createHandler } = require('../src/app');
const { createVideoApi, MAX_BYTES } = require('../src/video');
const { presignUrl, createR2Storage } = require('../src/r2');
const { createMemoryAttempts } = require('../src/attempts');
const { createMemoryStores } = require('../src/stores');

// 'admin-token' = platform6 관리자, 'guest-token' = platform6 3번 방 패드(손님),
// 'other-admin' = 다른 매장 관리자, 'anon-token' = 예전 익명 로그인(매장 없음)
const fakeVerify = async (t) => {
  if (t === 'admin-token') return { uid: 'admin-web.platform6', admin: true, store: 'platform6' };
  if (t === 'guest-token') return { uid: 'pad.platform6.3', pad: true, store: 'platform6', room: 3 };
  if (t === 'other-admin') return { uid: 'admin-web.other-store', admin: true, store: 'other-store' };
  if (t === 'anon-token') return { uid: 'anon123' };
  if (t === 'ops-token') return { uid: 'ops', ops: true };
  throw new Error('bad token');
};

// 가짜 R2: 올린 파일을 Map에 둠
function fakeStorage() {
  const files = new Map();
  const removed = [];
  const starts = new Map(); // 145차: 파일 앞부분(없으면 MP4 머리)
  const texts = new Map(); // 186차: 서버가 직접 올린 글 파일(자막)
  const MP4_START = Buffer.from([0, 0, 0, 0x20, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6f, 0x6d, 0, 0, 2, 0]);
  return {
    files,
    removed,
    starts,
    async readStart(key) { return files.has(key) ? (starts.get(key) || MP4_START) : null; },
    uploadUrl: (key, ct, exp) => `https://r2.test/PUT/${key}?ct=${ct}&exp=${exp}`,
    downloadUrl: (key, exp) => `https://r2.test/GET/${key}?exp=${exp}`,
    async head(key) { return files.has(key) ? { size: files.get(key), contentType: 'video/mp4' } : null; },
    async remove(key) { removed.push(key); files.delete(key); texts.delete(key); },
    texts,
    async put(key, body, ct) { texts.set(key, { body, ct }); files.set(key, Buffer.byteLength(body)); }, // 186차 자막
  };
}

function fakeGames() {
  const docs = new Map([['g1', { title: '카탄' }], ['g2', { title: '스플렌더' }]]);
  // 게임은 platform6 매장에만 있음
  return {
    docs,
    async get(store, id) { return store === 'platform6' && docs.has(id) ? JSON.parse(JSON.stringify(docs.get(id))) : null; },
    async setRuleVideo(store, id, field, info) {
      assert.equal(store, 'platform6');
      const d = docs.get(id);
      d.ruleVideo = d.ruleVideo || {};
      if (info == null) delete d.ruleVideo[field];
      else d.ruleVideo[field] = info;
    },
  };
}

function setup({ connected = true } = {}) {
  const storage = connected ? fakeStorage() : null;
  const games = fakeGames();
  const plays = [];
  let t = 1793700000000;
  const video = createVideoApi({ storage, games, stats: { recordPlay: async (store, id, title) => plays.push([store, id, title]) }, now: () => t++,
    fetchText: async (url) => { const k = decodeURIComponent(new URL(url).pathname.replace(/^\/GET\//, '')); if (!storage.texts.has(k)) throw new Error('HTTP 404'); return storage.texts.get(k).body; } });
  const h = createHandler({
    bgg: {},
    stores: createMemoryStores({ platform6: { name: '플랫폼6' }, 'other-store': { name: '다른 매장' } }),
    verifyIdToken: fakeVerify,
    createToken: async () => 'x',
    attempts: createMemoryAttempts(),
    video,
  });
  return { h, storage, games, plays, video };
}

const req = (method, path, { query = {}, body, token = 'admin-token' } = {}) => ({
  method, path, query, body,
  headers: token ? { authorization: `Bearer ${token}` } : {},
});

async function upload(ctx, gameId, quality, size = 1000, meta = {}) {
  const r = await ctx.h(req('POST', '/api/video/upload-url', { body: { gameId, quality, size, contentType: 'video/mp4' } }));
  assert.equal(r.status, 200, JSON.stringify(r.body));
  ctx.storage.files.set(r.body.key, size); // 관리자 웹이 PUT 했다고 침
  const c = await ctx.h(req('POST', '/api/video/confirm', { body: { gameId, quality, key: r.body.key, meta } }));
  return { up: r, c };
}

test('영상 API: 로그인 없으면 401, 손님은 업로드 403', async () => {
  const { h } = setup();
  assert.equal((await h(req('POST', '/api/video/upload-url', { token: null, body: {} }))).status, 401);
  assert.equal((await h(req('POST', '/api/video/upload-url', { token: 'guest-token', body: { gameId: 'g1', quality: '1080', size: 10 } }))).status, 403);
  assert.equal((await h(req('POST', '/api/video/delete', { token: 'guest-token', body: { gameId: 'g1' } }))).status, 403);
  assert.equal((await h(req('GET', '/api/video/play-url', { token: null, query: { gameId: 'g1' } }))).status, 401);
  // 예전 익명 로그인은 다시 로그인하라고
  const anon = await h(req('GET', '/api/video/play-url', { token: 'anon-token', query: { gameId: 'g1' } }));
  assert.equal(anon.status, 403);
  assert.equal(anon.body.error, 'RELOGIN');
});

test('영상 API: 다른 매장 관리자는 이 매장 게임을 못 건드림', async () => {
  const ctx = setup();
  await upload(ctx, 'g1', '1080');
  const other = (path, body) => ctx.h(req('POST', path, { token: 'other-admin', body }));
  assert.equal((await other('/api/video/upload-url', { gameId: 'g1', quality: '1080', size: 10 })).status, 404);
  const r = await other('/api/video/delete', { gameId: 'g1' });
  assert.equal(r.status, 200); // 그 매장엔 게임이 없어서 아무것도 안 지움
  assert.ok(ctx.games.docs.get('g1').ruleVideo.q1080);
  assert.equal((await ctx.h(req('GET', '/api/video/play-url', { token: 'other-admin', query: { gameId: 'g1' } }))).status, 404);
});

test('영상 API: R2 연결 전이면 503 (권한 확인은 먼저)', async () => {
  const { h } = setup({ connected: false });
  const r = await h(req('POST', '/api/video/upload-url', { body: { gameId: 'g1', quality: '1080', size: 10 } }));
  assert.equal(r.status, 503);
  assert.equal(r.body.error, 'R2_NOT_CONNECTED');
  assert.equal((await h(req('GET', '/api/video/play-url', { token: 'guest-token', query: { gameId: 'g1' } }))).status, 503);
  assert.equal((await h(req('POST', '/api/video/upload-url', { token: 'guest-token', body: {} }))).status, 403);
});

test('업로드 주소: 입력 검사', async () => {
  const { h } = setup();
  const up = (body) => h(req('POST', '/api/video/upload-url', { body }));
  assert.equal((await up({ gameId: 'g1', quality: '480', size: 10 })).status, 400);
  assert.equal((await up({ gameId: 'a/b', quality: '1080', size: 10 })).status, 400);
  assert.equal((await up({ gameId: 'g1', quality: '1080', size: 0 })).status, 400);
  assert.equal((await up({ gameId: 'g1', quality: '1080', size: MAX_BYTES + 1 })).status, 413);
  assert.equal((await up({ gameId: 'g1', quality: '1080', size: 10, contentType: 'video/webm' })).status, 415);
  assert.equal((await up({ gameId: 'nope', quality: '1080', size: 10 })).status, 404);
  const ok = await up({ gameId: 'g1', quality: '1080', size: 10 });
  assert.equal(ok.status, 200);
  assert.match(ok.body.key, /^rule-videos\/platform6\/g1\/\d+_1080\.mp4$/);
  assert.equal(ok.body.contentType, 'video/mp4');
});

test('올리기 → 확인 → 게임 문서에 기록, 바꾸면 예전 파일 삭제', async () => {
  const ctx = setup();
  const first = await upload(ctx, 'g1', '1080', 5000, { width: 1920, height: 1080, fps: 30, durationSec: 480, videoCodec: 'avc1' });
  assert.equal(first.c.status, 200, JSON.stringify(first.c.body));
  const rv = ctx.games.docs.get('g1').ruleVideo.q1080;
  assert.equal(rv.key, first.up.body.key);
  assert.equal(rv.sizeBytes, 5000); // 크기는 저장소에서 확인한 값
  assert.equal(rv.fps, 30);
  const second = await upload(ctx, 'g1', '1080', 6000);
  assert.equal(second.c.status, 200);
  assert.deepEqual(ctx.storage.removed, [first.up.body.key]);
  assert.equal(ctx.games.docs.get('g1').ruleVideo.q1080.key, second.up.body.key);
});

test('확인: 안 올라간 파일 404, 다른 게임·화질 키는 400', async () => {
  const ctx = setup();
  const r = await ctx.h(req('POST', '/api/video/upload-url', { body: { gameId: 'g1', quality: '1080', size: 10 } }));
  const key = r.body.key;
  assert.equal((await ctx.h(req('POST', '/api/video/confirm', { body: { gameId: 'g1', quality: '1080', key } }))).status, 404);
  ctx.storage.files.set(key, 10);
  assert.equal((await ctx.h(req('POST', '/api/video/confirm', { body: { gameId: 'g2', quality: '1080', key } }))).status, 400);
  assert.equal((await ctx.h(req('POST', '/api/video/confirm', { body: { gameId: 'g1', quality: '720', key } }))).status, 400);
  assert.equal((await ctx.h(req('POST', '/api/video/confirm', { body: { gameId: 'g1', quality: '1080', key: 'rule-videos/g1/../x' } }))).status, 400);
  // 매장 없는 예전 모양 키도 새로 기록하는 건 안 됨
  assert.equal((await ctx.h(req('POST', '/api/video/confirm', { body: { gameId: 'g1', quality: '1080', key: 'rule-videos/g1/1793700000000_1080.mp4' } }))).status, 400);
});

test('145차 확인: 이름만 .mp4인 다른 파일은 415 + 저장소에서 지움', async () => {
  const ctx = setup();
  const r = await ctx.h(req('POST', '/api/video/upload-url', { body: { gameId: 'g1', quality: '1080', size: 10 } }));
  const key = r.body.key;
  ctx.storage.files.set(key, 10);
  ctx.storage.starts.set(key, Buffer.from('<html><script>alert(1)</script>'));
  const c = await ctx.h(req('POST', '/api/video/confirm', { body: { gameId: 'g1', quality: '1080', key } }));
  assert.equal(c.status, 415);
  assert.equal(c.body.error, 'NOT_MP4');
  assert.ok(ctx.storage.removed.includes(key));
  assert.equal(ctx.games.docs.get('g1').ruleVideo, undefined);
});

test('재생 주소: 손님 패드도 받음, 1080·720 둘 다, 재생 횟수 기록', async () => {
  const ctx = setup();
  await upload(ctx, 'g1', '1080', 10, { width: 1920, height: 1080 });
  await upload(ctx, 'g1', '720', 10, { width: 1280, height: 720 });
  const r = await ctx.h(req('GET', '/api/video/play-url', { token: 'guest-token', query: { gameId: 'g1' } }));
  assert.equal(r.status, 200);
  assert.match(r.body.q1080.url, /GET\/rule-videos\/platform6\/g1\/.*_1080\.mp4/);
  assert.match(r.body.q720.url, /_720\.mp4/);
  assert.equal(r.body.q720.height, 720);
  assert.deepEqual(ctx.plays, [['platform6', 'g1', '카탄']]);
  // count=0(화질 바꿀 때 다시 받기)은 안 셈
  await ctx.h(req('GET', '/api/video/play-url', { token: 'guest-token', query: { gameId: 'g1', count: '0' } }));
  assert.equal(ctx.plays.length, 1);
  // 영상 없는 게임 404
  assert.equal((await ctx.h(req('GET', '/api/video/play-url', { token: 'guest-token', query: { gameId: 'g2' } }))).status, 404);
});

test('재생 기록이 실패해도 재생 주소는 줌 (예전 키 모양도 재생됨)', async () => {
  const storage = fakeStorage();
  const games = fakeGames();
  games.docs.get('g1').ruleVideo = { q1080: { key: 'rule-videos/g1/1_1080.mp4' } };
  const video = createVideoApi({ storage, games, stats: { recordPlay: async () => { throw new Error('db down'); } } });
  const r = await video.playUrl({ gameId: 'g1' }, 'platform6');
  assert.ok(r.q1080.url);
});

test('삭제: 화질 하나 또는 전부', async () => {
  const ctx = setup();
  const a = await upload(ctx, 'g1', '1080');
  const b = await upload(ctx, 'g1', '720');
  let r = await ctx.h(req('POST', '/api/video/delete', { body: { gameId: 'g1', quality: '720' } }));
  assert.equal(r.status, 200);
  assert.deepEqual(ctx.storage.removed, [b.up.body.key]);
  assert.ok(ctx.games.docs.get('g1').ruleVideo.q1080);
  r = await ctx.h(req('POST', '/api/video/delete', { body: { gameId: 'g1' } }));
  assert.equal(r.status, 200);
  assert.deepEqual(ctx.storage.removed, [b.up.body.key, a.up.body.key]);
  assert.deepEqual(ctx.games.docs.get('g1').ruleVideo, {});
});

test('손님 재생 요청은 1분에 30번까지', async () => {
  const ctx = setup();
  await upload(ctx, 'g1', '1080');
  for (let i = 0; i < 30; i++) {
    assert.equal((await ctx.h(req('GET', '/api/video/play-url', { token: 'guest-token', query: { gameId: 'g1', count: '0' } }))).status, 200);
  }
  assert.equal((await ctx.h(req('GET', '/api/video/play-url', { token: 'guest-token', query: { gameId: 'g1' } }))).status, 429);
});

test('R2 임시 주소 모양 (서명은 AWS 공식 서명기와 같음을 별도로 확인함)', () => {
  const url = new URL(presignUrl({
    method: 'PUT', accountId: 'acc', bucket: 'b', key: 'rule-videos/한글 ID/1_1080.mp4',
    accessKeyId: 'AK', secretAccessKey: 'SK', expiresIn: 3600, headers: { 'Content-Type': 'video/mp4' },
    now: new Date('2026-11-03T10:15:30Z'),
  }));
  assert.equal(url.host, 'acc.r2.cloudflarestorage.com');
  assert.equal(url.pathname, '/b/rule-videos/%ED%95%9C%EA%B8%80%20ID/1_1080.mp4');
  assert.equal(url.searchParams.get('X-Amz-Credential'), 'AK/20261103/auto/s3/aws4_request');
  assert.equal(url.searchParams.get('X-Amz-SignedHeaders'), 'content-type;host');
  assert.equal(url.searchParams.get('X-Amz-Expires'), '3600');
  assert.match(url.searchParams.get('X-Amz-Signature'), /^[0-9a-f]{64}$/);
});

test('145차 R2 저장소: readStart는 Range 헤더로 앞부분만', async () => {
  let seen = null;
  const s = createR2Storage({
    accountId: 'acc', bucket: 'b', accessKeyId: 'a', secretAccessKey: 's',
    fetchImpl: async (url, opt) => {
      seen = opt;
      return { status: 206, ok: true, headers: new Map(), arrayBuffer: async () => Uint8Array.from([0, 0, 0, 24, 102, 116, 121, 112, 109, 112, 52, 50, 9, 9, 9, 9, 9, 9]).buffer };
    },
  });
  const b = await s.readStart('rule-videos/x/1_1080.mp4', 16);
  assert.equal(seen.method, 'GET');
  assert.equal(seen.headers.range, 'bytes=0-15');
  assert.equal(b.length, 16);
  assert.equal(b.toString('latin1', 4, 8), 'ftyp');
});

test('R2 저장소: 설정이 비면 null(연결 안 됨), HEAD 404면 null', async () => {
  assert.equal(createR2Storage({ accountId: '', bucket: 'b', accessKeyId: 'a', secretAccessKey: 's' }), null);
  const calls = [];
  const s = createR2Storage({
    accountId: 'acc', bucket: 'b', accessKeyId: 'a', secretAccessKey: 's',
    fetchImpl: async (url, opt) => {
      calls.push(opt.method);
      if (opt.method === 'HEAD') return { status: 404, ok: false, headers: new Map() };
      return { status: 204, ok: true, headers: new Map() };
    },
  });
  assert.equal(await s.head('rule-videos/x/1_1080.mp4'), null);
  await s.remove('rule-videos/x/1_1080.mp4');
  assert.deepEqual(calls, ['HEAD', 'DELETE']);
});

// ── 92차: 공용 룰 영상 보관함 ──
function setupShared() {
  const { createMemoryOps } = require('../src/ops');
  const { createMemorySharedVideos } = require('../src/video');
  const storage = fakeStorage();
  const games = fakeGames();
  games.docs.get('g1').geekId = '13'; // 카탄 BGG 13
  games.docs.get('g2').geekId = '148228'; // 스플렌더
  const shared = createMemorySharedVideos();
  const plays = [];
  let t = 1793700000000;
  const video = createVideoApi({ storage, games, shared, stats: { recordPlay: async (s, id, title, b) => plays.push([s, id, title, b]) }, now: () => t++ });
  const h = createHandler({
    ops: createMemoryOps({ password: 'ops-password-1' }),
    bgg: {},
    stores: createMemoryStores({ platform6: { name: '플랫폼6' }, 'other-store': { name: '다른 매장' } }),
    verifyIdToken: fakeVerify,
    createToken: async () => 'x',
    attempts: createMemoryAttempts(),
    video,
  });
  return { h, storage, games, shared, plays };
}

async function sharedUpload(ctx, bggId, quality, size = 2000, title = '카탄') {
  const r = await ctx.h(req('POST', '/api/ops/shared-video/upload-url', { token: 'ops-token', body: { bggId, quality, size, contentType: 'video/mp4' } }));
  assert.equal(r.status, 200, JSON.stringify(r.body));
  ctx.storage.files.set(r.body.key, size);
  const c = await ctx.h(req('POST', '/api/ops/shared-video/confirm', { token: 'ops-token', body: { bggId, quality, key: r.body.key, title, meta: { width: 1920, height: 1080 } } }));
  return { up: r, c };
}

test('공용 영상: 운영자만 올리고, 매장 영상이 없으면 같은 BGG 번호의 공용 영상을 재생', async () => {
  const ctx = setupShared();
  // 운영자 아니면 못 올림
  const no = await ctx.h(req('POST', '/api/ops/shared-video/upload-url', { token: 'admin-token', body: { bggId: '13', quality: '1080', size: 10, contentType: 'video/mp4' } }));
  assert.equal(no.status, 403);
  // BGG 번호 검사
  const bad = await ctx.h(req('POST', '/api/ops/shared-video/upload-url', { token: 'ops-token', body: { bggId: 'abc', quality: '1080', size: 10, contentType: 'video/mp4' } }));
  assert.equal(bad.status, 400);

  const { up, c } = await sharedUpload(ctx, '13', '1080');
  assert.equal(c.status, 200, JSON.stringify(c.body));
  assert.match(up.body.key, /^rule-videos\/_shared\/13\/\d+_1080\.mp4$/);
  assert.equal(ctx.shared.map.get('13').title, '카탄');

  // 다른 BGG 번호 폴더의 키로 확인하면 거절
  const wrong = await ctx.h(req('POST', '/api/ops/shared-video/confirm', { token: 'ops-token', body: { bggId: '148228', quality: '1080', key: up.body.key } }));
  assert.equal(wrong.status, 400);

  // 패드: 카탄(g1)은 매장 영상이 없어도 공용 영상으로 재생
  const play = await ctx.h(req('GET', '/api/video/play-url', { token: 'guest-token', query: { gameId: 'g1' } }));
  assert.equal(play.status, 200, JSON.stringify(play.body));
  assert.equal(play.body.shared, true);
  assert.ok(play.body.q1080.url.includes('rule-videos/_shared/13/'));
  assert.deepEqual(ctx.plays.at(-1).slice(0, 3), ['platform6', 'g1', '카탄']);
  // 스플렌더(g2)는 공용 영상도 없음
  assert.equal((await ctx.h(req('GET', '/api/video/play-url', { token: 'guest-token', query: { gameId: 'g2' } }))).status, 404);

  // 매장 영상이 생기면 매장 영상이 먼저
  const own = await upload(ctx, 'g1', '1080');
  assert.equal(own.c.status, 200, JSON.stringify(own.c.body));
  const play2 = await ctx.h(req('GET', '/api/video/play-url', { token: 'guest-token', query: { gameId: 'g1' } }));
  assert.equal(play2.body.shared, undefined);
  assert.ok(play2.body.q1080.url.includes('rule-videos/platform6/g1/'));

  // 목록·다시 올리면 예전 파일 지움·지우기
  const list = await ctx.h(req('GET', '/api/ops/shared-video/list', { token: 'ops-token' }));
  assert.equal(list.status, 200);
  assert.equal(list.body.videos.length, 1);
  assert.equal(list.body.videos[0].bggId, '13');
  assert.equal(list.body.totalBytes, 2000);
  const again = await sharedUpload(ctx, '13', '1080', 3000, '');
  assert.equal(again.c.status, 200);
  assert.ok(ctx.storage.removed.includes(up.body.key));
  assert.equal(ctx.shared.map.get('13').title, '카탄'); // 이름을 비워 보내면 원래 이름 유지
  const del = await ctx.h(req('POST', '/api/ops/shared-video/delete', { token: 'ops-token', body: { bggId: '13', quality: 'all' } }));
  assert.equal(del.status, 200);
  assert.equal(ctx.shared.map.has('13'), false);
  assert.ok(ctx.storage.removed.includes(again.up.body.key));
});

test('공용 영상: 매장 영상을 공용으로 옮기기 (93차) — 미리 보기, BGG 번호 없음·이미 있음은 건너뜀, 파일은 그대로', async () => {
  const ctx = setupShared();
  ctx.games.docs.set('g3', { title: '번호 없는 게임' });
  ctx.games.listWithVideo = async (store) =>
    store === 'platform6' ? [...ctx.games.docs.entries()].map(([id, d]) => ({ id, ...JSON.parse(JSON.stringify(d)) })).filter((g) => g.ruleVideo && (g.ruleVideo.q1080 || g.ruleVideo.q720)) : [];
  // 매장 영상: 카탄(g1) 1080·720, 스플렌더(g2) 1080, 번호 없는 게임(g3) 1080
  const k1 = (await upload(ctx, 'g1', '1080', 1000)).up.body.key;
  await upload(ctx, 'g1', '720', 500);
  await upload(ctx, 'g2', '1080', 800);
  await upload(ctx, 'g3', '1080', 300);
  // 스플렌더는 이미 공용 영상이 있음
  await sharedUpload(ctx, '148228', '1080', 900, '스플렌더');
  const removedBefore = ctx.storage.removed.length;

  const ops = (body) => ctx.h(req('POST', '/api/ops/shared-video/move-store', { token: 'ops-token', body }));
  assert.equal((await ctx.h(req('POST', '/api/ops/shared-video/move-store', { token: 'admin-token', body: { storeId: 'platform6' } }))).status, 403);
  const dry = await ops({ storeId: 'platform6' });
  assert.equal(dry.status, 200, JSON.stringify(dry.body));
  assert.equal(dry.body.dryRun, true);
  assert.deepEqual(dry.body.moved.map((m) => m.gameId), ['g1']);
  assert.deepEqual(dry.body.moved[0].qualities, ['1080', '720']);
  assert.deepEqual(dry.body.skipped.map((s) => s.gameId).sort(), ['g2', 'g3']);
  assert.ok(ctx.games.docs.get('g1').ruleVideo.q1080, '미리 보기는 아무것도 안 바꿈');
  assert.equal(ctx.shared.map.has('13'), false);

  const run = await ops({ storeId: 'platform6', dryRun: false });
  assert.equal(run.status, 200, JSON.stringify(run.body));
  assert.equal(ctx.shared.map.get('13').q1080.key, k1); // 같은 파일을 그대로 가리킴
  assert.ok(ctx.shared.map.get('13').q720);
  assert.equal(ctx.games.docs.get('g1').ruleVideo.q1080, undefined);
  assert.ok(ctx.games.docs.get('g2').ruleVideo.q1080, '건너뛴 게임은 매장 영상 그대로');
  assert.equal(ctx.storage.removed.length, removedBefore, '파일은 하나도 안 지움');
  // 옮긴 뒤에도 패드 재생은 됨 (공용으로)
  const play = await ctx.h(req('GET', '/api/video/play-url', { token: 'guest-token', query: { gameId: 'g1' } }));
  assert.equal(play.status, 200);
  assert.equal(play.body.shared, true);
  assert.ok(play.body.q1080.url.includes(k1));
  // 한 번 더 돌리면 옮길 것 없음
  const again = await ops({ storeId: 'platform6', dryRun: false });
  assert.equal(again.body.moved.length, 0);
  });

// ── 146차: 매장 인트로 영상 ──
function setupIntro() {
  const { createMemoryOps } = require('../src/ops');
  const { createMemoryIntroVideos } = require('../src/video');
  const storage = fakeStorage();
  const games = fakeGames();
  const intros = createMemoryIntroVideos();
  const plays = [];
  let t = 1793700000000;
  const video = createVideoApi({ storage, games, intros, stats: { recordPlay: async (s, id, title, b) => plays.push([s, id, title, b]) }, now: () => t++ });
  const h = createHandler({
    ops: createMemoryOps({ password: 'ops-password-1' }),
    bgg: {},
    stores: createMemoryStores({ platform6: { name: '플랫폼6' }, 'other-store': { name: '다른 매장' } }),
    verifyIdToken: fakeVerify,
    createToken: async () => 'x',
    attempts: createMemoryAttempts(),
    video,
  });
  return { h, storage, games, intros, plays };
}

async function introUpload(ctx, storeId, { size = 5000, durationSec = 6 } = {}) {
  const r = await ctx.h(req('POST', '/api/ops/intro-video/upload-url', { token: 'ops-token', body: { storeId, size, contentType: 'video/mp4' } }));
  if (r.status !== 200) return { up: r };
  ctx.storage.files.set(r.body.key, size);
  const c = await ctx.h(req('POST', '/api/ops/intro-video/confirm', { token: 'ops-token', body: { storeId, key: r.body.key, meta: { width: 1920, height: 1080, durationSec } } }));
  return { up: r, c };
}

test('146차 인트로: 운영자만, 없는 매장·너무 큰 파일·3~10초 밖은 거절', async () => {
  const ctx = setupIntro();
  const no = await ctx.h(req('POST', '/api/ops/intro-video/upload-url', { token: 'admin-token', body: { storeId: 'platform6', size: 10, contentType: 'video/mp4' } }));
  assert.equal(no.status, 403);
  assert.equal((await introUpload(ctx, 'no-such-store')).up.status, 404);
  assert.equal((await introUpload(ctx, 'platform6', { size: 60 * 1024 * 1024 })).up.status, 413);
  const short = await introUpload(ctx, 'platform6', { durationSec: 1.5 });
  assert.equal(short.c.status, 400);
  assert.equal(short.c.body.error, 'INTRO_LENGTH');
  assert.ok(ctx.storage.removed.includes(short.up.body.key)); // 올라간 파일은 지움
  assert.equal((await introUpload(ctx, 'platform6', { durationSec: 12 })).c.status, 400);
  assert.equal(ctx.intros.map.size, 0);
  // 다른 매장 폴더의 키로 확인하면 거절
  const a = await introUpload(ctx, 'other-store');
  assert.equal(a.c.status, 200, JSON.stringify(a.c.body));
  const wrong = await ctx.h(req('POST', '/api/ops/intro-video/confirm', { token: 'ops-token', body: { storeId: 'platform6', key: a.up.body.key, meta: { durationSec: 5 } } }));
  assert.equal(wrong.status, 400);
});

test('146차 인트로: 올리면 그 매장 재생 주소에만 intro가 붙고, 바꾸면 예전 파일·지우면 기록과 파일 지움', async () => {
  const ctx = setupIntro();
  await upload(ctx, 'g1', '1080', 1000);
  // 인트로 없으면 intro 없음
  const p0 = await ctx.h(req('GET', '/api/video/play-url', { token: 'guest-token', query: { gameId: 'g1' } }));
  assert.equal(p0.status, 200);
  assert.equal(p0.body.intro, undefined);

  const a = await introUpload(ctx, 'platform6', { size: 5000, durationSec: 7.2 });
  assert.equal(a.c.status, 200, JSON.stringify(a.c.body));
  assert.match(a.up.body.key, /^rule-videos\/_intro\/platform6\/\d+_intro\.mp4$/);
  const p1 = await ctx.h(req('GET', '/api/video/play-url', { token: 'guest-token', query: { gameId: 'g1' } }));
  assert.ok(p1.body.intro.url.includes('rule-videos/_intro/platform6/'));
  assert.equal(p1.body.intro.durationSec, 7.2);
  assert.equal(ctx.plays.at(-1)[3], 1000 + 5000); // 전송량 추정에 인트로도

  const list = await ctx.h(req('GET', '/api/ops/intro-video/list', { token: 'ops-token' }));
  assert.equal(list.status, 200);
  assert.equal(list.body.intros.platform6.sizeBytes, 5000);
  assert.ok(list.body.intros.platform6.previewUrl.includes('_intro/platform6/'));

  const b = await introUpload(ctx, 'platform6', { size: 6000, durationSec: 4 });
  assert.equal(b.c.status, 200);
  assert.ok(ctx.storage.removed.includes(a.up.body.key));

  const del = await ctx.h(req('POST', '/api/ops/intro-video/delete', { token: 'ops-token', body: { storeId: 'platform6' } }));
  assert.equal(del.status, 200);
  assert.equal(ctx.intros.map.has('platform6'), false);
  assert.ok(ctx.storage.removed.includes(b.up.body.key));
  const p2 = await ctx.h(req('GET', '/api/video/play-url', { token: 'guest-token', query: { gameId: 'g1' } }));
  assert.equal(p2.body.intro, undefined);
});

test('146차 인트로: 기록을 못 읽어도 룰 영상 재생 주소는 줌', async () => {
  const ctx = setupIntro();
  await upload(ctx, 'g1', '1080', 1000);
  ctx.intros.get = async () => { throw new Error('firestore down'); };
  const p = await ctx.h(req('GET', '/api/video/play-url', { token: 'guest-token', query: { gameId: 'g1' } }));
  assert.equal(p.status, 200);
  assert.equal(p.body.intro, undefined);
  assert.ok(p.body.q1080.url);
});

test('157차 목차: 검사 — 시간 순 정렬, 빈 제목·같은 시간·영상 길이 넘음·너무 많음은 거절', () => {
  const { cleanChapters, MAX_CHAPTERS } = require('../src/video');
  assert.deepEqual(cleanChapters([{ t: 0, title: '준비' }, { t: 75.04, title: ' 게임  진행 ' }], 300),
    [{ t: 0, title: '준비' }, { t: 75, title: '게임 진행' }]);
  assert.deepEqual(cleanChapters(null), []);
  const bad = (v, d) => assert.throws(() => cleanChapters(v, d), (e) => e.status === 400);
  // 166차: 순서가 뒤바뀌면 정렬하지 않고 거절 (몇 번째인지)
  assert.throws(() => cleanChapters([{ t: 0, title: 'a' }, { t: 90, title: 'b' }, { t: 60, title: 'c' }]),
    (e) => e.code === 'CHAPTER_ORDER' && /3번째/.test(e.message));
  bad('0:00 준비');
  bad([{ t: 0, title: '' }]);
  bad([{ t: -1, title: 'a' }]);
  bad([{ t: 10, title: 'a' }, { t: 10, title: 'b' }]);
  bad([{ t: 300, title: '끝' }], 300);
  bad([{ t: 0, title: 'x'.repeat(41) }]);
  bad(Array.from({ length: MAX_CHAPTERS + 1 }, (_, i) => ({ t: i, title: `${i}` })));
});

test('157차 목차: 매장 영상 — 관리자만 저장, 번역 붙여 재생 주소에 같이, 같은 제목은 다시 번역 안 함, 영상 다 지우면 목차도', async () => {
  const storage = fakeStorage();
  const games = fakeGames();
  const asked = [];
  const translator = async (texts, target) => { asked.push([target, ...texts]); return texts.map((t) => `${target}:${t}`); };
  let t = 1793700000000;
  const video = createVideoApi({ storage, games, translator, now: () => t++ });
  const h = createHandler({
    bgg: {}, stores: createMemoryStores({ platform6: { name: '플랫폼6' } }), verifyIdToken: fakeVerify,
    createToken: async () => 'x', attempts: createMemoryAttempts(), video,
  });
  const ctx = { h, storage, games };
  const save = (chapters, token = 'admin-token') => h(req('POST', '/api/video/chapters', { token, body: { gameId: 'g1', chapters } }));
  // 영상이 없으면 404, 손님은 403
  assert.equal((await save([{ t: 0, title: '준비' }])).status, 404);
  await upload(ctx, 'g1', '1080', 1000, { durationSec: 200 });
  assert.equal((await save([{ t: 0, title: '준비' }], 'guest-token')).status, 403);
  assert.equal((await save([{ t: 250, title: '끝' }])).status, 400); // 영상 길이(200초) 넘음

  const r = await save([{ t: 0, title: '준비' }, { t: 60, title: '진행' }]);
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.equal(r.body.translated, true);
  assert.ok(games.docs.get('g1').ruleVideo.chaptersAt instanceof Date); // 166차
  assert.deepEqual(games.docs.get('g1').ruleVideo.chapters[1], { t: 60, title: '진행', tr: { en: 'en:진행', zh: 'zh-CN:진행', ja: 'ja:진행' } });
  const play = await h(req('GET', '/api/video/play-url', { token: 'guest-token', query: { gameId: 'g1' } }));
  assert.equal(play.body.chapters.length, 2);
  assert.equal(play.body.chapters[0].tr.en, 'en:준비');

  // 제목 하나만 바꾸면 그것만 번역
  asked.length = 0;
  await save([{ t: 0, title: '준비' }, { t: 90, title: '점수 계산' }]);
  assert.deepEqual(asked.map((a) => a.slice(1)), [['점수 계산'], ['점수 계산'], ['점수 계산']]);

  // 번역이 실패해도 저장은 됨 (패드는 한국어)
  const v2 = createVideoApi({ storage, games, translator: async () => { throw new Error('off'); } });
  const r2 = await v2.setChapters({ gameId: 'g1', chapters: [{ t: 5, title: '새 제목' }] }, 'platform6');
  assert.equal(r2.translated, false);
  assert.deepEqual(games.docs.get('g1').ruleVideo.chapters, [{ t: 5, title: '새 제목' }]);

  // 빈 목차 = 지우기, 영상을 전부 지우면 목차도 지움
  await save([]);
  assert.equal(games.docs.get('g1').ruleVideo.chapters, undefined);
  assert.equal(games.docs.get('g1').ruleVideo.chaptersAt, undefined);
  await save([{ t: 0, title: '준비' }]);
  await h(req('POST', '/api/video/delete', { body: { gameId: 'g1', quality: 'all' } }));
  assert.equal(games.docs.get('g1').ruleVideo.chapters, undefined);
});

test('157차 목차: 공용 영상 — 운영자만, 목록·재생에 나오고, 매장 영상을 공용으로 옮기면 목차도 옮김', async () => {
  const ctx = setupShared();
  await sharedUpload(ctx, '13', '1080');
  const save = (bggId, chapters, token = 'ops-token') => ctx.h(req('POST', '/api/ops/shared-video/chapters', { token, body: { bggId, chapters } }));
  assert.equal((await save('13', [{ t: 0, title: '준비' }], 'admin-token')).status, 403);
  assert.equal((await save('999', [{ t: 0, title: '준비' }])).status, 404);
  const r = await save('13', [{ t: 0, title: '준비' }, { t: 30, title: '진행' }]);
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.equal(r.body.translated, false); // 번역기 없음
  const list = await ctx.h(req('GET', '/api/ops/shared-video/list', { token: 'ops-token' }));
  assert.equal(list.body.videos[0].chapters.length, 2);
  assert.match(list.body.videos[0].chaptersAt, /^\d{4}-/); // 166차
  const play = await ctx.h(req('GET', '/api/video/play-url', { token: 'guest-token', query: { gameId: 'g1' } }));
  assert.deepEqual(play.body.chapters, [{ t: 0, title: '준비' }, { t: 30, title: '진행' }]);

  // 스플렌더(g2) 매장 영상 + 목차 → 공용으로 옮기기
  ctx.games.listWithVideo = async () => [...ctx.games.docs.entries()].map(([id, d]) => ({ id, ...JSON.parse(JSON.stringify(d)) }))
    .filter((g) => g.ruleVideo && (g.ruleVideo.q1080 || g.ruleVideo.q720));
  await upload(ctx, 'g2', '1080');
  ctx.games.docs.get('g2').ruleVideo.chapters = [{ t: 0, title: '규칙' }];
  const mv = await ctx.h(req('POST', '/api/ops/shared-video/move-store', { token: 'ops-token', body: { storeId: 'platform6', dryRun: false } }));
  assert.equal(mv.status, 200, JSON.stringify(mv.body));
  assert.deepEqual(ctx.shared.map.get('148228').chapters, [{ t: 0, title: '규칙' }]);
  assert.equal(ctx.games.docs.get('g2').ruleVideo.chapters, undefined);
});

// ── 186차 외국어 자막 ──
const VTT = (lang, end = '00:00:04.000') => `WEBVTT\n\n1\n00:00:00.000 --> ${end}\n${lang} hello\n\n2\n00:00:04.000 --> 00:00:08.500\n${lang} bye\n`;

test('186차 자막: 검사 — WebVTT 아님·줄 없음·끝이 시작보다 빠름·영상보다 김·너무 큼은 거절, BOM·CRLF 정리', () => {
  const { cleanVtt } = require('../src/video');
  const ok = cleanVtt('\uFEFF' + VTT('en').replace(/\n/g, '\r\n'), 60, 'en');
  assert.equal(ok.cues, 2);
  assert.ok(ok.text.startsWith('WEBVTT\n') && !ok.text.includes('\r'));
  assert.equal(cleanVtt('WEBVTT\n\n01:00:00.000 --> 01:00:01.000\nx', null, 'en').cues, 1); // 시 단위·길이 모르면 검사 안 함
  const code = (fn) => { try { fn(); return null; } catch (e) { return e.code; } };
  assert.equal(code(() => cleanVtt('1\n00:00:00.000 --> 00:00:01.000\nx', 60, 'en')), 'NOT_VTT');
  assert.equal(code(() => cleanVtt('WEBVTT\n\n', 60, 'en')), 'EMPTY_SUBTITLE');
  assert.equal(code(() => cleanVtt('WEBVTT\n\n00:00:05.000 --> 00:00:01.000\nx', 60, 'zh')), 'INVALID_SUBTITLE');
  assert.equal(code(() => cleanVtt(VTT('ja', '00:01:10.000'), 60, 'ja')), 'SUBTITLE_TOO_LONG');
  assert.equal(code(() => cleanVtt('WEBVTT\n' + 'x'.repeat(300 * 1024), 60, 'en')), 'SUBTITLE_TOO_LARGE');
  assert.equal(code(() => cleanVtt(123, 60, 'en')), 'INVALID_SUBTITLE');
});

test('186차 자막: 매장 영상 — 관리자만, 영상 먼저, R2에 올리고 재생 주소에 같이, 바꾸면 예전 파일 지움, 영상 다 지우면 자막도', async () => {
  const ctx = setup();
  const save = (gameId, subs, token = 'admin-token') => ctx.h(req('POST', '/api/video/subtitles', { token, body: { gameId, subs } }));
  assert.equal((await save('g1', { en: VTT('en') }, 'guest-token')).status, 403);
  assert.equal((await save('g1', { en: VTT('en') })).status, 404); // 영상 없음
  await upload(ctx, 'g1', '1080', 1000, { durationSec: 60 });
  assert.equal((await save('g1', { ko: VTT('ko') })).status, 400); // 모르는 언어
  assert.equal((await save('g1', { en: VTT('en', '00:01:30.000') })).status, 400); // 영상(60초)보다 김
  const r = await save('g1', { en: VTT('en'), zh: VTT('zh'), ja: VTT('ja') });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.deepEqual(r.body.subtitles.langs, ['en', 'zh', 'ja']);
  assert.deepEqual(r.body.subtitles.cues, { en: 2, zh: 2, ja: 2 });
  const keys = [...ctx.storage.texts.keys()];
  assert.equal(keys.length, 3);
  for (const k of keys) assert.match(k, /^rule-videos\/platform6\/g1\/\d+_sub_(en|zh|ja)\.vtt$/);
  assert.equal(ctx.storage.texts.get(keys[0]).ct, 'text/vtt; charset=utf-8');
  const rec = ctx.games.docs.get('g1').ruleVideo.subs;
  assert.equal(rec.base, 'rule-videos/platform6/g1/');
  assert.equal(Object.keys(rec).includes('en'), false); // 키를 따로 안 적음(작게)

  const play = await ctx.h(req('GET', '/api/video/play-url', { token: 'guest-token', query: { gameId: 'g1', count: '0' } }));
  assert.equal(play.status, 200);
  assert.deepEqual(Object.keys(play.body.subtitles), ['en', 'zh', 'ja']);
  assert.ok(play.body.subtitles.ja.includes('_sub_ja.vtt'));

  // 영어만 다시 → 예전 세 파일 지우고 영어 하나
  const r2 = await save('g1', { en: VTT('en2') });
  assert.equal(r2.status, 200);
  assert.deepEqual(r2.body.subtitles.langs, ['en']);
  for (const k of keys) assert.ok(ctx.storage.removed.includes(k));
  assert.equal(ctx.storage.texts.size, 1);
  // 영상 다 지우면 자막 기록·파일도
  const enKey = [...ctx.storage.texts.keys()][0];
  await ctx.h(req('POST', '/api/video/delete', { body: { gameId: 'g1', quality: 'all' } }));
  assert.equal(ctx.games.docs.get('g1').ruleVideo.subs, undefined);
  assert.ok(ctx.storage.removed.includes(enKey));
  // 빈 subs = 자막 지우기
  await upload(ctx, 'g1', '1080');
  await save('g1', { en: VTT('en') });
  const off = await save('g1', {});
  assert.equal(off.body.subtitles, null);
  assert.equal(ctx.games.docs.get('g1').ruleVideo.subs, undefined);
  assert.equal(ctx.storage.texts.size, 0);
  const play2 = await ctx.h(req('GET', '/api/video/play-url', { token: 'guest-token', query: { gameId: 'g1', count: '0' } }));
  assert.equal(play2.body.subtitles, undefined);
});

test('186차 자막: 공용 영상 — 운영자만, 목록·재생에 나오고, 공용 영상 지우면 자막 파일도, 매장 → 공용 옮기면 자막도', async () => {
  const ctx = setupShared();
  const save = (bggId, subs, token = 'ops-token') => ctx.h(req('POST', '/api/ops/shared-video/subtitles', { token, body: { bggId, subs } }));
  assert.equal((await save('13', { en: VTT('en') })).status, 404);
  await sharedUpload(ctx, '13', '1080');
  assert.equal((await save('13', { en: VTT('en') }, 'admin-token')).status, 403);
  const r = await save('13', { en: VTT('en'), ja: VTT('ja') });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  for (const k of ctx.storage.texts.keys()) assert.match(k, /^rule-videos\/_shared\/13\/\d+_sub_(en|ja)\.vtt$/);
  const list = await ctx.h(req('GET', '/api/ops/shared-video/list', { token: 'ops-token' }));
  assert.deepEqual(list.body.videos[0].subtitles.langs, ['en', 'ja']);
  const play = await ctx.h(req('GET', '/api/video/play-url', { token: 'guest-token', query: { gameId: 'g1', count: '0' } }));
  assert.equal(play.body.shared, true);
  assert.deepEqual(Object.keys(play.body.subtitles), ['en', 'ja']);
  const subKeys = [...ctx.storage.texts.keys()];
  await ctx.h(req('POST', '/api/ops/shared-video/delete', { token: 'ops-token', body: { bggId: '13', quality: 'all' } }));
  for (const k of subKeys) assert.ok(ctx.storage.removed.includes(k));

  // 스플렌더(g2) 매장 영상 + 자막 → 공용으로 옮기면 자막 기록도 옮김(파일은 그대로)
  ctx.games.listWithVideo = async () => [...ctx.games.docs.entries()].map(([id, d]) => ({ id, ...JSON.parse(JSON.stringify(d)) }))
    .filter((g) => g.ruleVideo && (g.ruleVideo.q1080 || g.ruleVideo.q720));
  await upload(ctx, 'g2', '1080');
  assert.equal((await ctx.h(req('POST', '/api/video/subtitles', { body: { gameId: 'g2', subs: { zh: VTT('zh') } } }))).status, 200);
  const mv = await ctx.h(req('POST', '/api/ops/shared-video/move-store', { token: 'ops-token', body: { storeId: 'platform6', dryRun: false } }));
  assert.equal(mv.status, 200, JSON.stringify(mv.body));
  assert.equal(ctx.shared.map.get('148228').subs.base, 'rule-videos/platform6/g2/');
  assert.equal(ctx.games.docs.get('g2').ruleVideo.subs, undefined);
  const play2 = await ctx.h(req('GET', '/api/video/play-url', { token: 'guest-token', query: { gameId: 'g2', count: '0' } }));
  assert.ok(play2.body.subtitles.zh.includes('rule-videos/platform6/g2/'));
});

test('186차 R2 저장소: put은 content-type을 서명하고 같이 보냄', async () => {
  const calls = [];
  const s = createR2Storage({ accountId: 'acc', bucket: 'b', accessKeyId: 'k', secretAccessKey: 's',
    fetchImpl: async (url, init) => { calls.push([url, init]); return { ok: true, status: 200 }; } });
  await s.put('rule-videos/_shared/13/1_sub_en.vtt', 'WEBVTT\n', 'text/vtt; charset=utf-8');
  assert.equal(calls[0][1].method, 'PUT');
  assert.equal(calls[0][1].headers['content-type'], 'text/vtt; charset=utf-8');
  assert.equal(calls[0][1].body, 'WEBVTT\n');
  assert.match(calls[0][0], /X-Amz-SignedHeaders=content-type%3Bhost/);
});


test('338차 자막: 손님 폰 요청(guest)이면 자막 글자를 서버가 받아 같이 줌(CORS 불필요) — 패드 응답은 예전 그대로', async () => {
  const ctx = setup();
  await upload(ctx, 'g1', '1080', 1000, { durationSec: 60 });
  const save = (subs) => ctx.h(req('POST', '/api/video/subtitles', { token: 'admin-token', body: { gameId: 'g1', subs } }));
  assert.equal((await save({ en: VTT('en'), zh: VTT('zh') })).status, 200);
  const g = await ctx.video.playUrl({ gameId: 'g1', count: '0' }, 'platform6', { guest: true });
  assert.deepEqual(Object.keys(g.subtitleText).sort(), ['en', 'zh']);
  assert.ok(g.subtitleText.en.startsWith('WEBVTT'));
  assert.equal(g.subtitles, undefined);
  // 패드(guest 아님)는 주소만
  const pad = await ctx.video.playUrl({ gameId: 'g1', count: '0' }, 'platform6');
  assert.deepEqual(Object.keys(pad.subtitles).sort(), ['en', 'zh']);
  assert.equal(pad.subtitleText, undefined);
  // 한 파일을 못 받아도 나머지는 줌, 다 못 받으면 필드 없음
  const zhKey = [...ctx.storage.texts.keys()].find((k) => k.endsWith('_sub_zh.vtt'));
  ctx.storage.texts.delete(zhKey);
  const g2 = await ctx.video.playUrl({ gameId: 'g1', count: '0' }, 'platform6', { guest: true });
  assert.deepEqual(Object.keys(g2.subtitleText), ['en']);
  ctx.storage.texts.clear();
  const g3 = await ctx.video.playUrl({ gameId: 'g1', count: '0' }, 'platform6', { guest: true });
  assert.equal(g3.subtitleText, undefined);
});

test('348차 BGG 연결: 같은 영상을 다른 판 BGG 번호가 같이 씀 — 재생·목록·막는 것들·원래 영상이 바뀌면 따라감·지우면 연결도 사라짐', async () => {
  const ctx = setupShared();
  ctx.games.docs.get('g2').geekId = '2011'; // 판이 다른 게임(예: 2011판)
  ctx.games.docs.get('g1').geekId = '13';
  const alias = (body, token = 'ops-token') => ctx.h(req('POST', '/api/ops/shared-video/alias', { token, body }));
  const unalias = (body) => ctx.h(req('POST', '/api/ops/shared-video/alias-remove', { token: 'ops-token', body }));
  const playOf = (gameId) => ctx.h(req('GET', '/api/video/play-url', { token: 'guest-token', query: { gameId } }));

  // 영상이 없는 번호로는 연결 못 함 · 운영자만 · 같은 번호 거절 · 숫자 아님 거절
  assert.equal((await alias({ bggId: '13', aliasId: '2011' })).status, 404);
  await sharedUpload(ctx, '13', '1080', 2000, '카탄');
  assert.equal((await alias({ bggId: '13', aliasId: '2011' }, 'admin-token')).status, 403);
  assert.equal((await alias({ bggId: '13', aliasId: '13' })).status, 400);
  assert.equal((await alias({ bggId: '13', aliasId: 'x' })).status, 400);
  assert.equal((await playOf('g2')).status, 404); // 연결 전엔 g2에 영상 없음

  // 연결 → g2(2011판)도 같은 영상(같은 파일)으로 재생
  const ok = await alias({ bggId: '13', aliasId: '2011' });
  assert.equal(ok.status, 200, JSON.stringify(ok.body));
  assert.equal(ctx.shared.map.get('2011').aliasOf, '13');
  const play = await playOf('g2');
  assert.equal(play.status, 200, JSON.stringify(play.body));
  assert.equal(play.body.shared, true);
  assert.ok(play.body.q1080.url.includes('rule-videos/_shared/13/'));

  // 목록: 원래 번호 한 줄에 aliases, 용량은 한 번만
  const list = await ctx.h(req('GET', '/api/ops/shared-video/list', { token: 'ops-token' }));
  assert.equal(list.body.videos.length, 1);
  assert.deepEqual(list.body.videos[0].aliases, ['2011']);
  assert.equal(list.body.totalBytes, 2000);

  // 연결된 번호는 직접 올리기·목차·자막·지우기·다른 번호의 연결 대상이 될 수 없음
  const blocked = [
    await ctx.h(req('POST', '/api/ops/shared-video/upload-url', { token: 'ops-token', body: { bggId: '2011', quality: '1080', size: 10, contentType: 'video/mp4' } })),
    await ctx.h(req('POST', '/api/ops/shared-video/chapters', { token: 'ops-token', body: { bggId: '2011', chapters: [{ t: 0, title: '규칙' }] } })),
    await ctx.h(req('POST', '/api/ops/shared-video/delete', { token: 'ops-token', body: { bggId: '2011', quality: 'all' } })),
    await alias({ bggId: '2011', aliasId: '2019' }),
  ];
  for (const r of blocked) assert.equal(r.status, 409, JSON.stringify(r.body));
  assert.ok(ctx.shared.map.has('13'));

  // 따로 올린 영상이 있는 번호에는 연결 못 함
  await sharedUpload(ctx, '2019', '1080', 500, '다른 영상');
  const dup = await alias({ bggId: '13', aliasId: '2019' });
  assert.equal(dup.status, 409);
  assert.equal(ctx.shared.map.get('2019').aliasOf, undefined);

  // 원래 영상에 목차를 넣으면 연결된 번호 사본도 따라감
  const ch = await ctx.h(req('POST', '/api/ops/shared-video/chapters', { token: 'ops-token', body: { bggId: '13', chapters: [{ t: 0, title: '준비' }] } }));
  assert.equal(ch.status, 200, JSON.stringify(ch.body));
  assert.equal(ctx.shared.map.get('2011').chapters[0].title, '준비');
  assert.equal((await playOf('g2')).body.chapters[0].title, '준비');

  // 연결 풀기 → 다시 영상 없음. 원래 영상은 그대로
  assert.equal((await unalias({ aliasId: '2011' })).status, 200);
  assert.equal(ctx.shared.map.has('2011'), false);
  assert.equal((await playOf('g2')).status, 404);
  assert.equal((await unalias({ aliasId: '2011' })).status, 404); // 이미 풀림
  assert.equal((await unalias({ aliasId: '13' })).status, 404); // 연결 번호가 아님
  assert.equal((await playOf('g1')).status, 200);

  // 다시 연결한 뒤 원래 영상을 다 지우면 연결도 같이 사라짐 (남은 연결이 영상 있는 것처럼 보이지 않게)
  await alias({ bggId: '13', aliasId: '2011' });
  assert.equal((await ctx.h(req('POST', '/api/ops/shared-video/delete', { token: 'ops-token', body: { bggId: '13', quality: 'all' } }))).status, 200);
  assert.equal(ctx.shared.map.has('2011'), false);
  assert.equal((await playOf('g2')).status, 404);
});

test('349차 매장별 영상 현황: 게임을 공용·연결·매장·없음·BGG 번호 없음으로 나누고, 영상 없는 게임엔 이름이 비슷한 공용 영상을 추천', async () => {
  const { normTitle } = require('../src/video');
  assert.equal(normTitle('버건디의 성 (2019)'), normTitle('버건디의 성 2판'));
  assert.equal(normTitle('Castles of Burgundy: Deluxe Edition'), normTitle('castles of burgundy'));
  const ctx = setupShared();
  const rows = [
    ['a', { title: '버건디의 성', geekId: '84876' }], // 공용 영상 있음
    ['b', { title: '버건디의 성 2판', geekId: '2019' }], // 영상 없음 → 추천
    ['c', { title: '카탄', geekId: '13' }], // 연결 번호
    ['d', { title: '스플렌더', geekId: '148228', ruleVideo: { q1080: { key: 'rule-videos/platform6/d/x.mp4' } } }], // 매장 영상
    ['e', { title: '이름없는게임' }], // BGG 번호 없음
    ['f', { title: '숨김 게임', geekId: '1', isAvailable: false }],
    ['g', { title: '완전 다른 게임', geekId: '777' }], // 영상 없음 · 추천 없음
  ];
  ctx.games.listAll = async () => rows.map(([id, d]) => ({ id, ...d }));
  await sharedUpload(ctx, '84876', '1080', 2000, '버건디의 성');
  await sharedUpload(ctx, '13', '1080', 2000, '카탄 원본');
  assert.equal((await ctx.h(req('POST', '/api/ops/shared-video/alias', { token: 'ops-token', body: { bggId: '13', aliasId: '9999' } }))).status, 200);
  rows[2][1].geekId = '9999';
  const call = (body, token = 'ops-token') => ctx.h(req('POST', '/api/ops/shared-video/store-status', { token, body }));
  assert.equal((await call({ storeId: 'platform6' }, 'admin-token')).status, 403);
  const r = await call({ storeId: 'platform6' });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.deepEqual(r.body.counts, { shared: 1, alias: 1, own: 1, none: 2, noBgg: 1 });
  assert.equal(r.body.hiddenSkipped, 1);
  assert.equal(r.body.total, 6);
  assert.equal(r.body.groups.alias[0].primary, '13');
  const b = r.body.groups.none.find((x) => x.id === 'b');
  assert.deepEqual(b.suggestions, [{ bggId: '84876', title: '버건디의 성' }]);
  assert.deepEqual(r.body.groups.none.find((x) => x.id === 'g').suggestions, []);
});

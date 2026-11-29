// 룰 영상 한꺼번에 올리기 (공용 룰 영상, 2026-11-29)
// 게임별 폴더에서 TTS 완성본을 골라 BGG 번호와 짝지은 뒤 공용 룰 영상(운영자)으로 올림.
//   node tools/rule_video_upload.mjs --root "<룰 설명 영상 폴더>" [--go] [--only 게임1,게임2]
//   --go 없으면 미리 보기만(아무것도 안 올림). --only는 시험용으로 몇 개만.
// 고르는 규칙: <게임>/영상결과물/완성본/ 안의 *_TTS_1080p*.mp4 · *_TTS_720p*.mp4 만 (TTS 안 입힌 파일은 앞 10초
//   「여기부분은짜르세요」가 남아 있어서 안 올림). 버전이 높은 것(v3 > v2 > 없음) → 뒤 번호(_2)가 큰 것 → 최근 것.
//   720p는 고른 1080p와 같은 버전만 짝으로 씀.
// 짝짓기: 손님 패드와 같은 게임 목록(stores/<매장>/games)의 이름과 폴더 이름(띄어쓰기·기호 무시)으로 BGG 번호를 찾음.
//   못 찾거나 헷갈리면 "룰 영상 게임 짝.txt"에 직접 적기.
// 157차 목차: 게임 폴더(또는 영상결과물/완성본)에 "목차.txt"가 있으면 공용 영상 목차도 올림 (손님 패드 재생바 구간 표시)
//   한 줄에 하나 "0:00 게임 소개" / "1:25 - 준비하기" (유튜브 설명란 목차 모양, '#' 줄은 메모). 서버 목차와 같으면 건너뜀
// 서버: /api/ops/login → 커스텀 토큰 → Firebase ID 토큰 → /api/ops/shared-video/upload-url · R2 PUT · confirm
import fs from 'node:fs';
import path from 'node:path';
import https from 'node:https';
import http from 'node:http';
import { spawnSync } from 'node:child_process';
import readline from 'node:readline';
import { fileURLToPath } from 'node:url';

const API = process.env.GODORI_API || 'https://godori-pad.web.app';
const FIRESTORE = process.env.GODORI_FIRESTORE ||
  'https://firestore.googleapis.com/v1/projects/platform6-boardpad/databases/(default)/documents';
const AUTH = process.env.GODORI_AUTH || 'https://identitytoolkit.googleapis.com/v1';
const TOKEN = process.env.GODORI_TOKEN || 'https://securetoken.googleapis.com/v1';
const WEB_KEY = 'AIzaSyBhoce8Bguh7qXj8hHOL7-sWYcp8IBm5a8'; // 웹 앱 공개 키 (lib/firebase_options.dart)
const REFERER = 'https://godori-ops.web.app/';
const MAX_BYTES = 700 * 1024 * 1024; // 서버 video.js MAX_BYTES와 같게
const SKIP_DIRS = new Set(['업로드용', 'Claude outputs', '게임 보조 종이들']);

// ── 인자 ──
const args = process.argv.slice(2);
const opt = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : null; };
const ROOT = opt('--root') || 'C:\\Users\\doyus\\Desktop\\룰 설명 영상';
const STORE = opt('--store') || 'platform6';
const GO = args.includes('--go');
const ONLY = (opt('--only') || '').split(',').map((s) => s.trim()).filter(Boolean);
const OUT_DIR = opt('--out') || path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const PAIR_FILE = path.join(OUT_DIR, '룰 영상 게임 짝.txt');
const LOG_FILE = path.join(OUT_DIR, '룰 영상 업로드 기록.json');
const REPORT_FILE = path.join(OUT_DIR, '룰 영상 업로드 결과.txt');
const TMP_DIR = path.join(OUT_DIR, '_룰영상_임시');

const norm = (s) => String(s || '').normalize('NFC').toLowerCase().replace(/[\s\-_:·.,!?'"’()\[\]~&+]/g, '');
const mb = (n) => (n / 1024 / 1024).toFixed(1) + 'MB';

// ── 1. 폴더에서 영상 고르기 ──
function parseName(file) {
  // <이름>_룰설명[_v2]_TTS_<1080|720>p[_2].mp4
  const m = /_룰설명(?:_v(\d+))?_TTS_(1080|720)p(?:_(\d+))?\.mp4$/i.exec(file);
  if (!m) return null;
  return { ver: Number(m[1] || 1), quality: m[2], n: Number(m[3] || 1), stem: file.slice(0, m.index) + '_룰설명' + (m[1] ? `_v${m[1]}` : '') };
}

function pickFiles(gameDir) {
  const dir = path.join(gameDir, '영상결과물', '완성본');
  if (!fs.existsSync(dir)) return { reason: '영상결과물/완성본 폴더 없음' };
  const all = fs.readdirSync(dir).filter((f) => /\.mp4$/i.test(f));
  const list = all.map((f) => ({ f, p: parseName(f), st: fs.statSync(path.join(dir, f)) })).filter((x) => x.p);
  if (!list.length) return { reason: all.length ? 'TTS 입힌 완성본 없음 (TTS 전 파일만 있음)' : '완성본 mp4 없음' };
  const rank = (a, b) => b.p.ver - a.p.ver || b.p.n - a.p.n || b.st.mtimeMs - a.st.mtimeMs;
  const of = (q) => list.filter((x) => x.p.quality === q).sort(rank);
  const best1080 = of('1080')[0] || null;
  const ver = best1080 ? best1080.p.ver : of('720')[0].p.ver;
  const best720 = of('720').filter((x) => x.p.ver === ver)[0] || null;
  const pack = (x) => x && { path: path.join(dir, x.f), name: x.f, size: x.st.size, mtimeMs: x.st.mtimeMs };
  const notes = [];
  if (!best1080) notes.push('1080p 없음 — 720p만');
  if (best1080 && !best720) notes.push('같은 버전 720p 없음 — 1080p만');
  const older = list.filter((x) => x.p.ver < ver).length;
  if (older) notes.push(`예전 버전 ${older}개는 안 씀`);
  return { q1080: pack(best1080), q720: pack(best720), ver, notes };
}

// ── 2. 게임 목록(공개 읽기) ──
async function getJson(url, init = {}) {
  const res = await fetch(url, { ...init, headers: { referer: REFERER, ...(init.headers || {}) } });
  const text = await res.text();
  let body = {};
  try { body = JSON.parse(text); } catch {}
  if (!res.ok) {
    const msg = body.message || (body.error && (body.error.message || body.error)) || text.slice(0, 200);
    const e = new Error(`${msg} (${res.status})`); e.status = res.status; throw e;
  }
  return body;
}

async function loadGames() {
  const out = [];
  let page = '';
  do {
    const u = `${FIRESTORE}/stores/${STORE}/games?pageSize=300&mask.fieldPaths=title&mask.fieldPaths=geekId&key=${WEB_KEY}` + (page ? `&pageToken=${encodeURIComponent(page)}` : '');
    const r = await getJson(u);
    for (const d of r.documents || []) {
      const f = d.fields || {};
      const val = (x) => x && (x.stringValue ?? x.integerValue ?? x.doubleValue ?? null);
      const geek = String(val(f.geekId) ?? '').trim();
      out.push({ id: d.name.split('/').pop(), title: String(val(f.title) || ''), geekId: /^\d{1,9}$/.test(geek) ? geek : null });
    }
    page = r.nextPageToken || '';
  } while (page);
  return out;
}

// "룰 영상 게임 짝.txt": 폴더이름 = BGG번호  /  폴더이름 = 건너뛰기
function loadPairs() {
  if (!fs.existsSync(PAIR_FILE)) {
    fs.writeFileSync(PAIR_FILE, [
      '# 룰 영상 게임 짝 — 자동으로 못 찾거나 잘못 찾은 게임만 적으세요.',
      '# 한 줄에 하나:  폴더 이름 = BGG 번호      (예: 덤불속 = 154203)',
      '#               폴더 이름 = 건너뛰기      (이 게임은 안 올림)',
      '# BGG 번호는 boardgamegeek.com 게임 주소의 숫자(/boardgame/<숫자>/...)',
      '',
    ].join('\r\n'), 'utf8');
  }
  const map = new Map();
  for (const line of fs.readFileSync(PAIR_FILE, 'utf8').replace(/^\uFEFF/, '').split(/\r?\n/)) {
    const t = line.trim();
    if (!t || t.startsWith('#')) continue;
    const i = t.lastIndexOf('=');
    if (i < 0) continue;
    map.set(norm(t.slice(0, i)), t.slice(i + 1).trim());
  }
  return map;
}

function matchGame(folder, games, pairs) {
  const key = norm(folder);
  if (pairs.has(key)) {
    const v = pairs.get(key);
    if (/^건너뛰기$|^skip$/i.test(v)) return { skip: '짝 파일에서 건너뛰기' };
    if (!/^\d{1,9}$/.test(v)) return { problem: `짝 파일 값이 BGG 번호가 아님: ${v}` };
    const g = games.find((x) => x.geekId === v);
    return { bggId: v, title: g ? g.title : folder, how: '짝 파일' };
  }
  const exact = games.filter((g) => norm(g.title) === key);
  const ids = [...new Set(exact.map((g) => g.geekId).filter(Boolean))];
  if (exact.length && ids.length === 1) return { bggId: ids[0], title: exact[0].title, how: '이름 같음' };
  if (exact.length && !ids.length) return { problem: `게임 목록의 '${exact[0].title}'에 BGG 번호가 없음` };
  if (ids.length > 1) return { problem: `같은 이름 게임이 BGG 번호 ${ids.join('·')}로 여러 개` };
  const near = games.filter((g) => g.geekId && norm(g.title) && (norm(g.title).includes(key) || key.includes(norm(g.title))));
  if (near.length) return { problem: `이름이 딱 맞는 게임 없음 — 비슷한 것: ${near.slice(0, 4).map((g) => `${g.title}(${g.geekId})`).join(', ')}` };
  return { problem: '게임 목록에서 못 찾음' };
}

// ── 3. 규격 검사 (관리자 웹 mp4_info.dart checkRuleVideo와 같은 기준) ──
function probe(file) {
  const r = spawnSync('ffprobe', ['-v', 'error', '-show_streams', '-show_format', '-of', 'json', file], { encoding: 'utf8' });
  if (r.error) throw new Error('ffprobe를 찾지 못했어요 (ffmpeg 설치·PATH 확인)');
  if (r.status !== 0) return { bad: ['영상을 못 읽음 (아직 만드는 중이거나 깨진 파일): ' + (r.stderr || '').replace(/\s+/g, ' ').replace(/^.*\] /, '').trim().slice(0, 60)] };
  const j = JSON.parse(r.stdout);
  const v = (j.streams || []).find((s) => s.codec_type === 'video');
  const a = (j.streams || []).find((s) => s.codec_type === 'audio');
  const [fn, fd] = String((v && (v.avg_frame_rate !== '0/0' ? v.avg_frame_rate : v.r_frame_rate)) || '0/1').split('/').map(Number);
  return {
    width: v ? v.width : null, height: v ? v.height : null,
    fps: fd ? Math.round((fn / fd) * 100) / 100 : null,
    durationSec: Number(j.format && j.format.duration) || null,
    videoCodec: v ? (v.codec_tag_string || v.codec_name) : null,
    codecName: v ? v.codec_name : null, audio: a ? a.codec_name : null,
  };
}

function topBoxes(file) {
  const fd = fs.openSync(file, 'r');
  const size = fs.fstatSync(fd).size;
  const out = [];
  let pos = 0;
  const h = Buffer.alloc(16);
  try {
    while (pos + 8 <= size && out.length < 50) {
      fs.readSync(fd, h, 0, 16, pos);
      let len = h.readUInt32BE(0);
      const type = h.toString('latin1', 4, 8);
      if (len === 1) len = Number(h.readBigUInt64BE(8));
      else if (len === 0) len = size - pos;
      if (len < 8) break;
      out.push(type);
      pos += len;
    }
  } finally { fs.closeSync(fd); }
  return out;
}

function check(file, quality, size) {
  const bad = [], warn = [];
  const boxes = topBoxes(file);
  if (boxes[0] !== 'ftyp') return { bad: ['MP4 파일이 아님'], warn, meta: {} };
  const m = probe(file);
  if (m.bad) return { bad: m.bad, warn, meta: {} };
  if (size > MAX_BYTES) bad.push(`700MB 넘음 (${mb(size)})`);
  if (m.codecName !== 'h264') bad.push(`H.264가 아님 (${m.codecName})`);
  if (m.fps && m.fps > 31) bad.push(`${m.fps}fps — 30fps 이하만`);
  if (m.width > 1920 || m.height > 1080) bad.push(`${m.width}×${m.height} — 1920×1080 넘음`);
  if (quality === '720' && (m.height > 720 || m.width > 1280)) bad.push(`720p 칸에 ${m.width}×${m.height}`);
  if (quality === '1080' && m.height < 1080) warn.push(`1080p 칸인데 ${m.width}×${m.height}`);
  if (m.height > m.width) warn.push('세로 영상');
  if (!m.audio) warn.push('소리 없음');
  else if (m.audio !== 'aac') warn.push(`소리가 AAC 아님 (${m.audio})`);
  const iMoov = boxes.indexOf('moov'), iMdat = boxes.indexOf('mdat');
  const faststart = iMoov >= 0 && (iMdat < 0 || iMoov < iMdat);
  return { bad, warn, faststart, meta: { width: m.width, height: m.height, fps: m.fps, durationSec: m.durationSec, videoCodec: m.videoCodec } };
}

function makeFaststart(file) {
  fs.mkdirSync(TMP_DIR, { recursive: true });
  const out = path.join(TMP_DIR, path.basename(file));
  const r = spawnSync('ffmpeg', ['-y', '-v', 'error', '-i', file, '-c', 'copy', '-movflags', '+faststart', out], { encoding: 'utf8' });
  if (r.status !== 0) throw new Error('빠른 시작으로 다시 담기 실패: ' + (r.stderr || '').trim().slice(0, 150));
  return out;
}

// ── 4. 로그인 ──
function askHidden(q) {
  return new Promise((resolve) => {
    if (process.env.GODORI_OPS_PASSWORD) return resolve(process.env.GODORI_OPS_PASSWORD);
    const rl = readline.createInterface({ input: process.stdin, output: process.stdout, terminal: true });
    rl._writeToOutput = (s) => { if (s.includes(q)) process.stdout.write(q); };
    rl.question(q, (a) => { rl.close(); process.stdout.write('\n'); resolve(a.trim()); });
  });
}
function ask(q) {
  return new Promise((resolve) => {
    const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
    rl.question(q, (a) => { rl.close(); resolve(a.trim()); });
  });
}

const session = { idToken: null, refresh: null, at: 0 };
async function login() {
  const pw = await askHidden('운영자 비밀번호 (입력해도 화면엔 안 보여요): ');
  if (!pw) throw new Error('비밀번호를 입력하지 않았어요.');
  const r = await getJson(`${API}/api/ops/login`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ password: pw }) });
  const t = await getJson(`${AUTH}/accounts:signInWithCustomToken?key=${WEB_KEY}`, {
    method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ token: r.token, returnSecureToken: true }),
  });
  Object.assign(session, { idToken: t.idToken, refresh: t.refreshToken, at: Date.now() });
}
async function idToken() {
  if (Date.now() - session.at > 45 * 60 * 1000) { // ID 토큰은 1시간 — 45분마다 새로
    const t = await getJson(`${TOKEN}/token?key=${WEB_KEY}`, {
      method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: `grant_type=refresh_token&refresh_token=${encodeURIComponent(session.refresh)}`,
    });
    Object.assign(session, { idToken: t.id_token, refresh: t.refresh_token, at: Date.now() });
  }
  return session.idToken;
}
async function api(method, p, body) {
  return getJson(`${API}${p}`, {
    method, headers: { 'content-type': 'application/json', authorization: `Bearer ${await idToken()}` },
    body: body ? JSON.stringify(body) : undefined,
  });
}

// ── 157차 목차.txt ──
const CHAPTER_FILE = '목차.txt';
function chapterFileOf(gameDir) {
  return [path.join(gameDir, CHAPTER_FILE), path.join(gameDir, '영상결과물', '완성본', CHAPTER_FILE)].find((f) => fs.existsSync(f)) || null;
}
// 앱 lib/services/rule_video_service.dart RuleVideoChapter.parseText 와 같은 규칙
function parseChapters(text) {
  const chapters = [];
  const errors = [];
  const re = /^\[?(\d{1,2}(?::\d{1,2}){1,2})\]?\s*[-–—·.:)|]?\s*(.*)$/;
  String(text).replace(/^\uFEFF/, '').split(/\r?\n/).forEach((raw, i) => {
    const line = raw.trim();
    if (!line || line.startsWith('#')) return;
    const m = re.exec(line);
    if (!m) { errors.push(`${i + 1}번째 줄: 맨 앞에 시간(예: 1:25)이 없어요`); return; }
    const parts = m[1].split(':').map(Number);
    if (parts.slice(1).some((n) => n > 59)) { errors.push(`${i + 1}번째 줄: 분·초는 59까지`); return; }
    const t = parts.length === 3 ? parts[0] * 3600 + parts[1] * 60 + parts[2] : parts[0] * 60 + parts[1];
    const title = m[2].trim();
    if (!title) { errors.push(`${i + 1}번째 줄: 제목 없음`); return; }
    if (title.length > 40) { errors.push(`${i + 1}번째 줄: 제목은 40자까지`); return; }
    if (chapters.some((c) => c.t === t)) { errors.push(`${i + 1}번째 줄: 같은 시간이 두 번`); return; }
    chapters.push({ t, title });
  });
  if (chapters.length > 30) errors.push('목차는 30개까지');
  chapters.sort((a, b) => a.t - b.t);
  return { chapters, errors };
}
const sameChapters = (a, b) => JSON.stringify((a || []).map((c) => [c.t, c.title])) === JSON.stringify((b || []).map((c) => [c.t, c.title]));

// ── 5. 올리기 ──
function put(url, file, size, label) {
  return new Promise((resolve, reject) => {
    const u = new URL(url);
    const lib = u.protocol === 'http:' ? http : https;
    const req = lib.request(u, { method: 'PUT', headers: { 'content-type': 'video/mp4', 'content-length': size } }, (res) => {
      let t = '';
      res.on('data', (c) => { t += c; });
      res.on('end', () => (res.statusCode >= 200 && res.statusCode < 300 ? resolve() : reject(new Error(`R2 올리기 실패 (${res.statusCode}) ${t.slice(0, 150)}`))));
    });
    req.on('error', reject);
    req.setTimeout(10 * 60 * 1000, () => req.destroy(new Error('R2 올리기 시간 초과')));
    let sent = 0, shown = -1;
    const s = fs.createReadStream(file);
    s.on('data', (c) => {
      sent += c.length;
      const pct = Math.floor((sent / size) * 100 / 10) * 10;
      if (pct !== shown) { shown = pct; process.stdout.write(`\r    ${label} ${pct}%   `); }
    });
    s.on('error', reject);
    s.pipe(req);
  });
}

async function uploadOne(item, q) {
  const f = item[`q${q}`];
  const src = f.upload || f.path;
  const size = fs.statSync(src).size;
  for (let tryNo = 1; ; tryNo++) {
    try {
      const up = await api('POST', '/api/ops/shared-video/upload-url', { bggId: item.bggId, quality: q, size, contentType: 'video/mp4' });
      await put(up.uploadUrl, src, size, `${q}p ${mb(size)}`);
      await api('POST', '/api/ops/shared-video/confirm', { bggId: item.bggId, quality: q, key: up.key, title: item.title, meta: f.check.meta });
      process.stdout.write(`\r    ${q}p ${mb(size)} 완료          \n`);
      return;
    } catch (e) {
      process.stdout.write('\n');
      if (tryNo >= 3 || (e.status && e.status >= 400 && e.status < 500 && e.status !== 429)) throw e;
      console.log(`    다시 시도 (${tryNo}/3): ${e.message}`);
      await new Promise((r) => setTimeout(r, 5000 * tryNo));
    }
  }
}

// ── 실행 ──
async function main() {
  console.log(`영상 폴더: ${ROOT}`);
  console.log(GO ? '모드: 실제로 올리기' : '모드: 미리 보기 (아무것도 안 올림)');
  if (!fs.existsSync(ROOT)) throw new Error('영상 폴더가 없어요: ' + ROOT);
  const pairs = loadPairs();
  console.log('게임 목록 읽는 중...');
  const games = await loadGames();
  console.log(`  ${STORE} 게임 ${games.length}개`);

  const log = fs.existsSync(LOG_FILE) ? JSON.parse(fs.readFileSync(LOG_FILE, 'utf8')) : { uploads: {} };
  await login();
  const shared = await api('GET', '/api/ops/shared-video/list');
  const onServer = new Map((shared.videos || []).map((v) => [v.bggId, v]));
  console.log(`  공용 영상 ${onServer.size}개 이미 있음\n`);

  const dirs = fs.readdirSync(ROOT, { withFileTypes: true })
    .filter((d) => d.isDirectory() && !d.name.startsWith('_') && !d.name.startsWith('.') && !d.name.startsWith('공용_') && !SKIP_DIRS.has(d.name))
    .map((d) => d.name).sort((a, b) => a.localeCompare(b, 'ko'));
  const onlySet = new Set(ONLY.map(norm));
  if (ONLY.length) {
    const missing = ONLY.filter((o) => !dirs.some((d) => norm(d) === norm(o)));
    if (missing.length) throw new Error('이 이름의 게임 폴더가 없어요: ' + missing.join(', '));
  }

  const rows = [];
  for (const name of dirs) {
    if (onlySet.size && !onlySet.has(norm(name))) continue;
    const row = { folder: name };
    rows.push(row);
    const pick = pickFiles(path.join(ROOT, name));
    if (pick.reason) { row.status = '건너뜀'; row.why = pick.reason; continue; }
    Object.assign(row, pick);
    const m = matchGame(name, games, pairs);
    if (m.skip) { row.status = '건너뜀'; row.why = m.skip; continue; }
    if (m.problem) { row.status = '확인 필요'; row.why = m.problem; continue; }
    Object.assign(row, m);
    const srv = onServer.get(m.bggId) || {};
    const chFile = chapterFileOf(path.join(ROOT, name)); // 157차
    if (chFile) {
      const pc = parseChapters(fs.readFileSync(chFile, 'utf8'));
      if (pc.errors.length) row.chapterBad = pc.errors.join(' / ');
      else if (!sameChapters(pc.chapters, srv.chapters)) row.chapters = pc.chapters;
    }
    row.todo = [];
    for (const q of ['1080', '720']) {
      const f = row[`q${q}`];
      if (!f) continue;
      const done = log.uploads[`${m.bggId}:${q}`];
      if ((done && done.name === f.name && done.size === f.size) || (srv[`q${q}`] && srv[`q${q}`].sizeBytes === f.size)) { f.already = true; continue; }
      f.check = check(f.path, q, f.size);
      if (f.check.bad.length) continue;
      row.todo.push(q);
      if (srv[`q${q}`]) f.replace = true;
    }
    const bad = ['1080', '720'].flatMap((q) => (row[`q${q}`] && row[`q${q}`].check ? row[`q${q}`].check.bad.map((b) => `${q}p: ${b}`) : []));
    if (bad.length) { row.status = '막힘'; row.why = bad.join(' / '); row.todo = []; continue; }
    if (!row.todo.length) { row.status = row.chapters ? '목차만 올림' : '이미 올라감'; continue; }
    if (row.todo.some((q) => row[`q${q}`].replace)) row.status = '바꿈'; else row.status = '새로 올림';
  }

  // 표
  const used = new Map();
  for (const r of rows.filter((r) => (r.todo && r.todo.length) || r.chapters)) {
    if (used.has(r.bggId)) {
      for (const x of [r, used.get(r.bggId)]) { x.status = '확인 필요'; x.why = `BGG ${r.bggId}에 폴더 두 개(${used.get(r.bggId).folder}·${r.folder})`; x.todo = []; x.chapters = null; }
    } else used.set(r.bggId, r);
  }
  const lines = [];
  const order = ['새로 올림', '바꿈', '목차만 올림', '이미 올라감', '확인 필요', '막힘', '건너뜀'];
  for (const st of order) {
    const g = rows.filter((r) => r.status === st);
    if (!g.length) continue;
    lines.push(`■ ${st} ${g.length}개`);
    for (const r of g) {
      let s = `  ${r.folder}`;
      if (r.bggId) s += ` → ${r.title} (BGG ${r.bggId}, ${r.how})`;
      lines.push(s);
      for (const q of ['1080', '720']) {
        const f = r[`q${q}`];
        if (f && (st === '새로 올림' || st === '바꿈' || st === '막힘')) {
          lines.push(`      ${q}p ${f.name} ${mb(f.size)}${f.already ? ' (이미 올라감)' : ''}${f.replace ? ' — 예전 공용 영상을 바꿈' : ''}`);
          if (f.check && f.check.warn.length) lines.push(`        확인: ${f.check.warn.join(', ')}`);
          if (f.check && f.check.faststart === false) lines.push('        빠른 시작 꺼짐 → 올릴 때 사본을 만들어 고침');
        }
      }
      if (r.chapters) lines.push(`      목차 ${r.chapters.length}개 올림 (${CHAPTER_FILE})`);
      if (r.chapterBad) lines.push(`      ${CHAPTER_FILE} 확인 필요 — 목차는 안 올림: ${r.chapterBad}`);
      if (r.why) lines.push(`      ${r.why}`);
      if (r.notes && r.notes.length && (st === '새로 올림' || st === '바꿈')) lines.push(`      ${r.notes.join(' · ')}`);
    }
    lines.push('');
  }
  const todoRows = rows.filter((r) => (r.todo && r.todo.length) || r.chapters);
  const bytes = todoRows.reduce((s, r) => s + r.todo.reduce((t, q) => t + r[`q${q}`].size, 0), 0);
  lines.push(`올릴 것: 게임 ${todoRows.length}개 · 파일 ${todoRows.reduce((s, r) => s + r.todo.length, 0)}개 · ${mb(bytes)}` +
    ` · 목차 ${todoRows.filter((r) => r.chapters).length}개`);
  const report = lines.join('\n');
  console.log(report);
  fs.writeFileSync(REPORT_FILE, `룰 영상 업로드 ${GO ? '결과' : '미리 보기'} (${new Date().toLocaleString('ko-KR')})\n\n${report}\n`.replace(/\n/g, '\r\n'), 'utf8');
  console.log(`\n(이 내용은 "${path.basename(REPORT_FILE)}"에도 저장했어요)`);

  if (!GO || !todoRows.length) return;
  const yes = await ask(`\n위 ${todoRows.length}개 게임을 공용 룰 영상으로 올릴까요? (y 입력 후 Enter): `);
  if (yes.toLowerCase() !== 'y') { console.log('취소했어요.'); return; }

  const fails = [];
  let n = 0;
  for (const r of todoRows) {
    n++;
    console.log(`\n[${n}/${todoRows.length}] ${r.title} (BGG ${r.bggId})`);
    for (const q of r.todo) {
      const f = r[`q${q}`];
      try {
        if (f.check.faststart === false) f.upload = makeFaststart(f.path);
        await uploadOne(r, q);
        log.uploads[`${r.bggId}:${q}`] = { folder: r.folder, name: f.name, size: f.size, at: new Date().toISOString() };
        fs.writeFileSync(LOG_FILE, JSON.stringify(log, null, 2), 'utf8');
      } catch (e) {
        console.log(`    ✕ ${q}p 실패: ${e.message}`);
        fails.push(`${r.folder} ${q}p: ${e.message}`);
      } finally {
        if (f.upload) fs.rmSync(f.upload, { force: true });
      }
    }
    if (r.chapters) { // 157차: 영상을 올린 뒤에 목차 (서버가 영상 길이로 검사 + 자동 번역)
      try {
        const res = await api('POST', '/api/ops/shared-video/chapters', { bggId: r.bggId, chapters: r.chapters });
        console.log(`    목차 ${r.chapters.length}개 완료${res.translated === false ? ' (번역은 못 함 — 외국어 화면에도 한국어)' : ''}`);
      } catch (e) {
        console.log(`    ✕ 목차 실패: ${e.message}`);
        fails.push(`${r.folder} 목차: ${e.message}`);
      }
    }
  }
  const tail = `\n\n===== 결과: ${todoRows.length}개 게임 중 실패 ${fails.length}건 =====\n` + fails.map((x) => '  ✕ ' + x).join('\n') +
    (fails.length ? '\n같은 메뉴를 다시 실행하면 올라간 것은 건너뛰고 실패한 것만 다시 올려요.' : '\n관리자 웹에서 "손님 앱 새로고침"을 누르면 패드에 반영돼요.');
  console.log(tail);
  fs.appendFileSync(REPORT_FILE, tail.replace(/\n/g, '\r\n'), 'utf8');
}

main().catch((e) => { console.error('\n오류: ' + e.message); process.exitCode = 1; });

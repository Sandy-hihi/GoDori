// 룰 영상 한꺼번에 올리기 (공용 룰 영상, 2026-11-29)
// 게임별 폴더에서 TTS 완성본을 골라 BGG 번호와 짝지은 뒤 공용 룰 영상(운영자)으로 올림.
//   node tools/rule_video_upload.mjs --root "<룰 설명 영상 폴더>" [--go] [--only 게임1,게임2]
//   --go 없으면 미리 보기만(아무것도 안 올림). --only는 시험용으로 몇 개만.
// 고르는 규칙: <게임>/영상결과물/완성본/ 안의 *_TTS_1080p*.mp4 · *_TTS_720p*.mp4 만 (TTS 안 입힌 파일은 앞 10초
//   「여기부분은짜르세요」가 남아 있어서 안 올림). 버전이 높은 것(v3 > v2 > 없음) → 뒤 번호(_2)가 큰 것 → 최근 것.
//   720p는 고른 1080p와 같은 버전만 짝으로 씀.
// 짝짓기: 손님 패드와 같은 게임 목록(stores/<매장>/games)의 이름과 폴더 이름(띄어쓰기·기호 무시)으로 BGG 번호를 찾음.
//   못 찾거나 헷갈리면 "룰 영상 게임 짝.txt"에 직접 적기.
// 157차 목차 → 166차: 렌더할 때 만들어지는 <게임>/영상결과물/완성본/<게임>_챕터[_v2][_2].txt 를 고른 영상과 같은 버전(v)으로 짝지어
//   공용 영상 목차도 올림 (손님 패드 재생바 구간 표시·옆 목차). _2(같은 버전 다시 렌더)는 큰 숫자 → 최근 것.
//   게임 폴더 바로 아래 "목차.txt"가 있으면 그것이 먼저(손으로 고친 목차). 한 줄에 하나 "0:00 게임 소개", '#' 줄은 메모.
// 170차: ① 운영자 비밀번호를 묻지 않음 — "운영자 비밀번호.txt"(boardpad-app, 295차부터 boardpad-app\\비밀값 모음)에서 읽음(못 읽거나 틀리면 그때만 물어봄)
//   ② --pick (bat 4번): 게임을 번호로 골라 '목차만 / 영상+목차 / 영상만' 고르기. 매장 게임 목록에서 못 찾은 게임은
//      서버의 게임 이름 목록에서 비슷한 이름을 보여 주고 번호로 짝지음 → "룰 영상 게임 짝.txt"에 저장(다음부터 자동)
//   서버 목차와 같으면 건너뜀 — 단 영상을 새로 올릴 때는 같이 다시 보냄(서버 chaptersAt이 영상보다 늦게). 순서가 뒤바뀐 줄은 거절
// 187차: 외국어 자막 — 고른 영상과 같은 버전의 <게임>_자막[_vN]_TTS[_N].srt 옆에 '룰 영상 자막 번역하기.bat'
//   (tools/rule_video_subtitles.mjs)이 만든 <SRT 이름>.en.vtt·.zh.vtt·.ja.vtt 셋이 다 있으면 /api/ops/shared-video/subtitles로 올림.
//   올린 내용(세 파일 해시)을 업로드 기록 log.subs[BGG]에 남겨, 번역을 고치면(파일이 바뀌면) 다시 올림. 서버에만 있으면 줄 수로 같은지 봄.
// 서버: /api/ops/login → 커스텀 토큰 → Firebase ID 토큰 → /api/ops/shared-video/upload-url · R2 PUT · confirm
import fs from 'node:fs';
import path from 'node:path';
import https from 'node:https';
import http from 'node:http';
import { spawnSync } from 'node:child_process';
import readline from 'node:readline';
import { fileURLToPath } from 'node:url';
import crypto from 'node:crypto';

const API = process.env.GODORI_API || 'https://godori-pad.web.app';
const FIRESTORE = process.env.GODORI_FIRESTORE ||
  'https://firestore.googleapis.com/v1/projects/platform6-boardpad/databases/(default)/documents';
const AUTH = process.env.GODORI_AUTH || 'https://identitytoolkit.googleapis.com/v1';
const TOKEN = process.env.GODORI_TOKEN || 'https://securetoken.googleapis.com/v1';
const WEB_KEY = 'AIzaSyBhoce8Bguh7qXj8hHOL7-sWYcp8IBm5a8'; // 웹 앱 공개 키 (lib/firebase_options.dart)
const REFERER = 'https://godori-ops.web.app/';
const MAX_BYTES = 700 * 1024 * 1024; // 서버 video.js MAX_BYTES와 같게
const SKIP_DIRS = new Set(['업로드용', 'Claude outputs', '게임 보조 종이들', '인트로 영상']);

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
const STATE_FILE = path.join(OUT_DIR, '룰 영상 게임 상태.json'); // 158차: 마지막 미리 보기·올리기의 게임별 상태 (메뉴 목록용)
// 269차: 매장 게임 이름·BGG 번호 (인터넷으로 게임 목록을 읽을 때마다 저장) — 메뉴 목록 [올라감]을 웹처럼 '매장 게임 수'로 세는 데 씀
//   (BGG 번호가 같은 매장 게임이 둘이면 영상 1개가 두 게임에 붙음 — 예: 타코 캣 고트 치즈 피자 · 타코 피카츄 …)
const GAMES_CACHE = path.join(OUT_DIR, '룰 영상 매장 게임.json');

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
  try {
    fs.writeFileSync(GAMES_CACHE, JSON.stringify({ at: new Date().toISOString(), store: STORE,
      games: out.filter((g) => g.geekId).map((g) => ({ t: g.title, g: g.geekId })) }), 'utf8');
  } catch {}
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
// 170차: 입력 줄을 한 곳에서 받음 (질문을 여러 번 해도 줄이 사라지지 않게)
let rlShared = null;
let rlClosed = false;
const lineQ = [];
const lineWaiters = [];
function nextLine() {
  if (!rlShared) {
    rlShared = readline.createInterface({ input: process.stdin });
    rlShared.on('line', (l) => (lineWaiters.length ? lineWaiters.shift()(l) : lineQ.push(l)));
    rlShared.on('close', () => { rlClosed = true; while (lineWaiters.length) lineWaiters.shift()(''); });
  }
  if (lineQ.length) return Promise.resolve(lineQ.shift());
  if (rlClosed) return Promise.resolve('');
  return new Promise((r) => lineWaiters.push(r));
}
async function ask(q) {
  process.stdout.write(q);
  return String(await nextLine()).replace(/^\uFEFF/, '').trim();
}
function closeInput() { if (rlShared) rlShared.close(); }

// 170차: "운영자 비밀번호.txt"에서 비밀번호 후보 (빈 줄·#·한글 설명 줄은 빼고, "이름: 값"이면 값)
const OPS_PW_FILE = path.join(path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..'), '비밀값 모음', '운영자 비밀번호.txt'); // 294·295차: 결과는 --out(룰 설명 영상 관리), 비밀번호는 boardpad-app\\비밀값 모음
function passwordCandidates() {
  if (!fs.existsSync(OPS_PW_FILE)) return [];
  const out = [];
  for (const raw of fs.readFileSync(OPS_PW_FILE, 'utf8').replace(/^\uFEFF/, '').split(/\r?\n/)) {
    const l = raw.trim();
    if (!l || l.startsWith('#')) continue;
    const m = /[:=：]\s*(\S+)\s*$/.exec(l);
    const v = (m ? m[1] : l).trim();
    if (v.length >= 10 && v.length <= 100 && !/\s/.test(v) && !/[가-힣]/.test(v)) out.push(v);
  }
  return [...new Set(out)].slice(0, 2); // 틀린 비밀번호를 여러 번 보내면 잠길 수 있어서 2개까지만
}
async function opsCustomToken(pw) {
  const r = await getJson(`${API}/api/ops/login`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ password: pw }) });
  return r.token;
}

const session = { idToken: null, refresh: null, at: 0 };
async function login() {
  const tries = [process.env.GODORI_OPS_PASSWORD, ...passwordCandidates()].filter(Boolean);
  let token = null;
  for (const pw of tries) {
    try { token = await opsCustomToken(pw); break; } catch (e) { if (![400, 401, 403].includes(e.status)) throw e; }
  }
  if (!token) {
    console.log(tries.length ? '  "운영자 비밀번호.txt"의 비밀번호로 로그인하지 못했어요 (비밀번호를 바꿨으면 파일도 고쳐 주세요).'
      : '  "운영자 비밀번호.txt"를 못 찾았어요.');
    const pw = await askHidden('운영자 비밀번호 (입력해도 화면엔 안 보여요): ');
    if (!pw) throw new Error('비밀번호를 입력하지 않았어요.');
    token = await opsCustomToken(pw);
  }
  console.log('  운영자 로그인 완료');
  const t = await getJson(`${AUTH}/accounts:signInWithCustomToken?key=${WEB_KEY}`, {
    method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ token, returnSecureToken: true }),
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
const CHAPTER_RE = /_챕터(?:_v(\d+))?(?:_(\d+))?\.txt$/;
// ver: 고른 영상의 버전(pickFiles의 ver, v 없으면 1). → 파일 경로 또는 null
function chapterFileOf(gameDir, ver) {
  const manual = path.join(gameDir, CHAPTER_FILE);
  if (fs.existsSync(manual)) return manual;
  const dir = path.join(gameDir, '영상결과물', '완성본');
  if (!fs.existsSync(dir)) return null;
  const list = fs.readdirSync(dir).map((f) => ({ f, m: CHAPTER_RE.exec(f) })).filter((x) => x.m)
    .map((x) => ({ f: x.f, ver: Number(x.m[1] || 1), n: Number(x.m[2] || 1), mtime: fs.statSync(path.join(dir, x.f)).mtimeMs }))
    .filter((x) => x.ver === Number(ver || 1))
    .sort((a, b) => b.n - a.n || b.mtime - a.mtime);
  return list.length ? path.join(dir, list[0].f) : null;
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
    const prev = chapters[chapters.length - 1];
    if (prev && t === prev.t) { errors.push(`${i + 1}번째 줄: 앞 줄과 시간이 같음`); return; }
    if (prev && t < prev.t) { errors.push(`${i + 1}번째 줄: 앞 줄보다 시간이 빠름(순서 뒤바뀜)`); return; } // 166차: 정렬하지 않고 거절
    chapters.push({ t, title });
  });
  if (chapters.length > 30) errors.push('목차는 30개까지');
  return { chapters, errors };
}
// ── 187차 외국어 자막(.vtt) ──
const SUB_LANGS = ['en', 'zh', 'ja'];
const SUB_SRT_RE = /_자막(?:_v(\d+))?_TTS(?:_v(\d+))?(?:_(\d+))?\.srt$/; // rule_video_subtitles.mjs SUB_RE와 같게
// → { stem, files: { en: 경로, … }, hash, cues: { en: 줄 수 } } / { missing: 이유 } / null(SRT도 없음)
function subFilesOf(gameDir, ver) {
  const dir = path.join(gameDir, '영상결과물', '완성본');
  if (!fs.existsSync(dir)) return null;
  const list = fs.readdirSync(dir).map((f) => ({ f, m: SUB_SRT_RE.exec(f) })).filter((x) => x.m)
    .map((x) => ({ f: x.f, ver: Number(x.m[1] || x.m[2] || 1), n: Number(x.m[3] || 1), t: fs.statSync(path.join(dir, x.f)).mtimeMs }))
    .filter((x) => x.ver === Number(ver || 1))
    .sort((a, b) => b.n - a.n || b.t - a.t);
  if (!list.length) return null;
  const stem = list[0].f.replace(/\.srt$/i, '');
  const files = {};
  const h = crypto.createHash('sha1');
  const cues = {};
  for (const l of SUB_LANGS) {
    const p = path.join(dir, `${stem}.${l}.vtt`);
    if (!fs.existsSync(p)) return { stem, missing: `번역 자막(${stem}.${l}.vtt) 없음 — '룰 영상 자막 번역하기.bat' 먼저` };
    const text = fs.readFileSync(p, 'utf8');
    files[l] = p;
    h.update(l).update('\0').update(text).update('\0');
    cues[l] = (text.match(/-->/g) || []).length;
  }
  return { stem, files, hash: h.digest('hex').slice(0, 16), cues };
}
const sameSubCues = (a, b) => !!a && !!b && SUB_LANGS.every((l) => Number(a[l] || 0) === Number(b[l] || 0));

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

// 170차: 게임 폴더 하나 → 올릴 계획(row) (미리 보기·올리기·골라서 올리기 같이 씀)
//   force: 'video'면 이미 올라간 영상도 다시 올림(골라서 올리기에서 '영상'을 고른 때)
function planRow(name, games, pairs, log, onServer, { force = null } = {}) {
    const row = { folder: name };
    const pick = pickFiles(path.join(ROOT, name));
    if (pick.reason) { row.status = '건너뜀'; row.why = pick.reason; return row; }
    Object.assign(row, pick);
    const m = matchGame(name, games, pairs);
    if (m.skip) { row.status = '건너뜀'; row.why = m.skip; return row; }
    if (m.problem) { row.status = '확인 필요'; row.why = m.problem; return row; }
    Object.assign(row, m);
    const srv = onServer.get(m.bggId) || {};
    const chFile = chapterFileOf(path.join(ROOT, name), row.ver); // 157·166차: 같은 버전의 <게임>_챕터.txt
    let chParsed = null;
    if (chFile) {
      row.chapterFile = path.basename(chFile);
      const pc = parseChapters(fs.readFileSync(chFile, 'utf8'));
      if (pc.errors.length) row.chapterBad = pc.errors.join(' / ');
      else {
        chParsed = pc.chapters;
        row.chParsed = pc.chapters; // 170차: 골라서 올리기에서 '목차만'을 고를 때
        row.chSame = sameChapters(pc.chapters, srv.chapters);
        if (!sameChapters(pc.chapters, srv.chapters)) row.chapters = pc.chapters;
      }
    } else row.chapterMissing = true;
    // 187차: 외국어 자막
    const sub = subFilesOf(path.join(ROOT, name), row.ver);
    if (sub && sub.missing) row.subMissing = sub.missing;
    else if (sub) {
      row.subFiles = sub; // 골라서 올리기에서 '자막만'을 고를 때
      const lg = (log.subs || {})[m.bggId];
      const srvSub = srv.subtitles;
      if (lg && lg.hash === sub.hash && srvSub) row.subSame = true;
      else if (!lg && srvSub && sameSubCues(srvSub.cues, sub.cues)) { // 서버에만 있고 줄 수가 같으면 같은 것으로 보고 기록만
        row.subSame = true;
        log.subs = log.subs || {};
        log.subs[m.bggId] = { folder: name, stem: sub.stem, hash: sub.hash, at: new Date().toISOString(), from: 'server' };
        try { fs.writeFileSync(LOG_FILE, JSON.stringify(log, null, 2), 'utf8'); } catch {}
      } else row.subs = sub;
    }
    row.todo = [];
    for (const q of ['1080', '720']) {
      const f = row[`q${q}`];
      if (!f) continue;
      const done = log.uploads[`${m.bggId}:${q}`];
      const sameLog = done && done.name === f.name && done.size === f.size;
      const sameSrv = srv[`q${q}`] && srv[`q${q}`].sizeBytes === f.size;
      if (force !== 'video' && (sameLog || sameSrv)) {
        f.already = true;
        if (!sameLog) { // 171차: 서버에만 있던 영상(운영자 페이지에서 올림 등)도 기록에 남겨 메뉴 목록이 '올라감'으로 보이게
          log.uploads[`${m.bggId}:${q}`] = { folder: name, name: f.name, size: f.size, at: new Date().toISOString(), from: 'server' };
          try { fs.writeFileSync(LOG_FILE, JSON.stringify(log, null, 2), 'utf8'); } catch {}
        }
        continue;
      }
      f.check = check(f.path, q, f.size);
      if (f.check.bad.length) continue;
      row.todo.push(q);
      if (srv[`q${q}`]) f.replace = true;
    }
    if (row.todo.length && chParsed && !row.chapters) row.chapters = chParsed; // 166차: 영상을 바꾸면 목차도 다시(같아도)
    const bad = ['1080', '720'].flatMap((q) => (row[`q${q}`] && row[`q${q}`].check ? row[`q${q}`].check.bad.map((b) => `${q}p: ${b}`) : []));
    if (bad.length) { row.status = '막힘'; row.why = bad.join(' / '); row.todo = []; }
    if (!row.todo.length && !srv.q1080 && !srv.q720) { row.subs = null; row.chapters = null; } // 187차: 서버에 영상이 없으면 목차·자막만 올릴 수 없음
    if (row.status === '막힘') return row;
    if (!row.todo.length) {
      row.status = row.chapters && row.subs ? '목차·자막 올림' : row.chapters ? '목차만 올림' : row.subs ? '자막만 올림' : '이미 올라감';
      return row;
    }
    if (row.todo.some((q) => row[`q${q}`].replace)) row.status = '바꿈'; else row.status = '새로 올림';
    return row;
}

// 170차: 올리기 실행 (전부 올리기·골라서 올리기 같이 씀) → 실패 목록
async function runUploads(todoRows, log) {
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
        console.log(`    목차 ${r.chapters.length}개 완료 (${r.chapterFile})${res.translated === false ? ' (번역은 못 함 — 외국어 화면에도 한국어)' : ''}`);
        log.chapters = log.chapters || {}; // 166차: --list에서 목차 올렸는지 보려고
        log.chapters[r.bggId] = { folder: r.folder, file: r.chapterFile, n: r.chapters.length, at: new Date().toISOString() };
        fs.writeFileSync(LOG_FILE, JSON.stringify(log, null, 2), 'utf8');
      } catch (e) {
        console.log(`    ✕ 목차 실패: ${e.message}`);
        fails.push(`${r.folder} 목차: ${e.message}`);
      }
    }
    if (r.subs) { // 187차: 영상을 올린 뒤에 자막 (서버가 영상 길이로 검사)
      try {
        const subs = Object.fromEntries(SUB_LANGS.map((l) => [l, fs.readFileSync(r.subs.files[l], 'utf8')]));
        await api('POST', '/api/ops/shared-video/subtitles', { bggId: r.bggId, subs });
        console.log(`    자막 ${SUB_LANGS.join('·')} 완료 (${r.subs.stem})`);
        log.subs = log.subs || {};
        log.subs[r.bggId] = { folder: r.folder, stem: r.subs.stem, hash: r.subs.hash, at: new Date().toISOString() };
        fs.writeFileSync(LOG_FILE, JSON.stringify(log, null, 2), 'utf8');
      } catch (e) {
        console.log(`    ✕ 자막 실패: ${e.message}`);
        fails.push(`${r.folder} 자막: ${e.message}`);
      }
    }
  }
  return fails;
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
    rows.push(planRow(name, games, pairs, log, onServer));
  }

  // 표
  const used = new Map();
  for (const r of rows.filter((r) => (r.todo && r.todo.length) || r.chapters || r.subs)) {
    if (used.has(r.bggId)) {
      for (const x of [r, used.get(r.bggId)]) { x.status = '확인 필요'; x.why = `BGG ${r.bggId}에 폴더 두 개(${used.get(r.bggId).folder}·${r.folder})`; x.todo = []; x.chapters = null; x.subs = null; }
    } else used.set(r.bggId, r);
  }
  const lines = [];
  const order = ['새로 올림', '바꿈', '목차·자막 올림', '목차만 올림', '자막만 올림', '이미 올라감', '확인 필요', '막힘', '건너뜀'];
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
      if (r.chapters) lines.push(`      목차 ${r.chapters.length}개 올림 (${r.chapterFile})`);
      if (r.chapterBad) lines.push(`      ${r.chapterFile} 확인 필요 — 목차는 안 올림: ${r.chapterBad}`);
      if (r.chapterMissing && (st === '새로 올림' || st === '바꿈')) lines.push(`      같은 버전(v${r.ver})의 챕터 파일 없음 — 목차 없이 올림`);
      if (r.subs) lines.push(`      외국어 자막 en·zh·ja 올림 (${r.subs.stem})`);
      if (r.subMissing && r.status !== '건너뜀') lines.push(`      ${r.subMissing}`);
      if (r.why) lines.push(`      ${r.why}`);
      if (r.notes && r.notes.length && (st === '새로 올림' || st === '바꿈')) lines.push(`      ${r.notes.join(' · ')}`);
    }
    lines.push('');
  }
  const todoRows = rows.filter((r) => (r.todo && r.todo.length) || r.chapters || r.subs);
  const bytes = todoRows.reduce((s, r) => s + r.todo.reduce((t, q) => t + r[`q${q}`].size, 0), 0);
  lines.push(`올릴 것: 게임 ${todoRows.length}개 · 파일 ${todoRows.reduce((s, r) => s + r.todo.length, 0)}개 · ${mb(bytes)}` +
    ` · 목차 ${todoRows.filter((r) => r.chapters).length}개 · 자막 ${todoRows.filter((r) => r.subs).length}개`);
  try { // 158차: 메뉴 목록이 '확인 필요'·'막힘'을 구분해서 보여 주도록
    const state = { at: new Date().toISOString(), only: ONLY.length > 0, games: {} };
    if (ONLY.length && fs.existsSync(STATE_FILE)) Object.assign(state.games, JSON.parse(fs.readFileSync(STATE_FILE, 'utf8')).games || {});
    for (const r of rows) state.games[r.folder] = { status: r.status, why: r.why || '' };
    fs.writeFileSync(STATE_FILE, JSON.stringify(state, null, 1), 'utf8');
  } catch {}
  const report = lines.join('\n');
  console.log(report);
  fs.writeFileSync(REPORT_FILE, `룰 영상 업로드 ${GO ? '결과' : '미리 보기'} (${new Date().toLocaleString('ko-KR')})\n\n${report}\n`.replace(/\n/g, '\r\n'), 'utf8');
  console.log(`\n(이 내용은 "${path.basename(REPORT_FILE)}"에도 저장했어요)`);

  if (!GO || !todoRows.length) return;
  const yes = await ask(`\n위 ${todoRows.length}개 게임을 공용 룰 영상으로 올릴까요? (y 입력 후 Enter): `);
  if (yes.toLowerCase() !== 'y') { console.log('취소했어요.'); return; }

  const fails = await runUploads(todoRows, log);
  const tail = `\n\n===== 결과: ${todoRows.length}개 게임 중 실패 ${fails.length}건 =====\n` + fails.map((x) => '  ✕ ' + x).join('\n') +
    (fails.length ? '\n같은 메뉴를 다시 실행하면 올라간 것은 건너뛰고 실패한 것만 다시 올려요.' : '\n관리자 웹에서 "손님 앱 새로고침"을 누르면 패드에 반영돼요.');
  console.log(tail);
  fs.appendFileSync(REPORT_FILE, tail.replace(/\n/g, '\r\n'), 'utf8');
}

// ── 170차: 골라서 올리기 (--pick, bat 4번) ──
const cut = (str, w) => { // 화면 너비 w칸에 맞춰 자르고 채움(한글 2칸)
  let out = '';
  for (const ch of String(str)) { if (dispWidth(out + ch) > w) { out = out.slice(0, -1) + '…'; break; } out += ch; }
  return out + ' '.repeat(Math.max(0, w - dispWidth(out)));
};
// 번호 고르기: "3", "1,4,7", "2-5", "a"(올릴 것 전부) → 번호 배열(1부터)
function parsePicks(text, max, all) {
  const t = text.replace(/\s+/g, '');
  if (/^(a|all|전부)$/i.test(t)) return all;
  const out = new Set();
  for (const part of t.split(',').filter(Boolean)) {
    const m = /^(\d+)(?:-(\d+))?$/.exec(part);
    if (!m) return null;
    const a = Number(m[1]), b = Number(m[2] || m[1]);
    for (let k = Math.min(a, b); k <= Math.max(a, b); k++) if (k >= 1 && k <= max) out.add(k);
  }
  return [...out];
}

// 이름 비슷한 정도 (0~1): 띄어쓰기·기호 무시, 포함되면 높게, 아니면 두 글자 묶음(바이그램) 겹침
function similarity(a, b) {
  const x = norm(a), y = norm(b);
  if (!x || !y) return 0;
  if (x === y) return 1;
  if (x.includes(y) || y.includes(x)) return 0.8 + 0.2 * Math.min(x.length, y.length) / Math.max(x.length, y.length);
  const grams = (z) => { const g = new Map(); const c = [...z]; if (c.length < 2) g.set(z, 1); for (let i = 0; i + 1 < c.length; i++) { const k = c[i] + c[i + 1]; g.set(k, (g.get(k) || 0) + 1); } return g; };
  const gx = grams(x), gy = grams(y);
  let both = 0, total = 0;
  for (const [k, n] of gx) { both += Math.min(n, gy.get(k) || 0); total += n; }
  for (const n of gy.values()) total += n;
  const chars = new Set([...x]);
  const common = [...new Set([...y])].filter((c) => chars.has(c)).length / Math.max(new Set([...x]).size, new Set([...y]).size);
  return Math.max((2 * both) / total, common * 0.6);
}

// 매장 게임 목록(서버)에서 골라 짝짓기 → { bggId, title } 또는 null(건너뜀)
async function matchFromServer(folder, games) {
  let query = folder;
  for (;;) {
    const ranked = games.map((g) => ({ g, s: similarity(query, g.title) })).filter((x) => x.s > 0.15)
      .sort((a, b) => b.s - a.s || a.g.title.localeCompare(b.g.title, 'ko')).slice(0, 12);
    console.log(`\n  '${folder}' 와 짝지을 매장 게임 — '${query}' 로 찾은 것:`);
    if (!ranked.length) console.log('    (비슷한 이름이 없어요)');
    ranked.forEach((x, i) => console.log(`   ${String(i + 1).padStart(2)}) ${cut(x.g.title, 40)} ${x.g.geekId ? `BGG ${x.g.geekId}` : '(BGG 번호 없음 — 못 고름)'}`));
    const a = await ask('  번호 고르기 / 다른 이름으로 찾기(글자 입력) / "bgg 숫자"로 BGG 번호 직접 / Enter = 건너뛰기: ');
    if (!a) return null;
    const direct = /^bgg\s*#?(\d{1,9})$/i.exec(a);
    if (direct) {
      const g = games.find((x) => x.geekId === direct[1]);
      return { bggId: direct[1], title: g ? g.title : folder };
    }
    if (/^\d{1,2}$/.test(a) && Number(a) >= 1 && Number(a) <= ranked.length) {
      const g = ranked[Number(a) - 1].g;
      if (!g.geekId) { console.log('  이 게임은 BGG 번호가 없어서 공용 영상을 못 붙여요. 관리자 웹에서 BGG 정보를 채운 뒤 다시 하거나 "bgg 숫자"로 적어 주세요.'); continue; }
      return { bggId: g.geekId, title: g.title };
    }
    query = a;
  }
}

function savePair(folder, bggId, title) {
  let text = fs.existsSync(PAIR_FILE) ? fs.readFileSync(PAIR_FILE, 'utf8') : '';
  if (text && !/\r?\n$/.test(text)) text += '\r\n';
  const d = new Date();
  text += `# ${d.getMonth() + 1}-${d.getDate()} 골라서 올리기에서 짝지음: 매장 게임 '${title}'\r\n${folder} = ${bggId}\r\n`;
  fs.writeFileSync(PAIR_FILE, text, 'utf8');
}

// 한 줄 상태 글 (골라서 올리기 목록)
function pickLabel(r) {
  const ch0 = r.chParsed ? (r.chSame ? '목차 같음' : `목차 ${r.chParsed.length}개 새로`) : (r.chapterBad ? '목차 파일 오류' : '목차 파일 없음');
  const sb = r.subFiles ? (r.subSame ? '자막 같음' : '자막 새로') : r.subMissing ? '자막 번역 전' : '자막 없음'; // 187차
  const ch = `${ch0} · ${sb}`;
  switch (r.status) {
    case '새로 올림': return `영상 새로 · ${ch}`;
    case '바꿈': return `영상 새 버전 · ${ch}`;
    case '목차·자막 올림':
    case '목차만 올림':
    case '자막만 올림':
    case '이미 올라감': return `영상 올라감 · ${ch}`;
    case '확인 필요': return /BGG \d+에 폴더 두 개/.test(r.why || '') ? `⚠ ${r.why}` : '⚠ 매장 게임과 짝 안 됨 — 골라서 짝짓기';
    case '막힘': return `✕ 영상 문제: ${(r.why || '').slice(0, 40)}`;
    default: return `- ${r.why || r.status}`;
  }
}

async function pickMode() {
  console.log(`영상 폴더: ${ROOT}`);
  if (!fs.existsSync(ROOT)) throw new Error('영상 폴더가 없어요: ' + ROOT);
  let pairs = loadPairs();
  console.log('게임 목록 읽는 중...');
  const games = await loadGames();
  console.log(`  ${STORE} 게임 ${games.length}개`);
  const log = fs.existsSync(LOG_FILE) ? JSON.parse(fs.readFileSync(LOG_FILE, 'utf8')) : { uploads: {} };
  await login();
  const loadServer = async () => new Map(((await api('GET', '/api/ops/shared-video/list')).videos || []).map((v) => [v.bggId, v]));
  let onServer = await loadServer();
  const dirs = gameDirs();
  console.log('영상 폴더 살펴보는 중... (영상 검사 때문에 조금 걸려요)');
  let rows = dirs.map((name) => planRow(name, games, pairs, log, onServer));

  for (;;) {
    const shown = rows.filter((r) => !(r.status === '건너뜀' && /완성본|TTS/.test(r.why || ''))); // 영상 아직 없는 게임은 숨김
    console.log('\n  ── 게임 골라서 올리기 ──');
    shown.forEach((r, i) => console.log(`  ${String(i + 1).padStart(3)}. ${cut(r.folder, 22)} ${pickLabel(r)}`));
    const hidden = rows.length - shown.length;
    if (hidden) console.log(`  (영상 아직 없는 게임 ${hidden}개는 숨김)`);
    const todoIdx = shown.map((r, i) => ((r.todo && r.todo.length) || r.chapters || r.subs ? i + 1 : 0)).filter(Boolean);
    const a = await ask(`\n  올릴 게임 번호 (예: 3 / 1,4,7 / 2-5 / a = 올릴 것 ${todoIdx.length}개 전부 / Enter = 끝내기): `);
    if (!a) break;
    const picks = parsePicks(a, shown.length, todoIdx);
    if (!picks || !picks.length) { console.log('  번호를 다시 적어 주세요.'); continue; }

    const chosen = [];
    for (const k of picks) {
      let r = shown[k - 1];
      console.log(`\n▶ ${r.folder}  (${pickLabel(r)})`);
      if (r.status === '건너뜀') { console.log(`  올릴 수 없어요: ${r.why}`); continue; }
      if (!r.bggId) { // 매장 게임과 짝짓기
        const m = await matchFromServer(r.folder, games);
        if (!m) { console.log('  건너뛰었어요.'); continue; }
        const other = rows.find((x) => x !== r && x.bggId === m.bggId);
        if (other) {
          const y = await ask(`  ⚠ BGG ${m.bggId}는 '${other.folder}' 폴더가 이미 쓰고 있어요. 그래도 짝지을까요? (y/Enter): `);
          if (y.toLowerCase() !== 'y') continue;
        }
        savePair(r.folder, m.bggId, m.title);
        pairs = loadPairs();
        console.log(`  짝지었어요: ${r.folder} = ${m.title} (BGG ${m.bggId}) — "룰 영상 게임 짝.txt"에 저장`);
        r = planRow(r.folder, games, pairs, log, onServer);
        rows[rows.findIndex((x) => x.folder === r.folder)] = r;
        if (r.status === '확인 필요' || r.status === '건너뜀') { console.log(`  아직 못 올려요: ${r.why}`); continue; }
      }
      const hasVideo = !!(r.q1080 || r.q720) && r.status !== '막힘';
      const onSrv = onServer.has(r.bggId);
      const opts = [];
      const canExtra = onSrv || (r.todo && r.todo.length); // 영상이 서버에 있거나 같이 올릴 때만 목차·자막을 붙일 수 있음
      const chOk = r.chParsed && canExtra;
      const subOk = r.subFiles && canExtra; // 187차
      if (chOk && subOk) opts.push(['cs', `목차 + 자막 (${r.chSame ? '목차 같음' : '목차 새로'} · ${r.subSame ? '자막 같음' : '자막 새로'} — 같아도 다시 보냄)`]);
      if (chOk) opts.push(['c', `목차만 (${r.chapterFile}${r.chSame ? ' — 서버와 같음, 다시 보냄' : ''})`]);
      if (subOk) opts.push(['s', `자막만 (en·zh·ja — ${r.subFiles.stem}${r.subSame ? ' — 서버와 같음, 다시 보냄' : ''})`]);
      if (hasVideo) opts.push(['vc', `영상${r.chParsed ? ' + 목차' : ''}${r.subs ? ' + 자막' : ''} (${[r.q1080 && '1080p', r.q720 && '720p'].filter(Boolean).join('·')}${r.todo && r.todo.length ? '' : ' — 이미 올라간 것을 다시'})`]);
      if (hasVideo && (r.chParsed || r.subFiles)) opts.push(['v', '영상만 (목차·자막은 그대로)']);
      if (!opts.length) { console.log(`  올릴 게 없어요.${r.chapterBad ? ` 목차 파일 오류: ${r.chapterBad}` : ''}${r.why ? ` ${r.why}` : ''}`); continue; }
      if (r.chapterBad) console.log(`  (${r.chapterFile} 오류라 목차는 못 올려요: ${r.chapterBad})`);
      if (r.subMissing) console.log(`  (${r.subMissing})`);
      let def = (r.todo && r.todo.length) ? opts.findIndex((o) => o[0] === 'vc')
        : opts.findIndex((o) => o[0] === (r.chapters && r.subs ? 'cs' : r.subs ? 's' : r.chapters ? 'c' : chOk && subOk ? 'cs' : chOk ? 'c' : 's'));
      if (def < 0) def = 0;
      opts.forEach((o, i) => console.log(`   ${i + 1}) ${o[1]}${i === def ? '  ← Enter' : ''}`));
      const c = await ask('  무엇을 올릴까요? (번호 / Enter / 0 = 이 게임 빼기): ');
      if (c === '0') continue;
      const oi = c === '' ? def : Number(c) - 1;
      if (!(oi >= 0 && oi < opts.length)) { console.log('  번호가 없어서 이 게임은 뺐어요.'); continue; }
      const what = opts[oi][0];
      const video = what === 'vc' || what === 'v';
      let plan = r;
      if (video && !(r.todo && r.todo.length)) plan = planRow(r.folder, games, pairs, log, onServer, { force: 'video' }); // 이미 올라간 영상도 다시
      if (video && plan.status === '막힘') { console.log(`  영상 문제로 못 올려요: ${plan.why}`); continue; }
      chosen.push({
        ...plan,
        todo: video ? plan.todo : [],
        chapters: ['c', 'cs', 'vc'].includes(what) ? (plan.chParsed || null) : null,
        subs: (what === 's' || what === 'cs') ? (plan.subFiles || null) : what === 'vc' ? (plan.subs || null) : null, // 187차
      });
    }
    if (!chosen.length) continue;
    const bytes = chosen.reduce((n, r) => n + r.todo.reduce((t, q) => t + r[`q${q}`].size, 0), 0);
    console.log(`\n  올릴 것: 게임 ${chosen.length}개 · 영상 파일 ${chosen.reduce((n, r) => n + r.todo.length, 0)}개(${mb(bytes)}) · 목차 ${chosen.filter((r) => r.chapters).length}개 · 자막 ${chosen.filter((r) => r.subs).length}개`);
    for (const r of chosen) console.log(`    - ${r.folder} → ${r.title}: ${[r.todo.length ? `영상 ${r.todo.map((q) => q + 'p').join('·')}` : '', r.chapters ? '목차' : '', r.subs ? '자막' : ''].filter(Boolean).join(' + ')}`);
    const y = await ask('  올릴까요? (y 입력 후 Enter): ');
    if (y.toLowerCase() !== 'y') { console.log('  취소했어요.'); continue; }
    const fails = await runUploads(chosen, log);
    const tail = `\n===== ${chosen.length}개 게임 중 실패 ${fails.length}건 =====` + (fails.length ? '\n' + fails.map((x) => '  ✕ ' + x).join('\n') : '');
    console.log(tail);
    fs.appendFileSync(REPORT_FILE, `\r\n골라서 올리기 (${new Date().toLocaleString('ko-KR')})\r\n` + chosen.map((r) => `  ${r.folder}`).join('\r\n') + tail.replace(/\n/g, '\r\n') + '\r\n', 'utf8');
    onServer = await loadServer();
    rows = rows.map((r) => (chosen.some((c) => c.folder === r.folder) ? planRow(r.folder, games, pairs, log, onServer) : r));
  }
  console.log('끝냈어요. 관리자 웹에서 "손님 앱 새로고침"을 누르면 패드에 반영돼요.');
}

// ── 158차: 메뉴 위 게임 목록 (--list) — 로그인·인터넷 없이 이 컴퓨터의 업로드 기록과 폴더만 봄 ──
function gameDirs() {
  return fs.readdirSync(ROOT, { withFileTypes: true })
    .filter((d) => d.isDirectory() && !d.name.startsWith('_') && !d.name.startsWith('.') && !d.name.startsWith('공용_') && !SKIP_DIRS.has(d.name))
    .map((d) => d.name).sort((a, b) => a.localeCompare(b, 'ko'));
}
const dispWidth = (s) => [...s].reduce((w, ch) => w + (/[ᄀ-ᅟ⺀-꓏가-힣豈-﫿＀-｠￠-￦]/.test(ch) ? 2 : 1), 0);
function wrapNames(names, width = 74, indent = '    ') {
  const out = [];
  let line = '';
  for (const n of names) {
    const add = line ? `  ${n}` : n;
    if (line && dispWidth(indent + line + add) > width) { out.push(indent + line); line = n; } else line += add;
  }
  if (line) out.push(indent + line);
  return out;
}
function listMode() {
  if (!fs.existsSync(ROOT)) { console.log(`  (영상 폴더가 없어요: ${ROOT})`); return; }
  const log = fs.existsSync(LOG_FILE) ? JSON.parse(fs.readFileSync(LOG_FILE, 'utf8')) : { uploads: {} };
  const byFolder = new Map(); // 폴더 → { '1080': 기록, '720': 기록 }
  for (const [k, v] of Object.entries(log.uploads || {})) {
    if (!v || !v.folder) continue;
    const q = k.split(':')[1];
    const m = byFolder.get(norm(v.folder)) || {};
    m[q] = v;
    byFolder.set(norm(v.folder), m);
  }
  const pairs = loadPairs();
  const groups = { up: [], newer: [], ready: [], check: {}, skip: [], none: [] };
  let lastState = {};
  try { lastState = JSON.parse(fs.readFileSync(STATE_FILE, 'utf8')).games || {}; } catch {}
  const shortWhy = (w) => /못 찾음/.test(w) && !/비슷한/.test(w) ? '매장 게임 목록에 없음'
    : /비슷한/.test(w) ? '이름이 조금 다름' : /BGG 번호가 없음/.test(w) ? 'BGG 번호 없음'
    : /폴더 두 개/.test(w) ? 'BGG 번호 겹침' : /못 읽음/.test(w) ? '파일 아직 만드는 중?' : '확인 필요';
  for (const name of gameDirs()) {
    const pv = pairs.get(norm(name));
    if (pv && /^건너뛰기$|^skip$/i.test(pv)) { groups.skip.push(name); continue; }
    let pick;
    try { pick = pickFiles(path.join(ROOT, name)); } catch { pick = { reason: '읽기 실패' }; }
    const done = byFolder.get(norm(name));
    if (pick.reason) { (done ? groups.up : groups.none).push(name); continue; }
    if (!done) {
      const st = lastState[name];
      if (st && (st.status === '확인 필요' || st.status === '막힘') && !pv) { { const w = shortWhy(st.why); (groups.check[w] ||= []).push(name); } continue; }
      groups.ready.push(name); continue;
    }
    const same = ['1080', '720'].every((q) => !pick[`q${q}`] || (done[q] && done[q].name === pick[`q${q}`].name && done[q].size === pick[`q${q}`].size));
    (same ? groups.up : groups.newer).push(name);
  }
  const show = (title, names, note = '') => {
    console.log(`  ${title} ${names.length}개${note}`);
    if (names.length) for (const l of wrapNames(names)) console.log(l);
    console.log('');
  };
  console.log('  ── 게임 목록 (이 컴퓨터에서 올린 기록 기준) ──');
  // 269차: [올라감]은 웹(관리자·운영자)처럼 '영상이 붙은 매장 게임 수'로 셈 — BGG 번호가 같은 매장 게임은 영상 1개를 같이 씀
  let cache = null;
  try { cache = JSON.parse(fs.readFileSync(GAMES_CACHE, 'utf8')); if (cache.store !== STORE) cache = null; } catch {}
  if (cache) {
    const folderBgg = new Map();
    for (const [k, v] of Object.entries(log.uploads || {})) if (v && v.folder) folderBgg.set(norm(v.folder), String(k.split(':')[0]));
    const byBgg = new Map();
    for (const g of cache.games || []) { const a = byBgg.get(String(g.g)) || []; a.push(g.t); byBgg.set(String(g.g), a); }
    let total = 0;
    const extra = [];
    const seen = new Set(); // 같은 BGG 번호를 폴더 두 개로 올린 적이 있어도 한 번만 셈
    for (const name of groups.up) {
      const bgg = folderBgg.get(norm(name));
      if (bgg && seen.has(bgg)) continue;
      if (bgg) seen.add(bgg);
      const titles = byBgg.get(bgg) || [];
      total += Math.max(titles.length, 1);
      if (titles.length > 1) {
        const i = Math.max(0, titles.findIndex((t) => norm(t) === norm(name)));
        for (const t of titles.filter((_, j) => j !== i)) extra.push(`${t}(${name} 영상)`);
      }
    }
    console.log(`  [올라감] ${total}개${total !== groups.up.length ? `  (매장 게임 기준 · 영상은 ${groups.up.length}개)` : ''}`);
    for (const l of wrapNames(groups.up)) console.log(l);
    if (extra.length) {
      console.log('    + 같은 영상을 쓰는 매장 게임:');
      for (const l of wrapNames(extra, 74, '      ')) console.log(l);
    }
    console.log('');
  } else {
    show('[올라감]', groups.up, '  (매장 게임 수로 세려면 1번 미리 보기를 한 번 하세요)');
  }
  if (groups.newer.length) show('[새 버전 있음 — 3번 하면 바꿈]', groups.newer);
  show('[아직 안 올림 — 올릴 수 있음]', groups.ready);
  const checkN = Object.values(groups.check).reduce((n, a) => n + a.length, 0);
  if (checkN) {
    console.log(`  [확인 필요 — 안 올라감] ${checkN}개  ("룰 영상 게임 짝.txt"에 BGG 번호를 적으면 올라감)`);
    for (const [why, names] of Object.entries(groups.check)) {
      console.log(`    · ${why}:`);
      for (const l of wrapNames(names, 74, '      ')) console.log(l);
    }
    console.log('');
  }
  show('[영상 아직 없음 — TTS 완성본 없음]', groups.none);
  if (groups.skip.length) show('[짝 파일에서 건너뛰기]', groups.skip);
  // 166차: 목차 — 영상이 있는 게임 중 같은 버전 챕터 파일이 없는 것 / 이 컴퓨터에서 목차를 아직 안 올린 것
  const chFolders = new Set(Object.values(log.chapters || {}).map((c) => norm(c.folder)));
  const noFile = [], notSent = [];
  for (const name of [...groups.up, ...groups.newer]) {
    let pick;
    try { pick = pickFiles(path.join(ROOT, name)); } catch { continue; }
    if (pick.reason) continue;
    if (!chapterFileOf(path.join(ROOT, name), pick.ver)) noFile.push(name);
    else if (!chFolders.has(norm(name))) notSent.push(name);
  }
  if (notSent.length) show('[목차 아직 안 올림 — 3번 하면 목차만 올라감]', notSent);
  if (noFile.length) show('[목차 없음 — 같은 버전 챕터 파일 없음]', noFile);
  // 187차: 외국어 자막 — 영상이 올라간 게임 중 번역 자막이 있는데 이 컴퓨터에서 아직 안 올린(또는 번역이 바뀐) 것 / 번역 전
  const subByFolder = new Map(Object.values(log.subs || {}).map((x) => [norm(x.folder), x]));
  const subNotSent = [], subNone = [];
  for (const name of [...groups.up, ...groups.newer]) {
    let pick;
    try { pick = pickFiles(path.join(ROOT, name)); } catch { continue; }
    if (pick.reason) continue;
    const sub = subFilesOf(path.join(ROOT, name), pick.ver);
    if (!sub || sub.missing) { subNone.push(name); continue; }
    const lg = subByFolder.get(norm(name));
    if (!lg || lg.hash !== sub.hash) subNotSent.push(name);
  }
  if (subNotSent.length) show('[자막 아직 안 올림 — 3번 하면 자막만 올라감]', subNotSent);
  if (subNone.length) show("[자막 없음 — '룰 영상 자막 번역하기.bat'로 번역 먼저]", subNone);
  console.log('  ※ [아직 안 올림]도 1번 미리 보기에서 BGG 번호·파일 검사를 한 번 더 해요. 자세한 이유는 1번에서.');
}

if (args.includes('--list')) {
  try { listMode(); } catch (e) { console.log('  (게임 목록을 못 읽었어요: ' + e.message + ')'); }
} else if (args.includes('--pick')) {
  pickMode().catch((e) => { console.error('\n오류: ' + e.message); process.exitCode = 1; }).finally(closeInput);
} else {
  main().catch((e) => { console.error('\n오류: ' + e.message); process.exitCode = 1; }).finally(closeInput);
}

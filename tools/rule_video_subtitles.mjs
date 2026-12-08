// 룰 영상 외국어 자막 만들기 (176차, 2026-11-30)
// 영상에 박힌 한국어 자막(SRT)을 영어·중국어(간체)·일본어로 옮겨 손님 패드용 WebVTT 자막을 만듦.
//   node tools/rule_video_subtitles.mjs --root "<룰 설명 영상 폴더>" [--go] [--only 게임1,게임2] [--model claude-sonnet-5-5]
//   --go 없으면 미리 보기만(번역 안 함, 아무 파일도 안 씀). --list는 bat 메뉴 위 게임 목록(인터넷·키 없이 폴더만 봄, 177차).
//   --pick은 번호로 게임을 골라 번역(3 / 1,4,7 / 2-5 / a, 이미 완성된 게임은 다시 번역할지 물어봄, 178차).
// 고르는 규칙: <게임>/영상결과물/완성본/ 에서 올리는 영상(rule_video_upload.mjs와 같은 규칙 — TTS 완성본, 버전 높은 것)과
//   같은 버전의 <게임>_자막[_vN]_TTS[_N].srt (TTS 완성본 기준 = 앞 10초 잘린 시간). _자막_TTS_v2 처럼 v가 뒤에 붙은 것도 읽음.
// 번역 저장: <게임>/자막/<게임>_자막번역.json — { lines: { "<한국어 자막>": { en, zh, ja } } }
//   ★ 이 파일이 번역의 원본. 사람이 고쳐도 되고, 새 게임은 Claude가 대본을 쓸 때 미리 채워 둘 수 있음(CLAUDE.md).
//   이미 있는 줄은 다시 번역하지 않음 → 빠진 줄만 Claude API로 번역(게임 하나를 통째로 보내 용어를 맞춤).
// 결과: 완성본/<SRT 이름>.en.vtt · .zh.vtt · .ja.vtt (이 도구가 관리하는 파일 — 번역이 바뀌면 다시 씀)
//   188차: 자막 번호 줄에 'ko=<한국어 글자 폭>'을 붙임(예: '3 ko=14.2') — 패드가 박힌 한국어 자막 바를 덮을 폭
// 키: ANTHROPIC_API_KEY 환경 변수 또는 실행할 때 물어봄(화면에 안 보임, 저장 안 함). 번역할 줄이 없으면 안 물어봄.
import fs from 'node:fs';
import path from 'node:path';
import readline from 'node:readline';
import { fileURLToPath } from 'node:url';

const args = process.argv.slice(2);
const opt = (k) => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : null; };
const ROOT = opt('--root') || 'C:\\Users\\doyus\\Desktop\\룰 설명 영상';
const STORE = opt('--store') || 'platform6';
const GO = args.includes('--go');
const ONLY = (opt('--only') || '').split(',').map((s) => s.trim()).filter(Boolean);
const MODEL = opt('--model') || process.env.GODORI_SUB_MODEL || 'claude-sonnet-5-5';
const PARALLEL = Number(opt('--parallel') || 3);
const OUT_DIR = opt('--out') || path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const REPORT_FILE = path.join(OUT_DIR, '룰 영상 자막 번역 결과.txt');
const PAIR_FILE = path.join(OUT_DIR, '룰 영상 게임 짝.txt');
const API_URL = (process.env.ANTHROPIC_BASE_URL || 'https://api.anthropic.com').replace(/\/$/, '');
const FIRESTORE = process.env.GODORI_FIRESTORE ||
  'https://firestore.googleapis.com/v1/projects/platform6-boardpad/databases/(default)/documents';
const WEB_KEY = 'AIzaSyBhoce8Bguh7qXj8hHOL7-sWYcp8IBm5a8'; // 웹 앱 공개 키 (rule_video_upload.mjs와 같음)
const SKIP_DIRS = new Set(['업로드용', 'Claude outputs', '게임 보조 종이들', '인트로 영상']);
const LANGS = ['en', 'zh', 'ja'];
const LIMIT = { en: 55, zh: 24, ja: 28 }; // 자막 바 한 줄 권장 길이(넘으면 보고서에 '긴 줄'로만 알림)
const CHUNK = 80; // 한 번에 보내는 줄 수 (190차: 120 → 80 — 답이 잘리는 게임이 있어서, 잘리면 더 나눔)

const norm = (s) => String(s || '').normalize('NFC').toLowerCase().replace(/[\s\-_:·.,!?'"’()\[\]~&+]/g, '');
const keyOf = (s) => String(s || '').normalize('NFC').replace(/\*\*/g, '').replace(/\s+/g, ' ').trim();

// ── 1. 폴더에서 영상 버전 · SRT 고르기 ──
function videoVer(dir) {
  // rule_video_upload.mjs parseName/pickFiles와 같은 규칙: 1080p 중 버전 높은 것, 없으면 720p
  const list = fs.readdirSync(dir).map((f) => /_룰설명(?:_v(\d+))?_TTS_(1080|720)p(?:_(\d+))?\.mp4$/i.exec(f))
    .filter(Boolean).map((m) => ({ ver: Number(m[1] || 1), q: m[2] }));
  if (!list.length) return null;
  const of = (q) => list.filter((x) => x.q === q).map((x) => x.ver);
  const v1080 = of('1080');
  return v1080.length ? Math.max(...v1080) : Math.max(...of('720'));
}
const SUB_RE = /_자막(?:_v(\d+))?_TTS(?:_v(\d+))?(?:_(\d+))?\.srt$/;
function pickSrt(dir, ver) {
  const list = fs.readdirSync(dir).map((f) => ({ f, m: SUB_RE.exec(f) })).filter((x) => x.m)
    .map((x) => ({ f: x.f, ver: Number(x.m[1] || x.m[2] || 1), n: Number(x.m[3] || 1), t: fs.statSync(path.join(dir, x.f)).mtimeMs }))
    .filter((x) => x.ver === ver)
    .sort((a, b) => b.n - a.n || b.t - a.t);
  return list[0] ? list[0].f : null;
}

function parseSrt(text) {
  const t = String(text).replace(/^\uFEFF/, '').replace(/\r\n?/g, '\n');
  const cues = [];
  for (const block of t.split(/\n\s*\n/)) {
    const lines = block.split('\n').map((l) => l.trim()).filter(Boolean);
    const i = lines.findIndex((l) => l.includes('-->'));
    if (i < 0) continue;
    const m = /(\d+):(\d+):(\d+)[,.](\d+)\s*-->\s*(\d+):(\d+):(\d+)[,.](\d+)/.exec(lines[i]);
    if (!m) continue;
    const sec = (h, mi, s, ms) => Number(h) * 3600 + Number(mi) * 60 + Number(s) + Number(ms.padEnd(3, '0').slice(0, 3)) / 1000;
    const text2 = keyOf(lines.slice(i + 1).join(' '));
    if (!text2 || text2.includes('여기부분')) continue;
    cues.push({ start: sec(m[1], m[2], m[3], m[4]), end: sec(m[5], m[6], m[7], m[8]), text: text2 });
  }
  return cues;
}

function vttTime(t) {
  const ms = Math.round(t * 1000);
  const p = (n, w = 2) => String(n).padStart(w, '0');
  return `${p(Math.floor(ms / 3600000))}:${p(Math.floor(ms / 60000) % 60)}:${p(Math.floor(ms / 1000) % 60)}.${p(ms % 1000, 3)}`;
}
// 188차: 영상에 박힌 한국어 자막 바의 글자 폭(em = 29px 글자 크기 기준). 패드가 외국어 자막 띠를 이 폭 이상으로 그려 한국어를 덮음
function koEm(text) {
  let w = 0;
  for (const ch of String(text)) {
    if (ch === ' ') w += 0.25;
    else if (/[0-9]/.test(ch)) w += 0.58;
    else if (/[A-Za-z]/.test(ch)) w += 0.6;
    else if (/[.,!?:;'"()\-~·…/%+=]/.test(ch)) w += 0.4;
    else w += 0.88; // 한글 한 글자 ≈ 0.88em (꼬치의달인 1080p 화면에서 잰 바 폭 508~514px(1280 기준)에 맞춤)
  }
  return Math.round(w * 10) / 10;
}
function toVtt(cues, lines, lang) {
  let out = 'WEBVTT\n\n';
  let n = 0;
  for (const c of cues) {
    const tr = lines[c.text] && String(lines[c.text][lang] || '').trim();
    if (!tr) continue;
    n++;
    out += `${n} ko=${koEm(c.text)}\n${vttTime(c.start)} --> ${vttTime(c.end)}\n${tr.replace(/\s*\n\s*/g, ' ').replace(/-->/g, '→')}\n\n`;
  }
  return out;
}

function gameDirs() {
  return fs.readdirSync(ROOT, { withFileTypes: true })
    .filter((d) => d.isDirectory() && !d.name.startsWith('_') && !d.name.startsWith('.') && !d.name.startsWith('공용_') && !SKIP_DIRS.has(d.name))
    .map((d) => d.name).sort((a, b) => a.localeCompare(b, 'ko'));
}

function transPath(game) { return path.join(ROOT, game, '자막', `${game}_자막번역.json`); }
function loadTrans(game) {
  const p = transPath(game);
  if (!fs.existsSync(p)) return { lines: {} };
  const j = JSON.parse(fs.readFileSync(p, 'utf8').replace(/^\uFEFF/, ''));
  const lines = {};
  for (const [k, v] of Object.entries(j.lines || {})) lines[keyOf(k)] = v;
  return { ...j, lines };
}
function saveTrans(game, data) {
  const p = transPath(game);
  fs.mkdirSync(path.dirname(p), { recursive: true });
  const body = {
    _설명: '룰 영상 외국어 자막 번역 (tools/rule_video_subtitles.mjs). 한국어 자막 줄 → en(영어)·zh(중국어 간체)·ja(일본어). 고쳐도 됨 — 다시 돌리면 VTT에 반영.',
    lines: data.lines,
  };
  fs.writeFileSync(p, JSON.stringify(body, null, 2) + '\n', 'utf8');
}

// ── 2. 게임 이름(공식 영어·중국어·일본어 이름) — 번역 힌트용, 못 찾아도 번역은 함 ──
async function loadGames() {
  const out = [];
  let page = '';
  const fields = ['title', 'geekId', 'bggName', 'nameZh', 'nameJa'].map((f) => `&mask.fieldPaths=${f}`).join('');
  const val = (v) => v && (v.stringValue ?? v.integerValue ?? v.doubleValue ?? null);
  for (let i = 0; i < 20; i++) {
    const r = await fetch(`${FIRESTORE}/stores/${STORE}/games?pageSize=300${fields}&key=${WEB_KEY}` + (page ? `&pageToken=${encodeURIComponent(page)}` : ''));
    if (!r.ok) throw new Error(`게임 목록 ${r.status}`);
    const j = await r.json();
    for (const d of j.documents || []) {
      const f = d.fields || {};
      out.push({ title: String(val(f.title) || ''), geekId: String(val(f.geekId) ?? '').trim(),
        en: val(f.bggName), zh: val(f.nameZh), ja: val(f.nameJa) });
    }
    if (!j.nextPageToken) break;
    page = j.nextPageToken;
  }
  return out;
}
function loadPairs() {
  const m = new Map();
  if (!fs.existsSync(PAIR_FILE)) return m;
  for (const line of fs.readFileSync(PAIR_FILE, 'utf8').replace(/^\uFEFF/, '').split(/\r?\n/)) {
    const t = line.replace(/#.*/, '').trim();
    const i = t.lastIndexOf('=');
    if (i > 0) m.set(norm(t.slice(0, i)), t.slice(i + 1).trim());
  }
  return m;
}
function namesOf(game, games, pairs) {
  const p = pairs.get(norm(game));
  const g = (p && /^\d+$/.test(p) && games.find((x) => x.geekId === p)) || games.find((x) => norm(x.title) === norm(game));
  return g ? { ko: g.title, en: g.en || null, zh: g.zh || null, ja: g.ja || null } : { ko: game };
}

// ── 3. Claude API ──
const SYSTEM = [
  '너는 보드게임 룰 설명 영상의 한국어 자막을 외국인 손님용 자막으로 옮기는 전문 번역가야.',
  '입력은 한 게임의 자막 줄 목록(영상 순서). 앞뒤 문맥을 보고 규칙이 정확히 전달되게 옮겨.',
  '규칙:',
  '1) 줄마다 en(영어), zh(중국어 간체), ja(일본어)로 옮겨. 줄을 합치거나 나누지 말고, 입력의 모든 i에 답해.',
  '2) 영상 아래 자막 바에 한 줄로 나와. 짧고 자연스럽게 — en 55자, zh 24자, ja 28자 이내를 목표로.',
  '3) 숫자·인원·횟수·조건은 하나도 빠뜨리거나 더하지 마. 원문에 없는 설명을 덧붙이지 마.',
  '4) 카드·토큰·행동 이름 같은 게임 용어는 한 게임 안에서 같은 말로 통일.',
  '5) 플레이어 이름은 고정: 철수=Cheolsu/哲洙/チョルス, 영희=Younghee/英姬/ヨンヒ, 민호=Minho/珉浩/ミノ, 수진=Sujin/秀珍/スジン, 지훈=Jihoon/志勋/ジフン, 은지=Eunji/恩智/ウンジ.',
  '6) 말투: en 간결한 현재형 설명, zh 简洁的书面语, ja です・ます調.',
  '7) "인원 : 2~4인 플레이 시간 : 15분" 같은 줄 → en "Players: 2–4 · Play time: 15 min", zh "人数：2–4人 · 游戏时间：15分钟", ja "人数：2〜4人 · プレイ時間：15分".',
  '8) 줄바꿈·마크다운 쓰지 마. 단 카드·문제 이름이나 소리 내어 말하는 대사(「」 또는 "" 안의 글)는 따옴표를 꼭 살려: en "…", zh “…”, ja 「…」. 영어 줄에 「」를 쓰지 마.',
  '9) 게임 이름(이 게임 제목)은 en·zh·ja 모두 주어진 영어 공식 이름을 그대로 써(손님 패드가 외국어 화면에서 게임 이름을 영어로 보여 줘서 맞춤). 번역하거나 《》·「」로 감싸지 마. 영어 이름이 없을 때만 한국어 이름을 영어로 옮겨 세 언어에 똑같이.',
  '10) 자리 표현은 통일: "Y의 왼쪽 X" → en "X, on Y\'s left" / zh "Y左边的X" / ja "Yの左隣のX" (오른쪽도 같은 모양).',
  '11) 예시에서 누가 답을 말하는 줄은 세 언어 모두 "이름: 답, 답, 답!" 모양 — en "Cheolsu: sneakers, …!", zh "哲洙：运动鞋、…！", ja "チョルス：スニーカー、…！".',
  '12) 타이머·모래시계를 뒤집다 → en "flip", zh "翻转", ja "ひっくり返す". 가장 어린 사람 → zh "年龄最小的玩家", ja "一番年下の人".',
  '13) 직역투를 피하고 그 언어 원어민이 보드게임 설명서에서 쓰는 자연스러운 표현으로.',
  '답은 JSON 하나만: {"lines":[{"i":1,"en":"…","zh":"…","ja":"…"}, …]}',
].join('\n');

// 179차: 키는 한 번 넣으면 boardpad-app\\비밀값 모음\\Claude API 키.txt 에 저장(295차부터 이 폴더)(저장소 밖 — GitHub에 안 올라감) → 다음부터 안 물어봄.
//   저장된 키가 틀리면(401) 그때만 다시 물어보고 새 키로 바꿔 저장. 환경 변수 ANTHROPIC_API_KEY가 있으면 그게 먼저(저장 안 함).
const KEY_FILE = path.join(path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..'), '비밀값 모음', 'Claude API 키.txt'); // 294·295차: 결과는 --out(룰 설명 영상 관리), 키는 boardpad-app\\비밀값 모음
function readKeyFile() {
  try {
    const t = fs.readFileSync(KEY_FILE, 'utf8').replace(/^\uFEFF/, '');
    return t.split(/\r?\n/).map((x) => x.trim()).find((x) => x && !x.startsWith('#')) || '';
  } catch { return ''; }
}
let apiKey = process.env.ANTHROPIC_API_KEY || '';
let keySource = apiKey ? 'env' : '';
if (!apiKey) { apiKey = readKeyFile(); if (apiKey) keySource = 'file'; }
let keySaved = false;
function saveKey() {
  if (keySource !== 'prompt' || keySaved) return;
  keySaved = true;
  try {
    fs.mkdirSync(path.dirname(KEY_FILE), { recursive: true }); // 295차
    fs.writeFileSync(KEY_FILE, '# Claude API 키 (룰 영상 자막 번역용, rule_video_subtitles.mjs). 다른 사람에게 보내거나 GitHub에 올리지 마세요.\r\n' +
      '# 키를 바꾸려면 아래 줄을 고치거나 이 파일을 지우면 다음에 다시 물어봐요.\r\n' + apiKey + '\r\n', 'utf8');
    console.log(`  (키를 저장했어요 — 다음부터는 안 물어봐요: ${KEY_FILE})`);
  } catch (e) { console.log(`  (키를 저장하지 못했어요: ${e.message})`); }
}
function askHidden(q) {
  return new Promise((resolve) => {
    const rl = readline.createInterface({ input: process.stdin, output: process.stdout, terminal: true });
    rl._writeToOutput = (s) => { if (s.includes(q)) process.stdout.write(q); };
    rl.question(q, (a) => { rl.close(); process.stdout.write('\n'); resolve(a.trim()); });
  });
}
const usage = { input: 0, output: 0, calls: 0 };
async function callClaude(names, list) {
  const head = [`게임 이름(한국어): ${names.ko}`,
    names.en ? `영어 공식 이름(세 언어 모두 이걸로): ${names.en}` : null].filter(Boolean).join('\n'); // 185차: 외국어 화면 게임 이름 = 영어(167차 결정)
  const body = {
    model: MODEL, max_tokens: 16000, system: SYSTEM,
    messages: [{ role: 'user', content: `${head}\n\n자막 줄:\n${list.map((t, k) => `${k + 1}\t${t}`).join('\n')}` }],
  };
  const r = await fetch(`${API_URL}/v1/messages`, {
    method: 'POST',
    headers: { 'content-type': 'application/json', 'x-api-key': apiKey, 'anthropic-version': '2023-06-01' },
    body: JSON.stringify(body),
  });
  const txt = await r.text();
  if (!r.ok) { const e = new Error(`API ${r.status}: ${txt.slice(0, 300)}`); e.status = r.status; throw e; }
  const j = JSON.parse(txt);
  saveKey(); // 처음 입력한 키가 맞으면 저장
  usage.calls++; usage.input += j.usage?.input_tokens || 0; usage.output += j.usage?.output_tokens || 0;
  if (j.stop_reason === 'max_tokens') { const e = new Error('답이 너무 길어서 잘림'); e.code = 'MAX_TOKENS'; throw e; }
  const s = (j.content || []).filter((c) => c.type === 'text').map((c) => c.text).join('');
  const a = s.indexOf('{'), b = s.lastIndexOf('}');
  if (a < 0 || b < a) throw new Error('JSON 없음');
  const out = JSON.parse(s.slice(a, b + 1));
  const got = new Map();
  for (const x of out.lines || []) got.set(Number(x.i), x);
  const res = [];
  for (let k = 0; k < list.length; k++) {
    const x = got.get(k + 1);
    if (!x) throw new Error(`${k + 1}번째 줄 답이 없음`);
    const one = {};
    for (const l of LANGS) {
      const v = String(x[l] || '').replace(/\s*\n\s*/g, ' ').trim();
      if (!v) throw new Error(`${k + 1}번째 줄 ${l} 빈 답`);
      one[l] = v;
    }
    res.push(one);
  }
  return res;
}
// 190차: 답이 잘리면(max_tokens) 같은 묶음을 다시 보내지 않고 반으로 나눠 보냄(예전엔 3번 다시 보내 토큰만 버림). 10줄까지 나눔
async function translatePart(names, part) {
  let last;
  for (let t = 1; t <= 3; t++) {
    try { return await callClaude(names, part); } catch (e) {
      last = e;
      if (e.code === 'MAX_TOKENS') {
        if (part.length <= 10) throw e;
        const half = Math.ceil(part.length / 2);
        console.log(`    (${names.ko}: 답이 길어서 ${part.length}줄을 ${half}줄씩 나눠 다시)`);
        return [...await translatePart(names, part.slice(0, half)), ...await translatePart(names, part.slice(half))];
      }
      if (e.status === 401 || e.status === 403 || e.status === 400 && /credit|balance/i.test(e.message)) throw e; // 키·크레딧 문제는 다시 해도 같음
      await new Promise((r) => setTimeout(r, (e.status === 429 || e.status === 529 ? 20000 : 3000) * t));
    }
  }
  throw last;
}
async function translate(names, list) {
  const out = [];
  for (let s = 0; s < list.length; s += CHUNK) out.push(...await translatePart(names, list.slice(s, s + CHUNK)));
  return out;
}

// ── 4. 실행 ──
function planGame(game) {
  const dir = path.join(ROOT, game, '영상결과물', '완성본');
  if (!fs.existsSync(dir)) return { game, skip: '완성본 폴더 없음' };
  const ver = videoVer(dir);
  if (!ver) return { game, skip: 'TTS 완성본 영상 없음' };
  const srt = pickSrt(dir, ver);
  if (!srt) return { game, problem: `같은 버전(v${ver})의 _자막…_TTS.srt 없음` };
  const cues = parseSrt(fs.readFileSync(path.join(dir, srt), 'utf8'));
  if (!cues.length) return { game, problem: `${srt} 에 자막 줄이 없음` };
  let trans;
  try { trans = loadTrans(game); } catch (e) { return { game, problem: `${game}_자막번역.json 을 못 읽음: ${e.message}` }; }
  const uniq = [...new Set(cues.map((c) => c.text))];
  const missing = uniq.filter((t) => !LANGS.every((l) => trans.lines[t] && String(trans.lines[t][l] || '').trim()));
  return { game, dir, ver, srt, cues, trans, uniq, missing };
}

function writeVtts(p) {
  const stem = p.srt.replace(/\.srt$/i, '');
  const res = [];
  for (const l of LANGS) {
    const file = path.join(p.dir, `${stem}.${l}.vtt`);
    const body = toVtt(p.cues, p.trans.lines, l);
    const old = fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : null;
    if (old !== body) { fs.writeFileSync(file, body, 'utf8'); res.push(`${l} ${old == null ? '새로' : '바꿈'}`); }
  }
  return res;
}

function longLines(p) {
  const out = [];
  for (const t of p.uniq) {
    const v = p.trans.lines[t];
    if (!v) continue;
    for (const l of LANGS) if ([...String(v[l] || '')].length > LIMIT[l]) out.push(`${l} ${[...v[l]].length}자: ${v[l]}  ← ${t}`);
  }
  return out;
}

// ── 177차: 메뉴 위 게임 목록 (--list) — 인터넷·키 없이 폴더만 봄 ──
const dispWidth = (s) => [...s].reduce((w, ch) => w + (/[ᄀ-ᅟ⺀-꓏가-힣豈-﫿＀-｠￠-￦]/.test(ch) ? 2 : 1), 0);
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
function vttUpToDate(p) {
  const stem = p.srt.replace(/\.srt$/i, '');
  return LANGS.every((l) => {
    const file = path.join(p.dir, `${stem}.${l}.vtt`);
    return fs.existsSync(file) && fs.readFileSync(file, 'utf8') === toVtt(p.cues, p.trans.lines, l);
  });
}
function listMode() {
  if (!fs.existsSync(ROOT)) { console.log(`  (영상 폴더가 없어요: ${ROOT})`); return; }
  const g = { done: [], make: [], part: [], todo: [], check: [], none: [] };
  let todoChars = 0;
  for (const name of gameDirs()) {
    let p;
    try { p = planGame(name); } catch (e) { p = { game: name, problem: e.message }; }
    if (p.skip) { g.none.push(name); continue; }
    if (p.problem) { g.check.push(`${name} — ${p.problem}`); continue; }
    if (p.missing.length) {
      todoChars += p.missing.join('').length;
      if (p.missing.length < p.uniq.length) g.part.push(`${name}(${p.missing.length}줄)`); else g.todo.push(name);
      continue;
    }
    (vttUpToDate(p) ? g.done : g.make).push(name);
  }
  const show = (title, names) => {
    console.log(`  ${title} ${names.length}개`);
    for (const l of wrapNames(names)) console.log(l);
    console.log('');
  };
  console.log('  ── 게임 목록 (이 컴퓨터의 영상 폴더 기준) ──');
  show('[자막 완성 — en·zh·ja 자막 파일 있음]', g.done);
  if (g.make.length) show('[번역은 다 있음 — 자막 파일 아직 안 만듦/바뀜, 3번 하면 키 없이 만듦]', g.make);
  if (g.part.length) show('[일부만 번역 — 새 버전에서 바뀐 줄 남음, (남은 줄)]', g.part);
  show('[아직 번역 안 함]', g.todo);
  if (g.part.length || g.todo.length) console.log(`    → 번역할 한국어 ${todoChars.toLocaleString()}자\n`);
  if (g.check.length) {
    console.log(`  [확인 필요 — 자막 못 만듦] ${g.check.length}개`);
    for (const c of g.check) console.log(`    · ${c}`);
    console.log('');
  }
  show('[영상 아직 없음 — TTS 완성본 없음]', g.none);
}

// ── 178차: 입력 한 곳에서 받기 (번호 고르기·키 입력이 같은 줄 읽기를 씀, 키는 화면에 안 보임) ──
let rlShared = null;
let rlClosed = false;
let muted = false;
const lineQ = [];
const lineWaiters = [];
function nextLine() {
  if (!rlShared) {
    rlShared = readline.createInterface({ input: process.stdin, output: process.stdout, terminal: !!process.stdin.isTTY });
    rlShared._writeToOutput = (s) => { if (!muted) process.stdout.write(s); };
    rlShared.on('line', (l) => (lineWaiters.length ? lineWaiters.shift()(l) : lineQ.push(l)));
    rlShared.on('close', () => { rlClosed = true; while (lineWaiters.length) lineWaiters.shift()(''); });
  }
  if (lineQ.length) return Promise.resolve(lineQ.shift());
  if (rlClosed) return Promise.resolve('');
  return new Promise((r) => lineWaiters.push(r));
}
async function ask(q, hidden = false) {
  process.stdout.write(q);
  muted = hidden;
  const a = await nextLine();
  muted = false;
  if (hidden) process.stdout.write('\n');
  return String(a).replace(/^\uFEFF/, '').trim();
}
function closeInput() { if (rlShared) rlShared.close(); }
const PICK = args.includes('--pick');
const getKey = (q) => (PICK ? ask(q, true) : askHidden(q));

// 번역 + 자막 파일 + 보고서. redo: 처음부터 다시 번역할 게임 이름
async function runGames(plans, { redo = new Set() } = {}) {
  for (const p of plans) if (redo.has(p.game)) p.missing = p.uniq.slice();
  usage.calls = 0; usage.input = 0; usage.output = 0; // 이번 실행 것만 보고
  const todo = plans.filter((p) => p.missing.length);
  let games = null, pairs = new Map();
  const done = [], failedMap = new Map(), vttLog = [];
  let stop = null;
  for (let round = 0; round < 2; round++) {
    const left = todo.filter((p) => p.missing.length);
    if (!left.length) break;
    if (!apiKey) {
      apiKey = await getKey('Claude API 키를 붙여 넣고 Enter (입력 내용은 보이지 않아요, 한 번 넣으면 저장돼요): ');
      keySource = 'prompt';
    }
    if (!apiKey) { console.log('키가 없어서 번역은 못 해요. (이미 번역된 게임의 자막 파일만 만듦)'); break; }
    if (!games) {
      games = [];
      try { games = await loadGames(); pairs = loadPairs(); } catch (e) { console.log(`  (게임 공식 이름을 못 읽음 — 이름 없이 번역: ${e.message})`); }
    }
    stop = null;
    let badKey = false;
    const queue = left.slice();
    async function worker() {
      while (queue.length && !stop) {
        const p = queue.shift();
        try {
          const res = await translate(namesOf(p.game, games, pairs), p.missing);
          p.missing.forEach((t, k) => { p.trans.lines[t] = res[k]; });
          saveTrans(p.game, p.trans);
          done.push(p.game);
          failedMap.delete(p.game);
          console.log(`  ✓ ${p.game} 번역 ${p.missing.length}줄`);
          p.missing = [];
        } catch (e) {
          if (e.status === 401) { badKey = true; stop = '키가 맞지 않아요(401)'; break; }
          failedMap.set(p.game, e.message);
          console.log(`  ✗ ${p.game}: ${e.message}`);
          if (e.status === 403 || /credit|balance/i.test(e.message)) stop = e.message;
        }
      }
    }
    console.log(`\n번역 중... (게임 ${left.length}개, 한 게임에 30초~2분)`);
    await Promise.all(Array.from({ length: Math.max(1, PARALLEL) }, worker));
    if (badKey && round === 0) {
      console.log(keySource === 'file' ? `  저장된 키가 맞지 않아요 (${KEY_FILE}). 새 키를 넣어 주세요.` : '  키가 맞지 않아요. 다시 넣어 주세요.');
      apiKey = '';
      if (keySource === 'file') keySource = '';
      continue;
    }
    if (badKey) for (const p of todo.filter((x) => x.missing.length)) failedMap.set(p.game, '키가 맞지 않아요(401)');
    break;
  }
  const failed = [...failedMap].map(([g, m]) => `${g}: ${m}`);

  for (const p of plans) {
    if (p.missing.length) continue; // 번역이 빠진 게임은 자막 파일을 안 만듦(반쪽 자막 방지)
    const r = writeVtts(p);
    if (r.length) vttLog.push(`${p.game}: ${p.srt.replace(/\.srt$/i, '')}.{en,zh,ja}.vtt (${r.join(', ')})`);
  }

  const longs = plans.filter((p) => !p.missing.length).flatMap((p) => longLines(p).map((x) => `${p.game} · ${x}`));
  const now = new Date();
  const rep = [
    `룰 영상 외국어 자막 번역 결과 — ${now.toLocaleString('ko-KR', { timeZone: 'Asia/Seoul' })} (모델 ${MODEL})`,
    `대상 게임: ${plans.map((p) => p.game).join(', ')}`,
    '',
    `번역함 ${done.length}개 게임 · 실패 ${failed.length} · 자막 파일 만들거나 바꿈 ${vttLog.length}개 게임`,
    `API 호출 ${usage.calls}번 · 입력 토큰 ${usage.input.toLocaleString()} · 출력 토큰 ${usage.output.toLocaleString()}`,
    stop ? `★ 멈춤: ${stop}` : null,
    '',
    '[실패 — 다시 돌리면 실패한 것만 번역]', ...(failed.length ? failed : ['없음']), '',
    '[자막 파일]', ...(vttLog.length ? vttLog : ['바뀐 것 없음']), '',
    `[긴 줄 — 패드에서 두 줄로 보일 수 있음, 필요하면 <게임>\\자막\\<게임>_자막번역.json 에서 줄여 다시 실행] ${longs.length}개`, ...longs,
  ].filter((x) => x !== null);
  fs.writeFileSync(REPORT_FILE, '﻿' + rep.join('\r\n') + '\r\n', 'utf8');
  console.log(`\n번역함 ${done.length} · 실패 ${failed.length} · 자막 파일 ${vttLog.length}개 게임 · 출력 토큰 ${usage.output.toLocaleString()}`);
  console.log(`결과: ${REPORT_FILE}`);
  return { done, failed, vttLog };
}

async function main() {
  if (!fs.existsSync(ROOT)) { console.log(`영상 폴더가 없어요: ${ROOT}`); process.exit(1); }
  let dirs = gameDirs();
  if (ONLY.length) {
    const want = new Set(ONLY.map(norm));
    const found = dirs.filter((d) => want.has(norm(d)));
    const miss = ONLY.filter((o) => !dirs.some((d) => norm(d) === norm(o)));
    if (miss.length) console.log(`없는 게임 폴더: ${miss.join(', ')}`);
    dirs = found;
  }
  const plans = dirs.map(planGame);
  const ready = plans.filter((p) => p.cues);
  const todo = ready.filter((p) => p.missing.length);
  const chars = todo.reduce((s, p) => s + p.missing.join('').length, 0);

  console.log(`\n자막을 만들 수 있는 게임 ${ready.length}개 (확인 필요 ${plans.filter((p) => p.problem).length} · 영상 없음 ${plans.filter((p) => p.skip).length})`);
  console.log(`  번역이 다 있는 게임 ${ready.length - todo.length}개 · 번역할 게임 ${todo.length}개 (한국어 ${chars.toLocaleString()}자, 모델 ${MODEL})`);
  for (const p of plans.filter((x) => x.problem)) console.log(`  ⚠ ${p.game}: ${p.problem}`);

  if (!GO) {
    for (const p of todo) console.log(`  · ${p.game}  (${p.srt}, 자막 ${p.cues.length}줄 중 번역할 줄 ${p.missing.length})`);
    console.log('\n미리 보기만 했어요. 번역하려면 --go');
    return;
  }
  await runGames(ready);
}

// ── 178차: 번호로 골라서 번역 (--pick, bat 2번) — 룰 영상 올리기 4번과 같은 방식 ──
const cut = (str, w) => { // 화면 너비 w칸에 맞춰 자르고 채움(한글 2칸)
  let out = '';
  for (const ch of String(str)) { if (dispWidth(out + ch) > w) { out = out.slice(0, -1) + '…'; break; } out += ch; }
  return out + ' '.repeat(Math.max(0, w - dispWidth(out)));
};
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
function stateOf(p) {
  if (p.problem) return { label: `⚠ ${p.problem}`, todo: false };
  if (p.missing.length === p.uniq.length) return { label: `번역 안 함 (${p.uniq.length}줄)`, todo: true };
  if (p.missing.length) return { label: `일부만 번역 — ${p.missing.length}줄 남음`, todo: true };
  if (!vttUpToDate(p)) return { label: '번역 다 있음 — 자막 파일 만들 것(키 필요 없음)', todo: true };
  return { label: '✓ 자막 완성', todo: false, complete: true };
}
async function pickMode() {
  console.log(`영상 폴더: ${ROOT}`);
  if (!fs.existsSync(ROOT)) throw new Error('영상 폴더가 없어요: ' + ROOT);
  for (;;) {
    const plans = gameDirs().map((name) => { try { return planGame(name); } catch (e) { return { game: name, problem: e.message }; } });
    const shown = plans.filter((p) => !p.skip); // 영상 아직 없는 게임은 숨김
    const states = shown.map(stateOf);
    console.log('\n  ── 게임 골라서 번역하기 ──');
    shown.forEach((p, i) => console.log(`  ${String(i + 1).padStart(3)}. ${cut(p.game, 22)} ${states[i].label}`));
    const hidden = plans.length - shown.length;
    if (hidden) console.log(`  (영상 아직 없는 게임 ${hidden}개는 숨김)`);
    const todoIdx = states.map((s, i) => (s.todo ? i + 1 : 0)).filter(Boolean);
    const a = await ask(`\n  번역할 게임 번호 (예: 3 / 1,4,7 / 2-5 / a = 안 된 것 ${todoIdx.length}개 전부 / Enter = 끝내기): `);
    if (!a) break;
    const picks = parsePicks(a, shown.length, todoIdx);
    if (!picks || !picks.length) { console.log('  번호를 다시 적어 주세요.'); continue; }

    const chosen = [];
    const redo = new Set();
    for (const k of picks) {
      const p = shown[k - 1], s = states[k - 1];
      if (p.problem) { console.log(`  ✕ ${p.game}: 못 만들어요 — ${p.problem}`); continue; }
      if (s.complete) {
        const y = await ask(`  ${p.game}: 이미 자막 완성 — 처음부터 다시 번역할까요? (y / Enter = 빼기): `);
        if (y.toLowerCase() !== 'y') continue;
        redo.add(p.game);
      }
      chosen.push(p);
    }
    if (!chosen.length) continue;
    const chars = chosen.reduce((n, p) => n + (redo.has(p.game) ? p.uniq : p.missing).join('').length, 0);
    console.log(`\n  고른 게임 ${chosen.length}개 · 번역할 한국어 ${chars.toLocaleString()}자 (모델 ${MODEL})`);
    for (const p of chosen) console.log(`    - ${p.game}: ${redo.has(p.game) ? `처음부터 다시 ${p.uniq.length}줄` : p.missing.length ? `${p.missing.length}줄 번역` : '자막 파일만 만듦'}`);
    const y = await ask('  시작할까요? (y 입력 후 Enter): ');
    if (y.toLowerCase() !== 'y') { console.log('  취소했어요.'); continue; }
    await runGames(chosen, { redo });
  }
  console.log('끝냈어요.');
}

if (args.includes('--list')) {
  try { listMode(); } catch (e) { console.log('  (게임 목록을 못 읽었어요: ' + e.message + ')'); }
} else if (PICK) {
  pickMode().catch((e) => { console.error('\n오류: ' + e.message); process.exitCode = 1; }).finally(closeInput);
} else {
  main().catch((e) => { console.error('오류:', e.message); process.exitCode = 1; }).finally(closeInput);
}

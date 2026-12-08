// 게임 진행 음성 (189차, 2026-12-01) — 아발론·누가 치즈를 훔쳤을까·레디 셋 벳 대사 더빙 파일 관리
//   node tools/game_voice.mjs --status            지금 상태 (언어별 있음/없음/글 바뀜)
//   node tools/game_voice.mjs --script            대본표 만들기 (Vrew·직접 녹음용) → boardpad-app\게임 진행 대본표_<언어>.txt + .csv
//   node tools/game_voice.mjs --eleven [--lang ko] 일레븐랩스로 없는(또는 글이 바뀐) 대사만 더빙 — 쓸 글자 수를 보여 주고 y를 받아야 시작
//   node tools/game_voice.mjs --import [폴더] [--lang ko]  폴더의 음성 파일(mp3·wav·m4a·ogg)을 앱에 넣기
//        파일 이름 = 대사 이름표(예: rsb.lead.5.mp3) 또는 대본표 번호로 시작(예: 012.mp3, 012_선두.wav)
//        192차: 폴더에 .srt가 있으면 'Vrew 통째 파일' 방식 — 같은 이름(또는 하나뿐인) 음성 파일을 SRT 시간대로 잘라
//        자막 글로 대사를 찾아 넣음 (ffmpeg 필요 — 없으면 wav만 직접 자름)
//        201차: SRT도 없이 '<아발론|치즈도둑|레디셋벳>_<언어>.mp3'만 있으면 조용한 구간으로 잘라 대본 순서대로(덩어리 수가 대사 수와 같을 때만)
// 192차: --script가 게임별 SRT도 만듦 → boardpad-app\게임 진행 대본 SRT\<게임>_<언어>.srt (Vrew에서 자막 불러오기 → AI 목소리 → 
//        음성(mp3/wav) + 자막(srt) 내보내기 → 3번 가져오기에 그 폴더)
// 대사 원본: lib/models/companion/voice_lines.dart (dart run tool/export_voice_lines.dart로 읽음)
// 앱에 들어가는 곳: boardpad/assets/voice/<언어>/<이름표>.<확장자> + assets/voice/manifest.json
//   manifest = { files: {언어: {이름표: 파일}}, texts: {언어: {이름표: 더빙할 때의 글}} } — 글이 바뀐 대사를 찾는 데 씀
// 앱은 파일이 없는 대사를 태블릿 기기 음성으로 읽음 → 조금씩 채워 넣어도 됨. 넣은 뒤 9번(검사·커밋) → 웹·태블릿 앱 배포에 같이 들어감
// 설정: boardpad-app\게임 진행 음성 설정.txt (없으면 만듦) · 일레븐랩스 키: ELEVENLABS_API_KEY → boardpad-app\elevenlabs_key.txt
//   → 바탕화면\룰 설명 영상\(_tools\)elevenlabs_key.txt → 물어봄(처음 성공하면 boardpad-app\elevenlabs_key.txt에 저장)
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import readline from 'node:readline';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const args = process.argv.slice(2);
const opt = (k) => { const i = args.indexOf(k); return i >= 0 && args[i + 1] && !args[i + 1].startsWith('--') ? args[i + 1] : null; };
const HERE = path.dirname(fileURLToPath(import.meta.url));
const APP = path.resolve(HERE, '..'); // boardpad
const ROOT = path.resolve(APP, '..'); // boardpad-app
const VOICE_DIR = path.join(APP, 'assets', 'voice');
const MANIFEST = path.join(VOICE_DIR, 'manifest.json');
// 294차: 대본표·설정은 boardpad-app\게임 도구 관리\게임 진행 대본 표, SRT는 게임 도구 관리\게임 진행 대본 SRT (일레븐랩스 키는 boardpad-app\비밀값 모음 — 295차)
const TOOL_DIR = path.join(ROOT, '게임 도구 관리');
const TABLE_DIR = path.join(TOOL_DIR, '게임 진행 대본 표');
const CONFIG = path.join(TABLE_DIR, '게임 진행 음성 설정.txt');
const LANGS = ['ko', 'en', 'zh', 'ja'];
const LANG_NAMES = { ko: '한국어', en: '영어', zh: '중국어', ja: '일본어' };
const AUDIO_EXT = ['.mp3', '.wav', '.m4a', '.ogg', '.aac'];
const GROUP_NAMES = { avalon: '아발론', cheese: '누가 치즈를 훔쳤을까', race: '레디 셋 벳 중계', werewolf: '한밤의 시리즈', werewords: '한밤의 수수께끼', deception: '디셉션', insider: '인사이더' };

// ── 입력 ──
let rl = null;
const queue = [];
const waiters = [];
function input() {
  if (!rl) {
    rl = readline.createInterface({ input: process.stdin, terminal: false });
    rl.on('line', (l) => { const w = waiters.shift(); if (w) w(l); else queue.push(l); });
    rl.on('close', () => { while (waiters.length) waiters.shift()(''); });
  }
}
function ask(q) {
  input();
  process.stdout.write(q);
  return new Promise((res) => { if (queue.length) res(queue.shift()); else waiters.push(res); });
}
function closeInput() { if (rl) rl.close(); }

// ── 대사 목록 (Dart에서) ──
function loadLines() {
  const tmp = path.join(os.tmpdir(), `godori_voice_lines_${process.pid}.json`);
  const r = spawnSync('dart', ['run', 'tool/export_voice_lines.dart', `"${tmp}"`], { cwd: APP, shell: true, encoding: 'utf8' });
  if (r.status !== 0 || !fs.existsSync(tmp)) {
    console.log(r.stdout || '', r.stderr || '');
    throw new Error('대사 목록을 못 읽었어요 (dart run tool/export_voice_lines.dart). Flutter가 설치된 PC에서 실행해 주세요.');
  }
  const lines = JSON.parse(fs.readFileSync(tmp, 'utf8'));
  fs.unlinkSync(tmp);
  return lines;
}

// ── manifest ──
function loadManifest() {
  try {
    const m = JSON.parse(fs.readFileSync(MANIFEST, 'utf8'));
    return { files: m.files || {}, texts: m.texts || {} };
  } catch { return { files: {}, texts: {} }; }
}
function saveManifest(m) {
  const sorted = (o) => Object.fromEntries(Object.keys(o).sort().map((k) => [k, o[k]]));
  const out = { note: '게임 진행 음성 — tools/game_voice.mjs가 관리 (직접 고치지 마세요)', files: {}, texts: {} };
  for (const lang of LANGS) {
    if (m.files[lang] && Object.keys(m.files[lang]).length) {
      out.files[lang] = sorted(m.files[lang]);
      out.texts[lang] = sorted(m.texts[lang] || {});
    }
  }
  fs.mkdirSync(VOICE_DIR, { recursive: true });
  fs.writeFileSync(MANIFEST, JSON.stringify(out, null, 1) + '\n', 'utf8');
}
// 대사 상태: 'ok' | 'missing' | 'changed'
function stateOf(m, lang, line) {
  const f = m.files[lang]?.[line.id];
  if (!f || !fs.existsSync(path.join(VOICE_DIR, lang, f))) return 'missing';
  return (m.texts[lang]?.[line.id] ?? '') === line.say[lang] ? 'ok' : 'changed';
}

// ── 설정 ──
const DEFAULT_CONFIG = `# 게임 진행 음성 — 일레븐랩스 자동 더빙 설정 (# 줄은 설명, '이름=값')
# 목소리 ID: elevenlabs.io → Voices(목소리 보관함)에서 목소리를 고르고 ID 복사. 한국어가 자연스러운 목소리를 골라 주세요.
#   아발론 = 진지한 판타지 진행자, 치즈 도둑 = 장난스러운 진행자, 레디 셋 벳 = 신나는 경마 캐스터 추천
MODEL=eleven_v3
# 더빙할 언어 (쉼표로: ko,en,zh,ja) — 외국어는 파일이 없으면 기기 음성으로 읽어요
LANGS=ko
VOICE_AVALON=JBFqnCBsd6RMkjVDRZzb
VOICE_CHEESE=JBFqnCBsd6RMkjVDRZzb
VOICE_RACE=JBFqnCBsd6RMkjVDRZzb
VOICE_WEREWOLF=JBFqnCBsd6RMkjVDRZzb
VOICE_WEREWORDS=JBFqnCBsd6RMkjVDRZzb
VOICE_DECEPTION=JBFqnCBsd6RMkjVDRZzb
VOICE_INSIDER=JBFqnCBsd6RMkjVDRZzb
# 감정 태그 (eleven_v3 전용, 대사 앞에 붙음 — 예: [excited] [whispers] [playful]). 대사마다 정해 둔 태그가 있으면 그게 먼저
TAG_AVALON=
TAG_CHEESE=[playful]
TAG_RACE=[excited]
TAG_WEREWOLF=[whispers]
TAG_WEREWORDS=
TAG_DECEPTION=
TAG_INSIDER=
# 태그를 아예 안 쓰려면 off (v3가 아닌 모델은 자동으로 off)
TAGS=on
# 파일 형식 (mp3_44100_64 = 작은 파일, mp3_44100_128 = 더 좋은 음질)
FORMAT=mp3_44100_64
# 254차: 가져올 때 말 빠르기 (1 = 그대로, 1.18 = 18% 빠르게 · 높낮이는 그대로) — Vrew 더빙이 느릴 때
TEMPO_AVALON=1
TEMPO_CHEESE=1
TEMPO_RACE=1.18
`;
function loadConfig() {
  if (!fs.existsSync(CONFIG)) fs.writeFileSync(CONFIG, '﻿' + DEFAULT_CONFIG.replace(/\n/g, '\r\n'), 'utf8');
  const cfg = {};
  for (const raw of fs.readFileSync(CONFIG, 'utf8').replace(/^﻿/, '').split(/\r?\n/)) {
    const l = raw.trim();
    if (!l || l.startsWith('#')) continue;
    const i = l.indexOf('=');
    if (i > 0) cfg[l.slice(0, i).trim().toUpperCase()] = l.slice(i + 1).trim();
  }
  return cfg;
}
function langsFrom(cfg) {
  const one = opt('--lang');
  const list = (one || cfg.LANGS || 'ko').split(',').map((s) => s.trim()).filter((s) => LANGS.includes(s));
  return list.length ? list : ['ko'];
}

// ── 상태 ──
function status(lines, m) {
  console.log(`\n  대사 ${lines.length}개 (${Object.keys(GROUP_NAMES).map((g) => `${GROUP_NAMES[g]} ${lines.filter((l) => l.voice === g).length}`).join(' · ')})`);
  for (const lang of LANGS) {
    const c = { ok: 0, missing: 0, changed: 0 };
    for (const l of lines) c[stateOf(m, lang, l)]++;
    const bar = c.ok === lines.length ? '완성' : c.ok === 0 ? '없음 (기기 음성으로 읽음)' : '일부';
    console.log(`  ${LANG_NAMES[lang]}: 더빙 ${c.ok}개 · 없음 ${c.missing}개 · 글 바뀜 ${c.changed}개  → ${bar}`);
  }
  console.log('');
}

// ── 대본표 ──
function writeScript(lines, m, langs) {
  const made = [];
  fs.mkdirSync(TABLE_DIR, { recursive: true }); // 294차: 폴더가 없으면 만들기
  for (const lang of langs) {
    const rows = lines.map((l, i) => ({ n: String(i + 1).padStart(3, '0'), l, st: stateOf(m, lang, l) }));
    const stName = { ok: '있음', missing: '없음', changed: '글 바뀜(다시 더빙)' };
    const csvCell = (s) => `"${String(s).replace(/"/g, '""')}"`;
    const csv = ['번호,파일 이름,게임,상태,읽을 글,화면 글'].concat(rows.map((r) =>
      [r.n, `${r.l.id}`, GROUP_NAMES[r.l.voice] || r.l.voice, stName[r.st], r.l.say[lang], r.l.text[lang]].map(csvCell).join(','))).join('\r\n');
    const csvFile = path.join(TABLE_DIR, `게임 진행 대본표_${lang}.csv`);
    fs.writeFileSync(csvFile, '﻿' + csv + '\r\n', 'utf8');
    let txt = `게임 진행 대본표 (${LANG_NAMES[lang]}) — ${new Date().toLocaleString('ko-KR')}\r\n`
      + `더빙한 파일 이름은 '번호' 또는 '파일 이름'으로 해 주세요 (예: 012.mp3 또는 ${rows[0]?.l.id}.mp3).\r\n`
      + `그다음 "게임 진행 음성.bat" → 3번(가져오기)으로 그 폴더를 넣으면 돼요. [없음]·[글 바뀜]만 하면 돼요.\r\n`;
    let group = '';
    for (const r of rows) {
      if (r.l.voice !== group) { group = r.l.voice; txt += `\r\n■ ${GROUP_NAMES[group] || group}\r\n`; }
      const mark = r.st === 'ok' ? '      ' : r.st === 'missing' ? '[없음]' : '[바뀜]';
      txt += `${r.n} ${mark} ${r.l.say[lang]}    (${r.l.id})\r\n`;
    }
    const txtFile = path.join(TABLE_DIR, `게임 진행 대본표_${lang}.txt`);
    fs.writeFileSync(txtFile, '﻿' + txt, 'utf8');
    made.push(path.basename(txtFile), path.basename(csvFile));
  }
  writeSrt(lines, langs);
  console.log(`  만들었어요 (게임 도구 관리\\게임 진행 대본 표): ${made.join(', ')}`);
  console.log('  Vrew: txt의 대사를 한 줄씩 넣어 더빙 → 줄마다 번호(또는 파일 이름)로 저장 → 3번 가져오기');
}

// ── 192차: SRT 대본 (Vrew 자막 불러오기용) ──
const SRT_DIR = path.join(TOOL_DIR, '게임 진행 대본 SRT');
const SRT_NAMES = { avalon: '아발론', cheese: '치즈도둑', race: '레디셋벳', werewolf: '늑대인간', werewords: '수수께끼', deception: '디셉션', insider: '인사이더' };
function srtTime(ms) {
  const h = Math.floor(ms / 3600000), m = Math.floor(ms / 60000) % 60, s = Math.floor(ms / 1000) % 60, x = ms % 1000;
  const p = (n, w = 2) => String(n).padStart(w, '0');
  return `${p(h)}:${p(m)}:${p(s)},${p(x, 3)}`;
}
// 253차: 레디 셋 벳은 대사가 많아 Vrew 크레딧이 한 달에 모자람 → 1차(기본 중계)·2차(바꿔 말하기·특별 상황)로 나눠 더빙
//   (패드는 2차가 아직 없으면 비슷한 1차 대사로 바꿔 읽음 — lib/models/companion/voice_lines.dart RaceVoice.preferDubbed와 같게)
const RSB_PART1_KINDS = new Set(['call', 'lead', 'pass', 'level', 'bonus', 'red', 'stretch', 'surge', 'stuck', 'win', 'second', 'third']);
const RSB_PART1_IDS = new Set(['rsb.ready', 'rsb.n3', 'rsb.n2', 'rsb.n1', 'rsb.go', 'rsb.close', 'rsb.close_race', 'rsb.seven_slow',
  'rsb.photo', 'rsb.hurry', 'rsb.half', 'rsb.pack', 'rsb.long_race']);
function partOfLine(line) {
  if (line.voice !== 'race') return 0;
  const p = line.id.split('.');
  return (p.length === 3 ? RSB_PART1_KINDS.has(p[1]) : RSB_PART1_IDS.has(line.id)) ? 1 : 2;
}
// 254차: 가져올 때 말 빠르기 바꾸기 — 설정 TEMPO_RACE=1.18 처럼 (게임별), 또는 --tempo 1.18 (모두)
let CFG = {};
function tempoArgs(line) {
  const v = Number(opt('--tempo') || CFG['TEMPO_' + String(line.voice || '').toUpperCase()] || 1);
  return v >= 0.5 && v <= 2 && Math.abs(v - 1) > 0.001 ? ['-af', `atempo=${v}`] : [];
}
/// '레디셋벳_1차_ko.mp3' → 1 (차수가 없으면 0 = 게임 통째)
function partOfFile(file) {
  const m = /(\d)\s*차/.exec(path.basename(file).normalize('NFC')); // 254차: '레디셋뱃1차.mp3'처럼 밑줄 없어도
  return m ? Number(m[1]) : 0;
}

function writeSrt(lines, langs) {
  fs.mkdirSync(SRT_DIR, { recursive: true });
  const made = [];
  for (const lang of langs) {
    for (const g of Object.keys(GROUP_NAMES)) {
      const ls = lines.filter((l) => l.voice === g);
      if (!ls.length) continue;
      let t = 1000;
      const cues = ls.map((l, i) => {
        const text = l.say[lang];
        // 읽는 시간 어림: 한국어 한 글자 0.13초(최소 1.5초) + 다음 줄까지 0.6초
        const dur = Math.max(1500, Math.round([...text.replace(/\s/g, '')].length * 130));
        const cue = `${i + 1}\r\n${srtTime(t)} --> ${srtTime(t + dur)}\r\n${text}\r\n`;
        t += dur + 600;
        return cue;
      });
      const f = path.join(SRT_DIR, `${SRT_NAMES[g] || g}_${lang}.srt`);
      fs.writeFileSync(f, '\uFEFF' + cues.join('\r\n'), 'utf8');
      made.push(path.basename(f));
      // 253차: 레디 셋 벳 1차·2차 대본 (한국어만)
      if (g === 'race' && lang === 'ko') {
        for (const part of [1, 2]) {
          let tp = 1000;
          const pc = ls.filter((l) => partOfLine(l) === part).map((l, i) => {
            const text = l.say[lang];
            const dur = Math.max(1500, Math.round([...text.replace(/\s/g, '')].length * 130));
            const cue = `${i + 1}\r\n${srtTime(tp)} --> ${srtTime(tp + dur)}\r\n${text}\r\n`;
            tp += dur + 600;
            return cue;
          });
          const pf = path.join(SRT_DIR, `${SRT_NAMES[g]}_${part}차_${lang}.srt`);
          fs.writeFileSync(pf, '\uFEFF' + pc.join('\r\n'), 'utf8');
          made.push(path.basename(pf));
        }
      }
    }
  }
  // 192차: Vrew는 영상보다 긴 SRT를 못 넣어서 — 게임마다 넉넉한 길이의 검은 빈 영상(ffmpeg 있을 때만, 이미 있으면 그대로)
  const ff = findFfmpeg();
  for (const g of Object.keys(GROUP_NAMES)) {
    const ls = lines.filter((l) => l.voice === g);
    if (!ls.length) continue;
    const out = path.join(SRT_DIR, `빈영상_${SRT_NAMES[g] || g}.mp4`);
    if (fs.existsSync(out) || !ff) continue;
    let maxMs = 0;
    for (const lang of langs) {
      maxMs = Math.max(maxMs, ls.reduce((t, l) => t + Math.max(1500, [...l.say[lang].replace(/\s/g, '')].length * 130) + 600, 1000));
    }
    const sec = Math.ceil((maxMs * 1.5) / 10000) * 10; // SRT보다 1.5배 (목소리가 어림보다 길어도 되게)
    spawnSync(ff, ['-y', '-loglevel', 'error', '-f', 'lavfi', '-i', `color=c=black:s=1280x720:r=30:d=${sec}`, '-f', 'lavfi', '-i',
      'anullsrc=r=44100:cl=stereo', '-t', String(sec), '-c:v', 'libx264', '-preset', 'ultrafast', '-tune', 'stillimage', '-crf', '40',
      '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-b:a', '32k', '-shortest', `"${out}"`], { shell: true });
  }
  if (!ff) console.log('  (ffmpeg가 없어 Vrew용 빈 영상은 못 만들었어요 — 아무 긴 영상에 SRT를 넣어도 돼요)');
  console.log(`  SRT도 만들었어요 (게임 도구 관리\\게임 진행 대본 SRT): ${made.length}개 — 게임 하나 = 파일 하나, 한 줄 = 대사 하나`);
}
function parseSrt(text) {
  const cues = [];
  const toMs = (s) => { const m = /(\d+):(\d+):(\d+)[,.](\d+)/.exec(s); return m ? ((+m[1] * 60 + +m[2]) * 60 + +m[3]) * 1000 + +m[4].padEnd(3, '0').slice(0, 3) : null; };
  for (const block of text.replace(/^\uFEFF/, '').replace(/\r/g, '').split(/\n\s*\n/)) {
    const rows = block.split('\n').map((r) => r.trim()).filter(Boolean);
    const ti = rows.findIndex((r) => r.includes('-->'));
    if (ti < 0) continue;
    const [a, b] = rows[ti].split('-->');
    const start = toMs(a), end = toMs(b);
    const body = rows.slice(ti + 1).join(' ').replace(/<[^>]+>/g, '').trim();
    if (start != null && end != null && body) cues.push({ start, end, text: body });
  }
  return cues;
}
const normText = (s) => String(s || '').normalize('NFC').replace(/[\s.,!?！？。、，·~…'"“”‘’()\[\]-]/g, '').toLowerCase();
function findFfmpeg() {
  const r = spawnSync('ffmpeg', ['-version'], { shell: true, encoding: 'utf8' });
  return r.status === 0 ? 'ffmpeg' : null;
}
// wav(PCM)만 직접 자르기 — ffmpeg가 없을 때
function readWav(file) {
  const b = fs.readFileSync(file);
  if (b.toString('ascii', 0, 4) !== 'RIFF' || b.toString('ascii', 8, 12) !== 'WAVE') return null;
  let p = 12, fmt = null, data = null;
  while (p + 8 <= b.length) {
    const id = b.toString('ascii', p, p + 4), size = b.readUInt32LE(p + 4);
    if (id === 'fmt ') fmt = b.subarray(p + 8, p + 8 + size);
    if (id === 'data') { data = { start: p + 8, size: Math.min(size, b.length - p - 8) }; break; }
    p += 8 + size + (size % 2);
  }
  if (!fmt || !data || fmt.readUInt16LE(0) !== 1) return null;
  return { b, fmt, data, rate: fmt.readUInt32LE(4), align: fmt.readUInt16LE(12) };
}
function writeWavPart(w, startMs, endMs, out) {
  const bytesPerMs = (w.rate * w.align) / 1000;
  const s = Math.max(0, Math.floor((startMs * bytesPerMs) / w.align) * w.align);
  const e = Math.min(w.data.size, Math.floor((endMs * bytesPerMs) / w.align) * w.align);
  const pcm = w.b.subarray(w.data.start + s, w.data.start + Math.max(s, e));
  const head = Buffer.alloc(44);
  head.write('RIFF', 0); head.writeUInt32LE(36 + pcm.length, 4); head.write('WAVE', 8);
  head.write('fmt ', 12); head.writeUInt32LE(16, 16); w.fmt.copy(head, 20, 0, 16);
  head.write('data', 36); head.writeUInt32LE(pcm.length, 40);
  fs.writeFileSync(out, Buffer.concat([head, pcm]));
}
// 폴더 안 SRT + 통째 음성 → 대사별 파일 계획
function planFromSrt(dir, srtFiles, audioFiles, lines, lang) {
  const plan = [];
  const notes = [];
  const byText = new Map();
  lines.forEach((l, i) => {
    for (const t of [l.say[lang], l.text[lang]]) { const k = normText(t); if (k && !byText.has(k)) byText.set(k, i); }
  });
  for (const srt of srtFiles) {
    const stem = path.basename(srt, path.extname(srt)).normalize('NFC');
    const audio = audioFiles.find((a) => path.basename(a, path.extname(a)).normalize('NFC') === stem)
      || (srtFiles.length === 1 && audioFiles.length === 1 ? audioFiles[0] : null);
    if (!audio) { notes.push(`${srt}: 같은 이름의 음성 파일이 없어요 (예: ${stem}.mp3)`); continue; }
    const cues = parseSrt(fs.readFileSync(path.join(dir, srt), 'utf8'));
    let last = -1;
    let guessed = 0;
    let joined = 0;
    for (let k = 0; k < cues.length; k++) {
      const c = cues[k];
      let i = byText.get(normText(c.text));
      let endCue = c;
      // Vrew가 한 대사를 문장마다 클립으로 나눴으면(예: '…뜨세요. 첫 원정을…') 다음 클립 2개까지 이어 붙여 찾음
      if (i == null) {
        let joinedText = c.text;
        for (let n = 1; n <= 2 && k + n < cues.length; n++) {
          joinedText += cues[k + n].text;
          const j = byText.get(normText(joinedText));
          if (j != null) { i = j; endCue = cues[k + n]; k += n; joined++; break; }
        }
      }
      if (i == null && last >= 0 && last + 1 < lines.length && lines[last + 1].voice === lines[last].voice) { i = last + 1; guessed++; }
      if (i == null) { notes.push(`${srt} '${c.text.slice(0, 30)}': 맞는 대사를 못 찾음`); continue; }
      last = i;
      plan.push({ audio, start: c.start, end: endCue.end, line: lines[i] });
    }
    notes.push(`${srt} + ${audio}: 자막 ${cues.length}줄${joined ? ` · 나뉜 클립을 이어 붙인 대사 ${joined}개` : ''}${guessed ? ` (글이 달라 순서로 짝지은 줄 ${guessed}개 — 들어 보고 확인)` : ''}`);
  }
  return { plan, notes };
}

// ── 가져오기 ──
async function importFolder(lines, m, langArg) {
  let dir = opt('--import') || (await ask('  더빙 파일이 있는 폴더 (탐색기에서 폴더를 끌어다 놓아도 돼요): '));
  dir = (dir || '').trim().replace(/^"|"$/g, '');
  if (!dir || !fs.existsSync(dir) || !fs.statSync(dir).isDirectory()) { console.log('  폴더를 찾지 못했어요.'); return; }
  let lang = langArg;
  if (!lang) {
    const a = (await ask('  어느 언어 더빙인가요? (Enter = ko, en, zh, ja): ')).trim();
    lang = LANGS.includes(a) ? a : 'ko';
  }
  const byId = new Map(lines.map((l) => [l.id.toLowerCase(), l]));
  const files = fs.readdirSync(dir).filter((f) => AUDIO_EXT.includes(path.extname(f).toLowerCase()));
  const srts = fs.readdirSync(dir).filter((f) => path.extname(f).toLowerCase() === '.srt');
  if (srts.length) return importSrt(dir, srts, files, lines, m, lang);
  // 201차: SRT 없이 게임 통째 음성(<아발론|치즈도둑|레디셋벳>_<언어>.mp3)만 있으면 조용한 구간으로 잘라 순서대로
  const whole = files.filter((f) => wholeGameOf(f));
  if (whole.length) return importBySilence(dir, whole, lines, m, lang);
  const plan = [];
  const unknown = [];
  for (const f of files) {
    const base = path.basename(f, path.extname(f)).normalize('NFC').trim();
    let line = byId.get(base.toLowerCase());
    if (!line) {
      const num = /^(\d{1,4})(?:\D|$)/.exec(base);
      if (num) line = lines[Number(num[1]) - 1];
    }
    if (line) plan.push({ f, line }); else unknown.push(f);
  }
  if (!plan.length) { console.log(`  맞는 파일이 없어요 (파일 이름 = 번호 또는 이름표). 음성 파일 ${files.length}개.`); return; }
  const dup = new Set();
  const seen = new Set();
  for (const p of plan) { if (seen.has(p.line.id)) dup.add(p.line.id); seen.add(p.line.id); }
  console.log(`  ${LANG_NAMES[lang]} 대사 ${plan.length}개를 넣어요${unknown.length ? ` (모르는 파일 ${unknown.length}개는 건너뜀: ${unknown.slice(0, 5).join(', ')}${unknown.length > 5 ? ' …' : ''})` : ''}`);
  if (dup.size) console.log(`  ※ 같은 대사에 파일이 여러 개: ${[...dup].slice(0, 5).join(', ')} — 마지막 것으로 넣어요`);
  if ((await ask('  넣을까요? (y/n): ')).trim().toLowerCase() !== 'y') return;
  const outDir = path.join(VOICE_DIR, lang);
  fs.mkdirSync(outDir, { recursive: true });
  m.files[lang] ||= {};
  m.texts[lang] ||= {};
  for (const { f, line } of plan) {
    const ext = path.extname(f).toLowerCase();
    removeOld(outDir, line.id);
    fs.copyFileSync(path.join(dir, f), path.join(outDir, line.id + ext));
    m.files[lang][line.id] = line.id + ext;
    m.texts[lang][line.id] = line.say[lang];
  }
  saveManifest(m);
  console.log(`  넣었어요 → boardpad\\assets\\voice\\${lang}\\ (${plan.length}개). 9번(검사·커밋) 뒤 배포하면 패드에 들어가요.`);
}
// 192차: Vrew 통째 파일(음성 1개 + 자막 SRT) → SRT 시간대로 잘라 대사마다 mp3(ffmpeg) 또는 wav
async function importSrt(dir, srts, audios, lines, m, lang) {
  const { plan, notes } = planFromSrt(dir, srts, audios, lines, lang);
  for (const n of notes) console.log('  ' + n);
  if (!plan.length) { console.log('  넣을 대사가 없어요.'); return; }
  const ff = findFfmpeg();
  const needFf = plan.some((p) => path.extname(p.audio).toLowerCase() !== '.wav');
  if (!ff && needFf) {
    console.log('  ffmpeg가 없어서 mp3·m4a는 못 잘라요. Vrew에서 음성을 wav로 내보내거나 ffmpeg를 설치해 주세요.');
    return;
  }
  const games = [...new Set(plan.map((p) => GROUP_NAMES[p.line.voice] || p.line.voice))];
  console.log(`  ${LANG_NAMES[lang]} 대사 ${plan.length}개를 SRT 시간대로 잘라 넣어요 (${games.join('·')})${ff ? '' : ' — wav 그대로'}`);
  if ((await ask('  넣을까요? (y/n): ')).trim().toLowerCase() !== 'y') return;
  const outDir = path.join(VOICE_DIR, lang);
  fs.mkdirSync(outDir, { recursive: true });
  m.files[lang] ||= {};
  m.texts[lang] ||= {};
  const wavCache = new Map();
  let done = 0;
  const failed = [];
  for (const p of plan) {
    // 앞뒤 0.05초 여유 (말끝이 잘리지 않게)
    const start = Math.max(0, p.start - 50), end = p.end + 80;
    const src = path.join(dir, p.audio);
    removeOld(outDir, p.line.id);
    try {
      let file;
      if (ff) {
        file = p.line.id + '.mp3';
        const r = spawnSync(ff, ['-y', '-loglevel', 'error', '-ss', (start / 1000).toFixed(3), '-to', (end / 1000).toFixed(3),
          '-i', `"${src}"`, ...tempoArgs(p.line), '-ac', '1', '-c:a', 'libmp3lame', '-b:a', '64k', `"${path.join(outDir, file)}"`], { shell: true, encoding: 'utf8' });
        if (r.status !== 0) throw new Error((r.stderr || '').trim().slice(0, 200) || 'ffmpeg 실패');
      } else {
        if (!wavCache.has(src)) wavCache.set(src, readWav(src));
        const w = wavCache.get(src);
        if (!w) throw new Error('wav 형식을 못 읽음 (PCM wav만 됨)');
        file = p.line.id + '.wav';
        writeWavPart(w, start, end, path.join(outDir, file));
      }
      m.files[lang][p.line.id] = file;
      m.texts[lang][p.line.id] = p.line.say[lang];
      done++;
    } catch (e) {
      failed.push(`${p.line.id}: ${e.message}`);
    }
  }
  saveManifest(m);
  console.log(`  넣었어요 → boardpad\\assets\\voice\\${lang}\\ (${done}개${failed.length ? `, 실패 ${failed.length}개` : ''}). 5번으로 폴더를 열어 몇 개 들어 보세요.`);
  if (failed.length) console.log('  ' + failed.slice(0, 6).join('\n  '));
  console.log('  9번(검사·커밋) 뒤 배포하면 패드에 들어가요.');
}
// ── 201차: Vrew에서 음성만 내보냈을 때 — 대사 사이 조용한 구간(0.7~1.1초 이상)으로 잘라 대본 순서대로 ──
function wholeGameOf(file) {
  const stem = path.basename(file, path.extname(file)).normalize('NFC').replace(/^레디셋뱃/, '레디셋벳'); // 254차: '뱃'으로 써도
  const g = Object.keys(SRT_NAMES).find((k) => stem.startsWith(SRT_NAMES[k]));
  return g || null;
}
function speechSegments(ff, file, minGap) {
  const r = spawnSync(ff, ['-hide_banner', '-i', `"${file}"`, '-af', `silencedetect=noise=-40dB:d=${minGap}`, '-f', 'null', '-'],
    { shell: true, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 });
  const log = (r.stderr || '') + (r.stdout || '');
  const starts = [...log.matchAll(/silence_start: ([\d.]+)/g)].map((x) => Number(x[1]));
  const ends = [...log.matchAll(/silence_end: ([\d.]+)/g)].map((x) => Number(x[1]));
  const dur = Number((/Duration: (\d+):(\d+):([\d.]+)/.exec(log) || []).slice(1).reduce((t, v, i) => t + Number(v) * [3600, 60, 1][i], 0));
  // 소리 구간 = 조용한 구간 사이
  const segs = [];
  let cur = 0;
  for (let i = 0; i < starts.length; i++) {
    if (starts[i] - cur > 0.25) segs.push([cur, starts[i]]);
    cur = ends[i] ?? dur;
  }
  if (dur - cur > 0.25) segs.push([cur, dur]);
  return segs;
}
async function importBySilence(dir, files, lines, m, lang) {
  const ff = findFfmpeg();
  if (!ff) { console.log('  ffmpeg가 없어서 통째 음성을 자를 수 없어요. Vrew에서 자막(srt)도 같이 내보내 주세요.'); return; }
  const plan = [];
  for (const f of files) {
    const g = wholeGameOf(f);
    const part = partOfFile(f); // 253차: '레디셋벳_1차_ko.mp3'면 1차 대사만
    const ls = lines.filter((l) => l.voice === g && (!part || partOfLine(l) === part));
    const src = path.join(dir, f);
    let segs = null;
    for (const gap of [0.9, 0.8, 1.0, 0.7, 1.1, 0.6]) {
      const s = speechSegments(ff, src, gap);
      if (s.length === ls.length) { segs = s; break; }
      if (!segs || Math.abs(s.length - ls.length) < Math.abs(segs.length - ls.length)) segs = s;
    }
    if (segs.length !== ls.length) {
      console.log(`  ${f}: 소리 덩어리 ${segs.length}개 — 대사 ${ls.length}개와 안 맞아서 건너뛰어요. Vrew에서 자막(srt)도 같이 내보내 주세요.`);
      continue;
    }
    console.log(`  ${f}: ${GROUP_NAMES[g]}${part ? ` ${part}차` : ''} 대사 ${ls.length}개와 소리 덩어리 수가 같아요 → 순서대로 짝지음`);
    segs.forEach(([a, b], i) => plan.push({ src, start: a, end: b, line: ls[i] }));
  }
  if (!plan.length) return;
  console.log('  ★ 순서로만 짝지어요 — 몇 개 들어 보고 밀린 곳이 없는지 확인해 주세요 (5번 폴더 열기).');
  if ((await ask('  넣을까요? (y/n): ')).trim().toLowerCase() !== 'y') return;
  const outDir = path.join(VOICE_DIR, lang);
  fs.mkdirSync(outDir, { recursive: true });
  m.files[lang] ||= {};
  m.texts[lang] ||= {};
  let done = 0;
  for (const p of plan) {
    removeOld(outDir, p.line.id);
    const file = p.line.id + '.mp3';
    const r = spawnSync(ff, ['-y', '-loglevel', 'error', '-ss', Math.max(0, p.start - 0.08).toFixed(3), '-to', (p.end + 0.12).toFixed(3),
      '-i', `"${p.src}"`, ...tempoArgs(p.line), '-ac', '1', '-c:a', 'libmp3lame', '-b:a', '64k', `"${path.join(outDir, file)}"`], { shell: true, encoding: 'utf8' });
    if (r.status !== 0) { console.log(`  ${p.line.id}: ${(r.stderr || '').slice(0, 120)}`); continue; }
    m.files[lang][p.line.id] = file;
    m.texts[lang][p.line.id] = p.line.say[lang];
    done++;
  }
  saveManifest(m);
  console.log(`  넣었어요 → boardpad\\assets\\voice\\${lang}\\ (${done}개). 9번(검사·커밋) 뒤 배포하면 패드에 들어가요.`);
}
function removeOld(dir, id) {
  for (const ext of AUDIO_EXT) {
    const p = path.join(dir, id + ext);
    if (fs.existsSync(p)) fs.unlinkSync(p);
  }
}

// ── 일레븐랩스 ──
function keyCandidates() {
  const desk = path.join(os.homedir(), 'Desktop', '룰 설명 영상');
  return [path.join(ROOT, '비밀값 모음', 'elevenlabs_key.txt'), path.join(ROOT, 'elevenlabs_key.txt'), path.join(desk, 'elevenlabs_key.txt'), path.join(desk, '_tools', 'elevenlabs_key.txt')];
}
function readKey() {
  if (process.env.ELEVENLABS_API_KEY) return process.env.ELEVENLABS_API_KEY.trim();
  for (const f of keyCandidates()) {
    try {
      const l = fs.readFileSync(f, 'utf8').replace(/^﻿/, '').split(/\r?\n/).map((s) => s.trim()).find((s) => s && !s.startsWith('#'));
      if (l) { const kv = /^[A-Za-z_ ]{1,30}[:=]\s*(\S+)$/.exec(l); return kv ? kv[1] : l; }
    } catch { /* 다음 후보 */ }
  }
  return null;
}
async function api(key, p, init = {}) {
  const r = await fetch(`${(process.env.ELEVENLABS_BASE || 'https://api.elevenlabs.io').replace(/\/$/, '')}${p}`, { ...init, headers: { 'xi-api-key': key, ...(init.headers || {}) } });
  if (!r.ok) {
    const e = new Error(`${r.status} ${(await r.text().catch(() => '')).slice(0, 300)}`);
    e.status = r.status;
    throw e;
  }
  return r;
}
async function eleven(lines, m, cfg) {
  const langs = langsFrom(cfg);
  const model = cfg.MODEL || 'eleven_v3';
  const tagsOn = (cfg.TAGS || 'on').toLowerCase() !== 'off' && /v3/.test(model);
  const fmt = cfg.FORMAT || 'mp3_44100_64';
  const voiceOf = (g) => cfg[`VOICE_${g.toUpperCase()}`] || cfg.VOICE_AVALON; // 201차: 예전 설정 파일엔 새 게임 목소리가 없음 → 아발론 목소리
  const jobs = [];
  for (const lang of langs) {
    for (const l of lines) {
      const st = stateOf(m, lang, l);
      if (st === 'ok') continue;
      const tag = tagsOn ? (l.tag || cfg[`TAG_${l.voice.toUpperCase()}`] || '') : '';
      jobs.push({ lang, l, st, text: `${tag ? tag + ' ' : ''}${l.say[lang]}`, voice: voiceOf(l.voice) });
    }
  }
  if (!jobs.length) { console.log(`  더빙할 대사가 없어요 (${langs.map((x) => LANG_NAMES[x]).join('·')} 모두 완성).`); return; }
  const noVoice = [...new Set(jobs.filter((j) => !j.voice).map((j) => j.l.voice))];
  if (noVoice.length) { console.log(`  설정 파일에 목소리 ID가 없어요: ${noVoice.map((g) => `VOICE_${g.toUpperCase()}`).join(', ')}`); return; }
  const chars = jobs.reduce((s, j) => s + j.text.length, 0);
  console.log(`\n  모델 ${model} · 형식 ${fmt} · 언어 ${langs.join(',')}`);
  for (const g of Object.keys(GROUP_NAMES)) {
    const js = jobs.filter((j) => j.l.voice === g);
    if (js.length) console.log(`  ${GROUP_NAMES[g]}: ${js.length}개 (목소리 ${voiceOf(g)})`);
  }
  console.log(`  더빙할 대사 ${jobs.length}개 (없음 ${jobs.filter((j) => j.st === 'missing').length} · 글 바뀜 ${jobs.filter((j) => j.st === 'changed').length}) — 약 ${chars.toLocaleString()}자`);
  let key = readKey();
  let asked = false;
  if (!key) { key = (await ask('  일레븐랩스 API 키를 넣어 주세요: ')).trim(); asked = true; }
  if (!key) return;
  try {
    const sub = await (await api(key, '/v1/user/subscription')).json();
    if (sub && sub.character_limit) {
      const left = sub.character_limit - sub.character_count;
      console.log(`  일레븐랩스 남은 크레딧: 약 ${left.toLocaleString()}자 / ${sub.character_limit.toLocaleString()}자${left < chars ? '  ★ 모자라요 — 일부만 될 수 있어요' : ''}`);
    }
  } catch (e) {
    if (e.status === 401) { console.log('  키가 맞지 않아요 (401). elevenlabs_key.txt를 확인해 주세요.'); return; }
    console.log(`  (남은 크레딧은 못 봤어요: ${e.message.slice(0, 80)})`);
  }
  if ((await ask(`  ${chars.toLocaleString()}자를 써서 더빙할까요? (y/n): `)).trim().toLowerCase() !== 'y') return;
  if (asked) {
    fs.mkdirSync(path.join(ROOT, '비밀값 모음'), { recursive: true }); // 295차
    fs.writeFileSync(path.join(ROOT, '비밀값 모음', 'elevenlabs_key.txt'), `# 일레븐랩스 API 키 (게임 진행 음성.bat이 저장 — GitHub에 안 올라감)\r\n${key}\r\n`, 'utf8');
  }
  let done = 0;
  const failed = [];
  let i = 0;
  async function worker() {
    while (i < jobs.length) {
      const j = jobs[i++];
      for (let attempt = 1; attempt <= 4; attempt++) {
        try {
          const r = await api(key, `/v1/text-to-speech/${encodeURIComponent(j.voice)}?output_format=${encodeURIComponent(fmt)}`, {
            method: 'POST',
            headers: { 'content-type': 'application/json', accept: 'audio/mpeg' },
            body: JSON.stringify({ text: j.text, model_id: model }),
          });
          const buf = Buffer.from(await r.arrayBuffer());
          const outDir = path.join(VOICE_DIR, j.lang);
          fs.mkdirSync(outDir, { recursive: true });
          removeOld(outDir, j.l.id);
          fs.writeFileSync(path.join(outDir, j.l.id + '.mp3'), buf);
          m.files[j.lang] ||= {};
          m.texts[j.lang] ||= {};
          m.files[j.lang][j.l.id] = j.l.id + '.mp3';
          m.texts[j.lang][j.l.id] = j.l.say[j.lang];
          done++;
          if (done % 10 === 0) saveManifest(m); // 중간에 멈춰도 만든 것은 남게
          process.stdout.write(`\r  더빙 ${done}/${jobs.length}  `);
          break;
        } catch (e) {
          if ((e.status === 429 || e.status >= 500) && attempt < 4) { await new Promise((r) => setTimeout(r, 4000 * attempt)); continue; }
          failed.push(`${j.lang} ${j.l.id}: ${e.message.slice(0, 120)}`);
          if (e.status === 401 || e.status === 402 || /quota|credit/i.test(e.message)) { i = jobs.length; }
          break;
        }
      }
    }
  }
  await Promise.all([worker(), worker()]);
  saveManifest(m);
  console.log(`\n  끝: ${done}개 만들었어요${failed.length ? ` · 실패 ${failed.length}개` : ''}.`);
  if (failed.length) console.log('  ' + failed.slice(0, 8).join('\n  '));
  console.log('  들어 보려면 boardpad\\assets\\voice\\<언어>\\ 폴더의 mp3를 열어 보세요. 마음에 안 드는 파일은 지우고 다시 하면 그 대사만 다시 만들어요.');
  console.log('  9번(검사·커밋) 뒤 배포하면 패드에 들어가요.');
}

// ── 시작 ──
try {
  const lines = loadLines();
  // 대사 목록에 없어진 파일은 manifest에서 뺌 (파일은 그대로 — 지우려면 폴더에서)
  const m = loadManifest();
  const ids = new Set(lines.map((l) => l.id));
  for (const lang of Object.keys(m.files)) for (const id of Object.keys(m.files[lang])) if (!ids.has(id)) delete m.files[lang][id];
  const cfg = loadConfig();
  CFG = cfg;
  if (args.includes('--script')) writeScript(lines, m, LANGS);
  else if (args.includes('--import')) await importFolder(lines, m, opt('--lang'));
  else if (args.includes('--eleven')) await eleven(lines, m, cfg);
  else status(lines, m);
} catch (e) {
  console.log(`\n  !! ${e.message}`);
  process.exitCode = 1;
} finally {
  closeInput();
}

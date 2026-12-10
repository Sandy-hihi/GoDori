// 손님 폰 게임 목록 — 화면과 상관없는 규칙 (손님 패드 game_list_screen.dart·hangul_search.dart와 같은 규칙, 시험: test/lib.test.js)

export const LANGS = ['ko', 'en', 'zh', 'ja'];
export const PLAYER_OPTIONS = ['2인전용', '2인이상', '3인이상', '4인이상', '5인이상', '6인이상'];
export const TIME_OPTIONS = ['15분 이하', '15분 ~ 30분', '30분 ~ 1시간', '1시간 이상'];

// ── 초성 검색 ──
const CHO = ['ㄱ', 'ㄲ', 'ㄴ', 'ㄷ', 'ㄸ', 'ㄹ', 'ㅁ', 'ㅂ', 'ㅃ', 'ㅅ', 'ㅆ', 'ㅇ', 'ㅈ', 'ㅉ', 'ㅊ', 'ㅋ', 'ㅌ', 'ㅍ', 'ㅎ'];
const isConsonant = (c) => c >= 0x3131 && c <= 0x314e;
const initialOf = (c) => (c >= 0xac00 && c <= 0xd7a3 ? CHO[Math.floor((c - 0xac00) / 588)] : null);
const norm = (s) => String(s == null ? '' : s).toLowerCase().replace(/\s+/g, '');
const codes = (s) => Array.from(s, (ch) => ch.codePointAt(0));

export function hangulMatches(text, query) {
  const q = codes(norm(query));
  if (!q.length) return true;
  const t = codes(norm(text));
  if (q.length > t.length) return false;
  if (!q.some(isConsonant)) return norm(text).includes(norm(query));
  for (let s = 0; s + q.length <= t.length; s++) {
    let ok = true;
    for (let i = 0; i < q.length && ok; i++) {
      const qc = q[i];
      const tc = t[s + i];
      if (qc === tc) continue;
      ok = isConsonant(qc) && initialOf(tc) === String.fromCodePoint(qc);
    }
    if (ok) return true;
  }
  return false;
}

// ── 이름 묶음(가나다순) ──
const GROUP = ['ㄱ', 'ㄱ', 'ㄴ', 'ㄷ', 'ㄷ', 'ㄹ', 'ㅁ', 'ㅂ', 'ㅂ', 'ㅅ', 'ㅅ', 'ㅇ', 'ㅈ', 'ㅈ', 'ㅊ', 'ㅋ', 'ㅌ', 'ㅍ', 'ㅎ'];
const JAMO_GROUP = 'ㄱㄱㄱㄴㄴㄴㄷㄷㄹㄹㄹㄹㄹㄹㄹㄹㅁㅂㅂㅂㅅㅅㅇㅈㅈㅊㅋㅌㅍㅎ';
export const GROUP_ORDER = ['ㄱ', 'ㄴ', 'ㄷ', 'ㄹ', 'ㅁ', 'ㅂ', 'ㅅ', 'ㅇ', 'ㅈ', 'ㅊ', 'ㅋ', 'ㅌ', 'ㅍ', 'ㅎ', 'A', '#'];

export function initialGroupOf(title) {
  const t = String(title || '');
  if (!t) return '#';
  const c = t.codePointAt(0);
  if (c >= 0xac00 && c <= 0xd7a3) return GROUP[Math.floor((c - 0xac00) / 588)];
  if (c >= 0x3131 && c <= 0x314e) return JAMO_GROUP[c - 0x3131];
  if ((c >= 0x41 && c <= 0x5a) || (c >= 0x61 && c <= 0x7a)) return 'A';
  return '#';
}

export function sortByName(games) {
  const keyed = games.map((g) => {
    const name = String(g.title || g.bggName || '').trim();
    return { g, name: name.toLowerCase(), grp: GROUP_ORDER.indexOf(initialGroupOf(name)) };
  });
  keyed.sort((a, b) => a.grp - b.grp || (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
  return keyed.map((k) => k.g);
}

// ── 필터 ──
export function matchesPlayers(playersStr, filter) {
  if (!filter) return true;
  const nums = (String(playersStr || '').match(/\d+/g) || []).map(Number);
  if (!nums.length) return true;
  if (filter === '2인전용') return nums.length === 1 ? nums[0] === 2 : nums[0] === 2 && nums[nums.length - 1] === 2;
  const need = parseInt(filter.replace(/[^0-9]/g, ''), 10) || 0;
  return nums[nums.length - 1] >= need;
}

export function parseMinutes(timeStr) {
  const s = String(timeStr || '');
  const h = /(\d+)\s*시간/.exec(s);
  const m = /(\d+)\s*분/.exec(s);
  return (h ? Number(h[1]) * 60 : 0) + (m ? Number(m[1]) : 0);
}

export function matchesTime(timeStr, filter) {
  if (!filter) return true;
  if (!timeStr) return true;
  const min = parseMinutes(timeStr);
  if (min === 0) return true;
  switch (filter) {
    case '15분 이하': return min <= 15;
    case '15분 ~ 30분': return min > 15 && min <= 30;
    case '30분 ~ 1시간': return min > 30 && min <= 60;
    case '1시간 이상': return min > 60;
    default: return true;
  }
}

const NEW_DAYS = 30;
export function isNew(game, nowMs) {
  return !!game.addedAt && nowMs - game.addedAt < NEW_DAYS * 86400000;
}

// f = { q, tab('전체'|'추천'|'알바'|'NEW'), genre('전체'|이름), players, time, difficulty } → 이름순으로 걸러 낸 목록
export function filterGames(games, f, lang, nowMs) {
  const q = String(f.q || '').trim();
  const out = games.filter((g) => {
    const tab = f.tab || '전체';
    if (tab === '추천' && !g.recommended) return false;
    if (tab === '알바' && !g.staffPick) return false;
    if (tab === 'NEW' && !isNew(g, nowMs)) return false;
    if (f.genre && f.genre !== '전체' && !(g.genres || []).includes(f.genre)) return false;
    if (q && !(hangulMatches(g.title, q) || hangulMatches(titleOf(g, lang), q) || hangulMatches(g.bggName, q))) return false;
    if (!matchesPlayers(g.players, f.players)) return false;
    if (!matchesTime(g.time, f.time)) return false;
    if (f.difficulty && g.difficulty !== f.difficulty) return false;
    return true;
  });
  return sortByName(out);
}

// ── 이름·번역 ──
// 한국어가 아니면 영어(BGG) 이름 그대로 — 번역하지 않음 (159차 결정)
export function titleOf(g, lang) {
  if (lang !== 'ko' && g.bggName) return g.bggName;
  return g.title || g.bggName || '';
}

// 이름 아래 작은 이름: 한국어 화면에서는 영어 이름(한국어 이름과 다를 때), 외국어 화면에서는 한국어 이름(직원에게 말할 때)
export function subNameOf(g, lang) {
  const ko = String(g.title || '').trim();
  const en = String(g.bggName || '').trim();
  if (lang === 'ko') return en && en.toLowerCase() !== ko.toLowerCase() ? en : '';
  return ko && ko.toLowerCase() !== titleOf(g, lang).toLowerCase() ? ko : '';
}

// 게임 문서 번역(translations[언어][필드])이 있으면 그것, 없으면 원문
export function fieldOf(g, field, lang) {
  const tr = g.translations && g.translations[lang];
  const v = tr && tr[field];
  return v ? v : g[field] || '';
}

// '1시간 30분' → en '1h 30min' / zh '1小时30分钟' / ja '1時間30分' (게임 문서에 번역이 없을 때)
export function timeText(g, lang) {
  const tr = g.translations && g.translations[lang] && g.translations[lang].time;
  if (tr) return tr;
  const s = g.time || '';
  if (lang === 'ko' || !s) return s;
  const h = /(\d+)\s*시간/.exec(s);
  const m = /(\d+)\s*분/.exec(s);
  if (!h && !m) return s;
  const hh = h ? Number(h[1]) : 0;
  const mm = m ? Number(m[1]) : 0;
  const parts = {
    en: [hh && `${hh}h`, mm && `${mm}min`],
    zh: [hh && `${hh}小时`, mm && `${mm}分钟`],
    ja: [hh && `${hh}時間`, mm && `${mm}分`],
  }[lang];
  return parts.filter(Boolean).join(lang === 'en' ? ' ' : '');
}

// '2~4인' → en '2–4 players' / zh·ja '2~4人'
export function playersText(g, lang) {
  const tr = g.translations && g.translations[lang] && g.translations[lang].players;
  if (tr) return tr;
  const s = g.players || '';
  if (lang === 'ko' || !s) return s;
  const nums = s.match(/\d+/g);
  if (!nums) return s;
  const range = nums.length === 1 ? nums[0] : `${nums[0]}~${nums[nums.length - 1]}`;
  if (lang === 'en') return `${range.replace('~', '–')} ${range === '1' ? 'player' : 'players'}`;
  return `${range}人`;
}

export function difficultyOf(catalog, g, lang) {
  const lv = (catalog.difficulty || []).find((l) => l.key === g.difficulty);
  if (!lv) return null;
  return { name: lv[lang] || lv.ko, color: `#${lv.color}`, id: lv.id };
}

export function genreName(catalog, name, lang) {
  if (lang === 'ko') return name;
  const m = catalog.genres && catalog.genres.translations && catalog.genres.translations[lang];
  return (m && m[name]) || name;
}

export function langFromBrowser(nav) {
  const l = String((nav && (nav.language || (nav.languages && nav.languages[0]))) || 'ko').toLowerCase();
  if (l.startsWith('ko')) return 'ko';
  if (l.startsWith('zh')) return 'zh';
  if (l.startsWith('ja')) return 'ja';
  return 'en';
}

// 주소 → { kind:'list'|'table', store, table } 또는 null. /s/매장 · /t/매장/테이블
export function parsePath(pathname) {
  const m = /^\/(s|t)\/([a-z0-9][a-z0-9_-]{0,40})(?:\/(\d{1,3}))?\/?$/i.exec(pathname || '');
  if (!m) return null;
  if (m[1].toLowerCase() === 's') return { kind: 'list', store: m[2].toLowerCase(), table: null };
  if (!m[3]) return null;
  return { kind: 'table', store: m[2].toLowerCase(), table: Number(m[3]) };
}

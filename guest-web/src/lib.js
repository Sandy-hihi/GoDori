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

// ── 334차: 주문 (메뉴·장바구니·세션·주문 상태) — 모두 순수 함수(시험하기 쉬움) ──
const trOf = (o, lang, field = 'name') => (lang !== 'ko' && o && o.tr && o.tr[lang]) || o[field] || '';
export const menuName = (m, lang) => trOf(m, lang);
export const groupName = (g, lang) => trOf(g, lang);
export const optionName = (o, lang) => trOf(o, lang);
export function categoryName(c, lang) {
  return (lang !== 'ko' && c.tr && c.tr[lang]) || c.name;
}

// 가격 글자: 한국어는 12,000원, 그 밖에는 ₩12,000
export function won(n, lang) {
  const s = Math.max(0, Math.trunc(Number(n) || 0)).toLocaleString('en-US');
  return lang === 'ko' ? `${s}원` : `₩${s}`;
}

// 메뉴를 카테고리별로 — 품절은 카테고리 안에서 맨 뒤로(손님 패드와 같게). 메뉴가 없는 카테고리는 뺌
export function menuSections(menu) {
  const by = new Map();
  for (const it of menu.items || []) {
    if (!by.has(it.category)) by.set(it.category, []);
    by.get(it.category).push(it);
  }
  const out = [];
  for (const c of menu.categories || []) {
    const items = by.get(c.name) || [];
    if (!items.length) continue;
    out.push({ cat: c, items: [...items.filter((i) => !i.soldOut), ...items.filter((i) => i.soldOut)] });
  }
  return out;
}

// 옵션 고르기: picks[그룹 번호] = 고른 선택지 이름들
export function initPicks(item) {
  return (item.groups || []).map((g) => g.options.filter((o) => o.isDefault && !o.soldOut).slice(0, g.max).map((o) => o.name));
}
export function togglePick(item, picks, gi, name) {
  const g = item.groups[gi];
  const cur = picks[gi] || [];
  let next;
  if (cur.includes(name)) next = cur.filter((n) => n !== name);
  else if (g.max === 1) next = [name];
  else if (cur.length >= g.max) return picks;
  else next = [...cur, name];
  return picks.map((p, i) => (i === gi ? next : p));
}
export function picksValid(item, picks) {
  return (item.groups || []).every((g, i) => !g.required || (picks[i] || []).length >= 1);
}
export function unitPrice(item, picks) {
  let sum = item.price || 0;
  (item.groups || []).forEach((g, gi) => {
    for (const n of picks[gi] || []) {
      const o = g.options.find((x) => x.name === n);
      if (o) sum += o.price || 0;
    }
  });
  return sum;
}
export function optionsText(item, picks, lang) {
  const out = [];
  (item.groups || []).forEach((g, gi) => {
    for (const n of picks[gi] || []) {
      const o = g.options.find((x) => x.name === n);
      if (o) out.push(optionName(o, lang));
    }
  });
  return out.join(', ');
}

// 장바구니 줄: { key, item, picks, qty } — 같은 메뉴·같은 옵션이면 개수만 늘림
export const cartKey = (item, picks) => `${item.id}|${(picks || []).map((p) => [...p].sort().join('\u0001')).join('\u0002')}`;
export const MAX_QTY = 99;
export function addToCart(cart, item, picks, qty) {
  const key = cartKey(item, picks);
  const at = cart.findIndex((l) => l.key === key);
  if (at < 0) return [...cart, { key, item, picks, qty: Math.min(MAX_QTY, qty) }];
  return cart.map((l, i) => (i === at ? { ...l, qty: Math.min(MAX_QTY, l.qty + qty) } : l));
}
export function setQty(cart, key, qty) {
  if (qty < 1) return cart.filter((l) => l.key !== key);
  return cart.map((l) => (l.key === key ? { ...l, qty: Math.min(MAX_QTY, qty) } : l));
}
export const cartCount = (cart) => cart.reduce((s, l) => s + l.qty, 0);
export const cartTotal = (cart) => cart.reduce((s, l) => s + unitPrice(l.item, l.picks) * l.qty, 0);

// 서버로 보낼 주문 — 이름·그룹은 원래(한국어) 글자 그대로. 가격은 안 보냄(서버가 메뉴 문서로 다시 계산)
export function orderBody(cart, notes) {
  return {
    lines: cart.map((l) => ({
      menuId: l.item.id,
      quantity: l.qty,
      options: (l.item.groups || []).flatMap((g, gi) => (l.picks[gi] || []).map((name) => ({ group: g.name, name }))),
    })),
    notes: String(notes || '').trim().slice(0, 300),
  };
}

// 메뉴가 새로 바뀐 뒤: 없어졌거나 품절이거나 옵션이 달라진 줄은 빼고 나머지는 새 메뉴로 맞춤 → { cart, removed }
export function reconcileCart(cart, menu) {
  const byId = new Map((menu.items || []).map((i) => [i.id, i]));
  const out = [];
  let removed = 0;
  for (const l of cart) {
    const fresh = byId.get(l.item.id);
    let ok = !!fresh && !fresh.soldOut;
    let picks = l.picks;
    if (ok) {
      picks = (fresh.groups || []).map((g) => []);
      const old = l.item.groups || [];
      outer: for (let gi = 0; gi < old.length; gi++) {
        for (const n of l.picks[gi] || []) {
          const fgi = (fresh.groups || []).findIndex((g) => g.name === old[gi].name && g.options.some((o) => o.name === n));
          const o = fgi < 0 ? null : fresh.groups[fgi].options.find((x) => x.name === n);
          if (!o || o.soldOut) { ok = false; break outer; }
          picks[fgi] = [...picks[fgi], n];
        }
      }
      if (ok && !(picksValid(fresh, picks) && (fresh.groups || []).every((g, i) => picks[i].length <= g.max))) ok = false;
    }
    if (ok) out.push({ key: cartKey(fresh, picks), item: fresh, picks, qty: l.qty });
    else removed += 1;
  }
  return { cart: out, removed };
}

// ── 세션(폰에 저장) ──
export const sessionKey = (store, table) => `godori.s.${store}.${table}`;
export function sessionUsable(s, nowMs) {
  return !!s && typeof s.token === 'string' && /^g1\./.test(s.token) && Number(s.expiresAt) > nowMs + 60 * 1000;
}
export function keyFromSearch(search) {
  const k = new URLSearchParams(search || '').get('k');
  return k && /^[A-Za-z0-9_-]{8,64}$/.test(k) ? k : null;
}

// 주문 상태 조회 주기(서버 읽기를 아끼려고): 확인 대기는 5초(2분 뒤 8초) — 수락 소식이 빨리 와야 해서, 접수·준비 중은 30초,
// 끝난 주문(준비 완료·거절·시간 초과·전달)만 있으면 멈춤 → null. 한 번 켜진 조회는 15분 뒤 멈춤(화면을 다시 켜거나 [새로고침]을 누르면 다시)
export const ACTIVE_STATUSES = ['awaiting', 'pending', 'preparing'];
export const POLL_MAX_MS = 15 * 60 * 1000;
export function pollDelay(orders, sinceMs) {
  if (sinceMs > POLL_MAX_MS) return null;
  const act = (orders || []).filter((o) => ACTIVE_STATUSES.includes(o.status));
  if (!act.length) return null;
  if (act.some((o) => o.status === 'awaiting')) return sinceMs > 2 * 60 * 1000 ? 8000 : 5000;
  return 30000;
}

// ── 룰 영상 (336차) ──
// 서버가 주는 재생 정보 → 화질 목록. 보통 화질(720p)을 먼저 — 폰 데이터를 덜 쓰게. https 주소만 믿음
export function videoQualities(res) {
  const out = [];
  for (const q of ['720', '1080']) {
    const v = res && res[`q${q}`];
    if (v && typeof v.url === 'string' && v.url.startsWith('https://')) out.push({ q, url: v.url, sizeBytes: Number(v.sizeBytes) > 0 ? Number(v.sizeBytes) : 0 });
  }
  return out;
}
export function sizeMb(bytes) {
  return Number(bytes) > 0 ? Math.max(1, Math.round(Number(bytes) / 1048576)) : 0;
}
// 영상에는 한국어 자막이 박혀 있고, 외국어 자막(en·zh·ja)은 따로 파일. 손님 언어와 같은 자막을 기본으로 켬
export function subtitleTracks(res, lang) {
  const out = [];
  // 338차: 자막 글자는 서버가 영상 주소와 같이 줌(res.subtitleText) — R2에서 직접 받지 않아 CORS가 필요 없음
  const subs = res && res.subtitleText && typeof res.subtitleText === 'object' ? res.subtitleText : {};
  for (const l of ['en', 'zh', 'ja']) {
    if (typeof subs[l] === 'string' && subs[l].startsWith('WEBVTT')) out.push({ lang: l, text: subs[l], on: l === lang });
  }
  return out;
}
export function chapterText(c, lang) {
  const tr = c && c.tr && typeof c.tr === 'object' ? c.tr[lang] : '';
  return (typeof tr === 'string' && tr) || (c && c.title) || '';
}
export function clockText(sec) {
  const s = Math.max(0, Math.floor(Number(sec) || 0));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}
export function isPopular(popular, id) {
  return Array.isArray(popular) && popular.includes(String(id));
}

// 339차: 주문 시각 — 손님 언어에 맞는 12시간제(오후 6:49 / 6:49 PM / 下午6:49 / 午後6:49). 매장은 한국이라 시간대는 서울 기준
const CLOCK_LOCALE = { ko: 'ko-KR', en: 'en-US', zh: 'zh-CN', ja: 'ja-JP' };
export function orderClock(at, lang) {
  const n = Number(at);
  if (!Number.isFinite(n) || n <= 0) return '';
  try {
    return new Intl.DateTimeFormat(CLOCK_LOCALE[lang] || 'ko-KR', { hour: 'numeric', minute: '2-digit', hour12: true, timeZone: 'Asia/Seoul' }).format(new Date(n));
  } catch (_) {
    return '';
  }
}

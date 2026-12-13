import { useEffect, useMemo, useState, useRef } from 'preact/hooks';
import { T, PLAYER_LABEL, TIME_LABEL } from './i18n.js';
import { TableOrder } from './order.jsx';
import { RuleVideo } from './video.jsx';
import {
  LANGS, PLAYER_OPTIONS, TIME_OPTIONS, filterGames, titleOf, subNameOf, fieldOf, timeText, playersText,
  difficultyOf, genreName, langFromBrowser, parsePath, isNew, isPopular,
} from './lib.js';

const PAGE = 40;

// 브라우저 저장소는 막혀 있거나 비어 있을 수 있어 항상 try/catch
const store = {
  get: (k) => { try { return localStorage.getItem(k); } catch (_) { return null; } },
  set: (k, v) => { try { localStorage.setItem(k, v); } catch (_) { /* 무시 */ } },
};

async function getJson(url) {
  const res = await fetch(url, { headers: { Accept: 'application/json' } });
  if (!res.ok) {
    const e = new Error(`HTTP ${res.status}`);
    e.status = res.status;
    throw e;
  }
  return res.json();
}

export function App() {
  const route = useMemo(() => parsePath(location.pathname), []);
  const [lang, setLangState] = useState(() => {
    const saved = store.get('godori.lang');
    return LANGS.includes(saved) ? saved : langFromBrowser(navigator);
  });
  const setLang = (l) => { setLangState(l); store.set('godori.lang', l); };
  const t = T[lang];
  const [state, setState] = useState({ phase: 'loading' }); // loading | off | error | ready
  const [catalog, setCatalog] = useState(null);
  const [name, setName] = useState('');
  const [popular, setPopular] = useState([]); // 336차: 인기 순위 위 5개(주문 켠 매장만 meta가 줌)
  const [orderMenu, setOrderMenu] = useState(null); // 334차: 테이블 QR이고 주문이 켜져 있으면 메뉴 스냅샷 주소
  const [reloadKey, setReloadKey] = useState(0);

  useEffect(() => { document.documentElement.lang = lang; }, [lang]);
  useEffect(() => { document.title = t.title(name); }, [lang, name]);

  useEffect(() => {
    if (!route) { setState({ phase: 'off' }); return undefined; }
    let dead = false;
    setState({ phase: 'loading' });
    (async () => {
      try {
        const meta = await getJson(`/api/guest/meta?s=${encodeURIComponent(route.store)}`);
        if (dead) return;
        if (!meta.enabled) { setState({ phase: 'off' }); return; }
        setName(meta.name || '');
        setPopular(Array.isArray(meta.popular) ? meta.popular : []);
        setOrderMenu(route.kind === 'table' && meta.order === true && meta.menu ? meta.menu : null);
        const c = await getJson(meta.catalog);
        if (dead) return;
        setCatalog(c);
        setState({ phase: 'ready' });
      } catch (e) {
        if (dead) return;
        setState({ phase: e && (e.status === 404 || e.status === 400) ? 'off' : 'error' });
      }
    })();
    return () => { dead = true; };
  }, [route, reloadKey]);

  return (
    <div class="page">
      <Header t={t} lang={lang} setLang={setLang} name={name} table={route && route.table} />
      {state.phase === 'loading' && <p class="note">{t.loading}</p>}
      {state.phase === 'off' && <Notice title={t.off} sub={t.offSub} />}
      {state.phase === 'error' && <Notice title={t.error} sub={t.errorSub} action={t.retry} onAction={() => setReloadKey((k) => k + 1)} />}
      {state.phase === 'ready' && (orderMenu
        ? <TableOrder t={t} lang={lang} route={route} menuUrl={orderMenu}><GameList t={t} lang={lang} catalog={catalog} popular={popular} /></TableOrder>
        : <GameList t={t} lang={lang} catalog={catalog} popular={popular} />)}
    </div>
  );
}

function Header({ t, lang, setLang, name, table }) {
  return (
    <header class="top">
      <div class="top-l">
        <h1>{name || t.games}</h1>
        {table ? <span class="chip-table">{t.table(table)}</span> : null}
      </div>
      <label class="lang">
        <span class="sr">Language</span>
        <select value={lang} onChange={(e) => setLang(e.currentTarget.value)}>
          {LANGS.map((l) => <option value={l}>{T[l].langName}</option>)}
        </select>
      </label>
    </header>
  );
}

function Notice({ title, sub, action, onAction }) {
  return (
    <div class="notice">
      <p class="notice-t">{title}</p>
      <p class="note">{sub}</p>
      {action ? <button class="btn" onClick={onAction}>{action}</button> : null}
    </div>
  );
}

function GameList({ t, lang, catalog, popular }) {
  const [q, setQ] = useState('');
  const [tab, setTab] = useState('전체');
  const [genre, setGenre] = useState('전체');
  const [players, setPlayers] = useState(null);
  const [time, setTime] = useState(null);
  const [difficulty, setDifficulty] = useState(null);
  const [panel, setPanel] = useState(false);
  const [shown, setShown] = useState(PAGE);
  const [detailId, setDetailId] = useState(() => (location.hash.match(/^#g=(.+)$/) || [])[1] || null);
  const nowMs = useRef(Date.now()).current;

  const games = catalog.games;
  const byId = useMemo(() => new Map(games.map((g) => [g.id, g])), [games]);
  const hasRec = useMemo(() => games.some((g) => g.recommended), [games]);
  const hasStaff = useMemo(() => games.some((g) => g.staffPick), [games]);
  const hasNew = useMemo(() => games.some((g) => isNew(g, nowMs)), [games]);
  const genres = useMemo(() => {
    const used = new Set(games.flatMap((g) => g.genres || []));
    const listed = (catalog.genres.items || []).filter((x) => used.has(x));
    for (const u of used) if (!listed.includes(u)) listed.push(u);
    return listed;
  }, [games, catalog]);

  const filtered = useMemo(
    () => filterGames(games, { q, tab, genre, players, time, difficulty }, lang, nowMs),
    [games, q, tab, genre, players, time, difficulty, lang],
  );
  useEffect(() => { setShown(PAGE); }, [q, tab, genre, players, time, difficulty]);

  // 뒤로 가기로 상세 닫기: 상세를 열면 #g=id 기록을 쌓음
  useEffect(() => {
    const onPop = () => setDetailId((location.hash.match(/^#g=(.+)$/) || [])[1] || null);
    window.addEventListener('popstate', onPop);
    return () => window.removeEventListener('popstate', onPop);
  }, []);
  const openDetail = (id) => { history.pushState(null, '', `#g=${id}`); setDetailId(id); };
  const closeDetail = () => { if (location.hash) history.back(); else setDetailId(null); };

  const activeCount = (tab !== '전체') + (genre !== '전체') + !!players + !!time + !!difficulty;
  const reset = () => { setTab('전체'); setGenre('전체'); setPlayers(null); setTime(null); setDifficulty(null); };
  const detail = detailId ? byId.get(detailId) : null;

  return (
    <main>
      <div class="bar">
        <input class="search" type="search" inputMode="search" enterKeyHint="search" placeholder={t.search} value={q}
          onInput={(e) => setQ(e.currentTarget.value)} />
        <button class={`btn ghost ${activeCount ? 'on' : ''}`} onClick={() => setPanel((p) => !p)} aria-expanded={panel}>
          {t.filter}{activeCount ? ` ${activeCount}` : ''}
        </button>
      </div>

      <div class="chips scroll" role="tablist">
        <Chip on={tab === '전체'} onClick={() => setTab('전체')}>{t.all}</Chip>
        {hasRec && <Chip on={tab === '추천'} onClick={() => setTab('추천')}>{t.recommended}</Chip>}
        {hasStaff && <Chip on={tab === '알바'} onClick={() => setTab('알바')}>{t.staff}</Chip>}
        {hasNew && <Chip on={tab === 'NEW'} onClick={() => setTab('NEW')}>{t.newGames}</Chip>}
      </div>

      {panel && (
        <section class="panel">
          <FilterRow title={t.genre}>
            <Chip on={genre === '전체'} onClick={() => setGenre('전체')}>{t.all}</Chip>
            {genres.map((g) => <Chip on={genre === g} onClick={() => setGenre(genre === g ? '전체' : g)}>{genreName(catalog, g, lang)}</Chip>)}
          </FilterRow>
          <FilterRow title={t.players}>
            {PLAYER_OPTIONS.map((o) => <Chip on={players === o} onClick={() => setPlayers(players === o ? null : o)}>{PLAYER_LABEL(t, o)}</Chip>)}
          </FilterRow>
          <FilterRow title={t.time}>
            {TIME_OPTIONS.map((o) => <Chip on={time === o} onClick={() => setTime(time === o ? null : o)}>{TIME_LABEL(t, o)}</Chip>)}
          </FilterRow>
          <FilterRow title={t.difficulty}>
            {catalog.difficulty.map((l) => (
              <Chip on={difficulty === l.key} color={`#${l.color}`} onClick={() => setDifficulty(difficulty === l.key ? null : l.key)}>{l[lang] || l.ko}</Chip>
            ))}
          </FilterRow>
          <button class="link" onClick={reset}>{t.clear}</button>
        </section>
      )}

      <p class="count">{t.count(filtered.length)}</p>
      {filtered.length === 0 ? <p class="note center">{t.empty}</p> : (
        <ul class="list">
          {filtered.slice(0, shown).map((g) => <GameCard key={g.id} g={g} t={t} lang={lang} catalog={catalog} nowMs={nowMs} hot={isPopular(popular, g.id)} onOpen={() => openDetail(g.id)} />)}
        </ul>
      )}
      {filtered.length > shown && <button class="btn wide" onClick={() => setShown((s) => s + PAGE)}>{t.more}</button>}
      <Hours t={t} hours={catalog.hours} />
      {detail && <Detail g={detail} t={t} lang={lang} catalog={catalog} onClose={closeDetail} />}
    </main>
  );
}

function Chip({ on, onClick, color, children }) {
  return (
    <button class={`chip ${on ? 'on' : ''}`} style={on && color ? { background: color, borderColor: color } : undefined} onClick={onClick} aria-pressed={on}>
      {children}
    </button>
  );
}

function FilterRow({ title, children }) {
  return (
    <div class="frow">
      <h2>{title}</h2>
      <div class="chips wrap">{children}</div>
    </div>
  );
}

function Hours({ t, hours }) {
  if (!hours) return null;
  const off = (hours.closedDays || []).map((d) => t.days[d - 1]).filter(Boolean);
  return (
    <footer class="hours">
      {t.hours(hours.open, hours.close)}
      {off.length ? ` · ${t.closedDays} ${off.join(', ')}` : ''}
    </footer>
  );
}

function GameCard({ g, t, lang, catalog, nowMs, hot, onOpen }) {
  const diff = difficultyOf(catalog, g, lang);
  const title = titleOf(g, lang);
  return (
    <li>
      <button class="card" onClick={onOpen}>
        <div class="thumb">
          {g.imageUrl ? <img src={g.imageUrl} alt="" loading="lazy" decoding="async" width="72" height="72" /> : <span class="ph" aria-hidden="true">🎲</span>}
        </div>
        <div class="meta">
          <div class="title">
            <span>{title}</span>
            {isNew(g, nowMs) && <em class="badge new">NEW</em>}
            {hot && <em class="badge hot">{t.popular}</em>}
            {g.recommended && <em class="badge rec">{t.recommended}</em>}
          </div>
          <div class="sub">{[playersText(g, lang), timeText(g, lang)].filter(Boolean).join(' · ')}</div>
          <div class="tags">
            {diff && <span class="dot" style={{ background: diff.color }} />}
            {diff && <span class="tag">{diff.name}</span>}
            {(g.genres || []).slice(0, 2).map((x) => <span class="tag soft">{genreName(catalog, x, lang)}</span>)}
          </div>
        </div>
      </button>
    </li>
  );
}

function Detail({ g, t, lang, catalog, onClose }) {
  const diff = difficultyOf(catalog, g, lang);
  const title = titleOf(g, lang);
  const sub = subNameOf(g, lang);
  const img = g.imageHd || g.imageUrl;
  const howTo = String(fieldOf(g, 'howTo', lang)).split('\n').map((l) => l.trim()).filter(Boolean);
  const desc = fieldOf(g, 'description', lang);
  const goodFor = fieldOf(g, 'goodFor', lang);
  const note = fieldOf(g, 'pickNote', lang);
  const tags = fieldOf(g, 'tags', lang);
  const ref = useRef(null);
  useEffect(() => {
    const prev = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    if (ref.current) ref.current.focus();
    const onKey = (e) => { if (e.key === 'Escape') onClose(); };
    window.addEventListener('keydown', onKey);
    return () => { document.body.style.overflow = prev; window.removeEventListener('keydown', onKey); };
  }, []);
  return (
    <div class="sheet-bg" onClick={(e) => { if (e.target === e.currentTarget) onClose(); }}>
      <div class="sheet" role="dialog" aria-modal="true" aria-label={title} tabIndex={-1} ref={ref}>
        <button class="x" onClick={onClose} aria-label={t.closeBtn}>×</button>
        {img && <div class="hero"><img src={img} alt="" decoding="async" /></div>}
        <div class="body">
          <h2>{title}</h2>
          {sub && <p class="subname">{sub}</p>}
          <div class="info">
            {g.players && <div><b>{t.players}</b><span>{playersText(g, lang)}</span></div>}
            {g.time && <div><b>{t.time}</b><span>{timeText(g, lang)}</span></div>}
            {diff && <div><b>{t.difficulty}</b><span><i class="dot" style={{ background: diff.color }} />{diff.name}</span></div>}
            {g.location && <div><b>{t.location}</b><span>{g.location}</span></div>}
          </div>
          {(g.genres || []).length > 0 && <div class="tags">{g.genres.map((x) => <span class="tag soft">{genreName(catalog, x, lang)}</span>)}</div>}
          {g.staffPick && (g.staffNote || g.staffName) && (
            <p class="callout">
              <b>{t.staffPick(g.staffName)}</b>
              {g.staffNote ? <span>{g.staffNote}</span> : null}
            </p>
          )}
          {note && <p class="callout plain">{note}</p>}
          {g.video && <RuleVideo gameId={g.id} t={t} lang={lang} />}
          {desc && <p class="desc">{desc}</p>}
          {howTo.length > 0 && (<><h3>{t.howTo}</h3><ol class="how">{howTo.map((l) => <li>{l}</li>)}</ol></>)}
          {goodFor && (<><h3>{t.goodFor}</h3><p class="desc">{goodFor}</p></>)}
          {tags && <p class="hashtags">{tags}</p>}
        </div>
      </div>
    </div>
  );
}

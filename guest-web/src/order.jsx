// 손님 폰 주문 화면 (334차, 4단계) — 테이블 QR(/t/매장/테이블?k=키)로 들어왔을 때만.
//   메뉴 보기 → 장바구니 → 주문 보내기 → 내 주문 상태. 서버와는 Firebase 없이 세션 번호(g1.매장.세션)로만 이야기함.
//   가격은 보여주기용 — 서버가 메뉴 문서로 다시 계산한다. 주문 상태는 몇 초마다 서버에 물어봄(끝난 주문만 있으면 멈춤).
import { useEffect, useMemo, useRef, useState } from 'preact/hooks';
import { GuestApi } from './ctx.js';
import {
  orderClock, menuName, groupName, optionName, categoryName, won, menuSections, initPicks, togglePick, picksValid, unitPrice, optionsText,
  addToCart, setQty, cartCount, cartTotal, orderBody, reconcileCart, sessionKey, sessionUsable, keyFromSearch, pollDelay, ACTIVE_STATUSES,
} from './lib.js';

const store = {
  get: (k) => { try { return localStorage.getItem(k); } catch (_) { return null; } },
  set: (k, v) => { try { localStorage.setItem(k, v); } catch (_) { /* 무시 */ } },
  del: (k) => { try { localStorage.removeItem(k); } catch (_) { /* 무시 */ } },
};

export async function postJson(path, body, token) {
  let res;
  try {
    res = await fetch(path, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Accept: 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
      body: JSON.stringify(body || {}),
    });
  } catch (_) {
    throw Object.assign(new Error('network'), { code: 'NET', status: 0 });
  }
  let json = null;
  try { json = await res.json(); } catch (_) { /* 본문 없음 */ }
  if (!res.ok) throw Object.assign(new Error((json && json.message) || `HTTP ${res.status}`), { code: (json && json.error) || (res.status === 429 ? 'RATE' : 'OTHER'), status: res.status });
  return json || {};
}
async function getJson(url) {
  const res = await fetch(url, { headers: { Accept: 'application/json' } });
  if (!res.ok) throw Object.assign(new Error(`HTTP ${res.status}`), { status: res.status });
  return res.json();
}
const errText = (t, e) => (e && t.err[e.code]) || t.err.OTHER;

function readSession(key) {
  try { return JSON.parse(store.get(key) || 'null'); } catch (_) { return null; }
}

function Sheet({ onClose, label, children }) {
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
      <div class="sheet" role="dialog" aria-modal="true" aria-label={label} tabIndex={-1} ref={ref}>{children}</div>
    </div>
  );
}

// props: route({store, table}), menuUrl, children(게임 목록 화면)
export function TableOrder({ t, lang, route, menuUrl, children }) {
  const skey = sessionKey(route.store, route.table);
  const key = useMemo(() => keyFromSearch(location.search), []);
  const [sess, setSess] = useState({ phase: 'entering' }); // entering | ready | none | error
  const sessRef = useRef(null);
  const [menu, setMenu] = useState(null);
  const [menuErr, setMenuErr] = useState(false);
  const [tab, setTab] = useState('menu');
  const [cart, setCart] = useState([]);
  const [notes, setNotes] = useState('');
  const [item, setItem] = useState(null); // 옵션 고르는 메뉴
  const [cartOpen, setCartOpen] = useState(false);
  const [sending, setSending] = useState(false);
  const [msg, setMsg] = useState('');
  const [orders, setOrders] = useState(null);
  const ordersRef = useRef(null);
  const [pollKey, setPollKey] = useState(0);

  const doEnter = async () => {
    if (!key) return null;
    try {
      const r = await postJson('/api/guest/enter', { storeId: route.store, table: route.table, k: key });
      const s = { token: r.token, expiresAt: r.expiresAt, mode: r.mode, awaitMinutes: r.awaitMinutes, maxAmount: r.maxAmount };
      store.set(skey, JSON.stringify(s));
      sessRef.current = s;
      setSess({ phase: 'ready', ...s });
      return s;
    } catch (e) {
      store.del(skey);
      sessRef.current = null;
      setSess({ phase: 'error', code: e.code || 'OTHER', text: errText(t, e) });
      return null;
    }
  };
  // 세션이 끝났다고(401) 하면 URL의 키로 한 번 다시 들어가서 다시 시도
  const authed = async (path, body) => {
    try {
      return await postJson(path, body, sessRef.current && sessRef.current.token);
    } catch (e) {
      if (e.code === 'SESSION' && key) {
        const s = await doEnter();
        if (s) return postJson(path, body, s.token);
      }
      throw e;
    }
  };

  useEffect(() => {
    const saved = readSession(skey);
    if (sessionUsable(saved, Date.now())) { sessRef.current = saved; setSess({ phase: 'ready', ...saved }); return; }
    if (!key) { setSess({ phase: 'none' }); return; }
    doEnter();
  }, []);

  const loadMenu = async (url) => {
    try { const m = await getJson(url); setMenu(m); setMenuErr(false); return m; } catch (_) { setMenuErr(true); return null; }
  };
  useEffect(() => { if (sess.phase === 'ready' && !menu) loadMenu(menuUrl); }, [sess.phase]);

  const loadOrders = async () => {
    try {
      const r = await authed('/api/guest/orders', {});
      ordersRef.current = r.orders;
      setOrders(r.orders);
    } catch (e) {
      if (e.code === 'SESSION') { setSess({ phase: 'error', code: 'SESSION', text: t.err.SESSION }); store.del(skey); }
    }
  };
  // 주문 상태 조회: 처음 한 번 + 진행 중인 주문이 있는 동안만 몇 초마다 (화면이 꺼져 있으면 건너뜀)
  useEffect(() => {
    if (sess.phase !== 'ready') return undefined;
    let dead = false;
    let timer = null;
    const t0 = Date.now();
    const tick = async () => {
      if (dead) return;
      clearTimeout(timer);
      if (document.visibilityState === 'visible') await loadOrders();
      if (dead) return;
      const d = pollDelay(ordersRef.current, Date.now() - t0);
      if (d != null) timer = setTimeout(tick, d);
    };
    const onVis = () => { if (document.visibilityState === 'visible') tick(); };
    document.addEventListener('visibilitychange', onVis);
    tick();
    return () => { dead = true; clearTimeout(timer); document.removeEventListener('visibilitychange', onVis); };
  }, [sess.phase, pollKey]);

  const refreshMenu = async () => {
    try {
      const r = await authed('/api/guest/menu-refresh', {});
      const m = await loadMenu(r.menu);
      if (m) {
        setCart((c) => {
          const out = reconcileCart(c, m);
          if (out.removed) setMsg(t.removedSome);
          return out.cart;
        });
      }
    } catch (_) { /* 메뉴를 못 받아도 현재 메뉴로 계속 */ }
  };

  const send = async () => {
    if (sending || !cart.length) return;
    setSending(true);
    setMsg('');
    try {
      await authed('/api/guest/order', orderBody(cart, notes));
      setCart([]);
      setNotes('');
      setCartOpen(false);
      setTab('orders');
      setPollKey((k) => k + 1);
    } catch (e) {
      setMsg(errText(t, e));
      if (e.code === 'SOLD_OUT' || e.code === 'MENU_CHANGED') { setCartOpen(false); refreshMenu(); }
    } finally {
      setSending(false);
    }
  };

  const count = cartCount(cart);
  const total = cartTotal(cart);
  const activeOrders = (orders || []).filter((o) => ACTIVE_STATUSES.includes(o.status)).length;

  if (sess.phase === 'entering') return <p class="note center">{t.entering}</p>;
  if (sess.phase !== 'ready') {
    // 주문을 못 쓰는 경우(QR 없이 들어옴·오류): 안내만 띄우고 게임 목록은 그대로
    return (
      <>
        <p class="banner">{sess.phase === 'none' ? t.noKey : sess.text}{' '}{t.gamesOnly}</p>
        {children}
      </>
    );
  }

  return (
    <GuestApi.Provider value={{ authed }}>
      <nav class="tabs" role="tablist">
        {['menu', 'games', 'orders'].map((k) => (
          <button role="tab" aria-selected={tab === k} class={`tab ${tab === k ? 'on' : ''}`} onClick={() => setTab(k)}>
            {k === 'menu' ? t.tabMenu : k === 'games' ? t.tabGames : t.tabOrders}
            {k === 'orders' && activeOrders > 0 ? <em class="dotn">{activeOrders}</em> : null}
          </button>
        ))}
      </nav>
      {msg && <p class="banner warn" role="alert">{msg}</p>}
      {tab === 'games' && children}
      {tab === 'menu' && (
        <MenuView t={t} lang={lang} menu={menu} err={menuErr} onRetry={() => loadMenu(menuUrl)} onPick={(m) => setItem(m)}
          onQuick={(m) => setCart((c) => addToCart(c, m, [], 1))} />
      )}
      {tab === 'orders' && <OrdersView t={t} lang={lang} orders={orders} onRefresh={() => setPollKey((k) => k + 1)} />}

      {tab === 'menu' && count > 0 && (
        <button class="cartbar" onClick={() => setCartOpen(true)}>
          <span>{t.viewCart}</span><b>{t.cartLine(count, won(total, lang))}</b>
        </button>
      )}
      {item && <MenuSheet t={t} lang={lang} item={item} onClose={() => setItem(null)} onAdd={(picks, qty) => { setCart((c) => addToCart(c, item, picks, qty)); setItem(null); }} />}
      {cartOpen && (
        <CartSheet t={t} lang={lang} table={route.table} cart={cart} notes={notes} setNotes={setNotes} sending={sending} msg={msg}
          onQty={(k, q) => setCart((c) => setQty(c, k, q))} onClose={() => setCartOpen(false)} onSend={send} />
      )}
    </GuestApi.Provider>
  );
}

function MenuView({ t, lang, menu, err, onRetry, onPick, onQuick }) {
  if (err && !menu) return <div class="notice"><p class="notice-t">{t.error}</p><button class="btn" onClick={onRetry}>{t.retry}</button></div>;
  if (!menu) return <p class="note center">{t.loading}</p>;
  const sections = menuSections(menu);
  if (!sections.length) return <p class="note center">{t.menuEmpty}</p>;
  return (
    <main class="menu">
      <div class="chips scroll cats">
        {sections.map((s) => (
          <button class="chip" onClick={() => { const el = document.getElementById(`cat-${s.cat.name}`); if (el) el.scrollIntoView({ behavior: 'smooth', block: 'start' }); }}>
            {categoryName(s.cat, lang)}
          </button>
        ))}
      </div>
      {sections.map((s) => (
        <section id={`cat-${s.cat.name}`} class="cat">
          <h2>{categoryName(s.cat, lang)}</h2>
          <ul class="list">
            {s.items.map((m) => (
              <li>
                <div class={`card mcard ${m.soldOut ? 'out' : ''}`}>
                  <button class="mmain" disabled={!!m.soldOut} onClick={() => onPick(m)}>
                    <div class="thumb">{m.imageUrl ? <img src={m.imageUrl} alt="" loading="lazy" decoding="async" width="72" height="72" /> : <span class="ph" aria-hidden="true">🍽️</span>}</div>
                    <div class="meta">
                      <div class="title"><span>{menuName(m, lang)}</span>{m.soldOut && <em class="badge out">{t.soldOut}</em>}</div>
                      <div class="sub">{won(m.price, lang)}</div>
                    </div>
                  </button>
                  {!m.soldOut && !(m.groups || []).length && <button class="plus" aria-label={t.add} onClick={() => onQuick(m)}>+</button>}
                </div>
              </li>
            ))}
          </ul>
        </section>
      ))}
    </main>
  );
}

function MenuSheet({ t, lang, item, onClose, onAdd }) {
  const [picks, setPicks] = useState(() => initPicks(item));
  const [qty, setQ] = useState(1);
  const ok = picksValid(item, picks);
  const price = unitPrice(item, picks) * qty;
  return (
    <Sheet onClose={onClose} label={menuName(item, lang)}>
      <button class="x" onClick={onClose} aria-label={t.closeBtn}>×</button>
      {item.imageUrl && <div class="hero"><img src={item.imageUrl} alt="" decoding="async" /></div>}
      <div class="body">
        <h2>{menuName(item, lang)}</h2>
        <p class="subname">{won(item.price, lang)}</p>
        {(item.groups || []).map((g, gi) => (
          <fieldset class="grp">
            <legend><span>{groupName(g, lang)}</span>{g.required ? <em class="req">{t.required}</em> : null}<small>{t.chooseUpTo(g.max)}</small></legend>
            {g.options.map((o) => {
              const on = (picks[gi] || []).includes(o.name);
              return (
                <label class={`opt ${on ? 'on' : ''} ${o.soldOut ? 'out' : ''}`}>
                  <input type={g.max === 1 ? 'radio' : 'checkbox'} name={`g${gi}`} checked={on} disabled={!!o.soldOut}
                    onChange={() => setPicks((p) => togglePick(item, p, gi, o.name))} />
                  <span class="oname">{optionName(o, lang)}{o.soldOut ? ` (${t.soldOut})` : ''}</span>
                  <i>{o.price ? `+${won(o.price, lang)}` : ''}</i>
                </label>
              );
            })}
          </fieldset>
        ))}
        <div class="qtyrow">
          <b>{t.qty}</b>
          <Stepper qty={qty} min={1} onChange={setQ} />
        </div>
      </div>
      <div class="foot">
        <button class="btn primary wide" disabled={!ok} onClick={() => onAdd(picks, qty)}>{t.addTo(won(price, lang))}</button>
      </div>
    </Sheet>
  );
}

function Stepper({ qty, onChange, min = 0 }) {
  return (
    <span class="stepper">
      <button onClick={() => onChange(qty - 1)} disabled={qty <= min} aria-label="-">−</button>
      <b>{qty}</b>
      <button onClick={() => onChange(Math.min(99, qty + 1))} aria-label="+">+</button>
    </span>
  );
}

function CartSheet({ t, lang, table, cart, notes, setNotes, sending, msg, onQty, onClose, onSend }) {
  const total = cartTotal(cart);
  return (
    <Sheet onClose={onClose} label={t.cart}>
      <button class="x" onClick={onClose} aria-label={t.closeBtn}>×</button>
      <div class="body">
        <div class="tablebig"><b>{t.confirmTitle(table)}</b><span>{t.confirmSub}</span></div>
        {cart.length === 0 && <p class="note center">{t.cartEmpty}</p>}
        <ul class="clines">
          {cart.map((l) => (
            <li>
              <div>
                <b>{menuName(l.item, lang)}</b>
                {optionsText(l.item, l.picks, lang) ? <small>{optionsText(l.item, l.picks, lang)}</small> : null}
                <span>{won(unitPrice(l.item, l.picks) * l.qty, lang)}</span>
              </div>
              <Stepper qty={l.qty} onChange={(q) => onQty(l.key, q)} />
            </li>
          ))}
        </ul>
        <label class="notes">
          <span>{t.notes}</span>
          <textarea rows="2" maxLength={300} placeholder={t.notesHint} value={notes} onInput={(e) => setNotes(e.currentTarget.value)} />
        </label>
        <p class="totalrow"><span>{t.total}</span><b>{won(total, lang)}</b></p>
        <p class="note paynote">{t.payNote}</p>
        {msg && <p class="banner warn" role="alert">{msg}</p>}
      </div>
      <div class="foot two">
        <button class="btn ghost" onClick={onClose}>{t.back}</button>
        <button class="btn primary" disabled={sending || cart.length === 0} onClick={onSend}>{sending ? t.sending : t.send}</button>
      </div>
    </Sheet>
  );
}

function OrdersView({ t, lang, orders, onRefresh }) {
  return (
    <main class="orders">
      <div class="ohead"><button class="btn ghost" onClick={onRefresh}>{t.refresh}</button></div>
      {orders == null && <p class="note center">{t.loading}</p>}
      {orders && orders.length === 0 && <p class="note center">{t.ordersEmpty}</p>}
      <ul class="olist">
        {(orders || []).map((o) => {
          const mins = o.expireAt ? Math.max(1, Math.ceil((o.expireAt - Date.now()) / 60000)) : 0;
          return (
            <li class={`ocard st-${o.status}`}>
              <p class="ost">{t.st[o.status] || o.status}</p>
              {o.status === 'awaiting' && mins > 0 && <p class="note">{t.waitLeft(mins)}</p>}
              <ul class="oitems">{o.items.map((x) => <li>{x}</li>)}</ul>
              {o.notes ? <p class="note">“{o.notes}”</p> : null}
              <p class="ofoot"><span>{o.at ? t.placedAt(orderClock(o.at, lang)) : o.time ? t.placedAt(o.time) : ''}</span><b>{won(o.price, lang)}</b></p>
            </li>
          );
        })}
      </ul>
    </main>
  );
}

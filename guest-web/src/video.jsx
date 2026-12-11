// 손님 폰 룰 설명 영상 (336차) — 주문 QR로 들어온 폰(세션 있음)에서만. 누를 때만 서버에서 재생 주소를 받음(자동 재생·미리 받기 없음).
//   화질: 보통(720p) 기본, 높은 화질(1080p)이 있으면 고르기. 목차를 누르면 그 시간으로. 외국어 자막(en·zh·ja)은 어떤 언어 설정이든 [자막] 버튼으로 고름(손님 언어와 같은 자막이 있으면 처음부터 켜짐, 한국어면 꺼짐).
//   자막 글자는 서버가 영상 주소와 같이 줌(338차) → 폰이 Blob 주소로 만들어 <track>에 붙임. R2 CORS 설정이 필요 없음.
import { useContext, useEffect, useMemo, useRef, useState } from 'preact/hooks';
import { GuestApi } from './ctx.js';
import { videoQualities, sizeMb, subtitleTracks, chapterText, clockText } from './lib.js';

const SUB_NAME = { en: 'English', zh: '中文', ja: '日本語' }; // 자막 이름은 어느 화면 언어에서든 그 나라 글자로

export function RuleVideo({ gameId, t, lang }) {
  const api = useContext(GuestApi);
  const [st, setSt] = useState({ phase: 'idle' }); // idle | loading | ready | none | error
  const [q, setQ] = useState('720');
  const [sub, setSub] = useState('off'); // 켠 자막 언어: off | en | zh | ja
  const vref = useRef(null);
  const resume = useRef(0);
  // 고른 자막만 보이게 — 영상 칸이 새로 만들어질 때(화질 바꿈)·자막 파일이 늦게 올 때마다 다시 맞춤
  const applySub = () => {
    const v = vref.current;
    const list = v && v.textTracks;
    if (!list) return;
    for (let i = 0; i < list.length; i++) list[i].mode = list[i].language === sub ? 'showing' : 'disabled';
  };
  useEffect(applySub, [sub, st.phase, q]);
  // 자막 글자 → <track> 주소 (Blob, 없으면 data 주소). 영상을 다시 받거나 나갈 때 Blob 정리
  const tracks = useMemo(() => {
    const list = st.phase === 'ready' ? subtitleTracks(st.res, lang) : [];
    return list.map((x) => {
      let url;
      try { url = URL.createObjectURL(new Blob([x.text], { type: 'text/vtt' })); } catch (_) { url = `data:text/vtt;charset=utf-8,${encodeURIComponent(x.text)}`; }
      return { lang: x.lang, url, on: x.on };
    });
  }, [st.phase, st.res, lang]);
  useEffect(() => () => { tracks.forEach((x) => { if (x.url.startsWith('blob:')) { try { URL.revokeObjectURL(x.url); } catch (_) { /* 무시 */ } } }); }, [tracks]);
  if (!api) return null;

  const load = async () => {
    setSt({ phase: 'loading' });
    try {
      const res = await api.authed('/api/guest/video', { gameId });
      const qs = videoQualities(res);
      if (!qs.length) { setSt({ phase: 'none' }); return; }
      setQ(qs[0].q);
      const first = subtitleTracks(res, lang).find((x) => x.on);
      setSub(first ? first.lang : 'off'); // 손님 언어와 같은 자막이 있으면 처음부터 켬, 한국어면 꺼짐
      setSt({ phase: 'ready', res, qs });
    } catch (e) {
      setSt({ phase: e && (e.code === 'NO_VIDEO' || e.status === 404) ? 'none' : 'error' });
    }
  };

  let body = null;
  if (st.phase === 'idle' || st.phase === 'error' || st.phase === 'loading') {
    body = (
      <>
        <button class="vbtn" onClick={load} disabled={st.phase === 'loading'}>
          <span class="vplay" aria-hidden="true" />
          <span>{st.phase === 'loading' ? t.videoLoading : t.videoPlay}</span>
        </button>
        <p class="vnote">{st.phase === 'error' ? t.videoFail : t.videoData(0)}</p>
      </>
    );
  } else if (st.phase === 'none') {
    body = <p class="vnote">{t.videoNone}</p>;
  } else {
    const { res, qs } = st;
    const cur = qs.find((x) => x.q === q) || qs[0];
    const chapters = Array.isArray(res.chapters) ? res.chapters : [];
    const seek = (sec) => {
      const v = vref.current;
      if (!v) return;
      try { v.currentTime = sec; v.play(); } catch (_) { /* 무시 */ }
    };
    const pick = (next) => {
      resume.current = vref.current ? vref.current.currentTime || 0 : 0;
      setQ(next);
    };
    body = (
      <>
        <video
          key={cur.q}
          ref={vref}
          class="vplayer"
          src={cur.url}
          controls
          playsInline
          preload="metadata"
          onLoadedMetadata={() => { applySub(); if (resume.current > 0 && vref.current) { vref.current.currentTime = resume.current; resume.current = 0; } }}
          onError={() => setSt({ phase: 'error' })}
        >
          {tracks.map((x) => <track kind="subtitles" srclang={x.lang} label={SUB_NAME[x.lang]} src={x.url} />)}
        </video>
        {qs.length > 1 && (
          <div class="chips wrap vq" role="group" aria-label={t.video}>
            {qs.map((x) => (
              <button class={`chip ${x.q === cur.q ? 'on' : ''}`} aria-pressed={x.q === cur.q} onClick={() => pick(x.q)}>
                {x.q === '720' ? t.videoQ720 : t.videoQ1080}{sizeMb(x.sizeBytes) ? ` · ${sizeMb(x.sizeBytes)}MB` : ''}
              </button>
            ))}
          </div>
        )}
        {chapters.length > 0 && (
          <div class="vchaps">
            <h4>{t.videoChapters}</h4>
            <ol>
              {chapters.map((c) => (
                <li><button onClick={() => seek(c.t)}><b>{clockText(c.t)}</b><span>{chapterText(c, lang)}</span></button></li>
              ))}
            </ol>
          </div>
        )}
        {tracks.length === 0 && lang !== 'ko' && <p class="vnote">{t.videoNoSub}</p>}
        {tracks.length > 0 && (
          <div class="vsub">
            <b>{t.videoSub}</b>
            <div class="chips wrap" role="group" aria-label={t.videoSub}>
              <button class={`chip ${sub === 'off' ? 'on' : ''}`} aria-pressed={sub === 'off'} onClick={() => setSub('off')}>{t.videoSubOff}</button>
              {tracks.map((x) => (
                <button class={`chip ${sub === x.lang ? 'on' : ''}`} aria-pressed={sub === x.lang} onClick={() => setSub(x.lang)}>{SUB_NAME[x.lang]}</button>
              ))}
            </div>
          </div>
        )}
      </>
    );
  }
  return (
    <section class="vbox" aria-label={t.video}>
      <h3>{t.video}</h3>
      {body}
    </section>
  );
}

// 손님 폰 룰 설명 영상 (336차) — 주문 QR로 들어온 폰(세션 있음)에서만. 누를 때만 서버에서 재생 주소를 받음(자동 재생·미리 받기 없음).
//   화질: 보통(720p) 기본, 높은 화질(1080p)이 있으면 고르기. 목차를 누르면 그 시간으로. 외국어 자막(en·zh·ja)은 손님 언어로 기본 켜짐.
//   자막 파일은 다른 주소(R2)라 CORS가 막히면 자막 없이 다시 틂 — 영상은 그대로 나옴.
import { useContext, useRef, useState } from 'preact/hooks';
import { GuestApi } from './ctx.js';
import { videoQualities, sizeMb, subtitleTracks, chapterText, clockText } from './lib.js';

export function RuleVideo({ gameId, t, lang }) {
  const api = useContext(GuestApi);
  const [st, setSt] = useState({ phase: 'idle' }); // idle | loading | ready | none | error
  const [q, setQ] = useState('720');
  const [cors, setCors] = useState(true); // 자막을 쓰려면 crossorigin이 필요 — 막히면 false로 다시
  const vref = useRef(null);
  const resume = useRef(0);
  if (!api) return null;

  const load = async () => {
    setSt({ phase: 'loading' });
    try {
      const res = await api.authed('/api/guest/video', { gameId });
      const qs = videoQualities(res);
      if (!qs.length) { setSt({ phase: 'none' }); return; }
      setQ(qs[0].q);
      setCors(true);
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
    const tracks = cors ? subtitleTracks(res, lang) : [];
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
          key={`${cur.q}-${tracks.length ? 'c' : 'n'}`}
          ref={vref}
          class="vplayer"
          src={cur.url}
          controls
          playsInline
          preload="metadata"
          crossOrigin={tracks.length ? 'anonymous' : undefined}
          onLoadedMetadata={() => { if (resume.current > 0 && vref.current) { vref.current.currentTime = resume.current; resume.current = 0; } }}
          onError={() => { if (tracks.length) setCors(false); else setSt({ phase: 'error' }); }}
        >
          {tracks.map((x) => <track kind="subtitles" srclang={x.lang} label={x.lang === 'en' ? 'English' : x.lang === 'zh' ? '中文' : '日本語'} src={x.url} default={x.on} />)}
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
        {lang !== 'ko' && tracks.length > 0 && <p class="vnote">{t.videoSubs}</p>}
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

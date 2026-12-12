// 233차: 재고 앱 웹 버전(build/stock — 아이폰 직원용) 이름을 '고도리 재고'로
//   flutter build web은 web/index.html·manifest.json(이름 '고도리')을 그대로 복사해서, 빌드한 뒤 이름만 바꿈
//   실행: node tools/stock_web_name.mjs   ('고도리 재고 앱 만들기.bat' 2번이 부름)
import { readFileSync, writeFileSync } from 'node:fs';

const dir = 'build/stock';
const NAME = '고도리 재고';

const htmlPath = `${dir}/index.html`;
let html = readFileSync(htmlPath, 'utf8');
html = html
  .replace('<title>고도리</title>', `<title>${NAME}</title>`)
  .replace('name="apple-mobile-web-app-title" content="고도리"', `name="apple-mobile-web-app-title" content="${NAME}"`);
writeFileSync(htmlPath, html);

const manPath = `${dir}/manifest.json`;
const man = JSON.parse(readFileSync(manPath, 'utf8'));
man.name = NAME;
man.short_name = NAME;
man.description = '고도리 재고 — 재고 세기';
man.background_color = '#1E2B3C';
man.theme_color = '#1E2B3C';
writeFileSync(manPath, JSON.stringify(man, null, 2));
console.log(`이름 바꿈: ${htmlPath}, ${manPath} → ${NAME}`);
// 327차: 아이폰에서 첫 화면까지 오래 걸리고 흰 화면이 길던 문제 — 재고 앱 웹 빌드만 손봄(패드·관리자 웹·APK는 그대로)
//   ① 글꼴: pubspec은 손님 패드 번역용 중국어·일본어 글꼴(NotoSansSC·JP, 압축해도 약 3.4MB)까지 앱에 넣는데, Flutter 웹은 글꼴 목록의
//      글꼴을 첫 화면 전에 전부 받음. 재고 앱은 한글(Pretendard)만 쓰니 이 빌드의 글꼴 목록에서만 뺌(파일은 지우지 않고 목록에서만)
const fmPath = `${dir}/assets/FontManifest.json`;
const fm = JSON.parse(readFileSync(fmPath, 'utf8'));
const kept = fm.filter((f) => !/^NotoSans(SC|JP)$/.test(f.family));
writeFileSync(fmPath, JSON.stringify(kept));
console.log(`글꼴 목록: ${fm.length}개 → ${kept.length}개 (중국어·일본어 글꼴 뺌)`);

//   ② 흰 화면 대신 로딩 화면: 앱이 첫 그림을 그릴 때(flutter-first-frame)까지 남색 화면 + 돌아가는 표시. 40초 넘으면 안내 글
html = readFileSync(htmlPath, 'utf8');
if (!html.includes('id="gd-splash"')) {
  const splash = `
  <style>
    #gd-splash{position:fixed;inset:0;z-index:9999;background:#1E2B3C;color:#fff;display:flex;flex-direction:column;align-items:center;justify-content:center;font:16px -apple-system,BlinkMacSystemFont,'Apple SD Gothic Neo',sans-serif}
    #gd-splash .sp{width:34px;height:34px;border:4px solid rgba(255,255,255,.25);border-top-color:#fff;border-radius:50%;animation:gdspin .9s linear infinite}
    #gd-splash p{margin:16px 0 0;opacity:.85}
    @keyframes gdspin{to{transform:rotate(360deg)}}
  </style>
  <div id="gd-splash"><div class="sp"></div><p id="gd-splash-msg">고도리 재고를 불러오는 중이에요…</p></div>
  <script>
    (function () {
      var gone = function () { var e = document.getElementById('gd-splash'); if (e) e.remove(); };
      window.addEventListener('flutter-first-frame', gone);
      setTimeout(function () {
        var m = document.getElementById('gd-splash-msg');
        if (m) m.textContent = '오래 걸리고 있어요. 인터넷 연결을 확인하고 새로고침해 주세요.';
      }, 40000);
    })();
  </script>`;
  html = html.replace('<body>', `<body>${splash}`);
  writeFileSync(htmlPath, html);
  console.log('로딩 화면 넣음');
}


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

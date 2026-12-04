import path from "path";
import { createRequire } from "module";
import { fileURLToPath } from "url";
import { dirname } from "path";

import test from "@tossplace/pos-plugin-test"; // default import
import webpack from "webpack";

// ESM에서 __dirname, require 대체
const require = createRequire(import.meta.url);
const __filename = fileURLToPath(import.meta.url);
const __dirname = dirname(__filename);

// ESM에서는 export default로 내보내야 함
// 204차: @sentry/browser를 넣으니 템플릿의 ProvidePlugin(pos-plugin-test 안에 묶인 옛 webpack 것)이
//   Sentry 코드의 process 참조를 처리하다 'Cannot use in operator … loc' 오류 → 같은 설정을 우리 webpack의 ProvidePlugin으로 바꿈
const config = test.createWebpackConfig(
    require(path.join(__dirname, "package.json"))
);
config.plugins = (config.plugins || []).map((p) =>
    p && p.constructor && p.constructor.name === "ProvidePlugin" ? new webpack.ProvidePlugin(p.definitions) : p
);
// 250차: 토스 검수 권고 — 운영 배포는 production 모드(개발 모드 eval 빌드 X). 개발 서버(npm run dev)는 그대로 development
if (process.env.npm_lifecycle_event !== "dev") {
    config.mode = "production";
    config.devtool = false;
    // (terser가 dist/main.js.LICENSE.txt를 따로 만들지만 내용이 Sentry 표시 한 줄뿐이라 zip에서는 뺌 — package.json zip)
}
export default config;

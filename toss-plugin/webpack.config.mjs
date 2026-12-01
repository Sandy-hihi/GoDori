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
export default config;

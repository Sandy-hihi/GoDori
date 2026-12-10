import { defineConfig } from 'vite';
import preact from '@preact/preset-vite';

// 손님 폰 페이지 — 결과는 dist/ (firebase.json의 guest 사이트가 올림). 개발 중엔 /api를 실제 서버로 넘김(읽기 전용 확인용).
export default defineConfig({
  plugins: [preact()],
  build: { target: 'es2019', cssCodeSplit: false, assetsInlineLimit: 4096, chunkSizeWarningLimit: 120 },
  server: { proxy: { '/api': { target: 'https://godori-table.web.app', changeOrigin: true } } },
});

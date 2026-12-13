import 'dart:js_interop';

import 'package:web/web.dart' as web;

bool _installed = false;

/// 탭을 닫거나 새로고침할 때 [hasUnsaved]가 true면 브라우저 기본 경고('나가시겠어요?')를 띄움.
/// 한 번만 걸면 되고(두 번째부터는 무시), 바뀐 게 있는지는 닫는 순간에 물어봐서 켜고 끌 필요가 없음.
/// 브라우저가 문구를 정하므로 글은 못 바꿈 — 우리 팝업의 '저장하고 나가기'는 없음.
void installUnloadGuard(bool Function() hasUnsaved) {
  if (_installed) return;
  _installed = true;
  web.window.addEventListener('beforeunload', ((web.Event e) {
    if (hasUnsaved()) e.preventDefault();
  }).toJS);
}

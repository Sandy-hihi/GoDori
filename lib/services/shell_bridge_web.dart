import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

import 'package:boardpad/shell/shell_messages.dart';

/// 껍데기 앱이 넣어 주는 자바스크립트 채널 (webview_flutter addJavaScriptChannel) — 일반 크롬에는 없음
@JS('GodoriShell')
external _ShellChannel? get _channel;

extension type _ShellChannel._(JSObject _) implements JSObject {
  external void postMessage(String message);
}

/// 150차: 손님 패드 웹 → 매장 태블릿 껍데기 앱 (shell_bridge.dart)
class ShellBridge {
  /// 껍데기 앱 버전 (User-Agent 'GodoriShell/…'), 일반 브라우저면 null
  static String? get version {
    try {
      return shellVersionFromUserAgent(web.window.navigator.userAgent);
    } catch (_) {
      return null;
    }
  }

  static bool get inShell => version != null;

  /// 태블릿 자동 실행 값을 태블릿에 저장해 달라고 부탁
  static void setAutoLaunch(bool on) {
    try {
      _channel?.postMessage(encodeAutoLaunch(on));
    } catch (e) {
      debugPrint('ShellBridge: $e');
    }
  }
}

import 'dart:convert';

/// 150차: 손님 패드 웹 ↔ 매장 태블릿 껍데기 앱(lib/main_shell.dart) 사이의 약속
///
///   웹 → 앱: 자바스크립트 채널 `GodoriShell.postMessage(JSON 글자)`
///   앱 → 웹: User-Agent 끝에 `GodoriShell/<앱 버전>` — 웹이 껍데기 안에서 도는지, 앱 버전이 몇인지 앎
///
/// 껍데기 앱은 거의 안 바뀌게 두고(화면은 전부 웹), 안드로이드에서만 할 수 있는 일
/// (켜질 때 자동 실행·화면 켜 두기)만 맡음.
const String kShellChannel = 'GodoriShell';
const String kShellUaPrefix = 'GodoriShell/';

/// 웹이 껍데기에 부탁하는 일
sealed class ShellCommand {
  const ShellCommand();
}

/// 관리자 웹 '매장 설정 > 태블릿 자동 실행' 값을 태블릿에 저장 (MainActivity.kt DeviceSettings)
class ShellSetAutoLaunch extends ShellCommand {
  final bool on;
  const ShellSetAutoLaunch(this.on);
}

String encodeAutoLaunch(bool on) => jsonEncode({'type': 'autoLaunch', 'on': on});

/// 웹에서 온 글자 → 할 일 (모르는 모양이면 null — 무시)
ShellCommand? parseShellMessage(String raw) {
  try {
    final d = jsonDecode(raw);
    if (d is! Map) return null;
    if (d['type'] == 'autoLaunch' && d['on'] is bool) return ShellSetAutoLaunch(d['on'] as bool);
  } catch (_) {}
  return null;
}

/// User-Agent에서 껍데기 앱 버전 ('… GodoriShell/1.0.0+3' → '1.0.0+3'), 껍데기가 아니면 null
String? shellVersionFromUserAgent(String ua) {
  final i = ua.indexOf(kShellUaPrefix);
  if (i < 0) return null;
  final rest = ua.substring(i + kShellUaPrefix.length);
  final end = rest.indexOf(' ');
  final v = end < 0 ? rest : rest.substring(0, end);
  return v.isEmpty ? null : v;
}

/// 껍데기가 화면을 넘겨도 되는 주소인지 — 손님 패드 사이트(https, 같은 호스트)만.
/// 손님이 다른 사이트로 빠져나가 태블릿을 아무 데나 쓰지 못하게.
bool shellAllowsUrl(Uri url, Uri home) {
  if (url.scheme == 'about' || url.scheme == 'data' || url.scheme == 'blob') return true;
  return url.scheme == home.scheme && url.host == home.host;
}

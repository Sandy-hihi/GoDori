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

/// 152차: 태블릿 앱(껍데기) 새 버전 정보 — 손님 패드 사이트의 /app/version.json (배포.bat A가 만듦)
///   { "versionCode": 2, "versionName": "1.0.1", "url": "/app/godori-pad.apk", "sha256": "…64자리…", "size": 41234567, "notes": "…" }
/// 껍데기가 켜질 때 한 번 보고, 깔린 버전(versionCode = pubspec +N)보다 크면 설치 창을 띄움.
class AppRelease {
  final int versionCode;
  final String versionName;
  final Uri apkUrl;
  final String sha256;
  final int size;
  final String notes;
  const AppRelease({
    required this.versionCode,
    required this.versionName,
    required this.apkUrl,
    required this.sha256,
    required this.size,
    required this.notes,
  });
}

Uri appVersionUrl(Uri home) => home.resolve('/app/version.json');

/// version.json 읽기 — 모양이 이상하거나 APK 주소가 손님 패드 사이트(https) 밖이면 null
AppRelease? parseAppRelease(String raw, Uri home) {
  try {
    final d = jsonDecode(raw);
    if (d is! Map) return null;
    final code = d['versionCode'];
    final sha = d['sha256'];
    final url = d['url'];
    if (code is! int || code <= 0) return null;
    if (sha is! String || !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(sha.trim())) return null;
    if (url is! String || url.isEmpty) return null;
    final u = home.resolve(url);
    if (u.scheme != 'https' || !shellAllowsUrl(u, home) || !u.path.endsWith('.apk')) return null;
    final name = d['versionName'];
    final size = d['size'];
    final notes = d['notes'];
    return AppRelease(
      versionCode: code,
      versionName: name is String ? name : '',
      apkUrl: u,
      sha256: sha.trim().toLowerCase(),
      size: size is int ? size : 0,
      notes: notes is String ? notes : '',
    );
  } catch (_) {
    return null;
  }
}

/// 설치 창을 띄울지 — 서버 버전이 깔린 버전보다 클 때만 (모르면 안 띄움)
bool shouldOfferUpdate(AppRelease? release, int? installedCode) =>
    release != null && installedCode != null && installedCode > 0 && release.versionCode > installedCode;

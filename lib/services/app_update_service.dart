import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'package:boardpad/shell/shell_messages.dart';

/// 158차: 매장 태블릿 앱(패드 앱 = lib/main.dart를 안드로이드 앱으로 빌드한 것)의 새 버전 확인·설치.
///
/// 손님 화면에는 아무것도 안 보임 — 직원이 로고를 빠르게 10번 → 패드 비밀번호·관리자 PIN을 넣는 창에서만
/// '새 버전 설치' 칸이 보임(home_common.dart _ExitDialog). 안드로이드 11 태블릿은 확인 없는 설치가 안 돼서
/// 안드로이드 '설치' 화면이 한 번 뜸 → 설치가 끝나면 BootReceiver.kt(MY_PACKAGE_REPLACED)가 고도리를 다시 띄움.
///
/// 160차 반자동: 태블릿이 켜진 지 20분 안에 고도리가 시작되면(아침 예약 전원 켜기 → 자동 실행) 새 버전을 확인해서
/// 있으면 받아 안드로이드 설치 화면까지 저절로 띄움 → 오픈 준비하는 직원이 '설치'만 누름. 영업 중(켜진 지 20분 넘음)엔
/// 저절로 안 뜸 — 손님 화면에 안 보이게. 와이파이가 늦게 붙을 수 있어 그 20분 동안 1분마다 다시 확인.
/// 설치 화면에서 '취소'하면 다음에 켜질 때까지 다시 안 띄움(10번 창의 [새 버전 설치]는 언제나 됨).
///
/// 새 버전 정보는 손님 패드 사이트 /app/version.json (배포.bat A가 올림). 켤 때 + 1시간마다 확인
/// (작은 파일 — 태블릿 11대 × 하루 24번도 서버 비용은 0에 가까움). 웹·윈도우 앱·재고 앱에서는 아무것도 안 함.
class AppUpdateService {
  AppUpdateService._();
  static final AppUpdateService instance = AppUpdateService._();

  /// 손님 패드 사이트 (version.json·APK가 있는 곳). 시험 주소: --dart-define=GODORI_PAD_URL=https://…
  static final Uri home =
      Uri.parse(const String.fromEnvironment('GODORI_PAD_URL', defaultValue: 'https://godori-table.web.app/'));
  static const _channel = MethodChannel('kr.godori.pad/device'); // MainActivity.kt
  static const _checkEvery = Duration(hours: 1);
  static const bootWindow = Duration(minutes: 20);

  /// 이 기능을 쓰는 곳 — 안드로이드 앱만
  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// 깔린 버전 (모르면 null)
  final ValueNotifier<AppVersionInfo?> installed = ValueNotifier(null);

  /// 새 버전이 있으면 그 정보 (없으면 null)
  final ValueNotifier<AppRelease?> available = ValueNotifier(null);

  Timer? _timer;
  bool _started = false;
  bool _bootTried = false;

  /// main.dart에서 앱이 켜질 때 한 번
  void start() {
    if (!supported || _started) return;
    _started = true;
    unawaited(_startChecks());
    _timer = Timer.periodic(_checkEvery, (_) => check());
  }

  Future<void> _startChecks() async {
    final up = await _uptime();
    if (up == null || !isJustBooted(up)) {
      await check();
      return;
    }
    // 160차: 막 켜졌을 때 — 확인될 때까지 1분마다 (켜진 뒤 20분까지)
    while (!await check()) {
      await Future<void>.delayed(const Duration(minutes: 1));
      final now = await _uptime();
      if (now == null || !isJustBooted(now)) return;
    }
    if (available.value == null || _bootTried) return;
    _bootTried = true;
    // 첫 화면이 뜨고 나서 (설치 화면이 고도리 위에 뜨게)
    await Future<void>.delayed(const Duration(seconds: 10));
    final msg = await install();
    debugPrint('AppUpdateService: 켜질 때 자동 설치 — $msg');
  }

  Future<Duration?> _uptime() async {
    try {
      final ms = await _channel.invokeMethod<int>('uptimeMs');
      return ms == null ? null : Duration(milliseconds: ms);
    } catch (e) {
      debugPrint('AppUpdateService: uptime $e'); // 예전 앱이면 없음 → 자동 설치 안 함
      return null;
    }
  }

  Future<AppVersionInfo?> loadInstalled() async {
    if (!supported) return null;
    if (installed.value != null) return installed.value;
    try {
      final info = await _channel.invokeMapMethod<String, dynamic>('appInfo');
      final code = (info?['versionCode'] as num?)?.toInt();
      if (code == null || code <= 0) return null;
      final v = AppVersionInfo(code, (info?['versionName'] as String?) ?? '');
      installed.value = v;
      return v;
    } catch (e) {
      debugPrint('AppUpdateService: appInfo $e');
      return null;
    }
  }

  /// 새 버전 확인 — 서버에서 version.json을 받았으면 true (새 버전이 있든 없든)
  Future<bool> check() async {
    if (!supported) return false;
    try {
      final v = await loadInstalled();
      final res = await http
          .get(appVersionUrl(home), headers: const {'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return false;
      final release = parseAppRelease(res.body, home);
      available.value = shouldOfferUpdate(release, v?.code) ? release : null;
      return true;
    } catch (e) {
      debugPrint('AppUpdateService: 확인 $e'); // 못 보면 1시간 뒤 다시
      return false;
    }
  }

  /// 받아서 안드로이드 설치 화면을 띄움. 결과 문구(직원용, 한국어)
  Future<String> install() async {
    final r = available.value;
    if (r == null) return '설치할 새 버전이 없어요.';
    try {
      final out = await _channel.invokeMethod<String>(
          'installUpdate', {'url': r.apkUrl.toString(), 'sha256': r.sha256});
      if (out == 'needPermission') {
        return "설정 화면에서 '이 출처 허용'(출처를 알 수 없는 앱)을 켠 뒤 돌아와서 [새 버전 설치]를 다시 눌러 주세요.";
      }
      return "안드로이드 설치 화면에서 '설치'(업데이트)를 눌러 주세요. 끝나면 고도리가 다시 켜져요.";
    } on PlatformException catch (e) {
      return '새 버전을 받지 못했어요. 잠시 후 다시 눌러 주세요. (${e.message ?? e.code})';
    } catch (_) {
      return '새 버전을 받지 못했어요. 잠시 후 다시 눌러 주세요.';
    }
  }

  @visibleForTesting
  void debugStop() {
    _timer?.cancel();
    _timer = null;
    _started = false;
  }
}

/// 160차: 태블릿이 막 켜졌는지 (켜진 지 20분 안 — 이때만 설치 화면을 저절로 띄움)
bool isJustBooted(Duration uptime) => uptime >= Duration.zero && uptime <= AppUpdateService.bootWindow;

class AppVersionInfo {
  final int code;
  final String name;
  const AppVersionInfo(this.code, this.name);
}

/// 관리자 웹 '태블릿 앱 버전' 표 — 방마다 깔린 버전 중 가장 새 것보다 낮은 방 (오래된 기록은 빼고 보지 않음)
List<int> outdatedRooms(Map<int, int> versionByRoom) {
  if (versionByRoom.isEmpty) return const [];
  final newest = versionByRoom.values.reduce((a, b) => a > b ? a : b);
  final rooms = [for (final e in versionByRoom.entries) if (e.value < newest) e.key]..sort();
  return rooms;
}

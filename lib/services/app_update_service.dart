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

  /// 이 기능을 쓰는 곳 — 안드로이드 앱만
  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// 깔린 버전 (모르면 null)
  final ValueNotifier<AppVersionInfo?> installed = ValueNotifier(null);

  /// 새 버전이 있으면 그 정보 (없으면 null)
  final ValueNotifier<AppRelease?> available = ValueNotifier(null);

  Timer? _timer;
  bool _started = false;

  /// main.dart에서 앱이 켜질 때 한 번
  void start() {
    if (!supported || _started) return;
    _started = true;
    unawaited(check());
    _timer = Timer.periodic(_checkEvery, (_) => check());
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

  Future<void> check() async {
    if (!supported) return;
    try {
      final v = await loadInstalled();
      final res = await http
          .get(appVersionUrl(home), headers: const {'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return;
      final release = parseAppRelease(res.body, home);
      available.value = shouldOfferUpdate(release, v?.code) ? release : null;
    } catch (e) {
      debugPrint('AppUpdateService: 확인 $e'); // 못 보면 1시간 뒤 다시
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

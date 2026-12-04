import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import 'package:boardpad/shell/shell_messages.dart';
import 'package:boardpad/widgets/pad_idle_home.dart';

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
///
/// 240차 자동 업데이트(매장 설정 '태블릿 자동 업데이트', 기본 꺼짐 — 사장님이 켬): 새 버전을 찾으면 APK를 미리 받아 두고(prefetchUpdate),
/// 1분마다 PadIdleHome.updateWindowOpen()을 물어 손님이 없는 빈 시간이면 안드로이드 설치 화면을 띄움(30분에 한 번까지).
/// 안드로이드 11 태블릿이라 '설치'는 직원이 한 번 눌러야 함. 1분 안에 아무도 안 누르면 고도리를 다시 앞으로(bringToFront).
/// 이 자동 창은 '이 출처 허용' 설정 화면을 열지 않음(손님 화면에 설정이 뜨지 않게) — 허용 전이면 버튼으로만.
///
/// 244차: 고도리 재고 앱(lib/main_stock.dart, 휴대폰)도 같이 씀 — start(stockApp: true).
///   /app/stock-version.json(재고 앱 bat 1번이 만들고 배포.bat이 올림)을 보고, 홈 화면 [업데이트 설치] 칸으로만 설치.
///   휴대폰이라 켤 때 자동 설치 화면·빈 시간 자동 창·미리 받기(모바일 데이터 45MB)는 안 함.
class AppUpdateService {
  AppUpdateService._();
  static final AppUpdateService instance = AppUpdateService._();

  /// 손님 패드 사이트 (version.json·APK가 있는 곳). 시험 주소: --dart-define=GODORI_PAD_URL=https://…
  static final Uri home =
      Uri.parse(const String.fromEnvironment('GODORI_PAD_URL', defaultValue: 'https://godori-table.web.app/'));
  static const _channel = MethodChannel('kr.godori.pad/device'); // MainActivity.kt
  static const _checkEvery = Duration(hours: 1);
  static const bootWindow = Duration(minutes: 20);
  static const autoEvery = Duration(minutes: 1); // 240차
  static const autoRetry = Duration(minutes: 30); // 240차: 자동 창은 30분에 한 번까지
  static const autoBackAfter = Duration(minutes: 1); // 240차: 아무도 안 누르면 고도리로 돌아옴

  /// 이 기능을 쓰는 곳 — 안드로이드 앱만
  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// 깔린 버전 (모르면 null)
  final ValueNotifier<AppVersionInfo?> installed = ValueNotifier(null);

  /// 새 버전이 있으면 그 정보 (없으면 null)
  final ValueNotifier<AppRelease?> available = ValueNotifier(null);

  /// 238차: 설치 진행 문구 (받는 중·허용 안내·설치 안내·실패) — 화면들이 같이 보여 줌
  final ValueNotifier<String?> status = ValueNotifier(null);

  /// 238차: 받는 중이면 true (버튼을 두 번 못 누르게)
  final ValueNotifier<bool> busy = ValueNotifier(false);

  Timer? _timer;
  bool _started = false;
  bool _bootTried = false;
  bool _waitingPermission = false; // 238차: '이 출처 허용' 화면으로 보낸 뒤 돌아오기를 기다림
  _ResumeHook? _hook;
  Timer? _autoTimer; // 240차
  Timer? _backTimer; // 240차
  DateTime? _autoAt; // 240차: 마지막으로 자동 창을 띄운 때
  String? _prefetched; // 240차: 미리 받아 둔 APK의 sha256
  bool _launched = false; // 240차: 마지막 _install이 설치 화면까지 띄웠는지

  /// 244차: 재고 앱이면 true (stock-version.json · 버튼으로만 설치)
  bool stockApp = false;

  /// 244차: 화면에 보이는 앱 이름 ('고도리 앱' / '고도리 재고 앱')
  String get appName => stockApp ? '고도리 재고 앱' : '고도리 앱';

  /// 새 버전 정보 주소
  Uri get versionUrl => stockApp ? home.resolve('/app/stock-version.json') : appVersionUrl(home);

  /// main.dart에서 앱이 켜질 때 한 번 (244차: 재고 앱은 main_stock.dart에서 stockApp: true)
  void start({bool stockApp = false}) {
    if (!supported || _started) return;
    _started = true;
    this.stockApp = stockApp;
    unawaited(stockApp ? check() : _startChecks());
    _timer = Timer.periodic(_checkEvery, (_) => check());
    if (!stockApp) _autoTimer = Timer.periodic(autoEvery, (_) => unawaited(_autoTick()));
    // 238차: 앱이 다시 앞에 올 때(설정 화면에서 돌아옴·화면 다시 켜짐) — 허용을 켰으면 설치를 이어 가고, 새 버전도 확인
    _hook = _ResumeHook(_onResume);
    WidgetsBinding.instance.addObserver(_hook!);
  }

  Future<void> _onResume() async {
    if (_waitingPermission) {
      _waitingPermission = false;
      bool ok = false;
      try {
        ok = await _channel.invokeMethod<bool>('canInstall') ?? false;
      } catch (_) {} // 예전 앱이면 없음 → 직원이 다시 누름
      if (ok) {
        await install();
        return;
      }
      status.value = "아직 '이 출처 허용'이 꺼져 있어요. 켠 뒤 다시 [업데이트]를 눌러 주세요.";
    }
    unawaited(check());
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
          .get(versionUrl, headers: const {'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return false;
      final release = parseAppRelease(res.body, home);
      available.value = shouldOfferUpdate(release, v?.code) ? release : null;
      if (available.value != null && !stockApp) unawaited(_prefetch(available.value!)); // 240차 (244차: 재고 앱은 안 함)
      return true;
    } catch (e) {
      debugPrint('AppUpdateService: 확인 $e'); // 못 보면 1시간 뒤 다시
      return false;
    }
  }

  /// 240차: 새 버전 APK를 미리 받아 둠 (설치 창을 띄울 때 기다리지 않게). 실패해도 그만 — 설치할 때 다시 받음
  Future<void> _prefetch(AppRelease r) async {
    if (_prefetched == r.sha256 || busy.value) return;
    try {
      final ok = await _channel.invokeMethod<bool>('prefetchUpdate', {'url': r.apkUrl.toString(), 'sha256': r.sha256});
      if (ok == true) _prefetched = r.sha256;
    } catch (e) {
      debugPrint('AppUpdateService: 미리 받기 $e'); // 예전 앱이면 없음
    }
  }

  /// 240차: 1분마다 — 손님이 없는 빈 시간이면 설치 화면을 저절로 띄움
  Future<void> _autoTick() async {
    if (busy.value || available.value == null) return;
    final now = DateTime.now();
    if (_autoAt != null && now.difference(_autoAt!) < autoRetry) return;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    if (!PadIdleHome.updateWindowOpen(now)) return;
    _autoAt = now;
    final msg = await install(auto: true);
    debugPrint('AppUpdateService: 빈 시간 자동 설치 — $msg');
    if (!_launched) return;
    _backTimer?.cancel();
    _backTimer = Timer(autoBackAfter, () => unawaited(_backToFront()));
  }

  /// 240차: 설치 화면이 1분 넘게 그대로면 고도리를 다시 앞으로 (설치를 눌렀으면 그사이 고도리가 다시 켜져서 할 일 없음)
  Future<void> _backToFront() async {
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) return;
    try {
      await _channel.invokeMethod<bool>('bringToFront');
    } catch (e) {
      debugPrint('AppUpdateService: 앞으로 $e');
    }
  }

  /// 받아서 안드로이드 설치 화면을 띄움. 결과 문구(직원용, 한국어) — [status]에도 넣음
  /// [auto] 240차: 빈 시간 자동 창 — '이 출처 허용' 설정 화면은 열지 않음
  Future<String> install({bool auto = false}) async {
    if (busy.value) return status.value ?? '새 버전을 받는 중이에요…';
    final msg = await _install(auto);
    status.value = msg;
    return msg;
  }

  Future<String> _install(bool auto) async {
    _launched = false;
    // 238차: 누르기 바로 전에 한 번 더 확인 — 그사이 더 새 버전이 올라왔거나 version.json이 바뀌었으면 그걸로
    await check();
    final r = available.value;
    if (r == null) return '설치할 새 버전이 없어요. (이미 최신이에요)';
    busy.value = true;
    status.value = '새 버전을 받는 중이에요… (1~2분)';
    try {
      final out = await _channel.invokeMethod<String>(
          'installUpdate', {'url': r.apkUrl.toString(), 'sha256': r.sha256, 'auto': auto});
      if (out == 'needPermission' && auto) {
        return "새 버전이 있어요. 이 태블릿은 '이 출처 허용'이 꺼져 있어서 [업데이트]를 눌러 설치해 주세요.";
      }
      if (out == 'needPermission') {
        // 238차: 태블릿마다 처음 한 번 — 허용을 켜고 돌아오면 저절로 이어서 받음(_onResume)
        _waitingPermission = true;
        return "설정 화면에서 '이 출처 허용'(출처를 알 수 없는 앱)을 켜고 뒤로 가기로 돌아오면 바로 이어서 받아요.";
      }
      _launched = true;
      return "안드로이드 설치 화면에서 '설치'(업데이트)를 눌러 주세요. 끝나면 고도리가 다시 켜져요.";
    } on PlatformException catch (e) {
      return '새 버전을 받지 못했어요. 잠시 후 다시 눌러 주세요. (${e.message ?? e.code})';
    } catch (_) {
      return '새 버전을 받지 못했어요. 잠시 후 다시 눌러 주세요.';
    } finally {
      busy.value = false;
    }
  }

  @visibleForTesting
  void debugStop() {
    _timer?.cancel();
    _timer = null;
    _autoTimer?.cancel();
    _autoTimer = null;
    _backTimer?.cancel();
    _backTimer = null;
    _started = false;
    if (_hook != null) WidgetsBinding.instance.removeObserver(_hook!);
    _hook = null;
  }
}

/// 238차: 앱이 다시 앞에 올 때 알려 줌
class _ResumeHook with WidgetsBindingObserver {
  _ResumeHook(this.onResume);
  final Future<void> Function() onResume;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(onResume());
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

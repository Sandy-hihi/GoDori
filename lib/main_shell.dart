import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import 'shell/shell_messages.dart';

/// 150차: 매장 태블릿 앱(APK, kr.godori.pad) = 손님 패드 웹을 띄우는 껍데기
///
/// 손님 화면은 전부 웹(https://godori-table.web.app, lib/main.dart를 웹으로 빌드)이라
/// 화면·기능을 고치면 웹 배포만 하면 되고 태블릿 앱은 다시 안 깔아도 됨.
/// 이 앱이 맡는 것: 전체 화면, 화면 켜 두기(MainActivity.kt), 켜질 때 자동 실행(BootReceiver.kt — 웹이 값을 알려 줌),
/// 인터넷이 없을 때 다시 열기, 다른 사이트로 못 나가게 막기,
/// 152차: 켜질 때 새 버전 확인(/app/version.json) → 설치 창 → 받아서 안드로이드 설치 화면(AppUpdater.kt — 직원이 '설치' 한 번).
///
/// 만들기: 배포.bat 'A' (`flutter build apk --release -t lib/main_shell.dart --dart-define=GODORI_SHELL_VERSION=<pubspec 버전>`)
/// 시험 주소로 띄우기: --dart-define=GODORI_PAD_URL=https://…
const String kPadUrl = String.fromEnvironment('GODORI_PAD_URL', defaultValue: 'https://godori-table.web.app/');
const String kShellVersion = String.fromEnvironment('GODORI_SHELL_VERSION', defaultValue: 'dev');

const _device = MethodChannel('kr.godori.pad/device'); // MainActivity.kt DeviceSettings

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // 아래 상태 줄·내비게이션 줄 숨김 (가장자리에서 밀면 잠깐 나왔다가 다시 숨음)
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  runApp(const GodoriShellApp());
}

class GodoriShellApp extends StatelessWidget {
  const GodoriShellApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: '고도리',
        theme: ThemeData(fontFamily: 'Pretendard', fontFamilyFallback: const ['NotoSansSC', 'NotoSansJP'],  // 371차: 한자·가나는 앱에 넣은 Noto 글꼴로(없으면 웹이 구글에서 늦게 받아 와 처음에 □로 깨짐)
        colorSchemeSeed: const Color(0xFF2E3A8C)),
        home: const ShellScreen(),
      );
}

class ShellScreen extends StatefulWidget {
  const ShellScreen({super.key});

  @override
  State<ShellScreen> createState() => _ShellScreenState();
}

class _ShellScreenState extends State<ShellScreen> {
  static const _retryEvery = Duration(seconds: 15);

  final Uri _home = Uri.parse(kPadUrl);
  late final WebViewController _web;
  bool _loaded = false; // 첫 화면이 한 번이라도 떴는지
  bool _offline = false; // 첫 화면(또는 다시 열기)을 못 받음
  bool _errorThisLoad = false;
  Timer? _retry;

  // 152차: 앱 업데이트
  bool _updateChecked = false;
  AppRelease? _update; // 새 버전이 있으면
  bool _updateLater = false; // [나중에] — 다음에 앱을 켤 때 다시
  bool _updating = false;
  String? _updateMsg;

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.white)
      ..addJavaScriptChannel(kShellChannel, onMessageReceived: (m) => _onMessage(m.message))
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: (_) => _errorThisLoad = false,
        onPageFinished: (_) {
          if (_errorThisLoad || !mounted) return;
          _retry?.cancel();
          setState(() {
            _loaded = true;
            _offline = false;
          });
          if (!_updateChecked) {
            _updateChecked = true;
            _checkUpdate();
          }
        },
        onWebResourceError: (e) {
          // 사진 하나 못 받은 것(하위 요청)은 무시 — 웹 안의 '인터넷 끊김' 화면이 따로 있음
          if (e.isForMainFrame != true) return;
          _errorThisLoad = true;
          _showOffline();
        },
        onNavigationRequest: (r) {
          final u = Uri.tryParse(r.url);
          if (u != null && shellAllowsUrl(u, _home)) return NavigationDecision.navigate;
          debugPrint('GodoriShell: 막은 주소 ${r.url}');
          return NavigationDecision.prevent;
        },
      ));
    _start();
  }

  Future<void> _start() async {
    try {
      final ua = await _web.getUserAgent();
      await _web.setUserAgent('${ua ?? ''} $kShellUaPrefix$kShellVersion'.trim());
    } catch (e) {
      debugPrint('GodoriShell: User-Agent $e');
    }
    final p = _web.platform;
    if (p is AndroidWebViewController) {
      // 룰 영상 앞 매장 인트로·알림 소리가 손님이 누르지 않아도 재생되게
      await p.setMediaPlaybackRequiresUserGesture(false);
    }
    await _web.loadRequest(_home);
  }

  void _showOffline() {
    if (!mounted) return;
    setState(() => _offline = true);
    _retry?.cancel();
    _retry = Timer.periodic(_retryEvery, (_) => _reload());
  }

  void _reload() {
    _web.loadRequest(_home);
  }

  /// 152차: 켜질 때 한 번 — 새 버전이면 아래에 설치 창 (손님 패드가 뜬 뒤라 화면을 가리지 않게 작게)
  Future<void> _checkUpdate() async {
    try {
      final info = await _device.invokeMapMethod<String, dynamic>('appInfo');
      final installed = (info?['versionCode'] as num?)?.toInt();
      final res = await http
          .get(appVersionUrl(_home), headers: const {'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return;
      final release = parseAppRelease(res.body, _home);
      if (!mounted || !shouldOfferUpdate(release, installed)) return;
      setState(() => _update = release);
    } catch (e) {
      debugPrint('GodoriShell: 업데이트 확인 $e'); // 못 보면 다음에 켤 때 다시
    }
  }

  Future<void> _installUpdate() async {
    final r = _update;
    if (r == null || _updating) return;
    setState(() {
      _updating = true;
      _updateMsg = '새 버전을 받는 중이에요… / Downloading…';
    });
    String msg;
    try {
      final out = await _device.invokeMethod<String>('installUpdate', {'url': r.apkUrl.toString(), 'sha256': r.sha256});
      msg = out == 'needPermission'
          ? "설정 화면에서 '이 출처 허용'을 켠 뒤 돌아와서 [지금 설치]를 다시 눌러 주세요."
          : "설치 화면에서 '설치'를 눌러 주세요. / Tap 'Install'.";
    } on PlatformException catch (e) {
      msg = '업데이트를 받지 못했어요. 잠시 후 다시 눌러 주세요. (${e.message ?? e.code})';
    } catch (e) {
      msg = '업데이트를 받지 못했어요. 잠시 후 다시 눌러 주세요.';
    }
    if (!mounted) return;
    setState(() {
      _updating = false;
      _updateMsg = msg;
    });
  }

  Future<void> _onMessage(String raw) async {
    final cmd = parseShellMessage(raw);
    switch (cmd) {
      case ShellSetAutoLaunch(:final on):
        try {
          await _device.invokeMethod<void>('setAutoLaunch', {'on': on});
        } catch (e) {
          debugPrint('GodoriShell: setAutoLaunch $e');
        }
      case null:
        debugPrint('GodoriShell: 모르는 메시지 $raw');
    }
  }

  @override
  void dispose() {
    _retry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false, // 뒤로 가기로 앱이 닫히지 않게 (나가기는 손님 화면의 5초 누르기 → 로그인 화면)
      child: Scaffold(
        backgroundColor: Colors.white,
        body: Stack(
          children: [
            Positioned.fill(child: WebViewWidget(controller: _web)),
            if (_offline)
              Positioned.fill(child: _OfflineView(onRetry: _reload))
            else if (!_loaded)
              const Positioned.fill(child: _LoadingView()),
            if (_loaded && !_offline && _update != null && !_updateLater)
              Positioned(
                left: 0,
                right: 0,
                bottom: 24,
                child: Center(
                  child: _UpdateCard(
                    release: _update!,
                    busy: _updating,
                    message: _updateMsg,
                    onInstall: _installUpdate,
                    onLater: () => setState(() => _updateLater = true),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 152차: 새 버전 설치 창 — 켜질 때만(매일 아침 태블릿이 켜질 때 직원이 봄). 손님이 [나중에]를 눌러도 다음에 다시 나옴
class _UpdateCard extends StatelessWidget {
  final AppRelease release;
  final bool busy;
  final String? message;
  final VoidCallback onInstall;
  final VoidCallback onLater;
  const _UpdateCard({
    required this.release,
    required this.busy,
    required this.message,
    required this.onInstall,
    required this.onLater,
  });

  @override
  Widget build(BuildContext context) {
    final mb = release.size > 0 ? ' · ${(release.size / 1048576).toStringAsFixed(0)}MB' : '';
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: Material(
        elevation: 8,
        borderRadius: BorderRadius.circular(16),
        color: Colors.white,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Icon(Icons.system_update, color: Color(0xFF2E3A8C)),
              const SizedBox(width: 10),
              Expanded(
                child: Text('고도리 앱 새 버전 ${release.versionName}$mb',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              ),
            ]),
            const SizedBox(height: 4),
            const Text('직원용 · For staff — A new version of the app is available.',
                style: TextStyle(fontSize: 13, color: Colors.black54)),
            if (release.notes.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(release.notes, style: const TextStyle(fontSize: 15)),
            ],
            if (message != null) ...[
              const SizedBox(height: 10),
              Text(message!, style: const TextStyle(fontSize: 15, color: Color(0xFF2E3A8C))),
            ],
            const SizedBox(height: 12),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              TextButton(onPressed: busy ? null : onLater, child: const Text('나중에 · Later', style: TextStyle(fontSize: 16))),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: busy ? null : onInstall,
                icon: busy
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.download),
                label: const Text('지금 설치 · Install', style: TextStyle(fontSize: 16)),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

/// 처음 여는 동안 (손님 패드 웹이 뜨기 전 — 웹의 번역을 아직 못 쓰므로 한국어·영어 같이)
class _LoadingView extends StatelessWidget {
  const _LoadingView();

  @override
  Widget build(BuildContext context) => const ColoredBox(
        color: Colors.white,
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            CircularProgressIndicator(),
            SizedBox(height: 20),
            Text('고도리를 여는 중이에요…', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            SizedBox(height: 4),
            Text('Loading…', style: TextStyle(fontSize: 16, color: Colors.black54)),
          ]),
        ),
      );
}

/// 첫 화면을 못 받았을 때 (매장 와이파이가 늦게 붙는 아침 등) — 15초마다 저절로 다시 열기
class _OfflineView extends StatelessWidget {
  final VoidCallback onRetry;
  const _OfflineView({required this.onRetry});

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: Colors.white,
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.wifi_off_rounded, size: 72, color: Colors.black45),
            const SizedBox(height: 20),
            const Text('인터넷에 연결되지 않았어요', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            const Text('No internet connection', style: TextStyle(fontSize: 16, color: Colors.black54)),
            const SizedBox(height: 14),
            const Text('연결되면 자동으로 다시 열려요. 계속 안 되면 직원에게 알려 주세요.',
                textAlign: TextAlign.center, style: TextStyle(fontSize: 16)),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('다시 시도 · Retry', style: TextStyle(fontSize: 18)),
              style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16)),
            ),
          ]),
        ),
      );
}

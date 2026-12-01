import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:boardpad/l10n/guest_language.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';

import 'firebase_options.dart';
import 'screens/dashboard_screen.dart';
import 'screens/login_screen.dart';
import 'services/admin_session.dart';
import 'services/app_update_service.dart';
import 'widgets/order_ready_overlay.dart';
import 'widgets/pad_notice_overlay.dart';
import 'widgets/pad_idle_home.dart';
import 'widgets/pad_device_sync.dart';
import 'widgets/pad_session_guard.dart';
import 'widgets/network_error_view.dart';
import 'widgets/pad_shell.dart';
import 'widgets/home/home_theme.dart' show kGuestTextScale;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  await GuestLanguage.instance.load();
  _padAppSetup();
  runApp(const GodoriApp());
}

/// 158차: 매장 태블릿을 웹 껍데기 대신 이 패드 앱(안드로이드)으로 씀 — 웹 껍데기(main_shell.dart)가 하던 일
///  · 아래 상태 줄·내비게이션 줄 숨김(가장자리에서 밀면 잠깐 나왔다가 다시 숨음). 룰 영상 전체 화면을 닫으면
///    줄이 다시 보이게 돌려놓으므로(rule_video_player.dart) 줄이 보이게 되면 1초 뒤 다시 숨김
///  · 뒤로 가기로 앱이 닫히지 않게 — MainActivity.kt popSystemNavigator
///  · 새 버전 확인(직원 메뉴에서만 설치) — AppUpdateService
void _padAppSetup() {
  if (!AppUpdateService.supported) return;
  const mode = SystemUiMode.immersiveSticky;
  SystemChrome.setEnabledSystemUIMode(mode);
  SystemChrome.setSystemUIChangeCallback((visible) async {
    if (!visible) return;
    await Future<void>.delayed(const Duration(seconds: 1));
    SystemChrome.setEnabledSystemUIMode(mode);
  });
  AppUpdateService.instance.start();
}

/// 159차: 손님 패드 글자 배율 (Pretendard 기준 크기 × 1.1). 더 키우거나 줄이려면 이 값만 바꾸면 됨
// 196차: 값은 home_theme.dart kGuestTextScale — 관리자 웹 홈 꾸미기 미리보기도 같은 배율로 그려 글자 줄바꿈이 패드와 같게
const double guestTextScale = kGuestTextScale;

class GodoriApp extends StatelessWidget {
  const GodoriApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: GuestLanguage.instance,
      builder: (context, _) => MaterialApp(
      navigatorKey: PadShell.navigatorKey, // 82차: 방 결제 끝 → 홈으로 (order_ready_overlay.dart)
      locale: Locale(GuestLanguage.instance.code),
      supportedLocales: const [Locale('ko'), Locale('en'), Locale('zh'), Locale('ja')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      debugShowCheckedModeBanner: false,
      title: '고도리',
      theme: ThemeData(
        fontFamily: 'Pretendard',
        fontFamilyFallback: GuestLanguage.instance.fontFallback,
        scaffoldBackgroundColor: const Color(0xFF00B37E),
        // 손님 패드 기본 강조색(진행 표시·스위치·커서 등)을 메인 화면 주황으로
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFE2711D)),
        // 화면 전환은 모두 애니메이션 없이 바로 (왼쪽 메뉴로 이동할 때와 같게).
        // 로그인 → 홈, 일행과 함께 → 게임 목록 등 MaterialPageRoute로 여는 화면에 모두 적용
        pageTransitionsTheme: const PageTransitionsTheme(
          builders: {
            TargetPlatform.android: _NoAnimationTransitions(),
            TargetPlatform.iOS: _NoAnimationTransitions(),
            TargetPlatform.windows: _NoAnimationTransitions(),
            TargetPlatform.macOS: _NoAnimationTransitions(),
            TargetPlatform.linux: _NoAnimationTransitions(),
            TargetPlatform.fuchsia: _NoAnimationTransitions(),
          },
        ),
      ),
      // 카운터 수령 매장: 주문한 음식이 준비되면 어느 화면에서든 알림 (58차)
      builder: (context, child) =>
          // 120차: 비밀번호가 바뀌면 패드 강제 로그아웃 (PadSessionGuard)
          // 140차: 토스 연동 안 한 매장은 30분 동안 안 만지면 홈으로 (PadIdleHome)
          // 142차: 관리자 웹 '태블릿 자동 실행' 값을 태블릿(안드로이드 앱)에 저장 (PadDeviceSync)
          // 206차: 관리자가 보낸 팝업 공지 (PadNoticeOverlay — 주문 준비 완료 알림보다 아래 층)
          // 159차: 손님 패드 글자를 전체적으로 조금 크게 (1.1배 — 가독성). 관리자 대시보드(방 0)는 AdminOrderScreen이 원래 크기로 되돌림
          MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(guestTextScale)),
            child: GuestLocaleScope(child: PadSessionGuard(child: PadDeviceSync(child: PadIdleHome(child: PadNoticeOverlay(child: OrderReadyOverlay(child: child ?? const SizedBox.shrink())))))),
          ),
      home: const StartupScreen(),
    ));
  }
}

/// 화면 전환 효과 없음 (새 화면이 바로 보임)
class _NoAnimationTransitions extends PageTransitionsBuilder {
  const _NoAnimationTransitions();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}

/// 앱이 켜질 때: 저장된 로그인이 있고 '자동 로그인'이 켜져 있으면 바로 그 방 홈(또는 관리자 대시보드),
/// 아니면 로그인 화면 (47차)
class StartupScreen extends StatefulWidget {
  final Future<PadSession?> Function() restoreSession;
  const StartupScreen({super.key, this.restoreSession = AdminSession.restore});

  @override
  State<StartupScreen> createState() => _StartupScreenState();
}

class _StartupScreenState extends State<StartupScreen> {
  String? _restoreError;
  bool _restoreNetwork = true; // 143차: 인터넷 문제(SessionRestoreException·AdminNetworkException)인지
  @override
  void initState() {
    super.initState();
    _decide();
  }

  Future<void> _decide() async {
    // 143차: 다시 시도하는 동안에도 오류 화면을 그대로 둠(버튼만 흐리게) — 성공하면 다음 화면으로 넘어감
    PadSession? session;
    try {
      session = await widget.restoreSession();
    } on AdminLoginException catch (e) {
      if (mounted) {
        setState(() {
          _restoreError = e.message;
          _restoreNetwork = e is SessionRestoreException || e is AdminNetworkException;
        });
      }
      return;
    }
    final prefs = await AdminSession.loadPrefs();
    if (!mounted) return;
    Widget next;
    if (session != null && prefs.autoLogin && !session.isAdmin) {
      next = DashboardScreen(roomNumber: session.room);
    } else if (session != null && prefs.autoLogin && session.isAdmin) {
      next = const LoginScreen(openAdmin: true);
    } else {
      // 자동 로그인을 끈 채 남아 있던 로그인은 정리 (다음 사람이 비밀번호 없이 들어가지 않게)
      if (session != null) await AdminSession.signOut();
      next = const LoginScreen();
    }
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        settings: next is DashboardScreen
            ? const RouteSettings(name: PadShell.homeRouteName)
            : null,
        builder: (_) => next,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final error = _restoreError;
    if (error == null) {
      return const Scaffold(
        backgroundColor: Color(0xFF1E2B3C),
        body: Center(child: CircularProgressIndicator(color: Colors.white)),
      );
    }
    // 143차: 인터넷이 끊겼을 때 화면 — 손님 패드 색으로 예쁘게 + 15초마다 저절로 다시 시도
    return Scaffold(
      body: NetworkErrorView(
        message: error,
        network: _restoreNetwork,
        onRetry: _decide,
      ),
    );
  }
}

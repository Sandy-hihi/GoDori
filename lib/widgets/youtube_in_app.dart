import 'dart:async';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import 'package:boardpad/l10n/guest_language.dart';
import 'package:boardpad/widgets/home/home_theme.dart';
import 'package:boardpad/widgets/pad_idle_home.dart';

/// 191차: 유튜브를 패드 앱 안에서 (안드로이드 앱만 — 웹 패드는 예전처럼 새 탭)
/// 룰 영상이 없는 게임은 유튜브 검색 결과('<게임> 설명 영상')를 띄우고 손님이 영상을 골라 앱 안에서 봄.
/// 관리자가 넣은 유튜브 링크(videoUrl)도 여기서 엶.
/// - 유튜브 주소만 열림(youtubeInAppAllows) — 로그인(accounts.google.com)·다른 사이트·intent://(유튜브 앱으로 넘기기)는 막음
/// - 영상 전체 화면 버튼: 안드로이드 WebView의 전체 화면 화면을 새 화면으로 띄움
/// - 보는 동안 30분 자동 홈 이동 대신 1시간 안 만지면 홈으로(PadIdleHome.holdLong, 242차)

/// 앱 안에서 열어도 되는 주소인지 (유튜브만)
bool youtubeInAppAllows(String url) {
  final u = Uri.tryParse(url);
  if (u == null) return false;
  if (u.scheme != 'https' && u.scheme != 'http') return false;
  final h = u.host.toLowerCase();
  return h == 'youtube.com' || h.endsWith('.youtube.com') || h == 'youtu.be';
}

/// 유튜브 검색 결과 주소 (모바일 사이트)
Uri youtubeMobileSearchUri(String query) => Uri.https('m.youtube.com', '/results', {'search_query': query});

class YoutubeInAppPage extends StatefulWidget {
  final String gameTitle;
  final Uri start;

  /// 있으면 위에 [유튜브 앱에서 보기] 버튼 (누르면 이 함수 — 유튜브 앱 검색)
  final Future<void> Function()? openInApp;

  const YoutubeInAppPage({super.key, required this.gameTitle, required this.start, this.openInApp});

  static Future<void> open(BuildContext context,
      {required String gameTitle, required Uri start, Future<void> Function()? openInApp}) {
    return Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => YoutubeInAppPage(gameTitle: gameTitle, start: start, openInApp: openInApp),
    ));
  }

  @override
  State<YoutubeInAppPage> createState() => _YoutubeInAppPageState();
}

class _YoutubeInAppPageState extends State<YoutubeInAppPage> {
  late final WebViewController _web;
  bool _loading = true;
  bool _error = false;
  bool _canBack = false;
  bool _fullOpen = false;

  @override
  void initState() {
    super.initState();
    PadIdleHome.holdLong(this); // 242차: 1시간 안 만지면 홈으로
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.white)
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: (_) {
          if (mounted && _error) setState(() => _error = false);
        },
        onPageFinished: (_) {
          if (mounted) setState(() => _loading = false);
          _updateBack();
        },
        onUrlChange: (_) => _updateBack(),
        onWebResourceError: (e) {
          if (e.isForMainFrame != true || !mounted) return;
          setState(() {
            _loading = false;
            _error = true;
          });
        },
        onNavigationRequest: (r) {
          if (youtubeInAppAllows(r.url)) return NavigationDecision.navigate;
          debugPrint('YoutubeInApp: 막은 주소 ${r.url}');
          return NavigationDecision.prevent;
        },
      ));
    unawaited(_start());
  }

  Future<void> _start() async {
    final p = _web.platform;
    if (p is AndroidWebViewController) {
      try {
        await p.setMediaPlaybackRequiresUserGesture(false);
        await p.setCustomWidgetCallbacks(
          onShowCustomWidget: (widget, onHidden) => _showFull(widget, onHidden),
          onHideCustomWidget: _hideFull,
        );
      } catch (e) {
        debugPrint('YoutubeInApp: $e');
      }
    }
    await _web.loadRequest(widget.start);
  }

  // 영상 전체 화면 — WebView가 준 화면을 검은 바탕 새 화면으로. 뒤로 가기로 닫으면 WebView에도 알림
  void _showFull(Widget view, void Function() onHidden) {
    if (!mounted || _fullOpen) return;
    _fullOpen = true;
    Navigator.of(context).push(PageRouteBuilder<void>(
      pageBuilder: (_, _, _) => ColoredBox(color: Colors.black, child: view),
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
    )).then((_) {
      if (_fullOpen) {
        _fullOpen = false;
        onHidden();
      }
    });
  }

  void _hideFull() {
    if (!_fullOpen || !mounted) return;
    _fullOpen = false;
    Navigator.of(context).pop();
  }

  Future<void> _updateBack() async {
    final can = await _web.canGoBack();
    if (mounted && can != _canBack) setState(() => _canBack = can);
  }

  void _retry() {
    setState(() {
      _error = false;
      _loading = true;
    });
    _web.loadRequest(widget.start);
  }

  @override
  void dispose() {
    PadIdleHome.release(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _topBar(),
            const Divider(height: 1, color: kLine),
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(child: WebViewWidget(controller: _web)),
                  if (_loading) const Positioned.fill(child: ColoredBox(color: Colors.white, child: _Searching())),
                  if (_error) Positioned.fill(child: _errorView()),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _topBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
      child: Row(
        children: [
          if (_canBack)
            IconButton(
              iconSize: 30,
              onPressed: () async {
                if (await _web.canGoBack()) await _web.goBack();
              },
              icon: const Icon(Icons.arrow_back_rounded, color: kInk),
            )
          else
            const SizedBox(width: 12),
          const Icon(Icons.smart_display_rounded, color: Color(0xFFE62117), size: 30),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const GuestText('유튜브 설명 영상',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: kInk)),
                if (widget.gameTitle.isNotEmpty)
                  Text(widget.gameTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, color: kMuted)),
              ],
            ),
          ),
          if (widget.openInApp != null) ...[
            OutlinedButton.icon(
              onPressed: () => widget.openInApp!(),
              style: OutlinedButton.styleFrom(
                foregroundColor: kInk,
                side: const BorderSide(color: kLine),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              icon: const Icon(Icons.open_in_new_rounded, size: 18),
              label: const GuestText('유튜브 앱에서 보기', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
            const SizedBox(width: 8),
          ],
          FilledButton.icon(
            onPressed: () => Navigator.of(context).pop(),
            style: FilledButton.styleFrom(
              backgroundColor: kInk,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            icon: const Icon(Icons.close_rounded, size: 20),
            label: const GuestText('닫기', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }

  Widget _errorView() {
    return ColoredBox(
      color: Colors.white,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.wifi_off_rounded, size: 48, color: kMuted),
            const SizedBox(height: 12),
            const GuestText('유튜브를 열지 못했어요. 인터넷 연결을 확인해 주세요.',
                textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: kBody)),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _retry,
              style: FilledButton.styleFrom(backgroundColor: kInk),
              child: const GuestText('다시 시도'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Searching extends StatelessWidget {
  const _Searching();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.smart_display_rounded, color: Color(0xFFE62117), size: 56),
          SizedBox(height: 16),
          SizedBox(width: 30, height: 30, child: CircularProgressIndicator(strokeWidth: 3, color: Color(0xFFE62117))),
          SizedBox(height: 18),
          GuestText('유튜브에서 찾는 중…', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: kInk)),
        ],
      ),
    );
  }
}

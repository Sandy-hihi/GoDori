import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'package:boardpad/l10n/guest_language.dart';
import 'package:boardpad/widgets/app_network_image.dart';
import 'package:boardpad/widgets/home/home_theme.dart';
import 'package:boardpad/widgets/pad_shell.dart';

/// 159차: 손님 패드 '룰북 보기' — 관리자 웹에서 룰북(PDF 또는 사진)을 올린 게임만 버튼이 보임.
///   games/{id}.rulebookPdfUrl (PDF, 159차) / rulebookImageUrl (사진, 예전부터)
/// - 태블릿 앱(안드로이드): 앱 안 전체 화면 창에서 PDF를 보여 줌 (구글 문서 뷰어를 WebView로)
/// - 크롬으로 연 손님 패드(웹): 새 탭에서 브라우저가 PDF를 바로 보여 줌
/// - 사진 룰북: 앱 안에서 손가락으로 확대해서 봄

String _clean(dynamic v) => (v ?? '').toString().trim();

String? rulebookPdfOf(Map<String, dynamic> game) {
  final u = _clean(game['rulebookPdfUrl']);
  return u.startsWith('http') ? u : null;
}

String? rulebookImageOf(Map<String, dynamic> game) {
  final u = _clean(game['rulebookImageUrl']);
  return u.startsWith('http') ? u : null;
}

bool hasRulebook(Map<String, dynamic> game) => rulebookPdfOf(game) != null || rulebookImageOf(game) != null;

Future<void> openRulebook(BuildContext context, Map<String, dynamic> game, String title) async {
  final pdf = rulebookPdfOf(game);
  final img = rulebookImageOf(game);
  if (pdf != null) {
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    if (android) {
      await showDialog<void>(
        context: context,
        barrierColor: Colors.black.withValues(alpha: 0.85),
        builder: (_) => _RulebookPdfDialog(title: title, url: pdf),
      );
      return;
    }
    try {
      final ok = await launchUrl(Uri.parse(pdf), webOnlyWindowName: '_blank');
      if (!ok && context.mounted) padSnack(context, '룰북을 열 수 없어요. 직원에게 알려 주세요.', error: true);
    } catch (_) {
      if (context.mounted) padSnack(context, '룰북을 열 수 없어요. 직원에게 알려 주세요.', error: true);
    }
    return;
  }
  if (img != null) {
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.9),
      builder: (ctx) => _FullScreenFrame(
        title: title,
        child: InteractiveViewer(
          maxScale: 5,
          child: Center(
            child: AppNetworkImage(
              imageUrl: img,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.high,
              errorWidget: (c, u, e) => const Icon(Icons.broken_image_outlined, size: 60, color: Colors.white54),
            ),
          ),
        ),
      ),
    );
  }
}

/// 위에 제목 + 닫기 버튼, 아래 내용 (거의 전체 화면)
class _FullScreenFrame extends StatelessWidget {
  final String title;
  final Widget child;
  const _FullScreenFrame({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF1F1B17),
      insetPadding: const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 10, 10, 10),
            child: Row(
              children: [
                const Icon(Icons.menu_book_rounded, color: Colors.white70),
                const SizedBox(width: 10),
                Expanded(
                  child: Text('$title · ${guestTr(context, '룰북')}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white)),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  iconSize: 30,
                  icon: const Icon(Icons.close, color: Colors.white),
                  tooltip: guestTr(context, '닫기'),
                ),
              ],
            ),
          ),
          Expanded(child: ColoredBox(color: Colors.white, child: child)),
        ],
      ),
    );
  }
}

class _RulebookPdfDialog extends StatefulWidget {
  final String title;
  final String url;
  const _RulebookPdfDialog({required this.title, required this.url});

  @override
  State<_RulebookPdfDialog> createState() => _RulebookPdfDialogState();
}

class _RulebookPdfDialogState extends State<_RulebookPdfDialog> {
  late final WebViewController _web;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    // 안드로이드 WebView는 PDF를 직접 못 그려서 구글 문서 뷰어로 (파일 주소는 누구나 볼 수 있는 Storage 주소)
    final viewer = Uri.https('docs.google.com', '/gview', {'embedded': 'true', 'url': widget.url});
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onPageFinished: (_) {
          if (mounted) setState(() => _loading = false);
        },
        onWebResourceError: (e) {
          if (e.isForMainFrame == true && mounted) setState(() => _failed = true);
        },
        // 뷰어 안에서 다른 사이트로 나가지 않게
        onNavigationRequest: (r) =>
            r.url.startsWith('https://docs.google.com/') ? NavigationDecision.navigate : NavigationDecision.prevent,
      ))
      ..loadRequest(viewer);
  }

  @override
  Widget build(BuildContext context) {
    return _FullScreenFrame(
      title: widget.title,
      child: Stack(
        children: [
          if (!_failed) Positioned.fill(child: WebViewWidget(controller: _web)),
          if (_loading && !_failed) const Center(child: CircularProgressIndicator(color: kOrange)),
          if (_failed)
            const Center(
              child: GuestText('룰북을 열 수 없어요. 직원에게 알려 주세요.',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: kInk)),
            ),
        ],
      ),
    );
  }
}

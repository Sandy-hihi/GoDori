import 'package:boardpad/l10n/guest_language.dart';
import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import 'package:boardpad/services/rule_video_service.dart';
import 'package:boardpad/widgets/home/home_theme.dart';
import 'package:boardpad/widgets/pad_shell.dart';
import 'package:boardpad/widgets/pad_idle_home.dart';
import 'package:boardpad/widgets/youtube_in_app.dart';

/// 룰 설명 영상 — 앞에 있는 것부터:
///  1) 매장에서 만든 영상 (Cloudflare R2, games.ruleVideo) → 서버에서 임시 주소를 받아 앱 안에서 재생.
///     720p 파일도 있으면: 버퍼링이 잦으면 같은 위치에서 720p로 바꿈 + 화질 버튼.
///     한 번 느려서 바꾼 패드는 며칠 동안 720p로 시작 (SharedPreferences)
///  2) 예전 방식 매장 영상 (ruleVideoUrl, Firebase Storage)
///  3) 유튜브 링크 (videoUrl) → 브라우저/유튜브 앱으로 엶
/// 다 없으면 안내.
///
/// 146차 매장 인트로: 1)번 영상이면 서버가 매장 인트로 주소(3~10초, 운영자 페이지에서 올림)를 같이 줌
///  → 인트로를 먼저 틀고, 그동안 룰 영상을 멈춘 채로 미리 열어 둠 → 인트로가 끝나는 순간 룰 영상 재생 (사이에 로딩 없음)
///  인트로가 안 열리면(6초) 바로 룰 영상. 인트로 중에는 재생 조작 버튼 없음(닫기만)
///
/// 157차 목차: 서버가 재생 주소와 같이 목차(chapters)를 주면 재생바에 구간 표시(끊긴 선) + 지금 구간 이름(재생바 위)
///  + '목차' 버튼(펼치는 메뉴, 누르면 그 시간으로). 제목은 손님 언어로 (서버가 저장할 때 번역해 둔 tr, 없으면 한국어)
///
/// 188차 외국어 자막: 서버가 재생 주소와 같이 자막 주소(en·zh·ja)를 주면 [자막] 버튼. 손님 언어가 영어·중국어·일본어면 자동으로 켬,
///  한국어 손님은 꺼진 채로 시작(버튼으로 고름). 영상에 박힌 한국어 자막 바(엔진 ui.css .sub — 1280×720 기준 가운데 (640, 650),
///  높이 60, 글자 29px)와 같은 자리·같은 모양의 어두운 띠로 덮고 그 위에 번역을 씀 — 띠 폭은 한국어 폭(VTT 식별자 ko=) 이상, 두 줄까지
///  인트로는 목차 시간에 안 들어감 (룰 영상 자체 시간 기준)
/// 166차 목차 옆 패널: 전체화면이 아닐 때 [목차] 버튼·구간 이름을 누르면 영상 오른쪽에 목차 목록(한 줄 72px, 손가락용)
///  — 처음엔 접혀 있음(사용자 결정), 지금 구간 주황 + 자동 스크롤, [〉]로 접기. 전체화면에선 예전처럼 펼치는 메뉴
///
/// 웹(크롬에서 패드 시험)에서는 영상이 HTML <video> 요소라서 그 위의 버튼·탭이 영상에 먹힘
/// → 조작 영역을 PointerInterceptor로 감쌈 (안드로이드 앱에서는 아무 일도 안 함)

String _clean(dynamic v) => (v ?? '').toString().trim();

/// 게임 문서 ID (게임 목록 화면이 '_docId'로 넣어 줌)
String? gameIdOf(Map<String, dynamic> game) {
  final id = _clean(game['_docId']).isNotEmpty ? _clean(game['_docId']) : _clean(game['id']);
  return id.isEmpty ? null : id;
}

/// R2 영상이 있고 재생할 수 있는지 (문서 ID가 있어야 서버에 주소를 물어볼 수 있음)
bool _hasR2(Map<String, dynamic> game) => gameIdOf(game) != null && RuleVideoService.hasVideo(game);

/// 예전 방식 매장 영상 주소 (없으면 null)
String? ownRuleVideoOf(Map<String, dynamic> game) {
  final u = _clean(game['ruleVideoUrl']);
  return u.startsWith('http') ? u : null;
}

/// 유튜브 등 링크 (없으면 null)
String? youtubeLinkOf(Map<String, dynamic> game) {
  final u = _clean(game['videoUrl']);
  if (u.isEmpty) return null;
  return u.startsWith('http') ? u : 'https://$u';
}

/// 매장에서 만든 영상(앱 안 재생)이 있는지
bool hasStoreRuleVideo(Map<String, dynamic> game) => _hasR2(game) || ownRuleVideoOf(game) != null;

bool hasRuleVideo(Map<String, dynamic> game) => hasStoreRuleVideo(game) || youtubeLinkOf(game) != null;

Future<void> _openLink(BuildContext context, String url) async {
  try {
    final ok = await launchUrl(Uri.parse(url));
    if (!ok && context.mounted) padSnack(context, '영상을 열 수 없어요. 직원에게 알려 주세요.', error: true);
  } catch (_) {
    if (context.mounted) padSnack(context, '영상을 열 수 없어요. 직원에게 알려 주세요.', error: true);
  }
}

/// 게임의 룰 영상 열기
Future<void> openRuleVideo(BuildContext context, Map<String, dynamic> game) async {
  final yt = youtubeLinkOf(game);
  final r2 = _hasR2(game);
  final own = ownRuleVideoOf(game);
  if (r2 || own != null) {
    await showDialog(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.85),
      builder: (_) => RuleVideoDialog(
        title: _clean(game['title']),
        gameId: r2 ? gameIdOf(game) : null,
        videoUrl: r2 ? null : own,
        fallbackLink: yt,
      ),
    );
    return;
  }
  // 191차: 태블릿(안드로이드 앱)은 유튜브를 앱 안에서 (youtube_in_app.dart) — 웹 패드는 예전처럼 새 탭
  final inApp = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  final title = _clean(game['title']);
  if (yt != null) {
    final u = Uri.tryParse(yt);
    if (inApp && u != null && youtubeInAppAllows(yt)) {
      await YoutubeInAppPage.open(context, gameTitle: title, start: u);
      return;
    }
    await _openLink(context, yt);
    return;
  }
  // 159차: 영상이 준비 안 된 게임은 유튜브에서 '<게임 이름> 설명 영상'을 검색해서 엶
  // 172차: 태블릿(안드로이드 앱)은 유튜브 앱의 검색으로 바로 — 검색 주소로 열면 유튜브 앱이 첫 화면만 켰음
  // 191차: 태블릿은 앱 안 검색 화면(손님이 골라서 앱 안에서 재생), 위 [유튜브 앱에서 보기]로 예전처럼 유튜브 앱도 가능
  final search = youtubeSearchUrlOf(game);
  if (search != null) {
    final query = youtubeSearchQueryOf(game)!;
    if (inApp) {
      await YoutubeInAppPage.open(
        context,
        gameTitle: title,
        start: youtubeMobileSearchUri(query),
        openInApp: () async {
          if (!context.mounted) return;
          if (!await _youtubeAppSearchWithLoading(context, query) && context.mounted) {
            await _openLink(context, search);
          }
        },
      );
      return;
    }
    if (await _youtubeAppSearchWithLoading(context, query)) return;
    if (!context.mounted) return;
    await _openLink(context, search);
    return;
  }
  padSnack(context, '등록된 룰 영상이 없어요. 직원에게 설명을 요청해 주세요.');
}

/// 159차: 유튜브 검색어 — 매장에 적힌 한국어 이름 + ' 설명 영상' (이름이 없으면 null)
String? youtubeSearchQueryOf(Map<String, dynamic> game) {
  final name = _clean(game['title']);
  return name.isEmpty ? null : '$name 설명 영상';
}

/// 159차: 유튜브 검색 주소 (웹 패드·유튜브 앱이 없을 때 브라우저로)
String? youtubeSearchUrlOf(Map<String, dynamic> game) {
  final q = youtubeSearchQueryOf(game);
  return q == null ? null : Uri.https('www.youtube.com', '/results', {'search_query': q}).toString();
}

/// 172차: 안드로이드 앱이면 유튜브 앱 검색 화면을 바로 엶 (MainActivity.kt "youtubeSearch"). 못 열면 false
Future<bool> _youtubeAppSearch(String query) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
  try {
    return await const MethodChannel('kr.godori.pad/device').invokeMethod<bool>('youtubeSearch', {'query': query}) ?? false;
  } catch (_) {
    return false; // 예전 앱(채널 없음) 등 → 검색 주소로
  }
}

/// 191차: 유튜브 앱이 뜰 때까지 패드에 '유튜브에서 찾는 중…' 창을 띄움
/// (앱이 뒤로 가면 = 유튜브가 앞에 뜨면 닫힘, 8초가 넘어도 닫힘). 유튜브 앱을 못 열면 창을 닫고 false
Future<bool> _youtubeAppSearchWithLoading(BuildContext context, String query) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
  final nav = Navigator.of(context, rootNavigator: true);
  var showing = true;
  unawaited(showDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.black54,
    builder: (_) => const _YoutubeLoading(),
  ).then((_) => showing = false));
  final ok = await _youtubeAppSearch(query);
  if (!ok && showing) nav.pop();
  return ok;
}

class _YoutubeLoading extends StatefulWidget {
  const _YoutubeLoading();

  @override
  State<_YoutubeLoading> createState() => _YoutubeLoadingState();
}

class _YoutubeLoadingState extends State<_YoutubeLoading> {
  late final AppLifecycleListener _life;
  Timer? _timeout;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onHide: _close, onPause: _close);
    _timeout = Timer(const Duration(seconds: 8), _close);
  }

  void _close() {
    if (_closed || !mounted) return;
    _closed = true;
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _life.dispose();
    _timeout?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Center(
        child: Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(40, 32, 40, 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: const [
                Icon(Icons.smart_display_rounded, color: Color(0xFFE62117), size: 56),
                SizedBox(height: 16),
                SizedBox(width: 30, height: 30, child: CircularProgressIndicator(strokeWidth: 3, color: Color(0xFFE62117))),
                SizedBox(height: 18),
                GuestText('유튜브에서 찾는 중…', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: kInk)),
                SizedBox(height: 6),
                GuestText('유튜브 앱이 열릴 때까지 잠시만 기다려 주세요',
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: kMuted)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 매장 영상 재생 팝업 (가로 영상 기준)
/// gameId가 있으면 R2 영상(서버에서 주소 받기), 없으면 videoUrl을 그대로 재생
class RuleVideoDialog extends StatefulWidget {
  final String title;
  final String? gameId;
  final String? videoUrl;
  final String? fallbackLink; // 재생이 안 될 때 열 유튜브 링크
  const RuleVideoDialog({super.key, required this.title, this.gameId, this.videoUrl, this.fallbackLink})
      : assert(gameId != null || videoUrl != null);

  @override
  State<RuleVideoDialog> createState() => _RuleVideoDialogState();
}

class _RuleVideoDialogState extends State<RuleVideoDialog> {
  // 느려서 720p로 바꾼 패드는 이 시각(밀리초)까지 720p로 시작
  static const String _prefLowUntil = 'ruleVideoLowUntil';
  static const Duration _rememberLow = Duration(days: 3);
  // 버퍼링 판단: 한 번에 4초 이상 멈추거나, 1분 안에 0.7초 이상 멈춤이 3번
  static const Duration _longStall = Duration(seconds: 4);
  static const Duration _shortStall = Duration(milliseconds: 700);
  static const int _stallsPerMinute = 3;

  VideoPlayerController? _c;
  Map<String, String> _urls = {}; // '1080' / '720' → 주소 (예전 방식은 'src')
  String _quality = '';
  bool _ready = false;
  bool _switching = false;
  bool _manualChoice = false; // 손님이 화질을 직접 고르면 자동으로 안 바꿈
  bool _refetched = false; // 주소가 만료돼 다시 받았는지 (한 번만)
  String? _error;
  bool _showControls = true;
  Timer? _hideTimer;
  bool _fullscreen = false; // 화면 꽉 채우기 (안드로이드는 위·아래 시스템 막대도 숨김)

  // 재생 속도 (배속 버튼 → 펼치는 메뉴에서 고름). 화질을 바꿔도 유지
  static const List<double> _speeds = [0.5, 1.0, 1.5, 2.0];
  double _speed = 1.0;
  bool _speedMenuOpen = false;

  // 두 번 톡톡: 왼쪽 절반 10초 뒤로, 오른쪽 절반 10초 앞으로 (유튜브처럼)
  Offset? _doubleTapAt;
  int? _seekFlashSide; // -1 왼쪽, 1 오른쪽 (잠깐 표시)
  int _seekFlashSeconds = 0; // 연달아 두 번 톡톡 하면 쌓여서 20초, 30초…
  Timer? _seekFlashTimer;

  // 버퍼링 감시
  DateTime? _stallStart;
  DateTime _graceUntil = DateTime(0); // 시작·이동 직후의 버퍼링은 세지 않음
  Duration _lastPos = Duration.zero;
  final List<DateTime> _stalls = [];
  Timer? _watchdog;

  String? _notice;
  Timer? _noticeTimer;

  // 146차: 매장 인트로 영상
  VideoPlayerController? _intro; // null인데 _introPlaying이면 인트로 여는 중
  bool _introPlaying = false;
  Completer<void>? _introDone;
  Timer? _introGuard; // 끝 알림이 안 와도 길이 + 4초 뒤엔 넘어감

  // 157차: 목차
  List<RuleVideoChapter> _chapters = const [];
  bool _chapterMenuOpen = false;
  // 166차: 영상 옆 목차 패널 (처음엔 접힘)
  bool _panelOpen = false;
  final ScrollController _panelScroll = ScrollController();
  int _panelIndex = -2; // 자동 스크롤을 한 목차 번호
  static const double _panelRowHeight = 72;

  // 188차: 외국어 자막
  Map<String, String> _subUrls = const {};
  String? _subLang; // null = 끔(영상의 한국어 자막만)
  List<SubtitleCue> _cues = const [];
  bool _subMenuOpen = false;
  int _subLoadSeq = 0;
  static const Map<String, String> _subNames = {'en': 'English', 'zh': '中文', 'ja': '日本語'};

  bool get _showPanel => _panelOpen && !_fullscreen && _chapters.isNotEmpty && _error == null && !_introPlaying && _ready;

  bool get _hasBoth => _urls.containsKey('1080') && _urls.containsKey('720');

  @override
  void initState() {
    super.initState();
    _start();
    _watchdog = Timer.periodic(const Duration(seconds: 1), (_) => _checkLongStall());
  }

  Future<void> _start() async {
    Future<void>? intro;
    try {
      if (widget.gameId != null) {
        final r = await RuleVideoService.playUrls(widget.gameId!);
        _urls = r.urls;
        _chapters = r.chapters;
        _subUrls = r.subtitles;
        final lang = GuestLanguage.instance.code;
        if (_subUrls.containsKey(lang)) _selectSubtitle(lang, quiet: true); // 188차: 외국어 손님은 자동으로 켬
        _quality = await _initialQuality();
        // 146차: 인트로를 먼저 틀기 시작 (기다리지 않음 — 그동안 아래에서 룰 영상을 미리 엶)
        if (r.introUrl != null && mounted) intro = _playIntro(r.introUrl!);
      } else {
        _urls = {'src': widget.videoUrl!};
        _quality = 'src';
      }
      final play = intro == null;
      try {
        await _open(_quality, Duration.zero, play: play);
      } catch (_) {
        // 1080p를 못 열면 720p로 (반대도)
        final other = _quality == '1080' ? '720' : (_quality == '720' ? '1080' : null);
        if (other == null || !_urls.containsKey(other)) rethrow;
        await _open(other, Duration.zero, play: play);
      }
      if (intro != null) {
        await intro; // 인트로가 끝나면 (또는 못 열었으면) 바로 룰 영상
        final c = _c;
        if (!mounted || c == null) return;
        _graceUntil = DateTime.now().add(const Duration(seconds: 3));
        await c.play();
        _scheduleHide();
      }
    } on RuleVideoException catch (e) {
      _endIntro();
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      _endIntro();
      if (mounted) setState(() => _error = '영상을 재생하지 못했어요.');
    }
  }

  /// 146차: 매장 인트로 재생. 인트로가 끝나거나 못 열면 완료되는 Future
  Future<void> _playIntro(String url) async {
    final done = Completer<void>();
    _introDone = done;
    setState(() => _introPlaying = true); // 여는 동안 룰 영상 대신 로딩 표시
    final c = VideoPlayerController.networkUrl(Uri.parse(url));
    try {
      await c.initialize().timeout(const Duration(seconds: 6));
    } catch (_) {
      c.dispose();
      _endIntro(); // 인트로가 안 열리면 건너뜀
      return done.future;
    }
    if (!mounted || done.isCompleted) {
      await c.dispose();
      return done.future;
    }
    c.addListener(() {
      if (_intro != c) return;
      final v = c.value;
      final d = v.duration;
      // 끝나기 0.1초 전에 넘김 (마지막 프레임에서 멈춘 화면이 보이지 않게)
      if (v.hasError || (d > Duration.zero && v.position >= d - const Duration(milliseconds: 100))) _endIntro();
    });
    setState(() => _intro = c);
    final d = c.value.duration;
    _introGuard = Timer((d > Duration.zero ? d : const Duration(seconds: 10)) + const Duration(seconds: 4), _endIntro);
    try {
      await c.play();
    } catch (_) {
      _endIntro();
    }
    return done.future;
  }

  void _endIntro() {
    _introGuard?.cancel();
    _introGuard = null;
    final c = _intro;
    final done = _introDone;
    _intro = null;
    _introDone = null;
    if (_introPlaying) {
      _introPlaying = false;
      if (mounted) setState(() {});
    }
    if (c != null) {
      c.pause();
      // 룰 영상으로 화면이 바뀐 뒤에 정리
      WidgetsBinding.instance.addPostFrameCallback((_) => c.dispose());
    }
    if (done != null && !done.isCompleted) done.complete();
  }

  Future<String> _initialQuality() async {
    if (!_urls.containsKey('1080')) return '720';
    if (!_urls.containsKey('720')) return '1080';
    try {
      final p = await SharedPreferences.getInstance();
      if ((p.getInt(_prefLowUntil) ?? 0) > DateTime.now().millisecondsSinceEpoch) return '720';
    } catch (_) {}
    return '1080';
  }

  Future<void> _rememberLowQuality(bool low) async {
    try {
      final p = await SharedPreferences.getInstance();
      if (low) {
        await p.setInt(_prefLowUntil, DateTime.now().add(_rememberLow).millisecondsSinceEpoch);
      } else {
        await p.remove(_prefLowUntil);
      }
    } catch (_) {}
  }

  /// 영상 열기 (화질 바꿀 때는 같은 위치에서)
  Future<void> _open(String q, Duration at, {required bool play}) async {
    final c = VideoPlayerController.networkUrl(Uri.parse(_urls[q]!));
    try {
      await c.initialize();
      if (at > Duration.zero) await c.seekTo(at);
      if (_speed != 1.0) await c.setPlaybackSpeed(_speed);
    } catch (_) {
      await c.dispose();
      rethrow;
    }
    if (!mounted) {
      await c.dispose();
      return;
    }
    final old = _c;
    old?.removeListener(_onTick);
    c.addListener(_onTick);
    _graceUntil = DateTime.now().add(const Duration(seconds: 3));
    _stallStart = null;
    _lastPos = at;
    setState(() {
      _c = c;
      _quality = q;
      _ready = true;
      _error = null;
    });
    // 새 영상으로 화면이 바뀐 뒤에 예전 컨트롤러 정리
    if (old != null) WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    if (play) {
      await c.play();
      _scheduleHide();
    }
  }

  void _onTick() {
    final c = _c;
    if (!mounted || c == null) return;
    final v = c.value;
    if (v.hasError && _error == null && !_switching) {
      _recover();
      return;
    }
    _trackStall(v);
    // 140차: 영상이 재생되는 동안엔 30분 자동 홈으로 가지 않음
    if (v.isPlaying) {
      PadIdleHome.hold(this);
    } else {
      PadIdleHome.release(this);
    }
    setState(() {}); // 재생 시간·버튼 갱신
  }

  // 재생 중 오류: 임시 주소가 만료됐을 수 있어서 한 번만 주소를 다시 받아 같은 위치에서 이어 틂
  Future<void> _recover() async {
    final c = _c;
    if (widget.gameId == null || _refetched || c == null) {
      setState(() => _error = '영상을 재생하지 못했어요.');
      return;
    }
    _refetched = true;
    final pos = c.value.position;
    setState(() => _switching = true);
    try {
      _urls = (await RuleVideoService.playUrls(widget.gameId!, countPlay: false)).urls;
      if (!_urls.containsKey(_quality)) _quality = _urls.keys.first;
      await _open(_quality, pos, play: true);
    } catch (_) {
      if (mounted) setState(() => _error = '영상을 재생하지 못했어요.');
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  void _trackStall(VideoPlayerValue v) {
    final now = DateTime.now();
    // 손님이 앞뒤로 옮기면(진행 막대 끌기 포함) 그 직후 버퍼링은 세지 않음
    if ((v.position - _lastPos).abs() > const Duration(seconds: 2)) {
      _graceUntil = now.add(const Duration(seconds: 3));
    }
    _lastPos = v.position;

    final stalled = v.isBuffering && v.isPlaying && !_switching && now.isAfter(_graceUntil);
    if (stalled) {
      _stallStart ??= now;
    } else if (_stallStart != null) {
      if (now.difference(_stallStart!) >= _shortStall) {
        _stalls.add(now);
        _stalls.removeWhere((t) => now.difference(t) > const Duration(minutes: 1));
        if (_stalls.length >= _stallsPerMinute) _autoLower();
      }
      _stallStart = null;
    }
  }

  // 멈춘 동안에는 영상 쪽 알림이 안 올 수 있어서 1초마다 따로 확인
  void _checkLongStall() {
    final s = _stallStart;
    if (s != null && DateTime.now().difference(s) >= _longStall) _autoLower();
  }

  void _autoLower() {
    if (_quality != '1080' || !_urls.containsKey('720') || _manualChoice || _switching) return;
    _stalls.clear();
    _stallStart = null;
    _rememberLowQuality(true);
    _switchQuality('720', notice: '인터넷이 느려서 720p로 바꿨어요');
  }

  Future<void> _switchQuality(String q, {String? notice}) async {
    final c = _c;
    if (c == null || _switching || q == _quality || !_urls.containsKey(q)) return;
    final pos = c.value.position;
    final wasPlaying = c.value.isPlaying;
    setState(() => _switching = true);
    await c.pause();
    try {
      await _open(q, pos, play: wasPlaying);
      _flash(notice ?? '${q}p로 바꿨어요');
    } catch (_) {
      _flash('화질을 바꾸지 못했어요');
      if (wasPlaying) await c.play();
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  void _onQualityTap() {
    final next = _quality == '1080' ? '720' : '1080';
    _manualChoice = true;
    _rememberLowQuality(next == '720');
    _switchQuality(next);
    _poke();
  }

  void _toggleSpeedMenu() {
    setState(() {
      _speedMenuOpen = !_speedMenuOpen;
      _chapterMenuOpen = false;
      _subMenuOpen = false;
    });
    _poke();
  }

  // ── 188차 외국어 자막 ──

  void _toggleSubMenu() {
    setState(() {
      _subMenuOpen = !_subMenuOpen;
      _speedMenuOpen = false;
      _chapterMenuOpen = false;
    });
    _poke();
  }

  /// lang == null 이면 끔. 자막 파일은 고를 때 받음(한 번 받은 언어는 다시 안 받음)
  final Map<String, List<SubtitleCue>> _cueCache = {};
  Future<void> _selectSubtitle(String? lang, {bool quiet = false}) async {
    final seq = ++_subLoadSeq;
    if (mounted) {
      setState(() {
        _subMenuOpen = false;
        _subLang = lang;
        _cues = lang == null ? const [] : (_cueCache[lang] ?? const []);
      });
    } else {
      _subLang = lang;
    }
    if (lang == null || _cueCache.containsKey(lang)) return;
    final url = _subUrls[lang];
    if (url == null) return;
    try {
      final cues = await RuleVideoService.loadSubtitles(url);
      _cueCache[lang] = cues;
      if (mounted && seq == _subLoadSeq) setState(() => _cues = cues);
    } catch (_) {
      if (!mounted || seq != _subLoadSeq) return;
      setState(() {
        _subLang = null;
        _cues = const [];
      });
      if (!quiet) _flash('자막을 불러오지 못했어요.');
    }
  }

  // ── 157차 목차 ──

  /// 지금 위치의 목차 번호 (첫 목차 전이면 -1)
  int _chapterIndex(Duration pos) {
    var i = -1;
    for (var k = 0; k < _chapters.length; k++) {
      if (_chapters[k].at <= pos + const Duration(milliseconds: 250)) i = k;
    }
    return i;
  }

  void _toggleChapterMenu() {
    setState(() {
      _speedMenuOpen = false;
      _subMenuOpen = false;
      if (_fullscreen) {
        _chapterMenuOpen = !_chapterMenuOpen; // 전체화면: 펼치는 메뉴
      } else {
        _panelOpen = !_panelOpen; // 166차: 영상 옆 패널
        _chapterMenuOpen = false;
        _panelIndex = -2; // 열면 지금 구간으로 스크롤
      }
    });
    _poke();
  }

  void _jumpToChapter(RuleVideoChapter ch) {
    final c = _c;
    if (c == null) return;
    _graceUntil = DateTime.now().add(const Duration(seconds: 3));
    c.seekTo(ch.at);
    if (!c.value.isPlaying) c.play();
    setState(() => _chapterMenuOpen = false);
    _poke();
  }

  void _setSpeed(double next) {
    final c = _c;
    if (c == null) return;
    setState(() {
      _speed = next;
      _speedMenuOpen = false;
    });
    c.setPlaybackSpeed(next);
    _flash('재생 속도 ${_speedText(next)}');
    _poke();
  }

  // 1.0 → "1", 1.5 → "1.5"
  static String _num(double s) => s == s.roundToDouble() ? s.toInt().toString() : s.toString();
  static String _speedText(double s) => s == 1.0 ? '보통(1배)' : '${_num(s)}배';

  void _onDoubleTap(double width) {
    final at = _doubleTapAt;
    if (at == null || width <= 0) return;
    final side = at.dx < width / 2 ? -1 : 1;
    _skip(10 * side, showControls: false);
    // 같은 쪽을 계속 두 번 톡톡 하면 초가 쌓여 보임
    _seekFlashSeconds = (_seekFlashSide == side ? _seekFlashSeconds : 0) + 10;
    _seekFlashTimer?.cancel();
    setState(() => _seekFlashSide = side);
    _seekFlashTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _seekFlashSide = null);
    });
  }

  void _toggleFullscreen() {
    final on = !_fullscreen;
    setState(() {
      _fullscreen = on;
      _chapterMenuOpen = false;
      _panelIndex = -2;
    });
    _setSystemBars(hidden: on);
    _poke();
  }

  static void _setSystemBars({required bool hidden}) {
    try {
      if (hidden) {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      } else {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: SystemUiOverlay.values);
      }
    } catch (_) {}
  }

  void _flash(String msg) {
    if (!mounted) return;
    _noticeTimer?.cancel();
    setState(() => _notice = msg);
    _noticeTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _notice = null);
    });
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      // 배속 메뉴를 펼쳐 둔 동안은 숨기지 않음
      if (mounted && !_speedMenuOpen && !_chapterMenuOpen && !_subMenuOpen && (_c?.value.isPlaying ?? false)) setState(() => _showControls = false);
    });
  }

  void _poke() {
    setState(() => _showControls = true);
    _scheduleHide();
  }

  void _togglePlay() {
    final c = _c;
    if (c == null) return;
    if (c.value.isPlaying) {
      c.pause();
      _hideTimer?.cancel();
      setState(() => _showControls = true);
    } else {
      // 끝까지 봤으면 처음부터
      if (c.value.position >= c.value.duration - const Duration(milliseconds: 300)) {
        c.seekTo(Duration.zero);
      }
      c.play();
      _scheduleHide();
    }
  }

  void _skip(int seconds, {bool showControls = true}) {
    final c = _c;
    if (c == null) return;
    final d = c.value.duration;
    var p = c.value.position + Duration(seconds: seconds);
    if (p < Duration.zero) p = Duration.zero;
    if (p > d) p = d;
    _graceUntil = DateTime.now().add(const Duration(seconds: 3));
    c.seekTo(p);
    if (showControls) _poke();
  }

  static String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _noticeTimer?.cancel();
    _watchdog?.cancel();
    _seekFlashTimer?.cancel();
    _introGuard?.cancel();
    _intro?.dispose();
    _intro = null;
    final introDone = _introDone;
    if (introDone != null && !introDone.isCompleted) introDone.complete();
    if (_fullscreen) _setSystemBars(hidden: false);
    _c?.removeListener(_onTick);
    _c?.dispose();
    _panelScroll.dispose();
    PadIdleHome.release(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 전체화면이면 제목 줄도 조작 버튼과 같이 숨김 (화면을 누르면 다시 나옴)
    final titleVisible = !_fullscreen || _showControls || !_ready || _error != null;
    return Dialog(
      backgroundColor: Colors.black,
      insetPadding: _fullscreen ? EdgeInsets.zero : const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(_fullscreen ? 0 : 20)),
      clipBehavior: Clip.antiAlias,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Stack(
        children: [
          Positioned.fill(child: _body()),
          // 위: 제목 + 닫기
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: AnimatedOpacity(
              opacity: titleVisible ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: IgnorePointer(
                ignoring: !titleVisible,
                child: PointerInterceptor(
                  child: Container(
                      padding: const EdgeInsets.fromLTRB(20, 10, 8, 24),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0xAA000000), Color(0x00000000)],
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.smart_display_rounded, color: kOrange),
                          const SizedBox(width: 8),
                          Expanded(
                            child: GuestText('${widget.title} 룰 설명',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white)),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(context),
                            icon: const Icon(Icons.close_rounded, color: Colors.white, size: 30),
                          ),
                        ],
                      ),
                  ),
                ),
              ),
            ),
          ),
          // 알림 (화질 바뀜 등)
          if (_notice != null)
            Positioned(
              top: 64,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(20)),
                  child: GuestText(_notice!, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
                ),
              ),
            ),
        ],
            ),
          ),
          if (_showPanel) _chapterPanel(),
        ],
      ),
    );
  }

  // 166차: 영상 옆 목차 패널 — 한 줄 72px(손가락으로 누르기 쉽게), 지금 구간 주황 + 왼쪽 막대, 지금 구간이 보이게 자동 스크롤
  Widget _chapterPanel() {
    final c = _c;
    final cur = c == null ? -1 : _chapterIndex(c.value.position);
    final code = GuestLanguage.instance.code;
    final w = (MediaQuery.sizeOf(context).width * 0.26).clamp(240.0, 340.0);
    if (cur != _panelIndex) {
      _panelIndex = cur;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_panelScroll.hasClients || cur < 0) return;
        final pos = _panelScroll.position;
        // 지금 구간이 위에서 두 번째 줄쯤 오게
        final target = ((cur - 1) * _panelRowHeight).clamp(0.0, pos.maxScrollExtent);
        if ((pos.pixels - target).abs() > 1) {
          _panelScroll.animateTo(target, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
        }
      });
    }
    return Container(
      width: w,
      color: const Color(0xFF161616),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 6, 8),
            child: Row(
              children: [
                const Icon(Icons.format_list_bulleted_rounded, color: kOrange, size: 24),
                const SizedBox(width: 8),
                const Expanded(
                  child: GuestText('목차', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
                ),
                SizedBox(
                  width: 52,
                  height: 52,
                  child: IconButton(
                    onPressed: _toggleChapterMenu,
                    icon: const Icon(Icons.chevron_right_rounded, color: Colors.white70, size: 32),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0x33FFFFFF)),
          Expanded(
            child: ListView.builder(
              controller: _panelScroll,
              itemExtent: _panelRowHeight,
              itemCount: _chapters.length,
              itemBuilder: (context, k) {
                final on = k == cur;
                return Material(
                  color: on ? kOrange.withValues(alpha: 0.18) : Colors.transparent,
                  child: InkWell(
                    onTap: () => _jumpToChapter(_chapters[k]),
                    child: Row(
                      children: [
                        Container(width: 5, color: on ? kOrange : Colors.transparent),
                        const SizedBox(width: 13),
                        SizedBox(
                          width: 62,
                          child: Text(RuleVideoChapter.fmt(_chapters[k].at),
                              style: TextStyle(
                                color: on ? kOrange : Colors.white60,
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              )),
                        ),
                        Expanded(
                          child: Text(_chapters[k].label(code),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: on ? Colors.white : Colors.white.withValues(alpha: 0.85),
                                fontSize: 19,
                                height: 1.25,
                                fontWeight: on ? FontWeight.w800 : FontWeight.w600,
                              )),
                        ),
                        SizedBox(
                          width: 40,
                          child: on ? const Icon(Icons.play_arrow_rounded, color: kOrange, size: 26) : null,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _body() {
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, color: Colors.white70, size: 56),
            const SizedBox(height: 12),
            GuestText(_error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 16),
            if (widget.fallbackLink != null)
              FilledButton.icon(
                onPressed: () {
                  final link = widget.fallbackLink!;
                  Navigator.pop(context);
                  _openLink(context, link);
                },
                icon: const Icon(Icons.play_circle_fill),
                label: const GuestText('유튜브 영상으로 보기', style: TextStyle(fontWeight: FontWeight.w800)),
                style: FilledButton.styleFrom(backgroundColor: kOrange, foregroundColor: Colors.white),
              )
            else
              const GuestText('직원에게 설명을 요청해 주세요.', style: TextStyle(color: Colors.white70)),
          ],
        ),
      );
    }
    // 146차: 매장 인트로 (조작 버튼 없음 — 위의 닫기만)
    if (_introPlaying) {
      final ic = _intro;
      if (ic == null) return const Center(child: CircularProgressIndicator(color: kOrange));
      final iv = ic.value;
      return Center(
        child: AspectRatio(
          aspectRatio: iv.aspectRatio > 0 ? iv.aspectRatio : 16 / 9,
          child: VideoPlayer(ic),
        ),
      );
    }
    final c = _c;
    if (!_ready || c == null) {
      return const Center(child: CircularProgressIndicator(color: kOrange));
    }

    final v = c.value;
    return Stack(
      fit: StackFit.expand,
      children: [
        Center(
          child: AspectRatio(
            aspectRatio: v.aspectRatio > 0 ? v.aspectRatio : 16 / 9,
            child: Stack(
              fit: StackFit.expand,
              children: [
                VideoPlayer(c),
                // 188차: 외국어 자막 (영상에 박힌 한국어 자막 바를 덮음)
                if (_subLang != null && _cues.isNotEmpty) IgnorePointer(child: _SubtitleOverlay(controller: c, cues: _cues, lang: _subLang!)),
              ],
            ),
          ),
        ),
        // 조작 영역 전체 (화면 누르기·버튼·진행 막대). 웹에서 영상이 탭을 가로채지 않게 PointerInterceptor
        // 한 번 누르기 = 버튼 보이기, 두 번 톡톡 = 10초 이동(왼쪽 절반 뒤로 / 오른쪽 절반 앞으로)
        Positioned.fill(
          child: PointerInterceptor(
            child: LayoutBuilder(
              builder: (context, box) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  // 메뉴 바깥을 누르면 메뉴만 닫힘
                  if (_speedMenuOpen || _chapterMenuOpen || _subMenuOpen) {
                    setState(() {
                      _speedMenuOpen = false;
                      _chapterMenuOpen = false;
                      _subMenuOpen = false;
                    });
                  }
                  _poke();
                },
                onDoubleTapDown: (d) => _doubleTapAt = d.localPosition,
                onDoubleTap: () => _onDoubleTap(box.maxWidth),
                child: _controls(c, v),
              ),
            ),
          ),
        ),
        if (_seekFlashSide != null) _seekFlash(),
      ],
    );
  }

  Widget _controls(VideoPlayerController c, VideoPlayerValue v) {
    return Stack(
        fit: StackFit.expand,
        children: [
          if (v.isBuffering || _switching) const Center(child: CircularProgressIndicator(color: Colors.white)),
          // 가운데: 10초 뒤로 · 재생/멈춤 · 10초 앞으로
          AnimatedOpacity(
            opacity: _showControls ? 1 : 0,
            duration: const Duration(milliseconds: 200),
            child: IgnorePointer(
              ignoring: !_showControls,
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _roundButton(Icons.replay_10_rounded, () => _skip(-10), 56),
                    const SizedBox(width: 28),
                    _roundButton(v.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, _togglePlay, 80),
                    const SizedBox(width: 28),
                    _roundButton(Icons.forward_10_rounded, () => _skip(10), 56),
                  ],
                ),
              ),
            ),
          ),
          // 아래: 진행 막대 + 시간 + 화질
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: AnimatedOpacity(
              opacity: _showControls ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: IgnorePointer(
                ignoring: !_showControls,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 14),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [Color(0xAA000000), Color(0x00000000)],
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_chapters.isNotEmpty) _currentChapterLine(v),
                      Row(
                        children: [
                          GuestText(_fmt(v.position), style: const TextStyle(color: Colors.white, fontSize: 14)),
                          const SizedBox(width: 12),
                          Expanded(child: _progressBar(c, v)),
                          const SizedBox(width: 12),
                          GuestText(_fmt(v.duration), style: const TextStyle(color: Colors.white, fontSize: 14)),
                          if (_hasBoth) ...[
                            const SizedBox(width: 12),
                            _qualityButton(),
                          ],
                          if (_chapters.isNotEmpty) ...[
                            const SizedBox(width: 12),
                            _chapterButton(),
                          ],
                          if (_subUrls.isNotEmpty) ...[
                            const SizedBox(width: 12),
                            _subtitleButton(),
                          ],
                          const SizedBox(width: 12),
                          _speedButton(),
                          const SizedBox(width: 8),
                          _iconPill(
                            _fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
                            _fullscreen ? '전체화면 끄기' : '전체화면',
                            _toggleFullscreen,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // 배속 메뉴 (배속 버튼 바로 위, 오른쪽에 붙여서)
          if (_speedMenuOpen && _showControls)
            Positioned(right: 64, bottom: _chapters.isNotEmpty ? 96 : 66, child: _speedMenu()),
          // 188차: 자막 메뉴 (오른쪽 아래, 조작 줄 위)
          if (_subMenuOpen && _showControls)
            Positioned(right: 20, bottom: _chapters.isNotEmpty ? 96 : 66, child: _subtitleMenu()),
          // 157차: 목차 메뉴 (목차 버튼 위)
          if (_chapterMenuOpen && _showControls)
            Positioned(right: 140, bottom: 96, child: _chapterMenu(v)),
        ],
    );
  }

  // 157차: 재생바 + 목차 구간 경계(끊긴 선). 경계는 누름이 통과해서 재생바 끌기는 그대로
  Widget _progressBar(VideoPlayerController c, VideoPlayerValue v) {
    final bar = VideoProgressIndicator(
      c,
      allowScrubbing: true,
      padding: const EdgeInsets.symmetric(vertical: 10),
      colors: const VideoProgressColors(
        playedColor: kOrange,
        bufferedColor: Color(0x66FFFFFF),
        backgroundColor: Color(0x33FFFFFF),
      ),
    );
    final total = v.duration.inMilliseconds;
    if (_chapters.isEmpty || total <= 0) return bar;
    return LayoutBuilder(
      builder: (context, box) => Stack(
        clipBehavior: Clip.none,
        children: [
          bar,
          for (final ch in _chapters)
            if (ch.at > Duration.zero && ch.at.inMilliseconds < total)
              Positioned(
                left: box.maxWidth * ch.at.inMilliseconds / total - 1.5,
                top: 8,
                child: const IgnorePointer(
                  child: SizedBox(width: 3, height: 8, child: ColoredBox(color: Color(0xE6000000))),
                ),
              ),
        ],
      ),
    );
  }

  // 157차: 재생바 위 '지금 구간' 줄 (누르면 목차 메뉴)
  Widget _currentChapterLine(VideoPlayerValue v) {
    final i = _chapterIndex(v.position);
    final code = GuestLanguage.instance.code;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: _toggleChapterMenu,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.bookmark_rounded, color: kOrange, size: 18),
              const SizedBox(width: 6),
              Text(i < 0 ? '${_chapters.length}' : '${i + 1}/${_chapters.length}',
                  style: const TextStyle(color: Colors.white70, fontSize: 14, fontWeight: FontWeight.w700)),
              const SizedBox(width: 8),
              if (i >= 0)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Text(_chapters[i].label(code),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
                )
              else
                const GuestText('목차', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
              const Icon(Icons.chevron_right_rounded, color: Colors.white70, size: 20),
            ],
          ),
        ),
      ),
    );
  }

  // 157차: 목차 버튼 (배속 버튼과 같은 모양)
  Widget _chapterButton() {
    return Material(
      color: _chapterMenuOpen || _showPanel ? kOrange : Colors.black.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: _toggleChapterMenu,
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.format_list_bulleted_rounded, color: Colors.white, size: 22),
              SizedBox(width: 4),
              GuestText('목차', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      ),
    );
  }

  // 157차: 목차 메뉴 — 시간 + 제목, 지금 구간은 주황색. 많으면 스크롤
  Widget _chapterMenu(VideoPlayerValue v) {
    final cur = _chapterIndex(v.position);
    final code = GuestLanguage.instance.code;
    return Material(
      color: const Color(0xEE202020),
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 260, maxWidth: 420, maxHeight: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 6),
              child: GuestText('목차', style: TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w700)),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 6),
                children: [
                  for (var k = 0; k < _chapters.length; k++)
                    InkWell(
                      onTap: () => _jumpToChapter(_chapters[k]),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 18, 20, 18), // 166차: 손가락용으로 크게
                        child: Row(
                          children: [
                            SizedBox(
                              width: 64,
                              child: Text(RuleVideoChapter.fmt(_chapters[k].at),
                                  style: TextStyle(
                                    color: k == cur ? kOrange : Colors.white70,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                  )),
                            ),
                            Flexible(
                              child: Text(_chapters[k].label(code),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: k == cur ? kOrange : Colors.white,
                                    fontSize: 17,
                                    fontWeight: k == cur ? FontWeight.w800 : FontWeight.w600,
                                  )),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _speedMenu() {
    return Material(
      color: const Color(0xEE202020),
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicWidth(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 6),
              child: GuestText('재생 속도', style: TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w700)),
            ),
            for (final sp in _speeds)
              InkWell(
                onTap: () => _setSpeed(sp),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 20, 10),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 28,
                        child: sp == _speed ? const Icon(Icons.check_rounded, color: kOrange, size: 22) : null,
                      ),
                      GuestText(sp == 1.0 ? '1x (보통)' : '${_num(sp)}x',
                          style: TextStyle(
                            color: sp == _speed ? kOrange : Colors.white,
                            fontSize: 17,
                            fontWeight: sp == _speed ? FontWeight.w800 : FontWeight.w600,
                          )),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
  }

  // 두 번 톡톡 했을 때 그쪽 절반에 잠깐 보이는 표시 ("« 10초" / "10초 »")
  Widget _seekFlash() {
    final left = _seekFlashSide == -1;
    return IgnorePointer(
      child: Align(
        alignment: left ? Alignment.centerLeft : Alignment.centerRight,
        child: FractionallySizedBox(
          widthFactor: 0.5,
          heightFactor: 1,
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: left ? Alignment.centerLeft : Alignment.centerRight,
                end: left ? Alignment.centerRight : Alignment.centerLeft,
                colors: const [Color(0x55FFFFFF), Color(0x00FFFFFF)],
              ),
            ),
            alignment: Alignment.center,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(left ? Icons.fast_rewind_rounded : Icons.fast_forward_rounded, color: Colors.white, size: 44),
                const SizedBox(height: 4),
                GuestText('$_seekFlashSeconds초',
                    style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // 188차: 자막 버튼 — 켜져 있으면 주황 + 언어 이름, 꺼져 있으면 '자막'
  Widget _subtitleButton() {
    final on = _subLang != null;
    return Material(
      color: on || _subMenuOpen ? kOrange : Colors.black.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: _toggleSubMenu,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(on ? Icons.closed_caption_rounded : Icons.closed_caption_off_outlined, color: Colors.white, size: 22),
              const SizedBox(width: 4),
              on
                  ? Text(_subNames[_subLang] ?? _subLang!,
                      style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700,
                          fontFamilyFallback: GuestLanguage.instance.fontFallback))
                  : const GuestText('자막', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _subtitleMenu() {
    Widget item(String? lang) {
      final sel = _subLang == lang;
      final style = TextStyle(
        color: sel ? kOrange : Colors.white,
        fontSize: 17,
        fontWeight: sel ? FontWeight.w800 : FontWeight.w600,
        fontFamilyFallback: GuestLanguage.instance.fontFallback,
      );
      return InkWell(
        onTap: () => _selectSubtitle(lang),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 20, 10),
          child: Row(
            children: [
              SizedBox(width: 28, child: sel ? const Icon(Icons.check_rounded, color: kOrange, size: 22) : null),
              lang == null ? GuestText('자막 끄기', style: style) : Text(_subNames[lang] ?? lang, style: style),
            ],
          ),
        ),
      );
    }

    return Material(
      color: const Color(0xEE202020),
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicWidth(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 6),
              child: GuestText('자막', style: TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w700)),
            ),
            item(null),
            for (final l in RuleVideoService.subtitleLangs)
              if (_subUrls.containsKey(l)) item(l),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
  }

  // 배속 버튼: 누르면 바로 위에 속도 메뉴가 펼쳐짐
  // (Flutter 기본 팝업 메뉴는 새 화면으로 떠서 웹에서 영상 위에 뜨면 눌리지 않음 → 같은 화면 안에 직접 그림)
  Widget _speedButton() {
    final label = '${_num(_speed)}x';
    return Tooltip(
      message: '재생 속도',
      child: Material(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: _toggleSpeedMenu,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.speed_rounded, color: Colors.white, size: 22),
                const SizedBox(width: 4),
                GuestText(label, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _iconPill(IconData icon, String tooltip, VoidCallback onTap) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Icon(icon, color: Colors.white, size: 28),
          ),
        ),
      ),
    );
  }

  // 화질 버튼: 누를 때마다 1080p ↔ 720p
  Widget _qualityButton() {
    final hd = _quality == '1080';
    return Material(
      color: Colors.black.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: _switching ? null : _onQualityTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(hd ? Icons.hd_rounded : Icons.sd_rounded, color: Colors.white, size: 22),
              const SizedBox(width: 4),
              GuestText(hd ? '1080p' : '720p', style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _roundButton(IconData icon, VoidCallback onTap, double size) {
    return Material(
      color: Colors.black.withValues(alpha: 0.45),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(width: size, height: size, child: Icon(icon, color: Colors.white, size: size * 0.55)),
      ),
    );
  }
}

/// 188차: 외국어 자막 띠 — 영상에 박힌 한국어 자막 바(엔진 ui.css .sub)와 같은 자리·크기로 덮고 번역을 씀.
/// 엔진 화면 1280×720 기준: 가운데 (640, 650), 높이 60, 좌우 여백 40, 모서리 12, 글자 29px·600, 최대 폭 820.
/// 띠 폭 = max(한국어 글자 폭(ko=, 없으면 최대 폭) + 여백, 번역 글 폭) → 한국어 글자가 삐져나오지 않게. 두 줄까지.
class _SubtitleOverlay extends StatelessWidget {
  final VideoPlayerController controller;
  final List<SubtitleCue> cues;
  final String lang; // 일본어 자막은 일본식 한자 글꼴을 먼저 (한국어 손님이 고른 경우도)
  const _SubtitleOverlay({required this.controller, required this.cues, required this.lang});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final k = box.maxHeight / 720; // 엔진 1px → 화면 px
      return ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: controller,
        builder: (context, v, _) {
          final cue = SubtitleCue.at(cues, v.position);
          if (cue == null) return const SizedBox.shrink();
          // 한국어 바 폭(+ 가장자리 여유 6px), 모르면 가장 넓게(820)
          final double koBar = cue.koEm == null ? 826.0 : (cue.koEm! * 29 * 1.04 + 80 + 6).clamp(120.0, 826.0).toDouble();
          final double maxW = box.maxWidth * 0.86;
          final double minW = koBar * k < maxW ? koBar * k : maxW;
          return Padding(
            padding: EdgeInsets.only(top: 580 * k), // 580~720 띠의 가운데 = 650
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: minW, maxWidth: maxW, minHeight: 64 * k),
                child: DecoratedBox(
                  decoration: BoxDecoration(color: const Color(0xFF151518), borderRadius: BorderRadius.circular(12 * k)),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 40 * k, vertical: 8 * k),
                    child: Center(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: Text(
                        cue.text,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 29 * k,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                          fontFamilyFallback: lang == 'ja' ? const ['NotoSansJP', 'NotoSansSC'] : const ['NotoSansSC', 'NotoSansJP'],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
    });
  }
}

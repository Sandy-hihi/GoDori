import 'dart:async';
import 'dart:convert';

import 'package:audioplayers/audioplayers.dart';
import 'package:boardpad/l10n/guest_language.dart';
import 'package:boardpad/models/companion/tr.dart';
import 'package:boardpad/models/companion/voice_lines.dart';
import 'package:boardpad/widgets/home/home_theme.dart';
import 'package:boardpad/widgets/pad_idle_home.dart';
import 'package:flutter/foundation.dart' show kIsWeb, debugPrint;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_tts/flutter_tts.dart';

export 'package:boardpad/models/companion/tr.dart';
export 'package:boardpad/models/companion/voice_lines.dart';
export 'package:boardpad/models/companion/voice_lines_social.dart';

/// 173차: 게임 진행 도우미(아발론 · 누가 치즈를 훔쳤을까 · 레디 셋 벳) 공용 도구
/// - [Tr]: 한·영·중·일 글 (189차: lib/models/companion/tr.dart로 옮김 — [bindTrLanguage]가 손님 언어를 이어 줌)
/// - [Voice]: 189차 — 대사(VoiceLine)를 더빙 파일(`assets/voice/<언어>/<id>.mp3`)로 재생, 파일이 없으면 [Narrator](기기 음성)
/// - [CompanionScaffold]: 진행 화면 틀(닫기 · 제목 · 음성 켜기/끄기), 열려 있는 동안 30분 자동 홈으로 가지 않음

/// Tr.text가 손님 언어를 따르게 (화면을 그리기 전에 부름 — 여러 번 불러도 됨)
void bindTrLanguage() {
  Tr.langOf = () => GuestLanguage.instance.code;
}

extension TrContext on Tr {
  String of(BuildContext context) {
    bindTrLanguage();
    GuestLocaleScope.maybeWatch(context);
    return text;
  }
}

/// 언어가 바뀌면 다시 그리는 글
class TrText extends StatelessWidget {
  final Tr tr;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  const TrText(this.tr, {super.key, this.style, this.textAlign, this.maxLines});

  @override
  Widget build(BuildContext context) {
    bindTrLanguage();
    return ListenableBuilder(
        listenable: GuestLanguage.instance,
        builder: (context, _) => Text(
          koreanKeepAll(tr.text), // 210차: 한국어는 낱말 단위로 줄바꿈(198차 GuestText와 같게)
          style: style,
          textAlign: textAlign,
          maxLines: maxLines,
          overflow: maxLines == null ? null : TextOverflow.ellipsis,
        ),
      );
  }
}

/// 기기 음성으로 대본 읽기
class Narrator {
  Narrator._();
  static final instance = Narrator._();

  final FlutterTts _tts = FlutterTts();
  bool _ready = false;
  String? _lang;

  /// 화면 위 [음성] 버튼 — 끄면 글만 보여 주고 같은 시간만큼 기다림
  final ValueNotifier<bool> enabled = ValueNotifier(true);

  static const _locales = {'ko': 'ko-KR', 'en': 'en-US', 'zh': 'zh-CN', 'ja': 'ja-JP'};

  Future<void> _prepare() async {
    final code = GuestLanguage.instance.code;
    if (_ready && _lang == code) return;
    try {
      if (!_ready) {
        await _tts.awaitSpeakCompletion(true);
        await _tts.setVolume(1.0);
        await _tts.setPitch(1.0);
      }
      await _tts.setLanguage(_locales[code] ?? 'ko-KR');
      // 안드로이드는 0.5가 보통 빠르기, 웹(크롬)은 1.0이 보통
      await _tts.setSpeechRate(kIsWeb ? 0.95 : 0.48);
    } catch (_) {
      /* 음성 엔진이 없으면 아래 say가 글 길이만큼 기다림 */
    }
    _ready = true;
    _lang = code;
  }

  /// 다 읽을 때까지 기다림. 음성이 꺼져 있거나 안 되면 글 길이만큼 기다림
  Future<void> say(String text) async {
    if (!enabled.value) return _readingWait(text);
    await _prepare();
    final started = DateTime.now();
    try {
      await _tts.speak(text).timeout(Duration(seconds: 8 + text.length ~/ 4));
    } catch (_) {
      /* 시간 넘김·엔진 오류 → 아래에서 기다림 보충 */
    }
    // 바로 끝나 버리는 기기(엔진 없음 등)는 글을 읽을 시간만큼 기다림
    if (DateTime.now().difference(started) < const Duration(milliseconds: 400)) {
      await _readingWait(text);
    }
  }

  /// 기다리지 않고 짧게 외침 (경마 숫자 부르기) — 앞 소리는 끊음
  void shout(String text) {
    if (!enabled.value) return;
    unawaited(() async {
      try {
        await _prepare();
        await _tts.stop();
        await _tts.speak(text);
      } catch (_) {/* 소리만 안 남 */}
    }());
  }

  Future<void> stop() async {
    try {
      await _tts.stop();
    } catch (_) {/* 이미 멈춤 */}
  }

  Future<void> _readingWait(String text) =>
      Future.delayed(Duration(milliseconds: (700 + text.length * 80).clamp(900, 7000).toInt()));
}

/// 189차: 대사 재생 — 더빙 파일(assets/voice/<언어>/<파일>)이 있으면 그 소리, 없으면 기기 음성(Narrator)
/// 더빙 파일 목록은 assets/voice/manifest.json {"files": {"ko": {"av.n.close": "av.n.close.mp3", …}, "en": …}}
/// (boardpad-app\게임 진행 음성.bat이 만듦 — 일레븐랩스 자동 더빙 또는 Vrew 등에서 만든 파일 가져오기)
class Voice {
  Voice._();
  static final instance = Voice._();

  static const manifestAsset = 'assets/voice/manifest.json';

  Map<String, Map<String, String>> _files = const {};
  Future<void>? _loading;
  AudioPlayer? _player;
  StreamSubscription<void>? _doneSub;
  Completer<void>? _playing;
  int _priority = -1;
  int _token = 0;

  /// 더빙 파일 목록 읽기 (한 번만)
  Future<void> prepare() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final raw = await rootBundle.loadString(manifestAsset);
      final m = jsonDecode(raw);
      final files = m is Map ? m['files'] : null;
      if (files is Map) {
        _files = {
          for (final e in files.entries)
            if (e.value is Map) '${e.key}': {for (final f in (e.value as Map).entries) '${f.key}': '${f.value}'},
        };
      }
    } catch (e) {
      debugPrint('게임 진행 더빙 파일 목록이 없어요(기기 음성으로 읽음): $e');
    }
  }

  /// 지금 소리가 나오는 중인지
  bool get busy => _playing != null && !_playing!.isCompleted;

  /// 이 대사의 더빙 파일 이름 (지금 손님 언어) — 없으면 null
  String? fileOf(VoiceLine line) => _files[GuestLanguage.instance.code]?[line.id];

  /// 대사 재생 — 앞 소리는 끊고, 끝날 때까지 기다림
  Future<void> play(VoiceLine line, {int priority = 0}) async {
    await prepare();
    final token = ++_token;
    await _stopCurrent();
    if (token != _token) return;
    final done = Completer<void>();
    _playing = done;
    _priority = priority;
    final lang = GuestLanguage.instance.code;
    final file = Narrator.instance.enabled.value ? fileOf(line) : null;
    if (file != null) {
      try {
        final p = _player ??= AudioPlayer();
        _doneSub ??= p.onPlayerComplete.listen((_) {
          final c = _playing;
          if (c != null && !c.isCompleted) c.complete();
        });
        await p.play(AssetSource('voice/$lang/$file'));
        await done.future.timeout(const Duration(seconds: 20), onTimeout: () {});
      } catch (e) {
        debugPrint('더빙 파일 재생 실패 $file: $e');
        if (!done.isCompleted && token == _token) await Narrator.instance.say(line.spoken.text);
      }
    } else {
      await Narrator.instance.say(line.spoken.text);
    }
    if (!done.isCompleted) done.complete();
    if (token == _token) _priority = -1;
  }

  /// 지금 나오는 소리보다 중요할 때만 끊고 재생 (기다리지 않음) — 경마 중계. 재생하면 true
  bool offer(VoiceLine line, int priority) {
    if (busy && priority <= _priority) return false;
    unawaited(play(line, priority: priority));
    return true;
  }

  Future<void> _stopCurrent() async {
    final c = _playing;
    if (c != null && !c.isCompleted) c.complete();
    try {
      await _player?.stop();
    } catch (_) {/* 이미 멈춤 */}
    await Narrator.instance.stop();
  }

  Future<void> stop() async {
    _token++;
    _priority = -1;
    await _stopCurrent();
  }
}

/// 진행 화면 틀 — 위에 [닫기] · 제목 · [음성] 버튼
class CompanionScaffold extends StatefulWidget {
  final Tr title;
  final Widget body;
  final bool dark;
  final List<Widget> actions;
  final VoidCallback? onClose;
  const CompanionScaffold({
    super.key,
    required this.title,
    required this.body,
    this.dark = false,
    this.actions = const [],
    this.onClose,
  });

  @override
  State<CompanionScaffold> createState() => _CompanionScaffoldState();
}

class _CompanionScaffoldState extends State<CompanionScaffold> {
  @override
  void initState() {
    super.initState();
    PadIdleHome.holdLong(this); // 게임 진행 중에는 30분 대신 1시간 안 만지면 홈으로 (242차 — 켜 둔 채 떠나면 잔상·앞 손님 화면)
    bindTrLanguage();
    Voice.instance.prepare(); // 189차: 더빙 파일 목록 미리 읽기
  }

  @override
  void dispose() {
    PadIdleHome.release(this);
    Voice.instance.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fg = widget.dark ? Colors.white : kInk;
    return Scaffold(
      backgroundColor: widget.dark ? const Color(0xFF141821) : kBg,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 20, 8),
              child: Row(
                children: [
                  _TopButton(
                    icon: Icons.arrow_back,
                    label: const Tr('닫기', 'Close', '关闭', '閉じる'),
                    dark: widget.dark,
                    onTap: () {
                      Voice.instance.stop();
                      if (widget.onClose != null) {
                        widget.onClose!();
                      } else {
                        Navigator.of(context).maybePop();
                      }
                    },
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: TrText(widget.title,
                        maxLines: 1, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: fg)),
                  ),
                  ...widget.actions,
                  const SizedBox(width: 10),
                  ValueListenableBuilder<bool>(
                    valueListenable: Narrator.instance.enabled,
                    builder: (context, on, _) => _TopButton(
                      icon: on ? Icons.volume_up : Icons.volume_off,
                      label: on ? const Tr('음성 켬', 'Voice on', '语音开', '音声オン') : const Tr('음성 끔', 'Voice off', '语音关', '音声オフ'),
                      dark: widget.dark,
                      onTap: () {
                        Narrator.instance.enabled.value = !on;
                        if (on) Voice.instance.stop();
                      },
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: widget.body),
          ],
        ),
      ),
    );
  }
}

class _TopButton extends StatelessWidget {
  final IconData icon;
  final Tr label;
  final bool dark;
  final VoidCallback onTap;
  const _TopButton({required this.icon, required this.label, required this.dark, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final fg = dark ? Colors.white : kInk;
    return Material(
      color: dark ? Colors.white.withValues(alpha: 0.10) : Colors.white,
      shape: StadiumBorder(side: BorderSide(color: dark ? Colors.white24 : kLine)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 20, color: fg),
            const SizedBox(width: 6),
            TrText(label, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: fg)),
          ]),
        ),
      ),
    );
  }
}

/// 큰 둥근 버튼
class BigButton extends StatelessWidget {
  final Tr label;
  final IconData? icon;
  final VoidCallback? onTap;
  final Color color;
  final Color textColor;
  final bool outlined;
  final double fontSize;
  const BigButton({
    super.key,
    required this.label,
    this.icon,
    this.onTap,
    this.color = kInk,
    this.textColor = Colors.white,
    this.outlined = false,
    this.fontSize = 18,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final bg = outlined ? Colors.transparent : (enabled ? color : Colors.grey.shade300);
    final fg = outlined ? (enabled ? color : Colors.grey) : (enabled ? textColor : Colors.grey.shade600);
    return Material(
      color: bg,
      shape: StadiumBorder(side: outlined ? BorderSide(color: fg, width: 2) : BorderSide.none),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 15),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, color: fg, size: fontSize + 4), const SizedBox(width: 8)],
            TrText(label, style: TextStyle(color: fg, fontSize: fontSize, fontWeight: FontWeight.w900)),
          ]),
        ),
      ),
    );
  }
}

/// 고르기 칩 (인원 수 · 시간 등)
class PickChip extends StatelessWidget {
  final String text;
  final bool selected;
  final VoidCallback? onTap;
  const PickChip({super.key, required this.text, required this.selected, this.onTap});

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          constraints: const BoxConstraints(minWidth: 56),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          decoration: BoxDecoration(
            color: selected ? kInk : Colors.white,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: selected ? kInk : kLine, width: 1.5),
          ),
          child: Text(text,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: selected ? Colors.white : kBody)),
        ),
      );
}

/// 흰 카드 + 제목
class SetupCard extends StatelessWidget {
  final Tr title;
  final Widget child;
  final Widget? trailing;
  const SetupCard({super.key, required this.title, required this.child, this.trailing});

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 20),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: kLine),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
                child: TrText(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: kInk))),
            ?trailing,
          ]),
          const SizedBox(height: 14),
          child,
        ]),
      );
}

/// 밤 대본을 차례로 읽는 화면 (어두운 바탕, 지금 줄 크게)
/// [onDone]은 끝까지 읽었을 때 부름. 화면을 닫으면 바로 멈춤
/// 219차: [일시정지]는 나가지 않고 그 자리에서 멈춤 → [계속]이면 이어서(세던 초는 남은 초부터, 읽던 대사는 그 줄 처음부터)
class NightRunner extends StatefulWidget {
  final List<ScriptLine> lines;
  final VoidCallback onDone;
  final VoidCallback onStop;
  final Tr doneLabel;
  const NightRunner({
    super.key,
    required this.lines,
    required this.onDone,
    required this.onStop,
    this.doneLabel = const Tr('다음으로', 'Next', '下一步', '次へ'),
  });

  @override
  State<NightRunner> createState() => _NightRunnerState();
}

class _NightRunnerState extends State<NightRunner> {
  int _index = 0;
  int _left = 0; // 남은 초 (countdown 줄)
  int _run = 0;
  bool _finished = false;
  bool _paused = false; // 219차
  bool _waiting = false; // 지금 줄을 다 읽고 초를 세는 중

  @override
  void initState() {
    super.initState();
    _start(0);
  }

  @override
  void dispose() {
    _run++; // 돌던 대본 멈춤
    super.dispose();
  }

  bool _alive(int id) => mounted && id == _run;

  /// [resumeLeft]: 일시정지 뒤 [계속] — 첫 줄은 다시 읽지 않고 남은 초부터 셈
  Future<void> _start(int from, {int? resumeLeft}) async {
    final id = ++_run;
    await Voice.instance.stop();
    if (!_alive(id)) return;
    setState(() {
      _finished = false;
      _paused = false;
      _index = from;
      if (resumeLeft == null) _left = 0;
    });
    for (var i = from; i < widget.lines.length; i++) {
      if (!_alive(id)) return;
      final line = widget.lines[i];
      final skipVoice = i == from && resumeLeft != null;
      if (!skipVoice) {
        setState(() {
          _index = i;
          _left = 0;
          _waiting = false;
        });
        await Voice.instance.play(line.line);
        if (!_alive(id)) return;
      }
      setState(() => _waiting = true);
      for (var s = skipVoice ? resumeLeft : line.pause; s > 0; s--) {
        setState(() => _left = s);
        await Future.delayed(const Duration(seconds: 1));
        if (!_alive(id)) return;
      }
      setState(() => _left = 0);
    }
    if (!_alive(id)) return;
    setState(() {
      _finished = true;
      _left = 0;
    });
    widget.onDone();
  }

  void _pause() {
    _run++; // 돌던 대본 멈춤 (자리는 그대로)
    Voice.instance.stop();
    setState(() => _paused = true);
  }

  void _resume() {
    // 초를 세던 중이면 남은 초부터, 읽던 중이면 그 줄 처음부터
    if (_waiting && _left > 0) {
      _start(_index, resumeLeft: _left);
    } else if (_waiting) {
      _start(_index + 1 < widget.lines.length ? _index + 1 : _index);
    } else {
      _start(_index);
    }
  }

  @override
  Widget build(BuildContext context) {
    final line = widget.lines[_index.clamp(0, widget.lines.length - 1).toInt()];
    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 10, 40, 28),
      child: Column(
        children: [
          // 진행 막대
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: _finished ? 1 : (_index + 1) / widget.lines.length,
              minHeight: 8,
              backgroundColor: Colors.white12,
              valueColor: const AlwaysStoppedAnimation(kAmber),
            ),
          ),
          Expanded(
            child: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.nightlight_round, color: kAmber, size: 54),
                const SizedBox(height: 22),
                // 210차: 너무 길게 한 줄로 펴지지 않게 폭 제한
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1000),
                  child: TrText(line.text,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w800, height: 1.35)),
                ),
                if (line.hint != null) ...[
                  const SizedBox(height: 16),
                  TrText(line.hint!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white60, fontSize: 20, fontWeight: FontWeight.w600, height: 1.4)),
                ],
                if (_paused) ...[
                  const SizedBox(height: 18),
                  const TrText(Tr('일시정지됨', 'Paused', '已暂停', '一時停止中'),
                      style: TextStyle(color: kAmber, fontSize: 22, fontWeight: FontWeight.w800)),
                ],
                if (_left > 0 && line.countdown) ...[
                  const SizedBox(height: 22),
                  Text('$_left',
                      style: const TextStyle(color: kAmber, fontSize: 72, fontWeight: FontWeight.w900, height: 1)),
                ],
              ]),
            ),
          ),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            BigButton(
              label: _paused ? const Tr('계속', 'Resume', '继续', '再開') : const Tr('일시정지', 'Pause', '暂停', '一時停止'),
              icon: _paused ? Icons.play_arrow : Icons.pause,
              color: Colors.white,
              outlined: !_paused,
              textColor: kInk,
              onTap: _finished ? null : (_paused ? _resume : _pause),
            ),
            const SizedBox(width: 18),
            BigButton(
              label: const Tr('처음부터 다시', 'Restart', '从头开始', '最初から'),
              icon: Icons.replay,
              color: Colors.white,
              outlined: true,
              onTap: () => _start(0),
            ),
            const SizedBox(width: 18),
            BigButton(
              label: _index > 0 && !_finished
                  ? const Tr('한 줄 다시 듣기', 'Repeat line', '重听这一句', 'もう一度聞く')
                  : widget.doneLabel,
              icon: _index > 0 && !_finished ? Icons.record_voice_over : Icons.arrow_forward,
              color: kAmber,
              textColor: kInk,
              onTap: _finished ? widget.onDone : () => _start(_index),
            ),
          ]),
        ],
      ),
    );
  }
}

/// 201차: 낮 토론 타이머 → 셋·둘·하나·투표! → 결과 안내 (한밤의 늑대인간 등 — 치즈 도둑 낮 화면과 같은 흐름)
class DayTalkVote extends StatefulWidget {
  final Tr title;
  final Tr? subtitle;
  final List<int> minuteChoices; // 0 = 제한 없음
  final int defaultMinutes;
  final VoiceLine? startLine; // 토론 시작 때
  final VoiceLine? oneMinuteLine; // 1분 남았을 때
  final List<VoiceLine> countdown; // 셋 · 둘 · 하나 · 투표!
  final List<Tr> resultNotes;
  final VoidCallback onNewGame;
  final String emoji;
  const DayTalkVote({
    super.key,
    required this.title,
    this.subtitle,
    this.minuteChoices = const [3, 5, 7, 0],
    this.defaultMinutes = 5,
    this.startLine,
    this.oneMinuteLine,
    required this.countdown,
    required this.resultNotes,
    required this.onNewGame,
    this.emoji = '☀️',
  });

  @override
  State<DayTalkVote> createState() => _DayTalkVoteState();
}

class _DayTalkVoteState extends State<DayTalkVote> {
  late int _minutes = widget.defaultMinutes;
  int _left = 0; // 0 = 시작 전, -1 = 제한 없음
  Timer? _timer;
  String? _show; // 셋 · 둘 · 하나 · 투표!
  bool _voted = false;
  int _run = 0;

  @override
  void dispose() {
    _timer?.cancel();
    _run++;
    super.dispose();
  }

  void _start() {
    _timer?.cancel();
    if (widget.startLine != null) unawaited(Voice.instance.play(widget.startLine!));
    if (_minutes == 0) {
      setState(() => _left = -1);
      return;
    }
    setState(() => _left = _minutes * 60);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _left--);
      if (_left == 60 && widget.oneMinuteLine != null) unawaited(Voice.instance.play(widget.oneMinuteLine!));
      if (_left <= 0) {
        t.cancel();
        _vote();
      }
    });
  }

  Future<void> _vote() async {
    _timer?.cancel();
    final id = ++_run;
    setState(() {
      _left = 0;
      _voted = false;
      _show = '';
    });
    for (final l in widget.countdown) {
      if (!mounted || id != _run) return;
      setState(() => _show = l.text.text);
      unawaited(Voice.instance.play(l));
      await Future.delayed(Duration(milliseconds: l == widget.countdown.last ? 1600 : 1000));
    }
    if (!mounted || id != _run) return;
    setState(() {
      _show = null;
      _voted = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_show != null) {
      return Center(
        child: Text(_show!.isEmpty ? widget.emoji : _show!,
            style: const TextStyle(fontSize: 120, fontWeight: FontWeight.w900, color: kOrange)),
      );
    }
    if (_voted) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(60, 20, 60, 28),
        children: [
          const Center(
            child: TrText(Tr('결과 확인', 'Results', '结果', '結果'), style: TextStyle(fontSize: 34, fontWeight: FontWeight.w900, color: kInk)),
          ),
          const SizedBox(height: 20),
          for (final t in widget.resultNotes)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Padding(padding: EdgeInsets.only(top: 8), child: Icon(Icons.circle, size: 10, color: kOrange)),
                const SizedBox(width: 12),
                Expanded(child: TrText(t, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: kInk, height: 1.4))),
              ]),
            ),
          const SizedBox(height: 18),
          Center(
            child: Wrap(spacing: 16, runSpacing: 12, alignment: WrapAlignment.center, children: [
              BigButton(label: const Tr('다시 투표', 'Vote again', '重新投票', 'もう一度投票'), icon: Icons.replay, outlined: true, onTap: _vote),
              BigButton(label: const Tr('새 게임', 'New game', '新游戏', '新しいゲーム'), icon: Icons.casino_outlined, onTap: widget.onNewGame),
            ]),
          ),
        ],
      );
    }
    final talking = _left != 0;
    return Center(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(widget.emoji, style: const TextStyle(fontSize: 60)),
          const SizedBox(height: 8),
          TrText(widget.title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: kInk)),
          if (widget.subtitle != null) ...[
            const SizedBox(height: 6),
            TrText(widget.subtitle!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: kMuted)),
          ],
          const SizedBox(height: 24),
          if (talking)
            Text(
              _left < 0 ? '∞' : '${_left ~/ 60}:${(_left % 60).toString().padLeft(2, '0')}',
              style: TextStyle(
                  fontSize: 96, fontWeight: FontWeight.w900, color: _left > 0 && _left <= 30 ? const Color(0xFFD64545) : kInk, height: 1),
            )
          else
            Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
              const Padding(
                padding: EdgeInsets.only(top: 10, right: 6),
                child: TrText(Tr('토론 시간', 'Discussion', '讨论时间', '話し合い'), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: kBody)),
              ),
              for (final m in widget.minuteChoices)
                PickChip(
                  text: m == 0
                      ? const Tr('제한 없음', 'No limit', '不限时', '制限なし').of(context)
                      : const Tr('{m}분', '{m} min', '{m}分钟', '{m}分').fill({'m': '$m'}).of(context),
                  selected: _minutes == m,
                  onTap: () => setState(() => _minutes = m),
                ),
            ]),
          const SizedBox(height: 26),
          Wrap(spacing: 16, runSpacing: 12, alignment: WrapAlignment.center, children: [
            if (!talking)
              BigButton(label: const Tr('토론 시작', 'Start discussion', '开始讨论', '話し合い開始'), icon: Icons.forum_outlined, onTap: _start),
            BigButton(
              label: const Tr('지금 투표하기 (3·2·1)', 'Vote now (3·2·1)', '现在投票（3·2·1）', '今すぐ投票（3·2·1）'),
              icon: Icons.back_hand_outlined,
              color: kOrange,
              onTap: _vote,
            ),
          ]),
        ]),
      ),
    );
  }
}

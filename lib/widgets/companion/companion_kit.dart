import 'dart:async';

import 'package:boardpad/l10n/guest_language.dart';
import 'package:boardpad/widgets/home/home_theme.dart';
import 'package:boardpad/widgets/pad_idle_home.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// 173차: 게임 진행 도우미(아발론 · 누가 치즈를 훔쳤을까 · 레디 셋 벳) 공용 도구
/// - [Tr]: 한·영·중·일 글. 진행 대본은 음성으로도 읽어서 고정 번역표(guestMessages) 대신 여기서 바로 고름
/// - [Narrator]: 태블릿 기기 음성(TTS) — 서버 비용 없음. 음성이 안 되는 기기면 글 길이만큼 기다리며 화면 글로 진행
/// - [CompanionScaffold]: 진행 화면 틀(닫기 · 제목 · 음성 켜기/끄기), 열려 있는 동안 30분 자동 홈으로 가지 않음

class Tr {
  final String ko;
  final String en;
  final String zh;
  final String ja;
  const Tr(this.ko, this.en, this.zh, this.ja);

  String get text {
    switch (GuestLanguage.instance.code) {
      case 'en':
        return en;
      case 'zh':
        return zh;
      case 'ja':
        return ja;
      default:
        return ko;
    }
  }

  String of(BuildContext context) {
    GuestLocaleScope.maybeWatch(context);
    return text;
  }

  /// '{n}' 같은 자리를 값으로 바꾼 새 글
  Tr fill(Map<String, String> values) =>
      Tr(_fill(ko, values), _fill(en, values), _fill(zh, values), _fill(ja, values));
}

String _fill(String s, Map<String, String> values) {
  var r = s;
  values.forEach((k, v) => r = r.replaceAll('{$k}', v));
  return r;
}

/// 언어가 바뀌면 다시 그리는 글
class TrText extends StatelessWidget {
  final Tr tr;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  const TrText(this.tr, {super.key, this.style, this.textAlign, this.maxLines});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: GuestLanguage.instance,
        builder: (context, _) => Text(
          tr.text,
          style: style,
          textAlign: textAlign,
          maxLines: maxLines,
          overflow: maxLines == null ? null : TextOverflow.ellipsis,
        ),
      );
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
    PadIdleHome.hold(this); // 게임 진행 중에는 30분 자동 홈으로 가지 않음
  }

  @override
  void dispose() {
    PadIdleHome.release(this);
    Narrator.instance.stop();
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
                      Narrator.instance.stop();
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
                        if (on) Narrator.instance.stop();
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
            if (trailing != null) trailing!,
          ]),
          const SizedBox(height: 14),
          child,
        ]),
      );
}

/// 대본 한 줄 — 읽고 나서 [pause]초 기다림. [countdown]이면 기다리는 동안 남은 초를 크게 보여 줌
class ScriptLine {
  final Tr text;
  final int pause;
  final bool countdown;

  /// 화면에만 보이는 도움말 (깨어 있는 사람만 봄) — 읽지 않음
  final Tr? hint;
  const ScriptLine(this.text, {this.pause = 2, this.countdown = false, this.hint});
}

/// 밤 대본을 차례로 읽는 화면 (어두운 바탕, 지금 줄 크게)
/// [onDone]은 끝까지 읽었을 때 부름. 화면을 닫거나 [멈추기]를 누르면 바로 멈춤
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

  Future<void> _start(int from) async {
    final id = ++_run;
    await Narrator.instance.stop();
    setState(() {
      _finished = false;
      _index = from;
      _left = 0;
    });
    for (var i = from; i < widget.lines.length; i++) {
      if (!_alive(id)) return;
      final line = widget.lines[i];
      setState(() {
        _index = i;
        _left = 0;
      });
      await Narrator.instance.say(line.text.text);
      if (!_alive(id)) return;
      for (var s = line.pause; s > 0; s--) {
        if (line.countdown) setState(() => _left = s);
        await Future.delayed(const Duration(seconds: 1));
        if (!_alive(id)) return;
      }
    }
    if (!_alive(id)) return;
    setState(() {
      _finished = true;
      _left = 0;
    });
    widget.onDone();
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
                TrText(line.text,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w800, height: 1.35)),
                if (line.hint != null) ...[
                  const SizedBox(height: 16),
                  TrText(line.hint!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white60, fontSize: 20, fontWeight: FontWeight.w600, height: 1.4)),
                ],
                if (_left > 0) ...[
                  const SizedBox(height: 22),
                  Text('$_left',
                      style: const TextStyle(color: kAmber, fontSize: 72, fontWeight: FontWeight.w900, height: 1)),
                ],
              ]),
            ),
          ),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            BigButton(
              label: const Tr('멈추기', 'Stop', '停止', '止める'),
              icon: Icons.stop,
              color: Colors.white,
              outlined: true,
              onTap: () {
                _run++;
                Narrator.instance.stop();
                widget.onStop();
              },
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

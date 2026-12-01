import 'dart:async';

import 'package:boardpad/models/companion/party_rules.dart';
import 'package:boardpad/widgets/companion/companion_kit.dart';
import 'package:boardpad/widgets/home/home_theme.dart';
import 'package:flutter/material.dart';

/// 201차: 디셉션: 홍콩 살인사건 진행 — ① 인원·공범·목격자 ② 밤(살인자 · 목격자) ③ 라운드 1~3(증거 → 30초 발표 돌리기) ④ 사건 해결/살인자 승리
class DeceptionScreen extends StatefulWidget {
  const DeceptionScreen({super.key});

  @override
  State<DeceptionScreen> createState() => _DeceptionScreenState();
}

enum _Phase { setup, night, rounds, result }

const _red = Color(0xFFB3412F);
const _teal = Color(0xFF1F7A74);

class _DeceptionScreenState extends State<DeceptionScreen> {
  _Phase _phase = _Phase.setup;
  int _players = 6;
  bool _accomplice = false;
  bool _witness = false;

  // 라운드 진행
  int _round = 1;
  int _speaker = -1; // -1 = 증거(총알) 놓는 중, 0.. = 발표하는 사람 순서
  int _left = 0;
  Timer? _timer;
  bool _roundDone = false;

  // 결과
  bool _witnessHunt = false; // 사건 해결 뒤 살인자가 목격자를 찾는 중
  bool? _investigatorsWin;

  bool get _acc => _accomplice && DeceptionRules.extrasAllowed(_players);
  bool get _wit => _witness && DeceptionRules.extrasAllowed(_players);

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(Voice.instance.stop());
    super.dispose();
  }

  VoiceLine get _roundLine => switch (_round) { 1 => DeceptionVoice.round1, 2 => DeceptionVoice.round2, _ => DeceptionVoice.round3 };

  void _startRound(int r) {
    _timer?.cancel();
    setState(() {
      _phase = _Phase.rounds;
      _round = r;
      _speaker = -1;
      _roundDone = false;
    });
    unawaited(Voice.instance.play(_roundLine));
  }

  Future<void> _startTalks() async {
    setState(() => _speaker = 0);
    await Voice.instance.play(DeceptionVoice.present);
    if (!mounted || _phase != _Phase.rounds || _speaker != 0) return;
    _runSpeaker();
  }

  void _runSpeaker() {
    _timer?.cancel();
    setState(() => _left = DeceptionRules.presentSeconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _left--);
      if (_left <= 0) {
        t.cancel();
        _nextSpeaker();
      }
    });
  }

  void _nextSpeaker() {
    _timer?.cancel();
    if (_speaker + 1 >= DeceptionRules.presenters(_players)) {
      setState(() {
        _roundDone = true;
        _left = 0;
      });
      if (_round >= DeceptionRules.rounds) unawaited(Voice.instance.play(DeceptionVoice.lastRoundOver));
      return;
    }
    setState(() => _speaker++);
    unawaited(Voice.instance.play(DeceptionVoice.next));
    _runSpeaker();
  }

  void _solved() {
    _timer?.cancel();
    setState(() {
      _phase = _Phase.result;
      _witnessHunt = _wit;
      _investigatorsWin = _wit ? null : true;
    });
    unawaited(Voice.instance.play(_wit ? DeceptionVoice.solvedWitness : DeceptionVoice.solved));
  }

  void _murdererWins() {
    _timer?.cancel();
    setState(() {
      _phase = _Phase.result;
      _witnessHunt = false;
      _investigatorsWin = false;
    });
    unawaited(Voice.instance.play(DeceptionVoice.murdererWins));
  }

  void _newGame() {
    _timer?.cancel();
    unawaited(Voice.instance.stop());
    setState(() {
      _phase = _Phase.setup;
      _investigatorsWin = null;
      _witnessHunt = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    const title = Tr('디셉션: 홍콩 살인사건', 'Deception: Murder in Hong Kong', '诡探：香港谋杀案', 'ディセプション：香港殺人事件');
    switch (_phase) {
      case _Phase.setup:
        return CompanionScaffold(title: title, body: _setup());
      case _Phase.night:
        return CompanionScaffold(
          title: const Tr('디셉션 · 밤', 'Deception · Night', '诡探 · 夜晚', 'ディセプション · 夜'),
          dark: true,
          onClose: _newGame,
          body: NightRunner(
            lines: DeceptionRules.nightScript(accomplice: _acc, witness: _wit),
            doneLabel: const Tr('첫 번째 라운드', 'Round 1', '第一轮', '第1ラウンド'),
            onStop: _newGame,
            onDone: () => _startRound(1),
          ),
        );
      case _Phase.rounds:
        return CompanionScaffold(title: title, onClose: _newGame, body: _rounds());
      case _Phase.result:
        return CompanionScaffold(title: title, onClose: _newGame, body: _result());
    }
  }

  Widget _setup() {
    final extras = DeceptionRules.extrasAllowed(_players);
    return ListView(
      padding: const EdgeInsets.fromLTRB(32, 6, 32, 28),
      children: [
        SetupCard(
          title: const Tr('몇 명이 하나요? (법의학자 포함)', 'How many players? (incl. Forensic Scientist)', '几个人玩？（含法医）', '何人で遊びますか？（法医学者を含む）'),
          child: Wrap(spacing: 10, runSpacing: 10, children: [
            for (var n = DeceptionRules.minPlayers; n <= DeceptionRules.maxPlayers; n++)
              PickChip(text: '$n', selected: _players == n, onTap: () => setState(() => _players = n)),
          ]),
        ),
        const SizedBox(height: 14),
        SetupCard(
          title: const Tr('추가 역할 (6명부터)', 'Extra roles (6+ players)', '额外角色（6人起）', '追加の役職（6人から）'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 10, runSpacing: 10, children: [
              _Toggle(
                label: const Tr('공범', 'Accomplice', '帮凶', '共犯者'),
                on: _acc,
                color: _red,
                onTap: extras ? () => setState(() => _accomplice = !_accomplice) : null,
              ),
              _Toggle(
                label: const Tr('목격자', 'Witness', '目击者', '目撃者'),
                on: _wit,
                color: _teal,
                onTap: extras ? () => setState(() => _witness = !_witness) : null,
              ),
            ]),
            const SizedBox(height: 12),
            TrText(DeceptionRules.roleCards(_players, accomplice: _acc, witness: _wit),
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: kInk)),
            const SizedBox(height: 10),
            for (final n in DeceptionRules.notes)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: TrText(n, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: kMuted, height: 1.35)),
              ),
          ]),
        ),
        const SizedBox(height: 22),
        Center(
          child: Wrap(spacing: 16, runSpacing: 12, alignment: WrapAlignment.center, children: [
            BigButton(
              label: const Tr('밤 진행 시작', 'Start the night', '开始夜晚', '夜を始める'),
              icon: Icons.nightlight_round,
              fontSize: 20,
              onTap: () => setState(() => _phase = _Phase.night),
            ),
            BigButton(
              label: const Tr('바로 첫 라운드', 'Skip to round 1', '直接开始第一轮', 'すぐ第1ラウンドへ'),
              icon: Icons.skip_next,
              outlined: true,
              onTap: () => _startRound(1),
            ),
          ]),
        ),
      ],
    );
  }

  Widget _rounds() {
    final total = DeceptionRules.presenters(_players);
    final last = _round >= DeceptionRules.rounds;
    Widget body;
    if (_speaker < 0) {
      body = Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('🔍', style: TextStyle(fontSize: 56)),
        const SizedBox(height: 10),
        TrText(_roundLine.text,
            textAlign: TextAlign.center, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: kInk, height: 1.4)),
        const SizedBox(height: 24),
        BigButton(
          label: const Tr('증거 다 놓음 → 발표 시작', 'Markers placed → start talks', '标记放好 → 开始发言', 'マーカー配置完了 → 発表開始'),
          icon: Icons.record_voice_over_outlined,
          fontSize: 20,
          onTap: _startTalks,
        ),
      ]);
    } else if (!_roundDone) {
      body = Column(mainAxisSize: MainAxisSize.min, children: [
        TrText(
          const Tr('{i}번째 발표 / {n}명', 'Speaker {i} of {n}', '第{i}位发言 / 共{n}人', '{i}人目の発表 / {n}人').fill({'i': '${_speaker + 1}', 'n': '$total'}),
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: kMuted),
        ),
        const SizedBox(height: 6),
        Text('$_left', style: TextStyle(fontSize: 120, fontWeight: FontWeight.w900, color: _left <= 5 ? _red : kInk)),
        SizedBox(
          width: 420,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: _left / DeceptionRules.presentSeconds,
              minHeight: 12,
              backgroundColor: kLine,
              color: _left <= 5 ? _red : kOrange,
            ),
          ),
        ),
        const SizedBox(height: 22),
        BigButton(label: const Tr('다음 사람', 'Next speaker', '下一位', '次の人'), icon: Icons.skip_next, onTap: _nextSpeaker),
      ]);
    } else {
      body = Column(mainAxisSize: MainAxisSize.min, children: [
        Text(last ? '⌛' : '✅', style: const TextStyle(fontSize: 56)),
        const SizedBox(height: 10),
        TrText(
          last
              ? DeceptionVoice.lastRoundOver.text
              : const Tr('{r}라운드 발표가 끝났어요.', 'Round {r} talks are over.', '第{r}轮发言结束。', '第{r}ラウンドの発表が終わりました。').fill({'r': '$_round'}),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: kInk, height: 1.4),
        ),
        const SizedBox(height: 24),
        if (last)
          BigButton(label: const Tr('살인자 승리', 'Murderer wins', '凶手获胜', '殺人犯の勝利'), icon: Icons.flag, color: _red, onTap: _murdererWins)
        else
          BigButton(
            label: const Tr('다음 라운드', 'Next round', '下一轮', '次のラウンド'),
            icon: Icons.arrow_forward,
            fontSize: 20,
            onTap: () => _startRound(_round + 1),
          ),
      ]);
    }
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(32, 4, 32, 0),
        child: Row(children: [
          for (var r = 1; r <= DeceptionRules.rounds; r++)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: r == _round ? kInk : (r < _round ? kLine : Colors.white),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: kLine),
                ),
                child: TrText(const Tr('{r}라운드', 'Round {r}', '第{r}轮', '第{r}R').fill({'r': '$r'}),
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: r == _round ? Colors.white : kBody)),
              ),
            ),
          const Spacer(),
          BigButton(label: const Tr('사건 해결!', 'Case solved!', '破案了！', '事件解決！'), icon: Icons.gavel, color: _teal, onTap: _solved),
        ]),
      ),
      Expanded(child: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: body))),
    ]);
  }

  Widget _result() {
    Widget body;
    if (_witnessHunt) {
      body = Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('👀', style: TextStyle(fontSize: 64)),
        const SizedBox(height: 10),
        TrText(DeceptionVoice.solvedWitness.text,
            textAlign: TextAlign.center, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: kInk, height: 1.4)),
        const SizedBox(height: 24),
        Wrap(spacing: 16, runSpacing: 12, alignment: WrapAlignment.center, children: [
          BigButton(
            label: const Tr('목격자를 찾았어요', 'They found the Witness', '找到了目击者', '目撃者を当てた'),
            icon: Icons.check,
            color: _red,
            onTap: () {
              setState(() => _witnessHunt = false);
              _murdererWins();
            },
          ),
          BigButton(
            label: const Tr('못 찾았어요', 'Wrong guess', '没找到', '外れた'),
            icon: Icons.close,
            color: _teal,
            onTap: () {
              setState(() {
                _witnessHunt = false;
                _investigatorsWin = true;
              });
              unawaited(Voice.instance.play(DeceptionVoice.solved));
            },
          ),
        ]),
      ]);
    } else {
      final win = _investigatorsWin ?? true;
      body = Column(mainAxisSize: MainAxisSize.min, children: [
        Text(win ? '🕵️' : '🔪', style: const TextStyle(fontSize: 72)),
        const SizedBox(height: 10),
        TrText(win ? DeceptionVoice.solved.text : DeceptionVoice.murdererWins.text,
            textAlign: TextAlign.center, style: TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: win ? _teal : _red, height: 1.4)),
        const SizedBox(height: 26),
        BigButton(label: const Tr('새 게임', 'New game', '新游戏', '新しいゲーム'), icon: Icons.casino_outlined, onTap: _newGame),
      ]);
    }
    return Center(child: SingleChildScrollView(padding: const EdgeInsets.all(28), child: body));
  }
}

class _Toggle extends StatelessWidget {
  final Tr label;
  final bool on;
  final Color color;
  final VoidCallback? onTap;
  const _Toggle({required this.label, required this.on, required this.color, this.onTap});

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return GestureDetector(
      onTap: onTap,
      child: Opacity(
        opacity: enabled ? 1 : 0.4,
        child: Container(
          width: 200, // 208차: 칸 크기 통일
          height: 56,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: on ? color.withValues(alpha: 0.12) : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: on ? color : kLine, width: 2),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(on ? Icons.check_box : Icons.check_box_outline_blank, color: on ? color : kMuted),
            const SizedBox(width: 8),
            Flexible(child: TrText(label, maxLines: 1, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: on ? color : kBody))),
          ]),
        ),
      ),
    );
  }
}

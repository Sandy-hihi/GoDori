import 'dart:async';

import 'package:boardpad/models/companion/party_rules.dart';
import 'package:boardpad/widgets/companion/companion_kit.dart';
import 'package:boardpad/widgets/home/home_theme.dart';
import 'package:flutter/material.dart';

/// 201차: 인사이더 진행 — ① 인원·시간 ② 밤(마스터·인사이더 제시어 확인) ③ 질문 타이머 ④ 정답 → 쓴 시간만큼 토론 ⑤ 1차·2차 투표
class InsiderScreen extends StatefulWidget {
  const InsiderScreen({super.key});

  @override
  State<InsiderScreen> createState() => _InsiderScreenState();
}

enum _Phase { setup, night, questions, talk, vote1, result }

const _green = Color(0xFF2E7D4F);
const _red = Color(0xFFB3412F);

class _InsiderScreenState extends State<InsiderScreen> {
  _Phase _phase = _Phase.setup;
  int _players = 5;
  int _seconds = InsiderRules.defaultSeconds;
  bool _black = false; // 209차: 인사이더 블랙
  bool _follower = false;
  bool get _fol => _black && _follower && InsiderRules.followerAllowed(_players);
  int _left = 0;
  int _used = 0;
  Timer? _timer;
  Tr? _resultText;
  bool _lost = false; // 시간 안에 못 맞힘

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(Voice.instance.stop());
    super.dispose();
  }

  void _tick(void Function() onEnd, {VoiceLine? oneMinute}) {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _left--);
      if (_left == 60 && oneMinute != null) unawaited(Voice.instance.play(oneMinute));
      if (_left <= 0) {
        t.cancel();
        onEnd();
      }
    });
  }

  void _startQuestions() {
    setState(() {
      _phase = _Phase.questions;
      _left = _seconds;
    });
    unawaited(Voice.instance.play(InsiderVoice.start));
    _tick(_timeUp, oneMinute: _seconds > 60 ? InsiderVoice.oneMinute : null);
  }

  void _timeUp() {
    _timer?.cancel();
    setState(() {
      _phase = _Phase.result;
      _lost = true;
      _resultText = InsiderVoice.timeout.text;
    });
    unawaited(Voice.instance.play(InsiderVoice.timeout));
  }

  void _correct() {
    _timer?.cancel();
    _used = _seconds - _left;
    setState(() {
      _phase = _Phase.talk;
      _left = InsiderRules.discussionSeconds(_used);
    });
    unawaited(Voice.instance.play(InsiderVoice.correct));
    _tick(_vote1);
  }

  void _vote1() {
    _timer?.cancel();
    setState(() => _phase = _Phase.vote1);
    unawaited(Voice.instance.play(InsiderVoice.vote1));
  }

  void _majorityYes() {
    setState(() {
      _phase = _Phase.result;
      _lost = false;
      _resultText = InsiderRules.majorityYesResult(black: _black, follower: _fol);
    });
  }

  void _majorityNo() {
    setState(() {
      _phase = _Phase.result;
      _lost = false;
      _resultText = InsiderRules.secondVoteResult(follower: _fol);
    });
    unawaited(Voice.instance.play(InsiderVoice.vote2));
  }

  void _newGame() {
    _timer?.cancel();
    unawaited(Voice.instance.stop());
    setState(() {
      _phase = _Phase.setup;
      _resultText = null;
      _lost = false;
    });
  }

  static String _mmss(int s) => '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final title = _black
        ? const Tr('인사이더 블랙', 'Insider Black', '内鬼 黑色版', 'インサイダー・ブラック')
        : const Tr('인사이더', 'Insider', '内鬼', 'インサイダー');
    switch (_phase) {
      case _Phase.setup:
        return CompanionScaffold(title: title, body: _setup());
      case _Phase.night:
        return CompanionScaffold(
          title: const Tr('인사이더 · 제시어 확인', 'Insider · Secret word', '内鬼 · 确认词语', 'インサイダー · お題確認'),
          dark: true,
          onClose: _newGame,
          body: NightRunner(
            lines: InsiderRules.nightScript(follower: _fol),
            doneLabel: const Tr('질문 시작', 'Start questions', '开始提问', '質問開始'),
            onStop: _newGame,
            onDone: _startQuestions,
          ),
        );
      case _Phase.questions:
        return CompanionScaffold(title: title, onClose: _newGame, body: _clock(
          emoji: '❓',
          label: const Tr('질문해서 제시어를 맞혀 보세요', 'Ask questions and find the word', '提问猜出词语', '質問してお題を当てよう'),
          buttons: [
            BigButton(label: const Tr('정답!', 'Correct!', '答对了！', '正解！'), icon: Icons.check_circle_outline, color: _green, fontSize: 22, onTap: _correct),
            BigButton(label: const Tr('포기 (시간 끝)', 'Give up (time\'s up)', '放弃（时间到）', '諦める（時間切れ）'), icon: Icons.timer_off_outlined, outlined: true, onTap: _timeUp),
          ],
        ));
      case _Phase.talk:
        return CompanionScaffold(title: title, onClose: _newGame, body: _clock(
          emoji: '🕵️',
          label: const Tr('누가 인사이더일까요? 토론하세요', 'Who is the Insider? Discuss', '谁是内鬼？讨论吧', 'インサイダーは誰？話し合おう'),
          sub: const Tr('질문에 {t} 썼어요', 'Questions took {t}', '提问用了{t}', '質問に{t}かかりました').fill({'t': _mmss(_used)}),
          buttons: [
            BigButton(label: const Tr('바로 투표', 'Vote now', '立即投票', 'すぐ投票'), icon: Icons.how_to_vote_outlined, onTap: _vote1),
          ],
        ));
      case _Phase.vote1:
        return CompanionScaffold(title: title, onClose: _newGame, body: _vote1View());
      case _Phase.result:
        return CompanionScaffold(title: title, onClose: _newGame, body: _result());
    }
  }

  Widget _setup() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(32, 6, 32, 28),
      children: [
        SetupCard(
          title: const Tr('몇 명이 하나요?', 'How many players?', '几个人玩？', '何人で遊びますか？'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (var n = InsiderRules.minPlayers; n <= InsiderRules.maxPlayers; n++)
                PickChip(text: '$n', selected: _players == n, onTap: () => setState(() => _players = n)),
            ]),
            const SizedBox(height: 12),
            TrText(InsiderRules.roleNoteFor(black: _black, follower: _fol),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: kMuted, height: 1.35)),
          ]),
        ),
        const SizedBox(height: 14),
        // 209차: 인사이더 블랙 — 기본 3분, 팔로워(6명+), NG 질문 카드, 정답자 승리 조건
        SetupCard(
          title: const Tr('어떤 판인가요?', 'Which edition?', '哪个版本？', 'どの版ですか？'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 10, runSpacing: 10, children: [
              PickChip(
                text: const Tr('인사이더', 'Insider', '内鬼', 'インサイダー').of(context),
                selected: !_black,
                onTap: () => setState(() {
                  _black = false;
                  if (_seconds == InsiderRules.blackSeconds) _seconds = InsiderRules.defaultSeconds;
                }),
              ),
              PickChip(
                text: const Tr('인사이더 블랙', 'Insider Black', '内鬼 黑色版', 'インサイダー・ブラック').of(context),
                selected: _black,
                onTap: () => setState(() {
                  _black = true;
                  if (_seconds == InsiderRules.defaultSeconds) _seconds = InsiderRules.blackSeconds;
                }),
              ),
            ]),
            if (_black) ...[
              const SizedBox(height: 14),
              Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
                PickChip(
                  text: const Tr('팔로워 넣기', 'Add Follower', '加入追随者', 'フォロワーを入れる').of(context),
                  selected: _fol,
                  onTap: InsiderRules.followerAllowed(_players) ? () => setState(() => _follower = !_follower) : null,
                ),
                if (!InsiderRules.followerAllowed(_players))
                  const TrText(Tr('팔로워는 6명부터', 'Follower: 6+ players', '追随者需6人以上', 'フォロワーは6人から'),
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: kMuted)),
              ]),
              const SizedBox(height: 10),
              const TrText(InsiderRules.ngNote, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: kMuted, height: 1.35)),
            ],
          ]),
        ),
        const SizedBox(height: 14),
        SetupCard(
          title: const Tr('질문 시간', 'Question time', '提问时间', '質問時間'),
          child: Wrap(spacing: 10, runSpacing: 10, children: [
            for (final m in const [3, 4, 5, 6])
              PickChip(
                text: const Tr('{m}분', '{m} min', '{m}分钟', '{m}分').fill({'m': '$m'}).of(context),
                selected: _seconds == m * 60,
                onTap: () => setState(() => _seconds = m * 60),
              ),
          ]),
        ),
        const SizedBox(height: 22),
        Center(
          child: Wrap(spacing: 16, runSpacing: 12, alignment: WrapAlignment.center, children: [
            BigButton(
              label: const Tr('제시어 확인 시작', 'Start (check the word)', '开始（确认词语）', '開始（お題確認）'),
              icon: Icons.nightlight_round,
              fontSize: 20,
              onTap: () => setState(() => _phase = _Phase.night),
            ),
            BigButton(
              label: const Tr('바로 질문 시작', 'Skip to questions', '直接开始提问', 'すぐ質問開始'),
              icon: Icons.skip_next,
              outlined: true,
              onTap: _startQuestions,
            ),
          ]),
        ),
      ],
    );
  }

  Widget _clock({required String emoji, required Tr label, Tr? sub, required List<Widget> buttons}) {
    final warn = _left <= 60;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(emoji, style: const TextStyle(fontSize: 56)),
          const SizedBox(height: 8),
          TrText(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: kInk)),
          if (sub != null) ...[
            const SizedBox(height: 6),
            TrText(sub, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: kMuted)),
          ],
          Text(_mmss(_left.clamp(0, 99999).toInt()),
              style: TextStyle(fontSize: 110, fontWeight: FontWeight.w900, color: warn ? _red : kInk)),
          const SizedBox(height: 18),
          Wrap(spacing: 16, runSpacing: 12, alignment: WrapAlignment.center, children: buttons),
        ]),
      ),
    );
  }

  Widget _vote1View() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('🗳️', style: TextStyle(fontSize: 56)),
          const SizedBox(height: 10),
          TrText(InsiderVoice.vote1.text,
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: kInk, height: 1.4)),
          const SizedBox(height: 8),
          const TrText(Tr('정답을 맞힌 사람이 인사이더라고 생각하면 손을 드세요.', 'Raise your hand if you think the guesser is the Insider.',
              '认为答对的人是内鬼就举手。', '正解した人がインサイダーだと思ったら手を挙げてください。'),
              textAlign: TextAlign.center, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: kMuted)),
          const SizedBox(height: 24),
          Wrap(spacing: 16, runSpacing: 12, alignment: WrapAlignment.center, children: [
            BigButton(label: const Tr('과반이 손 들었어요', 'Majority raised', '过半数举手', '過半数が挙手'), icon: Icons.pan_tool_outlined, onTap: _majorityYes),
            BigButton(label: const Tr('과반이 아니에요', 'Not a majority', '未过半数', '過半数ではない'), icon: Icons.do_not_touch_outlined, outlined: true, onTap: _majorityNo),
          ]),
        ]),
      ),
    );
  }

  Widget _result() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_lost ? '⌛' : '🔎', style: const TextStyle(fontSize: 64)),
          const SizedBox(height: 12),
          if (_resultText != null)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: TrText(_resultText!,
                  textAlign: TextAlign.center, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: _lost ? _red : kInk, height: 1.45)),
            ),
          const SizedBox(height: 26),
          BigButton(label: const Tr('새 게임', 'New game', '新游戏', '新しいゲーム'), icon: Icons.casino_outlined, onTap: _newGame),
        ]),
      ),
    );
  }
}

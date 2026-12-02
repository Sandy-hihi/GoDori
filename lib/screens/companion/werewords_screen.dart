import 'dart:async';

import 'package:boardpad/models/companion/werewords_rules.dart';
import 'package:boardpad/widgets/companion/companion_kit.dart';
import 'package:boardpad/widgets/home/home_theme.dart';
import 'package:flutter/material.dart';

/// 234차: 한밤의 수수께끼 (Werewords) 진행
/// ① 인원·하수인·관찰자·단어 난이도·질문 시간 ② 밤(시장이 화면에서 단어 고르기 → 늑대인간·예언자가 화면에서 단어 확인)
/// ③ 질문 타이머 ④ 맞힘 → 늑대인간이 15초 안에 예언자 지목 / 못 맞힘 → 1분 이야기 → 3·2·1 지목 ⑤ 결과 안내
class WerewordsScreen extends StatefulWidget {
  const WerewordsScreen({super.key});

  @override
  State<WerewordsScreen> createState() => _WerewordsScreenState();
}

enum _Phase { setup, night, questions, seerHunt, vote, result }

const _wolf = Color(0xFFB3412F);
const _village = Color(0xFF2F6FED);
const _green = Color(0xFF2E7D4F);

class _WerewordsScreenState extends State<WerewordsScreen> {
  _Phase _phase = _Phase.setup;
  int _players = 5;
  bool _minion = false;
  bool _beholder = false;
  WordLevel _level = WordLevel.easy;
  int _seconds = WerewordsRules.defaultSeconds;

  // 밤
  List<WerewordsStep> _steps = const [];
  int _step = 0;
  int _left = 0;
  int _run = 0;
  List<Tr> _choices = const [];
  Tr? _word;
  Completer<void>? _picked;

  // 낮
  Timer? _timer;
  Tr? _resultTitle;
  List<Tr> _resultNotes = const [];

  @override
  void dispose() {
    _run++;
    _timer?.cancel();
    unawaited(Voice.instance.stop());
    super.dispose();
  }

  bool _alive(int id) => mounted && id == _run;

  // ───────── 밤 ─────────
  Future<void> _startNight() async {
    final id = ++_run;
    _timer?.cancel();
    final old = _picked; // 단어 고르기를 기다리던 예전 진행은 끝냄
    if (old != null && !old.isCompleted) old.complete();
    await Voice.instance.stop();
    setState(() {
      _phase = _Phase.night;
      _steps = WerewordsRules.nightSteps(minion: _minion, beholder: _beholder);
      _step = 0;
      _left = 0;
      _word = null;
      _choices = WerewordsRules.wordChoices(_level);
    });
    for (var i = 0; i < _steps.length; i++) {
      if (!_alive(id)) return;
      final st = _steps[i];
      setState(() {
        _step = i;
        _left = 0;
      });
      await Voice.instance.play(st.line);
      if (!_alive(id)) return;
      if (st.pickWord) {
        _picked = Completer<void>();
        await _picked!.future;
        if (!_alive(id)) return;
        continue;
      }
      for (var s = st.pause; s > 0; s--) {
        setState(() => _left = s);
        await Future.delayed(const Duration(seconds: 1));
        if (!_alive(id)) return;
      }
    }
    if (!_alive(id)) return;
    _startQuestions();
  }

  void _pickWord(Tr w) {
    setState(() => _word = w);
    final c = _picked;
    if (c != null && !c.isCompleted) c.complete();
  }

  // ───────── 질문 ─────────
  void _startQuestions() {
    _timer?.cancel();
    setState(() {
      _phase = _Phase.questions;
      _left = _seconds;
    });
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _left--);
      if (_left == 60 && _seconds > 60) unawaited(Voice.instance.play(WerewordsVoice.oneMinute));
      if (_left <= 0) {
        t.cancel();
        _notGuessed();
      }
    });
  }

  void _guessed() {
    _timer?.cancel();
    setState(() {
      _phase = _Phase.seerHunt;
      _left = WerewordsRules.seerHuntSeconds;
    });
    unawaited(() async {
      await Voice.instance.play(WerewordsVoice.correct);
      if (!mounted || _phase != _Phase.seerHunt) return;
      _timer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) {
          t.cancel();
          return;
        }
        setState(() => _left--);
        if (_left <= 0) t.cancel();
      });
    }());
  }

  void _notGuessed() {
    _timer?.cancel();
    setState(() => _phase = _Phase.vote);
    unawaited(Voice.instance.play(WerewordsVoice.timeout));
  }

  void _finish(Tr title, List<Tr> notes) {
    _timer?.cancel();
    setState(() {
      _phase = _Phase.result;
      _resultTitle = title;
      _resultNotes = notes;
    });
  }

  void _newGame() {
    _run++;
    _timer?.cancel();
    unawaited(Voice.instance.stop());
    setState(() => _phase = _Phase.setup);
  }

  static String _mmss(int s) => '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    const title = Tr('한밤의 수수께끼', 'Werewords', '一夜猜词', 'ワンナイト人狼ワード');
    switch (_phase) {
      case _Phase.setup:
        return CompanionScaffold(title: title, body: _setup());
      case _Phase.night:
        return CompanionScaffold(
          title: const Tr('한밤의 수수께끼 · 밤', 'Werewords · Night', '一夜猜词 · 夜晚', 'ワンナイト人狼ワード · 夜'),
          dark: true,
          onClose: _newGame,
          body: _night(),
        );
      case _Phase.questions:
        return CompanionScaffold(title: title, onClose: _newGame, body: _questions());
      case _Phase.seerHunt:
        return CompanionScaffold(title: title, onClose: _newGame, body: _seerHunt());
      case _Phase.vote:
        return CompanionScaffold(
          title: title,
          onClose: _newGame,
          body: DayTalkVote(
            title: const Tr('누가 늑대인간일까요?', 'Who are the werewolves?', '谁是狼人？', '人狼は誰でしょう？'),
            subtitle: const Tr('단어를 못 맞혔어요. 1분 동안 이야기한 뒤 늑대인간을 지목하세요.', 'The word wasn\'t found. Talk for one minute, then point at a werewolf.',
                '没猜出词语。讨论一分钟后指认狼人。', '言葉は当たりませんでした。1分話し合ってから人狼を指さしてください。'),
            minuteChoices: const [WerewordsRules.voteTalkMinutes, 2],
            defaultMinutes: WerewordsRules.voteTalkMinutes,
            emoji: '🐺',
            countdown: [WerewolfVoice.three, WerewolfVoice.two, WerewolfVoice.one, WerewordsVoice.point],
            resultNotes: [
              if (_word != null)
                const Tr('마법의 단어는 \'{w}\'였어요.', 'The secret word was "{w}".', '秘密词语是"{w}"。', '秘密の言葉は「{w}」でした。').fillEach('w', _word!),
              ...WerewordsRules.notGuessedNotes,
            ],
            onNewGame: _newGame,
          ),
        );
      case _Phase.result:
        return CompanionScaffold(title: title, onClose: _newGame, body: _result());
    }
  }

  Widget _setup() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(32, 6, 32, 28),
      children: [
        SetupCard(
          title: const Tr('몇 명이 하나요? (시장 포함)', 'How many players? (incl. Mayor)', '几个人玩？（含村长）', '何人で遊びますか？（村長を含む）'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (var n = WerewordsRules.minPlayers; n <= WerewordsRules.maxPlayers; n++)
                PickChip(text: '$n', selected: _players == n, onTap: () => setState(() => _players = n)),
            ]),
            const SizedBox(height: 12),
            TrText(WerewordsRules.roleCardsText(_players, minion: _minion, beholder: _beholder),
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: kInk)),
            const SizedBox(height: 8),
            const TrText(WerewordsRules.mayorNote, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: kMuted, height: 1.35)),
          ]),
        ),
        const SizedBox(height: 14),
        SetupCard(
          title: const Tr('추가 역할 (마을주민 대신)', 'Optional roles (replace Villagers)', '可选角色（替换村民）', '追加の役職（村人の代わり）'),
          child: Wrap(spacing: 10, runSpacing: 10, children: [
            PickChip(
              text: const Tr('하수인', 'Minion', '爪牙', '手下').of(context),
              selected: _minion,
              onTap: () => setState(() => _minion = !_minion),
            ),
            PickChip(
              text: const Tr('관찰자', 'Beholder', '旁观者', '観察者').of(context),
              selected: _beholder,
              onTap: () => setState(() => _beholder = !_beholder),
            ),
          ]),
        ),
        const SizedBox(height: 14),
        SetupCard(
          title: const Tr('단어 난이도 · 질문 시간', 'Word level · question time', '词语难度 · 提问时间', '言葉の難しさ · 質問時間'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (final l in WordLevel.values) PickChip(text: wordLevelNames[l]!.of(context), selected: _level == l, onTap: () => setState(() => _level = l)),
            ]),
            const SizedBox(height: 12),
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (final m in const [3, 4, 5, 6])
                PickChip(
                  text: const Tr('{m}분', '{m} min', '{m}分钟', '{m}分').fill({'m': '$m'}).of(context),
                  selected: _seconds == m * 60,
                  onTap: () => setState(() => _seconds = m * 60),
                ),
            ]),
            const SizedBox(height: 10),
            const TrText(WerewordsRules.tokensNote, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: kMuted, height: 1.35)),
          ]),
        ),
        const SizedBox(height: 22),
        Center(
          child: BigButton(
            label: const Tr('밤 진행 시작', 'Start the night', '开始夜晚', '夜を始める'),
            icon: Icons.nightlight_round,
            fontSize: 20,
            onTap: _startNight,
          ),
        ),
      ],
    );
  }

  Widget _night() {
    if (_steps.isEmpty) return const SizedBox.shrink();
    final st = _steps[_step.clamp(0, _steps.length - 1).toInt()];
    Widget extra = const SizedBox.shrink();
    if (st.pickWord && _word == null) {
      extra = Column(children: [
        const SizedBox(height: 22),
        Wrap(spacing: 16, runSpacing: 16, alignment: WrapAlignment.center, children: [
          for (final w in _choices)
            Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () => _pickWord(w),
                child: Container(
                  width: 240,
                  padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 14),
                  alignment: Alignment.center,
                  child: TrText(w, textAlign: TextAlign.center, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: kInk)),
                ),
              ),
            ),
        ]),
        const SizedBox(height: 14),
        TextButton.icon(
          onPressed: () => setState(() => _choices = WerewordsRules.wordChoices(_level)),
          icon: const Icon(Icons.refresh, color: kAmber),
          label: const TrText(Tr('다른 단어 보기', 'Show other words', '换一批词语', '別の言葉を見る'), style: TextStyle(color: kAmber, fontWeight: FontWeight.w800)),
        ),
      ]);
    } else if (st.showWord && _word != null) {
      extra = Column(children: [
        const SizedBox(height: 22),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 22),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(22)),
          child: TrText(_word!, style: const TextStyle(fontSize: 54, fontWeight: FontWeight.w900, color: kInk)),
        ),
      ]);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 10, 40, 28),
      child: Column(children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: (_step + 1) / _steps.length,
            minHeight: 8,
            backgroundColor: Colors.white12,
            valueColor: const AlwaysStoppedAnimation(kAmber),
          ),
        ),
        Expanded(
          child: Center(
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.nightlight_round, color: kAmber, size: 48),
                const SizedBox(height: 18),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1000),
                  child: TrText(st.line.text,
                      textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.w800, height: 1.35)),
                ),
                extra,
                if (_left > 0 && !st.pickWord) ...[
                  const SizedBox(height: 18),
                  Text('$_left', style: const TextStyle(color: kAmber, fontSize: 64, fontWeight: FontWeight.w900, height: 1)),
                ],
              ]),
            ),
          ),
        ),
        BigButton(
          label: const Tr('처음부터 다시', 'Restart', '从头开始', '最初から'),
          icon: Icons.replay,
          color: Colors.white,
          outlined: true,
          onTap: _startNight,
        ),
      ]),
    );
  }

  Widget _questions() {
    final warn = _left <= 60;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('❓', style: TextStyle(fontSize: 52)),
          const SizedBox(height: 6),
          const TrText(Tr('시장에게 질문해서 마법의 단어를 맞혀 보세요', 'Ask the Mayor and find the secret word', '向村长提问，猜出秘密词语', '村長に質問して秘密の言葉を当てよう'),
              textAlign: TextAlign.center, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: kInk)),
          Text(_mmss(_left.clamp(0, 99999).toInt()), style: TextStyle(fontSize: 110, fontWeight: FontWeight.w900, color: warn ? _wolf : kInk)),
          const SizedBox(height: 12),
          Wrap(spacing: 16, runSpacing: 12, alignment: WrapAlignment.center, children: [
            BigButton(label: const Tr('정답!', 'Correct!', '答对了！', '正解！'), icon: Icons.check_circle_outline, color: _green, fontSize: 22, onTap: _guessed),
            BigButton(
              label: const Tr('예/아니요 토큰이 다 떨어졌어요', 'Out of yes/no tokens', '是/否标记用完了', 'はい・いいえトークンが尽きた'),
              icon: Icons.block,
              outlined: true,
              onTap: _notGuessed,
            ),
          ]),
        ]),
      ),
    );
  }

  Widget _seerHunt() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('🐺🔍', style: TextStyle(fontSize: 52)),
          const SizedBox(height: 8),
          TrText(WerewordsVoice.correct.text,
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: kInk, height: 1.4)),
          Text('$_left', style: TextStyle(fontSize: 96, fontWeight: FontWeight.w900, color: _left <= 5 ? _wolf : kInk)),
          const SizedBox(height: 12),
          Wrap(spacing: 16, runSpacing: 12, alignment: WrapAlignment.center, children: [
            BigButton(
              label: const Tr('예언자를 맞혔어요', 'They found the Seer', '找到了预言家', '占い師を当てた'),
              icon: Icons.check,
              color: _wolf,
              onTap: () => _finish(const Tr('늑대인간 승리!', 'Werewolves win!', '狼人获胜！', '人狼の勝ち！'), WerewordsRules.guessedNotes),
            ),
            BigButton(
              label: const Tr('못 맞혔어요', 'Wrong guess', '没找到', '外れた'),
              icon: Icons.close,
              color: _village,
              onTap: () => _finish(const Tr('마을 승리!', 'The village wins!', '村庄获胜！', '村の勝ち！'), WerewordsRules.guessedNotes),
            ),
          ]),
        ]),
      ),
    );
  }

  Widget _result() {
    final wolves = _resultTitle?.ko.contains('늑대') ?? false;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(wolves ? '🐺' : '🏡', style: const TextStyle(fontSize: 72)),
          const SizedBox(height: 8),
          if (_resultTitle != null)
            TrText(_resultTitle!, style: TextStyle(fontSize: 40, fontWeight: FontWeight.w900, color: wolves ? _wolf : _village)),
          if (_word != null) ...[
            const SizedBox(height: 10),
            TrText(const Tr('마법의 단어: {w}', 'Secret word: {w}', '秘密词语：{w}', '秘密の言葉：{w}').fillEach('w', _word!),
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: kBody)),
          ],
          const SizedBox(height: 16),
          for (final n in _resultNotes)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: TrText(n, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: kMuted)),
              ),
            ),
          const SizedBox(height: 20),
          BigButton(label: const Tr('새 게임', 'New game', '新游戏', '新しいゲーム'), icon: Icons.casino_outlined, onTap: _newGame),
        ]),
      ),
    );
  }
}

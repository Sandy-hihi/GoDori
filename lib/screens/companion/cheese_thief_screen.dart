import 'dart:async';

import 'package:boardpad/models/companion/cheese_thief_rules.dart';
import 'package:boardpad/widgets/companion/companion_kit.dart';
import 'package:boardpad/widgets/home/home_theme.dart';
import 'package:flutter/material.dart';

/// 173차: 누가 치즈를 훔쳤을까? 진행 — ① 인원 고르기 ② 밤(1시~6시 깨우기, 부하 고르기 — 기기 음성) ③ 낮(토론 타이머 → 3·2·1 지목)
class CheeseThiefScreen extends StatefulWidget {
  const CheeseThiefScreen({super.key});

  @override
  State<CheeseThiefScreen> createState() => _CheeseThiefScreenState();
}

enum _Phase { setup, night, day }

const _cheese = Color(0xFFF2B233);

class _CheeseThiefScreenState extends State<CheeseThiefScreen> {
  _Phase _phase = _Phase.setup;
  int _players = 5;
  int _wake = 10;
  bool _fallMouse = false;

  // 낮
  int _talkMinutes = 3; // 0 = 제한 없음
  int _talkLeft = 0; // 남은 초
  Timer? _talkTimer;
  String? _voteShow; // 3 · 2 · 1 · 지목!
  bool _voted = false;
  int _voteRun = 0;

  @override
  void dispose() {
    _talkTimer?.cancel();
    _voteRun++;
    super.dispose();
  }

  void _toDay() {
    _talkTimer?.cancel();
    setState(() {
      _phase = _Phase.day;
      _talkLeft = 0;
      _voteShow = null;
      _voted = false;
    });
  }

  void _startTalk() {
    _talkTimer?.cancel();
    if (_talkMinutes == 0) {
      setState(() => _talkLeft = -1); // 제한 없음
      return;
    }
    setState(() => _talkLeft = _talkMinutes * 60);
    _talkTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _talkLeft--);
      if (_talkLeft == 30) {
        Narrator.instance.shout(const Tr('30초 남았어요!', '30 seconds left!', '还剩30秒！', '残り30秒！').text);
      }
      if (_talkLeft <= 0) {
        t.cancel();
        _vote();
      }
    });
  }

  Future<void> _vote() async {
    _talkTimer?.cancel();
    final id = ++_voteRun;
    setState(() {
      _talkLeft = 0;
      _voted = false;
      _voteShow = '';
    });
    await Narrator.instance.say(const Tr('치즈 도둑은 누구일까요?', 'Who is the Cheese Thief?', '谁是奶酪小偷？', 'チーズ泥棒は誰でしょう？').text);
    for (final n in const [
      Tr('셋', 'Three', '三', '3'),
      Tr('둘', 'Two', '二', '2'),
      Tr('하나', 'One', '一', '1'),
    ]) {
      if (!mounted || id != _voteRun) return;
      setState(() => _voteShow = n.text);
      Narrator.instance.shout(n.text);
      await Future.delayed(const Duration(milliseconds: 1000));
    }
    if (!mounted || id != _voteRun) return;
    const go = Tr('지목!', 'Vote!', '指认！', '指さして！');
    setState(() => _voteShow = go.text);
    Narrator.instance.shout(go.text);
    await Future.delayed(const Duration(milliseconds: 1600));
    if (!mounted || id != _voteRun) return;
    setState(() {
      _voteShow = null;
      _voted = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    switch (_phase) {
      case _Phase.setup:
        return CompanionScaffold(
          title: const Tr('누가 치즈를 훔쳤을까?', 'Cheese Thief', '谁偷了奶酪？', 'チーズ泥棒は誰だ？'),
          body: _setup(),
        );
      case _Phase.night:
        return CompanionScaffold(
          title: const Tr('누가 치즈를 훔쳤을까? · 밤', 'Cheese Thief · Night', '谁偷了奶酪？· 夜晚', 'チーズ泥棒 · 夜'),
          dark: true,
          onClose: () => setState(() => _phase = _Phase.setup),
          body: NightRunner(
            lines: CheeseThiefRules.nightScript(_players, wake: _wake),
            doneLabel: const Tr('낮으로', 'Go to day', '进入白天', '昼へ'),
            onStop: () => setState(() => _phase = _Phase.setup),
            onDone: _toDay,
          ),
        );
      case _Phase.day:
        return CompanionScaffold(
          title: const Tr('누가 치즈를 훔쳤을까? · 낮', 'Cheese Thief · Day', '谁偷了奶酪？· 白天', 'チーズ泥棒 · 昼'),
          onClose: () {
            _talkTimer?.cancel();
            _voteRun++;
            setState(() => _phase = _Phase.setup);
          },
          body: _day(),
        );
    }
  }

  Widget _setup() {
    final notes = CheeseThiefRules.setupNotes(_players, fallMouse: _fallMouse);
    return ListView(
      padding: const EdgeInsets.fromLTRB(32, 6, 32, 28),
      children: [
        SetupCard(
          title: const Tr('몇 명이 하나요?', 'How many players?', '几个人玩？', '何人で遊びますか？'),
          child: Wrap(spacing: 10, runSpacing: 10, children: [
            for (var n = CheeseThiefRules.minPlayers; n <= CheeseThiefRules.maxPlayers; n++)
              PickChip(
                text: '$n',
                selected: _players == n,
                onTap: () => setState(() {
                  _players = n;
                  if (!CheeseThiefRules.fallMouseAllowed(n)) _fallMouse = false;
                }),
              ),
          ]),
        ),
        const SizedBox(height: 14),
        SetupCard(
          title: const Tr('이번 게임 규칙', 'Rules for this game', '本局规则', '今回のルール'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final t in notes)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 3),
                    child: Icon(Icons.circle, size: 9, color: _cheese),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                      child: TrText(t,
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: kInk, height: 1.4))),
                ]),
              ),
            const SizedBox(height: 4),
            const TrText(
              Tr('모두 컵 안에서 주사위를 굴리고 몰래 확인한 뒤, 컵을 치즈 쪽으로 살짝 밀어 두세요. 그 숫자가 깨어나는 시간이에요.',
                  'Everyone rolls their die inside the cup, peeks secretly, and slides the cup toward the cheese. That number is your wake-up hour.',
                  '每人在杯子里掷骰子并偷偷查看，然后把杯子轻轻推向奶酪。这个数字就是你醒来的时间。',
                  '全員カップの中でサイコロを振ってこっそり確認し、カップをチーズの方へ少し押し出します。その数字が起きる時刻です。'),
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: kMuted, height: 1.4),
            ),
          ]),
        ),
        const SizedBox(height: 14),
        SetupCard(
          title: const Tr('진행 설정', 'Settings', '设置', '設定'),
          child: Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            const TrText(Tr('깨어 있는 시간', 'Awake time', '醒着的时间', '起きている時間'),
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: kBody)),
            for (final s in const [7, 10, 15])
              PickChip(text: '$s″', selected: _wake == s, onTap: () => setState(() => _wake = s)),
            if (CheeseThiefRules.fallMouseAllowed(_players)) ...[
              const SizedBox(width: 18),
              PickChip(
                text:
                    '${const Tr('떨어진 생쥐 카드', 'Fall Mouse card', '摔倒鼠卡', '転んだネズミカード').of(context)} ${_fallMouse ? '✓' : ''}',
                selected: _fallMouse,
                onTap: () => setState(() => _fallMouse = !_fallMouse),
              ),
            ],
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
              label: const Tr('바로 낮으로', 'Skip to day', '直接进入白天', 'すぐ昼へ'),
              icon: Icons.wb_sunny_outlined,
              outlined: true,
              onTap: _toDay,
            ),
          ]),
        ),
      ],
    );
  }

  Widget _day() {
    if (_voteShow != null) {
      return Center(
        child: Text(_voteShow!.isEmpty ? '🧀' : _voteShow!,
            style: const TextStyle(fontSize: 120, fontWeight: FontWeight.w900, color: kOrange)),
      );
    }
    if (_voted) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(60, 20, 60, 28),
        children: [
          const Center(
            child: TrText(Tr('결과 확인', 'Results', '结果', '結果'),
                style: TextStyle(fontSize: 34, fontWeight: FontWeight.w900, color: kInk)),
          ),
          const SizedBox(height: 20),
          for (final t in CheeseThiefRules.resultNotes(fallMouse: _fallMouse))
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('🧀 ', style: TextStyle(fontSize: 20)),
                Expanded(
                    child: TrText(t,
                        style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700, color: kInk, height: 1.4))),
              ]),
            ),
          const SizedBox(height: 18),
          Center(
            child: Wrap(spacing: 16, runSpacing: 12, alignment: WrapAlignment.center, children: [
              BigButton(
                label: const Tr('다시 지목하기', 'Vote again', '重新指认', 'もう一度指さす'),
                icon: Icons.replay,
                outlined: true,
                onTap: _vote,
              ),
              BigButton(
                label: const Tr('새 게임', 'New game', '新游戏', '新しいゲーム'),
                icon: Icons.casino_outlined,
                onTap: () => setState(() => _phase = _Phase.setup),
              ),
            ]),
          ),
        ],
      );
    }
    final talking = _talkLeft != 0;
    return Center(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('🧀', style: TextStyle(fontSize: 64)),
          const SizedBox(height: 8),
          const TrText(
            Tr('치즈가 사라졌어요! 누가 훔쳤는지 이야기해 보세요.', 'The cheese is gone! Talk about who stole it.', '奶酪不见了！讨论一下是谁偷的。',
                'チーズが消えました！誰が盗んだか話し合いましょう。'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: kInk),
          ),
          const SizedBox(height: 6),
          const TrText(
            Tr('카드와 주사위는 보여 주면 안 돼요', 'No showing cards or dice', '不能出示卡牌和骰子', 'カードとサイコロは見せてはいけません'),
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: kMuted),
          ),
          const SizedBox(height: 24),
          if (talking)
            Text(
              _talkLeft < 0 ? '∞' : '${_talkLeft ~/ 60}:${(_talkLeft % 60).toString().padLeft(2, '0')}',
              style: TextStyle(
                  fontSize: 96,
                  fontWeight: FontWeight.w900,
                  color: _talkLeft > 0 && _talkLeft <= 30 ? const Color(0xFFD64545) : kInk,
                  height: 1),
            )
          else
            Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
              const Padding(
                padding: EdgeInsets.only(top: 10, right: 6),
                child: TrText(Tr('토론 시간', 'Discussion', '讨论时间', '話し合い'),
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: kBody)),
              ),
              for (final m in const [2, 3, 5])
                PickChip(
                    text: const Tr('{m}분', '{m} min', '{m}分钟', '{m}分').fill({'m': '$m'}).of(context),
                    selected: _talkMinutes == m,
                    onTap: () => setState(() => _talkMinutes = m)),
              PickChip(
                  text: const Tr('제한 없음', 'No limit', '不限时', '制限なし').of(context),
                  selected: _talkMinutes == 0,
                  onTap: () => setState(() => _talkMinutes = 0)),
            ]),
          const SizedBox(height: 26),
          Wrap(spacing: 16, runSpacing: 12, alignment: WrapAlignment.center, children: [
            if (!talking)
              BigButton(
                label: const Tr('토론 시작', 'Start discussion', '开始讨论', '話し合い開始'),
                icon: Icons.forum_outlined,
                onTap: _startTalk,
              ),
            BigButton(
              label: const Tr('지금 지목하기 (3·2·1)', 'Vote now (3·2·1)', '现在指认（3·2·1）', '今すぐ指さす（3·2·1）'),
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

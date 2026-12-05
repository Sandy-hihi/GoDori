import 'dart:async';
import 'dart:math' show Random;

import 'package:boardpad/models/companion/ready_set_bet_commentary.dart';
import 'package:boardpad/models/companion/ready_set_bet_race.dart';
import 'package:boardpad/widgets/companion/companion_kit.dart';
import 'package:boardpad/widgets/home/home_theme.dart';
import 'package:flutter/material.dart';

/// 173차: 레디 셋 벳 경마 — 패드가 주사위를 계속 굴리고 말 9마리가 화면에서 달림(공식 앱처럼 하우스 역할)
/// 손님들은 베팅판에만 집중 · 빨간 선을 말 3마리가 넘으면 '베팅 마감' · 결승 뒤 1·2·3등과 특수 결과 확인용 숫자
class ReadySetBetScreen extends StatefulWidget {
  const ReadySetBetScreen({super.key});

  @override
  State<ReadySetBetScreen> createState() => _ReadySetBetScreenState();
}

const _blue = Color(0xFF2F6FED);
const _orange = Color(0xFFF08A24);
const _red = Color(0xFFD64545);
const _seven = Color(0xFF3B3631);
const _turf = Color(0xFF2E7D4F);

Color rsbColor(RsbColor c) => switch (c) {
      RsbColor.blue => _blue,
      RsbColor.orange => _orange,
      RsbColor.red => _red,
      RsbColor.none => _seven,
    };

const Map<RsbColor, Tr> _colorNames = {
  RsbColor.blue: Tr('파랑', 'Blue', '蓝色', '青'),
  RsbColor.orange: Tr('주황', 'Orange', '橙色', 'オレンジ'),
  RsbColor.red: Tr('빨강', 'Red', '红色', '赤'),
  RsbColor.none: Tr('색 없음(7)', 'No color (7)', '无颜色（7）', '色なし（7）'),
};

class _ReadySetBetScreenState extends State<ReadySetBetScreen> {
  int _raceNo = 1;
  int _redLine = RsbRace.defaultRedLine;
  int _speedMs = 2300; // 254차: 손님이 베팅할 틈이 있게 전체적으로 느리게 (예전 보통 1300)
  late RsbRace _race = RsbRace(redLine: _redLine);
  RsbCommentator _caster = RsbCommentator();
  RsbRoll? _last;
  String? _caption; // 189차: 중계 자막
  bool _running = false;
  bool _started = false;
  String? _countdown;
  int _run = 0;

  @override
  void dispose() {
    _run++;
    super.dispose();
  }

  bool _alive(int id) => mounted && id == _run;

  void _newRace({bool next = false}) {
    _run++;
    Voice.instance.stop();
    setState(() {
      if (next && _raceNo < 4) _raceNo++;
      _race = RsbRace(redLine: _redLine);
      _caster = RsbCommentator();
      _last = null;
      _caption = null;
      _running = false;
      _started = false;
      _countdown = null;
    });
  }

  /// 253차: 더빙을 나눠 하는 동안 — 더빙 안 된 대사는 더빙된 비슷한 대사로(목소리가 섞이지 않게)
  static VoiceLine _dub(VoiceLine l) => RaceVoice.preferDubbed(l, (v) => Voice.instance.fileOf(v) != null);

  /// 189차: 중계 대사 — 화면 아래 자막 + 소리(더빙 파일 또는 기기 음성)
  void _say(VoiceLine raw, int priority) {
    final line = _dub(raw);
    if (Voice.instance.offer(line, priority) || priority >= 3) {
      setState(() => _caption = line.text.text);
    }
  }

  Future<void> _start() async {
    final id = ++_run;
    setState(() => _started = true);
    final ready = _dub(Random().nextBool() ? RaceVoice.ready : RaceVoice.ready2); // 193차: 출발 멘트 두 가지
    setState(() => _caption = ready.text.text);
    await Voice.instance.play(ready);
    for (final n in const [RaceVoice.three, RaceVoice.two, RaceVoice.one]) {
      if (!_alive(id)) return;
      setState(() => _countdown = n.text.text);
      unawaited(Voice.instance.play(n));
      await Future.delayed(const Duration(milliseconds: 850));
    }
    if (!_alive(id)) return;
    final go = _dub(Random().nextBool() ? RaceVoice.go : RaceVoice.go2);
    setState(() {
      _countdown = go.text.text;
      _caption = go.text.text;
    });
    unawaited(Voice.instance.play(go, priority: 3));
    await Future.delayed(const Duration(milliseconds: 1100));
    if (!_alive(id)) return;
    setState(() => _countdown = null);
    _loop(id);
  }

  void _resume() => _loop(++_run);

  void _pause() {
    _run++;
    setState(() => _running = false);
  }

  Future<void> _loop(int id) async {
    setState(() => _running = true);
    while (_alive(id) && !_race.finished) {
      final before = List.of(_race.pos);
      final r = _race.roll();
      final call = _caster.after(before, _race, r);
      setState(() => _last = r);
      if (r.finished) {
        final win = _dub(call.line);
        setState(() => _caption = win.text.text);
        await Voice.instance.play(win, priority: call.priority);
        final s2 = _caster.secondPlace(_race);
        final second = s2 == null ? null : _dub(s2);
        if (second != null && _alive(id)) {
          setState(() => _caption = second.text.text);
          await Voice.instance.play(second, priority: 5);
        }
        final t3 = _caster.thirdPlace(_race); // 193차
        final third = t3 == null ? null : _dub(t3);
        if (third != null && _alive(id)) {
          setState(() => _caption = third.text.text);
          await Voice.instance.play(third, priority: 5);
        }
        break;
      }
      _say(call.line, call.priority);
      // 중요한 중계(선두·마감)가 나오면 조금 더 기다려 대사가 들리게
      final extra = r.betsJustClosed ? 1300 : (call.priority >= 3 ? 600 : 0);
      await Future.delayed(Duration(milliseconds: _speedMs + extra));
      // 254차: 중계 대사가 아직 나오는 중이면 끝날 때까지(최대 4초) 기다렸다가 조금 쉬고 다음 말 — 대사가 끊기지 않게
      var waited = 0;
      while (_alive(id) && Voice.instance.busy && waited < 4000) {
        await Future.delayed(const Duration(milliseconds: 100));
        waited += 100;
      }
      if (waited > 0 && _alive(id)) await Future.delayed(const Duration(milliseconds: 350));
    }
    if (!_alive(id)) return;
    setState(() => _running = false);
    if (_race.finished) {
      await Future.delayed(const Duration(milliseconds: 900));
      if (_alive(id)) _showResult();
    }
  }

  void _showResult() {
    showDialog<void>(context: context, builder: (_) => _ResultDialog(result: _race.result()));
  }

  @override
  Widget build(BuildContext context) {
    return CompanionScaffold(
      title: const Tr('레디 셋 벳 · 경마', 'Ready Set Bet · Race', '赛马下注 · 比赛', 'レディ・セット・ベット · レース'),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(children: [
          _topRow(),
          const SizedBox(height: 10),
          Expanded(
            child: Stack(children: [
              Positioned.fill(child: _Track(race: _race, last: _last)),
              if (_caption != null && _countdown == null)
                Positioned(
                  left: 110,
                  right: 16,
                  bottom: 12,
                  child: Center(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      child: Container(
                        key: ValueKey(_caption),
                        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.62), borderRadius: BorderRadius.circular(16)),
                        child: Text(_caption!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: Colors.white)),
                      ),
                    ),
                  ),
                ),
              if (_countdown != null)
                Positioned.fill(
                  child: Container(
                    color: Colors.black38,
                    alignment: Alignment.center,
                    child: Text(_countdown!,
                        style: const TextStyle(fontSize: 120, fontWeight: FontWeight.w900, color: Colors.white)),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 12),
          _controls(),
        ]),
      ),
    );
  }

  Widget _topRow() {
    final status = _race.finished
        ? const Tr('경주 끝!', 'Race over!', '比赛结束！', 'レース終了！')
        : _race.betsClosed
            ? const Tr('베팅 마감', 'No more bets', '停止下注', 'ベット締め切り')
            : const Tr('베팅하세요!', 'Place your bets!', '请下注！', 'ベットしてください！');
    final statusColor = _race.betsClosed ? _red : _turf;
    return Row(children: [
      // 경주 번호
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: kLine)),
        child: TrText(const Tr('{n} / 4 경주', 'Race {n} / 4', '第{n} / 4场', '第{n} / 4レース').fill({'n': '$_raceNo'}),
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: kInk)),
      ),
      const SizedBox(width: 12),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(color: statusColor, borderRadius: BorderRadius.circular(16)),
        child: TrText(status, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Colors.white)),
      ),
      const SizedBox(width: 12),
      TrText(
        const Tr('빨간 선 {r}칸 · 넘은 말 {n}/3', 'Red line {r} · past {n}/3', '红线{r}格 · 已越过{n}/3', '赤線{r}マス · 通過{n}/3')
            .fill({'r': '$_redLine', 'n': '${_race.pastRedLine.clamp(0, 3)}'}),
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: kBody),
      ),
      const Spacer(),
      if (_last != null) _DicePair(roll: _last!),
    ]);
  }

  Widget _controls() {
    final speeds = [
      (const Tr('느리게', 'Slow', '慢', 'ゆっくり'), 3200),
      (const Tr('보통', 'Normal', '普通', 'ふつう'), 2300),
      (const Tr('빠르게', 'Fast', '快', '速い'), 1500),
    ];
    return Row(children: [
      for (final (label, ms) in speeds) ...[
        PickChip(text: label.of(context), selected: _speedMs == ms, onTap: () => setState(() => _speedMs = ms)),
        const SizedBox(width: 8),
      ],
      if (!_started) ...[
        const SizedBox(width: 10),
        _Stepper(
          label: const Tr('빨간 선', 'Red line', '红线', '赤線'),
          value: _redLine,
          onMinus: _redLine > 6 ? () => setState(() {
                _redLine--;
                _race = RsbRace(redLine: _redLine);
              }) : null,
          onPlus: _redLine < 14 ? () => setState(() {
                _redLine++;
                _race = RsbRace(redLine: _redLine);
              }) : null,
        ),
      ],
      const Spacer(),
      if (_race.finished) ...[
        BigButton(label: const Tr('결과 보기', 'Results', '查看结果', '結果を見る'), icon: Icons.emoji_events_outlined, outlined: true, onTap: _showResult),
        const SizedBox(width: 12),
        BigButton(
          label: _raceNo < 4
              ? const Tr('다음 경주', 'Next race', '下一场', '次のレース')
              : const Tr('새 게임 (1경주부터)', 'New game (race 1)', '新游戏（第1场）', '新しいゲーム（第1レース）'),
          icon: Icons.arrow_forward,
          onTap: () {
            if (_raceNo >= 4) {
              _raceNo = 1;
              _newRace();
            } else {
              _newRace(next: true);
            }
          },
        ),
      ] else if (!_started)
        BigButton(label: const Tr('출발!', 'Start!', '出发！', 'スタート！'), icon: Icons.flag, color: _turf, fontSize: 22, onTap: _start)
      else ...[
        BigButton(
          label: const Tr('처음부터', 'Restart race', '重新开始', 'やり直す'),
          icon: Icons.replay,
          outlined: true,
          onTap: _newRace,
        ),
        const SizedBox(width: 12),
        if (_countdown == null)
          _running
              ? BigButton(label: const Tr('잠깐 멈춤', 'Pause', '暂停', '一時停止'), icon: Icons.pause, color: kAmber, textColor: kInk, onTap: _pause)
              : BigButton(label: const Tr('계속', 'Resume', '继续', '再開'), icon: Icons.play_arrow, color: _turf, onTap: _resume),
      ],
    ]);
  }
}

class _Stepper extends StatelessWidget {
  final Tr label;
  final int value;
  final VoidCallback? onMinus;
  final VoidCallback? onPlus;
  const _Stepper({required this.label, required this.value, this.onMinus, this.onPlus});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(22), border: Border.all(color: kLine)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(onPressed: onMinus, icon: const Icon(Icons.remove)),
          TrText(Tr('${label.ko} $value칸', '${label.en} $value', '${label.zh}$value格', '${label.ja}$valueマス'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: kInk)),
          IconButton(onPressed: onPlus, icon: const Icon(Icons.add)),
        ]),
      );
}

/// 주사위 두 개 + 합 + 보너스
class _DicePair extends StatelessWidget {
  final RsbRoll roll;
  const _DicePair({required this.roll});

  @override
  Widget build(BuildContext context) {
    final c = rsbColor(rsbHorses[roll.horse].color);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (roll.bonus > 0)
        Container(
          margin: const EdgeInsets.only(right: 12),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(color: kAmber, borderRadius: BorderRadius.circular(14)),
          child: TrText(const Tr('보너스 +{b}!', 'Bonus +{b}!', '奖励 +{b}！', 'ボーナス +{b}！').fill({'b': '${roll.bonus}'}),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: kInk)),
        ),
      _DieFace(value: roll.d1, key: ValueKey('a${identityHashCode(roll)}')),
      const SizedBox(width: 8),
      _DieFace(value: roll.d2, key: ValueKey('b${identityHashCode(roll)}')),
      const SizedBox(width: 14),
      Container(
        width: 64,
        height: 64,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(16)),
        child: Text('${roll.sum}', style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w900, color: Colors.white)),
      ),
    ]);
  }
}

class _DieFace extends StatelessWidget {
  final int value;
  const _DieFace({super.key, required this.value});

  static const _pips = {
    1: [4],
    2: [0, 8],
    3: [0, 4, 8],
    4: [0, 2, 6, 8],
    5: [0, 2, 4, 6, 8],
    6: [0, 2, 3, 5, 6, 8],
  };

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0.6, end: 1),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutBack,
        builder: (context, s, child) => Transform.scale(scale: s, child: child),
        child: Container(
          width: 56,
          height: 56,
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: kInk, width: 2),
          ),
          child: GridView.count(
            crossAxisCount: 3,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            children: [
              for (var i = 0; i < 9; i++)
                Center(
                  child: (_pips[value] ?? const []).contains(i)
                      ? Container(width: 9, height: 9, decoration: const BoxDecoration(color: kInk, shape: BoxShape.circle))
                      : const SizedBox.shrink(),
                ),
            ],
          ),
        ),
      );
}

/// 경주로 — 말 9줄, 출발칸 + 15칸, 빨간 선, 결승선
class _Track extends StatelessWidget {
  final RsbRace race;
  final RsbRoll? last;
  const _Track({required this.race, required this.last});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      const labelW = 96.0;
      final cols = race.finish + 1; // 0 = 출발칸
      final cellW = (box.maxWidth - labelW) / cols;
      final laneH = box.maxHeight / rsbHorses.length;
      final byLane = laneH * 0.78;
      final byCell = cellW * 1.05;
      final token = byLane < byCell ? byLane : byCell;
      final redX = labelW + race.redLine * cellW;
      final finishX = labelW + race.finish * cellW;
      return ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Container(
          color: _turf,
          child: Stack(children: [
            // 줄 바탕
            Column(children: [
              for (var i = 0; i < rsbHorses.length; i++)
                Container(
                  height: laneH,
                  decoration: BoxDecoration(
                    color: i.isEven ? const Color(0xFF358A58) : _turf,
                    border: const Border(bottom: BorderSide(color: Color(0x33FFFFFF))),
                  ),
                  child: Row(children: [
                    SizedBox(
                      width: labelW,
                      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        if (rsbHorses[i].bonus > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                                color: rsbColor(rsbHorses[i].color), borderRadius: BorderRadius.circular(8)),
                            child: Text('+${rsbHorses[i].bonus}',
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Colors.white)),
                          ),
                        const SizedBox(width: 6),
                        Text('${race.pos[i]}',
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Colors.white70)),
                      ]),
                    ),
                    // 출발칸
                    Container(width: cellW, color: const Color(0x22FFFFFF)),
                  ]),
                ),
            ]),
            // 칸 눈금
            for (var c = 1; c < cols; c++)
              Positioned(
                left: labelW + c * cellW,
                top: 0,
                bottom: 0,
                child: Container(width: 1, color: const Color(0x22FFFFFF)),
              ),
            // 빨간 선
            Positioned(left: redX - 2, top: 0, bottom: 0, child: Container(width: 5, color: _red)),
            // 결승선 (체크무늬 대신 흰 줄 두 개)
            Positioned(
              left: finishX,
              top: 0,
              bottom: 0,
              child: Container(
                width: cellW,
                decoration: const BoxDecoration(
                  color: Color(0x33FFFFFF),
                  border: Border(left: BorderSide(color: Colors.white, width: 4)),
                ),
                alignment: Alignment.center,
                child: const RotatedBox(
                  quarterTurns: 1,
                  child: Text('FINISH', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, letterSpacing: 6)),
                ),
              ),
            ),
            // 말
            for (var i = 0; i < rsbHorses.length; i++)
              AnimatedPositioned(
                duration: const Duration(milliseconds: 420),
                curve: Curves.easeOutCubic,
                left: labelW + race.pos[i] * cellW + (cellW - token) / 2,
                top: i * laneH + (laneH - token) / 2,
                width: token,
                height: token,
                child: AnimatedScale(
                  scale: last?.horse == i ? 1.18 : 1,
                  duration: const Duration(milliseconds: 220),
                  child: Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: rsbColor(rsbHorses[i].color),
                      shape: BoxShape.circle,
                      border: Border.all(color: last?.horse == i ? kAmber : Colors.white, width: last?.horse == i ? 4 : 2),
                      boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 4, offset: Offset(0, 2))],
                    ),
                    child: FittedBox(
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Text(rsbHorses[i].label,
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Colors.white)),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      );
    });
  }
}

class _ResultDialog extends StatelessWidget {
  final RsbResult result;
  const _ResultDialog({required this.result});

  Widget _horses(List<int> hs) => Wrap(spacing: 8, children: [
        for (final h in hs)
          Container(
            width: 52,
            height: 52,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: rsbColor(rsbHorses[h].color), shape: BoxShape.circle),
            child: FittedBox(
              child: Padding(
                padding: const EdgeInsets.all(5),
                child: Text(rsbHorses[h].label,
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Colors.white)),
              ),
            ),
          ),
      ]);

  Widget _place(Tr title, List<int> hs) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(children: [
          SizedBox(width: 150, child: TrText(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: kInk))),
          hs.isEmpty ? const Text('-', style: TextStyle(fontSize: 19)) : _horses(hs),
        ]),
      );

  Widget _fact(Tr text, bool? hit) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          Icon(hit == null ? Icons.info_outline : (hit ? Icons.check_circle : Icons.cancel_outlined),
              color: hit == null ? kMuted : (hit ? _turf : kMuted), size: 22),
          const SizedBox(width: 10),
          Expanded(child: TrText(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: kInk))),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final r = result;
    final tieSecond = r.seconds.length >= 2;
    final gap = r.thirdGap;
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 640),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(30, 26, 30, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const TrText(Tr('경주 결과', 'Race results', '比赛结果', 'レース結果'),
                style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: kInk)),
            const SizedBox(height: 16),
            _place(const Tr('1등 (우승)', '1st (Win)', '第1名', '1着'), r.winners),
            _place(const Tr('2등 (플레이스)', '2nd (Place)', '第2名', '2着'), r.seconds),
            _place(const Tr('3등 (쇼)', '3rd (Show)', '第3名', '3着'), r.thirds),
            if (tieSecond)
              const TrText(
                Tr('2등이 같은 칸이라 모두 2등·3등으로 쳐요 (그 뒤 말은 3등 아님)', 'Tie for 2nd: they all count as 2nd and 3rd (no horse behind shows)',
                    '第2名同格：全部算作第2和第3名（后面的马不算）', '2着が同着なので全員2着・3着扱い（その後ろは3着なし）'),
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: kMuted),
              ),
            const Divider(height: 30),
            const TrText(Tr('특수 베팅 확인용', 'For special bets', '特殊下注核对', '特殊ベット確認用'),
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: kInk)),
            const SizedBox(height: 10),
            _fact(
                const Tr('우승 말 색: {c}', 'Winning color: {c}', '获胜马颜色：{c}', '優勝馬の色：{c}')
                    .fill({'c': r.winnerColor == null ? '-' : _colorNames[r.winnerColor]!.text}),
                null),
            _fact(
                const Tr('7번 말: {n}등 (5등 이하면 \'7번 5등 이하\' 베팅 성공)', 'Horse 7 finished {n}th (5th or worse pays)',
                        '7号马：第{n}名（第5名或更差即中）', '7番の馬：{n}着（5着以下なら的中）')
                    .fill({'n': '${r.sevenRank}'}),
                r.sevenRank >= 5),
            _fact(
                const Tr('1등과 2등 차이: {n}칸 (5칸 넘게 이기면 압승)', 'Winning margin: {n} spaces (more than 5 = blowout)',
                        '第1与第2名相差：{n}格（超过5格为大胜）', '1着と2着の差：{n}マス（5マス超で圧勝）')
                    .fill({'n': '${r.winMargin}'}),
                r.winMargin > 5),
            if (gap != null)
              _fact(
                  const Tr('3등과 그 뒤 말 차이: {n}칸 (사진 판정 카드 확인)', '3rd place ahead of next horse by {n} (check Photo Finish card)',
                          '第3名与后一匹马相差：{n}格（核对摄影判定卡）', '3着とその次の馬の差：{n}マス（写真判定カードを確認）')
                      .fill({'n': '$gap'}),
                  null),
            _fact(
                const Tr('3칸 이하로 움직인 말: {n}마리 (2마리 이상이면 늦은 출발)', 'Horses that moved 3 or fewer: {n} (2+ = late start)',
                        '移动3格以下的马：{n}匹（2匹以上为起步晚）', '3マス以下しか進まなかった馬：{n}頭（2頭以上で出遅れ）')
                    .fill({'n': '${r.slowStarters}'}),
                r.slowStarters >= 2),
            _fact(
                r.allMovedSix
                    ? const Tr('모든 말이 6칸 이상 움직였어요', 'Every horse moved 6+ spaces', '所有马都移动了6格以上', '全ての馬が6マス以上進みました')
                    : const Tr('6칸 미만으로 움직인 말이 있어요', 'Some horse moved fewer than 6', '有马移动不到6格', '6マス未満の馬がいます'),
                r.allMovedSix),
            const SizedBox(height: 6),
            const TrText(
              Tr('카드에 적힌 조건과 맞춰 확인해 주세요. 말들의 마지막 위치는 경주 화면에 그대로 남아 있어요.',
                  'Check against the conditions on each card. Final positions stay on the race screen.', '请对照卡牌上的条件核对。马的最终位置会保留在赛道画面上。',
                  'カードに書かれた条件と照らし合わせてください。馬の最終位置はレース画面に残っています。'),
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: kMuted, height: 1.4),
            ),
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerRight,
              child: BigButton(
                label: const Tr('닫기', 'Close', '关闭', '閉じる'),
                onTap: () => Navigator.pop(context),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

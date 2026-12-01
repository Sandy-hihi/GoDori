import 'package:boardpad/models/companion/party_rules.dart';
import 'package:boardpad/widgets/companion/companion_kit.dart';
import 'package:boardpad/widgets/home/home_theme.dart';
import 'package:flutter/material.dart';

/// 201차: 스컬킹 점수판 — 라운드 1~10, 사람마다 비드·딴 트릭·보너스 → 자동 점수 (음성 없음)
class SkullKingScreen extends StatefulWidget {
  const SkullKingScreen({super.key});

  @override
  State<SkullKingScreen> createState() => _SkullKingScreenState();
}

const _sea = Color(0xFF1F4E79);
const _red = Color(0xFFB3412F);
const _green = Color(0xFF2E7D4F);

class _Entry {
  int bid = 0;
  int tricks = 0;
  SkullKingBonus bonus = const SkullKingBonus();
}

class _SkullKingScreenState extends State<SkullKingScreen> {
  bool _playing = false;
  int _players = 4;
  List<String> _names = [];
  int _round = 1;
  int _doneRounds = 0; // 점수에 넣은 라운드 수
  late List<List<_Entry>> _table; // [라운드-1][사람]

  void _start() {
    final base = const Tr('{n}번', 'P{n}', '{n}号', '{n}番').of(context);
    setState(() {
      _names = [for (var i = 0; i < _players; i++) i < _names.length && _names[i].isNotEmpty ? _names[i] : base.replaceAll('{n}', '${i + 1}')];
      _table = [
        for (var r = 0; r < SkullKingScore.rounds; r++) [for (var p = 0; p < _players; p++) _Entry()],
      ];
      _round = 1;
      _doneRounds = 0;
      _playing = true;
    });
  }

  int _score(int r, int p) {
    final e = _table[r - 1][p];
    return SkullKingScore.round(r, e.bid, e.tricks, e.bonus);
  }

  int _total(int p, {bool withCurrent = false}) {
    var s = 0;
    for (var r = 1; r <= _doneRounds; r++) {
      s += _score(r, p);
    }
    if (withCurrent && _round > _doneRounds) s += _score(_round, p);
    return s;
  }

  Future<void> _rename(int i) async {
    final c = TextEditingController(text: _names[i]);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const TrText(Tr('이름', 'Name', '名字', '名前')),
        content: TextField(controller: c, autofocus: true, maxLength: 10, onSubmitted: (s) => Navigator.pop(ctx, s)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const TrText(Tr('취소', 'Cancel', '取消', 'キャンセル'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const TrText(Tr('확인', 'OK', '确定', 'OK'))),
        ],
      ),
    );
    if (v != null && v.trim().isNotEmpty) setState(() => _names[i] = v.trim());
  }

  Future<void> _editBonus(int p) async {
    final e = _table[_round - 1][p];
    final b = await showDialog<SkullKingBonus>(context: context, builder: (_) => _BonusDialog(initial: e.bonus, name: _names[p]));
    if (b != null) setState(() => e.bonus = b);
  }

  void _finishRound() {
    setState(() {
      if (_round > _doneRounds) _doneRounds = _round;
      if (_round < SkullKingScore.rounds) _round++;
    });
  }

  @override
  Widget build(BuildContext context) {
    return CompanionScaffold(
      title: const Tr('스컬킹 점수판', 'Skull King Scoreboard', '骷髅王计分板', 'スカルキング得点表'),
      onClose: _playing ? () => setState(() => _playing = false) : null,
      body: _playing ? _board() : _setup(),
    );
  }

  Widget _setup() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(32, 6, 32, 28),
      children: [
        SetupCard(
          title: const Tr('몇 명이 하나요?', 'How many players?', '几个人玩？', '何人で遊びますか？'),
          child: Wrap(spacing: 10, runSpacing: 10, children: [
            for (var n = SkullKingScore.minPlayers; n <= SkullKingScore.maxPlayers; n++)
              PickChip(text: '$n', selected: _players == n, onTap: () => setState(() => _players = n)),
          ]),
        ),
        const SizedBox(height: 14),
        const SetupCard(
          title: Tr('점수 계산', 'Scoring', '计分规则', '得点計算'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _Rule(Tr('비드 0 성공: 라운드 × 10점 · 실패: 라운드 × −10점', 'Bid 0 made: round × 10 · missed: round × −10', '叫0成功：回合×10分 · 失败：回合×−10分',
                'ビッド0成功：ラウンド×10点 · 失敗：ラウンド×−10点')),
            _Rule(Tr('비드 성공: 트릭 × 20점 + 보너스', 'Bid made: tricks × 20 + bonus', '叫牌成功：墩数×20分 + 奖励', 'ビッド成功：トリック×20点 ＋ ボーナス')),
            _Rule(Tr('비드 실패: 틀린 트릭 수 × −10점 (보너스 없음)', 'Bid missed: −10 per trick off (no bonus)', '叫牌失败：每差一墩−10分（无奖励）',
                'ビッド失敗：外れたトリック数×−10点（ボーナスなし）')),
          ]),
        ),
        const SizedBox(height: 22),
        Center(
          child: BigButton(label: const Tr('점수판 시작', 'Start scoreboard', '开始计分', '得点表を開始'), icon: Icons.sports_score, fontSize: 20, onTap: _start),
        ),
      ],
    );
  }

  Widget _board() {
    final cur = _table[_round - 1];
    final trickSum = cur.fold<int>(0, (a, e) => a + e.tricks);
    final bidSum = cur.fold<int>(0, (a, e) => a + e.bid);
    final trickOk = trickSum == _round;
    return Column(children: [
      // 라운드 고르기
      SizedBox(
        height: 52,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 28),
          children: [
            for (var r = 1; r <= SkullKingScore.rounds; r++)
              Padding(
                padding: const EdgeInsets.only(right: 8, top: 4, bottom: 4),
                child: PickChip(
                  text: r <= _doneRounds ? '$r ✓' : '$r',
                  selected: _round == r,
                  onTap: r <= _doneRounds + 1 ? () => setState(() => _round = r) : null,
                ),
              ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(32, 6, 32, 6),
        child: Row(children: [
          TrText(const Tr('{r}라운드 · 카드 {r}장', 'Round {r} · {r} cards', '第{r}轮 · {r}张牌', '第{r}ラウンド · {r}枚').fill({'r': '$_round'}),
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: kInk)),
          const SizedBox(width: 16),
          TrText(const Tr('비드 합 {b}', 'Bids {b}', '叫牌合计{b}', 'ビッド計{b}').fill({'b': '$bidSum'}),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: kMuted)),
          const SizedBox(width: 12),
          TrText(const Tr('트릭 합 {t} / {r}', 'Tricks {t} / {r}', '墩数合计{t} / {r}', 'トリック計{t} / {r}').fill({'t': '$trickSum', 'r': '$_round'}),
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: trickOk ? _green : _red)),
          const Spacer(),
          BigButton(
            label: _round >= SkullKingScore.rounds
                ? const Tr('마지막 라운드 기록', 'Record final round', '记录最后一轮', '最終ラウンドを記録')
                : const Tr('라운드 끝 → 다음', 'End round → next', '本轮结束 → 下一轮', 'ラウンド終了 → 次へ'),
            icon: Icons.check,
            onTap: trickOk ? _finishRound : null,
          ),
        ]),
      ),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(28, 4, 28, 20),
          children: [
            for (var p = 0; p < _players; p++) _playerRow(p),
            const SizedBox(height: 10),
            _totals(),
          ],
        ),
      ),
    ]);
  }

  Widget _playerRow(int p) {
    final e = _table[_round - 1][p];
    final s = _score(_round, p);
    final made = e.bid == e.tricks;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: kLine)),
      child: Row(children: [
        SizedBox(
          width: 140,
          child: InkWell(
            onTap: () => _rename(p),
            child: Text(_names[p], maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: kInk)),
          ),
        ),
        _Stepper(
          label: const Tr('비드', 'Bid', '叫牌', 'ビッド'),
          value: e.bid,
          max: _round,
          onChanged: (v) => setState(() => e.bid = v),
        ),
        const SizedBox(width: 14),
        _Stepper(
          label: const Tr('딴 트릭', 'Won', '赢墩', '獲得'),
          value: e.tricks,
          max: _round,
          onChanged: (v) => setState(() => e.tricks = v),
        ),
        const SizedBox(width: 14),
        OutlinedButton.icon(
          onPressed: () => _editBonus(p),
          icon: const Icon(Icons.star_outline),
          label: Text(e.bonus.isEmpty ? const Tr('보너스', 'Bonus', '奖励', 'ボーナス').of(context) : '+${e.bonus.points}'),
        ),
        const Spacer(),
        Text(s > 0 ? '+$s' : '$s',
            style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: s >= 0 ? (made ? _green : kInk) : _red)),
        const SizedBox(width: 18),
        SizedBox(
          width: 90,
          child: Text('${_total(p, withCurrent: true)}',
              textAlign: TextAlign.right, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: _sea)),
        ),
      ]),
    );
  }

  Widget _totals() {
    final order = [for (var p = 0; p < _players; p++) p]..sort((a, b) => _total(b).compareTo(_total(a)));
    return SetupCard(
      title: const Tr('합계 (끝낸 {n}라운드까지)', 'Totals (after {n} rounds)', '总分（已完成{n}轮）', '合計（{n}ラウンド終了時点）').fill({'n': '$_doneRounds'}),
      child: Wrap(spacing: 12, runSpacing: 10, children: [
        for (var i = 0; i < order.length; i++)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: i == 0 && _doneRounds > 0 ? const Color(0xFFFFF3D6) : kBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text('${i + 1}. ${_names[order[i]]}  ${_total(order[i])}',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: kInk)),
          ),
      ]),
    );
  }
}

class _Rule extends StatelessWidget {
  final Tr text;
  const _Rule(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: TrText(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: kBody)),
      );
}

class _Stepper extends StatelessWidget {
  final Tr label;
  final int value;
  final int max;
  final ValueChanged<int> onChanged;
  final int min;
  // 지금은 모두 0부터지만 최소값을 바꿀 수 있게 남겨 둠
  // ignore: unused_element_parameter
  const _Stepper({required this.label, required this.value, required this.max, required this.onChanged, this.min = 0});

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      TrText(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: kMuted)),
      IconButton(onPressed: value > min ? () => onChanged(value - 1) : null, icon: const Icon(Icons.remove_circle_outline)),
      SizedBox(width: 30, child: Text('$value', textAlign: TextAlign.center, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: kInk))),
      IconButton(onPressed: value < max ? () => onChanged(value + 1) : null, icon: const Icon(Icons.add_circle_outline)),
    ]);
  }
}

class _BonusDialog extends StatefulWidget {
  final SkullKingBonus initial;
  final String name;
  const _BonusDialog({required this.initial, required this.name});

  @override
  State<_BonusDialog> createState() => _BonusDialogState();
}

class _BonusDialogState extends State<_BonusDialog> {
  late int _fourteens = widget.initial.fourteens;
  late bool _black14 = widget.initial.black14;
  late int _mermaids = widget.initial.mermaidsByPirate;
  late int _pirates = widget.initial.piratesBySkullKing;
  late bool _skByMermaid = widget.initial.skullKingByMermaid;
  late int _loot = widget.initial.loot;

  SkullKingBonus get _value => SkullKingBonus(
        fourteens: _fourteens,
        black14: _black14,
        mermaidsByPirate: _mermaids,
        piratesBySkullKing: _pirates,
        skullKingByMermaid: _skByMermaid,
        loot: _loot,
      );

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('${widget.name} · ${const Tr('보너스', 'Bonus', '奖励', 'ボーナス').of(context)}  +${_value.points}'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const TrText(Tr('비드를 맞혔을 때만 점수에 들어가요.', 'Counts only when the bid is made.', '只有叫牌成功时才计分。', 'ビッド成功時のみ加算されます。'),
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: kMuted)),
          const SizedBox(height: 8),
          _Stepper(
            label: const Tr('색깔 14 (+10)', 'Colored 14 (+10)', '彩色14（+10）', '色の14（+10）'),
            value: _fourteens,
            max: 3,
            onChanged: (v) => setState(() => _fourteens = v),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _black14,
            onChanged: (v) => setState(() => _black14 = v ?? false),
            title: const TrText(Tr('검정 14 (+20)', 'Black 14 (+20)', '黑色14（+20）', '黒の14（+20）')),
          ),
          _Stepper(
            label: const Tr('해적으로 잡은 인어 (+20)', 'Mermaids taken by a Pirate (+20)', '海盗吃掉的美人鱼（+20）', '海賊で取った人魚（+20）'),
            value: _mermaids,
            max: 2,
            onChanged: (v) => setState(() => _mermaids = v),
          ),
          _Stepper(
            label: const Tr('스컬킹으로 잡은 해적 (+30)', 'Pirates taken by Skull King (+30)', '骷髅王吃掉的海盗（+30）', 'スカルキングで取った海賊（+30）'),
            value: _pirates,
            max: 6,
            onChanged: (v) => setState(() => _pirates = v),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _skByMermaid,
            onChanged: (v) => setState(() => _skByMermaid = v ?? false),
            title: const TrText(Tr('인어로 스컬킹을 잡음 (+40)', 'Skull King taken by a Mermaid (+40)', '美人鱼吃掉骷髅王（+40）', '人魚でスカルキングを取った（+40）')),
          ),
          _Stepper(
            label: const Tr('전리품 동맹 성공 (+20)', 'Loot alliance made (+20)', '战利品同盟成功（+20）', '略奪品の同盟成功（+20）'),
            value: _loot,
            max: 2,
            onChanged: (v) => setState(() => _loot = v),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, const SkullKingBonus()), child: const TrText(Tr('지우기', 'Clear', '清除', 'クリア'))),
        FilledButton(onPressed: () => Navigator.pop(context, _value), child: const TrText(Tr('확인', 'OK', '确定', 'OK'))),
      ],
    );
  }
}

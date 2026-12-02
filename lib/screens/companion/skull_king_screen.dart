import 'package:boardpad/models/companion/party_rules.dart';
import 'package:boardpad/widgets/companion/companion_kit.dart';
import 'package:boardpad/widgets/home/home_theme.dart';
import 'package:flutter/material.dart';

/// 201차: 스컬킹 점수판 (음성 없음)
/// 227차: 라운드 끝 점수판을 실제 점수표 그림 위에 (6명까지)
/// 225차: 다시 만듦 — 사용자 "패드로 하는 메리트가 없을 정도로 불편"
///   ① 비드: 사람마다 숫자 한 번 탭 ② 플레이 ③ 결과: 딴 트릭 한 번 탭 + 보너스 칩 한 번 탭
///   ④ 라운드가 끝날 때마다 점수판(양피지 모양 표 — 라운드 × 사람, 비드·딴 수·점수)을 크게 보여 줌
class SkullKingScreen extends StatefulWidget {
  const SkullKingScreen({super.key});

  @override
  State<SkullKingScreen> createState() => _SkullKingScreenState();
}

enum _Stage { setup, bid, play, result, sheet }

// 점수판 색 (양피지 · 갈색 잉크)
const _paper = Color(0xFFF4E6C8);
const _paperDark = Color(0xFFE8D3A6);
const _ink = Color(0xFF4A3220);
const _sea = Color(0xFF1F4E79);
const _red = Color(0xFFB3412F);
const _green = Color(0xFF2E7D4F);
const _gold = Color(0xFFC9962B);

/// 원터치 보너스 (비드를 맞혔을 때만 점수에 들어감)
class _BonusKind {
  final String key;
  final Tr label;
  final int points;
  final int max; // 한 라운드에 생길 수 있는 최대 횟수
  final bool advanced; // 226차: 고급 카드(전리품)일 때만
  const _BonusKind(this.key, this.label, this.points, this.max, {this.advanced = false});
}

const _bonusKinds = [
  _BonusKind('c14', Tr('색깔 14', 'Colored 14', '彩色14', '色の14'), 10, 3),
  _BonusKind('b14', Tr('검정 14', 'Black 14', '黑色14', '黒の14'), 20, 1),
  _BonusKind('mermaid', Tr('해적이 인어 잡음', 'Pirate took Mermaid', '海盗吃美人鱼', '海賊が人魚を取った'), 20, 2),
  _BonusKind('pirate', Tr('스컬킹이 해적 잡음', 'Skull King took Pirate', '骷髅王吃海盗', 'スカルキングが海賊を取った'), 30, 6),
  _BonusKind('sk', Tr('인어가 스컬킹 잡음', 'Mermaid took Skull King', '美人鱼吃骷髅王', '人魚がスカルキングを取った'), 40, 1),
  _BonusKind('loot', Tr('전리품 동맹', 'Loot alliance', '战利品同盟', '略奪品の同盟'), 20, 2, advanced: true),
];

class _Entry {
  int? bid;
  int? won;
  final Map<String, int> bonus = {};

  SkullKingBonus get bonusValue => SkullKingBonus(
        fourteens: bonus['c14'] ?? 0,
        black14: (bonus['b14'] ?? 0) > 0,
        mermaidsByPirate: bonus['mermaid'] ?? 0,
        piratesBySkullKing: bonus['pirate'] ?? 0,
        skullKingByMermaid: (bonus['sk'] ?? 0) > 0,
        loot: bonus['loot'] ?? 0,
      );
}

class _SkullKingScreenState extends State<SkullKingScreen> {
  _Stage _stage = _Stage.setup;
  int _players = 4;
  List<String> _names = [];
  int _round = 1;
  int _done = 0; // 점수에 넣은 라운드 수
  late List<List<_Entry>> _table; // [라운드-1][사람]
  bool _sheetFromRound = false; // 라운드 끝에서 열었으면 [다음 라운드]
  final _sheetScroll = ScrollController(); // 227차: 점수판을 열면 지금 라운드 쪽으로
  bool _advanced = false; // 226차: 고급 카드(전리품·크라켄·흰 고래) 사용 — 켜면 전리품 보너스 버튼

  List<_Entry> get _cur => _table[_round - 1];

  String _defaultName(int i) => const Tr('{n}번', 'P{n}', '{n}号', '{n}番').fill({'n': '${i + 1}'}).of(context);

  void _start() {
    setState(() {
      _names = [for (var i = 0; i < _players; i++) i < _names.length && _names[i].trim().isNotEmpty ? _names[i] : _defaultName(i)];
      _table = [
        for (var r = 0; r < SkullKingScore.rounds; r++) [for (var p = 0; p < _players; p++) _Entry()],
      ];
      _round = 1;
      _done = 0;
      _stage = _Stage.bid;
    });
  }

  int _score(int r, int p) {
    final e = _table[r - 1][p];
    if (e.bid == null || e.won == null) return 0;
    return SkullKingScore.round(r, e.bid!, e.won!, e.bonusValue);
  }

  int _total(int p, {int? upTo}) {
    var s = 0;
    for (var r = 1; r <= (upTo ?? _done); r++) {
      s += _score(r, p);
    }
    return s;
  }

  bool get _bidsDone => _cur.every((e) => e.bid != null);
  bool get _wonDone => _cur.every((e) => e.won != null);
  int get _wonSum => _cur.fold<int>(0, (a, e) => a + (e.won ?? 0));

  Future<void> _rename(int i) async {
    final c = TextEditingController(text: _names.length > i ? _names[i] : '');
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const TrText(Tr('이름', 'Name', '名字', '名前')),
        content: TextField(controller: c, autofocus: true, maxLength: 8, onSubmitted: (s) => Navigator.pop(ctx, s)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const TrText(Tr('취소', 'Cancel', '取消', 'キャンセル'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const TrText(Tr('확인', 'OK', '确定', 'OK'))),
        ],
      ),
    );
    if (v == null) return;
    setState(() {
      while (_names.length <= i) {
        _names.add('');
      }
      _names[i] = v.trim();
    });
  }

  @override
  void dispose() {
    _sheetScroll.dispose();
    super.dispose();
  }

  void _scrollSheetToRound() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_sheetScroll.hasClients) return;
      final max = _sheetScroll.position.maxScrollExtent;
      _sheetScroll.jumpTo((max * (_round - 1) / (SkullKingScore.rounds - 1)).clamp(0.0, max).toDouble());
    });
  }

  void _finishRound() {
    setState(() {
      if (_round > _done) _done = _round;
      _sheetFromRound = true;
      _stage = _Stage.sheet;
    });
    _scrollSheetToRound();
  }

  void _nextRound() {
    setState(() {
      if (_round < SkullKingScore.rounds) _round++;
      _stage = _Stage.bid;
    });
  }

  @override
  Widget build(BuildContext context) {
    final title = const Tr('스컬킹 점수판', 'Skull King Scoreboard', '骷髅王计分板', 'スカルキング得点表');
    final body = switch (_stage) {
      _Stage.setup => _setup(),
      _Stage.bid => _roundView(),
      _Stage.play => _roundView(),
      _Stage.result => _roundView(),
      _Stage.sheet => _sheetView(),
    };
    return CompanionScaffold(
      title: title,
      onClose: _stage == _Stage.setup ? null : () => setState(() => _stage = _Stage.setup),
      actions: [
        if (_stage == _Stage.bid || _stage == _Stage.play || _stage == _Stage.result)
          TextButton.icon(
            onPressed: () {
              setState(() {
                _sheetFromRound = false;
                _stage = _Stage.sheet;
              });
              _scrollSheetToRound();
            },
            icon: const Icon(Icons.table_chart_outlined),
            label: const TrText(Tr('점수판', 'Scoreboard', '计分板', '得点表')),
          ),
      ],
      body: body,
    );
  }

  // ───────── 준비 ─────────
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
        SetupCard(
          title: const Tr('이름 (눌러서 바꾸기 · 안 바꿔도 돼요)', 'Names (tap to change — optional)', '名字（点击修改，可不改）', '名前（タップで変更・そのままでもOK）'),
          child: Wrap(spacing: 10, runSpacing: 10, children: [
            for (var i = 0; i < _players; i++)
              ActionChip(
                avatar: CircleAvatar(backgroundColor: _sea, child: Text('${i + 1}', style: const TextStyle(color: Colors.white, fontSize: 12))),
                label: Text(i < _names.length && _names[i].isNotEmpty ? _names[i] : _defaultName(i),
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                onPressed: () => _rename(i),
              ),
          ]),
        ),
        const SizedBox(height: 14),
        // 226차: 고급 카드 — 기본 상자에 들어 있지만 기본 규칙에선 빼고 하는 카드
        SetupCard(
          title: const Tr('고급 카드 사용', 'Advanced cards', '使用进阶卡', '上級カードを使う'),
          trailing: Switch(value: _advanced, onChanged: (v) => setState(() => _advanced = v)),
          child: const TrText(
              Tr('전리품·크라켄·흰 고래 카드를 넣고 할 때 켜세요. 켜면 결과 입력에 \'전리품 동맹 +20\' 버튼이 나와요.',
                  'Turn on when playing with Loot, Kraken and White Whale. Adds a "Loot alliance +20" bonus button.',
                  '使用战利品、海怪、白鲸卡时打开。打开后结果输入中会出现"战利品同盟 +20"按钮。',
                  '略奪品・クラーケン・白鯨カードを入れて遊ぶときはオン。結果入力に「略奪品の同盟 +20」ボタンが出ます。'),
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: kMuted, height: 1.35)),
        ),
        const SizedBox(height: 14),
        const SetupCard(
          title: Tr('점수 계산 (패드가 자동으로)', 'Scoring (done by the pad)', '计分规则（平板自动计算）', '得点計算（パッドが自動で）'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _Rule(Tr('비드 0 성공: 라운드 × 10점 · 실패: 라운드 × −10점', 'Bid 0 made: round × 10 · missed: round × −10', '叫0成功：回合×10分 · 失败：回合×−10分',
                'ビッド0成功：ラウンド×10点 · 失敗：ラウンド×−10点')),
            _Rule(Tr('비드 성공: 딴 수 × 20점 + 보너스', 'Bid made: tricks × 20 + bonus', '叫牌成功：墩数×20分 + 奖励', 'ビッド成功：トリック×20点 ＋ ボーナス')),
            _Rule(Tr('비드 실패: 틀린 수 × −10점 (보너스 없음)', 'Bid missed: −10 per trick off (no bonus)', '叫牌失败：每差一墩−10分（无奖励）',
                'ビッド失敗：外れた数×−10点（ボーナスなし）')),
          ]),
        ),
        const SizedBox(height: 22),
        Center(
          child: BigButton(label: const Tr('게임 시작', 'Start game', '开始游戏', 'ゲーム開始'), icon: Icons.sailing, fontSize: 20, onTap: _start),
        ),
      ],
    );
  }

  // ───────── 라운드 (비드 → 플레이 → 결과) ─────────
  Widget _roundView() {
    final stage = _stage;
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(32, 0, 32, 8),
      child: Row(children: [
        TrText(const Tr('{r}라운드', 'Round {r}', '第{r}轮', '第{r}ラウンド').fill({'r': '$_round'}),
            style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: kInk)),
        const SizedBox(width: 12),
        TrText(const Tr('카드 {r}장씩', '{r} cards each', '每人{r}张牌', '1人{r}枚').fill({'r': '$_round'}),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: kMuted)),
        const Spacer(),
        _StepDot(label: const Tr('비드', 'Bid', '叫牌', 'ビッド'), on: stage == _Stage.bid, done: stage != _Stage.bid),
        const _StepLine(),
        _StepDot(label: const Tr('플레이', 'Play', '出牌', 'プレイ'), on: stage == _Stage.play, done: stage == _Stage.result),
        const _StepLine(),
        _StepDot(label: const Tr('결과', 'Result', '结果', '結果'), on: stage == _Stage.result, done: false),
      ]),
    );

    if (stage == _Stage.play) {
      return Column(children: [
        header,
        Expanded(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text('🏴‍☠️', style: TextStyle(fontSize: 56)),
                const SizedBox(height: 8),
                const TrText(Tr('비드', 'Bids', '叫牌', 'ビッド'), style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: kMuted)),
                const SizedBox(height: 14),
                Wrap(spacing: 14, runSpacing: 14, alignment: WrapAlignment.center, children: [
                  for (var p = 0; p < _players; p++)
                    Container(
                      width: 150,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18), border: Border.all(color: kLine, width: 2)),
                      child: Column(children: [
                        Text(_names[p], maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: kBody)),
                        Text('${_cur[p].bid}', style: const TextStyle(fontSize: 54, fontWeight: FontWeight.w900, color: _sea, height: 1.1)),
                      ]),
                    ),
                ]),
                const SizedBox(height: 14),
                TrText(
                  const Tr('비드 합 {b} / 카드 {r}장', 'Total bids {b} / {r} cards', '叫牌合计 {b} / {r}张牌', 'ビッド合計 {b} / {r}枚')
                      .fill({'b': '${_cur.fold<int>(0, (a, e) => a + (e.bid ?? 0))}', 'r': '$_round'}),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: kMuted),
                ),
                const SizedBox(height: 24),
                Wrap(spacing: 16, runSpacing: 12, alignment: WrapAlignment.center, children: [
                  BigButton(
                    label: const Tr('비드 고치기', 'Edit bids', '修改叫牌', 'ビッド修正'),
                    icon: Icons.edit_outlined,
                    outlined: true,
                    onTap: () => setState(() => _stage = _Stage.bid),
                  ),
                  BigButton(
                    label: const Tr('라운드 끝 → 결과 입력', 'Round over → enter results', '本轮结束 → 输入结果', 'ラウンド終了 → 結果入力'),
                    icon: Icons.flag_outlined,
                    fontSize: 20,
                    onTap: () => setState(() => _stage = _Stage.result),
                  ),
                ]),
              ]),
            ),
          ),
        ),
      ]);
    }

    final bidding = stage == _Stage.bid;
    final over = !bidding && _wonSum > _round;
    return Column(children: [
      header,
      Padding(
        padding: const EdgeInsets.fromLTRB(32, 0, 32, 8),
        child: TrText(
          bidding
              ? const Tr('비드를 공개하면 사람마다 숫자를 한 번 눌러 주세요.', 'After the reveal, tap each player\'s bid once.', '亮出叫牌后，为每人点一次数字。',
                  'ビッドを公開したら、1人ずつ数字を1回タップしてください。')
              : const Tr('사람마다 딴 수를 누르고, 비드를 맞힌 사람은 보너스를 눌러 주세요.', 'Tap each player\'s tricks won; tap bonuses for players who made their bid.',
                  '为每人点赢墩数；叫牌成功的人再点奖励。', '1人ずつ獲得数をタップ。ビッド成功の人はボーナスもタップ。'),
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: kMuted),
        ),
      ),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(28, 0, 28, 12),
          children: [for (var p = 0; p < _players; p++) bidding ? _bidRow(p) : _resultRow(p)],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(32, 6, 32, 18),
        child: Row(children: [
          if (!bidding)
            TrText(
              const Tr('딴 수 합 {w} / {r}', 'Tricks {w} / {r}', '赢墩合计 {w} / {r}', '獲得合計 {w} / {r}').fill({'w': '$_wonSum', 'r': '$_round'}),
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: over ? _red : (_wonSum == _round ? _green : kMuted)),
            ),
          if (!bidding && _wonSum < _round && _wonDone)
            const Padding(
              padding: EdgeInsets.only(left: 10),
              child: TrText(Tr('(크라켄 등으로 빈 트릭이 있으면 괜찮아요)', '(fine if a trick was lost to the Kraken)', '（如有被海怪吞掉的墩没关系）', '（クラーケン等で流れたなら大丈夫）'),
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: kMuted)),
            ),
          const Spacer(),
          if (bidding)
            BigButton(
              label: const Tr('비드 끝 → 플레이', 'Bids done → play', '叫牌完成 → 出牌', 'ビッド完了 → プレイ'),
              icon: Icons.play_arrow,
              fontSize: 20,
              onTap: _bidsDone ? () => setState(() => _stage = _Stage.play) : null,
            )
          else
            BigButton(
              label: const Tr('점수 보기', 'Show scores', '查看分数', '得点を見る'),
              icon: Icons.table_chart_outlined,
              fontSize: 20,
              onTap: _wonDone && !over ? _finishRound : null,
            ),
        ]),
      ),
    ]);
  }

  Widget _nameBox(int p) => SizedBox(
        width: 120,
        child: Text(_names[p], maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: kInk)),
      );

  Widget _numbers({required int? value, required ValueChanged<int> onPick, Color color = _sea}) {
    return Wrap(spacing: 6, runSpacing: 6, children: [
      for (var n = 0; n <= _round; n++)
        _NumButton(n: n, selected: value == n, color: color, onTap: () => onPick(n)),
    ]);
  }

  Widget _bidRow(int p) {
    final e = _cur[p];
    return _RowCard(
      child: Row(children: [
        _nameBox(p),
        Expanded(child: _numbers(value: e.bid, onPick: (n) => setState(() => e.bid = n))),
      ]),
    );
  }

  Widget _resultRow(int p) {
    final e = _cur[p];
    final made = e.won != null && e.won == e.bid;
    final s = _score(_round, p);
    return _RowCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          _nameBox(p),
          Container(
            margin: const EdgeInsets.only(right: 12),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(color: _paper, borderRadius: BorderRadius.circular(10)),
            child: TrText(const Tr('비드 {b}', 'Bid {b}', '叫{b}', 'ビッド{b}').fill({'b': '${e.bid}'}),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: _ink)),
          ),
          Expanded(child: _numbers(value: e.won, color: made ? _green : _red, onPick: (n) => setState(() => e.won = n))),
          SizedBox(
            width: 80,
            child: Text(e.won == null ? '' : (s > 0 ? '+$s' : '$s'),
                textAlign: TextAlign.right,
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: s >= 0 ? _green : _red)),
          ),
        ]),
        if (made) ...[
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(left: 120),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              for (final k in _bonusKinds.where((k) => _advanced || !k.advanced)) _BonusChip(kind: k, count: e.bonus[k.key] ?? 0, onTap: () => setState(() {
                    final n = (e.bonus[k.key] ?? 0) + 1;
                    e.bonus[k.key] = n > k.max ? 0 : n; // 최대를 넘으면 0으로 (한 번 더 누르면 지워짐)
                  })),
              if (e.bonus.values.any((v) => v > 0))
                TextButton.icon(
                  onPressed: () => setState(() => e.bonus.clear()),
                  icon: const Icon(Icons.backspace_outlined, size: 18),
                  label: const TrText(Tr('보너스 지우기', 'Clear bonus', '清除奖励', 'ボーナス消去')),
                ),
            ]),
          ),
        ],
      ]),
    );
  }

  // ───────── 점수판 (라운드 × 사람) ─────────
  Widget _sheetView() {
    final finished = _done >= SkullKingScore.rounds;
    final order = [for (var p = 0; p < _players; p++) p]..sort((a, b) => _total(b).compareTo(_total(a)));
    final leader = _done > 0 ? order.first : -1;
    return Column(children: [
      Expanded(
        child: SingleChildScrollView(
          controller: _sheetScroll,
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
          // 227차: 6명까지는 실제 스컬킹 점수표(사용자가 준 공식 PDF) 위에 숫자를 씀, 7~8명은 직접 그린 표
          child: Center(child: _players <= _OfficialSheet.columns ? _OfficialSheet(state: this, leader: leader) : _Sheet(state: this, leader: leader)),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(32, 4, 32, 18),
        child: Row(children: [
          if (_done > 0)
            Expanded(
              child: Wrap(spacing: 10, runSpacing: 6, children: [
                for (var i = 0; i < order.length && i < 3; i++)
                  Text('${['🥇', '🥈', '🥉'][i]} ${_names[order[i]]} ${_total(order[i])}',
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: kInk)),
              ]),
            )
          else
            const Spacer(),
          if (_sheetFromRound && !finished)
            BigButton(
              label: const Tr('다음 라운드', 'Next round', '下一轮', '次のラウンド'),
              icon: Icons.arrow_forward,
              fontSize: 20,
              onTap: _nextRound,
            )
          else if (!finished)
            BigButton(
              label: const Tr('돌아가기', 'Back', '返回', '戻る'),
              icon: Icons.arrow_back,
              outlined: true,
              onTap: () => setState(() => _stage = _Stage.bid),
            )
          else
            BigButton(
              label: const Tr('새 게임', 'New game', '新游戏', '新しいゲーム'),
              icon: Icons.casino_outlined,
              onTap: () => setState(() => _stage = _Stage.setup),
            ),
          if (_sheetFromRound && !finished) ...[
            const SizedBox(width: 12),
            BigButton(
              label: const Tr('이번 라운드 고치기', 'Fix this round', '修改本轮', 'このラウンドを修正'),
              icon: Icons.edit_outlined,
              outlined: true,
              onTap: () => setState(() => _stage = _Stage.result),
            ),
          ],
        ]),
      ),
    ]);
  }
}

/// 227차: 공식 점수표 그림(assets/images/skull_king_sheet.png — 사용자가 준 PDF 1쪽 왼쪽 장, 200dpi 1065×1528) 위에 숫자
/// 칸마다: 타원 = 비드, 윗줄 두 칸 = 딴 수 · 보너스, 아랫줄 작은 칸 = 이번 라운드 점수, 넓은 칸 = 누적 점수. 맨 위 칸 = 이름
class _OfficialSheet extends StatelessWidget {
  final _SkullKingScreenState state;
  final int leader;
  const _OfficialSheet({required this.state, required this.leader});

  static const columns = 6;
  static const _w = 1065.0;
  static const _h = 1528.0;
  // 사람 칸 왼쪽 끝 (그림 픽셀) — 칸 폭 약 159
  static const _colX = [92.0, 251.0, 412.0, 572.0, 732.0, 892.0, 1051.0];
  // 라운드 칸 위쪽 끝 (1~10 + 끝)
  static const _rowY = [86.0, 228.0, 371.0, 514.0, 657.0, 799.0, 942.0, 1085.0, 1228.0, 1371.0, 1512.0];
  static const _headTop = 18.0;

  @override
  Widget build(BuildContext context) {
    final s = state;
    return LayoutBuilder(builder: (context, box) {
      final width = box.maxWidth.clamp(0.0, 860.0).toDouble();
      final k = width / _w;
      final children = <Widget>[];

      // 그림 좌표(x, y, w, h)에 글자 하나
      void put(double x, double y, double w, double h, String text, {Color color = _ink, FontWeight weight = FontWeight.w900, double size = 40}) {
        children.add(Positioned(
          left: x * k,
          top: y * k,
          width: w * k,
          height: h * k,
          child: Padding(
            padding: EdgeInsets.all(4 * k),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(text, style: TextStyle(fontSize: size, fontWeight: weight, color: color, height: 1)),
            ),
          ),
        ));
      }

      for (var p = 0; p < s._players; p++) {
        final x0 = _colX[p];
        final cw = _colX[p + 1] - x0;
        // 이름 (+선두 왕관)
        put(x0, _headTop, cw, _rowY[0] - _headTop, '${p == leader ? '👑 ' : ''}${s._names[p]}', size: 34);
        var total = 0;
        for (var r = 1; r <= SkullKingScore.rounds; r++) {
          final e = s._table[r - 1][p];
          final y0 = _rowY[r - 1];
          final rh = _rowY[r] - y0;
          final half = rh / 2;
          final doneRound = r <= s._done;
          final showBid = doneRound || (r == s._round && e.bid != null);
          if (showBid && e.bid != null) put(x0, y0, 52, half, '${e.bid}', color: _sea);
          if (!doneRound || e.won == null) continue;
          final made = e.won == e.bid;
          put(x0 + 52, y0, 54, half, '${e.won}', color: made ? _green : _red);
          final bonus = made ? e.bonusValue.points : 0;
          if (bonus > 0) put(x0 + 106, y0, cw - 106, half, '+$bonus', color: _gold, size: 30);
          final sc = s._score(r, p);
          total += sc;
          put(x0, y0 + half, 52, half, sc > 0 ? '+$sc' : '$sc', color: sc >= 0 ? _ink : _red, weight: FontWeight.w800, size: 28);
          put(x0 + 52, y0 + half, cw - 52, half, '$total', color: p == leader && r == s._done ? _gold : _ink, size: 44);
        }
      }

      return SizedBox(
        width: width,
        height: _h * k,
        child: Stack(children: [
          Positioned.fill(child: Image.asset('assets/images/skull_king_sheet.png', fit: BoxFit.fill, filterQuality: FilterQuality.medium)),
          // 지금 라운드 줄 옅게 표시
          if (s._round <= SkullKingScore.rounds && s._done < s._round)
            Positioned(
              left: 0,
              width: width,
              top: _rowY[s._round - 1] * k,
              height: (_rowY[s._round] - _rowY[s._round - 1]) * k,
              child: IgnorePointer(child: ColoredBox(color: _gold.withValues(alpha: 0.12))),
            ),
          ...children,
        ]),
      );
    });
  }
}

/// 양피지 점수표 — 왼쪽 라운드 1~10, 위 사람 이름, 칸마다 '비드/딴 수' 작게 + 점수 크게, 맨 아래 합계
class _Sheet extends StatelessWidget {
  final _SkullKingScreenState state;
  final int leader;
  const _Sheet({required this.state, required this.leader});

  @override
  Widget build(BuildContext context) {
    final s = state;
    final colW = s._players <= 4 ? 170.0 : (s._players <= 6 ? 130.0 : 105.0);
    Widget cell(Widget child, {Color? bg, double h = 48, BorderSide right = const BorderSide(color: _ink, width: 0.8)}) => Container(
          width: colW,
          height: h,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: bg, border: Border(right: right, bottom: const BorderSide(color: _ink, width: 0.8))),
          child: child,
        );
    Widget roundCell(Widget child, {double h = 48, Color? bg}) => Container(
          width: 64,
          height: h,
          alignment: Alignment.center,
          decoration: BoxDecoration(
              color: bg ?? _paperDark, border: const Border(right: BorderSide(color: _ink, width: 1.6), bottom: BorderSide(color: _ink, width: 0.8))),
          child: child,
        );

    return Container(
      decoration: BoxDecoration(
        color: _paper,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _ink, width: 2.4),
        boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 14, offset: Offset(0, 6))],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        // 제목 줄
        Container(
          width: 64 + colW * s._players,
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: const BoxDecoration(color: _ink),
          child: const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.sailing, color: _paper, size: 26),
            SizedBox(width: 10),
            TrText(Tr('스컬킹 점수판', 'SKULL KING SCORES', '骷髅王计分板', 'スカルキング得点表'),
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: _paper, letterSpacing: 1.5)),
          ]),
        ),
        // 이름 줄
        Row(mainAxisSize: MainAxisSize.min, children: [
          roundCell(const Icon(Icons.flag, color: _ink, size: 22)),
          for (var p = 0; p < s._players; p++)
            cell(
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                if (p == leader) const Padding(padding: EdgeInsets.only(right: 4), child: Text('👑', style: TextStyle(fontSize: 16))),
                Flexible(
                  child: Text(s._names[p], maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: _ink)),
                ),
              ]),
              bg: _paperDark,
            ),
        ]),
        // 라운드 줄
        for (var r = 1; r <= SkullKingScore.rounds; r++)
          Row(mainAxisSize: MainAxisSize.min, children: [
            roundCell(Text('$r', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: _ink)),
                bg: r == s._round && s._done < r ? const Color(0xFFF0C987) : null),
            for (var p = 0; p < s._players; p++) _scoreCell(context, s, r, p, cell),
          ]),
        // 합계 줄
        Row(mainAxisSize: MainAxisSize.min, children: [
          roundCell(const TrText(Tr('합계', 'Total', '合计', '合計'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: _paper)),
              h: 62, bg: _ink),
          for (var p = 0; p < s._players; p++)
            cell(
              Text('${s._total(p)}',
                  style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: p == leader ? _gold : _paper)),
              bg: _ink,
              h: 62,
              right: const BorderSide(color: _paper, width: 0.4),
            ),
        ]),
      ]),
    );
  }

  Widget _scoreCell(BuildContext context, _SkullKingScreenState s, int r, int p, Widget Function(Widget, {Color? bg, double h, BorderSide right}) cell) {
    if (r > s._done) return cell(const SizedBox.shrink());
    final e = s._table[r - 1][p];
    final sc = s._score(r, p);
    final made = e.bid == e.won;
    final bonus = made ? e.bonusValue.points : 0;
    return cell(
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        // 비드 / 딴 수 (작게)
        Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Text('${e.bid}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: _ink, height: 1.1)),
          Container(width: 14, height: 1, color: _ink),
          Text('${e.won}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: made ? _green : _red, height: 1.1)),
        ]),
        const SizedBox(width: 8),
        Text(sc > 0 ? '+$sc' : '$sc', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: sc >= 0 ? _ink : _red)),
        if (bonus > 0) ...[
          const SizedBox(width: 3),
          const Text('★', style: TextStyle(fontSize: 13, color: _gold)),
        ],
      ]),
    );
  }
}

class _RowCard extends StatelessWidget {
  final Widget child;
  const _RowCard({required this.child});

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: kLine)),
        child: child,
      );
}

class _NumButton extends StatelessWidget {
  final int n;
  final bool selected;
  final Color color;
  final VoidCallback onTap;
  const _NumButton({required this.n, required this.selected, required this.color, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        width: 50,
        height: 50,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? color : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: selected ? color : kLine, width: 2),
        ),
        child: Text('$n', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: selected ? Colors.white : kInk)),
      ),
    );
  }
}

class _BonusChip extends StatelessWidget {
  final _BonusKind kind;
  final int count;
  final VoidCallback onTap;
  const _BonusChip({required this.kind, required this.count, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final on = count > 0;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: on ? _gold.withValues(alpha: 0.18) : _paper.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: on ? _gold : kLine, width: 2),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          TrText(kind.label, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: on ? _ink : kBody)),
          const SizedBox(width: 6),
          Text('+${kind.points}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: on ? _gold : kMuted)),
          if (kind.max > 1 && on) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
              decoration: BoxDecoration(color: _gold, borderRadius: BorderRadius.circular(10)),
              child: Text('×$count', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Colors.white)),
            ),
          ] else if (on) ...[
            const SizedBox(width: 6),
            const Icon(Icons.check_circle, size: 18, color: _gold),
          ],
        ]),
      ),
    );
  }
}

class _StepDot extends StatelessWidget {
  final Tr label;
  final bool on;
  final bool done;
  const _StepDot({required this.label, required this.on, required this.done});

  @override
  Widget build(BuildContext context) {
    final c = on ? _sea : (done ? _green : kLine);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(color: on ? _sea : Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: c, width: 2)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (done && !on) const Padding(padding: EdgeInsets.only(right: 4), child: Icon(Icons.check, size: 16, color: _green)),
        TrText(label, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: on ? Colors.white : (done ? _green : kMuted))),
      ]),
    );
  }
}

class _StepLine extends StatelessWidget {
  const _StepLine();

  @override
  Widget build(BuildContext context) => Container(width: 18, height: 2, color: kLine, margin: const EdgeInsets.symmetric(horizontal: 4));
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

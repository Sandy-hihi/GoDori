import 'package:boardpad/models/companion/werewolf_rules.dart';
import 'package:boardpad/screens/companion/werewords_screen.dart';
import 'package:boardpad/widgets/companion/companion_kit.dart';
import 'package:boardpad/widgets/home/home_theme.dart';
import 'package:flutter/material.dart';

/// 234차: '한밤의 시리즈' 첫 화면 — [한밤의 늑대인간 · 황혼에서 새벽까지 · 한밤의 뱀파이어](섞어서 가능) / [한밤의 수수께끼](따로)
class OneNightSeriesScreen extends StatelessWidget {
  const OneNightSeriesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return CompanionScaffold(
      title: const Tr('한밤의 시리즈', 'One Night series', '一夜系列', 'ワンナイトシリーズ'),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          // 239차: 두 카드 높이를 같게 — 더 긴 쪽에 맞춤
          child: IntrinsicHeight(
            child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _SeriesCard(
              emoji: '🐺🧛',
              title: const Tr('한밤의 늑대인간 · 황혼에서 새벽까지 · 한밤의 뱀파이어', 'Werewolf · Daybreak · Vampire', '一夜狼人 · 破晓 · 一夜吸血鬼',
                  'ワンナイト人狼 · デイブレイク · ヴァンパイア'),
              desc: const Tr('세 게임의 캐릭터를 골라서 진행해요. 한 게임 캐릭터만 고르면 그 게임 그대로, 섞어서 고르면 섞어서 진행돼요.',
                  'Pick characters from the three games. Choose from one game to play it as is, or mix them freely.',
                  '从三款游戏中挑选角色。只选一款游戏的角色就按该游戏进行，混合选择则混合进行。',
                  '3つのゲームからキャラクターを選びます。1つのゲームだけならそのまま、混ぜて選べば混ぜて進行します。'),
              color: _wolf,
              onTap: () => homeGo(context, const WerewolfScreen()),
            ),
            const SizedBox(width: 24),
            _SeriesCard(
              emoji: '🔤',
              title: const Tr('한밤의 수수께끼', 'Werewords', '一夜猜词', 'ワンナイト人狼ワード'),
              desc: const Tr('시장이 고른 마법의 단어를 예, 아니요 질문으로 맞혀요. 패드가 단어를 내고 밤 진행과 타이머까지 해요.',
                  'Find the Mayor\'s secret word with yes-or-no questions. The pad gives the words, runs the night and the timer.',
                  '用是或否的问题猜出村长的秘密词语。平板负责出词、夜晚流程和计时。', '村長の秘密の言葉を「はい・いいえ」の質問で当てます。パッドがお題・夜の進行・タイマーを担当。'),
              color: _village,
              onTap: () => homeGo(context, const WerewordsScreen()),
            ),
          ]),
          ),
        ),
      ),
    );
  }
}

class _SeriesCard extends StatelessWidget {
  final String emoji;
  final Tr title;
  final Tr desc;
  final Color color;
  final VoidCallback onTap;
  const _SeriesCard({required this.emoji, required this.title, required this.desc, required this.color, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        // 239차: 높이 고정(280)이라 긴 설명이 잘렸음 → 내용만큼 늘어남(최소 300)
        child: Container(
          width: 460,
          constraints: const BoxConstraints(minHeight: 300),
          padding: const EdgeInsets.all(26),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(24), border: Border.all(color: color, width: 3)),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(emoji, style: const TextStyle(fontSize: 44)),
            const SizedBox(height: 12),
            TrText(title, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: color, height: 1.25)),
            const SizedBox(height: 10),
            TrText(desc, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: kBody, height: 1.4)),
          ]),
        ),
      ),
    );
  }
}

/// 201차: 한밤의 늑대인간 (+황혼에서 새벽까지) 진행 — ① 인원·카드 고르기 ② 밤(공식 순서대로 역할 깨우기) ③ 낮(토론 → 3·2·1 투표 → 결과 안내)
/// 234차: 한밤의 뱀파이어까지 — 게임 고르기(여러 개) → 게임별로 나눈 캐릭터에서 고르기 → 고른 캐릭터만으로 섞인 공식 순서 대본
class WerewolfScreen extends StatefulWidget {
  /// 게임 목록에서 바로 열었을 때 그 게임만 골라 둠
  final Set<OnuwSet>? initialSets;
  const WerewolfScreen({super.key, this.initialSets});

  @override
  State<WerewolfScreen> createState() => _WerewolfScreenState();
}

enum _Phase { setup, night, day }

const _wolf = Color(0xFFB3412F);
const _village = Color(0xFF2F6FED);
const _solo = Color(0xFF8E44D9);
const _vamp = Color(0xFF7B1E3A);

Color _teamColor(OnuwRole r) {
  if (OnuwRules.isWolf(r) || r == OnuwRole.minion) return _wolf;
  if (OnuwRules.isVampire(r) || r == OnuwRole.renfield) return _vamp;
  if (r == OnuwRole.tanner || r == OnuwRole.doppelganger || r == OnuwRole.copycat || r == OnuwRole.assassin || r == OnuwRole.apprenticeAssassin) {
    return _solo;
  }
  return _village;
}

class _WerewolfScreenState extends State<WerewolfScreen> {
  _Phase _phase = _Phase.setup;
  int _players = 5;
  late final Set<OnuwSet> _sets = {...(widget.initialSets ?? const {OnuwSet.werewolf})};
  late Map<OnuwRole, int> _counts = OnuwRules.recommended(_players, _sets);
  int _look = 10;

  void _toggleSet(OnuwSet set) {
    setState(() {
      if (_sets.contains(set)) {
        if (_sets.length == 1) return; // 하나는 남김
        _sets.remove(set);
        _counts.removeWhere((r, _) => OnuwRules.setOf(r) == set);
      } else {
        _sets.add(set);
      }
      if (_counts.isEmpty) _counts = OnuwRules.recommended(_players, _sets);
    });
  }

  int get _cards => OnuwRules.cardCount(_counts);
  int get _need => OnuwRules.cardsNeeded(_players);

  void _tapRole(OnuwRole r) {
    setState(() {
      final now = _counts[r] ?? 0;
      final max = OnuwRules.maxCount(r);
      final next = r == OnuwRole.mason ? (now == 0 ? 2 : 0) : (now >= max ? 0 : now + 1);
      if (next == 0) {
        _counts.remove(r);
      } else {
        _counts[r] = next;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    switch (_phase) {
      case _Phase.setup:
        return CompanionScaffold(title: const Tr('한밤의 시리즈', 'One Night series', '一夜系列', 'ワンナイトシリーズ'), body: _setup());
      case _Phase.night:
        return CompanionScaffold(
          title: const Tr('한밤의 시리즈 · 밤', 'One Night · Night', '一夜系列 · 夜晚', 'ワンナイト · 夜'),
          dark: true,
          onClose: () => setState(() => _phase = _Phase.setup),
          body: NightRunner(
            lines: OnuwRules.nightScript(_counts, look: _look),
            doneLabel: const Tr('낮으로', 'Go to day', '进入白天', '昼へ'),
            onStop: () => setState(() => _phase = _Phase.setup),
            onDone: () => setState(() => _phase = _Phase.day),
          ),
        );
      case _Phase.day:
        return CompanionScaffold(
          title: const Tr('한밤의 시리즈 · 낮', 'One Night · Day', '一夜系列 · 白天', 'ワンナイト · 昼'),
          onClose: () => setState(() => _phase = _Phase.setup),
          body: DayTalkVote(
            title: OnuwRules.usesMarks(_counts) && !_counts.keys.any(OnuwRules.isWolf)
                ? const Tr('누가 뱀파이어일까요?', 'Who are the vampires?', '谁是吸血鬼？', 'ヴァンパイアは誰でしょう？')
                : const Tr('누가 늑대인간일까요?', 'Who are the werewolves?', '谁是狼人？', '人狼は誰でしょう？'),
            subtitle: const Tr('밤에 본 것을 말하거나 숨기세요. 카드는 아직 뒤집지 마세요!', 'Share or hide what you saw at night. Don\'t flip cards yet!',
                '说出或隐瞒你在夜里看到的。先不要翻牌！', '夜に見たことを話すか隠してください。まだカードを表にしないで！'),
            emoji: '🐺',
            startLine: WerewolfVoice.dayStart,
            oneMinuteLine: WerewolfVoice.oneMinute,
            countdown: [WerewolfVoice.three, WerewolfVoice.two, WerewolfVoice.one, WerewolfVoice.vote],
            resultNotes: OnuwRules.dayNotes(_counts),
            onNewGame: () => setState(() => _phase = _Phase.setup),
          ),
        );
    }
  }

  Widget _setup() {
    final ok = _cards == _need;
    final usedSets = {for (final e in _counts.entries) if (e.value > 0) OnuwRules.setOf(e.key)};
    return ListView(
      padding: const EdgeInsets.fromLTRB(32, 6, 32, 28),
      children: [
        SetupCard(
          title: const Tr('몇 명이 하나요?', 'How many players?', '几个人玩？', '何人で遊びますか？'),
          child: Wrap(spacing: 10, runSpacing: 10, children: [
            for (var n = OnuwRules.minPlayers; n <= OnuwRules.maxPlayers; n++)
              PickChip(
                text: '$n',
                selected: _players == n,
                onTap: () => setState(() {
                  _players = n;
                  _counts = OnuwRules.recommended(n, _sets);
                }),
              ),
          ]),
        ),
        const SizedBox(height: 14),
        // 234차: 어떤 게임의 캐릭터를 쓸지 (여러 개 고르면 섞어서)
        SetupCard(
          title: const Tr('어떤 게임으로 하나요? (여러 개 고르면 섞어서)', 'Which games? (pick several to mix)', '玩哪款游戏？（可多选混合）', 'どのゲームで遊びますか？（複数で混合）'),
          child: Wrap(spacing: 10, runSpacing: 10, children: [
            for (final set in OnuwSet.values)
              PickChip(text: onuwSetNames[set]!.of(context), selected: _sets.contains(set), onTap: () => _toggleSet(set)),
          ]),
        ),
        const SizedBox(height: 14),
        SetupCard(
          title: const Tr('쓸 카드 (눌러서 넣기·빼기)', 'Cards in play (tap to add or remove)', '使用的牌（点击添加或移除）', '使うカード（タップで追加・削除）'),
          trailing: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: ok ? const Color(0xFFE6F4EA) : const Color(0xFFFCEBEB),
              borderRadius: BorderRadius.circular(14),
            ),
            child: TrText(
              const Tr('{c} / {n}장', '{c} / {n} cards', '{c} / {n}张', '{c} / {n}枚').fill({'c': '$_cards', 'n': '$_need'}),
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: ok ? const Color(0xFF2E7D4F) : const Color(0xFFD64545)),
            ),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // 208차: 역할 칸 크기 통일 — 한 칸 최소 180, 같은 너비·높이
            // 234차: 게임별로 나눠서
            LayoutBuilder(builder: (context, box) {
              const gap = 10.0;
              final cols = ((box.maxWidth + gap) / (180 + gap)).floor().clamp(2, 8).toInt();
              final w = ((box.maxWidth - gap * (cols - 1)) / cols).floorToDouble();
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final set in OnuwSet.values)
                  if (_sets.contains(set)) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 6, bottom: 8),
                      child: TrText(onuwSetNames[set]!, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: kInk)),
                    ),
                    Wrap(spacing: gap, runSpacing: gap, children: [
                      for (final r in OnuwRules.rolesOf[set]!) _RoleChip(role: r, width: w, count: _counts[r] ?? 0, onTap: () => _tapRole(r)),
                    ]),
                    const SizedBox(height: 10),
                  ],
              ]);
            }),
            if (usedSets.length > 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: TrText(
                  usedSets.contains(OnuwSet.vampire)
                      ? const Tr('섞어서 진행해요: 황혼(뱀파이어 표식) → 모두 표식 확인 → 밤(늑대인간·마을) 순서예요.',
                          'Mixed game: Dusk (vampire marks) → everyone checks their mark → Night (werewolves & village).',
                          '混合进行：黄昏（吸血鬼标记）→ 所有人查看标记 → 夜晚（狼人与村庄）。', '混合で進行：夕暮れ（ヴァンパイアの印）→ 全員が印を確認 → 夜（人狼・村）。')
                      : const Tr('섞어서 진행해요: 두 게임 캐릭터를 공식 순서대로 깨워요.', 'Mixed game: characters from both games wake in the official order.',
                          '混合进行：两款游戏的角色按官方顺序醒来。', '混合で進行：両ゲームのキャラクターを公式の順番で起こします。'),
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: _vamp),
                ),
              ),
            const SizedBox(height: 12),
            TrText(
              const Tr('카드는 인원 + 가운데 3장이 있어야 해요 ({n}장).', 'You need players + 3 center cards ({n} cards).', '需要人数 + 中间3张牌（共{n}张）。',
                      '人数 ＋ 中央3枚のカードが必要です（{n}枚）。')
                  .fill({'n': '$_need'}),
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: kMuted),
            ),
            if ((_counts[OnuwRole.alphaWolf] ?? 0) > 0)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: TrText(
                  Tr('태초의 늑대인간: 늑대인간 카드 1장을 더 준비해서 가운데 카드 옆에 따로 엎어 두세요.', 'Alpha Wolf: put one extra Werewolf card face down beside the center cards.',
                      '头狼：再准备一张狼人牌，面朝下单独放在中间牌旁边。', 'アルファウルフ：人狼カードをもう1枚、中央のカードの横に別に伏せて置いてください。'),
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: _wolf),
                ),
              ),
            if (usedSets.contains(OnuwSet.vampire))
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: TrText(
                  Tr('표식: 모든 사람 앞에 결백 표식을 엎어 두고, 나머지 표식은 표식 판에 놓으세요.', 'Marks: give every player a face-down Mark of Clarity and put the other marks on the mark boards.',
                      '标记：每位玩家面前面朝下放一个清明标记，其余标记放在标记板上。', '印：全員の前に清らかな印を伏せて置き、残りの印は印ボードに置いてください。'),
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: _vamp),
                ),
              ),
            const SizedBox(height: 10),
            TextButton.icon(
              onPressed: () => setState(() => _counts = OnuwRules.recommended(_players, _sets)),
              icon: const Icon(Icons.auto_fix_high),
              label: const TrText(Tr('추천 카드로 바꾸기', 'Use recommended cards', '换成推荐牌组', 'おすすめのカードにする')),
            ),
          ]),
        ),
        const SizedBox(height: 14),
        SetupCard(
          title: const Tr('밤 진행 설정', 'Night settings', '夜晚设置', '夜の設定'),
          child: Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            const TrText(Tr('역할마다 깨어 있는 시간', 'Time per role', '每个角色的行动时间', '役職ごとの時間'),
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: kBody)),
            for (final s in const [7, 10, 15]) PickChip(text: const Tr('{s}초', '{s} sec', '{s}秒', '{s}秒').fill({'s': '$s'}).of(context), selected: _look == s, onTap: () => setState(() => _look = s)),
          ]),
        ),
        const SizedBox(height: 22),
        Center(
          child: Wrap(spacing: 16, runSpacing: 12, alignment: WrapAlignment.center, children: [
            BigButton(
              label: const Tr('밤 진행 시작', 'Start the night', '开始夜晚', '夜を始める'),
              icon: Icons.nightlight_round,
              fontSize: 20,
              onTap: ok ? () => setState(() => _phase = _Phase.night) : null,
            ),
            BigButton(
              label: const Tr('바로 낮으로', 'Skip to day', '直接进入白天', 'すぐ昼へ'),
              icon: Icons.wb_sunny_outlined,
              outlined: true,
              onTap: () => setState(() => _phase = _Phase.day),
            ),
          ]),
        ),
      ],
    );
  }
}

class _RoleChip extends StatelessWidget {
  final OnuwRole role;
  final int count;
  final VoidCallback onTap;
  final double width;
  const _RoleChip({required this.role, required this.count, required this.width, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = _teamColor(role);
    final on = count > 0;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: width,
        height: 56,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: on ? c.withValues(alpha: 0.12) : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: on ? c : kLine, width: 2),
        ),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: TrText(onuwRoleNames[role]!, maxLines: 1, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: on ? c : kBody)),
            ),
          ),
          if (on) ...[
            const SizedBox(width: 8),
            Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: c, shape: BoxShape.circle),
              child: Text('$count', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Colors.white)),
            ),
          ],
        ]),
      ),
    );
  }
}

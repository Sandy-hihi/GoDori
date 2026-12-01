import 'package:boardpad/models/companion/werewolf_rules.dart';
import 'package:boardpad/widgets/companion/companion_kit.dart';
import 'package:boardpad/widgets/home/home_theme.dart';
import 'package:flutter/material.dart';

/// 201차: 한밤의 늑대인간 (+황혼에서 새벽까지) 진행 — ① 인원·카드 고르기 ② 밤(공식 순서대로 역할 깨우기) ③ 낮(토론 → 3·2·1 투표 → 결과 안내)
class WerewolfScreen extends StatefulWidget {
  const WerewolfScreen({super.key});

  @override
  State<WerewolfScreen> createState() => _WerewolfScreenState();
}

enum _Phase { setup, night, day }

const _wolf = Color(0xFFB3412F);
const _village = Color(0xFF2F6FED);
const _solo = Color(0xFF8E44D9);

Color _teamColor(OnuwRole r) {
  if (OnuwRules.isWolf(r) || r == OnuwRole.minion) return _wolf;
  if (r == OnuwRole.tanner || r == OnuwRole.doppelganger) return _solo;
  return _village;
}

class _WerewolfScreenState extends State<WerewolfScreen> {
  _Phase _phase = _Phase.setup;
  int _players = 5;
  late Map<OnuwRole, int> _counts = OnuwRules.recommended(_players);
  bool _showDaybreak = false;
  int _look = 10;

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
        return CompanionScaffold(title: const Tr('한밤의 늑대인간', 'One Night Ultimate Werewolf', '一夜终极狼人', 'ワンナイト人狼'), body: _setup());
      case _Phase.night:
        return CompanionScaffold(
          title: const Tr('한밤의 늑대인간 · 밤', 'Werewolf · Night', '一夜狼人 · 夜晚', 'ワンナイト人狼 · 夜'),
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
          title: const Tr('한밤의 늑대인간 · 낮', 'Werewolf · Day', '一夜狼人 · 白天', 'ワンナイト人狼 · 昼'),
          onClose: () => setState(() => _phase = _Phase.setup),
          body: DayTalkVote(
            title: const Tr('누가 늑대인간일까요?', 'Who are the werewolves?', '谁是狼人？', '人狼は誰でしょう？'),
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
    final roles = [
      for (final r in OnuwRole.values)
        if (OnuwRules.base.contains(r) || _showDaybreak || (_counts[r] ?? 0) > 0) r,
    ];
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
                  _counts = OnuwRules.recommended(n);
                }),
              ),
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
            LayoutBuilder(builder: (context, box) {
              const gap = 10.0;
              final cols = ((box.maxWidth + gap) / (180 + gap)).floor().clamp(2, 8).toInt();
              final w = ((box.maxWidth - gap * (cols - 1)) / cols).floorToDouble();
              return Wrap(spacing: gap, runSpacing: gap, children: [
                for (final r in roles) _RoleChip(role: r, width: w, count: _counts[r] ?? 0, onTap: () => _tapRole(r)),
              ]);
            }),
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
                  Tr('알파 늑대: 늑대인간 카드 1장을 더 준비해서 가운데 카드 옆에 따로 엎어 두세요.', 'Alpha Wolf: put one extra Werewolf card face down beside the center cards.',
                      '头狼：再准备一张狼人牌，面朝下单独放在中间牌旁边。', 'アルファウルフ：人狼カードをもう1枚、中央のカードの横に別に伏せて置いてください。'),
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: _wolf),
                ),
              ),
            const SizedBox(height: 10),
            TextButton.icon(
              onPressed: () => setState(() => _showDaybreak = !_showDaybreak),
              icon: Icon(_showDaybreak ? Icons.expand_less : Icons.expand_more),
              label: TrText(_showDaybreak
                  ? const Tr('확장(황혼에서 새벽까지) 역할 접기', 'Hide Daybreak roles', '收起《破晓》角色', 'デイブレイクの役職を隠す')
                  : const Tr('확장(황혼에서 새벽까지) 역할 보기', 'Show Daybreak roles', '显示《破晓》角色', 'デイブレイクの役職を表示')),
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

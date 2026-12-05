import 'dart:math' as math;

import 'package:boardpad/models/companion/avalon_rules.dart';
import 'package:boardpad/widgets/companion/companion_kit.dart';
import 'package:boardpad/widgets/home/home_theme.dart';
import 'package:flutter/material.dart';

/// 173차: 레지스탕스 아발론 진행자 — ① 인원·역할 고르기 ② 밤 진행(기기 음성) ③ 원정 기록판(거부 5번 · 4번째 원정 실패 2장 · 암살)
class AvalonScreen extends StatefulWidget {
  const AvalonScreen({super.key});

  @override
  State<AvalonScreen> createState() => _AvalonScreenState();
}

enum _Phase { setup, night, board }

const _good = Color(0xFF2F6FED);
const _evil = Color(0xFFD64545);

class _AvalonScreenState extends State<AvalonScreen> {
  _Phase _phase = _Phase.setup;
  int _players = 5;
  final Set<AvalonRole> _roles = {AvalonRole.merlin, AvalonRole.assassin};
  bool _lady = false;
  int _look = 5;

  late AvalonBoard _board = AvalonBoard(_players);
  final List<AvalonBoard> _history = [];

  /// 암살 결과: null 아직, true 멀린 맞힘(악 승), false 틀림(선 승)
  bool? _assassinHit;

  bool get _hasMerlin => _roles.contains(AvalonRole.merlin);

  void _toggle(AvalonRole r) {
    setState(() {
      if (_roles.contains(r)) {
        _roles.remove(r);
        if (r == AvalonRole.merlin) {
          _roles
            ..remove(AvalonRole.assassin)
            ..remove(AvalonRole.percival);
        }
      } else {
        _roles.add(r);
        if (r == AvalonRole.merlin) _roles.add(AvalonRole.assassin);
        if (r == AvalonRole.percival) _roles.addAll([AvalonRole.merlin, AvalonRole.assassin]);
      }
    });
  }

  void _newBoard() {
    _board = AvalonBoard(_players);
    _history.clear();
    _assassinHit = null;
  }

  void _push(AvalonBoard next) {
    setState(() {
      _history.add(_board);
      _board = next;
    });
    _announce();
  }

  void _undo() {
    if (_history.isEmpty) return;
    setState(() {
      _board = _history.removeLast();
      _assassinHit = null;
    });
  }

  /// 원정 결과·게임 끝을 음성으로 알림 (189차: 대사 여러 개를 차례로 — 더빙 파일)
  Future<void> _announce() async {
    final b = _board;
    if (b.fiveRejects) {
      await Voice.instance.play(AvalonVoice.fiveRejects);
      return;
    }
    if (b.quests.isEmpty || b.rejects > 0) return;
    final last = b.quests.last;
    final lines = <VoiceLine>[
      last.success ? AvalonVoice.questSuccess : AvalonVoice.questFail,
      AvalonVoice.fails(last.fails.clamp(0, 5).toInt()),
      if (b.evilThree) AvalonVoice.evilThree,
      if (b.goodThree) _hasMerlin ? AvalonVoice.goodThreeAssassin : AvalonVoice.goodThree,
    ];
    final mark = ++_announceRun;
    for (final l in lines) {
      if (!mounted || mark != _announceRun) return;
      await Voice.instance.play(l);
    }
  }

  int _announceRun = 0;

  @override
  Widget build(BuildContext context) {
    switch (_phase) {
      case _Phase.setup:
        return CompanionScaffold(
          title: const Tr('아발론 진행자', 'Avalon moderator', '阿瓦隆主持人', 'アヴァロン進行役'),
          body: _setup(),
        );
      case _Phase.night:
        return CompanionScaffold(
          title: const Tr('아발론 · 밤', 'Avalon · Night', '阿瓦隆 · 夜晚', 'アヴァロン · 夜'),
          dark: true,
          onClose: () => setState(() => _phase = _Phase.setup),
          body: NightRunner(
            lines: AvalonRules.nightScript(_roles, look: _look),
            doneLabel: const Tr('원정 기록판으로', 'Go to quest board', '进入任务板', 'クエストボードへ'),
            onStop: () => setState(() => _phase = _Phase.setup),
            onDone: () => setState(() => _phase = _Phase.board),
          ),
        );
      case _Phase.board:
        return CompanionScaffold(
          title: const Tr('아발론 · 원정 기록판', 'Avalon · Quest board', '阿瓦隆 · 任务板', 'アヴァロン · クエストボード'),
          onClose: () => setState(() => _phase = _Phase.setup),
          actions: [
            BigButton(
              label: const Tr('되돌리기', 'Undo', '撤销', '元に戻す'),
              icon: Icons.undo,
              outlined: true,
              fontSize: 15,
              onTap: _history.isEmpty ? null : _undo,
            ),
          ],
          body: _boardView(),
        );
    }
  }

  // ── ① 준비 ──────────────────────────────────────
  Widget _setup() {
    final fits = AvalonRules.fits(_players, _roles);
    final (good, evil) = AvalonRules.cardCounts(_players);
    final goodSpecial = _roles.where((r) => !AvalonRules.isEvil(r)).length;
    final evilSpecial = _roles.where(AvalonRules.isEvil).length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(32, 6, 32, 28),
      children: [
        SetupCard(
          title: const Tr('몇 명이 하나요?', 'How many players?', '几个人玩？', '何人で遊びますか？'),
          child: Wrap(spacing: 10, runSpacing: 10, children: [
            for (var n = AvalonRules.minPlayers; n <= AvalonRules.maxPlayers; n++)
              PickChip(text: '$n', selected: _players == n, onTap: () => setState(() => _players = n)),
          ]),
        ),
        const SizedBox(height: 14),
        SetupCard(
          title: const Tr('특수 역할', 'Special characters', '特殊角色', '特殊役職'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // 207차: 역할 칸 크기 통일 — 한 줄에 3칸(좁으면 2칸) 같은 너비·같은 높이
            LayoutBuilder(builder: (context, box) {
              const gap = 10.0;
              final cols = box.maxWidth >= 720 ? 3 : 2;
              final w = ((box.maxWidth - gap * (cols - 1)) / cols).floorToDouble();
              return Wrap(spacing: gap, runSpacing: gap, children: [
                for (final r in AvalonRole.values)
                  _RoleChip(
                    role: r,
                    width: w,
                    selected: _roles.contains(r),
                    // 암살자는 멀린과 함께 자동
                    onTap: r == AvalonRole.assassin ? null : () => _toggle(r),
                  ),
              ]);
            }),
            const SizedBox(height: 14),
            TrText(
              const Tr('카드: 선 {g}장(특수 {gs} + 일반 {gn}) · 악 {e}장(특수 {es} + 일반 {en})',
                      'Cards: {g} good ({gs} special + {gn} loyal) · {e} evil ({es} special + {en} minion)',
                      '卡牌：正义{g}张（特殊{gs} + 普通{gn}）· 邪恶{e}张（特殊{es} + 普通{en}）',
                      'カード：善{g}枚（特殊{gs} + 一般{gn}）· 悪{e}枚（特殊{es} + 一般{en}）')
                  .fill({
                'g': '$good',
                'gs': '$goodSpecial',
                'gn': '${(good - goodSpecial).clamp(0, 10)}',
                'e': '$evil',
                'es': '$evilSpecial',
                'en': '${(evil - evilSpecial).clamp(0, 10)}',
              }),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: kInk),
            ),
            if (!fits)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: TrText(
                  const Tr('악 역할이 악 인원({e}명)보다 많아요. 역할을 줄여 주세요.', 'Too many evil characters for {e} evil players.',
                          '邪恶角色多于邪恶人数（{e}人），请减少角色。', '悪の役職が悪の人数（{e}人）より多いです。減らしてください。')
                      .fill({'e': '$evil'}),
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: _evil),
                ),
              ),
            if (_roles.contains(AvalonRole.morgana) && !_roles.contains(AvalonRole.percival))
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: TrText(
                  Tr('모르가나는 퍼시벌과 함께 쓸 때 의미가 있어요.', 'Morgana only matters with Percival in the game.', '莫甘娜需要和派西维尔一起使用才有意义。',
                      'モルガナはパーシヴァルと一緒に使うと意味があります。'),
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: kMuted),
                ),
              ),
          ]),
        ),
        const SizedBox(height: 14),
        SetupCard(
          title: const Tr('밤 진행 설정', 'Night settings', '夜晚设置', '夜の設定'),
          child: Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            const TrText(Tr('눈 뜨고 확인하는 시간', 'Time to look', '睁眼确认时间', '確認する時間'),
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: kBody)),
            for (final s in const [3, 5, 8])
              PickChip(text: const Tr('{s}초', '{s} sec', '{s}秒', '{s}秒').fill({'s': '$s'}).of(context), selected: _look == s, onTap: () => setState(() => _look = s)),
            const SizedBox(width: 18),
            PickChip(
              text: '${const Tr('호수의 여인', 'Lady of the Lake', '湖中仙女', '湖の乙女').of(context)} ${_lady ? '✓' : ''}',
              selected: _lady,
              onTap: () => setState(() => _lady = !_lady),
            ),
          ]),
        ),
        const SizedBox(height: 22),
        Wrap(alignment: WrapAlignment.center, spacing: 16, runSpacing: 12, children: [
          BigButton(
            label: const Tr('밤 진행 시작', 'Start the night', '开始夜晚', '夜を始める'),
            icon: Icons.nightlight_round,
            fontSize: 20,
            onTap: fits
                ? () => setState(() {
                      _newBoard();
                      _phase = _Phase.night;
                    })
                : null,
          ),
          BigButton(
            label: const Tr('바로 원정 기록판', 'Skip to quest board', '直接进入任务板', 'すぐクエストボードへ'),
            icon: Icons.flag_outlined,
            outlined: true,
            onTap: fits
                ? () => setState(() {
                      _newBoard();
                      _phase = _Phase.board;
                    })
                : null,
          ),
        ]),
      ],
    );
  }

  // ── ③ 원정 기록판 ────────────────────────────────
  // 254차: 실제 게임판 사진 + 실물 토큰으로 그림. 가로 화면이면 왼쪽 게임판 · 오른쪽 진행 버튼
  Widget _boardView() {
    final b = _board;
    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth > c.maxHeight * 1.25;
      final double boardW = wide
          ? math.min(c.maxWidth * 0.6, (c.maxHeight - 70) * _RealBoard.aspect)
          : math.min(c.maxWidth - 48, c.maxHeight * 0.5 * _RealBoard.aspect);
      final proposal = b.over
          ? const SizedBox.shrink()
          : TrText(
              const Tr('{q}번째 원정 · {n}번째 원정대 제안 (5번째도 거부되면 악의 승리)',
                      'Quest {q} · proposal {n} (a 5th rejection means evil wins)',
                      '第{q}次任务 · 第{n}次组队提案（第5次也被否决则邪恶方获胜）',
                      '第{q}クエスト · {n}回目の提案（5回目も否決なら悪の勝利）')
                  .fill({'q': '${b.current + 1}', 'n': '${b.rejects + 1}'}),
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w800, color: b.rejects >= 4 ? _evil : kBody),
            );
      final boardCol = Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(width: boardW, child: _RealBoard(players: _players, board: b)),
        const SizedBox(height: 10),
        SizedBox(width: boardW, child: proposal),
      ]);
      final action = Center(child: SingleChildScrollView(child: _boardAction()));
      if (wide) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 20),
          child: Row(children: [
            boardCol,
            const SizedBox(width: 24),
            Expanded(child: action),
          ]),
        );
      }
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 4, 24, 20),
        child: Column(children: [boardCol, const SizedBox(height: 12), Expanded(child: action)]),
      );
    });
  }

  Widget _boardAction() {
    final b = _board;
    // 끝
    if (b.fiveRejects || b.evilThree || _assassinHit == true) {
      return _EndBanner(
        good: false,
        reason: b.fiveRejects
            ? const Tr('원정대가 다섯 번 거부되었어요', 'The team was rejected five times', '队伍被连续否决五次', 'チームが5回否決されました')
            : b.evilThree
                ? const Tr('원정이 세 번 실패했어요', 'Three quests failed', '三次任务失败', 'クエストが3回失敗しました')
                : const Tr('암살자가 멀린을 찾아냈어요', 'The Assassin found Merlin', '刺客找到了梅林', '暗殺者がマーリンを見つけました'),
        onAgain: () => setState(() {
          _phase = _Phase.setup;
        }),
      );
    }
    if (b.goodThree) {
      if (!_hasMerlin || _assassinHit == false) {
        return _EndBanner(
          good: true,
          reason: _hasMerlin
              ? const Tr('암살자가 멀린을 못 찾았어요', 'The Assassin missed Merlin', '刺客没找到梅林', '暗殺者はマーリンを外しました')
              : const Tr('원정이 세 번 성공했어요', 'Three quests succeeded', '三次任务成功', 'クエストが3回成功しました'),
          onAgain: () => setState(() => _phase = _Phase.setup),
        );
      }
      // 암살 단계
      return Column(children: [
        const Icon(Icons.gps_fixed, size: 46, color: _evil),
        const SizedBox(height: 10),
        const TrText(
          Tr('암살자의 차례! 악의 하수인들과 의논한 뒤 멀린이라고 생각하는 사람을 지목하세요.',
              "Assassin's turn! After talking with the minions, name the player you think is Merlin.", '刺客的回合！与爪牙商量后，指认你认为是梅林的人。',
              '暗殺者の番！手下と相談して、マーリンだと思う人を指名してください。'),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: kInk, height: 1.35),
        ),
        const SizedBox(height: 20),
        Wrap(spacing: 16, runSpacing: 12, alignment: WrapAlignment.center, children: [
          BigButton(
            label: const Tr('멀린이 맞아요', 'It was Merlin', '是梅林', 'マーリンだった'),
            color: _evil,
            onTap: () {
              setState(() => _assassinHit = true);
              _announceRun++;
              Voice.instance.play(AvalonVoice.assassinHit);
            },
          ),
          BigButton(
            label: const Tr('멀린이 아니에요', 'Not Merlin', '不是梅林', 'マーリンではない'),
            color: _good,
            onTap: () {
              setState(() => _assassinHit = false);
              _announceRun++;
              Voice.instance.play(AvalonVoice.assassinMiss);
            },
          ),
        ]),
      ]);
    }
    // 진행 중
    return Column(children: [
      TrText(
        const Tr('{q}번째 원정 · 원정대 {n}명', 'Quest {q} · team of {n}', '第{q}次任务 · 队伍{n}人', '第{q}クエスト · {n}人')
            .fill({'q': '${b.current + 1}', 'n': '${b.size}'}),
        style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: kInk),
      ),
      const SizedBox(height: 6),
      TrText(
        b.failsNeeded == 2
            ? const Tr('이번 원정은 실패 카드가 2장 이상이어야 실패해요', 'This quest needs 2 fail cards to fail', '本次任务需要2张以上失败卡才算失败',
                '今回のクエストは失敗カードが2枚以上で失敗です')
            : const Tr('대표가 원정대를 고르고, 모두 찬성·반대를 동시에 공개해요', 'The leader picks a team, then everyone reveals approve/reject together',
                '队长挑选队伍，所有人同时公开赞成或反对', 'リーダーがチームを選び、全員同時に賛成・反対を公開します'),
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: b.failsNeeded == 2 ? _evil : kMuted),
      ),
      if (_lady && b.current >= 2 && b.current <= 4 && b.rejects == 0)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: TrText(
            const Tr('호수의 여인: 토큰을 가진 사람이 다른 한 명의 충성 카드를 확인하고 토큰을 넘겨요',
                'Lady of the Lake: the holder checks one player\'s loyalty and passes the token', '湖中仙女：持有者查看另一人的阵营并交出标记',
                '湖の乙女：持っている人が他の1人の忠誠を確認し、トークンを渡します'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: kBlue),
          ),
        ),
      const SizedBox(height: 22),
      Wrap(spacing: 16, runSpacing: 12, alignment: WrapAlignment.center, children: [
        BigButton(
          label: const Tr('원정대 거부됨', 'Team rejected', '队伍被否决', 'チーム否決'),
          icon: Icons.thumb_down_alt_outlined,
          color: kAmber,
          textColor: kInk,
          onTap: () {
            _push(b.reject());
            if (_board.rejects < 5) {
              _announceRun++;
              Voice.instance.play(AvalonVoice.rejected);
            }
          },
        ),
        BigButton(
          label: const Tr('승인 → 원정 결과 입력', 'Approved → enter result', '通过 → 输入任务结果', '承認 → 結果を入力'),
          icon: Icons.how_to_vote_outlined,
          onTap: () => _askResult(b),
        ),
      ]),
    ]);
  }

  Future<void> _askResult(AvalonBoard b) async {
    final fails = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const TrText(Tr('원정 카드를 섞어서 공개했나요?', 'Shuffle and reveal the quest cards', '洗混任务卡后公开了吗？', 'クエストカードを混ぜて公開しましたか？'),
            style: TextStyle(fontWeight: FontWeight.w900)),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const TrText(Tr('실패 카드가 몇 장인가요?', 'How many fail cards?', '有几张失败卡？', '失敗カードは何枚ですか？'),
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 16),
          Wrap(spacing: 10, runSpacing: 10, children: [
            for (var n = 0; n <= b.size; n++)
              SizedBox(
                width: 64,
                height: 64,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(ctx, n),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: n == 0 ? _good : _evil,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    padding: EdgeInsets.zero,
                  ),
                  child: Text('$n', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900)),
                ),
              ),
          ]),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const TrText(Tr('취소', 'Cancel', '取消', 'キャンセル'))),
        ],
      ),
    );
    if (fails == null || !mounted) return;
    _push(b.result(fails));
  }
}

class _RoleChip extends StatelessWidget {
  final AvalonRole role;
  final bool selected;
  final VoidCallback? onTap;
  final double width;
  const _RoleChip({required this.role, required this.selected, required this.width, this.onTap});

  @override
  Widget build(BuildContext context) {
    final evil = AvalonRules.isEvil(role);
    final c = evil ? _evil : _good;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: width,
        height: 96,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: selected ? c.withValues(alpha: 0.10) : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: selected ? c : kLine, width: 2),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(selected ? Icons.check_circle : Icons.circle_outlined, color: selected ? c : kLine, size: 24),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              TrText(avalonRoleNames[role]!, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: c)),
              const SizedBox(height: 2),
              TrText(
                role == AvalonRole.assassin
                    ? const Tr('멀린을 넣으면 함께 들어가요', 'Comes with Merlin', '加入梅林时自动加入', 'マーリンと一緒に入ります')
                    : avalonRoleHints[role]!,
                maxLines: 2,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: kMuted, height: 1.3),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// 254차: 실제 아발론 게임판 사진 위에 결과 마커·라운드 마커·투표 마커를 올린 원정 기록판
/// (사진·토큰은 매장 보유 실물을 찍은 것 — 매장 안에서만 씀)
class _RealBoard extends StatelessWidget {
  final int players;
  final AvalonBoard board;
  const _RealBoard({required this.players, required this.board});

  static const aspect = 1100 / 803;

  /// 인원별 게임판에서 원정 원(q)·투표 칸(v) 가운데 위치 (가로·세로 비율)
  static const _layout = <int, (List<(double, double)>, List<(double, double)>)>{
    5: ([(0.100, 0.529), (0.285, 0.534), (0.482, 0.544), (0.673, 0.549), (0.862, 0.539)],
        [(0.087, 0.870), (0.233, 0.870), (0.374, 0.870), (0.518, 0.865), (0.664, 0.865)]),
    6: ([(0.113, 0.526), (0.300, 0.529), (0.500, 0.529), (0.691, 0.529), (0.882, 0.534)],
        [(0.100, 0.855), (0.245, 0.855), (0.391, 0.855), (0.531, 0.855), (0.669, 0.855)]),
    7: ([(0.109, 0.529), (0.300, 0.534), (0.491, 0.534), (0.682, 0.534), (0.864, 0.534)],
        [(0.100, 0.863), (0.240, 0.863), (0.382, 0.863), (0.524, 0.863), (0.669, 0.863)]),
    8: ([(0.105, 0.531), (0.291, 0.531), (0.482, 0.531), (0.673, 0.531), (0.864, 0.531)],
        [(0.087, 0.863), (0.231, 0.863), (0.373, 0.863), (0.513, 0.863), (0.658, 0.863)]),
    9: ([(0.100, 0.541), (0.300, 0.541), (0.500, 0.541), (0.687, 0.531), (0.876, 0.524)],
        [(0.087, 0.868), (0.242, 0.868), (0.382, 0.868), (0.527, 0.868), (0.669, 0.863)]),
    10: ([(0.105, 0.534), (0.296, 0.534), (0.487, 0.534), (0.673, 0.536), (0.864, 0.536)],
        [(0.091, 0.848), (0.236, 0.848), (0.382, 0.848), (0.520, 0.848), (0.658, 0.848)]),
  };

  @override
  Widget build(BuildContext context) {
    final p = players.clamp(5, 10).toInt();
    final (quests, votes) = _layout[p]!;
    final b = board;
    return AspectRatio(
      aspectRatio: aspect,
      child: LayoutBuilder(builder: (context, c) {
        final w = c.maxWidth, h = c.maxHeight;
        Widget at(double x, double y, double size, Widget child) => Positioned(
              left: x * w - size / 2,
              top: y * h - size / 2,
              width: size,
              height: size,
              child: child,
            );
        final big = w * 0.165; // 원정 원 지름
        final small = w * 0.105; // 투표 칸 지름
        final voteSlot = b.rejects.clamp(0, 4).toInt();
        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(w * 0.035),
            boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 18, offset: Offset(0, 6))],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(w * 0.035),
            child: Stack(children: [
              Positioned.fill(child: Image.asset('assets/images/avalon_board_$p.jpg', fit: BoxFit.cover)),
              // 지금 원정 — 주황 테두리 + 라운드 마커
              if (!b.over && b.current < 5) ...[
                at(quests[b.current].$1, quests[b.current].$2, big * 1.08, const _Glow()),
                at(quests[b.current].$1 + 0.068, quests[b.current].$2 + 0.082, w * 0.075,
                    Image.asset('assets/images/avalon_round_marker.png')),
              ],
              // 끝난 원정 — 선(파랑)·악(빨강) 결과 마커
              for (var i = 0; i < b.quests.length && i < 5; i++)
                at(quests[i].$1, quests[i].$2, big, _ResultMarker(quest: b.quests[i], width: w)),
              // 투표 마커 — 지금이 몇 번째 원정대 제안인지
              at(votes[voteSlot].$1, votes[voteSlot].$2, small, Image.asset('assets/images/avalon_vote_marker.png')),
            ]),
          ),
        );
      }),
    );
  }
}

class _Glow extends StatelessWidget {
  const _Glow();
  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: kOrange, width: 4),
          boxShadow: [BoxShadow(color: kOrange.withValues(alpha: 0.6), blurRadius: 16, spreadRadius: 2)],
        ),
      );
}

class _ResultMarker extends StatelessWidget {
  final AvalonQuest quest;
  final double width;
  const _ResultMarker({required this.quest, required this.width});
  @override
  Widget build(BuildContext context) => Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
        Positioned.fill(
          child: Image.asset(
              quest.success ? 'assets/images/avalon_result_good.png' : 'assets/images/avalon_result_evil.png'),
        ),
        if (quest.fails > 0)
          Positioned(
            bottom: -width * 0.012,
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: width * 0.012, vertical: width * 0.003),
              decoration: BoxDecoration(color: const Color(0xDD000000), borderRadius: BorderRadius.circular(99)),
              child: TrText(const Tr('실패 {n}', '{n} fail', '失败{n}', '失敗{n}').fill({'n': '${quest.fails}'}),
                  style: TextStyle(fontSize: width * 0.022, fontWeight: FontWeight.w900, color: Colors.white)),
            ),
          ),
      ]);
}

class _EndBanner extends StatelessWidget {
  final bool good;
  final Tr reason;
  final VoidCallback onAgain;
  const _EndBanner({required this.good, required this.reason, required this.onAgain});

  @override
  Widget build(BuildContext context) => Column(children: [
        Icon(good ? Icons.shield : Icons.local_fire_department, size: 64, color: good ? _good : _evil),
        const SizedBox(height: 8),
        TrText(
          good
              ? const Tr('선의 승리!', 'Good wins!', '正义方获胜！', '善の勝利！')
              : const Tr('악의 승리!', 'Evil wins!', '邪恶方获胜！', '悪の勝利！'),
          style: TextStyle(fontSize: 44, fontWeight: FontWeight.w900, color: good ? _good : _evil),
        ),
        const SizedBox(height: 4),
        TrText(reason, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: kBody)),
        const SizedBox(height: 22),
        BigButton(label: const Tr('새 게임', 'New game', '新游戏', '新しいゲーム'), icon: Icons.replay, onTap: onAgain),
      ]);
}

import 'package:boardpad/screens/companion/avalon_screen.dart';
import 'package:boardpad/screens/companion/cheese_thief_screen.dart';
import 'package:boardpad/screens/companion/ready_set_bet_screen.dart';
import 'package:boardpad/screens/companion/deception_screen.dart';
import 'package:boardpad/screens/companion/insider_screen.dart';
import 'package:boardpad/screens/companion/skull_king_screen.dart';
import 'package:boardpad/models/companion/werewolf_rules.dart';
import 'package:boardpad/screens/companion/werewolf_screen.dart';
import 'package:boardpad/screens/companion/werewords_screen.dart';
import 'package:boardpad/models/companion/companion_registry.dart';
import 'package:boardpad/services/companion_settings.dart';
import 'package:boardpad/widgets/companion/companion_kit.dart';
import 'package:boardpad/widgets/home/home_theme.dart';
import 'package:flutter/material.dart';

/// 173차: 게임도구 '게임 진행' 탭 — 진행자가 필요한 보드게임을 패드가 대신 진행 (사장님 피드백)
/// 189차: 매장 설정(관리자 웹 '매장 설정' → 게임 진행 도구)에 따라 보이는 도구만 — 기본은 매장 게임 목록에 있는 게임만
/// 새 게임을 넣으려면 models/companion/companion_registry.dart 한 줄 + 아래 [_visuals] + lib/screens/companion/ 화면 하나
/// 210차: 게임 진행 도구 화면 (게임 목록 상세에서 바로 열기) — 화면이 없는 도구면 null
/// 234차: 한밤의 시리즈는 게임(BGG 번호)에 따라 바로 그 화면 — 수수께끼는 한밤의 수수께끼, 늑대인간·새벽·뱀파이어는 그 게임만 골라 둔 화면
Widget? companionScreenFor(String id, {Object? geekId}) {
  if (id == 'werewolf') {
    final g = geekIdOf(geekId);
    if (g == 219215 || g == 245422) return const WerewordsScreen();
    if (g == 147949) return const WerewolfScreen(initialSets: {OnuwSet.werewolf});
    if (g == 163166) return const WerewolfScreen(initialSets: {OnuwSet.daybreak});
    if (g == 180956) return const WerewolfScreen(initialSets: {OnuwSet.vampire});
  }
  return _CompanionHubState._visuals[id]?.open();
}

class CompanionHub extends StatefulWidget {
  const CompanionHub({super.key});

  @override
  State<CompanionHub> createState() => _CompanionHubState();
}

class _CompanionHubState extends State<CompanionHub> {
  late Future<Set<int>> _geekIds = _loadIds();

  Future<Set<int>> _loadIds() async {
    await CompanionSettings.ensure();
    try {
      return await CompanionSettings.storeGeekIds();
    } catch (_) {
      return const {};
    }
  }

  static final Map<String, _HubGame> _visuals = {
    'avalon': _HubGame(
      desc: const Tr('밤 대본을 음성으로 읽어 주고, 원정 결과·거부 횟수·암살까지 기록해요', 'Reads the night script aloud and tracks quests, rejects and the assassination',
          '语音朗读夜晚台词，记录任务结果、否决次数和刺杀', '夜の台本を音声で読み上げ、クエスト結果・否決回数・暗殺まで記録します'),
      icon: Icons.shield_moon_outlined,
      color: const Color(0xFF2F4B8F),
      open: () => const AvalonScreen(),
    ),
    'cheeseThief': _HubGame(
      desc: const Tr('1시부터 6시까지 깨우고, 인원에 맞게 부하 고르기와 3·2·1 지목까지 진행해요', 'Wakes mice from 1 to 6 a.m., runs follower selection and the 3-2-1 vote',
          '从1点到6点依次唤醒，按人数选手下，再进行3·2·1指认', '1時から6時まで起こし、人数に合わせた手下選びと3·2·1の指さしまで進行します'),
      icon: Icons.bedtime_outlined,
      color: const Color(0xFFE0A21B),
      open: () => const CheeseThiefScreen(),
    ),
    'readySetBet': _HubGame(
      desc: const Tr('패드가 주사위를 굴리고 말 9마리가 달려요. 실감 나는 경마 중계까지! 모두 베팅에만 집중하세요', 'The pad rolls the dice, runs all 9 horses and calls the race. Everyone just bets!',
          '平板掷骰子，9匹马自动赛跑，还有现场解说。大家只管下注！', 'パッドがサイコロを振り、9頭の馬が走って実況まで。みんなはベットに集中！'),
      icon: Icons.emoji_events_outlined,
      color: const Color(0xFF2E7D4F),
      open: () => const ReadySetBetScreen(),
    ),
    // 201차
    'werewolf': _HubGame(
      desc: const Tr('늑대인간 · 황혼에서 새벽까지 · 뱀파이어를 섞어서 밤 진행, 한밤의 수수께끼는 단어·타이머까지',
          'Mix Werewolf, Daybreak and Vampire for the night — plus Werewords with words and timer',
          '混合狼人、破晓、吸血鬼进行夜晚，一夜猜词也提供词语和计时', '人狼・デイブレイク・ヴァンパイアを混ぜて夜を進行、ワードはお題とタイマーまで'),
      icon: Icons.dark_mode_outlined,
      color: const Color(0xFFB3412F),
      open: () => const OneNightSeriesScreen(),
    ),
    'deception': _HubGame(
      desc: const Tr('살인자·공범·목격자 밤 진행, 라운드마다 30초 발표 타이머와 사건 해결 판정', 'Runs the murderer/accomplice/witness night, 30-second talks each round and the verdict',
          '进行凶手·帮凶·目击者的夜晚，每轮30秒发言计时和破案判定', '殺人犯・共犯者・目撃者の夜を進行し、ラウンドごとの30秒発表タイマーと事件解決の判定'),
      icon: Icons.search,
      color: const Color(0xFF1F7A74),
      open: () => const DeceptionScreen(),
    ),
    'insider': _HubGame(
      desc: const Tr('제시어 확인 진행, 질문 타이머, 쓴 시간만큼 토론, 두 번의 투표까지 (인사이더 블랙·팔로워도)',
          'Secret-word wake-up, question timer, discussion as long as the questions took, and both votes (Insider Black & Follower too)',
          '确认词语，提问计时，按提问用时讨论，再进行两轮投票（也支持黑色版·追随者）', 'お題確認、質問タイマー、かかった時間だけ議論、2回の投票まで（ブラック・フォロワー対応）'),
      icon: Icons.psychology_alt_outlined,
      color: const Color(0xFF6B3FC4),
      open: () => const InsiderScreen(),
    ),
    'skullKing': _HubGame(
      desc: const Tr('비드·딴 수·보너스를 한 번씩만 누르면 점수 계산 끝, 라운드마다 점수판으로 순위까지', 'One tap each for bids, tricks and bonuses — scores are done, with a scoreboard after every round',
          '叫牌、赢墩、奖励各点一下就算好分数，每轮结束显示计分板和排名', 'ビッド・獲得数・ボーナスを1回タップするだけで計算、ラウンドごとに得点表と順位'),
      icon: Icons.sailing_outlined,
      color: const Color(0xFF1F4E79),
      open: () => const SkullKingScreen(),
    ),
  };

  @override
  Widget build(BuildContext context) {
    bindTrLanguage();
    return FutureBuilder<Set<int>>(
      future: _geekIds,
      builder: (context, snap) {
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        return ValueListenableBuilder<int>(
          valueListenable: CompanionSettings.revision,
          builder: (context, _, _) {
            final tools = [
              for (final t in companionTools)
                if (_visuals.containsKey(t.id) && companionVisible(t, CompanionSettings.modeOf(t.id), snap.data!)) t,
            ];
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const TrText(
                  Tr('진행자가 필요한 게임, 패드가 대신 진행해 드려요', 'Games that need a moderator — the pad runs them for you', '需要主持人的游戏，平板替你主持',
                      '進行役が必要なゲームは、パッドが代わりに進行します'),
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: kInk),
                ),
                const SizedBox(height: 4),
                const TrText(
                  Tr('소리가 나요 — 패드 소리를 켜 주세요', 'This uses sound — turn the pad volume up', '会有声音——请打开平板音量', '音が出ます — パッドの音量を上げてください'),
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: kMuted),
                ),
                const SizedBox(height: 18),
                if (tools.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 40),
                    child: Center(
                      child: Column(children: [
                        const Icon(Icons.theater_comedy_outlined, size: 56, color: kLine),
                        const SizedBox(height: 12),
                        const TrText(
                          Tr('이 매장에서 쓸 수 있는 게임 진행 도구가 아직 없어요', 'No game hosting tools are available at this store yet',
                              '本店暂时没有可用的游戏主持工具', 'この店舗で使えるゲーム進行ツールはまだありません'),
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: kMuted),
                        ),
                        const SizedBox(height: 14),
                        TextButton.icon(
                          onPressed: () => setState(() => _geekIds = _loadIds()),
                          icon: const Icon(Icons.refresh),
                          label: const TrText(Tr('다시 확인', 'Check again', '重新检查', '再確認')),
                        ),
                      ]),
                    ),
                  )
                else
                  Wrap(spacing: 16, runSpacing: 16, children: [
                    for (final t in tools)
                      SizedBox(width: 372, child: _HubCard(tool: t, game: _visuals[t.id]!)),
                  ]),
              ]),
            );
          },
        );
      },
    );
  }
}

class _HubGame {
  final Tr desc;
  final IconData icon;
  final Color color;
  final Widget Function() open;
  const _HubGame({required this.desc, required this.icon, required this.color, required this.open});
}

class _HubCard extends StatelessWidget {
  final CompanionTool tool;
  final _HubGame game;
  const _HubCard({required this.tool, required this.game});

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: () => homeGo(context, game.open()),
          child: Container(
            height: 330,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(22), border: Border.all(color: kLine)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(color: game.color, borderRadius: BorderRadius.circular(20)),
                child: Icon(game.icon, color: Colors.white, size: 40),
              ),
              const SizedBox(height: 16),
              TrText(tool.name, maxLines: 2, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: kInk)),
              const SizedBox(height: 4),
              TrText(tool.players, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: game.color)),
              const SizedBox(height: 10),
              Expanded(
                child: TrText(game.desc,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: kBody, height: 1.4)),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                  decoration: BoxDecoration(color: kInk, borderRadius: BorderRadius.circular(20)),
                  child: const Row(mainAxisSize: MainAxisSize.min, children: [
                    TrText(Tr('시작하기', 'Start', '开始', '始める'),
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: Colors.white)),
                    SizedBox(width: 4),
                    Icon(Icons.arrow_forward, color: Colors.white, size: 18),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      );
}

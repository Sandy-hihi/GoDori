import 'package:boardpad/screens/companion/avalon_screen.dart';
import 'package:boardpad/screens/companion/cheese_thief_screen.dart';
import 'package:boardpad/screens/companion/ready_set_bet_screen.dart';
import 'package:boardpad/widgets/companion/companion_kit.dart';
import 'package:boardpad/widgets/home/home_theme.dart';
import 'package:flutter/material.dart';

/// 173차: 게임도구 '게임 진행' 탭 — 진행자가 필요한 보드게임을 패드가 대신 진행 (사장님 피드백)
/// 새 게임을 넣으려면 아래 목록에 한 줄 + lib/screens/companion/ 화면 하나
class CompanionHub extends StatelessWidget {
  const CompanionHub({super.key});

  @override
  Widget build(BuildContext context) {
    final games = <_HubGame>[
      _HubGame(
        name: const Tr('레지스탕스 아발론', 'The Resistance: Avalon', '抵抗组织：阿瓦隆', 'レジスタンス：アヴァロン'),
        players: const Tr('5~10명', '5-10 players', '5~10人', '5~10人'),
        desc: const Tr('밤 대본을 음성으로 읽어 주고, 원정 결과·거부 횟수·암살까지 기록해요', 'Reads the night script aloud and tracks quests, rejects and the assassination',
            '语音朗读夜晚台词，记录任务结果、否决次数和刺杀', '夜の台本を音声で読み上げ、クエスト結果・否決回数・暗殺まで記録します'),
        icon: Icons.shield_moon_outlined,
        color: const Color(0xFF2F4B8F),
        open: () => const AvalonScreen(),
      ),
      _HubGame(
        name: const Tr('누가 치즈를 훔쳤을까?', 'Cheese Thief', '谁偷了奶酪？', 'チーズ泥棒は誰だ？'),
        players: const Tr('4~8명', '4-8 players', '4~8人', '4~8人'),
        desc: const Tr('1시부터 6시까지 깨우고, 인원에 맞게 부하 고르기와 3·2·1 지목까지 진행해요', 'Wakes mice from 1 to 6 a.m., runs follower selection and the 3-2-1 vote',
            '从1点到6点依次唤醒，按人数选手下，再进行3·2·1指认', '1時から6時まで起こし、人数に合わせた手下選びと3·2·1の指さしまで進行します'),
        icon: Icons.bedtime_outlined,
        color: const Color(0xFFE0A21B),
        open: () => const CheeseThiefScreen(),
      ),
      _HubGame(
        name: const Tr('레디 셋 벳', 'Ready Set Bet', '赛马下注', 'レディ・セット・ベット'),
        players: const Tr('2~9명', '2-9 players', '2~9人', '2~9人'),
        desc: const Tr('패드가 주사위를 굴리고 말 9마리가 달려요. 모두 베팅에만 집중하세요!', 'The pad rolls the dice and runs all 9 horses. Everyone just bets!',
            '平板掷骰子，9匹马自动赛跑。大家只管下注！', 'パッドがサイコロを振り、9頭の馬が走ります。みんなはベットに集中！'),
        icon: Icons.emoji_events_outlined,
        color: const Color(0xFF2E7D4F),
        open: () => const ReadySetBetScreen(),
      ),
    ];
    return LayoutBuilder(builder: (context, box) {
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
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (var i = 0; i < games.length; i++) ...[
              if (i > 0) const SizedBox(width: 16),
              Expanded(child: _HubCard(game: games[i])),
            ],
          ]),
        ]),
      );
    });
  }
}

class _HubGame {
  final Tr name;
  final Tr players;
  final Tr desc;
  final IconData icon;
  final Color color;
  final Widget Function() open;
  const _HubGame(
      {required this.name, required this.players, required this.desc, required this.icon, required this.color, required this.open});
}

class _HubCard extends StatelessWidget {
  final _HubGame game;
  const _HubCard({required this.game});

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
              TrText(game.name, maxLines: 2, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: kInk)),
              const SizedBox(height: 4),
              TrText(game.players, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: game.color)),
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

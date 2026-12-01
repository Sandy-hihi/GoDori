import 'package:boardpad/models/companion/tr.dart';
import 'package:boardpad/models/companion/voice_lines.dart';
import 'package:boardpad/models/companion/voice_lines_social.dart';

/// 201차: 한밤의 늑대인간 (+황혼에서 새벽까지) 진행 — 카드 고르기 · 밤 대본 · 낮 안내
/// (화면: lib/screens/companion/werewolf_screen.dart, 대사: voice_lines_social.dart WerewolfVoice)
class OnuwRules {
  static const minPlayers = 3;
  static const maxPlayers = 10;

  /// 기본판에 들어 있는 역할 (나머지는 황혼에서 새벽까지)
  static const base = {
    OnuwRole.doppelganger, OnuwRole.werewolf, OnuwRole.minion, OnuwRole.mason, OnuwRole.seer, OnuwRole.robber,
    OnuwRole.troublemaker, OnuwRole.drunk, OnuwRole.insomniac, OnuwRole.villager, OnuwRole.hunter, OnuwRole.tanner,
  };

  /// 한 게임에 넣을 수 있는 장수 (프리메이슨은 0 또는 2장)
  static int maxCount(OnuwRole r) => switch (r) {
        OnuwRole.werewolf => 2,
        OnuwRole.mason => 2,
        OnuwRole.villager => 3,
        _ => 1,
      };

  static bool isWolf(OnuwRole r) =>
      r == OnuwRole.werewolf || r == OnuwRole.alphaWolf || r == OnuwRole.mysticWolf || r == OnuwRole.dreamWolf;

  /// 필요한 카드 수 = 인원 + 가운데 3장 (알파 늑대의 '가운데 늑대인간 카드'는 따로 1장 더)
  static int cardsNeeded(int players) => players.clamp(minPlayers, maxPlayers).toInt() + 3;

  static int cardCount(Map<OnuwRole, int> counts) => counts.values.fold(0, (a, b) => a + b);

  /// 처음 열 때 고른 카드 — 공식 추천에 가깝게 (인원 + 3장)
  static Map<OnuwRole, int> recommended(int players) {
    final p = players.clamp(minPlayers, maxPlayers).toInt();
    final m = <OnuwRole, int>{OnuwRole.werewolf: 2, OnuwRole.seer: 1, OnuwRole.robber: 1, OnuwRole.troublemaker: 1};
    if (p <= 5) {
      m[OnuwRole.villager] = p - 2; // 3명 1장 · 4명 2장 · 5명 3장
    } else {
      m[OnuwRole.minion] = 1;
      m[OnuwRole.drunk] = 1;
      m[OnuwRole.insomniac] = 1;
      if (p == 6) m[OnuwRole.villager] = 1;
      if (p >= 7) m[OnuwRole.mason] = 2;
      if (p >= 8) m[OnuwRole.villager] = 1;
      if (p >= 9) m[OnuwRole.hunter] = 1;
      if (p >= 10) m[OnuwRole.tanner] = 1;
    }
    return m;
  }

  /// 밤 대본 — 공식 순서. [look]: 역할마다 눈 뜨고 있는 초(공식: 열까지 세기)
  static List<ScriptLine> nightScript(Map<OnuwRole, int> counts, {int look = 10}) {
    bool has(OnuwRole r) => (counts[r] ?? 0) > 0;
    final lines = <ScriptLine>[ScriptLine(WerewolfVoice.closeAll, pause: 3)];
    void wake(OnuwRole r, {int? seconds}) {
      lines
        ..add(ScriptLine(WerewolfVoice.open[r]!, pause: seconds ?? look, countdown: true))
        ..add(ScriptLine(WerewolfVoice.close[r]!));
    }

    final dop = has(OnuwRole.doppelganger);
    if (has(OnuwRole.sentinel)) wake(OnuwRole.sentinel);
    if (dop) {
      wake(OnuwRole.doppelganger, seconds: look + 5); // 본 역할의 행동까지 바로 하므로 조금 더
      if (has(OnuwRole.minion)) {
        lines
          ..add(ScriptLine(WerewolfVoice.doppelMinion, pause: look, countdown: true))
          ..add(ScriptLine(WerewolfVoice.doppelMinionClose));
      }
    }
    final wolves = has(OnuwRole.werewolf) || has(OnuwRole.alphaWolf) || has(OnuwRole.mysticWolf) || has(OnuwRole.dreamWolf);
    if (wolves) {
      if (has(OnuwRole.dreamWolf)) {
        lines
          ..add(ScriptLine(WerewolfVoice.dreamWolvesOpen, pause: look, countdown: true))
          ..add(ScriptLine(WerewolfVoice.dreamWolvesClose));
      } else {
        wake(OnuwRole.werewolf);
      }
    }
    if (has(OnuwRole.alphaWolf)) wake(OnuwRole.alphaWolf);
    if (has(OnuwRole.mysticWolf)) wake(OnuwRole.mysticWolf);
    if (has(OnuwRole.minion)) {
      lines
        ..add(ScriptLine(WerewolfVoice.open[OnuwRole.minion]!, pause: look, countdown: true))
        ..add(ScriptLine(WerewolfVoice.minionClose));
    }
    for (final r in const [
      OnuwRole.mason, OnuwRole.seer, OnuwRole.apprenticeSeer, OnuwRole.paranormalInvestigator, OnuwRole.robber,
      OnuwRole.witch, OnuwRole.troublemaker, OnuwRole.villageIdiot, OnuwRole.drunk, OnuwRole.insomniac,
    ]) {
      if (has(r)) wake(r);
    }
    void doppelAgain(VoiceLine line) {
      lines
        ..add(ScriptLine(line, pause: look, countdown: true))
        ..add(ScriptLine(WerewolfVoice.close[OnuwRole.doppelganger]!));
    }

    if (dop && has(OnuwRole.insomniac)) doppelAgain(WerewolfVoice.doppelInsomniac);
    if (has(OnuwRole.revealer)) {
      wake(OnuwRole.revealer);
      if (dop) doppelAgain(WerewolfVoice.doppelRevealer);
    }
    if (has(OnuwRole.curator)) {
      wake(OnuwRole.curator);
      if (dop) doppelAgain(WerewolfVoice.doppelCurator);
    }
    lines.add(ScriptLine(WerewolfVoice.morning, pause: 0));
    return lines;
  }

  /// 낮·투표 안내 (고른 역할에 맞춰)
  static List<Tr> dayNotes(Map<OnuwRole, int> counts) {
    bool has(OnuwRole r) => (counts[r] ?? 0) > 0;
    return [
      const Tr('셋, 둘, 하나에 모두 동시에 한 사람을 가리켜요. 가장 많이 지목된 사람이 죽어요 (같으면 모두).',
          'On three, everyone points at one player. The player with the most votes dies (all tied players die).',
          '数到三，所有人同时指向一名玩家。得票最多的人死亡（同票则全部死亡）。', '3、2、1で全員同時に1人を指さします。最も多く指された人が死にます（同数なら全員）。'),
      const Tr('아무도 두 표 이상 받지 않으면 아무도 죽지 않아요.', 'If no one gets more than one vote, no one dies.', '如果没有人得到两票以上，就没有人死亡。',
          '誰も2票以上を得なければ、誰も死にません。'),
      const Tr('늑대인간이 한 명이라도 죽으면 마을 팀 승리, 아무 늑대인간도 죽지 않으면 늑대인간 팀 승리. (늑대인간이 아무도 없으면 아무도 안 죽어야 마을 팀 승리)',
          'If at least one Werewolf dies, the village wins. If no Werewolf dies, the werewolves win. (If there are no werewolves, the village wins only if no one dies.)',
          '只要有一个狼人死亡，村庄阵营获胜；没有狼人死亡则狼人阵营获胜。（如果场上没有狼人，没人死亡时村庄获胜）',
          '人狼が1人でも死ねば村の勝ち、人狼が誰も死ななければ人狼の勝ち。（人狼がいなければ、誰も死なない時だけ村の勝ち）'),
      if (has(OnuwRole.minion))
        const Tr('하수인은 늑대인간 팀이에요. 하수인이 죽어도 늑대인간이 안 죽으면 늑대인간 팀 승리.', 'The Minion is on the werewolf team. If the Minion dies but no Werewolf does, the werewolves win.',
            '爪牙属于狼人阵营。爪牙死了但没有狼人死亡，狼人阵营获胜。', '手下は人狼チームです。手下が死んでも人狼が死ななければ人狼チームの勝ち。'),
      if (has(OnuwRole.hunter))
        const Tr('사냥꾼이 죽으면 사냥꾼이 가리킨 사람도 죽어요.', 'If the Hunter dies, the player the Hunter pointed at dies too.', '如果猎人死亡，猎人指向的玩家也会死亡。',
            '狩人が死ぬと、狩人が指さした人も死にます。'),
      if (has(OnuwRole.tanner))
        const Tr('무두장이는 자기가 죽으면 승리해요. 무두장이가 죽고 늑대인간이 안 죽으면 늑대인간 팀은 져요.', 'The Tanner wins if he dies. If the Tanner dies and no Werewolf dies, the werewolves lose.',
            '皮匠如果死亡就获胜。皮匠死了而没有狼人死亡，狼人阵营失败。', '吊人は自分が死ねば勝ちです。吊人が死んで人狼が死ななければ、人狼チームの負けです。'),
      if (has(OnuwRole.bodyguard))
        const Tr('경호원이 가리킨 사람은 죽지 않아요. 그 사람이 가장 많이 지목됐다면 그다음으로 많이 지목된 사람(두 표 이상)이 죽어요.',
            'The player the Bodyguard points at cannot die. If they had the most votes, the player with the next most votes (at least two) dies.',
            '保镖指向的玩家不会死亡。如果此人得票最多，则由得票第二多（至少两票）的人死亡。', 'ボディーガードが指さした人は死にません。その人が最多得票なら、次に多い人（2票以上）が死にます。'),
      const Tr('투표가 끝나면 모두 자기 카드를 뒤집어 확인해요. 밤사이 카드가 바뀌었을 수 있어요!', 'After the vote, everyone flips their card. Cards may have changed during the night!',
          '投票结束后，所有人翻开自己的牌。夜里牌可能已经被换过了！', '投票後、全員自分のカードを表にします。夜の間にカードが入れ替わっているかも！'),
    ];
  }
}

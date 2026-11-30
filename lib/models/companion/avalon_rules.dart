import 'package:boardpad/widgets/companion/companion_kit.dart';

/// 173차: 레지스탕스 아발론 진행자 — 인원별 규칙 + 밤 대본
/// (화면: lib/screens/companion/avalon_screen.dart, 테스트: test/companion_rules_test.dart)

enum AvalonRole { merlin, percival, assassin, morgana, mordred, oberon }

const Map<AvalonRole, Tr> avalonRoleNames = {
  AvalonRole.merlin: Tr('멀린', 'Merlin', '梅林', 'マーリン'),
  AvalonRole.percival: Tr('퍼시벌', 'Percival', '派西维尔', 'パーシヴァル'),
  AvalonRole.assassin: Tr('암살자', 'Assassin', '刺客', '暗殺者'),
  AvalonRole.morgana: Tr('모르가나', 'Morgana', '莫甘娜', 'モルガナ'),
  AvalonRole.mordred: Tr('모드레드', 'Mordred', '莫德雷德', 'モードレッド'),
  AvalonRole.oberon: Tr('오베론', 'Oberon', '奥伯伦', 'オベロン'),
};

const Map<AvalonRole, Tr> avalonRoleHints = {
  AvalonRole.merlin: Tr('악의 하수인을 알아요 (모드레드 빼고)', 'Knows the evil players (except Mordred)', '知道邪恶方（莫德雷德除外）',
      '悪の手下を知っている（モードレッド以外）'),
  AvalonRole.percival: Tr('멀린이 누구인지 알아요 (모르가나와 헷갈림)', 'Knows who Merlin is (Morgana looks the same)',
      '知道梅林是谁（会与莫甘娜混淆）', 'マーリンが誰か分かる（モルガナと見分けがつかない）'),
  AvalonRole.assassin: Tr('선이 이기면 멀린을 지목해 뒤집어요', 'If good wins, names Merlin to steal the win', '正义方获胜时，指认梅林可翻盘',
      '善が勝ったらマーリンを指名して逆転'),
  AvalonRole.morgana: Tr('퍼시벌에게 멀린처럼 보여요', 'Appears as Merlin to Percival', '在派西维尔眼中像梅林', 'パーシヴァルにはマーリンに見える'),
  AvalonRole.mordred: Tr('멀린에게 안 보여요', 'Hidden from Merlin', '梅林看不到他', 'マーリンに見えない'),
  AvalonRole.oberon: Tr('다른 악과 서로 몰라요 (멀린에겐 보임)', 'Evil players don\'t know him (Merlin sees him)',
      '与其他邪恶方互不相识（梅林能看到）', '他の悪と互いに知らない（マーリンには見える）'),
};

class AvalonRules {
  static const minPlayers = 5;
  static const maxPlayers = 10;

  static int evilCount(int players) =>
      const {5: 2, 6: 2, 7: 3, 8: 3, 9: 3, 10: 4}[players.clamp(minPlayers, maxPlayers).toInt()]!;

  static int goodCount(int players) => players.clamp(minPlayers, maxPlayers).toInt() - evilCount(players);

  /// 원정 1~5의 원정대 인원
  static List<int> questSizes(int players) {
    switch (players.clamp(minPlayers, maxPlayers).toInt()) {
      case 5:
        return const [2, 3, 2, 3, 3];
      case 6:
        return const [2, 3, 4, 3, 4];
      case 7:
        return const [2, 3, 3, 4, 4];
      default:
        return const [3, 4, 4, 5, 5];
    }
  }

  /// 원정이 실패하려면 필요한 실패 카드 수 — 7명 이상 4번째 원정만 2장
  static int failsNeeded(int players, int questIndex) => questIndex == 3 && players >= 7 ? 2 : 1;

  static bool isEvil(AvalonRole r) =>
      r == AvalonRole.assassin || r == AvalonRole.morgana || r == AvalonRole.mordred || r == AvalonRole.oberon;

  /// 고른 특수 역할이 인원에 들어가는지 (악 역할 수 ≤ 악 인원, 선 역할 수 ≤ 선 인원)
  static bool fits(int players, Set<AvalonRole> roles) =>
      roles.where(isEvil).length <= evilCount(players) && roles.where((r) => !isEvil(r)).length <= goodCount(players);

  /// 카드 나누기 안내: 선 n장(특수 역할 포함) · 악 m장
  static (int good, int evil) cardCounts(int players) => (goodCount(players), evilCount(players));

  /// 밤 대본 — 공식 대본 순서(악끼리 확인 → 멀린 → 퍼시벌)
  static List<ScriptLine> nightScript(Set<AvalonRole> roles, {int look = 5}) {
    final merlin = roles.contains(AvalonRole.merlin);
    final percival = roles.contains(AvalonRole.percival) && merlin;
    final morgana = roles.contains(AvalonRole.morgana);
    final mordred = roles.contains(AvalonRole.mordred);
    final oberon = roles.contains(AvalonRole.oberon);
    return [
      const ScriptLine(
        Tr('모두 눈을 감고, 주먹 쥔 손을 테이블 앞으로 내밀어 주세요.', 'Everyone, close your eyes and put your fist out in front of you.',
            '所有人闭上眼睛，把握拳的手伸到桌前。', '全員目を閉じて、握りこぶしをテーブルの前に出してください。'),
        pause: 3,
      ),
      ScriptLine(
        oberon
            ? const Tr('오베론을 뺀 악의 하수인들은 눈을 뜨고 서로를 확인하세요.',
                'Minions of Mordred, except Oberon, open your eyes and look at each other.', '除奥伯伦外的莫德雷德爪牙，睁开眼睛互相确认。',
                'オベロン以外のモードレッドの手下は、目を開けてお互いを確認してください。')
            : const Tr('악의 하수인들은 눈을 뜨고 서로를 확인하세요.', 'Minions of Mordred, open your eyes and look at each other.',
                '莫德雷德的爪牙，睁开眼睛互相确认。', 'モードレッドの手下は、目を開けてお互いを確認してください。'),
        pause: look,
        countdown: true,
      ),
      const ScriptLine(
        Tr('악의 하수인들은 눈을 감으세요.', 'Minions of Mordred, close your eyes.', '莫德雷德的爪牙，闭上眼睛。',
            'モードレッドの手下は目を閉じてください。'),
      ),
      if (merlin) ...[
        ScriptLine(
          mordred
              ? const Tr('모드레드를 뺀 악의 하수인들은 엄지손가락을 세워 주세요.',
                  'Minions of Mordred, except Mordred himself, raise your thumb.', '除莫德雷德本人外的爪牙，竖起大拇指。',
                  'モードレッド本人以外の手下は、親指を立ててください。')
              : const Tr('악의 하수인들은 엄지손가락을 세워 주세요.', 'Minions of Mordred, raise your thumb.', '莫德雷德的爪牙，竖起大拇指。',
                  'モードレッドの手下は、親指を立ててください。'),
          pause: 1,
        ),
        ScriptLine(
          const Tr('멀린은 눈을 뜨고 악의 하수인들을 확인하세요.', 'Merlin, open your eyes and see the agents of evil.',
              '梅林，睁开眼睛确认邪恶方。', 'マーリンは目を開けて、悪の手下を確認してください。'),
          pause: look,
          countdown: true,
        ),
        const ScriptLine(
          Tr('멀린은 눈을 감고, 악의 하수인들은 엄지손가락을 내려 주세요.', 'Merlin, close your eyes. Minions, put your thumbs down.',
              '梅林闭上眼睛，爪牙放下大拇指。', 'マーリンは目を閉じて、手下は親指を下ろしてください。'),
        ),
      ],
      if (percival) ...[
        ScriptLine(
          morgana
              ? const Tr('멀린과 모르가나는 엄지손가락을 세워 주세요.', 'Merlin and Morgana, raise your thumb.', '梅林和莫甘娜，竖起大拇指。',
                  'マーリンとモルガナは、親指を立ててください。')
              : const Tr('멀린은 엄지손가락을 세워 주세요.', 'Merlin, raise your thumb.', '梅林，竖起大拇指。', 'マーリンは親指を立ててください。'),
          pause: 1,
        ),
        ScriptLine(
          morgana
              ? const Tr('퍼시벌은 눈을 뜨고 멀린과 모르가나를 확인하세요.', 'Percival, open your eyes and see Merlin and Morgana.',
                  '派西维尔，睁开眼睛确认梅林和莫甘娜。', 'パーシヴァルは目を開けて、マーリンとモルガナを確認してください。')
              : const Tr('퍼시벌은 눈을 뜨고 멀린을 확인하세요.', 'Percival, open your eyes and see Merlin.', '派西维尔，睁开眼睛确认梅林。',
                  'パーシヴァルは目を開けて、マーリンを確認してください。'),
          pause: look,
          countdown: true,
        ),
        const ScriptLine(
          Tr('퍼시벌은 눈을 감고, 엄지손가락을 내려 주세요.', 'Percival, close your eyes. Thumbs down.', '派西维尔闭上眼睛，放下大拇指。',
              'パーシヴァルは目を閉じて、親指を下ろしてください。'),
        ),
      ],
      const ScriptLine(
        Tr('모두 손을 내리고 눈을 뜨세요. 첫 원정을 시작합니다!', 'Everyone, hands down and open your eyes. The first quest begins!',
            '所有人放下手，睁开眼睛。第一次任务开始！', '全員手を下ろして目を開けてください。最初のクエストを始めます！'),
        pause: 0,
      ),
    ];
  }
}

/// 원정 하나의 결과
class AvalonQuest {
  final bool success;
  final int fails;
  const AvalonQuest(this.success, this.fails);
}

/// 원정 기록판 상태 (되돌리기를 위해 바뀔 때마다 새 값)
class AvalonBoard {
  final int players;
  final List<AvalonQuest> quests; // 끝난 원정
  final int rejects; // 지금 원정의 거부 횟수
  const AvalonBoard(this.players, {this.quests = const [], this.rejects = 0});

  int get successes => quests.where((q) => q.success).length;
  int get failures => quests.where((q) => !q.success).length;
  int get current => quests.length; // 지금 원정 번호(0부터)
  bool get goodThree => successes >= 3;
  bool get evilThree => failures >= 3;
  bool get fiveRejects => rejects >= 5;
  bool get over => goodThree || evilThree || fiveRejects;
  int get size => AvalonRules.questSizes(players)[current.clamp(0, 4).toInt()];
  int get failsNeeded => AvalonRules.failsNeeded(players, current);

  AvalonBoard reject() => AvalonBoard(players, quests: quests, rejects: rejects + 1);

  /// 실패 카드 [fails]장으로 원정 끝
  AvalonBoard result(int fails) =>
      AvalonBoard(players, quests: [...quests, AvalonQuest(fails < failsNeeded, fails)], rejects: 0);
}

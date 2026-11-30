import 'package:boardpad/widgets/companion/companion_kit.dart';

/// 173차: 누가 치즈를 훔쳤을까? (Cheese Thief) 진행 — 밤 대본(1시~6시 깨우기 + 인원별 부하 고르기)
/// (화면: lib/screens/companion/cheese_thief_screen.dart, 테스트: test/companion_rules_test.dart)
class CheeseThiefRules {
  static const minPlayers = 4;
  static const maxPlayers = 8;

  /// 떨어진 생쥐(Fall Mouse) 카드는 6~8명에서만
  static bool fallMouseAllowed(int players) => players >= 6;

  /// 부하 수 — 4명 0, 5명 '훔치는 걸 본 생쥐 1명', 6명 1, 7·8명 2
  static int followers(int players) => players <= 4 ? 0 : (players <= 6 ? 1 : 2);

  static List<ScriptLine> nightScript(int players, {int wake = 10}) {
    final p = players.clamp(minPlayers, maxPlayers).toInt();
    final lines = <ScriptLine>[
      const ScriptLine(
        Tr('밤이 되었어요. 모두 눈을 감으세요. 몰래 보면 안 돼요!', 'Night has fallen. Everyone, close your eyes. No peeking!',
            '夜晚降临了。所有人闭上眼睛，不许偷看！', '夜になりました。全員目を閉じてください。のぞき見はダメですよ！'),
        pause: 3,
      ),
    ];
    for (var h = 1; h <= 6; h++) {
      final v = {'h': '$h'};
      lines.add(ScriptLine(
        Tr(p == 4 ? '새벽 {h}시예요. 주사위 중 하나가 {h}인 생쥐는 눈을 뜨세요.' : '새벽 {h}시예요. 주사위가 {h}인 생쥐는 눈을 뜨세요.',
                "It's {h} a.m. Mice who rolled a {h}, open your eyes.", '现在是凌晨{h}点。骰子是{h}的老鼠，睁开眼睛。',
                '午前{h}時です。サイコロが{h}のネズミは目を開けてください。')
            .fill(v),
        pause: wake,
        countdown: true,
        hint: p == 4
            ? const Tr('치즈 도둑은 치즈를 가져가 숨기세요. 잠꾸러기는 아무것도 하지 않아요.',
                'Cheese Thief: take the cheese and hide it. Sleepyheads do nothing.', '奶酪小偷：拿走奶酪藏起来。瞌睡鼠什么都不做。',
                'チーズ泥棒はチーズを取って隠してください。ねぼすけは何もしません。')
            : const Tr('치즈 도둑은 치즈를 가져가 숨기세요. 혼자 깨어 있는 잠꾸러기는 다른 생쥐 한 명의 주사위를 몰래 볼 수 있어요.',
                'Cheese Thief: take the cheese and hide it. A Sleepyhead who is awake alone may peek at one other die.',
                '奶酪小偷：拿走奶酪藏起来。独自醒着的瞌睡鼠可以偷看另一只老鼠的骰子。',
                'チーズ泥棒はチーズを取って隠してください。一人だけ起きているねぼすけは、他のネズミ1匹のサイコロをこっそり見られます。'),
      ));
      lines.add(ScriptLine(
        const Tr('{h}시 생쥐는 눈을 감으세요.', 'Mice of {h} a.m., close your eyes.', '{h}点的老鼠，闭上眼睛。', '{h}時のネズミは目を閉じてください。')
            .fill(v),
      ));
    }
    if (p >= 6) {
      lines.addAll([
        const ScriptLine(
          Tr('모든 생쥐는 눈을 감은 채로 한 손을 들어 주세요.', 'All mice, keep your eyes closed and raise one hand.', '所有老鼠闭着眼睛举起一只手。',
              '全員目を閉じたまま、片手を挙げてください。'),
        ),
        ScriptLine(
          p == 6
              ? const Tr('치즈 도둑은 눈을 뜨고, 부하로 삼을 생쥐 한 명의 손을 살짝 건드려 주세요.',
                  'Cheese Thief, open your eyes and gently touch the hand of one mouse to be your follower.', '奶酪小偷睁开眼睛，轻轻碰一下一只老鼠的手，让它成为你的手下。',
                  'チーズ泥棒は目を開けて、手下にするネズミ1匹の手にそっと触れてください。')
              : const Tr('치즈 도둑은 눈을 뜨고, 부하로 삼을 생쥐 두 명의 손을 살짝 건드려 주세요.',
                  'Cheese Thief, open your eyes and gently touch the hands of two mice to be your followers.', '奶酪小偷睁开眼睛，轻轻碰两只老鼠的手，让它们成为你的手下。',
                  'チーズ泥棒は目を開けて、手下にするネズミ2匹の手にそっと触れてください。'),
          pause: 5,
          countdown: true,
        ),
        if (p == 7)
          const ScriptLine(
            Tr('치즈 도둑은 눈을 감으세요.', 'Cheese Thief, close your eyes.', '奶酪小偷闭上眼睛。', 'チーズ泥棒は目を閉じてください。'),
          ),
        ScriptLine(
          p == 6
              ? const Tr('손을 건드려진 생쥐는 눈을 뜨고 치즈 도둑과 눈을 맞추세요.', 'The touched mouse, open your eyes and make eye contact with the Cheese Thief.',
                  '被碰到的老鼠睁开眼睛，与奶酪小偷对视。', '触れられたネズミは目を開けて、チーズ泥棒と目を合わせてください。')
              : p == 7
                  ? const Tr('손을 건드려진 생쥐 두 명은 눈을 뜨고 서로를 확인하세요.', 'The two touched mice, open your eyes and look at each other.',
                      '被碰到的两只老鼠睁开眼睛，互相确认。', '触れられた2匹のネズミは目を開けて、お互いを確認してください。')
                  : const Tr('손을 건드려진 생쥐 두 명은 눈을 뜨고, 치즈 도둑과 셋이 서로를 확인하세요.',
                      'The two touched mice, open your eyes. All three of you, look at each other.', '被碰到的两只老鼠睁开眼睛，与奶酪小偷三人互相确认。',
                      '触れられた2匹のネズミは目を開けて、チーズ泥棒と3人でお互いを確認してください。'),
          pause: 5,
          countdown: true,
        ),
        const ScriptLine(
          Tr('모두 눈을 감고 손을 내려 주세요.', 'Everyone, close your eyes and lower your hand.', '所有人闭上眼睛，放下手。', '全員目を閉じて、手を下ろしてください。'),
        ),
      ]);
    }
    lines.add(const ScriptLine(
      Tr('아침이 밝았어요! 치즈가 사라졌어요. 모두 눈을 뜨세요!', 'Morning has come! The cheese is gone. Everyone, open your eyes!',
          '天亮了！奶酪不见了。所有人睁开眼睛！', '朝になりました！チーズが消えました。全員目を開けてください！'),
      pause: 0,
    ));
    return lines;
  }

  /// 준비 화면 안내 — 인원별로 다른 규칙
  static List<Tr> setupNotes(int players, {bool fallMouse = false}) {
    final p = players.clamp(minPlayers, maxPlayers).toInt();
    final cards = (fallMouse && fallMouseAllowed(p))
        ? const Tr('역할 카드: 치즈 도둑 1장 + 떨어진 생쥐 1장 + 잠꾸러기 {n}장', 'Role cards: 1 Cheese Thief + 1 Fall Mouse + {n} Sleepyheads',
                '角色卡：奶酪小偷1张 + 摔倒鼠1张 + 瞌睡鼠{n}张', '役職カード：チーズ泥棒1枚 + 転んだネズミ1枚 + ねぼすけ{n}枚')
            .fill({'n': '${p - 2}'})
        : const Tr('역할 카드: 치즈 도둑 1장 + 잠꾸러기 {n}장', 'Role cards: 1 Cheese Thief + {n} Sleepyheads', '角色卡：奶酪小偷1张 + 瞌睡鼠{n}张',
                '役職カード：チーズ泥棒1枚 + ねぼすけ{n}枚')
            .fill({'n': '${p - 1}'});
    return [
      cards,
      if (p == 4)
        const Tr('4명: 모두 주사위 2개를 굴려요. 잠꾸러기는 둘 중 한 시간에만 깨고, 치즈 도둑은 두 시간 모두 깨요. 혼자 깨어도 몰래 보기는 없어요.',
            '4 players: everyone rolls 2 dice. Sleepyheads wake at one of the two hours; the Cheese Thief wakes at both. No peeking even when alone.',
            '4人：每人掷2颗骰子。瞌睡鼠只在其中一个时间醒来，奶酪小偷两个时间都醒来。独自醒来也不能偷看。',
            '4人：全員サイコロを2個振ります。ねぼすけは2つのうち1つの時刻だけ、チーズ泥棒は両方の時刻に起きます。一人でものぞき見はできません。'),
      if (p == 5)
        const Tr('5명: 치즈 도둑이 훔치는 걸 본 잠꾸러기는 도둑의 부하가 돼요. 여럿이 봤다면 도둑이 그 자리에서 한 명을 가리켜요.',
            '5 players: a Sleepyhead who sees the thief steal becomes a follower. If several saw it, the thief points to one.',
            '5人：看到小偷偷奶酪的瞌睡鼠成为小偷的手下。如果多只看到，小偷当场指定一只。',
            '5人：泥棒が盗むのを見たねぼすけは泥棒の手下になります。複数見ていたら、泥棒がその場で1匹を指さします。'),
      if (p == 6)
        const Tr('6명: 6시 뒤에 치즈 도둑이 부하 1명을 골라요. 부하는 도둑과 눈을 맞춰요.',
            '6 players: after 6 a.m. the thief picks 1 follower, who makes eye contact with the thief.', '6人：6点后小偷选1名手下，手下与小偷对视。',
            '6人：6時の後、泥棒が手下を1匹選びます。手下は泥棒と目を合わせます。'),
      if (p == 7)
        const Tr('7명: 6시 뒤에 치즈 도둑이 부하 2명을 골라요. 부하끼리는 알지만 도둑이 누구인지는 몰라요.',
            '7 players: after 6 a.m. the thief picks 2 followers. They know each other but not the thief.', '7人：6点后小偷选2名手下。手下互相认识，但不知道谁是小偷。',
            '7人：6時の後、泥棒が手下を2匹選びます。手下同士は知っていますが、泥棒が誰かは知りません。'),
      if (p == 8)
        const Tr('8명: 6시 뒤에 치즈 도둑이 부하 2명을 골라요. 셋이 서로를 알아요.', '8 players: after 6 a.m. the thief picks 2 followers. All three know each other.',
            '8人：6点后小偷选2名手下。三人互相认识。', '8人：6時の後、泥棒が手下を2匹選びます。3人とも互いを知っています。'),
      const Tr('낮에는 카드나 주사위를 보여 주면 안 돼요. 말로만!', 'During the day, never show your card or die. Talk only!', '白天不能出示卡牌或骰子，只能用说的！',
          '昼はカードやサイコロを見せてはいけません。言葉だけで！'),
    ];
  }

  static const voteCall = Tr('치즈 도둑은 누구일까요? 셋, 둘, 하나, 지목!', 'Who is the Cheese Thief? Three, two, one, vote!', '谁是奶酪小偷？三、二、一，指认！',
      'チーズ泥棒は誰でしょう？3、2、1、指さして！');

  static List<Tr> resultNotes({bool fallMouse = false}) => [
        const Tr('가장 많이 지목된 생쥐가 카드를 공개해요 (같으면 모두 공개).', 'The most-voted mouse reveals their card (all tied mice reveal).',
            '得票最多的老鼠公开卡牌（同票则全部公开）。', '最も多く指されたネズミがカードを公開します（同数なら全員公開）。'),
        const Tr('치즈 도둑이 나오면 잠꾸러기 모두 승리!', 'If the Cheese Thief is revealed, all Sleepyheads win!', '如果奶酪小偷被公开，所有瞌睡鼠获胜！',
            'チーズ泥棒が出たら、ねぼすけ全員の勝ち！'),
        const Tr('치즈 도둑이 안 나오면 도둑과 부하의 승리 (부하가 지목돼도).', 'If not, the thief and followers win (even if a follower was voted).',
            '如果没有，小偷和手下获胜（即使手下被指认）。', '出なければ泥棒と手下の勝ち（手下が指されても）。'),
        if (fallMouse)
          const Tr('떨어진 생쥐가 가장 많이 지목되면 떨어진 생쥐 혼자 승리!', 'If the Fall Mouse gets the most votes, the Fall Mouse alone wins!',
              '如果摔倒鼠得票最多，摔倒鼠单独获胜！', '転んだネズミが最も多く指されたら、転んだネズミの一人勝ち！'),
      ];
}

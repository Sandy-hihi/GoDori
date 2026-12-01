import 'dart:math';

import 'package:boardpad/models/companion/tr.dart';
import 'package:boardpad/models/companion/voice_lines.dart';
import 'package:boardpad/models/companion/voice_lines_social.dart';

/// 201차: 디셉션: 홍콩 살인 사건 · 인사이더 · 스컬킹 점수 규칙
/// (화면: lib/screens/companion/deception_screen.dart · insider_screen.dart · skull_king_screen.dart)

// ═══════════════════════ 디셉션: 홍콩 살인 사건 ═══════════════════════
class DeceptionRules {
  static const minPlayers = 4;
  static const maxPlayers = 12;
  static const rounds = 3;
  static const presentSeconds = 30;

  /// 공범·목격자는 6명부터 (넣을지는 고름)
  static bool extrasAllowed(int players) => players >= 6;

  /// 발표하는 사람 수 = 법의학자 빼고 모두
  static int presenters(int players) => players.clamp(minPlayers, maxPlayers).toInt() - 1;

  static List<ScriptLine> nightScript({bool accomplice = false, bool witness = false, int look = 10}) => [
        ScriptLine(DeceptionVoice.close, pause: 3),
        ScriptLine(accomplice ? DeceptionVoice.murdererAccOpen : DeceptionVoice.murdererOpen, pause: 1),
        ScriptLine(DeceptionVoice.point, pause: look, countdown: true),
        ScriptLine(accomplice ? DeceptionVoice.murdererAccClose : DeceptionVoice.murdererClose),
        if (witness) ...[
          ScriptLine(DeceptionVoice.witnessOpen, pause: 5, countdown: true),
          ScriptLine(DeceptionVoice.witnessClose),
        ],
        ScriptLine(DeceptionVoice.open, pause: 0),
      ];

  /// 역할 카드 안내
  static Tr roleCards(int players, {bool accomplice = false, bool witness = false}) {
    final p = players.clamp(minPlayers, maxPlayers).toInt();
    final extra = (accomplice ? 1 : 0) + (witness ? 1 : 0);
    final inv = p - 2 - extra;
    return Tr(
      '역할 카드: 법의학자 1 · 살인자 1${accomplice ? ' · 공범 1' : ''}${witness ? ' · 목격자 1' : ''} · 수사관 $inv',
      'Roles: 1 Forensic Scientist · 1 Murderer${accomplice ? ' · 1 Accomplice' : ''}${witness ? ' · 1 Witness' : ''} · $inv Investigators',
      '角色：法医1 · 凶手1${accomplice ? ' · 帮凶1' : ''}${witness ? ' · 目击者1' : ''} · 调查员$inv',
      '役職：法医学者1 · 殺人犯1${accomplice ? ' · 共犯者1' : ''}${witness ? ' · 目撃者1' : ''} · 捜査官$inv',
    );
  }

  static const notes = [
    Tr('모두 단서 카드 4장·수단 카드 4장·배지 1개를 앞에 펼쳐 놓아요. 법의학자는 카드를 받지 않아요.',
        'Everyone lays out 4 Clue cards, 4 Means cards and 1 Badge. The Forensic Scientist gets no cards.', '每人面前摆出4张线索牌、4张手段牌和1个徽章。法医不拿牌。',
        '全員が手がかりカード4枚・手段カード4枚・バッジ1つを前に並べます。法医学者はカードを受け取りません。'),
    Tr('법의학자는 말을 할 수 없고, 장면 타일에 총알 표시로만 힌트를 줘요.', 'The Forensic Scientist may not speak — hints are given only with bullet markers on scene tiles.',
        '法医不能说话，只能用场景板上的子弹标记给出提示。', '法医学者は話せません。シーンタイルの弾丸マーカーだけでヒントを出します。'),
    Tr('언제든 배지를 내고 \'사건 해결\'을 외쳐 단서 1장 + 수단 1장을 지목할 수 있어요. 틀리면 배지를 잃어요 (한 번뿐).',
        'Anytime, hand in your badge and call "Solve the crime" to name 1 Clue + 1 Means. Wrong guesses lose the badge (one try).',
        '任何时候都可以交出徽章喊"破案"，指出1张线索+1张手段。猜错就失去徽章（只有一次机会）。',
        'いつでもバッジを出して「事件解決」と言い、手がかり1枚＋手段1枚を指名できます。外れたらバッジを失います（1回だけ）。'),
  ];
}

// ═══════════════════════════ 인사이더 ═══════════════════════════
class InsiderRules {
  static const minPlayers = 4;
  static const maxPlayers = 8;
  static const defaultSeconds = 300;

  /// 209차: 인사이더 블랙 — 기본 시간 3분, 팔로워는 6명부터
  static const blackSeconds = 180;
  static bool followerAllowed(int players) => players >= 6;

  static List<ScriptLine> nightScript({int look = 5, bool follower = false}) => [
        ScriptLine(InsiderVoice.close, pause: 2),
        // 블랙: 마스터도 눈 감은 채 인사이더와 팔로워가 먼저 서로 확인 (팔로워는 제시어를 모름)
        if (follower) ...[
          ScriptLine(InsiderVoice.followerOpen, pause: look, countdown: true),
          ScriptLine(InsiderVoice.followerClose, pause: 1),
        ],
        ScriptLine(InsiderVoice.masterOpen, pause: look, countdown: true),
        ScriptLine(InsiderVoice.masterClose),
        ScriptLine(InsiderVoice.insiderOpen, pause: look, countdown: true),
        ScriptLine(InsiderVoice.insiderClose),
        ScriptLine(InsiderVoice.masterHide, pause: 3, countdown: true),
        ScriptLine(InsiderVoice.start, pause: 0),
      ];

  /// 토론 시간 = 질문에 쓴 시간 (최소 30초)
  static int discussionSeconds(int usedSeconds) => max(30, usedSeconds);

  static const roleNote = Tr('역할: 마스터 1 · 인사이더 1 · 나머지는 시민. 마스터는 역할을 공개하고, 인사이더는 숨겨요.',
      'Roles: 1 Master · 1 Insider · the rest are Commons. The Master is revealed; the Insider stays hidden.',
      '角色：主持人1 · 内鬼1 · 其余为平民。主持人公开身份，内鬼隐藏身份。', '役職：マスター1 · インサイダー1 · 残りは庶民。マスターは公開、インサイダーは隠します。');

  static Tr roleNoteFor({bool black = false, bool follower = false}) => !follower
      ? roleNote
      : const Tr('역할: 마스터 1 · 인사이더 1 · 팔로워 1 · 나머지는 시민. 팔로워는 제시어를 모르지만 인사이더가 누군지 알고, 인사이더 편이에요.',
          'Roles: 1 Master · 1 Insider · 1 Follower · the rest are Commons. The Follower doesn\'t know the word but knows the Insider, and is on the Insider\'s side.',
          '角色：主持人1 · 内鬼1 · 追随者1 · 其余为平民。追随者不知道题目，但知道谁是内鬼，是内鬼一方。',
          '役職：マスター1 · インサイダー1 · フォロワー1 · 残りは庶民。フォロワーはお題を知りませんが、インサイダーが誰か知っている味方です。');

  /// 블랙에서만: NG 질문 카드
  static const ngNote = Tr('NG 질문 카드를 한 장 뽑아 펼쳐 두면, 그 카드에 적힌 질문은 할 수 없어요.', 'Reveal one Off-limits Question card — that kind of question can\'t be asked.',
      '翻开一张禁止提问卡，卡上写的那类问题不能问。', 'NG質問カードを1枚表にすると、そのカードに書かれた質問はできません。');

  /// 첫 투표에서 과반이 '인사이더다'라고 했을 때
  static Tr majorityYesResult({bool black = false, bool follower = false}) => !black
      ? resultNotes[0]
      : follower
          ? const Tr('정답을 맞힌 사람이 카드를 공개해요 — 인사이더면 마스터와 시민 승리. 시민이었다면 정답자와 인사이더·팔로워가 함께 승리!',
              'The guesser reveals — if Insider, the Master and Commons win. If a Common, the guesser wins together with the Insider and Follower!',
              '答对的人公开身份——是内鬼则主持人和平民获胜。如果是平民，答对者与内鬼、追随者一起获胜！',
              '正解者がカードを公開 — インサイダーならマスターと庶民の勝ち。庶民だったら正解者とインサイダー・フォロワーが一緒に勝ち！')
          : const Tr('정답을 맞힌 사람이 카드를 공개해요 — 인사이더면 마스터와 시민 승리. 시민이었다면 정답자와 인사이더가 함께 승리!',
              'The guesser reveals — if Insider, the Master and Commons win. If a Common, the guesser wins together with the Insider!',
              '答对的人公开身份——是内鬼则主持人和平民获胜。如果是平民，答对者与内鬼一起获胜！',
              '正解者がカードを公開 — インサイダーならマスターと庶民の勝ち。庶民だったら正解者とインサイダーが一緒に勝ち！');

  /// 두 번째 투표 안내
  static Tr secondVoteResult({bool follower = false}) => !follower
      ? const Tr('모두 동시에 인사이더라고 생각하는 사람을 가리켜요(같은 표면 마스터가 정해요). 지목된 사람이 인사이더면 마스터와 시민 승리, 아니면 인사이더 승리.',
          'Everyone points at who they think is the Insider (the Master breaks ties). If it\'s the Insider, the Master and Commons win; otherwise the Insider wins.',
          '所有人同时指向自己认为的内鬼（平票由主持人决定）。被指的人是内鬼则主持人和平民获胜，否则内鬼获胜。',
          '全員同時にインサイダーだと思う人を指さします（同数ならマスターが決定）。インサイダーならマスターと庶民の勝ち、違えばインサイダーの勝ち。')
      : const Tr('모두 동시에 인사이더라고 생각하는 사람을 가리켜요(같은 표면 마스터가 정해요). 지목된 사람이 인사이더면 마스터와 시민 승리, 아니면 인사이더와 팔로워 승리.',
          'Everyone points at who they think is the Insider (the Master breaks ties). If it\'s the Insider, the Master and Commons win; otherwise the Insider and Follower win.',
          '所有人同时指向自己认为的内鬼（平票由主持人决定）。被指的人是内鬼则主持人和平民获胜，否则内鬼和追随者获胜。',
          '全員同時にインサイダーだと思う人を指さします（同数ならマスターが決定）。インサイダーならマスターと庶民の勝ち、違えばインサイダーとフォロワーの勝ち。');

  static const resultNotes = [
    Tr('첫 투표에서 과반이 \'인사이더다\'를 고르면 그 사람이 카드를 공개해요 — 맞으면 마스터와 시민 승리, 틀리면 인사이더 승리.',
        'If the majority says "Insider" in the first vote, that player reveals — if right, the Master and Commons win; if wrong, the Insider wins.',
        '第一轮投票如果过半数认为"是内鬼"，此人公开身份——猜对则主持人和平民获胜，猜错则内鬼获胜。',
        '1回目の投票で過半数が「インサイダーだ」と言えばその人が公開 — 当たりならマスターと庶民の勝ち、外れならインサイダーの勝ち。'),
    Tr('과반이 아니면 두 번째 투표로 인사이더를 지목해요. 같은 표면 마스터가 정해요.', 'Otherwise, a second vote points at the Insider. The Master breaks ties.',
        '否则进行第二轮投票指认内鬼。平票时由主持人决定。', 'そうでなければ2回目の投票でインサイダーを指さします。同数ならマスターが決めます。'),
  ];
}

// ═══════════════════════════ 스컬킹 점수 ═══════════════════════════
/// 한 라운드에서 얻은 보너스 (비드를 맞혔을 때만 점수)
class SkullKingBonus {
  final int fourteens; // 노랑·보라·초록 14 (각 +10)
  final bool black14; // 검정(졸리 로저) 14 (+20)
  final int mermaidsByPirate; // 해적으로 잡은 인어 (각 +20)
  final int piratesBySkullKing; // 스컬킹으로 잡은 해적 (각 +30)
  final bool skullKingByMermaid; // 인어로 잡은 스컬킹 (+40)
  final int loot; // 전리품으로 맺은 동맹 — 둘 다 비드를 맞히면 각 +20
  const SkullKingBonus({
    this.fourteens = 0,
    this.black14 = false,
    this.mermaidsByPirate = 0,
    this.piratesBySkullKing = 0,
    this.skullKingByMermaid = false,
    this.loot = 0,
  });

  int get points =>
      fourteens * 10 + (black14 ? 20 : 0) + mermaidsByPirate * 20 + piratesBySkullKing * 30 + (skullKingByMermaid ? 40 : 0) + loot * 20;

  bool get isEmpty => points == 0;
}

class SkullKingScore {
  static const rounds = 10;
  static const minPlayers = 2;
  static const maxPlayers = 8;

  /// 라운드 점수 — 비드 0: 맞히면 +10×라운드, 틀리면 −10×라운드 / 비드 1 이상: 맞히면 +20×트릭 + 보너스, 틀리면 −10×차이
  static int round(int roundNo, int bid, int tricks, [SkullKingBonus bonus = const SkullKingBonus()]) {
    if (bid == 0) return tricks == 0 ? 10 * roundNo + bonus.points : -10 * roundNo;
    if (bid == tricks) return 20 * tricks + bonus.points;
    return -10 * (bid - tricks).abs();
  }
}

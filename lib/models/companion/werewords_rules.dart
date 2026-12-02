import 'dart:math';

import 'package:boardpad/models/companion/tr.dart';
import 'package:boardpad/models/companion/voice_lines.dart';
import 'package:boardpad/models/companion/voice_lines_social.dart';

/// 234차: 한밤의 수수께끼 (Werewords) — 역할 · 밤 대본 · 마법의 단어
/// 규칙: 4~10명, 역할 카드 = 인원 + 1장 — 시장 1 · 예언자 1 · 늑대인간 1(7명부터 2) · 나머지 마을주민
///   (하수인·관찰자는 넣고 싶을 때 마을주민 대신). 시장 카드를 받은 사람은 공개하고, 남은 1장을 혼자 봐서 그게 시장의 비밀 역할.
///   236차: 한국어판 설명서 기준 — '시장' · '마법의 단어', 밤은 시장 → 예언자 → 늑대인간 순서. 낮 동안 시장에게 예/아니요 질문.
///   맞히면 → 늑대인간이 정체를 밝히고 함께 예언자를 지목(맞히면 늑대인간 승리)
///   못 맞히면 → 모두 1분 이야기한 뒤 늑대인간을 지목(늑대인간이 지목되면 마을 승리)
/// (화면: lib/screens/companion/werewords_screen.dart)
enum WerewordsRole { mayor, werewolf, seer, villager, minion, beholder }

const Map<WerewordsRole, Tr> werewordsRoleNames = {
  WerewordsRole.mayor: Tr('시장', 'Mayor', '市长', '村長'),
  WerewordsRole.werewolf: Tr('늑대인간', 'Werewolf', '狼人', '人狼'),
  WerewordsRole.seer: Tr('예언자', 'Seer', '预言家', '占い師'),
  WerewordsRole.villager: Tr('마을주민', 'Villager', '村民', '村人'),
  WerewordsRole.minion: Tr('하수인', 'Minion', '爪牙', '手下'),
  WerewordsRole.beholder: Tr('관찰자', 'Beholder', '旁观者', '観察者'),
};

enum WordLevel { easy, medium, hard }

const Map<WordLevel, Tr> wordLevelNames = {
  WordLevel.easy: Tr('쉬움', 'Easy', '简单', 'かんたん'),
  WordLevel.medium: Tr('보통', 'Medium', '普通', 'ふつう'),
  WordLevel.hard: Tr('어려움', 'Hard', '困难', 'むずかしい'),
};

class WerewordsRules {
  static const minPlayers = 4;
  static const maxPlayers = 10;
  static const defaultSeconds = 240; // 4분
  static const seerHuntSeconds = 15; // 맞힌 뒤 늑대인간이 예언자를 찾는 시간
  static const voteTalkMinutes = 1; // 못 맞힌 뒤 이야기 시간

  static int werewolves(int players) => players >= 7 ? 2 : 1;

  /// 역할 카드 (인원 + 1장 — 시장 카드 포함, 남는 1장이 시장의 비밀 역할)
  static Map<WerewordsRole, int> roleCards(int players, {bool minion = false, bool beholder = false}) {
    final p = players.clamp(minPlayers, maxPlayers).toInt();
    final w = werewolves(p);
    final extras = (minion ? 1 : 0) + (beholder ? 1 : 0);
    return {
      WerewordsRole.mayor: 1,
      WerewordsRole.werewolf: w,
      WerewordsRole.seer: 1,
      if (minion) WerewordsRole.minion: 1,
      if (beholder) WerewordsRole.beholder: 1,
      WerewordsRole.villager: max(0, p + 1 - 1 - w - 1 - extras), // 인원+1 − 시장 − 늑대 − 예언자 − 추가
    };
  }

  static Tr roleCardsText(int players, {bool minion = false, bool beholder = false}) {
    final c = roleCards(players, minion: minion, beholder: beholder);
    String part(String lang) => [
          for (final e in c.entries)
            if (e.value > 0) '${werewordsRoleNames[e.key]!.inLang(lang)} ${e.value}',
        ].join(' · ');
    return Tr('역할 카드: ${part('ko')}', 'Role cards: ${part('en')}', '角色牌：${part('zh')}', '役職カード：${part('ja')}');
  }

  /// 밤 대본 — 시장(단어 고르기)은 화면에서 따로 하고, 나머지는 [look]초씩
  static List<WerewordsStep> nightSteps({bool minion = false, bool beholder = false, int look = 6}) => [
        WerewordsStep(WerewordsVoice.close, pause: 2),
        WerewordsStep(WerewordsVoice.mayorOpen, pickWord: true),
        WerewordsStep(WerewordsVoice.mayorClose, pause: 2),
        WerewordsStep(WerewordsVoice.seerOpen, pause: look, showWord: true),
        WerewordsStep(WerewordsVoice.seerClose, pause: 2),
        if (beholder) ...[
          WerewordsStep(WerewordsVoice.beholderOpen, pause: look),
          WerewordsStep(WerewordsVoice.beholderClose, pause: 2),
        ],
        WerewordsStep(WerewordsVoice.wolvesOpen, pause: look, showWord: true),
        WerewordsStep(WerewordsVoice.wolvesClose, pause: 2),
        if (minion) ...[
          WerewordsStep(WerewordsVoice.minionOpen, pause: look),
          WerewordsStep(WerewordsVoice.minionClose, pause: 2),
        ],
        WerewordsStep(WerewordsVoice.start, pause: 0),
      ];

  static const mayorNote = Tr('시장 카드를 받은 사람은 시장임을 공개하고, 가운데 남은 카드 1장을 혼자 확인해요 — 그게 시장의 비밀 역할이에요. 시장이 늑대인간이면 다른 사람들이 단어를 못 맞히게, 예언자면 맞히도록 몰래 도와요.',
      'The player with the Mayor card reveals it and secretly looks at the leftover card — that is the Mayor\'s secret role. A werewolf Mayor steers players away from the word; a seer Mayor quietly helps.',
      '拿到市长牌的人公开身份，并独自查看剩下的一张牌——那就是市长的秘密身份。市长若是狼人就阻止大家猜中，若是预言家就悄悄帮忙。',
      '村長カードを受け取った人は公開し、残りの1枚をこっそり確認します — それが村長の秘密の役職です。人狼なら当てさせないように、占い師ならこっそり助けます。');

  static const tokensNote = Tr('시장은 질문마다 예 / 아니요 / 아마도 같은 토큰으로만 대답하고, 마법의 단어를 맞히면 정답 토큰을 줘요. 예·아니요 토큰을 다 쓰면 그때도 끝나요.',
      'The Mayor answers only with Yes / No / Maybe / So close / Way off tokens. The round also ends if the yes/no tokens run out.',
      '村长只能用 是 / 否 / 也许 / 很接近 / 差得远 标记回答。是/否标记用完时也结束。', '村長は「はい / いいえ / たぶん / おしい / ぜんぜん」トークンだけで答えます。はい・いいえトークンが尽きても終了です。');

  static const guessedNotes = [
    Tr('예언자를 지목했다면 → 늑대인간 승리!', 'Werewolves found the Seer → werewolves win!', '狼人找到了预言家 → 狼人获胜！', '占い師を当てた → 人狼の勝ち！'),
    Tr('예언자가 아니라면 → 마을 승리! (관찰자를 지목해도 마을 승리)', 'Not the Seer → the village wins! (Pointing at the Beholder still loses.)',
        '不是预言家 → 村庄获胜！（指到旁观者也是村庄获胜）', '占い師でなければ → 村の勝ち！（観察者を指しても村の勝ち）'),
  ];

  static const notGuessedNotes = [
    Tr('셋, 둘, 하나에 모두 늑대인간이라고 생각하는 사람을 가리켜요. 가장 많이 지목된 사람(같으면 모두)이 카드를 공개해요.',
        'On three, everyone points at who they think is a werewolf. The player(s) with the most votes reveal their cards.',
        '数到三，所有人指向自己认为的狼人。得票最多的人（同票则全部）公开身份。', '3、2、1で人狼だと思う人を指さします。最多得票の人（同数なら全員）がカードを公開します。'),
    Tr('늑대인간이 지목됐다면 → 마을 승리! 아니면 → 늑대인간 승리! (하수인이 지목돼도 늑대인간 승리)',
        'A werewolf was chosen → the village wins! Otherwise → werewolves win! (Choosing the Minion is still a werewolf win.)',
        '指到狼人 → 村庄获胜！否则 → 狼人获胜！（指到爪牙也是狼人获胜）', '人狼が選ばれた → 村の勝ち！そうでなければ → 人狼の勝ち！（手下を選んでも人狼の勝ち）'),
  ];

  /// 마법의 단어 후보 [count]개 (같은 단어 안 겹치게)
  static List<Tr> wordChoices(WordLevel level, {int count = 3, Random? random}) {
    final list = [...werewordsWords[level]!]..shuffle(random ?? Random());
    return list.take(count).toList();
  }
}

/// 밤 진행 한 줄 — [pickWord]: 시장이 단어를 고를 때까지 기다림, [showWord]: 화면에 단어를 크게 보여 줌
class WerewordsStep {
  final VoiceLine line;
  final int pause;
  final bool pickWord;
  final bool showWord;
  const WerewordsStep(this.line, {this.pause = 2, this.pickWord = false, this.showWord = false});
}

/// 마법의 단어 — 4개 언어 (외국어 손님은 그 언어 단어로)
const Map<WordLevel, List<Tr>> werewordsWords = {
  WordLevel.easy: [
    Tr('사과', 'apple', '苹果', 'りんご'),
    Tr('강아지', 'puppy', '小狗', '子犬'),
    Tr('자동차', 'car', '汽车', '車'),
    Tr('바나나', 'banana', '香蕉', 'バナナ'),
    Tr('우산', 'umbrella', '雨伞', '傘'),
    Tr('의자', 'chair', '椅子', '椅子'),
    Tr('고양이', 'cat', '猫', '猫'),
    Tr('비행기', 'airplane', '飞机', '飛行機'),
    Tr('피자', 'pizza', '披萨', 'ピザ'),
    Tr('축구공', 'soccer ball', '足球', 'サッカーボール'),
    Tr('연필', 'pencil', '铅笔', '鉛筆'),
    Tr('바다', 'sea', '大海', '海'),
    Tr('눈사람', 'snowman', '雪人', '雪だるま'),
    Tr('기차', 'train', '火车', '電車'),
    Tr('아이스크림', 'ice cream', '冰淇淋', 'アイスクリーム'),
    Tr('시계', 'clock', '钟表', '時計'),
    Tr('토끼', 'rabbit', '兔子', 'うさぎ'),
    Tr('침대', 'bed', '床', 'ベッド'),
    Tr('햄버거', 'hamburger', '汉堡', 'ハンバーガー'),
    Tr('자전거', 'bicycle', '自行车', '自転車'),
    Tr('꽃', 'flower', '花', '花'),
    Tr('냉장고', 'refrigerator', '冰箱', '冷蔵庫'),
    Tr('코끼리', 'elephant', '大象', 'ゾウ'),
    Tr('달', 'moon', '月亮', '月'),
    Tr('케이크', 'cake', '蛋糕', 'ケーキ'),
    Tr('신발', 'shoes', '鞋子', '靴'),
    Tr('텔레비전', 'television', '电视', 'テレビ'),
    Tr('사자', 'lion', '狮子', 'ライオン'),
    Tr('모자', 'hat', '帽子', '帽子'),
    Tr('나무', 'tree', '树', '木'),
  ],
  WordLevel.medium: [
    Tr('도서관', 'library', '图书馆', '図書館'),
    Tr('소방관', 'firefighter', '消防员', '消防士'),
    Tr('무지개', 'rainbow', '彩虹', '虹'),
    Tr('화산', 'volcano', '火山', '火山'),
    Tr('피아노', 'piano', '钢琴', 'ピアノ'),
    Tr('놀이공원', 'amusement park', '游乐园', '遊園地'),
    Tr('해적', 'pirate', '海盗', '海賊'),
    Tr('사막', 'desert', '沙漠', '砂漠'),
    Tr('우주선', 'spaceship', '宇宙飞船', '宇宙船'),
    Tr('공룡', 'dinosaur', '恐龙', '恐竜'),
    Tr('캠핑', 'camping', '露营', 'キャンプ'),
    Tr('마술사', 'magician', '魔术师', 'マジシャン'),
    Tr('등대', 'lighthouse', '灯塔', '灯台'),
    Tr('김치', 'kimchi', '泡菜', 'キムチ'),
    Tr('펭귄', 'penguin', '企鹅', 'ペンギン'),
    Tr('지하철', 'subway', '地铁', '地下鉄'),
    Tr('결혼식', 'wedding', '婚礼', '結婚式'),
    Tr('거미', 'spider', '蜘蛛', 'クモ'),
    Tr('나침반', 'compass', '指南针', '方位磁針'),
    Tr('병원', 'hospital', '医院', '病院'),
    Tr('로봇', 'robot', '机器人', 'ロボット'),
    Tr('폭포', 'waterfall', '瀑布', '滝'),
    Tr('편의점', 'convenience store', '便利店', 'コンビニ'),
    Tr('선글라스', 'sunglasses', '太阳镜', 'サングラス'),
    Tr('올림픽', 'Olympics', '奥运会', 'オリンピック'),
    Tr('문어', 'octopus', '章鱼', 'タコ'),
    Tr('보물', 'treasure', '宝藏', '宝物'),
    Tr('카메라', 'camera', '相机', 'カメラ'),
    Tr('성', 'castle', '城堡', '城'),
    Tr('번개', 'lightning', '闪电', '雷'),
  ],
  WordLevel.hard: [
    Tr('민주주의', 'democracy', '民主', '民主主義'),
    Tr('중력', 'gravity', '重力', '重力'),
    Tr('향수', 'perfume', '香水', '香水'),
    Tr('메아리', 'echo', '回声', 'こだま'),
    Tr('그림자', 'shadow', '影子', '影'),
    Tr('명절', 'holiday', '节日', '祝日'),
    Tr('비밀번호', 'password', '密码', 'パスワード'),
    Tr('알레르기', 'allergy', '过敏', 'アレルギー'),
    Tr('미세먼지', 'fine dust', '雾霾', 'PM2.5'),
    Tr('딸꾹질', 'hiccup', '打嗝', 'しゃっくり'),
    Tr('은하수', 'Milky Way', '银河', '天の川'),
    Tr('자석', 'magnet', '磁铁', '磁石'),
    Tr('유령', 'ghost', '幽灵', '幽霊'),
    Tr('꿈', 'dream', '梦', '夢'),
    Tr('박물관', 'museum', '博物馆', '博物館'),
    Tr('재채기', 'sneeze', '喷嚏', 'くしゃみ'),
    Tr('엘리베이터', 'elevator', '电梯', 'エレベーター'),
    Tr('계약서', 'contract', '合同', '契約書'),
    Tr('지진', 'earthquake', '地震', '地震'),
    Tr('투표', 'election', '投票', '投票'),
    Tr('백신', 'vaccine', '疫苗', 'ワクチン'),
    Tr('오로라', 'aurora', '极光', 'オーロラ'),
    Tr('거울', 'mirror', '镜子', '鏡'),
    Tr('졸업식', 'graduation', '毕业典礼', '卒業式'),
    Tr('와이파이', 'Wi-Fi', '无线网络', 'Wi-Fi'),
    Tr('블랙홀', 'black hole', '黑洞', 'ブラックホール'),
    Tr('사춘기', 'puberty', '青春期', '思春期'),
    Tr('월요병', 'Monday blues', '星期一综合症', '月曜病'),
    Tr('수수께끼', 'riddle', '谜语', 'なぞなぞ'),
    Tr('보드게임', 'board game', '桌游', 'ボードゲーム'),
  ],
};

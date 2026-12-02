import 'package:boardpad/models/companion/tr.dart';
import 'package:boardpad/models/companion/voice_lines.dart';

/// 201차: 한밤의 늑대인간(+황혼에서 새벽까지) · 디셉션: 홍콩 살인 사건 · 인사이더 진행 대사
/// (대사 하나 = 이름표 하나 = 음성 파일 하나 — voice_lines.dart allVoiceLines()에 들어감)
/// 한국어 읽을 글(say)에는 아라비아 숫자를 쓰지 않음(194차 — Vrew가 '1분'을 '한분'으로 읽는 등)

// ═══════════════════════════ 한밤의 늑대인간 ═══════════════════════════
/// 밤에 깨는 역할 · 안 깨는 역할 (공식 순서: 0 경비병 → 1 도플갱어 → 2 늑대인간(2-B 알파, 2-C 신비한 늑대인간) → 3 하수인
/// → 4 프리메이슨 → 5 예언자(5-B 견습 예언자, 5-C 심령 수사관) → 6 강도(6-B 마녀) → 7 말썽쟁이(7-B 동네 얼간이) → 8 주정뱅이
/// → 9 불면증환자(9a 도플갱어) → 10 계시자(10a) → 11 유물 관리자(11a))
enum OnuwRole {
  sentinel,
  doppelganger,
  werewolf,
  alphaWolf,
  mysticWolf,
  dreamWolf,
  minion,
  mason,
  seer,
  apprenticeSeer,
  paranormalInvestigator,
  robber,
  witch,
  troublemaker,
  villageIdiot,
  drunk,
  insomniac,
  revealer,
  curator,
  villager,
  hunter,
  tanner,
  bodyguard,
  // 234차: 한밤의 뱀파이어 (황혼 −8 카피캣 → −7 도플갱어 → −6 뱀파이어(−6-B 백작, −6-C 랜필드) → −5 병자 → −4 큐피트
  // → −3 선동가 → −2 사제 → −1 암살자(−1-B 견습 암살자) → 모두 표식 확인 → 00 연인 / 밤 5-D 저격수 · 6-C 소매치기 · 7-D 그램린)
  copycat,
  vampire,
  master,
  count,
  renfield,
  diseased,
  cupid,
  instigator,
  priest,
  assassin,
  apprenticeAssassin,
  marksman,
  pickpocket,
  gremlin,
}

const Map<OnuwRole, Tr> onuwRoleNames = {
  OnuwRole.sentinel: Tr('경비병', 'Sentinel', '哨兵', 'センチネル'),
  OnuwRole.doppelganger: Tr('도플갱어', 'Doppelgänger', '化身幽灵', 'ドッペルゲンガー'),
  OnuwRole.werewolf: Tr('늑대인간', 'Werewolf', '狼人', '人狼'),
  OnuwRole.alphaWolf: Tr('태초의 늑대인간', 'Alpha Wolf', '头狼', 'アルファウルフ'),
  OnuwRole.mysticWolf: Tr('신비한 늑대인간', 'Mystic Wolf', '神秘狼', 'ミスティックウルフ'),
  OnuwRole.dreamWolf: Tr('잠자는 늑대인간', 'Dream Wolf', '梦游狼', 'ドリームウルフ'),
  OnuwRole.minion: Tr('하수인', 'Minion', '爪牙', '手下'),
  OnuwRole.mason: Tr('프리메이슨', 'Mason', '守夜人', '共有者'),
  OnuwRole.seer: Tr('예언자', 'Seer', '预言家', '占い師'),
  OnuwRole.apprenticeSeer: Tr('견습 예언자', 'Apprentice Seer', '见习预言家', '見習い占い師'),
  OnuwRole.paranormalInvestigator: Tr('심령 수사관', 'Paranormal Investigator', '灵媒侦探', '超常現象調査員'),
  OnuwRole.robber: Tr('강도', 'Robber', '强盗', '怪盗'),
  OnuwRole.witch: Tr('마녀', 'Witch', '女巫', '魔女'),
  OnuwRole.troublemaker: Tr('말썽쟁이', 'Troublemaker', '捣蛋鬼', 'トラブルメーカー'),
  OnuwRole.villageIdiot: Tr('동네 얼간이', 'Village Idiot', '村庄白痴', '村のおばか'),
  OnuwRole.drunk: Tr('주정뱅이', 'Drunk', '酒鬼', '酔っ払い'),
  OnuwRole.insomniac: Tr('불면증환자', 'Insomniac', '失眠者', '不眠症'),
  OnuwRole.revealer: Tr('계시자', 'Revealer', '揭示者', '暴露者'),
  OnuwRole.curator: Tr('유물 관리자', 'Curator', '馆长', '学芸員'),
  OnuwRole.villager: Tr('마을주민', 'Villager', '村民', '村人'),
  OnuwRole.hunter: Tr('사냥꾼', 'Hunter', '猎人', '狩人'),
  OnuwRole.tanner: Tr('무두장이', 'Tanner', '皮匠', '吊人'),
  OnuwRole.bodyguard: Tr('호위병', 'Bodyguard', '保镖', 'ボディーガード'),
  // 234차: 한밤의 뱀파이어 (한국어판 이름은 박스 카드와 맞는지 확인 필요)
  OnuwRole.copycat: Tr('카피캣', 'Copycat', '模仿者', 'コピーキャット'),
  OnuwRole.vampire: Tr('뱀파이어', 'Vampire', '吸血鬼', 'ヴァンパイア'),
  OnuwRole.master: Tr('뱀파이어 군주', 'The Master', '主宰', 'マスター'),
  OnuwRole.count: Tr('백작', 'The Count', '伯爵', '伯爵'),
  OnuwRole.renfield: Tr('랜필드', 'Renfield', '伦菲尔德', 'レンフィールド'),
  OnuwRole.diseased: Tr('감염자', 'Diseased', '病人', '病人'),
  OnuwRole.cupid: Tr('큐피트', 'Cupid', '丘比特', 'キューピッド'),
  OnuwRole.instigator: Tr('선동가', 'Instigator', '煽动者', '扇動者'),
  OnuwRole.priest: Tr('성직자', 'Priest', '牧师', '司祭'),
  OnuwRole.assassin: Tr('암살자', 'Assassin', '刺客', '暗殺者'),
  OnuwRole.apprenticeAssassin: Tr('견습 암살자', 'Apprentice Assassin', '见习刺客', '見習い暗殺者'),
  OnuwRole.marksman: Tr('저격수', 'Marksman', '神射手', '狙撃手'),
  OnuwRole.pickpocket: Tr('소매치기', 'Pickpocket', '扒手', 'スリ'),
  OnuwRole.gremlin: Tr('그램린', 'Gremlin', '小精灵', 'グレムリン'),
};

class WerewolfVoice {
  static const _v = 'werewolf';
  static VoiceLine _l(String id, Tr t, {Tr? say}) => VoiceLine('ow.$id', t, say: say, voice: _v);

  static final closeAll = _l('close', const Tr('밤이 되었어요. 모두 눈을 감으세요.', 'Night falls. Everyone, close your eyes.', '天黑了。所有人闭上眼睛。', '夜になりました。全員目を閉じてください。'));
  static final morning = _l('morning',
      const Tr('아침이 밝았어요! 모두 눈을 뜨세요.', 'Morning has come! Everyone, wake up.', '天亮了！所有人睁开眼睛。', '朝になりました！全員目を開けてください。'));

  // 역할마다 '눈을 뜨고 …' 와 '눈을 감으세요'
  static final Map<OnuwRole, VoiceLine> open = {
    OnuwRole.sentinel: _l('sentinel', const Tr('경비병은 눈을 뜨세요. 자기 카드가 아닌 플레이어 카드 하나에 방패 토큰을 올려놓을 수 있어요.',
        'Sentinel, wake up. You may place a shield token on any player\'s card but your own.', '哨兵睁开眼睛。你可以在除自己以外任意一名玩家的牌上放一个盾牌标记。',
        'センチネルは目を開けてください。自分以外のプレイヤーのカード1枚に盾トークンを置けます。')),
    OnuwRole.doppelganger: _l('doppelganger', const Tr('도플갱어는 눈을 뜨고 다른 플레이어 카드 하나를 보세요. 이제 그 역할이 됩니다. 밤에 하는 행동이 있는 역할이면 지금 바로 하세요.',
        'Doppelgänger, wake up and look at another player\'s card. You are now that role. If it has a night action, do it now.',
        '化身幽灵睁开眼睛，查看另一名玩家的牌。你现在成为那个角色。如果该角色有夜间行动，现在就执行。',
        'ドッペルゲンガーは目を開けて、他のプレイヤーのカード1枚を見てください。あなたはその役職になります。夜の行動がある役職なら今すぐ行ってください。')),
    OnuwRole.werewolf: _l('werewolves', const Tr('늑대인간들은 눈을 뜨고 서로를 확인하세요. 늑대인간이 혼자라면 가운데 카드 한 장을 볼 수 있어요.',
        'Werewolves, wake up and look for other werewolves. If there is only one werewolf, you may look at a center card.',
        '狼人睁开眼睛互相确认。如果只有一个狼人，可以查看一张中间的牌。', '人狼は目を開けてお互いを確認してください。人狼が一人だけなら、中央のカードを1枚見られます。')),
    OnuwRole.alphaWolf: _l('alpha', const Tr('태초의 늑대인간은 눈을 뜨고, 가운데 늑대인간 카드를 다른 플레이어 카드와 바꾸세요.',
        'Alpha Wolf, wake up and exchange the center Werewolf card with any other player\'s card.', '头狼睁开眼睛，把中间的狼人牌与另一名玩家的牌交换。',
        'アルファウルフは目を開けて、中央の人狼カードを他のプレイヤーのカードと交換してください。')),
    OnuwRole.mysticWolf: _l('mystic', const Tr('신비한 늑대인간은 눈을 뜨고 다른 플레이어 카드 하나를 볼 수 있어요.', 'Mystic Wolf, wake up. You may look at another player\'s card.',
        '神秘狼睁开眼睛。你可以查看另一名玩家的牌。', 'ミスティックウルフは目を開けてください。他のプレイヤーのカードを1枚見られます。')),
    OnuwRole.minion: _l('minion', const Tr('하수인은 눈을 뜨세요. 늑대인간들은 엄지손가락을 세워 하수인에게 알려 주세요.',
        'Minion, wake up. Werewolves, stick out your thumb so the Minion can see who you are.', '爪牙睁开眼睛。狼人竖起大拇指让爪牙看到你们。',
        '手下は目を開けてください。人狼は親指を立てて手下に知らせてください。')),
    OnuwRole.mason: _l('masons',
        const Tr('프리메이슨들은 눈을 뜨고 서로를 확인하세요.', 'Masons, wake up and look for other Masons.', '守夜人睁开眼睛互相确认。', '共有者は目を開けてお互いを確認してください。')),
    OnuwRole.seer: _l('seer', const Tr('예언자는 눈을 뜨세요. 다른 플레이어 카드 한 장이나 가운데 카드 두 장을 볼 수 있어요.',
        'Seer, wake up. You may look at another player\'s card or two of the center cards.', '预言家睁开眼睛。你可以查看另一名玩家的牌，或中间的两张牌。',
        '占い師は目を開けてください。他のプレイヤーのカード1枚か、中央のカード2枚を見られます。')),
    OnuwRole.apprenticeSeer: _l('apprentice', const Tr('견습 예언자는 눈을 뜨고 가운데 카드 한 장을 볼 수 있어요.', 'Apprentice Seer, wake up. You may look at one of the center cards.',
        '见习预言家睁开眼睛。你可以查看中间的一张牌。', '見習い占い師は目を開けてください。中央のカードを1枚見られます。')),
    OnuwRole.paranormalInvestigator: _l('pi', const Tr('심령 수사관은 눈을 뜨고 다른 플레이어 카드를 두 장까지 볼 수 있어요. 늑대인간이나 무두장이를 보면 그 자리에서 멈추고 그 역할이 됩니다.',
        'Paranormal Investigator, wake up. You may look at up to two other players\' cards. If you see a Werewolf or Tanner, stop — you become that role.',
        '灵媒侦探睁开眼睛。你可以查看最多两名其他玩家的牌。如果看到狼人或皮匠，立即停止，你将成为该角色。',
        '超常現象調査員は目を開けてください。他のプレイヤーのカードを2枚まで見られます。人狼か吊人を見たらそこでやめ、その役職になります。')),
    OnuwRole.robber: _l('robber', const Tr('강도는 눈을 뜨세요. 자기 카드를 다른 플레이어 카드와 바꾼 뒤 새 카드를 확인할 수 있어요.',
        'Robber, wake up. You may exchange your card with another player\'s card, and then view your new card.', '强盗睁开眼睛。你可以把自己的牌与另一名玩家交换，然后查看新牌。',
        '怪盗は目を開けてください。自分のカードを他のプレイヤーと交換し、新しいカードを確認できます。')),
    OnuwRole.witch: _l('witch', const Tr('마녀는 눈을 뜨고 가운데 카드 한 장을 볼 수 있어요. 봤다면 그 카드를 아무 플레이어의 카드와 바꿔야 해요.',
        'Witch, wake up. You may look at one center card. If you do, you must exchange it with any player\'s card.', '女巫睁开眼睛。你可以查看中间的一张牌。如果查看了，必须把它与任意一名玩家的牌交换。',
        '魔女は目を開けてください。中央のカードを1枚見られます。見たら、そのカードを誰かのカードと交換しなければなりません。')),
    OnuwRole.troublemaker: _l('troublemaker', const Tr('말썽쟁이는 눈을 뜨고 다른 두 플레이어의 카드를 서로 바꿀 수 있어요.',
        'Troublemaker, wake up. You may exchange cards between two other players.', '捣蛋鬼睁开眼睛。你可以交换另外两名玩家的牌。',
        'トラブルメーカーは目を開けてください。他の2人のプレイヤーのカードを入れ替えられます。')),
    OnuwRole.villageIdiot: _l('idiot', const Tr('동네 얼간이는 눈을 뜨고, 자기 카드를 뺀 모든 플레이어 카드를 왼쪽이나 오른쪽으로 한 칸씩 옮길 수 있어요.',
        'Village Idiot, wake up. You may move everyone\'s card but your own to the left or to the right.', '村庄白痴睁开眼睛。你可以把除自己以外所有玩家的牌向左或向右移动一格。',
        '村のおばかは目を開けてください。自分以外の全員のカードを左か右に1つずつ動かせます。')),
    OnuwRole.drunk: _l('drunk', const Tr('주정뱅이는 눈을 뜨고 자기 카드를 가운데 카드 한 장과 바꾸세요. 바꾼 카드는 보지 마세요.',
        'Drunk, wake up and exchange your card with a card from the center. Do not look at it.', '酒鬼睁开眼睛，把自己的牌与中间的一张牌交换。不要看新牌。',
        '酔っ払いは目を開けて、自分のカードを中央のカード1枚と交換してください。見てはいけません。')),
    OnuwRole.insomniac: _l('insomniac',
        const Tr('불면증환자는 눈을 뜨고 자기 카드를 확인하세요.', 'Insomniac, wake up and look at your card.', '失眠者睁开眼睛，查看自己的牌。', '不眠症は目を開けて、自分のカードを確認してください。')),
    OnuwRole.revealer: _l('revealer', const Tr('계시자는 눈을 뜨고 다른 플레이어 카드 한 장을 뒤집을 수 있어요. 늑대인간이나 무두장이면 다시 덮으세요.',
        'Revealer, wake up. You may flip over any other player\'s card. If it is a Werewolf or Tanner, flip it face down again.',
        '揭示者睁开眼睛。你可以翻开另一名玩家的牌。如果是狼人或皮匠，就把它翻回去。', '暴露者は目を開けてください。他のプレイヤーのカードを1枚表にできます。人狼か吊人なら裏に戻してください。')),
    OnuwRole.curator: _l('curator', const Tr('유물 관리자는 눈을 뜨고, 아무 플레이어 카드 하나에 유물 토큰을 엎어서 올려놓을 수 있어요.',
        'Curator, wake up. You may place an artifact token face down on any player\'s card.', '馆长睁开眼睛。你可以把一个文物标记面朝下放在任意一名玩家的牌上。',
        '学芸員は目を開けてください。誰かのカード1枚にアーティファクトトークンを裏向きで置けます。')),
  };

  // 234차: 한밤의 뱀파이어 — 황혼(표식) 역할과 밤 역할
  static final Map<OnuwRole, VoiceLine> openVampire = {
    OnuwRole.copycat: _l('copycat', const Tr('카피캣은 눈을 뜨고 가운데 카드 한 장을 보세요. 이제 그 역할이 되어, 그 역할의 차례에 같이 깨어나요.',
        'Copycat, wake up and look at one of the center cards. You are now that role, and you wake up when that role does.',
        '模仿者睁开眼睛，查看中间的一张牌。你现在成为那个角色，轮到该角色时和它一起醒来。',
        'コピーキャットは目を開けて、中央のカードを1枚見てください。あなたはその役職になり、その役職の番に一緒に起きます。')),
    OnuwRole.vampire: _l('vampires', const Tr('뱀파이어들은 눈을 뜨고 서로를 확인하세요. 뱀파이어가 아닌 한 사람을 함께 골라, 그 사람의 표식을 뱀파이어의 표식으로 바꾸세요.',
        'Vampires, wake up and look for other vampires. Together, choose one non-vampire player and exchange their mark with the Mark of the Vampire.',
        '吸血鬼睁开眼睛互相确认。一起选择一名非吸血鬼玩家，把他的标记换成吸血鬼标记。',
        'ヴァンパイアは目を開けてお互いを確認してください。ヴァンパイアではない1人を一緒に選び、その人の印をヴァンパイアの印と交換してください。')),
    OnuwRole.count: _l('count', const Tr('백작은 눈을 뜨고, 뱀파이어가 아닌 한 사람의 표식을 공포의 표식으로 바꾸세요.',
        'The Count, wake up and exchange a non-vampire player\'s mark with the Mark of Fear.', '伯爵睁开眼睛，把一名非吸血鬼玩家的标记换成恐惧标记。',
        '伯爵は目を開けて、ヴァンパイアではない1人の印を恐怖の印と交換してください。')),
    OnuwRole.renfield: _l('renfield', const Tr('뱀파이어들은 뱀파이어의 표식을 받은 사람을 가리켜 주세요. 랜필드는 눈을 뜨고 뱀파이어를 확인한 뒤, 자기 표식을 박쥐의 표식으로 바꾸세요.',
        'Vampires, point at the player with the Mark of the Vampire. Renfield, wake up, look for the vampires, then exchange your mark with the Mark of the Bat.',
        '吸血鬼指向拿到吸血鬼标记的人。伦菲尔德睁开眼睛确认吸血鬼，然后把自己的标记换成蝙蝠标记。',
        'ヴァンパイアはヴァンパイアの印を受けた人を指さしてください。レンフィールドは目を開けてヴァンパイアを確認し、自分の印をコウモリの印と交換してください。')),
    OnuwRole.diseased: _l('diseased', const Tr('감염자는 눈을 뜨고, 옆에 앉은 사람 한 명의 표식을 질병의 표식으로 바꾸세요.',
        'Diseased, wake up and exchange the mark of a player next to you with the Mark of Disease.', '病人睁开眼睛，把旁边一名玩家的标记换成疾病标记。',
        '病人は目を開けて、隣の1人の印を病気の印と交換してください。')),
    OnuwRole.cupid: _l('cupid', const Tr('큐피트는 눈을 뜨고, 두 사람의 표식을 사랑의 표식으로 바꾸세요.', 'Cupid, wake up and exchange the marks of any two players with Marks of Love.',
        '丘比特睁开眼睛，把任意两名玩家的标记换成爱情标记。', 'キューピッドは目を開けて、2人の印を愛の印と交換してください。')),
    OnuwRole.instigator: _l('instigator', const Tr('선동가는 눈을 뜨고, 아무나 한 사람(자기 포함)의 표식을 배신의 표식으로 바꾸세요.',
        'Instigator, wake up and exchange any player\'s mark, including your own, with the Mark of the Traitor.', '煽动者睁开眼睛，把任意一名玩家（包括自己）的标记换成叛徒标记。',
        '扇動者は目を開けて、誰か1人（自分も可）の印を裏切り者の印と交換してください。')),
    OnuwRole.priest: _l('priest', const Tr('성직자는 눈을 뜨고, 자기 표식을 결백 표식으로 바꾸세요. 다른 한 사람의 표식도 결백 표식으로 바꿀 수 있어요.',
        'Priest, wake up and exchange your mark with a Mark of Clarity. You may also exchange one other player\'s mark with a Mark of Clarity.',
        '牧师睁开眼睛，把自己的标记换成清明标记。你也可以把另一名玩家的标记换成清明标记。',
        '司祭は目を開けて、自分の印を清らかな印と交換してください。他の1人の印も清らかな印と交換できます。')),
    OnuwRole.assassin: _l('assassin', const Tr('암살자는 눈을 뜨고, 한 사람의 표식을 암살의 표식으로 바꾸세요.', 'Assassin, wake up and exchange any player\'s mark with the Mark of the Assassin.',
        '刺客睁开眼睛，把一名玩家的标记换成刺客标记。', '暗殺者は目を開けて、誰か1人の印を暗殺者の印と交換してください。')),
    OnuwRole.apprenticeAssassin: _l('apprentice_assassin', const Tr('암살자는 엄지손가락을 세워 주세요. 견습 암살자는 눈을 뜨고 암살자를 확인하세요. 암살자가 없다면 한 사람의 표식을 암살의 표식으로 바꾸세요.',
        'Assassin, stick out your thumb. Apprentice Assassin, wake up and look for the Assassin. If there is none, exchange any player\'s mark with the Mark of the Assassin.',
        '刺客竖起大拇指。见习刺客睁开眼睛确认刺客。如果没有刺客，就把一名玩家的标记换成刺客标记。',
        '暗殺者は親指を立ててください。見習い暗殺者は目を開けて暗殺者を確認してください。暗殺者がいなければ、誰か1人の印を暗殺者の印と交換してください。')),
    OnuwRole.marksman: _l('marksman', const Tr('저격수는 눈을 뜨고, 한 사람의 표식과 다른 한 사람의 카드를 볼 수 있어요.', 'Marksman, wake up. You may look at one player\'s mark and another player\'s card.',
        '神射手睁开眼睛。你可以查看一名玩家的标记和另一名玩家的牌。', '狙撃手は目を開けてください。1人の印と、別の1人のカードを見られます。')),
    OnuwRole.pickpocket: _l('pickpocket', const Tr('소매치기는 눈을 뜨고, 자기 표식을 다른 한 사람의 표식과 바꾼 뒤 새 표식을 확인할 수 있어요.',
        'Pickpocket, wake up. You may exchange your mark with another player\'s mark, and then look at your new mark.', '扒手睁开眼睛。你可以把自己的标记与另一名玩家交换，然后查看新标记。',
        'スリは目を開けてください。自分の印を他の1人と交換し、新しい印を確認できます。')),
    OnuwRole.gremlin: _l('gremlin', const Tr('그램린은 눈을 뜨고, 두 사람의 표식이나 카드를 서로 바꿀 수 있어요.', 'Gremlin, wake up. You may exchange the marks or the cards of any two players.',
        '小精灵睁开眼睛。你可以交换任意两名玩家的标记或牌。', 'グレムリンは目を開けてください。2人の印かカードを入れ替えられます。')),
  };

  /// 눈 감기 — 하수인·랜필드·견습 암살자는 엄지·손가락 내리기를 같이 말해서 따로
  static final Map<OnuwRole, VoiceLine> close = {
    for (final m in [open, openVampire])
      for (final r in m.keys)
        if (r != OnuwRole.minion && r != OnuwRole.renfield && r != OnuwRole.apprenticeAssassin)
          r: _l('${m[r]!.id.substring(3)}_close', _closeOf(r)),
  };

  static bool _plural(OnuwRole r) => r == OnuwRole.werewolf || r == OnuwRole.mason || r == OnuwRole.vampire;

  static Tr _closeOf(OnuwRole r) {
    final n = onuwRoleNames[r]!;
    final ko = _plural(r) ? '${n.ko}들은' : '${n.ko}${_eunNeun(n.ko)}';
    return Tr('$ko 눈을 감으세요.', '${n.en}${_plural(r) ? 's' : ''}, close your eyes.', '${n.zh}闭上眼睛。', '${n.ja}は目を閉じてください。');
  }

  static final renfieldClose = _l('renfield_close', const Tr('뱀파이어들은 손을 내리고, 랜필드는 눈을 감으세요.', 'Vampires, put your hands down. Renfield, close your eyes.',
      '吸血鬼放下手，伦菲尔德闭上眼睛。', 'ヴァンパイアは手を下ろし、レンフィールドは目を閉じてください。'));
  static final apprenticeAssassinClose = _l('apprentice_assassin_close', const Tr('암살자는 엄지손가락을 내리고, 견습 암살자는 눈을 감으세요.',
      'Assassin, put your thumb away. Apprentice Assassin, close your eyes.', '刺客放下大拇指，见习刺客闭上眼睛。', '暗殺者は親指を下ろし、見習い暗殺者は目を閉じてください。'));
  static final marksLook = _l('marks', const Tr('모두 눈을 뜨고, 자기 표식을 몰래 확인하세요.', 'Everyone, wake up and secretly look at your mark.',
      '所有人睁开眼睛，偷偷查看自己的标记。', '全員目を開けて、自分の印をこっそり確認してください。'));
  static final marksClose = _l('marks_close', const Tr('모두 눈을 감으세요.', 'Everyone, close your eyes.', '所有人闭上眼睛。', '全員目を閉じてください。'));
  static final loversOpen = _l('lovers', const Tr('사랑의 표식을 받은 사람은 눈을 뜨고 서로를 확인하세요.', 'Everyone with a Mark of Love, wake up and look for each other.',
      '拿到爱情标记的人睁开眼睛互相确认。', '愛の印を受けた人は目を開けてお互いを確認してください。'));
  static final loversClose = _l('lovers_close', const Tr('연인들은 눈을 감으세요.', 'Lovers, close your eyes.', '恋人们闭上眼睛。', '恋人たちは目を閉じてください。'));

  /// 도플갱어가 그 역할을 봤다면 그 역할 바로 다음에 같은 행동 (뱀파이어를 봤다면 뱀파이어와 같이 깨므로 없음)
  static final Map<OnuwRole, VoiceLine> doppelAs = {
    for (final r in const [
      OnuwRole.count, OnuwRole.renfield, OnuwRole.diseased, OnuwRole.cupid, OnuwRole.instigator, OnuwRole.priest, OnuwRole.assassin,
      OnuwRole.apprenticeAssassin, OnuwRole.marksman, OnuwRole.pickpocket, OnuwRole.gremlin,
    ])
      r: _l('doppel_${openVampire[r]!.id.substring(3)}', _doppelAsText(r)),
  };

  static Tr _doppelAsText(OnuwRole r) {
    final n = onuwRoleNames[r]!;
    return Tr('도플갱어, ${n.ko} 카드를 봤다면 눈을 뜨고 ${n.ko}의 행동을 하세요.', 'Doppelgänger, if you viewed the ${n.en} card, wake up and do the ${n.en}\'s action.',
        '化身幽灵，如果你看到的是${n.zh}，睁开眼睛执行${n.zh}的行动。', 'ドッペルゲンガー、${n.ja}のカードを見たなら目を開けて${n.ja}の行動をしてください。');
  }

  // 잠자는 늑대인간 · 하수인과 함께
  static final dreamWolvesOpen = _l('werewolves_dream', const Tr(
      '잠자는 늑대인간을 뺀 늑대인간들은 눈을 뜨고 서로를 확인하세요. 잠자는 늑대인간은 엄지손가락을 세워 주세요.',
      'Werewolves, except the Dream Wolf, wake up and look for other werewolves. Dream Wolf, stick out your thumb.',
      '除梦游狼外的狼人睁开眼睛互相确认。梦游狼竖起大拇指。', 'ドリームウルフ以外の人狼は目を開けてお互いを確認してください。ドリームウルフは親指を立ててください。'));
  static final dreamWolvesClose = _l('werewolves_dream_close', const Tr('잠자는 늑대인간은 엄지손가락을 내리고, 늑대인간들은 눈을 감으세요.',
      'Dream Wolf, put your thumb away. Werewolves, close your eyes.', '梦游狼放下大拇指，狼人闭上眼睛。', 'ドリームウルフは親指を下ろし、人狼は目を閉じてください。'));
  static final minionClose = _l('minion_close', const Tr('늑대인간들은 엄지손가락을 내리고, 하수인은 눈을 감으세요.',
      'Werewolves, put your thumbs away. Minion, close your eyes.', '狼人放下大拇指，爪牙闭上眼睛。', '人狼は親指を下ろし、手下は目を閉じてください。'));

  // 도플갱어가 나중에 따로 깨는 역할
  static final doppelMinion = _l('doppel_minion', const Tr('도플갱어, 하수인 카드를 봤다면 눈을 뜨세요. 늑대인간들은 엄지손가락을 세워 주세요.',
      'Doppelgänger, if you viewed the Minion card, wake up. Werewolves, stick out your thumb.', '化身幽灵，如果你看到的是爪牙，睁开眼睛。狼人竖起大拇指。',
      'ドッペルゲンガー、手下のカードを見たなら目を開けてください。人狼は親指を立ててください。'));
  static final doppelMinionClose = _l('doppel_minion_close', const Tr('늑대인간들은 엄지손가락을 내리고, 도플갱어는 눈을 감으세요.',
      'Werewolves, put your thumbs away. Doppelgänger, close your eyes.', '狼人放下大拇指，化身幽灵闭上眼睛。', '人狼は親指を下ろし、ドッペルゲンガーは目を閉じてください。'));
  static final doppelInsomniac = _l('doppel_insomniac', const Tr('도플갱어, 불면증환자 카드를 봤다면 눈을 뜨고 자기 카드를 확인하세요.',
      'Doppelgänger, if you viewed the Insomniac card, wake up and look at your card.', '化身幽灵，如果你看到的是失眠者，睁开眼睛查看自己的牌。',
      'ドッペルゲンガー、不眠症のカードを見たなら目を開けて自分のカードを確認してください。'));
  static final doppelRevealer = _l('doppel_revealer', const Tr('도플갱어, 계시자 카드를 봤다면 눈을 뜨고 다른 플레이어 카드 한 장을 뒤집을 수 있어요.',
      'Doppelgänger, if you viewed the Revealer card, wake up. You may flip over another player\'s card.', '化身幽灵，如果你看到的是揭示者，睁开眼睛，你可以翻开另一名玩家的牌。',
      'ドッペルゲンガー、暴露者のカードを見たなら目を開けてください。他のプレイヤーのカードを1枚表にできます。'));
  static final doppelCurator = _l('doppel_curator', const Tr('도플갱어, 유물 관리자 카드를 봤다면 눈을 뜨고 토큰이 없는 카드 하나에 유물 토큰을 올려놓을 수 있어요.',
      'Doppelgänger, if you viewed the Curator card, wake up. You may place an artifact token on a card without one.',
      '化身幽灵，如果你看到的是馆长，睁开眼睛，你可以在一张没有标记的牌上放一个文物标记。', 'ドッペルゲンガー、学芸員のカードを見たなら目を開けて、トークンのないカードにアーティファクトトークンを置けます。'));

  // 낮
  static final dayStart = _l('day', const Tr('누가 늑대인간일까요? 이야기를 시작하세요!', 'Who are the werewolves? Start talking!', '谁是狼人？开始讨论吧！', '人狼は誰でしょう？話し合いを始めてください！'));
  static final oneMinute = _l('one_minute', const Tr('1분 남았어요!', 'One minute left!', '还剩1分钟！', '残り1分！'), say: const Tr('일 분 남았어요!', 'One minute left!', '还剩一分钟！', '残り一分！'));
  static final three = _l('n3', const Tr('셋', 'Three', '三', '3'), say: const Tr('셋!', 'Three!', '三！', 'さん！'));
  static final two = _l('n2', const Tr('둘', 'Two', '二', '2'), say: const Tr('둘!', 'Two!', '二！', 'に！'));
  static final one = _l('n1', const Tr('하나', 'One', '一', '1'), say: const Tr('하나!', 'One!', '一！', 'いち！'));
  static final vote = _l('vote', const Tr('투표!', 'Vote!', '投票！', '投票！'));

  static List<VoiceLine> get all => [
        closeAll, morning,
        for (final r in open.keys) ...[open[r]!, if (close[r] != null) close[r]!],
        for (final r in openVampire.keys) ...[openVampire[r]!, if (close[r] != null) close[r]!],
        renfieldClose, apprenticeAssassinClose, marksLook, marksClose, loversOpen, loversClose, ...doppelAs.values,
        dreamWolvesOpen, dreamWolvesClose, minionClose, doppelMinion, doppelMinionClose, doppelInsomniac, doppelRevealer,
        doppelCurator, dayStart, oneMinute, three, two, one, vote,
      ];
}

/// 한국어 받침이 있으면 '은', 없으면 '는'
String _eunNeun(String word) {
  if (word.isEmpty) return '는';
  final c = word.runes.last;
  if (c < 0xAC00 || c > 0xD7A3) return '는';
  return (c - 0xAC00) % 28 == 0 ? '는' : '은';
}

// ═══════════════════════ 디셉션: 홍콩 살인 사건 ═══════════════════════
class DeceptionVoice {
  static const _v = 'deception';
  static VoiceLine _l(String id, Tr t, {Tr? say}) => VoiceLine('dc.$id', t, say: say, voice: _v);

  static final close = _l('close', const Tr('모두 눈을 감으세요. 사건이 일어날 시간입니다.', 'Everyone, close your eyes. The crime is about to happen.',
      '所有人闭上眼睛。案件即将发生。', '全員目を閉じてください。事件が起きる時間です。'));
  static final murdererOpen = _l('murderer_open', const Tr('살인자는 눈을 뜨세요.', 'Murderer, open your eyes.', '凶手睁开眼睛。', '殺人犯は目を開けてください。'));
  static final murdererAccOpen = _l('murderer_acc_open', const Tr('살인자와 공범은 눈을 뜨세요.', 'Murderer and Accomplice, open your eyes.', '凶手和帮凶睁开眼睛。',
      '殺人犯と共犯者は目を開けてください。'));
  static final point = _l('point', const Tr('살인자는 자기 앞의 단서 카드 한 장과 수단 카드 한 장을 손가락으로 가리켜 법의학자에게 알려 주세요.',
      'Murderer, point to one Clue card and one Means card in front of you so the Forensic Scientist can see.',
      '凶手用手指指出自己面前的一张线索牌和一张手段牌，让法医看到。', '殺人犯は自分の前の手がかりカード1枚と手段カード1枚を指さして、法医学者に知らせてください。'));
  static final murdererClose = _l('murderer_close', const Tr('살인자는 눈을 감으세요.', 'Murderer, close your eyes.', '凶手闭上眼睛。', '殺人犯は目を閉じてください。'));
  static final murdererAccClose = _l('murderer_acc_close', const Tr('살인자와 공범은 눈을 감으세요.', 'Murderer and Accomplice, close your eyes.', '凶手和帮凶闭上眼睛。',
      '殺人犯と共犯者は目を閉じてください。'));
  static final witnessOpen = _l('witness_open', const Tr('살인자와 공범은 엄지손가락을 세워 주세요. 목격자는 눈을 뜨고 확인하세요.',
      'Murderer and Accomplice, stick out your thumbs. Witness, open your eyes and see them.', '凶手和帮凶竖起大拇指。目击者睁开眼睛确认。',
      '殺人犯と共犯者は親指を立ててください。目撃者は目を開けて確認してください。'));
  static final witnessClose = _l('witness_close', const Tr('목격자는 눈을 감고, 살인자와 공범은 엄지손가락을 내려 주세요.',
      'Witness, close your eyes. Murderer and Accomplice, put your thumbs down.', '目击者闭上眼睛，凶手和帮凶放下大拇指。', '目撃者は目を閉じ、殺人犯と共犯者は親指を下ろしてください。'));
  static final open = _l('open', const Tr('모두 눈을 뜨세요. 수사를 시작합니다!', 'Everyone, open your eyes. The investigation begins!', '所有人睁开眼睛。调查开始！',
      '全員目を開けてください。捜査を始めます！'));

  static final round1 = _l('round1', const Tr('첫 번째 라운드! 법의학자는 장면 타일마다 총알 표시를 하나씩 올려 주세요.',
      'Round one! Forensic Scientist, place a bullet marker on each scene tile.', '第一轮！法医在每块场景板上各放一个子弹标记。', '第1ラウンド！法医学者はシーンタイルに弾丸マーカーを1つずつ置いてください。'),
      say: const Tr('첫 번째 라운드! 법의학자는 장면 타일마다 총알 표시를 하나씩 올려 주세요.', 'Round one! Forensic Scientist, place a bullet marker on each scene tile.',
          '第一轮！法医在每块场景板上各放一个子弹标记。', '第一ラウンド！法医学者はシーンタイルに弾丸マーカーを一つずつ置いてください。'));
  static final round2 = _l('round2', const Tr('두 번째 라운드! 법의학자는 새 장면 타일 하나로 한 장을 바꾸고 총알 표시를 올려 주세요.',
      'Round two! Forensic Scientist, replace one scene tile with a new one and place a bullet marker.', '第二轮！法医用一块新的场景板替换一块，并放上子弹标记。',
      '第2ラウンド！法医学者は新しいシーンタイルで1枚入れ替え、弾丸マーカーを置いてください。'),
      say: const Tr('두 번째 라운드! 법의학자는 새 장면 타일 하나로 한 장을 바꾸고 총알 표시를 올려 주세요.',
          'Round two! Forensic Scientist, replace one scene tile with a new one and place a bullet marker.', '第二轮！法医用一块新的场景板替换一块，并放上子弹标记。',
          '第二ラウンド！法医学者は新しいシーンタイルで一枚入れ替え、弾丸マーカーを置いてください。'));
  static final round3 = _l('round3', const Tr('마지막 세 번째 라운드! 법의학자는 장면 타일 한 장을 더 바꿔 주세요.',
      'Final round three! Forensic Scientist, replace one more scene tile.', '最后的第三轮！法医再替换一块场景板。', '最終第3ラウンド！法医学者はシーンタイルをもう1枚入れ替えてください。'),
      say: const Tr('마지막 세 번째 라운드! 법의학자는 장면 타일 한 장을 더 바꿔 주세요.', 'Final round three! Forensic Scientist, replace one more scene tile.',
          '最后的第三轮！法医再替换一块场景板。', '最終第三ラウンド！法医学者はシーンタイルをもう一枚入れ替えてください。'));
  static final present = _l('present', const Tr('발표를 시작합니다. 한 사람당 30초예요.', 'Presentations begin. Thirty seconds each.', '开始发言。每人三十秒。',
      '発表を始めます。一人三十秒です。'), say: const Tr('발표를 시작합니다. 한 사람당 삼십 초예요.', 'Presentations begin. Thirty seconds each.', '开始发言。每人三十秒。',
      '発表を始めます。一人三十秒です。'));
  static final next = _l('next', const Tr('다음 사람!', 'Next!', '下一位！', '次の人！'));
  static final lastRoundOver = _l('last_over', const Tr('세 번째 라운드가 끝났어요. 아무도 사건을 해결하지 못하면 살인자의 승리입니다!',
      'Round three is over. If no one solves the crime, the Murderer wins!', '第三轮结束了。如果没有人破案，凶手获胜！', '第3ラウンドが終わりました。誰も事件を解決できなければ殺人犯の勝利です！'),
      say: const Tr('세 번째 라운드가 끝났어요. 아무도 사건을 해결하지 못하면 살인자의 승리입니다!', 'Round three is over. If no one solves the crime, the Murderer wins!',
          '第三轮结束了。如果没有人破案，凶手获胜！', '第三ラウンドが終わりました。誰も事件を解決できなければ殺人犯の勝利です！'));
  static final solvedWitness = _l('solved_witness', const Tr('사건 해결! 하지만 살인자와 공범은 목격자를 찾아 한 번 지목할 수 있어요.',
      'Case solved! But the Murderer and Accomplice get one guess at the Witness.', '破案了！但凶手和帮凶可以指认一次目击者。', '事件解決！しかし殺人犯と共犯者は目撃者を一度だけ指名できます。'));
  static final solved = _l('solved', const Tr('사건 해결! 수사관들의 승리입니다!', 'Case solved! The investigators win!', '破案了！调查员获胜！', '事件解決！捜査官の勝利です！'));
  static final murdererWins = _l('murderer_wins', const Tr('살인자가 빠져나갔어요. 살인자의 승리입니다!', 'The Murderer got away. The Murderer wins!', '凶手逃脱了。凶手获胜！',
      '殺人犯は逃げ切りました。殺人犯の勝利です！'));

  static List<VoiceLine> get all => [
        close, murdererOpen, murdererAccOpen, point, murdererClose, murdererAccClose, witnessOpen, witnessClose, open,
        round1, round2, round3, present, next, lastRoundOver, solvedWitness, solved, murdererWins,
      ];
}

// ═══════════════════════════ 인사이더 ═══════════════════════════
class InsiderVoice {
  static const _v = 'insider';
  static VoiceLine _l(String id, Tr t, {Tr? say}) => VoiceLine('in.$id', t, say: say, voice: _v);

  static final close = _l('close', const Tr('모두 눈을 감으세요.', 'Everyone, close your eyes.', '所有人闭上眼睛。', '全員目を閉じてください。'));
  // 209차: 인사이더 블랙 — 팔로워(6명+)는 제시어를 모르지만 인사이더를 알아요
  static final followerOpen = _l('follower_open', const Tr('인사이더와 팔로워는 눈을 뜨고 서로를 확인하세요.', 'Insider and Follower, open your eyes and find each other.',
      '内鬼和追随者睁开眼睛，互相确认。', 'インサイダーとフォロワーは目を開けて、お互いを確認してください。'));
  static final followerClose = _l('follower_close', const Tr('인사이더와 팔로워는 눈을 감으세요.', 'Insider and Follower, close your eyes.', '内鬼和追随者闭上眼睛。',
      'インサイダーとフォロワーは目を閉じてください。'));
  static final masterOpen = _l('master_open', const Tr('마스터는 눈을 뜨고 제시어를 확인하세요.', 'Master, open your eyes and check the secret word.',
      '主持人睁开眼睛，确认题目。', 'マスターは目を開けて、お題を確認してください。'));
  static final masterClose = _l('master_close', const Tr('마스터는 제시어가 보이게 카드를 내려놓고 눈을 감으세요.',
      'Master, leave the word card face up and close your eyes.', '主持人把题目牌正面朝上放下，然后闭上眼睛。', 'マスターはお題が見えるようにカードを置き、目を閉じてください。'));
  static final insiderOpen = _l('insider_open', const Tr('인사이더는 눈을 뜨고 제시어를 확인하세요.', 'Insider, open your eyes and check the secret word.',
      '内鬼睁开眼睛，确认题目。', 'インサイダーは目を開けて、お題を確認してください。'));
  static final insiderClose = _l('insider_close', const Tr('인사이더는 눈을 감으세요.', 'Insider, close your eyes.', '内鬼闭上眼睛。', 'インサイダーは目を閉じてください。'));
  static final masterHide = _l('master_hide', const Tr('마스터는 눈을 뜨고 카드를 다시 덮어 주세요.', 'Master, open your eyes and cover the card again.',
      '主持人睁开眼睛，把牌盖回去。', 'マスターは目を開けて、カードを伏せてください。'));
  static final start = _l('start', const Tr('모두 눈을 뜨세요. 마스터에게 질문해서 제시어를 맞혀 보세요. 마스터는 예, 아니요, 모르겠어요로만 대답해요.',
      'Everyone, open your eyes. Ask the Master questions to find the word. The Master can only answer yes, no, or I don\'t know.',
      '所有人睁开眼睛。向主持人提问来猜出题目。主持人只能回答是、不是或不知道。', '全員目を開けてください。マスターに質問してお題を当ててください。マスターは「はい」「いいえ」「わかりません」だけで答えます。'));
  static final oneMinute = _l('one_minute', const Tr('1분 남았어요!', 'One minute left!', '还剩1分钟！', '残り1分！'), say: const Tr('일 분 남았어요!', 'One minute left!', '还剩一分钟！', '残り一分！'));
  static final timeout = _l('timeout', const Tr('시간 끝! 제시어를 맞히지 못해서 모두 패배입니다.', 'Time\'s up! Nobody found the word — everyone loses.',
      '时间到！没有猜出题目，所有人都输了。', '時間切れ！お題を当てられなかったので全員の負けです。'));
  static final correct = _l('correct', const Tr('정답! 이제 누가 인사이더인지 토론하세요. 질문에 쓴 시간만큼 토론할 수 있어요.',
      'Correct! Now discuss who the Insider is. You have as much time as the questions took.', '答对了！现在讨论谁是内鬼。讨论时间与提问用掉的时间相同。',
      '正解！では誰がインサイダーか話し合ってください。質問に使った時間だけ話し合えます。'));
  static final vote1 = _l('vote1', const Tr('정답을 맞힌 사람이 인사이더일까요? 셋, 둘, 하나, 투표!', 'Is the player who guessed the word the Insider? Three, two, one, vote!',
      '猜中题目的人是内鬼吗？三、二、一，投票！', '正解した人はインサイダーでしょうか？3、2、1、投票！'),
      say: const Tr('정답을 맞힌 사람이 인사이더일까요? 셋, 둘, 하나, 투표!', 'Is the player who guessed the word the Insider? Three, two, one, vote!',
          '猜中题目的人是内鬼吗？三、二、一，投票！', '正解した人はインサイダーでしょうか？さん、に、いち、投票！'));
  static final vote2 = _l('vote2', const Tr('그럼 인사이더는 누구일까요? 셋, 둘, 하나, 지목!', 'Then who is the Insider? Three, two, one, point!',
      '那么谁是内鬼？三、二、一，指认！', 'では、インサイダーは誰でしょう？3、2、1、指さして！'),
      say: const Tr('그럼 인사이더는 누구일까요? 셋, 둘, 하나, 지목!', 'Then who is the Insider? Three, two, one, point!', '那么谁是内鬼？三、二、一，指认！',
          'では、インサイダーは誰でしょう？さん、に、いち、指さして！'));

  static List<VoiceLine> get all => [close, followerOpen, followerClose, masterOpen, masterClose, insiderOpen, insiderClose, masterHide, start, oneMinute, timeout, correct, vote1, vote2];
}

// ═══════════════════════════ 한밤의 수수께끼 (Werewords) ═══════════════════════════
/// 234차: 시장이 패드에서 마법의 단어를 고르고, 늑대인간·예언자가 차례로 화면에서 단어를 봄
class WerewordsVoice {
  static const _v = 'werewords';
  static VoiceLine _l(String id, Tr t, {Tr? say}) => VoiceLine('wr.$id', t, say: say, voice: _v);

  static final close = _l('close', const Tr('모두 눈을 감으세요.', 'Everyone, close your eyes.', '所有人闭上眼睛。', '全員目を閉じてください。'));
  static final mayorOpen = _l('mayor_open', const Tr('시장은 눈을 뜨고, 화면에서 마법의 단어 하나를 고르세요.', 'Mayor, open your eyes and choose a secret word on the screen.',
      '村长睁开眼睛，在屏幕上选择一个秘密词语。', '村長は目を開けて、画面で秘密の言葉を1つ選んでください。'));
  static final mayorClose = _l('mayor_close', const Tr('시장은 눈을 감으세요.', 'Mayor, close your eyes.', '村长闭上眼睛。', '村長は目を閉じてください。'));
  static final wolvesOpen = _l('wolves_open', const Tr('늑대인간은 눈을 뜨고, 화면의 마법의 단어를 확인하세요.', 'Werewolves, open your eyes and look at the secret word on the screen.',
      '狼人睁开眼睛，查看屏幕上的秘密词语。', '人狼は目を開けて、画面の秘密の言葉を確認してください。'));
  static final wolvesClose = _l('wolves_close', const Tr('늑대인간은 눈을 감으세요.', 'Werewolves, close your eyes.', '狼人闭上眼睛。', '人狼は目を閉じてください。'));
  static final minionOpen = _l('minion_open', const Tr('하수인은 눈을 뜨세요. 늑대인간은 엄지손가락을 세워 주세요.', 'Minion, open your eyes. Werewolves, stick out your thumbs.',
      '爪牙睁开眼睛。狼人竖起大拇指。', '手下は目を開けてください。人狼は親指を立ててください。'));
  static final minionClose = _l('minion_close', const Tr('늑대인간은 엄지손가락을 내리고, 하수인은 눈을 감으세요.', 'Werewolves, put your thumbs away. Minion, close your eyes.',
      '狼人放下大拇指，爪牙闭上眼睛。', '人狼は親指を下ろし、手下は目を閉じてください。'));
  static final seerOpen = _l('seer_open', const Tr('예언자는 눈을 뜨고, 화면의 마법의 단어를 확인하세요.', 'Seer, open your eyes and look at the secret word on the screen.',
      '预言家睁开眼睛，查看屏幕上的秘密词语。', '占い師は目を開けて、画面の秘密の言葉を確認してください。'));
  static final seerClose = _l('seer_close', const Tr('예언자는 눈을 감으세요.', 'Seer, close your eyes.', '预言家闭上眼睛。', '占い師は目を閉じてください。'));
  static final beholderOpen = _l('beholder_open', const Tr('관찰자는 눈을 뜨세요. 예언자는 엄지손가락을 세워 주세요.', 'Beholder, open your eyes. Seer, stick out your thumb.',
      '旁观者睁开眼睛。预言家竖起大拇指。', '観察者は目を開けてください。占い師は親指を立ててください。'));
  static final beholderClose = _l('beholder_close', const Tr('예언자는 엄지손가락을 내리고, 관찰자는 눈을 감으세요.', 'Seer, put your thumb away. Beholder, close your eyes.',
      '预言家放下大拇指，旁观者闭上眼睛。', '占い師は親指を下ろし、観察者は目を閉じてください。'));
  static final start = _l('start', const Tr('모두 눈을 뜨세요. 시장에게 예, 아니요로 답할 수 있는 질문을 해서 마법의 단어를 맞혀 보세요!',
      'Everyone, open your eyes. Ask the Mayor yes-or-no questions and find the secret word!', '所有人睁开眼睛。向村长提出能用是或否回答的问题，猜出秘密词语！',
      '全員目を開けてください。村長に「はい」「いいえ」で答えられる質問をして、秘密の言葉を当ててください！'));
  static final oneMinute = _l('one_minute', const Tr('1분 남았어요!', 'One minute left!', '还剩1分钟！', '残り1分！'), say: const Tr('일 분 남았어요!', 'One minute left!', '还剩一分钟！', '残り一分！'));
  static final correct = _l('correct', const Tr('정답! 늑대인간은 정체를 밝히고, 함께 의논해서 예언자를 찾아 지목하세요.',
      'Correct! Werewolves, reveal yourselves and work together to point at the Seer.', '答对了！狼人亮明身份，一起商量指认预言家。',
      '正解！人狼は正体を明かし、相談して占い師を指さしてください。'));
  static final timeout = _l('timeout', const Tr('시간 끝! 단어를 맞히지 못했어요. 이제 누가 늑대인간인지 이야기하세요.',
      'Time\'s up! Nobody found the word. Now discuss who the werewolves are.', '时间到！没有猜出词语。现在讨论谁是狼人。',
      '時間切れ！言葉を当てられませんでした。誰が人狼か話し合ってください。'));
  static final point = _l('point', const Tr('셋, 둘, 하나, 지목!', 'Three, two, one, point!', '三、二、一，指认！', '3、2、1、指さして！'),
      say: const Tr('셋, 둘, 하나, 지목!', 'Three, two, one, point!', '三、二、一，指认！', 'さん、に、いち、指さして！'));

  static List<VoiceLine> get all => [
        close, mayorOpen, mayorClose, wolvesOpen, wolvesClose, minionOpen, minionClose, seerOpen, seerClose, beholderOpen,
        beholderClose, start, oneMinute, correct, timeout, point,
      ];
}

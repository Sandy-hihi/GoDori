import 'package:boardpad/models/companion/tr.dart';
import 'package:boardpad/models/companion/voice_lines_social.dart';

/// 189차: 게임 진행 도우미가 소리 내어 읽는 대사 전부 (대사 하나 = 이름표 id 하나 = 음성 파일 하나)
///
/// - 음성 파일: `assets/voice/<언어>/<id>.mp3` (wav·m4a도 됨) + assets/voice/manifest.json (있는 파일 목록)
///   파일이 없는 대사는 태블릿 기기 음성(TTS)으로 읽음 → 일레븐랩스·Vrew 더빙을 조금씩 채워 넣어도 됨
/// - 대본표·일레븐랩스 더빙·가져오기: boardpad-app\게임 진행 음성.bat (tools/game_voice.mjs ← tool/export_voice_lines.dart가 이 목록을 JSON으로)
/// - 대사를 고치면 id는 그대로 두고 글만 바꿈 → 도구가 '글이 바뀐 대사'로 알려 줌(다시 더빙)
/// - voice: 'avalon' | 'cheese' | 'race' (설정 파일에서 목소리를 따로 고름), tag: 일레븐랩스 v3 감정 태그(예: [excited])
class VoiceLine {
  final String id;
  final Tr text; // 화면에 보이는 글
  final Tr? say; // 읽을 글이 화면 글과 다를 때 (예: '2/3번 말' → '2, 3번 말')
  final String voice;
  final String tag;
  const VoiceLine(this.id, this.text, {this.say, this.voice = 'avalon', this.tag = ''});

  /// 210차: 화면 글에 \n을 넣으면 그 자리에서 줄이 바뀜 — 읽을 글·대본표에서는 띄어쓰기로
  Tr get spoken => _oneLine(say ?? text);

  Map<String, Object> toJson() => {
        'id': id,
        'voice': voice,
        'tag': tag,
        'text': _oneLine(text).toJson(),
        'say': spoken.toJson(),
      };
}

Tr _oneLine(Tr t) {
  String f(String s) => s.replaceAll(RegExp(r' *\n *'), ' ');
  return Tr(f(t.ko), f(t.en), f(t.zh), f(t.ja));
}

/// 194차: 한국어 읽을 글의 숫자는 한글로 (Vrew·기기 음성이 '7번 말'을 '일곱 번 말'로 읽는 문제)
/// 한자어 숫자(번·위·시 앞) — 1~12
const List<String> koSino = ['영', '일', '이', '삼', '사', '오', '육', '칠', '팔', '구', '십', '십일', '십이'];

/// 고유어 숫자(장·마리·칸 앞) — 0~5
const List<String> koNative = ['영', '한', '두', '세', '네', '다섯'];

/// 대본 한 줄 — 읽고 나서 [pause]초 기다림. [countdown]이면 기다리는 동안 남은 초를 크게 보여 줌
class ScriptLine {
  final VoiceLine line;
  final int pause;
  final bool countdown;

  /// 화면에만 보이는 도움말 (깨어 있는 사람만 봄) — 읽지 않음
  final Tr? hint;
  const ScriptLine(this.line, {this.pause = 2, this.countdown = false, this.hint});

  Tr get text => line.text;
}

// ═══════════════════════════ 아발론 ═══════════════════════════
class AvalonVoice {
  static const _v = 'avalon';
  static const closeEyes = VoiceLine(
      'av.n.close',
      Tr('모두 눈을 감고, 주먹 쥔 손을 테이블 앞으로 내밀어 주세요.', 'Everyone, close your eyes and put your fist out in front of you.',
          '所有人闭上眼睛，把握拳的手伸到桌前。', '全員目を閉じて、握りこぶしをテーブルの前に出してください。'),
      voice: _v);
  static const evilOpen = VoiceLine(
      'av.n.evil_open',
      Tr('악의 하수인들은 눈을 뜨고 서로를 확인하세요.', 'Minions of Mordred, open your eyes and look at each other.', '莫德雷德的爪牙，睁开眼睛互相确认。',
          'モードレッドの手下は、目を開けてお互いを確認してください。'),
      voice: _v);
  static const evilOpenNoOberon = VoiceLine(
      'av.n.evil_open_no_oberon',
      Tr('오베론을 뺀 악의 하수인들은 눈을 뜨고 서로를 확인하세요.', 'Minions of Mordred, except Oberon, open your eyes and look at each other.',
          '除奥伯伦外的莫德雷德爪牙，睁开眼睛互相确认。', 'オベロン以外のモードレッドの手下は、目を開けてお互いを確認してください。'),
      voice: _v);
  static const evilClose = VoiceLine('av.n.evil_close',
      Tr('악의 하수인들은 눈을 감으세요.', 'Minions of Mordred, close your eyes.', '莫德雷德的爪牙，闭上眼睛。', 'モードレッドの手下は目を閉じてください。'),
      voice: _v);
  static const thumb = VoiceLine(
      'av.n.thumb',
      Tr('악의 하수인들은 엄지손가락을 세워 주세요.', 'Minions of Mordred, raise your thumb.', '莫德雷德的爪牙，竖起大拇指。', 'モードレッドの手下は、親指を立ててください。'),
      voice: _v);
  static const thumbNoMordred = VoiceLine(
      'av.n.thumb_no_mordred',
      Tr('모드레드를 뺀 악의 하수인들은 엄지손가락을 세워 주세요.', 'Minions of Mordred, except Mordred himself, raise your thumb.',
          '除莫德雷德本人外的爪牙，竖起大拇指。', 'モードレッド本人以外の手下は、親指を立ててください。'),
      voice: _v);
  static const merlinOpen = VoiceLine(
      'av.n.merlin_open',
      Tr('멀린은 눈을 뜨고 악의 하수인들을 확인하세요.', 'Merlin, open your eyes and see the agents of evil.', '梅林，睁开眼睛确认邪恶方。',
          'マーリンは目を開けて、悪の手下を確認してください。'),
      voice: _v);
  static const merlinClose = VoiceLine(
      'av.n.merlin_close',
      Tr('멀린은 눈을 감고, 악의 하수인들은 엄지손가락을 내려 주세요.', 'Merlin, close your eyes. Minions, put your thumbs down.',
          '梅林闭上眼睛，爪牙放下大拇指。', 'マーリンは目を閉じて、手下は親指を下ろしてください。'),
      voice: _v);
  static const merlinThumb = VoiceLine('av.n.merlin_thumb',
      Tr('멀린은 엄지손가락을 세워 주세요.', 'Merlin, raise your thumb.', '梅林，竖起大拇指。', 'マーリンは親指を立ててください。'),
      voice: _v);
  static const merlinMorganaThumb = VoiceLine(
      'av.n.merlin_morgana_thumb',
      Tr('멀린과 모르가나는 엄지손가락을 세워 주세요.', 'Merlin and Morgana, raise your thumb.', '梅林和莫甘娜，竖起大拇指。',
          'マーリンとモルガナは、親指を立ててください。'),
      voice: _v);
  static const percivalOpen = VoiceLine(
      'av.n.percival_open',
      Tr('퍼시벌은 눈을 뜨고 멀린을 확인하세요.', 'Percival, open your eyes and see Merlin.', '派西维尔，睁开眼睛确认梅林。',
          'パーシヴァルは目を開けて、マーリンを確認してください。'),
      voice: _v);
  static const percivalOpenMorgana = VoiceLine(
      'av.n.percival_open_morgana',
      Tr('퍼시벌은 눈을 뜨고 멀린과 모르가나를 확인하세요.', 'Percival, open your eyes and see Merlin and Morgana.',
          '派西维尔，睁开眼睛确认梅林和莫甘娜。', 'パーシヴァルは目を開けて、マーリンとモルガナを確認してください。'),
      voice: _v);
  static const percivalClose = VoiceLine(
      'av.n.percival_close',
      Tr('퍼시벌은 눈을 감고, 엄지손가락을 내려 주세요.', 'Percival, close your eyes. Thumbs down.', '派西维尔闭上眼睛，放下大拇指。',
          'パーシヴァルは目を閉じて、親指を下ろしてください。'),
      voice: _v);
  static const nightEnd = VoiceLine(
      'av.n.end',
      Tr('모두 손을 내리고 눈을 뜨세요. 첫 원정을 시작합니다!', 'Everyone, hands down and open your eyes. The first quest begins!',
          '所有人放下手，睁开眼睛。第一次任务开始！', '全員手を下ろして目を開けてください。最初のクエストを始めます！'),
      voice: _v);

  // 원정 기록판
  static const rejected = VoiceLine(
      'av.rejected',
      Tr('거부되었어요. 대표가 다음 사람으로 넘어가요.', 'Rejected. Leadership passes to the next player.', '被否决。队长交给下一个人。',
          '否決されました。リーダーは次の人に移ります。'),
      voice: _v);
  static const fiveRejects = VoiceLine(
      'av.five_rejects',
      Tr('원정대가 다섯 번 거부되었어요. 악의 승리입니다!', 'The team was rejected five times. Evil wins!', '队伍被连续否决五次。邪恶方获胜！',
          'チームが5回否決されました。悪の勝利です！'),
      voice: _v);
  static const questSuccess = VoiceLine('av.q_success', Tr('원정 성공!', 'Quest succeeded!', '任务成功！', 'クエスト成功！'), voice: _v);
  static const questFail = VoiceLine('av.q_fail', Tr('원정 실패!', 'Quest failed!', '任务失败！', 'クエスト失敗！'), voice: _v);

  /// 실패 카드 n장 (0~5)
  static VoiceLine fails(int n) {
    final text = const Tr('실패 카드 {n}장.', '{n} fail cards.', '失败卡{n}张。', '失敗カード{n}枚。').fill({'n': '$n'});
    // 194차: '실패 카드 두 장.' (0장은 '실패 카드는 없어요.')
    final ko = n <= 0 ? '실패 카드는 없어요.' : '실패 카드 ${koNative[n.clamp(1, 5).toInt()]} 장.';
    return VoiceLine('av.fails.$n', text, say: Tr(ko, text.en, text.zh, text.ja), voice: _v);
  }
  static const evilThree = VoiceLine(
      'av.evil3',
      Tr('원정 세 번 실패, 악의 승리입니다!', 'Three quests failed. Evil wins!', '三次任务失败，邪恶方获胜！', 'クエスト3回失敗、悪の勝利です！'),
      voice: _v);
  static const goodThree = VoiceLine(
      'av.good3',
      Tr('원정 세 번 성공, 선의 승리입니다!', 'Three quests succeeded. Good wins!', '三次任务成功，正义方获胜！', 'クエスト3回成功、善の勝利です！'),
      voice: _v);
  static const goodThreeAssassin = VoiceLine(
      'av.good3_assassin',
      Tr('원정 세 번 성공! 이제 암살자가 멀린을 찾아 지목하세요.', 'Three quests succeeded! Now the Assassin must name Merlin.',
          '三次任务成功！现在刺客要找出并指认梅林。', 'クエスト3回成功！暗殺者はマーリンを指名してください。'),
      voice: _v);
  static const assassinHit = VoiceLine('av.assassin_hit',
      Tr('암살 성공! 악의 승리입니다!', 'Merlin assassinated! Evil wins!', '刺杀成功！邪恶方获胜！', '暗殺成功！悪の勝利です！'),
      voice: _v);
  static const assassinMiss = VoiceLine('av.assassin_miss',
      Tr('암살 실패! 선의 승리입니다!', 'The Assassin missed! Good wins!', '刺杀失败！正义方获胜！', '暗殺失敗！善の勝利です！'),
      voice: _v);

  static List<VoiceLine> get all => [
        closeEyes, evilOpen, evilOpenNoOberon, evilClose, thumb, thumbNoMordred, merlinOpen, merlinClose, merlinThumb,
        merlinMorganaThumb, percivalOpen, percivalOpenMorgana, percivalClose, nightEnd, rejected, fiveRejects,
        questSuccess, questFail, for (var n = 0; n <= 5; n++) fails(n), evilThree, goodThree, goodThreeAssassin,
        assassinHit, assassinMiss,
      ];
}

// ═══════════════════════ 누가 치즈를 훔쳤을까 ═══════════════════════
class CheeseVoice {
  static const _v = 'cheese';
  static const start = VoiceLine(
      'ct.n.start',
      Tr('밤이 되었어요. 모두 눈을 감으세요. 몰래 보면 안 돼요!', 'Night has fallen. Everyone, close your eyes. No peeking!',
          '夜晚降临了。所有人闭上眼睛，不许偷看！', '夜になりました。全員目を閉じてください。のぞき見はダメですよ！'),
      voice: _v);

  static const _hourKo = ['한', '두', '세', '네', '다섯', '여섯'];

  /// 새벽 h시 — 주사위가 h인 생쥐는 눈을 뜨세요 (4명은 '주사위 중 하나가')
  static VoiceLine wake(int h, {bool four = false}) {
    final text = Tr(
      four ? '새벽 {h}시예요. 주사위 중 하나가 {h}인 생쥐는 눈을 뜨세요.' : '새벽 {h}시예요. 주사위가 {h}인 생쥐는 눈을 뜨세요.',
      four ? "It's {h} a.m. Mice with a {h} on either die, open your eyes." : "It's {h} a.m. Mice who rolled a {h}, open your eyes.",
      four ? '现在是凌晨{h}点。任意一颗骰子是{h}的老鼠，睁开眼睛。' : '现在是凌晨{h}点。骰子是{h}的老鼠，睁开眼睛。',
      four ? '午前{h}時です。どちらかのサイコロが{h}のネズミは目を開けてください。' : '午前{h}時です。サイコロが{h}のネズミは目を開けてください。',
    ).fill({'h': '$h'});
    final hk = _hourKo[(h - 1).clamp(0, 5).toInt()];
    final hs = koSino[h.clamp(1, 6).toInt()]; // 194차: 주사위 눈은 '삼인'
    return VoiceLine(four ? 'ct.wake4.$h' : 'ct.wake.$h', text,
        say: Tr(
          four ? '새벽 $hk 시예요. 주사위 중 하나가 $hs인 생쥐는 눈을 뜨세요.' : '새벽 $hk 시예요. 주사위가 $hs인 생쥐는 눈을 뜨세요.',
          text.en,
          text.zh,
          text.ja,
        ),
        voice: _v);
  }

  static VoiceLine sleep(int h) => VoiceLine(
      'ct.sleep.$h',
      const Tr('{h}시 생쥐는 눈을 감으세요.', 'Mice of {h} a.m., close your eyes.', '{h}点的老鼠，闭上眼睛。', '{h}時のネズミは目を閉じてください。')
          .fill({'h': '$h'}),
      say: Tr('${_hourKo[(h - 1).clamp(0, 5).toInt()]} 시 생쥐는 눈을 감으세요.', 'Mice of $h a.m., close your eyes.', '$h点的老鼠，闭上眼睛。',
          '$h時のネズミは目を閉じてください。'),
      voice: _v);

  static const hands = VoiceLine(
      'ct.hands',
      Tr('모든 생쥐는 눈을 감은 채로 한 손을 들어 주세요.', 'All mice, keep your eyes closed and raise one hand.', '所有老鼠闭着眼睛举起一只手。',
          '全員目を閉じたまま、片手を挙げてください。'),
      voice: _v);
  static const touchOne = VoiceLine(
      'ct.touch1',
      Tr('치즈 도둑은 눈을 뜨고, 부하로 삼을 생쥐 한 명의 손을 살짝 건드려 주세요.',
          'Cheese Thief, open your eyes and gently touch the hand of one mouse to be your follower.', '奶酪小偷睁开眼睛，轻轻碰一下一只老鼠的手，让它成为你的手下。',
          'チーズ泥棒は目を開けて、手下にするネズミ1匹の手にそっと触れてください。'),
      voice: _v);
  static const touchTwo = VoiceLine(
      'ct.touch2',
      Tr('치즈 도둑은 눈을 뜨고, 부하로 삼을 생쥐 두 명의 손을 살짝 건드려 주세요.',
          'Cheese Thief, open your eyes and gently touch the hands of two mice to be your followers.', '奶酪小偷睁开眼睛，轻轻碰两只老鼠的手，让它们成为你的手下。',
          'チーズ泥棒は目を開けて、手下にするネズミ2匹の手にそっと触れてください。'),
      voice: _v);
  static const thiefClose = VoiceLine('ct.thief_close',
      Tr('치즈 도둑은 눈을 감으세요.', 'Cheese Thief, close your eyes.', '奶酪小偷闭上眼睛。', 'チーズ泥棒は目を閉じてください。'),
      voice: _v);
  static const follower6 = VoiceLine(
      'ct.f6',
      Tr('손을 건드려진 생쥐는 눈을 뜨고 치즈 도둑과 눈을 맞추세요.', 'The touched mouse, open your eyes and make eye contact with the Cheese Thief.',
          '被碰到的老鼠睁开眼睛，与奶酪小偷对视。', '触れられたネズミは目を開けて、チーズ泥棒と目を合わせてください。'),
      voice: _v);
  static const follower7 = VoiceLine(
      'ct.f7',
      Tr('손을 건드려진 생쥐 두 명은 눈을 뜨고 서로를 확인하세요.', 'The two touched mice, open your eyes and look at each other.',
          '被碰到的两只老鼠睁开眼睛，互相确认。', '触れられた2匹のネズミは目を開けて、お互いを確認してください。'),
      voice: _v);
  static const follower8 = VoiceLine(
      'ct.f8',
      Tr('손을 건드려진 생쥐 두 명은 눈을 뜨고, 치즈 도둑과 셋이 서로를 확인하세요.',
          'The two touched mice, open your eyes. All three of you, look at each other.', '被碰到的两只老鼠睁开眼睛，与奶酪小偷三人互相确认。',
          '触れられた2匹のネズミは目を開けて、チーズ泥棒と3人でお互いを確認してください。'),
      voice: _v);
  static const handsDown = VoiceLine('ct.hands_down',
      Tr('모두 눈을 감고 손을 내려 주세요.', 'Everyone, close your eyes and lower your hand.', '所有人闭上眼睛，放下手。', '全員目を閉じて、手を下ろしてください。'),
      voice: _v);
  static const morning = VoiceLine(
      'ct.morning',
      Tr('아침이 밝았어요! 치즈가 사라졌어요. 모두 눈을 뜨세요!', 'Morning has come! The cheese is gone. Everyone, open your eyes!',
          '天亮了！奶酪不见了。所有人睁开眼睛！', '朝になりました！チーズが消えました。全員目を開けてください！'),
      voice: _v);
  static const thirtySeconds =
      VoiceLine('ct.30s', Tr('30초 남았어요!', '30 seconds left!', '还剩30秒！', '残り30秒！'), say: Tr('삼십 초 남았어요!', '30 seconds left!', '还剩30秒！', '残り30秒！'), voice: _v);
  static const voteQuestion = VoiceLine('ct.vote_q',
      Tr('치즈 도둑은 누구일까요?', 'Who is the Cheese Thief?', '谁是奶酪小偷？', 'チーズ泥棒は誰でしょう？'),
      voice: _v);
  static const three = VoiceLine('ct.n3', Tr('셋', 'Three', '三', '3'), say: Tr('셋!', 'Three!', '三！', 'さん！'), voice: _v);
  static const two = VoiceLine('ct.n2', Tr('둘', 'Two', '二', '2'), say: Tr('둘!', 'Two!', '二！', 'に！'), voice: _v);
  static const one = VoiceLine('ct.n1', Tr('하나', 'One', '一', '1'), say: Tr('하나!', 'One!', '一！', 'いち！'), voice: _v);
  static const point = VoiceLine('ct.point', Tr('지목!', 'Vote!', '指认！', '指さして！'), voice: _v);

  static List<VoiceLine> get all => [
        start,
        for (var h = 1; h <= 6; h++) ...[wake(h), wake(h, four: true), sleep(h)],
        hands, touchOne, touchTwo, thiefClose, follower6, follower7, follower8, handsDown, morning, thirtySeconds,
        voteQuestion, three, two, one, point,
      ];
}

// ═══════════════════════════ 레디 셋 벳 중계 ═══════════════════════════
/// 말 이름표: 0 = '2/3', 1 = '4' … 8 = '11/12' (ready_set_bet_race.dart rsbHorses와 같은 순서)
const _horseLabels = ['2/3', '4', '5', '6', '7', '8', '9', '10', '11/12'];

String _key(int h) => _horseLabels[h].replaceAll('/', '-');

Tr _horseName(int h) {
  final l = _horseLabels[h];
  return Tr('$l번 말', 'Horse $l', '$l号马', '$l番の馬');
}

Tr _horseSay(int h) {
  final l = _horseLabels[h].replaceAll('/', ', ');
  // 194차: 한국어는 한글 숫자 — '칠번 말', '이, 삼번 말', '십일, 십이번 말'
  final ko = _horseLabels[h].split('/').map((n) => koSino[int.parse(n)]).join(', ');
  return Tr('$ko번 말', 'Horse $l', '$l号马', '$l番の馬');
}

/// 194차: 한국어 읽을 글이 화면 글과 다른 템플릿 (숫자 들어간 것)
const Map<String, String> _koSayKinds = {
  'second': '이위는 {H}!',
  'third': '삼위는 {H}!',
};

class RaceVoice {
  static const _v = 'race';

  static VoiceLine _h(String kind, int h, Tr tmpl, {String tag = ''}) => VoiceLine(
        'rsb.$kind.${_key(h)}',
        tmpl.fillEach('H', _horseName(h)),
        say: (_koSayKinds[kind] == null ? tmpl : Tr(_koSayKinds[kind]!, tmpl.en, tmpl.zh, tmpl.ja)).fillEach('H', _horseSay(h)),
        voice: _v,
        tag: tag,
      );

  /// 말마다 있는 대사 종류 → 템플릿 ({H} = 말 이름)
  static const Map<String, Tr> horseKinds = {
    'call': Tr('{H}!', '{H}!', '{H}！', '{H}！'),
    'call2': Tr('{H}, 한 칸 전진!', '{H}, one more step!', '{H}，前进一格！', '{H}、一歩前進！'),
    'first': Tr('{H}이 가장 먼저 치고 나갑니다!', '{H} breaks out first!', '{H}率先冲出！', '{H}が真っ先に飛び出しました！'),
    'lead': Tr('{H}이 선두로 나섭니다!', '{H} takes the lead!', '{H}跃居领先！', '{H}が先頭に立ちました！'),
    'pass': Tr('{H}, 선두를 추월합니다!!', '{H} overtakes the leader!!', '{H}超越了领头马！！', '{H}、先頭を抜き去りました！！'),
    'retake': Tr('{H}이 다시 선두를 탈환합니다!', '{H} retakes the lead!', '{H}重新夺回领先！', '{H}が再び先頭を奪い返しました！'),
    'level': Tr('{H}, 선두와 나란히! 치열한 경합입니다!', '{H} pulls level with the leader! What a battle!', '{H}与领头马并驾齐驱！竞争激烈！',
        '{H}、先頭に並びました！激しい競り合いです！'),
    'bonus': Tr('{H} 연속 질주! 보너스로 쭉쭉 뻗어 나갑니다!', '{H} again! A bonus burst down the track!', '{H}连续冲刺！奖励加速向前！',
        '{H}連続で来た！ボーナスでぐんぐん伸びます！'),
    'bonus2': Tr('{H}, 탄력 받았습니다! 보너스 이동!', '{H} has the momentum! Bonus move!', '{H}势头正猛！奖励移动！', '{H}、勢いに乗りました！ボーナス移動！'),
    'red': Tr('{H}, 빨간 선을 통과합니다!', '{H} crosses the red line!', '{H}越过了红线！', '{H}、赤い線を通過！'),
    'stretch': Tr('{H}, 결승선까지 단 세 칸! 이대로 끝나는가!', '{H} is three spaces from the finish! Can anyone stop it?', '{H}距离终点只剩三格！就这样结束了吗！',
        '{H}、ゴールまであと3マス！このまま決まるのか！'),
    'surge': Tr('{H}이 무서운 뒷심으로 치고 올라옵니다!', '{H} is charging up from the back!', '{H}从后方猛烈追赶上来了！', '{H}が後方から猛然と追い上げてきます！'),
    'stuck': Tr('{H}은 아직도 출발선에 머물러 있습니다!', '{H} is still stuck at the starting gate!', '{H}还停在起跑线上！', '{H}はまだスタートラインにいます！'),
    'win': Tr('결승선 통과!! 우승은 {H}입니다!!', 'Across the line!! {H} wins it!!', '冲过终点！！冠军是{H}！！', 'ゴール！！優勝は{H}です！！'),
    'win2': Tr('{H}, 결승선을 통과합니다! 우승!!', '{H} crosses the finish line! Victory!!', '{H}冲过终点！夺冠！！', '{H}、ゴールイン！優勝！！'),
    'second': Tr('2위는 {H}!', 'Second place: {H}!', '第二名是{H}！', '2着は{H}！'),
    // 193차: 대사 더 넣음
    'call3': Tr('{H}, 전진합니다!', '{H} moves up!', '{H}，向前推进！', '{H}、前進します！'),
    'lead3': Tr('{H}이 앞으로 치고 나옵니다!', '{H} surges to the front!', '{H}冲到了最前面！', '{H}が前に躍り出ます！'),
    'upset': Tr('이변입니다! {H}이 선두로 올라섭니다!', 'What an upset! {H} takes the lead!', '爆冷门了！{H}跃居领先！', '波乱です！{H}が先頭に立ちました！'),
    'bonus3': Tr('{H}, 거침없이 내달립니다! 보너스!', '{H} is unstoppable! Bonus!', '{H}势不可挡！奖励！', '{H}、止まらない！ボーナス！'),
    'triple': Tr('{H} 또 나왔습니다! 세 번 연속!', '{H} again! Three in a row!', '又是{H}！连续三次！', 'また{H}！3連続です！'),
    'chase': Tr('{H}이 선두를 바짝 뒤쫓습니다!', '{H} is right on the leader\'s heels!', '{H}紧追领头马！', '{H}が先頭にぴったり迫ります！'),
    'runaway': Tr('{H}, 독주 체제! 뒤따르는 말들과 격차를 벌립니다!', '{H} is running away with it! The gap keeps growing!', '{H}一马当先！与后面的马拉开了差距！',
        '{H}、独走態勢！後続との差を広げます！'),
    'first_step': Tr('{H}, 드디어 첫발을 뗍니다!', '{H} finally gets moving!', '{H}终于迈出了第一步！', '{H}、ついに最初の一歩！'),
    'blowout': Tr('{H}, 압도적인 차이로 우승합니다!!', '{H} wins by a mile!!', '{H}以压倒性优势夺冠！！', '{H}、圧倒的な差で優勝！！'),
    'win_close': Tr('간발의 차이! {H}이 우승을 거머쥡니다!!', 'By a nose! {H} takes the win!!', '险胜！{H}夺得冠军！！', 'わずかな差！{H}が優勝をつかみました！！'),
    'third': Tr('3위는 {H}!', 'Third place: {H}!', '第三名是{H}！', '3着は{H}！'),
  };

  /// 193차: 일부 말에게만 있는 대사 (이변 = 바깥쪽 말 2/3·4·10·11/12가 선두)
  static const Map<String, List<int>> onlyFor = {
    'upset': [0, 1, 7, 8],
  };

  static const _tags = {
    'win': '[shouting]',
    'win2': '[shouting]',
    'blowout': '[shouting]',
    'win_close': '[shouting]',
    'pass': '[excited]',
    'upset': '[excited]',
    'stretch': '[excited]',
  };

  static VoiceLine horse(String kind, int h) => _h(kind, h, horseKinds[kind]!, tag: _tags[kind] ?? '');

  static const ready = VoiceLine(
      'rsb.ready',
      Tr('자, 출발선에 모든 말이 들어섰습니다!', 'All the horses are at the starting gate!', '所有赛马都已站上起跑线！', 'さあ、全ての馬がスタートラインに並びました！'),
      voice: _v);
  static const three = VoiceLine('rsb.n3', Tr('3', '3', '3', '3'), say: Tr('셋!', 'Three!', '三！', 'さん！'), voice: _v);
  static const two = VoiceLine('rsb.n2', Tr('2', '2', '2', '2'), say: Tr('둘!', 'Two!', '二！', 'に！'), voice: _v);
  static const one = VoiceLine('rsb.n1', Tr('1', '1', '1', '1'), say: Tr('하나!', 'One!', '一！', 'いち！'), voice: _v);
  static const go = VoiceLine('rsb.go', Tr('출발했습니다!!', "And they're off!!", '比赛开始！！', 'スタートしました！！'), voice: _v, tag: '[excited]');
  static const close = VoiceLine(
      'rsb.close',
      Tr('베팅 마감! 이제부터는 응원만 할 수 있습니다!', 'No more bets! From here on, you can only cheer!', '停止下注！现在只能加油了！',
          'ベット締め切り！ここからは応援だけです！'),
      voice: _v,
      tag: '[excited]');
  static const close2 = VoiceLine(
      'rsb.close2',
      Tr('더 이상 베팅은 없습니다! 베팅 마감!', 'No more bets! Betting is closed!', '不能再下注了！停止下注！', 'これ以上のベットはできません！締め切り！'),
      voice: _v,
      tag: '[excited]');
  static const closeRace = VoiceLine(
      'rsb.close_race',
      Tr('선두권 대접전! 한 칸 차이로 붙어 있습니다!', 'A tight race at the front! Just one space apart!', '领先集团激烈角逐！只差一格！',
          '先頭集団は大接戦！わずか1マス差です！'),
      voice: _v);
  static const sevenSlow = VoiceLine(
      'rsb.seven_slow',
      Tr('우승 후보 7번 말, 아직 힘을 못 쓰고 있습니다!', 'The favorite, Horse 7, still hasn\'t found its stride!', '夺冠热门7号马还没发力！',
          '優勝候補の7番の馬、まだ力を出せていません！'),
      say: Tr('우승 후보 칠번 말, 아직 힘을 못 쓰고 있습니다!', 'The favorite, Horse 7, still hasn\'t found its stride!', '夺冠热门7号马还没发力！',
          '優勝候補の7番の馬、まだ力を出せていません！'),
      voice: _v);
  // 193차: 공통 대사 더
  static const ready2 = VoiceLine(
      'rsb.ready2',
      Tr('각 말들, 출발선에 섰습니다! 숨 막히는 순간입니다!', 'The horses are lined up! Here comes the moment!', '各匹赛马已站上起跑线！激动人心的时刻！',
          '各馬、スタートラインに並びました！息をのむ瞬間です！'),
      voice: _v);
  static const go2 = VoiceLine('rsb.go2', Tr('일제히 출발합니다!!', 'They all break together!!', '一齐出发！！', '一斉にスタート！！'), voice: _v, tag: '[excited]');
  static const hurry = VoiceLine(
      'rsb.hurry',
      Tr('빨간 선을 넘은 말이 벌써 두 마리! 곧 베팅 마감입니다!', 'Two horses past the red line already! Betting closes soon!',
          '已经有两匹马越过红线！马上就要停止下注了！', '赤い線を越えた馬がもう2頭！まもなくベット締め切りです！'),
      voice: _v);
  static const half = VoiceLine(
      'rsb.half',
      Tr('레이스는 이제 중반! 아직 승부는 알 수 없습니다!', "We're at the halfway point! Anyone's race!", '比赛进入中段！胜负还未可知！',
          'レースは中盤！まだ勝負はわかりません！'),
      voice: _v);
  static const pack = VoiceLine(
      'rsb.pack',
      Tr('모든 말이 한데 뭉쳐 달리고 있습니다!', 'The whole field is bunched together!', '所有赛马挤在一起奔跑！', '全ての馬がひとかたまりで走っています！'),
      voice: _v);
  static const longRace = VoiceLine(
      'rsb.long_race',
      Tr('치열한 레이스가 계속됩니다! 끝까지 눈을 뗄 수 없습니다!', "What a battle! You can't look away!", '激烈的比赛还在继续！一刻也不能移开视线！',
          '激しいレースが続きます！最後まで目が離せません！'),
      voice: _v);
  static const photo = VoiceLine(
      'rsb.photo',
      Tr('2위 다툼은 사진 판정까지 가야겠습니다!', "Second place is a photo finish!", '第二名之争需要看摄影判定了！', '2着争いは写真判定です！'),
      say: Tr('이위 다툼은 사진 판정까지 가야겠습니다!', "Second place is a photo finish!", '第二名之争需要看摄影判定了！', '2着争いは写真判定です！'),
      voice: _v);

  /// 253차: 더빙을 두 번(1차·2차)에 나눠 할 때 — 아직 더빙 안 된 대사는 더빙된 비슷한 대사로 바꿔 읽음
  /// (1차 = 출발·마감·기본 중계, 2차 = 바꿔 말하기·특별한 상황. tools/game_voice.mjs RSB_PART1과 같게)
  static const Map<String, String> fallbackKind = {
    'call2': 'call', 'call3': 'call', 'first_step': 'call',
    'first': 'lead', 'retake': 'lead', 'lead3': 'lead', 'upset': 'lead', 'runaway': 'lead',
    'chase': 'level',
    'bonus2': 'bonus', 'bonus3': 'bonus', 'triple': 'bonus',
    'win2': 'win', 'blowout': 'win', 'win_close': 'win',
  };
  static const Map<String, String> fallbackId = {'rsb.ready2': 'rsb.ready', 'rsb.go2': 'rsb.go', 'rsb.close2': 'rsb.close'};

  static final Map<String, VoiceLine> _byId = {for (final l in all) l.id: l};

  /// [has]: 더빙 파일이 있는지 — 있으면 그대로, 없으면 더빙된 비슷한 대사(없으면 원래 대사 = 기기 음성)
  static VoiceLine preferDubbed(VoiceLine line, bool Function(VoiceLine) has) {
    if (has(line)) return line;
    String? altId = fallbackId[line.id];
    final parts = line.id.split('.');
    if (altId == null && parts.length == 3) {
      final k = fallbackKind[parts[1]];
      if (k != null) altId = 'rsb.$k.${parts[2]}';
    }
    final alt = altId == null ? null : _byId[altId];
    return alt != null && has(alt) ? alt : line;
  }

  static List<VoiceLine> get all => [
        ready, three, two, one, go, close, close2, closeRace, sevenSlow, photo,
        ready2, go2, hurry, half, pack, longRace,
        for (final k in horseKinds.keys)
          for (var h = 0; h < _horseLabels.length; h++)
            if (onlyFor[k] == null || onlyFor[k]!.contains(h)) horse(k, h),
      ];
}

/// 모든 대사 (대본표·더빙 도구가 씀)
List<VoiceLine> allVoiceLines() => [
      ...AvalonVoice.all,
      ...CheeseVoice.all,
      ...RaceVoice.all,
      // 201차: 한밤의 늑대인간 · 디셉션 · 인사이더 (voice_lines_social.dart)
      ...WerewolfVoice.all,
      ...WerewordsVoice.all, // 234차: 한밤의 수수께끼
      ...DeceptionVoice.all,
      ...InsiderVoice.all,
    ];

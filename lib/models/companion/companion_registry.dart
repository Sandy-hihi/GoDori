import 'package:boardpad/models/companion/tr.dart';

/// 189차: 게임 진행 도구 목록 — 매장마다 보이기/숨기기 (관리자 웹 '매장 설정' → 게임 진행 도구)
/// - 'auto'(기본): 매장 게임 목록에 그 게임(BGG 번호)이 있으면 손님 패드에 보임
/// - 'on': 항상 보임 · 'off': 숨김
/// 새 도구를 넣으려면: 여기 한 줄 + lib/widgets/companion/companion_hub.dart 화면 연결 + 대사는 voice_lines.dart
class CompanionTool {
  final String id;
  final Tr name;
  final Tr players;

  /// 이 게임의 BGG 번호들 (매장 게임 목록의 geekId와 비교 — 확장판·빅 박스 포함)
  final Set<int> geekIds;
  const CompanionTool(this.id, this.name, this.players, this.geekIds);
}

const List<CompanionTool> companionTools = [
  // 128882 레지스탕스: 아발론, 367396 아발론 빅 박스 (526 '아발론 클래식'은 구슬 게임이라 아님)
  CompanionTool('avalon', Tr('레지스탕스 아발론', 'The Resistance: Avalon', '抵抗组织：阿瓦隆', 'レジスタンス：アヴァロン'),
      Tr('5~10명', '5-10 players', '5~10人', '5~10人'), {128882, 367396}),
  CompanionTool('cheeseThief', Tr('누가 치즈를 훔쳤을까?', 'Cheese Thief', '谁偷了奶酪？', 'チーズ泥棒は誰だ？'),
      Tr('4~8명', '4-8 players', '4~8人', '4~8人'), {294175}),
  CompanionTool('readySetBet', Tr('레디 셋 벳', 'Ready Set Bet', '赛马下注', 'レディ・セット・ベット'),
      Tr('2~9명', '2-9 players', '2~9人', '2~9人'), {351040}),
  // 201차 — 147949 한밤의 늑대인간, 163166 황혼에서 새벽까지(Daybreak)
  // 234차: '한밤의 시리즈'로 — 180956 한밤의 뱀파이어, 219215 한밤의 수수께끼(Werewords), 245422 Werewords 디럭스
  CompanionTool('werewolf', Tr('한밤의 시리즈', 'One Night series', '一夜系列', 'ワンナイトシリーズ'),
      Tr('3~10명', '3-10 players', '3~10人', '3~10人'), {147949, 163166, 180956, 219215, 245422}),
  // 156129 디셉션: 홍콩 살인사건, 227748 확장(Undercover Allies)
  CompanionTool('deception', Tr('디셉션: 홍콩 살인사건', 'Deception: Murder in Hong Kong', '诡探：香港谋杀案', 'ディセプション：香港殺人事件'),
      Tr('4~12명', '4-12 players', '4~12人', '4~12人'), {156129, 227748}),
  // 206051 인사이더, 307997 인사이더 2
  CompanionTool('insider', Tr('인사이더', 'Insider', '内鬼', 'インサイダー'), Tr('4~8명', '4-8 players', '4~8人', '4~8人'), {206051, 307997}),
  CompanionTool('skullKing', Tr('스컬킹 점수판', 'Skull King Scoreboard', '骷髅王计分板', 'スカルキング得点表'),
      Tr('2~8명', '2-8 players', '2~8人', '2~8人'), {150145}),
];

const companionModes = ['auto', 'on', 'off'];

/// 보일지 — [mode]: 'auto' | 'on' | 'off', [storeGeekIds]: 매장 게임들의 BGG 번호
bool companionVisible(CompanionTool tool, String mode, Set<int> storeGeekIds) {
  if (mode == 'on') return true;
  if (mode == 'off') return false;
  return tool.geekIds.any(storeGeekIds.contains);
}

/// 게임 문서의 geekId(숫자 또는 글자) → int
int? geekIdOf(Object? raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  if (raw is String) return int.tryParse(raw.trim());
  return null;
}

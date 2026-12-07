import 'package:cloud_firestore/cloud_firestore.dart';

// 266차: 음식 메뉴 NEW 배지 · 맨 위 '신메뉴' 카테고리
// menus/{id}.newSince = 신메뉴로 표시한 시각. 이 날부터 30일 동안 NEW (게임 NEW 배지와 같은 30일)
// - 관리자 웹에서 메뉴를 하나씩 새로 등록하면 자동으로 켜짐
// - 포스에서 가져오기·한꺼번에 추가한 메뉴는 켜지지 않음(처음 옮겨 올 때 전부 NEW가 되지 않게)
// - 관리자 웹 [메뉴 관리]의 NEW 버튼으로 켜고 끔(끄면 newSince 를 지움)
const int newMenuDays = 30;

DateTime? newMenuSince(Map<String, dynamic> data) {
  final ts = data['newSince'];
  return ts is Timestamp ? ts.toDate() : null;
}

/// NEW 배지를 달 메뉴인지 (신메뉴로 표시한 뒤 30일 이내)
bool isNewMenu(Map<String, dynamic> data) {
  final since = newMenuSince(data);
  if (since == null) return false;
  return DateTime.now().difference(since).inDays < newMenuDays;
}

/// NEW 배지가 꺼지기까지 남은 날 (NEW가 아니면 0)
int newMenuDaysLeft(Map<String, dynamic> data) {
  final since = newMenuSince(data);
  if (since == null) return 0;
  final left = newMenuDays - DateTime.now().difference(since).inDays;
  return left.clamp(0, newMenuDays); // 기기 시계가 서버보다 늦어도 30을 넘지 않게
}

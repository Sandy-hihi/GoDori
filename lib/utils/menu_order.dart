import 'package:cloud_firestore/cloud_firestore.dart';

/// 카테고리 안 메뉴 노출 순서 (관리자 웹 [메뉴 관리]에서 끌어서 바꿈)
///
/// 메뉴 문서의 `sortOrder`(0부터) 순 → 값이 없는 메뉴(새로 등록·카테고리를 옮긴 메뉴)는 뒤에 등록 순(timestamp).
/// 관리자 목록과 손님 패드 음식 주문 화면이 같은 기준을 씀.
int compareMenuOrder(Map<String, dynamic> a, Map<String, dynamic> b) {
  final sa = a['sortOrder'], sb = b['sortOrder'];
  final ha = sa is num, hb = sb is num;
  if (ha && hb) {
    final c = sa.compareTo(sb);
    if (c != 0) return c;
  } else if (ha != hb) {
    return ha ? -1 : 1;
  }
  return _ms(a['timestamp']).compareTo(_ms(b['timestamp']));
}

// 막 등록해서 서버 시각이 아직 없는 메뉴(null)는 맨 뒤
num _ms(Object? t) => t is Timestamp ? t.millisecondsSinceEpoch : double.infinity;

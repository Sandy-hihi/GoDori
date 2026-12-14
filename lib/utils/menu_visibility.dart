/// 392차: 메뉴 노출 범위 (PC 포스 연동용) — 메뉴 문서의 `visibility` 칸.
///   'both'(기본 — 칸이 없거나 이상해도 이것) 패드·포스 둘 다 · 'pos' 포스에만(손님 패드·손님 폰에 안 보임) · 'pad' 패드에만
/// 서버 functions/src/menu-visibility.js 와 같은 규칙. 칸이 없는 메뉴는 예전과 똑같이 보임.
String menuVisibilityOf(Map? m) {
  final v = m?['visibility'];
  return v == 'pos' || v == 'pad' ? v as String : 'both';
}

/// 손님 패드에 보이고 주문할 수 있는 메뉴인가 ('pos' 전용만 숨김)
bool padVisibleMenu(Map? m) => menuVisibilityOf(m) != 'pos';

/// 포스용 이름 — 영수증·주방주문서용. 비면 메뉴 이름 그대로
String posNameOfMenu(Map? m) {
  final p = m?['posName'];
  if (p is String && p.trim().isNotEmpty) return p.trim();
  return (m?['name'] ?? '').toString();
}

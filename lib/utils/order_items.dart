/// 주문현황(관리자 패드) 카드의 메뉴 줄 순서 (183차)
///
/// 같은 카테고리 메뉴끼리 붙여서 보여 줌 — 순서는 관리자 웹 [카테고리 관리] 순서,
/// 목록에 없는 카테고리는 그 뒤에 처음 나온 순서. 같은 카테고리 안은 손님이 담은 순서 그대로.
/// 주문 문서의 items(글자)와 lines(메뉴 ID·카테고리)는 서버가 같은 순서로 만듦 (functions/src/orders.js).
/// lines가 없거나 개수가 안 맞는 예전 주문은 그대로.
List<String> groupOrderItems(List<dynamic> items, List<dynamic>? lines, List<String> categoryOrder) {
  final texts = [for (final it in items) it.toString()];
  if (lines == null || lines.length != texts.length || texts.length < 2) return texts;
  String catOf(int i) {
    final l = lines[i];
    return l is Map ? '${l['category'] ?? ''}' : '';
  }

  final rank = <String, int>{for (var i = 0; i < categoryOrder.length; i++) categoryOrder[i]: i};
  // 목록에 없는 카테고리: 처음 나온 순서대로 뒤에
  for (var i = 0; i < texts.length; i++) {
    rank.putIfAbsent(catOf(i), () => categoryOrder.length + i);
  }
  final idx = List<int>.generate(texts.length, (i) => i);
  idx.sort((a, b) {
    final c = rank[catOf(a)]!.compareTo(rank[catOf(b)]!);
    return c != 0 ? c : a.compareTo(b); // 같은 카테고리는 담은 순서
  });
  return [for (final i in idx) texts[i]];
}

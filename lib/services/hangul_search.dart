/// 437차: 이름 검색 도우미 — 띄어쓰기·대소문자 무시, 초성만 치면 초성으로 찾음 (예: 'ㅁㄱㅇㅇ' → 멸균 우유)
/// 재고 화면들(현재 재고·사장님 재고·재고 부족 신고)이 같이 씀
const _cho = ['ㄱ', 'ㄲ', 'ㄴ', 'ㄷ', 'ㄸ', 'ㄹ', 'ㅁ', 'ㅂ', 'ㅃ', 'ㅅ', 'ㅆ', 'ㅇ', 'ㅈ', 'ㅉ', 'ㅊ', 'ㅋ', 'ㅌ', 'ㅍ', 'ㅎ'];

String hangulInitials(String s) => String.fromCharCodes(s.runes.map((r) {
      if (r >= 0xAC00 && r <= 0xD7A3) return _cho[(r - 0xAC00) ~/ 588].codeUnitAt(0);
      return r;
    }));

/// [text]에 [query]가 들어 있으면 true. [query]가 비어 있으면 true.
bool hangulMatch(String text, String query) {
  final q = query.toLowerCase().replaceAll(RegExp(r'\s+'), '');
  if (q.isEmpty) return true;
  final t = text.toLowerCase().replaceAll(RegExp(r'\s+'), '');
  if (t.contains(q)) return true;
  final onlyCho = q.runes.every((r) => r >= 0x3131 && r <= 0x314E);
  return onlyCho && hangulInitials(t).contains(q);
}

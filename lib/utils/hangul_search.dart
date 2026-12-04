/// 249차: 손님 게임 검색 — 초성 검색 (예: 'ㅅㅍㄹㄷ' → 스플렌더, 'ㄹ미큐' → 루미큐브)
///
/// 띄어쓰기·대소문자는 무시. 검색어의 자음(ㄱ~ㅎ)은 그 자리 글자의 초성과, 나머지는 글자 그대로 비교
/// (초성과 완성 글자를 섞어 써도 됨). 관리자 토스 연결 화면(105차)의 초성 찾기보다 넓음.
library;

const _cho = ['ㄱ', 'ㄲ', 'ㄴ', 'ㄷ', 'ㄸ', 'ㄹ', 'ㅁ', 'ㅂ', 'ㅃ', 'ㅅ', 'ㅆ', 'ㅇ', 'ㅈ', 'ㅉ', 'ㅊ', 'ㅋ', 'ㅌ', 'ㅍ', 'ㅎ'];

/// 한글 호환 자음(ㄱ~ㅎ)인지
bool _isConsonant(int r) => r >= 0x3131 && r <= 0x314E;

/// 완성 글자의 초성 (한글이 아니면 null)
String? _initialOf(int r) => r >= 0xAC00 && r <= 0xD7A3 ? _cho[(r - 0xAC00) ~/ 588] : null;

String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), '');

/// [text]에 [query]가 있는지 (초성 섞어 써도 됨). 빈 검색어는 true
bool hangulMatches(String text, String query) {
  final q = _norm(query).runes.toList();
  if (q.isEmpty) return true;
  final t = _norm(text).runes.toList();
  if (q.length > t.length) return false;
  if (!q.any(_isConsonant)) return String.fromCharCodes(t).contains(String.fromCharCodes(q));
  for (var start = 0; start + q.length <= t.length; start++) {
    var ok = true;
    for (var i = 0; i < q.length && ok; i++) {
      final qc = q[i], tc = t[start + i];
      if (qc == tc) continue;
      ok = _isConsonant(qc) && _initialOf(tc) == String.fromCharCode(qc);
    }
    if (ok) return true;
  }
  return false;
}

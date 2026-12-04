import 'package:boardpad/utils/hangul_search.dart';
import 'package:flutter_test/flutter_test.dart';

// 249차: 손님 게임 초성 검색
void main() {
  test('그냥 글자는 예전처럼 포함 검색', () {
    expect(hangulMatches('스플렌더', '플렌'), isTrue);
    expect(hangulMatches('Splendor', 'splen'), isTrue);
    expect(hangulMatches('스플렌더', ''), isTrue);
    expect(hangulMatches('스플렌더', '루미'), isFalse);
  });

  test('초성만', () {
    expect(hangulMatches('스플렌더', 'ㅅㅍㄹㄷ'), isTrue);
    expect(hangulMatches('스플렌더', 'ㅍㄹ'), isTrue);
    expect(hangulMatches('스플렌더', 'ㄹㅁ'), isFalse);
    expect(hangulMatches('바퀴벌레 포커', 'ㅂㅋㅂㄹㅍㅋ'), isTrue); // 띄어쓰기 무시
    expect(hangulMatches('꼬치의 달인', 'ㄲㅊ'), isTrue);
    expect(hangulMatches('꼬치의 달인', 'ㄱㅊ'), isFalse); // 된소리는 따로
  });

  test('초성과 글자를 섞어도', () {
    expect(hangulMatches('루미큐브', 'ㄹ미큐'), isTrue);
    expect(hangulMatches('루미큐브', '루ㅁㅋ'), isTrue);
    expect(hangulMatches('루미큐브', '루ㅂ'), isFalse);
  });
}

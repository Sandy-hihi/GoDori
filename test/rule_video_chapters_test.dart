// 157차: 룰 영상 목차 — 글 → 목록, 서버 응답 → 목차, 손님 언어 제목
import 'package:boardpad/services/rule_video_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('목차 글 읽기: 여러 모양 + 시간 순 정렬, 메모 줄은 건너뜀', () {
    final r = RuleVideoChapter.parseText('# 메모\n1:25 - 준비하기\n0:00 게임 소개\n\n[12:05] 점수 계산\n1:02:03 끝');
    expect(r.errors, isEmpty);
    expect(r.chapters, [
      {'t': 0, 'title': '게임 소개'},
      {'t': 85, 'title': '준비하기'},
      {'t': 725, 'title': '점수 계산'},
      {'t': 3723, 'title': '끝'},
    ]);
  });

  test('목차 글 읽기: 시간 없음·제목 없음·59 넘음·같은 시간은 오류', () {
    final r = RuleVideoChapter.parseText('준비\n0:10\n1:70 이상\n0:20 a\n0:20 b');
    expect(r.errors.length, 4);
    expect(r.chapters.length, 1);
  });

  test('서버 응답 → 목차, 번역 없으면 한국어, 고치기 창 글로 되돌리기', () {
    final list = RuleVideoChapter.listFrom([
      {'t': 60.5, 'title': '진행', 'tr': {'en': 'Play'}},
      {'t': 0, 'title': '준비'},
      {'t': -1, 'title': '이상한 것'},
      'x',
    ]);
    expect(list.length, 2);
    expect(list.first.title, '준비');
    expect(list[1].at, const Duration(milliseconds: 60500));
    expect(list[1].label('en'), 'Play');
    expect(list[1].label('ja'), '진행');
    expect(RuleVideoChapter.toText(list), '0:00 준비\n1:00 진행');
    expect(RuleVideoChapter.fmt(const Duration(seconds: 3723)), '1:02:03');
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:boardpad/utils/csv_export.dart';

void main() {
  test('CSV 칸: 쉼표·따옴표·줄바꿈·수식 막기', () {
    expect(csvCell('콜라'), '콜라');
    expect(csvCell('a,b'), '"a,b"');
    expect(csvCell('그가 "네"라고'), '"그가 ""네""라고"');
    expect(csvCell('두\n줄'), '"두\n줄"');
    expect(csvCell('=SUM(A1)'), "'=SUM(A1)");
    expect(csvCell('-3'), '-3');
    expect(csvCell(-3), '-3');
    expect(csvCell(null), '');
    expect(csvCell(true), 'O');
  });

  test('CSV: BOM + CRLF + 한국 시간', () {
    final t = DateTime.utc(2026, 12, 2, 11, 5); // 한국 20:05
    final csv = toCsv(['시각', '내용'], [
      [t, '주차 있음'],
    ]);
    expect(csv.startsWith('﻿시각,내용\r\n'), isTrue);
    expect(csv, contains('2026-12-02 20:05,주차 있음\r\n'));
  });

  test('한국 날짜 0시', () {
    final t = DateTime.utc(2026, 12, 2, 16, 30); // 한국 12-03 01:30
    expect(kstDayStart(t), DateTime.utc(2026, 12, 2, 15)); // 한국 12-03 00:00
    expect(kstDayStart(t, addDays: -6), DateTime.utc(2026, 11, 26, 15));
  });

  test('파일 이름', () {
    final from = DateTime.utc(2026, 11, 30, 16); // 한국 12-01 01시
    final to = DateTime.utc(2026, 12, 2, 3);
    expect(csvFileName('주차기록', 'platform6', from, to), '고도리_주차기록_platform6_2026-12-01_2026-12-02.csv');
  });
}

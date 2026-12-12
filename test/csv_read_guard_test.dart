import 'package:boardpad/services/csv_read_guard.dart';
import 'package:flutter_test/flutter_test.dart';

// 363차: CSV 내려받기 안전장치 — 연타·반복 읽기 막기
void main() {
  setUp(CsvReadGuard.resetForTest);

  test('5분 안 같은 기간은 다시 안 읽고, 10분에 5번까지만 새로 읽음', () async {
    var reads = 0;
    Future<int> read() async => ++reads;
    final t0 = DateTime(2026, 12, 13, 12);
    expect(await CsvReadGuard.load('k', 'a', read, now: t0), 1);
    expect(await CsvReadGuard.load('k', 'a', read, now: t0.add(const Duration(minutes: 4))), 1); // 기억한 것
    expect(reads, 1);
    expect(await CsvReadGuard.load('k', 'a', read, now: t0.add(const Duration(minutes: 6))), 2); // 5분 지남 → 새로
    for (var i = 0; i < 3; i++) {
      await CsvReadGuard.load('k', 'p$i', read, now: t0.add(const Duration(minutes: 7)));
    }
    expect(reads, 5);
    await expectLater(CsvReadGuard.load('k', 'zz', read, now: t0.add(const Duration(minutes: 8))), throwsA(isA<CsvReadLimit>()));
    // 다른 종류는 따로 셈
    expect(await CsvReadGuard.load('other', 'zz', read, now: t0.add(const Duration(minutes: 8))), 6);
    // 첫 읽기가 10분 지나면 다시 됨
    expect(await CsvReadGuard.load('k', 'zz', read, now: t0.add(const Duration(minutes: 10, seconds: 1))), 7);
  });

  test('읽는 중에 또 부르면 같이 기다림 (한 번만 읽음)', () async {
    var reads = 0;
    Future<int> read() async {
      reads++;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return reads;
    }

    final a = CsvReadGuard.load('k', 'a', read);
    final b = CsvReadGuard.load('k', 'a', read);
    expect(await a, 1);
    expect(await b, 1);
    expect(reads, 1);
  });

  test('방금(10초 안) 내려받은 같은 CSV는 막음', () {
    final t0 = DateTime(2026, 12, 13, 12);
    expect(CsvReadGuard.justDownloaded('k', 'a', now: t0), false);
    CsvReadGuard.markDownloaded('k', 'a', now: t0);
    expect(CsvReadGuard.justDownloaded('k', 'a', now: t0.add(const Duration(seconds: 5))), true);
    expect(CsvReadGuard.justDownloaded('k', 'b', now: t0.add(const Duration(seconds: 5))), false);
    expect(CsvReadGuard.justDownloaded('k', 'a', now: t0.add(const Duration(seconds: 11))), false);
  });

  test('진행 중인 기간은 30초만 기억, keep이 false면 기억 안 함', () async {
    var reads = 0;
    Future<int> read() async => ++reads;
    final t0 = DateTime(2026, 12, 13, 12);
    final tomorrow = DateTime(2026, 12, 14);
    await CsvReadGuard.load('k', 'today', read, now: t0, until: tomorrow);
    await CsvReadGuard.load('k', 'today', read, now: t0.add(const Duration(seconds: 20)), until: tomorrow);
    expect(reads, 1);
    await CsvReadGuard.load('k', 'today', read, now: t0.add(const Duration(seconds: 40)), until: tomorrow);
    expect(reads, 2);
    await CsvReadGuard.load('k2', 'x', read, now: t0, keep: (v) => false);
    await CsvReadGuard.load('k2', 'x', read, now: t0);
    expect(reads, 4);
  });
}

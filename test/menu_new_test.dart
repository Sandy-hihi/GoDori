import 'package:boardpad/utils/menu_new.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

// 266차: 음식 메뉴 NEW 배지 기준 (newSince 부터 30일)
void main() {
  Timestamp daysAgo(int d) => Timestamp.fromDate(DateTime.now().subtract(Duration(days: d, minutes: 1)));

  test('newSince 가 없으면 NEW 아님 (예전 메뉴·포스에서 가져온 메뉴)', () {
    expect(isNewMenu({'name': '감자튀김', 'timestamp': Timestamp.now()}), isFalse);
    expect(newMenuDaysLeft({'name': '감자튀김'}), 0);
  });

  test('표시한 지 30일 안이면 NEW, 30일이 지나면 저절로 꺼짐', () {
    expect(isNewMenu({'newSince': daysAgo(0)}), isTrue);
    expect(isNewMenu({'newSince': daysAgo(29)}), isTrue);
    expect(isNewMenu({'newSince': daysAgo(30)}), isFalse);
    expect(newMenuDaysLeft({'newSince': daysAgo(0)}), 30);
    expect(newMenuDaysLeft({'newSince': daysAgo(29)}), 1);
  });

  test('저장 직후(서버 시각이 아직 없음)·잘못된 값이면 NEW 아님', () {
    expect(isNewMenu({'newSince': null}), isFalse);
    expect(isNewMenu({'newSince': '2026-12-07'}), isFalse);
  });
}

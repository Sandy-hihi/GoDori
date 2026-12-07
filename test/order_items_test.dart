import 'package:flutter_test/flutter_test.dart';
import 'package:boardpad/utils/order_items.dart';

Map<String, String> l(String c) => {'category': c};

void main() {
  test('같은 카테고리끼리 [카테고리 관리] 순서로, 안은 담은 순서', () {
    final items = ['콜라 x 1', '떡볶이 x 1', '사이다 x 1', '감자 x 1', '유자차 x 1'];
    final lines = [l('음료'), l('식사'), l('음료'), l('사이드'), l('차')];
    expect(groupOrderItems(items, lines, ['식사', '사이드', '음료']),
        ['떡볶이 x 1', '감자 x 1', '콜라 x 1', '사이다 x 1', '유자차 x 1']); // '차'는 목록에 없어서 맨 뒤
  });

  test('lines가 없거나 개수가 다르면 그대로', () {
    final items = ['콜라 x 1', '떡볶이 x 1'];
    expect(groupOrderItems(items, null, ['식사', '음료']), items);
    expect(groupOrderItems(items, [l('음료')], ['식사', '음료']), items);
  });

  test('275차 패드 주문 목록 하루 시작 = 한국 아침 6시', () {
    // 한국 12/7 22:30 (UTC 13:30) → 한국 12/7 06:00 = UTC 12/6 21:00
    expect(padOrderDayStart(DateTime.utc(2026, 12, 7, 13, 30)), DateTime.utc(2026, 12, 6, 21));
    // 한국 12/8 05:59 (UTC 12/7 20:59) → 아직 전날 하루
    expect(padOrderDayStart(DateTime.utc(2026, 12, 7, 20, 59)), DateTime.utc(2026, 12, 6, 21));
    // 한국 12/8 06:00 딱 → 새 하루
    expect(padOrderDayStart(DateTime.utc(2026, 12, 7, 21)), DateTime.utc(2026, 12, 7, 21));
    // 한국 1/1 00:30 (UTC 12/31 15:30) → 한국 12/31 06:00
    expect(padOrderDayStart(DateTime.utc(2026, 12, 31, 15, 30)), DateTime.utc(2026, 12, 30, 21));
  });
}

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
}

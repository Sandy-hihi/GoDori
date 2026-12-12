import 'package:boardpad/services/toss_pos_service.dart';
import 'package:flutter_test/flutter_test.dart';

// 356차: 관리자 웹 '주문 기록' 포스 계산서 — 서버 응답 읽기
void main() {
  test('포스 계산서 응답을 읽음 (모양이 빠져도 죽지 않음)', () {
    final r = TossPosOrders.fromJson({
      'mode': 'live',
      'more': true,
      'orders': [
        {
          'id': '777',
          'state': 'COMPLETED',
          'number': '12',
          'godori': false,
          'at': '2026-12-12T11:30:00Z',
          'total': 18000,
          'discount': 1000,
          'lines': [
            {'name': '아메리카노', 'qty': 2, 'options': ['ICE', '샷 추가×2'], 'amount': 9000},
          ],
        },
        {'id': '778', 'state': 'CANCELLED', 'godori': true},
        'x',
      ],
    });
    expect(r.mode, 'live');
    expect(r.more, true);
    expect(r.orders.length, 2);
    final a = r.orders.first;
    expect(a.total, 18000);
    expect(a.at, DateTime.utc(2026, 12, 12, 11, 30));
    expect(a.lines.single.options, ['ICE', '샷 추가×2']);
    expect(a.lines.single.amount, 9000);
    expect(r.orders[1].cancelled, true);
    expect(r.orders[1].godori, true);
    expect(r.orders[1].at, isNull);
    expect(r.orders[1].lines, isEmpty);
  });
}

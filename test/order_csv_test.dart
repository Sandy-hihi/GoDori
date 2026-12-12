import 'package:boardpad/services/toss_pos_service.dart';
import 'package:boardpad/utils/csv_layout.dart';
import 'package:boardpad/utils/order_csv.dart';
import 'package:flutter_test/flutter_test.dart';

// 362차: 관리자 웹 '주문 기록' CSV — 시간대 거르기·모양·열
void main() {
  // 한국 시간 2026-12-12(토) 19:30 = UTC 10:30
  final at = DateTime.utc(2026, 12, 12, 10, 30);

  test('시간대 거르기 (한국 시간, 밤을 넘는 시간대 포함)', () {
    expect(orderCsvInTime(at, 18 * 60, 22 * 60), true);
    expect(orderCsvInTime(at, 20 * 60, 22 * 60), false);
    expect(orderCsvInTime(DateTime.utc(2026, 12, 12, 16, 0), 22 * 60, 2 * 60), true); // 한국 01:00
    expect(orderCsvInTime(DateTime.utc(2026, 12, 12, 19, 0), 22 * 60, 2 * 60), false); // 한국 04:00
    expect(orderCsvInTime(at, 0, 24 * 60), true);
    expect(orderCsvDate(at), '2026-12-12');
    expect(orderCsvWeekday(at), '토');
    expect(orderCsvTime(at), '19:30');
  });

  test('패드 주문·패드 메뉴·포스 계산서·포스 메뉴 네 모양', () {
    final pad = [
      OrderCsvPad(at, 'o1', {
        'room': '#3',
        'items': ['아메리카노 (ICE) x 2'],
        'price': '7000',
        'status': 'completed',
        'notes': '추가사항 없음',
        'tossPos': {'state': 'sent', 'posOrderId': '777', 'tableTitle': '기본홀03'},
        'lines': [
          {
            'name': '아메리카노',
            'category': '커피',
            'basePrice': 3000,
            'quantity': 2,
            'options': [
              {'group': '온도', 'name': 'ICE', 'price': 500},
            ],
          },
        ],
      }),
      // 예전 주문(lines 없음) — items 글을 나눠서
      OrderCsvPad(at, 'o2', {'room': '#4', 'items': ['라면 x 1'], 'price': '4500', 'status': 'pending'}),
    ];
    const pos = [
      TossPosOrder(id: '777', state: 'COMPLETED', number: '12', godori: false, at: null, total: 18000, discount: 1000, lines: [
        TossPosLine('게임 이용 요금', 3, [], 12000),
        TossPosLine('아메리카노', 2, ['ICE'], 7000),
      ]),
    ];
    final layouts = orderCsvLayouts(pad: pad, pos: pos, roomLabel: (r) => '방$r', statusLabel: (d) => '${d['status']}');
    expect(layouts.map((l) => l.label), ['패드 주문 한 줄', '패드 메뉴 한 줄', '포스 계산서 한 줄', '포스 메뉴 한 줄']);

    final padCsv = layouts[0].build(csvDefaultColumnIds(layouts[0]));
    expect(padCsv.split('\r\n')[0], '﻿날짜,요일,시각,방,메뉴,메뉴 수,요청,금액,주문 상태,포스,포스 계산서 번호');
    expect(padCsv.split('\r\n')[1], '2026-12-12,토,19:30,방#3,아메리카노 (ICE) x 2,2,,7000,completed,포스 보냄,12');

    expect(layouts[1].count, 2);
    final itemCsv = layouts[1].build(csvDefaultColumnIds(layouts[1]));
    expect(itemCsv.split('\r\n')[1], '2026-12-12,토,19:30,방#3,커피,아메리카노,ICE,2,7000,completed');
    expect(itemCsv.split('\r\n')[2], '2026-12-12,토,19:30,방#4,,라면,,1,,pending'); // 예전 주문은 금액 모름

    final billCsv = layouts[2].build(csvDefaultColumnIds(layouts[2]));
    expect(billCsv.split('\r\n')[1], ',,,기본홀03,12,게임 이용 요금 x 3 / 아메리카노 (ICE) x 2,O,1000,18000,결제 완료');
    expect(layouts[3].count, 2);

    // 토스 연동 안 함 → 패드 모양만
    expect(orderCsvLayouts(pad: pad, pos: null, roomLabel: (r) => '$r', statusLabel: (d) => '').length, 2);
  });
}

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:boardpad/services/stock_live_service.dart';
import 'package:boardpad/services/stock_service.dart';
import 'package:boardpad/services/task_service.dart';

void main() {
  test('239차 재고: 지금 수량·부족', () {
    final it = StockItem.fromMap('cola', {'name': '콜라', 'unit': '캔', 'minQty': 24, 'qty': 10, 'alertOn': true});
    expect(it.qty, 10);
    expect(it.alertOn, isTrue);
    expect(it.low, isTrue);
    expect(StockItem.fromMap('x', {'name': 'x', 'minQty': 5}).low, isFalse); // 수량 모르면 부족 아님
    expect(StockItem.fromMap('y', {'name': 'y', 'qty': 5, 'minQty': 5}).low, isFalse);
  });

  test('239차 유통기한: 남은 날(한국 날짜)과 글', () {
    const e = Expiry(id: 'e', name: '바닐라 시럽', expires: '2026-12-05');
    final now = DateTime.utc(2026, 12, 2, 16, 0); // 한국 12-03 01:00
    expect(e.daysLeft(now), 2);
    expect(Expiry.dayLabel(2), 'D-2');
    expect(Expiry.dayLabel(0), '오늘까지');
    expect(Expiry.dayLabel(-3), '3일 지남');
    expect(e.expiresShort, '12/5');
    expect(const Expiry(id: 'x', name: 'x', expires: '모름').daysLeft(now), isNull);
  });

  test('239차 업무 → 재고 잇기 저장 모양', () {
    const t = TaskItem(id: 't', title: '슬리브 갈기', kind: TaskKind.number, unit: '개', stockItemId: 'sleeve', stockName: '슬리브');
    expect(t.linksStock, isTrue);
    expect(t.toMap()['stockItemId'], 'sleeve');
    expect(t.toMap()['stockMode'], 'use');
    final plain = t.copyWith(kind: TaskKind.plain);
    expect(plain.linksStock, isFalse);
    expect(plain.toMap().containsKey('stockItemId'), isFalse); // 숫자 입력이 아니면 안 남김
    expect(TaskItem.fromMap(t.toMap()).stockName, '슬리브');
  });

  test('239차 입출고 CSV — 바뀐 줄만, 입고/출고·조정 사유', () {
    final log = StockLog.fromMap('l', {
      'source': 'pad',
      'reason': 'in',
      'by': '매장 패드',
      'at': Timestamp.fromDate(DateTime.utc(2026, 12, 2, 12, 30)), // 한국 21:30
      'changes': [
        {'itemId': 'cola', 'name': '콜라', 'unit': '캔', 'mode': 'add', 'value': 24, 'before': 6, 'after': 30},
        {'itemId': 'cup', 'name': '컵', 'unit': '줄', 'mode': 'set', 'value': 5, 'before': 5, 'after': 5},
      ],
    });
    final lines = StockLiveService.logsCsv([log]).split('\r\n');
    expect(lines[0], '﻿시각,품목,단위,입출고,조정 사유,조정 개수,조정 전 재고,조정 후 재고,어디서,한 사람,메모');
    expect(lines[1], '2026-12-02 21:30,콜라,캔,입고,입고,24,6,30,매장 패드,매장 패드,');
    expect(lines.length, 3); // 같은 숫자(컵)는 빠짐 + 끝 빈 줄
    expect(StockReason.name('waste'), '폐기');
  });
}

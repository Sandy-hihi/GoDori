import 'package:boardpad/services/stock_service.dart';
import 'package:boardpad/services/task_service.dart';
import 'package:boardpad/widgets/stock_item_picker.dart';
import 'package:flutter_test/flutter_test.dart';

// 314차: 소분 품목에 재고 품목 잇기 + 재고 품목 검색
void main() {
  test('소분 업무: 재고를 이은 품목은 저장·읽기에서 그대로, 안 이은 품목은 이름만', () {
    const t = TaskItem(
      id: 'a',
      title: '시럽 소분',
      kind: TaskKind.expiry,
      products: ['바닐라 시럽', '우유'],
      stockMode: 'add',
      portions: [PortionLink('바닐라 시럽', 'it1', '바닐라 시럽(소분)')],
    );
    final m = t.toMap();
    expect(m['stockMode'], 'add');
    expect((m['portions'] as List).length, 1);
    final back = TaskItem.fromMap(m);
    expect(back.products, ['바닐라 시럽', '우유']);
    expect(back.portionFor('바닐라 시럽')!.stockItemId, 'it1');
    expect(back.portionFor('우유'), isNull);
    expect(back.stockMode, 'add');
  });

  test('예전 소분 업무(재고 연결 없음)는 그대로 읽히고, 연결 없으면 stockMode를 안 씀', () {
    final back = TaskItem.fromMap({'id': 'b', 'title': '소분', 'kind': 'expiry', 'products': ['우유']});
    expect(back.portions, isEmpty);
    expect(back.toMap().containsKey('portions'), isFalse);
    expect(back.toMap().containsKey('stockMode'), isFalse);
  });

  test('숫자 입력 업무는 예전처럼 use·set, 소분이 아니면 portions를 안 씀', () {
    final n = TaskItem.fromMap({'id': 'c', 'title': '슬리브', 'kind': 'number', 'stockItemId': 'x', 'stockName': '슬리브', 'stockMode': 'use'});
    expect(n.stockMode, 'use');
    expect(n.toMap().containsKey('portions'), isFalse);
  });

  test('재고 품목 검색: 이름·초성·분류', () {
    const e = StockItem(id: '1', name: '펩시 제로 라임', category: '냉장고/창고');
    expect(stockItemMatches(e, '펩시'), isTrue);
    expect(stockItemMatches(e, 'ㅍㅅ'), isTrue);
    expect(stockItemMatches(e, '제로라임'), isTrue);
    expect(stockItemMatches(e, '냉장고'), isTrue);
    expect(stockItemMatches(e, '콜라'), isFalse);
    expect(stockItemMatches(e, ''), isTrue);
  });

  test('317차 재고 품목 묶기: 분류별로 묶고 분류 안은 순서·이름, 검색·분류 필터', () {
    const items = [
      StockItem(id: '1', name: '펩시', category: '음료', order: 2),
      StockItem(id: '2', name: '콜라', category: '음료', order: 1),
      StockItem(id: '3', name: '종이컵', category: '소모품'),
      StockItem(id: '4', name: '메모', category: ''),
    ];
    final g = groupPickItems(items);
    expect(g.map((e) => e.name).toList(), ['기타', '소모품', '음료']);
    expect(g.last.items.map((e) => e.id).toList(), ['2', '1']);
    expect(groupPickItems(items, category: '음료').length, 1);
    expect(groupPickItems(items, query: 'ㅈㅇㅋ').single.items.single.id, '3');
    expect(stockPickCategories(items).map((e) => '${e.name}${e.count}').toList(), ['기타1', '소모품1', '음료2']);
  });

  test('317차 완료 유형: 직접 만든 유형은 할 일에 복사돼 저장·읽기, 카드는 8개까지', () {
    const type = TaskType(
      id: 't1',
      label: '온도 기록',
      icon: 'thermo',
      notify: true,
      fields: [
        TaskField(key: 'f1', label: '온도는?', type: 'number', unit: '도', stockItemId: 's1', stockName: '얼음', stockMode: 'add'),
        TaskField(key: 'f2', label: '상태', type: 'choice', options: ['좋음', '나쁨'], required: false),
      ],
    );
    final t = TaskItem(id: 'a', title: '냉장고 점검', kind: TaskKind.custom, typeId: type.id, typeLabel: type.label, typeIcon: type.icon, fields: type.fields, notify: true);
    final back = TaskItem.fromMap(t.toMap());
    expect(back.isCustom, isTrue);
    expect(back.kindLabel, '온도 기록');
    expect(back.notify, isTrue);
    expect(back.fields[0].stockMode, 'add');
    expect(back.fields[0].unit, '도');
    expect(back.fields[1].options, ['좋음', '나쁨']);
    expect(back.fields[1].required, isFalse);
    // 모르는 유형 글자는 그냥 완료로
    expect(TaskItem.fromMap({'id': 'x', 'title': 'x', 'kind': 'zzz'}).kind, TaskKind.plain);

    var c = const TaskKindConfig(custom: [type]);
    expect(c.visibleCount, 5);
    expect(c.canAddCustom, isTrue);
    c = TaskKindConfig(hidden: const {TaskKind.confirm}, labels: const {TaskKind.plain: '바로 완료'}, custom: [for (var i = 0; i < 5; i++) type]);
    expect(c.visibleCount, 8);
    expect(c.canAddCustom, isFalse);
    expect(c.labelOf(TaskKind.plain), '바로 완료');
    expect(c.labelOf(TaskKind.number), '숫자 입력');
    final re = TaskKindConfig.fromMap(c.toMap());
    expect(re.hidden, {TaskKind.confirm});
    expect(re.custom.length, 5);
  });
}

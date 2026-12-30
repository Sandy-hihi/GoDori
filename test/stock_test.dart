import 'package:flutter_test/flutter_test.dart';
import 'package:boardpad/services/stock_live_service.dart';
import 'package:boardpad/services/stock_service.dart';
import 'package:boardpad/stock/stock_app.dart';

// 148차 재고관리 — 화면 없는 계산
void main() {
  const cola = StockItem(id: 'a', name: '콜라', category: '음료', unit: '캔', order: 20, minQty: 24);
  const cup = StockItem(id: 'b', name: '종이컵', category: '소모품', unit: '줄', order: 10, minQty: 5);
  const cider = StockItem(id: 'c', name: '사이다', category: '음료', unit: '캔', order: 30);

  test('442차 로트: 읽기(이상한 값 버림·날짜 순)·유통기한 모름·유통기한 목록 합치기', () {
    final it = StockItem.fromMap('m', {
      'name': '우유', 'unit': '팩', 'qty': 9,
      'lots': [{'exp': '2027-03-31', 'qty': 4}, {'exp': '2026-12-31', 'qty': 2}, {'exp': '2027-01-01', 'qty': 0}, 'x'],
    });
    expect(it.lots.map((l) => l.exp).toList(), ['2026-12-31', '2027-03-31']);
    expect(it.unknownQty, 3);
    expect(cola.lots, isEmpty);
    expect(cola.unknownQty, 0);
    const old = Expiry(id: 'e', name: '소분', expires: '2027-01-15');
    final m = Expiry.merged([old], [it, cola]);
    expect(m.map((e) => e.expires).toList(), ['2026-12-31', '2027-01-15', '2027-03-31']);
    expect(m.first.qty, '2팩');
    expect(m.first.daysLeft(DateTime.utc(2026, 12, 30, 16)), 0); // 한국 12/31 01시
    expect(const StockChange('m', 'add', 2, expires: '2027-01-01').toMap()['expires'], '2027-01-01');
    expect(const StockChange('m', 'add', 2).toMap().containsKey('expires'), false);
  });

  test('446차 소분 쓰는 상품: 빠른 유통기한·품절·부족·조사 줄·이력 줄', () {
    final it = StockItem.fromMap('ck', {
      'name': '치킨', 'unit': '개', 'qty': 5, 'minQty': 3, 'split': true, 'packQty': 3, 'packUnit': '봉', 'packMin': 4,
      'lots': [{'id': 'b', 'exp': '2027-01-20', 'on': '2026-12-30', 'qty': 5}],
      'packs': [{'id': 'p2', 'exp': '2027-01-31', 'on': '2026-12-02', 'qty': 1}, {'id': 'p1', 'exp': '2027-01-31', 'on': '2026-12-01', 'qty': 1}, {'id': 'p0', 'exp': '', 'on': '2026-12-03', 'qty': 1}],
    });
    expect(it.packs.map((l) => l.id).toList(), ['p0', 'p1', 'p2']);
    expect(it.firstExp, '2027-01-20');
    expect(it.low, isTrue); // 소분 전 3 < 4
    expect(it.soldOut, isFalse);
    expect(it.unknownPack, 0);
    expect(it.nextPackExp('2026-12-30'), ''); // 날짜 안 적은 것부터 뜯음
    final old2 = StockItem.fromMap('l', {'name': 'l', 'split': true, 'packQty': 2, 'packs': [{'id': 'a', 'exp': '2026-12-01', 'qty': 1}, {'id': 'b', 'exp': '2027-01-31', 'qty': 1}]});
    expect(old2.nextPackExp('2026-12-30'), '2027-01-31'); // 지난 봉지는 맨 나중
    expect(old2.nextPackExp('2027-03-01'), '2026-12-01');
    expect(StockItem.fromMap('x', {'name': 'x', 'split': true, 'qty': 0, 'packQty': 0}).soldOut, isTrue);
    expect(StockItem.fromMap('x', {'name': 'x'}).soldOut, isFalse); // 아직 모름 = 빈칸
    expect(stockCountRows([cola, it]).map((e) => e.id).toList(), ['a', 'ck__pack', 'ck']);
    final ch = StockChange.fromCounts({'ck__pack': 2, 'ck': 7}).map((c) => c.toMap()).toList();
    expect(ch[0], {'itemId': 'ck', 'mode': 'set', 'value': 2, 'of': 'pack'});
    expect(ch[1], {'itemId': 'ck', 'mode': 'set', 'value': 7});
    final rows = StockLotRow.build(const [
      StockLotRecord('p2', true, '2027-01-31', '2026-12-02', 2, null, ''),
      StockLotRecord('gone', true, '2027-01-31', '2026-11-01', 4, null, ''),
    ], [const StockLot('2027-01-31', 1, id: 'p2', on: '2026-12-02'), const StockLot('2027-02-01', 3, id: 'old', on: '')]);
    expect(rows.map((r) => (r.id, r.qty0, r.left, r.soldOut)).toList(), [('p2', 2, 1, false), ('gone', 4, 0, true), ('old', null, 3, false)]);
    expect(StockLiveService.itemsCsv([it]).split('\r\n').length, 6); // 머리 + 소분 전 3 + 소분 1 + 끝 빈 줄
  });

  test('정렬·카테고리 묶기: 순서대로, 카테고리는 첫 항목 순서', () {
    final g = groupStockItems([cola, cider, cup]);
    expect(g.map((e) => e.key).toList(), ['소모품', '음료']);
    expect(g[1].value.map((e) => e.name).toList(), ['콜라', '사이다']);
    expect(const StockItem(id: 'x', name: 'x').categoryLabel, '기타');
  });

  test('278차 끌어서 순서 바꾸기: 그 카테고리 order 값만 다시 나눔', () {
    const fanta = StockItem(id: 'd', name: '환타', category: '음료', unit: '캔', order: 40);
    final g = groupStockItems([cola, cider, cup, fanta]); // 소모품[컵 10], 음료[콜라 20, 사이다 30, 환타 40]
    // 환타(2)를 맨 위(0)로 → 환타 20, 콜라 30, 사이다 40 (컵은 그대로)
    expect(reorderStockItems(g, 1, 2, 0), {'d': 20, 'a': 30, 'c': 40});
    // 콜라(0)를 맨 아래(빼고 난 목록 기준 2)로 → 사이다 20, 환타 30, 콜라 40
    expect(reorderStockItems(g, 1, 0, 2), {'c': 20, 'd': 30, 'a': 40});
    expect(reorderStockItems(g, 1, 1, 1), isEmpty);
    expect(reorderStockItems(g, 5, 0, 1), isEmpty);
    expect(reorderStockItems(g, 1, 0, 9), isEmpty);
  });

  test('278차 order가 겹친 예전 데이터: 화면 순서 전체를 0,10,20…으로', () {
    const a = StockItem(id: 'a', name: '가', category: '음료', order: 0);
    const b = StockItem(id: 'b', name: '나', category: '음료', order: 0);
    const c = StockItem(id: 'c', name: '다', category: '소모품', order: 5);
    final g = groupStockItems([a, b, c]); // 음료[가 0, 나 0], 소모품[다 5]
    expect(reorderStockItems(g, 0, 1, 0), {'a': 10, 'c': 20}); // 나는 이미 0이라 안 씀
  });

  test('숫자 글자·차이·부족', () {
    expect(stockNum(3.0), '3');
    expect(stockNum(2.5), '2.5');
    expect(stockNum(1234), '1,234');
    expect(stockNum(-1500), '-1,500');
    expect(stockNum(null), '-');
    expect(stockDiffText(10, 7), '+3');
    expect(stockDiffText(5, 7), '-2');
    expect(stockDiffText(5, 5), '0');
    expect(stockDiffText(5, null), isNull);
    expect(stockLow(3, 5), isTrue);
    expect(stockLow(5, 5), isFalse);
    expect(stockLow(null, 5), isFalse);
    expect(stockLow(3, null), isFalse);
  });

  test('입력 글자 읽기', () {
    expect(parseStockInput('').value, isNull);
    expect(parseStockInput('').ok, isTrue);
    expect(parseStockInput('12').value, 12);
    expect(parseStockInput('1,200').value, 1200);
    expect(parseStockInput('2.5').value, 2.5);
    expect(parseStockInput('3.').value, 3);
    expect(parseStockInput('-1').ok, isFalse);
    expect(parseStockInput('abc').ok, isFalse);
    expect(parseStockInput('1.234').ok, isFalse);
    expect(parseStockInput('12345678').ok, isFalse);
  });

  test('한꺼번에 추가 글', () {
    final rows = parseStockBulk('// 메모\n# 음료 냉장고\n콜라 | 캔 | 24\n사이다\n\n# 소모품\n종이컵 | 줄 | 5\n물티슈 | | x');
    expect(rows.length, 4);
    expect(rows[0].name, '콜라');
    expect(rows[0].category, '음료 냉장고');
    expect(rows[0].unit, '캔');
    expect(rows[0].minQty, 24);
    expect(rows[1].unit, '개');
    expect(rows[1].minQty, isNull);
    expect(rows[2].category, '소모품');
    expect(rows[3].unit, '개');
    expect(rows[3].minQty, isNull);
  });

  test('직전 끝난 조사·엑셀용 표', () {
    const done1 = StockCount(id: 'd1', title: '1차', status: 'done', counts: {'a': 20, 'b': 6});
    const open = StockCount(id: 'o', title: '2차', status: 'open', counts: {'a': 10});
    const done0 = StockCount(id: 'd0', title: '0차', status: 'done', counts: {'a': 30});
    final recent = [open, done1, done0];
    expect(previousDoneCount(recent, open)?.id, 'd1');
    expect(previousDoneCount(recent, done1)?.id, 'd0');
    expect(previousDoneCount(recent, done0), isNull);

    final table = stockCountTable(open, [cola, cup, cider], previous: done1).trim().split('\n');
    expect(table.first, '카테고리\t항목\t단위\t수량\t적정 재고\t직전\t차이');
    expect(table, contains('음료\t콜라\t캔\t10\t24\t20\t-10'));
    expect(table, contains('소모품\t종이컵\t줄\t\t5\t6\t'));
    // 지운 항목도 기록에 있으면 이름(끝낼 때 저장한 이름)으로
    const withGone = StockCount(id: 'g', title: 'g', status: 'done', counts: {'z': 3}, items: {'z': {'name': '옛 항목', 'unit': '병', 'category': '창고'}});
    expect(stockCountTable(withGone, [cola]), contains('창고\t옛 항목\t병\t3'));
  });

  test('조사 제목·시간', () {
    expect(stockCountTitle(DateTime(2026, 11, 24)), '11월 24일 (화) 재고 조사');
    expect(stockTime(DateTime(2026, 11, 24, 9, 5)), '11/24 09:05');
  });

  test('재고 앱 로그인 표시: 직원·사장님만, 패드·관리자 토큰은 아님', () {
    // 247차: 직원은 개인 아이디(staff)가 있어야 — 예전 공용(partner) 로그인은 다시 로그인
    expect(StockAuth.sessionFromClaims({'stock': true, 'staff': 'kim', 'store': 'platform6'})?.owner, isFalse);
    expect(StockAuth.sessionFromClaims({'stock': true, 'staff': 'kim', 'store': 'platform6'})?.user, 'kim');
    expect(StockAuth.sessionFromClaims({'stock': true, 'store': 'platform6'}), isNull);
    expect(StockAuth.sessionFromClaims({'stock': true, 'admin': true, 'store': 'platform6'})?.owner, isTrue);
    expect(StockAuth.sessionFromClaims({'admin': true, 'store': 'platform6'}), isNull);
    expect(StockAuth.sessionFromClaims({'pad': true, 'room': 3, 'store': 'platform6'}), isNull);
    expect(StockAuth.sessionFromClaims({'stock': true, 'store': 'BAD ID'}), isNull);
    expect(StockAuth.sessionFromClaims(null), isNull);
  });
}

import 'package:flutter_test/flutter_test.dart';

import 'package:boardpad/services/task_service.dart';

void main() {
  test('326차 완료 기록: 재고 앱 개인 아이디(doneById) 읽기 — 없으면 빈 글자(패드·사장님 기록)', () {
    final a = TaskLog.fromMap('1', {'date': '2026-12-11', 'shiftId': 's', 'taskId': 't', 'doneBy': '민수', 'doneById': 'minsu', 'status': 'done'});
    final b = TaskLog.fromMap('2', {'date': '2026-12-11', 'shiftId': 's', 'taskId': 't', 'doneBy': '사장님'});
    final c = TaskLog.fromMap('3', {'doneById': 7});
    expect(a.doneById, 'minsu');
    expect(b.doneById, '');
    expect(c.doneById, '');
  });

  test('326차 latestDone: 취소한 기록은 빼고 할 일마다 마지막 완료만', () {
    final logs = [
      TaskLog.fromMap('1', {'shiftId': 's', 'taskId': 'a', 'status': 'cancelled'}),
      TaskLog.fromMap('2', {'shiftId': 's', 'taskId': 'a', 'status': 'done', 'doneBy': '민수'}),
      TaskLog.fromMap('3', {'shiftId': 'other', 'taskId': 'b', 'status': 'done'}),
    ];
    final m = TaskService.latestDone(logs, 's');
    expect(m.keys, ['a']);
    expect(m['a']!.id, '2');
  });
}

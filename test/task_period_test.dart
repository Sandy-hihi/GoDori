import 'package:flutter_test/flutter_test.dart';

import 'package:boardpad/services/task_service.dart';

TaskLog log(String id, String task, String date, {String status = 'done', int min = 0}) => TaskLog.fromMap(id, {
      'date': date,
      'shiftId': 's',
      'taskId': task,
      'status': status,
    });

void main() {
  // 2026-12-12 토요일, 12-13 일요일, 12-14 월요일
  test('366차 주기: 저장·읽기 (매일은 저장 안 함, 잘못된 값은 매일/7일로)', () {
    const day = TaskItem(id: 'a', title: '청소');
    expect(day.toMap().containsKey('period'), isFalse);
    const week = TaskItem(id: 'b', title: '유리창', period: TaskPeriod.week);
    expect(week.toMap()['period'], 'week');
    expect(TaskItem.fromMap(week.toMap()).period, 'week');
    const n = TaskItem(id: 'c', title: '냉장고', period: TaskPeriod.days, periodDays: 3);
    final back = TaskItem.fromMap(n.toMap());
    expect(back.period, 'days');
    expect(back.periodDays, 3);
    final bad = TaskItem.fromMap({'id': 'd', 'title': 'x', 'period': 'year', 'periodDays': 99});
    expect(bad.period, 'day');
    expect(bad.periodDays, 7);
    expect(week.periodLabel, '이번 주 안에');
    expect(n.periodLabel, '3일 안에');
  });

  test('366차 windowStart: 이번 주는 월요일부터, N일은 오늘 포함 N일', () {
    const week = TaskItem(id: 'b', title: 'w', period: TaskPeriod.week);
    expect(week.windowStart('2026-12-13'), '2026-12-07'); // 일요일 → 그 주 월요일
    expect(week.windowStart('2026-12-14'), '2026-12-14'); // 월요일은 그날부터 새 주
    const n = TaskItem(id: 'c', title: 'n', period: TaskPeriod.days, periodDays: 3);
    expect(n.windowStart('2026-12-13'), '2026-12-11');
    const day = TaskItem(id: 'a', title: 'd');
    expect(day.windowStart('2026-12-13'), '2026-12-13');
  });

  test('366차 latestDoneIn: 토요일 완료가 일요일에도 이어지고, 하루짜리는 이어지지 않음', () {
    const shift = TaskShift(id: 's', name: '주말', tasks: [
      TaskItem(id: 'w', title: '유리창', period: TaskPeriod.week),
      TaskItem(id: 'd', title: '청소'),
      TaskItem(id: 'n', title: '냉장고', period: TaskPeriod.days, periodDays: 2),
    ]);
    final logs = [
      log('1', 'w', '2026-12-12'),
      log('2', 'd', '2026-12-12'),
      log('3', 'n', '2026-12-12'),
    ];
    final sun = TaskService.latestDoneIn(logs, shift, '2026-12-13');
    expect(sun.keys.toSet(), {'w', 'n'});
    final mon = TaskService.latestDoneIn(logs, shift, '2026-12-14'); // 새 주 · 2일 지남
    expect(mon, isEmpty);
    // 취소한 기록은 안 셈
    final cancelled = [log('4', 'w', '2026-12-12', status: 'cancelled')];
    expect(TaskService.latestDoneIn(cancelled, shift, '2026-12-13'), isEmpty);
    // 다른 날(미래) 기록은 안 셈
    expect(TaskService.latestDoneIn([log('5', 'd', '2026-12-14')], shift, '2026-12-13'), isEmpty);
  });

  test('368차 요일 고정·이번만: 저장·읽기와 그날 나오는 할 일', () {
    // 2026-12-09 수요일, 12-13 일요일, 12-14 월요일
    const wed = TaskItem(id: 'w', title: '수요일만', weekdays: [3]);
    expect(TaskItem.fromMap(wed.toMap()).weekdays, [3]);
    expect(wed.visibleOn('2026-12-09'), isTrue);
    expect(wed.visibleOn('2026-12-10'), isFalse);
    const all = TaskItem(id: 'a', title: '매일');
    expect(all.toMap().containsKey('weekdays'), isFalse);
    expect(all.toMap().containsKey('repeat'), isFalse);
    expect(all.visibleOn('2026-12-10'), isTrue);

    // 이번만 — 이번 주(저장한 수요일 → 일요일까지)
    const once = TaskItem(id: 'o', title: '이번 주만', period: TaskPeriod.week, repeat: false, startDate: '2026-12-09');
    final back = TaskItem.fromMap(once.toMap());
    expect(back.repeat, isFalse);
    expect(back.startDate, '2026-12-09');
    expect(once.lastDate, '2026-12-13');
    expect(once.visibleOn('2026-12-08'), isFalse); // 저장하기 전 날
    expect(once.visibleOn('2026-12-13'), isTrue);
    expect(once.visibleOn('2026-12-14'), isFalse);
    expect(once.expiredOn('2026-12-14'), isTrue);
    // 이번만 — 하루 · N일
    const oneDay = TaskItem(id: 'd', title: '하루', repeat: false, startDate: '2026-12-09');
    expect(oneDay.lastDate, '2026-12-09');
    const three = TaskItem(id: 'n', title: '3일', period: TaskPeriod.days, periodDays: 3, repeat: false, startDate: '2026-12-09');
    expect(three.lastDate, '2026-12-11');
    expect(three.visibleOn('2026-12-12'), isFalse);
    // 반복이면 끝이 없음
    expect(all.lastDate, isNull);
    expect(all.expiredOn('2030-01-01'), isFalse);

    const shift = TaskShift(id: 's', name: '주말', tasks: [wed, once, all]);
    expect(shift.forDate('2026-12-09').tasks.map((t) => t.id), ['w', 'o', 'a']);
    expect(shift.forDate('2026-12-14').tasks.map((t) => t.id), ['a']);
  });
}

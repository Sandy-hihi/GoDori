import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:boardpad/services/task_service.dart';

/// 한국 시각 → 그 순간(UTC)
DateTime k(int y, int m, int d, int h, int min) => DateTime.utc(y, m, d, h, min).subtract(const Duration(hours: 9));

void main() {
  // 2026-12-05 = 토요일, 12-07 = 월요일
  const open = TaskShift(id: 'open', name: '주말 오픈', days: [6, 7], start: '11:00', end: '17:00');
  const close = TaskShift(id: 'close', name: '주말 마감', days: [6, 7], start: '17:00', end: '02:00', order: 1);

  test('237차 업무: 지금 타임과 업무 날짜(자정 넘는 마감은 전날)', () {
    expect(open.activeDate(k(2026, 12, 5, 12, 0)), DateTime.utc(2026, 12, 5));
    expect(open.activeDate(k(2026, 12, 5, 17, 0)), isNull); // 끝 시각은 빼고
    expect(close.overnight, isTrue);
    expect(close.activeDate(k(2026, 12, 5, 23, 0)), DateTime.utc(2026, 12, 5));
    expect(close.activeDate(k(2026, 12, 6, 1, 30)), DateTime.utc(2026, 12, 5)); // 일요일 새벽 = 토요일 마감
    expect(close.activeDate(k(2026, 12, 8, 1, 30)), isNull); // 화요일 새벽 — 월요일 마감 없음
    expect(close.activeDate(k(2026, 12, 7, 1, 30)), DateTime.utc(2026, 12, 6)); // 월요일 새벽 = 일요일 마감
    final cur = TaskService.currentShift([open, close], k(2026, 12, 6, 0, 30));
    expect(cur!.$1.id, 'close');
    expect(dateKey(cur.$2), '2026-12-05');
    expect(TaskService.currentShift([open, close], k(2026, 12, 7, 12, 0)), isNull);
  });

  test('237차 업무: 요일 글', () {
    expect(open.daysText, '주말');
    expect(const TaskShift(id: 'a', name: 'a', days: [1, 2, 3, 4, 5]).daysText, '평일');
    expect(const TaskShift(id: 'a', name: 'a').daysText, '매일');
    expect(const TaskShift(id: 'a', name: 'a', days: [1, 3]).daysText, '월·수');
  });

  test('237차 업무: 할 일 저장 모양 — 유형에 맞는 칸만', () {
    const t = TaskItem(id: 't1', title: '슬리브 갈기', kind: TaskKind.number, question: '몇 개?', unit: '개', confirmText: '안 씀');
    expect(t.toMap(), {'id': 't1', 'title': '슬리브 갈기', 'kind': 'number', 'question': '몇 개?', 'unit': '개'});
    final back = TaskShift.fromMap('s', {
      'name': '평일 마감',
      'days': [5, 1, 9],
      'start': '25:00',
      'end': '01:00',
      'tasks': [t.toMap(), {'id': 'x', 'title': '이상한 유형', 'kind': 'zzz'}],
    });
    expect(back.days, [1, 5]);
    expect(back.start, '09:00'); // 잘못된 시각은 기본값
    expect(back.tasks[1].kind, TaskKind.plain);
  });

  test('237차 업무: 마지막 완료(취소 빼고)와 요약·CSV', () {
    TaskLog log(String id, String task, int min, {String status = 'done', Map<String, dynamic> extra = const {}}) =>
        TaskLog.fromMap(id, {
          'date': '2026-12-05',
          'shiftId': 'open',
          'shiftName': '주말 오픈',
          'taskId': task,
          'title': task == 't1' ? '슬리브 갈기' : '시럽 소분',
          'kind': task == 't1' ? 'number' : 'expiry',
          'doneBy': '도유석',
          'doneAt': Timestamp.fromDate(k(2026, 12, 5, 12, min)),
          'status': status,
          ...extra,
        });
    final logs = [
      log('a', 't1', 0, extra: {'value': 12, 'unit': '개'}),
      log('b', 't1', 10, status: 'cancelled', extra: {'value': 99}),
      log('c', 't2', 5, extra: {
        'items': [
          {'name': '바닐라 시럽', 'qty': '2병', 'expires': '2026-12-12'},
        ],
      }),
    ];
    final done = TaskService.latestDone(logs, 'open');
    expect(done['t1']!.id, 'a');
    expect(done['t1']!.summary, '12개');
    expect(done['t2']!.summary, '바닐라 시럽 2병 ~12/12');
    expect(TaskService.latestDone(logs, 'close'), isEmpty);
    final lines = TaskService.csv(logs).split('\r\n');
    expect(lines[0], '﻿업무 날짜,타임,할 일,유형,한 사람,완료 시각,입력,상태');
    expect(lines[1], '2026-12-05,주말 오픈,슬리브 갈기,숫자 입력,도유석,2026-12-05 12:00,12개,완료');
    expect(lines[2], '2026-12-05,주말 오픈,슬리브 갈기,숫자 입력,도유석,2026-12-05 12:10,99,취소');
  });
}

import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:boardpad/services/stock_live_service.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/usage_meter.dart';
import 'package:boardpad/utils/csv_export.dart';

/// 237차 업무 분배 (claude/매장패드-업그레이드-계획.md 3단계)
/// - stores/{매장}/taskShifts/{id} = 알바 타임 하나 + 그 타임의 할 일 목록
///     { name, days: [1..7](월=1·일=7), start: 'HH:mm', end: 'HH:mm', order, tasks: [ {id, title, memo, kind, ...} ], updatedAt }
///   (타임은 몇 개뿐이라 문서 하나에 할 일까지 — 패드가 읽는 문서 수가 적게)
/// - settings/staff = { names: [...] } 쓰는 직원 이름 (완료할 때 고름) — 247차부터 서버가 members와 같이 씀(staff_service.dart)
/// - stores/{매장}/taskLogs/{자동 ID} = 완료 기록
///     { date: 'YYYY-MM-DD'(업무 날짜 — 자정 넘는 마감은 전날), shiftId, shiftName, taskId, title, kind,
///       value?, unit?, note?, items?: [ {name, qty, expires} ], doneBy, doneAt, status: 'done'|'cancelled', cancelledAt? }
/// - 운영자가 허용한 매장(features.tasks)만 (firestore.rules '업무 분배'). 기록은 지우지 않음 — 잘못 누르면 '취소' 표시
/// - 239차: number 유형에 재고 품목을 이으면(stockItemId) 완료 때 재고 '지금 수량'을 바꿈 — stockMode 'use' 쓴 만큼 빼기 / 'set' 그 숫자로
///   expiry 유형으로 적은 품목은 유통기한 목록(expiries)에도 같이 올라감

/// 완료 유형
class TaskKind {
  static const plain = 'plain'; // 그냥 완료
  static const confirm = 'confirm'; // 확인 문구 창 ("토스에도 적었나요?")
  static const number = 'number'; // 숫자 입력 ("슬리브 몇 개 갈았나요?")
  static const expiry = 'expiry'; // 소분 — 품목·개수·유통기한
  static const all = [plain, confirm, number, expiry];
  static const names = {
    plain: '그냥 완료',
    confirm: '확인 문구',
    number: '숫자 입력',
    expiry: '유통기한 입력(소분)',
  };
  static const help = {
    plain: '[완료]만 누르면 끝나요.',
    confirm: '[완료]를 누르면 확인 문구가 떠요. 예: 토스 포스에도 재고를 적었나요?',
    number: '[완료]를 누르면 숫자를 입력해요. 예: 슬리브 몇 개 갈았나요? (개)',
    expiry: '[완료]를 누르면 소분한 품목·개수·유통기한을 적어요.',
  };
}

class TaskItem {
  final String id;
  final String title;
  final String memo;
  final String kind;
  final String confirmText; // confirm
  final String question; // number
  final String unit; // number
  final List<String> products; // expiry — 미리 적어 둔 품목(고르기만 하면 되게)
  final String stockItemId; // 239차 number — 이은 재고 품목 ('' = 안 이음)
  final String stockName; // 그 품목 이름(관리자 화면 표시용)
  final String stockMode; // 'use' 쓴 만큼 빼기 | 'set' 지금 수량으로

  const TaskItem({
    required this.id,
    required this.title,
    this.memo = '',
    this.kind = TaskKind.plain,
    this.confirmText = '',
    this.question = '',
    this.unit = '',
    this.products = const [],
    this.stockItemId = '',
    this.stockName = '',
    this.stockMode = 'use',
  });

  bool get linksStock => kind == TaskKind.number && stockItemId.isNotEmpty;

  factory TaskItem.fromMap(Map<String, dynamic> m) {
    String s(Object? v) => v is String ? v : '';
    final kind = s(m['kind']);
    return TaskItem(
      id: s(m['id']),
      title: s(m['title']),
      memo: s(m['memo']),
      kind: TaskKind.all.contains(kind) ? kind : TaskKind.plain,
      confirmText: s(m['confirmText']),
      question: s(m['question']),
      unit: s(m['unit']),
      products: (m['products'] is List) ? [for (final p in m['products'] as List) if (p is String && p.isNotEmpty) p] : const [],
      stockItemId: s(m['stockItemId']),
      stockName: s(m['stockName']),
      stockMode: s(m['stockMode']) == 'set' ? 'set' : 'use',
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        if (memo.isNotEmpty) 'memo': memo,
        'kind': kind,
        if (kind == TaskKind.confirm && confirmText.isNotEmpty) 'confirmText': confirmText,
        if (kind == TaskKind.number && question.isNotEmpty) 'question': question,
        if (kind == TaskKind.number && unit.isNotEmpty) 'unit': unit,
        if (kind == TaskKind.expiry && products.isNotEmpty) 'products': products,
        if (kind == TaskKind.number && stockItemId.isNotEmpty) ...{
          'stockItemId': stockItemId,
          'stockName': stockName,
          'stockMode': stockMode,
        },
      };

  TaskItem copyWith({
    String? title,
    String? memo,
    String? kind,
    String? confirmText,
    String? question,
    String? unit,
    List<String>? products,
    String? stockItemId,
    String? stockName,
    String? stockMode,
  }) =>
      TaskItem(
        id: id,
        title: title ?? this.title,
        memo: memo ?? this.memo,
        kind: kind ?? this.kind,
        confirmText: confirmText ?? this.confirmText,
        question: question ?? this.question,
        unit: unit ?? this.unit,
        products: products ?? this.products,
        stockItemId: stockItemId ?? this.stockItemId,
        stockName: stockName ?? this.stockName,
        stockMode: stockMode ?? this.stockMode,
      );

  String get confirmShown => confirmText.isNotEmpty ? confirmText : '다 했나요?';
  String get questionShown => question.isNotEmpty ? question : '몇 개인가요?';
}

class TaskShift {
  final String id;
  final String name;
  final List<int> days; // 1(월)~7(일)
  final String start; // 'HH:mm'
  final String end;
  final int order;
  final List<TaskItem> tasks;

  const TaskShift({
    required this.id,
    required this.name,
    this.days = const [1, 2, 3, 4, 5, 6, 7],
    this.start = '09:00',
    this.end = '18:00',
    this.order = 0,
    this.tasks = const [],
  });

  static const dayNames = ['월', '화', '수', '목', '금', '토', '일'];

  factory TaskShift.fromMap(String id, Map<String, dynamic> m) {
    String s(Object? v, String d) => v is String && TaskShift.timeOk(v) ? v : d;
    final days = <int>[
      for (final d in (m['days'] is List ? m['days'] as List : const []))
        if (d is int && d >= 1 && d <= 7) d,
    ]..sort();
    return TaskShift(
      id: id,
      name: m['name'] is String ? m['name'] as String : '',
      days: days,
      start: s(m['start'], '09:00'),
      end: s(m['end'], '18:00'),
      order: m['order'] is int ? m['order'] as int : 0,
      tasks: [
        for (final t in (m['tasks'] is List ? m['tasks'] as List : const []))
          if (t is Map) TaskItem.fromMap(Map<String, dynamic>.from(t)),
      ],
    );
  }

  Map<String, dynamic> toMap() => {
        'name': name,
        'days': days,
        'start': start,
        'end': end,
        'order': order,
        'tasks': [for (final t in tasks) t.toMap()],
      };

  TaskShift copyWith({String? name, List<int>? days, String? start, String? end, int? order, List<TaskItem>? tasks}) => TaskShift(
        id: id,
        name: name ?? this.name,
        days: days ?? this.days,
        start: start ?? this.start,
        end: end ?? this.end,
        order: order ?? this.order,
        tasks: tasks ?? this.tasks,
      );

  static bool timeOk(String v) => RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(v);
  static int minutes(String hm) => int.parse(hm.substring(0, 2)) * 60 + int.parse(hm.substring(3, 5));

  /// 자정을 넘는 타임(예: 18:00~02:00)
  bool get overnight => minutes(end) <= minutes(start);

  /// '월·수·금' / '매일' / '주말' / '평일'
  String get daysText {
    final s = days.toSet();
    if (s.length == 7) return '매일';
    if (s.length == 5 && s.containsAll([1, 2, 3, 4, 5])) return '평일';
    if (s.length == 2 && s.containsAll([6, 7])) return '주말';
    if (s.isEmpty) return '요일 없음';
    return [for (final d in days) dayNames[d - 1]].join('·');
  }

  /// 한국 시간 now에 이 타임이 진행 중이면 그 '업무 날짜'(자정 넘는 마감은 전날), 아니면 null
  DateTime? activeDate(DateTime now) {
    final k = kst(now);
    final m = k.hour * 60 + k.minute;
    final st = minutes(start), en = minutes(end);
    final today = DateTime.utc(k.year, k.month, k.day);
    if (!overnight) return (days.contains(k.weekday) && m >= st && m < en) ? today : null;
    if (m >= st && days.contains(k.weekday)) return today;
    final yesterday = today.subtract(const Duration(days: 1));
    if (m < en && days.contains(yesterday.weekday)) return yesterday;
    return null;
  }
}

/// 한국 시간으로 바꾼 시각(연·월·일·시·분만 씀)
DateTime kst(DateTime t) => t.toUtc().add(const Duration(hours: 9));

String dateKey(DateTime kstDay) =>
    '${kstDay.year}-${kstDay.month.toString().padLeft(2, '0')}-${kstDay.day.toString().padLeft(2, '0')}';

class ExpiryEntry {
  final String name;
  final String qty;
  final String expires; // 'YYYY-MM-DD'
  const ExpiryEntry(this.name, this.qty, this.expires);
  Map<String, dynamic> toMap() => {'name': name, 'qty': qty, 'expires': expires};
  factory ExpiryEntry.fromMap(Map m) => ExpiryEntry('${m['name'] ?? ''}', '${m['qty'] ?? ''}', '${m['expires'] ?? ''}');
}

class TaskLog {
  final String id;
  final String date;
  final String shiftId;
  final String shiftName;
  final String taskId;
  final String title;
  final String kind;
  final num? value;
  final String unit;
  final String note;
  final List<ExpiryEntry> items;
  final String doneBy;
  final DateTime? doneAt;
  final String status;

  const TaskLog({
    required this.id,
    required this.date,
    required this.shiftId,
    this.shiftName = '',
    required this.taskId,
    this.title = '',
    this.kind = TaskKind.plain,
    this.value,
    this.unit = '',
    this.note = '',
    this.items = const [],
    this.doneBy = '',
    this.doneAt,
    this.status = 'done',
  });

  factory TaskLog.fromMap(String id, Map<String, dynamic> d) {
    String s(Object? v) => v is String ? v : '';
    return TaskLog(
      id: id,
      date: s(d['date']),
      shiftId: s(d['shiftId']),
      shiftName: s(d['shiftName']),
      taskId: s(d['taskId']),
      title: s(d['title']),
      kind: s(d['kind']).isEmpty ? TaskKind.plain : s(d['kind']),
      value: d['value'] is num ? d['value'] as num : null,
      unit: s(d['unit']),
      note: s(d['note']),
      items: [for (final x in (d['items'] is List ? d['items'] as List : const [])) if (x is Map) ExpiryEntry.fromMap(x)],
      doneBy: s(d['doneBy']),
      doneAt: d['doneAt'] is Timestamp ? (d['doneAt'] as Timestamp).toDate() : null,
      status: s(d['status']).isEmpty ? 'done' : s(d['status']),
    );
  }

  bool get done => status == 'done';

  /// 입력한 내용 한 줄 — '12개' / '우유 2팩 ~12/05, 시럽 1병 ~12/10' / ''
  String get summary {
    final parts = <String>[
      if (value != null) '${_num(value!)}${unit.isEmpty ? '' : unit}',
      if (items.isNotEmpty)
        items
            .map((e) => [e.name, e.qty, if (e.expires.length >= 10) '~${e.expires.substring(5, 7)}/${e.expires.substring(8, 10)}']
                .where((x) => x.isNotEmpty)
                .join(' '))
            .join(', '),
      if (note.isNotEmpty) note,
    ];
    return parts.join(' · ');
  }

  static String _num(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();
}

class TaskService {
  static const maxShifts = 20;
  static const maxTasks = 60;
  static const maxStaff = 40;
  static const csvLimit = 5000;

  static CollectionReference<Map<String, dynamic>> get _shifts => StoreScope.col('taskShifts');
  static CollectionReference<Map<String, dynamic>> get _logs => StoreScope.col('taskLogs');
  static DocumentReference<Map<String, dynamic>> get _staff => StoreScope.col('settings').doc('staff');

  static Stream<List<TaskShift>> watchShifts() => _shifts.snapshots().metered().map((s) {
        final list = [for (final d in s.docs) TaskShift.fromMap(d.id, d.data())];
        list.sort((a, b) => a.order != b.order ? a.order.compareTo(b.order) : TaskShift.minutes(a.start).compareTo(TaskShift.minutes(b.start)));
        return list;
      });

  /// 311차: 타임 목록 한 번만 읽기 (재고 앱 [내 업무] — 실시간 리스너 없이). 정렬은 watchShifts와 같음
  static Future<List<TaskShift>> loadShifts() async {
    final s = await _shifts.get().metered();
    final list = [for (final d in s.docs) TaskShift.fromMap(d.id, d.data())];
    list.sort((a, b) => a.order != b.order ? a.order.compareTo(b.order) : TaskShift.minutes(a.start).compareTo(TaskShift.minutes(b.start)));
    return list;
  }

  static Future<void> saveShift(TaskShift s) =>
      _shifts.doc(s.id).set({...s.toMap(), 'updatedAt': FieldValue.serverTimestamp()});

  static Future<void> deleteShift(String id) => _shifts.doc(id).delete();

  static String newId() => _shifts.doc().id;

  static Stream<List<String>> watchStaff() => _staff.snapshots().map((d) => [
        for (final n in (d.data()?['names'] is List ? d.data()!['names'] as List : const []))
          if (n is String && n.trim().isNotEmpty) n.trim(),
      ]);

  // 247차: 직원 명단 저장은 서버만 (StaffService — 재고 앱 개인 아이디와 같이). 여기선 쓰는 직원 이름(names)만 읽음

  /// 그 업무 날짜의 기록 (date 같음 조건 하나 — 색인 필요 없음)
  static Stream<List<TaskLog>> watchLogs(String date) => _logs
      .where('date', isEqualTo: date)
      .snapshots()
      .metered()
      .map((s) => [for (final d in s.docs) TaskLog.fromMap(d.id, d.data())]);

  /// 완료 기록 — expiry 유형의 품목은 유통기한 목록(expiries)에도 같이 (한 번에 저장)
  static Future<void> complete({
    required String date,
    required TaskShift shift,
    required TaskItem task,
    required String doneBy,
    num? value,
    String note = '',
    List<ExpiryEntry> items = const [],
  }) {
    final batch = FirebaseFirestore.instance.batch();
    final logRef = _logs.doc();
    for (final e in items.take(20)) {
      batch.set(
        StoreScope.col('expiries').doc(),
        StockLiveService.expiryDoc(name: e.name, qty: e.qty, expires: e.expires, source: 'task', by: doneBy, taskLogId: logRef.id),
      );
    }
    batch.set(logRef, _logDoc(date: date, shift: shift, task: task, doneBy: doneBy, value: value, note: note, items: items));
    return batch.commit();
  }

  static Map<String, dynamic> _logDoc({
    required String date,
    required TaskShift shift,
    required TaskItem task,
    required String doneBy,
    num? value,
    String note = '',
    List<ExpiryEntry> items = const [],
  }) =>
      {
        'date': date,
        'shiftId': shift.id,
        'shiftName': shift.name,
        'taskId': task.id,
        'title': task.title,
        'kind': task.kind,
        if (value != null) 'value': value,
        if (value != null && task.unit.isNotEmpty) 'unit': task.unit,
        if (note.trim().isNotEmpty) 'note': note.trim(),
        if (items.isNotEmpty) 'items': [for (final e in items.take(20)) e.toMap()],
        'doneBy': doneBy,
        'doneAt': FieldValue.serverTimestamp(),
        'status': 'done',
      };

  /// 잘못 누른 완료 취소 — 기록은 남기고 '취소'로
  static Future<void> cancel(String logId) =>
      _logs.doc(logId).update({'status': 'cancelled', 'cancelledAt': FieldValue.serverTimestamp()});

  /// 할 일마다 마지막 '완료' 기록 (취소된 것 빼고)
  static Map<String, TaskLog> latestDone(List<TaskLog> logs, String shiftId) {
    final out = <String, TaskLog>{};
    for (final l in logs) {
      if (!l.done || l.shiftId != shiftId) continue;
      final prev = out[l.taskId];
      if (prev == null || (l.doneAt ?? DateTime(3000)).isAfter(prev.doneAt ?? DateTime(3000))) out[l.taskId] = l;
    }
    return out;
  }

  /// 지금 진행 중인 타임(여러 개면 먼저 시작한 것) — 없으면 null
  static (TaskShift, DateTime)? currentShift(List<TaskShift> shifts, DateTime now) {
    for (final s in shifts) {
      final d = s.activeDate(now);
      if (d != null) return (s, d);
    }
    return null;
  }

  /// CSV용: 업무 날짜 [from, to] (글자 비교 — 'YYYY-MM-DD'라 순서가 맞음)
  static Future<List<TaskLog>> range(String from, String to) async {
    final s = await _logs
        .where('date', isGreaterThanOrEqualTo: from)
        .where('date', isLessThanOrEqualTo: to)
        .orderBy('date')
        .limit(csvLimit)
        .get()
        .metered();
    final list = [for (final d in s.docs) TaskLog.fromMap(d.id, d.data())];
    list.sort((a, b) => a.date != b.date ? a.date.compareTo(b.date) : (a.doneAt ?? DateTime(3000)).compareTo(b.doneAt ?? DateTime(3000)));
    return list;
  }

  static String csv(List<TaskLog> list) => toCsv(
        ['업무 날짜', '타임', '할 일', '유형', '한 사람', '완료 시각', '입력', '상태'],
        [
          for (final l in list)
            [
              l.date,
              l.shiftName,
              l.title,
              TaskKind.names[l.kind] ?? l.kind,
              l.doneBy,
              l.doneAt,
              l.summary,
              l.done ? '완료' : '취소',
            ],
        ],
      );
}

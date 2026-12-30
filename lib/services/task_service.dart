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

/// 314차: 소분 품목 하나에 이은 재고 품목 — 소분 완료 때 입력한 재고 수를 이 품목에 넣음
class PortionLink {
  final String name; // 소분 품목 이름 (products 안의 이름과 같음)
  final String stockItemId;
  final String stockName;
  const PortionLink(this.name, this.stockItemId, this.stockName);
  Map<String, dynamic> toMap() => {'name': name, 'stockItemId': stockItemId, 'stockName': stockName};
}

/// 317차: 매장별 완료 유형 — 직접 만든 유형(custom)의 입력 칸 하나
class TaskField {
  static const types = ['text', 'number', 'check', 'choice'];
  static const typeNames = {'text': '글자', 'number': '숫자', 'check': '체크', 'choice': '고르기'};
  static const maxPerType = 4; // 유형 하나에 넣을 수 있는 칸
  final String key; // 유형 안에서 겹치지 않는 이름(f1…)
  final String label; // 직원에게 보이는 질문 — '냉장고 온도는?'
  final String type; // text | number | check | choice
  final String unit; // number
  final List<String> options; // choice (2~8개)
  final bool required;
  final String stockItemId; // number — 이은 재고 품목
  final String stockName;
  final String stockMode; // use 쓴 만큼 빼기 | set 그 숫자로 | add 그만큼 더하기

  const TaskField({
    required this.key,
    required this.label,
    this.type = 'text',
    this.unit = '',
    this.options = const [],
    this.required = true,
    this.stockItemId = '',
    this.stockName = '',
    this.stockMode = 'use',
  });

  factory TaskField.fromMap(Map m) {
    String s(Object? v) => v is String ? v : '';
    final type = s(m['type']);
    return TaskField(
      key: s(m['key']),
      label: s(m['label']),
      type: types.contains(type) ? type : 'text',
      unit: s(m['unit']),
      options: (m['options'] is List) ? [for (final o in m['options'] as List) if (o is String && o.trim().isNotEmpty) o.trim()] : const [],
      required: m['required'] != false,
      stockItemId: s(m['stockItemId']),
      stockName: s(m['stockName']),
      stockMode: switch (s(m['stockMode'])) { 'set' => 'set', 'add' => 'add', _ => 'use' },
    );
  }

  Map<String, dynamic> toMap() => {
        'key': key,
        'label': label,
        'type': type,
        if (type == 'number' && unit.isNotEmpty) 'unit': unit,
        if (type == 'choice') 'options': options,
        'required': required,
        if (type == 'number' && stockItemId.isNotEmpty) ...{'stockItemId': stockItemId, 'stockName': stockName, 'stockMode': stockMode},
      };

  TaskField copyWith({String? label, String? type, String? unit, List<String>? options, bool? required, String? stockItemId, String? stockName, String? stockMode}) => TaskField(
        key: key,
        label: label ?? this.label,
        type: type ?? this.type,
        unit: unit ?? this.unit,
        options: options ?? this.options,
        required: required ?? this.required,
        stockItemId: stockItemId ?? this.stockItemId,
        stockName: stockName ?? this.stockName,
        stockMode: stockMode ?? this.stockMode,
      );
}

/// 직접 만든 완료 유형 (settings/taskKinds.custom) — 할 일에 저장할 때 이 내용을 할 일 안에 복사해 둠(패드는 따로 읽지 않음)
class TaskType {
  static const iconKeys = ['star', 'camera', 'thermo', 'list', 'cleaning', 'money', 'bell', 'box'];
  final String id;
  final String label;
  final String help;
  final String icon; // iconKeys 중 하나
  final List<TaskField> fields;
  final bool notify; // 완료되면 사장님 폰 알림

  const TaskType({required this.id, required this.label, this.help = '', this.icon = 'star', this.fields = const [], this.notify = false});

  factory TaskType.fromMap(Map m) {
    String s(Object? v) => v is String ? v : '';
    final icon = s(m['icon']);
    return TaskType(
      id: s(m['id']),
      label: s(m['label']),
      help: s(m['help']),
      icon: iconKeys.contains(icon) ? icon : 'star',
      fields: (m['fields'] is List) ? [for (final f in m['fields'] as List) if (f is Map) TaskField.fromMap(f)] : const [],
      notify: m['notify'] == true,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'label': label,
        if (help.isNotEmpty) 'help': help,
        'icon': icon,
        'fields': [for (final f in fields) f.toMap()],
        'notify': notify,
      };
}

/// 매장 완료 유형 설정 — 기본 4개를 숨기거나 이름 바꾸기 + 직접 만든 유형. 눈에 보이는 카드는 모두 합쳐 8개까지
class TaskKindConfig {
  static const maxVisible = 8;
  static const maxLabel = 14;
  final Set<String> hidden; // 숨긴 기본 유형
  final Map<String, String> labels; // 기본 유형 이름 바꾸기
  final List<TaskType> custom;

  const TaskKindConfig({this.hidden = const {}, this.labels = const {}, this.custom = const []});

  static const empty = TaskKindConfig();

  String labelOf(String kind) => (labels[kind] ?? '').isNotEmpty ? labels[kind]! : (TaskKind.names[kind] ?? kind);

  /// 카드로 보이는 개수 (보이는 기본 + 직접 만든 것)
  int get visibleCount => TaskKind.all.where((k) => !hidden.contains(k)).length + custom.length;
  bool get canAddCustom => visibleCount < maxVisible;

  TaskType? typeById(String id) {
    for (final t in custom) {
      if (t.id == id) return t;
    }
    return null;
  }

  factory TaskKindConfig.fromMap(Map<String, dynamic>? d) {
    if (d == null) return empty;
    return TaskKindConfig(
      hidden: {for (final h in (d['hidden'] is List ? d['hidden'] as List : const [])) if (h is String && TaskKind.all.contains(h)) h},
      labels: {
        if (d['labels'] is Map)
          for (final e in (d['labels'] as Map).entries)
            if (e.key is String && TaskKind.all.contains(e.key) && e.value is String && (e.value as String).trim().isNotEmpty) e.key as String: (e.value as String).trim(),
      },
      custom: [for (final c in (d['custom'] is List ? d['custom'] as List : const [])) if (c is Map) TaskType.fromMap(c)],
    );
  }

  Map<String, dynamic> toMap() => {
        'hidden': hidden.toList(),
        'labels': labels,
        'custom': [for (final c in custom) c.toMap()],
      };
}

/// 완료 유형
class TaskKind {
  static const plain = 'plain'; // 그냥 완료
  static const confirm = 'confirm'; // 확인 문구 창 ("토스에도 적었나요?")
  static const number = 'number'; // 숫자 입력 ("슬리브 몇 개 갈았나요?")
  static const expiry = 'expiry'; // 소분 — 품목·재고 수·유통기한 (314차: 재고 품목을 이으면 재고 수가 재고에도 들어감)
  static const custom = 'custom'; // 317차: 매장이 직접 만든 유형 (TaskItem.typeId·fields)
  static const all = [plain, confirm, number, expiry];
  static const names = {
    plain: '그냥 완료',
    confirm: '확인 문구',
    number: '숫자 입력',
    expiry: '소분 (유통기한 + 재고)',
  };
  static const help = {
    plain: '[완료]만 누르면 끝나요.',
    confirm: '[완료]를 누르면 확인 문구가 떠요. 예: 토스 포스에도 재고를 적었나요?',
    number: '[완료]를 누르면 숫자를 입력해요. 예: 슬리브 몇 개 갈았나요? (개)',
    expiry: '[완료]를 누르면 소분한 품목의 유통기한과 재고 수를 적어요.',
  };
}

/// 366차: 할 일 주기 — 'day' 그날 하루(기본) · 'week' 이번 주(월~일) 안에 한 번 · 'days' 오늘 포함 최근 N일 안에 한 번
class TaskPeriod {
  static const day = 'day', week = 'week', days = 'days';
  static const minDays = 2, maxDays = 31;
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
  final String stockMode; // number: 'use' 쓴 만큼 빼기 | 'set' 지금 수량으로 · expiry(314차): 'add' 소분한 만큼 더하기 | 'set' 지금 수량으로
  final List<PortionLink> portions; // 314차 expiry — 재고 품목을 이은 소분 품목들
  final String typeId; // 317차 custom — 직접 만든 유형 (저장할 때 유형 내용을 아래에 복사)
  final String typeLabel;
  final String typeIcon;
  final List<TaskField> fields;
  final bool notify; // custom — 완료하면 사장님 폰 알림
  final String period; // 366차: TaskPeriod
  final int periodDays; // period == days 일 때 2~31
  final List<int> weekdays; // 368차: 이 요일에만 나옴 (1월~7일, 비면 타임의 모든 요일)
  final bool repeat; // 368차: false = 반복 안 함(이번만) — startDate부터 한 번의 주기 동안만 나옴
  final String startDate; // repeat == false 일 때 시작 날짜 'YYYY-MM-DD'(저장한 날)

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
    this.portions = const [],
    this.typeId = '',
    this.typeLabel = '',
    this.typeIcon = 'star',
    this.fields = const [],
    this.notify = false,
    this.period = TaskPeriod.day,
    this.periodDays = 7,
    this.weekdays = const [],
    this.repeat = true,
    this.startDate = '',
  });

  /// 366차: 주기가 있는 할 일인지 (이번 주·N일 안에)
  bool get periodic => period != TaskPeriod.day;

  /// 366차: 업무 날짜 [date]('YYYY-MM-DD') 기준으로 '이번 주기'가 시작된 날짜 (하루짜리는 그날)
  String windowStart(String date) {
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(date);
    if (m == null || !periodic) return date;
    final d = DateTime.utc(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
    final back = period == TaskPeriod.week ? d.weekday - 1 : periodDays - 1;
    return dateKey(d.subtract(Duration(days: back)));
  }

  static DateTime? _parseDay(String d) {
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(d);
    return m == null ? null : DateTime.utc(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  }

  /// 368차: 반복 안 함(이번만)일 때 마지막으로 나오는 날 — 하루짜리는 시작한 날, 이번 주는 그 주 일요일, N일은 시작일 포함 N일째. 반복이면 null
  String? get lastDate {
    if (repeat) return null;
    final s = _parseDay(startDate);
    if (s == null) return null;
    final end = switch (period) {
      TaskPeriod.week => s.add(Duration(days: 7 - s.weekday)),
      TaskPeriod.days => s.add(Duration(days: periodDays - 1)),
      _ => s,
    };
    return dateKey(end);
  }

  /// 368차: 그 업무 날짜([date])에 목록에 나오는 할 일인지 — 요일 고정·반복 안 함(기간 지나면 사라짐)
  bool visibleOn(String date) {
    final d = _parseDay(date);
    if (d == null) return true;
    if (weekdays.isNotEmpty && !weekdays.contains(d.weekday)) return false;
    if (!repeat && startDate.isNotEmpty) {
      if (date.compareTo(startDate) < 0) return false;
      final end = lastDate;
      if (end != null && date.compareTo(end) > 0) return false;
    }
    return true;
  }

  /// 368차: 반복 안 함인데 기간이 이미 지났는지 (패드에는 안 나오고, 관리자 목록엔 '기간 지남'으로 남아 지울 수 있게)
  bool expiredOn(String date) {
    final end = lastDate;
    return end != null && date.compareTo(end) > 0;
  }

  /// 366차: 화면에 보일 주기 이름
  String get periodLabel => switch (period) {
        TaskPeriod.week => '이번 주 안에',
        TaskPeriod.days => '$periodDays일 안에',
        _ => '매일',
      };

  /// 317차: 직접 만든 유형인지
  bool get isCustom => kind == TaskKind.custom;

  /// 314차: 소분 품목 이름으로 이은 재고 품목 (안 이었으면 null)
  PortionLink? portionFor(String name) {
    for (final p in portions) {
      if (p.name == name) return p;
    }
    return null;
  }

  bool get linksStock => kind == TaskKind.number && stockItemId.isNotEmpty;

  factory TaskItem.fromMap(Map<String, dynamic> m) {
    String s(Object? v) => v is String ? v : '';
    final kind = s(m['kind']);
    return TaskItem(
      id: s(m['id']),
      title: s(m['title']),
      memo: s(m['memo']),
      kind: TaskKind.all.contains(kind) || kind == TaskKind.custom ? kind : TaskKind.plain,
      typeId: s(m['typeId']),
      typeLabel: s(m['typeLabel']),
      typeIcon: TaskType.iconKeys.contains(s(m['typeIcon'])) ? s(m['typeIcon']) : 'star',
      fields: (m['fields'] is List) ? [for (final f in m['fields'] as List) if (f is Map) TaskField.fromMap(f)] : const [],
      notify: m['notify'] == true,
      weekdays: [
        for (final w in (m['weekdays'] is List ? m['weekdays'] as List : const []))
          if (w is int && w >= 1 && w <= 7) w,
      ]..sort(),
      repeat: m['repeat'] != false,
      startDate: s(m['startDate']),
      period: switch (s(m['period'])) { 'week' => TaskPeriod.week, 'days' => TaskPeriod.days, _ => TaskPeriod.day },
      periodDays: m['periodDays'] is int && (m['periodDays'] as int) >= TaskPeriod.minDays && (m['periodDays'] as int) <= TaskPeriod.maxDays
          ? m['periodDays'] as int
          : 7,
      confirmText: s(m['confirmText']),
      question: s(m['question']),
      unit: s(m['unit']),
      products: (m['products'] is List) ? [for (final p in m['products'] as List) if (p is String && p.isNotEmpty) p] : const [],
      stockItemId: s(m['stockItemId']),
      stockName: s(m['stockName']),
      stockMode: switch (s(m['stockMode'])) { 'set' => 'set', 'add' => 'add', _ => 'use' },
      portions: (m['portions'] is List)
          ? [
              for (final p in m['portions'] as List)
                if (p is Map && p['name'] is String && p['stockItemId'] is String && (p['stockItemId'] as String).isNotEmpty)
                  PortionLink(p['name'] as String, p['stockItemId'] as String, p['stockName'] is String ? p['stockName'] as String : ''),
            ]
          : const [],
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        if (memo.isNotEmpty) 'memo': memo,
        'kind': kind,
        if (weekdays.isNotEmpty) 'weekdays': weekdays,
        if (!repeat) ...{'repeat': false, 'startDate': startDate},
        if (periodic) 'period': period,
        if (period == TaskPeriod.days) 'periodDays': periodDays,
        if (kind == TaskKind.custom) ...{
          'typeId': typeId,
          'typeLabel': typeLabel,
          'typeIcon': typeIcon,
          'fields': [for (final f in fields) f.toMap()],
          if (notify) 'notify': true,
        },
        if (kind == TaskKind.confirm && confirmText.isNotEmpty) 'confirmText': confirmText,
        if (kind == TaskKind.number && question.isNotEmpty) 'question': question,
        if (kind == TaskKind.number && unit.isNotEmpty) 'unit': unit,
        if (kind == TaskKind.expiry && products.isNotEmpty) 'products': products,
        if (kind == TaskKind.number && stockItemId.isNotEmpty) ...{
          'stockItemId': stockItemId,
          'stockName': stockName,
          'stockMode': stockMode,
        },
        if (kind == TaskKind.expiry && portions.isNotEmpty) ...{
          'portions': [for (final p in portions) p.toMap()],
          'stockMode': 'add', // 377차: 소분은 늘 '소분한 수만큼 더하기' (예전 'set'은 읽을 때 더하기로 봄)
        },
      };

  TaskItem copyWith({
    String? id,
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
    List<PortionLink>? portions,
    String? typeId,
    String? typeLabel,
    String? typeIcon,
    List<TaskField>? fields,
    bool? notify,
    String? period,
    int? periodDays,
    List<int>? weekdays,
    bool? repeat,
    String? startDate,
  }) =>
      TaskItem(
        id: id ?? this.id,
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
        portions: portions ?? this.portions,
        typeId: typeId ?? this.typeId,
        typeLabel: typeLabel ?? this.typeLabel,
        typeIcon: typeIcon ?? this.typeIcon,
        fields: fields ?? this.fields,
        notify: notify ?? this.notify,
        period: period ?? this.period,
        periodDays: periodDays ?? this.periodDays,
        weekdays: weekdays ?? this.weekdays,
        repeat: repeat ?? this.repeat,
        startDate: startDate ?? this.startDate,
      );

  /// 화면에 보일 유형 이름 (직접 만든 유형은 만든 이름)
  String get kindLabel => isCustom ? (typeLabel.isNotEmpty ? typeLabel : '직접 만든 유형') : (TaskKind.names[kind] ?? '');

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

  /// 368차: 그 업무 날짜에 나오는 할 일만 남긴 타임 (요일 고정·기간 지난 '이번만' 할 일 빼기) — 화면이 이걸로 개수·목록을 셈
  TaskShift forDate(String date) => TaskShift(
        id: id,
        name: name,
        days: days,
        start: start,
        end: end,
        order: order,
        tasks: [for (final t in tasks) if (t.visibleOn(date)) t],
      );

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

/// 317차: 직접 만든 유형으로 적은 답 하나 — 로그에 그대로 저장(칸이 나중에 바뀌어도 그때 질문이 남음)
class TaskAnswer {
  final String label;
  final String value; // 글자·숫자·'예'/'아니오'·고른 것
  final String unit;
  const TaskAnswer(this.label, this.value, [this.unit = '']);
  Map<String, dynamic> toMap() => {'label': label.length > 40 ? label.substring(0, 40) : label, 'value': value.length > 100 ? value.substring(0, 100) : value, if (unit.isNotEmpty) 'unit': unit};
  factory TaskAnswer.fromMap(Map m) => TaskAnswer(m['label'] is String ? m['label'] as String : '', m['value'] is String ? m['value'] as String : '', m['unit'] is String ? m['unit'] as String : '');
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
  final String doneById; // 326차: 재고 앱 개인 아이디로 완료한 기록의 아이디 ('' = 매장 패드·사장님) — 본인 기록만 취소하게
  final DateTime? doneAt;
  final String status;
  final List<TaskAnswer> answers; // 317차 custom
  final String typeLabel; // 317차 custom — 그때의 유형 이름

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
    this.doneById = '',
    this.doneAt,
    this.status = 'done',
    this.answers = const [],
    this.typeLabel = '',
  });

  /// 유형 이름 (CSV·목록용) — 직접 만든 유형은 그때의 이름
  String get kindLabel => kind == TaskKind.custom ? (typeLabel.isNotEmpty ? typeLabel : '직접 만든 유형') : (TaskKind.names[kind] ?? kind);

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
      doneById: s(d['doneById']),
      doneAt: d['doneAt'] is Timestamp ? (d['doneAt'] as Timestamp).toDate() : null,
      status: s(d['status']).isEmpty ? 'done' : s(d['status']),
      answers: [for (final x in (d['answers'] is List ? d['answers'] as List : const [])) if (x is Map) TaskAnswer.fromMap(x)],
      typeLabel: s(d['typeLabel']),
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
      if (answers.isNotEmpty) answers.map((a) => '${a.label} ${a.value}${a.unit}').join(', '),
      if (note.isNotEmpty) note,
    ];
    return parts.join(' · ');
  }

  static String _num(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();
}

/// 414차: 알바에게 전할 공지 — stores/{매장}/taskNotices/{id} = { text, shiftIds: [타임 ID…] (비면 모든 타임 공통), order(보이는 순서), until('YYYY-MM-DD' 그날까지 보임, 빈 글자면 계속), createdAt, updatedAt }
class TaskNotice {
  static const maxCount = 30;
  static const maxBody = 500;
  final String id;
  final String text;
  final List<String> shiftIds; // 비어 있으면 공통(모든 타임)
  final DateTime? at;
  final int order;
  final String until; // 'YYYY-MM-DD'(한국 날짜) — 빈 글자면 끝나는 날 없음
  const TaskNotice({required this.id, required this.text, this.shiftIds = const [], this.at, this.order = 0, this.until = ''});

  /// 끝나는 날짜가 안 지났으면(그날까지는 보임)
  bool get isActive => until.isEmpty || until.compareTo(dateKey(kst(DateTime.now()))) >= 0;

  bool appliesTo(String shiftId) => shiftIds.isEmpty || shiftIds.contains(shiftId);

  factory TaskNotice.fromMap(String id, Map<String, dynamic> m) => TaskNotice(
        id: id,
        text: m['text'] is String ? m['text'] as String : '',
        shiftIds: m['shiftIds'] is List ? [for (final v in m['shiftIds'] as List) if (v is String) v] : const [],
        at: m['createdAt'] is Timestamp ? (m['createdAt'] as Timestamp).toDate() : null,
        order: m['order'] is int ? m['order'] as int : 0,
        until: m['until'] is String ? m['until'] as String : '',
      );

  /// 정한 순서(order) 대로, 같으면 최근 것이 위 (새로 쓴 것은 at 없음 → 맨 위)
  static List<TaskNotice> sorted(Iterable<TaskNotice> list) {
    final l = list.toList();
    l.sort((a, b) {
      if (a.order != b.order) return a.order.compareTo(b.order);
      final x = a.at ?? DateTime.now(), y = b.at ?? DateTime.now();
      return y.compareTo(x);
    });
    return l;
  }
}

class TaskService {
  static const maxShifts = 20;
  static const maxTasks = 60;
  static const maxStaff = 40;
  static const csvLimit = 5000;

  static CollectionReference<Map<String, dynamic>> get _shifts => StoreScope.col('taskShifts');
  static CollectionReference<Map<String, dynamic>> get _logs => StoreScope.col('taskLogs');
  static CollectionReference<Map<String, dynamic>> get _notices => StoreScope.col('taskNotices');
  static DocumentReference<Map<String, dynamic>> get _staff => StoreScope.col('settings').doc('staff');
  static DocumentReference<Map<String, dynamic>> get _kinds => StoreScope.col('settings').doc('taskKinds');

  /// 317차: 매장 완료 유형 설정 — 관리자 웹이 '할 일 추가' 창·유형 관리를 열 때 한 번만 읽음(패드는 안 읽음: 할 일에 복사해 둠)
  static Future<TaskKindConfig> loadKinds() async {
    final d = await _kinds.get();
    return TaskKindConfig.fromMap(d.data());
  }

  static Future<void> saveKinds(TaskKindConfig c) =>
      _kinds.set({...c.toMap(), 'updatedAt': FieldValue.serverTimestamp()});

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

  /// 414차: 공지 — 관리자 웹·매장 패드는 실시간(문서 몇 개뿐), 재고 앱은 한 번만 읽음
  static Stream<List<TaskNotice>> watchNotices() =>
      _notices.snapshots().metered().map((s) => TaskNotice.sorted([for (final d in s.docs) TaskNotice.fromMap(d.id, d.data())]));

  static Future<List<TaskNotice>> loadNotices() async {
    final s = await _notices.get().metered();
    return TaskNotice.sorted([for (final d in s.docs) TaskNotice.fromMap(d.id, d.data())]);
  }

  static Future<void> saveNotice(TaskNotice n) => _notices.doc(n.id).set({
        'text': n.text,
        'shiftIds': n.shiftIds,
        'order': n.order,
        'until': n.until,
        'createdAt': n.at != null ? Timestamp.fromDate(n.at!) : FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });

  /// 순서만 바꿀 때 — 바뀐 공지만 한 번에 (일괄 쓰기)
  static Future<void> saveNoticeOrder(List<TaskNotice> list) async {
    final batch = _notices.firestore.batch();
    var n = 0;
    for (var i = 0; i < list.length; i++) {
      if (list[i].order == i) continue;
      batch.update(_notices.doc(list[i].id), {'order': i, 'updatedAt': FieldValue.serverTimestamp()});
      n++;
    }
    if (n > 0) await batch.commit();
  }

  static Future<void> deleteNotice(String id) => _notices.doc(id).delete();

  static String newNoticeId() => _notices.doc().id;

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

  /// 완료 기록 — expiry 유형의 품목은 유통기한 목록(expiries)에도 같이 (한 번에 저장) → 만든 기록 ID
  /// 326차: doneById = 재고 앱 개인 아이디(내 업무에서 완료할 때 — 규칙이 토큰의 아이디와 같은지 봄). 매장 패드·사장님은 ''
  static Future<String> complete({
    required String date,
    required TaskShift shift,
    required TaskItem task,
    required String doneBy,
    String doneById = '',
    num? value,
    String note = '',
    List<ExpiryEntry> items = const [],
    List<ExpiryEntry>? expiries, // 446차: 따로 적는 유통기한 목록에 넣을 것 (null이면 items 모두) — 재고 품목을 이은 소분은 재고 쪽에 유통기한이 들어가서 뺌
    List<TaskAnswer> answers = const [],
  }) async {
    final batch = FirebaseFirestore.instance.batch();
    final logRef = _logs.doc();
    for (final e in (expiries ?? items).take(20)) {
      batch.set(
        StoreScope.col('expiries').doc(),
        StockLiveService.expiryDoc(name: e.name, qty: e.qty, expires: e.expires, source: 'task', by: doneBy, taskLogId: logRef.id),
      );
    }
    batch.set(logRef, _logDoc(date: date, shift: shift, task: task, doneBy: doneBy, doneById: doneById, value: value, note: note, items: items, answers: answers));
    await batch.commit();
    return logRef.id;
  }

  static Map<String, dynamic> _logDoc({
    required String date,
    required TaskShift shift,
    required TaskItem task,
    required String doneBy,
    String doneById = '',
    num? value,
    String note = '',
    List<ExpiryEntry> items = const [],
    List<TaskAnswer> answers = const [],
  }) =>
      {
        'date': date,
        'pkey': '${task.id}|$date', // 366차: 주기 있는 할 일의 지난 완료를 색인 없이 찾는 키
        'shiftId': shift.id,
        'shiftName': shift.name,
        'taskId': task.id,
        'title': task.title,
        'kind': task.kind,
        if (value != null) 'value': value,
        if (value != null && task.unit.isNotEmpty) 'unit': task.unit,
        if (note.trim().isNotEmpty) 'note': note.trim(),
        if (items.isNotEmpty) 'items': [for (final e in items.take(20)) e.toMap()],
        if (task.kind == TaskKind.custom) ...{
          'typeId': task.typeId,
          'typeLabel': task.kindLabel.length > 20 ? task.kindLabel.substring(0, 20) : task.kindLabel,
          if (answers.isNotEmpty) 'answers': [for (final a in answers.take(TaskField.maxPerType)) a.toMap()],
        },
        'doneBy': doneBy,
        if (doneById.isNotEmpty) 'doneById': doneById.length > 60 ? doneById.substring(0, 60) : doneById,
        'doneAt': FieldValue.serverTimestamp(),
        'status': 'done',
      };

  /// 366차: 주기 있는 할 일(이번 주·N일 안에)의 '앞선 날' 완료 기록 — 할 일마다 pkey 범위로 한 번(색인 필요 없음, 몇 개뿐)
  ///   오늘 기록은 실시간 구독(또는 loadShiftLogs)이 이미 가져오므로 빼고 읽음. 못 읽으면 호출한 쪽이 '없음'으로 처리
  static Future<List<TaskLog>> loadPeriodLogs(Iterable<TaskItem> tasks, String date) async {
    final ps = [for (final t in tasks) if (t.periodic) t];
    if (ps.isEmpty) return const [];
    final snaps = await Future.wait([
      for (final t in ps)
        _logs
            .where('pkey', isGreaterThanOrEqualTo: '${t.id}|${t.windowStart(date)}')
            .where('pkey', isLessThan: '${t.id}|$date')
            .limit(40)
            .get()
            .metered(),
    ]);
    return [for (final s in snaps) for (final d in s.docs) TaskLog.fromMap(d.id, d.data())];
  }

  /// 366차: 타임의 할 일마다 '이번 주기' 안의 마지막 완료 기록 (취소 빼고). logs = 그날 기록 + loadPeriodLogs 결과
  ///   하루짜리 할 일은 그 업무 날짜 기록만, 주기 있는 할 일은 시작일~그 업무 날짜 기록. 할 일 ID로만 맞춤(다른 타임으로 옮겨도 이어짐)
  static Map<String, TaskLog> latestDoneIn(List<TaskLog> logs, TaskShift shift, String date) {
    final out = <String, TaskLog>{};
    for (final t in shift.tasks) {
      final from = t.windowStart(date);
      TaskLog? best;
      for (final l in logs) {
        if (!l.done || l.taskId != t.id) continue;
        if (l.date.compareTo(from) < 0 || l.date.compareTo(date) > 0) continue;
        if (best == null || (l.doneAt ?? DateTime(3000)).isAfter(best.doneAt ?? DateTime(3000))) best = l;
      }
      if (best != null) out[t.id] = best;
    }
    return out;
  }

  /// 326차: 재고 앱 [내 업무] — 한 타임의 그 업무 날짜 기록을 한 번만 읽기(실시간 리스너 없이). 같음 조건 둘이라 색인 필요 없음
  static Future<List<TaskLog>> loadShiftLogs(String date, String shiftId) async {
    final s = await _logs.where('date', isEqualTo: date).where('shiftId', isEqualTo: shiftId).get().metered();
    return [for (final d in s.docs) TaskLog.fromMap(d.id, d.data())];
  }

  /// 326차: 방금 완료한 기록 하나만 다시 읽기 (읽기 1) — 없으면 null
  static Future<TaskLog?> loadLog(String id) async {
    final d = await _logs.doc(id).get();
    if (!d.exists || d.data() == null) return null;
    if (!d.metadata.isFromCache) UsageMeter.addReads(1);
    return TaskLog.fromMap(d.id, d.data()!);
  }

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
              l.kindLabel,
              l.doneBy,
              l.doneAt,
              l.summary,
              l.done ? '완료' : '취소',
            ],
        ],
      );
}

import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:http/http.dart' as http;

import 'package:boardpad/services/admin_session.dart';
import 'package:boardpad/services/stock_service.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/usage_meter.dart';
import 'package:boardpad/utils/csv_export.dart';

/// 239차 재고 '지금 수량'·부족 신고·유통기한 (claude/매장패드-업그레이드-계획.md 4단계)
/// - 수량 바꾸기·부족 신고는 서버로(functions/src/stock-live.js) — 사장님 폰 알림까지 한 번에
///     /api/stock/qty { changes: [{itemId, mode: 'set'|'add', value}], source, by?, note?, countId? }
///     /api/stock/report { itemId?, text?, by? }
/// - stores/{매장}/stockLogs (서버가 씀 — 읽기만), stockReports (사장님이 '처리함'), expiries (유통기한 — 앱이 씀)
/// 직원·사장님용 — 한국어만

class StockLiveException implements Exception {
  final String message;
  StockLiveException(this.message);
  @override
  String toString() => message;
}

/// 239차: 조정 사유 (토스 재고관리 '조정 사유'처럼) — 서버 functions/src/stock-live.js REASONS와 같게
class StockReason {
  static const names = {
    'in': '입고', 'use': '사용', 'waste': '폐기', 'count': '재고 조사', 'fix': '수량 수정', 'task': '업무', 'etc': '기타',
    'order': '주문', 'undo': '주문 되돌림', // 292차: 패드 주문 자동 차감 (서버만 씀)
    'cancel': '주문 취소', // 312차: 토스 포스 주문 취소·결제 없이 비움 → 뺀 재고 되돌림 (서버만 씀)
  };

  /// [수량 조정] 창에서 고르는 것 (재고 조사·업무는 저절로)
  static const manual = ['in', 'use', 'waste', 'fix', 'etc'];
  static String name(String r) => names[r] ?? r;
}

/// 239차: 품목 입출고 기록 한 줄 (stock_items/{id}/history)
class StockHistory {
  final String id;
  final DateTime? at;
  final num delta;
  final num? before;
  final num after;
  final String reason;
  final String source;
  final String by;
  final String note;
  const StockHistory(this.id, this.at, this.delta, this.before, this.after, this.reason, this.source, this.by, this.note);

  bool get isIn => delta > 0;

  factory StockHistory.fromMap(String id, Map<String, dynamic> d) => StockHistory(
        id,
        d['at'] is Timestamp ? (d['at'] as Timestamp).toDate() : null,
        d['delta'] is num ? d['delta'] as num : 0,
        d['before'] is num ? d['before'] as num : null,
        d['after'] is num ? d['after'] as num : 0,
        '${d['reason'] ?? ''}',
        '${d['source'] ?? ''}',
        '${d['by'] ?? ''}',
        '${d['note'] ?? ''}',
      );
}

class StockChange {
  final String itemId;
  final String mode; // 'set' 지금 수량으로 | 'add' 더하기(빼기는 음수)
  final num value;
  final String expires; // 442차: 입고(더하기)할 때 유통기한 'YYYY-MM-DD' — 없으면 ''
  const StockChange(this.itemId, this.mode, this.value, {this.expires = ''});
  Map<String, dynamic> toMap() => {'itemId': itemId, 'mode': mode, 'value': value, if (expires.isNotEmpty) 'expires': expires};
}

class StockLogChange {
  final String itemId;
  final String name;
  final String unit;
  final String mode;
  final num value;
  final num? before;
  final num after;
  const StockLogChange(this.itemId, this.name, this.unit, this.mode, this.value, this.before, this.after);
}

class StockLog {
  final String id;
  final String reason;
  final String source;
  final String by;
  final String note;
  final DateTime? at;
  final List<StockLogChange> changes;
  final String orderId; // 292차: 패드 주문 자동 차감이면 그 주문
  final DateTime? undoneAt; // 292차: 되돌린 때
  final String undoOf; // 292차: 되돌림 기록이면 원래 기록 ID
  const StockLog(this.id, this.source, this.by, this.note, this.at, this.changes,
      {this.reason = '', this.orderId = '', this.undoneAt, this.undoOf = ''});

  static const sourceNames = {'pad': '매장 패드', 'phone': '휴대폰', 'web': '관리자 웹', 'task': '업무', 'count': '재고 조사', 'order': '패드 주문', 'pos': '포스 주문'};
  String get sourceName => sourceNames[source] ?? source;

  /// 292차: [이 주문 되돌리기]를 보여 줄 기록 (주문 차감이고 아직 안 되돌림)
  bool get canUndoOrder => source == 'order' && reason == 'order' && undoneAt == null;

  factory StockLog.fromMap(String id, Map<String, dynamic> d) => StockLog(
        id,
        '${d['source'] ?? ''}',
        '${d['by'] ?? ''}',
        '${d['note'] ?? ''}',
        d['at'] is Timestamp ? (d['at'] as Timestamp).toDate() : null,
        [
          for (final c in (d['changes'] is List ? d['changes'] as List : const []))
            if (c is Map)
              StockLogChange(
                '${c['itemId'] ?? ''}',
                '${c['name'] ?? ''}',
                '${c['unit'] ?? ''}',
                '${c['mode'] ?? 'set'}',
                c['value'] is num ? c['value'] as num : 0,
                c['before'] is num ? c['before'] as num : null,
                c['after'] is num ? c['after'] as num : 0,
              ),
        ],
        reason: '${d['reason'] ?? ''}',
        orderId: '${d['orderId'] ?? ''}',
        undoneAt: d['undoneAt'] is Timestamp ? (d['undoneAt'] as Timestamp).toDate() : null,
        undoOf: '${d['undoOf'] ?? ''}',
      );
}

class StockReport {
  final String id;
  final String itemId;
  final String name;
  final String text;
  final String by;
  final String from;
  final DateTime? at;
  final String status;
  const StockReport(this.id, this.itemId, this.name, this.text, this.by, this.from, this.at, this.status);

  bool get open => status == 'open';
  String get what => [name, text].where((e) => e.isNotEmpty).join(' — ');

  factory StockReport.fromMap(String id, Map<String, dynamic> d) => StockReport(
        id,
        '${d['itemId'] ?? ''}',
        '${d['name'] ?? ''}',
        '${d['text'] ?? ''}',
        '${d['by'] ?? ''}',
        '${d['from'] ?? ''}',
        d['at'] is Timestamp ? (d['at'] as Timestamp).toDate() : null,
        '${d['status'] ?? 'open'}',
      );
}

int? expiryDaysLeft(String expires, DateTime now) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(expires);
  if (m == null) return null;
  final e = DateTime.utc(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  final k = now.toUtc().add(const Duration(hours: 9));
  return e.difference(DateTime.utc(k.year, k.month, k.day)).inDays;
}

class Expiry {
  final String id;
  final String name;
  final String qty;
  final String expires; // 'YYYY-MM-DD'
  final String source; // task | manual
  final String by;
  final DateTime? createdAt;
  final String status; // active | used | discarded
  final DateTime? doneAt;
  final String doneBy;
  final String itemId; // 320차: 연결한 재고 품목(stock_items 문서 ID) — 없으면 ''
  final String itemName; // 320차: 연결할 때의 품목 이름(재고 목록을 안 읽고 보여 주려고 같이 저장) — 예전 업무 소분 기록은 ''일 수 있음
  final num? lotQty; // 442차: 로트면 그 수량
  final String lotUnit;
  const Expiry({
    required this.id,
    required this.name,
    this.qty = '',
    required this.expires,
    this.source = 'manual',
    this.by = '',
    this.createdAt,
    this.status = 'active',
    this.doneAt,
    this.doneBy = '',
    this.itemId = '',
    this.itemName = '',
    this.lotQty,
    this.lotUnit = '',
  });

  factory Expiry.fromMap(String id, Map<String, dynamic> d) => Expiry(
        id: id,
        name: '${d['name'] ?? ''}',
        qty: '${d['qty'] ?? ''}',
        expires: '${d['expires'] ?? ''}',
        source: '${d['source'] ?? 'manual'}',
        by: '${d['by'] ?? ''}',
        createdAt: d['createdAt'] is Timestamp ? (d['createdAt'] as Timestamp).toDate() : null,
        status: '${d['status'] ?? 'active'}',
        doneAt: d['doneAt'] is Timestamp ? (d['doneAt'] as Timestamp).toDate() : null,
        doneBy: '${d['doneBy'] ?? ''}',
        itemId: '${d['itemId'] ?? ''}',
        itemName: '${d['itemName'] ?? ''}',
      );

  /// 442차: 재고 품목의 로트를 유통기한 목록 한 줄로 (source 'lot' — 문서가 아니라 품목 수량의 일부라 [다 씀] 없이 저절로 줄어듦)
  static List<Expiry> fromLots(Iterable<StockItem> items) => [
        for (final it in items)
          for (final l in it.lots)
            Expiry(
              id: 'lot:${it.id}:${l.exp}',
              name: it.name,
              qty: '${stockNum(l.qty)}${it.unit}',
              expires: l.exp,
              source: 'lot',
              itemId: it.id,
              itemName: it.name,
              lotQty: l.qty,
              lotUnit: it.unit,
            ),
      ];

  /// 예전 유통기한 기록 + 로트를 날짜 빠른 순으로
  static List<Expiry> merged(Iterable<Expiry> list, Iterable<StockItem> items) =>
      [...list, ...fromLots(items)]..sort((a, b) => a.expires.compareTo(b.expires));

  static const statusNames = {'active': '보관 중', 'used': '다 씀', 'discarded': '버림'};

  /// 한국 날짜 기준 남은 날 (오늘 0, 지났으면 음수). 날짜가 이상하면 null
  int? daysLeft(DateTime now) => expiryDaysLeft(expires, now);

  /// 'D-3' · '오늘까지' · '1일 지남'
  static String dayLabel(int? d) => d == null
      ? ''
      : d > 0
          ? 'D-$d'
          : d == 0
              ? '오늘까지'
              : '${-d}일 지남';

  String get expiresShort => expires.length >= 10 ? '${int.parse(expires.substring(5, 7))}/${int.parse(expires.substring(8, 10))}' : expires;
}

class StockLiveService {
  static CollectionReference<Map<String, dynamic>> get _logs => StoreScope.col('stockLogs');
  static CollectionReference<Map<String, dynamic>> get _reports => StoreScope.col('stockReports');
  static CollectionReference<Map<String, dynamic>> get _expiries => StoreScope.col('expiries');
  static const csvLimit = 3000;

  static Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body) async {
    final token = await AdminSession.idToken();
    if (token == null) throw StockLiveException('로그인이 풀렸어요. 다시 로그인해 주세요.');
    http.Response res;
    try {
      res = await http
          .post(
            Uri.parse('${AdminSession.apiOrigin()}$path'),
            headers: {'content-type': 'application/json', 'authorization': 'Bearer $token'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 25));
    } catch (_) {
      throw StockLiveException('서버에 연결하지 못했어요. 인터넷 연결을 확인해 주세요.');
    }
    Map<String, dynamic> j = {};
    try {
      j = Map<String, dynamic>.from(jsonDecode(utf8.decode(res.bodyBytes)) as Map);
    } catch (_) {}
    if (res.statusCode == 404 && j['message'] == null) throw StockLiveException('서버에 재고 수량 기능이 아직 배포되지 않았어요.');
    if (res.statusCode != 200) throw StockLiveException((j['message'] ?? '저장하지 못했어요. (${res.statusCode})').toString());
    return j;
  }

  /// 수량 바꾸기 → 알림 보낸 품목 수
  static Future<int> changeQty(List<StockChange> changes,
      {required String source, String? reason, String by = '', String note = '', String? countId}) async {
    if (changes.isEmpty) return 0;
    final j = await _post('/api/stock/qty', {
      'changes': [for (final c in changes) c.toMap()],
      'source': source,
      if (reason != null) 'reason': reason,
      if (by.trim().isNotEmpty) 'by': by.trim(),
      if (note.trim().isNotEmpty) 'note': note.trim(),
      if (countId != null) 'countId': countId,
    });
    return (j['alerted'] as num?)?.toInt() ?? 0;
  }

  /// 442차: 로트 폐기('waste' — 재고에서 뺌) · 유통기한 모르는 재고에 날짜 붙이기('label' — 수량 그대로). qty = 화면에서 본 개수
  static Future<void> changeLot(String itemId, {required String action, required String expires, required num qty, String by = '', String source = ''}) =>
      _post('/api/stock/lot', {
        'itemId': itemId,
        'action': action,
        'expires': expires,
        'qty': qty,
        if (by.trim().isNotEmpty) 'by': by.trim(),
        if (source.isNotEmpty) 'source': source,
      });

  /// 442차: 로트가 있는 품목만 구독 (유통기한 화면 — 읽기 = 로트 있는 품목 수). 매장 패드는 이미 구독 중인 재고 목록을 같이 써서 안 부름
  static Stream<List<StockItem>> watchLotItems() => StoreScope.col('stock_items')
      .where('lots', isNull: false)
      .snapshots()
      .metered()
      .map((s) => [for (final d in s.docs) StockItem.fromMap(d.id, d.data())].where((e) => e.active).toList());

  /// 292차: 패드 주문 자동 차감 되돌리기 (관리자 웹·매장 패드·사장님) — 뺀 만큼 다시 더함, 한 번만
  static Future<void> undoOrder(String logId) async {
    await _post('/api/stock/undo-order', {'logId': logId});
  }

  /// 317차: 업무 완료 뒤 사장님 폰 알림 (완료 유형에 알림을 켠 업무) → 알림 보낸 기기 수
  static Future<int> taskNotify({required String title, String text = '', String by = ''}) async {
    final j = await _post('/api/stock/task-notify', {
      'title': title,
      if (text.trim().isNotEmpty) 'text': text.trim(),
      if (by.trim().isNotEmpty) 'by': by.trim(),
    });
    return (j['pushed'] as num?)?.toInt() ?? 0;
  }

  /// 재고 부족 신고 (사장님 폰 알림) → 알림 보낸 기기 수
  static Future<int> report({String? itemId, String text = '', String by = ''}) async {
    final j = await _post('/api/stock/report', {
      if (itemId != null && itemId.isNotEmpty) 'itemId': itemId,
      if (text.trim().isNotEmpty) 'text': text.trim(),
      if (by.trim().isNotEmpty) 'by': by.trim(),
    });
    return (j['pushed'] as num?)?.toInt() ?? 0;
  }

  /// 사장님: 품목 '부족 알림' 켜기·끄기
  static Future<void> setAlertOn(String itemId, bool on) =>
      StoreScope.col('stock_items').doc(itemId).update({'alertOn': on, 'updatedAt': FieldValue.serverTimestamp()});

  /// 품목 하나의 입출고 기록 (최근 것부터 — 품목 안 컬렉션이라 색인 필요 없음)
  static Stream<List<StockHistory>> watchHistory(String itemId, {int limit = 100}) => StoreScope.col('stock_items')
      .doc(itemId)
      .collection('history')
      .orderBy('at', descending: true)
      .limit(limit)
      .snapshots()
      .metered()
      .map((s) => [for (final d in s.docs) StockHistory.fromMap(d.id, d.data())]);

  static Stream<List<StockLog>> watchLogs({int limit = 50}) => _logs
      .orderBy('at', descending: true)
      .limit(limit)
      .snapshots()
      .metered()
      .map((s) => [for (final d in s.docs) StockLog.fromMap(d.id, d.data())]);

  static Stream<List<StockReport>> watchReports({int limit = 50}) => _reports
      .orderBy('at', descending: true)
      .limit(limit)
      .snapshots()
      .metered()
      .map((s) => [for (final d in s.docs) StockReport.fromMap(d.id, d.data())]);

  /// 328차: 아직 처리 안 된(open) 신고 — 신고 창이 '이미 신고된 품목'을 보여 주려고 한 번만 읽음(색인 필요 없음, 최대 50개)
  static Future<List<StockReport>> loadOpenReports() async {
    final s = await _reports.where('status', isEqualTo: 'open').limit(50).get().metered();
    return [for (final d in s.docs) StockReport.fromMap(d.id, d.data())];
  }

  static Future<void> resolveReport(String id) =>
      _reports.doc(id).update({'status': 'done', 'doneAt': FieldValue.serverTimestamp()});

  /// 보관 중인 유통기한 (같음 조건 하나 — 색인 없음), 날짜 빠른 순
  static Stream<List<Expiry>> watchActiveExpiries() => _expiries
      .where('status', isEqualTo: 'active')
      .snapshots()
      .metered()
      .map((s) => [for (final d in s.docs) Expiry.fromMap(d.id, d.data())]..sort((a, b) => a.expires.compareTo(b.expires)));

  static Future<void> addExpiry({required String name, String qty = '', required String expires, String source = 'manual', String by = '', String? itemId, String? itemName, String? taskLogId}) =>
      _expiries.add(expiryDoc(name: name, qty: qty, expires: expires, source: source, by: by, itemId: itemId, itemName: itemName, taskLogId: taskLogId));

  /// 320차: 보관 중인 유통기한에 재고 품목 연결·바꾸기·풀기 (itemId가 null이면 연결 풀기) — 규칙: itemId·itemName만 바뀔 때만 허용
  static Future<void> setExpiryItem(String id, String? itemId, String? itemName) => _expiries.doc(id).update(
        itemId == null || itemId.isEmpty
            ? {'itemId': FieldValue.delete(), 'itemName': FieldValue.delete()}
            : {'itemId': itemId, 'itemName': _cut(itemName ?? '', 40)},
      );

  static String _cut(String s, int n) => s.trim().length > n ? s.trim().substring(0, n) : s.trim();

  static Map<String, dynamic> expiryDoc({required String name, String qty = '', required String expires, String source = 'manual', String by = '', String? itemId, String? itemName, String? taskLogId}) => {
        'name': name.trim().length > 40 ? name.trim().substring(0, 40) : name.trim(),
        'qty': qty.trim().length > 20 ? qty.trim().substring(0, 20) : qty.trim(),
        'expires': expires,
        'source': source,
        'by': by.trim().length > 20 ? by.trim().substring(0, 20) : by.trim(),
        if (itemId != null) 'itemId': itemId,
        if (itemId != null && itemName != null && itemName.trim().isNotEmpty) 'itemName': _cut(itemName, 40),
        if (taskLogId != null) 'taskLogId': taskLogId,
        'createdAt': FieldValue.serverTimestamp(),
        'status': 'active',
      };

  static Future<void> finishExpiry(String id, String status, {String by = ''}) => _expiries.doc(id).update({
        'status': status,
        'doneAt': FieldValue.serverTimestamp(),
        'doneBy': by.trim().length > 20 ? by.trim().substring(0, 20) : by.trim(),
      });

  // ───── 기록 CSV (관리자 웹) ─────

  static Future<List<StockLog>> logsRange(DateTime from, DateTime to) async {
    final s = await _logs
        .where('at', isGreaterThanOrEqualTo: Timestamp.fromDate(from))
        .where('at', isLessThan: Timestamp.fromDate(to))
        .orderBy('at')
        .limit(csvLimit)
        .get()
        .metered();
    return [for (final d in s.docs) StockLog.fromMap(d.id, d.data())];
  }

  static Future<List<StockReport>> reportsRange(DateTime from, DateTime to) async {
    final s = await _reports
        .where('at', isGreaterThanOrEqualTo: Timestamp.fromDate(from))
        .where('at', isLessThan: Timestamp.fromDate(to))
        .orderBy('at')
        .limit(csvLimit)
        .get()
        .metered();
    return [for (final d in s.docs) StockReport.fromMap(d.id, d.data())];
  }

  static Future<List<Expiry>> expiriesRange(DateTime from, DateTime to) async {
    final s = await _expiries
        .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(from))
        .where('createdAt', isLessThan: Timestamp.fromDate(to))
        .orderBy('createdAt')
        .limit(csvLimit)
        .get()
        .metered();
    return [for (final d in s.docs) Expiry.fromMap(d.id, d.data())];
  }

  static String _n(num? v) => v == null ? '' : (v == v.roundToDouble() ? v.toInt().toString() : v.toString());

  static String logsCsv(List<StockLog> logs) => toCsv(
        ['시각', '품목', '단위', '입출고', '조정 사유', '조정 개수', '조정 전 재고', '조정 후 재고', '어디서', '한 사람', '메모'],
        [
          for (final l in logs)
            for (final c in l.changes)
              if (c.after != (c.before ?? -1))
                [
                  l.at,
                  c.name,
                  c.unit,
                  c.after - (c.before ?? 0) >= 0 ? '입고' : '출고',
                  StockReason.name(l.reason),
                  _n(c.after - (c.before ?? 0)),
                  _n(c.before),
                  _n(c.after),
                  l.sourceName,
                  l.by,
                  l.note,
                ],
        ],
      );

  static String reportsCsv(List<StockReport> list) => toCsv(
        ['시각', '품목', '내용', '한 사람', '어디서', '상태'],
        [
          for (final r in list)
            [r.at, r.name, r.text, r.by, const {'pad': '매장 패드', 'web': '관리자 웹', 'phone': '휴대폰'}[r.from] ?? r.from, r.open ? '처리 전' : '처리함'],
        ],
      );

  static String expiriesCsv(List<Expiry> list) => toCsv(
        ['등록 시각', '품목', '개수', '유통기한', '등록', '한 사람', '상태', '끝낸 시각', '끝낸 사람', '연결한 재고 품목'],
        [
          for (final e in list)
            [e.createdAt, e.name, e.qty, e.expires, e.source == 'task' ? '업무(소분)' : '직접', e.by, Expiry.statusNames[e.status] ?? e.status, e.doneAt, e.doneBy, e.itemName],
        ],
      );
}

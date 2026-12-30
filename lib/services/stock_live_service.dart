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
  final String code; // 445차: 서버 오류 이름 (예: NO_PACK) — 모르면 ''
  StockLiveException(this.message, [this.code = '']);
  @override
  String toString() => message;
}

/// 239차: 조정 사유 (토스 재고관리 '조정 사유'처럼) — 서버 functions/src/stock-live.js REASONS와 같게
class StockReason {
  static const names = {
    'in': '입고', 'use': '사용', 'waste': '폐기', 'count': '재고 조사', 'fix': '수량 수정', 'task': '업무', 'etc': '기타',
    'order': '주문', 'undo': '주문 되돌림', // 292차: 패드 주문 자동 차감 (서버만 씀)
    'portion': '소분', 'revert': '되돌림', 'split': '소분 사용 변경', // 445차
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
  final bool pack; // 445차: 소분 전 재고의 기록
  final bool undone;
  final Map<String, (num d, num left)> lots; // 445차: 로트 ID → (바뀐 양, 그 뒤 남은 양)
  const StockHistory(this.id, this.at, this.delta, this.before, this.after, this.reason, this.source, this.by, this.note,
      {this.pack = false, this.undone = false, this.lots = const {}});

  bool get isIn => delta > 0;

  /// 되돌릴 수 있는 기록인지 (마지막 판단은 서버 — 이미 쓴 입고·소분은 서버가 막음)
  bool get revertable =>
      !undone && lots.isNotEmpty && const ['in', 'use', 'waste', 'etc', 'portion'].contains(reason) && source != 'order' && source != 'pos';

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
        pack: d['of'] == 'pack',
        undone: d['undoneAt'] != null,
        lots: {
          for (final x in (d['lots'] is List ? d['lots'] as List : const []))
            if (x is Map && x['id'] is String && x['d'] is num && x['left'] is num) x['id'] as String: (x['d'] as num, x['left'] as num),
        },
      );
}

/// 445차: 입고·소분 한 건의 기록 (stock_items/{id}/lots/{로트}) — 처음 수량. 지금 남은 양은 품목 문서의 lots·packs
class StockLotRecord {
  final String id;
  final bool pack; // true 소분 전 · false 사용 재고(소분)
  final String exp;
  final String on;
  final num qty0;
  final DateTime? at;
  final String by;
  const StockLotRecord(this.id, this.pack, this.exp, this.on, this.qty0, this.at, this.by);
  factory StockLotRecord.fromMap(String id, Map<String, dynamic> d) => StockLotRecord(
        id,
        d['of'] == 'pack',
        '${d['exp'] ?? ''}',
        '${d['on'] ?? ''}',
        d['qty0'] is num ? d['qty0'] as num : 0,
        d['at'] is Timestamp ? (d['at'] as Timestamp).toDate() : null,
        '${d['by'] ?? ''}',
      );
}

/// 446차: 상품 상세의 이력 표 한 줄 = 기록 + 지금 남은 양
class StockLotRow {
  final String id;
  final num? qty0; // 442차에 만든 로트는 처음 수량을 모름
  final num left;
  final String exp;
  final String on;
  const StockLotRow(this.id, this.qty0, this.left, this.exp, this.on);
  bool get soldOut => left <= 0;

  /// 기록([records], 최신 순)과 남은 로트([open])를 합쳐 최신 순으로
  static List<StockLotRow> build(List<StockLotRecord> records, List<StockLot> open) {
    final left = {for (final l in open) l.id: l};
    final rows = [for (final r in records) StockLotRow(r.id, r.qty0, left.remove(r.id)?.qty ?? 0, r.exp, r.on)];
    final rest = left.values.toList()..sort((a, b) => b.on.compareTo(a.on));
    return [...rows, for (final l in rest) StockLotRow(l.id, null, l.qty, l.exp, l.on)];
  }
}

class StockChange {
  final String itemId;
  final String mode; // 'set' 지금 수량으로 | 'add' 더하기(빼기는 음수)
  final num value;
  final String expires; // 442차: 입고(더하기)할 때 유통기한 'YYYY-MM-DD' — 없으면 ''
  final bool pack; // 445차: 소분 전 재고를 바꿈
  final bool lot; // 445차: 유통기한이 없어도 입고 한 건으로 기록
  const StockChange(this.itemId, this.mode, this.value, {this.expires = '', this.pack = false, this.lot = false});
  Map<String, dynamic> toMap() => {'itemId': itemId, 'mode': mode, 'value': value, if (expires.isNotEmpty) 'expires': expires, if (pack) 'of': 'pack', if (lot) 'lot': true};

  /// 446차: 재고 조사에서 센 숫자 {줄 ID: 숫자} → 바꿀 것 (소분 전 줄은 [kPackCountSuffix])
  static List<StockChange> fromCounts(Map<String, num> counts) => [
        for (final e in counts.entries)
          e.key.endsWith(kPackCountSuffix)
              ? StockChange(e.key.substring(0, e.key.length - kPackCountSuffix.length), 'set', e.value, pack: true)
              : StockChange(e.key, 'set', e.value),
      ];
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

  /// 442차: 재고 품목의 로트를 유통기한 한 줄로 (임박 개수 세기용 — source 'lot')
  static List<Expiry> fromLots(Iterable<StockItem> items) => [
        for (final it in items)
          for (final (l, unit) in [for (final l in it.lots) (l, it.unit), for (final l in it.packs) (l, it.packUnit)])
            if (l.exp.isNotEmpty)
              Expiry(id: 'lot:${it.id}:${l.id}', name: it.name, qty: '${stockNum(l.qty)}$unit', expires: l.exp, source: 'lot', itemId: it.id, itemName: it.name),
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
      throw StockLiveException('서버에 연결하지 못했어요. 인터넷 연결을 확인해 주세요.', 'NETWORK'); // 시간이 넘어 끊긴 것이면 서버엔 들어갔을 수도 있음
    }
    Map<String, dynamic> j = {};
    try {
      j = Map<String, dynamic>.from(jsonDecode(utf8.decode(res.bodyBytes)) as Map);
    } catch (_) {}
    if (res.statusCode == 404 && j['message'] == null) throw StockLiveException('서버에 재고 수량 기능이 아직 배포되지 않았어요.');
    if (res.statusCode != 200) throw StockLiveException((j['message'] ?? '저장하지 못했어요. (${res.statusCode})').toString(), '${j['error'] ?? ''}');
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

  /// 442차: 로트 폐기('waste' — 재고에서 뺌) · 기록 없는 재고에 유통기한 붙이기('label' — 수량 그대로). qty = 화면에서 본 개수
  static Future<void> changeLot(String itemId,
          {required String action, String lotId = '', String expires = '', required num qty, bool pack = false, String by = '', String source = ''}) =>
      _post('/api/stock/lot', {
        'itemId': itemId,
        'action': action,
        if (lotId.isNotEmpty) 'lotId': lotId,
        if (expires.isNotEmpty) 'expires': expires,
        'qty': qty,
        if (pack) 'of': 'pack',
        if (by.trim().isNotEmpty) 'by': by.trim(),
        if (source.isNotEmpty) 'source': source,
      });

  /// 445차: 소분 — 소분 전 1개가 줄고 소분 [count]개가 늘어남. [key]가 같으면 두 번 보내도 한 번만(8~40자)
  ///   소분 전이 없으면 code 'NO_PACK' → [force]로 다시 부르면 소분만 등록
  ///   응답이 끊기면 같은 key로 한 번 더 보냄. true = 이 호출 전에 이미 들어가 있던 소분
  static Future<bool> portion(String itemId,
          {required num count, required String expires, required String key, bool force = false, String by = '', String source = '', String note = ''}) async {
    final body = {
      'itemId': itemId,
      'count': count,
      'expires': expires,
      'key': key,
      if (force) 'force': true,
      if (by.trim().isNotEmpty) 'by': by.trim(),
      if (source.isNotEmpty) 'source': source,
      if (note.trim().isNotEmpty) 'note': note.trim(),
    };
    try {
      return (await _post('/api/stock/portion', body))['already'] == true;
    } on StockLiveException catch (e) {
      if (e.code != 'NETWORK') rethrow;
      await _post('/api/stock/portion', body);
      return false;
    }
  }

  /// 445차: 입고·사용·폐기·소분 되돌리기
  static Future<void> revert(String itemId, String historyId, {String by = '', String source = ''}) =>
      _post('/api/stock/undo', {'itemId': itemId, 'historyId': historyId, if (by.trim().isNotEmpty) 'by': by.trim(), if (source.isNotEmpty) 'source': source});

  /// 445차: 소분 사용 켜기·끄기 (관리자 웹·사장님만)
  static Future<void> setSplit(String itemId, bool on, {String unit = ''}) =>
      _post('/api/stock/split', {'itemId': itemId, 'on': on, if (unit.trim().isNotEmpty) 'unit': unit.trim()});

  static CollectionReference<Map<String, dynamic>> _itemSub(String itemId, String name) => StoreScope.col('stock_items').doc(itemId).collection(name);

  /// 446차: 입고·소분 기록 (최신 순)
  static Stream<List<StockLotRecord>> watchLots(String itemId, {int limit = 50}) => _itemSub(itemId, 'lots')
      .orderBy('at', descending: true)
      .limit(limit)
      .snapshots()
      .metered()
      .map((s) => [for (final d in s.docs) StockLotRecord.fromMap(d.id, d.data())]);

  static Future<List<StockLotRecord>> loadLots(String itemId) async {
    final s = await _itemSub(itemId, 'lots').orderBy('at', descending: true).limit(csvLimit).get().metered();
    return [for (final d in s.docs) StockLotRecord.fromMap(d.id, d.data())];
  }

  /// 446차: 로트 하나의 변동 내역 (오래된 것부터 — 같음 조건 하나라 색인 없음)
  static Future<List<StockHistory>> lotHistory(String itemId, String lotId) async {
    final s = await _itemSub(itemId, 'history').where('lotIds', arrayContains: lotId).get().metered();
    final list = [for (final d in s.docs) StockHistory.fromMap(d.id, d.data())];
    final zero = DateTime.fromMillisecondsSinceEpoch(0);
    return list..sort((a, b) => (a.at ?? zero).compareTo(b.at ?? zero));
  }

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

  /// 446차: 현재 재고 CSV — 남아 있는 입고·소분 건마다 한 줄, 기록 없는 재고·품절 상품도 한 줄
  static String itemsCsv(List<StockItem> items) => toCsv(
        ['제품명', '카테고리', '구분', '남은 양', '단위', '유통기한', '입고·소분 날짜', '상태'],
        [
          for (final it in items)
            for (final (label, qty, unit, lots, unknown) in [
              if (it.split) ('소분 전', it.packQty, it.packUnit, it.packs, it.unknownPack),
              (it.split ? '소분' : '재고', it.qty, it.unit, it.lots, it.unknownQty),
            ]) ...[
              for (final l in lots) [it.name, it.category, label, l.qty, unit, l.exp, l.on, '미품절'],
              if (unknown > 0) [it.name, it.category, label, unknown, unit, '', '', '미품절'],
              if ((qty ?? 0) <= 0) [it.name, it.category, label, qty, unit, '', '', qty == null ? '' : '품절'],
            ],
        ],
      );

  /// 446차: 상품 하나의 입고·소분 이력 CSV
  static String lotsCsv(StockItem it, List<StockLotRecord> records) => toCsv(
        ['제품명', '구분', '수량', '남은 양', '단위', '유통기한', '날짜', '품절 여부', '한 사람'],
        [
          for (final pack in [if (it.split) true, false])
            for (final r in StockLotRow.build([for (final x in records) if (x.pack == pack) x], pack ? it.packs : it.lots))
              [
                it.name, it.split ? (pack ? '소분 전' : '소분') : '입고', r.qty0, r.left, pack ? it.packUnit : it.unit, r.exp, r.on, r.soldOut ? '품절' : '미품절',
                records.where((x) => x.id == r.id).firstOrNull?.by ?? '',
              ],
        ],
      );
}

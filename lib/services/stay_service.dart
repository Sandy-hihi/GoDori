import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:http/http.dart' as http;

import 'package:boardpad/services/admin_session.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/usage_meter.dart';

/// 377차: 방 입실·인원 추가·퇴실 + 시간 요금 — 서버 functions/src/stay-routes.js(/api/stay/*), 계산은 src/time-pricing.js
///  - 입실 기록은 roomStatus/{방}.stay (서버만 씀) — 방 현황판이 이미 구독하는 문서라 읽기가 늘지 않음
///  - 이용 요금 설정은 settings/timePricing (관리자 웹 '이용 요금'이 씀, 서버가 퇴실 때 읽음)
class StayException implements Exception {
  final String message;
  final String code;
  StayException(this.message, [this.code = '']);
  @override
  String toString() => message;
}

/// roomStatus.stay — 손님 묶음(늦게 온 인원은 따로)
class StayGroup {
  final String id;
  final DateTime at;
  final Map<String, int> people; // 손님 구분 ID → 인원
  const StayGroup(this.id, this.at, this.people);
  int get count => people.values.fold(0, (s, n) => s + n);
}

/// 439차: 먼저 나간 손님 기록 (stay.left)
class StayLeft {
  final DateTime at;
  final int people;
  final int total;
  final bool sent;
  final String nothing; // 포스에 넣을 게 없었음: 'checkin'(입실 때 다 넣음) · 'zero'(0원이라 넣을 게 없음) · ''
  const StayLeft(this.at, this.people, this.total, this.sent, [this.nothing = '']);
}

class RoomStay {
  final int v;
  final DateTime startedAt;
  final List<StayGroup> groups; // 439차: 부분 퇴실로 0명이 된 묶음은 뺌
  final List<StayLeft> left;
  const RoomStay(this.v, this.startedAt, this.groups, [this.left = const []]);
  int get people => groups.fold(0, (s, g) => s + g.count);

  static RoomStay? fromStatus(Map<String, dynamic>? s) {
    final st = s?['stay'];
    if (st is! Map) return null;
    final raw = st['groups'];
    final groups = <StayGroup>[
      if (raw is List)
        for (final g in raw)
          if (g is Map && g['at'] is num)
            StayGroup(
              '${g['id'] ?? ''}',
              DateTime.fromMillisecondsSinceEpoch((g['at'] as num).toInt()),
              {
                if (g['people'] is Map)
                  for (final e in (g['people'] as Map).entries)
                    if (e.value is num && (e.value as num) > 0) '${e.key}': (e.value as num).toInt(),
              },
            ),
    ];
    groups.removeWhere((g) => g.count == 0); // 439차: 부분 퇴실로 다 나간 묶음
    if (groups.isEmpty) return null;
    final started = st['startedAt'] is num ? DateTime.fromMillisecondsSinceEpoch((st['startedAt'] as num).toInt()) : groups.first.at;
    final left = <StayLeft>[
      if (st['left'] is List)
        for (final x in st['left'] as List)
          if (x is Map && x['at'] is num)
            StayLeft(DateTime.fromMillisecondsSinceEpoch((x['at'] as num).toInt()), x['people'] is num ? (x['people'] as num).toInt() : 0,
                x['total'] is num ? (x['total'] as num).toInt() : 0, x['sent'] == true, x['nothing'] == true ? 'checkin' : x['nothing'] is String ? x['nothing'] as String : ''),
    ];
    return RoomStay(st['v'] is num ? (st['v'] as num).toInt() : 0, started, groups, left);
  }
}

/// 퇴실 계산 결과 (서버 quote)
class StayQuoteItem {
  final String guestName;
  final String planName;
  final int qty;
  final int? billed; // 청구 분 (정액이면 null)
  final int unitAmount;
  final int amount;
  final bool capped;
  final String? capFrom;
  const StayQuoteItem(this.guestName, this.planName, this.qty, this.billed, this.unitAmount, this.amount, this.capped, this.capFrom);
}

class StayQuoteGroup {
  final DateTime at;
  final int elapsedMin;
  final List<StayQuoteItem> items;
  const StayQuoteGroup(this.at, this.elapsedMin, this.items);
}

class StayQuote {
  final bool ok;
  final String? error;
  final int atMs;
  final int v;
  final int total;
  final List<StayQuoteGroup> groups;
  final String posMode; // 'plugin' | 'manual'
  final bool canSend;
  final String posReason;
  final List<String> posLines; // '일반 1시간 30분 × 3'
  final int? posTotal;
  final bool? posAmountOk;
  final List<String> posAlready; // 380차: 입실 때 포스에 이미 넣은 줄 ('일반 × 3', 'ALL DAY PASS × 1')
  final int alreadyAmount; // 그중 정액 금액
  final bool nothing; // 포스에 더 넣을 게 없음 (입실 때 다 넣음)
  final String alreadyNote; // 관리자가 지운 입실 주문 — 포스에 직접 넣었는지 확인
  const StayQuote({
    required this.ok,
    this.error,
    required this.atMs,
    required this.v,
    required this.total,
    required this.groups,
    required this.posMode,
    required this.canSend,
    required this.posReason,
    required this.posLines,
    this.posTotal,
    this.posAmountOk,
    this.posAlready = const [],
    this.alreadyAmount = 0,
    this.nothing = false,
    this.alreadyNote = '',
  });

  static int _i(Object? v) => v is num ? v.toInt() : 0;

  factory StayQuote.fromJson(Map<String, dynamic> j) {
    final q = j['quote'] is Map ? Map<String, dynamic>.from(j['quote'] as Map) : <String, dynamic>{};
    final pos = j['pos'] is Map ? Map<String, dynamic>.from(j['pos'] as Map) : <String, dynamic>{};
    return StayQuote(
      ok: j['ok'] == true,
      error: j['error'] as String?,
      atMs: _i(j['atMs']),
      v: _i(j['v']),
      total: _i(q['total']),
      groups: [
        for (final g in (q['groups'] as List? ?? const []))
          if (g is Map)
            StayQuoteGroup(
              DateTime.fromMillisecondsSinceEpoch(_i(g['atMs'])),
              _i(g['elapsedMin']),
              [
                for (final x in (g['items'] as List? ?? const []))
                  if (x is Map)
                    StayQuoteItem('${x['guestName'] ?? ''}', '${x['planName'] ?? ''}', _i(x['qty']), x['billed'] is num ? _i(x['billed']) : null,
                        _i(x['unitAmount']), _i(x['amount']), x['capped'] == true, x['capFrom'] as String?),
              ],
            ),
      ],
      posMode: '${pos['mode'] ?? 'manual'}',
      canSend: pos['canSend'] == true,
      posReason: '${pos['reason'] ?? ''}',
      posLines: [for (final l in (pos['lines'] as List? ?? const [])) if (l is Map) '${l['label'] ?? ''}'],
      posTotal: pos['posTotal'] is num ? _i(pos['posTotal']) : null,
      posAmountOk: pos['posAmountOk'] is bool ? pos['posAmountOk'] as bool : null,
      posAlready: [for (final l in (pos['already'] as List? ?? const [])) '$l'],
      alreadyAmount: _i(pos['alreadyAmount']),
      nothing: pos['nothing'] == true,
      alreadyNote: '${pos['alreadyNote'] ?? ''}',
    );
  }
}

/// 380차: 입실·인원 고치기·입실 취소 뒤 포스 쪽 알림 — 넣은 것 / 못 넣은 이유 / 직원이 포스에서 지울 것
class StayPosNote {
  final List<String> sent;
  final List<String> warn;
  final List<String> fix;
  const StayPosNote(this.sent, this.warn, this.fix);
  static List<String> _l(Object? v) => [for (final x in (v as List? ?? const [])) '$x'];
  factory StayPosNote.fromJson(Map<String, dynamic> j) => StayPosNote(_l(j['posSent']), _l(j['posWarn']), _l(j['posFix']));
}

/// 손님 구분(이용 요금 설정의 guests) — 입실 창 버튼용
class StayGuestType {
  final String id;
  final String name;
  // 390차: 고를 수 있는 때 — 요일(1=월~7=일, 비면 매일)·시간대('HH:MM', 비면 하루 종일). 셋 다 비면 언제나
  final Set<int> days;
  final String from;
  final String to;
  const StayGuestType(this.id, this.name, {this.days = const {}, this.from = '', this.to = ''});

  static int? _min(String s) {
    final m = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(s);
    return m == null ? null : int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!);
  }

  /// [t]에 온 손님에게 고를 수 있는지 (서버 time-pricing.js guestAvailable과 같은 규칙 — 밤을 넘기면 자정 뒤는 전날 요일)
  bool availableAt(DateTime t) {
    final f = _min(from);
    final e = _min(to);
    bool okDay(int d) => days.isEmpty || days.contains(d);
    final day = t.weekday;
    final min = t.hour * 60 + t.minute;
    if (f == null && e == null) return okDay(day);
    final a = f ?? 0;
    final b = e ?? 24 * 60;
    if (a <= b) return okDay(day) && min >= a && min < b;
    if (min >= a) return okDay(day);
    if (min < b) return okDay(day == 1 ? 7 : day - 1);
    return false;
  }
}

class StayService {
  static Future<Map<String, dynamic>> _call(String path, Map<String, dynamic> body) async {
    final token = await AdminSession.idToken();
    if (token == null) throw StayException('로그인이 풀렸어요. 다시 로그인해 주세요.');
    final uri = Uri.parse('${AdminSession.apiOrigin()}$path');
    http.Response res;
    try {
      res = await http
          .post(uri, headers: {'content-type': 'application/json', 'authorization': 'Bearer $token'}, body: jsonEncode(body))
          .timeout(const Duration(seconds: 30));
    } on TimeoutException {
      throw StayException('서버 응답이 늦어요. 잠시 후 다시 시도해 주세요.');
    } catch (_) {
      throw StayException('서버에 연결하지 못했어요. 인터넷 연결을 확인해 주세요.');
    }
    Map<String, dynamic> out = {};
    try {
      final d = jsonDecode(utf8.decode(res.bodyBytes));
      if (d is Map<String, dynamic>) out = d;
    } catch (_) {}
    if (res.statusCode != 200) {
      if (res.statusCode == 404 && out['message'] == null) throw StayException('서버에 입실·퇴실 기능이 아직 배포되지 않았어요. (배포 4번)');
      throw StayException(out['message']?.toString() ?? '요청을 처리하지 못했어요. (${res.statusCode})', '${out['error'] ?? ''}');
    }
    return out;
  }

  /// 입실(빈 방) 또는 인원 추가(이미 입실한 방 — 그 사람은 지금부터 따로 계산). minutesAgo: 몇 분 전에 왔는지
  static Future<StayPosNote> checkin(int room, Map<String, int> people, {int minutesAgo = 0}) async => StayPosNote.fromJson(
      await _call('/api/stay/checkin', {'room': room, 'people': people, if (minutesAgo > 0) 'minutesAgo': minutesAgo}));

  /// 묶음 인원·온 시각 고치기 (인원이 모두 0이면 그 묶음 지움)
  static Future<StayPosNote> editGroup(int room, String groupId, Map<String, int> people, {int? minutesAgo}) async => StayPosNote.fromJson(
      await _call('/api/stay/group', {'room': room, 'groupId': groupId, 'people': people, if (minutesAgo != null) 'minutesAgo': minutesAgo}));

  static Future<StayPosNote> cancel(int room) async => StayPosNote.fromJson(await _call('/api/stay/cancel', {'room': room}));

  /// 428차: 포스 결제로 정리된 입실 기록 되살리기
  static Future<void> restore(int room) => _call('/api/stay/restore', {'room': room});

  /// [leave] 439차 부분 퇴실 — [{groupId, people: {손님 구분: 인원}}] 그 사람들만 계산
  static Future<StayQuote> quote(int room, {List<Map<String, dynamic>>? leave}) async =>
      StayQuote.fromJson(await _call('/api/stay/quote', {'room': room, if (leave != null) 'leave': leave}));

  /// 계산 창에서 본 그 시각(atMs)·그 입실 기록(v)으로 퇴실. send면 포스로. [leave]면 그 사람들만 먼저 퇴실
  static Future<Map<String, dynamic>> checkout(StayQuote q, int room, {required bool send, List<Map<String, dynamic>>? leave}) =>
      _call('/api/stay/checkout', {'room': room, 'atMs': q.atMs, 'v': q.v, 'total': q.total, 'send': send, if (leave != null) 'leave': leave}); // total: 계산 창 금액과 다르면 서버가 거절

  /// 관리자 웹 설정 미리보기 — 저장 전 설정으로
  static Future<StayQuote> preview(Map<String, dynamic> pricing, List<Map<String, dynamic>> groups) async =>
      StayQuote.fromJson(await _call('/api/stay/preview', {'pricing': pricing, 'groups': groups}));

  // ── 이용 요금 설정 (settings/timePricing) ──
  static DocumentReference<Map<String, dynamic>> get _doc => StoreScope.col('settings').doc('timePricing');

  static Future<Map<String, dynamic>?> loadPricing() async {
    final d = await _doc.get();
    if (!d.metadata.isFromCache) UsageMeter.addReads(1);
    return d.data();
  }

  static Future<void> savePricing(Map<String, dynamic> pricing) =>
      _doc.set({...pricing, 'updatedAt': FieldValue.serverTimestamp()});

  /// 입실 창 손님 구분 버튼 — 이번 실행에서 한 번 읽고 기억(설정을 바꾸면 forget)
  static List<StayGuestType>? _guests;
  static Future<List<StayGuestType>> guestTypes({bool fresh = false}) async {
    if (!fresh && _guests != null) return _guests!;
    final p = await loadPricing();
    final raw = p?['guests'];
    _guests = [
      if (raw is List)
        for (final g in raw)
          if (g is Map && '${g['id'] ?? ''}'.isNotEmpty)
            StayGuestType(
              '${g['id']}',
              '${g['name'] ?? ''}',
              days: {if (g['show'] is Map) for (final d in ((g['show'] as Map)['days'] as List? ?? const [])) if (d is num) d.toInt()},
              from: g['show'] is Map ? '${(g['show'] as Map)['from'] ?? ''}' : '',
              to: g['show'] is Map ? '${(g['show'] as Map)['to'] ?? ''}' : '',
            ),
    ];
    return _guests!;
  }

  static void forgetGuests() => _guests = null;
}

/// '1시간 25분'
String stayDuration(int minutes) {
  final m = minutes < 0 ? 0 : minutes;
  if (m < 60) return '$m분';
  return '${m ~/ 60}시간${m % 60 == 0 ? '' : ' ${m % 60}분'}';
}

String stayWon(int v) => '${v.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',')}원';

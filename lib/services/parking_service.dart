import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:http/http.dart' as http;

import 'package:boardpad/services/admin_session.dart';

import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/usage_meter.dart';
import 'package:boardpad/utils/csv_export.dart';

/// 233차 주차 관리 (claude/매장패드-업그레이드-계획.md 2단계)
/// stores/{매장}/parking/{자동 ID}
///   { status: 'waiting'|'answered'|'cancelled', note, from: 'web'|'phone', requestedAt,
///     answer: 'yes'|'no'|'text', text, answeredAt, answeredBy: 'pad'|'web' }
/// - 사장님(관리자 웹·휴대폰 앱)이 요청 → 매장용 패드(방 0)가 소리 + 창 → 있음/없음/직접 쓰기
/// - 답은 서버로(/api/parking/answer — functions/src/owner-push.js): 서버가 답을 쓰고 사장님으로 로그인한 폰 앱에 알림
/// - 기록은 지우지 않음(보안 규칙 delete 막음) — 관리자 웹에서 기간을 골라 CSV
/// - 운영자가 허용한 매장(features.parking)만 읽고 씀 (firestore.rules '주차 관리')
class ParkingRequest {
  final String id;
  final String status;
  final String note;
  final String from;
  final DateTime? requestedAt;
  final String answer;
  final String text;
  final DateTime? answeredAt;
  final String answeredBy;

  const ParkingRequest({
    required this.id,
    this.status = 'waiting',
    this.note = '',
    this.from = 'web',
    this.requestedAt,
    this.answer = '',
    this.text = '',
    this.answeredAt,
    this.answeredBy = '',
  });

  factory ParkingRequest.fromMap(String id, Map<String, dynamic> d) {
    DateTime? t(Object? v) => v is Timestamp ? v.toDate() : null;
    String s(Object? v) => v is String ? v : '';
    return ParkingRequest(
      id: id,
      status: s(d['status']).isEmpty ? 'waiting' : s(d['status']),
      note: s(d['note']),
      from: s(d['from']),
      requestedAt: t(d['requestedAt']),
      answer: s(d['answer']),
      text: s(d['text']),
      answeredAt: t(d['answeredAt']),
      answeredBy: s(d['answeredBy']),
    );
  }

  bool get waiting => status == 'waiting';

  /// 30분 넘게 답이 없으면 '응답 없음'으로 봄 (패드에도 더 안 띄움). 시각을 아직 모르면(방금 보냄) 안 지남
  bool expired(DateTime now) =>
      waiting && requestedAt != null && now.difference(requestedAt!) > ParkingService.expireAfter;

  /// 지금 패드가 답해야 하는 요청
  bool open(DateTime now) => waiting && !expired(now);

  /// '있음' · '없음' · '' (직접 쓰기만)
  String get answerLabel => switch (answer) { 'yes' => '있음', 'no' => '없음', _ => '' };

  /// 목록·CSV에 쓰는 결과 한 줄 — '있음 · 지하 2층' / '없음' / '지하 2층' / '기다리는 중' / '응답 없음' / '취소함'
  String result(DateTime now) {
    if (status == 'cancelled') return '취소함';
    if (waiting) return expired(now) ? '응답 없음' : '기다리는 중';
    return [answerLabel, text].where((e) => e.isNotEmpty).join(' · ');
  }
}

class ParkingException implements Exception {
  final String message;
  ParkingException(this.message);
  @override
  String toString() => message;
}

class ParkingService {
  static const maxText = 100;
  static const expireAfter = Duration(minutes: 30);
  static const csvLimit = 3000;

  static CollectionReference<Map<String, dynamic>> get _col => StoreScope.col('parking');

  static List<ParkingRequest> _list(QuerySnapshot<Map<String, dynamic>> s) =>
      s.docs.map((d) => ParkingRequest.fromMap(d.id, d.data())).toList();

  /// 매장용 패드: 답을 기다리는 요청 (같음 조건 하나라 색인 필요 없음). 새로 들어온 것 + 서버 확인 여부를 같이
  static Stream<QuerySnapshot<Map<String, dynamic>>> watchWaitingRaw() =>
      _col.where('status', isEqualTo: 'waiting').snapshots(includeMetadataChanges: true).metered();

  static List<ParkingRequest> listOf(QuerySnapshot<Map<String, dynamic>> s) => _list(s);

  /// 최근 요청 (관리자 웹·패드 [주차] 탭)
  static Stream<List<ParkingRequest>> watchRecent({int limit = 30}) =>
      _col.orderBy('requestedAt', descending: true).limit(limit).snapshots().metered().map(_list);

  /// 요청 하나 (패드 창이 '다른 곳에서 답함'을 알아채려고)
  static Stream<ParkingRequest?> watchOne(String id) => _col.doc(id).snapshots().map(
        (d) => d.exists ? ParkingRequest.fromMap(d.id, d.data()!) : null,
      );

  /// 사장님: 주차 자리 확인 요청
  static Future<void> request(String note, {String from = 'web'}) => _col.add({
        'status': 'waiting',
        'note': _cut(note),
        'from': from,
        'requestedAt': FieldValue.serverTimestamp(),
      });

  /// 매장용 패드: 답하기 — answer 'yes'·'no'·'text'(직접 쓴 글만). 서버가 쓰고 사장님 폰에 알림 → 알림 보낸 기기 수
  /// 실패하면 [ParkingException] (이미 답함·인터넷 끊김 등 — 문구를 그대로 보여 주면 됨)
  static Future<int> answer(String id, String answer, String text) async {
    final token = await AdminSession.idToken();
    if (token == null) throw ParkingException('로그인이 풀렸어요. 다시 로그인해 주세요.');
    http.Response res;
    try {
      res = await http
          .post(
            Uri.parse('${AdminSession.apiOrigin()}/api/parking/answer'),
            headers: {'content-type': 'application/json', 'authorization': 'Bearer $token'},
            body: jsonEncode({'id': id, 'answer': answer, 'text': _cut(text)}),
          )
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      throw ParkingException('서버에 연결하지 못했어요. 인터넷 연결을 확인해 주세요.');
    }
    Map<String, dynamic> j = {};
    try {
      j = Map<String, dynamic>.from(jsonDecode(utf8.decode(res.bodyBytes)) as Map);
    } catch (_) {}
    if (res.statusCode == 404 && j['message'] == null) throw ParkingException('서버에 주차 답하기가 아직 배포되지 않았어요.');
    if (res.statusCode != 200) throw ParkingException((j['message'] ?? '보내지 못했어요. (${res.statusCode})').toString());
    return (j['pushed'] as num?)?.toInt() ?? 0;
  }

  /// 사장님: 기다리는 요청 취소
  static Future<void> cancel(String id) => _col.doc(id).update({
        'status': 'cancelled',
        'answeredAt': FieldValue.serverTimestamp(),
      });

  /// CSV용: 기간 [from, to) 안의 요청 (requestedAt 한 칸 범위라 색인 필요 없음)
  static Future<List<ParkingRequest>> range(DateTime from, DateTime to) async {
    final s = await _col
        .where('requestedAt', isGreaterThanOrEqualTo: Timestamp.fromDate(from))
        .where('requestedAt', isLessThan: Timestamp.fromDate(to))
        .orderBy('requestedAt')
        .limit(csvLimit)
        .get()
        .metered();
    return _list(s);
  }

  static String csv(List<ParkingRequest> list, DateTime now) => toCsv(
        ['요청 시각', '요청 메모', '요청한 곳', '결과', '답', '직접 쓴 글', '답한 시각', '답한 곳', '걸린 시간(분)'],
        [
          for (final r in list)
            [
              r.requestedAt,
              r.note,
              r.from == 'phone' ? '휴대폰' : '관리자 웹',
              r.result(now),
              r.answerLabel,
              r.text,
              r.status == 'answered' ? r.answeredAt : null,
              switch (r.answeredBy) { 'pad' => '매장 패드', 'web' => '관리자 웹', _ => '' },
              (r.status == 'answered' && r.requestedAt != null && r.answeredAt != null)
                  ? r.answeredAt!.difference(r.requestedAt!).inMinutes
                  : null,
            ],
        ],
      );

  static String _cut(String s) {
    final t = s.trim();
    return t.length > maxText ? t.substring(0, maxText) : t;
  }
}

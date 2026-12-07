import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/usage_meter.dart';

/// 270차 주차 차량 기록 — 우리 매장 주차 자리에 누가 대 놨는지 (주차 관리 기능 안, 직원용이라 한국어만)
/// stores/{매장}/parkedCars/{자동 ID}
///   { plate, room(0 = 안 정함), people(0 = 안 정함), note, inAt, out, outAt, by: 'web'|'pad', expireAt }
/// - 관리자 웹 '주차 관리'와 매장용 패드(방 0) [주차] 탭에서 넣고·고치고·출차·지우기 (둘 다 관리자 토큰)
/// - 차량 번호는 개인정보라 오래 두지 않음: expireAt이 지나면 Firestore TTL이 문서를 지움
///   (출차하면 7일 뒤, 출차를 잊으면 들어온 지 30일 뒤). TTL 정책은 한 번 켜야 함 — 다음 배포.txt NOTE
///   TTL이 켜지기 전에도 화면은 expireAt 지난 기록을 안 보여 줌
/// - CSV(주차 확인 요청 기록)에는 차량 번호를 넣지 않음
/// - 271차 방 퇴실 10분 뒤 자동 출차: 서버가 퇴실(포스 테이블 비움 · 관리자 '방 비우기') 때 그 방 차에
///   autoOutAt(퇴실 + 10분)·autoOutBy('pos'|'clear')·expireAt(+7일)을 씀 (functions/src/toss-data.js markParkedLeft).
///   앱은 autoOutAt이 지나면 출차로 보여 줌(문서를 다시 쓰지 않음). 10분 안엔 '퇴실함 · HH:MM 자동 출차'
/// - 주차 칸 수: settings/parking.spaces (매장 설정, 0 = 정하지 않음)
/// - 읽기: 화면을 연 동안 최근 [watchLimit]건 리스너 하나 (TTL로 오래된 기록이 지워져서 몇십 건 이하)
class ParkedCar {
  final String id;
  final String plate;
  final int room;
  final int people;
  final String note;
  final DateTime? inAt;
  final bool out;
  final DateTime? outAt;
  final String by;
  final DateTime? expireAt;
  final DateTime? autoOutAt; // 271차

  const ParkedCar({
    required this.id,
    this.plate = '',
    this.room = 0,
    this.people = 0,
    this.note = '',
    this.inAt,
    this.out = false,
    this.outAt,
    this.by = '',
    this.expireAt,
    this.autoOutAt,
  });

  factory ParkedCar.fromMap(String id, Map<String, dynamic> d) {
    DateTime? t(Object? v) => v is Timestamp ? v.toDate() : null;
    String s(Object? v) => v is String ? v : '';
    int n(Object? v) => v is num ? v.toInt() : 0;
    return ParkedCar(
      id: id,
      plate: s(d['plate']),
      room: n(d['room']),
      people: n(d['people']),
      note: s(d['note']),
      inAt: t(d['inAt']),
      out: d['out'] == true,
      outAt: t(d['outAt']),
      by: s(d['by']),
      expireAt: t(d['expireAt']),
      autoOutAt: t(d['autoOutAt']),
    );
  }

  /// 지울 때가 지난 기록 (TTL이 아직 안 지웠어도 화면에 안 보임)
  bool expired(DateTime now) => expireAt != null && now.isAfter(expireAt!);

  /// 271차: 퇴실 10분 뒤 자동 출차 시각이 지남
  bool autoOut(DateTime now) => !out && autoOutAt != null && !now.isBefore(autoOutAt!);

  /// 지금 주차 중
  bool parked(DateTime now) => !out && !expired(now) && !autoOut(now);

  /// 271차: 방은 퇴실했고 곧 자동 출차 (주차 중으로 셈)
  bool leaving(DateTime now) => parked(now) && autoOutAt != null;

  /// 출차한 차 (손으로 [출차] 또는 자동 출차) — 최근 출차 목록
  bool gone(DateTime now) => (out || autoOut(now)) && !expired(now);

  /// 출차 시각 (자동 출차면 그 시각)
  DateTime? leftAt(DateTime now) => out ? outAt : (autoOut(now) ? autoOutAt : null);

  /// 들어온 지 12시간 넘게 출차 안 함 — '출차를 잊었나요?' 표시
  bool stale(DateTime now) => parked(now) && autoOutAt == null && inAt != null && now.difference(inAt!) > const Duration(hours: 12);
}

class ParkedCarService {
  static const maxPlate = 12;
  static const maxNote = 50;
  static const maxPeople = 99;
  static const maxSpaces = 50; // firestore.rules settings/parking과 같게
  static const keepAfterOut = Duration(days: 7);
  static const keepIfForgotten = Duration(days: 30);
  static const watchLimit = 60;

  static CollectionReference<Map<String, dynamic>> get _col => StoreScope.col('parkedCars');
  static DocumentReference<Map<String, dynamic>> get _settings => StoreScope.col('settings').doc('parking');

  /// 차량 번호 정리: 띄어쓰기 빼고 [maxPlate]자까지 ('12가 3456' → '12가3456')
  static String cleanPlate(String s) {
    final t = s.replaceAll(RegExp(r'\s+'), '');
    return t.length > maxPlate ? t.substring(0, maxPlate) : t;
  }

  static String cleanNote(String s) {
    final t = s.trim();
    return t.length > maxNote ? t.substring(0, maxNote) : t;
  }

  /// 최근 기록 (주차 중 + 최근 출차). 들어온 순서 최신 먼저 — 한 칸 정렬이라 색인 필요 없음
  static Stream<List<ParkedCar>> watchRecent() => _col
      .orderBy('inAt', descending: true)
      .limit(watchLimit)
      .snapshots()
      .metered()
      .map((s) => s.docs.map((d) => ParkedCar.fromMap(d.id, d.data())).toList());

  /// 주차 칸 수 (0 = 정하지 않음)
  static int spacesOf(Map<String, dynamic>? d) {
    final v = d?['spaces'];
    return v is num ? v.toInt().clamp(0, maxSpaces) : 0;
  }

  static Stream<int> watchSpaces() => _settings.snapshots().map((d) => spacesOf(d.data()));

  static Future<int> loadSpaces() async {
    try {
      return spacesOf((await _settings.get()).data());
    } catch (_) {
      return 0;
    }
  }

  /// 매장 설정: 주차 칸 수 저장
  static Future<void> saveSpaces(int spaces) => _settings.set({
        'spaces': spaces.clamp(0, maxSpaces),
        'updatedAt': FieldValue.serverTimestamp(),
      });

  /// 차 넣기
  static Future<void> add({required String plate, int room = 0, int people = 0, String note = '', String by = 'web'}) {
    final p = cleanPlate(plate);
    if (p.length < 2) throw ArgumentError('차량 번호를 2자 이상 써 주세요.');
    return _col.add({
      'plate': p,
      'room': room.clamp(0, 30),
      'people': people.clamp(0, maxPeople),
      'note': cleanNote(note),
      'inAt': FieldValue.serverTimestamp(),
      'out': false,
      'by': by,
      'expireAt': Timestamp.fromDate(DateTime.now().add(keepIfForgotten)),
    });
  }

  /// 고치기 (차량 번호·방·인원·메모만). 271차: 방을 바꾸면 예전 방 퇴실로 걸린 자동 출차는 지움
  static Future<void> edit(String id,
      {required String plate, int room = 0, int people = 0, String note = '', bool roomChanged = false}) {
    final p = cleanPlate(plate);
    if (p.length < 2) throw ArgumentError('차량 번호를 2자 이상 써 주세요.');
    return _col.doc(id).update({
      'plate': p,
      'room': room.clamp(0, 30),
      'people': people.clamp(0, maxPeople),
      'note': cleanNote(note),
      if (roomChanged) ...{
        'autoOutAt': FieldValue.delete(),
        'autoOutBy': FieldValue.delete(),
        'expireAt': Timestamp.fromDate(DateTime.now().add(keepIfForgotten)),
      },
    });
  }

  /// 출차 — [keepAfterOut] 뒤 지워짐 (자동 출차 표시는 지움)
  static Future<void> checkOut(String id) => _col.doc(id).update({
        'out': true,
        'outAt': FieldValue.serverTimestamp(),
        'expireAt': Timestamp.fromDate(DateTime.now().add(keepAfterOut)),
        'autoOutAt': FieldValue.delete(),
        'autoOutBy': FieldValue.delete(),
      });

  /// 출차 되돌리기 (잘못 누름 · 271차 자동 출차 취소 — 손님이 아직 있을 때)
  static Future<void> undoOut(String id) => _col.doc(id).update({
        'out': false,
        'outAt': FieldValue.delete(),
        'expireAt': Timestamp.fromDate(DateTime.now().add(keepIfForgotten)),
        'autoOutAt': FieldValue.delete(),
        'autoOutBy': FieldValue.delete(),
      });

  /// 잘못 넣은 기록 지우기
  static Future<void> remove(String id) => _col.doc(id).delete();
}

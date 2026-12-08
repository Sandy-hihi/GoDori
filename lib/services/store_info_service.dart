import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:boardpad/services/store_scope.dart';

/// 매장 정보(전화번호 등)를 Firestore `settings/storeInfo` 문서에서 읽어옵니다.
/// 소스코드에 개인정보를 남기지 않기 위해 기본값을 두지 않습니다.
/// 120차: 관리자 웹 '매장 설정 > 매장 전화번호'에서 `phoneNumber`(문자열)를 바꿈 (예전엔 Firebase 콘솔에서만)
/// 292차: 같은 문서에 영업 시간 `hours` = { open:'HH:MM', close:'HH:MM', lastOrder?:'HH:MM', closedDays:[1=월 … 7=일] }
///   (관리자 웹 '매장 설정 > 영업 시간'). 홈 '영업시간' 위젯·서버(인기 순위 예약 작업·포스 플러그인 확인 간격)가 씀.
///   패드는 전화번호와 한 번에 읽어서 10분 기억 → 영업 시간 때문에 읽기가 늘지 않음.
/// 299차: 같은 문서에 난이도 설정 `difficulty` = { levels:[{id,ko,en,zh,ja,color,max}×6] } (관리자 웹 '보드게임 관리 > 난이도 설정').
///   utils/difficulty_config.dart가 읽음 — 없으면 기본값(플랫폼6 기준). 이미 읽는 문서라 서버 읽기는 늘지 않음.
class StoreInfoService {
  static Future<Map<String, dynamic>>? _infoFuture;
  static String? _infoStore; // 어느 매장 정보를 기억 중인지 (매장이 바뀌면 다시 읽음)
  static DateTime? _infoAt; // 120차: 읽은 시각 — 10분 지나면 다시 읽음(관리자 웹에서 바꾸면 패드에도 반영되게)
  static const _maxAge = Duration(minutes: 10);

  static DocumentReference<Map<String, dynamic>> get _doc => StoreScope.col('settings').doc('storeInfo');

  /// 전화번호로 쓸 수 있는 글자 (firestore.rules settings/storeInfo와 같게): 숫자·+·괄호·-·띄어쓰기, 20자까지
  static final phonePattern = RegExp(r'^[0-9+() -]{0,20}$');

  /// 매장 정보 문서 (10분 동안 재사용, 실패하면 다음 호출 때 다시 시도)
  static Future<Map<String, dynamic>> info({bool force = false}) {
    if (!StoreScope.isSet) return Future.value(const {});
    final at = _infoAt;
    if (force || _infoStore != StoreScope.id || at == null || DateTime.now().difference(at) > _maxAge) {
      _infoStore = StoreScope.id;
      _infoFuture = null;
    }
    if (_infoFuture == null) _infoAt = DateTime.now();
    return _infoFuture ??= _load();
  }

  /// 전화번호 (없으면 빈 글자)
  static Future<String> phoneNumber() => info().then((d) {
        final v = d['phoneNumber'];
        return v is String ? v : '';
      });

  /// 292차: 영업 시간 원본 값 (없으면 null) — StoreHours.fromOptions로 읽음
  static Future<Map<String, dynamic>?> hours() => info().then((d) => hoursOf(d));

  static Map<String, dynamic>? hoursOf(Map<String, dynamic>? d) {
    final h = d?['hours'];
    return h is Map ? Map<String, dynamic>.from(h) : null;
  }

  /// 관리자 웹: 지금 저장된 전화번호 (바뀌면 다시 알려 줌)
  static Stream<String> watchPhone() => _doc.snapshots().map((d) {
        final v = d.data()?['phoneNumber'];
        return v is String ? v : '';
      });

  /// 292차 관리자 웹: 지금 저장된 영업 시간 (없으면 null)
  static Stream<Map<String, dynamic>?> watchHours() => _doc.snapshots().map((d) => hoursOf(d.data()));

  /// 관리자 웹: 전화번호 저장 (빈칸이면 손님 패드에 안 보임)
  static Future<void> savePhone(String phone) async {
    final v = phone.trim();
    if (!phonePattern.hasMatch(v)) throw ArgumentError('전화번호는 숫자·-·+·괄호로 20자까지 입력해 주세요.');
    await _doc.set({'phoneNumber': v, 'updatedAt': FieldValue.serverTimestamp()}, SetOptions(merge: true));
    _infoFuture = null; // 이 기기에서는 바로 새 값으로
  }

  /// 292차 관리자 웹: 영업 시간 저장. null이면 지움 = 빈 값 {} 저장(영업 시간 안 씀)
  ///   — 필드를 아예 없애면 홈 위젯이 예전 위젯 설정 값으로 돌아가서, '지움'은 빈 값으로 남김
  ///   open·close·lastOrder는 'HH:MM'(lastOrder는 빈 글자 가능), closedDays는 1=월 … 7=일
  static Future<void> saveHours(Map<String, dynamic>? hours) async {
    await _doc.set(
      {'hours': hours ?? <String, dynamic>{}, 'updatedAt': FieldValue.serverTimestamp()},
      SetOptions(merge: true),
    );
    _infoFuture = null;
  }

  /// 299차 관리자 웹: 난이도 설정 저장. null이면 지움 = 기본값으로 되돌림
  static Future<void> saveDifficulty(Map<String, dynamic>? difficulty) async {
    await _doc.set(
      {'difficulty': difficulty ?? FieldValue.delete(), 'updatedAt': FieldValue.serverTimestamp()},
      SetOptions(merge: true),
    );
    _infoFuture = null;
  }

  static Future<Map<String, dynamic>> _load() async {
    try {
      final doc = await _doc.get();
      return doc.data() ?? const {};
    } catch (_) {
      // 네트워크 오류 등 — 다음 호출 때 다시 읽음
      _infoFuture = null;
      return const {};
    }
  }
}

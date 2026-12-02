import 'package:boardpad/services/admin_session.dart';
import 'package:boardpad/services/store_scope.dart';

/// 매장별 기능 켜기·끄기 (59차) — Firestore stores/{매장}.features (누구나 읽기, 쓰기는 서버만)
///   adminDashboard  패드 방 번호 0 관리자 대시보드(주문 현황). 사장님이 관리자 웹 '매장 설정'에서 바꿈 (기본 켜짐)
///   tossPos         토스 POS 연동. 운영자 페이지에서만 바꿈, 사장님은 보기만 (기본 꺼짐)
///   stock           재고관리(148차) — 신청한 매장만 운영자가 켬 (기본 꺼짐). 켜지면 관리자 웹 '재고관리' 탭 + 재고 앱
///   p6Sync          월 정액권 앱 게임 연동(149차) — 운영자가 켬 (기본 꺼짐). 켜지면 보드게임 관리 [정액권 앱과 맞추기] + 정액권 앱 신호 받기
///   232차 매장용 패드(방 0) 업무·재고·주차 — '운영자 허용 + 사장님 사용'
///     tasks·stock·parking            운영자가 허용 (운영자 페이지)
///     useTasks·useStock·useParking   사장님이 관리자 웹 매장 설정에서 '사용' (허용된 것만 스위치가 보임)
///     tasksOn·stockOn·parkingOn = 허용 && 사용 → 이때만 패드 탭·관리자 웹 메뉴가 보임
///     useStock 기본 true — 예전부터 재고관리를 쓰던 매장은 그대로 보이게
///   autoUpdate      240차: 매장 태블릿 앱 새 버전을 손님이 없는 빈 시간에 설치 창으로 띄움 (사장님이 켬, 기본 꺼짐)
/// 서버 쪽 기본값·검사는 functions/src/stores.js FEATURE_DEFAULTS 와 같아야 함
class StoreFeatures {
  final bool adminDashboard;
  final bool tossPos;
  final bool stock;
  final bool p6Sync;
  final bool tasks;
  final bool parking;
  final bool useTasks;
  final bool useStock;
  final bool useParking;
  final bool autoUpdate;

  const StoreFeatures({
    this.adminDashboard = true,
    this.tossPos = false,
    this.stock = false,
    this.p6Sync = false,
    this.tasks = false,
    this.parking = false,
    this.useTasks = false,
    this.useStock = true,
    this.useParking = false,
    this.autoUpdate = false,
  });

  /// 232차: 허용 && 사용
  bool get tasksOn => tasks && useTasks;
  bool get stockOn => stock && useStock;
  bool get parkingOn => parking && useParking;

  static const defaults = StoreFeatures();

  factory StoreFeatures.fromStoreData(Map<String, dynamic>? data) {
    final f = data?['features'];
    if (f is! Map) return defaults;
    bool b(String k, bool def) => f[k] is bool ? f[k] as bool : def;
    return StoreFeatures(
      adminDashboard: b('adminDashboard', defaults.adminDashboard),
      tossPos: b('tossPos', defaults.tossPos),
      stock: b('stock', defaults.stock),
      p6Sync: b('p6Sync', defaults.p6Sync),
      tasks: b('tasks', defaults.tasks),
      parking: b('parking', defaults.parking),
      useTasks: b('useTasks', defaults.useTasks),
      useStock: b('useStock', defaults.useStock),
      useParking: b('useParking', defaults.useParking),
      autoUpdate: b('autoUpdate', defaults.autoUpdate),
    );
  }
}

class StoreFeaturesService {
  /// 마지막으로 받은 값 (84차 — 사이드바가 화면을 옮길 때 '주문 내역' 줄이 깜빡이지 않게 처음 값으로 씀)
  static StoreFeatures? last;

  /// 지금 매장의 기능 설정 (바뀌면 바로 반영, 읽기 실패 시 기본값)
  static Stream<StoreFeatures> watch() => StoreScope.doc
      .snapshots()
      .map((s) => last = StoreFeatures.fromStoreData(s.data()))
      .handleError((_) {});

  static Future<StoreFeatures> load() async {
    try {
      return StoreFeatures.fromStoreData((await StoreScope.doc.get()).data());
    } catch (_) {
      return StoreFeatures.defaults;
    }
  }

  /// 관리자 웹: 패드 관리자 대시보드 켜기·끄기 (서버 /api/store/features). 실패하면 [AdminLoginException]
  static Future<StoreFeatures> setAdminDashboard(bool on) => AdminSession.setStoreFeatures({'adminDashboard': on});

  /// 232차 관리자 웹: 업무·재고·주차 '사용' 켜기·끄기 — key는 'useTasks'·'useStock'·'useParking'
  static Future<StoreFeatures> setUse(String key, bool on) => AdminSession.setStoreFeatures({key: on});

  /// 240차 관리자 웹: 태블릿 자동 업데이트 켜기·끄기
  static Future<StoreFeatures> setAutoUpdate(bool on) => AdminSession.setStoreFeatures({'autoUpdate': on});
}

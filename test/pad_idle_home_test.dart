import 'package:boardpad/services/store_features.dart';
import 'package:boardpad/widgets/pad_idle_home.dart';
import 'package:flutter_test/flutter_test.dart';

// 140차: 토스 연동 안 한 매장은 30분 동안 안 만지면 홈으로
void main() {
  final t0 = DateTime(2026, 11, 22, 14);
  bool go({
    Duration after = const Duration(minutes: 30),
    bool guestPad = true,
    bool? tossPos = false,
    bool held = false,
    bool? roomBusy,
  }) =>
      PadIdleHome.shouldGoHome(
          lastActivity: t0, now: t0.add(after), guestPad: guestPad, tossPos: tossPos, held: held, roomBusy: roomBusy);

  test('30분이 지나면 홈으로, 그 전엔 그대로', () {
    expect(go(), isTrue);
    expect(go(after: const Duration(minutes: 29, seconds: 59)), isFalse);
    expect(go(after: const Duration(hours: 3)), isTrue);
  });

  test('연동 여부 모름·관리자 패드·로그인 전에는 안 함', () {
    expect(go(tossPos: null), isFalse);
    expect(go(guestPad: false), isFalse);
  });

  // 204차: 토스 연동 매장 — 결제 전 패드 주문이 없는 방만
  test('토스 연동 매장은 결제 전 패드 주문이 없을 때만 홈으로', () {
    expect(go(tossPos: true, roomBusy: false), isTrue);
    expect(go(tossPos: true, roomBusy: true), isFalse);
    expect(go(tossPos: true), isFalse); // 방 상태를 아직 모름
    expect(go(tossPos: true, roomBusy: false, after: const Duration(minutes: 29)), isFalse);
    expect(go(tossPos: true, roomBusy: false, held: true), isFalse);
    expect(go(tossPos: false, roomBusy: true), isTrue); // 연동 안 한 매장은 예전 그대로
  });

  test('타이머·스톱워치·영상이 돌면 기다림', () {
    expect(go(held: true), isFalse);
  });

  // 242차: 유튜브·게임 진행 화면은 1시간
  test('유튜브·게임 진행 화면은 1시간 안 만지면 홈으로', () {
    bool goLong(Duration after) => PadIdleHome.shouldGoHome(
        lastActivity: t0, now: t0.add(after), guestPad: true, tossPos: false, held: false,
        limit: PadIdleHome.longIdleLimit);
    expect(goLong(const Duration(minutes: 59)), isFalse);
    expect(goLong(const Duration(hours: 1)), isTrue);
  });

  // 240차: 빈 시간 자동 업데이트 창
  group('자동 업데이트 창을 띄워도 되는지', () {
    bool ok({
      bool admin = false,
      bool? autoUpdate = true,
      bool held = false,
      int minutes = 31,
      bool? tossPos = false,
      bool? roomBusy,
    }) =>
        PadIdleHome.canAutoUpdate(
          admin: admin,
          autoUpdate: autoUpdate,
          held: held,
          idle: Duration(minutes: minutes),
          tossPos: tossPos,
          roomBusy: roomBusy,
        );

    test('손님 방: 30분 넘게 안 만지고 결제 전 주문이 없을 때만', () {
      expect(ok(), isTrue);
      expect(ok(minutes: 29), isFalse);
      expect(ok(tossPos: true, roomBusy: false), isTrue);
      expect(ok(tossPos: true, roomBusy: true), isFalse);
      expect(ok(tossPos: true), isFalse); // 방 상태를 아직 모름
      expect(ok(tossPos: null), isFalse); // 매장 설정을 아직 모름
      expect(ok(held: true), isFalse); // 타이머·영상
    });

    test('매장용 패드: 5분 넘게 안 만지고 알림도 없을 때', () {
      expect(ok(admin: true, minutes: 5, tossPos: true, roomBusy: true), isTrue);
      expect(ok(admin: true, minutes: 4), isFalse);
    });

    test('매장 설정에서 끄면 언제나 안 띄움', () {
      expect(ok(autoUpdate: false), isFalse);
      expect(ok(autoUpdate: null), isFalse);
      expect(ok(admin: true, autoUpdate: false, minutes: 60), isFalse);
    });

    test('매장 설정 기본값은 꺼짐', () {
      expect(StoreFeatures.fromStoreData(null).autoUpdate, isFalse);
      expect(StoreFeatures.fromStoreData({'features': {'autoUpdate': true}}).autoUpdate, isTrue);
    });
  });
}

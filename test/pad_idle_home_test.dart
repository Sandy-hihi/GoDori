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
}

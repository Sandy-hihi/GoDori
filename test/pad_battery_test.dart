import 'package:flutter_test/flutter_test.dart';
import 'package:boardpad/services/alert_sound_service.dart';
import 'package:boardpad/services/pad_device_service.dart';
import 'package:boardpad/services/stock_live_service.dart' show Expiry;

void main() {
  test('320차 지연 주문 알림 설정: 비어 있으면 꺼짐 · 10분 · 10분, 숫자는 1~180으로 맞춤', () {
    final d = StaleOrderConfig.fromMap(null);
    expect(d.enabled, isFalse);
    expect(d.minutes, 10);
    expect(d.repeatMinutes, 10);
    final c = StaleOrderConfig.fromMap({'enabled': true, 'minutes': 0, 'repeatMinutes': 999});
    expect(c.enabled, isTrue);
    expect(c.minutes, StaleOrderConfig.minMinutes);
    expect(c.repeatMinutes, StaleOrderConfig.maxMinutes);
  });

  test('320차 배터리 부족 알림 설정: 기본 꺼짐 · 20%, 5~50%로 맞춤', () {
    expect(LowBatteryConfig.fromMap(null).enabled, isFalse);
    expect(LowBatteryConfig.fromMap(null).percent, 20);
    expect(LowBatteryConfig.fromMap({'enabled': true, 'percent': 1}).percent, LowBatteryConfig.minPercent);
    expect(LowBatteryConfig.fromMap({'enabled': true, 'percent': 90}).percent, LowBatteryConfig.maxPercent);
  });

  test('320차 알림음 종류: 지연 주문·배터리 부족이 들어 있음', () {
    expect(AlertSoundKind.values.map((k) => k.key), containsAll(['order', 'call', 'posFail', 'stale', 'battery']));
  });

  test('320차 배터리 보고: 처음·충전 상태 바뀜·많이 변함·1시간 지남일 때만', () {
    final t0 = DateTime(2026, 12, 10, 12);
    bool r(int level, bool charging, int? lastLevel, bool? lastCharging, DateTime? lastAt, DateTime now) =>
        PadDeviceService.shouldReportBattery(
            level: level, charging: charging, lastLevel: lastLevel, lastCharging: lastCharging, lastAt: lastAt, now: now);
    expect(r(80, false, null, null, null, t0), isTrue); // 처음
    expect(r(78, false, 80, false, t0, t0.add(const Duration(minutes: 3))), isFalse); // 조금 변함
    expect(r(69, false, 80, false, t0, t0.add(const Duration(minutes: 30))), isTrue); // 10% 넘게 변함
    expect(r(80, true, 80, false, t0, t0.add(const Duration(minutes: 3))), isTrue); // 충전 시작
    expect(r(25, false, 29, false, t0, t0.add(const Duration(minutes: 3))), isTrue); // 30% 이하는 3%씩
    expect(r(28, false, 29, false, t0, t0.add(const Duration(minutes: 3))), isFalse);
    expect(r(80, false, 80, false, t0, t0.add(const Duration(minutes: 61))), isTrue); // 1시간 신호
  });

  test('320차 유통기한 ↔ 재고 연결: 연결 값 읽기', () {
    final e = Expiry.fromMap('a', {'name': '우유 소분', 'expires': '2026-12-20', 'itemId': 'milk', 'itemName': '우유'});
    expect(e.itemId, 'milk');
    expect(e.itemName, '우유');
    expect(Expiry.fromMap('b', {'name': 'x', 'expires': '2026-12-20'}).itemId, '');
  });
}

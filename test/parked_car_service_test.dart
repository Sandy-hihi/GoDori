import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:boardpad/services/parked_car_service.dart';
import 'package:boardpad/widgets/parked_cars_panel.dart';

void main() {
  final at = DateTime.utc(2026, 12, 7, 6, 0); // 한국 15:00
  ParkedCar car(Map<String, dynamic> d) => ParkedCar.fromMap('c1', {'inAt': Timestamp.fromDate(at), ...d});

  test('270차 주차 차량: 차량 번호 정리', () {
    expect(ParkedCarService.cleanPlate(' 12가 3456 '), '12가3456');
    expect(ParkedCarService.cleanPlate('서울 123가 4567 추가글자'), '서울123가4567추가');
    expect(ParkedCarService.cleanPlate('서울 123가 4567 추가글자').length, ParkedCarService.maxPlate);
  });

  test('270차 주차 차량: 주차 중 · 출차 · 지울 때 지남 · 오래됨', () {
    final now = at.add(const Duration(hours: 1));
    final parked = car({'plate': '12가3456', 'out': false, 'expireAt': Timestamp.fromDate(at.add(const Duration(days: 30)))});
    expect(parked.parked(now), isTrue);
    expect(parked.stale(now), isFalse);
    expect(parked.stale(at.add(const Duration(hours: 13))), isTrue);

    final out = car({'plate': '12가3456', 'out': true, 'outAt': Timestamp.fromDate(now), 'expireAt': Timestamp.fromDate(now.add(const Duration(days: 7)))});
    expect(out.parked(now), isFalse);
    expect(out.expired(now), isFalse);
    expect(out.expired(now.add(const Duration(days: 8))), isTrue);

    // TTL이 아직 안 지운 오래된 기록은 주차 중으로 안 셈
    final old = car({'plate': '1234', 'out': false, 'expireAt': Timestamp.fromDate(at.subtract(const Duration(minutes: 1)))});
    expect(old.parked(now), isFalse);
  });

  test('270차 주차 칸 수 읽기', () {
    expect(ParkedCarService.spacesOf(null), 0);
    expect(ParkedCarService.spacesOf({'spaces': 3}), 3);
    expect(ParkedCarService.spacesOf({'spaces': 999}), ParkedCarService.maxSpaces);
    expect(ParkedCarService.spacesOf({'spaces': 'x'}), 0);
  });

  test('270차 주차 차량: 빈 값', () {
    final c = ParkedCar.fromMap('c2', const {});
    expect(c.plate, '');
    expect(c.room, 0);
    expect(c.people, 0);
    expect(c.out, isFalse);
    expect(c.parked(at), isTrue); // 방금 넣어서 서버 값을 아직 모를 때도 주차 중으로
  });

  test('271차 방 퇴실 10분 뒤 자동 출차', () {
    final left = at.add(const Duration(hours: 2)); // 퇴실
    final c = car({
      'plate': '12가3456',
      'out': false,
      'autoOutAt': Timestamp.fromDate(left.add(const Duration(minutes: 10))),
      'expireAt': Timestamp.fromDate(left.add(const Duration(days: 7))),
    });
    final soon = left.add(const Duration(minutes: 5));
    expect(c.parked(soon), isTrue);
    expect(c.leaving(soon), isTrue);
    expect(c.gone(soon), isFalse);
    // 퇴실함 표시가 있으면 '오래됨'은 안 띄움 (13시간째에 아직 자동 출차 전인 차)
    final lateLeave = car({
      'plate': '5678',
      'out': false,
      'autoOutAt': Timestamp.fromDate(at.add(const Duration(hours: 13, minutes: 5))),
      'expireAt': Timestamp.fromDate(at.add(const Duration(days: 7))),
    });
    expect(lateLeave.leaving(at.add(const Duration(hours: 13))), isTrue);
    expect(lateLeave.stale(at.add(const Duration(hours: 13))), isFalse);
    final after = left.add(const Duration(minutes: 10));
    expect(c.parked(after), isFalse);
    expect(c.autoOut(after), isTrue);
    expect(c.gone(after), isTrue);
    expect(c.leftAt(after)!.isAtSameMomentAs(left.add(const Duration(minutes: 10))), isTrue); // Timestamp는 기기 시간대로 돌아옴
    // 손으로 출차한 차는 outAt
    final out = car({'plate': '1234', 'out': true, 'outAt': Timestamp.fromDate(soon), 'expireAt': Timestamp.fromDate(soon.add(const Duration(days: 7)))});
    expect(out.leftAt(after)!.isAtSameMomentAs(soon), isTrue);
    expect(out.gone(after), isTrue);
  });

  test('272차 주차 시간 글자 · 주차 중 정렬', () {
    final t0 = DateTime(2026, 12, 7, 15);
    expect(parkedDuration(null, t0), '방금');
    expect(parkedDuration(t0, t0.add(const Duration(seconds: 59))), '방금');
    expect(parkedDuration(t0, t0.add(const Duration(minutes: 25))), '25분');
    expect(parkedDuration(t0, t0.add(const Duration(hours: 2))), '2시간');
    expect(parkedDuration(t0, t0.add(const Duration(hours: 2, minutes: 10))), '2시간 10분');
    expect(parkedDuration(t0, t0.add(const Duration(days: 1, hours: 3))), '1일 3시간');
    final a = ParkedCar.fromMap('a', {'plate': 'A1', 'inAt': Timestamp.fromDate(t0.add(const Duration(minutes: 30)))});
    final b = ParkedCar.fromMap('b', {'plate': 'B1', 'inAt': Timestamp.fromDate(t0)});
    final gone = ParkedCar.fromMap('c', {'plate': 'C1', 'out': true, 'inAt': Timestamp.fromDate(t0)});
    expect(parkedNow([a, gone, b], t0.add(const Duration(hours: 1))).map((c) => c.id).toList(), ['b', 'a']);
  });
}

import 'package:boardpad/models/room_board.dart';
import 'package:boardpad/services/stay_service.dart';
import 'package:flutter_test/flutter_test.dart';

// 377차: 방 입실 기록(roomStatus.stay) 읽기 · 입실한 방은 주문이 없어도 '이용 중'
void main() {
  final at1 = DateTime(2026, 12, 14, 14, 0).millisecondsSinceEpoch;
  final at2 = DateTime(2026, 12, 14, 14, 50).millisecondsSinceEpoch;
  final status = {
    'stay': {
      'v': 3,
      'startedAt': at1,
      'groups': [
        {'id': 'g1', 'at': at1, 'people': {'normal': 2, 'youth': 1}},
        {'id': 'g2', 'at': at2, 'people': {'normal': 1, 'zero': 0}},
        {'id': 'bad'}, // 시각 없음 → 버림
      ],
    },
  };

  test('입실 기록 읽기', () {
    final s = RoomStay.fromStatus(status)!;
    expect(s.v, 3);
    expect(s.groups.length, 2);
    expect(s.people, 4);
    expect(s.groups[1].people, {'normal': 1}); // 0명은 뺌
    expect(s.startedAt, DateTime.fromMillisecondsSinceEpoch(at1));
    expect(RoomStay.fromStatus({'stay': null}), isNull);
    expect(RoomStay.fromStatus({'stay': {'groups': []}}), isNull);
    expect(RoomStay.fromStatus(null), isNull);
  });

  test('입실한 방은 주문이 없어도 이용 중 (토스 연동 꺼진 매장도)', () {
    for (final toss in [true, false]) {
      final board = buildRoomBoard(roomCount: 3, roomStatus: {'2': status}, tossPos: toss);
      expect(board[1].state, RoomBoardState.inUse);
      expect(board[1].stay!.people, 4);
      expect(board[0].state, RoomBoardState.empty);
      expect(board[0].stay, isNull);
    }
    // 방 개수 밖이어도 입실 중이면 보임
    final beyond = buildRoomBoard(roomCount: 2, roomStatus: {'5': status});
    expect(beyond.map((e) => e.room), [1, 2, 5]);
  });

  test('시간·금액 글자', () {
    expect(stayDuration(45), '45분');
    expect(stayDuration(60), '1시간');
    expect(stayDuration(95), '1시간 35분');
    expect(stayWon(12400), '12,400원');
  });
}

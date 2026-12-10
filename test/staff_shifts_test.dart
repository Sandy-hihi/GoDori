import 'package:flutter_test/flutter_test.dart';

import 'package:boardpad/services/staff_service.dart';

void main() {
  test('311차 직원 명단: 근무 타임(shifts) 읽기 — 문자열만, 없으면 빈 목록, 예전 이름 명단도 됨', () {
    final list = StaffService.membersOf({
      'members': [
        {'key': 'k1', 'name': '민수', 'id': 'minsu', 'active': true, 'shifts': ['a', 'b', 3, '']},
        {'key': 'k2', 'name': '지호'},
      ],
    });
    expect(list[0].shifts, ['a', 'b']);
    expect(list[1].shifts, isEmpty);
    expect(StaffService.membersOf({'names': ['서연']}).single.shifts, isEmpty);
  });
}

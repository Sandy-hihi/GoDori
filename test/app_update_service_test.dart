import 'package:boardpad/services/app_update_service.dart';
import 'package:flutter_test/flutter_test.dart';

// 158차: 관리자 웹 '태블릿 앱 버전' — 가장 새 버전보다 낮은 방 찾기
void main() {
  test('아무도 안 알렸으면 없음', () {
    expect(outdatedRooms({}), isEmpty);
  });

  test('모두 같은 버전이면 없음', () {
    expect(outdatedRooms({1: 3, 2: 3, 0: 3}), isEmpty);
  });

  test('가장 새 버전보다 낮은 방만, 번호 순서로', () {
    expect(outdatedRooms({7: 2, 1: 3, 3: 1, 0: 3}), [3, 7]);
  });
}

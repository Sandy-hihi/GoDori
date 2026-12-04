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

  // 160차: 켜질 때만 설치 화면을 저절로
  test('켜진 지 20분 안이면 막 켜진 것', () {
    expect(isJustBooted(const Duration(minutes: 1)), isTrue);
    expect(isJustBooted(const Duration(minutes: 20)), isTrue);
    expect(isJustBooted(const Duration(minutes: 21)), isFalse);
    expect(isJustBooted(const Duration(hours: 5)), isFalse);
  });

  // 244차: 재고 앱은 stock-version.json, 이름도 '고도리 재고 앱'
  test('재고 앱은 따로 된 새 버전 정보를 봄', () {
    final svc = AppUpdateService.instance;
    final before = svc.stockApp;
    svc.stockApp = false;
    expect(svc.versionUrl.path, '/app/version.json');
    expect(svc.appName, '고도리 앱');
    svc.stockApp = true;
    expect(svc.versionUrl.path, '/app/stock-version.json');
    expect(svc.appName, '고도리 재고 앱');
    svc.stockApp = before;
  });
}

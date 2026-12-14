import 'package:boardpad/utils/menu_visibility.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('칸이 없거나 이상하면 both — 예전 메뉴와 똑같이 보임', () {
    expect(menuVisibilityOf(null), 'both');
    expect(menuVisibilityOf({}), 'both');
    expect(menuVisibilityOf({'visibility': 'POS'}), 'both');
    expect(menuVisibilityOf({'visibility': 3}), 'both');
    expect(padVisibleMenu({'name': 'A'}), true);
  });

  test('pos는 패드에서 숨김, pad는 보임', () {
    expect(padVisibleMenu({'visibility': 'pos'}), false);
    expect(padVisibleMenu({'visibility': 'pad'}), true);
    expect(padVisibleMenu({'visibility': 'both'}), true);
  });

  test('포스용 이름은 비면 메뉴 이름', () {
    expect(posNameOfMenu({'name': '아메리카노'}), '아메리카노');
    expect(posNameOfMenu({'name': '아메리카노', 'posName': '  '}), '아메리카노');
    expect(posNameOfMenu({'name': '아메리카노', 'posName': 'AMR'}), 'AMR');
  });
}

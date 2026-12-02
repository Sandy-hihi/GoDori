import 'package:flutter_test/flutter_test.dart';
import 'package:boardpad/services/store_features.dart';

void main() {
  test('232차: 매장 패드 탭 = 운영자 허용 && 사장님 사용', () {
    // 예전 매장(값 없음): 아무 탭도 없음
    final none = StoreFeatures.fromStoreData({});
    expect(none.tasksOn || none.stockOn || none.parkingOn, isFalse);

    // 예전부터 재고관리를 쓰던 매장(stock만 켜짐) → useStock 기본 true라 그대로 보임
    final oldStock = StoreFeatures.fromStoreData({'features': {'stock': true}});
    expect(oldStock.stockOn, isTrue);

    // 허용만 하고 사장님이 안 켬 → 안 보임
    final allowed = StoreFeatures.fromStoreData({'features': {'tasks': true, 'parking': true}});
    expect(allowed.tasksOn, isFalse);
    expect(allowed.parkingOn, isFalse);

    // 사장님이 켰지만 운영자가 허용을 끔 → 안 보임
    final revoked = StoreFeatures.fromStoreData({'features': {'tasks': false, 'useTasks': true}});
    expect(revoked.tasksOn, isFalse);

    final on = StoreFeatures.fromStoreData({
      'features': {'tasks': true, 'useTasks': true, 'stock': true, 'useStock': false, 'parking': true, 'useParking': true},
    });
    expect(on.tasksOn, isTrue);
    expect(on.stockOn, isFalse);
    expect(on.parkingOn, isTrue);
  });
}

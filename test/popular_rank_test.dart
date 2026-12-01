import 'package:boardpad/services/popular_rank_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const all = {'a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j', 'k', 'l'};
  bool exists(String id) => all.contains(id);

  test('197차: 자동 순위만', () {
    final auto = PopularAuto.fromDoc({
      'items': [
        {'id': 'a', 'score': 9},
        {'id': 'gone', 'score': 8}, // 매장에 없는 게임은 건너뜀
        {'id': 'b', 'score': 7},
        {'id': 'a'}, // 겹치면 앞의 것만
      ],
    });
    final r = buildPopularRanks(auto: auto, pins: const [], exists: exists);
    expect(r.map((e) => '${e.rank}${e.gameId}'), ['1a', '2b']);
    expect(r.first.change, isNull); // 어제 순위 없음
    expect(r.first.isNew, isFalse);
  });

  test('197차: 고정 자리는 그대로, 나머지는 자동으로 채움', () {
    final auto = PopularAuto(ids: const ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j', 'k'], yesterday: const ['b', 'a', 'c']);
    final pins = popularPinsOf({
      'pins': [
        {'rank': 3, 'gameId': 'k'},
        {'rank': 1, 'gameId': 'c'},
        {'rank': 3, 'gameId': 'z'}, // 같은 순위는 앞의 것만
        {'rank': 11, 'gameId': 'l'}, // 10위 밖
        {'rank': '5', 'gameId': 'zz'}, // 매장에 없는 게임 → 자동
      ],
    });
    expect(pins.map((p) => '${p.rank}${p.gameId}'), ['1c', '3k', '5zz']);
    final r = buildPopularRanks(auto: auto, pins: pins, exists: exists);
    expect(r.map((e) => e.gameId), ['c', 'a', 'k', 'b', 'd', 'e', 'f', 'g', 'h', 'i']);
    expect(r[0].pinned, isTrue);
    expect(r[0].change, isNull); // 고정 칸은 표시 안 함
    expect(r[1].change, 0); // 어제 2위 → 오늘 2위
    expect(r[3].change, -3); // 어제 1위 → 오늘 4위
    expect(r[4].isNew, isTrue); // 어제 순위에 없음
  });

  test('197차: 게임이 모자라면 빈자리 없이 당김', () {
    final r = buildPopularRanks(
      auto: const PopularAuto(ids: ['a']),
      pins: const [PopularPin(5, 'b')],
      exists: exists,
    );
    expect(r.map((e) => '${e.rank}${e.gameId}'), ['1a', '2b']);
    expect(buildPopularRanks(auto: const PopularAuto(), pins: const [], exists: exists), isEmpty);
  });
}

import 'dart:math';

/// 173차: 레디 셋 벳 경주 — 주사위 2개 합으로 말이 움직임 (화면: lib/screens/companion/ready_set_bet_screen.dart)
/// 규칙: 결승선 15칸 · 같은 말이 연달아 나오면 보너스 이동(2/3·4·10·11/12 +3, 5·9 +2, 6·8 +1, 7 없음)
///      세 번째 연속은 1칸만, 네 번째 연속은 다시 보너스 · 말 3마리가 빨간 선을 넘으면 베팅 마감 · 한 마리가 결승선에 닿으면 바로 끝

enum RsbColor { blue, orange, red, none }

class RsbHorse {
  final String label;
  final RsbColor color;
  final int bonus;
  const RsbHorse(this.label, this.color, this.bonus);
}

const List<RsbHorse> rsbHorses = [
  RsbHorse('2/3', RsbColor.blue, 3),
  RsbHorse('4', RsbColor.blue, 3),
  RsbHorse('5', RsbColor.orange, 2),
  RsbHorse('6', RsbColor.red, 1),
  RsbHorse('7', RsbColor.none, 0),
  RsbHorse('8', RsbColor.red, 1),
  RsbHorse('9', RsbColor.orange, 2),
  RsbHorse('10', RsbColor.blue, 3),
  RsbHorse('11/12', RsbColor.blue, 3),
];

/// 주사위 합(2~12) → 말 번호(0~8)
int rsbHorseOf(int sum) => sum <= 3 ? 0 : (sum >= 11 ? 8 : sum - 3);

class RsbRoll {
  final int d1;
  final int d2;
  final int horse;
  final int bonus;
  final bool betsJustClosed;
  final bool finished;
  const RsbRoll(this.d1, this.d2, this.horse, this.bonus, this.betsJustClosed, this.finished);
  int get sum => d1 + d2;
}

class RsbRace {
  static const defaultFinish = 15;
  static const defaultRedLine = 10;

  final int finish;
  final int redLine;
  final Random _rng;
  final List<int> pos = List.filled(rsbHorses.length, 0);
  final List<RsbRoll> rolls = [];
  int? _lastHorse;
  int _streak = 0;
  bool betsClosed = false;
  bool finished = false;

  RsbRace({this.finish = defaultFinish, this.redLine = defaultRedLine, Random? random})
      : _rng = random ?? Random();

  /// 빨간 선(redLine칸)에 닿았거나 넘은 말 수
  int get pastRedLine => pos.where((p) => p >= redLine).length;

  /// 한 번 굴리기. [d1]·[d2]를 주면 그 눈으로 (테스트용)
  RsbRoll roll([int? d1, int? d2]) {
    if (finished) throw StateError('race finished');
    final a = d1 ?? _rng.nextInt(6) + 1;
    final b = d2 ?? _rng.nextInt(6) + 1;
    final h = rsbHorseOf(a + b);
    _streak = h == _lastHorse ? _streak + 1 : 1;
    _lastHorse = h;
    final bonus = _streak.isEven ? rsbHorses[h].bonus : 0;
    pos[h] = min(finish, pos[h] + 1 + bonus);
    var justClosed = false;
    if (pos[h] >= finish) finished = true;
    if (!betsClosed && (pastRedLine >= 3 || finished)) {
      betsClosed = true;
      justClosed = true;
    }
    final r = RsbRoll(a, b, h, bonus, justClosed, finished);
    rolls.add(r);
    return r;
  }

  RsbResult result() => RsbResult(List.of(pos));
}

/// 경주 결과 — 우승·2등·3등(같은 칸이면 함께), 특수 결과 확인에 쓰는 숫자들
class RsbResult {
  final List<int> pos;
  RsbResult(this.pos);

  /// 순위(1부터) — 같은 칸이면 같은 순위
  int rankOf(int horse) => 1 + pos.where((p) => p > pos[horse]).length;

  List<int> _at(int rank) => [for (var i = 0; i < pos.length; i++) if (rankOf(i) == rank) i];

  List<int> get winners => _at(1);

  /// 2등에 해당하는 말 — 1등 다음 칸에 있는 말들
  List<int> get seconds {
    final w = winners;
    final rest = [for (var i = 0; i < pos.length; i++) if (!w.contains(i)) pos[i]];
    if (rest.isEmpty) return const [];
    final best = rest.reduce(max);
    return [for (var i = 0; i < pos.length; i++) if (!w.contains(i) && pos[i] == best) i];
  }

  /// 3등에 해당하는 말 — 2등이 여럿이면 그 말들이 3등도 함께 차지(그 뒤는 없음)
  List<int> get thirds {
    final s = seconds;
    if (s.length >= 2) return s;
    final taken = [...winners, ...s];
    final rest = [for (var i = 0; i < pos.length; i++) if (!taken.contains(i)) pos[i]];
    if (rest.isEmpty) return const [];
    final best = rest.reduce(max);
    return [for (var i = 0; i < pos.length; i++) if (!taken.contains(i) && pos[i] == best) i];
  }

  /// 우승한 말 색
  RsbColor? get winnerColor => winners.isEmpty ? null : rsbHorses[winners.first].color;

  /// 7번 말 순위 (같은 칸 포함)
  int get sevenRank => rankOf(4);

  /// 1등과 2등 칸 차이
  int get winMargin {
    final s = seconds;
    if (winners.isEmpty || s.isEmpty) return 0;
    return pos[winners.first] - pos[s.first];
  }

  /// 3등 말과 그 바로 뒤 말의 칸 차이 (3등이 없으면 null)
  int? get thirdGap {
    final t = thirds;
    if (t.isEmpty) return null;
    final taken = {...winners, ...seconds, ...t};
    final rest = [for (var i = 0; i < pos.length; i++) if (!taken.contains(i)) pos[i]];
    if (rest.isEmpty) return null;
    return pos[t.first] - rest.reduce(max);
  }

  /// 3칸 이하로 움직인 말 수
  int get slowStarters => pos.where((p) => p <= 3).length;

  /// 모든 말이 6칸 이상 움직였는지
  bool get allMovedSix => pos.every((p) => p >= 6);
}

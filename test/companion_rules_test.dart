import 'package:boardpad/models/companion/avalon_rules.dart';
import 'package:boardpad/models/companion/cheese_thief_rules.dart';
import 'package:boardpad/models/companion/ready_set_bet_race.dart';
import 'package:flutter_test/flutter_test.dart';

// 173차: 게임 진행 도우미 규칙 (아발론 · 누가 치즈를 훔쳤을까 · 레디 셋 벳)
void main() {
  group('아발론', () {
    test('인원별 악 인원과 원정대 크기', () {
      expect([for (var n = 5; n <= 10; n++) AvalonRules.evilCount(n)], [2, 2, 3, 3, 3, 4]);
      expect(AvalonRules.questSizes(5), [2, 3, 2, 3, 3]);
      expect(AvalonRules.questSizes(7), [2, 3, 3, 4, 4]);
      expect(AvalonRules.questSizes(10), [3, 4, 4, 5, 5]);
      expect(AvalonRules.failsNeeded(7, 3), 2);
      expect(AvalonRules.failsNeeded(6, 3), 1);
      expect(AvalonRules.failsNeeded(8, 2), 1);
    });

    test('악 역할이 악 인원보다 많으면 못 시작', () {
      expect(AvalonRules.fits(5, {AvalonRole.merlin, AvalonRole.assassin, AvalonRole.morgana}), isTrue);
      expect(
          AvalonRules.fits(5, {AvalonRole.merlin, AvalonRole.assassin, AvalonRole.morgana, AvalonRole.mordred}), isFalse);
      expect(
          AvalonRules.fits(10, {AvalonRole.merlin, AvalonRole.assassin, AvalonRole.morgana, AvalonRole.mordred, AvalonRole.oberon}),
          isTrue);
    });

    test('밤 대본은 고른 역할에 맞춤', () {
      final basic = AvalonRules.nightScript({AvalonRole.merlin, AvalonRole.assassin}).map((l) => l.text.ko).toList();
      expect(basic.any((t) => t.contains('멀린은 눈을 뜨고')), isTrue);
      expect(basic.any((t) => t.contains('퍼시벌')), isFalse);
      final full = AvalonRules.nightScript({
        AvalonRole.merlin,
        AvalonRole.assassin,
        AvalonRole.percival,
        AvalonRole.morgana,
        AvalonRole.mordred,
        AvalonRole.oberon,
      }).map((l) => l.text.ko).toList();
      expect(full.any((t) => t.startsWith('오베론을 뺀')), isTrue);
      expect(full.any((t) => t.startsWith('모드레드를 뺀')), isTrue);
      expect(full.any((t) => t.contains('멀린과 모르가나는')), isTrue);
      final noMerlin = AvalonRules.nightScript({}).map((l) => l.text.ko).toList();
      expect(noMerlin.any((t) => t.contains('멀린')), isFalse);
    });

    test('원정 기록판: 실패 2장 규칙 · 거부 5번 · 3승', () {
      var b = AvalonBoard(7);
      b = b.result(0).result(1).result(0); // 성공 · 실패 · 성공
      expect(b.successes, 2);
      expect(b.failsNeeded, 2);
      b = b.result(1); // 4번째 원정 실패 1장 → 성공
      expect(b.goodThree, isTrue);
      var r = AvalonBoard(5);
      for (var i = 0; i < 5; i++) {
        r = r.reject();
      }
      expect(r.fiveRejects, isTrue);
      expect(r.result(0).rejects, 0);
    });
  });

  group('누가 치즈를 훔쳤을까', () {
    test('1시~6시를 모두 부르고 인원별로 부하를 고름', () {
      final four = CheeseThiefRules.nightScript(4).map((l) => l.text.ko).toList();
      for (var h = 1; h <= 6; h++) {
        expect(four.any((t) => t.contains('새벽 $h시')), isTrue);
      }
      expect(four.any((t) => t.contains('손을 들어')), isFalse);
      expect(CheeseThiefRules.nightScript(5).any((l) => l.text.ko.contains('부하')), isFalse);
      expect(CheeseThiefRules.nightScript(6).any((l) => l.text.ko.contains('한 명의 손')), isTrue);
      expect(CheeseThiefRules.nightScript(7).any((l) => l.text.ko == '치즈 도둑은 눈을 감으세요.'), isTrue);
      expect(CheeseThiefRules.nightScript(8).any((l) => l.text.ko.contains('셋이 서로를')), isTrue);
      expect(CheeseThiefRules.nightScript(6, wake: 7).firstWhere((l) => l.countdown).pause, 7);
    });

    test('떨어진 생쥐는 6명부터, 카드 수 안내', () {
      expect(CheeseThiefRules.fallMouseAllowed(5), isFalse);
      expect(CheeseThiefRules.setupNotes(6, fallMouse: true).first.ko, contains('잠꾸러기 4장'));
      expect(CheeseThiefRules.setupNotes(5, fallMouse: true).first.ko, contains('잠꾸러기 4장'));
      expect(CheeseThiefRules.setupNotes(5).first.en, contains('4 Sleepyheads'));
    });
  });

  group('레디 셋 벳', () {
    test('주사위 합 → 말', () {
      expect([for (var s = 2; s <= 12; s++) rsbHorseOf(s)], [0, 0, 1, 2, 3, 4, 5, 6, 7, 8, 8]);
    });

    test('연달아 나오면 보너스, 세 번째는 1칸, 네 번째는 다시 보너스', () {
      final race = RsbRace();
      expect(race.roll(2, 3).bonus, 0); // 5 → 1칸
      expect(race.roll(1, 4).bonus, 2); // 5 연속 → 1+2
      expect(race.roll(4, 1).bonus, 0); // 세 번째 → 1칸
      expect(race.roll(3, 2).bonus, 2); // 네 번째 → 다시 보너스
      expect(race.pos[2], 1 + 3 + 1 + 3);
      // 2와 3은 같은 말
      expect(race.roll(1, 1).bonus, 0);
      expect(race.roll(1, 2).bonus, 3);
      // 7은 보너스 없음
      race.roll(3, 4);
      expect(race.roll(5, 2).bonus, 0);
    });

    test('말 3마리가 빨간 선을 넘으면 베팅 마감, 결승선에 닿으면 끝', () {
      final race = RsbRace(redLine: 3);
      for (final d in [(1, 1), (1, 2), (1, 1)]) {
        race.roll(d.$1, d.$2); // 2/3 말: 1 → 5 → 6
      }
      for (final d in [(2, 2), (1, 3)]) {
        race.roll(d.$1, d.$2); // 4 말: 1 → 5
      }
      expect(race.betsClosed, isFalse);
      race.roll(6, 6); // 11/12 말 1칸
      final r = race.roll(5, 6); // 11/12 연속 → 5칸
      expect(r.betsJustClosed, isTrue);
      while (!race.finished) {
        race.roll(1, 1);
      }
      expect(race.pos[0], 15);
      expect(() => race.roll(), throwsStateError);
    });

    test('결과: 2등이 같으면 모두 2·3등, 그 뒤는 3등 아님', () {
      final r = RsbResult([15, 9, 9, 7, 4, 3, 2, 1, 0]);
      expect(r.winners, [0]);
      expect(r.seconds, [1, 2]);
      expect(r.thirds, [1, 2]);
      expect(r.winMargin, 6);
      expect(r.sevenRank, 5);
      expect(r.slowStarters, 4);
      expect(r.allMovedSix, isFalse);
      final s = RsbResult([15, 10, 8, 8, 6, 6, 6, 6, 7]);
      expect(s.thirds, [2, 3]);
      expect(s.thirdGap, 1);
      expect(s.winnerColor, RsbColor.blue);
      expect(s.allMovedSix, isTrue);
    });
  });
}

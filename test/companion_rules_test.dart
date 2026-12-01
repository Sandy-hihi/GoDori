import 'package:boardpad/models/companion/avalon_rules.dart';
import 'package:boardpad/models/companion/cheese_thief_rules.dart';
import 'dart:math';

import 'package:boardpad/models/companion/companion_registry.dart';
import 'package:boardpad/models/companion/ready_set_bet_commentary.dart';
import 'package:boardpad/models/companion/ready_set_bet_race.dart';
import 'package:boardpad/models/companion/voice_lines.dart';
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

  // 189차: 더빙 대사 · 경마 중계 · 매장별 보이기
  group('대사 목록', () {
    test('이름표가 겹치지 않고 네 언어 모두 있음', () {
      final all = allVoiceLines();
      expect(all.map((l) => l.id).toSet().length, all.length);
      for (final l in all) {
        for (final lang in ['ko', 'en', 'zh', 'ja']) {
          expect(l.text.toJson()[lang]!.trim(), isNotEmpty, reason: '${l.id} $lang');
          expect(l.spoken.toJson()[lang]!.contains('{'), isFalse, reason: '${l.id} $lang');
        }
        expect(l.spoken.ko.contains('/'), isFalse, reason: l.id); // '2/3'은 '2, 3'으로 읽음
        expect(RegExp(r'[0-9]').hasMatch(l.spoken.ko), isFalse, reason: '${l.id} 한국어 읽을 글에 숫자'); // 194차
      }
    });

    test('밤 대본의 모든 줄이 대사 목록에 있음 (더빙 빠짐 없음)', () {
      final ids = allVoiceLines().map((l) => l.id).toSet();
      final roles = AvalonRole.values;
      for (var mask = 0; mask < 1 << roles.length; mask++) {
        final set = {for (var i = 0; i < roles.length; i++) if (mask & (1 << i) != 0) roles[i]};
        for (final l in AvalonRules.nightScript(set)) {
          expect(ids, contains(l.line.id));
        }
      }
      for (var p = 4; p <= 8; p++) {
        for (final l in CheeseThiefRules.nightScript(p)) {
          expect(ids, contains(l.line.id));
        }
      }
      for (var n = 0; n <= 5; n++) {
        expect(ids, contains(AvalonVoice.fails(n).id));
      }
    });

    test('말 이름: 화면은 2/3, 읽기는 2, 3', () {
      final l = RaceVoice.horse('lead', 0);
      expect(l.id, 'rsb.lead.2-3');
      expect(l.text.ko, '2/3번 말이 선두로 나섭니다!');
      expect(l.spoken.ko, '이, 삼번 말이 선두로 나섭니다!'); // 194차: 한국어는 한글 숫자로 읽음
      expect(RaceVoice.sevenSlow.spoken.ko, startsWith('우승 후보 칠번 말'));
      expect(RaceVoice.horse('second', 8).spoken.ko, '이위는 십일, 십이번 말!');
      expect(AvalonVoice.fails(2).spoken.ko, '실패 카드 두 장.');
      expect(CheeseVoice.wake(3).spoken.ko, '새벽 세 시예요. 주사위가 삼인 생쥐는 눈을 뜨세요.');
      expect(RaceVoice.horse('win', 8).text.en, contains('Horse 11/12'));
    });
  });

  group('경마 중계', () {
    test('첫 이동은 가장 먼저 치고 나감, 선두가 바뀌면 추월', () {
      final race = RsbRace();
      final c = RsbCommentator(random: Random(1));
      var before = List.of(race.pos);
      var r = race.roll(3, 4); // 7번 말
      var call = c.after(before, race, r);
      expect(call.line.id, 'rsb.first.7');
      expect(call.priority, 3);
      before = List.of(race.pos);
      r = race.roll(4, 4); // 8번 말 1칸 → 7과 나란히
      call = c.after(before, race, r);
      expect(call.line.id, 'rsb.level.8');
      before = List.of(race.pos);
      r = race.roll(2, 6); // 8번 말 연속 → 1+1 → 3칸, 혼자 선두
      call = c.after(before, race, r);
      expect(call.priority, 3);
      expect(call.line.id, anyOf('rsb.pass.8', 'rsb.lead.8', 'rsb.lead3.8'));
    });

    test('베팅 마감 · 우승', () {
      final race = RsbRace(redLine: 3);
      final c = RsbCommentator(random: Random(2));
      RsbCall? last;
      for (final d in [(1, 1), (1, 2), (2, 2), (1, 3), (6, 6), (5, 6)]) {
        final before = List.of(race.pos);
        last = c.after(before, race, race.roll(d.$1, d.$2));
      }
      expect(last!.priority, 4);
      expect(last.line.id, anyOf('rsb.close', 'rsb.close2'));
      while (!race.finished) {
        final before = List.of(race.pos);
        last = c.after(before, race, race.roll(1, 1));
      }
      expect(last!.priority, 5);
      expect(last.line.id, 'rsb.blowout.2-3'); // 2/3번 말 15칸, 2위 5칸 → 압승
      expect(c.secondPlace(race)?.id, 'rsb.photo'); // 4번·11/12번 말이 5칸으로 같음
      expect(c.thirdPlace(race), isNull); // 2위가 같은 칸이면 3위 알림 없음
    });

    test('평범한 굴림은 말 이름 부르기', () {
      final race = RsbRace();
      final c = RsbCommentator(random: Random(3));
      c.after(List.of(race.pos), race, race.roll(3, 4)); // 7 선두
      c.after(List.of(race.pos), race, race.roll(1, 2)); // 2/3 나란히
      final before = List.of(race.pos);
      final call = c.after(before, race, race.roll(2, 2)); // 4 나란히 → level
      expect(call.priority, 2);
      final before2 = List.of(race.pos);
      final call2 = c.after(before2, race, race.roll(5, 1)); // 6번 말 → 선두와 나란히
      expect(call2.line.id, 'rsb.level.6');
      c.after(List.of(race.pos), race, race.roll(3, 4)); // 7번 말 다시 혼자 선두
      final call3 = c.after(List.of(race.pos), race, race.roll(3, 4)); // 7번 연속이지만 보너스 없음, 선두 그대로
      expect(call3.priority, 0);
      expect(call3.line.id, anyOf('rsb.call.7', 'rsb.call2.7', 'rsb.call3.7'));
    });
  });

  group('경마 중계 (193차 대사)', () {
    test('같은 말 세 번 연속', () {
      final race = RsbRace();
      final c = RsbCommentator(random: Random(4));
      c.after(List.of(race.pos), race, race.roll(3, 4));
      c.after(List.of(race.pos), race, race.roll(3, 4));
      final call = c.after(List.of(race.pos), race, race.roll(3, 4));
      expect(call.line.id, 'rsb.triple.7');
    });

    test('이변 대사는 바깥쪽 말 4마리만', () {
      final ids = allVoiceLines().map((l) => l.id).where((id) => id.startsWith('rsb.upset.')).toSet();
      expect(ids, {'rsb.upset.2-3', 'rsb.upset.4', 'rsb.upset.10', 'rsb.upset.11-12'});
      expect(allVoiceLines().where((l) => l.voice == 'race').length, 10 + 6 + 9 * 26 + 4);
    });
  });

  group('매장별 게임 진행 도구', () {
    test('자동은 매장 게임 목록에 있을 때만', () {
      final avalon = companionTools.firstWhere((t) => t.id == 'avalon');
      expect(companionVisible(avalon, 'auto', {128882}), isTrue);
      expect(companionVisible(avalon, 'auto', {367396}), isTrue);
      expect(companionVisible(avalon, 'auto', {526}), isFalse); // 아발론 클래식(구슬)
      expect(companionVisible(avalon, 'on', {}), isTrue);
      expect(companionVisible(avalon, 'off', {128882}), isFalse);
      expect(geekIdOf('294175'), 294175);
      expect(geekIdOf(351040.0), 351040);
      expect(geekIdOf(null), isNull);
    });
  });
}

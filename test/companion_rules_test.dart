import 'package:boardpad/models/companion/avalon_rules.dart';
import 'package:boardpad/models/companion/cheese_thief_rules.dart';
import 'dart:math';

import 'package:boardpad/models/companion/companion_registry.dart';
import 'package:boardpad/models/companion/ready_set_bet_commentary.dart';
import 'package:boardpad/models/companion/ready_set_bet_race.dart';
import 'package:boardpad/models/companion/voice_lines.dart';
import 'package:boardpad/models/companion/voice_lines_social.dart';
import 'package:boardpad/models/companion/werewolf_rules.dart';
import 'package:boardpad/models/companion/werewords_rules.dart';
import 'package:boardpad/models/companion/party_rules.dart';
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

  // 201차: 한밤의 늑대인간 · 디셉션 · 인사이더 · 스컬킹
  group('한밤의 늑대인간', () {
    test('추천 카드 = 인원 + 3장', () {
      for (var p = OnuwRules.minPlayers; p <= OnuwRules.maxPlayers; p++) {
        final c = OnuwRules.recommended(p);
        expect(OnuwRules.cardCount(c), OnuwRules.cardsNeeded(p), reason: '$p명');
        for (final e in c.entries) {
          expect(e.value, lessThanOrEqualTo(OnuwRules.maxCount(e.key)), reason: '${e.key}');
        }
      }
    });

    test('밤은 공식 순서 (늑대 → 하수인 → 예언자 → 강도 → 말썽쟁이 → 주정뱅이 → 불면증)', () {
      final c = {
        OnuwRole.werewolf: 2, OnuwRole.minion: 1, OnuwRole.seer: 1, OnuwRole.robber: 1,
        OnuwRole.troublemaker: 1, OnuwRole.drunk: 1, OnuwRole.insomniac: 1,
      };
      final ids = [for (final l in OnuwRules.nightScript(c)) l.line.id];
      int at(OnuwRole r) => ids.indexOf(WerewolfVoice.open[r]!.id);
      final order = [OnuwRole.werewolf, OnuwRole.minion, OnuwRole.seer, OnuwRole.robber, OnuwRole.troublemaker, OnuwRole.drunk, OnuwRole.insomniac];
      for (var i = 0; i + 1 < order.length; i++) {
        expect(at(order[i]), greaterThanOrEqualTo(0), reason: '${order[i]}');
        expect(at(order[i]), lessThan(at(order[i + 1])), reason: '${order[i]} → ${order[i + 1]}');
      }
      expect(ids.first, WerewolfVoice.closeAll.id);
      expect(ids.last, WerewolfVoice.morning.id);
      // 마을 주민만 있으면 깨우지 않음
      expect(ids.where((id) => id.contains('villager')), isEmpty);
    });

    test('모든 역할 조합의 밤 대본 줄이 대사 목록에 있음', () {
      final ids = allVoiceLines().map((l) => l.id).toSet();
      final roles = OnuwRole.values;
      // 하나씩 + 늑대와 함께 + 도플갱어와 함께
      for (final r in roles) {
        for (final extra in [<OnuwRole, int>{}, {OnuwRole.werewolf: 2}, {OnuwRole.doppelganger: 1, OnuwRole.werewolf: 1}]) {
          final c = {...extra, r: OnuwRules.maxCount(r)};
          for (final l in OnuwRules.nightScript(c)) {
            expect(ids, contains(l.line.id), reason: '$r $extra');
          }
          expect(OnuwRules.dayNotes(c), isNotEmpty);
        }
      }
      for (final l in [WerewolfVoice.dayStart, WerewolfVoice.oneMinute, WerewolfVoice.three, WerewolfVoice.two, WerewolfVoice.one, WerewolfVoice.vote]) {
        expect(ids, contains(l.id));
      }
    });
  });

  // 234차: 한밤의 시리즈 (늑대인간 + 황혼에서 새벽까지 + 뱀파이어 섞기) · 한밤의 수수께끼
  group('한밤의 시리즈', () {
    test('역할은 게임 하나에만 속함 · 게임별 추천 카드', () {
      for (final r in OnuwRole.values) {
        expect(OnuwRules.rolesOf.values.where((l) => l.contains(r)).length, 1, reason: '$r');
      }
      for (var p = OnuwRules.minPlayers; p <= OnuwRules.maxPlayers; p++) {
        final v = OnuwRules.recommended(p, {OnuwSet.vampire});
        expect(OnuwRules.cardCount(v), OnuwRules.cardsNeeded(p), reason: '뱀파이어 $p명');
        expect(v.keys.every((r) => OnuwRules.setOf(r) == OnuwSet.vampire), isTrue);
        final d = OnuwRules.recommended(p, {OnuwSet.daybreak});
        expect(d.keys.every((r) => OnuwRules.setOf(r) == OnuwSet.daybreak), isTrue);
      }
    });

    test('늑대인간만 고르면 표식(해질녘) 없음, 뱀파이어를 섞으면 해질녘 → 표식 확인 → 밤', () {
      final plain = [for (final l in OnuwRules.nightScript(OnuwRules.recommended(5))) l.line.id];
      expect(plain, isNot(contains(WerewolfVoice.marksLook.id)));
      final mixed = {OnuwRole.werewolf: 2, OnuwRole.vampire: 2, OnuwRole.seer: 1, OnuwRole.cupid: 1, OnuwRole.gremlin: 1, OnuwRole.doppelganger: 1};
      final ids = [for (final l in OnuwRules.nightScript(mixed)) l.line.id];
      int at(String id) => ids.indexOf(id);
      final doppel = WerewolfVoice.open[OnuwRole.doppelganger]!.id;
      final vamps = WerewolfVoice.openVampire[OnuwRole.vampire]!.id;
      expect(at(doppel), lessThan(at(vamps))); // 뱀파이어가 있으면 도플갱어는 −7
      expect(ids.where((id) => id == doppel).length, 1);
      expect(at(vamps), lessThan(at(WerewolfVoice.openVampire[OnuwRole.cupid]!.id)));
      expect(at(WerewolfVoice.openVampire[OnuwRole.cupid]!.id), lessThan(at(WerewolfVoice.marksLook.id)));
      expect(at(WerewolfVoice.marksLook.id), lessThan(at(WerewolfVoice.loversOpen.id)));
      expect(at(WerewolfVoice.loversOpen.id), lessThan(at(WerewolfVoice.open[OnuwRole.werewolf]!.id)));
      expect(at(WerewolfVoice.open[OnuwRole.seer]!.id), lessThan(at(WerewolfVoice.openVampire[OnuwRole.gremlin]!.id)));
      expect(ids, contains(WerewolfVoice.doppelAs[OnuwRole.cupid]!.id));
      expect(OnuwRules.dayNotes(mixed).length, greaterThan(OnuwRules.dayNotes({OnuwRole.werewolf: 2}).length));
    });
  });

  group('한밤의 수수께끼', () {
    test('역할 카드 = 인원 + 1장(시장 포함), 7명부터 늑대인간 2', () {
      for (var p = WerewordsRules.minPlayers; p <= WerewordsRules.maxPlayers; p++) {
        for (final opt in [false, true]) {
          final c = WerewordsRules.roleCards(p, minion: opt, beholder: opt);
          expect(c.values.fold<int>(0, (a, b) => a + b), p + 1, reason: '$p명');
          expect(c[WerewordsRole.mayor], 1);
          expect(c[WerewordsRole.werewolf], p >= 7 ? 2 : 1);
        }
      }
    });

    test('밤 대본 줄이 대사 목록에 있고, 단어 후보는 겹치지 않음', () {
      final ids = allVoiceLines().map((l) => l.id).toSet();
      for (final st in WerewordsRules.nightSteps(minion: true, beholder: true)) {
        expect(ids, contains(st.line.id));
      }
      final steps = WerewordsRules.nightSteps();
      // 236차: 한국어판 설명서 — 시장 → 예언자 → 늑대인간
      final order = [for (final st in steps) st.line.id];
      expect(order.indexOf(WerewordsVoice.seerOpen.id), lessThan(order.indexOf(WerewordsVoice.wolvesOpen.id)));
      expect(steps.where((s) => s.pickWord).length, 1);
      expect(steps.where((s) => s.showWord).length, 2);
      for (final l in WordLevel.values) {
        final w = WerewordsRules.wordChoices(l, random: Random(1));
        expect(w.map((t) => t.ko).toSet().length, 3);
        expect(werewordsWords[l]!.length, greaterThanOrEqualTo(20));
      }
    });
  });

  group('디셉션 · 인사이더', () {
    test('디셉션 밤 대본과 역할 카드', () {
      final ids = allVoiceLines().map((l) => l.id).toSet();
      for (final acc in [false, true]) {
        for (final wit in [false, true]) {
          final s = DeceptionRules.nightScript(accomplice: acc, witness: wit);
          for (final l in s) {
            expect(ids, contains(l.line.id));
          }
          expect(s.any((l) => l.line.id == DeceptionVoice.witnessOpen.id), wit);
        }
      }
      expect(DeceptionRules.extrasAllowed(5), isFalse);
      expect(DeceptionRules.extrasAllowed(6), isTrue);
      expect(DeceptionRules.presenters(6), 5);
      expect(DeceptionRules.roleCards(8, accomplice: true, witness: true).ko, contains('수사관 4'));
    });

    test('인사이더 밤 대본과 토론 시간', () {
      final ids = allVoiceLines().map((l) => l.id).toSet();
      for (final l in InsiderRules.nightScript()) {
        expect(ids, contains(l.line.id));
      }
      expect(InsiderRules.discussionSeconds(185), 185);
      expect(InsiderRules.discussionSeconds(10), 30);
    });

    test('인사이더 블랙: 팔로워는 마스터가 제시어를 보기 전에 인사이더와 서로 확인 (209차)', () {
      final ids = allVoiceLines().map((l) => l.id).toSet();
      final plain = [for (final l in InsiderRules.nightScript()) l.line.id];
      expect(plain, isNot(contains(InsiderVoice.followerOpen.id)));
      final black = [for (final l in InsiderRules.nightScript(follower: true)) l.line.id];
      for (final id in black) {
        expect(ids, contains(id));
      }
      expect(black.indexOf(InsiderVoice.followerOpen.id), lessThan(black.indexOf(InsiderVoice.masterOpen.id)));
      expect(InsiderRules.followerAllowed(5), isFalse);
      expect(InsiderRules.followerAllowed(6), isTrue);
      expect(InsiderRules.majorityYesResult(black: true, follower: true).ko, contains('팔로워'));
      expect(InsiderRules.majorityYesResult().ko, InsiderRules.resultNotes[0].ko);
    });
  });

  group('스컬킹 점수', () {
    test('비드 0 · 성공 · 실패 · 보너스', () {
      expect(SkullKingScore.round(7, 0, 0), 70);
      expect(SkullKingScore.round(9, 0, 2), -90);
      expect(SkullKingScore.round(5, 3, 3), 60);
      expect(SkullKingScore.round(5, 2, 4), -20);
      expect(SkullKingScore.round(5, 4, 2), -20);
      const b = SkullKingBonus(fourteens: 1, black14: true, piratesBySkullKing: 2);
      expect(b.points, 10 + 20 + 60);
      expect(SkullKingScore.round(6, 2, 2, b), 40 + 90);
      expect(SkullKingScore.round(6, 2, 3, b), -10); // 실패면 보너스 없음
      expect(SkullKingScore.round(3, 0, 0, const SkullKingBonus(skullKingByMermaid: true)), 30 + 40);
    });
  });

  // 253차: 레디 셋 벳 더빙 나눠 하기 — 2차 대사는 모두 1차 대사로 바꿔 읽을 수 있음
  group('레디 셋 벳 더빙 1차·2차', () {
    const part1Kinds = {'call', 'lead', 'pass', 'level', 'bonus', 'red', 'stretch', 'surge', 'stuck', 'win', 'second', 'third'};
    const part1Ids = {
      'rsb.ready', 'rsb.n3', 'rsb.n2', 'rsb.n1', 'rsb.go', 'rsb.close', 'rsb.close_race', 'rsb.seven_slow', 'rsb.photo', 'rsb.hurry',
      'rsb.half', 'rsb.pack', 'rsb.long_race',
    };
    bool inPart1(VoiceLine l) {
      final p = l.id.split('.');
      return p.length == 3 ? part1Kinds.contains(p[1]) : part1Ids.contains(l.id);
    }

    test('1차만 더빙돼 있어도 모든 대사가 더빙된 대사로', () {
      for (final l in RaceVoice.all) {
        final got = RaceVoice.preferDubbed(l, inPart1);
        expect(inPart1(got), isTrue, reason: l.id);
      }
      // 다 더빙돼 있으면 그대로
      expect(RaceVoice.preferDubbed(RaceVoice.horse('win2', 3), (_) => true).id, RaceVoice.horse('win2', 3).id);
      // 아무것도 없으면 원래 대사(기기 음성)
      expect(RaceVoice.preferDubbed(RaceVoice.horse('win2', 3), (_) => false).id, RaceVoice.horse('win2', 3).id);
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

    test('201차 새 도구 번호', () {
      bool on(String id, int g) => companionVisible(companionTools.firstWhere((t) => t.id == id), 'auto', {g});
      expect(on('werewolf', 147949), isTrue);
      expect(on('deception', 156129), isTrue);
      expect(on('insider', 206051), isTrue);
      expect(on('skullKing', 150145), isTrue);
      expect(companionTools.map((t) => t.id).toSet().length, companionTools.length);
    });
  });
}

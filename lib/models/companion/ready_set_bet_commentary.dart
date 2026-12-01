import 'dart:math';

import 'package:boardpad/models/companion/ready_set_bet_race.dart';
import 'package:boardpad/models/companion/voice_lines.dart';

/// 189차: 레디 셋 벳 경마 중계 — 굴릴 때마다 경주 상황을 보고 가장 중요한 대사 하나를 고름
/// (실제 공식 앱처럼 '5번 말이 선두를 추월합니다!' 같은 중계). 소리가 아직 나오는 중이면 화면이
/// [priority]를 보고 더 중요한 대사만 끊고 들어감.
/// 193차: 대사 더 — 세 번 연속·바짝 추격·독주·드디어 첫발·이변(바깥쪽 말 선두)·곧 베팅 마감·중반·한데 뭉침·긴 경주,
///        우승도 압승/간발의 차이로 나누고, 2위 다음 3위까지
class RsbCall {
  final VoiceLine line;
  final int priority; // 0 숫자 부르기 · 1 분위기 · 2 보너스·빨간 선·추격 · 3 선두·결승 직전·곧 마감 · 4 베팅 마감 · 5 우승
  const RsbCall(this.line, this.priority);
}

class RsbCommentator {
  final Random _rng;
  RsbCommentator({Random? random}) : _rng = random ?? Random();

  final Set<int> _everLed = {};
  Set<int> _leaders = {};
  bool _stretchDone = false;
  bool _closeRaceDone = false;
  bool _sevenSlowDone = false;
  bool _stuckDone = false;
  bool _runawayDone = false;
  bool _halfDone = false;
  bool _packDone = false;
  bool _longDone = false;
  bool _hurryDone = false;
  int _rolls = 0;
  int? _lastHorse;
  int _streak = 0;

  /// 바깥쪽 말(보너스 3 — 잘 안 나오는 말): 2/3 · 4 · 10 · 11/12
  static const _longshots = {0, 1, 7, 8};

  String _pickOf(List<String> kinds) => kinds[_rng.nextInt(kinds.length)];

  static int _rank(List<int> pos, int h) => 1 + pos.where((p) => p > pos[h]).length;

  /// [before]: 굴리기 전 칸, [race]: 굴린 뒤 경주, [roll]: 방금 굴린 것
  RsbCall after(List<int> before, RsbRace race, RsbRoll roll) {
    _rolls++;
    final h = roll.horse;
    _streak = h == _lastHorse ? _streak + 1 : 1;
    _lastHorse = h;
    final pos = race.pos;
    final maxPos = pos.reduce(max);
    final leaders = {for (var i = 0; i < pos.length; i++) if (pos[i] == maxPos && maxPos > 0) i};
    final prevLeaders = _leaders;
    _leaders = leaders;
    final calls = <RsbCall>[];

    if (roll.finished) {
      final others = [for (var i = 0; i < pos.length; i++) if (i != h) pos[i]];
      final margin = pos[h] - (others.isEmpty ? 0 : others.reduce(max));
      final kind = margin > 5 ? 'blowout' : (margin <= 1 ? 'win_close' : _pickOf(const ['win', 'win2']));
      return RsbCall(RaceVoice.horse(kind, h), 5);
    }
    if (roll.betsJustClosed) calls.add(RsbCall(_rng.nextBool() ? RaceVoice.close : RaceVoice.close2, 4));

    // 곧 베팅 마감 (빨간 선을 넘은 말이 두 마리가 된 순간, 한 번)
    final pastBefore = before.where((p) => p >= race.redLine).length;
    if (!_hurryDone && !race.betsClosed && pastBefore < 2 && race.pastRedLine == 2) {
      _hurryDone = true;
      calls.add(const RsbCall(RaceVoice.hurry, 3));
    }

    // 결승선 직전 (처음 한 번)
    if (!_stretchDone && leaders.contains(h) && pos[h] >= race.finish - 3) {
      _stretchDone = true;
      calls.add(RsbCall(RaceVoice.horse('stretch', h), 3));
    }

    // 선두 바뀜
    if (leaders.length == 1 && leaders.contains(h) && !(prevLeaders.length == 1 && prevLeaders.contains(h))) {
      final String kind;
      if (before.every((p) => p == 0)) {
        kind = 'first';
      } else if (_everLed.contains(h) && !prevLeaders.contains(h)) {
        kind = 'retake';
      } else if (prevLeaders.isNotEmpty && !prevLeaders.contains(h)) {
        kind = _longshots.contains(h) && _rng.nextBool() ? 'upset' : _pickOf(const ['pass', 'lead']);
      } else {
        kind = _pickOf(const ['lead', 'lead3']);
      }
      calls.add(RsbCall(RaceVoice.horse(kind, h), 3));
    } else if (leaders.length > 1 && leaders.contains(h) && !prevLeaders.contains(h)) {
      calls.add(RsbCall(RaceVoice.horse('level', h), 2));
    }
    _everLed.addAll(leaders.length == 1 ? leaders : const <int>{});

    // 독주 (혼자 선두가 2위보다 4칸 이상 앞, 선두 7칸 이상 — 한 번)
    if (!_runawayDone && leaders.length == 1 && maxPos >= 7) {
      final rest = [for (var i = 0; i < pos.length; i++) if (!leaders.contains(i)) pos[i]];
      if (rest.isNotEmpty && maxPos - rest.reduce(max) >= 4) {
        _runawayDone = true;
        calls.add(RsbCall(RaceVoice.horse('runaway', leaders.first), 2));
      }
    }
    // 바짝 추격 (방금 움직인 말이 선두와 1칸 차, 선두 5칸 이상)
    if (!leaders.contains(h) && maxPos >= 5 && maxPos - pos[h] == 1) {
      calls.add(RsbCall(RaceVoice.horse('chase', h), 2));
    }
    // 뒤에서 치고 올라옴 (6위 이하 → 3위 안)
    if (maxPos >= 6 && _rank(before, h) >= 6 && _rank(pos, h) <= 3) {
      calls.add(RsbCall(RaceVoice.horse('surge', h), 2));
    }
    if (_streak == 3) calls.add(RsbCall(RaceVoice.horse('triple', h), 2));
    if (roll.bonus > 0) calls.add(RsbCall(RaceVoice.horse(_pickOf(const ['bonus', 'bonus2', 'bonus3']), h), 2));
    if (!race.betsClosed && before[h] < race.redLine && pos[h] >= race.redLine) {
      calls.add(RsbCall(RaceVoice.horse('red', h), 2));
    }

    // 분위기 (한 경주에 한 번씩 — 드디어 첫발은 말마다)
    if (_rolls >= 10 && before[h] == 0) calls.add(RsbCall(RaceVoice.horse('first_step', h), 1));
    if (!_halfDone && maxPos >= 8) {
      _halfDone = true;
      calls.add(const RsbCall(RaceVoice.half, 1));
    }
    if (!_packDone && _rolls >= 8 && maxPos - pos.reduce(min) <= 3) {
      _packDone = true;
      calls.add(const RsbCall(RaceVoice.pack, 1));
    }
    if (!_closeRaceDone && maxPos >= 9) {
      final sorted = [...pos]..sort((a, b) => b - a);
      if (sorted[0] - sorted[2] <= 1) {
        _closeRaceDone = true;
        calls.add(const RsbCall(RaceVoice.closeRace, 1));
      }
    }
    if (!_sevenSlowDone && _rolls >= 12 && _rank(pos, 4) >= 6) {
      _sevenSlowDone = true;
      calls.add(const RsbCall(RaceVoice.sevenSlow, 1));
    }
    if (!_stuckDone && _rolls >= 18) {
      final stuck = [for (var i = 0; i < pos.length; i++) if (pos[i] == 0) i];
      if (stuck.isNotEmpty) {
        _stuckDone = true;
        calls.add(RsbCall(RaceVoice.horse('stuck', stuck[_rng.nextInt(stuck.length)]), 1));
      }
    }
    if (!_longDone && _rolls >= 30) {
      _longDone = true;
      calls.add(const RsbCall(RaceVoice.longRace, 1));
    }

    if (calls.isEmpty) {
      final r = _rng.nextInt(6);
      return RsbCall(RaceVoice.horse(r == 0 ? 'call2' : (r == 1 ? 'call3' : 'call'), h), 0);
    }
    calls.sort((a, b) => b.priority - a.priority);
    return calls.first;
  }

  /// 우승 뒤 2위 알림 — 2위가 같은 칸이면 사진 판정
  VoiceLine? secondPlace(RsbRace race) {
    final s = race.result().seconds;
    if (s.isEmpty) return null;
    if (s.length >= 2) return RaceVoice.photo;
    return RaceVoice.horse('second', s.first);
  }

  /// 193차: 2위 다음 3위 알림 — 2위·3위가 한 마리씩일 때만
  VoiceLine? thirdPlace(RsbRace race) {
    final r = race.result();
    if (r.seconds.length != 1 || r.thirds.length != 1) return null;
    return RaceVoice.horse('third', r.thirds.first);
  }
}

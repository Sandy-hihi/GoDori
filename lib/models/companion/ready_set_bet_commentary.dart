import 'dart:math';

import 'package:boardpad/models/companion/ready_set_bet_race.dart';
import 'package:boardpad/models/companion/voice_lines.dart';

/// 189차: 레디 셋 벳 경마 중계 — 굴릴 때마다 경주 상황을 보고 가장 중요한 대사 하나를 고름
/// (실제 공식 앱처럼 '5번 말이 선두를 추월합니다!' 같은 중계). 소리가 아직 나오는 중이면 화면이
/// [priority]를 보고 더 중요한 대사만 끊고 들어감.
class RsbCall {
  final VoiceLine line;
  final int priority; // 0 숫자 부르기 · 1 분위기 · 2 보너스·빨간 선·추격 · 3 선두·결승 직전 · 4 베팅 마감 · 5 우승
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
  int _rolls = 0;

  String _pick(String a, String b) => _rng.nextBool() ? a : b;

  static int _rank(List<int> pos, int h) => 1 + pos.where((p) => p > pos[h]).length;

  /// [before]: 굴리기 전 칸, [race]: 굴린 뒤 경주, [roll]: 방금 굴린 것
  RsbCall after(List<int> before, RsbRace race, RsbRoll roll) {
    _rolls++;
    final h = roll.horse;
    final pos = race.pos;
    final maxPos = pos.reduce(max);
    final leaders = {for (var i = 0; i < pos.length; i++) if (pos[i] == maxPos && maxPos > 0) i};
    final prevLeaders = _leaders;
    _leaders = leaders;
    final calls = <RsbCall>[];

    if (roll.finished) {
      return RsbCall(RaceVoice.horse(_pick('win', 'win2'), h), 5);
    }
    if (roll.betsJustClosed) calls.add(RsbCall(_rng.nextBool() ? RaceVoice.close : RaceVoice.close2, 4));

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
        kind = _pick('pass', 'lead');
      } else {
        kind = 'lead';
      }
      calls.add(RsbCall(RaceVoice.horse(kind, h), 3));
    } else if (leaders.length > 1 && leaders.contains(h) && !prevLeaders.contains(h)) {
      calls.add(RsbCall(RaceVoice.horse('level', h), 2));
    }
    _everLed.addAll(leaders.length == 1 ? leaders : const <int>{});

    // 뒤에서 치고 올라옴 (6위 이하 → 3위 안)
    if (maxPos >= 6 && _rank(before, h) >= 6 && _rank(pos, h) <= 3) {
      calls.add(RsbCall(RaceVoice.horse('surge', h), 2));
    }
    if (roll.bonus > 0) calls.add(RsbCall(RaceVoice.horse(_pick('bonus', 'bonus2'), h), 2));
    if (!race.betsClosed && before[h] < race.redLine && pos[h] >= race.redLine) {
      calls.add(RsbCall(RaceVoice.horse('red', h), 2));
    }

    // 분위기 (한 경주에 한 번씩)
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

    if (calls.isEmpty) return RsbCall(RaceVoice.horse(_rng.nextInt(4) == 0 ? 'call2' : 'call', h), 0);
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
}

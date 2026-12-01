// 188차: 룰 영상 외국어 자막 — WebVTT 읽기, 지금 위치의 자막 찾기
import 'package:boardpad/services/rule_video_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const vtt = '﻿WEBVTT\r\n\r\n'
      '1 ko=15.3\r\n00:00:00.000 --> 00:00:04.000\r\nBuild skewers fast\r\n\r\n'
      '2 ko=12.9\r\n00:00:04.000 --> 00:00:08.000\r\nPlayers: 2–4 · Play time: 15 min\r\n\r\n'
      '00:01:10.500 --> 01:00:12.250\r\nno id line\r\n';

  test('WebVTT 읽기: BOM·CRLF, 식별자의 ko= 폭, 식별자 없는 줄·시 단위', () {
    final cues = SubtitleCue.parseVtt(vtt);
    expect(cues.length, 3);
    expect(cues[0].text, 'Build skewers fast');
    expect(cues[0].koEm, 15.3);
    expect(cues[1].start, const Duration(seconds: 4));
    expect(cues[1].text, 'Players: 2–4 · Play time: 15 min');
    expect(cues[2].koEm, isNull);
    expect(cues[2].start, const Duration(minutes: 1, seconds: 10, milliseconds: 500));
    expect(cues[2].end, const Duration(hours: 1, seconds: 12, milliseconds: 250));
  });

  test('지금 위치의 자막: 사이 빈 시간·끝 시각은 없음', () {
    final cues = SubtitleCue.parseVtt(vtt);
    expect(SubtitleCue.at(cues, Duration.zero)?.text, 'Build skewers fast');
    expect(SubtitleCue.at(cues, const Duration(milliseconds: 3999))?.text, 'Build skewers fast');
    expect(SubtitleCue.at(cues, const Duration(seconds: 4))?.koEm, 12.9); // 끝 시각 = 다음 줄 시작
    expect(SubtitleCue.at(cues, const Duration(seconds: 9)), isNull); // 빈 시간
    expect(SubtitleCue.at(cues, const Duration(hours: 2)), isNull);
    expect(SubtitleCue.at(const [], Duration.zero), isNull);
  });

  test('WEBVTT 머리만 있거나 시간 줄이 이상하면 빈 목록', () {
    expect(SubtitleCue.parseVtt('WEBVTT\n\n'), isEmpty);
    expect(SubtitleCue.parseVtt('WEBVTT\n\n1\n0:00 --> 0:01\nx\n'), isEmpty);
  });
}

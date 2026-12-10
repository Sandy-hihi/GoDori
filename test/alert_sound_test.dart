import 'package:flutter_test/flutter_test.dart';
import 'package:boardpad/services/alert_sound_service.dart';

void main() {
  test('312차 알림음: 설정 문서 읽기 — 비어 있으면 모두 기본음·크기 0dB', () {
    final c = AlertSoundService.parse(null);
    expect(c.keys.length, AlertSoundKind.values.length);
    for (final k in AlertSoundKind.values) {
      expect(c[k]!.hasFile, isFalse);
      expect(c[k]!.db, 0);
      expect(c[k]!.gain, 1.0);
    }
  });

  test('312차 알림음: 파일·크기 읽기 — https만, dB는 −40~0으로 맞춤', () {
    final c = AlertSoundService.parse({
      'sounds': {
        'order': {'url': 'https://example.com/a.mp3', 'name': 'a.mp3', 'path': 'alert_sounds/order_1.mp3', 'mime': 'audio/mpeg', 'db': -12},
        'call': {'url': 'http://example.com/b.mp3', 'db': -99},
        'posFail': {'db': 5},
      },
    });
    expect(c[AlertSoundKind.order]!.hasFile, isTrue);
    expect(c[AlertSoundKind.order]!.db, -12);
    expect(c[AlertSoundKind.call]!.hasFile, isFalse); // http 주소는 안 씀
    expect(c[AlertSoundKind.call]!.db, AlertSoundService.minDb);
    expect(c[AlertSoundKind.posFail]!.db, 0);
  });

  test('312차 알림음: dB → 크기(0~1)', () {
    expect(const AlertSoundConfig(db: 0).gain, 1.0);
    expect(const AlertSoundConfig(db: -20).gain, closeTo(0.1, 1e-9));
    expect(const AlertSoundConfig(db: -6).gain, closeTo(0.501, 0.001));
    expect(const AlertSoundConfig(db: -40).gain, closeTo(0.01, 1e-9));
  });

  test('312차 알림음: 파일 형식 확인', () {
    expect(AlertSoundService.extOf('기차.MP3'), 'mp3');
    expect(AlertSoundService.extOf('a.m4a'), 'm4a');
    expect(AlertSoundService.extOf('a.exe'), isNull);
    expect(AlertSoundService.extOf('noext'), isNull);
    expect(AlertSoundService.mimeOf('wav'), 'audio/wav');
  });
}

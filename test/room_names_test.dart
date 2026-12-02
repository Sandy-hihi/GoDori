import 'package:boardpad/l10n/guest_language.dart';
import 'package:boardpad/services/room_settings_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 224차: 방 이름 (settings/rooms format·names·namesEn)
void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await GuestLanguage.instance.select('ko');
    RoomLabels.update(const {});
  });

  test('기본 표시 세 가지와 자유 이름', () {
    final names = RoomNames.fromData({
      'format': 'bang',
      'names': {'12': '  카운터 ', '3': '', 'x': '무시', '31': '범위 밖'},
      'namesEn': {'12': 'Counter'},
    });
    expect(names.label(10), '10번 방');
    expect(names.label(12), '카운터');
    expect(names.isCustom(3), isFalse);
    expect(names.names.length, 1);
    expect(names.short(10), '#10');
    expect(names.short(12), '카운터');
    expect(RoomNames.fromData({'format': 'num'}).label(7), '7번');
    expect(RoomNames.fromData({'format': '이상한 값'}).label(7), '7번 룸'); // 기본은 예전과 같음
    expect(RoomNames.fromData(null).label(null), '-번 룸');
    expect(RoomNames.fromData({'names': {'1': '아주아주아주긴방이름입니다'}}).label(1).length, RoomNames.maxName);
  });

  test('으로/로', () {
    expect(koreanRo('카운터'), '로');
    expect(koreanRo('10번 방'), '으로');
    expect(koreanRo('10번 룸'), '으로');
    expect(koreanRo('10번'), '으로');
    expect(koreanRo('VIP룸'), '으로');
    expect(koreanRo('홀'), '로'); // ㄹ받침
    expect(koreanRo('A'), '로');
    expect(koreanRo('3'), '으로');
    expect(koreanRo('2'), '로');
    final names = RoomNames.fromData({'names': {'12': '카운터'}});
    expect(names.deliverTo(12), '카운터로 가져다드려요');
    expect(names.deliverTo(5), '5번 룸으로 가져다드려요');
  });

  test('외국어 손님 화면', () async {
    final names = RoomNames.fromData({
      'format': 'num',
      'names': {'12': '카운터', '11': '창가'},
      'namesEn': {'12': 'Counter'},
    });
    RoomLabels.update(names.guestTable());
    await GuestLanguage.instance.select('en');
    final t = GuestLanguage.instance.translate;
    expect(t('10번'), 'Room 10');
    expect(t('카운터'), 'Counter');
    expect(t('창가'), '창가'); // 외국어 이름을 안 정하면 한국어 그대로
    expect(t(names.deliverTo(12)), 'Delivered to Counter');
    expect(t(names.deliverTo(4)), 'Delivered to Room 4');
    expect(t('7번 룸'), 'Room 7'); // 이름 문서를 읽기 전 기본 표시
    await GuestLanguage.instance.select('ja');
    expect(GuestLanguage.instance.translate('10번'), '10号室');
    expect(GuestLanguage.instance.translate(names.deliverTo(12)), 'Counterにお届けします');
    await GuestLanguage.instance.select('ko');
    expect(GuestLanguage.instance.translate('카운터'), '카운터');
  });
}

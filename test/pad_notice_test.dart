import 'package:flutter_test/flutter_test.dart';
import 'package:boardpad/services/pad_notice.dart';

// 214차: 패드 공지 문구 — {N} 바꾸기, 저장해 둔 번역을 보낼 공지에 넣기, 기본 문구 알아보기
void main() {
  test('{N}을 분으로 바꾸고 저장해 둔 번역도 같이', () {
    const p = PadNoticePreset('마감', '마감 {N}분 전이에요');
    expect(p.usesMinutes, isTrue);
    expect(p.textWith(20), '마감 20분 전이에요');
    final list = PadNoticePresetList.fromData({
      'items': [p.toJson()],
      'textTranslations': {
        '_engine': 'claude1',
        'en': {'마감 {N}분 전이에요': 'Closing in {N} min'},
        'zh': {'마감 {N}분 전이에요': '还有{N}分钟'},
        'ja': {'마감 {N}분 전이에요': 'あと{N}分'},
      },
    });
    expect(list.custom, isTrue);
    final tr = list.translationsFor(p, 20);
    expect(tr['en'], {'마감 20분 전이에요': 'Closing in 20 min'});
    expect(tr['_engine'], 'claude1');
    expect(list.translatedReady(p), isTrue);
  });

  test('번역에 {N}이 빠졌거나 없으면 안 씀, 기본 문구는 번역표로', () {
    const p = PadNoticePreset('마감', '마감 {N}분 전이에요');
    final list = PadNoticePresetList.fromData({
      'items': [p.toJson()],
      'textTranslations': {'en': {'마감 {N}분 전이에요': 'Closing soon'}},
    });
    expect(list.translationsFor(p, 10), isEmpty);
    expect(list.translatedReady(p), isFalse);
    expect(PadNoticePresetList.fromData(null).items, defaultPadNoticePresets);
    expect(PadNoticePresetList.isBuiltIn(const PadNoticePreset('다른 이름', '잠시 주문이 어려워요. 조금만 기다려 주세요!')), isTrue);
  });
}

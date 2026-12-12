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

  // 220차: 받을 방·손님 있는 방만, 줄바꿈만 다른 글
  test('받을 방과 손님 있는 방', () {
    final all = PadNotice.fromData({'id': '1', 'text': '안내'})!;
    expect(all.forRoom(3, occupied: false), isTrue);
    final some = PadNotice.fromData({'id': '2', 'text': '안내', 'rooms': [1, 3], 'occupiedOnly': true})!;
    expect(some.rooms, [1, 3]);
    expect(some.forRoom(3, occupied: true), isTrue);
    expect(some.forRoom(3, occupied: false), isFalse);
    expect(some.forRoom(2, occupied: true), isFalse);
  });

  test('줄바꿈만 다르면 같은 글, 외국어는 한 줄로', () {
    expect(PadNoticePresetList.sameWords('매장 마감까지\n30분 남았어요.', '매장 마감까지 30분 남았어요.'), isTrue);
    expect(PadNoticePresetList.sameWords('매장 마감까지 20분', '매장 마감까지 30분'), isFalse);
    expect(PadNotice.oneLine('가나\n 다라\n마'), '가나 다라 마');
    final n = PadNotice.fromData({
      'id': '3',
      'text': '오늘은\n일찍 닫아요',
      'textTranslations': {'en': {'오늘은\n일찍 닫아요': 'We close\nearly today'}},
    })!;
    expect(n.textFor('ko'), '오늘은\n일찍 닫아요');
    expect(n.textFor('en'), 'We close early today');
  });

  // 223차: 토스 포스 연동 — 포스 계산서·정산으로 손님 판단
  test('포스에 손님이 있는지 (roomStatus)', () {
    expect(PadNotice.posBusyOf(null), isFalse);
    expect(PadNotice.posBusyOf({}), isFalse);
    expect(PadNotice.posBusyOf({'posBill': {'total': 12000, 'paid': 0, 'unpaid': 12000}}), isTrue);
    expect(PadNotice.posBusyOf({'posBill': {'total': 0, 'unpaid': 0}}), isTrue); // 353차: 0원 메뉴만 있어도 포스에 열린 주문이 있으면 손님 있음
    expect(PadNotice.posBusyOf({'posBill': null, 'open': ['a']}), isTrue);
    expect(PadNotice.posBusyOf({'open': [], 'cycle': [{}]}), isFalse);
  });

  test('손님 있는 방 = 포스 계산서 또는 30분 안 터치 (정산 전 터치는 안 셈)', () {
    final now = DateTime(2026, 12, 2, 13, 0);
    DateTime m(int x) => now.subtract(Duration(minutes: x));
    expect(PadNotice.occupiedNow(now: now), isFalse);
    expect(PadNotice.occupiedNow(now: now, posBusy: true), isTrue);
    expect(PadNotice.occupiedNow(now: now, lastTouch: m(10)), isTrue);
    expect(PadNotice.occupiedNow(now: now, lastTouch: m(40)), isFalse);
    // 10분 전에 누르고 5분 전에 포스 정산 → 손님 나감
    expect(PadNotice.occupiedNow(now: now, lastTouch: m(10), settledAt: m(5)), isFalse);
    // 정산 뒤에 다시 누름 → 새 손님
    expect(PadNotice.occupiedNow(now: now, lastTouch: m(2), settledAt: m(5)), isTrue);
  });
}


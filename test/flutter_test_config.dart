import 'dart:async';

import 'package:boardpad/l10n/guest_language.dart';

/// 모든 시험 앞에 한 번 (flutter test가 저절로 부름)
/// 198차: GuestText의 한국어 낱말 단위 줄바꿈(보이지 않는 U+2060을 끼움)을 끔 —
/// find.text('직원 호출')처럼 글자 그대로 찾는 시험이 그대로 통과하게. koreanKeepAll 자체는 guest_language_test에서 따로 시험.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  GuestText.keepKoreanWords = false;
  await testMain();
}

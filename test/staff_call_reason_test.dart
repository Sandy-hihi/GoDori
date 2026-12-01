import 'dart:io';

import 'package:boardpad/l10n/guest_language.dart';
import 'package:boardpad/l10n/guest_messages.dart';
import 'package:boardpad/models/staff_call_reason.dart';
import 'package:boardpad/services/staff_call_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await GuestLanguage.instance.select('ko');
  });

  test('reason keys are unique and unknown values fall back to null', () {
    final keys = staffCallReasons.map((r) => r.key).toList();
    expect(keys.toSet().length, keys.length);
    expect(staffCallReasonOf('rule')?.label, '게임 설명');
    expect(staffCallReasonOf(null), isNull); // 예전 호출 (사유 없음)
    expect(staffCallReasonOf('unknown'), isNull);
    expect(staffCallReasonOf(3), isNull);
  });

  test('every reason label and hint is translated for guests', () {
    for (final r in staffCallReasons) {
      expect(guestMessages.containsKey(r.label), isTrue, reason: r.label);
      expect(guestMessages.containsKey(r.hint), isTrue, reason: r.hint);
    }
  });

  test('firestore.rules allows exactly the same reason keys as the app', () {
    final rules = File('firestore.rules').readAsStringSync();
    final match = RegExp(r"request\.resource\.data\.reason in \[([^\]]*)\]").firstMatch(rules);
    expect(match, isNotNull, reason: 'staff_calls 규칙에 reason 허용 목록이 있어야 함');
    final allowed = RegExp(r"'([^']+)'").allMatches(match!.group(1)!).map((m) => m.group(1)!).toSet();
    expect(allowed, staffCallReasons.map((r) => r.key).toSet());
  });

  test('firestore.rules allows the same keys for the reasons list (159차)', () {
    final rules = File('firestore.rules').readAsStringSync();
    final match = RegExp(r"request\.resource\.data\.reasons\.hasOnly\(\[([^\]]*)\]\)").firstMatch(rules);
    expect(match, isNotNull, reason: 'staff_calls 규칙에 reasons 허용 목록이 있어야 함');
    final allowed = RegExp(r"'([^']+)'").allMatches(match!.group(1)!).map((m) => m.group(1)!).toSet();
    expect(allowed, staffCallReasons.map((r) => r.key).toSet());
  });

  test('staffCallReasonsOf reads reasons list or the old single reason', () {
    expect(staffCallReasonsOf({'reason': 'rule', 'reasons': ['rule', 'water', 'nope']}).map((r) => r.key), ['rule', 'water']);
    expect(staffCallReasonsOf({'reason': 'pay'}).map((r) => r.key), ['pay']);
    expect(staffCallReasonsOf({}), isEmpty);
  });

  Future<void> pumpDialog(WidgetTester tester, Future<void> Function(List<StaffCallReason>) onSend) async {
    tester.view.physicalSize = const Size(1180, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: StaffCallDialog(onSend: onSend))));
  }

  testWidgets('picking several reasons and pressing call sends them once together', (tester) async {
    final sent = <List<String>>[];
    await pumpDialog(tester, (rs) async => sent.add([for (final r in rs) r.key]));

    for (final r in guestStaffCallReasons) {
      expect(find.text(r.label), findsOneWidget);
    }
    // 191차: 물·컵·계산은 손님 창에 없음 (예전 호출 기록은 그대로 읽음)
    expect(find.text('물·컵'), findsNothing);
    expect(find.text('계산'), findsNothing);
    expect(staffCallReasonOf('water')?.label, '물·컵');
    expect(guestStaffCallReasons.map((r) => r.key), ['rule', 'swap', 'clean', 'staff']);
    expect(find.text('직원에게 전달했어요. 잠시만 기다려 주세요.'), findsNothing);

    // 고르기만 해서는 안 보냄
    await tester.tap(find.text('게임 설명'));
    await tester.pump();
    await tester.tap(find.text('게임 추천'));
    await tester.pump();
    await tester.tap(find.text('테이블 정리'));
    await tester.pump();
    await tester.tap(find.text('테이블 정리')); // 다시 누르면 빠짐
    await tester.pump();
    expect(sent, isEmpty);

    await tester.tap(find.text('호출하기'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(sent, [
      ['rule', 'swap']
    ]);
    expect(find.text('직원에게 전달했어요. 잠시만 기다려 주세요.'), findsOneWidget);

    // 보낸 뒤에는 또 보내지 않음
    await tester.tap(find.text('호출했어요'));
    await tester.pump();
    expect(sent.length, 1);
  });

  testWidgets('a failed call shows an error and can be retried', (tester) async {
    var attempts = 0;
    await pumpDialog(tester, (rs) async {
      attempts++;
      if (attempts == 1) throw Exception('offline');
    });

    await tester.tap(find.text('테이블 정리'));
    await tester.pump();
    await tester.tap(find.text('호출하기'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('직원 호출을 보내지 못했어요. 인터넷 연결을 확인해 주세요.'), findsOneWidget);
    expect(find.text('직원에게 전달했어요. 잠시만 기다려 주세요.'), findsNothing);

    await tester.tap(find.text('호출하기'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(attempts, 2);
    expect(find.text('직원 호출을 보내지 못했어요. 인터넷 연결을 확인해 주세요.'), findsNothing);
    expect(find.text('직원에게 전달했어요. 잠시만 기다려 주세요.'), findsOneWidget);
  });
}

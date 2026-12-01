import 'package:boardpad/l10n/guest_language.dart';
import 'package:boardpad/l10n/guest_messages.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await GuestLanguage.instance.select('ko');
  });
  test('all interface messages have three nonempty translations', () {
    for (final entry in guestMessages.entries) {
      expect(entry.value.length, 3, reason: entry.key);
      expect(
        entry.value.every((text) => text.trim().isNotEmpty),
        isTrue,
        reason: entry.key,
      );
    }
  });
  test('selection persists and unsupported languages are ignored', () async {
    await GuestLanguage.instance.select('ja');
    expect(
      (await SharedPreferences.getInstance()).getString('guest_language'),
      'ja',
    );
    await GuestLanguage.instance.select('unsupported');
    expect(GuestLanguage.instance.code, 'ja');
    await GuestLanguage.instance.load();
    expect(GuestLanguage.instance.code, 'ja');
  });
  testWidgets('language changes update labels and retain field state', (
    tester,
  ) async {
    final controller = TextEditingController(text: 'Dori');
    await tester.pumpWidget(
      MaterialApp(
        home: GuestLocaleScope(
          child: Scaffold(
            body: Column(
              children: [
                const GuestText('주문하기'),
                TextField(controller: controller),
                Builder(
                  builder: (context) => TextField(
                    decoration: InputDecoration(
                      labelText: guestTr(context, '참가자 이름'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    for (final row in [
      ('en', 'Place order', 'Player names'),
      ('zh', '下单', '参与者姓名'),
      ('ja', '注文する', '参加者名'),
    ]) {
      await GuestLanguage.instance.select(row.$1);
      await tester.pump();
      expect(find.text(row.$2), findsOneWidget);
      expect(find.text(row.$3), findsOneWidget);
      expect(controller.text, 'Dori');
    }
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
  testWidgets(
    'catalog translations use selected language with original fallback',
    (tester) async {
      await GuestLanguage.instance.select('en');
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              expect(
                guestField(context, {
                  'title': '원문',
                  'translations': {
                    'en': {'title': 'Translated'},
                  },
                }, 'title'),
                'Translated',
              );
              expect(guestField(context, {'title': '원문'}, 'title'), '원문');
              expect(guestField(context, {
                'title': 'Original',
                'bggName': 'BGG title',
              }, 'title'), 'BGG title');
              // 159차: 게임 이름은 외국어면 언제나 BGG 공식 영어 이름 (번역이 있어도)
              expect(guestField(context, {
                'title': 'Original',
                'bggName': 'BGG title',
                'translations': {'en': {'title': 'Localized title'}},
              }, 'title'), 'BGG title');
              // 167차: 외국어 화면은 nameZh·nameJa가 있어도 영어 이름
              expect(guestField(context, {
                'title': '스플렌더',
                'bggName': 'Splendor',
                'nameZh': '璀璨宝石',
              }, 'title'), 'Splendor');
              // 159차: 소요시간 '10~25분'도 번역
              expect(guestField(context, {'time': '10~25분'}, 'time'), '10–25 min');
              expect(guestField(context, {'time': '30분~1시간'}, 'time'), '30 min – 1 hr');
              return const SizedBox();
            },
          ),
        ),
      );
    },
  );

  // 159차: 중국어·일본어도 게임 이름은 영어 이름, 소요시간 물결 번역
  test('game names stay English and play time with a tilde is translated', () async {
    final l = GuestLanguage.instance;
    await l.select('ja');
    expect(l.translate('10~25분'), '10～25分');
    expect(l.translate('10 ~ 25분'), '10～25分');
    expect(l.translate('1~2시간'), '1～2時間');
    expect(l.translate('60분 이상'), '60分以上');
    await l.select('zh');
    expect(l.translate('15-30분'), '15～30分钟');
    expect(l.translate('648개의 게임'), '648款游戏');
  });

  // 81차: 시계·매장 글
  test('clock date and time are translated', () async {
    final l = GuestLanguage.instance;
    await l.select('en');
    expect(l.translate('11월 7일 (토)'), 'Sat, Nov 7');
    expect(l.translate('오후 10:01'), '10:01 PM');
    expect(l.translate('오전 9:05'), '9:05 AM');
    await l.select('zh');
    expect(l.translate('11월 7일 (토)'), '11月7日（周六）');
    expect(l.translate('오후 10:01'), '下午10:01');
    await l.select('ja');
    expect(l.translate('11월 7일 (토)'), '11月7日（土）');
    expect(l.translate('오전 9:05'), '午前9:05');
    await l.select('ko');
    expect(l.translate('오후 10:01'), '오후 10:01');
  });
  // 168차: 사장님이 홈 화면에 쓴 글 — 서버가 넣은 번역(StoreTexts)을 고정 번역표 다음에
  test('owner home texts use stored translations', () async {
    final l = GuestLanguage.instance;
    StoreTexts.update({
      'en': {'커피 한 잔 어때요': 'How about a coffee?', '안녕하세요!': 'Hi there'},
      'ja': {'커피 한 잔 어때요': 'コーヒーはいかが？'},
    });
    await l.select('ja');
    expect(l.translate('커피 한 잔 어때요'), 'コーヒーはいかが？');
    await l.select('en');
    expect(l.translate('커피 한 잔 어때요'), 'How about a coffee?');
    expect(l.translate('안녕하세요!'), 'Hello!'); // 고정 번역표가 먼저
    await l.select('zh');
    expect(l.translate('커피 한 잔 어때요'), '커피 한 잔 어때요');
    StoreTexts.update(null);
  });
  test('store text is translated only on exact match', () async {
    final l = GuestLanguage.instance;
    await l.select('en');
    expect(l.translateExact('이용안내'), guestMessages['이용안내']![0]);
    expect(l.translateExact('안녕하세요!'), 'Hello!');
    expect(l.translateExact('우리 매장 3번 공지'), '우리 매장 3번 공지');
    await l.select('ko');
    expect(l.translateExact('이용안내'), '이용안내');
  });

  // 81차: 로그인 때 언어 = 기본 언어, 방 결제 끝나면 되돌림
  test('default language is remembered at login and restored', () async {
    final l = GuestLanguage.instance;
    await l.select('en');
    await l.rememberDefault();
    await l.select('ja');
    await l.load();
    expect(l.code, 'ja');
    expect(l.defaultCode, 'en');
    await l.resetToDefault();
    expect(l.code, 'en');
    expect(
      (await SharedPreferences.getInstance()).getString('guest_language'),
      'en',
    );
  });

  // 91차(DEF-007): 패드 로그인 오류 문구 — 서버·앱 문구 그대로, 숫자 섞인 것은 규칙으로
  test('pad login error messages are translated', () async {
    final l = GuestLanguage.instance;
    await l.select('en');
    expect(l.translate('아이디 또는 비밀번호가 올바르지 않습니다.'), 'Incorrect ID or password.');
    expect(l.translate('비밀번호를 입력해 주세요.'), 'Please enter the password.');
    expect(l.translate('이 매장의 방 번호는 1~11번이에요. (관리자는 0)'),
        'Room numbers for this store are 1–11. (Admin: 0)');
    await l.select('ja');
    expect(l.translate('요청을 처리하지 못했어요. (418)'), 'リクエストを処理できませんでした。（418）');
  });

  // 198차: 한국어 낱말 단위 줄바꿈 — 한글이 낀 이웃 글자 사이에만 U+2060
  test('koreanKeepAll joins Korean words only', () {
    const wj = '\u2060';
    expect(koreanKeepAll('드려요!'), '드$wj려$wj요$wj!');
    expect(koreanKeepAll('가져다 드려요'), '가$wj져$wj다 드$wj려$wj요');
    expect(koreanKeepAll('10번 룸'), '10$wj번 룸'); // 숫자끼리는 그대로, 숫자-한글 사이만
    expect(koreanKeepAll('Wi-Fi 연결'), 'Wi-Fi 연$wj결');
    // 한글이 없으면 그대로 (중국어·일본어는 글자마다 끊겨야 함)
    expect(koreanKeepAll('点餐后送到座位'), '点餐后送到座位');
    expect(koreanKeepAll('Order now!'), 'Order now!');
    // 이모지 옆에는 안 넣음
    expect(koreanKeepAll('🚂 승강장'), '🚂 승$wj강$wj장');
    // 줄바꿈 앞뒤에도 안 넣음
    expect(koreanKeepAll('가\n나'), '가\n나');
  });

  // 199차: 관리자가 Enter로 나눈 줄은 한국어 화면에서만, 외국어는 띄어쓰기로
  testWidgets('koreanLinesOnly keeps line breaks only in Korean', (tester) async {
    Widget app() => const MaterialApp(home: Scaffold(body: GuestText('카메라로 찍으면\n바로 연결돼요', koreanLinesOnly: true)));
    await tester.pumpWidget(app());
    expect(find.text('카메라로 찍으면\n바로 연결돼요'), findsOneWidget);
    await GuestLanguage.instance.select('en');
    await tester.pumpWidget(app());
    await tester.pump();
    expect(find.text('카메라로 찍으면 바로 연결돼요'), findsOneWidget);
  });
}


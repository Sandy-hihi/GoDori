import 'package:flutter_test/flutter_test.dart';

import 'package:boardpad/shell/shell_messages.dart';

void main() {
  test('150차: 자동 실행 메시지 주고받기', () {
    final cmd = parseShellMessage(encodeAutoLaunch(true));
    expect(cmd, isA<ShellSetAutoLaunch>());
    expect((cmd as ShellSetAutoLaunch).on, isTrue);
    expect((parseShellMessage(encodeAutoLaunch(false)) as ShellSetAutoLaunch).on, isFalse);
  });

  test('150차: 모르는 메시지는 무시', () {
    expect(parseShellMessage('안녕'), isNull);
    expect(parseShellMessage('[1,2]'), isNull);
    expect(parseShellMessage('{"type":"autoLaunch","on":"yes"}'), isNull);
    expect(parseShellMessage('{"type":"open","url":"https://example.com"}'), isNull);
  });

  test('150차: User-Agent에서 껍데기 앱 버전', () {
    expect(shellVersionFromUserAgent('Mozilla/5.0 (Linux; Android 13) Chrome/131 Safari/537.36 GodoriShell/1.0.0+2'), '1.0.0+2');
    expect(shellVersionFromUserAgent('Mozilla/5.0 GodoriShell/dev Other/1'), 'dev');
    expect(shellVersionFromUserAgent('Mozilla/5.0 (Windows NT 10.0) Chrome/131'), isNull);
    expect(shellVersionFromUserAgent('GodoriShell/'), isNull);
  });

  test('150차: 손님 패드 사이트 밖으로는 못 나감', () {
    final home = Uri.parse('https://godori-table.web.app/');
    expect(shellAllowsUrl(Uri.parse('https://godori-table.web.app/#/games'), home), isTrue);
    expect(shellAllowsUrl(Uri.parse('https://godori-table.web.app/api/x'), home), isTrue);
    expect(shellAllowsUrl(Uri.parse('about:blank'), home), isTrue);
    expect(shellAllowsUrl(Uri.parse('https://www.youtube.com/watch?v=1'), home), isFalse);
    expect(shellAllowsUrl(Uri.parse('http://godori-table.web.app/'), home), isFalse);
    expect(shellAllowsUrl(Uri.parse('https://godori-pad.web.app/'), home), isFalse);
  });
}

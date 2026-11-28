// 150차: 손님 패드 웹이 매장 태블릿 껍데기 앱(lib/main_shell.dart) 안에서 돌 때 앱에 부탁하기
//   웹: shell_bridge_web.dart (자바스크립트 채널) / 안드로이드·윈도우 앱: shell_bridge_io.dart (아무것도 안 함)
export 'shell_bridge_web.dart' if (dart.library.io) 'shell_bridge_io.dart';

/// 372차: 관리자 웹에서 저장 안 한 변경이 있을 때 브라우저 탭 닫기·새로고침 전에 브라우저 기본 경고를 띄움
/// 웹이 아니면(안드로이드·윈도우) 아무 일도 안 함. file_download.dart와 같은 방식
library;

export 'unload_guard_web.dart' if (dart.library.io) 'unload_guard_io.dart';

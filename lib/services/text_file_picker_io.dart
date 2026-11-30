/// 관리자 웹·운영자 페이지에서만 글 파일을 고를 수 있어요 (태블릿·윈도우 앱은 null)
Future<({String text, String name})?> pickTextFile() async => null;

const bool textPickSupported = false;

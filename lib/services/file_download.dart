/// 232차: 글 파일 내려받기 (CSV 등) — 웹(관리자 웹)은 브라우저 다운로드, 그 밖(안드로이드·윈도우)은 지원 안 함(false)
/// text_file_picker.dart와 같은 방식
library;

export 'file_download_web.dart' if (dart.library.io) 'file_download_io.dart';

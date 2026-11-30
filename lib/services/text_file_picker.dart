/// 166차: 글 파일(.txt) 하나 고르기 — 룰 영상 목차(<게임>_챕터.txt) 불러오기용.
/// 웹(관리자 웹·운영자 페이지)은 브라우저 파일 창, 그 밖(안드로이드·윈도우)은 없음(null) — pdf_picker.dart와 같은 방식
library;

export 'text_file_picker_web.dart' if (dart.library.io) 'text_file_picker_io.dart';

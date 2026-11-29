import 'dart:typed_data';

/// 관리자 웹에서만 PDF를 고를 수 있어요 (태블릿·윈도우 앱은 null)
Future<({Uint8List bytes, String name})?> pickPdfFile() async => null;

const bool pdfPickSupported = false;

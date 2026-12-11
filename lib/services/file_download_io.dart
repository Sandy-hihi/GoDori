import 'dart:typed_data';

const bool fileDownloadSupported = false;

/// 웹이 아니면 내려받기 없음 → false
Future<bool> downloadTextFile(String name, String text, {String mime = 'text/csv'}) async => false;

/// 330차: 웹이 아니면 내려받기 없음 → false
Future<bool> downloadBytesFile(String name, Uint8List bytes, {String mime = 'image/png'}) async => false;

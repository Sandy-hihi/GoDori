const bool fileDownloadSupported = false;

/// 웹이 아니면 내려받기 없음 → false
Future<bool> downloadTextFile(String name, String text, {String mime = 'text/csv'}) async => false;

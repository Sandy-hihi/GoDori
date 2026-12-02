import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

const bool fileDownloadSupported = true;

/// 브라우저에서 글 파일 내려받기 (UTF-8). 성공하면 true
Future<bool> downloadTextFile(String name, String text, {String mime = 'text/csv'}) async {
  try {
    final bytes = utf8.encode(text);
    final blob = web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: '$mime;charset=utf-8'));
    final url = web.URL.createObjectURL(blob);
    final a = web.HTMLAnchorElement()
      ..href = url
      ..download = name
      ..style.display = 'none';
    web.document.body?.append(a);
    a.click();
    a.remove();
    Future.delayed(const Duration(seconds: 2), () => web.URL.revokeObjectURL(url));
    return true;
  } catch (_) {
    return false;
  }
}

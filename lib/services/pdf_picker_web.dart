import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

const bool pdfPickSupported = true;

/// 브라우저 파일 창으로 PDF 하나 고르기 → (바이트, 파일 이름). 취소하면 null
Future<({Uint8List bytes, String name})?> pickPdfFile() async {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = 'application/pdf,.pdf';
  final picked = Completer<web.File?>();
  input.onchange = ((web.Event _) {
    final files = input.files;
    picked.complete(files != null && files.length > 0 ? files.item(0) : null);
  }).toJS;
  // 창을 닫으면(취소) change가 안 올 수 있음 — 'cancel' 이벤트(최신 브라우저)
  input.addEventListener('cancel', ((web.Event _) {
    if (!picked.isCompleted) picked.complete(null);
  }).toJS);
  input.click();
  final file = await picked.future;
  if (file == null) return null;
  final buf = await file.arrayBuffer().toDart;
  return (bytes: buf.toDart.asUint8List(), name: file.name);
}

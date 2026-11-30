import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

const bool textPickSupported = true;

/// 브라우저 파일 창으로 .txt 하나 고르기 → (UTF-8 글, 파일 이름). 취소하면 null. 맨 앞 BOM은 뺌
Future<({String text, String name})?> pickTextFile() async {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = '.txt,text/plain';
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
  var text = utf8.decode(buf.toDart.asUint8List(), allowMalformed: true);
  if (text.startsWith('﻿')) text = text.substring(1);
  return (text: text, name: file.name);
}

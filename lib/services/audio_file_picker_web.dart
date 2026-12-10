import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

const bool audioPickSupported = true;

/// 브라우저 파일 창으로 소리 파일 하나 고르기 → (바이트, 파일 이름, 길이(초) — 못 재면 null). 취소하면 null
Future<({Uint8List bytes, String name, double? seconds})?> pickAudioFile() async {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = 'audio/mpeg,audio/mp3,audio/wav,audio/x-wav,audio/mp4,audio/x-m4a,audio/aac,audio/ogg,.mp3,.wav,.m4a,.aac,.ogg';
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
  return (bytes: buf.toDart.asUint8List(), name: file.name, seconds: await _duration(file));
}

/// 소리 길이(초). 브라우저가 못 읽거나 3초 안에 안 알려 주면 null
Future<double?> _duration(web.File file) async {
  final url = web.URL.createObjectURL(file);
  final audio = web.HTMLAudioElement()
    ..preload = 'metadata'
    ..src = url;
  final done = Completer<double?>();
  audio.addEventListener('loadedmetadata', ((web.Event _) {
    final d = audio.duration;
    if (!done.isCompleted) done.complete(d.isFinite ? d : null);
  }).toJS);
  audio.addEventListener('error', ((web.Event _) {
    if (!done.isCompleted) done.complete(null);
  }).toJS);
  try {
    return await done.future.timeout(const Duration(seconds: 3), onTimeout: () => null);
  } finally {
    web.URL.revokeObjectURL(url);
  }
}

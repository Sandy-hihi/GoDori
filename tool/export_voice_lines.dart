// 189차: 게임 진행 대사 목록(lib/models/companion/voice_lines.dart)을 JSON 파일로 — tools/game_voice.mjs가 부름
//   dart run tool/export_voice_lines.dart <저장할 파일>
import 'dart:convert';
import 'dart:io';

import 'package:boardpad/models/companion/voice_lines.dart';

void main(List<String> args) {
  final out = args.isEmpty ? 'voice_lines.json' : args.first;
  final lines = [for (final l in allVoiceLines()) l.toJson()];
  File(out).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(lines));
}

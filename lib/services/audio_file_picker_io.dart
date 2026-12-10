import 'dart:typed_data';

/// 관리자 웹에서만 알림음 파일을 고를 수 있어요 (태블릿·윈도우 앱은 null)
Future<({Uint8List bytes, String name, double? seconds})?> pickAudioFile() async => null;

const bool audioPickSupported = false;

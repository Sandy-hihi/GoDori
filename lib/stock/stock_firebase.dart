import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

import 'package:boardpad/firebase_options.dart';

/// 233차: 고도리 재고 앱(kr.godori.stock)의 Firebase 앱 ID
/// 휴대폰 알림(FCM)은 Firebase 콘솔에 등록된 앱 ID여야 받을 수 있어서, 재고 앱을 따로 등록하고 그 ID를 여기에 넣음.
///   Firebase 콘솔 → 프로젝트 설정 → 내 앱 → Android 앱 추가 → 패키지 이름 kr.godori.stock → 등록 후 나오는
///   '앱 ID'(1:552527795151:android:…)를 아래에 넣기. 비어 있으면 앱은 그대로 쓰고 알림만 꺼짐(OwnerPush.configured false)
const String kStockAndroidAppId = '1:552527795151:android:e94bf25077cca0fff878ba'; // 233차 2026-12-02 등록

bool get stockPushConfigured => kStockAndroidAppId.isNotEmpty;

/// 재고 앱이 켤 Firebase 설정 — 안드로이드는 재고 앱 ID(있으면), 그 밖은 패드와 같음
FirebaseOptions stockFirebaseOptions() {
  final base = DefaultFirebaseOptions.currentPlatform;
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android || !stockPushConfigured) return base;
  return FirebaseOptions(
    apiKey: base.apiKey,
    appId: kStockAndroidAppId,
    messagingSenderId: base.messagingSenderId,
    projectId: base.projectId,
    storageBucket: base.storageBucket,
  );
}

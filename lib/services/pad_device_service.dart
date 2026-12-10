import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:boardpad/services/shell_bridge.dart';
import 'package:boardpad/services/store_scope.dart';

/// 매장 태블릿 설정 (142차) — stores/{매장}/settings/padDevice
///   autoLaunch: 태블릿이 켜지면 고도리 자동 실행 (기본 꺼짐) — 관리자 웹 '매장 설정'에서 켜고 끔(쓰기는 관리자만, firestore.rules)
/// 패드(안드로이드 앱)는 이 값을 받아 태블릿에 저장해 둠([applyToDevice]) → 태블릿이 켜질 때 BootReceiver.kt가 그 값을 봄.
/// 150차: 매장 태블릿 앱이 손님 패드 웹을 띄우는 껍데기(lib/main_shell.dart)가 됨 → 웹이 껍데기 안에서 돌면
/// 자바스크립트 채널로 앱에 넘김(ShellBridge). 일반 크롬으로 켠 패드에는 해당 없음.
class PadDeviceService {
  static DocumentReference<Map<String, dynamic>> get _doc => StoreScope.col('settings').doc('padDevice');

  static bool parseAutoLaunch(Map<String, dynamic>? data) => data?['autoLaunch'] == true;

  /// 관리자 웹: 지금 값 (읽기 실패 시 꺼짐)
  static Stream<bool> watchAutoLaunch() =>
      _doc.snapshots().map((s) => parseAutoLaunch(s.data())).handleError((_) {});

  static Future<void> saveAutoLaunch(bool on) =>
      _doc.set({'autoLaunch': on, 'updatedAt': FieldValue.serverTimestamp()}, SetOptions(merge: true));

  static const _channel = MethodChannel('kr.godori.pad/device');

  /// 안드로이드 앱, 또는 태블릿 껍데기 앱 안의 웹 (일반 크롬·윈도우 앱은 해당 없음)
  static bool get deviceSupported =>
      kIsWeb ? ShellBridge.inShell : defaultTargetPlatform == TargetPlatform.android;

  /// 320차: 태블릿 배터리 (잔량 0~100, 충전 중 여부). 안드로이드 앱만 — 읽지 못하면 null
  static Future<({int level, bool charging})?> readBattery() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      final m = await _channel.invokeMapMethod<String, dynamic>('battery');
      final level = (m?['level'] as num?)?.toInt();
      if (level == null || level < 0 || level > 100) return null;
      return (level: level, charging: m?['charging'] == true);
    } catch (e) {
      debugPrint('PadDeviceService: 배터리 $e');
      return null;
    }
  }

  /// 320차: 배터리를 다시 서버에 알릴지 — 충전 상태가 바뀌었거나, 잔량이 10% 이상 변했거나(30% 이하에서는 3%),
  /// 마지막 알림 뒤 1시간이 지났을 때(켜져 있다는 신호). 쓰기·읽기 비용을 아끼려고 매번 올리지 않음
  static bool shouldReportBattery({
    required int level,
    required bool charging,
    int? lastLevel,
    bool? lastCharging,
    DateTime? lastAt,
    required DateTime now,
  }) {
    if (lastLevel == null || lastAt == null) return true;
    if (charging != lastCharging) return true;
    final step = level <= 30 ? 3 : 10;
    if ((level - lastLevel).abs() >= step) return true;
    return now.difference(lastAt) >= const Duration(hours: 1);
  }

  /// 태블릿에 저장 — 켜면 '켜질 때 자동 실행' + 기본 홈 앱으로 고를 수 있게, 끄면 둘 다 안 함 (MainActivity.kt)
  static Future<void> applyToDevice(bool on) async {
    if (!deviceSupported) return;
    if (kIsWeb) {
      ShellBridge.setAutoLaunch(on); // 150차: 껍데기 앱이 MainActivity.kt로 넘김
      return;
    }
    try {
      await _channel.invokeMethod<void>('setAutoLaunch', {'on': on});
    } catch (e) {
      debugPrint('PadDeviceService: $e');
    }
  }
}

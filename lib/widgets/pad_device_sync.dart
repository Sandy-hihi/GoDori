import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'package:boardpad/services/admin_session.dart';
import 'package:boardpad/services/app_update_service.dart';
import 'package:boardpad/services/pad_device_service.dart';

/// 매장 태블릿 설정을 태블릿에 맞춰 둠 (142차)
///
/// 패드(손님 방·관리자 패드 모두 — 토큰 pad·store)로 로그인한 안드로이드 앱이
/// stores/{매장}/settings/padDevice(누구나 읽기)를 구독하다가 autoLaunch가 바뀌면 태블릿에 저장.
/// 로그아웃해도 마지막 값은 태블릿에 남음(로그인 화면에서 켜져도 그대로). 웹·윈도우 앱에서는 아무것도 안 함.
/// main.dart 의 MaterialApp.builder 에서 감쌈.
class PadDeviceSync extends StatefulWidget {
  final Widget child;
  const PadDeviceSync({super.key, required this.child});

  @override
  State<PadDeviceSync> createState() => _PadDeviceSyncState();
}

class _PadDeviceSyncState extends State<PadDeviceSync> {
  StreamSubscription<User?>? _authSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sub;
  String? _store;
  bool? _applied;
  int _gen = 0;
  String? _reported; // 158차: 마지막으로 알린 매장:방:버전
  // 320차: 배터리 — 3분마다 기기 안에서만 읽고, 바뀐 만큼만(PadDeviceService.shouldReportBattery) 서버에 올림
  Timer? _batteryTimer;
  String? _bStore;
  int? _bRoom;
  int? _bLevel;
  bool? _bCharging;
  DateTime? _bAt;

  @override
  void initState() {
    super.initState();
    if (!PadDeviceService.deviceSupported) return;
    try {
      _authSub = FirebaseAuth.instance.idTokenChanges().listen(_onUser);
    } catch (_) {}
  }

  Future<void> _onUser(User? user) async {
    final gen = ++_gen;
    _bStore = null; // 320차: 로그아웃·계정 바뀜 — 배터리는 다시 로그인한 매장·방으로만 올림
    _bRoom = null;
    _bLevel = null;
    _bAt = null;
    String? store;
    int? room;
    if (user != null) {
      try {
        final claims = await tokenClaimsOf(user);
        if (claims?['pad'] == true && claims?['store'] is String) {
          store = claims!['store'] as String;
          final r = claims['room'];
          if (r is num) room = r.toInt();
        }
      } catch (_) {
        return;
      }
    }
    if (gen == _gen && store != null && room != null) {
      _bStore = store;
      _bRoom = room;
      unawaited(_reportVersion(store, room));
      _startBatteryTimer();
    }
    // 229차: 관리자 패드(주문용 패드 — 방 0, 토큰 admin)도 버전을 알림 → 매장 설정 '태블릿 앱 버전'에 '관리자 패드'로 보임
    //   (관리자 웹은 브라우저라 AppUpdateService.supported가 false — 안 씀. 자동 실행 설정 구독은 예전처럼 손님 방 패드만)
    if (gen == _gen && user != null && user.uid.startsWith('admin-pad.')) {
      try {
        final claims = await tokenClaimsOf(user);
        final s = claims?['store'];
        if (gen == _gen && claims?['admin'] == true && s is String) {
          _bStore = s;
          _bRoom = 0;
          unawaited(_reportVersion(s, 0));
          _startBatteryTimer();
        }
      } catch (_) {}
    }
    if (gen != _gen || store == _store) return;
    _store = store;
    await _sub?.cancel();
    _sub = null;
    if (store == null) return; // 로그아웃 — 태블릿 값은 그대로 둠
    // 문서 하나라 사용량 집계(metered)는 생략
    _sub = FirebaseFirestore.instance
        .collection('stores')
        .doc(store)
        .collection('settings')
        .doc('padDevice')
        .snapshots()
        .listen((s) {
      final on = PadDeviceService.parseAutoLaunch(s.data());
      if (on == _applied) return;
      _applied = on;
      PadDeviceService.applyToDevice(on);
    }, onError: (e) => debugPrint('PadDeviceSync: $e'));
  }

  /// 158차: 이 태블릿(방)의 앱 버전을 stores/{매장}/padTablets/{방}에 알림 → 관리자 웹 '매장 설정'에서
  /// 업데이트 안 된 태블릿을 찾음. 앱을 켜거나 다시 로그인할 때만, 값이 같으면 다시 안 씀(쓰기 하루 몇 번)
  Future<void> _reportVersion(String store, int room) async {
    if (!AppUpdateService.supported) return;
    final v = await AppUpdateService.instance.loadInstalled();
    if (v == null) return;
    final key = '$store:$room:${v.code}';
    if (_reported == key) return;
    if (await _write(store, room, v.code, v.name, force: true)) _reported = key;
  }

  /// 320차: 버전·배터리를 한 문서(padTablets/{방})에 같이 씀 — 한 번 쓸 때마다 둘 다 담아서 서로 지우지 않게(set).
  /// updatedAt은 '마지막으로 신호 온 시각'(배터리 알림이 올 때마다 갱신)
  Future<bool> _write(String store, int room, int code, String name, {bool force = false}) async {
    final b = await PadDeviceService.readBattery();
    final now = DateTime.now();
    if (!force &&
        b != null &&
        !PadDeviceService.shouldReportBattery(
            level: b.level, charging: b.charging, lastLevel: _bLevel, lastCharging: _bCharging, lastAt: _bAt, now: now)) {
      return true; // 올릴 필요 없음
    }
    try {
      await FirebaseFirestore.instance.collection('stores').doc(store).collection('padTablets').doc('$room').set({
        'versionCode': code,
        'versionName': name,
        if (b != null) 'battery': b.level,
        if (b != null) 'charging': b.charging,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      if (b != null) {
        _bLevel = b.level;
        _bCharging = b.charging;
        _bAt = now;
      }
      return true;
    } catch (e) {
      debugPrint('PadDeviceSync: 버전·배터리 알림 $e'); // 규칙 배포 전이면 막힘 — 다음에 다시
      return false;
    }
  }

  void _startBatteryTimer() {
    _batteryTimer ??= Timer.periodic(const Duration(minutes: 3), (_) => _tickBattery());
  }

  Future<void> _tickBattery() async {
    final store = _bStore;
    final room = _bRoom;
    if (store == null || room == null || !AppUpdateService.supported) return;
    try {
      final v = await AppUpdateService.instance.loadInstalled();
      if (v == null) return;
      await _write(store, room, v.code, v.name);
    } catch (_) {} // 인터넷이 끊겼으면 다음 주기에
  }

  @override
  void dispose() {
    _batteryTimer?.cancel(); // 320차
    _authSub?.cancel();
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

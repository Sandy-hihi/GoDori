import 'dart:async';
import 'dart:convert';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'package:boardpad/services/admin_session.dart';
import 'package:boardpad/stock/stock_firebase.dart';

/// 233차: 사장님 휴대폰 알림 — 고도리 재고 앱에 '사장님'(관리자 웹 비밀번호)으로 로그인한 기기만
///   로그인하면 start() → 알림 허락 받기 → FCM 토큰을 서버에 등록(/api/owner/push-token — 서버도 사장님 토큰만 받음)
///   로그아웃하면 stop() → 서버에서 이 기기를 지움 (직원으로 다시 로그인해도 알림이 안 옴)
///   앱을 켜 둔 동안 온 알림은 화면 위 알림 줄로, 앱이 꺼져 있거나 뒤에 있으면 휴대폰 알림으로
class OwnerPush {
  static final messengerKey = GlobalKey<ScaffoldMessengerState>();

  /// 화면에 보여 줄 알림 상태 한 줄 ('' = 아직 모름)
  static final status = ValueNotifier<String>('');
  static bool _on = false;
  static String? _token;
  static StreamSubscription? _refreshSub;
  static StreamSubscription? _messageSub;

  static bool get supported =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  /// 사장님으로 로그인했을 때만 부름
  static Future<void> start() async {
    if (_on) return;
    if (!supported) {
      status.value = '휴대폰 앱에서만 알림을 받을 수 있어요.';
      return;
    }
    if (defaultTargetPlatform == TargetPlatform.android && !stockPushConfigured) {
      status.value = '알림 준비 중 — 고도리 운영자가 앱 설정을 마치면 받을 수 있어요.';
      return;
    }
    _on = true;
    try {
      final m = FirebaseMessaging.instance;
      final perm = await m.requestPermission();
      if (perm.authorizationStatus == AuthorizationStatus.denied) {
        status.value = '알림이 꺼져 있어요 — 휴대폰 설정 > 앱 > 고도리 재고 > 알림을 켜 주세요.';
        _on = false;
        return;
      }
      final token = await m.getToken();
      if (token == null) throw Exception('토큰 없음');
      await _register(token, true);
      _token = token;
      status.value = '알림 켜짐 — 주차 답이 오면 이 휴대폰으로 알려 드려요.';
      _refreshSub ??= m.onTokenRefresh.listen((t) async {
        try {
          await _register(t, true);
          _token = t;
        } catch (_) {}
      });
      _messageSub ??= FirebaseMessaging.onMessage.listen(_showInApp);
    } catch (e) {
      _on = false;
      status.value = '알림을 켜지 못했어요 — 인터넷을 확인하고 앱을 다시 켜 주세요. ($e)';
    }
  }

  /// 로그아웃 전에 부름 (실패해도 로그아웃은 계속)
  static Future<void> stop() async {
    await _refreshSub?.cancel();
    await _messageSub?.cancel();
    _refreshSub = null;
    _messageSub = null;
    final t = _token;
    _on = false;
    _token = null;
    status.value = '';
    if (t == null) return;
    try {
      await _register(t, false);
    } catch (_) {}
  }

  static void _showInApp(RemoteMessage msg) {
    final n = msg.notification;
    if (n == null) return;
    messengerKey.currentState?.showSnackBar(SnackBar(
      duration: const Duration(seconds: 10),
      behavior: SnackBarBehavior.floating,
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(n.title ?? '알림', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        if ((n.body ?? '').isNotEmpty) Text(n.body!, style: const TextStyle(fontSize: 15)),
      ]),
    ));
  }

  static Future<void> _register(String token, bool on) async {
    final idToken = await AdminSession.idToken();
    if (idToken == null) throw Exception('로그인이 풀렸어요');
    final res = await http
        .post(
          Uri.parse('${AdminSession.apiOrigin()}/api/owner/push-token'),
          headers: {'content-type': 'application/json', 'authorization': 'Bearer $idToken'},
          body: jsonEncode({
            'token': token,
            'on': on,
            'platform': defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android',
          }),
        )
        .timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      var msg = '서버 응답 ${res.statusCode}';
      try {
        msg = (jsonDecode(utf8.decode(res.bodyBytes)) as Map)['message']?.toString() ?? msg;
      } catch (_) {}
      throw Exception(msg);
    }
  }
}

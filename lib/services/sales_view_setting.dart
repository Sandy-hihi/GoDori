import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/usage_meter.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:shared_preferences/shared_preferences.dart';

/// 359차: 매장 설정 '주문 기록에 매출 합계 보기' — stores/{매장}/settings/adminView.showSales (기본 꺼짐)
///   켠 매장만 관리자 웹 '주문 기록' 위에 금액 합계(패드 주문 합계 · 포스 합계)를 보여 줌. 주문 한 건씩 금액은 그대로.
///   읽기: 앱을 켠 뒤 주문 기록·매장 설정을 처음 열 때 문서 1개(그다음은 이번 실행 동안 기억).
///   화면을 열 때 깜빡이지 않게 마지막 값을 브라우저에도 기억(TossPosLogPref와 같은 방식).
class SalesViewSetting {
  static final Map<String, bool> _mem = {}; // 매장 → 보이기
  static final Set<String> _fetched = {}; // 이번 실행에서 서버 문서를 읽은 매장
  /// 361차: 매장 설정 '지금 설정' 요약 칸용 — 카드·주문 기록이 읽은 값(요약 칸이 따로 읽지 않음). 모르면 null
  static final ValueNotifier<bool?> shown = ValueNotifier<bool?>(null);
  static String _key(String store) => 'godori.showSales.$store';

  static DocumentReference<Map<String, dynamic>> get _doc => StoreScope.col('settings').doc('adminView');

  /// 이번 실행에서 이미 아는 값 (없으면 null)
  static bool? peek() => StoreScope.isSet ? _mem[StoreScope.id] : null;

  /// 이번 실행에서 서버 값을 이미 읽었는지 (읽었으면 다시 안 읽음)
  static bool get fetched => StoreScope.isSet && _fetched.contains(StoreScope.id);

  /// 브라우저에 기억한 값 (처음이면 null)
  static Future<bool?> cached() async {
    if (!StoreScope.isSet) return null;
    final store = StoreScope.id;
    final hit = _mem[store];
    if (hit != null) return hit;
    try {
      final v = (await SharedPreferences.getInstance()).getBool(_key(store));
      if (v != null) _mem.putIfAbsent(store, () => v);
      return _mem[store] ?? v;
    } catch (_) {
      return null;
    }
  }

  /// 서버 문서 읽기 (문서 1개). 실패하면 아는 값(없으면 꺼짐)
  static Future<bool> fetch() async {
    final store = StoreScope.id;
    try {
      final d = await _doc.get();
      if (!d.metadata.isFromCache) UsageMeter.addReads(1);
      final v = d.data()?['showSales'] == true;
      _fetched.add(store);
      await _remember(store, v);
      return v;
    } catch (_) {
      return _mem[store] ?? false;
    }
  }

  /// 매장 설정에서 바꿈 (관리자만 — firestore.rules settings/adminView)
  static Future<void> save(bool on) async {
    final store = StoreScope.id;
    await _doc.set({'showSales': on, 'updatedAt': FieldValue.serverTimestamp()}, SetOptions(merge: true));
    _fetched.add(store);
    await _remember(store, on);
  }

  static Future<void> _remember(String store, bool v) async {
    _mem[store] = v;
    shown.value = v;
    try {
      await (await SharedPreferences.getInstance()).setBool(_key(store), v);
    } catch (_) {}
  }
}

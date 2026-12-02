import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'package:boardpad/l10n/guest_language.dart';
import 'package:boardpad/services/admin_session.dart';
import 'package:boardpad/services/app_update_service.dart';
import 'package:boardpad/services/store_features.dart';
import 'package:boardpad/widgets/pad_shell.dart';

/// 손님 패드: 30분 동안 아무도 화면을 안 만지면 홈 화면으로 (140차)
///
/// 토스 POS 연동 매장은 방 결제가 끝나면 홈으로 돌아가지만(82차 order_ready_overlay.dart),
/// 연동을 안 하는 매장은 손님이 떠나도 패드가 마지막 화면(장바구니·게임 상세 등) 그대로 남음.
/// 그래서 연동 안 한 매장(features.tossPos == false)만, 손님 방 패드(토큰 pad·room ≥ 1)에서
/// 마지막 터치 뒤 [idleLimit]가 지나면 위에 뜬 창·내부 화면을 모두 닫고 홈으로 + 언어를 로그인 때 고른 언어로.
/// 204차: 토스 연동 매장도 — 패드로 주문을 안 한 방은 결제 신호(settledAt)가 안 와서 앞 손님 화면이 그대로 남았음.
///   그 방 roomStatus.open(포스로 보냈고 아직 결제 안 된 패드 주문)이 비어 있을 때만 30분 규칙으로 홈.
///   결제 전 주문이 있으면 손님이 아직 있는 것 → 결제 신호로 홈(82차 그대로).
///   roomStatus를 아직 못 읽었으면(null) 보내지 않음.
/// - 관리자 패드(방 0)·로그인 화면·관리자 웹에서는 아무것도 안 함
/// - 게임도구 타이머·스톱워치가 돌거나 룰 영상이 재생 중이면 기다림([hold]) — 끝난 뒤부터 다시 30분
/// - 242차: 유튜브 설명 영상·게임 진행 화면은 1시간 안 만지면 홈으로([holdLong])
/// main.dart 의 MaterialApp.builder 에서 모든 화면을 감쌈.
///
/// 240차: 자동 업데이트(app_update_service.dart)가 '지금 설치 창을 띄워도 되는지'를 여기서 물어봄 — [updateWindowOpen].
///   손님 방 패드: 결제 전 패드 주문이 없고(토스 연동 매장) 30분 넘게 아무도 안 만짐 + 타이머·영상이 안 돌 때.
///   매장용 패드(방 0): 5분 넘게 안 만지고 알림음(새 주문·직원 호출·주차)도 안 울렸을 때 — 알림음이 [bump]를 부름.
///   매장 설정 '태블릿 자동 업데이트'(features.autoUpdate)가 꺼져 있으면 언제나 false.
class PadIdleHome extends StatefulWidget {
  final Widget child;
  const PadIdleHome({super.key, required this.child});

  static const idleLimit = Duration(minutes: 30);

  static final Set<Object> _holds = {};

  /// 240차: 마지막으로 화면을 만지거나 알림음이 울린 때 (홈으로 보낸 뒤에도 그대로 — 자동 업데이트용)
  static DateTime lastActivity = DateTime.now();

  /// 240차: 알림음이 울릴 때 부름 — 그 뒤 5분은 매장용 패드에 설치 창을 안 띄움
  static void bump() => lastActivity = DateTime.now();

  static _PadIdleHomeState? _live;

  static const guestUpdateIdle = Duration(minutes: 30);
  static const adminUpdateIdle = Duration(minutes: 5);

  /// 240차: 지금 설치 창을 띄워도 되는지 (로그인 화면·관리자 웹·재고 앱은 false)
  static bool updateWindowOpen([DateTime? now]) {
    final s = _live;
    if (s == null || s._store == null) return false;
    return canAutoUpdate(
      admin: s._admin,
      autoUpdate: s._autoUpdate,
      held: _holds.isNotEmpty || _longHolds.isNotEmpty,
      idle: (now ?? DateTime.now()).difference(lastActivity),
      tossPos: s._tossPos,
      roomBusy: s._roomBusy,
    );
  }

  /// 240차: [updateWindowOpen]의 판단 (테스트용으로 따로 뺌)
  static bool canAutoUpdate({
    required bool admin,
    required bool? autoUpdate, // null = 매장 설정을 아직 못 읽음 → 안 띄움
    required bool held,
    required Duration idle,
    required bool? tossPos,
    bool? roomBusy,
  }) {
    if (autoUpdate != true || held) return false;
    if (admin) return idle >= adminUpdateIdle;
    return idle >= guestUpdateIdle && (tossPos == false || (tossPos == true && roomBusy == false));
  }

  /// 돌아가는 동안엔 홈으로 보내지 않음 (타이머·스톱워치·영상 재생)
  static void hold(Object owner) => _holds.add(owner);
  static void release(Object owner) {
    _holds.remove(owner);
    _longHolds.remove(owner);
  }

  /// 242차: 화면이 열려 있기만 한 경우(유튜브 설명 영상·게임 진행 아발론 등)는 무한정 기다리지 않고
  /// 아무도 안 만진 지 [longIdleLimit]가 지나면 홈으로 — 손님이 켜 둔 채 떠나면 같은 화면이 몇 시간 떠 있어
  /// 다음 손님이 앞 손님 화면을 보고, 태블릿 LCD에 잔상(이미지 리텐션)도 생겼음.
  /// 자동 업데이트 창은 [hold]처럼 막음(홈으로 가서 화면이 닫히면 풀림).
  static const longIdleLimit = Duration(hours: 1);
  static final Set<Object> _longHolds = {};
  static void holdLong(Object owner) => _longHolds.add(owner);

  /// 홈으로 보낼 때인지 (테스트용으로 따로 뺌)
  static bool shouldGoHome({
    required DateTime lastActivity,
    required DateTime now,
    required bool guestPad,
    required bool? tossPos, // null = 아직 모름 → 보내지 않음
    required bool held,
    bool? roomBusy, // 204차: 토스 연동 매장 — 결제 전 패드 주문이 있음(true)·없음(false)·모름(null)
    Duration limit = idleLimit,
  }) =>
      guestPad &&
      !held &&
      now.difference(lastActivity) >= limit &&
      (tossPos == false || (tossPos == true && roomBusy == false));

  @override
  State<PadIdleHome> createState() => _PadIdleHomeState();
}

class _PadIdleHomeState extends State<PadIdleHome> {
  StreamSubscription<User?>? _authSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _storeSub;
  Timer? _check;
  DateTime _last = DateTime.now();
  String? _store; // 손님 방 패드로 로그인한 매장 (아니면 null)
  int? _room;
  bool _admin = false; // 240차: 매장용 패드(방 0)로 로그인 — 홈으로 보내기는 안 하고 자동 업데이트만 봄
  bool? _autoUpdate; // 240차: features.autoUpdate (null = 아직 못 읽음)
  bool? _tossPos;
  bool? _roomBusy; // 204차: 토스 연동 매장일 때만 — roomStatus.open이 비어 있지 않음
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _roomSub;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    PadIdleHome._live = this;
    try {
      _authSub = FirebaseAuth.instance.idTokenChanges().listen(_onUser);
    } catch (_) {
      // Firebase 초기화 전(테스트 등) — 아무것도 안 함
    }
    _check = Timer.periodic(const Duration(seconds: 30), (_) => _tick());
  }

  Future<void> _onUser(User? user) async {
    final gen = ++_gen;
    String? store;
    int? room;
    var admin = false;
    if (user != null) {
      try {
        final claims = await tokenClaimsOf(user);
        final r = claims?['room'];
        if (claims?['pad'] == true && claims?['store'] is String && r is num && r >= 1) {
          store = claims!['store'] as String;
          room = r.toInt();
        } else if (claims?['admin'] == true && claims?['store'] is String && AppUpdateService.supported) {
          // 240차: 매장용 패드(방 0) — 안드로이드 앱에서만(관리자 웹은 자동 업데이트와 상관없음)
          store = claims!['store'] as String;
          room = 0;
          admin = true;
        }
      } catch (_) {
        return; // 토큰을 잠깐 못 읽음(인터넷 끊김 등) — 지금 상태 그대로
      }
    }
    if (gen != _gen || (store == _store && room == _room)) return;
    _store = store;
    _room = room;
    _admin = admin;
    _autoUpdate = null;
    _tossPos = null;
    _last = DateTime.now();
    await _storeSub?.cancel();
    _storeSub = null;
    _watchRoom(false);
    if (store == null) return;
    // 매장 문서(누구나 읽기) — 운영자가 토스 연동을 켜고 끄면 바로 따라감. 문서 하나라 사용량 집계(metered)는 생략
    _storeSub = FirebaseFirestore.instance.collection('stores').doc(store).snapshots().listen(
      (s) {
        final f = StoreFeatures.fromStoreData(s.data());
        _tossPos = f.tossPos;
        _autoUpdate = f.autoUpdate;
        _watchRoom(_tossPos == true && !_admin);
      },
      onError: (e) => debugPrint('PadIdleHome: $e'),
    );
  }

  // 204차: 토스 연동 매장일 때만 그 방 roomStatus를 봄(order_ready_overlay와 같은 문서 — 문서 하나)
  void _watchRoom(bool on) {
    if (!on) {
      _roomSub?.cancel();
      _roomSub = null;
      _roomBusy = null;
      return;
    }
    if (_roomSub != null || _store == null || _room == null) return;
    _roomSub = FirebaseFirestore.instance
        .collection('stores')
        .doc(_store)
        .collection('roomStatus')
        .doc('$_room')
        .snapshots()
        .listen(
      (s) {
        final open = s.data()?['open'];
        _roomBusy = open is List && open.isNotEmpty;
      },
      onError: (e) => debugPrint('PadIdleHome roomStatus: $e'),
    );
  }

  void _touched() => _last = PadIdleHome.lastActivity = DateTime.now();

  void _tick() {
    final now = DateTime.now();
    if (PadIdleHome._holds.isNotEmpty) {
      _last = PadIdleHome.lastActivity = now; // 타이머·영상이 끝난 뒤부터 다시 셈
      return;
    }
    if (!PadIdleHome.shouldGoHome(
      lastActivity: _last,
      now: now,
      guestPad: _store != null && !_admin,
      tossPos: _tossPos,
      held: false,
      roomBusy: _roomBusy,
      limit: PadIdleHome._longHolds.isNotEmpty ? PadIdleHome.longIdleLimit : PadIdleHome.idleLimit, // 242차
    )) {
      return;
    }
    _last = now;
    GuestLanguage.instance.resetToDefault();
    PadShell.goHome();
  }

  @override
  void dispose() {
    if (PadIdleHome._live == this) PadIdleHome._live = null;
    _check?.cancel();
    _authSub?.cancel();
    _storeSub?.cancel();
    _roomSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 화면 어디를 만지든(스크롤·끌기 포함) 마지막 터치 시각만 고침 — 터치를 가로채지 않음
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _touched(),
      onPointerMove: (_) => _touched(),
      onPointerSignal: (_) => _touched(),
      child: widget.child,
    );
  }
}

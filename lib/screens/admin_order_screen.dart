import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:boardpad/services/room_settings_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:boardpad/models/order_flow.dart';
import 'package:boardpad/models/staff_call_reason.dart';
import 'package:boardpad/services/order_flow_service.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/alert_sound_service.dart'; // 312차
import 'package:boardpad/services/usage_meter.dart';
import 'package:boardpad/widgets/toss_send_badge.dart';
import 'package:boardpad/screens/admin_room_board_screen.dart';
import 'package:boardpad/widgets/admin_pad_gate.dart';
import 'package:boardpad/utils/order_items.dart';
import 'package:boardpad/widgets/app_update_button.dart';
import 'package:boardpad/widgets/pad_notice_sender.dart';
import 'package:boardpad/services/store_features.dart';
import 'package:boardpad/screens/admin_pad_tabs.dart';
import 'package:boardpad/widgets/parking_pad.dart';
import 'package:boardpad/widgets/pad_idle_home.dart';
import 'package:boardpad/widgets/guest_awaiting_panel.dart'; // 330차

class AdminOrderScreen extends StatefulWidget {
  const AdminOrderScreen({super.key});

  @override
  State<AdminOrderScreen> createState() => _AdminOrderScreenState();
}

/// 223차: 관리자 패드를 탭 두 개로 — [주문 목록] · [패드 공지] (위에서 눌러 오감)
/// - 새 주문·직원 호출 소리는 이 State의 구독이 냄 → 어느 탭에 있어도 남(탭은 화면 안에서만 바뀜, 화면을 새로 열지 않음)
/// - 패드 공지 탭에 있는 동안 새 주문·호출이 오면 [주문 목록] 탭에 빨간 '새 주문' 표시 (그 탭을 누르면 사라짐)
/// - 두 탭을 IndexedStack으로 둬서 오가도 주문 목록 구독을 다시 열지 않음(읽기 그대로). 패드 공지 탭은 처음 누를 때 만듦
/// 232차: 매장 기능에 따라 탭이 늘어남 — [업무]·[재고]·[주차] (운영자 허용 && 사장님 사용일 때만, StoreFeatures.tasksOn 등).
///   탭 수가 바뀌면 TabController를 새로 만들고 보고 있던 탭을 그대로 고름. 탭은 이름(key)으로 구분
class _AdminOrderScreenState extends State<AdminOrderScreen> with TickerProviderStateMixin {
  static List<String> _keysFor(StoreFeatures? f) => [
        'orders',
        'rooms', // 377차: 방 현황판(입실·인원 추가·퇴실) — 예전엔 위 [방 현황판] 버튼으로 새 화면
        'notice',
        if (f?.tasksOn ?? false) 'tasks',
        if (f?.stockOn ?? false) 'stock',
        if (f?.parkingOn ?? false) 'parking',
      ];
  List<String> _tabKeys = _keysFor(StoreFeaturesService.last);
  late TabController _tabs = _makeTabs(0);
  StreamSubscription<StoreFeatures>? _featureSubscription;
  final Set<String> _opened = {'orders'}; // 한 번이라도 연 탭 (223차 패드 공지처럼 처음 누를 때 만듦)
  String get _tabKey => _tabKeys[_tabs.index.clamp(0, _tabKeys.length - 1)];

  TabController _makeTabs(int index) => TabController(length: _tabKeys.length, initialIndex: index, vsync: this)
    ..addListener(() {
      if (!mounted) return;
      setState(() {
        _opened.add(_tabKey);
        if (_tabKey == 'orders') _newWhileAway = false;
      });
    });

  void _onFeatures(StoreFeatures f) {
    final keys = _keysFor(f);
    if (!mounted || keys.join(',') == _tabKeys.join(',')) return;
    final current = _tabKey;
    setState(() {
      _tabKeys = keys;
      final old = _tabs;
      _tabs = _makeTabs(keys.contains(current) ? keys.indexOf(current) : 0);
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    });
  }

  // 377차: 아래 IndexedStack 화면 순서 = 주문 목록 · 패드 공지 · 나머지(탭 순서대로)
  List<String> get _stackRest => [for (final k in _tabKeys) if (k != 'orders' && k != 'notice') k];
  int get _stackIndex {
    final order = ['orders', 'notice', ..._stackRest];
    final i = order.indexOf(_tabKey);
    return i < 0 ? 0 : i;
  }

  bool get _noticeOpened => _opened.contains('notice'); // 223차: 패드 공지 탭을 한 번이라도 열었는지

  // 238차: 화면에 쓰는 구독은 한 번만 만듦 — 예전엔 build 안에서 .snapshots()를 불러서, 탭을 옮기거나
  //   새 주문 표시·카테고리 순서로 화면을 다시 그릴 때마다 구독이 새로 생겨 주문 목록이 잠깐 '불러오는 중'
  //   (깜빡임)이 되고 주문 문서를 처음부터 다시 읽었음(Firestore 읽기 비용도 그만큼)
  late final Stream<QuerySnapshot> _callsView = StoreScope.col('staff_calls')
      .where('isAcknowledged', isEqualTo: false)
      .snapshots()
      .metered();
  // 275차: 주문 목록은 '오늘 아침 6시(한국) 뒤' 주문만 — 매일 아침 6시에 저절로 비워짐(문서는 안 지움).
  //   예전엔 지우지 않은 주문을 전부 구독해서, 주문이 쌓일수록 읽기가 늘었음
  DateTime _padSince = padOrderDayStart(DateTime.now());
  late Stream<QuerySnapshot> _ordersView = _ordersFrom(_padSince);
  Timer? _dayTimer;
  // 275차(검사관): 6시 전에 들어와 아직 안 끝난 주문(접수·준비중·준비 완료)은 6시가 지나도 목록에 남김 —
  //   진행 중 주문만 따로 구독해서 합침(방 현황판과 같은 모양, 진행 중 주문만이라 읽기 적음)
  late final Stream<QuerySnapshot> _activeView = StoreScope.col('orders')
      .where('status', whereIn: const ['pending', 'preparing', 'ready'])
      .snapshots()
      .metered();
  static Stream<QuerySnapshot> _ordersFrom(DateTime since) => StoreScope.col('orders')
      .where('timestamp', isGreaterThanOrEqualTo: Timestamp.fromDate(since))
      .orderBy('timestamp', descending: true)
      .snapshots()
      .metered();
  late final Stream<OrderFlow> _flowView = OrderFlowService.watch();
  bool _newWhileAway = false; // 223차: 패드 공지 탭에 있는 동안 새 주문·호출이 옴
  final _audioPlayer = AudioPlayer();
  StreamSubscription? _callSubscription;
  StreamSubscription? _orderSubscription;
  // 320차: 지연 주문 알림 — 진행 중 주문(접수·준비중·준비 완료)의 주문 시각을 들고 있다가 30초마다 검사
  StreamSubscription? _staleSubscription;
  Timer? _staleTimer;
  List<DateTime> _activeTimes = const [];
  DateTime? _lastStaleAlert;
  // 320차: 패드 배터리 부족 알림 — 매장 설정에서 켠 매장만 padTablets를 구독(꺼져 있으면 읽기 0)
  StreamSubscription? _batterySubscription;
  final Set<int> _lowAlerted = {};
  // 97차: 이미 본 직원 호출·주문 번호. 서버에서 처음 받은 목록(캐시 말고)으로 채운 뒤,
  // 그 뒤에 '처음 보는' 번호가 생길 때만 소리를 냄. 예전엔 첫 결과 하나만 건너뛰어서,
  // 첫 결과가 기기 캐시에서 오면 이어서 온 서버 결과의 예전 주문·호출로 띵동이 울렸음
  final Set<String> _seenCalls = {};
  bool _callsReady = false;
  final Set<String> _seenOrders = {};
  bool _ordersReady = false;
  // 183차: 주문 카드 메뉴 줄을 같은 카테고리끼리 묶을 때 쓰는 [카테고리 관리] 순서 (문서 하나 구독)
  StreamSubscription? _categorySubscription;
  List<String> _categoryOrder = const [];

  @override
  void initState() {
    super.initState();
    quietFocus(_audioPlayer); // 279차
    AlertSounds.instance.attach(); // 312차: 알림음 설정 구독·파일 미리 받기
    _listenForStaffCalls();
    _listenForOrders();
    _listenForStaleOrders(); // 320차
    AlertSounds.instance.revision.addListener(_syncBatteryWatch); // 320차
    _syncBatteryWatch();
    // 275차: 1분마다 '하루'가 바뀌었는지(아침 6시 지남) 보고 바뀌었으면 구독을 새로 (패드가 잠들었다 깨도 맞게)
    _dayTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      final since = padOrderDayStart(DateTime.now());
      if (since == _padSince || !mounted) return;
      setState(() {
        _padSince = since;
        _ordersView = _ordersFrom(since);
      });
    });
    _featureSubscription = StoreFeaturesService.watch().listen(_onFeatures); // 232차
    _categorySubscription = StoreScope.col('settings').doc('categories').snapshots().listen((d) {
      final list = (d.data()?['list'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
      if (mounted) setState(() => _categoryOrder = list);
    }, onError: (_) {});
  }

  /// 224차: 주문 문서의 room('#10') → 자유 이름 또는 '#10'
  static String _roomShort(RoomNames names, Object? room) {
    final raw = '${room ?? '#?'}';
    final n = int.tryParse(raw.replaceAll('#', '').trim());
    return n == null ? raw : names.short(n);
  }

  /// 새로 생긴 문서가 있으면 true. 서버 결과를 처음 받기 전까지는 목록만 채우고 false
  /// 222차: 두 구독은 includeMetadataChanges: true — 안 그러면 캐시 결과와 서버 결과가 같을 때
  /// '서버에서 왔음' 결과가 따로 안 와서 준비가 안 켜지고, 대시보드를 연 뒤 첫 주문·첫 호출이 무음이었음
  /// (출처만 바뀐 결과는 docChanges가 비어 요금·metered 집계 0, 같은 번호는 _seen으로 걸러 소리 중복 없음)
  static bool _hasNew(QuerySnapshot snapshot, Set<String> seen, bool ready) {
    final ids = snapshot.docs.map((d) => d.id).toSet();
    final fresh = ready && ids.difference(seen).isNotEmpty;
    seen.addAll(ids);
    return fresh;
  }

  void _listenForStaffCalls() {
    _callSubscription = StoreScope.col('staff_calls')
        .where('isAcknowledged', isEqualTo: false)
        .snapshots(includeMetadataChanges: true)
        .metered()
        .listen((snapshot) {
      if (_hasNew(snapshot, _seenCalls, _callsReady)) {
        AlertSounds.instance.play(AlertSoundKind.call, _audioPlayer); // 312차: 매장 설정 '알림음'(파일·크기), 없으면 띵동
        PadIdleHome.bump(); // 240차: 알림이 울린 뒤 5분은 자동 업데이트 창을 안 띄움
        _markAway();
      }
      if (!snapshot.metadata.isFromCache) _callsReady = true;
    });
  }

  /// 200차: 새 주문 소리 — 플랫폼6만 사용자가 보낸 소리(ElevenLabs로 만든 'TOOOOT', 약 4초), 다른 매장은 띵동.
  /// 312차: 이제 알림음 3종(새 주문·직원 호출·포스 실패)은 매장 설정 '알림음'에서 파일·크기를 정함 —
  ///   파일이 없으면 기본음(AlertSounds.defaultAsset: 플랫폼6 새 주문은 기차 소리, 나머지 띵동)

  void _listenForOrders() {
    _orderSubscription = StoreScope.col('orders')
        .where('status', isEqualTo: 'pending')
        .snapshots(includeMetadataChanges: true)
        .metered()
        .listen((snapshot) {
      if (_hasNew(snapshot, _seenOrders, _ordersReady)) {
        AlertSounds.instance.play(AlertSoundKind.order, _audioPlayer); // 312차
        PadIdleHome.bump(); // 240차
        _markAway();
      }
      if (!snapshot.metadata.isFromCache) _ordersReady = true;
    });
  }

  /// 320차: 지연 주문 알림음 — 매장 설정 '알림음 > 지연 주문'(AlertSounds.instance.stale)을 켠 매장만.
  ///   '완료'로 안 바꾼 주문이 N분 넘게 있으면 한 번 울리고, 계속 남아 있으면 M분마다 다시 울림. 다 처리하면 멈춤(다음에 또 쌓이면 N분부터 다시).
  ///   구독은 _activeView와 같은 쿼리(진행 중 주문) — 같은 구독을 SDK가 나눠 쓰므로 읽기 비용은 그대로(metered 중복 집계를 피하려고 metered는 안 붙임).
  ///   검사는 30초마다 기기 안에서만 함(읽기·쓰기 0). 12시간 넘게 남은 예전 주문은 잊힌 것으로 보고 무시(밤새 울리지 않게)
  void _listenForStaleOrders() {
    _staleSubscription = StoreScope.col('orders')
        .where('status', whereIn: const ['pending', 'preparing', 'ready'])
        .snapshots()
        .listen((snapshot) {
      final times = <DateTime>[];
      for (final d in snapshot.docs) {
        final ts = d.data()['timestamp'];
        if (ts is Timestamp) times.add(ts.toDate());
      }
      _activeTimes = times;
      _checkStale();
    }, onError: (_) {});
    _staleTimer = Timer.periodic(const Duration(seconds: 30), (_) => _checkStale());
  }

  /// 320차: 배터리 부족 알림 — 설정을 켰을 때만 padTablets(방마다 문서 1개, 패드가 바뀔 때만 올림)를 구독.
  ///   충전 중이 아니고 기준 % 이하인 패드가 새로 생기면 한 번 알림. 기준보다 5% 넘게 오르거나 충전하면 다시 알림 대상.
  ///   3시간 넘게 신호가 없는 패드(꺼 둔 것)는 무시. 캐시 결과는 건너뜀(예전 값으로 울리지 않게)
  void _syncBatteryWatch() {
    final on = AlertSounds.instance.lowBattery.enabled;
    if (on && _batterySubscription == null) {
      _batterySubscription = StoreScope.col('padTablets').snapshots().listen(_onTablets, onError: (_) {});
    } else if (!on && _batterySubscription != null) {
      _batterySubscription?.cancel();
      _batterySubscription = null;
      _lowAlerted.clear();
    }
  }

  void _onTablets(QuerySnapshot snapshot) {
    if (!mounted || snapshot.metadata.isFromCache) return;
    final limit = AlertSounds.instance.lowBattery.percent;
    final now = DateTime.now();
    final fresh = <String>[];
    for (final d in snapshot.docs) {
      final room = int.tryParse(d.id);
      final m = d.data() as Map<String, dynamic>;
      final level = m['battery'];
      if (room == null || level is! int) continue;
      final at = m['updatedAt'];
      final recent = at is Timestamp && now.difference(at.toDate()) < const Duration(hours: 3);
      final charging = m['charging'] == true;
      final low = recent && !charging && level <= limit;
      if (low) {
        if (_lowAlerted.add(room)) fresh.add('${room == 0 ? '주문용 패드' : '$room번 방 패드'} $level%');
      } else if (charging || level > limit + 5 || !recent) {
        _lowAlerted.remove(room);
      }
    }
    if (fresh.isEmpty) return;
    AlertSounds.instance.play(AlertSoundKind.battery, _audioPlayer);
    PadIdleHome.bump();
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 12),
        backgroundColor: const Color(0xFFB45309),
        content: Text('🔋 배터리가 부족해요: ${fresh.join(' · ')} — 충전해 주세요'),
      ));
  }

  void _checkStale() {
    final cfg = AlertSounds.instance.stale;
    if (!mounted || !cfg.enabled) {
      _lastStaleAlert = null;
      return;
    }
    final now = DateTime.now();
    final limit = Duration(minutes: cfg.minutes);
    final forgotten = const Duration(hours: 12);
    final hasStale = _activeTimes.any((t) {
      final age = now.difference(t);
      return age >= limit && age < forgotten;
    });
    if (!hasStale) {
      _lastStaleAlert = null;
      return;
    }
    final last = _lastStaleAlert;
    if (last != null && now.difference(last) < Duration(minutes: cfg.repeatMinutes)) return;
    _lastStaleAlert = now;
    AlertSounds.instance.play(AlertSoundKind.stale, _audioPlayer);
    PadIdleHome.bump();
  }

  // 223차: 패드 공지 탭에 있을 때 온 새 주문·호출 → [주문 목록] 탭에 표시
  void _markAway() {
    if (mounted && _tabKey != 'orders' && !_newWhileAway) setState(() => _newWhileAway = true);
  }

  Widget _tabLabel(IconData icon, String text, {bool alert = false}) => Tab(
        height: 50,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 22),
            const SizedBox(width: 8),
            Text(text, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            if (alert) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: Colors.redAccent, borderRadius: BorderRadius.circular(10)),
                child: const Text('새 주문', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
              ),
            ],
          ],
        ),
      );

  @override
  void dispose() {
    _tabs.dispose();
    _dayTimer?.cancel(); // 275차
    _featureSubscription?.cancel();
    _callSubscription?.cancel();
    _orderSubscription?.cancel();
    _staleSubscription?.cancel(); // 320차
    AlertSounds.instance.revision.removeListener(_syncBatteryWatch);
    _batterySubscription?.cancel();
    _staleTimer?.cancel();
    _categorySubscription?.cancel();
    AlertSounds.instance.detach(); // 312차
    _audioPlayer.dispose();
    super.dispose();
  }

  // 1. 상태 변경 함수 (Firestore 실시간 업데이트)
  // 다음 상태는 주문의 수령 방식(flow)에 따라 다름 — models/order_flow.dart (58차)
  //   서빙: 접수 → 준비중 → 완료 / 카운터 수령: 접수 → 준비중 → 준비 완료(패드 알림) → 완료
  Future<void> _toggleOrderStatus(String docId, String currentStatus, OrderFlow flow) async {
    final next = flow.nextStatus(currentStatus);
    if (next == null) return;
    await StoreScope.col('orders').doc(docId).update({
      'status': next,
      // 카운터 결제 후 수령: 전달 완료 = 결제도 끝 (나중에 매출 통계에서 씀)
      if (next == 'completed' && flow.payAtPickup) 'paid': true,
    });
  }

  // 2. 주문 삭제 — 275차: 패드 목록에서만 숨김(padHiddenAt). 주문 문서는 남아서 관리자 웹 '주문 기록'에서
  //   잘못 지운 주문을 확인할 수 있음. 진짜 지우기는 관리자 웹 '주문 기록'에서만 (firestore.rules)
  Future<void> _deleteOrder(String docId) async {
    try {
      await StoreScope.col('orders').doc(docId).update({'padHiddenAt': FieldValue.serverTimestamp()});
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('삭제하지 못했어요. 인터넷 연결을 확인하고 다시 눌러 주세요. ($e)')));
    }
  }

  // 직원 호출 확인 처리
  Future<void> _acknowledgeCall(String docId) async {
    await StoreScope.col('staff_calls')
        .doc(docId)
        .update({'isAcknowledged': true});
  }

  // 159차: 뒤로 가기 대신 로그아웃 버튼 — 눌러서 확인하면 대시보드를 닫음(닫히면 login_screen.dart가 로그아웃)
  Future<void> _confirmLogout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('로그아웃할까요?', style: TextStyle(fontWeight: FontWeight.bold)),
        content: const Text('관리자 화면을 닫고 로그인 화면으로 가요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('로그아웃')),
        ],
      ),
    );
    if (ok == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    // 159차: 안드로이드 뒤로 가기로 관리자 화면이 닫히지 않게 (나가기는 로그아웃 버튼으로만)
    return PopScope(
      canPop: false,
      child: Scaffold(
      backgroundColor: const Color(0xFF1E2B3C),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1E2B3C),
        automaticallyImplyLeading: false, // 159차: 뒤로 가기 화살표 없앰
        titleSpacing: 8,
        title: Row(
          children: [
            TextButton.icon(
              onPressed: _confirmLogout,
              icon: const Icon(Icons.logout, color: Colors.white70),
              label: const Text('로그아웃', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
        // 223차: 탭 두 개 — 주문 목록 / 패드 공지
        bottom: TabBar(
          controller: _tabs,
          indicatorColor: Colors.white,
          indicatorWeight: 4,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white54,
          dividerColor: Colors.white24,
          // 232차: 탭이 많아지면 가로로 밀어서 봄
          isScrollable: _tabKeys.length > 3,
          tabAlignment: _tabKeys.length > 3 ? TabAlignment.start : null,
          tabs: [
            for (final k in _tabKeys)
              switch (k) {
                'orders' => _tabLabel(Icons.receipt_long_rounded, '주문 목록', alert: _newWhileAway),
                'rooms' => _tabLabel(Icons.meeting_room_outlined, '방 현황판'),
                'notice' => _tabLabel(Icons.campaign_rounded, '패드 공지'),
                'tasks' => _tabLabel(Icons.checklist_rounded, '업무'),
                'stock' => _tabLabel(Icons.inventory_2_outlined, '재고'),
                _ => _tabLabel(Icons.local_parking_rounded, '주차'),
              },
          ],
        ),
        iconTheme: const IconThemeData(color: Colors.white),
        actions: [
          // 212차: 새 버전이 있을 때만 [업데이트] (안드로이드 패드 앱) — 로그아웃 안 하고 바로 설치
          const AppUpdateButton.bar(),
          // 112차 [방 현황판] 버튼 → 377차부터 탭(입실·퇴실까지)
          // 지금 매장의 음식 수령 방식 (관리자 웹 '매장 설정'에서 바꿈). 이미 들어온 주문은 주문할 때의 방식대로
          StreamBuilder<OrderFlow>(
            stream: _flowView, // 238차
            builder: (context, snap) {
              final flow = snap.data;
              if (flow == null) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text('수령 방식: ${flow.title}',
                        style: const TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600)),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      // 223차: 탭 — 0 주문 목록(예전 화면 그대로), 1 패드 공지(PadNoticePanel — 관리자 웹 '패드 공지'와 같은 화면)
      // 233차: 주차 확인 요청이 오면 어느 탭에 있든 소리 + 답하기 창 (주차 탭이 있을 때만 구독)
      body: ParkingWatcher(
        enabled: _tabKeys.contains('parking'),
        child: IndexedStack(
        index: _stackIndex, // 377차: 탭 순서(주문 목록·방 현황판·패드 공지…)와 아래 화면 순서(주문 목록·패드 공지·나머지)가 달라서 이름으로
        sizing: StackFit.expand,
        children: [
      Column(
        children: [
          // ── 직원 호출 섹션 ──
          StreamBuilder<QuerySnapshot>(
            stream: _callsView, // 238차
            builder: (context, snapshot) {
              if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
                return const SizedBox.shrink();
              }
              final calls = snapshot.data!.docs.toList()
                ..sort((a, b) {
                  final aTs = (a.data() as Map)['timestamp'];
                  final bTs = (b.data() as Map)['timestamp'];
                  if (aTs == null || bTs == null) return 0;
                  return (bTs as Timestamp).compareTo(aTs as Timestamp);
                });
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text('직원 호출', style: TextStyle(color: Colors.orangeAccent, fontWeight: FontWeight.bold, fontSize: 14)),
                  ),
                  ...calls.map((doc) {
                    final data = doc.data() as Map<String, dynamic>;
                    final room = data['roomNumber']?.toString() ?? '?';
                    // 139차: 손님이 고른 호출 사유 (없으면 예전 호출 — 그냥 '직원 호출')
                    // 159차: 여러 개를 한 번에 고른 호출(reasons)은 '게임 설명 · 물·컵'처럼 모두
                    final reasons = staffCallReasonsOf(data);
                    final reason = reasons.isEmpty ? null : reasons.first;
                    final ts = data['timestamp'];
                    String timeStr = '';
                    if (ts != null && ts is Timestamp) {
                      final dt = ts.toDate().toLocal();
                      final h = dt.hour.toString().padLeft(2, '0');
                      final m = dt.minute.toString().padLeft(2, '0');
                      timeStr = '$h:$m';
                    }
                    return Container(
                      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                      height: 80,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8.0),
                        border: Border.all(color: Colors.orangeAccent, width: 1.5),
                        boxShadow: [
                          BoxShadow(color: Colors.orange.withValues(alpha: 0.15), blurRadius: 6, offset: const Offset(0, 2)),
                        ],
                      ),
                      child: Row(
                        children: [
                          // 왼쪽: 방 번호
                          Container(
                            width: 80,
                            decoration: const BoxDecoration(
                              color: Color(0xFFE67E22),
                              borderRadius: BorderRadius.horizontal(left: Radius.circular(6.5)),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                RoomNamesBuilder( // 224차: 자유 이름을 정한 방은 이름
                                  builder: (context, names) => FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(names.isCustom(int.tryParse(room)) ? names.label(int.tryParse(room)) : room,
                                        style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: Colors.white)),
                                  ),
                                ),
                                if (timeStr.isNotEmpty)
                                  Text(timeStr, style: const TextStyle(color: Colors.white70, fontSize: 11)),
                              ],
                            ),
                          ),
                          // 중앙: 호출 사유 (왜 불렀는지 알고 가도록) — 사유가 없으면 '직원 호출'
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              child: Row(
                                children: [
                                  Icon(reason?.icon ?? Icons.notifications_active, color: const Color(0xFFE67E22), size: 22),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      reasons.isEmpty ? '직원 호출' : reasons.map((r) => r.label).join(' · '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Colors.black87),
                                    ),
                                  ),
                                  if (reason != null) ...[
                                    const SizedBox(width: 8),
                                    const Text('직원 호출', style: TextStyle(fontSize: 13, color: Colors.black45)),
                                  ],
                                ],
                              ),
                            ),
                          ),
                          // 오른쪽: 확인 버튼
                          Padding(
                            padding: const EdgeInsets.all(12.0),
                            child: ElevatedButton(
                              onPressed: () => _acknowledgeCall(doc.id),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFE67E22),
                                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8.0)),
                              ),
                              child: const Text('확인', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                  const Divider(color: Colors.white24, height: 1),
                ],
              );
            },
          ),

          // 330차: 손님 폰 주문 확인 대기(수락·거절) — 운영자가 '손님 폰 주문(QR)'을 켠 매장만, 없으면 아무것도 안 그림
          GuestAwaitingPanel(compact: true, onNew: () {
            AlertSounds.instance.play(AlertSoundKind.order, _audioPlayer);
            PadIdleHome.bump();
            _markAway();
          }),

          // 113차: 포스로 못 넘어간 주문 알림 (토스 POS 연동 매장 — 실패 또는 2분 넘게 '포스 대기')
          const TossStuckBanner(),

          // ── 주문 목록 섹션 ──
          Expanded(
            child: StreamBuilder<QuerySnapshot>(
              stream: _activeView, // 275차: 6시 전 진행 중 주문
              builder: (context, activeSnap) => StreamBuilder<QuerySnapshot>(
              stream: _ordersView, // 238차
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (!snapshot.hasData) {
                  return const Center(child: Text('대기 중인 주문이 없습니다.', style: TextStyle(color: Colors.white, fontSize: 18)));
                }

                // 275차: 패드에서 지운(숨긴) 주문은 빼고, 6시 전에 들어와 아직 진행 중인 주문은 맨 아래에 더함
                final todayIds = snapshot.data!.docs.map((d) => d.id).toSet();
                final orders = [
                  ...snapshot.data!.docs,
                  ...?activeSnap.data?.docs.where((d) => !todayIds.contains(d.id)),
                ].where((d) {
                  final m = d.data() as Map<String, dynamic>?;
                  if (m?['padHiddenAt'] != null) return false;
                  // 379차: 퇴실 이용 요금(kind stay)은 주문 목록에 안 띄움 — 단 포스로 못 보낸(failed) 것은 카드의 [포스 실패 · 다시]·[삭제]를 쓰게 남김
                  final kind = m?['kind'];
                  if ((kind == 'stay' || kind == 'stayIn') && (m?['tossPos'] as Map?)?['state'] != 'failed') return false; // 380차: 입실 주문도
                  // 330차: 손님 폰 주문 중 확인 대기·거절·시간 초과는 목록에 안 섞음(확인 대기는 위쪽 구역에서 수락해야 접수됨)
                  final st = m?['status'];
                  return st != 'awaiting' && st != 'rejected' && st != 'expired';
                }).toList();
                if (orders.isEmpty) {
                  return const Center(child: Text('대기 중인 주문이 없습니다.', style: TextStyle(color: Colors.white, fontSize: 18)));
                }

                return ListView.builder(
                  padding: const EdgeInsets.all(16.0),
                  itemCount: orders.length,
                  itemBuilder: (context, index) {
                    final doc = orders[index];
                    final data = doc.data() as Map<String, dynamic>;
                    final docId = doc.id;

                    final String statusStr = (data['status'] ?? 'pending').toString();
                    final flow = OrderFlow.parse(data['flow']); // 없으면(예전 주문) 서빙
                    final isCompleted = statusStr == 'completed';
                    final isReady = statusStr == 'ready';

                    // 183차: 같은 카테고리 메뉴끼리 붙여서 (예: 음료는 음료끼리)
                    final items = groupOrderItems(
                        data['items'] as List<dynamic>? ?? const [], data['lines'] as List<dynamic>?, _categoryOrder);

                    // 폰 세로(폭 600 미만): 위아래로 쌓는 카드 — 가로 고정폭(방 100·가격 120·버튼 132)이 375px에 안 들어가서 (80차)
                    if (MediaQuery.sizeOf(context).width < 600) {
                      return _compactOrderCard(
                        docId: docId,
                        data: data,
                        statusStr: statusStr,
                        flow: flow,
                        isCompleted: isCompleted,
                        isReady: isReady,
                        items: items,
                      );
                    }

                    return Container(
                      margin: const EdgeInsets.only(bottom: 16.0),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8.0),
                        // 준비 완료(손님이 받으러 오는 중)는 초록 테두리
                        border: isReady ? Border.all(color: const Color(0xFF27AE60), width: 2.5) : null,
                        boxShadow: [
                          BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 5, offset: const Offset(0, 2))
                        ],
                      ),
                      // 183차: 높이 140 고정 → 메뉴 줄 수만큼 늘어남 (최소 140). 왼쪽 방 번호 칸·버튼은 카드 높이만큼
                      constraints: const BoxConstraints(minHeight: 140),
                      child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 왼쪽: 방 번호
                          Container(
                            width: 100,
                            decoration: BoxDecoration(
                              color: isCompleted ? Colors.black87 : Color((data['roomColor'] as int?) ?? 0xFFC2365A),
                              borderRadius: const BorderRadius.horizontal(left: Radius.circular(8.0)),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                // 224차: 자유 이름을 정한 방은 이름, 아니면 '#10' 그대로
                                RoomNamesBuilder(
                                  builder: (context, names) => FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 6),
                                      child: Text(_roomShort(names, data['room']),
                                          style: const TextStyle(fontSize: 32, fontWeight: FontWeight.bold, color: Colors.white)),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(data['time'] ?? '', style: const TextStyle(color: Colors.white70)),
                                const SizedBox(height: 6),
                                Text(flow.statusText(statusStr),
                                    style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                                if (flow.isPickup)
                                  Text(flow.badge, style: const TextStyle(color: Colors.white70, fontSize: 11)),
                              ],
                            ),
                          ),
                          // 중앙: 가격 및 메뉴
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.all(16.0),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    width: 120,
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(wonText('${data['price'] ?? ''}'), // 211차: 31,700원처럼 쉼표
                        style: TextStyle(fontSize: 22, color: isCompleted ? Colors.grey : Colors.black87, fontWeight: FontWeight.bold)),
                                        const SizedBox(height: 6),
                                        // 토스 POS로 보냈는지 (64차, 연동 안 쓰는 매장은 안 보임)
                                        TossSendBadge(
                                          orderId: docId,
                                          tossPos: data['tossPos'] is Map ? Map<String, dynamic>.from(data['tossPos'] as Map) : null,
                                        ),
                                      ],
                                    ),
                                  ),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        for (final it in items)
                                          Padding(
                                            padding: const EdgeInsets.only(bottom: 2),
                                            child: Text(it, style: TextStyle(fontSize: 16, color: isCompleted ? Colors.grey : Colors.black87)),
                                          ),
                                        const Spacer(), // 메뉴가 적으면 요청사항은 카드 아래쪽에 (예전 모양)
                                        Divider(color: Colors.grey[300]),
                                        Text(data['notes'] ?? '', style: TextStyle(fontSize: 12, color: isCompleted ? Colors.grey : Colors.grey[600])),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          // 오른쪽: 상태 변경 버튼
                          Padding(
                            padding: const EdgeInsets.all(16.0),
                            child: Center(
                              child: _buildStatusButton(docId, statusStr, flow),
                            ),
                          ),
                        ],
                      ),
                      ),
                    );
                  },
                );
              },
            ),
            ), // 275차: 바깥 StreamBuilder(_activeView)
          ),
        ],
      ),
          // 패드 공지 탭 — 밝은 바탕(관리자 웹과 같은 모양). 처음 누르기 전엔 만들지 않음(구독 안 함)
          _noticeOpened
              ? const ColoredBox(color: Color(0xFFF4F6F8), child: SafeArea(top: false, child: PadNoticePanel()))
              : const SizedBox.shrink(),
          // 232차: 업무·재고·주차 탭 (처음 누를 때 만듦)
          // 377차 방 현황판 탭: 이 탭을 보고 있을 때만 만듦 — 다른 탭으로 가면 방 상태·주문·호출 구독을 끊음(읽기 아끼기)
          for (final k in _stackRest)
            k == 'rooms'
                ? (_tabKey == 'rooms' ? adminPadTextSize(const AdminRoomBoardScreen(pad: true, embedded: true)) : const SizedBox.shrink())
                : !_opened.contains(k)
                    ? const SizedBox.shrink()
                    : AdminPadFeatureTab(feature: k),
        ],
      ),
      ),
    ),
    );
  }

  // 폰 세로용 주문 카드: [방 번호·시간·상태] 머리 → 메뉴·요청사항 → 금액 → 꽉 찬 버튼
  Widget _compactOrderCard({
    required String docId,
    required Map<String, dynamic> data,
    required String statusStr,
    required OrderFlow flow,
    required bool isCompleted,
    required bool isReady,
    required List<String> items,
  }) {
    final Color roomColor = isCompleted ? Colors.black87 : Color((data['roomColor'] as int?) ?? 0xFFC2365A);
    final Color ink = isCompleted ? Colors.grey : Colors.black87;
    final String notes = (data['notes'] ?? '').toString().trim();
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: isReady ? Border.all(color: const Color(0xFF27AE60), width: 2.5) : null,
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 8, offset: const Offset(0, 2))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 머리: 방 번호 · 주문 시각 · 상태
          Container(
            color: roomColor,
            padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
            child: Row(
              children: [
                RoomNamesBuilder( // 224차: 방 이름
                  builder: (context, names) => Text(_roomShort(names, data['room']),
                      style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: Colors.white)),
                ),
                const SizedBox(width: 10),
                Text((data['time'] ?? '').toString(), style: const TextStyle(color: Colors.white70, fontSize: 13)),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    flow.isPickup ? '${flow.statusText(statusStr)} · ${flow.badge}' : flow.statusText(statusStr),
                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
          // 본문: 메뉴 → 요청사항 → 금액
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final it in items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(it, style: TextStyle(fontSize: 16, color: ink, height: 1.3)),
                  ),
                if (notes.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(color: const Color(0xFFF4F5F7), borderRadius: BorderRadius.circular(8)),
                    child: Text(notes, style: TextStyle(fontSize: 13, color: isCompleted ? Colors.grey : Colors.grey[700])),
                  ),
                ],
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text(wonText('${data['price'] ?? ''}'), // 211차: 31,700원처럼 쉼표
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: ink)),
                    const SizedBox(width: 8),
                    Flexible(
                      child: TossSendBadge(
                        orderId: docId,
                        tossPos: data['tossPos'] is Map ? Map<String, dynamic>.from(data['tossPos'] as Map) : null,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          // 아래: 상태 변경 버튼 (가로 꽉 차게)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: _buildStatusButton(docId, statusStr, flow, compact: true),
          ),
        ],
      ),
    );
  }

  // 3. 상태 버튼 위젯 (글자·다음 상태는 수령 방식에 따라 — models/order_flow.dart)
  // compact: 폰 세로 카드에서 가로 꽉 찬 52px 버튼
  Widget _buildStatusButton(String docId, String currentStatus, OrderFlow flow, {bool compact = false}) {
    final Size? fixed = compact ? null : const Size(132, 72);
    final Size minimum = compact ? const Size.fromHeight(52) : const Size(132, 72);
    if (currentStatus == 'completed') {
      return ElevatedButton(
        onPressed: () => _deleteOrder(docId),
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFFE53935), // 183차 신호등: 빨강
          fixedSize: fixed,
          minimumSize: minimum,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8.0)),
        ),
        child: const Text('삭제', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
      );
    }

    // 183차 신호등: 준비 시작 = 연한 파랑, 서빙 완료(픽업은 준비 완료) = 노랑, 삭제 = 빨강.
    //        밝은 바탕이라 글자는 진한 색. 픽업의 '받아 감'(ready)은 예전처럼 초록
    final (Color color, Color textColor) = switch (currentStatus) {
      'pending' => (const Color(0xFF90CAF9), const Color(0xFF0D3C61)),
      'ready' => (const Color(0xFF27AE60), Colors.white),
      _ => (const Color(0xFFFFD54F), const Color(0xFF4E3B00)),
    };
    return ElevatedButton(
      onPressed: () => _toggleOrderStatus(docId, currentStatus, flow),
      style: ElevatedButton.styleFrom(
        backgroundColor: color,
        fixedSize: fixed,
        minimumSize: minimum,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8.0)),
      ),
      child: Text(flow.buttonLabel(currentStatus),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: textColor, height: 1.25)),
    );
  }
}


/// 113차: 포스로 못 넘어간 주문 알림 — 토스 POS 연동 매장의 주문 중 최근 3시간 안에
///   포스 보내기 실패(failed) 또는 2분 넘게 '포스 대기'(queued·claimed)인 것.
///   새로 생기면 띵동 한 번. 포스 전원·인터넷을 확인하고 주문 카드의 '포스 실패 · 다시'로 다시 보냄
/// 279차: 관리자 패드(안드로이드 앱)의 알림 소리는 '오디오 포커스'를 잡지 않게 — 기본값(gain)이면 소리 둘이 겹칠 때
///   나중 소리가 먼저 소리를 끊음. 포스 연동 뒤 첫 주문에서 주문 소리가 안 났던 것(포스 알림 띵동 등과 겹침으로 추정)을 막음
void quietFocus(AudioPlayer p) {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  p.setAudioContext(AudioContext(android: const AudioContextAndroid(audioFocus: AndroidAudioFocus.none))).catchError((_) {});
}

class TossStuckBanner extends StatefulWidget {
  const TossStuckBanner({super.key});

  @override
  State<TossStuckBanner> createState() => _TossStuckBannerState();
}

class _TossStuckBannerState extends State<TossStuckBanner> {
  static const _waitLimit = Duration(minutes: 2);
  static const _recent = Duration(hours: 3);
  // 구독은 한 번만 (100차 규칙) — tossPos.state 한 칸 조건이라 색인 필요 없음
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _stream = StoreScope.col('orders')
      .where('tossPos.state', whereIn: const ['queued', 'claimed', 'failed'])
      .snapshots()
      .metered();
  Timer? _tick;
  final Set<String> _alerted = {};
  final _player = AudioPlayer();
  // 358차: 토스 POS 연동을 켠 매장만 — 꺼진 매장은 주문 목록을 구독하지 않음(_stream은 late라 처음 쓸 때 만들어짐), 연동을 끈 뒤 남은 '포스 대기·실패' 주문 알림도 안 띄움
  bool? _tossOn;

  @override
  void initState() {
    super.initState();
    _tossOn = StoreFeaturesService.last?.tossPos;
    if (_tossOn == null) {
      StoreFeaturesService.load().then((f) {
        if (mounted) setState(() => _tossOn = f.tossPos);
      });
    }
    quietFocus(_player); // 279차
    AlertSounds.instance.attach(); // 312차
    _tick = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    AlertSounds.instance.detach(); // 312차
    _player.dispose();
    super.dispose();
  }

  static DateTime? _at(dynamic v) => DateTime.tryParse('${v ?? ''}')?.toLocal();

  @override
  Widget build(BuildContext context) {
    if (_tossOn != true) return const SizedBox.shrink();
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _stream,
      builder: (context, snap) {
        final now = DateTime.now();
        final failed = <String>[];
        final waiting = <String>[];
        final detail = <QueryDocumentSnapshot<Map<String, dynamic>>>[]; // 279차: 눌렀을 때 보여 줄 주문
        for (final d in snap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]) {
          // 279차: 관리자 패드에서 [삭제](숨김)한 주문은 알림에서 뺌 — 예전엔 지운 주문의 실패 알림이 계속 떠 있었음
          if (d.data()['padHiddenAt'] != null) continue;
          final t = (d.data()['tossPos'] as Map?) ?? const {};
          final room = '${d.data()['room'] ?? ''}'.replaceAll('#', '');
          final label = room.isEmpty ? '?' : '$room번';
          if (t['state'] == 'failed') {
            final at = _at(t['failedAt']);
            if (at != null && now.difference(at) < _recent) {
              failed.add('${d.id}|$label');
              detail.add(d);
            }
          } else {
            final at = _at(t['queuedAt']);
            if (at != null && now.difference(at) >= _waitLimit && now.difference(at) < _recent) {
              waiting.add('${d.id}|$label');
              detail.add(d);
            }
          }
        }
        final all = [...failed, ...waiting];
        final fresh = all.where((k) => !_alerted.contains(k)).toList();
        if (fresh.isNotEmpty) {
          _alerted.addAll(fresh);
          AlertSounds.instance.play(AlertSoundKind.posFail, _player); // 312차
        }
        if (all.isEmpty) return const SizedBox.shrink();
        final rooms = {for (final k in all) k.split('|').last}.join(', ');
        return GestureDetector( // 279차: 누르면 주문마다 왜 못 넘어갔는지
          onTap: () => _showWhy(context, detail),
          child: Container(
          width: double.infinity,
          margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFFFFF3E0),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFFE67E22), width: 1.5),
          ),
          child: Row(children: [
            const Icon(Icons.point_of_sale, color: Color(0xFFE67E22)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '포스로 넘어가지 못한 주문 ${all.length}건 ($rooms 방)'
                '${failed.isNotEmpty ? ' · 실패 ${failed.length}건' : ''}'
                '${waiting.isNotEmpty ? ' · 2분 넘게 대기 ${waiting.length}건' : ''}\n'
                '눌러서 이유 보기 · 주문 카드의 \'포스 실패 · 다시\'를 누르거나 포스에 직접 입력해 주세요.',
                style: const TextStyle(color: Color(0xFF8A4A0F), fontWeight: FontWeight.w600, height: 1.35),
              ),
            ),
            const Icon(Icons.chevron_right, color: Color(0xFFE67E22)),
          ]),
        ),
        );
      },
    );
  }

  // 279차: 실패·대기 주문마다 이유 (서버가 적어 둔 tossPos.error를 그대로 + 무엇을 하면 되는지)
  static String _hint(String err, bool failed, [String code = '']) {
    if (failed && code == 'POS_UNKNOWN') return '포스가 주문을 넣다가 응답이 끊겨서 들어갔는지 알 수 없어요. 포스 테이블에 이 주문이 있는지 먼저 보고, 없을 때만 \'다시\'를 누르세요(두 번 들어가지 않게).';
    if (failed && code == 'POS_REJECTED') return '포스가 주문을 받지 않았어요(상품·옵션·품절 문제가 흔해요). 아래 이유를 보고 고친 뒤 \'다시\'를 누르거나 포스에 직접 입력해 주세요.';
    if (failed && (code == 'NO_TABLE' || code == 'NO_TABLE_API')) return '이 방에 맞는 포스 테이블을 찾지 못했어요. 포스 테이블 이름(방 번호)을 확인해 주세요.';
    if (!failed) return '포스가 아직 주문을 가져가지 않았어요. 포스가 켜져 있는지, 인터넷이 되는지 확인해 주세요. 포스를 다시 시작하면 보통 바로 넘어가요.';
    final e = err.toLowerCase();
    if (e.contains('연결 안 된') || e.contains('연결하지 않')) return '이 메뉴가 포스 상품과 연결돼 있지 않아요. 관리자 웹 [토스 POS 연동]에서 메뉴를 연결하거나 \'고도리 기타\' 상품을 골라 두세요.';
    if (e.contains('품절')) return '포스에서 품절로 돼 있는 상품·옵션이에요. 포스에서 품절을 풀고 \'다시\'를 누르세요.';
    if (e.contains('테이블')) return '이 방에 맞는 포스 테이블을 찾지 못했어요. 포스 테이블 이름(방 번호)을 확인해 주세요.';
    if (e.contains('옵션')) return '옵션이 포스와 맞지 않아요. 관리자 웹 [토스 POS 연동] 메뉴 연결에서 옵션을 연결해 주세요.';
    if (e.contains('시간') || e.contains('응답') || e.contains('timeout')) return '포스가 제때 답하지 않았어요. 포스 화면에 주문이 들어갔는지 먼저 확인하고, 없으면 \'다시\'를 누르세요.';
    return '포스 화면에 주문이 들어갔는지 먼저 확인하고, 없으면 주문 카드의 \'포스 실패 · 다시\'를 누르거나 포스에 직접 입력해 주세요.';
  }

  static List<Widget> _whyRows(QueryDocumentSnapshot<Map<String, dynamic>> d) {
    final data = d.data();
    final t = (data['tossPos'] as Map?) ?? const {};
    final isFailed = t['state'] == 'failed';
    final room = '${data['room'] ?? ''}'.replaceAll('#', '');
    final items = (data['items'] as List? ?? const []).join(', ');
    final err = '${t['error'] ?? ''}'.trim();
    final warns = (t['warnings'] as List? ?? const []).map((w) => '$w').where((w) => w.isNotEmpty).toList();
    final at = _at(isFailed ? t['failedAt'] : t['queuedAt']);
    final mins = at == null ? null : DateTime.now().difference(at).inMinutes;
    return [
      Text('${room.isEmpty ? '?' : '$room번 방'} · ${data['time'] ?? ''}  ${isFailed ? '실패' : '대기 중${mins == null ? '' : ' ($mins분)'}'}',
          style: TextStyle(fontWeight: FontWeight.bold, color: isFailed ? Colors.red : const Color(0xFFE67E22))),
      if (items.isNotEmpty) Text(items, style: const TextStyle(color: Colors.black87)),
      if (isFailed) Text('이유: ${err.isEmpty ? '(서버가 이유를 남기지 않았어요)' : err}', style: const TextStyle(color: Colors.black87)),
      for (final w in warns) Text('참고: $w', style: const TextStyle(color: Colors.black54, fontSize: 13)),
      const SizedBox(height: 4),
      Text('→ ${_hint(err, isFailed, '${t['code'] ?? ''}')}', style: const TextStyle(color: Colors.black54, fontSize: 13, height: 1.35)),
      const Divider(height: 20),
    ];
  }

  void _showWhy(BuildContext context, List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('포스로 넘어가지 못한 주문'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final d in docs) ..._whyRows(d),
              ],
            ),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('닫기'))],
      ),
    );
  }
}

import 'package:boardpad/services/sales_view_setting.dart';
import 'package:boardpad/widgets/sales_view_card.dart';
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import 'package:boardpad/models/home_extra.dart' show StoreHours;
import 'package:boardpad/models/order_flow.dart';
import 'package:boardpad/services/home_layout_service.dart';
import 'package:boardpad/services/admin_session.dart';
import 'package:boardpad/services/alert_sound_service.dart' show AlertSoundService, LowBatteryConfig;
import 'package:boardpad/services/app_update_service.dart' show outdatedRooms;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:boardpad/services/order_flow_service.dart';
import 'package:boardpad/services/pad_device_service.dart';
import 'package:boardpad/services/parked_car_service.dart';
import 'package:boardpad/services/room_settings_service.dart';
import 'package:boardpad/services/store_features.dart';
import 'package:boardpad/services/store_info_service.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/widgets/admin_busy_dialog.dart';
import 'package:boardpad/widgets/admin_sidebar.dart';
import 'package:boardpad/widgets/unsaved_guard.dart';
import 'package:boardpad/widgets/store_features_card.dart';
import 'package:boardpad/widgets/companion/companion_tools_card.dart';
import 'package:boardpad/widgets/alert_sounds_card.dart'; // 312차
import 'package:boardpad/widgets/guest_web_card.dart'; // 327차: 손님 폰(QR) 게임 목록
import 'admin_event_manage_screen.dart';
import 'admin_game_manage_screen.dart';
import 'admin_home_layout_screen.dart';
import 'package:boardpad/widgets/room_names_card.dart';
import 'admin_menu_manage_screen.dart';
import 'admin_notice_manage_screen.dart';
import 'admin_toss_pos_screen.dart';

/// 관리자 웹: 매장 설정 (방 개수, 음식 수령 방식, 로그인 아이디·비밀번호)
class AdminStoreSettingsScreen extends StatefulWidget {
  const AdminStoreSettingsScreen({super.key});

  @override
  State<AdminStoreSettingsScreen> createState() => _AdminStoreSettingsScreenState();
}

const _navy = Color(0xFF1E2B3C);

class _AdminStoreSettingsScreenState extends State<AdminStoreSettingsScreen> {
  int? _saved;
  int _count = RoomSettingsService.defaultCount;
  static int? _lastCount; // 302차: 방 개수 마지막 값(탭 옮길 때 빈 화면 방지)
  bool _saving = false;

  // 섹션 바로가기 (110차): 넓은 화면은 오른쪽 '지금 설정' 요약 칸, 좁은 화면은 위쪽 칩.
  // 누르면 그 카드로 스크롤, 스크롤하면 지금 보이는 섹션을 강조.
  final _roomKey = GlobalKey();
  final _roomNamesKey = GlobalKey(); // 224차
  final _flowKey = GlobalKey();
  final _salesKey = GlobalKey(); // 361차: 주문 기록 매출 합계
  final _featuresKey = GlobalKey();
  final _phoneKey = GlobalKey();
  final _hoursKey = GlobalKey(); // 296차: 영업 시간
  final _deviceKey = GlobalKey(); // 142차
  final _companionKey = GlobalKey(); // 189차: 게임 진행 도구
  final _soundsKey = GlobalKey(); // 312차: 알림음
  final _guestWebKey = GlobalKey(); // 327차: 손님 폰(QR)
  final _loginKey = GlobalKey();
  final _viewportKey = GlobalKey();
  final _scroll = ScrollController();
  // 329차: 손님 폰(QR) 카드·요약·칩은 운영자가 켠 매장에서만 (꺼진 매장은 화면에도, 읽기에도 없음)
  bool _guestOn = (StoreFeaturesService.last?.guestWeb ?? false) || (StoreFeaturesService.last?.guestOrder ?? false);
  StreamSubscription<StoreFeatures>? _guestSub;
  List<_Section> get _visibleSections => [for (final s in _sections) if (s.id != 'guestWeb' || _guestOn) s];
  late final Stream<OrderFlow> _flowStream = OrderFlowService.watch();
  late final Stream<StoreFeatures> _featureStream = StoreFeaturesService.watch();
  late final Stream<StoreFeatures> _helpFeatureStream = StoreFeaturesService.watch(); // 도움말 칸용(구독 따로)
  late final Stream<String> _phoneStream = StoreInfoService.watchPhone(); // 120차: 요약 칸용
  late final Stream<Map<String, dynamic>?> _hoursStream = StoreInfoService.watchHours(); // 296차: 요약 칸용
  late final Stream<bool> _deviceStream = PadDeviceService.watchAutoLaunch(); // 142차: 요약 칸용
  late final Stream<StoreFeatures> _parkingFeatureStream = StoreFeaturesService.watch(); // 270차: 주차 칸 수 카드(허용된 매장만)
  late final List<_Section> _sections = [
    _Section('room', _roomKey, Icons.meeting_room_outlined, '방 개수'),
    _Section('roomNames', _roomNamesKey, Icons.badge_outlined, '방 이름'),
    _Section('flow', _flowKey, Icons.room_service_outlined, '음식 수령 방식'),
    _Section('sales', _salesKey, Icons.receipt_long_outlined, '주문 기록 매출 합계'), // 361차
    _Section('features', _featuresKey, Icons.tune, '기능 사용'),
    _Section('phone', _phoneKey, Icons.call_outlined, '매장 전화번호'),
    _Section('hours', _hoursKey, Icons.schedule_outlined, '영업 시간'), // 296차
    _Section('device', _deviceKey, Icons.tablet_mac_outlined, '태블릿 자동 실행'),
    _Section('companion', _companionKey, Icons.theater_comedy_outlined, '게임 진행 도구'),
    _Section('sounds', _soundsKey, Icons.notifications_active_outlined, '알림음'), // 312차
    _Section('guestWeb', _guestWebKey, Icons.qr_code_2_rounded, '손님 폰(QR)'), // 327차
    _Section('login', _loginKey, Icons.lock_outline, '로그인'),
  ];
  String _active = 'room';
  bool _jumping = false;

  Future<void> _jumpTo(_Section s) async {
    final ctx = s.key.currentContext;
    if (ctx == null) return;
    setState(() => _active = s.id);
    _jumping = true;
    await Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
    _jumping = false;
    if (mounted && _active != s.id) setState(() => _active = s.id);
  }

  void _onScroll() {
    if (_jumping || !_scroll.hasClients) return;
    final viewport = _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (viewport == null) return;
    final secs = _visibleSections;
    var next = secs.first.id;
    final pos = _scroll.position;
    if (pos.pixels >= pos.maxScrollExtent - 4 && pos.maxScrollExtent > 0) {
      next = secs.last.id;
    } else {
      for (final s in secs) {
        final box = s.key.currentContext?.findRenderObject() as RenderBox?;
        if (box == null || !box.attached) continue;
        if (box.localToGlobal(Offset.zero, ancestor: viewport).dy <= 120) next = s.id;
      }
    }
    if (next != _active) setState(() => _active = next);
  }

  @override
  void dispose() {
    UnsavedGuard.instance.unregister(this);
    _guestSub?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    // 372차: 저장 안 한 변경이 있으면 다른 탭으로 가기 전에 물어봄 (카드마다 자기 변경을 등록)
    UnsavedGuard.instance.register(this, label: '방 개수', isDirty: () => _saved != null && _count != _saved, save: _save);
    _scroll.addListener(_onScroll);
    _guestSub = StoreFeaturesService.watch().listen((f) {
      final on = f.guestWeb || f.guestOrder;
      if (on != _guestOn && mounted) setState(() => _guestOn = on);
    }, onError: (_) {});
    // 302차: 탭을 옮겼다 돌아올 때 빈 화면 없이 마지막 값으로 바로 그림 (읽기 횟수는 그대로)
    if (_lastCount != null) {
      _saved = _lastCount;
      _count = _lastCount!;
    }
    RoomSettingsService.loadCount().then((n) {
      _lastCount = n;
      if (mounted) {
        setState(() {
          _saved = n;
          _count = n;
        });
      }
    });
  }

  void _navigate(String screen) {
    final targets = <String, Widget>{
      'menu': const AdminMenuManageScreen(),
      'game': const AdminGameManageScreen(),
      'event': const AdminEventManageScreen(),
      'notice': const AdminNoticeManageScreen(),
      'home': const AdminHomeLayoutScreen(),
    };
    final target = targets[screen];
    if (target == null) return;
    Navigator.pushReplacement(
      context,
      PageRouteBuilder(
        pageBuilder: (_, _, _) => target,
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
      ),
    );
  }

  Future<void> _save() async {
    final saved = _saved ?? RoomSettingsService.defaultCount;
    if (_count < saved) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => ToolDialogShell(
          icon: Icons.meeting_room_outlined,
          title: '방 개수를 줄일까요?',
          width: 460,
          children: [
            ToolNotice(
              text: '${_count + 1}번 ~ $saved번 방으로는 패드 로그인이 안 되고, '
                  '이미 그 방으로 로그인해 둔 패드에서는 주문과 직원 호출이 안 돼요.',
              kind: ToolNoticeKind.warn,
            ),
          ],
          actions: [
            ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(ctx, false)),
            ToolDialogButton(label: '줄이기', primary: true, onPressed: () => Navigator.pop(ctx, true)),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() => _saving = true);
    try {
      await RoomSettingsService.saveCount(_count);
      if (!mounted) return;
      setState(() => _saved = _count);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('저장했어요. 패드 로그인 때 1~$_count번 방을 쓸 수 있어요.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('저장하지 못했어요. Firestore 규칙을 확인해 주세요. ($e)')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _stepButton(IconData icon, String tip, VoidCallback? onPressed) {
    return IconButton.filledTonal(
      onPressed: onPressed,
      icon: Icon(icon),
      tooltip: tip,
      iconSize: 28,
      style: IconButton.styleFrom(minimumSize: const Size(56, 56)),
    );
  }

  static const _flowShort = <OrderFlow, String>{
    OrderFlow.serve: '방으로 가져다 드림',
    OrderFlow.pickup: '카운터에서 받아 감',
    OrderFlow.pickupPay: '카운터에서 결제·수령',
  };
  static const _valueStyle = TextStyle(fontWeight: FontWeight.bold, color: _navy);

  _Section _sec(String id) => _sections.firstWhere((s) => s.id == id);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F8),
      body: Row(
        children: [
          AdminSidebar(currentScreen: 'store', onNavigate: _navigate, beforeLeave: () => UnsavedGuard.instance.confirmLeave(context)), // 372차
          Expanded(
            child: _saved == null
                ? const Center(child: CircularProgressIndicator())
                : LayoutBuilder(builder: (context, c) {
                    // 110차: 넓은 화면이면 오른쪽에 '지금 설정' 요약 칸(고정), 좁으면 위쪽 칩
                    final wide = c.maxWidth >= 1100;
                    final page = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          // 299차: 모든 관리자 탭 공통 제목 줄·여백
                          padding: adminPagePadding(context, bottom: false).copyWith(bottom: wide ? 20 : 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const AdminPageHeader(icon: Icons.storefront_rounded, title: '매장 설정'),
                              if (!wide) ...[const SizedBox(height: 16), _chipRow()],
                            ],
                          ),
                        ),
                        Expanded(
                          child: wide
                              ? Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    // 110차: 카드 칸은 남는 폭만큼 늘어남(카드 최대 960), 오른쪽 칸은 360 + 여백
                                    Expanded(child: _cardsScroll(wide)),
                                    SizedBox(
                                      width: 392,
                                      child: SingleChildScrollView(
                                        padding: const EdgeInsets.fromLTRB(0, 0, 32, 32),
                                        child: Column(
                                          children: [_summaryPanel(), const SizedBox(height: 16), _helpPanel()],
                                        ),
                                      ),
                                    ),
                                  ],
                                )
                              : _cardsScroll(wide),
                        ),
                      ],
                    );
                    if (!wide) return page;
                    // 아주 넓은 화면은 전체 최대 1440 안에서 가운데로
                    return Align(
                      alignment: Alignment.topCenter,
                      child: SizedBox(width: c.maxWidth < 1440 ? c.maxWidth : 1440, height: c.maxHeight, child: page),
                    );
                  }),
          ),
        ],
      ),
    );
  }

  Widget _cardsScroll(bool wide) {
    return SingleChildScrollView(
      key: _viewportKey,
      controller: _scroll,
      padding: EdgeInsets.fromLTRB(32, 0, wide ? 24 : 32, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 287차: 토스 연동 점검 — 문제가 있을 때만 보임
          TossHealthCard(
            onOpen: () => AdminTossPosScreen.open(context), // 351차: 사이드바 '토스 POS' 탭으로
            onJump: (kind, menuId) => AdminTossPosScreen.open(context, jumpKind: kind, jumpMenuId: menuId),
          ),
          _roomCard(),
          const SizedBox(height: 24),
          RoomNamesCard(key: _roomNamesKey), // 224차: 방 이름 (10번 룸/방/번, 방마다 자유 이름)
          const SizedBox(height: 24),
          _OrderFlowCard(key: _flowKey),
          const SizedBox(height: 24),
          SalesViewCard(key: _salesKey), // 359차: 주문 기록에 매출 합계 보기 (기본 꺼짐)
          const SizedBox(height: 24),
          StoreFeaturesCard(key: _featuresKey), // 59차: 패드 관리자 대시보드 켜기·끄기, 토스 POS 연동 상태
          const SizedBox(height: 24),
          // 270차: 주차 칸 수 — 운영자가 주차 관리를 허용한 매장만 보임
          StreamBuilder<StoreFeatures>(
            stream: _parkingFeatureStream,
            builder: (context, snap) => (snap.data?.parking ?? false)
                ? const Padding(padding: EdgeInsets.only(bottom: 24), child: _ParkingSpacesCard())
                : const SizedBox.shrink(),
          ),
          _PhoneCard(key: _phoneKey), // 120차: 손님 패드에 보이는 매장 전화번호
          const SizedBox(height: 24),
          _HoursCard(key: _hoursKey), // 292차: 영업 시간 (홈 위젯 · 인기 순위 예약 작업 · 포스 플러그인 확인 간격)
          const SizedBox(height: 24),
          _PadDeviceCard(key: _deviceKey), // 142차: 태블릿이 켜지면 고도리 자동 실행
          const SizedBox(height: 24),
          CompanionToolsCard(key: _companionKey), // 189차: 손님 패드 '게임 진행' 탭에 보일 도구 (자동/항상/숨기기)
          const SizedBox(height: 24),
          AlertSoundsCard(key: _soundsKey), // 312차: 관리자 패드 알림음 3종 파일·크기
          const SizedBox(height: 24),
          if (_guestOn) ...[
            GuestWebCard(key: _guestWebKey), // 327차: 손님 폰(QR) — 329차: 운영자가 켠 매장만
            const SizedBox(height: 24),
          ],
          _LoginCard(key: _loginKey),
        ],
      ),
    );
  }

  Widget _roomCard() {
    final dirty = _saved != null && _count != _saved;
    return Container(
      key: _roomKey,
      width: double.infinity, // 110차: 다른 카드와 같은 폭으로
      constraints: const BoxConstraints(maxWidth: 960),
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('방 개수', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          const Text(
            '패드 로그인 때 입력할 수 있는 방 번호(1번부터, 관리자는 0)예요. '
            '주문과 직원 호출도 이 번호까지만 받아요.',
            style: TextStyle(color: Colors.black54),
          ),
          const SizedBox(height: 20),
          // 110차: 숫자 조절과 저장 버튼을 한 줄에 (좁은 화면이면 다음 줄로)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 12,
            children: [
              _stepButton(Icons.remove, '하나 줄이기',
                  _count > RoomSettingsService.minCount ? () => setState(() => _count--) : null),
              SizedBox(
                width: MediaQuery.sizeOf(context).width < 700 ? 88 : 120,
                child: Text('$_count개',
                    textAlign: TextAlign.center, style: const TextStyle(fontSize: 36, fontWeight: FontWeight.bold)),
              ),
              _stepButton(Icons.add, '하나 늘리기',
                  _count < RoomSettingsService.maxCount ? () => setState(() => _count++) : null),
              const SizedBox(width: 16),
              Text('(최대 ${RoomSettingsService.maxCount}개)', style: const TextStyle(color: Colors.black45)),
              const SizedBox(width: 28),
              FilledButton.icon(
                onPressed: (!dirty || _saving) ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.save_outlined),
                label: const Text('저장', style: TextStyle(fontWeight: FontWeight.bold)),
                style: FilledButton.styleFrom(backgroundColor: _navy, minimumSize: const Size(110, 48)),
              ),
              if (dirty)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: TextButton(
                    onPressed: () => setState(() => _count = _saved!),
                    child: Text('원래대로 ($_saved개)'),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// 좁은 화면: 제목 아래 섹션 칩 (지금 보이는 섹션은 남색으로 채움)
  Widget _chipRow() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final s in _visibleSections)
          ActionChip(
            avatar: Icon(s.icon, size: 18, color: s.id == _active ? Colors.white : _navy),
            label: Text(s.label,
                style: TextStyle(fontWeight: FontWeight.w600, color: s.id == _active ? Colors.white : Colors.black87)),
            backgroundColor: s.id == _active ? _navy : Colors.white,
            side: BorderSide(color: s.id == _active ? _navy : Colors.black12),
            shape: const StadiumBorder(),
            onPressed: () => _jumpTo(s),
          ),
      ],
    );
  }

  /// 넓은 화면: 오른쪽 '지금 설정' 요약 — 줄을 누르면 그 카드로 이동, 지금 보이는 섹션은 강조
  Widget _summaryPanel() {
    final dirty = _saved != null && _count != _saved;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 20, 14, 14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                Text('지금 설정', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                SizedBox(width: 8),
                Text('누르면 이동', style: TextStyle(fontSize: 12, color: Colors.black45)),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _summaryRow(_sec('room'), '방 개수', Text('$_saved개', style: _valueStyle),
              note: dirty ? '$_count개로 바꾸는 중 · 아직 저장 안 됨' : null),
          // 224차: 방 이름 — 앱 전체가 같이 쓰는 구독(따로 안 읽음)
          RoomNamesBuilder(
            builder: (context, names) {
              final custom = names.names.keys.where((n) => n <= (_saved ?? _count)).length;
              return _summaryRow(_sec('roomNames'), '방 이름',
                  Text('${names.defaultLabel(10)}${custom > 0 ? ' · $custom개 이름' : ''}', style: _valueStyle));
            },
          ),
          StreamBuilder<OrderFlow>(
            stream: _flowStream,
            builder: (context, snap) => _summaryRow(
              _sec('flow'),
              '음식 수령',
              Text(snap.hasData ? (_flowShort[snap.data!] ?? snap.data!.title) : '…', style: _valueStyle),
            ),
          ),
          // 361차: 주문 기록 매출 합계 — 카드가 읽은 값(따로 안 읽음)
          ValueListenableBuilder<bool?>(
            valueListenable: SalesViewSetting.shown,
            builder: (context, v, _) => _summaryRow(
              _sec('sales'),
              '주문 기록 매출 합계',
              v == null ? const Text('…', style: TextStyle(color: Colors.black45)) : _onOff(v, '보임', '건수만'),
              icon: Icons.receipt_long_outlined,
            ),
          ),
          StreamBuilder<StoreFeatures>(
            stream: _featureStream,
            builder: (context, snap) {
              final f = snap.data;
              return Column(
                children: [
                  _summaryRow(_sec('features'), '관리자 대시보드', _onOff(f?.adminDashboard, '켜짐', '꺼짐'),
                      icon: Icons.dashboard_outlined),
                  _summaryRow(_sec('features'), '토스 POS', _onOff(f?.tossPos, '연동 중', '사용 안 함'),
                      icon: Icons.point_of_sale_outlined),
                  // 232차: 매장용 패드(방 0)에 더해진 탭 — 운영자가 허용한 기능이 하나라도 있을 때만
                  if (f != null && (f.tasks || f.stock || f.parking))
                    _summaryRow(
                      _sec('features'),
                      '매장 패드 탭',
                      Text(
                        (f.tasksOn || f.stockOn || f.parkingOn)
                            ? [if (f.tasksOn) '업무', if (f.stockOn) '재고', if (f.parkingOn) '주차'].join('·')
                            : '추가 없음',
                        style: _valueStyle,
                      ),
                      icon: Icons.tablet_mac_outlined,
                    ),
                ],
              );
            },
          ),
          StreamBuilder<String>(
            stream: _phoneStream,
            builder: (context, snap) => _summaryRow(
              _sec('phone'),
              '매장 전화번호',
              Text(!snap.hasData ? '…' : (snap.data!.isEmpty ? '없음' : snap.data!),
                  style: snap.hasData && snap.data!.isEmpty ? const TextStyle(color: Colors.black45) : _valueStyle),
            ),
          ),
          // 296차: 영업 시간 — '13:00 – 02:00 · 월 휴무' / 없음
          StreamBuilder<Map<String, dynamic>?>(
            stream: _hoursStream,
            builder: (context, snap) {
              final h = snap.data == null ? null : StoreHours.fromOptions(snap.data!);
              final has = h?.hasHours ?? false;
              String text;
              if (!snap.hasData && snap.connectionState == ConnectionState.waiting) {
                text = '…';
              } else if (h == null || !h.hasHours) {
                text = '없음';
              } else {
                text = [
                  h.rangeText,
                  if (h.closedDays.isNotEmpty) '${h.closedDays.map((d) => StoreHours.dayShort[d - 1]).join('·')} 휴무',
                ].join(' · ');
              }
              return _summaryRow(_sec('hours'), '영업 시간',
                  Text(text, style: has ? _valueStyle : const TextStyle(color: Colors.black45)));
            },
          ),
          StreamBuilder<bool>(
            stream: _deviceStream,
            builder: (context, snap) =>
                _summaryRow(_sec('device'), '태블릿 자동 실행', _onOff(snap.data, '켜짐', '꺼짐')),
          ),
          // 218차: 태블릿 앱 버전 · 게임 진행 도구 (카드가 읽은 값 — 요약 칸이 따로 읽지 않음)
          ValueListenableBuilder<({int total, int old, int low})?>(
            valueListenable: _tabletSummary,
            builder: (context, v, _) => _summaryRow(
              _sec('device'),
              '태블릿 앱 버전·배터리',
              v == null
                  ? const Text('…', style: TextStyle(color: Colors.black45))
                  : v.total == 0
                      ? const Text('알려 온 태블릿 없음', style: TextStyle(color: Colors.black45))
                      : (v.old == 0 && v.low == 0)
                          ? Text('${v.total}대 모두 최신', style: _valueStyle)
                          : Text(
                              [if (v.old > 0) '${v.old}대 예전 버전', if (v.low > 0) '${v.low}대 배터리 부족'].join(' · '),
                              style: TextStyle(fontWeight: FontWeight.bold, color: Colors.red.shade700)),
              icon: Icons.system_update_outlined,
            ),
          ),
          ValueListenableBuilder<String?>(
            valueListenable: CompanionToolsCard.summary,
            builder: (context, v, _) => _summaryRow(
              _sec('companion'),
              '게임 진행 도구',
              Text(v ?? '…', style: v == null ? const TextStyle(color: Colors.black45) : _valueStyle),
            ),
          ),
          // 312차: 알림음 — 카드가 읽은 값(따로 안 읽음)
          ValueListenableBuilder<String?>(
            valueListenable: AlertSoundsCard.summary,
            builder: (context, v, _) => _summaryRow(
              _sec('sounds'),
              '알림음',
              Text(v ?? '…', style: v == null || v == '모두 기본음' ? const TextStyle(color: Colors.black45) : _valueStyle),
            ),
          ),
          // 327차: 손님 폰(QR) — 카드가 읽은 값(따로 안 읽음). 329차: 운영자가 켠 매장만
          if (_guestOn)
          ValueListenableBuilder<String?>(
            valueListenable: GuestWebCard.summary,
            builder: (context, v, _) => _summaryRow(
              _sec('guestWeb'),
              '손님 폰(QR)',
              Text(v ?? '…', style: v == null || v == '꺼짐' ? const TextStyle(color: Colors.black45) : _valueStyle),
              icon: Icons.qr_code_2_rounded,
            ),
          ),
          _summaryRow(_sec('login'), '매장 아이디', Text(StoreScope.isSet ? StoreScope.id : '-', style: _valueStyle)),
        ],
      ),
    );
  }

  /// 넓은 화면: 요약 칸 아래 '패드 로그인 방법' + 바로가기 (110차)
  Widget _helpPanel() {
    final store = StoreScope.isSet ? StoreScope.id : '-';
    Widget step(String n, String title, String detail) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: _navy.withValues(alpha: 0.08), shape: BoxShape.circle),
                child: Text(n, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: _navy)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(detail, style: const TextStyle(fontSize: 13, color: Colors.black54, height: 1.4)),
                  ],
                ),
              ),
            ],
          ),
        );
    Widget link(IconData icon, String label, VoidCallback onTap) => Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
              child: Row(
                children: [
                  Icon(icon, size: 18, color: Colors.black45),
                  const SizedBox(width: 10),
                  Expanded(child: Text(label)),
                  const Icon(Icons.chevron_right, size: 18, color: Colors.black38),
                ],
              ),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 20, 14, 10),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
      child: StreamBuilder<StoreFeatures>(
        stream: _helpFeatureStream,
        builder: (context, snap) {
          final f = snap.data;
          final dashboardOn = f?.adminDashboard ?? true;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 10),
                child: Text('패드 로그인 방법', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Column(
                  children: [
                    step('1', '매장 아이디', store),
                    step('2', '패드 비밀번호', '직원들과 같이 쓰는 비밀번호예요. \'로그인\' 카드에서 바꿀 수 있어요.'),
                    step(
                      '3',
                      '방 번호',
                      dashboardOn
                          ? '손님 패드는 1~$_saved번, 매장 관리자 대시보드는 0번 + 관리자 PIN'
                          : '손님 패드는 1~$_saved번 (관리자 대시보드는 꺼져 있어요)',
                    ),
                  ],
                ),
              ),
              const Divider(height: 16),
              const Padding(
                padding: EdgeInsets.fromLTRB(10, 6, 10, 4),
                child: Text('바로가기', style: TextStyle(fontSize: 13, color: Colors.black54)),
              ),
              link(Icons.restaurant_menu, '음식 메뉴 관리', () => _navigate('menu')),
              if (f?.qrOnly != true) link(Icons.dashboard_customize_outlined, '홈 화면 꾸미기', () => _navigate('home')),
              if (f?.tossPos == true)
                link(Icons.point_of_sale_outlined, '토스 POS', () => AdminTossPosScreen.open(context)), // 351차: 사이드바 탭
            ],
          );
        },
      ),
    );
  }

  Widget _onOff(bool? on, String yes, String no) {
    if (on == null) return const Text('…', style: TextStyle(color: Colors.black45));
    return Text(on ? yes : no,
        style: TextStyle(fontWeight: FontWeight.bold, color: on ? _navy : Colors.black45));
  }

  Widget _summaryRow(_Section s, String label, Widget value, {IconData? icon, String? note}) {
    final active = s.id == _active;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: active ? _navy.withValues(alpha: 0.07) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => _jumpTo(s),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon ?? s.icon, size: 18, color: active ? _navy : Colors.black45),
                    const SizedBox(width: 10),
                    // 440차: 이름은 줄바꿈 없이(한 글자씩 세로로 갈라지지 않게), 값은 남은 폭 안에서 오른쪽 정렬·최대 2줄·넘치면 …
                    Text(label,
                        softWrap: false,
                        style: TextStyle(
                            color: active ? _navy : Colors.black87,
                            fontWeight: active ? FontWeight.w600 : FontWeight.normal)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: DefaultTextStyle.merge(
                          textAlign: TextAlign.right,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          child: value,
                        ),
                      ),
                    ),
                  ],
                ),
                if (note != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 28, top: 4),
                    child: Text(note, style: const TextStyle(fontSize: 12, color: Colors.deepOrange)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 음식 수령 방식 카드 (58차) — 누르면 바로 저장. settings/orderFlow
/// 이미 들어온 주문은 주문할 때의 방식대로 처리되고, 바꾼 뒤 새로 들어오는 주문부터 새 방식.
class _OrderFlowCard extends StatefulWidget {
  const _OrderFlowCard({super.key});

  @override
  State<_OrderFlowCard> createState() => _OrderFlowCardState();
}

class _OrderFlowCardState extends State<_OrderFlowCard> {
  late final Stream<OrderFlow> _stream = OrderFlowService.watch();
  bool _saving = false;

  Future<void> _select(OrderFlow flow, OrderFlow current) async {
    if (flow == current || _saving) return;
    setState(() => _saving = true);
    try {
      await OrderFlowService.save(flow);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('저장했어요. 지금부터 들어오는 주문은 \'${flow.title}\' 방식이에요.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('저장하지 못했어요. Firestore 규칙(배포.bat 5번)을 확인해 주세요. ($e)')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _option(OrderFlow flow, OrderFlow current) {
    final selected = flow == current;
    final icon = switch (flow) {
      OrderFlow.serve => Icons.room_service_outlined,
      OrderFlow.pickup => Icons.storefront_outlined,
      OrderFlow.pickupPay => Icons.payments_outlined,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: selected ? _navy.withValues(alpha: 0.06) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: selected ? _navy : Colors.black12, width: selected ? 2 : 1),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: _saving ? null : () => _select(flow, current),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                    color: selected ? _navy : Colors.black38),
                const SizedBox(width: 12),
                Icon(icon, color: selected ? _navy : Colors.black54),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(flow.title,
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: selected ? _navy : Colors.black87)),
                      const SizedBox(height: 4),
                      Text(flow.description, style: const TextStyle(color: Colors.black54, height: 1.45)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 960),
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
      child: StreamBuilder<OrderFlow>(
        stream: _stream,
        builder: (context, snap) {
          final current = snap.data ?? OrderFlow.fallback;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text('음식 수령 방식', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                  const SizedBox(width: 12),
                  if (_saving) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                '음식이 준비됐을 때 손님에게 어떻게 전달하는지 골라 주세요. 누르면 바로 저장돼요.\n'
                '이미 들어온 주문은 주문할 때의 방식 그대로 처리돼요.',
                style: TextStyle(color: Colors.black54, height: 1.5),
              ),
              const SizedBox(height: 20),
              for (final f in OrderFlow.values) _option(f, current),
            ],
          );
        },
      ),
    );
  }
}

/// 태블릿 자동 실행 카드 (142차) — 스위치를 누르면 바로 저장. settings/padDevice.autoLaunch
/// 안드로이드 앱(APK)으로 쓰는 패드만 — 패드가 켜져 있을 때 값을 받아 태블릿에 저장(PadDeviceSync)하고,
/// 태블릿이 켜질 때 그 값을 보고 고도리를 띄움(BootReceiver.kt). 끄고 켜는 시간은 태블릿 자체 '예약 전원 켜기/끄기'.
class _PadDeviceCard extends StatefulWidget {
  const _PadDeviceCard({super.key});

  @override
  State<_PadDeviceCard> createState() => _PadDeviceCardState();
}

class _PadDeviceCardState extends State<_PadDeviceCard> {
  late final Stream<bool> _stream = PadDeviceService.watchAutoLaunch();
  bool _saving = false;

  Future<void> _set(bool on) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await PadDeviceService.saveAutoLaunch(on);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(on
            ? '켰어요. 켜져 있는 패드부터 바로 적용돼요. 태블릿마다 아래 설정을 한 번 해 주세요.'
            : '껐어요. 태블릿이 켜져도 고도리가 자동으로 뜨지 않아요.'),
      ));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('저장하지 못했어요. Firestore 규칙(배포.bat 5번)을 확인해 주세요. ($e)')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget step(String n, String text) => Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 22, child: Text(n, style: const TextStyle(fontWeight: FontWeight.bold, color: _navy))),
              Expanded(child: Text(text, style: const TextStyle(color: Colors.black54, height: 1.45))),
            ],
          ),
        );
    return Container(
      constraints: const BoxConstraints(maxWidth: 960),
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
      child: StreamBuilder<bool>(
        stream: _stream,
        builder: (context, snap) {
          final on = snap.data;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text('태블릿 자동 실행', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                  const SizedBox(width: 12),
                  if (_saving || on == null)
                    const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(color: _navy.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
                    child: const Icon(Icons.tablet_mac_outlined, color: _navy),
                  ),
                  const SizedBox(width: 16),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('태블릿이 켜지면 고도리 자동 실행', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                        SizedBox(height: 4),
                        Text(
                          '오픈 때 태블릿을 켜면(예약 전원 켜기 포함) 고도리가 바로 떠요. 고도리 안드로이드 앱으로 쓰는 태블릿에만 해당돼요.\n'
                          '켜 두면 태블릿에서 고도리를 기본 홈 앱으로도 고를 수 있어요.',
                          style: TextStyle(color: Colors.black54, height: 1.45),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Switch(
                    value: on ?? false,
                    activeTrackColor: _navy,
                    onChanged: (on == null || _saving) ? null : _set,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: const Color(0xFFF5F6F8), borderRadius: BorderRadius.circular(12)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('태블릿마다 한 번만', style: TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 8),
                    step('1', '태블릿 설정의 \'예약 전원 켜기/끄기\'에 마감·오픈 시각을 넣어 주세요. (메뉴가 없는 기종은 직원이 전원만 켜면 돼요)'),
                    step('2', '설정 > 앱 > 고도리 > \'다른 앱 위에 표시\'를 허용하거나, 고도리를 기본 홈 앱으로 골라 주세요.'),
                    step('3', '화면 잠금은 \'없음\'으로 해 주세요. 잠금 화면이 있으면 고도리가 그 뒤에 떠요.'),
                    step('4', '바꾼 값은 켜져 있는 패드에 바로 저장돼요. 꺼져 있던 패드는 다음에 켜서 로그인돼 있을 때 저장돼요.'),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              const _PadTabletVersions(), // 158차
            ],
          );
        },
      ),
    );
  }
}

/// 158차: 태블릿(방)마다 깔린 고도리 앱 버전 — stores/{매장}/padTablets/{방} (패드 앱이 켜질 때 알림, pad_device_sync.dart)
/// 가장 새 버전보다 낮은 방은 빨갛게 → 그 태블릿에서 로고 빠르게 10번 → PIN → [새 버전 설치]
class _PadTabletVersions extends StatefulWidget {
  const _PadTabletVersions();

  @override
  State<_PadTabletVersions> createState() => _PadTabletVersionsState();
}

/// 218차: '지금 설정' 요약용 태블릿 버전 (전체·예전 버전 수) — _PadTabletVersions가 읽은 값을 같이 씀
final ValueNotifier<({int total, int old, int low})?> _tabletSummary = ValueNotifier(null);

class _PadTabletVersionsState extends State<_PadTabletVersions> {
  // 320차: 배터리를 패드가 올려 주므로 한 번 읽고 끝내지 않고 구독함 — 패드가 바뀔 때만 문서 1개씩 읽힘
  //   (방 11개 처음 11회 + 배터리·버전이 바뀔 때마다 1회, 이 화면을 열어 둔 동안만)
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _stream = StoreScope.col('padTablets').snapshots();
  LowBatteryConfig _low = const LowBatteryConfig(); // 배터리 빨간 표시 기준(알림 설정의 %, 같은 문서라 읽기 추가 없음)
  StreamSubscription? _lowSub;

  @override
  void initState() {
    super.initState();
    _lowSub = AlertSoundService.watchAll().listen((a) {
      if (mounted) setState(() => _low = a.lowBattery);
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _lowSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _stream,
      builder: (context, snap) {
        final rows = <({int room, int code, String name, DateTime? at, int? battery, bool charging})>[];
        for (final d in snap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]) {
          final room = int.tryParse(d.id);
          final code = d.data()['versionCode'];
          if (room == null || code is! int) continue;
          final at = d.data()['updatedAt'];
          final b = d.data()['battery'];
          rows.add((
            room: room,
            code: code,
            name: (d.data()['versionName'] as String?) ?? '',
            at: at is Timestamp ? at.toDate() : null,
            battery: b is int ? b : null,
            charging: d.data()['charging'] == true,
          ));
        }
        rows.sort((a, b) => a.room.compareTo(b.room));
        final old = outdatedRooms({for (final r in rows) r.room: r.code}).toSet();
        // 배터리 부족: 충전 중이 아니고 기준 % 이하, 3시간 안에 신호가 온 패드 (알림 설정을 안 켰어도 기본 20%로 빨갛게)
        final limit = _low.percent;
        final now = DateTime.now();
        bool isLow(({int room, int code, String name, DateTime? at, int? battery, bool charging}) r) =>
            r.battery != null &&
            !r.charging &&
            r.battery! <= limit &&
            r.at != null &&
            now.difference(r.at!) < const Duration(hours: 3);
        final lowRooms = {for (final r in rows) if (isLow(r)) r.room};
        if (snap.hasData && !snap.hasError) {
          final s = (total: rows.length, old: old.length, low: lowRooms.length);
          if (_tabletSummary.value != s) {
            WidgetsBinding.instance.addPostFrameCallback((_) => _tabletSummary.value = s); // 그리는 중에 바꾸지 않게
          }
        }
        String when(DateTime? t) {
          if (t == null) return '';
          final m = now.difference(t).inMinutes;
          final ago = m < 1 ? '방금' : m < 60 ? '$m분 전' : m < 24 * 60 ? '${m ~/ 60}시간 전' : '${t.month}/${t.day}';
          return ' · $ago 신호';
        }
        String bat(({int room, int code, String name, DateTime? at, int? battery, bool charging}) r) =>
            r.battery == null ? '' : '  🔋${r.battery}%${r.charging ? ' ⚡충전 중' : ''}';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('태블릿 앱 버전 · 배터리', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            if (snap.hasError)
              Text('읽지 못했어요. Firestore 규칙(배포.bat 5번)을 확인해 주세요.',
                  style: TextStyle(color: Colors.red.shade700))
            else if (!snap.hasData)
              const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
            else if (rows.isEmpty)
              const Text('아직 알려 온 태블릿이 없어요. 고도리 앱(APK)으로 로그인한 태블릿이 여기에 나와요.',
                  style: TextStyle(color: Colors.black54))
            else ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final r in rows)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: (old.contains(r.room) || lowRooms.contains(r.room)) ? const Color(0xFFFDECEC) : const Color(0xFFF5F6F8),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '${r.room == 0 ? '주문용 패드' : '${r.room}번 방'}  ${r.name}+${r.code}${bat(r)}${when(r.at)}',
                        style: TextStyle(
                          color: (old.contains(r.room) || lowRooms.contains(r.room)) ? Colors.red.shade800 : Colors.black87,
                          fontWeight: (old.contains(r.room) || lowRooms.contains(r.room)) ? FontWeight.w600 : FontWeight.normal,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                [
                  old.isEmpty
                      ? '모든 태블릿이 같은 버전이에요.'
                      : '빨간 방은 예전 버전이에요. 그 태블릿에서 로고를 빠르게 10번 누르고 PIN을 넣은 뒤 [새 버전 설치]를 눌러 주세요.',
                  if (lowRooms.isNotEmpty) '배터리가 $limit% 이하인 패드가 있어요(충전 중 아님). 충전해 주세요.',
                  '배터리는 몇 분마다·바뀔 때만 올라오는 값이라 실시간보다 몇 분 늦을 수 있어요. 배터리가 안 보이면 그 태블릿이 새 앱 버전이 아닌 거예요.',
                ].join('\n'),
                style: const TextStyle(color: Colors.black54, height: 1.45),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// 로그인 아이디·비밀번호 카드 (비밀번호 확인·저장은 서버 /api/store/passwords — 앱은 지금 값을 읽을 수 없음)
class _LoginCard extends StatefulWidget {
  const _LoginCard({super.key});

  @override
  State<_LoginCard> createState() => _LoginCardState();
}

class _LoginCardState extends State<_LoginCard> {
  final _pad = TextEditingController();
  final _pin = TextEditingController();
  final _web = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _pad.dispose();
    _pin.dispose();
    _web.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final pad = _pad.text.trim();
    final pin = _pin.text.trim();
    final web = _web.text.trim();
    if (pad.isEmpty && pin.isEmpty && web.isEmpty) {
      setState(() => _error = '바꿀 비밀번호를 하나 이상 입력해 주세요.');
      return;
    }
    // 120차: 패드 비밀번호·PIN을 바꾸면 로그인해 둔 패드가 로그아웃됨 → 먼저 확인 (일은 창 안에서 — showBusyConfirm)
    if (pad.isNotEmpty || pin.isNotEmpty) {
      setState(() => _error = null);
      final who = pad.isNotEmpty ? '로그인해 둔 손님 패드와 관리자 패드(방 0)가 모두' : '로그인해 둔 관리자 패드(방 0)가';
      List<String> changed = const [];
      final ok = await showBusyConfirm(
        context,
        title: '비밀번호를 바꿀까요?',
        message: '$who 바로 로그아웃돼요.\n패드마다 새 비밀번호로 다시 로그인해 주세요. (꺼져 있던 패드는 다음에 켤 때)',
        confirmLabel: '바꾸고 로그아웃',
        danger: true,
        errorText: '바꾸지 못했어요',
        action: () async {
          try {
            changed = await AdminSession.changePasswords(
              padPassword: pad.isEmpty ? null : pad,
              pin: pin.isEmpty ? null : pin,
              webPassword: web.isEmpty ? null : web,
            );
          } on AdminLoginException catch (e) {
            throw Exception(e.message);
          }
        },
      );
      if (!ok || !mounted) return;
      _done(changed);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final changed = await AdminSession.changePasswords(
        padPassword: pad.isEmpty ? null : pad,
        pin: pin.isEmpty ? null : pin,
        webPassword: web.isEmpty ? null : web,
      );
      if (!mounted) return;
      _done(changed);
    } on AdminLoginException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _done(List<String> changed) {
    _pad.clear();
    _pin.clear();
    _web.clear();
    const names = {'padPassword': '패드 비밀번호', 'pin': '관리자 PIN', 'webPassword': '관리자 웹 비밀번호'};
    final kicked = changed.contains('padPassword')
        ? ' 로그인해 둔 패드는 로그아웃돼요.'
        : changed.contains('pin')
            ? ' 관리자 패드(방 0)는 로그아웃돼요.'
            : '';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${changed.map((c) => names[c] ?? c).join(', ')}을(를) 바꿨어요.$kicked')),
    );
  }

  Widget _field(TextEditingController c, String label, String help, {bool digits = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: TextField(
        controller: c,
        enabled: !_saving,
        obscureText: true,
        keyboardType: digits ? TextInputType.number : TextInputType.visiblePassword,
        decoration: InputDecoration(
          labelText: label,
          helperText: help,
          helperMaxLines: 2,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 960),
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('로그인', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          const Text(
            '패드는 매장 아이디 + 패드 비밀번호 + 방 번호로 로그인해요. 방 번호 0은 관리자 대시보드(PIN을 한 번 더 물음).\n'
            '패드 비밀번호를 바꾸면 로그인해 둔 손님 패드·관리자 패드가 모두 로그아웃돼요(새 비밀번호로 다시 로그인). '
            '관리자 PIN을 바꾸면 관리자 패드(방 0)만, 관리자 웹 비밀번호는 패드와 상관없어요.',
            style: TextStyle(color: Colors.black54, height: 1.5),
          ),
          const SizedBox(height: 20),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('매장 아이디', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(width: 16),
              SelectableText(StoreScope.isSet ? StoreScope.id : '-',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: _navy)),
            ],
          ),
          const SizedBox(height: 20),
          const Text('비밀번호 바꾸기 (바꿀 것만 입력)', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          _field(_pad, '새 패드 비밀번호', '손님 패드 로그인용, 4자 이상. 직원들과 같이 쓰는 비밀번호예요.'),
          _field(_pin, '새 관리자 PIN', '방 번호 0으로 로그인할 때 묻는 숫자 4~10자리. 사장님만 알고 있게.', digits: true),
          _field(_web, '새 관리자 웹 비밀번호', '이 관리자 웹 로그인용, 6자 이상. 비워 두면 지금 값 그대로.'),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(_error!, style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.w600)),
            ),
          FilledButton.icon(
            onPressed: _saving ? null : _save,
            icon: _saving
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.key_outlined),
            label: const Text('비밀번호 바꾸기', style: TextStyle(fontWeight: FontWeight.bold)),
            style: FilledButton.styleFrom(backgroundColor: _navy, minimumSize: const Size(160, 48)),
          ),
        ],
      ),
    );
  }
}

/// 매장 전화번호 카드 (120차) — settings/storeInfo.phoneNumber. 손님 패드 위쪽 바·사이드바 '매장 전화번호'에 보임
/// (패드는 10분마다 다시 읽음 — store_info_service.dart)
class _PhoneCard extends StatefulWidget {
  const _PhoneCard({super.key});

  @override
  State<_PhoneCard> createState() => _PhoneCardState();
}

class _PhoneCardState extends State<_PhoneCard> {
  final _c = TextEditingController();
  late final Stream<String> _stream = StoreInfoService.watchPhone();
  StreamSubscription<String>? _sub;
  String? _saved; // 저장된 값 (처음 읽기 전엔 null)
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _sub = _stream.listen((v) {
      if (!mounted) return;
      final first = _saved == null;
      final untouched = _saved != null && _c.text.trim() == _saved;
      setState(() => _saved = v);
      if (first || untouched) _c.text = v;
    }, onError: (_) {
      if (mounted) setState(() => _saved ??= '');
    });
    _c.addListener(() => setState(() {}));
    UnsavedGuard.instance.register(this, label: '매장 전화번호', isDirty: () => _saved != null && _c.text.trim() != _saved, save: _save); // 372차
  }

  @override
  void dispose() {
    UnsavedGuard.instance.unregister(this);
    _sub?.cancel();
    _c.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final v = _c.text.trim();
    if (!StoreInfoService.phonePattern.hasMatch(v)) {
      setState(() => _error = '숫자·-·+·괄호로 20자까지 입력해 주세요. (예: 02-123-4567)');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await StoreInfoService.savePhone(v);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(v.isEmpty ? '전화번호를 지웠어요. 손님 패드에 안 보여요.' : '저장했어요. 손님 패드에는 10분 안에 바뀌어요.')),
      );
    } catch (e) {
      if (mounted) setState(() => _error = '저장하지 못했어요. Firestore 규칙(배포.bat 5번)을 확인해 주세요. ($e)');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dirty = _saved != null && _c.text.trim() != _saved;
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxWidth: 960),
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('매장 전화번호', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          const Text(
            '손님 패드 위쪽 바와 사이드바(\'매장 전화번호\' 칸)에 보여요. 비워 두면 안 보여요.',
            style: TextStyle(color: Colors.black54),
          ),
          const SizedBox(height: 20),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 12,
            children: [
              SizedBox(
                width: 260,
                child: TextField(
                  controller: _c,
                  readOnly: _saving || _saved == null,
                  keyboardType: TextInputType.phone,
                  maxLength: 20,
                  decoration: InputDecoration(
                    labelText: '전화번호',
                    hintText: '예: 02-123-4567',
                    counterText: '',
                    prefixIcon: const Icon(Icons.call_outlined),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onSubmitted: (_) => (dirty && !_saving) ? _save() : null,
                ),
              ),
              FilledButton.icon(
                onPressed: (!dirty || _saving) ? null : _save,
                icon: const Icon(Icons.save_outlined),
                label: const Text('저장', style: TextStyle(fontWeight: FontWeight.bold)),
                style: FilledButton.styleFrom(
                  backgroundColor: _navy,
                  disabledBackgroundColor: _saving ? _navy.withValues(alpha: 0.45) : null,
                  disabledForegroundColor: _saving ? Colors.white : null,
                  minimumSize: const Size(110, 48),
                ),
              ),
              if (dirty && !_saving)
                TextButton(
                  onPressed: () => _c.text = _saved!,
                  child: Text(_saved!.isEmpty ? '원래대로 (없음)' : '원래대로 ($_saved)'),
                ),
            ],
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.w600)),
            ),
        ],
      ),
    );
  }
}

/// 270차 주차 칸 수 카드 — settings/parking.spaces (0 = 정하지 않음).
/// 주차 관리 화면·매장용 패드 [주차] 탭의 '주차 중 n / 칸 수'에 씀
class _ParkingSpacesCard extends StatefulWidget {
  const _ParkingSpacesCard();

  @override
  State<_ParkingSpacesCard> createState() => _ParkingSpacesCardState();
}

class _ParkingSpacesCardState extends State<_ParkingSpacesCard> {
  int? _saved;
  int _value = 0;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    UnsavedGuard.instance.register(this, label: '주차 칸 수', isDirty: () => _saved != null && _value != _saved, save: _save); // 372차
    ParkedCarService.loadSpaces().then((n) {
      if (mounted) {
        setState(() {
          _saved = n;
          _value = n;
        });
      }
    });
  }

  @override
  void dispose() {
    UnsavedGuard.instance.unregister(this);
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await ParkedCarService.saveSpaces(_value);
      if (!mounted) return;
      setState(() => _saved = _value);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(_value == 0 ? '주차 칸 수를 정하지 않음으로 저장했어요.' : '저장했어요. 주차 칸은 $_value칸이에요.'),
      ));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('저장하지 못했어요. Firestore 규칙(배포.bat 5번)을 확인해 주세요. ($e)')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _step(IconData icon, VoidCallback? onPressed) => IconButton.outlined(
        onPressed: _saving || _saved == null ? null : onPressed,
        icon: Icon(icon),
      );

  @override
  Widget build(BuildContext context) {
    final dirty = _saved != null && _value != _saved;
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxWidth: 960),
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('주차 칸 수', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          const Text(
            '우리 매장이 쓸 수 있는 주차 자리 수예요. 주차 관리 화면과 매장용 패드 [주차] 탭에 \'주차 중 2 / 3칸\'처럼 보여요. '
            '0이면 칸 수 없이 대수만 보여요.',
            style: TextStyle(color: Colors.black54),
          ),
          const SizedBox(height: 20),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 12,
            children: [
              _step(Icons.remove_rounded, _value > 0 ? () => setState(() => _value--) : null),
              SizedBox(
                width: 110,
                child: Text(
                  _saved == null ? '…' : (_value == 0 ? '정하지 않음' : '$_value칸'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                ),
              ),
              _step(Icons.add_rounded,
                  _value < ParkedCarService.maxSpaces ? () => setState(() => _value++) : null),
              FilledButton.icon(
                onPressed: (!dirty || _saving) ? null : _save,
                icon: const Icon(Icons.save_outlined),
                label: const Text('저장', style: TextStyle(fontWeight: FontWeight.bold)),
                style: FilledButton.styleFrom(backgroundColor: _navy, minimumSize: const Size(110, 48)),
              ),
              if (dirty && !_saving)
                TextButton(
                  onPressed: () => setState(() => _value = _saved!),
                  child: Text('원래대로 (${_saved == 0 ? '정하지 않음' : '$_saved칸'})'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 매장 설정 섹션 (110차 — 칩·요약 칸에서 이동할 곳)
class _Section {
  const _Section(this.id, this.key, this.icon, this.label);
  final String id;
  final GlobalKey key;
  final IconData icon;
  final String label;
}

/// 영업 시간 카드 (292차) — settings/storeInfo.hours. 홈 '영업시간' 위젯이 보여 주고,
/// 서버가 영업 시간 밖엔 인기 순위 계산을 쉬고(앞뒤 1시간 여유) 포스 플러그인 확인 간격을 늘림(서버 비용).
/// 아직 저장한 적 없으면 예전 홈 위젯 설정에 넣어 둔 값을 불러옴 → [저장]으로 옮김.
class _HoursCard extends StatefulWidget {
  const _HoursCard({super.key});

  @override
  State<_HoursCard> createState() => _HoursCardState();
}

class _HoursCardState extends State<_HoursCard> {
  final _open = TextEditingController();
  final _close = TextEditingController();
  final _last = TextEditingController();
  Set<int> _closed = {};
  StreamSubscription<Map<String, dynamic>?>? _sub;
  bool _loaded = false;
  bool _hasSaved = false; // 매장 설정에 저장된 영업 시간이 있는지
  bool _fromWidget = false; // 홈 위젯 설정에서 불러왔는지
  String _savedKey = '';
  bool _saving = false;
  String? _error;

  String get _key => [_open.text.trim(), _close.text.trim(), _last.text.trim(), (_closed.toList()..sort()).join(',')].join('|');

  @override
  void initState() {
    super.initState();
    for (final c in [_open, _close, _last]) {
      c.addListener(() => setState(() {}));
    }
    UnsavedGuard.instance.register(this, label: '영업 시간', isDirty: () => _loaded && _key != _savedKey, save: _save); // 372차
    _sub = StoreInfoService.watchHours().listen((h) async {
      if (!mounted) return;
      final first = !_loaded;
      final untouched = _loaded && _key == _savedKey;
      if (h != null) {
        // 빈 값 {} = 사장님이 지움(예전 위젯 값을 다시 불러오지 않음)
        if (first || untouched) _fill(h);
        setState(() {
          _hasSaved = StoreHours.fromOptions(h).hasHours;
          _fromWidget = false;
          _savedKey = _keyOf(h);
          _loaded = true;
        });
        return;
      }
      _hasSaved = false;
      _savedKey = '';
      if (first) {
        // 예전엔 홈 '영업시간' 위젯 설정에 있었음 → 처음 한 번 불러와서 보여 줌
        final layout = await HomeLayoutService.load();
        if (!mounted) return;
        final w = [...layout.widgets, ...layout.parked].where((g) => g.type == 'storeHours').toList();
        final o = w.isEmpty ? null : w.first.options;
        if (o != null && StoreHours.fromOptions(o).hasHours) {
          _fill(o);
          _fromWidget = true;
        }
      }
      if (mounted) setState(() => _loaded = true);
    }, onError: (_) {
      if (mounted) setState(() => _loaded = true);
    });
  }

  String _keyOf(Map<String, dynamic> h) {
    final s = StoreHours.fromOptions(h);
    String t(int? m) => m == null ? '' : StoreHours.timeText(m);
    return [t(s.open), t(s.close), t(s.lastOrder), s.closedDays.join(',')].join('|');
  }

  void _fill(Map<String, dynamic> h) {
    final s = StoreHours.fromOptions(h);
    String t(int? m) => m == null ? '' : StoreHours.timeText(m);
    _open.text = t(s.open);
    _close.text = t(s.close);
    _last.text = t(s.lastOrder);
    _closed = s.closedDays.toSet();
  }

  @override
  void dispose() {
    UnsavedGuard.instance.unregister(this);
    _sub?.cancel();
    _open.dispose();
    _close.dispose();
    _last.dispose();
    super.dispose();
  }

  Future<void> _save({bool clear = false}) async {
    Map<String, dynamic>? hours;
    if (!clear) {
      final o = _open.text.trim(), c = _close.text.trim(), l = _last.text.trim();
      final bad = <String>[
        if (StoreHours.parseTime(o) == null) '여는 시각',
        if (StoreHours.parseTime(c) == null) '닫는 시각',
        if (l.isNotEmpty && StoreHours.parseTime(l) == null) '라스트 오더',
      ];
      if (bad.isNotEmpty) {
        setState(() => _error = '${bad.join(', ')}을(를) 12:00처럼 24시간제로 적어 주세요.');
        return;
      }
      String norm(String v) => v.isEmpty ? '' : StoreHours.timeText(StoreHours.parseTime(v)!);
      hours = {'open': norm(o), 'close': norm(c), 'lastOrder': norm(l), 'closedDays': _closed.toList()..sort()};
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await StoreInfoService.saveHours(hours);
      if (!mounted) return;
      if (clear) {
        _open.clear();
        _close.clear();
        _last.clear();
        _closed = {};
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(clear ? '영업 시간을 지웠어요.' : '저장했어요. 손님 패드 홈 \'영업시간\' 위젯에는 10분 안에 바뀌어요.'),
      ));
    } catch (e) {
      if (mounted) setState(() => _error = '저장하지 못했어요. Firestore 규칙(배포.bat 5번)을 확인해 주세요. ($e)');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _timeField(TextEditingController c, String label, String hint, {double width = 150}) => SizedBox(
        width: width, // 361차: 긴 이름('라스트 오더 (선택)')은 더 넓게
        child: TextField(
          controller: c,
          readOnly: _saving || !_loaded,
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final dirty = _loaded && (_key != _savedKey || _fromWidget);
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxWidth: 960),
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('영업 시간', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          const Text(
            '손님 패드 홈 \'영업시간\' 위젯에 보여요. 서버도 이 시간을 써서 영업 시간 밖에는 인기 순위 계산을 쉬고 '
            '포스 플러그인 확인을 줄여요(서버 비용). 비워 두면 예전처럼 하루 종일 동작해요.',
            style: TextStyle(color: Colors.black54, height: 1.4),
          ),
          if (_fromWidget) ...[
            const SizedBox(height: 10),
            const Text(
              '홈 \'영업시간\' 위젯에 넣어 둔 값을 불러왔어요. [저장]을 누르면 매장 설정으로 옮겨져요.',
              style: TextStyle(color: Color(0xFFB26A00), fontWeight: FontWeight.w600),
            ),
          ],
          const SizedBox(height: 20),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _timeField(_open, '여는 시각', '13:00'),
              const Text('~'),
              _timeField(_close, '닫는 시각', '02:00'),
              _timeField(_last, '라스트 오더 (선택)', '01:00', width: 190),
            ],
          ),
          const SizedBox(height: 16),
          const Text('휴무일', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (var d = 1; d <= 7; d++)
              FilterChip(
                label: Text(StoreHours.dayShort[d - 1]),
                selected: _closed.contains(d),
                onSelected: _saving || !_loaded
                    ? null
                    : (v) => setState(() {
                          if (v) {
                            _closed.add(d);
                          } else {
                            _closed.remove(d);
                          }
                        }),
              ),
          ]),
          const SizedBox(height: 10),
          const Text(
            '24시간제 "HH:MM"으로 적어 주세요. 닫는 시각이 여는 시각보다 이르면 다음 날 새벽까지예요(예: 13:00 ~ 02:00). '
            '여는 시각과 닫는 시각이 같으면 24시간이에요. 휴무일은 그날 문을 여는 영업이 쉬는 날이에요.',
            style: TextStyle(fontSize: 12, color: Colors.black54, height: 1.4),
          ),
          const SizedBox(height: 16),
          Wrap(spacing: 12, runSpacing: 8, children: [
            FilledButton.icon(
              onPressed: (!dirty || _saving) ? null : _save,
              icon: const Icon(Icons.save_outlined),
              label: const Text('저장', style: TextStyle(fontWeight: FontWeight.bold)),
              style: FilledButton.styleFrom(backgroundColor: _navy, minimumSize: const Size(110, 48)),
            ),
            if (_hasSaved)
              TextButton(
                onPressed: _saving ? null : () => _save(clear: true),
                child: const Text('영업 시간 지우기'),
              ),
          ]),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(color: Colors.red)),
          ],
        ],
      ),
    );
  }
}

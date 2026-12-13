import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:boardpad/services/room_settings_service.dart';

import 'package:boardpad/models/order_flow.dart';
import 'package:boardpad/models/staff_call_reason.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/store_features.dart';
import 'package:boardpad/services/sales_view_setting.dart';
import 'package:boardpad/widgets/order_csv_dialog.dart';
import 'package:boardpad/services/toss_pos_service.dart';
import 'package:boardpad/services/usage_meter.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_sidebar.dart';

/// 159차: 관리자 웹 '오늘 주문 기록' — 오늘(한국 시간 0시부터) 들어온 주문과 직원 호출을 시간순으로 (읽기 전용)
/// 주문을 받고 상태를 바꾸는 건 지금처럼 매장 관리자 패드에서만 (DEF-017, 91차 결정). 여기는 확인용 기록.
///  - 읽기: 화면을 열 때·[새로 보기]·날짜를 바꿀 때 한 번씩 (실시간 구독 안 함 — 주문 수만큼 읽기)
///  - 275차: 관리자 패드에서 '삭제'한 주문도 기록에 남음('패드에서 지움' 표시) — 패드는 목록에서만 숨김(padHiddenAt).
///    주문 문서를 진짜 지우는 곳은 여기 [기록에서 지우기]뿐 (완료된 주문만, firestore.rules)
///  - 356·357차: 토스 POS 연동 매장은 두 칸 — 왼쪽 패드 주문(지금처럼), 오른쪽 포스 계산서(그날 포스에서 결제·취소된 계산서,
///    직원이 포스에서 넣은 메뉴 포함 — 서버가 토스 Open API에서 읽음). 매출은 오른쪽 '포스 합계'. 두 칸 숫자는 더하지 않음(패드 주문이 계산서에도 들어 있음).
///    오른쪽 칸은 토스 POS 탭 '주문 기록에 포스 계산서 보기'(기본 켜짐)로 끔. 읽기: 화면을 열 때·날짜를 바꿀 때·새로 보기 때
///    서버가 연결 설정 약 2건 + 토스 호출(같은 날 30초 기억). 좁은 화면은 [패드 주문][포스 계산서] 전환
const Color _kPosBlue = Color(0xFF2B6CB0); // 356차: 포스 계산서 색

class AdminOrderLogScreen extends StatefulWidget {
  const AdminOrderLogScreen({super.key});

  @override
  State<AdminOrderLogScreen> createState() => _AdminOrderLogScreenState();
}

class _LogEntry {
  final DateTime at;
  final bool isCall;
  final Map<String, dynamic> data;
  _LogEntry(this.at, this.isCall, this.data);
}

class _AdminOrderLogScreenState extends State<AdminOrderLogScreen> {
  DateTime _day = _koreaToday();
  bool _loading = true;
  String? _error;
  List<_LogEntry> _entries = [];
  bool _showCalls = true;
  // 356·357차: 포스 계산서 칸 (토스 연동 매장만, 토스 POS 탭에서 끄면 서버가 off)
  bool? _posOff; // 357차: 오른쪽 칸 꺼짐 — 처음엔 이 브라우저에 기억한 값(TossPosLogPref), 모르면 null(잠깐 한 칸)
  bool _narrowPos = false; // 좁은 화면에서 '포스 계산서' 쪽을 보는 중
  bool _posLoading = false;
  String? _posError;
  bool _posMore = false;
  List<TossPosOrder> _pos = const [];
  DateTime? _posDay; // 지금 _pos가 어느 날 것인지 (날짜를 넘긴 직후 '0건'이 잠깐 보이지 않게)
  int _posSeq = 0; // 마지막 요청만 반영 (날짜를 빨리 넘겨도 로딩 표시가 멈추지 않게)
  bool get _tossOn => StoreFeaturesService.last?.tossPos == true;
  bool get _posOn => _tossOn && _posOff == false;
  // 359차: 매장 설정 '주문 기록에 매출 합계 보기' (기본 꺼짐 — 끄면 금액 합계 대신 건수만)
  bool _showSales = SalesViewSetting.peek() ?? false;

  static DateTime _koreaToday() {
    final k = DateTime.now().toUtc().add(const Duration(hours: 9));
    return DateTime(k.year, k.month, k.day);
  }

  // 한국 날짜 d의 0시 → UTC 시각
  // 360차: 날짜 옆 요일 — _day는 한국 날짜(0시)라 weekday가 그대로 한국 요일 (1=월 … 7=일)
  static String _dateLabel(DateTime d) => '${d.month}월 ${d.day}일 (${const ['월', '화', '수', '목', '금', '토', '일'][d.weekday - 1]})';

  static DateTime _startUtc(DateTime d) => DateTime.utc(d.year, d.month, d.day).subtract(const Duration(hours: 9));

  void _onRoomNames() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    RoomNamesService.notifier.removeListener(_onRoomNames);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    RoomNamesService.ensure(); // 224차: 방 이름 (읽히면 다시 그림)
    RoomNamesService.notifier.addListener(_onRoomNames);
    // 359차: 매출 합계 보기 — 브라우저 기억으로 바로, 이번 실행에서 처음이면 서버 문서 1개 읽어 맞춤
    if (StoreScope.isSet && !SalesViewSetting.fetched) {
      SalesViewSetting.cached().then((v) {
        if (mounted && v != null && v != _showSales && !SalesViewSetting.fetched) setState(() => _showSales = v); // 서버 답이 먼저 왔으면 무시
      });
      SalesViewSetting.fetch().then((v) {
        if (mounted && v != _showSales) setState(() => _showSales = v);
      });
    }
    // 357차: 오른쪽 칸을 켤지 — 이번 실행에서 알면 바로, 아니면 브라우저 기억(아주 빠름), 처음이면 기본 켜짐. 서버 답이 오면 다시 맞춤
    if (StoreScope.isSet) {
      final store = StoreScope.id;
      _posOff = TossPosLogPref.peek(store);
      if (_posOff == null) {
        TossPosLogPref.load(store).then((v) {
          if (mounted && _posOff == null) setState(() => _posOff = v ?? false);
        });
      }
    }
    // 356차: 바로 이 화면을 새로고침하면 매장 기능(토스 연동 여부)이 아직 없을 수 있음 → 읽히면 다시 그리고 포스 계산서도 읽음
    if (StoreFeaturesService.last == null) {
      StoreFeaturesService.watch().first.then((_) {
        if (!mounted) return;
        setState(() {});
        if (_tossOn && _posDay != _day && !_posLoading) _loadPos();
      }).catchError((_) {});
    }
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final from = Timestamp.fromDate(_startUtc(_day));
      final to = Timestamp.fromDate(_startUtc(_day).add(const Duration(days: 1)));
      // 360차: 주문·직원 호출을 동시에 읽음 (예전엔 주문을 다 받은 뒤에 호출을 읽어서 기록이 늦게 떴음 — 읽는 양은 그대로)
      final both = await Future.wait([
        StoreScope.col('orders')
            .where('timestamp', isGreaterThanOrEqualTo: from)
            .where('timestamp', isLessThan: to)
            .orderBy('timestamp', descending: true)
            .get()
            .metered(),
        StoreScope.col('staff_calls')
            .where('timestamp', isGreaterThanOrEqualTo: from)
            .where('timestamp', isLessThan: to)
            .orderBy('timestamp', descending: true)
            .get()
            .metered(),
      ]);
      final orders = both[0];
      final calls = both[1];
      DateTime at(Map<String, dynamic> d) =>
          (d['timestamp'] is Timestamp) ? (d['timestamp'] as Timestamp).toDate() : DateTime.fromMillisecondsSinceEpoch(0);
      final list = <_LogEntry>[
        for (final d in orders.docs) _LogEntry(at(d.data()), false, {...d.data(), '_id': d.id}),
        for (final d in calls.docs) _LogEntry(at(d.data()), true, {...d.data(), '_id': d.id}),
      ]..sort((a, b) => b.at.compareTo(a.at));
      if (!mounted) return;
      setState(() {
        _entries = list;
        _loading = false;
      });
      // 356·357차: 토스 연동 매장은 포스 계산서도 같은 날짜로 (기능 설정이 먼저 와서 같은 날짜를 이미 읽는 중이면 건너뜀)
      if (_tossOn && !(_posLoading && _posDay == null)) _loadPos();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '기록을 불러오지 못했어요: $e';
      });
      if (_tossOn) _loadPos(); // 356차: 패드 기록이 실패해도 포스 계산서는 따로
    }
  }

  /// 356차: 그날(한국 시간 0시~24시) 포스 계산서를 토스에서 — 날짜를 빨리 넘기면 늦게 온 답은 버림
  Future<void> _loadPos() async {
    final day = _day;
    final seq = ++_posSeq;
    setState(() {
      _posLoading = true;
      _posError = null;
    });
    try {
      // 365차: 날짜는 '포스에 주문이 들어간(입력) 시각' 기준 — 전날 밤에 들어와 0시 넘어 결제된 계산서도 들어온 날로 셈.
      //   토스는 '결제가 마지막으로 바뀐 시각'으로만 거를 수 있어서 이틀치(그날 0시~모레 0시)를 받아 입력 시각이 그날인 것만 남김
      final r = await TossPosService.posOrders(_startUtc(day), _startUtc(day).add(const Duration(days: 2)));
      final dayStart = _startUtc(day), dayEnd = dayStart.add(const Duration(days: 1));
      final mine = [
        for (final o in r.orders)
          if (o.enteredAt != null && !o.enteredAt!.isBefore(dayStart) && o.enteredAt!.isBefore(dayEnd)) o,
      ];
      if (StoreScope.isSet) TossPosLogPref.save(StoreScope.id, r.off); // 357차: 다음에 열 때 바로 맞는 칸
      if (!mounted || seq != _posSeq) return; // 더 나중 요청이 있음 — 그쪽이 로딩을 내림
      setState(() {
        _pos = mine;
        _posDay = day;
        _posOff = r.off; // 357차: 토스 POS 탭에서 꺼 둠 → 오른쪽 칸 숨김
        _posMore = r.more;
        _posLoading = false;
        _posError = r.mode == 'fake' ? '가짜 포스(개발용)로 연결돼 있어서 포스 계산서가 없어요.' : null;
      });
    } catch (e) {
      if (!mounted || seq != _posSeq) return;
      setState(() {
        _pos = const [];
        _posDay = day;
        _posMore = false;
        _posLoading = false;
        _posError = '포스 계산서를 불러오지 못했어요: ${e is TossPosException ? e.message : e}';
      });
    }
  }

  /// 275차: 주문 문서를 진짜 지움 (되돌릴 수 없음 — 물어보고)
  Future<void> _deleteForever(_LogEntry e) async {
    final id = '${e.data['_id'] ?? ''}';
    if (id.isEmpty) return;
    final items = (e.data['items'] as List? ?? const []).map((x) => '$x').join(', ');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => ToolDialogShell(
        icon: Icons.delete_outline_rounded,
        title: '이 주문을 기록에서 지울까요?',
        width: 460,
        children: [
          Text('${_hm(e.at)} ${_roomOf(e.data['room'])} · $items', style: const TextStyle(height: 1.5, fontWeight: FontWeight.w600)),
          const ToolNotice(text: '지우면 되돌릴 수 없어요.', kind: ToolNoticeKind.danger),
        ],
        actions: [
          ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(ctx, false)),
          ToolDialogButton(label: '지우기', primary: true, onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await StoreScope.col('orders').doc(id).delete();
      if (!mounted) return;
      setState(() => _entries.remove(e));
    } catch (err) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('지우지 못했어요: $err')));
    }
  }

  /// 275차: 이날 기록 모두 지우기 — 완료된 주문 + 확인한 직원 호출만 (규칙과 같음). 진행 중 주문·확인 전 호출은 남김.
  ///   지금 화면에 불러온 목록 기준(다시 읽지 않음), 한 번에 400개씩 묶어서 지움
  Future<void> _deleteDay() async {
    bool canDelete(_LogEntry e) =>
        '${e.data['_id'] ?? ''}'.isNotEmpty &&
        (e.isCall ? e.data['isAcknowledged'] == true : '${e.data['status'] ?? ''}' == 'completed');
    final targets = _entries.where(canDelete).toList();
    final kept = _entries.length - targets.length;
    final orderN = targets.where((e) => !e.isCall).length;
    final callN = targets.length - orderN;
    if (targets.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('지울 수 있는 기록이 없어요 (완료된 주문·확인한 호출만 지울 수 있어요).')));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => ToolDialogShell(
        icon: Icons.delete_sweep_outlined,
        title: '${_dateLabel(_day)} 기록을 모두 지울까요?',
        width: 460,
        children: [
          Text('주문 $orderN건 · 직원 호출 $callN건을 지워요.${kept > 0 ? '\n아직 끝나지 않은 주문·확인 전 호출 $kept건은 남겨요.' : ''}',
              style: const TextStyle(height: 1.5, fontWeight: FontWeight.w600)),
          const ToolNotice(text: '지우면 되돌릴 수 없어요.', kind: ToolNoticeKind.danger),
        ],
        actions: [
          ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(ctx, false)),
          ToolDialogButton(label: '모두 지우기', primary: true, onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _loading = true);
    var done = 0;
    try {
      for (var i = 0; i < targets.length; i += 400) {
        final batch = FirebaseFirestore.instance.batch();
        final chunk = targets.skip(i).take(400).toList();
        for (final e in chunk) {
          batch.delete(StoreScope.col(e.isCall ? 'staff_calls' : 'orders').doc('${e.data['_id']}'));
        }
        await batch.commit();
        done += chunk.length;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('기록 $done건을 지웠어요.')));
    } catch (err) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('지우다가 멈췄어요($done건 지움): $err')));
    }
    if (mounted) _load();
  }

  void _moveDay(int delta) {
    final next = _day.add(Duration(days: delta));
    if (next.isAfter(_koreaToday())) return;
    setState(() {
      _day = next;
      // 356차: 다른 날 계산서가 잠깐 섞여 보이지 않게 — 오던 답은 버리고, 새 날짜는 _load 뒤 _loadPos가 다시 읽음
      _posSeq++;
      _posLoading = false;
      _pos = const [];
      _posDay = null;
      _posError = null;
      _posMore = false;
    });
    _load();
  }

  static String _hm(DateTime t) {
    final k = t.toUtc().add(const Duration(hours: 9));
    return '${k.hour.toString().padLeft(2, '0')}:${k.minute.toString().padLeft(2, '0')}';
  }

  static int _price(dynamic v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}'.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;

  static String _won(int v) {
    final s = v.toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
      b.write(s[i]);
    }
    return '$b원';
  }

  @override
  Widget build(BuildContext context) {
    final orders = _entries.where((e) => !e.isCall).toList();
    final calls = _entries.where((e) => e.isCall).length;
    final total = orders.fold<int>(0, (n, e) => n + _price(e.data['price']));
    final isToday = _day == _koreaToday();
    // 356·357차: 포스 계산서 칸
    final posReady = _posOn && _posDay == _day && !_posLoading; // 지금 날짜 답을 받았을 때만 목록·숫자
    final posShown = posReady && _posError == null ? _pos : const <TossPosOrder>[];
    final posPaid = posShown.where((o) => !o.cancelled).toList();
    final posTotal = posPaid.fold<int>(0, (n, o) => n + o.total);
    final padTable = <String, String>{}; // 포스 주문 ID → 패드 주문이 보낸 테이블 이름
    for (final e in orders) {
      final t = e.data['tossPos'];
      if (t is Map && '${t['posOrderId'] ?? ''}'.isNotEmpty) padTable['${t['posOrderId']}'] = '${t['tableTitle'] ?? ''}';
    }
    final posNo = {for (final o in posShown) o.id: o.number}; // 패드 주문 줄에 '→ 포스 계산서 #번호'
    final padPane = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _stat('주문', '${orders.length}건'),
            if (_showSales) _stat(_posOn ? '패드 주문 합계' : '합계', _won(total)), // 359차: 매장 설정에서 켠 매장만
            _stat('직원 호출', '$calls건'),
            FilterChip(
              label: const Text('직원 호출도 보기'),
              selected: _showCalls,
              onSelected: (v) => setState(() => _showCalls = v),
              selectedColor: kAdminAccent.withValues(alpha: 0.15),
              checkmarkColor: kAdminAccent,
            ),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(child: _body(_showCalls ? _entries : orders, posNo)),
      ],
    );
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F8),
      body: Row(
        children: [
          AdminSidebar(currentScreen: 'orderLog', onNavigate: (s) => AdminSidebar.go(context, s)),
          Expanded(
            child: Padding(
              padding: adminPagePadding(context, bottom: false),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 299차: 모든 관리자 탭 공통 제목 줄 (아이콘 + 제목 + 설명 + 오른쪽 버튼) — 275차 버튼은 그대로
                  AdminPageHeader(
                    icon: Icons.receipt_long_rounded,
                    title: '주문 기록',
                    subtitle: '그날 들어온 주문과 직원 호출 기록이에요 (확인용). 주문 받기·상태 바꾸기는 매장 관리자 패드에서 해요. '
                        '관리자 패드에서 삭제한 주문도 여기엔 남아요(패드에서 지움 표시). 기록에서 없애려면 완료된 주문 오른쪽 휴지통, 하루치를 한꺼번에 없애려면 [이날 기록 모두 지우기]를 눌러요.',
                    actionsBesideFrom: 100000, // 설명이 길어서 버튼은 아래 줄
                    actions: [
                      AdminToolGroup(children: [
                        IconButton(onPressed: () => _moveDay(-1), icon: const Icon(Icons.chevron_left), tooltip: '전날'),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Text('${_dateLabel(_day)}${isToday ? ' · 오늘' : ''}',
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: kAdminAccent)),
                        ),
                        IconButton(onPressed: isToday ? null : () => _moveDay(1), icon: const Icon(Icons.chevron_right), tooltip: '다음 날'),
                      ]),
                      AdminToolGroup(children: [
                        AdminToolButton(icon: Icons.refresh, label: '새로 보기', onPressed: _loading ? null : _load),
                        // 362차: 기간·시간대를 골라 CSV로 — '매출 합계 보기'(매장 설정)를 켠 매장만
                        if (_showSales)
                          AdminToolButton(
                            icon: Icons.download_rounded,
                            label: 'CSV 내려받기',
                            onPressed: () => showOrderCsvDialog(
                              context,
                              withPos: _posOn,
                              roomLabel: _roomOf,
                              statusLabel: (d) => OrderFlow.parse(d['flow']).statusText('${d['status'] ?? 'pending'}'),
                            ),
                          ),
                        // 275차: 이날 기록 모두 지우기
                        AdminToolButton(
                          icon: Icons.delete_sweep_outlined,
                          label: '이날 기록 모두 지우기',
                          color: kAdminDanger,
                          onPressed: _loading || _entries.isEmpty ? null : _deleteDay,
                        ),
                      ]),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Expanded(
                    child: !_posOn
                        ? padPane
                        : LayoutBuilder(builder: (context, c) {
                            final posPane = _posPane(posShown, posReady, posPaid.length, posTotal, padTable);
                            // 357차: 넓으면 두 칸(왼쪽 패드·오른쪽 포스), 좁으면 전환 버튼
                            if (c.maxWidth >= 1000) {
                              return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Expanded(child: padPane),
                                const SizedBox(width: 20),
                                Expanded(child: posPane),
                              ]);
                            }
                            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                              Align(
                                alignment: Alignment.centerLeft,
                                child: SegmentedButton<bool>(
                                  segments: const [
                                    ButtonSegment(value: false, label: Text('패드 주문')),
                                    ButtonSegment(value: true, label: Text('포스 계산서')),
                                  ],
                                  selected: {_narrowPos},
                                  showSelectedIcon: false,
                                  onSelectionChanged: (v) => setState(() => _narrowPos = v.first),
                                ),
                              ),
                              const SizedBox(height: 12),
                              Expanded(child: _narrowPos ? posPane : padPane),
                            ]);
                          }),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 357차: 오른쪽 '포스 계산서' 칸 — 숫자는 이 칸만 (매출 = 포스 합계, 왼쪽 패드 합계와 더하지 않음)
  Widget _posPane(List<TossPosOrder> shown, bool ready, int paidN, int paidTotal, Map<String, String> padTable) {
    final ok = ready && _posError == null;
    final Widget list;
    if (!ready) {
      list = const Center(child: CircularProgressIndicator());
    } else if (_posError != null) {
      list = Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(_posError!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.redAccent)),
        ),
      );
    } else if (shown.isEmpty) {
      list = const Center(child: Text('이날 포스 계산서가 없어요.', style: TextStyle(color: Colors.black54, fontSize: 16)));
    } else {
      final epoch = DateTime.fromMillisecondsSinceEpoch(0);
      final sorted = [...shown]..sort((a, b) => (b.enteredAt ?? epoch).compareTo(a.enteredAt ?? epoch));
      list = ListView.separated(
        padding: const EdgeInsets.only(bottom: 32),
        itemCount: sorted.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, i) => _posRow(sorted[i], padTable[sorted[i].id]),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 359차: 안내 문구는 ⓘ에 마우스를 올리면 (왼쪽 칸과 높이를 맞추려고 줄을 없앰)
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _stat('포스 결제', ok ? '$paidN건' : '-'),
            if (_showSales) _stat('포스 합계 (매출)', ok ? _won(paidTotal) : '-'),
            if (ok && _posMore) _stat('불러온 계산서', '최근 1,000건만'),
            const Tooltip(
              message: '포스에서 결제·취소된 계산서예요(포스에 주문이 들어간 시각 기준 — 전날 밤에 들어와 0시 넘어 결제돼도 들어온 날로 셈, 직원이 포스에서 넣은 메뉴 포함).\n'
                  '패드 주문도 계산서 안에 들어 있으니 왼쪽 합계와 더하지 마세요. 매출은 \'포스 합계\'예요.\n'
                  '결제 전 계산서는 안 보여요.',
              child: Icon(Icons.info_outline, size: 20, color: Colors.black38),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(child: list),
      ],
    );
  }

  Widget _stat(String label, String value) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(label, style: const TextStyle(color: Colors.black54)),
          const SizedBox(width: 8),
          Text(value, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        ]),
      );

  Widget _body(List<_LogEntry> shown, Map<String, String> posNo) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return Center(child: Text(_error!, style: const TextStyle(color: Colors.redAccent)));
    if (shown.isEmpty) return const Center(child: Text('이날 기록이 없어요.', style: TextStyle(color: Colors.black54, fontSize: 16)));
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 32),
      itemCount: shown.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, i) => shown[i].isCall ? _callRow(shown[i]) : _orderRow(shown[i], posNo),
    );
  }

  /// 356차: 포스 계산서 한 장 (토스에서 읽어 옴 — 읽기 전용)
  Widget _posRow(TossPosOrder o, String? padTable) {
    // padTable: 패드 주문이 들어간 계산서면 테이블 이름(없으면 '' 또는 null)
    final withPad = o.godori || padTable != null;
    final label = (padTable ?? '').isNotEmpty ? padTable! : '포스';
    final muted = o.cancelled ? Colors.black38 : Colors.black87;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F6FF),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFC9DBF7)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 56, child: Text(o.enteredAt == null ? '--:--' : _hm(o.enteredAt!), style: const TextStyle(fontWeight: FontWeight.bold))),
          SizedBox(
            width: 88,
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  const Icon(Icons.point_of_sale_rounded, size: 16, color: _kPosBlue),
                  const SizedBox(width: 6),
                  Text(o.number.isEmpty ? '포스 계산서' : '포스 계산서 #${o.number}',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _kPosBlue)),
                  if (withPad) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
                      child: const Text('패드 주문 포함', style: TextStyle(fontSize: 12, color: Colors.black54)),
                    ),
                  ],
                ]),
                const SizedBox(height: 4),
                for (final l in o.lines)
                  Text(
                    '${l.name} x ${l.qty}${l.options.isEmpty ? '' : ' (${l.options.join(', ')})'}',
                    style: TextStyle(fontSize: 15, color: muted, decoration: o.cancelled ? TextDecoration.lineThrough : null),
                  ),
                if (o.lines.isEmpty) const Text('메뉴 없음', style: TextStyle(fontSize: 14, color: Colors.black45)),
                if (o.discount > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text('할인 -${_won(o.discount)}', style: const TextStyle(fontSize: 13, color: Colors.black54)),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(_won(o.total), style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: muted)),
              const SizedBox(height: 2),
              Text(o.cancelled ? '포스에서 취소' : '포스 결제 완료',
                  style: TextStyle(fontSize: 13, color: o.cancelled ? Colors.redAccent : Colors.black54)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _callRow(_LogEntry e) {
    final d = e.data;
    final reasons = staffCallReasonsOf(d);
    final label = reasons.isEmpty ? '직원 호출' : reasons.map((r) => r.label).join(' · ');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF6EC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFF3D3AE)),
      ),
      child: Row(
        children: [
          SizedBox(width: 56, child: Text(_hm(e.at), style: const TextStyle(fontWeight: FontWeight.bold))),
          SizedBox(width: 88, child: Text(RoomNamesService.current.label(int.tryParse('${d['roomNumber']}')), // 224차: 방 이름
              maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold))),
          const Icon(Icons.notifications_active, size: 18, color: Color(0xFFE67E22)),
          const SizedBox(width: 6),
          Expanded(child: Text('직원 호출 — $label')),
          Text(d['isAcknowledged'] == true ? '확인함' : '확인 전',
              style: TextStyle(color: d['isAcknowledged'] == true ? Colors.black45 : const Color(0xFFE67E22))),
        ],
      ),
    );
  }

  /// 224차: 주문 문서 room('#10') → 자유 이름 또는 '#10'
  static String _roomOf(Object? room) {
    final raw = '${room ?? '?'}';
    final n = int.tryParse(raw.replaceAll('#', '').trim());
    return n == null ? raw : RoomNamesService.current.short(n);
  }

  Widget _orderRow(_LogEntry e, Map<String, String> posNo) {
    final d = e.data;
    // 357차: 오른쪽 칸에 보이는 포스 계산서에 들어간 주문이면 그 계산서 번호
    final posId = d['tossPos'] is Map ? '${(d['tossPos'] as Map)['posOrderId'] ?? ''}' : '';
    final inBill = posId.isNotEmpty && posNo.containsKey(posId);
    final billNo = inBill ? (posNo[posId] ?? '') : '';
    final flow = OrderFlow.parse(d['flow']);
    final status = '${d['status'] ?? 'pending'}';
    final items = (d['items'] as List? ?? const []).map((x) => '$x').toList();
    final notes = '${d['notes'] ?? ''}'.trim();
    final toss = d['tossPos'] is Map ? '${(d['tossPos'] as Map)['state'] ?? ''}' : '';
    final hiddenAt = d['padHiddenAt'] is Timestamp ? (d['padHiddenAt'] as Timestamp).toDate() : null; // 275차
    final tossLabel = switch (toss) {
      'sent' => '포스 보냄',
      'queued' || 'claimed' => '포스 대기',
      'failed' => '포스 실패',
      'dismissed' => '포스 안 보냄(지움)', // 290차
      _ => '',
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 56, child: Text(_hm(e.at), style: const TextStyle(fontWeight: FontWeight.bold))),
          SizedBox(width: 88, child: Text(_roomOf(d['room']), // 224차: 방 이름
              maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold))),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final it in items) Text(it, style: const TextStyle(fontSize: 15)),
                if (notes.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('요청: $notes', style: const TextStyle(fontSize: 13, color: Colors.black54)),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(_won(_price(d['price'])), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 2),
              Text(flow.statusText(status), style: const TextStyle(fontSize: 13, color: Colors.black54)),
              if (tossLabel.isNotEmpty)
                Text(tossLabel,
                    style: TextStyle(fontSize: 12, color: toss == 'failed' ? Colors.redAccent : Colors.black45)),
              if (inBill) // 357차
                Text(billNo.isEmpty ? '→ 포스 계산서' : '→ 포스 계산서 #$billNo',
                    style: const TextStyle(fontSize: 12, color: _kPosBlue, fontWeight: FontWeight.w600)),
              // 275차: 매장 관리자 패드에서 지운 주문
              if (hiddenAt != null)
                Container(
                  margin: const EdgeInsets.only(top: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: const Color(0xFFFDECEA), borderRadius: BorderRadius.circular(10)),
                  child: Text('패드에서 지움 ${_hm(hiddenAt)}',
                      style: const TextStyle(fontSize: 12, color: Color(0xFFC0392B), fontWeight: FontWeight.w600)),
                ),
            ],
          ),
          // 275차: 기록에서 진짜 지우기 — 완료된 주문만 (규칙도 같음)
          SizedBox(
            width: 40,
            child: status == 'completed'
                ? IconButton(
                    onPressed: () => _deleteForever(e),
                    icon: const Icon(Icons.delete_outline, color: Colors.black38),
                    tooltip: '기록에서 지우기',
                  )
                : null,
          ),
        ],
      ),
    );
  }
}

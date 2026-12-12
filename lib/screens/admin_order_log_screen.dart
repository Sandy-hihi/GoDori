import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:boardpad/services/room_settings_service.dart';

import 'package:boardpad/models/order_flow.dart';
import 'package:boardpad/models/staff_call_reason.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/store_features.dart';
import 'package:boardpad/services/toss_pos_service.dart';
import 'package:boardpad/services/usage_meter.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_sidebar.dart';

/// 159차: 관리자 웹 '오늘 주문 기록' — 오늘(한국 시간 0시부터) 들어온 주문과 직원 호출을 시간순으로 (읽기 전용)
/// 주문을 받고 상태를 바꾸는 건 지금처럼 매장 관리자 패드에서만 (DEF-017, 91차 결정). 여기는 확인용 기록.
///  - 읽기: 화면을 열 때·[새로 보기]·날짜를 바꿀 때 한 번씩 (실시간 구독 안 함 — 주문 수만큼 읽기)
///  - 275차: 관리자 패드에서 '삭제'한 주문도 기록에 남음('패드에서 지움' 표시) — 패드는 목록에서만 숨김(padHiddenAt).
///    주문 문서를 진짜 지우는 곳은 여기 [기록에서 지우기]뿐 (완료된 주문만, firestore.rules)
///  - 356차: 토스 POS 연동 매장은 [포스 계산서도 보기] — 켜면 그날 포스 계산서(직원이 포스에서 넣은 메뉴 포함, 완료·취소)를
///    서버가 토스 Open API에서 읽어 와 같이 보여 줌. Firestore는 서버가 연결 설정만 읽음(누를 때 약 2건), 토스 호출은 서버가 30초 기억. 켠 상태는 화면에만(저장 안 함)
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
  final TossPosOrder? pos; // 356차: 포스 계산서 줄
  _LogEntry(this.at, this.isCall, this.data, {this.pos});
}

class _AdminOrderLogScreenState extends State<AdminOrderLogScreen> {
  DateTime _day = _koreaToday();
  bool _loading = true;
  String? _error;
  List<_LogEntry> _entries = [];
  bool _showCalls = true;
  // 356차: 포스 계산서 (토스 연동 매장만)
  bool _showPos = false;
  bool _posLoading = false;
  String? _posError;
  bool _posMore = false;
  List<TossPosOrder> _pos = const [];
  DateTime? _posDay; // 지금 _pos가 어느 날 것인지 (날짜를 넘긴 직후 '0건'이 잠깐 보이지 않게)
  int _posSeq = 0; // 마지막 요청만 반영 (날짜를 빨리 넘겨도 로딩 표시가 멈추지 않게)
  bool get _tossOn => StoreFeaturesService.last?.tossPos == true;

  static DateTime _koreaToday() {
    final k = DateTime.now().toUtc().add(const Duration(hours: 9));
    return DateTime(k.year, k.month, k.day);
  }

  // 한국 날짜 d의 0시 → UTC 시각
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
    // 356차: 바로 이 화면을 새로고침하면 매장 기능(토스 연동 여부)이 아직 없을 수 있음 → 읽히면 칩 보이게 다시 그림
    if (StoreFeaturesService.last == null) {
      StoreFeaturesService.watch().first.then((_) {
        if (mounted) setState(() {});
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
      final orders = await StoreScope.col('orders')
          .where('timestamp', isGreaterThanOrEqualTo: from)
          .where('timestamp', isLessThan: to)
          .orderBy('timestamp', descending: true)
          .get()
          .metered();
      final calls = await StoreScope.col('staff_calls')
          .where('timestamp', isGreaterThanOrEqualTo: from)
          .where('timestamp', isLessThan: to)
          .orderBy('timestamp', descending: true)
          .get()
          .metered();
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
      if (_showPos) _loadPos(); // 356차: 켜 둔 상태면 같은 날짜로 다시
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '기록을 불러오지 못했어요: $e';
      });
      if (_showPos) _loadPos(); // 356차: 패드 기록이 실패해도 포스 계산서는 따로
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
      final r = await TossPosService.posOrders(_startUtc(day), _startUtc(day).add(const Duration(days: 1)));
      if (!mounted || seq != _posSeq) return; // 더 나중 요청이 있음 — 그쪽이 로딩을 내림
      setState(() {
        _pos = r.orders;
        _posDay = day;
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

  void _togglePos(bool on) {
    setState(() {
      _showPos = on;
      if (!on) {
        _posSeq++; // 오던 답은 버림
        _posLoading = false;
        _pos = const [];
        _posDay = null;
        _posError = null;
        _posMore = false;
      }
    });
    if (on) _loadPos();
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
        title: '${_day.month}월 ${_day.day}일 기록을 모두 지울까요?',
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
    // 356차: 포스 계산서 — 패드 주문이 들어간 계산서(패드 주문 문서 tossPos.posOrderId)면 표시 + 테이블 이름
    final padPos = <String, String>{};
    for (final e in orders) {
      final t = e.data['tossPos'];
      if (t is Map && '${t['posOrderId'] ?? ''}'.isNotEmpty) padPos['${t['posOrderId']}'] = '${t['tableTitle'] ?? ''}';
    }
    final posReady = _showPos && _posDay == _day; // 지금 날짜의 계산서를 받았을 때만 숫자·안내
    final posShown = posReady ? _pos : const <TossPosOrder>[];
    final posPaid = posShown.where((o) => !o.cancelled).toList();
    final posTotal = posPaid.fold<int>(0, (n, o) => n + o.total);
    // 357차: 보이는 포스 계산서에 들어간 패드 주문은 따로 줄을 만들지 않고 그 계산서 안에 묶음 (두 번 세지 않게)
    final posIds = {for (final o in posShown) o.id};
    String posIdOf(_LogEntry e) {
      final t = e.data['tossPos'];
      return t is Map ? '${t['posOrderId'] ?? ''}' : '';
    }
    final inBill = <String, List<_LogEntry>>{};
    for (final e in orders) {
      final id = posIdOf(e);
      if (id.isNotEmpty && posIds.contains(id)) (inBill[id] ??= []).add(e);
    }
    final folded = {for (final l in inBill.values) ...l};
    final outsideTotal = orders.where((e) => !folded.contains(e)).fold<int>(0, (n, e) => n + _price(e.data['price']));
    final shown = [
      for (final e in (_showCalls ? _entries : orders))
        if (!folded.contains(e)) e,
      for (final o in posShown)
        _LogEntry(o.at ?? DateTime.fromMillisecondsSinceEpoch(0), false,
            {'_padTable': padPos[o.id], '_padOrders': inBill[o.id] ?? const <_LogEntry>[]},
            pos: o),
    ]..sort((a, b) => b.at.compareTo(a.at));
    final posStats = posReady && !_posLoading && _posError == null;
    final isToday = _day == _koreaToday();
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
                          child: Text('${_day.month}월 ${_day.day}일${isToday ? ' (오늘)' : ''}',
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: kAdminAccent)),
                        ),
                        IconButton(onPressed: isToday ? null : () => _moveDay(1), icon: const Icon(Icons.chevron_right), tooltip: '다음 날'),
                      ]),
                      AdminToolGroup(children: [
                        AdminToolButton(icon: Icons.refresh, label: '새로 보기', onPressed: _loading ? null : _load),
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
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _stat('주문', '${orders.length}건'),
                      // 357차: 포스 계산서를 보면 매출은 '포스 합계'(실제 결제)만. 포스 계산서에 안 들어간 패드 주문은 결제 전·포스 안 감이라 따로(참고용, 더하지 않음)
                      if (posStats) _stat('결제 전 패드 주문', _won(outsideTotal)) else _stat('합계', _won(total)),
                      _stat('직원 호출', '$calls건'),
                      FilterChip(
                        label: const Text('직원 호출도 보기'),
                        selected: _showCalls,
                        onSelected: (v) => setState(() => _showCalls = v),
                        selectedColor: kAdminAccent.withValues(alpha: 0.15),
                        checkmarkColor: kAdminAccent,
                      ),
                      // 356차: 토스 POS 연동 매장만
                      if (_tossOn)
                        FilterChip(
                          avatar: _posLoading
                              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                              : null,
                          label: const Text('포스 계산서도 보기'),
                          tooltip: '직원이 포스에서 넣은 메뉴까지, 그날 포스에서 결제·취소된 계산서를 토스에서 불러와요',
                          selected: _showPos,
                          onSelected: _posLoading ? null : _togglePos,
                          selectedColor: _kPosBlue.withValues(alpha: 0.15),
                          checkmarkColor: _kPosBlue,
                        ),
                      if (posStats) ...[
                        _stat('포스 결제', '${posPaid.length}건'),
                        _stat('포스 합계', _won(posTotal)),
                      ],
                    ],
                  ),
                  if (posReady && !_posLoading)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        _posError ??
                            (_posMore
                                ? '포스 계산서가 너무 많아 최근 1,000건만 불러왔어요.'
                                : '포스 계산서는 결제(취소)된 시각 기준이에요. 포스 계산서에 들어간 패드 주문은 그 계산서 안에 묶어 보여 줘서 따로 세지 않아요. '
                                    '매출은 \'포스 합계\'를 보세요. \'결제 전 패드 주문\'은 아직 결제 전이거나 포스로 안 간 패드 주문이라 매출에 넣지 않아요. 결제 전인 포스 계산서는 안 보여요.'),
                        style: TextStyle(fontSize: 13, color: _posError != null ? Colors.redAccent : Colors.black54),
                      ),
                    ),
                  const SizedBox(height: 12),
                  Expanded(child: _body(shown)),
                ],
              ),
            ),
          ),
        ],
      ),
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

  Widget _body(List<_LogEntry> shown) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return Center(child: Text(_error!, style: const TextStyle(color: Colors.redAccent)));
    if (shown.isEmpty) return const Center(child: Text('이날 기록이 없어요.', style: TextStyle(color: Colors.black54, fontSize: 16)));
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 32),
      itemCount: shown.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, i) =>
          shown[i].pos != null ? _posRow(shown[i]) : (shown[i].isCall ? _callRow(shown[i]) : _orderRow(shown[i])),
    );
  }

  /// 356차: 포스 계산서 한 장 (토스에서 읽어 옴 — 읽기 전용)
  Widget _posRow(_LogEntry e) {
    final o = e.pos!;
    final padTable = e.data['_padTable'] as String?; // 패드 주문이 들어간 계산서면 테이블 이름(없으면 '')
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
          SizedBox(width: 56, child: Text(o.at == null ? '--:--' : _hm(o.at!), style: const TextStyle(fontWeight: FontWeight.bold))),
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
                // 357차: 이 계산서에 들어간 패드 주문 (따로 줄을 안 만들고 여기서만)
                for (final p in (e.data['_padOrders'] as List<_LogEntry>? ?? const <_LogEntry>[]))
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      '└ 패드 주문 ${_hm(p.at)} · ${_won(_price(p.data['price']))}'
                      '${p.data['padHiddenAt'] is Timestamp ? ' (패드에서 지움)' : ''}',
                      style: const TextStyle(fontSize: 13, color: Colors.black54),
                    ),
                  ),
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
          const SizedBox(width: 40), // 휴지통 칸과 줄 맞춤 (포스 계산서는 여기서 못 지움)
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

  Widget _orderRow(_LogEntry e) {
    final d = e.data;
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

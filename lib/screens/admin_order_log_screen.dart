import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:boardpad/services/room_settings_service.dart';

import 'package:boardpad/models/order_flow.dart';
import 'package:boardpad/models/staff_call_reason.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/usage_meter.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_sidebar.dart';

/// 159차: 관리자 웹 '오늘 주문 기록' — 오늘(한국 시간 0시부터) 들어온 주문과 직원 호출을 시간순으로 (읽기 전용)
/// 주문을 받고 상태를 바꾸는 건 지금처럼 매장 관리자 패드에서만 (DEF-017, 91차 결정). 여기는 확인용 기록.
///  - 읽기: 화면을 열 때·[새로 보기]·날짜를 바꿀 때 한 번씩 (실시간 구독 안 함 — 주문 수만큼 읽기)
///  - 관리자 패드에서 '삭제'한 주문은 기록에 없음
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
        for (final d in calls.docs) _LogEntry(at(d.data()), true, d.data()),
      ]..sort((a, b) => b.at.compareTo(a.at));
      if (!mounted) return;
      setState(() {
        _entries = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '기록을 불러오지 못했어요: $e';
      });
    }
  }

  void _moveDay(int delta) {
    final next = _day.add(Duration(days: delta));
    if (next.isAfter(_koreaToday())) return;
    setState(() => _day = next);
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
    final narrow = MediaQuery.sizeOf(context).width < 700;
    final orders = _entries.where((e) => !e.isCall).toList();
    final calls = _entries.where((e) => e.isCall).length;
    final total = orders.fold<int>(0, (n, e) => n + _price(e.data['price']));
    final shown = _showCalls ? _entries : orders;
    final isToday = _day == _koreaToday();
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F8),
      body: Row(
        children: [
          AdminSidebar(currentScreen: 'orderLog', onNavigate: (s) => AdminSidebar.go(context, s)),
          Expanded(
            child: Padding(
              padding: EdgeInsets.fromLTRB(narrow ? 16 : 32, narrow ? 16 : 32, narrow ? 16 : 32, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    runSpacing: 8,
                    children: [
                      const Text('주문 기록', style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(onPressed: () => _moveDay(-1), icon: const Icon(Icons.chevron_left), tooltip: '전날'),
                          Text('${_day.month}월 ${_day.day}일${isToday ? ' (오늘)' : ''}',
                              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                          IconButton(
                              onPressed: isToday ? null : () => _moveDay(1), icon: const Icon(Icons.chevron_right), tooltip: '다음 날'),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            onPressed: _loading ? null : _load,
                            icon: const Icon(Icons.refresh, size: 18),
                            label: const Text('새로 보기'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    '그날 들어온 주문과 직원 호출 기록이에요 (확인용). 주문 받기·상태 바꾸기는 매장 관리자 패드에서 해요. '
                    '관리자 패드에서 삭제한 주문은 여기에 없어요.',
                    style: TextStyle(color: Colors.black54, height: 1.5),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _stat('주문', '${orders.length}건'),
                      _stat('합계', _won(total)),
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
      itemBuilder: (context, i) => shown[i].isCall ? _callRow(shown[i]) : _orderRow(shown[i]),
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
    final tossLabel = switch (toss) {
      'sent' => '포스 보냄',
      'queued' || 'claimed' => '포스 대기',
      'failed' => '포스 실패',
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
            ],
          ),
        ],
      ),
    );
  }
}

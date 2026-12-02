import 'dart:async';

import 'package:flutter/material.dart';

import 'package:boardpad/services/file_download.dart';
import 'package:boardpad/services/parking_service.dart';
import 'package:boardpad/services/store_features.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/utils/csv_export.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_sidebar.dart';

/// 233차 관리자 웹 '주차 관리' (claude/매장패드-업그레이드-계획.md 2단계)
/// - [주차 자리 확인 요청] → 매장용 패드(방 0)에 소리 + 창 → 알바가 있음·없음·직접 쓰기
/// - 답은 사장님으로 로그인한 휴대폰 앱(고도리 재고)에 알림으로 감 — 이 화면은 목록만 바뀜(소리·알림 줄 없음, 사용자 결정 233차)
/// - 기록: 기간을 골라 CSV 내려받기
/// 운영자 허용 && 사장님 사용(StoreFeatures.parkingOn)일 때만 사이드바에 보임
class AdminParkingScreen extends StatefulWidget {
  const AdminParkingScreen({super.key});

  @override
  State<AdminParkingScreen> createState() => _AdminParkingScreenState();
}

class _AdminParkingScreenState extends State<AdminParkingScreen> {
  final _note = TextEditingController();
  final List<StreamSubscription> _subs = [];
  bool? _on; // null = 아직 모름
  List<ParkingRequest>? _recent;
  bool _sending = false;
  Timer? _tick; // 'n분 전'·응답 없음 표시를 1분마다 다시 그림

  // CSV 기간
  String _preset = '7d';
  DateTimeRange? _custom;
  bool _downloading = false;

  @override
  void initState() {
    super.initState();
    _subs.add(StoreFeaturesService.watch().listen((f) {
      if (!mounted) return;
      final was = _on;
      setState(() => _on = f.parkingOn);
      if (f.parkingOn && was != true) _startData();
    }));
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  bool _dataStarted = false;

  void _startData() {
    if (_dataStarted) return;
    _dataStarted = true;
    _subs.add(ParkingService.watchRecent(limit: 30).listen((list) {
      if (mounted) setState(() => _recent = list);
    }, onError: (e) {
      if (mounted) setState(() => _recent = const []);
    }));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _tick?.cancel();
    _note.dispose();
    super.dispose();
  }

  ParkingRequest? get _openRequest {
    final now = DateTime.now();
    return _recent?.where((r) => r.open(now)).firstOrNull;
  }

  Future<void> _request() async {
    if (_sending || _openRequest != null) return;
    setState(() => _sending = true);
    try {
      await ParkingService.request(_note.text);
      _note.clear();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('매장 패드에 요청을 보냈어요. 답은 사장님 휴대폰 앱 알림으로 가요.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('보내지 못했어요. 보안 규칙(배포 5번)을 확인해 주세요. ($e)')));
      }
    }
    if (mounted) setState(() => _sending = false);
  }

  Future<void> _cancel(ParkingRequest r) async {
    try {
      await ParkingService.cancel(r.id);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('취소하지 못했어요 — 이미 답이 왔을 수 있어요. ($e)')));
    }
  }

  (DateTime, DateTime) get _range {
    final now = DateTime.now();
    final tomorrow = kstDayStart(now, addDays: 1);
    return switch (_preset) {
      'today' => (kstDayStart(now), tomorrow),
      '30d' => (kstDayStart(now, addDays: -29), tomorrow),
      'custom' when _custom != null => (
          // 달력에서 고른 날짜(기기 날짜) → 한국 날짜 0시
          DateTime.utc(_custom!.start.year, _custom!.start.month, _custom!.start.day).subtract(const Duration(hours: 9)),
          DateTime.utc(_custom!.end.year, _custom!.end.month, _custom!.end.day + 1).subtract(const Duration(hours: 9)),
        ),
      _ => (kstDayStart(now, addDays: -6), tomorrow),
    };
  }

  Future<void> _pickRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2026, 1, 1),
      lastDate: now,
      initialDateRange: _custom ?? DateTimeRange(start: now.subtract(const Duration(days: 6)), end: now),
      helpText: '기록을 내려받을 기간',
    );
    if (picked != null && mounted) {
      setState(() {
        _custom = picked;
        _preset = 'custom';
      });
    }
  }

  Future<void> _download() async {
    if (_downloading) return;
    if (!fileDownloadSupported) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('CSV 내려받기는 컴퓨터 브라우저(관리자 웹)에서 할 수 있어요.')));
      return;
    }
    setState(() => _downloading = true);
    try {
      final (from, to) = _range;
      final list = await ParkingService.range(from, to);
      final now = DateTime.now();
      final ok = await downloadTextFile(
        csvFileName('주차기록', StoreScope.isSet ? StoreScope.id : 'store', from, to.subtract(const Duration(milliseconds: 1))),
        ParkingService.csv(list, now),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(!ok
              ? '내려받지 못했어요.'
              : list.isEmpty
                  ? '그 기간에는 기록이 없어요. (빈 파일을 내려받았어요)'
                  : '${list.length}건을 내려받았어요.${list.length >= ParkingService.csvLimit ? ' (한 번에 ${ParkingService.csvLimit}건까지 — 기간을 나눠 주세요)' : ''}'),
        ));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('기록을 읽지 못했어요: $e')));
    }
    if (mounted) setState(() => _downloading = false);
  }

  static String _hm(DateTime? t) => t == null
      ? '--:--'
      : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  static String _md(DateTime? t) => t == null ? '' : '${t.month}/${t.day}';

  Widget _card({required Widget child}) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
        child: child,
      );

  Widget _requestCard() {
    final open = _openRequest;
    final now = DateTime.now();
    if (open != null) {
      final mins = open.requestedAt == null ? 0 : now.difference(open.requestedAt!).inMinutes;
      return _card(
        child: Row(children: [
          const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3, color: kAdminAccent)),
          const SizedBox(width: 18),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('매장 패드의 답을 기다리는 중', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text(
                '${_hm(open.requestedAt)} 요청 · ${mins < 1 ? '방금' : '$mins분 전'}'
                '${open.note.isEmpty ? '' : ' · 메모: ${open.note}'}'
                ' — ${ParkingService.expireAfter.inMinutes}분 동안 답이 없으면 \'응답 없음\'이 돼요.',
                style: const TextStyle(color: Colors.black54, height: 1.4),
              ),
            ]),
          ),
          const SizedBox(width: 12),
          OutlinedButton(onPressed: () => _cancel(open), child: const Text('요청 취소')),
        ]),
      );
    }
    return _card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('주차 자리 확인 요청', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        const Text('누르면 매장용 패드(방 0)에서 소리가 나고, 알바가 주차 자리를 보고 있음·없음으로 답해요.',
            style: TextStyle(color: Colors.black54)),
        const SizedBox(height: 14),
        TextField(
          controller: _note,
          enabled: !_sending,
          maxLength: ParkingService.maxText,
          decoration: const InputDecoration(
            labelText: '메모 (선택)',
            hintText: '예: 흰색 쏘나타 10분 뒤 도착해요',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (_) => _request(),
        ),
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.icon(
            onPressed: _sending ? null : _request,
            style: FilledButton.styleFrom(backgroundColor: kAdminAccent, minimumSize: const Size(220, 52)),
            icon: _sending
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.local_parking_rounded),
            label: const Text('주차 자리 확인 요청', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          ),
        ),
      ]),
    );
  }

  Widget _resultChip(ParkingRequest r, DateTime now) {
    final (bg, fg) = switch (r.status) {
      'answered' => r.answer == 'no'
          ? (const Color(0xFFFDECEA), const Color(0xFFC62828))
          : (const Color(0xFFE6F4EC), const Color(0xFF2E7D4F)),
      'cancelled' => (const Color(0xFFF1F1F1), Colors.black45),
      _ => r.expired(now) ? (const Color(0xFFF1F1F1), Colors.black45) : (const Color(0xFFFFF4D6), const Color(0xFF8A6100)),
    };
    return Container(
      constraints: const BoxConstraints(maxWidth: 260),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      child: Text(r.result(now),
          maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontWeight: FontWeight.bold)),
    );
  }

  Widget _recentCard() {
    final list = _recent;
    final now = DateTime.now();
    return _card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('최근 요청', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        if (list == null)
          const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator()))
        else if (list.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Text('아직 요청한 기록이 없어요.', style: TextStyle(color: Colors.black45)),
          )
        else
          for (final r in list)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                  width: 92,
                  child: Text('${_md(r.requestedAt)} ${_hm(r.requestedAt)}',
                      style: const TextStyle(fontWeight: FontWeight.bold, color: kAdminAccent)),
                ),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(r.note.isEmpty ? '(메모 없음)' : r.note,
                        style: TextStyle(color: r.note.isEmpty ? Colors.black38 : Colors.black87)),
                    if (r.status == 'answered')
                      Text(
                        '${_hm(r.answeredAt)} 답함 · ${r.answeredBy == 'web' ? '관리자 웹' : '매장 패드'}'
                        '${r.requestedAt != null && r.answeredAt != null ? ' · ${r.answeredAt!.difference(r.requestedAt!).inMinutes}분 걸림' : ''}',
                        style: const TextStyle(fontSize: 12, color: Colors.black45),
                      ),
                  ]),
                ),
                const SizedBox(width: 12),
                _resultChip(r, now),
              ]),
            ),
      ]),
    );
  }

  Widget _csvCard() {
    final (from, to) = _range;
    final last = to.subtract(const Duration(milliseconds: 1));
    String day(DateTime t) => csvDateTime(t).substring(0, 10);
    Widget chip(String key, String label) => ChoiceChip(
          label: Text(label),
          selected: _preset == key,
          selectedColor: kAdminAccentSoft,
          onSelected: (_) => key == 'custom' ? _pickRange() : setState(() => _preset = key),
        );
    return _card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('기록 내려받기 (CSV)', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        const Text('엑셀·구글 시트에서 열 수 있어요. 요청 시각·메모·결과·답한 시각·걸린 시간이 들어가요.',
            style: TextStyle(color: Colors.black54)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          chip('today', '오늘'),
          chip('7d', '최근 7일'),
          chip('30d', '최근 30일'),
          chip('custom', _preset == 'custom' && _custom != null ? '${day(from)} ~ ${day(last)}' : '기간 고르기'),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: Text('${day(from)} ~ ${day(last)}', style: const TextStyle(color: Colors.black54))),
          FilledButton.icon(
            onPressed: _downloading ? null : _download,
            style: FilledButton.styleFrom(backgroundColor: kAdminAccent, minimumSize: const Size(160, 46)),
            icon: _downloading
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.download_rounded),
            label: const Text('CSV 내려받기'),
          ),
        ]),
      ]),
    );
  }

  Widget _offCard() => _card(
        child: const Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.local_parking_rounded, size: 48, color: kAdminAccent),
          SizedBox(height: 12),
          Text('주차 관리가 꺼져 있어요', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          SizedBox(height: 8),
          Text('신청한 매장은 매장 설정 > 기능 사용에서 켤 수 있어요. 아직 신청하지 않았다면 고도리 운영자에게 신청해 주세요.',
              textAlign: TextAlign.center, style: TextStyle(color: Colors.black54, height: 1.5)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 700;
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F8),
      body: Row(
        children: [
          AdminSidebar(currentScreen: 'parking', onNavigate: (s) => AdminSidebar.go(context, s)),
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(narrow ? 16 : 32),
              child: Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 820),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('주차 관리', style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 4),
                      const Text('매장 알바에게 주차 자리가 있는지 물어봐요. 답은 사장님으로 로그인한 휴대폰 앱(고도리 재고)에 알림으로 와요.',
                          style: TextStyle(color: Colors.black54)),
                      const SizedBox(height: 20),
                      if (_on == null)
                        const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
                      else if (_on == false)
                        _offCard()
                      else ...[
                        _requestCard(),
                        const SizedBox(height: 16),
                        _recentCard(),
                        const SizedBox(height: 16),
                        _csvCard(),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

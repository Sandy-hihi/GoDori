import 'dart:async';

import 'package:flutter/material.dart';

import 'package:boardpad/services/file_download.dart';
import 'package:boardpad/services/parked_car_service.dart';
import 'package:boardpad/services/parking_service.dart';
import 'package:boardpad/services/store_features.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/utils/csv_export.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/admin_sidebar.dart';
import 'package:boardpad/widgets/parked_cars_panel.dart';

/// 233차 관리자 웹 '주차 관리' (claude/매장패드-업그레이드-계획.md 2단계)
/// - [주차 자리 확인 요청] → 매장용 패드(방 0)에 소리 + 창 → 알바가 있음·없음·직접 쓰기
/// - 답은 사장님으로 로그인한 휴대폰 앱(고도리 재고)에 알림으로 감 — 이 화면은 목록만 바뀜(소리·알림 줄 없음, 사용자 결정 233차)
/// - 기록: 기간을 골라 CSV 내려받기
/// 운영자 허용 && 사장님 사용(StoreFeatures.parkingOn)일 때만 사이드바에 보임
/// 272차 화면 정리: 위 요약 한 줄(주차 중·남은 자리·오늘 들어온 차·오늘 확인 요청) → 왼쪽 넓게 '주차 현황'(칸 그림·차 카드),
///   오른쪽 '자리 확인 요청'·'최근 확인 요청'. CSV는 머리의 [기록 내려받기] 창으로
/// 270차: '주차 중인 차' 칸(ParkedCarsPanel) — 차량 번호·방·인원 기록, 칸 수는 매장 설정
/// 241차: 화면 모양 개선 — 공통 머리(admin_page.dart), 오늘 요약 4칸, 넓으면 왼쪽 요청·내려받기 / 오른쪽 최근 요청, 결과에 아이콘·색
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
  List<ParkedCar>? _cars; // 272차: 요약 줄과 '주차 현황'이 같은 구독을 씀
  bool _carsError = false;
  int _spaces = 0;
  bool _sending = false;
  Timer? _tick; // 'n분 전'·응답 없음 표시를 1분마다 다시 그림

  // CSV 기간
  String _preset = '7d';
  DateTimeRange? _custom;
  bool _downloading = false;

  // 245차: 최근 요청 페이지 (최근 30건을 한 페이지 [_perPage]건씩 — 더 읽지 않음)
  static const _perPage = 6;
  int _page = 0;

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
    _subs.add(ParkedCarService.watchRecent().listen((list) {
      if (mounted) setState(() => _cars = list);
    }, onError: (e) {
      if (mounted) setState(() => _carsError = true);
    }));
    _subs.add(ParkedCarService.watchSpaces().listen((n) {
      if (mounted) setState(() => _spaces = n);
    }, onError: (_) {}));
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

  // ───────── 241차: 화면 모양 (lib/widgets/admin_page.dart 공통 모양) ─────────

  Widget _requestCard() {
    final open = _openRequest;
    final now = DateTime.now();
    if (open != null) {
      final mins = open.requestedAt == null ? 0 : now.difference(open.requestedAt!).inMinutes;
      return AdminPanel(
        color: const Color(0xFFFFF8E6),
        borderColor: const Color(0xFFF3DFA8),
        child: Row(children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
            padding: const EdgeInsets.all(14),
            child: const CircularProgressIndicator(strokeWidth: 3, color: kAdminWarn),
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('매장 패드의 답을 기다리는 중',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: kAdminAccent)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 6, children: [
                AdminBadge('${_hm(open.requestedAt)} 요청 · ${mins < 1 ? '방금' : '$mins분 전'}',
                    color: kAdminWarn, icon: Icons.schedule_rounded),
                if (open.note.isNotEmpty) AdminBadge(open.note, color: kAdminAccent, icon: Icons.sticky_note_2_outlined),
              ]),
              const SizedBox(height: 6),
              Text('${ParkingService.expireAfter.inMinutes}분 동안 답이 없으면 \'응답 없음\'이 돼요.',
                  style: const TextStyle(color: kAdminMuted, fontSize: 13)),
            ]),
          ),
          const SizedBox(width: 12),
          OutlinedButton.icon(
            onPressed: () => _cancel(open),
            icon: const Icon(Icons.close_rounded, size: 18),
            label: const Text('요청 취소'),
          ),
        ]),
      );
    }
    return AdminPanel(
      icon: Icons.local_parking_rounded,
      title: '주차 자리 확인 요청',
      subtitle: '누르면 매장용 패드(방 0)에서 소리가 나고, 알바가 주차 자리를 보고 있음·없음으로 답해요.',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          controller: _note,
          enabled: !_sending,
          maxLength: ParkingService.maxText,
          decoration: const InputDecoration(
            labelText: '메모 (선택)',
            hintText: '예: 흰색 쏘나타 10분 뒤 도착해요',
            prefixIcon: Icon(Icons.sticky_note_2_outlined),
            border: OutlineInputBorder(),
          ),
          onSubmitted: (_) => _request(),
        ),
        const SizedBox(height: 4),
        SizedBox(
          height: 54,
          child: FilledButton.icon(
            onPressed: _sending ? null : _request,
            style: FilledButton.styleFrom(
              backgroundColor: kAdminAccent,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            icon: _sending
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.send_rounded),
            label: const Text('매장 패드에 물어보기', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          ),
        ),
      ]),
    );
  }

  /// 241차: 결과 표시 — 있음 초록·없음 빨강·기다림 노랑·응답 없음/취소 회색, 아이콘과 같이
  Widget _resultChip(ParkingRequest r, DateTime now) {
    final (color, icon) = switch (r.status) {
      'answered' => r.answer == 'no'
          ? (kAdminDanger, Icons.block_rounded)
          : r.answer == 'yes'
              ? (kAdminOk, Icons.check_circle_rounded)
              : (kAdminInfo, Icons.chat_bubble_outline_rounded),
      'cancelled' => (kAdminMuted, Icons.remove_circle_outline_rounded),
      _ => r.expired(now) ? (kAdminMuted, Icons.timer_off_outlined) : (kAdminWarn, Icons.hourglass_top_rounded),
    };
    // 274차: 배지엔 짧은 결과만(있음·없음·직접 답 …) — 알바가 직접 쓴 글은 가운데 칸에 전부 보임(예전엔 배지에서 잘렸음)
    final label = r.status == 'answered' ? (r.answerLabel.isNotEmpty ? r.answerLabel : '직접 답') : r.result(now);
    return AdminBadge(label, color: color, icon: icon);
  }

  /// 272차: 위 요약 한 줄 — 주차 차량(같은 구독) + 확인 요청(최근 30건 안에서, 따로 읽지 않음)
  Widget _topStats() {
    final now = DateTime.now();
    final today = kstDayStart(now);
    final cars = _cars ?? const <ParkedCar>[];
    final parked = cars.where((c) => c.parked(now)).length;
    final inToday = cars.where((c) => c.inAt != null && !c.inAt!.isBefore(today)).length;
    final outToday = cars.where((c) => c.gone(now) && c.leftAt(now) != null && !c.leftAt(now)!.isBefore(today)).length;
    final full = _spaces > 0 && parked >= _spaces;
    final reqs = (_recent ?? const <ParkingRequest>[])
        .where((r) => r.requestedAt != null && !r.requestedAt!.isBefore(today))
        .toList();
    final yes = reqs.where((r) => r.status == 'answered' && r.answer == 'yes').length;
    final no = reqs.where((r) => r.status == 'answered' && r.answer == 'no').length;
    final none = reqs.where((r) => r.expired(now)).length;
    return AdminStatRow(stats: [
      AdminStat(
        icon: Icons.directions_car_rounded,
        label: '지금 주차 중',
        value: _cars == null ? '…' : (_spaces > 0 ? '$parked / $_spaces칸' : '$parked대'),
        color: full ? kAdminDanger : kAdminAccent,
        note: '방 퇴실 10분 뒤 자동 출차', // 274차: 네 칸 모두 설명 줄을 둬서 높이를 맞춤
      ),
      AdminStat(
        icon: full ? Icons.block_rounded : Icons.local_parking_rounded,
        label: '남은 자리',
        value: _spaces == 0 ? '-' : (full ? '만차' : '${_spaces - parked}칸'),
        color: full ? kAdminDanger : kAdminOk,
        note: _spaces == 0 ? '칸 수는 매장 설정에서 정해요' : '전체 $_spaces칸',
      ),
      AdminStat(
        icon: Icons.login_rounded,
        label: '오늘 들어온 차',
        value: '$inToday대',
        color: kAdminInfo,
        note: '오늘 출차 $outToday대',
      ),
      AdminStat(
        icon: Icons.help_outline_rounded,
        label: '오늘 자리 확인 요청',
        value: '${reqs.length}건',
        color: kAdminWarn,
        note: reqs.isEmpty ? '아직 요청 없음' : '있음 $yes · 없음 $no${none > 0 ? ' · 응답 없음 $none' : ''}',
      ),
    ]);
  }

  /// 272차: 주차 현황 (칸 그림 + 차 카드) — 매장용 패드 [주차] 탭과 같은 그림
  Widget _carsCard() => AdminPanel(
        icon: Icons.directions_car_rounded,
        title: '주차 현황',
        subtitle: '우리 매장 자리에 주차한 손님 차예요. 매장용 패드 [주차] 탭에서도 같이 보고 고칠 수 있어요.',
        trailing: FilledButton.icon(
          onPressed: () => showParkedCarForm(context, by: 'web'),
          style: FilledButton.styleFrom(
            backgroundColor: kAdminAccent,
            minimumSize: const Size(0, 44),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          icon: const Icon(Icons.add_rounded),
          label: const Text('차 등록', style: TextStyle(fontWeight: FontWeight.bold)),
        ),
        child: ParkedCarsView(cars: _cars, spaces: _spaces, error: _carsError, by: 'web', showHeader: false),
      );

  Widget _recentCard() {
    final list = _recent;
    final now = DateTime.now();
    return AdminPanel(
      icon: Icons.history_rounded,
      title: '최근 확인 요청',
      subtitle: '최근 30건 · 답이 오면 바로 바뀌어요. 지난 기록은 위 [기록 내려받기]로.',
      child: list == null
          ? const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator()))
          : list.isEmpty
              ? const AdminEmpty(icon: Icons.local_parking_rounded, title: '아직 요청한 기록이 없어요')
              : _recentPage(list, now),
    );
  }

  /// 245차: 한 페이지 [_perPage]건 + 아래 ‹ 1 2 3 › (끝없이 길어지지 않게)
  Widget _recentPage(List<ParkingRequest> list, DateTime now) {
    final pages = (list.length + _perPage - 1) ~/ _perPage;
    final page = _page.clamp(0, pages - 1);
    final shown = list.skip(page * _perPage).take(_perPage).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < shown.length; i++) ...[
        if (i > 0) const Divider(height: 1, color: kAdminBorder),
        _recentRow(shown[i], now),
      ],
      if (pages > 1) ...[
        const Divider(height: 1, color: kAdminBorder),
        const SizedBox(height: 10),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          IconButton(
            tooltip: '앞 페이지',
            onPressed: page > 0 ? () => setState(() => _page = page - 1) : null,
            icon: const Icon(Icons.chevron_left_rounded),
          ),
          for (var p = 0; p < pages; p++)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: SizedBox(
                width: 36,
                height: 36,
                child: TextButton(
                  onPressed: p == page ? null : () => setState(() => _page = p),
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    backgroundColor: p == page ? kAdminAccent : null,
                    disabledBackgroundColor: kAdminAccent,
                    disabledForegroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: Text('${p + 1}', style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
            ),
          IconButton(
            tooltip: '다음 페이지',
            onPressed: page < pages - 1 ? () => setState(() => _page = page + 1) : null,
            icon: const Icon(Icons.chevron_right_rounded),
          ),
        ]),
        Center(
          child: Text('${page * _perPage + 1}~${page * _perPage + shown.length} / ${list.length}건',
              style: const TextStyle(fontSize: 12, color: kAdminMuted)),
        ),
      ],
    ]);
  }

  Widget _recentRow(ParkingRequest r, DateTime now) {
    final took = r.requestedAt != null && r.answeredAt != null ? r.answeredAt!.difference(r.requestedAt!).inMinutes : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 64,
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(color: kAdminAccentSoft, borderRadius: BorderRadius.circular(10)),
          child: Column(children: [
            Text(_hm(r.requestedAt), style: const TextStyle(fontWeight: FontWeight.w800, color: kAdminAccent)),
            Text(_md(r.requestedAt), style: const TextStyle(fontSize: 11.5, color: kAdminMuted)),
          ]),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(r.note.isEmpty ? '메모 없음' : r.note,
                style: TextStyle(
                    fontWeight: r.note.isEmpty ? FontWeight.normal : FontWeight.w600,
                    color: r.note.isEmpty ? Colors.black38 : Colors.black87)),
            // 274차: 알바가 직접 쓴 답 — 잘리지 않게 전부
            if (r.status == 'answered' && r.text.isNotEmpty) ...[
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
                decoration: BoxDecoration(color: kAdminPageBg, borderRadius: BorderRadius.circular(8)),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Icon(Icons.chat_bubble_outline_rounded, size: 14, color: kAdminMuted),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(r.text, style: const TextStyle(fontSize: 13.5, color: Colors.black87, height: 1.4)),
                  ),
                ]),
              ),
            ],
            if (r.status == 'answered') ...[
              const SizedBox(height: 4),
              Text(
                '${_hm(r.answeredAt)} 답함 · ${r.answeredBy == 'web' ? '관리자 웹' : '매장 패드'}${took == null ? '' : ' · $took분 걸림'}',
                style: const TextStyle(fontSize: 12, color: kAdminMuted),
              ),
            ],
          ]),
        ),
        const SizedBox(width: 12),
        _resultChip(r, now),
      ]),
    );
  }

  /// 272차: CSV 내려받기 — 머리의 [기록 내려받기] 버튼 창 (예전엔 큰 카드)
  Future<void> _openCsv() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
        final (from, to) = _range;
        final last = to.subtract(const Duration(milliseconds: 1));
        String day(DateTime t) => csvDateTime(t).substring(0, 10);
        Future<void> pick(String key) async {
          if (key == 'custom') {
            await _pickRange();
          } else {
            setState(() => _preset = key);
          }
          setD(() {});
        }

        Widget chip(String key, String label) => ChoiceChip(
              label: Text(label),
              selected: _preset == key,
              selectedColor: kAdminAccentSoft,
              onSelected: (_) => pick(key),
            );
        return AlertDialog(
          title: const Text('확인 요청 기록 내려받기', style: TextStyle(fontWeight: FontWeight.bold)),
          content: SizedBox(
            width: 440,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('엑셀·구글 시트에서 열 수 있는 CSV예요. 요청 시각·메모·결과·답한 시각·걸린 시간이 들어가요. '
                  '차량 번호는 개인정보라 넣지 않아요.',
                  style: TextStyle(color: kAdminMuted, fontSize: 13, height: 1.45)),
              const SizedBox(height: 16),
              Wrap(spacing: 8, runSpacing: 8, children: [
                chip('today', '오늘'),
                chip('7d', '최근 7일'),
                chip('30d', '최근 30일'),
                chip('custom', _preset == 'custom' && _custom != null ? '${day(from)} ~ ${day(last)}' : '기간 고르기'),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                const Icon(Icons.date_range_rounded, size: 18, color: kAdminMuted),
                const SizedBox(width: 6),
                Text('${day(from)} ~ ${day(last)}', style: const TextStyle(color: kAdminMuted)),
              ]),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('닫기')),
            FilledButton.icon(
              onPressed: _downloading
                  ? null
                  : () async {
                      setD(() {});
                      await _download();
                      if (ctx.mounted) Navigator.pop(ctx);
                    },
              style: FilledButton.styleFrom(backgroundColor: kAdminAccent),
              icon: const Icon(Icons.download_rounded),
              label: const Text('CSV 내려받기'),
            ),
          ],
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 1280; // 사이드바 빼고 두 칸이 들어갈 때 (245차: 최대 폭 없앰 — 오른쪽이 비지 않게)
    return Scaffold(
      backgroundColor: kAdminPageBg,
      body: Row(
        children: [
          AdminSidebar(currentScreen: 'parking', onNavigate: (s) => AdminSidebar.go(context, s)),
          Expanded(
            child: SingleChildScrollView(
              padding: adminPagePadding(context),
              child: Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: wide ? double.infinity : 820),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AdminPageHeader(
                        icon: Icons.local_parking_rounded,
                        title: '주차 관리',
                        subtitle: '주차한 손님 차를 기록하고, 알바에게 주차 자리가 있는지 물어봐요.',
                        actions: [
                          if (_on == true)
                            OutlinedButton.icon(
                              onPressed: _downloading ? null : _openCsv,
                              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                              icon: const Icon(Icons.download_rounded, size: 18),
                              label: const Text('기록 내려받기'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 22),
                      if (_on == null)
                        const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
                      else if (_on == false)
                        const AdminFeatureOff(
                          icon: Icons.local_parking_rounded,
                          title: '주차 관리가 꺼져 있어요',
                          message: '신청한 매장은 매장 설정 > 기능 사용에서 켤 수 있어요. 아직 신청하지 않았다면 고도리 운영자에게 신청해 주세요.',
                        )
                      else ...[
                        _topStats(),
                        if (wide)
                          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Expanded(flex: 3, child: _carsCard()),
                            const SizedBox(width: 16),
                            Expanded(flex: 2, child: Column(children: [_requestCard(), _recentCard()])),
                          ])
                        else ...[
                          _carsCard(),
                          _requestCard(),
                          _recentCard(),
                        ],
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

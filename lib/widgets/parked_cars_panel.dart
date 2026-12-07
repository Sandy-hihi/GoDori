import 'dart:async';

import 'package:flutter/material.dart';

import 'package:boardpad/services/parked_car_service.dart';
import 'package:boardpad/services/room_settings_service.dart';

/// 270차 주차 차량 기록 — 관리자 웹 '주차 관리'와 매장용 패드(방 0) [주차] 탭이 같이 씀
/// 272차 화면 정리: 주차 칸을 실제 자리처럼(빈 자리·찬 자리) + 차는 번호판 모양 카드 + 최근 출차는 접어 둠
///   [ParkedCarsPanel] 스스로 읽음(매장 패드) · [ParkedCarsView] 읽은 값만 그림(관리자 웹 — 화면 위 요약과 같은 구독)
///   [showParkedCarForm] 차 등록·고치기 창 (관리자 웹은 카드 머리의 [차 등록]에서 부름)
/// - 271차: 방이 퇴실하면 10분 뒤 자동 출차 — 그 10분 동안 '방 퇴실함 · HH:MM 자동 출차' + [취소]
/// [large] = 매장 패드(손가락으로 누르기 쉽게 글자·버튼 크게). 직원용이라 한국어만
const _navy = Color(0xFF1E2B3C);
const _green = Color(0xFF2E7D4F);
const _red = Color(0xFFC62828);
const _amber = Color(0xFFB7791F);
const _muted = Color(0xFF6B7280);
const _line = Color(0xFFE6E9EE);
const _soft = Color(0xFFF4F6F8);

String _hm(DateTime? t) => t == null
    ? '--:--'
    : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// '방금' · '25분' · '2시간 10분' · '1일 3시간'
String parkedDuration(DateTime? from, DateTime now) {
  if (from == null) return '방금';
  final d = now.difference(from);
  if (d.inMinutes < 1) return '방금';
  if (d.inHours < 1) return '${d.inMinutes}분';
  if (d.inDays < 1) return '${d.inHours}시간${d.inMinutes % 60 == 0 ? '' : ' ${d.inMinutes % 60}분'}';
  return '${d.inDays}일 ${d.inHours % 24}시간';
}

/// 주차 중인 차 (먼저 온 차 먼저)
List<ParkedCar> parkedNow(List<ParkedCar> all, DateTime now) =>
    all.where((c) => c.parked(now)).toList()..sort((a, b) => (a.inAt ?? now).compareTo(b.inAt ?? now));

/// 차 등록·고치기 창 → 저장했으면 true
Future<bool?> showParkedCarForm(BuildContext context, {ParkedCar? car, required String by, bool large = false}) async {
  final saved = await showDialog<bool>(context: context, builder: (_) => _CarForm(car: car, by: by, large: large));
  if (saved == true && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(car == null ? '주차 차량을 등록했어요.' : '고쳤어요.')));
  }
  return saved;
}

/// 매장용 패드: 스스로 읽고 그림 (머리 줄·[차 등록] 포함)
class ParkedCarsPanel extends StatefulWidget {
  const ParkedCarsPanel({super.key, required this.by, this.large = false});

  /// 'web' · 'pad' (누가 넣었는지 기록)
  final String by;
  final bool large;

  @override
  State<ParkedCarsPanel> createState() => _ParkedCarsPanelState();
}

class _ParkedCarsPanelState extends State<ParkedCarsPanel> {
  late final Stream<List<ParkedCar>> _cars = ParkedCarService.watchRecent();
  late final Stream<int> _spaces = ParkedCarService.watchSpaces();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<int>(
      stream: _spaces,
      builder: (context, spaceSnap) => StreamBuilder<List<ParkedCar>>(
        stream: _cars,
        builder: (context, snap) => ParkedCarsView(
          cars: snap.data,
          spaces: spaceSnap.data ?? 0,
          error: snap.hasError,
          by: widget.by,
          large: widget.large,
          showHeader: true,
        ),
      ),
    );
  }
}

/// 읽은 값으로 그림. [cars] null = 아직 읽는 중
class ParkedCarsView extends StatefulWidget {
  const ParkedCarsView({
    super.key,
    required this.cars,
    required this.spaces,
    required this.by,
    this.error = false,
    this.large = false,
    this.showHeader = true,
  });

  final List<ParkedCar>? cars;
  final int spaces;
  final bool error;
  final String by;
  final bool large;

  /// 'n / 칸 수' + [차 등록] 줄 (관리자 웹은 카드 머리·위 요약에 있어서 끔)
  final bool showHeader;

  @override
  State<ParkedCarsView> createState() => _ParkedCarsViewState();
}

class _ParkedCarsViewState extends State<ParkedCarsView> {
  Timer? _tick; // 'n분' 표시를 1분마다 다시 그림
  final Set<String> _busy = {};
  bool _showOuts = false;

  double get _f => widget.large ? 1.2 : 1.0; // 글자 크기 배율

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _snack(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _run(String id, Future<void> Function() f, String fail) async {
    if (_busy.contains(id)) return;
    setState(() => _busy.add(id));
    try {
      await f();
    } catch (e) {
      _snack('$fail ($e)');
    }
    if (mounted) setState(() => _busy.remove(id));
  }

  Future<void> _confirmRemove(ParkedCar c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('이 기록을 지울까요?', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Text('${c.plate} 기록이 바로 지워지고 되돌릴 수 없어요.\n차가 나간 거라면 [출차]를 눌러 주세요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('지우기'),
          ),
        ],
      ),
    );
    if (ok == true) await _run(c.id, () => ParkedCarService.remove(c.id), '지우지 못했어요.');
  }

  Widget _pill(String text, Color c, {IconData? icon}) => Container(
        padding: EdgeInsets.fromLTRB((icon == null ? 10 : 7) * _f, 3 * _f, 10 * _f, 3 * _f),
        decoration: BoxDecoration(color: c.withValues(alpha: 0.11), borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 13 * _f, color: c), SizedBox(width: 4 * _f)],
          Flexible(
            child: Text(text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: c, fontWeight: FontWeight.w700, fontSize: 12 * _f)),
          ),
        ]),
      );

  /// 번호판 모양
  Widget _plate(String plate, {bool onDark = false, double size = 18}) => Container(
        padding: EdgeInsets.symmetric(horizontal: 10 * _f, vertical: 4 * _f),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: onDark ? Colors.white : _navy, width: 1.6),
        ),
        child: Text(plate,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: size * _f, fontWeight: FontWeight.w800, color: _navy, letterSpacing: 0.6)),
      );

  Widget _header(int parked, int spaces) {
    final full = spaces > 0 && parked >= spaces;
    final color = full ? _red : _navy;
    return Padding(
      padding: EdgeInsets.only(bottom: 14 * _f),
      child: Row(children: [
        Expanded(
          child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 10, runSpacing: 4, children: [
            Text(spaces > 0 ? '$parked / $spaces칸' : '$parked대',
                style: TextStyle(fontSize: 24 * _f, fontWeight: FontWeight.w800, color: color)),
            if (full)
              _pill('만차', _red, icon: Icons.block_rounded)
            else if (spaces > 0)
              _pill('${spaces - parked}칸 남음', _green, icon: Icons.check_circle_rounded),
          ]),
        ),
        const SizedBox(width: 12),
        FilledButton.icon(
          onPressed: () => showParkedCarForm(context, by: widget.by, large: widget.large),
          style: FilledButton.styleFrom(
            backgroundColor: _navy,
            minimumSize: Size(0, widget.large ? 56 : 44),
            padding: EdgeInsets.symmetric(horizontal: widget.large ? 22 : 16),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          icon: Icon(Icons.add_rounded, size: 22 * _f),
          label: Text('차 등록', style: TextStyle(fontSize: 15 * _f, fontWeight: FontWeight.bold)),
        ),
      ]),
    );
  }

  /// 주차 칸 그림 — 찬 자리는 남색 + 번호판, 빈 자리는 옅은 칸. 칸 수를 넘긴 차는 빨간 테두리
  Widget _slots(List<ParkedCar> parked, int spaces, RoomNames names, DateTime now) {
    final n = parked.length > spaces ? parked.length : spaces;
    return Padding(
      padding: EdgeInsets.only(bottom: 16 * _f),
      child: LayoutBuilder(builder: (context, c) {
        const gap = 10.0;
        final minW = 118 * _f;
        final cols = ((c.maxWidth + gap) / (minW + gap)).floor().clamp(1, n);
        final w = (c.maxWidth - gap * (cols - 1)) / cols;
        return Wrap(spacing: gap, runSpacing: gap, children: [
          for (var i = 0; i < n; i++)
            SizedBox(
              width: w,
              height: 82 * _f,
              child: i < parked.length ? _slotFilled(i, parked[i], i >= spaces, names, now) : _slotEmpty(i),
            ),
        ]);
      }),
    );
  }

  Widget _slotLabel(int i, Color color) =>
      Text('${i + 1}', style: TextStyle(fontSize: 12 * _f, fontWeight: FontWeight.w800, color: color));

  Widget _slotEmpty(int i) => Container(
        padding: EdgeInsets.all(10 * _f),
        decoration: BoxDecoration(
          color: _soft,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _line, width: 1.5),
        ),
        child: Stack(children: [
          Positioned(left: 0, top: 0, child: _slotLabel(i, Colors.black26)),
          Center(
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.local_parking_rounded, size: 18 * _f, color: Colors.black26),
              const SizedBox(width: 4),
              Text('빈 자리', style: TextStyle(fontSize: 13 * _f, color: Colors.black38, fontWeight: FontWeight.w600)),
            ]),
          ),
        ]),
      );

  Widget _slotFilled(int i, ParkedCar c, bool over, RoomNames names, DateTime now) {
    final leaving = c.leaving(now);
    return Container(
      padding: EdgeInsets.all(10 * _f),
      decoration: BoxDecoration(
        color: leaving ? const Color(0xFF5A6675) : _navy,
        borderRadius: BorderRadius.circular(12),
        border: over ? Border.all(color: _red, width: 2.5) : null,
      ),
      child: Stack(children: [
        Positioned(left: 0, top: 0, child: _slotLabel(i, Colors.white54)),
        if (over)
          Positioned(
              right: 0,
              bottom: 0,
              child: Text('칸 초과', style: TextStyle(fontSize: 11 * _f, color: const Color(0xFFFFB4B4), fontWeight: FontWeight.w700))),
        Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(height: 6 * _f),
            _plate(c.plate, onDark: true, size: 14),
            SizedBox(height: 4 * _f),
            Text(
              leaving ? '${_hm(c.autoOutAt)} 출차 예정' : (c.room > 0 ? names.label(c.room) : parkedDuration(c.inAt, now)),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5 * _f, color: Colors.white70),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _info(IconData icon, String text) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 15 * _f, color: _muted),
        SizedBox(width: 4 * _f),
        Text(text, style: TextStyle(fontSize: 13 * _f, color: Colors.black87, fontWeight: FontWeight.w600)),
      ]);

  /// 주차 중인 차 한 대 카드
  Widget _card(ParkedCar c, RoomNames names, DateTime now) {
    final busy = _busy.contains(c.id);
    final leaving = c.leaving(now);
    final stale = c.stale(now);
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: leaving || stale ? _amber.withValues(alpha: 0.55) : _line, width: leaving || stale ? 1.5 : 1),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: EdgeInsets.fromLTRB(14 * _f, 12 * _f, 4 * _f, 0),
          child: Row(children: [
            Flexible(child: _plate(c.plate)),
            const Spacer(),
            PopupMenuButton<String>(
              tooltip: '더 보기',
              iconSize: 20 * _f,
              enabled: !busy,
              onSelected: (v) =>
                  v == 'edit' ? showParkedCarForm(context, car: c, by: widget.by, large: widget.large) : _confirmRemove(c),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: ListTile(leading: Icon(Icons.edit_outlined), title: Text('고치기'))),
                PopupMenuItem(
                    value: 'remove',
                    child: ListTile(leading: Icon(Icons.delete_outline, color: _red), title: Text('잘못 넣은 기록 지우기'))),
              ],
            ),
          ]),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(14 * _f, 10 * _f, 14 * _f, 0),
          child: Wrap(spacing: 14 * _f, runSpacing: 6 * _f, children: [
            _info(Icons.meeting_room_outlined, c.room > 0 ? names.label(c.room) : '방 없음'),
            _info(Icons.group_outlined, c.people > 0 ? '${c.people}명' : '-'),
            _info(Icons.schedule_rounded, '${_hm(c.inAt)} · ${parkedDuration(c.inAt, now)}'),
          ]),
        ),
        if (c.note.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(14 * _f, 8 * _f, 14 * _f, 0),
            child: Text(c.note,
                maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13 * _f, color: _muted)),
          ),
        if (leaving)
          Container(
            margin: EdgeInsets.fromLTRB(10 * _f, 10 * _f, 10 * _f, 0),
            padding: EdgeInsets.fromLTRB(10 * _f, 4 * _f, 4 * _f, 4 * _f),
            decoration: BoxDecoration(color: _amber.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(10)),
            child: Row(children: [
              Icon(Icons.logout_rounded, size: 16 * _f, color: _amber),
              SizedBox(width: 6 * _f),
              Expanded(
                child: Text('방 퇴실 · ${_hm(c.autoOutAt)} 자동 출차',
                    style: TextStyle(fontSize: 12.5 * _f, color: _amber, fontWeight: FontWeight.w700)),
              ),
              TextButton(
                onPressed: busy ? null : () => _run(c.id, () => ParkedCarService.undoOut(c.id), '취소하지 못했어요.'),
                child: Text('취소', style: TextStyle(fontSize: 12.5 * _f)),
              ),
            ]),
          )
        else if (stale)
          Padding(
            padding: EdgeInsets.fromLTRB(10 * _f, 10 * _f, 10 * _f, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: _pill('오래됐어요 — 나간 차면 [출차]', _amber, icon: Icons.warning_amber_rounded),
            ),
          ),
        Padding(
          padding: EdgeInsets.all(10 * _f),
          child: SizedBox(
            height: widget.large ? 50 : 40,
            child: FilledButton.icon(
              onPressed: busy ? null : () => _run(c.id, () => ParkedCarService.checkOut(c.id), '출차 처리하지 못했어요.'),
              style: FilledButton.styleFrom(
                backgroundColor: _green,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              icon: busy
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : Icon(Icons.logout_rounded, size: 18 * _f),
              label: Text('출차', style: TextStyle(fontSize: 15 * _f, fontWeight: FontWeight.bold)),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _cards(List<ParkedCar> parked, RoomNames names, DateTime now) => LayoutBuilder(builder: (context, c) {
        const gap = 12.0;
        final minW = 250 * _f;
        final cols = ((c.maxWidth + gap) / (minW + gap)).floor().clamp(1, 4);
        final w = (c.maxWidth - gap * (cols - 1)) / cols;
        return Wrap(spacing: gap, runSpacing: gap, children: [
          for (final car in parked)
            SizedBox(width: w, child: _card(car, names, now)),
        ]);
      });

  Widget _empty() => Container(
        padding: EdgeInsets.symmetric(vertical: 26 * _f, horizontal: 16),
        decoration: BoxDecoration(color: _soft, borderRadius: BorderRadius.circular(14)),
        child: Column(children: [
          Icon(Icons.directions_car_outlined, size: 34 * _f, color: Colors.black26),
          SizedBox(height: 8 * _f),
          Text('지금 주차 중인 차가 없어요',
              style: TextStyle(fontSize: 15 * _f, fontWeight: FontWeight.w700, color: Colors.black54)),
          SizedBox(height: 2 * _f),
          Text('손님이 차를 대면 [차 등록]을 눌러 주세요.', style: TextStyle(fontSize: 13 * _f, color: Colors.black38)),
        ]),
      );

  Widget _outs(List<ParkedCar> outs, DateTime now) {
    final shown = outs.take(8).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => setState(() => _showOuts = !_showOuts),
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 8 * _f),
          child: Row(children: [
            Icon(_showOuts ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 20 * _f, color: _muted),
            SizedBox(width: 4 * _f),
            Text('최근 출차 ${outs.length}대',
                style: TextStyle(fontSize: 13.5 * _f, fontWeight: FontWeight.w700, color: _muted)),
            const Spacer(),
            Text(_showOuts ? '접기' : '펼치기', style: TextStyle(fontSize: 12.5 * _f, color: _muted)),
          ]),
        ),
      ),
      if (_showOuts)
        for (final c in shown) _outRow(c, now),
    ]);
  }

  Widget _outRow(ParkedCar c, DateTime now) {
    final busy = _busy.contains(c.id);
    final left = c.leftAt(now);
    return Container(
      margin: EdgeInsets.only(bottom: 6 * _f),
      padding: EdgeInsets.fromLTRB(12 * _f, 6 * _f, 4 * _f, 6 * _f),
      decoration: BoxDecoration(color: _soft, borderRadius: BorderRadius.circular(10)),
      child: Row(children: [
        Text(c.plate, style: TextStyle(fontSize: 13.5 * _f, fontWeight: FontWeight.w800, color: _navy)),
        SizedBox(width: 10 * _f),
        Expanded(
          child: Text(
            '${_hm(c.inAt)} ~ ${_hm(left)}${left == null ? '' : ' (${left.month}/${left.day})'}',
            style: TextStyle(fontSize: 13 * _f, color: _muted),
          ),
        ),
        // Row 안이라 _pill(Flexible 포함) 대신 글자만
        if (!c.out) ...[Text('자동', style: TextStyle(fontSize: 12 * _f, color: _muted, fontWeight: FontWeight.w700)), SizedBox(width: 4 * _f)],
        TextButton(
          onPressed: busy ? null : () => _run(c.id, () => ParkedCarService.undoOut(c.id), '되돌리지 못했어요.'),
          child: Text('되돌리기', style: TextStyle(fontSize: 13 * _f)),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    if (widget.error) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text('주차 차량 기록을 읽지 못했어요. 보안 규칙(배포 5번)이 아직 배포되지 않았을 수 있어요.',
            style: TextStyle(color: _red, fontSize: 14 * _f)),
      );
    }
    final all = widget.cars;
    if (all == null) {
      return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
    }
    final parked = parkedNow(all, now);
    final outs = all.where((c) => c.gone(now)).toList()
      ..sort((a, b) => (b.leftAt(now) ?? now).compareTo(a.leftAt(now) ?? now));
    return RoomNamesBuilder(
      builder: (context, names) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (widget.showHeader) _header(parked.length, widget.spaces),
        if (widget.spaces > 0) _slots(parked, widget.spaces, names, now),
        if (parked.isEmpty) _empty() else _cards(parked, names, now),
        if (outs.isNotEmpty) ...[SizedBox(height: 10 * _f), _outs(outs, now)],
        SizedBox(height: 10 * _f),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.info_outline_rounded, size: 14 * _f, color: Colors.black38),
          SizedBox(width: 6 * _f),
          Expanded(
            child: Text(
              '방을 정해 두면 그 방이 퇴실(포스 테이블 비움·방 비우기)하고 10분 뒤 자동으로 출차돼요. '
              '차량 번호는 출차 7일 뒤(출차가 안 되면 30일 뒤) 자동으로 지워져요.',
              style: TextStyle(fontSize: 12 * _f, color: Colors.black38, height: 1.45),
            ),
          ),
        ]),
      ]),
    );
  }
}

/// 차 등록·고치기 창
class _CarForm extends StatefulWidget {
  const _CarForm({this.car, required this.by, required this.large});
  final ParkedCar? car;
  final String by;
  final bool large;

  @override
  State<_CarForm> createState() => _CarFormState();
}

class _CarFormState extends State<_CarForm> {
  late final _plate = TextEditingController(text: widget.car?.plate ?? '');
  late final _note = TextEditingController(text: widget.car?.note ?? '');
  late int _room = widget.car?.room ?? 0;
  late int _people = widget.car?.people ?? 0;
  int _roomCount = RoomSettingsService.defaultCount;
  bool _saving = false;
  String? _error;

  double get _f => widget.large ? 1.2 : 1.0;

  @override
  void initState() {
    super.initState();
    RoomSettingsService.loadCount().then((n) {
      if (mounted) setState(() => _roomCount = n);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _plate.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    if (ParkedCarService.cleanPlate(_plate.text).length < 2) {
      setState(() => _error = '차량 번호를 써 주세요. (예: 12가3456 — 뒤 4자리만 써도 돼요)');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final car = widget.car;
      if (car == null) {
        await ParkedCarService.add(plate: _plate.text, room: _room, people: _people, note: _note.text, by: widget.by);
      } else {
        await ParkedCarService.edit(car.id,
            plate: _plate.text, room: _room, people: _people, note: _note.text, roomChanged: _room != car.room);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '저장하지 못했어요. 인터넷 연결이나 보안 규칙(배포 5번)을 확인해 주세요. ($e)';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final rooms = _roomCount.clamp(1, RoomSettingsService.maxCount);
    // 예전 방 번호가 지금 방 개수보다 크면 목록에 같이 둠 (고치기 창이 깨지지 않게)
    final roomItems = {0, for (var n = 1; n <= rooms; n++) n, _room}.toList()..sort();
    return AlertDialog(
      title: Text(widget.car == null ? '주차 차량 등록' : '주차 차량 고치기',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20 * _f)),
      content: SizedBox(
        width: 420 * _f,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(
              controller: _plate,
              autofocus: true,
              enabled: !_saving,
              maxLength: ParkedCarService.maxPlate,
              style: TextStyle(fontSize: 20 * _f, fontWeight: FontWeight.w700),
              decoration: const InputDecoration(
                labelText: '차량 번호',
                hintText: '예: 12가3456',
                prefixIcon: Icon(Icons.directions_car_outlined),
                border: OutlineInputBorder(),
              ),
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: 8),
            RoomNamesBuilder(
              builder: (context, names) => DropdownButtonFormField<int>(
                key: ValueKey(roomItems.length), // 방 개수를 읽은 뒤 목록이 바뀌면 다시 그림
                initialValue: _room,
                decoration: const InputDecoration(
                  labelText: '방',
                  helperText: '방을 정해 두면 그 방이 퇴실하고 10분 뒤 자동으로 출차돼요',
                  prefixIcon: Icon(Icons.meeting_room_outlined),
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final n in roomItems)
                    DropdownMenuItem(value: n, child: Text(n == 0 ? '정하지 않음' : names.label(n))),
                ],
                onChanged: _saving ? null : (v) => setState(() => _room = v ?? 0),
              ),
            ),
            const SizedBox(height: 16),
            Row(children: [
              const Icon(Icons.group_outlined, color: _muted),
              const SizedBox(width: 10),
              Text('인원', style: TextStyle(fontSize: 16 * _f)),
              const Spacer(),
              IconButton.outlined(
                iconSize: 22 * _f,
                onPressed: _saving || _people <= 0 ? null : () => setState(() => _people--),
                icon: const Icon(Icons.remove_rounded),
              ),
              SizedBox(
                width: 72 * _f,
                child: Text(_people == 0 ? '-' : '$_people명',
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 18 * _f, fontWeight: FontWeight.bold)),
              ),
              IconButton.outlined(
                iconSize: 22 * _f,
                onPressed: _saving || _people >= ParkedCarService.maxPeople ? null : () => setState(() => _people++),
                icon: const Icon(Icons.add_rounded),
              ),
            ]),
            const SizedBox(height: 16),
            TextField(
              controller: _note,
              enabled: !_saving,
              maxLength: ParkedCarService.maxNote,
              decoration: const InputDecoration(
                labelText: '메모 (선택)',
                hintText: '예: 흰색 SUV, 2시간 이용 예정',
                prefixIcon: Icon(Icons.sticky_note_2_outlined),
                border: OutlineInputBorder(),
              ),
            ),
            if (_error != null)
              Text(_error!, style: const TextStyle(color: _red, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: Text('취소', style: TextStyle(fontSize: 15 * _f)),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          style: FilledButton.styleFrom(backgroundColor: _navy, minimumSize: Size(96, 44 * _f)),
          child: _saving
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : Text(widget.car == null ? '등록' : '저장', style: TextStyle(fontSize: 15 * _f, fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}

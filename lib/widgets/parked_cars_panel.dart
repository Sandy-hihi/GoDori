import 'dart:async';

import 'package:flutter/material.dart';

import 'package:boardpad/services/parked_car_service.dart';
import 'package:boardpad/services/room_settings_service.dart';

/// 270차 주차 차량 기록 — 관리자 웹 '주차 관리'와 매장용 패드(방 0) [주차] 탭이 같이 씀
/// - 위: '주차 중 n / 칸 수' (칸 수는 매장 설정) + [차 등록]
/// - 주차 중인 차: 차량 번호 · 방 · 인원 · 들어온 시각 · 메모 → [출차] / 고치기 / 지우기
/// - 최근 출차 몇 대: [되돌리기] (잘못 눌렀을 때)
/// - 271차: 방이 퇴실하면 10분 뒤 자동 출차 — 그 10분 동안 '퇴실함 · HH:MM 자동 출차' + [취소](손님이 아직 있으면)
/// [large] = 매장 패드(손가락으로 누르기 쉽게 글자·버튼 크게). 직원용이라 한국어만
class ParkedCarsPanel extends StatefulWidget {
  const ParkedCarsPanel({super.key, required this.by, this.large = false});

  /// 'web' · 'pad' (누가 넣었는지 기록)
  final String by;
  final bool large;

  @override
  State<ParkedCarsPanel> createState() => _ParkedCarsPanelState();
}

const _navy = Color(0xFF1E2B3C);
const _green = Color(0xFF2E9E5B);
const _red = Color(0xFFE53935);
const _amber = Color(0xFFB7791F);
const _muted = Color(0xFF6B7684);

String _hm(DateTime? t) => t == null
    ? '--:--'
    : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// '방금' · '25분' · '2시간 10분' · '1일 3시간'
String _dur(DateTime? from, DateTime now) {
  if (from == null) return '방금';
  final d = now.difference(from);
  if (d.inMinutes < 1) return '방금';
  if (d.inHours < 1) return '${d.inMinutes}분';
  if (d.inDays < 1) return '${d.inHours}시간${d.inMinutes % 60 == 0 ? '' : ' ${d.inMinutes % 60}분'}';
  return '${d.inDays}일 ${d.inHours % 24}시간';
}

class _ParkedCarsPanelState extends State<ParkedCarsPanel> {
  late final Stream<List<ParkedCar>> _cars = ParkedCarService.watchRecent();
  late final Stream<int> _spaces = ParkedCarService.watchSpaces();
  int _roomCount = RoomSettingsService.defaultCount;
  Timer? _tick; // 'n분' 표시를 1분마다 다시 그림
  final Set<String> _busy = {};

  double get _f => widget.large ? 1.25 : 1.0; // 글자 크기 배율

  @override
  void initState() {
    super.initState();
    RoomSettingsService.loadCount().then((n) {
      if (mounted) setState(() => _roomCount = n);
    }).catchError((_) {});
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

  Future<void> _openForm([ParkedCar? car]) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _CarForm(car: car, by: widget.by, roomCount: _roomCount, large: widget.large),
    );
    if (saved == true) _snack(car == null ? '주차 차량을 등록했어요.' : '고쳤어요.');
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

  Widget _header(int parked, int spaces) {
    final full = spaces > 0 && parked >= spaces;
    final color = full ? _red : (parked > 0 ? _navy : _green);
    return Row(children: [
      Expanded(
        child: Wrap(crossAxisAlignment: WrapCrossAlignment.end, spacing: 8, runSpacing: 4, children: [
          Text('주차 중', style: TextStyle(fontSize: 15 * _f, color: _muted, fontWeight: FontWeight.w600)),
          Text(spaces > 0 ? '$parked / $spaces칸' : '$parked대',
              style: TextStyle(fontSize: 24 * _f, fontWeight: FontWeight.w800, color: color)),
          if (full)
            _pill('만차', _red)
          else if (spaces > 0)
            _pill('${spaces - parked}칸 남음', _green),
          if (spaces == 0)
            Text('칸 수는 매장 설정에서 정할 수 있어요',
                style: TextStyle(fontSize: 12 * _f, color: Colors.black38)),
        ]),
      ),
      const SizedBox(width: 12),
      FilledButton.icon(
        onPressed: () => _openForm(),
        style: FilledButton.styleFrom(
          backgroundColor: _navy,
          minimumSize: Size(0, widget.large ? 56 : 44),
          padding: EdgeInsets.symmetric(horizontal: widget.large ? 22 : 16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        icon: Icon(Icons.add_rounded, size: 22 * _f),
        label: Text('차 등록', style: TextStyle(fontSize: 15 * _f, fontWeight: FontWeight.bold)),
      ),
    ]);
  }

  Widget _pill(String text, Color c) => Container(
        padding: EdgeInsets.symmetric(horizontal: 10 * _f, vertical: 3 * _f),
        decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
        child: Text(text, style: TextStyle(color: c, fontWeight: FontWeight.w700, fontSize: 12.5 * _f)),
      );

  Widget _carRow(ParkedCar c, RoomNames names, DateTime now) {
    final busy = _busy.contains(c.id);
    final info = [
      if (c.room > 0) names.label(c.room),
      if (c.people > 0) '${c.people}명',
      '${_hm(c.inAt)} 들어옴 · ${_dur(c.inAt, now)}',
    ].join(' · ');
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 10 * _f),
      child: Row(children: [
        Container(
          padding: EdgeInsets.symmetric(horizontal: 12 * _f, vertical: 8 * _f),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _navy, width: 1.6),
          ),
          child: Text(c.plate,
              style: TextStyle(fontSize: 17 * _f, fontWeight: FontWeight.w800, color: _navy, letterSpacing: 0.5)),
        ),
        SizedBox(width: 14 * _f),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(info, style: TextStyle(fontSize: 13.5 * _f, color: Colors.black87, fontWeight: FontWeight.w600)),
            if (c.note.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(c.note, style: TextStyle(fontSize: 13 * _f, color: _muted)),
            ],
            if (c.leaving(now)) ...[
              const SizedBox(height: 4),
              Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, children: [
                _pill('방 퇴실함 · ${_hm(c.autoOutAt)} 자동 출차', _amber),
                TextButton(
                  onPressed: busy ? null : () => _run(c.id, () => ParkedCarService.undoOut(c.id), '취소하지 못했어요.'),
                  child: Text('자동 출차 취소', style: TextStyle(fontSize: 12.5 * _f)),
                ),
              ]),
            ],
            if (c.stale(now)) ...[
              const SizedBox(height: 4),
              _pill('오래됐어요 — 차가 나갔으면 [출차]를 눌러 주세요', _amber),
            ],
          ]),
        ),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: busy ? null : () => _run(c.id, () => ParkedCarService.checkOut(c.id), '출차 처리하지 못했어요.'),
          style: FilledButton.styleFrom(
            backgroundColor: _green,
            minimumSize: Size(widget.large ? 88 : 70, widget.large ? 52 : 40),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          child: busy
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : Text('출차', style: TextStyle(fontSize: 15 * _f, fontWeight: FontWeight.bold)),
        ),
        PopupMenuButton<String>(
          tooltip: '더 보기',
          iconSize: 22 * _f,
          enabled: !busy,
          onSelected: (v) => v == 'edit' ? _openForm(c) : _confirmRemove(c),
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'edit', child: ListTile(leading: Icon(Icons.edit_outlined), title: Text('고치기'))),
            PopupMenuItem(
                value: 'remove',
                child: ListTile(leading: Icon(Icons.delete_outline, color: _red), title: Text('잘못 넣은 기록 지우기'))),
          ],
        ),
      ]),
    );
  }

  Widget _outRow(ParkedCar c, DateTime now) {
    final busy = _busy.contains(c.id);
    final left = c.leftAt(now);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 4 * _f),
      child: Row(children: [
        Icon(Icons.logout_rounded, size: 16 * _f, color: Colors.black38),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
              '${c.plate} · ${_hm(c.inAt)}~${_hm(left)}${left == null ? '' : ' (${left.month}/${left.day})'}${c.out ? '' : ' · 자동'}',
              style: TextStyle(fontSize: 13 * _f, color: _muted)),
        ),
        TextButton(
          onPressed: busy ? null : () => _run(c.id, () => ParkedCarService.undoOut(c.id), '되돌리지 못했어요.'),
          child: Text('되돌리기', style: TextStyle(fontSize: 13 * _f)),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<int>(
      stream: _spaces,
      builder: (context, spaceSnap) => StreamBuilder<List<ParkedCar>>(
        stream: _cars,
        builder: (context, snap) {
          final now = DateTime.now();
          if (snap.hasError) {
            return Padding(
              padding: const EdgeInsets.all(16),
              child: Text('주차 차량 기록을 읽지 못했어요. 보안 규칙(배포 5번)이 아직 배포되지 않았을 수 있어요.',
                  style: TextStyle(color: _red, fontSize: 14 * _f)),
            );
          }
          if (!snap.hasData) {
            return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
          }
          final all = snap.data!;
          final parked = all.where((c) => c.parked(now)).toList()
            ..sort((a, b) => (a.inAt ?? now).compareTo(b.inAt ?? now)); // 먼저 온 차 먼저
          final outs = all.where((c) => c.gone(now)).toList()
            ..sort((a, b) => (b.leftAt(now) ?? now).compareTo(a.leftAt(now) ?? now));
          return RoomNamesBuilder(
            builder: (context, names) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _header(parked.length, spaceSnap.data ?? 0),
              SizedBox(height: 10 * _f),
              if (parked.isEmpty)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 18 * _f),
                  child: Text('지금 주차 중인 차가 없어요. 손님이 차를 대면 [차 등록]을 눌러 주세요.',
                      style: TextStyle(fontSize: 14 * _f, color: Colors.black45)),
                )
              else
                for (var i = 0; i < parked.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  _carRow(parked[i], names, now),
                ],
              if (outs.isNotEmpty) ...[
                const Divider(height: 20),
                Text('최근 출차', style: TextStyle(fontSize: 13 * _f, fontWeight: FontWeight.w700, color: _muted)),
                for (final c in outs.take(5)) _outRow(c, now),
              ],
              SizedBox(height: 8 * _f),
              Text('방을 정해 두면 그 방이 퇴실(포스 테이블 비움·방 비우기)하고 10분 뒤 자동으로 출차돼요. '
                  '차량 번호는 개인정보라 출차 7일 뒤(출차가 안 되면 30일 뒤) 자동으로 지워져요.',
                  style: TextStyle(fontSize: 12 * _f, color: Colors.black38)),
            ]),
          );
        },
      ),
    );
  }
}

/// 차 등록·고치기 창
class _CarForm extends StatefulWidget {
  const _CarForm({this.car, required this.by, required this.roomCount, required this.large});
  final ParkedCar? car;
  final String by;
  final int roomCount;
  final bool large;

  @override
  State<_CarForm> createState() => _CarFormState();
}

class _CarFormState extends State<_CarForm> {
  late final _plate = TextEditingController(text: widget.car?.plate ?? '');
  late final _note = TextEditingController(text: widget.car?.note ?? '');
  late int _room = widget.car?.room ?? 0;
  late int _people = widget.car?.people ?? 0;
  bool _saving = false;
  String? _error;

  double get _f => widget.large ? 1.2 : 1.0;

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
    final rooms = widget.roomCount.clamp(1, RoomSettingsService.maxCount);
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
                initialValue: _room,
                decoration: const InputDecoration(
                  labelText: '방',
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

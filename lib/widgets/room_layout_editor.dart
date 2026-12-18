import 'package:flutter/material.dart';

import 'package:boardpad/services/room_layout_service.dart';
import 'package:boardpad/services/room_settings_service.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_page.dart' show kAdminBorder;
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';

/// 430차: 방 현황판 배치 편집기 — 구역(페이지)마다 방 카드를 끌어서 옮기고, 오른쪽 아래 모서리를 끌어 크기를 바꿈(PPT 도형처럼).
/// 칸 단위([kLayoutW]×[kLayoutH])에 맞춰 붙음. 결과: 저장 → RoomLayout, '방 번호 순서로' → [RoomLayoutEditorResult.reset]
class RoomLayoutEditorResult {
  final RoomLayout? layout; // null + reset = 배치 지우기
  final bool reset;
  const RoomLayoutEditorResult(this.layout, {this.reset = false});
}

Future<RoomLayoutEditorResult?> showRoomLayoutEditor(BuildContext context, {required List<int> rooms, RoomLayout? layout}) =>
    showDialog<RoomLayoutEditorResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => Dialog.fullscreen(child: _RoomLayoutEditor(rooms: rooms, layout: layout)),
    );

class _RoomLayoutEditor extends StatefulWidget {
  final List<int> rooms;
  final RoomLayout? layout;
  const _RoomLayoutEditor({required this.rooms, this.layout});

  @override
  State<_RoomLayoutEditor> createState() => _RoomLayoutEditorState();
}

class _RoomLayoutEditorState extends State<_RoomLayoutEditor> {
  late List<LayoutZone> _zones;
  int _zi = 0; // 지금 고른 구역
  int? _sel; // 고른 방
  final Map<int, Offset> _move = {}; // 끄는 중(칸 단위, 소수)
  final Map<int, Offset> _size = {};
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    _zones = widget.layout?.zones.map((z) => z.copyWith(items: [...z.items])).toList() ?? [const LayoutZone('z0', '기본홀', [])];
    if (_zones.isEmpty) _zones = [const LayoutZone('z0', '기본홀', [])];
  }

  LayoutZone get _zone => _zones[_zi];
  Set<int> get _placed => {for (final z in _zones) for (final i in z.items) i.room};
  List<int> get _free => [for (final r in widget.rooms) if (!_placed.contains(r)) r];

  void _setItems(List<LayoutItem> items) {
    _zones[_zi] = _zone.copyWith(items: items);
    _dirty = true;
  }

  bool _overlaps(int x, int y, int w, int h, List<LayoutItem> items) =>
      items.any((i) => x < i.x + i.w && i.x < x + w && y < i.y + i.h && i.y < y + h);

  /// 빈 자리 찾기 (위에서부터, 왼쪽부터)
  LayoutItem _spot(int room, List<LayoutItem> items, {int w = 8, int h = 6}) {
    for (var y = 0; y + h <= kLayoutH; y++) {
      for (var x = 0; x + w <= kLayoutW; x++) {
        if (!_overlaps(x, y, w, h, items)) return LayoutItem(room, x, y, w, h);
      }
    }
    return LayoutItem(room, 0, 0, w, h);
  }

  void _add(int room) => setState(() {
        _setItems([..._zone.items, _spot(room, _zone.items)]);
        _sel = room;
      });

  void _addAll() => setState(() {
        final items = [..._zone.items];
        for (final r in _free) {
          items.add(_spot(r, items, w: 7, h: 6));
        }
        _setItems(items);
      });

  void _remove(int room) => setState(() {
        _setItems([for (final i in _zone.items) if (i.room != room) i]);
        _sel = null;
      });

  Future<String?> _askName(String title, String initial) async {
    final c = TextEditingController(text: initial);
    // (컨트롤러는 닫히는 애니메이션 동안에도 쓰여서 바로 dispose하지 않음 — GC가 정리)
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: c, autofocus: true, maxLength: 20, decoration: const InputDecoration(hintText: '예: 기본홀, 2층, 카운터')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('닫기')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('확인')),
        ],
      ),
      );
    return v == null || v.isEmpty ? null : v;
  }

  Future<void> _addZone() async {
    final name = await _askName('구역 추가', '구역 ${_zones.length + 1}');
    if (name == null) return;
    setState(() {
      _zones.add(LayoutZone('z${DateTime.now().millisecondsSinceEpoch}', name, const []));
      _zi = _zones.length - 1;
      _sel = null;
      _dirty = true;
    });
  }

  Future<void> _renameZone() async {
    final name = await _askName('구역 이름', _zone.name);
    if (name == null) return;
    setState(() {
      _zones[_zi] = _zone.copyWith(name: name);
      _dirty = true;
    });
  }

  void _deleteZone() => setState(() {
        _zones.removeAt(_zi);
        if (_zones.isEmpty) _zones = [const LayoutZone('z0', '기본홀', [])];
        _zi = 0;
        _sel = null;
        _dirty = true;
      });

  Future<bool> _ask(String title, String body, String yes) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('닫기')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(yes)),
        ],
      ),
    );
    return ok == true;
  }

  Future<bool> _confirmLeave() async {
    if (!_dirty) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('저장하지 않고 닫을까요?'),
        content: const Text('바꾼 배치가 사라져요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('머물기')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('닫기')),
        ],
      ),
    );
    return ok == true;
  }

  // ───────────────────────── 캔버스 ─────────────────────────
  Widget _canvas() => LayoutBuilder(builder: (context, c) {
        // 16:10 칸판을 화면에 맞춤
        final unit = (c.maxWidth / kLayoutW).clamp(0.0, c.maxHeight / kLayoutH);
        final w = unit * kLayoutW;
        final h = unit * kLayoutH;
        return Center(
          child: GestureDetector(
            onTap: () => setState(() => _sel = null),
            child: Container(
              width: w,
              height: h,
              decoration: BoxDecoration(color: Colors.white, border: Border.all(color: kAdminBorder)),
              child: Stack(children: [
                Positioned.fill(child: CustomPaint(painter: _GridPainter(unit))),
                for (final it in _zone.items) _item(it, unit),
              ]),
            ),
          ),
        );
      });

  Widget _item(LayoutItem it, double unit) {
    final mv = _move[it.room] ?? Offset.zero;
    final sz = _size[it.room] ?? Offset.zero;
    final x = (it.x + mv.dx).clamp(0.0, (kLayoutW - it.w).toDouble());
    final y = (it.y + mv.dy).clamp(0.0, (kLayoutH - it.h).toDouble());
    final w = (it.w + sz.dx).clamp(2.0, kLayoutW - x);
    final h = (it.h + sz.dy).clamp(2.0, kLayoutH - y);
    final sel = _sel == it.room;
    void commit() => setState(() {
          final next = it.copyWith(x: x.round(), y: y.round(), w: w.round(), h: h.round()).clamped();
          _setItems([for (final i in _zone.items) i.room == it.room ? next : i]);
          _move.remove(it.room);
          _size.remove(it.room);
        });
    return Positioned(
      left: x * unit,
      top: y * unit,
      width: w * unit,
      height: h * unit,
      child: GestureDetector(
        onTap: () => setState(() => _sel = it.room),
        onPanStart: (_) => setState(() => _sel = it.room),
        onPanUpdate: (d) => setState(() => _move[it.room] = (_move[it.room] ?? Offset.zero) + d.delta / unit),
        onPanEnd: (_) => commit(),
        child: Container(
          margin: EdgeInsets.all(unit * 0.15),
          decoration: BoxDecoration(
            color: sel ? kAdminAccentSoft : const Color(0xFFF7F8FA),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: sel ? kAdminAccent : Colors.black26, width: sel ? 2 : 1),
          ),
          child: Stack(children: [
            Center(
              child: FittedBox(
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Text(RoomNamesService.current.label(it.room), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                ),
              ),
            ),
            if (sel)
              Positioned(
                top: 0,
                right: 0,
                child: IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: '배치에서 빼기',
                  onPressed: () => _remove(it.room),
                  icon: const Icon(Icons.close, size: 18),
                ),
              ),
            // 오른쪽 아래 모서리를 끌어 크기 바꾸기
            Positioned(
              right: 0,
              bottom: 0,
              child: GestureDetector(
                onPanStart: (_) => setState(() => _sel = it.room),
                onPanUpdate: (d) => setState(() => _size[it.room] = (_size[it.room] ?? Offset.zero) + d.delta / unit),
                onPanEnd: (_) => commit(),
                child: MouseRegion(
                  cursor: SystemMouseCursors.resizeDownRight,
                  child: Container(
                    width: 22,
                    height: 22,
                    alignment: Alignment.bottomRight,
                    child: Icon(Icons.open_in_full, size: 16, color: sel ? kAdminAccent : Colors.black38),
                  ),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final free = _free;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmLeave() && context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
      backgroundColor: const Color(0xFFF4F6F8),
      appBar: AppBar(
        backgroundColor: kAdminAccent,
        foregroundColor: Colors.white,
        title: const Text('방 배치 바꾸기', style: TextStyle(fontWeight: FontWeight.bold)),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () async {
            if (await _confirmLeave() && context.mounted) Navigator.pop(context);
          },
        ),
        actions: [
          TextButton(
            onPressed: () async {
              if (await _ask('배치를 지울까요?', '모든 구역의 배치가 지워지고 방 현황판이 방 번호 순서로 돌아가요.', '지우기') && context.mounted) {
                Navigator.pop(context, const RoomLayoutEditorResult(null, reset: true));
              }
            },
            child: const Text('방 번호 순서로 (배치 지우기)', style: TextStyle(color: Colors.white70)),
          ),
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: kAdminAccent),
              onPressed: () => Navigator.pop(context, RoomLayoutEditorResult(RoomLayout([for (final z in _zones) if (z.items.isNotEmpty) z]))),
              child: const Text('저장', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // 구역 탭
          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            for (var i = 0; i < _zones.length; i++)
              ToolChip(
                label: '${_zones[i].name} (${_zones[i].items.length})',
                selected: _zi == i,
                onTap: () => setState(() {
                  _zi = i;
                  _sel = null;
                }),
              ),
            ToolDialogButton(label: '+ 구역', onPressed: _addZone),
            const SizedBox(width: 12),
            ToolDialogButton(label: '이 구역 이름 바꾸기', onPressed: _renameZone),
            ToolDialogButton(
              label: '이 구역 지우기',
              onPressed: _zones.length <= 1 && _zone.items.isEmpty
                  ? null
                  : () async {
                      if (_zone.items.isEmpty || await _ask("'${_zone.name}' 구역을 지울까요?", '이 구역에 놓은 방은 안 놓은 방으로 돌아가요.', '지우기')) _deleteZone();
                    },
            ),
          ]),
          const SizedBox(height: 6),
          const Text('방을 끌어서 옮기고, 오른쪽 아래 모서리를 끌어 크기를 바꿔요. 방 현황판은 구역 하나를 한 화면에 맞춰 보여 줘요(구역이 여럿이면 위 탭·옆으로 밀어서 넘김).',
              style: TextStyle(color: Colors.black54, fontSize: 13)),
          const SizedBox(height: 10),
          Expanded(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: _canvas()),
              const SizedBox(width: 16),
              SizedBox(
                width: 220,
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: kAdminBorder)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text('안 놓은 방 ${free.length}', style: const TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 4),
                    const Text('누르면 이 구역 빈자리에 놓여요.', style: TextStyle(color: Colors.black54, fontSize: 12)),
                    const SizedBox(height: 8),
                    if (free.isNotEmpty) ToolDialogButton(label: '한꺼번에 놓기', onPressed: _addAll),
                    const SizedBox(height: 8),
                    Expanded(
                      child: ListView(children: [
                        for (final r in free)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: OutlinedButton(onPressed: () => _add(r), child: Text(RoomNamesService.current.label(r))),
                          ),
                        if (free.isEmpty) const Text('모든 방을 놓았어요.', style: TextStyle(color: Colors.black45)),
                      ]),
                    ),
                    const Text('배치에 없는 방은 방 현황판 마지막 페이지에 보여요.', style: TextStyle(color: Colors.black45, fontSize: 12)),
                  ]),
                ),
              ),
            ]),
          ),
        ]),
      ),
    ),
    );
  }
}

class _GridPainter extends CustomPainter {
  final double unit;
  _GridPainter(this.unit);

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = const Color(0x0F000000)
      ..strokeWidth = 1;
    for (var x = 0; x <= kLayoutW; x += 2) {
      canvas.drawLine(Offset(x * unit, 0), Offset(x * unit, size.height), p);
    }
    for (var y = 0; y <= kLayoutH; y += 2) {
      canvas.drawLine(Offset(0, y * unit), Offset(size.width, y * unit), p);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => old.unit != unit;
}

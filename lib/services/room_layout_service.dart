import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/usage_meter.dart';

/// 429·430차: 방 현황판 배치 — 구역(페이지)마다 방 카드를 PPT 도형처럼 자리·크기를 정해 놓음.
/// settings/roomLayout { v: 2, zones: [{ id, name, items: [{ room, x, y, w, h }] }] }
///   좌표는 칸 단위(가로 [kLayoutW] × 세로 [kLayoutH], 16:10 화면 비율) — 방 현황판은 구역 하나를 한 화면에 맞춰 늘리거나 줄여 그림
///   429차 모양 { cols, cells } 도 읽어서 구역 하나로 바꿔 씀
const int kLayoutW = 48;
const int kLayoutH = 30;

class LayoutItem {
  final int room;
  final int x, y, w, h;
  const LayoutItem(this.room, this.x, this.y, this.w, this.h);
  LayoutItem copyWith({int? x, int? y, int? w, int? h}) => LayoutItem(room, x ?? this.x, y ?? this.y, w ?? this.w, h ?? this.h);
  Map<String, dynamic> toMap() => {'room': room, 'x': x, 'y': y, 'w': w, 'h': h};

  /// 캔버스 안으로 (최소 2칸)
  LayoutItem clamped() {
    final ww = w.clamp(2, kLayoutW);
    final hh = h.clamp(2, kLayoutH);
    return LayoutItem(room, x.clamp(0, kLayoutW - ww), y.clamp(0, kLayoutH - hh), ww, hh);
  }
}

class LayoutZone {
  final String id;
  final String name;
  final List<LayoutItem> items;
  const LayoutZone(this.id, this.name, this.items);
  LayoutZone copyWith({String? name, List<LayoutItem>? items}) => LayoutZone(id, name ?? this.name, items ?? this.items);
  Map<String, dynamic> toMap() => {'id': id, 'name': name, 'items': [for (final i in items) i.toMap()]};
}

class RoomLayout {
  final List<LayoutZone> zones;
  const RoomLayout(this.zones);

  Set<int> get placed => {for (final z in zones) for (final i in z.items) i.room};

  static int _i(Object? v, int d) => v is num ? v.toInt() : d;

  static RoomLayout? fromMap(Map<String, dynamic>? m) {
    if (m == null) return null;
    // 430차 모양
    if (m['zones'] is List) {
      final seen = <int>{};
      final zones = <LayoutZone>[];
      for (final z in (m['zones'] as List)) {
        if (z is! Map) continue;
        final items = <LayoutItem>[];
        for (final it in (z['items'] as List? ?? const [])) {
          if (it is! Map) continue;
          final room = _i(it['room'], 0);
          if (room < 1 || seen.contains(room)) continue; // 같은 방은 한 번만
          seen.add(room);
          items.add(LayoutItem(room, _i(it['x'], 0), _i(it['y'], 0), _i(it['w'], 8), _i(it['h'], 6)).clamped());
        }
        zones.add(LayoutZone('${z['id'] ?? 'z${zones.length}'}', '${z['name'] ?? ''}'.trim().isEmpty ? '구역 ${zones.length + 1}' : '${z['name']}'.trim(), items));
      }
      return zones.isEmpty || seen.isEmpty ? null : RoomLayout(zones);
    }
    // 429차 모양 { cols, cells } → 구역 하나
    if (m['cols'] is num && m['cells'] is List) {
      final cols = _i(m['cols'], 0);
      final cells = [for (final c in (m['cells'] as List)) _i(c, 0)];
      if (cols < 2 || !cells.any((c) => c > 0)) return null;
      final rows = (cells.length / cols).ceil();
      final cw = kLayoutW ~/ cols;
      final ch = (kLayoutH ~/ rows).clamp(2, kLayoutH);
      final items = <LayoutItem>[
        for (var i = 0; i < cells.length; i++)
          if (cells[i] > 0) LayoutItem(cells[i], (i % cols) * cw, (i ~/ cols) * ch, cw, ch).clamped(),
      ];
      return RoomLayout([LayoutZone('z0', '기본', items)]);
    }
    return null;
  }

  Map<String, dynamic> toMap() => {'v': 2, 'zones': [for (final z in zones) z.toMap()]};
}

class RoomLayoutService {
  static String? _store;
  static RoomLayout? _cache;
  static bool _loaded = false;
  static DateTime? _at; // 다른 기기에서 바꾼 배치도 반영되게 10분까지만 기억

  static DocumentReference<Map<String, dynamic>> get _doc => StoreScope.col('settings').doc('roomLayout');

  static Future<RoomLayout?> load({bool fresh = false}) async {
    if (!fresh && _loaded && _store == StoreScope.id && _at != null && DateTime.now().difference(_at!) < const Duration(minutes: 10)) {
      return _cache;
    }
    final d = await _doc.get();
    if (!d.metadata.isFromCache) UsageMeter.addReads(1);
    _store = StoreScope.id;
    _cache = RoomLayout.fromMap(d.data());
    _loaded = true;
    _at = DateTime.now();
    return _cache;
  }

  /// null이면 배치를 지움(방 번호 순서)
  static Future<void> save(RoomLayout? l) async {
    await _doc.set({...(l?.toMap() ?? {'v': 2, 'zones': <Object>[]}), 'updatedAt': FieldValue.serverTimestamp()});
    _store = StoreScope.id;
    _cache = l;
    _loaded = true;
    _at = DateTime.now();
  }
}

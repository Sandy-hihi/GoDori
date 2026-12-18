/// 관리자 '방 현황판' (112차) — 방마다 이용 중·주문·결제 대기를 한눈에
///
/// 읽는 것 (모두 관리자만 읽기 가능 — firestore.rules):
///  - roomStatus/{방}  (81·84차, 서버만 씀 — 토스 POS 연동 매장만 생김)
///      open: 포스로 보내고 아직 결제·취소 안 된 주문 ID → 비어 있지 않으면 '결제 대기'
///      cycle: 이번 손님 주문 요약 (state open·paid·cancelled) — 결제가 다 끝나면(settledAt) 비워짐
///      settledAt: 마지막 정산 시각(ISO)
///  - orders 중 status pending·preparing·ready (아직 손님에게 안 간 주문)
///  - staff_calls 중 isAcknowledged == false (확인 안 한 직원 호출)
///  - settings/rooms.count (방 개수)
/// 상태: 결제 대기(open이 있음) > 이용 중(cycle·진행 중 주문·호출 중 하나라도) > 비어 있음
library;

import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:boardpad/models/order_history.dart';
import 'package:boardpad/models/staff_call_reason.dart';
import 'package:boardpad/services/stay_service.dart' show RoomStay;

enum RoomBoardState { empty, inUse, awaitingPay }

class RoomBoardOrder {
  final String id;
  final String status; // pending | preparing | ready
  final DateTime? at;
  final List<String> items;
  final int price;
  const RoomBoardOrder({required this.id, required this.status, this.at, this.items = const [], this.price = 0});

  String get statusLabel => switch (status) {
        'pending' => '접수',
        'preparing' => '준비 중',
        'ready' => '준비 완료',
        _ => status,
      };
}

class RoomBoardCall {
  final String reason; // '' = 사유 없음
  final List<String> reasons; // 159차: 한 번에 여러 사유 (없으면 reason 하나)
  final DateTime? at;
  const RoomBoardCall({this.reason = '', this.reasons = const [], this.at});

  /// 139차: 손님 패드 사유 고르기 창과 같은 이름 (lib/models/staff_call_reason.dart — firestore.rules 목록과 같은 키)
  String get label {
    final list = staffCallReasonsOf({'reason': reason, if (reasons.isNotEmpty) 'reasons': reasons});
    return list.isEmpty ? '직원 호출' : list.map((r) => r.label).join(' · ');
  }
}

class RoomBoardEntry {
  final int room;
  final RoomBoardState state;
  final List<RoomBoardOrder> orders; // 진행 중 (오래된 것부터)
  final List<RoomBoardCall> calls;
  final List<OrderHistoryEntry> cycle; // 이번 손님 주문 (최근 것이 위)
  final int openCount; // 포스 결제 대기 주문 수
  final int total; // 이번 손님 주문 합계 (취소 뺌)
  final int unpaid; // 그중 결제 전
  final DateTime? firstAt; // 이번 손님 첫 주문 시각
  final DateTime? settledAt;
  final bool beyondCount; // 방 개수를 줄여서 범위 밖인데 기록이 남은 방
  final ({int paid, int unpaid})? posPayment; // 113차: 포스에서 일부만 결제됨
  final int? movedTo; // 114차: 포스 자리이동·합석으로 손님이 옮겨 간 방 (원래 방이 비었을 때)
  final ({int total, int paid, int unpaid})? posBill; // 117차: 포스 계산서(직원이 포스에서 넣은 메뉴 포함 — 플러그인이 테이블에서 읽음)
  /// 344차: 포스 계산서 메뉴 이름(직원이 포스에서 친 것 포함 — 플러그인 0.5.0 줄 알림 + 포스 상품 목록, 서버가 roomStatus.posItems에 씀)
  final List<({String name, int qty, List<String> options})> posItems;
  final RoomStay? stay; // 377차: 입실 기록 (roomStatus.stay — 인원·온 시각, 퇴실하면 지워짐)
  final DateTime? stayClosedByPosAt; // 428차: 포스에서 다 결제돼 입실 기록을 정리한 시각 (12시간 안, 되살리기 버튼용)
  final ({int id, List<int> rooms, int? color})? group; // 114차 2: 포스 단체손님으로 묶인 방들 (표시만) · 115차 color = 토스 묶음 색(0xAARRGGBB)

  const RoomBoardEntry({
    required this.room,
    required this.state,
    this.orders = const [],
    this.calls = const [],
    this.cycle = const [],
    this.openCount = 0,
    this.total = 0,
    this.unpaid = 0,
    this.firstAt,
    this.settledAt,
    this.beyondCount = false,
    this.posPayment,
    this.movedTo,
    this.group,
    this.posBill,
    this.posItems = const [],
    this.stay,
    this.stayClosedByPosAt,
  });

  /// 117차: 포스 계산서가 고도리 주문 합계보다 많으면 그 차이 = 직원이 포스에서 직접 넣은 메뉴(대략)
  int get posExtra {
    final b = posBill;
    if (b == null) return 0;
    final d = b.total - total;
    return d > 0 ? d : 0;
  }

  /// 114차: 이번 손님 주문이 모두 취소됨 (합계 0원인데 '결제됨'으로 보이지 않게)
  bool get allCancelled => cycle.isNotEmpty && cycle.every((e) => e.cancelled);

  int countOf(String status) => orders.where((o) => o.status == status).length;

  String get stateLabel => switch (state) {
        RoomBoardState.awaitingPay => '결제 대기',
        RoomBoardState.inUse => '이용 중',
        RoomBoardState.empty => '비어 있음',
      };
}

int? roomFromOrder(dynamic room) {
  final m = RegExp(r'(\d+)').firstMatch((room ?? '').toString());
  return m == null ? null : int.tryParse(m.group(1)!);
}

int _won(dynamic v) => int.tryParse((v ?? '').toString().replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;

DateTime? _time(dynamic v) {
  if (v == null) return null;
  if (v is DateTime) return v.toLocal();
  if (v is Timestamp) return v.toDate().toLocal();
  return DateTime.tryParse(v.toString())?.toLocal();
}

/// 방 현황판 목록 만들기 — 방 1~roomCount + 범위 밖이지만 기록이 있는 방
/// roomStatus: { '3': 문서 }, orders: 진행 중 주문 문서(+ 'id'), calls: 확인 안 한 호출 문서
List<RoomBoardEntry> buildRoomBoard({
  required int roomCount,
  Map<String, Map<String, dynamic>> roomStatus = const {},
  List<Map<String, dynamic>> orders = const [],
  List<Map<String, dynamic>> calls = const [],
  // 358차: false = 토스 POS 연동이 꺼진 매장 — roomStatus에 남은 포스 흔적(결제 대기·주문 내역·포스 계산서·일부 결제·단체 묶음)을 무시.
  //   연동을 끄면 그것을 지울 포스 신호가 더 안 와서, 안 무시하면 방이 영원히 '결제 대기'로 보였음
  bool tossPos = true,
}) {
  if (!tossPos) {
    roomStatus = {
      for (final e in roomStatus.entries)
        e.key: {
          for (final f in e.value.entries)
            if (!const {'open', 'cycle', 'paidInCycle', 'posPayment', 'posBill', 'posItems', 'group', 'movedTo'}.contains(f.key)) f.key: f.value,
        },
    };
  }
  final ordersBy = <int, List<RoomBoardOrder>>{};
  for (final o in orders) {
    final room = roomFromOrder(o['room']);
    if (room == null || room < 1) continue;
    final items = o['items'];
    ordersBy.putIfAbsent(room, () => []).add(RoomBoardOrder(
          id: (o['id'] ?? '').toString(),
          status: (o['status'] ?? '').toString(),
          at: _time(o['timestamp']),
          items: items is List ? items.map((e) => e.toString()).toList() : const [],
          price: _won(o['price']),
        ));
  }
  for (final list in ordersBy.values) {
    list.sort((a, b) => (a.at ?? DateTime(9999)).compareTo(b.at ?? DateTime(9999)));
  }
  final callsBy = <int, List<RoomBoardCall>>{};
  for (final c in calls) {
    final v = c['roomNumber'];
    final room = v is num ? v.toInt() : int.tryParse('$v');
    if (room == null || room < 1) continue;
    final rs = c['reasons'];
    callsBy.putIfAbsent(room, () => []).add(RoomBoardCall(
          reason: (c['reason'] ?? '').toString(),
          reasons: rs is List ? rs.map((e) => '$e').toList() : const [],
          at: _time(c['timestamp']),
        ));
  }
  final statusBy = <int, Map<String, dynamic>>{};
  roomStatus.forEach((k, v) {
    final n = int.tryParse(k);
    if (n != null && n >= 1) statusBy[n] = v;
  });

  final rooms = <int>{for (var i = 1; i <= roomCount; i++) i};
  // 범위 밖 방은 지금 진행 중인 것이 있을 때만 (지난 기록만 남은 방은 안 보임)
  for (final n in {...ordersBy.keys, ...callsBy.keys, ...statusBy.keys}) {
    if (n <= roomCount) continue;
    final s = statusBy[n];
    final busy = (ordersBy[n]?.isNotEmpty ?? false) ||
        (callsBy[n]?.isNotEmpty ?? false) ||
        ((s?['open'] as List?)?.isNotEmpty ?? false) ||
        ((s?['cycle'] as List?)?.isNotEmpty ?? false) ||
        RoomStay.fromStatus(s) != null; // 377차
    if (busy) rooms.add(n);
  }

  final out = <RoomBoardEntry>[];
  for (final n in rooms.toList()..sort()) {
    final s = statusBy[n];
    final cycle = OrderHistoryEntry.listFrom(s);
    final totals = orderHistoryTotals(cycle);
    final openCount = s?['open'] is List ? (s!['open'] as List).length : 0;
    final roomOrders = ordersBy[n] ?? const <RoomBoardOrder>[];
    final roomCalls = callsBy[n] ?? const <RoomBoardCall>[];
    final bill = roomPosBillOf(s);
    final stay = RoomStay.fromStatus(s); // 377차: 입실한 방은 주문이 없어도 이용 중
    // 117차: 포스 계산서에 결제 전 금액이 있으면(포스에서만 넣은 주문이어도) 결제 대기
    final state = openCount > 0 || (bill != null && bill.unpaid > 0)
        ? RoomBoardState.awaitingPay
        : (cycle.isNotEmpty || roomOrders.isNotEmpty || roomCalls.isNotEmpty || bill != null || stay != null)
            ? RoomBoardState.inUse
            : RoomBoardState.empty;
    DateTime? first;
    for (final t in [...cycle.map((e) => e.at), ...roomOrders.map((o) => o.at)]) {
      if (t != null && (first == null || t.isBefore(first))) first = t;
    }
    out.add(RoomBoardEntry(
      room: n,
      state: state,
      orders: roomOrders,
      calls: roomCalls,
      cycle: cycle,
      openCount: openCount,
      total: totals.total,
      unpaid: totals.unpaid,
      firstAt: first,
      settledAt: _time(s?['settledAt']),
      beyondCount: n > roomCount,
      posPayment: roomPosPayment(s),
      movedTo: s?['movedTo'] is num ? (s!['movedTo'] as num).toInt() : null,
      group: roomGroupOf(s),
      posBill: bill,
      posItems: roomPosItemsOf(s),
      stay: stay,
      stayClosedByPosAt: stay == null ? _stayClosedByPos(s) : null,
    ));
  }
  return out;
}

/// 117차: roomStatus.posBill {total, paid, unpaid} (서버가 포스 플러그인 계산서에서 씀)
({int total, int paid, int unpaid})? roomPosBillOf(Map<String, dynamic>? s) {
  final b = s?['posBill'];
  if (b is! Map) return null;
  int n(dynamic v) => v is num ? v.toInt() : 0;
  return (total: n(b['total']), paid: n(b['paid']), unpaid: n(b['unpaid']));
}

/// 344차: roomStatus.posItems {포스 주문 ID: [{n: 이름, q: 수량, o: [선택지 이름]}]} → 한 목록(같은 이름·선택지는 합침)
List<({String name, int qty, List<String> options})> roomPosItemsOf(Map<String, dynamic>? s) {
  final m = s?['posItems'];
  if (m is! Map) return const [];
  // 지금 이 방에 이어진 포스 주문(posBill.ids)만 — 서버가 여러 대라 옛 기억으로 다른 방에 남은 이름은 뺌 (ids가 없는 예전 값이면 모두)
  final bill = s?['posBill'];
  final allow = bill is Map && bill['ids'] is List ? {for (final x in bill['ids'] as List) '$x'} : null;
  final order = <String>[];
  final qty = <String, int>{};
  final info = <String, ({String name, List<String> options})>{};
  final ids = m.keys.map((k) => '$k').where((k) => allow == null || allow.contains(k)).toList()..sort();
  for (final id in ids) {
    final list = m[id];
    if (list is! List) continue;
    for (final x in list) {
      if (x is! Map) continue;
      final name = '${x['n'] ?? ''}'.trim();
      final q = x['q'] is num ? (x['q'] as num).toInt() : 0;
      if (name.isEmpty || q <= 0) continue;
      final opts = x['o'] is List ? [for (final o in x['o'] as List) if ('$o'.trim().isNotEmpty) '$o'] : <String>[];
      final key = '$name|${opts.join(',')}';
      if (!qty.containsKey(key)) {
        order.add(key);
        info[key] = (name: name, options: opts);
      }
      qty[key] = (qty[key] ?? 0) + q;
    }
  }
  return [for (final k in order) (name: info[k]!.name, qty: qty[k]!, options: info[k]!.options)];
}

/// 114차 2: roomStatus.group {id, rooms} (서버가 포스 단체손님 묶음에서 씀)
({int id, List<int> rooms, int? color})? roomGroupOf(Map<String, dynamic>? s) {
  final g = s?['group'];
  if (g is! Map || g['id'] is! num) return null;
  final rooms = g['rooms'] is List
      ? [for (final r in g['rooms'] as List) if (r is num) r.toInt()]
      : <int>[];
  return (id: (g['id'] as num).toInt(), rooms: rooms, color: parseGroupColor(g['color']));
}

/// 115차: 토스 묶음 색 '#RRGGBB'·'RRGGBB'·'#AARRGGBB' → 0xFFRRGGBB (모르는 모양이면 null → 고도리 색)
int? parseGroupColor(dynamic v) {
  final m = RegExp(r'^#?([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$').firstMatch((v ?? '').toString().trim());
  if (m == null) return null;
  final hex = m.group(1)!;
  final n = int.parse(hex, radix: 16);
  return hex.length == 6 ? 0xFF000000 | n : n;
}

/// 114차 2: 묶음마다 색 번호 — 가장 작은 방 번호 순서대로 0, 1, 2 …
Map<int, int> roomGroupColorIndex(List<RoomBoardEntry> board) {
  final firstRoom = <int, int>{};
  for (final e in board) {
    final g = e.group;
    if (g == null) continue;
    final r = firstRoom[g.id];
    if (r == null || e.room < r) firstRoom[g.id] = e.room;
  }
  final ids = firstRoom.keys.toList()..sort((a, b) => firstRoom[a]!.compareTo(firstRoom[b]!));
  return {for (var i = 0; i < ids.length; i++) ids[i]: i};
}

/// '35분째' / '1시간 5분째'
String roomElapsedLabel(DateTime since, DateTime now) {
  final m = now.difference(since).inMinutes;
  if (m < 1) return '방금';
  if (m < 60) return '$m분째';
  return '${m ~/ 60}시간${m % 60 == 0 ? '' : ' ${m % 60}분'}째';
}

/// 428차: roomStatus.stayLast — 포스에서 다 결제돼 정리했고(closedBy 'pos') 되살릴 기록이 남아 있으면 그 시각 (12시간 안)
DateTime? _stayClosedByPos(Map<String, dynamic>? s) {
  final l = s?['stayLast'];
  if (l is! Map || l['closedBy'] != 'pos' || l['stay'] is! Map || l['at'] is! num) return null;
  final at = DateTime.fromMillisecondsSinceEpoch((l['at'] as num).toInt());
  return DateTime.now().difference(at) > const Duration(hours: 12) ? null : at;
}

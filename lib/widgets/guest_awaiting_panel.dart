import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'package:boardpad/services/admin_session.dart';
import 'package:boardpad/services/store_features.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/usage_meter.dart';
import 'package:boardpad/widgets/admin_page.dart';

/// 330차: 손님 폰 주문 '확인 대기' 구역 — 관리자 패드(방 0) 주문 화면 위쪽과 관리자 웹 '주문 받기' 화면이 같이 씀.
///   손님이 폰에서 보낸 주문은 status 'awaiting'(확인 대기)로 들어오고, 여기서 [수락]을 눌러야 접수(pending)돼요.
///   수락 = POST /api/order/respond { orderId, action: 'accept' } → 서버가 포스 전송·재고 차감을 한 번만 하고 기존 주문 목록으로 넘김.
///   거절 = action 'reject'. 시간이 지난(expireAt) 주문은 여기서 안 보이고, 손님 폰에는 '시간이 지났어요'로 나와요.
/// 운영자가 '손님 폰 주문(QR)'(features.guestOrder)을 켠 매장에서만 서버를 읽음 — 꺼진 매장(platform6 포함)은 구독도 안 해서 읽기 0.
/// 읽기: status == 'awaiting' 주문만 구독(색인 필요 없음). 손님 폰 주문이 없으면 거의 0.
class GuestAwaitingPanel extends StatefulWidget {
  /// 새 확인 대기 주문이 들어왔을 때(소리 등) — 처음 불러온 것은 부르지 않음
  final VoidCallback? onNew;

  /// 관리자 패드 위쪽 띠 모양(주문이 없으면 아무것도 안 그림). false면 관리자 웹 화면용(없으면 빈 화면 안내)
  final bool compact;
  const GuestAwaitingPanel({super.key, this.onNew, this.compact = false});

  @override
  State<GuestAwaitingPanel> createState() => _GuestAwaitingPanelState();
}

class _GuestAwaitingPanelState extends State<GuestAwaitingPanel> {
  bool _on = StoreFeaturesService.last?.guestOrder ?? false;
  StreamSubscription<StoreFeatures>? _featureSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _orderSub;
  List<QueryDocumentSnapshot<Map<String, dynamic>>> _docs = const [];
  final Set<String> _seen = {};
  bool _ready = false; // 처음 불러온 뒤부터 '새 주문'으로 침
  final Set<String> _busy = {};
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _syncOrders();
    _featureSub = StoreFeaturesService.watch().listen((f) {
      if (f.guestOrder != _on && mounted) {
        _on = f.guestOrder;
        _syncOrders();
        setState(() {});
      }
    }, onError: (_) {});
    // 남은 시간 글자를 갱신하고 시간이 지난 주문을 치우려고 30초마다 다시 그림(서버 읽기 없음)
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && _docs.isNotEmpty) setState(() {});
    });
  }

  void _syncOrders() {
    _orderSub?.cancel();
    _orderSub = null;
    _docs = const [];
    _seen.clear();
    _ready = false;
    if (!_on) return;
    _orderSub = StoreScope.col('orders').where('status', isEqualTo: 'awaiting').snapshots().metered().listen((snap) {
      final fresh = snap.docs.where((d) => !_seen.contains(d.id)).toList();
      for (final d in snap.docs) {
        _seen.add(d.id);
      }
      if (_ready && fresh.isNotEmpty) widget.onNew?.call();
      _ready = true;
      if (mounted) setState(() => _docs = snap.docs);
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _featureSub?.cancel();
    _orderSub?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  int? _expireAt(Map<String, dynamic> d) => (d['expireAt'] as num?)?.toInt();

  List<QueryDocumentSnapshot<Map<String, dynamic>>> get _live {
    final now = DateTime.now().millisecondsSinceEpoch;
    final list = _docs.where((d) {
      final e = _expireAt(d.data());
      return e == null || e > now;
    }).toList();
    // 오래된 주문이 위로 (먼저 온 손님부터)
    list.sort((a, b) {
      final ta = a.data()['timestamp'];
      final tb = b.data()['timestamp'];
      final ma = ta is Timestamp ? ta.millisecondsSinceEpoch : 0;
      final mb = tb is Timestamp ? tb.millisecondsSinceEpoch : 0;
      return ma.compareTo(mb);
    });
    return list;
  }

  Future<void> _respond(String id, bool accept) async {
    setState(() => _busy.add(id));
    String message;
    try {
      final token = await AdminSession.idToken();
      if (token == null) throw Exception('로그인이 필요해요.');
      final res = await http
          .post(
            Uri.parse('${AdminSession.apiOrigin()}/api/order/respond'),
            headers: {'content-type': 'application/json', 'authorization': 'Bearer $token'},
            body: jsonEncode({'orderId': id, 'action': accept ? 'accept' : 'reject'}),
          )
          .timeout(const Duration(seconds: 30));
      final body = jsonDecode(utf8.decode(res.bodyBytes));
      if (res.statusCode != 200) {
        throw Exception(body is Map && body['message'] != null ? body['message'] : '처리하지 못했어요 (${res.statusCode})');
      }
      message = accept ? '수락했어요. 주문이 접수 목록으로 넘어갔어요.' : '거절했어요.';
    } catch (e) {
      message = '$e'.replaceFirst('Exception: ', '');
    }
    if (!mounted) return;
    setState(() => _busy.remove(id));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  String _won(String price) {
    final n = int.tryParse(price);
    if (n == null) return price;
    final s = n.toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
      b.write(s[i]);
    }
    return '$b원';
  }

  Widget _card(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data();
    final items = (d['items'] as List? ?? const []).map((x) => '$x').toList();
    final notes = '${d['notes'] ?? ''}'.trim();
    final room = '${d['room'] ?? ''}'.replaceFirst('#', '');
    final e = _expireAt(d);
    final leftMin = e == null ? null : ((e - DateTime.now().millisecondsSinceEpoch) / 60000).ceil();
    final busy = _busy.contains(doc.id);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: kAdminWarn, width: 2),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 64,
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(color: const Color(0xFFFFF4DC), borderRadius: BorderRadius.circular(10)),
            child: Column(children: [
              const Text('테이블', style: TextStyle(fontSize: 11, color: kAdminMuted)),
              Text(room, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
            ]),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  const AdminBadge('확인 대기', color: kAdminWarn, icon: Icons.hourglass_top_rounded),
                  const SizedBox(width: 8),
                  Text('${d['time'] ?? ''} · ${_won('${d['price'] ?? ''}')}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  if (leftMin != null) ...[
                    const SizedBox(width: 8),
                    Text('$leftMin분 안에 확인', style: const TextStyle(fontSize: 12, color: kAdminMuted)),
                  ],
                ]),
                const SizedBox(height: 8),
                for (final t in items) Padding(padding: const EdgeInsets.only(bottom: 2), child: Text(t, style: const TextStyle(fontSize: 15))),
                if (notes.isNotEmpty && notes != '추가사항 없음')
                  Padding(padding: const EdgeInsets.only(top: 4), child: Text('요청: $notes', style: const TextStyle(color: kAdminMuted))),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Column(children: [
            FilledButton(
              onPressed: busy ? null : () => _respond(doc.id, true),
              style: FilledButton.styleFrom(minimumSize: const Size(88, 44)),
              child: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('수락'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: busy ? null : () => _respond(doc.id, false),
              style: OutlinedButton.styleFrom(minimumSize: const Size(88, 40)),
              child: const Text('거절'),
            ),
          ]),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_on) {
      return widget.compact
          ? const SizedBox.shrink()
          : const AdminFeatureOff(
              icon: Icons.phonelink_ring_rounded,
              title: '손님 폰 주문이 꺼져 있어요',
              message: '손님 폰 주문은 운영자가 켜 줘야 쓸 수 있어요. 운영자에게 요청해 주세요.',
            );
    }
    final list = _live;
    if (list.isEmpty) {
      return widget.compact
          ? const SizedBox.shrink()
          : const AdminEmpty(
              icon: Icons.notifications_none_rounded,
              title: '확인할 주문이 없어요',
              message: '손님이 폰으로 주문하면 여기에 나타나요. 이 화면을 열어 두면 새 주문에 소리가 나요.',
            );
    }
    final cards = [for (final d in list) _card(d)];
    if (widget.compact) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        color: const Color(0xFFFFF4DC),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('손님 폰 주문 확인 대기 ${list.length}건', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: SingleChildScrollView(child: Column(children: cards)),
            ),
          ],
        ),
      );
    }
    return ListView(padding: const EdgeInsets.all(16), children: cards);
  }
}

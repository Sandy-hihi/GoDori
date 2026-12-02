import 'dart:async';

import 'package:flutter/material.dart';

import 'package:boardpad/services/parking_service.dart';
import 'package:boardpad/stock/owner_push.dart';
import 'package:boardpad/widgets/admin_colors.dart';

/// 233차: 사장님 휴대폰(고도리 재고 앱 — 사장님 로그인)에서 주차 자리 확인 요청
///   [요청] → 매장용 패드(방 0)에 소리 + 창 → 알바가 답 → 이 휴대폰에 알림(OwnerPush) + 아래 목록이 바로 바뀜
class OwnerParkingScreen extends StatefulWidget {
  const OwnerParkingScreen({super.key});

  @override
  State<OwnerParkingScreen> createState() => _OwnerParkingScreenState();
}

class _OwnerParkingScreenState extends State<OwnerParkingScreen> {
  final _note = TextEditingController();
  late final Stream<List<ParkingRequest>> _recent = ParkingService.watchRecent(limit: 20);
  bool _sending = false;
  Timer? _tick;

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
    _note.dispose();
    super.dispose();
  }

  Future<void> _request() async {
    if (_sending) return;
    setState(() => _sending = true);
    try {
      await ParkingService.request(_note.text, from: 'phone');
      _note.clear();
      FocusManager.instance.primaryFocus?.unfocus();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('매장 패드에 요청을 보냈어요. 답이 오면 알림으로 알려 드려요.')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('보내지 못했어요: $e')));
    }
    if (mounted) setState(() => _sending = false);
  }

  Future<void> _cancel(ParkingRequest r) async {
    try {
      await ParkingService.cancel(r.id);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('취소하지 못했어요 — 이미 답이 왔을 수 있어요.')));
      }
    }
  }

  static String _hm(DateTime? t) => t == null
      ? '--:--'
      : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Widget _chip(ParkingRequest r, DateTime now) {
    final (bg, fg) = switch (r.status) {
      'answered' => r.answer == 'no'
          ? (const Color(0xFFFDECEA), const Color(0xFFC62828))
          : (const Color(0xFFE6F4EC), const Color(0xFF2E7D4F)),
      'cancelled' => (const Color(0xFFF1F1F1), Colors.black45),
      _ => r.expired(now) ? (const Color(0xFFF1F1F1), Colors.black45) : (const Color(0xFFFFF4D6), const Color(0xFF8A6100)),
    };
    return Container(
      constraints: const BoxConstraints(maxWidth: 170),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      child: Text(r.result(now), maxLines: 2, overflow: TextOverflow.ellipsis,
          style: TextStyle(color: fg, fontWeight: FontWeight.bold)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('주차 자리 확인', style: TextStyle(fontWeight: FontWeight.bold))),
      body: SafeArea(
        child: StreamBuilder<List<ParkingRequest>>(
          stream: _recent,
          builder: (context, snap) {
            final now = DateTime.now();
            final list = snap.data;
            final open = list?.where((r) => r.open(now)).firstOrNull;
            return ListView(padding: const EdgeInsets.all(16), children: [
              ValueListenableBuilder<String>(
                valueListenable: OwnerPush.status,
                builder: (context, s, _) => s.isEmpty
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Row(children: [
                          Icon(s.startsWith('알림 켜짐') ? Icons.notifications_active : Icons.notifications_off_outlined,
                              size: 18, color: s.startsWith('알림 켜짐') ? const Color(0xFF2E7D4F) : Colors.black45),
                          const SizedBox(width: 6),
                          Expanded(child: Text(s, style: const TextStyle(fontSize: 13, color: Colors.black54))),
                        ]),
                      ),
              ),
              Card(
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: open != null
                      ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const Row(children: [
                            SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5)),
                            SizedBox(width: 12),
                            Text('매장 패드의 답을 기다리는 중', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                          ]),
                          const SizedBox(height: 8),
                          Text('${_hm(open.requestedAt)} 요청${open.note.isEmpty ? '' : ' · ${open.note}'}',
                              style: const TextStyle(color: Colors.black54)),
                          const SizedBox(height: 10),
                          OutlinedButton(onPressed: () => _cancel(open), child: const Text('요청 취소')),
                        ])
                      : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          TextField(
                            controller: _note,
                            enabled: !_sending,
                            maxLength: ParkingService.maxText,
                            decoration: const InputDecoration(
                              labelText: '메모 (선택)',
                              hintText: '예: 흰색 쏘나타 10분 뒤 도착',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 4),
                          SizedBox(
                            height: 60,
                            child: FilledButton.icon(
                              onPressed: _sending ? null : _request,
                              style: FilledButton.styleFrom(
                                backgroundColor: kAdminAccent,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              ),
                              icon: const Icon(Icons.local_parking_rounded),
                              label: const Text('주차 자리 확인 요청', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                            ),
                          ),
                        ]),
                ),
              ),
              const SizedBox(height: 20),
              const Text('최근 요청', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.black54)),
              const SizedBox(height: 8),
              if (snap.hasError)
                Text('목록을 읽지 못했어요: ${snap.error}', style: const TextStyle(color: Colors.redAccent))
              else if (list == null)
                const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
              else if (list.isEmpty)
                const Padding(padding: EdgeInsets.all(12), child: Text('아직 요청한 기록이 없어요.', style: TextStyle(color: Colors.black45)))
              else
                for (final r in list)
                  Card(
                    elevation: 0,
                    margin: const EdgeInsets.only(bottom: 8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    child: ListTile(
                      title: Text('${r.requestedAt == null ? '' : '${r.requestedAt!.month}/${r.requestedAt!.day} '}${_hm(r.requestedAt)}'
                          '${r.note.isEmpty ? '' : ' · ${r.note}'}'),
                      subtitle: r.status == 'answered' ? Text('${_hm(r.answeredAt)} 답함') : null,
                      trailing: _chip(r, now),
                    ),
                  ),
            ]);
          },
        ),
      ),
    );
  }
}

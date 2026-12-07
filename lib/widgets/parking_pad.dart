import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'package:boardpad/services/parking_service.dart';
import 'package:boardpad/widgets/pad_idle_home.dart';
import 'package:boardpad/widgets/parked_cars_panel.dart';

/// 233차 주차 관리 — 매장용 패드(방 0) 쪽
/// - [ParkingWatcher]: 사장님 요청이 오면 어느 탭에 있든 소리 + 답하기 창. 답이 없으면 30초마다 소리 (요청마다 최대 4번)
/// - [ParkingPadPanel]: [주차] 탭 — 기다리는 요청에 답하기 + 주차 중인 차(270차) + 최근 기록
/// 직원용 화면이라 한국어만
const _navy = Color(0xFF1E2B3C);
const _green = Color(0xFF2E9E5B);
const _red = Color(0xFFE53935);

String _ago(DateTime? t, DateTime now) {
  if (t == null) return '방금';
  final m = now.difference(t).inMinutes;
  return m < 1 ? '방금' : '$m분 전';
}

String _hm(DateTime? t) => t == null
    ? '--:--'
    : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

class ParkingWatcher extends StatefulWidget {
  const ParkingWatcher({super.key, required this.enabled, required this.child});

  /// 매장 기능 parkingOn(운영자 허용 && 사장님 사용) — 꺼져 있으면 구독도 안 함(읽기 0)
  final bool enabled;
  final Widget child;

  @override
  State<ParkingWatcher> createState() => _ParkingWatcherState();
}

class _ParkingWatcherState extends State<ParkingWatcher> {
  static const _sound = 'sounds/order_ready.mp3'; // 주문·직원 호출(띵동)과 다른 소리
  static const _repeatEvery = Duration(seconds: 30);
  static const _maxRings = 4;

  final _player = AudioPlayer();
  StreamSubscription? _sub;
  Timer? _repeat;
  List<ParkingRequest> _open = const [];
  final Map<String, int> _rings = {}; // 요청 ID → 소리 낸 횟수
  String? _showing; // 지금 창으로 띄운 요청

  @override
  void initState() {
    super.initState();
    if (widget.enabled) _start();
  }

  @override
  void didUpdateWidget(ParkingWatcher old) {
    super.didUpdateWidget(old);
    if (widget.enabled && !old.enabled) _start();
    if (!widget.enabled && old.enabled) _stop();
  }

  void _start() {
    _sub ??= ParkingService.watchWaitingRaw().listen(_onSnapshot, onError: (_) {});
    _repeat ??= Timer.periodic(_repeatEvery, (_) => _ringAgain());
  }

  void _stop() {
    _sub?.cancel();
    _sub = null;
    _repeat?.cancel();
    _repeat = null;
    _open = const [];
  }

  void _onSnapshot(QuerySnapshot<Map<String, dynamic>> s) {
    // 기기에 남은 예전 결과(캐시)로는 알리지 않음 — 이미 답한 요청이 잠깐 '기다리는 중'으로 보일 수 있어서
    if (s.metadata.isFromCache) return;
    final now = DateTime.now();
    _open = ParkingService.listOf(s).where((r) => r.open(now)).toList()
      ..sort((a, b) => (b.requestedAt ?? now).compareTo(a.requestedAt ?? now));
    final fresh = _open.where((r) => !_rings.containsKey(r.id)).toList();
    if (fresh.isEmpty) return;
    for (final r in fresh) {
      _rings[r.id] = 1;
    }
    _player.play(AssetSource(_sound));
    PadIdleHome.bump(); // 240차: 알림이 울린 뒤 5분은 자동 업데이트 창을 안 띄움
    _showNext();
  }

  void _ringAgain() {
    final now = DateTime.now();
    final due = _open.where((r) => r.open(now) && (_rings[r.id] ?? 0) < _maxRings).toList();
    if (due.isEmpty) return;
    for (final r in due) {
      _rings[r.id] = (_rings[r.id] ?? 0) + 1;
    }
    _player.play(AssetSource(_sound));
    PadIdleHome.bump(); // 240차
    _showNext();
  }

  Future<void> _showNext() async {
    if (_showing != null || !mounted) return;
    final now = DateTime.now();
    final next = _open.where((r) => r.open(now)).firstOrNull;
    if (next == null) return;
    _showing = next.id;
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => ParkingAnswerDialog(request: next),
    );
    _showing = null;
    // 닫은 뒤에도 답 안 한 다른 요청이 있으면 다음 소리 때 다시 띄움
  }

  @override
  void dispose() {
    _stop();
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 요청이 오면 뜨는 창 — 다른 패드나 관리자 웹에서 답·취소하면 저절로 닫힘
/// 닫기는 한 번만(_close) — 창이 사라지는 애니메이션 중에 답 결과가 와도 아래 화면(주문 목록)까지 닫지 않게
class ParkingAnswerDialog extends StatefulWidget {
  const ParkingAnswerDialog({super.key, required this.request});
  final ParkingRequest request;

  @override
  State<ParkingAnswerDialog> createState() => _ParkingAnswerDialogState();
}

class _ParkingAnswerDialogState extends State<ParkingAnswerDialog> {
  late final Stream<ParkingRequest?> _one = ParkingService.watchOne(widget.request.id);
  bool _closed = false;

  void _close() {
    if (_closed || !mounted) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    _closed = true;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final request = widget.request;
    return StreamBuilder<ParkingRequest?>(
      stream: _one,
      initialData: request,
      builder: (context, snap) {
        final r = snap.data;
        if (r == null || !r.waiting) WidgetsBinding.instance.addPostFrameCallback((_) => _close());
        final shown = r ?? request;
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          titlePadding: const EdgeInsets.fromLTRB(28, 24, 16, 0),
          title: Row(children: [
            const Icon(Icons.local_parking_rounded, color: _navy, size: 32),
            const SizedBox(width: 10),
            const Expanded(
              child: Text('주차 자리 확인 요청', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
            ),
            IconButton(
              tooltip: '나중에 (주차 탭에서 답할 수 있어요)',
              onPressed: _close,
              icon: const Icon(Icons.close),
            ),
          ]),
          content: SizedBox(
            width: 520,
            child: ParkingAnswerForm(request: shown, onDone: _close),
          ),
        );
      },
    );
  }
}

/// 답하기 — 사장님 메모 + [있음] [없음] + 직접 쓰기
class ParkingAnswerForm extends StatefulWidget {
  const ParkingAnswerForm({super.key, required this.request, this.onDone});
  final ParkingRequest request;
  final VoidCallback? onDone;

  @override
  State<ParkingAnswerForm> createState() => _ParkingAnswerFormState();
}

class _ParkingAnswerFormState extends State<ParkingAnswerForm> {
  final _text = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send(String answer) async {
    final text = _text.text.trim();
    if (_busy || (answer == 'text' && text.isEmpty)) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final pushed = await ParkingService.answer(widget.request.id, answer, text);
      final label = [if (answer == 'yes') '있음', if (answer == 'no') '없음', if (text.isNotEmpty) text].join(' · ');
      // 233차: 사장님 휴대폰 앱(사장님으로 로그인한 기기)에 알림 — 등록된 기기가 없으면 알려 줌
      messenger?.showSnackBar(SnackBar(
        content: Text(pushed > 0 ? '사장님 휴대폰으로 보냈어요: $label' : '답을 저장했어요: $label (사장님 휴대폰 앱이 아직 연결되지 않았어요)'),
      ));
      widget.onDone?.call();
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text('보내지 못했어요: $e')));
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _big(String label, IconData icon, Color color, VoidCallback? onTap) => Expanded(
        child: SizedBox(
          height: 88,
          child: FilledButton.icon(
            onPressed: onTap,
            style: FilledButton.styleFrom(
              backgroundColor: color,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            ),
            icon: Icon(icon, size: 32),
            label: Text(label, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final r = widget.request;
    final now = DateTime.now();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('${_hm(r.requestedAt)} 요청 · ${_ago(r.requestedAt, now)}',
            style: const TextStyle(fontSize: 15, color: Colors.black54)),
        if (r.note.isNotEmpty) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: const Color(0xFFF4F6F8), borderRadius: BorderRadius.circular(12)),
            child: Text('사장님 메모: ${r.note}', style: const TextStyle(fontSize: 18, height: 1.4)),
          ),
        ],
        const SizedBox(height: 18),
        Row(children: [
          _big('있음', Icons.check_circle_rounded, _green, _busy ? null : () => _send('yes')),
          const SizedBox(width: 14),
          _big('없음', Icons.cancel_rounded, _red, _busy ? null : () => _send('no')),
        ]),
        const SizedBox(height: 16),
        TextField(
          controller: _text,
          enabled: !_busy,
          maxLength: ParkingService.maxText,
          style: const TextStyle(fontSize: 18),
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            labelText: '직접 쓰기 (선택)',
            hintText: '예: 지하 2층에 한 자리, 5분 뒤 빠지는 차 있음',
            border: OutlineInputBorder(),
          ),
        ),
        Text('글을 쓰고 [있음]·[없음]을 누르면 같이 보내져요.',
            style: TextStyle(fontSize: 13, color: Colors.black.withValues(alpha: 0.45))),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: OutlinedButton.icon(
            onPressed: _busy || _text.text.trim().isEmpty ? null : () => _send('text'),
            icon: const Icon(Icons.send),
            label: const Text('글만 보내기', style: TextStyle(fontSize: 16)),
          ),
        ),
      ],
    );
  }
}

/// [주차] 탭 — 기다리는 요청(답하기) + 최근 기록 20개
class ParkingPadPanel extends StatefulWidget {
  const ParkingPadPanel({super.key});

  @override
  State<ParkingPadPanel> createState() => _ParkingPadPanelState();
}

class _ParkingPadPanelState extends State<ParkingPadPanel> {
  late final Stream<List<ParkingRequest>> _recent = ParkingService.watchRecent(limit: 20);

  Widget _chip(ParkingRequest r, DateTime now) {
    final (bg, fg) = switch (r.status) {
      'answered' => r.answer == 'no'
          ? (const Color(0xFFFDECEA), _red)
          : (const Color(0xFFE6F4EC), _green),
      'cancelled' => (const Color(0xFFF1F1F1), Colors.black45),
      _ => r.expired(now) ? (const Color(0xFFF1F1F1), Colors.black45) : (const Color(0xFFFFF4D6), const Color(0xFF8A6100)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(14)),
      child: Text(r.result(now), style: TextStyle(color: fg, fontWeight: FontWeight.bold, fontSize: 15)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFFF4F6F8),
      child: StreamBuilder<List<ParkingRequest>>(
        stream: _recent,
        builder: (context, snap) {
          final now = DateTime.now();
          final list = snap.data ?? const <ParkingRequest>[];
          final open = list.where((r) => r.open(now)).toList();
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (open.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(24),
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                          child: const Row(children: [
                            Icon(Icons.local_parking_rounded, color: Colors.black26, size: 36),
                            SizedBox(width: 14),
                            Expanded(
                              child: Text('기다리는 주차 확인 요청이 없어요.\n사장님이 요청하면 소리가 나고 창이 떠요.',
                                  style: TextStyle(fontSize: 17, color: Colors.black54, height: 1.5)),
                            ),
                          ]),
                        )
                      else
                        for (final r in open)
                          Container(
                            margin: const EdgeInsets.only(bottom: 14),
                            padding: const EdgeInsets.all(22),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: const Color(0xFFF2B705), width: 2),
                            ),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                              const Text('주차 자리 확인 요청', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                              const SizedBox(height: 8),
                              ParkingAnswerForm(key: ValueKey(r.id), request: r),
                            ]),
                          ),
                      // 270차: 주차 중인 차 — 차량 번호·방·인원 (관리자 웹과 같은 칸)
                      const SizedBox(height: 18),
                      const Text('주차 중인 차', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: _navy)),
                      const SizedBox(height: 8),
                      Container(
                        key: const ValueKey('parkedCarsPanel'), // 위 요청 카드 수가 바뀌어도 패널(리스너)을 새로 만들지 않게
                        padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                        child: const ParkedCarsPanel(by: 'pad', large: true),
                      ),
                      const SizedBox(height: 18),
                      const Text('최근 확인 요청', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: _navy)),
                      const SizedBox(height: 8),
                      if (!snap.hasData)
                        const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
                      else if (list.isEmpty)
                        const Text('아직 기록이 없어요.', style: TextStyle(color: Colors.black45, fontSize: 16))
                      else
                        Container(
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                          child: Column(children: [
                            for (final r in list)
                              ListTile(
                                leading: Text(_hm(r.requestedAt),
                                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: _navy)),
                                title: Text(r.note.isEmpty ? '주차 자리 확인' : r.note, style: const TextStyle(fontSize: 16)),
                                subtitle: r.status == 'answered'
                                    ? Text('${_hm(r.answeredAt)} 답함 · ${r.answeredBy == 'web' ? '관리자 웹' : '매장 패드'}')
                                    : null,
                                trailing: _chip(r, now),
                              ),
                          ]),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

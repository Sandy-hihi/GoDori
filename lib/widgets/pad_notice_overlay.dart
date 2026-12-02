import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:boardpad/l10n/guest_language.dart';
import 'package:boardpad/services/admin_session.dart';
import 'package:boardpad/services/pad_notice.dart';
import 'package:boardpad/services/store_features.dart';
import 'package:boardpad/widgets/home/home_theme.dart';

/// 206차: 손님 패드 팝업 공지 — main.dart MaterialApp.builder에서 모든 화면 위에 덮어 씀(OrderReadyOverlay와 같은 방식)
/// - 방 패드로 로그인했을 때만(토큰 pad·store·room ≥ 1) settings/padNotice 문서 하나를 구독 (관리자 패드·로그아웃은 아무것도 안 함)
/// - 새 공지(id)가 오고 보여 줄 시간(expiresAt) 안이면 큰 창 + 알림 소리(order_ready.mp3)
/// - [확인]을 누른 공지 id는 패드에 저장 → 다시 켜도 같은 공지는 다시 안 뜸. 시간이 지나거나 관리자가 내리면 저절로 닫힘
/// - 220차: 공지의 rooms(고른 방)·occupiedOnly(손님이 있는 방만). 손님 여부 = 최근 30분 안에 이 태블릿 화면을 누름
///   (모든 터치를 여기서 셈 — 서버에 안 알림). 손님이 없는 방에 뜬 공지는 30초 뒤 저절로 닫힘
/// - 223차: 토스 포스 연동 매장(features.tossPos)이면 자기 방 roomStatus도 봄 — 포스에 계산서가 열려 있으면 손님 있음,
///   포스에서 정산이 끝나면(settledAt) 그 전 터치는 안 셈. 매장 문서·방 문서 하나씩(PadIdleHome·OrderReadyOverlay도 보는 문서라
///   같은 구독을 Firestore가 나눠 씀 — 읽기 추가 거의 없음). 연동 안 한 매장은 220차 그대로(터치만)
class PadNoticeOverlay extends StatefulWidget {
  final Widget child;
  const PadNoticeOverlay({super.key, required this.child});

  @override
  State<PadNoticeOverlay> createState() => _PadNoticeOverlayState();
}

class _PadNoticeOverlayState extends State<PadNoticeOverlay> {
  StreamSubscription<User?>? _authSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _storeSub; // 223차: 토스 연동 켜짐·꺼짐
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _roomSub; // 223차: 자기 방 roomStatus
  bool _posBusy = false; // 223차: 포스에 손님이 있음
  DateTime? _settledAt; // 223차: 포스에서 이 방 정산이 끝난 때
  String? _store;
  int _room = 0;
  int _gen = 0;
  DateTime? _lastTouch; // 220차: 마지막으로 화면을 누른 때 (켠 뒤 아직 안 눌렀으면 null = 손님 없음)
  Timer? _emptyClose; // 220차: 손님 없는 방 30초 닫기
  PadNotice? _notice; // 지금 보여 주는 공지
  String? _seen; // [확인]을 누른 공지 id
  final Set<String> _rung = {}; // 소리를 낸 공지 id (이번 실행)
  Timer? _expire;
  final _player = AudioPlayer();

  static String _prefKey(String store) => 'padNoticeSeen/$store';

  @override
  void initState() {
    super.initState();
    try {
      _authSub = FirebaseAuth.instance.idTokenChanges().listen(_onUser);
    } catch (_) {
      // Firebase 초기화 전(시험 등) — 공지 없이
    }
  }

  Future<void> _onUser(User? user) async {
    final gen = ++_gen;
    String? store;
    var room = 0;
    if (user != null) {
      try {
        final claims = await tokenClaimsOf(user);
        final r = claims?['room'];
        if (claims?['pad'] == true && claims?['store'] is String && r is num && r >= 1) {
          store = claims!['store'] as String;
          room = r.toInt();
        }
      } catch (_) {
        return; // 토큰을 잠깐 못 읽음 — 지금 구독 그대로
      }
    }
    if (gen != _gen || (store == _store && room == _room)) return;
    _store = store;
    _room = room;
    await _sub?.cancel();
    _sub = null;
    await _storeSub?.cancel();
    _storeSub = null;
    _watchRoom(false);
    _expire?.cancel();
    if (mounted) setState(() => _notice = null);
    if (store == null) return;
    try {
      _seen = (await SharedPreferences.getInstance()).getString(_prefKey(store));
    } catch (_) {}
    if (gen != _gen) return;
    _sub = FirebaseFirestore.instance
        .collection('stores')
        .doc(store)
        .collection('settings')
        .doc('padNotice')
        .snapshots() // 문서 하나 — 사용량 집계 생략
        .listen(_onNotice, onError: (e) => debugPrint('PadNoticeOverlay: $e'));
    // 223차: 토스 포스 연동 매장이면 자기 방 포스 상태도
    _storeSub = FirebaseFirestore.instance.collection('stores').doc(store).snapshots().listen(
          (s) => _watchRoom(StoreFeatures.fromStoreData(s.data()).tossPos),
          onError: (e) => debugPrint('PadNoticeOverlay store: $e'),
        );
  }

  void _watchRoom(bool on) {
    if (!on) {
      _roomSub?.cancel();
      _roomSub = null;
      _posBusy = false;
      _settledAt = null;
      return;
    }
    if (_roomSub != null || _store == null || _room < 1) return;
    _roomSub = FirebaseFirestore.instance
        .collection('stores')
        .doc(_store)
        .collection('roomStatus')
        .doc('$_room')
        .snapshots()
        .listen((s) {
      final d = s.data();
      _posBusy = PadNotice.posBusyOf(d);
      final at = d?['settledAt'];
      _settledAt = at is String ? DateTime.tryParse(at) : null;
    }, onError: (e) => debugPrint('PadNoticeOverlay roomStatus: $e'));
  }

  bool get _occupied => PadNotice.occupiedNow(
        now: DateTime.now(),
        lastTouch: _lastTouch,
        posBusy: _posBusy,
        settledAt: _settledAt,
      );

  void _onNotice(DocumentSnapshot<Map<String, dynamic>> snap) {
    final n = PadNotice.fromData(snap.data());
    _expire?.cancel();
    _emptyClose?.cancel();
    final now = DateTime.now();
    final occupied = _occupied;
    // 220차: 고른 방이 아니거나, '손님 있는 방만'인데 손님이 없으면 안 띄움
    if (n == null || n.id == _seen || !n.activeAt(now) || !n.forRoom(_room, occupied: occupied)) {
      if (mounted) setState(() => _notice = null);
      return;
    }
    // 220차: 손님이 없는 방에 뜬 공지는 30초 뒤 저절로 닫힘 ([확인]을 누른 것처럼 다시 안 뜸)
    if (!occupied) {
      _emptyClose = Timer(PadNotice.emptyRoomClose, () {
        if (mounted && _notice?.id == n.id && !_occupied) _dismiss();
      });
    }
    if (_rung.add(n.id)) _player.play(AssetSource('sounds/order_ready.mp3')).catchError((_) {});
    if (n.expiresAt != null) {
      _expire = Timer(n.expiresAt!.difference(now), () {
        if (mounted) setState(() => _notice = null);
      });
    }
    if (mounted) setState(() => _notice = n); // 번역이 늦게 도착해도 같은 창에서 글만 바뀜
  }

  Future<void> _dismiss() async {
    final n = _notice;
    if (n == null) return;
    setState(() => _notice = null);
    _seen = n.id;
    try {
      if (_store != null) await (await SharedPreferences.getInstance()).setString(_prefKey(_store!), n.id);
    } catch (_) {}
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _sub?.cancel();
    _storeSub?.cancel();
    _roomSub?.cancel();
    _expire?.cancel();
    _emptyClose?.cancel();
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = _notice;
    // 220차: 모든 터치를 셈(손님이 있는지) — 화면 동작은 그대로(Listener는 터치를 가로채지 않음)
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _lastTouch = DateTime.now(),
      child: Stack(
      children: [
        widget.child,
        if (n != null)
          Positioned.fill(
            child: Material(
              color: Colors.black54,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Material(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(28),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(36, 32, 36, 28),
                        child: ListenableBuilder(
                          listenable: GuestLanguage.instance,
                          builder: (context, _) {
                            final code = GuestLanguage.instance.code;
                            final text = n.textFor(code);
                            return Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 72,
                                  height: 72,
                                  decoration: BoxDecoration(color: kOrange.withValues(alpha: 0.12), shape: BoxShape.circle),
                                  child: const Icon(Icons.campaign_rounded, color: kOrange, size: 40),
                                ),
                                const SizedBox(height: 16),
                                const GuestText('매장 안내',
                                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: kMuted)),
                                const SizedBox(height: 12),
                                PadNoticeText(code == 'ko' ? koreanKeepAll(text) : text, semanticsLabel: text),
                                const SizedBox(height: 28),
                                SizedBox(
                                  width: double.infinity,
                                  height: 60,
                                  child: FilledButton(
                                    onPressed: _dismiss,
                                    style: FilledButton.styleFrom(
                                      backgroundColor: kOrange,
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                                    ),
                                    child: const GuestText('확인',
                                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white)),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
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

/// 220차: 공지 글 모양 — 손님 패드 창과 관리자 미리보기가 같은 글꼴·크기·줄 간격 (줄바꿈이 똑같이 보이게)
class PadNoticeText extends StatelessWidget {
  final String text;
  final String? semanticsLabel;
  const PadNoticeText(this.text, {super.key, this.semanticsLabel});

  static const style = TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: kInk, height: 1.4);

  /// 카드 안 글 폭 (카드 최대 620 - 바깥 여백 24×2 - 안 여백 36×2) — 미리보기도 이 폭·패드 글자 배율(1.1)로
  static const width = 500.0;

  @override
  Widget build(BuildContext context) =>
      Text(text, textAlign: TextAlign.center, semanticsLabel: semanticsLabel, style: style);
}

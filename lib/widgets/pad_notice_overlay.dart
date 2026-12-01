import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:boardpad/l10n/guest_language.dart';
import 'package:boardpad/services/admin_session.dart';
import 'package:boardpad/services/pad_notice.dart';
import 'package:boardpad/widgets/home/home_theme.dart';

/// 206차: 손님 패드 팝업 공지 — main.dart MaterialApp.builder에서 모든 화면 위에 덮어 씀(OrderReadyOverlay와 같은 방식)
/// - 방 패드로 로그인했을 때만(토큰 pad·store·room ≥ 1) settings/padNotice 문서 하나를 구독 (관리자 패드·로그아웃은 아무것도 안 함)
/// - 새 공지(id)가 오고 보여 줄 시간(expiresAt) 안이면 큰 창 + 알림 소리(order_ready.mp3)
/// - [확인]을 누른 공지 id는 패드에 저장 → 다시 켜도 같은 공지는 다시 안 뜸. 시간이 지나거나 관리자가 내리면 저절로 닫힘
class PadNoticeOverlay extends StatefulWidget {
  final Widget child;
  const PadNoticeOverlay({super.key, required this.child});

  @override
  State<PadNoticeOverlay> createState() => _PadNoticeOverlayState();
}

class _PadNoticeOverlayState extends State<PadNoticeOverlay> {
  StreamSubscription<User?>? _authSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sub;
  String? _store;
  int _gen = 0;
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
    if (user != null) {
      try {
        final claims = await tokenClaimsOf(user);
        final r = claims?['room'];
        if (claims?['pad'] == true && claims?['store'] is String && r is num && r >= 1) store = claims!['store'] as String;
      } catch (_) {
        return; // 토큰을 잠깐 못 읽음 — 지금 구독 그대로
      }
    }
    if (gen != _gen || store == _store) return;
    _store = store;
    await _sub?.cancel();
    _sub = null;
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
  }

  void _onNotice(DocumentSnapshot<Map<String, dynamic>> snap) {
    final n = PadNotice.fromData(snap.data());
    _expire?.cancel();
    final now = DateTime.now();
    if (n == null || n.id == _seen || !n.activeAt(now)) {
      if (mounted) setState(() => _notice = null);
      return;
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
    _expire?.cancel();
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = _notice;
    return Stack(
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
                                Text(
                                  code == 'ko' ? koreanKeepAll(text) : text,
                                  textAlign: TextAlign.center,
                                  semanticsLabel: text,
                                  style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: kInk, height: 1.4),
                                ),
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
    );
  }
}

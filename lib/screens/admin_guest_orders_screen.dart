import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import 'package:boardpad/services/alert_sound_service.dart';
import 'package:boardpad/services/store_features.dart';
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/admin_sidebar.dart';
import 'package:boardpad/widgets/guest_awaiting_panel.dart';

/// 330차: 관리자 웹 '주문 받기' — 손님 폰(QR) 주문을 수락·거절하는 화면. 패드 없는 새 매장은 이 화면이 주문 접수 창구예요.
///   운영자가 '손님 폰 주문(QR)'을 켠 매장에만 사이드바에 보임. 내용은 GuestAwaitingPanel(관리자 패드와 같은 구역)
///   브라우저는 사용자가 한 번 누르기 전엔 소리를 못 내서 [소리 켜기]를 먼저 눌러 둬야 해요(이 화면을 열어 둔 동안만).
class AdminGuestOrdersScreen extends StatefulWidget {
  const AdminGuestOrdersScreen({super.key});

  @override
  State<AdminGuestOrdersScreen> createState() => _AdminGuestOrdersScreenState();
}

class _AdminGuestOrdersScreenState extends State<AdminGuestOrdersScreen> {
  final _player = AudioPlayer();
  bool _soundOn = false;
  StoreFeatures? _features; // 358차: 안내 문구를 매장이 쓰는 기능(포스·재고)에 맞게

  @override
  void initState() {
    super.initState();
    _features = StoreFeaturesService.last;
    if (_features == null) {
      StoreFeaturesService.load().then((f) {
        if (mounted) setState(() => _features = f);
      });
    }
    AlertSounds.instance.attach(); // 새 주문 소리 설정(매장 설정 '알림음')을 받아 옴
  }

  @override
  void dispose() {
    AlertSounds.instance.detach();
    _player.dispose();
    super.dispose();
  }

  // 358차: 토스 POS·재고를 안 쓰는 매장에 '포스·재고에 반영돼요'라고 나오지 않게
  String _subtitle() {
    final f = _features;
    final parts = [if (f?.tossPos == true) '포스', if (f?.stockOn == true) '재고'];
    return '손님이 폰으로 보낸 주문을 확인해 수락하면 접수돼요.${parts.isEmpty ? '' : ' 수락하면 ${parts.join('·')}에 반영돼요.'}';
  }

  void _playNew() {
    if (_soundOn) AlertSounds.instance.play(AlertSoundKind.order, _player);
  }

  Future<void> _toggleSound() async {
    final on = !_soundOn;
    setState(() => _soundOn = on);
    if (on) await AlertSounds.instance.play(AlertSoundKind.order, _player); // 눌렀을 때 한 번 들려 줌(소리 확인 + 브라우저 허용)
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kAdminPageBg,
      body: Row(
        children: [
          AdminSidebar(currentScreen: 'guestOrders', onNavigate: (s) => AdminSidebar.go(context, s)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: adminPagePadding(context, bottom: false),
                  child: AdminPageHeader(
                    icon: Icons.notifications_active_outlined,
                    title: '주문 받기',
                    subtitle: _subtitle(),
                    actions: [
                      OutlinedButton.icon(
                        onPressed: _toggleSound,
                        icon: Icon(_soundOn ? Icons.volume_up_rounded : Icons.volume_off_rounded, size: 18),
                        label: Text(_soundOn ? '소리 켜짐' : '소리 켜기'),
                      ),
                    ],
                  ),
                ),
                Expanded(child: GuestAwaitingPanel(onNew: _playNew)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

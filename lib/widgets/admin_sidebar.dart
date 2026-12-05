import 'package:flutter/material.dart';
import 'package:boardpad/screens/admin_web_login_screen.dart';
import 'package:boardpad/screens/admin_menu_manage_screen.dart';
import 'package:boardpad/screens/admin_game_manage_screen.dart';
import 'package:boardpad/screens/admin_event_manage_screen.dart';
import 'package:boardpad/screens/admin_notice_manage_screen.dart';
import 'package:boardpad/screens/admin_home_layout_screen.dart';
import 'package:boardpad/screens/admin_store_settings_screen.dart';
import 'package:boardpad/screens/admin_room_board_screen.dart';
import 'package:boardpad/screens/admin_translation_screen.dart';
import 'package:boardpad/screens/admin_stock_screen.dart';
import 'package:boardpad/screens/admin_order_log_screen.dart';
import 'package:boardpad/services/admin_session.dart';
import 'package:boardpad/services/store_features.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/screens/admin_pad_notice_screen.dart';
import 'package:boardpad/screens/admin_suggestion_screen.dart';
import 'package:boardpad/screens/admin_parking_screen.dart';
import 'package:boardpad/screens/admin_tasks_screen.dart';
import 'package:boardpad/screens/admin_staff_screen.dart';

/// currentScreen: 'menu' | 'game' | 'event' | 'notice' | 'home' | 'store' | 'rooms' | 'translate'(120차 번역 관리)
/// 112차: 'rooms'(방 현황판)는 사이드바가 직접 엶(AdminSidebar.go) — (룰 영상 통계는 운영자 페이지로 옮김)
/// 148차: 'stock'(재고관리) — 재고관리를 신청한 매장(features.stock)만 보임(_StockGate)
/// 233차: 'parking'(주차 관리) — 운영자 허용 && 사장님 사용(parkingOn)만 보임(_StockGate(test:))
/// 237차: 'tasks'(업무 분배) — tasksOn일 때만
/// 256차: 'staff'(직원 관리) — 재고관리나 업무 분배를 쓰는 매장만(_staffOn)
/// 예전 화면들의 onNavigate 목록을 고치지 않아도 되게. 새 화면은 onNavigate에 AdminSidebar.go를 넘김
class AdminSidebar extends StatelessWidget {
  final String currentScreen;
  final void Function(String screen) onNavigate;

  const AdminSidebar({super.key, required this.currentScreen, required this.onNavigate});

  static const _selfOpened = {'staff', 'tasks', 'parking', 'rooms', 'translate', 'stock', 'orderLog', 'padNotice', 'suggest'}; // suggest = 건의함(221차) // padNotice = 패드 공지 보내기(220차 — 창 → 탭) // orderLog = 주문 기록(159차)

  /// 관리자 웹 화면 바꾸기 (애니메이션 없이 바꿔 끼움)
  static void go(BuildContext context, String screen) {
    final Widget? target = switch (screen) {
      'menu' => const AdminMenuManageScreen(),
      'game' => const AdminGameManageScreen(),
      'event' => const AdminEventManageScreen(),
      'notice' => const AdminNoticeManageScreen(),
      'home' => const AdminHomeLayoutScreen(),
      'store' => const AdminStoreSettingsScreen(),
      'rooms' => const AdminRoomBoardScreen(),
      'translate' => const AdminTranslationScreen(),
      'stock' => const AdminStockScreen(),
      'orderLog' => const AdminOrderLogScreen(),
      'padNotice' => const AdminPadNoticeScreen(),
      'suggest' => const AdminSuggestionScreen(),
      'parking' => const AdminParkingScreen(),
      'tasks' => const AdminTasksScreen(),
      'staff' => const AdminStaffScreen(), // 256차
      _ => null,
    };
    if (target == null) return;
    Navigator.pushReplacement(
      context,
      PageRouteBuilder(
        pageBuilder: (_, _, _) => target,
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
      ),
    );
  }

  void _open(BuildContext context, String screen) =>
      _selfOpened.contains(screen) ? go(context, screen) : onNavigate(screen);

  // 화면 폭이 이보다 좁으면(폰·아이패드 세로) 글자 없는 아이콘 줄(64px)로 접음 (81차)
  static const double compactBelow = 900;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.sizeOf(context).width < compactBelow) return _buildRail(context);
    // ListTile의 선택 배경·클릭 효과가 보이도록 Container(color) 대신 Material로 배경을 칠함
    return Material(
      color: const Color(0xFF1E2B3C),
      child: SizedBox(
      width: 250,
      child: Column(
        children: [
          // 제목: '<매장 이름> 관리자' (매장 이름이 없으면 '고도리 관리자')
          Padding(
            padding: const EdgeInsets.all(24.0),
            child: ValueListenableBuilder<String>(
              valueListenable: StoreScope.nameListenable,
              builder: (context, name, _) {
                if (name.isEmpty) StoreScope.ensureName();
                return Text(
                  name.isEmpty ? '고도리 관리자' : '$name 관리자',
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: name.length > 8 ? 20 : 24,
                    fontWeight: FontWeight.bold,
                  ),
                );
              },
            ),
          ),
          const Divider(color: Colors.white24),
          // 112차: 메뉴가 늘어서 화면이 낮으면 넘치지 않게 스크롤
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
              _buildItem(Icons.restaurant_menu, '음식 메뉴 관리', 'menu'),
              _buildItem(Icons.casino, '보드게임 관리', 'game'),
              _buildItem(Icons.campaign, '이벤트 관리', 'event'),
              _buildItem(Icons.info_outline, '공지 관리', 'notice'),
              _buildItem(Icons.dashboard_customize_outlined, '홈 화면 꾸미기', 'home'),
              _buildItem(Icons.storefront_outlined, '매장 설정', 'store'),
              _buildItem(Icons.translate_rounded, '번역 관리', 'translate'),
              const Divider(color: Colors.white24),
              _buildItem(Icons.campaign_rounded, '패드 공지 보내기', 'padNotice'), // 206차
              _buildItem(Icons.meeting_room_outlined, '방 현황판', 'rooms'),
              _buildItem(Icons.receipt_long_outlined, '주문 기록', 'orderLog'), // 159차
              _StockGate(child: _buildItem(Icons.inventory_2_outlined, '재고관리', 'stock')),
              _StockGate(test: _tasksOn, child: _buildItem(Icons.checklist_rounded, '업무 분배', 'tasks')), // 237차
              _StockGate(test: _staffOn, child: _buildItem(Icons.badge_outlined, '직원 관리', 'staff')), // 256차
              _StockGate(test: _parkingOn, child: _buildItem(Icons.local_parking_rounded, '주차 관리', 'parking')), // 233차
              const Divider(color: Colors.white24),
              _buildItem(Icons.forum_outlined, '건의함', 'suggest'), // 221차
              ],
            ),
          ),
          const Divider(color: Colors.white24),
          ListTile(
            leading: const Icon(Icons.logout, color: Colors.white54),
            title: const Text('로그아웃', style: TextStyle(color: Colors.white54)),
            onTap: () => _logout(context),
          ),
          const SizedBox(height: 8),
        ],
      ),
      ),
    );
  }

  Future<void> _logout(BuildContext context) async {
    await AdminSession.signOut();
    if (!context.mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      PageRouteBuilder(
        pageBuilder: (_, _, _) => const AdminWebLoginScreen(),
        transitionDuration: Duration.zero,
      ),
      (route) => false,
    );
  }

  // 좁은 화면용: 아이콘만 세로로 (길게 누르면 이름 표시)
  Widget _buildRail(BuildContext context) {
    Widget item(IconData icon, String label, String screen) {
      final bool selected = currentScreen == screen;
      return Tooltip(
        message: label,
        child: Material(
          color: selected ? Colors.white12 : Colors.transparent,
          child: InkWell(
            onTap: selected ? null : () => _open(context, screen),
            child: SizedBox(
              height: 56,
              child: Center(child: Icon(icon, color: selected ? Colors.white : Colors.white54)),
            ),
          ),
        ),
      );
    }

    return Material(
      color: const Color(0xFF1E2B3C),
      child: SizedBox(
        width: 64,
        child: SafeArea(
          right: false,
          child: Column(
            children: [
              const SizedBox(height: 16),
              const Text('고도리', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              const Divider(color: Colors.white24, height: 1),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.zero,
                  children: [
                  item(Icons.restaurant_menu, '음식 메뉴 관리', 'menu'),
                  item(Icons.casino, '보드게임 관리', 'game'),
                  item(Icons.campaign, '이벤트 관리', 'event'),
                  item(Icons.info_outline, '공지 관리', 'notice'),
                  item(Icons.dashboard_customize_outlined, '홈 화면 꾸미기', 'home'),
                  item(Icons.storefront_outlined, '매장 설정', 'store'),
                  item(Icons.translate_rounded, '번역 관리', 'translate'),
                  const Divider(color: Colors.white24, height: 1),
                  item(Icons.campaign_rounded, '패드 공지 보내기', 'padNotice'), // 206차
                  item(Icons.meeting_room_outlined, '방 현황판', 'rooms'),
                  item(Icons.receipt_long_outlined, '주문 기록', 'orderLog'), // 159차
                  _StockGate(child: item(Icons.inventory_2_outlined, '재고관리', 'stock')),
                  _StockGate(test: _tasksOn, child: item(Icons.checklist_rounded, '업무 분배', 'tasks')), // 237차
                  _StockGate(test: _staffOn, child: item(Icons.badge_outlined, '직원 관리', 'staff')), // 256차
                  _StockGate(test: _parkingOn, child: item(Icons.local_parking_rounded, '주차 관리', 'parking')), // 233차
                  const Divider(color: Colors.white24, height: 1),
                  item(Icons.forum_outlined, '건의함', 'suggest'), // 221차
                      ],
                ),
              ),
              const Divider(color: Colors.white24, height: 1),
              Tooltip(
                message: '로그아웃',
                child: InkWell(
                  onTap: () => _logout(context),
                  child: const SizedBox(height: 56, child: Center(child: Icon(Icons.logout, color: Colors.white54))),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildItem(IconData icon, String label, String screen) {
    final bool selected = currentScreen == screen;
    return Builder(
      builder: (context) => ListTile(
        leading: Icon(icon, color: selected ? Colors.white : Colors.white54),
        title: Text(label, style: TextStyle(color: selected ? Colors.white : Colors.white54)),
        selected: selected,
        selectedTileColor: Colors.white12,
        onTap: selected ? () {} : () => _open(context, screen),
      ),
    );
  }
}

/// 148차: 재고관리를 신청한 매장(stores/{매장}.features.stock — 운영자가 켬)만 사이드바 줄을 보임
/// 구독은 State에서 한 번만(100차 규칙), 처음엔 마지막으로 받은 값(StoreFeaturesService.last)으로 그려 깜빡임 없게
bool _stockOn(StoreFeatures f) => f.stockOn;
bool _parkingOn(StoreFeatures f) => f.parkingOn; // 233차
bool _tasksOn(StoreFeatures f) => f.tasksOn; // 237차
bool _staffOn(StoreFeatures f) => f.stockOn || f.tasksOn; // 256차: 직원 명단은 재고 앱 로그인·업무 완료 이름에 씀

class _StockGate extends StatefulWidget {
  final Widget child;
  final bool Function(StoreFeatures f) test; // 233차: 어떤 기능이 켜졌을 때 보일지 (기본 재고관리)
  const _StockGate({required this.child, this.test = _stockOn});

  @override
  State<_StockGate> createState() => _StockGateState();
}

class _StockGateState extends State<_StockGate> {
  late final Stream<StoreFeatures> _features = StoreFeaturesService.watch();

  @override
  Widget build(BuildContext context) => StreamBuilder<StoreFeatures>(
        stream: _features,
        initialData: StoreFeaturesService.last,
        builder: (context, snap) =>
            (snap.data != null && widget.test(snap.data!)) ? widget.child : const SizedBox.shrink(), // 232차: 허용 && 사용
      );
}

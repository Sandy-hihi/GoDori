import 'package:boardpad/l10n/guest_language.dart';
import 'package:flutter/material.dart';
import 'package:boardpad/screens/event_screen.dart';
import 'package:boardpad/screens/food_order_screen.dart';
import 'package:boardpad/screens/game_list_screen.dart';
import 'package:boardpad/screens/game_tools_screen.dart';
import 'package:boardpad/screens/notice_screen.dart';
import 'package:boardpad/screens/order_history_screen.dart';

/// 홈 화면(L 디자인) 공통 색과 작은 부품

const kInk = Color(0xFF26211C);
const kBg = Color(0xFFF4F0E8);
const kOrange = Color(0xFFE2711D);
const kBlue = Color(0xFF2459A8);
const kMuted = Color(0xFF7A7266);
const kBody = Color(0xFF5C554B);
const kLine = Color(0xFFE6E1D7);
const kPurpleBg = Color(0xFFEFE7FB);
const kPurple = Color(0xFF6B3FC4);
const kCreamCard = Color(0xFFFFF7EA);
const kAmber = Color(0xFFF0B35A);

/// 159차: 손님 패드 글자 배율 (main.dart guestTextScale가 이 값을 씀)
/// 196차: 관리자 웹 '홈 화면 꾸미기' 미리보기(HomeView preview)도 이 배율로 그림 — 예전엔 미리보기만 1.0이라
/// 미리보기에선 한 줄인 문구가 패드에선 끝 글자(…요!)가 다음 줄로 넘어갔음
const double kGuestTextScale = 1.1;

/// 손님 패드 화면 이동 — 왼쪽 메뉴처럼 애니메이션 없이 바로 바뀜 (덮이며 밀려 들어오는 효과 없음)
Route<T> padRoute<T>(Widget page, {RouteSettings? settings}) => PageRouteBuilder<T>(
      settings: settings,
      pageBuilder: (_, _, _) => page,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
    );

void homeGo(BuildContext context, Widget page) {
  // 159차: 홈 검색창 등에 남아 있던 입력 포커스를 지움 — 홈 버튼으로 돌아왔을 때 키보드가 저절로 열리지 않게
  FocusManager.instance.primaryFocus?.unfocus();
  Navigator.push(context, padRoute(page));
}

/// 'games' | 'food' | 'recommended' | 'event' | 'notice' | 'tools'
void openHomeTarget(BuildContext context, String target, int? roomNumber) {
  switch (target) {
    case 'games':
      homeGo(context, GameListScreen(roomNumber: roomNumber));
      break;
    case 'recommended':
      homeGo(context, GameListScreen(roomNumber: roomNumber, initialTab: '추천'));
      break;
    case 'food':
      homeGo(context, FoodOrderScreen(roomNumber: roomNumber));
      break;
    case 'event':
      homeGo(context, EventScreen(roomNumber: roomNumber));
      break;
    case 'notice':
      homeGo(context, NoticeScreen(roomNumber: roomNumber));
      break;
    case 'tools':
      homeGo(context, GameToolsScreen(roomNumber: roomNumber));
      break;
    case 'orders':
      homeGo(context, OrderHistoryScreen(roomNumber: roomNumber));
      break;
  }
}

IconData homeTargetIcon(String target) {
  switch (target) {
    case 'games':
      return Icons.casino_outlined;
    case 'food':
      return Icons.restaurant;
    case 'recommended':
      return Icons.star_rounded;
    case 'event':
      return Icons.card_giftcard_outlined;
    case 'notice':
      return Icons.article_outlined;
    case 'tools':
      return Icons.timer_outlined;
    case 'orders':
      return Icons.receipt_long_outlined;
  }
  return Icons.arrow_forward;
}

/// 196차: 사장님이 '홈 화면 꾸미기'에서 고른 위젯 배경색 (GridItem options.bgColor)
/// HomeView가 위젯마다 둘러 주고, HomeCard·사진 카드·알약 버튼 등 위젯 바탕이 이 색을 먼저 씀(없으면 원래 색)
class HomeTileColor extends InheritedWidget {
  final Color? color;
  const HomeTileColor({super.key, required this.color, required super.child});

  static Color? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<HomeTileColor>()?.color;

  @override
  bool updateShouldNotify(HomeTileColor oldWidget) => oldWidget.color != color;
}

/// 위젯 바탕색: 사장님이 고른 색이 있으면 그 색, 없으면 [fallback]
Color homeTileColor(BuildContext context, Color fallback) => HomeTileColor.of(context) ?? fallback;

/// 둥근 카드 (누를 수 있으면 물결 효과)
class HomeCard extends StatelessWidget {
  final Color color;
  final VoidCallback? onTap;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;

  const HomeCard({
    super.key,
    this.color = Colors.white,
    this.onTap,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.radius = 22,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: homeTileColor(context, color), // 196차
      borderRadius: BorderRadius.circular(radius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// 아이콘 + 이름 하나짜리 1×1 바로가기 타일
class HomeShortcutTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color iconBg;
  final String label;
  final String? sub;
  final Color color;
  final Color textColor;
  final VoidCallback? onTap;

  const HomeShortcutTile({
    super.key,
    required this.icon,
    required this.label,
    this.sub,
    this.iconColor = kInk,
    this.iconBg = kBg,
    this.color = Colors.white,
    this.textColor = kInk,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    // 191차: 아이콘을 가운데 크게 (왼쪽 위 작은 아이콘 + 빈 흰 바탕이 허전해 보여서)
    return HomeCenteredTile(
      icon: icon,
      iconColor: iconColor,
      circleColor: iconBg == kBg ? iconColor.withValues(alpha: 0.12) : iconBg,
      color: color,
      onTap: onTap,
      children: [
        GuestText(label,
            maxLines: 1,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: textColor)),
        if (sub != null)
          // 267차: 안내 멘트가 '…'로 잘리지 않게 두 줄까지 (외국어는 더 김). 칸보다 길면 타일 전체가 같이 줄어듦
          GuestText(sub!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: textColor.withValues(alpha: 0.65))),
      ],
    );
  }
}

/// 1×1 타일: 가운데 큰 아이콘 동그라미 + 아래 글 (191차 — 이용안내·게임도구·시계·영업시간 등)
/// 칸이 작으면 내용 전체를 같이 줄여서 넘치지 않게 함
class HomeCenteredTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color circleColor;
  final Color color;
  final Widget? badge; // 동그라미 오른쪽 위 작은 표시 (영업 중 점 등)
  final List<Widget> children;
  final VoidCallback? onTap;

  const HomeCenteredTile({
    super.key,
    required this.icon,
    required this.children,
    this.iconColor = kInk,
    this.circleColor = Colors.white,
    this.color = Colors.white,
    this.badge,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return HomeCard(
      color: color,
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: LayoutBuilder(
        builder: (context, c) => Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SizedBox(
              width: c.maxWidth.isFinite ? c.maxWidth : 200,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        width: 64,
                        height: 64,
                        decoration: BoxDecoration(color: circleColor, shape: BoxShape.circle),
                        child: Icon(icon, color: iconColor, size: 34),
                      ),
                      if (badge != null) Positioned(right: 0, top: 2, child: badge!),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ...children,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 카드 윗줄: 아이콘 + 제목 + 꺾쇠
class HomeCardHeader extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final Color titleColor;
  final bool chevron;

  const HomeCardHeader({
    super.key,
    required this.icon,
    required this.title,
    this.iconColor = kOrange,
    this.titleColor = kInk,
    this.chevron = true,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: iconColor, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: GuestText(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: titleColor)),
        ),
        if (chevron) Icon(Icons.chevron_right, color: titleColor.withValues(alpha: 0.4)),
      ],
    );
  }
}

/// 흰 알약 버튼 (반 칸 높이 위젯용 — 추천 게임·인원별·장르별·난이도별)
class HomePillButton extends StatelessWidget {
  final IconData? icon;
  final Color iconColor;
  final Widget? leading; // 아이콘 대신 넣을 것 (난이도 색 점 등)
  final String label;
  final VoidCallback onTap;

  const HomePillButton({
    super.key,
    this.icon,
    this.iconColor = kInk,
    this.leading,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    GuestLocaleScope.maybeWatch(context);
    final labelSize = GuestLanguage.instance.code == 'en' ? 16.0 : 19.0;
    return Material(
      color: homeTileColor(context, Colors.white), // 196차
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (leading != null) ...[
                  leading!,
                  const SizedBox(width: 8),
                ] else if (icon != null) ...[
                  Icon(icon, size: 20, color: iconColor),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: GuestText(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: labelSize,
                        fontWeight: FontWeight.w800,
                        color: kInk,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

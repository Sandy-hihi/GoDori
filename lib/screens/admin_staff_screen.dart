import 'package:flutter/material.dart';

import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/admin_sidebar.dart';
import 'package:boardpad/widgets/staff_manage_panel.dart';

/// 256차 관리자 웹 '직원 관리' — 247차 직원 명단(업무 분배 [직원]·재고관리 [직원 아이디] 탭에 있던 것)을 사이드바 메뉴 하나로
///   직원 추가·이름 바꾸기·재고 앱 아이디/비밀번호 초기화·그만둠·명단에서 빼기 (StaffManagePanel — 저장은 서버 /api/staff/save)
///   같은 명단을 매장 패드 업무 [완료] 이름 고르기와 재고 앱 개인 로그인이 같이 씀
///   사이드바에는 재고관리나 업무 분배를 쓰는 매장만 보임(admin_sidebar.dart _staffOn)
class AdminStaffScreen extends StatelessWidget {
  const AdminStaffScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kAdminPageBg,
      body: Row(
        children: [
          AdminSidebar(currentScreen: 'staff', onNavigate: (s) => AdminSidebar.go(context, s)),
          Expanded(
            child: Padding(
              padding: adminPagePadding(context),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AdminPageHeader(
                    icon: Icons.badge_rounded,
                    title: '직원 관리',
                    subtitle: '직원마다 재고 앱 아이디를 만들고, 그만둔 직원은 로그인을 막아요. 재고·업무 기록에 이 이름이 남아요.',
                  ),
                  SizedBox(height: 6),
                  Expanded(child: StaffManagePanel()),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

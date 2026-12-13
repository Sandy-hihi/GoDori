import 'package:boardpad/widgets/admin_page.dart';
import 'package:flutter/material.dart';

import 'package:boardpad/widgets/admin_sidebar.dart';
import 'package:boardpad/widgets/unsaved_guard.dart';
import 'package:boardpad/widgets/pad_notice_sender.dart';

/// 220차: 관리자 웹 '패드 공지 보내기' 탭 (예전 206차엔 창) — 내용은 PadNoticePanel(관리자 패드 화면과 공용)
class AdminPadNoticeScreen extends StatelessWidget {
  const AdminPadNoticeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F8),
      body: Row(
        children: [
          AdminSidebar(
            currentScreen: 'padNotice',
            onNavigate: (s) => AdminSidebar.go(context, s),
            // 372차: 쓰다 만 공지가 있으면 물어봄
            beforeLeave: () => UnsavedGuard.instance.confirmLeave(
              context,
              title: '작성 중인 공지가 있어요',
              body: '쓰거나 고친 공지를 아직 보내지 않았어요.',
              notice: '보내지 않고 나가면 쓴 글이 사라져요.',
              discardLabel: '보내지 않고 나가기',
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  // 299차: 모든 관리자 탭 공통 제목 줄·여백
                  padding: adminPagePadding(context, bottom: false),
                  child: const AdminPageHeader(
                    icon: Icons.campaign_rounded,
                    title: '패드 공지 보내기',
                    subtitle: '손님 패드에 큰 안내 창을 띄워요. 마감 안내·잠시 주문 불가 같은 알림에 써요.',
                  ),
                ),
                const Expanded(child: PadNoticePanel()),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

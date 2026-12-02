import 'package:flutter/material.dart';

import 'package:boardpad/widgets/admin_sidebar.dart';
import 'package:boardpad/widgets/pad_notice_sender.dart';

/// 220차: 관리자 웹 '패드 공지 보내기' 탭 (예전 206차엔 창) — 내용은 PadNoticePanel(관리자 패드 화면과 공용)
class AdminPadNoticeScreen extends StatelessWidget {
  const AdminPadNoticeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 700;
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F8),
      body: Row(
        children: [
          AdminSidebar(currentScreen: 'padNotice', onNavigate: (s) => AdminSidebar.go(context, s)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(narrow ? 16 : 28, narrow ? 16 : 32, narrow ? 16 : 28, 0),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('패드 공지 보내기', style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
                      SizedBox(height: 4),
                      Text('손님 패드에 큰 안내 창을 띄워요. 마감 안내·잠시 주문 불가 같은 알림에 써요.',
                          style: TextStyle(color: Colors.black54)),
                    ],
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

import 'package:flutter/material.dart';

import 'package:boardpad/widgets/parking_pad.dart';
import 'package:boardpad/widgets/stock_pad.dart';
import 'package:boardpad/widgets/tasks_pad.dart';

/// 232차: 매장용 패드(방 0)의 [업무]·[재고]·[주차] 탭 (claude/매장패드-업그레이드-계획.md)
/// 탭은 운영자 허용 && 사장님 사용일 때만 생김(admin_order_screen.dart _keysFor).
/// 1단계(232차)에선 자리만 — 2단계 주차(233차 ParkingPadPanel), 3단계 업무, 4단계 재고에서 이 파일의 화면을 채움.
/// 직원·사장님용 화면이라 한국어만(손님 패드 다국어 대상 아님)
class AdminPadFeatureTab extends StatelessWidget {
  const AdminPadFeatureTab({super.key, required this.feature});

  /// 'tasks' · 'stock' · 'parking'
  final String feature;

  @override
  Widget build(BuildContext context) {
    if (feature == 'parking') return const ParkingPadPanel(); // 233차
    if (feature == 'tasks') return const TasksPadPanel(); // 237차
    if (feature == 'stock') return const StockPadPanel(); // 239차
    final (icon, title, desc) = switch (feature) {
      'tasks' => (Icons.checklist_rounded, '업무', '지금 타임의 할 일을 보고 [완료]를 누르는 화면이 여기에 생겨요.'),
      'stock' => (Icons.inventory_2_outlined, '재고', '재고 숫자를 넣고, 떨어진 품목을 [재고 부족]으로 알리는 화면이 여기에 생겨요.'),
      _ => (Icons.local_parking_rounded, '주차', '사장님의 주차 자리 확인 요청에 [있음]·[없음]으로 답하는 화면이 여기에 생겨요.'),
    };
    return ColoredBox(
      color: const Color(0xFFF4F6F8),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Card(
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(icon, size: 48, color: const Color(0xFF1E2B3C)),
                  const SizedBox(height: 12),
                  Text('$title — 준비 중', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Text(desc, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, color: Colors.black54, height: 1.5)),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import 'package:boardpad/widgets/admin_page.dart';

/// 운영자 페이지 공용 쪽 넘기기 (309차) — 길어지는 목록 아래에 붙임. 쪽이 하나뿐이면 안 보임.
/// page는 0부터. 목록은 [OpsPager.slice]로 잘라 씀.
class OpsPager extends StatelessWidget {
  final int page;
  final int total;
  final int pageSize;
  final ValueChanged<int> onPage;
  const OpsPager({super.key, required this.page, required this.total, required this.pageSize, required this.onPage});

  static int pages(int total, int pageSize) => (total / pageSize).ceil();

  /// 현재 쪽 번호를 범위 안으로 맞추고 그 쪽의 항목만 돌려줌
  static List<T> slice<T>(List<T> all, int page, int pageSize) {
    final p = pages(all.length, pageSize);
    final cur = p == 0 ? 0 : page.clamp(0, p - 1);
    return all.skip(cur * pageSize).take(pageSize).toList();
  }

  @override
  Widget build(BuildContext context) {
    final n = pages(total, pageSize);
    if (n <= 1) return const SizedBox.shrink();
    final cur = page.clamp(0, n - 1);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(children: [
        AdminToolGroup(children: [
          AdminToolButton(icon: Icons.chevron_left, label: '이전', onPressed: cur > 0 ? () => onPage(cur - 1) : null),
          AdminToolButton(icon: Icons.chevron_right, label: '다음', onPressed: cur < n - 1 ? () => onPage(cur + 1) : null),
        ]),
        const SizedBox(width: 14),
        Text('${cur + 1} / $n쪽 · 총 $total개', style: const TextStyle(color: kAdminMuted, fontSize: 13)),
      ]),
    );
  }
}

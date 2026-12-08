import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';

import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';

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

/// 같은 크기 카드 격자 (309차) — 요약 타일·한도 막대 카드가 줄마다 폭·높이가 들쭉날쭉하지 않게.
/// 칸 폭은 한 줄에 몇 칸 들어가는지(minWidth 기준)로 정해서 똑같이 나누고, 같은 줄 카드는 가장 큰 카드 높이에 맞춤.
class OpsCardGrid extends StatelessWidget {
  final List<Widget> children;
  final double minWidth;
  final double gap;
  const OpsCardGrid({super.key, required this.children, this.minWidth = 220, this.gap = 12});

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, c) {
      final cols = ((c.maxWidth + gap) / (minWidth + gap)).floor().clamp(1, children.length);
      final rows = <Widget>[];
      for (var i = 0; i < children.length; i += cols) {
        final cells = <Widget>[];
        for (var k = 0; k < cols; k++) {
          if (k > 0) cells.add(SizedBox(width: gap));
          cells.add(Expanded(child: i + k < children.length ? children[i + k] : const SizedBox.shrink()));
        }
        if (rows.isNotEmpty) rows.add(SizedBox(height: gap));
        rows.add(IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: cells)));
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
    });
  }
}

/// 매장 고르기 (309차) — 통계 탭 공용. 흰 둥근 칸 + 같은 폭 목록(예전 기본 드롭다운은 화면 폭만큼 늘어났음)
class OpsStorePicker extends StatelessWidget {
  final String value;
  final List<DropdownMenuItem<String>> items;
  final ValueChanged<String> onChanged;
  const OpsStorePicker({super.key, required this.value, required this.items, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 340),
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: kAdminBorder),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            value: items.any((i) => i.value == value) ? value : items.first.value,
            isExpanded: true,
            borderRadius: BorderRadius.circular(10),
            dropdownColor: Colors.white,
            icon: const Icon(Icons.unfold_more, size: 18, color: kAdminMuted),
            style: const TextStyle(fontSize: 14, color: Colors.black87),
            items: items,
            onChanged: (v) {
              if (v != null) onChanged(v);
            },
          ),
        ),
      ),
    );
  }
}

/// 오른쪽 '이 화면' 목차 (309차) — 긴 통계 화면에서 지금 보는 구역을 알려 주고 누르면 이동.
/// 탭 State가 하나 들고 있다가 [layout]으로 화면을 그림. 폭 1150 이상은 오른쪽 패널, 좁으면 위쪽 칩.
/// 쓰는 법: 구역마다 [section]으로 감싸고, 탭 State는 addListener(() => setState(() {}))로 다시 그리기를 받음.
class OpsToc extends ChangeNotifier {
  OpsToc(this.names) : keys = [for (var i = 0; i < names.length; i++) GlobalKey()] {
    scroll.addListener(_onScroll);
  }
  final List<String> names;
  final List<GlobalKey> keys;
  final scroll = ScrollController();
  final listKey = GlobalKey();
  int cur = 0;
  List<bool> _visible = const [];

  bool _shown(int i) => i >= _visible.length || _visible[i];

  Widget section(int i, Widget child) => KeyedSubtree(key: keys[i], child: child);

  void _onScroll() {
    final top = (listKey.currentContext?.findRenderObject() as RenderBox?)?.localToGlobal(Offset.zero).dy ?? 0;
    var next = -1;
    for (var i = 0; i < keys.length; i++) {
      final box = keys[i].currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      if (next < 0 || box.localToGlobal(Offset.zero).dy - top <= 140) next = i;
    }
    if (next < 0) next = 0;
    if (scroll.hasClients && scroll.position.maxScrollExtent > 0 && scroll.position.pixels >= scroll.position.maxScrollExtent - 4) {
      for (var i = keys.length - 1; i >= 0; i--) {
        if (keys[i].currentContext != null) {
          next = i;
          break;
        }
      }
    }
    if (next != cur) {
      cur = next;
      notifyListeners();
    }
  }

  Future<void> go(int i) async {
    final ctx = keys[i].currentContext;
    if (ctx == null) return;
    cur = i;
    notifyListeners();
    await Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
  }

  Widget _panel() => AdminPanel(
        title: '이 화면',
        subtitle: '누르면 이동',
        margin: EdgeInsets.zero,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < names.length; i++)
            if (_shown(i))
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Material(
                  color: i == cur ? kAdminAccentSoft : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => go(i),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      child: Text(names[i],
                          style: TextStyle(
                              fontSize: 13, fontWeight: i == cur ? FontWeight.w800 : FontWeight.w500, color: i == cur ? kAdminAccent : kAdminMuted)),
                    ),
                  ),
                ),
              ),
        ]),
      );

  Widget _chips() => Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          for (var i = 0; i < names.length; i++)
            if (_shown(i)) ToolChip(label: names[i], selected: i == cur, onTap: () => go(i)),
        ]),
      );

  /// header = 구역 위쪽(제목·필터), body = 구역들. visible = 이번에 실제로 그리는 구역(없으면 모두)
  Widget layout(BuildContext context, {required List<Widget> header, required List<Widget> body, List<bool>? visible}) {
    _visible = visible ?? const [];
    final wide = MediaQuery.sizeOf(context).width >= 1150;
    final list = ListView(
      key: listKey,
      controller: scroll,
      padding: const EdgeInsets.all(24),
      children: [...header, if (!wide) _chips(), ...body],
    );
    if (!wide) return list;
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: list),
      SizedBox(width: 240, child: Padding(padding: const EdgeInsets.fromLTRB(0, 24, 24, 0), child: _panel())),
    ]);
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }
}

/// 가로로 넓은 표용 스크롤 (309차) — 눈에 보이는 스크롤 막대 + 마우스·터치패드로 끌어서도 움직임
/// (웹 데스크톱은 기본이 마우스 드래그·막대 없음이라 잘린 열이 안 보였음)
class OpsHScroll extends StatefulWidget {
  final Widget child;
  const OpsHScroll({super.key, required this.child});

  @override
  State<OpsHScroll> createState() => _OpsHScrollState();
}

class _OpsHScrollState extends State<OpsHScroll> {
  final _c = ScrollController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(
        dragDevices: {PointerDeviceKind.touch, PointerDeviceKind.mouse, PointerDeviceKind.trackpad, PointerDeviceKind.stylus},
      ),
      child: Scrollbar(
        controller: _c,
        thumbVisibility: true,
        child: SingleChildScrollView(
          controller: _c,
          scrollDirection: Axis.horizontal,
          child: Padding(padding: const EdgeInsets.only(bottom: 14), child: widget.child),
        ),
      ),
    );
  }
}

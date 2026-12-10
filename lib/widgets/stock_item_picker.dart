import 'package:flutter/material.dart';
import 'package:boardpad/services/stock_service.dart';
import 'package:boardpad/utils/hangul_search.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';

/// 314차: 재고 품목 고르기 — 이름·초성(ㅍㅅ)·분류로 검색하는 창 + 눌러서 여는 칸.
///   업무 분배의 '숫자 입력'·'소분'에서 재고 품목을 이을 때 씀 (드롭다운은 품목이 많으면 찾기 어려웠음)
///   재고 품목은 부른 쪽이 이미 읽어 둔 목록을 넘김 — 이 창은 서버를 부르지 않음(읽기 0)

/// 고른 결과 — item이 null이면 '잇지 않음'. (창을 그냥 닫으면 pickStockItem 자체가 null)
class StockPick {
  final StockItem? item;
  const StockPick(this.item);
}

Future<StockPick?> pickStockItem(
  BuildContext context,
  List<StockItem> items, {
  String selectedId = '',
  bool allowNone = false,
  String title = '재고 품목 고르기',
}) =>
    showDialog<StockPick>(
      context: context,
      builder: (_) => _StockPickDialog(items: items, selectedId: selectedId, allowNone: allowNone, title: title),
    );

/// 검색어가 이름·분류에 들어 있는지 (초성·띄어쓰기·대소문자 무시 — utils/hangul_search.dart)
bool stockItemMatches(StockItem e, String query) =>
    query.trim().isEmpty || hangulMatches(e.name, query) || hangulMatches(e.categoryLabel, query);

class StockCategoryCount {
  final String name;
  final int count;
  const StockCategoryCount(this.name, this.count);
}

class StockGroup {
  final String name;
  final List<StockItem> items;
  const StockGroup(this.name, this.items);
}

const _kNoCategory = '분류 없음';

String _catOf(StockItem e) => e.categoryLabel.trim().isEmpty ? _kNoCategory : e.categoryLabel.trim();

/// 분류 목록(가나다순, '분류 없음'은 맨 뒤) + 품목 수
List<StockCategoryCount> stockPickCategories(List<StockItem> items) {
  final m = <String, int>{};
  for (final e in items) {
    m[_catOf(e)] = (m[_catOf(e)] ?? 0) + 1;
  }
  final names = m.keys.toList()..sort(_catCompare);
  return [for (final n in names) StockCategoryCount(n, m[n]!)];
}

int _catCompare(String a, String b) {
  if (a == _kNoCategory) return b == _kNoCategory ? 0 : 1;
  if (b == _kNoCategory) return -1;
  return a.compareTo(b);
}

/// 분류별 묶음 — 분류 안에서는 재고 화면 순서(order) → 이름순. query·category로 좁힘(둘 다 비우면 전부).
List<StockGroup> groupPickItems(List<StockItem> items, {String query = '', String category = ''}) {
  final m = <String, List<StockItem>>{};
  for (final e in items) {
    if (category.isNotEmpty && _catOf(e) != category) continue;
    if (!stockItemMatches(e, query)) continue;
    m.putIfAbsent(_catOf(e), () => []).add(e);
  }
  final names = m.keys.toList()..sort(_catCompare);
  return [
    for (final n in names)
      StockGroup(n, m[n]!..sort((a, b) => a.order != b.order ? a.order.compareTo(b.order) : a.name.compareTo(b.name))),
  ];
}

class _StockPickDialog extends StatefulWidget {
  const _StockPickDialog({required this.items, required this.selectedId, required this.allowNone, required this.title});
  final List<StockItem> items;
  final String selectedId;
  final bool allowNone;
  final String title;

  @override
  State<_StockPickDialog> createState() => _StockPickDialogState();
}

class _StockPickDialogState extends State<_StockPickDialog> {
  final _q = TextEditingController();
  String _cat = ''; // '' = 전체 (317차: 분류 칩)

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Widget _catChip(String label, int count, bool on, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(right: 6),
        child: ChoiceChip(
          label: Text('$label $count', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: on ? kAdminAccent : const Color(0xFF374151))),
          selected: on,
          selectedColor: kAdminAccentSoft,
          backgroundColor: const Color(0xFFF3F4F6),
          side: BorderSide(color: on ? kAdminAccent : kAdminBorder),
          showCheckmark: false,
          onSelected: (_) => onTap(),
        ),
      );

  Widget _row({required String title, required String sub, required bool selected, required VoidCallback onTap, IconData? icon}) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Material(
          color: selected ? kAdminAccentSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(children: [
                if (icon != null) ...[Icon(icon, size: 18, color: kAdminMuted), const SizedBox(width: 10)],
                Expanded(child: Text(title, style: TextStyle(fontWeight: selected ? FontWeight.w800 : FontWeight.w600, fontSize: 14.5))),
                if (sub.isNotEmpty) Text(sub, style: const TextStyle(fontSize: 12.5, color: kAdminMuted)),
                if (selected) ...[const SizedBox(width: 8), const Icon(Icons.check_circle, size: 18, color: kAdminAccent)],
              ]),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    // 317차: 분류별로 묶어 보여 줌 — 분류 칩으로 좁히고, 검색은 모든 분류에서 같이 찾음
    final cats = stockPickCategories(widget.items);
    final cat = cats.any((c) => c.name == _cat) ? _cat : '';
    final groups = groupPickItems(widget.items, query: _q.text, category: cat);
    return ToolDialogShell(
      icon: Icons.inventory_2_outlined,
      title: widget.title,
      subtitle: '이름·초성(예: ㅍㅅ)으로 찾거나 분류를 눌러 고르세요.',
      width: 460,
      fixedHeight: 600,
      scrollBody: false,
      children: [
        TextField(
          controller: _q,
          autofocus: true,
          onChanged: (_) => setState(() {}),
          decoration: toolInput(hint: '재고 이름 검색').copyWith(
            prefixIcon: const Icon(Icons.search, size: 20),
            suffixIcon: _q.text.isEmpty
                ? null
                : IconButton(icon: const Icon(Icons.close, size: 18), onPressed: () => setState(_q.clear)),
          ),
        ),
        if (cats.length > 1) ...[
          const SizedBox(height: 8),
          SizedBox(
            height: 36,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              _catChip('전체', widget.items.length, cat.isEmpty, () => setState(() => _cat = '')),
              for (final c in cats) _catChip(c.name, c.count, cat == c.name, () => setState(() => _cat = c.name)),
            ]),
          ),
        ],
        const SizedBox(height: 10),
        Expanded(
          child: ListView(children: [
            if (widget.allowNone && _q.text.isEmpty)
              _row(
                title: '잇지 않음 — 기록만',
                sub: '',
                icon: Icons.link_off,
                selected: widget.selectedId.isEmpty,
                onTap: () => Navigator.pop(context, const StockPick(null)),
              ),
            for (final g in groups) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 10, 4, 4),
                child: Text('${g.name} · ${g.items.length}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: kAdminMuted)),
              ),
              for (final e in g.items)
                _row(
                  title: e.name,
                  sub: e.unit,
                  selected: e.id == widget.selectedId,
                  onTap: () => Navigator.pop(context, StockPick(e)),
                ),
            ],
            if (groups.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 30),
                child: Center(child: Text('찾는 재고가 없어요.', style: TextStyle(color: kAdminMuted))),
              ),
          ]),
        ),
      ],
      actions: [ToolDialogButton(label: '닫기', onPressed: () => Navigator.pop(context))],
    );
  }
}

/// 눌러서 위 창을 여는 칸 — 고른 품목 이름(없으면 안내 글)을 보여 줌
class StockPickField extends StatelessWidget {
  const StockPickField({super.key, required this.label, required this.name, required this.onTap, this.onClear, this.placeholder = '눌러서 재고 찾기', this.dense = false});
  final String label;
  final String name; // '' = 아직 안 고름
  final VoidCallback? onTap;
  final VoidCallback? onClear;
  final String placeholder;
  final bool dense; // 소분 줄처럼 좁은 곳

  @override
  Widget build(BuildContext context) {
    final picked = name.isNotEmpty;
    return Material(
      color: const Color(0xFFF8F9FB),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: kAdminBorder)),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 14, vertical: dense ? 9 : 10),
          child: Row(children: [
            Icon(Icons.inventory_2_outlined, size: 18, color: picked ? kAdminAccent : kAdminMuted),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                if (!dense) Text(label, style: const TextStyle(fontSize: 11.5, color: kAdminMuted, fontWeight: FontWeight.w700)),
                Text(
                  picked ? name : placeholder,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, fontWeight: picked ? FontWeight.w800 : FontWeight.w500, color: picked ? const Color(0xFF1F2937) : kAdminMuted),
                ),
              ]),
            ),
            if (picked && onClear != null)
              InkWell(onTap: onClear, child: const Padding(padding: EdgeInsets.all(2), child: Icon(Icons.close, size: 16, color: kAdminMuted)))
            else
              const Icon(Icons.search, size: 18, color: kAdminMuted),
          ]),
        ),
      ),
    );
  }
}

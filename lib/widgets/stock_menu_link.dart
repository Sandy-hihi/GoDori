import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:boardpad/services/stock_live_service.dart';
import 'package:boardpad/services/stock_service.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/usage_meter.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';
import 'package:boardpad/widgets/stock_order_undo.dart';

/// 292차: 관리자 웹 '재고관리 > 메뉴 연결' — 패드 주문이 들어오면 연결된 재고를 서버가 자동으로 뺌
///   메뉴 문서 stockUse = [{ item: 재고 품목 ID, qty: 1, when?: { group, name } }]
///     없음(필드 없음) = 아직 연결 안 함 · 빈 목록 [] = '재고 안 씀'으로 정함
///   매장 스위치: settings/stockConfig.orderDeduct (꺼 두면 연결만 해 두고 안 뺌)
///   서버: functions/src/stock-live.js deductOrder · undo-order
///   비용: 탭을 열 때 메뉴 한 번 읽기(메뉴 수) + 스위치 문서 리스너 1 + 최근 기록 리스너(30개). 저장은 바꾼 메뉴만
class StockMenuLinkPanel extends StatefulWidget {
  final List<StockItem> items;
  const StockMenuLinkPanel({super.key, required this.items});

  @override
  State<StockMenuLinkPanel> createState() => _StockMenuLinkPanelState();
}

class _Menu {
  final String id;
  final String name;
  final String category;
  final List<({String group, String name})> choices;
  List<Map<String, dynamic>>? stockUse; // null = 아직, [] = 재고 안 씀
  _Menu(this.id, this.name, this.category, this.choices, this.stockUse);
}

class _StockMenuLinkPanelState extends State<StockMenuLinkPanel> {
  List<_Menu>? _menus;
  String? _error;
  String _filter = 'todo'; // todo 아직 · linked 연결됨 · none 재고 안 씀 · all 전체
  late final Stream<bool> _deductOn = StoreScope.col('settings').doc('stockConfig').snapshots().map((d) => d.data()?['orderDeduct'] == true); // 문서 하나 — metered 생략
  late final Stream<List<StockLog>> _logs = StockLiveService.watchLogs(limit: 30);
  bool _switchBusy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final snap = await StoreScope.col('menus').get().metered();
      final list = <_Menu>[];
      for (final d in snap.docs) {
        final m = d.data();
        final choices = <({String group, String name})>[];
        for (final g in (m['optionGroups'] is List ? m['optionGroups'] as List : const [])) {
          if (g is! Map) continue;
          for (final o in (g['options'] is List ? g['options'] as List : const [])) {
            if (o is Map && '${o['name'] ?? ''}'.trim().isNotEmpty) choices.add((group: '${g['groupName'] ?? ''}', name: '${o['name']}'));
          }
        }
        final raw = m['stockUse'];
        list.add(_Menu(
          d.id,
          '${m['name'] ?? ''}',
          '${m['category'] ?? ''}',
          choices,
          raw is List ? [for (final u in raw) if (u is Map) Map<String, dynamic>.from(u)] : null,
        ));
      }
      list.sort((a, b) {
        final c = a.category.compareTo(b.category);
        return c != 0 ? c : a.name.compareTo(b.name);
      });
      if (mounted) setState(() => _menus = list);
    } catch (e) {
      if (mounted) setState(() => _error = '메뉴를 불러오지 못했어요: $e');
    }
  }

  StockItem? _item(String id) {
    for (final it in widget.items) {
      if (it.id == id) return it;
    }
    return null;
  }

  // [m]을 주면 옵션 조건이 지금 메뉴 옵션에 있는지도 봄 (옵션 이름을 바꾸면 조건이 안 맞아 안 빠짐)
  String _useText(Map<String, dynamic> u, [_Menu? m]) {
    final it = _item('${u['item'] ?? ''}');
    final q = u['qty'] is num ? u['qty'] as num : 1;
    final w = u['when'];
    var cond = '';
    if (w is Map && '${w['name'] ?? ''}'.isNotEmpty) {
      cond = ' · ${w['name']}일 때';
      if (m != null && !m.choices.any((c) => c.name.trim() == '${w['name']}'.trim() && ('${w['group'] ?? ''}'.isEmpty || c.group.trim() == '${w['group']}'.trim()))) {
        cond += ' (옵션이 없어짐 — 고쳐 주세요)';
      }
    }
    return '${it?.name ?? '(지운 재고)'} ${stockNum(q)}${it?.unit ?? ''}$cond';
  }

  Future<void> _saveMenu(_Menu m, List<Map<String, dynamic>>? uses) async {
    await StoreScope.col('menus').doc(m.id).update({'stockUse': uses ?? FieldValue.delete()});
    if (mounted) setState(() => m.stockUse = uses);
  }

  Future<void> _setDeduct(bool v) async {
    setState(() => _switchBusy = true);
    try {
      await StoreScope.col('settings').doc('stockConfig').set({'orderDeduct': v, 'updatedAt': FieldValue.serverTimestamp()}, SetOptions(merge: true));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('바꾸지 못했어요: $e')));
    } finally {
      if (mounted) setState(() => _switchBusy = false);
    }
  }

  // ── 이름 비슷함 (0~1): 띄어쓰기·괄호 무시, 한쪽이 다른 쪽을 품으면 0.9, 아니면 두 글자씩 겹친 비율 ──
  static String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'\(.*?\)'), '').replaceAll(RegExp(r'[\s\-_·.,]'), '');
  static double similar(String a, String b) {
    a = _norm(a);
    b = _norm(b);
    if (a.isEmpty || b.isEmpty) return 0;
    if (a == b) return 1;
    if (a.contains(b) || b.contains(a)) return 0.9;
    if (a.length < 2 || b.length < 2) return 0;
    List<String> pairs(String s) => [for (var i = 0; i + 1 < s.length; i++) s.substring(i, i + 2)];
    final x = pairs(a), y = pairs(b);
    var hit = 0;
    for (final g in x) {
      final k = y.indexOf(g);
      if (k >= 0) {
        hit++;
        y.removeAt(k);
      }
    }
    return 2 * hit / (x.length + pairs(b).length);
  }

  StockItem? _guess(_Menu m) {
    StockItem? best;
    var score = 0.0;
    for (final it in widget.items) {
      if (!it.active) continue;
      final s = similar(m.name, it.name);
      if (s > score) {
        score = s;
        best = it;
      }
    }
    return score >= 0.6 ? best : null;
  }

  // ── 296차: 재고 고르기 창 — 검색(띄어쓰기·대소문자 무시, 초성 'ㅋㅋㄹ'도) + 카테고리별 목록 ──
  static const _cho = ['ㄱ', 'ㄲ', 'ㄴ', 'ㄷ', 'ㄸ', 'ㄹ', 'ㅁ', 'ㅂ', 'ㅃ', 'ㅅ', 'ㅆ', 'ㅇ', 'ㅈ', 'ㅉ', 'ㅊ', 'ㅋ', 'ㅌ', 'ㅍ', 'ㅎ'];
  static String _initials(String s) => String.fromCharCodes(s.runes.map((r) {
        if (r >= 0xAC00 && r <= 0xD7A3) return _cho[(r - 0xAC00) ~/ 588].codeUnitAt(0);
        return r;
      }));
  static bool matchItem(String text, String query) {
    final q = query.toLowerCase().replaceAll(RegExp(r'\s+'), '');
    if (q.isEmpty) return true;
    final t = text.toLowerCase().replaceAll(RegExp(r'\s+'), '');
    if (t.contains(q)) return true;
    final onlyCho = q.runes.every((r) => r >= 0x3131 && r <= 0x314E);
    return onlyCho && _initials(t).contains(q);
  }

  Future<String?> _pickItem(List<StockItem> choices, {String? current, String title = '재고 고르기'}) {
    var query = '';
    return showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setP) {
        final shown = choices.where((it) => matchItem(it.name, query) || matchItem(it.categoryLabel, query)).toList();
        final groups = groupStockItems(shown);
        return ToolDialogShell(
          icon: Icons.search_rounded,
          title: title,
          subtitle: '이름이나 카테고리로 찾아 눌러 고르세요.',
          width: 500,
          fixedHeight: 600,
          scrollBody: false,
          children: [
            TextField(
              autofocus: true,
              decoration: toolInput(hint: '이름·카테고리 검색 (초성도 돼요: ㅋㅋㄹ)').copyWith(prefixIcon: const Icon(Icons.search)),
              onChanged: (v) => setP(() => query = v),
              onSubmitted: (_) {
                if (shown.length == 1) Navigator.pop(ctx, shown.first.id);
              },
            ),
            const SizedBox(height: 8),
            Expanded(
              child: shown.isEmpty
                  ? const Center(child: Text('찾는 재고가 없어요.', style: TextStyle(color: kAdminMuted)))
                  : ListView(children: [
                      for (final g in groups) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
                          child: Row(children: [
                            const Icon(Icons.folder_outlined, size: 16, color: kAdminAccent),
                            const SizedBox(width: 6),
                            Text(g.key, style: const TextStyle(fontWeight: FontWeight.w800, color: kAdminAccent)),
                            const SizedBox(width: 6),
                            Text('${g.value.length}', style: const TextStyle(color: kAdminMuted, fontSize: 12)),
                          ]),
                        ),
                        for (final it in g.value)
                          ListTile(
                            dense: true,
                            selected: it.id == current,
                            selectedTileColor: kAdminAccentSoft,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            title: Text(it.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text([
                              '단위 ${it.unit}',
                              if (it.qty != null) '지금 ${stockNum(it.qty)}${it.unit}',
                              if (!it.active) '숨김',
                            ].join(' · ')),
                            trailing: it.id == current ? const Icon(Icons.check, color: kAdminAccent) : null,
                            onTap: () => Navigator.pop(ctx, it.id),
                          ),
                      ],
                    ]),
            ),
          ],
          actions: [ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(ctx))],
        );
      }),
    );
  }

  // 고른 재고를 보여 주는 칸 (누르면 고르기 창)
  Widget _itemField({required String label, required String itemId, required VoidCallback onTap}) {
    final it = _item(itemId);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: InputDecorator(
        decoration: toolInput(label: label).copyWith(suffixIcon: const Icon(Icons.search, size: 20)),
        child: Text(
          it == null ? '눌러서 고르기' : '${it.name} (${it.unit})',
          overflow: TextOverflow.ellipsis,
          style: it == null ? const TextStyle(color: Colors.black45) : null,
        ),
      ),
    );
  }

  // ── [추천대로 연결] — 아직 연결 안 한 메뉴 중 이름이 비슷한 재고가 있는 것 ──
  Future<void> _suggestAll() async {
    final menus = _menus ?? const <_Menu>[];
    final pairs = <(_Menu, StockItem)>[
      for (final m in menus)
        if (m.stockUse == null)
          if (_guess(m) case final it?) (m, it),
    ];
    if (pairs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('이름이 비슷한 재고를 찾은 메뉴가 없어요. 메뉴마다 [연결]로 골라 주세요.')));
      return;
    }
    final picked = {for (var i = 0; i < pairs.length; i++) i};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => ToolDialogShell(
          icon: Icons.auto_awesome_outlined,
          title: '추천대로 연결 (${pairs.length}개)',
          subtitle: '이름이 비슷한 메뉴와 재고를 짝지어 봤어요.',
          width: 560,
          fixedHeight: 560,
          scrollBody: false,
          children: [
            const ToolNotice(text: '메뉴 1개를 팔면 재고 1개를 빼요. 맞는 것만 남기고 [연결]을 누르세요. 개수·옵션 조건은 나중에 메뉴마다 고칠 수 있어요.'),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(children: [
                for (var i = 0; i < pairs.length; i++)
                  CheckboxListTile(
                    dense: true,
                    activeColor: kAdminAccent,
                    value: picked.contains(i),
                    onChanged: (v) => setD(() => v == true ? picked.add(i) : picked.remove(i)),
                    title: Text('${pairs[i].$1.name}  →  ${pairs[i].$2.name}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('${pairs[i].$1.category} · 재고 ${pairs[i].$2.categoryLabel}'),
                  ),
              ]),
            ),
          ],
          leftActions: [
            ToolDialogButton(label: picked.length == pairs.length ? '모두 해제' : '모두 선택', onPressed: () => setD(() {
              if (picked.length == pairs.length) {
                picked.clear();
              } else {
                picked.addAll([for (var i = 0; i < pairs.length; i++) i]);
              }
            })),
          ],
          actions: [
            ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(ctx, false)),
            ToolDialogButton(label: '${picked.length}개 연결', primary: true, onPressed: picked.isEmpty ? null : () => Navigator.pop(ctx, true)),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    var n = 0;
    try {
      final batch = FirebaseFirestore.instance.batch();
      for (final i in picked) {
        batch.update(StoreScope.col('menus').doc(pairs[i].$1.id), {
          'stockUse': [
            {'item': pairs[i].$2.id, 'qty': 1},
          ],
        });
        n++;
      }
      await batch.commit();
      if (!mounted) return;
      setState(() {
        for (final i in picked) {
          pairs[i].$1.stockUse = [
            {'item': pairs[i].$2.id, 'qty': 1},
          ];
        }
      });
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('메뉴 $n개를 연결했어요.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('연결하지 못했어요: $e')));
    }
  }

  // ── [재고로 연결] — 재고 하나 → 그 재고를 쓰는 메뉴 여러 개 (예: 종이컵 → 음료 전부) ──
  Future<void> _linkByItem() async {
    final menus = _menus ?? const <_Menu>[];
    final active = widget.items.where((e) => e.active).toList();
    if (active.isEmpty || menus.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(active.isEmpty ? '재고 항목이 없어요. [재고 항목] 탭에서 먼저 만들어 주세요.' : '메뉴가 없어요.')));
      return;
    }
    String itemId = active.first.id;
    final qty = TextEditingController(text: '1');
    final picked = <String>{};
    final cats = <String, List<_Menu>>{};
    for (final m in menus) {
      cats.putIfAbsent(m.category.isEmpty ? '기타' : m.category, () => []).add(m);
    }
    bool has(_Menu m) => (m.stockUse ?? const []).any((u) => u['item'] == itemId && u['when'] == null);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => ToolDialogShell(
          icon: Icons.link_rounded,
          title: '재고로 연결',
          subtitle: '재고 하나를 쓰는 메뉴를 한꺼번에 골라 연결해요.',
          width: 580,
          fixedHeight: 600,
          scrollBody: false,
          children: [
              Row(children: [
                Expanded(
                  child: _itemField(
                    label: '재고',
                    itemId: itemId,
                    onTap: () async {
                      final v = await _pickItem(active, current: itemId);
                      if (v != null) {
                        setD(() {
                          itemId = v;
                          picked.clear();
                        });
                      }
                    },
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 110,
                  child: TextField(
                    controller: qty,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: toolInput(label: '메뉴 1개당'),
                  ),
                ),
              ]),
              const SizedBox(height: 8),
              const ToolNotice(text: '이 재고를 쓰는 메뉴를 고르세요. 카테고리 이름을 누르면 그 카테고리 전부. 이미 연결된 메뉴는 빼고 더해요.'),
              Expanded(
                child: ListView(children: [
                  for (final e in cats.entries) ...[
                    CheckboxListTile(
                      dense: true,
                      value: e.value.where((m) => !has(m)).isNotEmpty && e.value.where((m) => !has(m)).every((m) => picked.contains(m.id)),
                      onChanged: (v) => setD(() {
                        for (final m in e.value) {
                          if (has(m)) continue;
                          v == true ? picked.add(m.id) : picked.remove(m.id);
                        }
                      }),
                      title: Text(e.key, style: const TextStyle(fontWeight: FontWeight.w800)),
                    ),
                    for (final m in e.value)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: const EdgeInsets.only(left: 32, right: 8),
                        value: has(m) || picked.contains(m.id),
                        onChanged: has(m) ? null : (v) => setD(() => v == true ? picked.add(m.id) : picked.remove(m.id)),
                        title: Text(m.name),
                        subtitle: has(m) ? const Text('이미 연결됨') : null,
                      ),
                  ],
                ]),
              ),
          ],
          actions: [
            ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(ctx, false)),
            ToolDialogButton(label: '연결', primary: true, onPressed: () => Navigator.pop(ctx, true)),
          ],
        ),
      ),
    );
    final q = num.tryParse(qty.text.trim());
    qty.dispose();
    if (ok != true || !mounted || picked.isEmpty) return;
    if (q == null || q <= 0 || q > 1000) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('개수는 0보다 큰 숫자로 적어 주세요.')));
      return;
    }
    try {
      final batch = FirebaseFirestore.instance.batch();
      final next = <String, List<Map<String, dynamic>>>{};
      for (final m in menus.where((m) => picked.contains(m.id))) {
        final list = [...(m.stockUse ?? const <Map<String, dynamic>>[]), {'item': itemId, 'qty': q}];
        next[m.id] = list;
        batch.update(StoreScope.col('menus').doc(m.id), {'stockUse': list});
      }
      await batch.commit();
      if (!mounted) return;
      setState(() {
        for (final m in menus) {
          if (next.containsKey(m.id)) m.stockUse = next[m.id];
        }
      });
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('메뉴 ${next.length}개에 연결했어요.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('연결하지 못했어요: $e')));
    }
  }

  // ── 메뉴 하나 연결 고치기 (재고·개수·옵션 조건, 다른 메뉴 복사, 재고 안 씀) ──
  Future<void> _edit(_Menu m) async {
    final active = widget.items.where((e) => e.active || (m.stockUse ?? const []).any((u) => u['item'] == e.id)).toList(); // 숨긴 재고라도 이미 연결된 건 보이게
    // 화면에 보이는 값 = 저장되는 값: 지운 재고는 빈칸, 지금 메뉴에 없는 옵션 조건은 '항상'으로 바꿔서 시작
    //   (목록 표시·서버와 같은 기준: 앞뒤 띄어쓰기 무시, 그룹이 비어 있으면 이름만 비교)
    String whenOf(Map<String, dynamic> u) {
      final w = u['when'];
      if (w is! Map) return '';
      final name = '${w['name'] ?? ''}'.trim();
      final group = '${w['group'] ?? ''}'.trim();
      if (name.isEmpty) return '';
      for (final c in m.choices) {
        if (c.name.trim() == name && (group.isEmpty || c.group.trim() == group)) return '${c.group}|${c.name}';
      }
      return '';
    }
    final rows = <({String item, TextEditingController qty, String when})>[
      for (final u in (m.stockUse ?? const <Map<String, dynamic>>[]))
        (
          item: active.any((e) => e.id == '${u['item'] ?? ''}') ? '${u['item'] ?? ''}' : '',
          qty: TextEditingController(text: stockNum(u['qty'] is num ? u['qty'] as num : 1)),
          when: whenOf(u),
        ),
    ];
    if (rows.isEmpty) {
      final g = _guess(m);
      if (g != null) rows.add((item: g.id, qty: TextEditingController(text: '1'), when: ''));
    }
    final others = (_menus ?? const <_Menu>[]).where((o) => o.id != m.id && (o.stockUse ?? const []).isNotEmpty).toList();
    String? error;
    var gen = 0; // 줄을 빼거나 복사하면 올림 → 드롭다운을 새로 그림
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
        return ToolDialogShell(
          icon: Icons.link_rounded,
          title: '${m.name} — 재고 연결',
          subtitle: '이 메뉴를 1개 팔 때 뺄 재고예요.',
          width: 680,
          fixedHeight: 580,
          children: [
                const ToolNotice(text: '옵션 조건을 고르면 손님이 그 선택지를 골랐을 때만 빼요 (예: 샷 추가 → 원두).'),
                const SizedBox(height: 12),
                for (var i = 0; i < rows.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(children: [
                      Expanded(
                        flex: 5,
                        child: _itemField(
                          label: '재고',
                          itemId: rows[i].item,
                          onTap: () async {
                            final v = await _pickItem(active, current: rows[i].item);
                            if (v != null) setD(() => rows[i] = (item: v, qty: rows[i].qty, when: rows[i].when));
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 80,
                        child: TextField(
                          controller: rows[i].qty,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: toolInput(label: '개수'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 4,
                        child: DropdownButtonFormField<String>(
                          key: ValueKey('when-$i-${rows[i].when}-${rows.length}-$gen'),
                          initialValue: rows[i].when == '' || m.choices.any((c) => '${c.group}|${c.name}' == rows[i].when) ? rows[i].when : '',
                          isExpanded: true,
                          decoration: toolInput(label: '조건'),
                          items: [
                            const DropdownMenuItem(value: '', child: Text('항상')),
                            for (final c in m.choices)
                              DropdownMenuItem(value: '${c.group}|${c.name}', child: Text('${c.name}일 때', overflow: TextOverflow.ellipsis)),
                          ],
                          onChanged: (v) => setD(() => rows[i] = (item: rows[i].item, qty: rows[i].qty, when: v ?? '')),
                        ),
                      ),
                      IconButton(
                        tooltip: '빼기',
                        icon: const Icon(Icons.close),
                        onPressed: () => setD(() {
                          final gone = rows.removeAt(i);
                          WidgetsBinding.instance.addPostFrameCallback((_) => gone.qty.dispose());
                          gen++;
                        }),
                      ),
                    ]),
                  ),
                Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  AdminToolGroup(children: [
                    AdminToolButton(
                      icon: Icons.add,
                      label: '재고 더하기',
                      onPressed: active.isEmpty ? null : () => setD(() => rows.add((item: active.first.id, qty: TextEditingController(text: '1'), when: ''))),
                    ),
                  ]),
                  if (others.isNotEmpty)
                    PopupMenuButton<_Menu>(
                      tooltip: '다른 메뉴 연결 복사',
                      onSelected: (o) => setD(() {
                        gen++;
                        final gone = [for (final r in rows) r.qty];
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          for (final c in gone) {
                            c.dispose();
                          }
                        });
                        rows
                          ..clear()
                          ..addAll([
                            for (final u in o.stockUse!)
                              (
                                item: active.any((e) => e.id == '${u['item'] ?? ''}') ? '${u['item'] ?? ''}' : '',
                                qty: TextEditingController(text: stockNum(u['qty'] is num ? u['qty'] as num : 1)),
                                when: '',
                              ),
                          ]);
                      }),
                      itemBuilder: (_) => [for (final o in others) PopupMenuItem(value: o, child: Text('${o.name}  (${o.stockUse!.map(_useText).join(', ')})'))],
                      child: Container(
                        height: 46,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: kAdminBorder)),
                        child: const Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.copy, size: 18, color: kAdminAccent),
                          SizedBox(width: 6),
                          Text('다른 메뉴 연결 복사', style: TextStyle(fontWeight: FontWeight.w700, color: kAdminAccent)),
                        ]),
                      ),
                    ),
                ]),
                if (error != null) ToolNotice(text: error!, kind: ToolNoticeKind.danger),
          ],
          leftActions: [
            ToolDialogButton(label: '재고 안 씀', onPressed: () => Navigator.pop(ctx, 'none')),
            if (m.stockUse != null) ToolDialogButton(label: '연결 지우기', onPressed: () => Navigator.pop(ctx, 'reset')),
          ],
          actions: [
            ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(ctx)),
            ToolDialogButton(
              label: '저장',
              primary: true,
              onPressed: () {
                for (final r in rows) {
                  final q = num.tryParse(r.qty.text.trim());
                  if (r.item.isEmpty || !active.any((e) => e.id == r.item) || q == null || q <= 0 || q > 1000) {
                    setD(() => error = '재고를 고르고 개수는 0보다 큰 숫자로 적어 주세요.');
                    return;
                  }
                }
                Navigator.pop(ctx, 'save');
              },
            ),
          ],
        );
      }),
    );
    final uses = <Map<String, dynamic>>[
      for (final r in rows)
        {
          'item': r.item,
          'qty': num.tryParse(r.qty.text.trim()) ?? 1,
          if (r.when.contains('|') && r.when.split('|').last.isNotEmpty)
            'when': {'group': r.when.substring(0, r.when.indexOf('|')), 'name': r.when.substring(r.when.indexOf('|') + 1)},
        },
    ];
    for (final r in rows) {
      r.qty.dispose();
    }
    if (result == null || !mounted) return;
    try {
      if (result == 'none') {
        await _saveMenu(m, const []);
      } else if (result == 'reset') {
        await _saveMenu(m, null);
      } else if (result == 'save') {
        await _saveMenu(m, uses.isEmpty ? null : uses);
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('저장하지 못했어요: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final menus = _menus;
    if (_error != null) return Center(child: Text(_error!, style: const TextStyle(color: Colors.red)));
    if (menus == null) return const Center(child: CircularProgressIndicator());
    final todo = menus.where((m) => m.stockUse == null).length;
    final linked = menus.where((m) => (m.stockUse ?? const []).isNotEmpty).length;
    final none = menus.where((m) => m.stockUse != null && m.stockUse!.isEmpty).length;
    final shown = menus.where((m) => switch (_filter) {
          'todo' => m.stockUse == null,
          'linked' => (m.stockUse ?? const []).isNotEmpty,
          'none' => m.stockUse != null && m.stockUse!.isEmpty,
          _ => true,
        });
    return ListView(children: [
      AdminPanel(
        margin: EdgeInsets.zero,
        child: StreamBuilder<bool>(
          stream: _deductOn,
          builder: (context, snap) => SwitchListTile(
            value: snap.data ?? false,
            onChanged: (_switchBusy || !snap.hasData) ? null : _setDeduct,
            title: const Text('주문이 들어오면 연결된 재고를 자동으로 빼기', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: const Text(
              '토스 포스를 연결하지 않은 매장은 손님 패드 주문이 들어올 때 빼요. 토스 포스를 연결한 매장은 포스에 주문이 입력될 때 빼요 — '
              '직원이 포스에서 직접 친 주문도 같은 상품이면 빠지고, 포스에서 주문을 취소하거나 결제 없이 비우면 다시 더해져요(사유 \'주문 취소\'). '
              '지금 수량을 모르는 재고는 안 빼요 — 재고 조사를 한 번 해 주세요. 메뉴 연결을 바꾸면 포스 쪽에는 최대 30분 뒤에 반영돼요. '
              '잘못 들어온 패드 주문은 아래 \'최근 주문 차감\'이나 사장님 재고 앱 입출고 기록에서 되돌려요.',
              style: TextStyle(height: 1.4),
            ),
          ),
        ),
      ),
      const SizedBox(height: 12),
      Wrap(spacing: 12, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
        ToolSegment<String>(
          compact: true,
          value: _filter,
          onChanged: (v) => setState(() => _filter = v),
          options: [
            ('todo', '아직 연결 안 함 $todo', null),
            ('linked', '연결됨 $linked', null),
            ('none', '재고 안 씀 $none', null),
            ('all', '전체 ${menus.length}', null),
          ],
        ),
        AdminToolGroup(children: [
          AdminToolButton(icon: Icons.auto_fix_high, label: '추천대로 연결', onPressed: todo == 0 ? null : _suggestAll),
          AdminToolButton(icon: Icons.link, label: '재고로 연결', onPressed: _linkByItem),
        ]),
      ]),
      const SizedBox(height: 12),
      AdminPanel(
        margin: EdgeInsets.zero,
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (shown.isEmpty)
            const Padding(padding: EdgeInsets.all(20), child: Text('해당하는 메뉴가 없어요.', style: TextStyle(color: Colors.black54))),
          for (final m in shown)
            ListTile(
              title: Text(m.name, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(
                m.stockUse == null
                    ? '${m.category} · 아직 연결 안 함'
                    : m.stockUse!.isEmpty
                        ? '${m.category} · 재고 안 씀'
                        : '${m.category} · ${m.stockUse!.map((u) => _useText(u, m)).join(', ')}',
              ),
              trailing: AdminToolGroup(children: [AdminToolButton(icon: Icons.edit_outlined, label: m.stockUse == null ? '연결' : '고치기', onPressed: () => _edit(m))]),
            ),
        ]),
      ),
      const SizedBox(height: 20),
      const Text('최근 주문 차감', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: kAdminAccent)),
      const SizedBox(height: 8),
      StreamBuilder<List<StockLog>>(
        stream: _logs,
        builder: (context, snap) {
          final list = (snap.data ?? const <StockLog>[]).where((l) => l.source == 'order' || l.source == 'pos').toList();
          if (list.isEmpty) {
            return const Text('아직 없어요. (최근 입출고 기록 30개 안에서 보여 줘요)', style: TextStyle(color: Colors.black54));
          }
          return AdminPanel(
            margin: EdgeInsets.zero,
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(children: [
              for (final l in list)
                ListTile(
                  dense: true,
                  title: Text(l.reason == 'undo' || l.reason == 'cancel' ? l.note : (l.note.isEmpty ? '주문' : l.note)),
                  subtitle: Text([
                    if (l.at != null) '${l.at!.month}/${l.at!.day} ${l.at!.hour.toString().padLeft(2, '0')}:${l.at!.minute.toString().padLeft(2, '0')}',
                    l.changes.map((c) => '${c.name} ${stockNum(c.after - (c.before ?? 0))}').join(', '),
                  ].join(' · ')),
                  trailing: l.source == 'order' && l.reason == 'order'
                      ? StockOrderUndoButton(key: ValueKey(l.id), log: l)
                      : AdminBadge(l.reason == 'cancel' ? '주문 취소' : (l.source == 'pos' ? '포스' : '되돌림'), color: Colors.black45),
                ),
            ]),
          );
        },
      ),
      const SizedBox(height: 24),
    ]);
  }
}

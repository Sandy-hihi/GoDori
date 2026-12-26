import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:boardpad/services/hangul_search.dart';
import 'package:boardpad/services/stock_live_service.dart';
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';
import 'package:boardpad/widgets/month_date_picker.dart';
import 'package:boardpad/services/stock_service.dart';

/// 239차 재고 '지금 수량' 화면 — 토스 POS 재고관리처럼 왼쪽 품목 목록 + 오른쪽 품목 상세(입출고 기록 표)
///   매장용 패드 [재고] 탭(StockPadPanel)과 관리자 웹 '재고관리 > 지금 재고'가 같이 씀
///   [수량 조정] → 입고(+)·출고(−)·지금 수량으로 + 조정 사유 → 서버(/api/stock/qty)가 바꾸고 기록, 부족하면 사장님 폰 알림
///   [admin]: 관리자 웹 — 숨긴 품목도 보이고 '사용 중'·'부족 알림' 스위치. 직원·사장님용 — 한국어만
const _navy = Color(0xFF1E2B3C);
const _red = Color(0xFFD64545);
const _blue = Color(0xFF2F6FDE);

// 숫자 칸에 넣을 글 (쉼표 없이) — 보여 줄 때는 stock_service.dart stockNum('1,234')
String _plain(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

String _time(DateTime? t, DateTime now) {
  if (t == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  final hm = '${two(t.hour)}:${two(t.minute)}';
  final sameDay = t.year == now.year && t.month == now.month && t.day == now.day;
  return sameDay ? hm : '${two(t.month)}.${two(t.day)} $hm';
}

class StockBoard extends StatefulWidget {
  const StockBoard({super.key, this.admin = false, this.by = '', this.source = '', this.shared});
  final AsyncSnapshot<List<StockItem>>? shared; // 442차: 바깥(매장 패드 [재고] 탭)이 이미 구독한 목록 — 있으면 따로 구독 안 함(읽기 안 늘게)
  final bool admin;
  final String by; // 바꾼 사람 (비우면 서버가 '매장 패드'·'관리자 웹'·'직원'으로)
  final String source; // 'pad' · 'web' · 'phone' (비우면 admin이면 web, 아니면 pad)
  String get sourceOrDefault => source.isNotEmpty ? source : (admin ? 'web' : 'pad');

  @override
  State<StockBoard> createState() => _StockBoardState();
}

class _StockBoardState extends State<StockBoard> {
  late final Stream<List<StockItem>> _items = StockService.watchItems(activeOnly: !widget.admin);
  final _search = TextEditingController();
  String _category = '';
  String _sort = 'order'; // order · recent(최근 사용 순) · low · high · short(부족만)
  String? _selected;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<StockItem> _filtered(List<StockItem> all) {
    final q = _search.text.trim().toLowerCase();
    var list = all.where((e) {
      if (_category.isNotEmpty && e.categoryLabel != _category) return false;
      if (q.isNotEmpty && !hangulMatch(e.name, q) && !hangulMatch(e.category, q)) return false;
      if (_sort == 'short' && !e.low) return false;
      return true;
    }).toList();
    num key(StockItem e) => e.qty ?? -1;
    if (_sort == 'low') list.sort((a, b) => key(a).compareTo(key(b)));
    if (_sort == 'high') list.sort((a, b) => key(b).compareTo(key(a)));
    // 최근 사용 순: 수량이 마지막으로 바뀐 시각이 최근인 것부터, 한 번도 안 바뀐 품목은 맨 아래(기본 순서 유지)
    if (_sort == 'recent') {
      list.sort((a, b) {
        final x = a.qtyAt, y = b.qtyAt;
        if (x == null && y == null) return 0;
        if (x == null) return 1;
        if (y == null) return -1;
        return y.compareTo(x);
      });
    }
    return list;
  }

  Widget _list(List<StockItem> all, List<StockItem> list, bool wide) {
    final cats = {for (final e in all) e.categoryLabel}.toList()..sort();
    // 258차: 기본 순서·재고 적은 순·많은 순·부족만 칩 4개 → [정렬] 버튼 하나, 누르면 고르는 메뉴 (카테고리 옆 한 줄)
    const sorts = {'order': '기본 순서', 'recent': '최근 사용 순', 'low': '재고 적은 순', 'high': '재고 많은 순', 'short': '부족한 것만'};
    final sortButton = PopupMenuButton<String>(
      tooltip: '정렬 방식',
      initialValue: _sort,
      onSelected: (v) => setState(() => _sort = v),
      itemBuilder: (_) => [
        for (final e in sorts.entries)
          PopupMenuItem(
            value: e.key,
            child: Row(children: [
              Icon(Icons.check, size: 18, color: _sort == e.key ? _navy : Colors.transparent),
              const SizedBox(width: 8),
              Text(e.value, style: TextStyle(fontWeight: _sort == e.key ? FontWeight.bold : FontWeight.normal)),
            ]),
          ),
      ],
      child: Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: _sort == 'order' ? Colors.white : const Color(0xFFE8EDF4),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.sort, size: 20, color: _navy),
          const SizedBox(width: 6),
          Text(sorts[_sort] ?? '정렬', style: const TextStyle(fontWeight: FontWeight.w600, color: _navy)),
          const Icon(Icons.arrow_drop_down, color: _navy),
        ]),
      ),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
        controller: _search,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search),
          hintText: '품목 이름 검색 (초성도 돼요: ㅁㄱㅇㅇ)',
          isDense: true,
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
        ),
      ),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(
          child: DropdownButtonFormField<String>(
            initialValue: _category,
            isDense: true,
            isExpanded: true,
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
            ),
            items: [
              const DropdownMenuItem(value: '', child: Text('전체 카테고리', overflow: TextOverflow.ellipsis)),
              for (final c in cats) DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => setState(() => _category = v ?? ''),
          ),
        ),
        const SizedBox(width: 8),
        sortButton,
      ]),
      const SizedBox(height: 8),
      Expanded(
        child: list.isEmpty
            ? const Center(child: Text('품목이 없어요.', style: TextStyle(color: Colors.black45)))
            : ListView.separated(
                itemCount: list.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, i) {
                  final e = list[i];
                  final sel = wide && e.id == _selected;
                  return Material(
                    color: sel ? const Color(0xFFE8EDF4) : Colors.white,
                    child: InkWell(
                      onTap: () {
                        if (wide) {
                          setState(() => _selected = e.id);
                        } else {
                          Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => Scaffold(
                              appBar: AppBar(title: Text(e.name)),
                              backgroundColor: const Color(0xFFF4F6F8),
                              body: Padding(
                                padding: const EdgeInsets.all(12),
                                child: _StockDetail(itemId: e.id, admin: widget.admin, by: widget.by, source: widget.sourceOrDefault),
                              ),
                            ),
                          ));
                        }
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        child: Row(children: [
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                Flexible(
                                  child: Text(e.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                        color: e.active ? Colors.black87 : Colors.black38,
                                      )),
                                ),
                                if (e.alertOn)
                                  const Padding(
                                    padding: EdgeInsets.only(left: 4),
                                    child: Icon(Icons.notifications_active, size: 14, color: Colors.orange),
                                  ),
                              ]),
                              Text(
                                [e.categoryLabel, if (e.minQty != null) '적정 ${stockNum(e.minQty)}${e.unit}', if (!e.active) '숨김']
                                    .join(' · '),
                                style: const TextStyle(fontSize: 12, color: Colors.black45),
                              ),
                            ]),
                          ),
                          Text('${stockNum(e.qty)}${e.qty == null ? '' : e.unit}',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.bold,
                                color: e.low ? _red : (e.qty == null ? Colors.black26 : Colors.black87),
                              )),
                        ]),
                      ),
                    ),
                  );
                },
              ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final shared = widget.shared;
    if (shared != null) return _content(context, shared);
    return StreamBuilder<List<StockItem>>(stream: _items, builder: _content);
  }

  Widget _content(BuildContext context, AsyncSnapshot<List<StockItem>> snap) {
    if (snap.hasError) {
      return Center(child: Text('재고를 읽지 못했어요: ${snap.error}', style: const TextStyle(color: _red)));
    }
    final all = snap.data;
    if (all == null) return const Center(child: CircularProgressIndicator());
    if (all.isEmpty) {
      return const Center(
        child: Text('재고 품목이 아직 없어요.\n사장님이 관리자 웹 \'재고관리 > 재고 항목\'에서 만들면 여기에 나와요.',
            textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: Colors.black54, height: 1.5)),
      );
    }
    final list = _filtered(all);
    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth >= 760;
      if (!wide) return _list(all, list, false);
      final sel = all.where((e) => e.id == _selected).firstOrNull ?? (list.isNotEmpty ? list.first : null);
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: 330, child: _list(all, list, true)),
        const SizedBox(width: 16),
        Expanded(
          child: sel == null
              ? const Center(child: Text('품목을 골라 주세요.', style: TextStyle(color: Colors.black45)))
              : _StockDetail(key: ValueKey(sel.id), itemId: sel.id, admin: widget.admin, by: widget.by, source: widget.sourceOrDefault),
        ),
      ]);
    });
  }
}

/// 오른쪽 품목 상세 — 사용 중·부족 알림(관리자), 지금 수량 + [수량 조정], 입출고 기록 표(기간·입출고·사유 거르기)
class _StockDetail extends StatefulWidget {
  const _StockDetail({super.key, required this.itemId, required this.admin, required this.by, required this.source});
  final String itemId;
  final String source;
  final bool admin;
  final String by;

  @override
  State<_StockDetail> createState() => _StockDetailState();
}

class _StockDetailState extends State<_StockDetail> {
  late final Stream<List<StockHistory>> _history = StockLiveService.watchHistory(widget.itemId, limit: 200);
  StreamSubscription? _sub;
  StockItem? _item;
  String _days = '30'; // 7 · 30 · all
  String _io = ''; // '' · in · out
  String _reason = '';

  @override
  void initState() {
    super.initState();
    // 이 품목 문서 하나만 구독 (목록 구독과 따로 — 품목 상세 페이지로 열 때도 같게)
    _sub = StockService.watchItem(widget.itemId).listen((it) {
      if (mounted) setState(() => _item = it);
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _adjust(StockItem it) async {
    final res = await showDialog<String>(
      context: context,
      builder: (_) => StockAdjustDialog(item: it, source: widget.source, by: widget.by),
    );
    if (res != null && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res)));
  }

  /// 442차: 유통기한별 수량 — 칩을 누르면 [폐기 처리], '유통기한 모름'을 누르면 날짜 붙이기
  Widget _lots(StockItem it) {
    final now = DateTime.now();
    Widget chip(String text, Color color, VoidCallback onTap) => ActionChip(
          label: Text(text, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: color)),
          backgroundColor: color.withValues(alpha: 0.08),
          side: BorderSide(color: color.withValues(alpha: 0.25)),
          visualDensity: VisualDensity.compact,
          onPressed: onTap,
        );
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 92), // 많으면 이 안에서 스크롤 — 아래 기록 표를 밀지 않게
        child: SingleChildScrollView(
          child: Wrap(spacing: 8, runSpacing: 6, children: [
            for (final l in it.lots)
              () {
                final d = expiryDaysLeft(l.exp, now);
                final color = d == null || d > 3 ? _navy : d <= 1 ? _red : const Color(0xFFE67E22);
                return chip('${l.exp.replaceAll('-', '.')} · ${stockNum(l.qty)}${it.unit} · ${Expiry.dayLabel(d)}', color,
                    () => confirmWasteLot(context, itemId: it.id, name: it.name, unit: it.unit, lot: l, by: widget.by, source: widget.source));
              }(),
            if (it.unknownQty > 0)
              chip(it.lots.isEmpty ? '유통기한 넣기' : '유통기한 모름 ${stockNum(it.unknownQty)}${it.unit}', Colors.black54, () async {
                final msg = await showDialog<String>(context: context, builder: (_) => _LotLabelDialog(item: it, by: widget.by, source: widget.source));
                if (msg != null && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
              }),
          ]),
        ),
      ),
    );
  }

  Future<void> _toggle(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('바꾸지 못했어요: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final it = _item;
    if (it == null) return const Center(child: CircularProgressIndicator());
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
      child: LayoutBuilder(builder: (context, box) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, runSpacing: 8, children: [
          Text(it.name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
          if (widget.admin) ...[
            _StatePill(
              icon: it.active ? Icons.check_rounded : Icons.visibility_off_outlined,
              label: it.active ? '사용 중' : '숨김',
              on: it.active,
              onColor: const Color(0xFFDCE7FB),
              onTap: () => _toggle(() => StockService.saveItem(
                    id: it.id,
                    name: it.name,
                    category: it.category,
                    unit: it.unit,
                    minQty: it.minQty,
                    active: !it.active,
                    memo: it.memo,
                  )),
            ),
            Tooltip(
              message: '적정 재고보다 적어지면 사장님 휴대폰으로 알림 (하루 한 번)',
              child: _StatePill(
                icon: it.alertOn ? Icons.notifications_active : Icons.notifications_off_outlined,
                label: '부족 알림',
                on: it.alertOn,
                onColor: const Color(0xFFFFE9C7),
                onTap: () => _toggle(() => StockLiveService.setAlertOn(it.id, !it.alertOn)),
              ),
            ),
          ],
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${stockNum(it.qty)}${it.qty == null ? '' : it.unit}',
                  style: TextStyle(fontSize: 34, fontWeight: FontWeight.bold, color: it.low ? _red : Colors.black87)),
              Text(
                [
                  if (it.minQty != null) '적정 ${stockNum(it.minQty)}${it.unit}${it.low ? ' — 부족' : ''}',
                  if (it.qtyAt != null) '${_time(it.qtyAt, DateTime.now())} ${it.qtyBy}'.trim(),
                  if (it.qty == null) '아직 수량을 넣지 않았어요',
                ].join(' · '),
                style: TextStyle(color: it.low ? _red : Colors.black54),
              ),
            ]),
          ),
          FilledButton.icon(
            onPressed: () => _adjust(it),
            style: FilledButton.styleFrom(
              backgroundColor: _navy,
              minimumSize: const Size(150, 52),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            icon: const Icon(Icons.tune),
            label: const Text('수량 조정', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ),
        ]),
        if ((it.qty ?? 0) > 0 && box.maxHeight >= 440) _lots(it), // 키보드가 떠서 낮아지면 숨김(넘치지 않게)
        const Divider(height: 28),
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          ToolSegment<String>(
            compact: true,
            value: _days,
            onChanged: (v) => setState(() => _days = v),
            options: const [('7', '7일', null), ('30', '30일', null), ('all', '전체', null)],
          ),
          _FilterDrop(
            child: DropdownButton<String>(
              value: _io,
              underline: const SizedBox.shrink(),
              borderRadius: BorderRadius.circular(12),
              items: const [
                DropdownMenuItem(value: '', child: Text('입출고 전체')),
                DropdownMenuItem(value: 'in', child: Text('입고')),
                DropdownMenuItem(value: 'out', child: Text('출고')),
              ],
              onChanged: (v) => setState(() => _io = v ?? ''),
            ),
          ),
          _FilterDrop(
            child: DropdownButton<String>(
              value: _reason,
              underline: const SizedBox.shrink(),
              borderRadius: BorderRadius.circular(12),
              items: [
                const DropdownMenuItem(value: '', child: Text('조정 사유 전체')),
                for (final e in StockReason.names.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) => setState(() => _reason = v ?? ''),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        Expanded(
          child: StreamBuilder<List<StockHistory>>(
            stream: _history,
            builder: (context, snap) {
              if (snap.hasError) return Text('기록을 읽지 못했어요: ${snap.error}', style: const TextStyle(color: _red));
              final now = DateTime.now();
              final since = _days == 'all' ? null : now.subtract(Duration(days: int.parse(_days)));
              final rows = (snap.data ?? const <StockHistory>[]).where((h) {
                if (since != null && h.at != null && h.at!.isBefore(since)) return false;
                if (_io == 'in' && !h.isIn) return false;
                if (_io == 'out' && h.isIn) return false;
                if (_reason.isNotEmpty && h.reason != _reason) return false;
                return true;
              }).toList();
              const head = TextStyle(fontSize: 13, color: Colors.black54, fontWeight: FontWeight.w600);
              Widget cell(String s, {int flex = 2, TextStyle? style, TextAlign align = TextAlign.start}) =>
                  Expanded(flex: flex, child: Text(s, textAlign: align, style: style, maxLines: 1, overflow: TextOverflow.ellipsis));
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(color: const Color(0xFFF1F3F6), borderRadius: BorderRadius.circular(8)),
                  child: Row(children: [
                    cell('시간', flex: 3, style: head),
                    cell('입출고', style: head),
                    cell('조정 사유', flex: 3, style: head),
                    cell('조정 개수', style: head, align: TextAlign.end),
                    cell('조정 후 재고', style: head, align: TextAlign.end),
                    cell('한 사람', flex: 3, style: head, align: TextAlign.end),
                  ]),
                ),
                Expanded(
                  child: !snap.hasData
                      ? const Center(child: CircularProgressIndicator())
                      : rows.isEmpty
                          ? const Center(child: Text('기록이 없어요.', style: TextStyle(color: Colors.black38)))
                          : ListView.builder(
                              itemCount: rows.length,
                              itemBuilder: (context, i) {
                                final h = rows[i];
                                final c = h.isIn ? _red : _blue;
                                return Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                                  decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFEDEFF2)))),
                                  child: Row(children: [
                                    cell(_time(h.at, now), flex: 3),
                                    cell(h.isIn ? '입고' : '출고'),
                                    cell(StockReason.name(h.reason) + (h.note.isEmpty ? '' : ' · ${h.note}'), flex: 3),
                                    cell('${h.isIn ? '+' : ''}${stockNum(h.delta)}',
                                        style: TextStyle(color: c, fontWeight: FontWeight.bold), align: TextAlign.end),
                                    cell(stockNum(h.after), align: TextAlign.end),
                                    cell(h.by, flex: 3, style: const TextStyle(color: Colors.black54), align: TextAlign.end),
                                  ]),
                                );
                              },
                            ),
                ),
              ]);
            },
          ),
        ),
      ])),
    );
  }
}

/// 442차: 유통기한 고르기 → 'YYYY-MM-DD' (닫으면 null)
Future<String?> pickExpiryDay(BuildContext context, {String current = ''}) async {
  final now = DateTime.now();
  final first = now.subtract(const Duration(days: 365));
  final last = now.add(const Duration(days: 3650));
  final cur = DateTime.tryParse(current);
  final d = await showMonthDatePicker(
    context: context,
    firstDate: first,
    lastDate: last,
    initialDate: cur != null && cur.isAfter(first) && cur.isBefore(last) ? cur : now.add(const Duration(days: 30)),
    helpText: '유통기한',
  );
  if (d == null) return null;
  return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

/// 442차: 유통기한 고르는 칸 (비울 수 있음)
class ExpiryDayButton extends StatelessWidget {
  const ExpiryDayButton({super.key, required this.value, required this.onChanged, this.hint = '날짜 고르기', this.clearable = true});
  final String value; // 'YYYY-MM-DD' 또는 ''
  final ValueChanged<String>? onChanged;
  final String hint;
  final bool clearable;

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              foregroundColor: value.isEmpty ? kAdminMuted : _navy,
              side: const BorderSide(color: kAdminBorder),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: onChanged == null
                ? null
                : () async {
                    final v = await pickExpiryDay(context, current: value);
                    if (v != null) onChanged!(v);
                  },
            icon: const Icon(Icons.event),
            label: Text(value.isEmpty ? hint : value.replaceAll('-', '.'), style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
        ),
        if (clearable && value.isNotEmpty)
          IconButton(tooltip: '유통기한 지우기', onPressed: onChanged == null ? null : () => onChanged!(''), icon: const Icon(Icons.close)),
      ]);
}

/// 442차: 로트 [폐기 처리] 확인 창 → 재고에서 뺌
Future<void> confirmWasteLot(BuildContext context,
    {required String itemId, required String name, required String unit, required StockLot lot, String by = '', String source = ''}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('폐기 처리할까요?', style: TextStyle(fontWeight: FontWeight.bold)),
      content: Text('$name — 유통기한 ${lot.exp.replaceAll('-', '.')}, ${stockNum(lot.qty)}$unit\n'
          '이 수량이 재고에서 빠지고 입출고 기록에 폐기로 남아요.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('닫기')),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('폐기 처리', style: TextStyle(color: _red, fontWeight: FontWeight.bold)),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await StockLiveService.changeLot(itemId, action: 'waste', expires: lot.exp, qty: lot.qty, by: by, source: source);
    messenger.showSnackBar(SnackBar(content: Text('$name ${stockNum(lot.qty)}$unit 폐기 처리했어요.')));
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('$e')));
  }
}

/// 442차: 이미 있는 재고(유통기한 모름)에 날짜 붙이기 — 수량은 그대로
class _LotLabelDialog extends StatefulWidget {
  const _LotLabelDialog({required this.item, required this.by, required this.source});
  final StockItem item;
  final String by;
  final String source;

  @override
  State<_LotLabelDialog> createState() => _LotLabelDialogState();
}

class _LotLabelDialogState extends State<_LotLabelDialog> {
  late final _qty = TextEditingController(text: _plain(widget.item.unknownQty));
  String _exp = '';
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _qty.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final it = widget.item;
    final n = num.tryParse(_qty.text.trim());
    if (n == null || n <= 0 || n > it.unknownQty) {
      return setState(() => _error = '개수를 확인해 주세요. (유통기한을 모르는 재고 ${stockNum(it.unknownQty)}${it.unit}까지)');
    }
    if (_exp.isEmpty) return setState(() => _error = '유통기한을 골라 주세요.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await StockLiveService.changeLot(it.id, action: 'label', expires: _exp, qty: n, by: widget.by, source: widget.source);
      if (mounted) Navigator.pop(context, '${it.name} ${stockNum(n)}${it.unit}에 유통기한을 넣었어요.');
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final it = widget.item;
    return ToolDialogShell(
      icon: Icons.event_available_outlined,
      title: '${it.name} 유통기한 넣기',
      subtitle: '이미 있는 재고에 날짜만 붙여요. 재고 수량은 바뀌지 않아요.',
      width: 440,
      actions: [
        ToolDialogButton(label: '닫기', onPressed: _busy ? null : () => Navigator.pop(context)),
        ToolDialogButton(primary: true, label: _busy ? '저장하는 중…' : '저장', onPressed: _busy ? null : _save),
      ],
      children: [
        const ToolFieldLabel('개수'),
        TextField(
          controller: _qty,
          enabled: !_busy,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
          decoration: toolInput(suffix: it.unit),
        ),
        const SizedBox(height: 14),
        const ToolFieldLabel('유통기한'),
        ExpiryDayButton(value: _exp, clearable: false, onChanged: _busy ? null : (v) => setState(() => _exp = v)),
        if (_error != null) ToolNotice(kind: ToolNoticeKind.danger, text: _error!),
      ],
    );
  }
}

/// [수량 조정] — 입고(+)·출고(−)·지금 수량으로 + 조정 사유 + 메모 → 결과 문구를 돌려줌(닫으면 null)
class StockAdjustDialog extends StatefulWidget {
  const StockAdjustDialog({super.key, required this.item, required this.source, this.by = ''});
  final StockItem item;
  final String source;
  final String by;

  @override
  State<StockAdjustDialog> createState() => _StockAdjustDialogState();
}

class _StockAdjustDialogState extends State<StockAdjustDialog> {
  String _mode = 'out'; // in · out · set
  String _reason = 'use';
  final _value = TextEditingController(text: '1');
  final _note = TextEditingController();
  String _exp = ''; // 442차: 입고할 때 유통기한 (선택)
  bool _busy = false;
  String? _error;

  static const _reasons = {
    'in': ['in', 'etc'],
    'out': ['use', 'waste', 'etc'],
    'set': ['fix', 'count', 'etc'],
  };

  StockItem get it => widget.item;
  num? get _n => num.tryParse(_value.text.trim());

  num? get _after {
    final n = _n;
    if (n == null) return null;
    final cur = it.qty ?? 0;
    final a = _mode == 'in' ? cur + n : _mode == 'out' ? cur - n : n;
    return a < 0 ? 0 : a;
  }

  void _setMode(String m) => setState(() {
        _mode = m;
        _reason = _reasons[m]!.first;
        if (m == 'set') _value.text = _plain(it.qty ?? 0);
      });

  Future<void> _save() async {
    final n = _n;
    if (n == null || n < 0) return setState(() => _error = '0 이상의 숫자를 넣어 주세요.');
    if (_mode != 'set' && n == 0) return setState(() => _error = '조정할 개수를 넣어 주세요.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final alerted = await StockLiveService.changeQty(
        [StockChange(it.id, _mode == 'set' ? 'set' : 'add', _mode == 'set' ? n : (_mode == 'in' ? n : -n), expires: _mode == 'in' ? _exp : '')],
        source: widget.source,
        reason: _reason,
        by: widget.by,
        note: _note.text,
      );
      if (!mounted) return;
      Navigator.pop(context,
          '${it.name} ${stockNum(_after)}${it.unit}로 바꿨어요.${alerted > 0 ? ' 적정 재고보다 적어서 사장님께 알렸어요.' : ''}');
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final n = _n;
    // 257차: 휴대폰(폭 500 미만)에서 버튼 글자가 세로로 깨지고, 키보드가 뜨면 [저장]이 입력 칸을 덮던 것
    //   → 창 여백을 줄이고(scrollable — 키보드가 떠도 밀려 올라감), 입고·출고 버튼은 아이콘 없이 짧은 글자로, 숫자 칸 자동 키보드 끔
    final phone = MediaQuery.sizeOf(context).width < 500;
    final unit = it.unit;
    return ToolDialogShell(
      icon: Icons.tune_rounded,
      title: '${it.name} 수량 조정',
      subtitle: '지금 ${stockNum(it.qty)}${it.qty == null ? '' : unit}',
      width: 460,
      insetPadding: phone ? const EdgeInsets.symmetric(horizontal: 14, vertical: 20) : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      children: [
        // 301차: 입고 · 출고 · 지금 수량으로 — 다른 관리자 창과 같은 고르기 모양
        ToolSegment<String>(
          value: _mode,
          onChanged: _busy ? null : _setMode,
          options: phone
              ? const [
                  ('in', '+ 입고', null),
                  ('out', '− 출고', null),
                  ('set', '수량 입력', null),
                ]
              : const [
                  ('in', '입고', Icons.add_rounded),
                  ('out', '출고', Icons.remove_rounded),
                  ('set', '지금 수량으로', Icons.edit_outlined),
                ],
        ),
        const SizedBox(height: 18),
        Row(children: [
          IconButton.filledTonal(
            iconSize: phone ? 24 : 28,
            onPressed: _busy ? null : () => setState(() => _value.text = _plain(((n ?? 0) - 1).clamp(0, 1000000))),
            icon: const Icon(Icons.remove),
          ),
          SizedBox(width: phone ? 6 : 10),
          Expanded(
            child: TextField(
              controller: _value,
              enabled: !_busy,
              autofocus: false, // 437차: 창이 열려도 키보드를 바로 띄우지 않음 — 가운데 숫자 칸을 눌러야 올라옴 (257차엔 휴대폰만 그랬음)
              textAlign: TextAlign.center,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
              onChanged: (_) => setState(() {}),
              style: TextStyle(fontSize: phone ? 24 : 28, fontWeight: FontWeight.w800),
              decoration: toolInput(suffix: unit, isDense: phone),
            ),
          ),
          SizedBox(width: phone ? 6 : 10),
          IconButton.filledTonal(
            iconSize: phone ? 24 : 28,
            onPressed: _busy ? null : () => setState(() => _value.text = _plain((n ?? 0) + 1)),
            icon: const Icon(Icons.add),
          ),
        ]),
        const SizedBox(height: 12),
        // 조정하면 얼마가 되는지 한눈에
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(color: const Color(0xFFF1F4F8), borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            const Text('조정 후 재고', style: TextStyle(fontSize: 13, color: Color(0xFF445064), fontWeight: FontWeight.w600)),
            const Spacer(),
            Text('${stockNum(_after)}$unit', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: _navy)),
          ]),
        ),
        if (_mode == 'in') ...[
          const SizedBox(height: 18),
          const ToolFieldLabel('유통기한 (선택)'),
          ExpiryDayButton(value: _exp, hint: '들어온 물건의 유통기한 고르기', onChanged: _busy ? null : (v) => setState(() => _exp = v)),
        ],
        const SizedBox(height: 18),
        const ToolFieldLabel('이유'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final r in _reasons[_mode]!)
            ChoiceChip(
              label: Text(StockReason.name(r)),
              selected: _reason == r,
              showCheckmark: false,
              selectedColor: _navy,
              labelStyle: TextStyle(fontWeight: FontWeight.w700, color: _reason == r ? Colors.white : const Color(0xFF445064)),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: _reason == r ? _navy : const Color(0xFFE6E9EE))),
              onSelected: _busy ? null : (_) => setState(() => _reason = r),
            ),
        ]),
        const SizedBox(height: 16),
        TextField(
          controller: _note,
          enabled: !_busy,
          maxLength: 100,
          decoration: toolInput(label: '메모 (선택)'),
        ),
        if (_error != null) ToolNotice(kind: ToolNoticeKind.danger, text: _error!),
      ],
      actions: [
        ToolDialogButton(label: '닫기', onPressed: _busy ? null : () => Navigator.pop(context)),
        ToolDialogButton(primary: true, label: _busy ? '저장하는 중…' : '저장', onPressed: _busy ? null : _save),
      ],
    );
  }
}

/// 상세 위 상태 알약 (사용 중 / 부족 알림) — 켜짐은 색이 칠해지고 꺼짐은 흰색
class _StatePill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool on;
  final Color onColor;
  final VoidCallback onTap;
  const _StatePill({required this.icon, required this.label, required this.on, required this.onColor, required this.onTap});

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: on ? onColor : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: on ? Colors.transparent : kAdminBorder),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 17, color: const Color(0xFF334155)),
            const SizedBox(width: 6),
            Text(label, style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF334155))),
          ]),
        ),
      );
}

/// 기록 필터 드롭다운 — 둥근 테두리 상자
class _FilterDrop extends StatelessWidget {
  final Widget child;
  const _FilterDrop({required this.child});

  @override
  Widget build(BuildContext context) => Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: kAdminBorder)),
        child: DropdownButtonHideUnderline(child: child),
      );
}

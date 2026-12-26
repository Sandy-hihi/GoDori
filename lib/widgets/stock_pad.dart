import 'dart:async';

import 'package:flutter/material.dart';

import 'package:boardpad/services/hangul_search.dart';
import 'package:boardpad/services/stock_live_service.dart';
import 'package:boardpad/services/stock_service.dart';
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';
import 'package:boardpad/widgets/stock_board.dart';
import 'package:boardpad/widgets/stock_item_picker.dart'; // 320차: 유통기한 ↔ 재고 품목 연결

/// 239차 매장용 패드(방 0) [재고] 탭 — 위: [재고 | 유통기한 n] 고르기 + [재고 부족 신고]
///   재고 = StockBoard(토스 재고관리처럼 목록 + 상세·입출고 기록·[수량 조정])
///   유통기한 = ExpiryBoard(업무 '유통기한 입력'으로 소분한 것 + 직접 추가, D-day, [다 씀]·[버림])
///     442차: 재고 품목의 로트(입고할 때 넣은 유통기한)도 같은 목록에 — 쓰면 저절로 줄고 [폐기 처리]로 재고에서 뺌
///   [재고 부족 신고] = 품목 고르기(또는 글) → 사장님 휴대폰 알림(품목과 상관없이 항상)
/// 직원용 — 한국어만
const _navy = Color(0xFF1E2B3C);
const _red = Color(0xFFD64545);
const _orange = Color(0xFFE67E22);

class StockPadPanel extends StatefulWidget {
  const StockPadPanel({super.key});

  @override
  State<StockPadPanel> createState() => _StockPadPanelState();
}

class _StockPadPanelState extends State<StockPadPanel> {
  late final Stream<List<Expiry>> _expiries = StockLiveService.watchActiveExpiries();
  String _view = 'stock';
  // 442차: 재고 목록 구독을 여기서 하나만 — [현재 재고]와 [유통기한]이 같이 씀(화면을 오갈 때 다시 읽지 않음)
  AsyncSnapshot<List<StockItem>> _items = const AsyncSnapshot.waiting();
  StreamSubscription<List<StockItem>>? _itemsSub;

  @override
  void initState() {
    super.initState();
    _itemsSub = StockService.watchItems(activeOnly: true).listen((v) {
      if (mounted) setState(() => _items = AsyncSnapshot.withData(ConnectionState.active, v));
    }, onError: (Object e) {
      if (mounted) setState(() => _items = AsyncSnapshot.withError(ConnectionState.active, e));
    });
  }

  @override
  void dispose() {
    _itemsSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFFF4F6F8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: StreamBuilder<List<Expiry>>(
          stream: _expiries,
          builder: (context, snap) {
            final exp = Expiry.merged(snap.data ?? const <Expiry>[], _items.data ?? const <StockItem>[]);
            final now = DateTime.now();
            final soon = exp.where((e) => (e.daysLeft(now) ?? 99) <= 1).length;
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                SegmentedButton<String>(
                  segments: [
                    const ButtonSegment(value: 'stock', icon: Icon(Icons.inventory_2_outlined), label: Text('현재 재고', style: TextStyle(fontSize: 16))), // 258차: 재고 앱·관리자 웹과 같은 이름
                    ButtonSegment(
                      value: 'expiry',
                      icon: Icon(Icons.event_outlined, color: soon > 0 ? _red : null),
                      label: Text('유통기한 ${exp.length}', style: TextStyle(fontSize: 16, color: soon > 0 ? _red : null)),
                    ),
                  ],
                  selected: {_view},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) => setState(() => _view = v.first),
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: () => showStockReportDialog(context),
                  style: FilledButton.styleFrom(backgroundColor: _orange, minimumSize: const Size(180, 50)),
                  icon: const Icon(Icons.report_outlined),
                  label: const Text('재고 부족 신고', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                ),
              ]),
              const SizedBox(height: 14),
              Expanded(child: _view == 'stock' ? StockBoard(shared: _items) : ExpiryBoard(list: exp, loading: !snap.hasData)),
            ]);
          },
        ),
      ),
    );
  }
}

/// 442차: 유통기한 기록 + 재고 로트를 스스로 구독해 보여 주는 목록 (관리자 웹·사장님 재고 앱)
class ExpiryBoardLive extends StatefulWidget {
  const ExpiryBoardLive({super.key, required this.by});
  final String by;

  @override
  State<ExpiryBoardLive> createState() => _ExpiryBoardLiveState();
}

class _ExpiryBoardLiveState extends State<ExpiryBoardLive> {
  late final Stream<List<Expiry>> _expiries = StockLiveService.watchActiveExpiries();
  late final Stream<List<StockItem>> _lots = StockLiveService.watchLotItems();

  @override
  Widget build(BuildContext context) => StreamBuilder<List<Expiry>>(
        stream: _expiries,
        builder: (context, a) => StreamBuilder<List<StockItem>>(
          stream: _lots,
          builder: (context, b) {
            final err = a.error ?? b.error;
            if (err != null) return Center(child: Text('읽지 못했어요: $err', style: const TextStyle(color: _red)));
            return ExpiryBoard(
              list: Expiry.merged(a.data ?? const [], b.data ?? const []),
              loading: !a.hasData || !b.hasData,
              by: widget.by,
            );
          },
        ),
      );
}

/// 유통기한 목록 (보관 중) — 날짜 빠른 순, 지남·오늘·내일 빨강, 2~3일 주황
class ExpiryBoard extends StatelessWidget {
  const ExpiryBoard({super.key, required this.list, this.loading = false, this.by = ''});
  final List<Expiry> list;
  final bool loading;
  final String by;

  /// 320차: 이미 올라온 유통기한에 재고 품목 연결·바꾸기·풀기 — 재고 목록은 이 버튼을 누를 때 한 번만 읽음
  Future<void> _link(BuildContext context, Expiry e) async {
    try {
      final items = await StockService.loadItems(activeOnly: true);
      if (!context.mounted) return;
      final r = await pickStockItem(context, items, selectedId: e.itemId, allowNone: e.itemId.isNotEmpty, title: '연결할 재고 품목');
      if (r == null) return;
      await StockLiveService.setExpiryItem(e.id, r.item?.id, r.item?.name);
    } catch (err) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('연결하지 못했어요: $err')));
    }
  }

  String get _source => by == '관리자 웹' ? 'web' : by == '사장님' ? 'phone' : 'pad';

  Future<void> _finish(BuildContext context, Expiry e, String status) async {
    try {
      await StockLiveService.finishExpiry(e.id, status, by: by.isEmpty ? '매장 패드' : by);
    } catch (err) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('바꾸지 못했어요: $err')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        const Expanded(
          child: Text('입고·소분하며 적은 유통기한이 여기에 모여요. 재고와 묶인 것은 쓰면 저절로 줄어요.',
              style: TextStyle(color: Colors.black54)),
        ),
        const SizedBox(width: 12),
        AdminPrimaryButton(
          icon: Icons.add,
          label: '유통기한 추가',
          onPressed: () => showDialog<void>(context: context, builder: (_) => _ExpiryAddDialog(by: by)),
        ),
      ]),
      const SizedBox(height: 10),
      Expanded(
        child: loading
            ? const Center(child: CircularProgressIndicator())
            : list.isEmpty
                ? const Center(child: Text('보관 중인 유통기한이 없어요.', style: TextStyle(color: Colors.black45, fontSize: 16)))
                : ListView.separated(
                    itemCount: list.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, i) {
                      final e = list[i];
                      final d = e.daysLeft(now);
                      final color = d == null
                          ? Colors.black45
                          : d <= 1
                              ? _red
                              : d <= 3
                                  ? _orange
                                  : Colors.black54;
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: d != null && d <= 1 ? const Color(0xFFF5C2C2) : Colors.transparent),
                        ),
                        child: Row(children: [
                          Container(
                            width: 84,
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
                            child: Text(Expiry.dayLabel(d),
                                textAlign: TextAlign.center, style: TextStyle(color: color, fontWeight: FontWeight.bold)),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text('${e.name}${e.qty.isEmpty ? '' : ' ${e.qty}'}',
                                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                              Text(
                                '유통기한 ${e.expiresShort}'
                                '${e.by.isEmpty ? '' : ' · ${e.by}'}${e.source == 'task' ? ' · 업무' : e.source == 'lot' ? ' · 재고와 묶임' : ''}',
                                style: const TextStyle(color: Colors.black54),
                              ),
                              if (e.itemId.isNotEmpty && e.lotQty == null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                                    const Icon(Icons.link, size: 15, color: _navy),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text('재고: ${e.itemName.isEmpty ? '연결됨' : e.itemName}',
                                          maxLines: 1, overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(color: _navy, fontWeight: FontWeight.w600, fontSize: 13)),
                                    ),
                                  ]),
                                ),
                            ]),
                          ),
                          if (e.lotQty != null)
                            TextButton(
                              onPressed: () => confirmWasteLot(context,
                                  itemId: e.itemId, name: e.name, unit: e.lotUnit, lot: StockLot(e.expires, e.lotQty!), by: by, source: _source),
                              child: const Text('폐기 처리', style: TextStyle(color: _red)),
                            )
                          else ...[
                            TextButton(onPressed: () => _link(context, e), child: Text(e.itemId.isEmpty ? '재고 연결' : '연결 변경')),
                            TextButton(onPressed: () => _finish(context, e, 'used'), child: const Text('다 씀')),
                            TextButton(
                              onPressed: () => _finish(context, e, 'discarded'),
                              child: const Text('버림', style: TextStyle(color: _red)),
                            ),
                          ],
                        ]),
                      );
                    },
                  ),
      ),
    ]);
  }
}

class _ExpiryAddDialog extends StatefulWidget {
  const _ExpiryAddDialog({this.by = ''});
  final String by;

  @override
  State<_ExpiryAddDialog> createState() => _ExpiryAddDialogState();
}

class _ExpiryAddDialogState extends State<_ExpiryAddDialog> {
  final _name = TextEditingController();
  final _qty = TextEditingController();
  final _who = TextEditingController();
  String _date = ''; // 'YYYY-MM-DD'
  StockItem? _linked; // 320차: 연결한 재고 품목
  bool _addStock = true; // 439차: 연결한 품목이고 개수가 숫자면 재고 수량에도 더함
  bool _busy = false;
  String? _error;

  /// 439차: 개수 칸 앞의 숫자('2병' → 2). 숫자로 시작하지 않으면 null
  num? get _qtyNum {
    final m = RegExp(r'^\s*(\d+(?:\.\d+)?)').firstMatch(_qty.text);
    if (m == null) return null;
    final v = num.tryParse(m[1]!);
    return v == null || v <= 0 || v > 100000 ? null : v;
  }

  /// 320차: 재고 품목 고르기 — 목록은 누를 때 한 번만 읽음. 고르면 품목 이름이 비어 있을 때 이름도 채움
  Future<void> _pickItem() async {
    try {
      final items = await StockService.loadItems(activeOnly: true);
      if (!mounted) return;
      final r = await pickStockItem(context, items, selectedId: _linked?.id ?? '', allowNone: _linked != null, title: '연결할 재고 품목');
      if (r == null || !mounted) return;
      setState(() {
        _linked = r.item;
        if (r.item != null && _name.text.trim().isEmpty) _name.text = r.item!.name;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '재고 품목을 불러오지 못했어요: $e');
    }
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty || _date.isEmpty) return setState(() => _error = '품목 이름과 유통기한을 넣어 주세요.');
    setState(() {
      _busy = true;
      _error = null;
    });
    final who = _who.text.trim().isNotEmpty ? _who.text.trim() : widget.by;
    final source = widget.by == '관리자 웹' ? 'web' : widget.by == '사장님' ? 'phone' : 'pad';
    final linked = _linked, n = _qtyNum;
    try {
      if (linked != null && n != null) {
        // 442차: 재고 품목과 묶음 — 유통기한 기록을 따로 만들지 않고 그 품목의 로트로
        if (_addStock) {
          await StockLiveService.changeQty([StockChange(linked.id, 'add', n, expires: _date)], source: source, reason: 'in', by: who);
        } else {
          await StockLiveService.changeLot(linked.id, action: 'label', expires: _date, qty: n, by: who, source: source);
        }
      } else {
        await StockLiveService.addExpiry(
          name: _name.text,
          qty: _qty.text,
          expires: _date,
          by: who.isEmpty ? '매장 패드' : who,
          itemId: linked?.id,
          itemName: linked?.name,
        );
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '저장하지 못했어요: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ToolDialogShell(
      icon: Icons.event_available_outlined,
      title: '유통기한 추가',
      subtitle: '재고 품목을 고르고 개수를 적으면 재고와 묶여요.',
      width: 440,
      children: [
        const ToolFieldLabel('재고 품목 연결'),
        if (_linked == null)
          const Padding(
            padding: EdgeInsets.only(bottom: 6),
            child: Text('재고 품목을 연결하고 개수를 적으면 재고 수량에도 입고로 더해져요. 연결 안 하면 유통기한만 따로 저장돼요.',
                style: TextStyle(fontSize: 12.5, color: Colors.black54)),
          ),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            alignment: Alignment.centerLeft,
            foregroundColor: _linked == null ? kAdminMuted : _navy,
            side: const BorderSide(color: kAdminBorder),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          onPressed: _busy ? null : _pickItem,
          icon: const Icon(Icons.link),
          label: Text(_linked == null ? '재고에서 고르기' : _linked!.name, style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
        const SizedBox(height: 14),
        const ToolFieldLabel('품목'),
        TextField(controller: _name, maxLength: 40, decoration: toolInput(hint: '예: 우유 소분').copyWith(counterText: '')),
        const SizedBox(height: 14),
        const ToolFieldLabel('개수 (선택)'),
        TextField(controller: _qty, maxLength: 20, onChanged: (_) => setState(() {}), decoration: toolInput(hint: '예: 2병').copyWith(counterText: '')),
        if (_linked != null && _qtyNum != null)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            value: _addStock,
            onChanged: _busy ? null : (v) => setState(() => _addStock = v ?? true),
            title: Text(
              _linked!.qty == null
                  ? "재고 '${_linked!.name}'에도 ${stockNum(_qtyNum!)}${_linked!.unit} 입고로 더하기"
                  : "재고 '${_linked!.name}'에도 더하기: ${stockNum(_linked!.qty!)} → ${stockNum(_linked!.qty! + _qtyNum!)}${_linked!.unit}",
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              _addStock ? '목록에는 재고 품목 이름·단위로 보여요. 이미 입고를 따로 넣었다면 체크를 풀어 주세요.' : '재고 수량은 그대로 두고, 지금 있는 재고에 유통기한만 붙여요.',
              style: const TextStyle(fontSize: 12.5),
            ),
          ),
        const SizedBox(height: 14),
        const ToolFieldLabel('유통기한'),
        ExpiryDayButton(value: _date, clearable: false, onChanged: _busy ? null : (v) => setState(() => _date = v)),
        const SizedBox(height: 14),
        const ToolFieldLabel('한 사람 (선택)'),
        TextField(controller: _who, maxLength: 20, decoration: toolInput().copyWith(counterText: '')),
        if (_error != null) ToolNotice(text: _error!, kind: ToolNoticeKind.danger),
      ],
      actions: [
        ToolDialogButton(label: '닫기', onPressed: _busy ? null : () => Navigator.pop(context)),
        ToolDialogButton(label: _busy ? '저장 중…' : '추가', primary: true, onPressed: _busy ? null : _save),
      ],
    );
  }
}

/// [재고 부족 신고] — 품목 고르기(검색) 또는 글 + 이름(선택) → 사장님 폰 알림. 매장 패드·재고 앱이 같이 씀
Future<void> showStockReportDialog(BuildContext context, {String by = ''}) async {
  final msg = await showDialog<String>(context: context, builder: (_) => _StockReportDialog(by: by));
  if (msg != null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }
}

class _StockReportDialog extends StatefulWidget {
  const _StockReportDialog({this.by = ''});
  final String by;

  @override
  State<_StockReportDialog> createState() => _StockReportDialogState();
}

class _StockReportDialogState extends State<_StockReportDialog> {
  late final Future<List<StockItem>> _items = StockService.loadItems(activeOnly: true);
  // 328차: 이미 신고돼 사장님이 알고 있는 품목(품목 ID → 가장 먼저 한 신고). 못 읽으면 표시만 없음
  Map<String, StockReport> _open = const {};
  final _search = TextEditingController();
  final _text = TextEditingController();
  final _who = TextEditingController();
  StockItem? _picked;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    StockLiveService.loadOpenReports().then((list) {
      if (!mounted) return;
      final m = <String, StockReport>{};
      for (final r in list) {
        if (r.itemId.isEmpty) continue;
        final prev = m[r.itemId];
        if (prev == null || (r.at ?? DateTime(3000)).isBefore(prev.at ?? DateTime(3000))) m[r.itemId] = r;
      }
      setState(() => _open = m);
    }).catchError((_) {});
  }

  static String _hm(DateTime? t) {
    if (t == null) return '';
    final k = t.toUtc().add(const Duration(hours: 9));
    return '${k.hour}:${k.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _send() async {
    if (_picked == null && _text.text.trim().isEmpty) {
      return setState(() => _error = '품목을 고르거나 무엇이 떨어졌는지 써 주세요.');
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final pushed = await StockLiveService.report(
        itemId: _picked?.id,
        text: _text.text,
        by: _who.text.trim().isNotEmpty ? _who.text : widget.by,
      );
      if (!mounted) return;
      Navigator.pop(context, pushed > 0 ? '사장님 휴대폰으로 알렸어요.' : '신고를 저장했어요. (사장님 휴대폰 앱이 아직 연결되지 않았어요)');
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
    return AlertDialog(
      title: const Text('재고 부족 신고', style: TextStyle(fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: 480,
        height: 520,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('떨어진 품목을 고르거나 직접 써 주세요. 사장님 휴대폰으로 바로 알려요.', style: TextStyle(color: Colors.black54)),
          const SizedBox(height: 10),
          TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: '품목 찾기 (초성도 돼요)', isDense: true, border: OutlineInputBorder()),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: FutureBuilder<List<StockItem>>(
              future: _items,
              builder: (context, snap) {
                if (snap.hasError) return const Center(child: Text('품목 목록을 못 읽었어요 — 아래에 직접 써 주세요.'));
                if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                final q = _search.text.trim().toLowerCase();
                final list = snap.data!.where((e) => q.isEmpty || hangulMatch(e.name, q)).toList();
                return ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (context, i) {
                    final e = list[i];
                    final sel = _picked?.id == e.id;
                    return ListTile(
                      dense: true,
                      selected: sel,
                      selectedTileColor: const Color(0xFFFFF1E0),
                      leading: Icon(sel ? Icons.check_circle : Icons.circle_outlined, color: sel ? _orange : Colors.black26),
                      title: Row(children: [
                        Flexible(child: Text(e.name)),
                        if (_open[e.id] != null)
                          Container(
                            margin: const EdgeInsets.only(left: 8),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(color: const Color(0xFFFFE0B2), borderRadius: BorderRadius.circular(10)),
                            child: const Text('이미 신고됨', style: TextStyle(fontSize: 12, color: _orange, fontWeight: FontWeight.bold)),
                          ),
                      ]),
                      subtitle: Text(
                          '${e.categoryLabel} · 지금 ${stockNum(e.qty)}${e.qty == null ? '' : e.unit}'
                          '${_open[e.id] != null ? '\n사장님이 알고 계세요 — ${_open[e.id]!.by.isEmpty ? '' : '${_open[e.id]!.by} · '}${_hm(_open[e.id]!.at)} 신고, 아직 처리 전' : ''}'),
                      onTap: _busy ? null : () => setState(() => _picked = sel ? null : e),
                    );
                  },
                );
              },
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _text,
            enabled: !_busy,
            maxLength: 100,
            decoration: const InputDecoration(labelText: '내용 (선택)', hintText: '예: 빨대 다 떨어짐, 내일까지 필요', border: OutlineInputBorder(), isDense: true),
          ),
          TextField(
            controller: _who,
            enabled: !_busy,
            maxLength: 20,
            decoration: const InputDecoration(labelText: '이름 (선택)', border: OutlineInputBorder(), isDense: true),
          ),
          if (_picked != null && _open[_picked!.id] != null)
            const Padding(
              padding: EdgeInsets.only(bottom: 4),
              child: Text('이 품목은 이미 신고돼서 사장님이 알고 계세요. 꼭 다시 알려야 할 때만 보내 주세요.', style: TextStyle(color: _orange, fontWeight: FontWeight.w600)),
            ),
          if (_error != null) Text(_error!, style: const TextStyle(color: _red)),
        ]),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('닫기')),
        FilledButton.icon(
          onPressed: _busy ? null : _send,
          style: FilledButton.styleFrom(backgroundColor: _orange, minimumSize: const Size(140, 48)),
          icon: _busy
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.send),
          label: Text(_picked != null && _open[_picked!.id] != null ? '그래도 다시 알리기' : '사장님께 알리기'),
        ),
      ],
    );
  }
}

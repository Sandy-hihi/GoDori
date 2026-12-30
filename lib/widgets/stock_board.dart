import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:boardpad/services/hangul_search.dart';
import 'package:boardpad/services/stock_live_service.dart';
import 'package:boardpad/services/stock_service.dart';
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';
import 'package:boardpad/widgets/month_date_picker.dart';
import 'package:boardpad/widgets/stock_detail.dart';
import 'package:boardpad/widgets/stock_pad.dart';

/// 재고 전체 목록 (446차 — 재고 개선 요청서 2.1) — 매장 패드·관리자 웹·재고 앱이 같이 씀
///   상품당 한 줄: 제품명 | 소분 전 재고량 | 소분 재고량 | 가장 빠른 유통기한. 모든 상품이 늘 보임(다 떨어지면 '품절', 등록 안 한 값은 빈칸)
///   누르면 상품 상세(stock_detail.dart) — 넓은 화면은 그 자리에서, 좁은 화면(휴대폰)은 새 화면으로
///   예전 '현재 재고'(239차 목록+상세)·'재고 항목'·'유통기한' 세 화면을 합친 것
///   재고 품목과 안 이은 유통기한(업무에서 글자로만 적은 것 등)은 위쪽 '따로 적은 유통기한' 버튼으로
/// 직원·사장님용 — 한국어만
const _navy = Color(0xFF1E2B3C);
const _red = Color(0xFFD64545);

// 숫자 칸에 넣을 글 (쉼표 없이) — 보여 줄 때는 stock_service.dart stockNum('1,234')
String _plain(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

const _sorts = {'order': '기본 순서', 'exp': '유통기한 빠른 순', 'recent': '최근 사용 순', 'low': '재고 적은 순', 'high': '재고 많은 순', 'short': '부족한 것만'};

class StockBoard extends StatefulWidget {
  const StockBoard({super.key, this.admin = false, this.by = '', this.source = '', this.initialSort = 'order', this.onEdit, this.onManage});
  final bool admin; // 관리자 웹 — 숨긴 상품도 보임
  final String by; // 바꾼 사람 (비우면 서버가 '매장 패드'·'관리자 웹'·'직원'으로)
  final String source; // 'pad' · 'web' · 'phone' (비우면 admin이면 web, 아니면 pad)
  final String initialSort;
  final void Function(BuildContext context, StockItem item)? onEdit; // 상품 정보 고치기 (사장님·관리자 웹만)
  final VoidCallback? onManage; // [상품 추가·순서] (관리자 웹)
  String get sourceOrDefault => source.isNotEmpty ? source : (admin ? 'web' : 'pad');

  @override
  State<StockBoard> createState() => _StockBoardState();
}

class _StockBoardState extends State<StockBoard> {
  final _subs = <StreamSubscription>[];
  List<StockItem>? _all;
  List<Expiry> _separate = const []; // 재고 품목의 로트가 아닌, 따로 적은 유통기한
  String? _error;
  final _search = TextEditingController();
  String _category = '';
  late String _sort = widget.initialSort;
  String? _open; // 넓은 화면에서 연 상품

  @override
  void initState() {
    super.initState();
    _subs.add(StockService.watchItems(activeOnly: !widget.admin).listen((v) {
      if (mounted) setState(() => _all = v);
    }, onError: (Object e) {
      if (mounted) setState(() => _error = '$e');
    }));
    _subs.add(StockLiveService.watchActiveExpiries().listen((v) {
      if (mounted) setState(() => _separate = v);
    }, onError: (_) {}));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _search.dispose();
    super.dispose();
  }

  List<StockItem> _filtered(List<StockItem> all) {
    final q = _search.text.trim().toLowerCase();
    final list = all.where((e) {
      if (_category.isNotEmpty && e.categoryLabel != _category) return false;
      if (q.isNotEmpty && !hangulMatch(e.name, q) && !hangulMatch(e.category, q)) return false;
      if (_sort == 'short' && !e.low && !e.soldOut) return false;
      return true;
    }).toList();
    // 값이 없는 것은 맨 아래, 같으면 기본 순서 유지
    void by<T extends Comparable<Object>>(T? Function(StockItem e) key, {bool desc = false}) {
      final order = {for (final (i, e) in list.indexed) e.id: i};
      list.sort((a, b) {
        final x = key(a), y = key(b);
        final c = x == null || y == null ? (x == null ? 1 : 0) - (y == null ? 1 : 0) : (desc ? y.compareTo(x) : x.compareTo(y));
        return c != 0 ? c : order[a.id]! - order[b.id]!;
      });
    }

    switch (_sort) {
      case 'exp':
        by<String>((e) => e.firstExp.isEmpty ? null : e.firstExp);
      case 'recent':
        by<num>((e) => e.qtyAt?.millisecondsSinceEpoch, desc: true);
      case 'low':
        by<num>((e) => e.qty);
      case 'high':
        by<num>((e) => e.qty, desc: true);
    }
    return list;
  }

  void _tap(StockItem e, bool wide) {
    if (wide) return setState(() => _open = e.id);
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        appBar: AppBar(title: const Text('상품 상세', style: TextStyle(fontWeight: FontWeight.bold))),
        backgroundColor: const Color(0xFFF4F6F8),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: StockDetail(itemId: e.id, admin: widget.admin, by: widget.by, source: widget.sourceOrDefault, onEdit: widget.onEdit),
          ),
        ),
      ),
    ));
  }

  void _openSeparate() => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('따로 적은 유통기한', style: TextStyle(fontWeight: FontWeight.bold))),
          backgroundColor: const Color(0xFFF4F6F8),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: ExpiryBoardLive(by: widget.by.isNotEmpty ? widget.by : (widget.admin ? '관리자 웹' : ''), source: widget.sourceOrDefault),
            ),
          ),
        ),
      ));

  @override
  Widget build(BuildContext context) {
    if (_error != null) return Center(child: Text('재고를 읽지 못했어요: $_error', style: const TextStyle(color: _red)));
    final all = _all;
    if (all == null) return const Center(child: CircularProgressIndicator());
    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth >= 640;
      final open = _open;
      if (wide && open != null && all.any((e) => e.id == open)) {
        // 뒤로 가기(안드로이드)를 누르면 목록으로
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && mounted) setState(() => _open = null);
          },
          child: StockDetail(
            key: ValueKey(open),
            itemId: open,
            admin: widget.admin,
            by: widget.by,
            source: widget.sourceOrDefault,
            onEdit: widget.onEdit,
            onBack: () => setState(() => _open = null),
          ),
        );
      }
      return _listView(all, wide);
    });
  }

  Widget _listView(List<StockItem> all, bool wide) {
    final list = _filtered(all);
    final cats = {for (final e in all) e.categoryLabel}.toList();
    final now = DateTime.now();
    final soon = _separate.where((e) => (e.daysLeft(now) ?? 99) <= 1).length;
    final search = TextField(
      controller: _search,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.search),
        hintText: '제품명 검색 (초성도 돼요)',
        isDense: true,
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
      ),
    );
    Widget menu(String tip, IconData icon, String label, bool active, String value, Map<String, String> items, ValueChanged<String> onPick) =>
        PopupMenuButton<String>(
          tooltip: tip,
          initialValue: value,
          onSelected: onPick,
          itemBuilder: (_) => [
            for (final e in items.entries)
              PopupMenuItem(
                value: e.key,
                child: Row(children: [
                  Icon(Icons.check, size: 18, color: value == e.key ? _navy : Colors.transparent),
                  const SizedBox(width: 8),
                  Text(e.value, style: TextStyle(fontWeight: value == e.key ? FontWeight.bold : FontWeight.normal)),
                ]),
              ),
          ],
          child: Container(
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(color: active ? const Color(0xFFE8EDF4) : Colors.white, borderRadius: BorderRadius.circular(10)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 20, color: _navy),
              const SizedBox(width: 6),
              Text(label, style: const TextStyle(fontWeight: FontWeight.w600, color: _navy)),
              const Icon(Icons.arrow_drop_down, color: _navy),
            ]),
          ),
        );
    final tools = <Widget>[
      menu('카테고리', Icons.place_outlined, _category.isEmpty ? '전체 카테고리' : _category, _category.isNotEmpty, _category,
          {'': '전체 카테고리', for (final c in cats) c: c}, (v) => setState(() => _category = v)),
      menu('정렬 방식', Icons.sort, _sorts[_sort] ?? '정렬', _sort != 'order', _sort, _sorts, (v) => setState(() => _sort = v)),
      if (_separate.isNotEmpty)
        TextButton.icon(
          onPressed: _openSeparate,
          style: TextButton.styleFrom(foregroundColor: soon > 0 ? _red : _navy, minimumSize: const Size(0, 46), backgroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
          icon: const Icon(Icons.event_outlined, size: 20),
          label: Text('따로 적은 유통기한 ${_separate.length}', style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
      if (widget.onManage != null)
        TextButton.icon(
          onPressed: widget.onManage,
          style: TextButton.styleFrom(foregroundColor: Colors.white, backgroundColor: _navy, minimumSize: const Size(0, 46), padding: const EdgeInsets.symmetric(horizontal: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
          icon: const Icon(Icons.add, size: 20),
          label: const Text('상품 추가·순서', style: TextStyle(fontWeight: FontWeight.w700)),
        ),
    ];
    const head = TextStyle(fontSize: 13, color: Colors.black54, fontWeight: FontWeight.w600);
    Widget cells(Widget a, Widget b, Widget c, Widget d) => Row(children: [
          Expanded(flex: wide ? 6 : 5, child: a),
          Expanded(flex: 3, child: b),
          Expanded(flex: 3, child: c),
          Expanded(flex: 4, child: d),
        ]);
    // 등록 안 한 값은 빈칸, 0이면 품절
    Widget qty(num? v, String unit, bool low) => Text(
          v == null ? '' : (v <= 0 ? '품절' : '${stockNum(v)}$unit'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: wide ? 17 : 15, fontWeight: FontWeight.w800, color: low || (v != null && v <= 0) ? _red : Colors.black87),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (wide)
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [SizedBox(width: 280, child: search), ...tools])
      else ...[
        search,
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: tools),
      ],
      const SizedBox(height: 10),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: const BoxDecoration(color: Color(0xFFE9ECF1), borderRadius: BorderRadius.vertical(top: Radius.circular(12))),
        child: cells(
          const Text('제품명', style: head),
          Text(wide ? '소분 전 재고량' : '소분 전', style: head),
          Text(wide ? '소분 재고량' : '소분', style: head),
          const Text('유통기한', style: head),
        ),
      ),
      Expanded(
        child: list.isEmpty
            ? Center(
                child: Text(
                  all.isEmpty ? '재고 상품이 아직 없어요.\n사장님이 관리자 웹 \'재고관리\'나 재고 앱에서 만들면 여기에 나와요.' : (_sort == 'short' ? '부족한 상품이 없어요.' : '찾는 상품이 없어요.'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.black45, height: 1.5),
                ),
              )
            : ListView.separated(
                itemCount: list.length,
                separatorBuilder: (_, _) => const Divider(height: 1, color: kAdminBorder),
                itemBuilder: (context, i) {
                  final e = list[i];
                  final exp = e.firstExp;
                  return Material(
                    color: Colors.white,
                    child: InkWell(
                      onTap: () => _tap(e, wide),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                        child: cells(
                          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Flexible(
                                child: Text(e.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: e.active ? Colors.black87 : Colors.black38)),
                              ),
                              if (e.alertOn)
                                const Padding(padding: EdgeInsets.only(left: 4), child: Icon(Icons.notifications_active, size: 14, color: Colors.orange)),
                            ]),
                            Text(
                              [e.categoryLabel, if (e.soldOut) '품절' else if (e.low) '부족', if (!e.active) '숨김'].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: e.soldOut || e.low ? _red : Colors.black45),
                            ),
                          ]),
                          e.split ? qty(e.packQty, e.packUnit, e.packLow) : qty(e.qty, e.unit, e.low),
                          e.split ? qty(e.qty, e.unit, e.minQty != null && (e.qty ?? 0) < e.minQty!) : const SizedBox.shrink(),
                          exp.isEmpty
                              ? const SizedBox.shrink()
                              : Text('${stockDay(exp, short: !wide)}${wide ? '  ${Expiry.dayLabel(expiryDaysLeft(exp, now))}' : ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: wide ? 15 : 13.5, fontWeight: FontWeight.w600, color: stockExpColor(exp, now))),
                        ),
                      ),
                    ),
                  );
                },
              ),
      ),
    ]);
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

/// 442차: 이력 없이 있던 재고에 유통기한 붙이기 — 수량은 그대로. 446차: [pack] = 소분 전 재고
class StockLotLabelDialog extends StatefulWidget {
  const StockLotLabelDialog({super.key, required this.item, this.pack = false, required this.by, required this.source});
  final StockItem item;
  final bool pack;
  final String by;
  final String source;

  @override
  State<StockLotLabelDialog> createState() => StockLotLabelDialogState();
}

class StockLotLabelDialogState extends State<StockLotLabelDialog> {
  late final _qty = TextEditingController(text: _plain(_max));
  num get _max => widget.pack ? widget.item.unknownPack : widget.item.unknownQty;
  String get _unit => widget.pack ? widget.item.packUnit : widget.item.unit;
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
    if (n == null || n <= 0 || n > _max) {
      return setState(() => _error = '개수를 확인해 주세요. (이력 없이 있던 재고 ${stockNum(_max)}$_unit까지)');
    }
    if (_exp.isEmpty) return setState(() => _error = '유통기한을 골라 주세요.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await StockLiveService.changeLot(it.id, action: 'label', expires: _exp, qty: n, pack: widget.pack, by: widget.by, source: widget.source);
      if (mounted) Navigator.pop(context, '${it.name} ${stockNum(n)}$_unit에 유통기한을 넣었어요.');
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
          decoration: toolInput(suffix: _unit),
        ),
        const SizedBox(height: 14),
        const ToolFieldLabel('유통기한'),
        ExpiryDayButton(value: _exp, clearable: false, onChanged: _busy ? null : (v) => setState(() => _exp = v)),
        if (_error != null) ToolNotice(kind: ToolNoticeKind.danger, text: _error!),
      ],
    );
  }
}

/// [입고]·[사용]·[수량 맞추기] + 이유 + 메모 → 결과 문구를 돌려줌(닫으면 null)
///   446차: 소분 쓰는 상품은 입고 = 소분 전, 사용·맞추기 = 소분(소분 전도 고를 수 있음)
class StockAdjustDialog extends StatefulWidget {
  const StockAdjustDialog({super.key, required this.item, required this.source, this.by = '', this.mode = 'out'});
  final String mode; // in · out · set
  final StockItem item;
  final String source;
  final String by;

  @override
  State<StockAdjustDialog> createState() => _StockAdjustDialogState();
}

class _StockAdjustDialogState extends State<StockAdjustDialog> {
  late String _mode = widget.mode;
  late String _reason = _reasons[_mode]!.first;
  late bool _pack = it.split && _mode == 'in'; // 소분 전 재고를 바꿈
  late final _value = TextEditingController(text: _mode == 'set' ? _plain(_cur ?? 0) : '1');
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
  num? get _cur => _pack ? it.packQty : it.qty;
  String get _unit => _pack ? it.packUnit : it.unit;
  num? get _n => num.tryParse(_value.text.trim());

  num? get _after {
    final n = _n;
    if (n == null) return null;
    final cur = _cur ?? 0;
    final a = _mode == 'in' ? cur + n : _mode == 'out' ? cur - n : n;
    return a < 0 ? 0 : a;
  }

  void _setMode(String m) => setState(() {
        _mode = m;
        _reason = _reasons[m]!.first;
        if (it.split) _pack = m == 'in';
        if (m == 'set') _value.text = _plain(_cur ?? 0);
      });

  void _setPack(bool v) => setState(() {
        _pack = v;
        _value.text = _mode == 'set' ? _plain(_cur ?? 0) : '1';
      });

  /// 소분이 모자랄 때 — 'pack' 소분 전에서 빼기 · 'rest' 있는 만큼만 · null 닫기
  Future<String?> _askShort(num n) => showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('소분이 ${stockNum(n - (it.qty ?? 0))}${it.unit} 모자라요', style: const TextStyle(fontWeight: FontWeight.bold)),
          content: Text('지금 소분은 ${stockNum(it.qty ?? 0)}${it.unit}, 소분 전은 ${stockNum(it.packQty ?? 0)}${it.packUnit} 있어요.\n소분하지 않고 바로 썼다면 소분 전 재고에서 빼 주세요.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('닫기')),
            if ((it.qty ?? 0) > 0) TextButton(onPressed: () => Navigator.pop(ctx, 'rest'), child: const Text('있는 만큼만 빼기')),
            if ((it.packQty ?? 0) > 0) TextButton(onPressed: () => Navigator.pop(ctx, 'pack'), child: const Text('소분 전에서 빼기')),
          ],
        ),
      );

  Future<void> _save() async {
    final n = _n;
    if (n == null || n < 0) return setState(() => _error = '0 이상의 숫자를 넣어 주세요.');
    if (_mode != 'set' && n == 0) return setState(() => _error = '조정할 개수를 넣어 주세요.');
    if (_mode == 'out' && it.split && !_pack && n > (it.qty ?? 0)) {
      final pick = await _askShort(n);
      if (!mounted || pick == null) return;
      if (pick == 'pack') return _setPack(true); // 단위가 달라서 몇 봉인지 다시 적게
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final alerted = await StockLiveService.changeQty(
        [
          StockChange(it.id, _mode == 'set' ? 'set' : 'add', _mode == 'set' ? n : (_mode == 'in' ? n : -n),
              expires: _mode == 'in' ? _exp : '', pack: _pack, lot: _mode == 'in'),
        ],
        source: widget.source,
        reason: _reason,
        by: widget.by,
        note: _note.text,
      );
      if (!mounted) return;
      Navigator.pop(context,
          '${it.name}${_pack ? ' 소분 전' : ''} ${stockNum(_after)}$_unit(으)로 바꿨어요.${alerted > 0 ? ' 적정 재고보다 적어서 사장님께 알렸어요.' : ''}');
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
    final unit = _unit;
    return ToolDialogShell(
      icon: Icons.tune_rounded,
      title: '${it.name} ${const {'in': '입고', 'out': '사용', 'set': '수량 맞추기'}[_mode]}',
      subtitle: '${it.split ? (_pack ? '소분 전 ' : '소분 ') : ''}지금 ${_cur == null ? '수량을 아직 몰라요' : '${stockNum(_cur)}$unit'}',
      width: 460,
      insetPadding: phone ? const EdgeInsets.symmetric(horizontal: 14, vertical: 20) : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      children: [
        // 301차: 입고 · 출고 · 지금 수량으로 — 다른 관리자 창과 같은 고르기 모양
        ToolSegment<String>(
          value: _mode,
          onChanged: _busy ? null : _setMode,
          options: phone
              ? const [
                  ('in', '입고', null),
                  ('out', '사용', null),
                  ('set', '맞추기', null),
                ]
              : const [
                  ('in', '입고', Icons.add_rounded),
                  ('out', '사용', Icons.remove_rounded),
                  ('set', '수량 맞추기', Icons.edit_outlined),
                ],
        ),
        if (it.split && _mode != 'in') ...[
          const SizedBox(height: 10),
          ToolSegment<bool>(
            value: _pack,
            onChanged: _busy ? null : _setPack,
            options: const [(false, '소분', null), (true, '소분 전', null)],
          ),
        ],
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

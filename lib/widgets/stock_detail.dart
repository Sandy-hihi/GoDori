import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:boardpad/services/file_download.dart';
import 'package:boardpad/services/stock_live_service.dart';
import 'package:boardpad/services/stock_service.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/task_service.dart' show dateKey, kst;
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';
import 'package:boardpad/widgets/stock_board.dart';

/// 446차 상품 상세 (재고 개선 요청서 2.1·2.3) — 목록(stock_board.dart)에서 상품을 누르면 열림
///   위: 소분 전·소분의 지금 재고량과 유통기한 / 버튼: 입고 · 소분 · 사용 · 수량 맞추기
///   아래: 소분 전 이력 · 소분 이력 표(최신 순·과거 순) → 줄을 누르면 변동 내역(되돌리기·폐기)
///   소분을 안 쓰는 상품은 표가 '입고 이력' 하나. 직원·사장님용 — 한국어만
/// 읽기: 품목 1 + 기록 최대 50(더 보기마다 +50). 변동 내역·전체 기록은 눌렀을 때만
const _navy = Color(0xFF1E2B3C);
const _red = Color(0xFFD64545);
const _orange = Color(0xFFE67E22);
const _blue = Color(0xFF2F6FDE);
const _head = TextStyle(fontSize: 13, color: Colors.black54, fontWeight: FontWeight.w600);

/// '2027-01-31' → 넓으면 그대로, 좁으면 '27.01.31'
String stockDay(String d, {bool short = false}) => d.length < 10 ? d : (short ? d.substring(2).replaceAll('-', '.') : d);

/// 유통기한 글자 색 — 지남·오늘·내일 빨강, 2~3일 주황
Color stockExpColor(String exp, DateTime now) {
  final d = expiryDaysLeft(exp, now);
  return d == null || d > 3 ? Colors.black87 : (d <= 1 ? _red : _orange);
}

void _toast(BuildContext context, String m) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(m)));

class StockDetail extends StatefulWidget {
  const StockDetail({super.key, required this.itemId, required this.admin, required this.by, required this.source, this.onBack, this.onEdit});
  final String itemId;
  final bool admin;
  final String by;
  final String source;
  final VoidCallback? onBack; // 목록으로 (따로 연 화면이면 null — 위 뒤로 가기 사용)
  final void Function(BuildContext context, StockItem item)? onEdit; // 상품 설정 (사장님·관리자 웹만)

  @override
  State<StockDetail> createState() => _StockDetailState();
}

class _StockDetailState extends State<StockDetail> {
  StreamSubscription<StockItem?>? _sub;
  StockItem? _item;
  bool _gone = false;
  int _limit = 50;
  late Stream<List<StockLotRecord>> _lots = StockLiveService.watchLots(widget.itemId, limit: _limit);
  bool _newest = true;

  @override
  void initState() {
    super.initState();
    _sub = StockService.watchItem(widget.itemId).listen((it) {
      if (!mounted) return;
      setState(() {
        _item = it;
        _gone = it == null;
      });
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _open(Widget dialog) async {
    final msg = await showDialog<String>(context: context, barrierDismissible: false, builder: (_) => dialog); // 저장 중에 바깥을 눌러 닫히지 않게
    if (msg != null && mounted) _toast(context, msg);
  }

  Future<void> _toggle(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      if (mounted) _toast(context, '바꾸지 못했어요: $e');
    }
  }

  Future<void> _csv(StockItem it) async {
    if (!fileDownloadSupported) return _toast(context, 'CSV 내려받기는 컴퓨터 브라우저(관리자 웹)에서 할 수 있어요.');
    try {
      final records = await StockLiveService.loadLots(it.id);
      final name = it.name.replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_');
      final ok = await downloadTextFile('재고이력_${StoreScope.isSet ? StoreScope.id : 'store'}_$name.csv', StockLiveService.lotsCsv(it, records));
      if (mounted) _toast(context, ok ? '내려받았어요.' : '내려받지 못했어요.');
    } catch (e) {
      if (mounted) _toast(context, '기록을 읽지 못했어요: $e');
    }
  }

  Widget _action(IconData icon, String label, Widget dialog, {bool primary = false}) {
    final style = primary
        ? FilledButton.styleFrom(backgroundColor: _navy, minimumSize: const Size(104, 48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)))
        : FilledButton.styleFrom(
            backgroundColor: Colors.white,
            foregroundColor: _navy,
            side: const BorderSide(color: kAdminBorder),
            minimumSize: const Size(104, 48),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)));
    return FilledButton.icon(
      onPressed: () => _open(dialog),
      style: style,
      icon: Icon(icon, size: 20),
      label: Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_gone) return const Center(child: Text('지워진 상품이에요.', style: TextStyle(color: Colors.black54)));
    final it = _item;
    if (it == null) return const Center(child: CircularProgressIndicator());
    StockAdjustDialog adjust(String mode) => StockAdjustDialog(item: it, source: widget.source, by: widget.by, mode: mode);
    return LayoutBuilder(builder: (context, box) {
      final narrow = box.maxWidth < 560;
      return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        Row(children: [
          if (widget.onBack != null)
            IconButton(tooltip: '목록으로', onPressed: widget.onBack, icon: const Icon(Icons.arrow_back)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(it.name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
              Text(
                [it.categoryLabel, if (!it.active) '숨김', if (it.memo.isNotEmpty) it.memo].join(' · '),
                style: const TextStyle(color: Colors.black54),
              ),
            ]),
          ),
          PopupMenuButton<String>(
            tooltip: '더 보기',
            icon: const Icon(Icons.more_vert),
            onSelected: (v) {
              switch (v) {
                case 'log':
                  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => StockHistoryPage(item: it)));
                case 'csv':
                  _csv(it);
                case 'split':
                  _open(_SplitDialog(item: it));
                case 'edit':
                  widget.onEdit?.call(context, it);
                case 'hide':
                  _toggle(() => StockService.saveItem(
                      id: it.id, name: it.name, category: it.category, unit: it.unit, minQty: it.minQty, active: !it.active, memo: it.memo));
                case 'alert':
                  _toggle(() => StockLiveService.setAlertOn(it.id, !it.alertOn));
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'log', child: Text('전체 입출고 기록')),
              if (fileDownloadSupported) const PopupMenuItem(value: 'csv', child: Text('이력 내려받기 (CSV)')),
              if (widget.onEdit != null) ...[
                const PopupMenuItem(value: 'edit', child: Text('상품 정보 고치기')),
                const PopupMenuItem(value: 'split', child: Text('소분 설정')),
                PopupMenuItem(value: 'alert', child: Text(it.alertOn ? '부족 알림 끄기' : '부족 알림 켜기')),
                PopupMenuItem(value: 'hide', child: Text(it.active ? '재고 앱에서 숨기기' : '재고 앱에 다시 보이기')),
              ],
            ],
          ),
        ]),
        const SizedBox(height: 12),
        _summary(it, narrow),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          _action(Icons.add_rounded, '입고', adjust('in'), primary: !it.split),
          if (it.split) _action(Icons.call_split_rounded, '소분', StockPortionDialog(item: it, by: widget.by, source: widget.source), primary: true),
          _action(Icons.remove_rounded, '사용', adjust('out')),
          _action(Icons.edit_outlined, '수량 맞추기', adjust('set')),
        ]),
        const SizedBox(height: 20),
        StreamBuilder<List<StockLotRecord>>(
          stream: _lots,
          builder: (context, snap) {
            if (snap.hasError) return Text('이력을 읽지 못했어요: ${snap.error}', style: const TextStyle(color: _red));
            final all = snap.data;
            if (all == null) return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Align(
                alignment: Alignment.centerLeft,
                child: ToolSegment<bool>(
                  compact: true,
                  value: _newest,
                  onChanged: (v) => setState(() => _newest = v),
                  options: const [(true, '최신 순', null), (false, '과거 순', null)],
                ),
              ),
              const SizedBox(height: 12),
              if (it.split) ...[
                _table(it, true, '소분 전 이력', '입고', [for (final r in all) if (r.pack) r], narrow),
                const SizedBox(height: 20),
                _table(it, false, '소분 이력', '소분', [for (final r in all) if (!r.pack) r], narrow),
              ] else
                _table(it, false, '입고 이력', '입고', [for (final r in all) if (!r.pack) r], narrow),
              if (all.length >= _limit)
                TextButton(
                  onPressed: () => setState(() {
                    _limit += 50;
                    _lots = StockLiveService.watchLots(widget.itemId, limit: _limit);
                  }),
                  child: const Text('지난 이력 더 보기'),
                ),
            ]);
          },
        ),
      ]);
    });
  }

  Widget _box(List<Widget> rows) => Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: kAdminBorder)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
      );

  // 지금 재고 — 상태 | 재고량 | 유통기한 (등록 안 한 값은 빈칸)
  Widget _summary(StockItem it, bool narrow) {
    final now = DateTime.now();
    String first(List<StockLot> l) => l.where((x) => x.exp.isNotEmpty).firstOrNull?.exp ?? '';
    Widget row(String label, num? qty, String unit, num? min, String exp) {
      final low = qty != null && min != null && qty < min;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(children: [
          Expanded(flex: 3, child: Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
          Expanded(
            flex: 4,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(qty == null ? '' : (qty <= 0 ? '품절' : '${stockNum(qty)}$unit'),
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: low || (qty != null && qty <= 0) ? _red : Colors.black87)),
              if (min != null) Text('기준 ${stockNum(min)}$unit${low ? ' — 부족' : ''}', style: TextStyle(fontSize: 12.5, color: low ? _red : Colors.black45)),
            ]),
          ),
          Expanded(
            flex: 4,
            child: exp.isEmpty
                ? const SizedBox.shrink()
                : Text('${stockDay(exp, short: narrow)}\n${Expiry.dayLabel(expiryDaysLeft(exp, now))}',
                    style: TextStyle(fontWeight: FontWeight.w700, color: stockExpColor(exp, now), height: 1.35)),
          ),
        ]),
      );
    }

    return _box([
      Container(
        color: const Color(0xFFF1F3F6),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        child: const Row(children: [
          Expanded(flex: 3, child: Text('상태', style: _head)),
          Expanded(flex: 4, child: Text('재고량', style: _head)),
          Expanded(flex: 4, child: Text('가장 빠른 유통기한', style: _head)),
        ]),
      ),
      if (it.split) ...[
        row('소분 전', it.packQty, it.packUnit, it.packMin, first(it.packs)),
        const Divider(height: 1, color: kAdminBorder),
        row('소분', it.qty, it.unit, it.minQty, first(it.lots)),
      ] else
        row('재고', it.qty, it.unit, it.minQty, first(it.lots)),
    ]);
  }

  // 이력 표 — 구분 | 입고량(소분량) | 남은 양 | 유통기한 | 날짜 | 품절 여부
  Widget _table(StockItem it, bool pack, String title, String kind, List<StockLotRecord> records, bool narrow) {
    final now = DateTime.now();
    final unit = pack ? it.packUnit : it.unit;
    final unknown = pack ? it.unknownPack : it.unknownQty;
    var rows = StockLotRow.build(records, pack ? it.packs : it.lots);
    if (!_newest) rows = rows.reversed.toList();
    Widget cells(List<Widget> c) => Row(children: [
          if (!narrow) SizedBox(width: 44, child: c[0]),
          Expanded(flex: 3, child: c[1]),
          Expanded(flex: 3, child: c[2]),
          Expanded(flex: 4, child: c[3]),
          Expanded(flex: 4, child: c[4]),
          Expanded(flex: 3, child: c[5]),
        ]);
    final fs = narrow ? 13.0 : 15.0;
    Text t(String s, {Color? color, FontWeight? weight}) =>
        Text(s, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: fs, color: color, fontWeight: weight));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: _navy)),
      const SizedBox(height: 8),
      _box([
        Container(
          color: const Color(0xFFF1F3F6),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: cells([
            const Text('구분', style: _head),
            Text('$kind량', style: _head),
            const Text('남은 양', style: _head),
            const Text('유통기한', style: _head),
            Text('$kind 날짜', style: _head, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(narrow ? '품절' : '품절 여부', style: _head),
          ]),
        ),
        if (unknown > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
            child: Row(children: [
              Expanded(
                child: Text('이력 없이 있던 재고 ${stockNum(unknown)}$unit', style: const TextStyle(color: Colors.black54)),
              ),
              TextButton(
                onPressed: () => _open(StockLotLabelDialog(item: it, pack: pack, by: widget.by, source: widget.source)),
                child: const Text('유통기한 넣기'),
              ),
            ]),
          ),
        if (rows.isEmpty && unknown <= 0)
          const Padding(padding: EdgeInsets.all(20), child: Text('아직 이력이 없어요.', textAlign: TextAlign.center, style: TextStyle(color: Colors.black38))),
        for (final (i, r) in rows.indexed)
          Material(
            color: r.soldOut ? const Color(0xFFFAFBFC) : Colors.white,
            child: InkWell(
              onTap: () => _open(_LotDialog(item: it, pack: pack, row: r, title: '$title ${i + 1}번', by: widget.by, source: widget.source)),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFFEDEFF2)))),
                child: () {
                  final dim = r.soldOut ? Colors.black38 : null;
                  final days = expiryDaysLeft(r.exp, now);
                  final overdue = !r.soldOut && days != null && days < 0;
                  return cells([
                    t('${i + 1}', color: Colors.black45),
                    t(r.qty0 == null ? '' : '${stockNum(r.qty0)}$unit', color: dim),
                    t(r.soldOut ? '0' : '${stockNum(r.left)}$unit', color: dim, weight: FontWeight.w700),
                    t(stockDay(r.exp, short: narrow), color: dim ?? stockExpColor(r.exp, now)),
                    t(stockDay(r.on, short: narrow), color: dim),
                    t(r.soldOut ? '품절' : (overdue ? '기한 지남' : '미품절'), color: dim ?? (overdue ? _red : null), weight: overdue ? FontWeight.w700 : null),
                  ]);
                }(),
              ),
            ),
          ),
      ]),
    ]);
  }
}

/// 변동 내역 — 입고·소분 한 건이 언제 얼마나 바뀌었는지 + 되돌리기·폐기
class _LotDialog extends StatefulWidget {
  const _LotDialog({required this.item, required this.pack, required this.row, required this.title, required this.by, required this.source});
  final StockItem item;
  final bool pack;
  final StockLotRow row;
  final String title;
  final String by;
  final String source;

  @override
  State<_LotDialog> createState() => _LotDialogState();
}

class _LotDialogState extends State<_LotDialog> {
  late final Future<List<StockHistory>> _list = StockLiveService.lotHistory(widget.item.id, widget.row.id);
  bool _busy = false;
  String? _error;

  String get _unit => widget.pack ? widget.item.packUnit : widget.item.unit;

  Future<void> _run(Future<void> Function() f, String done) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await f();
      if (mounted) Navigator.pop(context, done);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
    }
  }

  Future<bool> _ask(String title, String body, String button) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('닫기')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(button, style: const TextStyle(color: _red, fontWeight: FontWeight.bold))),
          ],
        ),
      ) ==
      true;

  Future<void> _revert(StockHistory h) async {
    final ok = await _ask(
      '되돌릴까요?',
      h.reason == 'portion'
          ? '이 소분을 없던 일로 해요. 소분 전 재고 1${widget.item.packUnit}이 다시 생기고 소분한 개수는 빠져요.'
          : '${StockReason.name(h.reason)} ${h.isIn ? '+' : ''}${stockNum(h.delta)}$_unit 기록을 없던 일로 하고 재고를 그만큼 되돌려요.',
      '되돌리기',
    );
    if (!ok || !mounted) return;
    await _run(() => StockLiveService.revert(widget.item.id, h.id, by: widget.by, source: widget.source), '되돌렸어요.');
  }

  Future<void> _waste() async {
    final r = widget.row;
    final ok = await _ask(
      '폐기 처리할까요?',
      '${widget.item.name}${r.exp.isEmpty ? '' : ' — 유통기한 ${r.exp}'}, ${stockNum(r.left)}$_unit\n이 수량이 재고에서 빠지고 폐기로 기록돼요.',
      '폐기 처리',
    );
    if (!ok || !mounted) return;
    await _run(
      () => StockLiveService.changeLot(widget.item.id, action: 'waste', lotId: r.id, expires: r.exp, qty: r.left, pack: widget.pack, by: widget.by, source: widget.source),
      '${widget.item.name} ${stockNum(r.left)}$_unit 폐기 처리했어요.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    Widget cell(String s, {int flex = 3, TextStyle? style}) =>
        Expanded(flex: flex, child: Text(s, maxLines: 1, overflow: TextOverflow.ellipsis, style: style ?? const TextStyle(fontSize: 14)));
    return ToolDialogShell(
      icon: Icons.history_rounded,
      title: widget.title,
      subtitle: [
        widget.item.name,
        if (r.exp.isNotEmpty) '유통기한 ${r.exp}',
        r.soldOut ? '품절' : '남은 양 ${stockNum(r.left)}$_unit',
      ].join(' · '),
      width: 560,
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      leftActions: [if (!r.soldOut) ToolDialogButton(label: '폐기 처리', onPressed: _busy ? null : _waste)],
      actions: [ToolDialogButton(label: '닫기', primary: true, onPressed: _busy ? null : () => Navigator.pop(context))],
      children: [
        FutureBuilder<List<StockHistory>>(
          future: _list,
          builder: (context, snap) {
            if (snap.hasError) return Text('내역을 읽지 못했어요: ${snap.error}', style: const TextStyle(color: _red));
            final list = snap.data;
            if (list == null) return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
            if (list.isEmpty) return const Text('변동 내역이 남기 전에 들어온 재고예요. 앞으로 바뀌는 것부터 여기에 나와요.', style: TextStyle(color: Colors.black54));
            final narrow = MediaQuery.sizeOf(context).width < 520;
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (!narrow) Row(children: [
                cell('날짜', style: _head),
                cell('변동', flex: 4, style: _head),
                cell('수량', flex: 2, style: _head),
                cell('남은 개수', style: _head),
                cell('상태', flex: 2, style: _head),
                const SizedBox(width: 40),
              ]),
              if (!narrow) const Divider(height: 14),
              for (final h in list)
                () {
                  final (d, left) = h.lots[r.id] ?? (h.delta, h.after);
                  final what = '${StockReason.name(h.reason)}${h.undone ? ' (되돌림)' : ''}${h.by.isEmpty ? '' : ' · ${h.by}'}';
                  final amount = '${d > 0 ? '+' : ''}${stockNum(d)}';
                  final amountStyle = TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: d > 0 ? _red : _blue);
                  final undo = SizedBox(
                    width: 40,
                    child: h.revertable
                        ? IconButton(tooltip: '되돌리기', onPressed: _busy ? null : () => _revert(h), icon: const Icon(Icons.undo_rounded, size: 20))
                        : null,
                  );
                  if (narrow) {
                    return Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFEDEFF2)))),
                      child: Row(children: [
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(what, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                            Text(h.at == null ? '' : stockTime(h.at), style: const TextStyle(fontSize: 12.5, color: Colors.black54)),
                          ]),
                        ),
                        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                          Text(amount, style: amountStyle),
                          Text(left <= 0 ? '남은 0 · 품절' : '남은 ${stockNum(left)}', style: const TextStyle(fontSize: 12.5, color: Colors.black54)),
                        ]),
                        undo,
                      ]),
                    );
                  }
                  return SizedBox(
                    height: 44,
                    child: Row(children: [
                      cell(h.at == null ? '' : stockTime(h.at)),
                      cell(what, flex: 4),
                      cell(amount, flex: 2, style: amountStyle),
                      cell(stockNum(left)),
                      cell(left <= 0 ? '품절' : '미품절', flex: 2),
                      undo,
                    ]),
                  );
                }(),
            ]);
          },
        ),
        if (_error != null) ToolNotice(kind: ToolNoticeKind.danger, text: _error!),
      ],
    );
  }
}

/// 소분 — 소분한 개수 + 소분 유통기한 → 소분 전 1개가 줄고 소분이 늘어남
class StockPortionDialog extends StatefulWidget {
  const StockPortionDialog({super.key, required this.item, required this.by, required this.source});
  final StockItem item;
  final String by;
  final String source;

  @override
  State<StockPortionDialog> createState() => _StockPortionDialogState();
}

class _StockPortionDialogState extends State<StockPortionDialog> {
  final _count = TextEditingController();
  late String _exp = _defaultExp();
  // 창 하나 = 소분 한 번: 인터넷이 느려 두 번 보내도 서버가 한 번만 넣음
  final String _key = 'app-${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(1 << 30)}';
  bool _busy = false;
  String? _error;

  StockItem get it => widget.item;

  /// 이번에 뜯을 봉지의 유통기한 (이력 없는 재고부터 쓰므로 모르면 '')
  String get _source => it.nextPackExp(_today);
  static String get _today => dateKey(kst(DateTime.now()));

  String _defaultExp() {
    final n = it.portionDays;
    if (n == null) return '';
    final day = dateKey(kst(DateTime.now()).add(Duration(days: n)));
    return _source.compareTo(_today) >= 0 && day.compareTo(_source) > 0 ? _source : day;
  }

  @override
  void dispose() {
    _count.dispose();
    super.dispose();
  }

  Future<void> _save({bool force = false}) async {
    final n = num.tryParse(_count.text.trim());
    if (n == null || n <= 0) return setState(() => _error = '소분한 개수를 적어 주세요.');
    if (_exp.isEmpty) return setState(() => _error = '소분 유통기한을 골라 주세요.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final already = await StockLiveService.portion(it.id, count: n, expires: _exp, key: _key, force: force, by: widget.by, source: widget.source);
      if (mounted) {
        Navigator.pop(context, already ? '앞서 누른 소분이 이미 들어가 있었어요. 소분 이력에서 개수를 확인해 주세요.' : '${it.name} ${stockNum(n)}${it.unit} 소분했어요.');
      }
    } on StockLiveException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      if (e.code != 'NO_PACK') return setState(() => _error = e.message);
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('소분 전 재고가 없어요', style: TextStyle(fontWeight: FontWeight.bold)),
          content: const Text('입고를 아직 안 넣었다면 먼저 [입고]를 넣어 주세요.\n그냥 소분한 개수만 더할 수도 있어요.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('닫기')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('소분만 등록')),
          ],
        ),
      );
      if (ok == true && mounted) await _save(force: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final n = num.tryParse(_count.text.trim());
    final have = it.packQty ?? 0;
    return PopScope(canPop: !_busy, child: ToolDialogShell(
      icon: Icons.call_split_rounded,
      title: '${it.name} 소분',
      subtitle: '봉지 하나를 뜯어 소분할 때마다 한 번씩 넣어 주세요.',
      width: 460,
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      actions: [
        ToolDialogButton(label: '닫기', onPressed: _busy ? null : () => Navigator.pop(context)),
        ToolDialogButton(primary: true, label: _busy ? '저장하는 중…' : '소분', onPressed: _busy ? null : _save),
      ],
      children: [
        ToolFieldLabel('소분한 개수 (${it.unit})'),
        TextField(
          controller: _count,
          enabled: !_busy,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
          onChanged: (_) => setState(() {}),
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          decoration: toolInput(hint: '예: 10', suffix: it.unit),
        ),
        const SizedBox(height: 14),
        const ToolFieldLabel('소분 유통기한'),
        ExpiryDayButton(value: _exp, clearable: false, onChanged: _busy ? null : (v) => setState(() => _exp = v)),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: const Color(0xFFF1F4F8), borderRadius: BorderRadius.circular(12)),
          child: Text(
            '소분 전  ${stockNum(have)} → ${stockNum(have >= 1 ? have - 1 : have)}${it.packUnit}${_source.isEmpty ? '' : '  (유통기한 $_source 것)'}\n'
            '소분  ${stockNum(it.qty ?? 0)} → ${stockNum((it.qty ?? 0) + (n ?? 0))}${it.unit}',
            style: const TextStyle(fontWeight: FontWeight.w700, height: 1.6, color: _navy),
          ),
        ),
        if (_error != null) ToolNotice(kind: ToolNoticeKind.danger, text: _error!),
      ],
    ));
  }
}

/// 소분 설정 (사장님·관리자 웹) — 켜기·끄기, 단위, 기준 개수, 소분 후 며칠
class _SplitDialog extends StatefulWidget {
  const _SplitDialog({required this.item});
  final StockItem item;

  @override
  State<_SplitDialog> createState() => _SplitDialogState();
}

class _SplitDialogState extends State<_SplitDialog> {
  StockItem get it => widget.item;
  late bool _on = it.split;
  late final _unit = TextEditingController(text: it.split ? it.unit : '개');
  late final _packUnit = TextEditingController(text: it.split ? it.packUnit : it.unit);
  late final _min = TextEditingController(text: it.split ? _s(it.minQty) : '');
  late final _packMin = TextEditingController(text: _s(it.split ? it.packMin : it.minQty));
  late final _days = TextEditingController(text: _s(it.portionDays));
  bool _busy = false;
  String? _error;

  static String _s(num? v) => v == null ? '' : stockNum(v).replaceAll(',', '');

  @override
  void dispose() {
    for (final c in [_unit, _packUnit, _min, _packMin, _days]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final min = parseStockInput(_min.text), packMin = parseStockInput(_packMin.text);
    final days = _days.text.trim().isEmpty ? null : int.tryParse(_days.text.trim());
    if (_on && (!min.ok || !packMin.ok)) return setState(() => _error = '기준 개수는 0 이상 숫자로 적어 주세요.');
    if (_on && _days.text.trim().isNotEmpty && (days == null || days < 0 || days > 3650)) return setState(() => _error = '며칠인지 숫자로 적어 주세요.');
    if (_on && (_unit.text.trim().length > 10 || _packUnit.text.trim().length > 10)) return setState(() => _error = '단위는 10자까지예요.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_on != it.split) await StockLiveService.setSplit(it.id, _on, unit: _unit.text);
      if (_on) {
        await StockService.saveSplit(it.id, unit: _unit.text, packUnit: _packUnit.text, minQty: min.value, packMin: packMin.value, portionDays: days);
      }
      if (mounted) Navigator.pop(context, _on ? '소분 설정을 저장했어요.' : '소분 사용을 껐어요.');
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
    const number = TextInputType.numberWithOptions(decimal: true);
    Widget field(String label, TextEditingController c, {String? hint, TextInputType? type}) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SizedBox(height: 14),
          ToolFieldLabel(label),
          TextField(controller: c, enabled: !_busy, keyboardType: type, decoration: toolInput(hint: hint)),
        ]);
    return ToolDialogShell(
      icon: Icons.call_split_rounded,
      title: '${it.name} 소분 설정',
      width: 480,
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      actions: [
        ToolDialogButton(label: '닫기', onPressed: _busy ? null : () => Navigator.pop(context)),
        ToolDialogButton(primary: true, label: _busy ? '저장하는 중…' : '저장', onPressed: _busy ? null : _save),
      ],
      children: [
        ToolCheckTile(
          value: _on,
          title: '소분해서 쓰는 상품',
          subtitle: '소분 전 재고와 소분 재고를 따로 세고, 주문은 소분에서 빠져요.',
          onChanged: _busy ? null : (v) => setState(() => _on = v),
        ),
        if (_on && !it.split)
          ToolNotice(
            kind: ToolNoticeKind.warn,
            text: '켜면 지금 수량 ${stockNum(it.qty ?? 0)}${it.unit}가 모두 소분 전 재고로 옮겨 가고 소분은 0부터 시작해요.\n'
                '패드와 휴대폰 앱을 모두 새 버전으로 바꾼 뒤, 영업이 끝나고 켜 주세요.\n'
                '진행 중인 재고 조사가 있으면 먼저 끝내 주세요 (켜기 전에 센 봉지 수가 소분 개수로 들어가요).\n'
                "이 상품의 '소분' 품목이 따로 있다면 아직 켜지 마세요 — 두 품목을 합치는 기능을 따로 준비하고 있어요.",
          ),
        if (!_on && it.split) const ToolNotice(kind: ToolNoticeKind.warn, text: '소분 전과 소분 중 한쪽만 남아 있을 때 끌 수 있어요.'),
        if (_on) ...[
          field('소분 전 단위', _packUnit, hint: '예: 봉'),
          field('소분 단위', _unit, hint: '예: 개, g'),
          field('소분 전 기준 — 이보다 적으면 발주 알림 (선택)', _packMin, hint: '예: 2', type: number),
          field('소분 기준 — 이보다 적으면 소분 알림 (선택)', _min, hint: '예: 5', type: number),
          field('소분 후 며칠까지 써요? (선택 — 소분할 때 유통기한이 자동으로 채워져요)', _days, hint: '예: 3', type: TextInputType.number),
        ],
        if (_error != null) ToolNotice(kind: ToolNoticeKind.danger, text: _error!),
      ],
    );
  }
}

/// 전체 입출고 기록 (239차 표) — 기간·입출고·사유 거르기
class StockHistoryPage extends StatefulWidget {
  const StockHistoryPage({super.key, required this.item});
  final StockItem item;

  @override
  State<StockHistoryPage> createState() => _StockHistoryPageState();
}

class _StockHistoryPageState extends State<StockHistoryPage> {
  late final Stream<List<StockHistory>> _history = StockLiveService.watchHistory(widget.item.id, limit: 200);
  String _days = '30'; // 7 · 30 · all
  String _io = ''; // '' · in · out
  String _reason = '';

  Widget _drop(String value, Map<String, String> items, ValueChanged<String> onChanged) => Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: kAdminBorder)),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            value: value,
            borderRadius: BorderRadius.circular(12),
            items: [for (final e in items.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => onChanged(v ?? ''),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: kAdminPageBg,
        appBar: AppBar(title: Text('${widget.item.name} 입출고 기록', style: const TextStyle(fontWeight: FontWeight.bold))),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                ToolSegment<String>(
                  compact: true,
                  value: _days,
                  onChanged: (v) => setState(() => _days = v),
                  options: const [('7', '7일', null), ('30', '30일', null), ('all', '전체', null)],
                ),
                _drop(_io, const {'': '입출고 전체', 'in': '늘어난 것', 'out': '줄어든 것'}, (v) => setState(() => _io = v)),
                _drop(_reason, {'': '사유 전체', ...StockReason.names}, (v) => setState(() => _reason = v)),
              ]),
              const SizedBox(height: 10),
              Expanded(child: _table()),
            ]),
          ),
        ),
      );

  Widget _table() => StreamBuilder<List<StockHistory>>(
        stream: _history,
        builder: (context, snap) {
          if (snap.hasError) return Text('기록을 읽지 못했어요: ${snap.error}', style: const TextStyle(color: _red));
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final now = DateTime.now();
          final since = _days == 'all' ? null : now.subtract(Duration(days: int.parse(_days)));
          final rows = snap.data!.where((h) {
            if (since != null && h.at != null && h.at!.isBefore(since)) return false;
            if (_io == 'in' && !h.isIn) return false;
            if (_io == 'out' && h.isIn) return false;
            return _reason.isEmpty || h.reason == _reason;
          }).toList();
          Widget cell(String s, {int flex = 2, TextStyle? style, TextAlign align = TextAlign.start}) =>
              Expanded(flex: flex, child: Text(s, textAlign: align, style: style, maxLines: 1, overflow: TextOverflow.ellipsis));
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(color: const Color(0xFFE9ECF1), borderRadius: BorderRadius.circular(8)),
              child: Row(children: [
                cell('시간', flex: 3, style: _head),
                cell('사유', flex: 4, style: _head),
                cell('수량', style: _head, align: TextAlign.end),
                cell('남은 재고', style: _head, align: TextAlign.end),
                cell('한 사람', flex: 3, style: _head, align: TextAlign.end),
              ]),
            ),
            Expanded(
              child: rows.isEmpty
                  ? const Center(child: Text('기록이 없어요.', style: TextStyle(color: Colors.black38)))
                  : ListView.builder(
                      itemCount: rows.length,
                      itemBuilder: (context, i) {
                        final h = rows[i];
                        return Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFE3E6EA)))),
                          child: Row(children: [
                            cell(stockTime(h.at), flex: 3),
                            cell(
                              '${widget.item.split && h.pack ? '[소분 전] ' : ''}${StockReason.name(h.reason)}${h.undone ? ' (되돌림)' : ''}${h.note.isEmpty ? '' : ' · ${h.note}'}',
                              flex: 4,
                            ),
                            cell('${h.isIn ? '+' : ''}${stockNum(h.delta)}',
                                style: TextStyle(color: h.isIn ? _red : _blue, fontWeight: FontWeight.bold), align: TextAlign.end),
                            cell(stockNum(h.after), align: TextAlign.end),
                            cell(h.by, flex: 3, style: const TextStyle(color: Colors.black54), align: TextAlign.end),
                          ]),
                        );
                      },
                    ),
            ),
          ]);
        },
      );
}

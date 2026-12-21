import 'package:flutter/material.dart';

import 'package:boardpad/services/hangul_search.dart';
import 'package:boardpad/services/store_features.dart';
import 'package:boardpad/services/stock_live_service.dart';
import 'package:boardpad/services/stock_service.dart';
import 'package:boardpad/services/task_service.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/period_logs.dart';
import 'package:boardpad/widgets/stock_order_undo.dart';
import 'package:boardpad/widgets/stock_pad.dart';

/// 259차: 사장님 재고 앱(master로 로그인)에만 보이는 것
///   홈 요약 3칸(부족 품목 · 받은 신고 · 유통기한 임박) + 사장님 메뉴(품목 관리 · 입출고 기록 · 업무 현황 · 유통기한)
///   직원 앱의 [재고 부족 신고] 대신 [받은 신고] — 직원이 보낸 신고를 보고 [처리함]
///   데이터는 관리자 웹과 같음(stock_items · stockReports · stockLogs · taskShifts/taskLogs · expiries) — 사장님 토큰은 admin이라 규칙 그대로
///   읽기: 신고 최근 50 · 유통기한 보관 중만 구독(사장님 기기 하나뿐), 기록·업무는 화면을 열 때만
const _red = Color(0xFFD64545);
const _orange = Color(0xFFE67E22);
const _green = Color(0xFF2E9D5B);
const _units = ['개', '박스', '병', '캔', '봉', '팩', 'kg', 'L'];

/// 유통기한이 이만큼 남았으면 '임박' (오늘 0 · 지난 것 포함)
const _soonDays = 2;

String _hm(DateTime? t) => t == null ? '' : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

PageRoute<void> _page(Widget w) => MaterialPageRoute<void>(builder: (_) => w);

// ───────────────────────── 홈: 요약 + 사장님 메뉴 ─────────────────────────

class OwnerDashboard extends StatefulWidget {
  const OwnerDashboard({super.key, required this.items, required this.features});

  /// 재고 앱 홈이 이미 구독 중인 품목(보이는 것만) — 부족 수를 셀 때 같이 씀(읽기 늘지 않음)
  final List<StockItem> items;
  final StoreFeatures features;

  @override
  State<OwnerDashboard> createState() => _OwnerDashboardState();
}

class _OwnerDashboardState extends State<OwnerDashboard> {
  late final Stream<List<StockReport>> _reports = StockLiveService.watchReports(limit: 50);
  late final Stream<List<Expiry>> _expiries = StockLiveService.watchActiveExpiries();

  @override
  Widget build(BuildContext context) {
    final low = widget.items.where((e) => e.low).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          child: _stat(
            icon: Icons.trending_down_rounded,
            label: '부족 품목',
            value: '$low',
            color: low > 0 ? _red : _green,
            onTap: () => Navigator.of(context).push(_page(const OwnerItemsScreen(lowOnly: true))),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: StreamBuilder<List<StockReport>>(
            stream: _reports,
            builder: (context, snap) {
              final open = (snap.data ?? const <StockReport>[]).where((r) => r.open).length;
              return _stat(
                icon: Icons.report_outlined,
                label: '받은 신고',
                value: snap.hasData ? '$open' : '-',
                color: open > 0 ? _orange : _green,
                onTap: () => Navigator.of(context).push(_page(const OwnerReportsScreen())),
              );
            },
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: StreamBuilder<List<Expiry>>(
            stream: _expiries,
            builder: (context, snap) {
              final now = DateTime.now();
              final soon = (snap.data ?? const <Expiry>[]).where((e) => (e.daysLeft(now) ?? 99) <= _soonDays).length;
              return _stat(
                icon: Icons.event_busy_outlined,
                label: '유통기한 임박',
                value: snap.hasData ? '$soon' : '-',
                color: soon > 0 ? _red : _green,
                onTap: () => Navigator.of(context).push(_page(const OwnerExpiryScreen())),
              );
            },
          ),
        ),
      ]),
      const SizedBox(height: 16),
      _menu(Icons.inventory_2_outlined, '품목 관리', '품목 추가·고치기 · 적정 재고 · 부족 알림',
          () => Navigator.of(context).push(_page(const OwnerItemsScreen()))),
      _menu(Icons.history_rounded, '입출고 기록', '누가 언제 무엇을 바꿨는지 · 직원별로 보기',
          () => Navigator.of(context).push(_page(const OwnerLogsScreen()))),
      if (widget.features.tasksOn)
        _menu(Icons.checklist_rounded, '업무 현황', '오늘 타임별 할 일 · 누가 했는지',
            () => Navigator.of(context).push(_page(const OwnerTasksScreen()))),
      const SizedBox(height: 4),
    ]);
  }

  Widget _stat({required IconData icon, required String label, required String value, required Color color, required VoidCallback onTap}) =>
      Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
            child: Column(children: [
              Icon(icon, color: color, size: 24),
              const SizedBox(height: 4),
              Text(value, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: color)),
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: Colors.black54)),
            ]),
          ),
        ),
      );

  Widget _menu(IconData icon, String title, String sub, VoidCallback onTap) => Card(
        elevation: 0,
        margin: const EdgeInsets.only(bottom: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          leading: Icon(icon, color: kAdminAccent, size: 28),
          title: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          subtitle: Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.chevron_right),
          onTap: onTap,
        ),
      );
}

// ───────────────────────── 받은 신고 ─────────────────────────

class OwnerReportsScreen extends StatefulWidget {
  const OwnerReportsScreen({super.key});

  @override
  State<OwnerReportsScreen> createState() => _OwnerReportsScreenState();
}

class _OwnerReportsScreenState extends State<OwnerReportsScreen> {
  late final Stream<List<StockReport>> _reports = StockLiveService.watchReports(limit: 50);

  Future<void> _resolve(StockReport r) async {
    try {
      await StockLiveService.resolveReport(r.id);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('바꾸지 못했어요: $e')));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('받은 신고', style: TextStyle(fontWeight: FontWeight.bold))),
        body: StreamBuilder<List<StockReport>>(
          stream: _reports,
          builder: (context, snap) {
            if (snap.hasError) return Center(child: Text('읽지 못했어요: ${snap.error}', style: const TextStyle(color: _red)));
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final list = [...snap.data!]..sort((a, b) => a.open == b.open ? 0 : (a.open ? -1 : 1));
            if (list.isEmpty) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('아직 신고가 없어요.\n직원이 재고 앱·매장 패드에서 [재고 부족 신고]를 누르면 여기에 모여요.',
                      textAlign: TextAlign.center, style: TextStyle(color: Colors.black45)),
                ),
              );
            }
            return ListView.separated(
              padding: const EdgeInsets.all(12),
              itemCount: list.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, i) {
                final r = list[i];
                return Card(
                  elevation: 0,
                  color: r.open ? const Color(0xFFFFF4E8) : Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  child: ListTile(
                    leading: Icon(r.open ? Icons.report_outlined : Icons.check_circle_outline, color: r.open ? _orange : Colors.black26),
                    title: Text(r.what,
                        style: TextStyle(fontWeight: FontWeight.w600, color: r.open ? Colors.black87 : Colors.black38)),
                    subtitle: Text([stockTime(r.at), r.by, if (r.from == 'pad') '매장 패드'].where((e) => e.isNotEmpty).join(' · ')),
                    trailing: r.open
                        ? FilledButton(
                            onPressed: () => _resolve(r),
                            style: FilledButton.styleFrom(backgroundColor: kAdminAccent),
                            child: const Text('처리함'),
                          )
                        : const Text('처리함', style: TextStyle(color: Colors.black38)),
                  ),
                );
              },
            );
          },
        ),
      );
}

// ───────────────────────── 품목 관리 (부족 품목) ─────────────────────────

class OwnerItemsScreen extends StatefulWidget {
  const OwnerItemsScreen({super.key, this.lowOnly = false});

  /// true = 적정 재고보다 적은 품목만 (홈 '부족 품목')
  final bool lowOnly;

  @override
  State<OwnerItemsScreen> createState() => _OwnerItemsScreenState();
}

class _OwnerItemsScreenState extends State<OwnerItemsScreen> {
  late final Stream<List<StockItem>> _items = StockService.watchItems();
  late bool _lowOnly = widget.lowOnly;
  final _search = TextEditingController();
  List<StockItem> _all = const [];

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(_lowOnly ? '부족 품목' : '품목 관리', style: const TextStyle(fontWeight: FontWeight.bold))),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => showOwnerItemForm(context, null, _all),
          backgroundColor: kAdminAccent,
          foregroundColor: Colors.white,
          icon: const Icon(Icons.add),
          label: const Text('품목 추가', style: TextStyle(fontWeight: FontWeight.bold)),
        ),
        body: StreamBuilder<List<StockItem>>(
          stream: _items,
          builder: (context, snap) {
            if (snap.hasError) return Center(child: Text('읽지 못했어요: ${snap.error}', style: const TextStyle(color: _red)));
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            _all = snap.data!;
            final q = _search.text.trim().toLowerCase();
            final list = _all.where((e) {
              if (_lowOnly && !(e.active && e.low)) return false;
              if (q.isNotEmpty && !hangulMatch(e.name, q) && !hangulMatch(e.category, q)) return false;
              return true;
            }).toList();
            final groups = groupStockItems(list);
            return Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: '품목 이름 검색 (초성도 돼요)',
                        isDense: true,
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilterChip(
                    label: const Text('부족만'),
                    selected: _lowOnly,
                    onSelected: (v) => setState(() => _lowOnly = v),
                    selectedColor: const Color(0xFFFBE3E3),
                    checkmarkColor: _red,
                  ),
                ]),
              ),
              Expanded(
                child: list.isEmpty
                    ? Center(
                        child: Text(
                          _lowOnly ? '부족한 품목이 없어요.' : (_all.isEmpty ? '아직 품목이 없어요. 아래 [품목 추가]로 만들어 주세요.' : '찾는 품목이 없어요.'),
                          style: const TextStyle(color: Colors.black45),
                        ),
                      )
                    : ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 90), children: [
                        for (final g in groups) ...[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(6, 12, 6, 6),
                            child: Text(g.key, style: const TextStyle(fontWeight: FontWeight.bold, color: kAdminAccent, fontSize: 15)),
                          ),
                          for (final it in g.value) _itemTile(it),
                        ],
                      ]),
              ),
            ]);
          },
        ),
      );

  Widget _itemTile(StockItem it) {
    final sub = [
      if (it.minQty != null) '적정 ${stockNum(it.minQty)}${it.unit}',
      if (it.alertOn) '부족 알림 켬',
      if (!it.active) '숨김',
    ].join(' · ');
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 6),
      color: it.active ? Colors.white : const Color(0xFFF1F3F5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ListTile(
        title: Text(it.name,
            style: TextStyle(fontWeight: FontWeight.w600, color: it.active ? Colors.black87 : Colors.black38)),
        subtitle: sub.isEmpty ? null : Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          Text('${stockNum(it.qty)}${it.qty == null ? '' : it.unit}',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: it.low ? _red : kAdminAccent)),
          const SizedBox(width: 4),
          const Icon(Icons.chevron_right, color: Colors.black26),
        ]),
        onTap: () => showOwnerItemForm(context, it, _all),
      ),
    );
  }
}

/// 품목 추가(it == null)·고치기 — 이름·위치·단위·적정 재고·부족 알림·메모·앱에 보이기 (+ 고칠 때 지우기)
Future<void> showOwnerItemForm(BuildContext context, StockItem? it, List<StockItem> all) =>
    Navigator.of(context).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => _OwnerItemForm(item: it, all: all)));

class _OwnerItemForm extends StatefulWidget {
  const _OwnerItemForm({required this.item, required this.all});
  final StockItem? item;
  final List<StockItem> all;

  @override
  State<_OwnerItemForm> createState() => _OwnerItemFormState();
}

class _OwnerItemFormState extends State<_OwnerItemForm> {
  StockItem? get it => widget.item;
  late final _name = TextEditingController(text: it?.name ?? '');
  late final _category = TextEditingController(text: it?.category ?? '');
  late final _unit = TextEditingController(text: it?.unit ?? '개');
  late final _min = TextEditingController(text: it?.minQty == null ? '' : stockNum(it!.minQty).replaceAll(',', ''));
  late final _memo = TextEditingController(text: it?.memo ?? '');
  late bool _active = it?.active ?? true;
  late bool _alert = it?.alertOn ?? false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _category, _unit, _min, _memo]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final n = _name.text.trim();
    final m = parseStockInput(_min.text);
    String? e;
    if (n.isEmpty) {
      e = '이름을 써 주세요.';
    } else if (n.length > 60) {
      e = '이름은 60자까지예요.';
    } else if (!m.ok) {
      e = '적정 재고는 0 이상 숫자로 써 주세요. (소수점 둘째 자리까지)';
    } else if (_unit.text.trim().length > 10) {
      e = '단위는 10자까지예요.';
    } else if (widget.all.any((x) => x.id != it?.id && x.name.trim() == n)) {
      e = '같은 이름의 품목이 이미 있어요.';
    }
    if (e != null) {
      setState(() => _error = e);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await StockService.saveItem(
        id: it?.id,
        name: n,
        category: _category.text,
        unit: _unit.text,
        minQty: m.value,
        active: _active,
        memo: _memo.text,
        alertOn: _alert,
      );
      if (mounted) Navigator.pop(context);
    } catch (err) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '저장하지 못했어요: $err';
        });
      }
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text("'${it!.name}' 지우기", style: const TextStyle(fontWeight: FontWeight.bold)),
        content: const Text('품목이 목록에서 사라지고 되돌릴 수 없어요. (입출고 기록 화면의 지난 기록은 남아요)\n잠깐 빼 두려면 지우지 말고 [재고 앱에 보이기]를 꺼 주세요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('지우기'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await StockService.deleteItem(it!.id);
      if (mounted) Navigator.pop(context);
    } catch (err) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '지우지 못했어요: $err';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final categories = {for (final e in widget.all) if (e.category.isNotEmpty) e.category}.toList()..sort();
    InputDecoration deco(String label, {String? hint, String? helper}) =>
        InputDecoration(labelText: label, hintText: hint, helperText: helper, helperMaxLines: 2, border: const OutlineInputBorder());
    return Scaffold(
      appBar: AppBar(
        title: Text(it == null ? '품목 추가' : '품목 고치기', style: const TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          if (it != null)
            IconButton(tooltip: '지우기', onPressed: _busy ? null : _delete, icon: const Icon(Icons.delete_outline)),
        ],
      ),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          TextField(controller: _name, readOnly: _busy, decoration: deco('이름 *', hint: '예: 콜라 355ml')),
          const SizedBox(height: 14),
          TextField(controller: _category, readOnly: _busy, decoration: deco('위치·종류 (선택)', hint: '예: 냉장고/창고')),
          if (categories.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final c in categories)
                ActionChip(label: Text(c), onPressed: _busy ? null : () => setState(() => _category.text = c)),
            ]),
          ],
          const SizedBox(height: 14),
          TextField(controller: _unit, readOnly: _busy, decoration: deco('단위')),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final u in _units) ActionChip(label: Text(u), onPressed: _busy ? null : () => setState(() => _unit.text = u)),
          ]),
          const SizedBox(height: 14),
          TextField(
            controller: _min,
            readOnly: _busy,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: deco('적정 재고 (선택)', helper: '현재 재고가 이보다 적으면 \'부족\'으로 빨갛게 보여요.'),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _alert,
            activeTrackColor: kAdminAccent,
            title: const Text('부족하면 사장님 폰 알림'),
            subtitle: const Text('적정 재고보다 적어지는 순간 알림 (하루 한 번)'),
            onChanged: _busy ? null : (v) => setState(() => _alert = v),
          ),
          const SizedBox(height: 6),
          TextField(controller: _memo, readOnly: _busy, decoration: deco('메모 (선택)', hint: '예: 창고 왼쪽 선반 2칸')),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _active,
            activeTrackColor: kAdminAccent,
            title: const Text('재고 앱에 보이기'),
            subtitle: const Text('끄면 직원 목록·재고 조사에서 빠져요 (지우지 않고 잠깐 빼 둘 때)'),
            onChanged: _busy ? null : (v) => setState(() => _active = v),
          ),
          if (_error != null) ...[
            const SizedBox(height: 6),
            Text(_error!, style: const TextStyle(color: _red)),
          ],
          const SizedBox(height: 16),
          SizedBox(
            height: 54,
            child: FilledButton(
              onPressed: _busy ? null : _save,
              style: FilledButton.styleFrom(backgroundColor: kAdminAccent),
              child: _busy
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('저장', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            ),
          ),
        ]),
      ),
    );
  }
}

// ───────────────────────── 입출고 기록 ─────────────────────────

class OwnerLogsScreen extends StatefulWidget {
  const OwnerLogsScreen({super.key});

  @override
  State<OwnerLogsScreen> createState() => _OwnerLogsScreenState();
}

class _OwnerLogsScreenState extends State<OwnerLogsScreen> {
  late final Stream<List<StockLog>> _logs = StockLiveService.watchLogs(limit: 100);
  String _who = ''; // '' = 모든 사람

  static String _dayLabel(DateTime t) {
    const days = ['월', '화', '수', '목', '금', '토', '일'];
    return '${t.month}월 ${t.day}일 (${days[t.weekday - 1]})';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('입출고 기록', style: TextStyle(fontWeight: FontWeight.bold))),
        body: StreamBuilder<List<StockLog>>(
          stream: _logs,
          builder: (context, snap) {
            if (snap.hasError) return Center(child: Text('읽지 못했어요: ${snap.error}', style: const TextStyle(color: _red)));
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final all = snap.data!;
            final people = {for (final l in all) if (l.by.isNotEmpty) l.by}.toList()..sort();
            final list = _who.isEmpty ? all : all.where((l) => l.by == _who).toList();
            final rows = <Widget>[];
            String? lastDay;
            for (final l in list) {
              final day = l.at == null ? '날짜 모름' : _dayLabel(l.at!);
              if (day != lastDay) {
                rows.add(Padding(
                  padding: const EdgeInsets.fromLTRB(6, 14, 6, 6),
                  child: Text(day, style: const TextStyle(fontWeight: FontWeight.bold, color: kAdminAccent, fontSize: 15)),
                ));
                lastDay = day;
              }
              rows.add(_logCard(l));
            }
            return Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                child: Row(children: [
                  const Icon(Icons.person_outline, color: kAdminAccent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _who,
                      isExpanded: true,
                      decoration: InputDecoration(
                        isDense: true,
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                      ),
                      items: [
                        const DropdownMenuItem(value: '', child: Text('모든 사람')),
                        for (final p in people) DropdownMenuItem(value: p, child: Text(p, overflow: TextOverflow.ellipsis)),
                      ],
                      onChanged: (v) => setState(() => _who = v ?? ''),
                    ),
                  ),
                ]),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 6, 16, 0),
                child: Text('최근 100건 · 더 지난 기록은 관리자 웹 재고관리 [기록]에서 내려받아요',
                    style: TextStyle(fontSize: 12.5, color: Colors.black45)),
              ),
              Expanded(
                child: list.isEmpty
                    ? const Center(child: Text('기록이 없어요.', style: TextStyle(color: Colors.black45)))
                    : ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 20), children: rows),
              ),
            ]);
          },
        ),
      );

  Widget _logCard(StockLog l) {
    final head = [
      _hm(l.at),
      l.by.isEmpty ? '이름 없음' : l.by,
      StockReason.name(l.reason.isEmpty ? 'fix' : l.reason),
      l.sourceName,
    ].where((e) => e.isNotEmpty).join(' · ');
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(head, style: const TextStyle(fontSize: 13, color: Colors.black54)),
          const SizedBox(height: 4),
          for (final c in l.changes.take(8))
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(children: [
                Expanded(child: Text(c.name, style: const TextStyle(fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis)),
                Text(_delta(c), style: TextStyle(fontWeight: FontWeight.bold, color: _deltaColor(c))),
                Text('  ${stockNum(c.before)} → ${stockNum(c.after)}${c.unit}', style: const TextStyle(color: Colors.black54)),
              ]),
            ),
          if (l.changes.length > 8) Text('외 ${l.changes.length - 8}개', style: const TextStyle(color: Colors.black45)),
          if (l.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(l.note, style: const TextStyle(color: Colors.black54))),
          // 292차: 패드 주문 자동 차감 → [이 주문 되돌리기]
          if (l.source == 'order' && l.reason == 'order') Align(alignment: Alignment.centerRight, child: StockOrderUndoButton(key: ValueKey(l.id), log: l)),
        ]),
      ),
    );
  }

  static num _d(StockLogChange c) => c.after - (c.before ?? 0);
  static String _delta(StockLogChange c) {
    final d = _d(c);
    return d > 0 ? '+${stockNum(d)}' : stockNum(d);
  }

  static Color _deltaColor(StockLogChange c) => _d(c) > 0 ? _green : (_d(c) < 0 ? _red : Colors.black45);
}

// ───────────────────────── 업무 현황 ─────────────────────────

class OwnerTasksScreen extends StatefulWidget {
  const OwnerTasksScreen({super.key});

  @override
  State<OwnerTasksScreen> createState() => _OwnerTasksScreenState();
}

class _OwnerTasksScreenState extends State<OwnerTasksScreen> {
  late final Stream<List<TaskShift>> _shifts = TaskService.watchShifts();
  DateTime? _day; // 한국 날짜(UTC 자정). null = 지금 타임의 업무 날짜(없으면 오늘)
  String? _logDate;
  Stream<List<TaskLog>>? _logs;

  static DateTime _todayKst() {
    final k = kst(DateTime.now());
    return DateTime.utc(k.year, k.month, k.day);
  }

  Stream<List<TaskLog>> _logsFor(String date) {
    if (_logDate != date || _logs == null) {
      _logDate = date;
      _logs = TaskService.watchLogs(date);
    }
    return _logs!;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('업무 현황', style: TextStyle(fontWeight: FontWeight.bold))),
        body: StreamBuilder<List<TaskShift>>(
          stream: _shifts,
          builder: (context, ss) {
            if (ss.hasError) return Center(child: Text('읽지 못했어요: ${ss.error}', style: const TextStyle(color: _red)));
            if (!ss.hasData) return const Center(child: CircularProgressIndicator());
            final shifts = ss.data!;
            final cur = TaskService.currentShift(shifts, DateTime.now());
            final day = _day ?? cur?.$2 ?? _todayKst();
            final todays = shifts.where((s) => s.days.contains(day.weekday)).toList();
            final dayText = '${day.month}월 ${day.day}일 (${TaskShift.dayNames[day.weekday - 1]})';
            return Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                child: Row(children: [
                  IconButton(
                    onPressed: () => setState(() => _day = day.subtract(const Duration(days: 1))),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Expanded(
                    child: Text(dayText, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                  ),
                  IconButton(
                    onPressed: () => setState(() => _day = day.add(const Duration(days: 1))),
                    icon: const Icon(Icons.chevron_right),
                  ),
                ]),
              ),
              if (_day != null)
                TextButton(onPressed: () => setState(() => _day = null), child: const Text('오늘로')),
              Expanded(
                child: todays.isEmpty
                    ? const Center(child: Text('이날은 정해진 타임이 없어요.', style: TextStyle(color: Colors.black45)))
                    : StreamBuilder<List<TaskLog>>(
                        stream: _logsFor(dateKey(day)),
                        builder: (context, ls) {
                          if (ls.hasError) return Center(child: Text('읽지 못했어요: ${ls.error}', style: const TextStyle(color: _red)));
                          return PeriodLogsBuilder(
                            shifts: todays,
                            date: dateKey(day),
                            logs: ls.data ?? const <TaskLog>[],
                            builder: (context, merged) => ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 20), children: [
                              for (final s in todays) _shiftCard(s, merged, dateKey(day), now: cur != null && cur.$1.id == s.id && cur.$2 == day),
                            ]),
                          );
                        },
                      ),
              ),
            ]);
          },
        ),
      );

  Widget _shiftCard(TaskShift s, List<TaskLog> logs, String date, {required bool now}) {
    s = s.forDate(date);
    final done = TaskService.latestDoneIn(logs, s, date);
    final total = s.tasks.length;
    final n = s.tasks.where((t) => done.containsKey(t.id)).length;
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: now ? const BorderSide(color: _orange, width: 1.5) : BorderSide.none,
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: Text('${s.name}${now ? ' · 지금' : ''}',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: now ? _orange : Colors.black87)),
            ),
            Text('${s.start}~${s.end}', style: const TextStyle(color: Colors.black54)),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: total == 0 ? 0 : n / total,
                  minHeight: 6,
                  color: n == total && total > 0 ? _green : kAdminAccent,
                  backgroundColor: const Color(0xFFE8EDF4),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Text('$n / $total', style: const TextStyle(fontWeight: FontWeight.bold)),
          ]),
          const SizedBox(height: 6),
          for (final t in s.tasks)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(done.containsKey(t.id) ? Icons.check_circle : Icons.radio_button_unchecked,
                    size: 20, color: done.containsKey(t.id) ? _green : Colors.black26),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(t.title,
                        style: TextStyle(color: done.containsKey(t.id) ? Colors.black54 : Colors.black87, fontWeight: FontWeight.w500)),
                    if (done[t.id] != null)
                      Text(
                        [done[t.id]!.doneBy, _hm(done[t.id]!.doneAt), done[t.id]!.summary].where((e) => e.isNotEmpty).join(' · '),
                        style: const TextStyle(fontSize: 12.5, color: Colors.black45),
                      ),
                  ]),
                ),
              ]),
            ),
        ]),
      ),
    );
  }
}

// ───────────────────────── 유통기한 ─────────────────────────

class OwnerExpiryScreen extends StatefulWidget {
  const OwnerExpiryScreen({super.key});

  @override
  State<OwnerExpiryScreen> createState() => _OwnerExpiryScreenState();
}

class _OwnerExpiryScreenState extends State<OwnerExpiryScreen> {
  late final Stream<List<Expiry>> _expiries = StockLiveService.watchActiveExpiries();

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('유통기한', style: TextStyle(fontWeight: FontWeight.bold))),
        body: Padding(
          padding: const EdgeInsets.all(12),
          child: StreamBuilder<List<Expiry>>(
            stream: _expiries,
            builder: (context, snap) => snap.hasError
                ? Center(child: Text('읽지 못했어요: ${snap.error}', style: const TextStyle(color: _red)))
                : ExpiryBoard(list: snap.data ?? const [], loading: !snap.hasData, by: '사장님'),
          ),
        ),
      );
}

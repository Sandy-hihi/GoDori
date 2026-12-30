import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:boardpad/services/stock_live_service.dart';
import 'package:boardpad/services/stock_service.dart';
import 'package:boardpad/services/task_service.dart';
import 'package:boardpad/widgets/month_date_picker.dart'; // 374차: 월을 바로 고르는 날짜 창
import 'package:boardpad/widgets/period_logs.dart';

/// 237차 매장용 패드(방 0) [업무] 탭 — 지금 타임의 할 일을 보고 [완료]
///   [완료] → 한 사람 이름 고르기 + 유형별 입력(그냥·확인 문구·숫자·유통기한) → 완료 기록(taskLogs)
///   잘못 누르면 [취소](기록은 남고 '취소'). 직원용 화면이라 한국어만
const _navy = Color(0xFF1E2B3C);
const _green = Color(0xFF2E9E5B);

String _hm(DateTime? t) => t == null
    ? '방금'
    : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

class TasksPadPanel extends StatefulWidget {
  const TasksPadPanel({super.key});

  @override
  State<TasksPadPanel> createState() => _TasksPadPanelState();
}

class _TasksPadPanelState extends State<TasksPadPanel> {
  late final Stream<List<TaskShift>> _shifts = TaskService.watchShifts();
  late final Stream<List<String>> _staff = TaskService.watchStaff();
  String? _picked; // 직원이 고른 타임 (null = 지금 타임 자동)
  String? _logDate;
  Stream<List<TaskLog>>? _logs;
  int _periodRefresh = 0; // 366차: 앞선 날 완료를 취소했을 때 주기 기록을 다시 읽게
  Timer? _tick;
  List<String> _staffNames = const [];
  StreamSubscription? _staffSub;
  List<TaskNotice> _notices = const []; // 414차: 알바에게 전할 공지
  StreamSubscription? _noticeSub;
  static final Map<String, String> _lastName = {}; // 타임 → 마지막으로 고른 이름

  @override
  void initState() {
    super.initState();
    _staffSub = _staff.listen((v) {
      if (mounted) setState(() => _staffNames = v);
    }, onError: (_) {});
    _noticeSub = TaskService.watchNotices().listen((v) {
      if (mounted) setState(() => _notices = v);
    }, onError: (_) {});
    // 타임이 바뀌는 시각을 따라가게 1분마다 다시 그림
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _staffSub?.cancel();
    _noticeSub?.cancel();
    super.dispose();
  }

  Stream<List<TaskLog>> _logsFor(String date) {
    if (_logDate != date || _logs == null) {
      _logDate = date;
      _logs = TaskService.watchLogs(date);
    }
    return _logs!;
  }

  Future<void> _complete(TaskShift shift, String date, TaskItem task) async {
    final done = await showDialog<Object?>(
      context: context,
      builder: (_) => TaskCompleteDialog(
        shift: shift,
        task: task,
        date: date,
        staff: _staffNames,
        lastName: _lastName[shift.id],
        onName: (n) => _lastName[shift.id] = n,
      ),
    );
    if (!mounted) return;
    // 239차: 재고에 못 넣었으면 그 안내 글이 옴(업무 기록은 저장됨)
    if (done is String) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(duration: const Duration(seconds: 8), content: Text(done)));
    } else if (done == true) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('\'${task.title}\' 완료!')));
    }
  }

  Future<void> _cancel(TaskLog log) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('완료를 취소할까요?', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Text('\'${log.title}\' — ${log.doneBy} ${_hm(log.doneAt)}\n기록은 \'취소\'로 남아요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('그대로 두기')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('완료 취소')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await TaskService.cancel(log.id);
      if (mounted && log.date != _logDate) setState(() => _periodRefresh++); // 366차: 앞선 날 기록이면 주기 기록 다시 읽기
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('취소하지 못했어요: $e')));
    }
  }

  Widget _kindBadge(TaskItem t) {
    if (t.kind == TaskKind.plain) return const SizedBox.shrink();
    final (icon, label) = switch (t.kind) {
      TaskKind.confirm => (Icons.fact_check_outlined, '확인'),
      TaskKind.number => (Icons.pin_outlined, t.unit.isEmpty ? '숫자' : t.unit),
      TaskKind.custom => (Icons.tune_rounded, t.kindLabel),
      _ => (Icons.event_outlined, '유통기한'),
    };
    return Container(
      margin: const EdgeInsets.only(left: 8),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: const Color(0xFFE3E8EF), borderRadius: BorderRadius.circular(10)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 14, color: _navy),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 13, color: _navy, fontWeight: FontWeight.w600)),
      ]),
    );
  }

  /// 366차: 이번 주·N일 안에 하는 할 일 표시 ('매일'은 안 보임)
  Widget _periodBadge(TaskItem t) {
    if (!t.periodic) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(left: 8),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: const Color(0xFFFFF1E0), borderRadius: BorderRadius.circular(10)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.date_range_outlined, size: 14, color: Color(0xFFB45F06)),
        const SizedBox(width: 4),
        Text(t.periodLabel, style: const TextStyle(fontSize: 13, color: Color(0xFFB45F06), fontWeight: FontWeight.w600)),
      ]),
    );
  }

  static String _md(String d) => d.length >= 10 ? '${int.parse(d.substring(5, 7))}/${int.parse(d.substring(8, 10))}' : d;

  Widget _taskCard(int i, TaskShift shift, String date, TaskItem t, TaskLog? log) {
    final done = log != null;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
      decoration: BoxDecoration(
        color: done ? const Color(0xFFF1F8F3) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: done ? const Color(0xFFBFE3CB) : Colors.transparent),
      ),
      child: Row(children: [
        CircleAvatar(
          radius: 16,
          backgroundColor: done ? _green : const Color(0xFFE3E8EF),
          child: done
              ? const Icon(Icons.check, color: Colors.white, size: 20)
              : Text('${i + 1}', style: const TextStyle(color: _navy, fontWeight: FontWeight.bold)),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(
                child: Text(t.title,
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                      color: done ? Colors.black54 : Colors.black87,
                    )),
              ),
              _kindBadge(t),
              _periodBadge(t),
            ]),
            if (t.memo.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(t.memo, style: const TextStyle(fontSize: 15, color: Colors.black54)),
              ),
            if (log != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '✓ ${log.doneBy} · ${log.date != date ? '${_md(log.date)} ' : ''}${_hm(log.doneAt)}${log.summary.isEmpty ? '' : ' · ${log.summary}'}',
                  style: const TextStyle(fontSize: 15, color: _green, fontWeight: FontWeight.w600),
                ),
              ),
          ]),
        ),
        const SizedBox(width: 10),
        if (log != null)
          TextButton(onPressed: () => _cancel(log), child: const Text('취소', style: TextStyle(color: Colors.black45)))
        else
          SizedBox(
            height: 54,
            child: FilledButton(
              onPressed: () => _complete(shift, date, t),
              style: FilledButton.styleFrom(
                backgroundColor: _navy,
                padding: const EdgeInsets.symmetric(horizontal: 22),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('완료', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
            ),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFFF4F6F8),
      child: StreamBuilder<List<TaskShift>>(
        stream: _shifts,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(child: Text('업무를 읽지 못했어요: ${snap.error}', style: const TextStyle(color: Colors.redAccent)));
          }
          final shifts = snap.data;
          if (shifts == null) return const Center(child: CircularProgressIndicator());
          if (shifts.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text('아직 업무가 없어요.\n사장님이 관리자 웹 \'업무 분배\'에서 타임과 할 일을 만들면 여기에 나와요.',
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 18, color: Colors.black54, height: 1.6)),
              ),
            );
          }
          final now = DateTime.now();
          final current = TaskService.currentShift(shifts, now);
          final picked = shifts.where((s) => s.id == _picked).firstOrNull ?? current?.$1 ?? shifts.first;
          final active = picked.activeDate(now);
          final k = kst(now);
          final day = active ?? DateTime.utc(k.year, k.month, k.day);
          final date = dateKey(day);
          final shift = picked.forDate(date); // 368차: 그날 나오는 할 일만 (요일 고정·기간 지난 '이번만' 빼기)
          return StreamBuilder<List<TaskLog>>(
            stream: _logsFor(date),
            builder: (context, logSnap) => PeriodLogsBuilder(
              shifts: [shift],
              date: date,
              logs: logSnap.data ?? const [],
              refresh: _periodRefresh,
              builder: (context, merged) {
              final done = TaskService.latestDoneIn(merged, shift, date);
              final count = shift.tasks.where((t) => done.containsKey(t.id)).length;
              return ListView(padding: const EdgeInsets.all(20), children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 820),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(children: [
                          for (final s in shifts)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text('${s.name}  ${s.start}~${s.end}${current?.$1.id == s.id ? ' · 지금' : ''}',
                                    style: const TextStyle(fontSize: 16)),
                                selected: s.id == shift.id,
                                selectedColor: const Color(0xFFD7DFEA),
                                onSelected: (_) => setState(() => _picked = s.id),
                              ),
                            ),
                        ]),
                      ),
                      const SizedBox(height: 14),
                      Row(children: [
                        Expanded(
                          child: Text(
                            '${shift.name} · ${day.month}/${day.day}(${TaskShift.dayNames[day.weekday - 1]})',
                            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: _navy),
                          ),
                        ),
                        Text('$count / ${shift.tasks.length} 완료',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: count == shift.tasks.length && count > 0 ? _green : Colors.black54,
                            )),
                      ]),
                      if (active == null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            '지금은 이 타임 시간(${shift.daysText} ${shift.start}~${shift.end})이 아니에요. 오늘 날짜로 기록돼요.',
                            style: const TextStyle(fontSize: 14, color: Colors.black45),
                          ),
                        ),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: shift.tasks.isEmpty ? 0 : count / shift.tasks.length,
                          minHeight: 8,
                          color: _green,
                          backgroundColor: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (_notices.any((n) => n.isActive && n.appliesTo(shift.id)))
                        TaskNoticeList(notices: [for (final n in _notices) if (n.isActive && n.appliesTo(shift.id)) n]),
                      if (shift.tasks.isEmpty)
                        const Text('이 타임에는 할 일이 없어요.', style: TextStyle(fontSize: 17, color: Colors.black45))
                      else
                        for (var i = 0; i < shift.tasks.length; i++)
                          _taskCard(i, shift, date, shift.tasks[i], done[shift.tasks[i].id]),
                    ]),
                  ),
                ),
              ]);
              },
            ),
          );
        },
      ),
    );
  }
}

/// [완료] 창 — 한 사람 이름 + 유형별 입력
class TaskCompleteDialog extends StatefulWidget {
  const TaskCompleteDialog({
    super.key,
    required this.shift,
    required this.task,
    required this.date,
    required this.staff,
    this.lastName,
    this.onName,
    this.fixedName,
    this.doneById = '',
    this.onSaved,
  });
  final TaskShift shift;
  final TaskItem task;
  final String date;
  final List<String> staff;
  final String? lastName;
  final ValueChanged<String>? onName;

  /// 326차: 재고 앱 [내 업무] — 로그인한 본인 이름으로 고정(이름 고르는 칸을 숨김). 매장 패드는 null
  final String? fixedName;

  /// 326차: 재고 앱 개인 아이디 (기록에 같이 남겨 본인 기록만 취소하게). 매장 패드·사장님은 ''
  final String doneById;

  /// 326차: 업무 기록이 저장된 직후 기록 ID (재고 반영이 끝나기 전 — 창이 먼저 닫혀도 불림)
  final ValueChanged<String>? onSaved;

  @override
  State<TaskCompleteDialog> createState() => _TaskCompleteDialogState();
}

class _ExpiryRow {
  final name = TextEditingController();
  final qty = TextEditingController();
  DateTime? expires;
}

class _TaskCompleteDialogState extends State<TaskCompleteDialog> {
  String? _name;
  final _typedName = TextEditingController();
  final _number = TextEditingController();
  final _note = TextEditingController();
  bool _confirmed = false;
  // 317차: 직접 만든 유형 — 칸 key별 입력
  final Map<String, TextEditingController> _fText = {};
  final Map<String, bool> _fCheck = {};
  final Map<String, String> _fChoice = {};
  final List<_ExpiryRow> _rows = [_ExpiryRow()];
  Map<String, StockItem>? _stock; // 377차: 소분 품목에 이은 재고 품목(재고 ID → 품목). null = 아직 안 읽음
  bool _busy = false;
  String? _error;

  TaskItem get t => widget.task;

  @override
  void initState() {
    super.initState();
    if (widget.lastName != null && widget.staff.contains(widget.lastName)) _name = widget.lastName;
    if (t.kind == TaskKind.expiry && t.products.isNotEmpty) _rows.first.name.text = t.products.first;
    for (final f in t.fields) {
      if (f.type == 'text' || f.type == 'number') _fText[f.key] = TextEditingController();
    }
    if (t.kind == TaskKind.expiry && t.portions.isNotEmpty) _loadStockQty();
  }

  /// 377차: 소분 완료 창을 열 때 이은 재고 품목의 지금 수량을 한 번 읽음(품목마다 읽기 1) — 실패해도 입력은 그대로 됨
  Future<void> _loadStockQty() async {
    try {
      final q = await StockService.loadSome([for (final p in t.portions) p.stockItemId]);
      if (mounted) setState(() => _stock = q);
    } catch (_) {}
  }

  static String _fmtQty(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  @override
  void dispose() {
    for (final c in _fText.values) {
      c.dispose();
    }
    _typedName.dispose();
    _number.dispose();
    _note.dispose();
    for (final r in _rows) {
      r.name.dispose();
      r.qty.dispose();
    }
    super.dispose();
  }

  /// 317차: 직접 만든 유형의 칸 입력 → 답 목록 (문제가 있으면 안내 글) + 숫자 칸에 이은 재고 변경
  String? _collectCustom(List<TaskAnswer> answers, List<StockChange> stock) {
    for (final f in t.fields) {
      String v = '';
      switch (f.type) {
        case 'check':
          final on = _fCheck[f.key] == true;
          if (f.required && !on) return '\'${f.label}\' 칸을 체크해 주세요.';
          v = on ? '예' : '아니오';
        case 'choice':
          v = _fChoice[f.key] ?? '';
          if (v.isEmpty && f.required) return '\'${f.label}\' 보기를 골라 주세요.';
        case 'number':
          v = (_fText[f.key]?.text ?? '').trim();
          if (v.isEmpty && !f.required) break;
          final n = num.tryParse(v);
          if (n == null) return '\'${f.label}\' 칸에 숫자를 입력해 주세요.';
          if (f.stockItemId.isNotEmpty) {
            final mode = f.stockMode == 'set' ? 'set' : 'add';
            final delta = f.stockMode == 'use' ? -n : n;
            final at = stock.indexWhere((c) => c.itemId == f.stockItemId);
            if (at >= 0 && mode == 'add') {
              stock[at] = StockChange(f.stockItemId, 'add', stock[at].value + delta);
            } else if (at >= 0) {
              stock[at] = StockChange(f.stockItemId, mode, delta);
            } else {
              stock.add(StockChange(f.stockItemId, mode, delta));
            }
          }
        default:
          v = (_fText[f.key]?.text ?? '').trim();
          if (v.isEmpty && f.required) return '\'${f.label}\' 칸을 적어 주세요.';
      }
      if (v.isNotEmpty) answers.add(TaskAnswer(f.label, v, f.type == 'number' ? f.unit : ''));
    }
    return null;
  }

  /// 446차: 소분한 것을 재고에 — 소분 쓰는 상품은 소분(소분 전 1개 줄고 소분이 늘어남), 아니면 유통기한과 함께 더함
  ///   못 넣은 것은 유통기한을 잃지 않게 따로 적는 유통기한 목록에 남기고 안내 글을 돌려줌
  Future<String?> _savePortions(List<({PortionLink link, num count, String expires})> list, String logId, String who) async {
    final failed = <String>[];
    final noPack = <String>[];
    var stock = _stock ?? const <String, StockItem>{};
    var known = true; // 품목을 다 읽었는지 — 못 읽었으면 소분 상품인지 서버에 먼저 물어봄
    try {
      final missing = {for (final p in list) p.link.stockItemId}.where((id) => !stock.containsKey(id)).toList();
      if (missing.isNotEmpty) stock = {...stock, ...await StockService.loadSome(missing)};
    } catch (_) {
      known = false;
    }
    for (final (i, p) in list.indexed) {
      final id = p.link.stockItemId;
      final item = stock[id];
      Future<void> plain() =>
          StockLiveService.changeQty([StockChange(id, 'add', p.count, expires: p.expires, lot: true)], source: 'task', by: who, note: t.title);
      Future<void> send(bool force) => StockLiveService.portion(id,
          count: p.count, expires: p.expires, key: '$logId-$i', force: force, by: who, source: 'task', note: t.title);
      try {
        if (item == null && known) throw StockLiveException('재고 품목이 지워졌어요. 사장님께 업무 설정을 다시 이어 달라고 해 주세요.');
        if (item != null && !item.split) {
          await plain();
        } else {
          try {
            await send(false);
          } on StockLiveException catch (e) {
            if (e.code == 'NOT_SPLIT') {
              await plain();
            } else if (e.code == 'NO_PACK') {
              await send(true); // 이미 소분한 것이니 소분 수량은 넣고, 소분 전이 비어 있던 것만 알려 줌
              noPack.add(p.link.stockName);
            } else {
              rethrow;
            }
          }
        }
      } catch (e) {
        if (e is StockLiveException && e.code == 'NETWORK') {
          failed.add('${p.link.stockName}: 응답이 끊겼어요. 재고에 들어갔는지 확인해 주세요');
          continue; // 들어갔을 수도 있어서 유통기한을 따로 또 만들지 않음
        }
        failed.add('${p.link.stockName}: $e');
        try {
          await StockLiveService.addExpiry(name: p.link.name, qty: '${p.count}', expires: p.expires, source: 'task', by: who, itemId: id, itemName: p.link.stockName, taskLogId: logId);
        } catch (_) {}
      }
    }
    if (failed.isNotEmpty) return '\'${t.title}\' 완료는 저장했는데 재고에 넣지 못한 것이 있어요 — ${failed.join(' / ')}';
    if (noPack.isNotEmpty) return '소분은 넣었어요. ${noPack.toSet().join(', ')}의 소분 전 재고가 0이라 줄이지 못했으니 입고를 확인해 주세요.';
    return null;
  }

  String get _who => (widget.fixedName ?? (widget.staff.isEmpty ? _typedName.text : (_name ?? _typedName.text))).trim();

  Future<void> _save() async {
    final who = _who;
    String? problem;
    num? value;
    final items = <ExpiryEntry>[];
    List<StockChange> customStock = const [];
    if (who.isEmpty) problem = '누가 했는지 골라 주세요.';
    if (problem == null && t.kind == TaskKind.confirm && !_confirmed) problem = '확인 칸을 눌러 주세요.';
    if (problem == null && t.kind == TaskKind.number) {
      value = num.tryParse(_number.text.trim());
      if (value == null) problem = '숫자를 입력해 주세요.';
    }
    final answers = <TaskAnswer>[];
    if (problem == null && t.kind == TaskKind.custom) {
      final stock = <StockChange>[];
      problem = _collectCustom(answers, stock);
      customStock = stock;
    }
    // 314차: 재고 품목을 이은 소분 품목 → 입력한 재고 수를 재고에도 넣음
    final portions = <({PortionLink link, num count, String expires})>[]; // 446차: 한 줄 = 소분 한 번(봉지 하나)
    final separate = <ExpiryEntry>[]; // 재고 품목을 안 이은 소분 — 따로 적는 유통기한으로
    if (problem == null && t.kind == TaskKind.expiry) {
      for (final r in _rows) {
        final n = r.name.text.trim();
        if (n.isEmpty && r.qty.text.trim().isEmpty && r.expires == null) continue;
        if (n.isEmpty || r.expires == null) {
          problem = '품목 이름과 유통기한을 모두 적어 주세요.';
          break;
        }
        final link = t.portionFor(n);
        if (link != null) {
          final q = num.tryParse(r.qty.text.trim());
          if (q == null || q < 0) {
            problem = '\'$n\' 소분한 개수를 숫자로 적어 주세요.';
            break;
          }
        }
        final e = r.expires!;
        final day = '${e.year}-${e.month.toString().padLeft(2, '0')}-${e.day.toString().padLeft(2, '0')}';
        final entry = ExpiryEntry(n, r.qty.text.trim(), day);
        items.add(entry);
        if (link == null) {
          separate.add(entry);
        } else {
          final item = _stock?[link.stockItemId];
          if (item != null && item.split) {
            // 서버가 거절할 날짜는 업무를 완료로 저장하기 전에 막음
            final today = dateKey(kst(DateTime.now()));
            final src = item.nextPackExp(today);
            if (day.compareTo(today) < 0) problem = '\'$n\' 소분 유통기한이 이미 지난 날짜예요.';
            if (problem == null && src.isNotEmpty && src.compareTo(today) >= 0 && day.compareTo(src) > 0 && !portions.any((p) => p.link.stockItemId == link.stockItemId)) {
              problem = '\'$n\' 소분 유통기한이 원래 유통기한($src)보다 늦어요.';
            }
            if (problem != null) break;
          }
          final q = num.parse(r.qty.text.trim());
          if (q > 0) portions.add((link: link, count: q, expires: day));
        }
      }
      if (problem == null && items.isEmpty) problem = '소분한 품목을 하나 이상 적어 주세요.';
    }
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final logId = await TaskService.complete(
        date: widget.date,
        shift: widget.shift,
        task: t,
        doneBy: who.length > 20 ? who.substring(0, 20) : who,
        doneById: widget.doneById,
        value: value,
        note: _note.text,
        items: items,
        expiries: separate,
        answers: answers,
      );
      widget.onName?.call(who);
      widget.onSaved?.call(logId);
      // 239차: 재고 품목을 이은 숫자 업무 → 지금 수량 바꾸기 (적정 재고 아래면 사장님 폰 알림)
      String? stockWarn;
      if (t.linksStock && value != null) {
        try {
          await StockLiveService.changeQty(
            [StockChange(t.stockItemId, t.stockMode == 'set' ? 'set' : 'add', t.stockMode == 'set' ? value : -value)],
            source: 'task',
            by: who,
            note: t.title,
          );
        } catch (e) {
          stockWarn = '\'${t.title}\' 완료는 저장했는데 재고(${t.stockName})에 넣지 못했어요: $e';
        }
      }
      if (portions.isNotEmpty) stockWarn = await _savePortions(portions, logId, who) ?? stockWarn;
      // 317차: 직접 만든 유형 — 숫자 칸에 이은 재고 반영 + 사장님 알림
      if (customStock.isNotEmpty) {
        try {
          await StockLiveService.changeQty(customStock, source: 'task', by: who, note: t.title);
        } catch (e) {
          stockWarn = '\'${t.title}\' 완료는 저장했는데 재고에 넣지 못했어요: $e';
        }
      }
      if (t.kind == TaskKind.custom && t.notify) {
        try {
          await StockLiveService.taskNotify(
            title: t.title,
            text: [for (final a in answers) '${a.label} ${a.value}${a.unit}', if (_note.text.trim().isNotEmpty) _note.text.trim()].join(', '),
            by: who,
          );
        } catch (e) {
          stockWarn = '\'${t.title}\' 완료는 저장했는데 사장님 알림을 보내지 못했어요: $e';
        }
      }
      if (mounted) Navigator.pop(context, stockWarn ?? true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '저장하지 못했어요: $e';
        });
      }
    }
  }

  Widget _section(String label) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 8),
        child: Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.black54)),
      );

  Widget _names() {
    if (widget.staff.isEmpty) {
      return TextField(
        controller: _typedName,
        enabled: !_busy,
        maxLength: 20,
        style: const TextStyle(fontSize: 18),
        decoration: const InputDecoration(labelText: '이름', border: OutlineInputBorder()),
      );
    }
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (final n in widget.staff)
        ChoiceChip(
          label: Text(n, style: const TextStyle(fontSize: 18)),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          selected: _name == n,
          selectedColor: const Color(0xFFD7DFEA),
          onSelected: _busy ? null : (_) => setState(() => _name = n),
        ),
    ]);
  }

  Widget _customInput() {
    InputDecoration deco(String label, String suffix) => InputDecoration(labelText: label, suffixText: suffix.isEmpty ? null : suffix, border: const OutlineInputBorder());
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (t.fields.isEmpty) const Text('입력할 것 없이 [완료]를 누르면 돼요.', style: TextStyle(fontSize: 16, color: Colors.black54)),
      for (final f in t.fields)
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: switch (f.type) {
            'check' => CheckboxListTile(
                value: _fCheck[f.key] == true,
                onChanged: _busy ? null : (v) => setState(() => _fCheck[f.key] = v ?? false),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                title: Text(f.label, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
              ),
            'choice' => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(f.label, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final o in f.options)
                    ChoiceChip(
                      label: Text(o, style: const TextStyle(fontSize: 18)),
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                      selected: _fChoice[f.key] == o,
                      selectedColor: const Color(0xFFD7DFEA),
                      onSelected: _busy ? null : (_) => setState(() => _fChoice[f.key] = o),
                    ),
                ]),
              ]),
            'number' => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(f.label, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
                if (f.stockItemId.isNotEmpty)
                  Text(
                    f.stockMode == 'set' ? '재고 \'${f.stockName}\' 지금 수량이 이 숫자로 바뀌어요.' : f.stockMode == 'add' ? '재고 \'${f.stockName}\'에 이 숫자만큼 더해져요.' : '재고 \'${f.stockName}\'에서 이 숫자만큼 빠져요.',
                    style: const TextStyle(fontSize: 14, color: Colors.black54),
                  ),
                const SizedBox(height: 8),
                TextField(
                  controller: _fText[f.key],
                  enabled: !_busy,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(fontSize: 22),
                  decoration: deco('', f.unit),
                ),
              ]),
            _ => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(f.label, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                TextField(controller: _fText[f.key], enabled: !_busy, maxLength: 100, style: const TextStyle(fontSize: 20), decoration: deco('', '')),
              ]),
          },
        ),
    ]);
  }

  Widget _input() {
    switch (t.kind) {
      case TaskKind.custom:
        return _customInput();
      case TaskKind.confirm:
        return CheckboxListTile(
          value: _confirmed,
          onChanged: _busy ? null : (v) => setState(() => _confirmed = v ?? false),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          title: Text(t.confirmShown, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
          subtitle: const Text('네, 했어요'),
        );
      case TaskKind.number:
        int cur() => int.tryParse(_number.text.trim()) ?? 0;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(t.questionShown, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
          if (t.linksStock)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                t.stockMode == 'set' ? '재고 \'${t.stockName}\' 지금 수량이 이 숫자로 바뀌어요.' : '재고 \'${t.stockName}\'에서 이 숫자만큼 빠져요.',
                style: const TextStyle(fontSize: 14, color: Colors.black54),
              ),
            ),
          const SizedBox(height: 10),
          Row(children: [
            IconButton.filledTonal(
              iconSize: 30,
              onPressed: _busy ? null : () => setState(() => _number.text = '${(cur() - 1).clamp(0, 99999)}'),
              icon: const Icon(Icons.remove),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _number,
                enabled: !_busy,
                autofocus: true,
                textAlign: TextAlign.center,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
                decoration: InputDecoration(suffixText: t.unit, border: const OutlineInputBorder()),
              ),
            ),
            const SizedBox(width: 10),
            IconButton.filledTonal(
              iconSize: 30,
              onPressed: _busy ? null : () => setState(() => _number.text = '${cur() + 1}'),
              icon: const Icon(Icons.add),
            ),
          ]),
        ]);
      case TaskKind.expiry:
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final r in _rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                // 377차: 개수 칸 위에 기존 남은 재고를 보여 줌 (소분 품목이 재고에 이어졌을 때)
                if (t.portionFor(r.name.text.trim()) != null)
                  Builder(builder: (context) {
                    final link = t.portionFor(r.name.text.trim())!;
                    final has = _stock != null;
                    final cur = _stock?[link.stockItemId]?.qty;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(color: const Color(0xFFEFF3F8), borderRadius: BorderRadius.circular(10)),
                      child: Row(children: [
                        const Icon(Icons.inventory_2_outlined, size: 18, color: Colors.black54),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            !has ? '지금 남은 재고 불러오는 중…' : (cur == null ? '지금 남은 재고를 아직 몰라요' : '지금 남은 재고  ${_fmtQty(cur)}개  (${link.stockName})'),
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ]),
                    );
                  }),
                LayoutBuilder(builder: (context, box) {
                  // 326차: 휴대폰(재고 앱 [내 업무])처럼 좁은 화면에서는 품목 / 개수·유통기한 두 줄로
                  final narrow = box.maxWidth < 440;
                  final nameField = t.products.isEmpty
                      ? TextField(
                          controller: r.name,
                          enabled: !_busy,
                          decoration: const InputDecoration(labelText: '품목', border: OutlineInputBorder(), isDense: true),
                        )
                      : DropdownButtonFormField<String>(
                          initialValue: t.products.contains(r.name.text) ? r.name.text : null,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: '품목', border: OutlineInputBorder(), isDense: true),
                          items: [for (final p in t.products) DropdownMenuItem(value: p, child: Text(p))],
                          onChanged: _busy ? null : (v) => setState(() => r.name.text = v ?? ''),
                        );
                  final qtyField = TextField(
                    controller: r.qty,
                    enabled: !_busy,
                    keyboardType: t.portionFor(r.name.text.trim()) != null ? const TextInputType.numberWithOptions(decimal: true) : null,
                    inputFormatters: t.portionFor(r.name.text.trim()) != null ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))] : null,
                    decoration: InputDecoration(
                      labelText: t.portionFor(r.name.text.trim()) == null ? '개수' : '방금 소분한 수',
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  );
                  final dateButton = OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    onPressed: _busy
                        ? null
                        : () async {
                            final now = DateTime.now();
                            final d = await showMonthDatePicker(
                              context: context,
                              firstDate: now.subtract(const Duration(days: 1)),
                              lastDate: now.add(const Duration(days: 3650)),
                              initialDate: r.expires ?? now.add(const Duration(days: 3)),
                              helpText: '유통기한',
                            );
                            if (d != null) setState(() => r.expires = d);
                          },
                    icon: const Icon(Icons.event, size: 18),
                    label: Text(r.expires == null ? '유통기한' : '${r.expires!.month}/${r.expires!.day}'),
                  );
                  final closeButton = _rows.length > 1
                      ? IconButton(
                    onPressed: _busy ? null : () => setState(() => _rows.remove(r)),
                    icon: const Icon(Icons.close, color: Colors.black38),
                  )
                      : null;
                  if (narrow) {
                    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Row(children: [Expanded(child: nameField), if (closeButton != null) closeButton]),
                      const SizedBox(height: 8),
                      Row(children: [Expanded(flex: 2, child: qtyField), const SizedBox(width: 8), Expanded(flex: 3, child: dateButton)]),
                    ]);
                  }
                  return Row(children: [
                    Expanded(flex: 4, child: nameField),
                    const SizedBox(width: 8),
                    Expanded(flex: 2, child: qtyField),
                    const SizedBox(width: 8),
                    Expanded(flex: 3, child: dateButton),
                    if (closeButton != null) closeButton,
                  ]);
                }),
                if (t.portionFor(r.name.text.trim()) != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4, left: 2),
                    child: Builder(builder: (context) {
                      final link = t.portionFor(r.name.text.trim())!;
                      final item = _stock?[link.stockItemId];
                      final cur = item?.qty;
                      final add = num.tryParse(r.qty.text.trim());
                      final sum = (cur != null && add != null && add >= 0) ? ' → ${_fmtQty(cur)} + ${_fmtQty(add)} = ${_fmtQty(cur + add)}개가 돼요' : '';
                      return Text(
                        '방금 소분한 개수만 적어 주세요. 재고 \'${link.stockName}\'에 이 수만큼 더해져요.$sum'
                        '${item != null && item.split ? '\n소분 전 재고는 한 줄마다 1${item.packUnit}씩 줄어요 (지금 ${stockNum(item.packQty)}${item.packUnit}). 여러 봉지를 뜯었으면 줄을 나눠 적어 주세요.' : ''}',
                        style: const TextStyle(fontSize: 13, color: Colors.black54),
                      );
                    }),
                  ),
              ]),
            ),
          if (_rows.length < 20)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                          final r = _ExpiryRow();
                          if (t.products.isNotEmpty) r.name.text = t.products.first;
                          _rows.add(r);
                        }),
                icon: const Icon(Icons.add),
                label: const Text('품목 더하기'),
              ),
            ),
        ]);
      default:
        return const SizedBox.shrink();
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(t.title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (t.memo.isNotEmpty) Text(t.memo, style: const TextStyle(color: Colors.black54, fontSize: 15)),
            if (widget.fixedName == null) ...[
              _section('누가 했나요?'),
              _names(),
            ],
            if (t.kind != TaskKind.plain) ...[
              _section(t.kindLabel),
              _input(),
            ],
            _section('메모 (선택)'),
            TextField(
              controller: _note,
              enabled: !_busy,
              maxLength: 200,
              decoration: const InputDecoration(hintText: '남길 말이 있으면', border: OutlineInputBorder(), isDense: true),
            ),
            if (_error != null) Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 15)),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('닫기')),
        FilledButton(
          onPressed: _busy ? null : _save,
          style: FilledButton.styleFrom(backgroundColor: _green, minimumSize: const Size(140, 52)),
          child: _busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Text('완료', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}

/// 414차: 알바에게 전할 공지 목록 (매장 패드 [업무] 탭·재고 앱 [내 업무] 위쪽) — 누구에게 보내는 공지인지는 적지 않고 내용만
class TaskNoticeList extends StatelessWidget {
  final List<TaskNotice> notices;
  final double fontSize;
  const TaskNoticeList({super.key, required this.notices, this.fontSize = 17});

  @override
  Widget build(BuildContext context) {
    if (notices.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final n in notices)
        Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            color: const Color(0xFFFFF6DD),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFFFE2A8)),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.campaign_rounded, color: Color(0xFFB7791F), size: 26),
            const SizedBox(width: 10),
            Expanded(child: Text(n.text, style: TextStyle(fontSize: fontSize, height: 1.5, color: _navy))),
          ]),
        ),
    ]);
  }
}

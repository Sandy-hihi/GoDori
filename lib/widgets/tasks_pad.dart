import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:boardpad/services/stock_live_service.dart';
import 'package:boardpad/services/task_service.dart';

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
  Timer? _tick;
  List<String> _staffNames = const [];
  StreamSubscription? _staffSub;
  static final Map<String, String> _lastName = {}; // 타임 → 마지막으로 고른 이름

  @override
  void initState() {
    super.initState();
    _staffSub = _staff.listen((v) {
      if (mounted) setState(() => _staffNames = v);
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
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('취소하지 못했어요: $e')));
    }
  }

  Widget _kindBadge(TaskItem t) {
    if (t.kind == TaskKind.plain) return const SizedBox.shrink();
    final (icon, label) = switch (t.kind) {
      TaskKind.confirm => (Icons.fact_check_outlined, '확인'),
      TaskKind.number => (Icons.pin_outlined, t.unit.isEmpty ? '숫자' : t.unit),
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
                  '✓ ${log.doneBy} · ${_hm(log.doneAt)}${log.summary.isEmpty ? '' : ' · ${log.summary}'}',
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
          final shift = shifts.where((s) => s.id == _picked).firstOrNull ?? current?.$1 ?? shifts.first;
          final active = shift.activeDate(now);
          final k = kst(now);
          final day = active ?? DateTime.utc(k.year, k.month, k.day);
          final date = dateKey(day);
          return StreamBuilder<List<TaskLog>>(
            stream: _logsFor(date),
            builder: (context, logSnap) {
              final done = TaskService.latestDone(logSnap.data ?? const [], shift.id);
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
  });
  final TaskShift shift;
  final TaskItem task;
  final String date;
  final List<String> staff;
  final String? lastName;
  final ValueChanged<String>? onName;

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
  final List<_ExpiryRow> _rows = [_ExpiryRow()];
  bool _busy = false;
  String? _error;

  TaskItem get t => widget.task;

  @override
  void initState() {
    super.initState();
    if (widget.lastName != null && widget.staff.contains(widget.lastName)) _name = widget.lastName;
    if (t.kind == TaskKind.expiry && t.products.isNotEmpty) _rows.first.name.text = t.products.first;
  }

  String get _who => (widget.staff.isEmpty ? _typedName.text : (_name ?? _typedName.text)).trim();

  Future<void> _save() async {
    final who = _who;
    String? problem;
    num? value;
    final items = <ExpiryEntry>[];
    if (who.isEmpty) problem = '누가 했는지 골라 주세요.';
    if (problem == null && t.kind == TaskKind.confirm && !_confirmed) problem = '확인 칸을 눌러 주세요.';
    if (problem == null && t.kind == TaskKind.number) {
      value = num.tryParse(_number.text.trim());
      if (value == null) problem = '숫자를 입력해 주세요.';
    }
    if (problem == null && t.kind == TaskKind.expiry) {
      for (final r in _rows) {
        final n = r.name.text.trim();
        if (n.isEmpty && r.qty.text.trim().isEmpty && r.expires == null) continue;
        if (n.isEmpty || r.expires == null) {
          problem = '품목 이름과 유통기한을 모두 적어 주세요.';
          break;
        }
        final e = r.expires!;
        items.add(ExpiryEntry(n, r.qty.text.trim(),
            '${e.year}-${e.month.toString().padLeft(2, '0')}-${e.day.toString().padLeft(2, '0')}'));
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
      await TaskService.complete(
        date: widget.date,
        shift: widget.shift,
        task: t,
        doneBy: who.length > 20 ? who.substring(0, 20) : who,
        value: value,
        note: _note.text,
        items: items,
      );
      widget.onName?.call(who);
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

  Widget _input() {
    switch (t.kind) {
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
              child: Row(children: [
                Expanded(
                  flex: 4,
                  child: t.products.isEmpty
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
                        ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: r.qty,
                    enabled: !_busy,
                    decoration: const InputDecoration(labelText: '개수', border: OutlineInputBorder(), isDense: true),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 3,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    onPressed: _busy
                        ? null
                        : () async {
                            final now = DateTime.now();
                            final d = await showDatePicker(
                              context: context,
                              firstDate: now.subtract(const Duration(days: 1)),
                              lastDate: now.add(const Duration(days: 730)),
                              initialDate: r.expires ?? now.add(const Duration(days: 3)),
                              helpText: '유통기한',
                            );
                            if (d != null) setState(() => r.expires = d);
                          },
                    icon: const Icon(Icons.event, size: 18),
                    label: Text(r.expires == null ? '유통기한' : '${r.expires!.month}/${r.expires!.day}'),
                  ),
                ),
                if (_rows.length > 1)
                  IconButton(
                    onPressed: _busy ? null : () => setState(() => _rows.remove(r)),
                    icon: const Icon(Icons.close, color: Colors.black38),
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
            _section('누가 했나요?'),
            _names(),
            if (t.kind != TaskKind.plain) ...[
              _section(TaskKind.names[t.kind] ?? ''),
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

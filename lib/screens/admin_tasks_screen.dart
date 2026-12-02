import 'dart:async';

import 'package:flutter/material.dart';

import 'package:boardpad/services/file_download.dart';
import 'package:boardpad/services/store_features.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/task_service.dart';
import 'package:boardpad/utils/csv_export.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_sidebar.dart';

/// 237차 관리자 웹 '업무 분배' (claude/매장패드-업그레이드-계획.md 3단계)
///   [현황] 날짜를 골라 타임별 할 일 완료/남음·누가·몇 시·입력한 것
///   [타임·할 일] 알바 타임(주말 오픈·평일 마감 등)과 그 타임의 할 일, 할 일마다 완료 유형(그냥·확인 문구·숫자·유통기한)
///   [알바 이름] 매장 패드에서 [완료] 때 고르는 이름
///   [기록] 기간을 골라 CSV
/// 운영자 허용 && 사장님 사용(StoreFeatures.tasksOn)일 때만 사이드바에 보임
class AdminTasksScreen extends StatefulWidget {
  const AdminTasksScreen({super.key});

  @override
  State<AdminTasksScreen> createState() => _AdminTasksScreenState();
}

class _AdminTasksScreenState extends State<AdminTasksScreen> {
  final List<StreamSubscription> _subs = [];
  bool? _on;
  List<TaskShift>? _shifts;
  List<String>? _staff;
  bool _started = false;

  // 현황 날짜 (한국 날짜 0시를 UTC로 — DateTime.utc(y, m, d))
  late DateTime _day = _todayKst();
  String? _logDate;
  Stream<List<TaskLog>>? _logs;

  // CSV
  String _preset = '7d';
  DateTimeRange? _custom;
  bool _downloading = false;

  static DateTime _todayKst() {
    final k = kst(DateTime.now());
    return DateTime.utc(k.year, k.month, k.day);
  }

  @override
  void initState() {
    super.initState();
    _subs.add(StoreFeaturesService.watch().listen((f) {
      if (!mounted) return;
      setState(() => _on = f.tasksOn);
      if (f.tasksOn) _start();
    }));
  }

  void _start() {
    if (_started) return;
    _started = true;
    _subs.add(TaskService.watchShifts().listen((v) {
      if (mounted) setState(() => _shifts = v);
    }, onError: (e) => _toast('타임을 읽지 못했어요. 보안 규칙(배포 5번)을 확인해 주세요. ($e)')));
    _subs.add(TaskService.watchStaff().listen((v) {
      if (mounted) setState(() => _staff = v);
    }, onError: (_) {
      if (mounted) setState(() => _staff = const []);
    }));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  void _toast(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _guard(Future<void> Function() f, String done) async {
    try {
      await f();
      if (done.isNotEmpty) _toast(done);
    } catch (e) {
      _toast('저장하지 못했어요: $e');
    }
  }

  Stream<List<TaskLog>> _logsFor(String date) {
    if (_logDate != date || _logs == null) {
      _logDate = date;
      _logs = TaskService.watchLogs(date);
    }
    return _logs!;
  }

  static String _hm(DateTime? t) => t == null
      ? '--:--'
      : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Widget _card({required Widget child, EdgeInsets padding = const EdgeInsets.all(22)}) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 14),
        padding: padding,
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
        child: child,
      );

  // ───────────── 현황 ─────────────

  Widget _boardTab() {
    final shifts = _shifts;
    if (shifts == null) return const Center(child: CircularProgressIndicator());
    final date = dateKey(_day);
    final wd = _day.weekday;
    final todays = shifts.where((s) => s.days.contains(wd)).toList();
    final shown = todays.isEmpty ? shifts : todays;
    return StreamBuilder<List<TaskLog>>(
      stream: _logsFor(date),
      builder: (context, snap) {
        final logs = snap.data ?? const <TaskLog>[];
        return ListView(padding: const EdgeInsets.only(top: 16), children: [
          Row(children: [
            IconButton(
              onPressed: () => setState(() => _day = _day.subtract(const Duration(days: 1))),
              icon: const Icon(Icons.chevron_left),
            ),
            TextButton.icon(
              onPressed: () async {
                final d = await showDatePicker(
                  context: context,
                  firstDate: DateTime(2026, 1, 1),
                  lastDate: DateTime.now().add(const Duration(days: 1)),
                  initialDate: DateTime(_day.year, _day.month, _day.day),
                );
                if (d != null) setState(() => _day = DateTime.utc(d.year, d.month, d.day));
              },
              icon: const Icon(Icons.event),
              label: Text('${_day.month}월 ${_day.day}일 (${TaskShift.dayNames[wd - 1]})',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ),
            IconButton(
              onPressed: _day.isBefore(_todayKst()) ? () => setState(() => _day = _day.add(const Duration(days: 1))) : null,
              icon: const Icon(Icons.chevron_right),
            ),
            if (_day != _todayKst()) TextButton(onPressed: () => setState(() => _day = _todayKst()), child: const Text('오늘')),
          ]),
          const SizedBox(height: 8),
          if (shifts.isEmpty)
            _card(child: const Text('아직 타임이 없어요. [타임·할 일] 탭에서 만들어 주세요.', style: TextStyle(color: Colors.black54)))
          else ...[
            if (todays.isEmpty)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text('이 요일에 정해진 타임이 없어서 모든 타임을 보여 줘요.', style: TextStyle(color: Colors.black45)),
              ),
            for (final s in shown) _shiftBoard(s, logs),
          ],
        ]);
      },
    );
  }

  Widget _shiftBoard(TaskShift s, List<TaskLog> logs) {
    final done = TaskService.latestDone(logs, s.id);
    final count = s.tasks.where((t) => done.containsKey(t.id)).length;
    final all = count == s.tasks.length && count > 0;
    return _card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text('${s.name}  ·  ${s.daysText} ${s.start}~${s.end}',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          ),
          Text('$count / ${s.tasks.length}',
              style: TextStyle(fontWeight: FontWeight.bold, color: all ? const Color(0xFF2E7D4F) : Colors.black54)),
        ]),
        const SizedBox(height: 8),
        if (s.tasks.isEmpty) const Text('할 일 없음', style: TextStyle(color: Colors.black38)),
        for (final t in s.tasks)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(done.containsKey(t.id) ? Icons.check_circle : Icons.radio_button_unchecked,
                  size: 20, color: done.containsKey(t.id) ? const Color(0xFF2E7D4F) : Colors.black26),
              const SizedBox(width: 10),
              Expanded(child: Text(t.title)),
              if (done[t.id] != null)
                Flexible(
                  child: Text(
                    '${done[t.id]!.doneBy} ${_hm(done[t.id]!.doneAt)}${done[t.id]!.summary.isEmpty ? '' : ' · ${done[t.id]!.summary}'}',
                    textAlign: TextAlign.right,
                    style: const TextStyle(color: Colors.black54, fontSize: 13),
                  ),
                )
              else
                const Text('남음', style: TextStyle(color: Colors.black38, fontSize: 13)),
            ]),
          ),
      ]),
    );
  }

  // ───────────── 타임·할 일 ─────────────

  Widget _shiftsTab() {
    final shifts = _shifts;
    if (shifts == null) return const Center(child: CircularProgressIndicator());
    return ListView(padding: const EdgeInsets.only(top: 16), children: [
      Row(children: [
        const Expanded(
          child: Text('타임마다 할 일을 정해 두면 매장용 패드 [업무] 탭에 지금 타임의 할 일이 나와요.',
              style: TextStyle(color: Colors.black54)),
        ),
        FilledButton.icon(
          onPressed: shifts.length >= TaskService.maxShifts ? null : () => _editShift(null, shifts.length),
          style: FilledButton.styleFrom(backgroundColor: kAdminAccent),
          icon: const Icon(Icons.add),
          label: const Text('타임 추가'),
        ),
      ]),
      const SizedBox(height: 14),
      if (shifts.isEmpty)
        _card(
          child: const Text('예: 주말 오픈(토·일 11:00~17:00), 주말 마감(토·일 17:00~02:00), 평일 마감(월~금 18:00~01:00)',
              style: TextStyle(color: Colors.black54)),
        ),
      for (var i = 0; i < shifts.length; i++) _shiftCard(shifts, i),
    ]);
  }

  Widget _shiftCard(List<TaskShift> shifts, int i) {
    final s = shifts[i];
    return _card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              Text('${s.daysText} · ${s.start}~${s.end}${s.overnight ? ' (다음 날까지)' : ''}',
                  style: const TextStyle(color: Colors.black54)),
            ]),
          ),
          IconButton(
            tooltip: '위로',
            onPressed: i == 0 ? null : () => _swapShift(shifts, i, i - 1),
            icon: const Icon(Icons.arrow_upward),
          ),
          IconButton(
            tooltip: '아래로',
            onPressed: i == shifts.length - 1 ? null : () => _swapShift(shifts, i, i + 1),
            icon: const Icon(Icons.arrow_downward),
          ),
          TextButton(onPressed: () => _editShift(s, i), child: const Text('타임 수정')),
          TextButton(
            onPressed: () => _deleteShift(s),
            child: const Text('삭제', style: TextStyle(color: Colors.redAccent)),
          ),
        ]),
        const Divider(height: 20),
        if (s.tasks.isEmpty) const Text('할 일이 없어요.', style: TextStyle(color: Colors.black38)),
        for (var j = 0; j < s.tasks.length; j++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(children: [
              SizedBox(width: 26, child: Text('${j + 1}', style: const TextStyle(color: Colors.black45))),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(s.tasks[j].title, style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(
                    [
                      TaskKind.names[s.tasks[j].kind] ?? '',
                      if (s.tasks[j].kind == TaskKind.confirm) '"${s.tasks[j].confirmShown}"',
                      if (s.tasks[j].kind == TaskKind.number) '"${s.tasks[j].questionShown}" ${s.tasks[j].unit}',
                      if (s.tasks[j].kind == TaskKind.expiry && s.tasks[j].products.isNotEmpty) s.tasks[j].products.join(', '),
                      if (s.tasks[j].memo.isNotEmpty) s.tasks[j].memo,
                    ].join(' · '),
                    style: const TextStyle(fontSize: 12, color: Colors.black45),
                  ),
                ]),
              ),
              IconButton(
                iconSize: 20,
                onPressed: j == 0 ? null : () => _moveTask(s, j, j - 1),
                icon: const Icon(Icons.keyboard_arrow_up),
              ),
              IconButton(
                iconSize: 20,
                onPressed: j == s.tasks.length - 1 ? null : () => _moveTask(s, j, j + 1),
                icon: const Icon(Icons.keyboard_arrow_down),
              ),
              IconButton(iconSize: 20, onPressed: () => _editTask(s, j), icon: const Icon(Icons.edit_outlined)),
              IconButton(
                iconSize: 20,
                onPressed: () => _guard(
                  () => TaskService.saveShift(s.copyWith(tasks: [...s.tasks]..removeAt(j))),
                  '할 일을 지웠어요.',
                ),
                icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
              ),
            ]),
          ),
        const SizedBox(height: 6),
        TextButton.icon(
          onPressed: s.tasks.length >= TaskService.maxTasks ? null : () => _editTask(s, null),
          icon: const Icon(Icons.add),
          label: const Text('할 일 추가'),
        ),
      ]),
    );
  }

  Future<void> _swapShift(List<TaskShift> shifts, int a, int b) async {
    final list = [...shifts];
    final x = list.removeAt(a);
    list.insert(b, x);
    await _guard(() async {
      for (var i = 0; i < list.length; i++) {
        if (list[i].order != i) await TaskService.saveShift(list[i].copyWith(order: i));
      }
    }, '');
  }

  Future<void> _moveTask(TaskShift s, int a, int b) {
    final list = [...s.tasks];
    final x = list.removeAt(a);
    list.insert(b, x);
    return _guard(() => TaskService.saveShift(s.copyWith(tasks: list)), '');
  }

  Future<void> _deleteShift(TaskShift s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('\'${s.name}\' 타임을 지울까요?'),
        content: Text('할 일 ${s.tasks.length}개도 같이 지워져요. 지난 완료 기록은 남아요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            child: const Text('지우기'),
          ),
        ],
      ),
    );
    if (ok == true) await _guard(() => TaskService.deleteShift(s.id), '타임을 지웠어요.');
  }

  Future<void> _editShift(TaskShift? old, int order) async {
    final s = await showDialog<TaskShift>(
      context: context,
      builder: (_) => _ShiftDialog(
        shift: old ?? TaskShift(id: TaskService.newId(), name: '', days: const [6, 7], start: '11:00', end: '17:00', order: order),
      ),
    );
    if (s != null) await _guard(() => TaskService.saveShift(s), old == null ? '타임을 만들었어요. 이제 할 일을 추가해 주세요.' : '저장했어요.');
  }

  Future<void> _editTask(TaskShift s, int? index) async {
    final t = await showDialog<TaskItem>(
      context: context,
      builder: (_) => _TaskDialog(
        task: index == null ? TaskItem(id: TaskService.newId(), title: '') : s.tasks[index],
      ),
    );
    if (t == null) return;
    final list = [...s.tasks];
    if (index == null) {
      list.add(t);
    } else {
      list[index] = t;
    }
    await _guard(() => TaskService.saveShift(s.copyWith(tasks: list)), '저장했어요.');
  }

  // ───────────── 알바 이름 ─────────────

  final _newName = TextEditingController();

  Widget _staffTab() {
    final staff = _staff;
    if (staff == null) return const Center(child: CircularProgressIndicator());
    Future<void> add() async {
      final n = _newName.text.trim();
      if (n.isEmpty) return;
      if (staff.contains(n)) return _toast('이미 있는 이름이에요.');
      _newName.clear();
      await _guard(() => TaskService.saveStaff([...staff, n]), '');
    }

    return ListView(padding: const EdgeInsets.only(top: 16), children: [
      _card(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('매장 패드에서 [완료]를 누를 때 이 이름 중에서 골라요. 누가 했는지 기록에 남아요.',
              style: TextStyle(color: Colors.black54)),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _newName,
                maxLength: 20,
                onSubmitted: (_) => add(),
                decoration: const InputDecoration(labelText: '이름 추가', border: OutlineInputBorder(), isDense: true),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton(
              onPressed: staff.length >= TaskService.maxStaff ? null : add,
              style: FilledButton.styleFrom(backgroundColor: kAdminAccent),
              child: const Text('추가'),
            ),
          ]),
          const SizedBox(height: 8),
          if (staff.isEmpty)
            const Text('아직 이름이 없어요. 이름이 없으면 패드에서 직접 써요.', style: TextStyle(color: Colors.black38))
          else
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final n in staff)
                InputChip(
                  label: Text(n),
                  onDeleted: () => _guard(() => TaskService.saveStaff([...staff]..remove(n)), ''),
                ),
            ]),
        ]),
      ),
    ]);
  }

  // ───────────── 기록 CSV ─────────────

  (DateTime, DateTime) get _range {
    final today = _todayKst();
    return switch (_preset) {
      'today' => (today, today),
      '30d' => (today.subtract(const Duration(days: 29)), today),
      'custom' when _custom != null => (
          DateTime.utc(_custom!.start.year, _custom!.start.month, _custom!.start.day),
          DateTime.utc(_custom!.end.year, _custom!.end.month, _custom!.end.day),
        ),
      _ => (today.subtract(const Duration(days: 6)), today),
    };
  }

  Future<void> _download() async {
    if (_downloading) return;
    if (!fileDownloadSupported) return _toast('CSV 내려받기는 컴퓨터 브라우저(관리자 웹)에서 할 수 있어요.');
    setState(() => _downloading = true);
    try {
      final (from, to) = _range;
      final list = await TaskService.range(dateKey(from), dateKey(to));
      final ok = await downloadTextFile(
        csvFileName('업무기록', StoreScope.isSet ? StoreScope.id : 'store',
            from.subtract(const Duration(hours: 9)), to.subtract(const Duration(hours: 9))),
        TaskService.csv(list),
      );
      _toast(!ok
          ? '내려받지 못했어요.'
          : list.isEmpty
              ? '그 기간에는 기록이 없어요. (빈 파일을 내려받았어요)'
              : '${list.length}건을 내려받았어요.${list.length >= TaskService.csvLimit ? ' (한 번에 ${TaskService.csvLimit}건까지 — 기간을 나눠 주세요)' : ''}');
    } catch (e) {
      _toast('기록을 읽지 못했어요: $e');
    }
    if (mounted) setState(() => _downloading = false);
  }

  Widget _csvTab() {
    final (from, to) = _range;
    Widget chip(String key, String label) => ChoiceChip(
          label: Text(label),
          selected: _preset == key,
          selectedColor: kAdminAccentSoft,
          onSelected: (_) async {
            if (key != 'custom') return setState(() => _preset = key);
            final now = DateTime.now();
            final picked = await showDateRangePicker(
              context: context,
              firstDate: DateTime(2026, 1, 1),
              lastDate: now,
              initialDateRange: _custom ?? DateTimeRange(start: now.subtract(const Duration(days: 6)), end: now),
              helpText: '기록을 내려받을 기간',
            );
            if (picked != null && mounted) {
              setState(() {
                _custom = picked;
                _preset = 'custom';
              });
            }
          },
        );
    return ListView(padding: const EdgeInsets.only(top: 16), children: [
      _card(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('업무 기록 내려받기 (CSV)', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          const Text('업무 날짜·타임·할 일·한 사람·완료 시각·입력(숫자·유통기한)·상태(완료/취소). 엑셀·구글 시트에서 열 수 있어요.',
              style: TextStyle(color: Colors.black54)),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            chip('today', '오늘'),
            chip('7d', '최근 7일'),
            chip('30d', '최근 30일'),
            chip('custom', _preset == 'custom' ? '${dateKey(from)} ~ ${dateKey(to)}' : '기간 고르기'),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: Text('${dateKey(from)} ~ ${dateKey(to)}', style: const TextStyle(color: Colors.black54))),
            FilledButton.icon(
              onPressed: _downloading ? null : _download,
              style: FilledButton.styleFrom(backgroundColor: kAdminAccent, minimumSize: const Size(160, 46)),
              icon: _downloading
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.download_rounded),
              label: const Text('CSV 내려받기'),
            ),
          ]),
        ]),
      ),
    ]);
  }

  Widget _offCard() => _card(
        child: const Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.checklist_rounded, size: 48, color: kAdminAccent),
          SizedBox(height: 12),
          Text('업무 분배가 꺼져 있어요', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          SizedBox(height: 8),
          Text('신청한 매장은 매장 설정 > 기능 사용에서 켤 수 있어요. 아직 신청하지 않았다면 고도리 운영자에게 신청해 주세요.',
              textAlign: TextAlign.center, style: TextStyle(color: Colors.black54, height: 1.5)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 700;
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F8),
      body: Row(
        children: [
          AdminSidebar(currentScreen: 'tasks', onNavigate: (s) => AdminSidebar.go(context, s)),
          Expanded(
            child: Padding(
              padding: EdgeInsets.fromLTRB(narrow ? 16 : 32, narrow ? 16 : 32, narrow ? 16 : 32, 0),
              child: Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 900),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('업무 분배', style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 4),
                      const Text('알바 타임마다 할 일을 정하고, 매장 패드에서 누가 언제 했는지 확인해요.',
                          style: TextStyle(color: Colors.black54)),
                      const SizedBox(height: 12),
                      if (_on == null)
                        const Expanded(child: Center(child: CircularProgressIndicator()))
                      else if (_on == false)
                        _offCard()
                      else
                        Expanded(
                          child: DefaultTabController(
                            length: 4,
                            child: Column(children: [
                              const TabBar(
                                isScrollable: true,
                                tabAlignment: TabAlignment.start,
                                labelColor: kAdminAccent,
                                indicatorColor: kAdminAccent,
                                tabs: [Tab(text: '현황'), Tab(text: '타임·할 일'), Tab(text: '알바 이름'), Tab(text: '기록')],
                              ),
                              Expanded(
                                child: TabBarView(children: [_boardTab(), _shiftsTab(), _staffTab(), _csvTab()]),
                              ),
                            ]),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 타임 만들기·고치기
class _ShiftDialog extends StatefulWidget {
  const _ShiftDialog({required this.shift});
  final TaskShift shift;

  @override
  State<_ShiftDialog> createState() => _ShiftDialogState();
}

class _ShiftDialogState extends State<_ShiftDialog> {
  late final _name = TextEditingController(text: widget.shift.name);
  late Set<int> _days = widget.shift.days.toSet();
  late String _start = widget.shift.start;
  late String _end = widget.shift.end;
  String? _error;

  Future<void> _pick(bool start) async {
    final cur = start ? _start : _end;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.parse(cur.substring(0, 2)), minute: int.parse(cur.substring(3, 5))),
      helpText: start ? '시작 시각' : '끝 시각',
    );
    if (t == null) return;
    final v = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    setState(() => start ? _start = v : _end = v);
  }

  @override
  Widget build(BuildContext context) {
    Widget quick(String label, Set<int> d) => ActionChip(label: Text(label), onPressed: () => setState(() => _days = {...d}));
    return AlertDialog(
      title: Text(widget.shift.name.isEmpty ? '타임 추가' : '타임 수정', style: const TextStyle(fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: 460,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(
            controller: _name,
            maxLength: 30,
            decoration: const InputDecoration(labelText: '타임 이름', hintText: '예: 주말 오픈', border: OutlineInputBorder()),
          ),
          const Text('요일', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (var d = 1; d <= 7; d++)
              FilterChip(
                label: Text(TaskShift.dayNames[d - 1]),
                selected: _days.contains(d),
                onSelected: (v) => setState(() => v ? _days.add(d) : _days.remove(d)),
              ),
          ]),
          const SizedBox(height: 6),
          Wrap(spacing: 6, children: [
            quick('평일', {1, 2, 3, 4, 5}),
            quick('주말', {6, 7}),
            quick('매일', {1, 2, 3, 4, 5, 6, 7}),
          ]),
          const SizedBox(height: 14),
          const Text('시간', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Row(children: [
            OutlinedButton(onPressed: () => _pick(true), child: Text(_start, style: const TextStyle(fontSize: 18))),
            const Padding(padding: EdgeInsets.symmetric(horizontal: 10), child: Text('~')),
            OutlinedButton(onPressed: () => _pick(false), child: Text(_end, style: const TextStyle(fontSize: 18))),
          ]),
          if (TaskShift.minutes(_end) <= TaskShift.minutes(_start))
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('끝 시각이 시작보다 빨라서 다음 날까지 이어지는 타임이에요. (기록은 시작한 날짜로)',
                  style: TextStyle(fontSize: 12, color: Colors.black54)),
            ),
          if (_error != null)
            Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: Colors.redAccent))),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: kAdminAccent),
          onPressed: () {
            final name = _name.text.trim();
            if (name.isEmpty) return setState(() => _error = '타임 이름을 써 주세요.');
            if (_days.isEmpty) return setState(() => _error = '요일을 하나 이상 골라 주세요.');
            if (_start == _end) return setState(() => _error = '시작과 끝 시각이 같아요.');
            Navigator.pop(context, widget.shift.copyWith(name: name, days: _days.toList()..sort(), start: _start, end: _end));
          },
          child: const Text('저장'),
        ),
      ],
    );
  }
}

/// 할 일 만들기·고치기
class _TaskDialog extends StatefulWidget {
  const _TaskDialog({required this.task});
  final TaskItem task;

  @override
  State<_TaskDialog> createState() => _TaskDialogState();
}

class _TaskDialogState extends State<_TaskDialog> {
  late final _title = TextEditingController(text: widget.task.title);
  late final _memo = TextEditingController(text: widget.task.memo);
  late final _confirm = TextEditingController(text: widget.task.confirmText);
  late final _question = TextEditingController(text: widget.task.question);
  late final _unit = TextEditingController(text: widget.task.unit);
  late final _products = TextEditingController(text: widget.task.products.join(', '));
  late String _kind = widget.task.kind;
  String? _error;

  @override
  Widget build(BuildContext context) {
    InputDecoration deco(String label, [String? hint]) =>
        InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder(), isDense: true);
    return AlertDialog(
      title: Text(widget.task.title.isEmpty ? '할 일 추가' : '할 일 수정', style: const TextStyle(fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(controller: _title, maxLength: 60, decoration: deco('할 일', '예: 시럽 소분하기')),
            TextField(controller: _memo, maxLength: 100, decoration: deco('설명 (선택)', '예: 냉장고 2번 칸, 소분 통에 날짜 스티커')),
            const SizedBox(height: 4),
            const Text('[완료]를 누르면', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            RadioGroup<String>(
              groupValue: _kind,
              onChanged: (v) => setState(() => _kind = v ?? TaskKind.plain),
              child: Column(children: [
                for (final k in TaskKind.all)
                  RadioListTile<String>(
                    value: k,
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    activeColor: kAdminAccent,
                    title: Text(TaskKind.names[k]!),
                    subtitle: Text(TaskKind.help[k]!, style: const TextStyle(fontSize: 12)),
                  ),
              ]),
            ),
            if (_kind == TaskKind.confirm)
              TextField(controller: _confirm, maxLength: 60, decoration: deco('확인 문구', '예: 토스 포스에도 재고를 적었나요?')),
            if (_kind == TaskKind.number) ...[
              TextField(controller: _question, maxLength: 60, decoration: deco('질문', '예: 슬리브 몇 개 갈았나요?')),
              TextField(controller: _unit, maxLength: 10, decoration: deco('단위 (선택)', '예: 개')),
            ],
            if (_kind == TaskKind.expiry)
              TextField(
                controller: _products,
                maxLength: 300,
                decoration: deco('소분 품목 (선택 — 쉼표로)', '예: 바닐라 시럽, 우유, 휘핑크림'),
              ),
            if (_error != null) Text(_error!, style: const TextStyle(color: Colors.redAccent)),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: kAdminAccent),
          onPressed: () {
            final title = _title.text.trim();
            if (title.isEmpty) return setState(() => _error = '할 일을 써 주세요.');
            Navigator.pop(
              context,
              widget.task.copyWith(
                title: title,
                memo: _memo.text.trim(),
                kind: _kind,
                confirmText: _confirm.text.trim(),
                question: _question.text.trim(),
                unit: _unit.text.trim(),
                products: [
                  for (final p in _products.text.split(RegExp(r'[,，\n]')))
                    if (p.trim().isNotEmpty) p.trim(),
                ].take(20).toList(),
              ),
            );
          },
          child: const Text('저장'),
        ),
      ],
    );
  }
}

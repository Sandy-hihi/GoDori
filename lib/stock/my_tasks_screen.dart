import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'package:boardpad/services/staff_service.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/task_service.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_page.dart' show kAdminMuted;
import 'package:boardpad/widgets/tasks_pad.dart' show TaskCompleteDialog, TaskNoticeList;

/// 311차 재고 앱 [내 업무] — 직원이 본인 근무 타임의 업무(할 일 목록)를 휴대폰에서 확인
///   - 타임 = 업무 분배의 taskShifts(관리자 웹 [업무 분배]에서 만듦). 직원마다 어떤 타임인지는 관리자 웹 [직원 관리]에서 정함
///     (settings/staff.members[].shifts — 이 화면은 로그인 아이디로 내 항목을 찾음)
///   - 326차: 본인 타임의 할 일은 여기서 [완료] — 매장 패드와 같은 완료 창(TaskCompleteDialog)이라 사장님이 정한 대로
///     숫자 입력·확인 문구·소분(품목·재고 수·유통기한)·직접 만든 유형 칸이 똑같이 나오고, 재고 반영·유통기한 목록·사장님 알림도 똑같이 됨
///     (누가 했는지는 로그인한 본인 이름으로 고정). 다른 타임([전체 타임])은 확인만. 본인이 누른 완료는 [취소] 가능
///   - 사장님(master)은 모든 타임을 보고 완료할 수 있음. 타임이 안 정해진 직원은 [전체 타임]으로 볼 수만 있음
///   - 읽기: 직원 명단 1 + 타임 문서 수(보통 3~6) + 완료할 수 있는 타임마다 오늘 완료 기록 — 화면을 열 때·당겨서 새로고침할 때만(실시간 리스너 없음).
///     완료 한 번 = 쓰기 1~(소분 품목 수+1) + 읽기 1(방금 기록 확인) + 서버 호출(재고·알림이 있을 때)
class MyTasksScreen extends StatefulWidget {
  final String userId; // 로그인 아이디 (master 또는 직원 개인 아이디)
  final String name; // 화면에 보이는 이름
  final bool owner;
  const MyTasksScreen({super.key, required this.userId, required this.name, required this.owner});

  @override
  State<MyTasksScreen> createState() => _MyTasksScreenState();
}

class _MyTasksScreenState extends State<MyTasksScreen> {
  List<TaskShift>? _shifts;
  List<TaskNotice> _notices = const []; // 414차: 알바에게 전할 공지 (못 읽어도 업무는 보임)
  StaffMember? _me; // 사장님이거나 명단에서 못 찾으면 null
  Object? _error;
  bool _onlyMine = true;
  // 326차: 완료할 수 있는 타임(사장님은 전부, 직원은 본인 타임)의 오늘 완료 기록 — 타임 ID → 할 일 ID → 마지막 완료 기록
  Map<String, Map<String, TaskLog>> _done = {};
  bool _logsFailed = false; // 완료 기록을 못 읽으면(규칙 반영 전 등) 완료 버튼 없이 확인만

  String get _who => widget.owner ? '사장님' : (widget.name.trim().isNotEmpty ? widget.name.trim() : widget.userId);

  /// 이 타임의 할 일을 여기서 완료할 수 있는지 (사장님 전부 / 직원은 정해진 본인 타임만)
  bool _canComplete(TaskShift s) => !_logsFailed && (widget.owner || (_me?.shifts.contains(s.id) ?? false));

  /// 완료 기록에 넣을 업무 날짜 (진행 중이면 그 날짜, 아니면 오늘 — 매장 패드와 같음)
  String _dateFor(TaskShift s) {
    final now = DateTime.now();
    final k = kst(now);
    return dateKey(s.activeDate(now) ?? DateTime.utc(k.year, k.month, k.day));
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait<Object>([
        StoreScope.col('settings').doc('staff').get(),
        TaskService.loadShifts(),
        TaskService.loadNotices().catchError((_) => <TaskNotice>[]),
      ]);
      final doc = results[0] as DocumentSnapshot<Map<String, dynamic>>;
      final members = StaffService.membersOf(doc.data());
      StaffMember? me;
      for (final m in members) {
        if (m.id != null && m.id == widget.userId) me = m;
      }
      final shifts = results[1] as List<TaskShift>;
      final notices = results[2] as List<TaskNotice>;
      // 326차: 완료할 수 있는 타임의 오늘 기록 (타임마다 한 번씩 — 날짜·타임 같음 조건이라 색인 필요 없음)
      final done = <String, Map<String, TaskLog>>{};
      var logsFailed = false;
      final doable = [for (final s in shifts) if (widget.owner || (me?.shifts.contains(s.id) ?? false)) s];
      try {
        final lists = await Future.wait([for (final s in doable) TaskService.loadShiftLogs(_dateFor(s), s.id)]);
        // 366차: 이번 주·N일 안에 하는 할 일은 앞선 날 완료도 같이 (할 일마다 몇 개 — 못 읽어도 오늘 것만 보임)
        final prior = await Future.wait([
          for (final s in doable) TaskService.loadPeriodLogs(s.tasks, _dateFor(s)).catchError((_) => <TaskLog>[]),
        ]);
        for (var i = 0; i < doable.length; i++) {
          done[doable[i].id] = TaskService.latestDoneIn([...lists[i], ...prior[i]], doable[i], _dateFor(doable[i]));
        }
      } catch (_) {
        logsFailed = true; // 읽기만 가능한 예전 규칙이면 확인만 되게
      }
      if (!mounted) return;
      setState(() {
        _me = me;
        _shifts = shifts;
        _notices = notices;
        _done = done;
        _logsFailed = logsFailed;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  String _hm(DateTime? t) => t == null
      ? '방금'
      : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _complete(TaskShift shift, TaskItem task) async {
    final res = await showDialog<Object?>(
      context: context,
      barrierDismissible: false, // 적던 내용이 바깥을 잘못 눌러 사라지지 않게
      builder: (_) => TaskCompleteDialog(
        shift: shift,
        task: task,
        date: _dateFor(shift),
        staff: const [],
        fixedName: _who,
        doneById: widget.owner ? '' : widget.userId,
        onSaved: (id) => _afterSaved(shift.id, id),
      ),
    );
    if (!mounted) return;
    // 재고에 못 넣었으면 그 안내 글이 옴(업무 기록은 저장됨)
    if (res is String) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(duration: const Duration(seconds: 8), content: Text(res)));
    } else if (res == true) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('\'${task.title}\' 완료!')));
    }
  }

  /// 방금 저장한 기록 하나만 읽어 목록에 반영 (읽기 1)
  Future<void> _afterSaved(String shiftId, String logId) async {
    try {
      final log = await TaskService.loadLog(logId);
      if (log == null || !mounted) return;
      setState(() => _done = {
            ..._done,
            shiftId: {...(_done[shiftId] ?? const <String, TaskLog>{}), log.taskId: log},
          });
    } catch (_) {
      // 못 읽어도 기록은 저장됨 — 당겨서 새로고침하면 보임
    }
  }

  Future<void> _cancel(TaskShift shift, TaskLog log) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('완료를 취소할까요?', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Text('\'${log.title}\' — ${log.doneBy} ${_hm(log.doneAt)}\n기록은 \'취소\'로 남아요. 이미 바뀐 재고·유통기한은 되돌아가지 않아요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('그대로 두기')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('완료 취소')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await TaskService.cancel(log.id);
      if (!mounted) return;
      setState(() {
        final m = {...(_done[shift.id] ?? const <String, TaskLog>{})}..remove(log.taskId);
        _done = {..._done, shift.id: m};
      });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('취소하지 못했어요: $e')));
    }
  }

  List<TaskShift> get _mine {
    final all = _shifts ?? const <TaskShift>[];
    if (widget.owner || !_onlyMine) return all;
    final ids = _me?.shifts ?? const <String>[];
    return [for (final s in all) if (ids.contains(s.id)) s];
  }

  /// 지금 진행 중인 타임을 맨 위로
  List<TaskShift> _sorted(List<TaskShift> list) {
    final now = DateTime.now();
    final on = [for (final s in list) if (s.activeDate(now) != null) s];
    return [...on, for (final s in list) if (!on.contains(s)) s];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F8),
      appBar: AppBar(title: const Text('내 업무', style: TextStyle(fontWeight: FontWeight.bold))),
      body: SafeArea(child: _body()),
    );
  }

  Widget _body() {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.error_outline, size: 44, color: Color(0xFFD64545)),
            const SizedBox(height: 12),
            const Text('업무를 읽지 못했어요. 인터넷 연결을 확인하고 다시 해 주세요.', textAlign: TextAlign.center),
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: () {
                setState(() => _error = null);
                _load();
              },
              child: const Text('다시 읽기'),
            ),
          ]),
        ),
      );
    }
    if (_shifts == null) return const Center(child: CircularProgressIndicator());
    final all = _shifts!;
    final list = _sorted(_mine);
    final noneAssigned = !widget.owner && (_me?.shifts.isEmpty ?? true);
    final ownIds = _me?.shifts ?? const <String>[];
    final ownNames = [for (final s in all) if (ownIds.contains(s.id)) s.name];
    final visibleNotices = [for (final n in _notices) if (n.isActive && (n.shiftIds.isEmpty || list.any((s) => n.appliesTo(s.id)))) n];
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          _header(ownNames, noneAssigned),
          if (!widget.owner && all.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Wrap(spacing: 8, children: [
                ChoiceChip(label: const Text('내 타임'), selected: _onlyMine, onSelected: (_) => setState(() => _onlyMine = true)),
                ChoiceChip(label: const Text('전체 타임'), selected: !_onlyMine, onSelected: (_) => setState(() => _onlyMine = false)),
              ]),
            ),
          if (visibleNotices.isNotEmpty)
            TaskNoticeList(notices: visibleNotices, fontSize: 15),
          if (all.isEmpty)
            _note(Icons.event_busy_outlined, '아직 만든 타임이 없어요', '사장님이 관리자 웹 [업무 분배]에서 타임과 할 일을 만들면 여기에 보여요.')
          else if (list.isEmpty && _onlyMine && !widget.owner)
            _note(Icons.schedule_outlined, '정해진 근무 타임이 없어요',
                '사장님이 관리자 웹 [직원 관리]에서 근무 타임을 정해 주면 여기에 보여요. [전체 타임]을 누르면 모든 타임의 업무를 볼 수 있어요.')
          else
            for (final s in list) _shiftCard(s, initiallyOpen: list.length == 1 || s.activeDate(DateTime.now()) != null),
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 8, 4, 24),
            child: Text('내 타임의 할 일은 [완료]를 눌러 여기서 끝낼 수 있어요(매장 패드에서 누른 것과 같이 기록돼요). 다른 타임의 할 일은 확인만 해요. 아래로 당기면 새로 읽어요.',
                style: TextStyle(fontSize: 12.5, color: kAdminMuted, height: 1.45)),
          ),
        ],
      ),
    );
  }

  Widget _header(List<String> ownNames, bool noneAssigned) {
    final String line;
    if (widget.owner) {
      line = '사장님은 모든 타임을 볼 수 있어요.';
    } else if (noneAssigned) {
      line = '근무 타임이 아직 정해지지 않았어요.';
    } else {
      line = '내 근무 타임: ${ownNames.isEmpty ? '없음(지워진 타임)' : ownNames.join(' · ')}';
    }
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ListTile(
        leading: const CircleAvatar(backgroundColor: kAdminAccentSoft, child: Icon(Icons.badge_outlined, color: kAdminAccent)),
        title: Text(widget.owner ? '사장님' : '${widget.name} 님', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        subtitle: Text(line),
      ),
    );
  }

  Widget _note(IconData icon, String title, String text) => Card(
        elevation: 0,
        margin: const EdgeInsets.only(bottom: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, color: kAdminMuted, size: 26),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text(text, style: const TextStyle(color: Colors.black54, height: 1.45)),
              ]),
            ),
          ]),
        ),
      );

  static const _kindLabel = {TaskKind.confirm: '확인', TaskKind.number: '숫자 입력', TaskKind.expiry: '소분'};

  Widget _shiftCard(TaskShift s, {required bool initiallyOpen}) {
    s = s.forDate(_dateFor(s)); // 368차: 그날 나오는 할 일만 (요일 고정·기간 지난 '이번만' 빼기)
    final active = s.activeDate(DateTime.now()) != null;
    final can = _canComplete(s);
    final doneMap = _done[s.id] ?? const <String, TaskLog>{};
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: active ? kAdminAccent : Colors.transparent, width: 1.5),
      ),
      child: ExpansionTile(
        key: PageStorageKey<String>('shift-${s.id}-$initiallyOpen'),
        initiallyExpanded: initiallyOpen,
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        title: Row(children: [
          Flexible(child: Text(s.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold))),
          if (active) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: kAdminAccent, borderRadius: BorderRadius.circular(10)),
              child: const Text('지금 진행 중', style: TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700)),
            ),
          ],
        ]),
        subtitle: Text('${s.daysText} · ${s.start}~${s.end}${s.overnight ? ' (다음 날)' : ''} · '
            '${can ? '완료 ${s.tasks.where((t) => doneMap.containsKey(t.id)).length} / ${s.tasks.length}' : '할 일 ${s.tasks.length}개'}'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          if (can && !active && s.tasks.isNotEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('지금은 이 타임 시간이 아니에요. 완료하면 오늘 날짜로 기록돼요.', style: TextStyle(fontSize: 12.5, color: kAdminMuted)),
              ),
            ),
          if (s.tasks.isEmpty)
            const Align(alignment: Alignment.centerLeft, child: Text('아직 할 일이 없어요.', style: TextStyle(color: kAdminMuted)))
          else
            for (var i = 0; i < s.tasks.length; i++) _taskRow(i + 1, s, s.tasks[i], can: can, log: doneMap[s.tasks[i].id]),
        ],
      ),
    );
  }

  Widget _taskRow(int n, TaskShift shift, TaskItem t, {required bool can, TaskLog? log}) {
    final kind = t.isCustom ? t.kindLabel : _kindLabel[t.kind];
    const green = Color(0xFF2E9E5B);
    final done = log != null;
    // 본인이 누른 완료만 취소 (사장님은 모두)
    final canCancel = log != null && (widget.owner || (log.doneById.isNotEmpty && log.doneById == widget.userId));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CircleAvatar(
          radius: 12,
          backgroundColor: done ? green : kAdminAccentSoft,
          child: done
              ? const Icon(Icons.check, size: 15, color: Colors.white)
              : Text('$n', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: kAdminAccent)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 6, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(t.title, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700)),
              if (kind != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(color: const Color(0xFFEEF2F6), borderRadius: BorderRadius.circular(6)),
                  child: Text(kind, style: const TextStyle(fontSize: 11.5, color: Colors.black54, fontWeight: FontWeight.w600)),
                ),
              if (t.periodic)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(color: const Color(0xFFFFF1E0), borderRadius: BorderRadius.circular(6)),
                  child: Text(t.periodLabel, style: const TextStyle(fontSize: 11.5, color: Color(0xFFB45F06), fontWeight: FontWeight.w600)),
                ),
            ]),
            if (t.memo.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(t.memo, style: const TextStyle(color: Colors.black54, height: 1.4))),
            if (log != null)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  '✓ ${log.doneBy} · ${log.date != _dateFor(shift) && log.date.length >= 10 ? '${int.parse(log.date.substring(5, 7))}/${int.parse(log.date.substring(8, 10))} ' : ''}${_hm(log.doneAt)}${log.summary.isEmpty ? '' : ' · ${log.summary}'}',
                  style: const TextStyle(fontSize: 13.5, color: green, fontWeight: FontWeight.w600, height: 1.35),
                ),
              ),
          ]),
        ),
        if (can) ...[
          const SizedBox(width: 8),
          if (log == null)
            FilledButton(
              onPressed: () => _complete(shift, t),
              style: FilledButton.styleFrom(
                backgroundColor: kAdminAccent,
                minimumSize: const Size(64, 42),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text('완료', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
            )
          else if (canCancel)
            TextButton(onPressed: () => _cancel(shift, log), child: const Text('취소', style: TextStyle(color: Colors.black45))),
        ],
      ]),
    );
  }
}

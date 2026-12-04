import 'dart:async';

import 'package:flutter/material.dart';

import 'package:boardpad/services/file_download.dart';
import 'package:boardpad/services/stock_service.dart';
import 'package:boardpad/services/store_features.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/task_service.dart';
import 'package:boardpad/utils/csv_export.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/admin_sidebar.dart';
import 'package:boardpad/widgets/staff_manage_panel.dart';

/// 237차 관리자 웹 '업무 분배' (claude/매장패드-업그레이드-계획.md 3단계)
///   [현황] 날짜를 골라 타임별 할 일 완료/남음·누가·몇 시·입력한 것
///   [타임·할 일] 알바 타임(주말 오픈·평일 마감 등)과 그 타임의 할 일, 할 일마다 완료 유형(그냥·확인 문구·숫자·유통기한)
///   [직원] 매장 패드에서 [완료] 때 고르는 이름 + 재고 앱 개인 아이디 (247차, StaffManagePanel)
///   [기록] 기간을 골라 CSV
/// 운영자 허용 && 사장님 사용(StoreFeatures.tasksOn)일 때만 사이드바에 보임
/// 241차: 화면 모양 개선 — 공통 머리·알약 탭(admin_page.dart), 현황에 날짜 칸·요약 4칸·타임별 진행 막대·끝낸 일 초록 줄(한 사람 동그라미),
///   타임·할 일에 요일·시간·완료 유형 색 표시, 알바 이름 동그라미
/// 245차: 최대 폭(960) 없앰 — 넓은 화면(본문 1240 이상)은 오른쪽에 '한눈에 보기'(지금 타임·오늘 타임별 진행·오늘 한 사람·최근 완료)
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

  // 245차: 오른쪽 '한눈에 보기' — 지금 타임의 업무 날짜 기록 (현황 탭과 날짜가 다를 수 있어 따로)
  String? _sideDate;
  Stream<List<TaskLog>>? _sideLogs;
  Timer? _clock; // 지금 타임이 바뀌는 것 — 1분마다 다시 그림

  @override
  void initState() {
    super.initState();
    _subs.add(StoreFeaturesService.watch().listen((f) {
      if (!mounted) return;
      setState(() => _on = f.tasksOn);
      if (f.tasksOn) _start();
    }));
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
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
    _clock?.cancel();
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

  Stream<List<TaskLog>> _sideLogsFor(String date) {
    // 현황 탭이 같은 날짜를 보고 있으면 그 구독을 같이 씀
    if (_logDate == date && _logs != null) return _logs!;
    if (_sideDate != date || _sideLogs == null) {
      _sideDate = date;
      _sideLogs = TaskService.watchLogs(date);
    }
    return _sideLogs!;
  }

  // ───────────── 245차: 오른쪽 한눈에 보기 ─────────────

  Widget _sidePanel() {
    final shifts = _shifts;
    if (shifts == null) return const SizedBox.shrink();
    final cur = TaskService.currentShift(shifts, DateTime.now());
    final day = cur?.$2 ?? _todayKst();
    final date = dateKey(day);
    return StreamBuilder<List<TaskLog>>(
      stream: _sideLogsFor(date),
      builder: (context, snap) {
        final logs = snap.data ?? const <TaskLog>[];
        final todays = shifts.where((s) => s.days.contains(day.weekday)).toList();
        final done = logs.where((l) => l.done).toList()
          ..sort((a, b) => (b.doneAt ?? DateTime(2000)).compareTo(a.doneAt ?? DateTime(2000)));
        final people = <String, int>{};
        for (final l in done) {
          final n = l.doneBy.isEmpty ? '이름 없음' : l.doneBy;
          people[n] = (people[n] ?? 0) + 1;
        }
        final ranked = people.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
        final dayText = '${day.month}월 ${day.day}일 (${TaskShift.dayNames[day.weekday - 1]})';
        const muted = TextStyle(color: kAdminMuted);
        return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          _nowCard(cur?.$1, logs),
          AdminPanel(
            icon: Icons.today_rounded,
            title: '$dayText 타임',
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: todays.isEmpty
                ? const Text('이 요일에 정해진 타임이 없어요.', style: muted)
                : Column(children: [for (final s in todays) _miniProgress(s, logs, s.id == cur?.$1.id)]),
          ),
          AdminPanel(
            icon: Icons.people_alt_outlined,
            title: '이날 한 사람',
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: ranked.isEmpty
                ? const Text('아직 완료한 사람이 없어요.', style: muted)
                : Column(children: [
                    for (final e in ranked.take(8))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(children: [
                          CircleAvatar(
                            radius: 13,
                            backgroundColor: kAdminAccent,
                            child: Text(e.key.characters.first,
                                style: const TextStyle(fontSize: 11.5, color: Colors.white, fontWeight: FontWeight.bold)),
                          ),
                          const SizedBox(width: 10),
                          Expanded(child: Text(e.key, style: const TextStyle(fontWeight: FontWeight.w600))),
                          Text('${e.value}개', style: const TextStyle(fontWeight: FontWeight.w800, color: kAdminOk)),
                        ]),
                      ),
                  ]),
          ),
          AdminPanel(
            icon: Icons.history_rounded,
            title: '최근 완료',
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: done.isEmpty
                ? const Text('아직 완료한 일이 없어요.', style: muted)
                : Column(children: [
                    for (final l in done.take(6))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          SizedBox(
                            width: 46,
                            child: Text(_hm(l.doneAt),
                                style: const TextStyle(fontWeight: FontWeight.w800, color: kAdminAccent)),
                          ),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(l.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w600)),
                              Text('${l.doneBy.isEmpty ? '이름 없음' : l.doneBy} · ${l.shiftName}',
                                  maxLines: 1, overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12, color: kAdminMuted)),
                            ]),
                          ),
                        ]),
                      ),
                  ]),
          ),
        ]);
      },
    );
  }

  /// 245차: 지금 타임 — 진행·남은 일
  Widget _nowCard(TaskShift? s, List<TaskLog> logs) {
    if (s == null) {
      return const AdminPanel(
        icon: Icons.schedule_rounded,
        title: '지금 타임',
        padding: EdgeInsets.fromLTRB(20, 18, 20, 16),
        child: Text('지금은 정해진 타임이 없어요.', style: TextStyle(color: kAdminMuted)),
      );
    }
    final done = TaskService.latestDone(logs, s.id);
    final left = s.tasks.where((t) => !done.containsKey(t.id)).toList();
    final count = s.tasks.length - left.length;
    final all = s.tasks.isNotEmpty && left.isEmpty;
    return AdminPanel(
      icon: Icons.play_circle_outline_rounded,
      title: '지금 타임 · ${s.name}',
      subtitle: '${s.start}~${s.end}',
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
      borderColor: kAdminInfo.withValues(alpha: 0.35),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Text('$count / ${s.tasks.length}',
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: kAdminAccent)),
          const SizedBox(width: 8),
          const Text('완료', style: TextStyle(color: kAdminMuted)),
          const Spacer(),
          if (all) const AdminBadge('모두 끝', color: kAdminOk, icon: Icons.check_circle_rounded, solid: true),
        ]),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: s.tasks.isEmpty ? 0 : count / s.tasks.length,
            minHeight: 8,
            backgroundColor: const Color(0xFFEDEFF3),
            color: all ? kAdminOk : kAdminInfo,
          ),
        ),
        if (left.isNotEmpty) ...[
          const SizedBox(height: 12),
          const Text('남은 일', style: TextStyle(fontSize: 12.5, color: kAdminMuted, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          for (final t in left.take(5))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(children: [
                const Icon(Icons.radio_button_unchecked_rounded, size: 16, color: kAdminWarn),
                const SizedBox(width: 8),
                Expanded(child: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
              ]),
            ),
          if (left.length > 5)
            Text('외 ${left.length - 5}개', style: const TextStyle(fontSize: 12.5, color: kAdminMuted)),
        ],
      ]),
    );
  }

  /// 245차: 타임 한 줄 진행 막대 (지금 타임은 굵게)
  Widget _miniProgress(TaskShift s, List<TaskLog> logs, bool now) {
    final done = TaskService.latestDone(logs, s.id);
    final count = s.tasks.where((t) => done.containsKey(t.id)).length;
    final all = s.tasks.isNotEmpty && count == s.tasks.length;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Text('${s.name}${now ? ' · 지금' : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: now ? FontWeight.w800 : FontWeight.w600, color: kAdminAccent)),
          ),
          Text('${s.start}~${s.end}', style: const TextStyle(fontSize: 12, color: kAdminMuted)),
          const SizedBox(width: 8),
          Text('$count/${s.tasks.length}',
              style: TextStyle(fontWeight: FontWeight.w800, color: all ? kAdminOk : kAdminAccent)),
        ]),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: s.tasks.isEmpty ? 0 : count / s.tasks.length,
            minHeight: 6,
            backgroundColor: const Color(0xFFEDEFF3),
            color: all ? kAdminOk : kAdminInfo,
          ),
        ),
      ]),
    );
  }

  static String _hm(DateTime? t) => t == null
      ? '--:--'
      : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  // 241차: 카드 = 공통 흰 카드 모양(admin_page.dart — 옅은 테두리·그림자)
  Widget _card({required Widget child, EdgeInsets padding = const EdgeInsets.all(22)}) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 14),
        padding: padding,
        decoration: AdminPanel.decoration(),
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
    final isToday = _day == _todayKst();
    return StreamBuilder<List<TaskLog>>(
      stream: _logsFor(date),
      builder: (context, snap) {
        final logs = snap.data ?? const <TaskLog>[];
        // 241차: 고른 날 요약 (보이는 타임 기준)
        var total = 0, done = 0;
        for (final s in shown) {
          final d = TaskService.latestDone(logs, s.id);
          total += s.tasks.length;
          done += s.tasks.where((t) => d.containsKey(t.id)).length;
        }
        final people = {for (final l in logs) if (l.doneBy.isNotEmpty) l.doneBy};
        return ListView(padding: const EdgeInsets.only(top: 16, bottom: 24), children: [
          // 날짜 고르기
          _card(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(children: [
              IconButton(
                tooltip: '전날',
                onPressed: () => setState(() => _day = _day.subtract(const Duration(days: 1))),
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () async {
                    final d = await showDatePicker(
                      context: context,
                      firstDate: DateTime(2026, 1, 1),
                      lastDate: DateTime.now().add(const Duration(days: 1)),
                      initialDate: DateTime(_day.year, _day.month, _day.day),
                    );
                    if (d != null) setState(() => _day = DateTime.utc(d.year, d.month, d.day));
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      const Icon(Icons.event_rounded, size: 20, color: kAdminAccent),
                      const SizedBox(width: 8),
                      Text('${_day.month}월 ${_day.day}일 (${TaskShift.dayNames[wd - 1]})',
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: kAdminAccent)),
                      if (isToday) ...[const SizedBox(width: 8), const AdminBadge('오늘', color: kAdminInfo)],
                    ]),
                  ),
                ),
              ),
              if (!isToday)
                TextButton(onPressed: () => setState(() => _day = _todayKst()), child: const Text('오늘로')),
              IconButton(
                tooltip: '다음 날',
                onPressed: _day.isBefore(_todayKst()) ? () => setState(() => _day = _day.add(const Duration(days: 1))) : null,
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ]),
          ),
          if (shifts.isEmpty)
            _card(
              child: AdminEmpty(
                icon: Icons.schedule_rounded,
                title: '아직 타임이 없어요',
                message: '[타임·할 일]에서 알바 타임(예: 주말 오픈)과 그 타임의 할 일을 만들어 주세요.',
                action: OutlinedButton.icon(
                  onPressed: () => setState(() => _tab = 1),
                  icon: const Icon(Icons.add),
                  label: const Text('타임 만들러 가기'),
                ),
              ),
            )
          else ...[
            AdminStatRow(stats: [
              AdminStat(icon: Icons.task_alt_rounded, label: '끝낸 일', value: '$done / $total', color: kAdminOk),
              AdminStat(
                icon: Icons.pending_actions_rounded,
                label: '남은 일',
                value: '${total - done}개',
                color: total - done > 0 ? kAdminWarn : kAdminMuted,
              ),
              AdminStat(
                icon: Icons.percent_rounded,
                label: '진행률',
                value: total == 0 ? '-' : '${(done * 100 / total).round()}%',
              ),
              AdminStat(icon: Icons.people_alt_outlined, label: '한 사람', value: '${people.length}명', color: kAdminInfo),
            ]),
            if (todays.isEmpty)
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: AdminBadge('이 요일에 정해진 타임이 없어서 모든 타임을 보여 줘요.', color: kAdminMuted, icon: Icons.info_outline),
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
    final ratio = s.tasks.isEmpty ? 0.0 : count / s.tasks.length;
    return _card(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(s.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: kAdminAccent)),
              AdminBadge('${s.daysText} ${s.start}~${s.end}', color: kAdminMuted, icon: Icons.schedule_rounded),
            ]),
          ),
          all
              ? const AdminBadge('모두 끝', color: kAdminOk, icon: Icons.check_circle_rounded, solid: true)
              : Text('$count / ${s.tasks.length}',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: kAdminAccent)),
        ]),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: ratio,
            minHeight: 8,
            backgroundColor: const Color(0xFFEDEFF3),
            color: all ? kAdminOk : kAdminInfo,
          ),
        ),
        const SizedBox(height: 10),
        if (s.tasks.isEmpty) const Text('할 일 없음', style: TextStyle(color: Colors.black38)),
        for (final t in s.tasks) _boardRow(t, done[t.id]),
      ]),
    );
  }

  /// 241차: 할 일 한 줄 — 끝낸 일은 연한 초록 바탕 + 한 사람·시각 표시
  Widget _boardRow(TaskItem t, TaskLog? log) {
    final ok = log != null;
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: ok ? const Color(0xFFEFF8F2) : const Color(0xFFF8F9FB),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Icon(ok ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
            size: 22, color: ok ? kAdminOk : Colors.black26),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t.title,
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: ok ? Colors.black54 : Colors.black87,
                )),
            if (ok && log.summary.isNotEmpty)
              Text(log.summary, style: const TextStyle(fontSize: 12.5, color: kAdminOk, fontWeight: FontWeight.w600)),
          ]),
        ),
        const SizedBox(width: 10),
        if (ok)
          Row(mainAxisSize: MainAxisSize.min, children: [
            CircleAvatar(
              radius: 12,
              backgroundColor: kAdminAccent,
              child: Text(log.doneBy.isEmpty ? '?' : log.doneBy.characters.first,
                  style: const TextStyle(fontSize: 11, color: Colors.white, fontWeight: FontWeight.bold)),
            ),
            const SizedBox(width: 6),
            Text('${log.doneBy} · ${_hm(log.doneAt)}',
                style: const TextStyle(fontSize: 13, color: kAdminMuted, fontWeight: FontWeight.w600)),
          ])
        else
          const AdminBadge('남음', color: kAdminWarn),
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
          child: const AdminEmpty(
            icon: Icons.schedule_rounded,
            title: '아직 타임이 없어요',
            message: '예: 주말 오픈(토·일 11:00~17:00), 주말 마감(토·일 17:00~02:00), 평일 마감(월~금 18:00~01:00)',
          ),
        ),
      for (var i = 0; i < shifts.length; i++) _shiftCard(shifts, i),
    ]);
  }

  Widget _shiftCard(List<TaskShift> shifts, int i) {
    final s = shifts[i];
    return _card(
      padding: const EdgeInsets.fromLTRB(22, 18, 14, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: kAdminAccentSoft, borderRadius: BorderRadius.circular(12)),
            child: const Icon(Icons.schedule_rounded, color: kAdminAccent, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: kAdminAccent)),
              const SizedBox(height: 4),
              Wrap(spacing: 6, runSpacing: 4, children: [
                AdminBadge(s.daysText, color: kAdminInfo, icon: Icons.calendar_today_rounded),
                AdminBadge('${s.start}~${s.end}${s.overnight ? ' (다음 날까지)' : ''}', color: kAdminMuted, icon: Icons.access_time_rounded),
                AdminBadge('할 일 ${s.tasks.length}개', color: kAdminAccent),
              ]),
            ]),
          ),
          IconButton(
            tooltip: '위로',
            onPressed: i == 0 ? null : () => _swapShift(shifts, i, i - 1),
            icon: const Icon(Icons.arrow_upward_rounded),
          ),
          IconButton(
            tooltip: '아래로',
            onPressed: i == shifts.length - 1 ? null : () => _swapShift(shifts, i, i + 1),
            icon: const Icon(Icons.arrow_downward_rounded),
          ),
          OutlinedButton.icon(
            onPressed: () => _editShift(s, i),
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: const Text('타임 수정'),
          ),
          IconButton(
            tooltip: '타임 지우기',
            onPressed: () => _deleteShift(s),
            icon: const Icon(Icons.delete_outline_rounded, color: kAdminDanger),
          ),
        ]),
        const SizedBox(height: 12),
        if (s.tasks.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 6),
            child: Text('할 일이 없어요. 아래 [할 일 추가]를 눌러 주세요.', style: TextStyle(color: Colors.black38)),
          ),
        for (var j = 0; j < s.tasks.length; j++)
          Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
            decoration: BoxDecoration(color: const Color(0xFFF8F9FB), borderRadius: BorderRadius.circular(10)),
            child: Row(children: [
              CircleAvatar(
                radius: 13,
                backgroundColor: kAdminAccent,
                child: Text('${j + 1}', style: const TextStyle(fontSize: 12, color: Colors.white, fontWeight: FontWeight.bold)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Text(s.tasks[j].title, style: const TextStyle(fontWeight: FontWeight.w700)),
                    AdminBadge(TaskKind.names[s.tasks[j].kind] ?? '', color: _kindColor(s.tasks[j].kind)),
                    if (s.tasks[j].linksStock)
                      AdminBadge('재고 ${s.tasks[j].stockName} ${s.tasks[j].stockMode == 'set' ? '수량으로' : '빼기'}',
                          color: kAdminOk, icon: Icons.inventory_2_outlined),
                  ]),
                  if (_taskDetail(s.tasks[j]).isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(_taskDetail(s.tasks[j]), style: const TextStyle(fontSize: 12.5, color: kAdminMuted)),
                    ),
                ]),
              ),
              IconButton(
                iconSize: 20,
                tooltip: '위로',
                onPressed: j == 0 ? null : () => _moveTask(s, j, j - 1),
                icon: const Icon(Icons.keyboard_arrow_up_rounded),
              ),
              IconButton(
                iconSize: 20,
                tooltip: '아래로',
                onPressed: j == s.tasks.length - 1 ? null : () => _moveTask(s, j, j + 1),
                icon: const Icon(Icons.keyboard_arrow_down_rounded),
              ),
              IconButton(iconSize: 20, tooltip: '고치기', onPressed: () => _editTask(s, j), icon: const Icon(Icons.edit_outlined)),
              IconButton(
                iconSize: 20,
                tooltip: '지우기',
                onPressed: () => _guard(
                  () => TaskService.saveShift(s.copyWith(tasks: [...s.tasks]..removeAt(j))),
                  '할 일을 지웠어요.',
                ),
                icon: const Icon(Icons.delete_outline_rounded, color: kAdminDanger),
              ),
            ]),
          ),
        const SizedBox(height: 4),
        TextButton.icon(
          onPressed: s.tasks.length >= TaskService.maxTasks ? null : () => _editTask(s, null),
          icon: const Icon(Icons.add_circle_outline_rounded),
          label: const Text('할 일 추가'),
        ),
      ]),
    );
  }

  // 241차: 완료 유형마다 색
  static Color _kindColor(String kind) => switch (kind) {
        TaskKind.confirm => kAdminInfo,
        TaskKind.number => const Color(0xFF7B4FC9),
        TaskKind.expiry => kAdminWarn,
        _ => kAdminMuted,
      };

  // 241차: 할 일 아래 작은 설명 (확인 문구·질문·소분 품목·메모)
  static String _taskDetail(TaskItem t) => [
        if (t.kind == TaskKind.confirm) '"${t.confirmShown}"',
        if (t.kind == TaskKind.number) '"${t.questionShown}"${t.unit.isEmpty ? '' : ' (${t.unit})'}',
        if (t.kind == TaskKind.expiry && t.products.isNotEmpty) t.products.join(', '),
        if (t.memo.isNotEmpty) t.memo,
      ].join(' · ');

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

  // ───────────── 직원 (247차: 재고 앱 개인 아이디와 같은 명단) ─────────────

  Widget _staffTab() => const StaffManagePanel();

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
      AdminPanel(
        icon: Icons.download_rounded,
        title: '업무 기록 내려받기 (CSV)',
        subtitle: '업무 날짜·타임·할 일·한 사람·완료 시각·입력(숫자·유통기한)·상태(완료/취소). 엑셀·구글 시트에서 열 수 있어요.',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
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

  Widget _offCard() => const AdminFeatureOff(
        icon: Icons.checklist_rounded,
        title: '업무 분배가 꺼져 있어요',
        message: '신청한 매장은 매장 설정 > 기능 사용에서 켤 수 있어요. 아직 신청하지 않았다면 고도리 운영자에게 신청해 주세요.',
      );

  // 241차: 위 탭 — 밑줄 탭(TabBar) → 재고관리와 같은 알약 탭(AdminTabs)
  int _tab = 0; // 0 현황 · 1 타임·할 일 · 2 알바 이름 · 3 기록

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kAdminPageBg,
      body: Row(
        children: [
          AdminSidebar(currentScreen: 'tasks', onNavigate: (s) => AdminSidebar.go(context, s)),
          Expanded(
            child: Padding(
              padding: adminPagePadding(context, bottom: false),
              // 245차: 최대 폭 없앰 — 넓으면 오른쪽에 한눈에 보기
              child: LayoutBuilder(builder: (context, box) {
                final side = box.maxWidth >= 1240 && _on == true;
                final main = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const AdminPageHeader(
                        icon: Icons.checklist_rounded,
                        title: '업무 분배',
                        subtitle: '알바 타임마다 할 일을 정하고, 매장 패드에서 누가 언제 했는지 확인해요.',
                      ),
                      const SizedBox(height: 18),
                      if (_on == null)
                        const Expanded(child: Center(child: CircularProgressIndicator()))
                      else if (_on == false)
                        _offCard()
                      else ...[
                        AdminTabs(
                          tabs: [
                            const AdminTab(Icons.space_dashboard_outlined, '현황'),
                            AdminTab(Icons.schedule_rounded, '타임·할 일', count: _shifts?.length),
                            AdminTab(Icons.badge_outlined, '직원', count: _staff?.length), // 247차: 알바 이름 → 직원 (재고 앱 아이디 같이)
                            const AdminTab(Icons.download_rounded, '기록'),
                          ],
                          selected: _tab,
                          onChanged: (i) => setState(() => _tab = i),
                        ),
                        Expanded(
                          child: switch (_tab) {
                            0 => _boardTab(),
                            1 => _shiftsTab(),
                            2 => _staffTab(),
                            _ => _csvTab(),
                          },
                        ),
                      ],
                    ],
                  );
                if (!side) return main;
                return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(child: main),
                  const SizedBox(width: 20),
                  SizedBox(width: 340, child: _sidePanel()),
                ]);
              }),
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
  // 239차: 숫자 입력 → 재고 품목 잇기 (재고관리를 쓰는 매장만 — 못 읽으면 칸을 숨김)
  late String _stockId = widget.task.stockItemId;
  late String _stockName = widget.task.stockName;
  late String _stockMode = widget.task.stockMode;
  late final Future<List<StockItem>> _stockItems = StockService.loadItems(activeOnly: true);

  Widget _stockLink() => FutureBuilder<List<StockItem>>(
        future: _stockItems,
        builder: (context, snap) {
          if (snap.hasError) {
            return const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text('재고관리를 켜면 이 숫자로 재고를 바로 바꿀 수 있어요.', style: TextStyle(fontSize: 12, color: Colors.black45)),
            );
          }
          if (!snap.hasData) return const SizedBox(height: 4);
          final items = snap.data!;
          final known = items.any((e) => e.id == _stockId);
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            DropdownButtonFormField<String>(
              initialValue: known ? _stockId : '',
              isExpanded: true,
              decoration: const InputDecoration(labelText: '재고 품목 잇기 (선택)', border: OutlineInputBorder(), isDense: true),
              items: [
                const DropdownMenuItem(value: '', child: Text('잇지 않음 — 기록만')),
                for (final e in items) DropdownMenuItem(value: e.id, child: Text('${e.name} (${e.categoryLabel})')),
              ],
              onChanged: (v) => setState(() {
                _stockId = v ?? '';
                _stockName = items.where((e) => e.id == _stockId).firstOrNull?.name ?? '';
                final unit = items.where((e) => e.id == _stockId).firstOrNull?.unit;
                if (unit != null && _unit.text.trim().isEmpty) _unit.text = unit;
              }),
            ),
            if (_stockId.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'use', label: Text('쓴 만큼 재고에서 빼기')),
                    ButtonSegment(value: 'set', label: Text('그 숫자를 지금 수량으로')),
                  ],
                  selected: {_stockMode},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) => setState(() => _stockMode = v.first),
                ),
              ),
            const SizedBox(height: 8),
          ]);
        },
      );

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
              _stockLink(), // 239차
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
                stockItemId: _kind == TaskKind.number ? _stockId : '',
                stockName: _kind == TaskKind.number ? _stockName : '',
                stockMode: _stockMode,
              ),
            );
          },
          child: const Text('저장'),
        ),
      ],
    );
  }
}

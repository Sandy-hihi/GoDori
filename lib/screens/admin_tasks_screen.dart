import 'package:boardpad/services/csv_read_guard.dart';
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
import 'package:boardpad/widgets/period_logs.dart';
import 'package:boardpad/widgets/stock_item_picker.dart';
import 'package:boardpad/widgets/task_kind_manager.dart';
import 'package:boardpad/widgets/admin_sidebar.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';

/// 237차 관리자 웹 '업무 분배' (claude/매장패드-업그레이드-계획.md 3단계)
///   [현황] 날짜를 골라 타임별 할 일 완료/남음·누가·몇 시·입력한 것
///   [타임·할 일] 알바 타임(주말 오픈·평일 마감 등)과 그 타임의 할 일, 할 일마다 완료 유형(그냥·확인 문구·숫자·유통기한)
///   (247차 [직원] 탭 → 256차 사이드바 '직원 관리'로 옮김 — 매장 패드 [완료] 때 고르는 이름은 거기 명단)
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
  List<TaskNotice>? _notices; // 414차: 알바에게 전할 공지
  bool _started = false;
  TaskKindConfig _kinds = TaskKindConfig.empty; // 317차: 매장 완료 유형 설정 (화면 열 때 한 번 읽음)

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
    TaskService.loadKinds().then((k) {
      if (mounted) setState(() => _kinds = k);
    }).catchError((_) {});
    _subs.add(TaskService.watchShifts().listen((v) {
      if (mounted) setState(() => _shifts = v);
    }, onError: (e) => _toast('타임을 읽지 못했어요. 보안 규칙(배포 5번)을 확인해 주세요. ($e)')));
    _subs.add(TaskService.watchNotices().listen((v) {
      if (mounted) setState(() => _notices = v);
    }, onError: (e) {
      if (mounted) setState(() => _notices = const []);
      _toast('공지를 읽지 못했어요. 보안 규칙(배포 5번)을 확인해 주세요. ($e)');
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
      builder: (context, snap) => PeriodLogsBuilder(
        shifts: shifts,
        date: date,
        logs: snap.data ?? const <TaskLog>[],
        builder: (context, merged) {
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
          _nowCard(cur?.$1.forDate(date), merged, date),
          AdminPanel(
            icon: Icons.today_rounded,
            title: '$dayText 타임',
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: todays.isEmpty
                ? const Text('이 요일에 정해진 타임이 없어요.', style: muted)
                : Column(children: [for (final s in todays) _miniProgress(s, merged, s.id == cur?.$1.id, date)]),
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
      ),
    );
  }

  /// 245차: 지금 타임 — 진행·남은 일
  Widget _nowCard(TaskShift? s, List<TaskLog> logs, String date) {
    if (s == null) {
      return const AdminPanel(
        icon: Icons.schedule_rounded,
        title: '지금 타임',
        padding: EdgeInsets.fromLTRB(20, 18, 20, 16),
        child: Text('지금은 정해진 타임이 없어요.', style: TextStyle(color: kAdminMuted)),
      );
    }
    final done = TaskService.latestDoneIn(logs, s, date);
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
  Widget _miniProgress(TaskShift s, List<TaskLog> logs, bool now, String date) {
    s = s.forDate(date);
    final done = TaskService.latestDoneIn(logs, s, date);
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

  // ───────────── 414차: 공지 ─────────────

  Widget _noticesTab() {
    final shifts = _shifts;
    final notices = _notices;
    if (shifts == null || notices == null) return const Center(child: CircularProgressIndicator());
    return ListView(padding: const EdgeInsets.only(top: 16), children: [
      Row(children: [
        const Expanded(
          child: Text('알바에게 전할 말을 적어 두면 매장 패드 [업무] 탭과 재고 앱 [내 업무]에 나와요. 모든 알바에게 또는 고른 타임에만 보낼 수 있고, 왼쪽 ⋮⋮ 를 끌어 보이는 순서를 바꿔요.',
              style: TextStyle(color: Colors.black54)),
        ),
        AdminPrimaryButton(
          icon: Icons.add,
          label: '공지 추가',
          onPressed: notices.length >= TaskNotice.maxCount ? null : () => _editNotice(null),
        ),
      ]),
      const SizedBox(height: 14),
      if (notices.isEmpty)
        _card(
          child: const AdminEmpty(
            icon: Icons.campaign_outlined,
            title: '아직 공지가 없어요',
            message: '예: "이번 주 금요일은 마감 때 냉장고 청소도 해 주세요" — 마감 타임에만 보내거나, 모든 알바에게 보낼 수 있어요.',
          ),
        ),
      ReorderableListView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        itemCount: notices.length,
        onReorderItem: (from, to) => _reorderNotices(notices, from, to),
        itemBuilder: (context, i) => KeyedSubtree(key: ValueKey(notices[i].id), child: _noticeCard(notices, i, shifts)),
      ),
    ]);
  }

  Widget _noticeCard(List<TaskNotice> notices, int i, List<TaskShift> shifts) {
    final n = notices[i];
    final ns = [for (final s in shifts) if (n.shiftIds.contains(s.id)) s.name];
    final expired = !n.isActive;
    return Opacity(
      opacity: expired ? 0.55 : 1,
      child: _card(
        padding: const EdgeInsets.fromLTRB(14, 16, 14, 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ReorderableDragStartListener(
            index: i,
            child: const MouseRegion(
              cursor: SystemMouseCursors.grab,
              child: Tooltip(
                message: '끌어서 순서 바꾸기',
                child: Padding(padding: EdgeInsets.only(right: 8, top: 8, bottom: 8), child: Icon(Icons.drag_indicator_rounded, color: kAdminMuted)),
              ),
            ),
          ),
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: kAdminAccentSoft, borderRadius: BorderRadius.circular(12)),
            child: const Icon(Icons.campaign_outlined, color: kAdminAccent, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 6, runSpacing: 4, children: [
                if (n.shiftIds.isEmpty)
                  AdminBadge('모든 알바(공통)', color: kAdminAccent, icon: Icons.groups_rounded)
                else
                  AdminBadge(ns.isEmpty ? '지워진 타임' : ns.join(' · '), color: kAdminInfo, icon: Icons.schedule_rounded),
                if (n.until.isNotEmpty)
                  AdminBadge(expired ? '기간 끝남 (${n.until})' : '${n.until} 까지', color: expired ? kAdminDanger : kAdminMuted, icon: Icons.event_outlined),
              ]),
              const SizedBox(height: 8),
              Text(n.text, style: const TextStyle(fontSize: 15, height: 1.5)),
            ]),
          ),
          AdminToolGroup(children: [
            AdminToolButton(icon: Icons.edit_outlined, label: '수정', onPressed: () => _editNotice(n)),
            AdminToolButton(icon: Icons.delete_outline, label: '지우기', color: kAdminDanger, onPressed: () => _deleteNotice(n)),
          ]),
        ]),
      ),
    );
  }

  Future<void> _reorderNotices(List<TaskNotice> notices, int a, int b) async {
    if (a == b) return;
    final list = [...notices];
    final x = list.removeAt(a);
    list.insert(b, x);
    await _guard(() => TaskService.saveNoticeOrder(list), '');
  }

  Future<void> _editNotice(TaskNotice? old) async {
    final r = await showDialog<TaskNotice>(
      context: context,
      builder: (_) => _NoticeDialog(
        notice: old ??
            TaskNotice(
              id: TaskService.newNoticeId(),
              text: '',
              order: (_notices == null || _notices!.isEmpty) ? 0 : _notices!.map((e) => e.order).reduce((x, y) => x > y ? x : y) + 1, // 맨 아래에
            ),
        shifts: _shifts ?? const [],
      ),
    );
    if (r != null) await _guard(() => TaskService.saveNotice(r), old == null ? '공지를 올렸어요.' : '저장했어요.');
  }

  Future<void> _deleteNotice(TaskNotice n) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('공지를 지울까요?', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Text(n.text, maxLines: 4, overflow: TextOverflow.ellipsis),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: kAdminDanger),
            child: const Text('지우기'),
          ),
        ],
      ),
    );
    if (ok == true) await _guard(() => TaskService.deleteNotice(n.id), '공지를 지웠어요.');
  }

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
      builder: (context, snap) => PeriodLogsBuilder(
        shifts: shown,
        date: date,
        logs: snap.data ?? const <TaskLog>[],
        builder: (context, merged) {
        final logs = snap.data ?? const <TaskLog>[];
        // 241차: 고른 날 요약 (보이는 타임 기준)
        var total = 0, done = 0;
        for (final s in shown) {
          final sv = s.forDate(date);
          final d = TaskService.latestDoneIn(merged, sv, date);
          total += sv.tasks.length;
          done += sv.tasks.where((t) => d.containsKey(t.id)).length;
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
                AdminToolGroup(children: [AdminToolButton(icon: Icons.today_rounded, label: '오늘로', onPressed: () => setState(() => _day = _todayKst()))]),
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
                action: AdminPrimaryButton(icon: Icons.add, label: '타임 만들러 가기', onPressed: () => setState(() => _tab = 1)),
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
            for (final s in shown) _shiftBoard(s, merged, date),
          ],
        ]);
        },
      ),
    );
  }

  Widget _shiftBoard(TaskShift s, List<TaskLog> logs, String date) {
    s = s.forDate(date);
    final done = TaskService.latestDoneIn(logs, s, date);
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
        AdminPrimaryButton(
          icon: Icons.add,
          label: '타임 추가',
          onPressed: shifts.length >= TaskService.maxShifts ? null : () => _editShift(null, shifts.length),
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
      // 376차: 왼쪽 손잡이(⋮⋮)를 끌어서 타임 순서 바꾸기 — 바로 저장
      ReorderableListView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        itemCount: shifts.length,
        onReorderItem: (from, to) => _reorderShifts(shifts, from, to),
        itemBuilder: (context, i) => KeyedSubtree(key: ValueKey(shifts[i].id), child: _shiftCard(shifts, i)),
      ),
    ]);
  }

  Widget _shiftCard(List<TaskShift> shifts, int i) {
    final s = shifts[i];
    return _card(
      padding: const EdgeInsets.fromLTRB(22, 18, 14, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          ReorderableDragStartListener(
            index: i,
            child: const MouseRegion(
              cursor: SystemMouseCursors.grab,
              child: Tooltip(
                message: '끌어서 순서 바꾸기',
                child: Padding(padding: EdgeInsets.only(right: 8, top: 8, bottom: 8), child: Icon(Icons.drag_indicator_rounded, color: kAdminMuted)),
              ),
            ),
          ),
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
          // 376차: 휴지통 대신 글자 버튼 — 타임 지우기는 [타임 수정] 창 안으로 옮김
          AdminToolGroup(children: [
            AdminToolButton(icon: Icons.edit_outlined, label: '타임 수정', onPressed: () => _editShift(s, i)),
            AdminToolButton(
              icon: Icons.delete_sweep_outlined,
              label: '업무 전체 지우기',
              color: kAdminDanger,
              onPressed: s.tasks.isEmpty ? null : () => _clearTasks(s),
            ),
          ]),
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
                    AdminBadge(s.tasks[j].isCustom ? s.tasks[j].kindLabel : _kinds.labelOf(s.tasks[j].kind), color: _kindColor(s.tasks[j].kind)),
                    if (s.tasks[j].periodic) AdminBadge(s.tasks[j].periodLabel, color: kAdminInfo, icon: Icons.date_range_outlined),
                    if (s.tasks[j].weekdays.isNotEmpty)
                      AdminBadge('${[for (final d in s.tasks[j].weekdays) TaskShift.dayNames[d - 1]].join('·')}요일만', color: kAdminInfo, icon: Icons.event_repeat_outlined),
                    if (!s.tasks[j].repeat)
                      s.tasks[j].expiredOn(dateKey(_todayKst()))
                          ? const AdminBadge('기간 지남 · 패드에서 사라짐 (지워도 돼요)', color: kAdminMuted, icon: Icons.history_toggle_off_rounded)
                          : AdminBadge('이번만${s.tasks[j].lastDate == null ? '' : ' (~${int.parse(s.tasks[j].lastDate!.substring(5, 7))}/${int.parse(s.tasks[j].lastDate!.substring(8, 10))})'}', color: kAdminWarn, icon: Icons.looks_one_outlined),
                    if (s.tasks[j].isCustom && s.tasks[j].notify) const AdminBadge('사장님 알림', color: kAdminWarn, icon: Icons.notifications_active_outlined),
                    if (s.tasks[j].linksStock)
                      AdminBadge('재고 ${s.tasks[j].stockName} ${s.tasks[j].stockMode == 'set' ? '수량으로' : '빼기'}',
                          color: kAdminOk, icon: Icons.inventory_2_outlined),
                    if (s.tasks[j].kind == TaskKind.expiry && s.tasks[j].portions.isNotEmpty)
                      AdminBadge('재고 ${s.tasks[j].portions.length}곳 ${s.tasks[j].stockMode == 'add' ? '더하기' : '수량으로'}',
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
        Align(
          alignment: Alignment.centerLeft,
          child: AdminToolGroup(children: [
            AdminToolButton(
              icon: Icons.add_circle_outline_rounded,
              label: '할 일 추가',
              onPressed: s.tasks.length >= TaskService.maxTasks ? null : () => _editTask(s, null),
            ),
            AdminToolButton(
              icon: Icons.move_down_rounded,
              label: '다른 타임에서 가져오기',
              onPressed: s.tasks.length >= TaskService.maxTasks || (_shifts ?? const <TaskShift>[]).where((o) => o.id != s.id && o.tasks.isNotEmpty).isEmpty
                  ? null
                  : () => _importTasks(s),
            ),
          ]),
        ),
      ]),
    );
  }

  // 241차: 완료 유형마다 색
  static Color _kindColor(String kind) => switch (kind) {
        TaskKind.confirm => kAdminInfo,
        TaskKind.number => const Color(0xFF7B4FC9),
        TaskKind.expiry => kAdminWarn,
        TaskKind.custom => kAdminAccent,
        _ => kAdminMuted,
      };

  // 241차: 할 일 아래 작은 설명 (확인 문구·질문·소분 품목·메모)
  static String _taskDetail(TaskItem t) => [
        if (t.kind == TaskKind.confirm) '"${t.confirmShown}"',
        if (t.kind == TaskKind.number) '"${t.questionShown}"${t.unit.isEmpty ? '' : ' (${t.unit})'}',
        if (t.kind == TaskKind.expiry && t.products.isNotEmpty) t.products.join(', '),
        if (t.isCustom && t.fields.isNotEmpty) t.fields.map((f) => f.label).join(' · '),
        if (t.memo.isNotEmpty) t.memo,
      ].join(' · ');

  Future<void> _reorderShifts(List<TaskShift> shifts, int a, int b) async {
    if (a == b) return;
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

  /// 376차: 지우기 전 확인 창 한 번 — 업무 전체 지우기·타임 지우기가 같이 씀
  Future<bool> _confirmDanger({required String notice, required String button}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => ToolDialogShell(
        icon: Icons.delete_outline_rounded,
        title: '정말 삭제하시겠습니까?',
        width: 440,
        children: [ToolNotice(text: notice, kind: ToolNoticeKind.warn)],
        actions: [
          ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(ctx, false)),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: kAdminDanger,
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 22),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: Text(button, style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _clearTasks(TaskShift s) async {
    final ok = await _confirmDanger(
      notice: "'${s.name}' 타임의 할 일 ${s.tasks.length}개가 전부 지워져요. 타임은 그대로 남고, 지난 완료 기록도 남아요. 되돌릴 수 없어요.",
      button: '전부 지우기',
    );
    if (ok) await _guard(() => TaskService.saveShift(s.copyWith(tasks: const [])), '업무를 전부 지웠어요.');
  }

  Future<bool> _confirmDeleteShift(TaskShift s) => _confirmDanger(
        notice: "'${s.name}' 타임과 할 일 ${s.tasks.length}개가 같이 지워져요. 지난 완료 기록은 남아요. 되돌릴 수 없어요.",
        button: '타임 지우기',
      );

  Future<void> _editShift(TaskShift? old, int order) async {
    final r = await showDialog<Object>(
      context: context,
      builder: (_) => _ShiftDialog(
        shift: old ?? TaskShift(id: TaskService.newId(), name: '', days: const [6, 7], start: '11:00', end: '17:00', order: order),
        onDelete: old == null ? null : () => _confirmDeleteShift(old),
      ),
    );
    if (r is TaskShift) {
      await _guard(() => TaskService.saveShift(r), old == null ? '타임을 만들었어요. 이제 할 일을 추가해 주세요.' : '저장했어요.');
    } else if (r == _ShiftDialog.deleteResult && old != null) {
      await _guard(() => TaskService.deleteShift(old.id), '타임을 지웠어요.');
    }
  }

  /// 366차: 다른 타임의 할 일을 이 타임으로 — 옮기기(원래 타임에서 사라짐, 같은 할 일이라 주기 완료도 이어짐) 또는 복사(둘 다 남음, 따로 완료)
  Future<void> _importTasks(TaskShift target) async {
    final shifts = _shifts ?? const <TaskShift>[];
    final others = [for (final o in shifts) if (o.id != target.id && o.tasks.isNotEmpty) o];
    final r = await showDialog<_ImportPick>(
      context: context,
      builder: (_) => _ImportTasksDialog(target: target, others: others, room: TaskService.maxTasks - target.tasks.length),
    );
    if (r == null || r.picks.isEmpty) return;
    await _guard(() async {
      final added = [
        for (final list in r.picks.values)
          for (final t in list) r.move ? t : t.copyWith(id: TaskService.newId()),
      ];
      // 먼저 이 타임에 넣고, 그다음 원래 타임에서 뺌 (중간에 끊겨도 할 일이 사라지지는 않게)
      await TaskService.saveShift(target.copyWith(tasks: [...target.tasks, ...added]));
      if (r.move) {
        for (final o in others) {
          final ids = {for (final t in r.picks[o.id] ?? const <TaskItem>[]) t.id};
          if (ids.isEmpty) continue;
          await TaskService.saveShift(o.copyWith(tasks: [for (final t in o.tasks) if (!ids.contains(t.id)) t]));
        }
      }
    }, r.move ? '${r.count}개를 \'${target.name}\' 타임으로 옮겼어요.' : '${r.count}개를 \'${target.name}\' 타임에 복사했어요.');
  }

  Future<void> _editTask(TaskShift s, int? index) async {
    final t = await showDialog<TaskItem>(
      context: context,
      builder: (_) => _TaskDialog(
        task: index == null ? TaskItem(id: TaskService.newId(), title: '') : s.tasks[index],
        config: _kinds,
        onConfig: (c) async {
          await TaskService.saveKinds(c);
          if (mounted) setState(() => _kinds = c);
        },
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
    // 363차: 연타·반복 읽기 막기 (CsvReadGuard)
    final (gFrom, gTo) = _range;
    final gKey = '${dateKey(gFrom)}-${dateKey(gTo)}';
    if (CsvReadGuard.justDownloaded('tasks', gKey)) return _toast('방금 내려받았어요. 같은 파일이 또 받아지지 않게 10초 동안은 다시 안 받아요.');
    setState(() => _downloading = true);
    try {
      final (from, to) = (gFrom, gTo);
      final list = await CsvReadGuard.load('tasks', gKey, () => TaskService.range(dateKey(from), dateKey(to)),
          until: to.add(const Duration(days: 1))); // to는 마지막 날짜(포함)
      final ok = await downloadTextFile(
        csvFileName('업무기록', StoreScope.isSet ? StoreScope.id : 'store',
            from.subtract(const Duration(hours: 9)), to.subtract(const Duration(hours: 9))),
        TaskService.csv(list),
      );
      if (ok) CsvReadGuard.markDownloaded('tasks', gKey);
      _toast(!ok
          ? '내려받지 못했어요.'
          : list.isEmpty
              ? '그 기간에는 기록이 없어요. (빈 파일을 내려받았어요)'
              : '${list.length}건을 내려받았어요.${list.length >= TaskService.csvLimit ? ' (한 번에 ${TaskService.csvLimit}건까지 — 기간을 나눠 주세요)' : ''}');
    } catch (e) {
      _toast(e is CsvReadLimit ? e.message : '기록을 읽지 못했어요: $e');
    }
    if (mounted) setState(() => _downloading = false);
  }

  Widget _csvTab() {
    final (from, to) = _range;
    Widget chip(String key, String label) => ToolChip(
          label: label,
          selected: _preset == key,
          onTap: () async {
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
            AdminPrimaryButton(
              icon: Icons.download_rounded,
              label: _downloading ? '내려받는 중…' : 'CSV 내려받기',
              onPressed: _downloading ? null : _download,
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
  int _tab = 0; // 0 현황 · 1 타임·할 일 · 2 공지(414차) · 3 기록 (256차: 직원은 '직원 관리' 화면으로)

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
                            AdminTab(Icons.campaign_outlined, '공지', count: _notices?.length),
                            const AdminTab(Icons.download_rounded, '기록'),
                          ],
                          selected: _tab,
                          onChanged: (i) => setState(() => _tab = i),
                        ),
                        Expanded(
                          child: switch (_tab) {
                            0 => _boardTab(),
                            1 => _shiftsTab(),
                            2 => _noticesTab(),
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
  const _ShiftDialog({required this.shift, this.onDelete});
  final TaskShift shift;
  /// 376차: 있으면 [타임 지우기] 버튼이 보임 — 확인 창을 거쳐 true면 창을 닫으며 deleteResult를 돌려줌
  final Future<bool> Function()? onDelete;
  static const deleteResult = 'delete-shift';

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
    Widget quick(String label, Set<int> d) => ToolChip(label: label, selected: false, icon: Icons.bolt_rounded, onTap: () => setState(() => _days = {...d}));
    Widget timeBtn(String v, bool start) => OutlinedButton.icon(
          onPressed: () => _pick(start),
          icon: const Icon(Icons.schedule, size: 18),
          label: Text(v, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 48),
            foregroundColor: kAdminAccent,
            side: const BorderSide(color: kAdminBorder),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        );
    return ToolDialogShell(
      icon: Icons.schedule_rounded,
      title: widget.shift.name.isEmpty ? '타임 추가' : '타임 수정',
      subtitle: '알바 타임의 이름·요일·시간을 정해요.',
      width: 480,
      children: [
        const ToolFieldLabel('타임 이름'),
        TextField(controller: _name, maxLength: 30, decoration: toolInput(hint: '예: 주말 오픈').copyWith(counterText: '')),
        const SizedBox(height: 16),
        const ToolFieldLabel('요일'),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (var d = 1; d <= 7; d++)
            ToolChip(
              label: TaskShift.dayNames[d - 1],
              selected: _days.contains(d),
              onTap: () => setState(() => _days.contains(d) ? _days.remove(d) : _days.add(d)),
            ),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 6, children: [
          quick('평일', {1, 2, 3, 4, 5}),
          quick('주말', {6, 7}),
          quick('매일', {1, 2, 3, 4, 5, 6, 7}),
        ]),
        const SizedBox(height: 16),
        const ToolFieldLabel('시간'),
        Row(children: [
          timeBtn(_start, true),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 12), child: Text('~', style: TextStyle(fontSize: 18, color: kAdminMuted))),
          timeBtn(_end, false),
        ]),
        if (TaskShift.minutes(_end) <= TaskShift.minutes(_start))
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: ToolNotice(text: '끝 시각이 시작보다 빨라서 다음 날까지 이어지는 타임이에요. (기록은 시작한 날짜로)'),
          ),
        if (_error != null) ToolNotice(text: _error!, kind: ToolNoticeKind.danger),
      ],
      actions: [
        if (widget.onDelete != null)
          TextButton(
            onPressed: () async {
              if (await widget.onDelete!() && mounted) Navigator.pop(context, _ShiftDialog.deleteResult);
            },
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 18),
              foregroundColor: kAdminDanger,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text('타임 지우기', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(context)),
        ToolDialogButton(
          label: '저장',
          primary: true,
          onPressed: () {
            final name = _name.text.trim();
            if (name.isEmpty) return setState(() => _error = '타임 이름을 써 주세요.');
            if (_days.isEmpty) return setState(() => _error = '요일을 하나 이상 골라 주세요.');
            if (_start == _end) return setState(() => _error = '시작과 끝 시각이 같아요.');
            Navigator.pop(context, widget.shift.copyWith(name: name, days: _days.toList()..sort(), start: _start, end: _end));
          },
        ),
      ],
    );
  }
}

/// 317차: 할 일 추가 창의 유형 카드 한 장
/// 366차: 다른 타임에서 가져오기 — 고른 할 일(타임 ID → 할 일들)과 옮기기/복사
class _ImportPick {
  final bool move;
  final Map<String, List<TaskItem>> picks;
  const _ImportPick(this.move, this.picks);
  int get count => picks.values.fold(0, (a, b) => a + b.length);
}

class _ImportTasksDialog extends StatefulWidget {
  final TaskShift target;
  final List<TaskShift> others;
  final int room; // 이 타임에 더 넣을 수 있는 개수
  const _ImportTasksDialog({required this.target, required this.others, required this.room});

  @override
  State<_ImportTasksDialog> createState() => _ImportTasksDialogState();
}

class _ImportTasksDialogState extends State<_ImportTasksDialog> {
  bool _move = true;
  final Set<String> _sel = {}; // '타임ID|할일ID'

  @override
  Widget build(BuildContext context) {
    return ToolDialogShell(
      icon: Icons.move_down_rounded,
      title: '\'${widget.target.name}\' 타임으로 가져오기',
      subtitle: '가져올 할 일을 골라 주세요. (최대 ${widget.room}개 더 넣을 수 있어요)',
      width: 560,
      children: [
        ToolSegment<bool>(
          value: _move,
          onChanged: (v) => setState(() => _move = v),
          options: const [(true, '옮기기', null), (false, '복사', null)],
        ),
        const SizedBox(height: 6),
        Text(
          _move
              ? '원래 타임에서는 사라지고 이 타임으로 이사해요. 이미 한 완료 기록과 이번 주 완료도 그대로 이어져요.'
              : '원래 타임에도 남고, 이 타임에 같은 할 일이 하나 더 생겨요. 완료는 따로따로 해요.',
          style: const TextStyle(fontSize: 12.5, color: kAdminMuted, height: 1.4),
        ),
        const SizedBox(height: 10),
        for (final o in widget.others) ...[
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 2),
            child: Text('${o.name}  ${o.start}~${o.end}', style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
          for (final t in o.tasks)
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _sel.contains('${o.id}|${t.id}'),
              onChanged: (v) => setState(() {
                final k = '${o.id}|${t.id}';
                if (v == true) {
                  if (_sel.length < widget.room) _sel.add(k);
                } else {
                  _sel.remove(k);
                }
              }),
              title: Text(t.title, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(
                [if (t.periodic) t.periodLabel, _AdminTasksScreenState._taskDetail(t)].where((e) => e.isNotEmpty).join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      ],
      actions: [
        ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(context)),
        ToolDialogButton(
          label: _sel.isEmpty ? '고르세요' : (_move ? '${_sel.length}개 옮기기' : '${_sel.length}개 복사'),
          primary: true,
          onPressed: _sel.isEmpty
              ? null
              : () {
                  final picks = <String, List<TaskItem>>{};
                  for (final o in widget.others) {
                    final list = [for (final t in o.tasks) if (_sel.contains('${o.id}|${t.id}')) t];
                    if (list.isNotEmpty) picks[o.id] = list;
                  }
                  Navigator.pop(context, _ImportPick(_move, picks));
                },
        ),
      ],
    );
  }
}

class _KindEntry {
  final String kind; // plain·confirm·number·expiry·custom
  final String typeId; // custom일 때만
  final String label;
  final String help;
  final IconData icon;
  const _KindEntry(this.kind, this.typeId, this.label, this.help, this.icon);
}

/// 할 일 만들기·고치기
class _TaskDialog extends StatefulWidget {
  const _TaskDialog({required this.task, required this.config, required this.onConfig});
  final TaskItem task;
  final TaskKindConfig config;
  final Future<void> Function(TaskKindConfig) onConfig; // 완료 유형 관리에서 저장

  @override
  State<_TaskDialog> createState() => _TaskDialogState();
}

/// 314차: 소분 품목 한 줄(이름 + 이은 재고 품목)
class _PortionDraft {
  _PortionDraft({String name = '', this.stockId = '', this.stockName = ''}) : name = TextEditingController(text: name);
  final TextEditingController name;
  String stockId;
  String stockName;
}

class _TaskDialogState extends State<_TaskDialog> {
  late final _title = TextEditingController(text: widget.task.title);
  late final _memo = TextEditingController(text: widget.task.memo);
  late final _confirm = TextEditingController(text: widget.task.confirmText);
  late final _question = TextEditingController(text: widget.task.question);
  late final _unit = TextEditingController(text: widget.task.unit);
  late String _period = widget.task.period; // 366차: 매일 | 이번 주 안에 | N일 안에
  late final _periodDays = TextEditingController(text: '${widget.task.periodDays}');
  late final Set<int> _weekdays = {...widget.task.weekdays}; // 368차: 이 요일에만 나옴 (비면 타임의 모든 요일)
  late bool _repeat = widget.task.repeat; // 368차: false = 이번만(지금부터 한 번의 주기 동안만)
  late String _kind = widget.task.kind;
  late String _typeId = widget.task.typeId; // 317차: kind == custom 일 때 고른 직접 만든 유형
  late TaskKindConfig _config = widget.config;
  String? _error;
  // 239차: 숫자 입력 → 재고 품목 잇기 (재고관리를 쓰는 매장만 — 못 읽으면 칸을 숨김)
  late String _stockId = widget.task.stockItemId;
  late String _stockName = widget.task.stockName;
  late String _stockMode = widget.task.stockMode == 'set' ? 'set' : 'use';
  // 314차: 소분 품목마다 재고 품목 잇기 + 재고 반영 방식(더하기 / 지금 수량으로)
  late final List<_PortionDraft> _portions = [
    for (final p in widget.task.products)
      _PortionDraft(name: p, stockId: widget.task.portionFor(p)?.stockItemId ?? '', stockName: widget.task.portionFor(p)?.stockName ?? ''),
  ];
  late String _portionMode = widget.task.kind == TaskKind.expiry && widget.task.stockMode == 'add' ? 'add' : 'set';
  late final Future<List<StockItem>> _stockItems = StockService.loadItems(activeOnly: true);

  @override
  void dispose() {
    for (final c in [_title, _memo, _confirm, _question, _unit, _periodDays]) {
      c.dispose();
    }
    for (final d in _portions) {
      d.name.dispose();
    }
    super.dispose();
  }

  /// 317차: 카드로 보일 유형 — 켜 둔 기본 유형 + 직접 만든 유형 (이미 고른 숨긴 유형·지운 유형도 고치는 동안은 보임)
  List<_KindEntry> _entries() {
    final out = <_KindEntry>[];
    for (final k in TaskKind.all) {
      if (_config.hidden.contains(k) && !(_kind == k)) continue;
      out.add(_KindEntry(k, '', _config.labelOf(k), TaskKind.help[k]!, kTaskKindBuiltinIcons[k]!));
    }
    for (final c in _config.custom) {
      out.add(_KindEntry(TaskKind.custom, c.id, c.label, c.help.isNotEmpty ? c.help : '입력 ${c.fields.length}칸${c.notify ? ' · 사장님 알림' : ''}', taskTypeIcon(c.icon)));
    }
    if (_kind == TaskKind.custom && !_config.custom.any((c) => c.id == _typeId)) {
      final t = widget.task;
      out.add(_KindEntry(TaskKind.custom, _typeId, t.kindLabel, '지워진 유형 — 이 할 일에 저장된 내용 그대로', taskTypeIcon(t.typeIcon)));
    }
    return out;
  }

  /// 완료 유형 카드 하나 — 고르면 남색 테두리 + 체크
  Widget _kindCard(_KindEntry e) {
    final on = _kind == e.kind && _typeId == e.typeId;
    return Expanded(
      child: Material(
        color: on ? kAdminAccentSoft : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: on ? kAdminAccent : kAdminBorder, width: on ? 1.5 : 1),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => setState(() {
            _kind = e.kind;
            _typeId = e.typeId;
          }),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(e.icon, size: 20, color: on ? kAdminAccent : kAdminMuted),
              const SizedBox(height: 8),
              Text(e.label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              const SizedBox(height: 3),
              Text(e.help, style: const TextStyle(fontSize: 12, color: kAdminMuted, height: 1.4)),
            ]),
          ),
        ),
      ),
    );
  }

  /// 2칸씩 줄을 지어 카드를 보임 (최대 8개 = 4줄)
  Widget _kindCards() {
    final list = _entries();
    return Column(children: [
      for (var i = 0; i < list.length; i += 2)
        Padding(
          padding: EdgeInsets.only(bottom: i + 2 < list.length ? 10 : 0),
          child: IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _kindCard(list[i]),
              const SizedBox(width: 10),
              if (i + 1 < list.length) _kindCard(list[i + 1]) else const Expanded(child: SizedBox()),
            ]),
          ),
        ),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          onPressed: _manageKinds,
          icon: const Icon(Icons.dashboard_customize_outlined, size: 18),
          label: Text('완료 유형 관리 (${_config.visibleCount}/${TaskKindConfig.maxVisible})'),
        ),
      ),
    ]);
  }

  Future<void> _manageKinds() async {
    final c = await showTaskKindManager(context, _config);
    if (c == null || !mounted) return;
    try {
      await widget.onConfig(c);
    } catch (e) {
      if (mounted) setState(() => _error = '유형 설정을 저장하지 못했어요: $e');
      return;
    }
    if (!mounted) return;
    setState(() {
      _config = c;
      _error = null;
      // 고르고 있던 유형이 지워졌거나 숨겨졌으면 그대로 두고(저장된 내용으로 고칠 수 있게) 카드 목록만 바뀜
    });
  }

  /// 직접 만든 유형을 고른 때의 안내 상자
  Widget _customPanel() {
    final t = _config.typeById(_typeId);
    final fields = t?.fields ?? widget.task.fields;
    final notify = t?.notify ?? widget.task.notify;
    return _panel('${t?.label ?? widget.task.kindLabel} 설정', [
      if (fields.isEmpty) const Text('입력 칸 없이 [완료]만 누르면 돼요.', style: TextStyle(fontSize: 13, color: kAdminMuted)),
      for (final f in fields)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(children: [
            const Icon(Icons.subdirectory_arrow_right_rounded, size: 16, color: kAdminMuted),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '${f.label} — ${TaskField.typeNames[f.type]}${f.unit.isEmpty ? '' : ' (${f.unit})'}${f.stockItemId.isNotEmpty ? ' · 재고 ${f.stockName}' : ''}',
                style: const TextStyle(fontSize: 13),
              ),
            ),
          ]),
        ),
      if (notify)
        const Padding(
          padding: EdgeInsets.only(top: 4),
          child: Text('완료하면 사장님 폰에 알림이 가요.', style: TextStyle(fontSize: 13, color: kAdminWarn, fontWeight: FontWeight.w700)),
        ),
      const SizedBox(height: 6),
      const Text('입력 칸·알림은 [완료 유형 관리]에서 고쳐요. 고친 뒤에는 이 할 일을 다시 저장해야 반영돼요.', style: TextStyle(fontSize: 12, color: kAdminMuted, height: 1.4)),
    ]);
  }

  /// 고른 유형의 자세한 설정 칸 묶음
  Widget _panel(String title, List<Widget> children) => Container(
        margin: const EdgeInsets.only(top: 14),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: kAdminBorder)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: kAdminMuted)),
          const SizedBox(height: 12),
          ...children,
        ]),
      );

  Future<void> _pickNumberStock(List<StockItem> items) async {
    final r = await pickStockItem(context, items, selectedId: _stockId, allowNone: true, title: '이을 재고 품목');
    if (r == null || !mounted) return;
    setState(() {
      _stockId = r.item?.id ?? '';
      _stockName = r.item?.name ?? '';
      final unit = r.item?.unit;
      if (unit != null && unit.isNotEmpty && _unit.text.trim().isEmpty) _unit.text = unit;
    });
  }

  Future<void> _pickPortionStock(_PortionDraft d, List<StockItem> items) async {
    final r = await pickStockItem(context, items, selectedId: d.stockId, allowNone: true, title: '이 소분 품목의 재고');
    if (r == null || !mounted) return;
    setState(() {
      d.stockId = r.item?.id ?? '';
      d.stockName = r.item?.name ?? '';
      if (d.name.text.trim().isEmpty && r.item != null) d.name.text = r.item!.name;
    });
  }

  // 239차 + 314차: 숫자 입력 → 재고 품목 잇기 (검색해서 고름)
  Widget _stockLink() => FutureBuilder<List<StockItem>>(
        future: _stockItems,
        builder: (context, snap) {
          if (snap.hasError) {
            return const Text('재고관리를 켜면 이 숫자로 재고를 바로 바꿀 수 있어요.', style: TextStyle(fontSize: 12, color: Colors.black45));
          }
          if (!snap.hasData) return const SizedBox(height: 4);
          final items = snap.data!;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const ToolFieldLabel('재고 품목 잇기 (선택)'),
            StockPickField(
              label: '재고 품목',
              name: _stockName,
              placeholder: '잇지 않음 — 기록만 (눌러서 찾기)',
              onTap: () => _pickNumberStock(items),
              onClear: () => setState(() {
                _stockId = '';
                _stockName = '';
              }),
            ),
            if (_stockId.isNotEmpty) ...[
              const SizedBox(height: 10),
              ToolSegment<String>(
                value: _stockMode,
                onChanged: (v) => setState(() => _stockMode = v),
                options: const [('use', '쓴 만큼 재고에서 빼기', null), ('set', '그 숫자를 지금 수량으로', null)],
              ),
            ],
          ]);
        },
      );

  // 314차: 소분 품목 목록 — 품목마다 재고 품목을 이을 수 있음
  Widget _portionEditor() => FutureBuilder<List<StockItem>>(
        future: _stockItems,
        builder: (context, snap) {
          final items = snap.data; // null = 아직 읽는 중이거나 재고관리를 안 씀
          final linked = _portions.any((d) => d.stockId.isNotEmpty);
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const ToolFieldLabel('소분 품목 (선택)'),
            if (_portions.isEmpty)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text('적어 두면 패드에서 목록에서 고르기만 하면 돼요. 안 적으면 패드에서 직접 써요.', style: TextStyle(fontSize: 12.5, color: kAdminMuted)),
              ),
            for (final d in _portions)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(children: [
                  Expanded(
                    flex: 5,
                    child: TextField(controller: d.name, maxLength: 30, decoration: toolInput(hint: '품목 이름 (예: 바닐라 시럽)').copyWith(counterText: '')),
                  ),
                  if (items != null) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 5,
                      child: StockPickField(
                        label: '',
                        dense: true,
                        name: d.stockName,
                        placeholder: '재고 잇기 (선택)',
                        onTap: () => _pickPortionStock(d, items),
                        onClear: () => setState(() {
                          d.stockId = '';
                          d.stockName = '';
                        }),
                      ),
                    ),
                  ],
                  IconButton(
                    tooltip: '이 품목 빼기',
                    onPressed: () => setState(() => _portions.remove(d)),
                    icon: const Icon(Icons.close, size: 18, color: Colors.black38),
                  ),
                ]),
              ),
            if (_portions.length < 20)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() => _portions.add(_PortionDraft())),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('품목 추가'),
                ),
              ),
            if (snap.hasError)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text('재고관리를 켜면 소분한 수를 재고에도 바로 넣을 수 있어요.', style: TextStyle(fontSize: 12, color: Colors.black45)),
              ),
            if (linked) ...[
              const SizedBox(height: 8),
              const ToolFieldLabel('재고 수는 이렇게 넣어요'),
              ToolSegment<String>(
                value: _portionMode,
                onChanged: (v) => setState(() => _portionMode = v),
                options: const [('set', '입력한 수를 지금 재고로', null), ('add', '소분한 수만큼 재고에 더하기', null)],
              ),
              const SizedBox(height: 6),
              Text(
                _portionMode == 'add'
                    ? '패드에서 소분을 완료할 때 만든 개수를 적으면 그만큼 재고가 늘어요. 유통기한도 같이 저장돼요.'
                    : '패드에서 소분을 완료할 때 지금 남은 재고 수를 적으면 재고가 그 수로 바뀌어요. 유통기한도 같이 저장돼요.',
                style: const TextStyle(fontSize: 12.5, color: kAdminMuted, height: 1.4),
              ),
            ],
          ]);
        },
      );

  void _save() {
    final title = _title.text.trim();
    final type = _kind == TaskKind.custom ? _config.typeById(_typeId) : null;
    if (title.isEmpty) return setState(() => _error = '할 일을 써 주세요.');
    final drafts = [for (final d in _portions) if (d.name.text.trim().isNotEmpty) d];
    final names = drafts.map((d) => d.name.text.trim()).toList();
    if (_kind == TaskKind.expiry && names.toSet().length != names.length) return setState(() => _error = '같은 소분 품목 이름이 두 번 있어요.');
    final days = int.tryParse(_periodDays.text.trim());
    // 368차: '이번만'은 저장한 날부터 세기 시작 (이미 이번만이고 주기가 안 바뀌었으면 처음 날짜 그대로)
    final kNow = kst(DateTime.now());
    final todayKey = dateKey(DateTime.utc(kNow.year, kNow.month, kNow.day));
    final keepStart = !widget.task.repeat &&
        widget.task.startDate.isNotEmpty &&
        widget.task.period == _period &&
        (_period != TaskPeriod.days || widget.task.periodDays == days);
    final startDate = keepStart ? widget.task.startDate : todayKey;
    if (_period == TaskPeriod.days && (days == null || days < TaskPeriod.minDays || days > TaskPeriod.maxDays)) {
      return setState(() => _error = '며칠 안에 할지 ${TaskPeriod.minDays}~${TaskPeriod.maxDays} 사이 숫자로 써 주세요.');
    }
    Navigator.pop(
      context,
      widget.task.copyWith(
        title: title,
        memo: _memo.text.trim(),
        kind: _kind,
        typeId: _kind == TaskKind.custom ? _typeId : '',
        typeLabel: type?.label ?? (_kind == TaskKind.custom ? widget.task.typeLabel : ''),
        typeIcon: type?.icon ?? widget.task.typeIcon,
        fields: _kind == TaskKind.custom ? (type?.fields ?? widget.task.fields) : const [],
        notify: _kind == TaskKind.custom ? (type?.notify ?? widget.task.notify) : false,
        period: _period,
        periodDays: _period == TaskPeriod.days ? days! : widget.task.periodDays,
        weekdays: _repeat ? (_weekdays.toList()..sort()) : const <int>[],
        repeat: _repeat,
        startDate: _repeat ? '' : startDate,
        confirmText: _confirm.text.trim(),
        question: _question.text.trim(),
        unit: _unit.text.trim(),
        products: names.take(20).toList(),
        stockItemId: _kind == TaskKind.number ? _stockId : '',
        stockName: _kind == TaskKind.number ? _stockName : '',
        stockMode: _kind == TaskKind.expiry ? _portionMode : _stockMode,
        portions: _kind == TaskKind.expiry
            ? [for (final d in drafts.take(20)) if (d.stockId.isNotEmpty) PortionLink(d.name.text.trim(), d.stockId, d.stockName)]
            : const [],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    InputDecoration deco(String hint) => toolInput(hint: hint).copyWith(counterText: '');
    return ToolDialogShell(
      icon: Icons.checklist_rounded,
      title: widget.task.title.isEmpty ? '할 일 추가' : '할 일 수정',
      subtitle: '타임마다 매장 패드 [업무] 탭에 나와요.',
      width: 580,
      children: [
        const ToolFieldLabel('할 일'),
        TextField(controller: _title, maxLength: 60, decoration: deco('예: 시럽 소분하기')),
        const SizedBox(height: 14),
        const ToolFieldLabel('설명 (선택)'),
        TextField(controller: _memo, maxLength: 100, decoration: deco('예: 냉장고 2번 칸, 소분 통에 날짜 스티커')),
        const SizedBox(height: 14),
        const ToolFieldLabel('반복'),
        ToolSegment<bool>(
          value: _repeat,
          onChanged: (v) => setState(() => _repeat = v),
          options: const [(true, '반복', null), (false, '이번만 (한 번)', null)],
        ),
        const SizedBox(height: 14),
        ToolFieldLabel(_repeat ? '얼마나 자주 해야 하나요?' : '언제까지 하면 되나요?'),
        ToolSegment<String>(
          value: _period,
          onChanged: (v) => setState(() => _period = v),
          options: _repeat
              ? const [(TaskPeriod.day, '매일', null), (TaskPeriod.week, '매주 한 번', null), (TaskPeriod.days, 'N일마다 한 번', null)]
              : const [(TaskPeriod.day, '오늘 하루만', null), (TaskPeriod.week, '이번 주 안에', null), (TaskPeriod.days, 'N일 안에', null)],
        ),
        if (_period == TaskPeriod.days) ...[
          const SizedBox(height: 8),
          Row(children: [
            SizedBox(
              width: 90,
              child: TextField(
                controller: _periodDays,
                keyboardType: TextInputType.number,
                maxLength: 2,
                decoration: deco('예: 3'),
              ),
            ),
            const SizedBox(width: 8),
            Text(_repeat ? '일마다 (오늘 포함)' : '일 안에 (오늘 포함)'),
          ]),
        ],
        const SizedBox(height: 6),
        Text(
          _repeat
              ? switch (_period) {
                  TaskPeriod.week => '매주 월~일 중 아무 때나 한 번 완료하면 그 주는 \'완료\'로 보이고, 다음 월요일에 다시 나와요.',
                  TaskPeriod.days => '한 번 완료하면 오늘 포함 N일 동안 \'완료\'로 보이고, 그 뒤엔 다시 나와요.',
                  _ => '매일 새로 시작해요 — 전날 완료는 이어지지 않아요. 그만하려면 지우세요.',
                }
              : switch (_period) {
                  TaskPeriod.week => '저장한 날이 있는 이번 주(일요일까지)에만 나오고, 지나면 패드에서 사라져요.',
                  TaskPeriod.days => '저장한 날부터 N일 동안만 나오고, 지나면 패드에서 사라져요.',
                  _ => '저장한 날 하루만 나오고, 지나면 패드에서 사라져요.',
                },
          style: const TextStyle(fontSize: 12.5, color: kAdminMuted, height: 1.4),
        ),
        if (_repeat) ...[
          const SizedBox(height: 14),
          const ToolFieldLabel('나오는 요일 (선택)'),
          Wrap(spacing: 8, runSpacing: 6, children: [
            for (var d = 1; d <= 7; d++)
              FilterChip(
                label: Text(TaskShift.dayNames[d - 1]),
                selected: _weekdays.contains(d),
                onSelected: (v) => setState(() => v ? _weekdays.add(d) : _weekdays.remove(d)),
              ),
          ]),
          const SizedBox(height: 4),
          Text(
            _weekdays.isEmpty ? '고르지 않으면 이 타임이 있는 요일마다 나와요.' : '고른 요일에만 나와요. (타임이 없는 요일은 어차피 안 나와요)',
            style: const TextStyle(fontSize: 12.5, color: kAdminMuted, height: 1.4),
          ),
        ],
        const SizedBox(height: 18),
        const ToolFieldLabel('[완료]를 누르면'),
        _kindCards(),
        if (_kind == TaskKind.confirm)
          _panel('확인 문구 설정', [
            const ToolFieldLabel('확인 문구'),
            TextField(controller: _confirm, maxLength: 60, decoration: deco('예: 토스 포스에도 재고를 적었나요?')),
          ]),
        if (_kind == TaskKind.number)
          _panel('숫자 입력 설정', [
            const ToolFieldLabel('질문'),
            TextField(controller: _question, maxLength: 60, decoration: deco('예: 슬리브 몇 개 갈았나요?')),
            const SizedBox(height: 12),
            const ToolFieldLabel('단위 (선택)'),
            TextField(controller: _unit, maxLength: 10, decoration: deco('예: 개')),
            const SizedBox(height: 12),
            _stockLink(),
          ]),
        if (_kind == TaskKind.expiry) _panel('소분 설정', [_portionEditor()]),
        if (_kind == TaskKind.custom) _customPanel(),
        if (_error != null) ...[const SizedBox(height: 12), ToolNotice(text: _error!, kind: ToolNoticeKind.danger)],
      ],
      actions: [
        ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(context)),
        ToolDialogButton(label: '저장', primary: true, onPressed: _save),
      ],
    );
  }
}

/// 414차: 공지 쓰기·고치기 — 모든 알바(공통) 또는 고른 타임에만
class _NoticeDialog extends StatefulWidget {
  final TaskNotice notice;
  final List<TaskShift> shifts;
  const _NoticeDialog({required this.notice, required this.shifts});

  @override
  State<_NoticeDialog> createState() => _NoticeDialogState();
}

class _NoticeDialogState extends State<_NoticeDialog> {
  late final _text = TextEditingController(text: widget.notice.text);
  late bool _all = widget.notice.shiftIds.isEmpty;
  late final Set<String> _ids = {for (final s in widget.shifts) if (widget.notice.shiftIds.contains(s.id)) s.id};
  late String _until = widget.notice.until; // 'YYYY-MM-DD' (빈 글자 = 끝나는 날 없음)
  String? _error;

  static String _fmt(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _pickUntil() async {
    final today = dateKey(kst(DateTime.now()));
    final base = DateTime.tryParse(_until.isEmpty ? today : _until) ?? DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: base,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1095)),
      helpText: '이 날짜까지 보여요',
    );
    if (d != null) setState(() => _until = _fmt(d));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ToolDialogShell(
      icon: Icons.campaign_outlined,
      title: widget.notice.text.isEmpty ? '공지 추가' : '공지 수정',
      subtitle: '알바에게 전할 말을 적고, 누구에게 보일지 골라요.',
      width: 520,
      children: [
        const ToolFieldLabel('공지 내용'),
        TextField(
          controller: _text,
          maxLength: TaskNotice.maxBody,
          minLines: 3,
          maxLines: 6,
          decoration: toolInput(hint: '예: 오늘부터 마감 때 쓰레기 분리배출을 꼭 확인해 주세요'),
        ),
        const SizedBox(height: 16),
        const ToolFieldLabel('누구에게 보일까요?'),
        Wrap(spacing: 6, runSpacing: 6, children: [
          ToolChip(label: '모든 알바(공통)', selected: _all, icon: Icons.groups_rounded, onTap: () => setState(() => _all = true)),
          for (final s in widget.shifts)
            ToolChip(
              label: s.name,
              selected: !_all && _ids.contains(s.id),
              onTap: () => setState(() {
                _all = false;
                _ids.contains(s.id) ? _ids.remove(s.id) : _ids.add(s.id);
              }),
            ),
        ]),
        const SizedBox(height: 16),
        const ToolFieldLabel('끝나는 날짜 (선택)'),
        Row(children: [
          OutlinedButton.icon(
            onPressed: _pickUntil,
            icon: const Icon(Icons.event_outlined, size: 18),
            label: Text(_until.isEmpty ? '정하지 않음 (계속 보여요)' : '$_until 까지', style: const TextStyle(fontWeight: FontWeight.w700)),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 44),
              foregroundColor: kAdminAccent,
              side: const BorderSide(color: kAdminBorder),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          if (_until.isNotEmpty) TextButton(onPressed: () => setState(() => _until = ''), child: const Text('날짜 지우기')),
        ]),
        const SizedBox(height: 10),
        ToolNotice(
          text: _all
              ? '모든 타임의 알바 화면에 보여요.'
              : '고른 타임의 알바 화면에만 보여요. (여러 타임을 같이 고를 수 있어요)',
        ),
        if (_error != null) ...[const SizedBox(height: 10), ToolNotice(text: _error!, kind: ToolNoticeKind.danger)],
      ],
      actions: [
        ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(context)),
        ToolDialogButton(
          label: '저장',
          primary: true,
          onPressed: () {
            final t = _text.text.trim();
            if (t.isEmpty) return setState(() => _error = '공지 내용을 써 주세요.');
            if (!_all && _ids.isEmpty) return setState(() => _error = '보일 타임을 하나 이상 골라 주세요. (모두에게 보이려면 \'모든 알바\')');
            final today = dateKey(kst(DateTime.now()));
            if (_until.isNotEmpty && _until != widget.notice.until && _until.compareTo(today) < 0) {
              return setState(() => _error = '끝나는 날짜가 오늘보다 앞이에요. 오늘 이후로 골라 주세요.');
            }
            Navigator.pop(
              context,
              TaskNotice(
                id: widget.notice.id,
                text: t,
                order: widget.notice.order,
                until: _until,
                shiftIds: _all ? const [] : [for (final s in widget.shifts) if (_ids.contains(s.id)) s.id],
                at: widget.notice.at,
              ),
            );
          },
        ),
      ],
    );
  }
}

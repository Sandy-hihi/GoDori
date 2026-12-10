import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'package:boardpad/services/staff_service.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/task_service.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_page.dart' show kAdminMuted;

/// 311차 재고 앱 [내 업무] — 직원이 본인 근무 타임의 업무(할 일 목록)를 휴대폰에서 확인
///   - 타임 = 업무 분배의 taskShifts(관리자 웹 [업무 분배]에서 만듦). 직원마다 어떤 타임인지는 관리자 웹 [직원 관리]에서 정함
///     (settings/staff.members[].shifts — 이 화면은 로그인 아이디로 내 항목을 찾음)
///   - 읽기 전용: 완료 표시는 지금처럼 매장 패드 [업무] 탭에서 함 (완료 유형이 숫자·소분 입력 등이라 패드 화면이 맡음)
///   - 사장님(master)은 모든 타임을 봄. 타임이 안 정해진 직원은 [전체 타임]으로 볼 수 있음
///   - 읽기: 직원 명단 1 + 타임 문서 수(보통 3~6) — 화면을 열 때·당겨서 새로고침할 때만(실시간 리스너 없음)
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
  StaffMember? _me; // 사장님이거나 명단에서 못 찾으면 null
  Object? _error;
  bool _onlyMine = true;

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
      ]);
      final doc = results[0] as DocumentSnapshot<Map<String, dynamic>>;
      final members = StaffService.membersOf(doc.data());
      StaffMember? me;
      for (final m in members) {
        if (m.id != null && m.id == widget.userId) me = m;
      }
      if (!mounted) return;
      setState(() {
        _me = me;
        _shifts = results[1] as List<TaskShift>;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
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
          if (all.isEmpty)
            _note(Icons.event_busy_outlined, '아직 만든 타임이 없어요', '사장님이 관리자 웹 [업무 분배]에서 타임과 할 일을 만들면 여기에 보여요.')
          else if (list.isEmpty && _onlyMine && !widget.owner)
            _note(Icons.schedule_outlined, '정해진 근무 타임이 없어요',
                '사장님이 관리자 웹 [직원 관리]에서 근무 타임을 정해 주면 여기에 보여요. [전체 타임]을 누르면 모든 타임의 업무를 볼 수 있어요.')
          else
            for (final s in list) _shiftCard(s, initiallyOpen: list.length == 1 || s.activeDate(DateTime.now()) != null),
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 8, 4, 24),
            child: Text('업무 [완료]는 매장 패드의 [업무] 탭에서 눌러요. 여기서는 할 일을 확인만 해요. 아래로 당기면 새로 읽어요.',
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
    final active = s.activeDate(DateTime.now()) != null;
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
        subtitle: Text('${s.daysText} · ${s.start}~${s.end}${s.overnight ? ' (다음 날)' : ''} · 할 일 ${s.tasks.length}개'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          if (s.tasks.isEmpty)
            const Align(alignment: Alignment.centerLeft, child: Text('아직 할 일이 없어요.', style: TextStyle(color: kAdminMuted)))
          else
            for (var i = 0; i < s.tasks.length; i++) _taskRow(i + 1, s.tasks[i]),
        ],
      ),
    );
  }

  Widget _taskRow(int n, TaskItem t) {
    final kind = t.isCustom ? t.kindLabel : _kindLabel[t.kind];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CircleAvatar(
          radius: 12,
          backgroundColor: kAdminAccentSoft,
          child: Text('$n', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: kAdminAccent)),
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
            ]),
            if (t.memo.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(t.memo, style: const TextStyle(color: Colors.black54, height: 1.4))),
          ]),
        ),
      ]),
    );
  }
}

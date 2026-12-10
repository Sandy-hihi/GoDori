import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:boardpad/services/staff_service.dart';
import 'package:boardpad/services/store_features.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/task_service.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';

/// 247차: 관리자 웹 직원 명단 — 256차부터 사이드바 '직원 관리' 화면(admin_staff_screen.dart)에만
///   직원 추가(이름 + 재고 앱 아이디·처음 비밀번호), 이름 바꾸기, 아이디·비밀번호 초기화, 그만둠/다시 쓰기, 명단에서 빼기
///   저장은 모두 서버(/api/staff/save)가 함 — 비밀번호는 서버만 봄
///   311차: 업무 분배를 쓰는 매장은 직원마다 [근무 타임] — 업무 분배의 타임(taskShifts)을 여러 개 고름.
///          재고 앱 [내 업무]가 그 직원의 타임 업무만 보여 줌. 업무 분배를 안 쓰는 매장은 이 칸이 안 보임
class StaffManagePanel extends StatefulWidget {
  const StaffManagePanel({super.key});

  @override
  State<StaffManagePanel> createState() => _StaffManagePanelState();
}

class _StaffManagePanelState extends State<StaffManagePanel> {
  late final Stream<List<StaffMember>> _stream = StaffService.watch();
  bool _busy = false;
  bool _showOff = false;
  List<TaskShift>? _shifts; // 311차: 업무 분배 타임 (업무 분배를 쓰는 매장만 — 아니면 null)
  StreamSubscription<List<TaskShift>>? _shiftSub;

  @override
  void initState() {
    super.initState();
    _loadShifts();
  }

  @override
  void dispose() {
    _shiftSub?.cancel();
    super.dispose();
  }

  // 업무 분배가 켜진 매장만 타임 목록을 읽음(타임은 몇 개뿐이라 읽기 적음). 못 읽으면 근무 타임 칸만 숨김
  Future<void> _loadShifts() async {
    final f = await StoreFeaturesService.load();
    if (!mounted || !f.tasksOn) return;
    _shiftSub = TaskService.watchShifts().listen((v) {
      if (mounted) setState(() => _shifts = v);
    }, onError: (_) {
      if (mounted) setState(() => _shifts = null);
    });
  }

  /// 그 직원의 근무 타임 이름들 (지워진 타임은 뺌)
  List<TaskShift> _shiftsOf(StaffMember m) => [
        for (final s in _shifts ?? const <TaskShift>[])
          if (m.shifts.contains(s.id)) s,
      ];

  static const _green = Color(0xFF16A34A);
  static const _red = Color(0xFFDC2626);

  void _toast(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m), duration: const Duration(seconds: 3)));
  }

  Future<void> _run(Future<void> Function() f, String done) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f();
      if (done.isNotEmpty) _toast(done);
    } catch (e) {
      _toast('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<StaffMember>>(
      stream: _stream,
      builder: (context, snap) {
        if (snap.hasError) return Center(child: Text('직원 명단을 읽지 못했어요: ${snap.error}'));
        final all = snap.data;
        if (all == null) return const Center(child: CircularProgressIndicator());
        final on = all.where((m) => m.active).toList();
        final off = all.where((m) => !m.active).toList();
        return ListView(padding: const EdgeInsets.only(top: 16), children: [
          AdminPanel(
            icon: Icons.badge_outlined,
            title: '직원 ${on.length}명',
            subtitle: '매장 패드 업무 [완료] 때 이 이름 중에서 골라요. 재고 앱 아이디를 주면 휴대폰 재고 앱에 각자 로그인해요.',
            trailing: AdminPrimaryButton(
              icon: Icons.person_add_alt_1_rounded,
              label: '직원 추가',
              onPressed: _busy || all.length >= StaffService.maxStaff ? null : () => _edit(all, null),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _howTo(),
              const SizedBox(height: 12),
              if (on.isEmpty)
                const AdminEmpty(
                  icon: Icons.badge_outlined,
                  title: '아직 직원이 없어요',
                  message: '[직원 추가]로 이름과 재고 앱 아이디를 만들어 주세요.',
                )
              else
                for (final m in on) _row(all, m),
              if (off.isNotEmpty) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: AdminToolGroup(children: [
                    AdminToolButton(
                      icon: _showOff ? Icons.expand_less : Icons.expand_more,
                      label: '그만둔 직원 ${off.length}명',
                      onPressed: () => setState(() => _showOff = !_showOff),
                    ),
                  ]),
                ),
                if (_showOff) for (final m in off) _row(all, m),
              ],
            ]),
          ),
        ]);
      },
    );
  }

  Widget _howTo() {
    final store = StoreScope.isSet ? StoreScope.id : '매장 아이디';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: kAdminAccentSoft, borderRadius: BorderRadius.circular(10)),
      child: Text(
        '휴대폰 재고 앱 로그인: 매장 아이디 $store · 아이디 = 직원 개인 아이디 · 비밀번호 = 처음 정해 준 것 (앱 ⋯ > 비밀번호 바꾸기로 각자 바꿔요)\n'
        '사장님은 지금처럼 아이디 master예요. 예전 직원 공용 아이디 partner는 없어졌어요.',
        style: const TextStyle(fontSize: 13, height: 1.5, color: kAdminAccent),
      ),
    );
  }

  Widget _row(List<StaffMember> all, StaffMember m) {
    final muted = !m.active;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: muted ? const Color(0xFFF8FAFC) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: kAdminBorder),
      ),
      child: Row(children: [
        CircleAvatar(
          radius: 17,
          backgroundColor: muted ? kAdminMuted : kAdminAccent,
          child: Text(m.name.characters.first, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(m.name,
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: muted ? kAdminMuted : Colors.black87)),
            const SizedBox(height: 2),
            Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (m.hasLogin)
                _chip(Icons.phone_iphone_rounded, '아이디 ${m.id}', muted ? kAdminMuted : _green)
              else
                _chip(Icons.no_cell_outlined, '재고 앱 아이디 없음', kAdminMuted),
              if (muted) _chip(Icons.block, '그만둠 · 로그인 막힘', _red),
              if (_shifts != null && m.active)
                if (_shiftsOf(m).isEmpty)
                  _chip(Icons.schedule_rounded, '근무 타임 없음', kAdminMuted)
                else
                  _chip(Icons.schedule_rounded, _shiftsOf(m).map((s) => s.name).join(' · '), kAdminAccent),
            ]),
          ]),
        ),
        if (_shifts != null && m.active)
          AdminToolGroup(children: [AdminToolButton(icon: Icons.schedule_rounded, label: '근무 타임', onPressed: _busy ? null : () => _pickShifts(m))]),
        if (!m.hasLogin && m.active) ...[
          const SizedBox(width: 6),
          AdminToolGroup(children: [AdminToolButton(icon: Icons.key_rounded, label: '아이디 만들기', onPressed: _busy ? null : () => _login(all, m))]),
        ],
        const SizedBox(width: 4),
        PopupMenuButton<String>(
          tooltip: '더 보기',
          enabled: !_busy,
          color: Colors.white,
          elevation: 6,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: kAdminBorder)),
          onSelected: (v) => switch (v) {
            'rename' => _edit(all, m),
            'login' => _login(all, m),
            'shifts' => _pickShifts(m),
            'off' => _setActive(m, false),
            'on' => _run(() => StaffService.setActive(m, true), '${m.name} 님을 다시 쓰게 했어요.'),
            'remove' => _remove(m),
            _ => null,
          },
          itemBuilder: (_) => [
            _menuItem('rename', Icons.edit_outlined, '이름 바꾸기'),
            if (_shifts != null && m.active) _menuItem('shifts', Icons.schedule_rounded, '근무 타임 정하기'),
            _menuItem('login', Icons.key_rounded, m.hasLogin ? '아이디·비밀번호 초기화' : '재고 앱 아이디 만들기'),
            if (m.active)
              _menuItem('off', Icons.block, '그만둠 (로그인 막기)')
            else
              _menuItem('on', Icons.replay_rounded, '다시 쓰기'),
            _menuItem('remove', Icons.person_remove_outlined, '명단에서 빼기', color: _red),
          ],
        ),
      ]),
    );
  }

  PopupMenuItem<String> _menuItem(String v, IconData icon, String label, {Color color = const Color(0xFF334155)}) => PopupMenuItem<String>(
        value: v,
        height: 44,
        child: Row(children: [
          Icon(icon, size: 19, color: color),
          const SizedBox(width: 10),
          Text(label, style: TextStyle(fontWeight: FontWeight.w700, color: color)),
        ]),
      );

  Widget _chip(IconData icon, String text, Color color) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 3),
        Text(text, style: TextStyle(fontSize: 12.5, color: color, fontWeight: FontWeight.w600)),
      ]);

  // 직원 추가(old == null) · 이름 바꾸기
  Future<void> _edit(List<StaffMember> all, StaffMember? old) async {
    final r = await showDialog<_StaffForm>(
      context: context,
      builder: (_) => _StaffDialog(
        title: old == null ? '직원 추가' : '이름 바꾸기',
        name: old?.name ?? '',
        askLogin: old == null,
        takenNames: {for (final m in all) if (m != old) m.name},
        takenIds: {for (final m in all) if (m.hasLogin) m.id!},
      ),
    );
    if (r == null) return;
    if (old == null) {
      await _run(() => StaffService.add(name: r.name, id: r.id, password: r.password),
          r.id.isEmpty ? '${r.name} 님을 추가했어요.' : '${r.name} 님을 추가했어요. 재고 앱 아이디: ${r.id}');
    } else {
      await _run(() => StaffService.rename(old, r.name), '이름을 바꿨어요. 지난 기록의 이름은 그대로예요.');
    }
  }

  // 311차: 근무 타임 고르기 (여러 개 — 비우면 타임 없음)
  Future<void> _pickShifts(StaffMember m) async {
    final shifts = _shifts;
    if (shifts == null) return;
    final r = await showDialog<List<String>>(
      context: context,
      builder: (_) => _ShiftsDialog(name: m.name, shifts: shifts, selected: {for (final s in shifts) if (m.shifts.contains(s.id)) s.id}),
    );
    if (r == null) return;
    await _run(() => StaffService.setShifts(m, r), r.isEmpty ? '${m.name} 님의 근무 타임을 비웠어요.' : '${m.name} 님의 근무 타임을 저장했어요.');
  }

  // 아이디 만들기 · 아이디 바꾸기 · 비밀번호 초기화
  Future<void> _login(List<StaffMember> all, StaffMember m) async {
    final r = await showDialog<_StaffForm>(
      context: context,
      builder: (_) => _StaffDialog(
        title: m.hasLogin ? '${m.name} · 아이디·비밀번호 초기화' : '${m.name} · 재고 앱 아이디 만들기',
        name: m.name,
        id: m.id ?? '',
        askName: false,
        askLogin: true,
        loginRequired: true,
        note: m.hasLogin ? '저장하면 그 직원 휴대폰은 로그아웃되고, 새 비밀번호로 다시 로그인해요.' : null,
        takenNames: const {},
        takenIds: {for (final x in all) if (x.hasLogin && x != m) x.id!},
      ),
    );
    if (r == null) return;
    await _run(() => StaffService.setLogin(m, r.id, r.password),
        '${m.name} 님 아이디 ${r.id} · 비밀번호를 정했어요. 직원에게 알려 주세요.');
  }

  Future<void> _setActive(StaffMember m, bool active) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => ToolDialogShell(
        icon: Icons.block,
        title: '${m.name} 님 그만둠',
        width: 440,
        children: const [
          ToolPoints(items: [
            (Icons.phonelink_erase_rounded, '재고 앱 로그인이 막히고(쓰던 휴대폰도 곧 로그아웃), 매장 패드 [완료] 이름 목록에서도 빠져요.'),
            (Icons.history_rounded, '지난 재고·업무 기록의 이름은 그대로 남아요.'),
            (Icons.replay_rounded, '나중에 [다시 쓰기]로 되돌릴 수 있어요.'),
          ]),
        ],
        actions: [
          ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(context, false)),
          ToolDialogButton(label: '그만둠', primary: true, onPressed: () => Navigator.pop(context, true)),
        ],
      ),
    );
    if (ok == true) await _run(() => StaffService.setActive(m, active), '${m.name} 님을 그만둠으로 바꿨어요.');
  }

  Future<void> _remove(StaffMember m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => ToolDialogShell(
        icon: Icons.person_remove_outlined,
        title: '${m.name} 님을 명단에서 빼기',
        width: 440,
        children: [
          ToolNotice(
            kind: ToolNoticeKind.warn,
            text: '${m.hasLogin ? '재고 앱 아이디(${m.id})도 같이 없어져요. ' : ''}지난 기록의 이름은 그대로 남아요.\n그만둔 직원이면 [그만둠]을 쓰면 나중에 되돌릴 수 있어요.',
          ),
        ],
        actions: [
          ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(context, false)),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _red,
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 22),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('빼기', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (ok == true) await _run(() => StaffService.remove(m), '${m.name} 님을 명단에서 뺐어요.');
  }
}

/// 311차: 직원 근무 타임 고르기 창 — 업무 분배의 타임을 체크로 여러 개
class _ShiftsDialog extends StatefulWidget {
  final String name;
  final List<TaskShift> shifts;
  final Set<String> selected;
  const _ShiftsDialog({required this.name, required this.shifts, required this.selected});

  @override
  State<_ShiftsDialog> createState() => _ShiftsDialogState();
}

class _ShiftsDialogState extends State<_ShiftsDialog> {
  late final Set<String> _sel = {...widget.selected};

  @override
  Widget build(BuildContext context) {
    return ToolDialogShell(
      icon: Icons.schedule_rounded,
      title: '${widget.name} · 근무 타임',
      subtitle: '고른 타임의 업무가 이 직원의 재고 앱 [내 업무]에 보여요. 여러 개 골라도 돼요.',
      width: 440,
      children: [
        if (widget.shifts.isEmpty)
          const ToolNotice(text: '아직 만든 타임이 없어요. 관리자 웹 [업무 분배]에서 타임을 먼저 만들어 주세요.', kind: ToolNoticeKind.warn)
        else
          for (final s in widget.shifts)
            CheckboxListTile(
              value: _sel.contains(s.id),
              onChanged: (v) => setState(() => v == true ? _sel.add(s.id) : _sel.remove(s.id)),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${s.daysText} · ${s.start}~${s.end} · 할 일 ${s.tasks.length}개', style: const TextStyle(color: kAdminMuted, fontSize: 12.5)),
            ),
      ],
      actions: [
        ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(context)),
        ToolDialogButton(
          label: '저장',
          primary: true,
          // 타임 순서 그대로 저장(지워진 타임 ID는 여기서 빠짐)
          onPressed: () => Navigator.pop(context, [for (final s in widget.shifts) if (_sel.contains(s.id)) s.id]),
        ),
      ],
    );
  }
}

class _StaffForm {
  final String name;
  final String id;
  final String password;
  const _StaffForm(this.name, this.id, this.password);
}

class _StaffDialog extends StatefulWidget {
  final String title;
  final String name;
  final String id;
  final bool askName;
  final bool askLogin;
  final bool loginRequired;
  final String? note;
  final Set<String> takenNames;
  final Set<String> takenIds;
  const _StaffDialog({
    required this.title,
    required this.name,
    this.id = '',
    this.askName = true,
    this.askLogin = false,
    this.loginRequired = false,
    this.note,
    required this.takenNames,
    required this.takenIds,
  });

  @override
  State<_StaffDialog> createState() => _StaffDialogState();
}

class _StaffDialogState extends State<_StaffDialog> {
  late final _name = TextEditingController(text: widget.name);
  late final _id = TextEditingController(text: widget.id);
  final _pw = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _id.dispose();
    _pw.dispose();
    super.dispose();
  }

  void _ok() {
    final name = _name.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    final id = _id.text.trim().toLowerCase();
    final pw = _pw.text.trim();
    String? e;
    if (widget.askName && name.isEmpty) {
      e = '이름을 써 주세요.';
    } else if (widget.askName && widget.takenNames.contains(name)) {
      e = '이미 있는 이름이에요. 기록에서 헷갈리지 않게 다르게 써 주세요. (예: 민수A)';
    } else if (widget.askLogin && (widget.loginRequired || id.isNotEmpty || pw.isNotEmpty)) {
      if (!StaffService.idPattern.hasMatch(id)) {
        e = '아이디는 영어 소문자·숫자·_ 로 3~20자예요. (예: minsu)';
      } else if (['master', 'partner', 'admin', 'owner', 'staff', 'manager'].contains(id)) {
        e = "'$id'는 쓸 수 없는 아이디예요.";
      } else if (widget.takenIds.contains(id)) {
        e = '이미 다른 직원이 쓰는 아이디예요.';
      } else if (pw.length < 4 || pw.length > 50) {
        e = '비밀번호는 4~50자로 정해 주세요.';
      }
    }
    if (e != null) return setState(() => _error = e);
    Navigator.pop(context, _StaffForm(name, id, pw));
  }

  @override
  Widget build(BuildContext context) {
    return ToolDialogShell(
      icon: Icons.badge_outlined,
      title: widget.title,
      subtitle: widget.askName ? '매장 패드 [완료] 이름 목록과 재고 앱 로그인에 써요.' : null,
      width: 420,
      children: [
        if (widget.askName) ...[
          const ToolFieldLabel('이름 (기록에 남는 이름)'),
          TextField(controller: _name, autofocus: true, maxLength: 20, decoration: toolInput().copyWith(counterText: '')),
          const SizedBox(height: 16),
        ],
        if (widget.askLogin) ...[
          if (widget.askName) ToolHeading(widget.loginRequired ? '재고 앱 로그인' : '재고 앱 로그인 (나중에 만들어도 돼요)'),
          const ToolFieldLabel('아이디'),
          TextField(
            controller: _id,
            autofocus: !widget.askName,
            maxLength: 20,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9_]'))],
            decoration: toolInput(hint: '예: minsu').copyWith(counterText: ''),
          ),
          const SizedBox(height: 14),
          const ToolFieldLabel('처음 비밀번호'),
          TextField(
            controller: _pw,
            maxLength: 50,
            onSubmitted: (_) => _ok(),
            decoration: toolInput().copyWith(counterText: ''),
          ),
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text('직원에게 알려 주면, 앱에서 각자 바꿀 수 있어요.', style: TextStyle(color: kAdminMuted, fontSize: 12.5)),
          ),
        ],
        if (widget.note != null) ...[
          const SizedBox(height: 10),
          ToolNotice(text: widget.note!, kind: ToolNoticeKind.warn),
        ],
        if (_error != null) ToolNotice(text: _error!, kind: ToolNoticeKind.danger),
      ],
      actions: [
        ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(context)),
        ToolDialogButton(label: '저장', primary: true, onPressed: _ok),
      ],
    );
  }
}

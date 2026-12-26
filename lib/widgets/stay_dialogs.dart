import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:boardpad/services/room_settings_service.dart';
import 'package:boardpad/services/stay_service.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';

/// 377차: 방 현황판(관리자 패드 탭·관리자 웹)의 입실·인원 추가·고치기·퇴실 창
///  - 입실/인원 추가: 손님 구분(이용 요금 설정)마다 인원 + '몇 분 전에 왔어요'
///  - 퇴실: 서버가 계산(지금 시각) → 내역·합계 → [포스로 보내고 퇴실](포스 플러그인 매장) 또는 [퇴실 — 포스에 직접 입력]
///    계산 창에서 본 시각·인원 그대로 퇴실함(그사이 인원이 바뀌면 다시 계산하라고 함)

String _hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

void _toast(BuildContext context, String m) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(m)));

/// 380차: 입실 때 포스에 넣은 것 알림 — 넣었으면 짧게, 못 넣었거나 포스에서 지울 게 있으면 창으로(직원이 꼭 보게)
Future<void> _showPosNote(BuildContext context, StayPosNote n) async {
  if (n.warn.isEmpty && n.fix.isEmpty) {
    if (n.sent.isNotEmpty) _toast(context, '포스에 넣고 있어요: ${n.sent.join(', ')}');
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (ctx) => ToolDialogShell(
      icon: Icons.point_of_sale_rounded,
      title: n.fix.isNotEmpty ? '포스에서 직접 지워 주세요' : '포스에 넣지 못했어요',
      children: [
        if (n.fix.isNotEmpty) ...[
          const Text('입실 때 포스에 넣은 상품이에요. 포스에서 이 방 계산서를 열고 직접 지워 주세요.'),
          const SizedBox(height: 6),
          for (final l in n.fix) Text('  • $l', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          const Text("입실 주문이 아직 포스에 안 들어가 위쪽 '포스로 보내지 못한 주문'에 있으면, [다시] 대신 그 주문을 지우고 필요한 만큼만 포스에 직접 넣어 주세요.",
              style: TextStyle(fontSize: 13, color: Colors.black54)),
        ],
        if (n.warn.isNotEmpty) ...[
          if (n.fix.isNotEmpty) const SizedBox(height: 12),
          const Text('입실은 됐지만 포스에는 안 들어갔어요. 포스에 직접 넣어 주세요.'),
          const SizedBox(height: 6),
          for (final l in n.warn) Text('  • $l', style: const TextStyle(fontSize: 14, color: Color(0xFFC0392B))),
        ],
        if (n.sent.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('포스에 넣고 있어요: ${n.sent.join(', ')}', style: const TextStyle(color: Colors.black54)),
        ],
      ],
      actions: [ToolDialogButton(label: '확인', primary: true, onPressed: () => Navigator.pop(ctx))],
    ),
  );
}

/// 입실(빈 방)·인원 추가(입실한 방)·묶음 고치기([edit]) — 성공하면 true
Future<bool> showStayPeopleDialog(BuildContext context, {required int room, StayGroup? edit, bool adding = false}) async {
  List<StayGuestType> types;
  try {
    types = await StayService.guestTypes(fresh: true); // 관리자 웹에서 바꾼 손님 구분 바로 반영 (설정 문서 읽기 1)
  } catch (e) {
    if (context.mounted) _toast(context, '이용 요금 설정을 읽지 못했어요: $e');
    return false;
  }
  if (!context.mounted) return false;
  if (types.isEmpty) {
    _toast(context, "이용 요금 설정이 아직 없어요. 관리자 웹 '이용 요금'에서 요금제와 손님 구분을 먼저 만들어 주세요.");
    return false;
  }
  final r = await showDialog<bool>(
    context: context,
    builder: (_) => _PeopleDialog(room: room, types: types, edit: edit, adding: adding),
  );
  return r == true;
}

class _PeopleDialog extends StatefulWidget {
  final int room;
  final List<StayGuestType> types;
  final StayGroup? edit;
  final bool adding;
  const _PeopleDialog({required this.room, required this.types, this.edit, this.adding = false});

  @override
  State<_PeopleDialog> createState() => _PeopleDialogState();
}

class _PeopleDialogState extends State<_PeopleDialog> {
  late final Map<String, int> _n = {for (final t in widget.types) t.id: widget.edit?.people[t.id] ?? 0};
  int? _ago; // null = 그대로(고치기) / 0 = 지금
  bool _busy = false;
  String? _error;
  final _agoCtl = TextEditingController(text: '0');

  @override
  void initState() {
    super.initState();
    _ago = widget.edit == null ? 0 : null;
  }

  @override
  void dispose() {
    _agoCtl.dispose();
    super.dispose();
  }

  /// 433차: 온 시각을 '몇 분 전'으로 정함(0~720). 칩·+−·직접 입력이 모두 여기로
  void _setAgo(int? v, {bool fromText = false}) {
    final int? n = v == null ? null : (v < 0 ? 0 : (v > 720 ? 720 : v));
    setState(() => _ago = n);
    if (!fromText) _agoCtl.text = '${n ?? 0}';
  }

  int get _total => _n.values.fold(0, (s, n) => s + n);

  Future<void> _submit({bool remove = false}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final people = remove ? <String, int>{} : {for (final e in _n.entries) if (e.value > 0) e.key: e.value};
      final note = widget.edit != null
          ? await StayService.editGroup(widget.room, widget.edit!.id, people, minutesAgo: _ago)
          : await StayService.checkin(widget.room, people, minutesAgo: _ago ?? 0);
      if (!mounted) return;
      await _showPosNote(context, note); // 380차
      if (mounted) Navigator.pop(context, true);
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
    final roomName = RoomNamesService.current.label(widget.room);
    final title = widget.edit != null
        ? '$roomName · ${_hm(widget.edit!.at)}에 온 손님 고치기'
        : widget.adding
            ? '$roomName · 인원 추가'
            : '$roomName · 입실';
    // 390차: 온 시각에 고를 수 없는 손님 구분(예: 주말의 청소년)은 숨김 — 이미 넣은 인원이 있으면 그대로 보임
    final arrival = widget.edit != null && _ago == null ? widget.edit!.at : DateTime.now().subtract(Duration(minutes: _ago ?? 0));
    final shown = [for (final t in widget.types) if (t.availableAt(arrival) || (_n[t.id] ?? 0) > 0 || (widget.edit?.people[t.id] ?? 0) > 0) t];
    final hidden = [for (final t in widget.types) if (!shown.contains(t)) t.name];
    return ToolDialogShell(
      icon: widget.adding ? Icons.person_add_alt_1 : Icons.login_rounded,
      title: title,
      subtitle: widget.edit != null
          ? '요금제(손님 구분)를 바꾸려면 원래 구분은 0명으로, 바꿀 구분에 인원을 넣어 주세요.'
          : widget.adding
              ? '늦게 온 인원은 지금(또는 고른 시각)부터 따로 계산해요.'
              : '손님 구분마다 인원을 넣어 주세요.',
      width: 520,
      leftActions: [
        if (widget.edit != null)
          ToolDialogButton(label: '이 손님 빼기', onPressed: _busy ? null : () => _submit(remove: true)),
      ],
      actions: [
        ToolDialogButton(label: '닫기', onPressed: _busy ? null : () => Navigator.pop(context, false)),
        ToolDialogButton(
          label: _busy ? '저장 중…' : (widget.edit != null ? '고치기' : widget.adding ? '추가' : '입실'),
          primary: true,
          onPressed: _busy || _total == 0 ? null : _submit,
        ),
      ],
      children: [
        for (final t in shown)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              Expanded(child: Text(t.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
              IconButton.filledTonal(
                iconSize: 28,
                onPressed: (_n[t.id] ?? 0) > 0 && !_busy ? () => setState(() => _n[t.id] = _n[t.id]! - 1) : null,
                icon: const Icon(Icons.remove),
              ),
              SizedBox(
                width: 64,
                child: Text('${_n[t.id] ?? 0}명', textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
              ),
              IconButton.filledTonal(
                iconSize: 28,
                onPressed: !_busy && (_n[t.id] ?? 0) < 99 ? () => setState(() => _n[t.id] = (_n[t.id] ?? 0) + 1) : null,
                icon: const Icon(Icons.add),
              ),
            ]),
          ),
        if (hidden.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('이 시각엔 고를 수 없어요: ${hidden.join(', ')}', style: const TextStyle(color: Colors.black45, fontSize: 13)),
          ),
        const Divider(height: 24),
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          const Text('온 시각', style: TextStyle(fontWeight: FontWeight.w600)),
          if (widget.edit != null) ToolChip(label: '그대로 (${_hm(widget.edit!.at)})', selected: _ago == null, onTap: _busy ? null : () => setState(() => _ago = null)),
          for (final m in const [0, 5, 10])
            ToolChip(label: m == 0 ? '지금' : '$m분 전', selected: _ago == m, onTap: _busy ? null : () => _setAgo(m)),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          const Text('직접 입력', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(width: 10),
          IconButton.filledTonal(
            onPressed: _busy ? null : () => _setAgo((_ago ?? 0) - 5),
            icon: const Icon(Icons.remove),
            tooltip: '5분 빼기',
          ),
          SizedBox(
            width: 72,
            child: TextField(
              controller: _agoCtl,
              enabled: !_busy,
              textAlign: TextAlign.center,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
              onChanged: (t) => _setAgo(int.tryParse(t) ?? 0, fromText: true),
            ),
          ),
          const SizedBox(width: 6),
          const Text('분 전'),
          const SizedBox(width: 6),
          IconButton.filledTonal(
            onPressed: _busy ? null : () => _setAgo((_ago ?? 0) + 5),
            icon: const Icon(Icons.add),
            tooltip: '5분 더하기',
          ),
          const SizedBox(width: 10),
          Expanded(child: Text('→ ${_hm(arrival)}에 왔어요', style: const TextStyle(color: Colors.black54))),
        ]),
        if (_error != null)
          Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: const TextStyle(color: Colors.redAccent))),
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text('모두 $_total명', style: const TextStyle(color: Colors.black54)),
        ),
      ],
    );
  }
}

/// 퇴실 — 계산 → 확인 → 포스로 보내기/직접 입력. [leave]면 439차 부분 퇴실(그 사람들만)
Future<void> showStayCheckoutDialog(BuildContext context, int room, {List<Map<String, dynamic>>? leave, int leaveCount = 0}) async {
  await showDialog<void>(context: context, builder: (_) => _CheckoutDialog(room: room, leave: leave, leaveCount: leaveCount));
}

/// 439차: 일부 손님만 먼저 퇴실 — 묶음(온 시각)마다 나갈 인원 고르기 → 그 사람들만 계산 창
Future<void> showStayPartialDialog(BuildContext context, {required int room, required RoomStay stay, required Map<String, String> guestNames}) async {
  final picked = await showDialog<Map<String, Map<String, int>>>(
    context: context,
    builder: (_) => _PartialPickDialog(room: room, stay: stay, guestNames: guestNames),
  );
  if (picked == null || !context.mounted) return;
  final leave = [
    for (final e in picked.entries)
      if (e.value.values.any((n) => n > 0)) {'groupId': e.key, 'people': e.value},
  ];
  final n = picked.values.fold<int>(0, (s, p) => s + p.values.fold(0, (a, b) => a + b));
  await showStayCheckoutDialog(context, room, leave: leave, leaveCount: n);
}

class _PartialPickDialog extends StatefulWidget {
  final int room;
  final RoomStay stay;
  final Map<String, String> guestNames;
  const _PartialPickDialog({required this.room, required this.stay, required this.guestNames});

  @override
  State<_PartialPickDialog> createState() => _PartialPickDialogState();
}

class _PartialPickDialogState extends State<_PartialPickDialog> {
  final Map<String, Map<String, int>> _pick = {}; // 묶음 ID → 손님 구분 → 나갈 인원

  int get _n => _pick.values.fold(0, (s, p) => s + p.values.fold(0, (a, b) => a + b));

  Widget _row(StayGroup g, String guestId, int max) {
    final v = _pick[g.id]?[guestId] ?? 0;
    void set(int x) => setState(() => (_pick[g.id] ??= {})[guestId] = x < 0 ? 0 : (x > max ? max : x));
    return Padding(
      padding: const EdgeInsets.only(left: 8, top: 4),
      child: Row(children: [
        Expanded(child: Text('${widget.guestNames[guestId] ?? '손님'} ($max명 중)', style: const TextStyle(fontSize: 15))),
        IconButton(iconSize: 30, onPressed: v > 0 ? () => set(v - 1) : null, icon: const Icon(Icons.remove_circle_outline)),
        SizedBox(width: 36, child: Text('$v', textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold))),
        IconButton(iconSize: 30, onPressed: v < max ? () => set(v + 1) : null, icon: const Icon(Icons.add_circle_outline)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.stay.people;
    final n = _n;
    final now = DateTime.now();
    return ToolDialogShell(
      icon: Icons.directions_walk_rounded,
      title: '${RoomNamesService.current.label(widget.room)} · 일부만 퇴실',
      subtitle: '먼저 나가는 손님 수를 골라 주세요. 그 손님 이용 요금만 계산하고, 나머지 손님은 그대로 이용 중으로 남아요.',
      width: 560,
      actions: [
        ToolDialogButton(label: '닫기', onPressed: () => Navigator.pop(context)),
        ToolDialogButton(
          label: n == 0 ? '요금 계산' : '$n명 요금 계산',
          primary: true,
          onPressed: n == 0 || n >= all ? null : () => Navigator.pop(context, _pick),
        ),
      ],
      children: [
        for (final g in widget.stay.groups) ...[
          Text('${_hm(g.at)} 입실 · ${stayDuration(now.difference(g.at).inMinutes)}째', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
          for (final e in g.people.entries) _row(g, e.key, e.value),
          const SizedBox(height: 10),
        ],
        if (n >= all)
          const Text('모두 나가면 닫고 [퇴실 · 요금 계산]을 눌러 주세요.', style: TextStyle(color: Color(0xFFC0392B))),
      ],
    );
  }
}

class _CheckoutDialog extends StatefulWidget {
  final int room;
  final List<Map<String, dynamic>>? leave; // 439차 부분 퇴실
  final int leaveCount;
  const _CheckoutDialog({required this.room, this.leave, this.leaveCount = 0});

  @override
  State<_CheckoutDialog> createState() => _CheckoutDialogState();
}

class _CheckoutDialogState extends State<_CheckoutDialog> {
  StayQuote? _q;
  String? _error;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _quote();
  }

  Future<void> _quote() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final q = await StayService.quote(widget.room, leave: widget.leave);
      if (mounted) setState(() => _q = q);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkout(bool send) async {
    final q = _q;
    if (q == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await StayService.checkout(q, widget.room, send: send, leave: widget.leave);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      final what = widget.leave != null ? '${widget.leaveCount}명 먼저 퇴실' : '퇴실';
      Navigator.pop(context);
      messenger?.showSnackBar(SnackBar(
        content: Text(send
            ? '${RoomNamesService.current.label(widget.room)} $what — ${stayWon(q.total - q.alreadyAmount)}을 포스 계산서에 넣고 있어요. (몇 초 걸려요)'
            : q.nothing
                ? '${RoomNamesService.current.label(widget.room)} $what — ${q.posAlready.isNotEmpty ? '포스에는 입실 때 다 넣었어요.' : '포스에 넣을 것이 없어요(0원).'}'
                : '${RoomNamesService.current.label(widget.room)} $what — ${stayWon(q.total - q.alreadyAmount)}을 포스에 직접 입력해 주세요.'),
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$e';
      });
      if (e is StayException && (e.code == 'CHANGED' || e.code == 'STALE_QUOTE')) _quote(); // 다시 계산
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _q;
    final roomName = RoomNamesService.current.label(widget.room);
    final plugin = q?.posMode == 'plugin';
    final part = widget.leave != null; // 439차
    final out = part ? '먼저 퇴실' : '퇴실';
    return ToolDialogShell(
      icon: part ? Icons.directions_walk_rounded : Icons.logout_rounded,
      title: part ? '$roomName · ${widget.leaveCount}명 먼저 퇴실' : '$roomName · 퇴실',
      subtitle: q == null ? '이용 요금을 계산하고 있어요…' : '${_hm(DateTime.fromMillisecondsSinceEpoch(q.atMs))} 기준으로 계산했어요. 확인하고 퇴실해 주세요.',
      width: 600,
      leftActions: [
        ToolDialogButton(label: '다시 계산', onPressed: _busy ? null : _quote),
      ],
      actions: [
        ToolDialogButton(label: '닫기', onPressed: _busy ? null : () => Navigator.pop(context)),
        if (q != null && plugin && q.canSend) ...[
          ToolDialogButton(label: '포스에 직접 넣고 $out', onPressed: _busy ? null : () => _checkout(false)),
          ToolDialogButton(label: '포스로 보내고 $out', primary: true, onPressed: _busy ? null : () => _checkout(true)),
        ] else if (q != null)
          ToolDialogButton(label: q.nothing ? out : '$out (포스에 직접 입력)', primary: true, onPressed: _busy ? null : () => _checkout(false)),
      ],
      children: [
        if (q == null && _busy) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
        if (q != null) ...[
          for (final g in q.groups) ...[
            Text('${_hm(g.at)} 입실 · ${stayDuration(g.elapsedMin)} 이용',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            for (final x in g.items)
              Padding(
                padding: const EdgeInsets.only(left: 8, top: 4),
                child: Text(
                  '• ${x.guestName}${x.planName != x.guestName ? ' (${x.planName})' : ''} ${x.qty}명'
                  '${x.billed != null ? ' · ${stayDuration(x.billed!)}' : ''}'
                  '${x.capped ? ' · ${x.capFrom} → ${x.planName}' : ''}'
                  ' · 1인 ${stayWon(x.unitAmount)} = ${stayWon(x.amount)}',
                  style: const TextStyle(fontSize: 15),
                ),
              ),
            const SizedBox(height: 10),
          ],
          const Divider(),
          Text('${part ? '먼저 나가는 손님 ' : ''}합계 ${stayWon(q.total)}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: kAdminAccent)),
          if (part)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text('같은 방 포스 계산서에 들어가요. 먼저 나가는 손님은 포스에서 이 금액만 나눠 결제해 주세요. 남은 손님은 그대로 이용 중이에요.',
                  style: TextStyle(fontSize: 13, color: Colors.black54)),
            ),
          const SizedBox(height: 10),
          // 380차: 입실 때 포스에 이미 넣은 것
          if (q.posAlready.isNotEmpty) ...[
            Text('입실 때 포스에 넣음${q.alreadyAmount > 0 ? ' (${stayWon(q.alreadyAmount)})' : ''}', style: const TextStyle(fontWeight: FontWeight.w600)),
            for (final l in q.posAlready) Text('  $l', style: const TextStyle(fontSize: 14, color: Colors.black54)),
            if (q.alreadyNote.isNotEmpty) Text('⚠ ${q.alreadyNote}', style: const TextStyle(fontSize: 13, color: Color(0xFFC0392B))),
            const SizedBox(height: 6),
          ],
          if (q.nothing) const Text('포스에 더 넣을 것이 없어요.', style: TextStyle(fontWeight: FontWeight.w600)),
          if (q.posLines.isNotEmpty) ...[
            Text(plugin && q.canSend ? '포스 계산서에 들어갈 줄' : '포스에 넣을 것', style: const TextStyle(fontWeight: FontWeight.w600)),
            for (final l in q.posLines) Text('  $l', style: const TextStyle(fontSize: 14)),
          ],
          if (q.posTotal != null && q.posAmountOk == false)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text("⚠ 포스 값으로는 ${stayWon(q.posTotal!)}이에요 — 포스는 포스 값으로 결제해요. 관리자 웹 '이용 요금'에서 [포스 가격 불러오기]로 맞춰 주세요.",
                  style: const TextStyle(color: Color(0xFFC0392B), fontSize: 13)),
            ),
          if (q.posReason.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(plugin ? '⚠ 포스로 보낼 수 없어요: ${q.posReason}' : q.posReason,
                  style: TextStyle(color: plugin ? const Color(0xFFC0392B) : Colors.black54, fontSize: 13)),
            ),
        ],
        if (_error != null)
          Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: const TextStyle(color: Colors.redAccent))),
      ],
    );
  }
}

/// 입실 취소(요금 없이) — 확인 후
Future<void> confirmStayCancel(BuildContext context, int room) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => ToolDialogShell(
      icon: Icons.undo_rounded,
      title: '${RoomNamesService.current.label(room)} 입실 취소',
      subtitle: '잘못 넣은 입실이면 지워요. 요금은 계산하지 않아요. 입실 때 포스에 넣은 상품이 있으면 포스에서 직접 지워야 해요(다음 창에서 알려 드려요).',
      children: const [],
      actions: [
        ToolDialogButton(label: '닫기', onPressed: () => Navigator.pop(ctx, false)),
        ToolDialogButton(label: '입실 취소', primary: true, onPressed: () => Navigator.pop(ctx, true)),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  try {
    final note = await StayService.cancel(room);
    if (context.mounted) await _showPosNote(context, note); // 380차
  } catch (e) {
    if (context.mounted) _toast(context, '취소하지 못했어요: $e');
  }
}

/// 방 자세히 창 안 '입실' 부분 — 손님 묶음(시각·인원·이용 시간) + 버튼. 버튼을 누르면 [onAction] 뒤 창을 닫음(방 현황판이 바뀐 값을 다시 그림)
class StaySection extends StatelessWidget {
  final int room;
  final RoomStay? stay;
  final Map<String, String> guestNames;
  final VoidCallback closeParent;
  final DateTime? closedByPosAt; // 428차: 포스 결제로 입실 기록을 정리한 시각 (되살리기)
  const StaySection({super.key, required this.room, required this.stay, required this.guestNames, required this.closeParent, this.closedByPosAt});

  String _people(Map<String, int> p) =>
      p.entries.map((e) => '${guestNames[e.key] ?? '손님'} ${e.value}명').join(', ');

  @override
  Widget build(BuildContext context) {
    final s = stay;
    final now = DateTime.now();
    Future<void> act(Future<void> Function(BuildContext) f) async {
      final nav = Navigator.of(context);
      final host = nav.context;
      closeParent();
      if (host.mounted) await f(host);
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Padding(
        padding: EdgeInsets.only(top: 4, bottom: 6),
        child: Text('입실', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
      ),
      if (s == null && closedByPosAt != null)
        Text('포스에서 다 결제돼 ${_hm(closedByPosAt!)}에 입실 기록을 정리했어요. 아직 손님이 있으면 되살려 주세요.',
            style: const TextStyle(color: Colors.black54))
      else if (s == null)
        const Text('입실 기록이 없어요.', style: TextStyle(color: Colors.black45))
      else
        for (final g in s.groups)
          InkWell(
            onTap: () => act((c) => showStayPeopleDialog(c, room: room, edit: g)),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Expanded(
                  child: Text('• ${_hm(g.at)} ${_people(g.people)} · ${stayDuration(now.difference(g.at).inMinutes)}째',
                      style: const TextStyle(fontSize: 15)),
                ),
                const Icon(Icons.edit_outlined, size: 18, color: Colors.black38),
              ]),
            ),
          ),
      if (s != null)
        for (final l in s.left) // 439차: 먼저 나간 손님
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text('  ↳ ${_hm(l.at)} ${l.people}명 먼저 퇴실 · ${stayWon(l.total)}${l.sent ? ' (포스로 보냄)' : l.nothing == 'checkin' ? ' (입실 때 포스에 넣음)' : l.nothing == 'zero' ? ' (포스에 넣을 것 없음)' : ' (포스 직접 입력)'}',
                style: const TextStyle(fontSize: 13.5, color: Colors.black54)),
          ),
      if (s != null)
        const Padding(
          padding: EdgeInsets.only(top: 2),
          child: Text('손님 수를 잘못 넣었거나 요금제를 바꿔야 하면 위 줄(연필)을 눌러 고쳐요.', style: TextStyle(fontSize: 12.5, color: Colors.black45)),
        ),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        if (s == null && closedByPosAt != null)
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(120, 48)),
            onPressed: () => act((c) async {
              try {
                await StayService.restore(room);
                if (c.mounted) _toast(c, '입실 기록을 되살렸어요.');
              } catch (e) {
                if (c.mounted) _toast(c, '되살리지 못했어요: $e');
              }
            }),
            icon: const Icon(Icons.restore),
            label: const Text('입실 기록 되살리기', style: TextStyle(fontSize: 16)),
          ),
        if (s == null)
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: kAdminAccent, minimumSize: const Size(120, 48)),
            onPressed: () => act((c) => showStayPeopleDialog(c, room: room)),
            icon: const Icon(Icons.login_rounded),
            label: const Text('입실', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          )
        else ...[
          if (s.groups.length == 1)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(120, 48)),
              onPressed: () => act((c) => showStayPeopleDialog(c, room: room, edit: s.groups.first)),
              icon: const Icon(Icons.swap_horiz_rounded),
              label: const Text('요금제 변경', style: TextStyle(fontSize: 16)),
            ),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(120, 48)),
            onPressed: () => act((c) => showStayPeopleDialog(c, room: room, adding: true)),
            icon: const Icon(Icons.person_add_alt_1),
            label: const Text('인원 추가', style: TextStyle(fontSize: 16)),
          ),
          if (s.people >= 2) // 439차
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(120, 48)),
              onPressed: () => act((c) => showStayPartialDialog(c, room: room, stay: s, guestNames: guestNames)),
              icon: const Icon(Icons.directions_walk_rounded),
              label: const Text('일부만 퇴실', style: TextStyle(fontSize: 16)),
            ),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFE67E22), minimumSize: const Size(140, 48)),
            onPressed: () => act((c) => showStayCheckoutDialog(c, room)),
            icon: const Icon(Icons.logout_rounded),
            label: const Text('퇴실 · 요금 계산', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ),
          TextButton(onPressed: () => act((c) => confirmStayCancel(c, room)), child: const Text('입실 취소')),
        ],
      ]),
    ]);
  }
}

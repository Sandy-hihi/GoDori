import 'package:flutter/material.dart';
import 'package:boardpad/services/stock_service.dart';
import 'package:boardpad/services/task_service.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';
import 'package:boardpad/widgets/stock_item_picker.dart';

/// 317차: 매장별 '완료 유형' 관리 (관리자 웹 업무 분배)
///   - 기본 4개(그냥 완료·확인 문구·숫자 입력·소분): 카드에 보일지 · 이름 바꾸기
///   - 직접 만든 유형: 입력 칸(글자·숫자·체크·고르기, 유형당 4칸) + 완료 뒤 동작(사장님 폰 알림, 숫자 칸에 이은 재고 반영)
///   - 카드로 보이는 것은 모두 합쳐 8개까지 (TaskKindConfig.maxVisible)
///   - 사진 입력은 없음(올릴 곳이 따로 필요해서 — 서버 비용·저장 공간)
///   - 저장은 settings/taskKinds 한 문서. 패드는 이 문서를 읽지 않고, 할 일을 저장할 때 유형 내용을 할 일 안에 복사해 둠

const kTaskKindBuiltinIcons = {
  TaskKind.plain: Icons.check_circle_outline,
  TaskKind.confirm: Icons.fact_check_outlined,
  TaskKind.number: Icons.pin_outlined,
  TaskKind.expiry: Icons.event_available_outlined,
};

const _typeIcons = {
  'star': Icons.star_outline_rounded,
  'camera': Icons.photo_camera_outlined,
  'thermo': Icons.device_thermostat_rounded,
  'list': Icons.checklist_rounded,
  'cleaning': Icons.cleaning_services_outlined,
  'money': Icons.payments_outlined,
  'bell': Icons.notifications_active_outlined,
  'box': Icons.inventory_2_outlined,
};

IconData taskTypeIcon(String key) => _typeIcons[key] ?? Icons.star_outline_rounded;

/// 입력한 칸 설정이 쓸 수 있는지 — 문제가 있으면 안내 글, 없으면 null
String? validateTaskType(TaskType t) {
  if (t.label.trim().isEmpty) return '유형 이름을 써 주세요.';
  if (t.fields.isEmpty && !t.notify) return '입력 칸을 하나 이상 넣거나 사장님 알림을 켜 주세요.';
  for (final f in t.fields) {
    if (f.label.trim().isEmpty) return '입력 칸마다 질문을 써 주세요.';
    if (f.type == 'choice' && f.options.length < 2) return '\'${f.label}\' 고르기 칸은 보기를 2개 이상 적어 주세요.';
  }
  return null;
}

Future<TaskKindConfig?> showTaskKindManager(BuildContext context, TaskKindConfig config) => showDialog<TaskKindConfig>(
      context: context,
      builder: (_) => _KindManager(config: config),
    );

class _KindManager extends StatefulWidget {
  const _KindManager({required this.config});
  final TaskKindConfig config;
  @override
  State<_KindManager> createState() => _KindManagerState();
}

class _KindManagerState extends State<_KindManager> {
  late final Set<String> _hidden = {...widget.config.hidden};
  late final Map<String, TextEditingController> _names = {
    for (final k in TaskKind.all) k: TextEditingController(text: widget.config.labels[k] ?? ''),
  };
  late final List<TaskType> _custom = [...widget.config.custom];
  String? _error;

  @override
  void dispose() {
    for (final c in _names.values) {
      c.dispose();
    }
    super.dispose();
  }

  int get _visible => TaskKind.all.where((k) => !_hidden.contains(k)).length + _custom.length;

  Future<void> _edit(int? index) async {
    final t = await showDialog<TaskType>(
      context: context,
      builder: (_) => _TypeEditor(type: index == null ? TaskType(id: 't${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}', label: '') : _custom[index]),
    );
    if (t == null || !mounted) return;
    setState(() {
      _error = null;
      if (index == null) {
        _custom.add(t);
      } else {
        _custom[index] = t;
      }
    });
  }

  void _done() {
    final labels = <String, String>{};
    for (final k in TaskKind.all) {
      final v = _names[k]!.text.trim();
      if (v.isNotEmpty && v != TaskKind.names[k]) labels[k] = v;
    }
    final all = [...labels.values, for (final k in TaskKind.all) if (!labels.containsKey(k)) TaskKind.names[k]!, for (final c in _custom) c.label];
    if (_visible < 1) return setState(() => _error = '카드가 하나는 보여야 해요.');
    if (_visible > TaskKindConfig.maxVisible) return setState(() => _error = '카드는 ${TaskKindConfig.maxVisible}개까지예요.');
    if (all.toSet().length != all.length) return setState(() => _error = '이름이 같은 유형이 있어요.');
    Navigator.pop(context, TaskKindConfig(hidden: _hidden, labels: labels, custom: _custom));
  }

  Widget _builtinRow(String k) {
    final on = !_hidden.contains(k);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: kAdminBorder)),
      child: Row(children: [
        Icon(kTaskKindBuiltinIcons[k], size: 20, color: on ? kAdminAccent : kAdminMuted),
        const SizedBox(width: 10),
        Expanded(
          child: TextField(
            controller: _names[k],
            enabled: on,
            maxLength: TaskKindConfig.maxLabel,
            decoration: toolInput(hint: TaskKind.names[k]!).copyWith(counterText: '', isDense: true),
          ),
        ),
        const SizedBox(width: 6),
        Switch(
          value: on,
          onChanged: (v) => setState(() {
            _error = null;
            if (v) {
              _hidden.remove(k);
            } else {
              _hidden.add(k);
            }
          }),
        ),
      ]),
    );
  }

  Widget _customRow(int i) {
    final t = _custom[i];
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(color: kAdminAccentSoft, borderRadius: BorderRadius.circular(12), border: Border.all(color: kAdminBorder)),
      child: Row(children: [
        Icon(taskTypeIcon(t.icon), size: 20, color: kAdminAccent),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t.label, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
            Text(
              [
                if (t.fields.isNotEmpty) '입력 ${t.fields.length}칸',
                if (t.fields.any((f) => f.stockItemId.isNotEmpty)) '재고 반영',
                if (t.notify) '사장님 알림',
              ].join(' · '),
              style: const TextStyle(fontSize: 12, color: kAdminMuted),
            ),
          ]),
        ),
        IconButton(tooltip: '고치기', iconSize: 20, onPressed: () => _edit(i), icon: const Icon(Icons.edit_outlined)),
        IconButton(
          tooltip: '지우기',
          iconSize: 20,
          onPressed: () => setState(() => _custom.removeAt(i)),
          icon: const Icon(Icons.delete_outline_rounded, color: kAdminDanger),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final full = _visible >= TaskKindConfig.maxVisible;
    return ToolDialogShell(
      icon: Icons.dashboard_customize_outlined,
      title: '완료 유형 관리',
      subtitle: '할 일 추가 창에 카드로 보일 유형이에요. 지금 $_visible/${TaskKindConfig.maxVisible}개',
      width: 560,
      children: [
        const ToolFieldLabel('기본 유형 — 켜고 끄기 · 이름 바꾸기'),
        for (final k in TaskKind.all) _builtinRow(k),
        const SizedBox(height: 10),
        const ToolFieldLabel('우리 매장 유형'),
        if (_custom.isEmpty)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('예: 냉장고 온도 기록, 마감 점검표, 현금 시재 확인 — 입력 칸과 완료 뒤 동작을 직접 정해요.', style: TextStyle(fontSize: 12.5, color: kAdminMuted, height: 1.4)),
          ),
        for (var i = 0; i < _custom.length; i++) _customRow(i),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: full ? null : () => _edit(null),
            icon: const Icon(Icons.add, size: 18),
            label: Text(full ? '카드가 가득 찼어요 (기본 유형을 끄면 더 만들 수 있어요)' : '새 유형 만들기'),
          ),
        ),
        const SizedBox(height: 6),
        const ToolNotice(text: '유형을 고쳐도 이미 만든 할 일은 그대로예요. 바뀐 유형을 쓰려면 그 할 일을 열어 다시 저장해 주세요.'),
        if (_error != null) ...[const SizedBox(height: 10), ToolNotice(text: _error!, kind: ToolNoticeKind.danger)],
      ],
      actions: [
        ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(context)),
        ToolDialogButton(label: '저장', primary: true, onPressed: _done),
      ],
    );
  }
}

// ───────────── 유형 하나 만들기·고치기 ─────────────

class _FieldDraft {
  _FieldDraft(TaskField f)
      : key = f.key,
        label = TextEditingController(text: f.label),
        unit = TextEditingController(text: f.unit),
        options = TextEditingController(text: f.options.join(', ')),
        type = f.type,
        required = f.required,
        stockId = f.stockItemId,
        stockName = f.stockName,
        stockMode = f.stockMode;
  final String key;
  final TextEditingController label;
  final TextEditingController unit;
  final TextEditingController options; // 쉼표로 나눔
  String type;
  bool required;
  String stockId;
  String stockName;
  String stockMode;

  void dispose() {
    label.dispose();
    unit.dispose();
    options.dispose();
  }

  TaskField toField() => TaskField(
        key: key,
        label: label.text.trim(),
        type: type,
        unit: unit.text.trim(),
        options: type == 'choice'
            ? {for (final o in options.text.split(RegExp(r'[,，\n]')).map((e) => e.trim()).where((e) => e.isNotEmpty)) o}.take(8).toList()
            : const [],
        required: required,
        stockItemId: type == 'number' ? stockId : '',
        stockName: type == 'number' ? stockName : '',
        stockMode: stockMode,
      );
}

class _TypeEditor extends StatefulWidget {
  const _TypeEditor({required this.type});
  final TaskType type;
  @override
  State<_TypeEditor> createState() => _TypeEditorState();
}

class _TypeEditorState extends State<_TypeEditor> {
  late final _label = TextEditingController(text: widget.type.label);
  late final _help = TextEditingController(text: widget.type.help);
  late String _icon = widget.type.icon;
  late bool _notify = widget.type.notify;
  late final List<_FieldDraft> _fields = [for (final f in widget.type.fields) _FieldDraft(f)];
  late final Future<List<StockItem>> _stock = StockService.loadItems(activeOnly: true);
  String? _error;

  @override
  void dispose() {
    _label.dispose();
    _help.dispose();
    for (final f in _fields) {
      f.dispose();
    }
    super.dispose();
  }

  void _addField() {
    final used = _fields.map((f) => f.key).toSet();
    var n = 1;
    while (used.contains('f$n')) {
      n++;
    }
    setState(() => _fields.add(_FieldDraft(TaskField(key: 'f$n', label: '', type: 'text', required: true))));
  }

  Future<void> _pickStock(_FieldDraft d, List<StockItem> items) async {
    final r = await pickStockItem(context, items, selectedId: d.stockId, allowNone: true, title: '이을 재고 품목');
    if (r == null || !mounted) return;
    setState(() {
      d.stockId = r.item?.id ?? '';
      d.stockName = r.item?.name ?? '';
      final u = r.item?.unit;
      if (u != null && u.isNotEmpty && d.unit.text.trim().isEmpty) d.unit.text = u;
    });
  }

  Widget _fieldCard(int i, List<StockItem>? stock) {
    final d = _fields[i];
    InputDecoration deco(String hint) => toolInput(hint: hint).copyWith(counterText: '');
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: kAdminBorder)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Text('입력 칸 ${i + 1}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: kAdminMuted)),
          const Spacer(),
          IconButton(
            tooltip: '이 칸 빼기',
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            onPressed: () => setState(() => _fields.removeAt(i).dispose()),
            icon: const Icon(Icons.close, color: Colors.black38),
          ),
        ]),
        TextField(controller: d.label, maxLength: 40, decoration: deco('질문 (예: 냉장고 온도는?)')),
        const SizedBox(height: 10),
        ToolSegment<String>(
          value: d.type,
          onChanged: (v) => setState(() => d.type = v),
          options: [for (final t in TaskField.types) (t, TaskField.typeNames[t]!, null)],
        ),
        if (d.type == 'number') ...[
          const SizedBox(height: 10),
          TextField(controller: d.unit, maxLength: 10, decoration: deco('단위 (선택, 예: 도)')),
          if (stock != null) ...[
            const SizedBox(height: 10),
            StockPickField(
              label: '재고 품목',
              name: d.stockName,
              placeholder: '재고 잇기 — 기록만 (선택)',
              onTap: () => _pickStock(d, stock),
              onClear: () => setState(() {
                d.stockId = '';
                d.stockName = '';
              }),
            ),
            if (d.stockId.isNotEmpty) ...[
              const SizedBox(height: 8),
              ToolSegment<String>(
                value: d.stockMode,
                onChanged: (v) => setState(() => d.stockMode = v),
                options: const [('use', '빼기', null), ('add', '더하기', null), ('set', '지금 수량', null)],
              ),
            ],
          ],
        ],
        if (d.type == 'choice') ...[
          const SizedBox(height: 10),
          TextField(controller: d.options, maxLength: 120, decoration: deco('보기를 쉼표로 (예: 좋음, 보통, 나쁨)')),
        ],
        const SizedBox(height: 6),
        Row(children: [
          Expanded(child: Text(d.type == 'check' ? '꼭 체크해야 완료' : '꼭 입력해야 완료', style: const TextStyle(fontSize: 13))),
          Switch(value: d.required, onChanged: (v) => setState(() => d.required = v)),
        ]),
      ]),
    );
  }

  void _save() {
    final t = TaskType(
      id: widget.type.id,
      label: _label.text.trim(),
      help: _help.text.trim(),
      icon: _icon,
      fields: [for (final f in _fields) f.toField()],
      notify: _notify,
    );
    final problem = validateTaskType(t);
    if (problem != null) return setState(() => _error = problem);
    Navigator.pop(context, t);
  }

  @override
  Widget build(BuildContext context) {
    InputDecoration deco(String hint) => toolInput(hint: hint).copyWith(counterText: '');
    return ToolDialogShell(
      icon: Icons.tune_rounded,
      title: widget.type.label.isEmpty ? '새 완료 유형' : '완료 유형 고치기',
      subtitle: '[완료]를 누르면 직원이 입력할 칸과 그 뒤에 할 일을 정해요.',
      width: 580,
      children: [
        const ToolFieldLabel('유형 이름'),
        TextField(controller: _label, maxLength: TaskKindConfig.maxLabel, decoration: deco('예: 온도 기록')),
        const SizedBox(height: 12),
        const ToolFieldLabel('카드에 보일 설명 (선택)'),
        TextField(controller: _help, maxLength: 50, decoration: deco('예: 냉장고 온도를 적어요')),
        const SizedBox(height: 12),
        const ToolFieldLabel('아이콘'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final e in _typeIcons.entries)
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => setState(() => _icon = e.key),
              child: Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: _icon == e.key ? kAdminAccentSoft : Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: _icon == e.key ? kAdminAccent : kAdminBorder, width: _icon == e.key ? 1.6 : 1),
                ),
                child: Icon(e.value, size: 22, color: _icon == e.key ? kAdminAccent : kAdminMuted),
              ),
            ),
        ]),
        const SizedBox(height: 18),
        const ToolFieldLabel('입력 칸 (최대 ${TaskField.maxPerType}칸)'),
        FutureBuilder<List<StockItem>>(
          future: _stock,
          builder: (context, snap) => Column(children: [
            for (var i = 0; i < _fields.length; i++) _fieldCard(i, snap.data),
          ]),
        ),
        if (_fields.length < TaskField.maxPerType)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(onPressed: _addField, icon: const Icon(Icons.add, size: 18), label: const Text('입력 칸 추가')),
          ),
        const SizedBox(height: 10),
        const ToolFieldLabel('완료한 뒤에'),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: kAdminBorder)),
          child: Row(children: [
            const Icon(Icons.notifications_active_outlined, size: 20, color: kAdminMuted),
            const SizedBox(width: 10),
            const Expanded(child: Text('사장님 폰에 알림 보내기\n업무 이름과 입력한 내용이 가요 (시간당 60번까지)', style: TextStyle(fontSize: 13, height: 1.4))),
            Switch(value: _notify, onChanged: (v) => setState(() => _notify = v)),
          ]),
        ),
        const SizedBox(height: 6),
        const Text('재고 반영은 숫자 칸에 재고 품목을 이으면 완료할 때 같이 돼요.', style: TextStyle(fontSize: 12.5, color: kAdminMuted)),
        if (_error != null) ...[const SizedBox(height: 10), ToolNotice(text: _error!, kind: ToolNoticeKind.danger)],
      ],
      actions: [
        ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(context)),
        ToolDialogButton(label: '확인', primary: true, onPressed: _save),
      ],
    );
  }
}

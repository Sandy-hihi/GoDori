import 'package:flutter/material.dart';

import 'package:boardpad/services/pad_notice.dart';
import 'package:boardpad/services/translate_sync.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_dialog_width.dart';

/// 206차: 관리자 — 매장 손님 패드 전체에 팝업 공지 보내기 (관리자 웹 사이드바 · 관리자 패드 주문현황 [패드 공지])
/// 214차: 미리 만든 문구를 매장이 고쳐 저장([문구 편집]) — 번역은 저장할 때 한 번만
Future<void> showPadNoticeSender(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _PadNoticeSender());

class _PadNoticeSender extends StatefulWidget {
  const _PadNoticeSender();

  @override
  State<_PadNoticeSender> createState() => _PadNoticeSenderState();
}

class _PadNoticeSenderState extends State<_PadNoticeSender> {
  // 구독은 한 번만 (100차 규칙)
  late final Stream<PadNotice?> _current = PadNoticeService.watch();
  late final Stream<PadNoticePresetList> _presetStream = PadNoticeService.watchPresets();
  final _custom = TextEditingController();
  int _preset = 0; // 문구 번호, -1 = 직접 쓰기
  int _minutes = 30; // {N}분
  int _showFor = 10; // 보여 주는 시간(분)
  bool _busy = false;

  static const _minuteChoices = [5, 10, 15, 20, 30, 60];
  static const _showChoices = [5, 10, 30, 60];

  @override
  void dispose() {
    _custom.dispose();
    super.dispose();
  }

  PadNoticePreset? _picked(PadNoticePresetList list) =>
      _preset >= 0 && _preset < list.items.length ? list.items[_preset] : null;

  String _text(PadNoticePresetList list) {
    final p = _picked(list);
    return p == null ? _custom.text.trim() : p.textWith(_minutes);
  }

  Future<void> _send(PadNoticePresetList list) async {
    final text = _text(list);
    if (text.isEmpty || _busy) return;
    final p = _picked(list);
    setState(() => _busy = true);
    try {
      final builtIn = p != null && PadNoticePresetList.isBuiltIn(p);
      final translations = p == null || builtIn ? const <String, dynamic>{} : list.translationsFor(p, _minutes);
      await PadNoticeService.send(text, Duration(minutes: _showFor), translations: translations, builtIn: builtIn);
      // 번역이 없는 글(직접 쓴 글, 저장한 문구인데 번역이 아직 안 된 것)만 서버 번역 (몇 초 뒤 패드 창 글이 바뀜)
      if (!builtIn && !(p != null && list.translatedReady(p))) TranslateSync.kick();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('모든 손님 패드에 공지를 보냈어요.')));
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('보내지 못했어요: $e')));
    }
  }

  Future<void> _clear() async {
    setState(() => _busy = true);
    try {
      await PadNoticeService.clear();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('내리지 못했어요: $e')));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _editPresets(PadNoticePresetList list) async {
    final saved = await showDialog<bool>(context: context, builder: (_) => _PresetEditor(list: list));
    if (saved == true && mounted) {
      setState(() => _preset = 0);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('문구를 저장했어요. 외국어 번역은 몇 초 안에 끝나요(한 번만).')));
    }
  }

  Widget _chips(List<int> values, int selected, ValueChanged<int> onPick) => Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final v in values)
            ChoiceChip(
              label: Text('$v분'),
              selected: v == selected,
              selectedColor: kAdminAccentSoft,
              onSelected: _busy ? null : (_) => setState(() => onPick(v)),
            ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<PadNoticePresetList>(
      stream: _presetStream,
      builder: (context, presetSnap) {
        final list = presetSnap.data ?? PadNoticePresetList.defaults;
        if (_preset >= list.items.length) _preset = list.items.isEmpty ? -1 : 0;
        final picked = _picked(list);
        final text = _text(list);
        return AlertDialog(
          title: const Text('패드 공지 보내기', style: TextStyle(fontWeight: FontWeight.bold)),
          content: SizedBox(
            width: adminDialogWidth(context, 540),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('지금 매장의 모든 손님 패드에 큰 안내 창이 떠요. 손님이 [확인]을 누르거나 보여 주는 시간이 지나면 닫혀요.',
                      style: TextStyle(color: Colors.black54, height: 1.5)),
                  // 지금 떠 있는 공지
                  StreamBuilder<PadNotice?>(
                    stream: _current,
                    builder: (context, snap) {
                      final n = snap.data;
                      if (n == null || !n.activeAt(DateTime.now())) return const SizedBox.shrink();
                      final t = n.expiresAt;
                      return Container(
                        margin: const EdgeInsets.only(top: 14),
                        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                        decoration: BoxDecoration(color: kAdminAccentSoft, borderRadius: BorderRadius.circular(10)),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '지금 보내 둔 공지${t == null ? '' : ' (${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}까지)'}\n${n.text}',
                                style: const TextStyle(height: 1.4),
                              ),
                            ),
                            TextButton(onPressed: _busy ? null : _clear, child: const Text('지금 내리기')),
                          ],
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Expanded(child: Text('보낼 문구', style: TextStyle(fontWeight: FontWeight.bold))),
                      TextButton.icon(
                        onPressed: _busy ? null : () => _editPresets(list),
                        icon: const Icon(Icons.edit_note, size: 20),
                        label: const Text('문구 편집'),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (var i = 0; i < list.items.length; i++)
                        ChoiceChip(
                          label: Text(list.items[i].label),
                          selected: _preset == i,
                          selectedColor: kAdminAccentSoft,
                          onSelected: _busy ? null : (_) => setState(() => _preset = i),
                        ),
                      ChoiceChip(
                        label: const Text('직접 쓰기'),
                        selected: _preset < 0,
                        selectedColor: kAdminAccentSoft,
                        onSelected: _busy ? null : (_) => setState(() => _preset = -1),
                      ),
                    ],
                  ),
                  if (picked != null && picked.usesMinutes) ...[
                    const SizedBox(height: 12),
                    const Text('남은 시간', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    _chips(_minuteChoices, _minutes, (m) => _minutes = m),
                  ],
                  if (picked == null) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _custom,
                      enabled: !_busy,
                      minLines: 2,
                      maxLines: 3,
                      maxLength: 80,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: '공지 문구',
                        hintText: '예: 10분 뒤 보드게임 퀴즈 이벤트가 시작돼요!',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const Text('직접 쓴 글은 보낼 때 영어·중국어·일본어로 자동 번역돼요(몇 초). 자주 쓰는 글은 [문구 편집]에 저장해 두면 번역을 한 번만 해요.',
                        style: TextStyle(fontSize: 12, color: Colors.black54, height: 1.4)),
                  ],
                  const SizedBox(height: 14),
                  const Text('보여 주는 시간', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  _chips(_showChoices, _showFor, (m) => _showFor = m),
                  const SizedBox(height: 16),
                  // 미리 보기
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF7EA),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFF0D9B5)),
                    ),
                    child: Text(
                      text.isEmpty ? '(문구를 써 주세요)' : text,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        height: 1.4,
                        color: text.isEmpty ? Colors.black38 : Colors.black87,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('닫기')),
            FilledButton.icon(
              onPressed: _busy || text.isEmpty ? null : () => _send(list),
              style: FilledButton.styleFrom(backgroundColor: kAdminAccent),
              icon: const Icon(Icons.campaign_rounded),
              label: const Text('모든 패드에 보내기'),
            ),
          ],
        );
      },
    );
  }
}

/// 214차: 미리 만든 문구 편집 — 이름표 + 문구({N} = 보낼 때 고르는 분), 추가·지우기·순서(↑↓)·기본으로 되돌리기
class _PresetEditor extends StatefulWidget {
  final PadNoticePresetList list;
  const _PresetEditor({required this.list});

  @override
  State<_PresetEditor> createState() => _PresetEditorState();
}

class _Row {
  final TextEditingController label;
  final TextEditingController text;
  _Row(String l, String t)
      : label = TextEditingController(text: l),
        text = TextEditingController(text: t);
  void dispose() {
    label.dispose();
    text.dispose();
  }
}

class _PresetEditorState extends State<_PresetEditor> {
  late final List<_Row> _rows = [for (final p in widget.list.items) _Row(p.label, p.text)];
  bool _saving = false;
  String? _error;

  static const _max = 12;

  @override
  void dispose() {
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  Future<void> _save({bool reset = false}) async {
    final items = <PadNoticePreset>[];
    if (!reset) {
      for (final r in _rows) {
        final t = r.text.text.trim();
        if (t.isEmpty) continue;
        final p = PadNoticePreset.fromJson({'label': r.label.text, 'text': t});
        if (p != null) items.add(p);
      }
      if (items.isEmpty) {
        setState(() => _error = '문구를 하나 이상 써 주세요. (기본 문구로 돌아가려면 [기본으로 되돌리기])');
        return;
      }
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await PadNoticeService.savePresets(reset ? null : items);
      if (!reset) TranslateSync.kick(); // 바뀐 문구만 서버가 한 번 번역
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '저장하지 못했어요: $e';
        });
      }
    }
  }

  void _move(int i, int d) => setState(() {
        final r = _rows.removeAt(i);
        _rows.insert(i + d, r);
      });

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('공지 문구 편집', style: TextStyle(fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: adminDialogWidth(context, 620),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                '• 문구에 {N}을 넣으면 보낼 때 남은 시간(분)을 골라 숫자로 바뀌어요. 예: 매장 마감까지 {N}분 남았어요.\n'
                '• 저장하면 바뀐 문구만 영어·중국어·일본어로 한 번 번역해 두고, 보낼 때는 번역하지 않아요.\n'
                '• 처음 들어 있던 기본 문구는 앱에 번역이 있어서 번역 비용이 없어요.',
                style: TextStyle(fontSize: 12.5, color: Colors.black54, height: 1.5),
              ),
              const SizedBox(height: 12),
              for (var i = 0; i < _rows.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 130,
                        child: TextField(
                          controller: _rows[i].label,
                          enabled: !_saving,
                          maxLength: 12,
                          decoration: const InputDecoration(labelText: '이름표', isDense: true, counterText: ''),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _rows[i].text,
                          enabled: !_saving,
                          minLines: 1,
                          maxLines: 3,
                          maxLength: 80,
                          decoration: const InputDecoration(labelText: '문구', isDense: true),
                        ),
                      ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: '위로',
                            visualDensity: VisualDensity.compact,
                            onPressed: _saving || i == 0 ? null : () => _move(i, -1),
                            icon: const Icon(Icons.arrow_upward, size: 18),
                          ),
                          IconButton(
                            tooltip: '아래로',
                            visualDensity: VisualDensity.compact,
                            onPressed: _saving || i == _rows.length - 1 ? null : () => _move(i, 1),
                            icon: const Icon(Icons.arrow_downward, size: 18),
                          ),
                        ],
                      ),
                      IconButton(
                        tooltip: '지우기',
                        onPressed: _saving
                            ? null
                            : () => setState(() {
                                  _rows.removeAt(i).dispose();
                                }),
                        icon: const Icon(Icons.close, color: Color(0xFFB33A2A)),
                      ),
                    ],
                  ),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _saving || _rows.length >= _max ? null : () => setState(() => _rows.add(_Row('', ''))),
                  icon: const Icon(Icons.add),
                  label: Text(_rows.length >= _max ? '문구는 $_max개까지' : '문구 추가'),
                ),
              ),
              if (_error != null) Text(_error!, style: const TextStyle(color: Colors.redAccent)),
            ],
          ),
        ),
      ),
      actions: [
        if (widget.list.custom)
          TextButton(
            onPressed: _saving ? null : () => _save(reset: true),
            child: const Text('기본으로 되돌리기'),
          ),
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('취소')),
        FilledButton(
          onPressed: _saving ? null : _save,
          style: FilledButton.styleFrom(backgroundColor: kAdminAccent),
          child: const Text('저장'),
        ),
      ],
    );
  }
}

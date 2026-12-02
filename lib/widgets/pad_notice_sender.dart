import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:boardpad/l10n/guest_language.dart';
import 'package:boardpad/services/pad_notice.dart';
import 'package:boardpad/services/room_settings_service.dart';
import 'package:boardpad/services/store_features.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/usage_meter.dart';
import 'package:boardpad/services/translate_sync.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_dialog_width.dart';
import 'package:boardpad/widgets/home/home_theme.dart';
import 'package:boardpad/widgets/pad_notice_overlay.dart' show PadNoticeText;

/// 206차: 관리자 — 매장 손님 패드에 팝업 공지 보내기
/// 214차: 미리 만든 문구를 매장이 고쳐 저장([문구 편집]) — 번역은 저장할 때 한 번만
/// 220차: 창(팝업) → 탭 화면(관리자 웹 '패드 공지 보내기' = AdminPadNoticeScreen, 관리자 패드 [패드 공지] = openPadNoticeScreen)
///   · 오른쪽 미리보기 = 손님 패드 공지 창과 같은 모양·같은 글 폭·같은 글자 배율 → 글을 눌러 바로 고침(Enter 줄바꿈, 최대 3줄)
///   · 직접 쓰기(이번 한 번) · 받을 방(모든 방 / 방 고르기) + 손님이 있는 방에만 · 손님 없는 방 공지는 30초 뒤 닫힘(패드)
///   · 미리 만든 문구를 고쳐 쓰면 이번에만 — [문구로 저장]을 누르면 그 문구에 저장
/// 223차: 토스 포스 연동 매장이면 방 번호 칩에 '포스에 손님 있음'(사람 표시) + [포스에 손님 있는 방 고르기].
///   roomStatus 컬렉션(방 수만큼 문서)을 이 화면이 열려 있는 동안만 구독 — 연동 안 한 매장은 구독 안 함.
///   관리자 패드에서는 주문현황과 같은 화면의 탭(AdminOrderScreen)으로 들어감

/// 관리자 패드: 주문현황 위 [패드 공지] → 이 화면을 위에 띄움 (뒤로 가기로 돌아옴)
Future<void> openPadNoticeScreen(BuildContext context) => Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          backgroundColor: const Color(0xFFF4F6F8),
          appBar: AppBar(
            backgroundColor: kAdminAccent,
            foregroundColor: Colors.white,
            title: const Text('패드 공지 보내기', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          body: const SafeArea(child: PadNoticePanel()),
        ),
      ),
    );

/// 예전 이름 (206차 창) — 이제 화면을 엶
Future<void> showPadNoticeSender(BuildContext context) => openPadNoticeScreen(context);

/// 줄바꿈 두 번(3줄)까지만 입력
class _ThreeLines extends TextInputFormatter {
  const _ThreeLines();
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) =>
      '\n'.allMatches(newValue.text).length > 2 ? oldValue : newValue;
}

/// 공지 보내기 본문 (관리자 웹 화면·관리자 패드 화면 공용)
class PadNoticePanel extends StatefulWidget {
  const PadNoticePanel({super.key});

  @override
  State<PadNoticePanel> createState() => _PadNoticePanelState();
}

class _PadNoticePanelState extends State<PadNoticePanel> {
  // 구독은 한 번만 (100차 규칙)
  late final Stream<PadNotice?> _current = PadNoticeService.watch();
  late final Stream<PadNoticePresetList> _presetStream = PadNoticeService.watchPresets();
  late final Stream<int> _roomCount = RoomSettingsService.watchCount();

  final _draft = TextEditingController(); // 보낼 글 (미리보기에서 바로 고침)
  final _draftFocus = FocusNode();
  int _preset = 0; // 문구 번호, -1 = 직접 쓰기
  bool _presetLoaded = false;
  int _minutes = 30; // {N}분
  int _showFor = 600; // 보여 주는 시간(초) — 229차: 분 → 초 (30초·1분·3분 추가)
  bool _allRooms = true;
  final Set<int> _rooms = {};
  bool _occupiedOnly = false;
  StreamSubscription<StoreFeatures>? _featSub; // 223차
  StreamSubscription? _posSub; // 223차: roomStatus (토스 연동 매장만)
  bool _toss = false;
  Set<int> _posRooms = const {}; // 223차: 포스에 손님이 있는 방
  bool _editing = false; // 미리보기 글을 고치는 중
  bool _busy = false;
  PadNoticePresetList _list = PadNoticePresetList.defaults;

  static const _minuteChoices = [5, 10, 15, 20, 30, 60];
  static const _showChoices = [30, 60, 180, 300, 600, 1800, 3600]; // 초 (229차: 30초·1분·3분 추가)

  @override
  void initState() {
    super.initState();
    _draft.text = defaultPadNoticePresets.first.textWith(_minutes);
    _draftFocus.addListener(() {
      if (!_draftFocus.hasFocus && _editing && mounted) setState(() => _editing = false);
    });
    _featSub = StoreFeaturesService.watch().listen((f) => _watchPos(f.tossPos));
  }

  // 223차: 토스 포스 연동 매장 — 방마다 포스에 손님이 있는지 (PadNotice.posBusyOf — 손님 패드와 같은 기준)
  void _watchPos(bool on) {
    if (on == _toss) return;
    _posSub?.cancel();
    _posSub = null;
    _toss = on;
    _posRooms = const {};
    if (mounted) setState(() {});
    if (!on) return;
    _posSub = StoreScope.col('roomStatus').snapshots().metered().listen((s) {
      final busy = <int>{};
      for (final d in s.docs) {
        final r = int.tryParse(d.id);
        if (r != null && PadNotice.posBusyOf(d.data())) busy.add(r);
      }
      if (mounted) setState(() => _posRooms = busy);
    }, onError: (e) => debugPrint('PadNoticePanel roomStatus: $e'));
  }

  @override
  void dispose() {
    _featSub?.cancel();
    _posSub?.cancel();
    _draft.dispose();
    _draftFocus.dispose();
    super.dispose();
  }

  PadNoticePreset? get _picked => _preset >= 0 && _preset < _list.items.length ? _list.items[_preset] : null;

  /// 고른 문구 그대로의 글 (직접 쓰기면 null)
  String? get _presetText => _picked?.textWith(_minutes);

  /// 미리보기에서 고쳤는지 (줄바꿈만 바꾼 건 안 고친 것으로 — 번역은 그대로 씀)
  bool get _edited => _presetText != null && !PadNoticePresetList.sameWords(_draft.text, _presetText!);

  void _pick(int i) {
    setState(() {
      _preset = i;
      _draft.text = i < 0 ? '' : _list.items[i].textWith(_minutes);
      _editing = i < 0;
    });
    if (i < 0) WidgetsBinding.instance.addPostFrameCallback((_) => _draftFocus.requestFocus());
  }

  void _setMinutes(int m) {
    final before = _presetText;
    final old = _minutes;
    setState(() {
      _minutes = m;
      // 고치지 않았으면(줄바꿈만 바꾼 것 포함) 글 속 분 숫자만 바꿈 — 나눈 줄은 그대로
      if (before != null && PadNoticePresetList.sameWords(_draft.text, before)) {
        _draft.text = _draft.text.replaceFirst(RegExp('(?<!\\d)$old(?!\\d)'), '$m');
      }
    });
  }

  Future<void> _send() async {
    final text = _draft.text.trim();
    if (text.isEmpty || _busy) return;
    if (!_allRooms && _rooms.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('받을 방을 하나 이상 골라 주세요.')));
      return;
    }
    final p = _picked;
    final sameAsPreset = p != null && !_edited;
    final builtIn = sameAsPreset && PadNoticePresetList.isBuiltIn(p);
    final translations =
        sameAsPreset && !builtIn ? _list.translationsFor(p, _minutes, sentText: text) : const <String, dynamic>{};
    setState(() => _busy = true);
    try {
      await PadNoticeService.send(
        text,
        Duration(seconds: _showFor),
        translations: translations,
        builtIn: builtIn,
        rooms: _allRooms ? const [] : (_rooms.toList()..sort()),
        occupiedOnly: _occupiedOnly,
      );
      // 번역이 없는 글(직접 쓴 글·고친 글·번역이 아직 없는 문구)만 서버 번역 (몇 초 뒤 패드 창 글이 바뀜)
      if (!builtIn && !(sameAsPreset && _list.translatedReady(p))) TranslateSync.kick();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${_targetLabel()}에 공지를 보냈어요.')));
      // 직접 쓴 글은 한 번 쓰고 비움
      if (_preset < 0) _draft.clear();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('보내지 못했어요: $e')));
    }
    if (mounted) setState(() => _busy = false);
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

  /// 고친 글을 그 문구에 저장 — 분 숫자는 다시 {N}으로
  Future<void> _saveAsPreset() async {
    final p = _picked;
    if (p == null) return;
    var text = _draft.text.trim();
    if (p.usesMinutes) text = text.replaceFirst(RegExp('(?<!\\d)$_minutes(?!\\d)'), PadNoticePreset.minutesMark);
    final items = [for (var i = 0; i < _list.items.length; i++) i == _preset ? PadNoticePreset(p.label, text) : _list.items[i]];
    setState(() => _busy = true);
    try {
      await PadNoticeService.savePresets(items);
      TranslateSync.kick();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text("'${p.label}' 문구로 저장했어요. 외국어 번역은 몇 초 안에 끝나요(한 번만).")));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('저장하지 못했어요: $e')));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _editPresets() async {
    final saved = await showDialog<bool>(context: context, builder: (_) => _PresetEditor(list: _list));
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('문구를 저장했어요. 외국어 번역은 몇 초 안에 끝나요(한 번만).')));
    }
  }

  String _targetLabel() {
    final where = _allRooms ? '모든 방' : '${(_rooms.toList()..sort()).join('·')}번 방';
    return _occupiedOnly ? '$where 중 손님이 있는 방' : where;
  }

  Widget _minuteChips(List<int> values, int selected, ValueChanged<int> onPick, {bool seconds = false}) => Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final v in values)
            ChoiceChip(
              // 229차: 보여 주는 시간은 초 단위 — 60초 미만은 'N초'
              label: Text(seconds ? (v < 60 ? '$v초' : '${v ~/ 60}분') : '$v분'),
              selected: v == selected,
              selectedColor: kAdminAccentSoft,
              onSelected: _busy ? null : (_) => onPick(v),
            ),
        ],
      );

  Widget _section(String title, Widget child, {String? hint, Widget? trailing}) => Padding(
        padding: const EdgeInsets.only(bottom: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(child: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold))),
              ?trailing,
            ]),
            const SizedBox(height: 8),
            child,
            if (hint != null) ...[
              const SizedBox(height: 6),
              Text(hint, style: const TextStyle(fontSize: 12, color: Colors.black54, height: 1.4)),
            ],
          ],
        ),
      );

  Widget _card(Widget child) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
        child: child,
      );

  /// 왼쪽: 문구·시간·받을 방
  Widget _settings(int roomCount) {
    final picked = _picked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 지금 보내 둔 공지
        StreamBuilder<PadNotice?>(
          stream: _current,
          builder: (context, snap) {
            final n = snap.data;
            if (n == null || !n.activeAt(DateTime.now())) return const SizedBox.shrink();
            final t = n.expiresAt;
            final where = [
              n.rooms.isEmpty ? '모든 방' : '${n.rooms.join('·')}번 방',
              if (n.occupiedOnly) '손님 있는 방만',
            ].join(' · ');
            return Container(
              margin: const EdgeInsets.only(bottom: 16),
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
              decoration: BoxDecoration(color: const Color(0xFFFFF4E5), borderRadius: BorderRadius.circular(12)),
              child: Row(
                children: [
                  const Icon(Icons.campaign_rounded, color: kOrange),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '지금 보내 둔 공지 ($where${t == null ? '' : ' · ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}까지'})\n${PadNotice.oneLine(n.text)}',
                      style: const TextStyle(height: 1.45),
                    ),
                  ),
                  TextButton(onPressed: _busy ? null : _clear, child: const Text('지금 내리기')),
                ],
              ),
            );
          },
        ),
        _card(Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _section(
              '보낼 문구',
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (var i = 0; i < _list.items.length; i++)
                    ChoiceChip(
                      label: Text(_list.items[i].label),
                      selected: _preset == i,
                      selectedColor: kAdminAccentSoft,
                      onSelected: _busy ? null : (_) => _pick(i),
                    ),
                  ChoiceChip(
                    avatar: const Icon(Icons.edit, size: 16),
                    label: const Text('직접 쓰기 (이번 한 번)'),
                    selected: _preset < 0,
                    selectedColor: kAdminAccentSoft,
                    onSelected: _busy ? null : (_) => _pick(-1),
                  ),
                ],
              ),
              trailing: TextButton.icon(
                onPressed: _busy ? null : _editPresets,
                icon: const Icon(Icons.edit_note, size: 20),
                label: const Text('문구 편집'),
              ),
              hint: _preset < 0
                  ? '미리보기 칸에 바로 써요. 이번 한 번만 보내고 저장하지 않아요(외국어는 보낼 때 자동 번역).'
                  : '미리보기에서 글을 눌러 고칠 수 있어요. 고친 글은 이번에만 — 계속 쓰려면 [문구로 저장].',
            ),
            if (picked != null && picked.usesMinutes)
              _section('남은 시간', _minuteChips(_minuteChoices, _minutes, _setMinutes)),
            _section(
              '받을 방',
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: true, label: Text('모든 방'), icon: Icon(Icons.select_all)),
                      ButtonSegment(value: false, label: Text('방 고르기'), icon: Icon(Icons.meeting_room_outlined)),
                    ],
                    selected: {_allRooms},
                    showSelectedIcon: false,
                    onSelectionChanged: _busy ? null : (v) => setState(() => _allRooms = v.first),
                  ),
                  if (!_allRooms) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (var r = 1; r <= roomCount; r++)
                          FilterChip(
                            // 223차: 포스에 손님이 있는 방은 사람 표시
                            label: _posRooms.contains(r)
                                ? Row(mainAxisSize: MainAxisSize.min, children: [
                                    Text('$r번'),
                                    const SizedBox(width: 3),
                                    const Icon(Icons.person, size: 15, color: kAdminAccent),
                                  ])
                                : Text('$r번'),
                            selected: _rooms.contains(r),
                            selectedColor: kAdminAccentSoft,
                            checkmarkColor: kAdminAccent,
                            onSelected: _busy ? null : (on) => setState(() => on ? _rooms.add(r) : _rooms.remove(r)),
                          ),
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() => _rooms.length == roomCount
                                  ? _rooms.clear()
                                  : _rooms.addAll([for (var r = 1; r <= roomCount; r++) r])),
                          child: Text(_rooms.length == roomCount ? '모두 빼기' : '모두 고르기'),
                        ),
                        if (_toss)
                          TextButton.icon(
                            onPressed: _busy || _posRooms.isEmpty
                                ? null
                                : () => setState(() => _rooms
                                  ..clear()
                                  ..addAll(_posRooms.where((r) => r <= roomCount))),
                            icon: const Icon(Icons.person, size: 18),
                            label: const Text('포스에 손님 있는 방 고르기'),
                          ),
                      ],
                    ),
                    if (_toss)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          _posRooms.isEmpty
                              ? '지금 포스에 계산서가 열린 방이 없어요.'
                              : '사람 표시 = 토스 포스에 계산서가 열린 방 (${_posRooms.length}개)',
                          style: const TextStyle(fontSize: 12, color: Colors.black54),
                        ),
                      ),
                  ],
                  const SizedBox(height: 6),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _occupiedOnly,
                    onChanged: _busy ? null : (v) => setState(() => _occupiedOnly = v ?? false),
                    title: const Text('손님이 있는 방에만'),
                    subtitle: Text(
                        _toss
                            ? '토스 포스에 계산서가 열려 있거나, 최근 30분 안에 손님이 태블릿을 누른 방에만 떠요.'
                            : '최근 30분 안에 손님이 태블릿을 누른 방에만 떠요.',
                        style: const TextStyle(fontSize: 12)),
                  ),
                ],
              ),
              hint: _toss
                  ? '손님이 없는 방(포스 계산서가 없고 30분 넘게 아무도 안 누른 태블릿)에 뜬 공지는 30초 뒤 저절로 닫혀요.'
                  : '손님이 없는 방(30분 넘게 아무도 안 누른 태블릿)에 뜬 공지는 30초 뒤 저절로 닫혀요.',
            ),
            _section('보여 주는 시간', _minuteChips(_showChoices, _showFor, (s) => setState(() => _showFor = s), seconds: true),
                hint: '손님이 [확인]을 누르거나 이 시간이 지나면 닫혀요.'),
          ],
        )),
      ],
    );
  }

  /// 오른쪽: 손님 패드 공지 창 미리보기 — 글을 눌러 바로 고침
  Widget _preview() {
    final text = _draft.text;
    // 패드와 같은 글 폭·글자 배율·낱말 단위 줄바꿈으로 몇 줄인지
    final painter = TextPainter(
      text: TextSpan(text: koreanKeepAll(text.isEmpty ? ' ' : text), style: PadNoticeText.style),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      textScaler: const TextScaler.linear(kGuestTextScale),
    )..layout(maxWidth: PadNoticeText.width);
    final lines = text.trim().isEmpty ? 0 : painter.computeLineMetrics().length;
    painter.dispose();
    final edited = _edited;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('미리보기 — 손님 패드에 이렇게 떠요', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        const Text('글을 눌러 바로 고쳐요. Enter로 줄을 나눌 수 있어요(최대 3줄).',
            style: TextStyle(fontSize: 12, color: Colors.black54)),
        const SizedBox(height: 10),
        // 어두운 배경 + 흰 카드 (pad_notice_overlay.dart와 같은 모양·크기)
        Container(
          padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 12),
          decoration: BoxDecoration(color: const Color(0xFF5A5A5A), borderRadius: BorderRadius.circular(16)),
          child: Center(
            // 229차: 미리보기를 왼쪽에 크게 — 칸이 넓으면 패드 창보다 1.4배까지 키워 보여 줌(줄바꿈은 패드와 같음)
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: (PadNoticeText.width + 72) * 1.4),
              child: FittedBox(
              fit: BoxFit.contain,
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(kGuestTextScale)),
                child: Container(
                  width: PadNoticeText.width + 72,
                  padding: const EdgeInsets.fromLTRB(36, 32, 36, 28),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(28)),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 72,
                        height: 72,
                        decoration: BoxDecoration(color: kOrange.withValues(alpha: 0.12), shape: BoxShape.circle),
                        child: const Icon(Icons.campaign_rounded, color: kOrange, size: 40),
                      ),
                      const SizedBox(height: 16),
                      const Text('매장 안내', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: kMuted)),
                      const SizedBox(height: 12),
                      if (_editing || text.isEmpty)
                        TextField(
                          controller: _draft,
                          focusNode: _draftFocus,
                          enabled: !_busy,
                          autofocus: _editing,
                          minLines: 1,
                          maxLines: 3,
                          maxLength: 120,
                          keyboardType: TextInputType.multiline,
                          inputFormatters: const [_ThreeLines()],
                          textAlign: TextAlign.center,
                          style: PadNoticeText.style,
                          onTap: () => setState(() => _editing = true),
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            hintText: '공지 문구를 써 주세요',
                            counterText: '',
                            border: InputBorder.none,
                            filled: true,
                            fillColor: Color(0xFFFFF7EA),
                          ),
                        )
                      else
                        // 고치지 않을 때는 패드와 똑같이(낱말 단위 줄바꿈) 그림 — 누르면 고치기
                        Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: _busy
                                ? null
                                : () {
                                    setState(() => _editing = true);
                                    WidgetsBinding.instance.addPostFrameCallback((_) => _draftFocus.requestFocus());
                                  },
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              decoration: BoxDecoration(
                                border: Border.all(color: const Color(0x22000000), style: BorderStyle.solid),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: PadNoticeText(koreanKeepAll(text)),
                            ),
                          ),
                        ),
                      const SizedBox(height: 28),
                      Container(
                        width: double.infinity,
                        height: 60,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: kOrange, borderRadius: BorderRadius.circular(18)),
                        child: const Text('확인',
                            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white)),
                      ),
                    ],
                  ),
                ),
              ),
            )),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                lines > 3
                    ? '패드에서 $lines줄로 보여요 — 글을 줄이거나 직접 줄을 나눠 주세요.'
                    : (lines == 0 ? '' : '패드에서 $lines줄로 보여요.'),
                style: TextStyle(fontSize: 12.5, color: lines > 3 ? Colors.red.shade700 : Colors.black54),
              ),
            ),
            if (_editing)
              TextButton(
                onPressed: () {
                  _draftFocus.unfocus();
                  setState(() => _editing = false);
                },
                child: const Text('다 고침 (패드 모양으로 보기)'),
              ),
          ],
        ),
        if (edited) ...[
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text("'${_picked!.label}' 문구를 고쳤어요 (이번에만)", style: const TextStyle(fontSize: 12.5, color: Colors.black54)),
              TextButton(
                onPressed: _busy ? null : () => setState(() => _draft.text = _presetText!),
                child: const Text('원래 문구로'),
              ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _saveAsPreset,
                icon: const Icon(Icons.save_outlined, size: 18),
                label: const Text('문구로 저장'),
              ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        SizedBox(
          height: 56,
          child: FilledButton.icon(
            onPressed: _busy || text.trim().isEmpty || (!_allRooms && _rooms.isEmpty) ? null : _send,
            style: FilledButton.styleFrom(backgroundColor: kAdminAccent),
            icon: const Icon(Icons.campaign_rounded),
            // 223차: 방을 많이 고르면 글이 길어져 넘치던 것 — 한 줄로 줄임(버튼이 글을 Flexible로 감쌈)
            label: Text('${_targetLabel()}에 보내기',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<PadNoticePresetList>(
      stream: _presetStream,
      builder: (context, presetSnap) {
        if (presetSnap.hasData) {
          final next = presetSnap.data!;
          // 처음 받은 문구 목록이 매장 것이면 첫 문구로 글을 맞춤 (기본 문구 글 그대로일 때만)
          if (!_presetLoaded) {
            _presetLoaded = true;
            if (_preset == 0 && next.items.isNotEmpty && _draft.text == defaultPadNoticePresets.first.textWith(_minutes)) {
              _draft.text = next.items.first.textWith(_minutes);
            }
          }
          _list = next;
          if (_preset >= _list.items.length) _preset = _list.items.isEmpty ? -1 : 0;
        }
        return StreamBuilder<int>(
          stream: _roomCount,
          builder: (context, roomSnap) {
            final roomCount = roomSnap.data ?? RoomSettingsService.defaultCount;
            return LayoutBuilder(
              builder: (context, c) {
                // 223차: 1100 → 860 (관리자 패드 태블릿 가로 화면에서도 미리보기·[보내기]가 옆에 보이게), 좁으면 미리보기가 위
                final wide = c.maxWidth >= 860;
                final pad = EdgeInsets.all(c.maxWidth < 700 ? 16 : 24);
                if (!wide) {
                  return SingleChildScrollView(
                    padding: pad,
                    child: Column(children: [_card(_preview()), const SizedBox(height: 20), _settings(roomCount)]),
                  );
                }
                return SingleChildScrollView(
                  padding: pad,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    // 229차: 미리보기 왼쪽(크게) · 설정 오른쪽 (사용자 2026-12-02)
                    children: [
                      Expanded(flex: 6, child: _card(_preview())),
                      const SizedBox(width: 24),
                      Expanded(flex: 5, child: _settings(roomCount)),
                    ],
                  ),
                );
              },
            );
          },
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

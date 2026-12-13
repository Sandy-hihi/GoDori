import 'dart:async';

import 'package:flutter/material.dart';
import 'package:boardpad/widgets/unsaved_guard.dart';
import 'package:flutter/services.dart';

import 'package:boardpad/services/room_settings_service.dart';

const _navy = Color(0xFF1E2B3C);

/// 224차: 관리자 웹 '매장 설정' — 방 이름 카드
///   ① 기본 표시: 이름을 따로 안 정한 방을 '10번 룸' / '10번 방' / '10번' 중 하나로
///   ② 방마다 자유 이름(10자까지, 예: 카운터) + 외국어 손님 화면 이름(20자까지, 비우면 한국어 이름 그대로)
///   손님 패드 홈 '지금 이용 중인 방'·음식 주문, 관리자 방 현황판·주문현황·직원 호출·주문 기록이 같은 이름을 씀.
///   패드 로그인·주문·토스 테이블 연결은 지금처럼 방 번호.
class RoomNamesCard extends StatefulWidget {
  const RoomNamesCard({super.key});

  @override
  State<RoomNamesCard> createState() => _RoomNamesCardState();
}

class _RoomNamesCardState extends State<RoomNamesCard> {
  RoomNames? _saved;
  String _format = 'room';
  int _count = RoomSettingsService.defaultCount;
  bool _countLoaded = false;
  bool _saving = false;
  bool _showList = false;
  StreamSubscription<int>? _countSub;
  final _name = <int, TextEditingController>{};
  final _en = <int, TextEditingController>{};

  TextEditingController _nameOf(int n) => _name.putIfAbsent(n, () => TextEditingController()..addListener(_changed));
  TextEditingController _enOf(int n) => _en.putIfAbsent(n, () => TextEditingController()..addListener(_changed));

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    UnsavedGuard.instance.register(this, label: '방 이름', isDirty: () => _dirty, save: _save); // 372차
    _countSub = RoomSettingsService.watchCount().listen((n) {
      if (mounted) {
        setState(() {
          _count = n;
          _countLoaded = true;
        });
      }
    });
    RoomNamesService.load().then((names) {
      if (!mounted) return;
      setState(() => _apply(names));
    });
  }

  void _apply(RoomNames names) {
    _saved = names;
    _format = names.format;
    for (var n = 1; n <= RoomSettingsService.maxCount; n++) {
      _nameOf(n).text = names.names[n] ?? '';
      _enOf(n).text = names.namesEn[n] ?? '';
    }
    if (names.names.isNotEmpty) _showList = true;
  }

  @override
  void dispose() {
    UnsavedGuard.instance.unregister(this);
    _countSub?.cancel();
    for (final c in [..._name.values, ..._en.values]) {
      c.dispose();
    }
    super.dispose();
  }

  static String _clean(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

  /// 지금 화면 값 (방 개수보다 큰 번호의 이름도 남겨 둠 — 방을 다시 늘리면 되살아남)
  RoomNames get _current {
    final names = <int, String>{};
    final en = <int, String>{};
    for (var n = 1; n <= RoomSettingsService.maxCount; n++) {
      final k = _clean(_nameOf(n).text);
      if (k.isEmpty) continue;
      names[n] = k;
      final e = _clean(_enOf(n).text);
      if (e.isNotEmpty) en[n] = e;
    }
    return RoomNames(format: _format, names: names, namesEn: en);
  }

  bool get _dirty {
    final s = _saved;
    if (s == null) return false;
    final c = _current;
    return c.format != s.format || !_sameMap(c.names, s.names) || !_sameMap(c.namesEn, s.namesEn);
  }

  static bool _sameMap(Map<int, String> a, Map<int, String> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  /// 같은 이름 두 방, 다른 방의 기본 표시와 같은 이름 → 헷갈려서 막음
  String? get _problem {
    final c = _current;
    final seen = <String, int>{};
    for (var n = 1; n <= _count; n++) {
      final l = c.label(n);
      final before = seen[l];
      if (before != null) return '$before번과 $n번 방 이름이 둘 다 \'$l\'이에요. 다르게 정해 주세요.';
      seen[l] = n;
    }
    return null;
  }

  Future<void> _save() async {
    final problem = _problem;
    if (problem != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(problem)));
      return;
    }
    setState(() => _saving = true);
    final names = _current;
    try {
      await RoomNamesService.save(names, _count);
      if (!mounted) return;
      setState(() => _saved = names);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('저장했어요. 손님 패드와 관리자 화면에 바로 반영돼요.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('저장하지 못했어요. Firestore 규칙(배포 5번)을 확인해 주세요. ($e)')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _formatChip(String f) {
    final selected = _format == f;
    return ChoiceChip(
      label: Text('10${RoomNames.suffixes[f]}', style: TextStyle(fontWeight: selected ? FontWeight.bold : FontWeight.normal)),
      selected: selected,
      onSelected: (_) => setState(() => _format = f),
      selectedColor: _navy.withValues(alpha: 0.12),
    );
  }

  Widget _row(int n) {
    final fmt = RoomNames(format: _format);
    final hasName = _clean(_nameOf(n).text).isNotEmpty;
    final narrow = MediaQuery.sizeOf(context).width < 700;
    final name = TextField(
      controller: _nameOf(n),
      maxLength: RoomNames.maxName,
      inputFormatters: [FilteringTextInputFormatter.deny(RegExp(r'[\n\r]'))],
      decoration: InputDecoration(
        isDense: true,
        counterText: '',
        border: const OutlineInputBorder(),
        hintText: fmt.defaultLabel(n),
        labelText: '이름 (${RoomNames.maxName}자까지)',
      ),
    );
    final en = TextField(
      controller: _enOf(n),
      enabled: hasName,
      maxLength: RoomNames.maxEnName,
      inputFormatters: [FilteringTextInputFormatter.deny(RegExp(r'[\n\r]'))],
      decoration: InputDecoration(
        isDense: true,
        counterText: '',
        border: const OutlineInputBorder(),
        hintText: hasName ? '비우면 한국어 이름 그대로' : 'Room $n',
        labelText: '외국어 화면 이름 (영어)',
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: narrow
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('$n번', style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              name,
              const SizedBox(height: 6),
              en,
            ])
          : Row(children: [
              SizedBox(width: 48, child: Text('$n번', style: const TextStyle(fontWeight: FontWeight.bold))),
              Expanded(flex: 3, child: name),
              const SizedBox(width: 10),
              Expanded(flex: 3, child: en),
              const SizedBox(width: 10),
              SizedBox(
                width: 120,
                child: Text('→ ${_current.label(n)}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.black54)),
              ),
            ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loaded = _saved != null && _countLoaded;
    final dirty = loaded && _dirty;
    final custom = _current.names.keys.where((n) => n <= _count).length;
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxWidth: 960),
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
      child: !loaded
          ? const SizedBox(height: 80, child: Center(child: CircularProgressIndicator()))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('방 이름', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                const Text(
                  '손님 패드 홈(지금 이용 중인 방)·음식 주문과 관리자 방 현황판·주문현황·직원 호출에 보이는 이름이에요. '
                  '패드 로그인과 주문은 지금처럼 방 번호로 해요.',
                  style: TextStyle(color: Colors.black54),
                ),
                const SizedBox(height: 18),
                const Text('기본 표시', style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Wrap(spacing: 8, children: [for (final f in RoomNames.formats) _formatChip(f)]),
                const SizedBox(height: 18),
                InkWell(
                  onTap: () => setState(() => _showList = !_showList),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(children: [
                      Icon(_showList ? Icons.expand_less : Icons.expand_more),
                      const SizedBox(width: 6),
                      Text('방마다 이름 정하기 (예: 카운터)${custom > 0 ? ' · $custom개 정함' : ''}',
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                    ]),
                  ),
                ),
                if (_showList) ...[
                  const SizedBox(height: 4),
                  const Text('비워 두면 기본 표시를 써요. 외국어 화면 이름은 영어·중국어·일본어 손님 화면에 그대로 보여요.',
                      style: TextStyle(color: Colors.black45, fontSize: 13)),
                  const SizedBox(height: 12),
                  for (var n = 1; n <= _count; n++) _row(n),
                ],
                const SizedBox(height: 12),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: (!dirty || _saving) ? null : _save,
                      icon: _saving
                          ? const SizedBox(
                              width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.save_outlined),
                      label: const Text('저장', style: TextStyle(fontWeight: FontWeight.bold)),
                      style: FilledButton.styleFrom(backgroundColor: _navy, minimumSize: const Size(110, 48)),
                    ),
                    if (dirty)
                      TextButton(
                        onPressed: () => setState(() => _apply(_saved!)),
                        child: const Text('원래대로'),
                      ),
                  ],
                ),
              ],
            ),
    );
  }
}

import 'package:flutter/material.dart';

import 'package:boardpad/services/game_catalog.dart';
import 'package:boardpad/services/popular_rank_service.dart';
import 'package:boardpad/widgets/admin_dialog_width.dart';

/// 197차: 관리자 웹 홈 화면 꾸미기 → '인기 보드게임 순위' 위젯 설정 창
/// - 1~10위 줄마다: 고정한 게임(📌) 또는 지금 자동으로 들어갈 게임(회색). [고정]·[바꾸기]·[자동으로]
/// - 아래: 자동 순위(최근 30일 점수 — 상세 1 · 검색해서 연 것 +2 · 룰 영상 3) + [지금 다시 계산]
/// 돌려주는 값 = 새 options (pins만 바꾸고 나머지는 그대로). 취소면 null
Future<Map<String, dynamic>?> showPopularRankEditor(BuildContext context, Map<String, dynamic> options) {
  return showDialog<Map<String, dynamic>>(
    context: context,
    builder: (_) => _PopularRankEditor(options: options),
  );
}

const _accent = Color(0xFFE2711D);

class _PopularRankEditor extends StatefulWidget {
  final Map<String, dynamic> options;
  const _PopularRankEditor({required this.options});

  @override
  State<_PopularRankEditor> createState() => _PopularRankEditorState();
}

class _PopularRankEditorState extends State<_PopularRankEditor> {
  late final Map<int, String> _pins = {for (final p in popularPinsOf(widget.options)) p.rank: p.gameId};
  Map<String, Map<String, dynamic>> _games = {};
  PopularAuto _auto = const PopularAuto();
  bool _loading = true;
  bool _refreshing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([GameCatalog.load(), PopularRankService.load(force: true)]);
      if (!mounted) return;
      final list = results[0] as List<Map<String, dynamic>>;
      setState(() {
        _games = {for (final g in list) (g['_docId'] ?? '').toString(): g}..remove('');
        _auto = results[1] as PopularAuto;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '불러오지 못했어요: $e';
        });
      }
    }
  }

  Future<void> _refresh() async {
    setState(() {
      _refreshing = true;
      _error = null;
    });
    try {
      final a = await PopularRankService.refreshNow();
      if (mounted) setState(() => _auto = a);
    } catch (e) {
      if (mounted) setState(() => _error = '$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  String _name(String id) => (_games[id]?['title'] ?? '(매장에 없는 게임)').toString();

  List<PopularPin> get _pinList => [for (final e in _pins.entries) PopularPin(e.key, e.value)]
    ..sort((a, b) => a.rank.compareTo(b.rank));

  Future<void> _pick(int rank) async {
    final id = await showDialog<String>(context: context, builder: (_) => _GamePicker(games: _games));
    if (id == null || !mounted) return;
    setState(() {
      _pins.removeWhere((r, g) => g == id); // 같은 게임이 다른 순위에 고정돼 있었으면 옮김
      _pins[rank] = id;
    });
  }

  @override
  Widget build(BuildContext context) {
    final entries = buildPopularRanks(auto: _auto, pins: _pinList, exists: _games.containsKey);
    final byRank = {for (final e in entries) e.rank: e};
    return AlertDialog(
      title: const Text('인기 보드게임 순위', style: TextStyle(fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: adminDialogWidth(context, 620),
        child: _loading
            ? const SizedBox(height: 200, child: Center(child: CircularProgressIndicator()))
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      '원하는 순위에 게임을 고정하면 그 자리는 항상 그 게임이 나오고, 나머지 자리는 자동 순위로 채워져요. '
                      '게임이 모자라면 빈자리 없이 앞으로 당겨져요.',
                      style: TextStyle(fontSize: 12.5, color: Colors.black54, height: 1.4),
                    ),
                    const SizedBox(height: 12),
                    for (var r = 1; r <= kPopularSize; r++) _rankRow(r, byRank),
                    const Divider(height: 28),
                    _autoSection(),
                    if (_error != null) ...[
                      const SizedBox(height: 8),
                      Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 12.5)),
                    ],
                  ],
                ),
              ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
        FilledButton(
          onPressed: _loading
              ? null
              : () => Navigator.pop(context, {
                    ...widget.options,
                    'pins': [for (final p in _pinList) p.toJson()],
                  }),
          style: FilledButton.styleFrom(backgroundColor: _accent),
          child: const Text('저장'),
        ),
      ],
    );
  }

  // 1~10위 한 줄 — 고정이면 주황 📌, 아니면 지금 자동으로 들어갈 게임(회색)
  Widget _rankRow(int rank, Map<int, PopularEntry> byRank) {
    final pinned = _pins[rank];
    final auto = pinned == null ? byRank[rank] : null;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: pinned != null ? const Color(0xFFFFF3E9) : const Color(0xFFF7F6F3),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(children: [
        SizedBox(
          width: 34,
          child: Text('$rank위', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
        ),
        if (pinned != null) const Icon(Icons.push_pin, size: 16, color: _accent),
        if (pinned != null) const SizedBox(width: 4),
        Expanded(
          child: Text(
            pinned != null
                ? _name(pinned)
                : (auto != null ? '자동 · ${_name(auto.gameId)}' : '자동 · (아직 없음)'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              fontWeight: pinned != null ? FontWeight.w700 : FontWeight.w400,
              color: pinned != null ? Colors.black87 : Colors.black54,
            ),
          ),
        ),
        if (pinned == null && auto != null)
          TextButton(
            onPressed: () => setState(() {
              _pins.removeWhere((r, g) => g == auto.gameId);
              _pins[rank] = auto.gameId;
            }),
            child: const Text('이대로 고정'),
          ),
        TextButton(onPressed: () => _pick(rank), child: Text(pinned != null ? '바꾸기' : '게임 고정')),
        if (pinned != null)
          TextButton(
            onPressed: () => setState(() => _pins.remove(rank)),
            child: const Text('자동으로', style: TextStyle(color: Colors.black54)),
          ),
      ]),
    );
  }

  Widget _autoSection() {
    final ids = _auto.ids.where(_games.containsKey).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          const Expanded(
            child: Text('자동 순위 (최근 30일)', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          ),
          OutlinedButton.icon(
            onPressed: _refreshing ? null : _refresh,
            icon: _refreshing
                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh, size: 18),
            label: const Text('지금 다시 계산'),
          ),
        ]),
        const SizedBox(height: 4),
        Text(
          '손님이 게임 상세를 열면 1점, 검색해서 열면 3점, 룰 영상을 틀면 3점. 매시간 저절로 다시 계산해요'
          '${_auto.date != null ? ' (마지막 계산 ${_auto.date})' : ''}.',
          style: const TextStyle(fontSize: 12, color: Colors.black54, height: 1.4),
        ),
        const SizedBox(height: 8),
        if (ids.isEmpty)
          const Text('아직 자동 순위가 없어요. 손님이 패드에서 게임을 보거나 룰 영상을 틀면 생겨요.',
              style: TextStyle(fontSize: 13, color: Colors.black45))
        else
          for (var i = 0; i < ids.length && i < 20; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(children: [
                SizedBox(width: 30, child: Text('${i + 1}', style: const TextStyle(fontWeight: FontWeight.w700))),
                Expanded(child: Text(_name(ids[i]), maxLines: 1, overflow: TextOverflow.ellipsis)),
                Text(_statText(_auto.stats[ids[i]]), style: const TextStyle(fontSize: 12, color: Colors.black54)),
              ]),
            ),
      ],
    );
  }

  String _statText(Map<String, num>? s) {
    if (s == null) return '';
    String n(String k) => (s[k] ?? 0).toInt().toString();
    return '${n('score')}점 · 상세 ${n('views')} · 검색 ${n('searches')} · 영상 ${n('plays')}';
  }
}

/// 게임 고르기 (이름 검색)
class _GamePicker extends StatefulWidget {
  final Map<String, Map<String, dynamic>> games;
  const _GamePicker({required this.games});

  @override
  State<_GamePicker> createState() => _GamePickerState();
}

class _GamePickerState extends State<_GamePicker> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.replaceAll(' ', '').toLowerCase();
    final list = widget.games.entries.where((e) {
      if (q.isEmpty) return true;
      final t = '${e.value['title'] ?? ''}${e.value['bggName'] ?? ''}'.replaceAll(' ', '').toLowerCase();
      return t.contains(q);
    }).toList()
      ..sort((a, b) => '${a.value['title']}'.compareTo('${b.value['title']}'));
    return AlertDialog(
      title: const Text('고정할 게임 고르기', style: TextStyle(fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: adminDialogWidth(context, 460),
        height: 460,
        child: Column(children: [
          TextField(
            autofocus: true,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: '게임 이름', isDense: true),
            onChanged: (v) => setState(() => _q = v),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: list.isEmpty
                ? const Center(child: Text('맞는 게임이 없어요', style: TextStyle(color: Colors.black45)))
                : ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, i) => ListTile(
                      dense: true,
                      title: Text('${list[i].value['title'] ?? ''}'),
                      subtitle: (list[i].value['bggName'] ?? '').toString().isEmpty
                          ? null
                          : Text('${list[i].value['bggName']}', style: const TextStyle(fontSize: 12)),
                      onTap: () => Navigator.pop(context, list[i].key),
                    ),
                  ),
          ),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소'))],
    );
  }
}

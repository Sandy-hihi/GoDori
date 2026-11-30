import 'package:flutter/material.dart';

import 'package:boardpad/services/game_info_service.dart';
import 'package:boardpad/widgets/admin_dialog_width.dart';

/// 168차: 관리자 웹 보드게임 관리 → 더보기 → [상세 화면 고화질 사진 받기 (BGG)]
/// 정액권 앱에서 받아 온 사진은 작아서(200~300px) 손님 패드 게임 상세 화면에서 흐리게 보임 →
/// BGG 번호(geekId)가 있는 게임은 BGG 원본 사진 주소를 imageHd에 저장(서버 game-info.js /api/games/hd-images, 40개씩).
/// 목록의 작은 사진은 그대로, 상세 화면만 고화질. 사진은 패드가 BGG 사진 서버에서 바로 받음.
/// 사장님이 사진을 바꾸면(imageHdBase ≠ imageUrl) 패드는 새 사진을 쓰고, 여기서 다시 받을 수 있음.
Future<void> showGameHdImageDialog(BuildContext context, List<(String id, Map<String, dynamic> data)> games) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _GameHdImageDialog(games: games),
  );
}

bool _hasBgg(Map<String, dynamic> g) => RegExp(r'^\d+$').hasMatch('${g['geekId'] ?? ''}'.trim());
bool _fresh(Map<String, dynamic> g) {
  final hd = '${g['imageHd'] ?? ''}'.trim();
  return hd.isNotEmpty && '${g['imageHdBase'] ?? ''}' == '${g['imageUrl'] ?? ''}';
}

class _GameHdImageDialog extends StatefulWidget {
  final List<(String id, Map<String, dynamic> data)> games;
  const _GameHdImageDialog({required this.games});

  @override
  State<_GameHdImageDialog> createState() => _GameHdImageDialogState();
}

class _GameHdImageDialogState extends State<_GameHdImageDialog> {
  bool _force = false;
  bool _running = false;
  bool _stop = false;
  bool _done = false;
  int _processed = 0;
  String? _error;
  List<String> _runList = const [];
  final Map<String, String> _results = {};

  late final int _noBgg = widget.games.where((g) => !_hasBgg(g.$2)).length;
  late final int _had = widget.games.where((g) => _hasBgg(g.$2) && _fresh(g.$2)).length;

  List<String> get _targets => [
        for (final g in widget.games)
          if (_hasBgg(g.$2) && (_force || !_fresh(g.$2))) g.$1,
      ];

  Future<void> _run() async {
    if (_processed == 0) _runList = _targets;
    setState(() {
      _running = true;
      _stop = false;
      _error = null;
    });
    const n = GameInfoService.hdBatchSize;
    var failures = 0;
    while (_processed < _runList.length && !_stop && mounted && failures < 3) {
      final chunk = _runList.skip(_processed).take(n).toList();
      try {
        final r = await GameInfoService.hdImages(chunk, force: _force);
        if (!mounted) return;
        setState(() {
          _results.addAll(r);
          _processed += chunk.length;
        });
      } catch (e) {
        failures++;
        if (!mounted) return;
        setState(() => _error = '$e (멈춘 곳부터 [이어서 하기]를 누르면 돼요)');
      }
    }
    if (!mounted) return;
    setState(() {
      _running = false;
      _done = _processed >= _runList.length;
    });
  }

  int _count(String s) => _results.values.where((v) => v == s).length;

  @override
  Widget build(BuildContext context) {
    final total = _running || _processed > 0 ? _runList.length : _targets.length;
    final titles = {for (final g in widget.games) g.$1: '${g.$2['title'] ?? g.$1}'};
    final noImage = [for (final e in _results.entries) if (e.value == 'noImage') titles[e.key] ?? e.key];
    return AlertDialog(
      title: const Text('상세 화면 고화질 사진 받기', style: TextStyle(fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: adminDialogWidth(context, 520),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                '• 손님 패드에서 게임을 눌렀을 때 나오는 큰 사진을 BGG 원본 사진으로 바꿔요. (목록의 작은 사진은 그대로)\n'
                '• BGG 번호가 있는 게임만 돼요. 사진을 직접 바꾼 게임은 패드가 바꾼 사진을 써요.\n'
                '• AI를 쓰지 않아 비용이 거의 없어요. 중간에 멈춰도 다시 누르면 남은 것만 해요.',
                style: TextStyle(height: 1.6, color: Colors.black87),
              ),
              const SizedBox(height: 14),
              Text('전체 ${widget.games.length}개 중 — 이미 받음 $_had개 · BGG 번호 없음 $_noBgg개',
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              if (_had > 0)
                CheckboxListTile(
                  value: _force,
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('이미 받은 게임도 다시 받기'),
                  onChanged: _running || _processed > 0 ? null : (v) => setState(() => _force = v == true),
                ),
              const SizedBox(height: 10),
              if (total > 0) ...[
                LinearProgressIndicator(value: total == 0 ? 0 : _processed / total),
                const SizedBox(height: 6),
                Text('$_processed / $total개', style: const TextStyle(color: Colors.black54)),
              ] else
                const Text('받을 게임이 없어요.', style: TextStyle(color: Colors.black54)),
              if (_results.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text('받음 ${_count('filled')}개 · 이미 있음 ${_count('had')}개 · BGG에 사진 없음 ${_count('noImage')}개'),
              ],
              if (noImage.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text('BGG에 사진 없음: ${noImage.join(', ')}', style: const TextStyle(fontSize: 13, color: Colors.black54)),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!, style: const TextStyle(color: Color(0xFFB33A2A))),
              ],
              if (_done) ...[
                const SizedBox(height: 10),
                const Text('끝나면 [손님 앱 새로고침]을 눌러야 패드에 바로 보여요.', style: TextStyle(color: Colors.black54)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (_running)
          TextButton(onPressed: () => setState(() => _stop = true), child: const Text('멈추기'))
        else
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('닫기')),
        if (!_running && !_done && total > 0)
          FilledButton(
            onPressed: _run,
            child: Text(_processed > 0 ? '이어서 하기' : '받기 ($total개)'),
          ),
      ],
    );
  }
}

import 'package:flutter/material.dart';

import 'package:boardpad/services/game_info_service.dart';
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';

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
    final locked = _running || _processed > 0;
    return ToolDialogShell(
      icon: Icons.hd_outlined,
      title: '상세 화면 고화질 사진 받기',
      subtitle: '게임을 눌렀을 때 나오는 큰 사진을 BGG 원본으로 바꿔요',
      width: 520,
      children: [
        const ToolPoints(items: [
          (Icons.photo_size_select_large_outlined, '손님 패드에서 게임을 눌렀을 때 나오는 큰 사진만 BGG 원본 사진으로 바뀌어요. 목록의 작은 사진은 그대로예요.'),
          (Icons.tag_rounded, 'BGG 번호가 있는 게임만 돼요. 사진을 직접 바꾼 게임은 패드가 바꾼 사진을 써요.'),
          (Icons.savings_outlined, 'AI를 쓰지 않아 비용이 거의 없어요. 중간에 멈춰도 다시 누르면 남은 것만 해요.'),
        ]),
        const SizedBox(height: 6),
        ToolStatRow(stats: [
          ToolStat(label: '전체 게임', value: '${widget.games.length}개'),
          ToolStat(label: '이미 받음', value: '$_had개', color: kAdminOk),
          ToolStat(label: 'BGG 번호 없음', value: '$_noBgg개', color: _noBgg > 0 ? kAdminWarn : null),
        ]),
        if (_had > 0) ...[
          const SizedBox(height: 14),
          ToolCheckTile(
            value: _force,
            title: '이미 받은 게임도 다시 받기',
            subtitle: '사진을 BGG에서 새로 받아 바꿔요',
            onChanged: locked ? null : (v) => setState(() => _force = v),
          ),
        ],
        const SizedBox(height: 16),
        if (total > 0)
          ToolProgress(value: total == 0 ? 0 : _processed / total, label: '$_processed / $total개')
        else
          const ToolNotice(text: '받을 게임이 없어요.'),
        if (_results.isNotEmpty) ...[
          const SizedBox(height: 12),
          ToolStatRow(stats: [
            ToolStat(label: '받음', value: '${_count('filled')}개', color: kAdminOk),
            ToolStat(label: '이미 있음', value: '${_count('had')}개'),
            ToolStat(label: 'BGG에 사진 없음', value: '${_count('noImage')}개', color: _count('noImage') > 0 ? kAdminWarn : null),
          ]),
        ],
        if (noImage.isNotEmpty) ...[
          const SizedBox(height: 12),
          ToolNotice(kind: ToolNoticeKind.warn, text: 'BGG에 사진 없음: ${noImage.join(', ')}'),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          ToolNotice(kind: ToolNoticeKind.danger, text: _error!),
        ],
        if (_done) ...[
          const SizedBox(height: 12),
          const ToolNotice(icon: Icons.check_circle_outline_rounded, text: '끝났어요. [손님 앱 새로고침]을 눌러야 패드에 바로 보여요.'),
        ],
      ],
      actions: [
        if (_running)
          ToolDialogButton(label: _stop ? '멈추는 중…' : '멈추기', onPressed: _stop ? null : () => setState(() => _stop = true))
        else
          ToolDialogButton(label: '닫기', onPressed: () => Navigator.pop(context)),
        if (!_running && !_done && total > 0)
          ToolDialogButton(primary: true, label: _processed > 0 ? '이어서 하기' : '받기 ($total개)', onPressed: _run),
      ],
    );
  }
}

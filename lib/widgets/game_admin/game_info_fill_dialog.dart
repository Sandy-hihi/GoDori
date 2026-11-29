import 'package:flutter/material.dart';

import 'package:boardpad/services/game_info_service.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_dialog_width.dart';

/// 159차: 관리자 웹 보드게임 관리 → 더보기 → [영어 이름·설명 채우기]
/// 영어 이름(bggName)이 없거나, 자세한 설명이 없거나, 설명 번역이 안 된 게임만 골라 서버에 10개씩 보냄 (game-info.js).
///  - 영어 이름: BGG 공식 이름 (geekId가 없으면 이름 검색 결과가 하나일 때만)
///  - 자세한 설명: BGG 영어 설명을 AI가 읽고 한국어 2~3문장으로 새로 씀 (배경 이야기 빼고 하는 법·이기는 법)
///  - 번역: 설명을 영어·중국어·일본어로 (Google 번역, 월 50만 자 무료 안)
/// 이미 있는 이름·설명은 건드리지 않음. 다시 눌러도 남은 것만 함.
Future<void> showGameInfoFillDialog(BuildContext context, List<(String id, Map<String, dynamic> data)> games) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _GameInfoFillDialog(games: games),
  );
}

bool _needsName(Map<String, dynamic> g) => '${g['bggName'] ?? ''}'.trim().isEmpty;
bool _needsDesc(Map<String, dynamic> g) => '${g['description'] ?? ''}'.trim().isEmpty;
bool _needsTr(Map<String, dynamic> g) {
  final d = '${g['description'] ?? ''}'.trim();
  if (d.isEmpty) return false;
  final tr = g['translations'];
  if (tr is! Map) return true;
  if (tr['_descSrc'] != d) return true;
  return ['en', 'zh', 'ja'].any((c) => '${(tr[c] is Map ? tr[c]['description'] : null) ?? ''}'.trim().isEmpty);
}

class _GameInfoFillDialog extends StatefulWidget {
  final List<(String id, Map<String, dynamic> data)> games;
  const _GameInfoFillDialog({required this.games});

  @override
  State<_GameInfoFillDialog> createState() => _GameInfoFillDialogState();
}

class _GameInfoFillDialogState extends State<_GameInfoFillDialog> {
  late final List<(String, Map<String, dynamic>)> _targets = [
    for (final g in widget.games)
      if (_needsName(g.$2) || _needsDesc(g.$2) || _needsTr(g.$2)) g,
  ];
  late final int _noName = widget.games.where((g) => _needsName(g.$2)).length;
  late final int _noDesc = widget.games.where((g) => _needsDesc(g.$2)).length;
  late final int _noTr = widget.games.where((g) => _needsTr(g.$2)).length;

  bool _running = false;
  bool _stop = false;
  bool _done = false;
  int _processed = 0;
  String? _error;
  final List<GameInfoResult> _results = [];

  Future<void> _run() async {
    setState(() {
      _running = true;
      _stop = false;
      _error = null;
    });
    for (var i = _processed; i < _targets.length; i += GameInfoService.batchSize) {
      if (_stop || !mounted) break;
      final chunk = _targets.skip(i).take(GameInfoService.batchSize).map((g) => g.$1).toList();
      try {
        final r = await GameInfoService.fill(chunk);
        if (!mounted) return;
        setState(() {
          _results.addAll(r);
          _processed = i + chunk.length;
        });
      } catch (e) {
        if (!mounted) return;
        setState(() => _error = '$e');
        break;
      }
    }
    if (!mounted) return;
    setState(() {
      _running = false;
      _done = _processed >= _targets.length;
    });
  }

  int _count(bool Function(GameInfoResult) f) => _results.where(f).length;

  @override
  Widget build(BuildContext context) {
    final names = _count((r) => r.name == 'filled');
    final descs = _count((r) => r.summary == 'filled');
    final trs = _count((r) => r.translated);
    final notFound = _results.where((r) => r.name == 'notFound').toList();
    final noDesc = _results.where((r) => r.summary == 'noBgg' || r.summary == 'failed').toList();
    final noAi = _results.any((r) => r.summary == 'noAi');
    // 비용 어림: 설명 평균 170자 × 3개 언어
    final estChars = (_noDesc + _noTr) * 170 * 3;
    return AlertDialog(
      title: const Text('영어 이름·설명 채우기', style: TextStyle(fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: adminDialogWidth(context, 560),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                '• 영어 이름: 영어·중국어·일본어 손님 화면에 보이는 게임 이름 (BGG 공식 이름)\n'
                '• 자세한 설명: BGG 설명을 AI가 읽고 "무엇을 하는 게임인지·어떻게 이기는지"를 2~3문장으로 새로 써요\n'
                '• 번역: 설명을 영어·중국어·일본어로 자동 번역\n'
                '이미 있는 이름·설명은 그대로 둬요. 중간에 멈춰도 다시 누르면 남은 것만 해요.',
                style: TextStyle(height: 1.6, color: Colors.black87),
              ),
              const SizedBox(height: 14),
              Text('전체 ${widget.games.length}개 중 — 영어 이름 없음 $_noName개 · 설명 없음 $_noDesc개 · 번역 안 됨 $_noTr개',
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text(
                '할 게임 ${_targets.length}개 · 예상 비용: AI 약 ${(_noDesc * 0.4).ceil()}원, 번역 약 ${(estChars / 10000).round()}만 자(월 50만 자까지 무료)',
                style: const TextStyle(fontSize: 13, color: Colors.black54),
              ),
              if (estChars > 400000)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text('번역 글자 수가 많아요 — 무료 범위를 넘지 않게 중간에 [멈추기]를 누르고 다음 달에 이어서 해도 돼요.',
                      style: TextStyle(fontSize: 13, color: Colors.deepOrange)),
                ),
              if (_targets.isNotEmpty && (_running || _processed > 0)) ...[
                const SizedBox(height: 16),
                LinearProgressIndicator(value: _processed / _targets.length, color: kAdminAccent),
                const SizedBox(height: 6),
                Text('$_processed / ${_targets.length}개 — 영어 이름 $names개 · 설명 $descs개 · 번역 $trs개 채움'),
              ],
              if (noAi)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('AI가 서버에 연결되지 않아 설명은 건너뛰었어요. (운영자: AI 비밀값 등록 후 서버 함수 배포)',
                      style: TextStyle(color: Colors.deepOrange)),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
                ),
              if (_done || (!_running && _processed > 0)) ...[
                if (notFound.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text('BGG에서 영어 이름을 못 찾은 게임 ${notFound.length}개 — 게임 수정 창의 "영어 이름" 칸에 직접 넣어 주세요',
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  SelectableText(notFound.map((r) => r.title).join(', '), style: const TextStyle(color: Colors.black87)),
                ],
                if (noDesc.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text('설명을 못 쓴 게임 ${noDesc.length}개 (BGG 설명 없음·AI 실패) — 직접 쓰거나 나중에 다시',
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  SelectableText(noDesc.map((r) => r.title).join(', '), style: const TextStyle(color: Colors.black87)),
                ],
                const SizedBox(height: 12),
                const Text('끝나면 [손님 앱 새로고침]을 눌러야 패드에 바로 보여요.', style: TextStyle(color: Colors.black54)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (_running)
          TextButton(
            onPressed: _stop ? null : () => setState(() => _stop = true),
            child: Text(_stop ? '멈추는 중…' : '멈추기'),
          )
        else
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('닫기')),
        if (!_running && !_done && _targets.isNotEmpty)
          ElevatedButton(
            onPressed: _run,
            style: ElevatedButton.styleFrom(backgroundColor: kAdminAccent, foregroundColor: Colors.white),
            child: Text(_processed > 0 ? '이어서 하기' : '시작'),
          ),
      ],
    );
  }
}

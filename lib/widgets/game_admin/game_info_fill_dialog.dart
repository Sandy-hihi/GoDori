import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:boardpad/services/game_info_service.dart';
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';

/// 159차: 관리자 웹 보드게임 관리 → 더보기 → [영어 이름·설명 채우기]
/// 영어 이름(bggName)이 없거나, 자세한 설명이 없거나, 설명 번역이 안 된 게임만 골라 서버에 10개씩 보냄 (game-info.js).
///  - 영어 이름: BGG 공식 이름 (geekId가 없으면 이름 검색 결과가 하나일 때만)
///  - 설명 묶음(162차): BGG 영어 설명을 AI(Opus)가 읽고 게임 소개·간단 규칙 3줄·이런 분께 추천을
///    한국어·영어·중국어·일본어로 새로 씀 + 중국어·일본어 공식 이름(BGG 다른 이름에서만)
///  - 번역: 사장님이 고친 설명은 Claude 번역(안 되면 구글)
/// 이미 있는 이름·설명은 건드리지 않음. 다시 눌러도 남은 것만 함.
Future<void> showGameInfoFillDialog(BuildContext context, List<(String id, Map<String, dynamic> data)> games) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _GameInfoFillDialog(games: games),
  );
}

/// 205차: 예전 [채우기]에서 BGG에 없던 게임 (서버 game-info.js infoMiss — 이름이나 BGG 번호를 바꾸면 열쇠가 달라져 다시 찾음)
bool _missed(Map<String, dynamic> g) {
  final m = g['infoMiss'];
  if (m is! Map) return false;
  final title = '${g['title'] ?? ''}'.trim();
  final geekId = '${g['geekId'] ?? ''}'.trim();
  return m['key'] == '$title|$geekId';
}

bool _needsName(Map<String, dynamic> g) => '${g['bggName'] ?? ''}'.trim().isEmpty;
bool _needsDesc(Map<String, dynamic> g) => '${g['description'] ?? ''}'.trim().isEmpty;
// 162차: AI가 쓴 설명(예전 Haiku 등)도 다시 쓸 수 있음 — 사장님이 고친 것(manual)은 빼고
bool _redoable(Map<String, dynamic> g) => !_needsDesc(g) && g['descriptionSource'] != 'manual';
bool _needsTr(Map<String, dynamic> g) {
  final d = '${g['description'] ?? ''}'.trim();
  if (d.isEmpty) return false;
  final tr = g['translations'];
  if (tr is! Map) return true;
  // 162차: 서버(game-info.js srcKey)와 같은 모양 — [소개, 간단 규칙, 이런 분께]
  final key = jsonEncode([d, '${g['howTo'] ?? ''}'.trim(), '${g['goodFor'] ?? ''}'.trim()]);
  if (tr['_descSrc'] != key) return true;
  return ['en', 'zh', 'ja'].any((c) => '${(tr[c] is Map ? tr[c]['description'] : null) ?? ''}'.trim().isEmpty);
}

class _GameInfoFillDialog extends StatefulWidget {
  final List<(String id, Map<String, dynamic> data)> games;
  const _GameInfoFillDialog({required this.games});

  @override
  State<_GameInfoFillDialog> createState() => _GameInfoFillDialogState();
}

class _GameInfoFillDialogState extends State<_GameInfoFillDialog> {
  bool _force = false; // 162차: AI가 쓴 설명도 다시 쓰기
  bool _retryMissed = false; // 205차: 예전에 BGG에서 못 찾은 게임도 다시 찾기
  List<(String, Map<String, dynamic>)> get _targets => [
        for (final g in widget.games)
          if (((_needsName(g.$2) || _needsDesc(g.$2)) && (_retryMissed || !_missed(g.$2))) ||
              _needsTr(g.$2) ||
              (_force && _redoable(g.$2)))
            g,
      ];
  // 205차: 이름이나 설명이 비었는데 예전에 BGG에서 못 찾아서 이번엔 건너뛸 게임
  late final int _missedCount =
      widget.games.where((g) => (_needsName(g.$2) || _needsDesc(g.$2)) && _missed(g.$2)).length;
  late final int _missedDesc = widget.games.where((g) => _needsDesc(g.$2) && _missed(g.$2)).length;
  late final int _redo = widget.games.where((g) => _redoable(g.$2)).length;
  List<(String, Map<String, dynamic>)> _runList = const [];
  late final int _noName = widget.games.where((g) => _needsName(g.$2)).length;
  late final int _noDesc = widget.games.where((g) => _needsDesc(g.$2)).length;
  late final int _noTr = widget.games.where((g) => _needsTr(g.$2)).length;

  bool _running = false;
  bool _stop = false;
  String? _aiBlocked; // 215차: 크레딧·키 문제 이유 — 한 번 나오면 남은 게임은 AI 없이(영어 이름·번역만)
  bool _done = false;
  int _processed = 0;
  String? _error;
  final List<GameInfoResult> _results = [];

  // 162차: AI(Opus)가 느려서 한 번에 4개씩, 두 묶음을 동시에 (요청 하나가 60초 안에 끝나게)
  static const int _chunk = 4;
  static const int _parallel = 2;

  Future<void> _run() async {
    if (_processed == 0) _runList = _targets;
    setState(() {
      _running = true;
      _stop = false;
      _error = null;
    });
    final chunks = <List<String>>[];
    for (var i = _processed; i < _runList.length; i += _chunk) {
      chunks.add(_runList.skip(i).take(_chunk).map((g) => g.$1).toList());
    }
    var next = 0;
    var failures = 0;
    Future<void> worker() async {
      while (next < chunks.length && !_stop && mounted && failures < 3) {
        final chunk = chunks[next++];
        try {
          final r = await GameInfoService.fill(chunk,
              summaries: _aiBlocked == null, force: _force, skipMissed: !_retryMissed);
          if (!mounted) return;
          setState(() {
            for (final x in r) {
              if (x.aiBlocked) _aiBlocked ??= x.reason;
            }
            _results.addAll(r);
            _processed += chunk.length;
          });
        } catch (e) {
          failures++;
          if (!mounted) return;
          setState(() => _error = '$e (멈춘 곳부터 [이어서 하기]를 누르면 돼요)');
        }
      }
    }
    await Future.wait([for (var k = 0; k < _parallel; k++) worker()]);
    if (!mounted) return;
    setState(() {
      _running = false;
      _done = _processed >= _runList.length;
    });
  }

  int _count(bool Function(GameInfoResult) f) => _results.where(f).length;

  // 163차: 설명을 못 쓴 이유 → 개수
  Map<String, int> _reasonCounts(List<GameInfoResult> list) {
    final m = <String, int>{};
    for (final r in list) {
      final k = r.reason.isNotEmpty ? r.reason : (r.summary == 'noBgg' ? 'BGG에 설명이 없거나 게임을 못 찾음' : 'AI 실패');
      m[k] = (m[k] ?? 0) + 1;
    }
    return m;
  }

  @override
  Widget build(BuildContext context) {
    final names = _count((r) => r.name == 'filled');
    final descs = _count((r) => r.summary == 'filled');
    final trs = _count((r) => r.translated);
    final notFound = _results.where((r) => r.name == 'notFound').toList();
    final noDesc = _results.where((r) => r.summary == 'noBgg' || r.summary == 'failed').toList();
    final noAi = _results.any((r) => r.summary == 'noAi');
    final targets = _running || _processed > 0 ? _runList : _targets;
    final aiGames = _noDesc - (_retryMissed ? 0 : _missedDesc) + (_force ? _redo : 0);
    final locked = _running || _processed > 0;
    final cost = (aiGames * 0.035).toStringAsFixed(1);
    return ToolDialogShell(
      icon: Icons.auto_awesome_outlined,
      title: '영어 이름·설명 채우기',
      subtitle: '외국어 손님 화면에 쓰이는 영어 이름과 4개 언어 설명을 채워요',
      width: 580,
      children: [
        const ToolPoints(items: [
          (Icons.translate_rounded, '영어 이름: 외국어 손님 화면에 보이는 게임 이름이에요 (BGG 공식 이름).'),
          (Icons.auto_awesome_outlined,
              '설명: BGG 설명을 AI(Claude Opus)가 읽고 게임 소개·간단 규칙 3줄·이런 분께 추천을 한국어·영어·중국어·일본어로 새로 써요. 중국어·일본어 공식 게임 이름도 함께 찾아요.'),
          (Icons.edit_note_rounded, '사장님이 직접 쓴 설명은 그대로 두고 번역만 해요.'),
          (Icons.play_circle_outline_rounded, '중간에 멈춰도 다시 누르면 남은 것만 이어서 해요.'),
        ]),
        const SizedBox(height: 6),
        ToolStatRow(stats: [
          ToolStat(label: '전체 게임', value: '${widget.games.length}개'),
          ToolStat(label: '영어 이름 없음', value: '$_noName개', color: _noName > 0 ? kAdminWarn : kAdminOk),
          ToolStat(label: '설명 없음', value: '$_noDesc개', color: _noDesc > 0 ? kAdminWarn : kAdminOk),
          ToolStat(label: '번역 안 됨', value: '$_noTr개', color: _noTr > 0 ? kAdminWarn : kAdminOk),
        ]),
        if (_redo > 0) ...[
          const SizedBox(height: 14),
          ToolCheckTile(
            value: _force,
            title: 'AI가 예전에 쓴 설명 $_redo개도 새로 쓰기',
            subtitle: '사장님이 고친 설명은 그대로 둬요',
            onChanged: locked ? null : (v) => setState(() => _force = v),
          ),
        ],
        // 205차: 한 번 못 찾은 게임은 기본으로 건너뜀 — 고르면 다시 찾아 봄
        if (_missedCount > 0) ...[
          const SizedBox(height: 10),
          ToolCheckTile(
            value: _retryMissed,
            title: '예전에 BGG에서 못 찾은 게임 $_missedCount개도 다시 찾기',
            subtitle: '안 고르면 건너뛰어요. 게임 수정 창에서 이름이나 BGG 번호를 바꾼 게임은 저절로 다시 찾아요.',
            onChanged: locked ? null : (v) => setState(() => _retryMissed = v),
          ),
        ],
        const SizedBox(height: 14),
        const ToolHeading('이번에 할 일'),
        const SizedBox(height: 8),
        ToolStatRow(stats: [
          ToolStat(label: '할 게임', value: '${targets.length}개'),
          ToolStat(label: 'AI로 쓸 게임', value: '약 $aiGames개'),
          ToolStat(label: '예상 비용', value: '약 \$$cost'),
          ToolStat(label: '걸리는 시간', value: '약 ${(aiGames / 8).ceil()}분'),
        ]),
        const SizedBox(height: 8),
        const Text('비용은 Claude API 크레딧에서 나가요. Max 월 크레딧 안이면 따로 돈이 나가지 않아요.',
            style: TextStyle(fontSize: 12, color: kAdminMuted, height: 1.4)),
        if (targets.isNotEmpty && locked) ...[
          const SizedBox(height: 16),
          ToolProgress(
            value: _processed / targets.length,
            label: '$_processed / ${targets.length}개 — 영어 이름 $names개 · 설명 $descs개 · 번역 $trs개 채움',
          ),
        ],
        // 215차: 크레딧이 없거나 키가 막혀 AI를 멈춤
        if (_aiBlocked != null) ...[
          const SizedBox(height: 12),
          ToolNotice(
            kind: ToolNoticeKind.danger,
            text: 'AI 설명 쓰기를 지금 쓸 수 없어서($_aiBlocked) 남은 게임은 AI를 부르지 않고 영어 이름·번역만 했어요. '
                '설명은 게임 수정 창에서 직접 쓰면 자동 번역돼요.',
          ),
        ],
        if (noAi) ...[
          const SizedBox(height: 10),
          const ToolNotice(kind: ToolNoticeKind.warn, text: 'AI가 서버에 연결되지 않아 설명은 건너뛰었어요. (운영자: AI 비밀값 등록 후 서버 함수 배포)'),
        ],
        if (_error != null) ...[
          const SizedBox(height: 10),
          ToolNotice(kind: ToolNoticeKind.danger, text: _error!),
        ],
        if (_done || (!_running && _processed > 0)) ...[
          if (notFound.isNotEmpty) ...[
            const SizedBox(height: 16),
            ToolHeading('BGG에서 영어 이름을 못 찾은 게임 ${notFound.length}개'),
            const SizedBox(height: 4),
            const Text('게임 수정 창의 "영어 이름" 칸에 직접 넣어 주세요.', style: TextStyle(fontSize: 12, color: kAdminMuted)),
            const SizedBox(height: 8),
            ToolNotice(kind: ToolNoticeKind.warn, icon: Icons.search_off_rounded, child: SelectableText(notFound.map((r) => r.title).join(', '), style: const TextStyle(fontSize: 13, height: 1.5))),
          ],
          if (noDesc.isNotEmpty) ...[
            const SizedBox(height: 16),
            ToolHeading('설명을 못 쓴 게임 ${noDesc.length}개'),
            const SizedBox(height: 4),
            const Text('직접 쓰거나 나중에 다시 해 주세요.', style: TextStyle(fontSize: 12, color: kAdminMuted)),
            const SizedBox(height: 8),
            // 163차: 이유별 개수 (모두 같은 이유면 그게 원인 — 예: AI 키가 틀림)
            for (final e in _reasonCounts(noDesc).entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('• ${e.key}: ${e.value}개', style: TextStyle(fontSize: 13, color: e.key.startsWith('AI') ? kAdminDanger : kAdminMuted)),
              ),
            const SizedBox(height: 4),
            ToolNotice(kind: ToolNoticeKind.warn, icon: Icons.edit_off_outlined, child: SelectableText(noDesc.map((r) => r.title).join(', '), style: const TextStyle(fontSize: 13, height: 1.5))),
          ],
          const SizedBox(height: 14),
          const ToolNotice(icon: Icons.check_circle_outline_rounded, text: '끝났어요. [손님 앱 새로고침]을 눌러야 패드에 바로 보여요.'),
        ],
      ],
      actions: [
        if (_running)
          ToolDialogButton(label: _stop ? '멈추는 중…' : '멈추기', onPressed: _stop ? null : () => setState(() => _stop = true))
        else
          ToolDialogButton(label: '닫기', onPressed: () => Navigator.pop(context)),
        if (!_running && !_done && targets.isNotEmpty)
          ToolDialogButton(primary: true, label: _processed > 0 ? '이어서 하기' : '시작', onPressed: _run),
      ],
    );
  }
}

import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:boardpad/services/game_info_service.dart';
import 'package:boardpad/utils/hangul_search.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';

/// 159차: 관리자 웹 보드게임 관리 → 더보기 → [영어 이름·설명 채우기]
/// 영어 이름(bggName)이 없거나, 자세한 설명이 없거나, 설명 번역이 안 된 게임만 골라 서버에 나눠 보냄 (game-info.js).
///  - 영어 이름: BGG 공식 이름 (geekId가 없으면 이름 검색 결과가 하나일 때만)
///  - 설명 묶음(162차): BGG 영어 설명을 AI(Opus)가 읽고 게임 소개·간단 규칙 3줄·이런 분께 추천을
///    한국어·영어·중국어·일본어로 새로 씀 + 중국어·일본어 공식 이름(BGG 다른 이름에서만)
///  - 번역: 사장님이 고친 설명은 Claude 번역(안 되면 구글)
/// 이미 있는 이름·설명은 건드리지 않음. 다시 눌러도 남은 것만 함.
///
/// 370차: 창을 탭 3개로 나눔 — [남은 것 채우기](예전 화면) / [게임 골라서 다시 쓰기](이름 검색·여러 개) / [결과](성공·실패).
///  - 예전에 실패한 게임(BGG에서 못 찾음·AI 쓰기 실패 — 서버 infoMiss)은 [남은 것 채우기]에서 기본으로 건너뛰고,
///    [예전에 실패한 게임도 다시 시도]를 고르면 다시 함.
///  - 이번 창에서 한 결과는 바로 반영해서(이 창 안에서만) 다시 눌러도 같은 게임을 또 하지 않음.
Future<void> showGameInfoFillDialog(BuildContext context, List<(String id, Map<String, dynamic> data)> games) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _GameInfoFillDialog(games: games),
  );
}

String _s(dynamic v) => '${v ?? ''}'.trim();
String _norm(String t) => t.toLowerCase().replaceAll(RegExp(r'\s+'), '');

/// 205차: 예전 [채우기]에서 실패한 게임 (서버 game-info.js infoMiss — 이름이나 BGG 번호를 바꾸면 열쇠가 달라져 다시 찾음)
/// 370차: kind 'bgg'(BGG에서 못 찾음) | 'ai'(AI가 설명을 못 씀). 없으면 ''.
String _missKindOf(Map<String, dynamic> g) {
  final m = g['infoMiss'];
  if (m is! Map) return '';
  if (m['key'] != '${_s(g['title'])}|${_s(g['geekId'])}') return '';
  return m['kind'] == 'ai' ? 'ai' : 'bgg';
}

bool _needsNameD(Map<String, dynamic> g) => _s(g['bggName']).isEmpty;
bool _needsDescD(Map<String, dynamic> g) => _s(g['description']).isEmpty;
// 162차: AI가 쓴 설명(예전 Haiku 등)도 다시 쓸 수 있음 — 사장님이 고친 것(manual)은 빼고
bool _redoable(Map<String, dynamic> g) => !_needsDescD(g) && !_fixedSource(g);
// 370차: 사장님이 쓴 설명(manual)과 붙여넣은 자료로 쓴 설명(material)은 '골라서 다시 쓰기'에서 덮어쓰기를 켜야 바뀜
bool _fixedSource(Map<String, dynamic> g) => g['descriptionSource'] == 'manual' || g['descriptionSource'] == 'material';
bool _needsTrD(Map<String, dynamic> g) {
  final d = _s(g['description']);
  if (d.isEmpty) return false;
  final tr = g['translations'];
  if (tr is! Map) return true;
  // 162차: 서버(game-info.js srcKey)와 같은 모양 — [소개, 간단 규칙, 이런 분께]
  final key = jsonEncode([d, _s(g['howTo']), _s(g['goodFor'])]);
  if (tr['_descSrc'] != key) return true;
  return ['en', 'zh', 'ja'].any((c) => _s(tr[c] is Map ? tr[c]['description'] : null).isEmpty);
}

// 결과 한 건이 성공(뭔가 채움)인지 / 실패(못 찾음·못 씀)인지
bool _isOk(GameInfoResult r) => r.name == 'filled' || r.name == 'aiNamed' || r.summary == 'filled' || r.translated;
bool _isBggMiss(GameInfoResult r) => r.name == 'notFound' || r.summary == 'noBgg';
bool _isAiFail(GameInfoResult r) => !_isBggMiss(r) && r.summary == 'failed';
bool _isFail(GameInfoResult r) => _isBggMiss(r) || _isAiFail(r);

enum _Tab { auto, pick, result }

/// 한 번 돌릴 때의 설정 (이어서 하기에서 같은 설정으로 계속)
class _RunParams {
  final bool force;
  final bool skipMissed;
  final bool includeManual;
  final bool renewName;
  final Map<String, String> sources; // 370차: 게임 id → 붙여넣은 자료
  const _RunParams(
      {this.force = false, this.skipMissed = false, this.includeManual = false, this.renewName = false, this.sources = const {}});
}

class _GameInfoFillDialog extends StatefulWidget {
  final List<(String id, Map<String, dynamic> data)> games;
  const _GameInfoFillDialog({required this.games});

  @override
  State<_GameInfoFillDialog> createState() => _GameInfoFillDialogState();
}

class _GameInfoFillDialogState extends State<_GameInfoFillDialog> {
  _Tab _tab = _Tab.auto;

  // ── [남은 것 채우기] 설정
  bool _force = false; // 162차: AI가 쓴 설명도 다시 쓰기
  bool _retryMissed = false; // 205차→370차: 예전에 실패한 게임도 다시 시도

  // ── [게임 골라서] 설정
  final TextEditingController _query = TextEditingController();
  final Set<String> _picked = {}; // 고른 게임 id (순서 유지)
  bool _renewName = false; // 영어 이름도 BGG에서 새로 받기
  bool _includeManual = false; // 사장님이 쓴 설명도 덮어쓰기
  final Map<String, TextEditingController> _src = {}; // 370차: 게임 id → 붙여넣은 자료 (BGG에 없는 게임용)
  String? _srcOpen; // 지금 자료를 쓰고 있는 게임 id

  // ── 이 창에서 한 결과를 바로 반영 (서버 저장은 이미 됐지만 창이 가진 게임 목록은 열 때 모습 그대로라서)
  final Set<String> _nameOk = {};
  final Set<String> _descOk = {};
  final Set<String> _trOk = {};
  final Map<String, String> _missOver = {}; // 게임 id → 'bgg'|'ai'|'' (이 창에서 바뀐 실패 기록)
  final Map<String, GameInfoResult> _results = {}; // 게임 id → 가장 최근의 의미 있는 결과 (성공·실패)

  // ── 실행
  List<(String, Map<String, dynamic>)> _runList = const [];
  _RunParams _params = const _RunParams();
  bool _running = false;
  bool _stop = false;
  bool _done = false;
  int _processed = 0;
  int _runNames = 0, _runDescs = 0, _runTrs = 0;
  String? _aiBlocked; // 215차: 크레딧·키 문제 이유 — 한 번 나오면 남은 게임은 AI 없이(영어 이름·번역만)
  bool _noAiSeen = false;
  String? _error;
  bool _showAllOk = false;

  // 162차: AI(Opus)가 느려서 한 번에 4개씩, 두 묶음을 동시에 (요청 하나가 60초 안에 끝나게)
  static const int _chunk = 4;
  static const int _parallel = 2;
  static const int _okPreview = 40;

  @override
  void dispose() {
    _query.dispose();
    for (final c in _src.values) {
      c.dispose();
    }
    super.dispose();
  }

  // ─────────────── 게임별 지금 상태 (열 때 모습 + 이 창에서 한 일)
  String _missKind(String id, Map<String, dynamic> d) => _missOver[id] ?? _missKindOf(d);
  bool _needsName(String id, Map<String, dynamic> d) => _needsNameD(d) && !_nameOk.contains(id);
  bool _needsDesc(String id, Map<String, dynamic> d) => _needsDescD(d) && !_descOk.contains(id);
  bool _needsTr(String id, Map<String, dynamic> d) => !_trOk.contains(id) && _needsTrD(d);
  bool _needsFill(String id, Map<String, dynamic> d) => _needsName(id, d) || _needsDesc(id, d);

  /// [남은 것 채우기]가 이번에 할 게임
  List<(String, Map<String, dynamic>)> get _autoTargets => [
        for (final g in widget.games)
          if ((_needsFill(g.$1, g.$2) && (_retryMissed || _missKind(g.$1, g.$2).isEmpty)) ||
              _needsTr(g.$1, g.$2) ||
              (_force && _redoable(g.$2) && !_descOk.contains(g.$1)))
            g,
      ];

  int _aiGamesAuto(List<(String, Map<String, dynamic>)> targets) => targets
      .where((g) => (_needsDesc(g.$1, g.$2) && (_retryMissed || _missKind(g.$1, g.$2).isEmpty)) || (_force && _redoable(g.$2) && !_descOk.contains(g.$1)))
      .length;

  int _missCount(String kind) =>
      widget.games.where((g) => _needsFill(g.$1, g.$2) && _missKind(g.$1, g.$2) == kind).length;

  // ─────────────── 실행
  bool get _busy => _running || (_processed > 0 && !_done);

  void _begin(List<(String, Map<String, dynamic>)> list, _RunParams p) {
    _runList = list;
    _params = p;
    _processed = 0;
    _done = false;
    _runNames = _runDescs = _runTrs = 0;
    _aiBlocked = null;
    _noAiSeen = false;
    _error = null;
    _run();
  }

  void _discardRun() {
    setState(() {
      _runList = const [];
      _processed = 0;
      _done = false;
      _error = null;
    });
  }

  Future<void> _run() async {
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
              summaries: _aiBlocked == null,
              force: _params.force,
              skipMissed: _params.skipMissed,
              includeManual: _params.includeManual,
              renewName: _params.renewName,
              sources: {for (final id in chunk) if (_params.sources[id] != null) id: _params.sources[id]!});
          if (!mounted) return;
          setState(() {
            for (final x in r) {
              _absorb(x);
            }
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
      if (_done) _tab = _Tab.result; // 끝나면 결과 탭으로
    });
  }

  /// 서버가 돌려준 결과 한 건을 창 상태에 반영
  void _absorb(GameInfoResult x) {
    if (x.aiBlocked) _aiBlocked ??= x.reason;
    if (x.summary == 'noAi') _noAiSeen = true;
    if (x.name == 'filled' || x.name == 'aiNamed') {
      _nameOk.add(x.id);
      _runNames++;
    }
    if (x.summary == 'filled') {
      _descOk.add(x.id);
      _runDescs++;
    }
    if (x.translated) {
      _trOk.add(x.id);
      _runTrs++;
    }
    // 서버 game-info.js의 '못 찾음 기록' 규칙과 같게
    if (_isBggMiss(x)) {
      _missOver[x.id] = 'bgg';
    } else if (_isAiFail(x) && !x.aiBlocked) {
      _missOver[x.id] = 'ai';
    } else if (x.name == 'filled' || x.summary == 'filled') {
      _missOver[x.id] = '';
    }
    // 'had'·'missed'·'skipped'뿐인 결과는 내역에 넣지 않음 (앞의 성공·실패 내역을 덮지 않게)
    if (_isOk(x) || _isFail(x)) _results[x.id] = x;
  }

  // ─────────────── 화면
  @override
  Widget build(BuildContext context) {
    final Widget body = switch (_tab) {
      _Tab.auto => _autoBody(),
      _Tab.pick => _pickBody(),
      _Tab.result => _resultBody(),
    };
    final okCount = _results.values.where(_isOk).length;
    final failCount = _results.values.where(_isFail).length;
    return ToolDialogShell(
      icon: Icons.auto_awesome_outlined,
      title: '영어 이름·설명 채우기',
      subtitle: '외국어 손님 화면에 쓰이는 영어 이름과 4개 언어 설명을 채워요',
      width: 640,
      fixedHeight: 700, // 탭을 바꿔도 아래 버튼이 같은 자리에 있게
      children: [
        ToolSegment<_Tab>(
          options: [
            (_Tab.auto, '남은 것 채우기', Icons.playlist_add_check_rounded),
            (_Tab.pick, '게임 골라서', Icons.manage_search_rounded),
            (_Tab.result, _results.isEmpty ? '결과' : '결과 ($okCount·$failCount)', Icons.fact_check_outlined),
          ],
          value: _tab,
          onChanged: (t) => setState(() => _tab = t),
        ),
        const SizedBox(height: 16),
        if (_busy || _error != null || _aiBlocked != null || _noAiSeen) ...[_runBanner(), const SizedBox(height: 14)],
        body,
      ],
      actions: _actions(),
    );
  }

  List<Widget> _actions() {
    if (_running) {
      return [ToolDialogButton(label: _stop ? '멈추는 중…' : '멈추기', onPressed: _stop ? null : () => setState(() => _stop = true))];
    }
    final close = ToolDialogButton(label: '닫기', onPressed: () => Navigator.pop(context));
    if (_busy) {
      // 멈춰 있는 작업 — 이어서 하거나 버리고 새로
      return [
        close,
        ToolDialogButton(label: '그만하고 새로 시작', onPressed: _discardRun),
        ToolDialogButton(primary: true, label: '이어서 하기', onPressed: _run),
      ];
    }
    if (_tab == _Tab.auto) {
      final t = _autoTargets;
      return [
        close,
        if (t.isNotEmpty)
          ToolDialogButton(
            primary: true,
            label: '${t.length}개 시작',
            onPressed: () => _begin(t, _RunParams(force: _force, skipMissed: !_retryMissed)),
          ),
      ];
    }
    if (_tab == _Tab.pick) {
      final list = _pickedGames();
      return [
        close,
        ToolDialogButton(
          primary: true,
          label: list.isEmpty ? '게임을 골라 주세요' : '고른 ${list.length}개 다시 쓰기',
          onPressed: list.isEmpty
              ? null
              : () => _begin(
                  list,
                  _RunParams(force: true, includeManual: _includeManual, renewName: _renewName, sources: {
                    for (final g in list)
                      if (_srcText(g.$1).isNotEmpty) g.$1: _srcText(g.$1),
                  })),
        ),
      ];
    }
    return [close];
  }

  /// 진행 막대 + 크레딧/AI/오류 알림 (어느 탭에서나 위에 보임)
  Widget _runBanner() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_busy && _runList.isNotEmpty)
          ToolProgress(
            value: _processed / _runList.length,
            label: '$_processed / ${_runList.length}개 — 영어 이름 $_runNames개 · 설명 $_runDescs개 · 번역 $_runTrs개 채움',
          ),
        // 215차: 크레딧이 없거나 키가 막혀 AI를 멈춤
        if (_aiBlocked != null) ...[
          const SizedBox(height: 10),
          ToolNotice(
            kind: ToolNoticeKind.danger,
            text: 'AI 설명 쓰기를 지금 쓸 수 없어서($_aiBlocked) 남은 게임은 AI를 부르지 않고 영어 이름·번역만 했어요. '
                '설명은 게임 수정 창에서 직접 쓰면 자동 번역돼요.',
          ),
        ],
        if (_noAiSeen) ...[
          const SizedBox(height: 10),
          const ToolNotice(kind: ToolNoticeKind.warn, text: 'AI가 서버에 연결되지 않아 설명은 건너뛰었어요. (운영자: AI 비밀값 등록 후 서버 함수 배포)'),
        ],
        if (_error != null) ...[
          const SizedBox(height: 10),
          ToolNotice(kind: ToolNoticeKind.danger, text: _error!),
        ],
      ],
    );
  }

  // ═══════════════ 탭 1: 남은 것 채우기 ═══════════════
  Widget _autoBody() {
    final noName = widget.games.where((g) => _needsName(g.$1, g.$2)).length;
    final noDesc = widget.games.where((g) => _needsDesc(g.$1, g.$2)).length;
    final noTr = widget.games.where((g) => _needsTr(g.$1, g.$2)).length;
    final redo = widget.games.where((g) => _redoable(g.$2) && !_descOk.contains(g.$1)).length;
    final missBgg = _missCount('bgg');
    final missAi = _missCount('ai');
    final targets = _autoTargets;
    final aiGames = _aiGamesAuto(targets);
    final cost = (aiGames * 0.035).toStringAsFixed(1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToolStatRow(stats: [
          ToolStat(label: '전체 게임', value: '${widget.games.length}개'),
          ToolStat(label: '영어 이름 없음', value: '$noName개', color: noName > 0 ? kAdminWarn : kAdminOk),
          ToolStat(label: '설명 없음', value: '$noDesc개', color: noDesc > 0 ? kAdminWarn : kAdminOk),
          ToolStat(label: '번역 안 됨', value: '$noTr개', color: noTr > 0 ? kAdminWarn : kAdminOk),
        ]),
        const SizedBox(height: 14),
        if (missBgg + missAi > 0) ...[
          ToolCheckTile(
            value: _retryMissed,
            title: '예전에 실패한 게임 ${missBgg + missAi}개도 다시 시도',
            subtitle: '${[if (missBgg > 0) 'BGG에서 못 찾음 $missBgg개', if (missAi > 0) 'AI 쓰기 실패 $missAi개'].join(' · ')}. '
                '안 고르면 건너뛰어요. 게임 수정 창에서 이름이나 BGG 번호를 바꾼 게임은 저절로 다시 찾아요.',
            onChanged: _busy ? null : (v) => setState(() => _retryMissed = v),
          ),
          const SizedBox(height: 10),
        ],
        if (redo > 0)
          ToolCheckTile(
            value: _force,
            title: 'AI가 예전에 쓴 설명 $redo개도 새로 쓰기',
            subtitle: '사장님이 고친 설명은 그대로 둬요',
            onChanged: _busy ? null : (v) => setState(() => _force = v),
          ),
        const SizedBox(height: 16),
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
        const SizedBox(height: 14),
        // 안내 줄은 접어 둠 — 처음 보는 사람만 펼쳐 보면 됨
        Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: const ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: EdgeInsets.only(bottom: 4),
            title: Text('이 기능이 하는 일', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
            children: [
              ToolPoints(items: [
                (Icons.translate_rounded, '영어 이름: 외국어 손님 화면에 보이는 게임 이름이에요 (BGG 공식 이름).'),
                (Icons.auto_awesome_outlined,
                    '설명: BGG 설명을 AI(Claude Opus)가 읽고 게임 소개·간단 규칙 3줄·이런 분께 추천을 한국어·영어·중국어·일본어로 새로 써요. 중국어·일본어 공식 게임 이름도 함께 찾아요.'),
                (Icons.edit_note_rounded, '사장님이 직접 쓴 설명은 그대로 두고 번역만 해요.'),
                (Icons.play_circle_outline_rounded, '중간에 멈춰도 다시 누르면 남은 것만 이어서 해요.'),
              ]),
            ],
          ),
        ),
      ],
    );
  }

  // ═══════════════ 탭 2: 게임 골라서 다시 쓰기 ═══════════════
  TextEditingController _srcCtl(String id) => _src.putIfAbsent(id, () => TextEditingController());
  String _srcText(String id) => _src[id]?.text.trim() ?? '';

  List<(String, Map<String, dynamic>)> _pickedGames() => [for (final g in widget.games) if (_picked.contains(g.$1)) g];

  /// 검색칸 글자(쉼표·줄바꿈으로 여러 개) → 맞는 게임들, 못 찾은 글자
  (List<(String, Map<String, dynamic>)>, List<String>) _search() {
    final terms = _query.text.split(RegExp(r'[,\n，、]')).map((t) => t.trim()).where((t) => t.isNotEmpty).toList();
    final found = <(String, Map<String, dynamic>)>[];
    final seen = <String>{};
    final unmatched = <String>[];
    for (final t in terms) {
      final n = _norm(t);
      final hits = [
        for (final g in widget.games)
          if (hangulMatches(_s(g.$2['title']), t) || hangulMatches(_s(g.$2['bggName']), t)) g, // 초성 검색도 됨 (utils/hangul_search.dart)
      ];
      // 이름이 딱 맞는 게임이 있으면 그것만 (여러 개 붙여넣을 때 '아줄'이 '아줄 듀얼'까지 끌고 오지 않게)
      final exact = hits.where((g) => _norm(_s(g.$2['title'])) == n || _norm(_s(g.$2['bggName'])) == n).toList();
      final use = (terms.length > 1 && exact.isNotEmpty) ? exact : hits;
      if (use.isEmpty) unmatched.add(t);
      for (final g in use) {
        if (seen.add(g.$1)) found.add(g);
      }
    }
    return (found, unmatched);
  }

  Widget _pickBody() {
    final (found, unmatched) = _query.text.trim().isEmpty ? (const <(String, Map<String, dynamic>)>[], const <String>[]) : _search();
    final picked = _pickedGames();
    final manualN = picked.where((g) => _fixedSource(g.$2)).length;
    final aiN = picked.length - (_includeManual ? 0 : manualN);
    final failedIds = [for (final g in widget.games) if (_results[g.$1] != null && _isFail(_results[g.$1]!)) g.$1];
    final locked = _busy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _query,
          enabled: !locked,
          minLines: 1,
          maxLines: 4,
          decoration: toolInput(hint: '게임 이름·초성으로 검색 (예: 스플, ㅅㅍㄹㄷ) — 여러 개는 쉼표나 줄바꿈으로 구분해서 붙여넣어요').copyWith(
            prefixIcon: const Icon(Icons.search_rounded, size: 20),
            suffixIcon: _query.text.isEmpty
                ? null
                : IconButton(icon: const Icon(Icons.close_rounded, size: 18), onPressed: () => setState(_query.clear)),
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          ToolChip(
            label: '실패한 게임 담기 (${widget.games.where((g) => _missKind(g.$1, g.$2).isNotEmpty).length})',
            selected: false,
            icon: Icons.report_gmailerrorred_rounded,
            onTap: locked
                ? null
                : () => setState(() => _picked.addAll([for (final g in widget.games) if (_missKind(g.$1, g.$2).isNotEmpty) g.$1])),
          ),
          if (failedIds.isNotEmpty)
            ToolChip(
              label: '이번에 실패한 ${failedIds.length}개 담기',
              selected: false,
              icon: Icons.history_rounded,
              onTap: locked ? null : () => setState(() => _picked.addAll(failedIds)),
            ),
        ]),
        if (picked.isNotEmpty) ...[
          const SizedBox(height: 14),
          Row(children: [
            ToolHeading('고른 게임 ${picked.length}개'),
            const Spacer(),
            TextButton(onPressed: locked ? null : () => setState(_picked.clear), child: const Text('모두 빼기')),
          ]),
          const SizedBox(height: 4),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final g in picked)
              InputChip(
                label: Text(_s(g.$2['title']), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                onDeleted: locked ? null : () => setState(() => _picked.remove(g.$1)),
                visualDensity: VisualDensity.compact,
              ),
          ]),
        ],
        if (_query.text.trim().isNotEmpty) ...[
          const SizedBox(height: 14),
          Row(children: [
            ToolHeading('찾은 게임 ${found.length}개'),
            const Spacer(),
            if (found.isNotEmpty)
              TextButton(
                onPressed: locked ? null : () => setState(() => _picked.addAll(found.map((g) => g.$1))),
                child: Text('${found.length}개 모두 담기'),
              ),
          ]),
          if (unmatched.isNotEmpty) ...[
            const SizedBox(height: 4),
            ToolNotice(kind: ToolNoticeKind.warn, icon: Icons.search_off_rounded, text: '못 찾은 이름: ${unmatched.join(', ')}'),
            const SizedBox(height: 6),
          ],
          for (final g in found.take(60)) _pickRow(g, locked),
          if (found.length > 60)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('… 외 ${found.length - 60}개 (검색어를 더 좁혀 주세요)', style: const TextStyle(fontSize: 12, color: kAdminMuted)),
            ),
        ],
        if (picked.isNotEmpty) ...[
          const SizedBox(height: 16),
          const ToolHeading('자료 붙여넣기 (선택)'),
          const SizedBox(height: 4),
          const Text(
            'BGG에 없는 게임은 상자 뒷면 글·룰북 일부·판매 페이지 글을 붙여넣어 주세요. 그 글에 있는 내용만으로 4개 언어 소개·간단 규칙·이런 분께를 써요. '
            '영어 이름이 비어 있으면 한국어 제목을 AI가 영어로 옮겨 넣고 "AI 번역 이름"으로 표시해요(이미 있는 영어 이름은 안 바꿔요). 자료를 안 넣은 게임은 BGG에서 찾아요.',
            style: TextStyle(fontSize: 12, color: kAdminMuted, height: 1.4),
          ),
          const SizedBox(height: 8),
          for (final g in picked) _srcRow(g, locked),
        ],
        const SizedBox(height: 16),
        const ToolHeading('다시 쓰는 방법'),
        const SizedBox(height: 8),
        ToolSegment<bool>(
          options: const [
            (false, '설명만 다시 쓰기', Icons.edit_note_rounded),
            (true, '영어 이름도 새로 받기', Icons.translate_rounded),
          ],
          value: _renewName,
          onChanged: locked ? null : (v) => setState(() => _renewName = v),
        ),
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            _renewName
                ? 'BGG에서 영어 이름·설명을 새로 받아 AI가 4개 언어로 다시 써요. BGG에서 못 찾으면 있던 영어 이름은 그대로 둬요.'
                : 'BGG 설명을 AI가 읽고 소개·간단 규칙·이런 분께를 4개 언어로 다시 써요. 영어 이름은 그대로예요.',
            style: const TextStyle(fontSize: 12, color: kAdminMuted, height: 1.4),
          ),
        ),
        const SizedBox(height: 10),
        ToolCheckTile(
          value: _includeManual,
          title: '사장님이 직접 쓴 설명도 덮어쓰기${manualN > 0 ? ' (고른 게임 중 $manualN개)' : ''}',
          subtitle: '안 고르면 직접 쓴 설명은 그대로 두고 건너뛰어요. 덮어쓰면 원래 글은 사라져요.',
          onChanged: locked ? null : (v) => setState(() => _includeManual = v),
        ),
        const SizedBox(height: 14),
        ToolStatRow(stats: [
          ToolStat(label: '고른 게임', value: '${picked.length}개'),
          ToolStat(label: 'AI로 쓸 게임', value: '약 $aiN개'),
          ToolStat(label: '예상 비용', value: '약 \$${(aiN * 0.035).toStringAsFixed(1)}'),
          ToolStat(label: '걸리는 시간', value: '약 ${(aiN / 8).ceil()}분'),
        ]),
        if (!_includeManual && manualN > 0) ...[
          const SizedBox(height: 10),
          ToolNotice(kind: ToolNoticeKind.warn, text: '직접 쓴 설명 $manualN개는 건너뛰어요. 덮어쓰려면 위 칸을 켜 주세요.'),
        ],
      ],
    );
  }

  /// 370차: 고른 게임 한 줄 — [자료 넣기]를 누르면 아래에 글 칸이 열림
  Widget _srcRow((String, Map<String, dynamic>) g, bool locked) {
    final id = g.$1;
    final len = _srcText(id).length;
    final open = _srcOpen == id;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(_s(g.$2['title']), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700))),
        if (len > 0) Text('자료 $len자', style: const TextStyle(fontSize: 12, color: kAdminOk, fontWeight: FontWeight.w700)),
        TextButton(
          onPressed: locked ? null : () => setState(() => _srcOpen = open ? null : id),
          child: Text(open ? '접기' : (len > 0 ? '수정' : '자료 넣기')),
        ),
      ]),
      if (open)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: TextField(
            controller: _srcCtl(id),
            enabled: !locked,
            minLines: 4,
            maxLines: 8,
            maxLength: 6000,
            decoration: toolInput(hint: '상자 뒷면 글, 룰북 일부, 판매 페이지 글을 붙여넣어 주세요'),
            onChanged: (_) => setState(() {}),
          ),
        ),
    ]);
  }

  Widget _pickRow((String, Map<String, dynamic>) g, bool locked) {
    final d = g.$2;
    final on = _picked.contains(g.$1);
    final tags = <String>[
      if (_needsDesc(g.$1, d)) '설명 없음' else if (d['descriptionSource'] == 'manual') '직접 쓴 설명' else if (d['descriptionSource'] == 'material') '자료로 쓴 설명' else 'AI 설명',
      if (d['bggNameAi'] == true) 'AI 번역 이름',
      if (_needsName(g.$1, d)) '영어 이름 없음',
      if (_missKind(g.$1, d) == 'bgg') 'BGG 못 찾음',
      if (_missKind(g.$1, d) == 'ai') 'AI 실패 기록',
    ];
    final en = _s(d['bggName']);
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: locked ? null : () => setState(() => on ? _picked.remove(g.$1) : _picked.add(g.$1)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Checkbox(
            value: on,
            activeColor: kAdminAccent,
            onChanged: locked ? null : (v) => setState(() => v == true ? _picked.add(g.$1) : _picked.remove(g.$1)),
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_s(d['title']), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              Text(
                [if (en.isNotEmpty) en, ...tags].join(' · '),
                style: const TextStyle(fontSize: 12, color: kAdminMuted, height: 1.35),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  // ═══════════════ 탭 3: 결과 ═══════════════
  // 163차: 설명을 못 쓴 이유 → 개수
  Map<String, int> _reasonCounts(List<GameInfoResult> list) {
    final m = <String, int>{};
    for (final r in list) {
      final k = r.reason.isNotEmpty ? r.reason : 'AI 실패';
      m[k] = (m[k] ?? 0) + 1;
    }
    return m;
  }

  Widget _resultBody() {
    if (_results.isEmpty) {
      return const Padding(
        padding: EdgeInsets.only(top: 40),
        child: Center(
          child: Text('아직 한 게임이 없어요.\n[남은 것 채우기]나 [게임 골라서]에서 시작하면 여기에 성공·실패 내역이 쌓여요.',
              textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: kAdminMuted, height: 1.6)),
        ),
      );
    }
    final all = _results.values.toList();
    final ok = all.where(_isOk).toList();
    final bggMiss = all.where(_isBggMiss).toList();
    final aiFail = all.where(_isAiFail).toList();
    final shown = _showAllOk ? ok : ok.take(_okPreview).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToolStatRow(stats: [
          ToolStat(label: '성공한 게임', value: '${ok.length}개', color: ok.isNotEmpty ? kAdminOk : null),
          ToolStat(label: '영어 이름', value: '${all.where((r) => r.name == 'filled' || r.name == 'aiNamed').length}개'),
          ToolStat(label: '설명', value: '${all.where((r) => r.summary == 'filled').length}개'),
          ToolStat(label: '실패한 게임', value: '${bggMiss.length + aiFail.length}개', color: bggMiss.length + aiFail.length > 0 ? kAdminDanger : kAdminOk),
        ]),
        const SizedBox(height: 6),
        const Text('이 창을 연 뒤에 한 게임만 보여요. 닫으면 내역은 사라지지만 채운 내용은 저장돼 있어요.',
            style: TextStyle(fontSize: 12, color: kAdminMuted)),
        if (ok.isNotEmpty) ...[
          const SizedBox(height: 16),
          ToolHeading('성공한 게임 ${ok.length}개'),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(color: const Color(0xFFF1F8F3), borderRadius: BorderRadius.circular(12)),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Column(children: [
              for (final r in shown) _okRow(r),
              if (!_showAllOk && ok.length > _okPreview)
                TextButton(onPressed: () => setState(() => _showAllOk = true), child: Text('나머지 ${ok.length - _okPreview}개 더 보기')),
            ]),
          ),
        ],
        if (bggMiss.isNotEmpty) ...[
          const SizedBox(height: 18),
          ToolHeading('BGG에서 못 찾은 게임 ${bggMiss.length}개'),
          const SizedBox(height: 4),
          const Text('영어 이름은 게임 수정 창의 "영어 이름" 칸에 직접 넣어 주세요. 다음 [남은 것 채우기]부터는 건너뛰어요.',
              style: TextStyle(fontSize: 12, color: kAdminMuted)),
          const SizedBox(height: 8),
          ToolNotice(
            kind: ToolNoticeKind.warn,
            icon: Icons.search_off_rounded,
            child: SelectableText(bggMiss.map((r) => r.title).join(', '), style: const TextStyle(fontSize: 13, height: 1.5)),
          ),
        ],
        if (aiFail.isNotEmpty) ...[
          const SizedBox(height: 18),
          ToolHeading('AI가 설명을 못 쓴 게임 ${aiFail.length}개'),
          const SizedBox(height: 4),
          const Text('[게임 골라서]에서 다시 해 보거나 게임 수정 창에서 직접 써 주세요.', style: TextStyle(fontSize: 12, color: kAdminMuted)),
          const SizedBox(height: 8),
          // 163차: 이유별 개수 (모두 같은 이유면 그게 원인 — 예: AI 키가 틀림)
          for (final e in _reasonCounts(aiFail).entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text('• ${e.key}: ${e.value}개', style: TextStyle(fontSize: 13, color: e.key.startsWith('AI') ? kAdminDanger : kAdminMuted)),
            ),
          const SizedBox(height: 4),
          ToolNotice(
            kind: ToolNoticeKind.warn,
            icon: Icons.edit_off_outlined,
            child: SelectableText(aiFail.map((r) => r.title).join(', '), style: const TextStyle(fontSize: 13, height: 1.5)),
          ),
        ],
        if (bggMiss.isNotEmpty || aiFail.isNotEmpty) ...[
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.manage_search_rounded, size: 18),
              label: const Text('실패한 게임을 골라서 탭으로 보내기'),
              onPressed: _busy
                  ? null
                  : () => setState(() {
                        _picked.addAll([...bggMiss, ...aiFail].map((r) => r.id));
                        _tab = _Tab.pick;
                      }),
            ),
          ),
        ],
        if (_done) ...[
          const SizedBox(height: 10),
          const ToolNotice(icon: Icons.check_circle_outline_rounded, text: '끝났어요. [손님 앱 새로고침]을 눌러야 패드에 바로 보여요.'),
        ],
      ],
    );
  }

  Widget _okRow(GameInfoResult r) {
    final what = [if (r.name == 'filled') '영어 이름', if (r.name == 'aiNamed') '영어 이름(AI)', if (r.summary == 'filled') '설명', if (r.translated && r.summary != 'filled') '번역'];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        const Icon(Icons.check_circle_rounded, size: 16, color: kAdminOk),
        const SizedBox(width: 8),
        Expanded(child: Text(r.title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700))),
        Text(what.join(' · '), style: const TextStyle(fontSize: 12, color: kAdminMuted)),
      ]),
    );
  }
}

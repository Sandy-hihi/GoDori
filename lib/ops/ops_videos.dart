import 'package:flutter/material.dart';

import '../services/rule_video_service.dart' show RuleVideoChapter;
import '../utils/mp4_info.dart';
import '../widgets/rule_video_chapters_editor.dart';
import '../widgets/game_admin/game_form.dart' show pickVideoFile, ruleVideoMaxBytes, PickedVideo;
import '../widgets/game_admin/tool_dialog_kit.dart';
import '../widgets/admin_page.dart';
import 'ops_pager.dart';
import 'ops_service.dart';

/// 운영자 페이지 '공용 룰 영상' 탭 (92차) — 서버 functions/src/video.js shared*
///
/// BGG 번호 기준으로 한 번만 올리면, 그 BGG 번호(geekId)의 게임이 있는 모든 매장 패드에서 재생됨.
/// 매장이 직접 올린 영상이 있으면 매장 영상이 먼저. R2 저장비가 매장 수와 상관없이 한 벌 값만 듦.
/// 패드는 게임 목록을 하루 1번만 받아서(game_catalog.dart), 새 공용 영상은 다음 날(또는 매장 '손님 앱 새로고침' 뒤)부터 보임.
class OpsSharedVideosTab extends StatefulWidget {
  const OpsSharedVideosTab({super.key});

  @override
  State<OpsSharedVideosTab> createState() => _OpsSharedVideosTabState();
}

class _OpsSharedVideosTabState extends State<OpsSharedVideosTab> {
  final _bggId = TextEditingController();
  final _title = TextEditingController();
  final _search = TextEditingController(); // 309차: 게임 이름·BGG 번호 검색
  final _moveStore = TextEditingController(text: 'platform6'); // 93차: 매장 영상 → 공용 옮기기
  bool _moving = false;
  final _statusStore = TextEditingController(text: 'platform6'); // 349차: 매장별 영상 현황
  bool _statusLoading = false;
  String? _statusError;
  Map<String, dynamic>? _status; // { storeId, total, counts, groups, hiddenSkipped }
  List<Map<String, dynamic>> _videos = [];
  int _page = 0; // 309차: 쪽 넘기기
  static const _pageSize = 10;
  int _totalBytes = 0;
  bool _loading = true;
  String? _error;
  String? _busyKey; // 올리는 중인 '<BGG 번호>:<화질>'
  double _progress = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// 검색어에 맞는 영상만 (게임 이름·BGG 번호, 대소문자·띄어쓰기 무시)
  List<Map<String, dynamic>> get _filtered {
    final q = _search.text.replaceAll(' ', '').toLowerCase();
    if (q.isEmpty) return _videos;
    return [
      for (final v in _videos)
        if ('${v['title'] ?? ''}'.replaceAll(' ', '').toLowerCase().contains(q) ||
            '${v['bggId']}'.contains(q) ||
            _aliasesOf(v).any((a) => a.contains(q)))
          v,
    ];
  }

  /// 348차: 이 영상에 연결된 다른 판 BGG 번호들
  List<String> _aliasesOf(Map<String, dynamic> v) => [for (final a in (v['aliases'] as List? ?? const [])) a.toString()];

  @override
  void dispose() {
    _bggId.dispose();
    _title.dispose();
    _moveStore.dispose();
    _statusStore.dispose();
    _search.dispose();
    super.dispose();
  }

  // 349차: 매장별 영상 현황 — 누를 때만 그 매장 게임 문서를 한 번 읽음(게임 수만큼 읽기)
  Future<void> _checkStatus() async {
    final storeId = _statusStore.text.trim();
    if (storeId.isEmpty) return;
    setState(() {
      _statusLoading = true;
      _statusError = null;
    });
    try {
      final r = await OpsService.sharedVideoStoreStatus(storeId);
      if (!mounted) return;
      setState(() => _status = r);
    } catch (e) {
      if (mounted) setState(() => _statusError = '$e');
    } finally {
      if (mounted) setState(() => _statusLoading = false);
    }
  }

  List<Map<String, dynamic>> _statusGroup(String k) {
    final g = (_status?['groups'] as Map?)?[k];
    return [for (final x in (g as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
  }

  // 349차: 추천 후보에 연결 (원래 영상 번호 = 후보, 연결할 번호 = 이 게임의 BGG 번호) — 추천만 하고 누를 때만 연결
  Future<void> _linkSuggestion(Map<String, dynamic> game, Map<String, dynamic> sug) async {
    final aliasId = '${game['bggId']}';
    final primary = '${sug['bggId']}';
    try {
      await OpsService.addSharedVideoAlias(primary, aliasId);
      if (!mounted) return;
      setState(() {
        final groups = Map<String, dynamic>.from(_status!['groups'] as Map);
        final none = [for (final x in (groups['none'] as List)) Map<String, dynamic>.from(x as Map)];
        // 같은 BGG 번호의 다른 게임도 같이 연결됨
        final moved = none.where((x) => '${x['bggId']}' == aliasId).toList();
        none.removeWhere((x) => '${x['bggId']}' == aliasId);
        final alias = [for (final x in (groups['alias'] as List)) Map<String, dynamic>.from(x as Map)];
        for (final m in moved) {
          alias.add({'id': m['id'], 'title': m['title'], 'bggId': m['bggId'], 'primary': primary, 'primaryTitle': sug['title']});
        }
        groups['none'] = none;
        groups['alias'] = alias;
        final counts = Map<String, dynamic>.from(_status!['counts'] as Map);
        counts['none'] = none.length;
        counts['alias'] = alias.length;
        _status = {..._status!, 'groups': groups, 'counts': counts};
      });
      _snack("'${game['title']}'(BGG #$aliasId)를 #$primary '${sug['title']}' 영상에 연결했어요. 풀려면 그 영상 줄의 [BGG 연결]에서 풀어 주세요.");
      await _load();
    } catch (e) {
      _snack('연결하지 못했어요: $e', error: true);
    }
  }

  /// 349차: 불러온 매장 게임 목록(매장별 영상 현황)에서 이름으로 찾기 — 'BGG 연결' 창용. 같은 BGG 번호는 한 번만, 최대 8개
  List<Map<String, dynamic>> _findGames(String q, {required String exceptId}) {
    final n = q.replaceAll(' ', '').toLowerCase();
    if (n.isEmpty || _status == null) return const [];
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final k in const ['none', 'alias', 'own', 'shared']) {
      for (final g in _statusGroup(k)) {
        final id = '${g['bggId']}';
        if (id == exceptId || !'${g['title']}'.replaceAll(' ', '').toLowerCase().contains(n)) continue;
        if (!seen.add(id)) continue;
        out.add({...g, 'group': k});
        if (out.length >= 8) return out;
      }
    }
    return out;
  }

  // 영상 없는 게임 → 위 '공용 영상 올리기' 칸에 BGG 번호·이름을 넣어 줌
  void _fillUpload(Map<String, dynamic> game) {
    _bggId.text = '${game['bggId']}';
    _title.text = '${game['title']}';
    _snack('위 "공용 영상 올리기" 칸에 BGG #${game['bggId']}를 넣었어요. 1080p 올리기를 눌러 주세요.');
  }

  Widget _statusPanel() {
    final st = _status;
    final counts = (st?['counts'] as Map?) ?? const {};
    int c(String k) => (counts[k] as num?)?.toInt() ?? 0;
    return AdminPanel(
      icon: Icons.fact_check_outlined,
      title: '매장별 영상 현황',
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
          SizedBox(width: 180, child: TextField(controller: _statusStore, decoration: toolInput(label: '매장 아이디'), onSubmitted: (_) => _checkStatus())),
          _statusLoading
              ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
              : AdminToolGroup(children: [AdminToolButton(icon: Icons.fact_check_outlined, label: '확인하기', onPressed: _checkStatus)]),
          const Text('누를 때만 그 매장 게임을 한 번 읽어요(게임 수만큼 읽기).', style: TextStyle(color: Colors.black54, fontSize: 13)),
        ]),
        if (_statusError != null) ...[
          const SizedBox(height: 10),
          ToolNotice(text: _statusError!, kind: ToolNoticeKind.danger),
        ],
        if (st != null) ...[
          const SizedBox(height: 12),
          Text(
              '${st['storeId']} · 손님에게 보이는 게임 ${st['total']}개 — 공용 ${c('shared')} · 연결 ${c('alias')} · 매장 영상 ${c('own')} · 영상 없음 ${c('none')} · BGG 번호 없음 ${c('noBgg')}'
              '${(st['hiddenSkipped'] as num?) != null && (st['hiddenSkipped'] as num) > 0 ? ' (숨김 게임 ${st['hiddenSkipped']}개 제외)' : ''}',
              style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          _statusSection('none', '❌ 영상 없음', initiallyOpen: true),
          _statusSection('alias', '🔗 연결된 번호로 재생'),
          _statusSection('shared', '✅ 공용 영상으로 재생'),
          _statusSection('own', '🏪 매장이 직접 올린 영상'),
          _statusSection('noBgg', '⚠ BGG 번호 없음 (영상을 붙일 수 없어요)'),
        ],
      ]),
    );
  }

  Widget _statusSection(String key, String label, {bool initiallyOpen = false}) {
    final items = _statusGroup(key);
    if (items.isEmpty) return const SizedBox.shrink();
    return ExpansionTile(
      key: PageStorageKey('status-$key-${_status?['storeId']}'),
      initiallyExpanded: initiallyOpen,
      tilePadding: EdgeInsets.zero,
      title: Text('$label (${items.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
      children: [
        for (final g in items)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('${g['title']}${g['bggId'] != null ? '  ·  BGG #${g['bggId']}' : ''}'),
            subtitle: key == 'alias'
                ? Text("→ #${g['primary']} ${g['primaryTitle'] ?? ''} 영상 사용")
                : key == 'none' && (g['suggestions'] as List? ?? const []).isEmpty
                    ? const Text('이름이 비슷한 공용 영상이 없어요.')
                    : null,
            trailing: key == 'none'
                ? ConstrainedBox(constraints: const BoxConstraints(maxWidth: 600), child: Wrap(spacing: 8, runSpacing: 4, alignment: WrapAlignment.end, children: [
                    for (final s in (g['suggestions'] as List? ?? const []))
                      AdminToolButton(
                        icon: Icons.add_link,
                        label: "추천: #${(s as Map)['bggId']} ${s['title']}에 연결",
                        onPressed: _busyKey != null ? null : () => _linkSuggestion(g, Map<String, dynamic>.from(s)),
                      ),
                    AdminToolButton(icon: Icons.upload, label: '올리기 칸에 넣기', onPressed: () => _fillUpload(g)),
                  ]))
                : null,
          ),
      ],
    );
  }

  // 93차: 매장이 올린 영상을 공용으로 옮기기 — 미리 보기 → 확인 → 옮기기 (파일은 R2에 그대로, 기록만 옮김)
  Future<void> _moveFromStore() async {
    final storeId = _moveStore.text.trim();
    if (storeId.isEmpty) return;
    setState(() => _moving = true);
    try {
      final preview = await OpsService.moveStoreVideosToShared(storeId, dryRun: true);
      final moved = [for (final m in (preview['moved'] as List? ?? const [])) Map<String, dynamic>.from(m as Map)];
      final skipped = [for (final s in (preview['skipped'] as List? ?? const [])) Map<String, dynamic>.from(s as Map)];
      if (!mounted) return;
      if (moved.isEmpty) {
        _snack(skipped.isEmpty ? '$storeId 매장에 옮길 영상이 없어요.' : '옮길 수 있는 영상이 없어요. (건너뜀 ${skipped.length}개 — BGG 번호 없음 또는 공용 영상이 이미 있음)');
        return;
      }
      String line(Map<String, dynamic> m) =>
          "${m['title']} (BGG #${m['bggId'] ?? '-'}) ${(m['qualities'] as List? ?? const []).map((q) => '${q}p').join('·')}";
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => ToolDialogShell(
          icon: Icons.drive_file_move_outlined,
          title: '$storeId 매장 영상 ${moved.length}개를 공용으로 옮길까요?',
          width: 520,
          children: [
            const ToolNotice(
                text: '옮기면 이 게임들은 같은 BGG 번호의 게임이 있는 모든 매장에서 재생돼요. '
                    '영상 파일은 그대로이고, 이 매장의 게임 목록에는 "공용 룰 영상"으로 표시돼요.'),
            const SizedBox(height: 12),
            const ToolHeading('옮길 것'),
            for (final m in moved) Text('• ${line(m)}'),
            if (skipped.isNotEmpty) ...[
              const SizedBox(height: 12),
              const ToolHeading('건너뛸 것 (매장 영상으로 남음)'),
              for (final s in skipped) Text('• ${line(s)} — ${s['reason']}', style: const TextStyle(color: Colors.black54)),
            ],
          ],
          actions: [
            ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(ctx, false)),
            ToolDialogButton(label: '${moved.length}개 옮기기', primary: true, onPressed: () => Navigator.pop(ctx, true)),
          ],
        ),
      );
      if (go != true) return;
      final r = await OpsService.moveStoreVideosToShared(storeId, dryRun: false);
      _snack('${(r['moved'] as List? ?? const []).length}개를 공용으로 옮겼어요. '
          '패드에는 그 매장이 "손님 앱 새로고침"을 누르거나 다음 날부터 공용으로 보여요(그 전에도 재생은 돼요).');
      await _load();
    } catch (e) {
      _snack('옮기지 못했어요: $e', error: true);
    } finally {
      if (mounted) setState(() => _moving = false);
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await OpsService.sharedVideos();
      if (!mounted) return;
      setState(() {
        _videos = [for (final v in (r['videos'] as List? ?? const [])) Map<String, dynamic>.from(v as Map)];
        _page = 0;
        _totalBytes = (r['totalBytes'] as num?)?.toInt() ?? 0;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  void _snack(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? const Color(0xFFD64545) : null,
    ));
  }

  Future<void> _upload(String bggId, String title, String quality) async {
    if (!RegExp(r'^\d{1,9}$').hasMatch(bggId)) {
      _snack('BGG 번호(숫자)를 넣어 주세요. 예: 카탄 13', error: true);
      return;
    }
    final PickedVideo? v = await pickVideoFile();
    if (v == null) return;
    final info = Mp4Info.parse(v.bytes);
    final check = checkRuleVideo(info, quality: quality, sizeBytes: v.bytes.length, maxBytes: ruleVideoMaxBytes);
    if (!check.ok || check.warnings.isNotEmpty) {
      if (!mounted) return;
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => ToolDialogShell(
          icon: check.ok ? Icons.movie_outlined : Icons.error_outline,
          title: check.ok ? '영상 확인' : '올릴 수 없는 영상이에요',
          width: 480,
          children: [
            Text(v.name, style: const TextStyle(fontWeight: FontWeight.bold)),
            if (info.summary.isNotEmpty) Text(info.summary, style: const TextStyle(color: Colors.black54)),
            const SizedBox(height: 8),
            for (final e in check.errors) Padding(padding: const EdgeInsets.only(bottom: 6), child: ToolNotice(text: e, kind: ToolNoticeKind.danger)),
            for (final w in check.warnings) Padding(padding: const EdgeInsets.only(bottom: 6), child: ToolNotice(text: w, kind: ToolNoticeKind.warn)),
          ],
          actions: [
            ToolDialogButton(label: check.ok ? '취소' : '닫기', primary: !check.ok, onPressed: () => Navigator.pop(ctx, false)),
            if (check.ok) ToolDialogButton(label: '그래도 올리기', primary: true, onPressed: () => Navigator.pop(ctx, true)),
          ],
        ),
      );
      if (go != true) return;
    }
    setState(() {
      _busyKey = '$bggId:$quality';
      _progress = 0;
    });
    try {
      await OpsService.uploadSharedVideo(
        bggId: bggId,
        title: title,
        quality: quality,
        bytes: v.bytes,
        meta: {
          'width': info.width,
          'height': info.height,
          'fps': info.fps,
          'durationSec': info.durationSec,
          'videoCodec': info.videoCodec,
        },
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      _snack('BGG #$bggId ${quality}p 공용 영상을 올렸어요. (${v.sizeMB.toStringAsFixed(1)}MB) '
          '패드에는 다음 날부터, 또는 매장이 "손님 앱 새로고침"을 누르면 보여요.');
      _bggId.clear();
      _title.clear();
      await _load();
      // 166차: 1080p를 올렸으면 바로 목차 창 (<게임>_챕터.txt 불러오기) — '나중에'로 닫아도 됨
      if (quality == '1080' && mounted) {
        final now = _videos.where((x) => x['bggId'].toString() == bggId).firstOrNull;
        if (now != null) {
          if (mounted) setState(() => _busyKey = null);
          await _editChapters(now, afterUpload: true);
        }
      }
    } catch (e) {
      _snack('영상을 올리지 못했어요: $e', error: true);
    } finally {
      if (mounted) setState(() => _busyKey = null);
    }
  }

  Future<void> _delete(Map<String, dynamic> v) async {
    final bggId = v['bggId'].toString();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => ToolDialogShell(
        icon: Icons.delete_outline,
        title: '공용 영상 지우기',
        width: 460,
        children: [
          ToolNotice(
            kind: ToolNoticeKind.danger,
            text: "'${v['title'] ?? ''}' (BGG #$bggId) 공용 영상(1080p·720p)을 지울까요?\n"
                '이 영상을 쓰던 모든 매장 패드에서 안 나와요.'
                '${_aliasesOf(v).isEmpty ? '' : '\n연결된 BGG ${_aliasesOf(v).map((a) => '#$a').join(', ')}도 같이 안 나오고, 연결도 사라져요.'}',
          ),
        ],
        actions: [
          ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(ctx, false)),
          ToolDialogButton(label: '지우기', primary: true, onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await OpsService.deleteSharedVideo(bggId);
      _snack('지웠어요.');
      await _load();
    } catch (e) {
      _snack('지우지 못했어요: $e', error: true);
    }
  }

  // 348차: BGG 연결 — 룰이 같은 다른 판(예: 2011판·2019판)의 BGG 번호를 이 영상에 연결.
  // 연결한 번호의 게임도 같은 영상(파일은 한 벌)을 틀고, 영상·목차·자막은 원래 번호에서만 고침
  Future<void> _editAliases(Map<String, dynamic> v) async {
    final bggId = v['bggId'].toString();
    final aliases = _aliasesOf(v);
    final input = TextEditingController();
    var busy = false;
    var changed = false;
    String? err;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
        Future<void> run(Future<void> Function() job) async {
          setD(() {
            busy = true;
            err = null;
          });
          try {
            await job();
            changed = true;
          } catch (e) {
            err = '$e';
          }
          if (ctx.mounted) setD(() => busy = false);
        }

        Future<void> add() => run(() async {
              final id = input.text.trim();
              if (!RegExp(r'^\d{1,9}$').hasMatch(id)) throw '번호(숫자)를 넣거나, 게임 이름을 치고 아래 목록에서 골라 주세요.';
              if (id == bggId || aliases.contains(id)) throw '이미 연결돼 있어요.';
              await OpsService.addSharedVideoAlias(bggId, id);
              aliases
                ..add(id)
                ..sort((a, b) => int.parse(a).compareTo(int.parse(b)));
              input.clear();
            });

        return ToolDialogShell(
          icon: Icons.link,
          title: "BGG 연결 — ${(v['title'] ?? '').toString().isEmpty ? '' : '${v['title']} '}#$bggId",
          width: 500,
          children: [
            const ToolNotice(
                text: '룰이 같은 다른 판(예: 2011년판·2019년판)의 BGG 번호를 연결하면, 그 번호의 게임도 이 영상을 같이 써요. '
                    '영상 파일은 한 벌이라 저장비가 늘지 않아요. 패드에는 다음 날(또는 매장이 "손님 앱 새로고침"을 누르면) 보여요.'),
            const SizedBox(height: 12),
            const ToolHeading('연결된 BGG 번호'),
            const SizedBox(height: 6),
            if (aliases.isEmpty) const Text('아직 없어요.', style: TextStyle(color: Colors.black54)),
            for (final a in aliases)
              Row(children: [
                Expanded(child: Text('• BGG #$a')),
                TextButton(
                  onPressed: busy
                      ? null
                      : () => run(() async {
                            await OpsService.removeSharedVideoAlias(a);
                            aliases.remove(a);
                          }),
                  child: const Text('연결 풀기', style: TextStyle(color: kAdminDanger)),
                ),
              ]),
            const SizedBox(height: 12),
            Row(children: [
              SizedBox(
                width: 180,
                child: TextField(
                  controller: input,
                  keyboardType: TextInputType.number,
                  decoration: toolInput(label: 'BGG 번호 또는 게임 이름', hint: '예: 버건디'),
                  onChanged: (_) => setD(() => err = null),
                  onSubmitted: busy ? null : (_) => add(),
                ),
              ),
              const SizedBox(width: 12),
              busy
                  ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                  : AdminToolGroup(children: [AdminToolButton(icon: Icons.add_link, label: '연결', onPressed: add)]),
            ]),
            // 349차: 게임 이름으로 찾기 — 매장 게임 목록(매장별 영상 현황과 같은 목록)에서
            if (_status == null) ...[
              const SizedBox(height: 10),
              Row(children: [
                const Expanded(child: Text('게임 이름으로 찾으려면 매장 게임 목록을 한 번 불러와야 해요.', style: TextStyle(color: Colors.black54, fontSize: 13))),
                AdminToolGroup(children: [
                  AdminToolButton(
                    icon: Icons.download_outlined,
                    label: '${_statusStore.text.trim()} 게임 불러오기',
                    onPressed: busy || _statusLoading
                        ? null
                        : () async {
                            setD(() => busy = true);
                            await _checkStatus();
                            if (ctx.mounted) setD(() => busy = false);
                          },
                  ),
                ]),
              ]),
            ] else if (input.text.trim().isNotEmpty && !RegExp(r'^\d+$').hasMatch(input.text.trim())) ...[
              const SizedBox(height: 10),
              Builder(builder: (_) {
                final found = _findGames(input.text, exceptId: bggId);
                if (found.isEmpty) return const Text('이름이 맞는 게임이 없어요. (BGG 번호가 없는 게임은 안 나와요)', style: TextStyle(color: Colors.black54));
                String note(String g) => switch (g) {
                      'none' => '영상 없음',
                      'alias' => '다른 영상에 연결됨 — 연결하면 이 영상으로 옮겨져요',
                      'own' => '매장이 올린 영상이 있음',
                      _ => '따로 올린 공용 영상이 있어 연결할 수 없어요',
                    };
                return Column(children: [
                  for (final g in found)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text("${g['title']}  ·  BGG #${g['bggId']}"),
                      subtitle: Text(note('${g['group']}')),
                      enabled: g['group'] != 'shared' && !aliases.contains('${g['bggId']}'),
                      onTap: g['group'] == 'shared' || aliases.contains('${g['bggId']}')
                          ? null
                          : () => setD(() {
                                input.text = '${g['bggId']}';
                                err = null;
                              }),
                      trailing: aliases.contains('${g['bggId']}') ? const Text('연결됨') : null,
                    ),
                ]);
              }),
            ] else if (RegExp(r'^\d+$').hasMatch(input.text.trim()) && _status != null) ...[
              Builder(builder: (_) {
                final id = input.text.trim();
                final m = [for (final k in const ['none', 'alias', 'own', 'shared']) ..._statusGroup(k)].where((g) => '${g['bggId']}' == id).firstOrNull;
                return Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(m == null ? '이 번호의 게임이 ${_status!['storeId']} 매장에는 없어요. (번호가 맞으면 그대로 연결해도 돼요)' : "선택한 게임: ${m['title']}",
                      style: const TextStyle(color: Colors.black54, fontSize: 13)),
                );
              }),
            ],
            if (err != null) ...[
              const SizedBox(height: 10),
              ToolNotice(text: err!, kind: ToolNoticeKind.danger),
            ],
          ],
          actions: [ToolDialogButton(label: '닫기', primary: true, onPressed: () => Navigator.pop(ctx))],
        );
      }),
    );
    input.dispose();
    if (changed) await _load();
  }

  // 157차: 목차 (손님 패드 재생바 구간 표시)
  Future<void> _editChapters(Map<String, dynamic> v, {bool afterUpload = false}) async {
    final bggId = v['bggId'].toString();
    final x = v['q1080'] is Map ? v['q1080'] : v['q720'];
    final saved = await showRuleVideoChaptersEditor(
      context,
      title: (v['title'] ?? '').toString().isEmpty ? 'BGG #$bggId' : v['title'].toString(),
      current: RuleVideoChapter.listFrom(v['chapters']),
      durationSec: x is Map ? (x['durationSec'] as num?)?.toDouble() : null,
      afterUpload: afterUpload,
      staleNote: !afterUpload && _chaptersStale(v) ? '⚠ 영상을 목차보다 나중에 바꿨어요. 새 영상의 챕터 파일로 다시 넣어 주세요.' : null,
      save: (chapters) => OpsService.saveSharedVideoChapters(bggId, chapters),
    );
    if (saved) await _load();
  }

  // 166차: 목차를 넣은 뒤에 영상(1080p·720p)을 바꿨으면 true — 목차가 예전 영상 기준일 수 있음
  bool _chaptersStale(Map<String, dynamic> v) {
    final at = DateTime.tryParse((v['chaptersAt'] ?? '').toString());
    if (at == null) return false;
    for (final q in ['1080', '720']) {
      final x = v['q$q'];
      final up = x is Map ? DateTime.tryParse((x['uploadedAt'] ?? '').toString()) : null;
      if (up != null && up.isAfter(at)) return true;
    }
    return false;
  }

  String _mb(num? bytes) => '${((bytes ?? 0) / 1048576).toStringAsFixed(0)}MB';

  String _qualityText(Map<String, dynamic> v, String q) {
    final x = v['q$q'];
    if (x is! Map) return '${q}p 없음';
    final d = (x['durationSec'] as num?)?.toDouble();
    return '${q}p ${_mb(x['sizeBytes'] as num?)}${d != null ? ' · ${d ~/ 60}분 ${(d % 60).round()}초' : ''}';
  }

  Widget _uploadButton(String bggId, String title, String quality, {String? label}) {
    final busy = _busyKey == '$bggId:$quality';
    if (busy) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Text('올리는 중 ${(_progress * 100).toStringAsFixed(0)}%'),
      );
    }
    return AdminToolButton(
      icon: Icons.upload,
      label: label ?? '${quality}p 올리기',
      onPressed: _busyKey != null ? null : () => _upload(bggId, title, quality),
    );
  }

  @override
  Widget build(BuildContext context) {
    final gb = _totalBytes / (1024 * 1024 * 1024);
    final monthly = (gb - 10).clamp(0, double.infinity) * 0.015; // R2 저장 $0.015/GB·월, 10GB 무료 (전송 무료)
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const AdminPageHeader(
          icon: Icons.video_library_outlined,
          title: '공용 룰 영상',
          subtitle: 'BGG 번호 기준으로 한 번만 올리면, 그 게임이 있는 모든 매장 패드에서 재생돼요. 매장이 직접 올린 영상이 있으면 그게 먼저예요.\n'
              '룰이 같은 다른 판(예: 2011·2019판)은 목록의 "BGG 연결"로 번호만 더 이어 붙이면 영상 하나를 같이 써요.\n'
              '패드는 게임 목록을 하루 1번만 받아서, 새 영상은 다음 날부터(또는 매장이 "손님 앱 새로고침"을 누르면 바로) 보여요.',
        ),
        const SizedBox(height: 12),
        Text('공용 영상 ${_videos.length}개 게임 · ${gb.toStringAsFixed(1)}GB · R2 저장비 약 \$${monthly.toStringAsFixed(2)}/월 (매장 영상 제외)',
            style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 16),
        AdminPanel(
          icon: Icons.upload_file_outlined,
          title: '공용 영상 올리기',
          margin: EdgeInsets.zero,
          padding: const EdgeInsets.all(16),
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 160,
                  child: TextField(
                    controller: _bggId,
                    keyboardType: TextInputType.number,
                    decoration: toolInput(label: 'BGG 번호', hint: '예: 13'),
                  ),
                ),
                SizedBox(
                  width: 240,
                  child: TextField(
                    controller: _title,
                    decoration: toolInput(label: '게임 이름 (목록 표시용)'),
                  ),
                ),
                ListenableBuilder(
                  listenable: Listenable.merge([_bggId, _title]),
                  builder: (context, _) => AdminToolGroup(children: [
                    _uploadButton(_bggId.text.trim(), _title.text.trim(), '1080'),
                    _uploadButton(_bggId.text.trim(), _title.text.trim(), '720', label: '720p 올리기 (선택)'),
                  ]),
                ),
              ],
            ),
        ),
        const SizedBox(height: 12),
        AdminPanel(
          icon: Icons.drive_file_move_outlined,
          title: '매장 영상 → 공용',
          margin: EdgeInsets.zero,
          padding: const EdgeInsets.all(16),
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 180,
                  child: TextField(
                    controller: _moveStore,
                    decoration: toolInput(label: '매장 아이디'),
                  ),
                ),
                _moving
                    ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                    : AdminToolGroup(children: [
                        AdminToolButton(
                          icon: Icons.drive_file_move_outlined,
                          label: '미리 보기',
                          onPressed: _busyKey != null ? null : _moveFromStore,
                        ),
                      ]),
              ],
            ),
        ),
        const SizedBox(height: 12),
        _statusPanel(),
        const SizedBox(height: 16),
        if (!_loading && _error == null && _videos.isNotEmpty) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: TextField(
                controller: _search,
                decoration: toolInput(hint: '게임 이름 또는 BGG 번호 검색').copyWith(
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          tooltip: '지우기',
                          onPressed: () => setState(() {
                            _search.clear();
                            _page = 0;
                          }),
                        ),
                ),
                onChanged: (_) => setState(() => _page = 0),
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (_loading)
          const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
        else if (_error != null)
          Row(children: [
            Expanded(child: Text(_error!, style: const TextStyle(color: Color(0xFFD64545)))),
            AdminToolGroup(children: [AdminToolButton(icon: Icons.refresh, label: '다시', onPressed: _load)]),
          ])
        else if (_videos.isEmpty)
          const Padding(padding: EdgeInsets.all(24), child: Text('아직 올린 공용 영상이 없어요.'))
        else if (_filtered.isEmpty)
          const Padding(padding: EdgeInsets.all(24), child: Text('검색 결과가 없어요.'))
        else
          AdminPanel(
            margin: EdgeInsets.zero,
            padding: EdgeInsets.zero,
            child: Column(children: [
              for (final v in OpsPager.slice(_filtered, _page, _pageSize))
                ListTile(
                  title: Text("${(v['title'] ?? '').toString().isEmpty ? '(이름 없음)' : v['title']}  ·  BGG #${v['bggId']}"),
                  subtitle: Text('${_qualityText(v, '1080')}   /   ${_qualityText(v, '720')}'
                      '${v['chapters'] is List && (v['chapters'] as List).isNotEmpty ? '   /   목차 ${(v['chapters'] as List).length}개' : '   /   목차 없음'}'
                      '${_chaptersStale(v) ? '  ⚠ 목차가 예전 영상 기준일 수 있음' : ''}'
                      '${_aliasesOf(v).isEmpty ? '' : '   /   연결 BGG ${_aliasesOf(v).map((a) => '#$a').join(', ')}'}'),
                  trailing: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: AdminToolGroup(children: [
                        _uploadButton(v['bggId'].toString(), (v['title'] ?? '').toString(), '1080', label: '1080p 바꾸기'),
                        _uploadButton(v['bggId'].toString(), (v['title'] ?? '').toString(), '720',
                            label: v['q720'] is Map ? '720p 바꾸기' : '720p 올리기'),
                        AdminToolButton(
                          icon: Icons.format_list_numbered,
                          label: v['chapters'] is List && (v['chapters'] as List).isNotEmpty ? '목차 고치기' : '목차 넣기',
                          onPressed: _busyKey != null ? null : () => _editChapters(v),
                        ),
                        AdminToolButton(
                          icon: Icons.link,
                          label: _aliasesOf(v).isEmpty ? 'BGG 연결' : 'BGG 연결 ${_aliasesOf(v).length}',
                          onPressed: _busyKey != null ? null : () => _editAliases(v),
                        ),
                        AdminToolButton(
                          icon: Icons.delete_outline,
                          label: '지우기',
                          color: kAdminDanger,
                          onPressed: _busyKey != null ? null : () => _delete(v),
                        ),
                      ]),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: OpsPager(page: _page, total: _filtered.length, pageSize: _pageSize, onPage: (v) => setState(() => _page = v)),
              ),
            ]),
          ),
      ],
    );
  }
}

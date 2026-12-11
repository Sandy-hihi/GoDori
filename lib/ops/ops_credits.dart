import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';

import 'ops_service.dart';

/// AI 기능(API) 목록 — (서버 기능 이름, 화면 이름, 쓰는 API). 서버 functions/src/credits.js AI_FEATURES와 같은 이름·순서.
/// 새 AI 기능을 더하면 서버 AI_FEATURES·이 목록 한 줄씩. (340차: 매장 [설정] 줄·'크레딧' 탭·한도 창이 같이 씀)
const kOpsCreditFeatures = [
  ('aiGameInfo', '게임 설명 AI', 'Claude Opus 5.5'),
  ('aiTranslate', '자동 번역(Claude)', 'Claude Sonnet 5.5'),
  ('googleTranslate', '구글 번역', 'Google Cloud Translation · Claude가 막히거나 실패했을 때도 이쪽'),
];

String _fmtNum(num? v) {
  final n = v ?? 0;
  return n == n.roundToDouble() ? n.toInt().toString() : n.toStringAsFixed(1);
}

/// 340차: 한도 창을 열고 [저장]까지 — 전체 월 한도 + 기능(API)별 월 한도를 한 번에. 저장했으면 true.
///   data = 서버 /api/ops/credits 의 한 매장 값(monthlyLimit·used·byFeature·featureLimits)
Future<bool> editOpsCreditLimits(BuildContext context, String storeId, Map<String, dynamic> data) async {
  final res = await showDialog<Map<String, Object?>>(
    context: context,
    builder: (ctx) => OpsCreditLimitDialog(storeId: storeId, data: data),
  );
  if (res == null || !context.mounted) return false;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await OpsService.setCreditLimits(
      storeId,
      monthlyLimit: res['limit'] as int?,
      featureLimits: Map<String, int?>.from(res['features'] as Map),
    );
    messenger.showSnackBar(SnackBar(content: Text('$storeId: 한도를 저장했어요.')));
    return true;
  } on OpsException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
    return false;
  }
}

/// 338차 운영자 페이지: 매장 [설정] 창의 'AI 크레딧' 줄 — 서버 /api/ops/credits · /api/ops/store-credits
///   크레딧 = 우리 기준 단위(1크레딧 ≈ 원가 $0.001). Claude 토큰·구글 번역 글자를 한 곳(functions/src/credits.js)에서 환산해 셈.
///   월 한도를 다 쓰면 그 매장만 AI(게임 설명·번역)가 멈춤. 한도 비움 = 무제한(예전 매장 그대로). 달은 서울 시각 기준으로 1일에 새로 시작.
///   (340차) 전체 한도와 따로 기능(API)별 한도도 둘 수 있음 — 둘 다 걸리고, 어느 쪽이든 먼저 다 쓰면 막힘(기능별은 그 기능만).
///   기능 스위치(게임 설명 AI·자동 번역)는 같은 창 위쪽 '기능 켜기·끄기'에 있음.
class OpsCreditsRow extends StatefulWidget {
  final String storeId;
  const OpsCreditsRow({super.key, required this.storeId});

  @override
  State<OpsCreditsRow> createState() => _OpsCreditsRowState();
}

class _OpsCreditsRowState extends State<OpsCreditsRow> {
  Map<String, dynamic>? _data;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await OpsService.credits(widget.storeId);
      if (mounted) {
        setState(() {
          _data = d;
          _error = null;
        });
      }
    } on OpsException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _changeLimit() async {
    final d = _data;
    if (d == null) return;
    setState(() => _busy = true);
    final saved = await editOpsCreditLimits(context, widget.storeId, d);
    if (saved) await _load();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text('크레딧 정보를 못 불러왔어요: $_error', style: const TextStyle(color: kAdminMuted, fontSize: 13)),
      );
    }
    final d = _data;
    if (d == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    final limit = d['monthlyLimit'] as num?;
    final used = d['used'] as num?;
    final exhausted = d['exhausted'] == true;
    final by = d['byFeature'] is Map ? Map<String, dynamic>.from(d['byFeature'] as Map) : const <String, dynamic>{};
    Map<String, dynamic> feat(String key) => by[key] is Map ? Map<String, dynamic>.from(by[key] as Map) : const <String, dynamic>{};
    String part(String key, String label) {
      final f = feat(key);
      final lim = f['limit'] as num?;
      return '$label ${_fmtNum(f['credits'] as num?)}${lim == null ? '' : ' / 한도 ${_fmtNum(lim)}'} (${f['calls'] ?? 0}번)';
    }

    final exhaustedFeatures = [for (final f in kOpsCreditFeatures) if (feat(f.$1)['exhausted'] == true) f.$2];
    final head = limit == null
        ? '${d['month']} · 사용 ${_fmtNum(used)} 크레딧 · 월 한도 없음(무제한)'
        : '${d['month']} · 사용 ${_fmtNum(used)} / 한도 ${_fmtNum(limit)} 크레딧 (남음 ${_fmtNum(d['remaining'] as num?)})';
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(head, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
            const SizedBox(height: 2),
            Text(
              [for (final f in kOpsCreditFeatures) part(f.$1, f.$2)].join(' · '),
              style: const TextStyle(color: kAdminMuted, fontSize: 12, height: 1.4),
            ),
            if (exhausted)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text('⚠ 이번 달 전체 한도를 다 썼어요 — 이 매장은 다음 달 1일까지 AI(게임 설명·번역)가 멈춰 있어요.',
                    style: TextStyle(color: kAdminDanger, fontSize: 12, fontWeight: FontWeight.w700)),
              )
            else if (exhaustedFeatures.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('⚠ ${exhaustedFeatures.join('·')} 한도를 다 썼어요 — 그 기능만 다음 달 1일까지 멈춰 있어요.',
                    style: const TextStyle(color: kAdminDanger, fontSize: 12, fontWeight: FontWeight.w700)),
              ),
          ]),
        ),
        const SizedBox(width: 12),
        AdminToolButton(icon: Icons.speed, label: '한도 바꾸기', onPressed: _busy ? null : _changeLimit),
      ]),
    );
  }
}

/// 한도 바꾸기 창 — 매장 [설정] 줄과 '크레딧' 탭이 같이 씀 (338차, 340차: 기능별 한도 칸 추가)
///   결과: { 'limit': int?(전체), 'features': { 기능이름: int? } } — 비운 칸은 null(무제한), 전부 보내서 그대로 저장
class OpsCreditLimitDialog extends StatefulWidget {
  const OpsCreditLimitDialog({super.key, required this.storeId, required this.data});
  final String storeId;
  final Map<String, dynamic> data;

  @override
  State<OpsCreditLimitDialog> createState() => _OpsCreditLimitDialogState();
}

class _OpsCreditLimitDialogState extends State<OpsCreditLimitDialog> {
  late final TextEditingController _all = TextEditingController(text: _initial(widget.data['monthlyLimit']));
  late final Map<String, TextEditingController> _feat = {
    for (final f in kOpsCreditFeatures) f.$1: TextEditingController(text: _initial(_featureLimit(f.$1))),
  };

  static String _initial(Object? v) => v is num ? v.toInt().toString() : '';

  Object? _featureLimit(String key) {
    final fl = widget.data['featureLimits'];
    return fl is Map ? fl[key] : null;
  }

  num? _featureUsed(String key) {
    final by = widget.data['byFeature'];
    final f = by is Map ? by[key] : null;
    return f is Map ? f['credits'] as num? : null;
  }

  @override
  void dispose() {
    _all.dispose();
    for (final c in _feat.values) {
      c.dispose();
    }
    super.dispose();
  }

  // 비우면 무제한(null). 숫자가 너무 크면 서버가 거절(최대 1억)
  static int? _val(TextEditingController c) => int.tryParse(c.text.trim());
  static bool _ok(TextEditingController c) => c.text.trim().isEmpty || (_val(c) != null && _val(c)! >= 0);
  bool get _allOk => _ok(_all) && _feat.values.every(_ok);

  Map<String, Object?> get _result => {
        'limit': _val(_all),
        'features': {for (final e in _feat.entries) e.key: _val(e.value)},
      };

  Widget _field(TextEditingController c, String label) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: c,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: toolInput(label: label),
          onChanged: (_) => setState(() {}),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final zeros = [
      if (_val(_all) == 0) '전체',
      for (final f in kOpsCreditFeatures) if (_val(_feat[f.$1]!) == 0) f.$2,
    ];
    final allLimit = _val(_all);
    final sum = _feat.values.fold<int>(0, (a, c) => a + (_val(c) ?? 0));
    final allFeaturesSet = _feat.values.every((c) => _val(c) != null);
    final overSum = allLimit != null && allFeaturesSet && sum > allLimit;
    return ToolDialogShell(
      icon: Icons.speed,
      title: '${widget.storeId} — AI 월 한도',
      width: 460,
      children: [
        _field(_all, '전체 월 한도 (크레딧) — 이번 달 ${_fmtNum(widget.data['used'] as num?)} 사용 · 비우면 무제한'),
        for (final f in kOpsCreditFeatures)
          _field(_feat[f.$1]!, '${f.$2} 한도 (크레딧) — ${f.$3} · 이번 달 ${_fmtNum(_featureUsed(f.$1))} 사용 · 비우면 무제한'),
        const ToolNotice(
          text: '1크레딧 ≈ 원가 \$0.001. 게임 설명 AI 1개 ≈ 36크레딧(추정), 구글 번역 1,000자 = 20크레딧이에요. '
              '전체 한도와 기능별 한도는 둘 다 걸려요 — 전체를 다 쓰면 모든 AI가, 기능별 한도를 다 쓰면 그 기능만 멈추고, '
              '매달 1일(서울)에 새로 시작해요. 여러 요청이 겹치면 한도를 조금 넘길 수 있어요.',
        ),
        if (overSum)
          ToolNotice(
            kind: ToolNoticeKind.info,
            text: '기능별 한도 합(${_fmtNum(sum)})이 전체 한도(${_fmtNum(allLimit)})보다 커요. 전체 한도가 먼저 걸리니 괜찮다면 그대로 두세요.',
          ),
        if (zeros.isNotEmpty) ToolNotice(kind: ToolNoticeKind.warn, text: '0이면 ${zeros.join('·')}은(는) 바로 못 써요.'),
      ],
      actions: [
        ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(context)),
        ToolDialogButton(label: '저장', primary: true, onPressed: _allOk ? () => Navigator.pop(context, _result) : null),
      ],
    );
  }
}

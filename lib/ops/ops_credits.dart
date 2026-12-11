import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';

import 'ops_service.dart';

/// 338차 운영자 페이지: 매장 [설정] 창의 'AI 크레딧' 줄 — 서버 /api/ops/credits · /api/ops/store-credits
///   크레딧 = 우리 기준 단위(1크레딧 ≈ 원가 $0.001). Claude 토큰·구글 번역 글자를 한 곳(functions/src/credits.js)에서 환산해 셈.
///   월 한도를 다 쓰면 그 매장만 AI(게임 설명·번역)가 멈춤. 한도 비움 = 무제한(예전 매장 그대로). 달은 서울 시각 기준으로 1일에 새로 시작.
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

  static String _fmt(num? v) {
    final n = v ?? 0;
    return n == n.roundToDouble() ? n.toInt().toString() : n.toStringAsFixed(1);
  }

  Future<void> _changeLimit() async {
    final d = _data;
    if (d == null) return;
    final res = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (ctx) => OpsCreditLimitDialog(storeId: widget.storeId, current: d['monthlyLimit'] as num?, used: d['used'] as num?),
    );
    if (res == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final limit = res['limit'] as int?;
      await OpsService.setCreditLimit(widget.storeId, limit);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${widget.storeId}: 월 한도를 ${limit == null ? '무제한' : '$limit 크레딧'}으로 바꿨어요.')),
        );
      }
    } on OpsException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
    String part(String key, String label) {
      final f = by[key] is Map ? Map<String, dynamic>.from(by[key] as Map) : const <String, dynamic>{};
      return '$label ${_fmt(f['credits'] as num?)} (${f['calls'] ?? 0}번)';
    }

    final head = limit == null
        ? '${d['month']} · 사용 ${_fmt(used)} 크레딧 · 월 한도 없음(무제한)'
        : '${d['month']} · 사용 ${_fmt(used)} / 한도 ${_fmt(limit)} 크레딧 (남음 ${_fmt(d['remaining'] as num?)})';
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(head, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
            const SizedBox(height: 2),
            Text(
              '${part('aiGameInfo', '게임 설명 AI')} · ${part('aiTranslate', '자동 번역')}',
              style: const TextStyle(color: kAdminMuted, fontSize: 12, height: 1.4),
            ),
            if (exhausted)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text('⚠ 이번 달 한도를 다 썼어요 — 이 매장은 다음 달 1일까지 AI(게임 설명·번역)가 멈춰 있어요.',
                    style: TextStyle(color: kAdminDanger, fontSize: 12, fontWeight: FontWeight.w700)),
              ),
          ]),
        ),
        const SizedBox(width: 12),
        AdminToolButton(icon: Icons.speed, label: '한도 바꾸기', onPressed: _busy ? null : _changeLimit),
      ]),
    );
  }
}

/// 한도 바꾸기 창 — 매장 [설정] 줄과 '크레딧' 탭이 같이 씀 (338차)
class OpsCreditLimitDialog extends StatefulWidget {
  const OpsCreditLimitDialog({required this.storeId, required this.current, required this.used});
  final String storeId;
  final num? current;
  final num? used;

  @override
  State<OpsCreditLimitDialog> createState() => _OpsCreditLimitDialogState();
}

class _OpsCreditLimitDialogState extends State<OpsCreditLimitDialog> {
  late final TextEditingController _c = TextEditingController(text: widget.current == null ? '' : widget.current!.toInt().toString());

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  // 비우면 무제한(null). 숫자가 너무 크면 서버가 거절(최대 1억)
  int? get _value => int.tryParse(_c.text.trim());
  bool get _ok => _c.text.trim().isEmpty || (_value != null && _value! >= 0);

  @override
  Widget build(BuildContext context) {
    final zero = _value == 0;
    return ToolDialogShell(
      icon: Icons.speed,
      title: '${widget.storeId} — AI 월 한도',
      width: 440,
      children: [
        TextField(
          controller: _c,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: toolInput(label: '월 한도 (크레딧) — 비우면 무제한'),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) {
            if (_ok) Navigator.pop(context, <String, Object?>{'limit': _value});
          },
        ),
        ToolNotice(
          text: '1크레딧 ≈ 원가 \$0.001. 게임 설명 AI 1개 ≈ 36크레딧(추정), 구글 번역 1,000자 = 20크레딧이에요. '
              '한도를 다 쓰면 이 매장만 게임 설명 AI·자동 번역이 멈추고, 매달 1일(서울)에 새로 시작해요. '
              '여러 요청이 겹치면 한도를 조금 넘길 수 있어요.',
        ),
        if (zero)
          const ToolNotice(kind: ToolNoticeKind.warn, text: '0이면 이 매장은 바로 AI를 못 써요.'),
      ],
      actions: [
        ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(context)),
        ToolDialogButton(label: '저장', primary: true, onPressed: _ok ? () => Navigator.pop(context, <String, Object?>{'limit': _value}) : null),
      ],
    );
  }
}

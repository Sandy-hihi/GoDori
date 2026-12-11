import 'package:flutter/material.dart';

import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_page.dart';

import 'ops_credits.dart';
import 'ops_service.dart';

/// 338차 운영자 페이지 '크레딧' 탭 — 모든 매장의 AI·번역 사용량과 월 한도를 한눈에
///   서버 GET /api/ops/credits (매장 목록 + 매장마다 이번 달 요약, 매장당 문서 3~4개 읽음 → 탭을 열거나 [새로고침]할 때만 불러옴)
///   ① 위쪽 요약 칸  ② 매장별 사용량·한도 표(사용 많은 순, 한도 바꾸기)  ③ API(기능)별 크레딧 현황 표
///   크레딧 단위·단가는 서버 한 곳(functions/src/credits.js)에서 환산 — 여기서는 받은 값을 더하기만 함
class OpsCreditsTab extends StatefulWidget {
  const OpsCreditsTab({super.key});

  @override
  State<OpsCreditsTab> createState() => _OpsCreditsTabState();
}

class _OpsCreditsTabState extends State<OpsCreditsTab> {
  late Future<Map<String, dynamic>> _future = OpsService.allCredits();
  bool _busy = false;

  /// 서버 AI_FEATURES와 같은 순서·이름 — 목록은 ops_credits.dart(kOpsCreditFeatures)에 한 곳
  static const _features = kOpsCreditFeatures;

  void _reload() => setState(() => _future = OpsService.allCredits());

  static num _n(Object? v) => v is num ? v : 0;

  static String _fmt(num? v) {
    final n = v ?? 0;
    final s = n == n.roundToDouble() ? n.toInt().toString() : n.toStringAsFixed(1);
    final neg = s.startsWith('-');
    final body = neg ? s.substring(1) : s;
    final dot = body.indexOf('.');
    final intPart = dot < 0 ? body : body.substring(0, dot);
    final rest = dot < 0 ? '' : body.substring(dot);
    final b = StringBuffer();
    for (var i = 0; i < intPart.length; i++) {
      if (i > 0 && (intPart.length - i) % 3 == 0) b.write(',');
      b.write(intPart[i]);
    }
    return '${neg ? '-' : ''}$b$rest';
  }

  /// 1크레딧 ≈ 원가 $0.001
  static String _usd(num credits) => '\$${(credits / 1000).toStringAsFixed(credits >= 1000 ? 2 : 3)}';

  static String _status(String? s) => switch (s) {
        'active' => '운영 중',
        'pending' => '승인 대기',
        'suspended' => '정지',
        'rejected' => '거절',
        _ => s ?? '-',
      };

  Map<String, dynamic> _feat(Map<String, dynamic> s, String key) {
    final by = s['byFeature'];
    final f = by is Map ? by[key] : null;
    return f is Map ? Map<String, dynamic>.from(f) : const {};
  }

  Future<void> _changeLimit(Map<String, dynamic> s) async {
    setState(() => _busy = true);
    final saved = await editOpsCreditLimits(context, '${s['id']}', s);
    if (mounted) {
      setState(() => _busy = false);
      if (saved) _reload();
    }
  }

  Widget _header() => AdminPageHeader(
        icon: Icons.toll_outlined,
        title: '크레딧',
        subtitle: 'AI·번역 사용량과 매장별 월 한도 — 1크레딧 ≈ 원가 \$0.001, 매달 1일(서울)에 새로 시작해요',
        actions: [
          AdminToolGroup(children: [AdminToolButton(icon: Icons.refresh, label: '새로고침', onPressed: _reload)]),
        ],
      );

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return ListView(padding: const EdgeInsets.all(24), children: [
            _header(),
            const SizedBox(height: 60),
            const Center(child: CircularProgressIndicator()),
          ]);
        }
        if (snap.hasError) {
          return ListView(padding: const EdgeInsets.all(24), children: [
            _header(),
            const SizedBox(height: 40),
            AdminEmpty(
              icon: Icons.error_outline,
              title: '크레딧 현황을 못 불러왔어요',
              message: '${snap.error}\n(서버가 아직 배포 전이면 이 화면은 비어 있어요)',
              action: AdminPrimaryButton(icon: Icons.refresh, label: '다시 시도', onPressed: _reload),
            ),
          ]);
        }
        final data = snap.data ?? const <String, dynamic>{};
        final stores = [
          for (final x in (data['stores'] as List? ?? const []))
            if (x is Map) Map<String, dynamic>.from(x),
        ]..sort((a, b) => _n(b['used']).compareTo(_n(a['used'])));
        final month = data['month'] ?? '-';

        // 합계 — 서버가 매장마다 보낸 값을 더하기만 함
        num totalUsed = 0, totalCalls = 0, inTok = 0, outTok = 0, chars = 0;
        var exhausted = 0, limited = 0;
        final perFeature = {for (final f in _features) f.$1: (credits: 0.0, calls: 0, onCount: 0, limited: 0, exhausted: 0)};
        for (final s in stores) {
          totalUsed += _n(s['used']);
          totalCalls += _n(s['calls']);
          inTok += _n(s['inTok']);
          outTok += _n(s['outTok']);
          chars += _n(s['chars']);
          var anyLimit = s['monthlyLimit'] != null;
          var anyExhausted = s['exhausted'] == true;
          final sw = s['features'] is Map ? s['features'] as Map : const {};
          for (final f in _features) {
            final x = _feat(s, f.$1);
            final old = perFeature[f.$1]!;
            perFeature[f.$1] = (
              credits: old.credits + _n(x['credits']).toDouble(),
              calls: old.calls + _n(x['calls']).toInt(),
              onCount: old.onCount + (sw[f.$1] == false ? 0 : 1),
              limited: old.limited + (x['limit'] != null ? 1 : 0),
              exhausted: old.exhausted + (x['exhausted'] == true ? 1 : 0),
            );
            if (x['limit'] != null) anyLimit = true;
            if (x['exhausted'] == true) anyExhausted = true;
          }
          if (anyLimit) limited++;
          if (anyExhausted) exhausted++;
        }

        return ListView(padding: const EdgeInsets.all(24), children: [
          _header(),
          const SizedBox(height: 16),
          AdminStatRow(stats: [
            AdminStat(icon: Icons.toll_outlined, label: '$month 전체 사용', value: '${_fmt(totalUsed)} 크레딧', note: '원가 약 ${_usd(totalUsed)}'),
            AdminStat(icon: Icons.bolt_outlined, label: '호출 수', value: '${_fmt(totalCalls)}번', note: 'AI·번역 합계'),
            AdminStat(icon: Icons.storefront_outlined, label: '한도를 정한 매장', value: '$limited / ${stores.length}곳', note: '전체·기능별 중 하나라도 정한 매장'),
            AdminStat(
              icon: Icons.block_outlined,
              label: '한도를 다 쓴 매장',
              value: '$exhausted곳',
              color: exhausted > 0 ? kAdminDanger : kAdminOk,
              note: exhausted > 0 ? '전체 또는 일부 기능이 멈춤' : '없음',
            ),
          ]),
          _storePanel(stores),
          _featurePanel(perFeature, totalUsed, inTok, outTok, chars, stores.length),
        ]);
      },
    );
  }

  // ── ② 매장별 사용량·한도 ──
  Widget _storePanel(List<Map<String, dynamic>> stores) {
    return AdminPanel(
      icon: Icons.storefront_outlined,
      title: '매장별 사용량·한도',
      subtitle: '사용이 많은 매장부터. 기능 칸은 "사용 / 그 기능 한도"예요. 전체 한도를 다 쓰면 그 매장의 모든 AI가, 기능별 한도를 다 쓰면 그 기능만 멈춰요(비운 한도는 무제한).',
      child: stores.isEmpty
          ? const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('등록된 매장이 없어요.', style: TextStyle(color: kAdminMuted)))
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                headingTextStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: kAdminAccent),
                dataTextStyle: const TextStyle(fontSize: 13.5, color: Color(0xFF1F2937)),
                columnSpacing: 22,
                horizontalMargin: 8,
                dataRowMinHeight: 52,
                dataRowMaxHeight: 60,
                columns: [
                  const DataColumn(label: Text('매장')),
                  const DataColumn(label: Text('상태')),
                  const DataColumn(label: Text('이번 달 사용'), numeric: true),
                  const DataColumn(label: Text('월 한도'), numeric: true),
                  const DataColumn(label: Text('사용률')),
                  const DataColumn(label: Text('남은 크레딧'), numeric: true),
                  for (final f in _features) DataColumn(label: Text(f.$2), numeric: true),
                  const DataColumn(label: Text('스위치')),
                  const DataColumn(label: Text('')),
                ],
                rows: [for (final s in stores) _storeRow(s)],
              ),
            ),
    );
  }

  /// 기능 한 칸: '사용 / 그 기능 한도 (호출 수)' — 그 기능 한도를 다 쓴 칸은 빨강
  Widget _featureCell(Map<String, dynamic> s, String key) {
    final x = _feat(s, key);
    final lim = x['limit'] as num?;
    final ex = x['exhausted'] == true;
    final text = '${_fmt(_n(x['credits']))}${lim == null ? '' : ' / ${_fmt(lim)}'}  (${_fmt(_n(x['calls']))}번)';
    return Text(text, style: ex ? const TextStyle(color: kAdminDanger, fontWeight: FontWeight.w700) : null);
  }

  DataRow _storeRow(Map<String, dynamic> s) {
    final used = _n(s['used']);
    final limit = s['monthlyLimit'] as num?;
    final exhausted = s['exhausted'] == true;
    final name = '${s['name'] ?? ''}'.trim();
    final sw = s['features'] is Map ? s['features'] as Map : const {};
    final off = [for (final f in _features) if (sw[f.$1] == false) f.$2];
    final ratio = limit == null ? null : (limit <= 0 ? 1.0 : (used / limit).clamp(0.0, 1.0).toDouble());
    final barColor = exhausted ? kAdminDanger : (ratio != null && ratio >= 0.8 ? kAdminWarn : kAdminOk);
    final status = s['status'] as String?;
    return DataRow(cells: [
      DataCell(Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(name.isEmpty ? '${s['id']}' : name, style: const TextStyle(fontWeight: FontWeight.w700)),
        if (name.isNotEmpty) Text('${s['id']}', style: const TextStyle(fontSize: 11.5, color: kAdminMuted)),
      ])),
      DataCell(AdminBadge(_status(status), color: status == 'active' ? kAdminOk : (status == 'pending' ? kAdminWarn : kAdminMuted))),
      DataCell(Text('${_fmt(used)}  (${_usd(used)})')),
      DataCell(Text(limit == null ? '무제한' : _fmt(limit))),
      DataCell(limit == null
          ? const Text('-', style: TextStyle(color: kAdminMuted))
          : SizedBox(
              width: 120,
              child: Row(children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(value: ratio, minHeight: 8, color: barColor, backgroundColor: kAdminBorder),
                  ),
                ),
                const SizedBox(width: 6),
                Text('${((ratio ?? 0) * 100).round()}%', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: barColor)),
              ]),
            )),
      DataCell(exhausted
          ? const AdminBadge('한도 소진', color: kAdminDanger, icon: Icons.block)
          : Text(limit == null ? '-' : _fmt(s['remaining'] as num?))),
      for (final f in _features) DataCell(_featureCell(s, f.$1)),
      DataCell(off.isEmpty
          ? const Text('모두 켜짐', style: TextStyle(color: kAdminMuted, fontSize: 12.5))
          : AdminBadge('${off.join('·')} 꺼짐', color: kAdminWarn)),
      DataCell(AdminToolButton(icon: Icons.speed, label: '한도', onPressed: _busy ? null : () => _changeLimit(s))),
    ]);
  }

  // ── ③ API(기능)별 현황 ──
  Widget _featurePanel(Map<String, ({double credits, int calls, int onCount, int limited, int exhausted})> per, num totalUsed, num inTok, num outTok, num chars, int storeCount) {
    final rows = <DataRow>[];
    for (final f in _features) {
      final v = per[f.$1]!;
      final avg = v.calls == 0 ? 0.0 : v.credits / v.calls;
      final share = totalUsed <= 0 ? 0 : (v.credits / totalUsed * 100).round();
      rows.add(DataRow(cells: [
        DataCell(Text(f.$2, style: const TextStyle(fontWeight: FontWeight.w700))),
        DataCell(Text(f.$3, style: const TextStyle(fontSize: 12.5, color: kAdminMuted))),
        DataCell(Text(_fmt(v.credits))),
        DataCell(Text(_usd(v.credits))),
        DataCell(Text('${_fmt(v.calls)}번')),
        DataCell(Text(v.calls == 0 ? '-' : _fmt(double.parse(avg.toStringAsFixed(1))))),
        DataCell(Text('$share%')),
        DataCell(Text('${v.onCount} / $storeCount곳')),
        DataCell(Text('${v.limited}곳')),
        DataCell(v.exhausted > 0 ? AdminBadge('${v.exhausted}곳 소진', color: kAdminDanger) : const Text('없음', style: TextStyle(color: kAdminMuted))),
      ]));
    }
    return AdminPanel(
      icon: Icons.api_outlined,
      title: 'API(기능)별 크레딧 현황',
      subtitle: '이번 달 모든 매장 합계. 사용 크레딧은 서버가 응답의 실제 토큰·글자 수로 계산한 값이에요.',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            headingTextStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: kAdminAccent),
            dataTextStyle: const TextStyle(fontSize: 13.5, color: Color(0xFF1F2937)),
            columnSpacing: 26,
            horizontalMargin: 8,
            columns: const [
              DataColumn(label: Text('기능')),
              DataColumn(label: Text('쓰는 API')),
              DataColumn(label: Text('사용 크레딧'), numeric: true),
              DataColumn(label: Text('원가 환산'), numeric: true),
              DataColumn(label: Text('호출 수'), numeric: true),
              DataColumn(label: Text('호출당 평균'), numeric: true),
              DataColumn(label: Text('전체 비중'), numeric: true),
              DataColumn(label: Text('켜진 매장')),
              DataColumn(label: Text('한도 정한 매장')),
              DataColumn(label: Text('한도 소진')),
            ],
            rows: rows,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          '토큰·글자 합계: Claude 입력 ${_fmt(inTok)} · 출력 ${_fmt(outTok)} 토큰, 구글 번역 ${_fmt(chars)}자. '
          '토큰은 기능별로 나눠 저장하지 않아 합계로만 보여요.',
          style: const TextStyle(fontSize: 12.5, color: kAdminMuted, height: 1.5),
        ),
        const SizedBox(height: 4),
        const Text(
          '※ 구글 번역 월 50만 자 무료는 프로젝트 전체에 걸린 혜택이라 매장별로 나누지 않고, 처음 글자부터 계산해요. '
          '실제 청구액은 Anthropic 콘솔·구글 결제 화면과 견줘 보세요.',
          style: TextStyle(fontSize: 12.5, color: kAdminMuted, height: 1.5),
        ),
      ]),
    );
  }
}

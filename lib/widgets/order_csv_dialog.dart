import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'package:boardpad/services/csv_read_guard.dart';
import 'package:boardpad/services/file_download.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/toss_pos_service.dart';
import 'package:boardpad/services/usage_meter.dart';
import 'package:boardpad/utils/csv_export.dart';
import 'package:boardpad/utils/order_csv.dart';
import 'package:boardpad/widgets/csv_export_dialog.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';

/// 362차: 관리자 웹 '주문 기록' → [CSV 내려받기] 첫 창 — 기간(오늘·어제·이번 주·이번 달·지난달·직접, 최대 31일)과
/// 시간대(선택)를 고르고 [불러오기] → 그 기간 패드 주문(Firestore, 주문 수만큼 읽기)과 포스 계산서(토스 연동 매장 — 서버가 토스에서,
/// Firestore 읽기 약 2건)를 받아 → 354차 'CSV 내려받기' 창(모양·열 고르기)을 엶. 시간대 거르기는 받은 뒤 화면에서만(읽기 +0).
/// '매출 합계 보기'(359차)를 켠 매장만 버튼이 보임(주문 기록 화면).
Future<void> showOrderCsvDialog(
  BuildContext context, {
  required bool withPos, // 토스 연동 + 주문 기록 포스 계산서 켬
  required String Function(Object? room) roomLabel,
  required String Function(Map<String, dynamic> d) statusLabel,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _OrderCsvDialog(host: context, withPos: withPos, roomLabel: roomLabel, statusLabel: statusLabel),
  );
}

class _OrderCsvDialog extends StatefulWidget {
  final BuildContext host; // 다음 창(열 고르기)을 열 화면
  final bool withPos;
  final String Function(Object? room) roomLabel;
  final String Function(Map<String, dynamic> d) statusLabel;
  const _OrderCsvDialog({required this.host, required this.withPos, required this.roomLabel, required this.statusLabel});

  @override
  State<_OrderCsvDialog> createState() => _OrderCsvDialogState();
}

class _OrderCsvDialogState extends State<_OrderCsvDialog> {
  static const _maxDays = 31;
  static const _padLimit = 5000;
  String _preset = 'today';
  DateTimeRange? _custom;
  bool _timeOn = false;
  int _startH = 18;
  int _endH = 22; // 24 = 밤 12시
  bool _busy = false;
  String? _error;

  static DateTime _kstMidnight(int y, int m, int d) => DateTime.utc(y, m, d).subtract(const Duration(hours: 9));

  /// [시작, 끝) — 한국 날짜 0시(UTC 순간)
  (DateTime, DateTime) get _range {
    final now = DateTime.now();
    final k = now.toUtc().add(const Duration(hours: 9));
    final today = kstDayStart(now);
    final tomorrow = kstDayStart(now, addDays: 1);
    final c = _custom;
    return switch (_preset) {
      'yesterday' => (kstDayStart(now, addDays: -1), today),
      'week' => (kstDayStart(now, addDays: -(k.weekday - 1)), tomorrow), // 이번 주 월요일부터
      'month' => (_kstMidnight(k.year, k.month, 1), tomorrow),
      'lastMonth' => (_kstMidnight(k.year, k.month - 1, 1), _kstMidnight(k.year, k.month, 1)),
      'custom' when c != null => (_kstMidnight(c.start.year, c.start.month, c.start.day), _kstMidnight(c.end.year, c.end.month, c.end.day + 1)),
      _ => (today, tomorrow),
    };
  }

  static String _md(DateTime t) {
    final k = t.toUtc().add(const Duration(hours: 9));
    return '${k.month}월 ${k.day}일';
  }

  String get _rangeText {
    final (from, to) = _range;
    final last = to.subtract(const Duration(milliseconds: 1));
    final a = _md(from), b = _md(last);
    return a == b ? a : '$a ~ $b';
  }

  String _h(int h) => h == 24 ? '24:00' : '${h.toString().padLeft(2, '0')}:00';

  Future<void> _pickRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2026, 1, 1),
      lastDate: now,
      initialDateRange: _custom ?? DateTimeRange(start: now.subtract(const Duration(days: 6)), end: now),
      helpText: '내려받을 기간 (최대 $_maxDays일)',
    );
    if (picked == null || !mounted) return;
    final days = DateTime.utc(picked.end.year, picked.end.month, picked.end.day)
            .difference(DateTime.utc(picked.start.year, picked.start.month, picked.start.day))
            .inDays +
        1;
    setState(() {
      if (days > _maxDays) {
        _error = '한 번에 최대 $_maxDays일까지 받을 수 있어요. (고른 기간 $days일) 기간을 나눠서 받아 주세요.';
      } else {
        _custom = picked;
        _preset = 'custom';
        _error = null;
      }
    });
  }

  /// 서버 읽기 — 패드 주문(Firestore) + 포스 계산서(토스, 연동 매장만). 시간대 거르기 전 원본
  Future<(List<OrderCsvPad>, List<TossPosOrder>?, List<String>, bool)> _read(DateTime from, DateTime to) async {
    final snap = await StoreScope.col('orders')
        .where('timestamp', isGreaterThanOrEqualTo: Timestamp.fromDate(from))
        .where('timestamp', isLessThan: Timestamp.fromDate(to))
        .orderBy('timestamp')
        .limit(_padLimit)
        .get()
        .metered();
    final pad = [
      for (final d in snap.docs)
        if (d.data()['timestamp'] is Timestamp) OrderCsvPad((d.data()['timestamp'] as Timestamp).toDate(), d.id, d.data()),
    ];
    final notes = <String>[];
    if (snap.docs.length >= _padLimit) notes.add('패드 주문이 너무 많아 앞의 $_padLimit건만 받았어요.');
    List<TossPosOrder>? pos;
    var posFailed = false;
    if (widget.withPos) {
      try {
        final r = await TossPosService.posOrders(from, to);
        if (!r.off) {
          pos = r.orders;
          if (r.more) notes.add('포스 계산서가 너무 많아 최근 것 일부만 받았어요. 기간을 나눠 받아 주세요.');
        }
      } on TossPosException catch (e) {
        notes.add('포스 계산서는 못 받았어요: ${e.message}');
        posFailed = true;
      }
    }
    return (pad, pos, notes, posFailed);
  }

  Future<void> _load() async {
    if (!fileDownloadSupported) {
      setState(() => _error = 'CSV 내려받기는 컴퓨터 브라우저(관리자 웹)에서 할 수 있어요.');
      return;
    }
    final (from, to) = _range;
    if (to.difference(from) > const Duration(days: _maxDays + 1)) {
      setState(() => _error = '한 번에 최대 $_maxDays일까지 받을 수 있어요.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // 363차: 같은 기간을 5분 안에 다시 받으면 다시 안 읽고, 10분에 5번까지만 새로 읽음 (CsvReadGuard)
      final got = await CsvReadGuard.load(
        'orderLog',
        '${from.millisecondsSinceEpoch}-${to.millisecondsSinceEpoch}-${widget.withPos}',
        () => _read(from, to),
        until: to, // 오늘·이번 주처럼 지금이 들어 있으면 30초만 기억
        keep: (r) => !r.$4, // 포스 계산서를 못 받은 결과는 기억 안 함(바로 다시 시도할 수 있게)
      );
      var pad = got.$1;
      var pos = got.$2;
      final notes = [...got.$3];
      final timeOn = _timeOn && _startH != _endH; // 시작=끝이면 하루 전체
      if (timeOn) {
        final s = _startH * 60, e = _endH * 60;
        pad = pad.where((o) => orderCsvInTime(o.at, s, e)).toList();
        pos = pos?.where((b) => b.at != null && orderCsvInTime(b.at!, s, e)).toList();
      }
      if (!mounted) return;
      final (a, b) = (csvDateTime(from).substring(0, 10), csvDateTime(to.subtract(const Duration(milliseconds: 1))).substring(0, 10));
      final period = a == b ? a : '$a~$b';
      final time = timeOn ? ' ${_h(_startH)}~${_h(_endH)}' : '';
      final host = widget.host;
      Navigator.pop(context);
      if (!host.mounted) return;
      showCsvExportDialog(
        host,
        title: '주문 기록 CSV 내려받기',
        subtitle: '$_rangeText$time · 패드 주문 ${pad.length}건'
            '${pos == null ? '' : ' · 포스 계산서 ${pos.length}건'}'
            '${notes.isEmpty ? '' : '\n${notes.join(' ')}'}',
        fileKind: '주문 기록 $period${timeOn ? ' ${_h(_startH).substring(0, 2)}시-${_h(_endH).substring(0, 2)}시' : ''}',
        layouts: orderCsvLayouts(pad: pad, pos: pos, roomLabel: widget.roomLabel, statusLabel: widget.statusLabel),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is CsvReadLimit ? e.message : '주문을 불러오지 못했어요: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget chip(String key, String label) => ToolChip(
          label: label,
          selected: _preset == key,
          onTap: _busy
              ? null
              : () => setState(() {
                    _preset = key;
                    _error = null;
                  }),
        );
    DropdownButton<int> hour(int value, List<int> hours, ValueChanged<int> onChanged) => DropdownButton<int>(
          value: value,
          items: [for (final h in hours) DropdownMenuItem(value: h, child: Text(_h(h)))],
          onChanged: _busy || !_timeOn ? null : (v) => setState(() => onChanged(v ?? value)),
        );
    return ToolDialogShell(
      icon: Icons.download_rounded,
      title: '주문 기록 CSV 내려받기',
      subtitle: '기간을 고르고 [불러오기]를 누르면, 다음 창에서 모양과 내려받을 항목을 골라요.',
      width: 600,
      actions: [
        ToolDialogButton(label: '닫기', onPressed: _busy ? null : () => Navigator.pop(context)),
        ToolDialogButton(label: _busy ? '불러오는 중…' : '불러오기', primary: true, onPressed: _busy ? null : _load),
      ],
      children: [
        const Text('기간', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          chip('today', '오늘'),
          chip('yesterday', '어제'),
          chip('week', '이번 주'),
          chip('month', '이번 달'),
          chip('lastMonth', '지난달'),
          ToolChip(
            label: _preset == 'custom' && _custom != null ? _rangeText : '기간 고르기',
            icon: Icons.date_range_outlined,
            selected: _preset == 'custom',
            onTap: _busy ? null : _pickRange,
          ),
        ]),
        const SizedBox(height: 6),
        Text('$_rangeText · 최대 $_maxDays일', style: const TextStyle(fontSize: 13, color: Colors.black54)),
        const SizedBox(height: 18),
        const Text('시간대', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800)),
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 10, children: [
          Switch(value: _timeOn, onChanged: _busy ? null : (v) => setState(() => _timeOn = v)),
          Text(_timeOn ? '이 시간대 주문만' : '하루 전체', style: const TextStyle(fontWeight: FontWeight.w600)),
          hour(_startH, [for (var h = 0; h < 24; h++) h], (v) => _startH = v),
          const Text('~'),
          hour(_endH, [for (var h = 1; h <= 24; h++) h], (v) => _endH = v),
        ]),
        const Text(
          '예: 18:00~22:00이면 기간 안 날마다 저녁 6시~10시 주문만. 22:00~02:00처럼 밤을 넘겨도 돼요.',
          style: TextStyle(fontSize: 12.5, color: Colors.black54),
        ),
        const SizedBox(height: 14),
        Text(
          widget.withPos
              ? '패드 주문과 포스 계산서(포스에서 결제·취소된 것)를 같이 받아요. 매출은 포스 계산서 쪽을 보세요. '
                  '한 달치처럼 긴 기간은 포스 연동과 같은 토스 연결을 쓰니 영업이 한가한 시간에 받아 주세요.'
              : '패드 주문을 받아요.',
          style: const TextStyle(fontSize: 13, color: Colors.black54, height: 1.45),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(_error!, style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.w600)),
          ),
      ],
    );
  }
}

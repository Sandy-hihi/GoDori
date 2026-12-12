import 'package:boardpad/services/csv_read_guard.dart';
import 'package:flutter/material.dart';

import 'package:boardpad/services/file_download.dart';
import 'package:boardpad/services/stock_live_service.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/utils/csv_export.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/stock_pad.dart';

/// 239차 관리자 웹 '재고관리'에 붙는 화면 — [신고·유통기한] · [기록](CSV)
const _red = Color(0xFFD64545);

String _when(DateTime? t) => t == null
    ? ''
    : '${t.month}/${t.day} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// 직원 재고 부족 신고(처리 전 먼저) + 보관 중인 유통기한
class StockReportsAndExpiries extends StatefulWidget {
  const StockReportsAndExpiries({super.key});

  @override
  State<StockReportsAndExpiries> createState() => _StockReportsAndExpiriesState();
}

class _StockReportsAndExpiriesState extends State<StockReportsAndExpiries> {
  late final Stream<List<StockReport>> _reports = StockLiveService.watchReports(limit: 50);
  late final Stream<List<Expiry>> _expiries = StockLiveService.watchActiveExpiries();

  // 241차: 공통 카드 모양(admin_page.dart) + 제목 앞 아이콘
  Widget _card(String title, Widget child) => Container(
        padding: const EdgeInsets.all(20),
        decoration: AdminPanel.decoration(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(color: kAdminAccentSoft, borderRadius: BorderRadius.circular(10)),
              child: Icon(title.contains('유통') ? Icons.event_busy_outlined : Icons.report_outlined, size: 19, color: kAdminAccent),
            ),
            const SizedBox(width: 10),
            Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: kAdminAccent)),
          ]),
          const SizedBox(height: 12),
          Expanded(child: child),
        ]),
      );

  Widget _reportsCard() => _card(
        '재고 부족 신고',
        StreamBuilder<List<StockReport>>(
          stream: _reports,
          builder: (context, snap) {
            if (snap.hasError) return Text('읽지 못했어요: ${snap.error}', style: const TextStyle(color: _red));
            final list = [...(snap.data ?? const <StockReport>[])]..sort((a, b) => (a.open == b.open) ? 0 : (a.open ? -1 : 1));
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            if (list.isEmpty) return const Text('아직 신고가 없어요. 매장 패드·재고 앱의 [재고 부족 신고]가 여기에 모여요.', style: TextStyle(color: Colors.black45));
            return ListView.separated(
              itemCount: list.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final r = list[i];
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(r.open ? Icons.report_outlined : Icons.check_circle_outline, color: r.open ? Colors.orange : Colors.black26),
                  title: Text(r.what, style: TextStyle(fontWeight: FontWeight.w600, color: r.open ? Colors.black87 : Colors.black38)),
                  subtitle: Text([_when(r.at), r.by].where((e) => e.isNotEmpty).join(' · ')),
                  trailing: r.open
                      ? TextButton(
                          onPressed: () => StockLiveService.resolveReport(r.id).catchError((Object e) {
                            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('바꾸지 못했어요: $e')));
                          }),
                          child: const Text('처리함'),
                        )
                      : const Text('처리함', style: TextStyle(color: Colors.black38)),
                );
              },
            );
          },
        ),
      );

  Widget _expiryCard() => _card(
        '유통기한 (보관 중)',
        StreamBuilder<List<Expiry>>(
          stream: _expiries,
          builder: (context, snap) => snap.hasError
              ? Text('읽지 못했어요: ${snap.error}', style: const TextStyle(color: _red))
              : ExpiryBoard(list: snap.data ?? const [], loading: !snap.hasData, by: '관리자 웹'),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      if (c.maxWidth < 900) {
        return ListView(children: [
          SizedBox(height: 420, child: _reportsCard()),
          const SizedBox(height: 16),
          SizedBox(height: 520, child: _expiryCard()),
        ]);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(flex: 4, child: _reportsCard()),
        const SizedBox(width: 16),
        Expanded(flex: 5, child: _expiryCard()),
      ]);
    });
  }
}

/// 기록 내려받기 — 입출고(수량 바뀐 것) · 재고 부족 신고 · 유통기한
class StockCsvPanel extends StatefulWidget {
  const StockCsvPanel({super.key});

  @override
  State<StockCsvPanel> createState() => _StockCsvPanelState();
}

class _StockCsvPanelState extends State<StockCsvPanel> {
  String _preset = '30d';
  DateTimeRange? _custom;
  String? _busy;

  (DateTime, DateTime) get _range {
    final now = DateTime.now();
    final tomorrow = kstDayStart(now, addDays: 1);
    return switch (_preset) {
      'today' => (kstDayStart(now), tomorrow),
      '7d' => (kstDayStart(now, addDays: -6), tomorrow),
      'custom' when _custom != null => (
          DateTime.utc(_custom!.start.year, _custom!.start.month, _custom!.start.day).subtract(const Duration(hours: 9)),
          DateTime.utc(_custom!.end.year, _custom!.end.month, _custom!.end.day + 1).subtract(const Duration(hours: 9)),
        ),
      _ => (kstDayStart(now, addDays: -29), tomorrow),
    };
  }

  Future<void> _download(String kind) async {
    if (_busy != null) return;
    final messenger = ScaffoldMessenger.of(context);
    if (!fileDownloadSupported) {
      messenger.showSnackBar(const SnackBar(content: Text('CSV 내려받기는 컴퓨터 브라우저(관리자 웹)에서 할 수 있어요.')));
      return;
    }
    // 363차: 연타·반복 읽기 막기 (CsvReadGuard) — 종류(입출고·부족 신고·유통기한)마다 따로
    final (gFrom, gTo) = _range;
    final gKind = 'stock-$kind';
    final gKey = '${gFrom.millisecondsSinceEpoch}-${gTo.millisecondsSinceEpoch}';
    if (CsvReadGuard.justDownloaded(gKind, gKey)) {
      messenger.showSnackBar(const SnackBar(content: Text('방금 내려받았어요. 같은 파일이 또 받아지지 않게 10초 동안은 다시 안 받아요.')));
      return;
    }
    setState(() => _busy = kind);
    try {
      final (from, to) = (gFrom, gTo);
      final store = StoreScope.isSet ? StoreScope.id : 'store';
      final last = to.subtract(const Duration(milliseconds: 1));
      late final String csv;
      late final int n;
      late final String label;
      switch (kind) {
        case 'logs':
          final list = await CsvReadGuard.load(gKind, gKey, () => StockLiveService.logsRange(from, to), until: to);
          csv = StockLiveService.logsCsv(list);
          n = list.fold(0, (a, l) => a + l.changes.length);
          label = '재고입출고';
        case 'reports':
          final list = await CsvReadGuard.load(gKind, gKey, () => StockLiveService.reportsRange(from, to), until: to);
          csv = StockLiveService.reportsCsv(list);
          n = list.length;
          label = '재고부족신고';
        default:
          final list = await CsvReadGuard.load(gKind, gKey, () => StockLiveService.expiriesRange(from, to), until: to);
          csv = StockLiveService.expiriesCsv(list);
          n = list.length;
          label = '유통기한';
      }
      final ok = await downloadTextFile(csvFileName(label, store, from, last), csv);
      if (ok) CsvReadGuard.markDownloaded(gKind, gKey);
      messenger.showSnackBar(SnackBar(content: Text(!ok ? '내려받지 못했어요.' : n == 0 ? '그 기간에는 기록이 없어요. (빈 파일)' : '$n줄을 내려받았어요.')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e is CsvReadLimit ? e.message : '기록을 읽지 못했어요: $e')));
    }
    if (mounted) setState(() => _busy = null);
  }

  @override
  Widget build(BuildContext context) {
    final (from, to) = _range;
    String day(DateTime t) => csvDateTime(t).substring(0, 10);
    Widget chip(String key, String label) => ChoiceChip(
          label: Text(label),
          selected: _preset == key,
          selectedColor: kAdminAccentSoft,
          onSelected: (_) async {
            if (key != 'custom') return setState(() => _preset = key);
            final now = DateTime.now();
            final picked = await showDateRangePicker(
              context: context,
              firstDate: DateTime(2026, 1, 1),
              lastDate: now,
              initialDateRange: _custom ?? DateTimeRange(start: now.subtract(const Duration(days: 29)), end: now),
              helpText: '기록을 내려받을 기간',
            );
            if (picked != null && mounted) {
              setState(() {
                _custom = picked;
                _preset = 'custom';
              });
            }
          },
        );
    Widget button(String kind, String label, String desc) => Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: const TextStyle(fontWeight: FontWeight.bold)),
                Text(desc, style: const TextStyle(fontSize: 12, color: Colors.black54)),
              ]),
            ),
            FilledButton.icon(
              onPressed: _busy != null ? null : () => _download(kind),
              style: FilledButton.styleFrom(backgroundColor: kAdminAccent, minimumSize: const Size(150, 44)),
              icon: _busy == kind
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.download_rounded),
              label: const Text('CSV'),
            ),
          ]),
        );
    return ListView(children: [
      AdminPanel(
        icon: Icons.download_rounded,
        title: '기록 내려받기 (CSV)',
        subtitle: '엑셀·구글 시트에서 열 수 있어요.',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            chip('today', '오늘'),
            chip('7d', '최근 7일'),
            chip('30d', '최근 30일'),
            chip('custom', _preset == 'custom' && _custom != null ? '${day(from)} ~ ${day(to.subtract(const Duration(milliseconds: 1)))}' : '기간 고르기'),
          ]),
          const SizedBox(height: 4),
          Text('${day(from)} ~ ${day(to.subtract(const Duration(milliseconds: 1)))}', style: const TextStyle(color: Colors.black54)),
          const Divider(height: 24),
          button('logs', '입출고 기록', '시각·품목·입고/출고·조정 사유·조정 개수·조정 전/후 재고·어디서·한 사람'),
          button('reports', '재고 부족 신고', '시각·품목·내용·한 사람·처리 여부'),
          button('expiries', '유통기한', '등록 시각·품목·개수·유통기한·다 씀/버림'),
        ]),
      ),
    ]);
  }
}

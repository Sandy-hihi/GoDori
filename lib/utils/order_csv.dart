/// 362차: 관리자 웹 '주문 기록' → CSV 내려받기 — 기간 안의 패드 주문·포스 계산서를 열을 골라 CSV로.
/// 네 가지 모양: ①패드 주문 한 줄 ②패드 메뉴 한 줄 ③포스 계산서 한 줄 ④포스 메뉴 한 줄(③④는 토스 연동 매장만).
/// 메뉴 한 줄 모양은 엑셀 피벗으로 메뉴별 판매량을 내기 좋음. 창: lib/widgets/order_csv_dialog.dart → csv_export_dialog.dart
/// 시각은 모두 한국 시간. 서버를 안 씀 — 창이 받아 온 목록으로 만들기만.
library;

import 'package:boardpad/services/toss_pos_service.dart';
import 'package:boardpad/utils/csv_layout.dart';

const _weekdays = ['월', '화', '수', '목', '금', '토', '일'];

DateTime _k(DateTime t) => t.toUtc().add(const Duration(hours: 9));
String _two(int n) => n.toString().padLeft(2, '0');
String orderCsvDate(DateTime t) {
  final k = _k(t);
  return '${k.year}-${_two(k.month)}-${_two(k.day)}';
}

String orderCsvWeekday(DateTime t) => _weekdays[_k(t).weekday - 1];
String orderCsvTime(DateTime t) {
  final k = _k(t);
  return '${_two(k.hour)}:${_two(k.minute)}';
}

/// 한국 시각이 [startMin, endMin) 안인지 (분 단위, 0~1440). start > end 면 밤을 넘는 시간대(예: 22:00~02:00)
bool orderCsvInTime(DateTime t, int startMin, int endMin) {
  final k = _k(t);
  final m = k.hour * 60 + k.minute;
  if (startMin == endMin) return true;
  return startMin < endMin ? (m >= startMin && m < endMin) : (m >= startMin || m < endMin);
}

String _s(Object? v) => v == null ? '' : v.toString().trim();
int _int(Object? v) => v is num ? v.toInt() : int.tryParse(_s(v).replaceAll(RegExp(r'[^0-9-]'), '')) ?? 0;
Map<String, dynamic> _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

/// 패드 주문 한 건 (주문 문서 + 시각)
class OrderCsvPad {
  final DateTime at;
  final String id;
  final Map<String, dynamic> d;
  const OrderCsvPad(this.at, this.id, this.d);
}

class _PadItem {
  final OrderCsvPad o;
  final String name;
  final String category;
  final String options;
  final int qty;
  final int unit; // 메뉴 1개 값(옵션 포함), 모르면 0
  const _PadItem(this.o, this.name, this.category, this.options, this.qty, this.unit);
}

/// 주문 문서의 메뉴 줄 — lines(주문 만들 때 서버가 저장)가 있으면 그걸, 없으면(예전 주문) items 글('이름 (옵션) x 2')을 나눠서
List<_PadItem> _padItems(OrderCsvPad o) {
  final lines = o.d['lines'];
  if (lines is List && lines.isNotEmpty) {
    return [
      for (final raw in lines)
        if (raw is Map)
          () {
            final l = _map(raw);
            final opts = [for (final x in (l['options'] is List ? l['options'] as List : const [])) _map(x)];
            final unit = _int(l['basePrice']) + opts.fold<int>(0, (n, x) => n + _int(x['price']));
            return _PadItem(o, _s(l['name']), _s(l['category']), opts.map((x) => _s(x['name'])).where((x) => x.isNotEmpty).join(', '),
                _int(l['quantity']) == 0 ? 1 : _int(l['quantity']), unit);
          }(),
    ];
  }
  final items = o.d['items'];
  return [
    if (items is List)
      for (final raw in items)
        () {
          final t = _s(raw);
          final m = RegExp(r'^(.*?)\s*x\s*(\d+)$').firstMatch(t);
          final name = m == null ? t : m.group(1)!.trim();
          final qty = m == null ? 1 : int.parse(m.group(2)!);
          final om = RegExp(r'^(.*?)\s*\((.*)\)$').firstMatch(name);
          return _PadItem(o, om == null ? name : om.group(1)!.trim(), '', om == null ? '' : om.group(2)!.trim(), qty, 0);
        }(),
  ];
}

String _tossLabel(Map<String, dynamic> d) => switch (_s(_map(d['tossPos'])['state'])) {
      'sent' => '포스 보냄',
      'queued' || 'claimed' => '포스 대기',
      'failed' => '포스 실패',
      'dismissed' => '포스 안 보냄',
      _ => '',
    };

String _posOrderId(Map<String, dynamic> d) => _s(_map(d['tossPos'])['posOrderId']);

class _PosItem {
  final TossPosOrder o;
  final TossPosLine l;
  const _PosItem(this.o, this.l);
}

/// CSV 모양들. [roomLabel] 주문 문서 room('#3') → 방 이름, [statusLabel] 주문 문서 → '서빙 끝' 등.
/// [pos]가 null이면(토스 연동 안 함·꺼 둠) 포스 모양은 없음
List<CsvLayout> orderCsvLayouts({
  required List<OrderCsvPad> pad,
  required List<TossPosOrder>? pos,
  required String Function(Object? room) roomLabel,
  required String Function(Map<String, dynamic> d) statusLabel,
}) {
  // 포스 주문 ID → 패드 주문이 보낸 테이블 이름·계산서 번호
  final tableOf = <String, String>{};
  for (final o in pad) {
    final id = _posOrderId(o.d);
    final t = _s(_map(o.d['tossPos'])['tableTitle']);
    if (id.isNotEmpty && t.isNotEmpty) tableOf[id] = t;
  }
  final billNo = {for (final b in pos ?? const <TossPosOrder>[]) b.id: b.number};
  final padItems = [for (final o in pad) ..._padItems(o)];
  final posItems = [for (final b in pos ?? const <TossPosOrder>[]) for (final l in b.lines) _PosItem(b, l)];
  String bill(String id) => id.isEmpty ? '' : (billNo[id] ?? '');
  String posState(TossPosOrder b) => b.cancelled ? '포스에서 취소' : '결제 완료';
  final epoch = DateTime.fromMillisecondsSinceEpoch(0);

  return [
    CsvTable<OrderCsvPad>(
      id: 'orderLog.pad',
      label: '패드 주문 한 줄',
      description: '패드 주문 하나가 한 줄이에요. 메뉴는 한 칸에 모아 적어요.',
      rows: pad,
      tableGroups: [
        CsvGroup<OrderCsvPad>('when', '주문 시각', [
          CsvColumn<OrderCsvPad>('date', '날짜', (o) => orderCsvDate(o.at)),
          CsvColumn<OrderCsvPad>('weekday', '요일', (o) => orderCsvWeekday(o.at)),
          CsvColumn<OrderCsvPad>('time', '시각', (o) => orderCsvTime(o.at)),
        ]),
        CsvGroup<OrderCsvPad>('order', '주문', [
          CsvColumn<OrderCsvPad>('room', '방', (o) => roomLabel(o.d['room'])),
          CsvColumn<OrderCsvPad>('items', '메뉴', (o) => [for (final x in (o.d['items'] is List ? o.d['items'] as List : const [])) _s(x)].join(' / ')),
          CsvColumn<OrderCsvPad>('qty', '메뉴 수', (o) => _padItems(o).fold<int>(0, (n, i) => n + i.qty)),
          CsvColumn<OrderCsvPad>('notes', '요청', (o) => _s(o.d['notes']) == '추가사항 없음' ? '' : _s(o.d['notes'])),
          CsvColumn<OrderCsvPad>('price', '금액', (o) => _int(o.d['price'])),
        ]),
        CsvGroup<OrderCsvPad>('state', '상태', [
          CsvColumn<OrderCsvPad>('status', '주문 상태', (o) => statusLabel(o.d)),
          CsvColumn<OrderCsvPad>('toss', '포스', (o) => _tossLabel(o.d), defaultOn: pos != null),
          CsvColumn<OrderCsvPad>('bill', '포스 계산서 번호', (o) => bill(_posOrderId(o.d)), defaultOn: pos != null),
          CsvColumn<OrderCsvPad>('hidden', '패드에서 지움', (o) => o.d['padHiddenAt'] != null ? 'O' : '', defaultOn: false),
          CsvColumn<OrderCsvPad>('id', '주문 ID', (o) => o.id, defaultOn: false),
        ], hint: '포스 계산서 번호는 그 기간에 결제된 계산서만 맞춰요.'),
      ],
    ),
    CsvTable<_PadItem>(
      id: 'orderLog.padItem',
      label: '패드 메뉴 한 줄',
      description: '패드 주문의 메뉴 하나가 한 줄이에요. 엑셀 피벗으로 메뉴별 판매 수량·금액을 내기 좋아요.',
      rows: padItems,
      tableGroups: [
        CsvGroup<_PadItem>('when', '주문 시각', [
          CsvColumn<_PadItem>('date', '날짜', (i) => orderCsvDate(i.o.at)),
          CsvColumn<_PadItem>('weekday', '요일', (i) => orderCsvWeekday(i.o.at)),
          CsvColumn<_PadItem>('time', '시각', (i) => orderCsvTime(i.o.at)),
        ]),
        CsvGroup<_PadItem>('item', '메뉴', [
          CsvColumn<_PadItem>('room', '방', (i) => roomLabel(i.o.d['room'])),
          CsvColumn<_PadItem>('category', '카테고리', (i) => i.category),
          CsvColumn<_PadItem>('name', '메뉴', (i) => i.name),
          CsvColumn<_PadItem>('options', '옵션', (i) => i.options),
          CsvColumn<_PadItem>('qty', '수량', (i) => i.qty),
          CsvColumn<_PadItem>('unit', '단가', (i) => i.unit == 0 ? '' : i.unit, defaultOn: false),
          CsvColumn<_PadItem>('amount', '금액', (i) => i.unit == 0 ? '' : i.unit * i.qty),
        ], hint: '아주 예전 주문은 카테고리·금액이 비어 있을 수 있어요.'),
        CsvGroup<_PadItem>('state', '상태', [
          CsvColumn<_PadItem>('status', '주문 상태', (i) => statusLabel(i.o.d)),
          CsvColumn<_PadItem>('id', '주문 ID', (i) => i.o.id, defaultOn: false),
        ]),
      ],
    ),
    if (pos != null) ...[
      CsvTable<TossPosOrder>(
        id: 'orderLog.pos',
        label: '포스 계산서 한 줄',
        description: '포스에서 결제·취소된 계산서 하나가 한 줄이에요(직원이 포스에서 넣은 메뉴 포함). 매출은 이 표의 합계로 보세요.',
        rows: [...pos]..sort((a, b) => (a.at ?? epoch).compareTo(b.at ?? epoch)),
        tableGroups: [
          CsvGroup<TossPosOrder>('when', '결제(취소) 시각', [
            CsvColumn<TossPosOrder>('date', '날짜', (b) => b.at == null ? '' : orderCsvDate(b.at!)),
            CsvColumn<TossPosOrder>('weekday', '요일', (b) => b.at == null ? '' : orderCsvWeekday(b.at!)),
            CsvColumn<TossPosOrder>('time', '시각', (b) => b.at == null ? '' : orderCsvTime(b.at!)),
          ]),
          CsvGroup<TossPosOrder>('bill', '계산서', [
            CsvColumn<TossPosOrder>('table', '테이블', (b) => tableOf[b.id] ?? ''),
            CsvColumn<TossPosOrder>('number', '계산서 번호', (b) => b.number),
            CsvColumn<TossPosOrder>('items', '메뉴', (b) => [
                  for (final l in b.lines) '${l.name}${l.options.isEmpty ? '' : ' (${l.options.join(', ')})'} x ${l.qty}',
                ].join(' / ')),
            CsvColumn<TossPosOrder>('withPad', '패드 주문 포함', (b) => (b.godori || tableOf.containsKey(b.id)) ? 'O' : ''),
          ], hint: '테이블 이름은 패드 주문이 들어간 계산서만 알 수 있어요(토스가 테이블 정보를 주지 않음).'),
          CsvGroup<TossPosOrder>('money', '금액', [
            CsvColumn<TossPosOrder>('discount', '할인', (b) => b.discount),
            CsvColumn<TossPosOrder>('total', '합계', (b) => b.total),
          ]),
          CsvGroup<TossPosOrder>('state', '상태', [
            CsvColumn<TossPosOrder>('state', '상태', posState),
            CsvColumn<TossPosOrder>('id', '포스 주문 ID', (b) => b.id, defaultOn: false),
          ]),
        ],
      ),
      CsvTable<_PosItem>(
        id: 'orderLog.posItem',
        label: '포스 메뉴 한 줄',
        description: '포스 계산서의 메뉴 하나가 한 줄이에요. 금액은 할인 전(단가+옵션)×수량이에요 — 할인은 계산서 표에 있어요.',
        rows: posItems..sort((a, b) => (a.o.at ?? epoch).compareTo(b.o.at ?? epoch)),
        tableGroups: [
          CsvGroup<_PosItem>('when', '결제(취소) 시각', [
            CsvColumn<_PosItem>('date', '날짜', (i) => i.o.at == null ? '' : orderCsvDate(i.o.at!)),
            CsvColumn<_PosItem>('weekday', '요일', (i) => i.o.at == null ? '' : orderCsvWeekday(i.o.at!)),
            CsvColumn<_PosItem>('time', '시각', (i) => i.o.at == null ? '' : orderCsvTime(i.o.at!)),
          ]),
          CsvGroup<_PosItem>('item', '메뉴', [
            CsvColumn<_PosItem>('table', '테이블', (i) => tableOf[i.o.id] ?? ''),
            CsvColumn<_PosItem>('number', '계산서 번호', (i) => i.o.number),
            CsvColumn<_PosItem>('name', '메뉴', (i) => i.l.name),
            CsvColumn<_PosItem>('options', '옵션', (i) => i.l.options.join(', ')),
            CsvColumn<_PosItem>('qty', '수량', (i) => i.l.qty),
            CsvColumn<_PosItem>('amount', '금액(할인 전)', (i) => i.l.amount),
          ]),
          CsvGroup<_PosItem>('state', '상태', [
            CsvColumn<_PosItem>('state', '계산서 상태', (i) => posState(i.o)),
            CsvColumn<_PosItem>('id', '포스 주문 ID', (i) => i.o.id, defaultOn: false),
          ]),
        ],
      ),
    ],
  ];
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:boardpad/services/stay_service.dart';
import 'package:boardpad/services/store_features.dart';
import 'package:boardpad/services/toss_pos_service.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/admin_sidebar.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';

/// 377차: 관리자 웹 '이용 요금' — 방 입실·퇴실 때 시간 요금을 자동 계산하는 설정 (settings/timePricing)
///  - 요금제: 시간(최소 청구 시간 · 시간당 · N분당 · 무제한 자동 전환) / 정액(ALL DAY PASS·보드트레인·직원 등)
///  - 손님 구분: 입실할 때 사람마다 고름. 요일·시간대 조건이 맞으면 다른 요금제(예: 청소년 — 평일엔 청소년 전용 요금제)
///  - 포스 상품 연결(토스 POS 연동 매장): 시간 상품(0·1·2·3시간…)·분 옵션(00분·10분…)·정액 상품·인원 상품 —
///    퇴실하면 직원이 넣던 모양 그대로 그 방 포스 테이블에 넣음. 포스는 포스 상품 값으로 계산하므로 [포스 가격 불러오기]로 맞춤
///  - 미리보기: 저장 전 설정으로 서버가 계산(/api/stay/preview — 실제 퇴실과 같은 계산)
///  계산은 서버 functions/src/time-pricing.js 한 곳. 읽기: 화면을 열 때 설정 1 + (연동 매장) 포스 상품 목록(토스 호출)
class AdminTimePricingScreen extends StatefulWidget {
  const AdminTimePricingScreen({super.key});

  @override
  State<AdminTimePricingScreen> createState() => _AdminTimePricingScreenState();
}

class _Plan {
  String id;
  String name;
  String kind; // time | flat
  int minMinutes = 60;
  int unitMin = 10; // 378차: 추가 요금 단위(분) — 요금제마다
  int hourPrice = 0;
  int unitPrice = 0;
  int price = 0;
  String? capPlanId;
  bool capByPrice = true;
  int? capAfterMin;
  Map<int, String> hours = {};
  String? optionId;
  Map<int, String> choices = {};
  bool total = false; // 381차: 포스 선택지가 총 시간(1시간·1시간 30분…)인 상품 하나 — choices 키가 총 분
  String? itemId;
  _Plan(this.id, this.name, this.kind);

  Map<String, dynamic> toJson() => kind == 'flat'
      ? {'id': id, 'name': name, 'kind': 'flat', 'price': price, 'pos': {'itemId': itemId}}
      : {
          'id': id,
          'name': name,
          'kind': 'time',
          'minMinutes': minMinutes,
          'unitMin': unitMin,
          'hourPrice': hourPrice,
          'unitPrice': unitPrice,
          'cap': {'planId': capPlanId, 'byPrice': capByPrice, 'afterMin': capByPrice ? null : capAfterMin},
          'pos': {
            'hours': {for (final e in hours.entries) '${e.key}': e.value},
            'optionId': optionId,
            'choices': {for (final e in choices.entries) '${e.key}': e.value},
            'total': total,
          },
        };

  static int _i(Object? v, int d) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? d;

  /// [storeUnit]: 377차 설정(매장 공통 단위)을 읽을 때 요금제에 단위가 없으면 이 값
  factory _Plan.fromJson(Map m, [int storeUnit = 10]) {
    final p = _Plan('${m['id']}', '${m['name'] ?? ''}', m['kind'] == 'flat' ? 'flat' : 'time');
    final pos = m['pos'] is Map ? m['pos'] as Map : const {};
    if (p.kind == 'flat') {
      p.price = _i(m['price'], 0);
      p.itemId = pos['itemId'] as String?;
      return p;
    }
    p.minMinutes = _i(m['minMinutes'], 60);
    final u = _i(m['unitMin'], storeUnit);
    p.unitMin = u > 0 && u <= 60 && 60 % u == 0 ? u : 10;
    p.hourPrice = _i(m['hourPrice'], 0);
    p.unitPrice = _i(m['unitPrice'], 0);
    final cap = m['cap'] is Map ? m['cap'] as Map : const {};
    p.capPlanId = cap['planId'] as String?;
    p.capByPrice = cap['byPrice'] != false;
    p.capAfterMin = cap['afterMin'] is num ? (cap['afterMin'] as num).toInt() : null;
    if (pos['hours'] is Map) {
      for (final e in (pos['hours'] as Map).entries) {
        final h = int.tryParse('${e.key}');
        if (h != null && e.value != null) p.hours[h] = '${e.value}';
      }
    }
    p.optionId = pos['optionId'] as String?;
    p.total = pos['total'] == true;
    if (pos['choices'] is Map) {
      for (final e in (pos['choices'] as Map).entries) {
        final mi = int.tryParse('${e.key}');
        if (mi != null && e.value != null) p.choices[mi] = '${e.value}';
      }
    }
    return p;
  }
}

class _Rule {
  Set<int> days;
  String from;
  String to;
  String plan;
  _Rule(this.days, this.from, this.to, this.plan);
  Map<String, dynamic> toJson() => {'days': days.toList()..sort(), 'from': from, 'to': to, 'plan': plan};
}

class _Guest {
  String id;
  String name;
  String plan;
  List<_Rule> rules;
  String? posFirst; // 380차: 입실 상품(0원 '인원'·'청소년' 등) — 없으면 매장 공통 인원 상품
  String? posExtra; // 늦게 온 사람 상품 — 없으면 posFirst → 매장 공통 추가 인원
  Set<int> showDays = {}; // 390차: 고를 수 있는 요일(비면 매일)
  String showFrom = '';
  String showTo = '';
  _Guest(this.id, this.name, this.plan, this.rules);
  bool get hasShow => showDays.isNotEmpty || showFrom.isNotEmpty || showTo.isNotEmpty;
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'plan': plan,
        'rules': [for (final r in rules) r.toJson()],
        'pos': {'first': posFirst, 'extra': posExtra},
        'show': hasShow ? {'days': showDays.toList()..sort(), 'from': showFrom, 'to': showTo} : null,
      };
}

class _AdminTimePricingScreenState extends State<AdminTimePricingScreen> {
  static const _days = ['월', '화', '수', '목', '금', '토', '일'];
  bool _loading = true;
  String? _error;
  bool _saving = false;
  bool _dirty = false;
  int _unitMin = 10;
  int _graceMin = 0;
  List<_Plan> _plans = [];
  List<_Guest> _guests = [];
  String? _countFirst;
  String? _countExtra;
  bool _sendOnCheckin = true; // 380차: 입실할 때 바로 포스에 넣기
  // 포스
  bool get _tossOn => StoreFeaturesService.last?.tossPos == true;
  List<TossCatalogItem>? _catalog;
  String? _catalogError;
  // 미리보기
  final Map<String, int> _pvPeople = {};
  int _pvMinutes = 90;
  int _pvDay = DateTime.now().toUtc().add(const Duration(hours: 9)).weekday;
  int _pvHour = 14;
  StayQuote? _pv;
  bool _pvBusy = false;
  String? _pvError;
  int _seq = 0;

  String _newId(String p) => '$p${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}${++_seq}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final m = await StayService.loadPricing();
      if (m != null) {
        _unitMin = m['unitMin'] is num ? (m['unitMin'] as num).toInt() : 10;
        _graceMin = m['graceMin'] is num ? (m['graceMin'] as num).toInt() : 0;
        _plans = [for (final p in (m['plans'] as List? ?? const [])) if (p is Map && p['id'] != null) _Plan.fromJson(p, _unitMin)];
        _guests = [
          for (final g in (m['guests'] as List? ?? const []))
            if (g is Map && g['id'] != null)
              _Guest('${g['id']}', '${g['name'] ?? ''}', '${g['plan'] ?? ''}', [
                for (final r in (g['rules'] as List? ?? const []))
                  if (r is Map)
                    _Rule({for (final d in (r['days'] as List? ?? const [])) if (d is num) d.toInt()}, '${r['from'] ?? ''}', '${r['to'] ?? ''}',
                        '${r['plan'] ?? ''}'),
              ])
                ..posFirst = (g['pos'] is Map ? (g['pos'] as Map)['first'] : null) as String?
                ..posExtra = (g['pos'] is Map ? (g['pos'] as Map)['extra'] : null) as String?
                ..showDays = {if (g['show'] is Map) for (final d in ((g['show'] as Map)['days'] as List? ?? const [])) if (d is num) d.toInt()}
                ..showFrom = g['show'] is Map ? '${(g['show'] as Map)['from'] ?? ''}' : ''
                ..showTo = g['show'] is Map ? '${(g['show'] as Map)['to'] ?? ''}' : '',
        ];
        final cp = m['countPos'] is Map ? m['countPos'] as Map : const {};
        _countFirst = cp['first'] as String?;
        _countExtra = cp['extra'] as String?;
        _sendOnCheckin = m['sendOnCheckin'] != false;
      }
      if (_plans.isEmpty) {
        final p = _Plan(_newId('p'), '일반', 'time');
        _plans = [p];
        _guests = [_Guest(_newId('g'), '일반', p.id, [])];
      }
      if (mounted) setState(() => _loading = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '설정을 불러오지 못했어요: $e';
        });
      }
    }
    if (_tossOn) _loadCatalog();
  }

  Future<void> _loadCatalog() async {
    try {
      final c = await TossPosService.catalog();
      if (mounted) setState(() => _catalog = c);
    } catch (e) {
      if (mounted) setState(() => _catalogError = '포스 상품 목록을 못 읽었어요: $e');
    }
  }

  void _touch([VoidCallback? f]) => setState(() {
        f?.call();
        _dirty = true;
      });

  Map<String, dynamic> _json() => {
        'unitMin': _unitMin,
        'graceMin': _graceMin,
        'plans': [for (final p in _plans) p.toJson()],
        'guests': [for (final g in _guests) g.toJson()],
        'countPos': {'first': _countFirst, 'extra': _countExtra},
        'sendOnCheckin': _sendOnCheckin,
      };

  String? _validate() {
    if (_plans.isEmpty) return '요금제를 하나 이상 만들어 주세요.';
    if (_guests.isEmpty) return '손님 구분을 하나 이상 만들어 주세요.';
    final ids = {for (final p in _plans) p.id};
    for (final p in _plans) {
      if (p.name.trim().isEmpty) return '이름 없는 요금제가 있어요.';
      if (p.kind == 'time' && _graceMin >= p.unitMin) {
        return "'${p.name}'의 추가 요금 단위(${p.unitMin}분)가 유예($_graceMin분)보다 짧거나 같아요. 유예를 줄이거나 단위를 늘려 주세요.";
      }
      if (p.kind == 'time' && p.minMinutes % p.unitMin != 0) {
        return "'${p.name}'의 기본 시간(${p.minMinutes}분)이 추가 요금 단위(${p.unitMin}분)로 나눠떨어지지 않아요.";
      }
      if (p.kind == 'time' && p.capPlanId != null) {
        final cap = _plans.where((x) => x.id == p.capPlanId).firstOrNull;
        if (cap == null || cap.kind != 'flat' || cap.price <= 0) {
          return "'${p.name}'의 무제한 전환 요금제는 가격이 있는 정액 요금제여야 해요.";
        }
      }
    }
    for (final g in _guests) {
      if (g.name.trim().isEmpty) return '이름 없는 손님 구분이 있어요.';
      if (!ids.contains(g.plan)) return "'${g.name}'의 기본 요금제를 골라 주세요.";
      for (final r in g.rules) {
        if (!ids.contains(r.plan)) return "'${g.name}' 조건의 요금제를 골라 주세요.";
        final re = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');
        if ((r.from.isNotEmpty && !re.hasMatch(r.from)) || (r.to.isNotEmpty && !re.hasMatch(r.to))) {
          return "'${g.name}' 조건의 시간은 18:00처럼 넣어 주세요.";
        }
        if (r.from.isNotEmpty && r.from == r.to) return "'${g.name}' 조건의 시작·끝 시각이 같아요.";
      }
      // 390차: 고를 수 있는 때 시간 형식
      {
        final re = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');
        if ((g.showFrom.isNotEmpty && !re.hasMatch(g.showFrom)) || (g.showTo.isNotEmpty && !re.hasMatch(g.showTo))) {
          return "'${g.name}'의 고를 수 있는 시간은 18:00처럼 넣어 주세요.";
        }
        if (g.showFrom.isNotEmpty && g.showFrom == g.showTo) return "'${g.name}'의 고를 수 있는 시작·끝 시각이 같아요.";
      }
    }
    return null;
  }

  Future<void> _save() async {
    final err = _validate();
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    setState(() => _saving = true);
    try {
      await StayService.savePricing(_json());
      StayService.forgetGuests();
      if (!mounted) return;
      setState(() => _dirty = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('이용 요금 설정을 저장했어요.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('저장하지 못했어요: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<bool> _confirmLeave() async {
    if (!_dirty) return true;
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => ToolDialogShell(
        icon: Icons.save_outlined,
        title: '저장하지 않은 변경이 있어요',
        subtitle: '이대로 나가면 바꾼 이용 요금 설정이 사라져요.',
        children: const [],
        actions: [
          ToolDialogButton(label: '머물기', onPressed: () => Navigator.pop(ctx, false)),
          ToolDialogButton(label: '저장 안 하고 나가기', onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    return r == true;
  }

  // ───────────────────────── 포스 상품 ─────────────────────────
  TossCatalogItem? _item(String? id) => id == null || _catalog == null ? null : _catalog!.where((i) => i.id == id).firstOrNull;

  String _itemLabel(String? id) {
    if (id == null) return '연결 안 함';
    final it = _item(id);
    if (it == null) return _catalog == null ? '포스 상품 $id' : '포스에 없는 상품($id)';
    return '${it.title} · ${stayWon(it.price ?? 0)}';
  }

  Future<String?> _pickItem(String title) async {
    final list = _catalog;
    if (list == null) return null;
    var q = '';
    return showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final shown = list
              .where((i) => q.isEmpty || i.title.toLowerCase().contains(q.toLowerCase()) || i.category.toLowerCase().contains(q.toLowerCase()))
              .take(80)
              .toList();
          return ToolDialogShell(
            icon: Icons.point_of_sale_rounded,
            title: title,
            width: 560,
            fixedHeight: 560,
            scrollBody: false,
            children: [
              TextField(
                autofocus: true,
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: '포스 상품 이름·카테고리', isDense: true),
                onChanged: (v) => setD(() => q = v.trim()),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListView(
                  children: [
                    for (final i in shown)
                      ListTile(
                        dense: true,
                        title: Text(i.title),
                        subtitle: Text('${i.category} · ${stayWon(i.price ?? 0)}${i.options.isEmpty ? '' : ' · 옵션 ${i.options.length}'}'),
                        onTap: () => Navigator.pop(ctx, i.id),
                      ),
                  ],
                ),
              ),
            ],
            actions: [
              ToolDialogButton(label: '연결 끊기', onPressed: () => Navigator.pop(ctx, '')),
              ToolDialogButton(label: '닫기', onPressed: () => Navigator.pop(ctx)),
            ],
          );
        },
      ),
    );
  }

  static int? _num(String s, RegExp re) {
    final m = re.firstMatch(s);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  /// 381차: '1시간 30분' → 90, '2시간' → 120, '30분' → 30 (못 읽으면 null)
  static int? _totalMin(String title) {
    final hm = RegExp(r'(\d+)\s*시간(?:\s*(\d+)\s*분)?').firstMatch(title);
    if (hm != null) return int.parse(hm.group(1)!) * 60 + (hm.group(2) == null ? 0 : int.parse(hm.group(2)!));
    final mm = RegExp(r'(\d+)\s*분').firstMatch(title);
    return mm == null ? null : int.parse(mm.group(1)!);
  }

  /// 381차: 총 시간 선택지 상품의 [분] 값 (상품 값 + 그 선택지 값)
  int? _totalPrice(_Plan p, int minutes) {
    final it = _item(p.hours[1]);
    final opt = it?.options.where((o) => o.id == p.optionId).firstOrNull;
    final c = opt?.choices.where((c) => c.id == p.choices[minutes]).firstOrNull;
    return it == null || c == null ? null : (it.price ?? 0) + c.price;
  }

  /// '1시간 상품'을 고르면 이름이 같은 꼴(0시간(이벤트)·2시간(이벤트)…)을 찾아 시간 상품·분 옵션을 한 번에 연결
  Future<void> _pickHourItems(_Plan p) async {
    final id = await _pickItem("'${p.name}' — 1시간 상품을 골라 주세요");
    if (id == null || !mounted) return;
    if (id.isEmpty) {
      _touch(() {
        p.hours = {};
        p.optionId = null;
        p.choices = {};
      });
      return;
    }
    final base = _item(id)!;
    // 381차: 선택지 이름이 '1시간'·'1시간 30분'·'2시간'처럼 총 시간이면 이 상품 하나로 (시간별 상품 따로 없음)
    final totalOpt = base.options.where((o) => o.choices.where((c) => _totalMin(c.title) != null && c.title.contains('시간')).length >= 2).firstOrNull;
    if (totalOpt != null) {
      final tc = <int, String>{};
      for (final c in totalOpt.choices) {
        final t = _totalMin(c.title);
        if (t != null && !tc.containsKey(t)) tc[t] = c.id;
      }
      _touch(() {
        p.total = true;
        p.hours = {1: id};
        p.optionId = totalOpt.id;
        p.choices = tc;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text("'${base.title}' 상품의 시간 선택지 ${tc.length}개(${(tc.keys.toList()..sort()).map(stayDuration).join(', ')})를 연결했어요. [포스 가격 불러오기]로 요금도 맞춰 주세요.")));
      return;
    }
    final hourRe = RegExp(r'(\d+)\s*시간');
    final baseH = _num(base.title, hourRe) ?? 1;
    final hours = <int, String>{baseH: id};
    final m = hourRe.firstMatch(base.title);
    if (m != null) {
      for (final it in _catalog!) {
        final h = _num(it.title, hourRe);
        if (h == null || h > 24 || hours.containsKey(h)) continue;
        // 숫자만 다르고 나머지 이름이 같은 상품(예: '2시간(이벤트)')
        if (it.title.replaceFirst(hourRe, '#') == base.title.replaceFirst(hourRe, '#')) hours[h] = it.id;
      }
    }
    // 분 옵션: 선택지 이름에 '분'이 든 옵션
    final minRe = RegExp(r'(\d+)\s*분');
    final opt = base.options.where((o) => o.choices.any((c) => minRe.hasMatch(c.title))).firstOrNull;
    final choices = <int, String>{};
    if (opt != null) {
      for (final c in opt.choices) {
        final mi = _num(c.title, minRe);
        if (mi != null && mi < 60) choices[mi] = c.id;
      }
    }
    _touch(() {
      p.total = false;
      p.hours = hours;
      p.optionId = opt?.id;
      p.choices = choices;
    });
    final got = (hours.keys.toList()..sort()).map((h) => '$h시간').join(', ');
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('시간 상품 $got${opt == null ? ' (분 옵션 없음)' : ' · 분 옵션 ${choices.length}개'}을 연결했어요. [포스 가격 불러오기]로 요금도 맞춰 주세요.')));
  }

  /// 포스 상품 값으로 요금을 맞춤 (포스는 포스 값으로 계산 — 화면 금액과 결제 금액이 같아지게)
  void _pullPrices(_Plan p) {
    if (p.kind == 'flat') {
      final it = _item(p.itemId);
      if (it == null) return;
      _touch(() => p.price = it.price ?? 0);
      return;
    }
    if (p.total) {
      final h1 = _totalPrice(p, 60);
      final hu = _totalPrice(p, 60 + p.unitMin);
      if (h1 == null) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("포스 상품에 '1시간' 선택지가 있어야 요금을 불러올 수 있어요.")));
        return;
      }
      _touch(() {
        p.hourPrice = h1;
        if (hu != null) p.unitPrice = hu - h1;
      });
      return;
    }
    final one = _item(p.hours[1]);
    final zero = _item(p.hours[0]);
    if (one == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('1시간 상품이 연결돼 있어야 시간당 요금을 불러올 수 있어요.')));
      return;
    }
    final opt = one.options.where((o) => o.id == p.optionId).firstOrNull;
    final unitChoice = opt?.choices.where((c) => c.id == p.choices[p.unitMin]).firstOrNull;
    _touch(() {
      p.hourPrice = (one.price ?? 0) - (zero?.price ?? 0);
      if (unitChoice != null) p.unitPrice = unitChoice.price;
    });
  }

  /// 연결한 포스 값과 설정 요금이 다른지
  String? _priceWarn(_Plan p) {
    if (_catalog == null) return null;
    if (p.kind == 'flat') {
      final it = _item(p.itemId);
      return it != null && (it.price ?? 0) != p.price ? '포스 가격(${stayWon(it.price ?? 0)})과 달라요' : null;
    }
    if (p.total) {
      final h1 = _totalPrice(p, 60);
      final hu = _totalPrice(p, 60 + p.unitMin);
      final parts = [
        if (h1 != null && h1 != p.hourPrice) '1시간 포스 ${stayWon(h1)}',
        if (h1 != null && hu != null && hu - h1 != p.unitPrice) '${p.unitMin}분 포스 ${stayWon(hu - h1)}',
        if (h1 != null && hu == null) '포스 선택지에 ${stayDuration(60 + p.unitMin)}이 없어요(추가 요금 단위 ${p.unitMin}분을 선택지에 맞춰 주세요)',
      ];
      return parts.isEmpty ? null : '포스 가격과 달라요: ${parts.join(' · ')}';
    }
    final one = _item(p.hours[1]);
    if (one == null) return null;
    final zero = _item(p.hours[0]);
    final hp = (one.price ?? 0) - (zero?.price ?? 0);
    final opt = one.options.where((o) => o.id == p.optionId).firstOrNull;
    final uc = opt?.choices.where((c) => c.id == p.choices[p.unitMin]).firstOrNull;
    final parts = [
      if (hp != p.hourPrice) '시간당 포스 ${stayWon(hp)}',
      if (uc != null && uc.price != p.unitPrice) '${p.unitMin}분 포스 ${stayWon(uc.price)}',
    ];
    return parts.isEmpty ? null : '포스 가격과 달라요: ${parts.join(' · ')}';
  }

  // ───────────────────────── 미리보기 ─────────────────────────
  Future<void> _preview() async {
    final people = {for (final e in _pvPeople.entries) if (e.value > 0) e.key: e.value};
    if (people.isEmpty) {
      setState(() => _pvError = '손님을 한 명 이상 넣어 주세요.');
      return;
    }
    // 이번 주(한국) 고른 요일·시각에 온 손님
    final k = DateTime.now().toUtc().add(const Duration(hours: 9));
    final day = DateTime.utc(k.year, k.month, k.day).add(Duration(days: _pvDay - k.weekday));
    final at = DateTime.utc(day.year, day.month, day.day, _pvHour).subtract(const Duration(hours: 9));
    setState(() {
      _pvBusy = true;
      _pvError = null;
    });
    try {
      final q = await StayService.preview(_json(), [
        {'elapsedMin': _pvMinutes, 'people': people, 'at': at.millisecondsSinceEpoch},
      ]);
      if (!mounted) return;
      setState(() {
        _pv = q;
        _pvError = q.ok ? null : (q.error ?? '계산하지 못했어요.');
      });
    } catch (e) {
      if (mounted) setState(() => _pvError = '$e');
    } finally {
      if (mounted) setState(() => _pvBusy = false);
    }
  }

  // ───────────────────────── 화면 ─────────────────────────
  // 383차: 화면 꾸밈 — 카드 머리(아이콘·제목)·설명 상자·입력 칸 위 이름·요금 요약 칩·종류별 색. 계산·저장 값은 그대로
  static const _kTimeTone = Color(0xFF2459A8);
  static const _kFlatTone = Color(0xFFB7791F);
  static const _kWarnRed = Color(0xFFC0392B);
  static const _kPanel = Color(0xFFF7F9FB);

  Widget _card(String title, String? sub, List<Widget> children, {Widget? action, IconData? icon}) => Container(
        width: double.infinity,
        constraints: const BoxConstraints(maxWidth: 960),
        margin: const EdgeInsets.only(bottom: 20),
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: kAdminBorder),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            if (icon != null) ...[
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(color: kAdminAccentSoft, borderRadius: BorderRadius.circular(11)),
                child: Icon(icon, size: 21, color: kAdminAccent),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(child: Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: kAdminAccent))),
            if (action != null) action,
          ]),
          if (sub != null) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(color: _kPanel, borderRadius: BorderRadius.circular(10)),
              child: Text(sub, style: const TextStyle(color: Colors.black54, fontSize: 13, height: 1.5)),
            ),
          ],
          const SizedBox(height: 18),
          ...children,
        ]),
      );

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Text(t, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
      );

  // 입력 칸 위에 작은 이름을 붙임
  Widget _field(String label, Widget child) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.black54)),
          const SizedBox(height: 5),
          child,
        ],
      );

  // 요금제·손님 구분 카드 바깥 모양
  BoxDecoration get _itemDeco => BoxDecoration(
        color: Colors.white,
        border: Border.all(color: kAdminBorder),
        borderRadius: BorderRadius.circular(14),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.035), blurRadius: 8, offset: const Offset(0, 2))],
      );

  // 카드 안의 연한 회색 칸 (조건·포스 연결·설명)
  Widget _panel(Widget child, {Color? color, Color? border}) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: color ?? _kPanel,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: border ?? kAdminBorder),
        ),
        child: child,
      );

  Widget _dropdown<T>(T value, List<(T, String)> items, ValueChanged<T> onChanged) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: kAdminBorder),
          borderRadius: BorderRadius.circular(10),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<T>(
            isDense: true,
            borderRadius: BorderRadius.circular(10),
            value: items.any((x) => x.$1 == value) ? value : null,
            hint: const Text('고르기'),
            items: [for (final x in items) DropdownMenuItem<T>(value: x.$1, child: Text(x.$2))],
            onChanged: (v) {
              if (v != null) onChanged(v);
            },
          ),
        ),
      );

  Widget _basicCard() => _card(
        icon: Icons.tune_rounded,
        '계산 방법',
        '유예: 추가 요금 단위를 이만큼까지 넘으면 봐줘요(0이면 1분만 넘어도 한 단위). 모든 요금제에 같이 쓰고, 단위보다 길면 그 요금제는 단위보다 1분 짧게 적용해요. '
            '추가 요금 단위(몇 분마다)는 요금제마다 정해요.',
        [
          Wrap(spacing: 24, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.end, children: [
            _field('유예', _dropdown<int>(_graceMin, [for (var g = 0; g <= 10; g++) (g, g == 0 ? '없음' : '$g분')], (v) => _touch(() => _graceMin = v))),
          ]),
        ],
      );

  Widget _planCard(_Plan p) {
    final flats = _plans.where((x) => x.kind == 'flat' && x.id != p.id).toList();
    final warn = _priceWarn(p);
    final used = _guests.any((g) => g.plan == p.id || g.rules.any((r) => r.plan == p.id)) || _plans.any((x) => x.capPlanId == p.id);
    final isFlat = p.kind == 'flat';
    final tone = isFlat ? _kFlatTone : _kTimeTone;
    final summary = isFlat ? '1인 ${stayWon(p.price)}' : '1시간 ${stayWon(p.hourPrice)} · ${p.unitMin}분마다 ${stayWon(p.unitPrice)}';
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: _itemDeco,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(color: tone.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(isFlat ? Icons.sell_outlined : Icons.schedule_rounded, size: 15, color: tone),
              const SizedBox(width: 5),
              Text(isFlat ? '정액' : '시간', style: TextStyle(fontWeight: FontWeight.w800, color: tone, fontSize: 13)),
            ]),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _TextBox(
              key: ValueKey('name-${p.id}'),
              value: p.name,
              hint: '요금제 이름 (예: 일반, 청소년 평일, ALL DAY PASS)',
              onChanged: (v) => _touch(() => p.name = v),
            ),
          ),
          IconButton(
            tooltip: used ? '손님 구분·무제한 전환에서 쓰는 요금제는 지울 수 없어요' : '요금제 지우기',
            onPressed: used ? null : () => _touch(() => _plans.remove(p)),
            icon: const Icon(Icons.delete_outline),
          ),
        ]),
        // 지금 설정 요약 (값을 바꾸면 바로 따라 바뀜)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: _kPanel, borderRadius: BorderRadius.circular(20), border: Border.all(color: kAdminBorder)),
            child: Text(summary, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: kAdminAccent)),
          ),
        ),
        const SizedBox(height: 14),
        if (isFlat)
          Wrap(spacing: 20, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.end, children: [
            _field('요금 (1인)', _NumBox(key: ValueKey('price-${p.id}'), value: p.price, suffix: '원', onChanged: (v) => _touch(() => p.price = v))),
          ])
        else ...[
          Wrap(spacing: 20, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.end, children: [
            _field(
              '기본(최소) 시간',
              _dropdown<int>(p.minMinutes, [for (final m in const [0, 30, 60, 90, 120]) (m, m == 0 ? '없음' : stayDuration(m))],
                  (v) => _touch(() => p.minMinutes = v)),
            ),
            _field('1시간 요금', _NumBox(key: ValueKey('hour-${p.id}'), value: p.hourPrice, suffix: '원', onChanged: (v) => _touch(() => p.hourPrice = v))),
            // 378차: 추가 요금 단위를 요금제마다 고름
            _field(
              '추가 요금',
              Row(mainAxisSize: MainAxisSize.min, children: [
                _dropdown<int>(p.unitMin, [for (final u in const [5, 10, 15, 20, 30, 60]) (u, '$u분')], (v) => _touch(() => p.unitMin = v)),
                const SizedBox(width: 8),
                _label('마다'),
                _NumBox(key: ValueKey('unit-${p.id}'), value: p.unitPrice, suffix: '원', onChanged: (v) => _touch(() => p.unitPrice = v)),
              ]),
            ),
          ]),
          const SizedBox(height: 12),
          _panel(
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.info_outline, size: 16, color: Colors.black45),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '기본 시간보다 일찍 나가도 기본 시간만큼 받아요. 그 뒤로는 ${p.unitMin}분 단위로 올림.${p.unitMin % 10 != 0 ? ' (포스 분 옵션이 10분 단위면 ${p.unitMin}분 옵션이 없어 포스로 못 보내요)' : ''}'
                  '${p.minMinutes == 0 ? '' : ' 예) ${stayDuration(p.minMinutes)} = ${stayWon((p.minMinutes ~/ 60) * p.hourPrice + ((p.minMinutes % 60) ~/ p.unitMin) * p.unitPrice)}'}',
                  style: const TextStyle(color: Colors.black54, fontSize: 12.5, height: 1.45),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            const Icon(Icons.swap_vert_rounded, size: 18, color: Colors.black45),
            _label('무제한 자동 전환'),
            _dropdown<String>(p.capPlanId ?? '', [('', '안 함'), for (final f in flats) (f.id, f.name.isEmpty ? '이름 없는 정액' : f.name)],
                (v) => _touch(() => p.capPlanId = v.isEmpty ? null : v)),
            if (p.capPlanId != null) ...[
              _dropdown<bool>(p.capByPrice, const [(true, '요금이 그 값 이상이 되면'), (false, '이용 시간이 넘으면')], (v) => _touch(() => p.capByPrice = v)),
              if (!p.capByPrice)
                _dropdown<int>(p.capAfterMin ?? 240, [for (var h = 1; h <= 12; h++) (h * 60, '$h시간')], (v) => _touch(() => p.capAfterMin = v)),
            ],
          ]),
        ],
        if (_tossOn) ...[
          const SizedBox(height: 14),
          _panel(
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Row(children: [
                Icon(Icons.link_rounded, size: 17, color: kAdminAccent),
                SizedBox(width: 6),
                Text('토스 포스 연결', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: kAdminAccent)),
              ]),
              const SizedBox(height: 8),
              _posPart(p),
            ]),
          ),
        ],
        if (warn != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: _panel(
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.warning_amber_rounded, size: 18, color: _kWarnRed),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('$warn — 포스는 포스 값으로 결제해요. [포스 가격 불러오기]로 맞춰 주세요.',
                      style: const TextStyle(color: _kWarnRed, fontSize: 12.5, fontWeight: FontWeight.w600, height: 1.4)),
                ),
              ]),
              color: const Color(0xFFFDF2F0),
              border: const Color(0xFFF3C9C2),
            ),
          ),
      ]),
    );
  }

  Widget _posPart(_Plan p) {
    if (_catalog == null) {
      return Text(_catalogError ?? '포스 상품 목록을 불러오는 중…', style: const TextStyle(color: Colors.black45, fontSize: 13));
    }
    if (p.kind == 'flat') {
      return Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        _label('포스 상품'),
        OutlinedButton(
          onPressed: () async {
            final id = await _pickItem("'${p.name}' — 포스 상품 고르기");
            if (id != null) _touch(() => p.itemId = id.isEmpty ? null : id);
          },
          child: Text(_itemLabel(p.itemId)),
        ),
        if (p.itemId != null) TextButton(onPressed: () => _pullPrices(p), child: const Text('포스 가격 불러오기')),
      ]);
    }
    final hs = p.hours.keys.toList()..sort();
    final one = _item(p.hours[1]) ?? _item(p.hours.isEmpty ? null : p.hours[hs.first]);
    final opt = one?.options.where((o) => o.id == p.optionId).firstOrNull;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        _label('포스 시간 상품'),
        OutlinedButton.icon(
          onPressed: () => _pickHourItems(p),
          icon: const Icon(Icons.link, size: 18),
          label: Text(hs.isEmpty ? '1시간 상품 고르기 (나머지는 자동)' : '다시 고르기'),
        ),
        if (hs.isNotEmpty) TextButton(onPressed: () => _pullPrices(p), child: const Text('포스 가격 불러오기')),
      ]),
      // 381차: 선택지가 총 시간인 상품
      if (hs.isNotEmpty && p.total) ...[
        const SizedBox(height: 6),
        Text("포스 상품 '${one?.title ?? '포스에 없음'}' · 선택지 '${opt?.title ?? '?'}': ${(p.choices.keys.toList()..sort()).map(stayDuration).join(', ')}",
            style: const TextStyle(fontSize: 13)),
        Text("퇴실하면 예) 3명 × 1시간 30분 → '${one?.title ?? ''}' × 3 (1시간 30분) 으로 들어가요. 선택지에 없는 시간이면 포스로 못 보내요.",
            style: const TextStyle(fontSize: 12, color: Colors.black45)),
      ],
      if (hs.isNotEmpty && !p.total) ...[
        const SizedBox(height: 6),
        Text(hs.map((h) => '$h시간 → ${_item(p.hours[h])?.title ?? '포스에 없음'}').join('   ·   '), style: const TextStyle(fontSize: 13)),
        const SizedBox(height: 4),
        Text(
          opt == null
              ? '분 옵션: 없음 (시간 단위로만 넣을 수 있어요)'
              : '분 옵션 \'${opt.title}\': ${(p.choices.keys.toList()..sort()).map((m) => '$m분').join(', ')}',
          style: const TextStyle(fontSize: 13, color: Colors.black54),
        ),
        Text('퇴실하면 예) 3명 × 1시간 30분 → \'${_item(p.hours[1])?.title ?? '1시간'}\' × 3 (30분) 으로 들어가요. 가장 긴 시간 상품보다 길면 여러 줄로 나눠요.',
            style: const TextStyle(fontSize: 12, color: Colors.black45)),
      ],
    ]);
  }

  Widget _plansCard() => _card(
        icon: Icons.payments_outlined,
        '요금제',
        '시간 요금제(기본 시간 + 단위 요금)와 정액 요금제(ALL DAY PASS·보드트레인·직원처럼 시간과 상관없는 값)를 만들어요.',
        [
          for (final p in _plans) _planCard(p),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(
              onPressed: () => _touch(() => _plans.add(_Plan(_newId('p'), '', 'time'))),
              icon: const Icon(Icons.add),
              label: const Text('시간 요금제'),
            ),
            OutlinedButton.icon(
              onPressed: () => _touch(() => _plans.add(_Plan(_newId('p'), '', 'flat'))),
              icon: const Icon(Icons.add),
              label: const Text('정액 요금제'),
            ),
          ]),
        ],
      );

  List<(String, String)> get _planItems => [for (final p in _plans) (p.id, p.name.isEmpty ? '이름 없는 요금제' : p.name)];

  Widget _guestCard(_Guest g) => Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(16),
        decoration: _itemDeco,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
              child: Wrap(spacing: 16, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.end, children: [
                _field(
                  '손님 구분 이름',
                  SizedBox(
                    width: 200,
                    child: _TextBox(key: ValueKey('gname-${g.id}'), value: g.name, hint: '이름 (예: 일반, 청소년)', onChanged: (v) => _touch(() => g.name = v)),
                  ),
                ),
                _field('기본 요금제', _dropdown<String>(g.plan, _planItems, (v) => _touch(() => g.plan = v))),
              ]),
            ),
            IconButton(
              tooltip: '손님 구분 지우기',
              onPressed: _guests.length <= 1 ? null : () => _touch(() => _guests.remove(g)),
              icon: const Icon(Icons.delete_outline),
            ),
          ]),
          for (final r in g.rules)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: _panel(
                Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  const Icon(Icons.event_repeat_rounded, size: 17, color: Colors.black45),
                  const Text('조건', style: TextStyle(color: Colors.black54, fontWeight: FontWeight.w700)),
                  for (var d = 1; d <= 7; d++)
                    FilterChip(
                      label: Text(_days[d - 1]),
                      selected: r.days.contains(d),
                      visualDensity: VisualDensity.compact,
                      showCheckmark: false,
                      selectedColor: kAdminAccent,
                      labelStyle: TextStyle(color: r.days.contains(d) ? Colors.white : Colors.black87, fontWeight: FontWeight.w600),
                      onSelected: (v) => _touch(() => v ? r.days.add(d) : r.days.remove(d)),
                    ),
                  SizedBox(width: 74, child: _TextBox(key: ValueKey('from-${g.id}-${g.rules.indexOf(r)}'), value: r.from, hint: '시작', onChanged: (v) => _touch(() => r.from = v.trim()))),
                  const Text('~'),
                  SizedBox(width: 74, child: _TextBox(key: ValueKey('to-${g.id}-${g.rules.indexOf(r)}'), value: r.to, hint: '끝', onChanged: (v) => _touch(() => r.to = v.trim()))),
                  const Text('이면'),
                  _dropdown<String>(r.plan, _planItems, (v) => _touch(() => r.plan = v)),
                  IconButton(onPressed: () => _touch(() => g.rules.remove(r)), icon: const Icon(Icons.close, size: 18), tooltip: '조건 지우기'),
                ]),
              ),
            ),
          // 390차: 이 손님 구분을 고를 수 있는 때 — 아니면 입실 창에 안 보임(예: 청소년은 월~금만)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              const Text('고를 수 있는 때', style: TextStyle(color: Colors.black54)),
              for (var d = 1; d <= 7; d++)
                FilterChip(
                  label: Text(_days[d - 1]),
                  selected: g.showDays.contains(d),
                  visualDensity: VisualDensity.compact,
                  onSelected: (v) => _touch(() => v ? g.showDays.add(d) : g.showDays.remove(d)),
                ),
              SizedBox(width: 74, child: _TextBox(key: ValueKey('sfrom-${g.id}'), value: g.showFrom, hint: '시작', onChanged: (v) => _touch(() => g.showFrom = v.trim()))),
              const Text('~'),
              SizedBox(width: 74, child: _TextBox(key: ValueKey('sto-${g.id}'), value: g.showTo, hint: '끝', onChanged: (v) => _touch(() => g.showTo = v.trim()))),
              Text(g.hasShow ? '' : '(비우면 언제나)', style: const TextStyle(color: Colors.black38, fontSize: 12)),
            ]),
          ),
          // 380차: 입실할 때 포스에 넣을 상품 (시간 요금제 손님 — 정액 요금제 손님은 그 정액 상품이 들어감)
          if (_tossOn && _catalog != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: _panel(
                Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  const Icon(Icons.link_rounded, size: 17, color: kAdminAccent),
                  const Text('포스 입실 상품', style: TextStyle(color: Colors.black54, fontWeight: FontWeight.w700)),
                  OutlinedButton(
                    onPressed: () async {
                      final id = await _pickItem("'${g.name}' — 입실할 때 넣을 상품 (0원 '인원'·'청소년' 등)");
                      if (id != null) _touch(() => g.posFirst = id.isEmpty ? null : id);
                    },
                    child: Text(g.posFirst == null ? '매장 공통 인원 상품' : _itemLabel(g.posFirst)),
                  ),
                  const Text('늦게 온 사람', style: TextStyle(color: Colors.black54, fontWeight: FontWeight.w700)),
                  OutlinedButton(
                    onPressed: () async {
                      final id = await _pickItem("'${g.name}' — 늦게 온 사람 상품 (0원 '추가 인원' 등)");
                      if (id != null) _touch(() => g.posExtra = id.isEmpty ? null : id);
                    },
                    child: Text(g.posExtra == null ? (g.posFirst == null ? '매장 공통 추가 인원 상품' : '입실 상품과 같게') : _itemLabel(g.posExtra)),
                  ),
                ]),
              ),
            ),
          const SizedBox(height: 4),
          TextButton.icon(
            onPressed: () => _touch(() => g.rules.add(_Rule({1, 2, 3, 4, 5}, '', '', g.plan))),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('조건 추가 (요일·시간대)'),
          ),
        ]),
      );

  Widget _guestsCard() => _card(
        icon: Icons.groups_2_outlined,
        '손님 구분',
        '입실할 때 사람마다 고르는 구분이에요. 조건(요일·시간대 — 그 손님이 온 시각 기준)이 맞으면 그 요금제, 아니면 기본 요금제로 계산해요. '
            '예) 청소년: 기본 \'일반\', 조건 월~금이면 \'청소년 평일\'. 시간을 비우면 하루 종일, 22:00~02:00처럼 밤을 넘겨도 돼요.',
        [
          for (final g in _guests) _guestCard(g),
          OutlinedButton.icon(
            onPressed: () => _touch(() => _guests.add(_Guest(_newId('g'), '', _plans.first.id, []))),
            icon: const Icon(Icons.add),
            label: const Text('손님 구분'),
          ),
        ],
      );

  Widget _countCard() => _card(
        icon: Icons.login_rounded,
        '입실 · 인원 상품 (포스)',
        '입실할 때 포스에 바로 넣으면 포스에서도 그 방이 \'사용 중\'으로 보여요. 시간 요금제 손님은 0원 인원 상품(손님 구분마다 고른 것, 없으면 아래 매장 공통), '
            '정액 요금제 손님은 그 정액 상품이 들어가고, 퇴실 때는 시간 요금만 더 넣어요. 인원을 줄이거나 입실을 취소하면 포스에서 직접 지워야 해요(알려 드려요).',
        [
          Container(
            decoration: BoxDecoration(color: _kPanel, borderRadius: BorderRadius.circular(10), border: Border.all(color: kAdminBorder)),
            child: SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14),
              title: const Text('입실할 때 바로 포스에 넣기', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: const Text('끄면 예전처럼 퇴실할 때 인원·요금을 한꺼번에 넣어요.'),
              value: _sendOnCheckin,
              activeTrackColor: kAdminAccent,
              onChanged: (v) => _touch(() => _sendOnCheckin = v),
            ),
          ),
          const SizedBox(height: 14),
          const Text('매장 공통 인원 상품 (손님 구분에 따로 고르지 않은 손님)', style: TextStyle(color: Colors.black54, fontWeight: FontWeight.w700, fontSize: 13)),
          const SizedBox(height: 6),
          if (_catalog == null)
            Text(_catalogError ?? '포스 상품 목록을 불러오는 중…', style: const TextStyle(color: Colors.black45))
          else
            Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              _label('인원'),
              OutlinedButton(
                onPressed: () async {
                  final id = await _pickItem('인원 상품 고르기');
                  if (id != null) _touch(() => _countFirst = id.isEmpty ? null : id);
                },
                child: Text(_itemLabel(_countFirst)),
              ),
              const SizedBox(width: 12),
              _label('추가 인원'),
              OutlinedButton(
                onPressed: () async {
                  final id = await _pickItem('추가 인원 상품 고르기');
                  if (id != null) _touch(() => _countExtra = id.isEmpty ? null : id);
                },
                child: Text(_countExtra == null ? '인원 상품과 같게' : _itemLabel(_countExtra)),
              ),
            ]),
        ],
      );

  Widget _previewCard() {
    final q = _pv;
    return _card(
      icon: Icons.calculate_outlined,
      '계산해 보기',
      '저장하기 전에 지금 설정으로 계산해 봐요 (실제 퇴실과 같은 계산).',
      [
        Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          for (final g in _guests)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(color: Colors.white, border: Border.all(color: kAdminBorder), borderRadius: BorderRadius.circular(24)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const SizedBox(width: 8),
                Text(g.name.isEmpty ? '?' : g.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: (_pvPeople[g.id] ?? 0) > 0 ? () => setState(() => _pvPeople[g.id] = (_pvPeople[g.id] ?? 0) - 1) : null,
                  icon: const Icon(Icons.remove_circle_outline),
                ),
                SizedBox(width: 30, child: Text('${_pvPeople[g.id] ?? 0}명', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700))),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() => _pvPeople[g.id] = (_pvPeople[g.id] ?? 0) + 1),
                  icon: const Icon(Icons.add_circle_outline),
                ),
              ]),
            ),
        ]),
        const SizedBox(height: 14),
        Wrap(spacing: 14, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.end, children: [
          _field('이용 시간', _NumBox(value: _pvMinutes, suffix: '분', onChanged: (v) => _pvMinutes = v)),
          _field('온 요일', _dropdown<int>(_pvDay, [for (var d = 1; d <= 7; d++) (d, _days[d - 1])], (v) => setState(() => _pvDay = v))),
          _field('온 시각', _dropdown<int>(_pvHour, [for (var h = 0; h < 24; h++) (h, '$h시')], (v) => setState(() => _pvHour = v))),
          FilledButton.icon(
            onPressed: _pvBusy ? null : _preview,
            style: FilledButton.styleFrom(backgroundColor: kAdminAccent, minimumSize: const Size(0, 44)),
            icon: const Icon(Icons.calculate_outlined, size: 18),
            label: Text(_pvBusy ? '계산 중…' : '계산해 보기'),
          ),
        ]),
        if (_pvError != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_pvError!, style: const TextStyle(color: Colors.redAccent))),
        if (q != null && q.ok) ...[
          const SizedBox(height: 16),
          _panel(
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final g in q.groups)
                for (final x in g.items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text('• ${x.guestName}${x.planName != x.guestName ? ' (${x.planName})' : ''} ${x.qty}명'
                        '${x.billed != null ? ' · ${stayDuration(x.billed!)}' : ''}${x.capped ? ' · ${x.capFrom} → ${x.planName}' : ''}'
                        ' · 1인 ${stayWon(x.unitAmount)} = ${stayWon(x.amount)}'),
                  ),
              const Divider(height: 22),
              Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                const Text('합계', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const Spacer(),
                Text(stayWon(q.total), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 24, color: kAdminAccent)),
              ]),
              if (q.posLines.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text('포스에 들어갈 줄: ${q.posLines.join(' / ')}', style: const TextStyle(fontSize: 13, color: Colors.black54, height: 1.4)),
              ],
              if (q.posTotal != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(q.posAmountOk == true ? Icons.check_circle_rounded : Icons.warning_amber_rounded,
                        size: 17, color: q.posAmountOk == true ? Colors.green.shade700 : _kWarnRed),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        q.posAmountOk == true ? '포스 값으로 계산해도 ${stayWon(q.posTotal!)} — 같아요' : '포스 값으로는 ${stayWon(q.posTotal!)} — 설정 요금과 달라요',
                        style: TextStyle(fontSize: 13, color: q.posAmountOk == true ? Colors.green.shade700 : _kWarnRed),
                      ),
                    ),
                  ]),
                ),
              if (q.posReason.isNotEmpty && q.posMode == 'plugin')
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('⚠ ${q.posReason}', style: const TextStyle(fontSize: 13, color: _kWarnRed)),
                ),
            ]),
          ),
        ],
      ],
    );
  }

  Widget _bodyContent() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return Center(child: Text(_error!, style: const TextStyle(color: Colors.redAccent)));
    return ListView(
      padding: const EdgeInsets.only(bottom: 40),
      children: [
        if (!_tossOn)
          Container(
            constraints: const BoxConstraints(maxWidth: 960),
            margin: const EdgeInsets.only(bottom: 16),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: kAdminAccentSoft, borderRadius: BorderRadius.circular(10)),
            child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.info_outline, size: 18, color: kAdminAccent),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  '토스 POS 연동을 안 쓰는 매장은 퇴실할 때 계산된 금액과 넣을 항목을 보여 드려요 — 포스(계산대)에는 직원이 직접 입력해요.',
                  style: TextStyle(color: kAdminAccent, fontSize: 13, height: 1.45),
                ),
              ),
            ]),
          ),
        _basicCard(),
        _plansCard(),
        _guestsCard(),
        if (_tossOn) _countCard(),
        _previewCard(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F8),
      body: Row(children: [
        AdminSidebar(currentScreen: 'pricing', onNavigate: (s) => AdminSidebar.go(context, s), beforeLeave: _confirmLeave),
        Expanded(
          child: Padding(
            padding: adminPagePadding(context, bottom: false),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              AdminPageHeader(
                icon: Icons.timer_outlined,
                title: '이용 요금',
                subtitle: '방 현황판에서 입실·퇴실할 때 시간 요금을 자동으로 계산해요. 포스 연동 매장은 퇴실하면 그 방 포스 계산서에 바로 들어가요.',
                actions: [
                  if (_dirty) const Text('저장하지 않은 변경이 있어요', style: TextStyle(color: Color(0xFFC0392B), fontWeight: FontWeight.w600)),
                  FilledButton.icon(
                    onPressed: _saving || !_dirty ? null : _save,
                    style: FilledButton.styleFrom(backgroundColor: kAdminAccent),
                    icon: const Icon(Icons.save_outlined),
                    label: Text(_saving ? '저장 중…' : '저장'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Expanded(child: _bodyContent()),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// 숫자 칸 (밖에서 값이 바뀌면 — 포스 가격 불러오기 — 따라 바뀜)
class _NumBox extends StatefulWidget {
  final int value;
  final String suffix;
  final ValueChanged<int> onChanged;
  const _NumBox({super.key, required this.value, required this.onChanged, this.suffix = ''});

  @override
  State<_NumBox> createState() => _NumBoxState();
}

class _NumBoxState extends State<_NumBox> {
  late final TextEditingController _c = TextEditingController(text: '${widget.value}');

  @override
  void didUpdateWidget(covariant _NumBox old) {
    super.didUpdateWidget(old);
    if (int.tryParse(_c.text) != widget.value) _c.text = '${widget.value}';
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 110,
        child: TextField(
          controller: _c,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(7)],
          decoration: _boxDec(suffix: widget.suffix),
          onChanged: (v) => widget.onChanged(int.tryParse(v) ?? 0),
        ),
      );
}

class _TextBox extends StatefulWidget {
  final String value;
  final String hint;
  final ValueChanged<String> onChanged;
  const _TextBox({super.key, required this.value, required this.hint, required this.onChanged});

  @override
  State<_TextBox> createState() => _TextBoxState();
}

class _TextBoxState extends State<_TextBox> {
  late final TextEditingController _c = TextEditingController(text: widget.value);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
        controller: _c,
        maxLength: 30,
        decoration: _boxDec(hint: widget.hint),
        onChanged: widget.onChanged,
      );
}

// 383차: 숫자·글자 입력 칸 공통 모양 (연한 테두리 · 둥근 모서리 · 눌렀을 때 남색)
InputDecoration _boxDec({String? suffix, String? hint}) {
  OutlineInputBorder ob(Color c, double w) =>
      OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: c, width: w));
  return InputDecoration(
    isDense: true,
    filled: true,
    fillColor: Colors.white,
    suffixText: suffix,
    hintText: hint,
    counterText: '',
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
    border: ob(kAdminBorder, 1),
    enabledBorder: ob(kAdminBorder, 1),
    focusedBorder: ob(kAdminAccent, 1.5),
  );
}

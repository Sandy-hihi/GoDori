import 'dart:convert';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart' show DocumentSnapshot, QuerySnapshot;
import 'package:flutter/gestures.dart' show PointerDeviceKind, PointerScrollEvent;
import 'package:flutter/material.dart';

import 'package:boardpad/services/store_features.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/toss_pos_service.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';
import 'package:boardpad/widgets/admin_page.dart'; // 351차
import 'package:boardpad/widgets/admin_sidebar.dart'; // 351차: 사이드바 '토스 POS' 탭
import 'admin_pos_import_dialog.dart';
import 'admin_pos_sync_dialog.dart';

const _navy = Color(0xFF1E2B3C);
const _toss = Color(0xFF3182F6);
const _red = Color(0xFFD64545);

// ── 105차: 메뉴 연결 찾기 도우미 ──
const _cho = ['ㄱ', 'ㄲ', 'ㄴ', 'ㄷ', 'ㄸ', 'ㄹ', 'ㅁ', 'ㅂ', 'ㅃ', 'ㅅ', 'ㅆ', 'ㅇ', 'ㅈ', 'ㅉ', 'ㅊ', 'ㅋ', 'ㅌ', 'ㅍ', 'ㅎ'];

// 한글 글자를 초성으로 (예: '카페 라떼' → 'ㅋㅍ ㄹㄸ')
String _initials(String s) {
  final b = StringBuffer();
  for (final r in s.runes) {
    if (r >= 0xAC00 && r <= 0xD7A3) {
      b.write(_cho[(r - 0xAC00) ~/ 588]);
    } else {
      b.writeCharCode(r);
    }
  }
  return b.toString();
}

// 찾기: 띄어쓰기·대소문자 무시, 초성만 치면 초성으로 (예: 'ㅊㅋㄹㄸ' → 초코 라떼)
bool _matches(String text, String query) {
  final q = query.toLowerCase().replaceAll(RegExp(r'\s+'), '');
  if (q.isEmpty) return true;
  final t = text.toLowerCase().replaceAll(RegExp(r'\s+'), '');
  if (t.contains(q)) return true;
  final onlyCho = q.runes.every((r) => r >= 0x3131 && r <= 0x314E);
  return onlyCho && _initials(t).contains(q);
}

// 이름이 얼마나 비슷한지 0~1 (두 글자씩 묶어 겹치는 비율)
double _similar(String a, String b) {
  a = tossNormName(a);
  b = tossNormName(b);
  if (a.isEmpty || b.isEmpty) return 0;
  if (a == b) return 1;
  if (a.length < 2 || b.length < 2) return a.contains(b) || b.contains(a) ? 0.5 : 0;
  List<String> pairs(String s) => [for (var i = 0; i + 1 < s.length; i++) s.substring(i, i + 2)];
  final x = pairs(a);
  final y = pairs(b);
  final total = x.length + y.length;
  var hit = 0;
  for (final g in x) {
    final k = y.indexOf(g);
    if (k >= 0) {
      hit++;
      y.removeAt(k);
    }
  }
  return 2 * hit / total;
}

String _itemLabel(TossCatalogItem i) =>
    '${i.title}${i.price == null ? '' : ' · ${i.price}원'}${i.category.isEmpty ? '' : '  (${i.category})'}${i.soldOut ? '  [품절]' : ''}';

typedef _Suggestion = ({String value, TossCatalogItem item, String? note});

/// 관리자 웹: 토스 POS 연동 (64차) — '매장 설정 → 기능 사용 → 토스 POS 연동 설정'에서 들어옴
///   ① 연결 상태(운영자가 연결: 가짜 포스(개발용) 또는 실제 포스)
///   ② 메뉴 연결: 고도리 메뉴 ↔ 포스 상품. 연결한 메뉴는 포스 상품으로 들어가고(옵션은 이름이 같아야 함),
///      연결 안 한 메뉴는 이름·가격만 '임의 상품'으로 들어감
///   ③ 포스로 못 보낸 주문 → 다시 보내기
///   ④ 세트 구성품(103차): 포스 세트 상품 → 구성품. 포스 플러그인이 세트가 든 포스 주문에 구성품을 0원 줄로 덧붙여
///      토스가 구성품 재고를 줄이게 함(토스는 세트 상품 재고만 줄이고, 토스 API로는 재고를 직접 못 바꿈)
class AdminTossPosScreen extends StatefulWidget {
  /// 317차: 매장 설정의 점검 카드에서 문제를 눌러 들어오면 그 메뉴(또는 세트 칸)로 바로 이동
  final String? jumpKind; // 'menu' · 'opt' · 'set'
  final String? jumpMenuId;
  const AdminTossPosScreen({super.key, this.jumpKind, this.jumpMenuId});

  /// 351차: 사이드바 탭처럼 바꿔 끼워 열기(매장 설정의 바로가기·연결 점검 카드에서) — 예전엔 새 화면을 쌓아 뒤로가기로 나왔음
  static void open(BuildContext context, {String? jumpKind, String? jumpMenuId}) {
    Navigator.pushReplacement(
      context,
      PageRouteBuilder(
        pageBuilder: (_, _, _) => AdminTossPosScreen(jumpKind: jumpKind, jumpMenuId: jumpMenuId),
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
      ),
    );
  }

  @override
  State<AdminTossPosScreen> createState() => _AdminTossPosScreenState();
}

class _Menu {
  final String id;
  final String name;
  final String category;
  final int price;
  final List<({String group, String name})> options;
  final Set<String> requiredGroups; // 279차: 손님이 꼭 고르는 옵션 그룹
  const _Menu(this.id, this.name, this.category, this.price, this.options, [this.requiredGroups = const {}]);
}

class _AdminTossPosScreenState extends State<AdminTossPosScreen> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _status = const {};
  List<_Menu> _menus = const [];
  List<TossCatalogItem> _catalog = const [];
  String? _catalogError;
  Map<String, String> _saved = {}; // 서버에 저장된 연결표
  Map<String, String?> _edit = {}; // 화면에서 바꾸는 중
  // 279차: 옵션 직접 연결 — 저장된 것(키 = 메뉴|그룹|이름) · 화면에서 바꾸는 중(null = 연결 지움)
  Map<String, TossOptLink> _optSaved = {};
  Map<String, TossOptLink?> _optEdit = {};
  bool _saving = false;
  final Set<String> _retrying = {};
  Map<String, List<TossSetPart>> _setsSaved = {}; // 103차 서버에 저장된 세트 구성표
  Map<String, List<TossSetPart>> _sets = {}; // 화면에서 바꾸는 중
  final Set<String> _whenOpen = {}; // 318차: 조건 [옵션을 골랐을 때만]을 눌렀지만 아직 옵션을 안 고른 구성품('세트ID:줄 번호')
  bool _savingSets = false;
  // 105차: 메뉴 연결 목록 — 고도리 카테고리 순서, 상태 칩, 찾기, 접기
  List<String> _categoryOrder = const [];
  String _filter = 'unlinked'; // unlinked · warn · linked · all
  String _query = '';
  final _queryCtrl = TextEditingController();
  final Set<String> _collapsed = {};
  final Set<String> _touched = {}; // 이번에 바꾼 메뉴는 칩과 상관없이 계속 보여 줌(골랐다고 바로 사라지지 않게)
  // 317차: 점검 카드에서 문제를 누르면 그 메뉴 줄·세트 칸으로 스크롤 (+ 잠깐 주황 표시)
  final Map<String, GlobalKey> _rowKeys = {};
  final GlobalKey _setCardKey = GlobalKey();
  // 351차: 오른쪽 '지금 설정' 칸·위쪽 칩에서 누르면 그 칸으로
  final GlobalKey _statusKey = GlobalKey();
  final GlobalKey _menuKey = GlobalKey();
  final GlobalKey _etcKey = GlobalKey();
  final GlobalKey _failedKey = GlobalKey();
  String? _flashId;
  int _healthTick = 0; // 317차: 저장·맞추기 뒤 점검 카드 다시 점검

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load().then((_) {
      if (mounted && widget.jumpKind != null) _jumpTo(widget.jumpKind!, widget.jumpMenuId ?? '');
    });
  }

  /// 점검 카드의 문제 → 고칠 곳으로 이동. 메뉴 문제는 필터·검색·접힘 때문에 줄이 안 보일 수 있어 먼저 풀어 줌
  void _jumpTo(String kind, String menuId) {
    if (_loading) return;
    GlobalKey? target;
    if (kind == 'set') {
      target = _setCardKey;
    } else {
      final m = _menus.where((x) => x.id == menuId).firstOrNull;
      if (m == null) return;
      setState(() {
        _filter = 'all';
        _query = '';
        _queryCtrl.clear();
        _collapsed.remove(m.category);
        _flashId = menuId;
      });
      target = _rowKeys.putIfAbsent(menuId, () => GlobalKey());
      Future.delayed(const Duration(milliseconds: 2800), () {
        if (mounted && _flashId == menuId) setState(() => _flashId = null);
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = target?.currentContext;
      if (ctx != null) Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 450), curve: Curves.easeInOut, alignment: 0.15);
    });
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _catalogError = null;
    });
    try {
      // 360차: 서로 상관없는 읽기 3개를 동시에 (예전엔 하나씩 기다려 토스 POS 탭이 늦게 떴음). Future.wait는 실패하면 원래 오류를 그대로 던져서 아래 catch가 같음
      final loaded = await Future.wait<Object?>([
        TossPosService.status(),
        StoreScope.col('menus').get(),
        StoreScope.col('settings').doc('categories').get().then<Object?>((d) => d, onError: (_) => null),
      ]);
      final status = loaded[0] as Map<String, dynamic>;
      final snap = loaded[1] as QuerySnapshot<Map<String, dynamic>>;
      var order = const <String>[];
      final catDoc = loaded[2];
      if (catDoc is DocumentSnapshot<Map<String, dynamic>>) {
        order = [for (final c in (catDoc.data()?['list'] as List? ?? const [])) '$c'];
      }
      final menus = [
        for (final d in snap.docs)
          _Menu(
            d.id,
            '${d.data()['name'] ?? '이름 없음'}',
            '${d.data()['category'] ?? ''}',
            int.tryParse('${d.data()['price'] ?? 0}') ?? 0,
            [
              for (final g in (d.data()['optionGroups'] as List? ?? const []))
                for (final o in ((g as Map)['options'] as List? ?? const []))
                  (group: '${g['groupName'] ?? ''}', name: '${(o as Map)['name'] ?? ''}'),
            ],
            {
              for (final g in (d.data()['optionGroups'] as List? ?? const []))
                if ((g as Map)['isRequired'] == true) '${g['groupName'] ?? ''}',
            },
          ),
      ]..sort((a, b) => '${a.category} ${a.name}'.compareTo('${b.category} ${b.name}'));
      List<TossCatalogItem> catalog = const [];
      String? catalogError;
      if (status['linked'] == true && status['enabled'] == true) {
        try {
          catalog = await TossPosService.catalog();
        } on TossPosException catch (e) {
          catalogError = e.message;
        }
      }
      if (!mounted) return;
      setState(() {
        _status = status;
        _menus = menus;
        _catalog = catalog;
        _catalogError = catalogError;
        _saved = {for (final e in ((status['menuMap'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'};
        _edit = {};
        _optSaved = {for (final l in TossOptLink.listFrom(status['optLinks'])) l.key: l};
        _optEdit = {};
        _setsSaved = TossSetPart.mapFrom(status['setMap']);
        _sets = _copySets(_setsSaved);
        _whenOpen.clear();
        _categoryOrder = order;
        _touched.clear();
        if (_filter == 'unlinked' && _menus.every((m) => _saved[m.id] != null)) _filter = 'all';
        _loading = false;
      });
    } on TossPosException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '불러오지 못했어요. ($e)';
          _loading = false;
        });
      }
    }
  }

  String? _current(String menuId) => _edit.containsKey(menuId) ? _edit[menuId] : _saved[menuId];
  bool get _dirty => _edit.entries.any((e) => e.value != _saved[e.key]) || _optDirty;
  // 279차: 옵션 직접 연결
  bool get _optDirty => _optEdit.entries.any((e) => e.value?.c != _optSaved[e.key]?.c);
  String? _optLinkOf(_Menu m, String g, String n) {
    final k = TossOptLink.keyOf(m.id, g, n);
    return _optEdit.containsKey(k) ? _optEdit[k]?.c : _optSaved[k]?.c;
  }
  List<TossOptLink> _optAll() {
    final all = {..._optSaved};
    for (final e in _optEdit.entries) {
      if (e.value == null) {
        all.remove(e.key);
      } else {
        all[e.key] = e.value!;
      }
    }
    // 포스 상품 연결을 뺀 메뉴의 옵션 연결은 같이 버림
    return [for (final l in all.values) if (_current(l.m) != null) l];
  }
  TossCatalogItem? _item(String? value) {
    final id = TossMenuLink.parse(value)?.itemId;
    if (id == null) return null;
    for (final i in _catalog) {
      if (i.id == id) return i;
    }
    return null;
  }

  // 99차: 포스 필수 옵션 중 고도리 메뉴 옵션으로 채워지지 않는 것 (예: 포스 '에이드'의 [에이드: 레모네이드·자몽…])
  //   → 메뉴 연결에서 하나를 미리 골라 둬야 포스 상품으로 들어감
  List<TossCatalogOption> _fixable(_Menu m, TossCatalogItem item) => [
        for (final o in item.options)
          if (o.required && !_guaranteed(m, o)) o,
      ];
  // 279차: 손님이 꼭 고르는 고도리 옵션 그룹이 있고, 그 그룹 옵션이 모두 이 포스 옵션 칸으로 들어가면(직접 연결·같은 이름)
  //   기본값이 없어도 됨. 아니면 손님이 이 칸 옵션을 안 고를 수 있어서 기본값이 필요
  bool _guaranteed(_Menu m, TossCatalogOption o) {
    bool into(({String group, String name}) mo) {
      final l = _optLinkOf(m, mo.group, mo.name);
      if (l != null) return l.startsWith('${o.id}=');
      return o.choices.any((c) => tossNormName(c.title) == tossNormName(mo.name));
    }
    for (final g in m.requiredGroups) {
      final opts = m.options.where((mo) => mo.group == g).toList();
      if (opts.isNotEmpty && opts.every(into)) return true;
    }
    return false;
  }
  // 279차: 고도리 옵션 이름과 같은 포스 선택이 있음(자동으로 맞춤)
  bool _autoHit(TossCatalogItem item, String name) =>
      item.options.any((o) => o.choices.any((c) => tossNormName(c.title) == tossNormName(name)));

  // 이름으로 짝 찾기: ① 포스 상품 이름이 같음 ② 포스 상품의 필수 옵션 하나와 같음
  //   예: 고도리 '자몽 에이드' → 포스 '에이드' + [에이드: 자몽에이드],  '딸기 요거트 스무디' → '스무디' + [딸기 요거트]
  String? _guess(_Menu m) {
    final name = tossNormName(m.name);
    if (name.isEmpty) return null;
    // 고를 게 하나뿐인 필수 옵션(예: 에이드 [Only Ice: ICE])은 같이 골라 둠
    String withSingles(TossCatalogItem item, Map<String, String> fixed) {
      final all = {...fixed};
      for (final o in _fixable(m, item)) {
        if (!all.containsKey(o.id) && o.choices.length == 1 && o.choices.first.id.isNotEmpty) all[o.id] = o.choices.first.id;
      }
      return TossMenuLink(item.id, all).encode();
    }

    final same = _catalog.where((i) => tossNormName(i.title) == name).toList();
    if (same.length == 1) return withSingles(same.first, const {});
    if (same.length > 1) return null;
    final hits = <String>[];
    for (final i in _catalog) {
      final t = tossNormName(i.title);
      for (final o in i.options.where((o) => o.required)) {
        for (final c in o.choices) {
          final ct = tossNormName(c.title);
          if (ct.isEmpty || c.id.isEmpty) continue;
          if (name == ct || name == '$ct$t' || name == '$t$ct') hits.add(withSingles(i, {o.id: c.id}));
        }
      }
    }
    return hits.length == 1 ? hits.first : null;
  }

  void _autoMatch() {
    var n = 0;
    setState(() {
      for (final m in _menus) {
        if (_current(m.id) != null) continue;
        final g = _guess(m);
        if (g != null) {
          _edit[m.id] = g;
          _touched.add(m.id);
          n++;
        }
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(n == 0 ? '이름이 비슷한 포스 상품을 더 찾지 못했어요.' : '$n개 연결했어요. 확인하고 저장을 눌러 주세요.'),
    ));
  }

  Future<void> _save() async {
    final changes = {for (final e in _edit.entries) if (e.value != _saved[e.key]) e.key: e.value};
    final optChanged = _optDirty || changes.values.any((v) => v == null);
    if (changes.isEmpty && !optChanged) return;
    setState(() => _saving = true);
    try {
      final map = changes.isEmpty ? _saved : await TossPosService.saveMenuMap(changes);
      _saved = map; // 279차: 옵션 연결을 고를 때 새 연결표 기준(_current)
      _edit = {};
      final opts = optChanged ? await TossPosService.saveOptLinks(_optAll()) : null;
      if (!mounted) return;
      setState(() {
        if (opts != null) _optSaved = {for (final l in opts) l.key: l};
        _optEdit = {};
        _healthTick++;
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('메뉴 연결을 저장했어요. 다음 주문부터 반영돼요.')));
    } on TossPosException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ── 세트 구성품 (103차) ──
  Map<String, List<TossSetPart>> _copySets(Map<String, List<TossSetPart>> m) => {for (final e in m.entries) e.key: [...e.value]};
  String _setsKey(Map<String, List<TossSetPart>> m) =>
      jsonEncode({for (final e in m.entries) e.key: [for (final p in e.value) p.toJson()]});
  bool get _setsDirty => _setsKey(_sets) != _setsKey(_setsSaved);
  TossCatalogItem? _byId(String id) {
    for (final i in _catalog) {
      if (i.id == id) return i;
    }
    return null;
  }

  Future<void> _saveSets() async {
    // 상품을 안 고른 구성품 줄은 빼고 보냄(구성품이 하나도 없는 세트는 서버가 뺌)
    final clean = {
      for (final e in _sets.entries) e.key: [for (final p in e.value) if (p.entry.isNotEmpty) p],
    };
    setState(() => _savingSets = true);
    try {
      final saved = await TossPosService.saveSetMap(clean);
      if (!mounted) return;
      setState(() {
        _setsSaved = saved;
        _sets = _copySets(saved);
        _whenOpen.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('세트 구성품을 저장했어요. 포스 플러그인이 1분 안에 받아 가요.'),
      ));
    } on TossPosException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _savingSets = false);
    }
  }

  void _putPart(String setId, int i, TossSetPart p) => setState(() {
        final l = [...?_sets[setId]];
        l[i] = p;
        _sets[setId] = l;
      });

  Widget _partOptionPicker(TossCatalogItem item, TossMenuLink link, TossCatalogOption o, ValueChanged<String> onEntry) {
    final cur = link.fixed[o.id];
    final valid = o.choices.any((c) => c.id == cur);
    return Row(children: [
      Text('${o.title}: ', style: const TextStyle(fontSize: 13, color: Colors.black54)),
      const SizedBox(width: 6),
      Expanded(
        child: DropdownButton<String?>(
          isExpanded: true,
          isDense: true,
          value: valid ? cur : null,
          hint: const Text('포스 필수 옵션 — 하나 골라 주세요', style: TextStyle(fontSize: 13, color: Colors.orange)),
          items: [
            for (final c in o.choices.where((c) => c.id.isNotEmpty))
              DropdownMenuItem<String?>(value: c.id, child: Text(c.title, style: const TextStyle(fontSize: 13))),
          ],
          onChanged: _savingSets
              ? null
              : (v) {
                  final fixed = {...link.fixed};
                  if (v == null) {
                    fixed.remove(o.id);
                  } else {
                    fixed[o.id] = v;
                  }
                  onEntry(TossMenuLink(item.id, fixed).encode());
                },
        ),
      ),
    ]);
  }

  // 구성품 조건: 항상 / 세트 상품의 포스 옵션 선택을 골랐을 때만 (예: [떡볶이] 로제 → 로제 떡볶이)
  //   284차: 조건 여러 개 — 옵션 칸(떡볶이·토핑…)마다 하나씩 고르면 모두 골랐을 때만 (when = '옵션ID=선택ID,옵션ID=선택ID')
  Widget _whenPicker(String setId, int i, TossSetPart part) {
    final setItem = _byId(setId);
    final groups = setItem == null ? const <TossCatalogOption>[] : [for (final o in setItem.options) if (o.id.isNotEmpty && o.choices.any((c) => c.id.isNotEmpty)) o];
    final cur = <String, String>{
      for (final x in part.when.split(',')) if (x.contains('=')) x.split('=')[0]: x.split('=')[1],
    };
    final known = {for (final o in groups) o.id: {for (final c in o.choices) c.id}};
    final stale = cur.entries.any((e) => !(known[e.key]?.contains(e.value) ?? false));
    void set(String optId, String? choiceId) {
      final next = {...cur};
      if (choiceId == null || choiceId.isEmpty) {
        next.remove(optId);
      } else {
        next[optId] = choiceId;
      }
      _whenOpen.add('$setId:$i'); // 318차: 마지막 조건을 '상관없음'으로 돌려도 버튼이 '항상'으로 튀지 않게
      _putPart(setId, i, part.copyWith(when: next.entries.map((e) => '${e.key}=${e.value}').join(',')));
    }

    // 318차: 조건 고르기를 [항상] [옵션을 골랐을 때만] 버튼으로 — '옵션을 골랐을 때만'일 때만 아래 드롭다운이 펼쳐짐
    final key = '$setId:$i';
    final only = cur.isNotEmpty || _whenOpen.contains(key);
    Widget mode(String label, bool on, VoidCallback tap) => ChoiceChip(
          label: Text(label, style: TextStyle(fontSize: 13, color: on ? Colors.white : _navy, fontWeight: on ? FontWeight.bold : FontWeight.normal)),
          selected: on,
          showCheckmark: false,
          selectedColor: _navy,
          visualDensity: VisualDensity.compact,
          onSelected: _savingSets ? null : (_) => tap(),
        );

    // 317차: 조건을 눈에 띄는 상자로 — "손님이 이 세트에서 ○○을 고르면 → 위 구성품이 빠져요" 문장으로 보여 줌
    final picked = <String>[
      for (final o in groups)
        if (known[o.id]!.contains(cur[o.id])) "${o.title} '${o.choices.firstWhere((c) => c.id == cur[o.id]).title}'",
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        margin: const EdgeInsets.only(top: 6, bottom: 2),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: const Color(0xFFF7F7F7),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFFE4E4E4)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            const Text('언제 빠져요?', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            const SizedBox(width: 4),
            mode('항상', !only, () {
              setState(() => _whenOpen.remove(key));
              if (cur.isNotEmpty) _putPart(setId, i, part.copyWith(when: ''));
            }),
            mode('옵션을 골랐을 때만', only, () => setState(() => _whenOpen.add(key))),
          ]),
          const SizedBox(height: 6),
          if (!only)
            const Text('이 세트를 팔면 언제나 위 구성품이 빠져요', style: TextStyle(fontSize: 13, height: 1.4))
          else if (cur.isEmpty || picked.isEmpty)
            Text('아래에서 옵션을 하나 이상 고르세요. 안 고르면 \'항상\'으로 저장돼요', style: TextStyle(fontSize: 13, height: 1.4, color: Colors.orange.shade800))
          else
            Text.rich(
              TextSpan(style: const TextStyle(fontSize: 13, height: 1.4), children: [
                const TextSpan(text: '손님이 '),
                for (var n = 0; n < picked.length; n++) ...[
                  if (n > 0) const TextSpan(text: ', '),
                  TextSpan(text: picked[n], style: const TextStyle(fontWeight: FontWeight.w600)),
                ],
                TextSpan(text: cur.length > 1 ? '을(를) 모두 고르면 위 구성품이 빠져요' : '을(를) 고르면 위 구성품이 빠져요'),
              ]),
            ),
          if (only && cur.length > 1)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text('※ 조건 2개 이상은 포스 플러그인 0.4.12를 올린 뒤부터 모두 만족해야 빠져요 (그 전에는 첫 조건만 봐요).', style: TextStyle(fontSize: 12, color: Colors.orange)),
            ),
          if (stale)
            Row(children: [
              const Expanded(child: Text('고른 옵션이 포스에 없어요 — 다시 골라 주세요', style: TextStyle(fontSize: 13, color: _red))),
              TextButton(onPressed: _savingSets ? null : () => _putPart(setId, i, part.copyWith(when: '')), child: const Text('조건 지우기')),
            ]),
          if (only && groups.isEmpty && !stale)
            const Text('이 세트 상품에는 포스 옵션이 없어서 조건을 걸 수 없어요 — \'항상\'만 돼요', style: TextStyle(fontSize: 13, color: Colors.black45)),
          if (only && groups.isNotEmpty) ...[
            const SizedBox(height: 8),
            const Text('손님이 세트에서 고르는 옵션', style: TextStyle(fontSize: 12, color: Colors.black54)),
            for (final o in groups)
              Row(children: [
                SizedBox(width: 90, child: Text('${o.title}:', style: const TextStyle(fontSize: 13, color: Colors.black54), overflow: TextOverflow.ellipsis)),
                Expanded(
                  child: DropdownButton<String>(
                    isExpanded: true,
                    isDense: true,
                    value: known[o.id]!.contains(cur[o.id]) ? cur[o.id] : '',
                    items: [
                      const DropdownMenuItem<String>(value: '', child: Text('상관없음', style: TextStyle(fontSize: 13, color: Colors.black45))),
                      for (final c in o.choices.where((c) => c.id.isNotEmpty)) DropdownMenuItem<String>(value: c.id, child: Text(c.title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700))),
                    ],
                    onChanged: _savingSets ? null : (v) => set(o.id, v),
                  ),
                ),
              ]),
          ],
        ]),
      ),
    ]);
  }

  // 283차: 포스 상품 고르기 창(찾기·카테고리 칩) 재사용 — 세트·구성품 고르기. 취소면 null
  Future<String?> _pickCatalogItem({required String title, required String hint, required Set<String> exclude, String? currentId, List<_Suggestion> suggestions = const []}) async {
    final r = await showDialog<({String? value})>(
      context: context,
      builder: (_) => _PosItemPicker(
        menuName: title,
        menuPrice: 0,
        subtitle: hint,
        allowNone: false,
        catalog: [for (final c in _catalog) if (!exclude.contains(c.id)) c],
        currentId: currentId,
        suggestions: suggestions,
        usedBy: const {},
      ),
    );
    return r?.value;
  }

  // 세트 이름에 들어 있는 이름의 상품을 위로 (예: '떡볶이-닭껍질튀김 세트' → 떡볶이·닭껍질튀김)
  List<_Suggestion> _partSuggest(String setId) {
    final set = _byId(setId);
    if (set == null) return const [];
    final sn = tossNormName(set.title);
    final out = <_Suggestion>[];
    for (final i in _catalog) {
      if (i.id == setId || _sets.containsKey(i.id)) continue;
      final n = tossNormName(i.title);
      if (n.length >= 2 && sn.contains(n)) out.add((value: i.id, item: i, note: '세트 이름에 들어 있어요'));
    }
    return out.take(6).toList();
  }

  Widget _partRow(String setId, int i) {
    final part = _sets[setId]![i];
    final link = TossMenuLink.parse(part.entry);
    final item = link == null ? null : _byId(link.itemId);
    final gone = part.entry.isNotEmpty && item == null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Padding(
          padding: EdgeInsets.only(top: 12, right: 8),
          child: Icon(Icons.subdirectory_arrow_right, size: 18, color: Colors.black26),
        ),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            InkWell(
              onTap: _savingSets
                  ? null
                  : () async {
                      final v = await _pickCatalogItem(
                        title: '구성품',
                        hint: '세트: ${_byId(setId)?.title ?? setId} — 재고를 뺄 구성품을 골라 주세요',
                        exclude: {setId},
                        currentId: item?.id,
                        suggestions: _partSuggest(setId),
                      );
                      if (v != null && mounted) _putPart(setId, i, part.copyWith(entry: v));
                    },
              child: InputDecorator(
                decoration: const InputDecoration(isDense: true, contentPadding: EdgeInsets.symmetric(vertical: 10), suffixIcon: Icon(Icons.search, size: 20), suffixIconConstraints: BoxConstraints(minWidth: 28, minHeight: 20)),
                child: Text(
                  item != null ? '${item.title}${item.category.isEmpty ? '' : '  (${item.category})'}' : (gone ? '고른 상품이 포스에 없어요 — 다시 골라 주세요' : '구성품 고르기 — 눌러서 찾기 (예: 떡볶이)'),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: item != null ? Colors.black87 : (gone ? _red : Colors.black45)),
                ),
              ),
            ),
            if (item != null && link != null)
              for (final o in item.options.where((o) => o.required))
                _partOptionPicker(item, link, o, (entry) => _putPart(setId, i, part.copyWith(entry: entry))),
            _whenPicker(setId, i, part),
          ]),
        ),
        const SizedBox(width: 8),
        IconButton(
          tooltip: '하나 줄이기',
          onPressed: _savingSets || part.qty <= 1 ? null : () => _putPart(setId, i, part.copyWith(qty: part.qty - 1)),
          icon: const Icon(Icons.remove_circle_outline, size: 20),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: SizedBox(width: 36, child: Text('${part.qty}개', textAlign: TextAlign.center)),
        ),
        IconButton(
          tooltip: '하나 늘리기',
          onPressed: _savingSets || part.qty >= 20 ? null : () => _putPart(setId, i, part.copyWith(qty: part.qty + 1)),
          icon: const Icon(Icons.add_circle_outline, size: 20),
        ),
        IconButton(
          tooltip: '이 구성품 빼기',
          onPressed: _savingSets
              ? null
              : () => setState(() {
                    _sets[setId] = [...?_sets[setId]]..removeAt(i);
                    _whenOpen.removeWhere((k) => k.startsWith('$setId:')); // 318차: 줄 번호가 밀리므로
                  }),
          icon: const Icon(Icons.close, size: 20, color: Colors.black45),
        ),
      ]),
    );
  }

  Widget _setBlock(String setId) {
    final item = _byId(setId);
    final parts = _sets[setId] ?? const <TossSetPart>[];
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
      decoration: BoxDecoration(border: Border.all(color: const Color(0xFFE6E8EB)), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.inventory_2_outlined, size: 18, color: _navy),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              item == null ? '포스에 없는 세트 상품이에요 ($setId) — 지워 주세요' : '${item.title}${item.price == null ? '' : ' · ${item.price}원'}',
              style: TextStyle(fontWeight: FontWeight.bold, color: item == null ? _red : Colors.black87),
            ),
          ),
          TextButton.icon(
            onPressed: _savingSets
                ? null
                : () => setState(() {
                      _sets.remove(setId);
                      _whenOpen.removeWhere((k) => k.startsWith('$setId:'));
                    }),
            style: TextButton.styleFrom(foregroundColor: _red),
            icon: const Icon(Icons.delete_outline, size: 18),
            label: const Text('세트 지우기'),
          ),
        ]),
        if (parts.isEmpty)
          const Padding(
            padding: EdgeInsets.only(left: 26, top: 4),
            child: Text('구성품이 없으면 저장할 때 빠져요.', style: TextStyle(color: Colors.black45, fontSize: 13)),
          ),
        for (var i = 0; i < parts.length; i++) _partRow(setId, i),
        TextButton.icon(
          onPressed: _savingSets || parts.length >= 20 ? null : () => setState(() => _sets[setId] = [...parts, const TossSetPart('', 1)]),
          icon: const Icon(Icons.add, size: 18),
          label: const Text('구성품 추가'),
        ),
      ]),
    );
  }

  Widget _setCard() {
    final candidates = [for (final i in _catalog) if (!_sets.containsKey(i.id)) i];
    return KeyedSubtree(key: _setCardKey, child: _setCardBody(candidates));
  }

  Widget _setCardBody(List<TossCatalogItem> candidates) {
    return _card(
      title: '세트 구성품 (재고 차감)  (${_sets.length})',
      subtitle: '토스 포스는 세트를 팔면 세트 상품 재고만 줄이고 구성품 재고는 그대로예요. '
          '세트마다 구성품을 정해 두면, 세트가 든 포스 주문(패드 주문·포스에서 직접 누른 주문 모두)에 '
          '포스 플러그인이 구성품을 0원으로 같이 넣어서 구성품 재고가 줄어요. 매출 금액은 그대로예요.\n'
          '• 토스에서 세트 상품의 재고 관리는 꺼 두세요.  • 결제 전에 세트를 빼면 0원 구성품 줄도 포스에서 같이 빼 주세요.\n'
          '• 고른 맛에 따라 다른 재고를 빼려면(예: 로제 떡볶이·매콤 떡볶이) 토스에 맛별 상품을 따로 만들고, 구성품마다 \'조건\'에서 그 옵션을 골라 주세요.',
      action: FilledButton.icon(
        onPressed: !_setsDirty || _savingSets ? null : _saveSets,
        style: FilledButton.styleFrom(backgroundColor: _navy, disabledBackgroundColor: _navy.withValues(alpha: 0.35), disabledForegroundColor: Colors.white70),
        icon: const Icon(Icons.save_outlined, size: 18),
        label: const Text('저장'),
      ),
      children: [
        if (_status['mode'] != 'live')
          const Text('실제 토스 포스에 고도리 포스 플러그인이 설치·승인돼 있어야 동작해요. (지금은 가짜 포스에 연결돼 있어요)',
              style: TextStyle(color: Colors.orange)),
        if (_catalog.isEmpty)
          const Text('포스 상품을 불러와야 세트를 정할 수 있어요.', style: TextStyle(color: Colors.black45))
        else ...[
          for (final id in _sets.keys.toList()) _setBlock(id),
          const SizedBox(height: 12),
          Row(children: [
            const Icon(Icons.add_box_outlined, size: 20, color: _navy),
            const SizedBox(width: 8),
            Expanded(
              child: InkWell(
                onTap: _savingSets || candidates.isEmpty
                    ? null
                    : () async {
                        final sug = <_Suggestion>[
                          for (final c in candidates)
                            if (RegExp('세트|콤보').hasMatch('${c.title} ${c.category}')) (value: c.id, item: c, note: '세트·콤보 상품'),
                        ].take(8).toList();
                        final v = await _pickCatalogItem(title: '세트', hint: '재고를 나눠 뺄 세트 상품을 골라 주세요', exclude: {for (final k in _sets.keys) k}, suggestions: sug);
                        if (v == null || !mounted) return;
                        setState(() => _sets[v] = [const TossSetPart('', 1)]);
                      },
                child: InputDecorator(
                  decoration: const InputDecoration(isDense: true, contentPadding: EdgeInsets.symmetric(vertical: 10), suffixIcon: Icon(Icons.search, size: 20), suffixIconConstraints: BoxConstraints(minWidth: 28, minHeight: 20)),
                  child: const Text('세트 추가 — 눌러서 포스의 세트 상품 찾기 (예: 떡볶이 닭껍질 세트)', style: TextStyle(color: Colors.black45), overflow: TextOverflow.ellipsis),
                ),
              ),
            ),
          ]),
        ],
        _bottomSave(dirty: _setsDirty, saving: _savingSets, onSave: _saveSets), // 290차
      ],
    );
  }

  // 290차: 포스로 보내지 못한 주문 지우기 (목록에서만 — 주문 기록엔 '포스 안 보냄(지움)'으로 남음)
  Future<void> _dismiss(Map f) async {
    final id = '${f['id']}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => ToolDialogShell(
        icon: Icons.delete_outline_rounded,
        title: '이 주문을 목록에서 지울까요?',
        width: 480,
        children: [
          Text('${f['room']}  ${f['time']}\n${((f['items'] as List?) ?? const []).join(', ')}', style: const TextStyle(height: 1.5, fontWeight: FontWeight.w600)),
          const ToolNotice(
            text: '포스로는 보내지 않아요. 포스에 직접 입력했거나 필요 없는 주문일 때만 지워 주세요.\n'
                '주문 기록에는 \'포스 안 보냄(지움)\'으로 남아요.',
            kind: ToolNoticeKind.warn,
          ),
        ],
        actions: [
          ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(ctx, false)),
          ToolDialogButton(label: '지우기', primary: true, onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _retrying.add(id));
    try {
      await TossPosService.dismissFailed(id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('목록에서 지웠어요.')));
      await _load();
    } on TossPosException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _retrying.remove(id));
    }
  }

  Future<void> _retry(String orderId) async {
    setState(() => _retrying.add(orderId));
    try {
      final r = await TossPosService.sendOrder(orderId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(r['state'] == 'sent' ? '포스로 보냈어요.' : '다시 실패했어요: ${r['error'] ?? ''}'),
      ));
      await _load();
    } on TossPosException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _retrying.remove(orderId));
    }
  }

  /// 355차: 이 화면 카드 최대 폭 — 오른쪽 '지금 설정' 칸과 사이가 크게 비지 않게 960 → 1240 (메뉴 연결 줄이 길어서 넓은 편이 읽기 편함)
  static const double _cardMaxWidth = 1240;

  Widget _card({required String title, String? subtitle, Widget? action, required List<Widget> children}) {
    return Container(
      constraints: const BoxConstraints(maxWidth: _cardMaxWidth),
      margin: const EdgeInsets.only(bottom: 24),
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(child: Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold))),
            ?action,
          ]),
          if (subtitle != null) ...[
            const SizedBox(height: 6),
            Text(subtitle, style: const TextStyle(color: Colors.black54, height: 1.5)),
          ],
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    );
  }

  Widget _statusCard() {
    final enabled = _status['enabled'] == true;
    final linked = _status['linked'] == true;
    final fake = _status['mode'] == 'fake';
    final (IconData icon, Color color, String text) = !enabled
        ? (Icons.block, Colors.black45, '이 매장은 토스 POS 연동을 쓰지 않아요. 쓰려면 고도리 운영자에게 요청해 주세요.')
        : !linked
            ? (Icons.link_off, Colors.orange, '아직 포스와 연결되지 않았어요. 운영자가 연결하면 여기에 표시돼요.')
            : fake
                ? (Icons.science_outlined, _toss, '가짜 포스(개발용)에 연결돼 있어요. 주문은 실제 포스가 아니라 시험용 가짜 포스로 가요.')
                : (Icons.point_of_sale, const Color(0xFF27AE60), '토스 POS에 연결돼 있어요: ${_status['merchantName'] ?? ''}');
    return _card(title: '연결 상태', children: [
      Row(children: [
        Icon(icon, color: color),
        const SizedBox(width: 12),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 15))),
      ]),
      if (enabled && linked) ...[
        const SizedBox(height: 12),
        const Text(
          '손님이 패드에서 주문하면 바로 포스에 주문이 들어가요(결제는 지금처럼 카운터 포스에서). '
          '포스의 품절은 고도리와 따로라서, 포스에서만 품절이면 그 주문은 포스로 못 가고 아래 \'보내지 못한 주문\'에 남아요.',
          style: TextStyle(color: Colors.black54, height: 1.5),
        ),
        const SizedBox(height: 8),
        // 287차: 포스 품절 따라가기 — 포스 재고 숫자가 꼬여 잘못 품절일 때 끌 수 있게
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('포스 품절을 손님 패드에 따라가기', style: TextStyle(fontWeight: FontWeight.bold)),
          subtitle: const Text(
            '켜면 포스에서 품절인 상품·옵션이 손님 패드에서도 품절로 보여요(1분마다 확인). '
            '포스 재고 숫자가 맞지 않아 잘못 품절이 되는 매장은 끄세요 — 끄면 따라온 품절 표시가 바로 풀리고, 고도리 품절은 아래 메뉴 관리에서 직접 정해요.',
            style: TextStyle(fontSize: 13, height: 1.4),
          ),
          value: _status['soldOutSync'] != false,
          onChanged: (v) async {
            try {
              final on = await TossPosService.setSoldOutSync(v);
              if (!mounted) return;
              setState(() => _status = {..._status, 'soldOutSync': on});
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(on ? '포스 품절을 따라가요.' : '포스 품절을 따라가지 않아요. (따라온 품절 표시를 풀었어요)')));
            } on TossPosException catch (e) {
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
            }
          },
        ),
        // 357차: 관리자 웹 '주문 기록' 오른쪽에 포스 계산서 칸 (토스에서 읽어 옴)
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('주문 기록에 포스 계산서 보기', style: TextStyle(fontWeight: FontWeight.bold)),
          subtitle: const Text(
            '켜면 관리자 웹 \'주문 기록\' 오른쪽 칸에 그날 포스에서 결제·취소된 계산서(직원이 포스에서 넣은 메뉴 포함)가 보여요. '
            '왼쪽은 지금처럼 패드 주문이에요. 매출은 오른쪽 \'포스 합계\'를 보세요.',
            style: TextStyle(fontSize: 13, height: 1.4),
          ),
          value: _status['posLog'] != false,
          onChanged: (v) async {
            try {
              final on = await TossPosService.setPosLog(v);
              if (StoreScope.isSet) TossPosLogPref.save(StoreScope.id, !on); // 357차: 주문 기록이 바로 맞는 칸으로
              if (!mounted) return;
              setState(() => _status = {..._status, 'posLog': on});
              ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(on ? '주문 기록에 포스 계산서를 보여 줘요.' : '주문 기록에 포스 계산서를 안 보여 줘요.')));
            } on TossPosException catch (e) {
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
            }
          },
        ),
      ],
    ]);
  }

  // 357차: '지금 설정' 연결 상태 줄 아래 — 꺼 둔 스위치들
  String? _offNote() {
    final n = [
      if (_status['soldOutSync'] == false) '포스 품절 따라가기 꺼짐',
      if (_status['posLog'] == false) '주문 기록 포스 계산서 꺼짐',
    ];
    return n.isEmpty ? null : n.join(' · ');
  }

  // 연결한 포스 상품과 다른 점 (가격, 옵션 이름, 안 고른 필수 옵션)
  String? _mismatch(_Menu m, TossCatalogItem item, TossMenuLink link) {
    final notes = <String>[];
    var fixedPrice = 0;
    for (final o in item.options) {
      for (final c in o.choices) {
        if (link.fixed[o.id] == c.id) fixedPrice += c.price;
      }
    }
    if (item.price != null && item.price! + fixedPrice != m.price) notes.add('가격 다름(포스 ${item.price! + fixedPrice}원)');
    // 279차: 골라 둔 옵션은 '기본값'이라 그 칸에도 손님 옵션이 들어갈 수 있음 · 직접 연결한 옵션은 문제 아님
    final missing = m.options
        .where((o) => _optLinkOf(m, o.group, o.name) == null && !_autoHit(item, o.name))
        .map((o) => o.name)
        .toList();
    if (missing.isNotEmpty) notes.add('포스와 이름이 다른 옵션: ${missing.join(', ')} → 아래에서 포스 옵션을 연결해 주세요 (안 하면 이 옵션을 고른 주문은 이름만 보냄)');
    final unpicked = _fixable(m, item).where((o) => !link.fixed.containsKey(o.id)).map((o) => o.title).toList();
    if (unpicked.isNotEmpty) notes.add('포스 필수 옵션의 기본값을 골라 주세요: ${unpicked.join(', ')} (손님이 이 칸 옵션을 안 고르면 이름만 보냄)');
    if (item.soldOut) notes.add('포스에서 품절');
    return notes.isEmpty ? null : notes.join(' · ');
  }

  // 필수 옵션 미리 고르기 (99차)
  Widget _fixedPicker(_Menu m, TossCatalogItem item, TossMenuLink link, TossCatalogOption o) {
    final cur = link.fixed[o.id];
    final valid = o.choices.any((c) => c.id == cur);
    return Row(children: [
      Text('${o.title} 기본값: ', style: const TextStyle(fontSize: 13, color: Colors.black54)), // 279차: 손님이 이 칸을 안 고를 때만
      const SizedBox(width: 6),
      Expanded(
        child: DropdownButton<String?>(
          isExpanded: true,
          isDense: true,
          value: valid ? cur : null,
          hint: Text(_fixable(m, item).contains(o) ? '기본값을 하나 골라 주세요' : '기본값 없음 (손님 옵션으로 정해짐)',
              style: TextStyle(fontSize: 13, color: _fixable(m, item).contains(o) ? _red : Colors.black45)),
          items: [
            if (valid) const DropdownMenuItem<String?>(value: null, child: Text('기본값 없음', style: TextStyle(fontSize: 13, color: Colors.black45))),
            for (final c in o.choices.where((c) => c.id.isNotEmpty))
              DropdownMenuItem<String?>(
                value: c.id,
                child: Text('${c.title}${c.price == 0 ? '' : ' (+${c.price}원)'}', style: const TextStyle(fontSize: 13)),
              ),
          ],
          onChanged: (v) => setState(() {
            final fixed = {...link.fixed};
            if (v == null) {
              fixed.remove(o.id);
            } else {
              fixed[o.id] = v;
            }
            _edit[m.id] = TossMenuLink(item.id, fixed).encode();
          }),
        ),
      ),
    ]);
  }

  // 279차: 고도리 옵션 하나 → 포스 옵션 선택 (또는 포스에 안 보냄)
  Widget _optPicker(_Menu m, TossCatalogItem item, ({String group, String name}) o) {
    final cur = _optLinkOf(m, o.group, o.name);
    final values = <String>{'-', for (final g in item.options) for (final c in g.choices) if (c.id.isNotEmpty) '${g.id}=${c.id}'};
    final auto = _autoHit(item, o.name);
    final swapBase = cur != null && cur.startsWith('@') ? cur.substring(1).split('!').first : '';
    final swapDisc = cur != null && cur.contains('!') ? cur.split('!').last : ''; // 285차: '' · 'all' · 금액
    final swapItem = swapBase.isEmpty ? null : _item(swapBase); // 282차
    final swapLink = swapItem == null ? null : TossMenuLink.parse(swapBase);
    final row = Row(children: [
      Flexible(
        child: Text('옵션 \'${o.group.isEmpty ? '' : '${o.group}: '}${o.name}\' → ',
            style: const TextStyle(fontSize: 13, color: Colors.black54), overflow: TextOverflow.ellipsis),
      ),
      const SizedBox(width: 6),
      Expanded(
        child: DropdownButton<String?>(
          isExpanded: true,
          isDense: true,
          value: cur != null && (values.contains(cur) || swapItem != null) ? cur : null,
          hint: Text(auto ? '자동 (이름 같은 포스 옵션)' : '연결 안 함 — 이 옵션을 고르면 이름만 보냄',
              style: TextStyle(fontSize: 13, color: auto ? Colors.black45 : Colors.orange)),
          items: [
            DropdownMenuItem<String?>(
                value: null, child: Text(auto ? '자동 (이름 같은 포스 옵션)' : '연결 안 함', style: const TextStyle(fontSize: 13, color: Colors.black45))),
            for (final g in item.options)
              for (final c in g.choices.where((c) => c.id.isNotEmpty))
                DropdownMenuItem<String?>(
                  value: '${g.id}=${c.id}',
                  child: Text('${g.title}: ${c.title}${c.price == 0 ? '' : ' (+${c.price}원)'}', style: const TextStyle(fontSize: 13)),
                ),
            const DropdownMenuItem<String?>(
                value: '-', child: Text('포스에 안 보냄 (추가 금액 없는 옵션만)', style: TextStyle(fontSize: 13))),
            if (swapItem != null)
              DropdownMenuItem<String?>(value: cur, child: Text('→ 다른 포스 상품: ${swapItem.title}', style: const TextStyle(fontSize: 13, color: _toss))),
            const DropdownMenuItem<String?>(
                value: '__swap__', child: Text('다른 포스 상품으로 보내기…', style: TextStyle(fontSize: 13))),
          ],
          onChanged: (v) {
            if (v == '__swap__') {
              _pickSwap(m, o);
              return;
            }
            setState(() {
              final k = TossOptLink.keyOf(m.id, o.group, o.name);
              _optEdit[k] = v == null ? null : TossOptLink(m.id, o.group, o.name, v);
              _touched.add(m.id);
            });
          },
        ),
      ),
    ]);
    if (swapItem == null || swapLink == null) return row;
    // 282차: 바꾼 포스 상품의 필수 옵션 기본값
    final reqs = swapItem.options.where((x) => x.required).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      row,
      for (final r in reqs)
        Padding(
          padding: const EdgeInsets.only(left: 16, top: 2),
          child: Row(children: [
            Text('${swapItem.title} · ${r.title}: ', style: const TextStyle(fontSize: 13, color: Colors.black54)),
            Expanded(
              child: DropdownButton<String?>(
                isExpanded: true,
                isDense: true,
                value: r.choices.any((c) => c.id == swapLink.fixed[r.id]) ? swapLink.fixed[r.id] : null,
                hint: const Text('기본값을 골라 주세요', style: TextStyle(fontSize: 13, color: _red)),
                items: [
                  for (final c in r.choices.where((c) => c.id.isNotEmpty))
                    DropdownMenuItem<String?>(value: c.id, child: Text('${c.title}${c.price == 0 ? '' : ' (+${c.price}원)'}', style: const TextStyle(fontSize: 13))),
                ],
                onChanged: (v) => setState(() {
                  if (v == null) return;
                  final k = TossOptLink.keyOf(m.id, o.group, o.name);
                  _optEdit[k] = TossOptLink(m.id, o.group, o.name, '@${TossMenuLink(swapItem.id, {...swapLink.fixed, r.id: v}).encode()}${swapDisc.isEmpty ? '' : '!$swapDisc'}');
                  _touched.add(m.id);
                }),
              ),
            ),
          ]),
        ),
      // 285차: 이 줄에 할인 붙이기 (예: 리뷰 이벤트 감자튀김 3,500원 − 할인 3,500원)
      Padding(
        padding: const EdgeInsets.only(left: 16, top: 2),
        child: Row(children: [
          const Text('할인: ', style: TextStyle(fontSize: 13, color: Colors.black54)),
          Expanded(
            child: DropdownButton<String>(
              isExpanded: true,
              isDense: true,
              value: swapDisc.isEmpty ? '' : (swapDisc == 'all' ? 'all' : 'amt'),
              items: [
                const DropdownMenuItem<String>(value: '', child: Text('없음', style: TextStyle(fontSize: 13))),
                const DropdownMenuItem<String>(value: 'all', child: Text('상품 값 전액 할인 (0원으로) — 포스 할인 내역에 메뉴 이름으로 찍힘', style: TextStyle(fontSize: 13))),
                DropdownMenuItem<String>(value: 'amt', child: Text(swapDisc.isNotEmpty && swapDisc != 'all' ? '금액 직접: $swapDisc원 할인' : '금액 직접 입력…', style: const TextStyle(fontSize: 13))),
              ],
              onChanged: (v) async {
                String d = v ?? '';
                if (v == 'amt') {
                  final ctrl = TextEditingController(text: swapDisc.isNotEmpty && swapDisc != 'all' ? swapDisc : '');
                  final got = await showDialog<String>(
                    context: context,
                    builder: (dc) => ToolDialogShell(
                      icon: Icons.sell_outlined,
                      title: '할인 금액 (원)',
                      width: 400,
                      children: [
                        TextField(controller: ctrl, autofocus: true, keyboardType: TextInputType.number, decoration: toolInput(hint: '예: 3500', suffix: '원')),
                      ],
                      actions: [
                        ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(dc)),
                        ToolDialogButton(label: '확인', primary: true, onPressed: () => Navigator.pop(dc, ctrl.text.trim())),
                      ],
                    ),
                  );
                  final n = int.tryParse(got ?? '');
                  if (n == null || n <= 0 || n > 9999999) return;
                  d = '$n';
                }
                if (!mounted) return;
                setState(() {
                  final k = TossOptLink.keyOf(m.id, o.group, o.name);
                  _optEdit[k] = TossOptLink(m.id, o.group, o.name, '@${TossMenuLink(swapItem.id, swapLink.fixed).encode()}${d.isEmpty ? '' : '!$d'}');
                  _touched.add(m.id);
                });
              },
            ),
          ),
        ]),
      ),
    ]);
  }

  // 282차: 이 옵션을 고르면 다른 포스 상품으로 보내기 — 상품을 고르고, 필수 옵션이 선택지 하나뿐이면 자동으로, 아니면 메인 상품에 골라 둔 것과 이름이 같은 걸로
  Future<void> _pickSwap(_Menu m, ({String group, String name}) o) async {
    final scored = [for (final i in _catalog) (_similar('${o.name} ${m.name}', i.title), i)]..sort((a, b) => b.$1.compareTo(a.$1));
    final sug = <_Suggestion>[for (final s in scored.take(4)) (value: s.$2.id, item: s.$2, note: null)];
    final picked = await showDialog<({String? value})>(
      context: context,
      builder: (_) => _PosItemPicker(menuName: '${m.name} › ${o.name}', menuPrice: m.price, catalog: _catalog, currentId: null, suggestions: sug, usedBy: const {}),
    );
    final id = picked?.value == null ? null : TossMenuLink.parse(picked!.value)?.itemId;
    final item = _item(id);
    if (item == null || !mounted) return;
    final mainLink = TossMenuLink.parse(_current(m.id));
    final mainItem = _item(_current(m.id));
    final fixed = <String, String>{};
    for (final r in item.options.where((x) => x.required)) {
      final ch = r.choices.where((c) => c.id.isNotEmpty).toList();
      if (ch.length == 1) {
        fixed[r.id] = ch.first.id;
        continue;
      }
      final mainOpt = mainItem?.options.where((x) => tossNormName(x.title) == tossNormName(r.title)).toList() ?? const [];
      for (final mo in mainOpt) {
        final mc = mo.choices.where((c) => c.id == mainLink?.fixed[mo.id]).toList();
        if (mc.isEmpty) continue;
        final hit = ch.where((c) => tossNormName(c.title) == tossNormName(mc.first.title)).toList();
        if (hit.isNotEmpty) fixed[r.id] = hit.first.id;
      }
    }
    setState(() {
      final k = TossOptLink.keyOf(m.id, o.group, o.name);
      _optEdit[k] = TossOptLink(m.id, o.group, o.name, '@${TossMenuLink(item.id, fixed).encode()}');
      _touched.add(m.id);
    });
  }

  Widget _menuRow(_Menu m) => KeyedSubtree(
        key: _rowKeys.putIfAbsent(m.id, () => GlobalKey()),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          color: _flashId == m.id ? const Color(0xFFFFE8CC) : Colors.transparent,
          child: _menuRowBody(m),
        ),
      );

  /// 317차: 연결 값의 기본값(옵션ID=선택ID) 중 포스 상품에 없는 옵션·선택의 옵션 ID들
  Set<String> _staleFixed(TossCatalogItem item, TossMenuLink link) => {
        for (final e in link.fixed.entries)
          if (!item.options.any((o) => o.id == e.key && o.choices.any((c) => c.id == e.value))) e.key,
      };

  Widget _menuRowBody(_Menu m) {
    final cur = _current(m.id);
    final item = _item(cur);
    final link = TossMenuLink.parse(cur);
    final changed = (_edit.containsKey(m.id) && _edit[m.id] != _saved[m.id]) ||
        _optEdit.entries.any((e) => e.key.startsWith('${m.id}|') && e.value?.c != _optSaved[e.key]?.c); // 279차
    final warn = item == null || link == null ? null : _mismatch(m, item, link);
    final missingItem = cur != null && item == null && _catalog.isNotEmpty;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFEEEEEE)))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 280,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(m.name, style: TextStyle(fontWeight: FontWeight.bold, color: changed ? _toss : Colors.black87)),
              Text('${m.category.isEmpty ? '카테고리 없음' : m.category} · ${m.price}원', style: const TextStyle(color: Colors.black45, fontSize: 13)),
            ]),
          ),
          const Icon(Icons.arrow_forward, size: 18, color: Colors.black26),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // 105차: 드롭다운 대신 누르면 포스 상품 고르기 창(찾기·추천·카테고리별)
              InkWell(
                onTap: _catalog.isEmpty ? null : () => _openPicker(m),
                child: InputDecorator(
                  decoration: const InputDecoration(
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(vertical: 10),
                    suffixIcon: Icon(Icons.search, size: 20),
                    suffixIconConstraints: BoxConstraints(minWidth: 28, minHeight: 20),
                  ),
                  child: item != null
                      ? Text(_itemLabel(item), overflow: TextOverflow.ellipsis)
                      : Text(missingItem ? '연결한 상품이 포스에 없어요 — 다시 골라 주세요' : '연결 안 함 (이름·가격만 보냄)',
                          overflow: TextOverflow.ellipsis, style: TextStyle(color: missingItem ? _red : Colors.black45)),
                ),
              ),
              if (item != null && link != null)
                for (final o in item.options.where((o) => o.required && (link.fixed.containsKey(o.id) || _fixable(m, item).contains(o))))
                  _fixedPicker(m, item, link, o),
              // 279차: 이름이 다른 고도리 옵션 → 포스 옵션 직접 연결
              if (item != null && link != null)
                for (final o in m.options) // 284차: 이름이 같아 자동으로 맞춰지는 옵션도 직접 바꿀 수 있게 전부 보여 줌
                  _optPicker(m, item, o),
              // 317차: 포스에서 사라진 옵션·선택이 '골라 둔 기본값'에 남아 있으면 화면엔 안 보이지만 점검 경고가 계속 남음 → 여기서 정리
              if (item != null && link != null && _staleFixed(item, link).isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    const Text('포스에서 사라진 옵션 기본값이 남아 있어요 (정리 후 저장)', style: TextStyle(color: _red, fontSize: 12.5, fontWeight: FontWeight.w600)),
                    OutlinedButton(
                      onPressed: () => setState(() {
                        final keep = {...link.fixed}..removeWhere((k, _) => _staleFixed(item, link).contains(k));
                        _edit[m.id] = TossMenuLink(item.id, keep).encode();
                        _touched.add(m.id);
                      }),
                      child: const Text('정리하기'),
                    ),
                  ]),
                ),
              if (warn != null) Text(warn, style: const TextStyle(color: Colors.orange, fontSize: 12)),
            ]),
          ),
        ],
      ),
    );
  }

  // 105차: 메뉴 한 줄의 상태 — unlinked(연결 안 함) · warn(가격 다름·옵션·품절·없는 상품) · linked(문제 없음)
  String _stateOf(_Menu m) {
    final cur = _current(m.id);
    if (cur == null) return 'unlinked';
    final item = _item(cur);
    final link = TossMenuLink.parse(cur);
    if (item == null || link == null) return _catalog.isEmpty ? 'linked' : 'warn';
    return _mismatch(m, item, link) == null ? 'linked' : 'warn';
  }

  // 105차: 추천 — 자동 연결과 같은 짝(옵션까지) 먼저, 그다음 이름이 비슷한 포스 상품(필수 옵션 이름도 봄)
  List<_Suggestion> _suggest(_Menu m) {
    final out = <_Suggestion>[];
    final g = _guess(m);
    final gi = _item(g);
    final gl = TossMenuLink.parse(g);
    if (g != null && gi != null && gl != null) {
      final picks = [
        for (final o in gi.options)
          for (final c in o.choices)
            if (gl.fixed[o.id] == c.id) c.title,
      ];
      out.add((value: g, item: gi, note: picks.isEmpty ? null : '옵션 ${picks.join(', ')} 같이 골라 둠'));
    }
    final scored = <(double, TossCatalogItem)>[];
    for (final i in _catalog) {
      if (i.id == gi?.id) continue;
      var s = _similar(m.name, i.title);
      for (final o in i.options.where((o) => o.required)) {
        for (final c in o.choices) {
          s = math.max(s, _similar(m.name, c.title) * 0.9);
        }
      }
      if (s >= 0.4) scored.add((s, i));
    }
    scored.sort((a, b) => b.$1.compareTo(a.$1));
    for (final s in scored.take(4 - out.length)) {
      out.add((value: s.$2.id, item: s.$2, note: null));
    }
    return out;
  }

  Future<void> _openPicker(_Menu m) async {
    final cur = _current(m.id);
    final curItem = _item(cur)?.id;
    final usedBy = <String, List<String>>{};
    for (final o in _menus) {
      if (o.id == m.id) continue;
      final id = _item(_current(o.id))?.id;
      if (id != null) (usedBy[id] ??= []).add(o.name);
    }
    final picked = await showDialog<({String? value})>(
      context: context,
      builder: (_) => _PosItemPicker(
        menuName: m.name,
        menuPrice: m.price,
        catalog: _catalog,
        currentId: curItem,
        suggestions: _suggest(m),
        usedBy: usedBy,
      ),
    );
    if (picked == null || !mounted) return;
    var v = picked.value;
    if (v != null && v == curItem) v = cur; // 같은 상품을 다시 고르면 미리 골라 둔 옵션은 그대로
    final itemChanged = TossMenuLink.parse(v)?.itemId != curItem;
    setState(() {
      if (itemChanged) {
        // 279차: 다른 포스 상품이면 옵션 연결(그 상품의 옵션 ID)은 지움
        for (final o in m.options) {
          final k = TossOptLink.keyOf(m.id, o.group, o.name);
          if (_optSaved.containsKey(k) || _optEdit[k] != null) _optEdit[k] = null;
        }
      }
      _edit[m.id] = v;
      _touched.add(m.id);
    });
  }

  // 105차: 위에 찾기·상태 칩, 아래에 고도리 카테고리별 묶음(누르면 접기·펴기, 연결 n/m)
  List<Widget> _menuList() {
    final states = {for (final m in _menus) m.id: _stateOf(m)};
    int count(String s) => s == 'all' ? _menus.length : states.values.where((v) => v == s).length;
    final searching = _query.trim().isNotEmpty;
    bool visible(_Menu m) =>
        (_filter == 'all' || states[m.id] == _filter || _touched.contains(m.id)) &&
        (!searching || _matches(m.name, _query) || _matches(m.category, _query));
    // 카테고리 순서 = 메뉴 관리 [카테고리 관리] 순서, 거기 없는 건 뒤에 가나다순(카테고리 없음은 맨 끝)
    final cats = [for (final c in _categoryOrder) if (_menus.any((m) => m.category == c)) c];
    final rest = {for (final m in _menus) if (!cats.contains(m.category)) m.category}.toList()
      ..sort((a, b) => a.isEmpty ? 1 : (b.isEmpty ? -1 : a.compareTo(b)));
    cats.addAll(rest);

    Widget chip(String key, String label) {
      final on = _filter == key;
      return ChoiceChip(
        label: Text('$label ${count(key)}'),
        selected: on,
        showCheckmark: false,
        selectedColor: _navy,
        labelStyle: TextStyle(color: on ? Colors.white : _navy, fontWeight: on ? FontWeight.bold : FontWeight.normal),
        onSelected: (_) => setState(() {
          _filter = key;
          _touched.clear();
        }),
      );
    }

    final out = <Widget>[
      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SizedBox(
          width: 280,
          child: TextField(
            controller: _queryCtrl,
            onChanged: (v) => setState(() => _query = v),
            decoration: InputDecoration(
              isDense: true,
              hintText: '메뉴 찾기 (초성도 돼요: ㅊㅋㄹㄸ)',
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () {
                        _queryCtrl.clear();
                        setState(() => _query = '');
                      },
                    ),
              border: const OutlineInputBorder(),
            ),
          ),
        ),
        const SizedBox(width: 4),
        chip('unlinked', '미연결'),
        chip('warn', '확인 필요'),
        chip('linked', '연결 완료'),
        chip('all', '전체'),
      ]),
      const SizedBox(height: 4),
    ];
    var shown = 0;
    for (final c in cats) {
      final all = _menus.where((m) => m.category == c).toList();
      final rows = all.where(visible).toList();
      if (rows.isEmpty) continue;
      shown += rows.length;
      final done = all.where((m) => states[m.id] != 'unlinked').length;
      final open = searching || !_collapsed.contains(c);
      out.add(InkWell(
        onTap: searching
            ? null
            : () => setState(() {
                  if (!_collapsed.remove(c)) _collapsed.add(c);
                }),
        child: Container(
          margin: const EdgeInsets.only(top: 12),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(color: const Color(0xFFF4F6F8), borderRadius: BorderRadius.circular(8)),
          child: Row(children: [
            Icon(open ? Icons.expand_more : Icons.chevron_right, size: 20, color: _navy),
            const SizedBox(width: 6),
            Text(c.isEmpty ? '카테고리 없음' : c, style: const TextStyle(fontWeight: FontWeight.bold, color: _navy)),
            const SizedBox(width: 10),
            Text('연결 $done / ${all.length}',
                style: TextStyle(fontSize: 13, color: done == all.length ? const Color(0xFF27AE60) : Colors.black45)),
            const Spacer(),
            if (rows.length != all.length) Text('${rows.length}개 보임', style: const TextStyle(fontSize: 12, color: Colors.black38)),
          ]),
        ),
      ));
      if (open) out.addAll(rows.map(_menuRow));
    }
    if (_menus.isNotEmpty && shown == 0) {
      out.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Text(
          searching
              ? '찾는 메뉴가 없어요.'
              : _filter == 'unlinked'
                  ? '연결 안 한 메뉴가 없어요 👍'
                  : _filter == 'warn'
                      ? '확인할 메뉴가 없어요 👍'
                      : '해당하는 메뉴가 없어요.',
          style: const TextStyle(color: Colors.black45),
        ),
      ));
    }
    return out;
  }

  // 113차: 포스 메뉴 가져오기 (저장 안 한 연결이 있으면 먼저 저장 — 버튼이 흐려짐)
  Future<void> _importFromPos() async {
    final linked = <String>{
      for (final v in _saved.values)
        if (TossMenuLink.parse(v)?.itemId != null) TossMenuLink.parse(v)!.itemId,
    };
    final n = await showDialog<int>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PosImportDialog(
        catalog: _catalog,
        linkedItemIds: linked,
        existingNames: {for (final m in _menus) PosImportDialog.nameKey(m.name)},
      ),
    );
    if (n == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('포스 메뉴 $n개를 가져와 연결했어요. 사진은 메뉴 관리에서 넣어 주세요.')));
    await _load();
  }

  // 121차: 포스와 다르게 된 메뉴(가격·옵션·이름)를 포스 값으로 맞추기
  Future<void> _syncFromPos() async {
    final n = await showDialog<int>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PosSyncDialog(catalog: _catalog, menuMap: _saved),
    );
    if (n == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('메뉴 $n개를 포스 값으로 고쳤어요.')));
    await _load();
  }

  Widget _menuCard() {
    final linkedCount = _menus.where((m) => _item(_current(m.id)) != null).length;
    return _card(
      title: '메뉴 연결  ($linkedCount / ${_menus.length})',
      subtitle: '고도리 메뉴마다 같은 포스 상품을 골라 주세요. 연결하면 포스 매출에 그 상품으로 잡혀요. '
          '옵션은 포스 옵션과 이름이 같아야 같이 들어가요(띄어쓰기·아이스/ICE는 같게 봐요). '
          '포스에서 한 상품에 묶인 메뉴(예: 에이드 › 자몽에이드)는 상품을 고른 뒤 아래에서 옵션을 골라 두세요.',
      action: Wrap(spacing: 8, children: [
        // 113차: 아직 연결 안 된 포스 상품을 고도리 메뉴로 만들고 바로 연결
        OutlinedButton.icon(
          onPressed: _catalog.isEmpty || _saving || _dirty ? null : _importFromPos,
          icon: const Icon(Icons.playlist_add, size: 18),
          label: const Text('포스 메뉴 가져오기'),
        ),
        // 121차: 연결된 메뉴 중 가격·옵션·이름이 포스와 다른 것 맞추기 (저장 안 한 연결이 있으면 흐려짐)
        OutlinedButton.icon(
          onPressed: _catalog.isEmpty || _saving || _dirty ? null : _syncFromPos,
          icon: const Icon(Icons.sync, size: 18),
          label: const Text('포스와 다른 메뉴 맞추기'),
        ),
        OutlinedButton.icon(
          onPressed: _catalog.isEmpty || _saving ? null : _autoMatch,
          icon: const Icon(Icons.auto_fix_high, size: 18),
          label: const Text('이름이 비슷한 것 자동 연결'),
        ),
        FilledButton.icon(
          onPressed: !_dirty || _saving ? null : _save,
          style: FilledButton.styleFrom(backgroundColor: _navy),
          icon: _saving
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.save_outlined, size: 18),
          label: const Text('저장'),
        ),
      ]),
      children: [
        if (_catalogError != null)
          Text('포스 상품을 불러오지 못했어요: $_catalogError', style: const TextStyle(color: _red))
        else if (_catalog.isEmpty)
          const Text('포스에 상품이 없거나 아직 연결 전이에요.', style: TextStyle(color: Colors.black45)),
        if (_menus.isEmpty) const Text('고도리 메뉴가 없어요.', style: TextStyle(color: Colors.black45)),
        ..._menuList(),
        _bottomSave(dirty: _dirty, saving: _saving, onSave: _save), // 290차
      ],
    );
  }

  // 290차: 칸 맨 아래에도 저장 — 위로 올라가지 않아도 저장하게, 저장 안 한 변경이 있으면 빨간 안내
  Widget _bottomSave({required bool dirty, required bool saving, required VoidCallback onSave}) {
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Row(children: [
        Expanded(
          child: dirty
              ? const Text('저장하지 않은 변경이 있어요 — 저장을 눌러야 반영돼요.', style: TextStyle(color: _red, fontSize: 13))
              : const SizedBox.shrink(),
        ),
        const SizedBox(width: 12),
        FilledButton.icon(
          onPressed: !dirty || saving ? null : onSave,
          style: FilledButton.styleFrom(backgroundColor: _navy, disabledBackgroundColor: _navy.withValues(alpha: 0.35), disabledForegroundColor: Colors.white70),
          icon: saving
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.save_outlined, size: 18),
          label: const Text('저장'),
        ),
      ]),
    );
  }

  // 113차: 포스 상품과 연결 안 된 메뉴를 받을 포스 상품 — 고르면 그 메뉴 줄이 이 상품(값 0 권장)으로 들어가고 메모에 원래 이름·옵션·값
  bool _etcBusy = false;
  Future<void> _saveEtc(String? id) async {
    if (_etcBusy) return;
    setState(() => _etcBusy = true);
    try {
      final v = await TossPosService.saveEtcItem(id);
      if (!mounted) return;
      setState(() => _status = {..._status, 'etcItemId': v});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(v == null
            ? '연결 안 된 메뉴는 다시 포스로 넘어가지 않아요(\'포스 실패\'로 남아요).'
            : '연결 안 된 메뉴는 이제 이 상품으로 포스에 들어가요.'),
      ));
    } on TossPosException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _etcBusy = false);
    }
  }

  Widget _etcCard() {
    final cur = _status['etcItemId']?.toString();
    final items = [..._catalog]..sort((a, b) {
        final za = (a.price ?? 0) == 0, zb = (b.price ?? 0) == 0;
        if (za != zb) return za ? -1 : 1; // 0원 상품 먼저
        return a.title.compareTo(b.title);
      });
    TossCatalogItem? picked;
    for (final i in _catalog) {
      if (i.id == cur) picked = i;
    }
    final missing = cur != null && picked == null;
    const none = '고르지 않음 — 연결 안 된 메뉴는 \'포스 실패\'로 남아요';
    return _card(
      title: '연결 안 된 메뉴 받기',
      subtitle: '포스 상품과 연결하지 않은 고도리 메뉴도 포스로 넘기려면, 받아 줄 포스 상품을 하나 골라 주세요.\n'
          '토스 포스에 0원짜리 \'고도리 기타\' 상품을 만들어 고르는 걸 권해요 — 그 줄 메모에 원래 메뉴 이름·옵션·값이 적혀요.\n'
          '포스는 고른 상품 값으로 계산하니, 결제 전에 직원이 포스에서 금액을 맞춰 주세요.',
      children: [
        if (_status['mode'] != 'live')
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('진짜 포스(포스 플러그인)에 연결된 매장에서만 써요.', style: TextStyle(color: Colors.black54)),
          ),
        DropdownButton<String?>(
          isExpanded: true,
          value: picked?.id,
          hint: Text(missing ? '골라 둔 상품이 포스에 없어요 — 다시 골라 주세요' : none,
              style: TextStyle(color: missing ? _red : Colors.black54)),
          items: [
            const DropdownMenuItem<String?>(value: null, child: Text(none)),
            for (final i in items)
              DropdownMenuItem<String?>(
                value: i.id,
                child: Text('${i.title} · ${i.price == null ? '-' : '${i.price}원'}${i.category.isEmpty ? '' : ' · ${i.category}'}',
                    overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: _etcBusy
              ? null
              : (v) {
                  if (v != cur) _saveEtc(v);
                },
        ),
        if (picked != null && (picked.price ?? 0) > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('고른 상품 값(${picked.price}원)이 0원이 아니에요 — 이 값이 계산서에 더해져요. 0원 상품을 권해요.',
                style: const TextStyle(color: _red)),
          ),
      ],
    );
  }

  Widget _failedCard() {
    final failed = (_status['failed'] as List?) ?? const [];
    return _card(
      title: '포스로 보내지 못한 주문 (${failed.length})',
      subtitle: '이유를 해결한 뒤(예: 포스 품절 풀기, 메뉴 연결 고치기) 다시 보내거나, 포스에 직접 입력한 뒤 삭제해 주세요.',
      children: [
        if (failed.isEmpty) const Text('없어요 👍', style: TextStyle(color: Colors.black45)),
        for (final f in failed.cast<Map>())
          Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFEEEEEE)))),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                width: 110,
                child: Text('${f['room']}  ${f['time']}', style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(((f['items'] as List?) ?? const []).join(', '), maxLines: 2, overflow: TextOverflow.ellipsis),
                  Text('${f['error'] ?? ''}', style: const TextStyle(color: _red, fontSize: 13)),
                ]),
              ),
              const SizedBox(width: 12),
              OutlinedButton(
                onPressed: _retrying.contains('${f['id']}') ? null : () => _retry('${f['id']}'),
                child: _retrying.contains('${f['id']}')
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('다시 보내기'),
              ),
              const SizedBox(width: 8),
              // 290차: 지우기 (다시 보내기·지우기 중엔 흐림)
              TextButton.icon(
                onPressed: _retrying.contains('${f['id']}') ? null : () => _dismiss(f),
                style: TextButton.styleFrom(foregroundColor: _red),
                icon: const Icon(Icons.delete_outline, size: 18),
                label: const Text('삭제'),
              ),
            ]),
          ),
      ],
    );
  }

  // 352차: 저장 안 한 변경(메뉴 연결·세트 구성품)이 있으면 다른 탭·로그아웃 전에 물어봄 — 저장하고 나가기 / 저장 안 하고 나가기 / 머물기
  Future<bool> _confirmLeave() async {
    if (!_dirty && !_setsDirty) return true;
    final parts = [if (_dirty) '메뉴 연결', if (_setsDirty) '세트 구성품'];
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => ToolDialogShell(
        icon: Icons.save_outlined,
        title: '저장하지 않은 변경이 있어요',
        width: 480,
        children: [
          Text('${parts.join(' · ')}에서 바꾼 내용을 아직 저장하지 않았어요.', style: const TextStyle(height: 1.5, fontWeight: FontWeight.w600)),
          const ToolNotice(text: '저장하지 않고 나가면 바꾼 내용이 사라져요.', kind: ToolNoticeKind.warn),
        ],
        actions: [
          ToolDialogButton(label: '머물기', onPressed: () => Navigator.pop(ctx, 'stay')),
          ToolDialogButton(label: '저장 안 하고 나가기', onPressed: () => Navigator.pop(ctx, 'discard')),
          ToolDialogButton(label: '저장하고 나가기', primary: true, onPressed: () => Navigator.pop(ctx, 'save')),
        ],
      ),
    );
    if (!mounted) return false;
    if (r == 'discard') return true;
    if (r != 'save') return false;
    if (_dirty) await _save();
    if (mounted && _setsDirty) await _saveSets();
    return mounted && !_dirty && !_setsDirty; // 저장에 실패하면(오류 안내가 뜸) 그대로 머묾
  }

  // ───────────── 351차: 사이드바 탭 + 오른쪽 '지금 설정' 칸(매장 설정과 같은 모양) ─────────────
  void _scrollTo(GlobalKey k) {
    final ctx = k.currentContext;
    if (ctx != null) Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
  }

  /// 지금 설정 한 줄 — (아이콘, 이름, 값, 값 색, 아래 안내(주황), 누르면 갈 칸)
  Widget _sumRow(IconData icon, String label, String value, GlobalKey target, {Color? color, String? note}) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _scrollTo(target),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(icon, size: 18, color: Colors.black45),
              const SizedBox(width: 10),
              Expanded(child: Text(label, style: const TextStyle(color: Colors.black87))),
              const SizedBox(width: 8),
              Flexible(
                child: Text(value,
                    textAlign: TextAlign.right,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.bold, color: color ?? _navy)),
              ),
            ]),
            if (note != null)
              Padding(
                padding: const EdgeInsets.only(left: 28, top: 4),
                child: Text(note, style: const TextStyle(fontSize: 12, color: Colors.deepOrange)),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _summaryPanel() {
    final ready = _status['enabled'] == true && _status['linked'] == true;
    final linked = _menus.where((m) => _item(_current(m.id)) != null).length;
    final etcId = _status['etcItemId']?.toString();
    TossCatalogItem? etc;
    for (final i in _catalog) {
      if (i.id == etcId) etc = i;
    }
    final failed = ((_status['failed'] as List?) ?? const []).length;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 20, 14, 14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 10),
          child: Row(children: [
            Text('지금 설정', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            SizedBox(width: 8),
            Text('누르면 이동', style: TextStyle(fontSize: 12, color: Colors.black45)),
          ]),
        ),
        const SizedBox(height: 12),
        _sumRow(Icons.link_rounded, '연결 상태', ready ? '연결됨' : (_status['enabled'] == true ? '연결 전' : '사용 안 함'), _statusKey,
            color: ready ? _navy : Colors.black45,
            note: ready ? _offNote() : null),
        if (ready) ...[
          _sumRow(Icons.restaurant_menu, '메뉴 연결', '$linked / ${_menus.length}', _menuKey,
              color: linked < _menus.length ? _red : _navy, note: _dirty ? '저장하지 않은 변경이 있어요' : null),
          _sumRow(Icons.inventory_outlined, '연결 안 된 메뉴 받기', etc?.title ?? (etcId == null ? '안 받음' : '포스에 없음'), _etcKey,
              color: etc == null && etcId != null ? _red : (etc == null ? Colors.black45 : _navy)),
          _sumRow(Icons.inventory_2_outlined, '세트 구성품', '세트 ${_sets.length}개', _setCardKey,
              note: _setsDirty ? '저장하지 않은 변경이 있어요' : null),
          _sumRow(Icons.error_outline, '포스로 못 보낸 주문', failed == 0 ? '없음' : '$failed건', _failedKey,
              color: failed > 0 ? _red : Colors.black45),
        ],
      ]),
    );
  }

  /// 좁은 화면: 제목 아래 바로가기 칩
  Widget _chipRow() {
    final ready = _status['enabled'] == true && _status['linked'] == true;
    Widget chip(IconData icon, String label, GlobalKey k, {bool warn = false}) => ActionChip(
          avatar: Icon(icon, size: 18, color: warn ? Colors.deepOrange : _navy),
          label: Text(label, style: TextStyle(fontWeight: FontWeight.w600, color: warn ? Colors.deepOrange : Colors.black87)),
          backgroundColor: Colors.white,
          side: const BorderSide(color: Colors.black12),
          shape: const StadiumBorder(),
          onPressed: () => _scrollTo(k),
        );
    final failed = ((_status['failed'] as List?) ?? const []).length;
    return Wrap(spacing: 8, runSpacing: 8, children: [
      chip(Icons.link_rounded, '연결 상태', _statusKey),
      if (ready) ...[
        chip(Icons.restaurant_menu, _dirty ? '메뉴 연결 · 저장 안 함' : '메뉴 연결', _menuKey, warn: _dirty),
        chip(Icons.inventory_outlined, '연결 안 된 메뉴 받기', _etcKey),
        chip(Icons.inventory_2_outlined, _setsDirty ? '세트 구성품 · 저장 안 함' : '세트 구성품', _setCardKey, warn: _setsDirty),
        chip(Icons.error_outline, failed > 0 ? '못 보낸 주문 $failed' : '못 보낸 주문', _failedKey, warn: failed > 0),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final ready = _status['enabled'] == true && _status['linked'] == true;
    final Widget body;
    if (_loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_error != null) {
      body = Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_error!, style: const TextStyle(color: _red)),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: _load, child: const Text('다시 시도')),
        ]),
      );
    } else {
      body = LayoutBuilder(builder: (context, c) {
        final wide = c.maxWidth >= 1100; // 매장 설정과 같은 기준
        final cards = SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(32, 0, wide ? 24 : 32, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              KeyedSubtree(key: _statusKey, child: _statusCard()),
              if (ready) TossHealthCard(onJump: _jumpTo, refresh: _healthTick, maxWidth: _cardMaxWidth), // 287차 · 317차 문제를 누르면 고칠 곳으로 이동
              if (ready) KeyedSubtree(key: _menuKey, child: _menuCard()),
              if (ready) KeyedSubtree(key: _etcKey, child: _etcCard()), // 113차
              if (ready) _setCard(), // _setCardKey는 _setCard 안
              if (ready) KeyedSubtree(key: _failedKey, child: _failedCard()),
            ],
          ),
        );
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: adminPagePadding(context, bottom: false).copyWith(bottom: wide ? 20 : 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              AdminPageHeader(
                icon: Icons.point_of_sale_rounded,
                title: '토스 POS',
                subtitle: '패드 주문을 토스 포스로 보내는 연결 · 메뉴 연결 · 세트 구성품 재고 차감',
                actions: [
                  OutlinedButton.icon(
                    onPressed: _loading ? null : _load,
                    icon: const Icon(Icons.refresh, size: 18),
                    label: const Text('새로고침'),
                  ),
                ],
              ),
              if (!wide) ...[const SizedBox(height: 16), _chipRow()],
            ]),
          ),
          Expanded(
            child: wide
                ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: cards),
                    SizedBox(
                      width: 392,
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(0, 0, 32, 32),
                        child: _summaryPanel(),
                      ),
                    ),
                  ])
                : cards,
          ),
        ]);
      });
    }
    return Scaffold(
      backgroundColor: kAdminPageBg,
      body: Row(children: [
        AdminSidebar(currentScreen: 'toss', onNavigate: (s) => AdminSidebar.go(context, s), beforeLeave: _confirmLeave), // 352차
        Expanded(child: body),
      ]),
    );
  }
}

/// 287차: 토스 연동 점검 — 서버가 고도리에서 지운 메뉴의 연결은 자동으로 정리하고, 포스에서 사라진 상품·옵션·세트는 목록으로 알려 줌.
///   문제가 없으면 아무것도 안 보임. 매장 설정(onOpen 있음)과 토스 POS 연동 화면(onOpen 없음) 위쪽에서 같이 씀
class TossHealthCard extends StatefulWidget {
  final VoidCallback? onOpen;
  /// 317차: 문제 한 줄을 누르면 (종류 'menu'·'opt'·'set', 메뉴 ID) — 토스 POS 연동 화면이면 그 줄로 이동, 매장 설정이면 그 화면을 열면서 이동
  final void Function(String kind, String menuId)? onJump;
  /// 317차: 값이 바뀌면 다시 점검 (연결을 저장·맞춘 뒤 — 예전엔 화면을 열 때 한 번만 점검해서 고쳐도 경고가 안 사라졌음)
  final int refresh;
  /// 355차: 카드 최대 폭 — 매장 설정은 960, 토스 POS 화면은 다른 카드와 같은 1240
  final double maxWidth;
  const TossHealthCard({super.key, this.onOpen, this.onJump, this.refresh = 0, this.maxWidth = 960});

  @override
  State<TossHealthCard> createState() => _TossHealthCardState();
}

class _TossHealthCardState extends State<TossHealthCard> {
  List<({String text, String kind, String menuId})> _problems = const [];
  int _pruned = 0;
  bool _catalogOk = true;

  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant TossHealthCard old) {
    super.didUpdateWidget(old);
    if (old.refresh != widget.refresh) _load(fresh: true); // 360차: 연결을 저장한 뒤엔 서버 기억 말고 새로
  }

  Future<void> _load({bool fresh = false}) async {
    // 358차: 토스 POS 연동을 켠 매장만 서버에 물어봄 — 꺼진 매장은 매장 설정을 열 때마다 헛호출(서버가 409로 거절)이 나갔음
    final f = StoreFeaturesService.last ?? await StoreFeaturesService.load();
    if (!f.tossPos) return;
    if (mounted) setState(() => _checking = true);
    try {
      final r = await TossPosService.health(fresh: fresh);
      if (!mounted) return;
      final p = (r['pruned'] as Map?) ?? const {};
      setState(() {
        _problems = [for (final x in (r['problems'] as List? ?? const [])) if (x is Map) (text: '${x['text'] ?? ''}', kind: '${x['kind'] ?? ''}', menuId: '${x['menuId'] ?? ''}')];
        _pruned = (int.tryParse('${p['menus'] ?? 0}') ?? 0) + (int.tryParse('${p['optLinks'] ?? 0}') ?? 0);
        _catalogOk = r['catalogOk'] != false;
      });
    } on TossPosException {
      // 토스 연동을 안 쓰거나 아직 연결 전 — 조용히 숨김
    } catch (_) {
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_problems.isEmpty && _pruned == 0) return const SizedBox.shrink();
    return Container(
      constraints: BoxConstraints(maxWidth: widget.maxWidth), // 355차
      margin: const EdgeInsets.only(bottom: 24),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _problems.isEmpty ? const Color(0xFFF4F6F8) : const Color(0xFFFFF8EE),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _problems.isEmpty ? const Color(0xFFE6E8EB) : Colors.orange.shade200),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(_problems.isEmpty ? Icons.cleaning_services_outlined : Icons.warning_amber_rounded, color: _problems.isEmpty ? Colors.black45 : Colors.orange.shade800),
          const SizedBox(width: 8),
          Expanded(
            child: Text(_problems.isEmpty ? '토스 연동 정리' : '토스 연동 점검 필요 (${_problems.length})',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ),
          TextButton(onPressed: _checking ? null : () => _load(fresh: true), child: Text(_checking ? '점검 중…' : '다시 점검')),
          if (widget.onOpen != null && _problems.isNotEmpty) TextButton(onPressed: widget.onOpen, child: const Text('토스 POS 연동 열기')),
        ]),
        if (_pruned > 0) ...[
          const SizedBox(height: 6),
          Text('고도리에서 지운 메뉴·옵션의 포스 연결 $_pruned개를 자동으로 정리했어요.', style: const TextStyle(fontSize: 13, color: Colors.black54)),
        ],
        if (_problems.isNotEmpty) ...[
          const SizedBox(height: 6),
          const Text('포스에서 상품이나 옵션이 바뀌거나 지워져서, 아래 연결은 이 상태로는 주문이 포스에 안 들어가거나 구성품이 안 붙어요.',
              style: TextStyle(fontSize: 13, color: Colors.black54, height: 1.4)),
          const SizedBox(height: 6),
          for (final t in _problems.take(12))
            InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: widget.onJump == null ? null : () => widget.onJump!(t.kind, t.menuId),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: Text('• ${t.text}', style: const TextStyle(fontSize: 13, height: 1.4))),
                  if (widget.onJump != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 8, top: 1),
                      child: const Text('고치러 가기 ›', style: TextStyle(fontSize: 12, color: Colors.black54)),
                    ),
                ]),
              ),
            ),
          if (_problems.length > 12) Text('… 외 ${_problems.length - 12}개', style: const TextStyle(fontSize: 13, color: Colors.black45)),
        ],
        if (!_catalogOk) const Padding(padding: EdgeInsets.only(top: 6), child: Text('포스 상품 목록을 읽지 못해 포스 쪽 점검은 건너뛰었어요.', style: TextStyle(fontSize: 12, color: Colors.orange))),
      ]),
    );
  }
}

/// 105차: 포스 상품 고르기 창 — 찾기(초성도), 추천, 포스 카테고리별 묶음, 다른 메뉴에 이미 연결된 상품 표시
///   닫으면 null, 고르면 (value: 상품ID 또는 '상품ID:옵션ID=선택ID,…'), '연결 안 함'이면 (value: null)
class _PosItemPicker extends StatefulWidget {
  final String menuName;
  final int menuPrice;
  final List<TossCatalogItem> catalog;
  final String? currentId;
  final List<_Suggestion> suggestions;
  final Map<String, List<String>> usedBy;
  final String? subtitle; // 283차: 세트 구성품 고르기에서 위 안내 문구를 바꿈
  final bool allowNone; // 283차: '연결 안 함' 줄 (세트 구성품 고르기에서는 숨김)
  const _PosItemPicker({
    required this.menuName,
    required this.menuPrice,
    required this.catalog,
    required this.currentId,
    required this.suggestions,
    required this.usedBy,
    this.subtitle,
    this.allowNone = true,
  });

  @override
  State<_PosItemPicker> createState() => _PosItemPickerState();
}

class _PosItemPickerState extends State<_PosItemPicker> {
  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  String _q = '';
  String? _cat; // 283차: 카테고리 칩
  final _catScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    _catScroll.dispose();
    super.dispose();
  }

  void _pick(String? v) => Navigator.of(context).pop((value: v));

  List<TossCatalogItem> get _hits => [
        for (final i in widget.catalog)
          if ((_cat == null || (i.category.isEmpty ? '분류 없음' : i.category) == _cat) && (_matches(i.title, _q) || _matches(i.category, _q))) i,
      ];

  Widget _header(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
        child: Text(t, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.black45)),
      );

  Widget _tile(TossCatalogItem i, {String? value, String? note}) {
    final selected = i.id == widget.currentId;
    final used = widget.usedBy[i.id];
    final sub = [
      ?note,
      if (used != null) '이미 연결: ${used.join(', ')}',
    ].join(' · ');
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      selected: selected,
      selectedColor: _toss,
      selectedTileColor: const Color(0xFFEAF2FE),
      title: Text('${i.title}${i.price == null ? '' : ' · ${i.price}원'}', style: const TextStyle(fontSize: 15)),
      subtitle: sub.isEmpty ? null : Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Colors.black45)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (i.soldOut) const Text('품절', style: TextStyle(color: _red, fontSize: 12)),
        if (selected) const Padding(padding: EdgeInsets.only(left: 8), child: Icon(Icons.check, color: _toss, size: 20)),
      ]),
      onTap: () => _pick(value ?? i.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hits = _hits;
    final searching = _q.trim().isNotEmpty;
    final groups = <String, List<TossCatalogItem>>{};
    for (final i in hits) {
      (groups[i.category.isEmpty ? '분류 없음' : i.category] ??= []).add(i);
    }
    final cats = <String>[
      for (final c in {for (final i in widget.catalog) i.category.isEmpty ? '분류 없음' : i.category}) c,
    ];
    final size = MediaQuery.sizeOf(context);
    return Dialog(
      backgroundColor: Colors.white,
      child: SizedBox(
        width: math.min(560.0, size.width - 48),
        height: size.height * 0.75,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('포스 상품 고르기', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: _navy)),
              const SizedBox(height: 4),
              Text(widget.subtitle ?? '고도리 메뉴: ${widget.menuName} · ${widget.menuPrice}원', style: const TextStyle(fontSize: 13, color: Colors.black54)),
              const SizedBox(height: 12),
              TextField(
                controller: _ctrl,
                focusNode: _focus,
                onChanged: (v) => setState(() => _q = v),
                onSubmitted: (_) {
                  final h = _hits;
                  if (h.length == 1) _pick(h.first.id);
                },
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: '포스 상품 찾기 (초성도 돼요)',
                  prefixIcon: Icon(Icons.search, size: 20),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              // 283차: 카테고리 칩 — 누르면 그 카테고리만
              // 286차: 가로 스크롤 — 마우스 끌기·터치 모두 되고(dragDevices), 아래에 스크롤 막대가 보이게. 마우스 휠은 가로로 넘김
              SizedBox(
                height: 48,
                child: Listener(
                  onPointerSignal: (e) {
                    if (e is PointerScrollEvent && _catScroll.hasClients) {
                      final to = (_catScroll.offset + e.scrollDelta.dy + e.scrollDelta.dx).clamp(0.0, _catScroll.position.maxScrollExtent);
                      _catScroll.jumpTo(to);
                    }
                  },
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(context).copyWith(dragDevices: {PointerDeviceKind.touch, PointerDeviceKind.mouse, PointerDeviceKind.trackpad, PointerDeviceKind.stylus}),
                    child: Scrollbar(
                      controller: _catScroll,
                      thumbVisibility: true,
                      child: ListView(
                        controller: _catScroll,
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.only(bottom: 12),
                        children: [
                          for (final c in <String?>[null, ...cats])
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                label: Text(c ?? '전체', style: const TextStyle(fontSize: 12)),
                                selected: _cat == c,
                                visualDensity: VisualDensity.compact,
                                onSelected: (_) => setState(() => _cat = c),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ]),
          ),
          Expanded(
            child: ListView(children: [
              if (!searching && widget.allowNone)
                ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                  selected: widget.currentId == null,
                  selectedColor: _toss,
                  selectedTileColor: const Color(0xFFEAF2FE),
                  leading: const Icon(Icons.link_off, size: 20),
                  title: const Text('연결 안 함 (이름·가격만 보냄)', style: TextStyle(fontSize: 15)),
                  onTap: () => _pick(null),
                ),
              if (!searching && _cat == null && widget.suggestions.isNotEmpty) ...[
                _header('추천 — 이름이 비슷해요'),
                for (final s in widget.suggestions) _tile(s.item, value: s.value, note: s.note),
              ],
              for (final e in groups.entries) ...[
                _header('${e.key}  ${e.value.length}'),
                for (final i in e.value) _tile(i),
              ],
              if (hits.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('찾는 포스 상품이 없어요.', style: TextStyle(color: Colors.black45)),
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 12, 8),
            child: Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('닫기')),
            ),
          ),
        ]),
      ),
    );
  }
}

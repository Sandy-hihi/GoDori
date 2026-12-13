import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:boardpad/services/admin_session.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 토스 POS 연동 (64차) — 서버 functions/src/toss-routes.js 의 /api/toss/*
///   주문 보내기(패드가 주문 직후 자동, 관리자는 '다시 보내기'), 연결 상태, 포스 상품 목록, 메뉴 연결표
/// 실패하면 [TossPosException] (화면에 그대로 보여 줄 문장)
class TossPosException implements Exception {
  final String message;
  TossPosException(this.message);
  @override
  String toString() => message;
}

/// 포스 상품 (관리자 웹 메뉴 연결 화면용)
class TossCatalogItem {
  final String id;
  final String title;
  final String category;
  final int? price;
  final bool soldOut;
  final List<TossCatalogOption> options;

  const TossCatalogItem({
    required this.id,
    required this.title,
    required this.category,
    required this.price,
    required this.soldOut,
    required this.options,
  });

  factory TossCatalogItem.fromJson(Map<String, dynamic> j) => TossCatalogItem(
        id: '${j['id']}',
        title: '${j['title'] ?? ''}',
        category: '${j['category'] ?? ''}',
        price: j['price'] is num ? (j['price'] as num).toInt() : null,
        soldOut: j['soldOut'] == true,
        options: [
          for (final o in (j['options'] as List? ?? const []))
            TossCatalogOption(
              id: '${(o as Map)['id'] ?? ''}',
              title: '${o['title'] ?? ''}',
              required: o['required'] == true,
              choices: [
                for (final c in (o['choices'] as List? ?? const []))
                  c is Map
                      ? TossCatalogChoice('${c['id'] ?? ''}', '${c['title'] ?? ''}', c['price'] is num ? (c['price'] as num).toInt() : 0)
                      : TossCatalogChoice('', '$c', 0), // 99차 전 서버
              ],
            ),
        ],
      );
}

/// 포스 상품 옵션 (99차: ID·필수 여부 — 필수 옵션은 메뉴 연결에서 미리 골라 둘 수 있음)
class TossCatalogOption {
  final String id;
  final String title;
  final bool required;
  final List<TossCatalogChoice> choices;
  const TossCatalogOption({required this.id, required this.title, required this.required, required this.choices});
}

class TossCatalogChoice {
  final String id;
  final String title;
  final int price;
  const TossCatalogChoice(this.id, this.title, this.price);
}

/// 메뉴 연결 값 (99차) — '상품ID' 또는 '상품ID:옵션ID=선택ID,…' (서버 functions/src/toss.js parseMapEntry 와 같은 모양)
class TossMenuLink {
  final String itemId;
  final Map<String, String> fixed; // 옵션ID → 선택ID
  const TossMenuLink(this.itemId, [this.fixed = const {}]);

  static TossMenuLink? parse(String? v) {
    if (v == null || v.isEmpty) return null;
    final parts = v.split(':');
    final fixed = <String, String>{};
    if (parts.length > 1) {
      for (final p in parts[1].split(',')) {
        final kv = p.split('=');
        if (kv.length == 2) fixed[kv[0]] = kv[1];
      }
    }
    return TossMenuLink(parts[0], fixed);
  }

  String encode() => fixed.isEmpty ? itemId : '$itemId:${fixed.entries.map((e) => '${e.key}=${e.value}').join(',')}';
}

/// 279차: 고도리 옵션 하나 → 포스 옵션 선택 (이름이 달라 자동으로 못 맞추는 옵션)
///   c: '포스옵션ID=선택ID' 또는 '-'(포스에 안 보냄 — 0원 옵션만). 서버 functions/src/toss.js cleanOptLinks 와 같은 규칙
class TossOptLink {
  final String m; // 고도리 메뉴 ID
  final String g; // 옵션 그룹 이름
  final String n; // 옵션 이름
  final String c;
  const TossOptLink(this.m, this.g, this.n, this.c);

  String get key => keyOf(m, g, n);
  static String keyOf(String m, String g, String n) => '$m|${tossNormName(g)}|${tossNormName(n)}';

  Map<String, dynamic> toJson() => {'m': m, 'g': g, 'n': n, 'c': c};

  static List<TossOptLink> listFrom(Object? raw) => [
        for (final e in (raw as List? ?? const []))
          if (e is Map) TossOptLink('${e['m'] ?? ''}', '${e['g'] ?? ''}', '${e['n'] ?? ''}', '${e['c'] ?? ''}'),
      ];
}

/// 세트 구성품 (103차) — entry는 메뉴 연결과 같은 모양('상품ID' 또는 '상품ID:옵션ID=선택ID,…'), qty 1~20
///   when: '' = 항상, '옵션ID=선택ID' = 세트에서 그 옵션 선택을 골랐을 때만 (예: [떡볶이] 로제 → 로제 떡볶이)
///   서버 functions/src/toss.js cleanSetMap 과 같은 규칙
class TossSetPart {
  final String entry;
  final int qty;
  final String when;
  const TossSetPart(this.entry, this.qty, [this.when = '']);

  TossSetPart copyWith({String? entry, int? qty, String? when}) => TossSetPart(entry ?? this.entry, qty ?? this.qty, when ?? this.when);

  Map<String, dynamic> toJson() => {'entry': entry, 'qty': qty, if (when.isNotEmpty) 'when': when};

  static Map<String, List<TossSetPart>> mapFrom(Object? raw) => {
        for (final e in ((raw as Map?) ?? const {}).entries)
          '${e.key}': [
            for (final p in (e.value as List? ?? const []))
              if (p is Map) TossSetPart('${p['entry'] ?? ''}', int.tryParse('${p['qty'] ?? 1}') ?? 1, '${p['when'] ?? ''}'),
          ],
      };
}

/// 이름 비교용 (서버 normName 과 같은 규칙): 띄어쓰기·대소문자·괄호 안 무시, 라뗴=라떼, 쉐이크=셰이크, 아이스=ICE
String tossNormName(String s) {
  const alias = {'아이스': 'ice', '차갑게': 'ice', '차가운': 'ice', '핫': 'hot', '따뜻하게': 'hot', '뜨겁게': 'hot', '따뜻한': 'hot'};
  final t = s
      .toLowerCase()
      .replaceAll(RegExp(r'\([^)]*\)'), '')
      .replaceAll('뗴', '떼')
      .replaceAll('쉐이크', '셰이크')
      .replaceAll(RegExp(r'\s+'), '');
  return alias[t] ?? t;
}

class TossPosService {
  static Future<Map<String, dynamic>> _call(String method, String path, {Object? body, Duration timeout = const Duration(seconds: 40)}) async {
    final token = await AdminSession.idToken();
    if (token == null) throw TossPosException('로그인이 풀렸어요. 다시 로그인해 주세요.');
    final uri = Uri.parse('${AdminSession.apiOrigin()}$path');
    final headers = {'content-type': 'application/json', 'authorization': 'Bearer $token'};
    http.Response res;
    try {
      final f = method == 'GET' ? http.get(uri, headers: headers) : http.post(uri, headers: headers, body: jsonEncode(body ?? {}));
      res = await f.timeout(timeout);
    } on TimeoutException {
      throw TossPosException('서버 응답이 늦어요. 잠시 후 다시 시도해 주세요.');
    } catch (_) {
      throw TossPosException('서버에 연결하지 못했어요. 인터넷 연결을 확인해 주세요.');
    }
    Map<String, dynamic> out = {};
    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is Map<String, dynamic>) out = decoded;
    } catch (_) {}
    if (res.statusCode != 200) {
      if (res.statusCode == 404 && out['message'] == null) {
        throw TossPosException('서버에 토스 POS 기능이 아직 배포되지 않았어요. (배포.bat 4번)');
      }
      throw TossPosException(out['message']?.toString() ?? '요청을 처리하지 못했어요. (${res.statusCode})');
    }
    return out;
  }

  /// 주문을 포스로 보내기 → 서버가 주문 문서의 tossPos 칸에 결과를 적음({state: sent|failed, error…})
  static Future<Map<String, dynamic>> sendOrder(String orderId) async {
    final r = await _call('POST', '/api/toss/send-order', body: {'orderId': orderId});
    return Map<String, dynamic>.from((r['tossPos'] as Map?) ?? const {});
  }

  /// 연결 상태: {enabled, linked, mode('fake'|'live'), merchantName, menuMap{메뉴ID: 상품ID}, failed[...]}
  static Future<Map<String, dynamic>> status() => _call('GET', '/api/toss/status');

  static Future<List<TossCatalogItem>> catalog() async {
    final r = await _call('GET', '/api/toss/catalog');
    return [for (final i in (r['items'] as List? ?? const [])) TossCatalogItem.fromJson(Map<String, dynamic>.from(i as Map))];
  }

  /// 103차: 세트 구성품 표 (포스 세트 상품 ID → 구성품) 통째로 저장. 바뀐 뒤 전체 표
  static Future<Map<String, List<TossSetPart>>> saveSetMap(Map<String, List<TossSetPart>> map) async {
    final r = await _call('POST', '/api/toss/set-map', body: {
      'map': {for (final e in map.entries) e.key: [for (final p in e.value) p.toJson()]},
    });
    return TossSetPart.mapFrom(r['setMap']);
  }

  /// 113차: 포스 상품과 연결 안 된 메뉴를 받을 포스 상품('고도리 기타' 0원 권장). null이면 지움(그 메뉴는 포스 실패)
  /// 115차: 방 현황판 비우기 → 116차 '방 비우기' — 결제 대기·주문 내역 + 진행 중 주문 완료 + 호출 확인 + 그 방 패드 처음 화면. 비운 결제 대기 수
  static Future<int> clearRoom(int room) async {
    final r = await _call('POST', '/api/toss/room-clear', body: {'room': room});
    return (r['cleared'] as num?)?.toInt() ?? 0;
  }

  static Future<String?> saveEtcItem(String? itemId) async {
    final r = await _call('POST', '/api/toss/etc-item', body: {'itemId': itemId});
    final v = r['etcItemId'];
    return v == null ? null : '$v';
  }

  /// 메뉴 연결 바꾸기 — 값이 null이면 연결 끊기. 바뀐 뒤 전체 연결표
  /// 279차: 고도리 옵션 → 포스 옵션 선택 직접 연결 (목록 통째로 저장)
  static Future<List<TossOptLink>> saveOptLinks(List<TossOptLink> links) async {
    final r = await _call('POST', '/api/toss/opt-links', body: {'links': [for (final l in links) l.toJson()]});
    return TossOptLink.listFrom(r['optLinks']);
  }

  /// 290차: 포스로 보내지 못한 주문을 목록에서 지우기 (주문 기록은 그대로, 포스로는 안 보냄)
  static Future<void> dismissFailed(String orderId) async {
    await _call('POST', '/api/toss/dismiss-failed', body: {'orderId': orderId});
  }

  /// 287차: 포스 품절 → 고도리 따라가기 켜기·끄기 (끄면 따라온 품절 표시도 풀림)
  static Future<bool> setSoldOutSync(bool on) async {
    final r = await _call('POST', '/api/toss/sold-out-sync', body: {'on': on});
    return r['soldOutSync'] == true;
  }

  /// 357차: 주문 기록 오른쪽 '포스 계산서' 칸 켜고 끄기 (기본 켜짐)
  static Future<bool> setPosLog(bool on) async {
    final r = await _call('POST', '/api/toss/pos-log', body: {'on': on});
    return r['posLog'] == true;
  }

  /// 287차: 연결 점검 — 지운 메뉴의 연결은 서버가 자동으로 정리, 포스에서 사라진 상품·옵션은 problems 로
  ///   360차: 서버가 60초 기억 — fresh: true면 새로 점검(화면의 [다시 점검]·연결을 저장한 뒤)
  static Future<Map<String, dynamic>> health({bool fresh = false}) => _call('GET', fresh ? '/api/toss/health?fresh=1' : '/api/toss/health');

  static Future<Map<String, String>> saveMenuMap(Map<String, String?> map) async {
    final r = await _call('POST', '/api/toss/menu-map', body: {'map': map});
    return {for (final e in ((r['menuMap'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'};
  }

  /// 356차: 관리자 웹 '주문 기록' [포스 계산서도 보기] — 그 기간 포스 주문(완료·취소)을 토스에서 읽음 (서버가 30초 기억)
  ///   기간은 '결제가 마지막으로 바뀐 시각' 기준 (토스 문서)
  static Future<TossPosOrders> posOrders(DateTime fromUtc, DateTime toUtc) async {
    final q = 'from=${Uri.encodeQueryComponent(fromUtc.toUtc().toIso8601String())}'
        '&to=${Uri.encodeQueryComponent(toUtc.toUtc().toIso8601String())}';
    // 362차: CSV(긴 기간)는 토스에서 여러 쪽을 차례로 읽어 오래 걸릴 수 있어 90초까지 기다림 (서버 함수 제한 120초)
    final long = toUtc.difference(fromUtc) > const Duration(days: 2);
    final r = await _call('GET', '/api/toss/pos-orders?$q', timeout: Duration(seconds: long ? 90 : 40));
    return TossPosOrders.fromJson(r);
  }
}

/// 356차: 포스 계산서 (토스 주문 한 건 — 직원이 포스에서 넣은 줄 + 패드 주문 줄이 섞일 수 있음)
class TossPosOrders {
  final String mode; // 'live' | 'fake'
  final bool more; // 너무 많아 다 못 읽음
  final List<TossPosOrder> orders;
  final bool off; // 357차: 토스 POS 탭에서 '주문 기록에 포스 계산서 보기'를 꺼 둠
  const TossPosOrders(this.mode, this.more, this.orders, {this.off = false});

  factory TossPosOrders.fromJson(Map<String, dynamic> j) => TossPosOrders(
        '${j['mode'] ?? ''}',
        j['more'] == true,
        [for (final o in (j['orders'] as List? ?? const [])) if (o is Map) TossPosOrder.fromJson(Map<String, dynamic>.from(o))],
        off: j['off'] == true,
      );
}

class TossPosOrder {
  final String id;
  final String state; // COMPLETED | CANCELLED | …
  final String number; // 포스 주문 번호 (없을 수 있음)
  final bool godori; // 고도리가 만든 주문(패드 주문으로 시작한 계산서)
  final DateTime? at; // 결제 완료(취소) 시각
  final DateTime? createdAt; // 365차: 포스에 주문이 처음 들어간(입력) 시각 — 주문 기록 날짜·매출은 이 시각 기준
  final int total;
  final int discount;
  final List<TossPosLine> lines;
  const TossPosOrder({
    required this.id,
    required this.state,
    required this.number,
    required this.godori,
    required this.at,
    this.createdAt,
    required this.total,
    required this.discount,
    required this.lines,
  });

  /// 365차: 날짜를 가를 때 쓰는 시각 — 입력 시각(없으면 결제 시각)
  DateTime? get enteredAt => createdAt ?? at;

  bool get cancelled => state == 'CANCELLED';

  static int _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;

  factory TossPosOrder.fromJson(Map<String, dynamic> j) => TossPosOrder(
        id: '${j['id'] ?? ''}',
        state: '${j['state'] ?? ''}',
        number: '${j['number'] ?? ''}',
        godori: j['godori'] == true,
        at: DateTime.tryParse('${j['at'] ?? ''}'),
        createdAt: DateTime.tryParse('${j['createdAt'] ?? ''}'),
        total: _int(j['total']),
        discount: _int(j['discount']),
        lines: [for (final l in (j['lines'] as List? ?? const [])) if (l is Map) TossPosLine.fromJson(Map<String, dynamic>.from(l))],
      );
}

class TossPosLine {
  final String name;
  final int qty;
  final List<String> options;
  final int amount; // 할인 전 (단가 + 옵션) × 수량
  const TossPosLine(this.name, this.qty, this.options, this.amount);

  factory TossPosLine.fromJson(Map<String, dynamic> j) => TossPosLine(
        '${j['name'] ?? ''}',
        TossPosOrder._int(j['qty']),
        [for (final o in (j['options'] as List? ?? const [])) '$o'],
        TossPosOrder._int(j['amount']),
      );
}

/// 357차: '주문 기록에 포스 계산서 보기'(토스 POS 탭 스위치)를 이 브라우저에 기억 — 주문 기록을 열 때 서버 답을 기다리지 않고
///   바로 한 칸/두 칸을 정해 '오른쪽 칸이 잠깐 보였다 사라짐'을 막음. 서버 답·스위치를 바꿀 때 고침. 서버 읽기는 늘지 않음
class TossPosLogPref {
  static final Map<String, bool> _mem = {}; // 매장 → 꺼짐(true)
  static String _key(String store) => 'godori.posLogOff.$store';

  /// 이번 실행에서 이미 아는 값 (없으면 null)
  static bool? peek(String store) => _mem[store];

  /// 브라우저에 기억한 값 (처음이면 null)
  static Future<bool?> load(String store) async {
    final hit = _mem[store];
    if (hit != null) return hit;
    try {
      final v = (await SharedPreferences.getInstance()).getBool(_key(store));
      if (v != null) _mem.putIfAbsent(store, () => v); // 기다리는 사이 save가 넣은 새 값은 덮지 않음
      return _mem[store] ?? v;
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(String store, bool off) async {
    if (_mem[store] == off) return;
    _mem[store] = off;
    try {
      await (await SharedPreferences.getInstance()).setBool(_key(store), off);
    } catch (_) {}
  }
}

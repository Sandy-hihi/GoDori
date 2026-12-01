import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'admin_session.dart';
import 'store_scope.dart';
import 'usage_meter.dart';

/// 197차: 인기 보드게임 순위 — 손님 패드 홈 '인기 보드게임' 위젯 (예전 포털 실시간 검색어처럼 1~10위가 돌아감)
///
/// - 자동 순위: 서버(functions/src/popular.js)가 매시간 최근 30일 상세 열람(1점)·검색해서 연 것(+2점)·룰 영상 재생(3점)으로
///   계산해 settings/popularGames 에 둠 → [PopularRankService.load]가 30분에 한 번만 읽음(문서 1개)
/// - 고정 순위: 관리자 웹 홈 화면 꾸미기 → 위젯 설정 options.pins [{rank, gameId}] — 그 자리는 고정, 나머지는 자동으로 채움
/// - ▲▼·NEW: 서버가 날짜가 바뀔 때 옮겨 둔 '어제 순위'(yesterday)와 비교 (고정 칸은 표시 안 함)

const int kPopularSize = 10;

/// 서버가 계산한 자동 순위
class PopularAuto {
  final List<String> ids; // 점수 높은 순 (최대 20)
  final List<String> yesterday;
  final String? date;
  final Map<String, Map<String, num>> stats; // 관리자 화면용: id → {score, views, searches, plays}
  const PopularAuto({this.ids = const [], this.yesterday = const [], this.date, this.stats = const {}});

  static PopularAuto fromDoc(Map<String, dynamic>? d) {
    if (d == null) return const PopularAuto();
    final ids = <String>[];
    final stats = <String, Map<String, num>>{};
    for (final it in d['items'] is List ? d['items'] as List : const []) {
      if (it is! Map) continue;
      final id = (it['id'] ?? '').toString();
      if (id.isEmpty || ids.contains(id)) continue;
      ids.add(id);
      stats[id] = {
        for (final k in const ['score', 'views', 'searches', 'plays'])
          k: it[k] is num ? it[k] as num : 0,
      };
    }
    final y = d['yesterday'] is List ? [for (final v in d['yesterday'] as List) v.toString()] : <String>[];
    return PopularAuto(ids: ids, yesterday: y, date: d['date']?.toString(), stats: stats);
  }
}

/// 관리자가 고정한 순위 하나
class PopularPin {
  final int rank; // 1~10
  final String gameId;
  const PopularPin(this.rank, this.gameId);

  Map<String, dynamic> toJson() => {'rank': rank, 'gameId': gameId};
}

/// options.pins → 고정 순위 (1~10, 같은 순위·같은 게임이 겹치면 앞의 것만)
List<PopularPin> popularPinsOf(Map<String, dynamic> options) {
  final raw = options['pins'];
  if (raw is! List) return const [];
  final out = <PopularPin>[];
  final ranks = <int>{};
  final games = <String>{};
  for (final p in raw) {
    if (p is! Map) continue;
    final r = p['rank'] is num ? (p['rank'] as num).toInt() : int.tryParse('${p['rank']}');
    final id = (p['gameId'] ?? '').toString();
    if (r == null || r < 1 || r > kPopularSize || id.isEmpty) continue;
    if (!ranks.add(r) || !games.add(id)) continue;
    out.add(PopularPin(r, id));
  }
  out.sort((a, b) => a.rank.compareTo(b.rank));
  return out;
}

/// 보여 줄 순위 한 줄
class PopularEntry {
  final int rank;
  final String gameId;
  final bool pinned;
  final int? change; // +n 올라감 · -n 내려감 · 0 그대로 · null 표시 안 함(고정 칸·어제 순위 없음·NEW)
  final bool isNew; // 어제 순위에 없던 게임
  const PopularEntry({required this.rank, required this.gameId, this.pinned = false, this.change, this.isNew = false});
}

/// 고정 순위 + 자동 순위 → 1~10위. exists = 지금 매장에 있는 게임인지(없으면 건너뜀)
/// 칸이 다 안 차면(게임이 적음) 빈 칸 없이 앞으로 당겨 번호를 다시 매김
List<PopularEntry> buildPopularRanks({
  required PopularAuto auto,
  required List<PopularPin> pins,
  required bool Function(String id) exists,
  int size = kPopularSize,
}) {
  final slots = List<String?>.filled(size, null);
  final pinnedIds = <String>{};
  for (final p in pins) {
    if (p.rank > size || !exists(p.gameId) || pinnedIds.contains(p.gameId)) continue;
    slots[p.rank - 1] = p.gameId;
    pinnedIds.add(p.gameId);
  }
  final queue = [for (final id in auto.ids) if (!pinnedIds.contains(id) && exists(id)) id];
  var q = 0;
  for (var i = 0; i < size && q < queue.length; i++) {
    if (slots[i] == null) slots[i] = queue[q++];
  }
  final out = <PopularEntry>[];
  for (final id in slots) {
    if (id == null) continue;
    final rank = out.length + 1;
    final pinned = pinnedIds.contains(id);
    int? change;
    var isNew = false;
    if (!pinned && auto.yesterday.isNotEmpty) {
      final before = auto.yesterday.indexOf(id);
      if (before < 0) {
        isNew = true;
      } else {
        change = (before + 1) - rank;
      }
    }
    out.add(PopularEntry(rank: rank, gameId: id, pinned: pinned, change: change, isNew: isNew));
  }
  return out;
}

class PopularRankService {
  static final ValueNotifier<PopularAuto?> current = ValueNotifier(null);
  static String? _store;
  static DateTime? _at;
  static Future<PopularAuto>? _loading;
  static const _maxAge = Duration(minutes: 30);

  /// 자동 순위 (30분 안에 읽었으면 다시 안 읽음). 못 읽으면 빈 순위
  static Future<PopularAuto> load({bool force = false}) {
    if (!StoreScope.isSet) return Future.value(const PopularAuto());
    final store = StoreScope.id;
    final fresh = _store == store && _at != null && DateTime.now().difference(_at!) < _maxAge;
    if (!force && fresh && current.value != null) return Future.value(current.value!);
    return _loading ??= _fetch(store).whenComplete(() => _loading = null);
  }

  static Future<PopularAuto> _fetch(String store) async {
    try {
      final snap = await StoreScope.col('settings').doc('popularGames').get();
      if (!snap.metadata.isFromCache) UsageMeter.addReads(1);
      final auto = PopularAuto.fromDoc(snap.data());
      if (StoreScope.isSet && StoreScope.id == store) {
        _store = store;
        _at = DateTime.now();
        current.value = auto;
      }
      return auto;
    } catch (e) {
      debugPrint('인기 순위를 못 읽음: $e');
      return current.value ?? const PopularAuto();
    }
  }

  /// 관리자 웹 [지금 다시 계산] — 서버가 바로 계산해서 저장한 순위를 돌려줌
  static Future<PopularAuto> refreshNow() async {
    final token = await AdminSession.idToken();
    if (token == null) throw Exception('로그인이 필요해요.');
    final res = await http
        .post(
          Uri.parse('${AdminSession.apiOrigin()}/api/popular/refresh'),
          headers: {'content-type': 'application/json', 'authorization': 'Bearer $token'},
          body: '{}',
        )
        .timeout(const Duration(seconds: 60));
    final body = jsonDecode(utf8.decode(res.bodyBytes));
    if (res.statusCode != 200) {
      throw Exception(body is Map && body['message'] != null ? body['message'] : '다시 계산하지 못했어요 (${res.statusCode})');
    }
    final auto = PopularAuto.fromDoc(body is Map<String, dynamic> ? body : null);
    _store = StoreScope.isSet ? StoreScope.id : null;
    _at = DateTime.now();
    current.value = auto;
    return auto;
  }
}

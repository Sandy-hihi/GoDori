import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'package:boardpad/services/admin_session.dart';

/// 159차: 게임 영어 이름 + 자세한 설명(AI 요약) + 설명 번역 — 서버 functions/src/game-info.js POST /api/games/info
/// 관리자 웹 '보드게임 관리'의 [영어 이름·설명 채우기](10개씩 나눠 부름), 게임 추가·수정 뒤(그 게임 하나)
class GameInfoResult {
  final String id;
  final String title;
  final String name; // filled | had | notFound | skipped
  final String summary; // filled | had | noBgg | noAi | failed | skipped
  final bool translated;
  final String reason; // 163차: AI 실패 이유 (없으면 '')
  final bool aiBlocked; // 215차: 크레딧이 없거나 키가 막혀 AI를 못 씀 (다시 불러도 실패)
  const GameInfoResult(this.id, this.title, this.name, this.summary, this.translated, [this.reason = '', this.aiBlocked = false]);

  factory GameInfoResult.fromJson(Map<String, dynamic> j) => GameInfoResult(
        '${j['id'] ?? ''}',
        '${j['title'] ?? ''}',
        '${j['name'] ?? 'skipped'}',
        '${j['summary'] ?? 'skipped'}',
        j['translated'] == true,
        '${j['reason'] ?? ''}',
        j['aiBlocked'] == true,
      );
}

class GameInfoException implements Exception {
  final String message;
  GameInfoException(this.message);
  @override
  String toString() => message;
}

class GameInfoService {
  static const int batchSize = 10; // 서버 한 번 최대 (game-info.js MAX_IDS)

  /// 게임 몇 개(최대 10개) 채우기. names/summaries를 false로 주면 번역만
  /// 370차: sources — {게임 id: 붙여넣은 자료} BGG에 없는 게임을 그 글만으로 씀(서버 game-info.js)
  /// 370차: includeManual(사장님이 쓴 설명도 덮어씀)·renewName(영어 이름도 BGG에서 다시) — [게임 골라서 다시 쓰기]용
  static Future<List<GameInfoResult>> fill(List<String> ids,
      {bool names = true,
      bool summaries = true,
      bool force = false,
      bool skipMissed = false,
      bool includeManual = false,
      bool renewName = false,
      Map<String, String>? sources}) async {
    final token = await AdminSession.idToken();
    if (token == null) throw GameInfoException('관리자 로그인이 필요해요. 다시 로그인해 주세요.');
    final res = await http
        .post(
          Uri.parse('${AdminSession.apiOrigin()}/api/games/info'),
          headers: {'content-type': 'application/json', 'authorization': 'Bearer $token'},
          // 205차: skipMissed — 예전에 BGG에서 못 찾은 게임은 서버가 다시 묻지 않음(game-info.js infoMiss)
          body: jsonEncode({'gameIds': ids, 'names': names, 'summaries': summaries, 'force': force, 'skipMissed': skipMissed, 'includeManual': includeManual, 'renewName': renewName, if (sources != null && sources.isNotEmpty) 'sources': sources}),
        )
        .timeout(const Duration(seconds: 90));
    final body = utf8.decode(res.bodyBytes);
    Map<String, dynamic> j = {};
    try {
      j = Map<String, dynamic>.from(jsonDecode(body) as Map);
    } catch (_) {}
    if (res.statusCode != 200) {
      throw GameInfoException((j['message'] ?? '게임 정보를 채우지 못했어요. (${res.statusCode})').toString());
    }
    return [
      for (final r in (j['results'] as List? ?? const []))
        if (r is Map) GameInfoResult.fromJson(Map<String, dynamic>.from(r)),
    ];
  }

  /// 168차: 상세 화면 고화질 사진(BGG 원본 주소 → imageHd) — 최대 hdBatchSize개. 결과: 게임 id → filled|had|noBgg|noImage
  static const int hdBatchSize = 40; // 서버 game-info.js HD_MAX_IDS
  static Future<Map<String, String>> hdImages(List<String> ids, {bool force = false}) async {
    final token = await AdminSession.idToken();
    if (token == null) throw GameInfoException('관리자 로그인이 필요해요. 다시 로그인해 주세요.');
    final res = await http
        .post(
          Uri.parse('${AdminSession.apiOrigin()}/api/games/hd-images'),
          headers: {'content-type': 'application/json', 'authorization': 'Bearer $token'},
          body: jsonEncode({'gameIds': ids, 'force': force}),
        )
        .timeout(const Duration(seconds: 60));
    Map<String, dynamic> j = {};
    try {
      j = Map<String, dynamic>.from(jsonDecode(utf8.decode(res.bodyBytes)) as Map);
    } catch (_) {}
    if (res.statusCode != 200) {
      throw GameInfoException((j['message'] ?? '고화질 사진을 받지 못했어요. (${res.statusCode})').toString());
    }
    return {
      for (final r in (j['results'] as List? ?? const []))
        if (r is Map) '${r['id']}': '${r['status'] ?? ''}',
    };
  }

  /// 저장한 뒤 조용히 (기다리지 않음, 실패해도 저장은 그대로 — 다음에 [영어 이름·설명 채우기]로 다시)
  static void kick(String id, {bool names = true, bool summaries = true}) {
    fill([id], names: names, summaries: summaries).then(
      (r) => debugPrint('게임 정보 채우기: ${r.map((x) => '${x.title} ${x.name}/${x.summary}/${x.translated}').join(', ')}'),
      onError: (Object e) => debugPrint('게임 정보 채우기 실패(나중에 다시): $e'),
    );
  }
}

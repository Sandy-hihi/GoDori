import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'admin_session.dart';
import 'r2_upload.dart';

/// 룰 설명 영상 (Cloudflare R2 저장소) — 서버 코드: functions/src/video.js
///
/// 영상 파일은 R2 버킷에 있고 공개되어 있지 않음. 서버가 몇 시간짜리 임시 주소를 만들어 줌.
///  - 관리자 웹: 올리기 주소 받기 → R2로 직접 PUT(진행률) → 서버에 확인 요청(게임 문서에 기록)
///  - 손님 패드: 재생 주소 받기(1080p·720p) → video_player로 재생
/// Firestore games/{id}.ruleVideo = { q1080: {key, sizeBytes, width, height, fps, durationSec, ...}, q720: {...} }
class RuleVideoException implements Exception {
  final String message;
  final String? code; // R2_NOT_CONNECTED, NO_VIDEO 등
  RuleVideoException(this.message, [this.code]);
  @override
  String toString() => message;
}

/// 157차: 룰 영상 목차 하나 (재생바에 표시, 누르면 그 시간으로)
/// 서버 저장 모양 { t: 초, title: 한국어 제목, tr: { en, zh, ja } } — tr은 저장할 때 서버가 자동 번역
class RuleVideoChapter {
  final Duration at;
  final String title;
  final Map<String, String> tr;
  const RuleVideoChapter(this.at, this.title, [this.tr = const {}]);

  /// 손님이 고른 언어의 제목 (번역이 없으면 한국어)
  String label(String code) {
    final v = tr[code];
    return v != null && v.isNotEmpty ? v : title;
  }

  static List<RuleVideoChapter> listFrom(dynamic v) {
    if (v is! List) return const [];
    final out = <RuleVideoChapter>[];
    for (final c in v) {
      if (c is! Map) continue;
      final t = c['t'];
      final title = (c['title'] ?? '').toString().trim();
      if (t is! num || t < 0 || title.isEmpty) continue;
      final tr = <String, String>{};
      final m = c['tr'];
      if (m is Map) {
        for (final e in m.entries) {
          if (e.value is String && (e.value as String).isNotEmpty) tr[e.key.toString()] = e.value as String;
        }
      }
      out.add(RuleVideoChapter(Duration(milliseconds: (t * 1000).round()), title, tr));
    }
    out.sort((a, b) => a.at.compareTo(b.at));
    return out;
  }

  /// '1:05', 한 시간 넘으면 '1:02:03'
  static String fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes % 60;
    final s = d.inSeconds % 60;
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '${d.inMinutes}:$ss';
  }

  /// 목차 글 → 저장할 목록. 한 줄에 하나: "0:00 준비하기", "1:25 - 게임 진행", "1:02:03 점수 계산"
  /// (유튜브 설명란 목차와 같은 모양). 빈 줄·'#'로 시작하는 줄은 건너뜀. errors가 비어야 저장
  /// 166차: 렌더할 때 만들어지는 <게임>_챕터.txt 그대로 (맨 앞 BOM 무시). 시간 순서가 뒤바뀌면 정렬하지 않고 오류
  static ({List<Map<String, dynamic>> chapters, List<String> errors}) parseText(String text) {
    final chapters = <Map<String, dynamic>>[];
    final errors = <String>[];
    final re = RegExp(r'^\[?(\d{1,2}(?::\d{1,2}){1,2})\]?\s*[-–—·.:)|]?\s*(.*)$');
    final lines = (text.startsWith('\uFEFF') ? text.substring(1) : text).split(RegExp(r'\r?\n'));
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final m = re.firstMatch(line);
      if (m == null) {
        errors.add('${i + 1}번째 줄: 맨 앞에 시간(예: 1:25)을 적어 주세요.');
        continue;
      }
      final parts = m.group(1)!.split(':').map(int.parse).toList();
      if (parts.skip(1).any((n) => n > 59)) {
        errors.add('${i + 1}번째 줄: 분·초는 59까지예요.');
        continue;
      }
      final sec = parts.length == 3 ? parts[0] * 3600 + parts[1] * 60 + parts[2] : parts[0] * 60 + parts[1];
      final title = m.group(2)!.trim();
      if (title.isEmpty) {
        errors.add('${i + 1}번째 줄: 시간 뒤에 제목을 적어 주세요.');
        continue;
      }
      if (title.length > 40) {
        errors.add('${i + 1}번째 줄: 제목은 40자까지예요.');
        continue;
      }
      if (chapters.isNotEmpty) {
        final prev = chapters.last['t'] as int;
        if (sec == prev) {
          errors.add('${i + 1}번째 줄: 앞 줄과 시간(${fmt(Duration(seconds: sec))})이 같아요.');
          continue;
        }
        if (sec < prev) {
          errors.add('${i + 1}번째 줄: 앞 줄(${fmt(Duration(seconds: prev))})보다 시간이 빨라요. 시간 순서대로 적어 주세요.');
          continue;
        }
      }
      chapters.add({'t': sec, 'title': title});
    }
    if (chapters.length > 30) errors.add('목차는 30개까지 넣을 수 있어요.');
    return (chapters: chapters, errors: errors);
  }

  /// 저장된 목차 → 고치기 창에 넣을 글
  static String toText(List<RuleVideoChapter> list) =>
      list.map((c) => '${fmt(c.at)} ${c.title}').join('\n');
}

/// 188차: 외국어 자막 한 줄 (WebVTT — tools/rule_video_subtitles.mjs가 만들고 서버가 R2에 둠)
class SubtitleCue {
  final Duration start;
  final Duration end;
  final String text;
  /// 영상에 박힌 한국어 자막 바를 덮을 폭 — 한국어 글자 폭 합(em, 1 = 한글 한 글자). 모르면 null(가장 넓게 덮음)
  final double? koEm;
  const SubtitleCue(this.start, this.end, this.text, {this.koEm});

  /// WebVTT 글 → 자막 줄들 (시간 순). 식별자 줄 '<번호> ko=<em>'에서 한국어 폭을 읽음
  static List<SubtitleCue> parseVtt(String text) {
    final out = <SubtitleCue>[];
    final t = text.replaceFirst('\uFEFF', '').replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final time = RegExp(r'^(?:(\d+):)?(\d{2}):(\d{2})[.,](\d{3})\s+-->\s+(?:(\d+):)?(\d{2}):(\d{2})[.,](\d{3})');
    Duration d(String? h, String m, String sec, String ms) => Duration(
        hours: int.parse(h ?? '0'), minutes: int.parse(m), seconds: int.parse(sec), milliseconds: int.parse(ms));
    for (final block in t.split(RegExp(r'\n\s*\n'))) {
      final lines = block.split('\n').map((l) => l.trimRight()).where((l) => l.isNotEmpty).toList();
      final i = lines.indexWhere((l) => l.contains('-->'));
      if (i < 0) continue;
      final m = time.firstMatch(lines[i].trim());
      if (m == null) continue;
      final body = lines.sublist(i + 1).join('\n').trim();
      if (body.isEmpty) continue;
      double? ko;
      if (i > 0) {
        final km = RegExp(r'ko=([\d.]+)').firstMatch(lines[i - 1]);
        if (km != null) ko = double.tryParse(km.group(1)!);
      }
      out.add(SubtitleCue(d(m.group(1), m.group(2)!, m.group(3)!, m.group(4)!), d(m.group(5), m.group(6)!, m.group(7)!, m.group(8)!),
          body, koEm: ko));
    }
    out.sort((a, b) => a.start.compareTo(b.start));
    return out;
  }

  /// 지금 위치의 자막 (없으면 null)
  static SubtitleCue? at(List<SubtitleCue> cues, Duration pos) {
    var lo = 0, hi = cues.length - 1, found = -1;
    while (lo <= hi) { // pos 이전에 시작한 마지막 줄
      final mid = (lo + hi) >> 1;
      if (cues[mid].start <= pos) {
        found = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    if (found < 0) return null;
    final c = cues[found];
    return pos < c.end ? c : null;
  }
}

/// 재생 주소 묶음
class RuleVideoUrls {
  final Map<String, String> urls; // '1080' / '720' → 주소
  /// 146차: 매장 인트로 영상 주소 (운영자가 올린 3~10초 영상, 없으면 null) — 룰 영상 앞에 먼저 틂
  final String? introUrl;
  /// 157차: 목차 (없으면 빈 목록)
  final List<RuleVideoChapter> chapters;
  /// 188차: 외국어 자막 주소 'en'·'zh'·'ja' → 주소 (없으면 빈 맵)
  final Map<String, String> subtitles;
  RuleVideoUrls(this.urls, {this.introUrl, this.chapters = const [], this.subtitles = const {}});
  bool has(String q) => urls.containsKey(q);
}

class RuleVideoService {
  static const List<String> qualities = ['1080', '720'];

  /// 저장소에 올라간 영상 정보 (없으면 빈 맵). 키: '1080', '720'
  static Map<String, Map<String, dynamic>> videosOf(Map<String, dynamic> game) {
    final rv = game['ruleVideo'];
    final out = <String, Map<String, dynamic>>{};
    if (rv is Map) {
      for (final q in qualities) {
        final v = rv['q$q'];
        if (v is Map && (v['key'] ?? '').toString().isNotEmpty) out[q] = Map<String, dynamic>.from(v);
      }
    }
    return out;
  }

  static bool hasVideo(Map<String, dynamic> game) => videosOf(game).isNotEmpty;

  /// 157차: 매장 영상의 목차 (games.ruleVideo.chapters)
  static List<RuleVideoChapter> chaptersOf(Map<String, dynamic> game) {
    final rv = game['ruleVideo'];
    return rv is Map ? RuleVideoChapter.listFrom(rv['chapters']) : const [];
  }

  static String _origin() {
    final base = Uri.base;
    final isHttp = base.scheme == 'http' || base.scheme == 'https';
    final isLocal = base.host == 'localhost' || base.host == '127.0.0.1';
    if (isHttp && !isLocal) return base.origin;
    return AdminSession.deployedOrigin;
  }

  static Future<Map<String, dynamic>> _call(String method, String path, {Map<String, String>? query, Object? body}) async {
    final token = await AdminSession.idToken();
    final headers = {
      if (token != null) 'authorization': 'Bearer $token',
      'content-type': 'application/json',
    };
    var uri = Uri.parse('${_origin()}$path');
    if (query != null) uri = uri.replace(queryParameters: query);
    http.Response res;
    try {
      final f = method == 'GET' ? http.get(uri, headers: headers) : http.post(uri, headers: headers, body: jsonEncode(body ?? {}));
      res = await f.timeout(const Duration(seconds: 30));
    } on TimeoutException {
      throw RuleVideoException('서버 응답이 늦어요. 잠시 후 다시 시도해 주세요.');
    } catch (_) {
      throw RuleVideoException('서버에 연결하지 못했어요. 인터넷 연결을 확인해 주세요.');
    }
    Map<String, dynamic> out = {};
    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is Map<String, dynamic>) out = decoded;
    } catch (_) {}
    if (res.statusCode != 200) {
      final code = out['error']?.toString();
      if (code == 'R2_NOT_CONNECTED') {
        throw RuleVideoException('영상 저장소(Cloudflare R2)가 아직 연결되지 않았어요. "R2 룰 영상 연결 방법.txt"를 봐 주세요.', code);
      }
      if (res.statusCode == 404 && code == 'NOT_FOUND') {
        throw RuleVideoException('서버에 영상 기능이 아직 배포되지 않았어요. (배포.bat 4번 서버 함수 배포)', code);
      }
      throw RuleVideoException(out['message']?.toString() ?? '영상 요청에 실패했어요. (${res.statusCode})', code);
    }
    return out;
  }

  // ── 손님 패드 ──

  /// 재생 주소 받기. countPlay: 재생 횟수에 셀지 (화질 바꿀 때·주소 다시 받을 때는 false)
  static Future<RuleVideoUrls> playUrls(String gameId, {bool countPlay = true}) async {
    try {
      await AdminSession.ensureSignedIn(); // 매장 로그인한 패드·관리자만 (서버가 토큰의 매장으로 게임을 찾음)
    } on AdminLoginException catch (e) {
      throw RuleVideoException(e.message, 'RELOGIN');
    }
    final body = await _call('GET', '/api/video/play-url', query: {'gameId': gameId, if (!countPlay) 'count': '0'});
    final urls = <String, String>{};
    for (final q in qualities) {
      final v = body['q$q'];
      if (v is Map && v['url'] is String) urls[q] = v['url'] as String;
    }
    if (urls.isEmpty) throw RuleVideoException('등록된 룰 영상이 없어요.', 'NO_VIDEO');
    final intro = body['intro'];
    final introUrl = intro is Map && intro['url'] is String ? intro['url'] as String : null;
    final subs = <String, String>{};
    final sb = body['subtitles'];
    if (sb is Map) {
      for (final l in subtitleLangs) {
        if (sb[l] is String) subs[l] = sb[l] as String;
      }
    }
    return RuleVideoUrls(urls, introUrl: introUrl, chapters: RuleVideoChapter.listFrom(body['chapters']), subtitles: subs);
  }

  /// 188차: 자막 언어 (서버 SUB_LANGS와 같게)
  static const subtitleLangs = ['en', 'zh', 'ja'];

  /// 188차: 자막 파일 받기 → 자막 줄들. 못 받으면 예외
  static Future<List<SubtitleCue>> loadSubtitles(String url) async {
    final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw RuleVideoException('자막을 불러오지 못했어요.', 'SUBTITLE');
    final cues = SubtitleCue.parseVtt(utf8.decode(r.bodyBytes, allowMalformed: true));
    if (cues.isEmpty) throw RuleVideoException('자막을 불러오지 못했어요.', 'SUBTITLE');
    return cues;
  }

  // ── 관리자 웹 ──

  /// 영상 올리기: 주소 받기 → R2로 PUT → 서버 확인. onProgress: 0.0~1.0
  static Future<Map<String, dynamic>> upload({
    required String gameId,
    required String quality,
    required Uint8List bytes,
    Map<String, dynamic>? meta,
    void Function(double)? onProgress,
  }) async {
    final up = await _call('POST', '/api/video/upload-url', body: {
      'gameId': gameId,
      'quality': quality,
      'size': bytes.length,
      'contentType': 'video/mp4',
    });
    final url = up['uploadUrl'] as String;
    final key = up['key'] as String;
    try {
      await putToStorage(url, bytes, contentType: (up['contentType'] ?? 'video/mp4').toString(), onProgress: onProgress);
    } on R2UploadException catch (e) {
      throw RuleVideoException(e.message);
    }
    final done = await _call('POST', '/api/video/confirm', body: {
      'gameId': gameId,
      'quality': quality,
      'key': key,
      'meta': meta ?? {},
    });
    return Map<String, dynamic>.from((done['video'] as Map?) ?? {});
  }

  /// 157차: 매장 영상 목차 저장 (빈 목록 = 지우기). → { chapters, translated }
  static Future<Map<String, dynamic>> saveChapters(String gameId, List<Map<String, dynamic>> chapters) =>
      _call('POST', '/api/video/chapters', body: {'gameId': gameId, 'chapters': chapters});

  /// 영상 지우기. quality: '1080' / '720' / 'all'
  static Future<void> remove(String gameId, {String quality = 'all'}) async {
    await _call('POST', '/api/video/delete', body: {'gameId': gameId, 'quality': quality});
  }
}

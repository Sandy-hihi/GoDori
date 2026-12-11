import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:http/http.dart' as http;

import '../firebase_options.dart';
import '../services/admin_session.dart';
import '../services/bgg_service.dart' show BggSearchResult;
import '../services/r2_upload.dart';
import '../services/suggestion_service.dart' show Suggestion;

class OpsException implements Exception {
  final String message;
  OpsException(this.message);
  @override
  String toString() => message;
}

/// 운영자 페이지 서버 호출 (48차) — 서버 코드 functions/src/app.js opsRoute
///
/// 사장님 관리자 웹과 같은 사이트(/ops)라서, 로그인이 섞이지 않게 Firebase 앱을 따로('ops') 띄움.
/// 운영자 토큰 { ops: true }은 매장 데이터에 직접 못 들어가고 이 API로만 일함.
class OpsService {
  static FirebaseAuth? _auth;

  static Future<FirebaseAuth> _authInstance() async {
    if (_auth != null) return _auth!;
    FirebaseApp app;
    try {
      app = Firebase.app('ops');
    } catch (_) {
      app = await Firebase.initializeApp(name: 'ops', options: DefaultFirebaseOptions.currentPlatform);
    }
    return _auth = FirebaseAuth.instanceFor(app: app);
  }

  /// 저장된 운영자 로그인이 있는지
  static Future<bool> restore() async {
    final auth = await _authInstance();
    var user = auth.currentUser;
    if (user == null) {
      try {
        user = await auth.authStateChanges().first.timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
    if (user == null) return false;
    try {
      final claims = await tokenClaimsOf(user); // 윈도우 앱에서도 읽히게 (admin_session.dart)
      if (claims?['ops'] == true) return true;
    } catch (_) {}
    await auth.signOut();
    return false;
  }

  static Future<void> login(String password) async {
    final body = await _call('POST', '/api/ops/login', body: {'password': password}, auth: false);
    final token = body['token'];
    if (token is! String) throw OpsException('로그인하지 못했어요.');
    await (await _authInstance()).signInWithCustomToken(token);
  }

  static Future<void> logout() async => (await _authInstance()).signOut();

  static Future<Map<String, dynamic>> _call(String method, String path,
      {Map<String, String>? query, Object? body, bool auth = true}) async {
    String? token;
    if (auth) {
      token = await (await _authInstance()).currentUser?.getIdToken();
      if (token == null) throw OpsException('다시 로그인해 주세요.');
    }
    var uri = Uri.parse('${AdminSession.apiOrigin()}$path');
    if (query != null) uri = uri.replace(queryParameters: query);
    final headers = {'content-type': 'application/json', if (token != null) 'authorization': 'Bearer $token'};
    http.Response res;
    try {
      final f = method == 'GET' ? http.get(uri, headers: headers) : http.post(uri, headers: headers, body: jsonEncode(body ?? {}));
      res = await f.timeout(const Duration(seconds: 60));
    } on TimeoutException {
      throw OpsException('서버 응답이 늦어요. 잠시 후 다시 시도해 주세요.');
    } catch (_) {
      throw OpsException('서버에 연결하지 못했어요.');
    }
    Map<String, dynamic> out = {};
    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is Map<String, dynamic>) out = decoded;
    } catch (_) {}
    if (res.statusCode != 200) {
      if (res.statusCode == 404 && out['message'] == null) throw OpsException('서버에 운영자 기능이 아직 배포되지 않았어요. (배포.bat 4번)');
      throw OpsException(out['message']?.toString() ?? '요청을 처리하지 못했어요. (${res.statusCode})');
    }
    return out;
  }

  /// 221차: 건의함 — 모든 매장 관리자가 보낸 건의 (openOnly면 '반영·완료' 뺌)
  static Future<List<Suggestion>> suggestions({bool openOnly = true}) async {
    final r = await _call('GET', '/api/ops/suggestions', query: {'status': openOnly ? 'open' : 'all'});
    return [
      for (final x in (r['items'] as List? ?? const []))
        if (x is Map) Suggestion.fromJson(Map<String, dynamic>.from(x)),
    ];
  }

  static Future<void> replySuggestion(String storeId, String id, {String? status, String? reply}) =>
      _call('POST', '/api/ops/suggestions/reply', body: {
        'storeId': storeId,
        'id': id,
        'status': ?status,
        'reply': ?reply,
      });

  static Future<List<Map<String, dynamic>>> stores() async {
    final r = await _call('GET', '/api/ops/stores');
    return [for (final s in (r['stores'] as List? ?? const [])) Map<String, dynamic>.from(s as Map)];
  }

  static Future<void> setStatus(String storeId, String status) =>
      _call('POST', '/api/ops/store-status', body: {'storeId': storeId, 'status': status});

  /// 매장 기능 켜기·끄기 (59차) — { adminDashboard?, tossPos? } → 바뀐 뒤 전체 값
  static Future<Map<String, dynamic>> setFeatures(String storeId, Map<String, bool> fields) async {
    final r = await _call('POST', '/api/ops/store-features', body: {'storeId': storeId, ...fields});
    return Map<String, dynamic>.from((r['features'] as Map?) ?? const {});
  }

  /// 338차: AI 크레딧 — 한 매장의 이번 달 사용량·월 한도·기능 스위치 (서버 /api/ops/credits?storeId=)
  static Future<Map<String, dynamic>> credits(String storeId) async {
    final r = await _call('GET', '/api/ops/credits', query: {'storeId': storeId});
    final list = (r['stores'] as List? ?? const []);
    if (list.isEmpty) throw OpsException('이 매장의 크레딧 정보를 못 찾았어요. (서버 배포 확인)');
    return Map<String, dynamic>.from(list.first as Map);
  }

  /// 338차: '크레딧' 탭 — 모든 매장의 이번 달 사용량·월 한도·기능 스위치 { month, stores: [...] } (서버 /api/ops/credits)
  static Future<Map<String, dynamic>> allCredits() => _call('GET', '/api/ops/credits');

  /// 338차: 매장별 AI 월 한도(크레딧) — null이면 무제한
  /// 340차: 기능(API)별 한도도 같이 — featureLimits { 'aiGameInfo': 숫자|null, 'aiTranslate': 숫자|null } (null = 그 기능은 한도 없음)
  static Future<void> setCreditLimits(String storeId, {int? monthlyLimit, required Map<String, int?> featureLimits}) =>
      _call('POST', '/api/ops/store-credits', body: {'storeId': storeId, 'monthlyLimit': monthlyLimit, 'featureLimits': featureLimits});

  // ── 토스 POS 연결 (64차) ──
  static Future<Map<String, dynamic>> tossOverview() => _call('GET', '/api/ops/toss/overview');

  static Future<void> tossLink(String storeId, String mode, {String? merchantId}) =>
      _call('POST', '/api/ops/toss/link', body: {'storeId': storeId, 'mode': mode, 'merchantId': ?merchantId});

  static Future<void> tossUnlink(String storeId) => _call('POST', '/api/ops/toss/unlink', body: {'storeId': storeId});

  static Future<void> tossConfig(String storeId, {bool? printOrderSheet, String? via}) => _call('POST', '/api/ops/toss/config',
      body: {'storeId': storeId, 'printOrderSheet': ?printOrderSheet, 'via': ?via});

  /// 포스 플러그인 신호·기기 목록 (96·100차) — plugins[{merchantId, merchantName, version, tables[], lastSeenAt, devices{시리얼: {approved, lastSeenAt, version}}, linkedStore}]
  static Future<List<Map<String, dynamic>>> tossPlugins() async {
    final r = await _call('GET', '/api/ops/toss/plugins');
    return [for (final p in (r['plugins'] as List? ?? const [])) Map<String, dynamic>.from(p as Map)];
  }

  /// 방 결제 대기 (102차) — 결제 대기 주문이 남은 방 [{room, open, cycle, orders[{id, time, price, items, mode, state, posState, tableTitle}]}]
  static Future<List<Map<String, dynamic>>> tossRooms(String storeId) async {
    final r = await _call('GET', '/api/ops/toss/rooms', query: {'storeId': storeId});
    return [for (final x in (r['rooms'] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
  }

  /// 그 방 결제 대기·주문 내역 비우기 (정산 표시 없이) → 비운 주문 수
  static Future<int> tossRoomClear(String storeId, int room) async {
    final r = await _call('POST', '/api/ops/toss/room-clear', body: {'storeId': storeId, 'room': room});
    return (r['cleared'] as num?)?.toInt() ?? 0;
  }

  /// 251차: 포스 시리얼 미리 등록 → { serial, expiresAt } (30분 안에 그 포스의 신호에 한 번만 열쇠)
  static Future<Map<String, dynamic>> tossPluginSerial(String storeId, String serial) =>
      _call('POST', '/api/ops/toss/plugin-serial', body: {'storeId': storeId, 'serial': serial});

  /// 포스 플러그인 기기 승인·취소·지우기 (100차)
  static Future<void> tossPluginDevice(String merchantId, String serial, {bool? approved, bool remove = false}) =>
      _call('POST', '/api/ops/toss/plugin-device',
          body: {'merchantId': merchantId, 'serial': serial, 'approved': ?approved, if (remove) 'remove': true});

  static Future<List<Map<String, dynamic>>> tossFakeOrders(String storeId) async {
    final r = await _call('GET', '/api/ops/toss/fake-orders', query: {'storeId': storeId});
    return [for (final o in (r['orders'] as List? ?? const [])) Map<String, dynamic>.from(o as Map)];
  }

  /// 포스 주문 확인 (95차) — 이 매장이 포스로 보낸 최근 주문 5건이 토스에 정말 있는지 주문 키로 조회
  static Future<Map<String, dynamic>> tossLookup(String storeId) =>
      _call('GET', '/api/ops/toss/lookup', query: {'storeId': storeId});

  /// 가짜 포스에서 '결제 완료' 흉내 (81차) → 그 방 패드 주문이 다 끝나면 패드 언어가 기본으로
  static Future<Map<String, dynamic>> tossFakeComplete(String storeId, Map<String, dynamic> order) =>
      _call('POST', '/api/ops/toss/fake-complete',
          body: {'storeId': storeId, 'orderKey': order['orderKey'], 'id': order['id']});

  static Future<void> deleteSignup(String storeId) => _call('POST', '/api/ops/store-delete', body: {'storeId': storeId});

  /// 132차: 정지한 매장을 통째로 지움 (확인으로 아이디를 한 번 더 보냄) → { games, files: { storage, r2 } }
  static Future<Map<String, dynamic>> deleteStoreAll(String storeId) =>
      _call('POST', '/api/ops/store-delete', body: {'storeId': storeId, 'confirm': storeId});

  /// 132차: 매장 이름 바꾸기
  static Future<void> renameStore(String storeId, String name) =>
      _call('POST', '/api/ops/store-rename', body: {'storeId': storeId, 'name': name});

  /// 216차: 매장 비밀번호 초기화 — [fields]: webPassword·padPassword·pin 중 바꿀 것만 → { changed, loggedOut }
  static Future<Map<String, dynamic>> resetStorePasswords(String storeId, Map<String, String> fields) =>
      _call('POST', '/api/ops/store-passwords', body: {'storeId': storeId, ...fields});

  static Future<Map<String, dynamic>> usage(int days) => _call('GET', '/api/ops/usage', query: {'days': '$days'});

  /// 매장 통계 (65차) — storeId: 매장 아이디 또는 'all'(운영 중인 매장 전체). 인기 메뉴·게임·시간대별 주문
  static Future<Map<String, dynamic>> insights(String storeId, int days) =>
      _call('GET', '/api/ops/insights', query: {'storeId': storeId, 'days': '$days'});

  /// 룰 영상 재생 통계 (112차) — storeId: 매장 아이디 또는 'all', days: 1·7·30·90, 0 = 전체(누적)
  /// 통계 수량 조절 (307차) — 원본은 두고 보이는 값에서 amount만큼 뺌. 0이면 원래대로.
  /// kind: 'menu'(key=메뉴 키) · 'gameViews'(key=게임 ID, 상세 조회) · 'videoPlays'(key=게임 ID, 룰 영상 재생)
  static Future<void> adjustInsight(String storeId, String kind, String key, int amount) =>
      _call('POST', '/api/ops/insights/adjust', body: {'storeId': storeId, 'kind': kind, 'key': key, 'amount': amount});

  static Future<Map<String, dynamic>> videoStats(String storeId, int days) =>
      _call('GET', '/api/ops/video-stats', query: {'storeId': storeId, 'days': '$days'});

  static Future<Map<String, dynamic>> projectUsage(int days) =>
      _call('GET', '/api/ops/project-usage', query: {'days': '$days'});

  /// 324차: Firestore 읽기를 시간 단위로(UTC 'YYYY-MM-DDTHH' 칸) — Cloud Monitoring 1번 호출
  static Future<Map<String, dynamic>> hourlyReads(int hours) =>
      _call('GET', '/api/ops/project-usage/hourly', query: {'hours': '$hours'});

  static Future<Map<String, dynamic>> recountR2(String storeId) =>
      _call('POST', '/api/ops/recount-r2', body: {'storeId': storeId});

  static Future<void> changePassword(String password) => _call('POST', '/api/ops/password', body: {'password': password});

  // ── 공용 룰 영상 보관함 (92차) — 서버 functions/src/video.js shared* ──
  static Future<Map<String, dynamic>> sharedVideos() => _call('GET', '/api/ops/shared-video/list');

  /// 올리기: 주소 받기 → R2로 PUT(진행률) → 서버 확인. quality '1080' / '720'
  static Future<void> uploadSharedVideo({
    required String bggId,
    required String title,
    required String quality,
    required Uint8List bytes,
    Map<String, dynamic>? meta,
    void Function(double)? onProgress,
  }) async {
    final up = await _call('POST', '/api/ops/shared-video/upload-url',
        body: {'bggId': bggId, 'quality': quality, 'size': bytes.length, 'contentType': 'video/mp4'});
    try {
      await putToStorage(up['uploadUrl'] as String, bytes,
          contentType: (up['contentType'] ?? 'video/mp4').toString(), onProgress: onProgress);
    } on R2UploadException catch (e) {
      throw OpsException(e.message);
    }
    await _call('POST', '/api/ops/shared-video/confirm',
        body: {'bggId': bggId, 'quality': quality, 'key': up['key'], 'title': title, 'meta': meta ?? {}});
  }

  /// 93차: 매장이 올린 영상을 공용으로 옮기기. dryRun이면 미리 보기만 → { moved: [...], skipped: [...] }
  static Future<Map<String, dynamic>> moveStoreVideosToShared(String storeId, {required bool dryRun}) =>
      _call('POST', '/api/ops/shared-video/move-store', body: {'storeId': storeId, 'dryRun': dryRun});

  // ── 146차: 매장 인트로 영상 (매장마다 3~10초, 룰 영상 앞에 나옴) — 서버 functions/src/video.js intro* ──
  /// → { intros: { <매장>: { sizeBytes, width, height, durationSec, uploadedAt, previewUrl } }, connected }
  static Future<Map<String, dynamic>> introVideos() => _call('GET', '/api/ops/intro-video/list');

  /// 올리기: 주소 받기 → R2로 PUT(진행률) → 서버 확인 (서버가 3~10초인지 meta.durationSec로 확인)
  static Future<void> uploadIntroVideo({
    required String storeId,
    required Uint8List bytes,
    Map<String, dynamic>? meta,
    void Function(double)? onProgress,
  }) async {
    final up = await _call('POST', '/api/ops/intro-video/upload-url',
        body: {'storeId': storeId, 'size': bytes.length, 'contentType': 'video/mp4'});
    try {
      await putToStorage(up['uploadUrl'] as String, bytes,
          contentType: (up['contentType'] ?? 'video/mp4').toString(), onProgress: onProgress);
    } on R2UploadException catch (e) {
      throw OpsException(e.message);
    }
    await _call('POST', '/api/ops/intro-video/confirm', body: {'storeId': storeId, 'key': up['key'], 'meta': meta ?? {}});
  }

  static Future<void> deleteIntroVideo(String storeId) =>
      _call('POST', '/api/ops/intro-video/delete', body: {'storeId': storeId});

  /// quality '1080' / '720' / 'all'
  /// 157차: 공용 영상 목차 저장 (빈 목록 = 지우기) → { chapters, translated }
  static Future<Map<String, dynamic>> saveSharedVideoChapters(String bggId, List<Map<String, dynamic>> chapters) =>
      _call('POST', '/api/ops/shared-video/chapters', body: {'bggId': bggId, 'chapters': chapters});

  static Future<void> deleteSharedVideo(String bggId, {String quality = 'all'}) =>
      _call('POST', '/api/ops/shared-video/delete', body: {'bggId': bggId, 'quality': quality});

  /// 348차: 룰이 같은 다른 판의 BGG 번호를 공용 영상에 연결 (bggId = 원래 영상 번호, aliasId = 연결할 번호)
  static Future<void> addSharedVideoAlias(String bggId, String aliasId) =>
      _call('POST', '/api/ops/shared-video/alias', body: {'bggId': bggId, 'aliasId': aliasId});

  /// 349차: 매장 게임을 공용 영상 기준으로 분류 + 영상 없는 게임의 연결 후보 (누를 때만 그 매장 게임을 한 번 읽음)
  static Future<Map<String, dynamic>> sharedVideoStoreStatus(String storeId) =>
      _call('POST', '/api/ops/shared-video/store-status', body: {'storeId': storeId});

  /// 349차: BGG 이름 검색 (관리자 웹 게임 추가의 BGG 검색과 같은 결과 — { results: [{ id, name, yearPublished, thumbnail }] })
  static Future<List<BggSearchResult>> bggSearch(String query) async {
    final r = await _call('GET', '/api/ops/bgg/search', query: {'q': query});
    return [for (final e in (r['results'] as List? ?? const [])) BggSearchResult.fromJson(Map<String, dynamic>.from(e as Map))];
  }

  static Future<void> removeSharedVideoAlias(String aliasId) =>
      _call('POST', '/api/ops/shared-video/alias-remove', body: {'aliasId': aliasId});
}

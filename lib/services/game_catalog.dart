import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:boardpad/utils/difficulty_config.dart';
import 'store_scope.dart';
import 'usage_meter.dart';

/// 손님 패드 게임 목록 (92차) — Firestore 읽기 비용 줄이기
///
/// 예전: 게임 목록·인원별 추천 화면을 열 때마다 게임 약 650개를 전부 Firestore에서 읽음(매장당 하루 13만 번 읽기).
/// 지금: 하루 1번만 읽어서 패드에 저장(SharedPreferences — 앱을 껐다 켜도 남음)하고, 그날은 저장한 것을 씀.
///   다시 읽는 때: ① 날짜가 바뀐 뒤 처음 열 때
///               ② 사장님이 관리자 웹 '보드게임 관리'의 '손님 앱 새로고침'을 누를 때
///                  (settings/appRefresh.gamesUpdatedAt이 바뀜 → 패드가 문서 1개만 지켜보다가 알아챔)
///   게임을 추가·수정·삭제·숨김해도 ②를 누르기 전(또는 다음 날)까지는 패드에 안 보임.
///               ③ 149차: 월 정액권 앱이 게임을 바꿨다는 신호(서버가 settings/appRefresh.gamesChangedAt을 바꿈) —
///                  정액권 앱에서 여러 게임을 연달아 고쳐도 한 번만 받게, 신호가 [_changedQuiet] 동안 멈출 때까지 기다렸다 받음
///                  (계속 오면 처음 신호부터 [_changedMaxWait] 뒤엔 받음). 패드를 새로 켜면 기다리지 않음.
/// 공용 룰 영상(92차, shared/ruleVideos)도 같이 1번 읽어서, 매장 영상이 없는 게임에 붙임(ruleVideo + ruleVideoShared).
///
/// 292차: '바뀐 게임만' 받기 — 서버 트리거(functions/index.js gameSyncStamp)가 게임이 바뀔 때마다 syncAt을 찍고,
///   지운 게임은 settings/gameDeletes에 적음. 패드는 전체 목록을 처음·일주일에 한 번만 받고, 위 ①②③ 때는
///   마지막으로 본 syncAt 뒤에 바뀐 게임 + 지운 게임 문서 1개 + 공용 룰 영상 문서 1개만 읽음(실패하면 예전처럼 전체).
///   (예전: ①②③마다 패드 1대가 약 650 읽기 → 패드 11대면 한 번에 약 7,100)
/// 사용: `await GameCatalog.load()` → 게임 목록(각 항목에 '_docId'), 바뀌면 `GameCatalog.revision`이 올라감.
class GameCatalog {
  GameCatalog._();

  static const _prefsPrefix = 'gameCatalog.v2.'; // 292차: syncMs·delMs·fullAt를 같이 저장 (v1은 버림 → 업데이트 뒤 한 번 전체)
  static const _fullEvery = Duration(days: 7); // 안전장치: 바뀐 것만 받다가 놓친 게 있어도 일주일에 한 번은 전체
  static const _fullSpread = Duration(days: 2); // 패드마다 5~7일로 흩음 (11대가 같은 날 한꺼번에 전체를 받지 않게)
  static const _followUp = Duration(minutes: 3); // 새로고침 신호 뒤 한 번 더 — 서버가 syncAt을 늦게 찍은 게임까지
  static const _overlapMs = 2 * 60 * 1000; // syncAt 경계에서 놓치지 않게 2분 겹쳐서 다시 받음

  /// 패드에 있는 목록이 낡았을 때 올라감 → 열려 있는 화면은 load()를 다시 부름
  static final ValueNotifier<int> revision = ValueNotifier(0);

  static String? _store; // 지금 들고 있는 목록의 매장
  static List<Map<String, dynamic>>? _games;
  static String? _day; // 받은 날짜 (패드 시계 기준)
  static int _version = 0; // 받을 때의 gamesUpdatedAt(밀리초)
  static int _syncMs = 0; // 292차: 받은 게임 중 가장 늦은 syncAt(밀리초, 서버 시각)
  static int _delMs = 0; // 292차: 확인한 '지운 게임' 중 가장 늦은 시각
  static int _fullAt = 0; // 292차: 전체를 마지막으로 받은 때(패드 시계)
  static Future<List<Map<String, dynamic>>>? _loading;

  static String? _watchStore;
  static StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sub;
  static int? _remoteVersion; // 서버 버전 = max(gamesUpdatedAt, 적용한 gamesChangedAt) (아직 모르면 null)
  static int _remoteUpdated = 0; // gamesUpdatedAt(밀리초) — '손님 앱 새로고침'·정액권 [맞추기] → 바로
  static int? _remoteChanged; // gamesChangedAt(밀리초) — 정액권 앱 신호(149차) → 조용해지면
  static int _appliedChanged = 0; // 기다림이 끝나 반영한 gamesChangedAt
  static Timer? _changedTimer;
  static DateTime? _changedSince; // 기다리기 시작한 때
  static const _changedQuiet = Duration(minutes: 10);
  static const _changedMaxWait = Duration(minutes: 30);
  static Completer<void>? _versionReady;
  static Timer? _followTimer; // 292차

  static String _today() {
    final n = DateTime.now();
    return '${n.year}-${n.month}-${n.day}';
  }

  static bool get _fresh => _games != null && _day == _today() && (_remoteVersion == null || _remoteVersion == _version);

  /// 게임 목록 (이용 가능한 것만). 그날 받은 게 있으면 Firestore를 읽지 않음.
  static Future<List<Map<String, dynamic>>> load() async {
    if (!StoreScope.isSet) return const [];
    final store = StoreScope.id;
    if (_store != store) {
      _store = store;
      _games = null;
      _day = null;
      _version = 0;
      _syncMs = 0;
      _delMs = 0;
      _fullAt = 0;
    }
    _watch(store);
    if (_fresh) return _games!;
    if (_games == null) {
      await _restore(store);
      if (_fresh) return _games!;
    }
    // 292차: 들고 있는 목록이 있고 전체를 받은 지 일주일 안이면 바뀐 것만
    //   받은 게임에 syncAt이 하나도 없으면(서버 트리거가 아직 없음·배포 실패) 예전처럼 전체
    final canSync = _games != null && _syncMs > 0 && _fullAt > 0 && DateTime.now().millisecondsSinceEpoch - _fullAt < _fullEvery.inMilliseconds;
    return _loading ??= (canSync ? _sync(store) : _fetch(store)).whenComplete(() => _loading = null);
  }

  /// 다음 load()에서 꼭 새로 받게 (지금 들고 있는 목록은 버림)
  static void invalidate() {
    _games = null;
    _day = null;
    revision.value++;
  }

  // ── 서버의 '손님 앱 새로고침' 표시 지켜보기 (문서 1개) ──
  static void _watch(String store) {
    if (_watchStore == store && _sub != null) return;
    _sub?.cancel();
    _watchStore = store;
    _remoteVersion = null;
    _remoteUpdated = 0;
    _remoteChanged = null;
    _appliedChanged = 0;
    _changedTimer?.cancel();
    _changedTimer = null;
    _changedSince = null;
    _versionReady = Completer<void>();
    _sub = StoreScope.col('settings').doc('appRefresh').snapshots().listen((doc) {
      final ts = doc.data()?['gamesUpdatedAt'];
      final ch = doc.data()?['gamesChangedAt'];
      _onSnapshot(ts is Timestamp ? ts.millisecondsSinceEpoch : 0, ch is Timestamp ? ch.millisecondsSinceEpoch : 0);
    }, onError: (Object e) {
      debugPrint('게임 목록 새로고침 표시를 못 읽음: $e');
      _sub = null; // 다음 load() 때 다시 지켜봄
      _watchStore = null;
      final c = _versionReady;
      if (c != null && !c.isCompleted) c.complete();
    }, cancelOnError: true);
  }

  // 149차: gamesUpdatedAt은 바로, gamesChangedAt(정액권 앱 신호)은 조용해질 때까지 기다렸다 반영
  static void _onSnapshot(int updated, int changed) {
    _remoteUpdated = updated;
    final first = _remoteChanged == null;
    final prev = _remoteChanged;
    _remoteChanged = changed;
    if (first) {
      _appliedChanged = changed; // 켜자마자는 기다리지 않음(저장해 둔 목록이 낡았으면 바로 받음)
    } else if (changed != prev && changed != _appliedChanged) {
      final now = DateTime.now();
      _changedSince ??= now;
      _changedTimer?.cancel();
      final waited = now.difference(_changedSince!);
      final left = _changedMaxWait - waited;
      _changedTimer = Timer(left < _changedQuiet ? (left.isNegative ? Duration.zero : left) : _changedQuiet, () {
        _changedTimer = null;
        _changedSince = null;
        _appliedChanged = _remoteChanged ?? _appliedChanged;
        _onVersion(_combined());
      });
    }
    _onVersion(_combined());
  }

  static int _combined() => _remoteUpdated > _appliedChanged ? _remoteUpdated : _appliedChanged;

  static void _onVersion(int v) {
    _remoteVersion = v;
    final c = _versionReady;
    if (c != null && !c.isCompleted) c.complete();
    if (_games != null && v != _version) {
      // 사장님이 새로고침을 눌렀음(또는 패드가 꺼져 있던 사이에 눌렀음) → 다시 받기
      // 292차: 들고 있는 목록은 두고(바뀐 것만 받으려고) 낡았다고만 표시
      _day = null;
      DifficultyConfig.markStale(); // 299차: '손님 앱 새로고침' 때 난이도 설정(이름·색·구간)도 다음에 쓸 때 다시 읽음
      revision.value++;
      // 서버 트리거가 syncAt을 찍기 전에 물어봤을 수 있어서 3분 뒤 한 번 더 (바뀐 것만 — 거의 안 읽음)
      _followTimer?.cancel();
      _followTimer = Timer(_followUp, () {
        _followTimer = null;
        if (_games != null && _store == _watchStore) {
          _day = null;
          revision.value++;
        }
      });
    }
  }

  static Future<int> _currentVersion() async {
    final c = _versionReady;
    if (_remoteVersion == null && c != null && !c.isCompleted) {
      try {
        await c.future.timeout(const Duration(seconds: 4));
      } catch (_) {}
    }
    return _remoteVersion ?? 0;
  }

  // ── Firestore에서 받기 ──
  static Future<List<Map<String, dynamic>>> _fetch(String store) async {
    final version = await _currentVersion();
    final deletes = await _deletes(); // 292차: 지운 게임 기준 시각도 같이 (전체를 받으면 그전 삭제는 이미 반영됨)
    final snap = await StoreScope.col('games').where('isAvailable', isEqualTo: true).get().metered();
    final games = [for (final d in snap.docs) <String, dynamic>{...d.data(), '_docId': d.id}];
    var syncMs = 0;
    for (final g in games) {
      final t = g['syncAt'];
      if (t is Timestamp && t.millisecondsSinceEpoch > syncMs) syncMs = t.millisecondsSinceEpoch;
    }
    _mergeShared(games, await _sharedVideos());
    if (!StoreScope.isSet || StoreScope.id != store) return games; // 받는 사이 다른 매장으로 바뀜
    _games = games;
    _day = _today();
    _version = version;
    _syncMs = syncMs;
    _delMs = deletes.values.fold(0, (a, b) => b > a ? b : a);
    // 다음 전체 받기를 패드마다 5~7일 뒤로 흩음
    _fullAt = DateTime.now().millisecondsSinceEpoch - math.Random().nextInt(_fullSpread.inMilliseconds);
    unawaited(_save(store));
    return games;
  }

  // 292차: 바뀐 게임만 — syncAt이 마지막으로 본 것(2분 겹침) 뒤인 게임(숨긴 것 포함, 색인 필요 없음) + 지운 게임
  static Future<List<Map<String, dynamic>>> _sync(String store) async {
    try {
      final version = await _currentVersion();
      final since = Timestamp.fromMillisecondsSinceEpoch(math.max(0, _syncMs - _overlapMs));
      final snap = await StoreScope.col('games').where('syncAt', isGreaterThan: since).get().metered();
      final deletes = await _deletes();
      final shared = await _sharedVideos();
      if (!StoreScope.isSet || StoreScope.id != store || _games == null) return await _fetch(store);
      final byId = <String, Map<String, dynamic>>{for (final g in _games!) (g['_docId'] ?? '').toString(): g};
      var syncMs = _syncMs;
      for (final d in snap.docs) {
        final g = <String, dynamic>{...d.data(), '_docId': d.id};
        final t = g['syncAt'];
        if (t is Timestamp && t.millisecondsSinceEpoch > syncMs) syncMs = t.millisecondsSinceEpoch;
        if (g['isAvailable'] == true) {
          byId[d.id] = g;
        } else {
          byId.remove(d.id); // 숨김
        }
      }
      var delMs = _delMs;
      for (final e in deletes.entries) {
        if (e.value <= _delMs - _overlapMs) continue;
        if (e.value > delMs) delMs = e.value;
        final g = byId[e.key];
        final t = g?['syncAt'];
        // 지운 뒤 같은 ID로 다시 만든 게임(syncAt이 지운 시각보다 늦음)은 남김
        if (g != null && !(t is Timestamp && t.millisecondsSinceEpoch > e.value)) byId.remove(e.key);
      }
      final ids = byId.keys.toList()..sort(); // Firestore 기본 순서(문서 ID)와 같게
      final games = [for (final id in ids) byId[id]!];
      // 공용 룰 영상은 매번 다시 붙임(바뀌었을 수 있음)
      for (final g in games) {
        if (g['ruleVideoShared'] == true) {
          g.remove('ruleVideo');
          g.remove('ruleVideoShared');
        }
      }
      _mergeShared(games, shared);
      _games = games;
      _day = _today();
      _version = version;
      _syncMs = syncMs;
      _delMs = delMs;
      unawaited(_save(store));
      return games;
    } catch (e) {
      debugPrint('바뀐 게임만 받기 실패 → 전체를 받음: $e');
      return _fetch(store);
    }
  }

  // 292차: 지운 게임 { 게임ID: 지운 시각(밀리초) }
  static Future<Map<String, int>> _deletes() async {
    try {
      final d = await StoreScope.col('settings').doc('gameDeletes').get();
      if (!d.metadata.isFromCache) UsageMeter.addReads(1);
      final ids = d.data()?['ids'];
      if (ids is! Map) return const {};
      return {
        for (final e in ids.entries)
          if (e.value is Timestamp) e.key.toString(): (e.value as Timestamp).millisecondsSinceEpoch,
      };
    } catch (e) {
      debugPrint('지운 게임 목록을 못 읽음: $e');
      return const {};
    }
  }

  static Future<Map<dynamic, dynamic>> _sharedVideos() async {
    try {
      final s = await FirebaseFirestore.instance.collection('shared').doc('ruleVideos').get();
      if (!s.metadata.isFromCache) UsageMeter.addReads(1);
      final v = s.data()?['videos'];
      if (v is Map) return v;
    } catch (e) {
      debugPrint('공용 룰 영상 목록을 못 읽음(없어도 됨): $e');
    }
    return const {};
  }

  /// 매장 영상이 없는 게임에 같은 BGG 번호(geekId)의 공용 영상을 붙임
  static void _mergeShared(List<Map<String, dynamic>> games, Map<dynamic, dynamic> shared) {
    if (shared.isEmpty) return;
    for (final g in games) {
      final own = g['ruleVideo'];
      final hasOwn = own is Map && own.values.any((v) => v is Map && (v['key'] ?? '').toString().isNotEmpty);
      if (hasOwn) continue;
      if ((g['ruleVideoUrl'] ?? '').toString().startsWith('http')) continue; // 예전 방식 매장 영상도 매장 것이 먼저
      final id = (g['geekId'] ?? '').toString().trim();
      final e = id.isEmpty ? null : shared[id];
      if (e is! Map) continue;
      final rv = <String, dynamic>{
        for (final q in const ['q1080', 'q720'])
          if (e[q] is Map) q: Map<String, dynamic>.from(e[q] as Map),
      };
      if (rv.isEmpty) continue;
      g['ruleVideo'] = rv;
      g['ruleVideoShared'] = true;
    }
  }

  // ── 패드에 저장 (앱을 다시 켜도 그날은 다시 안 읽게) ──
  static Future<void> _save(String store) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          '$_prefsPrefix$store',
          jsonEncode({
            'day': _day,
            'version': _version,
            'syncMs': _syncMs,
            'delMs': _delMs,
            'fullAt': _fullAt,
            'games': _enc(_games),
          }));
    } catch (e) {
      debugPrint('게임 목록 저장 실패(다음에 다시 받음): $e');
    }
  }

  static Future<void> _restore(String store) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_prefsPrefix$store');
      if (raw == null) return;
      final m = jsonDecode(raw);
      // 292차: 날짜가 지난 목록도 살려 둠 → load()가 바뀐 것만 받아 맞춤(예전엔 날짜가 지나면 버리고 전체)
      if (m is! Map || m['games'] is! List) return;
      if (_store != store) return;
      _games = [for (final g in (_dec(m['games']) as List)) if (g is Map<String, dynamic>) g];
      _day = m['day'] is String ? m['day'] as String : null;
      _version = (m['version'] as num?)?.toInt() ?? 0;
      _syncMs = (m['syncMs'] as num?)?.toInt() ?? 0;
      _delMs = (m['delMs'] as num?)?.toInt() ?? 0;
      _fullAt = (m['fullAt'] as num?)?.toInt() ?? 0;
    } catch (e) {
      debugPrint('저장된 게임 목록을 못 읽음: $e');
    }
  }

  // Timestamp(등록일 — NEW 표시에 씀)는 JSON에 못 넣어서 {'__ts': 밀리초}로 바꿔 저장
  static Object? _enc(Object? v) {
    if (v is Timestamp) return {'__ts': v.millisecondsSinceEpoch};
    if (v is DateTime) return {'__ts': v.millisecondsSinceEpoch};
    if (v is Map) return {for (final e in v.entries) e.key.toString(): _enc(e.value)};
    if (v is List) return [for (final x in v) _enc(x)];
    if (v == null || v is num || v is String || v is bool) return v;
    return v.toString();
  }

  static Object? _dec(Object? v) {
    if (v is Map) {
      if (v.length == 1 && v['__ts'] is num) return Timestamp.fromMillisecondsSinceEpoch((v['__ts'] as num).toInt());
      return <String, dynamic>{for (final e in v.entries) e.key.toString(): _dec(e.value)};
    }
    if (v is List) return [for (final x in v) _dec(x)];
    return v;
  }
}

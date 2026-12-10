import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:http/http.dart' as http;

import 'package:boardpad/services/store_scope.dart';

/// 312차: 관리자 패드 알림음 3가지 — 새 주문 · 직원 호출 · 포스 전송 실패
/// 매장 설정 '알림음' 카드에서 소리 파일을 올리고(없으면 기본음) 크기(dB)를 알림마다 따로 정함.
/// 저장: stores/{매장}/settings/alertSounds = { sounds: { order|call|posFail: { url, name, path, mime, db } }, updatedAt }
///   url 비어 있으면 기본음, db는 −40 ~ 0 (0 = 파일 원래 크기. 플레이어가 원본보다 크게는 못 키움)
/// 파일은 Storage stores/{매장}/alert_sounds/… (1MB·15초 이하, storage.rules)
enum AlertSoundKind {
  order('order', '새 주문', '손님이 주문을 넣었을 때', 'sounds/ddingdong.mp3'),
  call('call', '직원 호출', '손님이 직원을 불렀을 때', 'sounds/ddingdong.mp3'),
  posFail('posFail', '포스 전송 실패', '포스로 주문이 안 넘어갔을 때', 'sounds/ddingdong.mp3'),
  stale('stale', '지연 주문', '\'완료\'로 안 바꾼 주문이 오래 남아 있을 때', 'sounds/ddingdong.mp3'),
  battery('battery', '배터리 부족', '패드 배터리가 기준 % 아래로 내려갔을 때', 'sounds/ddingdong.mp3'); // 320차

  const AlertSoundKind(this.key, this.label, this.occasion, this.defaultAsset);
  final String key;
  final String label;
  final String occasion;
  final String defaultAsset;
}

class AlertSoundConfig {
  final String url;
  final String name;
  final String path;
  final String mime;
  final int db;

  const AlertSoundConfig({this.url = '', this.name = '', this.path = '', this.mime = 'audio/mpeg', this.db = 0});

  bool get hasFile => url.isNotEmpty;

  /// 플레이어에 줄 크기 (0.0 ~ 1.0). −40dB ≈ 1%
  double get gain => math.pow(10, db / 20).toDouble().clamp(0.0, 1.0).toDouble();

  AlertSoundConfig copyWith({String? url, String? name, String? path, String? mime, int? db}) => AlertSoundConfig(
        url: url ?? this.url,
        name: name ?? this.name,
        path: path ?? this.path,
        mime: mime ?? this.mime,
        db: db ?? this.db,
      );

  Map<String, dynamic> toMap() => {'url': url, 'name': name, 'path': path, 'mime': mime, 'db': db};

  static AlertSoundConfig fromMap(Object? raw) {
    if (raw is! Map) return const AlertSoundConfig();
    final url = '${raw['url'] ?? ''}';
    final dbRaw = raw['db'];
    return AlertSoundConfig(
      url: url.startsWith('https://') ? url : '', // 주소는 https만
      name: '${raw['name'] ?? ''}',
      path: '${raw['path'] ?? ''}',
      mime: '${raw['mime'] ?? 'audio/mpeg'}',
      db: dbRaw is num ? dbRaw.round().clamp(AlertSoundService.minDb, 0).toInt() : 0,
    );
  }
}

/// 320차: 지연 주문 알림 설정 — 같은 문서(alertSounds)의 staleOrder = { enabled, minutes, repeatMinutes }
///   '완료'로 안 바꾼 주문(접수·준비중·준비 완료)이 minutes분 넘게 있으면 지연 주문 알림음을 한 번 내고,
///   그 뒤로도 남아 있으면 repeatMinutes분마다 다시 냄. 기본은 꺼짐
class StaleOrderConfig {
  final bool enabled;
  final int minutes;
  final int repeatMinutes;

  const StaleOrderConfig({this.enabled = false, this.minutes = 10, this.repeatMinutes = 10});

  static const minMinutes = 1;
  static const maxMinutes = 180;

  StaleOrderConfig copyWith({bool? enabled, int? minutes, int? repeatMinutes}) => StaleOrderConfig(
        enabled: enabled ?? this.enabled,
        minutes: minutes ?? this.minutes,
        repeatMinutes: repeatMinutes ?? this.repeatMinutes,
      );

  Map<String, dynamic> toMap() => {'enabled': enabled, 'minutes': minutes, 'repeatMinutes': repeatMinutes};

  static int _mins(Object? v, int fallback) =>
      v is num ? v.round().clamp(minMinutes, maxMinutes).toInt() : fallback;

  static StaleOrderConfig fromMap(Object? raw) {
    if (raw is! Map) return const StaleOrderConfig();
    return StaleOrderConfig(
      enabled: raw['enabled'] == true,
      minutes: _mins(raw['minutes'], 10),
      repeatMinutes: _mins(raw['repeatMinutes'], 10),
    );
  }
}

/// 320차: 패드 배터리 부족 알림 설정 — 같은 문서의 lowBattery = { enabled, percent }
///   패드(방 패드·관리자 패드)가 padTablets에 올린 배터리가 percent% 이하이고 충전 중이 아니면
///   켜져 있는 관리자 패드가 '배터리 부족' 알림음 + 안내를 한 번 냄. 기본은 꺼짐
class LowBatteryConfig {
  final bool enabled;
  final int percent;
  const LowBatteryConfig({this.enabled = false, this.percent = 20});

  static const minPercent = 5;
  static const maxPercent = 50;

  LowBatteryConfig copyWith({bool? enabled, int? percent}) =>
      LowBatteryConfig(enabled: enabled ?? this.enabled, percent: percent ?? this.percent);

  Map<String, dynamic> toMap() => {'enabled': enabled, 'percent': percent};

  static LowBatteryConfig fromMap(Object? raw) {
    if (raw is! Map) return const LowBatteryConfig();
    final p = raw['percent'];
    return LowBatteryConfig(
      enabled: raw['enabled'] == true,
      percent: p is num ? p.round().clamp(minPercent, maxPercent).toInt() : 20,
    );
  }
}

/// 알림음 문서 전체 (소리 5종 + 지연 주문 설정 + 배터리 부족 설정)
class AlertSettings {
  final Map<AlertSoundKind, AlertSoundConfig> sounds;
  final StaleOrderConfig stale;
  final LowBatteryConfig lowBattery;
  const AlertSettings(this.sounds, this.stale, [this.lowBattery = const LowBatteryConfig()]);
}

class AlertSoundService {
  static DocumentReference<Map<String, dynamic>> get _doc => StoreScope.col('settings').doc('alertSounds');

  static const minDb = -40;
  static const maxBytes = 1024 * 1024;
  static const maxSeconds = 15.0;

  static const _mimes = {
    'mp3': 'audio/mpeg',
    'wav': 'audio/wav',
    'm4a': 'audio/mp4',
    'aac': 'audio/aac',
    'ogg': 'audio/ogg',
  };

  /// 파일 이름 → 확장자 (지원하는 소리 형식이 아니면 null)
  static String? extOf(String fileName) {
    final i = fileName.lastIndexOf('.');
    if (i < 0) return null;
    final e = fileName.substring(i + 1).toLowerCase();
    return _mimes.containsKey(e) ? e : null;
  }

  static String mimeOf(String ext) => _mimes[ext] ?? 'audio/mpeg';

  static Map<AlertSoundKind, AlertSoundConfig> parse(Map<String, dynamic>? data) {
    final sounds = data?['sounds'];
    return {
      for (final k in AlertSoundKind.values) k: AlertSoundConfig.fromMap(sounds is Map ? sounds[k.key] : null),
    };
  }

  /// 문서 하나 구독 (바뀔 때만 읽힘). 읽기 실패는 기본음으로 두기 위해 무시
  static Stream<Map<AlertSoundKind, AlertSoundConfig>> watch() =>
      _doc.snapshots().map((s) => parse(s.data())).handleError((_) {});

  /// 320차: 소리 + 지연 주문 설정을 한 번에 (같은 문서라 읽기는 watch()와 같음)
  static Stream<AlertSettings> watchAll() => _doc
      .snapshots()
      .map((s) => AlertSettings(
            parse(s.data()),
            StaleOrderConfig.fromMap(s.data()?['staleOrder']),
            LowBatteryConfig.fromMap(s.data()?['lowBattery']),
          ))
      .handleError((_) {});

  static Future<void> saveLowBattery(LowBatteryConfig c) => _doc.set({
        'lowBattery': c.toMap(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

  static Future<void> saveStale(StaleOrderConfig c) => _doc.set({
        'staleOrder': c.toMap(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

  static Future<void> save(AlertSoundKind kind, AlertSoundConfig c) => _doc.set({
        'sounds': {kind.key: c.toMap()},
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

  /// 소리 파일을 Storage에 올리고 주소를 돌려줌 (설정 저장은 따로)
  static Future<AlertSoundConfig> upload(
    AlertSoundKind kind,
    AlertSoundConfig current, {
    required Uint8List bytes,
    required String fileName,
    required String ext,
  }) async {
    final mime = mimeOf(ext);
    final path = 'alert_sounds/${kind.key}_${DateTime.now().millisecondsSinceEpoch}.$ext';
    final ref = StoreScope.storage.child(path);
    final task = await ref.putData(bytes, SettableMetadata(contentType: mime)); // Storage 규칙이 소리 형식·크기를 확인함
    final url = await task.ref.getDownloadURL();
    return current.copyWith(url: url, name: fileName, path: path, mime: mime);
  }

  /// 예전 파일 지우기 (실패해도 설정엔 영향 없음)
  static Future<void> deleteFile(String path) async {
    if (path.isEmpty || !path.startsWith('alert_sounds/')) return;
    try {
      await StoreScope.storage.child(path).delete();
    } catch (_) {}
  }
}

/// 관리자 패드가 알림음을 낼 때 쓰는 곳 — 설정 문서 구독은 앱 전체에서 하나(참조 횟수), 소리 파일은 미리 받아 둠
/// (주문이 온 순간에 내려받으면 늦거나 인터넷 문제로 안 날 수 있어서). 파일이 없거나 못 받으면 기본음
class AlertSounds {
  AlertSounds._();
  static final AlertSounds instance = AlertSounds._();

  Map<AlertSoundKind, AlertSoundConfig> _cfg = const {};
  StaleOrderConfig _stale = const StaleOrderConfig(); // 320차
  StaleOrderConfig get stale => _stale;
  LowBatteryConfig _low = const LowBatteryConfig();
  LowBatteryConfig get lowBattery => _low;
  /// 설정이 바뀔 때마다 올라감 — 화면이 듣고 있다가(예: 배터리 구독 켜고 끄기) 다시 맞춤
  final ValueNotifier<int> revision = ValueNotifier(0);
  final Map<String, Uint8List> _bytes = {};
  StreamSubscription? _sub;
  int _refs = 0;

  /// 화면이 켜질 때 부름 (꼭 detach와 짝)
  void attach() {
    if (_refs++ > 0) return;
    _sub = AlertSoundService.watchAll().listen(_onSettings, onError: (_) {});
  }

  void detach() {
    if (_refs == 0) return;
    if (--_refs > 0) return;
    _sub?.cancel();
    _sub = null;
    _cfg = const {};
    _stale = const StaleOrderConfig();
    _low = const LowBatteryConfig();
    _bytes.clear();
  }

  void _onSettings(AlertSettings s) {
    _stale = s.stale;
    _low = s.lowBattery;
    _onConfig(s.sounds);
    revision.value++;
  }

  void _onConfig(Map<AlertSoundKind, AlertSoundConfig> cfg) {
    _cfg = cfg;
    final urls = {for (final c in cfg.values) if (c.hasFile) c.url};
    _bytes.removeWhere((u, _) => !urls.contains(u));
    for (final u in urls) {
      if (!_bytes.containsKey(u)) unawaited(_fetch(u));
    }
  }

  Future<void> _fetch(String url) async {
    try {
      final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
      if (r.statusCode == 200 && r.bodyBytes.isNotEmpty && r.bodyBytes.length <= AlertSoundService.maxBytes * 2) {
        _bytes[url] = r.bodyBytes;
      }
    } catch (_) {
      // 웹의 CORS 등으로 못 받으면 재생 때 주소로 바로 재생(UrlSource)
    }
  }

  /// 새 주문만 매장별 기본음이 다름 — 플랫폼6는 사용자가 보낸 기차 소리(200차)
  static const _storeOrderDefaults = {'platform6': 'sounds/order_platform6.mp3'};

  static String defaultAsset(AlertSoundKind kind) {
    if (kind == AlertSoundKind.order && StoreScope.isSet) {
      return _storeOrderDefaults[StoreScope.id] ?? kind.defaultAsset;
    }
    return kind.defaultAsset;
  }

  /// 저장된 설정대로 알림음 재생
  Future<void> play(AlertSoundKind kind, AudioPlayer player) =>
      playWith(player, kind, _cfg[kind], bytes: _cfg[kind] == null ? null : _bytes[_cfg[kind]!.url]);

  /// 지정한 설정(저장 전 미리듣기 포함)으로 재생. 파일이 없거나 재생이 안 되면 기본음
  static Future<void> playWith(AudioPlayer player, AlertSoundKind kind, AlertSoundConfig? c, {Uint8List? bytes}) async {
    try {
      await player.setVolume(c?.gain ?? 1.0);
      if (c != null && c.hasFile) {
        try {
          await player.play(bytes != null ? BytesSource(bytes, mimeType: c.mime) : UrlSource(c.url));
          return;
        } catch (_) {
          // 아래 기본음으로
        }
      }
      await player.play(AssetSource(defaultAsset(kind)));
    } catch (_) {}
  }
}

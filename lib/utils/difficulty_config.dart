import 'package:flutter/material.dart';

import 'package:boardpad/services/store_info_service.dart';
import 'package:boardpad/services/store_scope.dart';

/// 299차: 매장별 난이도 설정 — 단계 이름(4개 언어)·색·BGG weight 구간
///
/// 단계는 6개로 고정이고, 단계마다 바뀌지 않는 고유 번호(id 1~6)가 있어요.
///  - 게임 문서의 `difficulty`에는 그 단계의 [DifficultyLevel.key](처음 이름 — 매우쉬움·쉬움·보통·어려움·매우어려움·전문)가 저장돼 있어요.
///    이름·색·구간을 바꿔도 key는 그대로라서 기존 게임 671개를 다시 쓸 필요가 없고(서버 쓰기 0), 정액권 앱 맞추기·서버 AI 추천도 그대로 맞아요.
///  - 비교(필터·AI 추천 점수)는 이름이 아니라 key/id로 해요. 화면에 보이는 이름은 설정에서 읽어 와요.
///  - 설정은 settings/storeInfo 문서의 `difficulty` 필드(= 이미 읽는 문서)라서 서버 읽기가 늘지 않아요.
///    문서에 없으면 기본값(플랫폼6 기준 — 월정액권 앱과 같은 weight 구간·스티커 색).

class DifficultyLevel {
  final int id; // 1~6, 바뀌지 않음
  final String key; // 게임 문서에 저장되는 값 (처음 이름), 바뀌지 않음
  final String ko;
  final String en;
  final String zh;
  final String ja;
  final Color color;
  final double maxWeight; // 이 값 "미만"이면 이 단계 (마지막 단계는 무한대)

  const DifficultyLevel({
    required this.id,
    required this.key,
    required this.ko,
    required this.en,
    required this.zh,
    required this.ja,
    required this.color,
    required this.maxWeight,
  });

  bool get isLast => id == 6;

  /// 손님 패드 언어 코드(ko·en·zh·ja)에 맞는 이름. 비어 있으면 한국어 이름
  String nameOf(String code) {
    final v = switch (code) {
      'en' => en,
      'zh' => zh,
      'ja' => ja,
      _ => ko,
    };
    return v.trim().isEmpty ? ko : v;
  }

  DifficultyLevel copyWith({String? ko, String? en, String? zh, String? ja, Color? color, double? maxWeight}) => DifficultyLevel(
        id: id,
        key: key,
        ko: ko ?? this.ko,
        en: en ?? this.en,
        zh: zh ?? this.zh,
        ja: ja ?? this.ja,
        color: color ?? this.color,
        maxWeight: maxWeight ?? this.maxWeight,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'ko': ko,
        'en': en,
        'zh': zh,
        'ja': ja,
        'color': color.toARGB32() & 0xFFFFFF, // RGB만 (불투명)
        if (!isLast) 'max': maxWeight,
      };

  bool sameAs(DifficultyLevel o) =>
      id == o.id &&
      ko == o.ko &&
      en == o.en &&
      zh == o.zh &&
      ja == o.ja &&
      color.toARGB32() == o.color.toARGB32() &&
      (isLast || maxWeight == o.maxWeight);
}

/// 기본값 — 플랫폼6 기준 (월정액권 앱과 같은 BGG weight 구간, 매장 난이도 스티커 색)
const List<DifficultyLevel> kDefaultDifficultyLevels = [
  DifficultyLevel(id: 1, key: '매우쉬움', ko: '매우쉬움', en: 'Very easy', zh: '非常简单', ja: 'とても簡単', color: Color(0xFF00A1E9), maxWeight: 1.3),
  DifficultyLevel(id: 2, key: '쉬움', ko: '쉬움', en: 'Easy', zh: '简单', ja: '簡単', color: Color(0xFF23AC3A), maxWeight: 1.6),
  DifficultyLevel(id: 3, key: '보통', ko: '보통', en: 'Medium', zh: '普通', ja: '普通', color: Color(0xFFF29700), maxWeight: 2.1),
  DifficultyLevel(id: 4, key: '어려움', ko: '어려움', en: 'Hard', zh: '困难', ja: '難しい', color: Color(0xFFEA5417), maxWeight: 2.6),
  DifficultyLevel(id: 5, key: '매우어려움', ko: '매우어려움', en: 'Very hard', zh: '非常困难', ja: 'とても難しい', color: Color(0xFFD80051), maxWeight: 3.1),
  DifficultyLevel(id: 6, key: '전문', ko: '전문', en: 'Expert', zh: '专家', ja: '上級', color: Color(0xFF231917), maxWeight: double.infinity),
];

class DifficultyConfig {
  DifficultyConfig._();

  static List<DifficultyLevel> _levels = kDefaultDifficultyLevels;
  static String? _store;
  static DateTime? _loadedAt;
  static bool _forceNext = false;
  static Future<void>? _loading;
  static const _maxAge = Duration(minutes: 60); // 패드는 이 시간마다 한 번만 확인 (설정이 바뀌면 아래 markStale로 바로)

  /// 설정이 바뀌면 올라감 → 화면이 다시 그림
  static final ValueNotifier<int> revision = ValueNotifier(0);

  static List<DifficultyLevel> get levels => _levels;

  /// 기본값 그대로인지
  static bool get isDefault {
    for (var i = 0; i < 6; i++) {
      if (!_levels[i].sameAs(kDefaultDifficultyLevels[i])) return false;
    }
    return true;
  }

  /// 이 6단계가 기본값(플랫폼6 기준)과 똑같은지
  static bool isDefaultList(List<DifficultyLevel> l) {
    if (l.length != 6) return false;
    for (var i = 0; i < 6; i++) {
      if (!l[i].sameAs(kDefaultDifficultyLevels[i])) return false;
    }
    return true;
  }

  /// 패드: 사장님이 '손님 앱 새로고침'을 눌렀거나 설정을 바꿨을 때(GameCatalog가 알려 줌) — 다음에 쓸 때 다시 읽음
  static void markStale() {
    _loadedAt = null;
    _forceNext = true;
  }

  /// 매장 설정을 한 번 읽어 둠 (이미 읽는 settings/storeInfo 문서 — 60분 안에는 다시 안 읽음)
  static Future<void> ensureLoaded() {
    if (!StoreScope.isSet) return Future.value();
    if (_store != StoreScope.id) {
      _store = StoreScope.id;
      _levels = kDefaultDifficultyLevels;
      _loadedAt = null;
      _forceNext = false;
    }
    final at = _loadedAt;
    if (at != null && DateTime.now().difference(at) < _maxAge) return Future.value();
    return _loading ??= _load().whenComplete(() => _loading = null);
  }

  static Future<void> _load() async {
    final store = StoreScope.id;
    final force = _forceNext;
    _forceNext = false;
    try {
      final info = await StoreInfoService.info(force: force);
      if (!StoreScope.isSet || StoreScope.id != store) return;
      _apply(info['difficulty']);
      _loadedAt = DateTime.now();
    } catch (_) {
      // 못 읽으면 지금 값 그대로 — 다음에 다시 시도
    }
  }

  static void _apply(Object? raw) {
    final next = parse(raw);
    var same = true;
    for (var i = 0; i < 6; i++) {
      if (!next[i].sameAs(_levels[i])) same = false;
    }
    _levels = next;
    if (!same) revision.value++;
  }

  /// 관리자 웹: 저장 (null이면 기본값으로 되돌림 = 필드를 지움)
  static Future<void> save(List<DifficultyLevel>? levels) async {
    await StoreInfoService.saveDifficulty(levels == null ? null : {'levels': [for (final l in levels) l.toMap()]});
    _store = StoreScope.id;
    _apply(levels == null ? null : {'levels': [for (final l in levels) l.toMap()]});
    _loadedAt = DateTime.now();
  }

  /// 저장된 값 → 6단계. 모양이 이상하면 기본값
  static List<DifficultyLevel> parse(Object? raw) {
    try {
      if (raw is! Map) return kDefaultDifficultyLevels;
      final list = raw['levels'];
      if (list is! List || list.length != 6) return kDefaultDifficultyLevels;
      final byId = <int, Map>{};
      for (final e in list) {
        if (e is! Map) return kDefaultDifficultyLevels;
        final id = e['id'];
        if (id is! num || id < 1 || id > 6) return kDefaultDifficultyLevels;
        byId[id.toInt()] = e;
      }
      if (byId.length != 6) return kDefaultDifficultyLevels;
      final out = <DifficultyLevel>[];
      var prev = 0.0;
      for (var id = 1; id <= 6; id++) {
        final e = byId[id]!;
        final d = kDefaultDifficultyLevels[id - 1];
        String s(String f, String fallback) {
          final v = e[f];
          return v is String && v.trim().isNotEmpty ? v.trim() : fallback;
        }

        final c = e['color'];
        final color = c is num ? Color(0xFF000000 | (c.toInt() & 0xFFFFFF)) : d.color;
        double max = double.infinity;
        if (id < 6) {
          final m = e['max'];
          if (m is! num || m <= prev || m > 5) return kDefaultDifficultyLevels;
          max = m.toDouble();
          prev = max;
        }
        out.add(DifficultyLevel(
          id: id,
          key: d.key,
          ko: s('ko', d.ko),
          en: s('en', d.en),
          zh: s('zh', d.zh),
          ja: s('ja', d.ja),
          color: color,
          maxWeight: max,
        ));
      }
      return out;
    } catch (_) {
      return kDefaultDifficultyLevels;
    }
  }

  // ── 찾기 ──

  /// 게임 문서에 저장된 값(key)으로 단계 찾기. 모르는 값이면 null
  static DifficultyLevel? byKey(String? key) {
    final k = (key ?? '').trim();
    if (k.isEmpty) return null;
    for (final l in _levels) {
      if (l.key == k) return l;
    }
    // 예전에 이름 글자 그대로 저장된 값 (설정에서 바꾼 한국어 이름) 도 찾아 줌
    for (final l in _levels) {
      if (l.ko == k) return l;
    }
    return null;
  }

  static DifficultyLevel? byId(int? id) {
    if (id == null) return null;
    for (final l in _levels) {
      if (l.id == id) return l;
    }
    return null;
  }

  /// BGG weight(0~5) → 단계. weight가 없으면 null
  static DifficultyLevel? fromWeight(num? weight) {
    if (weight == null || weight <= 0) return null;
    for (final l in _levels) {
      if (weight < l.maxWeight) return l;
    }
    return _levels.last;
  }

  /// 게임 문서의 단계 — weight가 있으면 지금 구간 기준(구간을 바꾸면 바로 따라감), 없으면 저장된 값
  static DifficultyLevel? ofGame(Map<String, dynamic> data) {
    final w = data['weight'];
    final wn = w is num ? w : double.tryParse('${w ?? ''}'.trim());
    return fromWeight(wn) ?? byKey(data['difficulty']?.toString());
  }
}

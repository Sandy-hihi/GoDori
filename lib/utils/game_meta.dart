import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'package:boardpad/l10n/guest_language.dart';
import 'package:boardpad/utils/difficulty_config.dart';

export 'package:boardpad/utils/difficulty_config.dart' show DifficultyConfig, DifficultyLevel, kDefaultDifficultyLevels;

/// 게임 데이터 공통 규칙 (관리자 게임 관리 화면과 손님 게임 목록이 같이 씀)

/// 난이도 단계·이름·색·weight 구간 — 299차부터 매장이 정함 (utils/difficulty_config.dart).
/// 게임 문서에는 단계의 고유 값(key: 처음 이름 — 매우쉬움·쉬움·보통·어려움·매우어려움·전문)이 저장되고,
/// 비교는 key/id로 해요. 화면에 보이는 이름은 [difficultyName](손님 패드, 언어별)·[difficultyKoName](관리자 웹).
List<DifficultyLevel> get difficultyLevels => DifficultyConfig.levels;

/// 단계 key 목록 (쉬운 것 → 어려운 것 순서)
List<String> get difficultyKeys => DifficultyConfig.levels.map((d) => d.key).toList();

/// weight(0~5) -> 난이도 key. weight가 없으면 null.
String? difficultyFromWeight(num? weight) => DifficultyConfig.fromWeight(weight)?.key;

/// 난이도 key -> 색 (모르는 값이면 회색)
Color difficultyColor(String? key) => DifficultyConfig.byKey(key)?.color ?? Colors.grey;

/// 난이도 key -> 단계 번호 1~6 (쉬움 → 어려움). 모르는 값이면 null. 점수 계산처럼 "얼마나 어려운지" 비교할 때 씀
int? difficultyIdOf(String? key) => DifficultyConfig.byKey(key)?.id;

/// 관리자 웹: 난이도 key -> 매장이 정한 한국어 이름 (모르는 값이면 그대로)
String difficultyKoName(String? key) => DifficultyConfig.byKey(key)?.ko ?? (key ?? '');

/// 게임 문서의 난이도 key — weight가 있으면 지금 구간 기준(매장이 구간을 바꾸면 바로 따라감), 없으면 저장된 값. 없으면 ''
String gameDifficultyKey(Map<String, dynamic> data) =>
    DifficultyConfig.ofGame(data)?.key ?? (data['difficulty'] ?? '').toString();

/// 손님 패드: 난이도 key -> 지금 고른 언어의 이름 (매장이 정한 번역). 모르는 값이면 고정 번역표
String difficultyName(BuildContext context, String? key) {
  GuestLocaleScope.maybeWatch(context);
  final l = DifficultyConfig.byKey(key);
  if (l == null) return guestTr(context, key ?? '');
  return l.nameOf(GuestLanguage.instance.code);
}

/// 인원 표시 문자열. 손님 앱의 인원 필터가 이 문자열에서 숫자를 읽어요. (예: "2~4인", "2인")
String playersText(int? min, int? max) {
  if (min == null && max == null) return '';
  if (min == null || max == null || min == max) return '${min ?? max}인';
  return '$min~$max인';
}

/// 게임의 장르 목록. 예전 데이터('genre' 하나)도 읽어요.
List<String> gameGenres(Map<String, dynamic> data) {
  final list = data['genres'];
  if (list is List && list.isNotEmpty) return list.map((e) => e.toString()).toList();
  final g = (data['genre'] ?? '').toString();
  return g.isEmpty ? [] : [g];
}

const int newBadgeDays = 30;

/// NEW 배지: 등록 후 30일 이내이고 매장에서 끄지 않은 게임
bool isNewGame(Map<String, dynamic> data) {
  if (data['newHidden'] == true) return false;
  final ts = data['timestamp'];
  if (ts is! Timestamp) return false;
  return DateTime.now().difference(ts.toDate()).inDays < newBadgeDays;
}

/// NEW 배지를 켜고 끌 수 있는 게임인지 (등록 후 30일 이내)
bool isNewEligible(Map<String, dynamic> data) {
  final ts = data['timestamp'];
  if (ts is! Timestamp) return false;
  return DateTime.now().difference(ts.toDate()).inDays < newBadgeDays;
}

int? asInt(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toInt();
  return int.tryParse(v.toString().trim());
}

double? asDouble(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString().trim());
}

/// 예전 필드(genre / players / difficulty)를 새 필드에서 만들어 줌.
/// 손님 앱이 예전 필드로 필터·표시하기 때문에 저장할 때 항상 같이 넣습니다.
Map<String, dynamic> legacyGameFields({
  required List<String> genres,
  int? minPlayers,
  int? maxPlayers,
  String? difficulty,
}) {
  return {
    'genres': genres,
    'genre': genres.isNotEmpty ? genres.first : '',
    'players': playersText(minPlayers, maxPlayers),
    'difficulty': difficulty ?? '',
  };
}

/// BGG 플레이 시간(분) → 소요시간 글자. 최소·최대가 같으면 "30분", 다르면 "30~60분".
/// 최소·최대가 없으면 대표 시간(playing)으로, 그것도 없으면 null.
/// 손님 앱 소요시간 필터가 이 글자에서 '분' 앞 숫자(범위면 큰 쪽)를 읽어요.
String? playTimeTextOf(int? min, int? max, [int? playing]) {
  int? a = (min != null && min > 0) ? min : null;
  int? b = (max != null && max > 0) ? max : null;
  if (a == null && b == null) {
    return (playing != null && playing > 0) ? '$playing분' : null;
  }
  final lo = a ?? b!;
  final hi = b ?? a!;
  final x = lo < hi ? lo : hi;
  final y = lo < hi ? hi : lo;
  return x == y ? '$x분' : '$x~$y분';
}

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:boardpad/l10n/guest_language.dart';
import 'package:boardpad/models/home_layout.dart';
import 'package:boardpad/services/companion_settings.dart';
import 'package:boardpad/services/store_scope.dart';

/// 홈 화면 배치 읽기·저장 (Firestore settings/homeLayout)
class HomeLayoutService {
  static DocumentReference<Map<String, dynamic>> get _doc =>
      StoreScope.col('settings').doc('homeLayout');

  /// 238차: 이 패드가 마지막으로 받은 매장 홈 배치 (아직 못 받았으면 null) — 홈을 다시 열 때 이것부터 그려
  ///   기본 배치가 잠깐 보였다가 바뀌지 않게. 매장이 바뀌면(로그인) 지움
  static HomeLayout? last;
  static String? _lastStore;

  /// 손님 패드: 사장님이 저장하면 바로 바뀜. 문서가 없거나 잘못됐으면 기본 배치
  static Stream<HomeLayout> watch() => _doc
      .snapshots()
      .map((snap) {
        StoreTexts.update(snap.data()?['textTranslations']); // 168차: 사장님 글 번역
        CompanionSettings.update(snap.data()?['companionTools']); // 189차: 게임 진행 도구 보이기 설정
        final layout = HomeLayout.fromMap(snap.data()) ?? HomeLayout.defaults();
        last = layout;
        _lastStore = StoreScope.isSet ? StoreScope.id : null;
        return layout;
      })
      .handleError((_) {});

  /// 238차: 지금 매장의 마지막 배치 (다른 매장 것이면 null)
  static HomeLayout? lastForStore() =>
      (last != null && _lastStore == (StoreScope.isSet ? StoreScope.id : null)) ? last : null;

  /// 관리자 편집 화면: 한 번 읽기
  static Future<HomeLayout> load() async {
    try {
      final snap = await _doc.get();
      return HomeLayout.fromMap(snap.data()) ?? HomeLayout.defaults();
    } catch (_) {
      return HomeLayout.defaults();
    }
  }

  /// 168차: merge — 서버가 넣은 글 번역(textTranslations)은 지우지 않음. 배치에서 없어진 칸(parked)은 지움
  /// (sidebar·grid는 모든 칸을 늘 쓰고, widgets·items는 배열이라 통째로 바뀜)
  static Future<void> save(HomeLayout layout) {
    final map = layout.toMap();
    return _doc.set({
      ...map,
      if (!map.containsKey('parked')) 'parked': FieldValue.delete(),
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }
}

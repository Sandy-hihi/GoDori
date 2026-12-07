import 'package:boardpad/models/companion/companion_registry.dart';
import 'package:boardpad/services/game_catalog.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/usage_meter.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

/// 189차: 게임 진행 도구 보이기 설정 — settings/homeLayout 문서의 companionTools {도구 id: 'auto'|'on'|'off'}
/// (홈 화면 문서에 같이 넣어서 손님 패드가 따로 읽지 않음 — HomeLayoutService.watch가 [update]를 부름. 보안 규칙도 그대로)
class CompanionSettings {
  CompanionSettings._();

  static Map<String, String> _modes = const {};
  static bool _loaded = false;

  /// 설정이 바뀌면 올라감 (게임 진행 탭이 다시 그림)
  static final ValueNotifier<int> revision = ValueNotifier(0);

  static DocumentReference<Map<String, dynamic>> get _doc => StoreScope.col('settings').doc('homeLayout');

  static void update(Object? raw) {
    final next = <String, String>{};
    if (raw is Map) {
      raw.forEach((k, v) {
        if (companionModes.contains(v)) next['$k'] = '$v';
      });
    }
    _loaded = true;
    if (mapEquals(next, _modes)) return;
    _modes = next;
    revision.value++;
  }

  static String modeOf(String id) => _modes[id] ?? 'auto';

  /// 210차: 이 게임(BGG 번호)에 쓸 수 있는 게임 진행 도구 — 매장 게임 목록에서 '게임도구' 표시·상세 화면 버튼 (숨김이면 null)
  static CompanionTool? toolForGeekId(Object? rawGeekId) {
    final g = geekIdOf(rawGeekId);
    if (g == null) return null;
    for (final t in companionTools) {
      if (t.geekIds.contains(g) && modeOf(t.id) != 'off') return t;
    }
    return null;
  }

  /// 홈 화면을 거치지 않고 연 경우 한 번만 읽음
  static Future<void> ensure() async {
    if (_loaded || !StoreScope.isSet) return;
    try {
      final snap = await _doc.get();
      if (!snap.metadata.isFromCache) UsageMeter.addReads(1);
      update(snap.data()?['companionTools']);
    } catch (e) {
      debugPrint('게임 진행 도구 설정을 못 읽음(기본값 자동): $e');
    }
  }

  /// 관리자 웹: 저장 (홈 화면 배치 칸은 건드리지 않음)
  static Future<void> save(Map<String, String> modes) async {
    await _doc.set({'companionTools': modes}, SetOptions(merge: true));
    update(modes);
  }

  /// 매장 게임들의 BGG 번호 — 손님 패드: 하루 한 번 받아 둔 게임 목록(GameCatalog, 추가 읽기 없음)
  static Future<Set<int>> storeGeekIds() async {
    final games = await GameCatalog.load();
    final ids = <int>{};
    for (final g in games) {
      final id = geekIdOf(g['geekId']);
      if (id != null) ids.add(id);
    }
    return ids;
  }

  /// 관리자 웹: 도구 게임들이 매장에 있는지 BGG 번호로만 찾음 (문서 몇 개만 읽음)
  /// 273차: 매장 게임의 geekId는 숫자로도 글자로도 저장돼 있음(정액권 앱 연동 p6-sync는 글자 '41114')
  ///   → 둘 다 찾음 (예전엔 숫자로만 찾아서 게임이 있어도 '매장 게임 목록에 없음'으로 보였음)
  static Future<Set<int>> adminPresentGeekIds() async {
    final ids = <Object>[
      for (final g in {for (final t in companionTools) ...t.geekIds}) ...[g, '$g'],
    ];
    final found = <int>{};
    // whereIn은 한 번에 30개까지
    for (var i = 0; i < ids.length; i += 30) {
      final part = ids.sublist(i, i + 30 > ids.length ? ids.length : i + 30);
      final snap = await StoreScope.col('games').where('geekId', whereIn: part).get();
      UsageMeter.addReads(snap.docs.isEmpty ? 1 : snap.docs.length);
      for (final d in snap.docs) {
        final g = geekIdOf(d.data()['geekId']);
        if (g != null) found.add(g);
      }
    }
    return found;
  }
}

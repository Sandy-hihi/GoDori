import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import 'game_catalog.dart';
import 'store_scope.dart';
import 'usage_meter.dart';

/// 196차: 태블릿 앱(안드로이드 등)의 인터넷 사진 저장소 + 게임 사진 미리 받기
///
/// 예전: CachedNetworkImage 기본 저장소를 씀 → 사진을 '처음 화면에 보일 때' 받아 기기에 저장하는데
///   기본 저장소는 사진을 최대 200장만 남기고 오래된 것부터 지움. 게임이 약 650개라 게임 목록을 내리다 보면
///   앞에서 받은 사진이 계속 지워지고 다시 받음 → 사진이 매번 늦게 뜸. (앱을 켤 때 미리 받아 두는 기능은 없었음)
/// 지금: ① 저장소를 3000장·180일로 키움(게임 사진은 올릴 때마다 새 주소라 오래 둬도 됨)
///      ② 홈 화면이 뜨고 조금 뒤, 아직 기기에 없는 게임 사진만 3장씩 천천히 받아 둠
///         (게임 목록이 바뀌면 GameCatalog.revision → 새로 생긴 사진만 다시)
///      ③ 이미 받은 사진은 서버에 다시 안 물어봄 → Storage 다운로드 비용도 줄어듦
/// 웹(관리자 웹·패드 웹)은 브라우저가 알아서 캐시하므로 아무것도 안 함.
class PadImageCache {
  PadImageCache._();

  static const _key = 'godoriImages';

  /// AppNetworkImage(태블릿 앱)가 쓰는 저장소
  static final CacheManager manager = CacheManager(
    Config(
      _key,
      stalePeriod: const Duration(days: 180),
      maxNrOfCacheObjects: 3000,
    ),
  );

  static bool _listening = false;
  static bool _running = false;
  static bool _again = false;
  static Timer? _timer;

  /// 홈 화면(DashboardScreen)이 뜰 때 부름. 여러 번 불러도 한 번만 돎
  static void warmUp() {
    if (kIsWeb) return;
    if (!_listening) {
      _listening = true;
      GameCatalog.revision.addListener(_schedule);
    }
    _schedule();
  }

  // 화면이 막 뜬 때는 손님이 보는 사진이 먼저 — 조금 기다렸다 시작
  static void _schedule() {
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 8), _run);
  }

  /// 213차: 메뉴 사진 주소 — 패드에 남아 있는 메뉴 목록(Firestore 기기 저장분, 읽기 비용 없음)을 먼저 보고,
  /// 없을 때만(앱을 새로 깐 뒤 등) 서버에서 한 번 읽음
  static Future<List<String>> _menuImageUrls() async {
    if (!StoreScope.isSet) return const [];
    final col = StoreScope.col('menus');
    QuerySnapshot<Map<String, dynamic>>? snap;
    try {
      snap = await col.get(const GetOptions(source: Source.cache));
    } catch (_) {}
    if (snap == null || snap.docs.isEmpty) {
      try {
        snap = await col.get().metered();
      } catch (_) {
        return const [];
      }
    }
    return [
      for (final d in snap.docs)
        if ((d.data()['imageUrl']?.toString().trim() ?? '').startsWith('http')) d.data()['imageUrl'].toString().trim(),
    ];
  }

  static Future<void> _run() async {
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      // 213차: 메뉴 사진 먼저(음식 주문에서 자주 봄) → 게임 사진
      final menuUrls = await _menuImageUrls();
      final games = await GameCatalog.load();
      final urls = <String>{
        ...menuUrls,
        for (final g in games)
          if ((g['imageUrl']?.toString().trim() ?? '').startsWith('http')) g['imageUrl'].toString().trim(),
      }.toList();
      var next = 0;
      Future<void> worker() async {
        while (next < urls.length) {
          final url = urls[next++];
          try {
            if (await manager.getFileFromCache(url) != null) continue; // 이미 있음 → 서버에 안 물어봄
            await manager.downloadFile(url);
          } catch (_) {
            // 깨진 주소 등은 넘어감 (화면에서는 기본 아이콘)
          }
        }
      }

      await Future.wait([for (var i = 0; i < 3; i++) worker()]);
    } catch (_) {
      // 게임 목록을 못 받으면 다음 기회에
    } finally {
      _running = false;
      if (_again) {
        _again = false;
        _schedule();
      }
    }
  }
}

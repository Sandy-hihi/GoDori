import 'package:boardpad/services/store_scope.dart';

/// 363차: 서버(Firestore·토스)를 읽어 만드는 CSV 내려받기 공통 안전장치 — 연타·반복으로 읽기 비용이 늘지 않게.
///  ① 같은 CSV(종류·기간)를 방금(10초 안) 받았으면 다시 안 받음 → 연타해도 파일 하나
///  ② 같은 종류·기간을 5분 안에 다시 받으면 서버를 다시 읽지 않고 방금 읽은 것으로 파일만 만듦(읽기 0)
///  ③ 종류마다 10분에 5번까지만 서버를 읽음(넘으면 몇 분 뒤에 다시) — ②로 받은 건 안 셈
///  ④ 같은 것을 읽는 중에 또 부르면 새로 읽지 않고 그 결과를 같이 기다림
/// 이 브라우저(이번 실행) 안에서만 — 새로고침하면 처음부터. 쓰는 곳: 주문 기록·주차·업무·재고 기록 CSV
class CsvReadGuard {
  static const repeatBlock = Duration(seconds: 10);
  static const cacheFor = Duration(minutes: 5);
  static const cacheOngoing = Duration(seconds: 30); // 지금이 들어 있는 기간(오늘·이번 주 등) — 새 기록이 오래 빠지지 않게
  static const window = Duration(minutes: 10);
  static const maxReads = 5;

  static final Map<String, (DateTime, Object?)> _cache = {};
  static final Map<String, Future<Object?>> _inflight = {};
  static final Map<String, List<DateTime>> _reads = {};
  static final Map<String, DateTime> _downloaded = {};

  static String _store() => StoreScope.isSet ? StoreScope.id : '-';
  static String _k(String kind, String key) => '${_store()}|$kind|$key';

  /// ① 방금(10초 안) 같은 CSV를 받았는지 — true면 화면은 '방금 내려받았어요'만 보이고 끝
  static bool justDownloaded(String kind, String key, {DateTime? now}) {
    final t = _downloaded[_k(kind, key)];
    return t != null && (now ?? DateTime.now()).difference(t) < repeatBlock;
  }

  /// 파일을 내려받은 뒤 부름 (①의 기준 시각)
  static void markDownloaded(String kind, String key, {DateTime? now}) => _downloaded[_k(kind, key)] = now ?? DateTime.now();

  /// ②③④ — [read]는 서버를 읽는 함수. 한도를 넘으면 [CsvReadLimit]
  ///   [until]: 기간의 끝 — 지금보다 뒤면(진행 중인 기간) 30초만 기억. [keep]이 false를 주는 결과(일부 실패 등)는 기억 안 함
  static Future<T> load<T>(String kind, String key, Future<T> Function() read,
      {DateTime? now, DateTime? until, bool Function(T value)? keep}) async {
    final t = now ?? DateTime.now();
    final k = _k(kind, key);
    final hit = _cache[k];
    final ttl = until != null && until.isAfter(t) ? cacheOngoing : cacheFor;
    if (hit != null && t.difference(hit.$1) < ttl) return hit.$2 as T;
    final running = _inflight[k];
    if (running != null) return await running as T;
    final rk = '${_store()}|$kind';
    final list = (_reads[rk] ?? <DateTime>[])..removeWhere((x) => t.difference(x) >= window);
    _reads[rk] = list;
    if (list.length >= maxReads) {
      final wait = window - t.difference(list.first);
      final min = (wait.inSeconds / 60).ceil().clamp(1, window.inMinutes);
      throw CsvReadLimit('서버 비용을 아끼려고 같은 기록은 10분에 $maxReads번까지 새로 읽어요. 약 $min분 뒤에 다시 받아 주세요. '
          '(5분 안에 같은 기간을 다시 받는 건 바로 돼요)');
    }
    list.add(t);
    final f = read();
    _inflight[k] = f;
    try {
      final v = await f;
      if (_cache.length > 50) _cache.clear();
      if (keep == null || keep(v)) _cache[k] = (t, v);
      return v;
    } finally {
      _inflight.remove(k);
    }
  }

  /// 테스트용
  static void resetForTest() {
    _cache.clear();
    _inflight.clear();
    _reads.clear();
    _downloaded.clear();
  }
}

class CsvReadLimit implements Exception {
  final String message;
  const CsvReadLimit(this.message);
  @override
  String toString() => message;
}

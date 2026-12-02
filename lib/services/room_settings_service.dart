import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/widgets.dart';
import 'package:boardpad/l10n/guest_language.dart';
import 'package:boardpad/services/store_scope.dart';

/// 매장의 방 개수 (Firestore stores/{매장}/settings/rooms 문서의 count) — 패드 로그인 때 서버도 이 값으로 방 번호를 검사
/// 문서가 없으면 예전과 같이 11개. Firestore 규칙도 같은 문서를 읽어서 주문·직원 호출의 방 번호를 검사함
class RoomSettingsService {
  static const int defaultCount = 11;
  static const int minCount = 1;
  static const int maxCount = 30; // firestore.rules 의 상한과 같아야 함

  static DocumentReference<Map<String, dynamic>> get _doc =>
      StoreScope.col('settings').doc('rooms');

  static int _parse(Map<String, dynamic>? data) {
    final v = data?['count'];
    final n = v is num ? v.toInt() : int.tryParse(v?.toString() ?? '');
    if (n == null || n < minCount || n > maxCount) return defaultCount;
    return n;
  }

  /// 관리자가 바꾸면 바로 반영
  static Stream<int> watchCount() =>
      _doc.snapshots().map((s) => _parse(s.data())).handleError((_) {});

  static Future<int> loadCount() async {
    try {
      return _parse((await _doc.get()).data());
    } catch (_) {
      return defaultCount;
    }
  }

  /// 224차: mergeFields — 방 이름(format·names·namesEn)은 지우지 않음
  static Future<void> saveCount(int count) {
    return _doc.set({'count': count, 'updatedAt': FieldValue.serverTimestamp()},
        SetOptions(mergeFields: ['count', 'updatedAt']));
  }
}

/// 224차: 방 이름 — 화면에 보이는 이름만 바꿈. 패드 로그인·주문·호출·토스 테이블 연결은 지금처럼 방 번호.
/// settings/rooms { count, format: 'room'|'bang'|'num', names: { '12': '카운터' }, namesEn: { '12': 'Counter' } }
/// - format: 이름을 따로 안 정한 방의 표시 — '10번 룸'(기본, 예전과 같음) / '10번 방' / '10번'
/// - names: 방마다 자유 이름(10자까지) — 손님 패드·관리자 화면 모두 이 이름
/// - namesEn: 외국어(영·중·일) 손님 화면 이름(20자까지). 비우면 한국어 이름 그대로. 이름 없는 방은 Room 10 / 10号房 / 10号室
class RoomNames {
  const RoomNames({this.format = 'room', this.names = const {}, this.namesEn = const {}});

  static const formats = ['room', 'bang', 'num'];
  static const suffixes = {'room': '번 룸', 'bang': '번 방', 'num': '번'};
  static const maxName = 10;
  static const maxEnName = 20;

  final String format;
  final Map<int, String> names;
  final Map<int, String> namesEn;

  String get suffix => suffixes[format] ?? '번 룸';

  static Map<int, String> _map(Object? v, int max) {
    final out = <int, String>{};
    if (v is! Map) return out;
    v.forEach((k, val) {
      final n = int.tryParse('$k');
      final t = '${val ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (n != null && n >= 1 && n <= RoomSettingsService.maxCount && t.isNotEmpty) {
        out[n] = t.length > max ? t.substring(0, max) : t;
      }
    });
    return out;
  }

  factory RoomNames.fromData(Map<String, dynamic>? d) {
    final f = '${d?['format'] ?? ''}';
    return RoomNames(
      format: formats.contains(f) ? f : 'room',
      names: _map(d?['names'], maxName),
      namesEn: _map(d?['namesEn'], maxEnName),
    );
  }

  bool isCustom(int? room) => room != null && names.containsKey(room);

  /// 기본 표시 ('10번 룸'·'10번 방'·'10번')
  String defaultLabel(int? room) => '${room ?? '-'}$suffix';

  /// 화면에 보일 이름 — 자유 이름이 있으면 그것, 없으면 기본 표시 (한국어. 손님 화면은 GuestText가 번역)
  String label(int? room) => (room == null ? null : names[room]) ?? defaultLabel(room);

  /// 관리자 주문 카드처럼 좁은 칸: 자유 이름 또는 '#10'
  String short(int? room) => (room == null ? null : names[room]) ?? '#${room ?? '?'}';

  /// 'OO으로/로 가져다드려요' — 이름 끝 글자 받침에 맞춰
  String deliverTo(int? room) {
    final l = label(room);
    return '$l${koreanRo(l)} 가져다드려요';
  }

  /// 외국어 표 (GuestLanguage.translate가 씀): 한국어 이름 → [en, zh, ja]
  Map<String, List<String>> guestTable() {
    final out = <String, List<String>>{};
    for (var n = 1; n <= RoomSettingsService.maxCount; n++) {
      final custom = names[n];
      if (custom != null) {
        final en = namesEn[n];
        if (en != null) out[custom] = [en, en, en];
      } else {
        out[defaultLabel(n)] = ['Room $n', '$n号房', '$n号室'];
      }
    }
    return out;
  }

  Map<String, dynamic> toData() => {
        'format': format,
        'names': {for (final e in names.entries) '${e.key}': e.value},
        'namesEn': {for (final e in namesEn.entries) if (names.containsKey(e.key)) '${e.key}': e.value},
      };
}

/// '으로'/'로' — 받침 없음·ㄹ받침·영문은 '로', 숫자는 읽는 소리대로(0영·3삼·6육 → 으로)
String koreanRo(String word) {
  final t = word.trim();
  if (t.isEmpty) return '로';
  final c = t.runes.last;
  if (c >= 0xAC00 && c <= 0xD7A3) {
    final jong = (c - 0xAC00) % 28;
    return (jong == 0 || jong == 8) ? '로' : '으로';
  }
  if (c >= 0x30 && c <= 0x39) return const {0x30, 0x33, 0x36}.contains(c) ? '으로' : '로';
  return '로';
}

/// 224차: 방 이름 문서 하나를 앱 전체가 같이 구독 (매장이 바뀌면 다시) — 읽기는 처음 1번 + 바뀔 때만
class RoomNamesService {
  static final notifier = ValueNotifier<RoomNames>(const RoomNames());
  static RoomNames get current => notifier.value;
  static StreamSubscription? _sub;
  static String? _store;

  static DocumentReference<Map<String, dynamic>> get _doc => StoreScope.col('settings').doc('rooms');

  /// 화면에서 부름 (여러 번 불러도 구독은 하나)
  static void ensure() {
    if (!StoreScope.isSet) return;
    if (_sub != null && _store == StoreScope.id) return;
    _sub?.cancel();
    _store = StoreScope.id;
    notifier.value = const RoomNames();
    RoomLabels.update(const {});
    _sub = _doc.snapshots().listen((s) {
      final names = RoomNames.fromData(s.data());
      RoomLabels.update(names.guestTable());
      notifier.value = names;
    }, onError: (_) {
      // 로그아웃 등으로 권한이 없어지면 다음 ensure 때 다시 구독
      _sub?.cancel();
      _sub = null;
    });
  }

  static Future<RoomNames> load() async {
    try {
      return RoomNames.fromData((await _doc.get()).data());
    } catch (_) {
      return const RoomNames();
    }
  }

  /// 관리자 웹 '방 이름' 저장 — count도 같이 넣음(규칙·서버가 count를 꼭 읽음). mergeFields라 지운 이름은 정말 지워짐
  static Future<void> save(RoomNames names, int count) {
    return _doc.set({
      ...names.toData(),
      'count': count,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(mergeFields: ['format', 'names', 'namesEn', 'count', 'updatedAt']));
  }
}

/// 이름 하나 — 이름이 바뀌면 바로 다시 그림
class RoomNamesBuilder extends StatelessWidget {
  const RoomNamesBuilder({super.key, required this.builder});
  final Widget Function(BuildContext context, RoomNames names) builder;

  @override
  Widget build(BuildContext context) {
    RoomNamesService.ensure();
    return ValueListenableBuilder<RoomNames>(
      valueListenable: RoomNamesService.notifier,
      builder: (context, names, _) => builder(context, names),
    );
  }
}

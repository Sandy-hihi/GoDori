/// 354차: 관리자 웹 'CSV 내려받기' 창이 쓰는 표 모양 — 어떤 열이 있고, 어떤 열을 골랐는지에 따라 CSV 글을 만듦.
/// (게임 목록·메뉴 목록 CSV: lib/utils/game_csv.dart · menu_csv.dart, 창: lib/widgets/csv_export_dialog.dart)
/// 서버를 안 씀 — 화면이 이미 받아 둔 목록으로 만들기만 해요.
library;

import 'package:boardpad/utils/csv_export.dart';

/// 열 하나: 고르는 칸 이름([label])이 곧 CSV 첫 줄(머리글)
class CsvColumn<T> {
  final String id; // 고른 열을 기기에 기억할 때 쓰는 이름 (바꾸지 말 것)
  final String label;
  final Object? Function(T row) value;
  final bool defaultOn;
  const CsvColumn(this.id, this.label, this.value, {this.defaultOn = true});
}

/// 열 묶음 (창에서 묶음째 켜고 끌 수 있음)
class CsvGroup<T> {
  final String id;
  final String label;
  final String? hint;
  final List<CsvColumn<T>> columns;
  const CsvGroup(this.id, this.label, this.columns, {this.hint});
}

/// 창이 보는 모양 (T를 몰라도 됨)
class CsvGroupInfo {
  final String id;
  final String label;
  final String? hint;
  final List<(String id, String label, bool defaultOn)> columns;
  const CsvGroupInfo(this.id, this.label, this.hint, this.columns);
}

abstract class CsvLayout {
  String get id; // 고른 열을 기억할 때의 이름표
  String get label; // 창 위쪽에서 고르는 이름 (예: '메뉴 한 줄')
  String get description;
  int get count; // 내려받을 줄 수
  List<CsvGroupInfo> get groups;

  /// [columnIds]에 든 열만, 묶음 순서·열 순서대로 CSV 글(BOM 포함)로
  String build(Set<String> columnIds);
}

class CsvTable<T> implements CsvLayout {
  @override
  final String id;
  @override
  final String label;
  @override
  final String description;
  final List<T> rows;
  final List<CsvGroup<T>> tableGroups;
  const CsvTable({required this.id, required this.label, required this.description, required this.rows, required this.tableGroups});

  @override
  int get count => rows.length;

  @override
  List<CsvGroupInfo> get groups => [
        for (final g in tableGroups) CsvGroupInfo(g.id, g.label, g.hint, [for (final c in g.columns) (c.id, c.label, c.defaultOn)]),
      ];

  @override
  String build(Set<String> columnIds) {
    final picked = [
      for (final g in tableGroups)
        for (final c in g.columns)
          if (columnIds.contains(c.id)) c,
    ];
    return toCsv([for (final c in picked) c.label], [
      for (final r in rows) [for (final c in picked) c.value(r)],
    ]);
  }
}

/// 처음 켜 둘 열 (기억해 둔 선택이 없을 때)
Set<String> csvDefaultColumnIds(CsvLayout l) => {
      for (final g in l.groups)
        for (final c in g.columns)
          if (c.$3) c.$1,
    };

/// 파일 이름 — '플랫폼6 보드카페 게임 목록_2026-12-12.csv' (<매장 이름> <종류>_날짜). 파일 이름에 못 쓰는 글자는 _, 띄어쓰기는 그대로
String csvFileNameToday(String kind, String storeName, DateTime now) {
  final day = csvDateTime(now).substring(0, 10);
  final raw = '${storeName.trim()} ${kind}_$day.csv'.trim();
  return raw.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
}

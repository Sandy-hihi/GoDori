/// 354차: 관리자 웹 음식 메뉴 관리 → 더보기 → 'CSV 내려받기' — 메뉴 목록(카테고리·옵션 포함)을 열을 골라 CSV로.
/// 두 가지 모양: ①메뉴 한 줄(옵션은 한 칸에 요약) ②옵션 한 줄(엑셀 필터·피벗용).
/// 화면이 이미 받아 둔 목록으로만 만들어요(읽기 0).
library;

import 'package:boardpad/utils/csv_layout.dart';
import 'package:boardpad/utils/menu_order.dart';

String _s(Object? v) => v == null ? '' : v.toString().trim();

int _price(Object? v) => int.tryParse(_s(v)) ?? 0;

Map<String, dynamic> _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

String _tr(Map<String, dynamic> m, String lang, String field) {
  final t = m['translations'];
  final l = t is Map ? t[lang] : null;
  final v = l is Map ? l[field] : null;
  return v is String ? v.trim() : '';
}

List<Map<String, dynamic>> _groups(Map<String, dynamic> menu) {
  final raw = menu['optionGroups'];
  return [if (raw is List) for (final g in raw) if (g is Map) _map(g)];
}

List<Map<String, dynamic>> _options(Map<String, dynamic> group) {
  final raw = group['options'];
  return [if (raw is List) for (final o in raw) if (o is Map) _map(o)];
}

/// '온도*: ICE, HOT; 추가: 샷 추가+500' — 메뉴 '한꺼번에 추가'의 옵션 글 모양과 같음 (* 필수, +숫자 추가 금액)
String menuOptionsText(Map<String, dynamic> menu) {
  final parts = <String>[];
  for (final g in _groups(menu)) {
    final opts = [
      for (final o in _options(g))
        '${_s(o['name'])}${_price(o['price']) > 0 ? '+${_price(o['price'])}' : ''}',
    ];
    if (opts.isEmpty) continue;
    parts.add('${_s(g['groupName'])}${g['isRequired'] == true ? '*' : ''}: ${opts.join(', ')}');
  }
  return parts.join('; ');
}

/// 손님 패드와 같은 순서: 카테고리(카테고리 관리 순서, 목록에 없는 건 뒤에 가나다순) → 카테고리 안 순서(compareMenuOrder)
List<Map<String, dynamic>> sortMenusForCsv(Iterable<Map<String, dynamic>> menus, List<String> categoryOrder) {
  final extra = <String>{for (final m in menus) _s(m['category'])}..removeAll(categoryOrder);
  final order = [...categoryOrder, ...(extra.toList()..sort())];
  final index = {for (var i = 0; i < order.length; i++) order[i]: i};
  final list = menus.toList();
  list.sort((a, b) {
    final c = (index[_s(a['category'])] ?? order.length).compareTo(index[_s(b['category'])] ?? order.length);
    return c != 0 ? c : compareMenuOrder(a, b);
  });
  return list;
}

class _OptionRow {
  final Map<String, dynamic> menu;
  final Map<String, dynamic>? group;
  final Map<String, dynamic>? option;
  const _OptionRow(this.menu, this.group, this.option);
}

List<_OptionRow> _optionRowsOf(Map<String, dynamic> menu) {
  final gs = _groups(menu);
  if (gs.isEmpty) return [_OptionRow(menu, null, null)];
  final rows = <_OptionRow>[];
  for (final g in gs) {
    final os = _options(g);
    if (os.isEmpty) {
      rows.add(_OptionRow(menu, g, null));
    } else {
      for (final o in os) {
        rows.add(_OptionRow(menu, g, o));
      }
    }
  }
  return rows;
}

/// [categoryTranslations]: settings/categories 문서의 translations ({en: {카테고리: 번역}, zh, ja})
List<CsvLayout> menuCsvLayouts({
  required Iterable<Map<String, dynamic>> menus,
  required List<String> categoryOrder,
  Map<String, dynamic> categoryTranslations = const {},
}) {
  final sorted = sortMenusForCsv(menus, categoryOrder);
  const langs = [('en', '영어'), ('zh', '중국어'), ('ja', '일본어')];

  String catTr(Map<String, dynamic> m, String lang) {
    final l = categoryTranslations[lang];
    final v = l is Map ? l[_s(m['category'])] : null;
    return v is String ? v.trim() : '';
  }

  CsvColumn<Map<String, dynamic>> mcol(String id, String label, Object? Function(Map<String, dynamic>) v, {bool on = true}) =>
      CsvColumn<Map<String, dynamic>>(id, label, v, defaultOn: on);

  final menuTable = CsvTable<Map<String, dynamic>>(
    id: 'menus',
    label: '메뉴 한 줄',
    description: '메뉴 ${sorted.length}개를 한 줄씩. 옵션은 한 칸에 요약해요 (사람이 훑어보기 좋아요).',
    rows: sorted,
    tableGroups: [
      CsvGroup('basic', '기본', [
        mcol('category', '카테고리', (m) => _s(m['category'])),
        mcol('name', '메뉴명', (m) => _s(m['name'])),
        mcol('price', '가격', (m) => _price(m['price'])),
        mcol('soldOut', '판매 상태', (m) => m['isSoldOut'] == true ? '품절' : '판매중'),
      ]),
      CsvGroup(
        'options',
        '옵션',
        [
          mcol('options', '옵션 (그룹*: 선택+추가금; …)', menuOptionsText),
          mcol('optionGroupCount', '옵션 그룹 수', (m) => _groups(m).length, on: false),
        ],
        hint: '필수 옵션 그룹은 이름 뒤에 *, 추가 금액은 +숫자예요. 메뉴 「한꺼번에 추가」의 옵션 글과 같은 모양이에요.',
      ),
      CsvGroup(
        'trans',
        '번역 (영어·중국어·일본어)',
        [
          for (final l in langs) mcol('name_${l.$1}', '메뉴명 (${l.$2})', (m) => _tr(m, l.$1, 'name'), on: false),
          for (final l in langs) mcol('category_${l.$1}', '카테고리 (${l.$2})', (m) => catTr(m, l.$1), on: false),
        ],
        hint: '손님 패드가 외국어 화면에서 보여주는 글이에요. 아직 번역이 없으면 빈칸이에요.',
      ),
      CsvGroup('etc', '기타', [
        mcol('imageUrl', '사진 주소', (m) => _s(m['imageUrl']), on: false),
      ]),
    ],
  );

  // 옵션이 없는 메뉴도 한 줄은 남겨요 (옵션 칸만 빈칸)
  final optionRows = <_OptionRow>[for (final m in sorted) ..._optionRowsOf(m)];
  CsvColumn<_OptionRow> ocol(String id, String label, Object? Function(_OptionRow) v, {bool on = true}) =>
      CsvColumn<_OptionRow>(id, label, v, defaultOn: on);
  final optionTable = CsvTable<_OptionRow>(
    id: 'menuOptions',
    label: '옵션 한 줄',
    description: '옵션 하나가 한 줄이에요. 엑셀 필터·피벗으로 옵션별로 보기 좋아요. (옵션 없는 메뉴도 한 줄은 있어요)',
    rows: optionRows,
    tableGroups: [
      CsvGroup('menu', '메뉴', [
        ocol('category', '카테고리', (r) => _s(r.menu['category'])),
        ocol('name', '메뉴명', (r) => _s(r.menu['name'])),
        ocol('price', '메뉴 가격', (r) => _price(r.menu['price'])),
        ocol('soldOut', '판매 상태', (r) => r.menu['isSoldOut'] == true ? '품절' : '판매중', on: false),
      ]),
      CsvGroup('option', '옵션', [
        ocol('groupName', '옵션 그룹', (r) => r.group == null ? '' : _s(r.group!['groupName'])),
        ocol('required', '필수 선택', (r) => r.group == null ? null : r.group!['isRequired'] == true),
        ocol('maxSelect', '최대 선택 수', (r) => r.group == null ? null : (int.tryParse(_s(r.group!['maxSelect'])) ?? 1)),
        ocol('optionName', '옵션명', (r) => r.option == null ? '' : _s(r.option!['name'])),
        ocol('optionPrice', '추가 금액', (r) => r.option == null ? null : _price(r.option!['price'])),
        ocol('source', '옵션 출처 (옵션 목록/메뉴 전용)', (r) => r.group == null ? '' : ('${r.group!['libraryId'] ?? ''}'.isNotEmpty ? '옵션 목록' : '메뉴 전용'), on: false),
      ]),
      CsvGroup(
        'trans',
        '번역 (영어·중국어·일본어)',
        [
          for (final l in langs) ocol('name_${l.$1}', '메뉴명 (${l.$2})', (r) => _tr(r.menu, l.$1, 'name'), on: false),
          for (final l in langs) ocol('group_${l.$1}', '옵션 그룹 (${l.$2})', (r) => r.group == null ? '' : _tr(r.group!, l.$1, 'groupName'), on: false),
          for (final l in langs) ocol('option_${l.$1}', '옵션명 (${l.$2})', (r) => r.option == null ? '' : _tr(r.option!, l.$1, 'name'), on: false),
        ],
        hint: '손님 패드가 외국어 화면에서 보여주는 글이에요. 아직 번역이 없으면 빈칸이에요.',
      ),
    ],
  );
  return [menuTable, optionTable];
}

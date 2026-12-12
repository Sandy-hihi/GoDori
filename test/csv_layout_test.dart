import 'package:flutter_test/flutter_test.dart';
import 'package:boardpad/utils/csv_layout.dart';
import 'package:boardpad/utils/game_csv.dart';
import 'package:boardpad/utils/menu_csv.dart';

void main() {
  test('게임 CSV: 고른 열만, 이름 가나다순, AI 소개글·번역·출처', () {
    final layout = gameCsvLayout([
      {
        'title': '카탄',
        'description': '무역\n건설',
        'descriptionSource': 'ai',
        'translations': {
          'en': {'description': 'Trade and build'},
        },
      },
      {'title': '가이아', 'description': '직접 쓴 글', 'descriptionSource': 'manual'},
    ]);
    expect(layout.count, 2);
    final csv = layout.build({'title', 'description', 'descSource', 'description_en'});
    expect(
      csv,
      '﻿게임 이름,소개(자세한 설명),소개 출처 (AI/직접 작성),소개 (영어)\r\n'
      '가이아,직접 쓴 글,직접 작성,\r\n'
      '카탄,"무역\n건설",AI,Trade and build\r\n',
    );
  });

  test('게임 CSV: 처음에는 소개글·번역 열이 꺼져 있음', () {
    final ids = csvDefaultColumnIds(gameCsvLayout(const []));
    expect(ids, contains('title'));
    expect(ids, isNot(contains('description')));
    expect(ids, isNot(contains('description_en')));
  });

  final menus = [
    {
      'category': '커피',
      'name': '아메리카노',
      'price': 3500,
      'optionGroups': [
        {
          'groupName': '온도',
          'isRequired': true,
          'options': [
            {'name': 'ICE', 'price': 0},
            {'name': 'HOT', 'price': 0},
          ],
        },
        {
          'groupName': '추가',
          'options': [
            {'name': '샷 추가', 'price': 500},
          ],
        },
      ],
    },
    {'category': '디저트', 'name': '치즈케이크', 'price': 5500},
  ];

  test('메뉴 CSV: 메뉴 한 줄 — 카테고리 순서대로, 옵션은 한 칸에 요약', () {
    final layouts = menuCsvLayouts(menus: menus.reversed, categoryOrder: const ['커피', '디저트']);
    expect(layouts.length, 2);
    expect(layouts[0].count, 2);
    expect(
      layouts[0].build({'category', 'name', 'price', 'options'}),
      '﻿카테고리,메뉴명,가격,옵션 (그룹*: 선택+추가금; …)\r\n'
      '커피,아메리카노,3500,"온도*: ICE, HOT; 추가: 샷 추가+500"\r\n'
      '디저트,치즈케이크,5500,\r\n',
    );
  });

  test('메뉴 CSV: 옵션 한 줄 — 옵션 없는 메뉴도 한 줄', () {
    final layouts = menuCsvLayouts(menus: menus, categoryOrder: const ['커피', '디저트']);
    expect(layouts[1].count, 4);
    expect(
      layouts[1].build({'name', 'groupName', 'optionName', 'optionPrice'}),
      '﻿메뉴명,옵션 그룹,옵션명,추가 금액\r\n'
      '아메리카노,온도,ICE,0\r\n'
      '아메리카노,온도,HOT,0\r\n'
      '아메리카노,추가,샷 추가,500\r\n'
      '치즈케이크,,,\r\n',
    );
  });

  test('메뉴 CSV: 카테고리 목록에 없는 카테고리는 뒤에, 번역 열', () {
    final layouts = menuCsvLayouts(
      menus: [
        {'category': '새것', 'name': 'B', 'price': 1},
        {'category': '커피', 'name': 'A', 'price': 2, 'translations': {'en': {'name': 'Americano'}}},
      ],
      categoryOrder: const ['커피'],
      categoryTranslations: const {'en': {'커피': 'Coffee'}},
    );
    expect(
      layouts[0].build({'name', 'name_en', 'category_en'}),
      '﻿메뉴명,메뉴명 (영어),카테고리 (영어)\r\n'
      'A,Americano,Coffee\r\n'
      'B,,\r\n',
    );
  });

  test('파일 이름: <매장 이름> 종류_날짜', () {
    final t = DateTime.utc(2026, 12, 12, 11, 0); // 한국 20:00
    expect(csvFileNameToday('게임 목록', '플랫폼6 보드카페', t), '플랫폼6 보드카페 게임 목록_2026-12-12.csv');
    expect(csvFileNameToday('메뉴 목록', 'A/B:카페', t), 'A_B_카페 메뉴 목록_2026-12-12.csv');
  });
}

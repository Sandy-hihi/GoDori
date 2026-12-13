/// 354차: 관리자 웹 보드게임 관리 → 더보기 → 'CSV 내려받기' — 게임 목록을 열을 골라 CSV로.
/// 화면이 이미 받아 둔 게임 목록으로만 만들어요(읽기 0). AI가 쓴 소개글(description·howTo·goodFor)과
/// 영어·중국어·일본어 번역(translations)도 고를 수 있어요.
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:boardpad/utils/csv_layout.dart';
import 'package:boardpad/utils/game_meta.dart';

String _s(Object? v) => v == null ? '' : v.toString().trim();

num? _n(Object? v) {
  if (v is num) return v;
  return num.tryParse(_s(v));
}

int? _i(Object? v) => _n(v)?.toInt();

/// translations[언어][칸] — 없으면 빈 글
String _tr(Map<String, dynamic> g, String lang, String field) {
  final t = g['translations'];
  final l = t is Map ? t[lang] : null;
  final v = l is Map ? l[field] : null;
  return v is String ? v.trim() : '';
}

/// 설명을 AI가 썼는지(서버가 'ai'), 사장님이 직접 썼거나 고쳤는지('manual')
String _descSource(Map<String, dynamic> g) => switch (_s(g['descriptionSource'])) {
      'ai' => 'AI',
      'manual' => '직접 작성',
      _ => '',
    };

DateTime? _date(Object? v) => v is Timestamp ? v.toDate() : null;

/// 게임 목록 → CSV 표. 이름 가나다순.
CsvLayout gameCsvLayout(Iterable<Map<String, dynamic>> games) {
  final rows = games.toList()..sort((a, b) => _s(a['title']).toLowerCase().compareTo(_s(b['title']).toLowerCase()));
  CsvColumn<Map<String, dynamic>> col(String id, String label, Object? Function(Map<String, dynamic>) v, {bool on = true}) =>
      CsvColumn<Map<String, dynamic>>(id, label, v, defaultOn: on);
  const langs = [('en', '영어'), ('zh', '중국어'), ('ja', '일본어')];
  const fields = [('description', '소개'), ('howTo', '간단 규칙'), ('goodFor', '이런 분께 추천')];
  return CsvTable<Map<String, dynamic>>(
    id: 'games',
    label: '게임 목록',
    description: '등록된 게임 ${rows.length}개를 이름 가나다순으로 내려받아요.',
    rows: rows,
    tableGroups: [
      CsvGroup('basic', '기본', [
        col('title', '게임 이름', (g) => _s(g['title'])),
        col('available', '대여 가능', (g) => g['isAvailable'] != false),
        col('recommended', '매장 추천', (g) => g['isRecommended'] == true),
        col('genres', '장르', (g) => gameGenres(g).join(' / ')),
      ]),
      CsvGroup('play', '인원·시간·난이도', [
        col('players', '인원', (g) => playersText(_i(g['minPlayers']), _i(g['maxPlayers']))),
        col('minPlayers', '최소 인원', (g) => _i(g['minPlayers']), on: false),
        col('maxPlayers', '최대 인원', (g) => _i(g['maxPlayers']), on: false),
        col('recommendedPlayers', '추천 인원', (g) => _s(g['recommendedPlayers'])),
        col('time', '플레이 시간', (g) => _s(g['time'])),
        col('difficulty', '난이도', (g) => difficultyKoName(gameDifficultyKey(g))),
      ]),
      CsvGroup('bgg', 'BGG', [
        col('geekId', 'BGG 번호(geek ID)', (g) => _s(g['geekId'])),
        col('bggName', 'BGG 영어 이름', (g) => _s(g['bggName'])),
        col('weight', 'BGG 난이도(weight)', (g) => _n(g['weight']), on: false),
        col('rank', 'BGG 순위', (g) => _n(g['rank']), on: false),
      ]),
      CsvGroup(
        'desc',
        '소개글 (AI가 쓴 것·직접 쓴 것)',
        [
          col('description', '소개(자세한 설명)', (g) => _s(g['description']), on: false),
          col('howTo', '간단 규칙', (g) => _s(g['howTo']), on: false),
          col('goodFor', '이런 분께 추천', (g) => _s(g['goodFor']), on: false),
          col('descSource', '소개 출처 (AI/직접 작성)', _descSource, on: false),
        ],
        hint: '「영어 이름·설명 채우기 (AI)」로 채운 글과 사장님이 고친 글이 같이 나와요. 출처 열로 구분할 수 있어요.',
      ),
      CsvGroup(
        'trans',
        '번역 (영어·중국어·일본어)',
        [
          for (final f in fields)
            for (final l in langs) col('${f.$1}_${l.$1}', '${f.$2} (${l.$2})', (g) => _tr(g, l.$1, f.$1), on: false),
        ],
        hint: '손님 패드가 외국어 화면에서 보여주는 글이에요. 아직 번역이 없으면 빈칸이에요.',
      ),
      CsvGroup('etc', '기타', [
        col('location', '게임 위치', (g) => _s(g['location']), on: false),
        col('tags', '태그', (g) => _s(g['tags']), on: false),
        col('pickNote', '매장 추천 한마디', (g) => _s(g['pickNote']), on: false),
        col('staffPick', '알바 추천', (g) => g['staffPick'] == true, on: false),
        col('staffPickName', '알바 추천 이름', (g) => _s(g['staffPickName']), on: false),
        col('staffPickNote', '알바 추천 한마디', (g) => _s(g['staffPickNote']), on: false),
        col('expansion', '확장판', (g) => g['expansion'] == true, on: false),
        col('imageUrl', '사진 주소', (g) => _s(g['imageUrl']), on: false),
        col('created', '등록일', (g) => _date(g['timestamp']), on: false),
      ]),
    ],
  );
}

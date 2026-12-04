import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'guest_messages.dart';

/// Stable Korean values remain in filters, stored results and order payloads.
class GuestLanguage extends ChangeNotifier {
  GuestLanguage._();
  static final instance = GuestLanguage._();
  static const codes = ['ko', 'en', 'zh', 'ja'];
  static const names = ['한국어', 'English', '中文', '日本語'];

  /// Pretendard에 없는 한자·가나를 그릴 글꼴 (앱에 넣은 부분 글꼴, 81차).
  /// 일본어일 땐 일본식 한자 모양이 먼저 나오게 JP를 앞에.
  List<String> get fontFallback =>
      code == 'ja' ? const ['NotoSansJP', 'NotoSansSC'] : const ['NotoSansSC', 'NotoSansJP'];
  String code = 'ko';

  /// 로그인 때 고른 언어 (81차) — 토스 포스에서 그 방 결제가 끝나면 이 언어로 돌아감
  String defaultCode = 'ko';
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('guest_language');
      if (codes.contains(saved)) code = saved!;
      final def = prefs.getString('guest_language_default');
      defaultCode = codes.contains(def) ? def! : code;
    } catch (_) {
      /* Keep Korean when device storage is unavailable. */
    }
  }

  /// 패드 로그인 성공 때 부름 — 지금 언어를 기본 언어로 저장
  Future<void> rememberDefault() async {
    defaultCode = code;
    try {
      await (await SharedPreferences.getInstance()).setString('guest_language_default', code);
    } catch (_) {
      /* The default still works for the current session. */
    }
  }

  /// 손님이 바꾼 언어를 기본 언어로 되돌림 (방 결제 끝, 81차)
  Future<void> resetToDefault() => select(defaultCode);

  Future<void> select(String value) async {
    if (!codes.contains(value) || value == code) return;
    code = value;
    notifyListeners();
    try {
      await (await SharedPreferences.getInstance()).setString(
        'guest_language',
        value,
      );
    } catch (_) {
      /* The selection still works for the current session. */
    }
  }

  /// 번역표에 똑같은 문장이 있을 때만 바꿈 (매장이 쓴 글 — 공지 제목·인사말 등, 81차).
  String translateExact(String text) {
    final i = codes.indexOf(code) - 1;
    if (i < 0) return text;
    return guestMessages[text.trim()]?[i] ?? text;
  }

  String translate(String text) {
    final i = codes.indexOf(code) - 1;
    if (i < 0) return text;
    final exact = guestMessages[text];
    if (exact != null) return exact[i];
    final custom = StoreTexts.of(code, text); // 168차: 사장님이 홈 화면에 쓴 글
    if (custom != null) return custom;
    // 224차: 방 이름 ('10번 방'·'카운터' → Room 10·사장님이 쓴 외국어 이름), 'OO으로 가져다드려요'
    final room = RoomLabels.of(i, text);
    if (room != null) return room;
    final deliver = RoomLabels.deliverPattern.firstMatch(text);
    if (deliver != null) {
      final r = RoomLabels.of(i, deliver[1]!);
      if (r != null) return ['Delivered to {x}', '送至{x}', '{x}にお届けします'][i].replaceAll('{x}', r);
    }
    final dated = _translateDateTime(text, i);
    if (dated != null) return dated;
    if (text.startsWith('전체 ')) {
      return ['All ', '全部', 'すべての'][i] + translate(text.substring(3));
    }
    for (final rule in _patterns) {
      final match = rule.$1.firstMatch(text);
      if (match != null) {
        return rule.$2[i].replaceAllMapped(
          RegExp(r'\{(\d+)\}'),
          (m) => match.group(int.parse(m[1]!)) ?? '',
        );
      }
    }
    return text;
  }
}

// 시계: formatDateKo '11월 7일 (토)' · formatTimeKo '오후 10:01' (home_common.dart, 81차)
final _dateKo = RegExp(r'^(\d{1,2})월 (\d{1,2})일 \(([월화수목금토일])\)$');
final _timeKo = RegExp(r'^(오전|오후) (\d{1,2}):(\d{2})$');
const _weekKo = ['월', '화', '수', '목', '금', '토', '일'];
const _weekEn = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _weekZh = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
const _weekJa = ['月', '火', '水', '木', '金', '土', '日'];
const _monthEn = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// i: 0 = en, 1 = zh, 2 = ja
String? _translateDateTime(String text, int i) {
  final d = _dateKo.firstMatch(text);
  if (d != null) {
    final m = int.parse(d[1]!), day = d[2]!, w = _weekKo.indexOf(d[3]!);
    if (m < 1 || m > 12 || w < 0) return null;
    return [
      '${_weekEn[w]}, ${_monthEn[m - 1]} $day',
      '$m月$day日（${_weekZh[w]}）',
      '$m月$day日（${_weekJa[w]}）',
    ][i];
  }
  final t = _timeKo.firstMatch(text);
  if (t != null) {
    final pm = t[1] == '오후', hm = '${t[2]}:${t[3]}';
    return [
      '$hm ${pm ? 'PM' : 'AM'}',
      '${pm ? '下午' : '上午'}$hm',
      '${pm ? '午後' : '午前'}$hm',
    ][i];
  }
  return null;
}

final _patterns = <(RegExp, List<String>)>[
  // 206차: 패드 팝업 공지 — 관리자가 고르는 미리 만든 문구(pad_notice.dart PadNoticePresets)
  (RegExp(r'^매장 마감까지 (\d+)분 남았어요\. 이용해 주셔서 감사합니다!$'), [
    'We close in {1} minutes. Thank you for visiting!',
    '距离闭店还有{1}分钟。感谢您的光临！',
    '閉店まであと{1}分です。ご利用ありがとうございます！',
  ]),
  (RegExp(r'^곧 주문 마감이에요\. 추가 주문은 (\d+)분 안에 해 주세요\.$'), [
    'Last orders soon. Please place any extra orders within {1} minutes.',
    '即将停止点单。如需加点，请在{1}分钟内下单。',
    'まもなくラストオーダーです。追加のご注文は{1}分以内にお願いします。',
  ]),
  (RegExp(r'^(.*)번 룸$'), ['Room {1}', '{1}号房', '{1}号室']),
  (RegExp(r'^(.*)번 룸으로 가져다드려요$'), ['Delivered to Room {1}', '送至{1}号房', '{1}号室にお届けします']),
  (RegExp(r'^(.*) 담았어요$'), ['{1} added to cart', '{1} 已加入购物车', '{1} を追加しました']),
  (RegExp(r'^(.*)은\(는\) 지금 품절이에요\.$'), ['{1} is sold out.', '{1} 已售罄。', '{1} は品切れです。']),
  (RegExp(r'^(.*)원 담기$'), ['Add · ₩{1}', '加入 · ₩{1}', '追加 · ₩{1}']),
  // 106차: 옵션 그룹 최대 고르기 개수
  (RegExp(r'^최대 (\d+)개$'), ['Up to {1}', '最多{1}个', '最大{1}個']),
  (RegExp(r'^최대 (\d+)개까지 고를 수 있어요$'), ['You can choose up to {1}.', '最多可选{1}个。', '最大{1}個まで選べます。']),
  (RegExp(r'^(\d+)개의 게임$'), ['{1} games', '{1}款游戏', '{1}件のゲーム']), // 159차: 정렬 기준 문구 뺌
  // 179차: 게임 목록 필터 버튼·창
  (RegExp(r'^필터 (\d+)$'), ['Filters {1}', '筛选 {1}', '絞り込み {1}']),
  (RegExp(r'^(\d+)개의 게임 보기$'), ['Show {1} games', '查看{1}款游戏', '{1}件のゲームを見る']),
  (RegExp(r'^(\d+)개의 게임 · 가나다순$'), ['{1} games · Korean name order', '{1}款游戏 · 韩文名称排序', '{1}件のゲーム・韓国語名順']),
  (RegExp(r'^이 테이블에 맞는 게임 (\d+)개를 골랐어요$'), ['Found {1} games for your table', '为本桌挑选了{1}款游戏', 'このテーブルに合うゲームを{1}件選びました']),
  (RegExp(r'^(\d+)순위$'), ['Rank {1}', '第{1}名', '{1}位']),
  // 157차: 룰 영상 재생 화면 (제목 줄 '<게임> 룰 설명', 배속 알림 '재생 속도 1.5배')
  (RegExp(r'^(.*) 룰 설명$'), ['{1} · How to play', '{1} · 规则说明', '{1}・ルール説明']),
  (RegExp(r'^재생 속도 ([\d.]+)배$'), ['Playback speed: {1}x', '播放速度：{1}倍', '再生速度：{1}倍']),

  (RegExp(r'^(\d+)~(\d+)인$'), ['{1}–{2} players', '{1}至{2}人', '{1}～{2}人']),
  (RegExp(r'^(\d+)인$'), ['{1} players', '{1}人', '{1}人']),
  (RegExp(r'^(\d+)분$'), ['{1} min', '{1}分钟', '{1}分']),
  (RegExp(r'^(\d+)시간$'), ['{1} hr', '{1}小时', '{1}時間']),
  // 159차: 게임 소요시간 '10~25분', '10 ~ 25분', '10-25분', '30분~1시간', '1~2시간', '1시간 30분', '60분 이상'
  (RegExp(r'^(\d+)\s*[~\-–～]\s*(\d+)\s*분$'), ['{1}–{2} min', '{1}～{2}分钟', '{1}～{2}分']),
  (RegExp(r'^(\d+)\s*분\s*[~\-–～]\s*(\d+)\s*시간$'), ['{1} min – {2} hr', '{1}分钟～{2}小时', '{1}分～{2}時間']),
  (RegExp(r'^(\d+)\s*[~\-–～]\s*(\d+)\s*시간$'), ['{1}–{2} hr', '{1}～{2}小时', '{1}～{2}時間']),
  (RegExp(r'^(\d+)\s*시간\s*(\d+)\s*분$'), ['{1} hr {2} min', '{1}小时{2}分钟', '{1}時間{2}分']),
  (RegExp(r'^(\d+)\s*분\s*이상$'), ['{1}+ min', '{1}分钟以上', '{1}分以上']),
  (RegExp(r'^(\d+)\s*시간\s*이상$'), ['{1}+ hr', '{1}小时以上', '{1}時間以上']),
  (RegExp(r'^(\d+)\s*분\s*이하$'), ['Up to {1} min', '{1}分钟以内', '{1}分以内']),
  (RegExp(r'^(\d+)\s*분\s*내외$'), ['About {1} min', '约{1}分钟', '約{1}分']),
  (RegExp(r'^약\s*(\d+)\s*분$'), ['About {1} min', '约{1}分钟', '約{1}分']),

  (RegExp(r'^(\d+)번 방$'), ['Room {1}', '{1}号房', '{1}号室']),
  (RegExp(r'^(\d+)인이상$'), ['{1}+ players', '{1}人以上', '{1}人以上']),
  (RegExp(r'^(\d+)명$'), ['{1} players', '{1}人', '{1}人']),
  (RegExp(r'^(\d+)번째 참가자$'), ['Player {1}', '参与者{1}', '参加者{1}']),
  (RegExp(r'^(\d+)번$'), ['Player {1}', '{1}号', '{1}番']),
  (RegExp(r'^(\d+)팀$'), ['Team {1}', '第{1}组', 'チーム{1}']),
  (RegExp(r'^(\d+)번째$'), ['Turn {1}', '第{1}位', '{1}番目']),
  (RegExp(r'^남은 인원: (\d+)명$'), ['Remaining: {1}', '剩余：{1}人', '残り：{1}人']),
  (RegExp(r'^랩 기록 \((\d+)\)$'), ['Laps ({1})', '分段记录（{1}）', 'ラップ記録（{1}）']),
  (
    RegExp(r'^(\d+)명에게 맞는 게임 · (\d+)개$'),
    ['Games for {1} players · {2}', '适合{1}人的游戏 · {2}款', '{1}人向けゲーム · {2}件'],
  ),
  (
    RegExp(r'^일행과 함께 · (\d+)번 방$'),
    ['Your group · Room {1}', '同行伙伴 · {1}号房', 'グループ · {1}号室'],
  ),
  (RegExp(r'^일행과 함께$'), ['Your group', '同行伙伴', 'グループ']),
  (
    RegExp(r'^승: (.*)\n패: (.*)\n(.*)$'),
    [
      'Winners: {1}\nLosers: {2}\n{3}',
      '赢家：{1}\n输家：{2}\n{3}',
      '勝者：{1}\n敗者：{2}\n{3}',
    ],
  ),
  (RegExp(r'^(.*) \(필수\)$'), ['{1} (required)', '{1}（必选）', '{1}（必須）']),
  (RegExp(r'^(.*) \(선택\)$'), ['{1} (optional)', '{1}（可选）', '{1}（任意）']),
  (
    RegExp(r'^판별 기록 · (\d+)판$'),
    ['Round history · {1}', '对局记录 · {1}局', '対戦記録 · {1}回'],
  ),
  (
    RegExp(r'^(\d+)판 · (.*)$'),
    ['Round {1} · {2}', '第{1}局 · {2}', '{1}回目 · {2}'],
  ),
  (
    RegExp(r'^(\d+)승 / (\d+)패$'),
    ['{1} wins / {2} losses', '{1}胜 / {2}负', '{1}勝 / {2}敗'],
  ),
  (
    RegExp(r'^현재 음료 내기 공동 당첨: (.*)$'),
    ['Drink bet — tied: {1}', '饮品打赌共同承担：{1}', 'ドリンク賭け・共同負担：{1}'],
  ),
  (
    RegExp(r'^현재 음료 내기 당첨: (.*)$'),
    ['Drink bet: {1}', '饮品打赌承担者：{1}', 'ドリンク賭け：{1}'],
  ),
  (RegExp(r'^(.*) 옵션 선택$'), ['{1} options', '{1} 选项', '{1} オプション']),
  // 134차 홈 위젯: 내 음식 상태 '외 2개' · 주문 '주문 3건'
  (RegExp(r'^외 (\d+)개$'), ['+{1} more', '等{1}项', 'ほか{1}点']),
  (RegExp(r'^주문 (\d+)건$'), ['{1} orders', '{1}笔订单', '注文{1}件']),
  // 143차: 인터넷 끊김 화면 자동 재시도
  (RegExp(r'^(\d+)초 뒤에 자동으로 다시 시도해요$'), ['Retrying automatically in {1}s', '{1}秒后自动重试', '{1}秒後に自動で再試行します']),
  (
    RegExp(r'^(.*) 담겼습니다\.$'),
    ['{1} added to cart.', '{1} 已加入购物车。', '{1} をカートに追加しました。'],
  ),
  (RegExp(r'^(\d+)원 담기$'), ['Add · ₩{1}', '加入 · ₩{1}', '追加 · ₩{1}']),
  // 91차: 패드 로그인 오류 문구 중 숫자·코드가 섞인 것 (DEF-007)
  (
    RegExp(r'^이 매장의 방 번호는 (\d+)~(\d+)번이에요\. \(관리자는 0\)$'),
    ['Room numbers for this store are {1}–{2}. (Admin: 0)', '本店房间号为{1}至{2}号。（管理员为0）', 'この店舗の部屋番号は{1}～{2}番です。（管理者は0）'],
  ),
  (
    RegExp(r'^로그인 서버에 문제가 있어요\. 잠시 후 다시 시도해 주세요\. \((\d+)\)$'),
    ['There is a problem with the sign-in server. Please try again shortly. ({1})', '登录服务器出现问题，请稍后再试。（{1}）', 'ログインサーバーに問題があります。しばらくしてからもう一度お試しください。（{1}）'],
  ),
  (
    RegExp(r'^요청을 처리하지 못했어요\. \((\d+)\)$'),
    ['Could not process the request. ({1})', '无法处理请求。（{1}）', 'リクエストを処理できませんでした。（{1}）'],
  ),
  (
    RegExp(r'^로그인하지 못했어요\. 잠시 후 다시 시도해 주세요\. \((.+)\)$'),
    ['Could not sign in. Please try again shortly. ({1})', '登录失败，请稍后再试。（{1}）', 'ログインできませんでした。しばらくしてからもう一度お試しください。（{1}）'],
  ),
  (RegExp(r'^(.*?)([\d,]+)\s*원(.*)$'), ['{1}₩{2}{3}', '{1}₩{2}{3}', '{1}₩{2}{3}']),
];

String guestTr(BuildContext context, String text) {
  GuestLocaleScope.maybeWatch(context);
  return GuestLanguage.instance.translate(text);
}

/// Optional translated fields: translations.en.title, translations.zh.name, etc.
/// Original data is retained when the selected translation is missing.
String guestField(BuildContext context, Map data, String field) {
  GuestLocaleScope.maybeWatch(context);
  final translations = data['translations'];
  final localized = translations is Map
      ? translations[GuestLanguage.instance.code]
      : null;
  // 159차: 게임 이름은 한국어가 아니면(영어·중국어·일본어 모두) BGG 공식 영어 이름(bggName) — 번역하지 않음
  // 167차: 162차에 넣었던 중국어·일본어 이름(nameZh·nameJa)은 쓰지 않음 — 사용자 결정(159차 7번): 외국어는 모두 영어 이름
  //   (데이터는 게임 문서에 남아 있음 — 나중에 쓰고 싶으면 여기서 다시)
  if (field == 'title' && GuestLanguage.instance.code != 'ko') {
    final bggName = data['bggName'];
    if (bggName is String && bggName.trim().isNotEmpty) return bggName;
  }
  final value = localized is Map ? localized[field] : null;
  if (value is String && value.trim().isNotEmpty) return value;
  // 159차: 소요시간 '10~25분' 같은 글은 아래 패턴 번역 (게임 문서에는 번역이 없음)
  if (field == 'time') return GuestLanguage.instance.translate((data[field] ?? '').toString());
  return (data[field] ?? '').toString();
}

/// 159차: 매장이 만든 게임 장르 이름 번역 — settings/genres.translations[언어][장르] (서버 자동 번역, translate.js).
/// 손님 게임 목록이 장르 문서를 받을 때 [GenreNames.update]로 넣음. 없으면 고정 번역표(guestMessages), 그것도 없으면 원래 이름
/// 168차: 사장님이 홈 화면 꾸미기에 쓴 글(인사말·자유 문구·안내·사진 카드 한 줄 멘트·QR 문구·배너 글)의 번역.
/// settings/homeLayout.textTranslations { en: { 원문: 번역 }, zh, ja } — 서버 functions/src/translate.js가 채움,
/// HomeLayoutService.watch가 읽어 넣음. GuestLanguage.translate가 고정 번역표(guestMessages) 다음에 찾음.
class StoreTexts {
  static Map<String, dynamic> _tr = const {};
  static void update(Object? translations) {
    _tr = translations is Map ? Map<String, dynamic>.from(translations) : const {};
  }

  static String? of(String code, String text) {
    final m = _tr[code];
    if (m is! Map) return null;
    final v = m[text] ?? m[text.trim()];
    return v is String && v.trim().isNotEmpty ? v : null;
  }
}

/// 224차: 방 이름의 외국어 — RoomNamesService(services/room_settings_service.dart)가 settings/rooms를 읽어 넣음.
/// { 한국어 이름: [en, zh, ja] }. 아직 안 읽었으면 '10번 룸'·'10번 방'만 Room 10으로
class RoomLabels {
  static Map<String, List<String>> _m = const {};
  static void update(Map<String, List<String>> table) => _m = table;
  static final _fallback = RegExp(r'^(\d+)번 (?:룸|방)$');
  static final deliverPattern = RegExp(r'^(.+?)(?:으로|로) 가져다드려요$');

  static String? of(int i, String text) {
    final t = text.trim();
    final hit = _m[t];
    if (hit != null) return hit[i];
    final m = _fallback.firstMatch(t);
    if (m == null) return null;
    return ['Room {1}', '{1}号房', '{1}号室'][i].replaceAll('{1}', m[1]!);
  }
}

class GenreNames {
  static Map<String, dynamic> _tr = const {};
  static void update(Object? translations) {
    _tr = translations is Map ? Map<String, dynamic>.from(translations) : const {};
  }

  static String of(BuildContext context, String genre) {
    GuestLocaleScope.maybeWatch(context);
    final code = GuestLanguage.instance.code;
    if (code == 'ko') return genre;
    final m = _tr[code];
    var v = m is Map ? m[genre] : null;
    // 167차: 앞뒤 공백이 다른 같은 장르도 찾음
    if (v is! String && m is Map) {
      final k = genre.trim();
      for (final e in m.entries) {
        if ('${e.key}'.trim() == k) {
          v = e.value;
          break;
        }
      }
    }
    if (v is String && v.trim().isNotEmpty) return v;
    return GuestLanguage.instance.translate(genre);
  }
}

class GuestLocaleScope extends InheritedNotifier<GuestLanguage> {
  GuestLocaleScope({super.key, required super.child})
    : super(notifier: GuestLanguage.instance);
  static void maybeWatch(BuildContext context) {
    context.dependOnInheritedWidgetOfExactType<GuestLocaleScope>();
  }
}

/// Translation at presentation time keeps domain values and user input intact.
/// 198차: 한국어 줄바꿈을 낱말 단위로 (CSS word-break: keep-all처럼)
/// Flutter는 한글을 글자마다 끊을 수 있어서 '…가져다 드려' / '요!'처럼 낱말 끝 글자만 다음 줄로 넘어갔음.
/// 한글이 낀 이웃 글자 사이에 보이지 않는 '끊지 마' 표시(U+2060 WORD JOINER)를 넣어 띄어쓰기에서만 줄이 바뀌게 함.
/// - 한글이 없는 글(영어·중국어·일본어)은 그대로 — 중국어·일본어는 띄어쓰기가 없어 글자마다 끊겨야 함
/// - 이모지·특수 기호 옆에는 안 넣음(이모지 이어 붙이기가 깨지지 않게) — 한글 + 한글, 한글 + 영문·숫자·문장부호만
/// - 한 낱말이 칸보다 길면 Flutter가 알아서 그 낱말 안에서 끊음
String koreanKeepAll(String text) {
  if (!_hangul.hasMatch(text)) return text;
  final runes = text.runes.toList();
  final out = StringBuffer();
  for (var i = 0; i < runes.length; i++) {
    final r = runes[i];
    out.writeCharCode(r);
    if (i + 1 < runes.length) {
      final n = runes[i + 1];
      final joinable = (_isHangulRune(r) && (_isHangulRune(n) || _isPlainRune(n))) ||
          (_isPlainRune(r) && _isHangulRune(n));
      if (joinable) out.writeCharCode(0x2060);
    }
  }
  return out.toString();
}

final _hangul = RegExp('[\uAC00-\uD7A3\u1100-\u11FF\u3130-\u318F]');
bool _isHangulRune(int r) => (r >= 0xAC00 && r <= 0xD7A3) || (r >= 0x1100 && r <= 0x11FF) || (r >= 0x3130 && r <= 0x318F);
// 띄어쓰기·줄바꿈이 아닌 기본 라틴 글자(영문·숫자·!?.,)·( 등) — '10번', '(화)', '요!'
bool _isPlainRune(int r) => r > 0x20 && r < 0x7F;

class GuestText extends StatelessWidget {
  const GuestText(
    this.data, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.koreanLinesOnly = false,
  });
  final String data;

  /// 199차: 사장님이 관리자 웹에서 Enter로 나눈 줄은 한국어 화면에서만 — 외국어 번역은 길이가 달라서
  /// 줄바꿈을 띄어쓰기로 바꾸고 자동으로 줄을 바꿈(사진 카드 멘트·와이파이 안내)
  final bool koreanLinesOnly;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool? softWrap;

  /// 198차: 한국어 낱말 단위 줄바꿈(koreanKeepAll) 켜기. 시험(test/flutter_test_config.dart)에서만 꺼서
  /// find.text('직원 호출')처럼 글자 그대로 찾는 예전 시험이 보이지 않는 표시 때문에 못 찾는 일이 없게 함
  static bool keepKoreanWords = true;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: GuestLanguage.instance,
    builder: (context, _) {
      var text = GuestLanguage.instance.translate(data);
      if (koreanLinesOnly && GuestLanguage.instance.code != 'ko') {
        text = text.replaceAll(RegExp(r'\s*\n\s*'), ' ');
      }
      // 198차: 한국어는 낱말 단위 줄바꿈 — 화면에 그리는 글에만 보이지 않는 표시를 넣고, 화면 읽기(접근성)는 원래 글
      final shown = keepKoreanWords ? koreanKeepAll(text) : text;
      return Text(
        shown,
        style: style,
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: overflow,
        softWrap: softWrap,
        semanticsLabel: identical(shown, text) ? null : text,
      );
    },
  );
}

// ── 언어 고르기 (82차 다시 만듦) ──
// 예전엔 Flutter 기본 팝업 메뉴(작은 분홍빛 목록)라 패드 디자인과 따로 놀았음
// → 사이드바 메뉴와 같은 모양의 줄 + 누르면 패드 색감의 큰 선택 창(버튼 4개)
// 색은 홈 화면(home_theme.dart)과 같은 값 — l10n이 화면 파일들을 불러오지 않게 여기 따로 둠
const _ink = Color(0xFF26211C);
const _bg = Color(0xFFF4F0E8);
const _orange = Color(0xFFE2711D);
const _muted = Color(0xFF7A7266);
const _line = Color(0xFFE6E1D7);
const _langSub = ['Korean', 'English', 'Chinese', 'Japanese'];

/// 언어 버튼 문구 — 한국어를 모르는 외국인도 번역 버튼인 줄 알도록 지금 언어와 상관없이 늘 'Language'
const _buttonLabel = 'Language';

/// 언어 선택 창 — 손님이 어느 언어를 쓰고 있든 알아보게 제목은 여러 언어로 고정
Future<void> showGuestLanguagePicker(BuildContext context) => showDialog<void>(
  context: context,
  barrierColor: Colors.black.withValues(alpha: 0.45),
  builder: (_) => const _GuestLanguageDialog(),
);

class _GuestLanguageDialog extends StatelessWidget {
  const _GuestLanguageDialog();

  @override
  Widget build(BuildContext context) {
    final current = GuestLanguage.instance.code;
    return Dialog(
      backgroundColor: _bg,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 24, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: _orange.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.translate_rounded, color: _orange),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '언어 / Language',
                          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: _ink),
                        ),
                        SizedBox(height: 2),
                        Text('语言 · 言語', style: TextStyle(fontSize: 14, color: _muted)),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, color: _muted),
                  ),
                ],
              ),
              const SizedBox(height: 22),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: GridView.count(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisCount: 2,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 2.4,
                  children: [
                    for (var i = 0; i < GuestLanguage.codes.length; i++)
                      _LanguageTile(
                        name: GuestLanguage.names[i],
                        sub: _langSub[i],
                        selected: GuestLanguage.codes[i] == current,
                        onTap: () {
                          GuestLanguage.instance.select(GuestLanguage.codes[i]);
                          Navigator.pop(context);
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LanguageTile extends StatelessWidget {
  const _LanguageTile({required this.name, required this.sub, required this.selected, required this.onTap});
  final String name;
  final String sub;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(18);
    return Material(
      color: selected ? _orange : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: selected ? BorderSide.none : const BorderSide(color: _line),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: selected ? Colors.white : _ink),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      sub,
                      style: TextStyle(fontSize: 13, color: selected ? Colors.white.withValues(alpha: 0.85) : _muted),
                    ),
                  ],
                ),
              ),
              if (selected) const Icon(Icons.check_circle_rounded, color: Colors.white),
            ],
          ),
        ),
      ),
    );
  }
}

/// 언어 버튼. 기본 = 작은 알약(패드 로그인 화면·사이드바를 끈 홈 오른쪽 위),
/// GuestLanguageButton.sidebar = 사이드바 메뉴 줄과 같은 모양(직원 호출 위)
class GuestLanguageButton extends StatelessWidget {
  const GuestLanguageButton({super.key}) : color = null, _sidebar = false;

  /// 사이드바용 — color: 사이드바 글자색
  const GuestLanguageButton.sidebar({super.key, required Color this.color}) : _sidebar = true;

  final Color? color;
  final bool _sidebar;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: GuestLanguage.instance,
    builder: (context, _) => _sidebar ? _buildSidebar(context) : _buildPill(context),
  );

  Widget _buildSidebar(BuildContext context) {
    final fg = color ?? _ink;
    return Material(
      color: fg.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => showGuestLanguagePicker(context),
        child: SizedBox(
          height: 56,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                Icon(Icons.translate_rounded, size: 22, color: fg),
                const SizedBox(width: 10),
                // 249차: 'Language'가 좁은 사이드바에서 잘리던 것 — 글자 17 → 15, 그래도 좁으면 잘리지 않고 작아짐
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _buttonLabel,
                      maxLines: 1,
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: fg),
                    ),
                  ),
                ),
                Icon(Icons.unfold_more_rounded, size: 18, color: fg.withValues(alpha: 0.6)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPill(BuildContext context) {
    final radius = BorderRadius.circular(22);
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: radius, side: const BorderSide(color: _line)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => showGuestLanguagePicker(context),
        child: SizedBox(
          height: 42,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.translate_rounded, size: 18, color: _ink),
                const SizedBox(width: 8),
                Text(_buttonLabel, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: _ink)),
                const SizedBox(width: 2),
                const Icon(Icons.expand_more_rounded, size: 18, color: _muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

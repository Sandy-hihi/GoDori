import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:boardpad/l10n/guest_language.dart';
import 'package:boardpad/services/store_scope.dart';

/// 206차: 매장 전체 패드 팝업 공지
///
/// 저장: stores/{매장}/settings/padNotice = {
///   id: 보낸 시각(밀리초 문자열 — 같은 글을 다시 보내도 새 공지로 뜸), text, sentAt, expiresAt,
///   textTranslations?: { en: { 원문: 번역 }, zh, ja } }
/// - 관리자(관리자 웹 '패드 공지 보내기' · 관리자 패드 주문현황 [패드 공지])가 보냄 — firestore.rules settings 쓰기 목록 'padNotice'
/// - 손님 패드(방 1번 이상)가 문서 하나를 구독(PadNoticeOverlay) → 새 id이고 expiresAt 전이면 어느 화면이든 큰 창.
///   손님이 [확인]을 누르거나 expiresAt이 지나거나 관리자가 [지금 내리기](문서 지움)를 하면 닫힘.
/// - 번역(214차): ① 기본 문구는 앱 번역표(guest_messages.dart·guest_language.dart 패턴) — 비용 없음
///   ② 사장님이 고쳐 저장한 문구는 저장할 때 한 번만 서버가 번역(settings/padNoticePresets.textTranslations) →
///      보낼 때 그 번역을 공지에 같이 넣음 — 보낼 때마다 번역하지 않음
///   ③ 그 자리에서 직접 쓴 글만 보낼 때 서버 자동 번역(functions/src/translate.js noticeOf, 몇 초 뒤)
class PadNotice {
  final String id;
  final String text;
  final DateTime? expiresAt;
  final Map<String, dynamic> translations;

  const PadNotice({required this.id, required this.text, this.expiresAt, this.translations = const {}});

  static PadNotice? fromData(Map<String, dynamic>? d) {
    if (d == null) return null;
    final id = (d['id'] ?? '').toString();
    final text = (d['text'] ?? '').toString().trim();
    if (id.isEmpty || text.isEmpty) return null;
    final exp = d['expiresAt'];
    final tr = d['textTranslations'];
    return PadNotice(
      id: id,
      text: text,
      expiresAt: exp is Timestamp ? exp.toDate() : null,
      translations: tr is Map ? Map<String, dynamic>.from(tr) : const {},
    );
  }

  bool activeAt(DateTime now) => expiresAt == null || now.isBefore(expiresAt!);

  /// 손님 언어로 — 공지에 든 번역 → 앱 번역표(기본 문구) → 원문
  String textFor(String code) {
    if (code == 'ko') return text;
    final m = translations[code];
    final v = m is Map ? m[text] : null;
    if (v is String && v.trim().isNotEmpty) return v;
    return GuestLanguage.instance.translate(text);
  }
}

/// 미리 만든 문구 하나. text에 {N}이 있으면 보낼 때 '남은 시간(분)'을 골라 숫자로 바꿈
class PadNoticePreset {
  final String label;
  final String text;
  const PadNoticePreset(this.label, this.text);

  static const minutesMark = '{N}';
  bool get usesMinutes => text.contains(minutesMark);
  String textWith(int minutes) => text.replaceAll(minutesMark, '$minutes');

  Map<String, dynamic> toJson() => {'label': label, 'text': text};

  static PadNoticePreset? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final text = (raw['text'] ?? '').toString().trim();
    if (text.isEmpty) return null;
    final label = (raw['label'] ?? '').toString().trim();
    return PadNoticePreset(label.isEmpty ? (text.length > 10 ? '${text.substring(0, 10)}…' : text) : label, text);
  }

  @override
  bool operator ==(Object other) => other is PadNoticePreset && other.label == label && other.text == text;

  @override
  int get hashCode => Object.hash(label, text);
}

/// 기본 문구 — 번역이 앱에 들어 있음(guest_messages.dart, 마감 두 개는 guest_language.dart 패턴)
const List<PadNoticePreset> defaultPadNoticePresets = [
  PadNoticePreset('마감 N분 전', '매장 마감까지 {N}분 남았어요. 이용해 주셔서 감사합니다!'),
  PadNoticePreset('주문 마감 N분 전', '곧 주문 마감이에요. 추가 주문은 {N}분 안에 해 주세요.'),
  PadNoticePreset('커피 기계 청소', '커피 기계 청소 중이라 잠시 커피 주문이 어려워요. 조금만 기다려 주세요!'),
  PadNoticePreset('주방 정리', '주방 정리 중이라 잠시 음식 주문이 어려워요. 조금만 기다려 주세요!'),
  PadNoticePreset('잠시 주문 불가', '잠시 주문이 어려워요. 조금만 기다려 주세요!'),
];

/// 214차: 매장이 고쳐 저장한 문구 목록 (settings/padNoticePresets { items: [{label, text}], textTranslations })
class PadNoticePresetList {
  final List<PadNoticePreset> items;
  final Map<String, dynamic> translations; // { en: { 문구(그대로, {N} 포함): 번역 }, zh, ja }
  final bool custom; // 매장이 저장한 목록인지 (아니면 기본 문구)
  const PadNoticePresetList(this.items, {this.translations = const {}, this.custom = false});

  static const defaults = PadNoticePresetList(defaultPadNoticePresets);

  static PadNoticePresetList fromData(Map<String, dynamic>? d) {
    final raw = d?['items'];
    if (raw is! List) return defaults;
    final items = raw.map(PadNoticePreset.fromJson).whereType<PadNoticePreset>().toList();
    final tr = d?['textTranslations'];
    return PadNoticePresetList(items, translations: tr is Map ? Map<String, dynamic>.from(tr) : const {}, custom: true);
  }

  /// 보낼 공지에 같이 넣을 번역 — 저장할 때 해 둔 번역에 {N}을 숫자로. 기본 문구거나 번역이 아직 없으면 빈 칸
  Map<String, dynamic> translationsFor(PadNoticePreset p, int minutes) {
    final out = <String, dynamic>{};
    final sent = p.textWith(minutes);
    for (final code in const ['en', 'zh', 'ja']) {
      final m = translations[code];
      final v = m is Map ? m[p.text] : null;
      if (v is! String || v.trim().isEmpty) continue;
      if (p.usesMinutes && !v.contains(PadNoticePreset.minutesMark)) continue; // 번역에서 {N}이 빠졌으면 안 씀 → 보낼 때 번역
      out[code] = {sent: v.replaceAll(PadNoticePreset.minutesMark, '$minutes')};
    }
    // 서버 번역 엔진 표시도 같이 — 없으면 서버가 '엔진이 바뀐 번역'으로 보고 다시 번역함(translate.js planCategories)
    final engine = translations['_engine'];
    if (out.isNotEmpty && engine is String) out['_engine'] = engine;
    return out;
  }

  /// 외국어 손님에게 바로 보일지 — 기본 문구(앱 번역표)거나, 저장해 둔 번역이 세 언어 다 있으면 true
  bool translatedReady(PadNoticePreset p) =>
      isBuiltIn(p) || ['en', 'zh', 'ja'].every(translationsFor(p, 1).containsKey);

  /// 기본 문구와 글이 같은지 (이름표는 달라도 됨) — 앱 번역표로 바로 번역됨
  static bool isBuiltIn(PadNoticePreset p) => defaultPadNoticePresets.any((d) => d.text == p.text);
}

class PadNoticeService {
  static DocumentReference<Map<String, dynamic>> get _doc => StoreScope.col('settings').doc('padNotice');
  static DocumentReference<Map<String, dynamic>> get _presets => StoreScope.col('settings').doc('padNoticePresets');

  /// 관리자 화면: 지금 공지 (없거나 내렸으면 null)
  static Stream<PadNotice?> watch() => _doc.snapshots().map((s) => PadNotice.fromData(s.data()));

  /// 관리자 화면: 미리 만든 문구 목록 (저장한 적 없으면 기본 문구)
  static Stream<PadNoticePresetList> watchPresets() =>
      _presets.snapshots().map((s) => PadNoticePresetList.fromData(s.data()));

  /// 214차: 문구 목록 저장 — 번역은 서버가 바뀐 문구만 한 번(TranslateSync.kick은 부르는 쪽에서). null이면 기본 문구로 되돌림
  static Future<void> savePresets(List<PadNoticePreset>? items) => items == null
      ? _presets.delete()
      : _presets.set({
          'items': items.map((p) => p.toJson()).toList(),
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true)); // merge — 이미 해 둔 번역(textTranslations)은 남김(서버가 안 쓰는 문구 번역은 지움)

  /// 모든 손님 패드에 보내기 — showFor 동안 보임(손님이 [확인]을 누르면 그 패드는 닫힘).
  /// translations가 있으면 같이 넣음(저장해 둔 문구의 번역 — 서버 번역 안 함)
  /// builtIn: 기본 문구(앱 번역표) — 서버가 번역하지 않음
  static Future<void> send(String text, Duration showFor,
      {Map<String, dynamic> translations = const {}, bool builtIn = false}) {
    final now = DateTime.now();
    return _doc.set({
      'id': '${now.millisecondsSinceEpoch}',
      'text': text.trim(),
      'sentAt': FieldValue.serverTimestamp(),
      'expiresAt': Timestamp.fromDate(now.add(showFor)),
      if (translations.isNotEmpty) 'textTranslations': translations,
      if (builtIn) 'builtIn': true,
    }); // set — 예전 공지의 번역은 지워짐
  }

  /// 지금 공지 내리기 (패드에 떠 있는 창도 닫힘)
  static Future<void> clear() => _doc.delete();
}

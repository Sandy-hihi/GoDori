/// 189차: 게임 진행 도우미의 한·영·중·일 글 (Flutter 없이도 쓰는 순수 Dart — 음성 파일 만들기 도구 tool/export_voice_lines.dart가 읽음)
/// 화면에서는 lib/widgets/companion/companion_kit.dart가 [Tr.langOf]를 손님 언어(GuestLanguage)로 이어 줌.
class Tr {
  final String ko;
  final String en;
  final String zh;
  final String ja;
  const Tr(this.ko, this.en, this.zh, this.ja);

  /// 지금 언어 코드 ('ko' | 'en' | 'zh' | 'ja') — 기본은 한국어(테스트·도구)
  static String Function() langOf = () => 'ko';

  static const langs = ['ko', 'en', 'zh', 'ja'];

  String get text => inLang(langOf());

  String inLang(String code) {
    switch (code) {
      case 'en':
        return en;
      case 'zh':
        return zh;
      case 'ja':
        return ja;
      default:
        return ko;
    }
  }

  /// '{n}' 같은 자리를 값으로 바꾼 새 글 (모든 언어에 같은 값)
  Tr fill(Map<String, String> values) =>
      Tr(_fill(ko, values), _fill(en, values), _fill(zh, values), _fill(ja, values));

  /// 언어마다 다른 값으로 채움 (예: 말 이름)
  Tr fillEach(String key, Tr value) => Tr(
        ko.replaceAll('{$key}', value.ko),
        en.replaceAll('{$key}', value.en),
        zh.replaceAll('{$key}', value.zh),
        ja.replaceAll('{$key}', value.ja),
      );

  Map<String, String> toJson() => {'ko': ko, 'en': en, 'zh': zh, 'ja': ja};
}

String _fill(String s, Map<String, String> values) {
  var r = s;
  values.forEach((k, v) => r = r.replaceAll('{$k}', v));
  return r;
}

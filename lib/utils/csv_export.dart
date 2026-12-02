/// 232차: 기록(업무·재고·유통기한·재고 부족·주차)을 CSV로 — 관리자 웹 '기록'에서 내려받기
/// - 엑셀에서 한글이 안 깨지게 맨 앞에 BOM(﻿)을 붙이고, 줄바꿈은 CRLF
/// - 쉼표·따옴표·줄바꿈이 든 칸은 "..."로 감싸고 따옴표는 두 번("")
/// - 엑셀이 수식으로 읽는 =·+·-·@로 시작하는 글은 앞에 '를 붙여 글자로 (숫자는 그대로)
library;

String csvCell(Object? v) {
  if (v == null) return '';
  if (v is num) return v.toString();
  if (v is bool) return v ? 'O' : 'X';
  var s = v is DateTime ? csvDateTime(v) : v.toString();
  if (s.isNotEmpty && '=+-@'.contains(s[0]) && num.tryParse(s) == null) s = "'$s";
  if (s.contains(',') || s.contains('"') || s.contains('\n') || s.contains('\r')) {
    s = '"${s.replaceAll('"', '""')}"';
  }
  return s;
}

/// header 한 줄 + rows → CSV 글 (BOM 포함)
String toCsv(List<String> header, Iterable<List<Object?>> rows) {
  final b = StringBuffer('﻿');
  b.write(header.map(csvCell).join(','));
  b.write('\r\n');
  for (final r in rows) {
    b.write(r.map(csvCell).join(','));
    b.write('\r\n');
  }
  return b.toString();
}

/// 한국 시간 'YYYY-MM-DD HH:mm' (기기 시간대와 상관없이 UTC+9)
String csvDateTime(DateTime t) {
  final k = t.toUtc().add(const Duration(hours: 9));
  String two(int n) => n.toString().padLeft(2, '0');
  return '${k.year}-${two(k.month)}-${two(k.day)} ${two(k.hour)}:${two(k.minute)}';
}

/// 한국 날짜의 0시(UTC로 나타낸 순간) — 기간 고르기용. kstDayStart(지금) = 오늘 0시, + days
DateTime kstDayStart(DateTime t, {int addDays = 0}) {
  final k = t.toUtc().add(const Duration(hours: 9));
  return DateTime.utc(k.year, k.month, k.day + addDays).subtract(const Duration(hours: 9));
}

/// 파일 이름 — '고도리_업무기록_platform6_2026-12-01_2026-12-02.csv' (파일 이름에 못 쓰는 글자는 _)
String csvFileName(String kind, String store, DateTime from, DateTime to) {
  String day(DateTime t) => csvDateTime(t).substring(0, 10);
  final raw = '고도리_${kind}_${store}_${day(from)}_${day(to)}.csv';
  return raw.replaceAll(RegExp(r'[\\/:*?"<>|\s]'), '_');
}

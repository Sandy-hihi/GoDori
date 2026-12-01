import 'package:flutter/material.dart';

/// 직원 호출 사유 — 손님이 호출할 때 고르는 항목 (리엔지니어링 실습, 2026-11-15).
/// 139차: 팀원 staff-call-reason 브랜치(406b9ec)의 이 기능만 main에 가져옴.
/// ★ lib/models/room_board.dart(방 현황판)도 이 목록의 이름을 씀.
///
/// 일반 테이블오더는 '물·앞접시·수저' 같은 식당 항목을 쓰지만,
/// 보드게임카페에서 직원을 부르는 이유는 대부분 게임(설명·교체)이라 항목을 거기에 맞춤.
///
/// [key]  Firestore stores/{매장}/staff_calls 문서의 reason 필드에 저장하는 값.
///        ★ firestore.rules 의 staff_calls 허용 목록과 같아야 함 (test/staff_call_reason_test.dart 가 검사)
/// [label]·[hint]  한국어 원문. 손님 화면은 GuestText 가 번역하고(guest_messages.dart),
///        관리자 화면은 한국어 그대로 보여 줌.
class StaffCallReason {
  const StaffCallReason(this.key, this.label, this.hint, this.icon, {this.guestVisible = true});

  final String key;
  final String label;
  final String hint;
  final IconData icon;

  /// 191차: false면 손님 직원 호출 창에는 안 보임 (예전 호출 기록·보안 규칙 때문에 목록에는 남겨 둠)
  final bool guestVisible;
}

const List<StaffCallReason> staffCallReasons = [
  StaffCallReason('rule', '게임 설명', '룰을 알려 주세요', Icons.menu_book_rounded),
  // 191차: '게임 추천·교체' → '게임 추천' (key는 그대로 swap — 예전 호출·보안 규칙과 맞춤)
  StaffCallReason('swap', '게임 추천', '어떤 게임을 할지 추천해 주세요', Icons.recommend_rounded),
  // 191차: 물·컵·계산은 손님 창에서 뺌 (사용자 결정 12-01)
  StaffCallReason('water', '물·컵', '물이나 컵이 필요해요', Icons.local_drink_rounded, guestVisible: false),
  StaffCallReason('clean', '테이블 정리', '자리를 치워 주세요', Icons.cleaning_services_rounded),
  StaffCallReason('pay', '계산', '계산하고 싶어요', Icons.receipt_long_rounded, guestVisible: false),
  StaffCallReason('staff', '직원 부르기', '그 밖의 요청이 있어요', Icons.notifications_active_rounded),
];

/// 191차: 손님 직원 호출 창에 보이는 사유만
List<StaffCallReason> get guestStaffCallReasons => [for (final r in staffCallReasons) if (r.guestVisible) r];

/// 저장된 reason 값 → 사유. 예전 호출(사유 없음)이나 모르는 값이면 null → 화면은 그냥 '직원 호출'로 표시
StaffCallReason? staffCallReasonOf(Object? key) {
  if (key is! String) return null;
  for (final r in staffCallReasons) {
    if (r.key == key) return r;
  }
  return null;
}

/// 159차: 호출 문서의 사유 목록 — 여러 개를 한 번에 고른 호출은 reasons: [key…], 예전 호출은 reason 하나.
/// 모르는 값은 빼고, 순서는 손님이 고른 순서(= 목록 순서). 사유가 없으면 빈 목록 → 화면은 '직원 호출'
List<StaffCallReason> staffCallReasonsOf(Map<String, dynamic> data) {
  final raw = data['reasons'];
  final keys = raw is List ? raw.map((e) => '$e').toList() : <String>[if (data['reason'] is String) data['reason'] as String];
  final out = <StaffCallReason>[];
  for (final k in keys) {
    final r = staffCallReasonOf(k);
    if (r != null && !out.contains(r)) out.add(r);
  }
  return out;
}

import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:http/http.dart' as http;

import 'package:boardpad/services/admin_session.dart';
import 'package:boardpad/services/store_scope.dart';

/// 247차: 직원 명단 — 업무 분배(누가 했는지)와 재고 앱 개인 아이디를 같이 씀
/// - stores/{매장}/settings/staff = { members: [{ key, name, id|null, active }], names: [쓰는 직원 이름] }
///   ★서버(/api/staff/save)만 씀 — 비밀번호 해시(private/account.staffAccounts)와 어긋나지 않게
/// - 예전(237차) 알바 이름 { names }만 있으면 이름만 있는 직원으로 보여 주고, 처음 저장할 때 서버가 옮김
class StaffMember {
  final String key; // 예전 이름만 있던 직원은 '' (처음 저장 전)
  final String name;
  final String? id; // 재고 앱 개인 아이디 (없으면 null)
  final bool active; // false = 그만둠(로그인 막힘, 지난 기록 이름은 그대로)
  final List<String> shifts; // 311차: 근무 타임 ID들 (업무 분배 taskShifts 문서 ID) — 재고 앱 [내 업무]가 읽음
  const StaffMember({required this.key, required this.name, this.id, this.active = true, this.shifts = const []});

  bool get hasLogin => id != null && id!.isNotEmpty;

  static StaffMember? fromMap(Object? m) {
    if (m is! Map) return null;
    final name = (m['name'] ?? '').toString().trim();
    final key = (m['key'] ?? '').toString();
    if (name.isEmpty || key.isEmpty) return null;
    final id = m['id'];
    final shifts = m['shifts'];
    return StaffMember(
      key: key,
      name: name,
      id: id is String && id.isNotEmpty ? id : null,
      active: m['active'] != false,
      shifts: [if (shifts is List) for (final s in shifts) if (s is String && s.isNotEmpty) s],
    );
  }
}

class StaffException implements Exception {
  final String message;
  StaffException(this.message);
  @override
  String toString() => message;
}

class StaffService {
  static const maxStaff = 40;
  static final idPattern = RegExp(r'^[a-z0-9_]{3,20}$');

  static DocumentReference<Map<String, dynamic>> get _doc => StoreScope.col('settings').doc('staff');

  static List<StaffMember> membersOf(Map<String, dynamic>? d) {
    final raw = d?['members'];
    if (raw is List) return [for (final m in raw) ?StaffMember.fromMap(m)];
    final names = d?['names'];
    final seen = <String>{};
    return [
      if (names is List)
        for (final n in names)
          if (n is String && n.trim().isNotEmpty && seen.add(n.trim())) StaffMember(key: '', name: n.trim()),
    ];
  }

  static Stream<List<StaffMember>> watch() => _doc.snapshots().map((d) => membersOf(d.data()));

  /// 서버에 저장 — 실패하면 [StaffException] (문구를 그대로 보여 주면 됨)
  static Future<List<StaffMember>> _save(Map<String, dynamic> body) async {
    final token = await AdminSession.idToken();
    if (token == null) throw StaffException('로그인이 풀렸어요. 다시 로그인해 주세요.');
    http.Response res;
    try {
      res = await http
          .post(
            Uri.parse('${AdminSession.apiOrigin()}/api/staff/save'),
            headers: {'content-type': 'application/json', 'authorization': 'Bearer $token'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      throw StaffException('서버에 연결하지 못했어요. 인터넷 연결을 확인해 주세요.');
    }
    Map<String, dynamic> j = {};
    try {
      j = Map<String, dynamic>.from(jsonDecode(utf8.decode(res.bodyBytes)) as Map);
    } catch (_) {}
    if (res.statusCode == 404 && j['message'] == null) throw StaffException('서버에 직원 명단 기능이 아직 배포되지 않았어요.');
    if (res.statusCode != 200) throw StaffException((j['message'] ?? '저장하지 못했어요. (${res.statusCode})').toString());
    return membersOf({'members': j['members']});
  }

  /// 예전 이름만 있던 직원(key '')은 서버에 그대로 옮긴 뒤(sync) 이름으로 key를 찾음
  static Future<String> _keyOf(StaffMember m) async {
    if (m.key.isNotEmpty) return m.key;
    final list = await _save({'action': 'sync'});
    for (final x in list) {
      if (x.name == m.name) return x.key;
    }
    throw StaffException('명단이 바뀌었어요. 다시 시도해 주세요.');
  }

  static Future<void> add({required String name, String? id, String? password}) => _save({
        'action': 'add',
        'name': name.trim(),
        if (id != null && id.trim().isNotEmpty) 'id': id.trim().toLowerCase(),
        if (password != null && password.trim().isNotEmpty) 'password': password.trim(),
      });

  static Future<void> rename(StaffMember m, String name) async =>
      _save({'action': 'rename', 'key': await _keyOf(m), 'name': name.trim()});

  static Future<void> setActive(StaffMember m, bool active) async =>
      _save({'action': 'active', 'key': await _keyOf(m), 'active': active});

  /// 311차: 근무 타임 정하기 (업무 분배 타임 ID 목록 — 빈 목록이면 타임 없음)
  static Future<void> setShifts(StaffMember m, List<String> shiftIds) async =>
      _save({'action': 'shifts', 'key': await _keyOf(m), 'shifts': shiftIds});

  /// 아이디 만들기·바꾸기·비밀번호 초기화
  static Future<void> setLogin(StaffMember m, String id, String password) async =>
      _save({'action': 'login', 'key': await _keyOf(m), 'id': id.trim().toLowerCase(), 'password': password.trim()});

  static Future<void> remove(StaffMember m) async => _save({'action': 'remove', 'key': await _keyOf(m)});
}

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:boardpad/services/admin_session.dart';

/// 346차: 손님 폰(QR) 게임 목록·메뉴를 서버에서 새로 만들게 함 (관리자만 · 매장 스위치가 켜져 있어야 함).
/// 관리자 웹 '보드게임 관리'의 새로고침 버튼과 매장 설정 [손님 폰(QR)] 카드의 [목록 새로 만들기]가 같은 서버 주소를 씀.
/// 성공하면 만든 게임 수를, 서버가 거절하면 서버가 준 message를 담은 Exception을 던짐.
Future<int?> rebuildGuestPhoneCatalog() async {
  final token = await AdminSession.idToken();
  if (token == null) throw Exception('로그인이 필요해요.');
  final res = await http
      .post(
        Uri.parse('${AdminSession.apiOrigin()}/api/guest/rebuild'),
        headers: {'content-type': 'application/json', 'authorization': 'Bearer $token'},
        body: '{}',
      )
      .timeout(const Duration(seconds: 60));
  final body = jsonDecode(utf8.decode(res.bodyBytes));
  if (res.statusCode != 200) {
    throw Exception(body is Map && body['message'] != null ? body['message'] : '새로 만들지 못했어요 (${res.statusCode})');
  }
  return body is Map ? (body['games'] as num?)?.toInt() : null;
}

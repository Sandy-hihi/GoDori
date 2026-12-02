import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:boardpad/services/admin_session.dart';

/// 221차: 건의함 — 관리자 웹이 운영자에게 건의 (서버 functions/src/suggestions.js, Firestore는 서버만 읽고 씀)
class Suggestion {
  final String id;
  final String category; // feature | bug | etc
  final String text;
  final String status; // new | seen | done
  final DateTime? createdAt;
  final String reply;
  final DateTime? repliedAt;
  final String storeId; // 운영자 목록에서만
  final String storeName;

  const Suggestion({
    required this.id,
    required this.category,
    required this.text,
    required this.status,
    this.createdAt,
    this.reply = '',
    this.repliedAt,
    this.storeId = '',
    this.storeName = '',
  });

  static DateTime? _at(dynamic v) => v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;

  factory Suggestion.fromJson(Map<String, dynamic> j) => Suggestion(
        id: '${j['id'] ?? ''}',
        category: '${j['category'] ?? 'etc'}',
        text: '${j['text'] ?? ''}',
        status: '${j['status'] ?? 'new'}',
        createdAt: _at(j['createdAt']),
        reply: '${j['reply'] ?? ''}',
        repliedAt: _at(j['repliedAt']),
        storeId: '${j['storeId'] ?? ''}',
        storeName: '${j['storeName'] ?? ''}',
      );

  static const categoryNames = {'feature': '기능 요청', 'bug': '불편·오류', 'etc': '기타'};
  static const statusNames = {'new': '보냄', 'seen': '확인함', 'done': '반영·완료'};
  String get categoryName => categoryNames[category] ?? '기타';
  String get statusName => statusNames[status] ?? '보냄';
}

class SuggestionException implements Exception {
  final String message;
  SuggestionException(this.message);
  @override
  String toString() => message;
}

class SuggestionService {
  static const maxText = 1000; // 서버와 같게

  static Future<Map<String, dynamic>> _call(String method, String path, [Object? body]) async {
    final token = await AdminSession.idToken();
    if (token == null) throw SuggestionException('관리자 로그인이 필요해요. 다시 로그인해 주세요.');
    final uri = Uri.parse('${AdminSession.apiOrigin()}$path');
    final headers = {'content-type': 'application/json', 'authorization': 'Bearer $token'};
    final res = await (method == 'GET'
            ? http.get(uri, headers: headers)
            : http.post(uri, headers: headers, body: jsonEncode(body ?? {})))
        .timeout(const Duration(seconds: 30));
    Map<String, dynamic> j = {};
    try {
      j = Map<String, dynamic>.from(jsonDecode(utf8.decode(res.bodyBytes)) as Map);
    } catch (_) {}
    if (res.statusCode == 404 && j['message'] == null) {
      throw SuggestionException('서버에 건의함이 아직 배포되지 않았어요.');
    }
    if (res.statusCode != 200) throw SuggestionException((j['message'] ?? '요청하지 못했어요. (${res.statusCode})').toString());
    return j;
  }

  static Future<void> send(String category, String text) =>
      _call('POST', '/api/suggest/create', {'category': category, 'text': text});

  static Future<List<Suggestion>> mine() async {
    final j = await _call('GET', '/api/suggest/list');
    return [
      for (final x in (j['items'] as List? ?? const []))
        if (x is Map) Suggestion.fromJson(Map<String, dynamic>.from(x)),
    ];
  }
}

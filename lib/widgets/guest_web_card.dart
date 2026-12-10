import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:qr_flutter/qr_flutter.dart';

import 'package:boardpad/services/admin_session.dart';
import 'package:boardpad/services/store_scope.dart';

const _navy = Color(0xFF1E2B3C);

/// 손님 폰 페이지 주소 (Firebase Hosting 사이트 godori-qrorder, firebase.json target guest)
const String kGuestWebOrigin = 'https://godori-qrorder.web.app';

/// 327차: 관리자 웹 '매장 설정' → 손님 폰 카드 (1단계: 게임 목록 버전)
/// 테이블이나 입구에 QR을 붙이면 손님이 자기 폰으로 로그인 없이 게임 목록을 봐요. 설계서: 메뉴얼 모음\손님 폰 QR 주문 설계서.md
/// 설정: stores/{매장}/settings/guestWeb { listEnabled, (서버가 씀) catalogV·catalogBuiltAt·catalogGames … }
/// 329차: 켜기·끄기는 운영자 페이지(매장 [설정] > '손님 폰(QR) 게임 목록')에서만 — 이 카드는 상태·QR·[새로 만들기]만
/// 읽기: 카드를 열 때 문서 1개. [새로 만들기]는 서버가 게임을 읽어 목록 파일을 다시 만듦(읽기 약 650, 바뀐 날만)
class GuestWebCard extends StatefulWidget {
  const GuestWebCard({super.key});

  /// 매장 설정 오른쪽 '지금 설정' 요약용 — 이 카드가 읽은 값을 같이 씀(따로 안 읽음)
  static final ValueNotifier<String?> summary = ValueNotifier(null);

  @override
  State<GuestWebCard> createState() => _GuestWebCardState();
}

class _GuestWebCardState extends State<GuestWebCard> {
  bool _loaded = false;
  bool _list = false;
  bool _rebuilding = false;
  int? _builtAt; // 목록 파일을 마지막으로 만든 때(밀리초)
  int? _games; // 목록에 든 게임 수
  String? _error;

  DocumentReference<Map<String, dynamic>> get _ref => StoreScope.col('settings').doc('guestWeb');

  String get _address => '$kGuestWebOrigin/s/${StoreScope.id}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final snap = await _ref.get();
      final d = snap.data() ?? const <String, dynamic>{};
      if (!mounted) return;
      setState(() {
        _list = d['listEnabled'] == true;
        _builtAt = (d['catalogBuiltAt'] as num?)?.toInt();
        _games = (d['catalogGames'] as num?)?.toInt();
        _loaded = true;
      });
    } catch (_) {
      if (mounted) setState(() => _loaded = true);
    }
    _publish();
  }

  void _publish() {
    GuestWebCard.summary.value = !_loaded ? null : (_list ? '목록 켜짐' : '꺼짐');
  }

  Future<void> _rebuild() async {
    setState(() {
      _rebuilding = true;
      _error = null;
    });
    try {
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
      if (!mounted) return;
      setState(() {
        _builtAt = (body['builtAt'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
        _games = (body['games'] as num?)?.toInt();
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('손님 폰 목록을 새로 만들었어요 (게임 ${_games ?? '-'}개).')));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _rebuilding = false);
    }
  }

  String _when(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.month}/${t.day} ${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxWidth: 960),
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('손님 폰 (QR)', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          const Text(
            '테이블이나 입구에 QR을 붙이면 손님이 자기 폰으로 로그인 없이 게임 목록을 볼 수 있어요(검색·필터·게임 설명, 한·영·중·일). '
            '운영자가 켜 주기 전에는 매장에 아무 변화가 없어요. 켠 뒤 처음 열릴 때 서버가 목록을 만들고, 게임을 고치면 1시간 안에 폰 목록에도 반영돼요.',
            style: TextStyle(color: Colors.black54, height: 1.4),
          ),
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: const Color(0xFFF3F6F8), borderRadius: BorderRadius.circular(12)),
            child: Row(children: [
              Icon(_list ? Icons.check_circle_rounded : Icons.pause_circle_outline_rounded, color: _list ? Colors.green : Colors.black45),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  !_loaded
                      ? '불러오는 중…'
                      : (_list ? '켜져 있어요 — 아래 QR로 열려요' : '꺼져 있어요 — 쓰려면 운영자에게 요청해 주세요'),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ]),
          ),
          if (_loaded && _list) ...[
            const Divider(height: 28),
            Wrap(
              spacing: 24,
              runSpacing: 16,
              crossAxisAlignment: WrapCrossAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: Colors.white, border: Border.all(color: Colors.black12), borderRadius: BorderRadius.circular(12)),
                  child: QrImageView(
                    data: _address,
                    size: 170,
                    padding: EdgeInsets.zero,
                    backgroundColor: Colors.white,
                    eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Colors.black),
                    dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Colors.black),
                  ),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('손님 폰 주소', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 4),
                      SelectableText(_address, style: const TextStyle(fontWeight: FontWeight.bold, color: _navy)),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: _address));
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('주소를 복사했어요.')));
                        },
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        label: const Text('주소 복사'),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        _builtAt == null ? '아직 목록을 만든 적이 없어요(손님이 처음 열 때 자동으로 만들어져요).' : '목록 마지막 갱신 ${_when(_builtAt!)} · 게임 ${_games ?? '-'}개',
                        style: const TextStyle(fontSize: 13, color: Colors.black54),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _rebuilding ? null : _rebuild,
                        icon: _rebuilding
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('손님 폰 목록 새로 만들기'),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        '게임을 막 고쳤고 바로 폰에 보이게 하고 싶을 때만 눌러요(서버 읽기 약 650번).',
                        style: TextStyle(fontSize: 12, color: Colors.black45, height: 1.4),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            const Text(
              'QR 이미지는 화면 캡처로 저장해 인쇄해도 돼요. 인쇄용 QR 여러 장·테이블 번호가 든 QR은 주문 기능과 함께 나와요.',
              style: TextStyle(fontSize: 12, color: Colors.black45, height: 1.4),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(color: Colors.red)),
          ],
        ],
      ),
    );
  }
}

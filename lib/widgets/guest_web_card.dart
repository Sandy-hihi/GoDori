import 'dart:convert';
import 'dart:ui' as ui;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:boardpad/widgets/unsaved_guard.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:qr_flutter/qr_flutter.dart';

import 'package:boardpad/services/admin_session.dart';
import 'package:boardpad/services/file_download.dart';
import 'package:boardpad/services/store_scope.dart';

const _navy = Color(0xFF1E2B3C);

/// 손님 폰 페이지 주소 (Firebase Hosting 사이트 godori-qrorder, firebase.json target guest)
const String kGuestWebOrigin = 'https://godori-qrorder.web.app';

/// 334차: 테이블 QR 한 칸 (테이블 번호 + 그 테이블의 키)
class _TableKey {
  final int table;
  final String key;
  const _TableKey(this.table, this.key);
}

/// 327차: 관리자 웹 '매장 설정' → 손님 폰 카드 (1단계: 게임 목록 버전)
/// 테이블이나 입구에 QR을 붙이면 손님이 자기 폰으로 로그인 없이 게임 목록을 봐요. 설계서: QR기능지원\손님 폰 QR 주문 설계서.md
/// 설정: stores/{매장}/settings/guestWeb { listEnabled, (서버가 씀) catalogV·catalogBuiltAt·catalogGames … }
/// 329차: 켜기·끄기는 운영자 페이지(매장 [설정] > '손님 폰(QR) 게임 목록')에서만 — 이 카드는 상태·QR·[새로 만들기]만
/// 332차: 운영자가 '손님 폰 주문(QR)'까지 켠 매장은 '주문 설정'(일시 중지·수락 방식·시간·금액·하루 한도)이 더 보임 — 서버 /api/guest/settings로 읽고 저장(서버가 범위를 검사)
/// 334차: 주문을 켠 매장은 '테이블 QR'(테이블마다 다른 QR — 인쇄용 PNG 내려받기·[QR 키 바꾸기])도 보임 — 서버 /api/guest/keys (처음 한 번 키를 만들어 저장, 읽기 약 2·쓰기 1)
/// 읽기: 카드를 열 때 문서 1개(주문을 켠 매장은 설정 읽기 호출 1번 = 문서 약 2개). [새로 만들기]는 서버가 게임을 읽어 목록 파일을 다시 만듦(읽기 약 650, 바뀐 날만)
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
  // 332차: 주문 설정 (운영자가 주문을 켠 매장만)
  bool _order = false;
  bool _cfgLoaded = false;
  bool _cfgSaving = false;
  bool _cfgDirty = false;
  bool _paused = false;
  String _mode = 'approveAll';
  int _sessionHours = 4;
  int _awaitMinutes = 10;
  int _maxAmount = 100000;
  int _dailyLimit = 300;
  // 334차: 테이블 QR
  List<_TableKey>? _tables;
  bool _keysBusy = false;

  DocumentReference<Map<String, dynamic>> get _ref => StoreScope.col('settings').doc('guestWeb');

  String get _address => '$kGuestWebOrigin/s/${StoreScope.id}';

  String _tableAddress(int table, String key) => '$kGuestWebOrigin/t/${StoreScope.id}/$table?k=$key';

  @override
  void initState() {
    super.initState();
    UnsavedGuard.instance.register(this, label: '손님 폰 주문 설정', isDirty: () => _order && _cfgLoaded && _cfgDirty, save: _saveSettings); // 372차
    _load();
  }

  @override
  void dispose() {
    UnsavedGuard.instance.unregister(this);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final snap = await _ref.get();
      final d = snap.data() ?? const <String, dynamic>{};
      if (!mounted) return;
      setState(() {
        _list = d['listEnabled'] == true || d['orderEnabled'] == true;
        _order = d['orderEnabled'] == true;
        _builtAt = (d['catalogBuiltAt'] as num?)?.toInt();
        _games = (d['catalogGames'] as num?)?.toInt();
        _loaded = true;
      });
    } catch (_) {
      if (mounted) setState(() => _loaded = true);
    }
    _publish();
    if (_order && mounted) {
      await _loadSettings();
      if (mounted) await _loadKeys();
    }
  }

  void _publish() {
    final String? text;
    if (!_loaded) {
      text = null;
    } else if (!_list) {
      text = '꺼짐';
    } else if (_order && _cfgLoaded) {
      text = '주문 ${_paused ? '일시 중지' : (_mode == 'approveFirst' ? '켜짐 · 첫 주문만 수락' : '켜짐 · 모두 수락')}';
    } else {
      text = _order ? '주문 켜짐' : '목록 켜짐';
    }
    GuestWebCard.summary.value = text;
  }

  /// 서버 호출(관리자) — 오류 글은 서버가 준 message
  Future<Map<String, dynamic>> _api(String path, Map<String, dynamic> body) async {
    final token = await AdminSession.idToken();
    if (token == null) throw Exception('로그인이 필요해요.');
    final res = await http
        .post(
          Uri.parse('${AdminSession.apiOrigin()}$path'),
          headers: {'content-type': 'application/json', 'authorization': 'Bearer $token'},
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 60));
    final decoded = jsonDecode(utf8.decode(res.bodyBytes));
    final map = decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
    if (res.statusCode != 200) throw Exception(map['message'] ?? '처리하지 못했어요 (${res.statusCode})');
    return map;
  }

  void _applySettings(Map s) {
    _paused = s['paused'] == true;
    _mode = s['mode'] == 'approveFirst' ? 'approveFirst' : 'approveAll';
    _sessionHours = (s['sessionHours'] as num?)?.toInt() ?? _sessionHours;
    _awaitMinutes = (s['awaitMinutes'] as num?)?.toInt() ?? _awaitMinutes;
    _maxAmount = (s['maxAmount'] as num?)?.toInt() ?? _maxAmount;
    _dailyLimit = (s['dailyLimit'] as num?)?.toInt() ?? _dailyLimit;
  }

  Future<void> _loadSettings() async {
    try {
      final r = await _api('/api/guest/settings', {});
      if (!mounted) return;
      setState(() {
        _applySettings(r['settings'] is Map ? r['settings'] as Map : const {});
        _cfgLoaded = true;
        _cfgDirty = false;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '주문 설정을 불러오지 못했어요: ${'$e'.replaceFirst('Exception: ', '')}');
    }
    _publish();
  }

  Future<void> _saveSettings() async {
    setState(() {
      _cfgSaving = true;
      _error = null;
    });
    try {
      final r = await _api('/api/guest/settings', {
        'paused': _paused,
        'mode': _mode,
        'sessionHours': _sessionHours,
        'awaitMinutes': _awaitMinutes,
        'maxAmount': _maxAmount,
        'dailyLimit': _dailyLimit,
      });
      if (!mounted) return;
      setState(() {
        _applySettings(r['settings'] is Map ? r['settings'] as Map : const {});
        _cfgDirty = false;
      });
      _publish();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('주문 설정을 저장했어요. 바로 적용돼요.')));
    } catch (e) {
      if (mounted) setState(() => _error = '저장하지 못했어요: ${'$e'.replaceFirst('Exception: ', '')}');
    } finally {
      if (mounted) setState(() => _cfgSaving = false);
    }
  }

  void _edit(VoidCallback change) => setState(() {
        change();
        _cfgDirty = true;
      });

  static List<int> _opts(List<int> base, int cur) => ({...base, cur}.toList()..sort());

  Widget _intPicker(String label, int value, List<int> base, String Function(int) show, ValueChanged<int> onChanged) {
    return SizedBox(
      width: 230,
      child: DropdownButtonFormField<int>(
        key: ValueKey('$label-$value'), // 서버가 값을 바꿔 돌려주면 다시 그려지게
        initialValue: value,
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true),
        items: [for (final v in _opts(base, value)) DropdownMenuItem(value: v, child: Text(show(v)))],
        onChanged: _cfgSaving ? null : (v) => v == null ? null : _edit(() => onChanged(v)),
      ),
    );
  }

  String _num(int n) {
    final s = n.toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
      b.write(s[i]);
    }
    return b.toString();
  }

  Widget _orderSettings() {
    if (!_cfgLoaded) {
      return const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('주문 설정을 불러오는 중…', style: TextStyle(color: Colors.black54)));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('주문 설정', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        const Text('손님 폰 주문을 받는 방법을 정해요. 저장하면 바로 적용돼요.', style: TextStyle(fontSize: 12, color: Colors.black45)),
        const SizedBox(height: 10),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _paused,
          onChanged: _cfgSaving ? null : (v) => _edit(() => _paused = v),
          title: const Text('주문 일시 중지', style: TextStyle(fontWeight: FontWeight.w600)),
          subtitle: const Text('켜 두면 손님이 폰으로 주문할 수 없어요(바쁠 때·재료가 떨어졌을 때).'),
        ),
        const SizedBox(height: 6),
        const Text('수락 방식', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'approveAll', label: Text('모두 수락')),
            ButtonSegment(value: 'approveFirst', label: Text('첫 주문만 수락')),
          ],
          selected: {_mode},
          showSelectedIcon: false,
          onSelectionChanged: _cfgSaving ? null : (v) => _edit(() => _mode = v.first),
        ),
        const SizedBox(height: 6),
        Text(
          _mode == 'approveFirst'
              ? '손님 폰 하나(QR을 찍은 폰)가 처음 보낸 주문만 직원이 수락해요. 수락하면 그 폰의 다음 주문은 바로 접수돼요. '
                  '그 테이블 계산이 끝나거나 주문 가능 시간이 지나 QR을 다시 찍으면 다시 첫 주문부터예요. 같은 테이블의 다른 폰도 각자 첫 주문은 수락해야 해요.'
              : '손님 폰으로 온 주문을 직원이 매번 수락해야 접수돼요(가장 안전해요).',
          style: const TextStyle(fontSize: 12, color: Colors.black54, height: 1.4),
        ),
        const SizedBox(height: 14),
        Wrap(spacing: 14, runSpacing: 14, children: [
          _intPicker('주문 가능 시간', _sessionHours, const [1, 2, 3, 4, 6, 8, 12], (v) => '$v시간', (v) => _sessionHours = v),
          _intPicker('확인 대기 시간', _awaitMinutes, const [3, 5, 10, 15, 20, 30], (v) => '$v분', (v) => _awaitMinutes = v),
          _intPicker('한 번에 최대 금액', _maxAmount, const [30000, 50000, 100000, 200000, 300000, 500000, 1000000], (v) => '${_num(v)}원', (v) => _maxAmount = v),
          _intPicker('하루 주문 한도', _dailyLimit, const [50, 100, 200, 300, 500, 1000, 2000], (v) => '${_num(v)}건', (v) => _dailyLimit = v),
        ]),
        const SizedBox(height: 6),
        const Text(
          '주문 가능 시간: QR을 찍은 뒤 이 시간 안에만 주문돼요. 확인 대기 시간: 이 시간 안에 수락하지 않으면 주문이 자동으로 취소돼요. 한도는 장난 주문과 서버 비용을 막아 줘요.',
          style: TextStyle(fontSize: 12, color: Colors.black45, height: 1.4),
        ),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: (_cfgDirty && !_cfgSaving) ? _saveSettings : null,
          icon: _cfgSaving
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.save_rounded, size: 18),
          label: const Text('주문 설정 저장'),
        ),
      ],
    );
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

  /// QR 그림(PNG) 만들기 — 흰 바탕·넉넉한 여백(가로 1,216px). caption이 있으면 아래에 큰 글자(테이블 번호)를 넣음
  Future<ByteData?> _renderQrPng(String data, {String? caption}) async {
    const qrSize = 1024.0;
    const margin = 96.0;
    const total = qrSize + margin * 2;
    final captionH = caption == null ? 0.0 : 260.0;
    final height = total + captionH;
    final painter = QrPainter(
      data: data,
      version: QrVersions.auto,
      gapless: true,
      eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Colors.black),
      dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Colors.black),
    );
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec, Rect.fromLTWH(0, 0, total, height));
    canvas.drawRect(Rect.fromLTWH(0, 0, total, height), Paint()..color = Colors.white);
    canvas.save();
    canvas.translate(margin, margin);
    painter.paint(canvas, const Size(qrSize, qrSize));
    canvas.restore();
    if (caption != null) {
      final tp = TextPainter(
        text: TextSpan(text: caption, style: const TextStyle(fontFamily: 'Pretendard', fontSize: 150, fontWeight: FontWeight.w600, color: Colors.black)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: total - margin);
      tp.paint(canvas, Offset((total - tp.width) / 2, total - 60 + (captionH - tp.height) / 2));
    }
    final img = await rec.endRecording().toImage(total.toInt(), height.toInt());
    return img.toByteData(format: ui.ImageByteFormat.png);
  }

  String _safeName(String raw) => raw.replaceAll(RegExp(r'[\\/:*?"<>|\s]'), '_');

  /// 330차: 인쇄용 QR 그림(PNG)을 내려받기 — 그대로 인쇄해 붙이면 돼요
  Future<void> _downloadQr() async {
    if (!fileDownloadSupported) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('QR 내려받기는 관리자 웹에서만 돼요.')));
      return;
    }
    try {
      final data = await _renderQrPng(_address);
      if (data == null) throw Exception('그림을 만들지 못했어요.');
      final name = _safeName('고도리_손님폰QR_${StoreScope.id}.png');
      final ok = await downloadBytesFile(name, data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok ? 'QR 그림을 내려받았어요 ($name).' : '내려받지 못했어요. 잠시 뒤 다시 눌러 주세요.')));
    } catch (e) {
      if (mounted) setState(() => _error = 'QR 그림을 만들지 못했어요: $e');
    }
  }

  // ── 334차: 테이블 QR ──
  /// 서버에서 테이블별 키를 받음. rotate = 테이블 번호(int) 또는 'all' → 그 키를 새로 만들고 그 테이블의 열린 주문 세션을 닫음
  Future<void> _loadKeys({Object? rotate}) async {
    setState(() {
      _keysBusy = true;
      _error = null;
    });
    try {
      final r = await _api('/api/guest/keys', rotate == null ? <String, dynamic>{} : {'rotate': rotate});
      final list = <_TableKey>[];
      for (final t in (r['tables'] as List? ?? const [])) {
        if (t is Map && t['table'] is num) list.add(_TableKey((t['table'] as num).toInt(), '${t['key']}'));
      }
      if (mounted) setState(() => _tables = list);
    } catch (e) {
      if (mounted) setState(() => _error = '테이블 QR을 불러오지 못했어요: ${'$e'.replaceFirst('Exception: ', '')}');
    } finally {
      if (mounted) setState(() => _keysBusy = false);
    }
  }

  Future<void> _rotateKey(Object which, String label) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$label QR 키를 바꿀까요?'),
        content: const Text(
          '지금 붙어 있는 QR은 더 이상 안 돼요. 새 QR을 내려받아 인쇄해서 다시 붙여야 해요.\n'
          '그 테이블에서 주문 중이던 손님은 새 QR을 다시 찍어야 해요. (QR을 누가 사진 찍어 간 것 같을 때 쓰세요.)',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('바꾸기')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _loadKeys(rotate: which);
    if (mounted && _error == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$label QR 키를 바꿨어요. 새 QR을 내려받아 인쇄해 주세요.')));
    }
  }

  Future<bool> _downloadTableQr(_TableKey t) async {
    final data = await _renderQrPng(_tableAddress(t.table, t.key), caption: '${t.table}번 테이블');
    if (data == null) return false;
    final name = _safeName('고도리_주문QR_${StoreScope.id}_${t.table}번.png');
    return downloadBytesFile(name, data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
  }

  Future<void> _downloadTable(_TableKey t) async {
    if (!fileDownloadSupported) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('QR 내려받기는 관리자 웹에서만 돼요.')));
      return;
    }
    try {
      final ok = await _downloadTableQr(t);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok ? '${t.table}번 테이블 QR을 내려받았어요.' : '내려받지 못했어요. 잠시 뒤 다시 눌러 주세요.')));
    } catch (e) {
      if (mounted) setState(() => _error = 'QR 그림을 만들지 못했어요: $e');
    }
  }

  Future<void> _downloadAllTables() async {
    final list = _tables;
    if (list == null || list.isEmpty) return;
    if (!fileDownloadSupported) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('QR 내려받기는 관리자 웹에서만 돼요.')));
      return;
    }
    try {
      var done = 0;
      for (final t in list) {
        if (await _downloadTableQr(t)) done++;
        await Future<void>.delayed(const Duration(milliseconds: 350)); // 브라우저가 여러 파일을 한꺼번에 막지 않게 간격
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('테이블 QR $done개를 내려받았어요. 브라우저가 "여러 파일 다운로드"를 물으면 허용해 주세요.')));
    } catch (e) {
      if (mounted) setState(() => _error = 'QR 그림을 만들지 못했어요: $e');
    }
  }

  Widget _tableQrSection() {
    final tables = _tables;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('테이블 QR (주문용)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        const Text(
          '테이블마다 다른 QR이에요. 손님이 찍으면 그 테이블 번호로 메뉴 주문이 들어와요. 내려받아 인쇄해서 테이블에 붙이세요(테이블 번호가 큰 글자로 들어 있어요).',
          style: TextStyle(fontSize: 12, color: Colors.black45, height: 1.4),
        ),
        const SizedBox(height: 10),
        if (tables == null)
          Row(children: [
            Text(_keysBusy ? '불러오는 중…' : '테이블 QR을 불러오지 못했어요.', style: const TextStyle(color: Colors.black54)),
            const SizedBox(width: 8),
            if (!_keysBusy) TextButton(onPressed: _loadKeys, child: const Text('다시 불러오기')),
          ])
        else if (tables.isEmpty)
          const Text('테이블(방)이 없어요. 매장 설정에서 방 개수를 먼저 정해 주세요.', style: TextStyle(color: Colors.black54))
        else ...[
          Wrap(spacing: 10, runSpacing: 10, children: [for (final t in tables) _tableTile(t)]),
          const SizedBox(height: 12),
          Wrap(spacing: 10, runSpacing: 8, children: [
            FilledButton.icon(
              onPressed: _keysBusy ? null : _downloadAllTables,
              icon: const Icon(Icons.download_rounded, size: 18),
              label: const Text('전체 내려받기'),
            ),
            OutlinedButton.icon(
              onPressed: _keysBusy ? null : () => _rotateKey('all', '모든 테이블'),
              icon: const Icon(Icons.vpn_key_rounded, size: 18),
              label: const Text('전체 QR 키 바꾸기'),
            ),
          ]),
        ],
      ],
    );
  }

  Widget _tableTile(_TableKey t) {
    return Container(
      width: 150,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: Colors.white, border: Border.all(color: Colors.black12), borderRadius: BorderRadius.circular(12)),
      child: Column(
        children: [
          QrImageView(
            data: _tableAddress(t.table, t.key),
            size: 110,
            padding: EdgeInsets.zero,
            backgroundColor: Colors.white,
            eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Colors.black),
            dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Colors.black),
          ),
          const SizedBox(height: 6),
          Text('${t.table}번 테이블', style: const TextStyle(fontWeight: FontWeight.bold, color: _navy)),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconButton(
              tooltip: '이 QR 내려받기',
              visualDensity: VisualDensity.compact,
              onPressed: _keysBusy ? null : () => _downloadTable(t),
              icon: const Icon(Icons.download_rounded, size: 20),
            ),
            IconButton(
              tooltip: '이 테이블 QR 키 바꾸기',
              visualDensity: VisualDensity.compact,
              onPressed: _keysBusy ? null : () => _rotateKey(t.table, '${t.table}번 테이블'),
              icon: const Icon(Icons.vpn_key_rounded, size: 20),
            ),
          ]),
        ],
      ),
    );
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
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        onPressed: _downloadQr,
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: const Text('QR 그림 내려받기 (인쇄용)'),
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
                        '게임·메뉴를 막 고쳤고 바로 폰에 보이게 하고 싶을 때만 눌러요(서버 읽기 약 650번, 주문을 켠 매장은 메뉴 약 100번 더). 메뉴는 평소 1시간마다 폰에 반영돼요.',
                        style: TextStyle(fontSize: 12, color: Colors.black45, height: 1.4),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (_order) ...[
              const Divider(height: 28),
              _tableQrSection(),
              const Divider(height: 28),
              _orderSettings(),
            ],
            const SizedBox(height: 14),
            const Text(
              '[QR 그림 내려받기]로 받은 PNG를 인쇄해 테이블·입구에 붙이세요(가로세로 3cm 이상 권장). 위 QR은 게임 목록만 보는 입구용이고, 주문은 [테이블 QR]로 해요.',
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

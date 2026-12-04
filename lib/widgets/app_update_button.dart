import 'dart:async';

import 'package:flutter/material.dart';
import 'package:boardpad/services/app_update_service.dart';
import 'package:boardpad/shell/shell_messages.dart';

/// 212차: 새 버전이 있을 때만 보이는 [업데이트] 버튼 (매장 태블릿 안드로이드 앱에서만)
///
/// 예전엔 관리자 패드(방 0)로 로그인돼 있으면 로그아웃 → 손님 방으로 로그인 → 로고 10번 창에서 설치해야 했음.
///  · 관리자 패드 주문현황 위쪽 바 오른쪽: [AppUpdateButton.bar] — 누르면 확인 창 → 설치
///  · 패드 로그인 화면 맨 아래: [AppUpdateButton.panel] — 새 버전 정보 + [새 버전 설치]
/// 손님 화면에는 그대로 안 보임(직원·관리자 화면에만 붙임). 직원용이라 한국어만.
/// 화면이 열릴 때 새 버전을 한 번 더 확인함(작은 version.json 하나 — 서버 비용 0에 가까움).
/// 238차: 버튼이 화면에 있는 동안 5분마다도 확인 — 예전엔 켤 때·1시간마다만 봐서, 관리자 패드를 켜 둔 채
///   새 버전을 올리면 한참 버튼이 안 떴음(그래서 로그아웃 → 손님 방 로그아웃 창에서 설치하게 됐음).
///   로그인 화면도 관리자 패드에서 돌아왔을 때 다시 확인(login_screen.dart). 받는 중·결과 문구는 AppUpdateService.status로 같이
class AppUpdateButton extends StatefulWidget {
  final bool bar;
  const AppUpdateButton.bar({super.key}) : bar = true;
  const AppUpdateButton.panel({super.key}) : bar = false;

  @override
  State<AppUpdateButton> createState() => _AppUpdateButtonState();
}

class _AppUpdateButtonState extends State<AppUpdateButton> {
  static const _recheck = Duration(minutes: 5);
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (AppUpdateService.supported) {
      AppUpdateService.instance.check();
      _timer = Timer.periodic(_recheck, (_) => AppUpdateService.instance.check());
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  static String _title(AppRelease r) {
    final mb = r.size > 0 ? ' · ${(r.size / 1048576).toStringAsFixed(0)}MB' : '';
    return '새 버전 ${r.versionName}+${r.versionCode}$mb';
  }

  String _nowText() {
    final now = AppUpdateService.instance.installed.value;
    return now == null ? '' : '지금 앱 버전 ${now.name}+${now.code}';
  }

  Future<void> _install() async {
    final msg = await AppUpdateService.instance.install();
    if (!mounted) return;
    if (widget.bar) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 8)));
    }
  }

  // 위쪽 바 버튼: 실수로 눌러 주문을 놓치지 않게 확인 창을 한 번
  Future<void> _confirm(AppRelease r) async {
    final now = _nowText();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('고도리 앱 업데이트', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_title(r), style: const TextStyle(fontWeight: FontWeight.bold)),
            if (now.isNotEmpty) Text(now, style: const TextStyle(fontSize: 12, color: Colors.black54)),
            if (r.notes.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(r.notes, style: const TextStyle(height: 1.35)),
            ],
            const SizedBox(height: 12),
            const Text("안드로이드 설치 화면에서 '설치'를 누르면 고도리가 잠깐 꺼졌다가 다시 켜져요.\n"
                '설치하는 동안(1분 정도)은 새 주문 알림이 안 울리니 한가할 때 해 주세요.',
                style: TextStyle(fontSize: 13, color: Colors.black54, height: 1.35)),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('나중에')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('설치')),
        ],
      ),
    );
    if (ok == true && mounted) await _install();
  }

  @override
  Widget build(BuildContext context) {
    if (!AppUpdateService.supported) return const SizedBox.shrink();
    final svc = AppUpdateService.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([svc.available, svc.busy, svc.status]),
      builder: (context, _) {
        final r = svc.available.value;
        if (r == null) return const SizedBox.shrink();
        return widget.bar ? _barButton(r, svc.busy.value) : _panel(r, svc.busy.value, svc.status.value);
      },
    );
  }

  Widget _barButton(AppRelease r, bool busy) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: FilledButton.icon(
        onPressed: busy ? null : () => _confirm(r),
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFFFFD54F),
          foregroundColor: const Color(0xFF4E3B00),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        icon: busy
            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.system_update_alt, size: 18),
        label: const Text('업데이트', style: TextStyle(fontWeight: FontWeight.bold)),
      ),
    );
  }

  Widget _panel(AppRelease r, bool busy, String? msg) {
    final now = _nowText();
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: const Color(0xFFEEF2FF), borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('${AppUpdateService.instance.appName} ${_title(r)}', style: const TextStyle(fontWeight: FontWeight.bold)), // 244차: 재고 앱이면 '고도리 재고 앱'
          if (now.isNotEmpty) Text(now, style: const TextStyle(fontSize: 12, color: Colors.black54)),
          if (r.notes.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(r.notes, style: const TextStyle(color: Colors.black87, height: 1.35)),
          ],
          if (msg != null) ...[
            const SizedBox(height: 8),
            Text(msg, style: const TextStyle(color: Color(0xFF2E3A8C), height: 1.35)),
          ],
          const SizedBox(height: 10),
          SizedBox(
            height: 46,
            child: OutlinedButton.icon(
              onPressed: busy ? null : _install,
              icon: busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.system_update_alt, size: 20),
              label: const Text('업데이트 설치', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );
  }
}

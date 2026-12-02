import 'dart:async';

import 'package:boardpad/services/app_update_service.dart';
import 'package:boardpad/widgets/store_brand.dart';
import 'package:boardpad/l10n/guest_language.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:boardpad/services/admin_session.dart';
import 'admin_order_screen.dart';
import 'dashboard_screen.dart';
import '../widgets/admin_pad_gate.dart';
import '../widgets/pad_shell.dart';
import '../widgets/app_update_button.dart';

const _navy = Color(0xFF1E2B3C);

/// 패드 로그인 (47차) — 매장 아이디 + 패드 비밀번호 + 방 번호
///  - 방 번호 1~ : 그 매장 설정이 반영된 그 방 손님 화면
///  - 방 번호 0  : 비밀번호 확인 후 관리자 PIN을 한 번 더 묻고 관리자 대시보드
///                 (매장 설정에서 대시보드를 끈 매장은 서버가 막음 — 59차, 열려 있던 것도 AdminPadGate가 닫음)
///  - 자동 로그인: 켜 두면 앱을 다시 켜도 로그인 화면 없이 바로 그 방으로 (손님 방은 기본 켜짐, 0번은 기본 꺼짐)
///    로고 10번 누르기 → 패드 비밀번호 또는 관리자 PIN 입력 → 이 화면으로, 자동 로그인도 풀림
class LoginScreen extends StatefulWidget {
  /// 관리자 자동 로그인으로 켜졌을 때: 바로 관리자 대시보드를 엶
  final bool openAdmin;

  /// 처음부터 보여 줄 안내 (120차 — 비밀번호가 바뀌어 강제 로그아웃됐을 때, pad_session_guard.dart)
  final String? notice;
  const LoginScreen({super.key, this.openAdmin = false, this.notice});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _idController = TextEditingController();
  final _passwordController = TextEditingController();
  final _roomController = TextEditingController();
  // 85차: 로그인 실패 뒤 비밀번호 칸에 커서를 다시 넣음
  final _passwordFocus = FocusNode();
  // 88차: 로그인 실패마다 1씩 올려 입력칸들을 새로 만듦 (웹 입력 상자를 새로 붙이기)
  int _formEpoch = 0;
  bool _autoLogin = true;
  bool _autoTouched = false; // 직접 바꿨으면 방 번호에 따라 자동으로 바꾸지 않음
  bool _showPassword = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _error = widget.notice;
    _roomController.addListener(_onRoomChanged);
    _loadPrefs();
    if (widget.openAdmin) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openAdmin());
    }
  }

  @override
  void dispose() {
    _idController.dispose();
    _passwordController.dispose();
    _roomController.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _loadPrefs() async {
    final p = await AdminSession.loadPrefs();
    if (!mounted) return;
    setState(() {
      if (_idController.text.isEmpty) _idController.text = p.storeId;
      if (_roomController.text.isEmpty && p.room != null) _roomController.text = '${p.room}';
    });
  }

  void _onRoomChanged() {
    if (_autoTouched) return;
    final isAdminRoom = _roomController.text.trim() == '0';
    if (_autoLogin == isAdminRoom) setState(() => _autoLogin = !isAdminRoom);
  }

  Future<void> _submit() async {
    if (_busy) return;
    final id = _idController.text.trim().toLowerCase();
    final password = _passwordController.text.trim();
    final room = int.tryParse(_roomController.text.trim());
    if (id.isEmpty || password.isEmpty || room == null) {
      setState(() => _error = '매장 아이디, 비밀번호, 방 번호를 모두 입력해 주세요.');
      return;
    }
    FocusScope.of(context).unfocus(); // 85차: 기다리는 동안 커서를 빼 둠
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      var result = await AdminSession.storeLogin(storeId: id, password: password, room: room);
      if (result.needPin) {
        if (!mounted) return;
        setState(() => _busy = false);
        final pinResult = await _askPin(id, password);
        if (pinResult == null) return; // 취소
        result = pinResult;
      }
      final session = result.session!;
      await AdminSession.savePrefs(storeId: id, room: room, autoLogin: _autoLogin);
      // 81차: 로그인 때 고른 언어 = 이 패드의 기본 언어 (토스 결제가 끝나면 여기로 돌아감)
      if (!session.isAdmin) await GuestLanguage.instance.rememberDefault();
      if (!mounted) return;
      _passwordController.clear();
      setState(() => _busy = false);
      if (session.isAdmin) {
        await _openAdmin();
      } else {
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(
            settings: const RouteSettings(name: PadShell.homeRouteName),
            builder: (_) => DashboardScreen(roomNumber: session.room),
          ),
          (_) => false,
        );
      }
    } on AdminLoginException catch (e) {
      if (!mounted) return;
      _passwordController.clear();
      setState(() {
        _busy = false;
        _error = e.message;
        _formEpoch++; // 88차: 입력칸을 새로 만들어 끼움
      });
      // 85차: 바로 다시 입력할 수 있게 — 88차: 새로 만든 칸이 화면에 붙은 뒤에
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _passwordFocus.requestFocus();
      });
    }
  }

  /// 관리자 대시보드. 나오면 로그아웃 (패드에 관리자 권한이 남지 않게) — 자동 로그인도 풂
  Future<void> _openAdmin() async {
    final closed = await Navigator.push(context, adminPadRoute(const AdminOrderScreen()));
    await AdminSession.signOut();
    // 238차: 관리자 패드를 오래 켜 둔 사이 올라온 새 버전도 로그인 화면 [업데이트 설치]에 바로 뜨게
    if (AppUpdateService.supported) unawaited(AppUpdateService.instance.check());
    await AdminSession.savePrefs(storeId: _idController.text.trim().toLowerCase(), autoLogin: false);
    if (!mounted) return;
    setState(() {
      _autoTouched = false;
      _autoLogin = _roomController.text.trim() != '0';
      if (closed == AdminPadGate.closedByOwner) {
        // DEF-017(91차): 주문 관리는 매장 관리자 패드에서만 함(11/8 팀 결정) — 관리자 웹으로 보내지 않고 다시 켜는 곳을 알려 줌
        _error = '매장 설정에서 패드 관리자 대시보드를 꺼서 닫았어요. 다시 쓰려면 관리자 웹 → 매장 설정에서 켜 주세요.';
      }
    });
  }

  /// 방 번호 0: 관리자 PIN을 한 번 더 물음. 맞으면 로그인 결과, 취소하면 null
  Future<StoreLoginResult?> _askPin(String id, String password) {
    final pinController = TextEditingController();
    bool checking = false;
    String? errorText;
    return showDialog<StoreLoginResult>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) {
          Future<void> submit() async {
            if (checking) return;
            final pin = pinController.text.trim();
            if (pin.isEmpty) return;
            setDlg(() {
              checking = true;
              errorText = null;
            });
            try {
              final r = await AdminSession.storeLogin(storeId: id, password: password, room: 0, pin: pin);
              if (ctx.mounted) Navigator.pop(ctx, r);
            } on AdminLoginException catch (e) {
              if (!ctx.mounted) return;
              pinController.clear();
              setDlg(() {
                checking = false;
                errorText = guestTr(ctx, e.message); // 91차: 서버 오류 문구도 번역 (DEF-007)
              });
            }
          }

          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Row(
              children: [
                Icon(Icons.lock, color: _navy),
                SizedBox(width: 8),
                GuestText('관리자 인증', style: TextStyle(fontWeight: FontWeight.bold)),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const GuestText('방 번호 0은 관리자 대시보드예요.\n관리자 PIN을 입력하세요.',
                    textAlign: TextAlign.center, style: TextStyle(color: Colors.grey)),
                const SizedBox(height: 16),
                TextField(
                  controller: pinController,
                  autofocus: true,
                  obscureText: true,
                  readOnly: checking, // 85차: 끄지 않음 — 틀려도 커서가 남아 바로 다시 입력
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  maxLength: 10,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 24, letterSpacing: 8, fontWeight: FontWeight.bold),
                  decoration: InputDecoration(
                    counterText: '',
                    hintText: '• • • • • •',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: _navy, width: 2),
                    ),
                    errorText: errorText,
                    errorMaxLines: 2,
                  ),
                  onSubmitted: (_) => submit(),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: checking ? null : () => Navigator.pop(ctx),
                child: const GuestText('취소', style: TextStyle(color: Colors.grey)),
              ),
              ElevatedButton(
                onPressed: checking ? null : submit,
                style: ElevatedButton.styleFrom(backgroundColor: _navy, foregroundColor: Colors.white),
                child: checking
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const GuestText('확인', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      ),
    );
  }

  InputDecoration _decoration(String label, IconData icon, {String? helper, Widget? suffix}) {
    return InputDecoration(
      labelText: guestTr(context, label),
      helperText: helper == null ? null : guestTr(context, helper),
      prefixIcon: Icon(icon),
      suffixIcon: suffix,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: _navy, width: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isAdminRoom = _roomController.text.trim() == '0';
    return Scaffold(
      backgroundColor: _navy,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 32),
          child: Container(
            width: 440,
            padding: const EdgeInsets.fromLTRB(32, 32, 32, 24),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
            // 88차: AutofillGroup(크롬 자동 완성 묶음)을 뺌 — 웹에서 묶음 전체가 로그인 <form> 하나가 되는데,
            //       방 번호 칸에서 Enter로 로그인하면 브라우저가 폼을 정리하면서 비밀번호 칸의 웹 입력 상자가 사라져
            //       "The DOM element of this text editing strategy is not currently active" 뒤로 비밀번호 입력이 안 됨.
            //       직원이 처음 한 번만 하는 화면이라 자동 완성은 없어도 됨. 실패하면 _formEpoch로 칸을 새로 만듦
            child: KeyedSubtree(
              key: ValueKey(_formEpoch),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Align(alignment: Alignment.centerRight, child: GuestLanguageButton()),
                  const Center(child: GodoriBrand(size: 56)),
                  const SizedBox(height: 12),
                  const GuestText('고도리 패드 로그인',
                      textAlign: TextAlign.center, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  const GuestText('매장 직원이 처음 한 번만 해 주세요',
                      textAlign: TextAlign.center, style: TextStyle(color: Colors.black54)),
                  const SizedBox(height: 24),
                  TextField(
                    controller: _idController,
                    // 85차: 기다리는 동안 끄지(enabled) 않고 readOnly로만 막음 (세 칸 모두)
                    readOnly: _busy,
                    autocorrect: false,
                    enableSuggestions: false,
                    textInputAction: TextInputAction.next,
                    decoration: _decoration('매장 아이디', Icons.storefront_outlined),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _passwordController,
                    focusNode: _passwordFocus,
                    readOnly: _busy,
                    obscureText: !_showPassword,
                    textInputAction: TextInputAction.next,
                    decoration: _decoration(
                      '비밀번호',
                      Icons.lock_outline,
                      suffix: IconButton(
                        tooltip: _showPassword ? '비밀번호 숨기기' : '비밀번호 보기',
                        icon: Icon(_showPassword ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                        onPressed: () => setState(() => _showPassword = !_showPassword),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _roomController,
                    readOnly: _busy,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(2)],
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submit(),
                    decoration: _decoration('방 번호', Icons.meeting_room_outlined,
                        helper: isAdminRoom ? '0 = 관리자 대시보드 (로그인 후 PIN을 한 번 더 물어요)' : '관리자 대시보드는 0'),
                  ),
                  const SizedBox(height: 6),
                  // 흰 카드(Container) 위라 눌림 효과가 보이게 Material로 한 번 감쌈 (54차)
                  Material(
                    type: MaterialType.transparency,
                    child: CheckboxListTile(
                    value: _autoLogin,
                    onChanged: _busy
                        ? null
                        : (v) => setState(() {
                              _autoLogin = v ?? false;
                              _autoTouched = true;
                            }),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    activeColor: _navy,
                    title: const GuestText('자동 로그인', style: TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: GuestText(
                      isAdminRoom
                          ? '관리자는 꺼 두는 걸 추천해요. 켜면 앱을 켤 때 PIN 없이 대시보드가 열려요.'
                          : '앱을 껐다 켜도 이 방으로 바로 들어가요.',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 4),
                    GuestText(_error!, style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.w600)),
                  ],
                  const SizedBox(height: 16),
                  SizedBox(
                    height: 52,
                    child: ElevatedButton(
                      onPressed: _busy ? null : _submit,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _navy,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      child: _busy
                          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const GuestText('로그인', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    ),
                  ),
                  // 212차: 새 버전이 있으면 맨 아래에 [업데이트 설치] (안드로이드 패드 앱, 없으면 안 보임)
                  const AppUpdateButton.panel(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

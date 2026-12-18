import 'dart:async';

import 'package:flutter/material.dart';
import 'package:boardpad/l10n/guest_language.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:boardpad/services/store_info_service.dart';
import 'package:boardpad/utils/game_meta.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/admin_session.dart';
import 'package:boardpad/screens/login_screen.dart';
import 'package:boardpad/services/app_update_service.dart';
import 'package:boardpad/shell/shell_messages.dart' show AppRelease;

/// 메인 화면 시안들이 같이 쓰는 작은 위젯·함수 모음

/// 현재 시각을 주기적으로 갱신해서 그려주는 위젯
class LiveClock extends StatefulWidget {
  final Widget Function(BuildContext context, DateTime now) builder;
  const LiveClock({super.key, required this.builder});

  @override
  State<LiveClock> createState() => _LiveClockState();
}

class _LiveClockState extends State<LiveClock> {
  DateTime _now = DateTime.now();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _now);
}

/// 오후 11:47
String formatTimeKo(DateTime t) {
  final ampm = t.hour < 12 ? '오전' : '오후';
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$ampm $h:${t.minute.toString().padLeft(2, '0')}';
}

/// 23:47
String formatTime24(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// 10월 23일 (금)
String formatDateKo(DateTime t) {
  const days = ['월', '화', '수', '목', '금', '토', '일'];
  return '${t.month}월 ${t.day}일 (${days[t.weekday - 1]})';
}

/// 패드 로그아웃 확인·로그아웃 절차 (로고 빠르게 10번 → showPadLogout). 테스트에서 바꿔 끼울 수 있게 따로 둠.
/// 78차: 팀원이 넣은 보이는 '로그아웃 · 방 변경' 버튼은 손님에게 보여서 지움 — 로고 10번만 남김.
class PadLogoutActions {
  const PadLogoutActions();

  Future<void> verifyPassword(String password) =>
      AdminSession.verifyExit(password);
  Future<void> signOut() => AdminSession.signOutPad();
}

Future<void> showPadLogout(
  BuildContext context, {
  int? roomNumber,
  PadLogoutActions actions = const PadLogoutActions(),
}) async {
  final navigator = Navigator.of(context);
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (_) => _ExitDialog(roomNumber: roomNumber, actions: actions),
  );
  if (ok != true || !context.mounted) return;
  await actions.signOut();
  if (!context.mounted) return;
  navigator.pushAndRemoveUntil(
    MaterialPageRoute(builder: (_) => const LoginScreen()),
    (_) => false,
  );
}

/// 빠르게 10번 누르면 '패드 로그아웃' 창 (55·56차)
/// 예전(47차)엔 5초 누르기로 바로 로그아웃 → 손님이 무심코 로고를 오래 누르고 있다가 로그아웃되는 일이 잦아서
/// 56차부터 빠르게 10번(누르는 사이 0.7초 안) + 패드 비밀번호(직원용) 또는 관리자 PIN을 넣어야 로그아웃됨.
/// 30초 동안 입력이 없으면 창이 저절로 닫힘. 창 바깥 누르기는 창이 뜨고 2초 뒤부터만 닫힘(연타가 넘쳐도 창이 유지되게, 62차).
class HoldToExit extends StatefulWidget {
  final Widget child;

  /// 196차: 한 번 누를 때마다 부름 (사이드바 로고 → 홈으로). 10번 세기는 그대로
  final VoidCallback? onTap;
  const HoldToExit({super.key, required this.child, this.onTap});

  /// 시험용: 연타 횟수 지우기 (196차부터 횟수를 화면끼리 같이 써서 시험끼리 섞이지 않게)
  @visibleForTesting
  static void debugResetTaps() => _HoldToExitState._resetTaps();

  /// 431차 시험용: 연타 사이 최대 간격 — 실제 시계(DateTime.now)로 재서, PC가 바쁘면 시험 속 '빠른 연타' 사이가
  /// 0.7초를 넘어 횟수가 처음부터 다시 세져 코드 검사가 가끔 실패했음 → 시험에서는 넉넉하게
  @visibleForTesting
  static Duration debugMaxGap = const Duration(milliseconds: 700);

  @override
  State<HoldToExit> createState() => _HoldToExitState();
}

class _HoldToExitState extends State<HoldToExit> {
  static const _tapsNeeded = 10;

  // 196차: 로고를 한 번 누르면 홈으로 돌아가서 내부 화면의 로고(이 위젯)가 사라짐
  // → 연타 횟수를 화면끼리 같이 써야 내부 화면에서도 10번이 이어서 셈
  static int _taps = 0;
  static DateTime? _lastTap;
  bool _dialogOpen = false;

  static void _resetTaps() {
    _taps = 0;
    _lastTap = null;
  }

  void _onTap() {
    if (_dialogOpen) return;
    final now = DateTime.now();
    final last = _lastTap;
    _taps = (last != null && now.difference(last) <= HoldToExit.debugMaxGap) ? _taps + 1 : 1;
    _lastTap = now;
    if (_taps >= _tapsNeeded) {
      _taps = 0;
      _lastTap = null;
      _askExit();
      return;
    }
    widget.onTap?.call();
  }

  Future<void> _askExit() async {
    if (!mounted || _dialogOpen) return;
    _dialogOpen = true;
    // 62차: 연타하다 11·12번째 터치가 창 바깥(어두운 배경)에 닿으면 창이 바로 닫혀서 다시 10번을 눌러야 했음
    // → 창이 뜬 뒤 2초 동안은 바깥을 눌러도 안 닫힘(_ExitDialog의 PopScope), 2초 뒤부터는 바깥을 누르면 닫힘
    try {
      await showPadLogout(context);
    } finally {
      _dialogOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Listener: 누르는 순간 바로 셈(GestureDetector의 탭 판정·더블탭 대기 없이)
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) => _onTap(),
      child: widget.child,
    );
  }
}

/// 패드 로그아웃 확인 창 — 맞으면 true로 닫힘
class _ExitDialog extends StatefulWidget {
  final int? roomNumber;
  final PadLogoutActions actions;
  const _ExitDialog({this.roomNumber, required this.actions});

  @override
  State<_ExitDialog> createState() => _ExitDialogState();
}

class _ExitDialogState extends State<_ExitDialog> {
  final _controller = TextEditingController();
  Timer? _idle;
  Timer? _armTimer;
  bool _checking = false;
  bool _outsideCloses = false; // 62차: 창이 뜨고 2초 뒤부터 바깥을 누르면 닫힘
  String? _error;
  String? _updateMsg; // 158차: 새 버전 설치 안내 (직원용)

  /// 창이 뜬 뒤 이 시간 동안은 바깥 터치(연타가 넘친 것)를 무시
  static const outsideGrace = Duration(seconds: 2);

  @override
  void initState() {
    super.initState();
    _resetIdle();
    // 158차: 직원 창을 열 때 새 버전을 한 번 더 확인 (안드로이드 패드 앱만 — 아니면 아무것도 안 함)
    if (AppUpdateService.supported) AppUpdateService.instance.check();
    _armTimer = Timer(outsideGrace, () {
      if (mounted) setState(() => _outsideCloses = true);
    });
  }

  // 30초 동안 아무 입력이 없으면 닫힘 (손님이 잘못 눌러 띄운 경우)
  void _resetIdle() {
    _idle?.cancel();
    _idle = Timer(const Duration(seconds: 30), () {
      if (mounted && !_checking) Navigator.of(context).pop(false);
    });
  }

  @override
  void dispose() {
    _idle?.cancel();
    _armTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final pw = _controller.text.trim();
    if (pw.isEmpty || _checking) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      await widget.actions.verifyPassword(pw);
      if (mounted) Navigator.of(context).pop(true);
    } on AdminLoginException catch (e) {
      if (!mounted) return;
      _controller.clear();
      setState(() {
        _checking = false;
        _error = e.message;
      });
      _resetIdle();
    }
  }

  /// 158차: 새 버전 설치 — 로그아웃과 같은 비밀번호(패드 비밀번호 또는 관리자 PIN)를 먼저 확인
  Future<void> _installUpdate() async {
    final pw = _controller.text.trim();
    if (_checking) return;
    if (pw.isEmpty) {
      setState(() => _error = '먼저 패드 비밀번호 또는 관리자 PIN을 넣어 주세요.');
      return;
    }
    setState(() {
      _checking = true;
      _error = null;
      _updateMsg = '새 버전을 받는 중이에요… (1~2분)';
    });
    try {
      await widget.actions.verifyPassword(pw);
    } on AdminLoginException catch (e) {
      if (!mounted) return;
      _controller.clear();
      setState(() {
        _checking = false;
        _error = e.message;
        _updateMsg = null;
      });
      _resetIdle();
      return;
    }
    final msg = await AppUpdateService.instance.install();
    if (!mounted) return;
    setState(() {
      _checking = false;
      _updateMsg = msg;
    });
    _resetIdle();
  }

  Widget _updateBox() {
    if (!AppUpdateService.supported) return const SizedBox.shrink();
    final svc = AppUpdateService.instance;
    return ValueListenableBuilder<AppRelease?>(
      valueListenable: svc.available,
      builder: (context, release, _) {
        final now = svc.installed.value;
        final nowText = now == null ? '' : '지금 앱 버전 ${now.name}+${now.code}';
        if (release == null) {
          if (nowText.isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(nowText, style: const TextStyle(fontSize: 12, color: Colors.black38)),
          );
        }
        final mb = release.size > 0 ? ' · ${(release.size / 1048576).toStringAsFixed(0)}MB' : '';
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.only(top: 16),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFEEF2FF),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('고도리 앱 새 버전 ${release.versionName}+${release.versionCode}$mb',
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              if (nowText.isNotEmpty)
                Text(nowText, style: const TextStyle(fontSize: 12, color: Colors.black54)),
              if (release.notes.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(release.notes, style: const TextStyle(color: Colors.black87, height: 1.35)),
              ],
              if (_updateMsg != null) ...[
                const SizedBox(height: 8),
                Text(_updateMsg!, style: const TextStyle(color: Color(0xFF2E3A8C), height: 1.35)),
              ],
              const SizedBox(height: 10),
              // 238차: 비밀번호를 넣기 전엔 버튼을 끄고 안내 — 예전엔 먼저 누르면 '비밀번호를 넣어 주세요'가 떠서
              //   비밀번호를 넣고 한 번 더 눌러야 했음
              if (_controller.text.trim().isEmpty)
                const Padding(
                  padding: EdgeInsets.only(bottom: 6),
                  child: Text('위 칸에 패드 비밀번호 또는 관리자 PIN을 넣으면 바로 설치할 수 있어요.',
                      style: TextStyle(fontSize: 12, color: Colors.black54)),
                ),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  onPressed: _checking || _controller.text.trim().isEmpty ? null : _installUpdate,
                  icon: const Icon(Icons.system_update_alt, size: 18),
                  label: const Text('새 버전 설치'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    // 바깥 터치·뒤로 가기는 maybePop → canPop이 false면 무시. '닫기'·'로그아웃' 버튼(Navigator.pop)은 언제나 됨
    return PopScope(
      canPop: _outsideCloses && !_checking,
      child: _dialog(context),
    );
  }

  Widget _dialog(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      scrollable: true, // 158차: 새 버전 칸 + 키보드가 올라와도 넘치지 않게
      title: const Text(
        '패드 로그아웃',
        style: TextStyle(fontWeight: FontWeight.bold),
      ),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.roomNumber != null) ...[
              Text(
                '현재 방: ${widget.roomNumber}번',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
            ],
            const Text(
              '방 번호를 바꾸려면 로그아웃한 뒤 다시 로그인하세요.\n직원이 패드 비밀번호 또는 관리자 PIN을 입력해 주세요.',
              style: TextStyle(color: Colors.black54, height: 1.4),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _controller,
              autofocus: true,
              obscureText: true,
              readOnly: _checking, // 85차: 끄지 않음 — 틀려도 커서가 남아 바로 다시 입력 (웹에서 껐다 켜면 입력이 막힐 수 있음)
              onChanged: (_) {
                _resetIdle();
                setState(() {}); // 238차: [새 버전 설치]는 비밀번호를 넣어야 켜짐
              },
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: '비밀번호 또는 PIN',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                errorText: _error,
                errorMaxLines: 4,
              ),
            ),
            _updateBox(), // 158차: 안드로이드 패드 앱에서 새 버전이 있을 때만 (손님 화면엔 안 보임)
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _checking ? null : () => Navigator.of(context).pop(false),
          child: const Text('닫기'),
        ),
        FilledButton(
          onPressed: _checking ? null : _submit,
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF1E2B3C),
          ),
          child: _checking
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Text('로그아웃'),
        ),
      ],
    );
  }
}

/// 매장 전화번호 (settings/storeInfo). 없으면 아무것도 안 그림
class StorePhoneText extends StatelessWidget {
  final TextStyle style;
  const StorePhoneText({super.key, required this.style});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      future: StoreInfoService.phoneNumber(),
      builder: (context, snapshot) {
        final phone = snapshot.data ?? '';
        if (phone.isEmpty) return const SizedBox.shrink();
        return Text(phone, style: style);
      },
    );
  }
}

/// `settings/<docId>` 문서의 items 중 첫 번째 항목 제목 (공지: notices, 이벤트: events)
class LatestItemTitle extends StatelessWidget {
  final String docId;
  final String emptyText;
  final TextStyle style;
  final int maxLines;

  /// 159차: true면 첫 글 하나가 아니라 글 제목을 모두 (칸에 들어가는 만큼, 넘치면 '외 N개') — 홈 '진행 중인 이벤트'
  final bool showAll;

  const LatestItemTitle({
    super.key,
    required this.docId,
    required this.emptyText,
    required this.style,
    this.maxLines = 2,
    this.showAll = false,
  });

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot>(
      stream: StoreScope.col('settings').doc(docId).snapshots(),
      builder: (context, snapshot) {
        final titles = <String>[];
        final data = snapshot.data?.data();
        if (data is Map<String, dynamic>) {
          final items = data['items'];
          if (items is List) {
            for (final it in items) {
              if (it is! Map) continue;
              // 매장이 넣은 번역(translations) → 없으면 번역표에 같은 문장이 있을 때만 (81차)
              final t = GuestLanguage.instance.translateExact(guestField(context, it, 'title')).trim();
              if (t.isNotEmpty) titles.add(t);
              if (!showAll) break;
            }
          }
        }
        if (titles.isEmpty || !showAll) {
          return Text(
            titles.isEmpty ? guestTr(context, emptyText) : titles.first,
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
            style: style,
          );
        }
        // 여러 개: 한 줄에 하나 (• 제목), 칸에 들어가는 줄 수만큼
        return LayoutBuilder(builder: (context, box) {
          final lineH = (style.fontSize ?? 15) * (style.height ?? 1.4) + 2;
          final fit = box.maxHeight.isFinite ? (box.maxHeight / lineH).floor().clamp(1, 20).toInt() : titles.length;
          final more = titles.length > fit ? titles.length - (fit - 1) : 0;
          final shown = more > 0 ? titles.take(fit - 1).toList() : titles;
          Widget line(String t, {bool muted = false}) => Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(t,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: muted ? style.copyWith(fontWeight: FontWeight.w700) : style),
              );
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final t in shown) line('• $t'),
              if (more > 0) line(guestTr(context, '외 $more개'), muted: true),
            ],
          );
        });
      },
    );
  }
}

/// 게임 목록의 인원 필터 값 (게임 목록 화면의 playerOptions와 같아야 함)
const List<String> homePlayerOptions = [
  '2인전용',
  '2인이상',
  '3인이상',
  '4인이상',
  '5인이상',
  '6인이상',
];

/// settings/genres 문서의 장르 목록
Future<List<String>> loadGenres() async {
  try {
    final doc = await StoreScope.col('settings').doc('genres').get();
    GenreNames.update((doc.data() ?? {})['translations']); // 159차: 장르 이름 번역
    final items = (doc.data() ?? {})['items'];
    if (items is List) return items.map((e) => e.toString()).toList();
  } catch (_) {}
  return [];
}

/// 필터 값 하나를 고르는 아래쪽 시트. 고르면 onPick이 불림
Future<void> showFilterPicker({
  required BuildContext context,
  required String title,
  required Future<List<String>> options,
  required void Function(String value) onPick,
  bool showDifficultyColors = false,
}) {
  return showModalBottomSheet(
    context: context,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 24, 28, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GuestText(
              title,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 18),
            FutureBuilder<List<String>>(
              future: options,
              builder: (context, snapshot) {
                if (!snapshot.hasData) {
                  return const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                final list = snapshot.data!;
                if (list.isEmpty) {
                  return const Text(
                    '선택할 항목이 없어요.',
                    style: TextStyle(color: Colors.grey),
                  );
                }
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: list.map((value) {
                    return ActionChip(
                      avatar: showDifficultyColors
                          ? CircleAvatar(
                              backgroundColor: difficultyColor(value),
                              radius: 7,
                            )
                          : null,
                      // 159차: 장르는 매장이 만든 이름이라 서버 번역(GenreNames), 그 밖에는 고정 번역
                      // 299차: 난이도는 매장이 정한 이름(언어별), 장르는 위처럼
                      label: Text(showDifficultyColors ? difficultyName(context, value) : GenreNames.of(context, value), style: const TextStyle(fontSize: 17)),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      shape: const StadiumBorder(),
                      onPressed: () {
                        Navigator.pop(ctx);
                        onPick(value);
                      },
                    );
                  }).toList(),
                );
              },
            ),
          ],
        ),
      ),
    ),
  );
}

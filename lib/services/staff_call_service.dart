import 'package:boardpad/l10n/guest_language.dart';
import 'package:boardpad/models/staff_call_reason.dart';
import 'package:boardpad/widgets/home/home_theme.dart';
import 'package:flutter/material.dart';
import 'package:boardpad/services/admin_session.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:boardpad/services/store_scope.dart';

class StaffCallService {
  /// 139차(팀원 staff-call-reason 브랜치에서 가져옴): '직원 호출'을 누르면 사유 고르기 창.
  /// 159차: 사유를 여러 개 고른 뒤 [호출하기]를 한 번 누르면 호출 한 건으로 감 (예전엔 누를 때마다 한 건씩 → 관리자 패드에 여러 건)
  static Future<void> callStaff(BuildContext context, int roomNumber) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => StaffCallDialog(onSend: (reasons) => sendCall(roomNumber, [for (final r in reasons) r.key])),
    );
  }

  /// 호출 문서 만들기 — 보안 규칙: 로그인한 그 방 패드만, 자기 방 번호로 호출 가능
  /// reasons(159차) = 고른 사유 전부, reason = 첫 번째 (예전 관리자 화면·방 현황판도 읽을 수 있게)
  static Future<void> sendCall(int roomNumber, List<String> reasonKeys) async {
    await AdminSession.ensureSignedIn();
    final col = StoreScope.col('staff_calls');
    final base = <String, dynamic>{
      'roomNumber': roomNumber,
      'timestamp': FieldValue.serverTimestamp(),
      'isAcknowledged': false,
    };
    if (reasonKeys.isEmpty) {
      await col.add(base);
      return;
    }
    try {
      await col.add({...base, 'reason': reasonKeys.first, if (reasonKeys.length > 1) 'reasons': reasonKeys});
    } on FirebaseException catch (e) {
      // 보안 규칙이 아직 reasons 필드를 모르면(규칙 배포 전) 거절됨 → 예전처럼 사유마다 한 건씩.
      // 앱과 규칙의 배포 순서가 어긋나도 호출 자체는 끊기지 않게 하려는 것. 규칙이 배포된 뒤에는 이 길로 오지 않음
      if (e.code != 'permission-denied') rethrow;
      for (final k in reasonKeys) {
        try {
          await col.add({...base, 'reason': k});
        } on FirebaseException catch (e2) {
          if (e2.code != 'permission-denied') rethrow;
          await col.add(base);
          return;
        }
      }
    }
  }
}

/// 직원 호출 창 — 사유 타일을 눌러 여러 개 고르고(다시 누르면 빼기) [호출하기]로 한 번에 보냄 (159차).
/// [onSend] 를 밖에서 받는 건 화면 테스트에서 서버 없이 확인하려는 것 (test/staff_call_reason_test.dart)
class StaffCallDialog extends StatefulWidget {
  const StaffCallDialog({super.key, required this.onSend});

  final Future<void> Function(List<StaffCallReason> reasons) onSend;

  @override
  State<StaffCallDialog> createState() => _StaffCallDialogState();
}

class _StaffCallDialogState extends State<StaffCallDialog> {
  final Set<String> _picked = {}; // 고른 사유 key
  bool _sending = false;
  List<StaffCallReason>? _lastSent; // 보낸 사유 (보낸 뒤에는 고르기 막음 — 또 부르려면 창을 다시 열기)
  String? _error;

  List<StaffCallReason> get _pickedList => [for (final r in guestStaffCallReasons) if (_picked.contains(r.key)) r];

  void _toggle(StaffCallReason r) {
    if (_sending || _lastSent != null) return;
    setState(() {
      _error = null;
      if (!_picked.remove(r.key)) _picked.add(r.key);
    });
  }

  Future<void> _send() async {
    if (_sending || _lastSent != null || _picked.isEmpty) return;
    final list = _pickedList;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.onSend(list);
      if (!mounted) return;
      setState(() {
        _lastSent = list;
        _sending = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e is AdminLoginException ? e.message : '직원 호출을 보내지 못했어요. 인터넷 연결을 확인해 주세요.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final sent = _lastSent != null;
    return Dialog(
      backgroundColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(),
              const SizedBox(height: 18),
              LayoutBuilder(
                builder: (context, c) {
                  // 패드는 3칸, 좁은 화면(폰)은 2칸. 191차: 항목이 4개면 패드도 2칸(2×2)
                  final reasons = guestStaffCallReasons;
                  final cols = c.maxWidth >= 520 && reasons.length % 3 == 0 ? 3 : 2;
                  const gap = 12.0;
                  final tileWidth = (c.maxWidth - gap * (cols - 1)) / cols;
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (final r in reasons) SizedBox(width: tileWidth, height: 136, child: _tile(r)),
                    ],
                  );
                },
              ),
              if (_lastSent != null || _error != null) ...[
                const SizedBox(height: 14),
                _statusBanner(),
              ],
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 56,
                      child: FilledButton.icon(
                        onPressed: (_picked.isEmpty || _sending || sent) ? null : _send,
                        icon: _sending
                            ? const SizedBox(
                                width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white))
                            : Icon(sent ? Icons.check_circle_rounded : Icons.notifications_active_rounded),
                        label: GuestText(
                          sent ? '호출했어요' : (_picked.isEmpty ? '필요한 것을 골라 주세요' : '호출하기'),
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                        ),
                        style: FilledButton.styleFrom(
                          backgroundColor: kOrange,
                          disabledBackgroundColor: sent ? const Color(0xFF1E7B4F) : const Color(0xFFE9E3D8),
                          disabledForegroundColor: sent ? Colors.white : kMuted,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    height: 56,
                    child: FilledButton(
                      onPressed: () => Navigator.pop(context),
                      style: FilledButton.styleFrom(
                        backgroundColor: kInk,
                        minimumSize: const Size(140, 56),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      child: const GuestText('닫기', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(color: kOrange, borderRadius: BorderRadius.circular(14)),
          child: const Icon(Icons.notifications_active_rounded, color: Colors.white, size: 28),
        ),
        const SizedBox(width: 14),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GuestText('직원 호출', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: kInk)),
              SizedBox(height: 2),
              GuestText(
                '필요한 것을 모두 고른 뒤 호출하기를 눌러 주세요',
                style: TextStyle(fontSize: 15, color: kMuted, height: 1.35),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tile(StaffCallReason r) {
    final picked = _picked.contains(r.key);
    final enabled = !_sending && _lastSent == null;
    final fg = picked ? Colors.white : kInk;
    return Material(
      color: picked ? kOrange : kBg,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? () => _toggle(r) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                height: 32,
                child: Icon(picked ? Icons.check_circle_rounded : r.icon, size: 30, color: picked ? Colors.white : kOrange),
              ),
              const SizedBox(height: 8),
              // 번역문이 길어도 잘리지 않게 한 줄 안에서 글자를 줄임
              FittedBox(
                fit: BoxFit.scaleDown,
                child: GuestText(
                  r.label,
                  maxLines: 1,
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: fg),
                ),
              ),
              const SizedBox(height: 2),
              GuestText(
                r.hint,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, height: 1.3, color: picked ? Colors.white70 : kMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusBanner() {
    final isError = _error != null;
    final color = isError ? const Color(0xFFC0392B) : const Color(0xFF1E7B4F);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: isError ? const Color(0xFFFDECEA) : const Color(0xFFE8F5EE),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(isError ? Icons.error_outline_rounded : Icons.check_circle_rounded, color: color, size: 22),
          const SizedBox(width: 10),
          if (!isError) ...[
            Flexible(
              child: Text(_lastSent!.map((r) => guestTr(context, r.label)).join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: color)),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: GuestText(
              isError ? _error! : '직원에게 전달했어요. 잠시만 기다려 주세요.',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: color, height: 1.3),
            ),
          ),
        ],
      ),
    );
  }
}

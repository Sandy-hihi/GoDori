import 'package:flutter/material.dart';

import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';

/// 372차: 관리자 웹에서 저장 안 한 변경이 있을 때 다른 탭·로그아웃 전에 물어보는 공용 장치.
/// (352차에 토스 POS 탭에만 있던 것을 번역 관리·홈 화면 꾸미기·매장 설정·패드 공지 보내기로 넓힘)
///
/// 쓰는 법
/// - 저장·보내기 칸이 있는 화면/카드의 State가 initState에서 [register], dispose에서 [unregister].
///   (isDirty = 지금 저장 안 한 변경이 있는지, save = 저장 함수 — 없으면 '저장하고 나가기'는 안 보임)
/// - 그 화면의 사이드바에 `beforeLeave: () => UnsavedGuard.instance.confirmLeave(context)`.
/// - 화면이 바뀌면 이전 화면의 State가 dispose되면서 등록도 지워짐(관리자 웹은 한 번에 한 화면).
class UnsavedGuard {
  UnsavedGuard._();
  static final UnsavedGuard instance = UnsavedGuard._();

  final Map<Object, _Entry> _entries = {};

  void register(Object owner, {required String label, required bool Function() isDirty, Future<void> Function()? save}) {
    _entries[owner] = _Entry(label, isDirty, save);
  }

  void unregister(Object owner) => _entries.remove(owner);

  bool get hasDirty => _entries.values.any((e) => e.isDirty());

  /// 나가도 되면 true, 머물러야 하면 false.
  /// 바뀐 게 없으면 묻지 않고 true. 있으면 [머물기 / 저장 안 하고 나가기 / 저장하고 나가기].
  /// [title]·[body]·[notice]·[discardLabel]을 주면 '저장' 말고 '보내기' 같은 화면에 맞게 바꿈(저장 함수가 없는 칸만 있으면 '저장하고 나가기'는 빠짐).
  Future<bool> confirmLeave(
    BuildContext context, {
    String title = '저장하지 않은 변경이 있어요',
    String? body,
    String notice = '저장하지 않고 나가면 바꾼 내용이 사라져요.',
    String discardLabel = '저장 안 하고 나가기',
  }) async {
    final dirty = [for (final e in _entries.values) if (e.isDirty()) e];
    if (dirty.isEmpty) return true;
    // 같은 이름은 묶어서 '번역 문구 3곳'처럼
    final counts = <String, int>{};
    for (final e in dirty) {
      counts[e.label] = (counts[e.label] ?? 0) + 1;
    }
    final parts = [for (final c in counts.entries) c.value > 1 ? '${c.key} ${c.value}곳' : c.key];
    final canSave = dirty.every((e) => e.save != null);
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => ToolDialogShell(
        icon: Icons.save_outlined,
        title: title,
        width: 480,
        children: [
          Text(body ?? '${parts.join(' · ')}에서 바꾼 내용을 아직 저장하지 않았어요.',
              style: const TextStyle(height: 1.5, fontWeight: FontWeight.w600)),
          ToolNotice(text: notice, kind: ToolNoticeKind.warn),
        ],
        actions: [
          ToolDialogButton(label: '머물기', onPressed: () => Navigator.pop(ctx, 'stay')),
          ToolDialogButton(label: discardLabel, onPressed: () => Navigator.pop(ctx, 'discard')),
          if (canSave) ToolDialogButton(label: '저장하고 나가기', primary: true, onPressed: () => Navigator.pop(ctx, 'save')),
        ],
      ),
    );
    if (!context.mounted) return false;
    if (r == 'discard') return true;
    if (r != 'save') return false;
    for (final e in dirty) {
      if (e.isDirty()) await e.save!();
    }
    // 저장 뒤 화면이 새 값으로 다시 그려진 다음에 '아직 바뀐 게 남았나' 확인 (저장에 실패하면 오류 안내가 뜨고 그대로 머묾)
    await WidgetsBinding.instance.endOfFrame;
    return !hasDirty;
  }
}

class _Entry {
  final String label;
  final bool Function() isDirty;
  final Future<void> Function()? save;
  _Entry(this.label, this.isDirty, this.save);
}

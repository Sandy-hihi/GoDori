import 'package:flutter/material.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_dialog_width.dart';
import 'package:boardpad/widgets/admin_page.dart';

/// 301차: 보드게임 관리 > 더보기 안 창들(영어 이름·설명 채우기, 고화질 사진 받기)이 같이 쓰는 모양.
/// 흰 둥근 창 + 아이콘 머리(제목·한 줄 설명) + 안내 줄 + 숫자 칸 + 진행 막대 + 아래 버튼.

/// 창 틀 — 머리(아이콘·제목·설명) / 스크롤되는 내용 / 아래 버튼
class ToolDialogShell extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final List<Widget> children;
  final List<Widget> actions;
  final double width;
  final EdgeInsets insetPadding;

  /// 정하면 창 높이를 고정 — 안 내용이 달라져도 아래 버튼이 같은 자리에 있음 (재고 연결 창들)
  final double? fixedHeight;

  /// false면 children을 스크롤 없이 그대로 두고(마지막에 Expanded 리스트를 넣을 수 있게) — fixedHeight 필요
  final bool scrollBody;

  /// 아래 버튼 줄 왼쪽에 놓는 버튼 (예: 지우기처럼 가끔 쓰는 것)
  final List<Widget> leftActions;
  const ToolDialogShell({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.children,
    required this.actions,
    this.width = 560,
    this.insetPadding = const EdgeInsets.all(24),
    this.fixedHeight,
    this.scrollBody = true,
    this.leftActions = const [],
  });

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.sizeOf(context).height * 0.9;
    final fixed = fixedHeight == null ? null : (fixedHeight! < maxH ? fixedHeight! : maxH);
    final bodyChildren = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: scrollBody ? MainAxisSize.min : MainAxisSize.max,
      children: children,
    );
    final Widget body = scrollBody
        ? SingleChildScrollView(padding: const EdgeInsets.fromLTRB(24, 18, 24, 8), child: bodyChildren)
        : Padding(padding: const EdgeInsets.fromLTRB(24, 18, 24, 8), child: bodyChildren);
    final column = Column(
      mainAxisSize: fixed == null ? MainAxisSize.min : MainAxisSize.max,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(color: kAdminAccent, borderRadius: BorderRadius.circular(12)),
                child: Icon(icon, color: Colors.white, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, height: 1.2)),
                    if (subtitle != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(subtitle!, style: const TextStyle(fontSize: 13, color: kAdminMuted, height: 1.35)),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const Divider(height: 1, color: kAdminBorder),
        if (fixed != null) Expanded(child: body) else Flexible(child: body),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
          child: Row(
            children: [
              for (var i = 0; i < leftActions.length; i++) ...[
                if (i > 0) const SizedBox(width: 4),
                leftActions[i],
              ],
              const Spacer(),
              for (var i = 0; i < actions.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                actions[i],
              ],
            ],
          ),
        ),
      ],
    );
    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      insetPadding: insetPadding,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: SizedBox(width: adminDialogWidth(context, width), height: fixed, child: column),
      ),
    );
  }
}

/// 아래 버튼: 보조(글자) / 대표(남색 채움)
class ToolDialogButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool primary;
  const ToolDialogButton({super.key, required this.label, required this.onPressed, this.primary = false});

  @override
  Widget build(BuildContext context) {
    if (!primary) {
      return TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 44),
          padding: const EdgeInsets.symmetric(horizontal: 18),
          foregroundColor: kAdminMuted,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
      );
    }
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: kAdminAccent,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 22),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: Text(label, style: const TextStyle(fontWeight: FontWeight.w800)),
    );
  }
}

/// 안내 줄 — 아이콘 + 글자 (한 줄에 한 가지 설명)
class ToolPoints extends StatelessWidget {
  final List<(IconData, String)> items;
  const ToolPoints({super.key, required this.items});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final it in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(color: kAdminAccentSoft, borderRadius: BorderRadius.circular(8)),
                  child: Icon(it.$1, size: 16, color: kAdminAccent),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(it.$2, style: const TextStyle(fontSize: 14, height: 1.5, color: Color(0xFF2B3440))),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 숫자 한 칸 (이름 + 큰 숫자)
class ToolStat extends StatelessWidget {
  final String label;
  final String value;
  final Color? color;
  const ToolStat({super.key, required this.label, required this.value, this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 112),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(color: const Color(0xFFF6F7F9), borderRadius: BorderRadius.circular(12), border: Border.all(color: kAdminBorder)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: const TextStyle(fontSize: 12, color: kAdminMuted, fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: color ?? kAdminAccent)),
        ],
      ),
    );
  }
}

class ToolStatRow extends StatelessWidget {
  final List<ToolStat> stats;
  const ToolStatRow({super.key, required this.stats});

  @override
  Widget build(BuildContext context) => Wrap(spacing: 8, runSpacing: 8, children: stats);
}

/// 알림 상자 (info 회색 / warn 노랑 / danger 빨강)
enum ToolNoticeKind { info, warn, danger }

class ToolNotice extends StatelessWidget {
  final String text;
  final ToolNoticeKind kind;
  final IconData? icon;
  final Widget? child;
  const ToolNotice({super.key, this.text = '', this.kind = ToolNoticeKind.info, this.icon, this.child});

  @override
  Widget build(BuildContext context) {
    final (bg, fg, ic) = switch (kind) {
      ToolNoticeKind.info => (const Color(0xFFF1F4F8), const Color(0xFF445064), Icons.info_outline_rounded),
      ToolNoticeKind.warn => (const Color(0xFFFFF6E0), const Color(0xFF8A5A00), Icons.warning_amber_rounded),
      ToolNoticeKind.danger => (const Color(0xFFFFEBEE), const Color(0xFFB71C1C), Icons.error_outline_rounded),
    };
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon ?? ic, size: 18, color: fg),
          const SizedBox(width: 10),
          Expanded(child: child ?? Text(text, style: TextStyle(color: fg, fontSize: 13, height: 1.5))),
        ],
      ),
    );
  }
}

/// 선택 칸 — 둥근 테두리 안에 체크 + 제목 + 작은 설명
class ToolCheckTile extends StatelessWidget {
  final bool value;
  final String title;
  final String? subtitle;
  final ValueChanged<bool>? onChanged;
  const ToolCheckTile({super.key, required this.value, required this.title, this.subtitle, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    return Material(
      color: value ? kAdminAccentSoft : Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: enabled ? () => onChanged!(!value) : null,
        child: Container(
          padding: const EdgeInsets.fromLTRB(6, 8, 14, 8),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: value ? kAdminAccent : kAdminBorder)),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Checkbox(value: value, onChanged: enabled ? (v) => onChanged!(v == true) : null, activeColor: kAdminAccent),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: enabled ? null : Colors.black38, height: 1.35)),
                      if (subtitle != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(subtitle!, style: const TextStyle(fontSize: 12, color: kAdminMuted, height: 1.4)),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 진행 막대 + 글자
class ToolProgress extends StatelessWidget {
  final double value;
  final String label;
  const ToolProgress({super.key, required this.value, required this.label});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: LinearProgressIndicator(value: value.clamp(0.0, 1.0), minHeight: 8, color: kAdminAccent, backgroundColor: kAdminAccentSoft),
        ),
        const SizedBox(height: 8),
        Text(label, style: const TextStyle(fontSize: 13, color: kAdminMuted, fontWeight: FontWeight.w600)),
      ],
    );
  }
}

/// 작은 소제목
class ToolHeading extends StatelessWidget {
  final String text;
  const ToolHeading(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Text(text, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800));
}

/// 입력 칸 모양 — 둥근 모서리·옅은 테두리 (제목·내용·메모 같은 칸에 같이 씀)
InputDecoration toolInput({String? hint, String? label, String? suffix, bool isDense = true}) => InputDecoration(
      hintText: hint,
      labelText: label,
      suffixText: suffix,
      isDense: isDense,
      filled: true,
      fillColor: const Color(0xFFF8F9FB),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: kAdminBorder)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: kAdminBorder)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: kAdminAccent, width: 1.5)),
    );

/// 칸 위 작은 제목
class ToolFieldLabel extends StatelessWidget {
  final String text;
  const ToolFieldLabel(this.text, {super.key});

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(text, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)));
}

/// 둘·셋 중 하나 고르기 — 둥근 묶음 안에서 고른 칸이 남색 (예: 텍스트 / 이미지, 입고 / 출고)
class ToolSegment<T> extends StatelessWidget {
  final List<(T value, String label, IconData? icon)> options;
  final T value;
  final ValueChanged<T>? onChanged;
  /// true면 글자 크기만큼만 차지(화면 위쪽 필터 줄용), false면 팝업 폭에 꽉 차게
  final bool compact;
  const ToolSegment({super.key, required this.options, required this.value, required this.onChanged, this.compact = false});

  Widget _flex({required Widget child}) => compact ? child : Expanded(child: child);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      // 화면 위 필터 줄(compact)은 버튼 묶음(AdminToolGroup)과 같이 흰 바탕 + 테두리, 팝업 안은 연한 회색 바탕
      decoration: compact
          ? BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: kAdminBorder))
          : BoxDecoration(color: const Color(0xFFF1F3F6), borderRadius: BorderRadius.circular(12)),
      child: Row(
        mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
        children: [
          for (final o in options)
            _flex(
              child: GestureDetector(
                onTap: onChanged == null ? null : () => onChanged!(o.$1),
                behavior: HitTestBehavior.opaque,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  padding: EdgeInsets.symmetric(vertical: compact ? 9 : 11, horizontal: compact ? 16 : 0),
                  decoration: BoxDecoration(
                    color: o.$1 == value ? kAdminAccent : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (o.$3 != null) ...[
                        Icon(o.$3, size: 17, color: o.$1 == value ? Colors.white : kAdminMuted),
                        const SizedBox(width: 6),
                      ],
                      Text(o.$2,
                          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: o.$1 == value ? Colors.white : const Color(0xFF445064))),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 눌러서 켜고 끄는 둥근 알약 (요일 고르기·종류 고르기) — 켜짐은 남색, 꺼짐은 흰색 테두리
class ToolChip extends StatelessWidget {
  final String label;
  final bool selected;
  final IconData? icon;
  final VoidCallback? onTap;
  const ToolChip({super.key, required this.label, required this.selected, this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: selected ? kAdminAccent : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: selected ? kAdminAccent : kAdminBorder),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null || selected) ...[
              Icon(icon ?? Icons.check_rounded, size: 16, color: selected ? Colors.white : kAdminMuted),
              const SizedBox(width: 5),
            ],
            Text(label, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: selected ? Colors.white : const Color(0xFF445064))),
          ]),
        ),
      );
}

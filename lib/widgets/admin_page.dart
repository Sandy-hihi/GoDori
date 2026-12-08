import 'package:flutter/material.dart';

import 'package:boardpad/widgets/admin_colors.dart';

/// 241차: 관리자 웹 화면 공통 모양 — 업무 분배·주차 관리·재고관리를 같은 모양으로 (사용자 2026-12-02 "시각적으로 개선")
///   AdminPageHeader  제목 줄 (아이콘 타일 + 제목 + 설명 + 오른쪽 버튼)
///   AdminTabs        제목 아래 알약 모양 탭 (아이콘 + 글, 고른 탭은 남색)
///   AdminPanel       흰 카드 (옅은 테두리·그림자, 선택: 아이콘 + 제목 + 설명 + 오른쪽 버튼 머리)
///   AdminStat        숫자 한 칸 (요약 줄)
///   AdminBadge       작은 상태 표시 (색 + 선택 아이콘)
///   AdminEmpty       빈 화면 안내 / AdminFeatureOff 기능이 꺼져 있을 때
/// 관리자 웹은 한국어만 — 번역 없음

const Color kAdminPageBg = Color(0xFFF4F6F8);
const Color kAdminBorder = Color(0xFFE6E9EE);
const Color kAdminOk = Color(0xFF2E7D4F);
const Color kAdminWarn = Color(0xFFB7791F);
const Color kAdminDanger = Color(0xFFC62828);
const Color kAdminInfo = Color(0xFF2F6FDE);
const Color kAdminMuted = Color(0xFF6B7280);

class AdminPageHeader extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final List<Widget> actions;

  /// 299차: 오른쪽 버튼 줄이 제목 옆에 들어가려면 필요한 본문 폭. 이보다 좁으면 제목 아래 줄로 내려감
  ///   (버튼이 많은 음식 메뉴·보드게임은 크게 — 제목과 버튼이 바짝 붙지 않게)
  final double actionsBesideFrom;
  const AdminPageHeader({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.actions = const [],
    this.actionsBesideFrom = 760,
  });

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 700;
    final tile = Container(
      width: narrow ? 42 : 50,
      height: narrow ? 42 : 50,
      decoration: BoxDecoration(color: kAdminAccent, borderRadius: BorderRadius.circular(14)),
      child: Icon(icon, color: Colors.white, size: narrow ? 22 : 26),
    );
    final titleBlock = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title,
          style: TextStyle(fontSize: narrow ? 22 : 26, fontWeight: FontWeight.w800, color: kAdminAccent, height: 1.2)),
      if (subtitle != null) ...[
        const SizedBox(height: 3),
        Text(subtitle!, style: const TextStyle(color: kAdminMuted, height: 1.4)),
      ],
    ]);
    if (actions.isEmpty) {
      return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [tile, const SizedBox(width: 14), Expanded(child: titleBlock)]);
    }
    return LayoutBuilder(builder: (context, c) {
      final beside = c.maxWidth >= actionsBesideFrom;
      final actionWrap = Wrap(
        alignment: beside ? WrapAlignment.end : WrapAlignment.start,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        runSpacing: 10,
        children: actions,
      );
      if (beside) {
        return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          tile,
          const SizedBox(width: 14),
          // 제목은 필요한 만큼만(설명이 길면 줄바꿈), 버튼 줄은 남는 자리 — 둘 사이에 최소 28 간격
          ConstrainedBox(constraints: BoxConstraints(maxWidth: subtitle == null ? 360 : 440), child: titleBlock),
          const SizedBox(width: 28),
          Expanded(child: actionWrap),
        ]);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [tile, const SizedBox(width: 14), Expanded(child: titleBlock)]),
        const SizedBox(height: 14),
        actionWrap,
      ]);
    });
  }
}

/// 299차: 제목 줄 오른쪽 도구 버튼 묶음 — 흰 둥근 칸 안에 글자 버튼들을 가는 선으로 나눠 놓음 (테두리 버튼이 줄줄이 붙어 있던 것 정리)
class AdminToolGroup extends StatelessWidget {
  final List<Widget> children; // 보통 AdminToolButton
  const AdminToolGroup({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) items.add(Container(width: 1, height: 22, color: kAdminBorder));
      items.add(children[i]);
    }
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: kAdminBorder),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.center, children: items),
    );
  }
}

/// AdminToolGroup 안의 글자 버튼 (아이콘 + 글자)
class AdminToolButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color color;
  const AdminToolButton({super.key, required this.icon, required this.label, this.onPressed, this.color = kAdminAccent});

  @override
  Widget build(BuildContext context) => TextButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 18),
        label: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
        style: TextButton.styleFrom(
          foregroundColor: color,
          minimumSize: const Size(0, 46),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
        ),
      );
}

/// 제목 줄 오른쪽 큰 버튼 (남색 채움 — 추가·새로고침처럼 대표 동작)
class AdminPrimaryButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color color;
  const AdminPrimaryButton({super.key, required this.icon, required this.label, this.onPressed, this.color = kAdminAccent});

  @override
  Widget build(BuildContext context) => ElevatedButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 20),
        label: Text(label, style: const TextStyle(fontWeight: FontWeight.w800)),
        style: ElevatedButton.styleFrom(
          backgroundColor: color,
          foregroundColor: Colors.white,
          elevation: 0,
          minimumSize: const Size(0, 46),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      );
}

/// 제목 줄 검색칸 (음식 메뉴 관리) — 다른 버튼과 같은 높이 46
class AdminSearchField extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final double width;
  const AdminSearchField({
    super.key,
    required this.controller,
    required this.hint,
    required this.onChanged,
    required this.onClear,
    this.width = 280,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
        width: width,
        height: 46,
        child: TextField(
          controller: controller,
          onChanged: onChanged,
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(color: kAdminMuted, fontSize: 14),
            prefixIcon: const Icon(Icons.search, color: kAdminMuted, size: 20),
            suffixIcon: controller.text.isNotEmpty
                ? IconButton(icon: const Icon(Icons.clear, color: kAdminMuted, size: 18), onPressed: onClear)
                : null,
            filled: true,
            fillColor: Colors.white,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: kAdminBorder)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: kAdminBorder)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: kAdminAccent, width: 1.5)),
          ),
        ),
      );
}

/// 알약 탭 한 칸
class AdminTab {
  final IconData icon;
  final String label;
  final int? count; // 옆에 작은 숫자 (null이면 안 보임)
  final bool alert; // 숫자를 빨간색으로
  const AdminTab(this.icon, this.label, {this.count, this.alert = false});
}

class AdminTabs extends StatelessWidget {
  final List<AdminTab> tabs;
  final int selected;
  final ValueChanged<int> onChanged;
  const AdminTabs({super.key, required this.tabs, required this.selected, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: kAdminBorder),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < tabs.length; i++)
            Padding(
              padding: EdgeInsets.only(left: i == 0 ? 0 : 4),
              child: _tab(tabs[i], i == selected, () => onChanged(i)),
            ),
        ]),
      ),
    );
  }

  Widget _tab(AdminTab t, bool on, VoidCallback onTap) {
    final fg = on ? Colors.white : kAdminAccent;
    return Material(
      color: on ? kAdminAccent : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(t.icon, size: 18, color: on ? Colors.white : kAdminMuted),
            const SizedBox(width: 7),
            Text(t.label, style: TextStyle(color: fg, fontWeight: on ? FontWeight.w700 : FontWeight.w600)),
            if (t.count != null) ...[
              const SizedBox(width: 7),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                decoration: BoxDecoration(
                  color: t.alert ? kAdminDanger : (on ? Colors.white24 : kAdminAccentSoft),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text('${t.count}',
                    style: TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w700, color: t.alert || on ? Colors.white : kAdminAccent)),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

class AdminPanel extends StatelessWidget {
  final Widget child;
  final IconData? icon;
  final String? title;
  final String? subtitle;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final Color? color;
  final Color? borderColor;
  const AdminPanel({
    super.key,
    required this.child,
    this.icon,
    this.title,
    this.subtitle,
    this.trailing,
    this.padding = const EdgeInsets.all(22),
    this.margin = const EdgeInsets.only(bottom: 16),
    this.color,
    this.borderColor,
  });

  /// Card(Material)가 필요한 곳(ListTile 등)에 쓰는 같은 모양
  static const cardShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(16)),
    side: BorderSide(color: kAdminBorder),
  );

  static BoxDecoration decoration({Color? color, Color? border}) => BoxDecoration(
        color: color ?? Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: border ?? kAdminBorder),
        boxShadow: const [BoxShadow(color: Color(0x0D101828), blurRadius: 10, offset: Offset(0, 2))],
      );

  @override
  Widget build(BuildContext context) {
    final head = title == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (icon != null) ...[
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(color: kAdminAccentSoft, borderRadius: BorderRadius.circular(10)),
                  child: Icon(icon, size: 20, color: kAdminAccent),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title!, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: kAdminAccent)),
                  if (subtitle != null) ...[
                    const SizedBox(height: 3),
                    Text(subtitle!, style: const TextStyle(fontSize: 13, color: kAdminMuted, height: 1.45)),
                  ],
                ]),
              ),
              if (trailing != null) ...[const SizedBox(width: 12), trailing!],
            ]),
          );
    return Container(
      width: double.infinity,
      margin: margin,
      padding: padding,
      decoration: decoration(color: color, border: borderColor),
      child: head == null
          ? child
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [head, child]),
    );
  }
}

/// 요약 숫자 한 칸 — Row 안에서 Expanded로 나란히
class AdminStat extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color color;
  final String? note;
  const AdminStat({super.key, required this.icon, required this.label, required this.value, this.color = kAdminAccent, this.note});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: AdminPanel.decoration(),
      child: Row(children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
          child: Icon(icon, size: 21, color: color),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: kAdminMuted)),
            const SizedBox(height: 2),
            Text(value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: color)),
            if (note != null)
              Text(note!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: kAdminMuted)),
          ]),
        ),
      ]),
    );
  }
}

/// 요약 칸 여러 개 — 넓으면 한 줄, 좁으면 두 줄씩
class AdminStatRow extends StatelessWidget {
  final List<Widget> stats;
  const AdminStatRow({super.key, required this.stats});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final perRow = c.maxWidth < 560 ? 2 : stats.length;
      final rows = <Widget>[];
      for (var i = 0; i < stats.length; i += perRow) {
        final end = i + perRow < stats.length ? i + perRow : stats.length;
        final part = stats.sublist(i, end);
        rows.add(Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : 12),
          child: Row(children: [
            for (var j = 0; j < perRow; j++) ...[
              if (j > 0) const SizedBox(width: 12),
              Expanded(child: j < part.length ? part[j] : const SizedBox.shrink()),
            ],
          ]),
        ));
      }
      return Padding(padding: const EdgeInsets.only(bottom: 16), child: Column(children: rows));
    });
  }
}

class AdminBadge extends StatelessWidget {
  final String text;
  final Color color;
  final IconData? icon;
  final bool solid;
  const AdminBadge(this.text, {super.key, this.color = kAdminAccent, this.icon, this.solid = false});

  @override
  Widget build(BuildContext context) {
    final fg = solid ? Colors.white : color;
    return Container(
      padding: EdgeInsets.fromLTRB(icon == null ? 10 : 7, 4, 10, 4),
      decoration: BoxDecoration(
        color: solid ? color : color.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 14, color: fg), const SizedBox(width: 4)],
        Flexible(
          child: Text(text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 12.5)),
        ),
      ]),
    );
  }
}

class AdminEmpty extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;
  const AdminEmpty({super.key, required this.icon, required this.title, this.message, this.action});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 64,
          height: 64,
          decoration: const BoxDecoration(color: kAdminAccentSoft, shape: BoxShape.circle),
          child: Icon(icon, size: 30, color: kAdminAccent),
        ),
        const SizedBox(height: 14),
        Text(title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: kAdminAccent)),
        if (message != null) ...[
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Text(message!, textAlign: TextAlign.center, style: const TextStyle(color: kAdminMuted, height: 1.55)),
          ),
        ],
        if (action != null) ...[const SizedBox(height: 14), action!],
      ]),
    );
  }
}

/// 운영자가 허용 안 했거나 사장님이 안 켠 기능
class AdminFeatureOff extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  const AdminFeatureOff({super.key, required this.icon, required this.title, required this.message});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: AdminPanel(
          padding: const EdgeInsets.all(12),
          child: AdminEmpty(icon: icon, title: title, message: message),
        ),
      ),
    );
  }
}

/// 사이드바 옆 본문 바탕 (회색 + 바깥 여백) — 세 화면 같은 여백
EdgeInsets adminPagePadding(BuildContext context, {bool bottom = true}) {
  final narrow = MediaQuery.sizeOf(context).width < 700;
  final p = narrow ? 16.0 : 32.0;
  return EdgeInsets.fromLTRB(p, narrow ? 16 : 28, p, bottom ? p : 0);
}

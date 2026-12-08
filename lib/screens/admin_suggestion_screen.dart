import 'package:flutter/material.dart';

import 'package:boardpad/services/suggestion_service.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/admin_sidebar.dart';

/// 221차: 관리자 웹 '건의함' — 고도리 운영자에게 원하는 기능·불편한 점을 보내고, 운영자 답장을 봄
/// 보낸 건의는 운영자 페이지 '건의함'에 모든 매장 것이 모임 (서버 functions/src/suggestions.js)
/// 246차: 화면 모양 개편 — 공통 머리·요약 4칸(admin_page.dart), 종류를 아이콘 카드로 고르기, 넓은 화면(본문 1100 이상)은
///   왼쪽 '건의 보내기' / 오른쪽 '보낸 건의'(전체·답장 옴·처리 중 거르기, 6건씩 페이지) 두 칸 — 최대 폭 820 없앰
class AdminSuggestionScreen extends StatefulWidget {
  const AdminSuggestionScreen({super.key});

  @override
  State<AdminSuggestionScreen> createState() => _AdminSuggestionScreenState();
}

class _AdminSuggestionScreenState extends State<AdminSuggestionScreen> {
  final _text = TextEditingController();
  String _category = 'feature';
  bool _sending = false;
  late Future<List<Suggestion>> _list = SuggestionService.mine(); // 화면을 열 때 한 번 (+ 보낸 뒤·[새로 보기])
  String _filter = 'all'; // all | reply | open
  int _page = 0;
  static const _perPage = 6;

  static const _kinds = <String, (IconData, String, Color)>{
    'feature': (Icons.lightbulb_outline_rounded, '있었으면 하는 기능', kAdminInfo),
    'bug': (Icons.report_problem_outlined, '안 되거나 불편한 점', kAdminDanger),
    'etc': (Icons.chat_bubble_outline_rounded, '그 밖의 이야기', kAdminMuted),
  };

  static const _hints = {
    'feature': '예: 게임 목록에서 플레이 시간 순으로 정렬하고 싶어요.',
    'bug': '예: 홈 화면 꾸미기에서 사진을 바꾸면 패드에 바로 안 보여요. (어느 화면에서, 무엇을 했을 때인지 적어 주면 빨리 고칠 수 있어요)',
    'etc': '예: 다른 매장은 이 기능을 어떻게 쓰는지 궁금해요.',
  };

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await SuggestionService.send(_category, text);
      if (!mounted) return;
      _text.clear();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('건의를 보냈어요. 운영자가 확인하면 답장이 보여요.')));
      setState(() {
        _list = SuggestionService.mine();
        _filter = 'all';
        _page = 0;
      });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('보내지 못했어요: $e')));
    }
    if (mounted) setState(() => _sending = false);
  }

  static String _date(DateTime? t) => t == null
      ? ''
      : '${t.month}/${t.day} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  static (Color, IconData) _statusLook(String status) => switch (status) {
        'done' => (kAdminOk, Icons.check_circle_rounded),
        'seen' => (kAdminInfo, Icons.visibility_outlined),
        _ => (kAdminMuted, Icons.schedule_send_outlined),
      };

  // ───────────── 보내기 ─────────────

  Widget _kindCard(String key, String name) {
    final (icon, desc, color) = _kinds[key] ?? (Icons.chat_bubble_outline_rounded, '', kAdminMuted);
    final on = _category == key;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: _sending ? null : () => setState(() => _category = key),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: 66, // 293차: 세 칸 높이를 똑같이
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: on ? color.withValues(alpha: 0.08) : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: on ? color : kAdminBorder, width: 1.5), // 293차: 고른 칸만 커 보이지 않게 두께 같게
        ),
        child: Row(children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, size: 20, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            // 298차: 글자 묶음이 칸 높이(66)를 다 차지하며 위에 붙어 아이콘과 어긋났음 → 세로 가운데
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w800, color: on ? color : kAdminAccent)),
              const SizedBox(height: 2),
              Text(desc, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: kAdminMuted)),
            ]),
          ),
          if (on) Icon(Icons.check_circle_rounded, size: 20, color: color),
        ]),
      ),
    );
  }

  /// [kindsInRow] 종류 세 칸을 한 줄로 (293차: LayoutBuilder 대신 화면 폭으로 정함 — 넓은 화면은 IntrinsicHeight로 두 카드 높이를 맞춰서)
  Widget _composeCard({required bool kindsInRow}) {
    final kinds = Suggestion.categoryNames.entries.toList();
    return AdminPanel(
      icon: Icons.edit_note_rounded,
      title: '건의 보내기',
      subtitle: '고도리 운영자에게 바로 가요. 답장은 오른쪽(좁은 화면은 아래) \'보낸 건의\'에 보여요.',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Builder(builder: (context) {
          final cards = [for (final e in kinds) _kindCard(e.key, e.value)];
          if (!kindsInRow) {
            return Column(children: [
              for (final w in cards) Padding(padding: const EdgeInsets.only(bottom: 8), child: w),
            ]);
          }
          return Row(children: [
            for (var i = 0; i < cards.length; i++) ...[
              if (i > 0) const SizedBox(width: 10),
              Expanded(child: cards[i]),
            ],
          ]);
        }),
        const SizedBox(height: 16),
        TextField(
          controller: _text,
          enabled: !_sending,
          minLines: 6,
          maxLines: 12,
          maxLength: SuggestionService.maxText,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: _hints[_category] ?? _hints['feature'],
            hintMaxLines: 3,
            filled: true,
            fillColor: const Color(0xFFF8F9FB),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: kAdminBorder)),
            enabledBorder:
                OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: kAdminBorder)),
            focusedBorder:
                OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: kAdminAccent, width: 1.5)),
          ),
        ),
        const SizedBox(height: 6),
        Row(children: [
          const Icon(Icons.tips_and_updates_outlined, size: 16, color: kAdminMuted),
          const SizedBox(width: 6),
          const Expanded(
            child: Text('한 건에 하나씩 적어 주면 처리 상황을 따로 알려 드릴 수 있어요.',
                style: TextStyle(fontSize: 12.5, color: kAdminMuted)),
          ),
          FilledButton.icon(
            onPressed: _sending || _text.text.trim().isEmpty ? null : _send,
            style: FilledButton.styleFrom(backgroundColor: kAdminAccent, minimumSize: const Size(140, 48)),
            icon: _sending
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.send_rounded),
            label: const Text('보내기', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ]),
      ]),
    );
  }

  // ───────────── 보낸 건의 ─────────────

  /// 293차: 읽는 중에도 자리를 잡아 둠(나중에 나타나며 화면이 밀리지 않게) — [loading]이면 '…'
  Widget _stats(List<Suggestion> items, {bool loading = false}) {
    final reply = items.where((s) => s.reply.isNotEmpty).length;
    final done = items.where((s) => s.status == 'done').length;
    final open = items.where((s) => s.status != 'done').length;
    String n(int v) => loading ? '…' : '$v건';
    return AdminStatRow(stats: [
      AdminStat(icon: Icons.outbox_rounded, label: '보낸 건의', value: n(items.length)),
      AdminStat(icon: Icons.mark_chat_read_outlined, label: '답장 옴', value: n(reply), color: kAdminInfo),
      AdminStat(icon: Icons.hourglass_top_rounded, label: '처리 중', value: n(open), color: kAdminWarn),
      AdminStat(icon: Icons.check_circle_rounded, label: '반영·완료', value: n(done), color: kAdminOk),
    ]);
  }

  Widget _item(Suggestion s) {
    final (icon, _, kindColor) = _kinds[s.category] ?? (Icons.chat_bubble_outline_rounded, '', kAdminMuted);
    final (stColor, stIcon) = _statusLook(s.status);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: kAdminBorder),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(color: kindColor.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
            child: Icon(icon, size: 17, color: kindColor),
          ),
          const SizedBox(width: 10),
          Text(s.categoryName, style: TextStyle(fontWeight: FontWeight.w800, color: kindColor)),
          const SizedBox(width: 8),
          Text(_date(s.createdAt), style: const TextStyle(fontSize: 12, color: kAdminMuted)),
          const Spacer(),
          AdminBadge(s.statusName, color: stColor, icon: stIcon),
        ]),
        const SizedBox(height: 10),
        SelectableText(s.text, style: const TextStyle(height: 1.55, fontSize: 14.5)),
        if (s.reply.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              color: const Color(0xFFF2F6FD),
              borderRadius: BorderRadius.circular(10),
              border: const Border(left: BorderSide(color: kAdminInfo, width: 3)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const Icon(Icons.support_agent_rounded, size: 16, color: kAdminInfo),
                const SizedBox(width: 6),
                const Text('운영자 답장', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: kAdminInfo)),
                const SizedBox(width: 6),
                Text(_date(s.repliedAt), style: const TextStyle(fontSize: 12, color: kAdminMuted)),
              ]),
              const SizedBox(height: 6),
              SelectableText(s.reply, style: const TextStyle(height: 1.55)),
            ]),
          ),
        ],
      ]),
    );
  }

  Widget _listCard(List<Suggestion> items) {
    final shown = switch (_filter) {
      'reply' => items.where((s) => s.reply.isNotEmpty).toList(),
      'open' => items.where((s) => s.status != 'done').toList(),
      _ => items,
    };
    final pages = shown.isEmpty ? 1 : (shown.length + _perPage - 1) ~/ _perPage;
    final page = _page.clamp(0, pages - 1);
    final part = shown.skip(page * _perPage).take(_perPage).toList();
    Widget chip(String key, String label, int n) => ChoiceChip(
          label: Text('$label $n'),
          selected: _filter == key,
          selectedColor: kAdminAccentSoft,
          onSelected: (_) => setState(() {
            _filter = key;
            _page = 0;
          }),
        );
    return AdminPanel(
      icon: Icons.forum_outlined,
      title: '보낸 건의',
      subtitle: '운영자가 확인하면 상태가 바뀌고 답장이 붙어요.',
      trailing: TextButton.icon(
        onPressed: () => setState(() => _list = SuggestionService.mine()),
        icon: const Icon(Icons.refresh_rounded, size: 18),
        label: const Text('새로 보기'),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          chip('all', '전체', items.length),
          chip('reply', '답장 옴', items.where((s) => s.reply.isNotEmpty).length),
          chip('open', '처리 중', items.where((s) => s.status != 'done').length),
        ]),
        const SizedBox(height: 14),
        if (items.isEmpty)
          const AdminEmpty(
            icon: Icons.forum_outlined,
            title: '아직 보낸 건의가 없어요',
            message: '바라는 기능이나 불편한 점이 있으면 편하게 보내 주세요.',
          )
        else if (shown.isEmpty)
          const AdminEmpty(icon: Icons.filter_alt_off_outlined, title: '여기에 해당하는 건의가 없어요')
        else ...[
          for (final s in part) _item(s),
          if (pages > 1)
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton(
                tooltip: '앞 페이지',
                onPressed: page > 0 ? () => setState(() => _page = page - 1) : null,
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Text('${page + 1} / $pages', style: const TextStyle(fontWeight: FontWeight.w700, color: kAdminAccent)),
              IconButton(
                tooltip: '다음 페이지',
                onPressed: page < pages - 1 ? () => setState(() => _page = page + 1) : null,
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ]),
        ],
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kAdminPageBg,
      body: Row(
        children: [
          AdminSidebar(currentScreen: 'suggest', onNavigate: (s) => AdminSidebar.go(context, s)),
          Expanded(
            child: SingleChildScrollView(
              padding: adminPagePadding(context),
              child: FutureBuilder<List<Suggestion>>(
                future: _list,
                builder: (context, snap) {
                  final loading = snap.connectionState != ConnectionState.done;
                  final items = snap.data ?? const <Suggestion>[];
                  final Widget list = loading
                      ? const AdminPanel(
                          icon: Icons.forum_outlined,
                          title: '보낸 건의',
                          child: Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
                        )
                      : snap.hasError
                          ? AdminPanel(
                              icon: Icons.forum_outlined,
                              title: '보낸 건의',
                              child: Text('목록을 읽지 못했어요: ${snap.error}', style: const TextStyle(color: kAdminDanger)),
                            )
                          : _listCard(items);
                  return LayoutBuilder(builder: (context, box) {
                    final wide = box.maxWidth >= 1100;
                    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      const AdminPageHeader(
                        icon: Icons.forum_rounded,
                        title: '건의함',
                        subtitle: '고도리에 바라는 기능이나 불편한 점을 운영자에게 보내 주세요. 답장은 이 화면에 보여요.',
                      ),
                      const SizedBox(height: 22),
                      if (!snap.hasError) _stats(items, loading: loading),
                      // 293차: 넓은 화면은 두 카드 높이를 같게(IntrinsicHeight + stretch — 안에 LayoutBuilder 없음)
                      if (wide)
                        IntrinsicHeight(
                          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            Expanded(
                              flex: 5,
                              child: _composeCard(kindsInRow: (box.maxWidth - 16) * 5 / 11 - 46 >= 560),
                            ),
                            const SizedBox(width: 16),
                            Expanded(flex: 6, child: list),
                          ]),
                        )
                      else ...[
                        _composeCard(kindsInRow: box.maxWidth - 46 >= 560),
                        list,
                      ],
                    ]);
                  });
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

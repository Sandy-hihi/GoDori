import 'package:flutter/material.dart';

import 'package:boardpad/services/suggestion_service.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_sidebar.dart';

/// 221차: 관리자 웹 '건의함' — 고도리 운영자에게 원하는 기능·불편한 점을 보내고, 운영자 답장을 봄
/// 보낸 건의는 운영자 페이지 '건의함'에 모든 매장 것이 모임 (서버 functions/src/suggestions.js)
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
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('건의를 보냈어요. 운영자가 확인하면 아래에 답장이 보여요.')));
      setState(() => _list = SuggestionService.mine());
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('보내지 못했어요: $e')));
    }
    if (mounted) setState(() => _sending = false);
  }

  static String _date(DateTime? t) => t == null
      ? ''
      : '${t.month}/${t.day} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Widget _statusChip(Suggestion s) {
    final (bg, fg) = switch (s.status) {
      'done' => (const Color(0xFFE6F4EC), const Color(0xFF2E7D4F)),
      'seen' => (const Color(0xFFE3EDFA), const Color(0xFF2459A8)),
      _ => (const Color(0xFFF1F1F1), Colors.black54),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      child: Text(s.statusName, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fg)),
    );
  }

  Widget _item(Suggestion s) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Text(s.categoryName, style: const TextStyle(fontWeight: FontWeight.bold, color: kAdminAccent)),
              const SizedBox(width: 8),
              Text(_date(s.createdAt), style: const TextStyle(fontSize: 12, color: Colors.black45)),
              const Spacer(),
              _statusChip(s),
            ]),
            const SizedBox(height: 8),
            SelectableText(s.text, style: const TextStyle(height: 1.5)),
            if (s.reply.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: const Color(0xFFF4F6F8), borderRadius: BorderRadius.circular(10)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('운영자 답장 ${_date(s.repliedAt)}',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.black54)),
                    const SizedBox(height: 4),
                    SelectableText(s.reply, style: const TextStyle(height: 1.5)),
                  ],
                ),
              ),
            ],
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 700;
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F8),
      body: Row(
        children: [
          AdminSidebar(currentScreen: 'suggest', onNavigate: (s) => AdminSidebar.go(context, s)),
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(narrow ? 16 : 32),
              child: Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 820),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('건의함', style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 4),
                      const Text('고도리에 바라는 기능이나 불편한 점을 운영자에게 보내 주세요. 답장은 이 화면에 보여요.',
                          style: TextStyle(color: Colors.black54)),
                      const SizedBox(height: 20),
                      Container(
                        padding: const EdgeInsets.all(24),
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              children: [
                                for (final e in Suggestion.categoryNames.entries)
                                  ChoiceChip(
                                    label: Text(e.value),
                                    selected: _category == e.key,
                                    selectedColor: kAdminAccentSoft,
                                    onSelected: _sending ? null : (_) => setState(() => _category = e.key),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            TextField(
                              controller: _text,
                              enabled: !_sending,
                              minLines: 4,
                              maxLines: 10,
                              maxLength: SuggestionService.maxText,
                              onChanged: (_) => setState(() {}),
                              decoration: const InputDecoration(
                                hintText: '예: 게임 목록에서 플레이 시간 순으로 정렬하고 싶어요.',
                                border: OutlineInputBorder(),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Align(
                              alignment: Alignment.centerRight,
                              child: FilledButton.icon(
                                onPressed: _sending || _text.text.trim().isEmpty ? null : _send,
                                style: FilledButton.styleFrom(backgroundColor: kAdminAccent, minimumSize: const Size(140, 48)),
                                icon: _sending
                                    ? const SizedBox(
                                        width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                    : const Icon(Icons.send),
                                label: const Text('보내기', style: TextStyle(fontWeight: FontWeight.bold)),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 28),
                      Row(children: [
                        const Text('보낸 건의', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                        const SizedBox(width: 8),
                        TextButton.icon(
                          onPressed: () => setState(() => _list = SuggestionService.mine()),
                          icon: const Icon(Icons.refresh, size: 18),
                          label: const Text('새로 보기'),
                        ),
                      ]),
                      const SizedBox(height: 8),
                      FutureBuilder<List<Suggestion>>(
                        future: _list,
                        builder: (context, snap) {
                          if (snap.connectionState != ConnectionState.done) {
                            return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
                          }
                          if (snap.hasError) {
                            return Text('목록을 읽지 못했어요: ${snap.error}', style: const TextStyle(color: Colors.redAccent));
                          }
                          final items = snap.data ?? const [];
                          if (items.isEmpty) {
                            return const Padding(
                              padding: EdgeInsets.symmetric(vertical: 24),
                              child: Text('아직 보낸 건의가 없어요.', style: TextStyle(color: Colors.black45)),
                            );
                          }
                          return Column(children: [for (final s in items) _item(s)]);
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

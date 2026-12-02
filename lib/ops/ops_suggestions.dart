import 'package:flutter/material.dart';

import 'package:boardpad/services/suggestion_service.dart' show Suggestion;

import 'ops_service.dart';

/// 221차: 운영자 페이지 '건의함' — 모든 매장 관리자가 보낸 건의 (최근 200개), 상태 바꾸기·답장
class OpsSuggestionsTab extends StatefulWidget {
  const OpsSuggestionsTab({super.key});

  @override
  State<OpsSuggestionsTab> createState() => _OpsSuggestionsTabState();
}

class _OpsSuggestionsTabState extends State<OpsSuggestionsTab> {
  bool _openOnly = true;
  late Future<List<Suggestion>> _future = _load();
  final Set<String> _busy = {};

  Future<List<Suggestion>> _load() => OpsService.suggestions(openOnly: _openOnly);

  void _reload() => setState(() => _future = _load());

  static String _date(DateTime? t) => t == null
      ? ''
      : '${t.year}.${t.month}.${t.day} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _update(Suggestion s, {String? status, String? reply}) async {
    final key = '${s.storeId}/${s.id}';
    setState(() => _busy.add(key));
    try {
      await OpsService.replySuggestion(s.storeId, s.id, status: status, reply: reply);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('저장했어요.')));
      _reload();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('저장하지 못했어요: $e')));
    }
    if (mounted) setState(() => _busy.remove(key));
  }

  Future<void> _replyDialog(Suggestion s) async {
    final c = TextEditingController(text: s.reply);
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${s.storeName.isEmpty ? s.storeId : s.storeName} 건의에 답장'),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.text, style: const TextStyle(color: Colors.black54, height: 1.5)),
              const SizedBox(height: 12),
              TextField(
                controller: c,
                autofocus: true,
                minLines: 3,
                maxLines: 8,
                maxLength: 1000,
                decoration: const InputDecoration(border: OutlineInputBorder(), hintText: '매장 관리자 웹 건의함에 보여요'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('답장 저장')),
        ],
      ),
    );
    c.dispose();
    if (text != null) await _update(s, reply: text);
  }

  Widget _card(Suggestion s) {
    final busy = _busy.contains('${s.storeId}/${s.id}');
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(s.storeName.isEmpty ? s.storeId : '${s.storeName} (${s.storeId})',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                Text(s.categoryName, style: const TextStyle(color: Colors.deepOrange)),
                Text(_date(s.createdAt), style: const TextStyle(fontSize: 12, color: Colors.black45)),
              ],
            ),
            const SizedBox(height: 8),
            SelectableText(s.text, style: const TextStyle(height: 1.5)),
            if (s.reply.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('답장 (${_date(s.repliedAt)}): ${s.reply}', style: const TextStyle(color: Colors.black54, height: 1.5)),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                SegmentedButton<String>(
                  segments: [
                    for (final e in Suggestion.statusNames.entries) ButtonSegment(value: e.key, label: Text(e.value)),
                  ],
                  selected: {s.status},
                  showSelectedIcon: false,
                  onSelectionChanged: busy ? null : (v) => _update(s, status: v.first),
                ),
                const SizedBox(width: 12),
                TextButton.icon(
                  onPressed: busy ? null : () => _replyDialog(s),
                  icon: const Icon(Icons.reply, size: 18),
                  label: Text(s.reply.isEmpty ? '답장' : '답장 고치기'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
          child: Row(
            children: [
              FilterChip(
                label: const Text('끝나지 않은 것만'),
                selected: _openOnly,
                onSelected: (v) {
                  _openOnly = v;
                  _reload();
                },
              ),
              const SizedBox(width: 8),
              TextButton.icon(onPressed: _reload, icon: const Icon(Icons.refresh), label: const Text('새로 보기')),
            ],
          ),
        ),
        Expanded(
          child: FutureBuilder<List<Suggestion>>(
            future: _future,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
              if (snap.hasError) return Center(child: Text('${snap.error}', style: const TextStyle(color: Colors.redAccent)));
              final items = snap.data ?? const [];
              if (items.isEmpty) return const Center(child: Text('건의가 없어요.', style: TextStyle(color: Colors.black45)));
              return ListView(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                children: [for (final s in items) _card(s)],
              );
            },
          ),
        ),
      ],
    );
  }
}

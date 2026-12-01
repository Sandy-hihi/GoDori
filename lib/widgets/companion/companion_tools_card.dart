import 'package:boardpad/models/companion/companion_registry.dart';
import 'package:boardpad/services/companion_settings.dart';
import 'package:flutter/material.dart';

/// 189차: 관리자 웹 '매장 설정' → 게임 진행 도구 카드
/// 도구마다 자동(매장 게임 목록에 있으면 보임) / 항상 보이기 / 숨기기 — 바꾸면 바로 저장, 손님 패드는 바로 반영
class CompanionToolsCard extends StatefulWidget {
  const CompanionToolsCard({super.key});

  /// 218차: 매장 설정 오른쪽 '지금 설정' 요약용 ('7개 중 2개 보임') — 이 카드가 읽은 값을 같이 씀(따로 안 읽음)
  static final ValueNotifier<String?> summary = ValueNotifier(null);

  @override
  State<CompanionToolsCard> createState() => _CompanionToolsCardState();
}

class _CompanionToolsCardState extends State<CompanionToolsCard> {
  void _publish() {
    final present = _present ?? const <int>{};
    final shown = companionTools.where((t) => companionVisible(t, _modes[t.id] ?? 'auto', present)).length;
    CompanionToolsCard.summary.value = '${companionTools.length}개 중 $shown개 보임';
  }

  Set<int>? _present;
  final Map<String, String> _modes = {};
  bool _loading = true;
  bool _saving = false;
  String? _error;

  static const _labels = {'auto': '자동', 'on': '항상 보이기', 'off': '숨기기'};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      await CompanionSettings.ensure();
      for (final t in companionTools) {
        _modes[t.id] = CompanionSettings.modeOf(t.id);
      }
      final present = await CompanionSettings.adminPresentGeekIds();
      if (!mounted) return;
      setState(() {
        _present = present;
        _loading = false;
      });
      _publish();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
      _publish();
    }
  }

  Future<void> _set(String id, String mode) async {
    if (_saving) return;
    final before = Map<String, String>.from(_modes);
    setState(() {
      _modes[id] = mode;
      _saving = true;
    });
    _publish();
    try {
      await CompanionSettings.save(Map.of(_modes));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('게임 진행 도구 설정을 저장했어요. 손님 패드에 바로 반영돼요.')));
    } catch (e) {
      if (!mounted) return;
      setState(() => _modes
        ..clear()
        ..addAll(before));
      _publish();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('저장하지 못했어요: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxWidth: 960),
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('게임 진행 도구', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        const Text(
          '손님 패드 게임도구 → \'게임 진행\' 탭에 보일 도구예요. 자동이면 매장 게임 목록에 그 게임(BGG 번호)이 있을 때만 보여요.',
          style: TextStyle(color: Colors.black54),
        ),
        const SizedBox(height: 18),
        if (_loading)
          const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator()))
        else ...[
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text('매장 게임 목록을 확인하지 못했어요 (설정은 바꿀 수 있어요): $_error',
                  style: const TextStyle(color: Colors.redAccent)),
            ),
          for (final t in companionTools) _row(t),
        ],
      ]),
    );
  }

  Widget _row(CompanionTool t) {
    final has = _present == null ? null : t.geekIds.any(_present!.contains);
    final mode = _modes[t.id] ?? 'auto';
    final shown = has == null ? null : companionVisible(t, mode, _present!);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFF7F8FA),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE6E8EC)),
      ),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${t.name.ko}  ·  ${t.players.ko}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Wrap(spacing: 8, children: [
              if (has != null)
                _tag(has ? '매장 게임 목록에 있음' : '매장 게임 목록에 없음', has ? const Color(0xFF2E7D4F) : Colors.black45),
              if (shown != null) _tag(shown ? '손님 패드에 보임' : '손님 패드에 안 보임', shown ? const Color(0xFF2459A8) : Colors.black45),
            ]),
          ]),
        ),
        SegmentedButton<String>(
          segments: [
            for (final m in companionModes) ButtonSegment(value: m, label: Text(_labels[m]!)),
          ],
          selected: {mode},
          showSelectedIcon: false,
          onSelectionChanged: _saving ? null : (v) => _set(t.id, v.first),
        ),
      ]),
    );
  }

  Widget _tag(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color)),
      );
}

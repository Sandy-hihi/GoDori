import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_page.dart';

/// 300차: 보드게임 관리 > 더보기 > '매장 추천 순서' 창 안 내용.
/// 화살표 대신 ⋮⋮ 손잡이를 잡고 끌어서 순서를 바꿈. 놓는 순간 바로 새 순서로 보이고(서버 응답을 기다리지 않음),
/// 저장은 순서가 바뀐 게임만(onReorder) — 평소 읽기·쓰기는 없음.
class PicksOrderPanel extends StatefulWidget {
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> picks;
  final Future<void> Function(List<QueryDocumentSnapshot<Map<String, dynamic>>> ordered) onReorder;
  const PicksOrderPanel({super.key, required this.picks, required this.onReorder});

  @override
  State<PicksOrderPanel> createState() => _PicksOrderPanelState();
}

class _PicksOrderPanelState extends State<PicksOrderPanel> {
  late List<QueryDocumentSnapshot<Map<String, dynamic>>> _list;
  String? _error;

  @override
  void initState() {
    super.initState();
    _list = List.of(widget.picks);
  }

  @override
  void didUpdateWidget(covariant PicksOrderPanel old) {
    super.didUpdateWidget(old);
    // 서버에서 새 순서가 오면 그걸 따름 (끌고 있는 동안 바뀌어도 목록 자체는 같은 게임들)
    _list = List.of(widget.picks);
  }

  Future<void> _onReorder(int oldIndex, int newIndex) async {
    if (newIndex > oldIndex) newIndex -= 1;
    if (newIndex == oldIndex) return;
    setState(() {
      final item = _list.removeAt(oldIndex);
      _list.insert(newIndex, item);
      _error = null;
    });
    try {
      await widget.onReorder(List.of(_list));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _list = List.of(widget.picks); // 저장 실패 — 원래 순서로
        _error = '순서를 저장하지 못했어요. 다시 시도해 주세요. ($e)';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final empty = _list.isEmpty;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: kAdminBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(color: const Color(0xFFFFF4D6), borderRadius: BorderRadius.circular(10)),
                child: const Icon(Icons.star_rounded, color: Color(0xFFE0A100), size: 22),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text('매장 추천 순서', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              ),
              if (!empty)
                Text('${_list.length}개', style: const TextStyle(color: kAdminMuted, fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            empty
                ? '게임 목록에서 ★ 버튼을 누르면 매장 추천에 올라가요. (손님 앱 "추천" 탭)'
                : '왼쪽 ⋮⋮ 손잡이를 잡고 끌어서 순서를 바꿔 주세요. 위에 있을수록 먼저 보여요.',
            style: const TextStyle(color: kAdminMuted, fontSize: 13, height: 1.4),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, style: const TextStyle(color: kAdminDanger, fontSize: 12)),
            ),
          const SizedBox(height: 14),
          if (!empty)
            ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: _list.length,
              onReorder: _onReorder,
              proxyDecorator: (child, index, animation) => AnimatedBuilder(
                animation: animation,
                builder: (context, c) => Material(
                  color: Colors.transparent,
                  elevation: 6 * Curves.easeOut.transform(animation.value),
                  shadowColor: Colors.black38,
                  borderRadius: BorderRadius.circular(12),
                  child: c,
                ),
                child: child,
              ),
              itemBuilder: (context, i) {
                final d = _list[i];
                final data = d.data();
                final note = (data['pickNote'] ?? '').toString();
                return Padding(
                  key: ValueKey(d.id),
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8F9FB),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: kAdminBorder),
                    ),
                    child: Row(
                      children: [
                        ReorderableDragStartListener(
                          index: i,
                          child: const MouseRegion(
                            cursor: SystemMouseCursors.grab,
                            child: Padding(
                              padding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                              child: Icon(Icons.drag_indicator_rounded, color: kAdminMuted),
                            ),
                          ),
                        ),
                        Container(
                          width: 28,
                          height: 28,
                          alignment: Alignment.center,
                          decoration: const BoxDecoration(color: kAdminAccent, shape: BoxShape.circle),
                          child: Text('${i + 1}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text((data['title'] ?? '').toString(),
                                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                              if (note.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(note, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: kAdminMuted, height: 1.35)),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

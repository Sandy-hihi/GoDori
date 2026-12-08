import 'package:flutter/material.dart';
import 'package:boardpad/services/stock_live_service.dart';
import 'package:boardpad/services/stock_service.dart' show stockNum;

/// 292차: 패드 주문 자동 차감 기록의 [이 주문 되돌리기] — 사장님 재고 앱 입출고 기록 · 관리자 웹 '메뉴 연결' 탭이 같이 씀
///   잘못 들어온 주문(취소·장난 주문 등)이 뺀 재고를 다시 더함. 서버가 한 번만 허용(functions/src/stock-live.js undo-order)
class StockOrderUndoButton extends StatefulWidget {
  final StockLog log;
  const StockOrderUndoButton({super.key, required this.log});

  @override
  State<StockOrderUndoButton> createState() => _StockOrderUndoButtonState();
}

class _StockOrderUndoButtonState extends State<StockOrderUndoButton> {
  bool _busy = false;

  Future<void> _undo() async {
    final l = widget.log;
    final what = [
      for (final c in l.changes.take(6)) '${c.name} ${stockNum((c.before ?? 0) - c.after)}${c.unit}',
    ].join(', ');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('이 주문을 되돌릴까요?'),
        content: Text('${l.note}\n\n뺀 재고를 다시 더해요: $what\n(한 번만 되돌릴 수 있어요)'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('되돌리기')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await StockLiveService.undoOrder(l.id);
      messenger.showSnackBar(const SnackBar(content: Text('되돌렸어요. 뺀 재고를 다시 더했어요.')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('되돌리지 못했어요: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.log;
    if (l.undoneAt != null) {
      return const Text('되돌림', style: TextStyle(fontSize: 12.5, color: Colors.black45, fontWeight: FontWeight.w600));
    }
    if (!l.canUndoOrder) return const SizedBox.shrink();
    return TextButton.icon(
      onPressed: _busy ? null : _undo,
      icon: _busy
          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.undo, size: 16),
      label: const Text('이 주문 되돌리기'),
      style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
    );
  }
}

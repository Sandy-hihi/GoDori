import 'package:boardpad/services/sales_view_setting.dart';
import 'package:flutter/material.dart';

/// 359차: 매장 설정 '주문 기록에 매출 합계 보기' 카드 (기본 꺼짐)
///   켜면 관리자 웹 '주문 기록' 위에 금액 합계(패드 주문 합계 · 포스 합계)가 보임. 끄면 건수만.
class SalesViewCard extends StatefulWidget {
  const SalesViewCard({super.key});

  @override
  State<SalesViewCard> createState() => _SalesViewCardState();
}

class _SalesViewCardState extends State<SalesViewCard> {
  bool? _on = SalesViewSetting.peek();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (!SalesViewSetting.fetched) {
      SalesViewSetting.fetch().then((v) {
        if (mounted) setState(() => _on = v);
      });
    }
  }

  Future<void> _set(bool v) async {
    setState(() => _saving = true);
    try {
      await SalesViewSetting.save(v);
      if (!mounted) return;
      setState(() => _on = v);
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(v ? '주문 기록에 매출 합계를 보여 줘요.' : '주문 기록에 매출 합계를 안 보여 줘요. (건수만)')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('저장하지 못했어요: $e')));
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('주문 기록 매출 합계', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('주문 기록에 매출 합계 보기', style: TextStyle(fontWeight: FontWeight.bold)),
            subtitle: const Text(
              '켜면 관리자 웹 \'주문 기록\' 위에 그날 금액 합계(패드 주문 합계, 토스 연동 매장은 포스 합계)가 보여요. '
              '끄면 건수만 보여요. 주문 한 건씩의 금액은 그대로 보여요.',
              style: TextStyle(fontSize: 13, height: 1.4),
            ),
            value: _on ?? false,
            onChanged: _on == null || _saving ? null : _set,
          ),
        ],
      ),
    );
  }
}

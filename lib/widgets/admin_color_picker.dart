import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_page.dart';

/// 299차: 관리자 웹 색 고르기 창 — 색 견본 판(70색 + 무채색) · 색상/채도/밝기 막대 · 16진수(#RRGGBB) 직접 입력
/// 난이도 설정에서 단계 색을 고를 때 씀. 고른 색(불투명) 또는 취소하면 null.
Future<Color?> showAdminColorPicker(
  BuildContext context, {
  required Color initial,
  String title = '색 고르기',
  String sampleText = '미리보기',
}) {
  return showDialog<Color>(
    context: context,
    builder: (_) => _ColorPickerDialog(initial: initial, title: title, sampleText: sampleText),
  );
}

/// 색 견본 — 색상 14가지 × 진하기 5단계 + 무채색 12칸
final List<Color> kAdminSwatches = _buildSwatches();

List<Color> _buildSwatches() {
  const hues = <double>[0, 12, 28, 42, 54, 80, 125, 160, 185, 205, 225, 262, 292, 330];
  // (채도, 밝기) — 연한 색 → 진한 색
  const tones = <List<double>>[
    [0.88, 0.76],
    [0.82, 0.62],
    [0.78, 0.50],
    [0.82, 0.38],
    [0.86, 0.26],
  ];
  final out = <Color>[];
  for (final t in tones) {
    for (final h in hues) {
      out.add(HSLColor.fromAHSL(1, h, t[0], t[1]).toColor());
    }
  }
  // 무채색 (밝은 회색 → 검정)
  for (var i = 0; i < 12; i++) {
    final v = (235 - i * 20).clamp(18, 235).toInt();
    out.add(Color.fromARGB(255, v, v, v));
  }
  return out;
}

String _hexOf(Color c) => (c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

class _ColorPickerDialog extends StatefulWidget {
  final Color initial;
  final String title;
  final String sampleText;
  const _ColorPickerDialog({required this.initial, required this.title, required this.sampleText});

  @override
  State<_ColorPickerDialog> createState() => _ColorPickerDialogState();
}

class _ColorPickerDialogState extends State<_ColorPickerDialog> {
  late HSVColor _hsv = HSVColor.fromColor(widget.initial);
  late final TextEditingController _hex = TextEditingController(text: _hexOf(widget.initial));
  bool _hexBad = false;

  Color get _color => _hsv.toColor();

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  void _setColor(Color c) {
    setState(() {
      _hsv = HSVColor.fromColor(c);
      _hexBad = false;
      _hex.text = _hexOf(c);
    });
  }

  void _setHsv(HSVColor v) {
    setState(() {
      _hsv = v;
      _hexBad = false;
      _hex.text = _hexOf(v.toColor());
    });
  }

  void _onHex(String raw) {
    final t = raw.replaceAll('#', '').trim();
    final v = t.length == 6 ? int.tryParse(t, radix: 16) : null;
    if (v == null) {
      setState(() => _hexBad = t.isNotEmpty);
      return;
    }
    setState(() {
      _hexBad = false;
      _hsv = HSVColor.fromColor(Color(0xFF000000 | v));
    });
  }

  Widget _slider(String label, double value, double max, ValueChanged<double> onChanged) {
    return Row(children: [
      SizedBox(width: 44, child: Text(label, style: const TextStyle(fontSize: 13, color: kAdminMuted))),
      Expanded(
        child: SliderTheme(
          data: SliderTheme.of(context).copyWith(activeTrackColor: _color, thumbColor: _color, inactiveTrackColor: kAdminBorder),
          child: Slider(value: value.clamp(0, max).toDouble(), min: 0, max: max, onChanged: onChanged),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final cur = _color.toARGB32();
    final onColor = _color.computeLuminance() > 0.6 ? Colors.black87 : Colors.white;
    return AlertDialog(
      title: Text(widget.title, style: const TextStyle(fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            // 미리보기
            Row(children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                decoration: BoxDecoration(color: _color, borderRadius: BorderRadius.circular(8)),
                child: Text(widget.sampleText, style: TextStyle(color: onColor, fontWeight: FontWeight.bold, fontSize: 15)),
              ),
              const SizedBox(width: 12),
              Container(width: 44, height: 44, decoration: BoxDecoration(color: _color, shape: BoxShape.circle)),
              const Spacer(),
              SizedBox(
                width: 150,
                child: TextField(
                  controller: _hex,
                  onChanged: _onHex,
                  maxLength: 7,
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9a-fA-F#]'))],
                  decoration: InputDecoration(
                    isDense: true,
                    counterText: '',
                    prefixText: '#',
                    labelText: '16진수 색',
                    errorText: _hexBad ? '6자리로 입력' : null,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
            ]),
            const SizedBox(height: 16),
            const Text('색 견본', style: TextStyle(fontWeight: FontWeight.w700, color: kAdminAccent)),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final c in kAdminSwatches)
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => _setColor(c),
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: c,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: c.toARGB32() == cur ? kAdminAccent : Colors.black12,
                        width: c.toARGB32() == cur ? 3 : 1,
                      ),
                    ),
                    child: c.toARGB32() == cur
                        ? Icon(Icons.check, size: 16, color: c.computeLuminance() > 0.6 ? Colors.black87 : Colors.white)
                        : null,
                  ),
                ),
            ]),
            const SizedBox(height: 14),
            const Text('세밀하게 고르기', style: TextStyle(fontWeight: FontWeight.w700, color: kAdminAccent)),
            _slider('색상', _hsv.hue, 360, (v) => _setHsv(_hsv.withHue(v))),
            _slider('채도', _hsv.saturation, 1, (v) => _setHsv(_hsv.withSaturation(v))),
            _slider('밝기', _hsv.value, 1, (v) => _setHsv(_hsv.withValue(v))),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
        ElevatedButton(
          onPressed: _hexBad ? null : () => Navigator.pop(context, Color(0xFF000000 | (_color.toARGB32() & 0xFFFFFF))),
          style: ElevatedButton.styleFrom(backgroundColor: kAdminAccent, foregroundColor: Colors.white),
          child: const Text('이 색으로'),
        ),
      ],
    );
  }
}

import 'package:flutter/material.dart';

/// 374차: 연도·월을 바로 고르고 날짜는 달력에서 누르는 날짜 고르기 창.
/// 기본 showDatePicker는 연도만 목록으로 고르고 월은 화살표로 한 달씩 넘겨야 해서 유통기한처럼 먼 날짜를 고르기 번거로움.
Future<DateTime?> showMonthDatePicker({
  required BuildContext context,
  required DateTime initialDate,
  required DateTime firstDate,
  required DateTime lastDate,
  String helpText = '',
}) {
  return showDialog<DateTime>(
    context: context,
    builder: (_) => _MonthDatePickerDialog(initialDate: initialDate, firstDate: firstDate, lastDate: lastDate, helpText: helpText),
  );
}

DateTime _dayOnly(DateTime d) => DateTime(d.year, d.month, d.day);

class _MonthDatePickerDialog extends StatefulWidget {
  const _MonthDatePickerDialog({required this.initialDate, required this.firstDate, required this.lastDate, required this.helpText});
  final DateTime initialDate;
  final DateTime firstDate;
  final DateTime lastDate;
  final String helpText;

  @override
  State<_MonthDatePickerDialog> createState() => _MonthDatePickerDialogState();
}

class _MonthDatePickerDialogState extends State<_MonthDatePickerDialog> {
  late final DateTime _first = _dayOnly(widget.firstDate);
  late final DateTime _last = _dayOnly(widget.lastDate);
  late DateTime _sel = _clamp(_dayOnly(widget.initialDate));
  late DateTime _ym = DateTime(_sel.year, _sel.month);
  int _rev = 0; // 연·월 칩을 눌러 달력을 새로 그릴 때만 올림

  DateTime _clamp(DateTime d) => d.isBefore(_first) ? _first : (d.isAfter(_last) ? _last : d);

  bool _monthOk(int y, int m) => !DateTime(y, m + 1, 0).isBefore(_first) && !DateTime(y, m, 1).isAfter(_last);

  void _goto(int y, int m) {
    final days = DateTime(y, m + 1, 0).day;
    final cand = _clamp(DateTime(y, m, _sel.day > days ? days : _sel.day));
    setState(() {
      _sel = cand;
      _ym = DateTime(cand.year, cand.month);
      _rev++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final years = [for (var y = _first.year; y <= _last.year; y++) y];
    final cs = Theme.of(context).colorScheme;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.helpText.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6, left: 4),
                  child: Text(widget.helpText, style: Theme.of(context).textTheme.labelLarge),
                ),
              Row(children: [
                const SizedBox(width: 4),
                DropdownButton<int>(
                  value: _ym.year,
                  underline: const SizedBox.shrink(),
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: cs.onSurface),
                  items: [for (final y in years) DropdownMenuItem(value: y, child: Text('$y년'))],
                  onChanged: (y) {
                    if (y != null) _goto(y, _ym.month);
                  },
                ),
                const Spacer(),
                Text('${_sel.month}월 ${_sel.day}일', style: Theme.of(context).textTheme.bodyMedium),
                const SizedBox(width: 4),
              ]),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (var m = 1; m <= 12; m++)
                    ChoiceChip(
                      label: Text('$m월'),
                      selected: _ym.month == m,
                      onSelected: _monthOk(_ym.year, m) ? (_) => _goto(_ym.year, m) : null,
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
              CalendarDatePicker(
                key: ValueKey(_rev),
                initialDate: _sel,
                firstDate: _first,
                lastDate: _last,
                onDateChanged: (d) => setState(() {
                  _sel = _dayOnly(d);
                  _ym = DateTime(d.year, d.month);
                }),
                onDisplayedMonthChanged: (m) => setState(() => _ym = DateTime(m.year, m.month)),
              ),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
                TextButton(onPressed: () => Navigator.pop(context, _sel), child: const Text('확인')),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

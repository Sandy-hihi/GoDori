import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:boardpad/services/file_download.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/utils/csv_layout.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';

/// 354차: 관리자 웹 'CSV 내려받기' 창 — 내보낼 열을 골라 CSV 파일로 내려받음.
/// 게임 관리·메뉴 관리의 '더보기'에서 열어요. 화면이 이미 받아 둔 목록으로 만들기만 해서 서버 읽기·쓰기가 없어요.
/// 고른 열은 이 브라우저에만 기억해요(서버에 안 남김).
Future<void> showCsvExportDialog(
  BuildContext context, {
  required String title,
  required String subtitle,
  required String fileKind, // 파일 이름에 들어감 — '<매장 이름> 게임 목록_날짜.csv'
  required List<CsvLayout> layouts, // 1개면 모양 고르기가 안 보임
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _CsvExportDialog(title: title, subtitle: subtitle, fileKind: fileKind, layouts: layouts),
  );
}

class _CsvExportDialog extends StatefulWidget {
  final String title;
  final String subtitle;
  final String fileKind;
  final List<CsvLayout> layouts;
  const _CsvExportDialog({required this.title, required this.subtitle, required this.fileKind, required this.layouts});

  @override
  State<_CsvExportDialog> createState() => _CsvExportDialogState();
}

class _CsvExportDialogState extends State<_CsvExportDialog> {
  late CsvLayout _layout = widget.layouts.first;
  late final Map<String, Set<String>> _picked = {
    for (final l in widget.layouts) l.id: csvDefaultColumnIds(l),
  };
  bool _busy = false;

  static String _key(String layoutId) => 'csvExport.$layoutId';

  @override
  void initState() {
    super.initState();
    _loadSaved();
  }

  /// 지난번에 고른 열 — 없어진 열 이름은 버림. 실패해도 기본값 그대로
  Future<void> _loadSaved() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = <String, Set<String>>{};
      for (final l in widget.layouts) {
        final ids = prefs.getStringList(_key(l.id));
        if (ids == null) continue;
        final valid = {for (final g in l.groups) for (final c in g.columns) c.$1};
        saved[l.id] = ids.where(valid.contains).toSet();
      }
      if (!mounted || saved.isEmpty) return;
      setState(() => _picked.addAll(saved));
    } catch (_) {}
  }

  Future<void> _saveChoice() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final e in _picked.entries) {
        await prefs.setStringList(_key(e.key), e.value.toList());
      }
    } catch (_) {}
  }

  Set<String> get _ids => _picked[_layout.id]!;

  void _toggleGroup(CsvGroupInfo g) {
    final ids = [for (final c in g.columns) c.$1];
    setState(() {
      if (ids.every(_ids.contains)) {
        _ids.removeAll(ids);
      } else {
        _ids.addAll(ids);
      }
    });
  }

  Future<void> _download() async {
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    setState(() => _busy = true);
    try {
      final csv = _layout.build(_ids);
      await StoreScope.ensureName(); // 매장 이름이 아직 없으면 한 번 읽어 옴 (보통은 이미 있음)
      final shop = StoreScope.name.isNotEmpty ? StoreScope.name : (StoreScope.isSet ? StoreScope.id : '매장');
      final name = csvFileNameToday(widget.fileKind, shop, DateTime.now());
      final ok = await downloadTextFile(name, csv);
      await _saveChoice();
      if (!mounted) return;
      if (ok) {
        nav.pop();
        messenger.showSnackBar(SnackBar(content: Text('${_layout.count}줄을 내려받았어요. ($name)')));
      } else {
        setState(() => _busy = false);
        messenger.showSnackBar(const SnackBar(content: Text('내려받지 못했어요. (CSV 내려받기는 관리자 웹에서만 돼요)')));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      messenger.showSnackBar(SnackBar(content: Text('CSV를 만들지 못했어요: $e')));
    }
  }

  Widget _groupBlock(CsvGroupInfo g) {
    final on = g.columns.where((c) => _ids.contains(c.$1)).length;
    final bool? all = on == g.columns.length ? true : (on == 0 ? false : null);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      decoration: BoxDecoration(border: Border.all(color: kAdminBorder), borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => _toggleGroup(g),
            child: Row(
              children: [
                Checkbox(tristate: true, value: all, onChanged: (_) => _toggleGroup(g), activeColor: kAdminAccent),
                Expanded(child: Text(g.label, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800))),
                Text('$on/${g.columns.length}', style: const TextStyle(fontSize: 12.5, color: kAdminMuted)),
              ],
            ),
          ),
          if (g.hint != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Text(g.hint!, style: const TextStyle(fontSize: 12.5, color: kAdminMuted, height: 1.45)),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final c in g.columns)
                FilterChip(
                  label: Text(c.$2, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  selected: _ids.contains(c.$1),
                  showCheckmark: true,
                  selectedColor: kAdminAccentSoft,
                  checkmarkColor: kAdminAccent,
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: kAdminBorder),
                  onSelected: (v) => setState(() {
                    if (v) {
                      _ids.add(c.$1);
                    } else {
                      _ids.remove(c.$1);
                    }
                  }),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final allIds = {for (final g in _layout.groups) for (final c in g.columns) c.$1};
    final picked = _ids.where(allIds.contains).length;
    return ToolDialogShell(
      icon: Icons.download_rounded,
      title: widget.title,
      subtitle: widget.subtitle,
      width: 680,
      leftActions: [
        ToolDialogButton(label: '모두 켜기', onPressed: _busy ? null : () => setState(() => _ids.addAll(allIds))),
        ToolDialogButton(label: '기본으로', onPressed: _busy ? null : () => setState(() => _picked[_layout.id] = csvDefaultColumnIds(_layout))),
      ],
      actions: [
        ToolDialogButton(label: '닫기', onPressed: _busy ? null : () => Navigator.pop(context)),
        ToolDialogButton(label: 'CSV 내려받기', primary: true, onPressed: (_busy || picked == 0) ? null : _download),
      ],
      children: [
        if (widget.layouts.length > 1) ...[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final l in widget.layouts)
                ChoiceChip(
                  label: Text(l.label, style: const TextStyle(fontWeight: FontWeight.w700)),
                  selected: identical(l, _layout),
                  selectedColor: kAdminAccentSoft,
                  onSelected: _busy ? null : (_) => setState(() => _layout = l),
                ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        Text(_layout.description, style: const TextStyle(fontSize: 13.5, color: kAdminMuted, height: 1.5)),
        const SizedBox(height: 14),
        for (final g in _layout.groups) _groupBlock(g),
        Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 6),
          child: Text(
            picked == 0 ? '내려받을 열을 하나 이상 골라 주세요.' : '열 $picked개 · ${_layout.count}줄 · 엑셀에서 한글이 안 깨지는 CSV(UTF-8)예요.',
            style: TextStyle(fontSize: 13, color: picked == 0 ? Colors.redAccent : kAdminMuted, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

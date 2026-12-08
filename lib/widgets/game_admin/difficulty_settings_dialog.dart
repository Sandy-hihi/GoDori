import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/utils/game_meta.dart';
import 'package:boardpad/widgets/admin_color_picker.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_dialog_width.dart';
import 'package:boardpad/widgets/admin_page.dart';

/// 299차: 보드게임 관리 > [난이도 설정] — 매장마다 난이도 단계의 이름(4개 언어)·색·BGG weight 구간을 정함
///  - 단계는 6개 고정. 게임에는 단계의 고유 값(처음 이름)이 저장돼 있어서 이름을 바꿔도 게임을 다시 쓰지 않음 (서버 쓰기 0)
///  - 이름을 바꾸면 영어·중국어·일본어 이름도 반드시 고쳐야 저장됨 (직접 번역)
///  - 설정은 settings/storeInfo 문서 1개에 저장 (이미 읽는 문서라 읽기 안 늘어남). 저장하면 패드가 다시 받도록 settings/appRefresh도 갱신
///  - 기본값 = 플랫폼6 기준 (월정액권 앱과 같은 weight 구간·스티커 색)
Future<void> showDifficultySettingsDialog(BuildContext context) async {
  await DifficultyConfig.ensureLoaded();
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const _DifficultyDialog(),
  );
}

class _Row {
  final DifficultyLevel saved; // 지금 저장돼 있는 값
  final TextEditingController ko;
  final TextEditingController en;
  final TextEditingController zh;
  final TextEditingController ja;
  final TextEditingController max;
  Color color;

  _Row(this.saved)
      : ko = TextEditingController(text: saved.ko),
        en = TextEditingController(text: saved.en),
        zh = TextEditingController(text: saved.zh),
        ja = TextEditingController(text: saved.ja),
        max = TextEditingController(text: saved.isLast ? '' : _fmt(saved.maxWeight)),
        color = saved.color;

  static String _fmt(double v) => v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');

  void fill(DifficultyLevel l) {
    ko.text = l.ko;
    en.text = l.en;
    zh.text = l.zh;
    ja.text = l.ja;
    max.text = l.isLast ? '' : _fmt(l.maxWeight);
    color = l.color;
  }

  void dispose() {
    for (final c in [ko, en, zh, ja, max]) {
      c.dispose();
    }
  }
}

class _DifficultyDialog extends StatefulWidget {
  const _DifficultyDialog();

  @override
  State<_DifficultyDialog> createState() => _DifficultyDialogState();
}

class _DifficultyDialogState extends State<_DifficultyDialog> {
  late final List<_Row> _rows = [for (final l in DifficultyConfig.levels) _Row(l)];
  final Map<String, String> _errors = {}; // '단계번호.칸' → 안내 글
  bool _saving = false;
  String? _saveError;

  @override
  void dispose() {
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  bool _renamed(_Row r) => r.ko.text.trim() != r.saved.ko;

  /// 입력 검사 — 문제가 있으면 칸마다 안내를 _errors에 넣고 false
  bool _validate() {
    _errors.clear();
    final seen = <String>{};
    var prev = 0.0;
    for (final r in _rows) {
      final id = r.saved.id;
      final ko = r.ko.text.trim();
      for (final e in [('ko', r.ko), ('en', r.en), ('zh', r.zh), ('ja', r.ja)]) {
        if (e.$2.text.trim().isEmpty) _errors['$id.${e.$1}'] = '비워 둘 수 없어요';
      }
      if (ko.isNotEmpty && !seen.add(ko)) _errors['$id.ko'] = '다른 단계와 이름이 같아요';
      // 한국어 이름을 바꿨으면 번역도 반드시 고침 (저장돼 있던 번역 그대로면 안 됨)
      if (ko.isNotEmpty && ko != r.saved.ko) {
        for (final e in [('en', r.en, r.saved.en), ('zh', r.zh, r.saved.zh), ('ja', r.ja, r.saved.ja)]) {
          final t = e.$2.text.trim();
          if (t.isNotEmpty && t == e.$3) _errors['$id.${e.$1}'] = '이름을 바꿨으니 번역도 고쳐 주세요';
        }
      }
      if (!r.saved.isLast) {
        final m = double.tryParse(r.max.text.trim());
        if (m == null || m <= 0 || m > 5) {
          _errors['$id.max'] = '0~5 사이 숫자';
        } else if (m <= prev) {
          _errors['$id.max'] = '앞 단계보다 커야 해요';
        } else {
          prev = m;
        }
      }
    }
    return _errors.isEmpty;
  }

  List<DifficultyLevel> _build() => [
        for (final r in _rows)
          r.saved.copyWith(
            ko: r.ko.text.trim(),
            en: r.en.text.trim(),
            zh: r.zh.text.trim(),
            ja: r.ja.text.trim(),
            color: r.color,
            maxWeight: r.saved.isLast ? null : double.parse(r.max.text.trim()),
          ),
      ];

  Future<void> _save() async {
    if (!_validate()) {
      setState(() => _saveError = '빨간 글씨로 표시된 칸을 고쳐 주세요.');
      return;
    }
    setState(() {
      _saving = true;
      _saveError = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    try {
      final levels = _build();
      // 기본값과 똑같으면 저장하지 않고 설정을 지움 (= 기본값 사용)
      await DifficultyConfig.save(DifficultyConfig.isDefaultList(levels) ? null : levels);
      // 패드가 게임 목록·난이도 설정을 다시 받도록 (손님 앱 새로고침과 같은 신호)
      await StoreScope.col('settings').doc('appRefresh').set({'gamesUpdatedAt': FieldValue.serverTimestamp()}, SetOptions(merge: true));
      if (!mounted) return;
      Navigator.pop(context);
      messenger.showSnackBar(const SnackBar(content: Text('난이도 설정을 저장했어요. 손님 패드가 곧 새 이름·색으로 바뀌어요.')));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = '저장하지 못했어요: $e';
      });
    }
  }

  void _resetToDefault() {
    setState(() {
      for (var i = 0; i < 6; i++) {
        _rows[i].fill(kDefaultDifficultyLevels[i]);
      }
      _errors.clear();
      _saveError = null;
    });
  }

  Future<void> _pickColor(_Row r) async {
    final name = r.ko.text.trim().isEmpty ? r.saved.ko : r.ko.text.trim();
    final c = await showAdminColorPicker(context, initial: r.color, title: '단계 ${r.saved.id} 색', sampleText: name);
    if (c != null && mounted) setState(() => r.color = c);
  }

  Widget _info() {
    Widget line(String t) => Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Padding(padding: EdgeInsets.only(top: 6, right: 8), child: Icon(Icons.circle, size: 5, color: kAdminMuted)),
            Expanded(child: Text(t, style: const TextStyle(fontSize: 13, color: kAdminAccent, height: 1.45))),
          ]),
        );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      decoration: BoxDecoration(color: kAdminAccentSoft, borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        line('단계는 6개로 정해져 있고, 단계마다 이름(4개 언어)·색·weight 구간을 매장에 맞게 바꿀 수 있어요.'),
        line('weight는 BGG 난이도(0~5)예요. 게임에 weight가 있으면 아래 구간으로 단계가 자동으로 정해지고, 없으면 게임 수정에서 직접 고른 단계를 써요.'),
        line('이름을 바꾸면 영어·중국어·일본어 이름도 직접 고쳐야 저장돼요. 게임 이름과 달리 자동 번역하지 않아요.'),
        line('이미 등록한 게임은 그대로 두면 돼요. 단계 번호로 연결돼 있어서 이름을 바꿔도 따라가요.'),
      ]),
    );
  }

  Widget _field(_Row r, String key, String label, TextEditingController c, {double? width}) {
    final id = r.saved.id;
    return SizedBox(
      width: width ?? 170,
      child: TextField(
        controller: c,
        onChanged: (_) => setState(() {
          _errors.remove('$id.$key');
          _saveError = null;
        }),
        decoration: InputDecoration(
          isDense: true,
          labelText: label,
          errorText: _errors['$id.$key'],
          errorMaxLines: 2,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }

  Widget _rowCard(_Row r, bool wide) {
    final id = r.saved.id;
    final name = r.ko.text.trim().isEmpty ? r.saved.ko : r.ko.text.trim();
    final onColor = r.color.computeLuminance() > 0.6 ? Colors.black87 : Colors.white;
    final colorButton = Column(mainAxisSize: MainAxisSize.min, children: [
      Tooltip(
        message: '눌러서 색 바꾸기',
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _pickColor(r),
          child: Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(color: r.color, borderRadius: BorderRadius.circular(14)),
            child: Center(child: Text('$id', style: TextStyle(color: onColor, fontWeight: FontWeight.w800, fontSize: 21))),
          ),
        ),
      ),
      const SizedBox(height: 4),
      const Text('색 바꾸기', style: TextStyle(fontSize: 11, color: kAdminMuted)),
    ]);
    final weightField = id < 6
        ? SizedBox(
            width: 150,
            child: TextField(
              controller: r.max,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => setState(() {
                _errors.remove('$id.max');
                _saveError = null;
              }),
              decoration: InputDecoration(
                isDense: true,
                labelText: 'weight 미만',
                helperText: '이 값보다 쉬우면 이 단계',
                helperMaxLines: 2,
                errorText: _errors['$id.max'],
                border: const OutlineInputBorder(),
              ),
            ),
          )
        : const SizedBox(
            width: 150,
            child: Text('위 구간보다 어려운\n게임은 모두 이 단계', style: TextStyle(fontSize: 12.5, color: kAdminMuted, height: 1.4)),
          );
    final fields = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 10, runSpacing: 12, children: [
        _field(r, 'ko', '한국어', r.ko),
        _field(r, 'en', 'English', r.en),
        _field(r, 'zh', '中文', r.zh),
        _field(r, 'ja', '日本語', r.ja),
      ]),
      const SizedBox(height: 10),
      Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(color: r.color, borderRadius: BorderRadius.circular(6)),
          child: Text(name, style: TextStyle(color: onColor, fontWeight: FontWeight.bold, fontSize: 13)),
        ),
        Text("단계 $id · 게임에는 '${r.saved.key}'로 저장돼 있어요 (바뀌지 않음)", style: const TextStyle(fontSize: 12, color: kAdminMuted)),
        if (_renamed(r))
          const Text('이름을 바꿨어요 — 영어·중국어·일본어도 꼭 고쳐 주세요', style: TextStyle(fontSize: 12.5, color: kAdminWarn, fontWeight: FontWeight.w700)),
      ]),
    ]);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: AdminPanel.decoration(),
      child: wide
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              colorButton,
              const SizedBox(width: 16),
              Expanded(child: fields),
              const SizedBox(width: 16),
              weightField,
            ])
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [colorButton, const SizedBox(width: 14), weightField]),
              const SizedBox(height: 12),
              fields,
            ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = adminDialogWidth(context, 940);
    final wide = width >= 780;
    return AlertDialog(
      title: Row(children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(color: kAdminAccent, borderRadius: BorderRadius.circular(11)),
          child: const Icon(Icons.signal_cellular_alt_rounded, color: Colors.white, size: 22),
        ),
        const SizedBox(width: 12),
        const Text('난이도 설정', style: TextStyle(fontWeight: FontWeight.w800, color: kAdminAccent)),
      ]),
      content: SizedBox(
        width: width,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            _info(),
            const SizedBox(height: 14),
            for (final r in _rows) _rowCard(r, wide),
            if (_saveError != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(_saveError!, style: const TextStyle(color: kAdminDanger, fontWeight: FontWeight.w700)),
              ),
          ]),
        ),
      ),
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actions: [
        TextButton.icon(
          onPressed: _saving ? null : _resetToDefault,
          icon: const Icon(Icons.restart_alt, size: 18),
          label: const Text('기본값으로 되돌리기 (플랫폼6 기준)'),
        ),
        Row(mainAxisSize: MainAxisSize.min, children: [
          TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('취소')),
          const SizedBox(width: 8),
          ElevatedButton.icon(
            onPressed: _saving ? null : _save,
            icon: _saving
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.check, size: 18),
            label: const Text('저장', style: TextStyle(fontWeight: FontWeight.bold)),
            style: ElevatedButton.styleFrom(backgroundColor: kAdminAccent, foregroundColor: Colors.white),
          ),
        ]),
      ],
    );
  }
}

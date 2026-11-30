import 'package:flutter/material.dart';

import 'package:boardpad/services/rule_video_service.dart';
import 'package:boardpad/services/text_file_picker.dart';

/// 157차: 룰 영상 목차 고치기 창 (관리자 웹 '게임 관리'의 매장 영상, 운영자 페이지 '공용 룰 영상' 같이 씀)
///
/// 한 줄에 하나 "0:00 준비하기" (유튜브 설명란 목차와 같은 모양). 저장하면 서버가 제목을 영어·중국어·일본어로 번역해 둠
/// → 손님 패드 재생바에 구간 표시 + 지금 구간 이름 + '목차' 버튼으로 이동.
/// save: 서버 저장 함수 (→ { chapters, translated }). 저장했으면 true
/// 166차: [챕터 파일 불러오기] — 렌더할 때 만들어지는 <게임>_챕터.txt를 골라 글 상자에 넣음(웹만).
///   afterUpload: 영상을 막 올린 뒤에 띄울 때 true(위에 안내 한 줄 + 취소 버튼 '나중에'). staleNote: 예전 영상 기준일 수 있다는 안내
Future<bool> showRuleVideoChaptersEditor(
  BuildContext context, {
  required String title,
  required List<RuleVideoChapter> current,
  double? durationSec,
  bool afterUpload = false,
  String? staleNote,
  required Future<Map<String, dynamic>> Function(List<Map<String, dynamic>> chapters) save,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ChaptersDialog(
        title: title, current: current, durationSec: durationSec, afterUpload: afterUpload, staleNote: staleNote, save: save),
  );
  return ok == true;
}

class _ChaptersDialog extends StatefulWidget {
  final String title;
  final List<RuleVideoChapter> current;
  final double? durationSec;
  final bool afterUpload;
  final String? staleNote;
  final Future<Map<String, dynamic>> Function(List<Map<String, dynamic>> chapters) save;
  const _ChaptersDialog({
    required this.title,
    required this.current,
    required this.durationSec,
    required this.afterUpload,
    required this.staleNote,
    required this.save,
  });

  @override
  State<_ChaptersDialog> createState() => _ChaptersDialogState();
}

class _ChaptersDialogState extends State<_ChaptersDialog> {
  late final TextEditingController _text = TextEditingController(text: RuleVideoChapter.toText(widget.current));
  bool _busy = false;
  String? _serverError;
  String? _loadedName; // 166차: 불러온 파일 이름

  Future<void> _loadFile() async {
    try {
      final f = await pickTextFile();
      if (f == null || !mounted) return;
      setState(() {
        _text.text = f.text.trim();
        _loadedName = f.name;
        _serverError = null;
      });
    } catch (e) {
      if (mounted) setState(() => _serverError = '파일을 읽지 못했어요: $e');
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  ({List<Map<String, dynamic>> chapters, List<String> errors}) _parse() {
    final r = RuleVideoChapter.parseText(_text.text);
    final d = widget.durationSec;
    if (d == null || d <= 0) return r;
    final errors = [...r.errors];
    for (final c in r.chapters) {
      if ((c['t'] as int) >= d) {
        errors.add('${RuleVideoChapter.fmt(Duration(seconds: c['t'] as int))} 목차가 영상 길이'
            '(${RuleVideoChapter.fmt(Duration(seconds: d.floor()))})보다 뒤예요.');
      }
    }
    return (chapters: r.chapters, errors: errors);
  }

  Future<void> _save() async {
    final r = _parse();
    if (r.errors.isNotEmpty) return;
    setState(() {
      _busy = true;
      _serverError = null;
    });
    try {
      final res = await widget.save(r.chapters);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      Navigator.pop(context, true);
      final msg = r.chapters.isEmpty
          ? '목차를 지웠어요.'
          : res['translated'] == false
              ? '목차 ${r.chapters.length}개를 저장했어요. (번역은 못 해서 외국어 화면에도 한국어로 나와요)'
              : '목차 ${r.chapters.length}개를 저장했어요. (영어·중국어·일본어 자동 번역)';
      messenger?.showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _serverError = '저장하지 못했어요: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.durationSec;
    return AlertDialog(
      title: Text('${widget.title} — 룰 영상 목차'),
      content: SizedBox(
        width: 520,
        child: ListenableBuilder(
          listenable: _text,
          builder: (context, _) {
            final r = _parse();
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.afterUpload)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text('영상을 올렸어요. 목차도 같이 넣을까요? (나중에 넣어도 돼요)',
                        style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                if (widget.staleNote != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(widget.staleNote!, style: const TextStyle(color: Color(0xFFB26A00), fontSize: 13)),
                  ),
                Text(
                  '한 줄에 하나씩 "시간 제목"으로 적어 주세요. 손님 패드 재생바에 구간이 표시되고, '
                  '누르면 그 부분으로 바로 가요.${d != null && d > 0 ? '\n영상 길이 ${RuleVideoChapter.fmt(Duration(seconds: d.floor()))}' : ''}',
                  style: const TextStyle(color: Colors.black54, fontSize: 13),
                ),
                const SizedBox(height: 8),
                if (textPickSupported)
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _loadFile,
                        icon: const Icon(Icons.file_open_outlined, size: 18),
                        label: const Text('챕터 파일 불러오기 (.txt)'),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(_loadedName ?? '<게임>_챕터.txt 를 고르면 아래에 들어가요',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.black54, fontSize: 12)),
                      ),
                    ],
                  ),
                const SizedBox(height: 8),
                TextField(
                  controller: _text,
                  enabled: !_busy,
                  minLines: 8,
                  maxLines: 14,
                  style: const TextStyle(fontSize: 15, height: 1.4),
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    hintText: '0:00 게임 소개\n0:40 준비하기\n2:10 내 차례에 할 일\n5:30 게임 끝·점수 계산',
                  ),
                ),
                const SizedBox(height: 8),
                if (r.errors.isNotEmpty)
                  ...r.errors.take(4).map((e) => Text(e, style: const TextStyle(color: Color(0xFFD64545), fontSize: 13)))
                else
                  Text(
                    r.chapters.isEmpty
                        ? '비워서 저장하면 목차가 지워져요.'
                        : '목차 ${r.chapters.length}개${r.chapters.first['t'] != 0 ? ' · 첫 목차가 0:00이 아니에요 (앞부분은 이름 없이 나와요)' : ''}',
                    style: const TextStyle(color: Colors.black54, fontSize: 13),
                  ),
                if (_serverError != null) ...[
                  const SizedBox(height: 6),
                  Text(_serverError!, style: const TextStyle(color: Color(0xFFD64545), fontSize: 13)),
                ],
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context, false), child: Text(widget.afterUpload ? '나중에' : '취소')),
        ListenableBuilder(
          listenable: _text,
          builder: (context, _) => FilledButton(
            onPressed: _busy || _parse().errors.isNotEmpty ? null : _save,
            child: _busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Text('저장'),
          ),
        ),
      ],
    );
  }
}

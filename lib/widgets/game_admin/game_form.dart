import 'dart:math' as math;
import 'dart:typed_data';

import 'package:boardpad/widgets/app_network_image.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:boardpad/widgets/admin_dialog_width.dart';
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';
import 'package:image_picker/image_picker.dart';

import 'package:boardpad/services/bgg_service.dart';
import 'package:boardpad/services/pdf_picker.dart';
import 'package:boardpad/utils/game_meta.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/image_size_hint.dart';

const Color kAdminNavy = Color(0xFF1E2B3C);

class GameFormError implements Exception {
  final String message;
  GameFormError(this.message);
  @override
  String toString() => message;
}

// ── 사진 업로드/삭제 공통 ──
Future<String> uploadGameImage(Uint8List bytes, String folder, {String ext = 'jpg'}) async {
  final contentType = ext == 'png' ? 'image/png' : (ext == 'webp' ? 'image/webp' : 'image/jpeg');
  final ref = StoreScope.storage.child('$folder/${DateTime.now().millisecondsSinceEpoch}.$ext');
  final task = await ref.putData(bytes, SettableMetadata(contentType: contentType));
  return task.ref.getDownloadURL();
}

/// 159차: 룰북 PDF 올리기 (Storage stores/{매장}/rulebook_pdfs/ — storage.rules가 PDF 30MB 이하만 받음)
Future<String> uploadRulebookPdf(Uint8List bytes) async {
  final ref = StoreScope.storage.child('rulebook_pdfs/${DateTime.now().millisecondsSinceEpoch}.pdf');
  final task = await ref.putData(bytes, SettableMetadata(contentType: 'application/pdf'));
  return task.ref.getDownloadURL();
}

const int rulebookPdfMaxBytes = 30 * 1024 * 1024;

Future<void> deleteStorageUrl(String? url) async {
  if (url == null || url.isEmpty) return;
  try {
    await FirebaseStorage.instance.refFromURL(url).delete();
  } catch (_) {}
}

Future<Uint8List?> pickImageBytes() async {
  final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 800, maxHeight: 800, imageQuality: 75);
  if (x == null) return null;
  return x.readAsBytes();
}

// ── 룰 영상 (직접 만든 영상, Cloudflare R2에 저장 — services/rule_video_service.dart) ──
/// 손님 패드는 R2 영상(ruleVideo)이 있으면 앱 안에서 틀고, 없으면 예전 매장 영상(ruleVideoUrl), 그것도 없으면 유튜브 링크(videoUrl)를 엶.
/// 서버(functions/src/video.js MAX_BYTES)와 같은 상한
const int ruleVideoMaxBytes = 700 * 1024 * 1024;

class PickedVideo {
  final Uint8List bytes;
  final String name;
  PickedVideo(this.bytes, this.name);
  double get sizeMB => bytes.length / (1024 * 1024);
}

Future<PickedVideo?> pickVideoFile() async {
  final x = await ImagePicker().pickVideo(source: ImageSource.gallery);
  if (x == null) return null;
  return PickedVideo(await x.readAsBytes(), x.name);
}

/// "BGG #13 · 원래 이름 "CATAN" · weight 2.29 · 긱 순위 #600"
String bggInfoText(BggGameInfo g) {
  final parts = <String>['BGG #${g.geekId}'];
  if (g.bggName != null && g.bggName!.isNotEmpty) parts.add('원래 이름 "${g.bggName}"');
  parts.add('weight ${g.weight != null ? g.weight!.toStringAsFixed(2) : '정보 없음'}');
  parts.add('긱 순위 ${g.rank != null ? '#${g.rank}' : '정보 없음'}');
  return parts.join(' · ');
}

/// 게임 추가 폼과 수정 팝업이 같이 쓰는 입력값 묶음
class GameForm {
  final geekId = TextEditingController();
  final name = TextEditingController();
  final minPlayers = TextEditingController();
  final maxPlayers = TextEditingController();
  final recommended = TextEditingController();
  final weight = TextEditingController();
  final rank = TextEditingController();
  final time = TextEditingController();
  final tags = TextEditingController();
  final location = TextEditingController(); // 369차: 게임 위치(자유 글자, 번역 안 함)
  final videoUrl = TextEditingController();
  final pickNote = TextEditingController();
  final englishName = TextEditingController(); // 159차: 영어 이름(bggName) — 외국어 손님 화면의 게임 이름
  final description = TextEditingController(); // 159차: 자세한 설명 (손님 게임 상세 화면)
  final howTo = TextEditingController(); // 162차: 간단 규칙 (한 줄에 하나, 3줄)
  final goodFor = TextEditingController(); // 162차: 이런 분께 추천 (한 줄)
  // 248차: 알바 추천 — 사장님 추천(isRecommended·pickNote)과 따로. 이름·한마디는 비워도 됨('알바 추천'으로만 보임)
  bool staffPick = false;
  final staffPickName = TextEditingController();
  final staffPickNote = TextEditingController();
  String _descriptionBefore = ''; // 불러온 설명 묶음 — 바뀌었으면 저장 뒤 번역

  Set<String> genres = {};
  String? manualDifficulty; // weight가 없을 때만 직접 고름
  bool expansion = false;
  String? get bggName => englishName.text.trim().isEmpty ? null : englishName.text.trim();
  set bggName(String? v) => englishName.text = v ?? '';
  String? bggInfo; // 화면 안내용

  /// 159차: 설명을 이 창에서 고쳤는지 (저장 뒤 영어·중국어·일본어 번역을 부름)
  bool get descriptionChanged => _descKey() != _descriptionBefore;
  String _descKey() => [description.text.trim(), _howToText(), goodFor.text.trim()].join('\u0001');
  String _howToText() => howTo.text.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).take(3).join('\n');

  Uint8List? imageBytes;
  String imageExt = 'jpg';
  String? existingImageUrl;
  bool removeImage = false;

  Uint8List? rulebookBytes;
  String? existingRulebookUrl;
  bool removeRulebook = false;

  // 159차: 룰북 PDF
  Uint8List? rulebookPdfBytes;
  String? rulebookPdfName;
  String? existingRulebookPdfUrl;
  bool removeRulebookPdf = false;

  String? existingPlayersText; // 인원 숫자 없이 예전 방식으로 적힌 문자열(예: "2~4인") 보존용

  String? get autoDifficulty => difficultyFromWeight(asDouble(weight.text));
  String? get difficulty => autoDifficulty ?? manualDifficulty;

  void clear() {
    for (final c in [geekId, name, minPlayers, maxPlayers, recommended, weight, rank, time, tags, location, videoUrl, pickNote, englishName, description, howTo, goodFor, staffPickName, staffPickNote]) {
      c.clear();
    }
    _descriptionBefore = _descKey();
    rulebookPdfBytes = null;
    rulebookPdfName = null;
    existingRulebookPdfUrl = null;
    removeRulebookPdf = false;
    genres = {};
    manualDifficulty = null;
    expansion = false;
    bggName = null;
    bggInfo = null;
    imageBytes = null;
    imageExt = 'jpg';
    existingImageUrl = null;
    removeImage = false;
    rulebookBytes = null;
    existingRulebookUrl = null;
    removeRulebook = false;
    existingPlayersText = null;
  }

  /// BGG 조회 결과로 채움 (이름은 keepName이 true면 그대로 둠)
  void fillFromBgg(BggGameInfo g, {bool keepName = false}) {
    geekId.text = g.geekId;
    if (!keepName || name.text.trim().isEmpty) name.text = g.name;
    minPlayers.text = '${g.minPlayers}';
    maxPlayers.text = '${g.maxPlayers}';
    recommended.text = g.recommendedPlayers ?? '';
    weight.text = g.weight != null ? g.weight!.toStringAsFixed(2) : '';
    rank.text = g.rank != null ? '${g.rank}' : '';
    final t = g.playTimeText;
    if (t != null) time.text = t; // BGG 플레이 시간 (없으면 적힌 값 그대로)
    // BGG에 한국어 이름이 없으면 g.name이 곧 원래(영어) 이름 — 159차: 그때도 영어 이름 칸을 채움
    bggName = g.bggName ?? (RegExp(r'[가-힣]').hasMatch(g.name) ? null : g.name);
    bggInfo = bggInfoText(g);
  }

  void fillFromDoc(Map<String, dynamic> d) {
    clear();
    geekId.text = (d['geekId'] ?? '').toString();
    name.text = (d['title'] ?? '').toString();
    final mn = asInt(d['minPlayers']);
    final mx = asInt(d['maxPlayers']);
    minPlayers.text = mn != null ? '$mn' : '';
    maxPlayers.text = mx != null ? '$mx' : '';
    if (mn == null) existingPlayersText = (d['players'] ?? '').toString();
    recommended.text = (d['recommendedPlayers'] ?? '').toString();
    final w = asDouble(d['weight']);
    weight.text = w != null ? w.toStringAsFixed(2) : '';
    final r = asInt(d['rank']);
    rank.text = r != null ? '$r' : '';
    time.text = (d['time'] ?? '').toString();
    tags.text = (d['tags'] ?? '').toString();
    location.text = (d['location'] ?? '').toString();
    videoUrl.text = (d['videoUrl'] ?? '').toString();
    pickNote.text = (d['pickNote'] ?? '').toString();
    staffPick = d['staffPick'] == true; // 248차
    staffPickName.text = (d['staffPickName'] ?? '').toString();
    staffPickNote.text = (d['staffPickNote'] ?? '').toString();
    genres = gameGenres(d).toSet();
    final diff = (d['difficulty'] ?? '').toString();
    manualDifficulty = difficultyKeys.contains(diff) ? diff : null; // 299차: 난이도는 단계의 고유 값(key)로 저장
    expansion = d['expansion'] == true;
    bggName = d['bggName']?.toString();
    description.text = (d['description'] ?? '').toString();
    howTo.text = (d['howTo'] ?? '').toString();
    goodFor.text = (d['goodFor'] ?? '').toString();
    _descriptionBefore = _descKey();
    existingImageUrl = (d['imageUrl'] ?? '').toString();
    existingRulebookUrl = (d['rulebookImageUrl'] ?? '').toString();
    existingRulebookPdfUrl = (d['rulebookPdfUrl'] ?? '').toString();
  }

  List<String> orderedGenres(List<String> all) => [
        ...all.where(genres.contains),
        ...genres.where((g) => !all.contains(g)),
      ];

  /// 저장할 필드 (사진 주소 제외). 입력이 잘못됐으면 GameFormError.
  Map<String, dynamic> toFields(List<String> allGenres) {
    final nm = name.text.trim();
    if (nm.isEmpty) throw GameFormError('게임 이름을 입력해 주세요.');
    if (nm.length > 40) throw GameFormError('게임 이름은 40자까지 입력할 수 있어요.');
    final mnText = minPlayers.text.trim();
    final mxText = maxPlayers.text.trim();
    final mn = asInt(mnText);
    final mx = asInt(mxText);
    if ((mnText.isEmpty) != (mxText.isEmpty)) throw GameFormError('최소·최대 인원을 둘 다 입력해 주세요.');
    if (mnText.isNotEmpty && (mn == null || mx == null || mn < 1 || mx < mn || mx > 30)) {
      throw GameFormError('인원 수를 확인해 주세요. (최소 ≤ 최대, 최대 30명)');
    }
    final wText = weight.text.trim();
    final w = wText.isEmpty ? null : asDouble(wText);
    if (wText.isNotEmpty && (w == null || w < 0 || w > 5)) throw GameFormError('weight는 0~5 사이 숫자로 입력해 주세요.');
    final rText = rank.text.trim();
    final r = rText.isEmpty ? null : asInt(rText);
    if (rText.isNotEmpty && (r == null || r < 1)) throw GameFormError('긱 순위를 확인해 주세요.');
    final gid = geekId.text.trim();
    if (gid.isNotEmpty && !RegExp(r'^\d+$').hasMatch(gid)) throw GameFormError('BGG geek ID는 숫자로 입력해 주세요.');
    final en = englishName.text.trim();
    if (en.length > 80) throw GameFormError('영어 이름은 80자까지 입력할 수 있어요.');
    final desc = description.text.trim();
    if (desc.length > 600) throw GameFormError('자세한 설명은 600자까지 입력할 수 있어요.');
    if (goodFor.text.trim().length > 60) throw GameFormError('이런 분께 추천은 60자까지 입력할 수 있어요.');

    final legacy = legacyGameFields(
      genres: orderedGenres(allGenres),
      minPlayers: mn,
      maxPlayers: mx,
      difficulty: difficulty,
    );
    if (mn == null && existingPlayersText != null) legacy['players'] = existingPlayersText;

    return {
      'title': nm,
      ...legacy,
      'minPlayers': mn,
      'maxPlayers': mx,
      'recommendedPlayers': recommended.text.trim().isEmpty ? null : recommended.text.trim(),
      'weight': w,
      'rank': r,
      'geekId': gid.isEmpty ? null : gid,
      'bggName': bggName,
      'time': time.text.trim(),
      'tags': tags.text.trim(),
      'location': location.text.trim(),
      'videoUrl': videoUrl.text.trim(),
      'pickNote': pickNote.text.trim(),
      'staffPick': staffPick, // 248차: 알바 추천
      'staffPickName': staffPickName.text.trim(),
      'staffPickNote': staffPickNote.text.trim(),
      'expansion': expansion,
      'description': desc,
      'howTo': _howToText(), // 162차: 간단 규칙 3줄
      'goodFor': goodFor.text.trim(), // 162차: 이런 분께 추천
      // 사장님이 고친 설명은 'manual' (AI가 쓴 건 서버가 'ai') — 고치지 않았으면 그대로 둠
      if (descriptionChanged) 'descriptionSource': desc.isEmpty ? null : 'manual',
    };
  }

  /// 사진·룰북을 올리고(또는 지우고) 저장할 주소 필드를 돌려줌. 예전 파일은 저장이 끝난 뒤 지우도록 목록으로 돌려줌.
  Future<(Map<String, dynamic>, List<String>)> uploadImages() async {
    final fields = <String, dynamic>{};
    final toDelete = <String>[];
    if (imageBytes != null) {
      fields['imageUrl'] = await uploadGameImage(imageBytes!, 'game_images', ext: imageExt);
      if ((existingImageUrl ?? '').isNotEmpty) toDelete.add(existingImageUrl!);
    } else if (removeImage) {
      fields['imageUrl'] = '';
      if ((existingImageUrl ?? '').isNotEmpty) toDelete.add(existingImageUrl!);
    }
    if (rulebookBytes != null) {
      fields['rulebookImageUrl'] = await uploadGameImage(rulebookBytes!, 'rulebook_images');
      if ((existingRulebookUrl ?? '').isNotEmpty) toDelete.add(existingRulebookUrl!);
    } else if (removeRulebook) {
      fields['rulebookImageUrl'] = '';
      if ((existingRulebookUrl ?? '').isNotEmpty) toDelete.add(existingRulebookUrl!);
    }
    // 159차: 룰북 PDF
    if (rulebookPdfBytes != null) {
      fields['rulebookPdfUrl'] = await uploadRulebookPdf(rulebookPdfBytes!);
      if ((existingRulebookPdfUrl ?? '').isNotEmpty) toDelete.add(existingRulebookPdfUrl!);
    } else if (removeRulebookPdf) {
      fields['rulebookPdfUrl'] = '';
      if ((existingRulebookPdfUrl ?? '').isNotEmpty) toDelete.add(existingRulebookPdfUrl!);
    }
    return (fields, toDelete);
  }

  void dispose() {
    for (final c in [geekId, name, minPlayers, maxPlayers, recommended, weight, rank, time, tags, location, videoUrl, pickNote, englishName, description, howTo, goodFor, staffPickName, staffPickNote]) {
      c.dispose();
    }
  }
}

InputDecoration adminInput(String label, {String? hint}) => InputDecoration(
      labelText: label,
      hintText: hint,
      border: const OutlineInputBorder(),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    );

/// 난이도 색 배지
class DifficultyBadge extends StatelessWidget {
  final String? label;
  final bool small;
  const DifficultyBadge({super.key, required this.label, this.small = false});

  @override
  Widget build(BuildContext context) {
    if (label == null || label!.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: EdgeInsets.symmetric(horizontal: small ? 6 : 10, vertical: small ? 2 : 6),
      decoration: BoxDecoration(color: difficultyColor(label), borderRadius: BorderRadius.circular(6)),
      child: Text(difficultyKoName(label), style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: small ? 11 : 13)),
    );
  }
}

/// geek ID 입력 + 조회 + 이름으로 검색
class GeekIdRow extends StatelessWidget {
  final GameForm form;
  final bool busy;
  final VoidCallback onLookup;
  final VoidCallback onSearch;
  const GeekIdRow({super.key, required this.form, required this.busy, required this.onLookup, required this.onSearch});

  @override
  Widget build(BuildContext context) {
    final field = TextField(
      controller: form.geekId,
      keyboardType: TextInputType.number,
      decoration: adminInput('BGG geek ID', hint: '예: 13'),
      onSubmitted: (_) {
        if (!busy) onLookup();
      },
    );
    final lookup = OutlinedButton(onPressed: busy ? null : onLookup, child: const Text('조회'));
    final search = OutlinedButton.icon(
      onPressed: busy ? null : onSearch,
      icon: const Icon(Icons.search, size: 18),
      label: const Text('이름으로 검색'),
    );
    // 좁으면(폰) 입력칸은 한 줄 전체, 버튼 두 개는 아래 줄 (_fieldRow와 같은 기준)
    return LayoutBuilder(builder: (context, c) {
      if (c.maxWidth >= 420) {
        return Row(
          children: [
            Expanded(child: field),
            const SizedBox(width: 8),
            lookup,
            const SizedBox(width: 8),
            search,
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          field,
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: lookup),
              const SizedBox(width: 8),
              Expanded(flex: 2, child: search),
            ],
          ),
        ],
      );
    });
  }
}

/// 게임 정보 입력 칸들 (추가 폼·수정 팝업 공통)
class GameFormFields extends StatefulWidget {
  final GameForm form;
  final List<String> genreList;
  const GameFormFields({super.key, required this.form, required this.genreList});

  @override
  State<GameFormFields> createState() => _GameFormFieldsState();
}

class _GameFormFieldsState extends State<GameFormFields> {
  GameForm get f => widget.form;

  // 248차: 알바 이름 고르기 칩 — 업무 분배·직원 명단의 이름(settings/staff names, 한 번만 읽음)
  late final Future<List<String>> _staffNames = () async {
    try {
      final d = (await StoreScope.col('settings').doc('staff').get()).data();
      final names = d?['names'];
      return names is List ? [for (final n in names) if (n is String && n.trim().isNotEmpty) n.trim()] : <String>[];
    } catch (_) {
      return <String>[];
    }
  }();

  /// 248차: 알바 추천 칸 — 켜면 이름(선택)·한마디(선택)
  Widget _staffPickBox() {
    const teal = Color(0xFF0F8B8D);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      decoration: BoxDecoration(
        color: f.staffPick ? teal.withValues(alpha: 0.06) : Colors.grey.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: f.staffPick ? teal.withValues(alpha: 0.5) : Colors.grey.shade300),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: f.staffPick,
          activeTrackColor: teal,
          onChanged: (v) => setState(() => f.staffPick = v),
          title: const Text('알바 추천 게임', style: TextStyle(fontWeight: FontWeight.bold)),
          subtitle: const Text('손님 게임 목록 [알바 추천] 칸에 나와요. 사장님 추천(별)과 따로예요.',
              style: TextStyle(fontSize: 12.5)),
        ),
        if (f.staffPick) ...[
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              width: 150,
              child: TextField(
                controller: f.staffPickName,
                maxLength: 8,
                onChanged: (_) => setState(() {}),
                decoration: adminInput('알바 이름 (선택)', hint: '비우면 \'알바 추천\''),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: f.staffPickNote,
                maxLength: 40,
                decoration: adminInput('한마디 (선택, 40자)', hint: '예: 3판만 해도 전략이 보여요'),
              ),
            ),
          ]),
          FutureBuilder<List<String>>(
            future: _staffNames,
            builder: (context, snap) {
              final names = snap.data ?? const <String>[];
              if (names.isEmpty) return const SizedBox.shrink();
              return Wrap(spacing: 6, runSpacing: 6, children: [
                for (final n in names)
                  ChoiceChip(
                    label: Text(n),
                    visualDensity: VisualDensity.compact,
                    selected: f.staffPickName.text.trim() == n,
                    selectedColor: teal.withValues(alpha: 0.15),
                    onSelected: (on) => setState(() => f.staffPickName.text = on ? n : ''),
                  ),
              ]);
            },
          ),
        ],
      ]),
    );
  }

  Widget _imageBox({
    required String label,
    required Uint8List? bytes,
    required String? url,
    required bool removed,
    required VoidCallback onPick,
    required VoidCallback onClear,
    String? hint, // 228차: 권장 사진 크기
  }) {
    final hasUrl = !removed && url != null && url.isNotEmpty;
    Widget preview;
    if (bytes != null) {
      preview = Image.memory(bytes, fit: BoxFit.cover);
    } else if (hasUrl) {
      preview = AppNetworkImage(imageUrl: url, fit: BoxFit.cover, errorWidget: (c, u, e) => const Icon(Icons.image, color: Colors.grey));
    } else {
      preview = const Icon(Icons.add_photo_alternate, color: Colors.grey);
    }
    return Row(
      children: [
        Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(color: Colors.grey.shade200, borderRadius: BorderRadius.circular(8)),
          clipBehavior: Clip.hardEdge,
          child: preview,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(onPressed: onPick, child: Text(bytes != null || hasUrl ? '바꾸기' : '고르기')),
                  if (bytes != null || hasUrl) TextButton(onPressed: onClear, child: const Text('삭제', style: TextStyle(color: Colors.redAccent))),
                ],
              ),
              if (hint != null) ImageSizeHint(hint),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final auto = f.autoDifficulty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (f.bggInfo != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(f.bggInfo!, style: const TextStyle(color: Colors.black54, fontSize: 12)),
          ),
        _imageBox(
          label: '게임 사진',
          hint: ImageSizes.game,
          bytes: f.imageBytes,
          url: f.existingImageUrl,
          removed: f.removeImage,
          onPick: () async {
            final b = await pickImageBytes();
            if (b != null) {
              setState(() {
                f.imageBytes = b;
                f.imageExt = 'jpg';
              });
            }
          },
          onClear: () => setState(() {
            if (f.imageBytes != null) {
              f.imageBytes = null;
            } else {
              f.removeImage = true;
            }
          }),
        ),
        const SizedBox(height: 16),
        TextField(controller: f.name, maxLength: 40, decoration: adminInput('게임 이름')),
        // 159차: 영어·중국어·일본어 손님 화면에는 이 이름이 보여요 (BGG에서 가져오면 자동으로 채워짐)
        TextField(
          controller: f.englishName,
          maxLength: 80,
          decoration: adminInput('영어 이름 (외국어 화면용)', hint: '예: Splendor — BGG 공식 이름'),
        ),
        const SizedBox(height: 4),
        _fieldRow([
          TextField(controller: f.minPlayers, keyboardType: TextInputType.number, decoration: adminInput('최소 인원')),
          TextField(controller: f.maxPlayers, keyboardType: TextInputType.number, decoration: adminInput('최대 인원')),
          TextField(controller: f.recommended, decoration: adminInput('추천 인원', hint: '예: 3, 4')),
        ]),
        if (f.existingPlayersText != null && f.existingPlayersText!.isNotEmpty && f.minPlayers.text.trim().isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('예전에 적힌 인원: "${f.existingPlayersText}" — 숫자로 다시 입력하면 바뀌어요.',
                style: const TextStyle(color: Colors.black54, fontSize: 12)),
          ),
        const SizedBox(height: 12),
        _fieldRow([
            TextField(
                controller: f.weight,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: adminInput('geek weight (0~5)'),
                onChanged: (_) => setState(() {}),
              ),
            TextField(controller: f.rank, keyboardType: TextInputType.number, decoration: adminInput('긱 순위')),
            SizedBox(
              child: auto != null
                  ? InputDecorator(
                      decoration: adminInput('난이도 (weight 기준 자동)'),
                      child: Align(alignment: Alignment.centerLeft, child: DifficultyBadge(label: auto, small: true)),
                    )
                  : DropdownButtonFormField<String>(
                      // initialValue로 바꾸면 BGG 채우기 등으로 값이 바뀌어도 칸이 안 바뀌어서 그대로 둠
                      // ignore: deprecated_member_use
                      value: f.manualDifficulty,
                      isExpanded: true,
                      decoration: adminInput('난이도 (직접 선택)'),
                      items: difficultyKeys.map((e) => DropdownMenuItem(value: e, child: Text(difficultyKoName(e)))).toList(), // 299차: 이름은 매장 설정
                      onChanged: (v) => setState(() => f.manualDifficulty = v),
                    ),
            ),
        ]),
        const SizedBox(height: 12),
        const Text('장르 (여러 개 선택 가능)', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        widget.genreList.isEmpty
            ? const Text('등록된 장르가 없어요. 위쪽 "장르 관리"에서 먼저 추가해 주세요.', style: TextStyle(color: Colors.grey))
            : Wrap(
                spacing: 6,
                runSpacing: 6,
                children: widget.genreList
                    .map((g) => FilterChip(
                          label: Text(g),
                          selected: f.genres.contains(g),
                          selectedColor: kAdminAccent.withValues(alpha: 0.2),
                          checkmarkColor: kAdminAccent,
                          onSelected: (on) => setState(() => on ? f.genres.add(g) : f.genres.remove(g)),
                        ))
                    .toList(),
              ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: TextField(controller: f.time, decoration: adminInput('소요 시간', hint: '예: 30분, 1시간'))),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: f.tags, decoration: adminInput('해시태그', hint: '예: #꿀잼 #입문용'))),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: f.location,
          maxLength: 30,
          decoration: adminInput('게임 위치 (선택)', hint: '예: ㄱ선반 2층 — 손님 화면에 쓴 그대로 나와요(번역 안 됨)'),
        ),
        TextField(
          controller: f.videoUrl,
          decoration: adminInput('유튜브 룰 영상 링크 (선택)', hint: '매장에서 만든 영상이 있으면 그 영상이 먼저 나와요'),
        ),
        const SizedBox(height: 12),
        TextField(controller: f.pickNote, maxLength: 60, decoration: adminInput('사장님 추천 한마디 (선택, 매장(사장님) 추천 게임에만 쓰여요)')),
        _staffPickBox(), // 248차
        // 159차: 손님 게임 상세 화면의 '게임 소개' — 비워 두면 목록의 [영어 이름·설명 채우기]가 AI로 써 줘요
        TextField(
          controller: f.description,
          maxLength: 600,
          minLines: 3,
          maxLines: 6,
          decoration: adminInput('자세한 설명 (손님 상세 화면, 저장하면 자동 번역)',
              hint: '무엇을 하는 게임인지, 어떻게 이기는지 2~3문장'),
        ),
        // 162차: 간단 규칙 3줄 · 이런 분께 추천 — 비워 두면 [영어 이름·설명 채우기]가 AI로 써 줘요
        TextField(
          controller: f.howTo,
          minLines: 3,
          maxLines: 4,
          decoration: adminInput('간단 규칙 (한 줄에 하나, 3줄)', hint: '목표: …\n내 차례: …\n게임 끝: …'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: f.goodFor,
          maxLength: 60,
          decoration: adminInput('이런 분께 추천 (한 줄)', hint: '예: 2~4명이 30분 안에 가볍게 즐기고 싶을 때'),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: f.expansion,
          onChanged: (v) => setState(() => f.expansion = v ?? false),
          title: const Text('확장판 (게임 추천에서 빼고, 목록에는 표시)'),
        ),
        const SizedBox(height: 4),
        _imageBox(
          label: '룰북 이미지 (선택)',
          hint: ImageSizes.rulebook,
          bytes: f.rulebookBytes,
          url: f.existingRulebookUrl,
          removed: f.removeRulebook,
          onPick: () async {
            final b = await pickImageBytes();
            if (b != null) setState(() => f.rulebookBytes = b);
          },
          onClear: () => setState(() {
            if (f.rulebookBytes != null) {
              f.rulebookBytes = null;
            } else {
              f.removeRulebook = true;
            }
          }),
        ),
        const SizedBox(height: 12),
        _pdfBox(),
      ],
    );
  }

  // 159차: 룰북 PDF — 올린 게임만 손님 상세 화면에 '룰북 보기' 버튼
  Widget _pdfBox() {
    final hasUrl = !f.removeRulebookPdf && (f.existingRulebookPdfUrl ?? '').isNotEmpty;
    final has = f.rulebookPdfBytes != null || hasUrl;
    final status = f.rulebookPdfBytes != null
        ? '${f.rulebookPdfName ?? '새 PDF'} (${(f.rulebookPdfBytes!.length / (1024 * 1024)).toStringAsFixed(1)}MB) — 저장하면 올라가요'
        : (hasUrl ? '올린 PDF가 있어요 — 손님 화면에 [룰북 보기]가 보여요' : '없음 — 올리면 손님 화면에 [룰북 보기]가 생겨요');
    return Row(
      children: [
        Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(color: Colors.grey.shade200, borderRadius: BorderRadius.circular(8)),
          child: Icon(Icons.picture_as_pdf, size: 34, color: has ? Colors.redAccent : Colors.grey),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('룰북 PDF (선택, 30MB 이하)', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 2),
              Text(status, style: const TextStyle(fontSize: 12, color: Colors.black54)),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: !pdfPickSupported
                        ? null
                        : () async {
                            final picked = await pickPdfFile();
                            if (picked == null || !mounted) return;
                            if (picked.bytes.length > rulebookPdfMaxBytes) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('PDF가 30MB보다 커요. 용량을 줄여서 다시 골라 주세요.')),
                              );
                              return;
                            }
                            setState(() {
                              f.rulebookPdfBytes = picked.bytes;
                              f.rulebookPdfName = picked.name;
                            });
                          },
                    child: Text(has ? '바꾸기' : 'PDF 고르기'),
                  ),
                  if (has)
                    TextButton(
                      onPressed: () => setState(() {
                        if (f.rulebookPdfBytes != null) {
                          f.rulebookPdfBytes = null;
                          f.rulebookPdfName = null;
                        } else {
                          f.removeRulebookPdf = true;
                        }
                      }),
                      child: const Text('삭제', style: TextStyle(color: Colors.redAccent)),
                    ),
                  if (!pdfPickSupported)
                    const Text('PDF는 관리자 웹(PC)에서 올려 주세요', style: TextStyle(fontSize: 12, color: Colors.black45)),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// BGG 이름 검색 팝업. 고른 결과를 돌려줌 (닫으면 null)
class BggSearchDialog extends StatefulWidget {
  final String initialQuery;

  /// 349차: 검색 방법을 바꿀 때(운영자 페이지는 운영자 로그인으로 검색) — 없으면 관리자 웹과 같은 BggService.search
  final Future<List<BggSearchResult>> Function(String query)? searchFn;
  const BggSearchDialog({super.key, this.initialQuery = '', this.searchFn});

  @override
  State<BggSearchDialog> createState() => _BggSearchDialogState();
}

class _BggSearchDialogState extends State<BggSearchDialog> {
  late final TextEditingController _q = TextEditingController(text: widget.initialQuery);
  List<BggSearchResult>? _results;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialQuery.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _search());
    }
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _q.text.trim();
    if (q.isEmpty) {
      setState(() => _error = '검색어를 입력해 주세요.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await (widget.searchFn ?? BggService.search)(q);
      if (!mounted) return;
      setState(() {
        _results = r;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (_loading) {
      body = const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [CircularProgressIndicator(), SizedBox(height: 12), Text('BGG에서 찾는 중… (조금 걸릴 수 있어요)')]));
    } else if (_error != null) {
      body = Center(child: Text(_error!, style: const TextStyle(color: Colors.redAccent)));
    } else if (_results == null) {
      body = const SizedBox.shrink();
    } else if (_results!.isEmpty) {
      body = const Center(child: Text('검색 결과가 없어요. 영어 이름으로도 찾아보거나 직접 입력해 주세요.'));
    } else {
      body = ListView.separated(
        itemCount: _results!.length,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (_, i) {
          final r = _results![i];
          return ListTile(
            leading: SizedBox(
              width: 48,
              height: 48,
              child: r.thumbnail == null
                  ? const Icon(Icons.casino, color: Colors.grey)
                  : Image.network(r.thumbnail!, fit: BoxFit.cover, errorBuilder: (_, _, _) => const Icon(Icons.casino, color: Colors.grey)),
            ),
            title: Text(r.name),
            subtitle: r.yearPublished != null ? Text('${r.yearPublished}년') : null,
            trailing: Text('#${r.id}', style: const TextStyle(color: Colors.grey)),
            onTap: () => Navigator.pop(context, r),
          );
        },
      );
    }
    return ToolDialogShell(
      icon: Icons.travel_explore_rounded,
      title: 'BGG(보드게임긱)에서 찾기',
      width: adminDialogWidth(context, 600),
      fixedHeight: math.min(640, MediaQuery.sizeOf(context).height - 80),
      scrollBody: false,
      children: [
            const Text('이름이 비슷한 확장판·재판이 있을 수 있어요. 목록에서 정확한 게임을 골라 주세요.', style: TextStyle(color: Colors.black54, fontSize: 13)),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _q,
                    autofocus: true,
                    decoration: toolInput(label: '게임 이름'),
                    onSubmitted: (_) => _search(),
                  ),
                ),
                const SizedBox(width: 8),
                AdminPrimaryButton(icon: Icons.search, label: '검색', onPressed: _loading ? null : _search),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(child: body),
      ],
      actions: [ToolDialogButton(label: '닫기', onPressed: () => Navigator.pop(context))],
    );
  }
}

/// geek ID로 BGG 정보·사진을 가져와 폼을 채움. 정보 조회 실패는 예외로, 사진만 실패하면 안내 문구를 돌려줌.
Future<String?> fillFormFromBgg(GameForm form, String geekId, {bool keepName = false, required VoidCallback refresh}) async {
  final info = await BggService.lookup(geekId);
  form.fillFromBgg(info, keepName: keepName);
  refresh();
  try {
    final img = await BggService.image(geekId);
    form.imageBytes = img.bytes;
    form.imageExt = img.extension;
    form.removeImage = false;
    refresh();
    return null;
  } catch (e) {
    return '게임 정보는 가져왔지만 사진은 못 가져왔어요. ($e)';
  }
}

/// 입력칸 여러 개: 넓으면 가로로 나란히, 좁으면(420 미만) 세로로 쌓음 (82차)
Widget _fieldRow(List<Widget> fields) => LayoutBuilder(builder: (context, c) {
      if (c.maxWidth >= 420) {
        return Row(children: [
          for (var i = 0; i < fields.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(child: fields[i]),
          ],
        ]);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < fields.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          fields[i],
        ],
      ]);
    });

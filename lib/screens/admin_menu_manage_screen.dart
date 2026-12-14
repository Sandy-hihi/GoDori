import 'dart:async';

import 'package:flutter/material.dart';
import 'package:boardpad/services/store_features.dart';
import 'package:boardpad/utils/menu_visibility.dart';
import 'package:boardpad/services/translate_sync.dart';
import 'admin_store_settings_screen.dart';
import 'admin_home_layout_screen.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:image_picker/image_picker.dart';
import 'package:firebase_storage/firebase_storage.dart';

import 'admin_game_manage_screen.dart'; // 💡 추가!
import 'admin_event_manage_screen.dart';
import 'admin_notice_manage_screen.dart';

import 'package:boardpad/widgets/app_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:boardpad/widgets/admin_sidebar.dart';
import 'package:boardpad/widgets/admin_busy_dialog.dart';
import 'package:boardpad/services/sold_out_schedule.dart';
import 'admin_sold_out_schedule_dialog.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/usage_meter.dart';
import 'package:boardpad/utils/menu_bulk_text.dart';
import 'package:boardpad/services/option_library.dart';
import 'admin_option_library_dialog.dart';
import 'package:boardpad/utils/menu_order.dart';
import 'package:boardpad/utils/menu_new.dart';
import 'package:boardpad/widgets/image_size_hint.dart';
import 'package:boardpad/widgets/csv_export_dialog.dart';
import 'package:boardpad/utils/menu_csv.dart';

class AdminMenuManageScreen extends StatefulWidget {
  const AdminMenuManageScreen({super.key});

  @override
  State<AdminMenuManageScreen> createState() => _AdminMenuManageScreenState();
}

class _AdminMenuManageScreenState extends State<AdminMenuManageScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _selectedCategory = '전체';

  // 100차: 구독은 화면이 처음 열릴 때 한 번만 — build 안에서 만들면 검색·카테고리를 바꿀 때마다 새로 구독해서
  //        목록이 '불러오는 중'으로 깜빡이고 스크롤이 맨 위로 감
  late final Stream<QuerySnapshot> _menuStream = StoreScope.col('menus').orderBy('timestamp').snapshots().metered();
  late final Stream<DocumentSnapshot> _categoryStream = StoreScope.col('settings').doc('categories').snapshots();

  // 354차: CSV 내려받기용 — 화면이 마지막으로 받은 메뉴·카테고리 (추가 읽기 없이 씀)
  List<Map<String, dynamic>> _lastMenus = const [];
  List<String> _lastCatList = const [];
  Map<String, dynamic> _lastCatTranslations = const {};

  // 112차: 자동 품절 시간 — 목록에 '자동 품절 중'·시간 표시 (30초마다 다시 계산)
  List<SoldOutRule> _soldOutRules = const [];
  StreamSubscription<List<SoldOutRule>>? _soldOutSub;

  // 358차: 토스 연동 여부 — 꺼진 매장에 '포스 품절' 표시가 남아 있으면(연동을 끄기 전에 따라온 값) 지울 수 있게. 모르면(null) 그대로 보임
  bool? _tossOn;

  // 382차: 메뉴 복사 · 여러 개 선택해서 복사/카테고리 옮기기
  bool _selectMode = false;
  final Set<String> _selected = {};
  List<QueryDocumentSnapshot> _lastDocs = const []; // 화면이 마지막으로 받은 메뉴 문서 (추가 읽기 없이 씀)

  @override
  void initState() {
    super.initState();
    _tossOn = StoreFeaturesService.last?.tossPos;
    if (_tossOn == null) {
      StoreFeaturesService.load().then((f) {
        if (mounted) setState(() => _tossOn = f.tossPos);
      });
    }
    _soldOutSub = SoldOutSchedule.watchTicking().listen((r) {
      if (mounted) setState(() => _soldOutRules = r);
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _soldOutSub?.cancel();
    super.dispose();
  }

  void _editCategoryDialog(
    BuildContext context,
    List<dynamic> categories,
    int index,
  ) {
    final String oldName = categories[index];
    final TextEditingController editController = TextEditingController(
      text: oldName,
    );
    // 112차: 저장 중엔 [수정 완료] 흐리게·[취소]·바깥 누르기 막고 한 번만 닫음 (100차 규칙)
    var saving = false;
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => PopScope(
          canPop: !saving,
          child: ToolDialogShell(
            icon: Icons.edit_outlined,
            title: '카테고리 수정',
            subtitle: '이름을 바꾸면 이 카테고리의 메뉴도 함께 바뀌어요.',
            width: 440,
            children: [
              TextField(controller: editController, autofocus: true, decoration: toolInput(label: '카테고리 이름')),
            ],
            actions: [
              ToolDialogButton(label: '취소', onPressed: saving ? null : () => Navigator.pop(context)),
              ToolDialogButton(
                label: saving ? '저장 중…' : '수정 완료',
                primary: true,
                onPressed: saving
                    ? null
                    : () async {
                        final newName = editController.text.trim();
                        if (newName.isNotEmpty && newName != oldName) {
                          setDialog(() => saving = true);
                          try {
                            // 1. settings/categories 목록 업데이트
                            final next = List<dynamic>.of(categories)..[index] = newName;
                            await StoreScope.col('settings')
                                .doc('categories')
                                .set({'list': next}, SetOptions(merge: true));
                            categories[index] = newName;
                            TranslateSync.kick(); // 카테고리 번역 (104차)

                            // 2. 해당 카테고리를 가진 메뉴들도 일괄 업데이트
                            final menus = await StoreScope.col('menus')
                                .where('category', isEqualTo: oldName)
                                .get();
                            final batch = FirebaseFirestore.instance.batch();
                            for (final doc in menus.docs) {
                              batch.update(doc.reference, {'category': newName});
                            }
                            await batch.commit();
                            await OptionLibrary.renameCategory(oldName, newName); // 106차: 옵션 목록의 붙는 카테고리도
                            await SoldOutSchedule.renameCategory(oldName, newName); // 112차: 자동 품절의 붙는 카테고리도
                          } catch (e) {
                            if (context.mounted) {
                              setDialog(() => saving = false);
                              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('바꾸지 못했어요: $e')));
                            }
                            return;
                          }
                        }
                        if (context.mounted) Navigator.pop(context);
                      },
              ),
            ],
          ),
        ),
      ),
    ).then((_) => editController.dispose());
  }

  // --- 1. 카테고리 관리 전용 팝업창 ---
  void _showCategoryManageDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => _CategoryManageDialog(
        onEditCategory: (cats, idx) => _editCategoryDialog(context, cats, idx),
      ),
    );
  }

  // --- 💡 메뉴 삭제 확인 팝업창 ---
  Future<void> _deleteStorageImage(String url) async {
    if (url.isEmpty) return;
    try {
      await FirebaseStorage.instance.refFromURL(url).delete();
    } catch (_) {}
  }

  void _confirmDeleteMenu(
    BuildContext context,
    String docId,
    String menuName,
    String imageUrl,
  ) {
    final messenger = ScaffoldMessenger.of(context);
    var busy = false;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dialogContext) => StatefulBuilder(
        builder: (context, setDialog) => ToolDialogShell(
          icon: Icons.delete_outline_rounded,
          title: '메뉴 삭제',
          width: 440,
          children: [
            ToolNotice(
              text: '\'$menuName\' 메뉴를 정말 삭제하시겠습니까?\n삭제된 데이터는 복구할 수 없습니다.',
              kind: ToolNoticeKind.danger,
            ),
          ],
          actions: [
            ToolDialogButton(label: '취소', onPressed: busy ? null : () => Navigator.pop(context)),
            ToolDialogButton(
              label: busy ? '지우는 중…' : '삭제하기',
              primary: true,
              // 100차: 누르면 바로 흐리게 + 다시 안 눌림. 예전엔 사진 지우는 동안 다시 누를 수 있어서
              //        '닫기'가 두 번 → 메뉴 관리 화면까지 닫혀 하얀 화면이 됨
              onPressed: busy
                  ? null
                  : () async {
                      setDialog(() => busy = true);
                      try {
                        await StoreScope.col('menus').doc(docId).delete();
                      } catch (e) {
                        if (context.mounted) {
                          setDialog(() => busy = false);
                          messenger.showSnackBar(SnackBar(content: Text('삭제하지 못했어요: $e')));
                        }
                        return;
                      }
                      // 382차: 복사한 메뉴는 사진 주소를 같이 씀 — 다른 메뉴가 쓰는 사진이면 파일은 남김
                      final sharedImage = imageUrl.isNotEmpty &&
                          _lastDocs.any((d) => d.id != docId && '${(d.data() as Map?)?['imageUrl'] ?? ''}' == imageUrl);
                      if (!sharedImage) unawaited(_deleteStorageImage(imageUrl)); // 사진은 뒤에서 지움 (기다리지 않음)
                      if (context.mounted) Navigator.pop(context);
                    },
            ),
          ],
        ),
      ),
    );
  }

  // 354차: 더보기 항목 모양 — 보드게임 관리의 더보기와 같음
  Widget _moreItem(IconData icon, String label, VoidCallback onTap) => MenuItemButton(
        onPressed: onTap,
        leadingIcon: Icon(icon, size: 20, color: kAdminAccent),
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(268, 46)),
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 14)),
          foregroundColor: const WidgetStatePropertyAll(Color(0xFF1E2B3C)),
          // 354차: 버튼 textStyle은 테마 글꼴을 덮어써서 fontFamily가 없으면 한글이 기본 글꼴에 없어 구글에서 Noto Sans KR을 늦게 받아 옴(처음 열 때 글자가 깨졌다가 바뀜) → Pretendard를 직접 지정
          textStyle: const WidgetStatePropertyAll(TextStyle(fontFamily: 'Pretendard', fontSize: 14, fontWeight: FontWeight.w600)),
          shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
          overlayColor: WidgetStatePropertyAll(kAdminAccent.withValues(alpha: 0.08)),
        ),
        child: Text(label),
      );

  // 354차: 더보기 → CSV 내려받기 — 지금 받아 둔 전체 메뉴(카테고리·검색과 상관없이). 모양 2가지: 메뉴 한 줄 / 옵션 한 줄
  void _exportCsv(BuildContext context) {
    if (_lastMenus.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('내려받을 메뉴가 아직 없어요. 목록이 불러와진 뒤에 눌러 주세요.')));
      return;
    }
    showCsvExportDialog(
      context,
      title: '메뉴 CSV 내려받기',
      subtitle: '엑셀로 열 수 있는 파일이에요. 모양과 내보낼 열을 골라 주세요.',
      fileKind: '메뉴 목록',
      layouts: menuCsvLayouts(menus: _lastMenus, categoryOrder: _lastCatList, categoryTranslations: _lastCatTranslations),
    );
  }

  // --- 💡 1. 세부 옵션 '그룹'을 만드는 보조 팝업창 ---
  // 99차: 메뉴 한꺼번에 추가 — 글 형식은 lib/utils/menu_bulk_text.dart. 같은 이름(띄어쓰기 무시) 메뉴는 건너뜀
  void _showBulkAddDialog(BuildContext context) {
    final controller = TextEditingController();
    final messenger = ScaffoldMessenger.of(context);
    var parsed = parseMenuBulkText('');
    var saving = false;
    var overwrite = false; // 113차: 같은 이름이면 덮어쓰기
    // 301차: 쓰는 법을 바로 보여 주는 예시 (누르면 입력칸에 넣어 줌)
    const example = '# 커피\n'
        '아메리카노 | 3500 | 온도*: ICE, HOT; 추가: 샷 추가+500\n'
        '카페라떼 | 4000 | 온도*: ICE, HOT\n'
        '# 디저트\n'
        '치즈케이크 | 5500\n';
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (ctx, setDialog) {
          // 미리보기: 카테고리별로 묶어서 이름·가격·옵션 수
          final byCat = <String, List<MenuBulkLine>>{};
          for (final m in parsed.menus) {
            byCat.putIfAbsent(m.category, () => []).add(m);
          }
          final canSave = !saving && parsed.menus.isNotEmpty && parsed.errors.isEmpty;
          return ToolDialogShell(
            icon: Icons.playlist_add_rounded,
            title: '메뉴 한꺼번에 추가',
            subtitle: '메뉴 여러 개를 글로 써서 한 번에 넣어요',
            width: 780,
            children: [
              const ToolPoints(items: [
                (Icons.edit_note_rounded, '한 줄에 메뉴 하나: 이름 | 가격 | 옵션  (옵션은 없어도 돼요)'),
                (Icons.folder_outlined, '"# 카테고리" 줄을 쓰면 그 아래 메뉴는 그 카테고리로 들어가요. 없는 카테고리는 새로 만들어요.'),
                (Icons.tune_rounded, '옵션은  그룹*: 선택, 선택+500; 그룹2: 선택  — * 는 필수, +숫자는 추가 금액이에요.'),
                (Icons.copy_all_rounded, '이미 같은 이름의 메뉴는 건너뛰어요. 사진은 나중에 메뉴마다 넣어 주세요.'),
              ]),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: saving
                      ? null
                      : () => setDialog(() {
                            controller.text = example;
                            parsed = parseMenuBulkText(example);
                          }),
                  icon: const Icon(Icons.lightbulb_outline_rounded, size: 18),
                  label: const Text('예시 넣어 보기', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
              const SizedBox(height: 4),
              TextField(
                controller: controller,
                readOnly: saving,
                minLines: 9,
                maxLines: 14,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 13, height: 1.5),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: const Color(0xFFF8F9FB),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: kAdminBorder)),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: kAdminBorder)),
                  focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: kAdminAccent, width: 1.5)),
                  hintText: '# 커피\n아메리카노 | 3500 | 온도*: ICE, HOT; 추가: 샷 추가+500',
                ),
                onChanged: (v) => setDialog(() => parsed = parseMenuBulkText(v)),
              ),
              const SizedBox(height: 14),
              ToolStatRow(stats: [
                ToolStat(label: '메뉴', value: '${parsed.menus.length}개'),
                ToolStat(label: '카테고리', value: '${byCat.length}개'),
                ToolStat(label: '고칠 줄', value: '${parsed.errors.length}개', color: parsed.errors.isEmpty ? kAdminOk : kAdminDanger),
              ]),
              if (parsed.errors.isNotEmpty) ...[
                const SizedBox(height: 12),
                ToolNotice(
                  kind: ToolNoticeKind.danger,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 120),
                    child: SingleChildScrollView(
                      child: Text(parsed.errors.join('\n'), style: const TextStyle(color: Color(0xFFB71C1C), fontSize: 13, height: 1.5)),
                    ),
                  ),
                ),
              ],
              // 301차: 읽은 결과 미리보기 — 올리기 전에 카테고리·가격·옵션이 맞게 읽혔는지 확인
              if (parsed.menus.isNotEmpty) ...[
                const SizedBox(height: 14),
                const ToolHeading('이렇게 읽었어요'),
                const SizedBox(height: 8),
                Container(
                  constraints: const BoxConstraints(maxHeight: 220),
                  decoration: BoxDecoration(color: const Color(0xFFF8F9FB), borderRadius: BorderRadius.circular(12), border: Border.all(color: kAdminBorder)),
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.all(12),
                    children: [
                      for (final e in byCat.entries) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 4, bottom: 4),
                          child: Text('${e.key} · ${e.value.length}개', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: kAdminAccent)),
                        ),
                        for (final m in e.value)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Row(
                              children: [
                                Expanded(child: Text(m.name, style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis)),
                                if (m.optionGroups.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 10),
                                    child: Text('옵션 ${m.optionGroups.length}개', style: const TextStyle(fontSize: 12, color: kAdminMuted)),
                                  ),
                                Text('${m.price}원', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                              ],
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              // 113차: 같은 이름(띄어쓰기 무시)이면 카테고리·가격·옵션을 글대로 바꿈 — 사진·품절·번역은 그대로
              ToolCheckTile(
                value: overwrite,
                title: '같은 이름이면 덮어쓰기',
                subtitle: '카테고리·가격·옵션을 이 글대로 바꿔요. 사진·품절·번역·토스 메뉴 연결은 그대로예요.',
                onChanged: saving ? null : (v) => setDialog(() => overwrite = v),
              ),
            ],
            actions: [
              ToolDialogButton(label: '닫기', onPressed: saving ? null : () => Navigator.pop(dialogContext)),
              ToolDialogButton(
                primary: true,
                label: saving ? '추가하는 중…' : (overwrite ? '${parsed.menus.length}개 추가·덮어쓰기' : '${parsed.menus.length}개 추가'),
                onPressed: !canSave
                    ? null
                    : () async {
                        setDialog(() => saving = true);
                        try {
                          final msg = await _bulkAddMenus(parsed.menus, overwrite: overwrite);
                          if (dialogContext.mounted) Navigator.pop(dialogContext);
                          messenger.showSnackBar(SnackBar(content: Text(msg)));
                        } catch (e) {
                          setDialog(() => saving = false);
                          messenger.showSnackBar(SnackBar(content: Text('추가하지 못했어요: $e')));
                        }
                      },
              ),
            ],
          );
        },
      ),
    );
  }

  Future<String> _bulkAddMenus(List<MenuBulkLine> lines, {bool overwrite = false}) async {
    String key(String s) => s.replaceAll(RegExp(r'\s+'), '');
    final existing = await StoreScope.col('menus').get();
    final byName = <String, DocumentReference<Map<String, dynamic>>>{};
    final catByName = <String, String>{};
    for (final d in existing.docs) {
      byName.putIfAbsent(key('${d.data()['name'] ?? ''}'), () => d.reference);
      catByName.putIfAbsent(key('${d.data()['name'] ?? ''}'), () => '${d.data()['category'] ?? ''}');
    }
    final toAdd = lines.where((l) => !byName.containsKey(key(l.name))).toList();
    // 113차: 같은 이름이면 덮어쓰기 (켰을 때만)
    final toUpdate = overwrite ? lines.where((l) => byName.containsKey(key(l.name))).toList() : <MenuBulkLine>[];
    final skipped = lines.length - toAdd.length - toUpdate.length;
    if (toAdd.isEmpty && toUpdate.isEmpty) {
      return '모두 이미 있는 메뉴라서 추가하지 않았어요. (바꾸려면 \'같은 이름이면 덮어쓰기\'를 켜 주세요)';
    }
    final catRef = StoreScope.col('settings').doc('categories');
    final cats = List<String>.from((((await catRef.get()).data() ?? const {})['list'] as List?) ?? const []);
    final newCats = [...toAdd, ...toUpdate].map((l) => l.category).where((c) => !cats.contains(c)).toSet().toList();
    for (var i = 0; i < toUpdate.length; i += 400) {
      final batch = FirebaseFirestore.instance.batch();
      for (var j = i; j < toUpdate.length && j < i + 400; j++) {
        final l = toUpdate[j];
        // 목록 옵션 복사본은 아래 syncMenus가 다시 붙임 (106차)
        batch.update(byName[key(l.name)]!, {
          'category': l.category,
          'price': l.price,
          'optionGroups': l.optionGroups,
          // 카테고리가 바뀌면 그 카테고리 맨 뒤로
          if (catByName[key(l.name)] != l.category) 'sortOrder': FieldValue.delete(),
        });
      }
      await batch.commit();
    }
    final base = DateTime.now().millisecondsSinceEpoch;
    // 1ms씩 늦춰서 붙여 넣은 순서대로 보이게 (목록은 timestamp 순)
    for (var i = 0; i < toAdd.length; i += 400) {
      final batch = FirebaseFirestore.instance.batch();
      for (var j = i; j < toAdd.length && j < i + 400; j++) {
        final l = toAdd[j];
        batch.set(StoreScope.col('menus').doc(), {
          'category': l.category,
          'name': l.name,
          'price': l.price,
          'imageUrl': '',
          'optionGroups': l.optionGroups,
          'isSoldOut': false,
          'timestamp': Timestamp.fromMillisecondsSinceEpoch(base + j),
        });
      }
      await batch.commit();
    }
    if (newCats.isNotEmpty) await catRef.set({'list': [...cats, ...newCats]}, SetOptions(merge: true)); // 번역(translations)은 남김 (104차)
    try {
      await OptionLibrary.syncMenus(); // 106차: 카테고리에 붙은 목록 옵션을 새 메뉴에도
    } catch (_) {}
    TranslateSync.kick(); // 손님 패드 자동 번역
    return '${toAdd.length}개 추가했어요.${toUpdate.isEmpty ? '' : ' ${toUpdate.length}개는 덮어썼어요.'}'
        '${skipped > 0 ? ' (이미 있는 $skipped개는 건너뜀)' : ''}'
        '${newCats.isEmpty ? '' : ' 새 카테고리: ${newCats.join(', ')}'}';
  }

  void _showAddOptionGroupDialog(
    BuildContext context,
    Function(Map<String, dynamic>) onGroupAdded,
  ) {
    final TextEditingController groupNameController = TextEditingController();
    final TextEditingController optNameController = TextEditingController();
    final TextEditingController optPriceController = TextEditingController();

    bool isRequired = false;
    int maxSelect = 1; // 106차: 한 번에 고를 수 있는 개수
    List<Map<String, dynamic>> tempOptions = [];

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setGroupState) {
            return ToolDialogShell(
              icon: Icons.tune_rounded,
              title: '옵션 카테고리 만들기',
              subtitle: '온도·사이즈처럼 손님이 고르는 옵션 묶음이에요.',
              width: 520,
              children: [
                    TextField(
                      controller: groupNameController,
                      decoration: toolInput(label: '옵션 카테고리명 (예: 온도 선택, 당도 추가)'),
                    ),
                    const SizedBox(height: 12),
                    ToolCheckTile(
                      value: isRequired,
                      title: '필수 옵션',
                      subtitle: '손님이 반드시 선택해야 해요.',
                      onChanged: (val) => setGroupState(() => isRequired = val),
                    ),
                    Row(
                      children: [
                        const SizedBox(width: 12),
                        const Text('한 번에 고를 수 있는 개수  '),
                        DropdownButton<int>(
                          value: maxSelect,
                          items: [
                            for (var n = 1; n <= 10; n++)
                              DropdownMenuItem(value: n, child: Text(n == 1 ? '1개 (하나만)' : '최대 $n개')),
                          ],
                          onChanged: (v) => setGroupState(() => maxSelect = v ?? 1),
                        ),
                      ],
                    ),
                    const Divider(height: 32),
                    const Text(
                      '세부 선택지 추가',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const Text(
                      "'기본'에 체크한 선택지는 손님 패드에서 처음부터 골라져 있어요.",
                      style: TextStyle(fontSize: 12, color: Colors.black45),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: optNameController,
                            decoration: toolInput(label: '선택지명 (예: ICE)', isDense: true),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 1,
                          child: TextField(
                            controller: optPriceController,
                            decoration: toolInput(label: '추가금(+)', isDense: true),
                            keyboardType: TextInputType.number,
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: () {
                            if (optNameController.text.isNotEmpty) {
                              setGroupState(() {
                                tempOptions.add({
                                  'name': optNameController.text.trim(),
                                  'price':
                                      int.tryParse(
                                        optPriceController.text.trim(),
                                      ) ??
                                      0,
                                });
                                optNameController.clear();
                                optPriceController.clear();
                              });
                            }
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: kAdminAccent,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          child: const Text('담기'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (tempOptions.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade100,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(
                          children: tempOptions
                              .asMap()
                              .entries
                              .map(
                                (entry) => Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        ' ✔️ ${entry.value['name']} (+${entry.value['price']}원)',
                                      ),
                                    ),
                                    // 107차: 기본 선택 (손님 패드에서 처음부터 골라져 있음)
                                    Checkbox(
                                      value: entry.value['isDefault'] == true,
                                      activeColor: kAdminAccent,
                                      visualDensity: VisualDensity.compact,
                                      onChanged: (v) => setGroupState(() {
                                        if (v == true && maxSelect == 1) {
                                          for (final o in tempOptions) {
                                            o.remove('isDefault');
                                          }
                                        }
                                        if (v == true) {
                                          entry.value['isDefault'] = true;
                                        } else {
                                          entry.value.remove('isDefault');
                                        }
                                      }),
                                    ),
                                    const Text('기본', style: TextStyle(fontSize: 12)),
                                    IconButton(
                                      icon: const Icon(
                                        Icons.remove_circle,
                                        color: Colors.redAccent,
                                        size: 16,
                                      ),
                                      onPressed: () => setGroupState(
                                        () => tempOptions.removeAt(entry.key),
                                      ),
                                    ),
                                  ],
                                ),
                              )
                              .toList(),
                        ),
                      ),
              ],
              actions: [
                ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(context)),
                ToolDialogButton(
                  label: '그룹 완성하기',
                  primary: true,
                  onPressed: () {
                    if (groupNameController.text.isEmpty || tempOptions.isEmpty) {
                      return;
                    }
                    final maxN = maxSelect.clamp(1, tempOptions.length).toInt();
                    // 기본 선택은 고를 수 있는 개수까지만 (앞에서부터) — 107차
                    var nDef = 0;
                    for (final o in tempOptions) {
                      if (o['isDefault'] == true && ++nDef > maxN) o.remove('isDefault');
                    }
                    onGroupAdded({
                      'groupName': groupNameController.text.trim(),
                      'isRequired': isRequired,
                      if (maxN > 1) 'maxSelect': maxN,
                      'options': tempOptions,
                    });
                    Navigator.pop(context);
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  // --- 💡 2. 새 메뉴 추가 & 기존 메뉴 수정 공용 팝업창 (옵션 그룹 로직 적용) ---
  void _showMenuDialog(
    BuildContext context, {
    Map<String, dynamic>? existingMenu,
    String? docId,
  }) {
    final bool isEditMode = existingMenu != null && docId != null;

    final TextEditingController nameController = TextEditingController(
      text: isEditMode ? existingMenu['name'] : '',
    );
    final TextEditingController priceController = TextEditingController(
      text: isEditMode ? existingMenu['price'].toString() : '',
    );

    // 392차: PC 포스 연동 매장(features.pcPos)에서만 보이는 칸 — 노출 범위·포스용 이름. 꺼진 매장은 이 칸을 건드리지도 않음
    final bool pcOn = StoreFeaturesService.last?.pcPos == true;
    String menuVisibility = isEditMode ? menuVisibilityOf(existingMenu) : 'both';
    final TextEditingController posNameController = TextEditingController(
      text: isEditMode && existingMenu['posName'] is String ? existingMenu['posName'] as String : '',
    );

    Uint8List? selectedImageBytes;
    String currentImageUrl = isEditMode ? (existingMenu['imageUrl'] ?? '') : '';
    bool isUploading = false;

    // 💡 단순 options 대신 optionGroups 배열을 사용하도록 변경!
    // 106차: 여기서 고치는 건 메뉴 전용 옵션만. 옵션 목록에서 온 복사본(libraryId)은 [옵션 관리]에서 고치고,
    //        이 창에서는 '이 메뉴에서 빼기'·'목록에서 붙이기'만 → 저장할 때 옵션 목록의 붙는 곳을 고치고 복사본을 다시 채움
    final List<dynamic> savedGroups = isEditMode ? (existingMenu['optionGroups'] as List? ?? const []) : const [];
    List<Map<String, dynamic>> optionGroups = [
      for (final g in savedGroups)
        if (g is Map && !isLibraryGroup(g)) Map<String, dynamic>.from(g),
    ];
    final libCopies = [for (final g in savedGroups) if (isLibraryGroup(g)) g];
    List<OptionLibGroup> optLib = [];
    final Set<String> libAdd = {};
    final Set<String> libRemove = {};
    final libFuture = OptionLibrary.load().catchError((_) => <OptionLibGroup>[]);

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) {
        String? dialogSelectedCategory;
        return FutureBuilder<DocumentSnapshot>(
          future: Future.wait<Object>([
            StoreScope.col('settings').doc('categories').get(),
            libFuture,
          ]).then((r) {
            optLib = r[1] as List<OptionLibGroup>;
            return r[0] as DocumentSnapshot;
          }),
          builder: (context, snapshot) {
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            List<String> categories = [];
            if (snapshot.data!.exists) {
              final list = snapshot.data!.get('list') as List<dynamic>? ?? [];
              categories = list.map((e) => e.toString()).toList();
            }
            if (categories.isEmpty) categories = ['기본 카테고리'];
            dialogSelectedCategory ??=
                isEditMode && categories.contains(existingMenu['category'])
                ? existingMenu['category']
                : categories.first;

            return StatefulBuilder(
              builder: (context, setState) {
                // 106차: 이 메뉴에 들어가는 목록 옵션 (카테고리를 바꾸면 바로 바뀜)
                final menuKey = docId ?? '__new__';
                final cat = dialogSelectedCategory ?? '';
                bool libOnFor(OptionLibGroup g) =>
                    !libRemove.contains(g.id) && (libAdd.contains(g.id) || g.attachedTo(menuKey, cat));
                final libOn = [for (final g in optLib) if (libOnFor(g)) g];
                final libOff = [for (final g in optLib) if (!libOnFor(g)) g];
                Future<void> pickImage() async {
                  final ImagePicker picker = ImagePicker();
                  final XFile? image = await picker.pickImage(
                    source: ImageSource.gallery,
                    maxWidth: 600,
                    maxHeight: 600,
                    imageQuality: 70,
                  );
                  if (image != null) {
                    final bytes = await image.readAsBytes();
                    setState(() => selectedImageBytes = bytes);
                  }
                }

                return ToolDialogShell(
                  icon: Icons.restaurant_menu,
                  title: isEditMode ? '메뉴 수정' : '새 음식 메뉴 추가',
                  width: 540,
                  children: [
                          GestureDetector(
                            onTap: pickImage,
                            child: Container(
                              width: 120,
                              height: 120,
                              decoration: BoxDecoration(
                                color: Colors.grey.shade200,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              clipBehavior: Clip.hardEdge,
                              child: selectedImageBytes != null
                                  ? Image.memory(
                                      selectedImageBytes!,
                                      fit: BoxFit.cover,
                                    )
                                  : (currentImageUrl.isNotEmpty
                                        ? AppNetworkImage(
                                            imageUrl: currentImageUrl,
                                            fit: BoxFit.cover,
                                            errorWidget: (c, u, e) =>
                                                const Icon(
                                                  Icons.fastfood,
                                                  color: Colors.grey,
                                                ),
                                          )
                                        : const Column(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              Icon(
                                                Icons.add_a_photo,
                                                color: Colors.grey,
                                                size: 32,
                                              ),
                                              SizedBox(height: 8),
                                              Text(
                                                '사진 등록',
                                                style: TextStyle(
                                                  color: Colors.grey,
                                                ),
                                              ),
                                            ],
                                          )),
                            ),
                          ),
                          // 228차: 권장 사진 크기
                          const SizedBox(height: 6),
                          const ImageSizeHint(ImageSizes.menu),
                          const SizedBox(height: 18),
                          DropdownButtonFormField<String>(
                            initialValue: dialogSelectedCategory,
                            decoration: toolInput(label: '카테고리'),
                            items: categories
                                .map(
                                  (e) => DropdownMenuItem(
                                    value: e,
                                    child: Text(e),
                                  ),
                                )
                                .toList(),
                            onChanged: (value) =>
                                setState(() => dialogSelectedCategory = value!),
                          ),
                          const SizedBox(height: 16),
                          TextField(
                            controller: nameController,
                            decoration: toolInput(label: '메뉴 이름'),
                          ),
                          const SizedBox(height: 16),
                          TextField(
                            controller: priceController,
                            decoration: toolInput(label: '기본 가격 (원)'),
                            keyboardType: TextInputType.number,
                          ),
                          if (pcOn) ...[
                            const SizedBox(height: 16),
                            DropdownButtonFormField<String>(
                              initialValue: menuVisibility,
                              decoration: toolInput(label: '노출 범위'),
                              items: const [
                                DropdownMenuItem(value: 'both', child: Text('패드·포스 둘 다 (기본)')),
                                DropdownMenuItem(value: 'pos', child: Text('포스에만 (손님 패드·폰에 안 보임)')),
                                DropdownMenuItem(value: 'pad', child: Text('패드에만 (포스 목록에 안 나옴)')),
                              ],
                              onChanged: (value) => setState(() => menuVisibility = value ?? 'both'),
                            ),
                            const SizedBox(height: 16),
                            TextField(
                              controller: posNameController,
                              decoration: toolInput(label: '포스용 이름 (영수증·주방주문서, 비우면 메뉴 이름)'),
                            ),
                          ],
                          const SizedBox(height: 24),
                          const Divider(height: 1),
                          const SizedBox(height: 16),

                          // 💡 그룹화된 세부 옵션 관리 영역
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                '옵션 카테고리 설정',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                ),
                              ),
                              OutlinedButton.icon(
                                onPressed: () {
                                  // 💡 버튼을 누르면 새로운 보조 팝업창이 열림
                                  _showAddOptionGroupDialog(context, (
                                    newGroup,
                                  ) {
                                    setState(() => optionGroups.add(newGroup));
                                  });
                                },
                                icon: const Icon(
                                  Icons.add_circle_outline,
                                  size: 18,
                                ),
                                label: const Text('새 옵션 그룹 추가'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          if (optionGroups.isNotEmpty)
                            Column(
                              children: optionGroups.asMap().entries.map((
                                entry,
                              ) {
                                int idx = entry.key;
                                var group = entry.value;
                                return Card(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  child: Padding(
                                    padding: const EdgeInsets.all(12.0),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.spaceBetween,
                                          children: [
                                            Text(
                                              '${group['groupName']} ${group['isRequired'] ? "(필수)" : "(선택)"}'
                                              '${(int.tryParse('${group['maxSelect'] ?? 1}') ?? 1) > 1 ? ' · 최대 ${group['maxSelect']}개' : ''}',
                                              style: const TextStyle(
                                                fontWeight: FontWeight.bold,
                                                color: Colors.blueAccent,
                                              ),
                                            ),
                                            IconButton(
                                              icon: const Icon(
                                                Icons.delete_outline,
                                                color: Colors.redAccent,
                                                size: 20,
                                              ),
                                              padding: EdgeInsets.zero,
                                              constraints:
                                                  const BoxConstraints(),
                                              onPressed: () => setState(
                                                () =>
                                                    optionGroups.removeAt(idx),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        // 113차: 선택지를 누르면 품절을 켜고 끔 (메뉴 전용 옵션 — 손님 패드에서 흐리게·못 고름)
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 4,
                                          children:
                                              (group['options']
                                                      as List<dynamic>)
                                                  .map(
                                                    (opt) => Tooltip(
                                                      message: opt['soldOut'] == true ? '눌러서 다시 팔기' : '눌러서 품절',
                                                      child: FilterChip(
                                                        label: Text(
                                                          '${opt['name']} (+${opt['price']}원)${opt['isDefault'] == true ? ' · 기본' : ''}'
                                                          '${opt['soldOut'] == true ? ' · 품절' : ''}',
                                                          style: TextStyle(
                                                            fontSize: 12,
                                                            color: opt['soldOut'] == true ? Colors.red : null,
                                                          ),
                                                        ),
                                                        selected: opt['soldOut'] == true,
                                                        showCheckmark: false,
                                                        selectedColor: Colors.red.shade50,
                                                        backgroundColor: Colors.grey.shade100,
                                                        onSelected: (v) => setState(() {
                                                          if (v) {
                                                            opt['soldOut'] = true;
                                                          } else {
                                                            opt.remove('soldOut');
                                                          }
                                                        }),
                                                      ),
                                                    ),
                                                  )
                                                  .toList(),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),

                          // 106차: 옵션 목록에서 오는 옵션 (잠금 — [옵션 관리]에서 고침)
                          const SizedBox(height: 16),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                '옵션 목록에서 오는 옵션',
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                              ),
                              PopupMenuButton<String>(
                                enabled: libOff.isNotEmpty,
                                tooltip: '옵션 목록에서 붙이기',
                                itemBuilder: (_) => [
                                  for (final g in libOff)
                                    PopupMenuItem(value: g.id, child: Text('${g.name}${g.isRequired ? ' (필수)' : ''}')),
                                ],
                                onSelected: (id) => setState(() {
                                  libRemove.remove(id);
                                  for (final g in optLib) {
                                    if (g.id == id && !g.attachedTo(menuKey, cat)) libAdd.add(id);
                                  }
                                }),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                                    Icon(Icons.playlist_add, size: 18, color: libOff.isEmpty ? Colors.black26 : kAdminAccent),
                                    const SizedBox(width: 4),
                                    Text('목록에서 붙이기',
                                        style: TextStyle(color: libOff.isEmpty ? Colors.black26 : kAdminAccent, fontWeight: FontWeight.bold)),
                                  ]),
                                ),
                              ),
                            ],
                          ),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              optLib.isEmpty
                                  ? '옵션 목록이 비어 있어요. 메뉴 관리 위 [옵션 관리]에서 만들 수 있어요.'
                                  : '내용은 [옵션 관리]에서 고쳐요. 여기서는 이 메뉴에서 빼거나 붙이기만 해요.',
                              style: const TextStyle(color: Colors.black45, fontSize: 12),
                            ),
                          ),
                          const SizedBox(height: 8),
                          for (final g in libOn)
                            Card(
                              color: Colors.grey.shade50,
                              margin: const EdgeInsets.only(bottom: 8),
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(children: [
                                      const Icon(Icons.lock_outline, size: 16, color: Colors.black38),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          '${g.name} ${g.isRequired ? "(필수)" : "(선택)"}${g.maxSelect > 1 ? ' · 최대 ${g.maxSelect}개' : ''}',
                                          style: const TextStyle(fontWeight: FontWeight.bold, color: kAdminAccent),
                                        ),
                                      ),
                                      TextButton(
                                        onPressed: () => setState(() {
                                          libAdd.remove(g.id);
                                          if (g.attachedTo(menuKey, cat)) libRemove.add(g.id);
                                        }),
                                        child: const Text('이 메뉴에서 빼기', style: TextStyle(color: Colors.redAccent)),
                                      ),
                                    ]),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 4,
                                      children: [
                                        for (final o in g.options)
                                          Chip(
                                            label: Text(
                                              '${o.name} (+${o.price}원)${o.isDefault ? ' · 기본' : ''}${o.soldOut ? ' · 품절' : ''}',
                                              style: TextStyle(fontSize: 12, color: o.soldOut ? Colors.red : null),
                                            ),
                                            backgroundColor: Colors.white,
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                  ],
                  actions: [
                    ToolDialogButton(
                      label: '취소',
                      onPressed: isUploading ? null : () => Navigator.pop(context),
                    ),
                    ToolDialogButton(
                      label: isUploading ? '저장 중…' : (isEditMode ? '수정하기' : '추가하기'),
                      primary: true,
                      onPressed: isUploading
                          ? null
                          : () async {
                              final name = nameController.text.trim();
                              final priceText = priceController.text.trim();
                              if (name.isEmpty || priceText.isEmpty) return;

                              setState(() => isUploading = true);
                              String finalImageUrl = currentImageUrl;
                              try {
                                if (selectedImageBytes != null) {
                                  final storageRef = StoreScope.storage.child(
                                        'menu_images/${DateTime.now().millisecondsSinceEpoch}.jpg',
                                      );
                                  final uploadTask = await storageRef.putData(
                                    selectedImageBytes!,
                                    SettableMetadata(contentType: 'image/jpeg'), // Storage 보안 규칙이 이미지 형식을 확인함
                                  );
                                  finalImageUrl = await uploadTask.ref
                                      .getDownloadURL();
                                }
                                // 106차: 새 메뉴도 ID를 먼저 정해 옵션 목록의 붙는 곳(menuIds·excludeMenuIds)에 씀
                                final menuRef = isEditMode
                                    ? StoreScope.col('menus').doc(docId)
                                    : StoreScope.col('menus').doc();
                                final category = dialogSelectedCategory!;
                                final lib = libAdd.isEmpty && libRemove.isEmpty
                                    ? await OptionLibrary.load()
                                    : await OptionLibrary.updateMembership(menuRef.id, category, add: libAdd, remove: libRemove);
                                final menuData = {
                                  'category': category,
                                  'name': name,
                                  'price': int.tryParse(priceText) ?? 0,
                                  'imageUrl': finalImageUrl,
                                  // 메뉴 전용 옵션(앞) + 옵션 목록 복사본(뒤)
                                  'optionGroups': menuGroupsWithLibrary(
                                    menuId: menuRef.id,
                                    category: category,
                                    current: [...optionGroups, ...libCopies],
                                    groups: lib,
                                  ),
                                };

                                // 392차: 값이 기본(둘 다·이름 비움)이면 칸을 아예 안 둠 — 예전 메뉴와 똑같은 모양
                                if (pcOn) {
                                  final posName = posNameController.text.trim();
                                  if (menuVisibility != 'both') {
                                    menuData['visibility'] = menuVisibility;
                                  } else if (isEditMode) {
                                    menuData['visibility'] = FieldValue.delete();
                                  }
                                  if (posName.isNotEmpty) {
                                    menuData['posName'] = posName;
                                  } else if (isEditMode) {
                                    menuData['posName'] = FieldValue.delete();
                                  }
                                }
                                if (isEditMode) {
                                  // 다른 카테고리로 옮기면 그 카테고리 맨 뒤로 (예전 카테고리의 순서 번호는 버림)
                                  if (existingMenu['category'] != category) {
                                    menuData['sortOrder'] = FieldValue.delete();
                                  }
                                  await menuRef.update(menuData);
                                } else {
                                  menuData['isSoldOut'] = false;
                                  menuData['timestamp'] =
                                      FieldValue.serverTimestamp();
                                  // 266차: 하나씩 새로 등록한 메뉴는 30일 동안 NEW + 손님 패드 맨 위 '신메뉴'
                                  //   (목록의 NEW 버튼으로 끌 수 있음. 포스 가져오기·한꺼번에 추가는 켜지 않음)
                                  menuData['newSince'] =
                                      FieldValue.serverTimestamp();
                                  await menuRef.set(menuData);
                                }
                                TranslateSync.kick(); // 83차: 손님 패드 자동 번역 (메뉴 이름·옵션)
                                if (context.mounted) {
                                  Navigator.pop(context);
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        isEditMode ? '수정되었습니다.' : '등록되었습니다.',
                                      ),
                                    ),
                                  );
                                }
                              } catch (e) {
                                debugPrint('Error: \$e');
                                setState(() => isUploading = false);
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text('저장에 실패했습니다. 다시 시도해주세요.'),
                                      backgroundColor: Colors.red,
                                    ),
                                  );
                                }
                              }
                            },
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  // ── 107차: 카테고리 고르기 (넓은 화면 = 왼쪽 세로 목록, 좁은 화면 = 드롭다운) ──
  int _countOf(String cat, Map<String, int> counts, int total) => cat == '전체' ? total : (counts[cat] ?? 0);

  // 카테고리 안 메뉴 순서 저장 — 그 카테고리 메뉴 전부에 0,1,2… 번호를 다시 매김 (바뀐 것만 씀)
  Future<void> _reorderMenus(BuildContext context, List<QueryDocumentSnapshot> menus, int from, int to) async {
    if (to == from) return; // onReorderItem은 옮긴 뒤 자리를 줌 (빼고 난 목록 기준)
    final list = [...menus];
    list.insert(to, list.removeAt(from));
    // 화면은 따로 안 바꿈 — 일괄 쓰기를 보내는 순간 Firestore가 구독에 새 순서를 바로 넣어 줌
    try {
      final batch = FirebaseFirestore.instance.batch();
      var n = 0;
      for (var i = 0; i < list.length; i++) {
        if ((list[i].data() as Map?)?['sortOrder'] != i) {
          batch.update(list[i].reference, {'sortOrder': i});
          n++;
        }
      }
      if (n > 0) await batch.commit();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('메뉴 순서를 저장하지 못했어요: $e')),
        );
      }
    }
  }

  // ── 382차: 메뉴 복사 · 카테고리 한꺼번에 옮기기 ──
  // 복사 = 같은 내용의 새 메뉴를 고른 카테고리에 하나 더 만듦 (이름 뒤에 ' (복사)'). 원본과는 따로 움직임(가격·품절 등).
  // 복사하지 않는 값: 번역(이름이 달라 서버가 다시 번역) · NEW 표시 · 순서 번호 · 품절·포스 품절. 토스 포스 연결(메뉴 ID 기준)은 따라가지 않음.
  static const _copyDropKeys = {'translations', 'timestamp', 'newSince', 'sortOrder', 'isSoldOut', 'posSoldOut', 'posSoldOutOptions'};

  // 카테고리 고르는 목록 — [카테고리 관리] 순서 + 목록에 없지만 메뉴가 쓰는 카테고리(가나다)
  List<String> _pickCategories() {
    final extra = {
      for (final m in _lastMenus)
        if ('${m['category'] ?? ''}'.isNotEmpty && !_lastCatList.contains('${m['category']}')) '${m['category']}',
    }.toList()
      ..sort();
    return [..._lastCatList, ...extra];
  }

  // 고른 메뉴 문서 — 화면에 보이는 순서(카테고리 순서 → 카테고리 안 순서)
  List<QueryDocumentSnapshot> _selectedDocsSorted() {
    final order = _pickCategories();
    int ci(Object? c) {
      final i = order.indexOf('${c ?? ''}');
      return i < 0 ? 1 << 30 : i;
    }

    final docs = [for (final d in _lastDocs) if (_selected.contains(d.id) && d.data() is Map) d];
    docs.sort((a, b) {
      final ma = a.data() as Map<String, dynamic>, mb = b.data() as Map<String, dynamic>;
      final c = ci(ma['category']).compareTo(ci(mb['category']));
      return c != 0 ? c : compareMenuOrder(ma, mb);
    });
    return docs;
  }

  Widget _selectBar(BuildContext context, List<QueryDocumentSnapshot> visible) {
    final allOn = visible.isNotEmpty && visible.every((d) => _selected.contains(d.id));
    final n = _selected.length;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: const BoxDecoration(color: Color(0xFFF1F4F8), border: Border(bottom: BorderSide(color: kAdminBorder))),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 6,
        children: [
          Checkbox(
            value: allOn,
            activeColor: kAdminAccent,
            onChanged: visible.isEmpty
                ? null
                : (_) => setState(() {
                      if (allOn) {
                        _selected.removeAll(visible.map((d) => d.id));
                      } else {
                        _selected.addAll(visible.map((d) => d.id));
                      }
                    }),
          ),
          Text('지금 보이는 ${visible.length}개 전체 선택', style: const TextStyle(fontSize: 13)),
          const SizedBox(width: 4),
          Text('선택 $n개', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
          OutlinedButton.icon(
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: const Text('복사'),
            onPressed: n == 0 ? null : () => _showCopyDialog(context),
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.drive_file_move_outlined, size: 18),
            label: const Text('카테고리 옮기기'),
            onPressed: n == 0 ? null : () => _showMoveDialog(context),
          ),
        ],
      ),
    );
  }

  String _copyName(String name, String category, Set<String> taken) {
    final base = name.replaceFirst(RegExp(r'\s*\(복사( \d+)?\)$'), '').trim();
    var n = '$base (복사)';
    var i = 2;
    while (taken.contains('$category\u0000$n')) {
      n = '$base (복사 $i)';
      i++;
    }
    taken.add('$category\u0000$n');
    return n;
  }

  Future<int> _copyMenus(List<QueryDocumentSnapshot> docs, List<String> targets) async {
    final lib = await OptionLibrary.load(); // 읽기 1번 — 공통 옵션을 옮겨 갈 카테고리 기준으로 다시 붙임
    final taken = {for (final m in _lastMenus) '${m['category'] ?? ''}\u0000${m['name'] ?? ''}'};
    final base = DateTime.now().millisecondsSinceEpoch;
    final writes = <MapEntry<DocumentReference<Map<String, dynamic>>, Map<String, dynamic>>>[];
    for (final cat in targets) {
      for (final d in docs) {
        final src = Map<String, dynamic>.from(d.data() as Map);
        final ref = StoreScope.col('menus').doc();
        final data = <String, dynamic>{
          for (final e in src.entries)
            if (!_copyDropKeys.contains(e.key)) e.key: e.value,
        };
        data['category'] = cat;
        data['name'] = _copyName('${src['name'] ?? ''}', cat, taken);
        data['optionGroups'] = menuGroupsWithLibrary(
          menuId: ref.id,
          category: cat,
          current: (src['optionGroups'] as List?) ?? const [],
          groups: lib,
        );
        data['isSoldOut'] = false;
        // 1ms씩 늦춰서 고른 순서대로 그 카테고리 맨 뒤에 (순서 번호는 비움)
        data['timestamp'] = Timestamp.fromMillisecondsSinceEpoch(base + writes.length);
        writes.add(MapEntry(ref, data));
      }
    }
    for (var i = 0; i < writes.length; i += 400) {
      final batch = FirebaseFirestore.instance.batch();
      for (final w in writes.skip(i).take(400)) {
        batch.set(w.key, w.value);
      }
      await batch.commit();
    }
    return writes.length;
  }

  Future<int> _moveMenus(List<QueryDocumentSnapshot> docs, String target) async {
    final lib = await OptionLibrary.load();
    final changes = <DocumentReference, Map<String, dynamic>>{};
    for (final d in docs) {
      final m = d.data() as Map<String, dynamic>;
      if ('${m['category'] ?? ''}' == target) continue;
      final cur = (m['optionGroups'] as List?) ?? const [];
      final next = menuGroupsWithLibrary(menuId: d.id, category: target, current: cur, groups: lib);
      changes[d.reference] = {
        'category': target,
        'sortOrder': FieldValue.delete(), // 옮긴 카테고리 맨 뒤로 (메뉴 수정 창에서 옮길 때와 같음)
        if (!sameJson(cur, next)) 'optionGroups': next,
      };
    }
    final refs = changes.keys.toList();
    for (var i = 0; i < refs.length; i += 400) {
      final batch = FirebaseFirestore.instance.batch();
      for (final r in refs.skip(i).take(400)) {
        batch.update(r, changes[r]!);
      }
      await batch.commit();
    }
    return refs.length;
  }

  void _showCopyDialog(BuildContext context, {bool single = false}) {
    final docs = _selectedDocsSorted();
    final messenger = ScaffoldMessenger.of(context);
    if (docs.isEmpty) {
      messenger.showSnackBar(const SnackBar(content: Text('복사할 메뉴를 먼저 골라 주세요.')));
      return;
    }
    final cats = _pickCategories();
    final picked = <String>{};
    var busy = false;
    final first = '${(docs.first.data() as Map)['name'] ?? ''}';
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialog) {
          final makes = docs.length * picked.length;
          return ToolDialogShell(
            icon: Icons.copy_rounded,
            title: single ? '메뉴 복사' : '메뉴 ${docs.length}개 복사',
            subtitle: single ? first : null,
            width: 480,
            children: [
              ToolNotice(
                text: '복사한 메뉴는 이름 뒤에 \' (복사)\'가 붙고, 고른 카테고리 맨 뒤에 새로 생겨요. '
                    '사진·가격·옵션·재고 연결은 그대로 가져오고, 원본과는 따로 움직여요(가격을 바꾸거나 품절 처리해도 서로 영향이 없어요). '
                    '공통 옵션(옵션 관리)은 복사해 넣는 카테고리 기준으로 다시 붙어요.',
              ),
              if (_tossOn == true) ...[
                const SizedBox(height: 8),
                const ToolNotice(
                  kind: ToolNoticeKind.warn,
                  text: '토스 포스 연결은 복사되지 않아요. 복사한 메뉴는 포스에 이름으로만 보내지니, 포스에 연결이 필요하면 토스 포스 화면에서 따로 연결해 주세요.',
                ),
              ],
              const SizedBox(height: 14),
              const ToolFieldLabel('복사해 넣을 카테고리 (여러 개 고를 수 있어요)'),
              for (final c in cats)
                ToolCheckTile(
                  value: picked.contains(c),
                  title: c,
                  onChanged: busy ? null : (v) => setDialog(() => v ? picked.add(c) : picked.remove(c)),
                ),
            ],
            actions: [
              ToolDialogButton(label: '취소', onPressed: busy ? null : () => Navigator.pop(context)),
              ToolDialogButton(
                label: busy ? '복사하는 중…' : (makes == 0 ? '복사하기' : '복사하기 ($makes개 만들기)'),
                primary: true,
                onPressed: busy || picked.isEmpty
                    ? null
                    : () async {
                        setDialog(() => busy = true);
                        try {
                          final n = await _copyMenus(docs, [for (final c in cats) if (picked.contains(c)) c]);
                          TranslateSync.kick(); // 새 이름 자동 번역
                          if (context.mounted) Navigator.pop(context);
                          if (mounted) {
                            setState(() {
                              _selected.clear();
                              _selectMode = false;
                            });
                          }
                          messenger.showSnackBar(SnackBar(content: Text('$n개를 복사했어요. 이름 뒤 (복사)는 메뉴 수정에서 지우거나 바꿔 주세요.')));
                        } catch (e) {
                          if (context.mounted) setDialog(() => busy = false);
                          messenger.showSnackBar(SnackBar(content: Text('복사하지 못했어요: $e')));
                        }
                      },
              ),
            ],
          );
        },
      ),
    );
  }

  void _showMoveDialog(BuildContext context) {
    final docs = _selectedDocsSorted();
    final messenger = ScaffoldMessenger.of(context);
    if (docs.isEmpty) {
      messenger.showSnackBar(const SnackBar(content: Text('옮길 메뉴를 먼저 골라 주세요.')));
      return;
    }
    final cats = _pickCategories();
    String? target;
    var busy = false;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialog) {
          final moving = target == null ? 0 : docs.where((d) => '${(d.data() as Map)['category'] ?? ''}' != target).length;
          return ToolDialogShell(
            icon: Icons.drive_file_move_outlined,
            title: '메뉴 ${docs.length}개 카테고리 옮기기',
            width: 480,
            children: [
              const ToolNotice(
                text: '고른 카테고리로 옮겨요(복사가 아니라 이동). 옮긴 메뉴는 그 카테고리 맨 뒤로 가요. '
                    '토스 포스 연결·재고 연결·가격은 그대로예요. 공통 옵션(옵션 관리)은 옮겨 간 카테고리 기준으로 다시 붙어요.',
              ),
              const SizedBox(height: 14),
              const ToolFieldLabel('옮겨 갈 카테고리'),
              for (final c in cats)
                ToolCheckTile(
                  value: target == c,
                  title: c,
                  onChanged: busy ? null : (v) => setDialog(() => target = v ? c : null),
                ),
              if (target != null && moving < docs.length) ...[
                const SizedBox(height: 8),
                Text('이미 \'$target\'에 있는 ${docs.length - moving}개는 그대로 둬요.', style: const TextStyle(fontSize: 12, color: Colors.black54)),
              ],
            ],
            actions: [
              ToolDialogButton(label: '취소', onPressed: busy ? null : () => Navigator.pop(context)),
              ToolDialogButton(
                label: busy ? '옮기는 중…' : (moving == 0 ? '옮기기' : '옮기기 ($moving개)'),
                primary: true,
                onPressed: busy || target == null || moving == 0
                    ? null
                    : () async {
                        setDialog(() => busy = true);
                        try {
                          final n = await _moveMenus(docs, target!);
                          if (context.mounted) Navigator.pop(context);
                          if (mounted) {
                            setState(() {
                              _selected.clear();
                              _selectMode = false;
                            });
                          }
                          messenger.showSnackBar(SnackBar(content: Text('$n개를 \'$target\'(으)로 옮겼어요.')));
                        } catch (e) {
                          if (context.mounted) setDialog(() => busy = false);
                          messenger.showSnackBar(SnackBar(content: Text('옮기지 못했어요: $e')));
                        }
                      },
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _categoryPanel(List<String> cats, Map<String, int> counts, int total) {
    return Container(
      width: 210,
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          for (final cat in cats) _categoryTile(cat, _countOf(cat, counts, total)),
        ],
      ),
    );
  }

  Widget _categoryTile(String cat, int n) {
    final on = _selectedCategory == cat;
    return Material(
      color: on ? kAdminAccent : Colors.transparent,
      child: InkWell(
        onTap: () => setState(() => _selectedCategory = cat),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          child: Row(children: [
            Expanded(
              child: Text(
                cat,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  color: on ? Colors.white : Colors.black87,
                  fontWeight: on ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '$n',
              style: TextStyle(fontSize: 13, color: on ? Colors.white70 : (n == 0 ? Colors.black26 : Colors.black45)),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _categoryDropdown(List<String> cats, Map<String, int> counts, int total) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          isExpanded: true,
          value: _selectedCategory,
          items: [
            for (final c in cats) DropdownMenuItem(value: c, child: Text('$c  ${_countOf(c, counts, total)}')),
          ],
          onChanged: (v) => setState(() => _selectedCategory = v ?? '전체'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 폰 세로처럼 좁으면 여백·머리줄·메뉴 줄을 줄임 (81차)
    final bool narrow = MediaQuery.sizeOf(context).width < 700;
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F8),
      body: Row(
        children: [
          AdminSidebar(
            currentScreen: 'menu',
            onNavigate: (screen) {
              final targets = <String, Widget>{
                'store': const AdminStoreSettingsScreen(),
                'home': const AdminHomeLayoutScreen(),
                'game': const AdminGameManageScreen(),
                'event': const AdminEventManageScreen(),
                'notice': const AdminNoticeManageScreen(),
              };
              final target = targets[screen];
              if (target != null) {
                Navigator.pushReplacement(
                  context,
                  PageRouteBuilder(
                    pageBuilder: (_, _, _) => target,
                    transitionDuration: Duration.zero,
                    reverseTransitionDuration: Duration.zero,
                  ),
                );
              }
            },
          ),
          Expanded(
            child: Padding(
              padding: adminPagePadding(context),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 299차: 모든 관리자 탭 공통 제목 줄 — 검색칸은 제목과 떨어뜨리고, 보조 버튼은 한 묶음, 대표 버튼은 남색
                  AdminPageHeader(
                    icon: Icons.restaurant_menu_rounded,
                    title: '음식 메뉴 관리',
                    actionsBesideFrom: 1320,
                    actions: [
                      AdminSearchField(
                        controller: _searchController,
                        hint: '메뉴 이름 또는 카테고리 검색',
                        onChanged: (val) => setState(() => _searchQuery = val),
                        onClear: () => setState(() {
                          _searchController.clear();
                          _searchQuery = '';
                        }),
                      ),
                      AdminToolGroup(children: [
                        AdminToolButton(icon: Icons.category_outlined, label: '카테고리 관리', onPressed: () => _showCategoryManageDialog(context)),
                        // 106차: 옵션 목록 (토스 포스처럼 옵션을 따로 만들어 카테고리·메뉴에 붙임)
                        AdminToolButton(icon: Icons.tune, label: '옵션 관리', onPressed: () => OptionLibraryDialog.open(context)),
                        // 112차: 특정 시간 자동 품절 (주방 마감 등)
                        AdminToolButton(icon: Icons.schedule, label: '자동 품절', onPressed: () => SoldOutScheduleDialog.open(context)),
                        // 382차: 여러 메뉴를 골라 복사하거나 카테고리를 한꺼번에 옮김
                        AdminToolButton(
                          icon: _selectMode ? Icons.close_rounded : Icons.checklist_rounded,
                          label: _selectMode ? '선택 끝내기' : '여러 개 선택',
                          onPressed: () => setState(() {
                            _selectMode = !_selectMode;
                            _selected.clear();
                          }),
                        ),
                        // 354차: 한꺼번에 추가 + CSV 내려받기를 더보기로 묶음 (보드게임 관리 더보기와 같은 모양)
                        MenuAnchor(
                          alignmentOffset: const Offset(0, 8),
                          style: MenuStyle(
                            backgroundColor: const WidgetStatePropertyAll(Colors.white),
                            surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
                            elevation: const WidgetStatePropertyAll(8),
                            shadowColor: const WidgetStatePropertyAll(Colors.black26),
                            padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 8, horizontal: 6)),
                            minimumSize: const WidgetStatePropertyAll(Size(280, 0)),
                            shape: WidgetStatePropertyAll(RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: const BorderSide(color: kAdminBorder),
                            )),
                          ),
                          menuChildren: [
                            _moreItem(Icons.playlist_add, '한꺼번에 추가', () => _showBulkAddDialog(context)),
                            _moreItem(Icons.download_rounded, 'CSV 내려받기', () => _exportCsv(context)),
                          ],
                          builder: (context, controller, child) => AdminToolButton(
                            icon: Icons.more_horiz,
                            label: '더보기',
                            onPressed: () {
                              if (controller.isOpen) {
                                controller.close();
                              } else {
                                controller.open();
                              }
                            },
                          ),
                        ),
                      ]),
                      AdminPrimaryButton(icon: Icons.add, label: '새 메뉴 추가', onPressed: () => _showMenuDialog(context)),
                    ],
                  ),
                  const SizedBox(height: 22),
                  // 107차: 카테고리 = 옆으로 늘어선 칩 → 왼쪽 세로 목록(메뉴 개수) — 카테고리가 많아도 아래로 스크롤.
                  //        좁은 화면은 드롭다운. 순서는 [카테고리 관리] 순서, 목록에 없는 카테고리의 메뉴는 뒤에 가나다순
                  Expanded(
                    child: StreamBuilder<DocumentSnapshot>(
                    stream: _categoryStream,
                    builder: (context, catSnap) {
                      final List<String> catList =
                          (catSnap.hasData && catSnap.data!.exists)
                          ? List<String>.from(
                              (catSnap.data!.data() as Map? ?? {})['list'] ??
                                  [],
                            )
                          : [];
                      _lastCatList = catList;
                      Object? catTr;
                      if (catSnap.hasData && catSnap.data!.exists) {
                        final catData = catSnap.data!.data();
                        if (catData is Map) catTr = catData['translations'];
                      }
                      _lastCatTranslations = catTr is Map ? Map<String, dynamic>.from(catTr) : const {};
                      return StreamBuilder<QuerySnapshot>(
                        stream: _menuStream,
                        builder: (context, snapshot) {
                          _lastMenus = [
                            for (final d in snapshot.data?.docs ?? const <QueryDocumentSnapshot>[])
                              if (d.data() is Map) Map<String, dynamic>.from(d.data() as Map),
                          ];
                          _lastDocs = [...(snapshot.data?.docs ?? const <QueryDocumentSnapshot>[])];
                          final counts = <String, int>{};
                          for (final d in snapshot.data?.docs ?? const <QueryDocumentSnapshot>[]) {
                            final c = '${(d.data() as Map?)?['category'] ?? ''}';
                            counts[c] = (counts[c] ?? 0) + 1;
                          }
                          final extra = counts.keys.where((c) => c.isNotEmpty && !catList.contains(c)).toList()..sort();
                          final allCats = ['전체', ...catList, ...extra];
                          if (!allCats.contains(_selectedCategory)) {
                            _selectedCategory = '전체';
                          }
                          final total = snapshot.data?.docs.length ?? 0;
                          final list = Material(
                      // 91차: 흰 Container → Material — 안의 ListTile 눌림 효과가 보이게 (콘솔 'ListTile background color or ink splashes may be invisible')
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      clipBehavior: Clip.antiAlias,
                      child: Builder(
                        builder: (context) {
                          if (snapshot.connectionState ==
                              ConnectionState.waiting) {
                            return const Center(
                              child: CircularProgressIndicator(),
                            );
                          }
                          final allMenus = snapshot.data?.docs ?? [];
                          final menus = allMenus.where((doc) {
                            final m = doc.data() as Map<String, dynamic>;
                            final name = (m['name'] ?? '')
                                .toString()
                                .toLowerCase();
                            final category = (m['category'] ?? '').toString();
                            final q = _searchQuery.toLowerCase();
                            final matchesSearch =
                                _searchQuery.isEmpty ||
                                name.contains(q) ||
                                category.toLowerCase().contains(q);
                            final matchesCat =
                                _selectedCategory == '전체' ||
                                category == _selectedCategory;
                            return matchesSearch && matchesCat;
                          }).toList();
                          // 카테고리 관리 순서 → 카테고리 안은 메뉴 순서(sortOrder) — 손님 패드와 같은 순서
                          final catIndex = {for (var i = 0; i < allCats.length; i++) allCats[i]: i};
                          menus.sort((a, b) {
                            final ma = a.data() as Map<String, dynamic>, mb = b.data() as Map<String, dynamic>;
                            final c = (catIndex['${ma['category'] ?? ''}'] ?? 1 << 30)
                                .compareTo(catIndex['${mb['category'] ?? ''}'] ?? 1 << 30);
                            return c != 0 ? c : compareMenuOrder(ma, mb);
                          });
                          // 카테고리 하나를 골랐고 검색 중이 아닐 때만 끌어서 순서 바꾸기
                          final canReorder = !_selectMode && _selectedCategory != '전체' && _searchQuery.isEmpty && menus.length > 1;
                          if (menus.isEmpty) {
                            return const Center(
                              child: Text(
                                '해당하는 메뉴가 없습니다.',
                                style: TextStyle(color: Colors.grey),
                              ),
                            );
                          }

                          Widget menuTileBase(int index) {
                              final doc = menus[index];
                              final menu = doc.data() as Map<String, dynamic>;
                              final options =
                                  menu['optionGroups'] as List<dynamic>? ?? [];
                              // 112차: 자동 품절 — 붙은 규칙·지금 걸린 규칙
                              final autoRules = SoldOutSchedule.rulesFor(
                                  _soldOutRules, doc.id, (menu['category'] ?? '').toString());
                              final autoNow = SoldOutSchedule.activeFor(
                                  autoRules, doc.id, (menu['category'] ?? '').toString(), DateTime.now());
                              final manualSoldOut = menu['isSoldOut'] == true;
                              final posSoldOut = menu['posSoldOut'] == true; // 113차: 토스 포스에서 품절 (서버가 1분마다 따라 씀)
                              // 358차: 토스 연동이 꺼졌는데 남아 있는 포스 품절 표시 — 손님은 계속 못 시키고 서버도 막으므로 여기서 지울 수 있게
                              final posOptsLeft = menu['posSoldOutOptions'] is List && (menu['posSoldOutOptions'] as List).isNotEmpty;
                              final posStale = _tossOn == false && (posSoldOut || posOptsLeft);

                              return ListTile(
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: narrow ? 12 : 24,
                                  vertical: narrow ? 4 : 12,
                                ),
                                // 좁은 화면: 사진·"판매중" 글자 빼고 이름·가격·스위치·버튼만
                                leading: narrow ? null : ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    width: 56,
                                    height: 56,
                                    color: Colors.grey.shade200,
                                    child:
                                        (menu['imageUrl'] != null &&
                                            menu['imageUrl']
                                                .toString()
                                                .isNotEmpty)
                                        ? AppNetworkImage(
                                            imageUrl: menu['imageUrl'],
                                            fit: BoxFit.cover,
                                            errorWidget: (c, u, e) =>
                                                const Icon(
                                                  Icons.fastfood,
                                                  color: Colors.grey,
                                                ),
                                          )
                                        : const Icon(
                                            Icons.fastfood,
                                            color: Colors.grey,
                                          ),
                                  ),
                                ),
                                title: Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        menu['name'] ?? '',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: narrow ? 16 : 18,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                    // 266차: NEW 표시 중인 메뉴 (남은 날)
                                    if (isNewMenu(menu)) ...[
                                      const SizedBox(width: 8),
                                      Tooltip(
                                        message: '손님 패드에 NEW 배지와 맨 위 \'신메뉴\'로 보여요. ${newMenuDaysLeft(menu)}일 뒤 자동으로 꺼져요.',
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF2459A8),
                                            borderRadius: BorderRadius.circular(12),
                                          ),
                                          child: Text(
                                            narrow ? 'NEW' : 'NEW · ${newMenuDaysLeft(menu)}일 남음',
                                            style: const TextStyle(fontSize: 12, color: Colors.white, fontWeight: FontWeight.bold),
                                          ),
                                        ),
                                      ),
                                    ],
                                    if (options.isNotEmpty && !narrow) ...[
                                      const SizedBox(width: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.blue.shade50,
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                        child: Text(
                                          '옵션 ${options.length}개',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: Colors.blue,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                subtitle: Text.rich(
                                  TextSpan(children: [
                                    TextSpan(text: '${menu['category']} | ${menu['price']}원'),
                                    for (final r in autoRules.where((r) => r.enabled))
                                      TextSpan(
                                        text: '  ⏰ ${r.timeLabel}${r.days.isEmpty ? '' : ' (${r.daysLabel})'}',
                                        style: TextStyle(
                                          color: identical(r, autoNow) ? Colors.orange.shade800 : Colors.black45,
                                          fontSize: 12,
                                        ),
                                      ),
                                    // 120차: 포스에서 품절인 옵션 선택지 (서버가 1분마다 따라 씀)
                                    if (posOptsLeft)
                                      TextSpan(
                                        text: '  포스 품절: ${(menu['posSoldOutOptions'] as List).map((k) => k.toString().replaceFirst('|', ' ')).join(', ')}${posStale ? ' (연동 꺼짐 — 남은 표시)' : ''}',
                                        style: TextStyle(color: posStale ? Colors.orange.shade800 : Colors.red, fontSize: 12),
                                      ),
                                  ]),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (posStale)
                                      Tooltip(
                                        message: '토스 POS 연동이 꺼져 있는데 포스 품절 표시가 남아 있어요. 지우면 다시 주문받을 수 있어요.',
                                        child: TextButton(
                                          onPressed: () => StoreScope.col('menus')
                                              .doc(doc.id)
                                              .update({'posSoldOut': false, 'posSoldOutOptions': <String>[]})
                                              .catchError((Object e) {
                                            if (context.mounted) {
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                SnackBar(content: Text('포스 품절 표시를 지우지 못했어요: $e')),
                                              );
                                            }
                                          }),
                                          child: const Text('포스 품절 지우기'),
                                        ),
                                      ),
                                    Switch(
                                      value: !(menu['isSoldOut'] ?? false),
                                      // 매장별 경로(stores/{매장}/menus)에 저장 — 예전 맨 위 menus는 규칙상 막혀 있음(70차)
                                      onChanged: (val) => StoreScope.col('menus')
                                          .doc(doc.id)
                                          .update({'isSoldOut': !val})
                                          .catchError((Object e) {
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            SnackBar(content: Text('품절 상태를 바꾸지 못했어요: $e')),
                                          );
                                        }
                                      }),
                                      activeTrackColor: kAdminAccent,
                                    ),
                                    if (!narrow) ...[
                                      Text(
                                          manualSoldOut
                                              ? '품절'
                                              : posSoldOut
                                                  ? (posStale ? '포스 품절(남은 표시)' : '포스 품절')
                                                  : autoNow != null
                                                      ? '자동 품절'
                                                      : '판매중',
                                          style: TextStyle(
                                            color: manualSoldOut || (posSoldOut && !posStale)
                                                ? Colors.red
                                                : posSoldOut
                                                    ? Colors.orange.shade800
                                                : autoNow != null
                                                    ? Colors.orange.shade800
                                                    : Colors.black87,
                                            fontWeight: FontWeight.bold,
                                          ),
                                      ),
                                      const SizedBox(width: 24),
                                    ],
                                    // 266차: NEW(신메뉴) 켜고 끄기 — 켜면 오늘부터 30일
                                    IconButton(
                                      tooltip: isNewMenu(menu)
                                          ? 'NEW 끄기 (손님 패드 \'신메뉴\'에서 빠짐)'
                                          : 'NEW 켜기 (오늘부터 30일 동안 손님 패드 맨 위 \'신메뉴\'에 보임)',
                                      icon: Icon(
                                        isNewMenu(menu) ? Icons.fiber_new : Icons.fiber_new_outlined,
                                        color: isNewMenu(menu) ? const Color(0xFF2459A8) : Colors.black26,
                                        size: 30,
                                      ),
                                      onPressed: () => StoreScope.col('menus')
                                          .doc(doc.id)
                                          .update({
                                            'newSince': isNewMenu(menu)
                                                ? FieldValue.delete()
                                                : FieldValue.serverTimestamp(),
                                          })
                                          .catchError((Object e) {
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            SnackBar(content: Text('NEW 표시를 바꾸지 못했어요: $e')),
                                          );
                                        }
                                      }),
                                    ),
                                    // 382차: 이 메뉴 하나 복사 (카테고리 고르는 창)
                                    IconButton(
                                      tooltip: '복사해서 다른 카테고리에도 넣기',
                                      icon: const Icon(Icons.copy_rounded, color: Colors.black54),
                                      onPressed: () {
                                        _selected
                                          ..clear()
                                          ..add(doc.id);
                                        _showCopyDialog(context, single: true);
                                      },
                                    ),
                                    IconButton(
                                      icon: const Icon(
                                        Icons.edit,
                                        color: Colors.blue,
                                      ),
                                      onPressed: () => _showMenuDialog(
                                        context,
                                        existingMenu: menu,
                                        docId: doc.id,
                                      ),
                                    ),
                                    IconButton(
                                      icon: const Icon(
                                        Icons.delete,
                                        color: Colors.redAccent,
                                      ),
                                      onPressed: () {
                                        // 💡 바로 지우지 않고 팝업창을 먼저 띄움
                                        _confirmDeleteMenu(
                                          context,
                                          doc.id,
                                          menu['name'] ?? '이 메뉴',
                                          (menu['imageUrl'] ?? '').toString(),
                                        );
                                      },
                                    ),
                                  ],
                                ),
                              );
                          }

                          Widget menuTile(int index) {
                            final base = menuTileBase(index);
                            if (!_selectMode) return base;
                            // 382차: 선택 중엔 줄 전체가 체크 칸 — 안의 수정·삭제·품절 스위치는 눌리지 않게 막음
                            final id = menus[index].id;
                            final on = _selected.contains(id);
                            void toggle() => setState(() => on ? _selected.remove(id) : _selected.add(id));
                            return InkWell(
                              onTap: toggle,
                              child: Container(
                                color: on ? kAdminAccent.withValues(alpha: 0.07) : null,
                                child: Row(children: [
                                  Padding(
                                    padding: const EdgeInsets.only(left: 8),
                                    child: Checkbox(value: on, onChanged: (_) => toggle(), activeColor: kAdminAccent),
                                  ),
                                  Expanded(child: IgnorePointer(child: base)),
                                ]),
                              ),
                            );
                          }

                          if (!canReorder) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (_selectMode) _selectBar(context, menus),
                                if (_selectedCategory == '전체' && _searchQuery.isEmpty && !narrow)
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
                                    child: Text(
                                      '왼쪽에서 카테고리를 고르면 메뉴를 끌어서 손님 패드에 보이는 순서를 바꿀 수 있어요.',
                                      style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                                    ),
                                  ),
                                Expanded(
                                  child: ListView.separated(
                                    itemCount: menus.length,
                                    separatorBuilder: (context, index) => const Divider(height: 1),
                                    itemBuilder: (context, index) => menuTile(index),
                                  ),
                                ),
                              ],
                            );
                          }
                          // 왼쪽 손잡이(⋮⋮)를 끌어서 순서 바꾸기 — 바로 저장, 손님 패드에도 같은 순서
                          return ReorderableListView.builder(
                            buildDefaultDragHandles: false,
                            itemCount: menus.length,
                            onReorderItem: (from, to) => _reorderMenus(context, menus, from, to),
                            itemBuilder: (context, index) => Column(
                              key: ValueKey(menus[index].id),
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(children: [
                                  ReorderableDragStartListener(
                                    index: index,
                                    child: MouseRegion(
                                      cursor: SystemMouseCursors.grab,
                                      child: Padding(
                                        padding: EdgeInsets.only(left: narrow ? 4 : 12),
                                        child: Tooltip(
                                          message: '끌어서 순서 바꾸기',
                                          child: Icon(Icons.drag_indicator, color: Colors.grey.shade500),
                                        ),
                                      ),
                                    ),
                                  ),
                                  Expanded(child: menuTile(index)),
                                ]),
                                if (index < menus.length - 1) const Divider(height: 1),
                              ],
                            ),
                          );
                        },
                      ),
                          );
                          if (narrow) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _categoryDropdown(allCats, counts, total),
                                const SizedBox(height: 12),
                                Expanded(child: list),
                              ],
                            );
                          }
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _categoryPanel(allCats, counts, total),
                              const SizedBox(width: 16),
                              Expanded(child: list),
                            ],
                          );
                        },
                      );
                    },
                  ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── 카테고리 관리 다이얼로그 전용 위젯 (컨트롤러·구독 lifecycle 보장) ─────────
// 301차: ⋮⋮ 손잡이를 잡고 끌어서 순서 바꾸기 — 놓는 순간 바로 보이고(서버 응답을 기다리지 않음) 새 순서만 저장.
//        이 순서대로 관리자 웹 카테고리 칩·손님 패드 메뉴 탭이 나옴
class _CategoryManageDialog extends StatefulWidget {
  final void Function(List<dynamic> categories, int index) onEditCategory;

  const _CategoryManageDialog({required this.onEditCategory});

  @override
  State<_CategoryManageDialog> createState() => _CategoryManageDialogState();
}

class _CategoryManageDialogState extends State<_CategoryManageDialog> {
  final TextEditingController _newCategoryController = TextEditingController();
  // 구독은 한 번만 (100차 메뉴 목록과 같은 이유 — build마다 새로 만들면 깜빡임)
  late final Stream<DocumentSnapshot> _stream = StoreScope.col('settings').doc('categories').snapshots();
  List<dynamic>? _local; // 끌어서 바꾼 직후의 순서 (서버에서 새 순서가 오면 비움)

  Future<void> _reorder(List<dynamic> categories, int oldIndex, int newIndex) async {
    if (newIndex > oldIndex) newIndex -= 1;
    if (newIndex == oldIndex) return;
    final list = List<dynamic>.from(categories);
    final item = list.removeAt(oldIndex);
    list.insert(newIndex, item);
    setState(() => _local = list);
    try {
      await StoreScope.col('settings').doc('categories').set({'list': list}, SetOptions(merge: true)); // 순서만 — 번역 유지 (104차)
    } catch (e) {
      if (mounted) {
        setState(() => _local = null);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('순서를 바꾸지 못했어요: $e')));
      }
    }
  }

  Future<void> _add(List<dynamic> categories) async {
    final text = _newCategoryController.text.trim();
    if (text.isEmpty) return;
    if (categories.contains(text)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('이미 있는 카테고리예요.')));
      return;
    }
    final next = [...categories, text];
    await StoreScope.col('settings').doc('categories').set({'list': next}, SetOptions(merge: true));
    TranslateSync.kick(); // 카테고리 번역 (104차)
    _newCategoryController.clear();
  }

  @override
  void dispose() {
    _newCategoryController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot>(
      stream: _stream,
      builder: (context, snapshot) {
        List<dynamic> server = [];
        if (snapshot.hasData && snapshot.data!.exists) {
          server = List<dynamic>.from((snapshot.data!.data() as Map? ?? {})['list'] ?? []);
        }
        // 서버 순서가 내가 끈 순서와 같아지면 서버 것을 따름
        if (_local != null && _local.toString() == server.toString()) _local = null;
        final categories = _local ?? server;
        return ToolDialogShell(
          icon: Icons.category_outlined,
          title: '카테고리 관리',
          subtitle: '손님 패드 메뉴 탭과 관리자 웹 카테고리 칩이 이 순서로 나와요',
          width: 520,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _newCategoryController,
                    onSubmitted: (_) => _add(categories),
                    decoration: InputDecoration(
                      labelText: '새 카테고리 이름',
                      isDense: true,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: () => _add(categories),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('추가', style: TextStyle(fontWeight: FontWeight.w800)),
                  style: FilledButton.styleFrom(
                    backgroundColor: kAdminAccent,
                    minimumSize: const Size(0, 46),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (snapshot.connectionState == ConnectionState.waiting)
              const Center(child: Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator()))
            else if (categories.isEmpty)
              const ToolNotice(text: '등록된 카테고리가 없어요. 위에서 이름을 쓰고 [추가]를 눌러 주세요.')
            else ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('카테고리 ${categories.length}개 · 왼쪽 ⋮⋮ 손잡이를 잡고 끌어서 순서를 바꿔요',
                    style: const TextStyle(fontSize: 12, color: kAdminMuted)),
              ),
              ReorderableListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                itemCount: categories.length,
                onReorder: (o, n) => _reorder(categories, o, n),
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
                itemBuilder: (context, index) {
                  final cat = '${categories[index]}';
                  return Padding(
                    key: ValueKey('cat-$cat'),
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8F9FB),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: kAdminBorder),
                      ),
                      child: Row(
                        children: [
                          ReorderableDragStartListener(
                            index: index,
                            child: const MouseRegion(
                              cursor: SystemMouseCursors.grab,
                              child: Padding(
                                padding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                child: Icon(Icons.drag_indicator_rounded, color: kAdminMuted),
                              ),
                            ),
                          ),
                          Container(
                            width: 26,
                            height: 26,
                            alignment: Alignment.center,
                            decoration: const BoxDecoration(color: kAdminAccent, shape: BoxShape.circle),
                            child: Text('${index + 1}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12)),
                          ),
                          const SizedBox(width: 12),
                          Expanded(child: Text(cat, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15), overflow: TextOverflow.ellipsis)),
                          IconButton(
                            tooltip: '이름 바꾸기',
                            icon: const Icon(Icons.edit_outlined, color: kAdminInfo, size: 20),
                            onPressed: () => widget.onEditCategory(categories, index),
                          ),
                          IconButton(
                            tooltip: '지우기',
                            icon: const Icon(Icons.delete_outline_rounded, color: kAdminDanger, size: 20),
                            // 112차: 확인 창을 거쳐 지움 — 지우는 동안 버튼 잠금 (100차 규칙)
                            onPressed: () => showBusyConfirm(
                              context,
                              title: '카테고리 삭제',
                              message: "'$cat' 카테고리를 목록에서 지울까요?\n"
                                  '이 카테고리의 메뉴는 지워지지 않지만, 다른 카테고리로 옮기기 전까지 손님 패드에 안 보여요.',
                              errorText: '지우지 못했어요',
                              action: () async {
                                final next = List<dynamic>.of(categories)..removeAt(index);
                                await StoreScope.col('settings').doc('categories').set({'list': next}, SetOptions(merge: true));
                                TranslateSync.kick(); // 카테고리 번역 (104차)
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ],
          ],
          actions: [ToolDialogButton(label: '닫기', onPressed: () => Navigator.pop(context))],
        );
      },
    );
  }
}

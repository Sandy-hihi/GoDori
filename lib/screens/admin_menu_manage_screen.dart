import 'dart:async';

import 'package:flutter/material.dart';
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
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/usage_meter.dart';
import 'package:boardpad/utils/menu_bulk_text.dart';
import 'package:boardpad/services/option_library.dart';
import 'admin_option_library_dialog.dart';
import 'package:boardpad/utils/menu_order.dart';
import 'package:boardpad/utils/menu_new.dart';
import 'package:boardpad/widgets/image_size_hint.dart';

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

  // 112차: 자동 품절 시간 — 목록에 '자동 품절 중'·시간 표시 (30초마다 다시 계산)
  List<SoldOutRule> _soldOutRules = const [];
  StreamSubscription<List<SoldOutRule>>? _soldOutSub;

  @override
  void initState() {
    super.initState();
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
          child: AlertDialog(
            title: const Text('카테고리 수정'),
            content: TextField(
              controller: editController,
              decoration: const InputDecoration(border: OutlineInputBorder()),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(context),
                child: const Text('취소'),
              ),
              ElevatedButton(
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
                style: busyButtonStyle(kAdminAccent),
                child: const Text('수정 완료'),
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
        builder: (context, setDialog) => AlertDialog(
          title: const Text(
            '메뉴 삭제',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: Colors.redAccent,
            ),
          ),
          content: Text('\'$menuName\' 메뉴를 정말 삭제하시겠습니까?\n삭제된 데이터는 복구할 수 없습니다.'),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(context),
              child: const Text(
                '취소',
                style: TextStyle(color: Colors.grey, fontSize: 16),
              ),
            ),
            ElevatedButton(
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
                      unawaited(_deleteStorageImage(imageUrl)); // 사진은 뒤에서 지움 (기다리지 않음)
                      if (context.mounted) Navigator.pop(context);
                    },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.redAccent,
                foregroundColor: Colors.white,
                disabledBackgroundColor: Colors.redAccent.withValues(alpha: 0.45),
                disabledForegroundColor: Colors.white.withValues(alpha: 0.85),
              ),
              child: const Text(
                '삭제하기',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      ),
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
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          title: const Text('메뉴 한꺼번에 추가'),
          content: SizedBox(
            width: 760,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '한 줄에 메뉴 하나:  이름 | 가격 | 옵션\n'
                  '"# 카테고리" 줄 아래 메뉴는 그 카테고리로 들어가요. 옵션은  그룹*: 선택, 선택+500; 그룹2: 선택  (* = 필수)\n'
                  '이미 같은 이름의 메뉴가 있으면 건너뛰어요(아래에서 덮어쓰기를 켤 수 있어요). 사진은 나중에 메뉴마다 넣어 주세요.',
                  style: TextStyle(color: Colors.black54, height: 1.5, fontSize: 13),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  minLines: 12,
                  maxLines: 18,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    hintText: '# 커피\n아메리카노 | 3500 | 온도*: ICE, HOT; 추가: 샷 추가+500',
                  ),
                  onChanged: (v) => setDialog(() => parsed = parseMenuBulkText(v)),
                ),
                const SizedBox(height: 8),
                Text(
                  '메뉴 ${parsed.menus.length}개'
                  '${parsed.menus.isEmpty ? '' : ' · 카테고리 ${parsed.menus.map((m) => m.category).toSet().length}개'}'
                  '${parsed.errors.isEmpty ? '' : ' · 고칠 줄 ${parsed.errors.length}개'}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                // 113차: 같은 이름(띄어쓰기 무시)이면 카테고리·가격·옵션을 글대로 바꿈 — 사진·품절·번역은 그대로
                CheckboxListTile(
                  value: overwrite,
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  activeColor: kAdminAccent,
                  title: const Text('같은 이름이면 덮어쓰기', style: TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: const Text('카테고리·가격·옵션을 이 글대로 바꿔요. 사진·품절·번역·토스 메뉴 연결은 그대로예요.'),
                  onChanged: saving ? null : (v) => setDialog(() => overwrite = v ?? false),
                ),
                if (parsed.errors.isNotEmpty)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 110),
                    child: SingleChildScrollView(
                      child: Text(parsed.errors.join('\n'), style: const TextStyle(color: Colors.red, fontSize: 13)),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(dialogContext),
              child: const Text('닫기', style: TextStyle(color: Colors.grey, fontSize: 16)),
            ),
            ElevatedButton(
              onPressed: saving || parsed.menus.isEmpty || parsed.errors.isNotEmpty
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
              // 처리 중엔 글자는 그대로, 버튼만 흐리게 (100차) — 113차에 고침
              style: busyButtonStyle(kAdminAccent),
              child: Text(overwrite ? '${parsed.menus.length}개 추가·덮어쓰기' : '${parsed.menus.length}개 추가'),
            ),
          ],
        ),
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
            return AlertDialog(
              title: const Text(
                '옵션 카테고리 만들기',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              content: SizedBox(
                width: 400,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: groupNameController,
                      decoration: const InputDecoration(
                        labelText: '옵션 카테고리명 (예: 온도 선택, 당도 추가)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Checkbox(
                          value: isRequired,
                          onChanged: (val) =>
                              setGroupState(() => isRequired = val ?? false),
                          activeColor: kAdminAccent,
                        ),
                        const Text(
                          '손님이 반드시 선택해야 하는 필수 옵션입니다.',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ],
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
                            decoration: const InputDecoration(
                              labelText: '선택지명 (예: ICE)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 1,
                          child: TextField(
                            controller: optPriceController,
                            decoration: const InputDecoration(
                              labelText: '추가금(+)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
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
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('취소', style: TextStyle(color: Colors.grey)),
                ),
                ElevatedButton(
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
                  style: ElevatedButton.styleFrom(
                    backgroundColor: kAdminAccent,
                    foregroundColor: Colors.white,
                  ),
                  child: const Text(
                    '그룹 완성하기',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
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

                return AlertDialog(
                  title: Text(
                    isEditMode ? '메뉴 수정' : '새 음식 메뉴 추가',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  content: SingleChildScrollView(
                    child: SizedBox(
                      width: 450,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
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
                            decoration: const InputDecoration(
                              labelText: '카테고리',
                              border: OutlineInputBorder(),
                            ),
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
                            decoration: const InputDecoration(
                              labelText: '메뉴 이름',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 16),
                          TextField(
                            controller: priceController,
                            decoration: const InputDecoration(
                              labelText: '기본 가격 (원)',
                              border: OutlineInputBorder(),
                            ),
                            keyboardType: TextInputType.number,
                          ),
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
                      ),
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: isUploading
                          ? null
                          : () => Navigator.pop(context),
                      child: const Text(
                        '취소',
                        style: TextStyle(color: Colors.grey, fontSize: 16),
                      ),
                    ),
                    ElevatedButton(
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
                      style: ElevatedButton.styleFrom(
                        backgroundColor: kAdminAccent,
                        foregroundColor: Colors.white,
                      ),
                      child: isUploading
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                color: Colors.white,
                                strokeWidth: 2,
                              ),
                            )
                          : Text(
                              isEditMode ? '수정하기' : '추가하기',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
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
              padding: EdgeInsets.all(narrow ? 16.0 : 32.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 넓으면 한 줄, 좁으면 자동 줄바꿈 (Wrap)
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    runSpacing: 12,
                    children: [
                      Text(
                        '음식 메뉴 관리',
                        style: TextStyle(
                          fontSize: narrow ? 24 : 32,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Wrap(
                        spacing: 0,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          SizedBox(
                            width: narrow ? 240 : 260,
                            height: 44,
                            child: TextField(
                              controller: _searchController,
                              decoration: InputDecoration(
                                hintText: '메뉴 이름 또는 카테고리 검색',
                                prefixIcon: const Icon(
                                  Icons.search,
                                  color: Colors.grey,
                                  size: 20,
                                ),
                                suffixIcon: _searchQuery.isNotEmpty
                                    ? IconButton(
                                        icon: const Icon(
                                          Icons.clear,
                                          color: Colors.grey,
                                          size: 18,
                                        ),
                                        onPressed: () => setState(() {
                                          _searchController.clear();
                                          _searchQuery = '';
                                        }),
                                      )
                                    : null,
                                filled: true,
                                fillColor: Colors.white,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: BorderSide(
                                    color: Colors.grey.shade300,
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: BorderSide(
                                    color: Colors.grey.shade300,
                                  ),
                                ),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 0,
                                ),
                              ),
                              onChanged: (val) =>
                                  setState(() => _searchQuery = val),
                            ),
                          ),
                          const SizedBox(width: 12),
                          // 💡 카테고리 관리 버튼 추가!
                          OutlinedButton.icon(
                            onPressed: () => _showCategoryManageDialog(context),
                            icon: const Icon(
                              Icons.category,
                              color: kAdminAccent,
                            ),
                            label: const Text(
                              '카테고리 관리',
                              style: TextStyle(
                                color: kAdminAccent,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(
                                color: kAdminAccent,
                                width: 2,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 16,
                              ),
                            ),
                          ),
                          const SizedBox(width: 16),
                          // 106차: 옵션 목록 (토스 포스처럼 옵션을 따로 만들어 카테고리·메뉴에 붙임)
                          OutlinedButton.icon(
                            onPressed: () => OptionLibraryDialog.open(context),
                            icon: const Icon(Icons.tune, color: kAdminAccent),
                            label: const Text(
                              '옵션 관리',
                              style: TextStyle(color: kAdminAccent, fontWeight: FontWeight.bold),
                            ),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: kAdminAccent, width: 2),
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                            ),
                          ),
                          const SizedBox(width: 16),
                          // 112차: 특정 시간 자동 품절 (주방 마감 등)
                          OutlinedButton.icon(
                            onPressed: () => SoldOutScheduleDialog.open(context),
                            icon: const Icon(Icons.schedule, color: kAdminAccent),
                            label: const Text(
                              '자동 품절',
                              style: TextStyle(color: kAdminAccent, fontWeight: FontWeight.bold),
                            ),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: kAdminAccent, width: 2),
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                            ),
                          ),
                          const SizedBox(width: 16),
                          OutlinedButton.icon(
                            onPressed: () => _showBulkAddDialog(context),
                            icon: const Icon(Icons.playlist_add, color: kAdminAccent),
                            label: const Text(
                              '한꺼번에 추가',
                              style: TextStyle(color: kAdminAccent, fontWeight: FontWeight.bold),
                            ),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: kAdminAccent, width: 2),
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                            ),
                          ),
                          const SizedBox(width: 16),
                          ElevatedButton.icon(
                            onPressed: () => _showMenuDialog(context),
                            icon: const Icon(Icons.add),
                            label: const Text(
                              '새 메뉴 추가',
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: kAdminAccent,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                                vertical: 16,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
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
                      return StreamBuilder<QuerySnapshot>(
                        stream: _menuStream,
                        builder: (context, snapshot) {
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
                          final canReorder = _selectedCategory != '전체' && _searchQuery.isEmpty && menus.length > 1;
                          if (menus.isEmpty) {
                            return const Center(
                              child: Text(
                                '해당하는 메뉴가 없습니다.',
                                style: TextStyle(color: Colors.grey),
                              ),
                            );
                          }

                          Widget menuTile(int index) {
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
                                    if (menu['posSoldOutOptions'] is List && (menu['posSoldOutOptions'] as List).isNotEmpty)
                                      TextSpan(
                                        text: '  포스 품절: ${(menu['posSoldOutOptions'] as List).map((k) => k.toString().replaceFirst('|', ' ')).join(', ')}',
                                        style: const TextStyle(color: Colors.red, fontSize: 12),
                                      ),
                                  ]),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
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
                                                  ? '포스 품절'
                                                  : autoNow != null
                                                      ? '자동 품절'
                                                      : '판매중',
                                          style: TextStyle(
                                            color: manualSoldOut || posSoldOut
                                                ? Colors.red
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

                          if (!canReorder) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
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
class _CategoryManageDialog extends StatefulWidget {
  final void Function(List<dynamic> categories, int index) onEditCategory;

  const _CategoryManageDialog({required this.onEditCategory});

  @override
  State<_CategoryManageDialog> createState() => _CategoryManageDialogState();
}

class _CategoryManageDialogState extends State<_CategoryManageDialog> {
  final TextEditingController _newCategoryController = TextEditingController();
  // 구독은 한 번만 (100차 메뉴 목록과 같은 이유 — build마다 새로 만들면 화살표를 누를 때마다 깜빡임)
  late final Stream<DocumentSnapshot> _stream = StoreScope.col('settings').doc('categories').snapshots();
  bool _moving = false; // 저장 중엔 화살표를 흐리게(연달아 눌러 순서가 꼬이지 않게)

  Future<void> _move(List<dynamic> categories, int index, int delta) async {
    final to = index + delta;
    if (to < 0 || to >= categories.length) return;
    final list = List<dynamic>.from(categories);
    final item = list.removeAt(index);
    list.insert(to, item);
    setState(() => _moving = true);
    try {
      await StoreScope.col('settings').doc('categories').set({'list': list}, SetOptions(merge: true)); // 순서만 — 번역 유지 (104차)
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('순서를 바꾸지 못했어요: $e')));
    } finally {
      if (mounted) setState(() => _moving = false);
    }
  }

  @override
  void dispose() {
    _newCategoryController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text(
        '카테고리 관리',
        style: TextStyle(fontWeight: FontWeight.bold),
      ),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            StreamBuilder<DocumentSnapshot>(
              stream: _stream,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const CircularProgressIndicator();
                }

                List<dynamic> categories = [];
                if (snapshot.hasData && snapshot.data!.exists) {
                  categories = List<dynamic>.from(
                    (snapshot.data!.data() as Map? ?? {})['list'] ?? [],
                  );
                }

                return Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _newCategoryController,
                            decoration: const InputDecoration(
                              labelText: '새 카테고리명',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: () async {
                            final text = _newCategoryController.text.trim();
                            if (text.isNotEmpty && !categories.contains(text)) {
                              categories.add(text);
                              await StoreScope.col('settings')
                                  .doc('categories')
                                  .set({'list': categories}, SetOptions(merge: true));
                              TranslateSync.kick(); // 카테고리 번역 (104차)
                              _newCategoryController.clear();
                            }
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: kAdminAccent,
                            foregroundColor: Colors.white,
                          ),
                          child: const Text('추가'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    categories.isEmpty
                        ? const Text(
                            '등록된 카테고리가 없습니다.',
                            style: TextStyle(color: Colors.grey),
                          )
                        : Container(
                            constraints: const BoxConstraints(maxHeight: 300),
                            decoration: BoxDecoration(
                              border: Border.all(color: Colors.grey.shade300),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: ListView.separated(
                              shrinkWrap: true,
                              itemCount: categories.length,
                              separatorBuilder: (_, _) =>
                                  const Divider(height: 1),
                              itemBuilder: (context, index) {
                                final cat = categories[index];
                                return ListTile(
                                  title: Text(cat),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      // 101차: 순서 바꾸기 — 이 순서대로 관리자 웹 카테고리 칩·손님 패드 메뉴 탭이 나옴
                                      IconButton(
                                        tooltip: '위로',
                                        icon: const Icon(Icons.arrow_upward, size: 20),
                                        color: kAdminAccent,
                                        onPressed: _moving || index == 0 ? null : () => _move(categories, index, -1),
                                      ),
                                      IconButton(
                                        tooltip: '아래로',
                                        icon: const Icon(Icons.arrow_downward, size: 20),
                                        color: kAdminAccent,
                                        onPressed: _moving || index == categories.length - 1
                                            ? null
                                            : () => _move(categories, index, 1),
                                      ),
                                      IconButton(
                                        icon: const Icon(
                                          Icons.edit,
                                          color: Colors.blue,
                                        ),
                                        onPressed: () => widget.onEditCategory(
                                          categories,
                                          index,
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(
                                          Icons.delete,
                                          color: Colors.redAccent,
                                        ),
                                        // 112차: 확인 창을 거쳐 지움 — 지우는 동안 버튼 잠금 (100차 규칙)
                                        onPressed: () => showBusyConfirm(
                                          context,
                                          title: '카테고리 삭제',
                                          message: "'$cat' 카테고리를 목록에서 지울까요?\n"
                                              '이 카테고리의 메뉴는 지워지지 않지만, 다른 카테고리로 옮기기 전까지 손님 패드에 안 보여요.',
                                          errorText: '지우지 못했어요',
                                          action: () async {
                                            final next = List<dynamic>.of(categories)..removeAt(index);
                                            await StoreScope.col('settings')
                                                .doc('categories')
                                                .set({'list': next}, SetOptions(merge: true));
                                            TranslateSync.kick(); // 카테고리 번역 (104차)
                                          },
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text(
            '닫기',
            style: TextStyle(color: Colors.grey, fontSize: 16),
          ),
        ),
      ],
    );
  }
}

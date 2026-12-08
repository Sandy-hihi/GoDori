import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';
import 'dart:typed_data';

import 'package:boardpad/services/translate_sync.dart';
import 'package:flutter/material.dart';
import 'admin_store_settings_screen.dart';
import 'admin_home_layout_screen.dart';
import 'package:image_picker/image_picker.dart';
import 'package:firebase_storage/firebase_storage.dart';

import 'admin_menu_manage_screen.dart';
import 'admin_game_manage_screen.dart';
import 'admin_event_manage_screen.dart';

import 'package:boardpad/widgets/app_network_image.dart';
import 'package:boardpad/widgets/admin_sidebar.dart';
import 'package:boardpad/widgets/admin_post_board.dart';
import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/home/home_theme.dart' show kBlue;
import 'package:boardpad/widgets/admin_busy_dialog.dart';
import 'package:boardpad/widgets/image_size_hint.dart';
import 'package:boardpad/services/store_scope.dart';

class AdminNoticeManageScreen extends StatefulWidget {
  const AdminNoticeManageScreen({super.key});

  @override
  State<AdminNoticeManageScreen> createState() =>
      _AdminNoticeManageScreenState();
}

class _AdminNoticeManageScreenState extends State<AdminNoticeManageScreen> {
  void _showNoticeDialog(
    BuildContext context, {
    Map<String, dynamic>? existing,
    int? index,
  }) {
    String selectedType = existing?['type'] ?? 'text';
    final titleController = TextEditingController(
      text: existing?['title'] ?? '',
    );
    final contentController = TextEditingController(
      text: existing?['type'] == 'text' ? (existing?['content'] ?? '') : '',
    );
    String currentImageUrl = existing?['type'] == 'image'
        ? (existing?['content'] ?? '')
        : '';
    Uint8List? selectedImageBytes;
    bool isUploading = false;

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        // 112차: 저장 중엔 바깥 누르기·뒤로 가기로 안 닫힘(PopScope), [취소]도 흐리게
        builder: (context, setDialogState) => PopScope(
          canPop: !isUploading,
          child: ToolDialogShell(
          icon: Icons.info_outline_rounded,
          title: existing != null ? '공지 수정' : '공지 추가',
          subtitle: '손님 패드 공지 화면에 보여요. 저장하면 영어·중국어·일본어로 자동 번역돼요.',
          width: 520,
          children: [
                  const ToolFieldLabel('표시 방식'),
                  ToolSegment<String>(
                    value: selectedType,
                    onChanged: isUploading ? null : (v) => setDialogState(() => selectedType = v),
                    options: const [
                      ('text', '텍스트', Icons.notes_rounded),
                      ('image', '이미지', Icons.image_outlined),
                    ],
                  ),
                  const SizedBox(height: 18),
                  const ToolFieldLabel('제목'),
                  TextField(
                    controller: titleController,
                    readOnly: isUploading,
                    decoration: toolInput(hint: '공지 제목 입력'),
                  ),
                  const SizedBox(height: 18),
                  if (selectedType == 'text') ...[
                    const ToolFieldLabel('내용'),
                    TextField(
                      controller: contentController,
                      readOnly: isUploading,
                      minLines: 6,
                      maxLines: 10,
                      decoration: toolInput(hint: '공지 내용을 입력하세요'),
                    ),
                  ] else ...[
                    const ToolFieldLabel('이미지'),
                    // 228차: 권장 사진 크기
                    const ImageSizeHint(ImageSizes.post),
                    const SizedBox(height: 6),
                    GestureDetector(
                      onTap: () async {
                        final picker = ImagePicker();
                        final picked = await picker.pickImage(
                          source: ImageSource.gallery,
                          imageQuality: 80,
                          // 228차: 휴대폰 원본(4000px 이상)을 그대로 올려 패드에서 늦게 뜨던 것 — 2000px로 줄여 올림
                          maxWidth: 2000,
                          maxHeight: 2000,
                        );
                        if (picked != null) {
                          final bytes = await picked.readAsBytes();
                          setDialogState(() => selectedImageBytes = bytes);
                        }
                      },
                      child: Container(
                        width: double.infinity,
                        height: 220,
                        decoration: BoxDecoration(
                          border: Border.all(color: kAdminBorder, width: 1.5),
                          borderRadius: BorderRadius.circular(14),
                          color: const Color(0xFFF8F9FB),
                        ),
                        child: selectedImageBytes != null
                            ? ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.memory(
                                  selectedImageBytes!,
                                  fit: BoxFit.contain,
                                ),
                              )
                            : (currentImageUrl.isNotEmpty
                                  ? ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: AppNetworkImage(
                                        imageUrl: currentImageUrl,
                                        fit: BoxFit.contain,
                                        errorWidget: (c, u, e) => const Icon(
                                          Icons.broken_image,
                                          size: 60,
                                          color: Colors.grey,
                                        ),
                                      ),
                                    )
                                  : const Center(
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Icon(
                                            Icons.add_photo_alternate,
                                            size: 60,
                                            color: Colors.grey,
                                          ),
                                          SizedBox(height: 8),
                                          Text(
                                            '클릭하여 이미지 선택',
                                            style: TextStyle(
                                              color: Colors.grey,
                                              fontSize: 16,
                                            ),
                                          ),
                                        ],
                                      ),
                                    )),
                      ),
                    ),
                  ],
          ],
          actions: [
            ToolDialogButton(label: '취소', onPressed: isUploading ? null : () => Navigator.pop(context)),
            Builder(
              builder: (context) => ToolDialogButton(
                primary: true,
                label: isUploading ? '저장하는 중…' : (existing != null ? '수정하기' : '추가하기'),
                onPressed: isUploading
                    ? null
                    : () async {
                        final title = titleController.text.trim();
                        if (title.isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('제목을 입력해주세요.'),
                              backgroundColor: Colors.orange,
                            ),
                          );
                          return;
                        }
                        setDialogState(() => isUploading = true);
                        try {
                          String content = '';
                          if (selectedType == 'text') {
                            content = contentController.text.trim();
                          } else {
                            if (selectedImageBytes != null) {
                              final ref = StoreScope.storage.child(
                                'notice_images/${DateTime.now().millisecondsSinceEpoch}.jpg',
                              );
                              final task = await ref.putData(
                                selectedImageBytes!,
                                SettableMetadata(contentType: 'image/jpeg'), // Storage 보안 규칙이 이미지 형식을 확인함
                              );
                              content = await task.ref.getDownloadURL();
                            } else {
                              content = currentImageUrl;
                            }
                          }

                          final newItem = {
                            'type': selectedType,
                            'title': title,
                            'content': content,
                          };
                          final docRef = StoreScope.col('settings')
                              .doc('notices');
                          final docSnap = await docRef.get();
                          List<dynamic> items = docSnap.exists
                              ? (docSnap.get('items') as List<dynamic>? ?? [])
                              : [];

                          if (existing != null && index != null) {
                            items[index] = newItem;
                          } else {
                            items.add(newItem);
                          }
                          await docRef.set({'items': items});
                          TranslateSync.kick(); // 83차: 손님 패드 자동 번역

                          if (context.mounted) {
                            Navigator.pop(context);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  existing != null ? '수정되었습니다.' : '등록되었습니다.',
                                ),
                                backgroundColor: kAdminAccent,
                              ),
                            );
                          }
                        } catch (e) {
                          setDialogState(() => isUploading = false);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('에러: $e'),
                                backgroundColor: Colors.red,
                              ),
                            );
                          }
                        }
                      },
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }

  // 112차: 처리 중 버튼 잠그기(100차 규칙) — 지우는 동안 [삭제] 흐리게·[취소]·바깥 누르기 막음, 끝나면 한 번만 닫힘
  Future<void> _deleteNotice(
    BuildContext context,
    int index,
    List<dynamic> items,
  ) async {
    await showBusyConfirm(
      context,
      title: '삭제 확인',
      message: '"${(items[index] as Map)['title']}" 공지를 삭제할까요?',
      errorText: '삭제하지 못했어요',
      action: () async {
        final newItems = List.from(items)..removeAt(index);
        await StoreScope.col('settings').doc('notices').set({'items': newItems});
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F8),
      body: Row(
        children: [
          AdminSidebar(
            currentScreen: 'notice',
            onNavigate: (screen) {
              final targets = <String, Widget>{
                'store': const AdminStoreSettingsScreen(),
                'home': const AdminHomeLayoutScreen(),
                'menu': const AdminMenuManageScreen(),
                'game': const AdminGameManageScreen(),
                'event': const AdminEventManageScreen(),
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
          // 메인 영역
          Expanded(
            child: Padding(
              padding: adminPagePadding(context),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 299차: 모든 관리자 탭 공통 제목 줄 (아이콘 + 제목 + 설명 + 오른쪽 버튼)
                  AdminPageHeader(
                    icon: Icons.info_rounded,
                    title: '공지 관리',
                    subtitle: '손님 패드 이용안내 화면에 이 순서대로 보여요. 카드를 누르면 오른쪽에서 패드 모양으로 미리 볼 수 있어요.',
                    actions: [
                      AdminPrimaryButton(icon: Icons.add, label: '새 공지 추가', onPressed: () => _showNoticeDialog(context)),
                    ],
                  ),
                  const SizedBox(height: 24),
                  // 132차: 카드 목록 + 순서 ↑↓ + 손님 패드 미리보기 (lib/widgets/admin_post_board.dart)
                  Expanded(
                    child: AdminPostBoard(
                      docId: 'notices',
                      kind: '공지',
                      icon: Icons.article_outlined,
                      accent: kBlue,
                      onAdd: () => _showNoticeDialog(context),
                      onEdit: (item, index) => _showNoticeDialog(context, existing: item, index: index),
                      onDelete: (index, items) => _deleteNotice(context, index, items),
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

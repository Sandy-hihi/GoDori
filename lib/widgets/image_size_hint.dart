import 'package:flutter/material.dart';

/// 228차: 관리자 웹 사진 올리는 곳마다 '권장 사진 크기'를 작게 표시 (사용자 2026-12-02 요청)
/// 크기는 손님 패드가 그 사진을 그리는 모양 기준 — 패드 화면을 바꾸면 여기 글도 같이 고칠 것
/// (관리자 웹은 한국어만 — 번역 없음)
class ImageSizes {
  ImageSizes._();

  /// 이벤트·이용안내(공지) 사진 — 패드 오른쪽 크게 보기 칸에 통째로(contain), 누르면 전체 화면(228차)
  static const post = '권장 크기: 가로 1600 × 세로 1100px 정도 가로형 — 잘리지 않고 통째로 보여요. '
      '세로 포스터는 작게 보이지만 손님이 누르면 전체 화면으로 크게 볼 수 있어요.';

  /// 홈 '게임 목록'·'음식 주문' 카드 사진 — 위젯 칸을 꽉 채움(cover)
  static const homeCard = '권장 크기: 1200 × 900px (4:3) — 위젯 모양에 맞춰 가장자리가 조금 잘릴 수 있어요.';

  /// 홈 사진 배너 — 위젯 칸을 꽉 채움(cover)
  static const banner = '권장 크기: 1600 × 800px (2:1 가로형) — 위젯 모양에 맞춰 가장자리가 조금 잘릴 수 있어요.';

  /// 홈 로고 — 동그랗게 잘림
  static const logo = '권장 크기: 500 × 500px 정사각형 — 동그랗게 잘려요. 가운데에 로고를 두세요.';

  /// 음식 메뉴 — 메뉴 카드에 통째로(contain), 올릴 때 600px로 줄임
  static const menu = '권장 크기: 600 × 600px 정사각형, 흰 바탕 — 더 큰 사진은 600px로 줄여서 올라가요.';

  /// 보드게임 박스 사진 — 목록·상세에 통째로(contain), 올릴 때 800px로 줄임
  static const game = '권장 크기: 800 × 800px, 박스 앞면 — 더 큰 사진은 800px로 줄여서 올라가요.';

  /// 룰북 이미지 — 올릴 때 800px로 줄임
  static const rulebook = '권장: 세로형, 가로 800px — 더 큰 사진은 800px로 줄여서 올라가요.';
}

/// 사진 칸 아래(또는 위)에 붙이는 작은 안내 한 줄
class ImageSizeHint extends StatelessWidget {
  final String text;
  const ImageSizeHint(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(Icons.photo_size_select_large_outlined, size: 14, color: Colors.black45),
          ),
          const SizedBox(width: 5),
          Expanded(
            child: Text(text, style: const TextStyle(fontSize: 12, height: 1.35, color: Colors.black54)),
          ),
        ],
      ),
    );
  }
}

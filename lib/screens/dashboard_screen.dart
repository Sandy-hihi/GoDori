import 'dart:async';

import 'package:flutter/material.dart';
import 'package:boardpad/models/home_layout.dart';
import 'package:boardpad/services/home_layout_service.dart';
import 'package:boardpad/services/pad_image_cache.dart';
import 'package:boardpad/widgets/home/home_theme.dart';
import 'package:boardpad/widgets/home/home_view.dart';

/// 손님용 메인 화면 — 사장님이 관리자 웹 "홈 화면 꾸미기"에서 저장한 배치대로 그림
/// (저장된 배치가 없으면 기본 배치). 1280×800 기준으로 그린 뒤 기기 화면에 맞춰 늘리거나 줄임
class DashboardScreen extends StatefulWidget {
  final int? roomNumber; // 로그인에서 넘겨받을 방 번호

  const DashboardScreen({super.key, this.roomNumber});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  late final Stream<HomeLayout> _layoutStream = HomeLayoutService.watch();
  // 238차: 매장 배치를 받기 전엔 기본 배치를 그리지 않음(로그인 직후 기본 배치가 0.5초쯤 보였다가 바뀌던 것).
  //   이미 받은 적이 있으면 그것부터. 3초 안에 못 받으면(인터넷 끊김 등) 그때 기본 배치
  bool _waitedTooLong = false;
  Timer? _fallback;

  @override
  void initState() {
    super.initState();
    // 196차: 홈이 뜨고 조금 뒤 아직 기기에 없는 게임 사진을 미리 받아 둠 (태블릿 앱만, 웹은 아무것도 안 함)
    PadImageCache.warmUp();
    _fallback = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _waitedTooLong = true);
    });
  }

  @override
  void dispose() {
    _fallback?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      // 159차: 키보드가 떠도 홈 화면을 줄이거나 밀어 올리지 않음 — 키보드만 위에 겹쳐 뜸
      resizeToAvoidBottomInset: false,
      body: SafeArea(
        child: StreamBuilder<HomeLayout>(
          stream: _layoutStream,
          initialData: HomeLayoutService.lastForStore(), // 238차: 없으면 null → 빈 바탕
          builder: (context, snapshot) {
            final layout = snapshot.data ?? (_waitedTooLong ? HomeLayout.defaults() : null);
            if (layout == null) return const SizedBox.expand(); // 238차: 매장 배치를 받는 동안 빈 바탕(kBg)
            // 화면 비율에 맞춘 크기로 그린 뒤 확대·축소 → 위아래·양옆 빈 띠 없이 꽉 참
            return LayoutBuilder(
              builder: (context, constraints) {
                final size = HomeLayout.designSizeFor(constraints.biggest);
                // FittedBox를 화면 크기에 딱 맞춰 둬야 기준보다 큰 화면에서도 늘려서 꽉 채움
                // (그냥 두면 작은 화면에서 줄이기만 하고 큰 화면에서는 원래 크기로 그려 빈 곳이 생김)
                return SizedBox(
                  width: constraints.maxWidth,
                  height: constraints.maxHeight,
                  child: FittedBox(
                    fit: BoxFit.fill,
                    child: HomeView(
                      layout: layout,
                      roomNumber: widget.roomNumber,
                      size: size,
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

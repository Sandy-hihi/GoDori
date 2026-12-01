import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'package:boardpad/services/pad_image_cache.dart';

/// 인터넷 이미지 공용 위젯.
/// - 웹(관리자 웹·크롬 실행): 브라우저 기본 방식(Image.network)으로 불러옴.
///   CachedNetworkImage는 웹에서 페이지를 옮겼다가 돌아오면 이미 본 이미지를 다시 못 그리고
///   오류 아이콘으로 바뀌는 문제가 있었음. (브라우저가 알아서 캐시해 줌)
/// - 태블릿 앱(안드로이드 등): 기존처럼 CachedNetworkImage로 기기에 저장해 두고 씀.
/// 사용법은 CachedNetworkImage와 같음 (imageUrl, fit, width, height, placeholder, errorWidget).
class AppNetworkImage extends StatelessWidget {
  final String imageUrl;
  final BoxFit? fit;
  final double? width;
  final double? height;
  final Widget Function(BuildContext context, String url)? placeholder;
  final Widget Function(BuildContext context, String url, Object error)? errorWidget;

  /// 메모리에 올릴 때 줄일 가로 픽셀 (큰 원본 사진을 카드 크기로 줄여 스크롤을 가볍게). 없으면 원본 그대로
  final int? cacheWidth;

  /// 159차: 크게 보여 줄 사진(게임 상세·룰북)은 high — 줄이거나 키울 때 더 매끄럽게
  final FilterQuality? filterQuality;

  const AppNetworkImage({
    super.key,
    required this.imageUrl,
    this.fit,
    this.width,
    this.height,
    this.placeholder,
    this.errorWidget,
    this.cacheWidth,
    this.filterQuality,
  });

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) {
      return Image.network(
        imageUrl,
        key: ValueKey(imageUrl),
        fit: fit,
        width: width,
        height: height,
        cacheWidth: cacheWidth,
        filterQuality: filterQuality ?? FilterQuality.medium,
        gaplessPlayback: true,
        loadingBuilder: placeholder == null
            ? null
            : (ctx, child, progress) => progress == null ? child : placeholder!(ctx, imageUrl),
        errorBuilder: errorWidget == null ? null : (ctx, error, stack) => errorWidget!(ctx, imageUrl, error),
      );
    }
    return CachedNetworkImage(
      imageUrl: imageUrl,
      fit: fit,
      width: width,
      height: height,
      placeholder: placeholder,
      errorWidget: errorWidget,
      memCacheWidth: cacheWidth,
      filterQuality: filterQuality ?? FilterQuality.low,
      // 196차: 200장만 남기던 기본 저장소 대신 3000장·180일 저장소 (pad_image_cache.dart)
      cacheManager: PadImageCache.manager,
      // 196차: 기기에 저장된 사진도 0.5초 동안 서서히 나타나서 '늦게 뜨는' 것처럼 보였음 → 거의 바로
      fadeInDuration: const Duration(milliseconds: 120),
      fadeOutDuration: Duration.zero,
      placeholderFadeInDuration: Duration.zero,
    );
  }
}

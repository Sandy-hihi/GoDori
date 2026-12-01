import 'package:boardpad/widgets/youtube_in_app.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('191차: 앱 안 유튜브는 유튜브 주소만 엶', () {
    expect(youtubeInAppAllows('https://m.youtube.com/results?search_query=a'), isTrue);
    expect(youtubeInAppAllows('https://www.youtube.com/watch?v=abc'), isTrue);
    expect(youtubeInAppAllows('https://youtu.be/abc'), isTrue);
    expect(youtubeInAppAllows('https://accounts.google.com/ServiceLogin'), isFalse);
    expect(youtubeInAppAllows('intent://www.youtube.com/watch?v=abc#Intent;end'), isFalse);
    expect(youtubeInAppAllows('https://evil-youtube.com/'), isFalse);
    expect(youtubeInAppAllows('https://example.com/?u=youtube.com'), isFalse);
  });

  test('191차: 검색 주소', () {
    final u = youtubeMobileSearchUri('카탄 설명 영상');
    expect(u.host, 'm.youtube.com');
    expect(u.queryParameters['search_query'], '카탄 설명 영상');
  });
}

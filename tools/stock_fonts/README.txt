재고 앱 웹(godori-stock) 전용 부분 글꼴 (327차)
- Pretendard-Regular·SemiBold·Bold.otf — 원본(assets\fonts)에서 KS X 1001 한글 2350자 + 영문·숫자·기호 약 3,500자만 남김(각 약 358KB, 원본 약 1.34MB)
- tools\stock_web_name.mjs가 재고 앱 웹 빌드(build\stock)의 같은 이름 글꼴 위에 덮어씀. 원본 글꼴·패드·관리자 웹·APK는 그대로
- 목록 밖 드문 한글은 시스템·구글 글꼴로 대신 나옴(Flutter 웹이 알아서 받음). ExtraBold(800)는 뺌 → 굵게는 Bold로 보임
- 다시 만들기(Python fonttools): pyftsubset assets\fonts\Pretendard-Bold.otf --unicodes-file=유니코드목록 --layout-features=kern,liga,calt,ccmp,locl,mark,mkmk --output-file=tools\stock_fonts\Pretendard-Bold.otf

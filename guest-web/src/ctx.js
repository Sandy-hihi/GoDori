// 손님 폰 화면 사이에서 쓰는 공용 통로 (336차) — 주문 화면(TableOrder)이 세션을 쥐고 있고, 게임 상세가 룰 영상을 받을 때 같이 씀
import { createContext } from 'preact';

// 값: { authed(path, body) } — 세션 번호(g1…)로 서버에 묻는 함수. 세션이 없으면(목록만 보는 /s/ 주소) 값 자체가 null
export const GuestApi = createContext(null);

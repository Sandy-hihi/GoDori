// 손님 폰 화면 글자 (한·영·중·일). 게임 이름은 번역하지 않음(lib.js titleOf).
// ★손님 패드 문구(lib/l10n/guest_messages.dart)와 같은 뜻이 되게 — 같은 글자 시험은 2단계(주문)에서 문구가 늘 때 추가.
export const T = {
  ko: {
    langName: '한국어', games: '게임', search: '게임 이름 검색 (초성도 돼요)', filter: '필터', clear: '초기화', count: (n) => `게임 ${n}개`,
    all: '전체', recommended: '추천', staff: '알바 추천', newGames: 'NEW', genre: '장르', players: '인원', time: '소요시간', difficulty: '난이도',
    p2only: '2인 전용', pN: (n) => `${n}인 이상`, t15: '15분 이하', t30: '15~30분', t60: '30분~1시간', t60p: '1시간 이상',
    more: '더 보기', empty: '조건에 맞는 게임이 없어요', loading: '불러오는 중…', retry: '다시 시도', closeBtn: '닫기',
    off: '지금은 이용할 수 없어요', offSub: '직원에게 물어봐 주세요.', error: '불러오지 못했어요', errorSub: '잠시 뒤 다시 시도해 주세요.',
    table: (n) => `${n}번 테이블`, hours: (o, c) => `영업시간 ${o}~${c}`, closedDays: '휴무', days: ['월', '화', '수', '목', '금', '토', '일'],
    howTo: '간단 규칙', goodFor: '이런 분께 추천', staffPick: (n) => (n ? `${n}의 추천` : '알바 추천'), expansion: '확장',
    title: (n) => (n ? `${n} · 게임 목록` : '게임 목록'),
  },
  en: {
    langName: 'English', games: 'Games', search: 'Search games', filter: 'Filters', clear: 'Reset', count: (n) => `${n} games`,
    all: 'All', recommended: 'Picks', staff: 'Staff picks', newGames: 'NEW', genre: 'Genre', players: 'Players', time: 'Play time', difficulty: 'Difficulty',
    p2only: '2 players only', pN: (n) => `${n}+ players`, t15: 'Up to 15 min', t30: '15–30 min', t60: '30 min–1 hr', t60p: '1 hr+',
    more: 'Show more', empty: 'No games match', loading: 'Loading…', retry: 'Try again', closeBtn: 'Close',
    off: 'Not available right now', offSub: 'Please ask our staff.', error: "Couldn't load", errorSub: 'Please try again in a moment.',
    table: (n) => `Table ${n}`, hours: (o, c) => `Hours ${o}–${c}`, closedDays: 'Closed', days: ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'],
    howTo: 'Quick rules', goodFor: 'Great for', staffPick: (n) => (n ? `${n}'s pick` : 'Staff pick'), expansion: 'Expansion',
    title: (n) => (n ? `${n} · Games` : 'Games'),
  },
  zh: {
    langName: '中文', games: '游戏', search: '搜索游戏', filter: '筛选', clear: '重置', count: (n) => `${n} 个游戏`,
    all: '全部', recommended: '推荐', staff: '店员推荐', newGames: '新品', genre: '类型', players: '人数', time: '时长', difficulty: '难度',
    p2only: '仅限2人', pN: (n) => `${n}人以上`, t15: '15分钟以内', t30: '15~30分钟', t60: '30分钟~1小时', t60p: '1小时以上',
    more: '查看更多', empty: '没有符合条件的游戏', loading: '加载中…', retry: '重试', closeBtn: '关闭',
    off: '目前无法使用', offSub: '请询问店员。', error: '加载失败', errorSub: '请稍后再试。',
    table: (n) => `${n}号桌`, hours: (o, c) => `营业时间 ${o}~${c}`, closedDays: '休息', days: ['周一', '周二', '周三', '周四', '周五', '周六', '周日'],
    howTo: '简单规则', goodFor: '适合', staffPick: (n) => (n ? `${n}推荐` : '店员推荐'), expansion: '扩展',
    title: (n) => (n ? `${n} · 游戏列表` : '游戏列表'),
  },
  ja: {
    langName: '日本語', games: 'ゲーム', search: 'ゲーム名で検索', filter: '絞り込み', clear: 'リセット', count: (n) => `${n}件`,
    all: 'すべて', recommended: 'おすすめ', staff: 'スタッフ推し', newGames: 'NEW', genre: 'ジャンル', players: '人数', time: 'プレイ時間', difficulty: '難易度',
    p2only: '2人専用', pN: (n) => `${n}人以上`, t15: '15分以内', t30: '15~30分', t60: '30分~1時間', t60p: '1時間以上',
    more: 'もっと見る', empty: '条件に合うゲームがありません', loading: '読み込み中…', retry: '再試行', closeBtn: '閉じる',
    off: '現在ご利用いただけません', offSub: 'スタッフにお尋ねください。', error: '読み込めませんでした', errorSub: 'しばらくしてからもう一度お試しください。',
    table: (n) => `${n}番テーブル`, hours: (o, c) => `営業時間 ${o}~${c}`, closedDays: '定休日', days: ['月', '火', '水', '木', '金', '土', '日'],
    howTo: '簡単ルール', goodFor: 'こんな方に', staffPick: (n) => (n ? `${n}のおすすめ` : 'スタッフ推し'), expansion: '拡張',
    title: (n) => (n ? `${n} · ゲーム一覧` : 'ゲーム一覧'),
  },
};

export const PLAYER_LABEL = (t, opt) => (opt === '2인전용' ? t.p2only : t.pN(parseInt(opt, 10)));
export const TIME_LABEL = (t, opt) => ({ '15분 이하': t.t15, '15분 ~ 30분': t.t30, '30분 ~ 1시간': t.t60, '1시간 이상': t.t60p }[opt] || opt);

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
    howTo: '간단 규칙', goodFor: '이런 분께 추천', staffPick: (n) => (n ? `${n}의 추천` : '알바 추천'), expansion: '확장', location: '위치',
    title: (n) => (n ? `${n} · 게임 목록` : '게임 목록'),
  },
  en: {
    langName: 'English', games: 'Games', search: 'Search games', filter: 'Filters', clear: 'Reset', count: (n) => `${n} games`,
    all: 'All', recommended: 'Picks', staff: 'Staff picks', newGames: 'NEW', genre: 'Genre', players: 'Players', time: 'Play time', difficulty: 'Difficulty',
    p2only: '2 players only', pN: (n) => `${n}+ players`, t15: 'Up to 15 min', t30: '15–30 min', t60: '30 min–1 hr', t60p: '1 hr+',
    more: 'Show more', empty: 'No games match', loading: 'Loading…', retry: 'Try again', closeBtn: 'Close',
    off: 'Not available right now', offSub: 'Please ask our staff.', error: "Couldn't load", errorSub: 'Please try again in a moment.',
    table: (n) => `Table ${n}`, hours: (o, c) => `Hours ${o}–${c}`, closedDays: 'Closed', days: ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'],
    howTo: 'Quick rules', goodFor: 'Great for', staffPick: (n) => (n ? `${n}'s pick` : 'Staff pick'), expansion: 'Expansion', location: 'Location',
    title: (n) => (n ? `${n} · Games` : 'Games'),
  },
  zh: {
    langName: '中文', games: '游戏', search: '搜索游戏', filter: '筛选', clear: '重置', count: (n) => `${n} 个游戏`,
    all: '全部', recommended: '推荐', staff: '店员推荐', newGames: '新品', genre: '类型', players: '人数', time: '时长', difficulty: '难度',
    p2only: '仅限2人', pN: (n) => `${n}人以上`, t15: '15分钟以内', t30: '15~30分钟', t60: '30分钟~1小时', t60p: '1小时以上',
    more: '查看更多', empty: '没有符合条件的游戏', loading: '加载中…', retry: '重试', closeBtn: '关闭',
    off: '目前无法使用', offSub: '请询问店员。', error: '加载失败', errorSub: '请稍后再试。',
    table: (n) => `${n}号桌`, hours: (o, c) => `营业时间 ${o}~${c}`, closedDays: '休息', days: ['周一', '周二', '周三', '周四', '周五', '周六', '周日'],
    howTo: '简单规则', goodFor: '适合', staffPick: (n) => (n ? `${n}推荐` : '店员推荐'), expansion: '扩展', location: '位置',
    title: (n) => (n ? `${n} · 游戏列表` : '游戏列表'),
  },
  ja: {
    langName: '日本語', games: 'ゲーム', search: 'ゲーム名で検索', filter: '絞り込み', clear: 'リセット', count: (n) => `${n}件`,
    all: 'すべて', recommended: 'おすすめ', staff: 'スタッフ推し', newGames: 'NEW', genre: 'ジャンル', players: '人数', time: 'プレイ時間', difficulty: '難易度',
    p2only: '2人専用', pN: (n) => `${n}人以上`, t15: '15分以内', t30: '15~30分', t60: '30分~1時間', t60p: '1時間以上',
    more: 'もっと見る', empty: '条件に合うゲームがありません', loading: '読み込み中…', retry: '再試行', closeBtn: '閉じる',
    off: '現在ご利用いただけません', offSub: 'スタッフにお尋ねください。', error: '読み込めませんでした', errorSub: 'しばらくしてからもう一度お試しください。',
    table: (n) => `${n}番テーブル`, hours: (o, c) => `営業時間 ${o}~${c}`, closedDays: '定休日', days: ['月', '火', '水', '木', '金', '土', '日'],
    howTo: '簡単ルール', goodFor: 'こんな方に', staffPick: (n) => (n ? `${n}のおすすめ` : 'スタッフ推し'), expansion: '拡張', location: '場所',
    title: (n) => (n ? `${n} · ゲーム一覧` : 'ゲーム一覧'),
  },
};

export const PLAYER_LABEL = (t, opt) => (opt === '2인전용' ? t.p2only : t.pN(parseInt(opt, 10)));
export const TIME_LABEL = (t, opt) => ({ '15분 이하': t.t15, '15분 ~ 30분': t.t30, '30분 ~ 1시간': t.t60, '1시간 이상': t.t60p }[opt] || opt);

// ── 334차: 주문 화면 글자 ──
const ORDER = {
  ko: {
    tabGames: '게임', tabMenu: '메뉴', tabOrders: '내 주문', soldOut: '품절', menuEmpty: '지금 주문할 수 있는 메뉴가 없어요',
    add: '담기', addTo: (p) => `${p} 담기`, required: '필수', chooseUpTo: (n) => (n > 1 ? `최대 ${n}개 선택` : '1개 선택'), qty: '수량',
    cart: '장바구니', cartEmpty: '장바구니가 비어 있어요', viewCart: '장바구니 보기', cartLine: (n, p) => `${n}개 · ${p}`, remove: '빼기',
    notes: '요청사항 (선택)', notesHint: '예) 얼음 적게 주세요', total: '합계',
    confirmTitle: (n) => `${n}번 테이블로 주문해요`, confirmSub: '테이블 번호가 맞는지 확인해 주세요.', payNote: '결제는 나갈 때 계산대에서 해요.',
    send: '주문 보내기', sending: '보내는 중…', back: '더 담기',
    removedSome: '메뉴가 바뀌어서 일부를 장바구니에서 뺐어요. 다시 확인해 주세요.',
    ordersEmpty: '아직 주문이 없어요', refresh: '새로고침', placedAt: (t) => `${t} 주문`,
    st: {
      awaiting: '직원이 확인하는 중이에요', pending: '주문이 접수됐어요', preparing: '준비하고 있어요', ready: '준비됐어요!',
      completed: '전달이 끝났어요', rejected: '직원이 주문을 받지 못했어요. 직원에게 문의해 주세요.', expired: '확인 시간이 지나 취소됐어요. 다시 주문해 주세요.',
    },
    waitLeft: (m) => `확인 대기 · 약 ${m}분 안에 확인돼요`,
    noKey: '테이블의 QR을 찍으면 주문할 수 있어요.', entering: '테이블에 연결하는 중…', gamesOnly: '지금은 게임 목록만 볼 수 있어요.',
    err: {
      ENTER_FAIL: 'QR 주소가 올바르지 않거나 지금은 주문할 수 없어요. 직원에게 문의해 주세요.', PAUSED: '지금은 폰 주문을 받지 않아요. 직원에게 말씀해 주세요.',
      CLOSED: '지금은 영업 시간이 아니에요.', SESSION: '주문 시간이 지났어요. 테이블의 QR을 다시 찍어 주세요.',
      TOO_MANY: '지금 확인 중인 주문이 있어요. 직원이 확인한 뒤에 다시 주문해 주세요.', AMOUNT: '한 번에 주문할 수 있는 금액을 넘었어요. 나눠서 주문해 주세요.',
      DAILY_LIMIT: '오늘은 폰 주문을 더 받을 수 없어요. 직원에게 말씀해 주세요.', TABLE: '이 테이블 번호로는 주문할 수 없어요. 직원에게 알려 주세요.',
      INVALID_ORDER: '주문 내용이 올바르지 않아요. 장바구니를 비우고 다시 담아 주세요.', SOLD_OUT: '품절된 메뉴가 있어요. 메뉴를 새로 불러왔어요.',
      MENU_CHANGED: '메뉴가 바뀌었어요. 메뉴를 새로 불러왔어요.', RATE: '잠시 뒤에 다시 시도해 주세요.', NET: '인터넷 연결을 확인하고 다시 시도해 주세요.', OTHER: '문제가 생겼어요. 잠시 뒤 다시 시도해 주세요.',
    },
  },
  en: {
    tabGames: 'Games', tabMenu: 'Menu', tabOrders: 'My orders', soldOut: 'Sold out', menuEmpty: 'Nothing to order right now',
    add: 'Add', addTo: (p) => `Add · ${p}`, required: 'Required', chooseUpTo: (n) => (n > 1 ? `Choose up to ${n}` : 'Choose 1'), qty: 'Qty',
    cart: 'Cart', cartEmpty: 'Your cart is empty', viewCart: 'View cart', cartLine: (n, p) => `${n} items · ${p}`, remove: 'Remove',
    notes: 'Notes (optional)', notesHint: 'e.g. less ice, please', total: 'Total',
    confirmTitle: (n) => `Ordering for Table ${n}`, confirmSub: 'Please check that this is your table number.', payNote: 'You pay at the counter when you leave.',
    send: 'Place order', sending: 'Sending…', back: 'Add more',
    removedSome: 'The menu changed, so some items were removed from your cart. Please check it again.',
    ordersEmpty: 'No orders yet', refresh: 'Refresh', placedAt: (t) => `Ordered ${t}`,
    st: {
      awaiting: 'Our staff is checking your order', pending: 'Order received', preparing: 'Being prepared', ready: 'Ready!',
      completed: 'Delivered', rejected: "We couldn't take this order. Please ask our staff.", expired: 'Cancelled because it was not confirmed in time. Please order again.',
    },
    waitLeft: (m) => `Waiting for staff · within about ${m} min`,
    noKey: 'Scan the QR code on your table to order.', entering: 'Connecting to your table…', gamesOnly: 'Only the game list is available right now.',
    err: {
      ENTER_FAIL: "This QR code isn't valid or ordering isn't available right now. Please ask our staff.", PAUSED: "We're not taking phone orders right now. Please ask our staff.",
      CLOSED: "We're not open right now.", SESSION: 'Your ordering time has ended. Please scan the QR code on your table again.',
      TOO_MANY: 'An order is still being checked. Please order again after staff confirm it.', AMOUNT: "That's over the limit for one order. Please split it into smaller orders.",
      DAILY_LIMIT: "We can't take more phone orders today. Please ask our staff.", TABLE: "Orders can't be placed for this table number. Please tell our staff.",
      INVALID_ORDER: "Your order isn't valid. Please empty the cart and add items again.", SOLD_OUT: 'Some items are sold out. The menu has been refreshed.',
      MENU_CHANGED: 'The menu has changed. The menu has been refreshed.', RATE: 'Please try again in a moment.', NET: 'Please check your connection and try again.', OTHER: 'Something went wrong. Please try again in a moment.',
    },
  },
  zh: {
    tabGames: '游戏', tabMenu: '菜单', tabOrders: '我的订单', soldOut: '已售罄', menuEmpty: '目前没有可点的餐品',
    add: '加入', addTo: (p) => `加入 · ${p}`, required: '必选', chooseUpTo: (n) => (n > 1 ? `最多选${n}个` : '选1个'), qty: '数量',
    cart: '购物车', cartEmpty: '购物车是空的', viewCart: '查看购物车', cartLine: (n, p) => `${n}件 · ${p}`, remove: '移除',
    notes: '备注（选填）', notesHint: '例如：少冰', total: '合计',
    confirmTitle: (n) => `为${n}号桌下单`, confirmSub: '请确认桌号是否正确。', payNote: '离店时在收银台结账。',
    send: '提交订单', sending: '提交中…', back: '继续点',
    removedSome: '菜单已更新，部分餐品已从购物车移除，请再确认一下。',
    ordersEmpty: '还没有订单', refresh: '刷新', placedAt: (t) => `${t} 下单`,
    st: {
      awaiting: '店员正在确认', pending: '订单已接收', preparing: '正在准备', ready: '已准备好！',
      completed: '已送达', rejected: '店员无法接收此订单，请询问店员。', expired: '因超时未确认已取消，请重新下单。',
    },
    waitLeft: (m) => `等待确认 · 约${m}分钟内确认`,
    noKey: '扫描桌上的二维码即可点餐。', entering: '正在连接餐桌…', gamesOnly: '目前只能查看游戏列表。',
    err: {
      ENTER_FAIL: '二维码无效或目前无法点餐，请询问店员。', PAUSED: '目前不接受手机点餐，请询问店员。',
      CLOSED: '目前不在营业时间。', SESSION: '点餐时间已结束，请重新扫描桌上的二维码。',
      TOO_MANY: '有订单正在确认中，请店员确认后再下单。', AMOUNT: '超过单次可下单金额，请分开下单。',
      DAILY_LIMIT: '今天无法再接收手机订单，请询问店员。', TABLE: '此桌号无法下单，请告知店员。',
      INVALID_ORDER: '订单内容有误，请清空购物车后重新添加。', SOLD_OUT: '部分餐品已售罄，菜单已更新。',
      MENU_CHANGED: '菜单已变更，菜单已更新。', RATE: '请稍后再试。', NET: '请检查网络后重试。', OTHER: '出现问题，请稍后再试。',
    },
  },
  ja: {
    tabGames: 'ゲーム', tabMenu: 'メニュー', tabOrders: '注文履歴', soldOut: '売り切れ', menuEmpty: '現在ご注文いただけるメニューがありません',
    add: '追加', addTo: (p) => `追加 · ${p}`, required: '必須', chooseUpTo: (n) => (n > 1 ? `最大${n}個まで選択` : '1つ選択'), qty: '数量',
    cart: 'カート', cartEmpty: 'カートは空です', viewCart: 'カートを見る', cartLine: (n, p) => `${n}点 · ${p}`, remove: '削除',
    notes: 'ご要望（任意）', notesHint: '例）氷少なめ', total: '合計',
    confirmTitle: (n) => `${n}番テーブルで注文します`, confirmSub: 'テーブル番号をご確認ください。', payNote: 'お会計は退店時にレジで行います。',
    send: '注文する', sending: '送信中…', back: 'さらに追加',
    removedSome: 'メニューが変わったため、一部をカートから外しました。もう一度ご確認ください。',
    ordersEmpty: 'まだ注文がありません', refresh: '更新', placedAt: (t) => `${t} 注文`,
    st: {
      awaiting: 'スタッフが確認中です', pending: '注文を受け付けました', preparing: '準備中です', ready: 'できました！',
      completed: 'お届け済み', rejected: 'この注文をお受けできませんでした。スタッフにお尋ねください。', expired: '確認時間が過ぎたためキャンセルされました。もう一度ご注文ください。',
    },
    waitLeft: (m) => `確認待ち · 約${m}分以内に確認されます`,
    noKey: 'テーブルのQRコードを読み取るとご注文いただけます。', entering: 'テーブルに接続中…', gamesOnly: '現在はゲーム一覧のみご覧いただけます。',
    err: {
      ENTER_FAIL: 'QRコードが正しくないか、現在ご注文いただけません。スタッフにお尋ねください。', PAUSED: '現在スマホ注文を受け付けていません。スタッフにお尋ねください。',
      CLOSED: '現在は営業時間外です。', SESSION: '注文可能な時間が過ぎました。テーブルのQRコードをもう一度読み取ってください。',
      TOO_MANY: '確認中の注文があります。スタッフが確認してから、もう一度ご注文ください。', AMOUNT: '一度に注文できる金額を超えています。分けてご注文ください。',
      DAILY_LIMIT: '本日はこれ以上スマホ注文をお受けできません。スタッフにお尋ねください。', TABLE: 'このテーブル番号ではご注文できません。スタッフにお知らせください。',
      INVALID_ORDER: '注文内容が正しくありません。カートを空にして追加し直してください。', SOLD_OUT: '売り切れのメニューがあります。メニューを更新しました。',
      MENU_CHANGED: 'メニューが変わりました。メニューを更新しました。', RATE: 'しばらくしてからもう一度お試しください。', NET: '接続を確認してもう一度お試しください。', OTHER: '問題が発生しました。しばらくしてからもう一度お試しください。',
    },
  },
};
for (const l of Object.keys(ORDER)) Object.assign(T[l], ORDER[l]);
// 336차: 룰 영상·인기 배지 (주문 QR로 들어온 폰에서만 영상이 열림)
const VIDEO = {
  ko: { popular: '인기', video: '룰 설명 영상', videoPlay: '영상 보기', videoData: (mb) => (mb ? `Wi-Fi가 아니면 데이터가 약 ${mb}MB 쓰여요` : 'Wi-Fi가 아니면 데이터가 쓰여요'),
    videoQ720: '보통 화질', videoQ1080: '높은 화질', videoChapters: '목차', videoLoading: '영상을 불러오는 중…',
    videoFail: '영상을 불러오지 못했어요. 잠시 뒤 다시 눌러 주세요.', videoNone: '이 게임은 아직 룰 영상이 없어요.', videoSub: '자막', videoSubOff: '끄기', videoNoSub: '이 영상은 외국어 자막이 아직 없어요.' },
  en: { popular: 'Popular', video: 'How-to-play video', videoPlay: 'Watch video', videoData: (mb) => (mb ? `Uses about ${mb} MB of data if you are not on Wi-Fi` : 'Uses mobile data if you are not on Wi-Fi'),
    videoQ720: 'Standard', videoQ1080: 'High quality', videoChapters: 'Chapters', videoLoading: 'Loading the video…',
    videoFail: "Couldn't load the video. Please try again in a moment.", videoNone: 'This game has no how-to-play video yet.', videoSub: 'Subtitles', videoSubOff: 'Off', videoNoSub: 'This video has no subtitles yet.' },
  zh: { popular: '热门', video: '规则讲解视频', videoPlay: '观看视频', videoData: (mb) => (mb ? `不在 Wi-Fi 下会使用约 ${mb}MB 流量` : '不在 Wi-Fi 下会使用流量'),
    videoQ720: '标准画质', videoQ1080: '高画质', videoChapters: '章节', videoLoading: '正在加载视频…',
    videoFail: '视频加载失败，请稍后再试。', videoNone: '这款游戏暂时没有规则视频。', videoSub: '字幕', videoSubOff: '关闭', videoNoSub: '这个视频暂时没有字幕。' },
  ja: { popular: '人気', video: 'ルール説明動画', videoPlay: '動画を見る', videoData: (mb) => (mb ? `Wi-Fi 以外では約 ${mb}MB のデータを使います` : 'Wi-Fi 以外ではデータ通信を使います'),
    videoQ720: '標準画質', videoQ1080: '高画質', videoChapters: 'チャプター', videoLoading: '動画を読み込み中…',
    videoFail: '動画を読み込めませんでした。少し待ってからもう一度お試しください。', videoNone: 'このゲームのルール動画はまだありません。', videoSub: '字幕', videoSubOff: 'オフ', videoNoSub: 'この動画にはまだ字幕がありません。' },
};
for (const l of Object.keys(VIDEO)) Object.assign(T[l], VIDEO[l]);


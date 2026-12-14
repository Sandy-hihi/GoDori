import 'package:flutter/material.dart';

import 'package:boardpad/widgets/admin_colors.dart';
import 'package:boardpad/widgets/admin_page.dart';
import 'package:boardpad/widgets/game_admin/tool_dialog_kit.dart';

import 'ops_credits.dart';
import 'ops_credits_tab.dart';
import 'ops_insights.dart';
import 'ops_intro_videos.dart';
import 'ops_pager.dart';
import 'ops_service.dart';
import 'ops_suggestions.dart';
import 'ops_toss.dart';
import 'ops_video_stats.dart';
import 'ops_videos.dart';

/// 운영자 페이지 (48차, 49차부터 따로 사이트) — https://godori-ops.web.app (lib/main_ops.dart)
/// 가입된 매장 관리(가입 승인·거절·정지·다시 열기·삭제, 59차 기능 켜기·끄기 — 토스 POS 연동·패드 대시보드)와 서버 이용 통계(비용 관리).
/// 65차: '매장 통계' 탭 — 매장별 인기 메뉴·많이 찾는 게임·시간대별 주문 (lib/ops/ops_insights.dart)
/// 운영자 비밀번호는 Firestore _ops/account (처음엔 콘솔에서 password 필드로 만들고, 여기 '설정'에서 바꾸기)
class OpsApp extends StatelessWidget {
  const OpsApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: '고도리 운영자',
      theme: ThemeData(
        fontFamily: 'Pretendard',
        fontFamilyFallback: const ['NotoSansSC', 'NotoSansJP'], // 371차: 한자·가나는 앱에 넣은 Noto 글꼴로(없으면 웹이 구글에서 늦게 받아 와 처음에 □로 깨짐)
        colorScheme: ColorScheme.fromSeed(seedColor: kAdminAccent),
        scaffoldBackgroundColor: kAdminPageBg,
      ),
      home: const _OpsGate(),
    );
  }
}

const _ink = Color(0xFF2B2D42);
const _green = Color(0xFF00B37E);
const _orange = Color(0xFFE2711D);
const _red = Color(0xFFD64545);

/// 요금 기준 (USD, 2026-11 확인). 실제 청구서와 다를 수 있는 추정치 — 정확한 금액은 각 콘솔의 결제 화면
class OpsPricing {
  // Firestore 표준 (cloud.google.com/firestore/pricing, 기본 단가 — 서울 별도 단가는 페이지에 따로 없음)
  static const firestoreReadPer100k = 0.03, firestoreWritePer100k = 0.09, firestoreDeletePer100k = 0.01;
  static const firestoreFreeReadsPerDay = 50000, firestoreFreeWritesPerDay = 20000, firestoreFreeDeletesPerDay = 20000;
  // 서버 함수(2세대 = Cloud Run) 요청 — 한 달 200만 번 무료, 100만 번당 $0.40 (CPU·메모리 시간은 빠짐)
  static const runFreeRequestsPerMonth = 2000000, runPerMillion = 0.40;
  // Firebase Storage 내보내기 — 대략 $0.12/GB로 계산(무료 사용량은 빼지 않은 최대치)
  static const storageEgressPerGb = 0.12;
  // Cloudflare R2 (developers.cloudflare.com/r2/pricing): 저장 $0.015/GB-월, 10GB 무료, 내보내기 무료,
  // 읽기(Class B) 한 달 1천만 번 무료 — 영상 재생 1번 = 조각 요청 여러 번이라 정확히는 Cloudflare 대시보드에서
  static const r2PerGbMonth = 0.015, r2FreeGb = 10.0;
  // 303차: 아래는 이용 통계 '예상 비용'에 쓰는 단가·가정 (실제 청구서와 다를 수 있음)
  // R2 요청: Class A(쓰기·목록) 백만 번당 $4.50, Class B(읽기) 백만 번당 $0.36 — 한 달 100만·1,000만 번까지 무료
  static const r2ClassAPerMillion = 4.50, r2ClassBPerMillion = 0.36;
  static const r2FreeClassAPerMonth = 1000000, r2FreeClassBPerMonth = 10000000;
  // 요청 수는 서버가 안 세므로 가정: 영상 1번 재생 = 조각 요청 약 20번, 영상 1개 올림 = 요청 약 3번
  static const r2ClassBPerPlayEst = 20, r2ClassAPerUploadEst = 3;
  // Claude API — 게임 설명 AI는 Opus 5.5(백만 토큰당 입력 $4 · 출력 $20). 서버가 토큰 수를 안 세므로 호출 1번당 입력 1,500 · 출력 1,500 토큰으로 가정
  static const claudeOpusInPerM = 4.0, claudeOpusOutPerM = 20.0;
  static const claudeInTokensPerCallEst = 1500, claudeOutTokensPerCallEst = 1500;
  static const claudeCostPerCall = (claudeInTokensPerCallEst * claudeOpusInPerM + claudeOutTokensPerCallEst * claudeOpusOutPerM) / 1000000;
  // Firebase Hosting 전송: 월 10GB 무료, 넘으면 1GB당 $0.15
  static const hostingFreeGbPerMonth = 10.0, hostingEgressPerGb = 0.15;
  // Secret Manager: 비밀값 6개까지 무료, 넘는 개당 월 $0.06 — 지금 9개로 보고 월 $0.18 (메뉴얼 모음\서버 비용 총정리.md 1절)
  static const secretFixedPerMonth = 0.18;
  /// 370차: Claude API 월 무료 크레딧(사용자가 정한 값, Max 플랜 월 API 크레딧 기준) — '이 기간 예상 합계(Claude 무료 적용)'에서 기간(일수/30)만큼 뺌
  static const claudeFreePerMonth = 100.0;
}

String _n(num v) {
  final s = v.round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0 && s[i - 1] != '-') b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

String _gb(num bytes) {
  final gb = bytes / (1024 * 1024 * 1024);
  if (gb >= 10) return '${gb.toStringAsFixed(1)} GB';
  if (gb >= 0.01) return '${gb.toStringAsFixed(2)} GB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

String _usd(double v) => v < 0.005 ? '\$0' : '\$${v.toStringAsFixed(v < 10 ? 2 : 1)}';

/// 무료 한도 사용률 색 — 70% 넘으면 빨강(메뉴얼 모음\서버 비용 총정리.md 4-2 판단 기준), 50% 넘으면 주황
Color _usageColor(double pct) => pct >= 70 ? _red : (pct >= 50 ? _orange : _green);

String _date(Object? iso) {
  final t = DateTime.tryParse(iso?.toString() ?? '');
  if (t == null) return '-';
  final l = t.toLocal();
  return '${l.year}-${l.month.toString().padLeft(2, '0')}-${l.day.toString().padLeft(2, '0')}';
}

num _num(Object? v) => v is num ? v : num.tryParse('${v ?? ''}') ?? 0;

void _toast(BuildContext context, String msg) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

class _OpsGate extends StatefulWidget {
  const _OpsGate();

  @override
  State<_OpsGate> createState() => _OpsGateState();
}

class _OpsGateState extends State<_OpsGate> {
  bool? _loggedIn;
  final _pw = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    OpsService.restore().then((ok) {
      if (mounted) setState(() => _loggedIn = ok);
    });
  }

  @override
  void dispose() {
    _pw.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    if (_busy || _pw.text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await OpsService.login(_pw.text.trim());
      _pw.clear();
      if (mounted) setState(() => _loggedIn = true);
    } on OpsException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '로그인하지 못했어요. ($e)');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loggedIn == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_loggedIn == true) {
      return _OpsHome(onLogout: () async {
        await OpsService.logout();
        if (mounted) setState(() => _loggedIn = false);
      });
    }
    return Scaffold(
      backgroundColor: kAdminPageBg,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Container(
            width: 400,
            padding: const EdgeInsets.all(32),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: kAdminBorder),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(color: kAdminAccent, borderRadius: BorderRadius.circular(16)),
                    child: const Icon(Icons.admin_panel_settings_outlined, size: 30, color: Colors.white),
                  ),
                ),
                const SizedBox(height: 16),
                const Text('고도리 운영자',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: kAdminAccent)),
                const SizedBox(height: 4),
                const Text('매장 승인·관리와 서버 이용 통계', textAlign: TextAlign.center, style: TextStyle(color: kAdminMuted)),
                const SizedBox(height: 24),
                TextField(
                  controller: _pw,
                  autofocus: true,
                  obscureText: true,
                  enabled: !_busy,
                  onSubmitted: (_) => _login(),
                  decoration: toolInput(label: '운영자 비밀번호').copyWith(
                    prefixIcon: const Icon(Icons.lock_outline),
                    errorText: _error,
                    errorMaxLines: 4,
                  ),
                ),
                const SizedBox(height: 16),
                AdminPrimaryButton(
                  icon: Icons.login,
                  label: _busy ? '로그인 중…' : '로그인',
                  onPressed: _busy ? null : _login,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _OpsHome extends StatefulWidget {
  final VoidCallback onLogout;
  const _OpsHome({required this.onLogout});

  @override
  State<_OpsHome> createState() => _OpsHomeState();
}

class _OpsHomeState extends State<_OpsHome> {
  int _i = 0;

  // 112차: '룰 영상 통계'(관리자 웹에서 옮김) · 146차: '매장 인트로 영상' · 221차: 건의함 · 305차: 관리자 웹과 같은 알약 탭
  static const _tabs = [
    AdminTab(Icons.storefront_outlined, '매장'),
    AdminTab(Icons.insights_outlined, '매장 통계'),
    AdminTab(Icons.play_circle_outline, '룰 영상 통계'),
    AdminTab(Icons.payments_outlined, '이용 통계'),
    AdminTab(Icons.toll_outlined, '크레딧'),
    AdminTab(Icons.video_library_outlined, '공용 룰 영상'),
    AdminTab(Icons.movie_creation_outlined, '매장 인트로 영상'),
    AdminTab(Icons.inbox_outlined, '건의함'),
    AdminTab(Icons.settings_outlined, '설정'),
  ];

  // 고른 탭만 만들어요(탭을 옮길 때 새로 불러오는 건 예전 TabBarView와 같음 — 서버 읽기가 늘지 않게 한꺼번에 만들지 않음)
  Widget _page() {
    switch (_i) {
      case 0:
        return const _StoresTab();
      case 1:
        return const OpsInsightsTab();
      case 2:
        return const OpsVideoStatsTab();
      case 3:
        return const _UsageTab();
      case 4:
        return const OpsCreditsTab(); // 338차
      case 5:
        return const OpsSharedVideosTab();
      case 6:
        return const OpsIntroVideosTab();
      case 7:
        return const OpsSuggestionsTab();
      default:
        return const _SettingsTab();
    }
  }

  @override
  Widget build(BuildContext context) {
    // 309차: 관리자 웹처럼 왼쪽 남색 사이드바(폭 900 이상 250px, 좁으면 아이콘 줄 64px)
    return Scaffold(
      backgroundColor: kAdminPageBg,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _OpsSidebar(tabs: _tabs, selected: _i, onChanged: (v) => setState(() => _i = v), onLogout: widget.onLogout),
          Expanded(child: SafeArea(left: false, child: KeyedSubtree(key: ValueKey(_i), child: _page()))),
        ],
      ),
    );
  }
}

/// 309차: 운영자 페이지 왼쪽 사이드바 — 관리자 웹(AdminSidebar)과 같은 남색 모양
class _OpsSidebar extends StatelessWidget {
  final List<AdminTab> tabs;
  final int selected;
  final ValueChanged<int> onChanged;
  final VoidCallback onLogout;
  const _OpsSidebar({required this.tabs, required this.selected, required this.onChanged, required this.onLogout});

  @override
  Widget build(BuildContext context) {
    final rail = MediaQuery.sizeOf(context).width < 900;
    return Material(
      color: kAdminAccent,
      child: SizedBox(
        width: rail ? 64 : 250,
        child: SafeArea(
          right: false,
          child: Column(
            children: [
              if (rail)
                const Padding(
                  padding: EdgeInsets.fromLTRB(0, 16, 0, 12),
                  child: Text('운영자', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                )
              else
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('고도리 운영자',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold)),
                ),
              const Divider(color: Colors.white24, height: 1),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.zero,
                  children: [for (var k = 0; k < tabs.length; k++) _item(k, rail)],
                ),
              ),
              const Divider(color: Colors.white24, height: 1),
              _tile(Icons.logout, '로그아웃', false, onLogout, rail),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Widget _item(int k, bool rail) => _tile(tabs[k].icon, tabs[k].label, k == selected, () => onChanged(k), rail);

  Widget _tile(IconData icon, String label, bool sel, VoidCallback onTap, bool rail) {
    final color = sel ? Colors.white : Colors.white54;
    if (rail) {
      return Tooltip(
        message: label,
        child: Material(
          color: sel ? Colors.white12 : Colors.transparent,
          child: InkWell(onTap: sel ? null : onTap, child: SizedBox(height: 56, child: Center(child: Icon(icon, color: color)))),
        ),
      );
    }
    return ListTile(
      leading: Icon(icon, color: color),
      title: Text(label, style: TextStyle(color: color)),
      selected: sel,
      selectedTileColor: Colors.white12,
      onTap: sel ? () {} : onTap,
    );
  }
}

// ───────────────────────── 매장 ─────────────────────────

class _StoresTab extends StatefulWidget {
  const _StoresTab();

  @override
  State<_StoresTab> createState() => _StoresTabState();
}

class _StoresTabState extends State<_StoresTab> {
  late Future<List<Map<String, dynamic>>> _future = OpsService.stores();
  int _page = 0; // 309차: 매장 카드 쪽 넘기기
  static const _pageSize = 6;
  final Set<String> _busy = {};
  Map<String, dynamic>? _toss; // 64차: 토스 POS 연결 현황 (/api/ops/toss/overview)

  @override
  void initState() {
    super.initState();
    _loadToss();
  }

  Future<void> _loadToss() async {
    try {
      final t = await OpsService.tossOverview();
      if (mounted) setState(() => _toss = t);
    } catch (_) {
      // 서버가 아직 64차 전이면 토스 줄만 안 보임
    }
  }

  void _reload() {
    setState(() {
      _page = 0;
      _future = OpsService.stores();
    });
    _loadToss();
  }

  Future<void> _act(Map<String, dynamic> s, String action) async {
    final id = s['id'] as String;
    const titles = {
      'active': '승인(운영 시작)할까요?',
      'suspended': '이용을 정지할까요?',
      'rejected': '가입을 거절할까요?',
      'delete': '가입 신청을 지울까요?',
    };
    const bodies = {
      'active': '사장님이 관리자 웹에 로그인할 수 있게 돼요. 승인했다고 연락해 주세요.\n'
          '(처음 승인하면 기본 게임 장르·메뉴 카테고리·이용 안내 공지가 들어가요. 사장님이 바로 고쳐 쓰면 돼요)',
      'suspended': '그 매장의 패드·관리자 웹이 바로 막히고, 로그인한 기기도 1시간 안에 로그아웃돼요. 데이터는 그대로 남아요.',
      'rejected': '사장님이 로그인하면 "승인되지 않았어요"가 나와요. 아이디는 계속 차지해요(지우면 다시 쓸 수 있음).',
      'delete': '매장 정보와 가입 정보가 지워지고 아이디를 다시 쓸 수 있게 돼요.',
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => ToolDialogShell(
        icon: action == 'active'
            ? Icons.check_circle_outline
            : action == 'suspended'
                ? Icons.pause_circle_outline
                : action == 'rejected'
                    ? Icons.block
                    : Icons.delete_outline,
        title: '$id — ${titles[action]}',
        width: 480,
        children: [
          ToolNotice(text: bodies[action]!, kind: action == 'active' ? ToolNoticeKind.info : ToolNoticeKind.warn),
        ],
        actions: [
          ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(ctx, false)),
          ToolDialogButton(label: '확인', primary: true, onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy.add(id));
    try {
      if (action == 'delete') {
        await OpsService.deleteSignup(id);
      } else {
        await OpsService.setStatus(id, action);
      }
      if (mounted) _toast(context, '$id: 처리했어요.');
      _reload();
    } on OpsException catch (e) {
      if (mounted) _toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  // 132차: 매장 이름 바꾸기 (운영자 페이지에서만)
  Future<void> _rename(Map<String, dynamic> s) async {
    final id = s['id'] as String;
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => _RenameDialog(id: id, current: (s['name'] ?? '').toString()),
    );
    if (name == null || !mounted) return;
    setState(() => _busy.add(id));
    try {
      await OpsService.renameStore(id, name);
      if (mounted) _toast(context, '$id: 이름을 "$name"(으)로 바꿨어요.');
      _reload();
    } on OpsException catch (e) {
      if (mounted) _toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  // 216차: 매장 비밀번호 초기화 (사장님·내가 잊었을 때) — 관리자 웹 '매장 설정 > 로그인'과 같은 규칙
  Future<void> _resetPasswords(Map<String, dynamic> s) async {
    final id = s['id'] as String;
    final fields = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => _PasswordResetDialog(id: id, name: (s['name'] ?? '').toString()),
    );
    if (fields == null || fields.isEmpty || !mounted) return;
    setState(() => _busy.add(id));
    try {
      final r = await OpsService.resetStorePasswords(id, fields);
      final out = (r['loggedOut'] as Map?) ?? const {};
      final kicked = out['pads'] == true
          ? ' · 이 매장 손님·관리자 패드가 모두 로그아웃돼요'
          : out['adminPad'] == true
              ? ' · 관리자 패드(방 0)가 로그아웃돼요'
              : '';
      if (mounted) _toast(context, '$id: 비밀번호를 바꿨어요$kicked.');
    } on OpsException catch (e) {
      if (mounted) _toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  // 132차: 매장 탈퇴 — 정지한 매장만, 아이디를 한 번 더 써야 지움 (게임·메뉴·주문·사진·룰 영상 전부)
  Future<void> _deleteAll(Map<String, dynamic> s) async {
    final id = s['id'] as String;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => _DeleteStoreDialog(id: id, name: (s['name'] ?? '').toString()),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy.add(id));
    try {
      final r = await OpsService.deleteStoreAll(id);
      final files = r['files'] is Map ? r['files'] as Map : const {};
      final err = files['error'];
      if (mounted) {
        _toast(
          context,
          err != null
              ? '$id: 데이터는 지웠는데 파일 일부를 못 지웠어요 ($err)'
              : '$id: 매장을 지웠어요. (게임 ${r['games'] ?? 0}개 · 사진 ${files['storage'] ?? 0}개 · 영상 ${files['r2'] ?? 0}개)',
        );
      }
      _reload();
    } on OpsException catch (e) {
      if (mounted) _toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  // 59차: 매장 기능 켜기·끄기 (토스 POS 연동은 여기서만, 패드 대시보드는 사장님도 관리자 웹에서 바꿈)
  Future<void> _setFeature(Map<String, dynamic> s, String key, bool on) async {
    final id = s['id'] as String;
    if (key == 'tossPos') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => ToolDialogShell(
          icon: Icons.point_of_sale,
          title: '$id — 토스 POS 연동을 ${on ? '켤' : '끌'}까요?',
          width: 480,
          children: [
            ToolNotice(
              kind: on ? ToolNoticeKind.info : ToolNoticeKind.warn,
              text: on
                  ? '이 매장에 토스 POS 연동 기능이 열려요. (토스 쪽 연동 승인·매장 연결이 끝난 뒤에 켜 주세요)'
                  : '이 매장의 패드 주문이 더 이상 토스 POS로 가지 않아요.',
            ),
          ],
          actions: [
            ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(ctx, false)),
            ToolDialogButton(label: '확인', primary: true, onPressed: () => Navigator.pop(ctx, true)),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => _busy.add(id));
    try {
      final f = await OpsService.setFeatures(id, {key: on});
      s['features'] = f;
      const labels = {'tossPos': '토스 POS 연동', 'adminDashboard': '패드 관리자 대시보드', 'stock': '재고관리', 'p6Sync': '월 정액권 앱 게임 연동', 'tasks': '업무 분배', 'parking': '주차 관리', 'guestWeb': '손님 폰(QR) 게임 목록', 'guestOrder': '손님 폰 주문(QR)', 'qrOnly': 'QR 전용 매장', 'pcPos': 'PC 포스 연동', 'aiGameInfo': '게임 설명 AI', 'aiTranslate': '자동 번역(Claude)', 'googleTranslate': '구글 번역'}; // 148차 재고관리 · 149차 정액권 연동 · 232차 업무·주차
      if (mounted) _toast(context, '$id: ${labels[key] ?? key} ${on ? '켬' : '끔'}');
    } on OpsException catch (e) {
      if (mounted) _toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  // 309차: 매장 카드의 기능 스위치·토스 줄을 '설정' 팝업으로 모음 — 키 · 짧은 이름 · 설명 · 기본값
  static const _featureDefs = <(String, String, String, bool)>[
    ('tossPos', '토스 POS 연동', '패드 주문을 토스 POS로 보내는 연동 기능이에요. 토스 쪽 연동 승인·매장 연결이 끝난 뒤에 켜 주세요.', false),
    ('adminDashboard', '패드 관리자 대시보드(방 0)', '관리자 패드(방 0)에 대시보드를 보여요.', true),
    ('stock', '재고관리(신청 매장)', '관리자 웹 \'재고관리\' 탭과 재고 앱을 열어요.', false), // 148차
    ('p6Sync', '월 정액권 앱 게임 연동(플랫폼6)', '보드게임 관리 [정액권 앱과 맞추기]와 정액권 앱 신호를 켜요. 플랫폼6 전용이에요.', false), // 149차
    ('tasks', '업무 분배 허용', '매장용 패드 업무 탭을 허용해요. 켜면 사장님 매장 설정에 \'사용\' 스위치가 보여요(실제로 쓰려면 사장님이 켬).', false), // 232차
    ('parking', '주차 관리 허용', '매장용 패드 주차 탭을 허용해요. 켜면 사장님 매장 설정에 \'사용\' 스위치가 보여요.', false),
    ('guestWeb', '손님 폰(QR) 게임 목록', '손님이 테이블 QR로 자기 폰에서 게임 목록을 봐요(주소 godori-qrorder.web.app/s/매장아이디). 켜면 사장님 매장 설정에 QR·주소가 보여요. 끈 뒤 폰에는 최대 10분 더 보일 수 있어요. 서버 읽기가 늘어요(하루 약 100~200).', false), // 329차
    ('guestOrder', '손님 폰 주문(QR)', '손님이 테이블 QR로 자기 폰에서 주문해요(직원이 수락해야 접수 — 주문 화면은 3~4단계에서 열려요). 먼저 위 \'손님 폰(QR) 게임 목록\'과 test1에서 시험해 주세요. 서버 읽기가 더 늘어요(주문 1건당 약 40).', false), // 329차
    ('aiGameInfo', '게임 설명 AI(Claude)', '게임 정보 채우기의 AI 요약·4개 언어 설명을 켜요. 끄면 이 매장은 AI를 안 불러요(BGG 영어 이름 채우기는 그대로). 쓴 만큼 아래 AI 크레딧에서 빠져요.', true), // 338차
    ('aiTranslate', '자동 번역(Claude)', '메뉴·공지·이벤트·장르·룰 영상 목차 등을 Claude(Sonnet)가 영어·중국어·일본어로 번역해요. 끄면 Claude는 안 부르고 아래 \'구글 번역\'으로만 번역해요(구글도 끄면 새 글이 번역되지 않아 외국어 패드에는 한국어로 보여요). 쓴 만큼 아래 AI 크레딧에서 빠져요.', true), // 338차
    ('googleTranslate', '구글 번역', '번역을 구글 번역으로 해요. Claude 번역이 꺼졌거나 한도가 끝났거나 실패했을 때의 대체이기도 해요. 월 50만 자까지는 구글에서 무료(프로젝트 전체)이고 그 위는 100만 자에 \$20이에요. 쓴 글자는 아래 AI 크레딧에서 1글자 0.02크레딧으로 세요.', true), // 341차
    ('pcPos', 'PC 포스 연동', '다른 회사 단말기 대신 고도리 PC 포스 프로그램과 연동하는 매장이에요. 켜면 관리자 웹 메뉴에 \'노출 범위\'(패드·포스)와 \'포스용 이름\' 칸이 보여요. 토스 POS 연동과 한 매장에 같이 쓰지 않아요. 기존 패드 매장(플랫폼6)은 켜지 마세요.', false), // 392차
    ('qrOnly', 'QR 전용 매장(패드 없음)', '패드 없이 QR만 쓰는 새 매장이에요. 켜면 관리자 웹에서 이벤트 관리·공지 관리·홈 화면 꾸미기·패드 공지 보내기·방 현황판 탭이 숨겨져요(음식 메뉴·보드게임·번역·주문 기록 등은 그대로). 끄면 바로 다시 보여요. 기존 패드 매장은 켜지 마세요.', false), // 330차
  ];

  bool _featureOn(Map<String, dynamic> s, String key, bool fallback) {
    final f = s['features'] is Map ? s['features'] as Map : const {};
    return f[key] is bool ? f[key] as bool : fallback;
  }

  Future<void> _openSettings(Map<String, dynamic> s) async {
    final id = s['id'] as String;
    final name = (s['name'] ?? '').toString().isEmpty ? id : '${s['name']}';
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final busy = _busy.contains(id);
          Widget row((String, String, String, bool) d) {
            final on = _featureOn(s, d.$1, d.$4);
            return Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: kAdminBorder))),
              child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(d.$2, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                    const SizedBox(height: 2),
                    Text(d.$3, style: const TextStyle(color: kAdminMuted, fontSize: 12, height: 1.4)),
                  ]),
                ),
                const SizedBox(width: 12),
                Switch(
                  value: on,
                  activeTrackColor: _green,
                  onChanged: busy
                      ? null
                      : (v) async {
                          await _setFeature(s, d.$1, v);
                          if (ctx.mounted) setD(() {});
                        },
                ),
              ]),
            );
          }

          return ToolDialogShell(
            icon: Icons.tune,
            title: '$name — 설정',
            subtitle: '아이디 $id',
            width: 640,
            children: [
              const ToolHeading('기능 켜기·끄기'),
              for (final d in _featureDefs) row(d),
              const SizedBox(height: 16),
              const ToolHeading('AI 크레딧 (이번 달)'),
              OpsCreditsRow(storeId: id), // 338차
              if (_featureOn(s, 'tossPos', false)) ...[
                const SizedBox(height: 16),
                const ToolHeading('토스 POS 연결'),
                OpsTossRow(
                  storeId: id,
                  overview: _toss,
                  onChanged: () {
                    _loadToss().then((_) {
                      if (ctx.mounted) setD(() {});
                    });
                  },
                ),
              ],
            ],
            actions: [ToolDialogButton(label: '닫기', primary: true, onPressed: () => Navigator.pop(ctx))],
          );
        },
      ),
    );
  }

  /// 카드에 보이는 '켜진 기능' 배지 (바꾸려면 [설정])
  Widget _featureBadges(Map<String, dynamic> s) {
    final on = [for (final d in _featureDefs) if (_featureOn(s, d.$1, d.$4)) d.$2.replaceAll(RegExp(r'\(.*\)'), '').trim()];
    if (on.isEmpty) return const Text('켜진 기능 없음', style: TextStyle(color: kAdminMuted, fontSize: 13));
    return Wrap(spacing: 6, runSpacing: 6, children: [for (final t in on) AdminBadge(t, color: kAdminInfo)]);
  }

  Widget _statusChip(String status) {
    const labels = {'pending': '승인 대기', 'active': '운영 중', 'suspended': '정지됨', 'rejected': '거절됨'};
    const colors = {'pending': kAdminWarn, 'active': kAdminOk, 'suspended': kAdminDanger, 'rejected': kAdminMuted};
    return AdminBadge(labels[status] ?? status, color: colors[status] ?? kAdminMuted);
  }

  Widget _card(Map<String, dynamic> s) {
    final id = s['id'] as String;
    final status = s['status'] as String? ?? 'active';
    final busy = _busy.contains(id);
    final canOpen = status == 'pending' || status == 'rejected' || status == 'suspended';
    final tools = <Widget>[
      if (status == 'pending')
        AdminToolButton(icon: Icons.close, label: '거절', onPressed: busy ? null : () => _act(s, 'rejected')),
      if (status == 'active')
        AdminToolButton(icon: Icons.pause_circle_outline, label: '정지', color: kAdminDanger, onPressed: busy ? null : () => _act(s, 'suspended')),
      if (status == 'pending' || status == 'rejected')
        AdminToolButton(icon: Icons.delete_outline, label: '삭제', color: kAdminDanger, onPressed: busy ? null : () => _act(s, 'delete')),
      if (status == 'active' || status == 'suspended')
        AdminToolButton(icon: Icons.tune, label: '설정', onPressed: busy ? null : () => _openSettings(s)),
      if (status == 'active' || status == 'suspended')
        AdminToolButton(icon: Icons.edit_outlined, label: '이름 바꾸기', onPressed: busy ? null : () => _rename(s)),
      if (status == 'active' || status == 'suspended')
        AdminToolButton(icon: Icons.key_outlined, label: '비밀번호 초기화', onPressed: busy ? null : () => _resetPasswords(s)), // 216차
      if (status == 'suspended')
        AdminToolButton(icon: Icons.delete_forever_outlined, label: '매장 삭제', color: kAdminDanger, onPressed: busy ? null : () => _deleteAll(s)),
    ];
    final buttons = <Widget>[
      if (canOpen)
        AdminPrimaryButton(
          icon: Icons.check,
          label: status == 'suspended' ? '다시 열기' : '승인',
          color: kAdminOk,
          onPressed: busy ? null : () => _act(s, 'active'),
        ),
      if (tools.isNotEmpty) AdminToolGroup(children: tools),
    ];
    final owner = [s['ownerName'], s['phone']].where((v) => (v ?? '').toString().isNotEmpty).join(' · ');
    return AdminPanel(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(18),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Flexible(
                      child: Text('${(s['name'] ?? '').toString().isEmpty ? '(이름 없음)' : s['name']}',
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis),
                    ),
                    const SizedBox(width: 10),
                    _statusChip(status),
                  ]),
                  const SizedBox(height: 6),
                  SelectableText('아이디 $id${owner.isEmpty ? '' : '   ·   $owner'}', style: const TextStyle(color: Colors.black87)),
                  const SizedBox(height: 4),
                  Text(
                    '가입 ${_date(s['signedUpAt'] ?? s['createdAt'])}'
                    '${s['statusChangedAt'] != null ? '  ·  상태 변경 ${_date(s['statusChangedAt'])}' : ''}'
                    '${s['migratedFromLegacy'] == true ? '  ·  예전 데이터에서 옮김' : ''}'
                    '  ·  룰 영상 ${_n(_num(s['r2Files']))}개 ${_gb(_num(s['r2Bytes']))}',
                    style: const TextStyle(color: Colors.black54, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  _featureBadges(s),
                ],
              ),
            ),
            const SizedBox(width: 12),
            if (busy)
              const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
            else
              Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: buttons),
          ],
        ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
        if (snap.hasError) return _ErrorBox(message: '${snap.error}', onRetry: _reload);
        final list = snap.data ?? const [];
        final count = <String, int>{};
        for (final s in list) {
          count[s['status'] as String? ?? 'active'] = (count[s['status'] as String? ?? 'active'] ?? 0) + 1;
        }
        return ListView(
          padding: const EdgeInsets.all(24),
          children: [
            AdminPageHeader(
              icon: Icons.storefront_outlined,
              title: '매장 ${list.length}곳',
              subtitle: '승인 대기 ${count['pending'] ?? 0} · 운영 중 ${count['active'] ?? 0} · 정지 ${count['suspended'] ?? 0} · 거절 ${count['rejected'] ?? 0}',
              actions: [
                AdminToolGroup(children: [AdminToolButton(icon: Icons.refresh, label: '새로고침', onPressed: _reload)]),
              ],
            ),
            const SizedBox(height: 16),
            if (list.isEmpty) const AdminEmpty(icon: Icons.storefront_outlined, title: '아직 가입한 매장이 없어요.'),
            for (final s in OpsPager.slice(list, _page, _pageSize)) _card(s),
            OpsPager(page: _page, total: list.length, pageSize: _pageSize, onPage: (v) => setState(() => _page = v)),
          ],
        );
      },
    );
  }
}

class _ErrorBox extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorBox({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: ToolNotice(text: message, kind: ToolNoticeKind.danger)),
        const SizedBox(height: 12),
        AdminToolGroup(children: [AdminToolButton(icon: Icons.refresh, label: '다시 시도', onPressed: onRetry)]),
      ]),
    );
  }
}

/// 303차: R2 룰 영상 용량·요청·월 예상 요금 계산 (매장별 합계 → 전체)
class _R2Calc {
  _R2Calc(List stores, int days, {double sharedBytes = 0, double sharedFiles = 0}) {
    var b = sharedBytes, f = sharedFiles, p = 0.0, u = 0.0; // 공용 영상 용량도 R2에 같이 저장됨
    for (final s in stores) {
      final m = s as Map;
      final t = (m['totals'] as Map?) ?? const {};
      b += _num(m['r2Bytes']).toDouble();
      f += _num(m['r2Files']).toDouble();
      p += _num(t['videoPlays']).toDouble();
      u += _num(t['videoUploads']).toDouble();
    }
    bytes = b;
    files = f;
    plays = p;
    uploads = u;
    gb = b / (1024 * 1024 * 1024);
    final perMonth = days > 0 ? 30 / days : 1.0;
    classAMonth = u * OpsPricing.r2ClassAPerUploadEst * perMonth;
    classBMonth = p * OpsPricing.r2ClassBPerPlayEst * perMonth;
    storageCost = gb > OpsPricing.r2FreeGb ? (gb - OpsPricing.r2FreeGb) * OpsPricing.r2PerGbMonth : 0.0;
    classACost = classAMonth > OpsPricing.r2FreeClassAPerMonth
        ? (classAMonth - OpsPricing.r2FreeClassAPerMonth) / 1e6 * OpsPricing.r2ClassAPerMillion
        : 0.0;
    classBCost = classBMonth > OpsPricing.r2FreeClassBPerMonth
        ? (classBMonth - OpsPricing.r2FreeClassBPerMonth) / 1e6 * OpsPricing.r2ClassBPerMillion
        : 0.0;
  }

  late final double bytes, files, plays, uploads, gb, classAMonth, classBMonth, storageCost, classACost, classBCost;

  /// 한 달 예상 요금 (저장 + 쓰기 요청 + 읽기 요청)
  double get monthCost => storageCost + classACost + classBCost;
}

// ───────────────────────── 이용 통계 ─────────────────────────

class _UsageTab extends StatefulWidget {
  const _UsageTab();

  @override
  State<_UsageTab> createState() => _UsageTabState();
}

class _UsageTabState extends State<_UsageTab> {
  // 309차: 오른쪽 '현재 위치' 목차 — 누르면 그 구역으로 이동, 스크롤하면 지금 보는 구역이 표시됨
  static const _secNames = ['예상 비용 한눈에', '무료 한도 (Firestore)', '시간대별 읽기', 'Firebase 전체', '룰 영상 R2 요금', '그 밖의 서비스', '매장별'];
  final _scroll = ScrollController();
  final _listKey = GlobalKey();
  final _secKeys = [for (var i = 0; i < _secNames.length; i++) GlobalKey()];
  int _cur = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    final top = (_listKey.currentContext?.findRenderObject() as RenderBox?)?.localToGlobal(Offset.zero).dy ?? 0;
    var next = 0;
    for (var i = 0; i < _secKeys.length; i++) {
      final box = _secKeys[i].currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      if (box.localToGlobal(Offset.zero).dy - top <= 140) next = i;
    }
    final px = _scroll.hasClients ? _scroll.position : null;
    if (px != null && px.maxScrollExtent > 0 && px.pixels >= px.maxScrollExtent - 4) next = _secKeys.length - 1;
    if (next != _cur) setState(() => _cur = next);
  }

  Future<void> _goSec(int i) async {
    final ctx = _secKeys[i].currentContext;
    if (ctx == null) return;
    setState(() => _cur = i);
    await Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
  }

  /// 오른쪽 목차 (넓은 화면)
  Widget _tocPanel() => AdminPanel(
        title: '이 화면',
        subtitle: '누르면 이동',
        margin: EdgeInsets.zero,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < _secNames.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Material(
                color: i == _cur ? kAdminAccentSoft : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => _goSec(i),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    child: Text(_secNames[i],
                        style: TextStyle(
                            fontSize: 13, fontWeight: i == _cur ? FontWeight.w800 : FontWeight.w500, color: i == _cur ? kAdminAccent : kAdminMuted)),
                  ),
                ),
              ),
            ),
        ]),
      );

  /// 좁은 화면: 위쪽 바로가기 칩
  Widget _tocChips() => Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          for (var i = 0; i < _secNames.length; i++) ToolChip(label: _secNames[i], selected: i == _cur, onTap: () => _goSec(i)),
        ]),
      );

  int _storePage = 0; // 309차: 매장별 표 쪽 넘기기
  static const _storePageSize = 10;
  int _days = 30;
  late Future<(Map<String, dynamic>, Map<String, dynamic>)> _future = _load();
  String? _recounting;
  double _sharedBytes = 0; // 공용 룰 영상 용량(매장별 r2Bytes에는 안 들어 있음)
  double _sharedFiles = 0;
  List<Map<String, dynamic>> _hourRows = []; // 324차: 시간대별 읽기 [{hour(UTC 'YYYY-MM-DDTHH'), reads}]
  String? _hourErr;
  String? _limitDate; // 325차: 무료 한도 게이지에 보여 줄 날짜(UTC 날짜 'YYYY-MM-DD'), null이면 가장 최근 날

  Future<(Map<String, dynamic>, Map<String, dynamic>)> _load() async {
    final results = await Future.wait([
      OpsService.usage(_days),
      OpsService.projectUsage(_days),
      // 공용 영상 용량 — 못 가져와도 나머지 통계는 보여 줌
      OpsService.sharedVideos().then<Map<String, dynamic>>((v) => v, onError: (_) => <String, dynamic>{}),
      // 시간대별 읽기 — 못 가져와도 나머지는 보여 줌
      OpsService.hourlyReads(72).then<Map<String, dynamic>>((v) => v, onError: (e) => <String, dynamic>{'hours': [], 'error': '$e'}),
    ]);
    final hv = results[3];
    _hourRows = [for (final h in (hv['hours'] as List? ?? const [])) if (h is Map) Map<String, dynamic>.from(h)];
    _hourErr = hv['error'] == null ? null : '${hv['error']}';
    final sv = results[2];
    _sharedBytes = _num(sv['totalBytes']).toDouble();
    _sharedFiles = 0;
    for (final v in (sv['videos'] as List? ?? const [])) {
      if (v is Map) {
        if (v['q1080'] is Map) _sharedFiles++;
        if (v['q720'] is Map) _sharedFiles++;
      }
    }
    return (results[0], results[1]);
  }

  void _reload() => setState(() {
        _storePage = 0;
        _future = _load();
      });

  Future<void> _recount(String id) async {
    setState(() => _recounting = id);
    try {
      final r = await OpsService.recountR2(id);
      if (mounted) _toast(context, '$id: 룰 영상 ${_n(_num(r['r2Files']))}개, ${_gb(_num(r['r2Bytes']))} (게임 ${_n(_num(r['games']))}개 읽음)');
      _reload();
    } on OpsException catch (e) {
      if (mounted) _toast(context, e.message);
    } finally {
      if (mounted) setState(() => _recounting = null);
    }
  }

  Widget _section(String title, String? sub, List<Widget> children, {Key? key, Widget? trailing}) {
    return KeyedSubtree(
      key: key,
      child: AdminPanel(
        title: title,
        subtitle: sub,
        trailing: trailing,
        margin: const EdgeInsets.only(bottom: 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
      ),
    );
  }

  Widget _tile(String label, String value, {String? note, Color? color}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: const Color(0xFFF6F7F9), borderRadius: BorderRadius.circular(10), border: Border.all(color: kAdminBorder)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(color: kAdminMuted, fontSize: 13)),
        const SizedBox(height: 6),
        Text(value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: color ?? kAdminAccent)),
        if (note != null) ...[const SizedBox(height: 4), Text(note, style: const TextStyle(color: Colors.black45, fontSize: 12))],
      ]),
    );
  }

  /// 하루 무료 사용량을 빼고 날마다 계산해 더함
  double _dailyCost(List days, String key, int freePerDay, double per100k) {
    var cost = 0.0;
    for (final d in days) {
      final over = _num((d as Map)[key]) - freePerDay;
      if (over > 0) cost += over / 100000 * per100k;
    }
    return cost;
  }

  // 303차: 예상 비용 도우미 — 이용 통계 여러 구역이 같은 식을 씀
  double _fsCost(List days) =>
      _dailyCost(days, 'firestoreReads', OpsPricing.firestoreFreeReadsPerDay, OpsPricing.firestoreReadPer100k) +
      _dailyCost(days, 'firestoreWrites', OpsPricing.firestoreFreeWritesPerDay, OpsPricing.firestoreWritePer100k) +
      _dailyCost(days, 'firestoreDeletes', OpsPricing.firestoreFreeDeletesPerDay, OpsPricing.firestoreDeletePer100k);

  double _runCost(Map<String, dynamic> totals) {
    final req = _num(totals['functionRequests']);
    final freeReq = OpsPricing.runFreeRequestsPerMonth * _days / 30;
    return req > freeReq ? ((req - freeReq) / 1e6 * OpsPricing.runPerMillion).toDouble() : 0.0;
  }

  double _storageCost(Map<String, dynamic> totals) =>
      (_num(totals['storageSentBytes']) / (1024 * 1024 * 1024) * OpsPricing.storageEgressPerGb).toDouble();

  double _hostingCost(num bytes) {
    final gb = bytes / (1024 * 1024 * 1024);
    final free = OpsPricing.hostingFreeGbPerMonth * _days / 30;
    return gb > free ? ((gb - free) * OpsPricing.hostingEgressPerGb).toDouble() : 0.0;
  }

  double _aiCost(num calls) => (calls * OpsPricing.claudeCostPerCall).toDouble();

  num _sumTotals(List stores, String key) =>
      stores.fold<num>(0, (a, s) => a + _num(((s as Map)['totals'] as Map? ?? {})[key]));

  /// 무료 한도 사용률 막대 — 70% 넘으면 빨간 경고
  Widget _meter(String label, double pct, String detail, {String? note, String? foot, double footPct = 0, VoidCallback? onFoot}) {
    final color = _usageColor(pct);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: const Color(0xFFF6F7F9), borderRadius: BorderRadius.circular(10), border: Border.all(color: kAdminBorder)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(label, style: const TextStyle(color: Colors.black54, fontSize: 13))),
          Text('${pct.toStringAsFixed(pct < 10 ? 1 : 0)}%', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: color)),
        ]),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: (pct / 100).clamp(0.0, 1.0).toDouble(),
            minHeight: 10,
            backgroundColor: const Color(0xFFE2E4E9),
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
        const SizedBox(height: 6),
        Text(detail, style: const TextStyle(fontSize: 13, color: _ink)),
        if (note != null) ...[const SizedBox(height: 2), Text(note, style: const TextStyle(color: Colors.black45, fontSize: 12))],
        if (foot != null) ...[
          const SizedBox(height: 6),
          InkWell(
            onTap: onFoot,
            child: Text(foot, style: TextStyle(fontSize: 12, color: footPct >= 70 ? _red : Colors.black54, fontWeight: footPct >= 70 ? FontWeight.w700 : FontWeight.w400, decoration: onFoot == null ? null : TextDecoration.underline)),
          ),
        ],
        if (pct >= 70) ...[
          const SizedBox(height: 4),
          const Text('⚠ 70% 넘음 — 새 기능을 더하기 전에 줄일 방법부터', style: TextStyle(color: _red, fontSize: 12, fontWeight: FontWeight.w700)),
        ],
      ]),
    );
  }

  /// 서비스별 한 줄 (이름 · 사용량 · 예상 비용 · 설명)
  Widget _svcRow(String name, String usage, String cost, String note, {Color? costColor, bool head = false}) {
    final st = TextStyle(fontSize: 13, fontWeight: head ? FontWeight.bold : FontWeight.normal, color: _ink);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFEDEEF1)))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 230, child: Text(name, style: st.copyWith(fontWeight: FontWeight.w700))),
        SizedBox(width: 170, child: Text(usage, style: st)),
        SizedBox(width: 110, child: Text(cost, style: st.copyWith(fontWeight: FontWeight.w800, color: costColor ?? _ink))),
        Expanded(child: Text(note, style: TextStyle(fontSize: 12, color: head ? _ink : Colors.black54, height: 1.4, fontWeight: head ? FontWeight.bold : FontWeight.normal))),
      ]),
    );
  }

  /// 이 기간 예상 비용 한눈에
  List<Widget> _summary(List stores, Map<String, dynamic> project, _R2Calc r2) {
    final totals = Map<String, dynamic>.from(project['totals'] as Map? ?? {});
    final days = (project['days'] as List?) ?? const [];
    final fs = _fsCost(days);
    final run = _runCost(totals);
    final st = _storageCost(totals);
    final hostRaw = totals['hostingSentBytes'];
    final host = hostRaw == null ? 0.0 : _hostingCost(_num(hostRaw));
    final r2Period = r2.monthCost * _days / 30;
    final ai = _aiCost(_sumTotals(stores, 'aiCalls'));
    final secret = OpsPricing.secretFixedPerMonth * _days / 30;
    final sum = fs + run + st + host + r2Period + ai + secret;
    // 370차: Claude API 월 $100까지 무료로 본 합계 (기간이 30일이 아니면 일수/30으로 환산)
    final claudeFree = OpsPricing.claudeFreePerMonth * _days / 30;
    final aiFreed = ai < claudeFree ? ai : claudeFree;
    final sumFree = sum - aiFreed;
    Color level(double v) => v >= 5 ? _red : (v >= 1 ? _orange : _green);
    return [
      OpsCardGrid(minWidth: 210, children: [
        _tile('Firestore', _usd(fs), note: '무료 사용량 빼고 날마다 계산'),
        _tile('서버 함수', _usd(run), note: '요청 수만 (CPU 시간 빠짐)'),
        _tile('Firebase Storage 전송', _usd(st), note: '최대치 (무료분 안 뺌)'),
        _tile('Firebase Hosting 전송', hostRaw == null ? '-' : _usd(host), note: hostRaw == null ? '서버 업데이트 뒤부터 보여요' : '월 10GB 무료'),
        _tile('R2 룰 영상', _usd(r2Period), note: '저장 + 요청 (월 요금을 기간으로 환산)'),
        _tile('Claude API (게임 설명)', _usd(ai), color: level(ai), note: '추정 — 서버가 토큰 수를 안 세요'),
        _tile('Secret Manager', _usd(secret), note: '고정 (비밀값 6개 넘는 분)'),
        _tile('이 기간 예상 합계', _usd(sum), color: level(sum), note: '청구서와 다를 수 있음'),
        _tile('합계 (Claude 월 \$${OpsPricing.claudeFreePerMonth.toStringAsFixed(0)} 무료 적용)', _usd(sumFree),
            color: level(sumFree), note: 'Claude API ${_usd(ai)} 중 ${_usd(aiFreed)}를 무료로 뺌 (기간 ${_days}일 → 한도 ${_usd(claudeFree)})'),
      ]),
    ];
  }

  /// 무료 한도 게이지에 쓸 날짜 목록(날짜 순)과 지금 고른 날
  (List<Map<String, dynamic>>, String) _limitDays(Map<String, dynamic> project) {
    final days = [for (final d in (project['days'] as List? ?? const [])) if (d is Map) Map<String, dynamic>.from(d)];
    if (days.isEmpty) return (days, '');
    final last = '${days.last['date'] ?? ''}';
    final sel = (_limitDate != null && days.any((d) => '${d['date']}' == _limitDate)) ? _limitDate! : last;
    return (days, sel);
  }

  /// 무료 한도 박스 오른쪽 위 달력 버튼 — 날짜를 고르면 그날 사용량으로 게이지가 바뀜
  Widget? _limitsTrailing(Map<String, dynamic> project) {
    final (days, sel) = _limitDays(project);
    if (days.isEmpty) return null;
    final dates = {for (final d in days) '${d['date']}'};
    String fmt(DateTime t) => '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
    return OutlinedButton.icon(
      icon: const Icon(Icons.calendar_month_outlined, size: 18),
      label: Text(sel),
      onPressed: () async {
        final picked = await showDatePicker(
          context: context,
          initialDate: DateTime.parse(sel),
          firstDate: DateTime.parse('${days.first['date']}'),
          lastDate: DateTime.parse('${days.last['date']}'),
          selectableDayPredicate: (d) => dates.contains(fmt(d)),
          helpText: '사용량을 볼 날짜',
        );
        if (picked != null && mounted) setState(() => _limitDate = fmt(picked));
      },
    );
  }

  /// 무료 한도 사용률 (Firestore 하루 한도 대비) — 게이지는 고른 날(기본: 가장 최근 날), 아래 줄에 이 기간 가장 많았던 날
  List<Widget> _limits(Map<String, dynamic> project) {
    final (days, sel) = _limitDays(project);
    if (days.isEmpty) {
      return [const Text('아직 하루 값이 없어요. 새로고침해 보세요.', style: TextStyle(color: Colors.black54))];
    }
    final cur = days.firstWhere((d) => '${d['date']}' == sel);
    final isLast = '${days.last['date']}' == sel;
    const readLimit = OpsPricing.firestoreFreeReadsPerDay;
    const writeLimit = OpsPricing.firestoreFreeWritesPerDay;
    const deleteLimit = OpsPricing.firestoreFreeDeletesPerDay;
    double pct(num used, num limit) => limit > 0 ? (used / limit * 100).toDouble() : 0.0;
    var sumReads = 0.0;
    for (final d in days) {
      sumReads += _num(d['firestoreReads']).toDouble();
    }
    final avg = sumReads / days.length;
    final busy = avg * 1.5;
    // 이 기간 가장 많았던 날 (읽기·쓰기·삭제 각각) — 누르면 그 날짜로 게이지를 바꿈
    ({String foot, double p, String date}) peak(String key, num limit) {
      var best = -1.0;
      var date = '';
      for (final d in days) {
        final v = _num(d[key]).toDouble();
        if (v > best) {
          best = v;
          date = '${d['date']}';
        }
      }
      if (best < 0) best = 0;
      final p = pct(best, limit);
      return (foot: '이 기간 가장 많았던 날 $date · ${_n(best)} / ${_n(limit)} (${p.toStringAsFixed(p < 10 ? 1 : 0)}%)', p: p, date: date);
    }

    final pr = peak('firestoreReads', readLimit);
    final pw = peak('firestoreWrites', writeLimit);
    final pd = peak('firestoreDeletes', deleteLimit);
    final reads = _num(cur['firestoreReads']);
    final writes = _num(cur['firestoreWrites']);
    final deletes = _num(cur['firestoreDeletes']);
    final lateNote = isLast ? '아직 끝나지 않은 날이면 실제보다 적게 보여요' : null;
    return [
      OpsCardGrid(minWidth: 300, children: [
        _meter('읽기 · $sel', pct(reads, readLimit), '${_n(reads)} / ${_n(readLimit)}',
            note: lateNote, foot: pr.foot, footPct: pr.p, onFoot: pr.date == sel ? null : () => setState(() => _limitDate = pr.date)),
        _meter('읽기 · 바쁜 날 환산 (평균 × 1.5)', pct(busy, readLimit), '${_n(busy)} / ${_n(readLimit)}', note: '하루 평균 ${_n(avg)} · 판단 기준은 70%'),
        _meter('쓰기 · $sel', pct(writes, writeLimit), '${_n(writes)} / ${_n(writeLimit)}',
            foot: pw.foot, footPct: pw.p, onFoot: pw.date == sel ? null : () => setState(() => _limitDate = pw.date)),
        _meter('삭제 · $sel', pct(deletes, deleteLimit), '${_n(deletes)} / ${_n(deleteLimit)}',
            foot: pd.foot, footPct: pd.p, onFoot: pd.date == sel ? null : () => setState(() => _limitDate = pd.date)),
      ]),
    ];
  }

  /// 시간대별 읽기 막대 (한국 시간)
  List<Widget> _hourlyWidgets() {
    if (_hourRows.isEmpty) {
      return [
        Text(_hourErr != null ? '시간대별 값을 못 가져왔어요: $_hourErr' : '아직 시간별 값이 없어요. 새로고침해 보세요.',
            style: const TextStyle(color: kAdminMuted)),
      ];
    }
    DateTime kst(String h) {
      final p = RegExp(r'^(\d{4})-(\d{2})-(\d{2})T(\d{2})$').firstMatch(h);
      if (p == null) return DateTime.fromMillisecondsSinceEpoch(0);
      return DateTime.utc(int.parse(p[1]!), int.parse(p[2]!), int.parse(p[3]!), int.parse(p[4]!)).add(const Duration(hours: 9));
    }

    String label(DateTime t) => '${t.month}/${t.day} ${t.hour}시';
    final rows = [for (final r in _hourRows) (kst('${r['hour']}'), _num(r['reads']).toDouble())];
    var maxV = 0.0;
    var total = 0.0;
    for (final r in rows) {
      total += r.$2;
      if (r.$2 > maxV) maxV = r.$2;
    }
    final top = [...rows]..sort((a, b) => b.$2.compareTo(a.$2));
    final hot = {for (final r in top.take(3)) r.$1.millisecondsSinceEpoch};
    final perDay = <String, double>{};
    for (final r in rows) {
      final k = '${r.$1.month}/${r.$1.day}';
      perDay[k] = (perDay[k] ?? 0) + r.$2;
    }
    return [
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final e in top.take(5)) AdminBadge('${label(e.$1)} · ${_n(e.$2)}건', color: _orange, icon: Icons.bolt),
      ]),
      const SizedBox(height: 4),
      Text('위 5개가 가장 많이 읽힌 시간이에요. 3일 합계 ${_n(total)}건 · 날짜별(한국 날짜) ${perDay.entries.map((e) => '${e.key} ${_n(e.value)}').join(' · ')}',
          style: const TextStyle(color: kAdminMuted, fontSize: 12)),
      const SizedBox(height: 14),
      SizedBox(
        height: 170,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (final r in rows)
            Expanded(
              child: Tooltip(
                message: '${label(r.$1)} · ${_n(r.$2)}건',
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 1),
                  height: maxV > 0 ? (160 * r.$2 / maxV).clamp(2.0, 160.0) : 2.0,
                  decoration: BoxDecoration(
                    color: hot.contains(r.$1.millisecondsSinceEpoch) ? _orange : kAdminInfo,
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(2)),
                  ),
                ),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 4),
      SizedBox(
        height: 30,
        child: Row(children: [
          for (final r in rows)
            Expanded(
              child: r.$1.hour % 6 == 0
                  ? Stack(clipBehavior: Clip.none, children: [
                      Positioned(
                        left: 0,
                        child: Text(r.$1.hour == 0 ? '${r.$1.month}/${r.$1.day}' : '${r.$1.hour}시',
                            softWrap: false,
                            style: TextStyle(fontSize: 11, color: r.$1.hour == 0 ? Colors.black87 : kAdminMuted, fontWeight: r.$1.hour == 0 ? FontWeight.w700 : FontWeight.w400)),
                      ),
                    ])
                  : const SizedBox.shrink(),
            ),
        ]),
      ),
    ];
  }

  /// R2 룰 영상 요금
  List<Widget> _r2Widgets(_R2Calc r) {
    final pct = r.gb / OpsPricing.r2FreeGb * 100;
    String ex(double gb) => _usd((gb - OpsPricing.r2FreeGb) * OpsPricing.r2PerGbMonth);
    return [
      if (r.plays > 0 && r.bytes <= 0) ...[
        Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xFFFFF4E5), borderRadius: BorderRadius.circular(8)),
          child: Text(
            '⚠ 영상이 ${_n(r.plays)}번 재생됐는데 R2 저장 용량이 0이에요. 48차 전에 올린 영상은 용량이 안 세어져 있어서 그래요. '
            '아래 매장별 표의 "R2 다시 세기"를 누르면 실제 용량으로 바뀌어요 (게임 문서를 한 번 읽어요).',
            style: const TextStyle(color: _orange, fontSize: 13, height: 1.5),
          ),
        ),
      ],
      OpsCardGrid(minWidth: 300, children: [
        _meter('저장 용량 (무료 10GB)', pct, '${_gb(r.bytes)} / 10 GB', note: '${_n(r.files)}개 파일 (공용 영상 포함) · 10GB 넘으면 1GB당 월 \$0.015'),
        _tile('R2 월 예상 요금', _usd(r.monthCost),
            color: r.monthCost > 0 ? _orange : _green,
            note: '저장 ${_usd(r.storageCost)} · 쓰기 요청 ${_usd(r.classACost)} · 읽기 요청 ${_usd(r.classBCost)}'),
        _tile('쓰기 요청 (Class A) 추정', _n(r.classAMonth), note: '월 환산 · 무료 ${_n(OpsPricing.r2FreeClassAPerMonth)}/월 · 영상 올릴 때'),
        _tile('읽기 요청 (Class B) 추정', _n(r.classBMonth), note: '월 환산 · 무료 ${_n(OpsPricing.r2FreeClassBPerMonth)}/월 · 영상 재생 1번 = 약 ${OpsPricing.r2ClassBPerPlayEst}번 가정'),
        _tile('내려받기 전송', '무료', note: 'R2는 내보내기 요금이 없어요 · 이 기간 재생 ${_n(r.plays)}번'),
      ]),
      const SizedBox(height: 12),
      Text(
        '용량이 커지면 월 저장 요금(요청 요금 빼고): 50GB ${ex(50)} · 100GB ${ex(100)} · 500GB ${ex(500)} · 1TB ${ex(1024)}',
        style: const TextStyle(color: Colors.black54, fontSize: 13),
      ),
    ];
  }

  /// 그 밖에 비용이 나오는 서비스
  List<Widget> _others(List stores, Map<String, dynamic> totals) {
    final ai = _sumTotals(stores, 'aiCalls');
    final bgg = _sumTotals(stores, 'bggCalls');
    final aiCost = _aiCost(ai);
    final hostRaw = totals['hostingSentBytes'];
    final hostBytes = hostRaw == null ? null : _num(hostRaw);
    return [
      _svcRow('서비스', '이 기간 사용량', '예상 비용', '설명', head: true),
      _svcRow(
        'Claude API · 게임 설명 AI (Opus 5.5)',
        '${_n(ai)}번 호출',
        _usd(aiCost),
        '게임 정보 채우기(관리자 웹 보드게임 관리)에서 게임 하나당 1번 불러요. 서버가 토큰 수를 안 세서 추정이에요 — 호출 1번 입력 1,500 · 출력 1,500 토큰 가정(백만 토큰당 \$4 · \$20)으로 호출당 약 \$${OpsPricing.claudeCostPerCall.toStringAsFixed(3)}. '
            '실패·크레딧이 막힌 호출도 세고 다시 시도는 안 세서 실제와 다를 수 있어요. 정확한 값은 Anthropic 콘솔 → Usage.',
        costColor: aiCost >= 5 ? _red : (aiCost >= 1 ? _orange : null),
      ),
      _svcRow('Claude API · 메뉴·공지 번역 (Sonnet 5.5)', '집계 안 됨', '-', '메뉴·공지를 바꿔 저장할 때만 불러요(관리자 웹 로그인·저장 때 동기화). 호출 수를 아직 안 세요 — Anthropic 콘솔 → Usage에서 확인.'),
      _svcRow(
        'Firebase Hosting 전송',
        hostBytes == null ? '아직 못 가져옴' : _gb(hostBytes),
        hostBytes == null ? '-' : _usd(_hostingCost(hostBytes)),
        '웹(관리자·손님 패드·운영자) 파일을 내려받은 양. 월 10GB 무료, 넘으면 1GB당 \$0.15. 서버 업데이트 뒤부터 보여요.',
      ),
      _svcRow('Cloud Translation (구글 번역)', '집계 안 됨', '\$0', 'Claude 번역이 실패할 때만 대신 써요. 월 50만 자 무료.'),
      _svcRow('Secret Manager', '비밀값 약 9개', '${_usd(OpsPricing.secretFixedPerMonth)}/월', '비밀값 6개까지 무료, 넘는 개당 월 \$0.06. 고정 비용이에요.'),
      _svcRow('BGG 조회 (Apps Script 중계)', '${_n(bgg)}번', '\$0', '무료예요. 너무 잦으면 BGG가 막을 수 있어요.'),
      _svcRow('토스플레이스 Open API', '연동 매장 수만큼', '\$0', '10곳까지 무료. 11곳부터는 요금이 공개돼 있지 않아요 — 서비스를 키울 때 토스에 확인.'),
      _svcRow('ElevenLabs (게임 진행 음성)', '서버 밖', '-', '내 PC에서 음성을 만들 때만 써서 여기서는 못 세요. 구독 요금제는 ElevenLabs 사이트에서 확인.'),
      _svcRow('Cloud Run CPU·메모리 · Artifact Registry · Cloud Logging', '집계 안 됨', '-', '무료 한도가 넉넉해요(메뉴얼 모음\\서버 비용 총정리.md 1절). Google Cloud 콘솔 → 결제에서 확인.'),
    ];
  }

  List<Widget> _project(Map<String, dynamic> p) {
    final totals = Map<String, dynamic>.from(p['totals'] as Map? ?? {});
    final errors = Map<String, dynamic>.from(p['errors'] as Map? ?? {});
    final days = (p['days'] as List?) ?? const [];
    final reads = _num(totals['firestoreReads']), writes = _num(totals['firestoreWrites']), deletes = _num(totals['firestoreDeletes']);
    final fsCost = _fsCost(days);
    final req = _num(totals['functionRequests']);
    final runCost = _runCost(totals);
    final sent = _num(totals['storageSentBytes']);
    final stCost = _storageCost(totals);
    return [
      OpsCardGrid(minWidth: 210, children: [
        _tile('Firestore 읽기', _n(reads), note: '하루 평균 ${_n(days.isEmpty ? 0 : reads / days.length)} (무료 5만/일)'),
        _tile('Firestore 쓰기 · 삭제', '${_n(writes)} · ${_n(deletes)}', note: '무료 2만/일씩'),
        _tile('Firestore 예상 비용', _usd(fsCost), color: fsCost > 1 ? _red : _green, note: '무료 사용량 빼고 날마다 계산'),
        _tile('서버 함수 요청', _n(req), note: '예상 ${_usd(runCost.toDouble())} (CPU 시간 빠짐)'),
        _tile('Firebase Storage 전송', _gb(sent), note: '최대 ${_usd(stCost.toDouble())} (사진·예전 영상)'),
      ]),
      if (errors.isNotEmpty) ...[
        const SizedBox(height: 12),
        for (final e in errors.entries)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: SelectableText('⚠ ${e.key}: ${e.value}', style: const TextStyle(color: _red, fontSize: 13)),
          ),
      ],
    ];
  }

  Widget _storeTable(List stores, Map<String, dynamic> project, _R2Calc r2) {
    final rows = [for (final s in stores) Map<String, dynamic>.from(s as Map)];
    final appReadsAll = rows.fold<num>(0, (a, s) => a + _num((s['totals'] as Map? ?? {})['clientReads']));
    rows.sort((a, b) => _num((b['totals'] as Map? ?? {})['clientReads']).compareTo(_num((a['totals'] as Map? ?? {})['clientReads'])));
    final days = (project['days'] as List?) ?? const [];
    final pTotals = Map<String, dynamic>.from(project['totals'] as Map? ?? {});
    final fsCost = _fsCost(days);
    // 프로젝트 전체 하루 평균 읽기 (앱이 직접 세지 않은 읽기까지 포함) — 매장 몫으로 나눠 한도 점유를 봄
    final projReadsAvg = days.isEmpty ? 0.0 : _num(pTotals['firestoreReads']).toDouble() / days.length;
    DataCell c(String v) => DataCell(Text(v));
    final shownRows = OpsPager.slice(rows, _storePage, _storePageSize);
    final table = OpsHScroll(
      child: DataTable(
        columnSpacing: 18,
        horizontalMargin: 8,
        headingTextStyle: const TextStyle(fontWeight: FontWeight.bold, color: _ink),
        columns: const [
          DataColumn(label: Text('매장')),
          DataColumn(label: Text('R2')),
          DataColumn(label: Text('로그인'), numeric: true),
          DataColumn(label: Text('앱 읽기(추정)'), numeric: true),
          DataColumn(label: Text('읽기 비중'), numeric: true),
          DataColumn(label: Text('읽기 한도 점유(추정)'), numeric: true),
          DataColumn(label: Text('Firestore 비용(추정)'), numeric: true),
          DataColumn(label: Text('영상 재생'), numeric: true),
          DataColumn(label: Text('영상 전송(추정)'), numeric: true),
          DataColumn(label: Text('영상 올림'), numeric: true),
          DataColumn(label: Text('R2 저장'), numeric: true),
          DataColumn(label: Text('R2 월 요금(추정)'), numeric: true),
          DataColumn(label: Text('BGG'), numeric: true),
          DataColumn(label: Text('AI'), numeric: true),
          DataColumn(label: Text('AI 비용(추정)'), numeric: true),
          DataColumn(label: Text('합계(추정)'), numeric: true),
        ],
        rows: [
          for (final s in shownRows)
            () {
              final t = Map<String, dynamic>.from(s['totals'] as Map? ?? {});
              final reads = _num(t['clientReads']);
              final share = appReadsAll > 0 ? reads / appReadsAll : 0.0;
              final limitPct = projReadsAvg > 0 ? share * projReadsAvg / OpsPricing.firestoreFreeReadsPerDay * 100 : 0.0;
              final fs = fsCost * share;
              final aiCalls = _num(t['aiCalls']);
              final ai = _aiCost(aiCalls);
              final r2Bytes = _num(s['r2Bytes']);
              final r2Month = r2.bytes > 0 ? r2.storageCost * r2Bytes / r2.bytes : 0.0;
              final total = fs + ai + r2Month * _days / 30;
              final id = s['id'] as String;
              return DataRow(cells: [
                DataCell(Text('${s['name']}\n$id', style: const TextStyle(fontSize: 13))),
                DataCell(_recounting == id
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : AdminToolGroup(children: [AdminToolButton(icon: Icons.refresh, label: 'R2 다시 세기', onPressed: () => _recount(id))])),
                c(_n(_num(t['logins']))),
                c(_n(reads)),
                c(appReadsAll > 0 ? '${(share * 100).toStringAsFixed(0)}%' : '-'),
                DataCell(Text(
                  appReadsAll > 0 && projReadsAvg > 0 ? '${limitPct.toStringAsFixed(1)}%' : '-',
                  style: TextStyle(color: _usageColor(limitPct), fontWeight: FontWeight.w700),
                )),
                c(_usd(fs)),
                c(_n(_num(t['videoPlays']))),
                c(_gb(_num(t['videoBytesEst']))),
                c('${_n(_num(t['videoUploads']))}개'),
                c('${_gb(r2Bytes)} (${_n(_num(s['r2Files']))})'),
                c(_usd(r2Month)),
                c(_n(_num(t['bggCalls']))),
                c(_n(aiCalls)),
                c(_usd(ai)),
                DataCell(Text(_usd(total), style: const TextStyle(fontWeight: FontWeight.w800))),
              ]);
            }(),
        ],
      ),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      table,
      OpsPager(page: _storePage, total: rows.length, pageSize: _storePageSize, onPage: (v) => setState(() => _storePage = v)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<(Map<String, dynamic>, Map<String, dynamic>)>(
      future: _future,
      builder: (context, snap) {
        final header = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AdminPageHeader(
            icon: Icons.payments_outlined,
            title: '이용 통계',
            subtitle: '서버 이용량과 예상 비용 — 전부 추정치예요',
            actions: [
              AdminToolGroup(children: [AdminToolButton(icon: Icons.refresh, label: '새로고침', onPressed: _reload)]),
            ],
          ),
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerLeft,
            child: ToolSegment<int>(
              compact: true,
              options: const [(7, '7일', null), (30, '30일', null), (90, '90일', null)],
              value: _days,
              onChanged: (v) {
                _days = v;
                _reload();
              },
            ),
          ),
        ]);
        if (snap.connectionState != ConnectionState.done) {
          return ListView(padding: const EdgeInsets.all(24), children: [header, const SizedBox(height: 60), const Center(child: CircularProgressIndicator())]);
        }
        if (snap.hasError) {
          return ListView(padding: const EdgeInsets.all(24), children: [header, const SizedBox(height: 40), _ErrorBox(message: '${snap.error}', onRetry: _reload)]);
        }
        final (usage, project) = snap.data!;
        final stores = (usage['stores'] as List?) ?? const [];
        final pTotals = Map<String, dynamic>.from(project['totals'] as Map? ?? {});
        final r2 = _R2Calc(stores, _days, sharedBytes: _sharedBytes, sharedFiles: _sharedFiles);
        final wide = MediaQuery.sizeOf(context).width >= 1150;
        final list = ListView(
          key: _listKey,
          controller: _scroll,
          padding: const EdgeInsets.all(24),
          children: [
            header,
            if (!wide) _tocChips(),
            const SizedBox(height: 20),
            _section(
              '이 기간 예상 비용 한눈에',
              '서비스별 예상 비용과 합계예요. 전부 추정치라 정확한 청구 금액은 Google Cloud 콘솔 → 결제, Cloudflare·Anthropic 콘솔에서 확인하세요.',
              _summary(stores, project, r2),
              key: _secKeys[0],
            ),
            _section(
              '무료 한도 사용률 (Firestore)',
              'Firestore 무료 한도는 하루 단위예요(한국 시간 겨울 오후 5시, 여름 오후 4시에 리셋). 아래는 Google 집계(UTC 하루)라 몇 시간 어긋날 수 있어요. '
                  '70%를 넘으면 새 기능을 더하기 전에 줄일 방법부터 보세요(메뉴얼 모음\\서버 비용 총정리.md 4-2). 오른쪽 위 달력에서 날짜를 고르면 그날 사용량이 게이지에 나와요.',
              _limits(project),
              key: _secKeys[1],
              trailing: _limitsTrailing(project),
            ),
            _section(
              '시간대별 Firestore 읽기 (최근 3일)',
              '한국 시간 기준, 1시간마다 합친 프로젝트 전체 읽기예요(Google Cloud 집계, 몇 분 늦게 반영). 막대에 마우스를 올리면 시각과 건수가 보여요. '
                  '높게 솟은 시간에 무엇을 했는지(배포·패드 재시작·운영자 화면 열기·도구 실행) 맞춰 보세요.',
              _hourlyWidgets(),
              key: _secKeys[2],
            ),
            _section(
              'Firebase 전체 (Google Cloud 집계)',
              '프로젝트 전체 실제 사용량이에요(매장별로는 안 나뉨, UTC 하루 기준, 몇 분 늦게 반영). 비용은 위 기준으로 계산한 추정치예요. '
                  '정확한 청구 금액은 Google Cloud 콘솔 → 결제에서 확인하세요.',
              _project(project),
              key: _secKeys[3],
            ),
            _section(
              '룰 영상 서버 (Cloudflare R2) 요금',
              'R2는 내보내기(재생 전송)가 무료라 저장 용량이 비용의 대부분이에요. 요청 수(Class A·B)는 서버가 안 세서 영상 재생·올림 횟수로 추정했어요 — 정확한 값은 Cloudflare 대시보드 → R2 → Metrics.',
              _r2Widgets(r2),
              key: _secKeys[4],
            ),
            _section(
              '그 밖에 비용이 나오는 서비스',
              'Firebase·R2 말고 돈이 나갈 수 있는 서비스예요. 서버가 세는 것(Claude 게임 설명 AI · BGG · Hosting)은 숫자로, 못 세는 것은 어디서 확인하는지 적었어요.',
              _others(stores, pTotals),
              key: _secKeys[5],
            ),
            _section(
              '매장별 (${usage['from'] ?? ''} ~ 오늘, 한국 날짜)',
              '앱 읽기 = 패드·관리자 웹이 게임 목록·메뉴·주문 화면에서 직접 센 Firestore 읽기(추정, 기기 캐시는 뺌). '
                  '읽기 비중으로 Firestore 비용과 무료 한도 점유를 매장별로 나눠 봤어요(앱이 안 센 읽기도 같은 비율로 나눈 추정). 영상 전송은 재생할 때 처음 연 화질 파일 크기로 추정. '
                  'AI 비용은 호출 수로 추정, 합계는 Firestore + AI + R2 저장(월 요금을 기간으로 환산)이에요. '
                  'R2 저장 용량이 0인데 영상이 있으면(48차 전에 올린 영상) "R2 다시 세기"를 누르세요(게임 문서를 전부 한 번 읽음).',
              [_storeTable(stores, project, r2)],
              key: _secKeys[6],
            ),
          ],
        );
        if (!wide) return list;
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: list),
          SizedBox(width: 240, child: Padding(padding: const EdgeInsets.fromLTRB(0, 24, 24, 0), child: _tocPanel())),
        ]);
      },
    );
  }
}

// ───────────────────────── 설정 ─────────────────────────

class _SettingsTab extends StatefulWidget {
  const _SettingsTab();

  @override
  State<_SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<_SettingsTab> {
  final _pw = TextEditingController();
  final _pw2 = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _pw.dispose();
    _pw2.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final a = _pw.text.trim();
    if (a.length < 10) {
      _toast(context, '10자 이상으로 정해 주세요.');
      return;
    }
    if (a != _pw2.text.trim()) {
      _toast(context, '비밀번호 확인이 달라요.');
      return;
    }
    setState(() => _busy = true);
    try {
      await OpsService.changePassword(a);
      _pw.clear();
      _pw2.clear();
      if (mounted) _toast(context, '운영자 비밀번호를 바꿨어요.');
    } on OpsException catch (e) {
      if (mounted) _toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const AdminPageHeader(icon: Icons.settings_outlined, title: '설정', subtitle: '운영자 계정'),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: AdminPanel(
              icon: Icons.lock_outline,
              title: '운영자 비밀번호 바꾸기',
              subtitle: '처음에 콘솔에서 글자로 넣은 비밀번호를 여기서 바꾸면 암호화된 값으로 저장돼요.',
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                TextField(controller: _pw, obscureText: true, enabled: !_busy, decoration: toolInput(label: '새 비밀번호 (10자 이상)')),
                const SizedBox(height: 12),
                TextField(controller: _pw2, obscureText: true, enabled: !_busy, decoration: toolInput(label: '한 번 더')),
                const SizedBox(height: 16),
                AdminPrimaryButton(icon: Icons.check, label: '바꾸기', onPressed: _busy ? null : _save),
              ]),
            ),
          ),
        ),
      ],
    );
  }
}

// 132차: 매장 이름 바꾸기 창
class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.id, required this.current});
  final String id;
  final String current;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _c = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  String get _name => _c.text.trim();
  bool get _ok => _name.isNotEmpty && _name.length <= 40 && _name != widget.current;

  @override
  Widget build(BuildContext context) {
    return ToolDialogShell(
      icon: Icons.edit_outlined,
      title: '${widget.id} — 매장 이름 바꾸기',
      width: 400,
      children: [
        TextField(
          controller: _c,
          autofocus: true,
          maxLength: 40,
          decoration: toolInput(label: '새 매장 이름'),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) {
            if (_ok) Navigator.pop(context, _name);
          },
        ),
        const ToolNotice(text: '손님 패드·관리자 웹에 보이는 이름이 바뀌어요. 매장 아이디(로그인)는 그대로예요.'),
      ],
      actions: [
        ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(context)),
        ToolDialogButton(label: '바꾸기', primary: true, onPressed: _ok ? () => Navigator.pop(context, _name) : null),
      ],
    );
  }
}

// 216차: 매장 비밀번호 초기화 창 — 바꿀 칸만 채움(빈 칸은 그대로). 규칙은 서버 app.js applyPasswords와 같게
class _PasswordResetDialog extends StatefulWidget {
  const _PasswordResetDialog({required this.id, required this.name});
  final String id;
  final String name;

  @override
  State<_PasswordResetDialog> createState() => _PasswordResetDialogState();
}

class _PasswordResetDialogState extends State<_PasswordResetDialog> {
  final _web = TextEditingController();
  final _pad = TextEditingController();
  final _pin = TextEditingController();
  bool _show = false;

  @override
  void dispose() {
    _web.dispose();
    _pad.dispose();
    _pin.dispose();
    super.dispose();
  }

  String? get _webErr {
    final v = _web.text.trim();
    return v.isEmpty || (v.length >= 6 && v.length <= 100) ? null : '6자 이상';
  }

  String? get _padErr {
    final v = _pad.text.trim();
    return v.isEmpty || (v.length >= 4 && v.length <= 50) ? null : '4~50자';
  }

  String? get _pinErr {
    final v = _pin.text.trim();
    return v.isEmpty || RegExp(r'^\d{4,10}$').hasMatch(v) ? null : '숫자 4~10자리';
  }

  Map<String, String> get _fields => {
        if (_web.text.trim().isNotEmpty) 'webPassword': _web.text.trim(),
        if (_pad.text.trim().isNotEmpty) 'padPassword': _pad.text.trim(),
        if (_pin.text.trim().isNotEmpty) 'pin': _pin.text.trim(),
      };

  bool get _ok => _fields.isNotEmpty && _webErr == null && _padErr == null && _pinErr == null;

  Widget _field(TextEditingController c, String label, String hint, String? err, {bool number = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: c,
          obscureText: !_show,
          keyboardType: number ? TextInputType.number : TextInputType.visiblePassword,
          autocorrect: false,
          enableSuggestions: false,
          decoration: toolInput(label: label).copyWith(helperText: hint, errorText: err),
          onChanged: (_) => setState(() {}),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final kicks = _pad.text.trim().isNotEmpty
        ? '★패드 비밀번호를 바꾸면 이 매장 손님 패드·관리자 패드가 모두 로그아웃돼요(새 비밀번호로 다시 로그인). 영업 중이면 나중에 하세요.'
        : _pin.text.trim().isNotEmpty
            ? '관리자 PIN을 바꾸면 관리자 패드(방 0)가 로그아웃돼요.'
            : '관리자 웹 비밀번호만 바꾸면 패드는 그대로예요.';
    return ToolDialogShell(
      icon: Icons.key_outlined,
      title: '${widget.id} — 비밀번호 초기화',
      subtitle: '${widget.name.isEmpty ? widget.id : widget.name} — 바꿀 칸만 채우세요. 빈 칸은 그대로예요.',
      width: 420,
      children: [
        _field(_web, '관리자 웹 비밀번호', '6자 이상 — 관리자 웹(godori-pad) 로그인', _webErr),
        _field(_pad, '패드 비밀번호', '4~50자 — 손님 패드·관리자 패드 로그인', _padErr),
        _field(_pin, '관리자 PIN', '숫자 4~10자리 — 패드 방 0', _pinErr, number: true),
        ToolCheckTile(value: _show, title: '입력한 글자 보기', onChanged: (v) => setState(() => _show = v)),
        const SizedBox(height: 8),
        ToolNotice(text: kicks, kind: _pad.text.trim().isNotEmpty ? ToolNoticeKind.danger : ToolNoticeKind.info),
      ],
      actions: [
        ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(context)),
        ToolDialogButton(label: '바꾸기', primary: true, onPressed: _ok ? () => Navigator.pop(context, _fields) : null),
      ],
    );
  }
}

// 132차: 매장 통째로 지우기 창 — 아이디를 똑같이 써야 버튼이 켜짐
class _DeleteStoreDialog extends StatefulWidget {
  const _DeleteStoreDialog({required this.id, required this.name});
  final String id;
  final String name;

  @override
  State<_DeleteStoreDialog> createState() => _DeleteStoreDialogState();
}

class _DeleteStoreDialogState extends State<_DeleteStoreDialog> {
  final TextEditingController _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final match = _c.text.trim() == widget.id;
    return ToolDialogShell(
      icon: Icons.delete_forever_outlined,
      title: '${widget.name.isEmpty ? widget.id : widget.name} — 매장을 완전히 지울까요?',
      width: 460,
      children: [
        const ToolNotice(
          kind: ToolNoticeKind.danger,
          text: '게임·메뉴·주문 기록·공지·이벤트·설정·통계, 올린 사진과 룰 영상이 모두 지워져요.\n'
              '되돌릴 수 없어요. 지운 뒤에는 같은 아이디로 다시 가입할 수 있어요.\n'
              '(공용 보관함으로 옮긴 영상은 남아요)',
        ),
        const SizedBox(height: 14),
        Text('확인을 위해 매장 아이디 "${widget.id}"를 똑같이 써 주세요.', style: const TextStyle(fontSize: 13)),
        const SizedBox(height: 8),
        TextField(
          controller: _c,
          autofocus: true,
          decoration: toolInput(hint: widget.id),
          onChanged: (_) => setState(() {}),
        ),
      ],
      actions: [
        ToolDialogButton(label: '취소', onPressed: () => Navigator.pop(context, false)),
        ToolDialogButton(label: '완전히 지우기', primary: true, onPressed: match ? () => Navigator.pop(context, true) : null),
      ],
    );
  }
}

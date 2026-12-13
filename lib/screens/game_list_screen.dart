import 'package:boardpad/l10n/guest_language.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:boardpad/widgets/app_network_image.dart';
import 'package:boardpad/utils/image_helper.dart';
import 'package:boardpad/utils/game_meta.dart';
import 'package:boardpad/utils/hangul_search.dart';
import 'package:boardpad/widgets/home/home_theme.dart';
import 'package:boardpad/widgets/pad_shell.dart';
import 'package:boardpad/widgets/rule_video_player.dart';
import 'package:boardpad/widgets/rulebook_viewer.dart';
import 'package:boardpad/services/store_scope.dart';
import 'package:boardpad/services/game_catalog.dart';
import 'package:boardpad/services/insight_service.dart';
import 'package:boardpad/services/companion_settings.dart';
import 'package:boardpad/widgets/companion/companion_hub.dart';

class GameListScreen extends StatefulWidget {
  final String initialSearchQuery;
  final int? roomNumber;
  // 메인 화면 바로가기에서 미리 걸어 둘 필터 (없으면 전체)
  final String? initialTab;
  final String? initialGenre;
  final String? initialPlayers;
  final String? initialDifficulty;

  const GameListScreen({
    super.key,
    this.initialSearchQuery = '',
    this.roomNumber,
    this.initialTab,
    this.initialGenre,
    this.initialPlayers,
    this.initialDifficulty,
    this.initialGameId,
  });

  /// 134차: 열자마자 이 게임의 상세 창을 띄움 (홈 '랜덤 게임 뽑기'·'새로 들어온 게임' 위젯)
  final String? initialGameId;

  @override
  State<GameListScreen> createState() => _GameListScreenState();
}

class _GameListScreenState extends State<GameListScreen> {
  String selectedTab = '전체';
  String selectedGenre = '전체';
  String searchQuery = '';
  late TextEditingController _searchController;

  String? selectedPlayers;
  String? selectedTime;
  String? selectedDifficulty;

  // ── 가나다순 목록 + 왼쪽 초성 줄 (159차: 끝없이 반복하던 것을 끔 — 맨 아래에서 멈춤) ──
  final ScrollController _scroll = ScrollController();
  List<String> _railGroups = []; // 지금 목록에 있는 초성 (순서대로)
  Map<String, int> _groupFirstRow = {}; // 초성 → 처음 나오는 줄 번호 (한 바퀴 안)
  List<String> _rowGroup = []; // 줄 번호 → 그 줄 첫 게임의 초성
  double _cycleH = 0; // 목록 전체 높이 (159차부터 한 바퀴 = 목록 전체, 반복 없음)
  // 스크롤 중 바뀌는 값은 따로 두어 목록 전체를 다시 그리지 않음 (부드러운 스크롤)
  final ValueNotifier<String?> _currentGroup = ValueNotifier(null);
  final ValueNotifier<bool> _railVisible = ValueNotifier(false);
  bool _railHeld = false; // 초성 줄을 누르고 있는 동안은 숨기지 않음
  bool _jumping = false;
  Timer? _railTimer;

  // 필터·정렬 결과 보관 (데이터나 필터가 바뀔 때만 다시 계산)
  Object? _sortedKey;
  List<Map<String, dynamic>> _sortedGames = [];
  List<String> _sortedGroups = [];

  static const double _cardH = 212; // 155차: 목록형 한 줄 높이 (예전 바둑판 카드 300) · 159차: 글자를 키워서 200 → 212
  static const double _gap = 16;
  static const double _rowStride = _cardH + _gap;
  static const double _endPad = 24; // 159차: 목록 맨 아래 여백

  Future<List<Map<String, dynamic>>>? _gamesFuture;
  late final Stream<DocumentSnapshot> _genreStream =
      StoreScope.col('settings').doc('genres').snapshots();

  final List<String> playerOptions = ['2인전용', '2인이상', '3인이상', '4인이상', '5인이상', '6인이상'];
  final List<String> timeOptions = ['15분 이하', '15분 ~ 30분', '30분 ~ 1시간', '1시간 이상'];
  // 299차: 난이도 단계는 매장이 정함 (utils/difficulty_config.dart) — 값은 단계의 고유 key, 화면에는 매장이 정한 이름
  List<String> get difficultyOptions => difficultyKeys;

  @override
  void initState() {
    super.initState();
    searchQuery = widget.initialSearchQuery;
    selectedTab = widget.initialTab ?? '전체';
    selectedGenre = widget.initialGenre ?? '전체';
    selectedPlayers = widget.initialPlayers;
    selectedDifficulty = widget.initialDifficulty;
    _searchController = TextEditingController(text: widget.initialSearchQuery);
    _gamesFuture = _fetchGames();
    // 210차: 게임 진행 도구 보이기 설정(홈을 거치지 않고 열었을 때) — 읽고 나면 다시 그림
    CompanionSettings.ensure().then((_) {
      if (mounted) setState(() {});
    });
    GameCatalog.revision.addListener(_onCatalogChanged);
    // 299차: 매장이 정한 난이도 이름·색 (이미 읽는 매장 정보 문서 — 60분 안에는 다시 안 읽음)
    DifficultyConfig.ensureLoaded();
    DifficultyConfig.revision.addListener(_onDifficultyChanged);
    final openId = widget.initialGameId;
    if (openId != null) {
      _gamesFuture!.then((games) {
        final game = games.where((g) => g['_docId']?.toString() == openId).firstOrNull;
        if (game == null) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _showDetail(<String, dynamic>{...game});
        });
      });
    }
  }

  void _onDifficultyChanged() {
    if (mounted) setState(() {});
  }

  // 관리자가 '손님 앱 새로고침'을 누르면(settings/appRefresh) GameCatalog가 알려 줌 → 다시 받기
  void _onCatalogChanged() {
    if (mounted) setState(() => _gamesFuture = _fetchGames());
  }

  // 게임 목록: 하루 1번만 Firestore에서 받고 그날은 패드에 저장한 것을 씀 (92차, game_catalog.dart)
  Future<List<Map<String, dynamic>>> _fetchGames() => GameCatalog.load();

  @override
  void dispose() {
    _railTimer?.cancel();
    _scroll.dispose();
    _currentGroup.dispose();
    _railVisible.dispose();
    _searchController.dispose();
    GameCatalog.revision.removeListener(_onCatalogChanged);
    DifficultyConfig.revision.removeListener(_onDifficultyChanged);
    super.dispose();
  }

  // 인원 필터 로직: "2인전용" = 최대 2명, "N인이상" = 최대 인원 >= N
  bool _matchesPlayerFilter(String? playersStr, String? filter) {
    if (filter == null) return true;
    if (playersStr == null || playersStr.isEmpty) return true;
    final regex = RegExp(r'(\d+)');
    final matches = regex.allMatches(playersStr).toList();
    if (matches.isEmpty) return true;

    if (filter == '2인전용') {
      final nums = matches.map((m) => int.parse(m.group(1)!)).toList();
      if (nums.length == 1) return nums[0] == 2;
      return nums.first == 2 && nums.last == 2;
    } else {
      final filterNum = int.tryParse(filter.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      final maxPlayers = int.parse(matches.last.group(1)!);
      return maxPlayers >= filterNum;
    }
  }

  // 소요시간 문자열을 분(int)으로 변환
  int _parseMinutes(String timeStr) {
    int total = 0;
    final hourMatch = RegExp(r'(\d+)\s*시간').firstMatch(timeStr);
    final minMatch = RegExp(r'(\d+)\s*분').firstMatch(timeStr);
    if (hourMatch != null) total += int.parse(hourMatch.group(1)!) * 60;
    if (minMatch != null) total += int.parse(minMatch.group(1)!);
    return total;
  }

  // 소요시간 범위 필터 로직
  bool _matchesTimeFilter(String? timeStr, String? filter) {
    if (filter == null) return true;
    if (timeStr == null || timeStr.isEmpty) return true;
    final minutes = _parseMinutes(timeStr);
    if (minutes == 0) return true;
    switch (filter) {
      case '15분 이하':
        return minutes <= 15;
      case '15분 ~ 30분':
        return minutes > 15 && minutes <= 30;
      case '30분 ~ 1시간':
        return minutes > 30 && minutes <= 60;
      case '1시간 이상':
        return minutes > 60;
      default:
        return true;
    }
  }

  // 룰 영상: 매장 영상이 있으면 앱 안에서, 없으면 유튜브 (rule_video_player.dart)
  Future<void> _launchVideo(BuildContext context, Map<String, dynamic> game) => openRuleVideo(context, game);

  // 필터·검색이 바뀌면 목록 맨 위로
  void _resetPage() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  // 스크롤 위치 → 지금 맨 위 줄의 초성 (몇 바퀴째든 한 바퀴 안 위치로)
  void _updateCurrentGroup() {
    if (_jumping || _rowGroup.isEmpty || _cycleH <= 0 || !_scroll.hasClients) return;
    final within = (_scroll.offset + 24) % _cycleH;
    final row = (within / _rowStride).floor().clamp(0, _rowGroup.length - 1).toInt();
    _currentGroup.value = _rowGroup[row];
  }

  // 스크롤하면 초성 줄을 보여 주고, 멈추고 1.2초 뒤 숨김
  void _showRail() {
    _railTimer?.cancel();
    _railVisible.value = true;
    _railTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted && !_railHeld) _railVisible.value = false;
    });
  }

  // 초성을 누르면 지금 바퀴 안에서 그 초성의 첫 게임 줄로 이동
  void _jumpToGroup(String g, {bool animate = true}) {
    final row = _groupFirstRow[g];
    if (row == null || _cycleH <= 0 || !_scroll.hasClients) return;
    _currentGroup.value = g;
    // 159차: 반복 없는 목록 — 끝보다 더 내려가지 않게
    final target = (row * _rowStride).clamp(0.0, _scroll.position.maxScrollExtent).toDouble();
    if (!animate) {
      _scroll.jumpTo(target);
      return;
    }
    _jumping = true;
    _scroll
        .animateTo(target, duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic)
        .whenComplete(() => _jumping = false);
  }

  // 필터 + 가나다순 정렬 (같은 데이터·같은 필터면 이전 결과 재사용)
  void _sortAndFilter(List<Map<String, dynamic>> data) {
    // 받아 온 목록(GameCatalog가 그날 같은 것을 돌려줌) 자체로 같은지 봄
    final key = Object.hash(identityHashCode(data), selectedTab, selectedGenre, searchQuery, selectedPlayers,
        selectedTime, selectedDifficulty);
    if (key == _sortedKey) return;
    _sortedKey = key;

    // 검색어 앞뒤 공백은 무시 — 공백만이면 전체 목록 (DEF-005, 91차)
    final query = searchQuery.trim().toLowerCase();
    // _docId: 룰 영상(R2) 재생 주소를 서버에서 받을 때 씀
    // (GameCatalog가 '_docId'를 이미 넣어 둠, 원본을 건드리지 않게 사본으로)
    final filtered = data.map((d) => <String, dynamic>{...d}).where((game) {
      // isAvailable 필터는 Firestore 쿼리에서 서버 사이드로 처리됨
      final bool isRecommended = game['isRecommended'] == true;
      // 134차: 'NEW' = 새로 들어온 게임 (NEW 배지와 같은 기준)
      // 248차: '추천' = 사장님 추천(isRecommended), '알바' = 알바 추천(staffPick)
      final bool matchesTab = selectedTab == '전체' ||
          (selectedTab == '추천' && isRecommended) ||
          (selectedTab == '알바' && game['staffPick'] == true) ||
          (selectedTab == 'NEW' && isNewGame(game));
      final bool matchesGenre = selectedGenre == '전체' || gameGenres(game).contains(selectedGenre); // 장르 여러 개 지원
      // 249차: 초성 검색 (ㅅㅍㄹㄷ → 스플렌더, 초성·글자 섞어도) — 한국어 이름·지금 언어 이름 각각
      final bool matchesSearch = hangulMatches('${game['title'] ?? ''}', query) ||
          hangulMatches(guestField(context, game, 'title'), query);
      final bool matchesPlayers = _matchesPlayerFilter(game['players']?.toString(), selectedPlayers);
      final bool matchesTime = _matchesTimeFilter(game['time']?.toString(), selectedTime);
      final bool matchesDifficulty = selectedDifficulty == null || gameDifficultyKey(game) == selectedDifficulty;
      return matchesTab && matchesGenre && matchesSearch && matchesPlayers && matchesTime && matchesDifficulty;
    }).toList();

    // 가나다순: 초성 묶음(ㄱ~ㅎ, 영문, 숫자·기호) 순서 → 같은 묶음 안에서는 이름순
    final titles = [for (final g in filtered) (g['title'] ?? '').toString().trim()];
    final groups = [for (final t in titles) initialGroupOf(t)];
    final order = List<int>.generate(filtered.length, (i) => i)
      ..sort((a, b) {
        final ga = initialGroups.indexOf(groups[a]), gb = initialGroups.indexOf(groups[b]);
        if (ga != gb) return ga.compareTo(gb);
        return titles[a].toLowerCase().compareTo(titles[b].toLowerCase());
      });
    _sortedGames = [for (final i in order) filtered[i]];
    _sortedGroups = [for (final i in order) groups[i]];
  }

  @override
  Widget build(BuildContext context) {
    return PadShell(
      current: 'games',
      roomNumber: widget.roomNumber,
      title: '게임 목록',
      subtitle: '눌러서 자세히 보고, 룰 영상도 볼 수 있어요',
      // 179차: 검색창 옆 [필터] 버튼 (목록 위 필터 두 줄은 없앰 — 게임이 더 많이 보이게)
      headerTrailing: Row(mainAxisSize: MainAxisSize.min, children: [
        _searchBox(),
        const SizedBox(width: 10),
        _filterButton(),
      ]),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _gamesFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator(color: kOrange));
          }
          if (snapshot.hasError || !snapshot.hasData || snapshot.data!.isEmpty) {
            return const PadEmpty(icon: Icons.casino_outlined, text: '등록된 보드게임이 없어요.');
          }
          return _buildGameList(snapshot.data!);
        },
      ),
    );
  }

  // 오른쪽 위 검색창
  Widget _searchBox() {
    return SizedBox(
      width: 340,
      height: 50,
      child: TextField(
        controller: _searchController,
        onChanged: (value) => setState(() {
          searchQuery = value;
          _resetPage();
        }),
        style: const TextStyle(fontSize: 16, color: kInk),
        decoration: InputDecoration(
          hintText: guestTr(context, '게임 이름·초성으로 검색'), // 249차
          hintStyle: const TextStyle(color: kMuted),
          prefixIcon: const Icon(Icons.search, color: kMuted),
          suffixIcon: searchQuery.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close, color: kMuted),
                  onPressed: () => setState(() {
                    searchQuery = '';
                    _searchController.clear();
                    _resetPage();
                  }),
                ),
          filled: true,
          fillColor: Colors.white,
          contentPadding: EdgeInsets.zero,
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(25),
            borderSide: const BorderSide(color: kLine),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(25),
            borderSide: const BorderSide(color: kOrange, width: 2),
          ),
        ),
      ),
    );
  }

  // 179차: 필터는 오른쪽 위 [필터] 버튼 → 오른쪽에서 밀려 나오는 창에서 고름 (예전 168·174차: 목록 위 두 줄 — 내리면 접기)
  //   목록 위에는 고른 것만 작은 칩으로(눌러서 빼기) — '215개의 게임' 줄에 같이 있어서 목록이 줄어들지 않음
  int get _activeFilterCount =>
      (selectedTab != '전체' ? 1 : 0) +
      (selectedGenre != '전체' ? 1 : 0) +
      (selectedPlayers != null ? 1 : 0) +
      (selectedTime != null ? 1 : 0) +
      (selectedDifficulty != null ? 1 : 0);

  List<String> _genreList = const [];

  // 오른쪽 위 [필터] 버튼 — 장르 목록(번역 포함)도 여기서 늘 받아 둠 (창을 안 열어도 목록 줄의 장르 번역에 필요)
  Widget _filterButton() {
    return StreamBuilder<DocumentSnapshot>(
      stream: _genreStream,
      builder: (context, genreSnap) {
        final genreDoc = (genreSnap.hasData && genreSnap.data!.exists) ? (genreSnap.data!.data() as Map? ?? {}) : const {};
        _genreList = List<String>.from(genreDoc['items'] ?? []);
        GenreNames.update(genreDoc['translations']); // 159차: 장르 이름 번역 (서버 자동 번역)
        // 선택된 장르가 목록에 없으면 '전체'로 — 장르 목록을 받은 뒤에만 (DEF-006, 91차)
        if (genreSnap.hasData && selectedGenre != '전체' && !_genreList.contains(selectedGenre)) selectedGenre = '전체';
        final n = _activeFilterCount;
        return SizedBox(
          height: 50,
          child: FilledButton.icon(
            onPressed: _openFilterPanel,
            style: FilledButton.styleFrom(
              backgroundColor: n > 0 ? kOrange : Colors.white,
              foregroundColor: n > 0 ? Colors.white : kInk,
              side: BorderSide(color: n > 0 ? kOrange : kLine),
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 20),
            ),
            icon: const Icon(Icons.tune_rounded, size: 22),
            label: GuestText(n > 0 ? '필터 $n' : '필터', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          ),
        );
      },
    );
  }

  // 오른쪽에서 밀려 나오는 필터 창 — 고르는 즉시 목록에 반영, 아래 버튼에 맞는 게임 수
  void _openFilterPanel() {
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'filters',
      barrierColor: Colors.black38,
      transitionDuration: const Duration(milliseconds: 240),
      transitionBuilder: (ctx, anim, _, child) => SlideTransition(
        position: Tween(begin: const Offset(1, 0), end: Offset.zero)
            .animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic)),
        child: child,
      ),
      pageBuilder: (ctx, _, _) => Align(
        alignment: Alignment.centerRight,
        child: StatefulBuilder(
          builder: (ctx, setPanel) {
            void change(VoidCallback f) {
              setState(() {
                f();
                _resetPage();
              });
              setPanel(() {});
            }

            Widget section(String title, IconData icon, List<Widget> chips) => Padding(
                  padding: const EdgeInsets.only(bottom: 22),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Icon(icon, size: 20, color: kMuted),
                      const SizedBox(width: 6),
                      GuestText(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: kInk)),
                    ]),
                    const SizedBox(height: 10),
                    Wrap(spacing: 8, runSpacing: 8, children: chips),
                  ]),
                );
            Widget chip(String label, bool selected, VoidCallback onTap, {Color? color}) =>
                _PanelChip(label: label, selected: selected, onTap: onTap, color: color);
            List<Widget> choices(String? current, List<String> items, void Function(String?) set, {Color? Function(String)? colorOf, String Function(String)? labelOf}) => [
                  chip('전체', current == null, () => change(() => set(null))),
                  for (final it in items)
                    chip(labelOf?.call(it) ?? it, current == it, () => change(() => set(current == it ? null : it)), color: colorOf?.call(it)),
                ];

            final count = _lastGames == null ? null : _countWith(_lastGames!);
            final width = (MediaQuery.sizeOf(ctx).width * 0.42).clamp(380.0, 520.0).toDouble();
            return Material(
              color: kBg,
              elevation: 12,
              borderRadius: const BorderRadius.horizontal(left: Radius.circular(28)),
              clipBehavior: Clip.antiAlias,
              child: SizedBox(
                width: width,
                height: double.infinity,
                child: SafeArea(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(28, 20, 12, 8),
                      child: Row(children: [
                        const Expanded(
                          child: GuestText('필터', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: kInk)),
                        ),
                        if (_activeFilterCount > 0)
                          TextButton.icon(
                            onPressed: () => change(() {
                              selectedTab = '전체';
                              selectedGenre = '전체';
                              selectedPlayers = null;
                              selectedTime = null;
                              selectedDifficulty = null;
                            }),
                            icon: const Icon(Icons.refresh, size: 18),
                            label: const GuestText('필터 초기화', style: TextStyle(fontWeight: FontWeight.w700)),
                            style: TextButton.styleFrom(foregroundColor: kMuted),
                          ),
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(Icons.close_rounded, size: 28, color: kInk),
                        ),
                      ]),
                    ),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(28, 8, 28, 8),
                        children: [
                          section('보기', Icons.apps_rounded, [
                            chip('전체', selectedTab == '전체', () => change(() => selectedTab = '전체')),
                            chip('사장님 추천', selectedTab == '추천', () => change(() => selectedTab = '추천')), // 248차
                            chip('알바 추천', selectedTab == '알바', () => change(() => selectedTab = '알바')),
                            // 134차: 홈 '새로 들어온 게임'으로 들어왔을 때만
                            if (selectedTab == 'NEW') chip('신규', true, () {}),
                          ]),
                          section('인원', Icons.people_alt_outlined,
                              choices(selectedPlayers, playerOptions, (v) => selectedPlayers = v)),
                          section('소요시간', Icons.schedule, choices(selectedTime, timeOptions, (v) => selectedTime = v)),
                          section('난이도', Icons.signal_cellular_alt,
                              choices(selectedDifficulty, difficultyOptions, (v) => selectedDifficulty = v,
                                  colorOf: difficultyColor, labelOf: (k) => difficultyName(ctx, k))), // 난이도 스티커 색·이름 (매장 설정)
                          section('장르', Icons.tag, [
                            chip('# 모든 장르', selectedGenre == '전체', () => change(() => selectedGenre = '전체')),
                            for (final g in _genreList)
                              chip('# ${GenreNames.of(context, g)}', selectedGenre == g,
                                  () => change(() => selectedGenre = selectedGenre == g ? '전체' : g)),
                          ]),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(28, 8, 28, 20),
                      child: SizedBox(
                        height: 60,
                        child: FilledButton(
                          onPressed: () => Navigator.pop(ctx),
                          style: FilledButton.styleFrom(
                            backgroundColor: kInk,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                          ),
                          child: GuestText(count == null ? '닫기' : '$count개의 게임 보기',
                              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: Colors.white)),
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  // 지금 고른 필터로 몇 개인지 (창 아래 버튼) — 목록과 같은 계산(_sortAndFilter, 같은 조건이면 다시 계산 안 함)
  List<Map<String, dynamic>>? _lastGames;
  int _countWith(List<Map<String, dynamic>> data) {
    _sortAndFilter(data);
    return _sortedGames.length;
  }

  // '215개의 게임' 옆 — 고른 필터를 작은 칩으로 (x를 누르면 그것만 뺌)
  List<Widget> _activeChips() {
    Widget c(String label, VoidCallback onRemove) => Padding(
          padding: const EdgeInsets.only(left: 8),
          child: InputChip(
            label: GuestText(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: kOrange)),
            onDeleted: onRemove,
            onPressed: _openFilterPanel,
            deleteIconColor: kOrange,
            backgroundColor: kOrange.withValues(alpha: 0.10),
            side: BorderSide(color: kOrange.withValues(alpha: 0.5)),
            shape: const StadiumBorder(),
            visualDensity: VisualDensity.compact,
          ),
        );
    void off(VoidCallback f) => setState(() {
          f();
          _resetPage();
        });
    return [
      if (selectedTab == '추천') c('사장님 추천', () => off(() => selectedTab = '전체')),
      if (selectedTab == '알바') c('알바 추천', () => off(() => selectedTab = '전체')), // 248차
      if (selectedTab == 'NEW') c('신규', () => off(() => selectedTab = '전체')),
      if (selectedPlayers != null) c(selectedPlayers!, () => off(() => selectedPlayers = null)),
      if (selectedTime != null) c(selectedTime!, () => off(() => selectedTime = null)),
      if (selectedDifficulty != null) c(difficultyName(context, selectedDifficulty), () => off(() => selectedDifficulty = null)),
      if (selectedGenre != '전체') c('# ${GenreNames.of(context, selectedGenre)}', () => off(() => selectedGenre = '전체')),
    ];
  }

  // 게임 목록(155차부터 한 줄에 하나) — 가나다순. 159차: 끝까지 내리면 멈춤 (예전엔 다시 처음부터 반복)
  Widget _buildGameList(List<Map<String, dynamic>> data) {
    _lastGames = data; // 179차: 필터 창의 'n개의 게임 보기'
    _sortAndFilter(data);
    final games = _sortedGames;
    final gameGroups = _sortedGroups;

    if (games.isEmpty) {
      return const PadEmpty(icon: Icons.search_off, text: '조건에 맞는 게임이 없어요.\n필터를 바꿔 보세요.');
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 0, 32, 10),
          child: SizedBox(
            height: 36,
            child: Row(
              children: [
                GuestText('${games.length}개의 게임', // 159차: 정렬 기준 문구('가나다순') 뺌
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: kMuted)),
                // 179차: 고른 필터 (x로 빼기, 누르면 필터 창)
                Expanded(
                  child: ListView(scrollDirection: Axis.horizontal, children: _activeChips()),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              const padL = 32.0, padR = 32.0;
              final usable = constraints.maxWidth - padL - padR;
              // 155차: 목록형 — 한 줄에 게임 하나 (아주 넓은 화면만 두 줄씩)
              final cols = usable >= 1500 ? 2 : 1;
              final cacheW = (_GameRow.imageW * MediaQuery.devicePixelRatioOf(context)).round();

              // 줄 ↔ 초성 표 (초성 줄 이동·표시에 씀)
              final rows = (games.length / cols).ceil();
              _rowGroup = [for (var r = 0; r < rows; r++) gameGroups[r * cols]];
              _groupFirstRow = {};
              for (var i = 0; i < games.length; i++) {
                _groupFirstRow.putIfAbsent(gameGroups[i], () => i ~/ cols);
              }
              _railGroups = [for (final g in initialGroups) if (_groupFirstRow.containsKey(g)) g];
              _cycleH = rows * _rowStride + _endPad;
              if (_currentGroup.value == null || !_groupFirstRow.containsKey(_currentGroup.value)) {
                // 그리는 중에는 값을 바꾸면 안 되어서 다음 프레임에 바꿈
                final first = _railGroups.first;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) _currentGroup.value = first;
                });
              }

              return Stack(
                children: [
                  NotificationListener<ScrollNotification>(
                    onNotification: (note) {
                      if (note.metrics.axis == Axis.vertical && note is ScrollUpdateNotification) {
                        _updateCurrentGroup();
                        _showRail();
                      }
                      return false;
                    },
                    // 159차: 맨 위·맨 아래에서 늘어나거나 더 밀리지 않게 (끝에서 딱 멈춤)
                    child: ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context).copyWith(overscroll: false),
                      child: ListView.builder(
                      controller: _scroll,
                      physics: const ClampingScrollPhysics(),
                      padding: const EdgeInsets.only(left: padL, right: padR, bottom: _endPad),
                      // 아래 몇 줄을 미리 만들어 두어 사진이 늦게 뜨는 걸 줄임
                      // (cacheExtent는 Flutter 3.44부터 '사용 중단 예정' 안내가 뜨지만 지금 버전에서 정상 동작함.
                      //  새 scrollCacheExtent로 바꿨다가 이 PC의 Flutter 3.47.7에서 빌드가 깨져서 되돌림)
                      // ignore: deprecated_member_use
                      cacheExtent: _rowStride * 3,
                      // 159차: 게임 줄 수만큼만 (반복 없음). 줄 높이를 미리 알려 줘서 위치 계산이 정확·가벼움
                      itemCount: rows,
                      itemExtent: _rowStride,
                      itemBuilder: (context, index) {
                        final r = index;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: _gap),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var k = 0; k < cols; k++) ...[
                                if (k > 0) const SizedBox(width: _gap),
                                Expanded(
                                  child: r * cols + k < games.length
                                      ? _GameRow(
                                          game: games[r * cols + k],
                                          imageCacheWidth: cacheW,
                                          onTap: () => _showDetail(games[r * cols + k]),
                                          onVideo: () =>
                                              _launchVideo(context, games[r * cols + k]),
                                        )
                                      : const SizedBox.shrink(),
                                ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
                    ),
                  ),
                  // 왼쪽 초성 줄 — 스크롤할 때만 보임 (이 부분만 다시 그림)
                  Positioned(
                    left: 4,
                    top: 0,
                    bottom: 12,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _railVisible,
                      builder: (context, visible, _) => IgnorePointer(
                        ignoring: !visible,
                        child: AnimatedOpacity(
                          opacity: visible ? 1 : 0,
                          duration: const Duration(milliseconds: 200),
                          child: ValueListenableBuilder<String?>(
                            valueListenable: _currentGroup,
                            builder: (context, current, _) => _InitialRail(
                              groups: _railGroups,
                              current: current,
                              onPick: (g, {bool animate = true}) {
                                _jumpToGroup(g, animate: animate);
                                _showRail();
                              },
                              onHold: (held) {
                                _railHeld = held;
                                _showRail();
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  // 게임 상세 팝업 (159차: 크게 — 왼쪽 사진은 비율 그대로 선명하게, 오른쪽 빈 곳에 자세한 설명, 룰북은 있을 때만)
  void _showDetail(Map<String, dynamic> game) {
    // 매장 통계(65차) — 많이 찾는 게임. 197차: 검색어가 있는 목록에서 열면 '검색해서 연 것'(인기 순위 가중치)
    InsightService.gameViewed(game['_docId']?.toString(), fromSearch: searchQuery.trim().isNotEmpty);
    final title = guestField(context, game, 'title');
    final koTitle = (game['title'] ?? '').toString().trim();
    final bggName = (game['bggName'] ?? '').toString().trim();
    final subName = GuestLanguage.instance.code == 'ko'
        ? (bggName.toLowerCase() != koTitle.toLowerCase() ? bggName : '')
        : koTitle; // 외국어 화면에서는 영어 이름 아래 한국어 이름 (직원에게 말할 때)
    final imageUrl = game['imageUrl']?.toString();
    // 168차: 상세 사진은 BGG 고화질(imageHd)이 있으면 그것 — 사진이 바뀐 뒤면(imageHdBase ≠ imageUrl) 예전 것이라 안 씀
    final hdRaw = (game['imageHd'] ?? '').toString().trim();
    final hdUrl = hdRaw.startsWith('https://') && (game['imageHdBase'] ?? '').toString() == (imageUrl ?? '') ? hdRaw : null;
    final difficulty = gameDifficultyKey(game); // 299차: weight가 있으면 매장이 정한 구간 기준
    final note = guestField(context, game, 'pickNote').trim();
    // 248차: 알바 추천 (이름·한마디는 있을 때만 — 번역 안 함, pickNote와 같음)
    final staffPick = game['staffPick'] == true;
    final staffName = (game['staffPickName'] ?? '').toString().trim();
    final staffNote = (game['staffPickNote'] ?? '').toString().trim();
    final desc = guestField(context, game, 'description').trim();
    // 162차: 간단 규칙 3줄 · 이런 분께 추천 (AI가 쓰거나 사장님이 고친 것)
    final howTo = guestField(context, game, 'howTo').split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    final goodFor = guestField(context, game, 'goodFor').trim();
    final tags = guestField(context, game, 'tags').trim();
    final genres = gameGenres(game);
    final hasVideo = hasRuleVideo(game);
    final ownVideo = hasStoreRuleVideo(game);
    final rulebook = hasRulebook(game);
    final tool = CompanionSettings.toolForGeekId(game['geekId']); // 210차
    final toolScreen = tool == null ? null : companionScreenFor(tool.id, geekId: game['geekId']); // 234차: 게임별 바로 그 화면

    showDialog(
      context: context,
      builder: (ctx) {
        final screen = MediaQuery.sizeOf(ctx);
        final w = (screen.width - 64).clamp(600.0, 1080.0).toDouble();
        final h = (screen.height - 64).clamp(420.0, 660.0).toDouble();
        final imageW = (w * 0.42).clamp(260.0, 460.0).toDouble();
        final dpr = MediaQuery.devicePixelRatioOf(ctx);
        return Dialog(
          backgroundColor: kBg,
          insetPadding: const EdgeInsets.all(24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: w,
            height: h,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 박스 사진 — 잘리거나 늘어나지 않게 통째로(contain), 원본 크기로 받아서 선명하게
                SizedBox(
                  width: imageW,
                  child: ColoredBox(
                    color: Colors.white,
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Center(
                        child: () {
                          Widget photo(String url, Widget Function(BuildContext, String, Object) onError) => AppNetworkImage(
                                imageUrl: url,
                                fit: BoxFit.contain,
                                width: imageW - 40,
                                height: h - 40,
                                // 화면에 그려질 크기의 픽셀만큼만 (원본이 더 크면 줄여서 — 메모리 절약, 화질은 그대로)
                                cacheWidth: ((imageW - 40) * dpr).round(),
                                filterQuality: FilterQuality.high,
                                errorWidget: onError,
                              );
                          Widget none(BuildContext c, String u, Object e) =>
                              const Icon(Icons.casino_outlined, size: 60, color: kMuted);
                          final low = hasValidImage(imageUrl) ? imageUrl! : null;
                          // 168차: 고화질을 못 받으면(인터넷·BGG 문제) 예전 사진으로
                          if (hdUrl != null) {
                            return photo(hdUrl, (c, u, e) => low != null ? photo(low, none) : none(c, u, e));
                          }
                          return low != null ? photo(low, none) : const Icon(Icons.casino_outlined, size: 60, color: kMuted);
                        }(),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(28, 22, 18, 22),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _GameBadges(game: game),
                                  Text(title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: kInk)),
                                  if (subName.isNotEmpty)
                                    Text(subName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 15, color: kMuted)),
                                ],
                              ),
                            ),
                            IconButton(
                              onPressed: () => Navigator.pop(ctx),
                              iconSize: 30,
                              icon: const Icon(Icons.close, color: kMuted),
                            ),
                          ],
                        ),
                        if (genres.isNotEmpty || tags.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          GuestText(
                              tags.isNotEmpty ? tags : genres.map((g) => '#${GenreNames.of(context, g)}').join('  '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: kOrange)),
                        ],
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            _infoBox(Icons.people_alt_outlined, '인원', (game['players'] ?? '').toString()),
                            _infoBox(Icons.schedule, '소요시간', (game['time'] ?? '').toString()),
                            _infoBox(Icons.signal_cellular_alt, '난이도', difficulty.isEmpty ? '' : difficultyName(context, difficulty),
                                dot: difficulty.isEmpty ? null : difficultyColor(difficulty)),
                            // 369차: 게임 위치 — 사장님이 쓴 글자 그대로(번역 안 함), 라벨 '위치'만 번역. 비어 있으면 칸 자체가 없음
                            if ((game['location'] ?? '').toString().trim().isNotEmpty)
                              _infoBox(Icons.place_outlined, '위치', (game['location']).toString().trim(), rawValue: true),
                          ],
                        ),
                        const SizedBox(height: 14),
                        // 남은 자리: 추천 한마디 + 자세한 설명 (길면 스크롤)
                        Expanded(
                          child: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (note.isNotEmpty)
                                  Container(
                                    margin: const EdgeInsets.only(bottom: 12),
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(color: kCreamCard, borderRadius: BorderRadius.circular(14)),
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Icon(Icons.format_quote_rounded, color: kOrange),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(note,
                                              style: const TextStyle(fontSize: 16, height: 1.45, color: kInk)),
                                        ),
                                      ],
                                    ),
                                  ),
                                // 248차: 알바 추천 한 줄 (한마디가 있을 때만 — 화면이 번잡하지 않게)
                                if (staffPick && staffNote.isNotEmpty)
                                  Container(
                                    margin: const EdgeInsets.only(bottom: 12),
                                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                                    decoration: BoxDecoration(
                                      color: kStaffPick.withValues(alpha: 0.08),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Icon(Icons.emoji_people_rounded, size: 20, color: kStaffPick),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              StaffPickLabel(name: staffName,
                                                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: kStaffPick)),
                                              const SizedBox(height: 2),
                                              Text(staffNote, style: const TextStyle(fontSize: 15, height: 1.45, color: kInk)),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                if (goodFor.isNotEmpty)
                                  Container(
                                    margin: const EdgeInsets.only(bottom: 12),
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                    decoration: BoxDecoration(
                                      color: kOrange.withValues(alpha: 0.10),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(Icons.thumb_up_alt_rounded, size: 20, color: kOrange),
                                        const SizedBox(width: 8),
                                        const GuestText('이런 분께 추천',
                                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: kOrange)),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(goodFor,
                                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: kInk)),
                                        ),
                                      ],
                                    ),
                                  ),
                                if (desc.isNotEmpty) ...[
                                  const GuestText('게임 소개',
                                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: kMuted)),
                                  const SizedBox(height: 6),
                                  Text(desc, style: const TextStyle(fontSize: 17, height: 1.6, color: kInk)),
                                ],
                                if (howTo.isNotEmpty) ...[
                                  const SizedBox(height: 14),
                                  const GuestText('간단 규칙',
                                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: kMuted)),
                                  const SizedBox(height: 6),
                                  for (var i = 0; i < howTo.length; i++)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 6),
                                      child: Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Container(
                                            width: 24,
                                            height: 24,
                                            margin: const EdgeInsets.only(right: 10, top: 1),
                                            alignment: Alignment.center,
                                            decoration: const BoxDecoration(color: kInk, shape: BoxShape.circle),
                                            child: Text('${i + 1}',
                                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Colors.white)),
                                          ),
                                          Expanded(
                                            child: Text(howTo[i],
                                                style: const TextStyle(fontSize: 16, height: 1.5, color: kInk)),
                                          ),
                                        ],
                                      ),
                                    ),
                                  const GuestText('자세한 규칙은 룰 영상이나 직원에게 물어봐 주세요.',
                                      style: TextStyle(fontSize: 13, color: kMuted)),
                                ],
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: SizedBox(
                                height: 58,
                                child: FilledButton.icon(
                                  onPressed: () => _launchVideo(ctx, game),
                                  icon: Icon(hasVideo ? Icons.play_circle_fill : Icons.search_rounded),
                                  label: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: GuestText(
                                        !hasVideo
                                            ? '유튜브에서 설명 영상 찾기'
                                            : (ownVideo ? '매장 룰 설명 영상 보기' : '룰 설명 영상 보기 (유튜브)'),
                                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                                  ),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: hasVideo ? kOrange : kInk,
                                    foregroundColor: Colors.white,
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                  ),
                                ),
                              ),
                            ),
                            // 210차: 게임 진행 도구가 있는 게임 → 그 도구로 바로
                            if (toolScreen != null) ...[
                              const SizedBox(width: 10),
                              SizedBox(
                                height: 58,
                                child: FilledButton.icon(
                                  onPressed: () {
                                    Navigator.of(ctx).pop();
                                    homeGo(context, toolScreen);
                                  },
                                  icon: const Icon(Icons.timer_outlined),
                                  label: const GuestText('게임도구로 진행하기',
                                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: kBlue,
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(horizontal: 20),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                  ),
                                ),
                              ),
                            ],
                            // 룰북은 매장이 올린 게임만 (PDF 또는 사진)
                            if (rulebook) ...[
                              const SizedBox(width: 10),
                              SizedBox(
                                height: 58,
                                child: OutlinedButton.icon(
                                  onPressed: () => openRulebook(ctx, game, title),
                                  icon: const Icon(Icons.menu_book_rounded),
                                  label: const GuestText('룰북 보기',
                                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: kInk,
                                    side: const BorderSide(color: kInk, width: 1.5),
                                    padding: const EdgeInsets.symmetric(horizontal: 20),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _infoBox(IconData icon, String label, String value, {Color? dot, bool rawValue = false}) {
    return Container(
      width: 140,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(icon, size: 16, color: kMuted),
            const SizedBox(width: 4),
            GuestText(label, style: const TextStyle(fontSize: 13, color: kMuted)),
          ]),
          const SizedBox(height: 4),
          Row(
            children: [
              if (dot != null) ...[
                Container(width: 10, height: 10, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: rawValue
                    ? Text(value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: kInk))
                    : GuestText(value.isEmpty ? '-' : value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: kInk)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 248차: 알바 추천 색 (사장님 추천 주황과 구분)
const kStaffPick = Color(0xFF0F8B8D);

/// 248차: '알바 추천' (번역) + ' · 이름' (이름은 그대로)
class StaffPickLabel extends StatelessWidget {
  final String name;
  final TextStyle style;
  const StaffPickLabel({super.key, required this.name, required this.style});

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GuestText('알바 추천', style: style),
          if (name.isNotEmpty) Text(' · $name', style: style),
        ],
      );
}

/// 추천·NEW·확장판 배지 줄 (없으면 빈 칸)
class _GameBadges extends StatelessWidget {
  final Map<String, dynamic> game;
  const _GameBadges({required this.game});

  @override
  Widget build(BuildContext context) {
    final badges = <Widget>[
      if (game['isRecommended'] == true) _badge('사장님 추천', kOrange, Icons.star_rounded), // 248차: 직원 추천 → 사장님 추천
      if (game['staffPick'] == true) _staffBadge((game['staffPickName'] ?? '').toString().trim()), // 248차
      if (isNewGame(game)) _badge('NEW', kBlue, null),
      if (game['expansion'] == true) _badge('확장판', kPurple, null),
    ];
    if (badges.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Wrap(spacing: 6, children: badges),
    );
  }

  /// 248차: '알바 추천' 또는 '알바 추천 · 민수' (이름은 번역 안 함)
  static Widget _staffBadge(String name) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: kStaffPick, borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.emoji_people_rounded, size: 12, color: Colors.white),
          const SizedBox(width: 2),
          StaffPickLabel(name: name, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.white)),
        ],
      ),
    );
  }

  static Widget _badge(String text, Color color, IconData? icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 12, color: Colors.white), const SizedBox(width: 2)],
          GuestText(text, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.white)),
        ],
      ),
    );
  }
}

/// 게임 한 줄 (155차 — 사용자가 보낸 참고 사진처럼 '목록형')
/// 왼쪽 박스 사진 · 가운데 이름/영문 이름/추천 한마디/해시태그 · 오른쪽 정보표(장르·소요시간·추천 인원·가능 인원·난이도)
class _GameRow extends StatelessWidget {
  final Map<String, dynamic> game;
  final VoidCallback onTap;
  final VoidCallback onVideo;
  final int? imageCacheWidth;
  const _GameRow({required this.game, required this.onTap, required this.onVideo, this.imageCacheWidth});

  static const double imageW = 120;

  @override
  Widget build(BuildContext context) {
    final imageUrl = game['imageUrl']?.toString();
    final title = guestField(context, game, 'title');
    final bggName = (game['bggName'] ?? '').toString().trim();
    final showBggName = bggName.isNotEmpty && bggName.toLowerCase() != title.trim().toLowerCase();
    final note = guestField(context, game, 'pickNote').trim();
    final desc = guestField(context, game, 'description').trim(); // 159차: 자세한 설명(AI 요약·사장님이 씀)
    final tags = guestField(context, game, 'tags').trim();
    final genres = gameGenres(game);
    final hasVideo = hasRuleVideo(game);
    final hasTool = CompanionSettings.toolForGeekId(game['geekId']) != null; // 210차
    final difficulty = gameDifficultyKey(game); // 299차: weight가 있으면 매장이 정한 구간 기준
    final recommended = (game['recommendedPlayers'] ?? '').toString().trim();

    // 해시태그 줄: 매장이 적은 해시태그가 있으면 그것, 없으면 장르를 #으로
    final tagLine = tags.isNotEmpty ? tags : genres.map((g) => '#${GenreNames.of(context, g)}').join('  ');
    // 159차: 간단한 설명 = 매장 추천 한마디, 없으면 자세한 설명 앞부분 (2줄)
    // 248차: 사장님 한마디가 없으면 알바 한마디 (한 줄만 — 번잡하지 않게)
    final staffNote = game['staffPick'] == true ? (game['staffPickNote'] ?? '').toString().trim() : '';
    final shortLine = note.isNotEmpty ? note : (staffNote.isNotEmpty ? staffNote : desc);

    return HomeCard(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      onTap: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 박스 사진 (잘리지 않게 통째로)
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: imageW,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(
                    color: const Color(0xFFF6F2EA),
                    child: hasValidImage(imageUrl)
                        ? AppNetworkImage(
                            imageUrl: imageUrl!,
                            fit: BoxFit.contain,
                            cacheWidth: imageCacheWidth,
                            errorWidget: (c, u, e) => const Icon(Icons.casino_outlined, size: 40, color: kMuted),
                          )
                        : const Icon(Icons.casino_outlined, size: 40, color: kMuted),
                  ),
                  // 210차: 게임 진행 도구가 있는 게임 — '룰 영상' 위에 '게임도구' 표시 (누르면 상세 → [게임도구로 진행하기])
                  if (hasTool)
                    Positioned(
                      right: 6,
                      bottom: hasVideo ? 36 : 6,
                      child: Material(
                        color: kBlue.withValues(alpha: 0.88),
                        shape: const StadiumBorder(),
                        child: InkWell(
                          customBorder: const StadiumBorder(),
                          onTap: onTap,
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.timer_outlined, size: 14, color: Colors.white),
                                SizedBox(width: 3),
                                GuestText('게임도구',
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  // 룰 영상 바로 보기 (영상 있는 게임만)
                  if (hasVideo)
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: Material(
                        color: Colors.black.withValues(alpha: 0.6),
                        shape: const StadiumBorder(),
                        child: InkWell(
                          customBorder: const StadiumBorder(),
                          onTap: onVideo,
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.play_arrow_rounded, size: 16, color: Colors.white),
                                SizedBox(width: 2),
                                GuestText('룰 영상',
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 20),
          // 가운데 (159차 순서): 게임 이름(+영문 이름 작게) → 태그 → 간단한 설명
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _GameBadges(game: game),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Flexible(
                      child: Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: kInk)),
                    ),
                    if (showBggName && GuestLanguage.instance.code == 'ko') ...[
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(bggName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14, color: kMuted)),
                      ),
                    ],
                  ],
                ),
                if (tagLine.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  GuestText(tagLine,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: kBlue)),
                ],
                if (shortLine.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(shortLine,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16, height: 1.4, color: kBody)),
                ],
              ],
            ),
          ),
          const SizedBox(width: 16),
          Container(width: 1, color: kLine),
          const SizedBox(width: 16),
          // 오른쪽 정보표
          SizedBox(
            width: 230,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _info(context, '장르', genres.isEmpty ? '' : genres.take(2).map((g) => GenreNames.of(context, g)).join(' · ')),
                _info(context, '소요시간', guestField(context, game, 'time')),
                _info(context, '추천 인원', recommended),
                _info(context, '가능 인원', guestField(context, game, 'players')),
                _info(context, '난이도', difficulty.isEmpty ? '' : difficultyName(context, difficulty), dot: difficulty.isEmpty ? null : difficultyColor(difficulty)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _info(BuildContext context, String label, String value, {Color? dot}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 78,
            child: GuestText(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, color: kMuted)),
          ),
          if (dot != null) ...[
            Container(width: 9, height: 9, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: GuestText(value.isEmpty ? '-' : value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: kInk)),
          ),
        ],
      ),
    );
  }
}

// ── 초성 묶음 ──

/// 초성 줄 순서: ㄱ~ㅎ(된소리는 예사소리에 합침), 영문(A), 숫자·기호(#)
const List<String> initialGroups = ['ㄱ', 'ㄴ', 'ㄷ', 'ㄹ', 'ㅁ', 'ㅂ', 'ㅅ', 'ㅇ', 'ㅈ', 'ㅊ', 'ㅋ', 'ㅌ', 'ㅍ', 'ㅎ', 'A', '#'];

// 한글 음절의 19개 초성 → 묶음 (ㄲ→ㄱ, ㄸ→ㄷ, ㅃ→ㅂ, ㅆ→ㅅ, ㅉ→ㅈ)
const List<String> _choseongGroup = [
  'ㄱ', 'ㄱ', 'ㄴ', 'ㄷ', 'ㄷ', 'ㄹ', 'ㅁ', 'ㅂ', 'ㅂ', 'ㅅ', 'ㅅ', 'ㅇ', 'ㅈ', 'ㅈ', 'ㅊ', 'ㅋ', 'ㅌ', 'ㅍ', 'ㅎ', //
];
// 따로 쓴 자음 글자(ㄱ, ㄲ, ㄳ … ㅎ: U+3131~U+314E) → 묶음
const String _jamoGroup = 'ㄱㄱㄱㄴㄴㄴㄷㄷㄹㄹㄹㄹㄹㄹㄹㄹㅁㅂㅂㅂㅅㅅㅇㅈㅈㅊㅋㅌㅍㅎ';

/// 게임 이름 첫 글자의 초성 묶음
String initialGroupOf(String title) {
  if (title.isEmpty) return '#';
  final c = title.runes.first;
  if (c >= 0xAC00 && c <= 0xD7A3) return _choseongGroup[(c - 0xAC00) ~/ 588];
  if (c >= 0x3131 && c <= 0x314E) return _jamoGroup[c - 0x3131];
  if ((c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A)) return 'A';
  return '#';
}

/// 왼쪽 초성 줄. 누르면 그 초성으로 이동, 줄을 쓸어내리면 손가락 아래 초성으로 바로 이동
class _InitialRail extends StatelessWidget {
  final List<String> groups;
  final String? current;
  final void Function(String group, {bool animate}) onPick;
  final void Function(bool held) onHold;

  const _InitialRail({required this.groups, required this.current, required this.onPick, required this.onHold});

  static const double _itemH = 32;

  void _pickAt(double dy) {
    if (groups.isEmpty) return;
    final i = (dy / _itemH).floor().clamp(0, groups.length - 1).toInt();
    onPick(groups[i], animate: false);
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) => onHold(true),
        onTapUp: (d) {
          final i = (d.localPosition.dy - 6) ~/ _itemH;
          if (i >= 0 && i < groups.length) onPick(groups[i]);
          onHold(false);
        },
        onTapCancel: () => onHold(false),
        onVerticalDragStart: (d) {
          onHold(true);
          _pickAt(d.localPosition.dy - 6);
        },
        onVerticalDragUpdate: (d) => _pickAt(d.localPosition.dy - 6),
        onVerticalDragEnd: (_) => onHold(false),
        onVerticalDragCancel: () => onHold(false),
        child: Container(
          width: 40,
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 12, offset: Offset(0, 3))],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final g in groups)
                SizedBox(
                  height: _itemH,
                  child: Center(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      width: 28,
                      height: 28,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: g == current ? kOrange : Colors.transparent,
                        shape: BoxShape.circle,
                      ),
                      child: GuestText(
                        g,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: g == current ? FontWeight.w800 : FontWeight.w600,
                          color: g == current ? Colors.white : kBody,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// 179차: 필터 창의 고르기 칩 (손가락으로 누르기 좋게 크게)
class _PanelChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  /// 난이도처럼 정해진 색이 있는 칸 — 안 골랐을 때 색 점·테두리, 고르면 그 색으로 채움
  final Color? color;
  const _PanelChip({required this.label, required this.selected, required this.onTap, this.color});

  @override
  Widget build(BuildContext context) {
    final c = color;
    final fill = selected ? (c ?? kInk) : Colors.white;
    final border = selected ? (c ?? kInk) : (c == null ? kLine : c.withValues(alpha: 0.45));
    return Material(
      color: fill,
      shape: StadiumBorder(side: BorderSide(color: border, width: c != null && !selected ? 1.5 : 1)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(c == null ? 18 : 14, 12, 18, 12),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (c != null) ...[
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: selected ? Colors.white : c,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
            ],
            GuestText(
              label,
              style: TextStyle(fontSize: 16, fontWeight: selected ? FontWeight.w800 : FontWeight.w600, color: selected ? Colors.white : kBody),
            ),
          ]),
        ),
      ),
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:boardpad/l10n/guest_language.dart';
import 'package:boardpad/screens/game_list_screen.dart';
import 'package:boardpad/services/game_catalog.dart';
import 'package:boardpad/services/popular_rank_service.dart';
import 'package:boardpad/utils/image_helper.dart';
import 'package:boardpad/widgets/app_network_image.dart';
import 'home_theme.dart';

/// 197차: 홈 '인기 보드게임' 위젯 — 1~10위가 3.5초마다 위로 넘어감(예전 포털 실시간 검색어처럼).
/// 누르면 바로 아래에 10위까지 펼쳐지고, 게임을 누르면 게임 상세.
/// 순위 = 관리자 고정(options.pins) + 자동(서버, 최근 30일) — lib/services/popular_rank_service.dart
/// 얇은 크기(h == 1)는 검색창과 같은 높이 56의 둥근 줄, 그보다 크면 카드(제목 줄 + 돌아가는 순위).
/// 순위가 없으면 손님 화면에선 숨김(관리자 미리보기는 안내).

const _red = Color(0xFFE5483B);
const _flame = Color(0xFFF2672E);

class PopularRankWidget extends StatefulWidget {
  final Map<String, dynamic> options;
  final int? roomNumber;
  final bool thin;
  final bool preview;
  const PopularRankWidget({super.key, required this.options, this.roomNumber, this.thin = true, this.preview = false});

  @override
  State<PopularRankWidget> createState() => _PopularRankWidgetState();
}

class _PopularRankWidgetState extends State<PopularRankWidget> {
  Map<String, Map<String, dynamic>> _games = {};
  Timer? _roll;
  Timer? _reload;
  int _index = 0;
  bool _open = false;

  @override
  void initState() {
    super.initState();
    PopularRankService.current.addListener(_changed);
    GameCatalog.revision.addListener(_loadGames);
    _loadGames();
    PopularRankService.load();
    _reload = Timer.periodic(const Duration(minutes: 30), (_) => PopularRankService.load());
    _roll = Timer.periodic(const Duration(milliseconds: 3500), (_) {
      if (!mounted || _open) return;
      setState(() => _index++);
    });
  }

  @override
  void dispose() {
    PopularRankService.current.removeListener(_changed);
    GameCatalog.revision.removeListener(_loadGames);
    _roll?.cancel();
    _reload?.cancel();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _loadGames() async {
    try {
      final list = await GameCatalog.load();
      if (!mounted) return;
      setState(() => _games = {
            for (final g in list)
              if ((g['_docId'] ?? '').toString().isNotEmpty) g['_docId'].toString(): g,
          });
    } catch (_) {}
  }

  List<PopularEntry> get _entries => buildPopularRanks(
        auto: PopularRankService.current.value ?? const PopularAuto(),
        pins: popularPinsOf(widget.options),
        exists: _games.containsKey,
      );

  String _title(Map<String, dynamic> g) => guestField(context, g, 'title');

  void _openGame(String id) {
    homeGo(context, GameListScreen(roomNumber: widget.roomNumber, initialGameId: id));
  }

  Future<void> _showPanel(List<PopularEntry> entries) async {
    if (widget.preview || entries.isEmpty) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final topLeft = box.localToGlobal(Offset.zero);
    final bottomRight = box.localToGlobal(box.size.bottomRight(Offset.zero));
    final anchor = Rect.fromPoints(topLeft, bottomRight);
    setState(() => _open = true);
    // 276차: 위젯 아래에 붙여 띄우던 것 → 화면 가운데 큰 팝업. 위젯 자리에서 커지며 펼쳐짐
    final screen0 = MediaQuery.sizeOf(context);
    final origin = Alignment(
      screen0.width > 0 ? (anchor.center.dx / screen0.width) * 2 - 1 : 0,
      screen0.height > 0 ? (anchor.center.dy / screen0.height) * 2 - 1 : 0,
    );
    final picked = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'popular',
      barrierColor: Colors.black45,
      transitionDuration: const Duration(milliseconds: 280),
      transitionBuilder: (ctx, anim, _, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
        return FadeTransition(
          opacity: CurvedAnimation(parent: anim, curve: const Interval(0, 0.6)),
          child: ScaleTransition(
            alignment: origin,
            scale: Tween(begin: 0.15, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
      pageBuilder: (ctx, _, _) {
        final screen = MediaQuery.sizeOf(ctx);
        return Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: (screen.width * 0.86).clamp(300.0, 900.0).toDouble(),
              maxHeight: (screen.height * 0.88).clamp(260.0, 760.0).toDouble(),
            ),
            child: _Panel(entries: entries, games: _games, title: _title),
          ),
        );
      },
    );
    if (!mounted) return;
    setState(() => _open = false);
    if (picked != null) _openGame(picked);
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    if (entries.isEmpty) {
      if (!widget.preview) return const SizedBox.shrink();
      return _shell(
        onTap: null,
        child: const Text('아직 순위가 없어요 — 손님이 게임을 보거나 룰 영상을 틀면 생겨요 (고정 순위는 바로 보여요)',
            maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: kMuted)),
      );
    }
    final e = entries[_index % entries.length];
    final g = _games[e.gameId]!;
    final rolling = ClipRect(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 420),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, anim) {
          final incoming = child.key == ValueKey('${e.rank}-${e.gameId}');
          final offset = Tween<Offset>(begin: incoming ? const Offset(0, 1) : const Offset(0, -1), end: Offset.zero)
              .animate(anim);
          return SlideTransition(position: offset, child: FadeTransition(opacity: anim, child: child));
        },
        layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
        child: _RankLine(key: ValueKey('${e.rank}-${e.gameId}'), entry: e, title: _title(g), big: !widget.thin),
      ),
    );
    return _shell(onTap: () => _showPanel(entries), child: rolling);
  }

  Widget _label() => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 28,
          height: 28,
          decoration: const BoxDecoration(color: Color(0xFFFFEDE4), shape: BoxShape.circle),
          child: const Icon(Icons.local_fire_department_rounded, color: _flame, size: 18),
        ),
        const SizedBox(width: 8),
        // 268차: '인기 보드게임' → '인기' (게임 이름 칸을 넓히려고)
        const GuestText('인기',
            maxLines: 1, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: kInk)),
      ]);

  Widget _shell({required Widget child, VoidCallback? onTap}) {
    final arrow = Icon(_open ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded, color: kMuted, size: 24);
    if (widget.thin) {
      return Center(
        child: Material(
          color: homeTileColor(context, Colors.white),
          borderRadius: BorderRadius.circular(28),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              height: 56,
              child: Padding(
                padding: const EdgeInsets.only(left: 14, right: 10),
                child: Row(children: [
                  _label(),
                  Container(width: 1, height: 22, margin: const EdgeInsets.symmetric(horizontal: 10), color: kLine),
                  Expanded(child: child),
                  arrow,
                ]),
              ),
            ),
          ),
        ),
      );
    }
    return HomeCard(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(18, 14, 12, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(children: [Expanded(child: Align(alignment: Alignment.centerLeft, child: _label())), arrow]),
          const SizedBox(height: 8),
          SizedBox(height: 36, child: child),
        ],
      ),
    );
  }
}

/// 순위 한 줄: 번호 · 게임 이름 · ▲▼/NEW
class _RankLine extends StatelessWidget {
  final PopularEntry entry;
  final String title;
  final bool big;
  const _RankLine({super.key, required this.entry, required this.title, this.big = false});

  @override
  Widget build(BuildContext context) {
    final top3 = entry.rank <= 3;
    return Row(children: [
      SizedBox(
        width: big ? 30 : 24,
        child: Text('${entry.rank}',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: big ? 22 : 18, fontWeight: FontWeight.w900, color: top3 ? _flame : kInk)),
      ),
      const SizedBox(width: 8),
      // 268차: 긴 게임 이름은 글씨를 75%까지 줄여서 끝까지 보이게 (그래도 길면 그때만 '…')
      Expanded(
        child: LayoutBuilder(builder: (context, c) {
          final base = DefaultTextStyle.of(context).style.merge(TextStyle(fontSize: big ? 19 : 16, fontWeight: FontWeight.w700, color: kInk));
          var style = base;
          if (c.maxWidth.isFinite && c.maxWidth > 0) {
            final tp = TextPainter(
              text: TextSpan(text: title, style: base),
              maxLines: 1,
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
            )..layout();
            final w = tp.width;
            tp.dispose();
            if (w > c.maxWidth) {
              style = base.copyWith(fontSize: base.fontSize! * (c.maxWidth / w * 0.98).clamp(0.75, 1.0));
            }
          }
          return Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
        }),
      ),
      const SizedBox(width: 6),
      PopularChange(entry: entry),
    ]);
  }
}

/// ▲n(빨강) · ▼n(파랑) · NEW · –(그대로 — 276차: 고정 순위·어제 순위 없음도 회색 대시)
class PopularChange extends StatelessWidget {
  final PopularEntry entry;
  const PopularChange({super.key, required this.entry});

  @override
  Widget build(BuildContext context) {
    if (entry.isNew) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(color: const Color(0xFFFFEDE4), borderRadius: BorderRadius.circular(6)),
        child: const Text('NEW', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: _flame)),
      );
    }
    final c = entry.change;
    if (c == null || c == 0) {
      return const Text('–', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Color(0xFFB0A99E)));
    }
    final up = c > 0;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(up ? Icons.arrow_drop_up_rounded : Icons.arrow_drop_down_rounded, size: 22, color: up ? _red : kBlue),
      Text('${c.abs()}', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: up ? _red : kBlue)),
    ]);
  }
}

/// 펼친 순위 (1~5 | 6~10 두 줄)
class _Panel extends StatelessWidget {
  final List<PopularEntry> entries;
  final Map<String, Map<String, dynamic>> games;
  final String Function(Map<String, dynamic>) title;
  const _Panel({required this.entries, required this.games, required this.title});

  @override
  Widget build(BuildContext context) {
    final half = (entries.length + 1) ~/ 2;
    final cols = [entries.take(half).toList(), entries.skip(half).toList()];
    return Material(
      color: Colors.white,
      elevation: 12,
      shadowColor: Colors.black26,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 22, 22, 22), // 276차: 큰 팝업
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              const Icon(Icons.local_fire_department_rounded, color: _flame, size: 30),
              const SizedBox(width: 10),
              const Expanded(
                child: GuestText('인기 보드게임 순위',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: kInk)),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                iconSize: 30,
                icon: const Icon(Icons.close_rounded, color: kMuted),
              ),
            ]),
            const GuestText('최근 30일 동안 손님들이 많이 찾은 게임이에요',
                style: TextStyle(fontSize: 15, color: kMuted)),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var c = 0; c < 2; c++) ...[
                  if (c > 0) const SizedBox(width: 24),
                  Expanded(
                    child: Column(children: [for (final e in cols[c]) _row(context, e)]),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, PopularEntry e) {
    final g = games[e.gameId]!;
    final img = (g['imageUrl'] ?? '').toString();
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => Navigator.of(context).pop(e.gameId),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7), // 276차: 큰 팝업 — 사진·글씨 크게
        child: Row(children: [
          SizedBox(
            width: 30,
            child: Text('${e.rank}',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: e.rank <= 3 ? _flame : kInk)),
          ),
          const SizedBox(width: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 56,
              height: 56,
              child: hasValidImage(img)
                  ? AppNetworkImage(imageUrl: img, fit: BoxFit.cover, cacheWidth: 160)
                  : const ColoredBox(color: kBg, child: Icon(Icons.casino_outlined, size: 26, color: kMuted)),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(title(g),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: kInk)),
          ),
          const SizedBox(width: 6),
          PopularChange(entry: e),
        ]),
      ),
    );
  }
}

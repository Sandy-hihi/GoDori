import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import 'package:boardpad/services/alert_sound_service.dart';
import 'package:boardpad/services/audio_file_picker.dart';

const _navy = Color(0xFF1E2B3C);

/// 312차: 관리자 웹 '매장 설정' → 알림음 카드
/// 관리자 패드 알림음 5가지(새 주문·직원 호출·포스 전송 실패·지연 주문·배터리 부족)마다 소리 파일을 올리고 크기를 따로 정함.
/// 파일을 안 올리면 기본음(띵동, 플랫폼6 새 주문은 기차 소리). 바꾸면 바로 저장돼 켜져 있는 관리자 패드에 바로 반영
class AlertSoundsCard extends StatefulWidget {
  const AlertSoundsCard({super.key});

  /// 매장 설정 오른쪽 '지금 설정' 요약용 — 이 카드가 읽은 값을 같이 씀(따로 안 읽음)
  static final ValueNotifier<String?> summary = ValueNotifier(null);

  @override
  State<AlertSoundsCard> createState() => _AlertSoundsCardState();
}

class _AlertSoundsCardState extends State<AlertSoundsCard> {
  final _player = AudioPlayer();
  StreamSubscription? _sub;
  Map<AlertSoundKind, AlertSoundConfig> _cfg = {for (final k in AlertSoundKind.values) k: const AlertSoundConfig()};
  StaleOrderConfig _stale = const StaleOrderConfig(); // 320차: 지연 주문 알림 설정
  bool _staleBusy = false;
  LowBatteryConfig _low = const LowBatteryConfig(); // 320차: 배터리 부족 알림 설정
  bool _lowBusy = false;
  final Map<AlertSoundKind, int> _drag = {}; // 슬라이더를 끄는 동안의 dB (놓으면 저장)
  final Set<AlertSoundKind> _busy = {};
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _sub = AlertSoundService.watchAll().listen((a) {
      if (!mounted) return;
      setState(() {
        _cfg = a.sounds;
        _stale = a.stale;
        _low = a.lowBattery;
        _loaded = true;
      });
      _publish();
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    _player.dispose();
    super.dispose();
  }

  void _publish() {
    final files = _cfg.values.where((c) => c.hasFile).length;
    final vols = _cfg.values.where((c) => c.db != 0).length;
    final base = (files == 0 && vols == 0) ? '모두 기본음' : '소리 파일 $files개 · 크기 조절 $vols개';
    // 440차: 요약표에 들어가게 짧게
    final stale = _stale.enabled ? ' · 지연 ${_stale.minutes}분/${_stale.repeatMinutes}분마다' : '';
    final low = _low.enabled ? ' · 배터리 ${_low.percent}%' : '';
    AlertSoundsCard.summary.value = '$base$stale$low';
  }

  // 320차: 배터리 부족 알림 — 켜기·기준 %
  static const _percentChoices = [10, 15, 20, 25, 30, 40, 50];

  Future<void> _saveLow(LowBatteryConfig next) async {
    if (_lowBusy) return;
    setState(() => _lowBusy = true);
    try {
      await AlertSoundService.saveLowBattery(next);
    } catch (e) {
      if (mounted) _snack('저장하지 못했어요. ($e)');
    } finally {
      if (mounted) setState(() => _lowBusy = false);
    }
  }

  Widget _batterySettings() {
    final items = {..._percentChoices, _low.percent}.toList()..sort();
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFD9DEE6))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _low.enabled,
            activeThumbColor: _navy,
            onChanged: _lowBusy ? null : (v) => _saveLow(_low.copyWith(enabled: v)),
            title: const Text('배터리 부족 알림 켜기', style: TextStyle(fontWeight: FontWeight.bold)),
            subtitle: const Text('손님 패드·주문용 패드의 배터리가 기준 % 이하로 내려가면(충전 중이 아닐 때) 관리자 패드가 소리로 알려요. 값은 몇 분마다·변할 때만 올라와서 실시간은 아니에요.'),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('기준'),
              DropdownButton<int>(
                value: _low.percent,
                underline: const SizedBox.shrink(),
                style: const TextStyle(fontWeight: FontWeight.bold, color: _navy, fontSize: 15),
                items: [for (final p in items) DropdownMenuItem(value: p, child: Text('$p%'))],
                onChanged: (_lowBusy || !_low.enabled) ? null : (v) => v == null ? null : _saveLow(_low.copyWith(percent: v)),
              ),
              const Text('이하'),
            ],
          ),
        ],
      ),
    );
  }

  // 320차: 지연 주문 알림 — 켜기·기준 분·반복 분 (바꾸면 바로 저장, 켜져 있는 관리자 패드에 바로 반영)
  static const _minuteChoices = [3, 5, 10, 15, 20, 30, 45, 60, 90, 120];

  Future<void> _saveStale(StaleOrderConfig next) async {
    if (_staleBusy) return;
    setState(() => _staleBusy = true);
    try {
      await AlertSoundService.saveStale(next);
    } catch (e) {
      if (mounted) _snack('저장하지 못했어요. ($e)');
    } finally {
      if (mounted) setState(() => _staleBusy = false);
    }
  }

  Widget _minutePicker(int value, ValueChanged<int> onChanged) {
    final items = {..._minuteChoices, value}.toList()..sort();
    return DropdownButton<int>(
      value: value,
      underline: const SizedBox.shrink(),
      style: const TextStyle(fontWeight: FontWeight.bold, color: _navy, fontSize: 15),
      items: [for (final m in items) DropdownMenuItem(value: m, child: Text('$m분'))],
      onChanged: (_staleBusy || !_stale.enabled)
          ? null
          : (v) {
              if (v != null) onChanged(v);
            },
    );
  }

  Widget _staleSettings() => Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFD9DEE6))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _stale.enabled,
              activeThumbColor: _navy,
              onChanged: _staleBusy ? null : (v) => _saveStale(_stale.copyWith(enabled: v)),
              title: const Text('지연 주문 알림 켜기', style: TextStyle(fontWeight: FontWeight.bold)),
              subtitle: const Text('관리자 패드에서 \'완료\'로 안 바꾼 주문(접수·준비중·준비 완료)이 오래 남아 있으면 소리로 알려요.'),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('주문 후'),
                _minutePicker(_stale.minutes, (v) => _saveStale(_stale.copyWith(minutes: v))),
                const Text('넘게 남아 있으면 한 번 울리고, 그 뒤로도 남아 있으면'),
                _minutePicker(_stale.repeatMinutes, (v) => _saveStale(_stale.copyWith(repeatMinutes: v))),
                const Text('마다 다시 울려요.'),
              ],
            ),
          ],
        ),
      );

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _run(AlertSoundKind k, Future<void> Function() job) async {
    if (_busy.contains(k)) return;
    setState(() => _busy.add(k));
    try {
      await job();
    } catch (e) {
      if (mounted) _snack('저장하지 못했어요. 규칙(배포.bat 5번)과 파일 형식을 확인해 주세요. ($e)');
    } finally {
      if (mounted) setState(() => _busy.remove(k));
    }
  }

  Future<void> _upload(AlertSoundKind k) => _run(k, () async {
        final f = await pickAudioFile();
        if (f == null) return;
        final ext = AlertSoundService.extOf(f.name);
        if (ext == null) {
          _snack('mp3·wav·m4a·aac·ogg 파일만 올릴 수 있어요.');
          return;
        }
        if (f.bytes.length >= AlertSoundService.maxBytes) {
          _snack('파일이 너무 커요. 1MB보다 작게 줄여서 올려 주세요.');
          return;
        }
        if (f.seconds != null && f.seconds! > AlertSoundService.maxSeconds) {
          _snack('소리가 너무 길어요(${f.seconds!.round()}초). ${AlertSoundService.maxSeconds.round()}초 이하로 올려 주세요.');
          return;
        }
        final old = _cfg[k]!;
        final next = await AlertSoundService.upload(k, old, bytes: f.bytes, fileName: f.name, ext: ext);
        await AlertSoundService.save(k, next);
        await AlertSoundService.deleteFile(old.path);
        if (mounted) _snack('${k.label} 알림음을 바꿨어요. 켜져 있는 관리자 패드에 바로 반영돼요.');
      });

  Future<void> _reset(AlertSoundKind k) => _run(k, () async {
        final old = _cfg[k]!;
        await AlertSoundService.save(k, old.copyWith(url: '', name: '', path: ''));
        await AlertSoundService.deleteFile(old.path);
        if (mounted) _snack('${k.label} 알림음을 기본음으로 되돌렸어요.');
      });

  Future<void> _saveDb(AlertSoundKind k, int db) async {
    setState(() => _drag.remove(k));
    if (db == _cfg[k]!.db) return;
    await _run(k, () => AlertSoundService.save(k, _cfg[k]!.copyWith(db: db)));
  }

  Future<void> _preview(AlertSoundKind k) {
    final c = _cfg[k]!.copyWith(db: _drag[k] ?? _cfg[k]!.db);
    return AlertSounds.playWith(_player, k, c);
  }

  Widget _row(AlertSoundKind k) {
    final saved = _cfg[k]!;
    final db = _drag[k] ?? saved.db;
    final pct = ((db - AlertSoundService.minDb) / -AlertSoundService.minDb * 100).round();
    final busy = _busy.contains(k);
    final fileText = saved.hasFile
        ? saved.name
        : (AlertSounds.defaultAsset(k).contains('platform6') ? '기본음 (기차 소리)' : '기본음 (띵동)');
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: const Color(0xFFF5F6F8), borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(k.label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(width: 10),
              Text(k.occasion, style: const TextStyle(color: Colors.black54)),
              const Spacer(),
              if (busy) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(saved.hasFile ? Icons.audio_file_outlined : Icons.music_note_outlined, size: 20, color: _navy),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: Text(fileText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w600, color: saved.hasFile ? _navy : Colors.black54)),
              ),
              OutlinedButton.icon(
                onPressed: (busy || !audioPickSupported) ? null : () => _upload(k),
                icon: const Icon(Icons.upload_file, size: 18),
                label: const Text('파일 올리기'),
              ),
              if (saved.hasFile)
                TextButton(onPressed: busy ? null : () => _reset(k), child: const Text('기본음으로')),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              const Text('작게', style: TextStyle(color: Colors.black54)),
              Expanded(
                child: Slider(
                  value: db.toDouble(),
                  min: AlertSoundService.minDb.toDouble(),
                  max: 0,
                  divisions: -AlertSoundService.minDb,
                  activeColor: _navy,
                  onChanged: busy ? null : (v) => setState(() => _drag[k] = v.round()),
                  onChangeEnd: busy ? null : (v) => _saveDb(k, v.round()),
                ),
              ),
              const Text('크게', style: TextStyle(color: Colors.black54)),
              SizedBox(
                width: 112,
                child: Text('$pct% · ${db == 0 ? '0' : '$db'} dB',
                    textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.bold, color: _navy)),
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: busy ? null : () => _preview(k),
                icon: const Icon(Icons.play_arrow_rounded, size: 20),
                label: const Text('미리듣기'),
              ),
            ],
          ),
          if (k == AlertSoundKind.stale) _staleSettings(), // 320차
          if (k == AlertSoundKind.battery) _batterySettings(), // 320차
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 960),
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('알림음', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
              const SizedBox(width: 12),
              if (!_loaded) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            '매장 관리자 패드에서 울리는 알림음이에요. 알림마다 소리 파일을 올리고 크기를 따로 정할 수 있어요. 바꾸면 바로 저장돼 켜져 있는 패드에 반영돼요.',
            style: TextStyle(color: Colors.black54, height: 1.45),
          ),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: const Color(0xFFF1F4F8), borderRadius: BorderRadius.circular(12)),
            child: Text(
              '· 파일: mp3·wav·m4a·aac·ogg, 1MB·${AlertSoundService.maxSeconds.round()}초 이하${audioPickSupported ? '' : ' (파일 올리기는 관리자 웹에서만 돼요)'}\n'
              '· 크기 100%(0 dB)가 올린 파일의 원래 크기예요. 더 크게 들으려면 소리가 더 큰 파일을 올리거나 태블릿 볼륨을 올려 주세요.\n'
              '· 파일을 안 올리면 기본음이 나와요. 올린 파일을 못 불러오면 기본음으로 대신해요.',
              style: const TextStyle(color: Color(0xFF445064), height: 1.55, fontSize: 13),
            ),
          ),
          const SizedBox(height: 16),
          for (final k in AlertSoundKind.values) ...[
            _row(k),
            if (k != AlertSoundKind.values.last) const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }
}

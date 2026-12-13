import 'package:flutter/material.dart';

import 'package:boardpad/services/task_service.dart';

/// 366차: 업무 완료 기록에 '주기 있는 할 일(이번 주·N일 안에)의 앞선 날 완료'를 더해 주는 틀
///   - [logs] = 그날 기록(실시간 구독). 주기 있는 할 일이 있을 때만 앞선 날 기록을 한 번 더 읽음(할 일마다 몇 개 — loadPeriodLogs)
///   - 날짜·할 일이 바뀌거나 [refresh]가 바뀌면 다시 읽음. 못 읽으면 앞선 기록 없이 보임(오늘 것만)
///   - builder 가 받는 [merged] 를 TaskService.latestDoneIn(merged, 타임, 날짜)에 넣어 쓴다
class PeriodLogsBuilder extends StatefulWidget {
  const PeriodLogsBuilder({
    super.key,
    required this.shifts,
    required this.date,
    required this.logs,
    required this.builder,
    this.refresh = 0,
  });
  final List<TaskShift> shifts; // 보이는 타임들 (주기 있는 할 일만 골라 읽음)
  final String date;
  final List<TaskLog> logs;
  final int refresh;
  final Widget Function(BuildContext context, List<TaskLog> merged) builder;

  @override
  State<PeriodLogsBuilder> createState() => _PeriodLogsBuilderState();
}

class _PeriodLogsBuilderState extends State<PeriodLogsBuilder> {
  String _key = '';
  List<TaskLog> _prior = const [];

  Future<void> _load(String key, List<TaskItem> tasks) async {
    List<TaskLog> got = const [];
    try {
      got = await TaskService.loadPeriodLogs(tasks, widget.date);
    } catch (_) {}
    if (mounted && _key == key) setState(() => _prior = got);
  }

  @override
  Widget build(BuildContext context) {
    final tasks = [for (final s in widget.shifts) for (final t in s.tasks) if (t.periodic) t];
    final key = '${widget.date}|${widget.refresh}|${[for (final t in tasks) '${t.id}:${t.period}:${t.periodDays}'].join(',')}';
    if (key != _key) {
      _key = key;
      if (tasks.isEmpty) {
        _prior = const [];
      } else {
        _load(key, tasks);
      }
    }
    final have = {for (final l in widget.logs) l.id};
    final merged = _prior.isEmpty ? widget.logs : [...widget.logs, ...[for (final l in _prior) if (!have.contains(l.id)) l]];
    return widget.builder(context, merged);
  }
}

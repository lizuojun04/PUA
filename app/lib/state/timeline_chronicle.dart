import 'dart:math' show min;

import 'package:dsh_client/dsh_client.dart' show TimelineAnnotation;

import 'timeline_state.dart';

const _minute = 60000;

const chronicleBurstGap = 5 * _minute;

const chronicleHiatus = 30 * _minute;

const _slack = 2 * _minute;

enum ChronicleFilter { all, reports, milestones, discussions }

class ChronicleTaskEvent {
  const ChronicleTaskEvent({
    required this.treeId,
    required this.taskId,
    required this.title,
    required this.status,
    required this.from,
    required this.to,
    required this.at,
    this.note = '',
  });

  final String treeId;
  final String taskId;
  final String title;
  final TimelineStatus status;
  final double? from;
  final double to;
  final int at;
  final String note;

  bool get moved => from != null && (from! * 100).round() != (to * 100).round();
}

class ReportBranch {
  const ReportBranch(this.report, this.children);

  final TimelineReport report;
  final List<ReportBranch> children;

  List<TimelineReport> get descendants => [
    for (final child in children) ...[child.report, ...child.descendants],
  ];
}

sealed class ChronicleEntry {
  const ChronicleEntry();

  String get id;

  int get at;

  int get start => at;
}

final class ChronicleReport extends ChronicleEntry {
  const ChronicleReport({required this.branch, required this.tasks, required this.notes});

  final ReportBranch branch;

  final List<ChronicleTaskEvent> tasks;

  final int notes;

  TimelineReport get report => branch.report;

  @override
  String get id => 'report:${report.id}';

  @override
  int get at => report.window.end;

  @override
  int get start => report.window.start;
}

final class ChronicleMilestone extends ChronicleEntry {
  const ChronicleMilestone({required this.start, required this.at, required this.events});

  @override
  final int start;
  @override
  final int at;

  final List<ChronicleTaskEvent> events;

  @override
  String get id => 'milestone:$start';
}

final class ChronicleDiscussion extends ChronicleEntry {
  const ChronicleDiscussion(this.note);

  final TimelineAnnotation note;

  @override
  String get id => 'discussion:${note.id}';

  @override
  int get at => (note.reply?.createdAt ?? note.createdAt).millisecondsSinceEpoch;
}

class Chronicle {
  const Chronicle({required this.entries, required this.gaps, required this.counts});

  final List<ChronicleEntry> entries;

  final List<int> gaps;

  final Map<ChronicleFilter, int> counts;

  bool get isEmpty => counts[ChronicleFilter.all] == 0;
}

List<ReportBranch> reportBranches(List<TimelineReport> reports) {
  final byId = {for (final r in reports) r.id: r};
  final nested = {
    for (final r in reports)
      for (final child in r.children)
        if (child != r.id && byId.containsKey(child)) child,
  };
  ReportBranch build(TimelineReport report, Set<String> above) {
    final path = {...above, report.id};
    return ReportBranch(
      report,
      [
        for (final child in report.children)
          if (!path.contains(child) && byId[child] != null) build(byId[child]!, path),
      ]..sort((a, b) => b.report.end.compareTo(a.report.end)),
    );
  }

  return [
    for (final r in reports)
      if (!nested.contains(r.id)) build(r, const {}),
  ]..sort((a, b) => b.report.end.compareTo(a.report.end));
}

List<ChronicleTaskEvent> tasksInReport(List<TimelineTree> trees, TimelineReport report) =>
    _covered(trees, report).tasks;

({int from, int to, List<ChronicleTaskEvent> tasks}) _covered(List<TimelineTree> trees, TimelineReport report) {
  List<ChronicleTaskEvent> within(int from, int to) {
    final events = <ChronicleTaskEvent>[];
    for (final tree in trees) {
      for (final task in tree.tasks) {
        if (task.status == 'retired') continue;
        final edits = [
          for (final r in task.history)
            if (r.at >= from && r.at <= to) r,
        ];
        if (edits.isNotEmpty) {
          events.add(
            ChronicleTaskEvent(
              treeId: tree.id,
              taskId: task.id,
              title: task.title,
              status: edits.last.status,
              from: edits.first.previousProgress,
              to: edits.last.progress,
              at: edits.last.at,
              note: edits.last.note.isNotEmpty || !identical(edits.last, task.history.last)
                  ? edits.last.note
                  : task.note,
            ),
          );
        } else if (task.history.isEmpty && task.updatedAt >= from && task.updatedAt <= to) {
          events.add(_current(tree, task));
        }
      }
    }
    return events..sort((a, b) => b.at.compareTo(a.at));
  }

  final window = report.window;
  if (window.burst) {
    final (from, to) = (window.start - _slack, window.end + _slack);
    final found = within(from, to);
    if (found.isNotEmpty) return (from: from, to: to, tasks: found);
  }
  return (from: report.start, to: report.end, tasks: within(report.start, report.end));
}

List<TimelineReport> reportsForTask(TimelineTask task, List<TimelineReport> reports) {
  final stamps = [for (final r in task.history) r.at, if (task.updatedAt > 0) task.updatedAt];
  if (stamps.isEmpty) return const [];
  return [
    for (final report in reports)
      if (!report.quiet && stamps.any((t) => t >= report.start && t <= report.end)) report,
  ]..sort((a, b) => b.end != a.end ? b.end.compareTo(a.end) : a.level.compareTo(b.level));
}

ChronicleTaskEvent _current(TimelineTree tree, TimelineTask task) => ChronicleTaskEvent(
  treeId: tree.id,
  taskId: task.id,
  title: task.title,
  status: task.status,
  from: null,
  to: task.status == 'done' ? 1 : (task.done / task.total).clamp(0.0, 1.0),
  at: task.updatedAt,
  note: task.note,
);

List<ChronicleTaskEvent> _leafEdits(List<TimelineTree> trees) {
  final events = <ChronicleTaskEvent>[];
  for (final tree in trees) {
    for (final task in tree.tasks) {
      if (task.status == 'retired' || tree.isGroup(task.id)) continue;
      if (task.history.isNotEmpty) {
        for (final r in task.history) {
          events.add(
            ChronicleTaskEvent(
              treeId: tree.id,
              taskId: task.id,
              title: r.title.isNotEmpty ? r.title : task.title,
              status: r.status,
              from: r.previousProgress,
              to: r.progress,
              at: r.at,
              note: r.note,
            ),
          );
        }
      } else if (task.updatedAt > 0 && task.status != 'pending') {
        events.add(_current(tree, task));
      }
    }
  }
  return events..sort((a, b) => b.at.compareTo(a.at));
}

List<ChronicleMilestone> _bursts(List<ChronicleTaskEvent> events) {
  final oldest = events.reversed.toList();
  final bursts = <List<ChronicleTaskEvent>>[];
  for (final e in oldest) {
    if (bursts.isNotEmpty && e.at - bursts.last.last.at <= chronicleBurstGap) {
      bursts.last.add(e);
    } else {
      bursts.add([e]);
    }
  }
  return [
    for (final burst in bursts.reversed)
      () {
        final byTask = <String, ChronicleTaskEvent>{};
        for (final e in burst) {
          final key = '${e.treeId}\u0000${e.taskId}';
          final first = byTask[key];
          byTask[key] = first == null
              ? e
              : ChronicleTaskEvent(
                  treeId: e.treeId,
                  taskId: e.taskId,
                  title: e.title,
                  status: e.status,
                  from: first.from ?? e.from,
                  to: e.to,
                  at: e.at,
                  note: e.note.isNotEmpty ? e.note : first.note,
                );
        }
        return ChronicleMilestone(
          start: burst.first.at,
          at: burst.last.at,
          events: byTask.values.toList()..sort((a, b) => b.at.compareTo(a.at)),
        );
      }(),
  ];
}

Chronicle buildChronicle(TimelineView view, ChronicleFilter filter) {
  final notesPerReport = <String, int>{};
  for (final note in view.annotations) {
    if (note.target.reportId case final id?) notesPerReport[id] = (notesPerReport[id] ?? 0) + 1;
  }
  final worked = <ChronicleReport>[];
  final spans = <(int, int)>[];
  for (final branch in reportBranches([
    for (final r in view.reports)
      if (!r.quiet) r,
  ])) {
    final covered = _covered(view.trees, branch.report);
    spans.add((covered.from, covered.to));
    worked.add(ChronicleReport(branch: branch, tasks: covered.tasks, notes: notesPerReport[branch.report.id] ?? 0));
  }
  final edits = _leafEdits(view.trees);
  final allBursts = _bursts(edits);
  final looseBursts = _bursts([
    for (final e in edits)
      if (!spans.any((s) => e.at >= s.$1 && e.at <= s.$2)) e,
  ]);
  final discussions = [for (final note in view.annotations) ChronicleDiscussion(note)];

  final entries = <ChronicleEntry>[
    ...switch (filter) {
      ChronicleFilter.all => [...worked, ...looseBursts, ...discussions],
      ChronicleFilter.reports => worked,
      ChronicleFilter.milestones => allBursts,
      ChronicleFilter.discussions => discussions,
    },
  ]..sort((a, b) => b.at.compareTo(a.at));
  final gaps = <int>[];
  var since = entries.firstOrNull?.start ?? 0;
  for (final (i, e) in entries.indexed) {
    since = min(since, e.start);
    final gap = i + 1 < entries.length ? since - entries[i + 1].at : 0;
    gaps.add(gap >= chronicleHiatus ? gap : 0);
  }
  return Chronicle(
    entries: entries,
    gaps: gaps,
    counts: {
      ChronicleFilter.all: worked.length + looseBursts.length + discussions.length,
      ChronicleFilter.reports: worked.length,
      ChronicleFilter.milestones: allBursts.length,
      ChronicleFilter.discussions: discussions.length,
    },
  );
}

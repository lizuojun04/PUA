
import 'dart:convert';
import 'dart:math' show max;

import 'package:dsh_client/dsh_client.dart' show DshProtocolException, TimelineAnnotation;

Map<String, Object?>? _map(Object? v) => v is Map ? v.cast<String, Object?>() : null;
List<Object?>? _list(Object? v) => v is List ? v.cast<Object?>() : null;
String? _str(Object? v) => v is String ? v : null;
int? _int(Object? v) => v is num && v.isFinite ? v.round() : null;

typedef TimelineStatus = String;

double? _fraction(Object? v) => v is num && v.isFinite ? v.toDouble().clamp(0.0, 1.0) : null;

class TimelineRevision {
  const TimelineRevision({
    required this.at,
    required this.status,
    required this.progress,
    this.previousProgress,
    this.title = '',
    this.note = '',
    this.details = '',
    this.priority,
  });

  static TimelineRevision? fromJson(Object? value) {
    final json = _map(value);
    final at = _int(json?['at']);
    if (json == null || at == null || at <= 0) return null;
    return TimelineRevision(
      at: at,
      status: _str(json['status']) ?? 'pending',
      progress: _fraction(json['progress']) ?? 0,
      previousProgress: _fraction(json['previousProgress']),
      title: _str(json['title']) ?? '',
      note: _str(json['note']) ?? '',
      details: _str(json['details']) ?? '',
      priority: _str(json['priority']),
    );
  }

  final int at;
  final TimelineStatus status;
  final double progress;
  final double? previousProgress;
  final String title;
  final String note;

  final String details;
  final String? priority;
}

class TimelineTask {
  const TimelineTask({
    required this.id,
    required this.parent,
    required this.title,
    required this.status,
    required this.done,
    required this.total,
    required this.timeShare,
    this.description = '',
    this.note = '',
    this.details = '',
    this.priority,
    this.updatedAt = 0,
    this.createdAt = 0,
    this.parallel = false,
    this.history = const [],
  });

  static TimelineTask? fromJson(Object? value) {
    final json = _map(value);
    final id = _str(json?['id']);
    final title = _str(json?['title']);
    final status = _str(json?['status']);
    final done = _list(json?['done']);
    if (json == null || id == null || title == null || status == null || done == null || done.length != 2) return null;
    final total = (done[1] as num?)?.toDouble() ?? 0;
    if (total <= 0) return null;
    return TimelineTask(
      id: id,
      parent: _str(json['parent']),
      title: title,
      status: status,
      done: (done[0] as num?)?.toDouble() ?? 0,
      total: total,
      timeShare: (json['timeShare'] as num?)?.toDouble() ?? 1,
      description: _str(json['description']) ?? '',
      note: _str(json['note']) ?? '',
      details: _str(json['details']) ?? '',
      priority: _str(json['priority']),
      updatedAt: _int(json['updatedAt']) ?? 0,
      createdAt: _int(json['createdAt']) ?? 0,
      parallel: json['mode'] == 'parallel',
      history: [...?_list(json['history'])?.map(TimelineRevision.fromJson).nonNulls],
    );
  }

  final String id;
  final String? parent;
  final String title;
  final TimelineStatus status;

  final double done;
  final double total;

  final double timeShare;
  final String description;
  final String note;
  final String details;

  final String? priority;
  final int updatedAt;
  final int createdAt;

  final bool parallel;

  final List<TimelineRevision> history;
}

class TimelineTree {
  const TimelineTree({
    required this.id,
    required this.title,
    required this.tasks,
    this.description = '',
    this.createdAt = 0,
  });

  static TimelineTree? fromJson(Object? value) {
    final json = _map(value);
    final id = _str(json?['id']);
    final title = _str(json?['title']);
    if (json == null || id == null || title == null) return null;
    return TimelineTree(
      id: id,
      title: title,
      description: _str(json['description']) ?? '',
      createdAt: _int(json['createdAt']) ?? 0,
      tasks: [...?_list(json['tasks'])?.map(TimelineTask.fromJson).nonNulls],
    );
  }

  final String id;
  final String title;
  final String description;
  final int createdAt;
  final List<TimelineTask> tasks;

  TimelineTask? task(String id) {
    for (final task in tasks) {
      if (task.id == id) return task;
    }
    return null;
  }

  bool isGroup(String id) => tasks.any((t) => t.parent == id && t.status != 'retired');

  List<TimelineTask> pathTo(TimelineTask task) {
    final path = <TimelineTask>[];
    final seen = {task.id};
    var parent = task.parent == null ? null : this.task(task.parent!);
    while (parent != null && seen.add(parent.id)) {
      path.insert(0, parent);
      parent = parent.parent == null ? null : this.task(parent.parent!);
    }
    return path;
  }

  List<TimelineTask> childrenOf(String? parent) => [
    for (final task in tasks)
      if (task.parent == parent && task.status != 'retired') task,
  ];

  List<TimelineTask> get working {
    final parents = {
      for (final task in tasks)
        if (task.status != 'retired') task.parent,
    };
    return [
      for (final task in tasks)
        if (task.status == 'active' && !parents.contains(task.id)) task,
    ];
  }

  int get updatedAt => tasks.fold(0, (latest, task) => task.updatedAt > latest ? task.updatedAt : latest);
}

class TimelineReport {
  const TimelineReport({
    required this.id,
    required this.level,
    required this.start,
    required this.end,
    required this.progress,
    this.uncertainties = const [],
    this.userActions = const [],
    this.children = const [],
    this.quiet = false,
    this.toolCount = 0,
    this.workMs,
    this.ranges = const [],
    this.policy = '',
  });

  static TimelineReport? fromJson(Object? value) {
    final json = _map(value);
    final id = _str(json?['id']);
    final level = _int(json?['level']);
    final start = _int(json?['start']);
    final end = _int(json?['end']);
    final summary = _map(json?['summary']);
    if (json == null || id == null || level == null || start == null || end == null || summary == null) return null;
    List<String> lines(String key) => [...?_list(summary[key])?.map(_str).nonNulls.where((s) => s.trim().isNotEmpty)];
    final workMs = _int(json['workMs']);
    final ranges = [
      for (final pair in _list(json['ranges']) ?? const <Object?>[])
        if (_list(pair) case [final num from, final num to] when to > from) (from.round(), to.round()),
    ];
    return TimelineReport(
      id: id,
      level: level,
      start: start,
      end: end,
      progress: lines('progress'),
      uncertainties: lines('uncertainties'),
      userActions: lines('userActions'),
      children: [...?_list(json['children'])?.map(_str).nonNulls],
      quiet: json['source'] == 'no-activity' && (workMs ?? 0) <= 0 && ranges.isEmpty,
      toolCount: _int(json['toolCount']) ?? 0,
      workMs: workMs,
      ranges: ranges,
      policy: _str(json['policy']) ?? '',
    );
  }

  final String id;

  final int level;
  final int start;
  final int end;
  final List<String> progress;
  final List<String> uncertainties;
  final List<String> userActions;

  final List<String> children;

  final bool quiet;

  final int toolCount;

  final int? workMs;

  final List<(int, int)> ranges;

  final String policy;

  ({int start, int end, bool burst}) get window {
    if (ranges.isEmpty) return (start: start, end: end, burst: false);
    final latest = ranges.reduce((a, b) => b.$2 > a.$2 ? b : a);
    return (start: latest.$1, end: latest.$2, burst: true);
  }

  int? get periodMs {
    try {
      final values = jsonDecode(policy);
      if (values is! List || level < 0 || level >= values.length) return null;
      var period = 0;
      for (final (i, value) in values.take(level + 1).indexed) {
        if (value is! num || !value.isFinite || value <= 0) return null;
        period = i == 0 ? value.round() : (period * value).round();
      }
      return period;
    } on FormatException {
      return null;
    }
  }

  int get workedMs {
    final w = window;
    return workMs ?? max(0, w.end - w.start);
  }
}

class TimelineView {
  const TimelineView({
    required this.trees,
    required this.reports,
    this.annotations = const [],
    this.activeTreeId,
    this.error,
  });

  static TimelineView? fromJson(Object? value) {
    final json = _map(value);
    if (json == null) return null;
    return TimelineView(
      trees: [...?_list(json['trees'])?.map(TimelineTree.fromJson).nonNulls],
      reports: [...?_list(json['reports'])?.map(TimelineReport.fromJson).nonNulls],
      annotations: [...?_list(json['annotations'])?.map(_annotation).nonNulls],
      activeTreeId: _str(json['activeTreeId']),
      error: _str(json['error']),
    );
  }

  final List<TimelineTree> trees;
  final List<TimelineReport> reports;

  final List<TimelineAnnotation> annotations;
  final String? activeTreeId;

  final String? error;

  List<TimelineAnnotation> notesOn(String tree, [String? task]) => [
    for (final note in annotations)
      if (note.target.treeId == tree && note.target.taskId == task) note,
  ];

  List<TimelineAnnotation> notesOnReport(String report) => [
    for (final note in annotations)
      if (note.target.kind == 'report' && note.target.reportId == report) note,
  ];

  TimelineTree? tree(String id) {
    for (final tree in trees) {
      if (tree.id == id) return tree;
    }
    return null;
  }

  TimelineReport? report(String id) {
    for (final report in reports) {
      if (report.id == id) return report;
    }
    return null;
  }

  TimelineTree? get shown {
    for (final tree in trees) {
      if (tree.id == activeTreeId) return tree;
    }
    return trees.lastOrNull;
  }

  bool get isEmpty => trees.isEmpty && reports.isEmpty;
}

class TimelineMeasure {
  const TimelineMeasure({required this.progress, required this.status, required this.parts, required this.leaves});

  final double progress;
  final TimelineStatus status;

  final Map<String, double> parts;

  final Map<String, int> leaves;
}

const timelineSegments = ['done', 'active', 'pending', 'blocked'];

String _remainder(TimelineStatus status) => status == 'active' || status == 'blocked' ? status : 'pending';

Map<String?, TimelineMeasure> measureTimeline(TimelineTree tree) {
  final children = <String?, List<TimelineTask>>{};
  for (final task in tree.tasks) {
    if (task.status == 'retired') continue;
    (children[task.parent] ??= []).add(task);
  }
  final result = <String?, TimelineMeasure>{};

  TimelineMeasure? visit(String? id) {
    final rows = children[id];
    if (rows == null) return null;
    final values = [
      for (final task in rows)
        (
          task: task,
          value:
              visit(task.id) ??
              () {
                final progress = task.status == 'done' ? 1.0 : task.done / task.total;
                return TimelineMeasure(
                  progress: progress,
                  status: task.status,
                  parts: {
                    for (final s in timelineSegments) s: 0.0,
                    'done': progress,
                    _remainder(task.status): 1 - progress,
                  },
                  leaves: {
                    for (final s in timelineSegments) s: 0,
                    task.status == 'done' ? 'done' : _remainder(task.status): 1,
                  },
                );
              }(),
        ),
    ];
    for (final (:task, :value) in values) {
      result[task.id] = value;
    }
    final largest = rows.map((t) => t.timeShare).reduce((a, b) => a > b ? a : b);
    final total = values.fold(0.0, (sum, v) => sum + v.task.timeShare / largest);
    final states = values.map((v) => v.value.status).toList();
    final status = states.every((s) => s == 'done')
        ? 'done'
        : states.contains('active')
        ? 'active'
        : states.contains('blocked')
        ? 'blocked'
        : states.contains('paused')
        ? 'paused'
        : 'pending';
    final weighted = values.fold(0.0, (sum, v) => sum + v.task.timeShare / largest * v.value.progress);
    final progress = status == 'done' ? 1.0 : (weighted / total).clamp(0.0, 0.9999);
    final parts = {for (final s in timelineSegments) s: 0.0};
    final leaves = {for (final s in timelineSegments) s: 0};
    for (final (:task, :value) in values) {
      for (final s in timelineSegments) {
        parts[s] = parts[s]! + task.timeShare / largest / total * value.parts[s]!;
        leaves[s] = leaves[s]! + value.leaves[s]!;
      }
    }
    parts['done'] = progress;
    final rest = parts['active']! + parts['pending']! + parts['blocked']!;
    for (final s in const ['active', 'pending', 'blocked']) {
      parts[s] = rest == 0 ? 0 : parts[s]! / rest * (1 - progress);
    }
    if (rest == 0) parts[_remainder(status)] = 1 - progress;
    final measure = TimelineMeasure(progress: progress, status: status, parts: parts, leaves: leaves);
    result[id] = measure;
    return measure;
  }

  visit(null);
  return result;
}

TimelineAnnotation? _annotation(Object? value) {
  try {
    return TimelineAnnotation.fromJson(value);
  } on DshProtocolException {
    return null;
  }
}

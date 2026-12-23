part of 'dsh_ui_model.dart';

const dshUiPlotSamples = 161;

double dshUiPlotX(double min, double max, int s) => min + (max - min) * (s / (dshUiPlotSamples - 1));

const dshUiPlotBreak = 4.0;

abstract final class DshUiPlotLimits {
  static const curves = 4;
  static const points = 200;
  static const marks = 8;
}

final class DshUiPlotCurve {
  const DshUiPlotCurve({this.name, required this.ys, required this.formula, required this.from, required this.to});

  final String? name;

  final List<double?> ys;

  final DshUiFormula formula;
  final double from;
  final double to;
}

final class DshUiPlotMark {
  const DshUiPlotMark(this.x, this.y, this.label);

  final double x;
  final double y;
  final String? label;
}

final class DshUiPlot extends DshUiNode {
  const DshUiPlot({
    required super.path,
    required this.xMin,
    required this.xMax,
    required this.yMin,
    required this.yMax,
    this.curves = const [],
    this.points = const [],
    this.marks = const [],
    this.xLabel,
    this.yLabel,
    this.caption,
    this.data,
    super.truncation,
  });

  final double xMin;
  final double xMax;
  final double yMin;
  final double yMax;
  final List<DshUiPlotCurve> curves;
  final List<(double, double)> points;
  final List<DshUiPlotMark> marks;
  final String? xLabel;
  final String? yLabel;
  final String? caption;

  final Object? data;

  double xAt(int sample) => dshUiPlotX(xMin, xMax, sample);

  double? yOf(int i, double x) {
    final curve = curves[i];
    if (x < curve.from || x > curve.to) return null;
    return curve.formula.evaluate(data, x: x);
  }
}

(double, double)? _range(Object? raw) {
  if (raw is! List || raw.length != 2) return null;
  final [a, b] = raw;
  if (a is! num || b is! num || !a.isFinite || !b.isFinite || a >= b || !(b - a).isFinite) return null;
  return (a.toDouble(), b.toDouble());
}

double? _finiteNumber(Object? v) => v is num && v.isFinite ? v.toDouble() : null;

DshUiNode _plot(Map<String, Object?> raw, String path, _Ctx ctx) {
  final xRange = _range(raw['x']) ?? _range(raw['domain']);
  if (raw['x'] != null && xRange == null) ctx.note('$path.x', appL10n.viewUiPlotRange);
  final (xMin, xMax) = xRange ?? (-10.0, 10.0);
  final rawY = raw['y'];
  final one = raw['fn'] ?? raw['fns'] ?? raw['functions'] ?? (rawY is String ? rawY : null);
  final rawFns = one is List ? one : (one == null ? const <Object?>[] : [one]);
  final curves = <DshUiPlotCurve>[];
  final notes = <String>[];
  for (final (i, item) in rawFns.indexed) {
    if (curves.length >= DshUiPlotLimits.curves) {
      ctx.note('$path.fn', appL10n.viewUiItemLimit(rawFns.length, DshUiPlotLimits.curves));
      notes.add(appL10n.viewUiFirstSeriesCount(DshUiPlotLimits.curves));
      break;
    }
    final source = item is String ? item : (item is Map ? item['fn'] ?? item['y'] ?? item['expr'] : null);
    final formula = source is String ? compileDshUiFormula(source, variable: 'x', live: true) : null;
    if (formula == null) {
      ctx.note('$path.fn[$i]', appL10n.plugInputFormula);
      continue;
    }
    final own = item is Map ? _range(item['x'] ?? item['domain']) : null;
    final (lo, hi) = own ?? (xMin, xMax);
    final ys = [
      for (var s = 0; s < dshUiPlotSamples; s++)
        if (dshUiPlotX(xMin, xMax, s) case final x when x >= lo && x <= hi) formula.evaluate(ctx.data, x: x) else null,
    ];
    curves.add(
      DshUiPlotCurve(
        name: item is Map ? _clip(_string(item['name']), 40) : null,
        ys: List.unmodifiable(ys),
        formula: formula,
        from: own?.$1 ?? double.negativeInfinity,
        to: own?.$2 ?? double.infinity,
      ),
    );
  }
  final points = <(double, double)>[];
  final rawPoints = raw['points'];
  if (rawPoints is List) {
    for (final p in rawPoints) {
      if (points.length >= DshUiPlotLimits.points) {
        ctx.note('$path.points', appL10n.viewUiItemLimit(rawPoints.length, DshUiPlotLimits.points));
        break;
      }
      final (x, y) = switch (p) {
        [final a, final b] => (_finiteNumber(a), _finiteNumber(b)),
        {'x': final a, 'y': final b} => (_finiteNumber(a), _finiteNumber(b)),
        _ => (null, null),
      };
      if (x != null && y != null) points.add((x, y));
    }
  }
  final marks = <DshUiPlotMark>[];
  final rawMarks = raw['marks'];
  if (rawMarks is List) {
    if (rawMarks.length > DshUiPlotLimits.marks) {
      ctx.note('$path.marks', appL10n.viewUiItemLimit(rawMarks.length, DshUiPlotLimits.marks));
    }
    for (final m in rawMarks.take(DshUiPlotLimits.marks)) {
      if (m is! Map) continue;
      final x = _finiteNumber(m['x']);
      final y = _finiteNumber(m['y']);
      if (x != null && y != null) marks.add(DshUiPlotMark(x, y, _clip(_string(m['label']), 24)));
    }
  }
  if (curves.isEmpty && points.isEmpty && marks.isEmpty) {
    return ctx.broken('$path.fn', appL10n.viewUiPlotEmpty, type: 'plot');
  }
  final yRange = _range(raw['yRange']) ?? _range(rawY);
  final (yMin, yMax) =
      yRange ??
      _fitY([
        for (final c in curves) ...c.ys.whereType<double>(),
        for (final (_, y) in points) y,
        for (final m in marks) m.y,
      ]);
  return DshUiPlot(
    path: path,
    xMin: xMin,
    xMax: xMax,
    yMin: yMin,
    yMax: yMax,
    curves: List.unmodifiable(curves),
    points: List.unmodifiable(points),
    marks: List.unmodifiable(marks),
    xLabel: _clip(_string(raw['xLabel']), 12),
    yLabel: _clip(_string(raw['yLabel']), 12),
    caption: _clip(_string(raw['caption']), DshUiLimits.label),
    data: ctx.data,
    truncation: notes.isEmpty ? null : appL10n.viewUiTruncated(notes.join(appL10n.viewListSeparator)),
  );
}

(double, double) _fitY(List<double> values) {
  if (values.isEmpty) return (-1, 1);
  final sorted = [...values]..sort();
  var lo = sorted.first;
  var hi = sorted.last;
  if (sorted.length >= 40) {
    final cut = (sorted.length * 0.01).ceil();
    final innerLo = sorted[cut];
    final innerHi = sorted[sorted.length - 1 - cut];
    final inner = innerHi - innerLo;
    if (inner > 0 && hi - lo > inner * 4) (lo, hi) = (innerLo, innerHi);
  }
  final flat = hi - lo <= math.max(lo.abs(), hi.abs()) * 1e-9;
  final room = flat ? math.max(lo.abs() * 0.1, 1.0) : hi * 0.08 - lo * 0.08;
  final bottom = lo - room;
  final top = hi + room;
  if (bottom.isFinite && top.isFinite && (top - bottom).isFinite) return (bottom, top);
  return (bottom.isFinite && (hi - bottom).isFinite ? bottom : lo, top.isFinite && (top - lo).isFinite ? top : hi);
}


final class DshUiQuiz extends DshUiNode {
  const DshUiQuiz({
    required super.path,
    required this.question,
    required this.options,
    required this.answers,
    this.explain,
  });

  final String question;
  final List<String> options;
  final Set<int> answers;
  final String? explain;

  bool get multi => answers.length > 1;
}

DshUiNode _quiz(Map<String, Object?> raw, String path, _Ctx ctx) {
  final question = _string(raw['question'] ?? raw['text'] ?? raw['title']);
  if (question == null || question.trim().isEmpty) {
    return ctx.broken('$path.question', appL10n.viewUiExpectedString, type: 'quiz');
  }
  final rawOptions = raw['options'];
  final kept = <String>[];
  final fromSource = <int, int>{};
  final dropped = <Object>{};
  if (rawOptions is List) {
    for (final (i, o) in rawOptions.indexed) {
      final label = o is Map ? _string(o['label']) : _string(o);
      if (label == null || label.trim().isEmpty) continue;
      if (i >= DshUiLimits.options) {
        dropped
          ..add(i)
          ..add(label.trim());
        continue;
      }
      fromSource[i] = kept.length;
      kept.add(label.trim());
    }
    if (rawOptions.length > DshUiLimits.options) {
      ctx.note('$path.options', appL10n.viewUiItemLimit(rawOptions.length, DshUiLimits.options));
    }
  }
  if (kept.length < 2) {
    return ctx.broken('$path.options', appL10n.viewUiNoOptions, type: 'quiz');
  }
  final answers = <int>{};
  final rawAnswer = raw['answer'] ?? raw['answers'] ?? raw['correct'];
  for (final a in rawAnswer is List ? rawAnswer : [rawAnswer]) {
    final index = switch (a) {
      final int i => fromSource[i] ?? -1,
      final String label => kept.indexOf(label.trim()),
      _ => -1,
    };
    if (index >= 0) {
      answers.add(index);
    } else if (dropped.contains(a is String ? a.trim() : a)) {
      return ctx.broken('$path.answer', appL10n.viewUiQuizAnswer, type: 'quiz');
    }
  }
  final options = [for (final label in kept) _clip(label, DshUiLimits.label)!];
  if (answers.isEmpty) {
    return ctx.broken('$path.answer', appL10n.viewUiQuizAnswer, type: 'quiz');
  }
  return DshUiQuiz(
    path: path,
    question: _clip(question.trim(), DshUiLimits.text)!,
    options: List.unmodifiable(options),
    answers: Set.unmodifiable(answers),
    explain: _clip(_string(raw['explain'] ?? raw['explanation']), DshUiLimits.text),
  );
}

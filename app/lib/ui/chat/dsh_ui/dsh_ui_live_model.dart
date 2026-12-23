part of 'dsh_ui_model.dart';

final class DshUiLive {
  const DshUiLive._(this.template, this.data, this.calc, this.bytes, this.issues);

  final Map<String, Object?> template;

  final Map<String, Object?> data;

  final List<(String, String)> calc;
  final int bytes;

  final List<DshUiIssue> issues;
}

const dshUiCalcLimit = 24;

final _calcName = RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,63}$');

final _liveOnlyTypes = {...dshUiChatComponents}..removeAll(_types);

bool dshUiWantsLive(Map<String, Object?> json) {
  if (json['v'] == 2 || json.containsKey('data') || json.containsKey('calc')) return true;
  var budget = 400;
  bool walk(Object? v, int depth) {
    if (depth > 16 || --budget < 0) return false;
    if (v is Map) {
      if (v.containsKey('=')) return true;
      final type = v['type'];
      if (type is String && _liveOnlyTypes.contains(type)) return true;
      return v.values.any((child) => walk(child, depth + 1));
    }
    if (v is List) return v.any((child) => walk(child, depth + 1));
    return false;
  }

  return walk(json, 0);
}

DshUiParse parseDshUiLiveSource(Map<String, Object?> json, {int bytes = 0, List<DshUiIssue> issues = const []}) {
  final notes = [...issues];
  final rawData = json['data'];
  final data = <String, Object?>{
    if (rawData is Map)
      for (final e in rawData.entries) '${e.key}': e.value,
  };
  if (rawData != null && rawData is! Map) notes.add(DshUiIssue('view.data', appL10n.viewUiExpectedObject));
  final calc = <(String, String)>[];
  final rawCalc = json['calc'];
  if (rawCalc is Map) {
    for (final e in rawCalc.entries) {
      final name = '${e.key}';
      final source = e.value;
      if (calc.length >= dshUiCalcLimit || !_calcName.hasMatch(name) || source is! String) {
        notes.add(DshUiIssue('view.calc.$name', appL10n.plugInputFormula));
        continue;
      }
      calc.add((name, source));
    }
  }
  final template = normalizeDshUi(<String, Object?>{
    for (final e in json.entries)
      if (e.key != 'data' && e.key != 'calc' && e.key != 'v') e.key: e.value,
  }, keepText: true);
  if (template is! Map<String, Object?>) {
    return DshUiInvalid(DshUiIssue('view', appL10n.viewUiExpectedObject));
  }
  final taken = <String>{for (final key in data.keys) 'data.$key'};
  void collect(Object? v, int depth) {
    if (depth > DshUiProfile.jsonNesting) return;
    if (v is List) {
      for (final item in v) {
        collect(item, depth + 1);
      }
    } else if (v is Map) {
      if (v['bind'] case final String bind) {
        final full = bind.startsWith('data.') ? bind : 'data.$bind';
        if (dshUiInputPath(full) case final path?) {
          for (var i = 1; i <= path.length; i++) {
            taken.add('data.${path.take(i).join('.')}');
          }
        }
      }
      for (final item in v.values) {
        collect(item, depth + 1);
      }
    }
  }

  collect(template, 0);
  var unnamed = 0;
  String private() {
    while (true) {
      final bind = 'data._input${unnamed++}';
      if (taken.add(bind)) return bind;
    }
  }

  Object? bindInputs(Object? v, int depth) {
    if (depth > DshUiProfile.jsonNesting) return v;
    if (v is List) return [for (final item in v) bindInputs(item, depth + 1)];
    if (v is! Map<String, Object?> || dshUiBindingPath(v) != null || v.containsKey('=')) return v;
    final out = <String, Object?>{for (final e in v.entries) e.key: bindInputs(e.value, depth + 1)};
    if (!dshUiPluginInputTypes.contains(out['type'])) return out;
    var bind = out['bind'];
    if (bind is String && !bind.startsWith('data.')) bind = 'data.$bind';
    if (bind is! String || dshUiInputPath(bind) == null) bind = private();
    out['bind'] = bind;
    final path = dshUiInputPath(bind)!;
    if (dshUiLookup(data, path) is DshUiMissing) {
      final seed = switch (out['value']) {
        {'=': final String source} => evaluateDshUiFormula(source, data, live: true),
        final Map<Object?, Object?> _ => null,
        final other => other,
      };
      final fallback = seed ?? _untouched(out);
      if (fallback != null) _writeData(data, path, fallback);
    }
    final options = out['options'];
    if (const ['select', 'segmented', 'chips'].contains(out['type']) && options is List) {
      out['options'] = [
        for (final o in options)
          switch (o) {
            final num n => _numberText(n),
            {'value': final num n} => {...o, 'value': _numberText(n)},
            _ => o,
          },
      ];
      switch (dshUiLookup(data, path)) {
        case final num n:
          _writeData(data, path, _numberText(n));
        case final List<Object?> list when list.any((v) => v is num):
          _writeData(data, path, [for (final v in list) v is num ? _numberText(v) : v]);
      }
    }
    return out;
  }

  final live = DshUiLive._(
    bindInputs(template, 0) as Map<String, Object?>,
    data,
    List.unmodifiable(calc),
    bytes,
    List.unmodifiable(notes),
  );
  return parseDshUiLive(live, live.data);
}

Object? _untouched(Map<String, Object?> input) {
  final type = input['type'];
  if (type == 'toggle') return false;
  if (type != 'slider' && type != 'stepper' || input['range'] == true) return null;
  num? bound(String key, num fallback) => switch (input[key]) {
    null => fallback,
    final num n when n.isFinite => n,
    _ => null,
  };
  final lo = bound('min', type == 'slider' ? 0 : -1e9);
  final hi = bound('max', type == 'slider' ? 100 : 1e9);
  if (lo == null || hi == null || lo >= hi) return null;
  return type == 'slider' ? lo : (0 as num).clamp(lo, hi);
}

String _numberText(num n) => n.isFinite && n == n.roundToDouble() && n.abs() < 1e15 ? '${n.round()}' : '$n';

void _writeData(Map<String, Object?> data, List<String> path, Object? value) {
  var at = data;
  for (final key in path.take(path.length - 1)) {
    final next = at[key];
    if (next is Map<String, Object?>) {
      at = next;
    } else {
      final made = <String, Object?>{};
      at[key] = made;
      at = made;
    }
  }
  at[path.last] = value;
}

DshUiParse parseDshUiLive(DshUiLive live, Object? data) {
  final issues = [...live.issues];
  final full = <String, Object?>{
    if (data is Map)
      for (final e in data.entries) '${e.key}': e.value,
  };
  for (final (name, source) in live.calc) {
    final value = compileDshUiFormula(source, live: true)?.evaluate(full);
    if (value == null) {
      full.remove(name);
      issues.add(DshUiIssue('view.calc.$name', appL10n.plugInputFormula));
    } else {
      full[name] = value;
    }
  }
  final template = resolveDshUiFormulas(
    dshUiInputBindings(live.template),
    full,
    (path) => issues.add(DshUiIssue(path, appL10n.plugInputFormula)),
    live: true,
  );
  final resolved = resolveDshUiBindings(template, full, view: true);
  return switch (dshUiFromJson(
    resolved,
    bytes: live.bytes,
    issues: issues,
    profile: DshUiProfile.liveCard,
    data: full,
  )) {
    DshUiParsed(:final view) => DshUiParsed(
      DshUiView(
        root: view.root,
        title: view.title,
        issues: view.issues,
        bytes: view.bytes,
        version: view.version,
        live: live,
      ),
    ),
    final DshUiInvalid invalid => invalid,
  };
}

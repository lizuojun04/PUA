import 'dart:math' as math;

import 'dsh_ui_bind.dart';
import 'dsh_ui_model.dart' show formatDshUiFixed, formatDshUiValue;

const dshUiFormulaLength = 256;
const dshUiFormulaTokens = 128;
const dshUiFormulaDepth = 16;

const dshUiFormulaDigits = 6;

final class DshUiFormula {
  DshUiFormula._(this._eval);

  final double Function(_Env env) _eval;

  double? evaluate(Object? data, {double x = 0}) {
    try {
      final value = _eval(_Env(data, x));
      return value.isFinite ? value : null;
    } on FormatException {
      return null;
    }
  }
}

final class _Env {
  _Env(this.data, this.x);
  final Object? data;
  final double x;
}

final _compiled = <String, DshUiFormula?>{};

DshUiFormula? compileDshUiFormula(String source, {String? variable, bool live = false}) {
  if (source.isEmpty || source.length > dshUiFormulaLength) return null;
  final key = '${variable ?? ''}\u0000${live ? 1 : 0}\u0000$source';
  if (_compiled.containsKey(key)) {
    final hit = _compiled.remove(key);
    _compiled[key] = hit;
    return hit;
  }
  DshUiFormula? formula;
  try {
    final parser = _Formula(source, variable, live);
    final eval = parser.expression();
    parser.space();
    formula = parser.at == source.length ? DshUiFormula._(eval) : null;
  } on FormatException {
    formula = null;
  }
  if (_compiled.length >= 256) _compiled.remove(_compiled.keys.first);
  _compiled[key] = formula;
  return formula;
}

double? evaluateDshUiFormula(String source, Object? data, {bool live = false}) =>
    compileDshUiFormula(source, live: live)?.evaluate(data);

typedef _Eval = double Function(_Env env);

Never _fail() => throw const FormatException('Invalid bounded formula');

double _finite(double n) {
  if (!n.isFinite) _fail();
  return n;
}

double _clamp(List<double> a) => a[1] <= a[2] ? math.max(a[1], math.min(a[2], a[0])) : _fail();

final Map<String, (int, int, double Function(List<double>))> _baseFunctions = {
  'abs': (1, 1, (a) => a[0].abs()),
  'min': (2, 2, (a) => math.min(a[0], a[1])),
  'max': (2, 2, (a) => math.max(a[0], a[1])),
  'clamp': (3, 3, _clamp),
};

final Map<String, (int, int, double Function(List<double>))> _functions = {
  'abs': (1, 1, (a) => a[0].abs()),
  'min': (2, 8, (a) => a.reduce(math.min)),
  'max': (2, 8, (a) => a.reduce(math.max)),
  'clamp': (3, 3, _clamp),
  'sqrt': (1, 1, (a) => math.sqrt(a[0])),
  'pow': (2, 2, (a) => math.pow(a[0], a[1]).toDouble()),
  'exp': (1, 1, (a) => math.exp(a[0])),
  'ln': (1, 1, (a) => math.log(a[0])),
  'log': (1, 1, (a) => math.log(a[0]) / math.ln10),
  'sin': (1, 1, (a) => math.sin(a[0])),
  'cos': (1, 1, (a) => math.cos(a[0])),
  'tan': (1, 1, (a) => math.tan(a[0])),
  'asin': (1, 1, (a) => math.asin(a[0])),
  'acos': (1, 1, (a) => math.acos(a[0])),
  'atan': (1, 1, (a) => math.atan(a[0])),
  'atan2': (2, 2, (a) => math.atan2(a[0], a[1])),
  'hypot': (2, 2, (a) => math.sqrt(a[0] * a[0] + a[1] * a[1])),
  'floor': (1, 1, (a) => a[0].floorToDouble()),
  'ceil': (1, 1, (a) => a[0].ceilToDouble()),
  'sign': (1, 1, (a) => a[0].sign),
  'round': (1, 2, _round),
};

double _round(List<double> a) {
  if (a.length == 1) return a[0].roundToDouble();
  final digits = a[1];
  if (digits != digits.roundToDouble() || digits < 0 || digits > dshUiFormulaDigits) _fail();
  final scale = math.pow(10, digits).toDouble();
  return (a[0] * scale).roundToDouble() / scale;
}

class _Formula {
  _Formula(this.source, this.variable, this.live);
  final String source;
  final String? variable;
  final bool live;
  int at = 0;
  int tokens = 0;
  int depth = 0;
  static final _number = RegExp(r'(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?');
  static final _path = RegExp(r'data(?:\.[A-Za-z_][A-Za-z0-9_]*|\[[0-9]{1,6}\])+');
  static final _name = RegExp(r'[A-Za-z_][A-Za-z0-9_]*');

  void token() {
    if (++tokens > dshUiFormulaTokens) _fail();
  }

  void space() {
    while (at < source.length && const [' ', '\t', '\n', '\r'].contains(source[at])) {
      at++;
    }
  }

  bool take(String text) {
    space();
    if (!source.startsWith(text, at)) return false;
    token();
    at += text.length;
    return true;
  }

  _Eval _read(List<Object> parts) => (env) {
    final value = dshUiLookup(env.data, parts);
    final n = value is num
        ? value.toDouble()
        : value is bool && live
        ? (value ? 1.0 : 0.0)
        : value is String
        ? double.tryParse(value)
        : null;
    if (n == null) _fail();
    return _finite(n);
  };

  _Eval expression() {
    if (++depth > dshUiFormulaDepth) _fail();
    final left = additive();
    _Eval result = left;
    for (final op in live ? const ['<=', '>=', '==', '!=', '<', '>'] : const <String>[]) {
      if (!take(op)) continue;
      final right = additive();
      bool Function(double, double) test = switch (op) {
        '<=' => (a, b) => a <= b,
        '>=' => (a, b) => a >= b,
        '==' => (a, b) => a == b,
        '!=' => (a, b) => a != b,
        '<' => (a, b) => a < b,
        _ => (a, b) => a > b,
      };
      result = (env) => test(left(env), right(env)) ? 1 : 0;
      break;
    }
    depth--;
    return result;
  }

  _Eval additive() {
    var value = term();
    while (true) {
      final left = value;
      if (take('+')) {
        final right = term();
        value = (env) => _finite(left(env) + right(env));
      } else if (take('-')) {
        final right = term();
        value = (env) => _finite(left(env) - right(env));
      } else {
        return value;
      }
    }
  }

  _Eval term() {
    var value = unary();
    while (true) {
      final left = value;
      if (take('*')) {
        final right = unary();
        value = (env) => _finite(left(env) * right(env));
      } else if (take('/')) {
        final right = unary();
        value = (env) => _finite(left(env) / right(env));
      } else if (take('%')) {
        final right = unary();
        value = (env) {
          final divisor = right(env);
          if (divisor == 0) _fail();
          return _finite(left(env) % divisor);
        };
      } else {
        return value;
      }
    }
  }

  _Eval unary() {
    if (++depth > dshUiFormulaDepth) _fail();
    final _Eval result;
    if (take('+')) {
      result = unary();
    } else if (take('-')) {
      final inner = unary();
      result = (env) => -inner(env);
    } else {
      result = power();
    }
    depth--;
    return result;
  }

  _Eval power() {
    final base = atom();
    if (!live || !take('^')) return base;
    final exponent = unary();
    return (env) => _finite(math.pow(base(env), exponent(env)).toDouble());
  }

  _Eval atom() {
    if (take('(')) {
      final value = expression();
      if (!take(')')) _fail();
      return value;
    }
    space();
    final numeric = _number.matchAsPrefix(source, at);
    if (numeric != null) {
      token();
      at = numeric.end;
      final n = _finite(double.parse(numeric.group(0)!));
      return (_) => n;
    }
    final path = _path.matchAsPrefix(source, at);
    if (path != null) {
      token();
      at = path.end;
      final parts = parseDshUiBindingPath(path.group(0)!);
      if (parts == null) _fail();
      return _read(parts);
    }
    final name = _name.matchAsPrefix(source, at);
    if (name == null) _fail();
    token();
    at = name.end;
    final word = name.group(0)!;
    if (word == variable) return (env) => env.x;
    final functions = live ? _functions : _baseFunctions;
    if (live && word == 'pi') return (_) => math.pi;
    if (live && word == 'e') return (_) => math.e;
    if (!take('(')) {
      if (!live || functions.containsKey(word) || word == 'if') _fail();
      return _read([word]);
    }
    final args = <_Eval>[expression()];
    while (take(',')) {
      if (args.length == (live ? 8 : 3)) _fail();
      args.add(expression());
    }
    if (!take(')')) _fail();
    if (live && word == 'if') {
      if (args.length != 3) _fail();
      final [test, then, otherwise] = args;
      return (env) => test(env) != 0 ? then(env) : otherwise(env);
    }
    final function = functions[word];
    if (function == null) _fail();
    final (least, most, apply) = function;
    if (args.length < least || args.length > most) _fail();
    return (env) => _finite(apply([for (final arg in args) arg(env)]));
  }
}

const _formatKeys = {'digits', 'prefix', 'suffix'};

Object? resolveDshUiFormulas(Object? value, Object? data, void Function(String) invalid, {bool live = false}) {
  Object? walk(Object? v, String path, int depth) {
    if (depth > 64) return dshUiMissing;
    if (dshUiBindingPath(v) != null) return v;
    if (v is Map) {
      if (v.containsKey('=') && v.keys.every((k) => k == '=' || (live && _formatKeys.contains(k)))) {
        final source = v['='];
        final result = source is String ? evaluateDshUiFormula(source, data, live: live) : null;
        if (result == null) invalid(path);
        if (v.length == 1) return result ?? dshUiMissing;
        return _formatted(result, v);
      }
      return <String, Object?>{
        for (final entry in v.entries)
          '${entry.key}': entry.key == 'type' && entry.value is Map && (entry.value as Map).containsKey('=')
              ? dshUiMissing
              : walk(entry.value, '$path.${entry.key}', depth + 1),
      };
    }
    if (v is List) {
      return [for (final (i, item) in v.indexed) walk(item, '$path[$i]', depth + 1)];
    }
    return v;
  }

  return walk(value, 'view', 0);
}

String _formatted(double? value, Map<Object?, Object?> format) {
  if (value == null) return dshUiMissingText;
  final digits = format['digits'];
  final body = digits is int && digits >= 0 && digits <= dshUiFormulaDigits
      ? formatDshUiFixed(value, digits)
      : formatDshUiValue(value);
  String part(Object? v) => v is String && v.length <= 12 ? v : '';
  return '${part(format['prefix'])}$body${part(format['suffix'])}';
}

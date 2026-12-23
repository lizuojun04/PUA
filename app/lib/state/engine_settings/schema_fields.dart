import 'dart:math' as math;

import 'package:dsh_client/dsh_client.dart' show LocalizedText;

import '../../l10n/l10n.dart';
import '../engine_settings_state.dart';
import '../format_units.dart' show formatTokens;

enum FieldKind {
  toggle,

  sequence,

  jsonValue,

  choice,

  number,

  bitset,

  text,

  secret,

  list,

  objectList,

  dict,

  group,

  readOnly,

  hidden,
}

bool _primitive(SchemaNode node) {
  final n = node.effective;
  return n.type == 'string' || n.type == 'number' || n.enumValues != null;
}

bool _containsSecret(SchemaNode source, [Set<SchemaNode>? ancestors]) {
  final node = source.effective;
  final seen = ancestors ?? <SchemaNode>{};
  if (seen.contains(node) || seen.length >= 32) return true;
  if (source.isSecret || node.isSecret) return true;
  final next = {...seen, node};
  return [
    ...node.dict.values,
    ...node.list,
    if (node.inner != null) node.inner!,
  ].any((child) => _containsSecret(child, next));
}

SchemaNode valueNodeOf(SchemaNode source) => textInputNodeOf(schemaValueOf(source));

FieldKind kindOf(SchemaNode node) {
  final effective = node.effective;
  if (effective.meta.hidden || node.meta.hidden || effective.isCredentialRef) return FieldKind.hidden;
  if (effective.isSecret || node.isSecret) return FieldKind.secret;
  final n = valueNodeOf(node);
  switch (n.type) {
    case 'boolean':
      return FieldKind.toggle;
    case 'number':
      return FieldKind.number;
    case 'bitset':
      return n.bits.isEmpty ? FieldKind.readOnly : FieldKind.bitset;
    case 'string':
      return FieldKind.text;
    case 'const':
      return FieldKind.hidden;
    case 'any':
      return FieldKind.jsonValue;
    case 'tuple':
      return _containsSecret(n) ? FieldKind.readOnly : FieldKind.sequence;
    case 'union':
      final values = n.enumValues;
      if (values != null) return values.length > 1 ? FieldKind.choice : FieldKind.hidden;
      final members = n.members;
      if (members.isNotEmpty && members.every((m) => m.type == 'string' || m.type == 'const')) return FieldKind.text;
      if (members.isNotEmpty && members.every((m) => m.type == 'number' || m.type == 'const')) {
        return members.any((m) => m.type == 'const') ? FieldKind.readOnly : FieldKind.number;
      }
      return FieldKind.readOnly;
    case 'object':
    case 'intersect':
      return n.fields == null ? FieldKind.readOnly : FieldKind.group;
    case 'array':
      final inner = n.inner;
      if (inner == null || _containsSecret(inner)) return FieldKind.readOnly;
      if (inner.effective.type == 'boolean') return FieldKind.sequence;
      if (_primitive(inner)) return FieldKind.list;
      if (inner.fields?.isNotEmpty ?? false) return FieldKind.objectList;
      return FieldKind.readOnly;
    case 'dict':
      final inner = n.inner?.effective;
      if (inner == null || _containsSecret(n.inner!)) return FieldKind.readOnly;
      if (inner.type == 'boolean' || _primitive(inner)) return FieldKind.dict;
      return FieldKind.readOnly;
  }
  return FieldKind.readOnly;
}


enum FieldUnit {
  plain,

  milliseconds,
  seconds,
  bytes,
  tokens,

  ratio,
}

FieldUnit unitFor(String key, SchemaNode node) {
  final meta = node.effective.meta;
  if (meta.role == 'slider' && meta.max == 1 && (meta.min ?? 0) == 0) return FieldUnit.ratio;
  if (key.endsWith('Ms')) return FieldUnit.milliseconds;
  if (key.endsWith('Seconds') || key.endsWith('Sec')) return FieldUnit.seconds;
  if (key.endsWith('Bytes')) return FieldUnit.bytes;
  if (key.endsWith('Tokens')) return FieldUnit.tokens;
  return FieldUnit.plain;
}

String? editUnitLabel(FieldUnit unit) => switch (unit) {
  FieldUnit.milliseconds || FieldUnit.seconds => appL10n.engineFieldSecondsUnit,
  FieldUnit.bytes => appL10n.engineFieldBytesUnit,
  FieldUnit.ratio => '%',
  _ => null,
};

num toEditValue(num stored, FieldUnit unit) => switch (unit) {
  FieldUnit.milliseconds => stored / 1000,
  FieldUnit.ratio => stored * 100,
  _ => stored,
};

num fromEditValue(num typed, FieldUnit unit) => switch (unit) {
  FieldUnit.milliseconds => _roundedMilliseconds(typed),
  FieldUnit.ratio => typed / 100,
  _ => typed,
};

num _roundedMilliseconds(num typed) {
  final scaled = typed * 1000;
  return scaled.isFinite ? scaled.roundToDouble() : scaled;
}

num editStep(SchemaMeta meta, FieldUnit unit) {
  return switch (unit) {
    FieldUnit.milliseconds => 1,
    FieldUnit.ratio => 1,
    FieldUnit.bytes => 1024,
    _ => meta.step != null && meta.step! > 0 ? meta.step! : 1,
  };
}

String _trim(num n, {int digits = 3}) {
  if (n == n.roundToDouble()) return n.round().toString();
  var text = n.toStringAsFixed(digits);
  text = text.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  return text;
}

String formatBytes(num bytes) {
  final b = bytes.round();
  const gib = 1024 * 1024 * 1024;
  const mib = 1024 * 1024;
  if (b >= gib && b % gib == 0) return '${b ~/ gib} GB';
  if (b >= mib && b % mib == 0) return '${b ~/ mib} MB';
  if (b >= 1000000 && b % 1000000 == 0) return '${b ~/ 1000000} MB';
  if (b >= 1024 && b % 1024 == 0) return '${b ~/ 1024} KB';
  if (b >= 1000 && b % 1000 == 0) return '${b ~/ 1000} KB';
  if (b >= mib) return '${_trim(b / mib, digits: 1)} MB';
  if (b >= 1024) return '${_trim(b / 1024, digits: 1)} KB';
  return appL10n.engineFieldByteCount(b);
}

String formatSeconds(num seconds) {
  if (seconds >= 3600 && seconds % 3600 == 0) return appL10n.engineFieldHours(_trim(seconds / 3600));
  if (seconds >= 60 && seconds % 60 == 0) return appL10n.engineFieldMinutes(_trim(seconds / 60));
  return appL10n.engineFieldSeconds(_trim(seconds));
}

String formatTokenCount(num value) => formatTokens(value.round());

String formatNumber(num value, FieldUnit unit) => switch (unit) {
  FieldUnit.milliseconds => value < 1000 ? appL10n.engineFieldMilliseconds(_trim(value)) : formatSeconds(value / 1000),
  FieldUnit.seconds => formatSeconds(value),
  FieldUnit.bytes => formatBytes(value),
  FieldUnit.tokens => formatTokenCount(value),
  FieldUnit.ratio => '${_trim(value * 100, digits: 1)}%',
  FieldUnit.plain => _trim(value),
};


num? meaningfulMax(SchemaMeta meta) => meta.max == null || meta.max! >= 9e15 ? null : meta.max;

num? meaningfulMin(SchemaMeta meta) => meta.min == null || meta.min! <= -9e15 ? null : meta.min;

bool isInteger(SchemaMeta meta) =>
    meta.step != null &&
    meta.step != 0 &&
    meta.step == meta.step!.roundToDouble() &&
    (meta.min ?? 0) == (meta.min ?? 0).roundToDouble();

String? rangeText(SchemaMeta meta, FieldUnit unit) {
  final min = meaningfulMin(meta);
  final max = meaningfulMax(meta);
  String show(num n) => _trim(toEditValue(n, unit));
  if (min != null && min > 0 && min < 1e-300) {
    return max == null ? appL10n.engineFieldGreaterThanZero : appL10n.engineFieldPositiveMax(show(max));
  }
  if (min != null && max != null) return '${show(min)}–${show(max)}';
  if (min != null) return appL10n.engineFieldMin(show(min));
  if (max != null) return appL10n.engineFieldMaxBound(show(max));
  return null;
}

String _numberRangeError(num min, num max, FieldUnit unit) {
  final upper = _trim(toEditValue(max, unit));
  if (min > 0 && min < 1e-300) return appL10n.engineFieldEnterPositiveRange(upper);
  return appL10n.engineFieldEnterBoundedRange(_trim(toEditValue(min, unit)), upper);
}

num _decimalShift(num value, int digits) {
  final text = value.toString();
  if (text.contains('e') || !text.contains('.')) return value * math.pow(10, digits);
  final dot = text.indexOf('.');
  final integer = text.substring(0, dot);
  final fraction = text.substring(dot + 1);
  if (fraction.length <= digits) return num.parse(integer + fraction.padRight(digits, '0'));
  return num.parse('$integer${fraction.substring(0, digits)}.${fraction.substring(digits)}');
}

bool _schemaMultiple(num value, num min, num step) {
  step = step.abs();
  final text = step.toString().replaceFirst(RegExp(r'\.0$'), '');
  if (!RegExp(r'^\d+\.\d+$').hasMatch(text)) return (value - min) % step == 0;
  final digits = text.length - text.indexOf('.') - 1;
  final distance = (_decimalShift(value, digits) - _decimalShift(min, digits)).abs();
  return distance % _decimalShift(step, digits) == 0;
}

String? validateNumber(String text, SchemaMeta meta, FieldUnit unit) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return null;
  final typed = num.tryParse(trimmed);
  if (typed == null || typed.isNaN || typed.isInfinite) return appL10n.engineFieldEnterNumeric;
  final stored = fromEditValue(typed, unit);
  if (!stored.isFinite) return appL10n.engineFieldEnterNumeric;
  final min = meaningfulMin(meta);
  final max = meaningfulMax(meta);
  final integer = isInteger(meta);
  if (integer && unit != FieldUnit.milliseconds && stored != stored.roundToDouble()) {
    return appL10n.engineFieldEnterInteger;
  }
  final range = rangeText(meta, unit);
  if (min != null && (stored < min || (min > 0 && min < 1e-300 && stored <= 0))) {
    return range != null && max != null
        ? _numberRangeError(min, max, unit)
        : appL10n.engineFieldBelowMin(_trim(toEditValue(min, unit)));
  }
  if (max != null && stored > max) {
    return range != null && min != null
        ? _numberRangeError(min, max, unit)
        : appL10n.engineFieldAboveMax(_trim(toEditValue(max, unit)));
  }
  final step = meta.step;
  if (step != null && step != 0) {
    final base = min ?? 0;
    if (!_schemaMultiple(stored, base, step)) return appL10n.engineFieldMultiple(_trim(step));
  }
  return null;
}

RegExp? jsRegExp(String source, String? flags) {
  final f = flags ?? '';
  try {
    return RegExp(
      source,
      caseSensitive: !f.contains('i'),
      multiLine: f.contains('m'),
      dotAll: f.contains('s'),
      unicode: f.contains('u') || f.contains('v'),
    );
  } on FormatException {
    return null;
  }
}

String? validateText(String text, SchemaMeta meta, {String? patternMessage}) {
  if (text.isEmpty) return null;
  final min = meaningfulMin(meta);
  final max = meaningfulMax(meta);
  final length = text.length;
  if (min != null && length < min) {
    return min == min.roundToDouble()
        ? appL10n.engineFieldMinCharacters(min.toInt())
        : appL10n.engineFieldMinCharactersDecimal(_trim(min));
  }
  if (max != null && length > max) {
    return max == max.roundToDouble()
        ? appL10n.engineFieldMaxCharacters(max.toInt())
        : appL10n.engineFieldMaxCharactersDecimal(_trim(max));
  }
  if (meta.pattern case final source?) {
    final re = jsRegExp(source, meta.patternFlags);
    if (re != null && !re.hasMatch(text)) return patternMessage ?? appL10n.engineFieldInvalidFormat;
  }
  return null;
}


enum FieldCountUnit { layers, items, uses, results }

class FieldCopy {
  const FieldCopy({
    this.label,
    this.hint,
    this.choices = const {},
    this.aliases = const {},
    this.unit,
    this.placeholder,
    this.fallback,
    this.patternMessage,
    this.itemLabel,
    this.suffix,
    this.countUnit,
    this.shown = const {},
  });

  final String? label;

  final String? hint;

  final Map<Object?, String> choices;

  final Map<Object?, Object?> aliases;
  final FieldUnit? unit;
  final String? placeholder;

  final Object? fallback;

  final String? patternMessage;

  final String? itemLabel;

  final String? suffix;
  final FieldCountUnit? countUnit;

  final Map<String, String> shown;
}

SchemaNode textInputNodeOf(SchemaNode source) {
  final node = source.effective;
  if (node.type != 'union' || node.list.length != 2) return node;
  final inputs = node.members;
  if (inputs.where((member) => member.type == 'is').length != 1) return node;
  return inputs
          .where(
            (member) => member.type == 'string' && (member.meta.role == 'datetime' || member.meta.role == 'regexp'),
          )
          .firstOrNull ??
      node;
}

String formatFieldNumber(num value, FieldUnit unit, FieldCopy copy) {
  final text = formatNumber(value, unit);
  if (copy.suffix == null || unit != FieldUnit.plain) return text;
  if (value == value.roundToDouble()) {
    final count = value.toInt();
    return switch (copy.countUnit) {
      FieldCountUnit.layers => appL10n.engineLayerCount(count),
      FieldCountUnit.items => appL10n.engineFieldItemCount(count),
      FieldCountUnit.uses => appL10n.engineFieldUseCount(count),
      FieldCountUnit.results => appL10n.engineFieldResultCount(count),
      null => '$text ${copy.suffix}',
    };
  }
  return '$text ${copy.suffix}';
}

Map<String, String> get commonKeyLabels => <String, String>{
  'enabled': appL10n.commonEnable,
  'baseURL': appL10n.engineFieldBaseUrl,
  'baseUrl': appL10n.engineFieldBaseUrl,
  'endpoint': appL10n.engineFieldBaseUrl,
  'url': appL10n.engineFieldAddress,
  'apiKey': 'API Key',
  'token': appL10n.engineFieldToken,
  'model': appL10n.engineModelTitle,
  'provider': appL10n.engineFieldService,
  'maxTokens': appL10n.engineFieldMaxTokens,
  'timeoutMs': appL10n.engineFieldTimeout,
  'timeout': appL10n.engineFieldTimeout,
  'apiVersion': appL10n.engineFieldApiVersion,
  'count': appL10n.engineFieldQuantity,
  'maxUses': appL10n.engineFieldMaxUses,
  'maxRetries': appL10n.engineFieldMaxRetries,
  'concurrency': appL10n.engineFieldConcurrency,
  'targetLanguage': appL10n.engineTranslationTargetLanguage,
  'language': appL10n.engineLanguageTitle,
  'indexes': appL10n.enginePluginIndexSources,
  'interval': appL10n.engineFieldInterval,
  'prompt': appL10n.engineFieldPrompt,
  'systemPrompt': appL10n.engineFieldSystemPrompt,
  'temperature': appL10n.engineFieldTemperature,
  'debug': appL10n.engineFieldDebugMode,
  'verbose': appL10n.engineFieldVerboseLogs,
  'path': appL10n.engineFieldPath,
  'cwd': appL10n.engineFieldCwd,
  'command': appL10n.engineFieldCommand,
  'args': appL10n.engineFieldArguments,
  'env': appL10n.engineFieldEnvironment,
  'headers': appL10n.engineFieldHeaders,
  'proxy': appL10n.engineFieldProxy,
};

Map<Object?, String> get commonValueLabels => <Object?, String>{
  'auto': appL10n.engineFieldAuto,
  'enabled': appL10n.engineFieldEnabled,
  'disabled': appL10n.commonClose,
  'on': appL10n.engineFieldOn,
  'off': appL10n.engineFieldOff,
  'low': appL10n.engineFieldLow,
  'medium': appL10n.engineFieldMedium,
  'high': appL10n.engineFieldHigh,
  'max': appL10n.engineFieldMax,
  'none': appL10n.engineFieldNone,
  'light': appL10n.commonLight,
  'dark': appL10n.commonDark,
  'system': appL10n.commonFollowSystem,
  'compact': appL10n.engineFieldCompact,
  'standard': appL10n.engineFieldStandard,
  'detailed': appL10n.engineFieldDetailed,
};

String humanizeKey(String key) {
  final spaced = key
      .replaceAllMapped(RegExp(r'([a-z0-9])([A-Z])'), (m) => '${m[1]} ${m[2]}')
      .replaceAllMapped(RegExp(r'([A-Z]+)([A-Z][a-z])'), (m) => '${m[1]} ${m[2]}')
      .replaceAll(RegExp(r'[_\-.]+'), ' ')
      .trim();
  if (spaced.isEmpty) return key;
  final words = spaced.split(RegExp(r'\s+'));
  return [
    for (final (i, w) in words.indexed)
      if (w.length > 1 && w == w.toUpperCase())
        w
      else if (i == 0)
        '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}'
      else
        w.toLowerCase(),
  ].join(' ');
}

String plainSchemaText(String text) => text
    .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)\s]*\)'), (m) => m[1]!)
    .replaceAllMapped(RegExp(r'(\*\*|__)(.+?)\1'), (m) => m[2]!)
    .replaceAllMapped(RegExp(r'`([^`\n]+)`'), (m) => m[1]!)
    .replaceFirst(RegExp(r'^\s*(#{1,6}|[-*+]|\d+\.)\s+'), '')
    .trim();

String? _plainText(LocalizedText? text) {
  final resolved = text?.resolve(AppLocale.current.languageCode);
  return resolved == null ? null : plainSchemaText(resolved.trim());
}

String? _plainDescription(SchemaNode node) =>
    _plainText(node.meta.description ?? node.effective.meta.description ?? valueNodeOf(node).meta.description);

const _titleRunes = 18;

final _han = RegExp(r'[\u3400-\u9fff]');

bool _fitsTitle(String text) => text.runes.length <= _titleRunes && !text.contains('\n');

String _firstSentence(String text) {
  // l10n:keep schema sentence boundary pattern
  final first = text.split(RegExp(r'(?<=[。.!?！？])\s*|\n')).first.trim();
  return first.runes.length > 40 ? '${String.fromCharCodes(first.runes.take(39))}…' : first;
}

({String title, String rest})? leadingPhrase(String text) {
  // l10n:keep schema punctuation pattern
  final stop = RegExp(r'[（(：；;。！？\n]|:(?!//)').firstMatch(text);
  if (stop == null) return null;
  final title = text.substring(0, stop.start).trim();
  final length = title.runes.length;
  if (length < 2 || length > _titleRunes || !_han.hasMatch(title)) return null;
  // l10n:keep schema punctuation pattern
  String trimmed(String s) => s.replaceFirst(RegExp(r'^[\s，,。.；;：:、]+'), '').trim();
  var rest = text.substring(stop.end);
  final close = switch (stop[0]) {
    // l10n:keep schema punctuation pattern
    '（' => '）',
    '(' => ')',
    _ => null,
  };
  final end = close == null ? -1 : rest.indexOf(close);
  if (end >= 0) {
    final inside = rest.substring(0, end).trim();
    final after = trimmed(rest.substring(end + 1));
    // l10n:keep schema punctuation joining a Chinese phrase
    rest = after.isEmpty ? inside : (inside.isEmpty ? after : '$inside，$after');
  }
  return (title: title, rest: trimmed(rest));
}

({String? title, String? hint}) _describedText(SchemaNode node) {
  final text = _plainDescription(node);
  if (text == null || text.isEmpty) return (title: null, hint: null);
  // l10n:keep schema punctuation pattern
  if (_fitsTitle(text)) return (title: text.replaceFirst(RegExp(r'[。.]$'), ''), hint: null);
  if (leadingPhrase(text) case (:final title, :final rest)) {
    final more = plainSchemaText(rest);
    return (title: title, hint: more.isEmpty ? null : _firstSentence(more));
  }
  return (title: null, hint: _firstSentence(text));
}

String labelFor(String key, SchemaNode node, FieldCopy copy) {
  if (copy.label case final label?) return label;
  return _describedText(node).title ?? commonKeyLabels[key] ?? humanizeKey(key);
}

String? hintFor(SchemaNode node, FieldCopy copy) {
  if (copy.hint case final hint?) return hint;
  if (copy.label == null) return _describedText(node).hint;
  final text = _plainDescription(node);
  return text == null || text.isEmpty || _fitsTitle(text) ? null : _firstSentence(text);
}

List<(Object?, String)> choicesFor(SchemaNode node, FieldCopy copy) {
  if (copy.choices.isNotEmpty) return [for (final MapEntry(:key, :value) in copy.choices.entries) (key, value)];
  return [for (final v in node.effective.enumValues ?? const []) (v, valueLabel(v, copy, node: node))];
}

String? _optionLabel(SchemaNode? node, Object? value) {
  if (node == null) return null;
  final n = node.effective;
  final options = n.type == 'const' ? [n] : [if (n.type == 'union') ...n.list];
  for (final option in options) {
    final constant = option.effective;
    if (constant.type != 'const' || !jsonEquals(constant.value, value)) continue;
    final text = _plainText(option.meta.description ?? constant.meta.description);
    if (text == null || text.isEmpty) return null;
    if (_fitsTitle(text)) return text;
    return leadingPhrase(text)?.title;
  }
  return null;
}

String valueLabel(Object? value, FieldCopy copy, {SchemaNode? node}) {
  final v = copy.aliases[value] ?? value;
  return copy.choices[v] ??
      _optionLabel(node, v) ??
      commonValueLabels[v] ??
      (v == null || v == '' ? appL10n.commonNotSet : '$v');
}

Object? choiceValue(Object? value, FieldCopy copy) => copy.aliases[value] ?? value;

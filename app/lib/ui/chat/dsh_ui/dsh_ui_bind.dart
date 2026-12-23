import '../../../l10n/l10n.dart';
import 'dsh_ui_model.dart' show formatDshUiValue;

final class DshUiMissing {
  const DshUiMissing._();

  @override
  String toString() => '—';
}

const dshUiMissing = DshUiMissing._();

const dshUiMissingText = '—';

const dshUiBindingSegments = 16;

String? dshUiBindingPath(Object? value) {
  if (value is Map && value.length == 1) {
    final path = value[r'$'];
    if (path is String) return path;
  }
  return null;
}

final _segment = RegExp(r'\.([^.\[\]]+)|\[(\d+)\]');
final _paths = <String, List<Object>?>{};

List<Object>? parseDshUiBindingPath(String path) {
  if (_paths.containsKey(path)) return _paths[path];
  final parsed = _parsePath(path);
  if (_paths.length >= 256) _paths.remove(_paths.keys.first);
  _paths[path] = parsed;
  return parsed;
}

List<Object>? _parsePath(String path) {
  if (!path.startsWith('data')) return null;
  final segments = <Object>[];
  var at = 4;
  while (at < path.length) {
    final m = _segment.matchAsPrefix(path, at);
    if (m == null) return null;
    final key = m.group(1);
    segments.add(key ?? int.parse(m.group(2)!));
    if (segments.length > dshUiBindingSegments) return null;
    at = m.end;
  }
  return segments;
}

Object? dshUiLookup(Object? data, List<Object> segments) {
  Object? current = data;
  for (final segment in segments) {
    switch (current) {
      case final Map<Object?, Object?> map:
        final key = segment is int ? '$segment' : segment;
        if (!map.containsKey(key)) return dshUiMissing;
        current = map[key];
      case final List<Object?> list:
        final index = segment is int ? segment : int.tryParse(segment as String);
        if (index == null || index < 0 || index >= list.length) {
          return dshUiMissing;
        }
        current = list[index];
      default:
        return dshUiMissing;
    }
  }
  return current ?? dshUiMissing;
}

Object? resolveDshUiBinding(Object? value, Object? data) {
  final path = dshUiBindingPath(value);
  if (path == null) return value;
  final segments = parseDshUiBindingPath(path);
  if (segments == null) return dshUiMissing;
  return dshUiLookup(data, segments);
}

Object? resolveDshUiBindings(Object? value, Object? data, {int maxDepth = 64, bool view = false}) {
  Object? walk(Object? v, int depth) {
    if (depth > maxDepth) return dshUiMissing;
    if (dshUiBindingPath(v) != null) return resolveDshUiBinding(v, data);
    if (v is Map) {
      return <String, Object?>{
        for (final e in v.entries)
          '${e.key}': view && e.key == 'type' && dshUiBindingPath(e.value) != null
              ? dshUiMissing
              : walk(e.value, depth + 1),
      };
    }
    if (v is List) return [for (final item in v) walk(item, depth + 1)];
    return v;
  }

  return walk(value, 0);
}


Object? resolvePluginBinding(Object? value, Object? data) {
  final resolved = resolveDshUiBinding(value, data);
  return resolved is DshUiMissing ? null : resolved;
}

Object? resolvePluginBindings(Object? value, Object? data) {
  Object? clean(Object? v) {
    if (v is DshUiMissing) return null;
    if (v is Map) {
      return <String, Object?>{for (final e in v.entries) '${e.key}': clean(e.value)};
    }
    if (v is List) return [for (final item in v) clean(item)];
    return v;
  }

  return clean(resolveDshUiBindings(value, data));
}

String pluginBindingText(Object? value, Object? data, {int max = 200}) {
  final resolved = resolveDshUiBinding(value, data);
  final text = dshUiDisplayText(resolved) ?? dshUiMissingText;
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (flat.length <= max) return flat;
  return '${flat.substring(0, max)}…';
}

String? dshUiDisplayText(Object? value) => switch (value) {
  final String s => s,
  final num n when n.isFinite => formatDshUiValue(n.toDouble()),
  final bool b => b ? appL10n.viewUiYes : appL10n.viewUiNo,
  DshUiMissing() => dshUiMissingText,
  _ => null,
};


final class DshUiJsonSize {
  const DshUiJsonSize(this.bytes, {this.overBytes = false, this.tooDeep = false});

  final int bytes;
  final bool overBytes;
  final bool tooDeep;

  bool get ok => !overBytes && !tooDeep;
}

DshUiJsonSize measureDshUiJson(Object? value, {required int maxBytes, int maxDepth = 64}) {
  var bytes = 0;
  var tooDeep = false;

  bool add(int n) {
    bytes += n;
    return bytes <= maxBytes;
  }

  bool walk(Object? v, int depth) {
    if (depth > maxDepth) {
      tooDeep = true;
      return false;
    }
    switch (v) {
      case null:
        return add(4);
      case final bool b:
        return add(b ? 4 : 5);
      case final num n:
        return add(n.isFinite ? '$n'.length : 4);
      case final String s:
        return add(_stringBytes(s, maxBytes - bytes));
      case final Map<Object?, Object?> map:
        if (!add(2 + (map.isEmpty ? 0 : map.length - 1))) return false;
        for (final e in map.entries) {
          final key = _stringBytes('${e.key}', maxBytes - bytes) + 1;
          if (!add(key)) return false;
          if (!walk(e.value, depth + 1)) return false;
        }
        return true;
      case final List<Object?> list:
        if (!add(2 + (list.isEmpty ? 0 : list.length - 1))) return false;
        for (final item in list) {
          if (!walk(item, depth + 1)) return false;
        }
        return true;
      default:
        return add(4);
    }
  }

  final ok = walk(value, 1);
  return DshUiJsonSize(bytes, overBytes: !ok && !tooDeep, tooDeep: tooDeep);
}

int _stringBytes(String s, int room) {
  if (s.length > room) return s.length + 2;
  var n = 2;
  for (final c in s.codeUnits) {
    if (c == 0x22 || c == 0x5C) {
      n += 2;
    } else if (c < 0x20) {
      n += 6;
    } else if (c < 0x80) {
      n += 1;
    } else if (c < 0x800) {
      n += 2;
    } else if (c >= 0xD800 && c <= 0xDFFF) {
      n += 2;
    } else {
      n += 3;
    }
  }
  return n;
}

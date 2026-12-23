import 'package:dsh_client/dsh_client.dart';

import '../../../l10n/l10n.dart';

enum MentionKind { file, folder, session }

class MentionToken {
  const MentionToken({required this.start, required this.end, required this.kind, required this.label});

  static MentionToken? fromRaw(String raw, int start) {
    final session = sessionMentionPattern.matchAsPrefix(raw);
    if (session != null && session.end == raw.length) {
      return MentionToken(
        start: start,
        end: start + raw.length,
        kind: MentionKind.session,
        label: unescapeMentionLabel(session[1]!),
      );
    }
    if (raw.length < 2 || !raw.startsWith('@')) return null;
    final quoted = raw.startsWith('@"');
    var path = raw.substring(quoted ? 2 : 1);
    if (quoted && path.endsWith('"')) path = path.substring(0, path.length - 1);
    if (path.isEmpty) return null;
    final folder = path.endsWith('/');
    final segments = path.split(RegExp(r'[\\/]')).where((s) => s.isNotEmpty);
    final name = segments.isEmpty ? path : segments.last;
    return MentionToken(
      start: start,
      end: start + raw.length,
      kind: folder ? MentionKind.folder : MentionKind.file,
      label: folder ? '$name/' : name,
    );
  }

  final int start;
  final int end;
  final MentionKind kind;

  final String label;

  int get length => end - start;

  MentionToken shifted(int delta) =>
      delta == 0 ? this : MentionToken(start: start + delta, end: end + delta, kind: kind, label: label);

  @override
  bool operator ==(Object other) =>
      other is MentionToken && other.start == start && other.end == end && other.kind == kind && other.label == label;

  @override
  int get hashCode => Object.hash(start, end, kind, label);

  @override
  String toString() => 'MentionToken($kind "$label" $start..$end)';
}

abstract final class MentionLabels {
  static final Set<String> _labels = {};

  static Iterable<String> get all => _labels;

  static void add(String label) {
    final trimmed = label.trim();
    if (trimmed.isNotEmpty) _labels.add(trimmed);
  }

  static void addAll(Iterable<String> labels) => labels.forEach(add);
}

final RegExp _pathToken = RegExp(r'(?<!\S)(@"[^"\n]+"|@"[^"\n]*/(?=\s|$)|@[^\s"]+)');
// l10n:keep Mention grammar matches Chinese and ASCII punctuation.
final RegExp _trailingPunctuation = RegExp(r'[.,;:!?，。；：！？、）)]+$');

List<MentionToken> parseMessageMentions(String text, {Iterable<String> labels = const []}) {
  if (!text.contains('@')) return const [];
  final tokens = <MentionToken>[];
  for (final m in sessionMentionPattern.allMatches(text)) {
    tokens.add(MentionToken(start: m.start, end: m.end, kind: MentionKind.session, label: unescapeMentionLabel(m[1]!)));
  }
  bool free(int start, int end) => !tokens.any((t) => t.start < end && start < t.end);

  final known = labels.where((l) => l.isNotEmpty).toList()..sort((a, b) => b.length.compareTo(a.length));
  if (known.isNotEmpty) {
    for (var at = text.indexOf('@'); at >= 0; at = text.indexOf('@', at + 1)) {
      if (at > 0 && !_isSpace(text.codeUnitAt(at - 1))) continue;
      for (final label in known) {
        if (!text.startsWith(label, at + 1)) continue;
        final end = at + 1 + label.length;
        if (end < text.length && !_isBoundary(text.codeUnitAt(end))) continue;
        if (free(at, end)) {
          tokens.add(MentionToken(start: at, end: end, kind: MentionKind.session, label: label));
        }
        break;
      }
    }
  }

  for (final m in _pathToken.allMatches(text)) {
    var raw = m[0]!;
    if (!raw.startsWith('@"')) {
      raw = raw.replaceFirst(_trailingPunctuation, '');
      if (!_looksLikePath(raw.substring(1))) continue;
    }
    if (raw.length < 2 || !free(m.start, m.start + raw.length)) continue;
    final token = MentionToken.fromRaw(raw, m.start);
    if (token != null) tokens.add(token);
  }
  tokens.sort((a, b) => a.start.compareTo(b.start));
  return tokens;
}

List<MentionToken> parseDraftMentions(String text, [int from = 0, int? to]) {
  final end = to ?? text.length;
  return [
    for (final t in parseMessageMentions(text))
      if (t.start >= from && t.end <= end) t,
  ];
}

bool _looksLikePath(String path) {
  if (path.isEmpty) return false;
  if (path.contains('/') || path.startsWith('~')) return true;
  return RegExp(r'^[^.]+\.[A-Za-z0-9]').hasMatch(path) || RegExp(r'^\.[A-Za-z0-9]').hasMatch(path);
}

bool _isSpace(int unit) => unit == 0x20 || unit == 0x0A || unit == 0x09 || unit == 0x0D || unit == 0x3000;

bool _isBoundary(int unit) =>
    // l10n:keep Mention grammar recognizes Chinese and ASCII boundaries.
    _isSpace(unit) || '，。；：！？、,.;:!?)）'.codeUnits.contains(unit);

class MentionQuery {
  const MentionQuery({required this.start, required this.end, required this.query, required this.quoted});

  final int start;

  final int end;

  final String query;
  final bool quoted;

  bool get pathOnly => quoted || query.contains('/');

  @override
  bool operator ==(Object other) =>
      other is MentionQuery &&
      other.start == start &&
      other.end == end &&
      other.query == query &&
      other.quoted == quoted;

  @override
  int get hashCode => Object.hash(start, end, query, quoted);
}

final RegExp _quotedQuery = RegExp(r'(?:^|\s)(@"([^"]*))$');
final RegExp _plainQuery = RegExp(r'(?:^|\s)(@([^\s]*))$');

MentionQuery? activeMentionQuery(String text, int caret, {List<MentionToken> tokens = const []}) {
  if (caret < 1 || caret > text.length) return null;
  final lineStart = text.lastIndexOf('\n', caret - 1) + 1;
  final before = text.substring(lineStart, caret);
  if (!before.contains('@')) return null;
  final match = _quotedQuery.firstMatch(before) ?? _plainQuery.firstMatch(before);
  if (match == null) return null;
  final quoted = match[1]!.startsWith('@"');
  final start = lineStart + match.start + match[0]!.indexOf('@');
  if (tokens.any((t) => t.start <= start && start < t.end)) return null;
  return MentionQuery(start: start, end: caret, query: match[2]!, quoted: quoted);
}

double? fuzzyScore(String text, String query) {
  if (query.isEmpty) return 0;
  final t = text.toLowerCase();
  final q = query.toLowerCase();
  final at = t.indexOf(q);
  if (at == 0) return 1000 - t.length.toDouble();
  if (at > 0) {
    final previous = t.codeUnitAt(at - 1);
    final wordStart = _isSpace(previous) || '/_-.'.codeUnits.contains(previous);
    return (wordStart ? 800 : 600) - at - t.length / 100;
  }
  var ti = 0;
  var gaps = 0;
  for (final unit in q.codeUnits) {
    final next = t.indexOf(String.fromCharCode(unit), ti);
    if (next < 0) return null;
    gaps += next - ti;
    ti = next + 1;
  }
  return 300 - gaps - t.length / 100;
}

String mentionAge(DateTime time, DateTime now) {
  final d = now.difference(time);
  if (d.inMinutes < 1) return appL10n.chatJustNow;
  if (d.inHours < 1) return appL10n.chatMentionAgeMinutes(d.inMinutes);
  if (d.inDays < 1) return appL10n.chatMentionAgeHours(d.inHours);
  if (d.inDays < 30) return appL10n.chatMentionAgeDays(d.inDays);
  if (d.inDays < 365) return appL10n.chatMentionAgeMonths(d.inDays ~/ 30);
  return appL10n.chatMentionAgeYears(d.inDays ~/ 365);
}

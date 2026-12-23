// SPDX-FileCopyrightText: 2026 DeepSeek
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';
import 'dart:io' show FileSystemEntityType;
import 'dart:math' as math;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/services.dart' show TextEditingValue;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../share_code/guest_fs.dart';
import 'connection_state.dart';
import 'hosts_state.dart';
import 'sessions_state.dart';

typedef ContentHit = ({String sessionId, String snippet});

typedef _ContentPage = ({List<ContentHit> items, bool hasMore});
const _contentPageLimit = 20;

typedef MatchRange = ({int start, int end});


String foldForSearch(String text) {
  final units = text.codeUnits;
  final out = List<int>.filled(units.length, 0);
  for (var i = 0; i < units.length; i++) {
    var c = units[i];
    if (c >= 0xD800 && c <= 0xDBFF && i + 1 < units.length) {
      final next = units[i + 1];
      if (next >= 0xDC00 && next <= 0xDFFF) {
        final lower = text.substring(i, i + 2).toLowerCase();
        out[i] = lower.length == 2 ? lower.codeUnitAt(0) : c;
        out[++i] = lower.length == 2 ? lower.codeUnitAt(1) : next;
        continue;
      }
    }
    if (c >= 0xFF01 && c <= 0xFF5E) {
      c -= 0xFEE0;
    } else if (c == 0x3000) {
      c = 0x20;
    }
    if (c >= 0x41 && c <= 0x5A) {
      c += 0x20;
    } else if (c >= 0x80 && (c < 0xD800 || c > 0xDFFF)) {
      final lower = String.fromCharCode(c).toLowerCase();
      if (lower.length == 1) c = lower.codeUnitAt(0);
    }
    out[i] = c;
  }
  return String.fromCharCodes(out);
}

List<String> searchTerms(String query) {
  final terms = <String>[];
  for (final term in foldForSearch(query).split(RegExp(r'\s+'))) {
    if (term.isNotEmpty && !terms.contains(term)) terms.add(term);
  }
  return terms;
}

List<MatchRange> matchRanges(String text, List<String> terms) {
  if (text.isEmpty || terms.isEmpty) return const [];
  final folded = foldForSearch(text);
  final found = <MatchRange>[];
  for (final term in terms) {
    var from = 0;
    while (true) {
      final at = folded.indexOf(term, from);
      if (at < 0) break;
      found.add((start: at, end: at + term.length));
      from = at + term.length;
    }
  }
  if (found.isEmpty) return const [];
  found.sort((a, b) => a.start != b.start ? a.start.compareTo(b.start) : b.end.compareTo(a.end));
  final merged = <MatchRange>[found.first];
  for (final r in found.skip(1)) {
    final last = merged.last;
    if (r.start <= last.end) {
      if (r.end > last.end) merged[merged.length - 1] = (start: last.start, end: r.end);
    } else {
      merged.add(r);
    }
  }
  return merged;
}

({String text, List<MatchRange> ranges}) excerptAround(String text, List<MatchRange> ranges, {int lead = 14}) {
  if (ranges.isEmpty || ranges.first.start <= lead + 1) return (text: text, ranges: ranges);
  var cut = ranges.first.start - lead;
  final unit = text.codeUnitAt(cut);
  if (unit >= 0xDC00 && unit <= 0xDFFF) cut--;
  final space = text.indexOf(' ', cut);
  if (space >= 0 && space - cut <= 8 && space < ranges.first.start - 1) cut = space + 1;
  final shift = cut - 1;
  return (
    text: '…${text.substring(cut)}',
    ranges: [for (final r in ranges) (start: r.start - shift, end: r.end - shift)],
  );
}

String? folderLabel(String? cwd) {
  if (cwd == null) return null;
  final trimmed = cwd.replaceAll(RegExp(r'[/\\]+$'), '');
  if (trimmed.isEmpty) return cwd.isEmpty ? null : '/';
  final cut = trimmed.lastIndexOf(RegExp(r'[/\\]'));
  return trimmed.substring(cut + 1);
}

bool sameSearchQuery(String a, String b) {
  String key(String query) => query.toLowerCase().split(RegExp(r'\s+')).where((term) => term.isNotEmpty).join(' ');
  return key(a) == key(b);
}


class SessionSearchResult {
  const SessionSearchResult({required this.session, required this.archived, required this.byTitle, this.snippet});

  final SessionSummary session;
  final bool archived;

  final bool byTitle;

  final String? snippet;
}

class SessionSearchResults {
  const SessionSearchResults({
    this.terms = const [],
    this.active = const [],
    this.archived = const [],
    this.showFolders = false,
  });

  static const empty = SessionSearchResults();

  final List<String> terms;

  final List<SessionSearchResult> active;

  final List<SessionSearchResult> archived;

  final bool showFolders;

  bool get isEmpty => active.isEmpty && archived.isEmpty;
  int get length => active.length + archived.length;
}

String _foldTitle(String? title, String? cwd) => foldForSearch('${title?.trim() ?? ''}\n${folderLabel(cwd) ?? ''}');

SessionSearchResults deriveSessionSearchResults({
  required String query,
  required List<SessionSummary> sessions,
  List<SessionSummary> archived = const [],
  String contentQuery = '',
  List<ContentHit> hits = const [],
  String Function(String?, String?) foldTitle = _foldTitle,
}) {
  final terms = searchTerms(query);
  if (terms.isEmpty) return SessionSearchResults.empty;
  final all = sessions.followedBy(archived);
  final firstCwd = all.firstOrNull?.cwd;
  final firstLabel = folderLabel(firstCwd);
  final showFolders = all.any((s) => s.cwd != firstCwd && folderLabel(s.cwd) != firstLabel);
  final snippets = <String, String>{};
  if (hits.isNotEmpty && sameSearchQuery(contentQuery, query)) {
    for (final hit in hits) {
      snippets.putIfAbsent(hit.sessionId, () => hit.snippet);
    }
  }

  List<SessionSearchResult> section(List<SessionSummary> members, bool isArchived) {
    final local = <SessionSummary>[];
    for (final s in members) {
      final haystack = foldTitle(s.title, showFolders ? s.cwd : null);
      if (terms.every(haystack.contains)) local.add(s);
    }
    local.sort((a, b) {
      final byTime = b.updatedAt.compareTo(a.updatedAt);
      return byTime != 0 ? byTime : a.sessionId.compareTo(b.sessionId);
    });
    final results = [
      for (final s in local)
        SessionSearchResult(session: s, archived: isArchived, byTitle: true, snippet: snippets[s.sessionId]),
    ];
    if (snippets.isEmpty) return results;
    final byId = {for (final s in members) s.sessionId: s};
    final included = {for (final s in local) s.sessionId};
    for (final MapEntry(key: id, value: snippet) in snippets.entries) {
      final s = byId[id];
      if (s == null || included.contains(id)) continue;
      results.add(SessionSearchResult(session: s, archived: isArchived, byTitle: false, snippet: snippet));
    }
    return results;
  }

  return SessionSearchResults(
    terms: terms,
    active: section(sessions, false),
    archived: section(archived, true),
    showFolders: showFolders,
  );
}


abstract interface class SessionContentSearch {
  Future<({List<ContentHit> items, bool hasMore})> search(String query);

  bool get knownUnsupported;
  void markUnsupported();
}


class SessionSearchCorpusEntry {
  const SessionSearchCorpusEntry({this.userMessages = const [], this.assistantPreviews = const []});

  static const empty = SessionSearchCorpusEntry();

  final List<String> userMessages;
  final List<String> assistantPreviews;

  bool get isEmpty => userMessages.isEmpty && assistantPreviews.isEmpty;

  SessionSearchCorpusEntry merge(SessionSearchCorpusEntry other) {
    if (other.isEmpty) return this;
    if (isEmpty) return other;
    return SessionSearchCorpusEntry(
      userMessages: _dedupStrings([...userMessages, ...other.userMessages]),
      assistantPreviews: _dedupStrings([...assistantPreviews, ...other.assistantPreviews]),
    );
  }
}

List<String> _dedupStrings(Iterable<String> items) {
  final out = <String>[];
  final seen = <String>{};
  for (final item in items) {
    final trimmed = item.trim();
    if (trimmed.isNotEmpty && seen.add(trimmed)) out.add(trimmed);
  }
  return out;
}

SessionSearchCorpusEntry extractProjectionSearchCorpus(SessionProjections projections) {
  return _extractCorpusFromValues(turnOutline: projections.values['turnOutline'], inbox: projections.values['inbox']);
}

SessionSearchCorpusEntry extractCheckpointJsonSearchCorpus(String rawJson) {
  final rows = _scanCheckpointRows(rawJson);
  if (rows.isEmpty) return SessionSearchCorpusEntry.empty;
  final titleInput = rows['titleInput'];
  final firstPrompt = switch (titleInput) {
    {'val': {'first': {'text': final String text}}} => text,
    {'first': {'text': final String text}} => text,
    _ => null,
  };
  final turnOutlineRow = rows['turnOutline'];
  final turnOutline = switch (turnOutlineRow) {
    {'val': {'turns': final Object? turns}} => turns,
    {'turns': final Object? turns} => turns,
    _ => turnOutlineRow,
  };
  final inboxRow = rows['inbox'];
  final inbox = switch (inboxRow) {
    {'val': final Object? val} => val,
    _ => inboxRow,
  };
  return _extractCorpusFromValues(firstPrompt: firstPrompt, turnOutline: turnOutline, inbox: inbox);
}

SessionSearchCorpusEntry _extractCorpusFromValues({String? firstPrompt, Object? turnOutline, Object? inbox}) {
  final userMessages = <String>[];
  final assistantPreviews = <String>[];

  if (inbox is Map) {
    for (final slot in const ['next-step', 'next-turn']) {
      final list = inbox[slot];
      if (list is! List) continue;
      for (final item in list.reversed) {
        if (item is! Map) continue;
        final source = item['source'];
        final kind = source is Map ? source['kind'] : null;
        if (kind != 'user' && kind != 'user-rpc') continue;
        final content = item['content'];
        final text = _textFromBlocks(content);
        if (text.isNotEmpty) userMessages.add(text);
      }
    }
  }

  final cleanFirst = firstPrompt?.trim() ?? '';
  if (turnOutline is List && turnOutline.isNotEmpty) {
    for (var i = turnOutline.length - 1; i >= 0; i--) {
      final entry = turnOutline[i];
      if (entry is! Map) continue;
      final prompt = (entry['prompt'] is String ? entry['prompt'] as String : '').trim();
      final response = (entry['response'] is String ? entry['response'] as String : '').trim();
      if (i == 0 && cleanFirst.isNotEmpty) {
        final prefix = prompt.endsWith('…') ? prompt.substring(0, prompt.length - 1).trimRight() : prompt;
        if (prefix.isEmpty || cleanFirst.startsWith(prefix)) {
          userMessages.add(cleanFirst);
        } else {
          userMessages.add(prompt);
          userMessages.add(cleanFirst);
        }
      } else if (prompt.isNotEmpty) {
        userMessages.add(prompt);
      }
      if (response.isNotEmpty) assistantPreviews.add(response);
    }
  } else if (cleanFirst.isNotEmpty) {
    userMessages.add(cleanFirst);
  }

  if (userMessages.isEmpty && assistantPreviews.isEmpty) return SessionSearchCorpusEntry.empty;
  return SessionSearchCorpusEntry(
    userMessages: _dedupStrings(userMessages),
    assistantPreviews: _dedupStrings(assistantPreviews),
  );
}

String _textFromBlocks(Object? content) {
  if (content is! List) return '';
  final parts = <String>[];
  for (final block in content) {
    if (block is Map && block['type'] == 'text' && block['text'] is String) {
      final text = (block['text'] as String).trim();
      if (text.isNotEmpty) parts.add(text);
    }
  }
  return parts.join('\n');
}

Map<String, Object?> _scanCheckpointRows(String raw) {
  const wanted = {'titleInput', 'turnOutline', 'inbox'};
  final found = <String, Object?>{};
  final units = raw.codeUnits;
  final len = units.length;
  var depth = 0;
  var inStr = false;
  var esc = false;
  var strStart = -1;

  for (var i = 0; i < len; i++) {
    final c = units[i];
    if (inStr) {
      if (esc) {
        esc = false;
      } else if (c == 0x5C  ) {
        esc = true;
      } else if (c == 0x22  ) {
        inStr = false;
        if (depth == 3 && strStart >= 0) {
          var j = i + 1;
          while (j < len && units[j] <= 0x20) {
            j++;
          }
          if (j < len && units[j] == 0x3A  ) {
            final key = raw.substring(strStart, i);
            if (wanted.contains(key)) {
              var k = j + 1;
              while (k < len && units[k] <= 0x20) {
                k++;
              }
              if (k < len && units[k] == 0x7B  ) {
                final objStart = k;
                var objDepth = 1;
                var objInStr = false;
                var objEsc = false;
                k++;
                for (; k < len && objDepth > 0; k++) {
                  final cc = units[k];
                  if (objInStr) {
                    if (objEsc) {
                      objEsc = false;
                    } else if (cc == 0x5C) {
                      objEsc = true;
                    } else if (cc == 0x22) {
                      objInStr = false;
                    }
                  } else if (cc == 0x22) {
                    objInStr = true;
                  } else if (cc == 0x7B) {
                    objDepth++;
                  } else if (cc == 0x7D  ) {
                    objDepth--;
                  }
                }
                if (objDepth == 0) {
                  try {
                    found[key] = jsonDecode(raw.substring(objStart, k));
                  } catch (_) {}
                  i = k - 1;
                  if (found.length == wanted.length) break;
                  continue;
                }
              }
            }
          }
        }
      }
      continue;
    }
    if (c == 0x22  ) {
      inStr = true;
      strStart = i + 1;
    } else if (c == 0x7B  || c == 0x5B  ) {
      depth++;
    } else if (c == 0x7D  || c == 0x5D  ) {
      depth--;
    }
  }
  return found;
}

String buildSearchSnippet(String text, List<String> terms, {int maxChars = 240}) {
  final normalized = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (normalized.length <= maxChars) return normalized;
  final ranges = matchRanges(normalized, terms);
  final matchedIndex = ranges.isEmpty ? 0 : ranges.first.start.clamp(0, normalized.length - 1);
  var start = math.max(0, matchedIndex - maxChars ~/ 3);
  if (start > 0 && _isLowSurrogate(normalized.codeUnitAt(start))) start--;
  var prefix = start > 0 ? '…' : '';
  var suffix = '…';
  var contentLength = maxChars - prefix.length - suffix.length;
  if (matchedIndex >= start + contentLength) {
    start = math.max(0, matchedIndex - contentLength + 1);
    if (start > 0 && _isLowSurrogate(normalized.codeUnitAt(start))) start--;
    prefix = start > 0 ? '…' : '';
    contentLength = maxChars - prefix.length - suffix.length;
  }
  var end = math.min(normalized.length, start + contentLength);
  if (end == normalized.length) {
    suffix = '';
    contentLength = maxChars - prefix.length;
    start = math.max(0, end - contentLength);
    if (start > 0 && _isLowSurrogate(normalized.codeUnitAt(start))) start++;
  }
  if (end < normalized.length && _isHighSurrogate(normalized.codeUnitAt(end - 1))) {
    end--;
  }
  return '$prefix${normalized.substring(start, end)}$suffix';
}

bool _isHighSurrogate(int unit) => unit >= 0xD800 && unit <= 0xDBFF;
bool _isLowSurrogate(int unit) => unit >= 0xDC00 && unit <= 0xDFFF;

({List<ContentHit> items, bool hasMore}) searchSessionCorpus(
  String query,
  Iterable<SessionSummary> sessions,
  Map<String, SessionSearchCorpusEntry> corpus, {
  int limit = _contentPageLimit,
}) {
  final rawTerms = [
    for (final term in foldForSearch(query).split(RegExp(r'\s+')))
      if (term.isNotEmpty) term,
  ];
  if (rawTerms.isEmpty) return (items: const <ContentHit>[], hasMore: false);
  final requiredCounts = <String, int>{};
  for (final term in rawTerms) {
    requiredCounts[term] = (requiredCounts[term] ?? 0) + 1;
  }
  final distinctTerms = requiredCounts.keys.toList(growable: false);

  int countOccurrences(String folded, String term) {
    var count = 0;
    var from = 0;
    while (true) {
      final at = folded.indexOf(term, from);
      if (at < 0) break;
      count++;
      from = at + term.length;
    }
    return count;
  }

  ({String text, int occurrences})? bestSingleMatch(List<String> messages) {
    String? bestText;
    var bestOccurrences = -1;
    var bestLength = 0x7fffffff;
    for (final msg in messages) {
      final folded = foldForSearch(msg);
      var total = 0;
      var allMatched = true;
      for (final MapEntry(key: term, value: needed) in requiredCounts.entries) {
        final count = countOccurrences(folded, term);
        if (count < needed) {
          allMatched = false;
          break;
        }
        total += count;
      }
      if (!allMatched) continue;
      if (total > bestOccurrences || (total == bestOccurrences && msg.length < bestLength)) {
        bestText = msg;
        bestOccurrences = total;
        bestLength = msg.length;
      }
    }
    return bestText == null ? null : (text: bestText, occurrences: bestOccurrences);
  }

  ({String text, int occurrences})? bestCombinedMatch(List<String> messages) {
    if (messages.length < 2) return null;
    final remaining = Map<String, int>.of(requiredCounts);
    String? bestText;
    var bestTerms = -1;
    var bestOccurrences = -1;
    var bestLength = 0x7fffffff;
    for (final msg in messages) {
      final folded = foldForSearch(msg);
      var matchedTerms = 0;
      var msgOccurrences = 0;
      for (final term in distinctTerms) {
        final count = countOccurrences(folded, term);
        if (count > 0) {
          matchedTerms++;
          msgOccurrences += count;
          final left = remaining[term] ?? 0;
          if (left > 0) remaining[term] = math.max(0, left - count);
        }
      }
      if (matchedTerms == 0) continue;
      if (matchedTerms > bestTerms ||
          (matchedTerms == bestTerms && msgOccurrences > bestOccurrences) ||
          (matchedTerms == bestTerms && msgOccurrences == bestOccurrences && msg.length < bestLength)) {
        bestText = msg;
        bestTerms = matchedTerms;
        bestOccurrences = msgOccurrences;
        bestLength = msg.length;
      }
    }
    if (bestText == null || remaining.values.any((left) => left > 0)) return null;
    return (text: bestText, occurrences: bestOccurrences);
  }

  final hits = <({SessionSummary session, int tier, int occurrences, int length, String text})>[];
  for (final session in sessions) {
    if (session.blank || session.isSubagent) continue;
    final entry = corpus[session.sessionId];
    if (entry == null || entry.isEmpty) continue;

    final singleUser = bestSingleMatch(entry.userMessages);
    if (singleUser != null) {
      hits.add((
        session: session,
        tier: 0,
        occurrences: singleUser.occurrences,
        length: singleUser.text.length,
        text: singleUser.text,
      ));
      continue;
    }

    final multiUser = rawTerms.length > 1 ? bestCombinedMatch(entry.userMessages) : null;
    if (multiUser != null) {
      hits.add((
        session: session,
        tier: 1,
        occurrences: multiUser.occurrences,
        length: multiUser.text.length,
        text: multiUser.text,
      ));
      continue;
    }

    final singleAssistant = bestSingleMatch(entry.assistantPreviews);
    if (singleAssistant != null) {
      hits.add((
        session: session,
        tier: 2,
        occurrences: singleAssistant.occurrences,
        length: singleAssistant.text.length,
        text: singleAssistant.text,
      ));
      continue;
    }

    if (rawTerms.length == 1) continue;
    final combinedAll = bestCombinedMatch([...entry.userMessages, ...entry.assistantPreviews]);
    if (combinedAll != null) {
      hits.add((
        session: session,
        tier: 2,
        occurrences: combinedAll.occurrences,
        length: combinedAll.text.length,
        text: combinedAll.text,
      ));
    }
  }

  hits.sort((a, b) {
    final byTier = a.tier.compareTo(b.tier);
    if (byTier != 0) return byTier;
    final byCount = b.occurrences.compareTo(a.occurrences);
    if (byCount != 0) return byCount;
    final byLen = a.length.compareTo(b.length);
    if (byLen != 0) return byLen;
    final byTime = b.session.updatedAt.compareTo(a.session.updatedAt);
    if (byTime != 0) return byTime;
    return a.session.sessionId.compareTo(b.session.sessionId);
  });

  final hasMore = hits.length > limit;
  return (
    items: [
      for (final hit in hits.take(limit))
        (sessionId: hit.session.sessionId, snippet: buildSearchSnippet(hit.text, distinctTerms)),
    ],
    hasMore: hasMore,
  );
}

typedef FallbackContentSearch = Future<({List<ContentHit> items, bool hasMore})?> Function(String query);

class HostContentSearch implements SessionContentSearch {
  HostContentSearch(this.client, {this.fallbackSearch});

  final DshClient client;
  final FallbackContentSearch? fallbackSearch;

  static final _han = RegExp(r'\p{Script=Han}', unicode: true);
  static final _unsupported = Expando<bool>('sessionContentSearchUnsupported');
  static final _rpcUnsupported = Expando<bool>('sessionSearchRpcUnsupported');

  @override
  bool get knownUnsupported =>
      _unsupported[client] ?? (!client.supportsEndpoint('session/search') && fallbackSearch == null);

  @override
  void markUnsupported() => _unsupported[client] = true;

  @override
  Future<({List<ContentHit> items, bool hasMore})> search(String query) => _search(query);

  Future<_ContentPage> _search(String query, {bool Function(_ContentPage)? acceptHostPage}) async {
    final rpcDisabled = _rpcUnsupported[client] == true || !client.supportsEndpoint('session/search');
    if (!rpcDisabled) {
      final _ContentPage page;
      try {
        page = await client.searchSessionsPage(query);
      } catch (error) {
        if (!isContentSearchUnsupported(error)) rethrow;
        _rpcUnsupported[client] = true;
        final fallback = await fallbackSearch?.call(query);
        if (fallback != null) return fallback;
        rethrow;
      }
      final supplement = fallbackSearch;
      if (supplement == null || page.hasMore || page.items.length >= _contentPageLimit || !_han.hasMatch(query)) {
        return page;
      }
      if (acceptHostPage?.call(page) == false) return page;
      final _ContentPage? extra;
      try {
        extra = await supplement(query);
      } catch (_) {
        return page;
      }
      if (extra == null) return page;
      final seen = {for (final hit in page.items) hit.sessionId};
      final items = [
        ...page.items,
        for (final hit in extra.items)
          if (seen.add(hit.sessionId)) hit,
      ];
      return (
        items: items.take(_contentPageLimit).toList(),
        hasMore: extra.hasMore || items.length > _contentPageLimit,
      );
    }
    final fallback = await fallbackSearch?.call(query);
    if (fallback != null) return fallback;
    throw const DshRemoteException('gateway/internal', 'session search is disabled');
  }
}

class _CachedCheckpointFile {
  const _CachedCheckpointFile(this.modified, this.length, this.entry);
  final DateTime modified;
  final int length;
  final SessionSearchCorpusEntry entry;
}

class _CachedRemoteProjection {
  const _CachedRemoteProjection(this.updatedAt, this.entry);
  final DateTime updatedAt;
  final SessionSearchCorpusEntry entry;
}

final _localCheckpointCache = <String, _CachedCheckpointFile>{};
final _remoteProjectionCache = Expando<Map<String, _CachedRemoteProjection>>('remoteProjectionSearchCache');

Future<({List<ContentHit> items, bool hasMore})?> _searchHostUserCorpus(Ref ref, DshClient client, String query) async {
  if (!ref.exists(sessionsProvider)) return null;
  final sessionsAsync = ref.read(sessionsProvider);
  if (!sessionsAsync.hasValue) return null;
  final sessions = sessionsAsync.value;
  final archived = ref.read(sessionsProvider.notifier).archivedSessions;
  final all = <SessionSummary>[...?sessions, ...archived];
  if (all.isEmpty) return null;

  GuestFs? guestFs;
  if (ref.read(activeHostProvider).isLocal) {
    try {
      guestFs = await ref.read(guestFsProvider.future);
    } catch (_) {
      guestFs = null;
    }
  }

  final corpus = <String, SessionSearchCorpusEntry>{};
  final missingProjections = <SessionSummary>[];
  final listedFiles = <String>{};

  for (final s in all) {
    if (s.blank || s.isSubagent) continue;
    var entry = extractProjectionSearchCorpus(s.projections);
    if (guestFs != null) {
      final file = guestFs.file('${GuestFs.dshHome}/storages/session_projcache/sessions/${s.sessionId}.json');
      listedFiles.add(file.path);
      try {
        final stat = await file.stat();
        if (stat.type == FileSystemEntityType.file) {
          final key = file.path;
          final cached = _localCheckpointCache[key];
          SessionSearchCorpusEntry diskEntry;
          if (cached != null && cached.length == stat.size && cached.modified == stat.modified) {
            diskEntry = cached.entry;
          } else {
            diskEntry = extractCheckpointJsonSearchCorpus(await file.readAsString());
            if (cached != null || _localCheckpointCache.length < 512) {
              _localCheckpointCache[key] = _CachedCheckpointFile(stat.modified, stat.size, diskEntry);
            }
          }
          entry = entry.merge(diskEntry);
        }
      } catch (_) {}
    }
    if (!entry.isEmpty) {
      corpus[s.sessionId] = entry;
    } else {
      missingProjections.add(s);
    }
  }
  if (guestFs != null) _localCheckpointCache.removeWhere((key, _) => !listedFiles.contains(key));

  if (missingProjections.isNotEmpty && client.supportsEndpoint('session/projections')) {
    final cache = _remoteProjectionCache[client] ??= <String, _CachedRemoteProjection>{};
    final toFetch = <SessionSummary>[];
    for (final s in missingProjections) {
      final cached = cache[s.sessionId];
      if (cached != null && cached.updatedAt == s.updatedAt) {
        if (!cached.entry.isEmpty) corpus[s.sessionId] = cached.entry;
      } else if (toFetch.length < 30) {
        toFetch.add(s);
      }
    }
    var cursor = 0;
    Future<void> worker() async {
      while (cursor < toFetch.length) {
        final row = toFetch[cursor++];
        try {
          final proj = await client.projections(row.sessionId);
          final entry = proj == null ? SessionSearchCorpusEntry.empty : extractProjectionSearchCorpus(proj);
          cache[row.sessionId] = _CachedRemoteProjection(row.updatedAt, entry);
          if (!entry.isEmpty) corpus[row.sessionId] = entry;
        } catch (_) {}
      }
    }

    if (toFetch.isNotEmpty) {
      await Future.wait(List.generate(math.min(4, toFetch.length), (_) => worker()));
    }
  }

  if (guestFs == null && corpus.isEmpty) return null;
  return searchSessionCorpus(query, all, corpus);
}

bool isContentSearchUnsupported(Object error) {
  if (error is! DshRemoteException) return false;
  const codes = {'gateway/method-unavailable', 'gateway/service-unavailable', 'gateway/lookup-unavailable'};
  if (codes.contains(error.code)) return true;
  final message = error.message.toLowerCase();
  return message.contains('search is disabled') ||
      message.contains('search is unavailable') ||
      message.contains('search_disabled');
}

final sessionContentSearchProvider = Provider<SessionContentSearch?>((ref) {
  final client = ref.watch(
    activeConnectionProvider.select(
      (connection) => connection.isLoading || connection.hasError ? null : connection.value?.client,
    ),
  );
  if (client == null) return null;
  return HostContentSearch(client, fallbackSearch: (query) => _searchHostUserCorpus(ref, client, query));
});


enum ContentSearchStatus {
  idle,

  pending,
  ready,

  unsupported,
  failed,
}

class SessionSearchState {
  const SessionSearchState({
    this.text = '',
    this.committed = '',
    this.composing = false,
    this.contentQuery = '',
    this.content = ContentSearchStatus.idle,
    this.hits = const [],
    this.hasMore = false,
  });

  final String text;

  final String committed;

  final bool composing;

  final String contentQuery;
  final ContentSearchStatus content;
  final List<ContentHit> hits;

  final bool hasMore;

  SessionSearchState copyWith({
    String? text,
    String? committed,
    bool? composing,
    String? contentQuery,
    ContentSearchStatus? content,
    List<ContentHit>? hits,
    bool? hasMore,
  }) => SessionSearchState(
    text: text ?? this.text,
    committed: committed ?? this.committed,
    composing: composing ?? this.composing,
    contentQuery: contentQuery ?? this.contentQuery,
    content: content ?? this.content,
    hits: hits ?? this.hits,
    hasMore: hasMore ?? this.hasMore,
  );
}

class SessionSearchController extends Notifier<SessionSearchState> {
  static const debounce = Duration(milliseconds: 250);

  static const timeout = Duration(seconds: 20);

  static const maxContentQueryLength = 500;

  Timer? _timer;
  int _generation = 0;

  @override
  SessionSearchState build() {
    ref.onDispose(() => _timer?.cancel());
    ref.listen(sessionContentSearchProvider, (_, _) {
      state = state.copyWith(content: ContentSearchStatus.idle, hits: const [], hasMore: false);
      if (state.composing) {
        _timer?.cancel();
        ++_generation;
      } else {
        _schedule(state.text.trim());
      }
    });
    return const SessionSearchState();
  }

  void setInput(TextEditingValue value) {
    final range = value.composing;
    final composing = range.isValid && !range.isCollapsed && range.end <= value.text.length;
    if (value.text == state.text && composing == state.composing) return;
    final committed = composing ? range.textBefore(value.text) + range.textAfter(value.text) : value.text;
    state = state.copyWith(text: value.text, committed: committed, composing: composing);
    if (!composing) _schedule(value.text.trim());
  }

  void retry() {
    if (state.content == ContentSearchStatus.failed) _schedule(state.contentQuery, force: true);
  }

  void _schedule(String query, {bool force = false}) {
    if (!force && sameSearchQuery(query, state.contentQuery) && state.content != ContentSearchStatus.idle) return;
    _timer?.cancel();
    final generation = ++_generation;
    final backend = ref.read(sessionContentSearchProvider);
    if (query.isEmpty || backend == null) {
      state = state.copyWith(contentQuery: query, content: ContentSearchStatus.idle, hits: const [], hasMore: false);
      return;
    }
    if (backend.knownUnsupported) {
      state = state.copyWith(
        contentQuery: query,
        content: ContentSearchStatus.unsupported,
        hits: const [],
        hasMore: false,
      );
      return;
    }
    if (query.length > maxContentQueryLength) {
      state = state.copyWith(contentQuery: query, content: ContentSearchStatus.ready, hits: const [], hasMore: false);
      return;
    }
    state = state.copyWith(contentQuery: query, content: ContentSearchStatus.pending, hits: const [], hasMore: false);
    if (force) {
      unawaited(_run(backend, query, generation));
    } else {
      _timer = Timer(debounce, () => unawaited(_run(backend, query, generation)));
    }
  }

  Future<void> _run(SessionContentSearch backend, String query, int generation) async {
    try {
      _ContentPage? hostPage;
      var expired = false;
      bool acceptHostPage(_ContentPage page) {
        if (expired || !ref.mounted || generation != _generation) return false;
        hostPage = page;
        return true;
      }

      final search = backend is HostContentSearch
          ? backend._search(query, acceptHostPage: acceptHostPage)
          : backend.search(query);
      final page = await search.timeout(
        timeout,
        onTimeout: () {
          expired = true;
          return hostPage ?? (throw TimeoutException('Future not completed', timeout));
        },
      );
      if (!ref.mounted || generation != _generation) return;
      state = state.copyWith(content: ContentSearchStatus.ready, hits: page.items, hasMore: page.hasMore);
    } catch (error) {
      if (!ref.mounted || generation != _generation) return;
      if (isContentSearchUnsupported(error)) {
        backend.markUnsupported();
        state = state.copyWith(content: ContentSearchStatus.unsupported);
      } else {
        state = state.copyWith(content: ContentSearchStatus.failed);
      }
    }
  }
}

final sessionSearchProvider = NotifierProvider.autoDispose<SessionSearchController, SessionSearchState>(
  SessionSearchController.new,
);


class SessionSearchView {
  const SessionSearchView({
    this.query = '',
    this.results = SessionSearchResults.empty,
    this.content = ContentSearchStatus.idle,
    this.hasMore = false,
  });

  final String query;
  final SessionSearchResults results;

  final ContentSearchStatus content;

  final bool hasMore;
}

SessionSearchView buildSessionSearchView(
  SessionSearchState state, {
  required List<SessionSummary> sessions,
  List<SessionSummary> archived = const [],
  String Function(String?, String?) foldTitle = _foldTitle,
}) {
  SessionSearchView viewFor(String text) {
    final query = text.trim();
    final sameQuery = sameSearchQuery(query, state.contentQuery);
    final content = switch (state.content) {
      ContentSearchStatus.unsupported => ContentSearchStatus.unsupported,
      _ when query.isEmpty => ContentSearchStatus.idle,
      final status when sameQuery => status,
      _ => state.composing ? ContentSearchStatus.idle : ContentSearchStatus.pending,
    };
    return SessionSearchView(
      query: query,
      results: deriveSessionSearchResults(
        query: query,
        sessions: sessions,
        archived: archived,
        contentQuery: state.contentQuery,
        hits: sameQuery ? state.hits : const [],
        foldTitle: foldTitle,
      ),
      content: content,
      hasMore: sameQuery && state.hasMore,
    );
  }

  final full = viewFor(state.text);
  if (!state.composing || !full.results.isEmpty) return full;
  return viewFor(state.committed);
}

final _foldTitleProvider = Provider.autoDispose<String Function(String?, String?)>((ref) {
  ref.watch(sessionsProvider);
  final folded = <(String?, String?), String>{};
  return (title, cwd) => folded.putIfAbsent((title, cwd), () => _foldTitle(title, cwd));
});

final sessionSearchViewProvider = Provider.autoDispose<SessionSearchView>((ref) {
  final state = ref.watch(sessionSearchProvider);
  final sessions = ref.watch(sessionsProvider).value ?? const <SessionSummary>[];
  final archived = ref.read(sessionsProvider.notifier).archivedSessions;
  final foldTitle = state.text.trim().isEmpty && state.committed.trim().isEmpty
      ? _foldTitle
      : ref.watch(_foldTitleProvider);
  return buildSessionSearchView(state, sessions: sessions, archived: archived, foldTitle: foldTitle);
});

Future<void> unarchiveSession(WidgetRef ref, String sessionId) async {
  await ref.read(sessionsProvider.notifier).unarchive(sessionId);
}

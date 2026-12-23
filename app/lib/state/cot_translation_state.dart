import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'connection_state.dart';

String get reasoningUiLanguage => AppLocale.current.languageCode;

final cotTranslationProvider = FutureProvider.autoDispose<CotTranslationLimits?>((ref) async {
  const endpoint = 'cotTranslation/limits';
  final client = ref.watch(activeConnectionProvider).value?.client;
  if (client == null || !client.supportsEndpoint(endpoint)) return null;
  try {
    final limits = await client.cotTranslationLimits();
    return limits.usable ? limits : null;
  } on Object catch (error) {
    if (client.isOptionalEndpointAbsent(error, endpoint)) return null;
    if (error is DshRemoteException &&
        error.code == 'gateway/lookup-not-found' &&
        (error.details.isEmpty || error.details['endpoint'] == endpoint)) {
      return null;
    }
    rethrow;
  }
}, retry: (_, _) => null);

typedef ReasoningTranslator = Future<String> Function(
  String text, {
  required CotTranslationLimits limits,
  String? sessionId,
});

final reasoningTranslatorProvider = Provider<ReasoningTranslator?>((ref) {
  final client = ref.watch(activeConnectionProvider).value?.client;
  if (client == null) return null;
  return (text, {required limits, sessionId}) => client.translateReasoning(
    text,
    targetLanguage: limits.targetFor(reasoningUiLanguage),
    provider: limits.provider,
    sessionId: sessionId,
  );
});

bool reasoningNeedsTranslation(String text, String target) {
  final lang = target.toLowerCase().split(RegExp(r'[-_]')).first;
  final cjk = _reasoningHan.allMatches(text).length;
  final words = _reasoningLatinWords.allMatches(text).length;
  if (_reasoningOtherLetters.hasMatch(text)) return true;
  if (lang != 'zh') return cjk > words;
  if (words > cjk) return true;
  if (words < 2) return false;

  var lines = _reasoningProseLines(text);
  if (text.contains(r'$$') || text.contains(r'\[')) {
    lines = LineSplitter.split(lines.join('\n').replaceAll(_reasoningDisplayMath, '\n'));
  }
  return lines.any(
    (line) =>
        _reasoningLatinPhrase.hasMatch(line) &&
        _reasoningLatinWords.allMatches(line).length > _reasoningHan.allMatches(line).length,
  );
}

Iterable<String> _reasoningProseLines(String text) sync* {
  String? fence;
  for (final line in LineSplitter.split(text)) {
    final marker = _reasoningFence.firstMatch(line);
    if (marker != null) {
      final run = marker[1]!;
      if (fence == null) {
        fence = run;
      } else if (run.startsWith(fence) && line.substring(marker.end).trim().isEmpty) {
        fence = null;
      }
      continue;
    }
    if (fence != null) continue;
    yield line.replaceAll(_reasoningCodeSpan, ' ');
  }
}

final _reasoningHan = RegExp(r'\p{Script=Han}', unicode: true);
final _reasoningLatinWords = RegExp(r'\p{Script=Latin}+', unicode: true);
final _reasoningLatinPhrase = RegExp(r'\p{Script=Latin}[ \t]+\p{Script=Latin}{2}', unicode: true);
final _reasoningFence = RegExp(r'^ {0,3}(`{3,}|~{3,})');
final _reasoningCodeSpan = RegExp(r'(`+).*?\1');
final _reasoningDisplayMath = RegExp(r'(?<!\\)(?:\$\$.*?(?<!\\)\$\$|\\\[.*?(?<!\\)\\\])', dotAll: true);
final _reasoningOtherLetters = RegExp(
  r'(?!\p{Script=Han}|\p{Script=Latin}|\p{Script=Greek}|\p{Script=Common})\p{L}|\p{Script=Greek}{2,}',
  unicode: true,
);

class ReasoningTranslation extends ChangeNotifier {
  ReasoningTranslation({required this.maxTextChars, required this.translate});

  final int maxTextChars;
  final Future<String> Function(String text) translate;

  final Map<String, String> _cache = {};
  List<ReasoningFragment> _fragments = const [];
  bool _pending = false;
  bool _failed = false;
  bool _disposed = false;

  String get text =>
      [for (final f in _fragments) '${f.complete ? _cache[f.text] ?? f.text : f.text}${f.suffix}'].join();

  bool get pending => _pending;
  bool get failed => _failed;

  bool get hasTranslation => _cache.isNotEmpty;

  void update(String source, {required bool running}) {
    if (_disposed) return;
    _fragments = reasoningFragments(source, running: running, maxTextChars: maxTextChars);
    notifyListeners();
    unawaited(_run());
  }

  void retry() {
    if (_disposed) return;
    _failed = false;
    unawaited(_run());
  }

  ReasoningFragment? _next() {
    for (final f in _fragments) {
      if (f.complete && f.text.trim().isNotEmpty && !_cache.containsKey(f.text)) {
        return f;
      }
    }
    return null;
  }

  Future<void> _run() async {
    if (_pending || _failed || _disposed) return;
    var next = _next();
    if (next == null) return;
    _pending = true;
    notifyListeners();
    try {
      while (next != null) {
        final translated = await translate(next.text);
        if (_disposed) return;
        _cache[next.text] = translated;
        notifyListeners();
        next = _next();
      }
    } catch (_) {
      if (!_disposed) _failed = true;
    } finally {
      _pending = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

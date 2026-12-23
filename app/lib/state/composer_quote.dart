import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'hosts_state.dart';

String agentDraftKey(HostRef host, String backend, String? session) =>
    'agent:${host.kind.name}.${host.id}:$backend:${session ?? 'new'}';

const maxQuoteLength = 1200;

String normalizeQuote(String raw) {
  var text = raw
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll(RegExp(r'[ \t]+\n'), '\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
  if (text.runes.length > maxQuoteLength) {
    text = '${String.fromCharCodes(text.runes.take(maxQuoteLength)).trimRight()}…';
  }
  return text;
}

String withQuote(String quote, String text) {
  final passage = normalizeQuote(quote);
  if (passage.isEmpty) return text;
  final block = [for (final line in passage.split('\n')) line.isEmpty ? '>' : '> $line'].join('\n');
  final body = text.trim();
  return body.isEmpty ? block : '$block\n\n$body';
}

final _quoteLine = RegExp(r'^ {0,3}> ?');

({String? quote, String body}) splitQuote(String text) {
  if (!_quoteLine.hasMatch(text)) return (quote: null, body: text);
  final lines = text.replaceAll('\r\n', '\n').split('\n');
  var i = 0;
  final quoted = <String>[];
  while (i < lines.length && _quoteLine.hasMatch(lines[i])) {
    quoted.add(lines[i].replaceFirst(_quoteLine, ''));
    i++;
  }
  final quote = quoted.join('\n').trim();
  if (quote.isEmpty) return (quote: null, body: text);
  while (i < lines.length && lines[i].trim().isEmpty) {
    i++;
  }
  return (quote: quote, body: lines.skip(i).join('\n').trimRight());
}

String quoteLine(String quote) => quote
    .replaceAll(RegExp(r'^\s{0,3}(#{1,6}|>+|[-*+]|\d+[.)])\s+', multiLine: true), '')
    .replaceAll(RegExp(r'\*\*|__|`+|~~'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

class ComposerQuotes extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() => const {};

  void set(String key, String passage) {
    final quote = normalizeQuote(passage);
    if (quote.isEmpty) return;
    state = Map.unmodifiable({...state, key: quote});
  }

  void clear(String key) {
    if (!state.containsKey(key)) return;
    state = Map.unmodifiable({...state}..remove(key));
  }

  void move(String from, String to) {
    if (from == to) return;
    final quote = state[from];
    if (quote == null) return;
    state = Map.unmodifiable(
      {...state}
        ..remove(from)
        ..putIfAbsent(to, () => quote),
    );
  }
}

final composerQuoteProvider = NotifierProvider<ComposerQuotes, Map<String, String>>(ComposerQuotes.new);

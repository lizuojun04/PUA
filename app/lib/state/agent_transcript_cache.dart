import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha1;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

typedef AgentEvent = Map<String, Object?>;

List<AgentEvent> settleAgentEvents(List<AgentEvent> events) {
  final ended = <(Object?, Object?)>{};
  final resulted = <(Object?, Object?)>{};
  for (final event in events) {
    switch (event['type']) {
      case 'assistant.attempt.end':
        ended.add((event['attemptId'], event['parentCallId']));
      case 'tool.result':
        resulted.add((event['callId'], event['parentCallId']));
    }
  }
  if (ended.isEmpty && resulted.isEmpty) return events;
  return [
    for (final event in events)
      if (!switch (event['type']) {
        'assistant.delta' => ended.contains((event['attemptId'], event['parentCallId'])),
        'tool.output' => resulted.contains((event['callId'], event['parentCallId'])),
        _ => false,
      })
        event,
  ];
}

bool _prompt(AgentEvent e) =>
    e['type'] == 'user.message' && e['parentCallId'] == null && (e['source'] ?? 'user') == 'user';

int lastAgentReset(List<AgentEvent> events) =>
    events.lastIndexWhere((e) => e['type'] == 'session.reset' && e['parentCallId'] == null);

List<AgentEvent> joinAgentHistory(List<AgentEvent> kept, List<AgentEvent> page) {
  final reset = lastAgentReset(page);
  if (reset >= 0) return page.sublist(reset + 1);
  if (kept.isEmpty) return List.of(page);
  final first = page.where(_prompt).firstOrNull;
  final start = lastAgentReset(kept) + 1;
  if (first == null) {
    if (page.any((e) => e['type'] == 'session.ready') &&
        !page.any((e) => e['type'] == 'assistant.message' || e['type'] == 'turn.start')) {
      return [..._dialogue(kept.skip(start)), ...page];
    }
    return List.of(page);
  }
  final match = kept.indexWhere(
    (e) =>
        _prompt(e) &&
        ((first['id'] != null && e['id'] == first['id']) ||
            (first['anchor'] != null && e['anchor'] == first['anchor'] && e['text'] == first['text'])),
    start,
  );
  return [if (match > start) ..._dialogue(kept.getRange(start, match)), ...page];
}

List<AgentEvent> _dialogue(Iterable<AgentEvent> events) {
  final rows = <AgentEvent>[];
  AgentEvent? lastReply;
  var inTurn = false;
  for (final e in events) {
    if (e['type'] == 'turn.start' || e['type'] == 'turn.end') {
      inTurn = e['type'] == 'turn.start';
      lastReply = null;
    }
    if (_prompt(e)) {
      if (inTurn && lastReply != null) lastReply['phase'] = 'commentary';
      lastReply = null;
      rows.add({...e}..remove('turn'));
    } else if (e['parentCallId'] == null &&
        (e['type'] == 'native.message' || e['type'] == 'goal.message' || e['type'] == 'goal.change')) {
      rows.add({...e}..remove('turn'));
    } else if (e['type'] == 'assistant.message' && e['parentCallId'] == null && e['blocks'] is List) {
      final blocks = (e['blocks'] as List).whereType<Map>().where((b) => b['type'] == 'text').toList();
      if (blocks.isNotEmpty) {
        lastReply = {...e, 'blocks': blocks}..remove('turn');
        rows.add(lastReply);
      }
    }
  }
  for (var i = 0; i < rows.length; i++) {
    rows[i]['seq'] = i - rows.length;
  }
  return rows;
}

const _standing = {
  'session.ready',
  'session.title',
  'session.cwd',
  'model.changed',
  'mode.changed',
  'effort.changed',
  'context.capacity',
  'context.usage',
  'todo.write',
  'rate-limit',
};

List<String> _tail(List<AgentEvent> events, {required int maxEvents, required int maxBytes}) {
  final lines = <String>[];
  var bytes = 0;
  var from = events.length;
  while (from > 0 && lines.length < maxEvents) {
    final String line;
    try {
      line = jsonEncode(events[from - 1]);
    } catch (_) {
      break;
    }
    if (bytes + line.length > maxBytes && lines.isNotEmpty) break;
    bytes += line.length;
    lines.add(line);
    from--;
  }
  var kept = lines.reversed.toList();
  if (from == 0) return kept;
  final turn = events.indexWhere((event) => event['type'] == 'turn.start', from);
  if (turn > from && turn < events.length - 1) {
    kept = kept.sublist(turn - from);
    from = turn;
  }
  final start = events.lastIndexWhere((e) => e['type'] == 'session.reset') + 1;
  final earlier = start < from ? _dialogue(events.getRange(start, from)) : const <AgentEvent>[];
  final standing = <Object?, AgentEvent>{};
  for (var i = 0; i < from; i++) {
    final type = events[i]['type'];
    if (_standing.contains(type)) standing[type] = events[i];
  }
  return [
    for (final event in standing.values)
      if (event['type'] == 'session.ready') jsonEncode(event),
    for (final event in standing.values)
      if (event['type'] != 'session.ready') jsonEncode(event),
    ...earlier.map(jsonEncode),
    ...kept,
  ];
}

class AgentTranscriptCache {
  AgentTranscriptCache({Future<Directory> Function()? root}) : _root = root ?? getApplicationCacheDirectory;

  static const memoryLimit = 8;
  static const memoryEvents = 40000;

  static const fileLimit = 20;
  static const fileEvents = 1500;
  static const fileBytes = 1536 * 1024;

  static const _writeDelay = Duration(milliseconds: 600);

  final Future<Directory> Function() _root;

  final _memory = <String, List<AgentEvent>>{};
  final _dirty = <String>{};
  Timer? _timer;
  Future<void> _writing = Future.value();
  Future<Directory?>? _dir;

  static String _id(String host, String key) => '$host\n$key';

  static String _file(String id) => '${sha1.convert(utf8.encode(id))}.jsonl';

  List<AgentEvent>? peek(String host, String key) {
    final id = _id(host, key);
    final events = _memory.remove(id);
    if (events != null) _memory[id] = events;
    return events;
  }

  Future<List<AgentEvent>?> read(String host, String key) async {
    final held = peek(host, key);
    if (held != null) return held;
    final id = _id(host, key);
    try {
      final dir = await _folder();
      if (dir == null) return null;
      final file = File('${dir.path}/${_file(id)}');
      if (!file.existsSync()) return null;
      final lines = const LineSplitter().convert(await file.readAsString());
      if (lines.isEmpty || (jsonDecode(lines.first) as Map)['id'] != id) return null;
      final events = <AgentEvent>[for (final line in lines.skip(1)) (jsonDecode(line) as Map).cast<String, Object?>()];
      return _memory[id] ?? _hold(id, events);
    } catch (_) {
      return null;
    }
  }

  void write(String host, String key, List<AgentEvent> events) {
    final id = _id(host, key);
    _hold(id, events);
    _dirty.add(id);
    _timer ??= Timer(_writeDelay, () => unawaited(flush()));
  }

  void drop(String host, String key) {
    final id = _id(host, key);
    _memory.remove(id);
    _dirty.remove(id);
    _writing = _writing.then((_) async {
      try {
        final dir = await _folder();
        final file = dir == null ? null : File('${dir.path}/${_file(id)}');
        if (file != null && file.existsSync()) await file.delete();
      } catch (_) {}
    });
  }

  Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    final ids = _dirty.toList();
    _dirty.clear();
    if (ids.isEmpty) return _writing;
    return _writing = _writing.then((_) async {
      try {
        final dir = await _folder();
        if (dir == null) return;
        for (final id in ids) {
          final events = _memory[id];
          if (events == null) continue;
          final lines = _tail(events, maxEvents: fileEvents, maxBytes: fileBytes);
          final file = File('${dir.path}/${_file(id)}');
          final part = File('${file.path}.part');
          await part.writeAsString('${jsonEncode({'id': id})}\n${lines.join('\n')}\n', flush: true);
          await part.rename(file.path);
        }
        await _prune(dir);
      } catch (_) {}
    });
  }

  List<AgentEvent> _hold(String id, List<AgentEvent> events) {
    _memory.remove(id);
    _memory[id] = events;
    var total = _memory.values.fold(0, (sum, list) => sum + list.length);
    while (_memory.length > 1 && (_memory.length > memoryLimit || total > memoryEvents)) {
      final oldest = _memory.keys.first;
      if (_dirty.contains(oldest)) break;
      total -= _memory.remove(oldest)!.length;
    }
    return events;
  }

  Future<Directory?> _folder() => _dir ??= () async {
    try {
      final dir = Directory('${(await _root()).path}/agent-transcripts');
      await dir.create(recursive: true);
      return dir;
    } catch (_) {
      return null;
    }
  }();

  Future<void> _prune(Directory dir) async {
    final files = [
      await for (final entry in dir.list())
        if (entry is File && entry.path.endsWith('.jsonl')) (file: entry, at: (await entry.stat()).modified),
    ]..sort((a, b) => b.at.compareTo(a.at));
    for (final old in files.skip(fileLimit)) {
      await old.file.delete();
    }
  }
}

final agentTranscriptCacheProvider = Provider<AgentTranscriptCache>((ref) => AgentTranscriptCache());

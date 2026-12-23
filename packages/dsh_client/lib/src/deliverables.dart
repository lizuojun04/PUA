// SPDX-FileCopyrightText: 2026 DeepSeek
// SPDX-License-Identifier: MIT

library;

import 'json.dart';
import 'models.dart';

const presentedEventType = 'deliverables/presented';

class PresentedFile {
  const PresentedFile({
    required this.path,
    required this.seq,
    required this.index,
    required this.turn,
    required this.callId,
    this.description,
  });

  final String path;

  final String? description;

  final int seq;

  final int index;

  final int turn;

  final String callId;
}

List<PresentedFile>? presentedFilesOf(SessionLogEvent event) {
  if (event.type != presentedEventType) return null;
  final data = event.data;
  final turn = data['turn'];
  final callId = data['callId'];
  final files = data['files'];
  if (turn is! num || turn != turn.roundToDouble() || turn < 1) return null;
  if (callId is! String || callId.isEmpty) return null;
  if (files is! List) return null;
  final out = <PresentedFile>[];
  for (var index = 0; index < files.length; index++) {
    final file = asMap(files[index]);
    if (file == null) continue;
    final path = file['path'];
    final description = file['description'];
    if (path is! String || path.trim().isEmpty) continue;
    if (description != null && description is! String) continue;
    out.add(
      PresentedFile(
        path: path,
        description: description as String?,
        seq: event.seq,
        index: index,
        turn: turn.toInt(),
        callId: callId,
      ),
    );
  }
  return out;
}

Map<int, List<PresentedFile>> presentedByTurn(Iterable<SessionLogEvent> events) {
  final byTurn = <int, Map<String, PresentedFile>>{};
  for (final event in events) {
    final files = presentedFilesOf(event);
    if (files == null) continue;
    for (final file in files) {
      (byTurn[file.turn] ??= {})[file.path] = file;
    }
  }
  return {
    for (final MapEntry(:key, :value) in byTurn.entries)
      if (value.isNotEmpty) key: List.unmodifiable(value.values),
  };
}

String resolveSessionPath(String path, {String? cwd}) {
  var p = path;
  if (p.startsWith('file://')) p = Uri.decodeFull(p.substring('file://'.length));
  if (RegExp(r'^[A-Za-z]:[\\/]').hasMatch(p)) return p;
  if (!p.startsWith('/')) {
    if (cwd == null || !cwd.startsWith('/')) return p;
    p = '$cwd/$p';
  }
  final parts = <String>[];
  for (final segment in p.split('/')) {
    if (segment.isEmpty || segment == '.') continue;
    if (segment == '..') {
      if (parts.isNotEmpty) parts.removeLast();
      continue;
    }
    parts.add(segment);
  }
  return '/${parts.join('/')}';
}

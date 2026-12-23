library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'errors.dart';
import 'json.dart';
import 'session_api.dart';

class DshWorkspaceEntry {
  const DshWorkspaceEntry({required this.name, required this.type, this.size});

  factory DshWorkspaceEntry.fromJson(Map<String, Object?> json) => DshWorkspaceEntry(
    name: asString(json['name']) ?? '',
    type: switch (asString(json['type'])) {
      'directory' => DshWorkspaceEntryType.directory,
      'file' => DshWorkspaceEntryType.file,
      _ => DshWorkspaceEntryType.other,
    },
    size: asInt(json['size']),
  );

  final String name;
  final DshWorkspaceEntryType type;

  final int? size;

  bool get isDirectory => type == DshWorkspaceEntryType.directory;
  bool get isFile => type == DshWorkspaceEntryType.file;
}

enum DshWorkspaceEntryType { file, directory, other }

class DshWorkspaceListing {
  const DshWorkspaceListing({required this.path, required this.entries, this.truncated = false});

  factory DshWorkspaceListing.fromJson(Object? json, {String fallbackPath = ''}) {
    final map = asMapOrEmpty(json);
    return DshWorkspaceListing(
      path: asString(map['path']) ?? fallbackPath,
      entries: [
        for (final entry in asListOrEmpty(map['entries']))
          if (asMap(entry) case final e? when asString(e['name'])?.isNotEmpty ?? false) DshWorkspaceEntry.fromJson(e),
      ],
      truncated: map['truncated'] == true,
    );
  }

  final String path;

  final List<DshWorkspaceEntry> entries;

  final bool truncated;
}

class DshWorkspaceText {
  const DshWorkspaceText({
    required this.text,
    required this.lines,
    required this.eof,
    this.offset = 1,
    this.absolutePath = '',
    this.version = '',
    this.bytes,
  });

  factory DshWorkspaceText.fromJson(Object? json, {int offset = 1}) {
    final map = asMapOrEmpty(json);
    return DshWorkspaceText(
      text: asString(map['text']) ?? '',
      lines: asInt(map['lines']) ?? 0,
      eof: map['eof'] == true,
      offset: asInt(map['offset']) ?? offset,
      absolutePath: asString(map['absolutePath']) ?? '',
      version: asString(map['version']) ?? '',
      bytes: asInt(map['bytes']),
    );
  }

  final String text;

  final int lines;

  final bool eof;

  final int offset;
  final String absolutePath;

  final String version;

  final int? bytes;
}

class DshWorkspaceBytes {
  const DshWorkspaceBytes({
    required this.data,
    required this.eof,
    this.offset = 0,
    this.absolutePath = '',
    this.version = '',
    this.bytes,
  });

  final Uint8List data;
  final bool eof;
  final int offset;
  final String absolutePath;
  final String version;

  final int? bytes;
}

sealed class DshWorkspaceWatchFrame {
  const DshWorkspaceWatchFrame();

  static DshWorkspaceWatchFrame? fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    switch (asString(map['kind'])) {
      case 'ready':
        return const DshWorkspaceWatchReady();
      case 'change':
        final change = asMapOrEmpty(map['change']);
        return DshWorkspaceWatchChange(
          absolutePath: asString(change['absolutePath']) ?? '',
          version: asString(change['version']),
          absent: change['absent'] == true,
        );
    }
    return null;
  }
}

final class DshWorkspaceWatchReady extends DshWorkspaceWatchFrame {
  const DshWorkspaceWatchReady();
}

final class DshWorkspaceWatchChange extends DshWorkspaceWatchFrame {
  const DshWorkspaceWatchChange({required this.absolutePath, this.version, this.absent = false});

  final String absolutePath;
  final String? version;
  final bool absent;
}

const int workspaceMaxPageLines = 5000;

extension DshWorkspaceApi on DshClient {
  Future<DshWorkspaceListing> listWorkspace(String sessionId, String path) async {
    final wire = path.isEmpty ? '.' : path;
    final value = await rpc.call('workspaceFiles/list', {'workspaceFileScopeId': sessionId, 'path': wire});
    return DshWorkspaceListing.fromJson(value, fallbackPath: path);
  }

  Future<DshWorkspaceText> readWorkspaceText(String sessionId, String path, {int offset = 1, int limit = 500}) async {
    final value = await rpc.call('workspaceFiles/read', {
      'workspaceFileScopeId': sessionId,
      'path': path,
      'range': {'offset': offset, 'limit': limit.clamp(1, workspaceMaxPageLines)},
    });
    return DshWorkspaceText.fromJson(value, offset: offset);
  }

  Future<DshWorkspaceBytes> readWorkspaceWindow(
    String sessionId,
    String path, {
    int offset = 0,
    required int length,
  }) async {
    final map = asMapOrEmpty(
      await rpc.call('workspaceFiles/readBytes', {
        'workspaceFileScopeId': sessionId,
        'path': path,
        'options': {
          'range': {'offset': offset, 'length': length},
        },
      }),
    );
    return DshWorkspaceBytes(
      data: _bytes(map['data']),
      eof: map['eof'] == true,
      offset: asInt(map['offset']) ?? offset,
      absolutePath: asString(map['absolutePath']) ?? '',
      version: asString(map['version']) ?? '',
      bytes: asInt(map['bytes']),
    );
  }

  Stream<DshWorkspaceWatchFrame> watchWorkspace(String sessionId, String path) {
    final wire = path.isEmpty ? '.' : path;
    late final StreamController<DshWorkspaceWatchFrame> out;
    StreamSubscription<Object?>? generations;
    StreamSubscription<Object?>? items;
    var stopped = false;

    void open() {
      if (stopped) return;
      unawaited(items?.cancel());
      final stream = mux.open('workspaceFiles/changes', {'workspaceFileScopeId': sessionId, 'path': wire});
      var hadError = false;
      items = stream.items.listen(
        (item) {
          final frame = DshWorkspaceWatchFrame.fromJson(item);
          if (frame != null && !stopped) out.add(frame);
        },
        onError: (Object error) {
          hadError = true;
          if (error is DshCarrierLostException || error is DshClosedException || stopped) return;
          stopped = true;
          out.addError(error);
          unawaited(generations?.cancel());
          unawaited(out.close());
        },
        onDone: () {
          if (hadError || stopped) return;
          stopped = true;
          unawaited(generations?.cancel());
          unawaited(out.close());
        },
      );
    }

    out = StreamController<DshWorkspaceWatchFrame>(
      onListen: () {
        generations = mux.generations.listen((_) => open());
        if (mux.generation != null) open();
      },
      onCancel: () async {
        stopped = true;
        await generations?.cancel();
        await items?.cancel();
      },
    );
    return out.stream;
  }
}

Uint8List _bytes(Object? data) {
  if (data is Uint8List) return data;
  if (data is String) return base64Decode(data);
  if (data is List) return Uint8List.fromList([for (final b in data) asInt(b) ?? 0]);
  return Uint8List(0);
}

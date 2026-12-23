library;

import 'dart:convert';

import 'json.dart';
import 'session_api.dart';

class FileReferenceCandidate {
  const FileReferenceCandidate({required this.path, required this.isDirectory});

  static FileReferenceCandidate? fromJson(Object? json) {
    final map = asMap(json);
    final path = asString(map?['path']);
    if (map == null || path == null || path.isEmpty) return null;
    return FileReferenceCandidate(path: path, isDirectory: map['kind'] == 'directory');
  }

  final String path;
  final bool isDirectory;

  String get name {
    final slash = path.lastIndexOf('/');
    return slash < 0 ? path : path.substring(slash + 1);
  }

  String get parent {
    final slash = path.lastIndexOf('/');
    return slash < 0 ? '' : path.substring(0, slash);
  }

  String? get mention => formatFileMention(path, directory: isDirectory);
}

class SessionReferenceCandidate {
  const SessionReferenceCandidate({
    required this.sessionId,
    required this.label,
    required this.mention,
    required this.sameWorkspace,
    required this.createdAt,
    this.displayTitle,
    this.cwd,
  });

  static SessionReferenceCandidate? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['sessionId']);
    final mention = asString(map?['mention']);
    if (map == null || id == null || id.isEmpty || mention == null || mention.isEmpty) return null;
    return SessionReferenceCandidate(
      sessionId: id,
      label: asString(map['label']) ?? id,
      mention: mention,
      sameWorkspace: map['sameWorkspace'] == true,
      createdAt: asEpochMs(map['createdAt']) ?? DateTime.fromMillisecondsSinceEpoch(0),
      displayTitle: asString(map['displayTitle']),
      cwd: asString(map['cwd']),
    );
  }

  final String sessionId;

  final String label;

  final String? displayTitle;

  final String mention;
  final bool sameWorkspace;
  final DateTime createdAt;
  final String? cwd;

  String get title => displayTitle ?? label;
}

extension ReferencesApi on DshClient {
  bool get canListReferences =>
      supportsEndpoint('fileReferences/list') && supportsEndpoint('sessionReferenceResolver/candidates');

  Future<List<FileReferenceCandidate>> fileReferences(String sessionId, String query) async {
    final value = await rpc.call('fileReferences/list', {'agentId': sessionId, 'query': query});
    return [for (final item in asListOrEmpty(value)) ?FileReferenceCandidate.fromJson(item)];
  }

  Future<List<SessionReferenceCandidate>> sessionReferences(String sessionId, String query) async {
    final value = await rpc.call('sessionReferenceResolver/candidates', {'agentId': sessionId, 'query': query});
    return [for (final item in asListOrEmpty(value)) ?SessionReferenceCandidate.fromJson(item)];
  }
}


const sessionReferenceScheme = 'dsh-session:';

final RegExp _unsafePath = RegExp(r'[\u0000-\u001f\u007f-\u009f"]');
final RegExp _whitespace = RegExp(r'\s');

String? formatFileMention(String path, {bool directory = false, bool preserveQuote = false}) {
  final text = directory ? '$path/' : path;
  if (_unsafePath.hasMatch(text)) return null;
  if (!preserveQuote && !_whitespace.hasMatch(text)) return '@$text';
  return directory ? '@"$text' : '@"$text"';
}

String encodeSessionReferenceUri(String sessionId) =>
    '$sessionReferenceScheme${base64Url.encode(utf8.encode(jsonEncode(sessionId))).replaceAll('=', '')}';

String? decodeSessionReferenceUri(String uri) {
  if (!uri.startsWith(sessionReferenceScheme)) return null;
  final payload = uri.substring(sessionReferenceScheme.length);
  if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(payload)) return null;
  try {
    final decoded = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(payload))));
    return decoded is String && encodeSessionReferenceUri(decoded) == uri ? decoded : null;
  } on FormatException {
    return null;
  }
}

String formatSessionMention(String sessionId, String label) {
  final escaped = label.replaceAllMapped(RegExp(r'[\\\]]'), (m) => '\\${m[0]}');
  return '@[$escaped](${encodeSessionReferenceUri(sessionId)})';
}

final RegExp sessionMentionPattern = RegExp(r'@\[((?:\\.|[^\\\]\n])*)\]\((dsh-session:[A-Za-z0-9_-]+)\)');

String unescapeMentionLabel(String label) => label.replaceAllMapped(RegExp(r'\\(.)'), (m) => m[1]!);

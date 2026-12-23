import 'json.dart';

enum McpImportSourceKind {
  codex('codex'),
  claudeCode('claude-code');

  const McpImportSourceKind(this.wire);
  final String wire;

  static McpImportSourceKind? parse(Object? value) => values.where((kind) => kind.wire == value).firstOrNull;
}

class McpImportBlock {
  const McpImportBlock({required this.kind, this.detail, this.problems = const []});

  final String kind;
  final String? detail;
  final List<String> problems;
}

class McpImportItem {
  const McpImportItem({
    required this.id,
    required this.digest,
    required this.name,
    required this.disabled,
    this.project,
    this.command,
    this.blocked,
  });

  factory McpImportItem.fromJson(Object? value) {
    final map = asMap(value);
    if (map case {
      'id': final String id,
      'digest': final String digest,
      'name': final String name,
      'disabled': final bool disabled,
    }) {
      final blocked = asMap(map['blocked']);
      return McpImportItem(
        id: id,
        digest: digest,
        name: name,
        disabled: disabled,
        project: asString(map['project']),
        command: asString(map['command']),
        blocked: blocked == null
            ? null
            : McpImportBlock(
                kind: asString(blocked['kind']) ?? '',
                detail: asString(blocked['detail']),
                problems: asStringList(blocked['problems']),
              ),
      );
    }
    throw const FormatException('connectors/scanImports: invalid server');
  }

  final String id;

  final String digest;
  final String name;

  final String? project;
  final String? command;

  final bool disabled;
  final McpImportBlock? blocked;

  Map<String, Object?> get pick => {'id': id, 'digest': digest};
}

class McpImportSource {
  const McpImportSource({required this.kind, required this.path, required this.state, this.reason, this.servers = const []});

  factory McpImportSource.fromJson(Object? value) {
    final map = asMap(value);
    final kind = McpImportSourceKind.parse(map?['kind']);
    if (map case {'path': final String path, 'state': final String state} when kind != null) {
      return McpImportSource(
        kind: kind,
        path: path,
        state: state,
        reason: asString(map['reason']),
        servers: asListOrEmpty(map['servers']).map(McpImportItem.fromJson).toList(growable: false),
      );
    }
    throw const FormatException('connectors/scanImports: invalid source');
  }

  final McpImportSourceKind kind;
  final String path;
  final String state;
  final String? reason;
  final List<McpImportItem> servers;
}

class McpImportResult {
  const McpImportResult({required this.id, required this.status, this.message});

  factory McpImportResult.fromJson(Object? value) {
    final map = asMap(value);
    if (map case {'id': final String id, 'status': final String status}) {
      return McpImportResult(id: id, status: status, message: asString(map['message']));
    }
    throw const FormatException('connectors/importServers: invalid result');
  }

  final String id;
  final String status;
  final String? message;

  bool get imported => status == 'imported';
}

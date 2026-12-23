library;

import 'errors.dart';
import 'json.dart';
import 'models.dart';
import 'session_api.dart';

class DirectoryEntry {
  const DirectoryEntry({required this.name, required this.path, this.hidden = false});

  factory DirectoryEntry.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return DirectoryEntry(
      name: asString(map['name']) ?? '',
      path: asString(map['path']) ?? '',
      hidden: map['hidden'] == true,
    );
  }

  final String name;

  final String path;

  final bool hidden;
}

class DirectoryLevel {
  const DirectoryLevel({
    required this.path,
    required this.home,
    required this.crumbs,
    required this.entries,
    this.truncated = false,
    this.canCreateDirectory = false,
  });

  factory DirectoryLevel.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final path = asString(map['path']) ?? '';
    final crumbs = asListOrEmpty(map['crumbs']).map(DirectoryEntry.fromJson).toList(growable: false);
    return DirectoryLevel(
      path: path,
      home: asString(map['home']) ?? '',
      crumbs: crumbs.isEmpty && path.isNotEmpty ? [DirectoryEntry(name: path, path: path)] : crumbs,
      entries: asListOrEmpty(map['entries']).map(DirectoryEntry.fromJson).toList(growable: false),
      truncated: map['truncated'] == true,
      canCreateDirectory: map['canCreateDirectory'] == true,
    );
  }

  final String path;

  final String home;

  final List<DirectoryEntry> crumbs;
  final List<DirectoryEntry> entries;

  final bool truncated;

  final bool canCreateDirectory;

  String get name => crumbs.isEmpty ? path : crumbs.last.name;

  DirectoryEntry? get parent => crumbs.length < 2 ? null : crumbs[crumbs.length - 2];
}

abstract final class WorkspaceErrors {
  static const invalidPath = 'workspace/invalid-path';

  static const nameConflict = 'workspace/name-conflict';
  static const notFound = 'workspace/not-found';

  static const pickerUnavailable = 'directory-picker/unavailable';

  static const unreadable = 'directory-picker/unreadable';

  static const exists = 'directory-picker/exists';
  static const createFailed = 'directory-picker/create-failed';
}

extension WorkspacesApi on DshClient {
  bool get canBrowseDirectories => supportsEndpoint('directoryPicker/list');

  bool get canCreateDirectories => supportsEndpoint('directoryPicker/createDirectory');

  Future<DirectoryLevel> browseDirectory([String? path]) async =>
      DirectoryLevel.fromJson(await rpc.call('directoryPicker/list', {'path': ?path}));

  Future<String> createDirectory(String parent, String name) async {
    final value = await rpc.call('directoryPicker/createDirectory', {'path': parent, 'name': name});
    final path = asString(value);
    if (path == null || path.isEmpty) {
      throw DshRemoteException(WorkspaceErrors.createFailed, 'the Host returned no path', {'path': parent});
    }
    return path;
  }

  Future<Workspace> renameWorkspace(String workspaceId, String title) async {
    final value = asMapOrEmpty(
      await rpc.call('workspace/rename', {
        'request': {'workspaceId': workspaceId, 'title': title},
      }),
    );
    return Workspace.fromJson(value['workspace']);
  }

  Future<void> deleteWorkspace(String workspaceId) async {
    await rpc.call('workspace/delete', {
      'request': {'workspaceId': workspaceId},
    });
  }

  Future<List<String>> moveWorkspace(String workspaceId, {String? beforeId}) async {
    final value = asMapOrEmpty(
      await rpc.call('workspace/insertBefore', {
        'request': {'workspaceId': workspaceId, 'beforeWorkspaceId': ?beforeId},
      }),
    );
    return asStringList(value['workspaceIds']);
  }

  Future<List<String>> pinSession(String sessionId) async {
    final value = asMapOrEmpty(
      await rpc.call('workspace/pinSession', {
        'request': {'sessionId': sessionId},
      }),
    );
    return asStringList(value['pinnedSessionIds']);
  }

  Future<List<String>> unpinSession(String sessionId) async {
    final value = asMapOrEmpty(
      await rpc.call('workspace/unpinSession', {
        'request': {'sessionId': sessionId},
      }),
    );
    return asStringList(value['pinnedSessionIds']);
  }
}

WorkspaceBaseline? workspaceReplaceFrame(WorkspaceUpdate update) {
  if (update is! UnknownWorkspaceUpdate || update.raw['type'] != 'replace') return null;
  final value = asMapOrEmpty(update.raw['value']);
  return WorkspaceBaseline(
    asListOrEmpty(value['items']).map(Workspace.fromJson).toList(growable: false),
    asStringList(value['archivedSessionIds']),
    asStringList(value['pinnedSessionIds']),
  );
}

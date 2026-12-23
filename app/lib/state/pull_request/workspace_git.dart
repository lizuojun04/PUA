import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';

@immutable
class GitHubRepo {
  const GitHubRepo(this.owner, this.name);

  final String owner, name;

  @override
  bool operator ==(Object other) =>
      other is GitHubRepo &&
      other.owner.toLowerCase() == owner.toLowerCase() &&
      other.name.toLowerCase() == name.toLowerCase();

  @override
  int get hashCode => Object.hash(owner.toLowerCase(), name.toLowerCase());

  @override
  String toString() => '$owner/$name';
}

@immutable
class WorkspaceGit {
  const WorkspaceGit({required this.branch, required this.head, required this.bases, this.sha, this.pinned});

  final String branch;

  final GitHubRepo head;

  final List<GitHubRepo> bases;

  final String? sha;

  final ({GitHubRepo repo, int number})? pinned;

  bool sameBranchAs(WorkspaceGit? other) =>
      other != null &&
      other.branch == branch &&
      other.head == head &&
      listEquals(other.bases, bases) &&
      other.pinned == pinned;

  @override
  bool operator ==(Object other) => other is WorkspaceGit && sameBranchAs(other) && other.sha == sha;

  @override
  int get hashCode => Object.hash(branch, head, Object.hashAll(bases), sha, pinned);
}

typedef HostFileReader = Future<String?> Function(String path);

HostFileReader workspaceFileReader(DshClient client, String sessionId) => (path) async {
  try {
    return (await client.readWorkspaceText(sessionId, path, limit: 2000)).text;
  } on DshRemoteException catch (error) {
    if (error.code.startsWith('workspace-file/')) return null;
    rethrow;
  }
};

Future<WorkspaceGit?> readWorkspaceGit(HostFileReader read, String cwd) async {
  String? head, gitDir, common;
  String? dir = _trimSeparators(cwd);
  for (var depth = 0; dir != null && depth < 24 && head == null; depth++, dir = _parent(dir)) {
    final dotGit = _join(dir, '.git');
    head = await read(_join(dotGit, 'HEAD'));
    if (head != null) {
      gitDir = common = dotGit;
      break;
    }
    final link = await read(dotGit);
    if (link == null) continue;
    final target = RegExp(r'^gitdir:\s*(.+?)\s*$', multiLine: true).firstMatch(link)?.group(1);
    if (target == null) return null;
    gitDir = _resolve(dir, target);
    head = await read(_join(gitDir, 'HEAD'));
    if (head == null) return null;
    final commondir = (await read(_join(gitDir, 'commondir')))?.trim();
    common = commondir == null || commondir.isEmpty ? gitDir : _resolve(gitDir, commondir);
  }
  if (head == null || gitDir == null || common == null) return null;
  final branchRef = RegExp(r'^refs/heads/(\S+)');
  var branch = RegExp(r'^ref:\s*refs/heads/(\S+)').firstMatch(head.trim())?.group(1);
  for (final rebase in const ['rebase-merge', 'rebase-apply']) {
    if (branch != null) break;
    final name = await read(_join(_join(gitDir, rebase), 'head-name'));
    branch = name == null ? null : branchRef.firstMatch(name.trim())?.group(1);
  }
  if (branch == null) return null;
  final (values: config, :insteadOf) = _parseGitConfig(await read(_join(common, 'config')) ?? '');
  GitHubRepo? remote(String? name, {bool push = false}) {
    if (name == null) return null;
    final pushUrl = push ? config['remote.$name.pushurl'] : null;
    if (pushUrl != null) return gitHubRepoOf(_rewritePushUrl(pushUrl, insteadOf));
    return gitHubRepoOf(config['remote.$name.url']) ?? gitHubRepoOf(name);
  }

  final origin = remote('origin');
  final upstream = remote('upstream');
  final tracking = remote(config['branch.$branch.remote']);
  final merge = config['branch.$branch.merge'] ?? '';
  final pushed = remote(
    config['branch.$branch.pushremote'] ??
        config['remote.pushdefault'] ??
        (merge == 'refs/heads/$branch' ? config['branch.$branch.remote'] : null) ??
        'origin',
    push: true,
  );
  if (pushed == null) return null;
  final pull = RegExp(r'^refs/pull/(\d+)/head$').firstMatch(merge);
  return WorkspaceGit(
    branch: branch,
    head: pushed,
    bases: {?upstream, ?origin, ?tracking, pushed}.toList(),
    sha: await _commitOf(read, common, branch),
    pinned: pull != null && tracking != null ? (repo: tracking, number: int.parse(pull.group(1)!)) : null,
  );
}

Future<String?> _commitOf(HostFileReader read, String common, String branch) async {
  final sha = RegExp(r'^[0-9a-f]{40}(?:[0-9a-f]{24})?$');
  final loose = (await read(_join(common, 'refs/heads/$branch')))?.trim();
  if (loose != null && sha.hasMatch(loose)) return loose;
  for (final line in (await read(_join(common, 'packed-refs')) ?? '').split('\n')) {
    final [value, ...name] = line.trim().split(' ');
    if (name.join(' ') == 'refs/heads/$branch' && sha.hasMatch(value)) return value;
  }
  return null;
}

Map<String, String> parseGitConfig(String config) => _parseGitConfig(config).values;

({Map<String, String> values, Map<String, List<String>> insteadOf}) _parseGitConfig(String config) {
  final values = <String, String>{};
  final insteadOf = <String, List<String>>{};
  String? section;
  final header = RegExp(r'^\[\s*([A-Za-z0-9.-]+)(?:\s+"((?:[^"\\]|\\.)*)")?\s*\]');
  final entry = RegExp(r'^([A-Za-z][A-Za-z0-9-]*)\s*=\s*(.*)$');
  for (final raw in config.split('\n')) {
    var line = raw.trim();
    if (line.isEmpty || line.startsWith('#') || line.startsWith(';')) continue;
    if (header.firstMatch(line) case final match?) {
      final sub = match.group(2)?.replaceAll(r'\"', '"').replaceAll(r'\\', r'\');
      section = '${match.group(1)!.toLowerCase()}${sub == null ? '' : '.$sub'}';
      line = line.substring(match.end).trimLeft();
    }
    if (section == null) continue;
    final pair = entry.firstMatch(line);
    if (pair == null) continue;
    var value = pair.group(2)!.trim();
    if (value.startsWith('"')) {
      final end = value.indexOf('"', 1);
      if (end > 0) value = value.substring(1, end);
    } else if (value.indexOf(RegExp('[#;]')) case final comment when comment >= 0) {
      value = value.substring(0, comment).trim();
    }
    final name = pair.group(1)!.toLowerCase();
    if (name == 'insteadof' && section.startsWith('url.')) {
      (insteadOf[section.substring(4)] ??= []).add(value);
    }
    final key = '$section.$name';
    if (!section.startsWith('remote.') || !key.endsWith('url') || !values.containsKey(key)) values[key] = value;
  }
  return (values: values, insteadOf: insteadOf);
}

String _rewritePushUrl(String url, Map<String, List<String>> insteadOf) {
  var longest = -1;
  String? replacement;
  for (final MapEntry(key: base, value: prefixes) in insteadOf.entries) {
    for (final prefix in prefixes) {
      if (prefix.length > longest && url.startsWith(prefix)) {
        longest = prefix.length;
        replacement = base;
      }
    }
  }
  return replacement == null ? url : '$replacement${url.substring(longest)}';
}

Map<String, String> parseGitRemotes(String config) => {
  for (final MapEntry(:key, :value) in parseGitConfig(config).entries)
    if (RegExp(r'^remote\.(.+)\.url$').firstMatch(key) case final match?) match.group(1)!: value,
};

final _owner = RegExp(r'^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})$');
final _name = RegExp(r'^[A-Za-z0-9._-]{1,100}$');
const _gitHubHosts = {'github.com', 'www.github.com', 'ssh.github.com'};

GitHubRepo? gitHubRepoOf(String? url) {
  if (url == null) return null;
  final trimmed = url.trim();
  String host;
  String path;
  final scp = RegExp(r'^(?:[^@/\s]+@)?([^:/\s]+):(?!/)(.+)$').firstMatch(trimmed);
  if (scp != null && !trimmed.contains('://')) {
    host = scp.group(1)!;
    path = scp.group(2)!;
  } else {
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !const {'https', 'http', 'ssh', 'git', 'git+ssh'}.contains(uri.scheme)) return null;
    host = uri.host;
    path = uri.path;
  }
  if (!_gitHubHosts.contains(host.toLowerCase())) return null;
  final parts = path.split('/').where((part) => part.isNotEmpty).toList();
  if (parts.length != 2) return null;
  final name = parts[1].endsWith('.git') ? parts[1].substring(0, parts[1].length - 4) : parts[1];
  if (!_owner.hasMatch(parts[0]) || !_name.hasMatch(name) || name == '.' || name == '..') return null;
  return GitHubRepo(parts[0], name);
}

bool _isSeparator(String char) => char == '/' || char == r'\';

bool _isAbsolute(String path) =>
    path.startsWith('/') || path.startsWith(r'\') || RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path);

String _join(String dir, String name) =>
    dir.isNotEmpty && _isSeparator(dir[dir.length - 1]) ? '$dir$name' : '$dir/$name';

String _resolve(String base, String path) => _isAbsolute(path) ? path : _join(base, path);

String _trimSeparators(String path) {
  var end = path.length;
  while (end > 1 && _isSeparator(path[end - 1]) && !(end == 3 && path[1] == ':')) {
    end--;
  }
  return path.substring(0, end);
}

String? _parent(String dir) {
  var cut = dir.length - 1;
  while (cut >= 0 && !_isSeparator(dir[cut])) {
    cut--;
  }
  if (cut < 0 || cut == dir.length - 1) return null;
  if (cut == 0 || (cut == 2 && dir[1] == ':')) return dir.substring(0, cut + 1);
  return dir.substring(0, cut);
}

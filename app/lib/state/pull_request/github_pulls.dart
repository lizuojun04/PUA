import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'workspace_git.dart';

final gitHubApi = Uri.parse('https://api.github.com');

enum PullState { open, draft, merged, closed }

enum CheckOutcome { failed, running, cancelled, passed, skipped }

enum ReviewDecision { none, required, approved, changesRequested }

enum MergeState { unknown, ready, conflicts, blocked, behind }

@immutable
class PullCheck {
  const PullCheck({required this.name, required this.outcome, this.url});

  final String name;
  final CheckOutcome outcome;

  final Uri? url;

  @override
  bool operator ==(Object other) =>
      other is PullCheck && other.name == name && other.outcome == outcome && other.url == url;

  @override
  int get hashCode => Object.hash(name, outcome, url);
}

@immutable
class PullRequestStatus {
  const PullRequestStatus({
    required this.repo,
    required this.number,
    required this.title,
    required this.url,
    required this.state,
    required this.head,
    required this.base,
    this.checks = const [],
    this.checksTruncated = false,
    this.review = ReviewDecision.none,
    this.merge = MergeState.unknown,
  });

  final GitHubRepo repo;
  final int number;
  final String title;
  final Uri url;
  final PullState state;

  final String head, base;

  final List<PullCheck> checks;

  final bool checksTruncated;
  final ReviewDecision review;
  final MergeState merge;

  bool get live => state == PullState.open || state == PullState.draft;

  int count(CheckOutcome outcome) => checks.where((check) => check.outcome == outcome).length;

  int get counted => checks.length - count(CheckOutcome.skipped);

  @override
  bool operator ==(Object other) =>
      other is PullRequestStatus &&
      other.repo == repo &&
      other.number == number &&
      other.title == title &&
      other.url == url &&
      other.state == state &&
      other.head == head &&
      other.base == base &&
      listEquals(other.checks, checks) &&
      other.checksTruncated == checksTruncated &&
      other.review == review &&
      other.merge == merge;

  @override
  int get hashCode =>
      Object.hash(repo, number, title, url, state, head, base, Object.hashAll(checks), checksTruncated, review, merge);
}

enum GitHubFailure {
  notFound,

  unauthorized,

  rateLimited,

  unavailable,
}

class GitHubException implements Exception {
  const GitHubException(this.failure, {this.resetAt});

  final GitHubFailure failure;
  final DateTime? resetAt;

  @override
  String toString() => 'GitHubException(${failure.name})';
}

class GitHubPulls {
  GitHubPulls(this._http, {this._token, DateTime Function()? now}) : _now = now ?? DateTime.now;

  final http.Client _http;
  final String? _token;
  final DateTime Function() _now;
  final _cache = <String, ({String etag, Object? body})>{};

  int? remaining;
  DateTime? resetAt;

  bool get signedIn => _token != null;

  Future<PullRequestStatus?> find(WorkspaceGit git) async {
    if (git.pinned case (:final repo, :final number)) {
      try {
        if (await _get(repo, '/pulls/$number') case final Map<String, Object?> pull
            when pull['state'] == 'open' || _isHead(pull, git.sha) || await _carries(repo, pull, git.sha!)) {
          return await _status(repo, pull);
        }
      } on GitHubException catch (error) {
        if (error.failure != GitHubFailure.notFound) rethrow;
      }
    }
    final found = <(GitHubRepo, Map<String, Object?>)>[];
    GitHubException? missing;
    final answered = <GitHubRepo>{};
    final label = '${git.head.owner}:${git.branch}'.toLowerCase();
    Future<void> ask(GitHubRepo base) async {
      try {
        final pulls = _list(
          await _get(base, '/pulls', {
            'head': '${git.head.owner}:${git.branch}',
            'state': 'all',
            'sort': 'updated',
            'direction': 'desc',
            'per_page': '100',
          }),
        );
        for (final pull in pulls.whereType<Map<String, Object?>>()) {
          if ((_field(pull['head'], 'label') as String?)?.toLowerCase() == label) found.add((base, pull));
        }
        answered.add(base);
      } on GitHubException catch (error) {
        if (error.failure != GitHubFailure.notFound) rethrow;
        missing = error;
      }
    }

    int updated(Map<String, Object?> pull) =>
        DateTime.tryParse(pull['updated_at'] as String? ?? '')?.millisecondsSinceEpoch ?? 0;
    final rejected = <Map<String, Object?>>{};
    void newestFirst() => found.sort((a, b) => updated(b.$2) - updated(a.$2));
    Future<PullRequestStatus?> pick() async {
      newestFirst();
      for (var i = 0; i < found.length; i++) {
        final (repo, listed) = found[i];
        if (listed['state'] != 'open') continue;
        final number = listed['number'];
        if (number is! int) throw const GitHubException(GitHubFailure.unavailable);
        final detail = await _get(repo, '/pulls/$number');
        if (detail is! Map<String, Object?> || detail['number'] != number) {
          throw const GitHubException(GitHubFailure.unavailable);
        }
        found[i] = (repo, detail);
        if (detail['state'] == 'open') return _status(repo, detail);
      }
      newestFirst();
      var read = 0;
      for (final (repo, pull) in found.where((f) => !rejected.contains(f.$2))) {
        final carries = _isHead(pull, git.sha) || (read++ < 3 && await _carries(repo, pull, git.sha!));
        if (carries) return _status(repo, pull);
        rejected.add(pull);
      }
      return null;
    }

    for (final base in git.bases) {
      await ask(base);
    }
    if (await pick() case final pull?) return pull;
    if (answered.contains(git.head)) {
      final full = _field(_field(await _get(git.head, ''), 'parent'), 'full_name');
      final names = full is String ? full.split('/') : const <String>[];
      final parent = names.length == 2 ? GitHubRepo(names[0], names[1]) : null;
      if (parent != null && !git.bases.contains(parent)) {
        await ask(parent);
        return pick();
      }
    }
    if (answered.isEmpty && missing != null) throw missing!;
    return null;
  }

  static bool _isHead(Map<String, Object?> pull, String? sha) => sha == null || _field(pull['head'], 'sha') == sha;

  Future<bool> _carries(GitHubRepo repo, Map<String, Object?> pull, String sha) async {
    if (_isHead(pull, sha)) return true;
    final number = pull['number'];
    if (number is! int) return false;
    for (var page = 1; page <= 3; page++) {
      final commits = _list(await _get(repo, '/pulls/$number/commits', {'per_page': '100', 'page': '$page'}));
      if (commits.any((commit) => _field(commit, 'sha') == sha)) return true;
      if (commits.length < 100) break;
    }
    return false;
  }

  Future<PullRequestStatus> _status(GitHubRepo repo, Map<String, Object?> pull) async {
    final number = pull['number'], url = _link(pull['html_url']);
    final head = pull['head'], base = pull['base'];
    if (number is! int || url == null || head is! Map || base is! Map) {
      throw const GitHubException(GitHubFailure.unavailable);
    }
    final state = pull['merged_at'] != null
        ? PullState.merged
        : pull['state'] != 'open'
        ? PullState.closed
        : pull['draft'] == true
        ? PullState.draft
        : PullState.open;
    PullRequestStatus status({
      List<PullCheck> checks = const [],
      bool truncated = false,
      ReviewDecision review = ReviewDecision.none,
      MergeState merge = MergeState.unknown,
    }) => PullRequestStatus(
      repo: repo,
      number: number,
      title: pull['title'] as String? ?? '',
      url: url,
      state: state,
      head: head['ref'] as String? ?? '',
      base: base['ref'] as String? ?? '',
      checks: checks,
      checksTruncated: truncated,
      review: review,
      merge: merge,
    );
    final sha = head['sha'];
    if ((state != PullState.open && state != PullState.draft) || sha is! String) return status();
    final [runs, statuses, reviews] = await Future.wait([
      _get(repo, '/commits/$sha/check-runs', {'per_page': '100'}),
      _get(repo, '/commits/$sha/status', {'per_page': '100'}),
      _get(repo, '/pulls/$number/reviews', {'per_page': '100'}),
    ]);
    final runList = _list(_field(runs, 'check_runs'));
    final total = _field(runs, 'total_count');
    final checks = [
      for (final run in runList.whereType<Map<String, Object?>>())
        PullCheck(
          name: run['name'] as String? ?? '',
          outcome: checkRunOutcome(run['status'] as String?, run['conclusion'] as String?),
          url: _link(run['html_url']) ?? _link(run['details_url']),
        ),
      for (final context in _list(_field(statuses, 'statuses')).whereType<Map<String, Object?>>())
        PullCheck(
          name: context['context'] as String? ?? '',
          outcome: switch (context['state']) {
            'success' => CheckOutcome.passed,
            'failure' || 'error' => CheckOutcome.failed,
            _ => CheckOutcome.running,
          },
          url: _link(context['target_url']),
        ),
    ]..sort((a, b) => a.outcome != b.outcome ? a.outcome.index - b.outcome.index : a.name.compareTo(b.name));
    return status(
      checks: checks,
      truncated: total is int && total > runList.length,
      review: reviewDecisionOf(
        _list(reviews),
        requested: _list(pull['requested_reviewers']).isNotEmpty || _list(pull['requested_teams']).isNotEmpty,
      ),
      merge: switch (pull['mergeable_state']) {
        'clean' || 'has_hooks' || 'unstable' => MergeState.ready,
        'dirty' => MergeState.conflicts,
        'blocked' => MergeState.blocked,
        'behind' => MergeState.behind,
        _ => MergeState.unknown,
      },
    );
  }

  static Object? _field(Object? map, String key) => map is Map ? map[key] : null;

  static Uri? _link(Object? value) {
    final uri = value is String ? Uri.tryParse(value) : null;
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty ? uri : null;
  }

  static List<Object?> _list(Object? value) => value is List ? value : const [];

  Future<Object?> _get(GitHubRepo repo, String path, [Map<String, String>? query]) async {
    var url = gitHubApi.replace(path: '/repos/${repo.owner}/${repo.name}$path', queryParameters: query);
    final key = url.toString();
    final cached = _cache[key];
    for (var hops = 0; ; hops++) {
      final request = http.Request('GET', url)
        ..followRedirects = false
        ..headers.addAll({
          'accept': 'application/vnd.github+json',
          'x-github-api-version': '2022-11-28',
          'user-agent': 'pua',
          if (_token case final token?) 'authorization': 'Bearer $token',
          if (cached != null) 'if-none-match': cached.etag,
        });
      final http.Response response;
      try {
        response = await _http.send(request).then(http.Response.fromStream).timeout(const Duration(seconds: 20));
      } on Object {
        throw const GitHubException(GitHubFailure.unavailable);
      }
      _noteLimit(response.headers);
      final status = response.statusCode;
      if (const {301, 302, 307, 308}.contains(status) && hops < 2) {
        final next = Uri.tryParse(response.headers['location'] ?? '');
        if (next != null && next.origin == gitHubApi.origin) {
          url = next;
          continue;
        }
      }
      if (status == 304 && cached != null) return cached.body;
      if (status == 200) {
        final Object? body;
        try {
          body = jsonDecode(utf8.decode(response.bodyBytes));
        } on FormatException {
          throw const GitHubException(GitHubFailure.unavailable);
        }
        if (response.headers['etag'] case final etag? when etag.isNotEmpty) {
          _cache.remove(key);
          _cache[key] = (etag: etag, body: body);
          if (_cache.length > 64) _cache.remove(_cache.keys.first);
        }
        return body;
      }
      throw _failure(status, response.headers, response.body);
    }
  }

  void _noteLimit(Map<String, String> headers) {
    remaining = int.tryParse(headers['x-ratelimit-remaining'] ?? '') ?? remaining;
    if (int.tryParse(headers['x-ratelimit-reset'] ?? '') case final reset?) {
      resetAt = DateTime.fromMillisecondsSinceEpoch(reset * 1000);
    }
  }

  GitHubException _failure(int status, Map<String, String> headers, String body) {
    if (status == 401) return const GitHubException(GitHubFailure.unauthorized);
    if (status == 404) return const GitHubException(GitHubFailure.notFound);
    if (status == 403 || status == 429) {
      final wait = int.tryParse(headers['retry-after'] ?? '');
      if (wait != null) return GitHubException(GitHubFailure.rateLimited, resetAt: _now().add(Duration(seconds: wait)));
      if (status == 429 || headers['x-ratelimit-remaining'] == '0') {
        return GitHubException(GitHubFailure.rateLimited, resetAt: resetAt);
      }
      if (body.toLowerCase().contains('secondary rate limit')) {
        return GitHubException(GitHubFailure.rateLimited, resetAt: _now().add(const Duration(minutes: 1)));
      }
      return const GitHubException(GitHubFailure.notFound);
    }
    return const GitHubException(GitHubFailure.unavailable);
  }
}

CheckOutcome checkRunOutcome(String? status, String? conclusion) {
  if (status != 'completed') return CheckOutcome.running;
  return switch (conclusion) {
    'success' => CheckOutcome.passed,
    'skipped' || 'neutral' => CheckOutcome.skipped,
    'cancelled' => CheckOutcome.cancelled,
    'failure' || 'timed_out' || 'action_required' || 'startup_failure' => CheckOutcome.failed,
    _ => CheckOutcome.running,
  };
}

ReviewDecision reviewDecisionOf(List<Object?> reviews, {required bool requested}) {
  final latest = <Object, String>{};
  for (final review in reviews.whereType<Map<String, Object?>>()) {
    final user = review['user'];
    final who = user is Map ? user['id'] ?? user['login'] : null;
    final state = review['state'];
    if (who == null || state is! String) continue;
    if (const {'APPROVED', 'CHANGES_REQUESTED', 'DISMISSED'}.contains(state)) latest[who] = state;
  }
  if (latest.containsValue('CHANGES_REQUESTED')) return ReviewDecision.changesRequested;
  if (latest.containsValue('APPROVED')) return ReviewDecision.approved;
  return requested ? ReviewDecision.required : ReviewDecision.none;
}

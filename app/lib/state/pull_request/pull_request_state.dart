import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../connection_state.dart';
import '../sessions_state.dart';
import '../workshop_account_state.dart';
import 'github_pulls.dart';
import 'workspace_git.dart';

export 'github_pulls.dart';
export 'workspace_git.dart' show GitHubRepo, WorkspaceGit;

const pullRequestAccountKey = 'github.pulls.account.v1';

final pullRequestAccountProvider = NotifierProvider<WorkshopAccountController, WorkshopAccountState>(
  () => WorkshopAccountController(storageKey: pullRequestAccountKey, scope: 'repo'),
);

final gitHubHttpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

final gitHubPullsProvider = Provider<GitHubPulls>((ref) {
  final token = ref.watch(pullRequestAccountProvider.select((s) => s.credential?.token));
  return GitHubPulls(ref.watch(gitHubHttpClientProvider), token: token);
});

const _signedInEvery = Duration(minutes: 1);
const _anonymousEvery = Duration(minutes: 5);

const _settledEvery = Duration(minutes: 5);

class PullRequestLookup {
  const PullRequestLookup({this.git, this.pull, this.failure, this.resetAt, this.checking = false});

  final WorkspaceGit? git;

  final PullRequestStatus? pull;

  final GitHubFailure? failure;
  final DateTime? resetAt;

  final bool checking;

  PullRequestLookup checkingAgain() =>
      PullRequestLookup(git: git, pull: pull, failure: failure, resetAt: resetAt, checking: true);
}

class PullRequestController extends Notifier<PullRequestLookup> {
  PullRequestController(this.sessionId);

  final String sessionId;

  Timer? _timer;

  int _generation = 0;
  Future<void>? _reading;
  bool _again = false;

  DshClient? _client;
  String? _cwd;
  PullRequestLookup? _kept;

  void _show(PullRequestLookup lookup) => state = _kept = lookup;

  @override
  PullRequestLookup build() {
    final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
    final cwd = ref.watch(sessionsProvider.select((s) => _summary(s.value)?.cwd));
    ref.watch(gitHubPullsProvider);
    final restoring = ref.watch(pullRequestAccountProvider.select((s) => s.phase == WorkshopAccountPhase.restoring));
    ref.listen(sessionsProvider.select((s) => _summary(s.value)?.running ?? false), (was, now) {
      if (was == true && !now) unawaited(refresh());
    });
    final generation = ++_generation;
    _timer?.cancel();
    final lifecycle = AppLifecycleListener(onResume: () => unawaited(refresh()));
    final links = client?.mux.states.listen((link) {
      if (link == DshConnectionState.connected) unawaited(refresh());
    });
    ref.onDispose(() {
      lifecycle.dispose();
      unawaited(links?.cancel());
      _timer?.cancel();
      _generation++;
    });
    final same = identical(client, _client) && cwd == _cwd;
    _client = client;
    _cwd = cwd;
    if (client == null || cwd == null || cwd.isEmpty) return _kept = const PullRequestLookup();
    final shown = (same ? _kept?.checkingAgain() : null) ?? const PullRequestLookup(checking: true);
    if (restoring) return _kept = shown;
    scheduleMicrotask(() {
      if (generation == _generation) unawaited(refresh());
    });
    return _kept = shown;
  }

  SessionSummary? _summary(List<SessionSummary>? sessions) =>
      sessions?.where((session) => session.sessionId == sessionId).firstOrNull;

  Future<void> refresh() async {
    if (!ref.mounted) return;
    if (_reading case final reading?) {
      _again = true;
      return reading;
    }
    final reading = _read().whenComplete(() => _reading = null);
    _reading = reading;
    await reading;
    if (_again && ref.mounted) {
      _again = false;
      await refresh();
    }
  }

  Future<void> _read() async {
    final generation = _generation;
    final client = _client, cwd = _cwd;
    if (client == null || cwd == null || cwd.isEmpty || client.mux.state != DshConnectionState.connected) return;
    if (ref.read(pullRequestAccountProvider).phase == WorkshopAccountPhase.restoring) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    _timer?.cancel();
    final pulls = ref.read(gitHubPullsProvider);
    _show(state.checkingAgain());
    bool stale() => !ref.mounted || generation != _generation;
    final WorkspaceGit? git;
    try {
      git = await readWorkspaceGit(workspaceFileReader(client, sessionId), cwd);
    } on Object {
      if (stale()) return;
      _show(PullRequestLookup(git: state.git, pull: state.pull, failure: state.failure, resetAt: state.resetAt));
      _schedule(pulls);
      return;
    }
    if (stale()) return;
    if (git == null) {
      _show(const PullRequestLookup());
      _schedule(pulls);
      return;
    }
    final same = git.sameBranchAs(state.git);
    try {
      final pull = await pulls.find(git);
      if (stale()) return;
      _show(PullRequestLookup(git: git, pull: pull));
    } on GitHubException catch (error) {
      if (stale()) return;
      if (error.failure == GitHubFailure.unauthorized) {
        unawaited(ref.read(pullRequestAccountProvider.notifier).markInvalid());
      }
      _show(
        PullRequestLookup(
          git: git,
          pull: same && (error.failure == GitHubFailure.rateLimited || error.failure == GitHubFailure.unavailable)
              ? state.pull
              : null,
          failure: error.failure,
          resetAt: error.resetAt ?? pulls.resetAt,
        ),
      );
    }
    _schedule(pulls);
  }

  void _schedule(GitHubPulls pulls) {
    var wait = state.git == null || state.pull?.live == false
        ? _settledEvery
        : pulls.signedIn
        ? _signedInEvery
        : _anonymousEvery;
    final reset = state.resetAt ?? pulls.resetAt;
    if ((state.failure == GitHubFailure.rateLimited || (pulls.remaining ?? 60) < 10) && reset != null) {
      final untilReset = reset.difference(DateTime.now()) + const Duration(seconds: 5);
      if (untilReset > wait) wait = untilReset;
    }
    _timer?.cancel();
    _timer = Timer(wait, () => unawaited(refresh()));
  }
}

final pullRequestProvider = NotifierProvider.autoDispose.family<PullRequestController, PullRequestLookup, String>(
  PullRequestController.new,
);

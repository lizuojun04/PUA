import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../remote/secret_store.dart' show SecretStore;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../workshop/github_device_flow.dart';
import '../workshop/workshop_models.dart';
import 'workshop_dependencies.dart';

enum WorkshopAccountPhase { restoring, signedOut, awaitingCode, signedIn }

enum WorkshopAccountError { expired, denied, network, unconfigured }

class WorkshopAccountCredential {
  const WorkshopAccountCredential(this.token);
  final String token;
  @override
  String toString() => 'WorkshopAccountCredential(redacted)';
}

class WorkshopAccountState {
  const WorkshopAccountState({required this.phase, this.userCode, this.verificationUri,
    this.expiresAt, this.id, this.login, this.credential, this.error});
  final WorkshopAccountPhase phase;
  final String? userCode;
  final Uri? verificationUri;
  final DateTime? expiresAt;
  final int? id;
  final String? login;
  final WorkshopAccountCredential? credential;
  final WorkshopAccountError? error;
}

const workshopAccountKey = 'workshop.github.account.v1';

class _SecureAccountStore implements SecretStore {
  const _SecureAccountStore();
  static const _storage = FlutterSecureStorage();
  @override
  Future<String?> read(String key) => _storage.read(key: key);
  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);
  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

final workshopAccountStoreProvider = Provider<SecretStore>((ref) => const _SecureAccountStore());

final workshopGitHubProvider = Provider<GitHubDeviceFlow>((ref) {
  final flow = GitHubDeviceFlow(ref.watch(workshopHttpFactoryProvider));
  ref.onDispose(flow.close);
  return flow;
});

final workshopAccountWaitProvider = Provider<Future<void> Function(Duration)>(
  (ref) => (interval) => Future<void>.delayed(interval),
);

class WorkshopAccountController extends Notifier<WorkshopAccountState> {
  WorkshopAccountController({this.storageKey = workshopAccountKey, this.scope = ''});

  final String storageKey, scope;

  int _attempt = 0;

  static const _signedOut = WorkshopAccountState(phase: WorkshopAccountPhase.signedOut);

  Future<void>? _restoring;
  Future<void> get ready => _restoring ?? Future<void>.value();

  @override
  WorkshopAccountState build() {
    _restoring = _restore(ref.read(workshopAccountStoreProvider), _attempt);
    return const WorkshopAccountState(phase: WorkshopAccountPhase.restoring);
  }

  SecretStore get _store => ref.read(workshopAccountStoreProvider);
  bool _live(int attempt) => ref.mounted && attempt == _attempt;

  Future<void> _stored = Future<void>.value();
  Future<void> _inOrder(Future<void> Function() change) {
    final done = _stored.then((_) => change());
    _stored = done.catchError((Object _) {});
    return done;
  }

  Future<void> _restore(SecretStore store, int attempt) async {
    var next = _signedOut;
    try {
      final saved = jsonDecode(await store.read(storageKey) ?? 'null');
      if (saved case {'token': final String token, 'id': final int id, 'login': final String login}
          when RegExp(r'^[A-Za-z0-9_]{1,255}$').hasMatch(token) && id > 0) {
        next = WorkshopAccountState(phase: WorkshopAccountPhase.signedIn, id: id, login: login,
          credential: WorkshopAccountCredential(token));
      }
    } on Object catch (_) {}
    if (_live(attempt)) state = next;
  }

  Future<void> startSignIn() async {
    if (state.phase == WorkshopAccountPhase.signedIn || state.phase == WorkshopAccountPhase.awaitingCode) return;
    final attempt = ++_attempt;
    state = _signedOut;
    final github = ref.read(workshopGitHubProvider);
    final wait = ref.read(workshopAccountWaitProvider);
    final store = _store;
    try {
      final client = await ref.read(workshopClientProvider.future);
      final clientId = (await client.capabilities()).account.clientId;
      if (!_live(attempt)) return;
      if (clientId == null) workshopInvalid('workshop_account_unconfigured');
      final code = await github.requestCode(clientId, scope: scope);
      if (!_live(attempt)) return;
      state = WorkshopAccountState(phase: WorkshopAccountPhase.awaitingCode, userCode: code.userCode,
        verificationUri: code.verificationUri, expiresAt: DateTime.now().add(code.expiresIn));
      var interval = code.interval;
      while (true) {
        await wait(interval);
        if (!_live(attempt)) return;
        final poll = await github.pollToken(clientId, code);
        if (!_live(attempt)) return;
        switch (poll.status) {
          case GitHubPollStatus.pending:
            continue;
          case GitHubPollStatus.slowDown:
            interval += const Duration(seconds: 5);
            continue;
          case GitHubPollStatus.expired || GitHubPollStatus.denied:
            state = WorkshopAccountState(phase: WorkshopAccountPhase.signedOut,
              error: poll.status == GitHubPollStatus.expired ? WorkshopAccountError.expired : WorkshopAccountError.denied);
            return;
          case GitHubPollStatus.token:
            final token = poll.token!;
            final user = await github.user(token);
            if (!_live(attempt)) return;
            await _inOrder(() async {
              try {
                await store.write(storageKey, jsonEncode({'token': token, 'id': user.id, 'login': user.login}));
              } on Object catch (_) {}
              if (!_live(attempt)) {
                try {
                  await store.delete(storageKey);
                } on Object catch (_) {}
              }
            });
            if (!_live(attempt)) return;
            state = WorkshopAccountState(phase: WorkshopAccountPhase.signedIn, id: user.id, login: user.login,
              credential: WorkshopAccountCredential(token));
            return;
        }
      }
    } on Object catch (error) {
      if (!_live(attempt)) return;
      final code = error is WorkshopException ? error.code : null;
      state = WorkshopAccountState(phase: WorkshopAccountPhase.signedOut,
        error: code == 'workshop_account_unconfigured' || code == 'workshop_unconfigured'
            ? WorkshopAccountError.unconfigured : WorkshopAccountError.network);
    }
  }

  void cancelSignIn() {
    if (!ref.mounted || state.phase == WorkshopAccountPhase.restoring || state.phase == WorkshopAccountPhase.signedIn) return;
    _attempt++;
    state = _signedOut;
  }

  Future<void> signOut() async {
    _attempt++;
    final store = _store;
    await _inOrder(() => store.delete(storageKey));
    if (ref.mounted) state = _signedOut;
  }

  Future<void> markInvalid() async {
    if (state.phase != WorkshopAccountPhase.signedIn) return;
    _attempt++;
    state = _signedOut;
    final store = _store;
    try {
      await _inOrder(() => store.delete(storageKey));
    } on Object catch (_) {}
  }
}

final workshopAccountProvider = NotifierProvider<WorkshopAccountController, WorkshopAccountState>(
  WorkshopAccountController.new,
);

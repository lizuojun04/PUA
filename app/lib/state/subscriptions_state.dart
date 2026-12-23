import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'android_features.dart';
import 'connection_state.dart';
import 'engine_error_text.dart';
import 'models_state.dart';
import 'providers_state.dart';
import 'read_list_epoch.dart';
import 'read_list_identity.dart' show readListLiveConnectionProvider;

export 'package:dsh_client/dsh_client.dart' show LoginPhase, LoginStep, Subscription, SubscriptionStatus;

String subscriptionLabel(Subscription s) => switch (s) {
  Subscription.chatgpt || Subscription.chatgptOfficial => 'ChatGPT',
  Subscription.claude => 'Claude',
};

String describeLoginError(Object error) {
  if (error is DshRemoteException) {
    final code = error.code;
    if (code == 'gateway/method-not-found' || code == 'gateway/not-found') {
      return appL10n.stateSubscriptionUnsupported;
    }
    if (error.isGatewayError) {
      final reason = engineErrorReason(error);
      if (reason != null) return reason;
    }
    if (error.message.contains('could not reach') || error.message.contains('fetch failed')) {
      return appL10n.stateSubscriptionUnreachable;
    }
    return appL10n.stateSubscriptionSignInFailed;
  }
  if (error is DshTransportException || error is TimeoutException) return appL10n.stateSubscriptionTimeout;
  if (error is DshCarrierLostException || error is DshClosedException) return appL10n.stateSubscriptionDisconnected;
  return describeProviderError(error);
}

abstract class SubscriptionBackend {
  Future<List<SubscriptionStatus>> list();

  Future<String> begin(Subscription subscription, {bool newAccount = false});

  Future<LoginStep> poll(String attemptId);

  Future<void> answer(String attemptId, String value);

  Future<void> cancel(String attemptId);

  Future<void> signOut(Subscription subscription);
}

class ClientSubscriptionBackend implements SubscriptionBackend {
  ClientSubscriptionBackend(this.client);

  final DshClient client;

  @override
  Future<List<SubscriptionStatus>> list() => client.subscriptions();

  @override
  Future<String> begin(Subscription subscription, {bool newAccount = false}) =>
      client.beginLogin(subscription, newAccount: newAccount);

  @override
  Future<LoginStep> poll(String attemptId) => client.pollLogin(attemptId);

  @override
  Future<void> answer(String attemptId, String value) => client.answerLogin(attemptId, value);

  @override
  Future<void> cancel(String attemptId) => client.cancelLogin(attemptId);

  @override
  Future<void> signOut(Subscription subscription) => client.signOut(subscription);
}

final subscriptionBackendProvider = Provider<SubscriptionBackend?>((ref) {
  final conn = ref.watch(activeConnectionProvider).value;
  return conn == null ? null : ClientSubscriptionBackend(conn.client);
});

class SubscriptionsSnapshot {
  const SubscriptionsSnapshot({required this.available, this.statuses = const []});

  final bool available;

  final List<SubscriptionStatus> statuses;

  SubscriptionStatus? of(Subscription s) {
    for (final status in statuses) {
      if (status.subscription == s) return status;
    }
    return null;
  }
}

final subscriptionsProvider = FutureProvider.autoDispose<SubscriptionsSnapshot?>((ref) async {
  final backend = ref.watch(subscriptionBackendProvider);
  if (backend == null) return null;
  final changes = ref.watch(providerBackendProvider)?.changes;
  final sub = changes?.listen((_) => ref.invalidateSelf());
  ref.onDispose(() => unawaited(sub?.cancel()));
  try {
    return SubscriptionsSnapshot(available: true, statuses: await backend.list());
  } catch (_) {
    return const SubscriptionsSnapshot(available: false);
  }
});

final officialChatGptStatusProvider = Provider.autoDispose<SubscriptionStatus?>((ref) {
  if (ref.watch(readListLiveConnectionProvider)?.isLocal != true ||
      ref.watch(operatingSystemProvider) != 'android') {
    return null;
  }
  final subscriptions = ref.watch(subscriptionsProvider);
  final snapshot = subscriptions.value;
  if (subscriptions.isReloading || snapshot == null || !snapshot.available) return null;
  return snapshot.of(Subscription.chatgptOfficial);
});

final subscriptionUsageProvider = FutureProvider.autoDispose.family<SubscriptionUsage?, Subscription>((
  ref,
  subscription,
) async {
  final active = ref.watch(activeConnectionProvider);
  final connection = active.isLoading || active.hasError ? null : active.value;
  if (connection == null) return null;
  ref.watch(readListCredentialEpochProvider);
  return connection.client.subscriptionUsage(subscription);
});

void refreshAfterSubscriptionChange(WidgetRef ref) {
  ref.read(readListCredentialEpochProvider.notifier).advance();
  ref.invalidate(subscriptionsProvider);
  ref.invalidate(customProvidersProvider);
  ref.invalidate(modelCatalogProvider);
}

final subscriptionProfileProvider = FutureProvider.autoDispose.family<ProviderProfile?, Subscription>((
  ref,
  subscription,
) async {
  final backend = ref.watch(providerBackendProvider);
  if (backend == null) return null;
  final sub = backend.changes.listen((_) => ref.invalidateSelf());
  ref.onDispose(() => unawaited(sub.cancel()));
  final settings = await backend.read();
  return settings?.byRoute(subscription.wire);
});

class LoginSession extends ChangeNotifier {
  LoginSession(this.backend, this.subscription, {this.newAccount = false, this.interval = const Duration(seconds: 1)});

  final SubscriptionBackend backend;
  final Subscription subscription;
  final bool newAccount;
  final Duration interval;

  LoginStep _step = const LoginStep(phase: LoginPhase.starting);
  LoginStep get step => _step;

  String? _attemptId;
  Timer? _timer;
  bool _closed = false;
  bool _answering = false;
  int _misses = 0;

  bool get answering => _answering;

  static const maxMisses = 3;

  void _set(LoginStep step) {
    if (_closed) return;
    _step = step;
    notifyListeners();
  }

  Future<void> start() async {
    _timer?.cancel();
    final previous = _attemptId;
    _attemptId = null;
    _misses = 0;
    if (previous != null) unawaited(backend.cancel(previous).catchError((_) {}));
    _set(const LoginStep(phase: LoginPhase.starting));
    try {
      final id = await backend.begin(subscription, newAccount: newAccount);
      if (_closed) {
        unawaited(backend.cancel(id).catchError((_) {}));
        return;
      }
      _attemptId = id;
    } catch (error) {
      _set(LoginStep(phase: LoginPhase.failed, error: describeLoginError(error)));
      return;
    }
    await _poll();
  }

  Future<void> _poll() async {
    final id = _attemptId;
    if (_closed || id == null) return;
    try {
      final next = await backend.poll(id);
      if (_closed || id != _attemptId) return;
      _misses = 0;
      if (next.phase.finished) _attemptId = null;
      _set(next);
      if (next.phase.finished) return;
    } catch (error) {
      if (_closed || id != _attemptId) return;
      if (++_misses >= maxMisses) {
        _set(LoginStep(phase: LoginPhase.failed, error: describeLoginError(error)));
        return;
      }
    }
    _timer?.cancel();
    _timer = Timer(interval, () => unawaited(_poll()));
  }

  Future<void> answer(String value) async {
    final id = _attemptId;
    if (id == null || _answering) return;
    _answering = true;
    notifyListeners();
    try {
      await backend.answer(id, value);
    } catch (error) {
      _answering = false;
      _set(LoginStep(phase: LoginPhase.failed, error: describeLoginError(error)));
      return;
    }
    _answering = false;
    if (_closed) return;
    notifyListeners();
    _timer?.cancel();
    await _poll();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    final id = _attemptId;
    if (id != null) unawaited(backend.cancel(id).catchError((_) {}));
  }

  @override
  void dispose() {
    close();
    super.dispose();
  }
}

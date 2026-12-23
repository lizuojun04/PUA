library;

import 'json.dart';
import 'session_api.dart';

enum Subscription {
  chatgpt('openai-codex'),
  claude('anthropic'),
  chatgptOfficial('openai-siwc');

  const Subscription(this.wire);

  final String wire;

  static Subscription? fromWire(String? wire) {
    for (final s in values) {
      if (s.wire == wire) return s;
    }
    return null;
  }
}

class SubscriptionStatus {
  const SubscriptionStatus({
    required this.subscription,
    required this.signedIn,
    this.account,
    this.planEnabled,
    this.reconnectAvailable = false,
    this.signOutPending = false,
  });

  factory SubscriptionStatus.fromJson(Subscription subscription, Map<String, Object?> json) => SubscriptionStatus(
    subscription: subscription,
    signedIn: json['signedIn'] == true,
    account: asString(json['account']),
    planEnabled: switch (json['planEnabled']) {
      final bool value => value,
      _ => null,
    },
    reconnectAvailable: json['reconnectAvailable'] == true,
    signOutPending: json['signOutPending'] == true,
  );

  final Subscription subscription;
  final bool signedIn;

  final String? account;

  final bool? planEnabled;

  final bool reconnectAvailable;

  final bool signOutPending;
}

class SubscriptionUsageWindow {
  const SubscriptionUsageWindow({required this.id, required this.usedPercent, this.resetAt, this.windowSeconds});
  final String id;
  final double usedPercent;
  final DateTime? resetAt;
  final int? windowSeconds;
}

enum SubscriptionUsageStatus { ok, unsupported, notSignedIn, unavailable }

class SubscriptionUsage {
  const SubscriptionUsage({required this.status, this.windows = const [], this.plan, this.reason});

  factory SubscriptionUsage.fromJson(Subscription provider, Object? value) {
    final json = asMap(value);
    if (json == null || json['provider'] != provider.wire) {
      throw const FormatException('appAuth/usage: invalid provider');
    }
    final status = switch (json['status']) {
      'ok' => SubscriptionUsageStatus.ok,
      'unsupported' => SubscriptionUsageStatus.unsupported,
      'not_signed_in' => SubscriptionUsageStatus.notSignedIn,
      'unavailable' => SubscriptionUsageStatus.unavailable,
      _ => throw const FormatException('appAuth/usage: invalid status'),
    };
    final windows = <SubscriptionUsageWindow>[];
    if (status == SubscriptionUsageStatus.ok) {
      final entries = json['windows'];
      if (entries is! List || entries.isEmpty) throw const FormatException('appAuth/usage: no windows');
      for (final entry in entries) {
        final map = asMap(entry);
        final id = asString(map?['id']);
        final percent = map?['usedPercent'];
        if (id == null || id.isEmpty || percent is! num || !percent.isFinite || percent < 0 || percent > 100) {
          throw const FormatException('appAuth/usage: invalid window');
        }
        final reset = asString(map?['resetAt']);
        final seconds = map?['windowSeconds'];
        windows.add(
          SubscriptionUsageWindow(
            id: id,
            usedPercent: percent.toDouble(),
            resetAt: reset == null ? null : DateTime.tryParse(reset),
            windowSeconds: seconds is int && seconds > 0 ? seconds : null,
          ),
        );
      }
    }
    return SubscriptionUsage(
      status: status,
      windows: windows,
      plan: asString(json['plan']),
      reason: asString(json['reason']),
    );
  }

  final SubscriptionUsageStatus status;
  final List<SubscriptionUsageWindow> windows;
  final String? plan;
  final String? reason;
}

enum LoginPhase {
  starting,

  open,

  device,

  prompt,
  done,
  failed,
  cancelled;

  static LoginPhase fromWire(String? wire) {
    for (final p in values) {
      if (p.name == wire) return p;
    }
    return LoginPhase.failed;
  }

  bool get finished => this == done || this == failed || this == cancelled;
}

class LoginStep {
  const LoginStep({required this.phase, this.url, this.userCode, this.message, this.placeholder, this.error});

  factory LoginStep.fromJson(Map<String, Object?> json) => LoginStep(
    phase: LoginPhase.fromWire(asString(json['phase'])),
    url: asString(json['url']),
    userCode: asString(json['userCode']),
    message: asString(json['message']),
    placeholder: asString(json['placeholder']),
    error: asString(json['error']),
  );

  final LoginPhase phase;
  final String? url;
  final String? userCode;
  final String? message;
  final String? placeholder;
  final String? error;
}

extension DshSubscriptions on DshClient {
  Future<SubscriptionUsage> subscriptionUsage(Subscription subscription) async =>
      SubscriptionUsage.fromJson(subscription, await rpc.call('appAuth/usage', {'provider': subscription.wire}));

  Future<List<SubscriptionStatus>> subscriptions() async {
    final result = asMap(await rpc.call('appAuth/list')) ?? const {};
    return [
      for (final entry in asListOrEmpty(result['providers']))
        if (asMap(entry) case final map?)
          if (Subscription.fromWire(asString(map['id'])) case final s?) SubscriptionStatus.fromJson(s, map),
    ];
  }

  Future<String> beginLogin(Subscription subscription, {bool newAccount = false}) async {
    final result = await rpc.call('appAuth/begin', {'provider': subscription.wire, if (newAccount) 'newAccount': true});
    final id = asString(asMap(result)?['attemptId']);
    if (id == null) throw const FormatException('appAuth/begin: no attemptId');
    return id;
  }

  Future<LoginStep> pollLogin(String attemptId) async =>
      LoginStep.fromJson(asMap(await rpc.call('appAuth/poll', {'attemptId': attemptId})) ?? const {});

  Future<void> answerLogin(String attemptId, String value) =>
      rpc.call('appAuth/answer', {'attemptId': attemptId, 'value': value});

  Future<void> cancelLogin(String attemptId) => rpc.call('appAuth/cancel', {'attemptId': attemptId});

  Future<void> signOut(Subscription subscription) => rpc.call('appAuth/signOut', {'provider': subscription.wire});
}

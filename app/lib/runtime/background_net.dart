import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';
import '../state/chat_state.dart';
import '../state/connection_state.dart';
import '../state/sessions_state.dart';
import 'runtime_bridge.dart';
import 'runtime_state.dart';

enum BackgroundNetReason {
  blocked,

  failures,

  intro;

  String get text => switch (this) {
    blocked || failures => appL10n.stateBackgroundRestricted,
    intro => appL10n.stateBackgroundFinish,
  };
}

abstract final class BackgroundNetPolicy {
  static const maxShows = 2;

  static const strictVendors = {'vivo', 'xiaomi', 'huawei', 'honor', 'oppo'};

  static BackgroundNetReason? onReturn({
    required DateTime since,
    required bool? exempt,
    required Map<BackgroundNetReason, int> shown,
    DateTime? blockedAt,
    bool Function()? transportFailed,
  }) {
    if (exempt != false) return null;
    final reason = blockedAt != null && !blockedAt.isBefore(since)
        ? BackgroundNetReason.blocked
        : (transportFailed?.call() ?? false)
        ? BackgroundNetReason.failures
        : null;
    if (reason == null || (shown[reason] ?? 0) >= maxShows) return null;
    return reason;
  }

  static bool transportFailedIn(Iterable<SessionLogEvent> events, DateTime since, DateTime until) {
    for (final event in events.toList().reversed) {
      if (event.time.isBefore(since)) return false;
      if (event.time.isAfter(until)) continue;
      if (event is LlmRetryEvent && event.failure?.code == 'TRANSPORT') return true;
    }
    return false;
  }

  static bool introDue({
    required bool introduced,
    required String? vendor,
    required bool? exempt,
    required Map<BackgroundNetReason, int> shown,
  }) => !introduced && strictVendors.contains(vendor) && exempt == false && shown.values.every((n) => n == 0);
}

class BackgroundNetController extends Notifier<BackgroundNetReason?> {
  static const _shownKey = 'background_net.shown.';
  static const _introKey = 'background_net.intro';

  final Map<BackgroundNetReason, int> _shown = {};
  bool _introduced = false;
  Future<void>? _loading;
  DateTime? _since;
  bool _visible = true;
  final Set<String> _running = {};
  StreamSubscription<HostEvent>? _events;

  RuntimeBridge get _bridge => ref.read(runtimeBridgeProvider);

  @override
  BackgroundNetReason? build() {
    _loading ??= _load();
    ref.listen(localHostEventsProvider, (_, next) => _follow(next), fireImmediately: true);
    ref.onDispose(() => unawaited(_events?.cancel()));
    return null;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final reason in BackgroundNetReason.values) {
        _shown[reason] = prefs.getInt('$_shownKey${reason.name}') ?? 0;
      }
      _introduced = prefs.getBool(_introKey) ?? false;
    } catch (_) {
    }
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final MapEntry(:key, :value) in _shown.entries) {
        await prefs.setInt('$_shownKey${key.name}', value);
      }
      await prefs.setBool(_introKey, _introduced);
    } catch (_) {}
  }

  void _follow(Stream<HostEvent>? events) {
    unawaited(_events?.cancel());
    _events = null;
    _running.clear();
    if (events == null) return;
    _events = events.listen((event) {
      if (event is! SessionStatusEvent) return;
      if (event.running) {
        _running.add(event.sessionId);
      } else if (_running.remove(event.sessionId)) {
        unawaited(_onTurnEnded());
      }
    });
  }

  void setVisible(bool visible) {
    if (visible == _visible) return;
    _visible = visible;
    if (!visible) {
      _since = DateTime.now();
      return;
    }
    final since = _since;
    _since = null;
    if (since != null) unawaited(_onReturn(since));
  }

  Future<bool?> _exempt() async {
    final exempt = await _bridge.batteryExempt();
    if (exempt == true && _shown.values.any((n) => n > 0)) {
      _shown.updateAll((_, _) => 0);
      unawaited(_save());
    }
    return exempt;
  }

  Future<void> _onReturn(DateTime since) async {
    await _loading;
    final now = DateTime.now();
    final status = ref.read(localRuntimeProvider).status;
    final reason = BackgroundNetPolicy.onReturn(
      since: since,
      exempt: await _exempt(),
      shown: _shown,
      blockedAt: status.networkBlockedAt,
      transportFailed: () => _transportFailed(since, now),
    );
    if (reason == null || !ref.mounted || !_visible) return;
    _show(reason);
  }

  bool _transportFailed(DateTime since, DateTime until) {
    final connection = ref.read(activeConnectionProvider).value;
    final sessionId = ref.read(currentSessionProvider);
    if (connection == null || !connection.isLocal || sessionId == null) return false;
    if (!ref.exists(chatProvider(sessionId))) return false;
    return BackgroundNetPolicy.transportFailedIn(ref.read(chatProvider(sessionId).notifier).events, since, until);
  }

  Future<void> _onTurnEnded() async {
    await _loading;
    if (_introduced || !_visible || state != null) return;
    final vendor = (await ref.read(backgroundSettingsProvider.future))?.vendor;
    final due = BackgroundNetPolicy.introDue(
      introduced: _introduced,
      vendor: vendor,
      exempt: await _exempt(),
      shown: _shown,
    );
    if (!due || !ref.mounted || !_visible) return;
    _show(BackgroundNetReason.intro);
  }

  void _show(BackgroundNetReason reason) {
    _shown[reason] = (_shown[reason] ?? 0) + 1;
    _introduced = true;
    unawaited(_save());
    state = reason;
  }

  void dismiss() => state = null;
}

final localHostEventsProvider = Provider<Stream<HostEvent>?>(
  (ref) => ref.watch(localConnectionProvider.select((c) => c.value?.client))?.hostEvents,
);

final backgroundSettingsProvider = FutureProvider<BackgroundSettingsInfo?>(
  (ref) => ref.watch(runtimeBridgeProvider).backgroundSettings(),
);

final backgroundNetProvider = NotifierProvider<BackgroundNetController, BackgroundNetReason?>(
  BackgroundNetController.new,
);

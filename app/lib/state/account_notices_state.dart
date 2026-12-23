import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'app_info.dart';
import 'connection_state.dart' show activeConnectionProvider;

AccountNotificationClientMetadata _metadata() => AccountNotificationClientMetadata(
  version: AppInfo.version.split('+').first,
  locale: AppLocale.current.toLanguageTag(),
  timezoneOffsetSeconds: DateTime.now().timeZoneOffset.inSeconds,
);

class AccountNoticesController extends Notifier<List<AccountNotification>> {
  Timer? _next;

  final _shown = <String>{};

  final _gone = <String>{};

  DshClient? _client;

  @override
  List<AccountNotification> build() {
    _client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
    ref.onDispose(() => _next?.cancel());
    final client = _client;
    if (client != null) unawaited(_fetch(client));
    return const [];
  }

  Future<void> _fetch(DshClient client) async {
    _next?.cancel();
    var wait = const Duration(minutes: 10);
    try {
      final batch = await client.getAccountNotifications(client: _metadata());
      if (!identical(client, _client)) return;
      if (batch == null) {
        state = const [];
        return;
      }
      wait = Duration(seconds: batch.nextPollAfterSeconds.clamp(60, 6 * 3600).round());
      final now = DateTime.now();
      state = [
        for (final notice in batch.notifications)
          if (!_gone.contains(notice.id) && (DateTime.tryParse(notice.displayUntil ?? '')?.isAfter(now) ?? true))
            notice,
      ];
    } catch (_) {
    }
    if (identical(client, _client)) _next = Timer(wait, () => unawaited(_fetch(client)));
  }

  void _report(String id, AccountNotificationEvent event) {
    final client = _client;
    if (client == null) return;
    unawaited(client.reportAccountNotificationEvent(id, event, client: _metadata()).then((_) {}, onError: (_) {}));
  }

  void displayed(String id) {
    if (_shown.add(id)) _report(id, AccountNotificationEvent.displayed);
  }

  void acted(String id) {
    _report(id, AccountNotificationEvent.ctaClicked);
    _drop(id);
  }

  void dismissed(String id) {
    _report(id, AccountNotificationEvent.dismissed);
    _drop(id);
  }

  void _drop(String id) {
    _gone.add(id);
    state = [
      for (final notice in state)
        if (notice.id != id) notice,
    ];
  }
}

final accountNoticesProvider = NotifierProvider<AccountNoticesController, List<AccountNotification>>(
  AccountNoticesController.new,
);

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'agent_mcp_access.dart';
import 'mobile_runtime.dart';

typedef InstalledConnector = ({bool enabled, ConnectorAccount? account});
typedef ConnectorMap = Map<String, InstalledConnector>;

final mobileConnectorsProvider = AsyncNotifierProvider.autoDispose<MobileConnectors, ConnectorMap>(
  MobileConnectors.new,
  retry: (_, _) => null,
);

class MobileConnectors extends AsyncNotifier<ConnectorMap> {
  Timer? _poll;
  final _started = <String, String>{};
  final _opened = <String>{};
  final _busy = <String>{};
  late MobileRuntime _service;

  bool busy(String id) => _busy.contains(id);
  bool mine(String id) => _started.containsKey(id);

  @override
  Future<ConnectorMap> build() async {
    _service = ref.watch(applicationRuntimeProvider)!;
    ref.onDispose(() => _poll?.cancel());
    return _read(await _service.request('connectors', {'op': 'list'}));
  }

  ConnectorMap _read(Map<String, dynamic> response) {
    final next = <String, InstalledConnector>{};
    if (!ref.mounted) return next;
    var pending = false;
    for (final row in response['installed'] as List? ?? const []) {
      final id = row['id'] as String;
      final account = row['account'] == null ? null : ConnectorAccount.fromJson(row['account']);
      next[id] = (enabled: row['enabled'] == true, account: account);
      final op = account?.operationId;
      pending |= op != null || const ['checking', 'connecting'].contains(account?.display['phase']);
      if (op != null && _started[id] == op) {
        final uri = Uri.tryParse(account?.authorizationUrl ?? '');
        if (uri != null && const ['https', 'http'].contains(uri.scheme) && _opened.add(op)) {
          unawaited(launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false));
        }
      } else {
        _started.remove(id);
      }
    }
    _poll?.cancel();
    if (pending) {
      _poll = Timer(const Duration(milliseconds: 850), () async {
        try {
          final reply = await _service.request('connectors', {'op': 'list'});
          if (ref.mounted) state = AsyncData(_read(reply));
        } catch (error, stack) {
          if (ref.mounted) state = AsyncError(error, stack);
        }
      });
    }
    if (next.isNotEmpty || state.value?.isNotEmpty == true) ref.invalidate(agentMcpAccessProvider);
    return next;
  }

  Future<void> change(String id, String op, {String? operation}) async {
    if (!_busy.add(id)) return;
    final hold = ref.keepAlive();
    final account = state.value?[id]?.account;
    state = AsyncData({...?state.value});
    try {
      final reply = await _service.request('connectors', {
        'op': op,
        'id': id,
        if (account != null) 'key': account.key,
        'operation': ?operation,
        if (op == 'cancel') 'requestId': account?.operationId,
      });
      if (!ref.mounted) return;
      if (op == 'start') _started[id] = reply['result'] as String;
      state = AsyncData(_read(reply));
    } finally {
      _busy.remove(id);
      if (ref.mounted) state = AsyncData({...?state.value});
      hold.close();
    }
  }
}

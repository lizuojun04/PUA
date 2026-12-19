import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../remote/computer/computer_road.dart';
import '../runtime/runtime_state.dart';
import 'settings_state.dart';
import 'connection_state.dart';

const bundledAgentId = 'dsh';

typedef LocalDsh = ({String baseUrl, String token});

final mobileRuntimeProvider = Provider<MobileRuntime?>((ref) {
  final endpoint = ref.watch(
    localRuntimeProvider.select((s) {
      final status = s.status;
      return status.isRunning && status.token?.startsWith('ag1_') == true ? (status.baseUrl!, status.token!) : null;
    }),
  );
  if (endpoint == null) return null;
  final service = MobileRuntime(AgentsAddress(uri: Uri.parse(endpoint.$1), token: endpoint.$2));
  ref.onDispose(service.close);
  ref.listen(settingsProvider.select((s) => s.apiKey), (_, next) {
    unawaited(service.request('init', {'searchKey': next}).catchError((_) => <String, dynamic>{}));
  });
  return service;
});

// A desktop loopback and a paired computer advertise this separately from the
// optional web settings surface. Never use this phone's tools for another host.
final applicationRuntimeProvider = Provider<MobileRuntime?>((ref) {
  final connection = ref.watch(activeConnectionProvider).value;
  if (connection?.isLocal == true) return ref.watch(mobileRuntimeProvider);
  final address = connection?.toolsAddress;
  if (address == null) return null;
  final service = MobileRuntime(address);
  ref.onDispose(service.close);
  return service;
});

class MobileRuntime {
  MobileRuntime(this.agents);
  final AgentsAddress agents;
  final _http = HttpClient()..findProxy = (_) => 'DIRECT';
  void close() => _http.close(force: true);

  Future<void> focus(String id) async {
    try {
      await request('focus', {'agent': id});
    } on IOException {
      // A replaced local runtime has its own selection at initialization.
    } on StateError {
      // Start failures leave the chat's retry action available.
    }
  }

  Future<Map<String, dynamic>> request(String action, [Map<String, Object?> args = const {}]) async {
    final req = await _http.postUrl(agents.uri.resolve('/runtime'));
    req.followRedirects = false;
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${agents.token}');
    req.headers.contentType = ContentType.json;
    req.add(utf8.encode(jsonEncode({'action': action, ...args})));
    final res = await req.close();
    final body = await res.transform(utf8.decoder).join();
    if (res.statusCode == 409) throw StateError((jsonDecode(body) as Map)['error'] as String);
    if (res.statusCode != 200) throw StateError('agent-runtime-${res.statusCode}');
    return jsonDecode(body) as Map<String, dynamic>;
  }
}

/// Optional provider and plugin settings. Agent sessions always use the Hub.
final localDshProvider = StreamProvider<LocalDsh?>((ref) async* {
  final service = ref.watch(mobileRuntimeProvider);
  if (service == null) {
    final status = ref.watch(localRuntimeProvider.select((s) => s.status));
    yield status.isRunning ? (baseUrl: status.baseUrl!, token: status.token!) : null;
    return;
  }
  final prefs = await SharedPreferences.getInstance();
  if (!ref.mounted) return;
  final selected = prefs.getString('primary_agent.local.local') ?? prefs.getString('agent_backend.local.local');
  var state = await service.request('init', {
    'agent': selected ?? bundledAgentId,
    'searchKey': ref.read(settingsProvider).apiKey,
  });
  while (ref.mounted) {
    final extensions = state['extensions'] as Map;
    final dsh = extensions[bundledAgentId]?['settings'] as Map?;
    yield dsh == null ? null : (baseUrl: dsh['baseUrl'] as String, token: dsh['token'] as String);
    if (!ref.mounted) break;
    state = await service.request('wait', {'generation': state['generation']});
  }
});

final localDshEndpointProvider = Provider<LocalDsh?>((ref) {
  if (ref.watch(mobileRuntimeProvider) != null) return ref.watch(localDshProvider).value;
  final status = ref.watch(localRuntimeProvider.select((s) => s.status));
  return status.isRunning && status.baseUrl != null && status.token != null
      ? (baseUrl: status.baseUrl!, token: status.token!)
      : null;
});

import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../runtime/runtime_bridge.dart';
import '../runtime/runtime_state.dart';
import 'connection_state.dart';
import 'host_projection.dart';
import 'hosts_state.dart';

// The conversation may belong to another device. Only this device's daemon
// decides the route for public images, including while an SSH chat is active.
final viewerNetworkProvider = FutureProvider.autoDispose<ViewerNetwork>((ref) async {
  final desktop = ref.watch(thisHostPlaceProvider) != null;
  final local = await ref.watch(
    desktop ? remoteConnectionProvider(HostRef.thisComputer).future : localConnectionProvider.future,
  );
  if (!ref.mounted) throw const DshTransportException('Viewer disconnected');
  if (local == null) {
    // A phone without an installed daemon can still view remote sessions.
    // A temporarily offline daemon may have a saved Manual route.
    if (!desktop &&
        ref.watch(
          localRuntimeProvider.select((s) => s.loaded && (!s.available || s.status.phase == RuntimePhase.notInstalled)),
        )) {
      return ViewerNetwork.auto();
    }
    throw const DshTransportException('Local Host unavailable');
  }
  final client = local.client;
  final route = await ref
      .watch(
        clientProjectionProvider(client).selectAsync((view) {
          final network = view.data['network'] as Map;
          return (view.data['boot'], network['revision'], network['mode']);
        }),
      )
      .timeout(const Duration(seconds: 15));
  if (route.$3 == 'auto') return ViewerNetwork.auto();
  if (route.$3 == 'direct') return const ViewerNetwork.direct();
  if (!ref.mounted) throw const DshTransportException('Viewer disconnected');
  final channel = client.openAgentChannel();
  try {
    final data = await channel.request('network', {'action': 'read'}, timeout: const Duration(seconds: 15)) as Map;
    return ViewerNetwork.fromSettings(data['settings'] as Map);
  } finally {
    await channel.dispose();
  }
}, retry: (_, _) => null);

class ViewerNetwork {
  const ViewerNetwork.direct() : _http = null, _https = null, _bypass = const [];
  ViewerNetwork._(Uri? http, Uri? https, String bypass)
    : _http = http,
      _https = https ?? http,
      _bypass = bypass.toLowerCase().split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

  final Uri? _http;
  final Uri? _https;
  final List<String> _bypass;

  factory ViewerNetwork.fromSettings(Map settings) => switch (settings['mode']) {
    'auto' => ViewerNetwork.auto(),
    'direct' => const ViewerNetwork.direct(),
    'manual' => ViewerNetwork._(
      Uri.parse(settings['httpProxy'] as String),
      settings['httpsProxy'] == null || settings['httpsProxy'] == ''
          ? null
          : Uri.parse(settings['httpsProxy'] as String),
      settings['noProxy'] as String? ?? '',
    ),
    _ => throw const HttpException('Unknown network mode'),
  };

  // Match routedEnv in the terminal. A SOCKS-only ALL_PROXY is not an HTTP proxy.
  factory ViewerNetwork.auto([Map<String, String>? environment]) {
    final env = environment ?? Platform.environment;
    String? get(String key) {
      final value = env[key];
      final result = value == null || value.isEmpty ? env[key.toUpperCase()] : value;
      return result == '' ? null : result;
    }

    final all = get('all_proxy');
    final http =
        get('http_proxy') ?? (all != null && RegExp('^https?://', caseSensitive: false).hasMatch(all) ? all : null);
    final https = get('https_proxy');
    return ViewerNetwork._(
      http == null ? null : Uri.parse(http),
      https == null ? null : Uri.parse(https),
      get('no_proxy') ?? '',
    );
  }

  Uri? proxyFor(Uri url) {
    final proxy = url.scheme == 'https' ? _https : _http;
    final host = url.host;
    if (proxy == null || host == 'localhost' || InternetAddress.tryParse(host)?.isLoopback == true) return null;
    for (final rule in _bypass) {
      if (rule == '*' || rule == host || rule == '$host:${url.port}') return null;
      if (rule.startsWith('.') && (host == rule.substring(1) || host.endsWith(rule))) return null;
      if (rule.startsWith('*.') && host.endsWith(rule.substring(1))) return null;
      if (rule.contains('-') && _inRange(host, rule)) return null;
    }
    return proxy;
  }

  static bool _inRange(String host, String rule) {
    int? ipv4(String value) {
      final ip = InternetAddress.tryParse(value.trim());
      if (ip == null || ip.type != InternetAddressType.IPv4) return null;
      return ip.rawAddress.buffer.asByteData().getUint32(0);
    }

    final range = rule.split('-');
    if (range.length != 2) return false;
    final value = ipv4(host), start = ipv4(range.first), end = ipv4(range.last);
    return value != null && start != null && end != null && start <= value && value <= end;
  }

  HttpClient client() {
    final client = HttpClient();
    client.findProxy = (url) {
      final proxy = proxyFor(url);
      if (proxy == null) return 'DIRECT';
      if (!['http', 'https'].contains(proxy.scheme) || proxy.host.isEmpty) {
        throw const HttpException('Invalid HTTP proxy');
      }
      final auth = proxy.userInfo.isEmpty ? '' : '${proxy.userInfo}@';
      return 'PROXY $auth${proxy.host}:${proxy.port}';
    };
    // Dart's PROXY directive specifies the tunnel endpoint, not its transport.
    if (_http?.scheme == 'https' || _https?.scheme == 'https') {
      client.connectionFactory = (url, host, port) {
        final tls = host == null ? url.scheme == 'https' : proxyFor(url)?.scheme == 'https';
        return tls
            ? SecureSocket.startConnect(host ?? url.host, port ?? url.port)
            : Socket.startConnect(host ?? url.host, port ?? url.port);
      };
    }
    return client;
  }
}

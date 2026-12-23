import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../plugins/seams/seat_state.dart' show seatRouteGuardReportProvider;
import '../../../remote/ssh/ssh_link.dart';
import '../../../state/mobile_runtime.dart';
import '../../../state/connection_state.dart';
import '../../../state/hosts_state.dart';

enum RouteGuard {
  unknown,

  absent,

  present,
}

const islandsWithoutGuard = bool.fromEnvironment('DSH_GO_LOCAL_ISLANDS');

bool islandHostAllowed(
  HostKind kind, {
  bool? reported,
  RouteGuard probed = RouteGuard.unknown,
  bool override = false,
}) => switch (kind) {
  HostKind.relay || HostKind.computer => false,
  HostKind.ssh => true,
  HostKind.local => override || (reported == true && probed == RouteGuard.present),
};

const routeGuardProbePath = '/pua/v1/inventory';

Future<RouteGuard> probeRouteGuard(
  Uri base, {
  HttpClient? client,
  Duration timeout = const Duration(seconds: 3),
}) async {
  final http = client ?? HttpClient();
  try {
    final url = Uri(scheme: base.scheme, host: base.host, port: base.port, path: routeGuardProbePath);
    final request = await http.getUrl(url).timeout(timeout);
    request.followRedirects = false;
    final response = await request.close().timeout(timeout);
    await response.drain<void>().catchError((_) {});
    return switch (response.statusCode) {
      401 || 403 => RouteGuard.present,
      >= 200 && < 300 => RouteGuard.absent,
      _ => RouteGuard.unknown,
    };
  } catch (_) {
    return RouteGuard.unknown;
  } finally {
    if (client == null) http.close(force: true);
  }
}

final islandRouteGuardReportProvider = Provider.family<bool?, HostRef>(
  (ref, host) => ref.watch(seatRouteGuardReportProvider(host)),
);

final localRouteGuardProbeProvider = FutureProvider<RouteGuard>((ref) async {
  final status = ref.watch(localDshEndpointProvider);
  ref.watch(islandRouteGuardReportProvider(HostRef.local));
  if (status == null) return RouteGuard.unknown;
  final base = status.baseUrl;
  final uri = Uri.tryParse(base);
  if (uri == null) return RouteGuard.unknown;
  final result = await probeRouteGuard(uri);
  final process = '$base|${status.token}';
  if (result == RouteGuard.unknown) {
    final attempt = (_probeAttempts[process] ?? 0) + 1;
    _probeAttempts[process] = attempt;
    if (attempt <= routeGuardProbeRetries) {
      final timer = Timer(routeGuardProbeRetry, ref.invalidateSelf);
      ref.onDispose(timer.cancel);
    }
  } else {
    _probeAttempts.remove(process);
  }
  return result;
});

const routeGuardProbeRetries = 12;
const routeGuardProbeRetry = Duration(seconds: 5);
final _probeAttempts = <String, int>{};

final islandHostGateProvider = Provider.family<bool, HostRef>((ref, host) {
  if (host.kind != HostKind.local) return islandHostAllowed(host.kind);
  final reported = ref.watch(islandRouteGuardReportProvider(host));
  if (reported != true && !islandsWithoutGuard) return false;
  final probed = islandsWithoutGuard
      ? RouteGuard.unknown
      : ref.watch(localRouteGuardProbeProvider).value ?? RouteGuard.unknown;
  return islandHostAllowed(host.kind, reported: reported, probed: probed, override: islandsWithoutGuard);
});

final islandHostUrlProvider = Provider.autoDispose.family<Uri?, HostRef>((ref, host) {
  switch (host.kind) {
    case HostKind.local:
      final status = ref.watch(localDshEndpointProvider);
      if (status == null) return null;
      return islandLaunchUri(status.baseUrl, status.token);
    case HostKind.ssh:
      ref.watch(hostLinkStatusProvider(host));
      final link = ref.watch(hostLinkProvider(host));
      final port = link is SshHostLink ? link.localPort : null;
      final token = link is SshHostLink ? link.endpoint?.token : null;
      if (port == null || token == null) return null;
      return islandLaunchUri('http://127.0.0.1:$port', token);
    case HostKind.relay || HostKind.computer:
      return null;
  }
});

/// `http://127.0.0.1:3080/?token=…`: the token only buys the session cookie,
Uri islandLaunchUri(String baseUrl, String token) =>
    Uri.parse(baseUrl).replace(path: '/', queryParameters: {'token': token});

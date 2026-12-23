import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../util/bytes.dart';
import 'channel.dart';
import 'pair_link.dart';
import 'session.dart';

typedef GatewayConnector = Future<GatewayByteChannel> Function(String host, int port, Duration timeout);

typedef GatewayFinder = Future<List<String>> Function(String publicKey);

const gatewayDiscoveryPort = 47115;

class GatewayTarget {
  const GatewayTarget({required this.key, this.addresses = const []});

  final String key;
  final List<String> addresses;
}

class GatewayDialer {
  GatewayDialer({
    required this.identity,
    required this.name,
    required this.platform,
    GatewayConnector? connector,
    GatewayFinder? finder,
    this.connectTimeout = const Duration(seconds: 3),
    this.timings = const GatewayTimings(),
  }) : _connector = connector ?? ((host, port, timeout) => SocketGatewayChannel.connect(host, port, timeout: timeout)),
       _finder = finder ?? findOnLocalNetwork;

  final GatewayIdentity identity;
  final String name;
  final String platform;
  final Duration connectTimeout;
  final GatewayTimings timings;
  final GatewayConnector _connector;
  final GatewayFinder _finder;

  Future<GatewaySession> dial(GatewayTarget target, {String? pair, void Function(String address)? onAddress}) async {
    final tried = <String>{};
    Object? last;
    Future<GatewaySession?> through(String address) async {
      if (!tried.add(address)) return null;
      final parsed = parseGatewayAddress(address);
      if (parsed == null) return null;
      try {
        final channel = await _connector(parsed.host, parsed.port, connectTimeout);
        final session = await GatewaySession.connect(
          channel,
          identity: identity,
          hostKey: target.key,
          name: name,
          platform: platform,
          pair: pair,
          timings: timings,
        );
        onAddress?.call(address);
        return session;
      } on GatewayException catch (error) {
        if (const {'unknown', 'expired', 'version'}.contains(error.code)) rethrow;
        last = error;
      } on Object catch (error) {
        last = error;
      }
      return null;
    }

    for (final address in target.addresses) {
      if (await through(address) case final session?) return session;
    }
    if (pair == null) {
      for (final address in await _finder(target.key).catchError((Object _) => const <String>[])) {
        if (await through(address) case final session?) return session;
      }
    }
    throw GatewayException('unreachable', '$last');
  }
}

Future<List<String>> findOnLocalNetwork(
  String publicKey, {
  Duration wait = const Duration(seconds: 2),
  int port = gatewayDiscoveryPort,
  InternetAddress? to,
}) async {
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  final hash = gatewayKeyHash(publicKey), found = <String>[];
  final listening = socket.listen((_) {
    for (var datagram = socket.receive(); datagram != null; datagram = socket.receive()) {
      final json = asMapOrEmpty(tryDecodeJson(utf8.decode(datagram.data, allowMalformed: true)));
      final answered = json['pua'] == 1 && json['here'] == hash, at = json['port'];
      if (answered && at is int) {
        final address = '${datagram.address.address}:$at';
        if (!found.contains(address)) found.add(address);
      }
    }
  });
  try {
    socket.broadcastEnabled = true;
    for (var ask = 0; ask < 2; ask++) {
      socket.send(gatewayFindRequest(publicKey), to ?? InternetAddress('255.255.255.255'), port);
      await Future<void>.delayed(wait ~/ 2);
    }
    return found;
  } finally {
    await listening.cancel();
    socket.close();
  }
}

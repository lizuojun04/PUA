import 'dart:convert';

import 'package:crypto/crypto.dart' as hashes;

import '../util/bytes.dart';

class GatewayPairLink {
  const GatewayPairLink({required this.key, required this.secret, this.name = '', this.addresses = const []});

  final String key;

  final String secret;
  final String name;

  final List<String> addresses;

  static GatewayPairLink? tryParse(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null || uri.scheme.toLowerCase() != 'pua' || uri.host.toLowerCase() != 'pair') return null;
    final query = uri.queryParameters, key = query['k'], secret = query['s'];
    if (query['v'] != '1' || key == null || secret == null || secret.isEmpty) return null;
    if (!isCanonicalBase64Url(key) || fromBase64Url(key).length != 32 || !isCanonicalBase64Url(secret)) return null;
    final addresses = [
      for (final each in (query['a'] ?? '').split(','))
        if (parseGatewayAddress(each.trim()) != null) each.trim(),
    ];
    return GatewayPairLink(key: key, secret: secret, name: query['n'] ?? '', addresses: addresses);
  }

  Uri toUri() => Uri(
    scheme: 'pua',
    host: 'pair',
    queryParameters: {'v': '1', 'k': key, 's': secret, if (name.isNotEmpty) 'n': name, 'a': addresses.join(',')},
  );
}

({String host, int port})? parseGatewayAddress(String text) {
  final match = RegExp(r'^(?:\[([^\]]+)\]|([^:\[\]]+)):(\d{1,5})$').firstMatch(text);
  if (match == null) return null;
  final port = int.parse(match[3]!);
  return port < 1 || port > 65535 ? null : (host: match[1] ?? match[2]!, port: port);
}

String gatewayKeyHash(String publicKey) => hashes.sha256.convert(fromBase64Url(publicKey)).toString().substring(0, 16);

List<int> gatewayFindRequest(String publicKey) =>
    utf8.encode(jsonEncode({'pua': 1, 'find': gatewayKeyHash(publicKey)}));

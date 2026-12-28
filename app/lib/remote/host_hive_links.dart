import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';

typedef HostHiveLink = ({String name, bool linked});

Future<Map<String, HostHiveLink>> hostHiveLinks(DshConnection connection, {String? alias, bool enabled = false}) async {
  final cookie = connection.cookie;
  final uri = connection.baseUri;
  if (uri.host != '127.0.0.1' ||
      cookie == null ||
      cookie.name != 'pua-auth' ||
      cookie.authority != connection.authority) {
    throw const SocketException('PUA Host owner connection required');
  }
  final http = HttpClient()..findProxy = (_) => 'DIRECT';
  Future<Map> request(String action) async {
    final req = await http.postUrl(uri.resolve('/pua/cli'));
    req.followRedirects = false;
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${cookie.value}');
    req.write(jsonEncode({'op': 'hosts', 'action': action, if (action != 'list') 'alias': alias}));
    final res = await req.close();
    if (res.statusCode != HttpStatus.ok) throw const SocketException('PUA Host request failed');
    return jsonDecode(await res.transform(utf8.decoder).join()) as Map;
  }

  try {
    if (alias != null) await request(enabled ? 'link' : 'unlink');
    final rows = (await request('list'))['hosts'] as List;
    return {
      for (final row in rows)
        if (row['desktop'] != true)
          row['alias'] as String: (name: row['name'] as String, linked: row['linked'] == true),
    };
  } finally {
    http.close(force: true);
  }
}
